# CI Workflow 拆分与整理技术方案

> 状态：已实施，CI、打包与发布工作流已拆分（[#127](https://github.com/SSBContestRunner/ssb_runner/pull/127)）。
> 分支：`docs/ci-workflow-split-design`（基于 `origin/main@806b5d2`）
> 日期：`2026-12-13`
> 关联文档：[ci_coverage_and_static_analysis_design.md](./ci_coverage_and_static_analysis_design.md)、[ci_code_quality_report_design.md](./ci_code_quality_report_design.md)、[ci_linux_deps_zero_apt_design.md](./ci_linux_deps_zero_apt_design.md)、[ci_macos_queue_reduction_design.md](./ci_macos_queue_reduction_design.md)、[ci_validate_package_mutual_exclusion.md](./ci_validate_package_mutual_exclusion.md)
> 适用范围：现有文件 [ci.yml](../../.github/workflows/ci.yml)、[deploy-web.yml](../../.github/workflows/deploy-web.yml)、[packaging_contract.dart](../../tool/packaging/packaging_contract.dart)、[packaging_contract_test.dart](../../test/packaging/packaging_contract_test.dart)；设计中新增的文件`.github/workflows/{packaging.yml,release.yml,_preflight.yml}`、`.github/actions/{setup-flutter,setup-fastforge,setup-cloudflare,run-static-analysis,run-test-coverage,run-packaging-contract}/action.yml`、`.github/scripts/{package-windows.ps1,verify-macos-universal.sh}`

---

## 0. 结论摘要

| # | 议题 | 已确认决策 |
|---|---|---|
| 1 | 现状诊断 | **完全成立**。`deploy-web.yml`、`security.yml`、`ci-linux-image.yml` 职责边界清晰，全部复杂度集中在单一的 [ci.yml](../../.github/workflows/ci.yml)（1,462 行、21 个 job、37 条 `needs` 依赖边）。 |
| 2 | 拆分架构 | 采用**三层结构**：按触发事件与生命周期拆为 3 个顶层 Workflow（`ci.yml` + `packaging.yml` + `release.yml`）+ 1 个仅供发版调用的内部 Reusable Workflow（`_preflight.yml`）+ 6 个本地 Composite Actions + 2 个独立脚本。 |
| 3 | 交付策略 | **单 PR 一次性落地**，同步重构 [packaging_contract.dart](../../tool/packaging/packaging_contract.dart) 与 [packaging_contract_test.dart](../../test/packaging/packaging_contract_test.dart)，确保 PR 合入即闭环。 |
| 4 | Required Checks 兼容 | PR 侧 `ci.yml` 与 `packaging.yml` 直接定义与现网完全一致的 job `name:`，不使用 `workflow_call` 前缀，**分支保护规则零改动**；不使用 workflow 级 `paths:` 过滤，确保 `merge_group` 与 PR Required Checks 永不卡 pending。 |
| 5 | 并发与冗余修复 | 修复 `ci.yml` 全局 `cancel-in-progress: true` 导致 `main` push 与 `workflow_dispatch` 打包互相取消的隐患；移除废弃的 `setup` JSON matrix hack、独立 `changes` job、跨 job 重复 `analyze`/lint 及多余的 Flutter SDK 下载。 |
| 6 | 本次落盘边界 | 本文档所在分支仅固化工序与技术规范，**不修改任何代码、workflow、脚本或测试文件，且不推送远端**。 |

---

## 1. 现状核验与复杂度根因

### 1.1 现有 Workflows 量化盘点

当前 `.github/workflows/` 下共有 4 个工作流文件，合计 **2,104 行**：

| 文件 | 行数 | 占比 | 职责评估 |
|---|---:|---:|---|
| [ci.yml](../../.github/workflows/ci.yml) | 1,462 | 69.5% | **过度膨胀**：混杂质量门禁、辅助路由、三端+Web 编译、打包干跑、正式打包、4 项冒烟、Draft Release |
| [deploy-web.yml](../../.github/workflows/deploy-web.yml) | 413 | 19.6% | 边界清晰（Cloudflare Workers Nightly / Stable / Share 部署），仅环境安装存在样板重复 |
| [security.yml](../../.github/workflows/security.yml) | 152 | 7.2% | 边界清晰（CodeQL + OSV-Scanner），保持不动 |
| [ci-linux-image.yml](../../.github/workflows/ci-linux-image.yml) | 77 | 3.7% | 边界清晰（`ci-linux:22.04` 镜像周更与推包），保持不动 |

### 1.2 `ci.yml` 的四大问题

1. **两条几乎互斥的流水线强行共用一张 21 节点、37 条边的 DAG**
   - `ci.yml` 同时挂载 `push[main, dev]`、`push[tags: v*]`、`pull_request`、`merge_group`、`workflow_dispatch` 5 类事件，涵盖 5 种不同性质的职责。
   - **每次 PR 运行**：`package-{linux,windows,macos}`（3 个）、`smoke-test-*`（4 个）、`release`（1 个）共 **8 个 job 永远处于 `skipped`**，外加 `setup` job 白跑一次 runner 却没有任何下游消费其输出（共 9 个无效/跳过节点）。
   - **每次 `v*` Tag 发版**：`code-quality`、`changes`、`web-build`、`compile-{windows,linux,macos}`（3 个）、`validate-packaging-{windows,linux,macos}`（3 个）共 **9 个 job 永远处于 `skipped`**。
   - 多个上游节点（`static-analysis`、`test-and-coverage`、`packaging-contract`、`setup`、`changes`）向不同下游交叉扇出，且 `release` 同时 `needs` 3 个 `package-*` 与 4 个 `smoke-test-*`（其中 3 条 `package-*` 边属于传递冗余），合计 **37 条 `needs` 连线**，导致 Actions 依赖图高度“蜘蛛网化”。

2. **大量样板步骤复制粘贴（零 Composite Action 复用）**
   - `git config --global url.https://github.com/.insteadOf git@github.com:` + `actions/checkout@v7` + `subosito/flutter-action@v2` 在 `ci.yml` 与 `deploy-web.yml` 中重复 **14 次**（其中 11 次含完全一致的子模块 HTTPS 重写）。
   - `dart pub global activate fastforge 0.6.12` 重复 **4 次**；容器内 `safe.directory` 信任配置重复 **3 次**；FVM 目录软链脚本重复 **2 次**；冒烟测试的 checkout + artifact 下载模板重复 **4 次**。
   - Windows 打包重试循环（34 行内联 PowerShell）与 macOS `lipo` 通用二进制校验（37 行内联 Bash）仍硬编码在 YAML 中，未抽离至 `.github/scripts/`。

3. **历史遗留的假 Matrix Hack（`setup` job）**
   - [ci.yml](../../.github/workflows/ci.yml#L454-L484) 中的 `setup` job 拼接了一段 JSON 字符串 `matrix='[{"os":...,"platform":...,"targets":...}]'`，但下游早就不用 `strategy.matrix`，而是由 3 个 `package-*` job 用 `contains(needs.setup.outputs.matrix, '"platform":"linux"')` 当作布尔开关使用。
   - 与此同时，真正的 `--targets=...` 又在 3 个 `package-*` 命令行里各写一遍，形成事实上的双份定义与潜在漂移风险。

4. **真实存在的并发缺陷与资源冗余**
   - **并发互杀隐患**：`ci.yml` 顶层设置了 `group: ci-${{ github.workflow }}-${{ github.ref }}` 与 `cancel-in-progress: true`（[ci.yml](../../.github/workflows/ci.yml#L31-L33)）。当开发者在 `main` 上通过 `workflow_dispatch` 手动触发单平台打包时，新的 `main` push 或另一平台的手动打包会共享同一个并发组并直接取消进行中的打包任务。
   - **跨 job 重复检查**：`tool/packaging/dry_run` 在 `static-analysis` 和 `packaging-contract` 中各执行一次 `dart analyze`；`tool/web/builder` 的 `dart analyze` 与 `deploy/cloudflare` 的 `check:share-i18n` / `typecheck` 在 `static-analysis` 和 `web-build` 中各执行一遍。
   - **多余的 Flutter SDK 下载**：`validate-packaging-macos` 已切换为轻量级 `dart-lang/setup-dart@v1`，但同样仅运行纯 Dart 包 `tool/packaging/dry_run` 的 `validate-packaging-linux` 与 `validate-packaging-windows` 仍在下载完整的 ~2.1 GB Flutter SDK。

### 1.3 必须保留的工程红线（不可破坏）

1. **Required Status Checks 名称完全不变**：`Static Analysis`、`Test & Coverage` 等现有 check 名称已与仓库 Branch Protection Rules 及历史设计约束绑定，拆分后不得改变 job `name:`（尤其不能因引入 Reusable Workflow 而多出 `<caller> / <callee>` 前缀）。
2. **`merge_group` 兼容且不使用 workflow 级 `paths:` 过滤**：PR 门禁与打包验证必须在 `pull_request` 和 `merge_group` 上稳定汇报状态，避免启用 Merge Queue 后卡死在永久 pending。
3. **三平台打包与编译继续保留独立 job**：`compile-*`、`validate-packaging-*` 与 `package-*` 不合并回单一 `strategy.matrix`，保持故障隔离与单平台独立重跑能力。
4. **打包契约联动**：[packaging_contract.dart](../../tool/packaging/packaging_contract.dart) 与 [packaging_contract_test.dart](../../test/packaging/packaging_contract_test.dart) 直接校验 CI 编排与 fastforge 引脚，必须随拆分同步重构。

---

## 2. 总体架构与拆分后 DAG 拓扑

### 2.1 目标目录结构（三层隔离）

```text
.github/
├── workflows/
│   ├── ci.yml                 # [重写瘦身] PR / 分支：质量门禁 + Web/三端编译（~260 行，7 job）
│   ├── packaging.yml          # [新增] PR / merge_group：L0 打包契约 + L1–L3 三端干跑（~130 行，4 job）
│   ├── release.yml            # [新增] Tag v* / workflow_dispatch：预检 + 打包 + 冒烟 + 发布（~240 行，9 job）
│   ├── _preflight.yml         # [新增] workflow_call 内部复用：仅供 release.yml 串联预检门禁（~50 行，3 job）
│   ├── deploy-web.yml         # [微调] 保持独立，复用 setup-flutter / setup-cloudflare
│   ├── security.yml           # [不动] 保持独立
│   └── ci-linux-image.yml     # [不动] 保持独立
├── actions/                   # [新增] 本地 Composite Actions（消除样板与版本漂移）
│   ├── setup-flutter/action.yml
│   ├── setup-fastforge/action.yml
│   ├── setup-cloudflare/action.yml
│   ├── run-static-analysis/action.yml
│   ├── run-test-coverage/action.yml
│   └── run-packaging-contract/action.yml
└── scripts/
    ├── ...                    # 保留现有 9 个脚本
    ├── package-windows.ps1    # [新增] 抽离 Windows 重试打包与确定性短路逻辑
    └── verify-macos-universal.sh  # [新增] 抽离 macOS arm64 + x86_64 lipo 校验
```

> **为什么对 PR 门禁使用 Composite Actions，仅对 `release.yml` 使用 `_preflight.yml`？**
> GitHub Actions 调用 `uses: ./.github/workflows/xxx.yml` 时，Check 名称会变成 `<caller_job> / <callee_job>`。
> - `ci.yml` 与 `packaging.yml` 直接定义顶层 job 并调用 `.github/actions/*`，可确保所有 PR Check 名称与现网 **100% 一致**；
> - `release.yml` 仅响应 `v*` Tag 与 `workflow_dispatch`，不受 PR Required Checks 约束，用单个 `preflight: uses: ./.github/workflows/_preflight.yml` 将三项前置门禁收拢为 **1 个入口节点**，彻底消灭 `3 × 3` 交叉连线。

### 2.2 拆分后的各 Workflow 规格与 DAG

#### ① `ci.yml` — 代码质量、覆盖率与编译（`CI`）
- **触发**：`push`（`branches: [main, dev]`）、`pull_request`（`branches: [main, dev]`）、`merge_group`
- **并发**：`group: ci-${{ github.ref }}`，`cancel-in-progress: true`
- **关键调整**：将原 `changes` job 中的 `macos_compile` 路径过滤下沉为 `static-analysis` 的第一步（补充只读权限 `pull-requests: read`），省掉独立的 `changes` runner 冷启动。

```text
static-analysis (Step 1: macos_compile 路径过滤) ──┬──▶ web-build
                                                   ├──▶ compile-linux
test-and-coverage ─────────────────────────────────┼──▶ compile-windows
        │                                          └──▶ compile-macos (PR 按 macos_compile; merge_group 必跑)
        └──▶ code-quality (SonarQube Cloud)
```

#### ② `packaging.yml` — 打包契约与干跑验证（`Packaging Verification`）
- **触发**：`pull_request`（`branches: [main, dev]`）、`merge_group`（**不包含 `workflow_dispatch`**，且**不加 workflow 级 `paths:` 过滤**）
- **并发**：`group: packaging-${{ github.ref }}`，`cancel-in-progress: true`
- **关键调整**：将 `macos_packaging` 路径过滤下沉为 `packaging-contract` 的第一步（补充只读权限 `pull-requests: read`），三端干跑统一使用 `dart-lang/setup-dart@v1`，形成极简 **1 → 3 星型拓扑**。

```text
packaging-contract (Step 1: macos_packaging 路径过滤) ──┬──▶ validate-packaging-linux   (setup-dart)
                                                       ├──▶ validate-packaging-windows (setup-dart)
                                                       └──▶ validate-packaging-macos   (setup-dart)
```

#### ③ `release.yml` — 桌面端打包、冒烟与草稿发布（`Release Desktop`） + `_preflight.yml`
- **触发**：`push`（`tags: ['v*']`）、`workflow_dispatch`（`inputs.platform`: `all | linux | windows | macos`）
- **并发**：`group: release-${{ github.ref }}-${{ inputs.platform || 'all' }}`，**`cancel-in-progress: false`**
- **权限**：顶层 `contents: read`；仅 `release` job 提权 `contents: write`
- **关键调整**：
  - 删除 `setup` job，各 `package-<p>` 直接使用条件：`if: github.event_name == 'push' || inputs.platform == 'all' || inputs.platform == '<p>'`；
  - `release` job 的 `needs` 仅保留 4 个 `smoke-test-*`（移除传递冗余的 3 个 `package-*`）。
  - `_preflight.yml`（`workflow_call`）并行执行 `static-analysis`、`test-and-coverage`（`publish-reports: false`，不发 PR 评论/Codecov）、`packaging-contract`，保持纯 `contents: read` 且零 Secret 依赖。

```text
preflight (uses: ./.github/workflows/_preflight.yml)
   ├──▶ package-linux   ──▶ smoke-test-debian ───────────────┐
   ├──▶ package-windows ─┬─▶ smoke-test-windows ─────────────┼──▶ release (Draft GitHub Release)
   │                     └─▶ smoke-test-windows-installer ───┤    (if: startsWith(github.ref, 'refs/tags/v'))
   └──▶ package-macos   ──▶ smoke-test-macos ────────────────┘
```

### 2.3 新旧 Job 名称与位置映射表

| 原 `ci.yml` Job ID | Check 显示名（保持不变） | 迁入位置 | 备注 |
|---|---|---|---|
| `static-analysis` | `Static Analysis` | `ci.yml` / `_preflight.yml` | `ci.yml` 内新增 Step 1 输出 `macos_compile` |
| `test-and-coverage` | `Test & Coverage` | `ci.yml` / `_preflight.yml` | `_preflight.yml` 下关闭报告评论与 Codecov |
| `code-quality` | `Code Quality (SonarQube Cloud)` | `ci.yml` | 与现网逻辑一致 |
| `web-build` | `Web build (static)` | `ci.yml` | 去除与 `static-analysis` 重复的检查 |
| `compile-{linux,windows,macos}` | `Compile ({linux,windows,macos})` | `ci.yml` | 依赖 `static-analysis` + `test-and-coverage` |
| `packaging-contract` | `Packaging contract` | `packaging.yml` / `_preflight.yml` | `packaging.yml` 内新增 Step 1 输出 `macos_packaging` |
| `validate-packaging-{linux,windows,macos}` | `Validate packaging ({linux,windows,macos})` | `packaging.yml` | 三端均采用 `setup-dart@v1` |
| `package-{linux,windows,macos}` | `Package ({linux,windows,macos})` | `release.yml` | 依赖 `preflight`，移除 `setup` 依赖 |
| `smoke-test-*`（4 个） | `Smoke test (...)` | `release.yml` | 各依赖对应的 `package-*` |
| `release` | `Draft GitHub Release` | `release.yml` | `needs` 收敛为 4 个 `smoke-test-*` |
| `setup` | `Resolve build matrix` | **删除** | 改用原生 `inputs.platform` 表达式 |
| `changes` | `Detect changed paths` | **删除** | 拆入 `static-analysis` 与 `packaging-contract` |

---

## 3. Composite Actions 与脚本抽离规格

### 3.1 6 个本地 Composite Actions

| Action 路径 | 输入参数 / 输出 | 核心职责 | 调用方 |
|---|---|---|---|
| `.github/actions/setup-flutter/action.yml` | `submodules`（默认 `true`）、`trust-container`（默认 `false`）、`pub-get`（默认 `true`） | 可选执行 `git config insteadOf` + `git submodule update --init --recursive --depth 1`；调用 `subosito/flutter-action@v2`（`.fvmrc`）；可选 `git config --global --add safe.directory`；可选 `flutter pub get` | `ci.yml`、`release.yml`、`_preflight.yml`、`deploy-web.yml`、`run-*` |
| `.github/actions/setup-fastforge/action.yml` | `link-fvm`（默认 `false`） | 当 `link-fvm: true` 时按 `runner.os` 自动处理（Linux/macOS 建立 `.fvm/versions/<ver>` 软链；Windows 重写 `distribute_options.yaml` 中的 `FLUTTER_ROOT`）；唯一一处执行 `dart pub global activate fastforge 0.6.12` | `release.yml`、`run-packaging-contract` |
| `.github/actions/setup-cloudflare/action.yml` | `install`（默认 `true`） | `actions/setup-node@v7`（Node 24 + `deploy/cloudflare/package-lock.json` 缓存）+ 可选 `npm ci`（`deploy/cloudflare`） | `ci.yml`（`static-analysis`、`web-build`）、`deploy-web.yml` |
| `.github/actions/run-static-analysis/action.yml` | 无 | 封装 `setup-flutter`、`dart format`、`flutter analyze --fatal-infos --fatal-warnings`、3 个 `tool/*` 子包 `dart analyze`、`actionlint`、`bloc lint`、`static_checks.dart`、`setup-cloudflare` + Workers 检查、`ruff` 与上传 `quality-report` | `ci.yml`、`_preflight.yml` |
| `.github/actions/run-test-coverage/action.yml` | `publish-reports`（默认 `true`）、`codecov-token`（默认 `''`） | 容器环境下 `setup-flutter` + `coverage.dart anchor` + `flutter test --coverage --test-randomize-ordering-seed random` + `coverage.dart report`；当 `publish-reports == 'true'` 时执行 `genhtml`、上传 `coverage-report`、更新 PR sticky 评论及上传 Codecov | `ci.yml`、`_preflight.yml` |
| `.github/actions/run-packaging-contract/action.yml` | 无 | `setup-flutter`（`submodules: false`）+ `setup-fastforge`（`link-fvm: false`）+ `dart tool/packaging/validate_packaging.dart` | `packaging.yml`、`_preflight.yml` |

### 3.2 抽离出的独立脚本

1. **`.github/scripts/package-windows.ps1`**
   - 接收 `-CrashIssueToken` 参数（从 `env:CRASH_ISSUE_TOKEN` 传入，避免命令行泄漏日志）。
   - 保留原 `ci.yml` 第 1117–1150 行的 3 次重试逻辑、`fastforge-package-<attempt>.log` 落盘，以及对 `error C\d{4}:`、`Invalid section tag`、`Compile aborted` 的确定性编译错误短路退出逻辑。
2. **`.github/scripts/verify-macos-universal.sh`**
   - 抽离原 `ci.yml` 第 1248–1283 行的 `lipo -info` 检查，校验 `build/macos/Build/Products/Release/*.app` 主可执行文件及 `Contents/Frameworks/*.framework` 均同时包含 `arm64` 与 `x86_64` 切片。

### 3.3 实施中的关键技术约束（避坑清单）

1. **Checkout 与 Composite Action 顺序**：GitHub Actions 必须在 `actions/checkout@v7` 之后才能解析本地 `./.github/actions/...`。因此所有调用本地 Action 的 job 必须先执行 `actions/checkout@v7`（不带 `submodules: recursive`），再由 `setup-flutter` 执行 HTTPS 重写与 `git submodule update --init --recursive --depth 1`；容器 job 在此时一并将 `$GITHUB_WORKSPACE` 加入 `safe.directory`。
2. **`dorny/paths-filter@v4` 必须先于 `actions/checkout` 执行**：`static-analysis` 与 `packaging-contract` 的 Step 1 直接运行 `dorny/paths-filter@v4`（`if: github.event_name == 'pull_request'`，配合 `pull-requests: read` 权限从 GitHub API 读取变更文件列表，规避浅克隆 diff 问题）。路径清单需同步覆盖新路径：
   - `macos_compile`（`ci.yml`）：保留 `.github/workflows/ci.yml`，补充 `.github/actions/setup-flutter/**`。
   - `macos_packaging`（`packaging.yml`）：将原 `.github/workflows/ci.yml` 更新为 `.github/workflows/packaging.yml` 与 `.github/actions/setup-fastforge/**`。
3. **Composite Action 语法红线**：
   - 每个 `run:` 步骤必须显式声明 `shell: bash` 或 `shell: pwsh`；
   - `action.yml` 内禁止直接引用 `${{ secrets.* }}`，`CODECOV_TOKEN` 必须通过 `inputs.codecov-token` 透传。

---

## 4. 顺带清理的冗余项与缺陷修复

1. **消除重复的静态检查**：
   - `packaging-contract` 移除对 `tool/packaging/dry_run` 的 `dart analyze`（已在 `static-analysis` 执行）；
   - `web-build` 移除对 `tool/web/builder` 的 `dart analyze` 与 `deploy/cloudflare` 的 `check:share-i18n` / `typecheck`（保留 `build_web.dart`、`npm test` 与 5 条 `dry-run:*` 校验）。
2. **统一纯 Dart 干跑环境**：`validate-packaging-linux` 与 `validate-packaging-windows` 与 `validate-packaging-macos` 对齐，改为 `dart-lang/setup-dart@v1`（`sdk: stable`，已确认满足 [tool/packaging/dry_run/pubspec.yaml](../../tool/packaging/dry_run/pubspec.yaml) 的 `sdk: ^3.13.0` 约束），省去每次干跑 ~2.1 GB Flutter SDK 的下载开销。
3. **修复发版并发互杀**：将发版流水线独立为 `release.yml` 并设置 `cancel-in-progress: false` + 含 `inputs.platform` 的并发分组，彻底与 PR / `main` 分支 CI 隔离。
4. **移除死代码与冗余依赖边**：删除 `setup` job 与 `changes` job；`release` job 去掉多余的 3 条 `package-*` 直接依赖。

---

## 5. `packaging_contract.dart` 与测试同步改造规格

[packaging_contract.dart](../../tool/packaging/packaging_contract.dart) 目前硬编码读取单一 `_ciPath = '.github/workflows/ci.yml'`，需要同步升级为面向拆分后多文件的校验视图：

| 原校验逻辑 | 改造后校验目标与方式 |
|---|---|
| `_parseCiMatrix` 解析 `setup` 里的 `matrix='[...]'` | **改为直接解析真实打包命令**：从 `.github/workflows/release.yml`（以及 `.github/scripts/package-windows.ps1`）提取 `fastforge:main package --platform=<p> --targets=<t>`，以实际执行目标作为单一事实源反查 `<platform>/packaging/<target>/make_config.yaml` 与 `release.yml` 的 `runs-on`（Linux 仍强制要求 `ubuntu-22.04`）。 |
| `_checkCiOrchestration` 校验 `packaging-contract`、`validate-packaging-*`、trigger 与互斥规则 | 改为校验 `.github/workflows/packaging.yml`：存在 `packaging-contract` 与 3 个 `validate-packaging-*`；`on:` 注册 `pull_request` 与 `merge_group` 且不包含 `workflow_dispatch`；调用 `ensure-inno-setup.ps1` 与 `install-appimagetool.sh`。 |
| 校验 `package-*` 存在性及前置依赖 `packaging-contract` | 改为校验 `.github/workflows/release.yml`（存在 `package-{linux,windows,macos}` 且均 `needs: preflight`，并调用 `_preflight.yml`）+ 校验 `.github/workflows/_preflight.yml` 包含 `packaging-contract`（内部调用 `./.github/actions/run-packaging-contract`）+ 校验 `release.yml` 调用 `ensure-inno-setup.ps1`、`install-appimagetool.sh` 与 `package-windows.ps1`。 |
| 校验 Windows 编译错误短路关键字 | 改为校验 `.github/scripts/package-windows.ps1` 包含 `error C\d{4}:`、`Invalid section tag` 与 `Compile aborted`。 |
| 校验 `fastforge` 激活版本唯一性 | 扫描 `.github/actions/setup-fastforge/action.yml` 与所有 `.github/workflows/*.yml`，确认全局仅存在一处激活命令且版本与本地 `GlobalFastforge` 一致。 |
| [packaging_contract_test.dart](../../test/packaging/packaging_contract_test.dart) | 更新 `running validation on workflow_dispatch is rejected` 等 fixture 路径为 `packaging.yml` / `release.yml` / `package-windows.ps1`，并补充针对 `release.yml` 真实 targets 解析与 `package-windows.ps1` 短路回归的测试用例。 |

---

## 6. 单 PR 实施文件清单与顺序

1. **新增脚本与 Actions**：创建 `.github/scripts/package-windows.ps1`、`.github/scripts/verify-macos-universal.sh` 及 `.github/actions/*` 下 6 个 `action.yml`。
2. **新增与重写 Workflows**：创建 `_preflight.yml`、`packaging.yml`、`release.yml`，重写瘦身 `ci.yml`，微调 `deploy-web.yml` 复用共享 Actions。
3. **同步重构契约与单测**：更新 [packaging_contract.dart](../../tool/packaging/packaging_contract.dart) 与 [packaging_contract_test.dart](../../test/packaging/packaging_contract_test.dart)。
4. **文档注释对齐**：更新 `.github/docker/ci-linux.Dockerfile` 与 `.github/workflows/ci-linux-image.yml` 顶部注释中对 `ci.yml` 的过期引用（如涉及 `package-linux` 已迁至 `release.yml`）。

---

## 7. 风险台账与缓解措施

| 风险 | 影响 | 缓解措施 |
|---|---|---|
| Required Checks 名称变更导致 PR 卡死 | 中（阻塞合并） | `ci.yml` 与 `packaging.yml` 严格保留现网 job `name:`，不使用带前缀的 `workflow_call`。 |
| 本地 Composite Action 放置于 `checkout` 之前报错 | 高（CI 启动失败） | 规范所有 job 以 `actions/checkout@v7` 为前置步骤（或 `dorny/paths-filter@v4` 放第一步后再 `checkout`）。 |
| `dorny/paths-filter` 误判或 fork PR 权限不足 | 中（macOS 门禁漏跑或失败） | 显式声明 `pull-requests: read`；`merge_group` 保持 fail-open（`macos_*` 默认 `true`）。 |
| `action.yml` 误写 `${{ secrets.* }}` 导致 `actionlint` 失败 | 低（编译期拦截） | 全部秘钥（如 `CODECOV_TOKEN`）通过 `inputs` 显式传入，由 `actionlint` 在本地提前拦截。 |
| `setup-dart@v1` 解析的稳定版 Dart 低于 `tool/packaging/dry_run` 要求 | 低（PR 干跑即暴露） | 当前 `dry_run` 约束为 `^3.13.0`，`setup-dart@v1` (`stable`) 可满足；若出现版本偏差可固定 `sdk` 版本。 |
| `release.yml` 与 `_preflight.yml` 在 PR 阶段未真实执行 | 中（Tag 发版才暴露） | 本地与 PR 阶段先用 `actionlint -color` 全量校验语法/表达式/输入输出，合并 `main` 后立即用 `workflow_dispatch` 实测单平台全链路。 |

---

## 8. 验收标准与回滚方案

### 8.1 验收标准

1. **本地静态与契约门禁全绿**：
   - `actionlint -color` 对全部 workflow 与 composite actions 报告 `0` issues；
   - `dart tool/packaging/validate_packaging.dart` 返回 `0` errors；
   - `flutter test test/packaging/packaging_contract_test.dart` 全部通过；
   - `dart format --output=none --set-exit-if-changed lib test tool` 与 `flutter analyze --fatal-infos --fatal-warnings` 通过。
2. **PR 远端检查**：
   - PR 上自动触发 `CI`（7 个 job）与 `Packaging Verification`（4 个 job），图形拓扑清晰无交叉蜘蛛网，所有 Required Checks 名称精确匹配并全部通过。
3. **合并后发版链路实测**：
   - 合入 `main` 后，手动触发一次 `Release Desktop`（`workflow_dispatch`, `platform: linux` 或 `all`），验证 `preflight` → `package-*` → `smoke-test-*` 完整跑通（不触发 `Draft GitHub Release`）。

### 8.2 回滚方案

- 本次采用**单 PR squash 合并**至 `main`，若合并后出现未预料的环境或权限问题，仅需在 GitHub 上对该合并提交发起一次 `git revert` PR 即可实现原子回滚，不存在拆分过渡期的中间状态。
