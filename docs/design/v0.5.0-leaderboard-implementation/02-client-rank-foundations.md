# 阶段 2：客户端排位本地地基

> 前置：阶段 1（G1）。后续：阶段 3、10。完成门：**G2**。
> 依据：[业务文档](../../research/v0.5.0-leaderboard-business-logic.md) §1.2、§4、§5.1–§5.2、§5.7、§6.5、§7.8。
> 目标：在**完全不联网、不发排位票**的情况下，把排位依赖的本地事实先做正确：确定性生成、完整包哈希、归一化、verified 结算、跳过语义和本地数据兼容。

## 1. 范围与原则

本阶段只改客户端领域层与本地持久化，不包含领票、上传、榜单 UI，也不启动 Worker。它与阶段 4 的后端地基可并行。

三个原则：

1. **练习反馈不回退**：raw 分、原有练习流程和旧 review 保持原样；排位口径只通过新增版本化路径进入。
2. **同一事实只有一套**：本地生成的包必须和离线生产包用同一套数据模型与完整哈希编码；verified 结算必须能被独立手算向量证明，不能由 `ScoreManager` 的累加结果改写而来。
3. **版本先于改动**：生成器、规则、内容或去重键任一改变，先确定版本归属，再改实现；不把旧历史悄悄按新口径重算。

### 1.1 现有触碰点（实施时逐一比对）

- 计分：[score_manager.dart](../../../lib/contest_run/score_manager.dart)（现有 verified 是 delta 累加，排位不得复刻）、[cq_wpx_score_calculator.dart](../../../lib/contest_type/cq_wpx/cq_wpx_score_calculator.dart)。
- 去重：[qso_duplicates.dart](../../../lib/contest_run/qso_duplicates.dart)（当前内部 `_duplicateKey` 按键入呼号，对外暴露 `uniqueQsos` / `isDuplicateQso`；排位真值呼号去重须采用纯增量新入口，不破坏既有稳定签名）。
- 生成/随机与状态流：[contest_answer_generator.dart](../../../lib/contest_run/new/contest_answer_generator.dart)、[contest_run_answers.dart](../../../lib/contest_run/new/contest_run_answers.dart)、[contest_run_spec.dart](../../../lib/contest_run/new/contest_run_spec.dart)、[contest_state_change_handler.dart](../../../lib/contest_run/new/contest_state_change_handler.dart)（及拆分部件 [contest_state_change_handler_round.dart](../../../lib/contest_run/new/contest_state_change_handler_round.dart)、[contest_state_change_handler_effect.dart](../../../lib/contest_run/new/contest_state_change_handler_effect.dart)、[contest_state_change_handler_prepared.dart](../../../lib/contest_run/new/contest_state_change_handler_prepared.dart)、[contest_state_change_handler_transmit.dart](../../../lib/contest_run/new/contest_state_change_handler_transmit.dart) 与 [contest_state_ports.dart](../../../lib/contest_run/new/contest_state_ports.dart)）、[session_random.dart](../../../lib/training/session_random.dart)、[replay_answer_source.dart](../../../lib/training/replay_answer_source.dart)。
- 计划/启动与 review/持久化：[run_plan.dart](../../../lib/contest_run/new/run_plan.dart)（已含 `ReplayAbortReason.challengeInvalid`）、[run_plan_resolver.dart](../../../lib/contest_run/new/run_plan_resolver.dart)、[contest_run_starter.dart](../../../lib/contest_run/new/contest_run_starter.dart)、[contest_run_launcher.dart](../../../lib/contest_run/new/contest_run_launcher.dart)、[contest_run_records.dart](../../../lib/contest_run/new/contest_run_records.dart)、[recorded_run_header.dart](../../../lib/contest_run/new/recorded_run_header.dart)、[contest_run_review.dart](../../../lib/contest_run/new/contest_run_review.dart)（`ContestRunReviewWriter`，review 构建与保存已从协调器迁至此文件）、[contest_manager.dart](../../../lib/contest_run/new/contest_manager.dart)（轻量生命周期协调器）、[session_review.dart](../../../lib/training/session_review.dart)（及拆分部件 [session_review_run.dart](../../../lib/training/session_review_run.dart)、[session_review_json.dart](../../../lib/training/session_review_json.dart) 与 [training_run_result.dart](../../../lib/training/training_run_result.dart)）、[share_payload.dart](../../../lib/training/share_payload.dart)（及拆分部件 [share_payload_model.dart](../../../lib/training/share_payload_model.dart)、[share_payload_codec.dart](../../../lib/training/share_payload_codec.dart)、[share_payload_encoding.dart](../../../lib/training/share_payload_encoding.dart)）、[qso_table.dart](../../../lib/db/table/qso_table.dart)、[event_log_table.dart](../../../lib/db/table/event_log_table.dart)、[history_backup.dart](../../../lib/db/history_backup.dart)（及 [history_backup_codec.dart](../../../lib/db/history_backup_codec.dart)、[history_backup_json.dart](../../../lib/db/history_backup_json.dart)）。
- 赛制规则：[contest_definition.dart](../../../lib/contest_type/contest_definition.dart)（及拆分部件 [cq_and_arrl_definitions.dart](../../../lib/contest_type/cq_and_arrl_definitions.dart)、[iaru_and_jidx_definitions.dart](../../../lib/contest_type/iaru_and_jidx_definitions.dart) 与 [numeric_contest_type.dart](../../../lib/contest_type/numeric_contest_type.dart)）。
- 呼号规范化：[normalize_callsign.dart](../../../lib/common/normalize_callsign.dart)。

