# 严格质量门禁实现差距审计（Strict Quality Gates Gap Audit）

> 状态：一次性审计快照，只记录事实、证据与差距，不含代码改动。
> 审计对象：`feat/quality-gates-strict-impl` 分支 worktree，HEAD `1fd8a51`，并计入审计当时工作区中 14 个已修改、3 个新增但未提交的文件。
> 对照方案：[quality_gates_strict_implementation_design.md](../design/quality_gates_strict_implementation_design.md)
> 对照标准：[quality_gates_strict.md](../design/quality_gates_strict.md)
> 基线：`origin/main@f4f9749`
> 日期：`2026-12-14`

---

## 0. 结论摘要

方案主体已经落地：门禁引擎、六个重构批次、覆盖率政策、工程门禁与状态文档更新均已完成，在审计对象工作区中不带 `--base-ref` 运行 `static_checks` 的 10 项检查全部 `pass`，`baseline` / `allow` / `cycles` / `ignores` 四类台账均为空；`tool/ci` 的 35 个 Dart 测试与 56 个 Python 单元测试全部通过。

尚未完成的内容共 5 组，按文件归并如下：

| 组 | 文件 | 缺口性质 |
|---|---|---|
| 门禁引擎 | [public_api.dart](../../tool/ci/lib/src/static/public_api.dart) | 未实现（首个落地 PR 豁免、库级签名快照） |
| 门禁引擎 | [complexity.dart](../../tool/ci/lib/src/static/complexity.dart) | 未实现（卫语句规则 2） |
| 门禁引擎 | [file_metrics.dart](../../tool/ci/lib/src/static/file_metrics.dart) | 配置项无实现（`frozen` 为死键） |
| 覆盖率与基线 | [coverage_thresholds.yaml](../../tool/ci/coverage_thresholds.yaml) | 偏离方案（多 15 条排除） |
| 覆盖率与基线 | [binary_size_baseline.json](../../tool/ci/binary_size_baseline.json)、[cold_start_baseline.json](../../tool/ci/cold_start_baseline.json) | 未执行（首基线未锁定） |
| CI 与工作流 | [ci.yml](../../.github/workflows/ci.yml) | 未生效（PR 未触发；`BASE_SHA` 为空） |
| CI 与工作流 | [run-test-coverage/action.yml](../../.github/actions/run-test-coverage/action.yml) | 未达标（302s > 300s） |
| CI 与工作流 | [flake-check.yml](../../.github/workflows/flake-check.yml) | 未执行（未注册，无法预跑） |
| CI 与工作流 | [packaging.yml](../../.github/workflows/packaging.yml) | 偏离方案（无体积门禁） |
| CI 与工作流 | [check_sonar_gate.py](../../tool/ci/check_sonar_gate.py) | 环境阻塞（非 main 分支 403） |
| 代码与测试 | `lib/state/app/`、`lib/contest_run/`、`lib/training/`、`lib/ui/`、`test/` 共 17 个文件 | 未提交（工作区收尾改动） |
| 文档与交付 | [quality_gates_strict_implementation_design.md](../design/quality_gates_strict_implementation_design.md) | 状态头与 §9 过时 |
| 文档与交付 | PR #166 元数据 | 偏离方案（`Part of` 而非 `Closes`；目标 `release/v0.5.0`） |

