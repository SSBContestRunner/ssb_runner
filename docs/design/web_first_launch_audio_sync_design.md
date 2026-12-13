# Web 首次启动音频卡顿与底噪同步出场：根因分析与五层架构技术方案

> 状态：已实施（[#92](https://github.com/SSBContestRunner/ssb_runner/pull/92)）。
> 日期：2026-12-08
> 诊断证据：`debug/ssb-runner-diagnostics-20261207-234135`（复测前，`cross_origin_isolated=false`）、`debug/ssb-runner-diagnostics-20261207-235247`（开启 COOP/COEP 复测后，`cross_origin_isolated=true`）
> 关联文档：[Web 端题目音频播放延迟设计](./web_audio_latency_design.md)、[Web 静态部署方案](./web_static_deployment_design.md)、[首次启动电台呼号与训练时长配置引导技术方案](./first_launch_setup_design.md)、[底噪特性修复设计](./noise_bed_character_fix_design.md)、[音频真实度设计](./audio_realism_design.md)

---

## 0. 结论摘要

| # | 议题 | 结论 |
| --- | --- | --- |
| 1 | 两轮实测结论 | **第一轮（默认本地启动）**：`cross_origin_isolated=false` 导致 SoLoud 退化为单线程 `ScriptProcessorNode`（`backend="st"`），叠加 `worker=false` 的主线程底噪合成（`2,337 ms`）与 148 个冷口音片段并发解码（`2,001 ms`），引发明显卡顿与爆音。<br>**第二轮（开启 COOP/COEP 复测）**：`cross_origin_isolated=true` 使 SoLoud 切回多线程 `AudioWorklet`（`backend="mt"`）后**题目音频完全不卡顿**，但暴露了**底噪滞后于首题 1.80 秒（甚至在首题播完后才淡入）**的结构性问题。 |
| 2 | 核心根因 | 1. **底噪起算太晚且不复用 Worker**：点击 RUN 后才开始合成 30 s 底噪，且 [`WebNoiseBedRenderer`](../../lib/platform/audio/noise_bed_renderer_web.dart#L51-L116) 每局新建并销毁 `web.Worker`，丢失静态标定缓存；<br>2. **冷启动 22.8 万采样同步标定**：[`SsbBasebandSimulator`](../../lib/audio/ssb_baseband_sim.dart#L283-L378) 构造时在主线程或冷 Worker 中重跑常量级校准（~104–146 ms）；<br>3. **待机预热范围残缺**：[`_scheduleDeferredUiPrefetch`](../../lib/ui/main_app/main_app.dart#L606-L630) 仅预热 `Global,US`，且 [`AudioLoader.warmUp`](../../lib/audio/audio_loader.dart#L307-L375) 未覆盖 `Common/*.mp3`，导致点击 RUN 瞬间爆发 148 片并发解码；<br>4. **主线程回退切片过粗**：[`renderLoopPcmAsync`](../../lib/audio/ssb_baseband_sim.dart#L558-L623) 以 1 秒（`24,000` 采样）为单位分片且后处理未让出；<br>5. **本地调试链路与生产割裂**：裸跑 `flutter run -d chrome` 处于无 COOP/COEP、无 Worker、DDC 调试的“三降级”状态。 |
| 3 | 五层一劳永逸方案 | **第 1 层**：待机底噪预渲染槽（`NoiseBedPrewarmer`）+ 长驻单实例 Web Worker + 预置标准标定常量表 + SoLoud 引擎级预上传（Pre-arm）；<br>**第 2 层**：首题有界同步门控（≤ 300 ms）+ 渐进式两段底噪（2–3 s 快启底噪同步出场，30 s 完整底噪交叉淡入升级）+ 底噪入栈优化；<br>**第 3 层**：待机两阶段全 6 口音 + `Common` 片段静默预热 + 播放期退避降流；<br>**第 4 层**：主线程回退渲染改造为 `Stopwatch` 时间预算切片（单片 ≤ 6–8 ms）；<br>**第 5 层**：提供本地 Web 开发启动入口，默认注入 COOP/COEP 头并增量编译 Noise Bed Worker。 |
| 4 | 预期收益 | **Web 生产 / 本地开发 / 桌面端**：首题 `< 60 ms` 开声；底噪命中预渲染时 **`< 1 ms` 与首题严格同步出场**（冷未命中时 `< 200 ms` 同步出场，无底噪迟到）；全 6 口音与 `Common` 片段在待机期静默就绪，点击 RUN 零并发冲击；即便极端降级到 `st` + 无 Worker 也无音频掉帧卡顿。 |
| 5 | 不改范围 | 不改竞赛状态机转移规则、不改评分与复盘事件日志格式、不改 8 阶椭圆 IF 滤波器与 SNR 声学标定模型、不改桌面端 MP3 资源格式。 |

---

## 1. 双轮实测基线与根因分析

### 1.1 两轮诊断数据对照表

两份诊断包均在同一台 10 核 macOS Chrome 158 上采集（`ssb_runner 0.4.0+400001`，`runtime=web`，`channel=local`，`mode="debug"`，训练配置为 `CQ-WPX / run / standard`，`storage_usage=0` 首次启动）：

| 观测维度 | 第一轮（`20261207-234135`，未开隔离） | 第二轮（`20261207-235247`，开启 COOP/COEP） | 说明与结论 |
| --- | --- | --- | --- |
| `cross_origin_isolated` | `false` | `true` | 第二轮通过 `--web-header` 下发 COOP/COEP 头 |
| SoLoud 后端 | `backend="st"`（单线程 `ScriptProcessorNode`） | `backend="mt"`（独立 `AudioWorklet` + `SharedArrayBuffer`） | `st` 后端音频回调在 JS 主线程；`mt` 在独立实时线程 |
| SQLite 存储实现 | `sharedIndexedDb` | `opfsLocks` | 非隔离环境无法使用 OPFS/SAB |
| `application ready` 后待机预热 | `Global,US` 74 clips，`95 ms` | `Global,US` 74 clips，`94 ms` | 均仅预热 2 个口音，未预热 `UK/JP/IN/RU` 与 `Common` |
| 待机空闲窗口时长 | **8.18 s**（`00.152` → `08.332`） | **14.37 s**（`30.231` → `44.600`） | 存在充足的首次引导与待机窗口未被利用 |
| `Training started` → `Answer served` | **146 ms**（`08.332` → `08.478`） | **146 ms**（`44.600` → `44.746`） | 两次均卡在 `SsbBasebandSimulator` 构造函数同步标定 |
| 首题出声（`first audio segment ready`） | `sinceStartMs=201`, `totalMs=219`（`W9ERE`，`cacheHitRate=0.3846`） | `sinceStartMs=178`, `totalMs=198`（`K7JF`，`cacheHitRate=0.3333`） | 命中率为 `5/13` 与 `4/12`，证明 `warmUp` 8 并发抢先入队 |
| 首题结束时间 | `15:41:09.951`（播了 ~1.40 s） | `15:51:46.253`（播了 ~1.46 s） | 首题呼号播放窗口仅 ~1.4–1.5 s |
| `audio warm-up finished`（其余 4 口音） | `148 clips`, `durMs=2001`（`13.5 ms/片`） | `148 clips`, `durMs=1633`（`11.0 ms/片`） | 与首题及底噪渲染在主线程严重互抢（正常仅 `1.28 ms/片`） |
| `noise bed ready` | `bedRenderMs=2337`, `worker=false`, `bedInitMs=13`, `fadeInMs=150` | `bedRenderMs=1922`, `worker=false`, `bedInitMs=14`, `fadeInMs=150` | 均在首题播完之后 **+787 ms / +340 ms** 才淡入 |
| `run-start header persisted` | `dbHeaderMs=301` | `dbHeaderMs=531` | 未阻塞音频，但反映首次冷启动阶段的主线程/worker 争抢 |
| 首次 `Common/*.mp3` 冷加载 | 未开 `trace` | `AGN` `8 ms`、`EXCH` `23 ms`、`ROGER_YOU_ARE_59` `55–86 ms`、`TU_QRZ` `28 ms` | 待机预热未覆盖 `Common` 片段 |
| 主观听感 | **题目音频明显卡顿** | **题目音频不卡顿，但首题期间完全没有底噪，播完后底噪才出现** | 证实主线程阻塞导致 `st` 卡顿；同时暴露底噪架构性滞后 |

### 1.2 第二轮复测时序还原

```mermaid
sequenceDiagram
    participant U as 用户
    participant M as 主线程 (ContestManager / AudioPlayer)
    participant Loader as AudioLoader (8 并发 warmUp)
    participant Sim as SsbBasebandSimulator (无 Worker 回退)
    participant SL as SoLoud AudioWorklet (mt)

    Note over U,M: 15:51:30.231 application ready，完成 Global+US (94 ms)\n随后 14.37 秒完全空闲，未预热剩余 4 口音、Common 与底噪
    U->>M: 15:51:44.600 点击开始训练
    M->>Sim: setTrainingProfile() -> startPlay() -> _startNoiseBed()
    Note over Sim: 构造函数同步跑 22.8 万采样标定 + 预热 + 首片\n主线程冻结 ~146 ms
    M->>Loader: 启动 148 片 (UK/JP/IN/RU) 8 并发 warmUp
    M->>SL: 15:51:44.795 首题 K7JF 开播 (totalMs=198 ms)
    rect rgb(255, 244, 235)
        Note over M,Sim: 首题正在播放，但底噪仍在主线程分片现算 (每片 24,000 采样)\n主线程同时承载 148 片 MP3 解码与底噪渲染
    end
    SL-->>M: 15:51:46.253 首题 K7JF 播完 (全程无底噪)
    Loader-->>M: 15:51:46.353 148 片 warmUp 完成 (durMs=1633 ms)
    Sim-->>M: 15:51:46.593 noise bed ready (bedRenderMs=1922 ms)
    M->>SL: loadMem(1.44 MB WAV) + 150 ms fadeIn (比首题晚了 1.80 秒)
```

### 1.3 五大根本原因（含线上生产共性缺陷）

1. **放大器：`cross_origin_isolated=false` 导致 SoLoud 退化为单线程 `ScriptProcessorNode`**
   - [`lib/platform/audio/audio_bootstrap_web.dart`](../../lib/platform/audio/audio_bootstrap_web.dart) 依赖 `flutter_soloud` 的 `init_soloud.js` 在运行期探测 `crossOriginIsolated && SharedArrayBuffer`：隔离未开启时回退至单线程 `st` 产物。
   - `st` 后端在 WebAudio 中使用已废弃的主线程 `ScriptProcessorNode` 混音。一旦主线程出现超过单个音频缓冲区周期（约 `40–46 ms`）的同步计算，音频回调即饿死（buffer underrun），直接表现为声音卡顿、撕裂。

2. **结构性根因（生产与桌面同样存在）：点击 RUN 后才现算 30 秒底噪，且 Web Worker 每局销毁重建**
   - 在 [`lib/audio/audio_player.dart#L118-L294`](../../lib/audio/audio_player.dart#L118-L294) 中，`AudioPlayer` 直到 `ContestManager.startContest()` 调用 `setTrainingProfile()` + `startPlay()` 后才开始异步渲染 30 秒底噪。
   - 更关键的是，[`WebNoiseBedRenderer._renderInWorker`](../../lib/platform/audio/noise_bed_renderer_web.dart#L51-L116) 每次渲染都 `new web.Worker(_workerScript.toJS)` 并在 `finish()` 时立即 `worker.terminate()`：
     - 线上生产虽然拥有 `NOISE_BED_WORKER_URL`，但首题已优化至 `50–80 ms` 开声（见 [web_audio_latency_design.md](./web_audio_latency_design.md)）；
     - 而 Worker 冷启动加载、JS 解析 JIT、22.8 万采样冷标定（因 Worker 被销毁，[`_sfericBetaCache`](../../lib/audio/ssb_baseband_sim.dart#L748)、[`_voiceBetaCache`](../../lib/audio/ssb_baseband_sim.dart#L749)、`_noiseGainCache` 无法跨局保留）、73.3 万采样 30 秒模拟，再叠加 [`SoLoudAudioEngine.startNoiseBed`](../../lib/audio/audio_engine.dart#L126-L140) 调用 `loadMem('noise_bed.wav', pcm16ToWav(pcm))` 拷贝 1.44 MB 并在 Web 端分 12 个 128 KB 块让出事件循环入栈 + 150 ms 淡入，导致**生产环境下底噪同样会比首题晚到 `400–1,200 ms`**。
   - 桌面端（[`NativeNoiseBedRenderer`](../../lib/platform/audio/noise_bed_renderer_native.dart#L14-L34)）虽然有线程池复用 Isolate，但首次运行各难度时仍需在点击 RUN 后临时渲染 30 秒底噪（~150–250 ms），仍滞后于 20–40 ms 开声的首题。

3. **主线程回退路径存在四重阻塞缺陷**
   - [`SsbBasebandSimulator`](../../lib/audio/ssb_baseband_sim.dart#L283-L378) 构造函数在进入 `renderLoopPcmAsync` 首个 `await` 前，同步跑完 `_cachedNoiseGain`（24,000 采样）+ `_measureSfericBeta()`（144,000 采样）+ `_measureVoiceBeta()`（60,000 采样）= **22.8 万采样 DSP**，造成点击 RUN 后固定 `104–146 ms` 主线程硬冻结（第二轮开着 `mt` 仍表现为 `Training started → Answer served` 耗时 `146 ms`）。
   - [`renderLoopPcmAsync`](../../lib/audio/ssb_baseband_sim.dart#L558-L623) 采用固定 `sliceSamples = 24000`（整整 1 秒双语音谐波 + QRN + 8 阶椭圆 IF 滤波），DDC 下单片约 `60–75 ms`，必破 `st` 实时期限。
   - `warmupSamples`（8,400 采样）、`_limitPeaksLookAhead`（72 万采样 × 3 趟扫描，[`L1387-L1432`](../../lib/audio/ssb_baseband_sim.dart#L1387-L1432)）及 [`pcmRms`](../../lib/platform/audio/noise_bed_renderer_web.dart#L46)（72 万采样）全程零 `await`。
   - `Future<void>.delayed(Duration.zero)` 紧贴式排程，在 `st` 后端下不给音频回调留出喘息窗口。

4. **待机预热范围残缺，点击 RUN 瞬间与首题爆发并发解码洪峰**
   - [`_scheduleDeferredUiPrefetch`](../../lib/ui/main_app/main_app.dart#L606-L630) 仅预热 `['Global', 'US']`，忽略用户首次引导或主界面停留的数秒至十余秒空闲期；
   - 默认 `incomingAccent=auto` 下，[`ContestManager.startContest`](../../lib/contest_run/new/contest_manager.dart#L390-L400) 在点击 RUN 瞬间以 `concurrency = 8` 拉起其余 4 口音（148+ 片段）并发 fetch 与 `OfflineAudioContext.decodeAudioData`，并在主线程运行 [`mp3_to_pcm_web.dart`](../../lib/audio/mp3_to_pcm_web.dart#L22-L29) 的 Float32→Int16 循环及 [`VoiceWarmUpChip`](../../lib/ui/main_page/voice_warm_up_chip.dart#L43) 动画；
   - [`AudioLoader._warmUpCharacters`](../../lib/audio/audio_loader.dart#L86) 仅包含 `A-Z0-9/`，未覆盖 `Common/*.mp3`（如 `Global/Common/{AGN,BEFORE,CONTEST,CQ,EXCH,NO_COPY,NR,PORTABLE,TU_QRZ}.mp3` 与各口音下的 `Common/{5_9,59,Again,NR,ONE_MORE_TIME,PORTABLE,ROGER_YOU_ARE_59,slash}.mp3`），导致首局首次通联各环节出现 `8–86 ms` 的冷加载毛刺。

5. **本地 Web 调试默认链路与生产脱节**
   - 直接运行 `flutter run -d chrome` 时同时缺少 COOP/COEP 响应头与 `NOISE_BED_WORKER_URL` 编译定义，外加 DDC 调试模式，形成“三降级”放大效应，极易掩盖或夸大真实性能特征。
   - （注：诊断日志末尾 `stop() takes too much time for handle ...` 仅发生在停止训练打断 `BufferingType.released` 流时，[`SoLoudAudioEngine`](../../lib/audio/audio_engine.dart#L244-L254) 已通过先静音缓解，与首次启动音频卡顿或底噪迟到无关。）

---

## 2. 五层一劳永逸架构方案

总体目标：**在不引入多余阻塞、不破坏种子确定性与复盘一致性的前提下，做到“首题 `< 60 ms` 开声、底噪 100% 与首题同步出场、零卡顿、本地开发与线上生产体验完全一致”。**

```mermaid
flowchart TD
    Boot["application ready (空闲期 / 引导弹窗期间)"] --> Stage1["语音预热阶段 1: Global + 目标口音 + Common"]
    Boot --> PrewarmBed["第 1 层: NoiseBedPrewarmer 后台渲染底噪\n(长驻 Worker / 后台 Isolate + 预置标定常量)"]
    Stage1 --> Stage2["语音预热阶段 2 (低并发): 剩余 4 口音 + Common"]
    AnyClick["任意首次点击 (如关闭引导弹窗)"] --> SoloudInit["ensureAudioInitialized()"]
    SoloudInit --> PreArm["底噪 AudioSource 预上传到 SoLoud (未播放)"]
    PrewarmBed --> PreArm

    ClickRun["用户点击 Start Training"] --> Claim["ContestManager 认领预备 audioSeed / 命中缓存"]
    Claim --> Gate{"第 2 层: 首题非本台播放前\n底噪已就绪?"}
    Gate -- "已命中 (常态)" --> SyncPlay["底噪 play() 小于 1 ms，与首题同步出场"]
    Gate -- "冷未命中 (切难度秒点 / 历史复盘)" --> SyncWait["有界同步门控 (最多等 300 ms)\n慢路径先启 2-3s 短底噪，后无缝交叉淡入 30s"]
    SyncWait --> SyncPlay
    SyncPlay --> Throttle["第 3 层: 未完成预热在播音期间降并发退避"]
```

### 2.1 第 1 层（核心）：待机底噪预渲染槽 + 长驻 Worker + 预置标定常量

把 30 秒底噪的合成与上传开销从“点击 RUN 之后”彻底前移到“点击 RUN 之前”。

#### 1) `NoiseBedPrewarmer`（Web 与桌面端共用）
- **职责与缓存键**：维护单个（或小容量）待机底噪预备槽，键为 `(TrainingDifficulty difficulty, int audioSeed, Duration duration)`；持有 `{ config, pcm, rms, offMainThread, preloadedSource }`。
- **预渲染触发时机**：
  1. `application ready` 进入待机空闲期时（紧跟第 1 阶段语音预热启动）；
  2. 用户修改 `difficulty`、`lockAudioSeed`、`audioSeed` 或挂起/取消历史复盘（`pendingReplay`）时防抖重算；
  3. 每局 `stopContest()` 回到待机状态后，立即为下一局提前准备（若未锁种子，则预先生成下一局将使用的候选 `audioSeed`）。
- **4 种种子模式下的 `audioSeed` 认领规则（100% 保持复盘确定性）**：
  - `SessionRandom` 与 [`RunPlanResolver`](../../lib/contest_run/new/run_plan_resolver.dart) 已将 `questionSeed` 与 `audioSeed` 严格解耦（分别记录在 [`TrainingRunMetadata`](../../lib/training/session_review.dart#L14-L30) 与 `run-start` 事件头中）。
  - 认领规则如下表：

| 运行模式 | 待机期预渲染目标种子 | 点击 RUN 时 [`ContestManager.startContest`](../../lib/contest_run/new/contest_manager.dart#L194-L219) 行为 | 复盘一致性影响 |
| --- | --- | --- | --- |
| **普通未锁音频种子**（`!lockAudioSeed && pendingAudioSeed == null && pendingReplay == null`） | 预生成随机候选 `preparedAudioSeed` 并完成渲染 | 若预备槽命中当前 `difficulty` 且尚未被消费，**直接认领 `preparedAudioSeed`** 作为本局 `audioSeed` 并立即消费清空；否则按原逻辑现场生成 | `audioSeed` 仍是真随机且如实写入 `TrainingRunMetadata` 与事件日志，历史复盘 100% 比特级一致 |
| **锁定音频种子**（`lockAudioSeed == true`） | 读取 `settings.audioSeed ?? settings.questionSeed` 精确预渲染 | 同种子直接命中复用（不清除复用槽，连跑多局零重算） | 完全一致 |
| **一次性指定种子 / 重放同音局**（`pendingAudioSeed != null`） | 监听变更后按 `pendingAudioSeed` 预渲染 | 直接命中 | 完全一致 |
| **挂起历史复盘**（`pendingReplay != null`） | 挂载 `pendingReplay` 时按其 `difficultyId` 与 `audioSeed` 预渲染 | 直接命中（注：仍遵循 `RunPlanResolver` 的日志校验；若复盘最终被中止回退为普通局且难度不同，则走第 2 层门控） | 完全一致 |

#### 2) SoLoud 引擎级预上传（Pre-arm）
- Web 端调用 `SoLoud.loadMem('noise_bed.wav', pcm16ToWav(pcm))` 在当前 `flutter_soloud 5.5.0` 的 `_loadMemWeb` 实现中会额外执行 `pcm16ToWav`（1.44 MB 拷贝）与 12 次 128 KB 分片让出。
- **Pre-arm 设计**：
  - 当待机底噪渲染完成，且 `SoLoud.instance.isInitialized` 已为 `true`（Web 上任意首次点击，如关闭首次引导弹窗或点击输入框，即通过 [`main_app.dart#L200-L204`](../../lib/ui/main_app/main_app.dart#L200-L204) 的 `Listener.onPointerDown` 解锁引擎）：
  - 在待机期提前调用底噪预上传接口，将 `pcm` 预先加载为 `AudioSource`（不调用 `play()`）；
  - 用户点击 RUN 时，[`SoLoudAudioEngine.startNoiseBed`](../../lib/audio/audio_engine.dart#L115-L152) 识别配置命中预上传源，**无需再等待 `loadMem`，仅需同步调用 `SoLoud.instance.play(source, looping: true, volume: volume)`**，底噪起播耗时降至 **`< 1 ms`**。
  - 若期间发生难度变更、种子失效或退出，必须异步安全 `disposeSource(preloadedSource)` 防止 WASM 内存泄漏。

#### 3) Web Worker 改为单实例长驻
- 改造 [`WebNoiseBedRenderer`](../../lib/platform/audio/noise_bed_renderer_web.dart#L51-L116) 与 [`tool/web/noise_bed_worker_entry.dart`](../../tool/web/noise_bed_worker_entry.dart)：
  - 进程生命周期内复用同一个长驻 `web.Worker`，不再在每次渲染完成后 `worker.terminate()`；
  - 消息协议增加单调递增 `requestId`：若页面发起新请求时前一次仍在跑或已过期，旧请求在 Dart 侧直接标记失效，Worker 仅回传最新请求结果（或在收到新请求后覆盖）；仅在 `onerror` 或超时时销毁并重建 Worker；
  - 在 `application ready` 后立即初始化 Worker 实例，让脚本下载、JS 解析、JIT 编译以及 Worker 内部的标定缓存均长期驻留，跨局零重复开销。

#### 4) 预置标准标定常量表（消除 22.8 万采样冷启动标定）
- [`SsbNoiseShaper._calibrate()`](../../lib/audio/ssb_passband.dart#L229-L257)、[`SsbBasebandSimulator._measureSfericBeta()`](../../lib/audio/ssb_baseband_sim.dart#L653-L695)、[`_measureVoiceBeta()`](../../lib/audio/ssb_baseband_sim.dart#L697-L742) 与 [`_cachedNoiseGain`](../../lib/audio/ssb_baseband_sim.dart#L755-L774) 均采用固定标定种子，输出仅由 `(sampleRate, lowHz, highHz)` 与 QRN 参数决定，属于**纯数学确定性常量**。
- 生产与测试使用的标准参数集合有限（`sampleRate=24000, lowHz=300.0, highHz=2700.0` 及 `beginner/standard/advanced` 三档固定的 `qrnRate={1.5, 3.5, 5.5}`）：
  - 直接将这几组标准键对应的精确 `double` 结果预置写入静态 `_gainCache` / `_noiseGainCache` / `_sfericBetaCache` / `_voiceBetaCache`；
  - 新增单元测试将预置常量与实时运行 `_calibrate` / `_measure*` 的输出逐项比对，断言误差 `< 1e-6`，防止后续修改滤波器参数时常量漂移；
  - **收益**：主线程及冷 Worker 的首次构造标定时间直接从 **~130–146 ms 降至 `0 ms`**。

### 2.2 第 2 层（同步兜底）：首题有界同步门控 + 渐进式两段底噪

当用户切完难度在 50 ms 内秒点 RUN、或启动一个陌生种子的历史复盘时，第 1 层预渲染可能尚未就绪（冷未命中）。第 2 层保证即便冷未命中，**底噪也绝不比首题晚出现**。

#### 1) 首题有界同步门控（Bounded Sync Gate）
- 在 [`AudioPlayer`](../../lib/audio/audio_player.dart) 中，为本局底噪维护一个完成信号 `_bedReadyCompleter`（或当前在飞 `_bedReadyFuture`），并记录本局是否已启动过首段非本台音频（`_awaitFirstBedSync`）。
- 在 [`AudioPlayer._pump`](../../lib/audio/audio_player.dart#L591-L601) / `_startSegment` 准备启动本局**第一段 `isMyAudio == false` 音频**时：
  - 若 `_bedWanted && !_bedRunning` 且当前允许等待：等待 `_bedReadyFuture` 完成，设置**有界超时上限（`300 ms`）**，防止极端故障拖垮首题出声。
  - **门控放行与淡入配合**：
    - 命中第 1 层预渲染/预上传时：等待 **`0 ms`**，底噪与首题同一帧启动；
    - 冷未命中但处于快路径（常驻 Worker / 后台 Isolate + 0 ms 预置常量）：30 s 渲染约 `150–250 ms` 即可落盘，同步门控内即可放行，**底噪与首题严格同步出场**；
    - 同步启动时采用 `30–40 ms` 极短防爆音斜坡替代 `150 ms` 长淡入，让用户从第一毫秒就能听到完整电平的接收机背景；若因超时或迟到启动，则保留 `150 ms` 平滑淡入以免突兀。

#### 2) 渐进式两段底噪（Progressive Bed，面向无 Worker / 极弱设备兜底）
- 当渲染器判定为慢路径（例如无 Worker 的主线程回退 `worker=false`，或 30 s 全量渲染无法在 250 ms 门控内完成）且未命中预渲染时，采用两段渐进策略：
  1. **阶段 1（快启短底噪）**：立即优先渲染与当前 `simConfig` 完全一致的 **2.5 秒**无缝循环底噪（采样数仅为 30 秒的 1/12，耗时 `< 15–120 ms`），在同步门控窗口内与首题一起出场；
  2. **阶段 2（后台无缝升级）**：紧接着在后台继续完成完整的 **30 秒**循环底噪；就绪后交由 `AudioEngine` 创建新循环句柄（初始音量为 `0.0`），在 **`150 ms`** 内同步执行「短底噪淡出 → `0`」与「30 秒完整底噪淡入 → `bedVolume`」，淡出结束后立即 `stop` 并 `disposeSource` 释放短底噪。
- **Pile-up SNR 标定处理**：2.5 秒快启短底噪自带短段 `rms`，用于临时标定阶段 1 音量；升级到 30 秒完整底噪后，使用 30 秒缓冲的精确 `rms` 计算目标 `resolvedBedVolumeWith(rms30s)`，保证整局长期 SNR 标定精度不变。

#### 3) Web 底噪高效入栈评估
- 当未命中待机预上传时，当前 [`SoLoudAudioEngine.startNoiseBed`](../../lib/audio/audio_engine.dart#L126-L129) 使用 `loadMem('noise_bed.wav', pcm16ToWav(pcm))`，会额外分配 1.44 MB 并经过 `_loadMemWeb` 的 12 次 128 KB 分片让出。
- 在保留待机 Pre-arm 作为主力路径的同时，可在 `SoLoudAudioEngine` 中评估使用 `setBufferStream(bufferingType: BufferingType.preserved, channels: Channels.mono, sampleRate: 24000, format: BufferType.s16le)` + `addAudioDataStream` + `setDataIsEnded` + `play(source, looping: true)` 直接投喂原始 PCM（`flutter_soloud` 5.5.0 的 `_loadMemWeb` 底层本身也是 `BufferingType.preserved`），需在真实 Web `mt` 环境下实测确认 `looping: true` 无缝循环稳定且 `stop()` 无额外延迟后再切换，保留回退能力。

### 2.3 第 3 层（全量语音零冲击）：待机两阶段全口音 + `Common` 预热 + 播放期退避

消除“待机闲着十几秒、点 RUN 才突然爆发 148 片并发解码”以及首局 `Common/*.mp3` 冷加载毛刺：

1. **将 `Common/*.mp3` 纳入 `AudioLoader.warmUp`**：
   - [`AudioLoader.warmUp`](../../lib/audio/audio_loader.dart#L307-L375) 当前仅遍历 `_warmUpCharacters`（`A–Z0–9/`），遗漏了公共通联短语。
   - 当 `availableVoiceAssetPaths()` 可用时，直接从可用资源清单筛选并补充 `<accentDir>/Common/*.mp3`（如 `Global/Common/{AGN,BEFORE,CONTEST,CQ,EXCH,NO_COPY,NR,PORTABLE,TU_QRZ}.mp3` 与各区域口音的 `Common/{5_9,59,Again,NR,ONE_MORE_TIME,PORTABLE,ROGER_YOU_ARE_59,slash}.mp3`）；无 manifest 的测试环境回退最小常用文件名列表。

2. **待机两阶段静默预热**（[`lib/ui/main_app/main_app.dart#L606-L630`](../../lib/ui/main_app/main_app.dart#L606-L630)）：
   - **阶段 1（高优）**：`application ready` 后空闲期立即预热 `Global` 与当前默认口音（`incomingAccent.assetDir ?? 'US'`）的字符及 `Common` 片段（约 `94 ms` 完成）。
   - **阶段 2（低优后台）**：阶段 1 完成后（并与 `voicePackRepository.prefetch()` 衔接），在待机期以低并发（`concurrency = 2`）继续预热剩余口音（`UK, JP, IN, RU`）及其 `Common` 片段，全部进入 640 槽真 LRU `_pcmCache`（全库 559 个文件可 100% 装下）。
   - **UI 降噪**：待机后台低优预热（阶段 2）不点亮右上角 `VoiceWarmUpChip`，仅在用户已点击 RUN 且当前口音仍处于冷下载/解码时才提示，避免首次启动主界面出现不必要的加载旋转动画。

3. **播放期退避限流（Playback-aware pacing）**：
   - 若用户在待机阶段 2 完成前秒点 RUN，[`AudioLoader.warmUp`](../../lib/audio/audio_loader.dart#L345-L360) 应接受外部活跃状态回调（例如 `() => audioPlayer.isPlaying()`）：
   - 当检测到有语音正在播放时，并发队列自动降为串行（有效并发度 `1`）并在每片解码之间让出 `12–16 ms`（或仅在 `isPlaying()` 为 `false` 的间隙推进），绝不与首题播放争抢主线程与浏览器音频解码线程。

### 2.4 第 4 层（最差降级防线）：主线程回退渲染时间预算切片

确保即便在极端非隔离环境（`backend="st"`）且无 Worker（`worker=false`）时，主线程回退渲染也**绝对不会造成音频 underrun**：

1. **时间预算动态切片**：将 [`SsbBasebandSimulator.renderLoopPcmAsync`](../../lib/audio/ssb_baseband_sim.dart#L558-L623) 的固定 `sliceSamples = 24000` 替换为基于 `Stopwatch` 的时间预算控制（单片执行时间严格 **`≤ 6–8 ms`** 即主动让出）。
2. **全链路分片覆盖**：将异步化范围从主循环扩展至全部重计算步骤：
   - 非常规参数下的标定探测；
   - `warmupSamples`（8,400 采样）；
   - 主样本生成循环；
   - `fadeSamples` 等功率交叉淡入；
   - `_limitPeaksLookAhead` 的 3 趟扫描（[`L1387-L1432`](../../lib/audio/ssb_baseband_sim.dart#L1387-L1432)）；
   - `Float64 -> Int16` 字节打包与 [`pcmRms`](../../lib/platform/audio/noise_bed_renderer_web.dart#L46) 计算。
3. **音频让出间隙**：每次分片让出时，若当前处于主线程音频后端或有语音段正在播放，采用 `Duration(milliseconds: 12)` 代替 `Duration.zero`，明确把事件循环控制权让渡给 `ScriptProcessorNode` 回调和 Flutter 帧绘制。

### 2.5 第 5 层（工程一致性）：本地 Web 开发链路与生产环境对齐

彻底消除“本地开发默认跑在 `st` + `worker=false` 三降级环境”的陷阱：

1. **统一本地 Web 启动脚本**：新增 `tool/web/builder/bin/run_web_dev.dart`（并同步补充 VS Code `.vscode/launch.json` 与 `docs/development.*.md` 指引）：
   - 启动前检查源码时间戳，增量执行 `dart compile js -O2 -o web/noise_bed_worker.js tool/web/noise_bed_worker_entry.dart`（将生成的 `web/noise_bed_worker.js` 加入 `.gitignore`，不入库以免与源码漂移）；
   - 自动附带 COOP/COEP 响应头参数启动 Flutter Web：
     ```bash
     --web-header=Cross-Origin-Opener-Policy=same-origin \
     --web-header=Cross-Origin-Embedder-Policy=credentialless
     ```
2. **默认 Worker 路径与优雅降级保持**：
   - 将 [`noise_bed_renderer_web.dart`](../../lib/platform/audio/noise_bed_renderer_web.dart#L14-L15) 的 `NOISE_BED_WORKER_URL` 默认值设为 `'noise_bed_worker.js'`（与 [`database_connection_web.dart#L22-L25`](../../lib/platform/database/database_connection_web.dart#L22-L25) 对 `drift_worker.js` 的做法完全一致）；
   - 当开发者未通过脚本而直接运行 `flutter run -d chrome` 且本地不存在 `web/noise_bed_worker.js` 时，Worker 触发 `onerror` 并立即无缝回退到第 4 层的时间预算异步渲染（并记录降级日志），零阻断兼容。

---

## 3. 边界条件、确定性与竞态防护

| 维度 | 潜在风险 | 防护设计 |
| --- | --- | --- |
| **首次启动引导弹窗协同** | 新用户首次启动弹出 [`showFirstLaunchSetupDialog`](../../lib/ui/main_page/first_launch_setup_dialog.dart#L17-L30)，尚未点 RUN | 1. 用户在弹窗内输入呼号或时长、点击按钮的瞬间，顶层 `Listener.onPointerDown` 已自动解锁 `SoLoud`（`backend="mt"`）；<br>2. 与此同时，待机阶段 1/2 语音预热与 `NoiseBedPrewarmer` 后台并行完成计算并直接 Pre-arm 上传到 SoLoud；用户填完弹窗点「开始训练」时，**首题与底噪毫秒级零延迟同步开声** |
| **快速启停 / 切难度 / 切模式** | 底噪预渲染、渐进升级、同步门控过程中用户快速按 Esc / 切难度 / 重开 | 1. `AudioPlayer` 维持单调递增 `_bedBuildGeneration`，门控等待返回或渐进阶段 2 返回时必须校验 `generation` 与当前 `_trainingProfile`；<br>2. `NoiseBedPrewarmer` 与长驻 `WebNoiseBedRenderer` 各自持有递增 `requestId`，过期回调直接丢弃；<br>3. 未消费的 Pre-arm `AudioSource` 在替换或退出时统一异步 `disposeSource` |
| **本台发射（`isMyAudio`）防串声** | 1. 首题同步门控期间若是本台呼叫（如 S&P 模式 `SpListeningCq` / F1 CQ）怎么办？<br>2. 渐进底噪阶段 1→2 交叉淡入时恰逢本台发射怎么办？ | 1. 同步门控**仅针对首段非本台音频（`!segment.isMyAudio`）**，本台呼叫零等待立刻发射；<br>2. 若渐进阶段 2 就绪时 `isMePlaying() == true` 或 `_paused == true`，阶段 2 以 `volume: 0.0` 静默替换句柄（暂停时立即 `setNoiseBedPaused(true)`），绝不在发射时串出底噪，等本台播完再由 `_releaseBed()` 恢复 |
| **渐进底噪交叉淡入原子性** | `AudioEngine` 若仅存单一 `_noiseHandle`，升级时旧底噪直接停播会有断点 | 在 [`AudioEngine`](../../lib/audio/audio_engine.dart#L41-L75) 为底噪升级提供平滑替换能力（保留临时旧句柄 150 ms 淡出后 stop/dispose，同时新句柄从 `0 -> bedVolume` 淡入），若期间调用 `stopNoiseBed()` 则一并停止两个句柄 |
| **历史 QSO 语音回放** | [`QsoVoiceReplayService.prepare`](../../lib/audio/qso_voice_replay_service.dart#L71-L85) 固定传 `audioSeed: 0` | 回放服务按当前难度共享标定常量并可命中同 `(difficulty, 0)` 只读缓存，不消费或覆盖普通训练待机槽的 `preparedAudioSeed` |
| **Web 端内存占用** | 预热全库 + 待机底噪 + Pre-arm 是否超标 | 6 个压缩 Voice Pack（1.74 MB）+ 559 条解码 PCM（~17.1 MB）+ 1 份 30 s 底噪（1.44 MB；渐进升级瞬间峰值 2.88 MB）≈ **21–23 MB**，对桌面浏览器安全；`stopContest` / `disposeSource` 及时回收旧句柄 |

---

## 4. 实施路线、可观测性与验收标准

### 4.1 分 PR 拆分计划

| 阶段 | 交付内容 | 涉及核心文件 |
| --- | --- | --- |
| **PR 1（核心体验闭环：第 1 层 + 第 2 层）** | 1. 预置标准标定常量表与精度校验测试；<br>2. `WebNoiseBedRenderer` 单实例长驻 Worker（`requestId` 协议）+ `tool/web/noise_bed_worker_entry.dart` 适配；<br>3. `NoiseBedPrewarmer` 待机底噪预渲染槽 + `ContestManager` 4 种种子模式认领接入 + `AudioEngine` Pre-arm 预上传；<br>4. `AudioPlayer` 首题有界同步门控（≤ 300 ms）+ 慢路径 2.5 s 渐进式两段底噪及交叉淡入升级；<br>5. 补齐 `audio.latency` 分阶段观测字段。 | `lib/audio/ssb_baseband_sim.dart`, `lib/audio/ssb_passband.dart`, `lib/platform/audio/noise_bed_renderer*.dart`, `tool/web/noise_bed_worker_entry.dart`, `lib/audio/noise_bed_prewarmer.dart`（新增）, `lib/audio/audio_engine.dart`, `lib/audio/audio_player.dart`, `lib/contest_run/new/contest_manager.dart`, `lib/ui/main_app/main_app.dart` |
| **PR 2（全量预热与开发链路对齐：第 3 层 + 第 4 层 + 第 5 层）** | 1. `AudioLoader.warmUp` 补充 `Common/*.mp3` + 播放期退避限流（降并发至 1 + 让出）；<br>2. `_scheduleDeferredUiPrefetch` 两阶段静默预热全 6 口音且二阶段不触发 `VoiceWarmUpChip`；<br>3. `SsbBasebandSimulator.renderLoopPcmAsync` 与回退 `pcmRms` 全链路 `Stopwatch` 时间预算切片（≤ 6–8 ms）；<br>4. 新增 `tool/web/builder/bin/run_web_dev.dart`、更新 `.gitignore`、默认 `NOISE_BED_WORKER_URL` 与开发文档。 | `lib/audio/audio_loader.dart`, `lib/ui/main_app/main_app.dart`, `lib/ui/main_page/voice_warm_up_chip.dart`, `lib/audio/ssb_baseband_sim.dart`, `lib/platform/audio/noise_bed_renderer_web.dart`, `tool/web/builder/bin/run_web_dev.dart`（新增）, `.gitignore`, `docs/development*.md` |

### 4.2 新增可观测性埋点

在 `audio.latency` 结构化日志中新增/完善以下字段，便于后续通过导出诊断包一键确认：
- `first audio segment ready`：`bedSyncWaitMs`（首题门控等待耗时，期望 `0 ms`）、`bedPrewarmHit`（`true`/`false`）、`bedPreArmed`（是否命中 SoLoud 预上传）；
- `noise bed ready`：`bedStage`（`full` / `fast_intro` / `upgraded`）、`workerPersistent`（是否复用长驻 Worker）、`bedUploadMs`（投喂 SoLoud 耗时）；
- `audio warm-up finished`：`stage`（`idle_primary` / `idle_secondary` / `run_catchup`）、`throttled`（是否在播放期间触发过退避）。

### 4.3 量化验收指标

| 指标 | 现状（Web 默认本地） | 现状（Web 仅开 COOP/COEP） | 现状（Web 生产估算） | 方案落地后（生产 & 本地开发） |
| --- | --- | --- | --- | --- |
| 首题题目音频是否卡顿 | **严重卡顿**（`st` 后端被主线程饿死） | 流畅（`mt`） | 流畅（`mt`） | **零卡顿**（默认 `mt`，且 `st` 兜底亦不掉帧） |
| 首题开声延迟（待机 ≥ 1 s 点 RUN） | ~219 ms（含 146 ms 构造阻塞） | ~198 ms（含 146 ms 构造阻塞） | ~60–80 ms | **`≤ 60 ms`** |
| **底噪相对首题的出场时差** | **晚 2.1–2.4 s**（首题播完后） | **晚 1.80 s**（首题播完后） | **晚 400–1,200 ms** | **`0 ms`（命中预热 `< 1 ms` 同帧起播）**<br>切难度秒点冷未命中 **`≤ 200 ms` 且与首题同步** |
| 点 RUN 后主线程同步阻塞 | ~146 ms | ~146 ms | `< 15 ms` | **`< 10 ms`** |
| 点 RUN 后并发语音预热冲击 | 148 片 / 2,001 ms | 148 片 / 1,633 ms | 148 片（待机未预热） | **0 片（待机已完成）**；秒点则播放期自动降流 |
| 首局 `Common/*.mp3` 冷加载 | 每次 8–86 ms 毛刺 | 每次 8–86 ms 毛刺 | 首次未命中缓存 | **`0 ms`（随阶段 1/2 预热就绪）** |

### 4.4 测试与验收清单

1. **自动化单元测试**：
   - `ssb_baseband_sim` & `ssb_passband`：校验预置静态标定常量与实时标定结果的误差 `< 1e-6`；校验 `renderLoopPcmAsync` 时间预算切片版与同步 `renderLoopPcm` 输出字节逐一相等（`Uint8List` 完全一致）。
   - `noise_bed_prewarmer`：覆盖 4 种种子模式（随机认领、锁音种、一次性种子、挂起复盘）的命中与消费行为，以及切难度/切模式/快速启停下的过期淘汰与资源释放。
   - `audio_player`：覆盖首题有界同步门控（命中 `0 ms` 放行、慢路径等待、超时兜底不阻塞首题）、本台语音零等待、以及渐进式两段底噪交叉淡入升级期间恰逢 `isMyAudio` / `pause` / `stopPlay` 的竞态测试。
   - `audio_loader`：覆盖 `Common/*.mp3` 纳入 `warmUp`（含无 manifest 回退）、以及 `isPlaying() == true` 时的降流退避行为。
2. **浏览器真机验收**：
   - 使用新本地开发入口启动 Chrome，导出诊断包确认：`backend="mt"`、`cross_origin_isolated=true`、`worker=true`、`workerPersistent=true`、`bedPrewarmHit=true`、`bedSyncWaitMs=0`、`bedStage="full"`，且 `first audio segment ready` 与 `noise bed ready` 时间戳差值 `< 5 ms`；
   - 运行 `dart run tool/web/builder/bin/build_web.dart` 静态托管实测首启、首次引导弹窗填写后立即点击「开始训练」、切难度秒点 RUN、以及故意关闭隔离头（`st` + `worker=false`）的降级兜底表现，确认全场景听感流畅且底噪与首题同步出场。
