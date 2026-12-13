# 分享页（`s.ssbrunner.com`）切换语言/首次加载海报 Loading 状态与闪白修复设计

> 状态：已实施（[#133](https://github.com/SSBContestRunner/ssb_runner/pull/133)）。
> 日期：2026-12-13
> 分支：`docs/share-poster-loading-state-design`（基于 `origin/main@01c54bc`）
> 适用范围：独立静态分享落地页（`deploy/cloudflare/share/`，`https://s.ssbrunner.com/`，覆盖桌面浏览器与微信内置浏览器 iOS WKWebView / Android XWeb）
> 关联文档：[赛后成绩分享与同题挑战设计](./session_share_and_challenge_design.md)、[分享页文案与字体一致性设计](./share_page_copy_and_font_parity_design.md)
> 设计阶段涉及文件清单：
> - [deploy/cloudflare/share/public/app.js](../../deploy/cloudflare/share/public/app.js)
> - [deploy/cloudflare/share/public/styles.css](../../deploy/cloudflare/share/public/styles.css)
> - [deploy/cloudflare/test/share-codec.test.ts](../../deploy/cloudflare/test/share-codec.test.ts)

---

## 0. 结论摘要

| # | 议题 | 已确认结论 |
| --- | --- | --- |
| 1 | **问题现象** | 在 `s.ssbrunner.com` 切换语言（以及首屏等待字体就绪期间）时，海报区域既无 Loading 反馈也不保留旧图，而是直接显示浏览器原生的“未加载图片”占位框与 `alt` 文本（`SSB Runner · 成绩单`），弱网下最长可持续 `2500ms`。 |
| 2 | **直接根因** | [app.js](../../deploy/cloudflare/share/public/app.js#L922-L989) 每次 `render()` 都会清空 `#app` 全量 DOM（销毁上一张已生成的海报），并插入一个**未设置 `src`、带非空 `alt` 且具备 `aspect-ratio: 3 / 4` 盒尺寸**的 `<img class="poster-img">`（[styles.css](../../deploy/cloudflare/share/public/styles.css#L179-L194)），浏览器按标准渲染出裂图/未加载占位态。 |
| 3 | **核心诱因** | 按 [share-codec.test.ts](../../deploy/cloudflare/test/share-codec.test.ts#L553-L557) 与字体预算约束，各语言 CJK WOFF2 子集（每套约 36.6–43.3 KiB）严禁预加载，仅在切换或首次用到对应语言时通过 `document.fonts.load` 异步拉取（[app.js](../../deploy/cloudflare/share/public/app.js#L998-L1024)）。在此等待窗口内 `posterImg.src` 始终为空。 |
| 4 | **连带放大缺陷** | 1. 任意 CJK 语言加载完成后切回英文（`en`），仍错误进入异步字体加载；<br>2. 缺少 `(lang, theme)` 内存海报缓存，且每次同步 `1080×1440` `toDataURL` + `data:` URI 异步解码造成二次闪白；<br>3. 重复点击已激活语言/主题未短路；<br>4. 点击「复制文字战报 / 复制挑战口令」更新 `state.feedback` 时也触发整页重建与 Canvas 重绘。 |
| 5 | **推荐方案** | **持久化海报舞台（`.poster-stage`）+ 分级 Loading 态 + 局部 DOM 更新 + 字体标记拆分与内存缓存**：绝不将无 `src` 的 `<img>` 暴露于可见渲染树；首屏展示主题色骨架呼吸与转圈；切换语言/主题时**保留旧图作为底图并叠加半透明加载遮罩**，新 PNG 预解码完成后再一次性替换并彻底隐藏遮罩；已查看过的 `(lang, theme)` 组合命中缓存实现 `0ms` 瞬切。 |
| 6 | **硬约束与兼容性** | 1. **微信长按保存**：海报仍落地于真实 `<img src="data:image/png;base64,...">`，保持 `-webkit-touch-callout: default`，加载结束时遮罩必须以 `hidden` / `display: none` 彻底退出命中测试（不可仅设 `opacity: 0`）；<br>2. **CI 静态门禁**：零 `innerHTML`、零外部 CDN、禁止 `preload` CJK 字体，Loading 文案全部收敛在 `app.js` 的 `PAGE_I18N` 内，不改动 ARB 与 `i18n_shared.generated.js`。 |
| 7 | **交付边界** | 本文档所在分支**不修改任何代码文件**；代码实施将在独立 PR 中修改 `app.js`、`styles.css` 与 `share-codec.test.ts`。 |

---

## 1. 问题现象与现状时序

### 1.1 用户侧观察到的现象

1. **切换语言时出现“未加载出来的图片”**：
   - 用户打开 `https://s.ssbrunner.com/#v1=...`（默认语言通常为 `zh-Hans`）看完成绩单后，点击顶栏其他未访问过的语言（如 `繁中`、`日本語`、`EN`）。
   - 页面中的海报区域瞬间变成空白卡片，内部出现浏览器原生的**未加载图片占位图标 / 边框**以及左上角的 `alt` 文字（`SSB Runner · 成績單` / `SSB Runner · 成績` / `SSB Runner · Session Result`），没有任何加载转圈或提示。
   - 网络较慢时该破图状态持续数百毫秒至 `2500ms`，随后海报才突然出现。
2. **首屏加载与二次重绘闪烁**：
   - 首屏冷启动等待当前语言 WOFF2 字体下载完成前，同样会短暂露出无 `src` 的破图占位框。
   - 即使字体已下载，来回切换已看过的语言/主题，或点击「复制文字战报 / 复制挑战口令」按钮，页面都会整棵销毁重建并重新计算一次 `1080×1440` PNG，出现肉眼可见的抖动或闪白。

### 1.2 现状执行时序

```mermaid
sequenceDiagram
    participant U as "用户点击语言按钮 (如 繁中/日本語)"
    participant R as "app.js render()"
    participant DOM as "#app DOM 树"
    participant F as "document.fonts.load()"
    participant C as "Canvas (1080x1440)"

    U->>R: "click lang-btn -> state.lang = code"
    R->>DOM: "while (rootEl.firstChild) removeChild(...) 清空整页与旧海报"
    R->>DOM: "插入新 img.poster-img (有 alt 与 aspect-ratio 3/4, 无 src)"
    Note over DOM: "浏览器将无 src 且有尺寸的 img 渲染为未加载破图占位框"
    R->>F: "loadedFontLangs[code] 为空 -> 异步拉取 WOFF2 字体"
    Note over F: "网络等待期间 (最长 2500ms) 无任何 loading 提示"
    F-->>R: "字体就绪 (或 2500ms 超时兜底)"
    R->>C: "renderPosterDataUrl() 同步绘制并编码 PNG"
    C-->>R: "返回 data:image/png;base64,..."
    R->>DOM: "赋值给 posterImg.src 并触发图片解码显示"
```

---

## 2. 根本原因深度剖析

逐行审计 [index.html](../../deploy/cloudflare/share/public/index.html)、[styles.css](../../deploy/cloudflare/share/public/styles.css)、[app.js](../../deploy/cloudflare/share/public/app.js)、[poster-fonts.manifest.json](../../deploy/cloudflare/share/poster-fonts.manifest.json) 及 [share-codec.test.ts](../../deploy/cloudflare/test/share-codec.test.ts) 后，确认问题由「1 个直接 DOM 缺陷 + 1 个核心异步诱因 + 4 个连带放大缺陷」共同导致。

### 2.1 直接原因：全量清空重建 DOM，且将无 `src` 的固定尺寸 `<img>` 暴露在可见文档流

- **全量销毁旧 UI**：[app.js](../../deploy/cloudflare/share/public/app.js#L931) 在 `render()` 入口无条件执行：
  ```js
  while (rootEl.firstChild) rootEl.removeChild(rootEl.firstChild);
  ```
  任何状态变更（包括切换语言）都会把原本已经渲染完毕的上一张海报 `<img>` 连同整页节点一起从 DOM 中移除。
- **创建无 `src` 的 `<img>`**：[app.js](../../deploy/cloudflare/share/public/app.js#L982-L988) 随即创建新的海报容器并插入一张没有 `src` 属性的 `<img>`：
  ```js
  var posterImg = el('img', {
    class: 'poster-img',
    alt: t.pageTitle
  });
  ```
- **固定宽高比直接撑开破图占位**：[styles.css](../../deploy/cloudflare/share/public/styles.css#L187-L194) 为 `.poster-img` 设定了：
  ```css
  .poster-img {
    display: block;
    width: 100%;
    height: auto;
    aspect-ratio: 3 / 4;
    border-radius: 10px;
    -webkit-touch-callout: default;
  }
  ```
  根据 HTML 与各渲染引擎（Blink / WebKit / 微信 XWeb）规范，当 `<img>` 没有 `src`（即处于 unavailable / broken 状态）且具有明确的渲染盒尺寸（`width: 100%; aspect-ratio: 3 / 4`）与非空 `alt` 属性时，浏览器会在该 `3:4` 矩形区域内直接绘制“未加载图片”的占位表现与 `alt` 文本。

### 2.2 核心诱因：按语言按需加载 WOFF2 子集引入的异步窗口，缺少任何加载态设计

- **字体按需加载策略**：依据 [index.html](../../deploy/cloudflare/share/public/index.html#L8-L9) 与 [share-codec.test.ts](../../deploy/cloudflare/test/share-codec.test.ts#L545-L557) 的强制测试断言：
  - 首屏仅对 `iosevka-regular-sub.v1.woff2`（19,188 B）与 `iosevka-bold-sub.v1.woff2`（19,140 B）配置 `<link rel="preload">`。
  - 三套 CJK 字体按语言拆分托管，**禁止在首屏预加载**：
    - `noto-zh-Hans-{regular,bold}.v1.woff2`：18,588 + 18,904 = **37,492 B**（约 36.6 KiB）
    - `noto-zh-Hant-{regular,bold}.v1.woff2`：21,544 + 21,756 = **43,300 B**（约 42.3 KiB）
    - `noto-ja-{regular,bold}.v1.woff2`：22,024 + 22,308 = **44,332 B**（约 43.3 KiB）
- **异步等待期间完全静默**：在 [app.js](../../deploy/cloudflare/share/public/app.js#L998-L1024) 中，首次渲染某语言时 `loadedFontLangs[renderLang]` 为 `undefined`，于是进入异步分支调用 `loadPosterFonts(renderLang, t)`（[app.js](../../deploy/cloudflare/share/public/app.js#L590-L605)），并设置了 `2500ms` 的兜底定时器。
- 在字体请求下载、解析并完成 `drawPosterNow()` 之前的整个时间窗口内：
  1. 代码既未保留上一张海报；
  2. 未隐藏空 `<img>`；
  3. 未渲染任何 skeleton、spinner 或 loading 文本；
  4. `renderGeneration` 仅用于丢弃过期回调，没有配套的 `idle / loading / ready` 视觉状态机。

### 2.3 放大体感问题的 4 项连带缺陷

1. **切到英文（`en`）也会无谓触发异步等待**：
   [app.js](../../deploy/cloudflare/share/public/app.js#L594-L604) 中 `en` 仅依赖 `SSB Iosevka`，但 [app.js](../../deploy/cloudflare/share/public/app.js#L1013) 记录状态时用的是整语种映射 `loadedFontLangs[renderLang] = true`。若用户先在 `zh-Hans` 下加载完毕（此时 `SSB Iosevka` 400/700 已就绪），随后点击 `EN`，`loadedFontLangs['en']` 仍为假，导致依然走异步 `Promise.all` 分支并产生空 `<img>` 闪烁。
2. **缺少 `(lang, theme)` 海报缓存与图像解码衔接**：
   每次切换语言或深浅色主题，都会重新在主线程执行完整的 `1080×1440` Canvas 绘制及 `canvas.toDataURL('image/png')` 编码。更关键的是，向新建 `<img>` 赋值几十 KB 级 `data:image/png;base64,...` 时，浏览器解码光栅图通常是异步的，导致即便字体已在内存，重建 `<img>` 后仍会有短暂的空白闪烁。
3. **重复点击当前已选中按钮未拦截**：
   [app.js](../../deploy/cloudflare/share/public/app.js#L953-L957)（语言按钮）与 [app.js](../../deploy/cloudflare/share/public/app.js#L1033-L1045)（浅色/深色主题按钮）未校验目标值是否等于当前 `state.lang` / `state.theme`，重复点击当前激活项同样触发全量重建与重绘。
4. **复制提示更新触发整页销毁与重绘**：
   [app.js](../../deploy/cloudflare/share/public/app.js#L1059-L1066) 与 [app.js](../../deploy/cloudflare/share/public/app.js#L1094-L1100) 在复制文字战报或挑战口令后，仅仅为了显示一行 `state.feedback`（如「已复制挑战口令」），就调用了全量 `render()`，把海报和所有按钮销毁重建并重新生成一遍 1080×1440 PNG。

---

## 3. 修复方案设计

### 3.1 设计目标与不可违背的工程约束

1. **彻底消除“未加载图片”占位框**：任何时刻都不允许把没有有效 `src` 的 `<img>` 暴露在可见布局中。
2. **明确的加载反馈与平滑过渡**：
   - 首次进入（无旧图）时，海报框内展示与当前主题一致的骨架背景 + 转圈动画 + 当前语言 loading 文案。
   - 切换语言 / 主题（已有旧图）时，**保留上一张海报作为底图**，在其上叠加半透明遮罩 + loading 指示器，待新图绘制并解码完成后再一次性替换并移除遮罩。
3. **保持微信 WebView 长按保存图片能力零回归**（对应 [session_share_and_challenge_design.md](./session_share_and_challenge_design.md#L398)）：
   - 最终展示给用户的海报必须仍是真实 `<img class="poster-img" src="data:image/png;base64,...">`，保持 `-webkit-touch-callout: default`，且不给 `<img>` 设置 `pointer-events: none`。
   - 加载结束后，loading 遮罩层（`.poster-loading`）必须通过 `hidden` / `display: none` 彻底退出渲染与命中测试树（**禁止仅设 `opacity: 0` 盖在 `<img>` 上方**），确保微信 iOS WKWebView 与 Android XWeb 的长按事件 100% 穿透命中 `<img>` 原生菜单；同时在 loading 进行期间遮罩位于旧图之上，恰好也能防止用户在切换语言完成前误长按保存旧语言图片。
4. **严格遵守既有自动化门禁**：
   - 不使用 `innerHTML`，全部节点通过 `document.createElement` / `el()` 创建（[share-codec.test.ts](../../deploy/cloudflare/test/share-codec.test.ts#L284-L298)）。
   - 不引入任何外部 CDN（[share-codec.test.ts](../../deploy/cloudflare/test/share-codec.test.ts#L299-L303)）。
   - 不在 `index.html` 中对 `noto-*` CJK 字体添加 `preload`（[share-codec.test.ts](../../deploy/cloudflare/test/share-codec.test.ts#L553-L557)）。
   - Loading 提示属于分享页独有交互文案，仅新增至 `app.js` 内的 `PAGE_I18N`，无需修改 Flutter ARB 与 `i18n_shared.generated.js`。
5. **无障碍与动效降级**：loading 区域声明 `role="status"` 与 `aria-live="polite"`，舞台容器同步维护 `aria-busy="true" / "false"`；所有动画支持 `@media (prefers-reduced-motion: reduce)`。

---

### 3.2 DOM 结构持久化与局部更新改造（`app.js` & `styles.css`）

将当前“单函数 `render()` 每次清空重建整棵 DOM”拆分为 **页面骨架构建 + 局部视图刷新 + 独立海报渲染管线** 三部分：

#### 1. 海报舞台容器结构
将原来的 `.poster-wrap > img.poster-img` 升级为持久化舞台结构：

```text
div.poster-wrap
└── div.poster-stage[data-poster-theme="l|d", aria-busy="true|false"]
    ├── img.poster-img[alt="..."][hidden]   (仅在拥有有效解码后 dataUrl 时移除 hidden)
    └── div.poster-loading[role="status"][aria-live="polite"]
        ├── span.poster-spinner[aria-hidden="true"]
        └── span.poster-loading-text ("正在生成成绩单…")
```

关键样式策略（[styles.css](../../deploy/cloudflare/share/public/styles.css)）：
- `.poster-stage` 固定 `position: relative; width: 100%; aspect-ratio: 3 / 4; border-radius: 10px; overflow: hidden;`，按 `data-poster-theme="l"` / `"d"` 匹配海报浅/深色背景色，确保首屏无图时不会出现白框或尺寸跳变。
- `.poster-img` 在无 `src` 或尚未完成首次解码前保持 `hidden`（`[hidden] { display: none; }`），杜绝浏览器渲染破图图标或 `alt` 文本。
- `.poster-loading` 使用 `position: absolute; inset: 0;` 覆盖整个 `3:4` 舞台，并在结束时通过 `hidden` 属性彻底退出布局和指针命中：
  - **无图态（`.is-initial`）**：不透明主题背景 + 柔和骨架微光（shimmer）+ 居中 `.poster-spinner` 与 `.poster-loading-text`。
  - **更新覆盖态（`.is-overlay`，已有旧海报在屏）**：半透明底色（浅色 `rgba(244, 248, 254, 0.72)` / 深色 `rgba(7, 15, 28, 0.68)`）+ 轻量 `backdrop-filter: blur(4px)`，隐约保留下方旧海报轮廓的同时突出居中 loading 卡片，告知用户正在重新生成。

#### 2. 局部 DOM 更新职责拆分
- **仅首次 `mount()` 或 `hashchange` 切换 `payload` 有效性（有效 ↔ 无效页面）时**重建页面外壳。
- **切换语言 / 主题时**：
  - 增加前置短路：`if (state.lang === code) return;` 与 `if (state.theme === nextTheme) return;`。
  - 原位更新顶部语言按钮 `aria-pressed`、保存横幅文案、主题按钮文案与 `aria-pressed`、挑战卡片文案、复制反馈提示节点文本，**不再销毁 `.poster-stage` 与 `posterImg`**。
  - 独立调用 `updatePoster()` 驱动海报加载与替换。
- **点击复制按钮时**：
  - 仅更新 `state.feedback` 并原位写入 `.feedback` 元素 `textContent`，**完全不触碰 DOM 其余部分，也不触发 Canvas 重绘**。

---

### 3.3 分级 Loading 交互、4 语种文案与状态机

#### 1. `PAGE_I18N` 新增 Loading 文案
在 [app.js](../../deploy/cloudflare/share/public/app.js#L37-L98) 的 `PAGE_I18N` 四个语种下补充 `posterLoading` 字段：

| 语言代码 | `posterLoading` 文案 |
| --- | --- |
| `zh-Hans` | `正在生成成绩单…` |
| `zh-Hant` | `正在產生成績單…` |
| `en` | `Generating poster…` |
| `ja` | `成績表を生成中…` |

#### 2. 海报渲染状态机

```mermaid
stateDiagram-v2
    [*] --> EmptyLoading : "mount() / hashchange 新 token"
    EmptyLoading --> Ready : "字体就绪 + 绘制并解码完成 (写入 posterCache)"
    EmptyLoading --> FallbackReady : "2500ms 超时或字体加载失败 (兜底出图, 不写缓存)"
    FallbackReady --> Ready : "后台字体最终就绪 且 gen == renderGeneration (静默升级)"

    Ready --> Ready : "切换至已命中 posterCache 的 (lang, theme) -> 0ms 瞬切"
    Ready --> UpdatingOverlay : "切换至未缓存组合 -> 保留旧图 + 展示半透明遮罩"
    FallbackReady --> UpdatingOverlay : "切换至其他未缓存组合"

    UpdatingOverlay --> UpdatingOverlay : "用户快速连点其他语言/主题 -> gen 递增, 丢弃旧任务"
    UpdatingOverlay --> Ready : "最新 gen 字体就绪 + 绘制解码完成 -> 换图并隐藏遮罩"
    UpdatingOverlay --> FallbackReady : "最新 gen 2500ms 超时或失败 -> 展示兜底图并隐藏遮罩"
```

#### 3. 两种视觉表现的切换准则
- 维护布尔状态 `hasVisiblePoster`（表示 `posterImg` 当前是否已有可展示的合法 `data:image/png`）：
  - `hasVisiblePoster === false`：loading 层进入 `.is-initial`（无底图骨架态），`posterImg.hidden = true`。
  - `hasVisiblePoster === true`：旧图保持 `posterImg.hidden = false` 留在舞台底层，loading 层进入 `.is-overlay`（半透明磨砂遮罩态）。
- **切忌直接同步替换 `src` 导致瞬时空白**：在将新生成的 `dataUrl` 赋给 `posterImg` 前，先走离屏预解码辅助函数 `commitPosterDataUrl(dataUrl, gen)`：
  1. 创建离屏 `var probe = new Image();` 并设置 `probe.src = dataUrl;`；
  2. 优先调用 `probe.decode()`（若旧 WebView 不支持 `decode()` 则回退监听 `probe.onload` / `probe.onerror`）；
  3. 回调中再次校验 `gen === renderGeneration`，随后再赋值 `posterImg.src = dataUrl; posterImg.hidden = false; hasVisiblePoster = true;` 并隐藏 `.poster-loading`（设置 `loadingEl.hidden = true` 与 `stageEl.setAttribute('aria-busy', 'false')`）。

---

### 3.4 字体状态精细化、海报缓存与边界收口（`app.js`）

#### 1. 拆分字体就绪标记，消除 `en` 无谓异步等待
将原有单一映射 `loadedFontLangs` 拆分为：
- `fontState.iosevka = false`（仅 `SSB Iosevka` 400/700）
- `fontState.cjk = {}`（按 `'zh-Hans'` / `'zh-Hant'` / `'ja'` 分别记录）

判定当前语言字体是否就绪的辅助函数 `isFontReadyForLang(lang)`：
```js
function isFontReadyForLang(lang) {
  if (!hasFontApi) return true;
  if (!fontState.iosevka) return false;
  return lang === 'en' || !!fontState.cjk[lang];
}
```
在 `loadPosterFonts(lang, t)` 成功 resolve 后，统一置 `fontState.iosevka = true`，且当 `lang !== 'en'` 时置 `fontState.cjk[lang] = true`。如此一来：
- 只要用户访问过任一语言，切到 `en` 时 `isFontReadyForLang('en')` 立即为 `true`，不再重复触发 `document.fonts.load()`。
- 后续若实现 `loadPosterFonts` 时，也可在 `fontState.iosevka === true` 时跳过重复加载 `SSB Iosevka`，只加载目标语言的 `SSB Noto <lang>`，进一步降低切语开销。

#### 2. 内存级海报缓存 `posterCache`
- 缓存键：`var cacheKey = renderLang + ':' + renderTheme;`
- **写入原则**：仅当**真实字体已就绪**（即 `isFontReadyForLang(renderLang)` 为 `true`）生成的高清 PNG 才写入 `posterCache[cacheKey] = dataUrl`；`2500ms` 超时或异常产生的回退字体图**绝不写入缓存**，防止脏缓存污染后续切换。
- **失效原则**：`hashchange` 解析到新 `token` 时，重置 `posterCache = {}`、`hasVisiblePoster = false` 并清空 `posterImg.removeAttribute('src'); posterImg.hidden = true;`，确保不会把上一份成绩单的海报残留在新链接中。
- **命中表现**：用户在同一份成绩单内回切看过的语言（如 `zh-Hans` → `ja` → `zh-Hans`）或切换浅/深色主题后切回时，直接命中 `posterCache[cacheKey]` 并即时替换，无需等待 Canvas 重绘，也不闪烁 loading 遮罩。

#### 3. 帧调度与同步绘制不卡死 loading 显影
- 当 `posterCache` 未命中、但 `isFontReadyForLang(renderLang)` 已为 `true`（例如首次切换深浅色主题，或字体已预先就绪后切换 `en`）时：
  - Canvas 绘制 + `toDataURL('image/png')` 是同步阻塞操作（移动端 WebView 上约数十至百余毫秒）。
  - 先显示 `.poster-loading` 遮罩，通过 `requestAnimationFrame`（Node/无 rAF 环境回退 `setTimeout(..., 0)`）让出一帧使遮罩完成绘制后再执行 `renderPosterDataUrl`，避免同步阻塞导致用户点击按钮后页面毫无反馈。
  - 若 `posterCache` 已命中，则直接跳过 loading 态同步提交缓存图。

#### 4. 超时、失败与快速连点竞态收口
- **快速连点竞态**：每次 `updatePoster()` 递增 `renderGeneration`，在 `requestAnimationFrame`、字体 `Promise`、2500ms 超时定时器及 `probe.decode()` 的每一步回调入口均严格校验 `if (gen !== renderGeneration) return;`。
- **2500ms 超时或字体请求 reject**：
  - 无论超时还是失败，立刻用兜底字体生成海报并通过 `commitPosterDataUrl` 展示，同时**关闭 loading 遮罩**（避免弱网或资源异常时永久卡在转圈态）。
  - 超时之后若后台 `loadPosterFonts` 最终成功：记下 `fontState`，并仅在 `gen === renderGeneration` 仍成立时静默重绘真字体海报、写入 `posterCache` 并平滑替换 `posterImg.src`，不重新拉起 loading 遮罩干扰用户阅读或长按保存。

---

## 4. 设计阶段改动范围清单

> 本节用于指导后续代码实施 PR；**当前分支未对下列文件做任何改动**。

| 文件 | 预期改动内容 |
| --- | --- |
| [deploy/cloudflare/share/public/app.js](../../deploy/cloudflare/share/public/app.js) | 1. `PAGE_I18N` 4 语种新增 `posterLoading` 文案；<br>2. 拆分 `mount()` 内的静态骨架构建、局部文本/按钮状态更新（含复制按钮仅更新 `.feedback`）与 `updatePoster()` 管线；<br>3. 语言/主题切换增加同值短路；<br>4. 海报区改用 `.poster-stage` + 隐藏空 `<img>` + `.poster-loading` 节点；<br>5. 拆分 `fontState`（`iosevka` / `cjk`）、增加 `posterCache`（`hashchange` 时清理）、离屏图片解码提交与超时/竞态收口。 |
| [deploy/cloudflare/share/public/styles.css](../../deploy/cloudflare/share/public/styles.css) | 1. 新增 `.poster-stage`（`3 / 4` 比例、主题色背景、相对定位与圆角裁剪）；<br>2. 新增 `.poster-img[hidden]` 隐藏规则；<br>3. 新增 `.poster-loading`、`.poster-loading.is-initial`（骨架微光）、`.poster-loading.is-overlay`（半透明磨砂底）、`.poster-spinner`、`.poster-loading-text` 样式；<br>4. 补充 `@media (prefers-reduced-motion: reduce)` 降级规则。 |
| [deploy/cloudflare/test/share-codec.test.ts](../../deploy/cloudflare/test/share-codec.test.ts) | 1. 校验 `PAGE_I18N` 4 语种均包含非空 `posterLoading`；<br>2. 增加轻量 DOM / Canvas 桩环境测试，覆盖：<br>   - 首屏字体未就绪时 `posterImg` 隐藏且 loading 展示，出图后 `hidden` 属性翻转（遮罩彻底隐藏、`img.src` 为 `data:image/png`）；<br>   - 切换未缓存语言时保留旧 `img.src` 并展示 `.is-overlay` 遮罩；<br>   - 缓存命中（回切语言）跳过 loading；<br>   - 从 CJK 切到 `en` 直接复用 `iosevka` 就绪状态；<br>   - 快速连续切换仅最后一个 `gen` 生效；<br>   - 字体 `2500ms` 超时或 reject 后正确关闭 loading 并出兜底图，迟到字体就绪后静默升级；<br>   - 点击复制按钮不重建海报节点且不重绘 Canvas；<br>   - `hashchange` 切换到新 token 后清空 `posterCache`。 |

---

## 5. 验证与验收矩阵

### 5.1 自动化测试门禁

实施完成后，需在 `deploy/cloudflare` 目录执行全部静态与单元测试，确保全部通过：

```bash
cd deploy/cloudflare && npm test
```

确认以下既有门禁零回归：
- `i18n_shared.generated.js` 与 Dart `ContestRegistry` / ARB 一致性校验；
- 禁止使用 `innerHTML` 与外部 CDN 扫描；
- WOFF2 字体体积预算与 `index.html` 禁止预加载 CJK 字体校验；
- 新增的海报渲染状态机与缓存/竞态单测全绿。

### 5.2 真机与浏览器人工验收矩阵

| 验收场景 | 测试环境 | 预期结果 |
| --- | --- | --- |
| **首屏冷启动（Slow 3G 限速）** | Desktop Chrome DevTools / Safari | 海报框显示主题色骨架 + 转圈 + 对应语言 `posterLoading` 文案，**全程无裂图图标、无 `alt` 文字露出**；字体就绪后立即平滑展示真字体海报且遮罩退出 DOM 命中。 |
| **首次切换未加载语言（如 `简中 → 日本語` / `繁中`）** | Chrome Slow 3G / 微信内置浏览器 | **保留旧海报作为底图**，上方叠加半透明磨砂遮罩与 `成績表を生成中…` / `正在產生成績單…`；下载完成后一次性替换并隐藏遮罩，无白闪。 |
| **首次切换 `EN`（在任一 CJK 语言之后）** | Desktop Chrome / 移动端浏览器 | 因 `SSB Iosevka` 已就绪，不再发起字体网络请求；平滑完成英文海报重绘与替换。 |
| **二次切回已看过的语言或主题** | Desktop Chrome / 移动端浏览器 | 直接命中 `posterCache`，**0ms 瞬切**，无骨架或遮罩闪烁。 |
| **快速连点 `简中 → 繁中 → 日本語 → EN`** | Chrome Slow 3G | 仅最后选中的 `EN` 海报最终上屏，无旧任务覆盖新图或 loading 卡死问题。 |
| **弱网字体请求超时（>2500ms）或阻断 `/fonts/*`** | Chrome DevTools Request Blocking | 2500ms 超时或报错后立即展示系统字体兜底海报并**关闭 loading 遮罩**，不永久转圈。 |
| **点击「复制文字战报 / 复制挑战口令」** | Chrome / 微信浏览器 | 仅底部 `.feedback` 文案更新，海报无闪烁、无重绘。 |
| **微信长按保存与转发** | 微信 iOS WKWebView & Android XWeb | 加载完成后长按海报任意区域均可稳定触发「保存图片 / 转发给朋友」，保存的 PNG 为 1080×1440 且底部挑战二维码可识别。 |
| **减弱动态效果模式** | 系统开启 Reduce Motion | 旋转动画与骨架闪烁降级为静态提示样式，功能与布局正常。 |
