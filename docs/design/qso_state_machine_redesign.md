# QSO 状态机与操作分发架构重构技术方案

> 状态：已按本文档完整实施（2026-12-09），`flutter analyze` 与 `flutter test` 全绿。
> 后续修订（2026-12-10）：签字立即上屏、副作用执行解耦与焦点边界（D6–D8）见 [`qso_signoff_immediate_log_and_focus_design.md`](qso_signoff_immediate_log_and_focus_design.md)（修订本文 §3.4、§3.6、§4 与 §7.2 #3）。
> 分支：`feat/qso-state-machine-redesign`（基于 `main` `bd02000` / `v0.4.0-alpha02`）
> 证据来源：`debug/ssb-runner-diagnostics-20261209-210150/`（`diagnostic-summary.txt` + `logs/latest.log`）
> 范围：Run / Pile-up 与 Search & Pounce（S&P）两套状态机、操作事件调度、音频副作用派发、输入框焦点联动与端到端测试；**不改动数据库结构、计分规则、复盘事件日志格式与键位持久化结构**。
> 关联文档：
> - [`callsign_edit_after_enter_audio.md`](callsign_edit_after_enter_audio.md)（回车后修改呼号的早期研究）
> - [`semicolon_state_matrix.md`](semicolon_state_matrix.md)（`;` 状态矩阵与回车遗留黑洞修复）
> - [`f5_his_call_state_matrix.md`](f5_his_call_state_matrix.md)（F5 各状态行为矩阵）
> - [`he_ask_for_exchange_stuck_analysis.md`](he_ask_for_exchange_stuck_analysis.md)（`HeAskForExchange` 卡死分析与决策）
> - [`f1_f8_skip_round_and_pileup_replace_design.md`](f1_f8_skip_round_and_pileup_replace_design.md)（F1/F8 换题与 token 取消机制）
> - [`f5_his_call_response_delay_design.md`](f5_his_call_response_delay_design.md)（事件驱动 `waitUntilIdle()` 与 F5 快照/取消令牌）

---

## 0. 结论摘要

| # | 主题 | 结论 |
|---|---|---|
| 1 | `SB100SSA` 现场问题定性 | **确定性逻辑缺陷**：在 `WaitingSubmitMyExchange` 下，操作员把序号 `806` 误输入到呼号框（`SB100SSA` → `SB100806SSA`）且序号框为空，按 `Enter` 时 `_handleSubmit` 只判断了 `_exchange.isEmpty` 就直接派发 `Retry()`，导致我方零发射、对方照旧重播 `ROGER YOU ARE 59 806`。按直觉与真实通联逻辑，呼号已变更（`!= lastSentCall`）且未抄序号时，按 `Enter` 应以新呼号重发 `<newCall> 59 <myExch>`，由对方按新呼号纠错回复。 |
| 2 | 误输入 `806` 到呼号框的直接诱因 | **焦点跳转不一致（`isOperateInput` 历史债）**：按 `Enter` 发报带 `isOperateInput: true` 会自动跳焦点到序号框；按 `;` 或 `F2` 发报带 `isOperateInput: false` 焦点留在呼号框。同一局混用 `Enter` 和 `;` 必然导致肌肉记忆踩坑。 |
| 3 | 全状态机排查结论 | 除本次 `SB100SSA` 外，在全部 9 个状态 × 12 个操作事件中排查出 **10 项同类或同源缺陷（P1–P10）**，其中多项在**同一份日志中已真实复现**（`JE1YEM` 改呼号按 `;` 走 `Retry` 导致基线脱节；全部 5 次 `;` 均发生「先播无 `59` 音频、2ms 后被 `ReportMyExchange` 重置强杀」并触发 SoLoud `SEVERE stop()`；`HeAskForExchange` 下 `Enter` 误查空的 `_exchange` 导致永远卡死；`ReportMyExchange` 期间按 `Esc` 反而提前 500ms 推进状态等）。 |
| 4 | 根本架构病因 | 并非漏写一两个 `if`，而是 5 个结构性缺陷反复滋生补丁：**① 决策逻辑分裂在操作层与状态机两层；② 音频双源派发（操作层与状态层各播各的）；③ 缺乏「已发呼号基线 `lastSentCall` vs 当前草稿」的一等公民语义；④ `isOperateInput` 耦合焦点；⑤ 反转的事件命名 + 异步未串行化 + 单元测试断开 `handleToState` 闭环。** |
| 5 | 一劳永逸解法 | 利用仓库现有 `StateMachine<S, E, Side>` 的 **`Side` 泛型槽位**，升级为单向纯数据流：**`OperationCoordinator`（串行 + 快照）→ 纯状态机 `(State × Command) → (NextState, List<QsoEffect>)` → `EffectRunner`（唯一音频/焦点/定时器/落库出口 + 统一 `txGeneration` 取消令牌）**。 |
| 6 | 已固化产品决策（D1–D5） | **D1**：`SendingMyReport` 期间改呼号按 `Enter`/`;` 立即打断旧发报并以新呼号重发；**D2**：`WaitingHisExchange` 呼号未改且序号空按 `Enter` 保持静默重听；**D3**：`F4` 在 S&P `SpListeningCq` 触发 `SpPounce`、`F3` 在 `WaitingHisExchange` 两框齐等价签字、`F6` 移除死事件 `WorkedBefore` 且三者均不打断发射/签字音；**D4**：`HeRepeatingCall` 按 `F2` 按当前呼号框进 `SendingMyReport`；**D5**：Phase 1 同步完成状态与事件重命名。 |
| 7 | 不改范围 | 不改数据库 schema（`qso_table` / `event_log_table`）、计分公式、复盘录制格式、DSP 混音算法、键位持久化配置。 |

---

## 1. 现象与日志实证

证据来自 `debug/ssb-runner-diagnostics-20261209-210150/logs/latest.log`（版本 `0.4.0+400001`，`CQ-WPX`，`pileup` 模式，会话 `runId="bdecfd78-0f81-4766-afb0-6029201d59bf"`）。

### 1.1 主现场：`SB100SSA` 完整时间线（L21449–L21536）

