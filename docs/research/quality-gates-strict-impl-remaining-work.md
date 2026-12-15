# 严格质量门禁剩余事项清单（Strict Quality Gates Remaining Work）

> 状态：跟踪清单，供后续 PR 与发布收尾逐项核销。
> 来源：对 [quality-gates-strict-impl-gap-audit.md](./quality-gates-strict-impl-gap-audit.md) 审计快照的复审——快照中绝大多数缺口已在后续提交中补齐，本文只保留仍未完成的部分。
> 核对对象：`feat/quality-gates-strict-impl` worktree，HEAD `d907981`，工作区干净。
> 对照方案：[quality_gates_strict_implementation_design.md](../design/quality_gates_strict_implementation_design.md)
> 日期：`2026-12-15`

---

## 0. 摘要

方案主体已全部落地：门禁引擎、六个重构批次、覆盖率政策、工程门禁、CI 接线与文档状态均已完成，审计快照 §3 的 12 组缺口中 9 组已补齐。剩余 7 项，按性质分三类：

- **门禁未真正生效**：体积与冷启动预算因基线为空而只放行、不阻断。
- **相对方案的降级或偏离**：Sonar 非 main 分支跳过、覆盖率排除项超出方案、packaging 无体积门禁。
- **收尾与证据缺口**：新增门禁逻辑缺单测、100 轮 Flake 预跑无留档、PR 元数据未按决策口径收口。

| 编号 | 优先级 | 事项 | 性质 |
|---|---|---|---|
| R1 | P1 | 体积与冷启动基线未锁定，3% / 10% 预算不生效 | 门禁未生效 |
| R2 | P1 | Sonar 非 main 分支由阻断降级为跳过，且该路径无单测 | 方案偏离 |
| R3 | P2 | 覆盖率排除 21 条 vs 方案 6 条，方案 §4.2 未同步 | 方案偏离 |
| R4 | P2 | `packaging.yml` 无体积门禁，方案 §3.6 与实际接线不一致 | 方案偏离 |
| R5 | P2 | 稳定 API 豁免/闭包、`file_metrics.frozen` 缺单测 | 证据缺口 |
| R6 | P2 | 100 轮 Flake 预跑未留档 | 流程缺口 |
| R7 | P3 | PR 仍是 `Part of #160` 且目标为 `release/v0.5.0` | 元数据口径 |

---

## 1. 剩余事项

### R1（P1）体积与冷启动基线未锁定

| 项目 | 内容 |
|---|---|
| 现状 | [binary_size_baseline.json](../../tool/ci/binary_size_baseline.json) 与 [cold_start_baseline.json](../../tool/ci/cold_start_baseline.json) 内容均为 `{}`；[check_binary_size.py](../../tool/ci/check_binary_size.py) 与 [check_cold_start.py](../../tool/ci/check_cold_start.py) 在无基线时只输出 `::notice::` 并放行 |
| 方案出处 | §0 决策 #10、§3.6、§4.1；§9.2 已将其标为未锁定 |
| 影响 | “体积增幅 > 3% 阻断”“冷启动增幅 > 10% 阻断”实际不成立，当前只有对比输出，没有阻断能力 |
| 完成标准 | 在各平台真实构建中各执行一次 `--write-baseline`（Windows / macOS / Linux 体积；macOS / Windows / Debian 冷启动），把实测值提交进两个 JSON，并构造一次回归确认门禁会 fail；若决定推迟到发布后再锁定，需同步修订决策 #10 与 §9.2，避免文档声称已生效 |

### R2（P1）Sonar 非 main 分支降级为跳过

