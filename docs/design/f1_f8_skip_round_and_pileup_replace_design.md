# F1 / F8 换题与 Pile-up 整批换人技术方案

> 状态：已实施，F1/F8 跳题时替换整批来台（[#87](https://github.com/SSBContestRunner/ssb_runner/pull/87)）。
> 分支：`fix/pileup-f1-replace-batch`（基于 `main` `4c20f8c`）
> 证据来源：`debug/ssb-runner-diagnostics-20261206-170754/`（`diagnostic-summary.txt` + `logs/latest.log`）
> 关联文档：
> - [`f1_abandon_round_design.md`](f1_abandon_round_design.md)（本方案扩展并修订其“非 in-flight 状态 F1 走 Retry”与 Pile-up 生成逻辑）
> - [`function_keys_f1_f12_design.md`](function_keys_f1_f12_design.md)（本方案为 F8 `NIL` 补全状态机换题逻辑）
> - [`f5_his_call_response_delay_design.md`](f5_his_call_response_delay_design.md)（复用同款单调 token 取消机制处理并发按键与 Esc）

---

## 0. 结论与已确认决策摘要

| # | 决策项 | 已确认结论（2026-12-06） |
|---|---|---|
| 1 | 单台（Run）模式在 `WaitingSubmitCall` 下按 F1 | **同步换新**：Run 模式与 Pile-up 模式统一在 `WaitingSubmitCall` 按 F1 换题（Run 换一个新台，Pile-up 整批换一批新人）；原题重听统一由 **F7（AGN）** 承担 |
| 2 | Pile-up 模式在途 QSO（4 个 in-flight 状态）按 F1 / F8 | **均仅更换主叫、被放弃台留在干扰位**：保留原约定并让 F8 与 F1 保持一致，同时修复当前生成器“0 新台抽取 / `[A,B,C,D] <-> [B,A,C,D]` 二人转乒乓”的退化；`WaitingSubmitCall` 下 F1 / F8 则整批换新人 |
| 3 | UI 提示栏「放弃本轮」按钮 | **同步放开 `WaitingSubmitCall`，且严格保持仅 Beginner 难度显示**（高难度不展示提示栏） |
| 4 | F8（`NIL` / `NO COPY`） | **增加换题逻辑**：播完 `NO_COPY.mp3` 后不落库、不计分直接换题（覆盖 Run / Pile-up 全部 5 个活跃状态及 S&P 的 2 个活跃状态；Pile-up 换题规则与 F1 一致） |

---

## 1. 问题现象与日志证据

现场诊断包：`debug/ssb-runner-diagnostics-20261206-170754/logs/latest.log`（L20924–L21224），会话 `runId=efb2258f-16b1-4b2c-862f-f4b46a1cb570`（`mode="pileup"`、`difficulty="advanced"`、`CQ-WPX`、`answerSource="live"`）：

1. 前 3 题正常通联了 `G0JOS`、`RV9V`、`PY2JOS`。
2. `09:06:35.688Z` 生成第 4 题：`call="VE4ZZ"`，`pileupCallsigns="[VE4ZZ, KH2L, IV3ZNK, BH1MHI]"`；`09:06:37.126Z` 进入 `WaitingSubmitCall`。
3. 随后 73 秒内（`09:06:37`–`09:07:50`）操作员未抄出其中任意一个呼号：
   - **4 次按 F1（`cq`）**（`09:06:51` / `09:07:06` / `09:07:16` / `09:07:25`）：全部落入 `onTransition: from=WaitingSubmitCall to=WaitingSubmitCall event=Retry`，反复播放完全相同的 4 个台，无任何 `round abandoned` 或新的 `Answer served`。
   - **5 次输入 1 字符 + F5（`hisCall`）**：均落入 `PileupMatchNone`，留在 `WaitingSubmitCall` 重播同一批 4 个台。
   - **1 次按 F8（`noCopy` / `nil`）**（`09:07:13`）：只播放了 `NO_COPY.mp3`，状态机无任何响应；约 3 秒后 10 秒重试定时器触发 `Retry` 再次重播同一批台。
   - `09:07:50` 操作员被迫点击停止训练。

---

## 2. 根本原因分析

本问题由**两层耦合原因**共同导致（仅修第一层仍无法在 Pile-up 下换掉原班人马），同时暴露出 F8 缺失状态机处理与定时器/取消竞态：

### 2.1 根因一（入口与状态机层）：`WaitingSubmitCall` 下 F1 被固定路由为原地 `Retry`

- `lib/contest_run/new/contest_operation_event_handler.dart`（L270–L287）：`_isInFlightQso` 仅包含 4 个已锁定单个台的状态（`HeRepeatCorrectCallAnswer`、`HeAskForExchange`、`WaitingSubmitMyExchange`、`ReportMyExchange`），不含 `WaitingSubmitCall`。`_handleCq()` 在 `WaitingSubmitCall` 直接执行 `transition(Retry())`。
- `lib/contest_run/state_machine/single_call/single_call_run_state_machine.dart`（L18–L174）：`WaitingSubmitCall` 未注册 `AbandonQso` 转移处理器；`on(Retry)` 永远使用当前 `pileupCallsigns` 重建自己（仅清空 `narrowedCallsigns`）。
- `lib/contest_run/new/contest_state_change_handler.dart`（L247–L253）：`_abandonedCallsign()` 对 `WaitingSubmitCall` 返回 `null`。
- 结果：在 `WaitingSubmitCall` 下 F1 与 F7（AGN）语义完全重叠（均为 `Retry` 重播原题），操作员无任何途径跳过听不懂的当前批次。

### 2.2 根因二（出题生成器层）：`_generatePileupAnswer` 在放弃分支不会抽取新呼号

- `lib/contest_run/new/contest_answer_generator.dart`（L115–L167）：提交 `d78a398` 引入 `_activePileup` 持久队列后，`_generatePileupAnswer` 在 `requeued.isNotEmpty` 分支中：
  1. 从 4 人队列 `_activePileup` 移除 `requeued` → 剩 3 人；
  2. 调用 `_refillPileup(desiredCount - 1)` → 当 `desiredCount == 4` 时 `desiredCount - 1 = 3`，而 `_activePileup.length` 已是 3，**循环执行 0 次，不从 `_remainingCallsigns` 抽取任何新呼号**；
  3. 再把 `abandoned` 插回索引 1 → `[A, B, C, D]` 变成 `[B, A, C, D]`。
- 后果：
  - 4 个呼叫台**一个人都没换**，只是对调了第 0、1 位；
  - 连续按 F1 会在 `[A, B, C, D]` 与 `[B, A, C, D]` 之间无限乒乓循环；
  - 即使是在途 QSO 按 F1，目前也已退化为“不引入任何新主叫”。

### 2.3 附带发现

1. **F8（`OperationEvent.nil`）未接入业务逻辑**：`lib/contest_run/new/contest_operation_event_handler.dart`（L157–L162、L231–L268）只播放了 `NO_COPY.mp3`，`_handleOperationEventBusiness` 未处理 `OperationEvent.nil`（走 `default: break;`）。尽管 `SingleCallRunEvent` 已定义 `NoCopy`，但从未被派发，且状态机只给 `WaitingSubmitCall` 与 `WaitingSubmitMyExchange` 注册了 `NoCopy`，漏掉了另外 3 个在途状态及 S&P 状态。
2. **等待音频期间编辑输入的定时器竞态**：`lib/contest_run/new/contest_state_change_handler.dart`（L891–L894）的 `_resetRetryTimer()` 在 `_isAbandoning` 期间仍会被输入框变更触发，重新挂载 `_retryTimer`。
3. **等待音频期间按 Esc 或连按 F1/F8 的竞态**：`abandonRound()` 当前只用裸 `bool _isAbandoning` 防重入，无法区分“F1 后立刻改按 F8”或“播 CQ/NO COPY 途中按 Esc 取消发送”，按 Esc 停止音频反而会立刻唤醒 `_waitAudioNotPlaying()` 并意外推进换题。

---

## 3. 目标行为矩阵（按键 × 模式 × 状态）

| 模式 | 状态 | F1（`CQ`） | F7（`AGN`） | F8（`NIL`） |
|---|---|---|---|---|
| **Run（单台）** | `WaitingSubmitCall` | 播 CQ → 换 1 个新台（旧台回池） | 播 AGN → `Retry` 重听当前台 | 播 `NO_COPY` → 换 1 个新台（旧台回池） |
| **Run（单台）** | 4 个 in-flight 状态 | 播 CQ → 放弃并换 1 个新台（旧台回池） | 播 AGN → `Retry` 重听当前阶段 | 播 `NO_COPY` → 放弃并换 1 个新台（旧台回池） |
| **Pile-up** | `WaitingSubmitCall`（含 `narrowedCallsigns` 收敛态） | 播 CQ → **整批换新人**（旧批全部回池，先抽全新一批） | 播 AGN → `Retry` 重听同一批人（解除收敛恢复全批） | 播 `NO_COPY` → **整批换新人**（旧批全部回池，先抽全新一批） |
| **Pile-up** | 4 个 in-flight 状态 | 播 CQ → **仅更换主叫、被放弃台留在干扰位（索引 1）**，从池抽 1 个全新主叫，消除乒乓 | 播 AGN → `Retry` 重听当前阶段 | 播 `NO_COPY` → **仅更换主叫、被放弃台留在干扰位（索引 1）**，从池抽 1 个全新主叫，消除乒乓 |
| **Run / Pile-up** | `QsoEnd` | 仅播音/不中断（QSO 已提交，自动 `NextCall`） | 无转移 | 仅播音/不中断（QSO 已提交，自动 `NextCall`） |
| **S&P** | `SpListeningCq` / `SpWaitingHisExchange` | 保持既有 `Retry`（不改动） | 保持既有 `Retry` | 播 `NO_COPY` → 切换下一位 CQ 主叫台（进入新 `SpListeningCq`，旧台回池） |
| **S&P** | `SpQsoEnd` | 不改动 | 不改动 | 仅播音/不中断（QSO 已提交，自动 `NextCall`） |

共同约束：
- **不落库、不计分**：F1 与 F8 换题均不写入 `qso_table`，不影响得分。
- **不自动清空输入框**：沿用 `f1_abandon_round_design.md` §7.1 决策 A，输入框内容由 **F12（Wipe）** 显式清空；但换题触发 `AbandonQso` / `NoCopy` 时，必须同步复位 `_inputHandler.isRstFilled = false`，确保下一轮仍能正常自动跳焦到序号框。
- **F1 与 F8 在 Pile-up 下的换题规则统一**：`WaitingSubmitCall` 下按 F1 或 F8 均为**整批换新人**；4 个在途 QSO 状态下按 F1 或 F8 均为**仅更换主叫、被放弃台留在干扰位（索引 1）**。二者仅在己方发射语音（`CQ <my>` vs `NO_COPY`）、状态机事件名（`AbandonQso` vs `NoCopy`）以及 S&P 模式是否换题（F1 保持 `Retry`，F8 换题）上存在区别。

---

## 4. 技术方案设计

### 4.1 `AnswerSource` 契约与 `ContestAnswerGenerator` 算法

**文件**：
- `lib/contest_run/new/contest_answer_generator.dart`
- `lib/training/replay_answer_source.dart`

#### 接口扩展
```dart
abstract interface class AnswerSource {
  ContestAnswer generateAnswer({
    String? requeueCallsign,
    String? workedCallsign,
    bool replacePileup = false,
  });
}
```
- `RecordingAnswerSource`：透传 `replacePileup`，照常把返回的 `ContestAnswer` 写入事件日志。
- `ReplayAnswerSource`：忽略 `replacePileup`（与 `requeueCallsign`/`workedCallsign` 一致），按录制序列原样返回。
- 测试替身（如 `test/contest_state_change_handler_test.dart` 中的 `_FixedAnswerSource`）：同步补齐可选命名参数 `bool replacePileup = false` 并记录观测字段。

#### Run / S&P 分支（`_mode != TrainingMode.pileup`）
- 复用既有逻辑（L78–L112）：传入 `requeueCallsign: currentCallAnswer` 后：
  - 池非空：先从 `_remainingCallsigns` 抽取全新主呼号，再把 `requeueCallsign` 放回池尾（保证本轮不重复、后续可再抽中）；
  - 池已空：按 §7.2 B 降级返回 `[requeueCallsign]`，不抛 `AnswerSourceExhausted`。

#### Pile-up 分支（`_generatePileupAnswer`）

按优先级拆为 3 条互斥路径：

1. **路径 A：`replacePileup == true`（整批换新人 — `WaitingSubmitCall` 下 F1/F8）**
   ```dart
   final abandonedBatch = List<({String callSign, String exchange})>.of(
     _activePileup,
   );
   _activePileup.clear();

   // 先从剩余池抽取全新批次（旧批尚未回池，大池下 100% 全新无重叠）
   _refillPileup(desiredCount);

   // 再将旧批次去重归还候选池，供后续轮次复用
   for (final caller in abandonedBatch) {
     _returnToPoolIfAbsent(caller.callSign);
   }

   if (_activePileup.isEmpty) {
     // 池已彻底耗尽：遵守 §7.2 B 降级策略，不提前结束训练
     if (abandonedBatch.isEmpty) {
       throw const AnswerSourceExhausted('callsign_pool_exhausted');
     }
     final rotated = abandonedBatch.length > 1
         ? [...abandonedBatch.skip(1), abandonedBatch.first]
         : abandonedBatch;
     for (final caller in rotated) {
       _removeFromPool(caller.callSign);
       _activePileup.add(caller);
     }
   } else if (_activePileup.length < desiredCount) {
     // 小池场景：已抽到的全新台排在最前（主叫必为新台），从刚归还的池补足槽位
     _refillPileup(desiredCount);
   }
   ```
   - 正常呼号池（46,040 条）下：第一步即抽满 `desiredCount` 个全新台，与旧批 **0 重叠**；旧批 4 个台全部回池；连续按 F1/F8 每次都是全新一批。
   - 小池（如 6 台、`desiredCount=4`）：先抽到 2 个新台排在前两位（主叫必新），再补 2 个旧台维持 4 台混音，无重复。
   - 极小池（如 2 台 `[A, B]`、剩余池空）：轮换为 `[B, A]`，主叫变化且不抛 `AnswerSourceExhausted`。
   - 单台池（`[A]`、剩余池空）：降级保留 `[A]`，不抛 `AnswerSourceExhausted`。

2. **路径 B：`replacePileup == false && requeued.isNotEmpty`（在途 QSO 按 F1/F8 — 仅更换主叫、被放弃台留在干扰位）**
   ```dart
   ({String callSign, String exchange}) abandoned;
   final existingIndex = _activePileup.indexWhere(
     (caller) => caller.callSign == requeued,
   );
   if (existingIndex != -1) {
     abandoned = _activePileup.removeAt(existingIndex);
   } else {
     _removeFromPool(requeued);
     abandoned = (callSign: requeued, exchange: _generateExchange(requeued));
   }

   if (_remainingCallsigns.isNotEmpty) {
     // 池非空：抽 1 个全新主叫置于索引 0，被放弃台固定放在干扰位索引 1，
     // 保留其余未通联台；超出 desiredCount 的队尾台归还候选池避免池流失。
     final freshCall = _drawFromPool();
     final freshPrimary = (
       callSign: freshCall,
       exchange: _generateExchange(freshCall),
     );
     _activePileup.insert(0, freshPrimary);
     _activePileup.insert(1, abandoned);
     while (_activePileup.length > desiredCount) {
       final displaced = _activePileup.removeLast();
       _returnToPoolIfAbsent(displaced.callSign);
     }
     _refillPileup(desiredCount);
   } else {
     // 池已空（如 1~2 台小池）：回退为在当前队列内切换主叫或单台降级
     if (_activePileup.isEmpty) {
       _activePileup.add(abandoned);
     } else {
       _activePileup.insert(1, abandoned);
     }
   }
   ```
   - 效果对比：
     - 正常池 `[A, B, C, D]`（剩余池 `[E, F, ...]`）放弃 `A` → **`[E, A, B, C]`**，`D` 归还池中：主叫换成全新 `E`，被放弃台 `A` 保留原序号在干扰位索引 1，未通联台 `B, C` 保留原序号继续呼叫，连续放弃 `A -> E -> F` **彻底消除乒乓循环**。
     - 正在通联非主叫 `C` 时按 F1/F8 → **`[E, C, A, B]`**，`D` 归还池中，同样满足“换新主叫 + 被放弃台在索引 1 + 无重复”。
     - 2 台小池 `[ONLY1, ONLY2]`（池空）放弃 `ONLY1` → `[ONLY2, ONLY1]`，完全兼容既有单测。
     - 1 台池 `[ONLY1]`（池空）放弃 `ONLY1` → `[ONLY1]`，完全兼容既有单测。

3. **路径 C：`replacePileup == false && requeued.isEmpty`（首题与正常 `QsoEnd` 推进）**
   - 完全保持现状不变。

辅助方法 `_returnToPoolIfAbsent(String callSign)`：仅在 `callSign.isNotEmpty`、不在 `_remainingCallsigns` 且不在 `_activePileup` 中时追加回 `_remainingCallsigns`，保证活跃队列与候选池严格互斥、永不重复。

---

### 4.2 状态机层改动

**文件**：
- `lib/contest_run/state_machine/single_call/single_call_run_state_machine.dart`
- `lib/contest_run/state_machine/single_call/search_and_pounce_run_state_machine.dart`

1. **`single_call_run_state_machine.dart`**：
   - 抽出辅助函数 `_noCopyRound(NoCopy event)`（与 `_abandonedRound(AbandonQso event)` 对称，构造新的 `WaitingSubmitCall`，不传 `narrowedCallsigns` 和 `audioPlayType`，由构造器按新批次自动推导 `PlayPileup` / `PlayCall`）。
   - **`WaitingSubmitCall`**：新增 `definition.on(AbandonQso, ...)` → `_abandonedRound`（既有 `on(NoCopy, ...)` 复用 `_noCopyRound`）。
   - **`HeAskForExchange`、`HeRepeatCorrectCallAnswer`、`ReportMyExchange`**：补齐 `definition.on(NoCopy, ...)` → `_noCopyRound`（既有 `AbandonQso` 不动，`WaitingSubmitMyExchange` 已有 `NoCopy`）。
   - **`QsoEnd`**：仍只响应 `NextCall`，不处理 `AbandonQso` / `NoCopy`。
2. **`search_and_pounce_run_state_machine.dart`**：
   - **`SpListeningCq` 与 `SpWaitingHisExchange`**：新增 `definition.on(NoCopy, ...)`，过渡到新的 `SpListeningCq(currentCallAnswer: event.nextCallAnswer, currentExchangeAnswer: event.nextExchangeAnswer)`。
   - **`SpQsoEnd`**：保持只响应 `NextCall`。
3. **`ContestRunningManager.transitionListener`**（`lib/contest_run/new/contest_running_manager.dart` L163–L167）：
   - 将 `if (transition.event is AbandonQso)` 扩展为 `if (transition.event is AbandonQso || transition.event is NoCopy)`，保证 F8 换题同样重置 `_inputHandler.isRstFilled = false`。

---

### 4.3 操作事件分发与放弃流程（含并发 Token 防护）

**文件**：
- `lib/contest_run/new/contest_operation_event_handler.dart`
- `lib/contest_run/new/contest_state_change_handler.dart`
- `lib/contest_run/new/contest_running_manager.dart`

#### 新增 `AbandonReason` 枚举
```dart
enum AbandonReason { cq, noCopy }
```

#### `ContestOperationEventHandler` 改动
1. 构造参数调整：
   - `_onAbandonRound` 签名更新为 `Future<void> Function(AbandonReason reason)?`（`ContestRunningManager` 传入 `(reason) => _contestStateChangeHandler.abandonRound(reason: reason)`）。
   - 新增可选回调 `void Function()? _onCancelPendingAbandon`（`ContestRunningManager` 传入 `_contestStateChangeHandler.invalidatePendingAbandon`）。
2. 状态判断拆分（清晰区分 F1 与 F8 的适用状态）：
   - `_canAbandonByCq`：`WaitingSubmitCall`、`HeRepeatCorrectCallAnswer`、`HeAskForExchange`、`WaitingSubmitMyExchange`、`ReportMyExchange` 返回 `true`；`QsoEnd` 及 3 个 S&P 状态返回 `false`。
   - `_canSkipByNoCopy`：上述 5 个 Run/Pile-up 活跃状态 + `SpListeningCq`、`SpWaitingHisExchange` 返回 `true`；`QsoEnd`、`SpQsoEnd` 返回 `false`。
3. `_handleOperationEventBusiness`：
   - `OperationEvent.cq` → `_handleCq()`：若 `_canAbandonByCq` 则 `await _onAbandonRound?.call(AbandonReason.cq)`；否则（S&P）保持 `transition(Retry())`（`QsoEnd` 下无 `Retry` handler，可显式跳过避免无意义 `dropped` 告警，或保持既有逻辑——建议显式仅对 S&P 状态发 `Retry()`）。
   - `OperationEvent.nil` → `_handleNoCopy()`：若 `_canSkipByNoCopy` 则 `await _onAbandonRound?.call(AbandonReason.noCopy)`。
   - `OperationEvent.cancel`（Esc）→ `_handleCancel()`：除 `_invalidatePendingHisCall()` 与 `_audioPlayer.resetStream()` 外，调用 `_onCancelPendingAbandon?.call()`，避免 Esc 停止语音时意外触发挂起的换题。
   - 其它非 `wipe` / 非 `cq` / 非 `nil` 操作在进入 `handleOperationEvent` 时也应调用 `_onCancelPendingAbandon?.call()`，与 `_invalidatePendingHisCall()` 保持同一取消契约。

#### `ContestStateChangeHandler.abandonRound` 改动
1. 签名向后兼容：
   ```dart
   Future<void> abandonRound({AbandonReason reason = AbandonReason.cq}) async
   ```
   （默认 `AbandonReason.cq`，现有测试直接调用 `rig.handler.abandonRound()` 无需改签名。）
2. **用单调 `_abandonToken` + `_pendingAbandonCount` 取代裸 `bool _isAbandoning`**：
   - `invalidatePendingAbandon()`：递增 `_abandonToken`；若当前处于等待中且非暂停/销毁，可按需重新挂载 `_retryTimer`。
   - 每次进入 `abandonRound`：
     - `final token = ++_abandonToken;`
     - `_pendingAbandonCount++;`（`finally` 中 `--`）
     - 取消预合成 `_cancelPreparedAudio()` 与旧定时器 `_retryTimer?.cancel()`。
     - `await _waitAudioNotPlaying();`（等己方 CQ 或 `NO_COPY` 播完）。
     - 校验：`if (_disposed || token != _abandonToken || !identical(_stateMachine.currentState, abandonedState)) return;`
   - `_resetRetryTimer()`（L891–L894）：增加 `if (_disposed || _pendingAbandonCount > 0) return;` 守卫，防止等待 CQ/`NO_COPY` 播放期间编辑输入框误重挂超时定时器。
3. 生成下一题的参数决策：
   - `final requeuedCallsign = _abandonedCallsign(abandonedState);`（扩展覆盖 `WaitingSubmitCall`、`SpListeningCq`、`SpWaitingHisExchange` 及原 4 个 in-flight 状态，返回各自的 `currentCallAnswer`）。
   - `final replacePileup = abandonedState is WaitingSubmitCall;`
   - 日志记录 `round abandoned`，附带 `reason: reason.name`（`'cq'` / `'noCopy'`）、`from`、`requeuedCallsign`、`replacePileup`。
   - 调用 `_generateNextAnswer(requeueCallsign: requeuedCallsign, replacePileup: replacePileup)`。
4. 状态机事件派发：
   - `reason == AbandonReason.cq` → 派发 `AbandonQso(...)`；
   - `reason == AbandonReason.noCopy` → 派发 `NoCopy(...)`。

---

### 4.4 UI 提示栏改动（仅 Beginner 难度）

**文件**：`lib/ui/main_page/qso_console.dart`

- `_PhaseHintBar` 已严格受 `showPhaseHint` 门控（L89–L90：`runningManager.difficulty == TrainingDifficulty.beginner`；L162–L163、L176–L179），Standard / Advanced 难度不会渲染 `_PhaseHintBar`。
- 将 `_canAbandon(SingleCallRunState? state)`（L280–L288）更新为：
  ```dart
  bool _canAbandon(SingleCallRunState? state) {
    return switch (state) {
      WaitingSubmitCall() ||
      HeRepeatCorrectCallAnswer() ||
      HeAskForExchange() ||
      WaitingSubmitMyExchange() ||
      ReportMyExchange() => true,
      _ => false,
    };
  }
  ```
- 点击按钮仍触发 `OperationEvent.cq`，与 F1 行为完全一致。
- 文案与布局：`phaseHintListening` 在 5 个 locale 下均短于已带按钮的 `phaseHintHeWantsSerial`，实施时需跑通既有最小窗口截断测试 `phase hints never truncate at the minimum window` 验证无溢出。

---

### 4.5 录制、回放与持久化兼容性

- **事件日志与 DB**：无需修改数据库表结构或 `TrainingRunEvent` JSON 格式。每次 F1/F8 换题生成的新答案都会经 `RecordingAnswerSource` 正常记录为 `answer` 事件（含完整的 `pileupCallsigns` / `pileupExchanges`）。
- **重放**：`ReplayAnswerSource` 忽略 `replacePileup` 与 `requeueCallsign`，按录制顺序返回当时服务给操作员的整批新台，历史录制可 100% 兼容重放。

---

## 5. 边界条件与并发场景

| 场景 | 预期行为 |
|---|---|
| Pile-up `WaitingSubmitCall` 连按多次 F1 或 F8 | 每次播完己方语音后抽取全新一批 4 个呼号，与上一批无重叠；旧批均归还候选池 |
| Pile-up `WaitingSubmitCall` 处于 `narrowedCallsigns` 歧义收敛态时按 F1 / F8 | 整批换新人并自动清除 `narrowedCallsigns`；按 F7 则仍解除收敛恢复当前完整 4 台 |
| Pile-up 在途 QSO 按 F1 后，再次在途按 F1 | 每次从池中抽取全新主叫，前一次被放弃台留在干扰位索引 1，不再在两个台间乒乓 |
| Pile-up 在途 QSO 按 F8 | 播完 `NO_COPY.mp3` 后仅更换主叫（从池抽 1 个全新主叫）、被放弃台留在干扰位索引 1，并回到 `WaitingSubmitCall` |
| Run 单台 `WaitingSubmitCall` 按 F1 / F8 | 换 1 个新呼号（非当前台），旧台归还候选池；按 F7 仍原地重听当前台 |
| S&P 模式按 F1 vs 按 F8 | F1 保持既有 `Retry`；F8 播完 `NO_COPY.mp3` 后切换下一位 CQ 主叫台（`SpListeningCq`） |
| 池剩余不足 `desiredCount`（小池）时按 F1 / F8 整批换新 | 先取全部剩余新台排在最前（保证新主叫），再从归还池补足到 `desiredCount`，无重复 |
| 池完全耗尽时按 F1 / F8 | 不抛 `AnswerSourceExhausted`、不提前终止训练；Pile-up 轮换旧批主叫，单台则降级保留当前台 |
| 播 CQ 期间立刻补按 F8（或连按两次 F1） | 单调 `_abandonToken` 使前一次挂起失效，仅最新一次在自身语音播完后生效一次 |
| 播 CQ / `NO_COPY` 期间按 Esc | 立即停音并取消挂起的换题，状态保持当前轮不变 |
| 播 CQ / `NO_COPY` 期间编辑输入框 | `_pendingAbandonCount > 0` 阻止 `_resetRetryTimer()` 误挂定时器；输入框文本不被清空 |
| 播 CQ / `NO_COPY` 期间点击暂停再恢复 | `_waitAudioNotPlaying()` 通过 `_waitUntilResumed()` 挂起，恢复并播完后再换题 |
| `QsoEnd` / `SpQsoEnd` 按 F1 / F8 | 不触发放弃，已提交 QSO 照常完成 `NextCall` |
| Standard / Advanced 难度 | `_PhaseHintBar` 及「放弃本轮」按钮全程不渲染 |

---

## 6. 改动文件清单（实施阶段范围）

| 文件 | 改动内容 |
|---|---|
| `lib/contest_run/new/contest_answer_generator.dart` | `AnswerSource.generateAnswer` 增加 `bool replacePileup = false`；实现 `_generatePileupAnswer` 整批换新分支、修复在途 `requeueCallsign` 抽新主叫消乒乓、增加 `_returnToPoolIfAbsent` |
| `lib/training/replay_answer_source.dart` | `ReplayAnswerSource` / `RecordingAnswerSource` 同步 `replacePileup` 签名（忽略 / 透传） |
| `lib/contest_run/state_machine/single_call/single_call_run_state_machine.dart` | `WaitingSubmitCall` 注册 `AbandonQso`；3 个缺失的在途状态补齐 `NoCopy`；抽取 `_noCopyRound` |
| `lib/contest_run/state_machine/single_call/search_and_pounce_run_state_machine.dart` | `SpListeningCq` / `SpWaitingHisExchange` 注册 `NoCopy` |
| `lib/contest_run/new/contest_operation_event_handler.dart` | 新增 `AbandonReason`；`_canAbandonByCq` 纳入 `WaitingSubmitCall`；新增 `OperationEvent.nil` → `_handleNoCopy()`；Esc 及新操作调用 `_onCancelPendingAbandon` |
| `lib/contest_run/new/contest_state_change_handler.dart` | `abandonRound({AbandonReason reason = AbandonReason.cq})` 支持 `WaitingSubmitCall` 与 S&P 活跃状态、以 `_abandonToken` + `_pendingAbandonCount` 替换裸 `_isAbandoning`、`_resetRetryTimer` 增加守卫、根据 `reason` 派发 `AbandonQso` 或 `NoCopy` |
| `lib/contest_run/new/contest_running_manager.dart` | 接线 `onAbandonRound`（带 `AbandonReason`）与 `onCancelPendingAbandon`；`transitionListener` 对 `NoCopy` 同样复位 `_inputHandler.isRstFilled = false` |
| `lib/ui/main_page/qso_console.dart` | `_canAbandon(state)` 增加 `WaitingSubmitCall()`（外层仍严格受 Beginner 难度 `showPhaseHint` 门控） |
| `test/replay_test.dart` | 新增 `replacePileup` 整批换新/回池/小池/空池/回放测试，以及在途 `requeueCallsign` 抽新主叫不乒乓测试 |
| `test/single_call_run_state_machine_test.dart` | 新增 `WaitingSubmitCall` 处理 `AbandonQso`、全部 5 个 Run/Pile-up 状态及 S&P 处理 `NoCopy` 的状态机单测 |
| `test/contest_state_change_handler_test.dart` | 更新既有 `非 in-flight 状态按 F1 仍为重播 CQ 的 Retry` 用例（拆分为 Run/Pile-up `WaitingSubmitCall` 换题 + S&P/`QsoEnd` 不触发放弃）；新增 F1/F8 完整链路、Esc 取消、F1 后切 F8、播 CQ 期间编辑输入、F7 仍原地 `Retry` 等回归测试；同步 `_FixedAnswerSource` 签名 |
| `test/ui/qso_console_test.dart` | 新增 Beginner 难度 `WaitingSubmitCall` 显示「放弃本轮」按钮且点击派发 `OperationEvent.cq`、非 Beginner 难度不显示提示栏的测试，并验证多语言最小窗口无截断 |

---

## 7. 验证方案（实施后执行）

1. 静态分析：`flutter analyze`（零 warning / zero info，满足 `--fatal-infos` CI 门禁）。
2. 定向单元测试与 Widget 测试：
   - `flutter test test/replay_test.dart`
   - `flutter test test/single_call_run_state_machine_test.dart`
   - `flutter test test/contest_state_change_handler_test.dart`
   - `flutter test test/ui/qso_console_test.dart`
3. 全量回归：`flutter test`。

---

## 8. 已确认决策记录（2026-12-06）

1. **单台模式 `WaitingSubmitCall` 按 F1**：确认为**也换新**（Run 与 Pile-up 统一，F7 AGN 专注原题重听）。
2. **Pile-up 在途 QSO 按 F1 / F8**：确认为**均仅更换主叫、被放弃台留在干扰位**（F8 与 F1 保持一致；同时修复当前 0 新台抽取与二人转乒乓缺陷）。
3. **UI 提示栏按钮**：确认为**同步在 `WaitingSubmitCall` 显示「放弃本轮」按钮，且仅 Beginner 难度显示**。
4. **F8（`NIL`）**：确认为**增加更换题目逻辑**（播完 `NO_COPY.mp3` 后换题，不落库、不计分、不清空输入框；Pile-up 下 `WaitingSubmitCall` 整批换新、在途 QSO 仅更换主叫并保留被放弃台在干扰位）。
