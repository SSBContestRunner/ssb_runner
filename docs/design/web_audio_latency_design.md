# Web 端题目音频播放延迟：根因分析与性能调优技术方案

> 状态：已实施（P0 / P1 / P2 代码完成，已通过静态分析与测试，待真实网络/浏览器性能验收）
> 分支：`perf/web-audio-latency`（基于 `main@1cca33b`）
> 日期：2026-12-06
> 证据：`debug/ssb-runner-diagnostics-20261206-092654/diagnostic-summary.txt`、`debug/ssb-runner-diagnostics-20261206-092654/logs/latest.log`
> 关联文档：[`web_static_deployment_design.md`](web_static_deployment_design.md)、[`noise_bed_character_fix_design.md`](noise_bed_character_fix_design.md)、[`audio_realism_design.md`](audio_realism_design.md)、[`pileup_ambient_separation_design.md`](pileup_ambient_separation_design.md)

---

## 0. 结论摘要

| # | 议题 | 结论 |
|---|---|---|
| 1 | 对“Web 语音合成慢”直觉的验证 | **部分反直觉**：题目语音的拼接、4 台高级 Pile-up 混音、频偏、EQ、QSB、8 阶椭圆 IF 滤波与 SoLoud 入队在 Web（`dart2js`）稳态仅耗时 **`33–47 ms`**（单台回传 **`14–23 ms`**），不是“滞后 1–3 秒”的主因；但 **30 秒复基带底噪合成**在点击 RUN 时于主线程同步执行，固定阻塞 **`~410 ms`**（弱机可达 `1s+`），确属合成瓶颈。 |
| 2 | 根因一（主因，`400–2,550 ms`） | **Web 语音资产加载流水线五重缺陷**：逐字符串行 `await` HTTP 瀑布 + `warmUp` 仅覆盖 `Global,US` 且串行耗 41.3s（含 17 次/口音必败 404 与回退绕过缓存）+ `mixed` 重播反复击穿冷目录 + `_pcmCache` 仅 256 且为 FIFO 无去重 + `QsoEnd` 浪费 `TU_QRZ` 1.4s 窗口 + `sw.js` 缓存命中阻塞写盘。 |
| 3 | 根因二（次主因，`~410 ms` 固定冻屏） | `ContestManager.startContest()` → `AudioPlayer.setTrainingProfile()` 在主线程同步调用 `SsbChannelSession.bedPcm()`，每局重复跑 23 万采样常量级校准 + 73.3 万采样 30 秒全层干扰渲染（`dart2js` 下约 405–415 ms），且 `processIncoming()` 并不依赖 `bedPcm()`。 |
| 4 | 推荐技术方案（P0 → P1 → P2） | **P0**：底噪异步化 + 校准常量缓存 + Web Worker 卸载 + DB 写头非阻塞；资产加载全链路并行化 + `AssetManifest` 零 404 + in-flight 去重 + 640 真 LRU + `sw.js` 零写盘命中。<br>**P1**：构建期按口音生成单文件二进制 Voice Pack（全库仅 **1.74 MB**，单口音 **209–434 KB**）+ 待机空闲期静默预热；`QsoEnd` 利用 `TU_QRZ` 窗口前瞻预取下一题 + 同轮重播读音锁定。<br>**P2**：补齐分阶段延迟埋点、底噪热点三角函数/谐波优化与 SoLoud Web `stop()` 打断观察。 |
| 5 | 预期收益 | 点击 RUN 主线程冻屏从 `~410 ms` 降至 **`< 10 ms`**；首题出声总延迟从 **`~2,900–3,100 ms`** 降至 **`< 80 ms`**（冷访待机就绪）/ **`< 50 ms`**（热态）；切题静默间隙从 `422–1,372 ms` 降至 **`< 20 ms`**；语音预热从 `41.3 s` 降至 **`< 1 s`**。 |
| 6 | 不改范围 | 不改竞赛状态机转移规则、不改评分与复盘事件日志格式、不改 8 阶椭圆 IF 与 SNR 声学标定模型、不改桌面端 MP3 资源格式。 |

---

## 1. 问题与根因分析

### 1.1 日志实测基线与时间线

诊断包采集环境：`ssb_runner 0.3.0+300009`，`runtime=web`，`channel=nightly`，`commit=1cca33b`（`dart2js` 编译产物 `main.b52e7153.js`），macOS Chrome 158，10 核 CPU，`cross_origin_isolated=true`，SoLoud `mt`（`AudioWorklet` + `SharedArrayBuffer`），测试模式为 `CQ-WPX / pileup / advanced / phonicType=mixed / incomingAccent=auto`。

#### A. 启动一次 Run → 首题出声的完整拆分

