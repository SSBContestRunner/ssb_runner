# QSO 键盘录入修复执行方案

> 2026-12-17 · 基线 `main` / `bea0e9a` / 0.4.0+400004 · 已在实现分支实施（C2 平台手动核对待执行）
>
> 本文只交付方案。下列复选框用于后续实现 PR。先完成 A（空格），再完成 B（回车），最后按 C 验收。每一步先运行对应的失败用例，再改生产代码，记录变绿的测试名。

**验收目标**　两框有内容时，按十次空格仍保留文本和光标。叠呼中按回车未命中时，己方照读提交的呼号，例如 DK2KK，全程不提示命中与否。呼号播完再等 500 ms，重播原始整组。连续按同一输入不能打断己方呼号或推迟重播。正确选台、发送、签字和计分保持原样。

## 1. 复现依据与边界

Windows x64 原生版诊断包 `ssb-runner-diagnostics-20261217-201239` 中混有 0.3.0 日志。只统计 `logs/latest.log` 第 660 行开始的最后一次启动。124 条 `CmdEnter` 中，44 条进入发送报告，43 条进入签字，37 条停留在等待抄收并安排延迟重播。日志没有逐键记录，不能据此排除未到达状态机的其他按键，也无法还原空格按下时的选区。原始诊断包无需入库。

| 用例 | 独立构造方式 | 当前行为及证据 |
|---|---|---|
| E1，四台零命中 | CQ-WPX 高级叠呼，第 17 题，依次放入 DO2SBS / 1758、SQ9MDF / 1390、DV9KAY / 2478、KD4JMV / 769，首台为主台。交换框留空，提交 DK2FK 三次，再改成 DK2KK 提交 33 次 | 第 1003、1041–1086 行。36 次均产生 `DelayedRemoteAudio` 和 `UpdateRetryTimer`，其中 22 个相邻间隔小于 500 ms。北京时间 19:57:56.372 至 19:57:57.303 的五次提交可简化为 0、363、558、768、931 ms |
| E2，同题恢复 | 另起一题，完整列表 OO4P / 1104、K4JH / 442、P3Z / 1622、K8LS / 1782。先提交 KK3K，再用默认 F5 发 S，输入 K8LS 回车，收到交换后输入 1782 回车 | 第 1480、1490–1503 行。零命中后仍能选台、发报告、跳焦并记录一次 QSO |
| S1，带文本切换 | Windows 英文键盘，运行中输入 K1ABC，空格，输入 123，空格，再按空格。继续往返 | 根据 Flutter 3.50.2 源码推导的复现步骤，需 Windows 实机验证。重新聚焦时可能整段选中，下一次空格会替换选区，过滤器再移除空格 |

**根因**

- [键盘入口](../../lib/contest_run/key_event_handler.dart) 收到 Space 后异步通知两级事件流，最终由 [QSO 控制台](../../lib/ui/main_page/qso_console.dart) 在帧末请求焦点。该键的处理结果仍为 `false`，长按重复事件也会放行。桌面和 Web 的单行 `EditableText` 默认启用 `selectAllOnFocus`。Windows 引擎在未处理的字符到达后调用 `TextInputModel::AddText`，先删除选区再插入。此时 `FilteringTextInputFormatter.allow` 只能过滤替换后的新串。切框路径本身没有调用 `clear()`。
- [选台状态机](../../lib/contest_run/state_machine/single_call/single_call_run_state_machine.dart) 在多台零命中时按设计保留输入、恢复整组，不发己方报告。[副作用执行器](../../lib/contest_run/new/contest_state_change_handler.dart) 每次执行 `_scheduleDelayedReplay` 都先取消旧请求。每隔 150 ms 按一次，重播会一直等到最后一次按键后 500 ms。零命中本身是有效操作，不得发出 `NotifyIgnoredShortcut`。

### 同一题、同一输入的音频对照

最后一次启动中，37 次未命中 Enter（DK2FK × 3、DK2KK × 33、KK3K × 1）的副作用全部是 `[DelayedRemoteAudio, UpdateRetryTimer]`。另外有 32 次 `txKind=hisCall` 的发射完成后安排整组重播。以下用同一题的 DK2KK 对比两条路径，时间均为北京时间。

