# F5（`<his>`）输入部分呼号后响应延迟：根因分析与技术方案

> 状态：已按本文档实施（2026-12-05）。
> 分支：`feat/audio-realism`
> 证据：`debug/ssb-runner-diagnostics-20261205-094348/diagnostic-summary.txt`、`debug/ssb-runner-diagnostics-20261205-094348/logs/latest.log`
> 关联文档：[`f5_his_call_state_matrix.md`](f5_his_call_state_matrix.md)（F5 各状态行为矩阵）、[`function_keys_f1_f12_design.md`](function_keys_f1_f12_design.md)（F1–F12 键位模型）、[`qsoend_hard_freeze_analysis.md`](qsoend_hard_freeze_analysis.md)（快照提交与异步窗口竞态）。

---

## 0. 结论摘要

| # | 问题 / 决策 | 结论 |
|---|---|---|
| 1 | 根本原因 | `ContestRunningManager._onKeyEvent` 无条件 `return false` 未消费 `F5`，导致 `NSEvent` 落回 macOS `FlutterTextInputPlugin`（继承自 `NSTextView`）；系统默认键位将 `F5`（`\UF708`）映射到 `complete:`，当输入框文本命中 `NSSpellChecker` 英文词典补全候选时，AppKit 进入模态事件追踪循环（`NSEventTrackingRunLoopMode`），饿死 Dart 定时任务与 100ms 轮询等待 |
| 2 | 为何含数字呼号不卡顿 | `NSSpellChecker` 对 `OE2`、`K9`、`W5`、`EA1`、`YB1JY` 等含数字字符串返回 0 条候选，`complete:` 立即返回；而 `Y`、`P`、`V`、`EA`、`SN` 等纯字母前缀返回 20 条英文补全候选，必然进入模态追踪循环 |
| 3 | 方案 1（根治：键盘消费 + 输入框防护） | `KeyEventHandler.onKeyEvent` 改为返回 `bool`，对无修饰键的 `F1–F12`（含 Down/Repeat/Up 及暂停态）和无修饰键且未暂停的 `;` 返回 `true`，由 `ContestRunningManager._onKeyEvent` 透传；同时在 QSO 输入框关闭 `autocorrect` / `enableSuggestions` 并在待机态通过焦点 `onKeyEvent` 兜底消费裸 `F1–F12` |
| 4 | 方案 2（架构加固：事件驱动等待 + 竞态与生命周期防护） | `AudioPlayer` 提供事件驱动的 `waitUntilIdle()` 替代 100ms 轮询；`ContestOperationEventHandler` 与 `ContestStateChangeHandler` 的 `_waitUntilResumed()` 改为 `Completer` 替代 50ms 轮询；`_handleHisCall()` 增加发送呼号快照、`hisCallToken` 取消机制（`Esc`/新操作/`STOP` 失效旧等待）及 `ContestOperationEventHandler.dispose()` |
| 5 | 方案 3（可观测性补充） | `KeyEventHandler` 为功能键分发补充 `debug` 级别日志（记录 `key`、`action`、`consumed`），与 `shortcut` 日志口径对齐 |
| 6 | 不改范围 | 不改状态机转移规则（`SingleCallRunStateMachine` / `SearchAndPounceRunStateMachine`）、不改音频混音与 DSP、不改数据库与复盘事件日志格式、不改键位持久化配置 |

---

## 1. 问题与根因

### 1.1 日志实证

在 [`diagnostic-summary.txt`](../../debug/ssb-runner-diagnostics-20261205-094348/diagnostic-summary.txt) 与 [`latest.log`](../../debug/ssb-runner-diagnostics-20261205-094348/logs/latest.log) 中，按下 F5（`event="hisCall"`）后，我方 `<his>` 语音立即开始并在 0.4s–1.2s 内正常播完（`Voice ended event received. Removing handle ...`），但 `SubmitCall` 状态迁移与对方回复语音被推迟了 **0.35s – 4.91s**。

以最近会话（`runId=f9a5d440`）和同批历史记录为例：