| UTC 时间 | 行号 | 日志事件 | 解读与异常标注 |
|---|---|---|---|
| `12:56:07.443` | L21449 | `QsoEnd → WaitingSubmitCall (NextCall)`，pileup `[R7NQ, DF40ABF, SB100SSA, M1FDS]` | 第 2 题开始，`SB100SSA` 对应序号 `806` |
| `12:56:30.099` | L21478–21484 | 呼号框 `length=3`（`SSA`）→ 按 `F5` → `WaitingSubmitCall → HeRepeatCorrectCallAnswer (SubmitCall)`，`call="SB100SSA"` | 成功拉出 `SB100SSA` 单独重呼 |
| `12:56:33–34` | L21486–21492 | 呼号框补全至 `length=8`（`SB100SSA`） | 抄全呼号 |
| `12:56:37.206` | L21495–21498 | 按 **`;`**（`hisCallAndMyExchange`）→ 队列入队 `isMyAudio=true bytes=238102`（Handle `53250`） | `_handleHisCallAndMyExchange()` 提前播放了**不含 `EXCH.mp3`（`59`）** 的呼号+序号 |
| `12:56:37.211` | L21499–21503 | `HeRepeatCorrectCallAnswer → ReportMyExchange (SubmitCallAndHisExchange)`，**`isOperateInput=false`** → 队列入队 `isMyAudio=true bytes=285604`（Handle `57346`）→ **`SEVERE: stop() takes too much time for handle 53250`** | 2ms 后 `ReportMyExchange` 以 `isResetAudioStream: true` 播含 `EXCH.mp3` 的完整报告（差值 `285604 - 238102 = 47502B`，正好是 `EXCH.mp3` 大小），强杀 Handle `53250` |
| `12:56:43.661` | L21507–21509 | `ReportMyExchange → WaitingSubmitMyExchange (ReceiveExchange)`，`submitCall="SB100SSA"`，**`isOperateInput=false`** → 对方播 `176998B`（`PlayExchange("806")`，即 `ROGER YOU ARE 59 806`） | **无任何 `focus changed` 日志**：因 `isOperateInput=false`，光标停留在呼号框，未自动跳到序号框 |
| `12:56:46–47` | L21510–21514 | `text edited field="callSign" length=9 → 10 → 11` | 操作员听到 `806` 后直接键入，落入呼号框成为 `SB100806SSA`；此时 `exchange` 仍为空 |
| `12:56:47.987` | L21515–21519 | 按 **`Enter`**（`submit`）→ **`WaitingSubmitMyExchange → WaitingSubmitMyExchange (Retry)`**，`submitCall="SB100SSA"` → 立刻入队 `isMyAudio=false bytes=176998` | **主缺陷**：我方未播放任何音频；状态机未感知呼号已改成 `SB100806SSA`；对方原样重播 `ROGER YOU ARE 59 806` |
| `12:56:49–53` | L21520–21536 | 操作员察觉异常，退格删 3 位（`11→8`），按 `Space` 手动切到 `exchange`，键入 `806`，按 `Enter` 完成落库 | 人工恢复 |

### 1.2 同一份日志中的次生铁证

1. **`JE1YEM`（L22207–L22249）——改呼号后按 `;` 发生同类基线脱节**：
   - L22210：以 `submitCall="JQ1YQM"` 进 `ReportMyExchange` → L22218 进 `WaitingSubmitMyExchange`（对方纠错播 `JE1YEM 59 061`，`210350B`）。
   - L22223–22226：操作员修改呼号框（`length 6→5→6→5→6`）。
   - L22227–22231：操作员按 **`;`**，我方播了修改后的新呼号音频（`174030B`，与前次 `170938B` 不同，证实呼号已变），但状态机仍走 `WaitingSubmitMyExchange → WaitingSubmitMyExchange (Retry)`：**`submitCall` 停留在旧值 `"JQ1YQM"` 未更新**，对方仍按旧 `audioPlayType` 原样重播 `210350B`。
2. **全部 5 次 `;` 均发生双重播音 + 音轨强杀（5/5 必现）**：
   - `SB100SSA`（L21497/21500：`238102B` vs `285604B`，差 `47502B`，Handle `53250` `SEVERE stop()`）
   - `DF40ABF`（L21720/21723：`215544B` vs `263046B`，差 `47502B`，Handle `180226` `SEVERE stop()`）
   - `EA8DNP`（L21919/21922：`186996B` vs `234498B`，差 `47502B`，Handle `274434` `SEVERE stop()`）
   - `KD7RUS`（L21982/21985：`198650B` vs `246152B`，差 `47502B`，Handle `303106` `SEVERE stop()`）
   - `JE1YEM`（L22208/22211：`170938B` vs `218440B`，差 `47502B`，Handle `430082` `SEVERE stop()`）
3. **焦点跳转分裂对照**：
   - 使用 **`Enter`** 发报的 3 题（`M1FDS` L21815、`GM4UQG` L21874、`HB9CQL` L22095）：进入 `WaitingSubmitMyExchange` 后全部自动触发 `focus changed: callSign → exchange`。
   - 使用 **`;`** 发报的 5 题（`SB100SSA`、`DF40ABF`、`EA8DNP`、`KD7RUS`、`JE1YEM`）及使用 **`F2`** 发报的 1 题（`R7NQ` L21658）：全部不自动切焦点，操作员不得不额外按 `Space`，唯有 `SB100SSA` 忘按 `Space` 直接撞坑。

---

## 2. 全状态机缺陷审计与根因归类

对当前全部 **9 个状态**（Run/Pile-up 6 个：`WaitingSubmitCall`、`HeRepeatCorrectCallAnswer`、`HeAskForExchange`、`ReportMyExchange`、`WaitingSubmitMyExchange`、`QsoEnd`；S&P 3 个：`SpListeningCq`、`SpWaitingHisExchange`、`SpQsoEnd`）× **12 个操作事件**进行穷举审计，梳理出以下 **11 项具体缺陷（含本次主问题 P0）**：

### 2.1 缺陷清单