| 日志行 | 时间 | 命令或事件 | 可确认的行为 |
|---|---|---|---|
| 1082 | 19:58:21.766 | `CmdEnter` | 只有延迟重播和重试计时，没有 `PlayMyAudio` |
| 1083 | 19:58:23.483 | `CmdSendHisCall`（默认 F5，也可通过操作按钮触发） | 请求 `PlayMyAudio`，输入 DK2KK |
| 1084 | 19:58:25.314 | `EvtTxCompleted` | `txKind=hisCall`、`sentCall=DK2KK`，此时才安排延迟重播 |
| 1085 | 19:58:25.841 | `audio segment gap` | 约 527 ms 后出现 114488 字节的音频段 |
| 1086–1087 | 19:58:29.188、29.716 | 再次 `CmdEnter` | 仍未请求己方语音。约 527 ms 后出现相同字节数的音频段 |

[整组播放选择](../../lib/contest_run/state_machine/single_call/single_call_run_state_machine.dart) 使用 `_waitingPlayType` 读取原始 `pileupCallsigns`。所以这里的 `DelayedRemoteAudio` 指向当轮四台，不能代替用户输入的 DK2KK。[播放器](../../lib/audio/audio_player.dart) 的间隔日志只提供时序与大小，无法证明片段内容或扬声器实际出声。诊断包没有现场录音，也没有弹出未命中提示的证据。

**全难度约束**　未命中不能告知用户匹配结果。禁止新增弹窗、Toast、文字、边框变色、闪烁、震动、提示音、读屏播报或答案提示。不新增本地化键。保留既有正常阶段信息与无关告警，诊断只写入开发日志。

**设计约束**　本文修订[选台设计 §3.1–3.3](pileup_caller_matching_design.md) 中多台零命中 Enter 的实发内容、计时起点和重复提交规则。保留[签字与焦点设计](qso_signoff_immediate_log_and_focus_design.md)。不得放宽匹配、选默认主台、展示候选答案、伪造发射、调整分数、改数据库或修改音频素材。不得给所有 Enter 加固定防抖，第二次合法提交可能已经处在另一阶段。

## 2. 实施准备

- [x] 按 [AGENTS.md](../../AGENTS.md) 从最新 `origin/main` 建独立工作树。以下命令都在实现工作树中运行。确认分支非 `main`，并记下基线 SHA。如果行号移动，按本文给出的类名和方法名定位。
- [x] 按[开发指引](../development.zh-CN.md) 准备 SDK 和子模块。先跑基线。若缺少资源或 SDK，先解决环境问题，勿将编译失败计作功能用例失败。

```bash
git rev-parse --show-toplevel
git branch --show-current
git status --short --branch
git submodule update --init --recursive
fvm install
fvm flutter pub get
fvm flutter test test/key_event_handler_test.dart test/contest_input_handler_test.dart test/ui/qso_console_phase_test.dart test/contest_state_change_handler_test.dart
```

## A. 让空格只移动焦点

### A1. 先用真实按键锁定缺陷

- [x] 在 [qso_console_phase_test.dart](../../test/ui/qso_console_phase_test.dart) 复用 `_Harness`。当前 `_ConsoleManager.pushRunning` 只改布尔值。为假对象实现 `sessionPhase` 和 `sessionPhaseStream`，提供可推送的四阶段，启动时同步切到 `running`，结束回到 `idle`，清理时关闭流。使用 `TargetPlatformVariant.only(TargetPlatform.windows)`，再覆盖 macOS 和 Linux。
- [x] 用 `tester.sendKeyDownEvent`、`sendKeyRepeatEvent`、`sendKeyUpEvent` 替换原来直接调用 `onSwitchCallsignAndExchange()` 的测试。参考 [function_keys_test.dart](../../test/function_keys_test.dart) 在独立用例里安装真实全局 `KeyEventHandler.onKeyEvent`，退出时移除同一个回调。假运行管理器本身不会安装全局处理器。
- [x] 分别预填 `call-field` 为 K1ABC、`received-exchange-field` 为 123，显式把光标放在偏移 2 和 1。确保初始焦点在呼号框。每次按下后 `pump` 让焦点生效，逐次断言下表。比较 `TextEditingController` 和 `harness.inputHandler.hisCall/exchange` 两层值。只断言 `hasFocus` 会漏掉数据丢失。