## 2. 设计决定

| 编号 | 决定 | 说明 |
|---|---|---|
| L1 | 冻结显式 PRNG，不用 `dart:math Random` 产生可复现题目 | 算法与整数运算在 G1 固定，Web/桌面/离线 job 必须逐题一致；PRNG 算法与 profile 进 `generatorVersion` |
| L2 | 排位使用独立的大洲配平 profile | 同洲固定 25%，其余 75% 在另外五洲按题库权重重归一化；不改变练习/挑战的均匀 profile；不把 profile 或“是否回池”做成隐藏开关 |
| L3 | 跳过 = 丢弃，不回池 | 排位和新版挑战采用 `ReplayAnswerSource` 语义；练习保持原回池语义。跳过仍产生一条 `served` 记录 |
| L4 | 完整包模型同时服务本地生成与离线生产 | 包含 `variantNonce`、真值、前缀、大洲、最短时延与 `maxScore`；共享编码/哈希实现，不共享一份可变的题目列表 |
| L5 | 真值预归一化 | 包内每题的 `callsign`、`exchange` 必须等于自身归一化结果；生成期断言，不允许把 `001` 原样入包再靠服务端碰巧归一化 |
| L6 | verified 与 raw 分轨 | raw 继续按原练习口径展示；新 verified 结算按业务 §4.3 一次性重算；`normalizedScore` 的分母是票面整包 `maxScore`，不是 `maxScoreForServed` |
| L7 | 真值呼号是去重键 | verified 去重使用 `normalizeCallsign(callsignCorrect)`；客户端 `qso_duplicates.dart` 保留既有公开签名不变，新增独立的真值呼号去重入口（满足 Stable API 守卫）。不得把基于键入呼号的 `uniqueQsos` 直接复用为 verified 去重 |
| L8 | 排位记录不靠截断日志反推 | `served` 必须显式记录（含跳过的题）；答案时间使用毫秒并相对服务器 `startedAt` 的同一单调锚点，不从 `utcInSeconds` 反推 |
| L9 | 旧数据只增不补 | 旧 review 没有 verified 字段就是“未排位”，不补算、不上传；旧 challenge 不携带新版本字段就明确提示无法同题对比 |
| L10 | 纯 Dart 共享核心子包 | 将跨端共享且无 Flutter/原生构建钩子依赖的排位核心（显式 PRNG、排位配平 profile、完整包模型与编解码、`packHash`、严格呼号/交换归一化、verified 一次性结算）放入独立纯 Dart 路径子包（推荐 `packages/leaderboard_core/`，通过纯数据输入接收题库、前缀与时延表），由根 `pubspec.yaml` 与阶段 3 的 `tool/leaderboard_packs/pubspec.yaml` 共同通过 `path` 依赖；避免 `tool/leaderboard_packs/` 触发主工程 `flutter_soloud`/`cnativeapi`/`sqlite3` 原生构建钩子，并同步接入根 `analysis_options.yaml` `exclude`、`.github/actions/run-static-analysis/action.yml`（`dart format` + 独立包 `dart analyze --fatal-infos --fatal-warnings` + `dart test`）与 `.github/workflows/security.yml`（`osv-scanner`） |
| L11 | 严格门禁与参数对象/稳定 API 约束 | 对高扇入文件（`session_review.dart`、`contest_definition.dart`、`app_database.dart` 等）只做向后兼容增量扩展；遵守 `max_params: 4`（`TrainingRunReview`、handler 端口等采用参数对象分组），新增 verified/排位字段须打包为单一可选值对象（如可空 `RankedRunSummary?` 作为 `TrainingRunReview` 的第 4 个可选具名参数，并按需提供平坦只读 getter）；新增 `lib/` 文件遵守 ≤ 300 行、单函数 ≤ 50 行、圈/认知复杂度 ≤ 10、扇出 ≤ 10、公开 API ≤ 10、零 `// ignore`、无位置 `bool` 参数、无显式 `dynamic`、无 dead files，以及新增文件 100% 行覆盖率与 ≥ 90% 分支覆盖率 |

