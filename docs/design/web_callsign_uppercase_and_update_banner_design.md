# Web 端呼号输入自动大写与更新横幅误报：根因分析与技术方案

> 状态：已实施，涵盖输入法组合结束后的大写转换和更新横幅版本比对（[#130](https://github.com/SSBContestRunner/ssb_runner/pull/130)、[#131](https://github.com/SSBContestRunner/ssb_runner/pull/131)）。
> 日期：2026-12-13
> 分支：`docs/web-uppercase-and-update-banner`（基于 `origin/main@806b5d2`）
> 适用范围：Web 目标（`https://nightly.ssbrunner.com/`、`https://app.ssbrunner.com/`，Flutter 3.50.2 / Chromium 100+）
> 关联文档：[Web 静态部署技术方案](./web_static_deployment_design.md)、[Web Target 手机端不支持方案](./web_phone_unsupported_design.md)
> 设计阶段涉及文件清单：
> - 问题一：`lib/platform/input/`（新增 Web `compositionend` 桥接 port 与 native 空实现）、[lib/ui/main_app/main_app.dart](../../lib/ui/main_app/main_app.dart)、[lib/common/upper_case_formatter.dart](../../lib/common/upper_case_formatter.dart)、[lib/ui/main_page/qso_console.dart](../../lib/ui/main_page/qso_console.dart)、[lib/ui/main_page/first_launch_setup_dialog.dart](../../lib/ui/main_page/first_launch_setup_dialog.dart)、[lib/ui/main_page/settings_sheet.dart](../../lib/ui/main_page/settings_sheet.dart)、[test/upper_case_formatter_test.dart](../../test/upper_case_formatter_test.dart)
> - 问题二：[tool/web/builder/bin/build_web.dart](../../tool/web/builder/bin/build_web.dart)、[web/sw.js](../../web/sw.js)、[web/flutter_bootstrap.js](../../web/flutter_bootstrap.js)、[docs/design/web_static_deployment_design.md](./web_static_deployment_design.md)

---

## 0. 结论摘要

| # | 议题 | 已确认结论 |
|---|---|---|
| 1 | 实测基线 | 实测站点 `https://nightly.ssbrunner.com/`（`v0.4.0 · 806b5d2`，`version.json` 与 `sw.js` 的 `build_id` 为 `071e6d6c0cd1607ad2f663410497f8ea`）。 |
| 2 | 问题一核心根因 | [UpperCaseTextFormatter](../../lib/common/upper_case_formatter.dart#L13-L29) 为保护桌面端 IME 组合态而在 `!newValue.composing.isCollapsed` 时跳过转大写；但 Flutter 3.50.2 Web 引擎的 `CompositionAwareMixin._handleCompositionEnd` 仅清空本地状态而**从未触发 `handleChange`**，Chromium 在 IME 上屏后不再补发 `input` 事件，导致框架永远收不到折叠后的 `composing` 状态。 |
| 3 | 问题一次要诱因 | 四处呼号/交换输入框均未设置 `textCapitalization: TextCapitalization.characters`，Web 隐藏 `<input>` 默认输出 `autocapitalize="off"`，加剧触屏/软键盘与 IME 场景下的小写问题。 |
| 4 | 问题一推荐方案 | 四层协同：**L1** Web 端监听 `document` 冒泡阶段 `compositionend` 并在微任务向 `flt-text-editing-host` 内目标 `<input>`/`<textarea>` 派发合成 `input` 事件（核心闭环）；**L2** `UpperCaseTextFormatter` 组合态外转大写加固；**L3** 补全 `TextCapitalization.characters`；**L4** 失焦与提交边界 `.toUpperCase()` 兜底。 |
| 5 | 问题二核心根因 | [web/sw.js](../../web/sw.js#L98-L128) 对文档导航、`flutter_bootstrap.js` 和新入口 `main.<hash>.js` 实际走 **Network-First / 透传网络**（页面已是新版），但 [web/sw.js](../../web/sw.js#L26-L30) 与 [web/flutter_bootstrap.js](../../web/flutter_bootstrap.js#L80-L119) 仍按 **Cache-First App Shell** 语义运行——只要旧 SW 仍处于 `active` 且新 SW 处于 `waiting`，就无条件弹窗提示「新版本已就绪。刷新」。 |
| 6 | 问题二连带隐患 | 1. **半新半旧资产混用**：旧 SW 控制新版页期间，`SHELL` 内无哈希资产（`AssetManifest*`、`FontManifest*`、`shaders/*`、`fonts/*`、`logo/*`、`callsign/*`）仍走 `cacheFirst`，从旧缓存读取；<br>2. **`ssb-runtime` 缓存泄漏**：新版 `main.<hashB>.js` 落入 `staleWhileRevalidate` 写入 `ssb-runtime`，后续 `activate` 只清理 `ssb-shell-*` 导致旧入口滞留。 |
| 7 | 问题二推荐方案 | **采纳方案 A（Network-First + `build_id` 比对 + 同版本静默接管）**，拒绝方案 B（纯 Cache-First App Shell，因其与 deferred 分包 `main.dart.js_N.part.js` 不带哈希且禁止进 `SHELL` 的策略冲突）。 |
| 8 | 交付与边界 | 建议后续拆分为两个独立 PR 依次落地，并通过自动化测试 + 浏览器人工验收矩阵；本文档所在分支**不修改任何代码**，不改变业务状态机、评分与桌面端原生 IME 修复。 |

---

## 1. 问题一：Web 端呼号输入栏未自动大写

### 1.1 实测现象与复现边界

在 `https://nightly.ssbrunner.com/`（`v0.4.0 · 806b5d2`）上实测各呼号与交换输入栏：

1. **纯英文直接键入（无 IME 组合态）**：
   - 在首次启动配置弹窗（`firstLaunchCallsignField`）、主控制台呼号栏（`call-field`）、对方交换栏（`received-exchange-field`）、设置页电台呼号（`station-callsign`）中，使用 `page.keyboard.type` 直接输入小写字母（如 `ba1abc`、`bg1xyz`、`abc123`），均能即时转为大写 `BA1ABC`、`BG1XYZ`、`ABC123`。
2. **IME 组合态上屏（中文/日文输入法、部分平板软键盘如 Gboard）**：
   - 当输入法先进入 `compositionstart` / `compositionupdate` 组合状态（例如中文拼音输入法未关闭直接输入字母并回车/选词上屏，或软键盘词组联想上屏），`compositionend` 结束后，呼号栏会**保持小写**（或保留未提交的组合态状态），同时界面已显示「自动大写」后缀提示，造成“自动大写失效”的观感。
3. **DOM 属性现状**：
   - 检查 `flt-text-editing-host` 内的隐藏 `<input>` 元素，所有呼号/交换字段均带有 `autocapitalize="off"`。

### 1.2 根本原因剖析

#### 1. 核心根因：应用层等待 `composing` 折叠，但 Flutter 3.50.2 Web 引擎在 `compositionend` 时不通知框架

1. **应用层的合理前提**：
   - 历史提交 `efd9b8b` 为解决 Windows 桌面端中文/日文 IME 输入拼音时“提前重建 `TextEditingValue` 导致拼音字母漏进输入框”的问题，在 [UpperCaseTextFormatter](../../lib/common/upper_case_formatter.dart#L13-L29) 中加入了组合态保护：
     ```dart
     if (!newValue.composing.isCollapsed) {
       return newValue;
     }
     ```
   - 其设计前提是：**组合期间不打断输入法；一旦 IME 结束组合、`composing` 折叠为空区间，Flutter 会再次触发格式化链并将文本转为大写**。
   - 紧随其后的 [FilteringTextInputFormatter.allow](../../lib/ui/main_page/qso_console.dart#L615) 使用 `RegExp('[A-Za-z0-9/]')`（[first_launch_setup_dialog.dart](../../lib/ui/main_page/first_launch_setup_dialog.dart#L147) 与 [settings_sheet.dart](../../lib/ui/main_page/settings_sheet.dart#L1583) 亦同），允许小写字母通过并保留非折叠的 `composing` 区间。

2. **Flutter 3.50.2 Web 引擎的真实缺口**：
   - 在 Flutter SDK Web 引擎源码 `engine/src/flutter/lib/web_ui/lib/src/engine/text_editing/composition_aware_mixin.dart`（L72–L81）中：
     - `_handleCompositionUpdate` 记录 `composingText`；
     - `_handleCompositionEnd` **仅执行** `composingText = null; composingBase = null;`，**从未调用 `handleChange`**；
   - 而在 `engine/src/flutter/lib/web_ui/lib/src/engine/text_editing/text_editing.dart`（L1674–L1708、L1792–L1817）中，`DefaultTextEditingStrategy` 仅订阅 DOM 的 `input` 与 `selectionchange` 来调用 `handleChange` 并向框架发送 `TextInputClient.updateEditingState`。

3. **Chromium IME 事件时序下的静默卡死**：
   - 按照 W3C UI Events Level 3 规范，Chromium 在 IME 确认上屏时的典型事件顺序是：
     `compositionupdate` → `input (isComposing: true)`（此时 `composingText` 仍非空，`UpperCaseTextFormatter` 跳过）→ `compositionend`。
   - **在 `compositionend` 之后，Chromium 不会再额外派发一次 `input` 事件**；且光标位置未发生变化，因此也不会触发 `selectionchange`。
   - 结果：Flutter 框架层的 `EditableText._formatAndSetValue`（`packages/flutter/lib/src/widgets/editable_text.dart` L4759–L4779）永远收不到 `composing: TextRange.empty`，`textCommitted` 保持为 `false`，`UpperCaseTextFormatter` 不会再次被调用。文本最终以**小写状态**（甚至带残留的组合态下划线）停留在输入框以及业务状态（`ContestInputHandler.hisCall`、电台呼号设置）中。

```mermaid
sequenceDiagram
    participant IME as Chromium IME
    participant DOM as 隐藏 <input>
    participant Engine as Flutter Web Engine<br/>(DefaultTextEditingStrategy)
    participant Framework as EditableText &<br/>UpperCaseTextFormatter

    Note over IME,Framework: 现状（缺陷路径）：compositionend 后无 input 事件
    IME->>DOM: compositionupdate ("bg")
    IME->>DOM: input (isComposing=true, value="bg")
    DOM->>Engine: handleChange()
    Engine->>Framework: updateEditingValue("bg", composing=0..2)
    Framework->>Framework: !composing.isCollapsed -> 跳过转大写
    IME->>DOM: compositionend ("bg" 已上屏)
    DOM->>Engine: _handleCompositionEnd() -> 仅清空 composingText=null
    Note right of Engine: 未调用 handleChange()，且无后续 input/selectionchange
    Note right of Framework: 文本永久停留在小写 "bg"，composing 未折叠

    Note over IME,Framework: 修复后路径：L1 补发合成 input 事件
    IME->>DOM: compositionend
    DOM->>Engine: _handleCompositionEnd() -> composingText=null (目标元素先执行)
    DOM->>Engine: L1 冒泡监听捕获 -> microtask dispatchEvent(Event('input'))
    Engine->>Engine: handleChange() 读出 composing=(-1,-1) != lastEditingState
    Engine->>Framework: updateEditingValue("bg", composing=TextRange.empty)
    Framework->>Framework: textCommitted=true -> UpperCaseTextFormatter -> "BG"
    Framework->>Engine: setEditingState("BG") 回写 DOM 与 UI
```

#### 2. 次要诱因：缺失 `textCapitalization: TextCapitalization.characters`

- 当前四处涉及呼号与字母数字交换的输入框：
  1. [QsoConsole / _QsoField](../../lib/ui/main_page/qso_console.dart#L754-L764)（`call-field` 与 `received-exchange-field`）
  2. [FirstLaunchSetupDialog](../../lib/ui/main_page/first_launch_setup_dialog.dart#L138-L148)（`firstLaunchCallsignField`）
  3. [SettingsSheet / _CallsignField](../../lib/ui/main_page/settings_sheet.dart#L1575-L1585)（`station-callsign`）
  4. [SettingsSheet / _StationExchangeFieldInput](../../lib/ui/main_page/settings_sheet.dart#L1653-L1665)（非纯数字交换项）
- 上述 `TextField` 均未传 `textCapitalization`，按 Flutter 默认值 `TextCapitalization.none`，Web 引擎会在 `TextCapitalizationConfig.setAutocapitalizeAttribute` 中输出 `autocapitalize="off"`。在能通过桌面门禁的触屏/平板设备上，软键盘默认给出小写键盘，并更容易以 IME 组合态输入英文，放大核心缺陷的命中率。

### 1.3 推荐修复方案（四层协同）

#### L1（核心）：Web 端 `compositionend` 合成 `input` 补发桥

1. **模块落点**：在 `lib/platform/input/` 下新增平台隔离接口与实现（例如 `composition_flush.dart` / `composition_flush_web.dart` / `composition_flush_native.dart`，或在 `text_input_focus*.dart` 同目录中统一暴露 `installWebCompositionFlush()`），在 [main_app.dart](../../lib/ui/main_app/main_app.dart) 启动阶段安装一次（Native 端为空操作）。
2. **工作机制**：
   - 在冒泡阶段注册 `web.document.addEventListener('compositionend', ...)`：
     - 因为 Flutter 引擎将 `_compositionEndListener` 直接绑定在具体 `<input>` / `<textarea>` 上，事件按 DOM 冒泡顺序先触发目标元素上的 `_handleCompositionEnd()`（将 `composingText` 与 `composingBase` 清为 `null`），随后才冒泡到 `document`。
   - 在监听回调中做严格守卫：
     - 仅当 `event.target` 是 `web.HTMLInputElement` 或 `web.HTMLTextAreaElement`，且 `target.closest('flt-text-editing-host') != null` 时才处理（避免干扰页面中如 Turnstile 或第三方 iframe 外的 DOM 元素）。
   - 通过 `Future.microtask`（检查 `target.isConnected` 后）向 `target` 派发一次原生合成事件：`target.dispatchEvent(web.Event('input'))`。
3. **幂等性与安全性证明**：
   - **若某浏览器或未来 Flutter 版本已在 `compositionend` 后自发触发过 `input`**：在 `DefaultTextEditingStrategy.handleChange()`（`text_editing.dart#L1810`）中，存在精确判等 `if (newEditingState != lastEditingState)`（其中 `EditingState.==` 比较 `text`、`minOffset`、`maxOffset`、`composingBaseOffset`、`composingExtentOffset`）。此时两者完全相等，合成 `input` 会立即短路为 no-op，不产生重复 `onChanged`。
   - **若浏览器未补发 `input`（当前 Chromium 行为）**：`lastEditingState` 的 `composing` 为 `0..N`，而本次 `handleChange` 读出的 `newEditingState` 的 `composing` 为 `-1..-1`，`newEditingState != lastEditingState` 成立，稳定触发 `EditableText.updateEditingValue` → `textCommitted = true` → 走完整 `inputFormatters` 链（`UpperCaseTextFormatter` 转大写 + `LengthLimitingTextInputFormatter` + `FilteringTextInputFormatter`）→ 触发 `onChanged` → `setEditingState` 将大写结果同步回 DOM。
   - **作用范围**：一次性覆盖全应用所有 `TextField`（控制台呼号/交换、首启弹窗、设置页呼号/自定义交换），不修改任何 Flutter SDK 文件。

#### L2：`UpperCaseTextFormatter` 区间外转大写加固

- 在 [lib/common/upper_case_formatter.dart](../../lib/common/upper_case_formatter.dart#L13-L29) 中保持组合区间内（`composing.textInside`）原样不动；
- 但当 `!newValue.composing.isCollapsed && newValue.isComposingRangeValid` 时，如果 `composing` 区间**之前**（`textBefore`）或**之后**（`textAfter`）存在小写字母，仅对非组合片段执行 `.toUpperCase()` 并保留原始 `selection` 与 `composing` 区间（因为 `.toUpperCase()` 在 ASCII 场景不改变字符长度）。这样即使上一段已提交字符紧邻下一段正在组合的字符，也不会出现前段漏转小写的情况。

#### L3：补全 `textCapitalization: TextCapitalization.characters`

- 为 [qso_console.dart](../../lib/ui/main_page/qso_console.dart#L681-L764) 的 `_QsoField` 增加可选参数 `this.textCapitalization = TextCapitalization.none`；
- 将以下输入框全部显式设置为 `TextCapitalization.characters`：
  1. `call-field`（[qso_console.dart#L604](../../lib/ui/main_page/qso_console.dart#L604)）
  2. `received-exchange-field`（[qso_console.dart#L644](../../lib/ui/main_page/qso_console.dart#L644)）
  3. `firstLaunchCallsignField`（[first_launch_setup_dialog.dart#L138](../../lib/ui/main_page/first_launch_setup_dialog.dart#L138)）
  4. `station-callsign`（[settings_sheet.dart#L1575](../../lib/ui/main_page/settings_sheet.dart#L1575)）
  5. `_StationExchangeFieldInput`（[settings_sheet.dart#L1653](../../lib/ui/main_page/settings_sheet.dart#L1653)，当 `!field.numeric` 时设为 `TextCapitalization.characters`，数字字段维持 `TextCapitalization.none`）

#### L4：失焦与提交边界兜底

- 在呼号/交换输入框的 `FocusNode` 失焦（`!node.hasFocus`）时，若 `controller.value.text` 仍含小写字符或残留非折叠 `composing`（例如在极端 IME 状态下直接点击按钮切走焦点），将其规范化为 `text.toUpperCase()` 与 `composing: TextRange.empty`，并同步回调 `onChanged`；
- 在 [first_launch_setup_dialog.dart](../../lib/ui/main_page/first_launch_setup_dialog.dart) 的 `_submit()` 提交前对呼号再做一次 `.trim().toUpperCase()` 兜底。

### 1.4 回归与兼容性约束

1. **严格保留 Windows 桌面端 IME 修复（`efd9b8b`）**：组合区间内的字符（例如拼音 `ni`）绝对不能被 `UpperCaseTextFormatter` 改写，确保在呼号栏误开中文输入法时不会炸出成串拼音字母。
2. **保留 `immersive_input_web.dart` 对 IME 的保护**：[immersive_input_web.dart](../../lib/platform/input/immersive_input_web.dart#L29-L36) 中 `event.isComposing || event.keyCode == 229` 的放行逻辑保持不变，确保 `Space` 选词上屏与 `compositionend` 链路互不冲突。
3. **禁止在组合中反向写回 `_controller.text`**：参考 [settings_sheet.dart#L1571-L1573](../../lib/ui/main_page/settings_sheet.dart#L1571-L1573)，确保 `onChanged` 与外部状态回填不会在 IME 组合期间覆写控制器文本。

---

## 2. 问题二：界面已显示新版元素却仍提示「新版本已就绪。刷新」

### 2.1 实测现象与触发链路

1. **线上实测事实（`https://nightly.ssbrunner.com/`）**：
   - 当前部署页面左上角与设置 → 系统 →「构建与频道」已正确显示最新构建元素 `v0.4.0 · 806b5d2`；
   - `/version.json`（HTTP 200）与 `/sw.js`（HTTP 200）的 `build_id` / `VERSION` 均为 `071e6d6c0cd1607ad2f663410497f8ea`（`git_commit_short: 806b5d2`）。
   - 然而，对于此前访问过旧版本 `A` 的浏览器会话，在更新部署版本 `B` 后重新打开或刷新页面时，页面主体已经渲染出版本 `B` 的内容（包括新 commit hash），顶部却依然弹出横幅 `新版本已就绪。刷新`（`#ssb-update`）。
2. **精确触发链路**：

```mermaid
sequenceDiagram
    participant Browser as 浏览器页面
    participant SWA as 旧 Service Worker (A)<br/>active controller
    participant Net as Cloudflare Edge<br/>(版本 B)
    participant SWB as 新 Service Worker (B)

    Note over Browser,SWA: 用户此前访问过版本 A，浏览器由 SW A 控制
    Browser->>SWA: GET / (navigate)
    SWA->>Net: navigationResponse -> Network-First
    Net-->>Browser: 返回新版 B 的 index.html
    Browser->>SWA: GET /flutter_bootstrap.js
    SWA->>Net: isVolatileShell -> Network-First
    Net-->>Browser: 返回新版 B 的 flutter_bootstrap.js (含 main.hashB.js)
    Browser->>SWA: GET /main.hashB.js
    SWA->>Net: 不在 SHELL 中 -> staleWhileRevalidate (缓存未命中)
    Net-->>Browser: 返回新版 B 的 main.hashB.js
    Note over Browser: 首帧渲染完成：界面已显示新版 B 的 commit hash 等全部新元素！
    Browser->>SWB: 首帧后 registerServiceWorker() 拉取 /sw.js
    SWB->>SWB: install() 预缓存 ssb-shell-B<br/>因 self.registration.active (SW A) 存在，不调用 skipWaiting()
    Note over SWB: SW B 停留在 waiting (installed) 状态
    SWB-->>Browser: updatefound / registration.waiting
    Browser->>Browser: flutter_bootstrap.js 无条件调用 ssb.updateReady()<br/>弹出【新版本已就绪。刷新】！
```

3. **手动刷新无法消解**：
   - 如果用户没有点击横幅中的「刷新」（该按钮会发送 `SKIP_WAITING`），而是自己按 F5 / Cmd+R 刷新页面，Chromium 在仍有受控标签页存活时不会自动淘汰旧的 `SW A`，`SW B` 会继续停留在 `waiting` 状态，导致每次手动刷新都会再次加载新版页面并再次弹出「新版本已就绪。刷新」。

### 2.2 根本原因与连带隐患

1. **核心机制矛盾：Fetch 策略是 Network-First，但更新提示逻辑沿用了 Cache-First App Shell 假设**
   - [web/sw.js](../../web/sw.js#L98-L128) 与 [web/sw.js](../../web/sw.js#L146-L156) 让 `navigate`（`index.html`）与 `flutter_bootstrap.js` 走 `networkFirst`，且新的哈希入口 `main.<hashB>.js` 不在 `SW A` 的 `SHELL` 中也会从网络直接加载，因此页面本身已是**最新版本 B**；
   - 与此同时，[web/sw.js](../../web/sw.js#L26-L30) 阻止更新后的 `SW B` 自动接管（`if (!self.registration.active) await self.skipWaiting()`），而 [web/flutter_bootstrap.js](../../web/flutter_bootstrap.js#L95-L114) 只要看到 `registration.waiting` 或 `worker.state === 'installed' && navigator.serviceWorker.controller`，就**不核对当前页面到底运行着哪个版本**而直接弹出更新横幅。

2. **连带隐患 1：半新半旧壳资产混用（Mixed-Version Shell Assets）**
   - 在 `SW A` 仍控制着新版 `B` 页面期间，[web/sw.js](../../web/sw.js#L122-L125) 对所有位于 `SHELL` 中但**未列入 `isVolatileShell`** 的无内容哈希资源走了 `cacheFirst(SHELL_CACHE)`；
   - 这批文件在 [build_web.dart](../../tool/web/builder/bin/build_web.dart#L731-L763) 中包含：`assets/AssetManifest.bin`、`assets/AssetManifest.bin.json`、`assets/FontManifest.json`、`assets/shaders/*`、`assets/fonts/*`、`assets/assets/logo/*`、`assets/assets/callsign/*`、`assets/packages/cupertino_icons/*`、`assets/packages/material_ui/*`、`icons/*`、`favicon.png`。
   - 于是新版 `main.<hashB>.js` 实际运行在旧版 `ssb-shell-A` 缓存的 Manifest、着色器、Logo、呼号库之上，存在潜在运行时资源不匹配风险。

3. **连带隐患 2：`ssb-runtime` 缓存污染与泄漏**
   - 当 `SW A` 控制页面加载版本 `B` 时，新版 `main.<hashB>.js`、`drift_worker.<hashB>.js`、`sqlite3.<hashB>.wasm`、`noise_bed_worker.<hashB>.js` 不在 `SW A` 的 `SHELL` 清单中，因而落入兜底分支 `staleWhileRevalidate(request)`（[web/sw.js#L127](../../web/sw.js#L127)），被写入永久缓存 `ssb-runtime`；
   - 而 `activate` 事件（[web/sw.js#L36-L41](../../web/sw.js#L36-L41)）只删除旧的 `ssb-shell-*`，从不清理 `ssb-runtime` 中的旧入口文件，长期运行会不断累积废弃 JS/WASM。

### 2.3 方案对比与选型结论

| 维度 | 方案 A（**采纳**）：Network-First + `build_id` 比对 + 同版本静默接管 | 方案 B（不采纳）：纯 Cache-First App Shell |
|---|---|---|
| 核心思路 | 维持当前 Network-First 架构让用户打开即见新版；构建期将 `build_id` 写入页面，前端比对页面与 `waiting` SW 的版本，同版本静默接管且不弹窗不刷新，仅旧页遇到新部署时才弹窗 | `navigationResponse` 与全部 `SHELL` 资产改回 `cacheFirst`，回访先展示旧版 A，等 SW B 装好后再弹「新版本已就绪。刷新」，点击刷新再切到新版 B |
| 与 deferred 分包兼容性 | **天然兼容**：新页面配新入口配新 `main.dart.js_N.part.js` | **存在架构冲突**：[build_web.dart#L552-L556](../../tool/web/builder/bin/build_web.dart#L552-L556) 与 [#L913-L917](../../tool/web/builder/bin/build_web.dart#L913-L917) 因 Flutter 3.50 `--web-content-hash` 限制而保持 `part.js` 无哈希且禁止进 `SHELL`；若用户运行旧壳期间服务端已覆盖新版 `part.js`，按需加载设置页/键盘参考会拉到错配分包而报错 |
| Nightly 用户体验 | 每次打开/刷新即直接是最新部署，无多余提示与二次刷新 | 每次 Nightly 部署后首次打开看到的仍是旧版，必须多点一次「刷新」 |
| 离线可用性 | 保留：`networkFirst` 失败回退 `SHELL_CACHE` | 保留 |
| 结论 | **采纳** | **不采纳** |

### 2.4 推荐修复方案详细设计（方案 A）

#### 1. 构建期将 `build_id` 注入 `index.html`（[tool/web/builder/bin/build_web.dart](../../tool/web/builder/bin/build_web.dart)）

- 在 `_writeIndexPreloads`（[build_web.dart#L589-L629](../../tool/web/builder/bin/build_web.dart#L589-L629)）生成 `window.__ssbPreloads` 时，使用同一份 `_buildId(out)` 同步注入全局构建标识：
  ```html
  <script>
    window.__ssbBuildId = "<buildId>";
    window.__ssbPreloads = ...;
  </script>
  ```
- 使 `index.html`（`window.__ssbBuildId`）、`version.json`（`build_id`）与 `sw.js`（`const VERSION`）三者严格同源；
- 在 `_validate`（[build_web.dart#L845-L985](../../tool/web/builder/bin/build_web.dart#L845-L985)）中新增断言：校验构建产物 `index.html` 包含 `window.__ssbBuildId`，且其值与 `version.json['build_id']`、`sw.js` 中的 `VERSION` 完全一致。

#### 2. Service Worker 版本协议、非哈希壳资产一致化与缓存隔离（[web/sw.js](../../web/sw.js)）

1. **扩展 `message` 通道协议**：
   - `{ type: 'GET_VERSION' }`：通过 `event.ports[0]?.postMessage({ version: VERSION })` 返回当前 worker 的 `VERSION`；
   - `{ type: 'SKIP_WAITING' }`：保持既有行为，立即调用 `self.skipWaiting()`（用于用户明确点击横幅「刷新」按钮）；
   - `{ type: 'SKIP_WAITING_IF_SAFE' }`：在准备静默接管前先通过 `event.waitUntil` 检查 `await self.clients.matchAll({ type: 'window', includeUncontrolled: true })`（waiting worker 自身不控制任何客户端，`includeUncontrolled: false` 会恒返回空列表，导致多标签页被强制接管）：
     - 仅当同一 scope 下打开的窗口数量 `<= 1`（或全部受控页面可安全过渡）时调用 `self.skipWaiting()`；
     - 若存在其他正在运行的旧版标签页，则暂不强制抢占控制权（等所有标签页关闭或刷新时由浏览器自然完成激活），避免静默接管影响其他标签页中可能混用旧资源的会话。

2. **修复半新半旧壳资产混用**：
   - 将 `SHELL` 中所有无内容哈希、随每次构建可能更新的资产全部纳入 `isVolatileShell(pathname)`，改走 `networkFirst(request, SHELL_CACHE)`（在 [web/_headers](../../web/_headers) 下这些路径均已配置 `must-revalidate`，版本未变时 Cloudflare 边缘命中 ETag 仅返回轻量的 304，离线时仍由 `SHELL_CACHE` 兜底）：
     - `index.html`、`flutter_bootstrap.js`、`flutter.js`、`manifest.json`、`version.json`、`favicon.png`
     - `main.dart.js_*.part.js`
     - `canvaskit/`
     - `assets/packages/flutter_soloud/web/`
     - `assets/AssetManifest` 开头文件、`assets/FontManifest` 开头文件
     - `assets/shaders/`、`assets/fonts/`、`assets/assets/logo/`、`assets/assets/callsign/`
     - `assets/packages/cupertino_icons/`、`assets/packages/material_ui/`、`icons/`
   - 仅以下真正内容哈希不可变（或按规则缓存）的资源保留 `cacheFirst`：
     - 当前 `SHELL` 中的内容哈希文件：`main.<hash>.js`、`sqlite3.<hash>.wasm`、`drift_worker.<hash>.js`、`noise_bed_worker.<hash>.js`；
     - `assets/voice_packs/*.bin`（内容哈希，写入 `RUNTIME_CACHE`）与 `assets/assets/voice/*`（按需懒加载写入 `RUNTIME_CACHE`）。

3. **消除 `ssb-runtime` 缓存污染**：
   - 在 `fetch` 事件路由中，位于 `isShell(url.pathname)` 之后、兜底 `staleWhileRevalidate` 之前，识别所有不属于当前 SW `SHELL` 的带哈希根资产（匹配 `/^(main|drift_worker|noise_bed_worker)\.[0-9a-f]{8}\.js$|^sqlite3\.[0-9a-f]{8}\.wasm$/`）：
     - 直接 `return;`（或 `event.respondWith(fetch(request))`）交由浏览器原生 HTTP 缓存处理（`web/_headers` 已为它们配置 `max-age=31536000, immutable`），不再写入 `ssb-runtime`。

#### 3. 前端版本比对、安全重载与长开页感知（[web/flutter_bootstrap.js](../../web/flutter_bootstrap.js)）

1. **引入显式用户重载门控 `userRequestedReload`**：
   - 仅当用户主动点击更新横幅的「刷新」按钮时将 `userRequestedReload = true`；
   - `controllerchange` 监听器必须校验 `if (!hadController || !userRequestedReload || reloading) return;` 后再执行 `location.reload()`。这样静默 `skipWaiting()` 或多标签页更新切换控制权时，绝不会意外刷新正在进行训练的页面。

2. **通过 `MessageChannel` 核对 `waiting` worker 版本**：
   - 在 `offerUpdate(worker)` 中先向 `worker` 发送 `{ type: 'GET_VERSION' }`（附带 `MessageChannel` 与约 `1500 ms` 超时兜底）：
     - 设当前页面注入的构建号 `var pageBuildId = window.__ssbBuildId || '';`
     - **分支 1（当前页已是同版本：`pageBuildId && workerVersion === pageBuildId`）**：
       - **不调用 `ssb.updateReady(...)`**（完全不弹提示）；
       - 向 `worker` 发送 `{ type: 'SKIP_WAITING_IF_SAFE' }`，在安全前提下完成静默接管。
     - **分支 2（当前页确实落后于新 SW：`pageBuildId && workerVersion && workerVersion !== pageBuildId`）**：
       - 弹出 `ssb.updateReady(...)`；用户点击「刷新」时设置 `userRequestedReload = true` 并发送 `{ type: 'SKIP_WAITING' }`，随后触发 `controllerchange` 刷新到完整新版。
     - **分支 3（降级兜底：无 `pageBuildId` 如 `flutter run` 开发模式，或通信超时/未响应）**：
       - 若 `pageBuildId` 为空（非 `build_web.dart` 产物），不弹误报或维持保守行为；若线上存在 `pageBuildId` 但老版本 SW 尚不支持 `GET_VERSION`（超时期满），仅本次保守显示 `ssb.updateReady`，升级一次到新 SW 后即永久进入版本核对轨道。

3. **补齐长开标签页的更新感知**：
   - 由于新开/刷新页面已直接拿到最新版，更新横幅真正发挥价值的核心场景是**用户长期开着旧标签页不关，期间 Nightly/Stable 发布了新版本**；
   - 在 `registerServiceWorker` 成功后监听 `document.addEventListener('visibilitychange', ...)`：当标签页切回 `visible` 且距上次检查超过节流间隔（如 `10 分钟`）时，调用 `registration.update().catch(function () {})`。一旦后台检测到新 `sw.js` 安装就绪，因当前页 `pageBuildId !== workerVersion`，横幅就会准确出现并引导刷新。

#### 4. 设计文档同步

- 实施代码时同步修订 [web_static_deployment_design.md](./web_static_deployment_design.md) 的 §6.2、§6.3 与 §11，补充说明：为何采用 Network-First + `build_id` 比对静默接管，而非 Cache-First App Shell。

---

## 3. 实施拆分与验证矩阵

### 3.1 建议实施拆包（2 个独立 PR）

| 序号 | 建议 PR 主题 | 涵盖改动 | 独立可测性 |
|---|---|---|---|
| PR 1 | `fix(web): flush IME compositionend for auto-uppercase callsign fields` | L1 Web `compositionend` 桥接 + L2 `UpperCaseTextFormatter` 区间外加固 + L3 `TextCapitalization.characters` + L4 失焦/提交兜底 | 完整单测 + Widget 测试 + Web 浏览器 IME 实测 |
| PR 2 | `fix(web): align service worker update banner with page build_id` | `build_web.dart` 注入与校验 `window.__ssbBuildId` + `sw.js` `GET_VERSION`/`SKIP_WAITING_IF_SAFE` 与非哈希壳/runtime 缓存修正 + `flutter_bootstrap.js` 版本比对与节流更新检查 + 更新部署设计文档 | `build_web.dart` 产物校验 + 本地静态服务跨版本切换浏览器验证 |

### 3.2 验证与回归矩阵

| # | 验证项 | 覆盖目标 | 通过标准 |
|---|---|---|---|
| 1 | `flutter analyze --fatal-infos` & `dart analyze --fatal-infos`（`tool/web/builder`） | 静态分析零警告 | 全部 0 issue |
| 2 | `flutter test`（含新增 `UpperCaseTextFormatter` 区间外大小写、`_QsoField`/`FirstLaunchSetupDialog`/`SettingsSheet` `textCapitalization` 与失焦兜底单测） | 逻辑与 Widget 回归 | 全部通过，且原 Windows 桌面 IME 测试（`does not touch text while the IME is composing`）持续通过 |
| 3 | Chrome/Edge Web 实测（macOS & Windows 中文拼音 / 日文 IME + 纯英文键盘） | 问题一端到端 | 在呼号栏、对方交换栏、首启弹窗呼号、设置电台呼号中使用中文输入法输入字母并回车/空格上屏后，均立即自动转为大写，且无拼音字母泄露或组合下划线残留；`autocapitalize="characters"` 正确输出到隐藏 `<input>` |
| 4 | `dart run tool/web/builder/bin/build_web.dart` 产物校验 | 问题二构建链路 | `index.html`、`version.json`、`sw.js` 三处 `build_id` 完全一致，`flutter_service_worker.js` 不存在，无多余文件残留 |
| 5 | 本地静态服务跨版本部署模拟（Build A → Build B） | 问题二全部场景 | 1. **访问过 A 后首次打开/刷新 B**：界面显示 B 的 commit hash，**不弹出**「新版本已就绪」，且单标签页下 `SW B` 静默接管；<br>2. **A 长期打开，后台发布 B 后切回标签页**：触发节流 `update()` 后正常弹出「新版本已就绪。刷新」，点击后重载至 B；<br>3. **Tab 1 跑旧版 A 训练中 + Tab 2 打开新版 B**：Tab 2 不弹窗且不强制刷新/打断 Tab 1；<br>4. **离线断网重试**：已缓存页可正常从 `SHELL_CACHE` 打开且 COOP/COEP 隔离不丢失；<br>5. **`ssb-runtime` 检查**：仅含语音/语音包，不再残留旧 `main.*.js` |

---

## 4. 非目标与约束边界

- 本文档所在分支仅用于固化技术分析与设计结论，**不修改任何代码、脚本、工作流或配置**；
- 不改变竞赛核心状态机转移逻辑、评分规则、录音复盘数据结构与语音加载管线；
- 不回退或修改桌面端既有的 IME 保护逻辑；
- 不改变 `web/index.html` 手机端零浪费拦截门禁与 `deferred as` 延迟分包策略。