| 操作 | 必须观察到的结果 |
|---|---|
| 裸 Space Down，随后 10 个 Repeat，再 Up | Down 和每次 Repeat 的框架返回值为 true。只切到序号一次，Up 无动作，两框都未增加字符 |
| 再按一次，接着完整往返五次 | 两框每次都保留 K1ABC 和 123。回来时光标分别在 2 和 1，均为折叠选区。切换不触发手工编辑回调 |
| 人工全选呼号后按空格，再切回来 | 切出时文本完整，切回后选区折叠到原 extent。手工选择后直接输入普通字符仍正常替换选区 |
| 呼号框为空、达到长度上限、序号以 0 开头 | 分别保留原串，光标不越界。只读 RST 和我方交换框从不获得焦点 |
| 按钮、弹窗或其他输入框获得焦点 | QSO 不切框、不夺焦，按钮的空格激活仍有效 |
| 暂停、恢复倒计时、待机、修饰键组合、有效 IME 组合区 | 不发切换命令。暂停期间文本不变，输入法可用空格选词。恢复后第一下正常 |

单独验证“重新聚焦不全选”和“按键被消费”。Widget 测试不会自动生成 Windows 的 `WM_CHAR`，必须保留 C2 的原生验证。用 `tester.enterText` 模拟初始输入即可，不能用它证明按键被消费。

### A2. 在有焦点的输入框同步处理 Space

- [x] 修改 [qso_console.dart](../../lib/ui/main_page/qso_console.dart) 的 `_QsoField._buildTextField`，给两个可编辑框传 `selectAllOnFocus: false`。用 `focusable` 区分只读展示框，暂停引起的临时 `locked` 不改变策略。保留文本选择、鼠标定位、复制粘贴和所有 formatter。
- [x] 将两个 `FocusNode` 改为可绑定实例方法的 `late final`，共用 `_onQsoFieldKey`。首先保留 `_consumeBareFunctionKey` 的处理结果。其余按键按以下顺序处理，必须在回调返回前作出消费决定。

```text
非 Space 或当前 node 没有主焦点                         → ignored
实时 sessionPhase 非 running，或输入仍锁定              → ignored
Shift / Ctrl / Alt / Meta 任意按下                     → ignored
当前 controller 有有效且非折叠的 composing 区域          → ignored
KeyRepeatEvent                                        → handled，不切框
KeyDownEvent                                          → 切到另一个编辑框，返回 handled
其他事件                                               → ignored
```

- [x] 用 `value.isComposingRangeValid && !value.composing.isCollapsed` 判断输入法状态。按键来源取实际拥有主焦点的节点。目标框的选区有效且未越界时保留 `extentOffset`，否则取 `text.length`。只对目标设置 `TextSelection.collapsed`，不要给 `controller.text` 重新赋值。不要在每次获得焦点时强制移动光标，也不要改写有效组合区。
- [x] 手动切换在按键回调内直接请求目标节点焦点，更新 `_activeField`。将 `_focusField` 中请求后的 DOM 验证提为共用方法。保留自动 `fillRst`、`clearInput` 的帧后请求和 Web 的焦点修复。给延迟请求及 `_forceReattach` 增加递增请求号，新请求、暂停、结束、销毁或用户另选焦点时旧回调失效。在每个帧回调里先核对 `mounted`、请求号和目标，避免上一帧把焦点抢回去。区分主动 `unfocus()` 和真的转去其他控件，不能中断自身的重新附着。
- [x] 保留 `_uppercaseOnBlur`、`_onCallChanged` 和 `_onExchangeChanged` 的同步。已提交且规范化的文本在切换时不得触发 `onInputChanged`，否则会误取消待重播。

### A3. 删除第二条 Space 通路

