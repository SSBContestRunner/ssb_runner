# Windows「启动练习后界面假死、只剩底噪」根因分析

> 状态：v4 根因已确认，P1–P3 已实施。未对 0.3.0 执行 P0 热修（[#86](https://github.com/SSBContestRunner/ssb_runner/pull/86)）。
> 版本：`0.3.0+300008`（`v0.3.0-alpha08`，Windows 10 Pro 19045 x64，Intel Core i5-7300U，2 核 4 逻辑核）。该缺陷同样存在于已发布的 `v0.3.0`（`0.3.0+300009`）。
> 证据：
> - 2026-12-06 第三次取证包：`debug/SSB-Runner-诊断-20261206-161249(1)/`（`answers.txt`、`freeze-A/B/C.txt`、`dumps/hang_*_{A,B,C}.dmp`、`dumps/threads-{A,B,C}.txt`、`logs/latest.log`、`prefs/shared_preferences.json`、`system-info.txt`）；
> - 2026-11-26 第二次取证包：`debug/dianosis/`（`answers(3).txt`、`threads-*.txt`、`session(4).txt`、`system-info(3).txt`、`latest.log`）。

---

## 0. 结论摘要

| # | 问题 | 结论 | 状态 |
|---|---|---|---|
| 1 | 真正根因是什么 | **`worker_manager 7.2.9` 在 `dynamicSpawning: true` 下的微任务自旋死循环（microtask starvation spin-loop）**，将 Windows 平台/UI 线程永久锁死在单核 100% CPU | **已实锤** |
| 2 | 是否与 `flutter_soloud` / 音频驱动 / 蓝牙 / Icom 虚拟声卡有关 | **无关**。关闭音频的 A 组（0 条 `flutter_soloud_plugin.dll` 线程）同样硬冻结，且三份 `.dmp` 栈中没有任何一帧在 `flutter_soloud_plugin.dll` | **已排除（推翻 v3）** |
| 3 | 为什么旧包表现「界面假死、只剩 8 s 周期底噪」 | 音频底噪在 `startPlay()` 时先于题目录音加载启动，由独立 SoLoud 原生混音线程持续循环播放；紧随其后的 `PlayPileup` 并发加载把主 Isolate 锁死在 `worker_manager` 微任务自旋中，导致窗口不泵消息（5 s 后「未响应」）、日志 `Timer` 停摆 | **已闭合** |
| 4 | `main` 当前状态 | `d78a398`（PR #77）已通过 `dynamicSpawning: false` 绕开 `worker_manager` 死循环，并已重构 8 s 底噪；但尚未发版至 Windows 正式包 | **部分缓解** |
| 5 | 修复措施（已实施） | **P1** 自研固定 `ComputePool` 彻底替换 `worker_manager`（消除单核 0 worker 挂起与 isolate 异常退出不响应隐患）并移除 `concatUint8List`/`wavToPcm` 无意义跨 isolate 往返；**P2** 补齐并发/单核/无声开局/日志落盘回归测试；**P3** `INFO` 里程碑日志立即落盘 | **P1–P3 已实施** |

---

## 1. 2026-12-06 实锤证据链

### 1.1 A/B/C 三组全部硬冻结（关音频也卡死）

[answers.txt](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/debug/SSB-Runner-诊断-20261206-161249(1)/answers.txt) 与 [freeze-A.txt](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/debug/SSB-Runner-诊断-20261206-161249(1)/freeze-A.txt)、[freeze-B.txt](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/debug/SSB-Runner-诊断-20261206-161249(1)/freeze-B.txt)、[freeze-C.txt](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/debug/SSB-Runner-诊断-20261206-161249(1)/freeze-C.txt)：

| 组别 | 环境/配置 | 窗口状态 | 主线程 CPU（2 s 采样增量） | `flutter_soloud_plugin.dll` 线程数 |
|---|---|---|---|---|
| A（`SSB_RUNNER_DISABLE_AUDIO`） | 跳过 SoLoud 与音频监控 | `responding=False` `isHungAppWindow=True` | `8.781 s`（**`+1.984 s`**，Running） | **0 条**（[threads-A.txt](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/debug/SSB-Runner-诊断-20261206-161249(1)/dumps/threads-A.txt)） |
| B（正常模式） | 默认输出设备 | `responding=False` `isHungAppWindow=True` | `8.547 s`（**`+1.953 s`**，Running） | 3 条均 Wait（[threads-B.txt](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/debug/SSB-Runner-诊断-20261206-161249(1)/dumps/threads-B.txt)） |
| C（内置扬声器） | Realtek 扬声器 | `responding=False` `isHungAppWindow=True` | `8.734 s`（**`+1.906 s`**，Running） | 3 条均 Wait（[threads-C.txt](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/debug/SSB-Runner-诊断-20261206-161249(1)/dumps/threads-C.txt)） |

A 组连 `SoLoud.init` 都未执行（见 [latest.log#L797](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/debug/SSB-Runner-诊断-20261206-161249(1)/logs/latest.log#L797)），主线程依然满核自旋并触发「未响应」，直接否决了 v3「卡在音频控制面 FFI」的假设。

### 1.2 三份 Minidump 栈重建 + `app.so` 反汇编定位

对 `hang_13744_A.dmp`、`hang_6636_B.dmp`、`hang_11856_C.dmp` 的 Thread #0 进行 RBP 栈帧重建，三者在 Dart AOT 中的 **16 层调用栈逐偏移量完全一致**（入口均来自 `flutter_windows.dll+0x7fdf8b` → Dart AOT `InvokeDartCode` 桩）。

将偏移对齐到 `v0.3.0-alpha08`（`0.3.0+300008`）发布包中的 `data/app.so`（`entry_stub = 0x0093288f`，全部 20/20 个返回地址前均为 `CALL` 指令）并反汇编栈顶热帧：

| `app.so` 偏移 | 相对 `entry_stub` | 对应源码符号（`worker_manager-7.2.9`） | 说明 |
|---|---|---|---|
| `0x006c4238`（`ret 0x006c43c2` / `0x006c43d0`） | `entry-0x26e4cd` / `entry-0x26e4bf` | `_Executor._ensureWorkersInitialized()`（`executor.dart:170-195`） | 在第 192 行 `await freeWorker?.initialize()` 后进入第 193 行 `_schedule()` |
| `0x006c4cdc`（`ret 0x006c4d87`） | `entry-0x26db08` | `_Executor._schedule()`（`executor.dart:197-227`） | `availableWorker == null` 时调用 `_ensureWorkersInitialized()` |
| `0x0092ea60` | `entry-0x3d62` | Dart AOT `SuspendStub` | `async` 挂起桩，供 `await freeWorker?.initialize()` 分配 `_SuspendState` |

- **A/B 组**：快照瞬间正处于 `_ensureWorkersInitialized ↔ _schedule` 微任务循环内部的 Dart AOT 指令执行中。
- **C 组**：栈顶落入 `flutter_windows.dll` → `ntdll.dll+0x9e3e4`，正是该自旋循环每次迭代分配 `_SuspendState`/闭包触发 Dart VM 并发 GC 等待时的瞬时快照，完整解释了 11-26 C 组「累计 5.81 s CPU 但瞬间处于 Wait」的观测。

---

## 2. 精确触发机制

`worker_manager 7.2.9` 的两处实现叠加触发了不可恢复的微任务饥饿死循环：

1. **硬件核数 × 并发度刚好撞线**：
   - `processors_io.dart` 定义 `numberOfProcessors => Platform.numberOfProcessors - 1`。
   - 用户机器 i5-7300U 为 4 逻辑核，因此池容量固定为 **`3`**；
   - 用户配置为 `CQ-WPX + Pile-up + Advanced`（[shared_preferences.json](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/debug/SSB-Runner-诊断-20261206-161249(1)/prefs/shared_preferences.json)），每次开局进入 `WaitingSubmitCall` → `PlayPileup` 会通过 `Future.wait` 同时加载 **3 个呼号**，逐字符调用 `wavToPcm` → `workerManager.execute(...)`。
2. **启动期池空转**：
   - `0.3.0+300008` 启动时调用 `workerManager.init(dynamicSpawning: true)`；启动完成后 `_queue` 为空，刚启动的 1 个 worker 立即被 `kill()`，进入主界面时 3 个 worker 均未初始化。
3. **点击「启动练习」后的微任务自旋**：
   - 先调用 `_audioPlayer.setTrainingProfile` + `_audioPlayer.startPlay()`（在 B/C 组中，SoLoud 独立混音线程先一步成功起播 8 s 底噪）。
   - 紧接着 `PlayPileup` 并发提交多路 `workerManager.execute(...)`，迅速让池内全部 3 个 worker 处于 `initializing == true`（或部分已接活 `taskId != null`、其余仍在 `initializing == true`）。
   - 只要在**无已初始化且空闲的 worker、至少 1 个 worker 仍在 `initializing`、且已无未启动 worker** 的瞬间再次进入 `_schedule()`（`executor.dart:197-204`）：
     1. `availableWorker` 为 `null`，调用 `_ensureWorkersInitialized()`；
     2. `_pool.every((w) => w.taskId != null)` 为 `false`（因为 `initializing` 中的 worker 其 `taskId` 为 `null`）；
     3. `freeWorker`（要求 `!initialized && !initializing`）也为 `null`；
     4. 执行 **`await freeWorker?.initialize()` 等价于 `await null`**，立即向 Dart **microtask queue** 投递续体，接着第 193 行再次调用 `_schedule()`，形成**无限同步微任务循环**。
4. **为何永久不可恢复**：
   - Dart 事件循环必须**清空整个微任务队列**后才会轮询 `ReceivePort`、`Timer` 与平台消息队列。
   - 正在 `Isolate.spawn` 的后台 isolate 即便已经就绪，其 `SendPort` 回执**永远无法被主 isolate 接收**，因此 `initializing` 状态永远无法变成 `initialized`；
   - `AppLogger` 的 2 s 定期 flush `Timer` 永远不再执行，导致日志在 `boot timeline` 或 `Training started` 后断流（见 [latest.log#L914](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/debug/SSB-Runner-诊断-20261206-161249(1)/logs/latest.log#L914)）；
   - Windows 主线程停止泵送窗口消息，5 秒后系统标记「未响应」，CPU 占用维持在 ~37%（1 核 100% = 25% + GC/音频混音 ≈ 12%）。

### 与 2026-11-26 历史实测的统一解释

- **为何 11-26 A 组仅停顿而未硬冻结**：属于 `Isolate.spawn` 耗时与并发提交之间的竞态窗口；11-26 A 组中至少一个 isolate 抢先在自旋形成前返回了 `SendPort`，而 12-06 A 组落入了竞态窗口。
- **为何高核数开发机不易复现**：8–16 核机器池容量为 `7–15`，3 路并发呼号通常无法同时把所有未启动 worker 耗尽。
- **为何音频底噪看似每 8 秒起伏爆音**：旧版 `0.3.0+300008` 使用 8 s 确定性循环底噪缓冲（已由 PR #77 重构为 24 s / `SsbBasebandSimulator`），与本次卡死属两个独立问题；SoLoud 混音线程与主线程相互独立，因此在主线程卡死后仍照常循环播放。

---

## 3. 修复方案与对 v3 提案的修订

### 已废止的 v3 提案（不再执行）

- ~~把 `flutter_soloud` 控制面整体迁入独立 FFI isolate~~（卡点不在 SoLoud，属于无效高风险重构）。
- ~~检测蓝牙/虚拟声卡端点时禁止开局或强制切换设备~~（与本次卡死无关）。
- ~~不在 `0.3.0` 分支做 P0 热修发版~~（按发布决策，随 `0.4.0` 一并交付）。

### 随 0.4.0 落地的修复项（P1–P3）

#### P1：移除 `worker_manager`，用自研固定池 `ComputePool` 替换并精简无效跨 Isolate 往返

审计 `worker_manager 7.2.9` 后发现，即使在 `dynamicSpawning: false` 下（PR #77 `d78a398` 已切换），该库仍存在两处结构性隐患：
1. `processors_io.dart` 按 `Platform.numberOfProcessors - 1` 计算 worker 数量，**在 1 核虚拟机/容器上会得出 `0`**，导致所有 `workerManager.execute()` 永久挂起；
2. `worker_io.dart` 未监听 `Isolate.addOnExitListener`，子 isolate 异常退出时对应的 `Completer` 永不完成。

而全仓库仅有 4 处简单无状态计算调用后台线程池，未使用优先级队列、取消或双向端口。因此：
1. 新增轻量级 `ComputePool`（`lib/platform/compute/compute_pool*.dart`，保持与 `lib/platform/audio/` 一致的条件导出）：
   - 池容量通过 `resolveComputePoolSize` 计算：`max(1, min(maxWorkers, processorCount - 1))`，在 1 核环境保底 1 个 worker，2–4 核机器预留 1 核给 UI/音频，上限 4；
   - 启动期一次性 `Future.wait` 预热固定池，任务调度采用纯迭代式 `_drainQueue()`，绝不出现 `await null` 递归自调度；
   - 单飞（single-flight）`init()` + `epoch` 隔离 `dispose()`，防止释放过程中在途 `Isolate.spawn` 遗留孤儿 worker；
   - 监听 `Isolate` `onExit` 与消息序列化异常，worker 意外退出时立即 fail 在途任务并自动补齐新 worker，确保调用方永不挂起；
   - Web 端保持同步执行实现，不引入额外开销。
2. 移除 `pubspec.yaml` 中的 `worker_manager` 依赖，并接入 `exit_flow.dart` 的 `disposeWorkers: computePool.dispose`。
3. 去掉 [concat_bytes.dart](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/common/concat_bytes.dart) 与 [wav_to_pcm.dart](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/audio/wav_to_pcm.dart) 的无意义跨 isolate 往返（百 KB 级字节拼接与 WAV 头切片耗时 < 0.1 ms，改为直接异步包装同步执行，不再挤占 MP3 解码/底噪渲染 worker 槽位）。

#### P2：补齐回归测试

- 新增 `test/platform/compute_pool_test.dart`：覆盖单核保底（`processorCount: 1`）、4 核机器（`processorCount: 4` → 3 workers）高并发突发任务、未 `init()` 时的并发竞态自动初始化、任务异常隔离、`onExit` 崩溃自动恢复与 `dispose()` 后复用；
- 更新 `test/audio/mp3_to_pcm_test.dart`：在 `maxWorkers: 1` 与 `maxWorkers: 3` 条件下并发解码突发（对应 `warmUp` + 4 路 pile-up）；
- 新增禁用音频场景测试（模拟 `SSB_RUNNER_DISABLE_AUDIO=1` 下 `CQ-WPX + Pile-up + Advanced` 启动练习）：验证无音频引擎下可顺利推进且不挂起；
- 更新 `test/logging/app_logger_test.dart`：验证 `INFO` 级别日志无需等待 2 s 定时器或显式 `flush()` 即可立即落盘。

#### P3：关键里程碑日志立即落盘

- 在 [app_logger.dart](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/lib/logging/app_logger.dart) 的 `AppLogger.fileBacked` 中为 `AdvancedFileOutput` 配置 `writeImmediately: const [Level.info, Level.warning, Level.error, Level.fatal]`。
- `BOOT`、`Training started`、`Answer served`、`QSO logged`、`exit requested` 等 `INFO` 里程碑直接写入文件，不再受 2 秒缓冲延迟影响；高频 `DEBUG`/`TRACE` 日志仍保留缓冲以兼顾性能。

---

## 4. 验证目标

1. `fvm flutter pub get` 与 `fvm flutter analyze` 零告警/零错误；
2. 全量测试 `fvm flutter test` 全部通过且干净退出（无泄露 Isolate 挂起测试进程）；
3. `fvm flutter build web --no-pub` 编译通过（确认原生 `dart:isolate`/`dart:io` 未泄露到 Web 目标）。