### 2.1 版本与兼容规则

- 新路径必须携带/记录 `generatorVersion`、`rulesetVersion`、`contentVersion`；有票面时以票面为准，本地练习/挑战只写入本地版本快照。
- 排位结果不跨 `rulesetVersion` 重算。规则变更后旧成绩保留原版本；榜单维度变化由 `boardKey` 隔离，不做“升级后全量重算”。
- 旧 challenge 链接没有 `generatorVersion` 或 profile 字段时：提示版本不兼容并结束本轮对比，绝不静默用新生成器补题。
- 数据库迁移只增可空列/新表/索引，保留旧列与旧读取路径；读取旧 review 时 `verifiedScore == null` 的展示统一为“未排位”。

## 3. 工作包

### 3.1 生成模型、PRNG 与两个 profile

- 为题目生成引入冻结的显式随机源，禁止把 `dart:math Random` 作为可复现性依赖。
- 把随机源、题目数、抽样策略、跳过策略做成生成配置；`profile` 至少区分练习/挑战（均匀）与排位（大洲配平）。不要在同一 seed 下让两种 profile 共用一份已缓存的题目序列。
- 配平 profile 对每个 `(seed, stationContinent, variantNonce)` 独立生成；按阶段 3 §3.3 分段配平，同洲题数严格 25%，其他五洲的权重只在这五洲内重归一化；包长必须覆盖 30 分钟物理上限并留余量。
- 生成期断言：
  - 真值呼号/交换等于自身归一化；真值呼号互不重复；
  - `0 <= minAnswerMs < minServeMs`，跳题按钮在满足最短服务间隔后才可推进。
  - 按最快合法路径验证包长，允许未用尾部。计时到点终止出题，耗尽时等待统一终点。
  - 跳过、先错后对、跳过后的下一题 ordinal 不重新编号（题目身份是包内 ordinal）。
- 为每个 profile 保存固定 seed 的黄金序列，覆盖 6 个大洲的不同序列与不同 `variantNonce`；序列相同则测试失败。

### 3.2 完整包模型与跨端哈希

- 在领域层建立只读包模型，字段至少包括：`stationContinent`、`variantNonce`、题目的 `ordinal`、归一化后的 `callsign`/`exchange`、`prefix`、`continent`、`minServeMs`、`minAnswerMs`、`maxScore`、`packLength`、版本信息。
- 编码和哈希必须与阶段 1 规范逐字段一致，包含完整包而不是“真值流”；`variantNonce` 和 `maxScore` 必须进入哈希，`poolEpoch` 不进入。
- 同一 `contentVersion` 在桌面、Web、离线 job 上必须得到同一个 `packHash`；最短时延只从离线内容清单读，不调用音频解码器重算。
- 包的解码器只做严格解析：拒绝多余字节、字段缺失、长度不符、真值未归一化或时间不变量不成立的对象；错误不能静默变成默认值。
- 本阶段只实现在内存/本地构造并验证小包，不访问 R2、不向客户端发放真实题包；真实包生产在阶段 3。

### 3.3 归一化、真值去重与 verified 结算

