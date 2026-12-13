# CI 纯文档路径过滤替代 `[skip ci]` 技术方案

> 状态：已实施（2026-12-13）
> 分支：`docs/ci-docs-path-filtering-design`（基于 `origin/main@a7835bd`）
> 日期：2026-12-13
> 关联文档：[ci_workflow_split_design.md](./ci_workflow_split_design.md)、[ci_macos_queue_reduction_design.md](./ci_macos_queue_reduction_design.md)、[ci_coverage_and_static_analysis_design.md](./ci_coverage_and_static_analysis_design.md)、[web_static_deployment_design.md](./web_static_deployment_design.md)
> 适用范围：后续实施 PR 将涉及 [ci.yml](../../.github/workflows/ci.yml)、[packaging.yml](../../.github/workflows/packaging.yml)、[security.yml](../../.github/workflows/security.yml)、[deploy-web.yml](../../.github/workflows/deploy-web.yml) 与 [AGENTS.md](../../AGENTS.md)（外加 GitHub 仓库 Squash 设置纵深防御）；**本文档所在分支仅落盘设计，不修改任何代码、工作流或规则文件**。

---

## 0. 结论摘要

| # | 议题 | 已确认决策 |
|---|---|---|
| 1 | 根因定性 | PR #138（`a7835bd`）改动 `lib/`、`test/` 等 18 个文件，但合入 `main` 后 `CI`、`Security`、`Deploy Web (Cloudflare)` 全部未触发。直接原因是 PR #138 中间子提交 `20b44dc` 按 [AGENTS.md](../../AGENTS.md#L26) 写了 `[skip ci]`，而仓库 `Protect main` ruleset 强制 Squash Merge 且默认设置 `squash_merge_commit_message: "COMMIT_MESSAGES"` 将其标题拼入 `a7835bd` 提交正文，GitHub Actions 扫描整条提交消息后将整次代码合入静默跳过。 |
| 2 | 核心策略（方案 A） | **废除人工 `[skip ci]` 约定，全面改由 Workflow 路径过滤自动判定纯文档变更**。纯文档跳过逻辑下沉为 CI 基础设施的确定性规则，彻底消除人为漏标、误标或 Squash 正文污染风险。 |
| 3 | PR / Merge Queue 红线 | 严格遵守 [ci_workflow_split_design.md](./ci_workflow_split_design.md#L18) 既有红线：**绝不在 `on.pull_request` 与 `on.merge_group` 上使用 workflow 级 `paths:` / `paths-ignore:`**；PR 侧在保留 Required Check 名称不变的前提下，通过 Job 内 / 前置 `dorny/paths-filter@v4` 跳过耗时步骤或下游 Job，确保分支保护与 Merge Queue 永不卡 `pending`。 |
| 4 | `main` Push 零启动 | `push` 事件不涉及 PR Required Checks，直接在 [ci.yml](../../.github/workflows/ci.yml)、[security.yml](../../.github/workflows/security.yml)、[deploy-web.yml](../../.github/workflows/deploy-web.yml) 的 `on.push` 配置 `paths-ignore`（`docs/**`、`**/*.md`、`img/**`、`LICENSE`），纯文档合入 `main` 时零 runner 启动。 |
| 5 | `ci.yml` 补齐手动补跑 | 为 [ci.yml](../../.github/workflows/ci.yml) 增加 `workflow_dispatch`（含可选 `include_macos` 开关），并将 `concurrency.cancel-in-progress` 收窄为 `${{ github.event_name == 'pull_request' }}`，确保漏跑后可直接手动补齐 `main` 分支 SonarQube 基线且不被后续 PR 取消。 |
| 6 | `deploy-web.yml` 补齐 `*.md` | 将 [deploy-web.yml](../../.github/workflows/deploy-web.yml#L179) `resolve` 作业中的 `README*.md` 放宽为 `*.md`，修复修改 `AGENTS.md`、`.agents/**/*.md` 或子目录 `README.md` 搭配原生改动时仍误触发 Nightly Web 部署的漏洞。 |
| 7 | 仓库设置纵深防御 | 建议同步将 GitHub 仓库 Squash 默认正文 `squash_merge_commit_message` 从 `COMMIT_MESSAGES` 改为 `PR_BODY` 或 `BLANK`，阻断任意历史中间子提交关键字向 `main` 泄漏。 |
| 8 | 本次落盘边界 | 本文档所在分支仅提交设计文档 [ci_docs_path_filtering_design.md](./ci_docs_path_filtering_design.md)，不改动任何代码、Workflow 或 [AGENTS.md](../../AGENTS.md)。 |

---

## 1. 问题复盘与根因分析

### 1.1 `origin/main` 近期提交触发核验

自 PR #129（`40a8bf3`）引入 `[skip ci]` 规范以来，`origin/main` 最近 10 次提交的 GitHub Actions 实际触发统计如下：

| Commit | PR | 提交标题 | 改动性质 | `main` 触发 Workflow 数 | 实际状态 | 归因 |
|---|---|---|---|---:|---|---|
| **`a7835bd`** | **#138** | `feat(audio): resolve incoming accents by DXCC with per-round cache (#138)` | **代码 + 测试 + 文档（18 文件）** | **0** | **全部未触发** | **异常误跳过（Bug）** |
| `be3f4b1` | #137 | `docs(audio): define DXCC accent matching and early returns [skip ci] (#137)` | 仅 `docs/` | 0 | 未触发 | 预期跳过（标题含 `[skip ci]`） |
| `c7d7e7a` | #135 | `fix(security): remediate Drift stack detection and verify full WAF policies (#135)` | 代码 + CI + 安全 | 3 | CI / Security / Deploy Web | 正常触发 |
| `de572e9` | #136 | `docs(agents): require every PR to open ready for review [skip ci] (#136)` | 仅 `AGENTS.md` | 0 | 未触发 | 预期跳过（标题含 `[skip ci]`） |
| `730140d` | #134 | `docs(security): plan remediation for three CodeQL alerts [skip ci] (#134)` | 仅 `docs/` | 0 | 未触发 | 预期跳过（标题含 `[skip ci]`） |
| `ad4b976` | #133 | `fix(share): keep posters visible during language and theme changes (#133)` | 代码 | 3 | CI / Security / Deploy Web | 正常触发 |
| `51b77a9` | #132 | `docs(share): add poster loading state design for s.ssbrunner.com [skip ci] (#132)` | 仅 `docs/` | 0 | 未触发 | 预期跳过（标题含 `[skip ci]`） |
| `01c54bc` | #131 | `fix(web): align service worker update banner with page build id (#131)` | 代码 | 3 | CI / Security / Deploy Web | 正常触发 |
| `39f9bdb` | #130 | `fix(web): flush IME compositionend so callsign fields uppercase (#130)` | 代码 | 3 | CI / Security / Deploy Web | 正常触发 |
| `40a8bf3` | #129 | `docs(agents): require [skip ci] for docs-only commits [skip ci] (#129)` | 仅 `AGENTS.md` | 0 | 未触发 | 预期跳过（标题含 `[skip ci]`） |

结论：在未触发 CI 的 5 次更新中，#129、#132、#134、#136、#137 为纯文档变更，属于预期跳过；**真正出故障的是功能合入 `a7835bd`（PR #138）**，它修改了 `lib/` 与 `test/` 下的核心音频与状态机代码，却在合入 `main` 后被全部跳过，导致：
- `Deploy Web (Cloudflare)` 未运行，Nightly Web（`https://nightly.ssbrunner.com`）未同步发布该次代码更新；
- `Security` 未在 `main` 上执行基线扫描与 SARIF 上传；
- `CI` 未运行，`SonarQube Cloud` 的 `main` 分支分析基线未更新。

### 1.2 `a7835bd` 误跳过的 4 环因果链

1. **规则粒度按单 Commit 要求打标**：[AGENTS.md](../../AGENTS.md#L26) 规定“当某个 commit 仅修改文档文件时，在 commit message 中加入 `[skip ci]`”。
2. **功能 PR 的中间提交携带了 `[skip ci]`**：PR #138 包含 4 个 commit，其中第 3 个提交 `20b44dc` 仅更新设计文档状态，因此按规范提交为：
   ```text
   docs(audio): mark DXCC accent resolution design as implemented [skip ci]
   ```
   PR 分支的第 4 个提交 `0120e01`（HEAD）不含 `[skip ci]`，因此 PR 合并前的 `CI`、`Security`、`Packaging Verification` 均正常触发并通过（代码质量本身已在 PR 门禁通过）。
3. **Squash Merge 把子提交标题拼接进了 `main` 提交正文**：`Protect main` ruleset（`id: 6116566`）强制 `allowed_merge_methods: ["squash"]`，同时 GitHub 仓库默认设置：
   - `squash_merge_commit_title: "COMMIT_OR_PR_TITLE"`
   - `squash_merge_commit_message: "COMMIT_MESSAGES"`
   PR #138 以 Squash 方式合并为 `a7835bd` 时，GitHub 自动把 4 个子提交消息拼入 `a7835bd` 的正文，使正文出现 `* docs(audio): mark DXCC accent resolution design as implemented [skip ci]`。
4. **GitHub Actions 扫描整条提交消息**：对于 `push` 事件，GitHub Actions 会检查 HEAD commit 的**完整消息（标题 + 正文）**。只要任意一行出现 `[skip ci]`、`[ci skip]`、`[no ci]`、`[skip actions]` 或 `[actions skip]`，即跳过该次 `push` 触发的所有 Workflow（`CI`、`Security`、`Deploy Web (Cloudflare)`）。

### 1.3 排查暴露的两项连带隐患

1. **`ci.yml` 缺少 `workflow_dispatch`**：[security.yml](../../.github/workflows/security.yml#L11) 与 [deploy-web.yml](../../.github/workflows/deploy-web.yml#L20) 均支持手动 `workflow_dispatch`，而 [ci.yml](../../.github/workflows/ci.yml#L13-L21) 未声明 `workflow_dispatch`，导致 `main` 漏跑后无法手动补跑 `CI` 与 `Code Quality (SonarQube Cloud)`。
2. **`deploy-web.yml` 的文档路径忽略列表遗漏 `AGENTS.md` 与嵌套 `*.md`**：[deploy-web.yml](../../.github/workflows/deploy-web.yml#L179) 的 `case` 分支仅忽略 `docs/*|README*.md|img/*|LICENSE|...`，未覆盖 `AGENTS.md`、`.agents/**/*.md` 及子目录 `README.md`（如 `deploy/cloudflare/README.md`、`tool/web/worker/README.md`）。该缺陷曾导致仅修改 `AGENTS.md` 的 PR #122（`335f4e3`）在合入 `main` 后仍触发 `Deploy Web (Cloudflare)`。

---

## 2. 设计原则与工程红线

1. **路径驱动唯一真相（Path-driven Truth）**：由 GitHub Actions 工作流根据变更文件路径自动决定是否跳过，**废除人工/Agent 在 commit message 或 PR 标题中写 `[skip ci]` 的约定**。
2. **PR / `merge_group` 绝对不使用 workflow 级 `paths:` / `paths-ignore:`**：严格沿用 [ci_workflow_split_design.md](./ci_workflow_split_design.md#L18) 与 [ci_macos_queue_reduction_design.md](./ci_macos_queue_reduction_design.md#L17) 的既有红线。若在 `on.pull_request` 或 `on.merge_group` 顶层使用路径过滤，被跳过的 Workflow 不会创建任何 Check Run，会导致分支保护 Required Checks 永远卡在 `Expected — Waiting for status to be reported`。
3. **Required Check 名称与 `packaging_contract` 零破坏**：所有现有 Job 的 `name:`（如 `Static Analysis`、`Test & Coverage`、`Packaging contract`、`Validate packaging (...)`、`Compile (...)`）保持 100% 不变；不引入会使 Check 名称增加 `<caller> / ` 前缀的 `workflow_call` 嵌套；保持对 [packaging_contract.dart](../../tool/packaging/packaging_contract.dart#L529-L624) 全部契约断言的兼容（`packaging.yml` 保持 `pull_request` + `merge_group`、禁止 `workflow_dispatch`）。
4. **Fail-Safe 白名单忽略 + Fail-Open 兜底**：仅显式忽略确认不参与构建、测试、打包与部署的纯文档集合；任何未列出的新路径一律默认跑满 CI。对 `merge_group`、`workflow_dispatch` 与 `schedule` 事件始终 Fail-Open 执行完整门禁。

---

## 3. 统一纯文档路径集合与过滤机制

### 3.1 统一忽略路径集合及仓库审计

四个 Workflow（`ci.yml`、`packaging.yml`、`security.yml`、`deploy-web.yml`）统一使用同一份纯文档忽略清单：

```yaml
- 'docs/**'
- '**/*.md'
- 'img/**'
- 'LICENSE'
```

仓库全量引用审计确认以下结论：
- **代码、测试与工具链无读取依赖**：对 `lib/`、`test/`、`tool/`、`deploy/`、`pubspec.yaml`、`sonar-project.properties` 的全量检索显示，没有任何测试、打包脚本、构建脚本或分析规则读取 `docs/**`、`*.md`、`img/**` 或根目录 `LICENSE`（工具源码注释中的文档链接不参与运行期校验）。
- **`LICENSE` 仅匹配根目录许可证文件**：字体与 Worker 目录下的第三方许可证（`fonts/LICENSE-NotoSansSC.txt`、`fonts/LICENSE-Iosevka.txt`、`tool/web/worker/LICENSE.stack_trace`）文件名与路径均不匹配根目录 `LICENSE`，其变更仍会正常触发全部检查。
- **YAML 配置文件不纳入忽略**：`.agents/skills/*.md` 属于 Markdown 文档，已被 `**/*.md` 覆盖；`.github/**`、`*.yaml`、`*.toml`、`*.properties` 等配置文件均不在忽略清单内，改动时会正常跑 CI。

### 3.2 `dorny/paths-filter@v4` 的否定模式陷阱（关键细节）

在 `pull_request` 侧使用 `dorny/paths-filter@v4` 判定“是否存在非文档变更（`code`）”时，**必须显式设置 `predicate-quantifier: 'some-with-excludes'`**，不能使用默认值 `'some'`。

原因：
- 默认的 `predicate-quantifier: 'some'` 对过滤列表中的所有模式执行**逻辑或（OR）**独立求值。如果写成：
  ```yaml
  code:
    - '**'
    - '!docs/**'
  ```
  在默认 `'some'` 模式下，只要文件不匹配 `docs/**`，单独一条 `'!docs/**'` 就会直接匹配；反之任何文件都会匹配 `'**'`，导致否定规则完全失效。
- 设置 `predicate-quantifier: 'some-with-excludes'` 后，语义变为：**至少匹配一条正向模式，且不匹配任何以 `!` 开头的排除模式**。
- 正确配置示例：
  ```yaml
  - name: Filter changed paths
    id: filter
    if: github.event_name == 'pull_request'
    uses: dorny/paths-filter@v4
    with:
      predicate-quantifier: 'some-with-excludes'
      filters: |
        code:
          - '**'
          - '!docs/**'
          - '!**/*.md'
          - '!img/**'
          - '!LICENSE'
  ```
- 兼容性确认：同一 step 中并存的纯正向过滤组（如 `ci.yml` 的 `macos_compile`、`packaging.yml` 的 `macos_packaging`）不含任何 `!` 排除规则，在 `some-with-excludes` 下的求值结果与 `some` 完全一致。此外，`dorny/paths-filter` 内部默认开启 dotfile 匹配（`dot: true`），`.github/**`、`.fvmrc`、`.agents/**` 等点目录文件均可被 `**` 与 `!**/*.md` 正确匹配。

### 3.3 `on.push` 与 Tag 推送语义说明

GitHub Actions 规定：在 `on.push` 中同时配置 `tags` 与 `paths-ignore` 时，**`paths-ignore` 仅对分支推送生效，对 Tag 推送（`refs/tags/v*`）自动不生效**。
- 这正好符合 [deploy-web.yml](../../.github/workflows/deploy-web.yml#L16-L19) 的预期：即便发版 Tag（`vX.Y.Z`）打在一个仅补充了 `docs/release/*` 的提交上，Tag 推送依然会正常触发稳定版 Web 部署，不会被 `paths-ignore` 误拦截。

---

## 4. 各 Workflow、规范与仓库设置改造详设

### 4.1 `.github/workflows/ci.yml`

1. **触发器（[ci.yml](../../.github/workflows/ci.yml#L13-L21)）**：
   - 在 `on.push` 下增加 `paths-ignore`：
     ```yaml
     on:
       push:
         branches: [main, dev]
         paths-ignore:
           - 'docs/**'
           - '**/*.md'
           - 'img/**'
           - 'LICENSE'
       pull_request:
         branches: [main, dev]
       merge_group:
       workflow_dispatch:
         inputs:
           include_macos:
             description: Also run macOS compile check
             type: boolean
             default: false
     ```
2. **并发策略（[ci.yml](../../.github/workflows/ci.yml#L29-L31)）**：
   - 将 `cancel-in-progress: true` 改为与 [security.yml](../../.github/workflows/security.yml#L18) 一致的事件条件：
     ```yaml
     concurrency:
       group: ci-${{ github.ref }}
       cancel-in-progress: ${{ github.event_name == 'pull_request' }}
     ```
   - 避免手动在 `main` 补跑或快速连续合并时取消进行中的 `main` 分支 CI 与 SonarQube 基线报告。
3. **`static-analysis` 作业（[ci.yml](../../.github/workflows/ci.yml#L37-L85)）**：
   - `outputs` 新增 `code: ${{ steps.filter.outputs.code || steps.merge_group.outputs.code }}`。
   - Step 1 `dorny/paths-filter@v4` 增加 `predicate-quantifier: 'some-with-excludes'`，并在原有 `macos_compile` 旁新增 `code` 过滤组（`['**', '!docs/**', '!**/*.md', '!img/**', '!LICENSE']`）。
   - Step 2 `merge_group` 兜底同时输出 `code=true` 与 `macos_compile=true`：
     ```yaml
     run: |
       {
         echo "code=true"
         echo "macos_compile=true"
       } >> "$GITHUB_OUTPUT"
     ```
   - `Checkout` 与 `Run static analysis` 步骤增加步骤级条件：
     ```yaml
     if: github.event_name != 'pull_request' || steps.filter.outputs.code == 'true'
     ```
   - 效果：纯文档 PR 上 `Static Analysis` 约 5 秒内以 `success` 结束，无需 checkout 与 Flutter/analyze 环境初始化。
4. **`test-and-coverage` 作业（[ci.yml](../../.github/workflows/ci.yml#L89-L107)）——架构取舍说明**：
   - **可选方案对比**：
     - *方案 1（新增独立 `changes` 作业扇出）*：可让纯文档 PR 连 `ci-linux:22.04` 容器都不拉取，但会使每次代码 PR 多等待一次额外 runner 排队与冷启动（违背 [ci_workflow_split_design.md](./ci_workflow_split_design.md#L105) 消除独立 `changes` 作业的设计目标）。
     - *方案 2（推荐，作业内 Step 1 过滤）*：保持 `static-analysis` 与 `test-and-coverage` 零额外延迟完全并行。在 `test-and-coverage` 的 `Checkout` 前增加 Step 1 `dorny/paths-filter@v4`（仅 `github.event_name == 'pull_request'` 运行；该 job 已有 `pull-requests: write`，对 Fork PR 自动降级为只读亦可调用 PR files API）；随后 `Checkout` 与 `Run the coverage gate` 均门控为 `if: github.event_name != 'pull_request' || steps.filter.outputs.code == 'true'`。纯文档 PR 仅支付一次容器拉起（约 30 秒）即绿灯结束，不执行 `flutter test`、锚点生成与覆盖率上传。
5. **下游作业条件**：
   - `code-quality`（[ci.yml](../../.github/workflows/ci.yml#L114-L121)）：更新 `needs: [static-analysis, test-and-coverage]`（保持仅依赖上游，确保 `test-and-coverage` 未运行测试时也因 `code != 'true'` 跳过，不误传空覆盖率）及 `if:`：
     ```yaml
     if: >-
       always() && !cancelled() &&
       (github.event_name == 'workflow_dispatch' ||
         (github.event_name == 'push' && github.ref_type == 'branch') ||
         (github.event_name == 'pull_request' &&
           needs.static-analysis.outputs.code == 'true' &&
           github.event.pull_request.head.repo.full_name == github.repository))
     ```
   - `web-build`、`compile-windows`、`compile-linux`（[ci.yml](../../.github/workflows/ci.yml#L192-L315)）：各增加作业级 `if:`：
     ```yaml
     if: github.event_name != 'pull_request' || needs.static-analysis.outputs.code == 'true'
     ```
   - `compile-macos`（[ci.yml](../../.github/workflows/ci.yml#L317-L326)）：更新 `if:` 支持手动选择编译 macOS：
     ```yaml
     if: >-
       (github.event_name == 'pull_request' && needs.static-analysis.outputs.macos_compile == 'true') ||
       github.event_name == 'merge_group' ||
       (github.event_name == 'workflow_dispatch' && inputs.include_macos)
     ```
     （注意：`inputs.include_macos` 为 `boolean` 类型，`actionlint` 允许直接布尔求值，无需 `== 'true'` 字符串比较。）

### 4.2 `.github/workflows/packaging.yml`

1. **触发器保持不变**（[packaging.yml](../../.github/workflows/packaging.yml#L20-L23)）：仍仅监听 `pull_request`（`branches: [main, dev]`）与 `merge_group`，不加 workflow 级 `paths-ignore`、不加 `workflow_dispatch`，完整保留 [packaging_contract.dart](../../tool/packaging/packaging_contract.dart#L554-L592) 全部静态契约检查。
2. **`packaging-contract` 作业**（[packaging.yml](../../.github/workflows/packaging.yml#L35-L75)）：
   - `outputs` 新增 `code: ${{ steps.filter.outputs.code || steps.merge_group.outputs.code }}`。
   - Step 1 `dorny/paths-filter@v4` 设置 `predicate-quantifier: 'some-with-excludes'`，在 `macos_packaging` 旁新增 `code` 过滤组（`['**', '!docs/**', '!**/*.md', '!img/**', '!LICENSE']`）。
   - Step 2 `merge_group` 兜底输出 `code=true` 与 `macos_packaging=true`。
   - `Checkout` 与 `Validate the packaging contract` 增加 `if: github.event_name != 'pull_request' || steps.filter.outputs.code == 'true'`。
3. **三端干跑作业**：
   - `validate-packaging-windows` 与 `validate-packaging-linux`（[packaging.yml](../../.github/workflows/packaging.yml#L77-L125)）更新 `if:` 为：
     ```yaml
     if: >-
       (github.event_name == 'pull_request' && needs.packaging-contract.outputs.code == 'true') ||
       github.event_name == 'merge_group'
     ```
   - `validate-packaging-macos`（[packaging.yml](../../.github/workflows/packaging.yml#L164-L173)）已由纯正向清单 `macos_packaging` 门控（仅含 `macos/packaging/**`、`pubspec.yaml` 等），纯文档 PR 自动为 `false`，无需额外改动。

### 4.3 `.github/workflows/security.yml`

1. **触发器（[security.yml](../../.github/workflows/security.yml#L3-L11)）**：
   - 在 `on.push` 下增加 `paths-ignore`：
     ```yaml
     on:
       push:
         branches: [main]
         paths-ignore:
           - 'docs/**'
           - '**/*.md'
           - 'img/**'
           - 'LICENSE'
     ```
2. **新增轻量前置作业 `changes`**：
   - `security.yml` 中的 `web-artifacts` 需要完整 `setup-flutter` 与 `build_web.dart` 构建（约 7 分钟），`codeql` 矩阵包含 3 个并行 runner，再加上 `osv-scanner` 共 5 个 runner。
   - 在 `security.yml` 顶部新增 `changes` 作业（`runs-on: ubuntu-latest`，`permissions: { contents: read, pull-requests: read }`，无需 checkout，耗时约 5 秒）：
     - `pull_request` 时用 `dorny/paths-filter@v4`（`predicate-quantifier: 'some-with-excludes'`）计算 `code`；
     - 非 `pull_request`（`push`、`schedule`、`workflow_dispatch`）由兜底 step 恒输出 `code=true`。
3. **下游作业门控**：
   - `codeql`、`web-artifacts`、`osv-scanner` 均增加 `needs: [changes]` 与：
     ```yaml
     if: github.event_name != 'pull_request' || needs.changes.outputs.code == 'true'
     ```
   - 效果：纯文档 PR 省去全部 5 个安全扫描 runner 与 Web 编译，仅 `changes` 耗时 ~5 秒完成；定期 `schedule` 与手动 `workflow_dispatch` 不受影响。

### 4.4 `.github/workflows/deploy-web.yml`

1. **触发器（[deploy-web.yml](../../.github/workflows/deploy-web.yml#L16-L19)）**：
   - 在 `on.push` 下增加 `paths-ignore`：
     ```yaml
     on:
       push:
         branches: [main]
         tags: ['v*']
         paths-ignore:
           - 'docs/**'
           - '**/*.md'
           - 'img/**'
           - 'LICENSE'
     ```
   - 收益：纯文档更新合入 `main` 时连 `resolve` 作业都不再启动；稳定版 `vX.Y.Z` Tag 推送按 GitHub 语义不受 `paths-ignore` 影响。
2. **修复 `resolve` 作业内部文档匹配遗漏（[deploy-web.yml](../../.github/workflows/deploy-web.yml#L178-L184)）**：
   - 将第 179 行的 `README*.md` 改为 `*.md`（同时保留对 `AGENTS.md`、`.agents/**/*.md`、子目录 `README.md` 的兜底忽略）：
     ```bash
     docs/*|*.md|img/*|LICENSE|windows/*|macos/*|linux/*|android/*|ios/*|tool/packaging/*|deploy/cloudflare/crash-proxy/*|deploy/cloudflare/share/*|deploy/cloudflare/test/*|deploy/cloudflare/waf/*|deploy/cloudflare/scripts/*)
       ;;
     ```
   - 修复意义：即便某次混合合入同时改动了 `windows/**`（原生桌面代码）与 `AGENTS.md`（或子目录 `README.md`），因为被 `paths-ignore` 放行进入 `resolve`，修改后仍能准确判定为无需部署 Web（`deploy_web=false`），不再误触发 Nightly 部署。
3. **保留 Web 专属逃生开关**：[deploy-web.yml](../../.github/workflows/deploy-web.yml#L151) 的 `[skip web]` / `[skip nightly]` 仍保留，用于代码改动确实无需刷新 Nightly Web 的极端人工控制场景。

### 4.5 无需修改的 Workflow

- [ci-linux-image.yml](../../.github/workflows/ci-linux-image.yml)：已通过 `on.push.paths` 精确限定仅在 `.github/docker/ci-linux.Dockerfile` 与 `.github/workflows/ci-linux-image.yml` 变更时触发。
- [release.yml](../../.github/workflows/release.yml) 与 [_preflight.yml](../../.github/workflows/_preflight.yml)：仅响应 `v*` Tag 与手动 `workflow_dispatch`，不响应分支或 PR。

### 4.6 `AGENTS.md` 规范更新

更新 [AGENTS.md](../../AGENTS.md#L22-L27) `## Commits & Staging` 章节：
1. **删除**原有的“Skip CI for docs-only commits”条款；
2. **新增禁止条款**：明确禁止在常规 commit message、PR 标题或 PR 正文中加入 `[skip ci]`、`[ci skip]`、`[no ci]`、`[skip actions]` 或 `[actions skip]`；说明纯文档变更的 CI 跳过已由 `.github/workflows/` 中的路径过滤规则自动保证。

### 4.7 仓库配置纵深防御（GitHub Repository Settings）

虽然废除 `[skip ci]` 后正常开发流程不会再产出跳过标记，但仍建议通过 GitHub 仓库设置补上一道防呆隔离：
- 位置：`Settings -> General -> Pull Requests -> Allow squash merging`
- 调整：`squash_merge_commit_message` 从 `COMMIT_MESSAGES` 改为 **`PR_BODY`** 或 **`BLANK`**。
- 作用：即便未来有人手工或外部贡献者在某个中间子提交里意外写了 `[skip ci]`，合并进 `main` 时的 Squash 提交正文也不会包含子提交信息，彻底封堵“子提交关键字污染 `main`”的路径。

> **实施结论（2026-12-13）**：实际落地为 `squash_merge_commit_title: PR_TITLE` + `squash_merge_commit_message: BLANK`（GitHub 只接受 `PR_TITLE` 与 `PR_BODY` / `BLANK` / `COMMIT_MESSAGES` 的组合，`COMMIT_OR_PR_TITLE` 只能配 `COMMIT_MESSAGES`）。选择 `BLANK` 而非 `PR_BODY` 的原因见 §6.5 发现 1。

---

## 5. 全场景触发矩阵与收益对比

### 5.1 改造后全场景行为矩阵

| 场景 | `CI`（`ci.yml`） | `Packaging Verification`（`packaging.yml`） | `Security`（`security.yml`） | `Deploy Web`（`deploy-web.yml`） |
|---|---|---|---|---|
| **纯文档 PR** | `Static Analysis` / `Test & Coverage` 秒级短路绿灯；其余 5 个 Job `skipped` | `Packaging contract` 秒级短路绿灯；三端干跑 `skipped` | `changes` (~5s) 绿灯；其余 5 个扫描 Job `skipped` | 不触发 |
| **代码 PR / 混合 PR**（含文档子提交） | **全量运行**（`macos` 按路径过滤） | **全量运行**（`macos` 按路径过滤） | **全量运行** | 不触发 |
| **纯文档 Push 到 `main` / `dev`** | **0 启动**（`paths-ignore` 直接忽略） | 不触发（仅 PR / `merge_group`） | **0 启动**（`paths-ignore` 直接忽略） | **0 启动**（`paths-ignore` 直接忽略） |
| **代码 / 混合 Push 到 `main`**（含文档子提交） | **全量运行**（除 `Compile (macos)`） | 不触发 | **全量运行**（更新 `main` 安全基线） | 按改动路径部署 Nightly / Share |
| **`merge_group`（未来启用 Merge Queue）** | 全量 Fail-Open（含 `Compile (macos)`） | 全量 Fail-Open（含 macOS 干跑） | 不触发 | 不触发 |
| **手动 `workflow_dispatch`** | **新增支持**（可选 `include_macos`） | 禁止（保持打包契约互斥） | 全量运行 | 按选择渠道与目标部署 |

### 5.2 资源与稳定性收益

- **彻底根除误跳过**：无论 PR 包含多少个仅改文档的中间提交，合入 `main` 后都会严格依据变更文件集合触发 CI、安全扫描与 Nightly Web 部署。
- **纯文档 PR 算力大幅下降**：每份设计/规范类 PR 从原来跑满 **16 个 runner**（含 Windows/Linux/macOS 编译干跑、Web 构建、3 路 CodeQL、SonarQube、OSV-Scanner）降至仅运行 3–4 个轻量门控，且不触发外部 SonarQube / Codecov / PR 覆盖率评论。
- **纯文档 `main` Push 零消耗**：无需再靠人工记忆加 `[skip ci]`，实现 100% 确定的 `0 runner` 跳过。

---

## 6. 实施顺序、验收清单与当前补救

### 6.1 实施顺序（单 PR 交付）

> **注意**：实施本方案的代码 PR **切勿**在标题或任何 commit 中带 `[skip ci]`（实施 PR 修改 `.github/workflows/**` 与 `AGENTS.md`，必须正常经过 PR 门禁与合入 `main` 验证）。

1. **一次性修改以下 5 个文件**：
   - [ci.yml](../../.github/workflows/ci.yml)
   - [packaging.yml](../../.github/workflows/packaging.yml)
   - [security.yml](../../.github/workflows/security.yml)
   - [deploy-web.yml](../../.github/workflows/deploy-web.yml)
   - [AGENTS.md](../../AGENTS.md)
2. **同步在 GitHub 仓库设置中调整** `squash_merge_commit_message` 为 `PR_BODY` 或 `BLANK`（可在 PR 合并前或合并后立刻调整）。

### 6.2 验收清单

**本地 / PR 静态门禁：**
- [x] `actionlint` 校验通过（无表达式类型错误、未定义 output 或权限缺失）——v1.7.7（启用 shellcheck）对全部工作流报告 0 issue；
- [x] `dart test test/packaging/packaging_contract_test.dart` 全部通过（验证 `packaging.yml` 未违反契约）——12 项契约测试通过；
- [x] PR 检查中 `Static Analysis`、`Test & Coverage`、`Code Quality (SonarQube Cloud)`、`Packaging contract` 等所有 Required Check 名称与现有分支保护规则一致——PR #140 全部检查通过，Job 名称未改动。

**远端端到端实测（实施 PR 合入 `main` 后执行 4 组验证）：**
1. **纯文档 PR**：提一个仅改 `docs/` 的 PR，确认无 `[skip ci]` 仍能秒级全绿，且 `Test & Coverage` 不跑 Flutter 测试、`Code Quality` / `Web build` / `Compile` / `CodeQL` / `Validate packaging (*)` 均 `skipped`。见 §6.5 组 1。
2. **纯文档合入 `main`**：合并上述纯文档 PR，确认 `main` 上 0 个 Workflow 启动。见 §6.5 组 2。
3. **混合 PR（含纯文档子提交）合入 `main`**：提一个“代码提交 + 纯文档子提交”的 PR 并合并，确认 `main` 正常触发 `CI`、`Security`、`Deploy Web (Cloudflare)`。见 §6.5 组 3。
4. **手动补跑验证**：在 GitHub Actions 页面或通过 `gh workflow run ci.yml --ref main` 验证 `ci.yml` 的 `workflow_dispatch` 能正常完成 `main` 分支全量检查与 SonarQube 报告上传。见 §6.5 组 4。

### 6.3 对当前 `a7835bd`（PR #138）的立即补救

在实施本方案前，可通过以下手动命令补齐 `a7835bd` 在 `main` 上遗漏的 Nightly Web 部署与安全扫描（其中 `CI` / SonarQube `main` 基线将在实施 PR 合入 `main` 时自动补齐）：

```bash
gh workflow run deploy-web.yml --ref main -f channel=nightly -f target=web
gh workflow run security.yml --ref main
```

### 6.4 长期维护约定

- 四个 Workflow 中的纯文档忽略清单（`docs/**`、`**/*.md`、`img/**`、`LICENSE`）需保持同步，YAML 注释中应互指说明。
- 若未来任何代码、测试、打包脚本或网站资源开始直接读取 `docs/**`、`*.md`、`img/**` 或 `LICENSE` 中的文件，必须同步将该路径从四个 Workflow 的忽略清单中移出。

### 6.5 合入后验证记录（2026-12-13，`main@a7eae46`）

实施 PR [#140](https://github.com/SSBContestRunner/ssb_runner/pull/140) 以 `feat(ci)` 之外的类型 `ci(workflows)` 单一提交合入 `main` 后，逐项执行 §6.2 的远端验证：

| 验证组 | 场景 | 证据 | 结果 |
|---|---|---|---|
| 组 3 | 混合 PR 合入 `main` | `CI` run [49104412217](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49104412217)、`Security` run [49104412232](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49104412232)、`Deploy Web` run [49104412305](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49104412305) | 三个 Workflow 均被触发（不再被任何关键字静默跳过）；`Security` 全绿；`Deploy Web` 被自身正文中的跳过标记关闭，见发现 1 |
| 组 4 | `workflow_dispatch` 手动补跑 `ci.yml` | run [49107800930](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49107800930)（`gh workflow run ci.yml --ref main`） | `Static Analysis` / `Test & Coverage` / `Code Quality` / `Web build` / `Compile (windows, linux)` 全量执行，`Compile (macos)` 按默认 `include_macos=false` 跳过 |
| 组 1 | 纯文档 PR | 本记录所在的 [PR #141](https://github.com/SSBContestRunner/ssb_runner/pull/141) 首个提交 | `Static Analysis` 8s、`Packaging contract` 5s、`Test & Coverage` 22s（仅支付一次容器拉起）、`Security` 的 `Changes` 5s；不跑 Flutter 测试、不生成锚点、不上传覆盖率。`Code Quality` / `Web build` / `Compile (*)` / `Validate packaging (*)` / 三个 CodeQL 分片 / `OSV-Scanner` 全部 `skipped` |
| 组 2 | 纯文档 PR 合入 `main` | 本记录所在 PR 的合并提交 | `main` 上 `CI` / `Security` / `Deploy Web` 均 0 次启动（`paths-ignore` 生效） |

**发现 1：`PR_BODY` 会把 PR 正文里的跳过标记带进 `main` 的提交正文。**
首次合入时将 `squash_merge_commit_message` 设为 `PR_BODY`，而 PR #140 的正文为了说明逃生开关写到了 `[skip web]` / `[skip nightly]` 字面量，于是这两个标记随 Squash 正文进入 `a7eae46`，`deploy-web.yml` 的 `resolve` 作业按设计判为“提交消息要求跳过 Nightly Web”，Nightly 部署被自身文档关闭（`reason=commit message requested skipping web nightly`）。结论：`PR_BODY` 只是把污染源从子提交搬到了 PR 正文，仍属人工约定；已改为 `PR_TITLE` + `BLANK`。保留的 Web 逃生开关（`[skip web]` / `[skip nightly]`）此后只能出现在 PR 标题（Squash 提交标题）或直接提交的消息中，写在 PR 正文不再生效。

**发现 2：`main` 首轮 `Test & Coverage` 失败与本方案无关。**
首次 `main` 运行时 `test/ui/main_app/main_app_test.dart` 在测试已完成后报 `Bad state: Cannot add event while adding stream.`（`flutter_tools` 的 `FlutterPlatform._startTest` 收尾竞态），同一次重跑即通过，属于既有偶发；同一提交在 PR #140 上 1435 项测试全部通过。

**§6.3 补救结果**：`gh workflow run deploy-web.yml --ref main -f channel=nightly -f target=web` 已执行并成功（run [49104536910](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49104536910)），`https://nightly.ssbrunner.com` 已包含 `a7835bd` 的音频改动；`Security` 基线由组 3 的 `push` 运行补齐，无需额外手动 dispatch。`CI` / SonarQube `main` 基线由组 3、组 4 的运行补齐。