其中最关键的一条事实是：**CI 中 `Static Analysis` 的 `Public API` 显示 `pass`，并不代表稳定 API 守卫通过**。该 PR 由 `release/v0.5.0` 承接，而 [ci.yml](../../.github/workflows/ci.yml#L24-L26) 的 `pull_request.branches` 只有 `[main, dev]`，因此 PR 从未触发 CI；现有运行全部是 `workflow_dispatch`，`BASE_SHA` 为空，`Fetch the PR base` 步骤被跳过，ratchet、稳定 API、Diff 覆盖率、新增文件 100% 与变更测试 5 轮复跑都没有真正执行。带 `--base-ref 2348d0c` 实跑时，`Public API` 直接报出 **193 条**违规。

---

## 1. 审计方法与实测记录

| 项目 | 命令 | 结果 |
|---|---|---|
| 静态门禁（无 base-ref） | `cd tool/ci && dart run bin/static_checks.dart --repo ../..` | 10 项全 `pass`，0 baseline / 0 allow / 0 cycles / 0 ignores，1,492 tests、5,176 assertions、断言比 3.47 |
| 静态门禁（带 base-ref） | `... --repo ../.. --base-ref 2348d0c` | `Public API` **fail，193 条**；`Ratchet guard` pass；其余 9 项 pass |
| tool/ci Dart 自测 | `cd tool/ci && dart test` | 35 passed |
| Python 门禁脚本自测 | `cd tool/ci && python3 -m unittest discover -s . -p 'test_*.py'` | Ran 56 tests，OK |
| 分支/PR 状态 | `gh pr view 166`、`gh pr checks 166` | PR 目标 `release/v0.5.0`，`isDraft=false`；checks 仅有 `SonarCloud Code Analysis`（fail） |
| Workflow 注册表 | `gh api repos/SSBContestRunner/ssb_runner/actions/workflows` | 无 `flake-check.yml` |

本地复现注意：如果此前跑过覆盖率，`test/.coverage_all_files_test.dart` 锚文件会残留并被 Ignore audit 命中（该文件含 `ignore_for_file`）。它是 `.gitignore` 的临时产物，CI 会在测试后删除；本地审计前需先清理，否则会得到一条与源码无关的 `Ignore audit fail`。本文所有 `static_checks` 结果均已清理该文件后测得。

---

## 2. 已落地清单（核对通过）

- **门禁引擎**：[expiry.dart](../../tool/ci/lib/src/static/expiry.dart)、[ratchet_guard.dart](../../tool/ci/lib/src/static/ratchet_guard.dart)、[aggregates.dart](../../tool/ci/lib/src/static/aggregates.dart)、[hygiene.dart](../../tool/ci/lib/src/static/hygiene.dart)、[ignores.dart](../../tool/ci/lib/src/static/ignores.dart)、[test_quality.dart](../../tool/ci/lib/src/static/test_quality.dart)、[dead_files.dart](../../tool/ci/lib/src/static/dead_files.dart)、[architecture.dart](../../tool/ci/lib/src/static/architecture.dart)、[cycles.dart](../../tool/ci/lib/src/static/cycles.dart)，以及 [quality_report.dart](../../tool/ci/lib/src/static/quality_report.dart) 的 `schemaVersion: 2`。
- **复杂度引擎**：`??` / `??=` 计点、`else if` 不加层、`switch` 只加一层、`countEffectiveLines` 统一口径、`params` / `boolean_ops` / `switch_cases` / `returns` / `isWidgetBuild` / `guardClauseViolations`（规则 1）均已实现。
- **覆盖率链路**：`--branch-coverage`、300s 计时步骤、变更测试 5 轮复跑、`BRDA:` 解析与回写、`addedFiles()`、`branch.min_percent: 90`、`new_files.min_percent: 100`、`{pattern, category, reason}` 结构化排除校验、`genhtml --branch-coverage`。
- **工程门禁**：Sonar 五项指标、OSV High/Critical 阻断、`dependency-freshness`、macOS warnings-as-errors、`tool/ci` 自测接入、`fix:` PR 回归测试校验、质量报告 artifact、冷启动脚本接入三个 smoke 脚本、体积脚本接入 `ci.yml` 与 `release.yml`。
- **代码重构**：批次 1–6 完成，严格阈值下 0 债务（见 §1 第一行）。
- **文档**：[quality_gates_strict.md](../design/quality_gates_strict.md) 状态头与 §15 已更新为“已全量实施（0 基线）”。

---

## 3. 未落地清单（按文件）

### 3.1 门禁引擎

#### 3.1.1 `tool/ci/lib/src/static/public_api.dart`

| 缺口 | 方案出处 | 现状 |
|---|---|---|
| 缺少“首次落地 PR 豁免”：base 策略尚未启用稳定 API 守卫时应跳过比对，自下一个 PR 起才永久生效 | §0 决策 #7、§3.3 | 只要传入 `--base-ref` 就无条件比对（[L107-L156](../../tool/ci/lib/src/static/public_api.dart#L107-L156)），本 PR 对 base 产生 193 条 `removed or renamed` / `signature changed` |
| 签名快照不跟随 `part` 与 `export` 链，库级公开 API 不完整 | §3.3（“AST 公开签名快照”）、§5.1（允许原子拆分） | [`_signaturesOf`](../../tool/ci/lib/src/static/public_api.dart#L254-L280) 只遍历单个文件的 `unit.declarations`；`AppSettings` / `AppTheme` 的成员被拆到 part 文件后即被判定为删除，provider barrel 改为 `export` 后同样被判删除 |

实测违规分布（`--base-ref 2348d0c`，共 193 条）：

| 文件 | 条数 | 机制 |
|---|---:|---|
| `lib/contest_type/contest_definition.dart` | 49 | part 拆分 |
| `lib/settings/app_settings.dart` | 36 | part 拆分（`extension ... on AppSettings`） |
| `lib/training/training_profile.dart` | 26 | part 拆分 |
| `lib/state/settings_providers.dart` | 24 | 改为 re-export barrel |
| `lib/state/contest_providers.dart` | 19 | 改为 re-export barrel |
| `lib/training/session_review.dart` | 10 | part 拆分 |
| `lib/state/app_providers.dart` | 9 | 改为 re-export barrel |
| `lib/ui/theme/app_theme.dart` | 8 | part 拆分 |
| `lib/logging/app_logger.dart` | 4 | part / 签名调整（本 PR 白名单允许） |
| `lib/contest_run/new/contest_manager.dart` | 4 | 协调器拆分（本 PR 白名单允许） |
| `lib/contest_run/key_event_handler.dart` | 2 | 键盘端口抽取（本 PR 白名单允许） |
| `lib/audio/audio_loader.dart` | 1 | part / 签名调整 |
| `lib/audio/audio_alert_state.dart` | 1 | 签名调整 |
| **合计** | **193** | |

结论：即使按方案的“本 PR 允许原子改签名”，也需要 (a) base 未启用守卫时跳过，(b) 快照按库（main + parts + re-export）聚合，否则该守卫在真实 PR 上必然全红。

#### 3.1.2 `tool/ci/lib/src/static/complexity.dart`

| 缺口 | 方案出处 | 现状 |
|---|---|---|
| 卫语句检查只实现规则 1（`if { 多行/含嵌套 } else { return/continue/break/throw }` 反转早退），缺规则 2：“`_depth >= 2` 的 `if` 分支仍嵌套控制流且覆盖父块尾部全部语句” | §3.2 `guardClauseViolations` | [`_guardClauseViolation`](../../tool/ci/lib/src/static/complexity.dart#L610-L619) 只判断 `else` 是否为终止语句；`complexity_test.dart` 也只断言规则 1 |

#### 3.1.3 `tool/ci/lib/src/static/file_metrics.dart`

| 缺口 | 方案出处 | 现状 |
|---|---|---|
| `file_metrics.frozen` 无任何实现：既不解析，也无例外登记与 stale 检查，`ratchet_guard` 只能阻止新增条目 | §4.1 目标 schema、§0 决策 #1（`file_metrics.frozen = 0`） | 文件策略只解析 `max_*` 与 `min_public_symbol_usage_percent` / `stable_fanin_threshold`；配置里的 `frozen: []` 是死键，与 `complexity.baseline` 不对称 |

### 3.2 覆盖率与工程基线

#### 3.2.1 `tool/ci/coverage_thresholds.yaml`

| 缺口 | 方案出处 | 现状 |
|---|---|---|
| 共 21 条 `exclude`，方案 §4.2 只定义 6 条；多出的 15 条为 `pure_declarations` / `platform_unreachable`，这些文件因此不进入 `new_files == 100%` 门禁 | §4.2、§8 陷阱 3（“禁止滥用 `pure_declarations` 排除”） | 额外条目包括 3 个 state barrel、9 个 contest_run/settings/audio 端口与值类型、lifecycle 端口、条件导入 façade、`crash_verification_web_widget.dart` |

需要逐条确认：确属纯声明/不可达的保留，有可执行行的补测试并移出排除，否则 `new_files` 门禁被稀释。

#### 3.2.2 `tool/ci/binary_size_baseline.json` + `tool/ci/check_binary_size.py`

| 缺口 | 方案出处 | 现状 |
|---|---|---|
| 未锁定首个体积基线 | §0 决策 #10（“以 PR 1 合入后的 Riverpod 3 态实测值锁定首个基线”） | 基线文件内容为 `{}`，脚本在无基线时只输出 `::notice::` 放行（3% 预算实际未生效） |

#### 3.2.3 `tool/ci/cold_start_baseline.json` + `tool/ci/check_cold_start.py`

| 缺口 | 方案出处 | 现状 |
|---|---|---|
| 未锁定首个冷启动基线 | §0 决策 #10 | 基线文件内容为 `{}`，脚本只输出 notice 放行（10% 预算实际未生效） |

### 3.3 CI 与工作流

#### 3.3.1 `.github/workflows/ci.yml`

| 缺口 | 方案出处 | 现状 |
|---|---|---|
| `pull_request.branches` 只有 `[main, dev]`，而 PR #166 目标 `release/v0.5.0`，PR 从未触发 CI | §3.1、§3.3、§3.5、§7.2 | 最近 4 次运行全部为 `workflow_dispatch`；日志中 `BASE_SHA:` 为空、`Fetch the PR base` 为 `skipped`；`gh pr checks 166` 只有 Sonar |
| 因 `BASE_SHA` 为空，以下门禁在该 PR 上从未执行：ratchet guard、稳定 API 比对、Diff 覆盖率、`new_files` 100%、变更测试 5 轮复跑 | 同上 | 手动运行只能验证无 base 的部分；`Public API` 的 `pass` 属于未运行守卫的假阳性绿灯 |

#### 3.3.2 `.github/actions/run-test-coverage/action.yml`

| 缺口 | 方案出处 | 现状 |
|---|---|---|
| 300s 预算未达标 | §0 决策 #10、§3.5、§6.4 | 最新 run `1fd8a51` 实测 **302s**，`::error::Full suite run took 302s, over the 300s budget`；上一次 357s |
| 变更测试 > 30 个时用 `xargs -n 30` 串行分批，不是方案要求的“并发分片” | §3.5 | [L154](../../.github/actions/run-test-coverage/action.yml#L154) 行为串行批处理 |

#### 3.3.3 `.github/workflows/flake-check.yml`

| 缺口 | 方案出处 | 现状 |
|---|---|---|
| 无法在合入前预跑：workflow 不在默认分支，未注册到 Actions，`workflow_dispatch` 不可用 | §0 决策 #10（“PR 2 合入前手动跑绿 1 次”）、§3.6 | `gh api .../actions/workflows` 无 `Flake check`；需要临时触发方式（分支上的 `push`/`pull_request` 触发）或本地执行 100 轮并留证 |

#### 3.3.4 `.github/workflows/packaging.yml`

| 缺口 | 方案出处 | 现状 |
|---|---|---|
| 没有二进制体积对比 | §3.6（“在 `ci.yml` / `packaging.yml` 输出对比基线”） | 实际落在 `ci.yml`（Windows/macOS compile job）与 `release.yml`（Linux/Windows 发布 smoke）；packaging 是 dry-run 契约，属可解释偏离，但需对齐文档口径 |

#### 3.3.5 `tool/ci/check_sonar_gate.py`（配合 `ci.yml` 的 Sonar job）

| 缺口 | 方案出处 | 现状 |
|---|---|---|
| 非 main 分支无法通过质量门 | §7.2（Code Quality 必须绿灯） | 手动运行报 `SonarCloud API /api/qualitygates/project_status returned HTTP 403: Organization is not allowed to access data from non main branches`；同时 `Download coverage report` 因上游测试失败拿不到 artifact，形成级联失败 |

### 3.4 代码与测试（工作区未提交）

`git status` 显示 14 个已修改、3 个新增文件，均未提交、未推送：

| 文件 | 改动内容 |
|---|---|
| `lib/state/app/app_media_bootstrap.dart` | 默认 monitor 钩子改用 import 前缀 tear-off，删除 shadow 包装函数 |
| `lib/state/app/app_process_bootstrap.dart` | restart / challenge 改用 tear-off；保留非常量 `computePool.init` 包装 |
| `lib/state/app/app_runtime_bootstrap.dart` | database / logging / health 改用 tear-off，删除三个 shadow 包装函数 |
| `lib/state/app/app_window_bootstrap.dart` | window 钩子改用 tear-off，删除 shadow 包装函数 |
| `lib/contest_run/state_machine/single_call/qso_effect_playback.dart` | 删除 `PlayRemoteAudio.targetCall`、`DelayedRemoteAudio` 的三个转发 getter |
| `lib/contest_run/state_machine/single_call/qso_machine_transition_log.dart` | Run logger 删除 S&P 专属字段函数 |
| `lib/contest_run/state_machine/single_call/single_call_run_round.dart` | 删除 `PileupRound.isEmpty` |
| `lib/contest_run/state_machine/single_call/single_call_run_state_search_and_pounce.dart` | 删除 `SpSigningOff` 的 3 个未使用 getter |
| `lib/contest_run/state_machine/single_call/single_call_run_state_waiting.dart` | 删除两个状态的 `pileupExchanges` |
| `lib/training/training_profile_audio.dart` | 删除 `questionSeed` getter |
| `lib/ui/main_page/qso_dom_focus.dart` | 新增 `@visibleForTesting` 的 `textInputAttached` seam |
| `lib/ui/main_page/qso_console_field_row.dart` | 新增 `// coverage:ignore-line`（**新豁免标记**，与方案 §3.4/§8 的零豁免口径相抵触，提交前需确认） |
| `test/contest_run/single_call_run_state_machine_edges_test.dart` | 新增 3 个单呼号用例 |
| `test/ui/qso_console_test.dart` | 新增小写交换草稿归一化用例 |
| `test/contest_run/contest_run_keyboard_test.dart`（新增） | 键盘端口与输入处理测试 |
| `test/state/app_process_bootstrap_test.dart`（新增） | 默认 bootstrap 计算池启停测试 |
| `test/ui/qso_dom_focus_test.dart`（新增） | 分离输入 focus 修复测试 |

### 3.5 文档与交付

| 缺口 | 方案出处 | 现状 |
|---|---|---|
| 方案文档自身状态过时 | — | [quality_gates_strict_implementation_design.md](../design/quality_gates_strict_implementation_design.md#L3) 仍写“**未编写代码**”，[§9](../design/quality_gates_strict_implementation_design.md#L447) 仍写“未实施说明” |
| PR 未使用 `Closes` | §0 决策 #5（PR 2 用 `Closes #<issue>`） | PR #166 正文为 `Part of #160`，issue #160 仍 open（PR 说明称等 release 合回 main 再关） |
| 交付基线与方案假设不一致 | §0 决策 #1（基于 PR 1 合入 `main` 后实施 PR 2） | PR 目标为 `release/v0.5.0`；这正是 §3.3.1 中 PR 门禁不触发的根因 |

---

## 4. CI 运行证据

| Run | HEAD | 事件 | 失败任务 | 关键错误 |
|---|---|---|---|---|
| `49318561392` | `1fd8a51` | `workflow_dispatch` | Test & Coverage、Sonar | 全量套件 302s 超 300s；Sonar 403 |
| `49309017838` | `e9fbff1` | `workflow_dispatch` | Test & Coverage、Sonar | `1523 tests passed, 1 failed` |
| `49303478010` | `47ee947` | `workflow_dispatch` | Test & Coverage、Sonar | 全量套件 357s 超 300s |
| `49300041373` | `9d4f94b` | `workflow_dispatch` | Test & Coverage、Sonar | 依赖解析阶段失败 |

最近一次 `Static Analysis`（run `49318561392`）结论为 success，但其 `Public API` 是在 `BASE_SHA` 为空的情况下测得的，不能作为稳定 API 守卫通过的证据。

---

## 5. 处置优先级

| 优先级 | 文件 | 动作 |
|---|---|---|
| P0 | `.github/workflows/ci.yml` | 让 `release/**` 也触发 `pull_request`（或按方案改投 `main`），使所有依赖 base ref 的门禁真正执行 |
| P0 | `tool/ci/lib/src/static/public_api.dart` | 补 base 未启用守卫时的跳过；签名快照跟随 `part` / `export` 链，消除 193 条误报 |
| P1 | `.github/actions/run-test-coverage/action.yml` | 压回 300s 以内；变更测试分片改为并发 |
| P1 | `tool/ci/check_sonar_gate.py` / Sonar job | 非 main 分支 403 的降级或跳过策略 |
| P2 | `tool/ci/binary_size_baseline.json`、`tool/ci/cold_start_baseline.json` | 在各平台实测后写入首个基线，让 3% / 10% 预算生效 |
| P2 | `tool/ci/coverage_thresholds.yaml` | 逐条复核 15 条额外排除，能测则移出 |
| P2 | `tool/ci/lib/src/static/complexity.dart` | 补卫语句规则 2 与对应单测 |
| P2 | `.github/workflows/flake-check.yml` | 提供合入前可执行的触发方式，并完成一次 100 轮绿跑 |
| P3 | `tool/ci/lib/src/static/file_metrics.dart` | 补齐 `file_metrics.frozen` 台账与 stale 检查，或删除该配置键 |
| P3 | 工作区 14+3 个文件 | 复核 `// coverage:ignore-line` 后提交、推送 |
| P3 | 方案文档与 PR 元数据 | 更新状态头/§9；决定 `Closes` 与目标分支口径 |

---

## 6. 附录：方案章节与落地状态对照

| 方案章节 | 状态 | 说明 |
|---|---|---|
| §3.1 `expiry.dart` / `ratchet_guard.dart` | 已实现 | 当前因 PR 未触发而未实际运行 ratchet |
| §3.2 复杂度引擎与聚合 | 部分实现 | 卫语句规则 2 缺失 |
| §3.3 文件指标 / 公开 API / 架构 / 环 | 部分实现 | `public_api.dart` 两处缺口；`file_metrics.frozen` 无实现；其余已实现 |
| §3.4 豁免、注释卫生、反作弊 | 已实现 | `analysis_options.yaml` 已收紧 |
| §3.5 覆盖率与分支覆盖率 | 已实现 | 阈值链路完整，但 CI 尚未成功跑通（300s） |
| §3.6 Sonar / 安全 / 依赖 / 工程门禁 | 基本实现 | 体积基线为空；packaging 无体积门禁；Sonar 非主分支 403 |
| §4 目标配置 Schema | 基本一致 | `coverage_thresholds.yaml` 多 15 条排除 |
| §5 全量归零重构 | 已实现 | 严格阈值下 0 债务 |
| §6 覆盖率补齐 | 已实现（待 CI 验证） | 本地声明 total 98.2% / branch 93.1%，CI 从未通过 |
| §7 Commit 编排与验收 | 部分完成 | 文档状态已更新；`Closes`、flake 预跑未完成 |
| §8 实施陷阱 | 部分遵守 | 陷阱 3（`pure_declarations` 排除）被突破 |
| §0 决策 #10 工程运行态指标 | 部分完成 | 体积/冷启动基线未锁定 |
