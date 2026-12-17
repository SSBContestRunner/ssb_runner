# QSO 键盘录入修复执行方案

> 2026-12-17 · 基线 `main` / `bea0e9a` / 0.4.0+400004 · 设计待实施
>
> 本文只交付方案。下列复选框用于后续实现 PR。先完成 A（空格），再完成 B（回车），最后按 C 验收。每一步先运行对应的失败用例，再改生产代码，记录变绿的测试名。

**验收目标**　两框有内容时，按十次空格仍保留文本和光标。叠呼中输入无法匹配的呼号，按回车立即看到可操作的提示，同一请求尚未入队时连续按也能在第一次判定后 500 ms 启动一次整组重播。正确选台、发送、签字和计分保持原样。

## 1. 复现依据与边界

Windows x64 原生版诊断包 `ssb-runner-diagnostics-20261217-201239` 中混有 0.3.0 日志。只统计 `logs/latest.log` 第 660 行开始的最后一次启动。124 条 `CmdEnter` 中，44 条进入发送报告，43 条进入签字，37 条停留在等待抄收并安排延迟重播。日志没有逐键记录，不能据此排除未到达状态机的其他按键，也无法还原空格按下时的选区。原始诊断包无需入库。

| 用例 | 独立构造方式 | 当前行为及证据 |
|---|---|---|
| E1，四台零命中 | CQ-WPX 高级叠呼，第 17 题，依次放入 DO2SBS / 1758、SQ9MDF / 1390、DV9KAY / 2478、KD4JMV / 769，首台为主台。交换框留空，提交 DK2FK 三次，再改成 DK2KK 提交 33 次 | 第 1003、1041–1086 行。36 次均产生 `DelayedRemoteAudio` 和 `UpdateRetryTimer`，其中 22 个相邻间隔小于 500 ms。北京时间 19:57:56.372 至 19:57:57.303 的五次提交可简化为 0、363、558、768、931 ms |
| E2，同题恢复 | 另起一题，完整列表 OO4P / 1104、K4JH / 442、P3Z / 1622、K8LS / 1782。先提交 KK3K，再用默认 F5 发 S，输入 K8LS 回车，收到交换后输入 1782 回车 | 第 1480、1490–1503 行。零命中后仍能选台、发报告、跳焦并记录一次 QSO |
| S1，带文本切换 | Windows 英文键盘，运行中输入 K1ABC，空格，输入 123，空格，再按空格。继续往返 | 根据 Flutter 3.50.2 源码推导的复现步骤，需 Windows 实机验证。重新聚焦时可能整段选中，下一次空格会替换选区，过滤器再移除空格 |

**根因**

- [键盘入口](../../lib/contest_run/key_event_handler.dart) 收到 Space 后异步通知两级事件流，最终由 [QSO 控制台](../../lib/ui/main_page/qso_console.dart) 在帧末请求焦点。该键的处理结果仍为 `false`，长按重复事件也会放行。桌面和 Web 的单行 `EditableText` 默认启用 `selectAllOnFocus`。Windows 引擎在未处理的字符到达后调用 `TextInputModel::AddText`，先删除选区再插入。此时 `FilteringTextInputFormatter.allow` 只能过滤替换后的新串。切框路径本身没有调用 `clear()`。
- [选台状态机](../../lib/contest_run/state_machine/single_call/single_call_run_state_machine.dart) 在多台零命中时按设计保留输入、恢复整组，不发己方报告。[副作用执行器](../../lib/contest_run/new/contest_state_change_handler.dart) 每次执行 `_scheduleDelayedReplay` 都先取消旧请求。每隔 150 ms 按一次，重播会一直等到最后一次按键后 500 ms。高级难度没有阶段提示，现有 `ignoredShortcutStream` 的提示只处理分号，零命中本身是有效操作。