| 文件 | 具体修改 |
|---|---|
| [key_event_handler.dart](../../lib/contest_run/key_event_handler.dart) | 移除 Space 的全局派发、`InputAreaEvent`、`_inputAreaEventController` 和 getter。保留操作事件流、F 键、Esc 和分号 |
| [contest_running_manager.dart](../../lib/contest_run/new/contest_running_manager.dart) | 仅移除 `_setupKeyboardListener` 中的 `inputAreaEventStream.listen`。全局注册与停止时移除仍需成对 |
| [contest_input_handler.dart](../../lib/contest_run/new/contest_input_handler.dart) | 删除 `switchCallsignAndExchange` 常量及 `onSwitchCallsignAndExchange`，保留广播流、自动跳焦、清空和编辑通知 |
| [qso_console.dart](../../lib/ui/main_page/qso_console.dart) | 删除旧切换映射及旧方法，清理过时注释。手动切换只有 A2 一个入口 |
| [key_event_handler_test.dart](../../test/key_event_handler_test.dart) | 移除旧输入流断言，单独断言全局处理器对 Space 不派发操作且返回 false。真正的消费由 A1 的焦点树测试证明 |
| [contest_input_handler_test.dart](../../test/contest_input_handler_test.dart) | 第二次订阅后调用 `clear()`、`requestFocusExchange()`，期望 `[clearInput, fillRst]`，保留旧订阅已静默的断言 |

- [x] 下方检索应无结果。测试全部通过后再进入 B。不得在全局监听器和输入框各切换一次。

```bash
rg -n 'InputAreaEvent|inputAreaEventStream|[sS]witchCallsignAndExchange' lib test
fvm flutter test test/key_event_handler_test.dart test/function_keys_test.dart test/contest_input_handler_test.dart test/ui/qso_console_phase_test.dart test/ui/qso_console_test.dart test/upper_case_formatter_test.dart
```

## B. 回车未命中时照读输入，再恢复整组叠呼

**播放顺序**　仅在多台叠呼的等待抄收或重报呼号阶段，非空 Enter 判定零命中时执行以下流程。保留用户输入中的字母、数字、斜杠和片段，按现有呼号语音规则读出收到的快照。不自动补全，不替换为正确答案，不追加 59 或己方序号，不让任意一台单独应答。

```text
CmdEnter(input.call = DK2KK) → 匹配一次 → 保留同一题和全部输入
    → 己方 MyHisCall(DK2KK) → 播放完成 → 等待 500 ms
    → 重播 DO2SBS、SQ9MDF、DV9KAY、KD4JMV 的原始整组混音
    → 继续等待抄收
```

500 ms 以己方语音播放结束为零点。禁止从按键、判定、合成结束或入队时开始计时。当前 `_playMyAudio` 在入队后返回，不能靠顺序执行 `PlayMyAudio` 和 `DelayedRemoteAudio` 来保证播放顺序。

### B1. 先固定行为矩阵

- [x] 在 [状态机边界测试](../../test/contest_run/single_call_run_state_machine_edges_test.dart) 增加 E1、E2 两组固定数据。直接构造初始状态和事件，不依赖随机种子。E1 分别从 `WaitingCallCopy` 和 `HeRepeatingCall` 测试，E2 从 `WaitingCallCopy` 开始按表中顺序推进。使用真实匹配器，不在 UI 重算。
- [x] 在 [副作用测试](../../test/contest_state_change_handler_test.dart) 复用 `_rig`、`_waitingCallCopy`、`_ManualTimerScheduler` 和 `_PileupPieceLoader`。其中 `W9QQ` 是零命中，`ZB` 唯一对应 2M0NZB。用 `rig.input.onCallEdit('W9QQ')` 初始化一次，再连续调用 `rig.operationHandler.handleOperationEvent(OperationEvent.submit)`。不要用 `rig.submit` 模拟连按，该辅助方法每次会重新编辑两框。
- [x] 将旧测试 `a resubmit before the boundary replaces the pending request` 拆为“内容未动”和“内容已变”两例。每次操作后 `await pumpEventQueue()`。使用手动时钟推进相邻事件的时间差，禁止用真实 sleep 掩盖竞态。