| 编号 | 级别 | 类别 | 代码位置 | 缺陷描述 |
|---|---|---|---|---|
| **P0** | 高 | 呼号基线脱节 | `contest_operation_event_handler.dart:390-401`<br>`single_call_run_state_machine.dart:390-403` | **本次 `SB100SSA` 问题**：`WaitingSubmitMyExchange` 下呼号已改（`_hisCall != submitCall`）且 `_exchange.isEmpty` 时按 `Enter`，被路由成 `Retry()`，我方零发射、对方不纠错、基线不更新。 |
| **P1** | 高 | 呼号基线脱节 | `contest_operation_event_handler.dart:532-538` | **本次 `JE1YEM` 问题**：`WaitingSubmitMyExchange` 下改呼号后按 `;`，我方播了不含 `59` 的新呼号+序号，但状态机只走 `Retry()`，`submitCall` 与对方 `audioPlayType` 均不更新，签字还会重复回读。 |
| **P2** | 中 | 呼号基线脱节 | `contest_operation_event_handler.dart:486-490` | `WaitingSubmitMyExchange` 下改呼号后按 `F5`，我方播完新呼号后同样走 `Retry()`，`submitCall` 不更新、对方不重算纠错/确认音频、签字重复回读。 |
| **P3** | 中 | 空输入兜底 | `contest_operation_event_handler.dart:390-401`<br>`single_call_run_state_machine.dart:411-425` | `WaitingSubmitMyExchange` 下呼号框被清空（如按 `F12` 后只填序号）按 `Enter`，不会拦截，反而落入 `QsoEnd` 并拿旧的 `stateVal.submitCall` 静默落库（与 S&P `SpWaitingHisExchange` 拦截空呼号不一致）。 |
| **P4** | 高 | 状态语义写反 | `contest_operation_event_handler.dart:372-382` | **`HeAskForExchange` 按 `Enter` 逻辑完全反转**：该状态是「对方问**我方**要序号（`NR?`）」，此时对方尚未报序号、`_exchange` 框必为空；代码却写着 `if (_exchange.isEmpty) Retry()`，导致按 `Enter` 永远原地重试；即使硬填 `_exchange` 触发 `SubmitHisExchange` 也不会播放我方序号音频。 |
| **P5** | 中 | 呼号基线脱节 | `single_call_run_state_machine.dart:338-353` | `HeRepeatCorrectCallAnswer` 下补全呼号后按 `F2`，状态机沿用旧的局部 `state.submitCall`（如 `"SSA"`）进入 `WaitingSubmitMyExchange` 并直接播 `PlayExchange`（不纠错），导致基线与签字回读错乱。 |
| **P6** | 高 | 焦点策略分裂 | `contest_running_manager.dart:172-181`<br>`contest_operation_event_handler.dart:528` | 自动切焦点到序号框依赖历史标记 `isOperateInput`：`Enter` 为 `true` 会跳，`;` 与 `F2` 为 `false` 不跳，造成混用快捷键时高频误输入到呼号框。 |
| **P7** | 高 | 双源播音 | `contest_operation_event_handler.dart:523-530`<br>`contest_state_change_handler.dart:357-367` | `;` 在 `WaitingSubmitCall` / `HeRepeatCorrectCallAnswer` 先调用 `_playHisCallAndMyExchange`（无 `EXCH.mp3`），2ms 后 `ReportMyExchange` 又以 `isResetAudioStream: true` 播放 `PlayCallExchange`（含 `EXCH.mp3`）强杀前者，日志 5/5 触发 SoLoud `SEVERE stop()`。因单测 `_rig` 未把 `handleToState` 接入 `transitionListener` 而逃逸。 |
| **P8** | 高 | 取消信号误唤醒 | `contest_state_change_handler.dart:932-950`<br>`contest_operation_event_handler.dart:449-453` | `ReportMyExchange` 靠 `await _waitAudioNotPlaying()` 自动发 `ReceiveExchange()`。发报途中按 `Esc` 调用 `resetStream()` 会立刻让 `isPlaying()` 变 `false`，反而导致 **500ms 后照常推进到 `WaitingSubmitMyExchange`**（试图取消发报却被快进推进）。同理，期间按 `F5`/`F2`/`F7` 也会截断我方报告后继续推进。 |
| **P9** | 中 | 非法态截断音频 & 悬空按键 | `contest_operation_event_handler.dart:121-202, 254-289`<br>`single_call_run_state_machine.dart:19-33` | `handleOperationEvent` 默认「先播音（`isResetCurrentStream: true`），后走业务」：`F2`/`F7` 在 `ReportMyExchange`/`QsoEnd`/`SpQsoEnd` 会先强杀当前音频再撞 `dropped: no handler`；`F2` 音频缺 `EXCH.mp3`；`F3(TU)`、`F4(<my>)`、`F6(B4)` 只播音不发任何事件（S&P `SpListeningCq` 按 `F4` 不触发 `SpPounce`；状态机定义了 `WorkedBefore` 但 `F6` 从未派发）。 |
| **P10** | 中 | 异步竞态 & 快照缺失 | `contest_operation_event_handler.dart:264-280`<br>`contest_state_change_handler.dart:183-193`<br>`single_call_run_state.dart:273-285` | `_handleSubmit()` 与 `_handleExchEvent()` 未被 `await`，内部 `await _myExchange()` 查库后未校验 `_disposed` 与状态身份，连按存在重入竞态；`SpQsoEnd` 未快照 `submitCall`/`submitExchange`，音频异步加载后再读活输入，窗口内修改会导致数据偏差或漏落库。 |

### 2.2 为什么同类问题会反复出现（5 大架构根因）

1. **决策逻辑分裂在两层**：`ContestOperationEventHandler` 与 `SingleCallRunStateMachine` 各自握着一半状态判断，每修一个快捷键就多一张局部补丁矩阵，无法靠编译器保证穷尽性。
2. **音频有两个独立驱动源**：操作层和状态层都可以直接调 `_audioPlayer.addAudioData(..., isResetCurrentStream: true)`，彼此看不到对方，必然出现「先播后杀」「非法态切音」「`resetStream()` 误唤醒异步推进」。
3. **缺少「已发射呼号基线（`lastSentCall`）vs 当前输入（`draftCall`）」的一等公民语义**：状态机只在 `QsoEnd` 做一次差值比对，导致中途任何改呼号动作（`Enter`/`;`/`F5`/`F2`）都与状态机脱节。
4. **焦点耦合在按键来源而非阶段语义**：`isOperateInput` 把“按了哪个键”和“是否该聚焦序号框”混为一谈。
5. **反转命名 + 测试缺闭环**：
   - `SubmitCallAndHisExchange` 实际传的是 `myExchange`；`SubmitHisExchange` 实际代表发我方交换；`SubmitMyExchange` 实际交的是对方交换；`WaitingSubmitMyExchange` 实际是等待我方抄收对方交换——直接诱发 P4 写反。
   - `contest_state_change_handler_test.dart` 的 `_rig` 长期未将 `handleToState` 串入 `transitionListener`，让操作层 + 状态层交互产生的 P7、P8 完全逃逸单元测试。

---

## 3. 一劳永逸的架构设计

### 3.1 目标架构：单向纯数据流（Command → Pure StateMachine → EffectRunner）

仓库中 `lib/state_machine/state_machine.dart` 的 `StateMachine<S, E, Side>` **已经内置了副作用类型参数 `Side`**（目前一直传入 `Null`）。无需引入任何外部状态管理库，直接将其升级为「纯状态转移产出声明式副作用清单」架构：

```mermaid
flowchart LR
    Input["键盘 / 按钮 / 定时器 / 音频结束回调"] --> Coord["OperationCoordinator<br/>(串行命令队列 + 采集 InputSnapshot & myExchange)"]
    Coord --> SM["Pure QSO StateMachine<br/>(State × Command) → (NextState, List&lt;QsoEffect&gt;)"]
    SM --> Runner["EffectRunner (唯一副作用出口)<br/>Audio / Focus / Timer / DB / AnswerSource / Toast<br/>统一 txGeneration 取消令牌"]
    Runner -. "仅当 txGeneration 匹配时<br/>派发内部完成事件" .-> Coord
```

**对比现状的关键改变**：
- **旧架构**：按键 → 操作层先播音 → 操作层猜状态翻译成零散事件 → 状态机只返回新状态 → 状态层再按 `toState` 播第二遍音并猜着改焦点。
- **新架构**：按键 → 封装成带 `InputSnapshot` 的命令 → 纯状态机一步算出 `(nextState, effects)` → `EffectRunner` 按 `effects` 顺序执行。**除 `Esc` 与 `dispose` 外，任何地方都不允许绕过状态机直接调用 `AudioPlayer`、`ContestInputHandler` 或 `Timer`。**

### 3.2 核心领域模型

#### 1) 输入快照 `InputSnapshot`
```dart
class InputSnapshot {
  const InputSnapshot({required this.call, required this.exchange});
  final String call;
  final String exchange;

  bool get hasCall => call.isNotEmpty;
  bool get hasExchange => exchange.isNotEmpty;
}
```
由 `OperationCoordinator` 在受理按键的瞬间同步捕获，保证音频、状态转移、落库三者使用完全一致的快照，消除异步窗口漂移。

#### 2) 语义自解释的状态模型（含 `lastSentCall`、`returnState` 与 S&P 快照）

Run / Pile-up 状态（6 个，保持阶段数不变，消除命名反转与字段缺失）：

