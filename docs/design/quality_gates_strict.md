# 严格质量门禁标准（Strict Quality Gates）

> 状态：**已全量实施（0 基线）**。本文档定义的阈值、检查项与台账已全部落地到 [static_checks.yaml](../../tool/ci/static_checks.yaml)、[coverage_thresholds.yaml](../../tool/ci/coverage_thresholds.yaml) 与 CI 工作流；`complexity.baseline`、`file_metrics.frozen`、`architecture.allow`、`cycles.allowed`、`ignores.frozen` 均为空。
> 实施分支：`feat/quality-gates-strict-impl`（实施设计与分批顺序见 [quality_gates_strict_implementation_design.md](./quality_gates_strict_implementation_design.md)）
> 日期：`2026-12-14`
> 关联文档：[ci_coverage_and_static_analysis_design.md](./ci_coverage_and_static_analysis_design.md)、[ci_code_quality_report_design.md](./ci_code_quality_report_design.md)、[test_coverage_95_design.md](./test_coverage_95_design.md)
> 关联实现：[static_checks.yaml](../../tool/ci/static_checks.yaml)、[coverage_thresholds.yaml](../../tool/ci/coverage_thresholds.yaml)、[complexity.dart](../../tool/ci/lib/src/static/complexity.dart)、[quality_report.dart](../../tool/ci/lib/src/static/quality_report.dart)、[ci.yml](../../.github/workflows/ci.yml)

---

## 0. 结论摘要

| # | 议题 | 结论 |
|---|---|---|
| 1 | 定位 | 本文档定义的是**高标准目标态**，不是当前门禁的复述。现值只出现在「现状差距」与「落地映射」两节，用于衡量距离。 |
| 2 | 核心原则 | 三条：**单点不允许超标（以 max 为准，不以 avg 为准）**、**例外必须带到期日**、**基线只减不增且最终为零**。 |
| 3 | 与现行门禁的关系 | 现行门禁（CC 15 / 嵌套 4 / 80 行 / 目录 floor 90–97.5）是**过渡期档位**；本文档是其收紧后的目标档位。 |
| 4 | 生效方式 | 不允许一次性切换。必须按 §7 的「存量冻结 + 新增零容忍 + 逐条回收」执行，否则 CI 立即全红并被迫回退。 |
| 5 | 本次落盘边界 | 仅新增本文档。不新增检查、不改阈值、不动 `baseline` 台账、不改工作流。 |

---

## 1. 设计原则

1. **max 优先于 avg**：平均值会被大量胶水代码摊平，掩盖长尾。任何"平均达标"但存在超标单点的状态，一律判不合格。
2. **门禁必须可解释**：每条阈值都能回答"为什么是 10 而不是 15"——通常是"超过它之后，单函数的分支路径无法在 review 期被完整推理"。
3. **存量与增量分离**：存量走冻结台账，新增走零容忍。混在一起的结果是标准被关掉。
4. **例外有寿命**：没有到期日的例外等于永久豁免，等同于删掉该条门禁。
5. **禁止复杂度转移**：拆分函数不能以制造 God File、超限 fan-out 或超深继承为代价（见 §8）。

---

## 2. 指标定义与判定口径

| 指标 | 定义 | 计算口径 |
|---|---|---|
| 圈复杂度 CC | 独立执行路径数 | `CC = 判定点个数 + 1`；判定点含 `if` / `else if` / `for` / `while` / `do` / `switch case`（每例）/ `catch` / 三元 `?:` / `&&` / `\|\|` / `??` / `??=`；`else` 与 `default` 不计 |
| 认知复杂度 | 按嵌套加权的分支成本 | 嵌套越深权重越高；用于与 CC 区分"分支多"与"嵌套深" |
| 嵌套深度 | 控制流块最大嵌套层数 | `if` / `for` / `while` / `switch` / `try` 累加 |
| 函数行数 | 逻辑行 | 不含空行与纯注释行 |
| 参数个数 | 形参总数 | 命名参数与位置参数一并计入 |
| fan-out | 单文件对外部 `lib/` 文件的 import 数 | 仅统计内部 import，不计 `dart:` 与三方包 |
| fan-in | 单文件被多少个 `lib/` 文件 import | 仅统计内部依赖 |
| 分支覆盖率 | 判定点被覆盖的比例 | 需 `--branch-coverage`，当前未接入 |

---

## 3. 函数级标准（S0：阻断合并）

| 指标 | 高标准值 |
|---|---|
| 圈复杂度 CC | **≤ 10** |
| 认知复杂度 | **≤ 10** |
| 嵌套深度 | **≤ 3** |
| 函数行数 | **≤ 50** |
| 参数个数 | **≤ 4** |
| 单行逻辑运算符个数 | **≤ 3**（`&&` / `\|\|` / `??` 混用） |
| 嵌套优先卫语句 | 任一分支不得嵌套 ≥2 层后仍继续展开 |
| 单函数 switch case 数 | **≤ 8**，超出改为表驱动/映射 |
| 单函数返回点 | **≤ 5** |