| 行号 | 目标呼号 | 输入内容 | `NSSpellChecker` 候选数（本机实测） | `<his>` 播完时间 | `SubmitCall` 触发时间 | **播完后额外停顿** |
|---|---|---|---|---|---|---|
| L15088 | `EA1SA` | `EA` | **20** (`easy/each/eat...`) | `01:12:22.483` | `01:12:27.390` | **4.906 s** |
| L15097 | `EA1SA` | `EA1` | **0** | `01:12:30.827` | `01:12:30.844` | 0.016 s（正常） |
| L16151 | `SN3G` | `SN` | **20** (`snap/snow/...`) | `17:16:16.442` | `17:16:19.198` | **2.757 s** |
| L16490 | `K9ZM` | `K9` | **0** | `17:48:31.555` | `17:48:31.647` | 0.092 s（正常） |
| L16535 | `W5BMO` | `W5` | **0** | `17:48:51.608` | `17:48:51.692` | 0.084 s（正常） |
| L16810 | `YB1JYL` | `Y` | **20** (`You/Yeah/Your...`) | `17:51:23.719` | `17:51:24.878` | **1.159 s** |
| L16824 | `YB1JYL` | `YB1JY` | **0** | `17:51:32.207` | `17:51:32.273` | 0.066 s（正常） |
| L17822 | `PE1FJN` | `P` | **20** (`Please/Probably/Put...`) | `23:58:36.875` | `23:58:39.239` | **2.364 s** |
| L17913 | `VA2WV` | `V` | **20** (`Very/Visit/Voicemail...`) | `01:42:33.222` | `01:42:36.844` | **3.622 s** |
| L17959 | `OE2VEL` | `OE2` | **0** | `01:42:56.753` | `01:42:56.796` | 0.043 s（正常） |
| L18005 | `YH7BAR` | `Y` | **20** (`You/Yeah/Your...`) | `01:43:15.723` | `01:43:20.081` | **4.358 s** |

四项交叉验证进一步锁定机制：

1. **音频层已按时结束**：`YH7BAR`（L18010）记录 `audio segment gap gapMs=4367`（`20.091 - 15.723 = 4.368s`），证明 `AudioPlayer._onSegmentFinished` 已在 `15.723` 执行，`_active` 已清空、`_audioPlayer.isPlaying()` 已为 `false`。
2. **其他 `_waitAudioNotPlaying()` 调用方零异常**：同一时间段内由 `Enter` 触发的 `ReportMyExchange`（18/18，最大 95ms）与 `QsoEnd`（16/16，最大 102ms）全部正常，唯独 `F5` 出现秒级停顿。
3. **停顿期间零日志，用户再次按键立即打断阻塞**：L16782、L16814、L17826 中，用户的 `text edited`（退格/继续输入）紧随 `SubmitCall` 之后仅 **22–67 ms**，证明是用户的下一次按键退出了 AppKit 模态追踪循环，释放了积压的 Dart 定时任务。
4. **`AudioOutputMonitor` 的 2s 周期任务同步被挂起并集中爆发**：全部活跃会话共出现 6 次 `audio output sample was slow`，其中 **5 次**（L16157、L16699、L16785、L17828、L17919）恰好落在卡顿的 `SubmitCall` 之后 **18–52 ms**。

### 1.2 根因链路（macOS AppKit `complete:`）

```mermaid
sequenceDiagram
    participant User as 用户 (焦点在 Call 输入框)
    participant HK as ContestRunningManager._onKeyEvent
    participant Handler as ContestOperationEventHandler
    participant SoLoud as SoLoud 音频线程
    participant AppKit as FlutterTextInputPlugin (NSTextView)

    User->>HK: 按下 F5 (输入框内容 "Y")
    HK->>Handler: 异步投入 OperationEvent.hisCall
    HK-->>AppKit: return false（未消费事件！）
    Handler->>SoLoud: 播放 "Yankee" 并进入 100ms Timer 轮询
    AppKit->>AppKit: StandardKeyBinding: F5 (\UF708) -> complete:
    AppKit->>AppKit: doCommandBySelector: -> -[NSTextView complete:nil]
    AppKit->>AppKit: NSSpellChecker 命中 20 条候选 -> 进入 NSEventTrackingRunLoopMode 模态循环
    SoLoud-->>Handler: Voice ended (_onSegmentFinished 置 _active = null)
    Note over Handler,AppKit: Dart 100ms Timer 与 2s 音频监控被模态循环饿死（0.35s~4.91s）
    User->>AppKit: 退格 / 再次按键 / 移动鼠标
    AppKit-->>Handler: 退出模态循环，恢复普通 RunLoop
    Handler->>Handler: 滞后的 Timer 触发 -> transition(SubmitCall)
```