| 新状态名 | 原状态名 | 关键新增 / 修正字段 |
|---|---|---|
| `WaitingCallCopy` | `WaitingSubmitCall` | 保持 `currentCallAnswer` / `currentExchangeAnswer` / `pileupCallsigns` / `pileupExchanges` / `pileupAccents` / `narrowedCallsigns` / `audioPlayType` |
| `HeRepeatingCall` | `HeRepeatCorrectCallAnswer` | 保持 pileup 携带字段与 `lastSentCall`（原 `submitCall`） |
| `HeAskingMyExchange` | `HeAskForExchange` | 明确 `lastSentCall`（已对上呼号）、`isPlayMyCall` |
| `SendingMyReport` | `ReportMyExchange` | 新增 **`returnState`**（保存进入前的稳定状态，供 `Esc` 真正中断回退）；新增 **`includeCall`**（区分「呼号 + 59 + 我方序号」与 `HeAskingMyExchange` 下的「仅 59 + 我方序号」）；移除 `isOperateInput` |
| `WaitingHisExchange` | `WaitingSubmitMyExchange` | 明确 **`lastSentCall`**（最近一次实际发射的呼号基线）；移除 `isOperateInput` |
| `SigningOff` | `QsoEnd` | 保持 `submitCall`、`submitExchange`、`correctedCall`、`accentDir` |

S&P 状态（3 个）：

| 新状态名 | 原状态名 | 关键新增 / 修正字段 |
|---|---|---|
| `SpListeningCq` | `SpListeningCq` | 不变 |
| `SpWaitingHisExchange` | `SpWaitingHisExchange` | 保持不变（后续如需在 S&P 支持改呼号回读可平滑加 `pouncedCall`） |
| `SpSigningOff` | `SpQsoEnd` | **补齐 `submitCall` 与 `submitExchange` 快照**（修复 P10，不再于音频加载后读活输入） |

> 已确认（D5）：在 Phase 1 同步完成上述状态类名与事件名重命名，一次性消除 `SubmitHisExchange` / `WaitingSubmitMyExchange` 等历史反转命名的认知陷阱，不做二次迁移。

#### 3) 统一命令模型 `QsoCommand`（替代零散 `SingleCallRunEvent`）

分两类，均受 `sealed class` 穷尽检查保护：

- **操作员命令（来自键盘 / 控制台按钮）**：
  - `CmdEnter({required InputSnapshot input, required String myExchange})`
  - `CmdSendCallAndMyExchange({required InputSnapshot input, required String myExchange})`（`;`）
  - `CmdSendHisCall({required InputSnapshot input})`（`F5`）
  - `CmdSendMyExchange({required InputSnapshot input, required String myExchange})`（`F2`）
  - `CmdAgain()`（`F7`）
  - `CmdCq()`（`F1`）
  - `CmdNoCopy()`（`F8`）
  - `CmdCancel()`（`Esc`）
  - `CmdWipe()`（`F12`）
  - `CmdSendTu({required InputSnapshot input})`（`F3`）
  - `CmdSendMyCall()`（`F4`）
  - `CmdWorkedBefore()`（`F6`）
- **内部自动完成事件（仅由 `EffectRunner` 在 `txGeneration` 校验通过后回传）**：
  - `EvtTxCompleted({required TxKind kind, String? sentCall})`（我方发报 / F5 发呼 / 签字播完）
  - `EvtIdleTimeout()`（10s 静默超时触发）
  - `EvtRoundReplaced({required ContestAnswer nextAnswer, required Map<String, String> pileupAccents, required RoundReplaceReason reason})`（换题完成：`nextCall` / `abandonCq` / `noCopy`）

#### 4) 声明式副作用 `QsoEffect`（填满 `StateMachine<S, E, List<QsoEffect>>` 的 `Side` 槽位）

```dart
sealed class QsoEffect {}

/// 播放我方发射音频（总是 resetCurrentStream=true, isMyAudio=true）。
/// 若指定 [onComplete]，播完且 txGeneration 未失效时回传该内部事件。
class PlayMyAudio extends QsoEffect {
  final MyAudioSpec spec;
  final QsoCommand? onComplete;
  final Duration postDelay; // 如 SendingMyReport 播完后 500ms 停顿
}

/// 播放对方来台音频（isMyAudio=false）。
class PlayRemoteAudio extends QsoEffect {
  final AudioPlayType playType;
  final String targetCall;
  final String? accentDir;
  final Map<String, String> pileupAccents;
  final bool resetStream;
}

/// 立即停止所有音频并递增 txGeneration，取消一切挂起发射回调。
class StopAudio extends QsoEffect {}

/// 焦点控制：彻底取代 isOperateInput。
class MoveFocus extends QsoEffect {
  final QsoFocusTarget target; // callSign | exchange
}

/// 清空输入框（仅 F12 Wipe 与 SigningOff 提交后触发）。
class ClearInput extends QsoEffect {}

/// 管理 10s 静默超时定时器。
class UpdateRetryTimer extends QsoEffect {
  final RetryTimerPolicy policy; // arm | cancel
}

/// 签字落库、预合成下一题并等待音频结束后派发 EvtRoundReplaced(nextCall)。
class CommitQsoAndAdvance extends QsoEffect {
  final String correctCall;
  final String correctExchange;
  final String submitCall;
  final String submitExchange;
  final String? accentDir;
}

/// 放弃/跳过本轮（F1/F8），等待我方 CQ/NO_COPY 播完（且 txGeneration 未变）后抽新题并派发 EvtRoundReplaced。
class AbandonAndFetchNext extends QsoEffect {
  final AbandonReason reason;
  final String? requeueCallsign;
  final bool replacePileup;
}

/// 通知 UI 该快捷键在当前阶段无动作（用于轻提示，替代原 bool 返回值约定）。
class NotifyIgnoredShortcut extends QsoEffect {
  final OperationEvent operation;
}
```

### 3.3 核心机制：「脏呼号（Dirty Callsign）」统一判定

在任意已发射过呼号的状态（`HeAskingMyExchange`、`WaitingHisExchange`）中，统一使用纯谓词：

```dart
bool isCallDirty(InputSnapshot input, String lastSentCall) =>
    input.hasCall && input.call != lastSentCall;
```

其业务含义在所有快捷键上完全自洽：
1. **`WaitingHisExchange` 下 `isCallDirty && !input.hasExchange`（`SB100SSA` → `SB100806SSA` 或 `BI4M` → `BI4MPY`）**：
   - 按 **`Enter`** 或 **`;`**：进入 `SendingMyReport(submitCall: input.call, includeCall: true, returnState: currentState)`。
   - `EffectRunner` 播我方 **`<input.call> + 59 + <myExchange>`** → 等待播完 + 500ms → 回传 `EvtTxCompleted` → 迁移到 `WaitingHisExchange(lastSentCall: input.call, audioPlayType: computeRemoteReply(input.call, answerCall, answerExchange))` + `MoveFocus(exchange)`。
   - **听感与纠错闭环**：
     - 若是误把 `806` 打进呼号框（`SB100806SSA`）：操作员立刻听到自己声音读出 `"Sierra Bravo One Zero Zero Eight Zero Six Sierra Sierra Alpha 59 002"`，一秒察觉打错框；紧接着对方发现呼号不对，回复 `PlayCallExchange("SB100SSA", "806")`（纠错呼号 + 报序号），而不是盲目说 `ROGER YOU ARE 59 806`。
     - 若是先前只发了半截呼号 `BI4M`，后来补全为 `BI4MPY`：操作员听到自己发出完整 `BI4MPY 59 002`，对方随即回复 `ROGER YOU ARE 59 <hisExch>`（不再重读呼号），且 `lastSentCall` 已更新为 `BI4MPY`，最终签字时不会重复回读 `BI4MPY`。