说明：CC 10 的界不是审美偏好。CC 11 起，一个函数的分支路径已经无法在一次 review 中被完整枚举，覆盖率也会退化为"抽样"。现行门禁的 15 是存量妥协值。

## 4. 聚合标准（S0：阻断合并）

| 指标 | 高标准值 |
|---|---|
| 平均 CC | ≤ 2.5 |
| P95 CC | ≤ 6 |
| P99 CC | ≤ 10 |
| 超标函数占比（CC>10 或 >50 行或嵌套>3） | **0%** |
| 复杂度基线台账条数 | **0** |
| 平均认知复杂度 | ≤ 3 |

聚合指标的作用是**发现退化趋势**，不作为放宽依据——P95 达标不能抵消任何一个 CC 44 的单点。

## 5. 文件与模块级标准

| 指标 | 高标准值 |
|---|---|
| 单文件逻辑行 | ≤ 300 |
| 单文件内部 import（fan-out） | ≤ 10 |
| 单文件公开 API 数 | ≤ 10 |
| 单文件函数数 | ≤ 30 |
| Widget `build` 行数 | ≤ 80，超出必须拆子 widget |
| 单模块平均 CC | ≤ 3.0 |
| 单模块超标函数 | 0 |
| 公开符号被外部使用率 | ≥ 80%（防半死接口） |

**fan-in 不设上限**，但设稳定性约束：fan-in ≥ 20 的文件，其公开 API **只增不改**，任何签名变更必须走兼容层并单独 PR。

## 6. 覆盖率标准（高标准档）

| 指标 | 高标准值 | 说明 |
|---|---|---|
| `lib/` 总体行覆盖 | **≥ 95%** | 现行 floor 为 95.5，已达 |
| 全局分支覆盖 | **≥ 90%** | 当前未测，需接入 |
| 新增/变更代码覆盖 | **≥ 95%** | 现行 diff 门禁 92 |
| 单目录 floor | **≥ 90%**（全部目录） | 现行最低 90 |
| 核心目录 floor | **≥ 98%**（audio / contest_run / db） | — |
| 新增文件行覆盖 | **100%** | 新文件不允许裸奔 |
| 重复率 | ≤ 1% | 现行未测 |
| 技术债比率（Sonar） | ≤ 5% | — |

反向约束（防止虚假达标）：

1. 每个目录至少包含一个**行为测试**（状态迁移、错误分支、音频路径），不允许只靠 getter/setter 撑数。
2. 覆盖率口径的 exclude 只允许四类：生成代码、平台不可达实现、编译期 DSL、纯声明文件。任何"为了达标"新增的 exclude 必须单独 PR 并说明理由。
3. 覆盖率不得作为**唯一**的质量信号：97.9% 的分支覆盖 + CC 596 行的函数共存，说明覆盖率高不蕴含可维护性。

## 7. 架构与依赖标准

| 指标 | 高标准值 |
|---|---|
| 分层越界例外 | **0** |
| Import 循环（含历史环） | **0** |
| 死文件 | **0** |
| 跨层反向依赖（domain → UI / `WidgetsBinding`） | **0** |
| 模块内部实现被跨模块直接 import | **0** |
| 三方依赖直接暴露到 UI 层 | **0** |
| 单文件导出符号中未使用者 | **0** |

现行状态中有 1 条架构例外（`lib/contest_run/new/contest_running_manager.dart` 在 domain 层直接观察 `WidgetsBinding`）与 1 个 3 文件历史环（`qso_effect` ↔ `single_call_run_event` ↔ `single_call_run_state`）。按本标准，两者都必须有到期日并最终清零。

## 8. 豁免与静态质量治理

| 指标 | 高标准值 |
|---|---|
| 新增 `// ignore` | **0**（含敏感规则与非敏感规则） |
| 存量 `// ignore` | 必须带：原因 + owner + 到期日 |
| 整文件屏蔽（`// ignore_for_file`） | **0** |
| `flutter analyze` issue（含 info） | **0** |
| Sonar violations / security hotspot | **0 / 0** |
| 游离 `TODO` / `FIXME` | **0**（必须带 issue 号） |
| 注释掉的代码块 | **0** |
| 未使用的私有成员 / 公开成员 | **0** |

**反作弊条款**（防止用拆分绕过复杂度门禁）：

1. 拆分后不得出现 >300 行文件、>30 函数文件或 fan-out >10 文件。
2. 不得通过"传给同一个参数对象"把分支转成布尔参数（布尔参数 `true/false` 实参属于同类问题，应改为具名策略或枚举）。
3. 不得通过 `dynamic` / 反射 / 字符串分派把可静态分析的分支藏起来。
4. 不得为新拆出的方法批量登记 `baseline` —— 拆分引入的新超标视同新增债务。