关键代码与系统事实：

- [`lib/contest_run/new/contest_running_manager.dart#L121-L124`](../../lib/contest_run/new/contest_running_manager.dart)：`_onKeyEvent` 调用 `_keyEventManager.onKeyEvent(event)` 后恒定 `return false`。
- `/System/Library/Frameworks/AppKit.framework/Resources/StandardKeyBinding.dict`：在功能键中，F3/F4/F6/F7 均绑定 `noop:`，**唯独 F5（`\UF708`）绑定 `complete:`**。
- `FlutterMacOS.framework` 二进制确认：`FlutterTextInputPlugin` 继承自 `NSTextView`，且 `-[FlutterTextInputPlugin doCommandBySelector:]` 会对 `[self respondsToSelector:aSelector]` 为真的 selector 直接调用实现，从而触发 `-[NSTextView complete:nil]`。
- Web 端此前已在 [`lib/platform/input/immersive_input_web.dart#L37-L39`](../../lib/platform/input/immersive_input_web.dart) 对 `F1–F12` 调用 `event.preventDefault()` 阻止浏览器默认行为（例如 F5 刷新），但原生端缺少对等的事件消费。

### 1.3 结构性放大因素（`_handleHisCall` 轮询与竞态）

在 [`lib/contest_run/new/contest_operation_event_handler.dart#L363-L383`](../../lib/contest_run/new/contest_operation_event_handler.dart) 与 `#L487-L493` 中：

1. **100ms Timer 轮询**：`_waitAudioNotPlaying()` 使用 `while (_audioPlayer.isPlaying()) { await Future.delayed(100ms); }`，而 `AudioPlayer._onSegmentFinished` 本身已是事件驱动。轮询既引入 0–100ms 随机延迟，又让状态推进完全依赖 Dart `Timer` 唤醒。
2. **输入快照缺失**：`_handleHisCall()` 在 `await _waitAudioNotPlaying()` 之后才读取 `_hisCall`，若用户在 `<his>` 播报期间修改呼号框，提交给状态机的呼号会与实际播出的呼号不一致。
3. **缺少取消与生命周期隔离**：
   - 等待期间按 `Esc`（`_handleCancel` -> `_audioPlayer.resetStream()`）会使 `_audioPlayer.isPlaying()` 立刻变 `false`，反而提前触发 `SubmitCall`，导致“按 Esc 中断发呼后对方依旧响应”。
   - 连续快速按 F5 或在 `<his>` 播放期间按 `Enter` / `F1` / `F7` / `STOP` 时，旧的 `_handleHisCall()` 挂起协程没有失效保护。
   - `ContestOperationEventHandler` 尚未提供 `dispose()`，在 `ContestRunningManager.stop()` 时不会终止其异步等待，也未关闭 `_inputControlStreamController`。

---

## 2. 技术方案

采用**三层全量实施**：根治键盘穿透（方案 1）、事件驱动等待与竞态加固（方案 2）、功能键日志可观测性（方案 3）。

### 2.1 方案 1：消费接管的键盘事件 + 输入框待机兜底

#### 1) `KeyEventHandler.onKeyEvent` 返回 `bool` 消费语义

改动点：[`lib/contest_run/key_event_handler.dart`](../../lib/contest_run/key_event_handler.dart) 与 [`lib/contest_run/new/contest_running_manager.dart`](../../lib/contest_run/new/contest_running_manager.dart)。

定义清晰的按键消费矩阵（`onKeyEvent` 返回 `true` 表示消费、不再传递给 `FlutterTextInputPlugin` 和系统默认行为）：