2. **`WaitingHisExchange` 下 `isCallDirty && input.hasExchange`**：
   - 按 **`Enter`**：直接进入 `SigningOff(submitCall: input.call, correctedCall: input.call)`，先回读更正呼号再播 `TU QRZ`（保留既有签字纠错习惯）。
3. **`WaitingHisExchange` 下按 `F5`（`hasCall`）**：
   - 先通过 `PlayMyAudio(hisCall: input.call)` 播完我方呼号，再通过 `EvtTxCompleted(sentCall: input.call)` 更新 `WaitingHisExchange.lastSentCall = input.call`，并**按新 `lastSentCall` 重算 `audioPlayType`**（对则 `PlayExchange`，错则 `PlayCallExchange`）由对方回复。彻底解决 P2。

### 3.4 统一事务令牌 `txGeneration` 与可撤回发射

用一个单调递增整数 `_txGeneration` 统一管理所有「等待我方音频播完后再触发后续动作」的异步过程（彻底替代现在分散的 `_hisCallToken`、`_abandonToken`、`_pendingAbandonCount` 三套状态）：

```dart
int _txGeneration = 0;

int _beginTx() => ++_txGeneration;
void _cancelActiveTx() => ++_txGeneration;
```

- 每次执行 `PlayMyAudio(onComplete: ...)` 或 `AbandonAndFetchNext` 前调用 `final gen = _beginTx();`。
- 音频播完（及可选的 500ms 停顿）后，**必须校验** `!_disposed && gen == _txGeneration` 才向 `OperationCoordinator` 投递 `onComplete` / `EvtRoundReplaced`。
- **任何中断型命令（`Esc`、`F1`、`F8`、脏呼号覆盖重发、`dispose`）** 都会先触发 `_cancelActiveTx()` 再调 `_audioPlayer.resetStream()`：
  - `SendingMyReport` 期间按 **`Esc`**：先 `_cancelActiveTx()` → 停音 → 状态机切回 `state.returnState`（并恢复对应超时策略）→ **绝不会在 500ms 后误发 `ReceiveExchange`！**（彻底修复 P8）
  - `SendingMyReport` 期间改了呼号并直接按 **`Enter` / `;`**（D1）：先 `_cancelActiveTx()` → 立刻取消旧发报并以新呼号重新进入 `SendingMyReport(submitCall: input.call, includeCall: true, returnState: state.returnState)`（保留最初的 `returnState`，确保后续若再按 `Esc` 仍回到发报前的稳定态）。
  - 播 `CQ` / `NO COPY` 途中按 `Esc` 或改按其他键：旧换题协程因 `gen != _txGeneration` 自动静默退出，保持既有取消保障。
  - `F12`（`Wipe`）不递增 `_txGeneration`（保留「Wipe 仅清空文本框，不中断正在播的音频或状态」的既有语义）。

### 3.5 命令串行化与异步竞态消除（修复 P10）

`OperationCoordinator` 维护轻量级异步串行链（或微任务队列）：
1. 每次外部按键进入 `dispatch(OperationEvent)` 时，按到达顺序排队执行（`await _tail`）。
2. 在进入状态机前，先 `await _myExchange()`（仅对需要我方交换的命令：`Enter`/`;`/`F2`），并在 `await` 后立刻检查 `_disposed || _isPaused`；随后在同一同步帧内捕获 `InputSnapshot` 并执行 `stateMachine.transition(cmd)`。
3. 如此，连续极速连按两次 `Enter` 或 `F2` 时，第二次必然在第一次状态迁移**之后**执行并看到更新后的状态，彻底消灭并发读旧状态、重复入库或对已销毁状态机派发事件的风险。

### 3.6 焦点策略解耦（彻底删除 `isOperateInput`，修复 P6）

- 删除 `ReportMyExchange.isOperateInput`、`WaitingSubmitMyExchange.isOperateInput`、`SubmitCallAndHisExchange.isOperateInput` 及 `ContestInputHandler.isRstFilled` 闩锁。
- 焦点迁移成为状态机显式产出的 `MoveFocus` 副作用：
  - 任何**首次进入或重新发报后进入** `WaitingHisExchange`（来自 `SendingMyReport` 的 `EvtTxCompleted`，无论当初是按 `Enter`、`;` 还是 `F2` 触发的），都产出 `MoveFocus(exchange)`。
  - 进入 `SpWaitingHisExchange`（非 `Retry`）产出 `MoveFocus(exchange)`。
  - 进入 `SigningOff` / `SpSigningOff` 清空输入时产出 `ClearInput()`（内部聚焦 `callSign`）。
  - `WaitingHisExchange` 自身的 `Retry` 自环**不**发 `MoveFocus`，避免用户正在呼号框改字母时突然被抢走焦点。
  - `SendingMyReport` 播报期间**不**发 `MoveFocus`，光标留在呼号框，方便操作员随时发现拼写错误并修改。

### 3.7 音频口径统一

统一我方音频拼接规则，消除目前三套互相打架的音频构建函数：

| 我方发射类型 | 统一内容 | 对应快捷键 |
|---|---|---|
| `MyCallAndExchange(call, myExchange)` | `call + EXCH.mp3 ("59") + myExchange` | `Enter`（呼号阶段 / 脏呼号重发）、`;` |
| `MyExchangeOnly(myExchange)` | `EXCH.mp3 ("59") + myExchange` | `F2`、`Enter`（`HeAskingMyExchange` 呼号未改） |
| `MyHisCall(call)` | `call` | `F5` |
| `MyCq()` / `MyAgn()` / `MyNoCopy()` / `MyCall()` / `MyBefore()` / `MyTu(correctedCall?)` | 对应既有语音片段 | `F1` / `F7` / `F8` / `F4` / `F6` / `Enter(签字)` / `F3` |

同时清理 `single_call_run_state_machine.dart:573-597` 中 `_calcuateSingleCallAudioPlayType` 的冗余死分支（`shouldRepeatCallsign` 与兜底返回相同 `PlayCallExchange`），直接精简为：`submitCall == answerCall ? PlayExchange : PlayCallExchange`。

---

## 4. 目标行为全量矩阵

### 4.1 Run / Pile-up 状态 × 全部操作事件矩阵

> 记号：`hasCall = input.call.isNotEmpty`；`hasExch = input.exchange.isNotEmpty`；`dirty = hasCall && input.call != state.lastSentCall`。