- 实现 G1 冻结的呼号/交换归一化，区分“输入结构非法”和“合法但不等于真值”；不要在所有路径共享一个会删字符的宽松清理函数。
- verified 结算以完整答案序列（已去重）作为输入：先按真值呼号首次出现保留 `served` 与 `answers`，再丢弃引用了被丢弃 ordinal 的答案；之后才判定正确/错呼号/错交换。顺序不能反过来。
- 公式：正确基分之和 × 正确前缀数 − 2 × 上报的错呼号基分之和，下限 0；正确乘数只统计完全正确的 QSO；错交换 NIL；未上报的错误答案不计罚分。
- 与现有 `ScoreManager` 分离：旧增量流可以继续服务 raw；新的 verified 结算函数从完整序列生成结果。不能让旧 delta 的中间状态成为新函数输入。
- `verifiedScore`、`verifiedQsoCount`、`normalizedScore`（分母为整包 `maxScore`）与 `maxScoreForServed`（只作上限校验）分开命名，避免调用方混用。
- 以 G1 的手算向量为唯一期望值；至少包含“同键入呼号、不同真值呼号跨题”的正例，和“同一真值呼号先错后对”的反例。

### 3.4 本地排位记录与 review 扩展

- `TrainingRunReview`（位于 `session_review.dart` / `session_review_run.dart` / `session_review_json.dart`，相关摘要值对象位于 `training_run_result.dart`）只新增可空字段：`initialStatus`、当前 `status`、`reviewReason`、`verifiedScore`、`verifiedQsoCount`、`normalizedScore`，以及排位所需的版本与 `packHash`/`packLength`；构造与序列化须遵守 4 参数上限（L11），将这些字段收拢为 `TrainingRunReview` 的第 4 个可选具名参数对象（如 `RankedRunSummary? ranked`），不改变既有 3 个参数的构造签名，旧数据反序列化保持可用。
- 开跑 header/元数据写入与记录构建需分别对齐 `ContestRunStarter` / `RecordedRunHeader`（`recorded_run_header.dart`）、`ContestRunRecords`（`contest_run_records.dart`）与 `ContestRunReviewWriter`（`contest_run_review.dart`）；本阶段允许用测试提供的 `startedAt` 锚点，不引入网络时间。
- 新增排位事件记录载体（新表或新增事件类型均可），**显式**记录：
  - 每题被服务的 `ordinal` 与相对时间；
  - 每题键入答案、回答的 `ordinal` 与相对时间；
  - 同进程单调时钟驱动的输入截止及 `finishedAtMs`，结束事件独立于尾题并进入载荷哈希，详见业务 §3.4。
  - `accepted`/`skipped`/`answered` 的关联和最终提交所需的有序数组。
- 现有 QSO 表/事件日志继续供练习与复盘使用；不要为了排位去改旧字段含义，也不要把事件日志“播出的答案”当键入答案。
- `lib/db/history_backup.dart`（含 `history_backup_codec.dart` / `history_backup_json.dart`）的导入导出保持向后兼容，只增可空或向后兼容的已结算摘要字段；本地未提交的排位草稿/journal 不混入历史备份导出，防止跨设备误导入或覆盖旧复盘。
- 本地可保存一份待提交的排位草稿，但它只服务于阶段 10 的同进程提交，不跨进程恢复（见第 10 阶段）；记录清理规则与 review 的成功/失败结果在上传阶段补齐。

### 3.5 练习/挑战兼容

- 练习局继续回池、允许暂停/更正/重放，raw 展示不因本阶段变化。
- 新版挑战按研究文档 §6.5 与排位一致：跳过不回池，生成器显式带 `generatorVersion` 与 `profile`；挑战链接序列化位于 `share_payload_model.dart` / `share_payload_codec.dart` / `share_payload_encoding.dart`，两端版本不一致时接入 `run_plan.dart` / `run_plan_resolver.dart` 中既有的 `ReplayAbortReason.challengeInvalid`（提示“不兼容”并结束本轮对比，不自动降级）。
- 旧的、已保存的练习/挑战记录保留；旧挑战没有版本字段时不做静默比较。若改动默认练习生成器导致旧 seed 的题目序列变化，必须通过 `generatorVersion` 显式迁移并保持旧数据的只读可读性。

## 4. 测试与验收

### 4.1 必须通过