| 按键分类 | 事件类型 | 修饰键状态 | 暂停态 (`isPaused == true`) | 是否派发业务事件 | **`onKeyEvent` 返回值** | 设计依据 |
|---|---|---|---|---|---|---|
| 功能键 `F1–F12`（含 Spare） | `KeyDownEvent` | 无修饰键 | 否 | 绑定非空且未锁存时派发 | **`true`** | 阻断 macOS F5 `complete:` 及其他功能键系统行为 |
| 功能键 `F1–F12`（含 Spare） | `KeyRepeatEvent` | 无修饰键 | 否 | 否（防风暴） | **`true`** | 防止长按 F5 时重复事件漏给 `NSTextView.complete:` |
| 功能键 `F1–F12`（含 Spare） | `KeyUpEvent` | 无修饰键 | 否 | 否（解除锁存） | **`true`** | 与按下配对消费 |
| 功能键 `F1–F12`（含 Spare） | `KeyDown/Repeat/Up` | 无修饰键 | **是** | 否（记录首条吞键日志） | **`true`** | 暂停时吞键也绝不能落回 macOS 弹出补全窗口 |
| 功能键 `F1–F12` | `KeyUpEvent` | 有修饰键 | 任意 | 否（**仍需解除锁存**） | **`false`** | 避免先按修饰键再松功能键导致 `_isFunctionKeyPressed` 卡死 |
| 功能键 `F1–F12` | `KeyDown/Repeat` | 有修饰键 | 任意 | 否 | **`false`** | 保留系统/桌面组合快捷键 |
| 分号 `;`（含物理键回退） | `KeyDownEvent` | 无修饰键 | 否 | 派发 `hisCallAndMyExchange` | **`true`** | 避免 `;` 字符先落入 `TextField` 再被正则过滤 |
| 分号 `;` | `KeyRepeatEvent` | 无修饰键 | 否 | 否 | **`true`** | 长按不重复派发且不漏字符 |
| 分号 `;` | `KeyDown/Repeat` | 有修饰键或暂停 | 任意 | 否 | **`false`** | 保留修饰组合与暂停态常规行为 |
| `Enter` / `Space` / `Esc` | 任意 | 任意 | 任意 | 沿用现有逻辑 | **`false`** | 保留对话框 `Esc` 关闭、`Enter` 确认、CJK 输入法 `Space/Enter` 上屏提交 |
| 普通字母/数字/退格等 | 任意 | 任意 | 任意 | 否 | **`false`** | 正常流向 `TextField` |

实现细节：
- `ContestRunningManager._onKeyEvent(KeyEvent event)` 改为直接 `return _keyEventManager.onKeyEvent(event);`。
- `_handleFunctionKeyReleased` 在 `KeyUpEvent` 命中 `_actionByKey` 时始终重置 `_isFunctionKeyPressed = false`，无论当下修饰键状态如何；返回值按 `!_hasModifierPressed` 决定。
- 对 `KeyRepeatEvent` 显式增加分支：无修饰键的功能键（以及未暂停时的无修饰键 `;`）不派发业务事件但返回 `true`。

#### 2) QSO 输入框配置与待机态 F5 兜底

改动点：[`lib/ui/main_page/qso_console.dart`](../../lib/ui/main_page/qso_console.dart)。

1. `_QsoField` 的 `TextField`（[`#L722-L731`](../../lib/ui/main_page/qso_console.dart)）显式配置：
   - `autocorrect: false`
   - `enableSuggestions: false`
   呼号和竞赛序号均为非自然语言编码，关闭系统拼写纠错与输入联想符合业务语义。
2. 在 `_QsoInputAreaState` 中为 `_callSignFocusNode` 与 `_exchangeFocusNode` 设置 `onKeyEvent` 回调：
   - 当会话未运行（`ContestRunningManager` 未注册全局监听）但光标停留在 Call / Exchange 输入框时，若收到无修饰键的 `F1–F12`（尤其是 `F5`），返回 `KeyEventResult.handled`。
   - 运行态时，全局 `ServicesBinding.instance.keyboard` 处理器先于 `FocusManager` 执行并消费，两者无冲突；待机态时，则由焦点回调接手兜底，彻底消除“待机态输入框里误按 F5 触发 macOS `complete:` 或系统提示音”的缺口。

---

### 2.2 方案 2：事件驱动音频空闲等待 + `_handleHisCall` 竞态与生命周期加固