| 编号 | 输入与时序 | 期望断言 |
|---|---|---|
| B01 | E1 任一错呼号按 Enter | 回到完整 `WaitingCallCopy`，清空候选子集。己方只播一次输入的呼号。无报告、单台回复、提示、移焦、清空或记分，保留原题、口音、列表和草稿 |
| B02 | 己方还在播放时推进 2 秒，随后显式完成播放 | 完成前无重播计时器、无对方加载。完成后第 499 ms 仍未加载，再走 1 ms 才开始加载四台各一次 |
| B03 | 播完后第 499 ms 编辑为另一错呼号并提交 | 旧重播失效，新呼号原样播出。新一轮 500 ms 从新呼号播完起算。编辑后改回原值也视为新请求 |
| B04 | 只修改序号、改为 ZB 并提交、Esc、AGN、换题、暂停、停止 | 分别在己方合成中、播放中和播完后第 499 ms 测试。旧请求不能新增播放或重置新音频。ZB 正常发送，AGN 能主动重播，恢复后不补播旧整组 |
| B05 | 到期时用 `Completer` 卡住 `loadCallsignPieces`，加载期间按相同 Enter | 原请求继续，无第二次己方发射或整组合成。放行后只入队一次。整组入队后再独立提交允许新发射 |
| B06 | 如 B05，加载中编辑或换题，建立新请求后释放旧加载 | 旧 PCM 不入队、不重置当前流、不重开旧计时器、不清除新请求。核对播放器段数和调用顺序，不能只数 loader 次数 |
| B07 | 同一题改用分号、F2、F5，或改成多台歧义、空提交 | 保持各阶段原规则。F5 只读一次输入并在有效完成后选台。空提交不发己方呼号，歧义仍只播子集 |
| B08 | E2、单台 Run、S&P、报告中改呼号重发、签字时重复提交 | E2 先照读 KK3K，随后按原规则选中 K8LS 并只记录一次 1782。保留正常发送与自动焦点时机 |
| B09 | 待重播时只按 Space 往返，没有文字编辑 | 请求不推迟、不取消，草稿不变。另测真正编辑后取消 |
| B10 | 按 E1 五个时刻连按，保持己方语音未结束。播完后 150、300、499 ms 再按 | 只读一次 DK2KK，不打断、不重置。首次播放结束后 500 ms 开始整组加载 |
| B11 | 合成己方片段失败、返回空 PCM，或整组加载异常 | 不伪造成功发射，不向用户提示匹配结果。释放请求、恢复空闲计时，下一次 Enter 可重试 |

- [x] 在测试中复用 F5 的 `_ControllableAudioEngine`、`AudioPlayer.startPlay()` 和 `engine.segments.single.finish()`。扩展 `_PileupPieceLoader`，让 `loadAudio` 记录己方 `CallsignPayload` 并像 `_FixedPcmAudioLoader` 一样返回非空 PCM，`loadCallsignPieces` 记录每台呼号和口音。原来的空字节会被播放器直接丢弃。需要验证整组入队时也给每台提供有效非空片段。将原测试中从提交直接推进 500 ms 的步骤改为先显式完成己方语音，再开始计时。退出时停止播放器并释放 rig。
- [x] 修订状态机边界测试中 `a submission that matches nobody`、`a legacy pile-up`、`Y, Q and a long wrong copy` 三处断言。保留不向主台发报告的约束，改查 B3 的组合副作用、输入快照和内含的整组重播。保留 F5、分号和 F2 的独立测试。

### B2. 明确 Enter 入口与输入法边界

