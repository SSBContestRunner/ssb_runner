# 赛后成绩分享与同题挑战：产品与技术设计方案

> 状态：已实施，与[原方案](session_share_and_challenge_design.md)共用同一实现（[#105](https://github.com/SSBContestRunner/ssb_runner/pull/105)）。
> 版本说明：措辞合规版，仅做术语替换，技术内容与 [原文档](./session_share_and_challenge_design.md) 一致
> 基线：`35de06d`（`main`）
> 适用范围：Flutter 桌面端（Windows / macOS / Linux）、桌面 Web（`app.ssbrunner.com` / `nightly.ssbrunner.com`）、独立静态分享落地页（单一规范域名 `s.ssbrunner.com`）
> 关联文档：[分享页文案与字体一致性设计](./share_page_copy_and_font_parity_design.md)、[赛制/交换错配设计](./replay_contest_mismatch_design.md)、[Web 静态部署设计](./web_static_deployment_design.md)、[手机端 Web 拦截设计](./web_phone_unsupported_design.md)、[Cloudflare 部署说明](../../deploy/cloudflare/README.md)
> 不在范围：云端排行榜与账号体系（见 [排行榜调研](../research/v0.3.0-leaderboard-backend.md)）、服务端成绩真实性校验、系统原生 Share Sheet / AirDrop（暂不纳入本期）、手机端直接运行训练器

---

## 0. 结论与关键决策摘要

| # | 设计分支 | 最终决策 |
| --- | --- | --- |
| 1 | 目标渠道 | **境内外兼顾、以微信生态为主**：优先打通「扫码转手机发朋友圈」+「复制图片发 PC 微信/QQ 群」，同时覆盖保存 PNG、文字战报与同题挑战（适配 X / Discord / QRZ 论坛） |
| 2 | 扫码转手机架构 | **零后端无状态静态页**：本局统计与种子参数压缩编入 URL fragment（`#v1=...`），离线出码、零云端存储、零滥用防护运维、永久有效 |
| 3 | 托管与域名 | 在本仓库 `deploy/cloudflare/share/` 独立部署第三个 Cloudflare Workers Static Assets Worker，全渠道统一绑定单一规范短域名 `https://s.ssbrunner.com`（不再拆分 `s-nightly`；合并前真机验证走 Wrangler Preview URL） |
| 4 | 分享方式组合 | 统一收口在分享弹窗内提供 5 种方式：① 手机扫码出图 ② 复制 PNG 到剪贴板 ③ 保存 PNG 到本地 ④ 复制文字战报 ⑤ 复制「同题挑战」链接/口令 |
| 5 | 海报版式与主题 | **3:4 竖版「完整硬核复盘单」**（`1080 × 1440`），弹窗内一键切换「晴空浅色 / 夜间电台深色」 |
| 6 | 海报内容与隐私 | 展示完整指标（呼号、赛制/模式/难度/口音、总分、QSO、速率、准确率、有效时长、呼号/交换错误数、重复通联、暂停次数/时长、种子号）+ 底部内嵌挑战小二维码；提供「隐藏呼号」隐私开关（同步剔除载荷内呼号） |
| 7 | 语言策略 | 默认跟随当前应用语言，分享弹窗与手机落地页均提供紧凑的 4 语言切换器（简中 / 繁中 / EN / 日本語） |
| 8 | 同题挑战闭环 | **完整 PK 闭环**：海报底部二维码指向分享/挑战页；客户端支持顶栏粘贴口令/链接与 Web `?challenge=` 自动装载双种子 + 锁定参数与时长；赛后展示 VS 对比，支持一键分享带 VS 条幅的应战海报（弹窗内可一键关闭 VS 条幅） |
| 9 | 入口与边界 | 赛后复盘弹窗（`TrainingReviewOverlay`）与设置历史记录列表（`settings_sheet.dart`）均可触发分享；`qsoCount == 0` 场次置灰不可分享；顶栏（`AppTopbar`）提供轻量「挑战口令」入口 |
| 10 | 跨端文案与字体一致性 | 分享页与 App 共享文案及赛制名以 App 端 ARB 与 `ContestRegistry` 为唯一事实来源，通过构建脚本生成 `i18n_shared.generated.js` 并由 CI 契约测试强拦截；海报字体两端统一采用 `Iosevka (400/700)` 优先 + 按语言 `Noto Sans SC` 子集回退（落地页同源托管极小 WOFF2 子集，零外部 CDN），详见 [分享页文案与字体一致性设计](./share_page_copy_and_font_parity_design.md) |

---

## 1. 背景、约束与问题拆解

### 1.1 现状基线

SSB Runner 是面向桌面端（Windows / macOS / Linux）与桌面浏览器（Chrome / Edge 100+）的离线 SSB 竞赛训练软件，手机端因依赖 F1–F12 物理键盘在加载阶段被主动拦截。

单局训练结束后，应用弹出 [training_review_overlay.dart](../../lib/ui/main_page/training_review_overlay.dart) 展示 `TrainingRunReview`，目前只有「重放本局」和「关闭」两个动作，用户想晒成绩只能手动截图，存在三个痛点：

1. **朋友圈转发链路长**：用户在电脑上打题，但微信朋友圈主要在手机发布；截图后要通过文件传输助手发到手机再保存转发。
2. **信息分散且缺乏传播力**：复盘弹窗是窄弹层，截图缺乏品牌感、视觉层级与呼号隐私控制，且无法引导看到成绩的好友直接挑战同一场题目。
3. **缺少跨渠道复用形态**：微信/QQ 群聊偏好直接粘贴图片或精炼战报，海外火腿在 X / Discord / QRZ 论坛常需要英文战报与完整参数。

### 1.2 微信生态硬约束

- **微信不允许网页或二维码直接拉起朋友圈图片发布页**（原生 App 需接入微信开放平台 SDK，小程序 `onShareTimeline` 也只能分享卡片而非原始大图）。
- 桌面端到手机朋友圈的最短合法链路是：**桌面展示二维码 → 手机微信扫码打开轻量 H5 → 页面直接展示高清 `<img>`（`data:image/png;base64,...`）→ 用户长按保存图片或直接转发，再发朋友圈**。
- 对已经登录 PC 微信 / QQ / Discord 的用户，「一键复制图片到剪贴板 → `Ctrl+V / Cmd+V`」比扫码更省一步，因此两种路径在分享弹窗中并列提供。

---

## 2. 系统总览与端到端数据流

```mermaid
flowchart LR
    subgraph Client["SSB Runner 客户端（Desktop / Web）"]
        A["赛后复盘弹窗 / 历史记录列表"] --> B["分享预览弹窗 ShareSessionDialog"]
        B --> C1["手机扫码二维码<br/>s.ssbrunner.com/#v1=...&m=save"]
        B --> C2["复制 PNG 到剪贴板<br/>PC 微信 / QQ / Discord"]
        B --> C3["保存 PNG 到本地<br/>file_selector / 下载"]
        B --> C4["复制文字战报"]
        B --> C5["复制挑战口令 / 短链"]
        F["顶栏挑战口令入口 / Web ?challenge="] --> G["PendingChallenge<br/>RunPlanSource.challenge"]
        G --> H["按双种子+锁定参数开打"]
        H --> I["赛后复盘 VS 对比<br/>可再分享应战海报"]
    end

    subgraph Edge["Cloudflare Workers Static Assets（s.ssbrunner.com）"]
        D1["扫码取图视图 (m=save)<br/>Canvas 渲染 1080×1440 PNG → img 长按保存"]
        D2["好友挑战视图 (默认)<br/>展示完整战报 + 复制挑战口令 / 跳桌面 Web"]
    end

    C1 -- "本人手机微信扫码" --> D1
    D1 -- "长按保存发朋友圈（海报底部带挑战二维码）" --> M["朋友圈 / 群聊好友"]
    C2 & C3 -- "粘贴/发送海报（底部带挑战二维码）" --> M
    M -- "好友长按识别海报底部二维码" --> D2
    D2 -- "桌面端一键开打 / 手机端复制口令" --> F
    C4 & C5 --> F
```

---

## 3. 无状态载荷协议（`v1`）

### 3.1 设计原则

1. **单一编码协议**：桌面端「扫码传手机」二维码、海报底部「好友挑战」二维码、短链接与挑战口令共用同一套 `v1` 载荷，仅通过 URL fragment 的视图参数（`&m=save`）区分本人取图视图与好友挑战视图。
2. **隐私优先**：勾选「隐藏呼号」时，呼号字段直接留空不写入载荷，而不是仅在视觉层打码。
3. **跨运行时确定性一致**：Dart 与浏览器 JS 各自实现编解码，并通过仓库内共享的黄金测试向量（golden fixtures）保证字节级互通。

### 3.2 载荷字段定义

采用紧凑短 key JSON 编码，再用 **Raw Deflate（RFC 1951，level 6）** 压缩并转为 **无填充 Base64URL（RFC 4648 §5）**：

> 注：浏览器原生 `CompressionStream('deflate-raw')` / `DecompressionStream('deflate-raw')` 在现代移动浏览器（含 iOS Safari 16.4+、Android Chrome/XWeb 103+）已普及；为兼容老版本微信内置 WebView，落地页自带一个极简纯 JS inflate 实现（约 3 KB minified，零外部 CDN 依赖）。

```json
{
  "v": 1,
  "c": "CQ-WW-SSB",
  "m": "run",
  "d": "standard",
  "a": "auto",
  "qs": 1234567890,
  "as": 987654321,
  "dm": 10,
  "sc": 14280,
  "q": 48,
  "ok": 45,
  "ce": 2,
  "ee": 1,
  "du": 1,
  "es": 600,
  "pc": 1,
  "ps": 24,
  "ts": 1796908800,
  "cs": "BG1XXX",
  "av": "0.4.0",
  "er": "t",
  "l": "zh-Hans",
  "th": "d",
  "vs": {
    "cs": "BA4YYY",
    "sc": 13960,
    "q": 46,
    "ok": 44,
    "es": 600
  }
}
```

字段说明与校验规则：

| Key | 类型 | 必填 | 含义与约束 |
| --- | --- | --- | --- |
| `v` | `int` | 是 | 协议版本号，固定为 `1` |
| `c` | `string` | 是 | 规范赛制 ID：`CQ-WPX` / `CQ-WW-SSB` / `ARRL-DX` / `IARU-HF` / `JIDX-SSB` |
| `m` | `string` | 是 | 模式 ID：`run` / `search-and-pounce` / `pileup` |
| `d` | `string` | 是 | 难度 ID：`beginner` / `standard` / `advanced` |
| `a` | `string` | 是 | 口音 ID：`auto` / `us` / `uk` / `jp` / `ru` / `in` |
| `qs` | `int` | 是 | `questionSeed`（`0..0x7fffffff`） |
| `as` | `int` | 是 | `audioSeed`（`0..0x7fffffff`） |
| `dm` | `int` | 是 | 挑战锁定预设时长（分钟，`1..180`） |
| `sc` | `int` | 是 | 总分（`>= 0`） |
| `q` | `int` | 是 | 去重后的有效 QSO 总数（`>= 1`） |
| `ok` | `int` | 是 | 完全正确的 QSO 数（`0..q`） |
| `ce` | `int` | 是 | 呼号错误数（`0..q`） |
| `ee` | `int` | 是 | 交换码错误数（`0..q`） |
| `du` | `int` | 否 | 重复通联数（默认 `0`） |
| `es` | `int` | 是 | 有效练习时长（秒，`>= 1`），用于还原准确速率 `q * 3600 / es` |
| `pc` | `int` | 否 | 暂停次数（默认 `0`） |
| `ps` | `int` | 否 | 暂停总时长（秒，默认 `0`） |
| `ts` | `int` | 是 | 结束时间 Unix 秒级时间戳（UTC） |
| `cs` | `string` | 否 | 操作员呼号（隐藏呼号或未填写时省略；上限 16 字符，仅允许 `[A-Z0-9/-]`） |
| `av` | `string` | 否 | 应用版本号，如 `0.4.0`（上限 24 字符） |
| `er` | `string` | 否 | 结束原因短码：`t`（timer 到时）/ `s`（stopped 手动停止）/ `e`（callsign_pool_exhausted）/ `r`（replay_completed） |
| `l` | `string` | 否 | 分享时选定的海报语言：`zh-Hans` / `zh-Hant` / `en` / `ja`（落地页据此初始化并允许切换） |
| `th` | `string` | 否 | 分享时选定的海报主题：`l`（晴空浅色）/ `d`（夜间电台深色） |
| `vs` | `object` | 否 | 可选应战对手摘要（关闭 VS 条幅时不写入）：`cs`（对手呼号，可空）、`sc`（对手分数）、`q`（对手 QSO）、`ok`（对手正确数）、`es`（对手有效时长秒数） |

### 3.3 体积与二维码密度预算

| 场景 | 压缩前 JSON | Raw Deflate + Base64URL | 完整 URL（`https://s.ssbrunner.com/#v1=...`） | 二维码版本（ECC L/M） |
| --- | --- | --- | --- | --- |
| 普通个人单 | ~220 B | ~175 字符 | ~205 字符 | Version 9–10（53×53 模块） |
| 含 VS 应战单 | ~285 B | ~215 字符 | ~245 字符 | Version 10–11（57×57 模块） |
| 本人取图（`&m=save`） | 同上 | 同上 | +7 字符 | Version 10–11 |

在桌面分享弹窗以 `200 × 200 dp` 以上渲染、或在 `1080 × 1440` 海报底栏以 `168 × 168 px`（带 ≥ 4 模块白边静区）渲染时，Version 10–11 在微信扫码与长按识别下均有充足容错余量。

### 3.4 链接与挑战口令格式

- **分享/挑战短链**：`https://s.ssbrunner.com/#v1=<base64url>`
- **本人取图短链**：`https://s.ssbrunner.com/#v1=<base64url>&m=save`
- **Web 端直达挑战链**：`https://app.ssbrunner.com/?challenge=v1:<base64url>`（Nightly 为 `https://nightly.ssbrunner.com/?challenge=v1:<base64url>`）
- **文本挑战口令**：`SSB-CHALLENGE-v1:<base64url>`
- **宽容解析器（客户端「粘贴挑战口令」输入框）**：用户无论是粘贴整段群聊文字战报、裸短链、Web 挑战链还是纯口令，解析器按正则顺序提取 `v1[:=]([A-Za-z0-9_-]{20,600})` 并解码校验，大幅降低粘贴出错率。

---

## 4. 成绩海报设计（3:4 竖版完整硬核复盘单）

### 4.1 尺寸、色板与视觉语言

- **导出规格**：固定 `1080 × 1440 px`（逻辑坐标系 `360 × 480`，3× 渲染），严格 3:4 竖版，匹配微信朋友圈单图展示比例。
- **双套主题色板**（直接复用 [app_theme.dart](../../lib/ui/theme/app_theme.dart) 的 Clear Sky 晴空系）：
  - **晴空浅色（Clear Sky Light）**：背景 `#F4F8FE` 渐变至 `#E6F0FC`，主卡片 `#FFFFFF`，品牌强调 `#0059BA`，主文字 `#182030`，次文字 `#4D5E73`，成功色 `#177D4B`，错误色 `#BA1A1A`。
  - **夜间电台深色（Clear Sky Dark）**：背景 `#070F1C` 渐变至 `#111E32`，主卡片 `#16253C`，品牌强调 `#A7CCFF` / `#6FD3ED`，主文字 `#E4ECF9`，次文字 `#B6C7DD`，成功色 `#6FDFAC`，错误色 `#FFB4AB`。
- **电台细节质感**：顶部细频率刻度纹理线（纯几何矢量绘制，无额外位图资源），所有数字启用等宽表格数字（tabular figures）对齐。

### 4.2 纵向信息层级（自上而下）

```text
┌─────────────────────────────────────────────┐  ← 1080 × 1440 (逻辑 360 × 480)
│ [Logo] SSB RUNNER          2026-12-10 14:25Z│  顶栏：品牌标识 + UTC 时间
│        OPERATOR: BG1XXX  (隐藏时省略/匿名)    │
├─────────────────────────────────────────────┤
│ [可选 VS 战绩条] ⚔ 挑战 BA4YYY · +320 分胜出 │  仅应战局且未关闭 VS 时显示
├─────────────────────────────────────────────┤
│ [CQ WW]  [Run]  [Standard]  [Auto]          │  场次标签胶囊（赛制/模式/难度/口音）
│                                             │
│                  SCORE                      │
│                 14,280                      │  主视觉大号等宽总分
│                                             │
│ ┌─────────────────┐ ┌─────────────────────┐ │
│ │ QSOs        48  │ │ RATE       288.0/h  │ │  核心指标 2×2 卡片
│ └─────────────────┘ └─────────────────────┘ │
│ ┌─────────────────┐ ┌─────────────────────┐ │
│ │ ACCURACY  93.8% │ │ DURATION     10:00  │ │
│ └─────────────────┘ └─────────────────────┘ │
├─────────────────────────────────────────────┤
│ 复盘明细（硬核全透明）                         │
│ 呼号错 2  ·  交换错 1  ·  重复 1              │
│ 暂停 1 次 (00:24)   ·   提前结束 / 正常完赛    │
│ SEED #1234567890   ·   v0.4.0               │
├─────────────────────────────────────────────┤
│ 扫码挑战同场题目                      ┌─────┐ │  底栏：引导语 + 网址 + 内嵌挑战二维码
│ 复现完全一致的呼号与波段条件           │ QR  │ │  （指向 s.ssbrunner.com/#v1=...）
│ ssbrunner.com                        └─────┘ │
└─────────────────────────────────────────────┘
```

### 4.3 两端渲染一致性策略

- **客户端（Flutter）**：编写纯 Canvas 绘制类 `SharePosterPainter`（基于 `dart:ui` `PictureRecorder` + `Canvas`），直接以确定性尺寸 `1080 × 1440` 离屏绘制输出 PNG 字节；预览区通过 `CustomPaint` 复用同一套绘制逻辑。
  - 好处：不依赖窗口 DPI 或当前控件布局宽度；可直接在无头 `flutter test` 中跑黄金图与像素断言；与 H5 Canvas 共享同一套坐标常量表。
- **落地页（`s.ssbrunner.com`）**：HTML5 `<canvas width="1080" height="1440">` 按同一份坐标与色板常量绘制，通过 `canvas.toDataURL('image/png')` 赋给真实 `<img src="data:image/png;base64,...">`。
- **顶栏品牌标识**：两端都使用 `assets/logo/logo_mark.png`（落地页同源 `/logo_mark.png`，必须与母图字节一致），按当前海报主题着色绘制在圆角强调色方块内；客户端异步解码后重绘预览与导出，落地页等 logo 就绪后再出图。加载失败时省略标识但不阻塞海报生成，不得回退到手绘柱状占位图标。
- **字体与排版策略**（详见 [分享页文案与字体一致性设计](./share_page_copy_and_font_parity_design.md)）：
  - **统一字符归属规则与双字重**：两端一律遵循 `Iosevka`（400/700）优先负责 ASCII/数字/符号、按语言拆分的 `Noto Sans SC` 子集仅负责 CJK/假名（同时修复 Flutter 端 `SharePosterPainter` 先 CJK 后 Iosevka 导致的混排跳变，并在两端补齐 `Iosevka-Bold` 700 字重以消除 44px 主总分跨引擎伪粗体差异）；英文海报全图直接使用 `Iosevka`。
  - **落地页同源极小 WOFF2 子集（零外部 CDN）**：`deploy/cloudflare/share/public/fonts/` 同源托管 `iosevka-{regular,bold}-sub.v1.woff2`（首屏带 `crossorigin` 预加载）以及仅包含海报 92–96 个非 ASCII 字符的按语言 `noto-{zh-Hans,zh-Hant,ja}-{regular,bold}.v1.woff2`（英文加载 0 KiB CJK，中日文按当前语言按需加载约 25–35 KiB，`/fonts/*` 启用 `immutable` 长缓存）；
  - **异步字体重绘与微排版对齐**：Canvas 绘制前通过 `document.fonts.load` 等待当前语言字体就绪（带 2500ms 超时降级与 `renderGeneration` 防竞态静默重绘），并对齐显式字距（`drawTrackedText`）、底部引导语两行折行（`maxLines: 2`）及垂直基线偏移。

---

## 5. 客户端分享弹窗与五种分享能力

### 5.1 触发入口与边界规则

1. **赛后复盘弹窗**（[training_review_overlay.dart](../../lib/ui/main_page/training_review_overlay.dart)）：底部操作栏改为「分享成绩」「重放本局」「关闭」。
2. **设置 → 历史记录**（[settings_sheet.dart](../../lib/ui/main_page/settings_sheet.dart)）：每条历史记录增加轻量分享图标按钮，可随时回顾并分享任意过往高分场次。
3. **0 QSO 拦截**：当 `review.qsoCount == 0` 时，分享按钮置灰（`onPressed: null`）并配 tooltip 提示「完成至少 1 条 QSO 后可分享」。
4. **提前停止 / 重放局**：允许分享；海报明细区域诚实标明有效时长、暂停次数与结束状态。

### 5.2 分享弹窗布局（`ShareSessionDialog`）

适配桌面与桌面 Web 的宽屏双栏弹窗（最大宽度 `820 dp`，窄窗自动折为上下滚动）：

- **左栏（实时海报预览 + 轻量控制条）**：
  - 居中展示 3:4 实时海报预览；
  - 预览下方紧凑工具条：
    - 主题分段按钮：`晴空浅` / `夜航深`
    - 语言下拉/分段：`简中` / `繁中` / `EN` / `日本語`（默认当前应用语言）
    - 隐私开关：`隐藏呼号`
    - VS 开关：`显示挑战对比`（仅应战局出现，默认开启）
- **右栏（五种分享动作）**：
  - **卡片 A：微信扫码发朋友圈**
    - 高对比白底二维码（指向 `s.ssbrunner.com/#v1=...&m=save`），随左侧开关实时更新；
    - 简明两步文案：「1. 手机微信扫一扫 → 2. 长按成绩单保存并发布朋友圈」。
  - **卡片 B：电脑端直接发送**
    - 主按钮：`复制图片`（写入剪贴板，成功后 toast 提示「已复制图片，可直接粘贴到微信 / QQ / Discord」）
    - 次按钮：`保存 PNG`（写入本地文件 / 浏览器下载）
  - **卡片 C：文字战报与同题挑战**
    - `复制文字战报`（带小预览或一键复制）
    - `复制挑战链接` / `复制挑战口令`

### 5.3 跨平台能力抽象（`lib/platform/share/`）

遵循仓库现有的条件导入模式（`*_native.dart` / `*_web.dart`）：

| 能力 | Web（Chromium 100+） | macOS | Windows | Linux |
| --- | --- | --- | --- | --- |
| PNG 离屏生成 | `SharePosterPainter` → `toImage(1080, 1440)` → PNG bytes | 同左 | 同左 | 同左 |
| 本地二维码矩阵 | 纯 Dart 包 `qr`（零原生依赖） | 同左 | 同左 | 同左 |
| 保存 PNG | `web` `Blob` + `<a download>` | `file_selector` `getSaveLocation` + `File.writeAsBytes` | 同左 | 同左 |
| 复制 PNG 到剪贴板 | `navigator.clipboard.write([ClipboardItem({'image/png': blob})])` | 轻量原生 `MethodChannel`（`NSPasteboard` 写入 `NSPasteboardTypePNG`） | 轻量原生 `MethodChannel`（Win32 `OpenClipboard` + `SetClipboardData` 写入 `PNG` 与 `CF_DIB` 双格式，确保微信/QQ/浏览器全兼容） | 轻量原生检测 `wl-copy --type image/png`（Wayland）或 `xclip -selection clipboard -t image/png`（X11）；工具缺失时禁用或降级提示使用「保存 PNG」 |
| 复制文字 / 口令 | `Clipboard.setData` | 同左 | 同左 | 同左 |

> **关键打包约束说明**：刻意**不引入 `super_clipboard`**，因为其依赖 `cargokit` / Rust 编译链，会破坏仓库当前的单文件构建和零额外工具链 CI（见 `docs/design/ci_linux_deps_zero_apt_design.md`）。macOS（~25 行 Swift）和 Windows（~50 行 C++）直接落在已有 `macos/Runner` 与 `windows/runner` 中，零新增外部编译依赖。

### 5.4 文字战报模板示例

中文（简体）示例：

```text
[SSB Runner 成绩单] BG1XXX · CQ WW · 主叫 · 标准 · 自动
总分 14,280 | 48 QSO | 288.0/h | 准确率 93.8% | 时长 10:00
明细：呼号错 2 · 交换错 1 · 重复 1 · 暂停 1 次 (00:24) | 种子 #1234567890
来挑战同一套题：https://s.ssbrunner.com/#v1=...
```

应战局会在首行后追加一行：`[PK] 同题挑战 vs BA4YYY：领先 +320 分（对方 13,960 分）`。英文、繁中、日文按 ARB 模板等价生成。

---

## 6. 「同题挑战」完整 PK 闭环

### 6.1 数据模型扩展（向后兼容）

1. **[session_review.dart](../../lib/training/session_review.dart)**：
   - 新增不可变值对象 `ChallengeTarget`：`challengerCallsign`（可空）、`score`、`qsoCount`、`correctCount`、`effectiveDurationSeconds`、`sourceAppVersion`（可空）。
   - `TrainingRunMetadata` 增加两个可选字段（默认 `null`，不破坏旧 JSON 反序列化与备份导入）：
     - `configuredDurationMinutes`（`int?`）：记录开局时锁定的设定时长；
     - `challengeTarget`（`ChallengeTarget?`）：若本局是应战局，持久化保存对手战绩快照（历史记录重看与再次分享时仍保留 VS 信息）。
   - `TrainingRunReview.toJson()` / `decode()` 兼容写入与读取上述可选字段；旧历史记录缺失 `configuredDurationMinutes` 时，分享挑战时长按 `(duration.inSeconds / 60).ceil().clamp(1, 180)` 回退。

### 6.2 `PendingChallenge` 与 `RunPlanResolver` 扩展

参考现有 `PendingReplay`（[pending_replay.dart](../../lib/training/pending_replay.dart)）的「不覆写用户常规设置」原则：

1. **新增 `PendingChallenge` 模型**（`lib/training/pending_challenge.dart`）：
   - 持有：`contestId`、`contestName`、`modeId`、`difficultyId`、`accentId`、`durationMinutes`、`questionSeed`、`audioSeed`、`target`（`ChallengeTarget`）、`armedAtUtc`。
   - 持久化于 `AppSettings`（`SharedPreferencesWithCache`），与 `pendingReplay` **互斥**：装载挑战时自动清空 `pendingReplay`，装载本地重放时自动清空 `pendingChallenge`。
   - 运行中拒绝装载（复用 `contestRunningCheck`）。
2. **扩展 [run_plan.dart](../../lib/contest_run/new/run_plan.dart) 与 [run_plan_resolver.dart](../../lib/contest_run/new/run_plan_resolver.dart)**：
   - `RunPlanSource` 新增枚举值：`enum RunPlanSource { pending, challenge, settings }`。
   - `RunPlan` 新增字段：`accentId`（`String`）、`durationMinutes`（`int`）、`challengeTarget`（`ChallengeTarget?`）。
   - `RunPlanResolver.resolve` 新增 `pendingChallenge` 入参：
     - 校验 `ContestRegistry.canonicalId(pendingChallenge.contestId)`、`modeId`、`difficultyId`、`accentId`、`durationMinutes`；
     - 若合法，返回 `RunPlan(source: RunPlanSource.challenge, ...)`，**不要求本地 SQLite `ReplayLog`**，直接驱动 `SessionRandom(questionSeed)` 与 `SessionRandom(audioSeed)` 实时生成完全相同的呼号/交换/底噪序列；
     - 若赛制 ID 无法识别（例如来自更高版本的未来赛制），显式中止并给出清晰提示，不静默混入当前设置。
3. **开局链路（[contest_manager.dart](../../lib/contest_run/new/contest_manager.dart)）**：
   - 继续复用现有的 `_stationExchangeErrors(plan)` 前置校验：若用户当前未配置该挑战赛制所需的呼号或分区交换，会阻止开局并引导补全，且**保留 `pendingChallenge` 不被消耗**。
   - 通过所有校验后，清空 `pendingChallenge`（**不覆写**用户常规的 `contestId / mode / difficulty / accent / duration` 设置），用 `plan.accentId` 构造 `AccentPolicy`，用 `plan.durationMinutes` 启动 `ContestTimer`，并在 `_activeRun` 记录 `configuredDurationMinutes` 与 `challengeTarget`。
   - 正常局和本地重放局行为与现有逻辑保持 100% 一致。

### 6.3 挑战装载入口与待命状态 UI

1. **顶栏入口（[app_topbar.dart](../../lib/ui/main_page/app_topbar.dart)）**：
   - 在快捷键参考按钮左侧增加一个轻量图标按钮（如 `Icons.emoji_events_outlined` / 挑战口令 tooltip），点击打开「接受同题挑战」弹窗：
     - 多行输入框，支持粘贴口令、短链或整段战报，实时解析并预览挑战摘要（对手呼号/分数、赛制/模式/难度/口音/时长，若版本号与当前不一致则显示温和提示「对方版本为 vX.Y.Z，题库细节可能略有差异」）；
     - 点击「装载挑战」写入 `PendingChallenge` 并关闭弹窗。
2. **Web URL 自动装载**：
   - Web 启动完成首次 `AppSettings` 初始化后，检测 `Uri.base.queryParameters['challenge']`；
   - 若解码合法，自动调用 `settings.armChallenge(...)` 并弹出 toast 提示，同时调用 `window.history.replaceState` 移除 `?challenge=...` 查询参数，防止用户刷新页面时重复覆盖状态。
3. **待命胶囊与横幅**：
   - 复用 [replay_armed_banner.dart](../../lib/ui/main_page/replay_armed_banner.dart) 的视觉与交互规范，在 `SessionPanel` 顶栏显示「挑战待命」状态胶囊（展示目标呼号与目标分数），展开弹层可查看锁定参数并支持「取消挑战（带撤销 toast）」；
   - 设置抽屉中同样展示待命提示条，说明本次开局将使用挑战锁定参数而不改动下方常规设置。

### 6.4 赛后 PK 结算对比

当 `review.metadata.challengeTarget != null` 时，[training_review_overlay.dart](../../lib/ui/main_page/training_review_overlay.dart) 在标题下方渲染一块紧凑的 **VS 战绩对比卡**：

- 顶部状态徽标：`胜出 +320 分`（成功色）/ `平局`（中性色）/ `差距 -150 分`（次要色）；
- 关键维度并排差值：总分差、QSO 差、准确率差（百分点）、速率差（/h）；
- 点击「分享成绩」默认开启 VS 战绩条幅，方便回发群聊/朋友圈接力 PK。

---

## 7. 独立分享落地页 Worker（`s.ssbrunner.com`）与部署设计

### 7.1 仓库目录与 Wrangler 配置

与 `deploy/cloudflare/web/` 和 `deploy/cloudflare/crash-proxy/` 同级新增 `deploy/cloudflare/share/`：

```text
deploy/cloudflare/
├── web/                  # app.ssbrunner.com / nightly.ssbrunner.com
├── crash-proxy/          # /api/crash
├── scripts/
│   └── sync-share-i18n.mjs       # 从 ARB 与 ContestRegistry 生成分享页共享字典
├── share/                # 新增：单一规范域名 s.ssbrunner.com
│   ├── wrangler.jsonc
│   └── public/
│       ├── index.html            # 极简落地页壳（预加载 Iosevka WOFF2，无外部 CDN）
│       ├── i18n_shared.generated.js  # 由 ARB 与 ContestRegistry 自动同步的共享字典
│       ├── app.js                # 解码 v1 + PAGE_I18N + 双视图状态 + Canvas 渲染 + 交互
│       ├── inflate.js            # 轻量 RFC 1951 inflate 兜底（兼容老 WebView）
│       ├── qr.js                 # 极简 QR 矩阵绘制（用于海报底部内嵌二维码）
│       ├── styles.css            # 含按语言拆分的 @font-face 声明
│       ├── fonts/                # 同源极小海报 WOFF2 子集（iosevka-*.woff2 + noto-*.woff2）
│       ├── logo_mark.png         # 复用 assets/logo/logo_mark.png
│       └── _headers              # 普通安全头（/fonts/* 设 immutable 长缓存，不设 COOP/COEP 与 SW）
└── test/
    ├── wrangler-config.test.ts   # 扩展覆盖 share/wrangler.jsonc
    └── share-codec.test.ts       # 验证 JS 解码、ARB/赛制文案强一致、字体子集覆盖与安全基线
```

`deploy/cloudflare/share/wrangler.jsonc` 核心结构：

```jsonc
{
  "$schema": "../node_modules/wrangler/config-schema.json",
  "name": "ssb-runner-share",
  "compatibility_date": "2026-12-05",
  "workers_dev": true,
  "preview_urls": true,
  "assets": {
    "directory": "./public",
    "not_found_handling": "single-page-application"
  },
  "routes": [
    {
      "pattern": "s.ssbrunner.com",
      "custom_domain": true
    }
  ]
}
```

### 7.2 微信内置浏览器兼容关键点

1. **长按保存图片必须使用 `data:image/png;base64,...`**：在微信 iOS WKWebView 与 Android XWeb 中，`<img src="blob:...">` 常出现长按无「保存图片」菜单或保存失败；将 Canvas 直接导出为 `data:` URL 挂载到真实的 `<img>` 元素，且不给图片加 `pointer-events: none` / `-webkit-touch-callout: none`，可稳定触发微信原生「保存图片 / 转发给朋友」。
2. **零外部字体与 CDN 请求**：所有 JS/CSS/Logo 以及同源 WOFF2 海报字体子集全部同源静态托管，不请求 Google Fonts / unpkg，确保微信内置浏览器环境下秒开无阻塞。
3. **无 COOP/COEP、无 Service Worker**：落地页不涉及 SharedArrayBuffer，保持普通 HTTPS 响应头即可，彻底避开微信 WebView 缓存陈旧问题。
4. **损坏或异常链接兜底**：若 `#v1=...` 缺失、解码失败或字段超界，展示友好的「成绩链接无效或已损坏」卡片与官网入口，不出现白屏或未捕获异常。

### 7.3 双视图交互细节

- **本人扫码取图视图（URL 含 `&m=save`）**：
  - 顶部显眼提示条：「长按下方成绩单保存图片，即可发布到微信朋友圈」；
  - 中部直接展示全宽高清 `<img>`（3:4 完整复盘单）；
  - 底部提供轻量切换（浅色/深色、语言切换，切换后即时重绘 `<img>`）以及「复制文字战报」按钮。
- **好友挑战视图（海报底部二维码默认视图）**：
  - 顶部展示高清成绩单预览图（同样支持长按保存）；
  - 紧跟主行动卡「接受这场同题挑战」：
    - 检测到桌面浏览器 → 主按钮「立即在浏览器开打」（始终跳转 Stable `https://app.ssbrunner.com/?challenge=v1:...`）+ 次按钮「复制挑战口令（供桌面客户端使用）」+ 下方轻量辅助链接「或使用 Nightly 测试版打开」（跳转 `https://nightly.ssbrunner.com/?challenge=v1:...`）；
    - 检测到手机浏览器（含微信） → 主按钮「复制挑战口令」+ 简明提示「训练台需使用电脑物理键盘，复制口令后可在电脑端 SSB Runner 或桌面 Chrome 打开 `app.ssbrunner.com` 应战」+ 官网下载链接 `https://ssbrunner.com`。

### 7.4 客户端域名配置与 CI 部署

- 在 [app_info.dart](../../lib/common/app_info.dart) 新增编译期配置 `APP_SHARE_BASE_URL`（默认 `https://s.ssbrunner.com`）；桌面版、Stable Web 与 Nightly Web **全渠道统一使用 `https://s.ssbrunner.com`**，避免将临时预览域名永久编码进用户分享出的二维码与短链。
- 扩展 [.github/workflows/deploy-web.yml](../../.github/workflows/deploy-web.yml)：
  - `workflow_dispatch` 的 `target` 选项增加 `share`（`all` / `web` / `crash-proxy` / `share`）；
  - 当提交合入 `main` 且改动 `deploy/cloudflare/share/**`（或手动触发 `target=share`/`all`）时，**直接部署单一 `ssb-runner-share` Worker 到 `s.ssbrunner.com`，无需重编 Flutter Web WASM，也不随 `vX.Y.Z` tag 重复触发**；
  - 合并前需要在手机微信实机验证分享页改动时，通过 `npm run preview:share -- --preview-alias <name>` 上传 Cloudflare Workers 临时 Preview URL 进行验证。

---

## 8. 安全、隐私与边界条件清单

| 风险 / 边界 | 应对措施 |
| --- | --- |
| 落地页 XSS 风险（外部构造 `cs` / `av` 等字段） | 落地页所有 DOM 文本一律使用 `textContent`（严禁 `innerHTML`）；Canvas 使用 `fillText` 且对每个字段做字符白名单与最大长度截断 |
| 超长 URL 导致解压尺寸膨胀（Zip Bomb） | 解码前限制 Base64URL 最大长度 `<= 1024` 字符，inflate 解压输出硬上限 `<= 2048` 字节，超限直接拒绝 |
| 呼号隐私外露 | 勾选「隐藏呼号」时，载荷中完全省略 `cs` 字段；落地页与海报均不会出现原呼号 |
| 跨版本题库差异（如未来新增呼号池或调整计分） | 载荷携带 `av`（发起人版本号）；客户端装载挑战时若版本不同，在待命面板给出温和提示（不阻止开打） |
| 离线使用客户端 | 离线状态下：海报渲染、复制图片、保存 PNG、复制文字战报、复制口令、生成二维码均 100% 可用；仅手机扫码打开 `s.ssbrunner.com` 需要手机有网 |
| Linux 缺失 `wl-copy` / `xclip` | 平台实现探测不到剪贴板工具时返回明确的状态码，弹窗 toast 引导使用「保存 PNG」，绝不崩溃或弹窗卡死 |
| 手机端访问 `app.ssbrunner.com/?challenge=...` | 若用户在手机浏览器误点直达链，复用现有手机拦截页展示友好提示并保留引导去电脑端打开 |

---

## 9. 分阶段实施计划与验收标准

### Phase 1：协议层 + 同题挑战闭环

- **主要产出**：
  - `lib/training/share_payload.dart`（`v1` 编解码、口令/链接提取正则、严格校验）
  - `test/fixtures/share_payload_vectors.json`（Dart 与 JS 共享的黄金测试向量）
  - 扩展 `TrainingRunMetadata`、`TrainingRunReview`（`configuredDurationMinutes`、`ChallengeTarget`）
  - 新增 `lib/training/pending_challenge.dart`，扩展 `AppSettings`、`RunPlan`、`RunPlanResolver`、`ContestManager`
  - 顶栏挑战口令入口 + 粘贴解析弹窗 + 待命胶囊/横幅 + Web `?challenge=` 自动装载
  - `TrainingReviewOverlay` 赛后 VS 对比卡片
- **验收**：
  - 单元与 widget 测试覆盖编解码、异常输入拒绝、重放/挑战互斥、未配置呼号/交换时不消耗 `PendingChallenge`、按双种子复现一致题目与时长、赛后 VS 差值计算。

### Phase 2：分享弹窗 + 3:4 完整复盘单海报 + 本地 5 种分享

- **主要产出**：
  - 引入纯 Dart `qr` 依赖（更新 `pubspec.yaml` 并跑 `tool/packaging/` 静态契约校验）
  - `lib/ui/share/share_poster_painter.dart`（`1080 × 1440` 晴空浅/夜航深双主题 + 4 语言 + 隐藏呼号 + 可选 VS 条幅 + 底部内嵌二维码）
  - `lib/ui/share/share_session_dialog.dart` 与文字战报生成器
  - `lib/platform/share/`（PNG 保存、Web Clipboard PNG、macOS Swift / Windows C++ / Linux 剪贴板 PNG 桥接）
  - 接入 `TrainingReviewOverlay` 与 `settings_sheet.dart` 历史记录列表（0 QSO 置灰）
  - 补齐 4 套 ARB 国际化文案（`en` / `zh` / `zh_Hans` / `zh_Hant` / `ja`）
- **验收**：
  - `flutter analyze` 与全量 `flutter test` 通过；
  - 桌面端（macOS / Windows / Linux）与 Web 端实测：保存 PNG 清晰度正确、复制图片可直接粘贴到微信/QQ/Discord、语言与主题/隐私开关即时生效。

### Phase 3：独立分享 Worker（`s.ssbrunner.com`）与 CI 集成

- **主要产出**：
  - `deploy/cloudflare/share/`（`wrangler.jsonc` + `public/` 轻量无依赖静态资源）
  - `deploy/cloudflare/test/share-codec.test.ts`（用同一份黄金测试向量验证 JS 解码）与 `wrangler-config.test.ts` 扩展
  - 更新 `.github/workflows/deploy-web.yml`、`deploy/cloudflare/README.md` 与 `AppInfo.shareBaseUri`
- **验收**：
  - `cd deploy/cloudflare && npm run typecheck && npm test` 与 `wrangler deploy --dry-run` 全通过；
  - 通过 `npm run preview:share -- --preview-alias <name>` 预览验证或合入 `main` 部署到 `s.ssbrunner.com` 后，在 **iOS 微信** 与 **Android 微信** 实机验证：
    1. 扫桌面端二维码秒开取图页，长按成绩单成功「保存图片」与「转发」；
    2. 朋友圈发图后，另一台手机长按识别图片底部小二维码，正常进入挑战视图并成功复制口令；
    3. 电脑浏览器打开短链，点击「立即在浏览器开打」自动跳转到 `app.ssbrunner.com/?challenge=...`（以及点击次级链接跳转到 `nightly.ssbrunner.com/?challenge=...`）并完成一局 PK 闭环。