## 9. 测试质量标准

| 指标 | 高标准值 |
|---|---|
| bug 修复附带回归测试 | 强制 |
| 断言数 : 用例数 | ≥ 1.5 |
| 单平台单测总时长 | ≤ 5 分钟 |
| Flaky 用例 | 0（PR 命中易 flake 目录时 20 轮随机序 + 每周/手动 100 轮随机序，全部无失败） |
| Mock 范围 | 仅 mock 系统边界（IO、时间、平台通道），不 mock 内部业务类 |
| 对实现细节的耦合 | 禁止断言私有字段、调用顺序、内部日志文本 |

## 10. 工程与发布标准

| 指标 | 高标准值 |
|---|---|
| 构建告警（analyze + compiler） | 0 |
| 依赖漏洞（high / critical） | 0 |
| 依赖过时（major 落后 ≥2 版） | 0 |
| 二进制体积回归 | 单平台增幅 ≤ 3%，超出需说明 |
| 冷启动时间回归 | 增幅 > 10% 阻断 |
| 发布后崩溃率 | < 0.1% 会话 |

## 11. 存量迁移与例外规则（本标准能否落地的关键）

1. **存量冻结**：当前实测值登记为 `frozen` 台账，只允许下降，上升即失败。
2. **新增零容忍**：新代码一律按 §3–§9 判定，不得进入冻结台账。这是唯一"立即生效"的部分。
3. **例外三要素**：每条冻结或例外必须携带 `owner`、`issue`、`expires`（≤ 90 天）。到期未处理，CI 失败，不允许无声续期。
4. **专项回收 PR**：每次只下调台账、不掺功能改动，便于 review 区分「基线跟随」与「为过门禁而放宽」。
5. **回收顺序**：先回收实测已低于记录值的条目（零风险），再处理嵌套降级项，最后处理高 CC 重构项。

## 12. 现状差距（基线：CI run `49143431565`，`main@d65c704`）

| 指标 | 现状 | 目标 | 差距 |
|---|---|---|---|
| 最大 CC | 44（`matchPileupCallsign`） | ≤ 10 | 1 个点严重超标，Top-10 热点中 9 个 >10 |
| 最大认知复杂度 | 100 | ≤ 10 | 1 个点 |
| 最大嵌套 | 6 | ≤ 3 | 至少 5 处 >3 |
| 最长函数 | 596 行 | ≤ 50 | 1 个点（`initSingleCallRunStateMachine`） |
| 平均 CC | 2.4 | ≤ 2.5 | 达标 |
| P95 CC | 7 | ≤ 6 | 略超标 |
| 复杂度基线台账 | 45 条（`lib/ui` 24、`lib/contest_run` 10、`lib/audio` 8、`lib/platform` 2、`lib/logging` 1） | 0 | 其中 12 条实测已低于记录值，`stale` 0 |
| 最大 fan-out | 34（`settings_sheet.dart`） | ≤ 10 | 8 个文件 >10 |
| 最大 fan-in | 51（`app_logger.dart`） | 不设上限 | 需施加"只增不改"约束 |
| 架构例外 | 1 | 0 | 1 |
| 历史 import 环 | 1（3 文件） | 0 | 1 |
| `// ignore` | 2（敏感规则） | 0 新增 | 需补 owner + 到期日 |
| 覆盖率（`lib/` 总体） | 97.9% | ≥ 95% | 达标 |
| PR diff 覆盖率 | 92% | ≥ 95% | 需收紧 |
| 死文件 | 0 | 0 | 达标 |
| Sonar violations / security | 0 / 0 | 0 / 0 | 达标 |
| `flutter analyze` issue | 0 | 0 | 达标 |

结论：**平均水平与覆盖率已达标，差距集中在长尾单点（3 个热点）、文件级耦合（8 个文件）、以及 45 条台账未回收**。

## 13. 落地映射（仅记录目标值，本次不改动）

| 位置 | 现值 | 目标值 |
|---|---|---|
| [static_checks.yaml](../../tool/ci/static_checks.yaml) `complexity.max_cyclomatic` | 15 | **10** |
| `complexity.max_nesting` | 4 | **3** |
| `complexity.max_lines` | 80 | **50** |
| `complexity.baseline` | 45 条 | **0 条**（分阶段） |
| [coverage_thresholds.yaml](../../tool/ci/coverage_thresholds.yaml) `total.min_percent` | 95.5 | **95.0 起逐级升至 98** |
| `diff.min_percent` | 92.0 | **95.0** |
| `directories[].min_percent` | 90–97.5 | **「全部 ≥90，核心 ≥98」** |
| 新增检查项 | — | `max_params`、`max_boolean_ops`、`max_file_lines`、`max_fanout`、`max_public_api`、`max_switch_cases`、`exclude 白名单`、`expires` 字段 |