**设计约束**　本文仅修订[选台设计 §3.3](pileup_caller_matching_design.md) 中“同一输入再次按 Enter”的重置规则。保留[签字与焦点设计](qso_signoff_immediate_log_and_focus_design.md)。不得放宽匹配、选默认主台、展示候选答案、伪造发射、调整分数、改数据库或修改音频素材。不得给所有 Enter 加固定防抖，第二次合法提交可能已经处在另一阶段。

## 2. 实施准备

- [ ] 按 [AGENTS.md](../../AGENTS.md) 从最新 `origin/main` 建独立工作树。以下命令都在实现工作树中运行。确认分支非 `main`，并记下基线 SHA。如果行号移动，按本文给出的类名和方法名定位。
- [ ] 按[开发指引](../development.zh-CN.md) 准备 SDK 和子模块。先跑基线。若缺少资源或 SDK，先解决环境问题，勿将编译失败计作功能用例失败。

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

- [ ] 在 [qso_console_phase_test.dart](../../test/ui/qso_console_phase_test.dart) 复用 `_Harness`。当前 `_ConsoleManager.pushRunning` 只改布尔值。为假对象实现 `sessionPhase` 和 `sessionPhaseStream`，提供可推送的四阶段，启动时同步切到 `running`，结束回到 `idle`，清理时关闭流。使用 `TargetPlatformVariant.only(TargetPlatform.windows)`，再覆盖 macOS 和 Linux。
- [ ] 用 `tester.sendKeyDownEvent`、`sendKeyRepeatEvent`、`sendKeyUpEvent` 替换原来直接调用 `onSwitchCallsignAndExchange()` 的测试。参考 [function_keys_test.dart](../../test/function_keys_test.dart) 在独立用例里安装真实全局 `KeyEventHandler.onKeyEvent`，退出时移除同一个回调。假运行管理器本身不会安装全局处理器。
- [ ] 分别预填 `call-field` 为 K1ABC、`received-exchange-field` 为 123，显式把光标放在偏移 2 和 1。确保初始焦点在呼号框。每次按下后 `pump` 让焦点生效，逐次断言下表。比较 `TextEditingController` 和 `harness.inputHandler.hisCall/exchange` 两层值。只断言 `hasFocus` 会漏掉数据丢失。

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

- [ ] 修改 [qso_console.dart](../../lib/ui/main_page/qso_console.dart) 的 `_QsoField._buildTextField`，给两个可编辑框传 `selectAllOnFocus: false`。用 `focusable` 区分只读展示框，暂停引起的临时 `locked` 不改变策略。保留文本选择、鼠标定位、复制粘贴和所有 formatter。
- [ ] 将两个 `FocusNode` 改为可绑定实例方法的 `late final`，共用 `_onQsoFieldKey`。首先保留 `_consumeBareFunctionKey` 的处理结果。其余按键按以下顺序处理，必须在回调返回前作出消费决定。

```text
非 Space 或当前 node 没有主焦点                         → ignored
实时 sessionPhase 非 running，或输入仍锁定              → ignored
Shift / Ctrl / Alt / Meta 任意按下                     → ignored
当前 controller 有有效且非折叠的 composing 区域          → ignored
KeyRepeatEvent                                        → handled，不切框
KeyDownEvent                                          → 切到另一个编辑框，返回 handled
其他事件                                               → ignored
```

- [ ] 用 `value.isComposingRangeValid && !value.composing.isCollapsed` 判断输入法状态。按键来源取实际拥有主焦点的节点。目标框的选区有效且未越界时保留 `extentOffset`，否则取 `text.length`。只对目标设置 `TextSelection.collapsed`，不要给 `controller.text` 重新赋值。不要在每次获得焦点时强制移动光标，也不要改写有效组合区。
- [ ] 手动切换在按键回调内直接请求目标节点焦点，更新 `_activeField`。将 `_focusField` 中请求后的 DOM 验证提为共用方法。保留自动 `fillRst`、`clearInput` 的帧后请求和 Web 的焦点修复。给延迟请求及 `_forceReattach` 增加递增请求号，新请求、暂停、结束、销毁或用户另选焦点时旧回调失效。在每个帧回调里先核对 `mounted`、请求号和目标，避免上一帧把焦点抢回去。区分主动 `unfocus()` 和真的转去其他控件，不能中断自身的重新附着。
- [ ] 保留 `_uppercaseOnBlur`、`_onCallChanged` 和 `_onExchangeChanged` 的同步。已提交且规范化的文本在切换时不得触发 `onInputChanged`，否则会误取消待重播。

