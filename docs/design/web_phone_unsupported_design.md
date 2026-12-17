# Web Target 手机端不支持技术方案：入口门禁、零浪费加载与引导页设计

> 状态：已实施（2026-12-06）
> 分支：`docs/web-phone-unsupported`（基于 `main@9d92cf2`）
> 日期：2026-12-06
> 适用范围：Flutter Web 静态部署与本地调试入口（`web/index.html`、`web/flutter_bootstrap.js`、`tool/web/builder/bin/build_web.dart`）
> 关联文档：[Web 静态部署技术方案](./web_static_deployment_design.md)、[Web 端音频延迟调优方案](./web_audio_latency_design.md)、[Web 音频提示设计](./web_audio_alert_design.md)

---

## 0. 结论摘要

| # | 议题 | 结论 |
|---|---|---|
| 1 | 需求目标 | 明确拦截通过手机浏览器访问 Web Target 的用户，避免在缺乏物理快捷键与窄屏条件下进入不可用界面、浪费蜂窝流量或产生无效崩溃上报。 |
| 2 | 支持边界（方案 B） | **仅拦截手机，放行平板**：手机（iOS/Android/鸿蒙等及手机 WebView）统一在第一道门禁拦截；平板电脑（具体为 Chromium 100+ 的 Android 平板）放行通过手机门禁。iPad 因全线采用 WebKit 且构建已裁剪全量 CanvasKit，会在第二道桌面浏览器内核门禁被拦截。 |
| 3 | 主门禁与纵深防御 | **`web/index.html` `<head>` 同步内联门禁为主、`web/flutter_bootstrap.js` 兜底为辅**：收到 HTML 后立即执行纯函数 `evaluateSupport()`，不通过则零加载直接渲染拦截页，同时兼容 `flutter run -d chrome` 本地开发。 |
| 4 | 零浪费加载改造 | 将 `tool/web/builder/bin/build_web.dart` 的静态 `<link rel="preload">` 改为注入 JSON 清单 `window.__ssbPreloads`，并将 `init_soloud.js` 与 `flutter_bootstrap.js` 改为门禁通过后动态注入。手机端首访流量从 **~3.6–4 MB** 降至 **~4–5 KB（仅 HTML）**。 |
| 5 | 拦截页交互与引导 | 延续 `#0B2A4A` 品牌视觉与四语字典（`en` / `zhHans` / `zhHant` / `ja`），提供**「复制链接」**（含内嵌 WebView 降级方案）与**「访问官网」**（跳转 `https://ssbrunner.com/`）；不提供 UI“仍要继续”绕过开关。 |
| 6 | 不改范围 | 不新增 Cloudflare Worker 拦截层、不修改 Flutter Dart 业务布局与 `_ConsoleGrid` 横向滚动逻辑、不改动 `README`/代码文件（本文档为纯设计落盘）。 |

---

## 1. 背景与现状问题

### 1.1 为什么 Web Target 不支持手机端