#### 1) `AudioPlayer.waitUntilIdle()` 事件驱动接口

改动点：[`lib/audio/audio_player.dart`](../../lib/audio/audio_player.dart)。

- 新增字段 `Completer<void>? _idleCompleter;`。
- 新增公开方法 `Future<void> waitUntilIdle()`：
  - 若 `!isPlaying()`（即 `_active == null && _pending.isEmpty`），直接返回 `Future<void>.value()`。
  - 否则按需初始化 `_idleCompleter ??= Completer<void>()` 并返回其 `future`。
- 新增内部辅助 `_notifyIdleIfNeeded()`：
  - 当 `!isPlaying()` 且 `_idleCompleter != null && !_idleCompleter!.isCompleted` 时，取出并置空 `_idleCompleter`，调用 `completer.complete()`。
- 触发时机：
  - `_onSegmentFinished()` 在 `_pump()` 之后，若 `_active == null`（队列已排空且未暂停），调用 `_notifyIdleIfNeeded()`。
  - `_reset()`（被 `resetStream()`、`stopPlay()`、`startPlay()` 和 `isResetCurrentStream: true` 调用）清空 `_active` 与 `_pending` 后调用 `_notifyIdleIfNeeded()`。
  - `pause()` **不**调用 `_notifyIdleIfNeeded()`：暂停时 `_active` 保持非空，等待方继续挂起；`resume()` 后音频播完（或暂停期间语音已失效被立即推进）再通过 `_onSegmentFinished()` 唤醒。
- 关键语义核对：
  - 当 `addAudioData(pcm, isResetCurrentStream: true)` 被调用时，内部先 `_reset()`（唤醒前一个旧等待者），再同步入队并 `_pump()` 启动新段，函数返回时 `isPlaying()` 已为 `true`。紧随其后调用 `waitUntilIdle()` 会创建新的 `_idleCompleter`，只会等待**本次新段**结束，不会误收到旧段的完成信号。

#### 2) 消除 `_waitUntilResumed()` 50ms 轮询并复用 `waitUntilIdle()`

改动点：[`lib/contest_run/new/contest_operation_event_handler.dart`](../../lib/contest_run/new/contest_operation_event_handler.dart)、[`lib/contest_run/new/contest_state_change_handler.dart`](../../lib/contest_run/new/contest_state_change_handler.dart)。

- 两处 handler 的 `_waitUntilResumed()` 均改为 `Completer<void>? _resumeCompleter`：
  - `pause()` 时若未暂停则置 `_isPaused = true` 并创建 `_resumeCompleter ??= Completer<void>()`；
  - `resume()` 与 `dispose()` 时置 `_isPaused = false`，取出并置空 `_resumeCompleter` 后 `complete()`；
  - `_waitUntilResumed()` 改为 `if (!_disposed && _isPaused) await (_resumeCompleter?.future ?? Future<void>.value());`。
- 两处 handler 的 `_waitAudioNotPlaying()` 均改为事件驱动循环（而非 `Future.delayed(100ms)`）：
  1. `await _waitUntilResumed();`
  2. `while (!_disposed && _audioPlayer.isPlaying()) { await _audioPlayer.waitUntilIdle(); await _waitUntilResumed(); }`
  - 正常播完时在 `_onSegmentFinished` 的同一事件循环微任务中即刻唤醒（延迟从 0–100ms 降至 **< 1ms**，且不再依赖 Dart `Timer`）。
  - 若在唤醒瞬间恰好被外部新插入一段音频或被暂停，`while` 条件与 `_waitUntilResumed()` 保证语义等价且不会提前越过。

#### 3) `_handleHisCall()` 快照、取消令牌与 `dispose()` 生命周期

改动点：[`lib/contest_run/new/contest_operation_event_handler.dart`](../../lib/contest_run/new/contest_operation_event_handler.dart)、[`lib/contest_run/new/contest_running_manager.dart`](../../lib/contest_run/new/contest_running_manager.dart)。