| 当前状态 | `Enter` | `;`（`<his>+<exch>`） | `F5`（`<his>`） | `F2`（`<exch>`） | `F7`（`AGN`） | `F1`（`CQ`） / `F8`（`NIL`） | `Esc` |
|---|---|---|---|---|---|---|---|
| **`WaitingCallCopy`** | `!hasCall` → 原地 `Retry`<br>`hasCall` → 匹配：歧义则收敛重放子集；其余进 `SendingMyReport(target, call)` | **与 `Enter` 完全同逻辑**（统一不再双播、统一自动跳焦） | `!hasCall` → 忽略<br>`hasCall` → 播 `<his>` → 匹配：全中进 `HeAskingMyExchange`；部分中进 `HeRepeatingCall`；歧义收敛；不中重放全堆叠 | 忽略 + 轻提示（尚未锁定呼号，不截断音频） | 播 `AGN` → 原地 `Retry`（解除收敛恢复全堆叠） | 播 `CQ`/`NO_COPY` → 播完后整批换新题（不清空输入） | 停止音频、取消挂起发射/换题，状态不变 |
| **`HeRepeatingCall`** | 同 `WaitingCallCopy`（支持切台/歧义收敛，进入 `SendingMyReport`） | 同 `Enter` | `!hasCall` → 忽略<br>`hasCall` → 播 `<his>` → 匹配（全中进 `HeAskingMyExchange`，部分留本态，歧义/不中回 `WaitingCallCopy`） | **（D4）**`hasCall` → 按当前呼号框进入 `SendingMyReport(call: input.call, includeCall: true, returnState: this)`（与 `;` 一致，避免漏报完整呼号或沿用局部呼号）；`!hasCall` → 原地重播对方呼号 | 播 `AGN` → 原地重播对方呼号 | 播 `CQ`/`NO_COPY` → 仅换主叫、旧台留干扰位（Pile-up）或换新台（Run） | 停止音频、取消挂起发射/换题，状态不变 |
| **`HeAskingMyExchange`** | **`dirty`** → `SendingMyReport(call: input.call, includeCall: true)`<br>**`!dirty`** → `SendingMyReport(call: lastSentCall, includeCall: false)`（播 `59 <myExch>` → 进 `WaitingHisExchange` + 跳焦） | `hasCall` → `SendingMyReport(call: input.call, includeCall: true)`<br>`!hasCall` → `SendingMyReport(call: lastSentCall, includeCall: false)` | `dirty` → 播 `<his>` 后重新按 `SubmitCall` 匹配<br>`!dirty && hasCall` → 播 `<his>` → 原地重播 `<myCall> NR?` | 播 `59 <myExch>` → 进 `WaitingHisExchange` + 跳焦 | 播 `AGN` → 原地重播 `<myCall> NR?` | 同 `HeRepeatingCall` | 停止音频、取消挂起发射/换题，状态不变 |
| **`SendingMyReport`** | **（D1）`dirty`** → 取消当前发射（递增 `txGeneration`）并立刻以新呼号重新进入 `SendingMyReport(call: input.call, includeCall: true, returnState: state.returnState)`<br>**`!dirty`** → 忽略（不截断正在播的我方报告） | 同 `Enter`（D1：`dirty` 立即重发，`!dirty` 忽略） | 忽略（不截断正在播的我方报告） | 忽略（不截断） | 忽略（不截断） | 取消旧发射，播 `CQ`/`NO_COPY` → 换题（保留既有逃生能力） | **取消发射并回退 `returnState`**（不触发 `ReceiveExchange`！） |
| **`WaitingHisExchange`** | **`dirty && !hasExch`** → `SendingMyReport(call: input.call, includeCall: true, returnState: this)`<br>**`!dirty && !hasExch`（D2）** → 原地 `Retry`（静默让对方重播序号，不播我方 `AGN`）<br>**`hasCall && hasExch`** → `SigningOff(correctedCall: dirty ? input.call : null)`<br>**`!hasCall && hasExch`** → 阻止落库 + 提示/重听 | **`hasCall`** → `SendingMyReport(call: input.call, includeCall: true, returnState: this)`<br>**`!hasCall`** → 原地重听 | `hasCall` → 播 `<his>` → 播完更新 `lastSentCall = input.call` 并按新基线重算对方回复<br>`!hasCall` → 忽略 | 播 `59 <myExch>` → 播完后对方重播序号（保持当前 `lastSentCall`） | 播 `AGN` → 原地重播对方序号 | 同 `HeRepeatingCall` | 停止音频、取消挂起发射/换题，状态不变 |
| **`SigningOff`** | 忽略（已提交，等待 `TU` 播完自动 `NextCall`） | 忽略 + 轻提示 | 忽略 | 忽略 | 忽略 | 忽略（不中断已落库 QSO 的签字） | 停止 `TU` 音频（可提前结束签字音，但不回滚已落库 QSO） |

补充通用按键（D3 已固化）：
- **`F12`（`Wipe`）**：所有状态下仅产出 `ClearInput()`，零音频、零状态迁移、不取消 `txGeneration`。
- **`F3`（`TU`）**：在 `WaitingHisExchange` 且 `hasCall && hasExch` 时等价 `Enter` 进入 `SigningOff`（含 `correctedCall` 判断与落库）；在 `SendingMyReport` / `SigningOff` 忽略（不打断音频）；其余非发射态仅播 `TU_QRZ.mp3`，不改变状态。
- **`F4`（`<my>`）**：在 Run / Pile-up 的 `SendingMyReport` / `SigningOff` 忽略（不打断音频）；其余非发射态仅播我方呼号，不改变状态。
- **`F6`（`B4`）**：彻底移除状态机死事件 `WorkedBefore`；在 `SendingMyReport` / `SigningOff` 忽略（不打断音频）；其余非发射态仅播 `BEFORE.mp3`，不改变状态。

### 4.2 S&P 状态 × 全部操作事件矩阵

| 当前状态 | `Enter` / `;` | `F5`（`<his>`） | `F4`（`<my>`）（D3） | `F2`（`<exch>`） | `F7`（`AGN`） / `F1`（`CQ`） | `F8`（`NIL`） | `Esc` |
|---|---|---|---|---|---|---|---|
| **`SpListeningCq`** | `hasCall` → `SpWaitingHisExchange` + 跳焦<br>`!hasCall` → 原地 `Retry` | 忽略（不截断 CQ） | `hasCall` → 等价 `Enter` 触发 `SpPounce` 进入 `SpWaitingHisExchange` + 跳焦<br>`!hasCall` → 仅播 `<my>`，不推进状态 | 忽略 | 播 `AGN`/`CQ` → 原地 `Retry`（对方重叫 CQ） | 播 `NO_COPY` → 换下一位 CQ 主叫台 | 停止音频、取消挂起换题，状态不变 |
| **`SpWaitingHisExchange`** | `hasCall && hasExch` → `SpSigningOff(submitCall, submitExchange)`（**快照落库**）<br>否则 → 原地 `Retry` | `hasCall` → 播 `<his>` → 对方重播 `<myCall> <hisExch>` | 播 `<my>` → 对方重播 `<myCall> <hisExch>` | 同 `Enter`（两框齐则发送我方交换并提交，否则重听） | 播 `AGN`/`CQ` → 对方重播 `<myCall> <hisExch>` | 播 `NO_COPY` → 换下一位 CQ 主叫台 | 停止音频、取消挂起发射/换题，状态不变 |
| **`SpSigningOff`** | 忽略 | 忽略 | 忽略 | 忽略 | 忽略 | 忽略（已落库不中断） | 停止签字音，不回滚 QSO |

> S&P 下 `F3`（`TU`）与 `F6`（`B4`）：在 `SpSigningOff` 忽略（不打断音频）；在 `SpListeningCq` / `SpWaitingHisExchange` 仅播对应音频，不改变状态（S&P 两 Enter 模型的提交仍由 `Enter` / `;` / `F2` 承担）。

### 4.3 典型场景目标时序图

