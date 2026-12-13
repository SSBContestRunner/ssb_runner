# 分享页（`s.ssbrunner.com`）文案与海报字体一致性设计方案

> 状态：已实施（[#126](https://github.com/SSBContestRunner/ssb_runner/pull/126)）。
> 基线：`d746ae6`（`main`）
> 适用范围：Flutter 桌面端与桌面 Web（`SharePosterPainter`、`pubspec.yaml`、`tool/build_fonts.py`）、独立静态分享落地页（`deploy/cloudflare/share/`，`s.ssbrunner.com`）、跨端契约测试与 CI 门禁
> 关联文档：[赛后成绩分享与同题挑战设计](./session_share_and_challenge_design.md)、[合规版设计](./session_share_and_challenge_design_compliance.md)、[Cloudflare 部署说明](../../deploy/cloudflare/README.md)

---

## 0. 结论与拍板决策摘要

针对分享落地页 `s.ssbrunner.com` 与 App（`ShareSessionDialog`、`SharePosterPainter`、`buildShareTextReport`）之间存在的文案分叉与海报字体差异，以下 3 项核心决策已拍板固化，作为后续实施与验收的唯一基线：

| # | 议题 | 最终拍板决策 |
| --- | --- | --- |
| 1 | **文案同步机制** | 以 Flutter App 的 `ContestRegistry` 与 `lib/l10n/app_{zh_Hans,zh_Hant,en,ja}.arb` 为唯一事实来源（SSOT），新增构建同步脚本生成零依赖静态文件 `deploy/cloudflare/share/public/i18n_shared.generated.js`，将手写拼接函数统一替换为 ARB 占位符模板，并由 CI 契约测试强拦截漂移 |
| 2 | **分享页独有文案漂移** | 将 `app.js` 独有文案中的 **7 处**与 App 术语/用字不一致（如 `Nightly 预览版` → `Nightly 测试版`、繁体 `發佈` → `發布`、日语 `リザルト` → `成績` 等）一并统一 |
| 3 | **海报字体与排版对齐（选项 A）** | 两端统一采用 **Iosevka 优先（ASCII/数字/符号）+ 按语言 Noto Sans SC 子集回退（CJK/假名）** 规则并修复 App 端混排回退顺序缺陷；两端同步补齐 **`Iosevka-Bold`（700）** 消除 44px 主总分跨引擎伪粗体差异；`s.ssbrunner.com` 同源托管极小海报专用 WOFF2 子集（按语言按需加载，零外部 CDN），并同步对齐字距、两行折行、垂直基线与异步字体重绘 |

---

## 1. 全量现状审计与根因分析

### 1.1 文案与赛制名不一致清单

经逐字段对照 [app.js](../../deploy/cloudflare/share/public/app.js) 与 App 端 [contest_definition.dart](../../lib/contest_type/contest_definition.dart)、[domain_l10n.dart](../../lib/l10n/domain_l10n.dart)、[share_poster_painter.dart](../../lib/ui/share/share_poster_painter.dart)、[share_text_report.dart](../../lib/ui/share/share_text_report.dart) 及 4 套 ARB 文件，共查出 **40 处 1:1 映射不一致** 与 **7 处分享页独有文案术语漂移**。

#### A. 赛制名称（跨全部 4 种语言，影响海报标签与文字战报）— 1 处

| 赛制 ID | 分享页现值（`CONTEST_NAMES`） | 目标值 / App 事实来源（`ContestDefinition.name`） |
| --- | --- | --- |
| `JIDX-SSB` | `JIDX SSB` | `JIDX` |

> 其余 4 项（`CQ-WPX` → `CQ WPX`、`CQ-WW-SSB` → `CQ WW`、`ARRL-DX` → `ARRL DX`、`IARU-HF` → `IARU HF`）已一致。

#### B. 核心领域枚举（模式 / 难度 / 口音，展示在海报标签与文字战报）— 20 处

| `app.js` 字段 | 语言 | 分享页现值 | 目标值（App 现值） | App ARB Key |
| --- | --- | --- | --- | --- |
| `diffs.advanced` | `zh-Hans` | `高阶` | `进阶` | `difficultyAdvanced` |
| `diffs.advanced` | `zh-Hant` | `高階` | `進階` | `difficultyAdvanced` |
| `modes.run` | `ja` | `Run` | `ランモード` | `modeRun` |
| `modes['search-and-pounce']` | `zh-Hans` | `扫频` | `搜索应答` | `modeSearchAndPounce` |
| `modes['search-and-pounce']` | `zh-Hant` | `掃頻` | `搜尋應答` | `modeSearchAndPounce` |
| `modes['search-and-pounce']` | `en` | `Search & Pounce` | `S&P` | `modeSearchAndPounce` |
| `modes['search-and-pounce']` | `ja` | `Search & Pounce` | `S&P` | `modeSearchAndPounce` |
| `modes.pileup` | `zh-Hans` | `Pileup` | `叠呼` | `modePileup` |
| `modes.pileup` | `zh-Hant` | `Pileup` | `疊呼` | `modePileup` |
| `modes.pileup` | `en` | `Pileup` | `Pile-up` | `modePileup` |
| `modes.pileup` | `ja` | `Pileup` | `パイルアップ` | `modePileup` |
| `accents.us` | `zh-Hans` | `北美` | `美国` | `accentUs` |
| `accents.us` | `zh-Hant` | `北美` | `美國` | `accentUs` |
| `accents.us` | `en` | `North America` | `US` | `accentUs` |
| `accents.us` | `ja` | `北米` | `アメリカ` | `accentUs` |
| `accents.uk` | `ja` | `英国` | `イギリス` | `accentUk` |
| `accents.in` | `zh-Hans` | `印度` | `印度/东南亚` | `accentIndiaSea` |
| `accents.in` | `zh-Hant` | `印度` | `印度/東南亞` | `accentIndiaSea` |
| `accents.in` | `en` | `India` | `India / SEA` | `accentIndiaSea` |
| `accents.in` | `ja` | `インド` | `インド・東南アジア` | `accentIndiaSea` |

#### C. 海报正文、PK 对比与文字战报模板 — 16 处

| 语言 | `app.js` 字段 | 分享页现值 | 目标值（App 现值） | App ARB Key |
| --- | --- | --- | --- | --- |
| `zh-Hant` | `behindBy` | `落後 -{points} 分` | `差距 -{points} 分` | `challengeVsBehind` |
| `ja` | `accuracy` | `正答率` | `正解率` | `sharePosterAccuracy` |
| `ja` | `callErr` | `コール誤` | `コール誤り` | `sharePosterCallsignErrors` |
| `ja` | `exchErr` | `交換誤` | `交換誤り` | `sharePosterExchangeErrors` |
| `ja` | `endedT` | `完了` | `完走` | `sharePosterEndedCompleted` |
| `ja` | `endedE` | `コールサイン枯渇` | `コールプール枯渇` | `sharePosterEndedPool` |
| `ja` | `scanPrompt` | `スキャンして同条件で挑戦` | `スキャンして同じ問題に挑戦` | `sharePosterScanPrompt` |
| `ja` | `scanBody` | `同じコールサインとバンドコンディションを再現` | `同じコールサインとバンド条件を再現` | `sharePosterScanBody` |
| `ja` | `wonBy` | `+{points} 点リード` | `リード +{points} 点` | `challengeVsWin` |
| `ja` | `tie` | `同点` | `引き分け` | `challengeVsTie` |
| `ja` | `behindBy` | `-{points} 点差` | `ビハインド -{points} 点` | `challengeVsBehind` |
| `ja` | `reportHeader` | `[SSB Runner 戦績] ...` | `[SSB Runner 成績] ...` | `shareTextHeader` |
| `ja` | `reportVs` | `[PK] チャレンジ vs {name}：{result}（相手 {score} 点）` | `[PK] 同シードチャレンジ vs {name}: {result}（相手 {score} 点）` | `shareTextVs` |
| `ja` | `reportMetrics` | `... \| 正答率 {accuracy}% \| {duration}` | `... \| 正解率 {accuracy}% \| 時間 {duration}` | `shareTextMetrics` |
| `ja` | `reportDetails` | `詳細：コール誤 ... · 交換誤 ...` | `詳細: コール誤り ... · 交換誤り ...` | `shareTextDetails` |
| `ja` | `reportChallenge` | `同じ問題に挑戦：{url}` | `同じ問題に挑戦: {url}` | `shareTextChallenge` |

#### D. 分享页交互控件与反馈提示 — 3 处

| 语言 | `app.js` 字段 | 分享页现值 | 目标值（App 现值） | App ARB Key |
| --- | --- | --- | --- | --- |
| `zh-Hans` | `copiedToken` | `挑战口令已复制` | `已复制挑战口令` | `shareTokenCopied` |
| `ja` | `themeLight` | `クリアスカイ` | `晴空ライト` | `shareThemeLight` |
| `ja` | `themeDark` | `ナイト無電室` | `夜間ラジオ` | `shareThemeDark` |

#### E. 分享页独有文案术语漂移（`PAGE_I18N`，无 1:1 ARB Key，已拍板一并统一）— 7 处

| 语言 | `app.js` 字段 | 分享页现值 | App 相关参照 | 统一后目标值 |
| --- | --- | --- | --- | --- |
| `zh-Hans` | `openNightlyLink` | `或使用 Nightly 预览版打开` | `switchToNightly`: `Nightly 测试版` | `或使用 Nightly 测试版打开` |
| `zh-Hant` | `openNightlyLink` | `或使用 Nightly 預覽版開啟` | `switchToNightly`: `Nightly 測試版` | `或使用 Nightly 測試版開啟` |
| `zh-Hant` | `saveBanner` | `長按下方成績單儲存圖片，即可發佈到微信朋友圈` | `shareScanSteps`: `…發布朋友圈` | `長按下方成績單儲存圖片，即可發布到微信朋友圈` |
| `ja` | `openNightlyLink` | `または Nightly プレビュー版で開く` | `switchToNightly`: `Nightly 版へ切り替え` | `または Nightly 版で開く` |
| `ja` | `pageTitle` | `SSB Runner · リザルト` | `shareScore` / `shareTextHeader`: `成績` | `SSB Runner · 成績` |
| `ja` | `saveBanner` | `下のスコアカードを長押しして画像を保存し、SNS で共有できます` | `shareScanSteps`: `成績表を長押しして…` | `下の成績表を長押しして画像を保存し、SNS で共有できます` |
| `ja` | `challengeCardTitle` | `同じシードのチャレンジに挑戦` | `challengeDialogTitle`: `同シードチャレンジを受ける` | `同シードチャレンジに挑戦` |

---

### 1.2 海报字体与排版不一致诊断

逐行核对 [share_poster_painter.dart](../../lib/ui/share/share_poster_painter.dart)、[app_theme.dart](../../lib/ui/theme/app_theme.dart)、[app_fonts.dart](../../lib/ui/theme/app_fonts.dart)、[tool/build_fonts.py](../../tool/build_fonts.py) 与 [app.js](../../deploy/cloudflare/share/public/app.js#L549-L740) 后，共查出 **7 项**造成两端出图视觉不一致的根因：

| 编号 | 差异维度 | App 端现状（`SharePosterPainter`） | 分享网页现状（`app.js`） | 视觉与工程影响 |
| --- | --- | --- | --- | --- |
| **F1** | **等宽与数字字体（`mono`）** | 内置窄体等宽 `Iosevka 34.9.1`（`fonts/Iosevka-Regular-sub.ttf`） | 系统栈 `ui-monospace, SFMono-Regular, Menlo, Consolas, monospace` | 44px 主总分、`SSB RUNNER`、2×2 指标卡数值、UTC 时间戳、种子号在网页上明显更宽，且各系统差异显著 |
| **F2** | **英文海报主字体** | `_needsCjk == false` 时，全图文本一律使用 `Iosevka` | 全图正文与芯片使用系统 `sans` | 英文海报的标题、芯片、指标名、明细在两端字形完全不同 |
| **F3** | **CJK 字体** | 内置 `Noto Sans SC 2.004` 按语言子集（`fonts/noto/NotoSansSC-{zhHans,zhHant,ja}-{Regular,Medium,Bold}-sub.otf`） | 系统 `PingFang SC / Microsoft YaHei / Noto Sans CJK SC` | iOS 呈苹方、Windows 呈微软雅黑，字面比例、重心与字重均不同于 App |
| **F4** | **CJK 混排中的 ASCII 归属顺序（App 端隐性缺陷）** | `SharePosterPainter._painter` 将 `fontFamily` 设为 `_cjkFamily`、将 `Iosevka` 放在 `fontFamilyFallback`（[L642–L643](../../lib/ui/share/share_poster_painter.dart#L642-L643)），与全 App 的 `AppDataText`（[app_theme.dart](../../lib/ui/theme/app_theme.dart#L181-L182)）相反。实测 `NotoSansSC-zhHans-Regular-sub.otf` 仅含 71 个 ASCII（缺失 `3,4,6,7,M,Y,,` 等字符） | 系统 `sans` 统一渲染中英文 | App 中文/日语海报中同一串数字或呼号（如 `呼号错 3 · 交换错 2`、`VS BA4YYY`）同时混用 Noto 与 Iosevka 两种字形；且网页端与 App 端拉丁字符比例不一致 |
| **F5** | **`Iosevka` 粗体字重（`w600`/`w700`）** | App 仅打包了 `Iosevka-Regular-sub.ttf`（400），海报中的 `w600`/`w700` 依赖 Skia 合成伪粗体（faux-bold） | 系统等宽字体使用系统原生 Bold（700） | 若不统一提供真粗体，44px 主总分在 Skia / WebKit / Blink 下的伪粗体笔画粗细仍会不同 |
| **F6** | **字距与两行折行** | `SSB RUNNER`（`0.4`）、`SCORE`（`1.0`）、`details`（`0.47`）带显式 `letterSpacing`；`scanBody` 允许 `maxLines: 2` | 未设置 `letterSpacing`；`scanBody` 单行直接省略号截断 | 标题呼吸感不同，且底部较长说明语在网页端容易被截断 |
| **F7** | **行框基线偏移与异步字体绘制时序** | Flutter `TextPainter` 使用 `height: 1.25` 居中排版，且导出 PNG 前已完成 `await loadAppFontsForLocale()` | Canvas 使用 `textBaseline = 'top'` 与针对系统字体的手调 `y` 偏移，并在 `DOMContentLoaded` 同步调用 `toDataURL('image/png')` | 1）网页引入自定义 WOFF2 后若不等待字体就绪即导出 PNG，会把系统回退字体永久光栅化进 `<img>`；2）换真字体后需重校 `y` 偏移 |

### 1.3 根因总结

1. **双源手工维护**：`app.js` 独立手写 `CONTEST_NAMES` 与 `I18N`，ARB 更新后无同步机制与编译期绑定。
2. **手写模板拼接**：7 个格式化函数在 JS 中手写字符串拼接，导致日语全角标点、前缀漏词（`時間 `）等细微漂移。
3. **缺少跨端契约门禁**：[share-codec.test.ts](../../deploy/cloudflare/test/share-codec.test.ts) 此前只覆盖了 Token 编解码、QR 矩阵与少量正则匹配，未校验与 ARB / `ContestRegistry` 的文案对齐，也未校验字体覆盖。
4. **字体与微信弱网预算的旧权衡过时**：原设计为保持首屏 `< 40 KB` 采用系统字体栈，但实测海报仅涉及 `Regular(400)` 与 `Bold(700)` 两档字重，且每种语言海报非 ASCII 字符仅 **92–96 个**（英文 **0 个**），完全可以在 **100% 同源、零外部 CDN、按需加载数十 KiB** 的前提下使用完全一致的字体。

---

## 2. 文案单一事实来源与同步方案

### 2.1 唯一事实来源（SSOT）与字典拆分

- **赛制名称 SSOT**：[lib/contest_type/contest_definition.dart](../../lib/contest_type/contest_definition.dart) 中的 `ContestRegistry.all`（`id` → `name`）。
- **共享文案 SSOT**：`lib/l10n/app_{zh_Hans,zh_Hant,en,ja}.arb`（`app_zh.arb` 保持与 `app_zh_Hans.arb` 同步）。
- **落地页独有文案**：仅保留 App 无对应的 **13 个**页面专属 key（`PAGE_I18N`，含第 1.1.E 节已统一修正的 7 项）留在 `app.js` 中维护。

### 2.2 生成脚本与共享产物

1. **新增脚本** `deploy/cloudflare/scripts/sync-share-i18n.mjs`：
   - 读取 4 套 ARB 文件的 **46 个共享 key**（对应 `app.js` 字典内的 37 个结构项：27 个静态文案 + 7 个模板 + 3 个领域枚举组共 12 项）与 `ContestRegistry.all` 的赛制 ID/名称映射。
   - 生成 `deploy/cloudflare/share/public/i18n_shared.generated.js`（同时兼容浏览器全局变量 `root.SSBShareSharedI18n` 与 Node.js `module.exports`，不含外部依赖）。
   - 支持 `--check` 模式：在内存中重新生成并与磁盘文件字节对比，不一致时非零退出。
2. **更新 `deploy/cloudflare/package.json` 脚本**：
   - `"sync:share-i18n": "node scripts/sync-share-i18n.mjs"`
   - `"check:share-i18n": "node scripts/sync-share-i18n.mjs --check"`
3. **46 个共享 ARB Key 映射表**（由脚本与契约测试共同引用）：
   - **控件与基础标签（27 个）**：`themeLight`→`shareThemeLight`、`themeDark`→`shareThemeDark`、`copyReport`→`shareCopyText`、`copiedReport`→`shareTextCopied`、`copyTokenMobileBtn`→`shareCopyToken`、`copiedToken`→`shareTokenCopied`、`operator`→`sharePosterOperator`、`anonymousOp`→`sharePosterAnonymousOperator`、`anonymousTarget`→`challengeAnonymous`、`score`→`sharePosterScore`、`qsos`→`sharePosterQsos`、`rate`→`sharePosterRate`、`accuracy`→`sharePosterAccuracy`、`duration`→`sharePosterDuration`、`details`→`sharePosterDetails`、`callErr`→`sharePosterCallsignErrors`、`exchErr`→`sharePosterExchangeErrors`、`dup`→`sharePosterDuplicates`、`paused`→`sharePosterPaused`、`seed`→`sharePosterSeed`、`endedT`→`sharePosterEndedCompleted`、`endedS`→`sharePosterEndedEarly`、`endedE`→`sharePosterEndedPool`、`endedR`→`sharePosterEndedReplay`、`scanPrompt`→`sharePosterScanPrompt`、`scanBody`→`sharePosterScanBody`、`tie`→`challengeVsTie`。
   - **占位符模板（7 个）**：`wonBy`→`challengeVsWin`、`behindBy`→`challengeVsBehind`、`reportHeader`→`shareTextHeader`、`reportVs`→`shareTextVs`、`reportMetrics`→`shareTextMetrics`、`reportDetails`→`shareTextDetails`、`reportChallenge`→`shareTextChallenge`。
   - **领域枚举（12 个）**：`modes.{run,search-and-pounce,pileup}` → `modeRun` / `modeSearchAndPounce` / `modePileup`；`diffs.{beginner,standard,advanced}` → `difficultyBeginner` / `difficultyStandard` / `difficultyAdvanced`；`accents.{auto,us,uk,jp,ru,in}` → `accentAuto` / `accentUs` / `accentUk` / `accentJapan` / `accentRussia` / `accentIndiaSea`。

### 2.3 模板渲染与 `app.js` 集成

- **统一占位符插值**：7 个模板直接保留 ARB 原串（如 `"[SSB Runner 成績] {callsign} · {contest} · {mode} · {difficulty} · {accent}"`、`"{points}"` 等），在 `app.js` 中新增轻量 `formatTemplate(tpl, vars)` 做 `{key}` 替换，彻底消除手拼函数造成的标点与空格偏差。
- **`index.html` 加载顺序**：在 `app.js` 之前引入 `<script src="/i18n_shared.generated.js" defer></script>`。
- **`app.js` 合并与导出**：合并 `SSBShareSharedI18n` 与 `PAGE_I18N` 形成完整 `I18N`，导出 `CONTEST_NAMES` 与 `I18N` 供自动化测试读取。
- **芯片宽度安全确认**：已按 360px 逻辑画布核验更新后的最长 4 芯片组合（如日语 `ARRL DX` · `パイルアップ` · `上級` · `インド・東南アジア` 总宽约 192px，远小于可用行宽 317.34px），不会触发溢出隐藏。

---

## 3. 海报字体与排版像素级对齐方案

### 3.1 统一字符归属规则与修复 `SharePosterPainter`

沿用全 App（[app_theme.dart](../../lib/ui/theme/app_theme.dart#L155-L183)、[tool/build_fonts.py](../../tool/build_fonts.py#L236-L237)）的既有字体归属规则：

- **第一优先级：`Iosevka`** — 负责全部可打印 ASCII（`U+0020..U+007E`）与界面符号（`§ · × – — ’ … → ✕`）。
- **第二优先级：按语言拆分的 `Noto Sans SC 2.004` 子集** — 仅负责 CJK 汉字、日语假名及全角中文/日文标点。

**同步修复 App 端缺陷**：修改 [share_poster_painter.dart](../../lib/ui/share/share_poster_painter.dart#L642-L643) 的 `_painter()`，将：

- `fontFamily: family ?? (_needsCjk ? _cjkFamily : qsoFontFamily)`
- `fontFamilyFallback: _needsCjk ? const [qsoFontFamily] : null`

调整为：

- `fontFamily: family ?? qsoFontFamily`
- `fontFamilyFallback: _needsCjk ? [_cjkFamily] : null`

消除中文/日语海报中缺失于 Noto 子集的 ASCII（如 `3,4,6,7,M,Y,,`）回退到 Iosevka 而其余 ASCII 留在 Noto 导致的同一字符串字体跳变，同时也使网页侧 CJK 子集无需携带冗余 ASCII 字形。

### 3.2 两端补齐 `Iosevka-Bold`（700）

1. **提取 `Iosevka-Bold-sub.ttf`**：扩展 [tool/build_fonts.py](../../tool/build_fonts.py)，从同一锁定源 `Iosevka 34.9.1` TTC 中除提取 `Iosevka Regular (400)` 外，同步按名称与 `usWeightClass == 700` 提取 `Iosevka Bold (700)`，使用相同的 `iosevka_chars`（104 个字符）生成 `fonts/Iosevka-Bold-sub.ttf`。
2. **注册双字重**：在 [pubspec.yaml](../../pubspec.yaml#L214-L216) 的 `Iosevka` 字体家族下追加 `- asset: fonts/Iosevka-Bold-sub.ttf`（`weight: 700`）。
3. **覆盖率校验同步**：在 [test/ui/font_coverage_test.dart](../../test/ui/font_coverage_test.dart) 中校验 `Iosevka-Bold-sub.ttf` 与 `Iosevka-Regular-sub.ttf` 具备完全一致的 ASCII 与符号覆盖。

> 说明：检索 `SharePosterPainter` 全部文本绘制调用，仅使用 `FontWeight.w400`、`w600`、`w700`；在 CSS Fonts Level 4 与 Skia 中，当仅存在 400 与 700 时，`w600` 与 `w700` 均稳定匹配原生 `700 Bold`，**`Medium (500)` 在海报中从未用到**。

### 3.3 分享页同源 WOFF2 海报极小子集

所有海报字体均由锁定开源源（`Iosevka 34.9.1`、`Noto Sans SC 2.004`，均为 **SIL OFL 1.1**）生成并同源托管在 `deploy/cloudflare/share/public/fonts/` 下，**零外部 CDN 请求**。

#### 字符集范围与文件清单

| 文件路径 | 字重 | 字符集来源与数量 | 预估 WOFF2 体积 | 加载策略 |
| --- | --- | --- | --- | --- |
| `fonts/iosevka-regular-sub.v1.woff2` | `400` | 可打印 ASCII + 海报符号（104 字形） | ~18–22 KiB | 首屏 `<link rel="preload">` |
| `fonts/iosevka-bold-sub.v1.woff2` | `700` | 同上（104 字形） | ~18–22 KiB | 首屏 `<link rel="preload">` |
| `fonts/noto-zh-Hans-{regular,bold}.v1.woff2` | `400`, `700` | `app_zh_Hans.arb` 海报 35 个相关 Key 非 ASCII（实测 **95 字**）+ 标点 | ~25–35 KiB（两档合计） | 仅 `lang === 'zh-Hans'` 时按需加载 |
| `fonts/noto-zh-Hant-{regular,bold}.v1.woff2` | `400`, `700` | `app_zh_Hant.arb` 海报 35 个相关 Key 非 ASCII（实测 **96 字**）+ 标点 | ~25–35 KiB（两档合计） | 仅 `lang === 'zh-Hant'` 时按需加载 |
| `fonts/noto-ja-{regular,bold}.v1.woff2` | `400`, `700` | `app_ja.arb` 海报 35 个相关 Key 非 ASCII（实测 **92 字**）+ 标点 | ~25–35 KiB（两档合计） | 仅 `lang === 'ja'` 时按需加载 |

- **按语言传输预算**：英文海报仅加载 Iosevka（~40 KiB，CJK 下载为 **0 KiB**）；中文/日文海报仅加载 Iosevka + 当前单一语言 Noto 子集（合计约 **65–75 KiB**），且随版本号 `.v1.woff2` 强缓存。
- **构建入口**：扩展 [tool/build_fonts.py](../../tool/build_fonts.py) 或新增配套脚本读取海报 Key 列表生成上述 WOFF2 与一份机器可读清单（供测试校验）。

### 3.4 缓存头、预加载与异步 Canvas 重绘

1. **长期强缓存（[deploy/cloudflare/share/public/_headers](../../deploy/cloudflare/share/public/_headers)）**：
   - 新增 `/fonts/*` 规则：`Cache-Control: public, max-age=31536000, immutable`；
   - 保持 `/*` 为 `Cache-Control: public, max-age=0, must-revalidate`，并通过带版本的 `.v1.woff2` 文件名保证未来更新字体时无需等缓存过期即可在微信 WebView 生效。
2. **首屏预加载（[deploy/cloudflare/share/public/index.html](../../deploy/cloudflare/share/public/index.html)）**：
   - 对两个 Iosevka 文件添加 `<link rel="preload" as="font" type="font/woff2" href="/fonts/iosevka-regular-sub.v1.woff2" crossorigin>` 与 `iosevka-bold-sub.v1.woff2`（**必须带 `crossorigin` 属性**，遵循规范以避免字体被重复下载两次）。
   - 不预加载 CJK 字体，避免非当前语言浪费弱网带宽。
3. **`@font-face` 与 Canvas 字体栈（`styles.css` & `app.js`）**：
   - `styles.css` 按语言分别声明独立家族名：`'SSB Iosevka'`（400/700）、`'SSB Noto zh-Hans'`（400/700）、`'SSB Noto zh-Hant'`（400/700）、`'SSB Noto ja'`（400/700），统一设置 `font-display: swap`，保留系统栈作为兜底回退。
   - `app.js` 中按当前语言动态生成字体栈：
     - `mono`: `'"SSB Iosevka", ui-monospace, SFMono-Regular, Menlo, Consolas, monospace'`
     - `body`：`lang === 'en'` 时直接使用 `mono`（与 App 英文全图 Iosevka 一致）；CJK 语言使用 `'"SSB Iosevka", "SSB Noto ' + lang + '", -apple-system, BlinkMacSystemFont, "PingFang SC", "Microsoft YaHei", "Noto Sans CJK SC", sans-serif'`。
4. **异步等待与防竞态重绘流程**：

```mermaid
sequenceDiagram
    participant U as 用户打开/切换语言
    participant A as app.js (renderGeneration = ++gen)
    participant F as document.fonts.load()
    participant C as Canvas -> posterImg.src

    U->>A: mount() / 点击语言或主题切换
    A->>F: 触发加载 SSB Iosevka (400/700) + 当前语言 SSB Noto (400/700)
    alt 字体已在缓存或 2500ms 内就绪
        F-->>A: 字体就绪
        A->>C: 校验 gen === renderGeneration → 绘制海报并写入 data:image/png
    else 弱网超时 (> 2500ms) 或无 document.fonts API
        A->>C: 先用系统回退栈出图，避免白屏卡死
        F-->>A: 字体后台加载完成后触发静默重绘
        A->>C: 校验 gen === renderGeneration → 用真字体重新导出并替换 posterImg.src
    end
```

### 3.5 排版微调对齐

1. **字距跟踪（`drawTrackedText`）**：在 `app.js` 实现轻量的字符步进绘制函数，对齐 `SharePosterPainter` 中的 3 处显式 `letterSpacing`（`SSB RUNNER` `0.4`、`SCORE` `1.0`、`details` `0.47`），兼容不支持 `ctx.letterSpacing` 的旧版 iOS 微信 WKWebView。
2. **两行折行（`drawWrappedText`）**：为页脚 `scanBody` 实现支持 CJK 按字换行与英文按词换行的 `maxLines: 2` 自动折行（第 2 行溢出再补 `…`），对齐 [share_poster_painter.dart](../../lib/ui/share/share_poster_painter.dart#L564)。
3. **垂直基线重校**：切换为真 `Iosevka` + `Noto Sans SC` 后，按 `SharePosterPainter`（`height: 1.25`）逐区核对并微调 `app.js` 中 `textBaseline = 'top'` 的纵坐标偏移（顶栏、VS 条幅、场次芯片、主总分、2×2 指标卡、复盘明细与页脚），确保两张 1080×1440 PNG 像素级对齐。

---

## 4. 自动化校验与 CI 强拦截门禁

| 检查文件 | 校验内容 | 触发链路 |
| --- | --- | --- |
| [deploy/cloudflare/test/share-codec.test.ts](../../deploy/cloudflare/test/share-codec.test.ts) | 1. 读取 4 套 ARB 逐键断言 `I18N` 46 个共享字段 **100% 严格相等**；<br>2. 校验 `CONTEST_NAMES` 与 [contest_definition.dart](../../lib/contest_type/contest_definition.dart) 中 `ContestRegistry.all` 完全一致；<br>3. 扩展 [share_payload_vectors.json](../../test/fixtures/share_payload_vectors.json) 覆蓋 `JIDX-SSB` / `search-and-pounce` / `pileup` / `advanced` / `us` / `in`，与 Dart 侧比对 4 语言文字战报；<br>4. 将 `i18n_shared.generated.js` 纳入 `loadShareScripts()` 与 `innerHTML`/外部 CDN 静态扫描；<br>5. 校验 `deploy/cloudflare/share/public/fonts/*.v1.woff2` 存在、单文件与总体积不超预算、以及海报全部非 ASCII 字符 100% 在子集清单内 | `.github/workflows/ci.yml`（每个 PR）与 `.github/workflows/deploy-web.yml`（每次部署 `s.ssbrunner.com` 前） |
| `deploy/cloudflare/package.json` (`check:share-i18n`) | 校验 `i18n_shared.generated.js` 与当前 ARB / `contest_definition.dart` 一致，防止改了 ARB 忘记重新生成 | 本地 pre-push / CI |
| [test/ui/font_coverage_test.dart](../../test/ui/font_coverage_test.dart) | 扩展校验 `fonts/Iosevka-Bold-sub.ttf` 存在且与 Regular 同等覆盖全 ASCII 与界面符号 | `flutter test`（全平台 CI） |
| [test/share_ui_test.dart](../../test/share_ui_test.dart) | 验证 `SharePosterPainter` 在 `zh-Hans` / `zh-Hant` / `en` / `ja` 及修复字体顺序后的 PNG 导出与文字战报黄金比对 | `flutter test`（全平台 CI） |

---

## 5. 分阶段实施清单与验收标准

### Phase 1：文案单一事实来源与同步门禁

1. 新增 `deploy/cloudflare/scripts/sync-share-i18n.mjs`，生成 `deploy/cloudflare/share/public/i18n_shared.generated.js`；在 `deploy/cloudflare/package.json` 添加 `sync:share-i18n` 与 `check:share-i18n`。
2. 改造 `deploy/cloudflare/share/public/index.html` 与 `app.js`，使用 `SSBShareSharedI18n` + `formatTemplate()`，并一并修正第 1.1.E 节的 7 处分享页独有文案。
3. 扩展 `deploy/cloudflare/test/share-codec.test.ts` 与 `test/fixtures/share_payload_vectors.json` / `test/share_ui_test.dart` 完成双向文案契约测试。

### Phase 2：海报字体与排版像素级对齐

1. 更新 `tool/build_fonts.py` 提取 `Iosevka-Bold-sub.ttf`（700）及生成 `deploy/cloudflare/share/public/fonts/*.v1.woff2` 海报极小子集。
2. 更新 `pubspec.yaml` 注册 `Iosevka` 700 字重；修复 `lib/ui/share/share_poster_painter.dart`（L642–L643）字体回退顺序。
3. 更新 `deploy/cloudflare/share/public/_headers`、`index.html`、`styles.css` 与 `app.js`（`@font-face`、`ensurePosterFonts`、`drawTrackedText`、`drawWrappedText`、垂直基线重校）。
4. 扩展 `test/ui/font_coverage_test.dart` 与 `share-codec.test.ts` 的字体覆盖与体积门禁。

### Phase 3：本地验证与真机验收

- **本地命令验收**：
  - `cd deploy/cloudflare && npm run check:share-i18n && npm run lint && npm run typecheck && npm test && npm run dry-run:share`
  - `flutter test test/ui/font_coverage_test.dart test/share_payload_test.dart test/share_ui_test.dart`
- **真机视觉验收**：通过 `npm run preview:share -- --preview-alias copy-font-parity` 上传 Cloudflare Preview URL，在 **iOS 微信** 与 **Android 微信** 上使用同一组黄金测试向量生成 `zh-Hans` / `zh-Hant` / `en` / `ja` × 浅色/深色 × 含 PK/无 PK 的海报，与桌面端 `ShareSessionDialog` 导出的 PNG 并排对比：
  1. 44px 主总分、2×2 指标数字、中文/日文字符、英文全图字体轮廓与笔画粗细两端一致；
  2. 中文/日语混排中的数字与呼号不再出现同一字符串内字体跳变；
  3. `&m=save` 扫码首屏可稳定触发微信长按保存，且保存出的 PNG 为真实目标字体而非回退字体。