1. **增加 `int _hisCallToken = 0;` 与 `bool _disposed = false;`**：
   - 新增 `_invalidatePendingHisCall()`（递增 `_hisCallToken`）。
   - 在以下时机调用 `_invalidatePendingHisCall()`：
     - 新的 `OperationEvent.hisCall` 到达（替代前一次尚未完成的 F5 等待）；
     - `OperationEvent.cancel`（`Esc` 中断发呼：先失效 token 再 `resetStream()`，避免 `resetStream()` 唤醒旧等待后误发 `SubmitCall`）；
     - `OperationEvent.submit`、`OperationEvent.hisCallAndMyExchange`、`OperationEvent.cq`、`OperationEvent.agn`、`OperationEvent.exch`、`OperationEvent.nil`（操作员已发出新指令，旧的挂起 F5 不应再延迟触发）；
     - `dispose()`（训练停止时彻底取消）。
2. **重排 `_handleHisCall()` 执行流**：
   - **进入等待前**立即捕获：
     - `final sentCall = _hisCall;`
     - 若 `sentCall.isEmpty` 直接返回（避免空输入时无意义等待）；
     - `final token = ++_hisCallToken;`
   - `await _waitAudioNotPlaying();`
   - 唤醒后校验：`if (_disposed || token != _hisCallToken) return;`
   - 按既有状态矩阵（[`f5_his_call_state_matrix.md`](f5_his_call_state_matrix.md)）派发，其中 `WaitingSubmitCall` / `HeRepeatCorrectCallAnswer` 提交快照 `SubmitCall(call: sentCall)`。
   - **保留“等 `<his>` 播完再迁移”的顺序**：精确命中呼号时会进入 `HeAskForExchange`，其音频（`NR.mp3`）使用 `isResetCurrentStream: true`（[`contest_state_change_handler.dart#L319`](../../lib/contest_run/new/contest_state_change_handler.dart)），必须等待我方 `<his>` 播完后再迁移，避免截断我方语音。
3. **补全 `ContestOperationEventHandler.dispose()` 并在 `ContestRunningManager.stop()` 调用**：
   - `dispose()` 置 `_disposed = true`，调用 `_invalidatePendingHisCall()`，释放可能挂起的 `_resumeCompleter`，并关闭 `_inputControlStreamController`。
   - `ContestRunningManager.stop()`（[`contest_running_manager.dart#L277-L284`](../../lib/contest_run/new/contest_running_manager.dart)）在 `_stateMachine.dispose()` 之前调用 `contestOperationEventHandler.dispose()`。
4. **明确 `handleOperationEvent` 的异步返回策略**：
   - `_handleOperationEventBusiness` 中 `case OperationEvent.hisCall:` 保持不阻塞 `handleOperationEvent` 立即返回（使用 `unawaited(_handleHisCall())` 显式标注意图），避免在 `<his>` 播放期间阻断其他快捷键或 UI 响应；并发由 `_hisCallToken` 精确仲裁。

---

### 2.3 方案 3：功能键日志可观测性补充

改动点：[`lib/contest_run/key_event_handler.dart`](../../lib/contest_run/key_event_handler.dart)。

- 在 `_handleFunctionKeyPressed(LogicalKeyboardKey key)` 触发时记录 `debug` 级别日志（`tag: 'key'`）：
  - 消息：`'function key'`
  - 字段：`{'key': key.debugName, 'action': action?.name ?? 'spare', 'consumed': true}`
- 现有 `shortcut` 日志（`Enter`/`Esc`/`;`/`Space`）与 `function key ignored: modifier held` 保持不变。
- 收益：诊断日志可直接区分“键盘按 F5”与“鼠标点击 `<his>` 按钮”，并直接确认消费标记。

---

### 2.4 边界与失败场景矩阵