在 [`AudioPlayer._logSegmentTiming`](../../lib/audio/audio_player.dart#L447-L463) 中，`_playStartedAt` 记录于 `startPlay()` 内部（位于 `setTrainingProfile()` 之后），因此日志的 `sinceStartMs` 漏算了 `Training started` 到 `startPlay()` 之间的阻塞时间。结合时间戳可精确还原全链路：

| 阶段 | Run 1（冷缓存，`27a1e433`） | Run 2（`Global,US` 已预热且开 `verbose`，`2c1ec069`） | 实际执行内容 |
|---|---:|---:|---|
| 1. `Training started` → `startPlay()` | `05.202` → `05.639` (**437 ms**) | `22.226` → `22.656` (**430 ms**) | OPFS SQLite 写入 `run-start`（实测同类写操作约 `15–25 ms`）+ **主线程同步合成 30s 底噪（约 `405–415 ms`）** |
| 2. `startPlay()` → `Answer served` / `running` | `05.639` → `05.669` (**30 ms**) | `22.656` → `22.670` (**14 ms**) | 1.44 MB `pcm16ToWav` 拷贝 + 触发 `loadMem` + `warmUp` 路径扫描 + 首题生成 |
| 3. `Answer served` → `pile-up mix` | （未开 `verbose`） | `22.670` → `25.217` (**2,547 ms**) | **100% 耗在 `loadCallsignPieces` 网络拉取 + `decodeAudioData`**，未执行任何混音或 DSP |
| 4. `pile-up mix` → `first audio segment ready` | `05.669` → `08.096`（阶段 3+4 合计 **2,427 ms**） | `25.217` → `25.297` (**80 ms**) | 4 路语音 DSP + `mixPileup` + 8 阶椭圆 IF 滤波 + SoLoud 入队 |
| **用户感知总延迟（点击 → 首声）** | **2,894 ms** | **3,071 ms** | 其中日志 `sinceStartMs` 仅上报 `2,457 / 2,641 ms` |

#### B. Run 2 全程每轮「加载+解码」vs「DSP+混音+SoLoud」实测对比

| 日志行号 | 触发场景（呼号 / 口音） | 触发 → `pile-up mix`（加载+解码） | `pile-up mix` → `ready/gap`（DSP+混音+SoLoud） | 备注 |
|---|---|---:|---:|---|
| L351–354 | Q1 首播 (`US,UK,JP,IN`) | **2,547 ms** | 80 ms | 首个 6 字符冷呼号 `DL1JML` (`UK`) 串行 6 次 RTT |
| L367–369 | Q1 F5 重播 #1 (`US,UK,JP,IN`) | **981 ms** | 69 ms | `mixed` 重新随机抽到未缓存目录（~2 次 RTT） |
| L384–386 | Q1 F5 重播 #2 (`US,UK,JP,IN`) | **462 ms** | 52 ms | 同上（~1 次 RTT） |
| L438–440 | Q2 首播 (`US,UK,IN,JP`) | **1,372 ms** | 42 ms | `TU_QRZ` 播完才开始加载（~3 次 RTT） |
| L449–454 | Q2 AGN 重播 (`US,UK,IN,JP`) | **1,007 ms** | 33 ms | 含 AGN 播放及随机冷目录拉取 |
| L515–517 | Q3 首播 (`US,IN,UK,JP`) | **790 ms** | 40 ms | `TU_QRZ` 播完才开始加载 |
| L582–584 | Q4 首播 (`IN,US,UK,JP`) | **422 ms** | 45 ms | ~1 次 RTT |
| L629–631 | Q5 首播 (`IN,US,UK,JP`) | **860 ms** | 47 ms | ~2 次 RTT |
| L643–645 | Q5 F5 重播 (`IN,US,UK,JP`) | **405 ms** | 38 ms | ~1 次 RTT |
| L696–698 | Q6 首播 (`IN,US,UK,JP`) | **1,268 ms** | 38 ms | ~3 次 RTT |
| L415–416, L493–494, L560–561 | 单台回传（`US`，全命中缓存） | **0 ms** | **14–23 ms** | 证明单台 DSP 极快 |
| L599–602, L675–678 | 单台回传（`UK`，未命中缓存） | **~420–560 ms** | ~20 ms | `UK` 未预热导致单台回传同样卡顿 |
| L362–363, L407–409, L428–430 等 | 本台音频（`Global`，命中缓存） | **0 ms** | **0–6 ms** | 证明 `SoLoud.setBufferStream` + `play()` 仅 ~1 ms |

```mermaid
sequenceDiagram
    participant U as 用户点击 RUN
    participant M as JS 主线程 (ContestManager / AudioPlayer)
    participant DB as drift_worker (OPFS)
    participant Net as 网络 / SW (nightly.ssbrunner.com, RTT≈425ms)
    participant SL as SoLoud AudioWorklet

    U->>M: 点击 Start Training (t = 0 ms)
    M->>DB: await _persistRunStartHeader()
    DB-->>M: 完成 (t ≈ 20 ms)
    Note over M: setTrainingProfile() 同步执行 SsbBasebandSimulator<br/>23万采样校准 + 73.3万采样 30s 复基带渲染<br/>主线程硬冻结 ~410 ms!
    M->>SL: startPlay() + 异步 loadMem(1.44MB WAV) (t ≈ 430 ms)
    M->>M: 生成 Q1 + 触发串行 warmUp(Global, US) (t ≈ 444 ms)
    rect rgb(255, 240, 240)
        Note over M,Net: loadCallsignPieces 内部 for-await 逐字符串行拉取<br/>UK/JP/IN 未预热，6 字符呼号串行 6 × 425 ms = 2,547 ms!
        M->>Net: GET char[0] → await → GET char[1] → ... → GET char[5]
        Net-->>M: 全部 MP3 返回并 decodeAudioData (t ≈ 2,991 ms)
    end
    M->>M: 4 台 DSP + mixPileup + 8阶椭圆 IF 滤波 (仅 38–80 ms)
    M->>SL: setBufferStream + play() (t ≈ 3,071 ms，终于出声)
```

---

### 1.2 根因一：Web 语音资产加载流水线的五重叠加缺陷

1. **逐字符串行 `await` 瀑布**
   - [`lib/audio/audio_loader.dart#L154-L174`](../../lib/audio/audio_loader.dart#L154-L174) 中 `loadCallsignPieces` 使用 `for (final char in callsign.characters) { pieces.add(await loadAssetsPcmData(audioPath)); }`。即使 4 个呼号外层包了 `Future.wait`，关键路径仍是最长呼号的串行链（6 字符 × ~425 ms RTT ≈ 2,550 ms）。
   - [`lib/contest_run/new/contest_state_change_handler.dart#L436-L493`](../../lib/contest_run/new/contest_state_change_handler.dart#L436-L493) 中 `PlayExchange`、`PlayCallExchange`、`PlaySearchAndPounce`，以及 `QsoEnd`、`HeAskForExchange`、[`QsoVoiceReplayService.compose`](../../lib/audio/qso_voice_replay_service.dart#L51-L65) 均存在同款串行 `await`。

2. **预热范围残缺、触发过晚、且自身串行并发出大量 404**
   - **仅预热 2 个口音且启动后才开始**：[`lib/contest_run/new/contest_manager.dart#L369-L379`](../../lib/contest_run/new/contest_manager.dart#L369-L379) 在 `auto` 模式下仅传 `['Global', 'US']`，且在点击 RUN 后才启动；Pile-up 轮换的 `UK / JP / IN / RU` 从未预热。
   - **串行循环耗时 41.3 秒**：[`lib/audio/audio_loader.dart#L274-L286`](../../lib/audio/audio_loader.dart#L274-L286) 逐个 `await loadAssetsPcmData(path)`，日志 L247 实测 126 个片段耗 `41,320 ms`。
   - **每口音 17 次无效 404 + 回退绕过缓存**：[`lib/audio/audio_loader.dart#L319-L324`](../../lib/audio/audio_loader.dart#L319-L324) 在 `mixed` 模式下无差别预热全部 26 个字母的 `Alphabet/*.mp3`，但 `assets/voice/<accent>/Alphabet/` 实际仅 9 个字母（且 `RU` 含 `A` 不含 `H`，与硬编码的 `_alphabetPhonicLetters` 存在偏差，引发 L291 运行时 `RU/Alphabet/H.mp3` 404）。`web/sw.js` 不缓存 404 响应；[`lib/audio/payload_to_audio.dart#L83-L125`](../../lib/audio/payload_to_audio.dart#L83-L125) 回退加载 `ICAO/*.mp3` 时直接调 `rootBundle.load`，绕过 `_pcmCache`，导致重复网络拉取、重复解码，并以无效 `Alphabet` 路径白占 17 个缓存槽。

3. **`mixed` 模式重播反复击穿冷缓存 + `_pcmCache` 容量过小且为 FIFO**
   - 同一呼号 F5/AGN 重播时，`_charToPhonicDir` 重新抽签，命中未拉取的 `Location` 或 `Alphabet` 文件即触发 1–2 个网络 RTT（实测 `405–981 ms`）。
   - 实测整个 `assets/voice/` 6 个口音共 **559 个 MP3**，总压缩体积仅 **1.74 MB**（`1,824,008 B`，40 kbps CBR，总时长约 365 s；全量解码为 24 kHz mono PCM16 仅约 **17.5 MB**）。而 [`lib/audio/payload_to_audio.dart#L63-L74`](../../lib/audio/payload_to_audio.dart#L63-L74) 将 `_maxCachedClips` 限制在 `256` 且采用 FIFO 驱逐（`_pcmCache.remove(_pcmCache.keys.first)`，命中不刷新）、缺少并发请求去重（in-flight dedup），在多口音 + `mixed` 场景下反复驱逐高频片段。

4. **切题时白白浪费 `TU_QRZ` ~1.4 秒窗口**
   - [`lib/contest_run/new/contest_state_change_handler.dart#L885-L903`](../../lib/contest_run/new/contest_state_change_handler.dart#L885-L903) 在 `QsoEnd` 已生成下一题 `contestAnswer`，但先 `await _waitAudioNotPlaying()` 等待 `TU_QRZ.mp3`（约 1.38 s）完全播完，才 `transition(NextCall(...))` 开始加载和混音下一题。

5. **Service Worker 命中缓存仍同步写盘**
   - [`web/sw.js#L148-L170`](../../web/sw.js#L148-L170) 的 `cacheFirst` 每次命中语音缓存都同步 `await cache.delete(...)` + `await cache.put(...)` 做伪 LRU，把读缓存变成两次阻塞式磁盘写操作；全库仅 559 个文件，永远触不到 `MAX_RUNTIME_ENTRIES = 700` 上限。

---

### 1.3 根因二：点击 RUN 时在 JS 主线程同步合成 30 秒 SSB 复基带底噪

[`lib/contest_run/new/contest_manager.dart#L354-L362`](../../lib/contest_run/new/contest_manager.dart#L354-L362) → [`lib/audio/audio_player.dart#L93-L98`](../../lib/audio/audio_player.dart#L93-L98) 在构造 `ContestRunningManager` 前同步调用 `SsbChannelSession.bedPcm()` 与 `resolvedBedVolume()`（[`QsoVoiceReplayService.prepare`](../../lib/audio/qso_voice_replay_service.dart#L69-L83) 同理）：

1. **重复执行 23 万采样常量级校准**：
   - [`SsbNoiseShaper._calibrate()`](../../lib/audio/ssb_passband.dart#L225-L243)：固定种子 `0x5D5B`，每次新建跑 **26,048 采样** 8 阶椭圆 SOS；
   - [`SsbBasebandSimulator._measureSfericBeta()`](../../lib/audio/ssb_baseband_sim.dart#L496-L522)（6 s = **144,000 采样**）与 [`_measureVoiceBeta()`](../../lib/audio/ssb_baseband_sim.dart#L524-L557)（2.5 s = **60,000 采样**，含 32 谐波语音合成 + 3 共振峰 + 8 阶椭圆 SOS）在每次新建模拟器时重跑。
2. **主线程同步渲染 30.55 秒（733,200 采样）**：
   - `advanced` 模式下同时启用两路 32 谐波 `_VoiceSynthSource`（约 4,700 万次内层循环）、`_HeterodyneSource`（每采样 3 次 `sin/cos`，约 220 万次）、`_RttyQrmSource`（每采样 `cos`，约 73 万次）、8 阶椭圆 SOS（586 万次二阶节）、look-ahead 峰值限制器，再叠加 72 万采样 `pcmRms()`。
   - 在 `dart2js` 下执行耗时约 `405–415 ms`（M 系列 Mac），普通电脑可达 `800–1,500 ms`。
3. **无必要阻塞**：入站题目语音处理 `processIncoming()` 完全不依赖 `bedPcm()`，同步等待 30s 底噪渲染既冻住点击反馈，又把首题加载延后了 ~410 ms。

---

### 1.4 次要因素与可观测性盲区

- **DB 启动写头串行阻塞**：[`ContestManager.startContest`](../../lib/contest_run/new/contest_manager.dart#L339) 中 `await _persistRunStartHeader(...)` 位于音频与首题之前（约 `15–40 ms`）。
- **延迟埋点缺口**：`_playStartedAt` 在 `startPlay()` 设置，遗漏了 `startContest()` 前半段的 ~430 ms，且缺少分阶段耗时拆解。
- **SoLoud Web `stop()` 偶发 300 ms 告警**：日志 L395（`303 ms`）、L707（`286 ms`）出现 `[flutter_soloud.SoLoud | SEVERE] stop() takes too much time`，发生在打断正在播放的 `BufferingType.released` 流时（F5 / Esc / Stop）。

---

## 2. 推荐技术方案

按照 **P0（止血与去阻塞）→ P1（零网络等待与切题无缝）→ P2（可观测性与长尾微调）** 三阶段推进。

### 2.1 P0-1：底噪异步化 + 校准常量缓存 + Web Worker 卸载

#### 1) 静态缓存常量校准值（原生与 Web 共益）
- [`lib/audio/ssb_passband.dart`](../../lib/audio/ssb_passband.dart)：为 `SsbNoiseShaper._calibrate()` 增加按 `'$sampleRate|${lowHz.toStringAsFixed(2)}|${highHz.toStringAsFixed(2)}'` 索引的静态缓存表 `_noiseShaperGainCache`（与 `_sosCache`、`_noiseGainCache` 风格一致）。
- [`lib/audio/ssb_baseband_sim.dart`](../../lib/audio/ssb_baseband_sim.dart)：
  - `_measureSfericBeta()` 使用与会话 `seed` 无关的固定标定种子（如 `0x6F11`），并按 `'$fs|$lowHz|$highHz|$qrnRate|$qrnTauFast|$qrnTauSlow|$qrnSlowWeight|$qrnSigma'` 静态缓存；
  - `_measureVoiceBeta()` 使用固定标定种子（如 `0x8D41`），按 `'$fs|$lowHz|$highHz'` 静态缓存。
  - **收益**：除首次使用某难度外，省去 23 万采样校准计算（约降 20–25% 合成耗时）。

#### 2) 解耦 `setTrainingProfile()` 与 `bedPcm()`，首题零等待启动
- [`lib/audio/audio_player.dart`](../../lib/audio/audio_player.dart)：
  - `setTrainingProfile(profile)` 不再同步调用 `bedPcm()` 和 `resolvedBedVolume()`；仅同步构造轻量 `SsbChannelSession`（校准命中缓存后 `< 1 ms`），将 `_noiseBedPcm = null`、`_bedVolume = 0`。
  - `_startNoiseBed()` 变为异步流水线：
    1. 递增 `_bedBuildGeneration`（防止切难度/停播竞态）；
    2. 异步调用 `BedRenderer.render(profile, simConfig, bedDuration)` 获取 `(pcm, resolvedVolume)`；
    3. 校验 `generation == _bedBuildGeneration && !_stopped && _trainingProfile == profile`；
    4. 若当前正在播放本台语音（`isMePlaying()`），以 `volume: 0.0` 启动底噪（避免在发射期间串出底噪），否则以 `volume: 0.0` 启动后通过 `fadeNoiseBedVolume(_bedVolume, Duration(milliseconds: 150))` 平滑淡入，完全避免突兀跳变；
    5. 若生成期间进入暂停态（`_paused == true`），启动后立即 `setNoiseBedPaused(true)`。
- [`lib/audio/qso_voice_replay_service.dart`](../../lib/audio/qso_voice_replay_service.dart)：自动继承非阻塞 `setTrainingProfile()`，回放弹窗打开不再卡顿。

#### 3) Web 端将 30 秒底噪渲染卸载到独立 Web Worker
- 新增平台抽象 `lib/platform/audio/noise_bed_renderer.dart`（conditional export `native` / `web`）：
  - **Native**：通过现有 `workerManager.execute(...)` 在后台 Isolate 执行 `SsbBasebandSimulator(config).renderLoopPcm(duration)` 与 `pcmRms`（同时消除桌面端启动时的 ~150 ms 主 Isolate 抖动）。
  - **Web**：使用独立 Web Worker（`web/noise_bed_worker.js` 或由 `dart compile js` 从纯 Dart 入口 `tool/web/noise_bed_worker_entry.dart` 编译出的 content-hashed `noise_bed_worker.<hash>.js`，与 `drift_worker.<hash>.js` 同构并纳入 `tool/web/builder/bin/build_web.dart` 与 `SHELL` 预缓存）：
    - 复用同一份纯 Dart `SsbBasebandSimulator` 与 `SsbEllipticIfFilter` 代码，保证 Web/Native **逐样本比特级一致**，零双份维护成本；
    - 主线程 `postMessage(simConfigJson)`，Worker 返回 `{ pcm: ArrayBuffer, rms: number }`，并通过 `Transferable` 零拷贝移交 1.44 MB 缓冲区；
    - 若 Worker 加载失败或不可用，优雅降级为按 1 秒分片异步让出事件循环的主线程渲染。

#### 4) `_persistRunStartHeader` 脱离启动关键路径
- [`lib/contest_run/new/contest_manager.dart`](../../lib/contest_run/new/contest_manager.dart)：`startContest()` 中将 `_persistRunStartHeader(...)` 改为 `Future<void>? _pendingRunStartWrite = _persistRunStartHeader(...)`，不 `await` 阻塞音频启动；在 `_persistEventLog()` 与 `stopContest()` 写库前 `await _pendingRunStartWrite`，严格维持事件日志先后顺序。

---

### 2.2 P0-2：全链路并发加载 + 零 404 + 请求去重 + 真 LRU + SW 零写盘命中

#### 1) 全链路并行拉取（保持 `SessionRandom` 确定性）
- [`lib/audio/audio_loader.dart`](../../lib/audio/audio_loader.dart)：
  - `loadCallsignPieces` 先**同步**算出所有字符的 `dirs` 与 `audioPaths`，再用 `Future.wait(audioPaths.map(loadAssetsPcmData))` 并发加载，按原顺序返回 `pieces`；
  - `loadCallsignWithDirs` 同理改为 `Future.wait` 并发加载后按序拼接；
  - `PlayPileup`（[`contest_state_change_handler.dart`](../../lib/contest_run/new/contest_state_change_handler.dart#L526-L535)）中，4 个电台改为先同步解析各自的 `dirs`（固定按 `index = 0..n-1` 顺序消耗 `SessionRandom._phonic`），再一次性并发加载所有片段。
- [`lib/contest_run/new/contest_state_change_handler.dart`](../../lib/contest_run/new/contest_state_change_handler.dart)：`PlayExchange`、`PlayCallExchange`、`PlaySearchAndPounce`、`QsoEnd`、`HeAskForExchange`、`ContestOperationEventHandler.obtainMyCqAudioData` / `obtainHisCallAndMyExchange` 以及 `QsoVoiceReplayService.compose` 内多个独立 `loadAudio` 调用均改为 `Future.wait`。

#### 2) 基于 `AssetManifest` 的零 404 路径解析
- 在 [`lib/audio/payload_to_audio.dart`](../../lib/audio/payload_to_audio.dart) 引入可用语音资源索引 `_availableVoiceAssets`（通过 `AssetManifest.loadFromAssetBundle(rootBundle)` 懒加载一次并缓存，测试环境若无 manifest 则优雅降级为现有 try/catch）：
  - 在发起 `rootBundle.load` 之前，直接判定 `'assets/voice/$filePath'` 是否存在；不存在则直接改写为 `_fallbackAssetPath(filePath)`（`canonicalPath`），**彻底杜绝 404 HTTP 请求、错误栈日志与重复缓存**；
  - [`AudioLoader._warmUpDirs`](../../lib/audio/audio_loader.dart#L304-L325) 在 `PhonicType.mixed` 下仅对实际存在于 `Alphabet/` 的字母（或通过 manifest 过滤后的路径）生成预热任务，直接消除每口音 17 个无效请求；
  - 同步校准 `RU/Alphabet/`（含 `A` 不含 `H`）与 `_alphabetPhonicLetters` 的可用性判断：直接以 manifest（若未加载则回退静态表）判定某口音下某字母是否支持 `Alphabet`。

#### 3) 请求去重 + 640 容量真 LRU
- [`lib/audio/payload_to_audio.dart`](../../lib/audio/payload_to_audio.dart)：
  - 以 `canonicalPath`（已完成缺失资源回退映射的真实路径）作为缓存与去重键；
  - 新增 `final Map<String, Future<Uint8List>> _inFlight = {};`，同一 `canonicalPath` 并发请求共享同一个 `Future`，完成后在 `finally` 移除；
  - `_maxCachedClips` 从 `256` 提升至 **`640`**（全库 559 个片段可 100% 常驻内存，总解码内存约 **17.5 MB**），命中 `_pcmCache` 时执行 `remove` + 重插实现真 LRU。

#### 4) 修复 `web/sw.js` 缓存命中写盘阻塞
- [`web/sw.js#L148-L170`](../../web/sw.js#L148-L170)：
  - 语音资产路由（`/assets/assets/voice/` 及新增 `/assets/voice_packs/`）命中 `RUNTIME_CACHE` 后**立即 `return cached`**，移除同步 `await cache.delete` + `await cache.put`；
  - 仅在缓存未命中并写入新条目后，通过 `event.waitUntil(trimCache(...))` 在响应返回后异步裁剪，不阻塞响应流。

---

### 2.3 P1-1（推荐核心方案）：Web 构建期按口音单文件 Voice Pack + 待机期静默预热

实测全量语音库 559 个 MP3 仅 **1.74 MB**：

| 口音目录 | 文件数 | MP3 总大小 | 解码后 PCM16 估算 |
|---|---:|---:|---:|
| `Global` | 65 | 209.4 KB | ~2.0 MB |
| `US` | 99 | 248.4 KB | ~2.4 MB |
| `JP` | 99 | 284.8 KB | ~2.7 MB |
| `IN` | 99 | 288.9 KB | ~2.8 MB |
| `RU` | 98 | 316.0 KB | ~3.0 MB |
| `UK` | 99 | 433.7 KB | ~4.2 MB |
| **合计** | **559** | **1.74 MB** | **~17.1 MB** |

把 1.74 MB 拆成 559 个 ~3 KB 碎文件，在跨区高 RTT 场景下代价极高。推荐在 Web 构建期将其按口音聚合为 **6 个内容哈希单文件二进制包**：

#### 1) 构建产物与二进制格式（极简、零外部解压依赖）
在 [`tool/web/builder/bin/build_web.dart`](../../tool/web/builder/bin/build_web.dart) 中新增 `_buildVoicePacks(out)` 步骤：
- 为每个口音目录生成一个内容哈希文件：`assets/voice_packs/<accent>.<sha8>.bin`（如 `US.a1b2c3d4.bin`，248 KB）；
- 生成索引清单：`assets/voice_packs/manifest.json`（约 15 KB，gzip 后 ~3 KB）：
  ```json
  {
    "version": 1,
    "packs": {
      "Global": {
        "file": "Global.<sha8>.bin",
        "size": 214426,
        "entries": {
          "Common/CQ.mp3": [0, 3420],
          "ICAO/A.mp3": [3420, 2980]
        }
      }
    }
  }
  ```
- `.bin` 文件本身仅为各 MP3 原始字节顺序拼接，不做二次压缩（MP3 已压缩，零解压 CPU 与内存膨胀）；客户端 `fetch` 一次即可拿到整个口音的所有原始 MP3 切片（`Uint8List.sublistView(packBytes, offset, offset + length)`），且 `manifest.json` 天然就是最权威的存在性表（零 404）。

#### 2) 缓存与托管策略（贴合现有部署约束）
- **保持首屏零负担**：遵循 [`tool/web/builder/bin/build_web.dart#L604-L606`](../../tool/web/builder/bin/build_web.dart#L604-L606) 既有约束，**不把 Voice Pack 放进 `SHELL` 预缓存**，不影响首屏加载与 SW 安装速度；
- [`web/_headers`](../../web/_headers)：
  - `/assets/voice_packs/manifest.json` → `Cache-Control: public, max-age=0, must-revalidate`；
  - `/assets/voice_packs/*.bin` → `Cache-Control: public, max-age=31536000, immutable`（内容哈希强缓存）；
- [`web/sw.js`](../../web/sw.js)：
  - `manifest.json` 走 `networkFirst`（或随 `SHELL` 随版本更新）；
  - `/assets/voice_packs/*.bin` 走无阻塞 `cacheFirst`（入 `RUNTIME_CACHE`，更新版本时自动清理旧 hash 包）；
- **开发态无感兼容**：当 `flutter run -d chrome` 未执行 `build_web.dart`（`manifest.json` 404）时，Web 语音加载器自动静默回退到并发 `rootBundle.load`，开发体验不受影响；生产构建则可选保留或移除 `assets/assets/voice/*.mp3`（保留仅增 1.74 MB 部署体积，且提供双保险兜底；确认稳定后可按需裁剪以减少 Cloudflare 上传文件数 559 → 7）。

#### 3) 待机期静默预热 + 分级并发解码
- **时机前移到待机空闲期**：在 [`lib/ui/main_app/main_app.dart#L371`](../../lib/ui/main_app/main_app.dart#L371) 的 `_scheduleDeferredUiPrefetch()`（`application ready` 后 `Priority.idle`）中触发语音包静默预拉取：
  1. 先并发拉取 `Global` 与当前目标口音（`auto` 时为 `US`）的 `.bin` 包（2 个 HTTP 请求，约 457 KB，**1 个 RTT** 完成）；
  2. 随后在空闲期并发拉取剩余 4 个口音包（`UK / JP / IN / RU`，共 1.3 MB，**1 个 RTT** 全部落地浏览器内存 + SW Cache）；
  3. **网络拉取与音频解码解耦**：`.bin` 拉回内存后，所有 MP3 原始字节已 0 RTT 可用；高频片段（`Global` + 默认口音，或待机空闲时间片）逐步通过 `OfflineAudioContext.decodeAudioData` 解码入 `_pcmCache`（每片 ~2–5 ms）；即便点击 RUN 时某片尚未解码，内存切片实时解码也仅需 ~3–5 ms，彻底摆脱网络 RTT。
- **并发 `warmUp` 兜底**：保留并改造 `AudioLoader.warmUp()` 为有界并发池（Web 并发度 6–8，Native 并发度 4 匹配固定 Isolate 池），在 `auto` + Pile-up 模式下覆盖全部 6 个口音；若用户在待机预热完成前秒点 RUN，直接复用 in-flight 的 Pack `Future`，不会重复下载。

---

### 2.4 P1-2：切题前瞻预取（Lookahead Prefetch）与同轮读音锁定

1. **利用 `TU_QRZ` 1.4 秒空窗预取并预合成下一题**
   - 在 [`lib/contest_run/new/contest_state_change_handler.dart#L885-L903`](../../lib/contest_run/new/contest_state_change_handler.dart#L885-L903) 中，`_generateNextAnswer()` 返回 `contestAnswer` 后、调用 `await _waitAudioNotPlaying()` **之前**：
     - 立即计算 `nextPileupAccents` 并发起下一题音频片段的异步预热（若全口音 Pack 已就绪，甚至可直接预解码并预合成下一题 `Uint8List` 挂到轻量的单槽预备缓存 `_preparedNextAudio`，以 `(callSign, pileupCallsigns, mode)` 校验匹配，并在 `dispose()` / `abandonRound()` 时清空）；
     - 等 `TU_QRZ.mp3` 播完触发 `NextCall` 时直接命中预备结果送入 `AudioPlayer`，切题间隙降至 **`< 20 ms`**。

2. **同轮重播稳定读音（可选但强烈推荐）**
   - 当前在 `WaitingSubmitCall` 状态内按 F5（部分呼号）或 F7（AGN）重播同一组呼号时，会重新随机抽取 `mixed` 拼读目录。
   - **设计建议**：在同一题（同一 `WaitingSubmitCall` 轮次）内，首次播报后锁定各呼号本轮的 `phonicDirs`（由 `WaitingSubmitCall` 状态携带或按轮次 key 缓存，切换下一题即释放）；这样既更符合真实电台通联（同一台站不会每次重呼都随机切换 ICAO / 地名 / 字母读法），又保证 F5/AGN 重播 100% 命中已解码缓存。

---

### 2.5 P2：可观测性补齐、热点微优化与 SoLoud 打断观察

1. **补齐分阶段延迟埋点**
   - 将首音计时起点提前至 `ContestManager.startContest()` 入口，并在 `audio.latency` 日志中新增结构化字段：
     - 启动首音：`totalMs`（从 `startContest` 入口起算）、`dbHeaderMs`、`bedInitMs`（主线程同步部分，应 `< 5 ms`）、`assetFetchMs`、`decodeMs`、`dspMixMs`、`soloudQueueMs`、`cacheHitRate`；
     - 异步底噪就绪：单独打 `noise bed ready` 日志记录 `bedRenderMs`、`worker`（`true`/`false`）、`fadeInMs`；
     - 常规片段播放：拆分 `loadMs`（拉取+解码）与 `dspMs`（混音+滤波+入队），以后看日志一眼分清是网络、解码还是 DSP。

2. **底噪热循环微优化（Worker 内加速 2–3 倍，同时惠及桌面端）**
   - [`lib/audio/ssb_baseband_sim.dart`](../../lib/audio/ssb_baseband_sim.dart)：
     - `_HeterodyneSource` 与 `_RttyQrmSource` 用复数相量递推（类似 `_CwQrmSource` 已有做法）替代每采样调用 `math.cos`/`math.sin`；
     - `_VoiceSynthSource` 根据 `voiceOffsetHz` / `adjOffsetHz` 与 IF 通带范围动态裁剪注定被 8 阶椭圆滤波器衰减 >60 dB 的高频无用谐波（当前固定算满 32 次谐波）。

3. **跟进 `flutter_soloud` Web `stop()` 300 ms 告警**
   - 单独评估升级 `flutter_soloud` 或在 Web 端打断 `BufferingType.released` 流时采用「立即 `setVolume(handle, 0)` 静音 + 后台异步 `stop()`/`disposeSource()`」策略，消除 F5/Esc/Stop 打断时的 300 ms 尾延迟（需先验证新老 voice handle 并发数上限与 `allInstancesFinished` generation 隔离）。

---

## 3. 边界条件、确定性与兼容性约束

| 约束维度 | 风险点 | 防护设计 |
|---|---|---|
| **`SessionRandom` 确定性与复盘** | 并发化 `loadCallsignPieces` 若在 `await` 后消耗 `_phonic`，会受网络完成先后影响而破坏确定性；另外，若同轮 F5/AGN 重播锁定读音，将少消耗一次 `_phonic` 随机数。 | 1. 并发加载前**同步按固定下标顺序**调用 `_charToPhonicDir` 消费 `SessionRandom._phonic`，完全消除异步乱序（比现状更确定）。<br>2. 注意 `SessionRandom` 已将 `_phonic` 独立于 `_callsign` / `_exchange` / `_audio`（[`session_random.dart`](../../lib/training/session_random.dart#L18-L29)），因此同轮锁定读音**不会影响**呼号、流水号和底噪的种子复现；且 QSO 历史回放（`QsoVoiceReplayRequest`）持久化的是实际播出的 `callPhonicDirs`，完全兼容。 |
| **底噪异步就绪与状态机竞态** | 30s 底噪在 Worker 渲染期间，用户可能已经触发 `stopPlay()`、`pause()`、开始本台发射（`isMyAudio`）或切换难度重开一局。 | `AudioPlayer` 维护单调递增 `_bedBuildGeneration`，Worker 返回时校验 `generation` 与当前 `_trainingProfile`；若正在播放 `isMyAudio` 则以 `0.0` 静音启动，等本台播完 `_releaseBed()` 自然淡入；若处于 `_paused` 则立即暂停底噪。 |
| **Pile-up 竞台 SNR 标定** | Pile-up 的 `_bedVolume` 依赖 `pcmRms(bedPcm())`。 | Worker 在返回 `pcm` 时一并算好并返回 `rms`（主线程零扫描），异步拿到后计算 `resolvedBedVolume` 再启动底噪；题目语音自身电平由 `stationPcm` 的 `referenceSpeechRms * headroom` 独立控制，不受底噪延迟启动影响。 |
| **Web Worker 与 COOP/COEP 策略** | 页面开启了 `COOP: same-origin` + `COEP: require-corp`（[`web/_headers`](../../web/_headers)）。 | `noise_bed_worker.<hash>.js` 同源托管并由 `/*` 规则继承 COOP/COEP 头，无需额外跨域配置；若受浏览器策略限制初始化失败，自动降级为分片异步主线程渲染。 |
| **Safari / 非隔离环境 / 开发态** | `flutter run -d chrome` 不走 `build_web.dart`，没有 `assets/voice_packs/manifest.json`；桌面端不使用 Voice Pack。 | 平台抽象层仅在 Web 且检测到 `manifest.json` 时启用 Voice Pack，其余场景无缝回退并发 `rootBundle.load`，零破坏桌面端与本地调试流。 |
| **内存占用** | Web 端同时缓存 6 个压缩 Pack（1.74 MB）+ 最多 640 条解码 PCM（~17.5 MB）+ 1 个 30s 底噪（1.44 MB）。 | 合计常驻内存仅约 **~21 MB**，对桌面 Chromium 浏览器完全安全；且 `AudioPlayer.stopPlay()` 停止会话后释放 1.44 MB 底噪缓冲。 |

---

## 4. 实施路线与验收标准

### 4.1 分阶段实施拆分

| 阶段 | 交付内容 | 涉及核心文件 |
|---|---|---|
| **PR 1（P0）** | 校准常量缓存 + `AudioPlayer` 底噪异步淡入 + Web Worker 底噪渲染（及 Native Isolate 卸载）+ `_persistRunStartHeader` 非阻塞保序；全链路 `Future.wait` 并发加载 + `AssetManifest` 零 404 + in-flight 去重 + 640 真 LRU + `web/sw.js` 零写盘命中。 | `lib/audio/ssb_passband.dart`, `lib/audio/ssb_baseband_sim.dart`, `lib/audio/channel_sim/app_integration.dart`, `lib/audio/audio_player.dart`, `lib/platform/audio/noise_bed_renderer*.dart`, `lib/contest_run/new/contest_manager.dart`, `lib/audio/audio_loader.dart`, `lib/audio/payload_to_audio.dart`, `lib/contest_run/new/contest_state_change_handler.dart`, `lib/audio/qso_voice_replay_service.dart`, `web/sw.js`, `tool/web/builder/bin/build_web.dart` |
| **PR 2（P1）** | 构建期按口音单文件 Voice Pack + Web Pack 加载器 + 待机空闲期静默预热；`QsoEnd` 切题前瞻预取 + 同轮重播读音锁定。 | `tool/web/builder/bin/build_web.dart`, `web/_headers`, `web/sw.js`, `lib/platform/audio/voice_pack*.dart`, `lib/audio/payload_to_audio.dart`, `lib/audio/audio_loader.dart`, `lib/ui/main_app/main_app.dart`, `lib/contest_run/new/contest_state_change_handler.dart` |
| **PR 3（P2）** | 分阶段延迟埋点（`audio.latency` 结构化拆分）+ `SsbBasebandSimulator` 相量/谐波微优化 + `flutter_soloud` Web `stop()` 评估。 | `lib/audio/audio_player.dart`, `lib/contest_run/new/contest_manager.dart`, `lib/contest_run/new/contest_state_change_handler.dart`, `lib/audio/ssb_baseband_sim.dart`, `lib/audio/audio_engine.dart` |

### 4.2 量化验收指标

| 指标 | 当前实测（Web `nightly`） | P0 验收线 | P0 + P1 验收线 |
|---|---:|---:|---:|
| 点击 RUN 主线程长任务（Long Task） | ~410 ms（弱机 1s+） | **< 20 ms** | **< 20 ms** |
| 首题出声总延迟（冷访问，待机 ≥ 2s 后点 RUN） | ~2,894 ms | ≤ 650 ms | **≤ 80 ms** |
| 首题出声总延迟（二次启动 Run） | ~3,071 ms | ≤ 100 ms | **≤ 50 ms** |
| 切题静默间隙（`TU_QRZ` 播完 → 下一题出声） | 422–1,372 ms | ≤ 100 ms（热态） | **≤ 20 ms** |
| 同题 F5 / AGN 重播延迟 | 405–981 ms | ≤ 60 ms | **≤ 40 ms** |
| 语音预热总耗时 | 41.3 s（仅 2 口音） | ≤ 3 s（全 6 口音） | **≤ 1.2 s**（6 Pack 并行） |
| 语音资源 404 请求数 | ≥ 17 次/口音 + `RU/H` | **0 次** | **0 次** |

### 4.3 验证清单

1. **自动化单元测试**：
   - `SsbBasebandSimulator` / `SsbNoiseShaper` 缓存校准前后输出 RMS 与 SNR 标定精度误差 `< 0.1 dB`，且同 seed 输出确定性不变；
   - `AudioPlayer` 异步底噪在「快速启停」「底噪未就绪即播首题」「底噪就绪时恰逢本台发射/暂停」下的竞态单测；
   - `AudioLoader` 并发加载与 `SessionRandom._phonic` 消耗顺序确定性测试、`payload_to_audio` 请求去重与 LRU 驱逐测试；
   - `tool/web/builder/bin/build_web.dart` 的 `_validate` 校验 Voice Pack 索引完整性、内容哈希、且 `SHELL` 仍不包含语音包。
2. **浏览器实测（Chrome DevTools Performance + Network + 导出诊断包）**：
   - 在 `Slow 4G` / 高 RTT（模拟 400 ms）条件下录制 Performance 火焰图，确认点击 RUN 无 `> 50 ms` 主线程长任务；
   - 检查 Network 面板确认 0 条语音 404，冷访问仅发起 6 个 `.bin` 包请求，二次访问全部命中 Service Worker 且零写盘阻塞；
   - 导出诊断包核对 `audio.latency` 分阶段日志满足 §4.2 全部验收线。