- [x] 在 [KeyEventHandler](../../lib/contest_run/key_event_handler.dart) 将 `LogicalKeyboardKey.enter`、`LogicalKeyboardKey.numpadEnter` 放进同一个逻辑键判断，只保留一个 `OperationEvent.submit` 派发点。小键盘兼容属于预防性修复，日志未证明该键失效。不增加物理键兜底，不在 `TextField.onSubmitted` 再提交一遍。
- [x] 保留全局 Enter 原有适用范围。为处理器注入可选的同步 `isQsoComposing` 查询，在 [ContestRunningManager](../../lib/contest_run/new/contest_running_manager.dart) 通过 `ContestInputHandler` 接通控制台。用注册方法返回注销回调，沿用控制台 DOM watch 的身份校验方式。只读当前有主焦点框的 composing 状态，未挂载时返回 false。不要将 `FocusNode` 或控制器保存在业务层。
- [x] 无修饰键、运行中且没有输入法选词时，两个逻辑键的 Down 都只派发一次并返回 true，Repeat 消费且不派发，Up 不派发。暂停和倒计时沿用现有门禁，组合键和选词交回原有处理链。原测试中“裸 Enter 返回 false”的断言随之更新。保留普通字符、Esc、F 键和分号断言。按键消费只阻断平台文本回退，不能用它推断其他 Flutter 回调不会运行。
- [x] 用 [键盘测试](../../test/key_event_handler_test.dart) 验证两个逻辑键的 Down/Repeat/Up、修饰键、暂停和选词。用 [操作队列测试](../../test/contest_run/contest_operation_event_handler_test.dart) 确认每次合法提交只产生一个 `CmdEnter`，快速两次独立 Down/Up 仍产生两次命令。不要改变串行命令队列和交换号查询顺序。

### B3. 只合并同一题、同一草稿的未命中 Enter

- [x] 在 [ContestInputHandler](../../lib/contest_run/new/contest_input_handler.dart) 加只读 `editRevision`，两框实际文字变化或 `clear()` 时递增。相同文字的重复通知不递增、不取消重播。手动编辑保持原有 `onInputChanged` 通知，程序清空保持原有清空语义。
- [x] 在 [qso_effect.dart](../../lib/contest_run/state_machine/single_call/qso_effect.dart) 给 `InputSnapshot` 增加 `editRevision`（默认 0 兼容手工构造）。[ContestOperationEventHandler](../../lib/contest_run/new/contest_operation_event_handler.dart) 在 `await _myExchange()` 前与呼号、交换一起捕获。新增单一副作用 `SendUnmatchedCallThenReplay`，携带此快照和 `DelayedRemoteAudio replay`。己方语音规格直接从快照构造 `MyHisCall(call: input.call)`，不要保存第二份可变呼号。
- [x] 在 `_submitFromWaitingCallCopy` 与 `_submitFromRepeating` 的多台 `PileupMatchNone` 分支，仅 `operation == 'enter'` 进入新路径。前者用 `state.withNarrowedCallsigns(null)`，后者用 `_waitingFromRepeating(state)` 恢复完整等待态。用 `_delayedReplayWaitingCallCopy(restored)` 构造内含的整组重播，返回仅含新副作用的列表。记录一次 `contest.match`，动作名 `sendInputThenReplayAll`。保留其他操作的 `_replayWholeGroupAfterPause`。
- [x] 在 [ContestStateChangeHandler](../../lib/contest_run/new/contest_state_change_handler.dart) 保存当前请求的值键 `(_roundGeneration, editRevision, call, exchange)`。沿用 `_delayedReplayRequest` 标记本次请求，`_txGeneration` 保护己方播放。不要用 Timer 是否存在代替请求有效性。
- [x] 在 `runEffects` 顶部原有自动取消逻辑之前同步处理只有一个新副作用的列表，先比较再取消。给 `_runEffect` 的穷尽 switch 增加该类型，沿用 `PlayMyAudio` 的分派模式。测试约束该副作用单独出现。其他批次照旧执行，保留签字强制副作用。

