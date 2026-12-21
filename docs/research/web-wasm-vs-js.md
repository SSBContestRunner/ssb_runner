# SSB Runner Web 主程序选型调研：JavaScript 与 WebAssembly

2026-12-21 · 基于 [`8cb9832`](https://github.com/SSBContestRunner/ssb_runner/commit/8cb98325bc4f3061f18c770525912090b22712dd) · Flutter 3.50.3 / Dart 3.14.3

## 1. 建议

**Stable 继续使用 JavaScript（JS）和 CanvasKit。建议先在 Nightly 试验 Wasm 优先、JS 回退的双构建，保留现有浏览器支持范围。** 本文记录调研结果，尚未改变任何渠道的发布配置。

- **启动**。本机冷启动时 Wasm 首帧提前 202 ms，模拟 20 Mbps 网络后仅提前约 69 ms。若目标是缩短首次等待，优先评估两版共有的 700 ms 旧标签页探测。
- **训练**。三路合成音频处理的中位耗时从 JS 的 5.02 ms 增至 Wasm 的 9.57 ms。这个差异值得在真实叠台训练中复测，尚不能据此推断按键到出声的延迟。
- **下载和维护**。主程序与渲染器经 Brotli 最高级别压缩后只差约 50 KiB。引入双构建还需要按浏览器能力预加载和缓存资源，避免同一客户端把两套都下载下来。

## 2. 比较范围

当前 Web 版已通过 Wasm 运行 CanvasKit、SoLoud 和 SQLite。本次比较的是 Dart 主程序和 Flutter 渲染器的组合。启动结果包含两者及预加载策略的共同影响，无法单独归因于 Dart 编译器。

| 组件 | Stable 当前构建 | Wasm 实验构建 |
| --- | --- | --- |
| Dart 业务逻辑和 Flutter 框架 | dart2js | dart2wasm，另生成 JS 回退 |
| 渲染器 | Chromium 版 CanvasKit | Skwasm，回退时使用 CanvasKit |
| 音频播放、MP3 解码 | SoLoud 多线程 Wasm、浏览器 Web Audio | 沿用相同实现 |
| 背景噪声、数据库 | JS 噪声 Worker、Drift Worker 和 SQLite Wasm | 沿用相同实现 |

[Flutter 的 Wasm 文档](https://docs.flutter.dev/platform-integration/web/wasm)说明，跨源隔离后可将光栅化移至专用 Worker，Dart UI 逻辑仍在主线程运行。项目的 [HTTP 响应头](../../web/_headers)已设置 COOP `same-origin` 和 COEP `credentialless`。测试中两版均确认 `crossOriginIsolated` 为真。训练时能否减少掉帧仍需测量。

## 3. 启动与交互

测试使用 Apple M1 Max、macOS 27.3、无头 Chrome 159.0.8154.113、英文界面和 1440 × 900 视口。每轮交替切换先后顺序，每次使用全新浏览器上下文，禁用 Service Worker，排除第一轮服务端压缩等预热开销。下表是从导航开始计算的中位时间，样本数按每种构建分别统计。

| 场景 | 观测点 | 样本数 | JS（ms） | Wasm（ms） |
| --- | --- | ---: | ---: | ---: |
| 本地不限速 | Flutter 首帧 | 8 | 1,214 | 1,012 |
| 本地不限速 | 语音包清单请求开始 | 8 | 1,438.5 | 1,167.5 |
| 下行 20 Mbps、上行 5 Mbps、延迟 40 ms | Flutter 首帧 | 6 | 3,004.5 | 2,936 |
| 同上 | 语音包清单请求开始 | 6 | 3,344 | 3,241.5 |
| 本地另测，统一渲染器预加载策略 | Flutter 首帧 | 6 | 1,206 | 1,003.5 |
| 同上 | 首次设置页输入框获得焦点 | 6 | 1,572.5 | 1,239 |

首帧取 `flutter-first-frame` 事件，可能仍显示启动页。语音包清单取 `assets/voice_packs/manifest.json` 的请求开始时间，作为[启动后预取](../../lib/ui/main_app/deferred_ui_prefetch.dart)的观测点。此时语音包尚未完成下载。首次聚焦取输入控件的 `focusin` 事件，仅反映初次设置流程。

**构建与服务方式**。JS 使用[现有打包流程](../../tool/web/builder/bin/build_web.dart)。Wasm 沿用相同构建参数和 Worker 资源版本，在 Flutter Release 构建中启用 `--wasm --enable-wasm-deferred-loading`，两版均使用本地渲染器资源。实验服务器复用现有页面、语音包和 Worker，临时取消固定 CanvasKit 的配置，并为 Wasm 入口和 Skwasm 提供对应的预加载提示。两版均通过本地 HTTP 服务使用 Brotli 质量等级 6。另测时也为 JS 版的 CanvasKit 模块配置 `modulepreload` 和匹配的跨域凭据模式。

**功能冒烟结果**。网络记录确认 Wasm 路径加载 `main.dart.wasm` 与 Skwasm，未加载 JS 主程序。两版均进入首次设置页，能填写呼号和时长并启动训练，观察到数据库 Worker 请求和 SoLoud 多线程模块初始化。模拟 Flutter 加载器判定不支持 dart2wasm 后，JS 回退路径能进入设置页并加载延迟模块。该模拟没有覆盖旧版浏览器实机。浏览器处于静音模式，未验证实际声音输出。

## 4. 叠台音频处理

用项目现有的 [PCM 处理](../../lib/audio/pcm_level.dart)、[频移](../../lib/audio/ssb_frequency_shift.dart)、[音色调整](../../lib/audio/ssb_passband.dart)和[叠台混音](../../lib/audio/mix_pileup.dart)函数做独立微基准。输入为三段各 1 秒、24 kHz、16 位单声道正弦波，频率分别为 550、715 和 860 Hz。

目标台做电平归一化。两路干扰台分别以 1.04 和 0.95 倍速重采样，第一路另加 18 Hz 频移，关闭带限。两路分别调整 +2 和 −2 dB 音色，归一化后延迟 2,100 和 3,700 个采样点混入目标台。计时从处理已有 PCM 开始，到返回混音结果结束。

| 编译目标 | 中位耗时 | P95 |
| --- | ---: | ---: |
| JS（`-O4`） | 5.02 ms | 5.41 ms |
| Wasm（`-O2`） | 9.57 ms | 9.96 ms |
| Wasm（另测 `-O4`） | 9.19 ms | 9.63 ms |

前两行使用对应的 Flutter Release 默认优化级别。每项测 6 组，每组 35 次，剔除每组前 5 次后合并 180 个样本。Wasm 默认配置的中位耗时约为 JS 的 1.9 倍。提高优化级别后仍未反超。微基准未覆盖真实语音解码、完整的[叠台合成流程](../../lib/contest_run/new/contest_pileup_composer.dart)、播放排队或音频设备延迟。

## 5. 下载体积与发布成本

以下仅合计各自运行路径的主程序、必要的 JS 加载文件和渲染器。压缩数据由本地逐文件压缩后相加得到，未计入共享资源、延迟模块、备用路径或 HTTP 开销。

| 指标 | JS + CanvasKit | Wasm + Skwasm |
| --- | ---: | ---: |
| 未压缩 | 10.872 MiB | 8.607 MiB |
| gzip 等级 9 | 3.528 MiB | 3.297 MiB |
| Brotli 等级 6 | 3.056 MiB | 2.960 MiB |
| Brotli 等级 11 | 2.604 MiB | 2.555 MiB |
| Flutter 编译时间（单次） | 34.2 s | 47.5 s |

Wasm 主程序本身经 Brotli 等级 11 压缩后比 JS 主程序大，较小的 Skwasm 抵消了这部分差异。两版的延迟模块另计，全部模块同级压缩后分别为 0.056 和 0.086 MiB。双构建还要发布 JS 回退资源，单条运行路径的体积不能代表部署总量。

## 6. 推进顺序与决策条件

### 先验证现有启动流程

[单实例入口](../../web/index.html#L587)先通过旧版广播频道探测已有标签页，正常无响应时等待 700 ms，再争用锁并启动预加载。两版的首批主程序请求均在导航约 700 ms 后发出。应先确认旧版本共存需求，评估是否可安全缩短等待或并行准备部分资源。需保留[单实例机制](../design/web_single_instance_design.md)对互斥运行和等待页下载量的保护，不能把整个等待时间都算作可节省时间。

Chrome 还报告 CanvasKit 和 SoLoud 部分预加载请求的凭据模式不匹配。建议用网络记录核查请求复用情况。仅凭警告无法判断是否重复传输。

### 再在 Nightly 验证双构建

[项目当前承诺 Chrome / Edge 100+](../../README.zh-CN.md)。按[调研时 Dart 的运行要求](https://dart.dev/web/wasm)，dart2wasm 路径要求 Chrome / Edge 137+，依赖 WasmGC、JS String Builtins 等能力。建议让 Flutter 按能力选择构建，为旧版浏览器保留 JS 回退。Flutter 3.50 支持显式启用 Wasm 延迟加载，本次已成功生成延迟模块。

| 位置 | 试验前需要处理的事项 |
| --- | --- |
| [启动脚本](../../web/flutter_bootstrap.js#L65)和[页面](../../web/index.html) | 解除固定渲染器，按实际选择的路径预加载，保留设备和单实例检查 |
| [打包器](../../tool/web/builder/bin/build_web.dart#L510)和[产物校验](../../tool/web/worker/worker.py) | 保留 Skwasm，扩展入口哈希、延迟模块和两条路径的完整性校验 |
| [Service Worker](../../web/sw.js)和[响应头](../../web/_headers) | 按路径缓存，检查模块 MIME 类型、跨源隔离、压缩、版本升级和离线回退 |

**切换 Stable 的判断依据**。在低配置 Windows 电脑、主流桌面设备和 Android 平板上，用相同训练设置与音频样本比较冷启动、缓存回访、按键到出声的 P95、连续叠台时的掉帧和长时间内存占用。同时验证旧版浏览器回退、离线加载和跨版本更新。若真实训练的响应和稳定性不退化，且启动或交互收益可以重复观察，再考虑将 Wasm 设为首选。现有测试尚不足以支持纯 Wasm 发布。
