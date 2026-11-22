# Windows「启动练习后界面假死、只剩底噪」根因分析

> 状态：分析完成，**未改代码**，待决策后实施。
> 版本：`0.3.0+300008`，Windows 10 Pro 19045 x64 / 4 核。
> 修订 v2：核对 flutter_soloud **5.2.3** 源码后，重写 §1.4 与 §2.1（原稿「音频线程独立存活」的推理不成立，见 §1.4）。
> 证据来源：`debug/ssb-runner-diagnostics-20261116-152732/`（`diagnostic-summary.txt` + `logs/latest.log`，共 189 行，含 4 次进程启动）。
> 用户反馈原文：**「点启动练习后，能听到背景沙沙的噪音，但完全不动，点击无反应，一会 WINDOWS 就提示程序无反应。」**

---

## 0. 结论摘要

| # | 问题 | 结论 | 性质 |
|---|---|---|---|
| 1 | 现象是什么 | 不是卡顿，是 **Dart UI isolate 被一次同步原生调用永久阻塞**。但「音频线程仍存活」推不出来，见 §1.4 | 硬阻塞 |
| 2 | 阻塞发生在哪 | 开局 2 s 内 UI isolate 上唯一的同步原生调用就是 flutter_soloud 的 FFI：噪声床已起 ⇒ 阻塞点在其后、首个呼号片段的 `setBufferStream` / `play` 一带 | 高置信 |
| 3 | 为什么会永久阻塞 | 这些 FFI **没有超时、无法从同一 isolate 打断**；本机音频端点本身不健康（`soloud_init` 2104 ms vs 同机基线 238–385 ms）。但 5.2.3 已把设备 start/stop 移到调度线程，所以「设备启动把 UI 堵住」这条旧解释不成立，卡点须落在 §2.1 的三类之一 | 中等置信 |
| 4 | 为什么日志什么都没留 | 日志 INFO 级别为 2 s 缓冲写；`Training started` 在噪声床启动前发出，却没落盘 ⇒ 事件循环在 ≤2 s 内停摆 | 可证伪的硬证据 |
| 5 | 结构性缺陷 | SoLoud 全部控制面调用都在 UI isolate 上（只有 `loadMem` 走 `compute`），引擎一次卡顿 = 整机假死；且启动期之外没有任何 Dart 心跳看门狗 | 设计层面 |

---

## 1. 证据链

### 1.1 日志里发生了什么（latest.log 全文 4 个会话）

| 会话 | 启动 | 结束 | 结果 |
|---|---|---|---|
| A | 01:02:48 | 01:03:33 `exit requested` | 正常退出（`dxcc loaded source="bundled"`，DB 为空，属全新库） |
| B | 01:04:18 | 01:04:58 `exit requested` | 正常退出（`dxcc loaded source="db"`） |
| **C** | 01:05:02 | **无任何结束记录** | 启动完成后日志直接断流 |
| **D** | 07:26:50 | **无任何结束记录** | 同上，且本次启动异常慢 |

- 四次启动中**没有任何一条** `Training started`、`Answer served`、`QSO logged`——即这份日志里从未出现过成功的开局记录。
- A、B 有 `exit requested`，说明退出流程能跑完（Dart 存活）；C、D 没有，说明进程是被强杀或仍挂在后台。

### 1.2 关键推论：`Training started` 缺失 ⇒ isolate 在 2 秒内停摆

