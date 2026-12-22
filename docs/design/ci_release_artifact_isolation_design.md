# Release 产物隔离与 Preflight 报告上传防泄露技术方案

> **状态**　设计方案（待实施）。本 PR 仅落盘技术方案文档，不修改工作流或业务代码；已公开发布的历史 Release 保持只读，不做线上修改。
>
> **基线**　2026-12-22，`origin/main` 的 [d94a18e](https://github.com/SSBContestRunner/ssb_runner/commit/d94a18e3ab80cbc0a4bcf81388719f9f1eceac1a)。
>
> **关联设计**　[工作流拆分](ci_workflow_split_design.md) · [合并队列](ci_merge_queue_design.md) · [CI 本地预检与静态分析加固](ci_preflight_and_static_analysis_hardening_design.md) · [测试性能优化与耗时观测](ci_test_performance_and_observability_design.md) · [应用内更新](in-app-update.md)

## 1. 问题背景与实证范围

在 `v0.4.0-alpha03`、`v0.4.0` 与 `v0.4.1` 三次桌面端发版中，代码质量检查生成的 CI 报告产物（`quality-report` 中的 `index.html`、`metrics.json`、`summary.md`）均泄露进入了 GitHub Release 草稿及 `SHA256SUMS.txt`：

| Release | Actions Run | `Draft GitHub Release` 实际上传产物 | 线上现状（保持不变） |
| :--- | :--- | :--- | :--- |
| `v0.4.0-alpha03` | [#49158457937](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49158457937) | 6 个安装包 + `index.html`、`metrics.json`、`summary.md` + `SHA256SUMS.txt`（9 条） | 3 个质量报告文件与对应校验行仍在已发布 Release 中 |
| `v0.4.0` | [#49979809247](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49979809247) | 同上（9 条） | 发布前人工删除了 3 个报告文件，`SHA256SUMS.txt` 中仍保留对应 3 行 |
| `v0.4.1` | [#50298431122](https://github.com/SSBContestRunner/ssb_runner/actions/runs/50298431122) | 同上（9 条） | 发布前人工删除了 3 个报告文件，`SHA256SUMS.txt` 中仍保留对应 3 行 |

### 明确边界

- **历史已发布 Release 不可变**：`v0.4.0-alpha03`、`v0.4.0`、`v0.4.1` 已经对外发布，**不修改其已发布资产、正文或 `SHA256SUMS.txt`**。
- **目标**：面向 `v0.5.0` 及后续所有正式版、预发布版与热修分支，建立四层纵深防御，确保任何非发布类 CI 产物（质量报告、覆盖率报告、测试耗时、调试证据、基线文件等）都无法泄露到 GitHub Release，同时提前修复当前 `main` 上尚未经过实战 tag 验证的 staging 目录层级阻断缺陷。

## 2. 根本原因分析

### 2.1 导致泄露的四层叠加原因

1. **源头污染：`Preflight` 复用了静态分析 Action，无条件上传 `quality-report`**
   - [release.yml](../../.github/workflows/release.yml) 在打包前调用 [_preflight.yml](../../.github/workflows/_preflight.yml)。
   - [_preflight.yml](../../.github/workflows/_preflight.yml) 对 `run-test-coverage` 显式传入了 `publish-reports: 'false'`，但调用 [run-static-analysis/action.yml](../../.github/actions/run-static-analysis/action.yml) 时，其中的 `Upload the quality report` 步骤仅以 `if: always()` 控制，**不存在关闭开关**。
   - 因此每次 `v*` tag 构建都会在同一次 `release.yml` workflow run 中上传 `quality-report`（包含 [static_checks.dart](../../tool/ci/bin/static_checks.dart) 产出的 `index.html`、`metrics.json`、`summary.md`，在当前 `main` 上还会额外包含 `static-gate-comment.md`）。
   - **当前 `main` 上的同类新增污染**：PR #210 (`a110e82`) 在 [run-test-coverage/action.yml](../../.github/actions/run-test-coverage/action.yml) 中新增的 `Upload the test timing summary`（`test-timing-${{ github.run_id }}-${{ github.run_attempt }}`）同样未受 `inputs.publish-reports == 'true'` 约束，也会混入 `release.yml` 的 workflow artifacts。

2. **消费端下载无过滤（`v0.4.0-alpha03` ~ `v0.4.1` 的直接导火索）**
   - `v0.4.0-alpha03`、`v0.4.0`、`v0.4.1` 均位于 PR #175（`5d8fcab`，后随 `v0.5.0` 线合入 `main`）之前。当时 `release.yml` 的 `release` job 使用：
     ```yaml
     - name: Download all artifacts
       uses: actions/download-artifact@...
       with:
         path: dist
         merge-multiple: true
     ```
   - 由于未指定 `name` 或 `pattern`，`actions/download-artifact` 直接拉取了本次 workflow run 的全部 4 个 artifact（`ssb-runner-linux`、`ssb-runner-windows`、`ssb-runner-macos` 与 `quality-report`）并合并解压到同一目录 `dist/`。

3. **整理与校验全链路缺少白名单**
   - 旧版 `Flatten artifacts` 直接执行 `find dist -type f -exec cp {} release/ \;`，无文件名、扩展名或预期数量约束。
   - [generate-checksums.sh](../../.github/scripts/generate-checksums.sh) 扫描 `release/` 中除 `SHA256SUMS.txt` 外的全部文件并计算哈希，将泄露文件同步写入 `SHA256SUMS.txt` 与 Release 正文稿；随后 `softprops/action-gh-release` 以 `files: release/*` 全量上传。

4. **L0 静态打包契约未覆盖 Release 产物收集与 Preflight 隔离**
   - [packaging_contract.dart](../../tool/packaging/packaging_contract.dart) 的 `_checkReleaseOrchestration` 校验了 `package-*`、`preflight`、`on:` 等编排规则，但未对 `release` job 的下载过滤、白名单 staging 以及 `_preflight.yml` 的报告上传开关施加任何约束。

### 2.2 附带发现：当前 `main` 上隐藏的 staging 目录层级阻断 Bug

PR #175 已在当前 `main` 的 [release.yml](../../.github/workflows/release.yml) 中将 `release` job 改为 `pattern: ssb-runner-*`（不合并目录）+ [generate_manifest.dart](../../tool/update/bin/generate_manifest.dart) 白名单 staging。但由于合入后尚未执行过真实的 tag release，核对真实产物结构后暴露出一个**下一次打 tag 必然失败**的目录层级不匹配问题：

- `package-linux`、`package-windows`、`package-macos` 均以 `path: dist/**` 上传 `fastforge` 输出，而 `fastforge` 将安装包生成在 `dist/<version>+<buildNumber>/` 子目录下。
- 在 `v0.4.1` 的 `Smoke test (Debian 12)` 日志中已实证解压后的真实相对路径保留了版本号子目录：
  `0.4.1+401001/ssb_runner-0.4.1+401001-linux.deb`。
- 当 `release` job 用 `pattern: ssb-runner-*` 下载到 `artifacts/` 后，实际落盘路径为：
  `artifacts/ssb-runner-linux/<version>+<buildNumber>/ssb_runner-<version>+<buildNumber>-linux.deb`。
- 然而 [release.dart](../../tool/update/lib/src/release.dart) 中的 `stageReleaseArtifacts` 对 `artifacts/ssb-runner-<platform>` 调用的是**非递归** `sourceDir.listSync()`，且 [manifest_test.dart](../../tool/update/test/manifest_test.dart) 的单元测试夹具构造的是扁平目录（没有 `<version>+<buildNumber>/` 目录层）。真实 tag 运行时，`stageReleaseArtifacts` 会直接把版本号目录当成非法文件并抛出 `StateError('unexpected artifact in ssb-runner-linux: <version>+<buildNumber>')`。

因此，本次防泄露方案必须与该 staging 目录层级缺陷**一并收口**，避免发布链路在 `v0.5.0` 首次打 tag 时受阻。

## 3. 统筹评估：禁止 Preflight 上传是否会影响 `CI Gate`？

**结论：完全不会影响 `CI Gate`，也不会影响 SonarQube、Codecov、PR Sticky 评论或测试耗时趋势统计。**

### 3.1 两条工作流链路的职责与隔离关系

| 维度 | `CI Gate` 链路（PR / `merge_group` / 分支 push / `ci.yml` dispatch） | `Preflight` 链路（`v*` tag / `release.yml` dispatch） |
| :--- | :--- | :--- |
| 入口与调用链 | [ci.yml](../../.github/workflows/ci.yml) → [quality.yml](../../.github/workflows/quality.yml) | [release.yml](../../.github/workflows/release.yml) → [_preflight.yml](../../.github/workflows/_preflight.yml) |
| `publish-reports` | 默认 `'true'`（保持不变） | 显式 `'false'`（关闭所有报告类 artifact 上传） |
| 是否进入 `CI Gate` | 是，由 [ci_gate.py](../../tool/ci/ci_gate.py) 给出唯一合并结论 | 否，[ci_workflow.dart](../../tool/ci/lib/src/static/ci_workflow.dart) 明确禁止 `release.yml` 响应 PR 或合并队列 |

### 3.2 逐项核对潜在耦合点

1. **`CI Gate` 的 artifact 依赖**：[ci.yml](../../.github/workflows/ci.yml) 的 `ci-gate` job 仅下载 `ci-plan-<run_id>-<attempt>` 以及 macOS 重试兜底的 `ci-group-{compile,packaging}-<run_id>`，其余判定完全依赖各子工作流 `report` job 返回的 `outputs.results` 与 `needs.*.result`，**从不读取 `quality-report`、`coverage-report-*` 或 `test-timing-*`**。
2. **`Static Analysis` 内部 Finalizer**：[static_gate.dart](../../tool/ci/lib/src/static/static_gate.dart) 的 `StaticGateFinalizer` 校验 11 个静态检查阶段与 `base-fetch`，执行于 `Upload the quality report` 步骤之前，不检查上传步骤状态。即使跳过上传，[bin/static_gate.dart](../../tool/ci/bin/static_gate.dart) 依然把完整结果表与质量摘要写入 `$GITHUB_STEP_SUMMARY` 和标准输出，tag 构建仍保留完整排查信息。
3. **`Test & Coverage` 内部 Finalizer**：[gate.dart](../../tool/ci/lib/src/gate.dart) 的 `GateFinalizer` 在 `publishReports == false` 时将 `artifact-publish` 判定为 `not_applicable`；`timing-upload` 步骤本身为 `continue-on-error: true` 且不在 `GateFinalizer.stageSteps` 中，将其纳入 `inputs.publish-reports == 'true'` 后不会触发任何误报，`test-timing-summary.md` 仍会正常追加到 `$GITHUB_STEP_SUMMARY`。
4. **其余质量消费者**：
   - `Code Quality (SonarQube Cloud)` 仅在 [quality.yml](../../.github/workflows/quality.yml) 中运行，其上游 `Test & Coverage` 保持 `publish-reports: 'true'`；
   - PR Sticky 评论与 Codecov 仅在 [quality.yml](../../.github/workflows/quality.yml) 中启用；
   - [timing_trend.dart](../../tool/ci/lib/src/timing_trend.dart) 统计面向日常 `ci.yml` 运行样本，不依赖 tag release 的 `test-timing-*`。

**关键前提**：为 [run-static-analysis/action.yml](../../.github/actions/run-static-analysis/action.yml) 新增 `publish-reports` 输入时，**默认值必须为 `'true'`**（与 [run-test-coverage/action.yml](../../.github/actions/run-test-coverage/action.yml) 一致），仅在 [_preflight.yml](../../.github/workflows/_preflight.yml) 显式传 `'false'`。由此 `ci.yml` → `quality.yml` → `CI Gate` 全链路行为保持 100% 等价。

## 4. 一劳永逸的四层纵深防御方案

为保证未来即使新增任意 CI 报告、基线或调试证据上传步骤也绝不再泄露到 Release，采用四道相互独立的防线：

```mermaid
flowchart LR
    L1["第 1 层：生产端隔离<br/>_preflight 显式 publish-reports: false<br/>非安装包禁用 ssb-runner-* 命名"] --> L2["第 2 层：消费端精确拉取<br/>3 个显式 name 下载步骤<br/>禁止全量下载与通配符"]
    L2 --> L3["第 3 层：Staging 白名单 + 校验同源<br/>严格两层目录校验 dist/&lt;ver&gt;/&lt;pkg&gt;<br/>SHA256SUMS 与 update-manifest 交叉校验"]
    L3 --> L4["第 4 层：L0 契约 + 演练闭环<br/>packaging_contract 锁死前三层<br/>workflow_dispatch 执行 staging dry-run"]
```

### 4.1 第 1 层：生产端隔离（源头最小化）

- **统一复合 Action 的报告发布开关**：
  - [run-static-analysis/action.yml](../../.github/actions/run-static-analysis/action.yml)：新增布尔风格字符串输入 `publish-reports`（`required: false`，`default: 'true'`）；将 `Upload the quality report` 的条件改为 `if: always() && !cancelled() && inputs.publish-reports == 'true'`。
  - [run-test-coverage/action.yml](../../.github/actions/run-test-coverage/action.yml)：将 `Upload the test timing summary` 的条件收紧为 `if: always() && !cancelled() && inputs.publish-reports == 'true'`，确保 `publish-reports: 'false'` 时真正做到零报告 artifact 上传。
- **调用方显式声明意图**：
  - [_preflight.yml](../../.github/workflows/_preflight.yml)：调用 `run-static-analysis` 和 `run-test-coverage` 时均显式传入 `publish-reports: 'false'`。
  - [quality.yml](../../.github/workflows/quality.yml)：调用 `run-static-analysis` 时同步显式写出 `publish-reports: 'true'`（与 `run-test-coverage` 保持对称，便于审计）。
- **命名空间边界约定**：
  - `ssb-runner-linux`、`ssb-runner-windows`、`ssb-runner-macos` 三个 artifact 名称专用于正式安装包；一切诊断证据、性能基线、质量报告类 artifact 严禁使用 `ssb-runner-*` 前缀。

### 4.2 第 2 层：消费端显式按名拉取（消除通配与隐式下载）

- 在 [release.yml](../../.github/workflows/release.yml) 的 `release` job 中，移除 `pattern: ssb-runner-*`，替换为 **3 个显式 `name:` 下载步骤**：
  - `name: ssb-runner-linux` → `path: artifacts/ssb-runner-linux`
  - `name: ssb-runner-windows` → `path: artifacts/ssb-runner-windows`
  - `name: ssb-runner-macos` → `path: artifacts/ssb-runner-macos`
- 约束收益：
  - 即使未来 workflow 中出现新的 `ssb-runner-*` 产物（如 `ssb-runner-web`、`ssb-runner-symbols`），也不会被通配符误吸进桌面端 Release；
  - 任意平台产物缺失会在下载步骤立刻报错，而不必等到 staging 阶段才暴露。

### 4.3 第 3 层：Staging 强白名单 + 修复目录层级契约 + 校验同源

#### 4.3.1 统一 `dist/<version>+<buildNumber>/` 目录契约（修复 §2.2 阻断缺陷）

二选一对齐“上传目录布局 ↔ `stageReleaseArtifacts` ↔ 单元测试夹具”三方契约：

- **推荐方案（方案 A：严格两层校验，改动面最小、不扰动 `smoke-test-*`）**：
  - 保持 `package-*` 上传 `path: dist/**` 及 4 个 `smoke-test-*` 脚本现状不变；
  - 更新 [release.dart](../../tool/update/lib/src/release.dart) 中的 `stageReleaseArtifacts`：
    1. 检查 `artifacts/<group>` 下**有且仅有一个目录条目**，且其目录名精确等于 `${identity.version}+${identity.buildNumber}`（非符号链接；顶层若出现任何额外文件或目录直接抛 `StateError`）；
    2. 在 `artifacts/<group>/<version>+<buildNumber>` 内，执行现有的严格白名单校验：文件集合必须与该平台在 [manifest.dart](../../tool/update/lib/src/manifest.dart) 中声明的预期安装包名完全一致（拒绝多余文件、子目录、符号链接与重名文件）；
    3. 仅将这 6 个精确匹配的安装包复制到扁平的 `release/` 目录。
  - 更新 [manifest_test.dart](../../tool/update/test/manifest_test.dart)：将夹具改为真实的 `<group>/<version>+<buildNumber>/<asset>` 两层布局，并增加负例测试（顶层杂文件、错误版本目录名、版本目录内混入 `metrics.json` / `index.html`、版本目录为符号链接等）。
- **备选方案（方案 B：上传前平铺）**：若未来希望 artifact zip 根目录直接是安装包，可在 `package-*` 上传前先将预期安装包复制到扁平暂存目录再上传，并同步调整 `smoke-test-*` 中关于 `dist/<version>/` 的注释。无论选哪种，**严禁再次出现生产布局与单测夹具脱节**。

#### 4.3.2 `SHA256SUMS.txt` 与签名清单数学同源

- 扩展 [generate-checksums.sh](../../.github/scripts/generate-checksums.sh)，新增可选参数 `--manifest <path>`（在 `release.yml` 中传入 `release/update-manifest.json`）：
  1. 解析 `update-manifest.json` 的 `assets[].name` 与 `assets[].sha256`；
  2. 断言 `release/` 下除 `SHA256SUMS.txt` 外的全部文件集合，**精确等于** 6 个安装包 + `update-manifest.json` + `update-manifest.json.sig`（共 8 个文件），出现任何未登记文件立即以非零状态退出；
  3. 交叉比对脚本对 6 个安装包算出的 SHA-256 与 `update-manifest.json` 中记录的 `sha256` 逐字节一致。
- 由此在 `release.yml` 的 `count == 8` 检查之外再增加一层内容与集合交叉校验，确保 `SHA256SUMS.txt`、Release 正文指纹块与 `update-manifest.json` 严格同源。

### 4.4 第 4 层：L0 静态契约门禁 + `workflow_dispatch` 演练闭环

#### 4.4.1 扩展 `packaging_contract.dart`（由 `CI Gate` 与 `_preflight.yml` 双重强制执行）

在 [packaging_contract.dart](../../tool/packaging/packaging_contract.dart) 的 `_checkReleaseOrchestration` 中新增以下静态契约，并在 `test/packaging/` 补充对应单测：

1. **Preflight 零报告上传契约**：
   - [_preflight.yml](../../.github/workflows/_preflight.yml) 调用 `./.github/actions/run-static-analysis` 与 `./.github/actions/run-test-coverage` 时，均必须显式传入 `publish-reports: 'false'`；
   - 解析 [run-static-analysis/action.yml](../../.github/actions/run-static-analysis/action.yml) 与 [run-test-coverage/action.yml](../../.github/actions/run-test-coverage/action.yml) 中所有 `uses: actions/upload-artifact` 步骤，断言其 `if:` 均包含 `inputs.publish-reports == 'true'`（从结构上杜绝未来新增无关上传步骤时忘记加门控）。
2. **Release 下载与 staging 契约**：
   - [release.yml](../../.github/workflows/release.yml) 的 `release` job 中，每个 `actions/download-artifact` 步骤都必须显式声明 `name:`，且禁用 `merge-multiple: true` 与通配符 `pattern:`；
   - `release` job 下载的 `name:` 集合必须精确等于 `ssb-runner-linux`、`ssb-runner-windows`、`ssb-runner-macos`；
   - 禁止 `find dist -type f -exec cp` 等无白名单平铺命令，必须调用 `bin/generate_manifest.dart` 及带 `--manifest` 的 `.github/scripts/generate-checksums.sh`。
3. **上传命名空间契约**：
   - 扫描 [release.yml](../../.github/workflows/release.yml) 中所有 `actions/upload-artifact` 的 `name:`，仅允许 `package-linux`、`package-windows`、`package-macos` 使用 `ssb-runner-*` 前缀。

#### 4.4.2 补齐 `workflow_dispatch` 端到端 staging 演练闭环

- 为 [generate_manifest.dart](../../tool/update/bin/generate_manifest.dart) 增加 `--dry-run` 选项：读取 `pubspec.yaml` 版本并校验 `stageReleaseArtifacts`（不要求 `v*` tag 与 `UPDATE_SIGNING_KEY` 私钥，也不执行 Ed25519 签名）。
- 在 [release.yml](../../.github/workflows/release.yml) 中增加一个仅在 `github.event_name == 'workflow_dispatch' && inputs.platform == 'all'` 触发的只读作业 `verify-release-staging`（依赖四个 smoke test 作业，`permissions: contents: read`）：
  - 使用与 `release` job 相同的 3 个显式 `name:` 下载步骤拉取真实打包产物；
  - 运行 `dart run bin/generate_manifest.dart --dry-run ...` 验证真实 artifact 目录布局与 6 个安装包精确匹配，不创建草稿、不触碰私钥。
- 收益：任何时候执行 `workflow_dispatch`（`platform: all`）演练，都能在正式打 tag 前完整走通 `upload-artifact` → `download-artifact` → `stageReleaseArtifacts` 真实路径。

## 5. 后续代码实施清单

实施时建议按一个聚焦 PR（或拆分为“工作流与 staging 修复”+“L0 契约与单测”）按以下清单落地：

| 序号 | 涉及文件 | 变更要点 |
| :--- | :--- | :--- |
| 1 | `.github/actions/run-static-analysis/action.yml` | 新增 `publish-reports`（默认 `'true'`），保护 `Upload the quality report` |
| 2 | `.github/actions/run-test-coverage/action.yml` | 将 `Upload the test timing summary` 纳入 `inputs.publish-reports == 'true'` |
| 3 | `.github/workflows/_preflight.yml` | 对 `run-static-analysis` 显式传入 `publish-reports: 'false'`（与 `run-test-coverage` 对齐） |
| 4 | `.github/workflows/quality.yml` | 对 `run-static-analysis` 显式标明 `publish-reports: 'true'`（可读性对齐） |
| 5 | `.github/workflows/release.yml` | `release` job 改用 3 个显式 `name:` 下载步骤；`generate-checksums.sh` 传入 `--manifest release/update-manifest.json`；为 `workflow_dispatch`（`all`）新增只读 `verify-release-staging` 演练作业 |
| 6 | `tool/update/lib/src/release.dart`、`tool/update/bin/generate_manifest.dart`、`tool/update/test/manifest_test.dart` | `stageReleaseArtifacts` 改为严格校验 `<group>/<version>+<buildNumber>/<asset>` 两层结构；支持 `--dry-run`；更新夹具并补齐负例测试 |
| 7 | `.github/scripts/generate-checksums.sh` | 支持 `--manifest` 交叉校验文件集合与安装包 SHA-256 |
| 8 | `tool/packaging/packaging_contract.dart` 及 `test/packaging/*` | 增加 Preflight 禁传、Release 显式下载/白名单 staging、上传命名空间三类 L0 契约断言与单元测试 |

### 关于未来 `release/0.4` 热修分支的提示

若后续不从 `main` 发版，而是基于 `v0.4.1`（`f5778e7`）切出 `release/0.4` 分支发布 `v0.4.2`，由于该基线不含 PR #175 的白名单 staging，需在切出分支后同步 backport 最小防线：关闭 `_preflight.yml` 的 `quality-report` 上传 + 将 `release.yml` 改为按 3 个显式 `name:` 下载 + 校验 `release/` 内仅有预期的 6 个安装包。

## 6. 验收标准

1. **本地与 PR 门禁**：
   - `preflight --fast` 与 `preflight --pr --base-ref origin/main` 全绿；
   - `dart tool/packaging/validate_packaging.dart` 通过，且 `test/packaging/` 负例单测能准确捕获“漏传 `publish-reports: 'false'`”“新增未受保护的 `upload-artifact`”“使用无 `name:` 的 `download-artifact` 或 `merge-multiple: true`”等违规写法；
   - `cd tool/update && dart test` 通过，覆盖真实的 `<version>+<buildNumber>/` 目录结构及各类污染负例；
   - PR 自身的 `CI Gate` 全绿，且 `quality-report`、`coverage-report-*`、`test-timing-*` 与 PR 评论在 `ci.yml` 路径下正常生成，证明对 `CI Gate` 零负面影响。
2. **真机演练验证**：
   - 合入后通过 `workflow_dispatch` 触发 `Release Desktop`（`platform: all`），确认本次 run 的 Artifacts 列表中**只有** `ssb-runner-linux`、`ssb-runner-windows`、`ssb-runner-macos`，不再出现 `quality-report` 或 `test-timing-*`；
   - `verify-release-staging` 作业通过，证明真实 `upload-artifact` → `download-artifact` → `stageReleaseArtifacts` 链路无目录层级冲突。
3. **正式发布确认**：
   - 下一次 `v*` tag 构建生成的 Draft GitHub Release 中仅包含 9 个合法资产（6 个安装包 + `update-manifest.json` + `update-manifest.json.sig` + `SHA256SUMS.txt`），且 `SHA256SUMS.txt` 恰好 8 条，在 Linux/macOS 下执行 `sha256sum -c SHA256SUMS.txt` / `shasum -a 256 -c SHA256SUMS.txt` 全部通过。
