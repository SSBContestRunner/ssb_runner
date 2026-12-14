# 严格质量门禁单 PR 全量归零实现方案（Strict Quality Gates Implementation Design）

> 状态：**已实施落地**。本方案已在分支 `feat/quality-gates-strict-impl` 完成实现，并通过 [PR #166: feat(quality): land the strict quality gates](https://github.com/SSBContestRunner/ssb_runner/pull/166)（目标分支 `release/v0.5.0`，关联 `Part of #160`）交付；剩余事项均为运行态运维项，详见 §9。
> 统筹定位：共享总跟踪 Issue（`#160`）下的 **PR 2**（即 PR #166），基于合入 [riverpod_3_migration_design.md](./riverpod_3_migration_design.md) PR 1 后的最新 `main` 一次性将全量存量债务归零并上线严格门禁；因目标分支为发布分支 `release/v0.5.0` 而非 `main`，PR 正文在发布分支合回 `main` 前保持 `Part of #160`。
> 分支：`docs/quality-gates-strict-implementation-design`（原基线 `origin/main@e82d9e4`，Flutter `3.50.2` / Dart `3.14.2`）
> 日期：`2026-12-14`
> 关联标准：[PR #156: docs(quality): define strict quality gate standards](https://github.com/SSBContestRunner/ssb_runner/pull/156)（已合入 `main@9513313`，`docs/design/quality_gates_strict.md`）
> 关联文档：[riverpod_3_migration_design.md](./riverpod_3_migration_design.md)、[ci_coverage_and_static_analysis_design.md](./ci_coverage_and_static_analysis_design.md)、[ci_code_quality_report_design.md](./ci_code_quality_report_design.md)、[test_coverage_95_design.md](./test_coverage_95_design.md)
> 关联实现：[static_checks.yaml](../../tool/ci/static_checks.yaml)、[coverage_thresholds.yaml](../../tool/ci/coverage_thresholds.yaml)、[complexity.dart](../../tool/ci/lib/src/static/complexity.dart)、[quality_report.dart](../../tool/ci/lib/src/static/quality_report.dart)、[ci.yml](../../.github/workflows/ci.yml)、[security.yml](../../.github/workflows/security.yml)

---

## 0. 结论摘要与已锁定决策（10/10 全部闭环）

| # | 决策议题 | 最终锁定结论 |
|---|---|---|
| 1 | **交付形态与统筹顺序** | 在统一共享跟踪 Issue 下按 **2 个顺序 PR** 统筹交付：**PR 1**（`refactor/riverpod-3-state-management`）先完成 Riverpod 3 迁移且所有新增/改动代码前瞻合规；**PR 2**（本方案）基于 PR 1 合入后的 `main` **单 PR 一次性将全量存量债务清零并上线全部严格门禁**：实施 PR 合并时，仓库内 `complexity.baseline` / `frozen` = **0**、`file_metrics.frozen` = **0**、`architecture.allow` = **0**、`cycles.allowed` = **0**、`ignores.frozen` = **0**。（运行窗口补充：实际交付的 PR 2 即 PR #166 目标分支为发布分支 `release/v0.5.0`，正文保持 `Part of #160`，待发布分支合回 `main` 后再改为 `Closes #160`，见 §9.2。） |
| 2 | **`max_params ≤ 4` 口径** | **全量一视同仁**：所有普通函数、方法、构造器（含 Widget 构造器，`super.key` 计入 1 参）与 `copyWith` 一律严格 `≤ 4`，无任何类别豁免。 |
| 3 | **UI 层与状态层三方依赖白名单** | `lib/ui/**` 允许 UI 框架层依赖（`flutter`、`material_ui`、`flutter_riverpod`、`toastification`、`qr`；`flutter_bloc` 与 `bloc_lint` 已在 PR 1 移除）；禁止底层包（`drift`、`sqlite3`、`shared_preferences`、`catcher_2`、`flutter_soloud`、`glint_audio_pure`、`archive`、`xml`、`logger`）直接进入 `lib/ui/**`（PR 1 已清除 `drift`/`shared_preferences` 2 处，本 PR 清零剩余 **3 处 `catcher_2`**）。同时 `domain_forbidden` 禁止 `lib/state/**`/`riverpod`，`state_forbidden` 禁止 `lib/state/**` 导入 `lib/ui/**`、`material_ui`、`flutter/widgets\|material\|cupertino`、`toastification`、`drift`、`sqlite3`、`catcher_2`。 |
| 4 | **分支覆盖率门禁** | 开启 `flutter test --coverage --branch-coverage` 并硬达标 **≥ 90.0%**，不设 `frozen_min_percent` 妥协兜底；通过补齐分支测试一次达标。 |
| 5 | **共享总跟踪 Issue** | 统筹启动时通过 `gh issue create --assignee wafer-li` 创建唯一总跟踪 Issue：PR 1 使用 `Part of #<issue>` 关联，PR 2（本方案）使用 `Closes #<issue>` 关闭即代表全量迁移与债务归零完成。（运行窗口补充：发布窗口内 PR 2 即 PR #166 实际目标分支为 `release/v0.5.0`，正文保持 `Part of #160`，待发布分支合回 `main` 后再切换为 `Closes #160`，见 §9.2。） |
| 6 | **Widget `build` 行数上限** | 按 PR #156 §5 区分：Widget `build` 方法逻辑行 **≤ 80 行**，其余所有函数/方法/构造器逻辑行 **≤ 50 行**。 |
| 7 | **`fan-in ≥ 20` 核心文件稳定性** | PR 1 已在锁定前完成 `app_settings.dart` 与 `app_database.dart` 的 Riverpod 适配；本 PR 2 作为一次性债务清偿，允许原子更新 `app_logger.dart`、`app_settings.dart`、`app_database.dart` 的拆分与公开签名（本仓 `publish_to: none`）；自 PR 2 之后的下一 PR 起通过 AST 公开签名比对永久锁定“只增不改”。 |
| 8 | **反作弊 `bool` 与 `dynamic` 红线** | 禁止位置 `bool` 参数（现有 14 处改命名参数或枚举）及控制流多布尔旗标参数，允许单语义命名状态参数（如 `bool enabled`）；`lib/` 中 45 处显式 `dynamic` 全部替换为 `Object?` / `Map<String, Object?>`。 |
| 9 | **PR #156 标准文档状态更新** | PR #156（`docs/design/quality_gates_strict.md`）已于 `9513313` 合入 `main`；本 PR 2 合入时同步更新 `docs/design/quality_gates_strict.md` 状态头与 §15 为“已全量实施（0 基线）”状态。 |
| 10 | **Flaky 与工程运行态指标（计时解耦）** | **≤ 300s 单平台耗时门禁仅统计单次全量 `flutter test --coverage --branch-coverage` 执行耗时**；PR 对新增/修改测试的 5 轮随机序复跑放在独立步骤中执行（不占用 300s 单次门禁预算，避免大型重构 PR 因复跑误触发超时）+ 新增定时/手动 100 轮 `.github/workflows/flake-check.yml`（PR 2 合入前手动跑绿 1 次）；二进制体积回归（≤ 3%）与冷启动回归（> 10% 阻断）的采集对比脚本与基线文件已随本 PR 落地，但首个基线目前仍是空载荷 `{}`，须在各平台用 `--write-baseline` 采集后另行提交锁定，在此之前这两项门禁仅输出提示、不阻断（见 §9.2）；发布后崩溃率（< 0.1% 会话）归属 Cloudflare `crash-proxy` 发布后 SLO。 |

---

## 1. 现状实测全量归零总账（PR 1 前基线：`main@e82d9e4`）

> **与 PR 1 衔接说明**：下表为 PR 1 实施前在 `main@e82d9e4` 的全量扫描快照。PR 1 合入 `main` 后，将自动清零 `MainAppBootstrap`（27 参）、`TrainingOptions`（6 参 / 5 布尔运算符）、`QsoResult`（>4 参）、`qso_result_list_cubit.dart`（`drift` 导入）、`main_app_boot.dart`（`shared_preferences` 导入）以及 `session_panel.dart` / `qso_console.dart` 中的私有 Cubit，且新增的 `lib/state/**` 以 0 债务进入 PR 2。PR 2 开工前需基于 PR 1 合入后的 `main` 重跑一次 AST 扫描获取精确剩余待清零台账。

基于 `main@e82d9e4` 执行全量 AST 扫描、`static_checks.dart` 度量与依赖扫描，全量清零前的真实基线如下（含 PR 1 已提前消解项标注）：

| 维度 | PR #156 目标阈值 | `main@e82d9e4` 实测现状 | 待清零规模与关键热点 |
|---|---|---|---|
| **参数个数（全量一视同仁）** | 所有函数/方法/构造器/`copyWith` **≤ 4** | **140 处** > 4（82 构造器含 12 Widget 构造器、1 个 `copyWith`、57 普通函数/方法） | 最大 **34 参**（`SsbSimConfig.new` 与 `SsbSimConfig.copyWith`），其次 28 参（`SharePosterStrings`）、27 参（`MainAppBootstrap`）、23 参（`SharePayload`）、20 参（`TrainingProfile`）；Widget 的 `super.key` 占 1 参，业务参数上限为 **3 参** |
| **圈复杂度 CC** | **≤ 10**（含 `??` / `??=`） | 48 个函数 > 10（计入 `??`/`??=` 为 **55 个**），max **31** | `matchPileupCallsign`（CC 31）、`initSingleCallRunStateMachine`（CC 28）、`_mountTurnstile`（CC 25）、`_playAudioByPlayType`（CC 25）、`SsbChannelSession.processIncoming`（CC 24） |
| **认知复杂度** | **≤ 10** | **57 个**函数 > 10，max **89** | `initSingleCallRunStateMachine`（Cog 89）、`matchPileupCallsign`（Cog 43）、`AudioLoader.warmUp`（Cog 42）、`_generatePileupAnswer`（Cog 42） |
| **嵌套深度** | **≤ 3** | **26 个**函数 > 3，max **6** | 现有 AST 访问器将 `else if` 和 `switch+case` 重复加层，修正后仍需压降深层控制流（max 6 → ≤ 3） |
| **函数逻辑行** | 非 `build` **≤ 50**；Widget `build` **≤ 80** | 非 `build` > 50 有 **60 个**；`build` > 80 有 **13 个** | 四项（CC/Cog/Nest/Lines）并集共 **114 个**函数；最长函数 `initSingleCallRunStateMachine`（537 行）、`AppTheme._build`（344 行） |
| **单表达式逻辑运算符** | **≤ 3**（`&&` / `\|\|` / `??`） | **11 处** | 含 `SharePosterPainter.shouldRepaint`（8 ops）、`AudioAlertState.==`（7 ops）、`qsoResultsFromRecords`（5 ops）、`sameAs`（5 ops）等 |
| **单函数 switch case 数** | **≤ 8** | **8 处**（9–12 cases） | `_handleOperationEvent`（12）、`_runEffect`（11）、`_phaseHint`（10）、`operationEventFor`（9）、`_transitionFields`（9）、`_composeMyAudio`（9）、`_playAudioByPlayType`（9）、`_preparedKeyForPlayType`（9） |
| **单函数返回点** | **≤ 5** | **28 处** | 如 `submitCrashReport`（9）、`_run`（8）、`_onPressed`（8）、`_mountTurnstile`（8）、`_bootStageLabel`（7）、`lookupCallsignPrefix`（7） |
| **聚合指标** | Avg CC ≤ 2.5 / P95 ≤ 6 / P99 ≤ 10 / Avg Cog ≤ 3.0 / 模块 Avg CC ≤ 3.0 | Avg CC **2.35** ✅ / P95 **7** ❌ / Avg Cog **1.64** ✅ / `lib/common/` Avg CC **3.08** ❌ | 需将 P95 CC 压至 ≤ 6、`lib/common/` 平均 CC 压至 ≤ 3.0（其余 14 个模块均已 ≤ 3.0） |
| **文件体量与耦合** | 逻辑行 ≤ 300 / fan-out ≤ 10 / 顶层公开 API ≤ 10 / 函数数 ≤ 30 / 公开符号外部使用率 ≥ 80% | >300 行 **30** 文件；fan-out > 10 **13** 文件；顶层公开符号 > 10 **6** 文件；>30 函数 **15** 文件；外部使用率 < 80% **15** 文件（**40** 个未外部引用顶层符号） | 最大文件 `settings_sheet.dart`（1,973 行 / 95 函数 / fan-out 35）、`session_panel.dart`（1,608 行 / 85 函数 / fan-out 24）、`single_call_run_state_machine.dart`（1,503 行 / 41 函数）、`ssb_baseband_sim.dart`（1,350 行 / 44 函数） |
| **架构与依赖** | 例外 = 0 / Import 环 = 0 / 死文件 = 0 / UI 与状态层违规三方包 = 0 | 架构例外 **1** 处；3 文件环 **1** 处；死文件 **0** ✅；UI 违规三方包 **5** 处（PR 1 清 2 处，PR 2 清剩余 **3** 处） | `contest_running_manager.dart` 依赖 `WidgetsBinding`；`single_call/` 3 文件环；PR 1 删 `qso_result_list_cubit.dart`（`drift`）与 `main_app_boot.dart`（`shared_preferences`）后，PR 2 仅剩 `main_app.dart` 与 `crash_report_page.dart` 的 3 处 `catcher_2` |
| **豁免与反作弊** | 0 `ignore_for_file` / 0 `ignore` / 0 游离 TODO / 0 显式 `dynamic` / 0 位置 `bool` 参数 | `ignore_for_file` **3** 处；`ignore` **3** 处；TODO **0** ✅；显式 `dynamic` **45** 处；位置 `bool` 参数 **14** 处 | `audio_output_monitor.dart` 的 2 处 `cancel_subscriptions` 可通过直接在字段调用 `_eventsSub?.cancel()` 消除；3 处 `ignore_for_file` 与 1 处非敏感 `ignore` 均为 `prefer_initializing_formals` |
| **覆盖率与分支覆盖** | 行 ≥ 95% / **分支 ≥ 90%** / Diff ≥ 95% / 全目录 ≥ 90% / 核心目录 ≥ 98% / **新文件 100%** | 当前行覆盖达标（`total.min_percent: 95.5`，Diff `92.0`）；**`--branch-coverage` 尚未接入** | **放大效应**：所有重构拆分出的新 `.dart` 文件都属于 PR 新增文件，将触发 `new_files == 100%` 强门禁 |
| **测试、安全与原生编译** | 断言比 ≥ 1.5 / High-Critical 漏洞 = 0 / major 落后 ≥ 2 = 0 / 编译告警 = 0 | 断言比 **3.47**（5,016/1,445）✅；OSV 未按严重级别阻断 ❌；direct 依赖 major 落后 ≥ 2 为 **0** ✅；macOS 未开 warnings-as-errors ❌ | `security.yml` 需按 High/Critical `exit 1`；`macos/Runner.xcodeproj/project.pbxproj` 需开启 Swift/Clang warnings-as-errors |

---

## 2. PR #156 逐章全覆盖映射矩阵

| PR #156 章节 | 要求项 | 单 PR 落地机制 | 阻断级别 | 落点文件 |
|---|---|---|---|---|
| **§2** | CC（含 `??`/`??=`）、认知、嵌套、逻辑行口径统一 | 修正 AST 计算器，补齐判定点并消除 `else if` 与 `switch+case` 嵌套重算 | S0 | [complexity.dart](../../tool/ci/lib/src/static/complexity.dart) |
| **§3** | CC≤10、Cog≤10、Nest≤3、行≤50（`build`≤80）、参数≤4（全量无豁免）、逻辑符≤3、卫语句、switch≤8、return≤5 | 全部纳入 `checkComplexity`，`frozen` 台账为空，任何超标即失败 | S0 | [complexity.dart](../../tool/ci/lib/src/static/complexity.dart)、[static_checks.yaml](../../tool/ci/static_checks.yaml) |
| **§4** | Avg CC≤2.5、P95≤6、P99≤10、超标率 0%、基线 0、Avg Cog≤3.0 | 新增 `checkAggregates`，全量锁死且无冻结余量 | S0 | `tool/ci/lib/src/static/aggregates.dart`（新增） |
| **§5** | 文件行≤300、fan-out≤10、公开 API≤10、函数≤30、模块 Avg CC≤3.0、公开符号使用率≥80%、`fan-in ≥ 20` 只增不改 | 新增文件/模块/公开 API 检查器，全量锁死；PR 模式下对比 `baseRef` 公共签名（自下个 PR 起永久阻断破坏性变更） | S0 | `tool/ci/lib/src/static/file_metrics.dart`、`public_api.dart`（新增） |
| **§6** | 行≥95%（`total` 97%）、**分支≥90%**、Diff≥95%、全目录≥90%、核心目录≥98%、**新文件 100%**、结构化 `exclude` 白名单 | 开启 `--branch-coverage`；升级 `lcov.dart` 保留并统计 `BRDA:`；新增 `new_files` 与四类枚举 `exclude` 强校验 | S0 | [coverage.dart](../../tool/ci/bin/coverage.dart)、[lcov.dart](../../tool/ci/lib/src/lcov.dart)、[git_diff.dart](../../tool/ci/lib/src/git_diff.dart)、[config.dart](../../tool/ci/lib/src/config.dart)、[metrics.dart](../../tool/ci/lib/src/metrics.dart)、[report.dart](../../tool/ci/lib/src/report.dart)、[coverage_thresholds.yaml](../../tool/ci/coverage_thresholds.yaml)、[run-test-coverage/action.yml](../../.github/actions/run-test-coverage/action.yml) |
| **§6 & §8** | Sonar：0 violations / 0 security hotspots / 重复率≤1% / 技术债≤5% | 扩展 `check_sonar_gate.py` 强校验上述新增指标 | S0 | [check_sonar_gate.py](../../tool/ci/check_sonar_gate.py) |
| **§7** | 架构例外=0、Import 环=0、死文件=0、UI/状态层禁越界与底层三方包=0、跨模块内部 import=0、未使用导出符号=0 | 清空 `allow`/`allowed`；完善 `domain_forbidden`（含 `lib/state/**`、`riverpod`）与 `state_paths`/`state_forbidden`；新增 `ui_forbidden`、`module_internal_globs`、`unused_exports` | S0 | [architecture.dart](../../tool/ci/lib/src/static/architecture.dart)、[cycles.dart](../../tool/ci/lib/src/static/cycles.dart) |
| **§8** | 0 `ignore_for_file`、0 `ignore`、0 游离 TODO、0 注释代码、未使用成员=0、0 位置 `bool` 参数、0 显式 `dynamic`、禁反射 | 升级 `ignores.dart`；新增 `hygiene.dart`；`analysis_options.yaml` 提升 `unused_element`/`document_ignores` 为 `error` | S0 | [ignores.dart](../../tool/ci/lib/src/static/ignores.dart)、`tool/ci/lib/src/static/hygiene.dart`（新增）、[analysis_options.yaml](../../analysis_options.yaml) |
| **§9** | 断言比≥1.5、单平台单测≤5 分钟、bug 修复附回归测试、防耦合实现细节、Flaky=0（100 次） | 新增 `test_quality.dart`；`run-test-coverage` 300s 计时阻断 + 变更测试 5 轮复跑；PR `fix:` 回归测试校验；新增 100 轮 `flake-check.yml` | S0 / Scheduled | `tool/ci/lib/src/static/test_quality.dart`（新增）、[run-test-coverage/action.yml](../../.github/actions/run-test-coverage/action.yml)、[run-static-analysis/action.yml](../../.github/actions/run-static-analysis/action.yml)、`.github/workflows/flake-check.yml`（新增） |
| **§10** | 0 编译告警、0 High/Critical 漏洞、0 major 落后≥2 依赖、体积≤3%、冷启动≤10%、崩溃率<0.1% | `security.yml` OSV 改阻断 + 新增 `check_outdated_deps.py`；macOS 开启 warnings-as-errors；新增 `check_binary_size.py` 与冷启动基线对比；崩溃率归属运行态 SLO | S0 / Release / SLO | [security.yml](../../.github/workflows/security.yml)、`macos/Runner.xcodeproj/project.pbxproj`、`tool/ci/check_outdated_deps.py`、`tool/ci/check_binary_size.py`（新增） |
| **§11 & §14** | 未来防线：例外三要素（`owner`/`issue`/`expires≤90d`）、禁止新增/放宽/续期、stale 即 FAIL、质量报告升级 | 新增 `expiry.dart` 与 `ratchet_guard.dart` 防止后续退化；升级 `quality_report.dart`；补齐 `tool/ci/test/` 单测并接入 CI | S0 | `tool/ci/lib/src/static/expiry.dart`、`ratchet_guard.dart`（新增）、[quality_report.dart](../../tool/ci/lib/src/static/quality_report.dart)、`tool/ci/test/`（新增） |

---

## 3. 阶段 1：严格门禁引擎与 CI 基础设施设计

### 3.1 未来防线治理底座（`expiry.dart` + `ratchet_guard.dart`）

尽管本 PR 将存量全部归零（所有 `allow` / `allowed` / `frozen` 为空列表 `[]`），门禁引擎仍须具备完整治理防线，防止后续 PR 私自开口子或放宽标准：

1. **`tool/ci/lib/src/static/expiry.dart`（新增）**：
   - 定义 `ExceptionMeta`：`owner`（匹配 `^@[a-zA-Z0-9-]+$`）、`issue`（匹配 `^#\d+$`）、`expires`（`YYYY-MM-DD`）。
   - `validateExceptionMeta` 强校验：缺字段或格式非法 → **FAIL**；`expires < todayUtc` → **FAIL**；`expires > todayUtc + 90 days` → **FAIL**；`expires <= todayUtc + 14 days` → 输出预警 `notes`。
   - CLI 支持 `--as-of YYYY-MM-DD` 以支撑确定性单元测试。
2. **`tool/ci/lib/src/static/ratchet_guard.dart`（新增）**：
   - [static_checks.dart](../../tool/ci/bin/static_checks.dart) 新增 `--base-ref <sha>`（在 [run-static-analysis/action.yml](../../.github/actions/run-static-analysis/action.yml) 的 PR 场景下传入 `github.event.pull_request.base.sha`）。
   - 读取 `git show <base-ref>:tool/ci/static_checks.yaml` 与 `git show <base-ref>:tool/ci/coverage_thresholds.yaml`，当基线配置已处于严格模式后：
     - 严禁在 `frozen` / `allow` / `allowed` 中新增条目或调高指标上限；
     - 严禁延长任意 `expires`；
     - 严禁调大 `max_*` 阈值或调小 `min_percent` 覆盖率门槛。

### 3.2 函数级与聚合级复杂度引擎

1. **改造 [tool/ci/lib/src/static/complexity.dart](../../tool/ci/lib/src/static/complexity.dart)**：
   - **CC 判定点补齐**：在 `_BodyMetrics` 中补充 `SwitchExpressionCase`（每例 +1）、`BinaryExpression` 的 `QUESTION_QUESTION`（`??` +1）、`AssignmentExpression` 的 `QUESTION_QUESTION_EQ`（`??=` +1）。
   - **嵌套深度修正**：
     - `IfStatement` / `IfElement`：当 `node.parent` 为 `IfStatement`（或 `IfElement`）且位于其 `else` 分支（即 `else if`）时，**不递增 `_depth`**，仅 `decisions++`；
     - `SwitchStatement` / `SwitchExpression`：仅在 `SwitchStatement` / `SwitchExpression` 层递增一次 `_depth`，**移除 `SwitchCase` / `SwitchPatternCase` 上的重复 `_nested`**。
   - **逻辑行口径统一**：删除简化版 `_effectiveLines`，统一复用 `countEffectiveLines(source.substring(body.offset, body.end))`，正确处理多行 `/* ... */` 块注释。
   - **全量新增指标（`FunctionMetrics`）**：
     - `params`：形参总数（位置 + 命名），**全量统一执行 `max_params: 4`**（构造器含 Widget 构造器、`copyWith`、普通函数/方法一律无豁免）。
     - `maxBooleanOps`：单条连续逻辑表达式树（`&&` / `||` / `??`）中的最大运算符数量，上限 `3`（可配 `boolean_ops_exempt_methods` 如 `==`，或随重构改用 `Equatable` 后直接全量 0 豁免）。
     - `maxSwitchCases`：单个 `SwitchStatement` / `SwitchExpression` 中 `SwitchCase`/`SwitchPatternCase`/`SwitchExpressionCase` 最大分支数（不含 `default`/`_`），上限 `8`。
     - `returnPoints`：函数体内的 `ReturnStatement` 计数（遇到嵌套 `FunctionExpression` / `FunctionDeclarationStatement` 时停止向下统计，避免闭包内 `return` 误计到外层函数），上限 `5`。
     - `guardClauseViolations`：确定性 AST 卫语句检查（1. `if (cond) { <多行/含嵌套> } else { return/continue/break/throw; }` 反转早退；2. `_depth >= 2` 的 `if` 分支仍嵌套控制流且覆盖父块尾部全部语句）。
     - `isWidgetBuild`：方法名为 `build` 且所属类继承 `StatelessWidget` / `StatefulWidget` / `State`（或返回类型名为 `Widget`），适用 `max_widget_build_lines: 80`；其余函数全部适用 `max_lines: 50`。
   - **全面接入阻断与 Stale 即 FAIL**：`exceeds(policy)` 覆盖上述全部维度（含 `cognitive > 10`）；任何已不存在或已回落至阈值以内的 `frozen` 条目直接产出 `StaticFinding`（**FAIL**）。
2. **新增 `tool/ci/lib/src/static/aggregates.dart`**：
   - 基于全量 `FunctionMetrics` 强校验：`avg_cyclomatic ≤ 2.5`、`p95_cyclomatic ≤ 6`、`p99_cyclomatic ≤ 10`、`avg_cognitive ≤ 3.0`、`module_max_avg_cyclomatic ≤ 3.0`、超标函数占比 `== 0%`、台账条数 `== 0`。

### 3.3 文件级耦合、公开 API 与架构边界

1. **新增 `tool/ci/lib/src/static/file_metrics.dart`**：
   - 对 `lib/` 非生成文件全量校验：`max_lines: 300`（`countEffectiveLines(file.content)`）、`max_fanout: 10`（`lib/` 内部去重导入边）、`max_public_api: 10`（顶层公开声明数）、`max_functions: 30`（命名函数/方法/构造器数）。
2. **新增 `tool/ci/lib/src/static/public_api.dart`**：
   - **公开符号外部使用率 ≥ 80% & 未使用的导出符号 = 0**：收集 `lib/` 顶层公开符号（排除 `lib/main.dart` 与 `@visibleForTesting`），扫描全仓（`lib/` + `test/`，排除定义文件自身）的标识符与类型引用并沿 `export` 链传递；检查每文件外部使用率 ≥ 80% 及显式 `export` 符号外部引用数 > 0。
   - **`fan-in ≥ 20` 核心文件稳定性守卫**：实时计算 `lib/` 内部图 `fan-in ≥ 20` 的文件集合；PR 模式下对比 `git show <base-ref>:<file>` 与 `HEAD:<file>` 的 AST 公开签名快照，禁止删改既有公开符号签名（仅允许新增符号或新增带默认值/可空的可选参数，破坏性变更需保留 `@Deprecated` 兼容层）。（本全量归零 PR 首次引入该规则时，以 `base` 尚未启用该守卫为界，自下一个 PR 起永久生效）。
3. **升级 [architecture.dart](../../tool/ci/lib/src/static/architecture.dart) 与 [cycles.dart](../../tool/ci/lib/src/static/cycles.dart)**：
   - 清空 `architecture.allow` 与 `cycles.allowed`（均为 `[]`），保留 `ExceptionMeta` 校验逻辑。
   - `domain_forbidden` 保持 PR 1 已加入的 `lib/state/**`、`package:flutter_riverpod/**`、`package:riverpod/**`，彻底隔离领域层与状态管理框架。
   - 新增 `state_paths: ["lib/state/**"]` 与 `state_forbidden`：禁止 `lib/state/**` 导入 `lib/ui/**`、`package:material_ui/**`、`package:flutter/widgets.dart`、`package:flutter/material.dart`、`package:flutter/cupertino.dart`、`package:toastification/**`、`package:drift/**`、`package:sqlite3/**`、`package:catcher_2/**`。
   - 新增 `ui_paths: ["lib/ui/**"]` 与 `ui_forbidden`：禁止 `package:drift/**`、`package:sqlite3/**`、`package:shared_preferences/**`、`package:catcher_2/**`、`package:flutter_soloud/**`、`package:glint_audio_pure/**`、`package:archive/**`、`package:xml/**`、`package:logger/**`（以及已移除的 `package:flutter_bloc/**`）出现在 `lib/ui/**`。
   - 新增 `module_internal_globs: ["lib/*/internal/**", "lib/*/src/**"]`：禁止跨顶级模块直接 import 另一模块的内部子目录。

### 3.4 豁免、注释卫生与反作弊治理

1. **升级 [ignores.dart](../../tool/ci/lib/src/static/ignores.dart)**：
   - `allow_ignore_for_file: false`（除生成代码外零容忍）；
   - `allow_new_ignores: false`：全面审计所有 `// ignore:`（不再限于 `sensitive_rules`），要求 `frozen` 清单为 `[]`，任意新增 `// ignore:` 直接 **FAIL**。
2. **新增 `tool/ci/lib/src/static/hygiene.dart`**（作用域 `lib/**`、`test/**`、`tool/**`，排除生成代码）：
   - **游离 `TODO` / `FIXME` = 0**：匹配 `\b(TODO|FIXME)\b` 且缺少 `#\d+` 或 `issues/\d+` 直接 **FAIL**。
   - **注释掉的代码块 = 0**：跳过 `///` 文档注释及 URL 行，对连续 ≥ 2 行普通 `//` 注释满足代码启发式（`;` 结尾、`{}`、控制流/声明关键字开头）的内容，包裹为 `void _() { ... }` 调用 `analyzer` `parseString` 二次验证，无语法错误即判为注释代码并 **FAIL**。
   - **反作弊条款（针对 `lib/**`）**：
     - 禁止位置 `bool` 参数（排除 `@override` 方法与 `setter`）；禁止单函数存在 ≥ 2 个命名 `bool` 参数且均直接作为 `if (param)` 控制流分支开关；允许单语义命名状态参数（如 `bool enabled`）；
     - 禁止 AST `NamedType` 为 `dynamic`；禁止 import `dart:mirrors`。
3. **收紧 [analysis_options.yaml](../../analysis_options.yaml)**：
   - `unused_element: warning` → `unused_element: error`
   - `document_ignores: warning` → `document_ignores: error`

### 3.5 覆盖率与分支覆盖率强门禁

1. **[.github/actions/run-test-coverage/action.yml](../../.github/actions/run-test-coverage/action.yml)**：
   - 单次全量测试与计时门禁：运行 `flutter test --coverage --branch-coverage --test-randomize-ordering-seed random`，仅对本次全量测试记录执行秒数并写入 `$GITHUB_STEP_SUMMARY`，超过 `300` 秒直接 **FAIL**。
   - 独立 PR 增量防 Flake 步骤：在计时门禁之后单独提取 PR 新增/修改的 `test/**/*_test.dart`，额外执行 5 轮 `--test-randomize-ordering-seed random` 复跑（不计入 300 秒单套耗时；若单 PR 变更测试文件 > 30 个，按测试子包并发分片执行）。
   - HTML 报告：`genhtml coverage/lcov.filtered.info --branch-coverage --output-directory coverage/html --quiet`
2. **[lcov.dart](../../tool/ci/lib/src/lcov.dart)、[git_diff.dart](../../tool/ci/lib/src/git_diff.dart)、[config.dart](../../tool/ci/lib/src/config.dart)、[metrics.dart](../../tool/ci/lib/src/metrics.dart)、[report.dart](../../tool/ci/lib/src/report.dart)**：
   - `LcovRecord` 与 `LcovFile` 解析、过滤并完整写回 `BRDA:` / `BRF:` / `BRH:` 记录（`taken == '-'` 计为未命中 `0`）。
   - `git_diff.dart` 新增 `addedFiles()`（`git diff --diff-filter=A --name-only <baseRef> HEAD -- lib`）。
   - `coverage.dart` 新增两项硬门禁与结构化白名单校验：
     - **全局分支覆盖**：`branch.min_percent: 90.0`（硬阻断，无妥协降级）；
     - **PR 新增文件行覆盖**：`new_files.min_percent: 100.0`（PR 新增非排除 `lib/` 文件必须 100% 覆盖）；
     - **结构化 `exclude` 校验**：每条必须包含 `{pattern, category, reason}`，`category` 严格限定为 `generated | platform_unreachable | compile_time_dsl | pure_declarations`。

### 3.6 SonarQube Cloud、安全、依赖与工程门禁

1. **[check_sonar_gate.py](../../tool/ci/check_sonar_gate.py)**（同步更新 `test_check_sonar_gate.py`）：
   - 新增 5 项强门禁指标：`security_hotspots_to_review == 0`、`new_security_hotspots_to_review == 0`、`duplicated_lines_density <= 1.0`、`new_duplicated_lines_density <= 1.0`、`sqale_debt_ratio <= 5.0`。
2. **[security.yml](../../.github/workflows/security.yml)**：
   - OSV-Scanner：解析漏洞严重级别，凡存在 `HIGH` / `CRITICAL`（或 CVSS ≥ 7.0）漏洞，在写完摘要与上传 SARIF 后直接 `exit 1` 阻断；
   - 新增 `dependency-freshness` job 与 `tool/ci/check_outdated_deps.py`（含单元测试）：执行 `flutter pub outdated --json`，对所有 `direct` 依赖校验 `latest.major - current.major < 2`。
3. **原生零告警与测试/工程脚本**：
   - `macos/Runner.xcodeproj/project.pbxproj`：开启 `GCC_TREAT_WARNINGS_AS_ERRORS = YES` 与 `SWIFT_TREAT_WARNINGS_AS_ERRORS = YES`。
   - [run-static-analysis/action.yml](../../.github/actions/run-static-analysis/action.yml)：接入 `(cd tool/ci && dart test)` 跑通全部 7 组 `tool/ci/test/` 单元测试；PR 下增加 `fix:` 标题变更 `lib/**` 时校验 `test/` 同步变更。
   - 新增 `tool/ci/lib/src/static/test_quality.dart`：断言比 `≥ 1.5`、单用例至少 1 断言、每顶级 `lib/<module>/` 至少 1 个行为测试、禁止非 `test/logging/**` 断言内部日志文本。
   - 新增 `.github/workflows/flake-check.yml`：每周定时及手动触发，对核心时序/并发测试集执行连续 100 轮随机序测试。
   - 新增 `tool/ci/check_binary_size.py`（及单元测试）：统计各平台构建产物大小并与基线比对（增幅 > 3% 门禁）。落点与实现一致：[ci.yml](../../.github/workflows/ci.yml) 的 Windows / macOS compile job 比对构建产物目录，[release.yml](../../.github/workflows/release.yml) 的 Debian / Windows / macOS 三个 smoke 任务比对交付产物（`.deb` / `.AppImage` / `.zip`、`.zip` / installer、`.dmg`）；[packaging.yml](../../.github/workflows/packaging.yml) 仅承担打包 dry-run 契约，不含体积比对；Linux bundle 因 `ci-linux` 容器内无 Python 解释器，改在 Debian smoke 任务中测量。
   - 在 `.github/scripts/smoke-test-*.sh/.ps1` 中基于 `boot_trace` 采集并比对冷启动毫秒数（增幅 > 10% 阻断）。
   - 升级 [quality_report.dart](../../tool/ci/lib/src/static/quality_report.dart) 为 `schemaVersion: 2`，在 `summary.md`、`metrics.json`、`index.html` 完整呈现新门禁维度。

---

## 4. 目标配置 Schema（零债务最终态）

### 4.1 `tool/ci/static_checks.yaml`（目标结构）

```yaml
exclude:
  - "lib/**/*.g.dart"
  - "lib/dxcc/generated/**"
  - "lib/l10n/generated/**"

policy:
  max_exception_days: 90

architecture:
  domain_paths:
    - "lib/contest_run/**"
    - "lib/contest_type/**"
    - "lib/state_machine/**"
    - "lib/training/**"
    - "lib/dxcc/**"
  domain_forbidden:
    - "lib/ui/**"
    - "lib/state/**"
    - "package:flutter_riverpod/**"
    - "package:riverpod/**"
    - "package:material_ui/**"
    - "package:flutter/widgets.dart"
    - "package:flutter/material.dart"
    - "package:flutter/cupertino.dart"
  state_paths:
    - "lib/state/**"
  state_forbidden:
    - "lib/ui/**"
    - "package:material_ui/**"
    - "package:flutter/widgets.dart"
    - "package:flutter/material.dart"
    - "package:flutter/cupertino.dart"
    - "package:toastification/**"
    - "package:drift/**"
    - "package:sqlite3/**"
    - "package:catcher_2/**"
  ui_paths:
    - "lib/ui/**"
  ui_forbidden:
    - "package:flutter_bloc/**"
    - "package:drift/**"
    - "package:sqlite3/**"
    - "package:shared_preferences/**"
    - "package:catcher_2/**"
    - "package:flutter_soloud/**"
    - "package:glint_audio_pure/**"
    - "package:archive/**"
    - "package:xml/**"
    - "package:logger/**"
  module_internal_globs:
    - "lib/*/internal/**"
    - "lib/*/src/**"
  native_paths: ["lib/**"]
  native_except: ["lib/platform/**", "lib/**/*_web.dart", "lib/**/web/**"]
  native_forbidden:
    - "dart:js_interop"
    - "dart:js_interop_unsafe"
    - "package:web/**"
    - "package:window_manager/**"
    - "package:nativeapi/**"
  call_paths: ["lib/**"]
  forbidden_calls: [print, debugPrint]
  allow: []

cycles:
  allowed: []

complexity:
  paths: ["lib/**"]
  max_cyclomatic: 10
  max_cognitive: 10
  max_nesting: 3
  max_lines: 50
  max_widget_build_lines: 80
  max_params: 4
  max_boolean_ops: 3
  max_switch_cases: 8
  max_returns: 5
  enforce_guard_clauses: true
  aggregates:
    max_avg_cyclomatic: 2.5
    max_p95_cyclomatic: 6
    max_p99_cyclomatic: 10
    max_avg_cognitive: 3.0
    max_module_avg_cyclomatic: 3.0
  frozen: []

file_metrics:
  paths: ["lib/**"]
  max_lines: 300
  max_fanout: 10
  max_public_api: 10
  max_functions: 30
  min_public_symbol_usage_percent: 80.0
  stable_fanin_threshold: 20
  frozen: []

dead_files:
  entries: [lib/main.dart]
  scope: ["lib/**"]
  exclude: []

ignores:
  paths: ["lib/**", "test/**", "tool/**"]
  generated: ["lib/**/*.g.dart", "lib/dxcc/generated/**", "lib/l10n/generated/**"]
  allow_ignore_for_file: false
  allow_new_ignores: false
  frozen: []

hygiene:
  paths: ["lib/**", "test/**", "tool/**"]
  require_todo_issue: true
  ban_commented_out_code: true
  ban_positional_bool_params: true
  ban_explicit_dynamic: true
  ban_mirrors: true

test_quality:
  paths: ["test/**"]
  min_assertion_ratio: 1.5
  require_assertion_per_test: true
  ban_internal_log_assertions_outside: ["test/logging/**"]
```

### 4.2 `tool/ci/coverage_thresholds.yaml`（目标结构）

```yaml
mode: enforce

exclude:
  - pattern: "lib/**/*.g.dart"
    category: generated
    reason: "build_runner generated code"
  - pattern: "lib/dxcc/generated/**"
    category: generated
    reason: "Generated DXCC prefix tables"
  - pattern: "lib/l10n/generated/**"
    category: generated
    reason: "gen-l10n generated localization delegates"
  - pattern: "lib/**/*_web.dart"
    category: platform_unreachable
    reason: "Web-only implementations unreachable on the Dart VM"
  - pattern: "lib/**/web/**"
    category: platform_unreachable
    reason: "Web-only subdirectories unreachable on the Dart VM"
  - pattern: "lib/db/table/**"
    category: compile_time_dsl
    reason: "Drift compile-time table schema DSL"
  # Declaration-only libraries. Each entry below was checked against the raw
  # `coverage/lcov.info`: it holds no record for the file while every importer
  # (or, for the barrels, dozens of test files) is instrumented. A library that
  # only declares types, or only re-exports symbols declared elsewhere, compiles
  # to no instrumentable line, so `new_files` would reject it as not
  # instrumented (lib/src/metrics.dart `newFileCoverage`).
  - pattern: "lib/platform/lifecycle/app_lifecycle_port.dart"
    category: pure_declarations
    reason: "typedef, enum and bodyless AppLifecyclePort; no LCOV record despite 5 test files importing it"
  - pattern: "lib/ui/main_page/audio_monitor_widgets.dart"
    category: pure_declarations
    reason: "Conditional-import façade: one export over the native/web widget pair; no LCOV record"
  - pattern: "lib/state/app_providers.dart"
    category: pure_declarations
    reason: "Export-only barrel (3 exports); imported by 19 tests and still absent from LCOV"
  - pattern: "lib/state/contest_providers.dart"
    category: pure_declarations
    reason: "Export-only barrel (2 exports); imported by 24 tests and still absent from LCOV"
  - pattern: "lib/state/settings_providers.dart"
    category: pure_declarations
    reason: "Export-only barrel (4 exports); imported by 5 tests and still absent from LCOV"
  - pattern: "lib/audio/audio_engine_api.dart"
    category: pure_declarations
    reason: "Bodyless AudioSegment/AudioEngine interfaces; only implementation is instrumented"
  - pattern: "lib/audio/ssb_sim_types.dart"
    category: pure_declarations
    reason: "Constant ssbLayerOffDb plus enum SsbSideband; importer ssb_sim_config.dart is instrumented"
  - pattern: "lib/contest_run/new/contest_run_plan_ports.dart"
    category: pure_declarations
    reason: "Re-export façade, 9 exports, no own declarations; importer contest_run_starter.dart is instrumented"
  - pattern: "lib/contest_run/new/contest_run_ports.dart"
    category: pure_declarations
    reason: "Re-export façade, 7 exports, no own declarations; importer contest_running_manager.dart is instrumented"
  - pattern: "lib/contest_run/new/contest_run_service_ports.dart"
    category: pure_declarations
    reason: "Re-export façade, 8 exports, no own declarations; importer contest_run_starter.dart is instrumented"
  - pattern: "lib/contest_run/new/contest_run_value_types.dart"
    category: pure_declarations
    reason: "Re-export façade, 7 exports, no own declarations; importer contest_run_start_models.dart is instrumented"
  - pattern: "lib/contest_run/new/contest_state_playback_ports.dart"
    category: pure_declarations
    reason: "Re-export façade, 6 exports, no own declarations; importer contest_state_change_handler.dart is instrumented"
  - pattern: "lib/contest_run/new/contest_state_ports.dart"
    category: pure_declarations
    reason: "Re-export façade, 10 exports, no own declarations; importer contest_state_change_handler.dart is instrumented"
  - pattern: "lib/settings/app_settings_ports.dart"
    category: pure_declarations
    reason: "Re-export façade, 10 exports, no own declarations; importer app_settings.dart is instrumented"
  # Web-only widget: `part of` crash_verification_web.dart, so the Dart VM never
  # compiles it. The filename does not match `lib/**/*_web.dart`, hence its own
  # entry.
  - pattern: "lib/platform/crash/crash_verification_web_widget.dart"
    category: platform_unreachable
    reason: "part of web-only crash_verification_web.dart (Turnstile); the VM build skips that branch"

diff:
  min_percent: 95.0
  min_changed_lines: 5

new_files:
  min_percent: 100.0

branch:
  min_percent: 90.0

directories:
  - path: "lib/training/"
    min_percent: 97.5
  - path: "lib/dxcc/"
    min_percent: 96.0
  - path: "lib/contest_type/"
    min_percent: 97.0
  - path: "lib/state_machine/"
    min_percent: 95.0
  - path: "lib/contest_run/"
    min_percent: 98.0
  - path: "lib/db/"
    min_percent: 98.0
  - path: "lib/settings/"
    min_percent: 97.5
  - path: "lib/audio/"
    min_percent: 98.0
  - path: "lib/ui/"
    min_percent: 95.0
  - path: "lib/state/"
    min_percent: 97.5
  - path: "lib/platform/"
    min_percent: 90.0
  - path: "lib/logging/"
    min_percent: 94.5
  - path: "lib/common/"
    min_percent: 95.0
  - path: "lib/l10n/"
    min_percent: 94.0

total:
  min_percent: 97.0
```

> **`exclude` 最终规模**：上面的代码块即 [coverage_thresholds.yaml](../../tool/ci/coverage_thresholds.yaml) 的**最终 21 条**排除清单，与之逐条保持一致（含 `pattern` / `category` / `reason` 三要素及纯声明分组的说明注释）。按类别拆分为 **3 条 `generated`**（`*.g.dart`、`lib/dxcc/generated/**`、`lib/l10n/generated/**`）+ **3 条 `platform_unreachable`**（`*_web.dart`、`web/**`、web-only `part of` Widget）+ **1 条 `compile_time_dsl`**（`lib/db/table/**`）+ **14 条 `pure_declarations`**（3 个 state barrel、6 个 `contest_run` 端口与值类型 façade、1 个 `settings` 端口 façade、2 个 `audio` 接口 / 常量与枚举声明、lifecycle 端口、条件导入 façade）。每一条超出基础 6 条的额外条目均已逐条对照原始 `coverage/lcov.info` 核验：这些 barrel / 接口 / 常量声明文件本身不含可插桩行（其全部 importer 均有 LCOV 记录），因此属于纯声明排除而非覆盖率让路；`new_files.min_percent: 100.0` 门禁保持不变、未被削弱。

---

## 5. 阶段 2：全量代码归零重构蓝图

### 5.1 统一正交设计范式（解决 `max_params ≤ 4` 无豁免）

全仓 140 处 `params > 4`（含 82 构造器、1 个 `copyWith`、57 普通函数/方法）按以下 4 种语义内聚模式拆解，严禁制造 God File、超限 fan-out 或 > 30 函数的巨型对象：

1. **高内聚子配置树**（用于大配置类与 `copyWith`）：
   - 将扁平大配置按正交领域拆为 `≤ 4` 个子配置对象（每层 `≤ 4` 字段、树深度 `≤ 2–3`），`copyWith` 只接受这 `≤ 4` 个子配置对象。
   - 典型落点：`SsbSimConfig`（34 参）→ `SsbRfChannelConfig` + `SsbFilterAgcConfig` + `SsbPcmFormatConfig` + `SsbSimSwitches`（每个子对象再按正交小对象细分至 `≤ 4` 参）。
2. **依赖组注入**（用于协调器与启动组装器）：
   - 原 `MainAppBootstrap`（27 参 / fan-out 26）已由 PR 1 拆分为 `lib/state/app/boot_config.dart`（`CoreStorageBootstrap` / `AudioRuntimeBootstrap` / `PlatformServicesBootstrap` / `AppBootRuntimeConfig`）与 `lib/ui/main_app/ui_app_bootstrap.dart`，每组均 `≤ 4` 参。
   - `ContestRunningManager` / `ContestStateChangeHandler`（12 参）→ 收口为 `ContestDependencies`、`ContestRunIdentity`、`ContestRunCallbacks`、`ContestEngineOptions`。
3. **Widget `Model + Callbacks` 契约**（用于 12 个 >4 参 Widget 构造器）：
   - 因 `super.key` 占 1 参，Widget 构造器统一为 `const FooWidget({super.key, required this.model, required this.callbacks, this.style})`（`≤ 4` 参），并把状态推导与格式化逻辑移出 `build`。
4. **表驱动与领域参数对象**（用于 57 个普通函数/方法与 8 个 >8 case `switch`）：
   - 如 `SharePosterPainter._drawText`（12 参）→ `({required Canvas canvas, required Rect bounds, required TextSpec spec})`（3 参）；
   - 如 `_handleOperationEvent`（12 cases）、`_runEffect`（11 cases）、`_phaseHint`（10 cases）→ 拆为 `Map<Key, Handler>` 表驱动或分派至子处理器，同步消除 CC / 认知复杂度 / `switch case` 超标。

### 5.2 自底向上 6 个重构批次

| 批次 | 涵盖模块 | 核心清零目标 |
|---|---|---|
| **批次 1** | `lib/common/`、`lib/l10n/`、`lib/dxcc/`、`lib/logging/`、`lib/settings/`、`lib/db/` | 拆解 `_extractBaseCallsign`（压低 `lib/common/` Avg CC 3.08 → ≤ 3.0）；拆解 `parseDxccXml`/`lookupCallsignPrefix`/`readBootTrace`/`buildCrashIssuePayload`；按文件 ≤ 300 行拆 `app_logger.dart`、`app_settings.dart`（PR 1 已引入 `AppThemePreference` 与 `AppDatabase.watchQsosForRun`，本批继续拆解 709 行 / 84 函数 / fan-out 11）、`history_backup.dart`（383 行）；从 `lib/db/` 导出纯领域查询契约供状态层与 UI 使用；清零全部 45 处显式 `dynamic` 与 `DomainL10n` 等未外部引用符号 |
| **批次 2** | `lib/contest_type/`、`lib/training/` | 拆分 `contest_definition.dart`（408 行 / 80 函数 / fan-out 11）、`station_exchange.dart`（15 公开符号）、`received_exchange.dart`（14 公开符号、清理 4 个未使用公开常量）；重构 `SharePayload`（23 参）、`TrainingProfile`（20 参）、`TrainingRunMetadata`/`TrainingRunReview`（12/11 参）、`PendingChallenge`（10 参）为分层子值对象与独立编解码文件 |
| **批次 3** | `lib/audio/` | 改写 `audio_output_monitor.dart` `stop()` 直接调用 `_eventsSub?.cancel()` 与 `_visibilitySub?.cancel()` 消除 2 处 `cancel_subscriptions` ignore；修复 `accent_policy.dart:106` 消除剩余 `ignore`；拆分 `ssb_baseband_sim.dart`（1,350 行 / 34 参 / 4 个高 CC 热点）、`audio_player.dart`（936 行 / Nest 5）、`audio_engine.dart`（419 行 / 73 函数）、`audio_loader.dart`（388 行 / `warmUp` CC 23 Cog 42）、`ssb_if_filter.dart`（388 行 / CC 21）、`audio_output_probe.dart`、`audio_output_monitor.dart`、`channel_sim/app_integration.dart`、`mix_pileup.dart`、`noise_bed.dart`、`ssb_frequency_shift.dart`；消除音频层位置 `bool` 参数 |
| **批次 4** | `lib/contest_run/` | 抽出 `qso_types.dart` 彻底打破 `single_call/` 3 文件历史环并拆分 `qso_effect.dart`（28 公开符号）与 `single_call_run_event.dart`（16 公开符号）；从 `contest_running_manager.dart` 移除 `WidgetsBindingObserver`，抽离 `AppLifecyclePort` 与 `KeyboardInputPort` 归零唯一架构例外；将 `single_call_run_state_machine.dart`（1,503 行 / 537 行单函数 / CC 28 / Cog 89 / Nest 6）与 `search_and_pounce_run_state_machine.dart` 按状态阶段拆表；拆解 `matchPileupCallsign`（CC 31 / Cog 43）、`contest_state_change_handler.dart`（1,090 行 / fan-out 24 / 移除 `ignore_for_file`）、`contest_manager.dart`（743 行 / fan-out 27）、`contest_operation_event_handler.dart`（12 cases / 移除 `ignore_for_file`）、`contest_answer_generator.dart`、`run_plan_resolver.dart` |
| **批次 5** | `lib/platform/` | 拆分 `compute_pool_native.dart`（355 行 / Nest 5）、`crash_verification_web.dart`（305 行 / CC 25 / 101 行 / 8 returns）、`crash_reporter_web.dart`（CC 15 / 9 returns）、`window_geometry.dart`（11 公开符号）、`exit_port_native.dart`（11 参）；移除 `web_audio_monitor.dart` `ignore_for_file`；封装 `CrashReporterPort` / `CrashReportModel` 彻底隔离 `catcher_2` |
| **批次 6** | `lib/ui/`（并核验 `lib/state/` 0 债务） | 清除 `lib/ui/` 剩余 **3 处**违规 `catcher_2` 导入（`main_app.dart` 与 `crash_report_page.dart`；`drift` 与 `shared_preferences` 违规已在 PR 1 随删去 `qso_result_list_cubit.dart` 与 `main_app_boot.dart` 清零）；在 Riverpod 3 `ConsumerWidget` / `ConsumerStatefulWidget` 新体系上按功能子目录拆解 `settings_sheet.dart`、`session_panel.dart`、`qso_console.dart`、`main_app.dart`、`main_page.dart`、`app_topbar.dart`、`app_theme.dart`、`share_poster_painter.dart`、`share_session_dialog.dart`、`replay_armed_banner.dart`、`challenge_armed_banner.dart`、`key_reference_dialog.dart`、`training_review_overlay.dart`、`qso_voice_replay_dialog.dart`、`release_channel_controls.dart`、`crash_report_page.dart`、`qso_result_row.dart`，确保全部 Widget 构造器 `≤ 4` 参、`build` `≤ 80` 行、单文件 `≤ 300` 行、`fan-out ≤ 10`，并核验 `lib/state/**` 在全套严格门禁下 0 违规 |

---

## 6. 阶段 3：覆盖率与分支覆盖率硬达标方案

1. **首次 `--branch-coverage` 实测摸底**：在阶段 2 重构收敛后运行 `fvm flutter test --coverage --branch-coverage`，统计全仓与各目录分支命中缺口（重点检查空合并 `??`、`catch`、早期返回与多条件布尔分支）。
2. **新拆文件 100% 行覆盖补齐**：由于阶段 2 将拆出数十个新 `.dart` 文件，且门禁强制 `new_files.min_percent == 100.0`，每批重构同步在 `test/` 下对应路径补充或迁移单元测试，逐一清除 `DA:<line>,0`。
3. **硬门槛全达标**：补齐分支测试用例直至全局分支覆盖 **≥ 90.0%**、`lib/audio/` / `lib/contest_run/` / `lib/db/` 全部 **≥ 98.0%**、PR Diff 行覆盖 **≥ 95.0%**、全局行覆盖 **≥ 97.0%**。
4. **耗时控制在 300s 以内**：优化高频音频测试夹具复用与测试并发，确保 `flutter test --coverage --branch-coverage` 在 CI Ubuntu 容器内稳定低于 5 分钟。

---

## 7. 阶段 4：单 PR 内 Commit 编排与验收清单

### 7.1 单 PR 内 7 个逻辑 Commit 顺序

1. `chore(ci): build strict quality gate tooling, branch coverage and self-tests`（门禁引擎代码 + `tool/ci/test/` 单测全绿，暂沿用旧 YAML 以免阻塞中间重构 Commit）
2. `refactor(core): enforce strict complexity, params and file limits in base modules`（批次 1 + 批次 2）
3. `refactor(audio): decompose baseband sim, player and eliminate all audio ignores`（批次 3）
4. `refactor(contest): break single_call cycle, extract lifecycle port and split state machines`（批次 4 + 批次 5）
5. `refactor(ui): split oversized pages, isolate third-party deps and enforce <=4 params`（批次 6）
6. `test(coverage): reach >=90% branch coverage, >=98% core floors and 100% new-file coverage`（覆盖率与分支补齐）
7. `chore(quality): enable zero-debt strict quality gates across static, coverage, sonar and security`（切换最终零基线 YAML、`security.yml`、`ci.yml`、`analysis_options.yaml`、`macos` Xcode warnings-as-errors、更新 `docs/design/quality_gates_strict.md` 为“已全量实施（0 基线）”状态并关联关闭共享总跟踪 Issue）

### 7.2 验收命令与通过标准

| 验收项 | 执行命令 | 强制通过标准 |
|---|---|---|
| Dart 格式化与分析 | `fvm dart format --output=none --set-exit-if-changed lib test tool` 与 `fvm flutter analyze --fatal-infos --fatal-warnings` | 0 diff、0 issues（含 `unused_element` 与 `document_ignores`） |
| `tool/ci` 自测与分析 | `cd tool/ci && fvm dart analyze --fatal-infos --fatal-warnings && fvm dart test` | 0 issues，全部新增 Dart 单测 PASS |
| Python 门禁脚本检查与单测 | `ruff check tool && ruff format --check tool` 与 `cd tool/ci && python3 -m unittest discover -s . -p 'test_*.py'` | 0 lint，全部 unittest PASS |
| 严格静态门禁全量运行 | `cd tool/ci && fvm dart run bin/static_checks.dart --repo ../.. --base-ref origin/main` | 全部 Check `pass`、0 `baseline/frozen`、0 `allow`、0 `cycles`、0 `ignores`、0 违规 |
| 覆盖率与分支覆盖率 | 生成 anchor → `fvm flutter test --coverage --branch-coverage --test-randomize-ordering-seed random`（≤ 300s）→ `cd tool/ci && fvm dart run bin/coverage.dart report --repo ../.. --base-ref origin/main` | `total ≥ 97%`、`branch ≥ 90%`、核心目录 `≥ 98%`、其余目录 `≥ 90%`、`diff ≥ 95%`、`new_files == 100%` |
| Workflow 静态校验 | `actionlint -color` | 0 errors |
| CI 必选与安全门禁 | PR 触发 `Static Analysis`、`Test & Coverage`、`Code Quality (SonarQube Cloud)`、`Web build (static)`、`Compile (linux/windows/macos)`、`Security` + 手动触发 `flake-check.yml`（100 轮） | 全部绿灯，OSV High/Critical = 0，Sonar 重复率 ≤ 1% / 技术债 ≤ 5% / 安全热点 = 0 |

> **SonarQube 门禁的降级口径**：SonarCloud 组织策略禁止非 `main` 分支访问质量门 API（非 `main` 分支请求 `/api/qualitygates/project_status` 返回 HTTP 403），因此 [check_sonar_gate.py](../../tool/ci/check_sonar_gate.py) 仅对**这一特定拒绝**（作用域为分支且非 `main`，叠加 HTTP 403）降级为「跳过并返回成功」，即写出 `SKIPPED` 摘要并不阻断本次运行；`main` 与 PR 上仍全量强制全部指标（0 violations / 0 security hotspots / 重复率 ≤ 1% / 技术债 ≤ 5%）。上表 `Code Quality (SonarQube Cloud)` 的「绿灯」据此理解：`main` 与 PR 必须绿灯，非 `main` 分支推送允许 `SKIPPED`。

---

## 8. 实施陷阱与核对要点

1. **`analyzer 14.7.0` AST API 差异**：`tool/ci` 使用 `analyzer: ^14.7.0`，在该版本中参数节点不暴露旧版的 `DefaultFormalParameter` / `SimpleFormalParameter` 判断方式（实测报错已验证），编写 `complexity.dart` 与 `hygiene.dart` 的形参解析时应使用 `FormalParameter` 的 `isPositional`/`isNamed` 及声明类型接口，并由 `tool/ci/test/` 单测直接护航。
2. **Widget 构造器 `super.key` 占 1 参**：在 `max_params ≤ 4` 全量一视同仁下，带 `super.key` 的 Widget 构造器实际最多只剩 **3 个业务参数**（`model` / `callbacks` / `style`），拆解时不要按 4 个业务参数估算导致加上 `super.key` 变成 5 参超标。
3. **新文件 100% 覆盖的放大效应**：任何在阶段 2 拆出的新 `.dart` 文件都会被 `git diff --diff-filter=A` 捕获并要求 **100% 行覆盖**；对纯接口/纯声明文件，如果包含默认实现或 `const` 以外的可执行行，必须补充对应单测，禁止滥用 `pure_declarations` 排除。
4. **`audio_output_monitor.dart` 消除 `cancel_subscriptions` 的精确改法**：现行代码在 `stop()` 中通过 `final events = _eventsSub; _eventsSub = null; unawaited(events?.cancel());` 先转移到局部变量再取消，触发了 analyzer 同字段追踪盲区。改为直接 `unawaited(_eventsSub?.cancel()); _eventsSub = null;` 即可在保持幂等清理的同时彻底删除 2 处 `// ignore: cancel_subscriptions`。
5. **共享总跟踪 Issue 与 PR #156 状态联动**：统筹启动时通过 `gh issue create --assignee wafer-li` 创建唯一总跟踪 Issue；PR 1 正文使用 `Part of #<issue>`，PR 2（本方案）正文使用 `Closes #<issue>` 关账；由于 PR #156（`docs/design/quality_gates_strict.md`）已合入 `main@9513313`，PR 2 同步将其状态头与 §15 更新为“已全量实施（0 基线）”。
6. **PR 1 合入后的基线重扫与 300s 计时边界**：PR 1 合入 `main` 后，执行 PR 2 批次 1 前必须先基于最新 `main` 重跑 AST 扫描以刷新精确的剩余违规清单（排除已被 PR 1 删除/合规化的项）；同时在改造 `run-test-coverage/action.yml` 时务必把 300s 耗时阻断限定在单次全量测试，避免变更测试的 5 轮随机序复跑挤占单套计时预算。

---

## 9. 已实施说明与剩余事项

### 9.1 已落地内容

1. **门禁引擎**：`tool/ci/lib/src/static/` 下已实现并接入 [complexity.dart](../../tool/ci/lib/src/static/complexity.dart)（CC 含 `??`/`??=`、认知复杂度、嵌套深度、逻辑行、参数个数、单表达式逻辑符、`switch` 分支、返回点、卫语句）、`aggregates.dart`（Avg/P95/P99 与模块均值和超标率）、[file_metrics.dart](../../tool/ci/lib/src/static/file_metrics.dart)（逻辑行 / fan-out / 顶层公开 API / 函数数，并启用 stale 即 FAIL 的 `frozen` 台账）、[public_api.dart](../../tool/ci/lib/src/static/public_api.dart)（外部使用率与 `fan-in ≥ 20` 稳定签名守卫）、[architecture.dart](../../tool/ci/lib/src/static/architecture.dart) 与 [cycles.dart](../../tool/ci/lib/src/static/cycles.dart)（`allow`/`allowed` 清零、`state_*`/`ui_*`/`module_internal_globs` 边界）、`hygiene.dart`、[ignores.dart](../../tool/ci/lib/src/static/ignores.dart)、`expiry.dart`、`ratchet_guard.dart`、`test_quality.dart`，以及升级后的 [quality_report.dart](../../tool/ci/lib/src/static/quality_report.dart)；对应自测位于 `tool/ci/test/`。
2. **复杂度、文件度量、公开 API 与覆盖率门禁**：分支覆盖率经 `flutter test --coverage --branch-coverage` 接入并硬达标 `branch.min_percent: 90.0`、`new_files.min_percent: 100.0`、结构化 `exclude` 三要素校验（见 [coverage_thresholds.yaml](../../tool/ci/coverage_thresholds.yaml)）；[lcov.dart](../../tool/ci/lib/src/lcov.dart) / [git_diff.dart](../../tool/ci/lib/src/git_diff.dart) 已完整支持 `BRDA:`/`BRF:`/`BRH:` 与新增文件识别。
3. **CI 接线**：[run-static-analysis/action.yml](../../.github/actions/run-static-analysis/action.yml) 调用 `dart run bin/static_checks.dart`（PR 下传 `--base-ref`）并执行 `tool/ci` 自测；[run-test-coverage/action.yml](../../.github/actions/run-test-coverage/action.yml) 落地 300s 单次全量计时阻断与变更测试分片并行复跑；新增 [flake-check.yml](../../.github/workflows/flake-check.yml)（100 轮随机序）、`security.yml` OSV High/Critical 阻断与 `check_outdated_deps.py`、`check_binary_size.py` / `check_cold_start.py`（体积门禁在 [ci.yml](../../.github/workflows/ci.yml) 的 Windows / macOS compile job 与 [release.yml](../../.github/workflows/release.yml) 的 Debian / Windows / macOS smoke job 中运行；[packaging.yml](../../.github/workflows/packaging.yml) 仅执行打包 dry-run 契约、不重复测量体积；Linux bundle 因 `ci-linux` 容器内无 Python 解释器，改在 Debian smoke job 中测量）。Sonar 门禁采用降级口径：`main` 与 PR 运行强制校验全部指标，非 `main` 分支的 403 响应写出 `SKIPPED` 并放行（见 §7.2 说明）。
4. **零基线策略**：[static_checks.yaml](../../tool/ci/static_checks.yaml) 的 `architecture.allow`、`cycles.allowed`、`complexity.frozen`、`file_metrics.frozen`、`ignores.frozen` 全部为 `[]`，[coverage_thresholds.yaml](../../tool/ci/coverage_thresholds.yaml) 为 `mode: enforce`；配套的 `expiry.dart` + `ratchet_guard.dart` 禁止后续新增、放宽或续期任何例外。

### 9.2 剩余事项（均为运行态运维项）

1. **首个体积与冷启动基线尚待实测**：`tool/ci/binary_size_baseline.json` 与 `tool/ci/cold_start_baseline.json` 目前为空载荷 `{}`，首个基线（二进制体积增幅 > 3% 阻断、冷启动增幅 > 10% 阻断）需先在真实的分平台 CI 构建中采集到实际数值后再提交锁定；在此之前基线**未锁定**（对应 §0 决策 #10 的修订口径）。
2. **100 轮 Flake 预跑尚未执行**：[flake-check.yml](../../.github/workflows/flake-check.yml) 工作流已就绪，但 PR #166 合入前手动跑绿 1 次的预跑仍在待办，尚未执行。
3. **PR 元数据维持 `Part of`**：PR #166 目标分支为 `release/v0.5.0`，正文在发布分支合回 `main` 之前保持 `Part of #160`；待发布分支合回 `main` 后再改为 `Closes #160` 关账。

### 9.3 验证命令

```bash
cd tool/ci && dart test
cd tool/ci && dart run bin/static_checks.dart --repo ../..
```