## 14. 验收与度量方式

| 维度 | 度量方式 |
|---|---|
| 函数级 | [static_checks.dart](../../tool/ci/bin/static_checks.dart) 输出的 `metrics.json` / `summary.md` |
| 覆盖率 | [coverage.dart](../../tool/ci/bin/coverage.dart) 生成的 LCOV 与 `coverage-report` artifact |
| 架构与依赖 | 分层、循环、fan-in / fan-out 章节 |
| 豁免 | `// ignore` 审计 + 到期日检查 |
| 长期趋势 | SonarQube Cloud 看板 + [README.md](../../README.md) 徽章 |

## 15. 实施状态

本文档定义的门禁已随 `feat/quality-gates-strict-impl` 一次性落地，仓库中不再保留过渡档位：

1. [static_checks.yaml](../../tool/ci/static_checks.yaml) 直接采用最终阈值：CC ≤ 10、认知 ≤ 10、嵌套 ≤ 3、函数 ≤ 50 逻辑行（Widget `build` ≤ 80）、参数 ≤ 4、单表达式逻辑运算符 ≤ 3、switch ≤ 8 例、return ≤ 5、强制卫语句；文件 ≤ 300 行、fan-out ≤ 10、公开 API ≤ 10、函数 ≤ 30、公开符号外部使用率 ≥ 80%；聚合 Avg CC ≤ 2.5、P95 ≤ 6、P99 ≤ 10、Avg Cog ≤ 3.0、模块 Avg CC ≤ 3.0。
2. `complexity.baseline`、`file_metrics.frozen`、`architecture.allow`、`cycles.allowed`、`ignores.frozen` 五本台账全部为空，任何新增超标即失败；`allow_ignore_for_file` 与 `allow_new_ignores` 同时关闭。
3. [coverage_thresholds.yaml](../../tool/ci/coverage_thresholds.yaml) 以 `flutter test --coverage --branch-coverage` 度量：分支 ≥ 90%、总行覆盖 ≥ 97%、核心目录（`lib/audio/`、`lib/contest_run/`、`lib/db/`）≥ 98%、PR 新增文件 100%、Diff ≥ 95%。
4. `test_quality`（断言比 ≥ 1.5、单用例至少一条断言、禁止在 `test/logging/**` 之外断言日志文本）与 `hygiene`（0 位置 `bool`、0 显式 `dynamic`、0 `// ignore`、0 游离 TODO、禁反射）已并入同一检查器并在 CI 中阻断。
5. 后续任何放宽都必须按 §11 的例外三要素（owner / issue / expires ≤ 90 天）登记，`ratchet_guard` 拒绝新增、放宽或续期。
6. §10 的工程门禁同步落地：[check_sonar_gate.py](../../tool/ci/check_sonar_gate.py) 增加 security hotspot、重复率与债务比五项指标；[security.yml](../../.github/workflows/security.yml) 增加 OSV High/Critical 阻断与 `dependency-freshness` job；macOS 原生构建开启 warnings-as-errors；[check_binary_size.py](../../tool/ci/check_binary_size.py)（3%）接入 [ci.yml](../../.github/workflows/ci.yml)、[packaging.yml](../../.github/workflows/packaging.yml)（dry-run 产物）与 [release.yml](../../.github/workflows/release.yml)，[check_cold_start.py](../../tool/ci/check_cold_start.py)（10%）接入三个 smoke test 脚本；质量报告升级为 `schemaVersion: 2`。
7. §9 的 5 分钟单测预算由 [run-test-coverage/action.yml](../../.github/actions/run-test-coverage/action.yml) 的 300s 计时步骤执行，只统计单次全量 `flutter test --coverage --branch-coverage`；并发固定为每个 vCPU 一个 runner（4 vCPU 上 8 个 runner 实测无收益且引发 widget 测试析构抖动）。依赖包的原生 build hook（cnativeapi、flutter_soloud，约 1,100 个 C/C++ 源文件）属于工具链构建而非用例执行，改由前面的独立步骤构建并缓存 `.dart_tool/hooks_runner`，使计时步骤在缓存冷热两种情况下都只度量测试本身。
8. §9 的 flaky 口径按轮次预算分档，由 [flake-check.yml](../../.github/workflows/flake-check.yml) 执行：PR 命中 `test/`、`lib/` 下的 `audio`、`state_machine`、`contest_run`、`state` 时跑 20 轮随机序，每周定时与手动触发跑 100 轮随机序。「连续 100 次不失败」仍是判定口径，PR 端只承担能在合并前跑完的预算（约 17 分钟），低频抖动由每周 100 轮兜底；每个 PR 另有 `run-test-coverage` 的 5 轮改动测试复跑。