### A3. 删除第二条 Space 通路

| 文件 | 具体修改 |
|---|---|
| [key_event_handler.dart](../../lib/contest_run/key_event_handler.dart) | 移除 Space 的全局派发、`InputAreaEvent`、`_inputAreaEventController` 和 getter。保留操作事件流、F 键、Esc 和分号 |
| [contest_running_manager.dart](../../lib/contest_run/new/contest_running_manager.dart) | 仅移除 `_setupKeyboardListener` 中的 `inputAreaEventStream.listen`。全局注册与停止时移除仍需成对 |
| [contest_input_handler.dart](../../lib/contest_run/new/contest_input_handler.dart) | 删除 `switchCallsignAndExchange` 常量及 `onSwitchCallsignAndExchange`，保留广播流、自动跳焦、清空和编辑通知 |
| [qso_console.dart](../../lib/ui/main_page/qso_console.dart) | 删除旧切换映射及旧方法，清理过时注释。手动切换只有 A2 一个入口 |
| [key_event_handler_test.dart](../../test/key_event_handler_test.dart) | 移除旧输入流断言，单独断言全局处理器对 Space 不派发操作且返回 false。真正的消费由 A1 的焦点树测试证明 |
| [contest_input_handler_test.dart](../../test/contest_input_handler_test.dart) | 第二次订阅后调用 `clear()`、`requestFocusExchange()`，期望 `[clearInput, fillRst]`，保留旧订阅已静默的断言 |

- [ ] 下方检索应无结果。测试全部通过后再进入 B。不得在全局监听器和输入框各切换一次。

```bash
rg -n 'InputAreaEvent|inputAreaEventStream|[sS]witchCallsignAndExchange' lib test
fvm flutter test test/key_event_handler_test.dart test/function_keys_test.dart test/contest_input_handler_test.dart test/ui/qso_console_phase_test.dart test/ui/qso_console_test.dart test/upper_case_formatter_test.dart
```

## B. 让回车的结果可见，重复按键不推迟反馈

### B1. 先固定行为矩阵

- [ ] 在 [状态机边界测试](../../test/contest_run/single_call_run_state_machine_edges_test.dart) 增加 E1、E2 两组固定数据。直接构造初始状态和事件，不依赖随机种子。E1 分别从 `WaitingCallCopy` 和 `HeRepeatingCall` 测试，E2 从 `WaitingCallCopy` 开始按表中顺序推进。使用真实匹配器，不在 UI 重算。
- [ ] 在 [副作用测试](../../test/contest_state_change_handler_test.dart) 复用 `_rig`、`_waitingCallCopy`、`_ManualTimerScheduler` 和 `_PileupPieceLoader`。其中 `W9QQ` 是零命中，`ZB` 唯一对应 2M0NZB。用 `rig.input.onCallEdit('W9QQ')` 初始化一次，再连续调用 `rig.operationHandler.handleOperationEvent(OperationEvent.submit)`。不要用 `rig.submit` 模拟连按，该辅助方法每次会重新编辑两框。
- [ ] 将旧测试 `a resubmit before the boundary replaces the pending request` 拆为“内容未动”和“内容已变”两例。每次操作后 `await pumpEventQueue()`。使用手动时钟推进相邻事件的时间差，禁止用真实 sleep 掩盖竞态。

