# Web 端 QSO 语音重放无声自毁与底噪卡顿：根因分析与五层架构修复方案

> 状态：已修复（[#99](https://github.com/SSBContestRunner/ssb_runner/pull/99)）。
> 日期：2026-12-09
> 当前分支：`fix/web-replay-playback-stall`
> 诊断证据：[latest.log](../../debug/ssb-runner-diagnostics-20261209-024819/logs/latest.log)、[diagnostic-summary.txt](../../debug/ssb-runner-diagnostics-20261209-024819/diagnostic-summary.txt)（`0.4.0+400001`，Web nightly `161b647`，`cross_origin_isolated=true`，`backend="mt"`）
> 关联文档：[Web 首次启动音频卡顿与底噪同步出场设计](./web_first_launch_audio_sync_design.md)、[Web 端题目音频播放延迟设计](./web_audio_latency_design.md)、[Issue #97 控制台跨 1000 px 缩放单订阅流崩溃修复方案](./console_grid_remount_stream_crash_design.md)（两者为完全独立根因，互不耦合）

---

## 0. 结论摘要

| # | 议题 | 结论 |
| --- | --- | --- |
| 1 | 实测现象 | 在 Web `mt` 隔离环境下，训练结束后连续点击历史 QSO（`RK1AA 1555`）重放按钮 10 次：9 次点击按钮瞬间弹回且完全无声；仅第 5 次（距第 4 次仅 `165 ms` 的快速连点）偶发开播，但完全缺失接收机底噪。 |
| 2 | P0 直接致命根因 | PR #92（`07b5ca8`）为 Web 启用了首段非本台音频的底噪同步门控（`_gateFirstSegmentOnBed = true`，上限 `300 ms`）。[`AudioPlayer._pump`](../../lib/audio/audio_player.dart#L881-L896) 先将片段移出 `_pending` 再异步进入 `_awaitBedSync`，此时 `_active == null && _pending.isEmpty`；但 [`AudioPlayer.isPlaying`](../../lib/audio/audio_player.dart#L701) **漏判了 `_bedGatePending`**，导致 [`QsoVoiceReplayCubit._run`](../../lib/ui/qso_result_table/qso_voice_replay_cubit.dart#L175-L186) 在 `play()` 下一行立刻读到 `isPlaying == false`，**0 ms 内自毁**（UI 弹回 `▶` 并调用 `stopPlay()`，门控唤醒后直接丢弃音频）。 |
| 3 | P0 次生竞态 | [`AudioPlayer._ensureNoiseBed`](../../lib/audio/audio_player.dart#L226-L235) 使用单布尔锁 `_bedStarting` 而未按 `_bedBuildGeneration` 隔离。快速连点撞上上一轮废弃渲染仍在飞（`_bedStarting == true`）时，`startPlay()` 清空 `_bedReady = null` 且 `_ensureNoiseBed()` 直接返回，导致门控空等 `0 ms` 同步开播（绕过了 Bug 1，但丢失底噪）。 |
| 4 | P1 性能架构断层 | 即使修复 Bug 1，Web 每次点击重放仍会卡顿 `300–500 ms`：<br>1. `noiseBedPrewarmer` 与 `AudioPlayer` 各自创建 `WebNoiseBedRenderer`，首次重放冷启**第 2 个** Web Worker；<br>2. [`QsoVoiceReplayService.prepare`](../../lib/audio/qso_voice_replay_service.dart#L71-L85) 硬编码 `audioSeed: 0`，100% 穿透训练待机预热槽，且每次 2 s 重放后 `finish()` 销毁全部底噪；<br>3. `_preArmNoiseBed()` 未在待机期触发，而是与 `_startNoiseBed()` 同帧并发，且 [`SoLoudAudioEngine.startNoiseBed`](../../lib/audio/audio_engine.dart#L186-L221) 未合并在飞预上传，造成两次 `1.44 MB` WAV `loadMem` 并发（`bedUploadMs=213`），且每次 `stopNoiseBed()` 销毁 `AudioSource`。 |
| 5 | P2 边界与埋点 | 重放首击未 `await ensureAudioInitialized()`；`QsoVoiceReplayCubit._run` 仍用 `100 ms` 轮询而非 `waitUntilIdle()`；`prepare()` 未重置 `setLatencyOrigin` 导致日志出现 `totalMs=450858`。 |
| 6 | 五层一劳永逸方案 | **第 1 层**：修复 `AudioPlayer` 播放态、门控与 generation 状态机不变量；<br>**第 2 层**：全页共享唯一 `NoiseBedRenderer` / 长驻 Worker；<br>**第 3 层**：重放只读复用同难度预热底噪 + `SoLoudAudioEngine` 在飞合并与单槽热 `AudioSource` 缓存 + 真待机 Pre-arm；<br>**第 4 层**：加固 `QsoVoiceReplayCubit` / `QsoVoiceReplayService` 首击初始化、事件驱动结束与延迟埋点；<br>**第 5 层**：补齐门控集成测试与回归测试矩阵。 |
| 7 | 预期收益 | 彻底消除 Web 重放无声自毁与连点丢底噪；全页仅启动 1 个 Worker；点击任意历史 QSO 重放 **`< 20 ms` 立即开播**，`bedRenderMs=0`、`bedUploadMs=0`、`bedSyncWaitMs=0`，底噪与语音严格同步出场。 |
| 8 | 不改范围 | 不改竞赛状态机业务转移规则、不改评分与复盘事件日志格式、不改 SSB 信道 DSP 声学标定模型、不改变训练随机种子的确定性与复盘一致性。 |

---

## 1. 诊断日志实测证据与时序还原

### 1.1 关键日志逐段对照

以下全部摘自 [latest.log](../../debug/ssb-runner-diagnostics-20261209-024819/logs/latest.log)（环境：`Chrome 158 / macOS / 10 cores / cross_origin_isolated=true / backend="mt"`）：

| 行号 | UTC 时间戳 | 关键日志事件 | 技术含义 |
| --- | --- | --- | --- |
| L26 | `18:40:18.275Z` | `audio.bed: noise bed worker started` | `noiseBedPrewarmer` 启动**第 1 个**长驻 Web Worker，待机预热训练底噪 |
| L32–33 | `18:40:26.388Z` | `SoLoud initialized (backend="mt")` → `Training started` | 用户首次点击开始训练，认领预热 `audioSeed=747150008` |
| L41–42 | `18:40:26.605Z` | `noise bed ready (bedPrewarmHit=true, bedPreArmed=true, bedUploadMs=213)`<br>`first audio segment ready (bedSyncWaitMs=123)` | 虽命中预热，但 `_preArmNoiseBed()` 与 `_startNoiseBed()` 同帧并发，触发两次 `1.44 MB` `loadMem`，耗时 `213 ms` 并让首题门控多等 `123 ms` |
| L1260–1262 | `18:47:51.965Z` | `Training stopped` → `VOICE ENDED handle: 1` | 停止训练并销毁训练底噪；`stopContest()` 随即触发 `_prepareNoiseBedForNextRun()` 在 Worker #1 预热下一局随机种子底噪 |
| L1265–1267 | `18:47:54.007Z` | `audio.bed: noise bed worker started`<br>`qso.replay: ▶ RK1AA 1555`<br>`audio segment queued (dspMs=17)` | **第 1 次点重放**：`audioSeed=0` 穿透预热 → `AudioPlayer` 私有 renderer 冷启**第 2 个** Worker → 入队进入门控 → `isPlaying()` 返回 `false` → **0 ms 无声自毁**（无 `first audio segment ready`、无 `VOICE ENDED`） |
| L1268–1273 | `18:47:55.007Z` / `55.998Z` / `57.048Z` | 连续 3 次 `▶ RK1AA 1555` + `audio segment queued`（每次间隔约 `1 s`） | **第 2–4 次点重放**：每次均为同一个闭环，0 ms 无声自毁，UI 按钮瞬间弹回 `▶` |
| L1274–1276 | `18:47:57.231Z` → `57.246Z` | `▶ RK1AA 1555` → `audio segment queued` → **`first audio segment ready (sinceStartMs=15, totalMs=450858, bedSyncWaitMs=0, bedPrewarmHit=false)`** | **第 5 次点重放（仅距第 4 次入队 `165 ms`）**：第 4 次废弃渲染仍占着 `_bedStarting == true`，导致 `_ensureNoiseBed()` 早退、`_bedReady == null`，门控 `0 ms` 跳过并同步 `_startSegment()`，意外绕过 Bug 1 出声（但无底噪），且 `totalMs` 沿用了 7.5 分钟前训练起点 |
| L1277–1280 | `18:47:57.406Z` → `57.707Z` | `✕ 打断 RK1AA` → `VOICE ENDED handle: 585729` → `stop() takes too much time` | 用户手动打断第 5 次重放；`stop()` 日志为 `flutter_soloud` Web `released` 流已知现象（已先静音异步停止，非本次卡顿原因） |
| L1281–1289 | `18:47:58.023Z` – `18:48:10.012Z` | 连续 5 次 `▶ RK1AA 1555` + `audio segment queued`（间隔均 `> 600 ms`） | **第 6–10 次点重放**：Worker #2 废弃渲染已结束、`_bedStarting` 恢复 `false`，全部再次掉回 Bug 1 无声自毁 |

### 1.2 重放 0 ms 无声自毁时序图

```mermaid
sequenceDiagram
    participant U as 用户
    participant Cubit as QsoVoiceReplayCubit
    participant Svc as QsoVoiceReplayService
    participant Player as AudioPlayer (Web: gateFirstSegmentOnBed=true)
    participant W2 as WebNoiseBedRenderer #2 (私有 Worker)

    U->>Cubit: 点击重放 RK1AA 1555
    Cubit->>Svc: prepare()
    Svc->>Player: setTrainingProfile(audioSeed=0) + startPlay()
    Player->>W2: 穿透预热 -> 冷启 Worker #2 渲染 30s 底噪 (_bedStarting=true, _bedReady=Completer)
    Cubit->>Svc: compose(request) -> 缓存命中返回 PCM
    Cubit->>Svc: play(pcm)
    Svc->>Player: addAudioData(pcm, isResetCurrentStream: true)
    Player->>Player: _pending.add(seg) -> _pump()
    Note over Player: _pump() 先 _pending.removeAt(0) 出队！<br/>_shouldGateFirstIncoming == true<br/>设 _bedGatePending = true，挂起 _awaitBedSync()<br/>此时 _active == null 且 _pending.isEmpty
    Cubit->>Svc: while (_service.isPlaying)
    Svc->>Player: isPlaying() -> _active != null || _pending.isNotEmpty
    Player-->>Cubit: 立即同步返回 false（漏判 _bedGatePending！）
    Cubit->>Cubit: 跳过 while 循环 -> _finishState() -> 按钮弹回 ▶
    Cubit->>Svc: finish() -> setTrainingProfile(null) + stopPlay()
    Player->>Player: _stopped = true, _bedBuildGeneration++
    W2-->>Player: 稍后 _awaitBedSync 唤醒（底噪完成或 300ms 超时）
    Note over Player: 检查 if (_stopped) return -> 静默丢弃音频，一帧未播！
```

---

## 2. 四层根本原因深度剖析

### 2.1 【P0 直接致命根因】`AudioPlayer.isPlaying()` 漏判 `_bedGatePending`，叠加 `_pump()` 提前出队

- **核心位置**：
  - [audio_player.dart#L701](../../lib/audio/audio_player.dart#L701)：`bool isPlaying() => _active != null || _pending.isNotEmpty;`
  - [audio_player.dart#L881-L896](../../lib/audio/audio_player.dart#L881-L896)（`_pump`）与 [#L900-L943](../../lib/audio/audio_player.dart#L900-L943)（`_shouldGateFirstIncoming` / `_awaitBedSync`）
  - [qso_voice_replay_cubit.dart#L175-L186](../../lib/ui/qso_result_table/qso_voice_replay_cubit.dart#L175-L186)（`_run`）
- **机制缺陷**：
  1. `_pump()` 在判定 `_shouldGateFirstIncoming(next)` 之前已经执行 `_pending.removeAt(0)`，将音频段从 `_pending` 转移为 `_awaitBedSync` 异步闭包中的局部变量；此时 `_pending` 为空、`_active` 尚未创建，唯一表明“有段正在等待起播”的标志是 `_bedGatePending = true`。
  2. `isPlaying()` 与 `waitUntilIdle()`（[audio_player.dart#L708-L724](../../lib/audio/audio_player.dart#L708-L724)）均未把 `_bedGatePending` 纳入播放态，导致在 Web 门控窗口（最长 `300 ms`）内：
     - `QsoVoiceReplayCubit._run()` 立即判定播放结束并执行 `_finishState()` → `stopPlay()`，100% 扼杀重放；
     - **连带隐患（训练链路）**：[contest_state_change_handler.dart#L961-L967](../../lib/contest_run/new/contest_state_change_handler.dart#L961-L967) 与 [contest_operation_event_handler.dart#L641-L647](../../lib/contest_run/new/contest_operation_event_handler.dart#L641-L647) 的 `_waitAudioNotPlaying()` 同样依赖 `isPlaying()` + `waitUntilIdle()`，在冷未命中底噪门控期间会误判首题已播完。
  3. **连带缺陷（门控打断竞态）**：[audio_player.dart#L867-L879](../../lib/audio/audio_player.dart#L867-L879) 的 `_reset()` 未复位 `_bedGatePending = false`，且 `_awaitBedSync()` 在写回 `_bedGatePending`、`_bedSyncDone`、`_bedSyncWaitMs` 之前未校验 `generation != _generation`。当用户在门控期间打断并切换到另一条 QSO 时，新段会被旧门控残留的 `_bedGatePending == true` 阻塞最多 `300 ms`。

### 2.2 【P0 次生竞态】`_bedStarting` 布尔锁未按 `generation` 隔离

- **核心位置**：[audio_player.dart#L226-L235](../../lib/audio/audio_player.dart#L226-L235)（`_ensureNoiseBed`）、[#L257-L334](../../lib/audio/audio_player.dart#L257-L334)（`_startNoiseBed`）、[#L600-L643](../../lib/audio/audio_player.dart#L600-L643)（`startPlay` / `stopPlay`）。
- **机制缺陷**：
  - `stopPlay()` 仅递增 `_bedBuildGeneration++`，无法同步终止仍在 Worker 中运行的旧 `_renderBed()`，因此 `_bedStarting` 继续保持 `true` 直到旧渲染返回。
  - 若新会话在旧渲染返回前调用 `startPlay()`：`startPlay()` 把 `_bedReady` 置为 `null`，随后调用 `_ensureNoiseBed()`，后者因 `if (... || _bedStarting || ...) return;` **直接放弃启动**——结果 `_bedReady` 维持 `null`。
  - 随后的 `_awaitBedSync()` 读到 `ready == null`，跳过 `await` 直接同步执行 `_startSegment()`：一方面解释了为何第 5 次快速连点能偶发出声，另一方面也意味着任何快速启停/重开局都会丢失底噪同步门控甚至延迟出现底噪。

### 2.3 【P1 性能架构断层】即使修完 Bug 1，每次重放仍会卡顿 300–500 ms

1. **断层 A：重复创建 2 个 Web Worker**
   - 全局单例 `noiseBedPrewarmer`（[noise_bed_prewarmer.dart#L36-L37](../../lib/audio/noise_bed_prewarmer.dart#L36-L37)、[#L157](../../lib/audio/noise_bed_prewarmer.dart#L157)）内部创建了第 1 个 `WebNoiseBedRenderer`；
   - [main_app.dart#L233](../../lib/ui/main_app/main_app.dart#L233) 构造 `AudioPlayer(noiseBedPrewarmer: noiseBedPrewarmer)` 时未传入共享 `noiseBedRenderer`，[audio_player.dart#L35](../../lib/audio/audio_player.dart#L35) 自行调用 `createNoiseBedRenderer()` 创建了第 2 个 Worker。只要发生一次预热未命中（如重放或切难度秒开），就会冷启第 2 个 Worker（脚本加载 + JS 解析 + JIT 预热）。
2. **断层 B：重放 100% 穿透预热且每次播完销毁、下次重算 30 s 底噪**
   - [qso_voice_replay_service.dart#L71-L85](../../lib/audio/qso_voice_replay_service.dart#L71-L85) 硬编码 `audioSeed: 0`，永远无法匹配 `noiseBedPrewarmer` 为下一局训练预渲染的随机候选种子（[web_first_launch_audio_sync_design.md#L241](./web_first_launch_audio_sync_design.md#L241) 中规划的只读缓存复用未落地）；
   - 每条仅 ~2 s 的 QSO 播完后，`finish()`（[#L103-L110](../../lib/audio/qso_voice_replay_service.dart#L103-L110)）立即清空 profile 并 `stopPlay()`，把刚算好的 30 s 底噪直接丢弃，下一次点击重放又得重新冷算 30 s。
3. **断层 C：SoLoud Pre-arm 同帧并发重复上传（`213 ms`）+ 停播即销毁 `AudioSource`**
   - [audio_player.dart#L233-L255](../../lib/audio/audio_player.dart#L233-L255) 中 `_preArmNoiseBed()` 从未在待机期调用，而是放在 `_ensureNoiseBed()` 与 `_startNoiseBed()` 同帧并发执行；
   - [audio_engine.dart#L145-L221](../../lib/audio/audio_engine.dart#L145-L221) 中 `startNoiseBed()` 仅检查已完成的 `_preloadedSource`，不会合并正在飞的 `preloadNoiseBed()`，导致训练开局就并发跑了**两趟** `pcm16ToWav` + 12 分片 `loadMem(1.44 MB)`（日志 L41 实测 `bedUploadMs=213`、`bedSyncWaitMs=123`）；
   - `stopNoiseBed()`（[#L354-L377](../../lib/audio/audio_engine.dart#L354-L377)）与 `stopPlay()`（[audio_player.dart#L641-L642](../../lib/audio/audio_player.dart#L641-L642)）每次均 `disposeSource()` 销毁已上传的 WAV 源，导致重放即便拿到缓存 PCM，仍需每次重付 ~213 ms 上传开销，直接撞满 300 ms 门控上限。

### 2.4 【P2 边界缺陷与可观测性问题】

- **首击重放未等待 Web SoLoud 解锁**：[qso_voice_replay_cubit.dart#L135-L186](../../lib/ui/qso_result_table/qso_voice_replay_cubit.dart#L135-L186) 未像 [session_panel.dart#L1058](../../lib/ui/main_page/session_panel.dart#L1058) 那样 `await ensureAudioInitialized()`。若用户刷新页面后第一下直接点击历史重放，`onPointerDown`（[main_app.dart#L202-L206](../../lib/ui/main_app/main_app.dart#L202-L206)）触发的异步 `SoLoud.init()`（~160 ms）尚未完成就会进入 `_startSegment()`，导致片段被直接丢弃。
- **100 ms 轮询代替事件通知**：[qso_voice_replay_cubit.dart#L177-L179](../../lib/ui/qso_result_table/qso_voice_replay_cubit.dart#L177-L179) 用 `Future.delayed(100ms)` 轮询 `isPlaying`，未复用事件驱动的 `AudioPlayer.waitUntilIdle()`，自然结束时按钮状态最多滞后 `100 ms`。
- **延迟统计污染**：`QsoVoiceReplayService.prepare()` 未调用 `_audioPlayer.setLatencyOrigin(DateTime.now())`（且 `stopPlay()` 未重置 `_requestStartedAt`），导致日志 L1276 出现 `totalMs=450858`。
- **排除误判**：日志 L1280 打断时的 `stop() takes too much time for handle 585729` 是 `flutter_soloud` Web 端停止 `BufferingType.released` 流的已知现象，[audio_engine.dart#L424-L431](../../lib/audio/audio_engine.dart#L424-L431) 已先静音再异步停止，不阻塞调用方，**不是**本次点击重放无声或卡顿的根因。

---

## 3. 五层一劳永逸架构修复方案

```mermaid
flowchart TD
    Idle["待机期 / 训练结束后"] --> SharedWorker["第 2 层: 全页唯一共享 NoiseBedRenderer / 长驻 Worker"]
    SharedWorker --> Prewarm["NoiseBedPrewarmer 预渲染下一局底噪"]
    Prewarm --> IdlePreArm["第 3 层: SoLoud 就绪即真待机 Pre-arm (单槽热 AudioSource)"]

    ClickReplay["用户点击 QSO 重放"] --> EnsureInit["第 4 层: await ensureAudioInitialized() + resetLatencyOrigin"]
    EnsureInit --> ReadOnlyHit{"第 3 层: 命中同难度只读底噪?"}
    ReadOnlyHit -- "命中 (常态，不消费训练 seed)" --> EngineCache["SoLoudAudioEngine 命中热 AudioSource / 合并在飞 preload"]
    ReadOnlyHit -- "冷未命中 (刚切难度)" --> SharedWorker
    EngineCache --> GateCheck["第 1 层: AudioPlayer 状态机\nisPlaying 含 _bedGatePending\ngeneration 隔离 _bedStarting"]
    GateCheck --> InstantPlay["底噪 play() < 1 ms，语音 < 20 ms 同步开播"]
    InstantPlay --> WaitIdle["第 4 层: await waitUntilIdle() 事件驱动收尾\nstopNoiseBed() 保留热 AudioSource 供下次秒播"]
```

### 3.1 第 1 层：修复 `AudioPlayer` 播放态与门控状态机不变量

1. **修正 `isPlaying()` 不变量**（[audio_player.dart#L701](../../lib/audio/audio_player.dart#L701)）：
   - 改为 `bool isPlaying() => _active != null || _pending.isNotEmpty || _bedGatePending;`。
   - 确保在 Web 底噪同步门控等待期间，所有调用方（`QsoVoiceReplayCubit`、`ContestStateChangeHandler`、`ContestOperationEventHandler`、`AudioLoader.warmUp` 播放期退避）都能准确感知播放器处于活跃态，`waitUntilIdle()` 不会提前完成。
2. **完善门控取消、空闲通知与过期防护**（[audio_player.dart#L867-L943](../../lib/audio/audio_player.dart#L867-L943)）：
   - `_reset()` 与 `stopPlay()` 中，递增 `_generation` 的同时立即清除 `_bedGatePending = false`，并触发 `_notifyIdleIfNeeded()`；
   - `_awaitBedSync(int generation, _PendingSegment segment)` 唤醒后，**在修改 `_bedGatePending` / `_bedSyncDone` / `_bedSyncWaitMs` 等任何成员之前**，必须首先校验 `if (generation != _generation || _stopped) return;`；
   - 校验通过后先置 `_bedGatePending = false`；若此时 `_paused == true`，将 `segment` 放回 `_pending.insert(0, segment)`（此时 `isPlaying()` 仍为 `true`）；若因异常或其他路径未能启动 `_active` 且 `_pending.isEmpty`，必须调用 `_notifyIdleIfNeeded()`，保证 `waitUntilIdle()` 永不挂死。
3. **以 generation 隔离替代 `_bedStarting` 布尔锁**（[audio_player.dart#L102,L226-L334,L600-L643](../../lib/audio/audio_player.dart#L226-L334)）：
   - 将 `bool _bedStarting` 升级为 `int? _bedStartingGeneration`（记录当前正在启动底噪的 `_bedBuildGeneration`）；
   - `_ensureNoiseBed()` 仅在 `_bedStartingGeneration == _bedBuildGeneration` 时跳过重复启动；当 `setTrainingProfile()` 或 `startPlay()` 递增 `_bedBuildGeneration` 后，新会话立即创建**属于当前 generation 的新 `_bedReady = Completer<void>()`** 并启动新渲染，绝不被已废弃的旧渲染阻塞；
   - `_startNoiseBed()` 的 `finally` 中仅在 `_bedStartingGeneration == generation` 时清零 `_bedStartingGeneration = null`，且只完成自己持有的局部 `ready` Completer（绝不误完成新一代的 `_bedReady`）。

### 3.2 第 2 层：全局共享单一 `NoiseBedRenderer` / 长驻 Web Worker

- 将默认的进程级 `NoiseBedRenderer` 抽为共享实例（例如由 `noiseBedPrewarmer` 暴露只读 `renderer` 或在平台层提供共享 `sharedNoiseBedRenderer`），在 [main_app.dart#L233](../../lib/ui/main_app/main_app.dart#L233) 构造 `AudioPlayer` 时显式注入同一个实例：
  `AudioPlayer(noiseBedPrewarmer: noiseBedPrewarmer, noiseBedRenderer: noiseBedPrewarmer.renderer)`。
- 整个浏览器页面严格只存在 **1 个**长驻 `web.Worker`，无论是待机预热、训练冷未命中还是重放，全部复用同一条已 JIT 预热且保留静态标定缓存的 Worker 通道。

### 3.3 第 3 层：零延迟底噪复用 + `SoLoudAudioEngine` 热缓存与真待机 Pre-arm

1. **重放只读复用同难度预热底噪（不破坏训练种子槽）**
   - 在 [noise_bed_prewarmer.dart](../../lib/audio/noise_bed_prewarmer.dart) 增加只读查询方法 `PreparedNoiseBed? preparedForDifficulty(TrainingDifficulty difficulty)`：当 `_prepared != null && _prepared!.difficulty == difficulty && _prepared!.pcm.isNotEmpty` 时直接返回，**且不修改 `_seedClaimed`**（绝不消费下一局训练的随机候选种子）。
   - 同时可保留一个按 `difficulty` 键控的轻量单槽只读回放缓存（当待机槽刚被消费或处于不同难度时兜底复用），确保同一难度下多次重放 100% 命中 `0 ms`。
   - [qso_voice_replay_service.dart#L71-L85](../../lib/audio/qso_voice_replay_service.dart#L71-L85) 的 `prepare()` 优先读取上述同难度已就绪的 `audioSeed`（无则回退 `0`），从而无缝命中 `AudioPlayer` 中的预热路径，**零重算**。
2. **`SoLoudAudioEngine` 合并在飞预上传 + 单槽热 `AudioSource` 缓存**（[audio_engine.dart#L103-L378](../../lib/audio/audio_engine.dart#L103-L378)）
   - **合并在飞 `preloadNoiseBed`**：新增 `_preloadingPcm` 与 `_preloadingFuture` 字段。若 `startNoiseBed(pcm)` 到达时同份 `pcm`（`identical(pcm, _preloadingPcm)`）正在预上传，直接 `await _preloadingFuture` 等待该次上传完成，彻底消灭并发重复 `loadMem(1.44 MB)`。
   - **保留单槽热 `AudioSource` 避免重放反复上传**：
     - 将最近已上传成功的底噪 `AudioSource` 与其 `Uint8List` 引用（`_cachedBedSource` / `_cachedBedPcm`）保留在引擎单槽缓存中（仅 ~`1.44 MB` WASM 内存）；
     - `stopNoiseBed()` 仅停止活跃播放句柄 `SoLoud.instance.stop(handle)`，**不再立即 `disposeSource()` 销毁仍被缓存引用的 `AudioSource`**；
     - 仅当新 `pcm` 替换缓存、`discardPreloadedNoiseBed()` 显式要求换新、或引擎 `deinit` 时才异步 `disposeSource` 旧源。
     - 效果：训练停止后立刻重放、或连续点击 10 条历史 QSO 重放，全部直接命中已解码的 `_cachedBedSource`，同步调用 `SoLoud.instance.play(source, looping: true)`——**`bedRenderMs = 0`、`bedUploadMs = 0`、`bedSyncWaitMs = 0`**！
3. **真正的待机期 Pre-arm**
   - 当 `NoiseBedPrewarmer.prepare()` 渲染完成且 `SoLoud.instance.isInitialized == true` 时，以及 `ensureAudioInitialized()` 首次初始化成功的回调处，主动触发一次 `audioPlayer.preArmPreparedNoiseBed()`（内部调用 `_engine.preloadNoiseBed(prepared.pcm)`），把 `loadMem` 真正前移到用户点击之前的待机空闲窗口。
   - **进阶可选（与原设计文档 §2.2.3 一致）**：在 Web `mt` 真机验证循环稳定性与 `stop()` 延迟后，评估用 `BufferingType.preserved` 原始 PCM 流替代 `pcm16ToWav` + `loadMem`，将冷上传耗时本身也进一步压低。

### 3.4 第 4 层：加固 `QsoVoiceReplayCubit` 与 `QsoVoiceReplayService`

1. **首击保障**：在 [qso_voice_replay_cubit.dart#L135-L186](../../lib/ui/qso_result_table/qso_voice_replay_cubit.dart#L135-L186) 的 `_run()` 中，进入 `prepare()` / `play()` 前调用 `final ready = await ensureAudioInitialized();`（可注入以便单元测试），随后复核 `if (!ready || token != _token || !_sessionIdle) return;`；确保刷新页面后第一下直接点击历史重放也能可靠出声。
2. **事件驱动等待结束**：在 [qso_voice_replay_service.dart](../../lib/audio/qso_voice_replay_service.dart) 增加 `Future<void> waitUntilIdle() => _audioPlayer.waitUntilIdle();`，将 `QsoVoiceReplayCubit._run()` 中的 `100 ms` 轮询替换为：
   `while (token == _token && _service.isPlaying) { await _service.waitUntilIdle(); }`，消除自然播完时最多 `100 ms` 的按钮复位滞后。
3. **埋点清理**：在 `QsoVoiceReplayService.prepare()` 中调用 `_audioPlayer.setLatencyOrigin(DateTime.now())`，并在 `AudioPlayer.stopPlay()` 中将 `_requestStartedAt = null`，避免跨会话污染 `totalMs`。

---

## 4. 边界条件、竞态防护与验证标准

### 4.1 边界条件防护表

| 场景 | 潜在风险 | 防护机制 |
| --- | --- | --- |
| 门控期间用户立即点击停止或切到另一条 QSO | 旧门控未清除导致新段被卡 300 ms，或旧门控回调覆盖新段状态 | `_reset()` 立即清 `_bedGatePending = false`、递增 `_generation` 并 `_notifyIdleIfNeeded()`；`_awaitBedSync()` 唤醒首行校验 `generation != _generation \|\| _stopped` |
| 连续快速点击同一行（< 200 ms 间隔） | 旧 Worker 渲染仍在飞（`_bedStarting`），新会话丢失 `_bedReady` | `_bedStartingGeneration` 按代隔离，新会话独立创建 `_bedReady` 并发起新代请求 |
| 重放命中 `noiseBedPrewarmer` 后紧接着点击 Start Training | 重放误消费了预热槽导致训练无法认领或随机种子重复 | 重放仅走只读 `preparedForDifficulty()`，绝不调用 `claimAudioSeed()` |
| 正在重放时用户突然点击 Start Training | 重放 `finish()` 误杀训练刚启动的底噪 | 保持现有 `_onPhase()` → `abandon()` 逻辑（不调用 `finish()`），并在 `ensureAudioInitialized()` 返回后复核 `_sessionIdle` |
| 热 `AudioSource` 缓存内存占用 | 长期持有多个旧难度 `AudioSource` 导致 WASM 内存增长 | 引擎严格限制为**单槽热缓存**（约 `1.44 MB`），换 `pcm` 或退出时立即 `disposeSource` 旧源 |
| 重放过程中浏览器暂停/标签页隐藏 | 门控期间暂停导致片段丢失或 `waitUntilIdle()` 永不结束 | `_awaitBedSync()` 在 `_paused` 时插回 `_pending[0]`，恢复后由 `resume()` → `_pump()` 续播 |

### 4.2 回归测试矩阵

1. [test/audio/noise_bed_async_test.dart](../../test/audio/noise_bed_async_test.dart)：
   - 断言首段门控等待期间 `player.isPlaying() == true` 且 `waitUntilIdle()` 不会提前完成；
   - 门控等待期间调用 `resetStream()` / `stopPlay()`：断言 `isPlaying() == false`、`waitUntilIdle()` 立即完成、且新入队片段立即起播不被旧门控阻塞；
   - 旧底噪渲染未完成时调用 `stopPlay()` + 立即 `startPlay()`：验证新会话正常建立门控并启动新底噪（不丢底噪、不跳过门控）。
2. [test/audio/qso_voice_replay_test.dart](../../test/audio/qso_voice_replay_test.dart) 与 [test/ui/qso_voice_replay_paths_test.dart](../../test/ui/qso_voice_replay_paths_test.dart)：
   - **核心端到端回归**：使用真实 `AudioPlayer(gateFirstSegmentOnBed: true)` + 可控慢 `NoiseBedRenderer` 驱动 `QsoVoiceReplayCubit`，验证点击重放不会 0 ms 自毁，而是在门控放行后正常播完并返回 `▶`；
   - 验证快速切换重放行、门控期手动打断、以及重放只读命中 `NoiseBedPrewarmer` 后 `claimAudioSeed()` 仍可供下一次训练正常认领。
3. 引擎级单元测试（新增或并入现有 `test/audio/`）：
   - 验证 `preloadNoiseBed(pcm)` 进行中调用同 `pcm` 的 `startNoiseBed(pcm)` 只触发 **1 次** `loadMem`；
   - 验证 `stopNoiseBed()` 后同 `pcm` 再次 `startNoiseBed(pcm)` **0 次** `loadMem`，且切换不同 `pcm` 时正确 `disposeSource` 旧源。

### 4.3 量化验收标准（Web 诊断包实测）

| 指标 | 修复前（`latest.log` 实测） | 修复后目标 |
| --- | --- | --- |
| 点击重放开播成功率 | 1/10（9 次 0 ms 无声自毁） | **100%**（单点、连点、首击均稳定开播） |
| 全页 `noise bed worker started` 次数 | 2 次（首次重放冷启第 2 个 Worker） | **1 次**（全页唯一长驻 Worker） |
| 重放 `first audio segment ready` 延迟（`sinceStartMs` / `totalMs`） | 无日志（自毁）或 `totalMs=450858`（失真） | **`≤ 20 ms`**（真实可观测，无跨会话污染） |
| 重放底噪耗时（`bedRenderMs` / `bedUploadMs` / `bedSyncWaitMs`） | 冷算 30 s + `213 ms` 上传 + `300 ms` 门控超时 | 命中热缓存时 **`0 ms / 0 ms / 0 ms`** |
| 首局训练 `bedUploadMs` / `bedSyncWaitMs`（已有首次点击解锁时） | `213 ms` / `123 ms`（重复 `loadMem`） | **`0 ms` / `0 ms`**（真待机 Pre-arm + 在飞合并） |