| 阶段 | 实现动作 |
|---|---|
| 受理 | 已暂停、销毁或快照版本失效则丢弃。值键相同且仍有效则直接返回，涵盖合成、播放、停顿和整组加载。不同请求先取消旧请求，再登记新键、编号和轮次。暂时取消 10 秒空闲重试，防止覆盖己方语音 |
| 己方语音 | 复用 `_composeMyAudio(MyHisCall(...))` 和己方入队逻辑，抽取共用方法。调用 `addAudioData` 前核对请求、轮次、发射代次及暂停和销毁状态。区分真正入队、过期、失败和空数据。保持 `isMyAudio: true`。不要向状态机派发 F5 的完成事件，否则会二次匹配 |
| 播放结束 | 在命令队列之外等待 `_waitAudioNotPlaying()`，重新核对有效性。不得阻塞后续 Esc 或新提交。有效时启动一次 500 ms 计时器，不叠加报告的 `postDelay` |
| 整组重播 | 将 `_scheduleDelayedReplay` 拆成“取消并建立请求”和“为既有请求启动计时器”。新路径只调用后半段，避免取消自己。复用 `_playDelayedReplay`、`usePrepared: false` 和入队前 `isStillValid`，沿用原始列表和口音。成功或加载失败后仅由仍有效的请求释放键、恢复 10 秒重试 |
| 中途取消 | 在 `_cancelDelayedReplay` 统一失效编号、取消计时器、清键。编辑不改写已入队的己方语音，取消其后续重播。Esc 仍停止播放。编辑和暂停取消了本来需要重试的请求时，分别恢复空闲计时、标记恢复训练后再计时。其他命令由新批次接管计时，不能让旧 finally 覆盖新决策 |

- [x] 保留 F5 等原路径的计时和 `_retryArmed` 逻辑。新路径暂停空闲计时后，不能依赖 `_playDelayedReplay` 现有的 `if (!_retryArmed) return` 自动恢复。给新路径单独设置有效请求的收尾逻辑，并保证只恢复一次。空 PCM 或异常时写诊断、释放请求并恢复计时。
- [x] 在开发日志记录 `accepted / coalesced / callQueued / callFinished / scheduled / loading / cancelled / finished`、轮次、请求号和取消原因。区分己方排队、实际播放完成和整组开始加载。复用已有输入快照日志，不新增原始键盘记录。

### B4. 验证界面不透露匹配结果

- [x] 在 [qso_console_test.dart](../../test/ui/qso_console_test.dart) 使用 `withToastOverlay: true` 和 `_PhaseContestManager(initial: ContestSessionPhase.running, …)`，接入真实未命中路径。分别检查初级、标准和高级。记录提交前的呼号框样式、焦点、两框文本和常规阶段信息。提交后、播放期间、等待重播及重播后分别检查，无新增提示组件、错误样式或语义公告，输入与焦点不变。
- [x] 状态机测试断言没有 `NotifyIgnoredShortcut`，操作处理器返回已处理。不得利用 `ignoredShortcutStream` 或 `inputControlStream` 传递匹配结果。保留已有分号无效操作提示测试，防止误删其他提示。

```bash
fvm flutter test test/key_event_handler_test.dart test/contest_input_handler_test.dart test/contest_run/contest_operation_event_handler_test.dart
fvm flutter test test/single_call_run_state_machine_test.dart test/contest_run/single_call_run_state_machine_edges_test.dart test/contest_run/search_and_pounce_state_machine_edges_test.dart test/contest_state_change_handler_test.dart
fvm flutter test test/ui/qso_console_test.dart test/ui/qso_console_phase_test.dart
```

## C. 合并前验证

### C1. 自动化

- [x] 增加一个跨层用例，使用 [function_keys_test.dart](../../test/function_keys_test.dart) 的键盘注册方式和 [控制台测试](../../test/ui/qso_console_test.dart) 的 `withToastOverlay: true`，两端共享同一个 `ContestInputHandler`。通过 `final rig = await _rig(...)` 创建测试环境，把真实 `operationEventStream` 接到 `rig.operationHandler.handleOperationEvent`，不要额外注册第二个管理器。用 `tester.enterText` 填 W9QQ，再发 Enter、Space、Space、Enter，每次按下和松开后推进一帧，确认无提示、仅一次己方 W9QQ、焦点回呼号、两框值不变。显式结束己方片段，确认只有一个待重播。随后改成 ZB 并提交，确认进入发送态，旧音频不入队。测试结束解绑键盘、取消订阅、卸载组件并释放 rig。
- [x] 若跨文件复用私有 fixture，将所需构造器和辅助类提到 `test/helpers/` 并去掉跨文件使用的名称前导下划线，只在测试目录使用。Dart 文件私有标识符无法通过 import 直接访问。禁止为测试在生产环境开后门。