| 编号 | 输入与时序 | 期望断言 |
|---|---|---|
| B01 | E1 任一错呼号按 Enter | 回到完整 `WaitingCallCopy`，子集清空。仅有整组延迟重播和重试计时策略。无 `PlayMyAudio`、`MoveFocus`、`ClearInput`、`CommitQso`，题号、草稿及候选顺序不变 |
| B02 | 0、150、300、499 ms 重复相同 Enter | 首次立即提示。499 ms 仍只有一个活动计时器，加载次数 0。再走 1 ms 后加载四台各一次。到 999 ms 仍只加载四台。计时从首次零命中判定算起 |
| B03 | 499 ms 编辑为另一个错呼号并提交 | 500 ms 旧请求无声音，998 ms 新请求仍未触发，999 ms 只加载新请求。编辑后改回原值也视为新请求 |
| B04 | 499 ms 只修改序号，或改为 ZB 并提交，或收到 Esc、AGN、换题、暂停、停止 | 分开测试各项。旧请求不得入队或重置音频。ZB 正常发送，AGN 仍能主动重播。暂停恢复后不补播过期请求 |
| B05 | 500 ms 到期，用 `Completer` 卡住 `loadCallsignPieces`，加载期间按相同 Enter | 原请求继续，没有第二次合成。放行后只入队一次。完成后再次提交允许安排新的 500 ms。另测加载失败后能重试 |
| B06 | 如 B05，在加载中编辑或换题，并建立新请求，再释放旧加载 | 旧 PCM 不入队、不重置当前流、不重开旧计时器、不清除新请求。新请求准时生效。用记录型播放器核对 `addAudioData`，只数 loader 次数无法证明此项 |
| B07 | 同一题换成分号、F2、F5，或改成多台歧义、空提交 | 保持各阶段原规则。分号、F2、F5 不继承 Enter 合并或提示。F5 仍从有效发射完成后开始计算重播延迟。空提交立即重播，歧义只播子集 |
| B08 | E2、单台 Run、S&P、报告中改呼号重发、签字时重复提交 | 保持原状态转换和自动焦点时机。E2 只记录 K8LS / 1782 一次，发射前不得清空 |
| B09 | 首次判定到 500 ms 前只按 Space 往返，未发生文字编辑 | 请求不推迟、不取消，草稿不变。另测真正编辑后取消 |
| B10 | 连续输入 E1 的五个时刻 | 首次 500 ms 开始加载。若 558 ms 时首批已完成，后续三个时刻形成下一批，1058 ms 启动。若首批仍在加载，重复按键并入首批。两种时序分别控制加载完成时间 |

### B2. 明确 Enter 入口与输入法边界

- [ ] 在 [KeyEventHandler](../../lib/contest_run/key_event_handler.dart) 将 `LogicalKeyboardKey.enter`、`LogicalKeyboardKey.numpadEnter` 放进同一个逻辑键判断，只保留一个 `OperationEvent.submit` 派发点。小键盘兼容属于预防性修复，日志未证明该键失效。不增加物理键兜底，不在 `TextField.onSubmitted` 再提交一遍。
- [ ] 保留全局 Enter 原有适用范围。为处理器注入可选的同步 `isQsoComposing` 查询，在 [ContestRunningManager](../../lib/contest_run/new/contest_running_manager.dart) 通过 `ContestInputHandler` 接通控制台。用注册方法返回注销回调，沿用控制台 DOM watch 的身份校验方式。只读当前有主焦点框的 composing 状态，未挂载时返回 false。不要将 `FocusNode` 或控制器保存在业务层。
- [ ] 无修饰键、运行中且没有输入法选词时，两个逻辑键的 Down 都只派发一次并返回 true，Repeat 消费且不派发，Up 不派发。暂停和倒计时沿用现有门禁，组合键和选词交回原有处理链。原测试中“裸 Enter 返回 false”的断言随之更新。保留普通字符、Esc、F 键和分号断言。按键消费只阻断平台文本回退，不能用它推断其他 Flutter 回调不会运行。
- [ ] 用 [键盘测试](../../test/key_event_handler_test.dart) 验证两个逻辑键的 Down/Repeat/Up、修饰键、暂停和选词。用 [操作队列测试](../../test/contest_run/contest_operation_event_handler_test.dart) 确认每次合法提交只产生一个 `CmdEnter`，快速两次独立 Down/Up 仍产生两次命令。不要改变串行命令队列和交换号查询顺序。