| 场景 | 预期行为 |
|---|---|
| macOS 在 Call 框输入 `Y`/`P`/`V`/`EA`/`SN` 等英文词典前缀并按 F5 | F5 被消费（返回 `true`），不触发 `NSTextView.complete:`；`<his>` 播完后事件驱动立即触发 `SubmitCall`（< 20ms） |
| macOS 长按 F5 不放 | `KeyDown` 触发一次且返回 `true`；后续 `KeyRepeat` 与 `KeyUp` 均返回 `true`，不重发、不弹窗 |
| 暂停态按 F5 | 不触发音频与状态迁移，但返回 `true` 吞掉按键，不触发 macOS 补全 |
| 暂停态按 `Cmd+Q` / `Cmd+W` | 有修饰键，返回 `false`，系统正常响应 |
| 待机态（未点击 RUN）光标在 Call 框内按 F5 | 焦点 `onKeyEvent` 拦截裸 `F1–F12` 返回 `handled`，不触发 macOS 补全 |
| `<his>` 播放期间修改 Call 框内容 | `SubmitCall` 使用按下 F5 时的快照 `sentCall`，与已播出语音一致 |
| `<his>` 播放期间按 `Esc` 取消 | `_hisCallToken` 失效 + `resetStream()` 停止播放，不再触发 `SubmitCall` |
| `<his>` 播放期间快速连按两次 F5 | 第一次挂起的 `_handleHisCall` 因 token 失效退出，仅第二次播完后触发一次 `SubmitCall` |
| `<his>` 播放期间按 `Enter` 提交 | `_hisCallToken` 失效，`Enter` 正常推进到 `ReportMyExchange`，旧 F5 不会事后干扰 |
| `<his>` 播放期间点击暂停再恢复 | `waitUntilIdle()` 与 `_waitUntilResumed()` 共同挂起；恢复后播完立即触发 `SubmitCall` |
| `<his>` 播放期间点击 `STOP` | `contestOperationEventHandler.dispose()` 置 `_disposed = true` 并释放等待，不向已销毁状态机发事件 |
| 弹出对话框时按 `Esc` / `Enter` | 返回 `false`，对话框正常关闭/确认 |
| 开启中文/日文输入法时按 `Space` / `Enter` | 返回 `false`，IME 正常上屏，不破坏既有兼容逻辑 |
| Web 端按 F5 | `immersive_input_web.dart` 的 `preventDefault()` 与 `KeyEventHandler` 返回 `true` 协同工作，行为无回归 |

---

## 3. 测试与验证方案

### 3.1 自动化测试

| 测试文件 | 新增 / 更新用例 | 关键断言 |
|---|---|---|
| [`test/key_event_handler_test.dart`](../../test/key_event_handler_test.dart) | 消费返回值矩阵测试 | 裸 `F1–F12`（含 Spare）的 `KeyDown`/`KeyRepeat`/`KeyUp` 返回 `true`；暂停态裸 `F5` 返回 `true` 且不派发；带修饰键 `F5` 返回 `false`；先按修饰键再松 `F5` 仍解除锁存；裸 `;` 的 `KeyDown`/`KeyRepeat` 返回 `true`；`Enter`/`Space`/`Esc` 及普通字母返回 `false` |
| [`test/function_keys_test.dart`](../../test/function_keys_test.dart) | `ServicesBinding.instance.keyboard` 集成断言 | 将测试 harness 中 `onKeyEvent` 改为透传 `handler.onKeyEvent(event)`；验证通过 `HardwareKeyboard.instance.handleKeyEvent` 派发 `F5` 时返回 `true`（已消费），且不影响既有修饰键与焦点保留用例 |
| [`test/audio/audio_player_test.dart`](../../test/audio/audio_player_test.dart) | `waitUntilIdle()` 行为用例 | 空闲时立即完成；播放期间挂起并在段结束后立即完成（无需推进 100ms 假时钟）；连续排队两段时仅在第二段完成后才完成；`pause()` 期间不完成、`resume()` 播完后完成；`resetStream()` 与 `stopPlay()` 时立即完成；`addAudioData(isResetCurrentStream: true)` 后新调用的 `waitUntilIdle()` 不会被旧段重置提前完成 |
| [`test/contest_state_change_handler_test.dart`](../../test/contest_state_change_handler_test.dart) | `ContestOperationEventHandler` F5 竞态与取消回归 | ① `<his>` 播完后立即触发 `SubmitCall`（无 100ms 轮询等待）；② 播报期间修改输入框仍提交快照呼号；③ 播报期间按 `Esc` 取消不触发 `SubmitCall`；④ 播报期间按 `Enter` 或连按 F5 不重复/错乱触发；⑤ `pause()` 期间不推进、`resume()` 播完后推进；⑥ `dispose()` 后不触发状态迁移 |
| [`test/ui/qso_console_test.dart`](../../test/ui/qso_console_test.dart) | 输入框属性与待机态 F5 拦截 | Call/Exchange `TextField` 的 `autocorrect == false` 且 `enableSuggestions == false`；待机态焦点在输入框时按裸 `F5` 被焦点回调消费（`KeyEventResult.handled`） |

