# Issue #97：控制台跨 1000 px 缩放触发单订阅流二次监听崩溃 — 根因分析与永久修复方案

> 状态：已实施（分支 `fix/console-grid-remount-stream-crash`）
> 日期：2026-12-09
> 关联 Issue：[SSBContestRunner/ssb_runner#97](https://github.com/SSBContestRunner/ssb_runner/issues/97)（指纹：`b796abd0`，版本：`0.4.0+400001`，Web nightly `161b647`）
> 关联文档：[Web 端 QSO 语音重放无声自毁与底噪卡顿修复方案](./web_qso_replay_stall_design.md)（注：两者根因**完全独立**，仅在同一次排查会话中因调整窗口/打开 DevTools 跨越 `1000 px` 宽度而相继触发）

---

## 0. 结论摘要

| # | 议题 | 结论 |
| --- | --- | --- |
| 1 | 崩溃报错与指纹 | `Bad state: Stream has already been listened to.`（`StateError`，指纹 `b796abd0`），同会话内在 `18:54:33.753Z` 与 `18:54:44.276Z` 连续两次以完全相同堆栈触发。 |
| 2 | 触发条件 | 浏览器视口宽度跨越 [`_ConsoleGrid.minWidth = 1000`](../../lib/ui/main_page/main_page.dart#L172)（例如打开/收起浏览器 DevTools 侧栏、分屏或拖动窗口宽度），导致控制台子树被卸载并重新挂载。 |
| 3 | P0 直接根因 | [`ContestInputHandler`](../../lib/contest_run/new/contest_input_handler.dart#L21-L23) 挂载在顶层 [`HomePage`](../../lib/ui/main_app/home_page.dart#L18)（跨重构存活），但其 `_inputControlStreamController` 是**单订阅** `StreamController<int>()`。旧 `QsoConsoleCubit` 销毁取消订阅后，新 `QsoConsoleCubit` 再次 `.listen()` 必然抛出 `StateError`。 |
| 4 | P0 结构触发器 | [`_ConsoleGrid.build`](../../lib/ui/main_page/main_page.dart#L175-L195) 在 `windowWidth >= 1000` 返回 `Row`，在 `< 1000` 返回 `LayoutBuilder -> SingleChildScrollView -> SizedBox -> Row`。根 Widget 类型变化迫使 Flutter 整棵卸载并重建 `QsoConsole`、`QsoLogPanel`、`SessionPanel` 与 `RulesCard`（同时清空呼号/交换码输入草稿、焦点与滚动位置）。 |
| 5 | P1 放大器与 P2 同源隐患 | 1. [`_QsoInputAreaState.build`](../../lib/ui/main_page/qso_console.dart#L585-L586) 在 `build()` 中执行流订阅副作用，抛异常后订阅引用仍为 `null`，导致后续**每次重绘反复崩溃**；<br>2. [`installTextInputFocusWatch` / `removeTextInputFocusWatch`](../../lib/platform/input/text_input_focus_web.dart#L41-L78) 为全局单槽，同帧重建（新 `initState` → 旧 `dispose`）时旧实例会误卸载新实例的 Web DOM 焦点监听；<br>3. [`ContestOperationEventHandler`](../../lib/contest_run/new/contest_operation_event_handler.dart#L45-L47) 残留另一处未使用的单订阅 `StreamController<int>()` 死代码。 |
| 6 | 三层一劳永逸方案 | **第 1 层**：`ContestInputHandler.inputControlStream` 广播化（`.broadcast()`）+ 清理冗余单订阅死代码；<br>**第 2 层**：重构 `_ConsoleGrid` 在宽/窄屏下保持**统一 Widget 树拓扑**，彻底杜绝跨 `1000 px` 卸载重建与状态丢失；<br>**第 3 层**：将流订阅从 `build()` 迁出至生命周期钩子，并将 Web DOM 焦点监听改为按实例归属安全注销。 |
| 7 | 交付建议 | 与 Web 重放修复完全解耦，建议从 `main` 单独切分支（如 `fix/console-grid-remount-stream-crash`）开独立 PR 并关联 `Fixes #97`。 |

---

## 1. 崩溃现场与混淆堆栈 1-to-1 还原

### 1.1 崩溃时间线

根据 [Issue #97](https://github.com/SSBContestRunner/ssb_runner/issues/97) 附带的完整会话日志（接续同一会话的 `latest.log`）：

- `18:54:32.337Z`：点击重放 `RK1AA 1555`（仍受独立问题 Web 重放 0 ms 自毁影响）。
- `18:54:33.710Z`：`Catcher 2` 首次懒加载本地化。
- `18:54:33.753Z`：捕获未处理异常 `Bad state: Stream has already been listened to.`（期间无 `Training started`、无 `qso.replay`）。
- `18:54:44.276Z`：10.5 秒后再次抛出完全一致的未处理异常。

### 1.2 混淆栈帧与源码逐帧映射

```text
Bad state: Stream has already been listened to.
  at Object.f (main.ee06ad5c.js:4564:20)
  at pb.Yp (main.ee06ad5c.js:55355:24)
  at eY.fJ (main.ee06ad5c.js:55536:27)
  at eY.cN (main.ee06ad5c.js:55537:19)
  at oB.aVB (main.ee06ad5c.js:138568:38)
  at Tt.ayk (main.ee06ad5c.js:138688:24)
  at Tt.H (main.ee06ad5c.js:138744:3)
  at hS.j0 (main.ee06ad5c.js:97386:24)
  at hS.mF (main.ee06ad5c.js:97359:9)
  at hS.mF (main.ee06ad5c.js:97395:11)
```

| 混淆帧 | JS 行号 | 对应源码符号 | 源码位置与说明 |
| --- | --- | --- | --- |
| `Object.f` | `:4564` | Dart `wrapException` / `throw` | 抛出 `StateError` |
| `pb.Yp` → `eY.fJ` → `eY.cN` | `:55355` – `:55537` | `_StreamController._subscribe` → `_ControllerStream._createSubscription` → `_StreamImpl.listen` | 单订阅流拒绝第二次 `.listen()` |
| `oB.aVB` | `:138568` | `QsoConsoleCubit.attachInputControl` | [qso_console.dart#L64-L74](../../lib/ui/main_page/qso_console.dart#L64-L74) 调用 `_inputHandler.inputControlStream.listen(...)` |
| `Tt.ayk` | `:138688`（`+120` 行） | `_QsoInputAreaState._attachInputControl` | [qso_console.dart#L402-L408](../../lib/ui/main_page/qso_console.dart#L402-L408) 读取 `QsoConsoleCubit` 并调用 `attachInputControl` |
| `Tt.H` | `:138744`（`+56` 行） | `_QsoInputAreaState.build` | [qso_console.dart#L582-L586](../../lib/ui/main_page/qso_console.dart#L582-L586) 在 `build()` 内调用 `_attachInputControl(context)` |
| `hS.j0` → `hS.mF` → `hS.mF` | `:97386` / `:97359` / `:97395` | `StatefulElement.build` → `ComponentElement.performRebuild` → `Element.rebuild` | Flutter 重建新挂载的 `_QsoInputArea` |

### 1.3 崩溃触发时序图

```mermaid
sequenceDiagram
    participant Win as 浏览器窗口
    participant Grid as _ConsoleGrid (main_page.dart)
    participant Old as 旧 QsoConsole / Cubit #1
    participant New as 新 QsoConsole / Cubit #2
    participant Handler as ContestInputHandler (HomePage 级单例)

    Note over Old,Handler: 页面初始宽度 >= 1000 px，Cubit #1 首次 .listen() 单订阅流（成功）
    Win->>Grid: 窗口缩放 / 打开 DevTools，width 跨过 1000 px
    Note over Grid: 返回根类型从 Row 切换为 LayoutBuilder<br/>Flutter 卸载旧子树并重新挂载新子树！
    Grid->>Old: unmount -> Cubit #1.close() -> subscription.cancel()
    Note over Handler: 单订阅 StreamController 永远不可再次 listen！
    Grid->>New: mount -> 新建 Cubit #2 (_inputControlStreamSubscription == null)
    New->>New: _QsoInputAreaState.build() -> _attachInputControl(context)
    New->>Handler: inputControlStream.listen(...)
    Handler-->>New: 抛出 StateError: Stream has already been listened to.
    Note over New: _inputControlStreamSubscription 仍为 null<br/>之后每次 rebuild 持续重复抛错！
```

---

## 2. 四重耦合根因与全库巡检结果

### 2.1 【P0 直接根因】长生命周期 `ContestInputHandler` 暴露了单订阅流

- [home_page.dart#L18](../../lib/ui/main_app/home_page.dart#L18) 将 `ContestInputHandler` 作为仓库级对象挂载在 `HomePage` 顶层，生命周期覆盖整个页面会话；
- [contest_input_handler.dart#L21-L23](../../lib/contest_run/new/contest_input_handler.dart#L21-L23) 声明：
  ```dart
  final _inputControlStreamController = StreamController<int>();
  Stream<int> get inputControlStream => _inputControlStreamController.stream;
  ```
- 同文件第 17 行的 `_isRstFilledStreamController` 已正确使用 `.broadcast()`，唯独 `_inputControlStreamController` 遗漏了 `.broadcast()`。只要任何下游 Widget / Cubit 经历一次卸载重挂载，第二次订阅必然崩溃。

### 2.2 【P0 结构触发器】`_ConsoleGrid` 在 `1000 px` 阈值处破坏 Widget 树拓扑连续性

- [main_page.dart#L175-L195](../../lib/ui/main_page/main_page.dart#L175-L195)：
  - `if (windowWidth >= minWidth)` 直接返回 `_buildGrid(context, windowWidth)`（根节点为 `Row`）；
  - 否则返回 `LayoutBuilder -> SingleChildScrollView -> SizedBox -> _buildGrid(context, minWidth)`（根节点为 `LayoutBuilder`）。
- 由于两个分支的根 Widget 类型不同且 `_buildGrid` 未复用同一树路径，视口宽度每次跨过 `1000 px`：
  1. `QsoConsole`（内含 `BlocProvider<QsoConsoleCubit>` 与 `_QsoInputArea`）被整棵销毁重建 → 直接引爆单订阅流二次监听崩溃；
  2. 训练中途若窗口跨越 `1000 px`，用户正在输入的呼号/交换码 `TextEditingController` 草稿、焦点状态以及 `QsoLogPanel` 滚动位置也会全部丢失。

### 2.3 【P1 放大器】在 `build()` 方法中执行订阅副作用

- [qso_console.dart#L582-L586](../../lib/ui/main_page/qso_console.dart#L582-L586) 在 `_QsoInputAreaState.build()` 中直接调用 `_attachInputControl(context)` 与 `_attachIgnoredShortcutHint()`。
- 副作用放在 `build()` 中既违背 Flutter 生命周期规范，又放大了故障：当 `listen()` 抛出异常时，`_inputControlStreamSubscription` 未被赋值仍为 `null`，导致此后任何一次 `setState`、父级重建或窗口事件都会再次执行 `listen()` 并再次向 Catcher 2 上报相同崩溃。

### 2.4 【P2 同源次生隐患与全库 `StreamController` 巡检】

1. **Web DOM 焦点监听在重建期被旧 State 误卸载**：
   - [text_input_focus_web.dart#L31-L78](../../lib/platform/input/text_input_focus_web.dart#L31-L78) 使用模块级单例变量保存 `_onFocusOpportunity` 及 `focus` / `pointerup` / `visibilitychange` 监听器；
   - `_QsoInputAreaState.initState()`（[qso_console.dart#L391](../../lib/ui/main_page/qso_console.dart#L391)）注册回调，`dispose()`（[qso_console.dart#L670](../../lib/ui/main_page/qso_console.dart#L670)）无条件调用 `removeTextInputFocusWatch()`；
   - 当 Flutter 在同一帧先执行新 State 的 `initState()`、后在 `finalizeTree()` 执行旧 State 的 `dispose()` 时，旧实例会直接清掉新实例刚刚挂上的全局 DOM 焦点修复监听。
2. **全库 `StreamController` 巡检结论**：
   - 对全 `lib/` 下所有 `StreamController` 声明逐一核查，除 [contest_input_handler.dart#L21](../../lib/contest_run/new/contest_input_handler.dart#L21) 外，全库仅剩另一处非 broadcast 控制器：[contest_operation_event_handler.dart#L45-L47](../../lib/contest_run/new/contest_operation_event_handler.dart#L45-L47)（`_inputControlStreamController = StreamController<int>()`）。该字段全库无任何写入与订阅，仅在 `dispose()`（[#L628-L629](../../lib/contest_run/new/contest_operation_event_handler.dart#L628-L629)）关闭，属于历史残留死代码，应一并清理。其余全部事件流（`ContestManager`、`ContestRunningManager`、`ContestTimer`、`ScoreManager`、`KeyEventHandler`、`WindowVisibility`、`AudioOutputProbe` 等）均已使用 `.broadcast()`。

---

## 3. 三层一劳永逸修复方案

```mermaid
flowchart LR
    L1["第 1 层: 流语义根治\nContestInputHandler 改为 .broadcast()\n清理 OperationEventHandler 死代码"] --> L2["第 2 层: 布局拓扑不变性\n_ConsoleGrid 宽/窄屏统一子树结构\n跨 1000 px 永不卸载重建"]
    L2 --> L3["第 3 层: 生命周期与监听加固\n订阅迁出 build()\nDOM 焦点监听按实例安全注销"]
```

### 3.1 第 1 层：流语义根治（广播化 + 清理死代码）

1. 在 [contest_input_handler.dart#L21](../../lib/contest_run/new/contest_input_handler.dart#L21) 将 `_inputControlStreamController` 改为 `StreamController<int>.broadcast()`。
   - 该流承载的是一次性瞬态输入控制指令（`fillRst`、`switchCallsignAndExchange`、`clearInput`），天然属于“当前活跃输入区实时消费”的广播事件语义，不需要也绝不应该缓存积压给未来的历史订阅者。
2. 移除 [contest_operation_event_handler.dart#L45-L47](../../lib/contest_run/new/contest_operation_event_handler.dart#L45-L47) 与 [#L628-L629](../../lib/contest_run/new/contest_operation_event_handler.dart#L628-L629) 中未使用的 `_inputControlStreamController` 及 `inputControlStream` 死代码，消除全库最后一块单订阅隐患。

### 3.2 第 2 层：布局拓扑不变性根治（消除跨 `1000 px` 卸载重建）

- 重构 [main_page.dart#L175-L195](../../lib/ui/main_page/main_page.dart#L175-L195) 的 `_ConsoleGrid.build()`，在任意视口宽度下始终返回**相同的 Widget 树层级**：
  - 读取 `windowWidth = MediaQuery.sizeOf(context).width` 与 `needsHorizontalScroll = windowWidth < minWidth`；
  - 始终通过 `LayoutBuilder` 测量父级（扣除 `Padding(16, 4, 16, 16)` 后的）可用区域 `constraints`；
  - 始终包裹 `SingleChildScrollView(scrollDirection: Axis.horizontal, physics: needsHorizontalScroll ? null : const NeverScrollableScrollPhysics())`；
  - 内部 `SizedBox` 的宽度在 `needsHorizontalScroll` 时取 `minWidth`（`1000`），否则取 `constraints.maxWidth`；高度在 `constraints.maxHeight.isFinite` 时取 `constraints.maxHeight`；
  - 子节点调用 `_buildGrid(context, needsHorizontalScroll ? minWidth : windowWidth)`。
- **兼容性核查**：
  - 宽屏（`>= 1000 px`）下 `SizedBox` 宽度精确等于父级可用宽度且 `NeverScrollableScrollPhysics` 禁用横向滚动，像素级布局与原直接返回 `Row` 完全一致；
  - 现有布局测试 [main_page_layout_test.dart#L845-L855](../../test/ui/main_page_layout_test.dart#L845-L855) 将 `SingleChildScrollView` 查找限定在 `SessionPanel` 子树内（`find.descendant(of: find.byType(SessionPanel), ...)`），不受外层 `_ConsoleGrid` 影响；
  - 无论用户怎样拖动窗口、分屏或开关浏览器 DevTools 往返跨越 `1000 px`，`QsoConsole`、`QsoLogPanel`、`SessionPanel`、`RulesCard` **零卸载、零重建**，呼号草稿、焦点与滚动条位置 100% 保持。

### 3.3 第 3 层：组件生命周期与全局 DOM 焦点监听加固

1. **订阅迁出 `build()`**（[qso_console.dart#L64-L74,L364-L432,L582-L586](../../lib/ui/main_page/qso_console.dart#L582-L586)）：
   - 移除 `_QsoInputAreaState.build()` 中的 `_attachInputControl(context)` 与 `_attachIgnoredShortcutHint()` 调用；
   - 在 `initState()`（或 `didChangeDependencies()` 并记录当前已绑定的 `_attachedCubit` 引用，仅当实例变化时取消旧订阅并重新绑定）中一次性完成订阅；
   - 将 `QsoConsoleCubit.attachInputControl` 改为支持安全替换回调（先 `_inputControlStreamSubscription?.cancel()` 再建立新订阅），确保任何重绑路径幂等无泄漏。
2. **按实例安全注销 Web DOM 焦点监听**（[text_input_focus_web.dart#L41-L78](../../lib/platform/input/text_input_focus_web.dart#L41-L78)、[text_input_focus_native.dart#L9-L11](../../lib/platform/input/text_input_focus_native.dart#L9-L11)、[qso_console.dart#L391,L670](../../lib/ui/main_page/qso_console.dart#L391)）：
   - 将 `installTextInputFocusWatch(void Function() onFocusOpportunity)` 改为返回注销句柄 `void Function()`（或传入原回调引用做归属校验）：仅当注销句柄对应的回调仍是当前活跃回调（`identical(_onFocusOpportunity, callback)`）时才清空 `_onFocusOpportunity` 并移除 `window` / `document` 事件监听；
   - `_QsoInputAreaState` 在 `initState()` 保存返回的注销函数，在 `dispose()` 中调用，彻底杜绝同帧重建时旧实例误杀新实例的 Web 焦点监听。

---

## 4. 边界条件、回归测试矩阵与验收标准

### 4.1 边界条件核查

| 场景 | 预期行为 |
| --- | --- |
| 窗口宽度从 `1280 → 900 → 1280` 往返跨越 `1000 px` | 零异常；`QsoConsoleCubit` 不重建；呼号/交换码输入草稿、当前焦点字段及 `QsoLogPanel` 滚动位置全部保留 |
| 训练运行中打开/关闭 Chrome DevTools 侧栏 | 竞赛音频、状态机、快捷键（空格切换字段、F2 填 RST、Enter 清空输入）持续正常响应 |
| 任意场景下 `QsoConsole` 确实发生销毁并重新挂载（如路由切换、热重载或测试多实例） | `ContestInputHandler.inputControlStream` 广播流正常接受新订阅；旧 `State.dispose()` 不影响新 `State` 的 DOM 焦点监听 |
| 窄屏（`< 1000 px`）横向滚动 | `SingleChildScrollView` 保持可横向滚动浏览完整的 `1000 px` 控制台布局 |

### 4.2 回归测试矩阵

1. **布局跨阈值缩放集成测试**（[test/ui/main_page_layout_test.dart](../../test/ui/main_page_layout_test.dart)）：
   - 以 `1280×800` 挂载 `MainPage`，在呼号框输入草稿（如 `BH4XYZ`）；
   - 将 `tester.view.physicalSize` 缩放为 `900×800` 并 `pumpAndSettle()`，再放大回 `1280×800` 并 `pumpAndSettle()`；
   - 断言：全程零异常、呼号框文本仍为 `BH4XYZ`（证明未卸载重建）、调用 `ContestInputHandler.clear()` 后输入框能正常被清空。
2. **`ContestInputHandler` 广播流单测**：
   - 订阅 `inputControlStream` → 触发事件并校验接收 → `cancel()` → 再次 `listen()` → 再次触发 `fillRst` / `switchCallsignAndExchange` / `clearInput`，断言不抛 `StateError` 且新订阅正常收到事件。
3. **焦点监听归属保护单测**：
   - 连续注册回调 A 与回调 B，再调用回调 A 的注销句柄，验证回调 B 仍保持活跃；再调用回调 B 的注销句柄，验证全局监听被完整清理。

### 4.3 交付与验收标准

- **分支与 PR 策略**：因与 Web 重放卡顿根因完全独立，建议从最新 `main` 单独创建分支（如 `fix/console-grid-remount-stream-crash`）提交独立 PR，并在 PR 描述中关联 `Fixes #97`。
- **真机验收**：在 Web 构建中反复拖动浏览器窗口及开关 DevTools 侧栏跨过 `1000 px`（包含训练进行中与待机重放界面），确认控制台无报错、Catcher 2 不弹窗、输入草稿不丢失、空格与清空快捷键响应正常。