### B3. 只合并同一题、同一草稿的未命中 Enter

- [ ] 在 [ContestInputHandler](../../lib/contest_run/new/contest_input_handler.dart) 加只读 `editRevision`，两框实际文字变化或 `clear()` 时递增。相同文字的重复通知不递增、不取消重播。手动编辑保持原有 `onInputChanged` 通知，程序清空保持原有清空语义。
- [ ] 在 [qso_effect.dart](../../lib/contest_run/state_machine/single_call/qso_effect.dart) 的 `InputSnapshot` 增加 `editRevision`（默认 0 兼容手工构造）。在 [ContestOperationEventHandler](../../lib/contest_run/new/contest_operation_event_handler.dart) 创建输入快照时一并捕获，在 `await _myExchange()` 前完成。为 `DelayedRemoteAudio` 增加可空 `InputSnapshot? unmatchedEnter`，默认 null。不要把答案、UI 文字或计时器写进状态。
- [ ] 在 `_submitFromWaitingCallCopy` 与 `_submitFromRepeating` 的多台 `PileupMatchNone` 分支，使用已有来源参数 `operation == 'enter'`，仅此时把原始快照经 `_replayWholeGroupAfterPause`、`_delayedReplayWaitingCallCopy` 传到该字段。其他调用者默认 null。保持原有两项副作用及顺序。补充断言，确保单台纠错、其他快捷键和 F5 完成事件均不带该标记。
- [ ] 在 [ContestStateChangeHandler](../../lib/contest_run/new/contest_state_change_handler.dart) 维护一个可空的当前请求键。用 Dart record 按值比较 `(_roundGeneration, editRevision, call.trim().toUpperCase(), exchange)`。仅带 `unmatchedEnter` 时生成键，不能把两个 null 当成重复。请求编号继续使用 `_delayedReplayRequest`。同一实例只服务一场训练，不做静态缓存。
- [ ] 在 `runEffects` 的首次异步等待之前识别精确的零命中批次 `[DelayedRemoteAudio(unmatchedEnter 非空), UpdateRetryTimer(arm)]`。同步执行下表并返回。保留其他批次原有循环及强制执行的签字副作用。不要仅在 `_scheduleDelayedReplay` 里提前返回，否则尾随的 `UpdateRetryTimer` 仍会执行。用测试固定该批次形状，禁止泛化为“列表含延迟音频就跳过整批”。

| 按顺序判断 | 操作 |
|---|---|
| 已销毁、已暂停、快照版本与当前编辑版本不同 | 丢弃此过期批次，不能取消较新的请求。补测数据库查询期间编辑再改回原值 |
| 非空键与当前有效键相同 | 直接返回。保持原请求编号、截止时间、加载任务、提示和重试计时器 |
| 其他有效的未命中 Enter | 先由现有调度方法取消旧请求，再登记新键、捕获编号和轮次、安排一次 500 ms 重播。应用一次原 `arm` 策略并发出 B4 提示 |