#### 场景 A：复现本次 `SB100SSA` 误输入 `806` 到呼号框
```mermaid
sequenceDiagram
    participant Op as 操作员
    participant Coord as OperationCoordinator
    participant SM as Pure StateMachine
    participant ER as EffectRunner

    Note over SM: 当前状态 WaitingHisExchange(answer=SB100SSA/806, lastSentCall=SB100SSA)
    Op->>Op: 误在呼号框输入 806 (call=SB100806SSA, exch="")
    Op->>Coord: 按 Enter
    Coord->>SM: CmdEnter(call="SB100806SSA", exch="", myExch="002")
    Note over SM: isCallDirty=true && !hasExch → 重发我方报告
    SM-->>ER: NextState=SendingMyReport(submitCall="SB100806SSA", returnState=WaitingHisExchange)<br/>Effect=[PlayMyAudio("SB100806SSA 59 002", onComplete=EvtTxCompleted, postDelay=500ms)]
    ER->>Op: 播放我方 "SB100806SSA 59 002" (立刻暴露打错框!)
    ER-->>Coord: 播完+500ms (txGen匹配) → EvtTxCompleted
    Coord->>SM: EvtTxCompleted
    Note over SM: SB100806SSA != SB100SSA → 对方纠错 PlayCallExchange
    SM-->>ER: NextState=WaitingHisExchange(lastSentCall="SB100806SSA")<br/>Effect=[PlayRemoteAudio("SB100SSA 59 806"), MoveFocus(exchange), UpdateRetryTimer(arm)]
    ER->>Op: 对方纠错 "SB100SSA 59 806" + 光标自动切到序号框
```

#### 场景 B：`SendingMyReport` 播报途中发现打错呼号按 `Esc` 中断
```mermaid
sequenceDiagram
    participant Op as 操作员
    participant Coord as OperationCoordinator
    participant SM as Pure StateMachine
    participant ER as EffectRunner

    Note over SM: SendingMyReport(submitCall="SB100806SSA", returnState=WaitingHisExchange)
    ER->>Op: 正在播放 "SB100806SSA 59 002"... (txGen=7)
    Op->>Coord: 按 Esc
    Coord->>SM: CmdCancel()
    SM-->>ER: NextState=returnState(WaitingHisExchange)<br/>Effect=[StopAudio(txGen→8), UpdateRetryTimer(arm)]
    ER->>ER: resetStream() 唤醒旧等待 → 检测到 7 != 8 立即丢弃!
    Note over SM,ER: 500ms 后不会误触发 ReceiveExchange，操作员安心修改呼号再重发
```

---

## 5. 边界条件、兼容性与风险评估

1. **Pile-up 锁定后修改呼号是否允许切台？**
   - 在 `WaitingCallCopy` 与 `HeRepeatingCall` 仍保留完整 `pileupCallsigns` 与切台/歧义收敛逻辑（既有行为不变）。
   - 一旦进入 `SendingMyReport` / `WaitingHisExchange`，已锁定当前单一通联对象 `currentCallAnswer`；此时修改呼号重发（如 `SB100806SSA` 或 `BI4M → BI4MPY`）**仅针对当前锁定对象重算确认/纠错，不切到堆叠里的其他台**——避免中途误输数字意外串台。如需换台，使用 `F1`/`F8`。
2. **音频拼接与噪声底**：
   - 所有我方发报均为单段原子 PCM，不引入「边播边追加」的分段缝隙或底噪释放问题。
3. **10s 静默超时定时器策略**：
   - 保持 `he_ask_for_exchange_stuck_analysis.md` D4 决策：`WaitingCallCopy` / `SpListeningCq` / `SpWaitingHisExchange` 循环 10s 重试；在途状态（`HeRepeatingCall` / `HeAskingMyExchange` / `WaitingHisExchange`）首次进入挂一次 10s，超时触发 `Retry` 后不再循环重挂；输入框编辑重置当前定时器（但换题进行中不重挂）。
4. **暂停 / 恢复 / Stop 生命周期**：
   - 暂停时冻结 `OperationCoordinator` 入口、`EffectRunner` 的 `waitUntilIdle` 与 `RetryTimer`；`dispose()` 时递增 `_txGeneration`、释放所有 `Completer`、取消定时器并停止音频。
5. **可观测性与诊断日志兼容**：
   - 保留 `contest.state` 的 `onTransition: from=... to=... event=...` 与 `call`/`exchange`/`submitCall` 字段；
   - 新增诊断字段：`inputCall`（或长度/是否变更标记 `callDirty`）、`lastSentCall`、`txGen`、`effects` 摘要，方便日后直接从 `latest.log` 一眼看穿按键 → 状态 → 副作用全链路。
6. **零数据迁移风险**：
   - `qso_table`、`event_log_table`、复盘种子、`AppSettings` 键位配置均无 schema 变更；Beginner 阶段提示文案沿用现有映射。

---

## 6. 分阶段实施路线与改动文件清单

### 阶段划分

- **Phase 1（一步到位：纯状态机 + 重命名 + `EffectRunner` + 全量缺陷 P0–P10 根治）**：
  1. 定义 `InputSnapshot`、`QsoCommand`、`QsoEffect` 与 `MyAudioSpec`；按 **D5** 同步完成状态与事件重命名（`WaitingCallCopy` / `HeRepeatingCall` / `HeAskingMyExchange` / `SendingMyReport` / `WaitingHisExchange` / `SigningOff` / `SpSigningOff`），删除死事件 `WorkedBefore` 与 `isOperateInput`；
  2. 将 Run/Pile-up 与 S&P 两个状态机迁移到 `StateMachine<SingleCallRunState, QsoCommand, List<QsoEffect>>`，完整落地 §4.1 / §4.2 穷尽矩阵（含脏呼号重发、**D1** 发报中改呼号立即重发、**D2** 静默重听、**D3** `F3`/`F4`/`F6` 收口、**D4** `HeRepeatingCall` `F2` 统一走 `SendingMyReport`、`SendingMyReport.returnState` 与 `SpSigningOff` 快照）；
  3. 重构 `ContestOperationEventHandler` + `ContestStateChangeHandler` 为「`OperationCoordinator`（串行 + 快照）+ `EffectRunner`（唯一音频/焦点/定时器/落库出口 + 统一 `txGeneration`）」；
  4. 升级测试 harness，补齐 9×12 端到端不变量矩阵测试与 P0–P10 专项回归用例。
- **Phase 2（文档与收尾验收）**：
  1. 同步更新 `docs/features/console-and-controls*.md` 及关联设计文档状态标记；
  2. 执行 `fvm flutter analyze`、`fvm flutter test` 与 macOS 真机日志回归验收。

### 涉及文件清单（供审阅参考，当前均未修改）