- [x] 在 A、B 各自通过后，运行完整检查。格式错误只格式化本次改动的 Dart 文件。确认除预期路径外无生成文件或子模块指针变更。

```bash
fvm dart format --output=none --set-exit-if-changed lib test tool
fvm flutter analyze --fatal-infos --fatal-warnings
fvm flutter test
git diff --check
git status --short --branch
```

### C2. Windows 原生必测，桌面和 Web 回归

1. 用 Windows x64 的 `fvm flutter run -d windows` 启动。分别在原版和实现分支执行 S1，先选英文输入法。每次往返后观察文本和选区，10 次后应仍为 K1ABC / 123。连续长按空格 2 秒只移动一次。手工选中部分文字后按空格也不能删除选区。
2. 在序号框已有 001 时用鼠标把光标移到第一个 0 后，切走再回来，键入 2，期望 0201。验证 Tab、鼠标定位、Ctrl+A 后正常输入、粘贴、暂停及恢复。切到中文输入法，选词时用空格或回车，不得触发切框或提交。完成选词后切回英文，下一次独立按键应正常工作。
3. 开启详细日志，在高级叠呼中输入确实零命中的呼号，通过 `contest.match` 的 `result=none` 核实。连续轻按主回车，再单独测小键盘回车。确认无提示，己方只读一遍输入的呼号，听不到额外报告。连按不打断呼号。日志中同一请求的 callFinished 到整组 loading 间隔约 500 ms，期间的 coalesced 不推迟截止时间。音频合成和设备缓冲时间另计，不能将此值当成扬声器出声的硬时限。
4. 重做第 3 步，在重播前修改呼号、按 Esc 或暂停，分别确认旧重播不会响。改成正确呼号按回车，等己方报告播完才自动跳序号。填完再回车应只出现一条 QSO。分号、F2、F5 按原规则工作。按清空键时仍能主动清空。
5. macOS/Linux 复测 S1 和 F5。Web 按开发指引使用 `fvm dart run tool/web/builder/bin/run_web_dev.dart`，在 Chrome/Edge 重做 S1，切换标签页、恢复训练、打开弹窗再关闭，确认无焦点抢回或首字符丢失。记录实际覆盖的平台和未验证项。

### C3. 故障定位与交付记录

| 验收失败 | 首先检查 |
|---|---|
| 按一次跳两次，或没有移动 | 旧 Space 订阅是否残留、节点是否有主焦点、测试假对象是否真的进入 running、是否有过期帧回调 |
| 焦点正确但文本消失 | Windows Down/Repeat 的 handled 返回值、目标选区、切换前后 controller 与业务层文本，排除只修 formatter 的做法 |
| Enter 没有播放输入的呼号 | 先查 submit、`CmdEnter`、`contest.match` 和组合副作用，再查己方合成、入队和完成记录。只有整组重播不能通过验收 |
| 连按仍延迟，或新回复被旧重播打断 | 请求键是否在比较前已被清空、是否误把每次按键当编辑、加载时键是否过早释放、旧请求 finally 是否覆盖新请求 |
| 有 loading 但无声音 | 检查入队前有效性、PCM 合成、播放器告警。不要靠修改选台算法处理音频故障 |

- [x] 实现 PR 按 A、B 分开提交，跨层测试随 B 提交，显式暂存文件。同步修订 [pileup_caller_matching_design.md](pileup_caller_matching_design.md) §3.1–3.3、日志动作与验收表，注明 Enter 原样播放、计时起点和同一草稿例外。保留原有不同输入和其他操作的取消测试。
- [x] 实现 PR 用英文列出失败用例、修复后结果、各平台实际验证状态和未验证项。附脱敏的重播请求时序，避免上传用户的原始日志。推送功能分支，创建指向 `main` 的正式 PR 并核对 `isDraft=false`。实现 PR 说明自动化验证结果与 C2 平台未验证项。