- [ ] 从计时开始到音频入队或失败始终保留该键。计时回调将 `_delayedReplayTimer` 置空时仍在加载，不能用 `Timer.isActive` 判定请求是否结束。保留 `isValid`、`usePrepared: false` 和入队前 `isStillValid`。在 `finally` 中仅当编号和轮次仍匹配才清理本次键。失败或空 PCM 也要释放。保留有效重播后重新启动 10 秒空闲计时的行为。
- [ ] 在 `_cancelDelayedReplay` 里统一失效编号、取消计时器、清键。编辑、其他操作、换题、暂停和销毁继续走该入口。新请求取消旧请求后再写入新键，避免把自己清掉。保留原有 `_txGeneration` 与必执行副作用，不能通过停止整条音频流实现去重。
- [ ] 在现有调试日志中记录 `scheduled / coalesced / cancelled / loading / finished`、轮次、请求号和取消原因。完成表示本次加载处理结束，不能当作人耳听到的证据。复用 `contest.match` 判定，不新增原始按键和文本内容日志。

### B4. 即时反馈不泄露答案

- [ ] 在 `ContestInputHandler` 复用现有 `inputControlStream`，为显示和隐藏提示各定义一个具名常量及方法。分别用 `showNoMatchHint = 10004`、`hideNoMatchHint = 10005`。通过 `QsoConsoleCubit.attachInputControl` 接入 `_QsoInputAreaState._inputControlMap`。无需新增全局订阅或依赖相同状态能否再次 emit。
- [ ] 仅 B3 接受新请求时发显示事件，立即显示，不能等待 500 ms 或加载完成。取消旧请求时隐藏。即使入队后键已释放，也要能在下一次操作、编辑、暂停、结束或换题时隐藏旧提示。为此将提示生命周期与音频键分开管理。暂停、结束和卸载时撤销提示，忽略晚到的显示事件。
- [ ] 使用控制台已有的 `toastification` 信息提示样式，参考 [replay_armed_banner.dart](../../lib/ui/main_page/replay_armed_banner.dart) 持有 `ToastificationItem` 并用 `toastification.dismiss(item)` 撤销。若相同提示仍在显示，沿用它，避免连按反复弹出。设置 2 秒自动关闭，结束时仅释放相同句柄。隐藏时只关闭本提示，不清除其他告警。提示不请求焦点、不遮挡两框、不改变控制台高度。若使用自动关闭，避免重复设置 UI 计时器。测试覆盖高级难度和初级难度，保留初级阶段栏。
- [ ] 在以下五个 `lib/l10n` 资源中添加同一键 `hintNoMatchingCaller`。运行 `fvm flutter gen-l10n`，不手改或提交忽略的生成文件。保留现有 `hintNothingToSend`，两种提示语义不同。

| 文件 | 建议文案 |
|---|---|
| `app_en.arb` | No matching caller. Listen again and check the callsign. |
| `app_zh.arb`、`app_zh_Hans.arb` | 未匹配到电台，请重听并核对呼号。 |
| `app_zh_Hant.arb` | 未匹配到電臺，請重聽並核對呼號。 |
| `app_ja.arb` | 一致する局がありません。もう一度聞いてコールサインを確認してください。 |

- [ ] 在 [qso_console_test.dart](../../test/ui/qso_console_test.dart) 和 [本地化测试](../../test/l10n/guidance_strings_test.dart) 检查显示、合并、超时、编辑后消失、暂停与重挂载。沿用分号提示测试的 `withToastOverlay: true`，配合 `_PhaseContestManager(initial: ContestSessionPhase.running, …)`。验证同一时刻只有一个提示，五种资源均有文案。用 `pump` 推进时间，勿在光标持续闪烁时无限等待。断言不暴露任何候选呼号、交换信息和命中数量。

```bash
fvm flutter gen-l10n
fvm flutter test test/key_event_handler_test.dart test/contest_input_handler_test.dart test/contest_run/contest_operation_event_handler_test.dart
fvm flutter test test/single_call_run_state_machine_test.dart test/contest_run/single_call_run_state_machine_edges_test.dart test/contest_run/search_and_pounce_state_machine_edges_test.dart test/contest_state_change_handler_test.dart
fvm flutter test test/ui/qso_console_test.dart test/ui/qso_console_phase_test.dart test/l10n
```

## C. 合并前验证

### C1. 自动化