| 项目 | 内容 |
|---|---|
| 现状 | [check_sonar_gate.py](../../tool/ci/check_sonar_gate.py#L618-L627) 对“非 main 分支 + HTTP 403”输出 `SKIPPED` 报告并 `return 0`；[test_check_sonar_gate.py](../../tool/ci/test_check_sonar_gate.py) 未覆盖该分支 |
| 方案出处 | §7.2 要求 `Code Quality (SonarQube Cloud)` 必须绿灯 |
| 影响 | 任何非 main 分支的手动运行都会以“跳过”呈现为通过，与“必须绿灯”的原文口径不同；属于有意的行为降级，但没有写进方案 |
| 完成标准 | 二选一并落到文档与测试：(a) 保留降级，在 §7.2 / §9 写明“仅 main 与 PR 强制，非 main 分支 403 视为跳过”，并补单测；(b) 改为真正阻断或改用 PR 级分析接口 |

### R3（P2）覆盖率排除项超出方案

| 项目 | 内容 |
|---|---|
| 现状 | [coverage_thresholds.yaml](../../tool/ci/coverage_thresholds.yaml) 共 21 条 `exclude`：3 `generated`、3 `platform_unreachable`、1 `compile_time_dsl`、14 `pure_declarations`；方案 §4.2 的目标 schema 只有 6 条 |
| 已有缓解 | 每条都带 `{pattern, category, reason}`；14 条 `pure_declarations` 的理由为“无 LCOV 记录 / 仅 barrel 或接口”，抽查 `app_providers.dart`、`app_lifecycle_port.dart` 属实 |
| 影响 | 方案 §8 陷阱 3 明确禁止滥用 `pure_declarations`；15 条额外排除使 `new_files == 100%` 的覆盖面被稀释，且“能否补测移出”没有留痕 |
| 完成标准 | 逐条复核并留痕，能补测移出的移出；把 §4.2 目标 schema 同步为最终清单，并区分“纯声明”与“不可达”两类原因 |

### R4（P2）`packaging.yml` 无体积门禁

| 项目 | 内容 |
|---|---|
| 现状 | [packaging.yml](../../.github/workflows/packaging.yml) 未调用 `check_binary_size.py`；体积门禁落在 [ci.yml](../../.github/workflows/ci.yml) 的 Windows/macOS compile job 与 [release.yml](../../.github/workflows/release.yml) 的三个 smoke job |
| 方案出处 | §3.6 要求在 `ci.yml` / `packaging.yml` 输出对比基线；而 §9.1 只写 `ci.yml`，文档内部口径冲突 |
| 完成标准 | 修订 §3.6 与 §9.1 统一为“`ci.yml` 编译产物 + `release.yml` 发布 smoke，packaging dry-run 不重复测量”，或在 packaging 中补体积对比 |

### R5（P2）新增门禁逻辑缺单测

| 缺口 | 现状 |
|---|---|
| 稳定 API 首次落地豁免与 part/export 闭包 | [public_api.dart](../../tool/ci/lib/src/static/public_api.dart) 的 `_stableApiGuardEnabled()`、`_librarySignatures()`、`_baseLibrarySignatures()` 已实现，但 [static_rules_test.dart](../../tool/ci/test/static_rules_test.dart) 的 public api 组只有 3 个用例（extension、unused barrel export、无 part 的签名比对），未覆盖 part/export 聚合与 base 未启用守卫时的跳过 |
| `file_metrics.frozen` | [file_metrics.dart](../../tool/ci/lib/src/static/file_metrics.dart) 已实现解析、四维上限冻结与 stale FAIL，但测试里没有任何 file metrics 的 frozen 用例（仅 `ratchet_guard_test.dart` 出现空 `frozen: []` 的 YAML 片段） |
| Sonar 跳过路径 | 见 R2 |

完成标准：补齐上述单测，`cd tool/ci && dart test` 与 `python3 -m unittest discover -s tool/ci -p 'test_*.py'` 全绿。

### R6（P2）100 轮 Flake 预跑未留档

| 项目 | 内容 |
|---|---|
| 现状 | [flake-check.yml](../../.github/workflows/flake-check.yml) 已注册，并新增受路径过滤的 `pull_request` 触发；方案 §9.2 记录的“合入前手动跑绿 1 次（100 轮）”仍无留档 |
| 方案出处 | §0 决策 #10、§9.2 |
| 完成标准 | 一次 100 轮运行通过后，把 run 链接与日期写入方案 §9.2 或 PR #166 说明 |

### R7（P3）PR 元数据与决策口径不一致

| 项目 | 内容 |
|---|---|
| 现状 | PR #166 目标分支 `release/v0.5.0`，正文为 `Part of #160`，issue #160 仍 open |
| 方案出处 | §0 决策 #1（基于 `main` 实施）、决策 #5（PR 2 用 `Closes #<issue>`） |
| 说明 | 这是发布分支策略导致的既定偏离，方案 §9.2 已注明 |
| 完成标准 | `release/v0.5.0` 合回 `main` 后把 PR 正文改为 `Closes #160` 并关账；若分支策略固定，则同步修订决策 #1 / #5 的措辞 |

---

## 2. 本轮已确认落地（无需再处理）

- [public_api.dart](../../tool/ci/lib/src/static/public_api.dart)：首次落地豁免（base 策略未启用守卫时跳过比对）与 part / export / 条件导入闭包聚合已实现。
- [complexity.dart](../../tool/ci/lib/src/static/complexity.dart)：卫语句规则 2（嵌套尾部）已实现并有正反单测（commit `4ce5008`）。
- [file_metrics.dart](../../tool/ci/lib/src/static/file_metrics.dart)：`frozen` 不再是无实现的死键，解析、上限冻结与 stale FAIL 齐备。
- [ci.yml](../../.github/workflows/ci.yml)：`pull_request.branches` 已加入 `release/**`，依赖 base ref 的门禁可真正执行。
- [run-test-coverage/action.yml](../../.github/actions/run-test-coverage/action.yml)：变更测试改为按核数并发分片（`xargs -P`），300s 单次全量预算保留。
- [flake-check.yml](../../.github/workflows/flake-check.yml)：已注册到 Actions，并新增受路径过滤的 `pull_request` 触发。
- 审计快照记录的工作区 14 个修改 + 3 个新增文件已全部提交；`lib/ui/main_page/qso_console_field_row.dart` 的 `// coverage:ignore-line` 已在 `ab03a1d` 移除。
- 方案文档状态头与 §9 已更新为“已实施落地”；[static_checks.yaml](../../tool/ci/static_checks.yaml) 与方案 §4.1 目标 schema 一致（`exclude` 3 条、各台账为空、`policy.max_exception_days: 90`）。

---

## 3. 附录：复核命令

```bash
# 严格静态门禁（含 base-ref，可验证稳定 API 守卫）
cd tool/ci && dart run bin/static_checks.dart --repo ../.. --base-ref origin/release/v0.5.0

# 门禁引擎自测
cd tool/ci && dart test
cd tool/ci && python3 -m unittest discover -s . -p 'test_*.py'

# 覆盖率与分支覆盖率
flutter test --coverage --branch-coverage --test-randomize-ordering-seed random
cd tool/ci && dart run bin/coverage.dart report --repo ../.. --base-ref origin/release/v0.5.0

# 工作流静态校验
actionlint -color
```