| 文件 | 变更职责 |
|---|---|
| `lib/state_machine/state_machine.dart` | 复用既有 `Side` 泛型（无需改接口，仅核对 `TransitionValid.sideEffect` 传递） |
| `lib/contest_run/state_machine/single_call/single_call_run_state.dart` | 补齐 `SendingMyReport.returnState`、`includeCall`、`SpQsoEnd` 快照；移除 `isOperateInput` |
| `lib/contest_run/state_machine/single_call/single_call_run_event.dart` | 演进为统一的 `QsoCommand` + `InputSnapshot` + 内部完成事件 |
| `lib/contest_run/state_machine/single_call/qso_effect.dart`（新增） | 声明式 `QsoEffect` 与 `MyAudioSpec` 联合类型 |
| `lib/contest_run/state_machine/single_call/single_call_run_state_machine.dart` | 穷尽状态 × 命令转移表，产出 `(NextState, List<QsoEffect>)`；移除死分支 |
| `lib/contest_run/state_machine/single_call/search_and_pounce_run_state_machine.dart` | 同步迁移为 `(NextState, List<QsoEffect>)` 穷尽转移表 |
| `lib/contest_run/new/contest_operation_event_handler.dart` | 瘦身为串行命令协调器：移除一切直接播音与重复状态 `if` 分支 |
| `lib/contest_run/new/contest_state_change_handler.dart` | 演进为 `EffectRunner`：按 `List<QsoEffect>` 执行音频、焦点、定时器、落库与换题，统一 `txGeneration` |
| `lib/contest_run/new/contest_running_manager.dart` | 删除 `isOperateInput` / `isRstFilled` 焦点耦合，由 `EffectRunner` 执行 `MoveFocus` |
| `lib/contest_run/new/contest_input_handler.dart` | 移除历史 `isRstFilled` 闩锁，保留清晰的焦点移动与清空控制流 |
| `test/single_call_run_state_machine_test.dart` | 补齐纯状态机全矩阵单测（含脏呼号、`HeAskForExchange`、`Esc` 回退、空呼号拦截） |
| `test/contest_state_change_handler_test.dart` | 升级 `_rig` 真实串接 `transitionListener → EffectRunner`，新增 9×12 端到端不变量矩阵测试 |
| `test/ui/qso_console_test.dart` | 回归验证 `;`、`F2`、`Enter` 三条路径进入序号阶段均自动切焦点 |

---

## 7. 测试与验收标准

### 7.1 端到端闭环 Harness（解决历史测试漏网）
测试 `_rig` 必须真实接线：`OperationCoordinator → StateMachine → transitionListener → EffectRunner → FakeAudioEngine / AudioPlayer`，确保每次操作都完整走过音频队列、焦点通知、定时器与数据库。

### 7.2 5 条核心架构不变量（9 状态 × 12 按键 × 输入变体表驱动断言）
1. **零 `dropped`**：任何 `(State, Operation, InputSnapshot)` 组合均不会产生 `dropped: no handler` 告警。
2. **零双播强杀**：任意单次按键触发的我方音频入队次数 ≤ 1，绝不出现「刚入队就被 2ms 后的 `resetStream` 强杀」。
3. **焦点一致**：通过 `Enter`、`;`、`F2` 任一路径进入 `WaitingHisExchange`（非 `Retry`），均产出 `MoveFocus(exchange)`；`Retry` 自环绝不抢焦点。
4. **基线一致与零重复回读**：在 `WaitingHisExchange` 改呼号后经 `Enter`/`;`/`F5` 重发，`lastSentCall` 同步更新为新呼号；后续输入序号签字时 `correctedCall` 为 `null`（不重复回读）。
5. **取消绝对安全**：`SendingMyReport` 期间按 `Esc`，音频立即停止、状态回退 `returnState`，推进假时钟 1 秒以上绝不触发 `ReceiveExchange`。

### 7.3 回归用例与手工验收
- 必过专项回归：
  - `SB100SSA` 完整复现：`WaitingHisExchange` 呼号改为 `SB100806SSA`、序号空 → 按 `Enter` → 我方播 `SB100806SSA 59 002` → 对方纠错播 `SB100SSA 59 806` → 焦点自动移到序号框；
  - `JE1YEM` 完整复现：`WaitingHisExchange` 改呼号按 `;` → 走 `SendingMyReport` 更新 `lastSentCall` 并由对方重算回复，仅播放 1 段含 `59` 的我方音频；
  - **D1 覆盖重发**：`SendingMyReport` 播报途中改呼号再按 `Enter`/`;` → 立即取消旧发报、重播新呼号完整报告，且保留原始 `returnState`；呼号未改按 `Enter`/`;` 则不打断；
  - `HeAskingMyExchange` 按 `Enter`（呼号未改 / 已改）与 `;`、`F2` 均正常推进，不再卡死；
  - **D4 `HeRepeatingCall` 按 `F2`**：按当前呼号框进入 `SendingMyReport` 播完整报告，不再沿用旧局部 `submitCall`；
  - **D3 悬空键收口**：S&P `SpListeningCq` 填呼号后按 `F4` 触发 `SpPounce`；Run `WaitingHisExchange` 两框齐按 `F3` 触发 `SigningOff`；`SendingMyReport`/`SigningOff`/`SpSigningOff` 按 `F3`/`F4`/`F6` 绝不打断音频；
  - `WaitingHisExchange` 呼号为空 + 序号非空按 `Enter` 被拦截，不以旧呼号静默落库；
  - `SpSigningOff` 音频加载期间清空输入框仍按快照正常落库并推进。
- 静态检查与全量测试：`fvm flutter analyze` 与 `fvm flutter test` 全绿；macOS 实测日志不再出现 `;` 触发的 `SEVERE: stop() takes too much time`。

---

## 8. 已固化产品决策记录（2026-12-09 确认）

以下 5 项产品与架构决策均已按推荐方案固化，作为实施阶段唯一准绳：

| 编号 | 决策项 | 已固化结论 | 否决备选 | 落地约束 |
|---|---|---|---|---|
| **D1** | `SendingMyReport` 播报我方报告（4–5s）期间，发现打错呼号并改了呼号框后直接按 `Enter` / `;` | **立即取消旧发报并用新呼号重新发报**（`isCallDirty == true`）；呼号未改时忽略不截断 | 播报期间一律忽略，强制先按 `Esc` 再重发 | 递增 `txGeneration` 取消旧发射回调，新 `SendingMyReport` 继承原 `returnState` |
| **D2** | `WaitingHisExchange` 呼号未改且序号为空时按 `Enter` | **静默让对方重播序号**（不播我方 `AGN`） | 先播我方 `AGN` 再让对方重播 | 仅触发 `PlayRemoteAudio`，与 `F7(AGN)` 保留前导语音区分 |
| **D3** | 悬空功能键 `F3(TU)` / `F4(<my>)` / `F6(B4)` 语义收口 | - `F4`：S&P `SpListeningCq` 且呼号非空时触发 `SpPounce`；其余非发射/非签字态纯播音<br>- `F3`：Run `WaitingHisExchange` 两框齐时等价签字 `SigningOff`；其余非发射/非签字态纯播音<br>- `F6`：移除状态机死事件 `WorkedBefore`，非发射/非签字态纯播音<br>- 三者在 `SendingMyReport` / `SigningOff` / `SpSigningOff` 均**忽略且禁止打断音频** | 三者全部纯播音不做任何状态推进 | 写入穷尽 `switch` 矩阵与 9×12 不变量测试 |
| **D4** | `HeRepeatingCall` 下直接按 `F2`（`exch`） | **按当前呼号框进入 `SendingMyReport`**（`includeCall: true`，与 `;` 语义一致）；呼号为空则原地重播对方呼号 | 禁用 `F2` 并提示先确认呼号 | 彻底消除沿用旧局部 `submitCall` 与漏发完整呼号的问题 |
| **D5** | 历史反转状态/事件类名重命名时机 | **Phase 1 同步完成重命名**（`WaitingCallCopy` / `HeRepeatingCall` / `HeAskingMyExchange` / `SendingMyReport` / `WaitingHisExchange` / `SigningOff` / `SpSigningOff` 及 `QsoCommand`） | Phase 1 保留旧类名，Phase 2 再开 PR 重命名 | 一次性清零命名认知陷阱；诊断日志字段名保持兼容，状态名更新为新类名 |