开局顺序（[contest_manager.dart#L297-L345](../../lib/contest_run/new/contest_manager.dart#L297-L345)）：

```text
L297  log.info('Training started')        ← 先写日志
L337  _audioPlayer.setTrainingProfile(…)  ← 生成噪声 PCM（纯 Dart，不发声）
L345  _audioPlayer.startPlay()            ← 才真正启动噪声床（异步）
```

用户听到沙沙声 ⇒ L345 已执行、且噪声床的 `loadMem` + `play` 已成功；因此 L297 那条日志**必然已经发出**。

而日志实为缓冲写：[app_logger.dart#L84-L117](../../lib/logging/app_logger.dart#L84-L117) 使用 `AdvancedFileOutput`，INFO 走 `maxDelay: 2s` 的定时 flush，只有 WARN/ERROR 立即落盘。latest.log 的最后一条是 D 会话的 `07:26:52.796 application ready`，之后一条都没有。

> **推论（本报告的核心证据）**：`Training started` 发出后 ≤2 s 内，Dart 事件循环不再运行，缓冲再没被 flush 过。
>
> 这排除了「await 了一个永不返回的 Future」（定时器照跑、日志照写），只能是一次**同步阻塞**。

### 1.3 没有崩溃记录

`log.error/fatal` 会立即落盘并追加 context dump（[app_logger.dart#L248-L282](../../lib/logging/app_logger.dart#L248-L282)、[#L338-L357](../../lib/logging/app_logger.dart#L338-L357)）。日志中一条都没有 ⇒ 不是异常、不是 native 崩溃，而是**挂起**。

### 1.4 「听得见底噪」不能证明引擎活着

原稿这里是「噪声床是 looping 音源，由 miniaudio/WASAPI 线程持续喂帧。Dart 卡死不影响混音线程 ⇒ 有声音、没界面」。前半句对，结论**不成立**，分三层看：

**(1) 播放面和 FFI 控制面确实是两条路。** 底噪来自 [audio_engine.dart#L114-L152](../../lib/audio/audio_engine.dart#L114-L152) 的 `loadMem`：整个 8 s WAV 解码进内存，`play(looping: true)` 之后由设备回调逐块渲染，`Wav::getAudio` 只是一次内存拷贝。这条路不需要 Dart，也不需要任何 `Player` 级锁。

**(2) 但「混音器抢不到锁就输出静音」把结论反转了。** v5.2.3 的设备回调是

```cpp
// src/soloud/src/backend/miniaudio/soloud_miniaudio.cpp L1110-L1124
if (SoLoud::Thread::tryLockMutex(soloud->mAudioThreadMutex) != 0) {
    std::memset(pOutput, 0, frameCount * outChannels * sizeof(float));
    return;   // 拿不到锁：本块输出静音
}
soloud->mix((float *)pOutput, frameCount);
```

（render-ahead 环默认关闭，`renderAheadFrames ?? 0`，所以走的就是这条 try-lock 直混路径。）于是两种「音频互斥量」相关的卡死都与持续底噪矛盾：

- UI 线程**持着** `mAudioThreadMutex` 卡住 ⇒ 一个设备周期（约 10–20 ms）内底噪消失；
- UI 线程**在等** `mAudioThreadMutex` ⇒ 说明混音线程自己持锁不放，混音已停摆，同样没有新声音。

而每 voice 的 `setVolume` / `fadeVolume` / `setPause` / `setLooping` / `stop(handle)` 都会 `lockAudioMutex_internal()`（`src/soloud/include/soloud_internal.h` L124-L127 的 `FOR_ALL_VOICES_PRE`），也就是开局路径上最可能阻塞的调用恰好都属于这一类。

**(3) 所以只有两种自洽解释**，二者靠耳朵和日志都分不开：

| 解释 | 底噪在响的原因 | UI 阻塞点 |
|---|---|---|
| A. 混音仍在跑 | 床由设备线程真在渲染 | 卡在混音线程**不需要**的锁/路径：`sounds_mutex`、设备生命周期锁，或根本不在音频域 |
| B. 混音已停摆 | Windows 音频引擎在客户端停喂后重复最后一个缓冲区；宽带噪声被重放后听感仍是一条"沙沙" | 任意音频 control-plane 调用（等一把永不放的锁） |

> **结论**：底噪只证明「init 成功、床被 play 过、之后设备渲染过一段」，不能证明混音线程此刻在跑，更不能证明 FFI 控制面可用。§1.5 的机器环境结论与 §1.2 的日志结论不受影响。

**一个免费判别**：底噪本身有结构 —— 8 s 循环、每循环 3 与 7 个周期的"呼吸"包络、平均约每 3 s 一次 QRN 爆音（[noise_bed.dart#L22-L110](../../lib/audio/noise_bed.dart#L22-L110)）。若真在循环播放，爆音与呼吸会以 8 s 为周期重复；若是完全恒定、毫无起伏的一条"沙沙"，更像端点重放末缓冲，即解释 B。

### 1.5 本机音频栈本身不健康

同一份日志内可对比：

| 指标 | A（01:02） | B（01:04） | C（01:05） | **D（07:26）** |
|---|---|---|---|---|
| `controller_us`（引擎+VM 启动） | 2 840 068 | 2 079 934 | 2 136 746 | **11 859 898** |
| `process_to_main_ms` | 2 859 | 2 097 | 2 152 | **11 905** |
| `BOOT 06 soloud_init` | 290 ms | 385 ms | 238 ms | **2 104 ms** |
| 启动看门狗 | `native_timeout=false` | false | false | **`native_timeout=true`** |

即便按同机基线比较，D 会话的引擎初始化也慢了 **5–9 倍**，且触发了原生启动超时。WASAPI 端点打开/枚举在这个环境里已经处于「很慢」状态；这类慢在驱动/蓝牙/HDMI/虚拟声卡异常时极易退化为永久阻塞。

---

## 2. 根因机制

### 2.1 阻塞点候选（按 5.2.3 的真实锁拓扑重排）

开局 2 s 内 UI isolate 上的同步原生调用只有 flutter_soloud 的 FFI，这一点不变；但 5.2.3 已经和原稿假设的旧版不同：

| 事实（v5.2.3） | 出处 | 对原稿的影响 |
|---|---|---|
| 设备 start/stop 由 lifecycle 调度线程执行；`play()` 只 `resumeEngine()` 投递请求，源码注释写明 "play() deliberately does not wait for this mutex" | `src/player.cpp` L1610-L1630、L2313-L2382、L1805-L1817 | **原稿候选 B 不成立**：`play` 不会因为设备重开而阻塞 UI |
| 长文件解码已移出引擎锁，`loadMem` 在 `compute` isolate 执行 | CHANGELOG 5.2.2；`lib/src/soloud.dart` L1472 | 「解码持 `sounds_mutex` 卡 UI」不成立；但 `registerSound` 仍要 `sounds_mutex` |
| 每 voice setter 都要 `lockAudioMutex_internal()` | `src/soloud/include/soloud_internal.h` L124-L127 | 这些调用会等混音线程让出锁（正常 <20 ms） |
| 设备回调 tryLock 失败即输出静音（§1.4） | `soloud_miniaudio.cpp` L1110-L1124 | 「引擎已死」与「仍有底噪」只能二选一，或证明底噪是重放 |
| BufferStream 的 `addData` 永不阻塞（满了就少写） | `src/audiobuffer/buffer.h` L66-L110 | 「喂数据把 UI 卡住」被排除 |

于是候选收敛为三类，都需要同一份转储来分：

| 候选 | 机制 | 与「有底噪」是否自洽 |
|---|---|---|
| **1. `sounds_mutex` 被长期持有** | 另一个 Player API 调用者持有该锁：`compute` isolate 上的 `loadMem`（`registerSound` 入表）、或正在析构 `ActiveSound`/`BufferStream` 的线程。UI 的 `setBufferStream`/`addAudioDataStream`/`setDataIsEnded`/`findByHash` 全部要它 | 是：混音器从不碰这把锁，床照常渲染 |
| **2. 混音/设备线程停摆** | 设备线程卡在 WASAPI 渲染循环（`GetBuffer`/`ReleaseBuffer`/设备事件）里，`mix()` 再不返回，`mAudioThreadMutex` 永不放 | 表面矛盾，实为端点重放末缓冲（§1.4 解释 B） |
| **3. 与音频无关** | 日志 flush 的同步写、资产 IO、平台通道/DB 的同步等待。原稿 §3 只排除了「await 卡住」这一形态，没排除同步 IO 本身卡住 | 是 |

补充一点原稿没写到的时序细节：`_startSegment` 里**先** `_duckBedFor`（`fadeVolume`，要 `mAudioThreadMutex`）**再** `start()`（[audio_player.dart#L313-L328](../../lib/audio/audio_player.dart#L313-L328)）。所以候选 2 下 UI 会卡在片段真正开始播放之前——这与「从未听到呼号」完全吻合。

本项目自己的设计文档已记录过这个量级：[audio_output_probe_performance_design.md](audio_output_probe_performance_design.md) §2.3 指出「FFI 直接在 UI isolate 上同步执行」是风险量级不同的根本原因；§5 方案 D 因「`SoLoud.instance` 是主 isolate 单例，只能隔离一半」而搁置了 isolate 化。

### 2.2 为什么表现为「只剩底噪 + Windows 未响应」

- 混音线程独立运行（或 WASAPI 反复重放最后一段缓冲）→ 听感上是一条不变的沙沙声；
- UI isolate 停摆 → 不出帧、不处理输入 → 界面「完全不动、点击无反应」；
- 窗口持续 5 s 不响应 → Windows 标记「程序无反应」。

### 2.3 与「重开一次还是卡」的关系

C、D 两次会话都是「启动完成 → 点 RUN → 断流」。若 C 的进程被强杀，D 的启动仍慢到 12 s，说明机器的音频/磁盘环境本身处于高压状态，**每次点 RUN 都会重新踩同一个坑**，不是偶发。

---

## 3. 排除项（为什么不是别的）

| 候选 | 为什么排除 |
|---|---|
| 平台线程卡在 WASAPI COM 探测 | 只会阻塞窗口输入与插件通道，**Dart 定时器照跑、日志会写出来**；与「日志完全断流」矛盾。探针实现见 [audio_output_probe.cpp](../../windows/runner/audio_output_probe.cpp) |
| Dart 死循环 / 大计算（出题、DXCC 查表、噪声生成、混音） | 全为有限循环（`generateAnswer` 的 Fisher-Yates 有上界、`_walkBack` 逐字符回退、`mixPileup` 按样本数线性），且日志同样会 flush |
| DB / drift / worker isolate 卡住 | 均为 `await`，界面不冻结；且 `_persistRunStartHeader` 在噪声床之前，若它卡住则听不到底噪 |
| flutter_soloud `loadMem` 的 `compute` 入口被 AOT 裁剪 | `_loadMem` 已带 `@pragma('vm:entry-point')`；且床能响说明该路径成功 |
| 崩溃 / 未捕获异常 | 无 `error`/`fatal` 记录；崩溃报告器会立即落盘 |

---

## 4. 解决方案

### 第 0 步：先拿决定性证据（不改代码）

> **已提供一键取证脚本**：[tool/diagnostics/collect_windows_freeze.cmd](../../tool/diagnostics/collect_windows_freeze.cmd)（双击运行，同目录的 [collect_windows_freeze.ps1](../../tool/diagnostics/collect_windows_freeze.ps1) 负责实际逻辑）。它把下面三件事串成一次向导，并把结果打包成桌面上的一个文件夹/zip：A 组无音频复现、B 组正常复现 + 转储、C 组换端点复现。脚本**不安装软件、不改注册表、不需要管理员**；转储为 `MiniDumpNormal`（线程栈 + 模块表，几 MB）。
>
> 产物结构：`answers.txt`（每组结论）、`system-info.txt`（OS/CPU/内存/音频端点/残留实例）、`dumps\hang_<pid>.dmp` + `threads-<pid>.txt` + `stacks_<pid>.txt`（有 cdb 时）、`logs\`、`boot-traces\`、`prefs\`、`session.txt`（控制台转录）。

三件事本身（手工也能做，脚本只是自动化）：

0. **零成本两问（不用脚本，先做这个）**：
   - **听底噪有没有结构**：真在循环播放时，QRN 爆音与"呼吸"起伏会以 8 s 为周期重复；若是一条完全没有起伏的恒定"沙沙"，说明混音已停摆、声音是端点重放末缓冲（§1.4）。
   - **看卡住时的 CPU**：任务管理器里该进程若有一个核被吃满 100%，指向忙等/自旋（候选 2 的一种）；若接近 0%，是纯阻塞（等锁或等 IO，候选 1/3）。
1. **隔离音频变量**：PowerShell 设 `$env:SSB_RUNNER_DISABLE_AUDIO=1` 后启动（开关见 [main_app.dart#L673-L697](../../lib/ui/main_app/main_app.dart#L673-L697)），再开一局。若能正常练习 ⇒ 音频路径即唯一变量。
2. **抓挂起现场**：卡住后抓转储（脚本用 procdump，缺失时回退 `rundll32 comsvcs.dll,MiniDump <pid> <file> mini`，与 [.github/scripts/smoke-evidence.ps1](../../.github/scripts/smoke-evidence.ps1) 同一手法），WinDbg 打开后 `~*kn` 看各线程栈。按 §2.1 的三类读栈：
   - Dart isolate 线程停在 `flutter_soloud_plugin.dll` + 一把 `std::mutex`/`recursive_mutex` 的 `WaitForSingleObject` 上，且旁边线程正在 `Player::registerSound`/析构 → 候选 1；
   - 有线程停在 `ma_device_*` / `IAudioClient::*` / `WaitForSingleObjectEx` 且 `mix()` 在其下方 → 候选 2；
   - 栈全在 `dart:` / io 上，或日志/资产路径 → 候选 3。
3. **换输出端点复现**：改用内置扬声器（断开蓝牙 / HDMI / 虚拟声卡）再试。若不再复现 ⇒ 是特定驱动端点的 stall，而非纯插件缺陷。

读结果的方法：

| `answers.txt` 组合 | 含义 | 下一步 |
|---|---|---|
| `A=ok`、`B=freeze-reproduced` | 冻结只由音频引起 | 直接看 B 组转储的线程栈，按第 2 步第 3–4 项修 |
| `A=frozen-but-window-responsive` | 与音频无关，属另一类阻塞 | 重新评估根因（§1 的推论需修正） |
| `C=no-freeze` | 与输出端点强相关 | 优先按「驱动/端点」处理，并补引擎超时兜底 |
| `leftover_instances=closed` 后仍慢 | 残留实例不是启动慢的原因 | 保留 §1.5 的机器环境结论 |

### 第 1 步：用户侧规避

- 按第 0.1 条以「无音频模式」练习；
- 或换默认输出设备、避开蓝牙/虚拟声卡切换时开局。

### 第 2 步：代码层修复（按优先级）

| 序 | 改动 | 目的 |
|---|---|---|
| 1 | **启动后的 Dart 心跳看门狗**：现有只有启动期 `StartupTrace` 与退出期 `exit_watchdog`；补一条 UI isolate 停跳 5 s 即由**原生线程**写 warn + `MiniDumpWriteDump` | 本次日志缺最后 2 s、无法定位，就是缺这个 |
| 2 | **关键日志即时落盘**：`Training started`、噪声床开始/成功、首个片段 创建/播放 改为立即 flush；并加 `contest.audio` 标记在每个引擎调用前后 | 下次用户再报，直接指出卡在哪个调用 |
| 3 | **音频启动不得阻塞会话**：开局先出界面与状态机，音频异步补齐；同步 FFI 无法在同 isolate 里设超时，所以「超时」只能由**另一个 isolate 的看门狗**判定（心跳停跳即停床、降级静音并提示「音频引擎无响应」） | 把「整机假死」降级为「本局无声」 |
| 4 | **结构修复（治本）**：把 SoLoud 控制面（`play` / `setBufferStream` / `fadeVolume` / `stop`）收进专用 audio isolate（现在仅 `loadMem` 走 `compute`）。重新评估 [audio_output_probe_performance_design.md](audio_output_probe_performance_design.md) §5 方案 D 的取舍 | 引擎 stall 只影响音频，永不冻结界面 |
| 5 | **开局预热**：呼号字母/数字 PCM 与噪声床在待机期解码并缓存，RUN 时只做 `play` | 把「首次走原生路径」从 RUN 时刻挪走 |
| 6 | **引擎初始化兜底**：`SoLoud.init` 加超时，失败即进「无音频模式」并在 UI 明示 | 本机 `soloud_init` 2.1 s / 原生启动 12 s，初始化同样可能卡 |

约束：第 1–2 项是纯诊断，不影响功能；第 3 项改开局时序，需回归 `test/contest_run/*` 与音频相关用例；第 4 项影响面最大，建议单独任务评估。

---

## 5. 待确认

- [ ] 底噪是否有 8 s 周期的 QRN 爆音/呼吸起伏（判定混音线程是否还在跑，见 §1.4）；
- [ ] 冻结期间该进程的 CPU 占用（单核 100% = 忙等；≈0% = 等锁/等 IO）；
- [ ] `SSB_RUNNER_DISABLE_AUDIO=1` 下能否正常完成一局（判定是否音频独占问题）；
- [ ] 进程转储中 Dart isolate 线程、混音/设备线程、以及持 `sounds_mutex` 的线程的实际栈帧；
- [ ] 换输出端点（内置扬声器 / 关闭蓝牙）后是否复现；
- [ ] 若第 0 步都指向音频，再决定第 4 项（audio isolate）是否进入本迭代。

---

## 6. 附录：关键代码位置

| 主题 | 位置 |
|---|---|
| 开局时序（日志 → 噪声床 → 首个答案） | [contest_manager.dart#L297-L381](../../lib/contest_run/new/contest_manager.dart#L297-L381) |
| 噪声床的启动与重试 | [audio_player.dart#L100-L127](../../lib/audio/audio_player.dart#L100-L127) |
| 片段创建 / 播放 / 看门狗 | [audio_player.dart#L261-L372](../../lib/audio/audio_player.dart#L261-L372) |
| SoLoud 实现（全部同步 FFI） | [audio_engine.dart#L82-L201](../../lib/audio/audio_engine.dart#L82-L201) |
| 噪声床 PCM 生成（纯 Dart，约 192k 样本） | [noise_bed.dart#L22-L110](../../lib/audio/noise_bed.dart#L22-L110) |
| 日志缓冲写（INFO 2 s 延迟） | [app_logger.dart#L84-L117](../../lib/logging/app_logger.dart#L84-L117) |
| 启动期心跳看门狗（仅覆盖启动） | [startup_trace.cpp](../../windows/runner/startup_trace.cpp)、[main.dart#L80-L96](../../lib/main.dart#L80-L96) |
| 音频探针及其开销分析 | [audio_output_probe.cpp](../../windows/runner/audio_output_probe.cpp)、[audio_output_probe_performance_design.md](audio_output_probe_performance_design.md) |
