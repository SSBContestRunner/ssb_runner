# Windows「启动练习后界面假死、只剩底噪」根因分析

> 状态：v3，**分析完成，未改代码**，待决策后实施。
> 版本：`0.3.0+300008`（Windows 10 Pro 19045 x64，4 逻辑核）。
> 证据：`debug/dianosis/`（用户 2026-11-26 回传的第二次取证包：`answers(3).txt`、`threads-*.txt`、`session(4).txt`、`system-info(3).txt`、`latest.log`）。
> 用户原文（本次关键新增）：
> 1. 「任务管理器里 ssb_runner 的 CPU：启动为开始训练时接近 2.7%，启动训练后最高到 37%，然后提示无响应」
> 2. 「底噪是每 8 秒左右有一次起伏和爆音」
>
> 修订说明：v2 认为「UI 线程阻塞在一把永不放的锁上、CPU≈0」。**本次 CPU 与线程快照直接推翻了这一点**（见 §2.1），结论改为「Windows 平台/UI 线程上一条**有 CPU 消耗且不返回**的路径」。

---

## 0. 结论摘要

| # | 问题 | 结论 | 性质 |
|---|---|---|---|
| 1 | 现象是什么 | **不是死锁**。Windows 嵌入层把 platform 与 UI 跑在同一条线程上；该线程被一条**忙等 / 长时间不返回**的原生调用占住 ⇒ 窗口不再泵消息（系统判「未响应」）、Dart 事件循环停摆（日志断流）、不出帧 | 高置信 |
| 2 | 音频引擎是否死了 | **没有**。底噪以 8.0 s 为周期循环出现同样的「呼吸 + 爆音」，说明混音线程仍在正常渲染；v2 的「混音停摆 / 端点重放末缓冲」解释被排除 | 高置信 |
| 3 | 触发点在哪 | **音频控制面**。关掉音频（A 组）不会硬冻结；底噪已经响过 ⇒ `init` / `loadMem` / `play(bed)` 都成功了；之后 UI 线程唯一会做的同步原生调用就是**每段音源的** `setBufferStream` / `addAudioDataStream` / `setDataIsEnded` / `fadeVolume` / `play` / `stop` / `disposeSource` | 中高置信 |
| 4 | 具体是哪一个调用 | **待栈确认**。本次包内只有 `Threads` 表的 ID/状态/CPU，没有 dump 的线程栈（本机无 cdb，`.dmp` 也没回传）。候选见 §2.2 | 待定 |
| 5 | 底噪 8 s 起伏/爆音 | 独立缺陷，已定位：底噪是**固定 8.000 s 的循环缓冲**，呼吸包络与 QRN 爆音全部烘焙在缓冲里，所以同一套「起伏 + 爆音」每 8 s 原样重放；叠加 24 kHz → 44.1 kHz 重采样后循环点还有额外 click | 已确认 |
| 6 | 结构性缺陷 | 所有音频控制面 FFI 都在 UI isolate 上，**任何一次不返回的引擎调用 = 整机假死**；且启动看门狗只在启动期，运行期没有 UI 心跳兜底 | 设计层面 |

---

## 1. 新证据链

### 1.1 用户侧两组观测

| 观测 | 数值 | 含义 |
|---|---|---|
| 空闲 CPU | ≈2.7% | 主界面无动画时的正常基线 |
| 点「启动练习」后 CPU | 峰值 37%（4 逻辑核 ≈1.5 核） | 不是「等锁」的 0%，而是**有实打实的计算**在跑 |
| 之后 | Windows 提示「未响应」 | 窗口消息线程 ≥5 s 没有响应 |

37% ≈ 「一条线程 100%（25% 总量）+ 混音/栅格约 12%」。与下面 13688 的快照完全对得上。

### 1.2 三份线程快照

| 组 | 快照 | 线程数 | 最热线程 | 快照瞬间 | 全部线程 CPU 合计 |
|---|---|---|---|---|---|
| A（关音频） | [threads-14776.txt](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/debug/dianosis/threads-14776.txt) | 18 | 1.16 s（Wait） | **无 Running** | ≈4.4 s |
| B（正常，卡死） | [threads-13688(1).txt](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/debug/dianosis/threads-13688(1).txt) | 27 | **12.78 s（Running）** | **1 条 Running** | ≈17.5 s |
| C（内置扬声器，卡死） | [threads-1580.txt](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/debug/dianosis/threads-1580.txt) | 16 | 5.81 s（Wait） | 2 条 Running（0.86 s / 0.25 s） | ≈9.9 s |

