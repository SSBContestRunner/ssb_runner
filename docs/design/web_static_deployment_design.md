# Web 静态部署技术方案：传输裁剪与首屏加载

> 状态：已实施，决策见 §10，实施记录见 §11（[#76](https://github.com/SSBContestRunner/ssb_runner/pull/76)、[#80](https://github.com/SSBContestRunner/ssb_runner/pull/80)）。
> 适用范围：Flutter Web 构建产物（`flutter build web`）的静态托管形态
> 关联文档：[启动性能优化设计方案](./startup_performance_design.md)、[首屏白屏技术方案](./first_frame_white_screen_design.md)、[Web 音频提示设计](./web_audio_alert_design.md)
> 不在范围：桌面端打包与签名；Web 作为正式发布形态的产品决策（见 [README](../../README.md#L34-L37)，当前 Web 脚手架不是发布目标）

---

## 1. 问题与背景

Web 产物已经可以纯静态托管：数据库、音频、偏好全部落在浏览器本地，无后端依赖（唯一外部依赖是崩溃上报的 `/api/crash`，纯静态下会 404，但不影响主流程）。

当前缺的只有两件事：

1. **下载量偏大**：部署 68 MB，首访需下载约 5.4 MB，其中一部分是运行时根本用不到的文件。
2. **首屏无反馈**：`index.html` 只有一个空 `body`，从 HTML 到首帧之间是纯白屏，且关键资源是串行下载。

本文给出这两个问题的技术方案，不改动业务逻辑。

## 2. 现状基线（实测）

数据取自本仓库 `build/web` 的当前产物（2026-11-26，Flutter 3.50.1，renderer = canvaskit）。

### 2.1 部署体积

| 项 | 原始 | gzip | 说明 |
| --- | --- | --- | --- |
| 总计 | 68 MB | 29 MB | 上传到静态托管的数据量 |
| `canvaskit/` | 36 MB | — | 含 symbols、skwasm、wimp、webparagraph 等变体 |
| `assets/assets/` | 18 MB | — | 其中语音 18 MB / 559 个文件 |
| `assets/packages/flutter_soloud/` | 4.7 MB | — | 同时含 mt 与 st 两套 wasm |
| `main.dart.js` | 4.6 MB | 1.3 MB | 单包，无分包 |
| `assets/NOTICES` | 1.5 MB | — | 许可证页专用 |
| `sqlite3.wasm` | 744 KB | 0.35 MB | 与 `drift_worker.js` 配对 |
| `drift_worker.js` | 356 KB | 0.10 MB | |

### 2.2 首访下载构成

| 资源 | 当前传输 | 来源 |
| --- | --- | --- |
| `main.dart.js` | 1.29 MB (gz) | 本站 |
| `assets/packages/flutter_soloud/web/libflutter_soloud_plugin_mt.wasm` | 0.90 MB (gz) | 本站 |
| 字体（Iosevka + Noto Sans SC ×3） | 0.59 MB | 本站 |
| `sqlite3.wasm` | 0.35 MB (gz) | 本站 |
| `drift_worker.js` | 0.10 MB (gz) | 本站 |
| 其余（bootstrap、manifest、SoLoud JS） | ≈ 0.09 MB | 本站 |
| **本站合计** | **≈ 3.3 MB (gz)** | |
| CanvasKit（chromium 变体 wasm + js） | ≈ 2.1 MB (gz) | gstatic CDN |
| **首访合计** | **≈ 5.4 MB** | |

### 2.3 关键路径时序

```text
index.html（空白）
  → flutter_bootstrap.js
  → main.dart.js 下载并执行（1.29 MB gz）
  → initializeEngine 才发起 CanvasKit 下载（串行，1.48 MB br）
  → 首帧
  → post-frame 才打开数据库（sqlite3.wasm + drift_worker.js）
```

三个浪费点：

- CanvasKit 与 `main.dart.js` 串行，不能并行；
- 全程无可见反馈，弱网下是长时间白屏，失败也只是白屏；
- `flutter_service_worker.js` 注册后立即注销自己（见产物内 `self.registration.unregister()`），重复访问等于冷访。

### 2.4 语音素材

`assets/voice/**` 共 559 个文件，18 MB，格式为 `pcm_s16le / 24000 Hz / 单声道 WAV`。运行期按需逐条 `fetch`（[payload_to_audio.dart](../../lib/audio/payload_to_audio.dart)），并做了内存缓存。

按口音分布：Global 2.1 MB、US 2.6 MB、IN 2.9 MB、JP 2.9 MB、RU 3.2 MB、UK 4.3 MB。首访不需要全量，但**单局开始有声的时间**受当前口音包体积影响。

## 3. 目标与验收标准

| 指标 | 基线 | 目标 |
| --- | --- | --- |
| 部署上传（原始） | 68 MB | ≤ 40 MB（只保留 Chromium 变体，见 §10-1） |
| 首访 4G 冷缓存传输 | ≈ 5.4 MB | ≤ 4.2 MB（平台 br）；P1 完成后 ≤ 3.9 MB |
| 重复访问传输 | 无缓存收益 | ≤ 0.3 MB |
| FCP（loader 可见） | 无 loader | ≤ 1.0 s |
| 首帧 | 未测 | ≤ 2.5 s（4G） |
| 可交互 | 未测 | ≤ 4 s（4G） |
| 弱网（Fast 3G） | 白屏 | 任意时刻有可见反馈，失败可重试 |
| 单局开始有声 | 未测 | 首句前最多下载 Global + 当前口音（≤ 3 MB） |

指标口径：4G 指 Chrome DevTools「Fast 4G」；FCP/首帧用 `PerformanceObserver` 与 `flutter-first-frame` 事件采集；数据通过已有 `boot_trace` / `app_logger` 记录 boot 时间线，并借现有 web 崩溃代理上报做 RUM。

## 4. 方案一：下载量裁剪

### 4.1 传输压缩（依赖平台自动 brotli）

决策：**不在构建期生成 `.br` 副本**，改由托管平台（Cloudflare Pages）按 `Accept-Encoding` 自动 brotli，gzip 作为兜底。

原因：Pages 的 `_headers` 只能改写响应头，无法把 `/main.js` 映射到 `/main.js.br`，自建 `.br` 文件不会被自动选中；预压缩方案只在自建 nginx（`brotli_static on`）时才成立。

| 文件 | gzip | brotli |
| --- | --- | --- |
| `main.dart.js` | 1.29 MB | 0.96 MB |
| `canvaskit/chromium/canvaskit.wasm` | 2.00 MB | 1.48 MB |
| `libflutter_soloud_plugin_mt.wasm` | 0.90 MB | 0.66 MB |
| `sqlite3.wasm` | 0.35 MB | 0.30 MB |

平台压缩后的预期：首访本站 3.3 → **约 2.6–2.7 MB**；叠加本地 CanvasKit 后首访约 4.1–4.2 MB。

注意事项与验收：

- 上线后逐项确认 `content-encoding: br`：`main.dart.js`、`sqlite3.wasm`、`canvaskit/chromium/canvaskit.wasm`、`libflutter_soloud_plugin_mt.wasm`。平台对 `application/wasm` 是否压缩需实测，未压缩时改用 Pages Function 或迁至 nginx（`brotli_static`）。
- 字体（otf/ttf）本身已压缩，brotli 收益接近 0，不必处理。
- 若启用 COEP `require-corp`，同源压缩响应无需额外 `Cross-Origin-Resource-Policy`；跨域资源需确认 `Access-Control-Allow-Origin`，CanvasKit 本地化后此项自然消失。

### 4.2 构建产物裁剪

在构建后增加一步 prune（CI 内执行，不改源码），删除运行时不可达文件：

| 删除项 | 体积 | 依据 |
| --- | --- | --- |
| `canvaskit/*.symbols` | 6.1 MB | 仅调试符号 |
| `canvaskit/skwasm*.{js,wasm}`、`wimp*.{js,wasm}` | 12.2 MB | 当前构建 renderer 固定为 canvaskit |
| `canvaskit/webparagraph/` | 4.6 MB | 未启用 `preferWebParagraph` |
| `canvaskit/canvaskit.wasm`（全量变体） | 7.0 MB | 只承诺 Chromium，见 §10-1 |
| `libflutter_soloud_plugin.{js,wasm}`（单线程） | 2.0 MB | 托管平台保证 COOP/COEP，见 §4.7 |
| `flutter.js.map` | 60 KB | 调试映射 |
| `assets/AssetManifest.bin.json` | 56 KB | 运行期只用 `.bin` |

预期部署体积 68 → **约 36 MB**（原始），平台压缩后约 15 MB。

保留项与取舍：

- CanvasKit 只保留 `canvaskit.js` + `chromium/`（Chrome/Edge 使用）；全量 `canvaskit.wasm` 删除，Safari/Firefox 直接不支持（§10-1），入口需做 UA 判断并给出明确提示。手机端另由 `<head>` 同步门禁直接拦截，详见 [Web Target 手机端不支持方案](./web_phone_unsupported_design.md)。
- `assets/NOTICES`（1.5 MB）不能删：许可证页会读取。确认它只在打开许可页时请求即可，属于懒加载资源。
- `favicon.png`、`icons/`、`manifest.json` 保留。

### 4.3 引擎资源本地化

现状 CanvasKit 从 `www.gstatic.com/flutter-canvaskit` 拉取，与 COEP 组合较脆弱（跨源资源需满足 CORP/CORS），内网/离线不可用。

决策：启用本地化（P0）。构建时关闭资源 CDN，改用同源 `canvaskit/`，随本站资源一起长缓存。

前提与代价：托管固定 Cloudflare Pages（有边缘节点，见 §10-2），因此不会额外引入弱网风险，同时消除 gstatic 的 CORP/CORS 依赖。若将来迁到无 CDN 的单一源站，需重新评估，可保留 gstatic 兜底。

### 4.4 代码分包

`main.dart.js` 单包 4.6 MB 原始，包含设置、帮助、诊断、复盘、成绩等非首屏页面。

方案：对非首屏页面使用 `deferred as` 延迟导入，dart2js 自动把对应代码拆成独立 part 文件，首包预计由 0.96 MB br 降至 **0.75–0.85 MB**。

约束与代价：

- Flutter 的 deferred loading 没有可监听的进度回调，首次进入这些页面会有一次额外下载，需要页内 loading 兜底（复用第 5 节的三段式反馈）；
- 可在首帧后 idle 阶段预取 part 文件，降低用户可感知延迟；
- 拆包会改变代码组织与测试面，需要回归各页面的首次进入路径。

### 4.5 字体

Noto Sans SC 三个字重共 0.57 MB（otf 已压缩，br 几乎不再减小），Iosevka 52 KB。

可选优化（优先级低于语音）：

- 只保留 Regular + Bold，去掉 Medium；
- 按语言拆字体子集：非中日韩界面不下载 CJK 字体；
- woff2 需要确认引擎解析支持，风险较高，不作为首选。

### 4.6 语音包

总量最大，且直接决定「单局开始有声」的时间。

决策：**转 MP3（单声道，24 kHz 源，32–40 kbps 恒定码率），不用 Opus。**

依据：

- 产物里的 SoLoud wasm 已编入 `dr_mp3`（`dr_wav` / `dr_flac` 同样在列），web 与桌面都能解；Opus 需要额外 libopus，且 wasm 内存在 "Xiph libraries (Ogg/Vorbis/Opus) not found" 分支，接入风险高。
- 体积与 Opus 同级：约 4–5 KB/s，18 MB → **1.5–2 MB**。
- Web 侧可用 `OfflineAudioContext`（24 kHz）零依赖解成 PCM，正好接上现有「逐字符 PCM 拼接」管线。

| 方案 | 体积 | 改动面 | 结论 |
| --- | --- | --- | --- |
| A. MP3（单声道 24 kHz，32–40 kbps） | 1.5–2 MB（≈10×） | 解码从「只解析 WAV 头」变成完整解码，需改音频加载路径 | **采纳，P2** |
| B. WAV 转 IMA ADPCM（4:1） | 约 4.5 MB | 需扩展 WAV 解码器 | 备选 |
| C. WAV 按口音打包成单卷 + 前端解压（`archive` 已在依赖） | 体积不变 18 MB | 小 | 不做（只减 RTT） |

关键约束：现有管线是「逐字符解码成 PCM 后拼接」（[audio_loader.dart](../../lib/audio/audio_loader.dart#L128-L171)），转码后每个片段多一次解码（1–3 ms 量级，且有 256 条 PCM 缓存兜底），需回归起播延迟、并发播放与重放一致性。语音资产三端共用，转码同时把桌面安装包减小约 15 MB，因此该立项不应只按 Web 优化评估。

共同策略：

- 按口音目录做内容哈希，长期缓存（`immutable`）；
- 只预取「Global + 当前口音」；其余在 idle 或首次使用时加载；
- 保留现有的内存缓存（`payload_to_audio.dart` 已实现），避免重放重复下载；
- 语音加载需要可见反馈：首次进入训练时显示「正在加载语音包」，而不是静默等待。

### 4.7 SoLoud 变体

产物同时包含多线程（2.6 MB）与单线程（1.9 MB）两套 wasm，运行期按 `crossOriginIsolated` 二选一。

决策：**只保留多线程（mt）一套**，删除 st 产物（约 2 MB）。托管固定 Cloudflare Pages，COOP/COEP 由 [web/_headers](../../web/_headers) 保证；入口在 `crossOriginIsolated === false` 时提示「音频性能受限」，不静默降级。

回退条件：若托管更换为不支持自定义响应头的平台（如 GitHub Pages），必须改留 st，并同步修改 prune 清单与本节结论。

## 5. 方案二：首屏 loading

目标是把「白屏 → 突然出现界面」改成「立即出现品牌化加载界面 → 分阶段进度 → 首帧交接」。

### 5.1 阶段划分

| 阶段 | 载体 | 展示内容 | 结束条件 |
| --- | --- | --- | --- |
| 1. HTML 加载层 | `index.html` 内联 DOM/CSS | 品牌底色（`#0B2A4A`）、logo（来自 `assets/logo/logo.png` 的内嵌缩略图）、进度条、阶段文案 | `main.dart.js` 开始执行 |
| 2. 引擎加载层 | `flutter_bootstrap.js` 的阶段回调 | 「下载引擎资源 / 初始化渲染器 / 启动应用」+ 百分比 | `flutter-first-frame` |
| 3. Flutter 启动层 | 现有 splash（`CircularProgressIndicator`） | 「打开本地数据 / 加载呼号表 / 载入规则」 | `application ready` |

交接规则：首帧事件触发 HTML loader 淡出并移除，避免与 Flutter splash 同时出现；重复访问首帧很快时，loader 需有最短展示时长或直接跳过，防止闪烁。HTML 加载层的 Logo 通过 `(cd tool/web/builder && dart run bin/loader_logo.dart --write)` 从 `assets/logo/logo.png` 同步为内嵌缩略图，构建与开发启动前会校验。

### 5.2 资源并行与进度量化

现状串行是最大时序浪费。方案：

- 在 `index.html` 用 `preload` / `preconnect` 同时发起 `main.dart.js`、CanvasKit（js + wasm）、`sqlite3.wasm`、SoLoud wasm 的请求；
- 对关键大文件用 `fetch` + `ReadableStream` 统计已下载字节，得到真实百分比；随后 `<script>` 标签与引擎 fetch 复用同一浏览器 HTTP 缓存（同源、同 `Vary`/`Content-Encoding`）；
- CanvasKit 无法直接观测时，退化为「阶段文案 + 不确定进度条」，仍然消除白屏；
- 记录各阶段耗时到 `boot_trace`，作为后续优化的度量基线。

### 5.3 失败与降级

- 单文件下载超时：提示「网络较慢，仍在加载」并继续等待；
- 任一关键资源失败：显示错误码 + 重试按钮，重试只重载 loader，不要求用户刷新整页；
- 浏览器不支持 WebAssembly / CanvasKit 初始化失败：给出明确的不支持提示，而不是白屏；
- 崩溃上报代理未配置（静态部署的默认情况）：不弹错误，仅在日志记录一次，见 [crash_reporter_web.dart](../../lib/platform/crash/crash_reporter_web.dart)。

### 5.4 与现有启动路径的衔接

现有 [_BootGate](../../lib/ui/main_app/main_app.dart#L293-L340) 已经保证「首帧只画 splash，IO 全部后置」，与本文方案兼容，不需要改动：

- 首帧前：HTML loader + 引擎阶段回调；
- 首帧后：Flutter splash 承接，`_BootGate` 启动日志、数据库、设置、呼号表加载；
- 数据库（`sqlite3.wasm` + `drift_worker.js`）仍是首帧后串行打开，需在 splash 上给出「正在打开本地数据库」文案，避免看起来卡住；
- 数据库不可用（隐私模式、配额为 0）时已有只读/内存降级路径（`web_database_state`），loader 文案需与之对应。

## 6. 缓存与版本一致性

### 6.1 文件名内容哈希

- `main.dart.js` → `main.<hash>.js`，同步修改 `flutter_bootstrap.js` 的入口路径；
- `sqlite3.wasm`、`drift_worker.js`、Canvaskit 文件同样加哈希；
- `/assets/*` 已按构建版本组织，可直接 `immutable`。

配合 `Cache-Control: public, max-age=31536000, immutable`，未变更文件重复访问零下载。

### 6.2 Service Worker

现状产物中的 `flutter_service_worker.js` 是「安装后立即 unregister 并强制刷新」的桩，等于放弃离线与重复访问缓存。

决策：范围限定为「壳资源预缓存 + 运行时缓存」，**不承诺全量离线**（§10-3）；全量离线需先完成语音转码（§4.6），届时再单独评估。

方案（P1）：替换为自建轻量 SW：

- 预缓存壳资源：`index.html`、`flutter_bootstrap.js`、`main.<hash>.js`、CanvasKit（chromium 变体）、`sqlite3.wasm`、`drift_worker.js`、字体；
- 缓存名带构建版本，`activate` 时清理旧版本；
- 文档导航与稳定文件名的壳资产走 network-first（打开即是最新部署），只有内容哈希不可变的资源走 cache-first；无内容哈希的壳资产一律 network-first，避免旧壳缓存与新入口混用；
- 更新提示以 `build_id` 为准，而不是「存在 waiting worker」：页面与 waiting worker 版本相同时静默接管、不弹窗；仅当页面确实落后于新部署时才提示刷新（详见 §6.3 与 [web_callsign_uppercase_and_update_banner_design.md](./web_callsign_uppercase_and_update_banner_design.md) §2）；
- 语音「用过即缓存」，cache-first，超出配额按 LRU 淘汰；
- 约束：SW 必须在它返回的 document 响应上保留 COOP/COEP 头，否则跨源隔离丢失；由于已删除单线程 SoLoud 产物（§4.7），隔离丢失将直接导致音频初始化失败，而不是降级（现有 [web/_headers](../../web/_headers) 已注明这一点）。

### 6.3 更新原子性

壳（`index.html` + `bootstrap`）与 `main.<hash>.js` 必须同版本切换，否则会出现「新壳 + 旧资源」错配。落地方式：

- 构建产物整体发布，`version.json` 作为唯一版本标识；
- SW 的预缓存清单与 `version.json` 同源生成；
- 构建期把同一份 `build_id` 同时写入 `index.html`（`window.__ssbBuildId`）、`version.json`（`build_id`）与 `sw.js`（`const VERSION`），并由 `_validate` 断言三者一致；
- 不使用 `must-revalidate` 的裸文件名（现状 `main.dart.js` 就是这种，需要改）。

更新流程采用 **Network-First + `build_id` 比对 + 同版本静默接管**：

1. 页面加载时，受旧 SW 控制的导航与 `flutter_bootstrap.js` 已经走 network-first，因此首帧就是新部署；
2. 首帧后注册 SW，新 worker 因旧 worker 仍 active 而停在 waiting；
3. `flutter_bootstrap.js` 通过 `MessageChannel` 向 waiting worker 发送 `GET_VERSION`，取得其 `VERSION` 并与 `window.__ssbBuildId` 比对：
   - 相同：发送 `SKIP_WAITING_IF_SAFE`，单标签页场景下静默接管，不弹横幅；
   - 不同：弹出「新版本已就绪。刷新」，用户确认后才 `SKIP_WAITING` 并重载（`controllerchange` 只响应用户请求的重载）；
   - 无法取得（旧版本 SW 尚无协议 / 无构建号的 `flutter run`）：保守提示一次，升级后进入版本核对轨道；
4. 长期打开的标签页在 `visibilitychange` 时按 10 分钟节流调用 `registration.update()`，后台部署后才能及时提示；
5. 不属于当前 SHELL 的带哈希根资产（`main.*.js`、`sqlite3.*.wasm`、`drift_worker.*.js`、`noise_bed_worker.*.js`）不再写入 `ssb-runtime`：它们由 `immutable` 的浏览器 HTTP 缓存负责，`activate` 同时清理旧版本遗留的同类条目，`ssb-runtime` 只保留语音与语音包。

不采用「纯 Cache-First App Shell」：deferred 分包 `main.dart.js_N.part.js` 因 Flutter 3.50 `--web-content-hash` 限制不带哈希且禁止进 `SHELL`，旧壳期间按需加载会拉到错配分包；同时 Nightly 每次打开都要多点一次「刷新」，与「打开即最新」的部署目标冲突。

## 7. 构建与部署流水线变更

建议在现有构建流程后追加固定步骤（顺序固定，便于审计）：

1. `flutter build web --release --no-web-resources-cdn`（Chromium-only；`--base-href` 按部署路径）；
2. prune 非必需产物（§4.2 清单，含全量 CanvasKit 与单线程 SoLoud）；
3. 生成内容哈希文件名并改写 bootstrap 入口；
4. 生成 SW 预缓存清单与 `version.json`；
5. 校验：文件完整、哈希一致、平台压缩响应头、`_headers` 覆盖新增路径、首屏资源清单；
6. 人工触发发布（不进入桌面端发布流水线）。

`_headers` 需要补充的规则：

- 新增哈希文件走 `immutable`；
- `.wasm` 声明 `Content-Type: application/wasm`；压缩交由平台，不自建 `.br`；
- SW 文件 `no-cache`；
- `index.html`、`version.json` 保持 `must-revalidate`。

## 8. 实施阶段

### P0 —— 低风险、立即可做

1. 平台自动 brotli 的生效性验证 + `_headers` 增补；
2. 构建后 prune（symbols / skwasm / wimp / webparagraph / map / 全量 CanvasKit / 单线程 SoLoud）；
3. `index.html` 内联 loader；
4. preload/preconnect 并行化关键资源；
5. 引擎阶段回调驱动文案与进度、失败重试；
6. CanvasKit 与 SoLoud 本地化（同源，关闭资源 CDN）；
7. 崩溃代理默认置空，避免静态站点 404 噪声；
8. 入口 UA 判断：非 Chromium 直接给出不支持提示；
9. CI 增加 web 构建与产物校验（不进入发布流水线，见 §10-5）。

预期：部署 ≈ 36 MB（压缩后约 15 MB）；首访 ≈ 4.1 MB（平台 br）；白屏消除。

### P1 —— 中等改动

1. 非首屏页面 `deferred as` 拆包 + idle 预取；
2. 自建 SW：壳缓存 + 版本更新 + 语音运行时缓存（不做全量离线）；
3. 首帧后任务分级与超时降级（数据库不可用 → 只读/内存模式提示）。

预期：部署不变；首访 ≈ 3.9 MB；重复访问 ≤ 0.3 MB。

### P2 —— 改动较大，需专项回归，按独立性能立项推进

1. 语音转 MP3，改造音频加载与播放路径（先做一个口音的试点）；
2. 按口音分包 + 预取策略；
3. 字体按语言拆子集（可选）。

预期：全量语音 18 → 1.5–2 MB（桌面安装包同步减约 15 MB）；单局语音下载 ≤ 1 MB。

## 9. 风险与权衡

| 风险 | 影响 | 缓解 |
| --- | --- | --- |
| 语音转码改动播放路径 | 音质、起播延迟、并发播放、现有音频测试 | 先做一个口音试点；MP3 解码结果进现有 PCM 缓存；保留 WAV 回退开关 |
| deferred 拆包 | 首次进入页面有额外等待、测试面扩大 | 页内 loading + idle 预取 + 页面级回归 |
| SW 版本错配 | 新壳配旧资源导致白屏/异常 | 原子发布、版本号统一、禁止 `must-revalidate` 裸文件名 |
| 只支持 Chromium | Safari / Firefox 用户无法使用 | 入口 UA 判断 + 明确提示；这些用户走桌面端 |
| COOP/COEP 不可用 | 多线程音频失效（st 产物已删除） | 托管固定 Cloudflare Pages 并纳入发布校验；非隔离环境提示；迁平台时回退 §4.7 |
| 本地化后失去 gstatic 边缘 | 弱网首访变慢 | 托管固定有边缘节点的 Cloudflare Pages；自建源站时保留 gstatic 兜底 |
| 平台未压缩 wasm | 首访多约 6 MB（sqlite3 + SoLoud + CanvasKit 均回落到原始体积） | 上线实测 `content-encoding`；必要时 Pages Function 或改 nginx `brotli_static` |
| 删除 skwasm/wimp | 未来切换 renderer 需改流水线 | prune 清单集中在构建脚本中，按构建参数开关 |
| 平台范围 | Web 非发布目标（README 声明） | 本方案不改变发布形态，仅提供静态托管的可行性 |

## 10. 决策记录

§3～§8 的结论以本节为准。五项原待决问题均已定案：

| # | 问题 | 决策 | 依据 | 对方案的影响 |
| --- | --- | --- | --- | --- |
| 1 | 目标浏览器范围 | 只承诺 Chromium（Chrome / Edge 100+），Safari / Firefox 不支持 | 桌面包已覆盖这些用户；省 7 MB 与一套回归面 | §4.2 删除全量 CanvasKit；入口做 UA 提示 |
| 2 | 托管平台 | 固定 Cloudflare Pages | [web/_headers](../../web/_headers) 已就绪；原生支持 COOP/COEP；有边缘节点 | §4.1 依赖平台自动 brotli，不自建 `.br`；§4.3 本地化；§4.7 只留 mt |
| 3 | 离线能力 | 不承诺离线，只做壳缓存 + 运行时缓存 | 数据已在本地，离线价值受语音体积限制；全量预缓存与首访目标冲突 | §6.2 SW 范围缩小；语音转码后再评估全量离线 |
| 4 | 语音格式 | MP3（单声道 24 kHz，32–40 kbps） | SoLoud 产物已含 `dr_mp3`；Opus 需额外解码器 | §4.6、§8-P2；同时利好桌面安装包 |
| 5 | 发布形态 | 不纳入发布矩阵，作为可部署的试用形态维护 | README 现状；避免跨浏览器回归与支持成本 | CI 只做构建 + 产物校验，不进入发布流水线 |

### 10.1 复议条件

- **Web 转为正式发布形态**：重新评估 #1/#2/#3，补齐多浏览器回归、崩溃上报代理、版本策略与支持流程。
- **托管更换为不支持自定义响应头的平台**：回退 §4.7（恢复 st 产物），并确认 §4.3 是否仍本地化、§4.1 的压缩是否仍生效。
- **MP3 试点显示起播延迟或听感不可接受**：回退 WAV，改用 §4.6 方案 B（IMA ADPCM）或方案 C（按口音打包）。
- **后续要求离线训练**：必须先完成语音转码，再评估全量预缓存的体积与配额占用。

## 11. 实施记录（2026-11-26）

本轮已落地 P0 与 P1 的第 1、2 项；两处与原文的偏差均由实测约束决定。

| 项 | 状态 | 落地位置 |
| --- | --- | --- |
| 构建裁剪、CanvasKit/SoLoud 本地化、单线程 SoLoud 删除 | 完成 | [tool/web/builder/bin/build_web.dart](../../tool/web/builder/bin/build_web.dart) |
| 内联 loader、preload、阶段文案、失败重试 | 完成 | [web/index.html](../../web/index.html)、[web/flutter_bootstrap.js](../../web/flutter_bootstrap.js) |
| `_headers`、哈希缓存、SW 壳缓存 + 语音运行时缓存 | 完成 | [web/_headers](../../web/_headers)、[web/sw.js](../../web/sw.js) |
| 启动阶段文案 | 完成 | [lib/logging/boot_trace.dart](../../lib/logging/boot_trace.dart)、[lib/ui/main_app/main_app.dart](../../lib/ui/main_app/main_app.dart) |
| 崩溃代理默认关闭 | 完成 | [lib/platform/crash/crash_reporter_web.dart](../../lib/platform/crash/crash_reporter_web.dart) |
| 非首屏页面 deferred 拆包 + 首帧后 idle 预取 | 完成（设置抽屉、键盘参考） | [settings_sheet_launcher.dart](../../lib/ui/main_page/settings_sheet_launcher.dart)、[key_reference_launcher.dart](../../lib/ui/main_page/key_reference_launcher.dart) 及对应 `_web` 实现 |
| P2 语音转 MP3、按口音分包与预取、加载反馈 | 完成 | [transcode_voice.py](https://github.com/SSBContestRunner/ssb_runner_assets/blob/main/tool/voice/transcode_voice.py)（资源仓库根目录）、`assets/voice/`（submodule，已合并至资源仓库 main）、[mp3_to_pcm.dart](../../lib/audio/mp3_to_pcm.dart) |
| P2 按语言拆字体子集、按需加载 | 完成 | [tool/build_fonts.py](../../tool/build_fonts.py)、[app_fonts.dart](../../lib/ui/theme/app_fonts.dart)、`fonts/noto/` |
| CI Web 构建与产物校验 | 完成 | [.github/workflows/ci.yml](../../.github/workflows/ci.yml) |

### 11.1 偏差一：`--web-content-hash` 与 deferred 互斥

Flutter 3.50 的 `--web-content-hash` 会直接拒绝 deferred imports（deferred part 文件名不带哈希，可能与新入口混用）。因此构建不使用该参数，改为：

- 入口 `main.dart.js` 重命名为 `main.<hash>.js`，并改写 `flutter_bootstrap.js` 的 `mainJsPath`；
- `sqlite3.wasm`、`drift_worker.js` 继续按内容哈希重命名，并经 `--dart-define` 注入；
- deferred part 保持 `main.dart.js_N.part.js`，由 `_headers` 的 `must-revalidate` 与 SW 的 network-first 保证版本一致；
- 资源文件保留稳定文件名，`/assets/*` 走 revalidate（语音目录一天缓存），配合 SW 的按构建版本壳缓存，不再声明 `immutable`。

这样 P1 的拆包与首屏收益得以保留；代价是静态资源不能享受一年的 immutable 缓存，重复访问由 Service Worker 兜底。

### 11.2 偏差二：保留 `AssetManifest.bin.json`

实测 release 产物仍会请求 `/assets/AssetManifest.bin.json`（删除后出现 404），因此不执行 §4.2 的删除项。该文件约 57 KB，随 SW 壳缓存一起预缓存。

### 11.3 验收结果

- `dart run tool/web/builder/bin/build_web.dart` 通过产物校验，部署体积 **68 MB → 19.04 MB**（P2 前为 33.62 MB）。
- `flutter analyze --fatal-infos` 无问题；`flutter test` **537 项全部通过**。
- headless Chrome + COOP/COEP 静态服务：品牌 loader 正常显示并交接到 Flutter splash；设置抽屉可打开；`main.dart.js_1.part.js` 与 `main.dart.js_2.part.js` 均返回 200。
- 中文 locale 下启动会请求 `fonts/noto/NotoSansSC-zhHans-*` 三个字重并正常渲染；英文 locale 不请求任何 CJK 字体。
- 首访 br11 估算（含首帧后 idle 预取的 part 文件）：en ≈ 3.95 MB、zhHans ≈ 4.21 MB、ja ≈ 4.26 MB；语音在开局时按需加载，不进入首访。
- 浏览器内 Dart 解码探针：`OfflineAudioContext` 解出的 `CQ.mp3` 为 29,109 帧 / 24 kHz / 单声道，与 WAV 源一致。
- P1-3 保留现有策略：数据库超时/不可持久化时显示可重试的存储失败页，而不是静默切到内存库（内存库会在刷新后丢失历史；见 `database_health_web.dart` 的注释）。

### 11.4 P2：语音 MP3 与按语言字体子集

**语音**

- 559 条 WAV（16.76 MiB PCM）转为 32 kHz 单声道 CBR 40 kbps MP3，共 **1.74 MiB**。音频资产位于 `assets` 子模块的 `voice/`，已合并至资源仓库 `main`（含 CN，共 658 个 MP3）。转码工具位于资源仓库 `tool/voice/transcode_voice.py`，新增或替换素材时从资源仓库根目录运行（[transcode_voice.py](https://github.com/SSBContestRunner/ssb_runner_assets/blob/main/tool/voice/transcode_voice.py)，`--remove-wav` 仅在 MP3 校验通过后删除源 WAV）。
- 采用 32 kHz 而不是 24 kHz：纯 Dart 解码器（`glint_audio_pure`）只支持 MPEG-1 Layer III（32/44.1/48 kHz），24 kHz MPEG-2 会解错；桌面端解码后再线性重采样回 24 kHz，Web 端用 `OfflineAudioContext(…, 24000)` 解码时直接重采样。
- 加载管线保持「逐字符 PCM 拼接」不变；`AudioLoader.warmUp` 预取 Global + 当前口音，`VoiceWarmUpChip` 在首次下载/解码时给出可见反馈。
- Web 缓存：`/assets/assets/voice/*` 一天缓存，Service Worker 运行时 LRU 缓存；不进入壳预缓存。

**字体**

- 每语言一个 Noto 子集：ja 390 KB、zhHans 328 KB、zhHant 402 KB（三个字重合计），英文不加载 CJK。字体作为普通资源放在 `fonts/noto/`，通过 `FontLoader` 在首帧前按 locale 加载；语言切换时加载新子集并重建。
- 三个子集使用不同 family（`Noto Sans SC` / `Noto Sans TC` / `Noto Sans JP`），主题 fallback 依次列出，避免运行时切换语言时同 family 同字重互相覆盖。
- `fonts/noto/` 不进 Service Worker 壳缓存，保证英文首访不下载任何 CJK 字体。

**取舍**

- 32 kHz MP3 比 24 kHz 约大 10%，但换来了原生/Web 统一的纯 Dart 落地方案；体积仍满足 P2 的 1.5–2 MB 目标。
- 部署包同时包含三种语言的字体（约 1.1 MB），比原 union 字体多约 0.45 MB；用户首访只下载当前语言的子集，因此首访流量仍下降。

### 11.5 更新提示与 `build_id` 对齐（2026-12-13）

原始 §6.2 的「新版本就绪后提示刷新」在 Network-First 下会产生误报：旧 SW 仍控制页面时，导航与 `flutter_bootstrap.js` 已直接取到新部署，页面显示的是新版本，但只要新 worker 停在 waiting 就弹「新版本已就绪。刷新」。

本轮的落地点：

| 项 | 状态 | 落地位置 |
| --- | --- | --- |
| 构建期注入 `window.__ssbBuildId`，并断言与 `version.json`、`sw.js` 一致 | 完成 | [tool/web/builder/bin/build_web.dart](../../tool/web/builder/bin/build_web.dart) |
| `GET_VERSION` / `SKIP_WAITING_IF_SAFE` 协议、无哈希壳资产统一 network-first、`ssb-runtime` 只保留语音 | 完成 | [web/sw.js](../../web/sw.js) |
| 页面与 waiting worker 的版本比对、静默接管、用户重载门控、长开页节流检查 | 完成 | [web/flutter_bootstrap.js](../../web/flutter_bootstrap.js) |

随之调整的语义：

- `ssb-runtime` 不再接收带哈希的根资产；浏览器 HTTP 缓存在 `immutable` 下已经是更合适的层级，`activate` 会清理旧 worker 遗留的同类条目；
- `assets/AssetManifest*`、`assets/FontManifest*`、`shaders/`、`fonts/`、`logo/`、`callsign/`、`cupertino_icons/`、`material_ui/`、`icons/`、`favicon.png` 改为 network-first：旧壳不再用旧 Manifest/着色器支撑新入口，离线仍由 `SHELL_CACHE` 兜底。

静默接管的窗口判定（实测修正）：

- `skipWaitingIfSafe()` 必须使用 `includeUncontrolled: true` 统计同一 scope 下的窗口。waiting worker 自身没有受控客户端，`includeUncontrolled: false` 会在整个浏览器生命周期内返回空列表，导致仍有旧版标签页时被强制接管；Chrome 实测（两个标签页都受旧 SW 控制时）可稳定复现。
- 因此静默接管只在「同一 scope 仅一个窗口」时执行；存在第二个标签页时新 worker 保持 waiting，旧页照常提示刷新，二者都不被强制重载。