- 6 个大洲、固定 seed + independent nonce 的序列黄金样本；同 seed 不同 nonce 的变体不同。
- 跨运行时的包哈希一致：至少用 Dart VM、Flutter Web（经编译运行）和阶段 1 的测试编码夹具/本地测试实现对照同一合成包比对，并使用 G1 固定的测试内容时延向量；**不依赖阶段 3 的真实离线生成 job**。真实离线 job 与真实内容时延清单的对拍归 G3。
- 每个算分向量与手算结果一致；错呼号罚分不乘乘数；重复不计分；只报正确答案时 0 罚分；归一化分母不随 served 改变。
- 对每题验证 `0 <= minAnswerMs < minServeMs` 与真值归一化。反例必须被生成器和解码器拒绝。剩余时间不足时允许尾题无答案。
- 跳过只消耗当前题并保留 ordinal；不回池；练习局回归测试证明原回池行为仍存在。
- 旧 review（缺 verified 字段）仍能读取，展示为未排位；数据库迁移与 `history_backup` 导入导出在旧样本上可重复执行且不丢数据。
- 新版挑战链接分别覆盖版本一致/不一致（命中 `ReplayAbortReason.challengeInvalid`）两条路径；旧链接不被误比较。
- 工程门禁验证：`cd tool/ci && dart run bin/static_checks.dart --repo ../.. --base-ref origin/release/v0.5.0` 全绿（无架构违规、无复杂度/文件度量超标、无 Stable API 与 Ratchet 违规、无 `ignore`/卫生问题）；`packages/leaderboard_core` 独立 `dart analyze --fatal-infos --fatal-warnings` 与 `dart test` 通过；主包 `lib/` 新增文件行覆盖率 100%、分支覆盖率 ≥ 90%、全量测试处于 300s 预算内且涉及 `lib/contest_run/**` 的测试通过随机序复跑（`flake-check` 20 轮无抖动）；`test/logging/**` 之外不做内部日志文本断言。

### 4.2 不应发生

- 本阶段任何路径发起 HTTP 请求、写远程队列或展示“已上传”。
- 为让新公式通过而修改已保存的旧 raw 分；或把旧 replay 重新跑成排位成绩。
- 在音频播放时重新计算最短时延，导致 Web 与桌面哈希不同。
- 以 `utcInSeconds` 作为 `atMs` 的唯一来源，或把 `dart:math Random` 留在新 profile 的生成路径。

## 5. 退出条件（G2）

- [ ] 显式 PRNG、排位配平 profile、真值归一化和真值呼号去重已按 G1 规范落地，并有跨平台黄金序列。
- [ ] 完整包模型与 `packHash` 在 Dart VM、Web 和 G1 的测试夹具/本地测试实现一致；拒绝非法包。阶段 3 再与真实离线 job 对拍。
- [ ] verified 结算只从完整答案序列一次性得出，手算向量全部通过；raw 分轨没有被改写。
- [ ] review 新字段、排位毫秒事件和“未排位”旧数据路径可用；旧数据迁移可回退/重复执行。
- [ ] 练习/挑战回归通过；新版挑战跳过语义与版本不兼容提示有测试。
- [ ] 无网络调用与生产数据写入。
- [ ] `static_checks.dart --base-ref origin/release/v0.5.0`、`packages/leaderboard_core` 独立静态检查与单测、新增 `lib/` 文件 100% 行覆盖、分支 ≥ 90% 与 `flake-check` 20 轮随机序均通过。

完成后，阶段 3 才能以这里冻结的生成器、包模型与哈希编码生产题包；阶段 10 才能基于这里的 review/事件模型做客户端流程。

## 完成证据入口（G2）

- 核心包：`packages/leaderboard_core`（`dart test` 110 项，`bin/verify_vectors.dart` 8/8 类别通过）。
- 应用集成：`lib/training/`、`lib/contest_run/ranked/`、`lib/contest_run/new/contest_answer_generator.dart`、
  `lib/training/share_payload*.dart`、`lib/training/pending_challenge.dart`、`lib/contest_run/new/run_plan_resolver.dart`。
- 测试：`test/training/ranked_run_summary_test.dart`、`test/training/ranking_generation_payload_test.dart`、
  `test/contest_run/ranked_ticket_test.dart`、`test/contest_run/ranked_precheck_test.dart`、
  `test/contest_run/ranked_journal_test.dart`、`test/contest_run/qso_duplicates_test.dart`、
  `test/share_payload_test.dart`、`test/run_plan_resolver_test.dart`、`test/contest_challenge_flow_test.dart`；
  新增 `lib/` 文件行覆盖率 100%。