1. **强依赖桌面物理键盘交互**：训练控制台围绕 `F1–F12` 功能键、`Space`、`Tab` 与 `Enter` 构建；Web 端通过 [`installTrainingKeyGuard`](../../lib/platform/input/immersive_input_web.dart#L23-L42) 在 `keydown` 阶段拦截浏览器默认快捷键以保证竞赛操作连贯性。手机触屏无 `F1–F12` 按键，且弹出系统软键盘会严重遮挡呼号日志与控制区。
2. **高密度宽屏控制台布局**：应用最小内容区基线为 `Size(1108, 772)`（见 [`kMinWindowContentSize`](../../lib/ui/main_app/window_geometry.dart#L26)），主控制台网格 [`_ConsoleGrid`](../../lib/ui/main_page/main_page.dart#L143-L174) 的最小可读宽度为 `minWidth = 1000`（低于 `1000` 时在桌面窄窗口下退化为横向滚动）。在 360–430 dp 宽度的手机竖屏上操作体验不可用。
3. **只承诺桌面 Chromium 100+ 运行时**：如 [Web 静态部署方案](./web_static_deployment_design.md#L113-L134) 与 [README](../../README.md#L41) 所述，Web 产物已裁剪全量 `canvaskit.wasm`（仅保留 `canvaskit/chromium/`）及单线程 SoLoud WASM（仅保留 COOP/COEP 下的 `mt` 多线程 AudioWorklet）。手机端高频后台切换、微信/QQ 内置 WebView 环境和移动端音频焦点行为均未纳入支持与回归矩阵。

### 1.2 现状代码的两处缺口

1. **只拦浏览器内核，未拦手机设备，且对 iPhone 文案误导**
   - 当前 [`isUnsupportedBrowser()`](../../web/flutter_bootstrap.js#L29-L35) 仅检测 `CriOS|FxiOS|EdgiOS|OPiOS`、`Firefox/`、非 Chromium `Safari/` 以及 `chromiumVersion() < 100`。
   - **Android 手机**（Chrome、Edge、Samsung Internet、微信/QQ Android WebView 等）全部能通过该检查并完整启动 Flutter 应用。
   - **iPhone** 虽被 `CriOS`/`Safari` 间接地拦截，但看到的是 `unsupported` 提示（[web/index.html](../../web/index.html#L146-L185)）——“需要 Chrome 或 Edge 100 以上版本，请在本机使用桌面版”，对手机用户并不准确。

2. **拦截时机过晚，手机端仍白白下载 ~3.6–4 MB 资源**
   - [tool/web/builder/bin/build_web.dart](../../tool/web/builder/bin/build_web.dart#L477-L503) 会在 [web/index.html](../../web/index.html#L41) 的 `<!--SSB_PRELOADS-->` 处静态注入 6 个 `<link rel="preload">`（`main.<hash>.js`、`canvaskit.js`、`canvaskit.wasm`、`sqlite3.<hash>.wasm`、`drift_worker.<hash>.js`、`libflutter_soloud_plugin_mt.wasm`）。
   - 同时 [web/index.html](../../web/index.html#L294-L295) 静态挂载了 `init_soloud.js` 与 `flutter_bootstrap.js`。
   - 浏览器 HTML 预加载扫描器（Preload Scanner）会在 `flutter_bootstrap.js` 执行前就把上述 WASM/JS 全部发起并发下载，导致任何被拒绝的移动设备或非支持浏览器依然消耗约 3.6–4 MB 流量。

---

## 2. 架构选型（四层拦截方案对比）

| 拦截层 | 实现方式 | 结论 | 决策依据 |
| --- | --- | --- | --- |
| **Cloudflare 边缘层**（Worker / WAF） | 根据 `User-Agent` / `Sec-CH-UA-Mobile` 在边缘直接返回阻断 HTML | **不采纳** | 当前 [`wrangler.jsonc`](../../deploy/cloudflare/web/wrangler.jsonc#L8-L11) 使用纯 Workers Static Assets（静态资产请求免费且不计配额）；引入前置 Worker 会消耗免费版 10 万/日请求配额、引入 `Vary: User-Agent` 缓存分裂、无法读取 `matchMedia(pointer/hover)` 识别“请求桌面版网站”的手机，且无法覆盖本地开发。 |
| **`web/index.html` `<head>` 同步内联门禁** | 在预加载和脚本标签之前同步执行设备与浏览器检查 | **采纳（主门禁）** | 零额外 RTT、纯静态可缓存、手机端总下载量由 **~3.6–4 MB 降至 ~4–5 KB**；可同时使用 UA-CH、`User-Agent`、`screen` 与 CSS Media Queries；生产与本地调试统一生效。 |
| **`web/flutter_bootstrap.js` 兜底检查** | 调用同一判定函数 `window.__ssb.evaluateSupport()` | **采纳（纵深防御）** | 若出现异常加载路径，仍能在初始化 CanvasKit 与注册 Service Worker 前拦截退出，与主门禁共享同一套逻辑无重复实现。 |
| **Flutter Dart 运行时** | 在 `MainApp` 中按 `MediaQuery.sizeOf(context).width` 拦截 | **不用于手机拦截** | 等到 Dart 执行时 4 MB+ 资源已下载并初始化完成；同时桌面端用户将窗口拖窄或分屏时不应销毁正在进行中的 QSO 训练，继续保留 [`_ConsoleGrid`](../../lib/ui/main_page/main_page.dart#L151-L174) 的横向滚动兜底。 |

---

## 3. 支持边界与多信号检测策略（方案 B）

### 3.1 范围界定（已确认：方案 B）

- **拦截对象**：所有**手机端**浏览器与 App 内置 WebView（iOS / Android / 鸿蒙 / 其他移动 OS）。
- **放行对象**：
  - 桌面端（Windows / macOS / Linux / ChromeOS）Chromium 100+ 浏览器；
  - 平板设备在手机门禁阶段予以放行（继续进入第二道浏览器内核检查）。

### 3.2 方案 B 下的已知边界行为

在方案 B（仅拦截手机、放行平板）的规则下，以下三类设备的行为需要明确写入验收预期：

1. **Android 平板（Chrome / Edge 100+）**
   - 在 Chromium 标准 UA 中不含 `Mobile` 标识且 `userAgentData.mobile === false`，可通过手机门禁与浏览器门禁并正常进入训练界面（适合配合横屏及外接物理键盘使用；竖屏或窄屏由 `_ConsoleGrid` 横向滚动承接）。
2. **iPad（iPadOS Safari / Chrome / Edge）**
   - 在第一道手机门禁中识别为平板并放行；但由于 iPadOS 上所有浏览器底层均强制使用 WebKit，且构建产物已删除全量 `canvaskit.wasm`，因此会在第二道浏览器门禁以 `unsupportedBrowser`（需要桌面端 Chrome / Edge 100+ 或使用桌面版）被拦截，**不会**错误提示“不支持手机”。
3. **折叠屏手机**
   - 折叠态（外屏）：UA 含 `Mobile`、`userAgentData.mobile === true` 且屏幕短边通常 `<= 440 px`，直接命中手机门禁被拦截。
   - 展开态（内屏）：随厂商浏览器与系统的形态声明而定——若系统保持手机模式（`Mobile` / `mobile: true`），继续作为手机拦截；若系统/浏览器切换为平板形态（无 `Mobile`、`mobile === false` 且屏幕短边 `> 600 px`），则按平板策略放行。

### 3.3 检测优先级

门禁严格按**先设备形态、后浏览器内核**的两阶段顺序执行，保证手机端永远得到面向手机用户的准确提示：

```text
1. isPhoneDevice(env) === true      ──▶ reason = 'phone'   （手机端不支持提示 + 复制链接 + 官网链接）
2. isUnsupportedBrowser(env) === true ──▶ reason = 'browser' （非 Chromium 100+ 提示 + 官网链接）
3. 否则                             ──▶ supported = true  （注入 preload 与脚本，正常启动）
```

### 3.4 多信号组合判定规则

**设计禁区**：
- **禁止**仅凭 `'ontouchstart' in window` 或 `navigator.maxTouchPoints > 0` 拦截：会导致 Windows 触屏笔记本（Surface、ThinkPad 触屏款等）和触屏 Chromebook 全部被误杀。
- **禁止**仅凭 `window.innerWidth` 拦截：会导致桌面端半屏分屏、开发者工具停靠窗口或窄窗口使用被误杀。

定义无副作用的纯函数 `evaluateSupport(env)`（支持单元测试注入 mock `env`；浏览器运行时默认读取 `window` / `navigator` / `screen` / `matchMedia`）：

#### 规则明细（满足以下任一组合即判为 `phone`）

1. **信号 1：Chromium UA Client Hints（首选，不受 UA 缩减影响）**
   - `userAgentData && userAgentData.mobile === true`
   - Chromium 规范中 Android 手机固定报告 `mobile: true`，Android 平板、桌面系统与 Chromebook 均报告 `mobile: false`。

2. **信号 2：手机专属 User-Agent 规则（覆盖 iOS / WebView / Firefox / 鸿蒙）**
   - **纯手机关键字**：`/\b(?:iPhone|iPod|Windows Phone|IEMobile|Opera Mini|BlackBerry|BB10|webOS)\b/i.test(ua)`
   - **Android 手机**：`/\bAndroid\b/i.test(ua) && /\bMobile\b/i.test(ua)`
     （依据 Android 浏览器规范：Android 手机 UA 含 `Android` + `Mobile`，Android 平板 UA 含 `Android` 但不含 `Mobile`。）
   - **鸿蒙手机**：`/\b(?:HarmonyOS|OpenHarmony)\b/i.test(ua) && /\bPhone\b/i.test(ua)`
     （仅拦截明确标识为 `Phone` 的设备，放行鸿蒙平板 `Tablet`。）

3. **信号 3：手机“请求桌面版网站”伪装与小众 WebView 兜底**
   当用户在 iOS Safari 或 Android Chrome 中勾选“请求桌面版网站”时，UA 会被伪装为桌面 `Macintosh` 或 `X11; Linux x86_64`、`userAgentData.mobile` 变为 `false`，但物理屏幕尺寸与指针交互能力不会改变。当**同时满足**以下 5 项时判为手机：
   - `matchMedia('(hover: none) and (pointer: coarse)').matches === true`（主指针为手指且无法悬停）
   - `matchMedia('(any-pointer: fine)').matches === false`（未连接鼠标或高精度触控板）
   - `maxTouchPoints > 0`
   - **屏幕物理短边 `<= 600`**：`Math.min(screen.width, screen.height) > 0 && Math.min(screen.width, screen.height) <= 600`
     - iPhone 全系逻辑短边在 `320–440 px`，Android 手机在 `360–480 px`；
     - iPad 最小短边为 `744 px`（iPad mini），主流 Android 平板短边 `>= 720–800 px`，均安全高于 `600 px` 阈值。
   - **非 Windows 桌面系统**：`!/\bWindows\b|Win32|Win64/i.test(ua)` 且 `userAgentData?.platform !== 'Windows'`
     - 防止拆掉键盘盖进入平板模式的 Surface / Windows 二合一设备在极小缩放分辨率下被误判。

#### 参考实现签名（供后续编码与测试直接对照）

```js
function evaluateSupport(env) {
  var ua = String(env.userAgent || '');
  var uaData = env.userAgentData || null;
  var platform = String(env.platform || '');
  var maxTouchPoints = Number(env.maxTouchPoints || 0);
  var screen = env.screen || {};
  var sw = Number(screen.width || 0);
  var sh = Number(screen.height || 0);
  var shortSide = sw > 0 && sh > 0 ? Math.min(sw, sh) : Infinity;

  function mediaMatches(query) {
    if (typeof env.matchMedia !== 'function') return false;
    try {
      return !!env.matchMedia(query).matches;
    } catch (_) {
      return false;
    }
  }

  var isWindows =
    /\bWindows\b|Win32|Win64/i.test(ua) ||
    (uaData && uaData.platform === 'Windows');

  var isPhone =
    !!(uaData && uaData.mobile === true) ||
    /\b(?:iPhone|iPod|Windows Phone|IEMobile|Opera Mini|BlackBerry|BB10|webOS)\b/i.test(ua) ||
    (/\bAndroid\b/i.test(ua) && /\bMobile\b/i.test(ua)) ||
    (/\b(?:HarmonyOS|OpenHarmony)\b/i.test(ua) && /\bPhone\b/i.test(ua)) ||
    (!isWindows &&
      maxTouchPoints > 0 &&
      shortSide <= 600 &&
      mediaMatches('(hover: none) and (pointer: coarse)') &&
      !mediaMatches('(any-pointer: fine)'));

  if (isPhone) {
    return { supported: false, reason: 'phone' };
  }

  if (isUnsupportedBrowser(ua, uaData)) {
    return { supported: false, reason: 'browser' };
  }

  return { supported: true, reason: null };
}
```

### 3.5 设备判定矩阵校验

| 设备 / 浏览器场景 | 第一道（手机） | 第二道（浏览器） | 最终结果 | 命中依据 |
| --- | --- | --- | --- | --- |
| iPhone Safari / CriOS / 微信 WebView | 拦截 | — | **`phone`** | 信号 2（`iPhone`） |
| iPhone 开启“请求桌面版网站” | 拦截 | — | **`phone`** | 信号 3（`coarse` + `hover: none` + `shortSide <= 600`） |
| Android 手机 Chrome / Edge / 微信 / QQ | 拦截 | — | **`phone`** | 信号 1（`mobile: true`）+ 信号 2（`Android.*Mobile`） |
| Android 手机开启“桌面版网站” | 拦截 | — | **`phone`** | 信号 3（`coarse` + `hover: none` + 无 `fine` + `shortSide <= 600`） |
| 鸿蒙手机自带浏览器 / WebView | 拦截 | — | **`phone`** | 信号 2（`HarmonyOS.*Phone`）或 信号 3 |
| 折叠屏手机（外屏折叠态） | 拦截 | — | **`phone`** | 信号 1 / 信号 2 / 信号 3 |
| Android 平板（Chrome / Edge 100+） | 放行 | 放行 | **正常启动** | 无 `Mobile`、`mobile: false`、Chromium 100+ |
| Android 平板（外接蓝牙鼠标+键盘） | 放行 | 放行 | **正常启动** | 无 `Mobile`、`any-pointer: fine`、Chromium 100+ |
| iPad（Safari / CriOS / 桌面版 Safari） | 放行 | 拦截 | **`browser`** | `shortSide >= 744` 放行手机检查，随后被非 Chromium 拦截 |
| Windows 触屏笔记本 / Surface（含平板模式） | 放行 | 放行 | **正常启动** | `isWindows` 排除 + `fine` 指针 + Chromium 100+ |
| macOS / Linux Chrome·Edge（含 600px 分屏窄窗） | 放行 | 放行 | **正常启动** | 非 `coarse`、无触屏且不判断 `innerWidth` |
| Chromebook（含触屏机型） | 放行 | 放行 | **正常启动** | `CrOS` 非 Android、带触控板（`any-pointer: fine`） |
| macOS Safari / Linux Firefox | 放行 | 拦截 | **`browser`** | 手机检查放行，浏览器检查拦截 |
| 桌面端 Chrome 99 / Edge 99 | 放行 | 拦截 | **`browser`** | 浏览器检查拦截（`chromiumVersion < 100`） |
| 桌面 Chrome DevTools Device Toolbar（手机仿真） | 拦截 | — | **`phone`** | DevTools 同时模拟 UA、`userAgentData.mobile`、`pointer: coarse` 与 `screen` |

---

## 4. 零浪费预加载与脚本动态注入机制

### 4.1 加载时序改造

```mermaid
flowchart TD
    A["收到 web/index.html (~4-5 KB br)"] --> B["&lt;head&gt; 内同步执行 window.__ssb.evaluateSupport()"]
    B -->|"supported === false"| C["reason = 'phone' 或 'browser'"]
    C --> C1["不插入任何 &lt;link rel='preload'&gt;"]
    C --> C2["不加载 init_soloud.js / flutter_bootstrap.js"]
    C --> C3["异步注销历史残留 SW 并清理 ssb-* 缓存"]
    C --> C4["DOM 就绪后展示对应阻断页（总消耗 ~4-5 KB）"]
    B -->|"supported === true"| D["同步将 window.__ssbPreloads 插入 &lt;head&gt;（若存在）"]
    D --> D1["动态追加 init_soloud.js (defer) 与 flutter_bootstrap.js (async)"]
    D1 --> D2["正常执行现有三段式加载并注册 sw.js"]
```

### 4.2 构建流水线与本地调试双模式兼容

1. **改造 `tool/web/builder/bin/build_web.dart` 中的 [`_writeIndexPreloads`](../../tool/web/builder/bin/build_web.dart#L477-L503)**
   - **现状**：向 `<!--SSB_PRELOADS-->` 替换写入 6 行静态 `<link rel="preload" ...>`。
   - **改造后**：向 `<!--SSB_PRELOADS-->` 注入一段极简 JSON 配置脚本（必须在门禁脚本之前或作为其可读全局变量声明），例如：
     ```html
     <script>
       window.__ssbPreloads = [
         {"href":"main.xxxxxxxx.js","as":"script","fetchPriority":"high"},
         {"href":"canvaskit/chromium/canvaskit.js","as":"script","fetchPriority":"high"},
         {"href":"canvaskit/chromium/canvaskit.wasm","as":"fetch","fetchPriority":"high"},
         {"href":"sqlite3.xxxxxxxx.wasm","as":"fetch","fetchPriority":"low"},
         {"href":"drift_worker.xxxxxxxx.js","as":"fetch","fetchPriority":"low"},
         {"href":"assets/packages/flutter_soloud/web/libflutter_soloud_plugin_mt.wasm","as":"fetch","fetchPriority":"low"}
       ];
     </script>
     ```
   - 当门禁判定 `supported === true` 时，`<head>` 同步脚本遍历 `window.__ssbPreloads` 并创建 `<link rel="preload">` 插入 `document.head`；由于在 `<head>` 同步执行，仍处于 HTML 首个解析微周期内，几乎不损失桌面端并发预加载收益（耗时 `< 1 ms`）。
   - 当门禁判定 `supported === false` 时，直接跳过创建，浏览器**不会发出任何 WASM/JS 预加载请求**。

2. **动态注入 `init_soloud.js` 与 `flutter_bootstrap.js`**
   - 移除 [web/index.html](../../web/index.html#L294-L295) 末尾的静态 `<script src="assets/packages/flutter_soloud/web/init_soloud.js" defer></script>` 与 `<script src="flutter_bootstrap.js" async></script>`。
   - 仅当 `evaluateSupport().supported === true` 时，由门禁脚本动态追加这两个 `<script>` 标签（`init_soloud.js` 保持 `defer` 行为、或 `async = false` 保证加载策略一致，`flutter_bootstrap.js` 设置 `async = true`）。
   - **`flutter run -d chrome` 本地调试兼容**：本地 `flutter run` 不运行 `build_web.dart`，页面中不存在 `window.__ssbPreloads`。门禁脚本检测到 `Array.isArray(window.__ssbPreloads)` 为 `false` 时仅跳过 preload 注入，**仍正常动态追加 `init_soloud.js` 与 `flutter_bootstrap.js`**，保证调试流程不受影响。

3. **更新 `tool/web/builder/bin/build_web.dart` 中的 [`_validate`](../../tool/web/builder/bin/build_web.dart#L706-L716) 产物校验**
   - 防止后续改动误把静态预加载或脚本标签加回 `web/index.html` 导致手机端偷跑流量：
     - 断言构建后的 `index.html` **不包含**静态 `<link rel="preload"` 字面量；
     - 断言 `index.html` **不包含**静态 `<script src="flutter_bootstrap.js"` 与 `<script src="assets/packages/flutter_soloud/web/init_soloud.js"`；
     - 断言 `index.html` 仍包含 `window.__ssbPreloads` 及哈希后的 `mainJs`、`sqliteName`、`driftName`，且不包含未哈希的 `main.dart.js`。

4. **升级迁移：曾访问过旧版的手机端自动清理（Service Worker）**
   - 当前 [`web/sw.js`](../../web/sw.js#L98-L101) 对导航请求采用 `networkFirst`（[`navigationResponse`](../../web/sw.js#L178-L189)）。
   - 因此，曾访问过 `nightly.ssbrunner.com` 并注册过旧版 SW 的 Android 手机，在本次上线后联网刷新时一定会优先从网络拉取到新版 `index.html` 并被立即拦截。
   - 拦截分支中附带一段 **best-effort 异步清理**（`try/catch` 静默执行，不阻塞阻断页渲染）：
     - 若 `'serviceWorker' in navigator`，调用 `navigator.serviceWorker.getRegistrations()` 注销当前 `location.origin` + scope 下的注册；
     - 若 `'caches' in window`，删除所有 `ssb-shell-*` 与 `ssb-runtime` 缓存，释放手机浏览器约 20 MB 的历史占用。

---

## 5. 拦截页交互、视觉与多语言设计

### 5.1 视觉与响应式布局

- 复用现有 `#ssb-loader` 的深蓝品牌底色（`#0B2A4A`）、来自 `assets/logo/logo.png` 的内嵌缩略图 Logo 与标题 `SSB Runner`（[web/index.html](../../web/index.html#L44-L125)），保证首屏零外部图标/字体依赖。内嵌缩略图通过 `(cd tool/web/builder && dart run bin/loader_logo.dart --write)` 从母图同步，构建时会校验。
- 补齐小屏手机自适应样式（当前 `#ssb-loader` 缺乏水平内边距与文案最大宽度限制）：
  - `#ssb-loader` 增加 `padding: 24px; box-sizing: border-box;`；
  - 提示区新增标题样式 `.ssb-blocked-title`（`font-size: 18px; font-weight: 600; color: #E4ECF9;`）与正文容器 `#ssb-stage`（`max-width: min(420px, 100%); line-height: 1.6;`）；
  - 操作按钮区域统一最小点击高度 `min-height: 44px`、`padding: 10px 20px`、`border-radius: 8px`，适配触屏点击；主按钮（`#0059BA`）与次按钮（幽灵描边按钮 `border: 1px solid rgba(255,255,255,.24)`）在窄屏下使用 `flex-wrap: wrap; justify-content: center; gap: 10px;` 自动换行。

### 5.2 两类阻断态的差异化展示与操作

1. **状态 A：`reason === 'phone'`（手机端不支持）**
   - 隐藏进度条与重试按钮；
   - 显示标题 + 解释说明（明确告知因依赖桌面键盘与宽屏控制台，暂不支持手机端访问，请在电脑端使用 Chrome 或 Edge 100+ 打开）；
   - 提供两个触屏友好操作：
     - **主按钮：「复制链接」（Copy link）**：方便用户从微信、QQ、Telegram 等手机应用内直接复制网址发送到电脑打开。
       - 优先调用 `navigator.clipboard.writeText(location.href)`；
       - 在非安全上下文或部分手机内置 WebView 限制 Clipboard API 时，自动降级为创建只读临时 `textarea` + `select()` + `document.execCommand('copy')`；
       - 复制成功后按钮文案临时切换为「已复制」（`copied`），2 秒后恢复；若两级 API 均被宿主禁用，则在下方展示可选中文本域方便长按复制。
     - **次链接按钮：「访问官网」（Visit Website）**：`<a href="https://ssbrunner.com/" target="_blank" rel="noopener noreferrer">`，引导前往项目官网了解与获取桌面版本。

2. **状态 B：`reason === 'browser'`（非支持浏览器：如 macOS Safari、Linux Firefox、iPad、Chrome < 100）**
   - 保留现有“需要桌面版 Chrome 或 Edge 100 以上版本”提示，调整文案适配平板/桌面语境（去掉“手机可用桌面版”的歧义，表述为“请使用桌面端 Chrome 或 Edge 100+，或前往官网获取桌面版”）；
   - 同样附带「访问官网」外链（`https://ssbrunner.com/`），不显示进度条或重试按钮。

3. **硬拦截策略（不提供“仍要继续”按钮）**
   - 手机端不提供绕过按钮，原因如下：
     - 避免手机用户强行进入后因布局溢出、缺乏 `F1–F12` 与移动端 AudioWorklet/WebGL 异常而产生困惑；
     - 保护现有崩溃代理 Worker（[`deploy/cloudflare/README.md`](../../deploy/cloudflare/README.md#L7-L8) 中的 `/api/crash` → GitHub Issues）不被无法复现的手机端布局/环境报错污染。

### 5.3 四语言内联字典草案

语言匹配逻辑沿用现有 `en` / `zhHans` / `zhHant` / `ja` 四语映射（与 [`locale_resolution.dart`](../../lib/l10n/locale_resolution.dart#L27-L54) 对齐）：

| Key | `en` | `zhHans` | `zhHant` | `ja` |
| --- | --- | --- | --- | --- |
| `phoneTitle` | `Desktop Browser Required` | `请在电脑端打开` | `請在電腦端開啟` | `PC ブラウザでご利用ください` |
| `phoneBody` | `SSB Runner Web requires a physical keyboard (F1–F12) and a desktop screen, and is not supported on phones. Please open this page in Chrome or Edge 100+ on a computer.` | `SSB Runner Web 依赖 F1–F12 物理键盘与桌面控制台布局，暂不支持手机端。请复制链接并在电脑端使用 Chrome 或 Edge 100 以上版本打开。` | `SSB Runner Web 依賴 F1–F12 實體鍵盤與桌面控制台版面，暫不支援手機端。請複製連結並在電腦端使用 Chrome 或 Edge 100 以上版本開啟。` | `SSB Runner Web は F1〜F12 の物理キーボードとデスクトップ画面が必要なため、スマートフォンには対応していません。リンクをコピーして PC の Chrome または Edge 100 以降で開いてください。` |
| `copyLink` | `Copy Link` | `复制链接` | `複製連結` | `リンクをコピー` |
| `copied` | `Copied` | `已复制` | `已複製` | `コピーしました` |
| `visitWebsite` | `Visit Official Website` | `访问官网` | `造訪官網` | `公式サイトを見る` |
| `unsupported` | `SSB Runner Web requires Chrome or Edge 100 or newer on a supported device. Visit our website to get the desktop app.` | `SSB Runner Web 需要受支持设备上的 Chrome 或 Edge 100 以上版本，或前往官网下载桌面版。` | `SSB Runner Web 需要受支援裝置上的 Chrome 或 Edge 100 以上版本，或前往官網下載桌面版。` | `SSB Runner Web には対応端末上の Chrome または Edge 100 以降が必要です。公式サイトからデスクトップ版もご利用いただけます。` |

### 5.4 Meta、Manifest 与 `<noscript>` 清理

- **清理 [web/index.html](../../web/index.html#L26-L28)**：移除移动端全屏 WebApp 标识 `<meta name="mobile-web-app-capable" content="yes">` 与 `<meta name="apple-mobile-web-app-status-bar-style" content="black">`，避免手机浏览器将其识别为可安装的移动 Web App；保留 `apple-touch-icon` 与 `apple-mobile-web-app-title` 供书签图标展示。
- **更新 `<noscript>`（[web/index.html](../../web/index.html#L131-L133)）**：更新为“需要启用 JavaScript，且仅支持桌面端 Chrome 或 Edge 100+（暂不支持手机端）”。
- **保留桌面 PWA 能力的 [`web/manifest.json`](../../web/manifest.json#L9)**：保留 manifest 供桌面端 Chrome/Edge 安装桌面快捷方式，移除移动端导向的 `"orientation": "landscape"` 字段。

---

## 6. 涉及文件清单与改动说明（待实施）

> 说明：以下为本次实施已修改或新增的文件清单。

| 文件 | 变更内容 |
| --- | --- |
| [`web/index.html`](../../web/index.html) | `<head>` 新增同步内联门禁函数 `evaluateSupport()` 与四语字典；仅在 `supported === true` 时按 `window.__ssbPreloads` 动态创建 `<link rel="preload">` 并追加 `init_soloud.js` 与 `flutter_bootstrap.js`；新增手机端阻断 UI（「复制链接」+ 官网外链 `https://ssbrunner.com/`）与小屏响应式样式；拦截态异步清理旧版 SW/缓存；清理移动 WebApp meta 与更新 `<noscript>`。 |
| [`web/flutter_bootstrap.js`](../../web/flutter_bootstrap.js) | 移除独立的 `chromiumVersion()` / `isUnsupportedBrowser()` 重复实现，改由 `window.__ssb.evaluateSupport()`（兜底检查）决定是否继续 `_flutter.loader.load` 与注册 `sw.js`。 |
| [`web/manifest.json`](../../web/manifest.json) | 移除 `"orientation": "landscape"`（保留桌面端 PWA 安装配置）。 |
| [`tool/web/builder/bin/build_web.dart`](../../tool/web/builder/bin/build_web.dart) | `_writeIndexPreloads()` 改为向 `<!--SSB_PRELOADS-->` 写入 `window.__ssbPreloads` JSON 脚本；`_validate()` 新增对“无静态 `<link rel="preload"`、无静态 `flutter_bootstrap.js`/`init_soloud.js`、JSON 清单含哈希 `mainJs`”的断言。 |
| 新增门禁测试脚本（如 `deploy/cloudflare/test/web-support-gate.test.ts`）与 [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml) | 使用 CI 已有的 Node 24（`node --test`）通过 `vm` 加载 `web/index.html` 中的门禁脚本，对 §3.5 设备矩阵进行自动化单元测试并纳入 `deploy/cloudflare/package.json` 的 `npm test`。 |
| [`README.md`](../../README.md)、[`README.zh-CN.md`](../../README.zh-CN.md)、[`web_static_deployment_design.md`](./web_static_deployment_design.md) | 补充说明 Web Target 不支持手机端（仅支持桌面端 Chromium 100+ 与方案 B 放行的 Android 平板）。 |

---

## 7. 测试与验收方案

### 7.1 自动化单元测试（Node 24 `node --test`）

项目在 [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml#L242-L259) 与 [`deploy/cloudflare/package.json`](../../deploy/cloudflare/package.json#L8-L11) 中已集成 Node 24 与 `node --test`。后续实施时通过 Node `vm` 模块直接提取并运行 `web/index.html` 的内联门禁脚本，验证至少 15 组矩阵用例：
- iPhone（Safari / CriOS / 微信 / 开启桌面版网站）→ `supported: false, reason: 'phone'`
- Android 手机（Chrome / Edge / 微信 WebView / 开启桌面版网站）→ `supported: false, reason: 'phone'`
- 鸿蒙手机（`HarmonyOS ... Phone`）→ `supported: false, reason: 'phone'`
- Android 平板（Chromium 100+，无 `Mobile`、`mobile: false`）→ `supported: true`
- iPad（`iPad` 及 `MacIntel` + `maxTouchPoints: 5`）→ `supported: false, reason: 'browser'`
- Windows 触屏笔记本 / Surface（`Windows NT` + `maxTouchPoints: 10`）→ `supported: true`
- macOS / Linux Chrome 120（含 600px 窄窗口）→ `supported: true`
- Chromebook（`CrOS` + `maxTouchPoints: 10`）→ `supported: true`
- macOS Safari / Linux Firefox / Chrome 99 → `supported: false, reason: 'browser'`
- 四语字典回退（`en`、`zh-CN`、`zh-TW`、`ja`、`fr` → `en`）及 `window.__ssbPreloads` 存在与缺失两种路径的注入行为。

### 7.2 构建产物静态检查

执行 `dart run tool/web/builder/bin/build_web.dart --output=build/web --base-href=/`，确认：
- 构建与 `_validate()` 全量校验通过；
- `build/web/index.html` 无静态 `<link rel="preload">` 与静态 `flutter_bootstrap.js`/`init_soloud.js` 标签。

### 7.3 浏览器端到端验收清单

1. **手机模拟零浪费检查（Chrome DevTools Device Toolbar，如 iPhone 15 / Pixel 7）**：
   - Network 面板（Disable cache）仅出现 `index.html`（及站点图标），**0 个** `main.*.js`、`canvaskit`、`sqlite3`、`drift_worker`、`soloud`、`sw.js` 请求；
   - Application → Service Workers 无注册记录；
   - 页面展示手机端不支持文案、「复制链接」按钮可正常复制当前 URL，「访问官网」可跳转 `https://ssbrunner.com/`。
2. **手机“请求桌面版网站”检查**：
   - 在真机（或模拟 `coarse` + `hover: none` + `screen <= 600`）开启“桌面版网站”后，依然命中 `reason: 'phone'`。
3. **Android 平板检查（如 Pixel Tablet / Galaxy Tab 仿真）**：
   - 正常通过门禁并完成 CanvasKit + SoLoud 启动。
4. **桌面端无退化检查**：
   - 桌面 Chrome（含 `600×800` 窄窗口）正常预加载并发下载并启动应用；
   - `flutter run -d chrome` 本地调试正常启动，无报错。
5. **旧版缓存手机升级检查**：
   - 模拟手机端曾缓存旧版 `sw.js` 后再访问新版站点：刷新后自动展示手机阻断页，且旧 `ssb-shell-*`/`ssb-runtime` 缓存与 SW 注册被清理。

---

## 8. 风险、权衡与决策记录

| # | 议题 | 最终决策 | 依据 | 复议条件 |
| --- | --- | --- | --- | --- |
| 1 | 平板边界 | **方案 B**：仅拦截手机，放行平板（Android 平板可运行；iPad 在第二道浏览器检查拦截） | 用户确认；Android 平板具备可用屏幕宽度与外接键盘可行性 | 若后续发现 Android 平板音频/后台/虚拟键盘带来过多支持成本，可收紧为方案 A（同时拦截 `Android` 与 `iPad`）。 |
| 2 | 引导链接目标 | **跳转官网**：`https://ssbrunner.com/` | 用户确认；官网统一承载产品介绍与全平台下载入口 | 若后续上线独立桌面端直链下载落地页，可替换为对应锚点 URL。 |
| 3 | 是否允许手机端绕过 | **硬拦截，不提供 UI 绕过按钮** | 避免不可用布局与缺少快捷键导致用户困惑，并保护 `/api/crash` 与 GitHub Issue 质量 | 若未来补齐移动端触屏虚拟键盘与竖屏响应式布局，则整体撤除本门禁。 |
| 4 | 拦截实现位置 | **客户端 `<head>` 同步内联门禁 + 动态 preload/script 注入** | 纯静态零配额成本、支持硬件指针特征检测、流量开销与边缘拦截相当（~4–5 KB） | 若未来引入服务端个性化渲染或边缘权限控制，再考虑迁移至 Edge Worker。 |
