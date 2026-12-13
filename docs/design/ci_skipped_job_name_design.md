# GitHub Actions 跳过作业名称表达式未求值分析与修复方案

> 状态：待实施（设计已确认，2026-12-13）
> 分支：`docs/ci-skipped-job-name-design`（基于 `origin/main@446fe3f`）
> 日期：2026-12-13
> 关联 CI Run：[49104536910](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49104536910)（`Deploy Web (Cloudflare)`，`workflow_dispatch`，`channel=nightly` / `target=web`）
> 对照 CI Run：[49079907260](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49079907260)（`main` push，仅触发 `deploy-share`）、[49104412305](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49104412305)（`main` push，三个部署 Job 全跳过）、[49108125681](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49108125681)（`Security`，纯文档 PR，跳过 `codeql`）
> 关联文档：[ci_docs_path_filtering_design.md](./ci_docs_path_filtering_design.md)、[web_static_deployment_design.md](./web_static_deployment_design.md)、[ci_workflow_split_design.md](./ci_workflow_split_design.md)
> 适用范围：后续实施 PR 将涉及 [.github/workflows/deploy-web.yml](../../.github/workflows/deploy-web.yml) 与 [.github/workflows/security.yml](../../.github/workflows/security.yml)；**本文档所在分支仅落盘设计，不修改任何代码、工作流或规则文件**。

---

## 0. 结论摘要