- [ ] 增加一个跨层用例，使用 [function_keys_test.dart](../../test/function_keys_test.dart) 的键盘注册方式和 [控制台测试](../../test/ui/qso_console_test.dart) 的 `withToastOverlay: true`，两端共享同一个 `ContestInputHandler`。通过 `final rig = await _rig(...)` 创建测试环境，把真实 `operationEventStream` 接到 `rig.operationHandler.handleOperationEvent`，不要额外注册第二个管理器。用 `tester.enterText` 填 W9QQ，再发 Enter、Space、Space、Enter，每次按下和松开后推进一帧，确认一次提示、一个待重播、焦点回呼号、两框值不变。随后改成 ZB 并提交，确认进入发送态，旧音频不入队。测试结束解绑键盘、取消订阅、卸载组件并释放 rig。
- [ ] 若跨文件复用私有 fixture，将所需构造器和辅助类提到 `test/helpers/` 并去掉跨文件使用的名称前导下划线，只在测试目录使用。Dart 文件私有标识符无法通过 import 直接访问。禁止为测试在生产环境开后门。

- [ ] 在 A、B 各自通过后，运行完整检查。格式错误只格式化本次改动的 Dart 文件。确认除预期路径外无生成文件或子模块指针变更。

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
3. 开启详细日志，在高级叠呼中输入确实零命中的呼号，通过 `contest.match` 的 `result=none` 核实。连续轻按主回车，再单独测小键盘回车。首次判定即出现提示，连续按不堆积。确认同一请求编号从 scheduled 经 coalesced 到 loading，约 500 ms 开始加载。音频合成和设备缓冲时间另计，不能将此值当成扬声器出声的硬时限。
4. 重做第 3 步，在重播前修改呼号、按 Esc 或暂停，分别确认旧重播不会响。改成正确呼号按回车，等己方报告播完才自动跳序号。填完再回车应只出现一条 QSO。分号、F2、F5 按原规则工作。按清空键时仍能主动清空。
5. macOS/Linux 复测 S1 和 F5。Web 按开发指引使用 `fvm dart run tool/web/builder/bin/run_web_dev.dart`，在 Chrome/Edge 重做 S1，切换标签页、恢复训练、打开弹窗再关闭，确认无焦点抢回或首字符丢失。记录实际覆盖的平台和未验证项。

### C3. 故障定位与交付记录

| 验收失败 | 首先检查 |
|---|---|
| 按一次跳两次，或没有移动 | 旧 Space 订阅是否残留、节点是否有主焦点、测试假对象是否真的进入 running、是否有过期帧回调 |
| 焦点正确但文本消失 | Windows Down/Repeat 的 handled 返回值、目标选区、切换前后 controller 与业务层文本，排除只修 formatter 的做法 |
| Enter 无提示 | 先查是否收到 submit 和 `CmdEnter`，再看 `contest.match` 的结果、来源标记和版本校验。零命中不能依赖初级阶段栏 |
| 连按仍延迟，或新回复被旧重播打断 | 请求键是否在比较前已被清空、是否误把每次按键当编辑、加载时键是否过早释放、旧请求 finally 是否覆盖新请求 |
| 有 loading 但无声音 | 检查入队前有效性、PCM 合成、播放器告警。不要靠修改选台算法处理音频故障 |

- [ ] 实现 PR 按 A、B 分开提交，跨层测试随 B 提交，显式暂存文件。同步修订 [pileup_caller_matching_design.md](pileup_caller_matching_design.md) §3.3 与验收表中 499 ms 重提的预期，注明同一草稿例外。保留原有不同输入和其他操作的取消测试。
- [ ] 实现 PR 用英文列出失败用例、修复后结果、各平台实际验证状态和未验证项。附脱敏的重播请求时序，避免上传用户的原始日志。推送功能分支，创建指向 `main` 的正式 PR 并核对 `isDraft=false`。本设计 PR 不代表以上行为已修复。
