# CI run 49116491432 失败分析：PR #149 `Static Analysis` 失败根因与修复方案

> 分析时间：2026-12-13
> 关联 PR & 分支：PR [#149](https://github.com/SSBContestRunner/ssb_runner/pull/149)（`feat/challenge-active-display`）
> 关联 CI run：[49116491432](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49116491432)（`pull_request` #149，2026-12-13T13:38:25Z 起）
> 失败 job：[Static Analysis / 151087839635](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49116491432/job/151087839635)
> 被验证提交：`49e6620 feat(challenge): preserve challenge context during active runs`
> 关联设计文档：[同题挑战开始 RUN 后挑战信息保持与实时对比展示设计](../design/challenge_active_display_design.md)
> 实施状态：**方案已落盘（待代码实施，本文档提交不修改任何代码）**

---

## 0. 结论摘要

PR #149 当前唯一标红的检查是 **`CI / Static Analysis`**（运行 34 秒后失败）。其余所有独立检查均已通过：

- `CI / Test & Coverage`（6m27s）与 `CI / Code Quality (SonarQube Cloud)`（1m36s）、`SonarCloud Code Analysis`（50s）均已通过；
- 所有 `Security`（`Changes`、`CodeQL`、`OSV-Scanner`）与 `Packaging Verification` 检查均已通过；
- `CI / Web build (static)` 与 `CI / Compile (linux / windows / macos)` 因 `needs: [static-analysis, test-and-coverage]` 被跳过。

由于 `Static Analysis` 的第一步 `Check formatting` 以 `exit code 1` 中断，[run-static-analysis/action.yml](../../.github/actions/run-static-analysis/action.yml) 中后续所有静态检查步骤在 CI 上被跳过。使用与 CI 相同的 Flutter `3.50.2` 工具链在本地补跑全量静态检查后，确认本次提交在 `Static Analysis` 门禁中 **实际存在 3 个独立阻断项**（而 `flutter analyze --fatal-infos --fatal-warnings` 与 `deploy/cloudflare` 的 i18n / typecheck / Biome / 单元测试均已通过）：

1. **`dart format` 格式不匹配**：8 个本 PR 修改的 Dart 文件不符合 `page_width: 80` 规则（CI 直接报错点）。
2. **`bloc_lint` 报 `avoid_public_fields`**：[settings_cubits.dart](../../lib/ui/main_page/settings_cubits.dart) 中 `ContestSettingCubit` 与 `TrainingOptionsCubit` 暴露了公开字段 `final ContestManager? contestManager;`。
3. **高阶静态检查 `Complexity guard rails` 失败**：[session_panel.dart](../../lib/ui/main_page/session_panel.dart) 中 `_SessionCard.build` 超出 80 行全局上限，且已有基线债务 `_SessionStatsBlock.build` 的圈复杂度与行数双双超出记录基线。

---

## 1. 本轮 CI 作业结果与本地全量静态检查对照

### 1.1 PR #149 全量 Check 状态

| Check 名称 | 结果 | 耗时 | 说明 |
| --- | --- | --- | --- |
| `CI / Static Analysis` | **失败** | 34s | 第一步 `Check formatting` 失败，后续步骤 skipped |
| `CI / Test & Coverage` | 通过 | 6m27s | 单元测试与覆盖率门禁均通过 |
| `CI / Code Quality (SonarQube Cloud)` | 通过 | 1m36s | SonarQube Cloud 质量门禁通过 |
| `SonarCloud Code Analysis` | 通过 | 50s | — |
| `CI / Web build (static)` | 跳过 | — | 依赖 `static-analysis` |
| `CI / Compile (windows / linux / macos)` | 跳过 | — | 依赖 `static-analysis` |
| `Security / Changes`、`CodeQL (*)`、`OSV-Scanner` | 通过 | 2s–8m33s | 含 `CodeQL (compiled Web assets)` |
| `Packaging Verification / Packaging contract`、`Validate packaging (windows / linux)` | 通过 | 24s–36s | `Validate packaging (macos)` 按预期 skipped |

### 1.2 `Static Analysis` 内部各步骤排查对照

对照 [run-static-analysis/action.yml](../../.github/actions/run-static-analysis/action.yml) 的所有步骤：

| 步骤 | CI 结果 | 本地复现（Flutter `3.50.2`） | 说明 |
| --- | --- | --- | --- |
| `Check formatting` | **失败** | **失败** | `Formatted 459 files (8 changed)` |
| `Analyze` (`flutter analyze --fatal-infos --fatal-warnings`) | 跳过 | 通过 | `No issues found!` |
| `Analyze the independent Dart packages` | 跳过 | 未触及 | 本 PR 未修改 `tool/**` |
| `Lint the workflows (actionlint)` | 跳过 | 未触及 | 本 PR 未修改 `.github/**` |
| `Lint the Bloc/Cubit layer (bloc_lint)` | 跳过 | **失败** | 2 个 `avoid_public_fields` 错误 |
| `High-level static checks` (`tool/ci/bin/static_checks.dart`) | 跳过 | **失败** | 2 个 `Complexity guard rails` 错误 |
| `Type-check and lint the Cloudflare Workers package` | 跳过 | 通过 | `check:share-i18n`、`typecheck`、`lint`、`npm test`（56 tests）全过 |
| `Lint the Python helper scripts (ruff)` | 跳过 | 未触及 | 本 PR 未修改 `tool/**/*.py` |

---

## 2. 根因剖析与证据

### 2.1 `Check formatting` 失败（CI 直接报错点）

- **执行命令**：`dart format --output=none --set-exit-if-changed lib test tool`（项目在 [analysis_options.yaml](../../analysis_options.yaml) 中固定了 `page_width: 80`）。
- **失败输出**：`Formatted 459 files (8 changed)`，`exit code 1`。
- **涉及文件（共 8 个，均为本 PR 修改文件）**：
  1. [lib/ui/main_page/challenge_accept_dialog.dart](../../lib/ui/main_page/challenge_accept_dialog.dart)
  2. [lib/ui/main_page/challenge_armed_banner.dart](../../lib/ui/main_page/challenge_armed_banner.dart)
  3. [lib/ui/main_page/session_panel.dart](../../lib/ui/main_page/session_panel.dart)
  4. [lib/ui/main_page/settings_sheet.dart](../../lib/ui/main_page/settings_sheet.dart)
  5. [test/contest_challenge_flow_test.dart](../../test/contest_challenge_flow_test.dart)
  6. [test/share_ui_test.dart](../../test/share_ui_test.dart)
  7. [test/ui/main_page_layout_test.dart](../../test/ui/main_page_layout_test.dart)
  8. [test/ui/settings_sheet_test.dart](../../test/ui/settings_sheet_test.dart)

---

### 2.2 `bloc_lint` 报 `avoid_public_fields`（被跳过但必挂）

- **执行命令**：`bloc lint lib test`
- **失败输出**：

```text
error[avoid_public_fields]: Avoid public fields.
 --> lib/ui/main_page/settings_cubits.dart:47
  |
  |   final ContestManager? contestManager;
  |   ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  = hint: Prefer using the `state` to hold all public fields.
 docs: https://bloclibrary.dev/lint-rules/avoid_public_fields

error[avoid_public_fields]: Avoid public fields.
 --> lib/ui/main_page/settings_cubits.dart:155
  |
  |   final ContestManager? contestManager;
  |   ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  = hint: Prefer using the `state` to hold all public fields.
 docs: https://bloclibrary.dev/lint-rules/avoid_public_fields
```

- **根因**：[ContestSettingCubit](../../lib/ui/main_page/settings_cubits.dart#L36-L48) 与 [TrainingOptionsCubit](../../lib/ui/main_page/settings_cubits.dart#L141-L156) 在新增可选依赖时，构造函数直接使用了 `this.contestManager`，使 `contestManager` 成为 `Cubit` 的公开字段，违反 `bloc_lint` 的 `avoid_public_fields` 规则（同文件第 158–161 行已有对 `_durationController` / `_durationFocusNode` 采用私有字段的同类注释说明）。通过全局检索确认，`lib/` 与 `test/` 中没有任何外部调用方读取这两个 Cubit 的 `.contestManager` 属性。

---

### 2.3 高阶静态检查 `Complexity guard rails` 失败（被跳过但必挂）

- **执行命令**：`(cd tool/ci && dart run bin/static_checks.dart --repo ../..)`
- **门禁策略**（[tool/ci/static_checks.yaml](../../tool/ci/static_checks.yaml#L72-L82)）：`max_cyclomatic: 15`、`max_nesting: 4`、`max_lines: 80`；已录入 `baseline` 的历史超标函数在任意维度上不得恶化。
- **违规 1：`_SessionCard.build` 超出 80 行上限**
  - 位置：[lib/ui/main_page/session_panel.dart:59](../../lib/ui/main_page/session_panel.dart#L59-L167)
  - 报错：`[complexity] _SessionCard.build exceeds the limits (CC 12 > 15, nesting 2 > 4, 97 lines > 80). Split it up.`
  - 根因：本 PR 在 `ValueListenableBuilder` 内部新增了 `activeRun`、`activeChallenge`、`displayChallenge`、`standbyMinutes` 推导与条件间距控制，使函数长度增至 97 行，触发全局 80 行限制。
- **违规 2：`_SessionStatsBlock.build` 突破历史基线**
  - 位置：[lib/ui/main_page/session_panel.dart:883](../../lib/ui/main_page/session_panel.dart#L883-L1072)
  - 基线记录（[tool/ci/static_checks.yaml:254-258](../../tool/ci/static_checks.yaml#L254-L258)）：`cyclomatic: 3, nesting: 3, lines: 184`
  - 报错：`[complexity] _SessionStatsBlock.build got worse (now CC 6, nesting 3, 186 lines; recorded CC 3, nesting 3, 184 lines). Existing debt may not grow.`
  - 根因：函数内部新增了 3 处 `activeTarget != null` 条件分支（第 910、975、978 行）并嵌入 `_ChallengeLiveTargetRow`，导致圈复杂度由 3 升至 6（+3）、行数由 184 升至 186（`dart format` 后还会再增 3 行），触发“存量债务禁止恶化”门禁。
- **其他高阶静态检查**：`Architecture layering`、`Import cycles`、`Dead files`、`Ignore audit` 全部通过。

---

## 3. 推荐修复方案（待代码实施）

建议按以下步骤在同一分支 `feat/challenge-active-display` 上完成修复（先重构，再统一格式化）：

### 步骤 1：将 Cubit 的 `contestManager` 字段改为私有（解决 `bloc_lint`）

在 [lib/ui/main_page/settings_cubits.dart](../../lib/ui/main_page/settings_cubits.dart) 中，对 `ContestSettingCubit` 和 `TrainingOptionsCubit` 分别做如下调整：

1. 保留构造函数签名中的命名参数 `{ContestManager? contestManager}`，确保所有调用方与测试零改动；
2. 将公开字段 `final ContestManager? contestManager;` 改为私有 `final ContestManager? _contestManager;`；
3. 在初始化列表赋值 `_contestManager = contestManager`，并将类内部的读写引用同步更新为 `_contestManager`。

### 步骤 2：拆分 `session_panel.dart` 中的两个超限 `build` 方法（解决复杂度门禁）

1. **拆分 `_SessionCard.build`（目标控制在 `CC <= 15, nesting <= 4, lines <= 80`）**：
   - 将 `ValueListenableBuilder` 内的状态推导（`issues` / `pendingReplay` / `pendingChallenge` / `activeChallenge` / `displayChallenge` / `totalDuration`）提取为私有 helper 或轻量不可变视图模型，或将卡片 `Container` + `Column` 主体提取为独立私有子组件（例如 `_SessionCardBody`）；
   - 确保拆分后的 `_SessionCard.build` 与新提取的函数/子组件均不超过 `CC 15 / nesting 4 / 80 lines`。
2. **拆分 `_SessionStatsBlock.build` 并清理 `baseline` 条目**：
   - 将顶部“有效分 / 原始分与更正数”一行（[session_panel.dart](../../lib/ui/main_page/session_panel.dart#L909-L974)）与底部“速率 + QSO / 系数”指标区（[session_panel.dart](../../lib/ui/main_page/session_panel.dart#L977-L1067)）分别提取为独立私有子组件（例如 `_SessionScoreSummaryRow` 与 `_SessionMetricsRow`），使 `_SessionStatsBlock.build` 及各子组件全部降到全局阈值以内（`CC <= 15, nesting <= 4, lines <= 80`）。
   - **关键注意点（防踩坑）**：根据 [complexity.dart](../../tool/ci/lib/src/static/complexity.dart#L137-L152) 的判定逻辑，只要函数仍留在 `baseline` 中，门禁会逐项与旧基线比较（`cyclomatic > limit.cyclomatic || nesting > limit.nesting || lines > limit.lines`）。即使行数已降到 80 行以下，若 `_SessionStatsBlock.build` 仍留在 `baseline` 且重构后 `CC` 为 4（大于旧基线 `3`），检查依然会失败。因此将其拆分到全局阈值以内后，**必须同步从 [tool/ci/static_checks.yaml](../../tool/ci/static_checks.yaml#L254-L258) 中移除 `_SessionStatsBlock.build` 的 `baseline` 条目**。

### 步骤 3：统一执行格式化（解决 `dart format`）

在步骤 1、2 的代码与配置改动完成后再执行格式化，避免后续编辑再次破坏排版：

```bash
fvm dart format lib test tool
```

---

## 4. 本地验证与回归清单

推送代码修复提交前，建议在分支本地依次运行以下命令并确认全部通过（exit code 0）：

```bash
# 1. 格式检查
fvm dart format --output=none --set-exit-if-changed lib test tool

# 2. Dart/Flutter 静态分析
fvm flutter analyze --fatal-infos --fatal-warnings

# 3. Bloc/Cubit lint
PATH=".fvm/flutter_sdk/bin:$PATH" "$HOME/.pub-cache/bin/bloc" lint lib test

# 4. 高阶静态检查（含复杂度门禁与基线检查）
(cd tool/ci && fvm dart run bin/static_checks.dart --repo ../..)

# 5. 相关测试回归
fvm flutter test \
  test/contest_challenge_flow_test.dart \
  test/settings/settings_cubits_test.dart \
  test/share_ui_test.dart \
  test/ui/main_page_layout_test.dart \
  test/ui/settings_sheet_test.dart
```

推送后，`CI / Static Analysis` 通过将自动解除上游阻塞，触发此前跳过的 `CI / Web build (static)` 与 `CI / Compile (windows / linux / macos)` 进行端到端验证。
