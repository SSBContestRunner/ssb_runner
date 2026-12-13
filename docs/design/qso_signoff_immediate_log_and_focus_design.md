# QSO 签字立即上屏、副作用执行解耦与焦点边界修订方案

> 状态：已实施，签字入日志与音频推进已解耦，焦点行为见 §6（[#103](https://github.com/SSBContestRunner/ssb_runner/pull/103)）。
> 分支：`feat/qso-state-machine-redesign`（基于 `7b2afc8`）
> 证据来源：`debug/ssb-runner-diagnostics-20261209-210150/`（`diagnostic-summary.txt` + `logs/latest.log`）
> 关联文档：
> - [`qso_state_machine_redesign.md`](qso_state_machine_redesign.md)（本方案修订该文档的 §3.4、§3.6、§4、§7.2 #3）
> - [`callsign_edit_after_enter_audio.md`](callsign_edit_after_enter_audio.md)
> - [`semicolon_state_matrix.md`](semicolon_state_matrix.md)
> - [`qsoend_hard_freeze_analysis.md`](qsoend_hard_freeze_analysis.md)
> 范围：Run / Pile-up 与 Search & Pounce（S&P）状态机副作用模型（`QsoEffect`）、`EffectRunner`（`ContestStateChangeHandler`）执行与取消语义、焦点归属矩阵、端到端受控音频测试与功能说明文档；**不改动数据库 schema、计分公式、复盘格式与键位持久化配置**。

---

## 0. 结论摘要

| # | 主题 | 结论 |
|---|---|---|
| 1 | `SigningOff` / `SpSigningOff`（`QsoEnd`）延迟上屏 | **重构引入的确定性回归**：`ContestStateChangeHandler._playMyAudio()` 即使在 `onComplete == null` 时也无条件 `await _waitAudioNotPlaying()`，叠加上 `runEffects()` 的串行 `for ... await` 循环，导致排在 `PlayMyAudio` 之后的 `CommitQsoAndAdvance` 必须干等整个 `TU`（1.4–3.5s）或 S&P 我方交换（~2s）播完才执行落库、上屏、计分、清框与预合成。 |
| 2 | 同源引发的 4 个隐藏退化 | 除上屏延迟外，同一阻塞模型还同时破坏了：**① TU 窗口下一题预合成优化（`queueMs=0` 失效）；② TU 播完前 Stop 会静默丢 QSO；③ `F1`/`F8` 播报途中按 `Esc` 不仅不取消换题反而立刻加速换题；④ `F7`/`SpSigningOff` 出现多余播音缝隙且 `Esc` 后剩余副作用仍继续执行。** 单测因 `_rig` 默认使用 `_SilentAudioEngine`（`isPlaying()` 恒 `false`）而逃逸。 |
| 3 | 与 N1MM+ 签字时机对齐 | **与 N1MM+ 一致应当「立即上屏」**：N1MM+ 在 Run（ESM `Enter` / Non-ESM `+`）与 S&P（ESM 第二次 `Enter`）签字瞬间即刻写库上屏、递增 SentNr、清框回焦呼号，同时异步播音；作为单机模拟器，仅应将**下一轮来台 / 下一台 CQ 的播放（`EvtRoundReplaced`）**延后到当前签字音结束（或 `Esc` 提前停音）。 |
| 4 | 按分号（`;`）触发焦点变化 | **前次重构过度纠偏**：为解决 `SB100SSA` 忘按 `Space`，前次重构删除 `isOperateInput` 后改为在 `SendingMyReport → EvtTxCompleted` 与 S&P `_pounce()` 中**无条件产出 `MoveFocus(exchange)`**，导致 `;`、`F2`、S&P `;`/`F4` 全部抢夺焦点（Run 下更在 4–5s 后异步突然劫持光标，打断正在进行的呼号修正）。 |
| 5 | 与 N1MM+ 焦点归属对齐 | 严格区分 **ESM 自动推进键（`Enter`）** 与 **手动发射键（`;`、`F2`、`F4`、`F5` 等）**：**仅 `Enter` 允许自动将焦点移至 `exchange`**；所有手动发射键一律不改焦点，光标控制权 100% 留给操作员的 `Space` / 鼠标；整行清空类动作（`F12` Wipe、签字落库）统一归回 `callSign`。 |
| 6 | 已固化决策（D6–D8） | **D6**：仅 `Enter` 自动跳焦，Run `;`/`F2`/`F5` 与 S&P `;`/`F4` 一律不动焦点；**D7**：Run `WaitingHisExchange` 脏呼号按 `Enter` 重发播完后同样自动跳焦（所有 `Enter` 规则统一）；**D8**：Run 按 `Enter` 发报保持「我方发报播完进入等待序号时再跳焦」，播报途中留在呼号框以便改错/按 `Esc`。 |

---

## 1. 问题一：`QSOEnd` 延迟上屏与副作用阻塞根因

### 1.1 基线日志实证（重构前 `v0.4.0-alpha02`）

证据来自 `debug/ssb-runner-diagnostics-20261209-210150/logs/latest.log`（`JE1YEM` 签字，L22249–L22260）：

| UTC 时间 | 相对耗时 | 日志事件 | 行为解读 |
|---|---|---|---|
| `13:01:31.274` | `+0 ms` | `onTransition: WaitingSubmitMyExchange → QsoEnd (SubmitMyExchange)` | 进入签字态 |
| `13:01:31.275` | `+1 ms` | `audio segment queued bytes=66714 isMyAudio=true` | `TU_QRZ` 入队开播，**立即返回** |
| `13:01:31.291` | `+17 ms` | **`QSO logged` (`qsoId=512`)** | 立刻写库 → `QsoRecordListCubit` 通过 Drift `.watch()` **立即上屏**，分数立刻更新 |
| `13:01:31.341` | `+67 ms` | `next audio prepared` (`pileup`, `dspMs=13`) | 利用 TU 播放窗口并行完成下一题混音与预合成 |
| `13:01:31.364` | `+90 ms` | `focus changed: exchange → callSign` | 立刻清空两框并将焦点归回呼号框 |
| `13:01:32.650` | `+1376 ms` | `Voice ended event received. Handle: 450562` | `TU` 播完 |
| `13:01:32.651` | `+1377 ms` | `onTransition: QsoEnd → WaitingSubmitCall (NextCall)` + `prepared next audio used (queueMs=0)` | 零延迟起播下一轮 pile-up |

### 1.2 重构后的直接根因

在 `feat/qso-state-machine-redesign`（`7b2afc8`）中，三处实现耦合导致了全面退化：

1. **串行等待循环**（`lib/contest_run/new/contest_state_change_handler.dart:164-171`）：
   `runEffects()` 按顺序 `for (final effect in effects) { await _runEffect(effect); }` 逐条阻塞等待。
2. **`PlayMyAudio` 无条件阻塞到播完**（`lib/contest_run/new/contest_state_change_handler.dart:218-271`）：
   `_playMyAudio()` 在调用 `_audioPlayer.addAudioData(...)` 后，第 256 行**无条件执行 `await _waitAudioNotPlaying()`**，并未区分「仅入队播放（`onComplete == null`）」与「等待播完触发状态回调（`onComplete != null`）」。
3. **签字效应排序在 `PlayMyAudio` 之后**：
   - Run `SigningOff`（`single_call_run_state_machine.dart:845-857`）：
     `[UpdateRetryTimer(cancel), PlayMyAudio(MyTu), CommitQsoAndAdvance]` → 必须等整段 `TU`（带更正呼号时可达 2.5–3.5s）播完，`CommitQsoAndAdvance` 才开始执行。
   - S&P `SpSigningOff`（`search_and_pounce_run_state_machine.dart:389-404`）：
     `[UpdateRetryTimer(cancel), PlayMyAudio(MyExchangeOnly), PlayRemoteAudio(PlayReceivedTu), CommitQsoAndAdvance]` → 必须等我方 `59 <myExch>`（~2s）播完才开始加载对方 `TU` 并写库上屏。

### 1.3 同一根因连带暴露的 4 个隐藏缺陷

1. **TU 窗口预合成完全失效**：`_commitAndAdvance()`（`contest_state_change_handler.dart:701-707`）调用 `unawaited(_prefetchAnswerAudio(...))` 后立刻 `await _waitAudioNotPlaying()`；因为进入时 TU 早已播完，`isPlaying()` 为 `false`，下一题根本来不及在 TU 窗口内预合成。
2. **签字播音期间停止会话静默丢 QSO**：若用户在 TU 播放途中点 Stop（或关闭应用），`_disposed` 变 `true`，`runEffects()` 直接退出，`CommitQsoAndAdvance` 从未执行，刚刚签字的 QSO 永久丢失，直接违背「已签字 QSO 不可撤回」不变量。
3. **`F1` / `F8` 播报途中按 `Esc` 反而立即换题（严重隐藏 Bug）**：
   - `_abandonEffects`（`single_call_run_state_machine.dart:859-867`）产出 `[PlayMyAudio(MyCq/MyNoCopy), AbandonAndFetchNext]`。
   - 播 `CQ` 途中按 `Esc` → `StopAudio` 递增 `_txGeneration` 并停音 → `_playMyAudio` 检测到 `generation != _txGeneration` 提前 return → **`runEffects` 未中止循环，继续执行下一项 `_abandonAndFetchNext`** → 第 725 行捕获**递增后的新 `_txGeneration`** → 音频已停、`_waitAudioNotPlaying()` 秒过 → 直接抽新题把当前轮换掉。
   - 同理，`F7 (AGN)` 与 S&P `_pounce()` 在 `PlayMyAudio` 被 `Esc` 中断后，后续 `PlayRemoteAudio` / `MoveFocus` 仍会继续执行；且 `F7` 的远程音频在 `AGN` 播完后才开始加载/混音，白白多出一段停顿缝隙。
4. **测试逃逸根因**：`test/contest_state_change_handler_test.dart` 的 `_rig` 默认使用 `_SilentAudioEngine`（`createSegment` 返回 `null`），`isPlaying()` 恒为 `false`，导致所有未显式使用 `_ControllableAudioEngine` 的测试在 0ms 内穿过 `_waitAudioNotPlaying()`，完全掩盖了真实播放期间的阻塞与取消竞态。

### 1.4 与 N1MM+ 对应模式的一致性核对

| 模式 | N1MM+ 行为 | 本应用目标行为 |
|---|---|---|
| **Run 模式**（ESM `Enter` / Non-ESM `+`） | 按签字键瞬间**立即落库上屏**、SentNr +1、清空 Entry Window 并回焦呼号框；并发播放 `F3 (TU)`。 | 按签字键瞬间**立即入队 `MyTu` + 立即清框回焦 `callSign` + 立即落库上屏与计分 + 启动下一题预合成**；仅将下一轮来台播放（`EvtRoundReplaced`）延后至 `MyTu` 播完（或 `Esc` 提前停音）。 |
| **S&P 模式**（ESM 第二次 `Enter`） | 第二次 `Enter` 瞬间发送我方交换（`F2`）并**立即落库上屏**、清空 Entry Window，不等我方交换或对方 `TU` 播完。 | 第二次 `Enter` 瞬间**入队 `MyExchangeOnly` + 紧接排队 `PlayReceivedTu` + 立即清框回焦 `callSign` + 立即落库上屏与计分 + 启动下一台 CQ 预合成**；待两段签字音播完（或 `Esc` 提前停音）再派发 `EvtRoundReplaced`。 |

---

## 2. 问题二：按分号（`;`）触发输入框焦点变化根因

### 2.1 日志实证：操作员在真实会话中的按键习惯

检查 `latest.log` 整场会话全部 10 个已完结 QSO 的按键与焦点轨迹：

| 题号 / 呼号 | 发报按键 | 现场操作轨迹（行号） | 对焦点的真实依赖 |
|---|---|---|---|
| `F4JAU` | `;` | 抄成 `F4KAU` 按 `;` → 对方纠错回读 `F4JAU 59 862` → 直接在 `callSign` 退格改成 `F4JAU` → 手按 `Space` 切 `exchange` 填 `862`（L21411–L21436） | **依赖焦点留在 `callSign`** 以便立刻修呼号 |
| `SB100SSA` | `;` | 按 `;` 后忘按 `Space` 误把 `806` 打进 `callSign` → 按 `Enter` 踩中 P0 静默 `Retry`（L21495–L21531） | 真正卡壳的是 P0（脏呼号零发射），而非 `;` 不跳焦 |
| `R7NQ` | `F2` | `HeAskForExchange` 按 `F2` → 手按 `Space` → 填 `249`（L21653–L21670） | 手动键 + 手按 `Space` |
| `DF40ABF` | `;` | 按 `;` → 等播完手按 `Space` → 填 `591`（L21718–L21741） | 手动键 + 手按 `Space` |
| `M1FDS` | `Enter` | 按 `Enter` → 自动跳焦 `exchange` → 直接填 `2216`（L21803–L21823） | ESM 自动跳焦 |
| `GM4UQG` | `Enter` | 按 `Enter` → 自动跳焦 `exchange` → 直接填 `1325`（L21862–L21882） | ESM 自动跳焦 |
| `EA8DNP` | `;` | 按 `;` 仅 `+0.77s`（我方播报途中）就已手按 `Space` 提前切到 `exchange`（L21917–L21941） | 手动节奏完全由 `Space` 主导 |
| `KD7RUS` | `;` | 按 `;` 仅 `+1.07s`（我方播报途中）就已手按 `Space` 提前切到 `exchange`（L21980–L22003） | 手动节奏完全由 `Space` 主导 |
| `HB9CQL` | `Enter` | 按 `Enter` → 自动跳焦 `exchange` → 直接填 `495`（L22083–L22102） | ESM 自动跳焦 |
| `JE1YEM` | `;` × 2 | 抄成 `JQ1YQM` 按 `;` → 对方纠错 → 直接在 `callSign` 反复改呼号再按 `;` → 改完手按 `Space` 填 `061`（L22206–L22247） | **强依赖焦点留在 `callSign`**，若 4–5s 后突抢焦点会直接把呼号编辑劫持进 `exchange` |

### 2.2 代码根因与 N1MM+ 对照

- **代码根因**：
  1. Run 模式 `single_call_run_state_machine.dart:459-463`：`SendingMyReport` 收到 `EvtTxCompleted(TxKind.report)` 时无条件产出 `MoveFocus(QsoFocusTarget.exchange)`，抹平了 `Enter` 与 `;` / `F2` 的来源差异。
  2. S&P 模式 `search_and_pounce_run_state_machine.dart:42-59, 353-367`：`CmdSendCallAndMyExchange`（`;`）与 `CmdSendMyCall`（`F4`）直接复用 `_pounce()`，无条件产出 `MoveFocus(QsoFocusTarget.exchange)`。
- **N1MM+ 行为边界**：
  - **ESM（`Enter`）** 是上下文自动推进器：Run 下发完报告推进至序号框，S&P（Big Gun 两下 Enter 模型）首下 `Enter` 推进至序号框，签字落库清空并回焦呼号框。
  - **手动发射键（`;` / `Insert`、`F2`、`F4`、`F5`、`F7`、`F1`、`F8` 等）** 职责仅为“按当前窗口内容把消息发出去”，**绝不主动替操作员切换输入框焦点**，光标完全交由 `Space` / 鼠标掌控。
  - 唯一例外的非 `Enter` 聚焦变化是**整行清空类操作**（`F12` Wipe 与签字落库 `ClearInput`），两框清空后光标归回 `callSign`。

---

## 3. 一劳永逸的架构修复方案

继续坚持 `OperationCoordinator → Pure StateMachine → EffectRunner` 单向纯数据流架构，**绝不退回旧版 `isOperateInput` / `isRstFilled` 耦合**，只修整两处核心抽象。

### 3.1 `EffectRunner` 副作用执行与批次取消模型（彻底解决 §1 全部问题）

#### 1) 拆分 `QsoEffect` 中耦合的签字副作用
在 `lib/contest_run/state_machine/single_call/qso_effect.dart` 中，用两个职责正交的副作用替代 `CommitQsoAndAdvance`：

```dart
/// 立即将 QSO 写入数据库并更新计分。
/// 不可被 Esc / txGeneration 取消，绝不等待任何音频播放。
class CommitQso extends QsoEffect {
  CommitQso({
    required this.correctCall,
    required this.correctExchange,
    required this.submitCall,
    required this.submitExchange,
    this.accentDir,
  });
  ...
}

/// 签字后推进到下一题：
/// 1) 立刻抽下一题并在当前签字音窗口内启动 _prefetchAnswerAudio；
/// 2) 等待当前签字音播完（或 Esc 提前停音）后派发 EvtRoundReplaced(nextCall)。
/// 不受 Esc 取消（已落库必须离开签字态，避免卡死）。
class AdvanceAfterSignOff extends QsoEffect {
  AdvanceAfterSignOff({required this.workedCallsign});
  final String workedCallsign;
}
```

#### 2) 重新定义 `PlayMyAudio`：入队即返回，完成监听非阻塞
`ContestStateChangeHandler._playMyAudio(PlayMyAudio effect)` 改为：
1. `final generation = ++_txGeneration;`
2. `await _composeMyAudio(effect.spec)`（若失败记录错误日志并直接返回 `null`，绝不抛异常阻断后续关键副作用）。
3. 校验 `if (_disposed || generation != _txGeneration) return null;`（说明合成期间已被 `Esc` 或新发射取消）。
4. 调用 `_audioPlayer.addAudioData(pcm, isResetCurrentStream: true, isMyAudio: true, ...)`；此时 `_audioPlayer.isPlaying()` 已立即为 `true`。
5. 若 `effect.onComplete != null`，启动非阻塞协程 `unawaited(_watchTxCompletion(generation: generation, postDelay: effect.postDelay, onComplete: effect.onComplete!))`：
   - `await _waitAudioNotPlaying();`
   - `if (_disposed || generation != _txGeneration) return;`
   - 若 `postDelay > Duration.zero`：`await Future<void>.delayed(postDelay);` → **`await _waitUntilResumed();`** → `if (_disposed || generation != _txGeneration) return;`
   - `await _dispatch(onComplete);`
6. 返回 `generation` 给 `runEffects()` 作为本批次令牌。

#### 3) `runEffects()` 批次取消协议（Batch `txGen`）

```mermaid
flowchart TD
    Start["runEffects(effects)<br/>int? batchGen = null"] --> Loop{"遍历每个 effect"}
    Loop --> NonCancel{"是否不可取消副作用?<br/>(CommitQso / ClearInput /<br/>AdvanceAfterSignOff / StopAudio)"}
    NonCancel -- 是 --> RunDirect["直接执行<br/>(永不被 Esc/txGen 中止)"]
    NonCancel -- 否 --> CheckGen{"batchGen != null &&<br/>batchGen != _txGeneration?"}
    CheckGen -- 是 --> Abort["中止本批次剩余可取消副作用<br/>(防止 Esc 后误换题/误播远程音)"]
    CheckGen -- 否 --> IsMy{"PlayMyAudio?"}
    IsMy -- 是 --> EnqueueMy["入队 PCM (~1ms)<br/>batchGen = gen<br/>若合成期间被取消则中止可取消后续"]
    IsMy -- 否 --> RunCancelable["执行 PlayRemoteAudio / AbandonAndFetchNext /<br/>MoveFocus / UpdateRetryTimer<br/>(内部每次 await 后复查 batchGen == _txGeneration)"]
```

关键时序保证：

1. **Run `SigningOff` 副作用序列**：
   ```
   [
     UpdateRetryTimer(RetryTimerPolicy.cancel),
     PlayMyAudio(spec: MyTu(correctedCall: state.correctedCall)),   // ~1ms 入队开播，不阻塞
     ClearInput(),                                                   // 立即清框并回焦 callSign
     CommitQso(...),                                                 // 立即写库上屏 + 更新分数
     AdvanceAfterSignOff(workedCallsign: state.currentCallAnswer),   // 立即抽题+预合成，等 TU 播完或 Esc 后 EvtRoundReplaced
   ]
   ```
2. **S&P `SpSigningOff` 副作用序列**：
   ```
   [
     UpdateRetryTimer(RetryTimerPolicy.cancel),
     PlayMyAudio(spec: MyExchangeOnly(myExchange: myExchange)),      // ~1ms 入队，reset=true
     PlayRemoteAudio(playType: PlayReceivedTu(), resetStream: false),// ~1ms 紧跟排入 FIFO 队列，零缝隙
     ClearInput(),                                                   // 立即清框并回焦 callSign
     CommitQso(...),                                                 // 立即写库上屏 + 更新分数
     AdvanceAfterSignOff(workedCallsign: state.currentCallAnswer),   // 在「我方交换+对方TU」总窗口预合成下一台 CQ，播完后 EvtRoundReplaced
   ]
   ```
   > 细节保护：S&P `SpSigningOff` 中若在 `PlayMyAudio` 与 `PlayRemoteAudio` 之间发生 `Esc`，`PlayRemoteAudio` 作为可取消效应会被跳过，但 `ClearInput()`、`CommitQso(...)` 与 `AdvanceAfterSignOff(...)` 仍保证执行，做到「零丢 QSO、永不卡死」。
3. **`F1` / `F8` 放弃当前轮（`_abandonEffects`）**：
   ```
   [
     UpdateRetryTimer(RetryTimerPolicy.cancel),
     PlayMyAudio(spec: MyCq() / MyNoCopy()),                         // 签发 batchGen，~1ms 入队
     AbandonAndFetchNext(reason: ..., abandonedState: state),        // 接收 batchGen，等播完并校验 batchGen == _txGeneration
   ]
   ```
   - 播报途中按 `Esc`：`StopAudio` 递增 `_txGeneration` 并停音 → `AbandonAndFetchNext` 唤醒后发现 `batchGen != _txGeneration` 立即退出，**绝不再误换题**。
   - 同时，循环监听态（`WaitingCallCopy`、`SpListeningCq`、`SpWaitingHisExchange`）处理 `CmdCancel` 时产出 `[StopAudio(), UpdateRetryTimer(RetryTimerPolicy.arm)]`，确保取消 `F1`/`F8` 后 10s 重试定时器正确恢复。
4. **`F7` (`AGN`) 与 S&P `_pounce()`**：
   - `PlayMyAudio` 入队后立刻进入 `PlayRemoteAudio(resetStream: false)`，在 `MyAgn` / `MyCall` 播放期间并发加载/混音并排入 FIFO 队列（零缝隙）；
   - `PlayRemoteAudio` 在 `addAudioData()` 前复查 `batchGen == _txGeneration`，若加载期间被 `Esc` 或新按键打断，直接丢弃过期远程音频。

---

### 3.2 焦点归属建模（彻底解决 §2，遵循 D6–D8）

#### 1) 状态模型改动（最小、自解释、零稳态污染）
- 仅在 Run 跨异步瞬态 **`SendingMyReport`**（`lib/contest_run/state_machine/single_call/single_call_run_state.dart`）新增一个只读字段：
  ```dart
  /// Where the caret should move once the report finishes transmitting.
  /// Only ESM (`Enter`) sets this to [QsoFocusTarget.exchange]; manual keys
  /// (`;`, `F2`) leave it null so they never steal focus from the operator.
  final QsoFocusTarget? focusOnComplete;
  ```
- 稳态 **`WaitingHisExchange`** 及其他所有稳态**保持零焦点字段**，`ContestInputHandler` 保持无闩锁，`ContestRunningManager` 不窥探状态内部字段。

#### 2) 完整焦点策略真值表（固化规则）

| 模式 | 当前状态 | 触发键 | `SendingMyReport.focusOnComplete` / `MoveFocus` | 焦点行为 |
|---|---|---|---|---|
| **Run / Pile-up** | `WaitingCallCopy` / `HeRepeatingCall` / `HeAskingMyExchange` | **`Enter`**（ESM） | `focusOnComplete: exchange` | 播报期间留在 `callSign`（D8）；播完进 `WaitingHisExchange` 时自动跳 `exchange` |
| **Run / Pile-up** | `WaitingHisExchange`（脏呼号 + 空序号） | **`Enter`**（ESM） | `focusOnComplete: exchange` | 同上（D7：所有 `Enter` 规则统一；播报中按 `Esc` 则回退不跳焦） |
| **Run / Pile-up** | `SendingMyReport`（D1 脏呼号打断重发） | **`Enter`** | `focusOnComplete: exchange` | 以最新触发命令为准：按 `Enter` 重发则播完跳 `exchange` |
| **Run / Pile-up** | 任意发报入口（含 `WaitingCallCopy`、`HeRepeatingCall`、`HeAskingMyExchange`、`SendingMyReport`、`WaitingHisExchange`） | **`;`**（分号） | **`focusOnComplete: null`** | **绝不改变焦点**（D6） |
| **Run / Pile-up** | `HeRepeatingCall`（D4）、`HeAskingMyExchange`、`WaitingHisExchange` | **`F2`**（`<exch>`） | **`focusOnComplete: null`**（无 `MoveFocus`） | **绝不改变焦点**（D6） |
| **Run / Pile-up** | 任意状态 | **`F5` / `F7` / `F1` / `F8` / `F4` / `F6` / `Esc`** | 无 `MoveFocus` | **绝不改变焦点**（D6） |
| **S&P** | `SpListeningCq`（呼号非空） | **`Enter`**（ESM） | `MoveFocus(exchange)` | 立即移焦 `exchange`（匹配 N1MM Big Gun ESM S&P） |
| **S&P** | `SpListeningCq`（呼号非空） | **`;`**、**`F4`**（`<my>`） | **无 `MoveFocus`** | **绝不改变焦点**（D6），交由 `Space` 控制 |
| **Run & S&P** | 签字进 `SigningOff` / `SpSigningOff`（`Enter` / `F3` / S&P `;` / S&P `F2`） | 签字提交 | `ClearInput()` | **立即清空两框并回焦 `callSign`** |
| **通用** | 任意状态 | **`F12`（Wipe）** | `ClearInput()` | 清空两框并回焦 `callSign` |
| **通用** | 任意状态 | **`Space`** | 手动切换 | 始终由操作员自由切换 `callSign ↔ exchange` |

---

## 4. 涉及改动文件清单（设计阶段参考）

| 文件 | 变更内容 |
|---|---|
| `lib/contest_run/state_machine/single_call/qso_effect.dart` | 将 `CommitQsoAndAdvance` 拆分为 `CommitQso` 与 `AdvanceAfterSignOff` |
| `lib/contest_run/state_machine/single_call/single_call_run_state.dart` | `SendingMyReport` 新增 `QsoFocusTarget? focusOnComplete` |
| `lib/contest_run/state_machine/single_call/single_call_run_state_machine.dart` | ① 仅 `CmdEnter` 设 `focusOnComplete: QsoFocusTarget.exchange`，`;`/`F2` 设为 `null`；② `EvtTxCompleted(report)` 按 `focusOnComplete` 条件产出 `MoveFocus`；③ `_signOffEffects` 改为 `PlayMyAudio → ClearInput → CommitQso → AdvanceAfterSignOff`；④ `_abandonEffects` 补 `UpdateRetryTimer(cancel)`，`WaitingCallCopy` `CmdCancel` 补 `UpdateRetryTimer(arm)` |
| `lib/contest_run/state_machine/single_call/search_and_pounce_run_state_machine.dart` | ① `_pounce` 增加 `required bool autoFocusExchange`（仅 `CmdEnter` 为 `true`，`;`/`F4` 为 `false`）；② `_submitOrRetrySp` 改为 `PlayMyAudio → PlayRemoteAudio → ClearInput → CommitQso → AdvanceAfterSignOff`；③ `SpListeningCq`/`SpWaitingHisExchange` `CmdCancel` 补 `UpdateRetryTimer(arm)` |
| `lib/contest_run/new/contest_state_change_handler.dart` | ① `_playMyAudio` 收口为入队即返回，有 `onComplete` 时走非阻塞 `_watchTxCompletion`（并在 `postDelay` 后补 `_waitUntilResumed()`）；② `runEffects` 维护 `batchGen` 实现可取消/不可取消分层；③ 实现 `_commitQso` 与 `_advanceAfterSignOff`；④ `_abandonAndFetchNext` 与 `_playRemoteAudio` 接收并校验 `batchGen` |
| `test/single_call_run_state_machine_test.dart` | 更新焦点矩阵断言（`Enter` 跳焦，`;`/`F2`/`F4` 零 `MoveFocus`，D1 交叉重发按新触发键生效）与签字副作用序列断言 |
| `test/contest_state_change_handler_test.dart` | 新增基于 `_ControllableAudioEngine` 的挂起播放时序测试（Run/S&P 立即上屏、清框、预合成、TU 途中 `Esc`/Stop、`F1`/`F8` 途中 `Esc` 不换题），并翻转 `;`/`F2`/`F4` 焦点回归断言 |
| `test/ui/qso_console_test.dart` | 校验 `;`/`F2` 不触发焦点迁移、`Enter` 正常跳焦、签字立即清框回焦 |
| `docs/features/console-and-controls.md` & `.zh-CN.md` | 同步修正“仅 `Enter`（ESM）自动将焦点移到序号框；`;` 与功能键不改变焦点”的说明 |

---

## 5. 测试与验收标准

### 5.1 受控挂起音频不变量（`_ControllableAudioEngine`，彻底堵住 `_SilentAudioEngine` 盲区）

1. **Run `SigningOff` 立即上屏不变量**：
   - 按 `Enter` 签字后，在 `MyTu` 的 `segment.finish()` **尚未调用**时，断言：
     - `qsoTable` 已立刻存在该条 QSO（UI 已上屏）；
     - `scoreManager` 已发出新分数；
     - `input.hisCall` / `input.exchange` 已清空且收到 `clearInput`（焦点回 `callSign`）；
     - 下一题已抽取并启动预合成（`next audio prepared`）；
     - 状态机仍停留在 `SigningOff`（下一题音频尚未压盖播放）。
   - 调用 `segment.finish()` 后，断言状态机进入 `WaitingCallCopy` 并零延迟命中预合成音频。
2. **S&P `SpSigningOff` 立即上屏不变量**：
   - 第二次 `Enter` 后，在我方 `MyExchangeOnly` **尚未 `finish()`** 时，断言：
     - `qsoTable` 已立刻落库、输入框已清空；
     - `PlayReceivedTu` 已无缝排入播放器 FIFO 队列；
     - 直到两段签字音均 `finish()` 才进入下一台 `SpListeningCq`。
3. **签字途中 `Esc` 与 `dispose()` 零丢 QSO**：
   - `MyTu` 播放途中按 `Esc`：立即停音并推进到 `WaitingCallCopy`，DB 保留该 QSO；
   - `MyTu` 播放途中 `dispose()`：DB 仍完整保留该 QSO。
4. **`F1` / `F8` 播放途中按 `Esc` 不换题不变量**：
   - `MyCq` / `MyNoCopy` 尚未 `finish()` 时按 `Esc`：断言不派发 `EvtRoundReplaced`、当前题保持不变、且循环监听态的 10s 重试定时器重新生效。
5. **`F7` (`AGN`) 零缝隙与 `Esc` 中止不变量**：
   - `MyAgn` 入队后 `PlayRemoteAudio` 立即排队（不等 `MyAgn` 播完）；若加载途中按 `Esc`，过期远程音频被丢弃不播放。

### 5.2 焦点策略全矩阵不变量

1. Run / Pile-up 任意状态按 `;`、`F2`、`F5`、`F7`、`F1`、`F8`、`F4`、`F6` → 零 `MoveFocus(exchange)`。
2. S&P `SpListeningCq` 按 `;`、`F4` → 零 `MoveFocus(exchange)`；按 `Enter` → 产出 `MoveFocus(exchange)`。
3. Run 经 `Enter` 进入 `SendingMyReport` → 播完产出 `MoveFocus(exchange)`（含 `WaitingHisExchange` 脏呼号按 `Enter` 重发）；播报途中按 `Esc` 回退不跳焦。
4. `SendingMyReport` 交叉打断重发（D1）：
   - `Enter` 发起 → 改呼号按 `;` 重发 → 播完**不跳焦**；
   - `;` 发起 → 改呼号按 `Enter` 重发 → 播完**跳焦到 `exchange`**。

### 5.3 静态检查与真机日志验收
- `fvm flutter analyze` 与 `fvm flutter test` 全绿；
- macOS 真机日志复核：
  - `SigningOff` 发生后 `QSO logged` 与 `focus changed (callSign)` 均出现在 `Voice ended` 之前（约 `+10–30 ms`），`EvtRoundReplaced` 出现在 `Voice ended` 之后且命中 `prepared next audio used (queueMs=0)`；
  - 任意状态下按 `;` 全程无非用户主动（非 `Space` / 点击）触发的 `focus changed`。

---

## 6. 已固化产品决策记录（2026-12-10 确认）

延续 `qso_state_machine_redesign.md` 中的 D1–D5，本次新增固化 **D6–D8**：

| 编号 | 决策项 | 已固化结论 | 否决备选 | 落地约束 |
|---|---|---|---|---|
| **D6** | 哪些快捷键允许自动将焦点移到序号框（`exchange`） | **仅 `Enter`（ESM）自动跳焦**；所有手动发射键（Run 的 `;` / `F2` / `F5` 与 S&P 的 `;` / `F4`）一律不动焦点 | 仅取消 `;` 的自动跳焦，保留 Run `F2` 与 S&P `F4` 跳焦 | Run 由 `SendingMyReport.focusOnComplete` 显式声明；S&P 由 `_pounce(autoFocusExchange: ...)` 显式声明 |
| **D7** | Run `WaitingHisExchange` 改呼号后按 `Enter` 重发，播完后是否跳焦 | **自动跳到序号框**（所有 `Enter` 规则统一；想留在呼号框改错可用 `;` / `F5`，或在播报途中按 `Esc` 中断） | 仅首次从呼号阶段按 `Enter` 才跳焦，二次重发留在呼号框 | 凡 `CmdEnter` 创建的 `SendingMyReport` 一律带 `focusOnComplete: QsoFocusTarget.exchange` |
| **D8** | Run 按 `Enter` 发报时焦点跳到序号框的时机 | **保持现状：我方发报播完进入 `WaitingHisExchange` 时再跳**（播报途中留在呼号框，方便及时改错重发） | 按 `Enter` 瞬间立即跳到序号框 | `MoveFocus(exchange)` 仍在 `SendingMyReport → EvtTxCompleted(report)` 转移中产出 |