读法：

- A 组（音频被 `SSB_RUNNER_DISABLE_AUDIO` 关掉）**整进程安静**，没有热线程 —— 与「窗口仍响应」一致（见 §1.5）。
- B 组有一条线程**累计 12.78 s CPU 且采样时仍在 Running**，其余 26 条全部 parked（其中 4 条 `EventPairLow`、0 CPU，是空闲的 Dart isolate 线程）。这就是「UI 线程在跑死循环 / 超长同步计算」的教科书形态。
- C 组形态略有不同：最热的 5.81 s 线程此刻在 Wait，另有两条短暂 Running。说明同一进程内**两种形态会交替出现**：先算 5.8 s，然后落进一次不返回的原生调用里等待。两者都指向「音频控制面调用不返回」，只是一个在自旋、一个在等。

### 1.3 日志断流 = Dart 事件循环停摆

[latest.log](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/debug/dianosis/latest.log) 里三次卡死会话的最后一条都是 `boot timeline`（启动后 2.2–2.7 s），之后**一条都没有**：既没有 `Training started`，也没有 `exit requested`。

日志 sink 是 [app_logger.dart](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/logging/app_logger.dart#L84-L117) 的 `AdvancedFileOutput`，INFO 走 2 s 定时 flush、只有 WARN/ERROR 立即落盘。所以「`Training started` 都来不及落盘」说明：**点启动后 ≤2 s 内，UI isolate 再没跑过定时器**。

这条推论很关键：`await` 一个永不返回的 Future **不会**停掉定时器，只有两种情况会让日志停摆 —— ①UI isolate 在**同步循环**里；②UI isolate 在**同步原生调用**里不返回。两者都成立时 CPU 表现不同（①热、②冷），而本次**两种都出现了**（B 热、C 冷）。

### 1.4 底噪的 8 s 结构证明混音线程活着

底噪由 [noise_bed.dart](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/audio/noise_bed.dart#L22-L110) 生成，实测（本机跑 `generateNoiseBedPcm`）：

- 长度 **8.000 s**（24 kHz / 192 000 样本），生成耗时 40 ms（M 系列；i5-7300U 约 3–5 倍）；
- 呼吸包络 `1 + 0.12·sin(3θ) + 0.06·sin(7θ)`，θ 以 8 s 为整周期 ⇒ 2.67 s 与 1.14 s 两个周期**锁死在循环内**；
- Advanced 的 `qrnRate = 0.70/s` ⇒ 每个循环约 5.6 次 QRN 爆音，**每次都在同样的采样位置**；
- 循环接缝是 100 ms 等功率交叉淡化（[noise_bed.dart#L114](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/audio/noise_bed.dart#L114)），实测接缝处采样差 1 561 LSB，与相邻样本平均差 1 444 LSB 同量级 ⇒ **数据本身在接缝处是连续的**。

因此用户听到的「每 8 秒一次起伏和爆音」= 这个 8 s 缓冲**在正常循环播放**。结论：**混音线程仍在跑、设备仍在出音**，v2 §1.4 的解释 B（端点重放末缓冲，一条恒定无起伏的沙沙）被排除。

### 1.5 A 组（关音频）不硬冻结

[session(4).txt](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/debug/dianosis/session(4).txt) 记录 A 组结论为 `frozen-but-window-responsive`：窗口可点、不判未响应，只是练习不推进（没有声音可抄，状态机停在等输入）。线程快照也是全 Wait、总 CPU 4.4 s。

⇒ 「整机假死」这条路径**必须有音频参与**才出现。

### 1.6 这台机器是最差的一档环境

[system-info(3).txt](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/debug/dianosis/system-info(3).txt)：

- CPU：**i5-7300U（2 核 4 线程，15 W）**，内存 15.9 GB；
- 显卡：`OrayIddDriver Device`（向日葵远程桌面**虚拟/间接显示**）+ Intel HD 620；
- 音频：Realtek + **Icom Virtual Audio Driver** + 英特尔显示器音频；端点里同时有 `HUAWEI FreeClip Stereo` 与 `HUAWEI FreeClip Hands-Free AG Audio`（蓝牙双模），C 组还多出 `立体声混音`；
- 应用侧音频配置：[main_app.dart#L686](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/ui/main_app/main_app.dart#L686) 只传了 `channels: Channels.mono`，于是 `sampleRate=44100`、`bufferSize=2048`、`lowLatency=true`（flutter_soloud 默认），而所有素材是 **24 kHz** ⇒ 每个音源都要实时重采样；flutter_soloud 5.2.3 默认 **500 ms 无 voice 就停设备**（`kDefaultIdleTimeoutMs`），每次 `play` 又异步把设备拉起来。

这台机器上任何「按毫秒算」的 UI 线程阻塞都会被放大到秒级，任何设备/端点的小脾气都会变成几十秒的重建。

---

## 2. 根因机制

### 2.1 v2 需要修正的三点

| v2 的说法 | 新证据 | 修正 |
|---|---|---|
| UI 线程「阻塞在一把锁上」，所以 CPU≈0 | 37% CPU、12.78 s Running 线程 | 是**有 CPU 消耗的忙等/超长同步调用**，不是纯等锁 |
| 底噪可能只是端点重放末缓冲（解释 B） | 底噪有严格的 8 s 呼吸/QRN 结构 | 混音真在跑，解释 B 作废 |
| 「音频线程仍存活」推不出结论 | 现在可以推出：**混音面活着、控制面卡住** | 卡点必须是不被混音线程需要的锁/路径，即 `sounds_mutex` 一类的控制面 |

唯一保留的结论是 **§2.2 的候选 1 家族（`sounds_mutex` 控制面）**，但机制从「等锁」改成「自旋」。

### 2.2 机制 A（主因）：UI 线程在音频控制面里不返回

`SoLoud.init` 之后，Dart 侧所有引擎调用都是**同步 FFI，直接在 UI isolate 上执行**。本次卡死前唯一发生过的事就是：底噪 `loadMem`+`play` 成功 → 逐段创建 `BufferingType.released` 的 BufferStream（[audio_engine.dart#L96-L112](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/audio/audio_engine.dart#L96-L112)）→ 起播（[audio_player.dart#L273-L349](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/audio/audio_player.dart#L273-L349)）。

按「只碰 `sounds_mutex`、不碰混音锁（所以底噪照响）+ 会自旋」这两个条件筛，插件（flutter_soloud 5.2.3）里只有这几处：

| 候选 | 位置 | 为什么会自旋 |
|---|---|---|
| **唯一哈希重试** | `Player::registerSound`：`do { newHash = dist(g); } while (findByHash(newHash) != nullptr);` | **无超时、无重试上限**。`loadMem('noise_bed.wav')` 用的是**固定名**，只要上一局的 bed source 没被彻底 `disposeSound`（或同一局里重复 `loadMem`），名字哈希必然撞车，就进这个循环；只持 `sounds_mutex`，混音不受影响 |
| 每段新建流时的 `std::random_device` + `mt19937` | `Player::setBufferStream` / `registerSound`（每次调用都构造） | 熵源在受限会话/虚拟驱动环境里可能很慢；每次 `createSegment` 都付一次 |
| 设备 500 ms 空闲停机 → 每次 `play` 拉起 | `Player::resumeEngine` → `requestDeviceLifecycle(start)` → `performAudioDeviceStart`（失败会 `miniaudio_changeDevice` 重建 + 再试一次） | 蓝牙 HFP / Icom 虚拟声卡上重建可能反复失败；主线程在 `mDeviceLifecycleOperationMutex` 上排队，表现为 C 组那种「先算后等」 |
| 每段 `createSegment` → `disposeSource` 的 `sounds_mutex` 往返 | [audio_engine.dart#L96-L112](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/audio/audio_engine.dart#L96-L112) / [#L186-L200](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/audio/audio_engine.dart#L186-L200) | 一个 QSO 里每个片段都新建/销毁一个 source；pileup 一局 3 个呼号 + 多段 = 十几次锁往返，坏端点下每次都可能变慢 |

> 说明：这些是**代码里唯一符合「会自旋 + 不影响混音」**的位置；具体是哪一条必须靠栈（`~*kn`）判定，本次回传包缺 dumps（见 §6）。

### 2.3 机制 B（次因/放大项）：UI isolate 上的重计算

即便不是死循环，「启动练习」这一下在 UI isolate 上的同步工作量也不小，在 2 核机上会被放大：

| 工程 | 位置 | 代价 |
|---|---|---|
| 生成底噪 192 k 样本 × 6 遍（噪声、滤波、呼吸、交叉淡化、RMS、int16） | [audio_player.dart#L71-L92](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/audio/audio_player.dart#L71-L92)、[noise_bed.dart#L22-L110](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/audio/noise_bed.dart#L22-L110) | 本机 40 ms，本机可能 150–300 ms |
| pileup 装配：每呼号逐字符 asset → isolate 解码 → `concat` → `AudioTrainingEffects.apply`（**每样本一次 `sin` + 3 个 biquad + RNG**）→ `mixPileup`（**每样本 `tanh(exp)`**） | [contest_state_change_handler.dart#L475-L500](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/contest_run/new/contest_state_change_handler.dart#L475-L500)、[training_profile.dart#L166-L190](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/training/training_profile.dart#L166-L190)、[mix_pileup.dart#L8-L42](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/audio/mix_pileup.dart#L8-L42) | 单题 ≈ 100–300 ms 的整帧阻塞 |
| 开启训练时的 `ContestAnswerGenerator` 首次初始化：70 807 个呼号 `normalize + toSet + toList` | [contest_answer_generator.dart#L34-L38](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/contest_run/new/contest_answer_generator.dart#L34-L38) | 数十毫秒级，一次性 |

这些单独都不足以 12 s，但**每一条都是「在 UI 线程上同步做 DSP」**，与机制 A 叠加后正好构成「37% CPU 持续升高 → 超过 5 s → 未响应」的观感。

### 2.4 为什么表现为「有底噪 + 未响应」

```
点「启动练习」
  ├─ setTrainingProfile / startPlay   → 底噪 loadMem + play(looping)   ✔ 成功，之后一直在响
  ├─ createSegment + play（第一段呼号） → UI 线程同步 FFI
  │      └─ 若命中 §2.2 任一路径：不返回（自旋或等设备重建）
  ├─ UI isolate 停摆 ⇒ 定时器不跑 ⇒ 日志 buffer 永不再 flush、不出帧
  └─ platform 线程同样被占 ⇒ 窗口不泵消息 ⇒ Windows 5 s 后判「未响应」
同时：混音线程、WASAPI 回调与底噪 voice 都不在这条路径上 ⇒ 底噪继续以 8 s 周期循环
```

---

## 3. 底噪「每 8 秒一次起伏和爆音」（独立缺陷）

来自 §1.4 的实测，根因有三层：

1. **循环太短且完全确定**：整个 8.000 s 缓冲只由 `audioSeed` 决定，呼吸包络（3 与 7 个整周期）和 QRN 爆音位置都烘焙在里面。循环播放 = 每 8 s **原样**重放同一段「起伏 + 爆音」，人耳很容易抓到这种周期性。
2. **重采样**：引擎按 44.1 kHz 打开，素材 24 kHz，循环点跨重采样器相位，淡入区之外仍可能产生单样本级 click（flutter_soloud 5.2.3 的 changelog 里 `#602` 就是同类「每 512 样本块丢一个源样本导致 click」的修复）。
3. **QRN 音量**：Advanced 的 `qrnRate=0.70/s`、幅度 3–8 倍白噪，本身就像「爆音」；用户把它和接缝 click 一起感知为「每 8 s 一次」。

修复方向（不写代码）：

- 把「可被感知的重复」拆掉：缓冲拉长到 30–60 s，或改成 **两路等长缓冲交叉淡化循环**（相位错开半个周期），让 8 s 节拍消失；
- 让 QRN 的**时刻**来自播放期的随机源（或每局换 `audioSeed` 的派生），不要固化在单缓冲里；
- 循环点处理：把交叉淡化从 100 ms 提到 300–500 ms，或直接按引擎采样率（24 kHz `init`，见 §4 P3）生成，消除重采样接缝；
- 呼吸深度（0.12 + 0.06）可降到 0.08 + 0.04，减少「起伏」的存在感。

---

## 4. 修复方案（按优先级；本项只出方案，不写代码）

### P0 先把「卡在哪」钉死（纯诊断，1 天内可做）

现状的最大问题是：卡死时没有任何 UI 侧证据（日志 buffer 没 flush、dump 没栈）。补齐三样：

1. **运行期 UI 心跳看门狗**：复用启动期 `StartupTrace`/`ssb_boot_beat` 的机制，把心跳扩到运行期（每 1 s 一次，只写原子量）；原生侧（`startup_trace.cpp` / `exit_watchdog.cpp` 同款线程）发现心跳停跳 >5 s，就写一条 WARN 落盘 + 抓 `MiniDumpNormal` 到 log 目录。
   - 目的：下次用户一卡，包里直接有 `hang.dmp`，`~*kn` 一眼看到 UI 线程停在哪。
2. **关键路径立即落盘 + 计时**：`Training started`、底噪 `loadMem`/`play` 前后、每段 `setBufferStream`/`addAudioDataStream`/`setDataIsEnded`/`fadeVolume`/`play`/`stop`/`disposeSource` 前后各打一条 **WARN/立即 flush** 并带耗时（例：`audio.engine msg="play done" op=play segment=n durMs=…`）。
   - 目的：即使没有 dump，下一次反馈也能直接指出「卡在第 N 段的哪个调用、耗了多久」。
3. **卡死现场一键导出**：沿用 `tool/diagnostics/collect_windows_freeze.ps1`，但把「抓 dump」绑定到「检测到未响应」自动触发，并**随包附上 dumps 目录**（这次就没回传 `.dmp`，所以只能停在机制层）。

### P1 止血：让音频卡住 ≠ 整机卡死（本迭代）

| 序 | 改动 | 目的 | 影响面 |
|---|---|---|---|
| 1 | 开局时序解耦：先出界面/计时器/状态机，音频（底噪 + 首段）异步补齐；音频未就绪时状态机照常可玩（静音） | 把「整机假死」降级为「本局无声」 | 改 [contest_manager.dart#L337-L353](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/contest_run/new/contest_manager.dart#L337-L353) 时序；回归 `test/contest_run/*` |
| 2 | 音频控制面全部收进**专用 audio isolate**（现在只有 `loadMem` 走 compute）：`play`/`setBufferStream`/`addAudioDataStream`/`setDataIsEnded`/`fadeVolume`/`stop`/`disposeSource` 都投给它；UI 侧只发命令、不等待返回值（有结果再回调） | 引擎任何 stall 都只影响音频 | 面最大，建议单独立任务；与 [audio_output_probe_performance_design.md](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/docs/design/audio_output_probe_performance_design.md) §5 方案 D 一并评审 |
| 3 | 去掉设备 500 ms 空闲停机：`SoLoud.instance.setAudioDeviceIdleTimeout(null)`（会话期间保持设备运行） | 消除「每次 `play` 都异步重启设备 + 失败重建」这一整条不稳路径 | 一行配置；注意移动端功耗（桌面端无影响） |
| 4 | 每段音源改成**按内容复用**：同一段 PCM 的 source 只 `loadMem` 一次并缓存（或预先在待机期把字母/数字/常用片段 PCM 与 WAV 都解码好），一局里只做 `play` | 减少 `sounds_mutex` 往返与 `std::random_device` 构造；同时把「首次走原生路径」从 RUN 时刻挪走 | 改 `AudioEngine` 接口与缓存生命周期 |
| 5 | 所有等待改成有上下界：`_waitAudioNotPlaying` / `_waitUntilResumed` 加超时（超时→继续推进并记 WARN）；`AudioPlayer._startSegment` 在引擎未就绪/丢段时也要推进队列 | 消灭「等音频等到死」的次生路径 | 改 [contest_state_change_handler.dart#L592-L604](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/contest_run/new/contest_state_change_handler.dart#L592-L604)、[contest_operation_event_handler.dart#L489-L502](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/contest_run/new/contest_operation_event_handler.dart#L489-L502) |

### P2 治本：把重计算搬出 UI isolate

- `generateNoiseBedPcm`、`AudioTrainingEffects.apply`、`mixPileup`、`concatUint8List` 全部在 `workerManager` isolate 里算完再回传（现在只有 `wavToPcm`/`concat` 走了 isolate，DSP 全在 UI 线程）；
- 待机期预热：进入主界面后就把本局会用到的底噪、字母/数字 PCM 解码并缓存（`loadMem` 也提前做），RUN 时只剩 `play`；
- 目标：单次会话启动的 UI 线程同步预算 **< 16 ms**（一帧），任何一次音频操作 **< 8 ms**。

### P3 环境适配（这台机器专门要的）

- `SoLoud.init` 显式传 `sampleRate: 24000`，与素材一致，消掉实时重采样与其接缝 click（同时缓解 §3）；
- 桌面端默认 `lowLatency: false`（2048 缓冲已经够用），避免 15 W 双核机上用低延迟周期；
- 检测到**虚拟/蓝牙端点**（Icom Virtual、Oray、`Hands-Free AG`）时提示用户切到真实扬声器，或提供「安全音频模式」（更小 buffer、无 QSB/SNR 后处理）；
- 设备/端点变化（蓝牙 Stereo ↔ Hands-Free）期间禁止开局，等端点稳定 1–2 s 再起。

### P4 底噪修复

按 §3 的四条改：拉长/双缓冲循环、QRN 时刻不固化、淡化加长或按 24 kHz 生成、呼吸深度收敛。

---

## 5. 验证与验收

| 场景 | 期望 |
|---|---|
| 同上机器、同上设置，连续开局 20 次 | 无「未响应」；UI 线程单次同步阻塞 < 16 ms；启动到首段音频 < 1 s |
| `SSB_RUNNER_DISABLE_AUDIO=1` | 可正常完成一局（静音），状态机能推进（补 P1-5 后成立） |
| 手动把默认输出在蓝牙 Stereo / Hands-Free / Icom 虚拟之间切换后再开局 | 不卡死；最差只出现「本局无声」的提示 |
| 人为在音频 isolate 内注入 5 s 阻塞（调试开关） | UI 仍可操作，日志继续，5 s 后提示音频不可用 |
| 底噪试听（`dart run tool/noise_bed_preview.dart`） | 连续听 2 min 听不出 8 s 周期；无接缝 click |
| 观测指标 | 新增 `audio.engine` 每调用耗时、UI 心跳间隔直方图、`stall>1s` 计数，全部进日志/诊断包 |

---

## 6. 待确认（本次证据缺口）

- [ ] **线程栈**：`dumps/hang_14776.dmp`、`hang_13688.dmp`、`hang_1580.dmp` 未随包提供（本机无 cdb）。需要在 WinDbg 打开后跑 `~*kn`，确认 UI 线程是否停在 `flutter_soloud_plugin.dll` 的哪个函数、以及持 `sounds_mutex` / `mDeviceLifecycleOperationMutex` 的是谁。
- [ ] 卡死那一刻 `sounds` 向量长度（`dx @$sounds`），判断 `registerSound` 哈希重试是否真的死循环。
- [ ] 卡死时设备是否已 `stopped`（500 ms 空闲停机）以及 `performAudioDeviceStart` 的失败次数。
- [ ] 是否只在「蓝牙 / 虚拟声卡为默认端点」时复现（可用 P3 的端点切换快速验证）。

---

## 7. 附录：关键代码位置

| 主题 | 位置 |
|---|---|
| 开局时序（日志 → 底噪 → 首题） | [contest_manager.dart#L297-L381](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/contest_run/new/contest_manager.dart#L297-L381) |
| 底噪启动/重试 | [audio_player.dart#L100-L127](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/audio/audio_player.dart#L100-L127) |
| 片段创建/播放/看门狗 | [audio_player.dart#L261-L372](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/audio/audio_player.dart#L261-L372) |
| 引擎 FFI（全部同步） | [audio_engine.dart#L82-L200](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/audio/audio_engine.dart#L82-L200) |
| 底噪 DSP / 循环接缝 | [noise_bed.dart#L22-L114](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/audio/noise_bed.dart#L22-L114) |
| 每样本 DSP（QSB + SNR + 重采样） | [training_profile.dart#L166-L200](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/training/training_profile.dart#L166-L200) |
| pileup 混音 | [mix_pileup.dart#L8-L42](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/audio/mix_pileup.dart#L8-L42) |
| 音频日志缓冲（INFO 2 s 延迟） | [app_logger.dart#L84-L117](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/logging/app_logger.dart#L84-L117) |
| 启动期心跳看门狗（仅启动期） | [startup_trace.cpp](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/windows/runner/startup_trace.cpp)、[boot_beat.dart](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/logging/boot_beat.dart) |
| 原生音频探针（平台线程） | [audio_output_probe.cpp](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/windows/runner/audio_output_probe.cpp) |
| 取证脚本 | [collect_windows_freeze.ps1](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/tool/diagnostics/collect_windows_freeze.ps1) |