### 3.2 静态检查与全量回归

```bash
fvm flutter analyze
fvm flutter test
```

### 3.3 macOS 真机回归验收

在当前 macOS 环境启动 Debug / Release 构建，进入 Pile-up 模式：

1. 分别输入命中英文词典补全的纯字母前缀（`Y`、`P`、`V`、`EA`、`SN`）和含数字前缀（`OE2`、`K9`），在上一轮音频播完静默后按 `F5`，**不触碰鼠标和其他键**。
2. 验收日志（`latest.log`）：
   - 可见 `DEBUG key msg="function key" key="F5" action="hisCall" consumed=true`；
   - `Removing handle ...` 到 `onTransition: ... event=SubmitCall` 的间隔稳定 **< 20ms**（目标接近 0–5ms）；
   - 不再出现紧随 `SubmitCall` 之后爆发的 `audio output sample was slow` 告警。
3. 验证 `<his>` 播报中按 `Esc` 立刻静音且对方不响应；待机态在 Call 框输入 `Y` 按 `F5` 无补全弹窗/卡顿；`Cmd+Q` 退出与弹窗 `Esc` 关闭均正常。

---

## 4. 改动文件清单与实施顺序

### 4.1 改动文件清单

| 文件 | 改动摘要 |
|---|---|
| `lib/contest_run/key_event_handler.dart` | `onKeyEvent` 改为返回 `bool`；补充 `KeyRepeatEvent` 消费与功能键 `debug` 日志 |
| `lib/contest_run/new/contest_running_manager.dart` | `_onKeyEvent` 透传 `_keyEventManager.onKeyEvent(event)`；`stop()` 调用 `contestOperationEventHandler.dispose()` |
| `lib/ui/main_page/qso_console.dart` | `_QsoField` 关闭 `autocorrect`/`enableSuggestions`；为 Call/Exchange `FocusNode` 增加待机态裸 `F1–F12` 消费兜底 |
| `lib/audio/audio_player.dart` | 新增事件驱动 `waitUntilIdle()` 及 `_notifyIdleIfNeeded()` |
| `lib/contest_run/new/contest_operation_event_handler.dart` | 改用 `waitUntilIdle()` 与 `Completer` 恢复等待；`_handleHisCall()` 增加 `sentCall` 快照与 `_hisCallToken` 取消保护；补全 `dispose()` |
| `lib/contest_run/new/contest_state_change_handler.dart` | `_waitAudioNotPlaying()` 与 `_waitUntilResumed()` 改用 `waitUntilIdle()` 与 `Completer`（消除轮询） |
| `test/key_event_handler_test.dart` | 补充按键消费返回值矩阵测试 |
| `test/function_keys_test.dart` | 补充全局键盘监听消费 `F5` 的集成断言 |
| `test/audio/audio_player_test.dart` | 补充 `waitUntilIdle()` 生命周期与暂停/重置单测 |
| `test/contest_state_change_handler_test.dart` | 补充 `_handleHisCall` 快照、取消、并发、暂停与 `dispose` 单测 |
| `test/ui/qso_console_test.dart` | 补充输入框属性与待机态 F5 消费单测 |
| `docs/design/f5_his_call_response_delay_design.md` | 本文档 |

### 4.2 实施顺序

1. **步骤 1（根治）**：`KeyEventHandler` + `ContestRunningManager` 按键消费与功能键日志 + `QsoConsole` 输入框兜底。
2. **步骤 2（架构加固）**：`AudioPlayer.waitUntilIdle()` + `ContestOperationEventHandler` / `ContestStateChangeHandler` 事件驱动等待、快照、取消令牌与 `dispose()`。
3. **步骤 3（测试与验证）**：补齐全部单元测试与 Widget 测试，执行 `fvm flutter analyze` 与 `fvm flutter test`，随后在 macOS 真机回归验证日志耗时。