| # | 议题 | 已确认决策 |
|---|---|---|
| 1 | 现象与定性 | Run [49104536910](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49104536910) 中出现 `Deploy crash-proxy (${{ needs.resolve.outputs.channel }})` **不是语法错误，也不是部署逻辑 Bug**，而是 GitHub Actions 的已知平台行为（纯 UI/API 展示层瑕疵）。 |
| 2 | 根本原因 | 当 Job 的 `if:` 条件求值为 `false` 并被标记为 `skipped` 时，GitHub Actions 直接短路该 Job 的初始化与上下文求值，**不解析 `jobs.<job_id>.name` 中的任何 `${{ ... }}` 表达式**（无论引用 `needs.*`、`matrix.*`、`inputs.*` 还是 `github.*`），直接渲染 YAML 原始模板字符串（上游已知问题 `actions/runner#1215`）。 |
| 3 | 全仓库排查范围 | 审计仓库全部 7 个 Workflow 后，仅发现 **3 处**含动态表达式且带 `if:` 的 Job：[.github/workflows/deploy-web.yml](../../.github/workflows/deploy-web.yml#L223) 的 `deploy-crash-proxy`（L223）与 `deploy-web`（L291），以及 [.github/workflows/security.yml](../../.github/workflows/security.yml#L68) 的 `codeql`（L68）。其余 5 个 Workflow 均使用纯静态 Job 名，不受影响。 |
| 4 | 核心策略（方案 A） | **Job 名静态化 + 顶层 `run-name` 与 Summary 补齐上下文**：<br>1. `deploy-web.yml` 将 `deploy-crash-proxy` 与 `deploy-web` 改为静态名（`Deploy crash-proxy`、`Build & deploy web`），在 Workflow 顶层增加 `run-name` 展示手动参数与 Tag 名称，在 `resolve` Job 写入 `$GITHUB_STEP_SUMMARY`，并在实际执行的部署 Step 名称中附带通道标识。<br>2. `security.yml` 将 `codeql` 的 `name` 由 `CodeQL (${{ matrix.language }})` 改为静态 `CodeQL`，利用 GitHub Actions 对矩阵作业自动追加矩阵值的原生行为，保持运行期 Check 名零变更同时消除跳过时的字面量泄漏。 |
| 5 | 契约与分支保护影响 | `tool/` 与 `test/` 中无任何契约或测试依赖上述两个 Workflow 的 Job 名称；`deploy-web.yml` 不触发 `pull_request` / `merge_group`，不影响 PR Required Checks；`security.yml` 改为静态 `name: CodeQL` 后运行期 Check 名仍为 `CodeQL (javascript-typescript)`、`CodeQL (python)`、`CodeQL (actions)`，与现状 100% 一致。 |
| 6 | 本次落盘边界 | 本文档所在分支仅新增 [ci_skipped_job_name_design.md](./ci_skipped_job_name_design.md)，不修改任何代码或 Workflow 文件。 |

---

## 1. 问题复盘与根因分析

### 1.1 Run `49104536910` 实证核验

对 Run [49104536910](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49104536910) 的执行元数据与 `resolve` Job 日志核验如下：

- **触发方式**：`workflow_dispatch`（分支 `main`，提交 `a7eae46`）。
- **输入参数**：`INPUT_CHANNEL=nightly`、`INPUT_TARGET=web`、`INPUT_ENABLE_PROXY=true`。
- **`resolve` Job（`151050021797`）输出**：
  - `Deployment plan: manual dispatch (nightly / web)`
  - `channel=nightly`、`deploy_web=true`、`deploy_crash_proxy=false`、`deploy_share=false`。
- **四个 Job 的实际结果与渲染名称对照**：

| Job ID | Workflow 中的 `name:` 定义 | `if:` 条件结果 | `conclusion` | GitHub Actions 实际渲染名称 | 归因 |
|---|---|---|---|---|---|
| `resolve` | `Resolve deployment plan` | （无条件执行） | `success` | `Resolve deployment plan` | 静态名正常 |
| `deploy-web` | `Build & deploy web (${{ needs.resolve.outputs.channel }})` | `true` | `success` | `Build & deploy web (nightly)` | **执行了，表达式正常求值** |
| `deploy-share` | `Deploy share landing page (s.ssbrunner.com)` | `false` | `skipped` | `Deploy share landing page (s.ssbrunner.com)` | 静态名，跳过时仍正常 |
| `deploy-crash-proxy` | `Deploy crash-proxy (${{ needs.resolve.outputs.channel }})` | `false` | `skipped` | `Deploy crash-proxy (${{ needs.resolve.outputs.channel }})` | **被跳过，表达式未求值，直接输出模板原文** |

关键对比：`deploy-web` 与 `deploy-crash-proxy` 使用了**完全相同的表达式写法** `${{ needs.resolve.outputs.channel }}`，且 `resolve` 已正常输出 `channel=nightly`。唯一差异在于 `deploy-web` 实际运行而 `deploy-crash-proxy` 被跳过。

### 1.2 GitHub Actions 平台根因机制

在 GitHub Actions 调度与执行模型中（对应上游公开问题 `actions/runner#1215`）：

1. 当一个 Job 的 `if:` 条件求值为 `false` 时，调度层直接将该 Job 标记为 `skipped` 并短路后续上下文初始化（`steps` 为空，不分配 Runner）。
2. 因为 Job 不会运行，GitHub Actions **跳过对 `jobs.<job_id>.name` 中所有 `${{ ... }}` 表达式的求值**（包括 `needs.*`、`matrix.*`、`inputs.*`、`github.*` 等上下文）。
3. 最终存入 Run 元数据并展示在 Actions 界面及 API 返回中的，是 YAML 文件里未经插值的原始模板字符串。

### 1.3 全仓库 7 个 Workflow 排查矩阵

对 [.github/workflows/](../../.github/workflows) 下全部 7 个 Workflow 进行检索，结果如下：

| Workflow 文件 | 含动态表达式的 `job.name` | 条件跳过情况 | 历史 Run 实证 | 是否受影响 |
|---|---|---|---|---|
| [.github/workflows/deploy-web.yml](../../.github/workflows/deploy-web.yml) | `deploy-crash-proxy`（L223）：`Deploy crash-proxy (${{ needs.resolve.outputs.channel }})`<br>`deploy-web`（L291）：`Build & deploy web (${{ needs.resolve.outputs.channel }})` | 均带 `if: needs.resolve.outputs.deploy_* == 'true'` | Run `49104536910`、`49079907260`（仅跑 `deploy-share` 时 `deploy-web` 与 `deploy-crash-proxy` 均暴露字面量）、`49104412305`（全跳过时两者均暴露字面量） | **是（2 处）** |
| [.github/workflows/security.yml](../../.github/workflows/security.yml) | `codeql`（L68）：`CodeQL (${{ matrix.language }})` | 带 `if: github.event_name != 'pull_request' \|\| needs.changes.outputs.code == 'true'` | Run `49108125681`（纯文档 PR 跳过扫描，渲染为 `CodeQL (${{ matrix.language }})`） | **是（1 处）** |
| [.github/workflows/_preflight.yml](../../.github/workflows/_preflight.yml) | 无 | 无条件 | — | 否 |
| [.github/workflows/ci.yml](../../.github/workflows/ci.yml) | 无（全部为静态名称） | 各 Job 带 `if:` | — | 否 |
| [.github/workflows/ci-linux-image.yml](../../.github/workflows/ci-linux-image.yml) | 无（仅 step 级 `inputs` 使用表达式，Job 名为静态） | 无条件 | — | 否 |
| [.github/workflows/packaging.yml](../../.github/workflows/packaging.yml) | 无（全部为静态名称） | 各 Job 带 `if:` | — | 否 |
| [.github/workflows/release.yml](../../.github/workflows/release.yml) | 无（全部为静态名称） | 各 Job 带 `if:` | — | 否 |

---

## 2. 方案对比与否决项说明

### 2.1 备选方案对比

| 方案 | 做法 | 优点 | 缺点 | 结论 |
|---|---|---|---|---|
| **方案 A（推荐）** | 1. `deploy-web.yml` 将 `deploy-crash-proxy` 与 `deploy-web` 改为纯静态 Job 名；<br>2. 在顶层增加 `run-name` 展示手动 `channel / target` 与 Tag 名；<br>3. `resolve` Job 输出 `$GITHUB_STEP_SUMMARY`，部署 Step 保留通道标识；<br>4. 顺手将 `security.yml` 的 `codeql` 改为静态 `name: CodeQL`。 | 彻底消除所有跳过 Job 的字面量泄漏；同时解决手动触发运行在 Actions 列表里全显示为通用名称的问题；运行期信息完整无损。 | 改动比单纯删表达式多约 15 行配置；`run-name` 的 `main` push 回退行为需在合入后做一次实证确认。 | **采纳** |
| 方案 B | 仅去掉 `deploy-web.yml` 两个 Job `name:` 中的 `(${{ needs.resolve.outputs.channel }})`。 | 改动极小（仅 2 行），零风险。 | 无法在 Actions 列表或展开的 Job 标题中直接区分本次部署目标渠道。 | 不采纳 |
| 方案 C | 接受现状，不做任何修改。 | 零改动。 | UI 长期残留 `${{ ... }}` 原文，易被误判为 Workflow 表达式写错或上下文丢失。 | 不采纳 |

### 2.2 明确不采用的无效 / 反模式做法

后续维护中应避免以下两类看似可行但实际有缺陷的改法：

1. **在 `job.name` 中用 `${{ inputs.channel }}` 或 `${{ github.ref }}` 替换 `${{ needs.resolve.outputs.channel }}`**：**无效**。只要 Job 被 `if:` 跳过，GitHub Actions 不会求值 `job.name` 中的**任何**表达式，换成 `inputs.*` 或 `github.*` 同样会原样输出模板文本。
2. **去掉 Job 级 `if:`，把条件判断下放到 Job 内每个 Step**：虽然能让 `job.name` 求值，但会导致无需部署的 Job（如仅部署 `web` 时的 `deploy-crash-proxy` 与 `deploy-share`）依然申请并启动 `ubuntu-latest` Runner，白白浪费构建时间与 CI 配额，得不偿失。

---

## 3. 方案 A 详细设计（后续实施蓝图）

### 3.1 `deploy-web.yml` 改造细则

#### 3.1.1 Job 名称静态化

与同文件中已是静态命名的 `deploy-share`（`Deploy share landing page (s.ssbrunner.com)`）对齐，将两个条件 Job 改为纯静态名称：

- `deploy-crash-proxy`（[.github/workflows/deploy-web.yml#L223](../../.github/workflows/deploy-web.yml#L223)）：
  `name: Deploy crash-proxy`
- `deploy-web`（[.github/workflows/deploy-web.yml#L291](../../.github/workflows/deploy-web.yml#L291)）：
  `name: Build & deploy web`
- `deploy-share`（[.github/workflows/deploy-web.yml#L375](../../.github/workflows/deploy-web.yml#L375)）：
  保持 `name: Deploy share landing page (s.ssbrunner.com)` 不变。

#### 3.1.2 Workflow 顶层 `run-name` 设计与多行提交消息陷阱规避

**平台约束**：
- `run-name` 在 Workflow 启动时**无条件求值一次**，不存在因 Job 跳过而泄漏原文的问题。
- `run-name` 仅支持 `github`、`inputs`、`vars` 上下文（**不可用 `needs`、`env`、`secrets`**）。
- **严禁在 `run-name` 中直接插值 `github.event.head_commit.message`**：本仓库 `main` 分支强制 Squash Merge（见 [ci_docs_path_filtering_design.md](./ci_docs_path_filtering_design.md#L58)），合并提交消息包含多行正文；在 `run-name` 中直接插入含换行符的提交消息会导致格式错误或显示异常。

**推荐主方案**：利用 GitHub Actions 官方约定——当 `run-name` 求值为**空字符串或纯空白**时，系统自动回退为事件默认标题（对于 `push` 事件，即 commit 首行标题；注意避免手写 `head_commit.message` 的换行陷阱）：

```yaml
run-name: >-
  ${{
    github.event_name == 'workflow_dispatch'
      && format('Deploy Web ({0} / {1})', inputs.channel, inputs.target)
      || (startsWith(github.ref, 'refs/tags/') && format('Deploy Web ({0})', github.ref_name) || '')
  }}
```

各触发路径效果：
- **`workflow_dispatch`**：显示 `Deploy Web (nightly / web)`、`Deploy Web (stable / all)` 等，彻底解决当前手动运行在 Actions 列表全部显示为通用 `Deploy Web (Cloudflare)`、无法一眼区分渠道与目标的痛点。
- **Tag 推送（`refs/tags/v*`）**：显示 `Deploy Web (v0.4.0)` 或 `Deploy Web (v0.4.0-alpha01)`。故意直接使用 `github.ref_name` 而非统一标成 `stable`，避免将 prerelease tag（如 `v0.4.0-alpha01`，会被 `resolve` 跳过）误标为 `stable`。
- **`main` 分支 `push`**：表达式求值为 `''`，自动回退显示该次合并提交的首行标题（`main` push 在当前工作流逻辑下固定对应 `nightly` 渠道）。

> **备选回退方案（合入后验收保底）**：如果 GitHub Actions 线上实测对表达式求值为 `''` 的 `run-name` 回退显示为 Workflow `name:`（即 `Deploy Web (Cloudflare)`）而非 commit 首行标题，则在后续验证中将最后分支的 `''` 改为显式 `'Deploy Web (nightly)'` 即可，不影响任何执行逻辑。

#### 3.1.3 `resolve` Job 写入 `$GITHUB_STEP_SUMMARY`

在 `resolve` Job 的 `Decide channel and targets` 步骤末尾（[.github/workflows/deploy-web.yml#L219-L220](../../.github/workflows/deploy-web.yml#L219-L220) 之后），向 `$GITHUB_STEP_SUMMARY` 追加精简的部署计划摘要表：

```bash
{
  echo "### Deployment Plan"
  echo ""
  echo "| Field | Value |"
  echo "|---|---|"
  echo "| Channel | \`$channel\` |"
  echo "| Wrangler env | \`${wrangler_env:-production}\` |"
  echo "| Deploy web | \`$deploy_web\` |"
  echo "| Deploy crash-proxy | \`$deploy_crash_proxy\` |"
  echo "| Deploy share | \`$deploy_share\` |"
  echo "| Reason | $reason |"
} >> "$GITHUB_STEP_SUMMARY"
```

这样在 Workflow Run 总览页面即可直接看到本次解析出的渠道、环境与各目标开关，无需点进 `resolve` 步骤日志。

#### 3.1.4 执行态部署 Step 保留通道标识

将渠道标识下沉到真正执行部署的 Step `name:` 中：

- `deploy-crash-proxy`（[.github/workflows/deploy-web.yml#L240](../../.github/workflows/deploy-web.yml#L240)）：
  `name: Deploy crash-proxy Worker (${{ needs.resolve.outputs.channel }})`
- `deploy-web`（[.github/workflows/deploy-web.yml#L361](../../.github/workflows/deploy-web.yml#L361)）：
  `name: Deploy static web Worker (${{ needs.resolve.outputs.channel }})`

原理：Step 仅在所属 Job 实际运行时才会创建并渲染（Job 被跳过时 `steps` 为 `[]`），因此绝对不会出现未求值的表达式字面量，同时展开执行日志时仍能清晰核对部署目标渠道。

### 3.2 `security.yml` 同步改造细则

将 [.github/workflows/security.yml#L68](../../.github/workflows/security.yml#L68) 的 `codeql` Job 名称由：

```yaml
  codeql:
    name: CodeQL (${{ matrix.language }})
```

改为纯静态名称：

```yaml
  codeql:
    name: CodeQL
```

**原理与零回归保障**：
- GitHub Actions 对定义了 `strategy.matrix` 且 `job.name` **不包含任何 `${{ ... }}` 表达式**的 Job，会在实际展开运行矩阵时**自动将矩阵参数追加到 Job 名称末尾**。
- 因此，在正常代码 PR / `main` push / 定时扫描执行时，生成的 3 个 Check 名称依然是 `CodeQL (javascript-typescript)`、`CodeQL (python)`、`CodeQL (actions)`，与现状完全一致。
- 而在纯文档 PR 被 `if:` 跳过时，不再因表达式未求值而渲染出 `CodeQL (${{ matrix.language }})`，而是干净地显示为 `CodeQL`。

### 3.3 兼容性、契约与分支保护核验

1. **工具与测试引用审计**：全量检索 `tool/` 与 `test/` 目录，确认不存在引用 `Deploy crash-proxy`、`Build & deploy web`、`CodeQL (` 等 Job 名称的测试或打包契约（[packaging_contract.dart](../../tool/packaging/packaging_contract.dart) 不涉及这两个 Workflow）。
2. **分支保护 Required Checks**：
   - `deploy-web.yml` 仅监听 `push` 与 `workflow_dispatch`，不监听 `pull_request` / `merge_group`，不参与 PR 分支保护检查。
   - `security.yml` 改动后运行期 Check 名称不变（仍为 `CodeQL (javascript-typescript)`、`CodeQL (python)`、`CodeQL (actions)`），不破坏任何现有分支保护或扫描汇总视图。
3. **代码行为零变更**：两处改动均仅涉及展示元数据（`run-name`、`job.name`、Step 展示名与 `$GITHUB_STEP_SUMMARY`），不改变任何触发条件、路径过滤逻辑、部署参数或安全扫描范围。

---

## 4. 后续实施与验收清单

### 4.1 后续实施范围

- 仅修改两个文件：
  1. [.github/workflows/deploy-web.yml](../../.github/workflows/deploy-web.yml)
  2. [.github/workflows/security.yml](../../.github/workflows/security.yml)

### 4.2 验收测试用例

| # | 触发场景 | 预期可观测结果 |
|---|---|---|
| 1 | `deploy-web.yml` 手动 `workflow_dispatch`（`channel=nightly`, `target=web`） | Run 标题显示 `Deploy Web (nightly / web)`；被跳过的 `Deploy crash-proxy` 与 `Deploy share landing page (s.ssbrunner.com)` 均无 `${{ ... }}`；`resolve` 的 Summary 展示完整计划表；`Build & deploy web` 内的部署 Step 显示 `Deploy static web Worker (nightly)`。 |
| 2 | `deploy-web.yml` `main` 分支 `push`（仅改动 `share` 或仅改动非 Web 路径） | 被跳过的 `Build & deploy web` 与 `Deploy crash-proxy` 无 `${{ ... }}` 字面量；核验 `run-name` 在 `main` push 时是否正确回退为 commit 首行标题（若回退为 Workflow 名则改用备选 `'Deploy Web (nightly)'`）。 |
| 3 | `deploy-web.yml` Tag 推送（稳定 Tag 或 prerelease Tag） | Run 标题显示 `Deploy Web (<tag>)`，prerelease Tag 不会被误标为 `stable`。 |
| 4 | `security.yml` 纯文档 PR 与代码 PR 对照 | 纯文档 PR 跳过时显示 `CodeQL`（无 `${{ matrix.language }}`）；代码 PR 实际执行时正常展开为 `CodeQL (javascript-typescript)`、`CodeQL (python)`、`CodeQL (actions)`。 |
