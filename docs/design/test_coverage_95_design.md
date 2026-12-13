# 测试覆盖率提升至 95%+ 技术方案

> 状态：Phase A–E 已实施，最终门禁见[覆盖率配置](../../tool/ci/coverage_thresholds.yaml)（[#119](https://github.com/SSBContestRunner/ssb_runner/pull/119)）。
> 分支：`docs/test-coverage-95-design`（基于 `origin/main@1368be1`）
> 日期：2026-12-12
> 基线来源：GitHub Actions `main` 分支权威运行（Ubuntu Linux，`Test & Coverage` Run `#48913337053`）过滤后 `lcov.filtered.info`
> 关联文档：[ci_coverage_and_static_analysis_design.md](./ci_coverage_and_static_analysis_design.md)、[test_coverage_audit.md](./test_coverage_audit.md)
> 适用范围：[`tool/ci/coverage_thresholds.yaml`](../../tool/ci/coverage_thresholds.yaml)、[`codecov.yml`](../../codecov.yml)、[`tool/ci/static_checks.yaml`](../../tool/ci/static_checks.yaml)、`lib/**`（仅最小可测性接缝）、`test/**`

---

## 0. 结论摘要

| # | 议题 | 决策与目标 |
|---|---|---|
| 1 | 权威基线与目标 | 当前 Linux CI 真实全量行覆盖率为 **78.47%**（`10,285 / 13,107`，未覆盖 **2,822 行**，统计范围 171 个含可执行行文件 / 201 个锚点库）。目标将全仓行覆盖率稳定提升至 **≥ 95.0%**，工程冲刺目标 **96.5%–97.5%**。 |
| 2 | 核心瓶颈诊断 | 前 5 个目录（`lib/ui/`、`lib/audio/`、`lib/platform/`、`lib/contest_run/`、`lib/logging/`）占全仓缺口的 **91.5%**（2,583 行）；仅靠补测试最多到达约 **88%–89%**，剩余 **~1,260 行**被硬编码单例、原生 FFI/子进程、编译期常量（`kIsWeb`、`String.fromEnvironment`）与进程退出调用锁死。 |
| 3 | 架构改造边界 | 引入 **8 个最小可测性接缝（Seam）**：`PlatformCapabilities` 测试覆写、`MainAppBootstrap` 启动依赖束、`SoLoudClient` 薄适配层、`AudioOutputProbe` 子进程/通道接缝、桌面 `Window` 网关、`ExitProcessHooks`、`CrashReporter` 本地 HTTP 接缝、`PathProvider`/目录/字体/错误处理接缝。**严禁**在生产代码中编写 `if (isTest)` 业务分叉。 |
| 4 | 口径校准边界 | 仅将 Drift 编译期表声明 `lib/db/table/**`（24 行，代码生成元数据、运行时从不执行）补充至 `exclude/ignore` 与 `lib/db/app_database.g.dart` 对齐；其余 `lib/main.dart`（18 行）及原生透传薄壳均**诚实保留在分母中**。 |
| 5 | 分批交付与门禁棘轮 | 拆分为 **Phase A–E 共 5 个聚焦 PR**，按 ROI 从高到低推进；每个 Phase 同步抬升 [`coverage_thresholds.yaml`](../../tool/ci/coverage_thresholds.yaml) 的全局底线（`77.4% → 85.0% → 91.0% → 95.5%`）、PR Diff 门禁（`75.0% → 82.0% → 88.0% → 92.0%`）并将纳管目录从 8 个扩展至 **13 个全覆盖**。 |
| 6 | 本次落盘边界 | 本文档仅固化现状数据、架构接缝规格、分阶段计划与验收口径，**不修改任何源码、测试或配置文件**。 |

---

## 1. 精确基线与缺口分析

### 1.1 总体测算（以 Ubuntu Linux CI 为唯一验收口径）

| 指标 | 当前基线（Linux CI） | 达成 95.0% | 达成 96.0% | 达成 97.0% |
|---|---:|---:|---:|---:|
| 锚点库总数 / 含可执行行文件 | 201 / 171 | — | — | — |
| 已覆盖 / 可执行总行 | **10,285 / 13,107**（**78.47%**） | ≥ 12,452 | ≥ 12,583 | ≥ 12,714 |
| 未覆盖行数 | **2,822 行** | ≤ 655 行 | ≤ 524 行 | ≤ 393 行 |
| 需净补齐覆盖行 | — | **≥ 2,167 行**（削减 76.8% 缺口） | **≥ 2,298 行**（81.4%） | **≥ 2,429 行**（86.1%） |

> 平台差异说明：本地 macOS 实测为 `10,298 / 13,107`（78.57%），较 Linux CI 多覆盖 13 行，差异来自 `Platform.isMacOS` 等 OS 条件分支。CI 门禁运行在 `ghcr.io/ssbcontestrunner/ci-linux:22.04` 容器中，因此所有目标测算与门禁阈值均以 **Linux CI 口径**为准；涉及 OS 差异的逻辑须通过注入 OS 判断参数实现跨平台全分支覆盖。

### 1.2 目录级缺口全景

| 目录 | 文件数 | 已覆盖 / 总行 | 当前覆盖率 | 未覆盖行 | 占总缺口比例 | 现状底线 | 最终目标底线 |
|---|---:|---:|---:|---:|---:|---:|---:|
| `lib/ui/` | 35 | 3,647 / 4,642 | 78.6% | **995** | **35.3%** | 无 | **≥ 94.5%**（目标实测 ≥ 95.5%） |
| `lib/audio/` | 24 | 2,492 / 3,020 | 82.5% | **528** | **18.7%** | 81.5% | **≥ 95.5%**（目标实测 ≥ 96.5%） |
| `lib/platform/` | 34 | 260 / 735 | 35.4% | **475** | **16.8%** | 无 | **≥ 90.0%**（目标实测 ≥ 92.0%） |
| `lib/contest_run/` | 21 | 2,121 / 2,522 | 84.1% | **401** | **14.2%** | 82.8% | **≥ 96.5%**（目标实测 ≥ 97.5%） |
| `lib/logging/` | 15 | 309 / 493 | 62.7% | **184** | **6.5%** | 无 | **≥ 94.5%**（目标实测 ≥ 96.0%） |
| `lib/`（根目录） | 2 | 11 / 63 | 17.5% | **52** | 1.8% | 无 | 不单设（`error_handling` ≥ 90%，`main.dart` 诚实计入总分母） |
| `lib/common/` | 9 | 121 / 164 | 73.8% | **43** | 1.5% | 无 | **≥ 95.0%**（目标实测 ≥ 96.5%） |
| `lib/db/` | 6 | 216 / 259 | 83.4% | **43** | 1.5% | 82.1% | **≥ 95.0%**（剔除 `lib/db/table/**` 24 行后） |
| `lib/contest_type/` | 6 | 283 / 311 | 91.0% | **28** | 1.0% | 90.0% | **≥ 97.0%**（目标实测 ≥ 98.0%） |
| `lib/l10n/` | 3 | 86 / 107 | 80.4% | **21** | 0.7% | 无 | **≥ 94.0%**（目标实测 ≥ 96.0%） |
| `lib/settings/` | 4 | 346 / 363 | 95.3% | **17** | 0.6% | 94.3% | **≥ 97.5%**（目标实测 ≥ 98.5%） |
| `lib/training/` | 5 | 243 / 258 | 94.2% | **15** | 0.5% | 93.2% | **≥ 97.5%**（目标实测 ≥ 98.5%） |
| `lib/dxcc/` | 4 | 111 / 121 | 91.7% | **10** | 0.4% | 90.7% | **≥ 96.0%**（目标实测 ≥ 97.0%） |
| `lib/state_machine/` | 2 | 39 / 46 | 84.8% | **7** | 0.2% | 83.8% | **≥ 95.0%**（目标实测 ≥ 97.0%） |
| `lib/callsign/` | 1 | 0 / 3 | 0.0% | **3** | 0.1% | 无 | 随总门禁达标（目标 100%） |

### 1.3 头号未覆盖文件清单（≥ 15 行未覆盖，共 50 个文件，占总缺口 86.1%）

| 排名 | 文件 | 已覆盖 / 总行 | 未覆盖行 | 当前覆盖率 | 累计占比 | 主要阻塞类型 |
|---:|---|---:|---:|---:|---:|---|
| 1 | [`lib/ui/main_app/main_app.dart`](../../lib/ui/main_app/main_app.dart) | 4 / 302 | 298 | 1.3% | 10.6% | Seam #1/#2（启动硬装配 + `PlatformCapabilities`） |
| 2 | [`lib/ui/main_page/settings_sheet.dart`](../../lib/ui/main_page/settings_sheet.dart) | 723 / 903 | 180 | 80.1% | 16.9% | A 类漏测 + Seam #1（历史恢复/种子/Web 存储行） |
| 3 | [`lib/ui/qso_result_table/qso_voice_replay_dialog.dart`](../../lib/ui/qso_result_table/qso_voice_replay_dialog.dart) | 0 / 142 | 142 | 0.0% | 22.0% | A 类纯漏测（无平台依赖） |
| 4 | [`lib/contest_run/state_machine/single_call/single_call_run_state_machine.dart`](../../lib/contest_run/state_machine/single_call/single_call_run_state_machine.dart) | 550 / 668 | 118 | 82.3% | 26.2% | A 类纯漏测（Pileup 匹配与快捷键矩阵） |
| 5 | [`lib/audio/audio_engine.dart`](../../lib/audio/audio_engine.dart) | 39 / 144 | 105 | 27.1% | 29.9% | Seam #3（`SoLoud.instance` 静态单例） |
| 6 | [`lib/platform/logging/log_bootstrap_native.dart`](../../lib/platform/logging/log_bootstrap_native.dart) | 0 / 99 | 99 | 0.0% | 33.4% | Seam #8（`PathProvider`/`PackageInfo`/boot trace） |
| 7 | [`lib/audio/audio_output_probe.dart`](../../lib/audio/audio_output_probe.dart) | 48 / 145 | 97 | 33.1% | 36.8% | Seam #4（`Process.run/start` + `MethodChannel` + `Platform.isMacOS`） |
| 8 | [`lib/contest_run/new/contest_state_change_handler.dart`](../../lib/contest_run/new/contest_state_change_handler.dart) | 460 / 547 | 87 | 84.1% | 39.9% | A 类纯漏测（S&P/PlayNrRequest/generation 过期） |
| 9 | [`lib/contest_run/new/contest_manager.dart`](../../lib/contest_run/new/contest_manager.dart) | 273 / 357 | 84 | 76.5% | 42.9% | A 类纯漏测（暂停恢复/回放中止/校验失败/速率查询） |
| 10 | [`lib/audio/ssb_passband.dart`](../../lib/audio/ssb_passband.dart) | 63 / 132 | 69 | 47.7% | 45.3% | A 类纯漏测（纯 DSP 滤波器数学） |
| 11 | [`lib/platform/crash/crash_reporter_native.dart`](../../lib/platform/crash/crash_reporter_native.dart) | 1 / 68 | 67 | 1.5% | 47.7% | Seam #7（编译期 Token + `HttpClient`） |
| 12 | [`lib/audio/audio_player.dart`](../../lib/audio/audio_player.dart) | 431 / 496 | 65 | 86.9% | 50.0% | A 类漏测 + Seam #1（噪声床升级/竞态/停机竞态） |
| 13 | [`lib/ui/main_page/session_panel.dart`](../../lib/ui/main_page/session_panel.dart) | 558 / 615 | 57 | 90.7% | 52.0% | A 类漏测 + Seam #1（`_ScoreCubit`/速率/暂停恢复） |
| 14 | [`lib/platform/database/database_bootstrap_native.dart`](../../lib/platform/database/database_bootstrap_native.dart) | 1 / 50 | 49 | 2.0% | 53.8% | Seam #8（`_pending` 缓存 + `PathProvider` + 旧库迁移） |
| 15 | [`lib/logging/crash_payload.dart`](../../lib/logging/crash_payload.dart) | 78 / 124 | 46 | 62.9% | 55.4% | A 类纯漏测（堆栈截断/日志尾段/脱敏分支） |
| 16 | [`lib/platform/window/window_geometry.dart`](../../lib/platform/window/window_geometry.dart) | 28 / 73 | 45 | 38.4% | 57.0% | Seam #5（`WindowManager`/`DisplayManager`） |
| 17 | [`lib/logging/log_paths.dart`](../../lib/logging/log_paths.dart) | 0 / 40 | 40 | 0.0% | 58.4% | Seam #8（`PathProvider` + `Platform.environment`） |
| 18 | [`lib/common/dirs.dart`](../../lib/common/dirs.dart) | 0 / 36 | 36 | 0.0% | 59.7% | Seam #8（`PathProvider` + 探针文件/符号链接） |
| 19 | [`lib/platform/exit/exit_port_native.dart`](../../lib/platform/exit/exit_port_native.dart) | 0 / 36 | 36 | 0.0% | 60.9% | Seam #6（`Process.killPid` / `exit()` / 5s 定时器） |
| 20 | [`lib/ui/main_page/qso_console.dart`](../../lib/ui/main_page/qso_console.dart) | 470 / 505 | 35 | 93.1% | 62.2% | A 类纯漏测 |
| 21 | [`lib/error_handling.dart`](../../lib/error_handling.dart) | 11 / 45 | 34 | 24.4% | 63.4% | Seam #8（私有回调 `_shouldReport`/`_logCrashReport`/`_showReportResult`） |
| 22 | [`lib/ui/diagnostics_actions.dart`](../../lib/ui/diagnostics_actions.dart) | 0 / 34 | 34 | 0.0% | 64.6% | A 类漏测（Mock `Clipboard` + 日志导出回调） |
| 23 | [`lib/logging/app_logger.dart`](../../lib/logging/app_logger.dart) | 81 / 112 | 31 | 72.3% | 65.7% | A 类纯漏测 |
| 24 | [`lib/audio/ssb_baseband_sim.dart`](../../lib/audio/ssb_baseband_sim.dart) | 750 / 781 | 31 | 96.0% | 66.8% | A 类纯漏测 |
| 25 | [`lib/logging/boot_trace.dart`](../../lib/logging/boot_trace.dart) | 0 / 29 | 29 | 0.0% | 67.8% | A 类纯漏测（阶段计时与步骤记录） |
| 26 | [`lib/platform/window/window_port_native.dart`](../../lib/platform/window/window_port_native.dart) | 0 / 29 | 29 | 0.0% | 68.9% | Seam #5（`WindowManager` + 环境变量定时关闭） |
| 27 | [`lib/contest_run/new/contest_running_manager.dart`](../../lib/contest_run/new/contest_running_manager.dart) | 88 / 116 | 28 | 75.9% | 69.8% | A 类纯漏测 |
| 28 | [`lib/ui/theme/app_fonts.dart`](../../lib/ui/theme/app_fonts.dart) | 0 / 28 | 28 | 0.0% | 70.8% | Seam #8（全局加载集合 + `FontLoader`/`rootBundle`） |
| 29 | [`lib/platform/window/window_visibility.dart`](../../lib/platform/window/window_visibility.dart) | 0 / 27 | 27 | 0.0% | 71.8% | Seam #5（`Window` 事件流与遮挡态） |
| 30 | [`lib/ui/qso_result_table/qso_result_list/qso_result_list.dart`](../../lib/ui/qso_result_table/qso_result_list/qso_result_list.dart) | 15 / 40 | 25 | 37.5% | 72.7% | A 类纯漏测 |
| 31–50 | 其余 20 个 15–23 行缺口文件（`compute_pool_native` 23、`audio_loader` 22、`environment_native` 22、`contest_timer` 22、`home_page` 22、`audio_output_monitor` 21、`boot_diagnostics_native` 21、`pcm_to_wav` 20、`release_channel_controls` 19、`payload_to_audio` 18、`pcm_level` 18、`audio_alert_state` 18、`main.dart` 18、`key_reference_dialog` 18、`qso_voice_replay_cubit` 18、`app_settings` 17、`history_backup` 17、`contest_operation_event_handler` 16、`wav_to_pcm` 15、`voice_warm_up_chip` 15） | — | 379 | — | 86.1% | 绝大部分为 A 类纯漏测（仅 `main.dart` 归 C 类） |

### 1.4 全部 29 个 0% 覆盖文件（合计 668 行，占总缺口 23.7%）

- **A 类直接可测（9 个 / 279 行）**：`qso_voice_replay_dialog.dart`（142）、`diagnostics_actions.dart`（34）、`boot_trace.dart`（29）、`environment_native.dart`（22）、`boot_diagnostics_native.dart`（21）、`pcm_to_wav.dart`（20）、`wav_to_pcm.dart`（15）、`app_l10n.dart`（4）、`callsign_loader.dart`（3）、`environment_snapshot.dart`（1）、`multi_tab_monitor_native.dart`（1）、`multi_tab_status.dart`（1）、`restart_app_native.dart`（1）等。
- **B 类接缝后可测（11 个 / 347 行）**：`log_bootstrap_native.dart`（99）、`log_paths.dart`（40）、`dirs.dart`（36）、`exit_port_native.dart`（36）、`window_port_native.dart`（29）、`app_fonts.dart`（28）、`window_visibility.dart`（27）、`home_page.dart`（22）、`database_connection_native.dart`（8）、`database_health_native.dart`（3）、`logging_bootstrap.dart`（2）、`external_link_native.dart`（2）。
- **C 类结构性不可达 / 口径校准（4 个 / 42 行）**：`lib/db/table/{qso_table,event_log_table,prefix_table}.dart`（24 行 Drift 编译期 DSL）、[`lib/main.dart`](../../lib/main.dart)（18 行应用进程入口）。

---

## 2. 缺口根因分类与工程上限

| 类别 | 规模估算 | 典型特征 | 处理原则 |
|---|---:|---|---|
| **A 类：纯漏测（零重构）** | **~1,280 行** | 纯 Dart 算法、状态机分支、已有 DI 的 Widget / Cubit / Service | 直接按场景矩阵补单测与 Widget 测试，优先清零 |
| **B 类：缺少最小可测性接缝** | **~1,260 行** | 直接依赖 `SoLoud.instance`、`Process.run/start`、`HttpClient`、`WindowManager.instance`、`Platform.is*`、`PlatformCapabilities.isWeb`、`AppDatabase()`、`Process.killPid/exit` | 仅引入**薄依赖注入接缝**，零行为变化，严禁 `if (isTest)` 业务分叉 |
| **C 类：结构性不可达 / 非运行时** | **~280 行** | Drift 编译期表声明（24 行）、`lib/main.dart`（18 行）、底层 FFI 透传薄壳、防御性 `if (!mounted) return;` 与极端 OS 异常兜底 | 仅排除 `lib/db/table/**`（24 行），其余诚实保留在分母中 |

**工程上限结论**：在不写无意义“刷行测试”的前提下，Dart VM 全量真实覆盖率的**健康工程上限为 96.5%–97.5%**，可长期稳定保持在 **≥ 95.0%** 之上。

---

## 3. 架构改造规格：8 个最小可测性接缝（Seam）

所有生产改造必须同时遵守以下工程红线：
1. **零运行时行为变更**：默认参数均绑定现有生产实现，调用方无感知；
2. **严守 [`tool/ci/static_checks.yaml`](../../tool/ci/static_checks.yaml) 五项门禁**：
   - 领域层（`contest_run`、`contest_type`、`state_machine`、`training`、`dxcc`）不得导入 `lib/ui/**` 或 Flutter UI 包；
   - 非 `lib/platform/**` 不得导入 `package:window_manager`、`package:nativeapi`、`package:web`、`dart:js_interop`；
   - 不新增跨文件循环依赖；
   - 新增或修改的函数严格控制在 **圈复杂度 ≤ 15、最大嵌套 ≤ 4、有效行数 ≤ 80**，存量 `complexity.baseline` 只降不升；
   - 不引入孤立死文件与未说明原因的敏感 `// ignore`；
3. **随机测试顺序零污染**：凡引入静态测试覆写或缓存重置钩子的接缝，测试中必须成对使用 `addTearDown(...)` 复位，确保 `flutter test --test-randomize-ordering-seed random` 100% 稳定。

### Seam #1：跨平台能力矩阵测试覆写
- **目标文件**：[`lib/platform/capabilities.dart`](../../lib/platform/capabilities.dart)
- **解锁范围**：分散在 `main_app.dart`、`main_page.dart`、`session_panel.dart`、`settings_sheet.dart`、`audio_loader.dart`、`audio_player.dart` 的 Web 条件分支（约 **70 行**）。
- **现状阻塞**：`PlatformCapabilities.isWeb` 直接返回编译期常量 `kIsWeb`，VM 测试下恒为 `false`，所有 `supportsImmersiveInput`、`supportsStoragePersistence`、`pausesWhenHidden`、`!hasNativeWindow`、`!supportsSaveDialog`、`!supportsAudioOutputMonitoring` 分支均不可达。
- **接缝设计**：提供 `@visibleForTesting bool? debugIsWebOverride`（默认 `null`，`isWeb => debugIsWebOverride ?? kIsWeb`）与 `@visibleForTesting void resetForTesting()`，其余 6 个派生能力 getter 自动跟随变化。

### Seam #2：`MainApp` 启动装配依赖束与 Boot Cubit 解耦
- **目标文件**：[`lib/ui/main_app/main_app.dart`](../../lib/ui/main_app/main_app.dart)、[`lib/ui/main_app/home_page.dart`](../../lib/ui/main_app/home_page.dart)
- **解锁范围**：**298 + 22 = 320 行**（全仓最大单体未覆盖块）。
- **现状阻塞**：`_MainAppState` 内部直接 `AppDatabase()`、`AudioLoader()`、`AudioPlayer(...)`、`CallsignLoader()`、`DxccManager(...)`，`_BootGate` 与 `_MainAppCubit` 直接调用十余个顶层平台函数（`bootstrapLoggingAfterFirstFrame`、`ensureDatabaseReady`、`initializeAudioForStartup`、`revealWindow`、`startAudioMonitor`、`restartApplication` 等）。
- **接缝设计**：
  - 定义不可变依赖束 `MainAppBootstrap`（全部字段带生产默认实现：`createDatabase`、`createAudioLoader`、`createAudioPlayer`、`createCallsignLoader`、`createDxccManager`、`bootstrapLogging`、`ensureDatabaseReady`、`initAudio`、`revealWindow`、`startAudioMonitor`、`stopAudioMonitor`、`disposeAudioMonitor`、`restartApplication`、`handleExitRequest`、`loadAppFontsForLocale` 等），作为 `MainApp({super.key, this.bootstrap = const MainAppBootstrap()})` 的可选参数；
  - 将 `_MainAppCubit`（及 `_AppState` / `_AppDeps` / `_ExitSignal`）抽出为可测试单元或以 `@visibleForTesting` 暴露，使测试既可单测启动状态机全分支，也可在 `testWidgets` 中完整挂载 `MainApp(bootstrap: fakeBootstrap)` 验证 `_BootSplash` → `HomePage`、带 `warning` 启动 Toast、`_StartupFailure`（`retryable` / `storage` / 通用错误）、启动中途退出中止、语言/主题热切、存储压力/备份提醒/多标签告警 Toast。
- **复杂度注意**：`_MainAppCubit.load`（当前 `CC=15, lines=107`）与 `_MainAppState.build`（`nesting=5, lines=99`）在 `static_checks.yaml` 基线名单中，改造时应拆出小辅助方法，严禁调高基线。

### Seam #3：`SoLoudAudioEngine` 底层引擎薄适配接口
- **目标文件**：[`lib/audio/audio_engine.dart`](../../lib/audio/audio_engine.dart)
- **解锁范围**：**105 行**（覆盖率从 27.1% 推至 ≥ 92%）。
- **现状阻塞**：`SoLoudAudioEngine` 和 `_SoLoudAudioSegment` 直接调用静态单例 `SoLoud.instance`（C++ FFI），无法在无硬件音频设备的 CI 环境中执行。
- **接缝设计**：
  - 在 `audio_engine.dart` 内部引入极薄接口 `SoLoudClient`（封装 `isInitialized`、`setBufferStream`、`addAudioDataStream`、`setDataIsEnded`、`loadMem`、`play`、`fadeVolume`、`setVolume`、`setPause`、`stop`、`disposeSource` 等直接透传方法）及默认实现 `_NativeSoLoudClient`；
  - `SoLoudAudioEngine({SoLoudClient? client})` 默认注入 `_NativeSoLoudClient`；
  - 测试中以内存 `FakeSoLoudClient` 覆盖：`createSegment` 成功与中途异常回收、`preloadNoiseBed` 未初始化/空缓冲/复用、`startNoiseBed` 正常/generation 竞态/voice 分配失败/异常降级、`upgradeNoiseBed` crossfade + `fadeVolume` 失败回退 `setVolume` + `_retireBed` 旧床退场、`setNoiseBedVolume`/`setNoiseBedPaused`/`fadeNoiseBedVolume`/`stopNoiseBed` 与 `_SoLoudAudioSegment` 全生命周期。

### Seam #4：`AudioOutputProbe` 子进程、通道与 OS 接缝
- **目标文件**：[`lib/audio/audio_output_probe.dart`](../../lib/audio/audio_output_probe.dart)、[`lib/audio/audio_output_monitor.dart`](../../lib/audio/audio_output_monitor.dart)
- **解锁范围**：**97 + 21 = 118 行**（`audio_output_probe` 从 33.1% 推至 ≥ 95%）。
- **现状阻塞**：`LinuxAudioOutputProbe` 硬编码 `Process.run` / `Process.start` 与 5s 重连延迟；`statusFromPlatformMap` 硬编码 `Platform.isMacOS`；`PlatformChannelAudioOutputProbe` 缺少通道模拟测试。
- **接缝设计**：
  - `LinuxAudioOutputProbe` 增加可选构造参数：`runProcess`（默认 `Process.run`）、`startProcess`（默认 `Process.start`）、`restartDelay`（默认 5s）；测试中用 Fake `Process`（可控 `stdout`/`stderr` 流、`exitCode` Completer 与 `kill()` 标记）完整覆盖 `pactl` 单/多 sink 选主、无 sink 返回 `hasDevice: false`、`pactl` JSON 解析失败或 `ProcessException` 回退 `wpctl`、两者皆失败返回 `unknown`、`pactl subscribe` 事件过滤与进程意外退出后的自动重连与 `dispose()` 清理；
  - `statusFromPlatformMap(Map<String, Object?>? raw, {bool? isMacOS})` 支持在 Linux CI 上同时覆盖 `coreAudio` 与 `wasapi` 分支；
  - `PlatformChannelAudioOutputProbe` 通过 Flutter 测试框架自带 `TestDefaultBinaryMessengerBinding` 覆盖 `MethodChannel` 正常回复/`MissingPluginException`/`PlatformException` 及 `EventChannel` 广播订阅。

### Seam #5：桌面窗口与显示器网关
- **目标文件**：[`lib/platform/window/window_geometry.dart`](../../lib/platform/window/window_geometry.dart)、[`lib/platform/window/window_port_native.dart`](../../lib/platform/window/window_port_native.dart)、[`lib/platform/window/window_visibility.dart`](../../lib/platform/window/window_visibility.dart)
- **解锁范围**：**45 + 29 + 27 = 101 行**。
- **现状阻塞**：`resolveAppWindow()`、`applyWindowGeometry()`、`hideWindowUntilFirstFrame()`、`revealWindow()`、`scheduleTestWindowClose()` 直接依赖 `WindowManager.instance` 与 `DisplayManager.instance`。
- **接缝设计**：
  - 在 `lib/platform/window/` 内定义轻量的窗口访问委托（`getCurrent`、`getAll`、`primaryWorkArea` 及环境变量读取），默认绑定 `WindowManager.instance` / `DisplayManager.instance` / `Platform.environment`，并提供 `@visibleForTesting` 覆写与 `_windowManagerUnavailableLogged` 复位钩子；
  - `WindowGeometryController.attach`（已有 `resolve` 参数）补齐可注入 `primaryWorkArea` 与防抖时长；`WindowManagerVisibility.attach` 支持可选 `resolve` 参数；
  - 测试中构造 `FakeWindow` 覆盖：`getCurrent` 命中、单窗口 `getAll` 兜底、多窗口告警、不可用异常仅告警一次、`applyWindowGeometry` chrome 测量、防抖保存/最大化与最小化忽略/`flush`/`dispose`、隐藏与显示透明度恢复（含配置抛错仍恢复 `opacity = 1`）、遮挡与最小化可见性事件去重、`SSB_RUNNER_TEST_CLOSE_WINDOW_AFTER` 定时关闭。

### Seam #6：原生进程退出保护钩子
- **目标文件**：[`lib/platform/exit/exit_port_native.dart`](../../lib/platform/exit/exit_port_native.dart)
- **解锁范围**：**36 行**（0% → ≥ 95%）。
- **现状阻塞**：直接调用 `Process.killPid(pid)`、`exit(0/1)`、固定 5s `Timer` 与 `Platform.environment['SSB_RUNNER_TEST_EXIT_HANG']`，无法在不终止测试进程的前提下测试失败分支。
- **接缝设计**：为 `handlePlatformExitRequest` 增加 `@visibleForTesting` 可选参数：`killPid`（默认 `Process.killPid`）、`exitProcess`（默认 `exit`）、`environment`（默认 `Platform.environment`）、`fallbackTimeout`（默认 5s）、`settleTimeout`（默认 2s）。配合 `fake_async` 安全验证正常退出、音频初始化未稳定触发 `_hardExit`、清理未完成触发 `_hardExit`、`killPid` 返回 `false` 退化 `exit(1)`、5s 看门狗 `_forceExit`、`SSB_RUNNER_TEST_EXIT_HANG=1` 挂起分支以及 `_trace` 写入和异常静默吞错。

### Seam #7：原生崩溃上报 HTTP 接缝
- **目标文件**：[`lib/platform/crash/crash_reporter_native.dart`](../../lib/platform/crash/crash_reporter_native.dart)
- **解锁范围**：**67 行**（1.5% → ≥ 95%）。
- **现状阻塞**：`_configuredToken` 为编译期常量且 API 地址固定为 `https://api.github.com`。
- **接缝设计**：提取 `@visibleForTesting` 内部执行入口（接收 `token`、`baseUri`、可选 `timeout`），生产 `submitCrashReport` 直接透传默认常量。测试中在 `InternetAddress.loopbackIPv4` 随机端口启动真实 `HttpServer`，零外网实测：空 token 返回 `disabled`、查重时跳过 `pull_request` 项并命中同标题 Issue 追加评论返回 `duplicate`、无重复时 `POST /issues` 创建成功返回 `created`、非 2xx 状态码抛 `HttpException` 并裁剪长响应体返回 `failed`、空响应体与非法 `html_url` 容错。

### Seam #8：目录、日志启动、DB 启动、错误处理与字体接缝
- **目标文件与解锁范围**：
  - [`lib/common/dirs.dart`](../../lib/common/dirs.dart)（36）、[`lib/logging/log_paths.dart`](../../lib/logging/log_paths.dart)（40）、[`lib/platform/database/database_bootstrap_native.dart`](../../lib/platform/database/database_bootstrap_native.dart)（49）、[`lib/platform/logging/log_bootstrap_native.dart`](../../lib/platform/logging/log_bootstrap_native.dart)（99）：
    - 在 `dev_dependencies` 显式引入 `path_provider_platform_interface`（遵守 `depend_on_referenced_packages`，不写 `// ignore`），用 `FakePathProviderPlatform` 指向 `Directory.systemTemp` 临时目录，覆盖首选成功、只读目录降级、符号链接/悬空链接 `describeDirectory`；
    - `homeDirectoryCandidates({Map<String, String>? environment})` 支持注入模拟 Windows `USERPROFILE`/`SystemDrive` 环境变量；
    - `database_bootstrap_native` 提供 `@visibleForTesting` 缓存复位（清除 `_pending`）与可选 `rootsProvider` / `documentsProvider`，实测旧 Documents 库迁移（含 `-wal`/`-shm` 伴随文件）、迁移 `FileSystemException` 告警、目标已存在跳过迁移、全目录不可用退化内存库；
    - `log_bootstrap_native` 结合 `PackageInfo.setMockInitialValues` 与真实临时 `--boot-trace-dir`，覆盖 `no-arg`、`missing`、`shown`、非 `shown` 1.5s 延迟重读（配合可注入延迟或 `fake_async`）、`timedOut`/`dartStalled` 告警、`probeRuntimeEnvironment` 与 `probeStorageRoots`。
  - [`lib/error_handling.dart`](../../lib/error_handling.dart)（34）：为 `_shouldReport`、`_logCrashReport`、`_showReportResult` 提供 `@visibleForTesting` 可测入口（或通过 `initErrorHandling()` 返回的 `Catcher2Options` 回调直接触发），覆盖 `Zone mismatch.` 忽略、普通 `FlutterError` 与非 `FlutterError` 放行、`kDebugMode` 附带 `error_details`、四种 `CrashReportOutcome` Toast（含 `disabled` 静默与 `issueUrl` 展示）。
  - [`lib/ui/theme/app_fonts.dart`](../../lib/ui/theme/app_fonts.dart)（28）：增加 `@visibleForTesting` 状态重置与可选 `fontLoaderFactory`/`assetLoader`，覆盖 `latin`/`ja`/`zhHans`/`zhHant`（`scriptCode == 'Hant'` 与 `TW`/`HK`/`MO`）分流、重复调用幂等去重、加载失败记录告警并从 `_pending` 清理。

---

## 4. 分阶段实施路线图（5 个独立 PR）

为控制单次 PR 体积、保持代码审查可读性并防止与并行功能分支冲突，按 ROI 从高到低拆分为 **5 个独立 PR**，每个 PR 合入时同步拉高 [`tool/ci/coverage_thresholds.yaml`](../../tool/ci/coverage_thresholds.yaml) 的对应门禁：

| 阶段 | 聚焦范围 | 改造类型 | 预计净增覆盖行 | 累计总覆盖率 |
|---|---|---|---:|---:|
| **Phase A** | 领域内核 + 状态机 + 纯 DSP/PCM + 纯 UI 0% 对话框与面板 | 零生产改造（纯补测试） | +~980 行 | **78.5% → ~86.0%** |
| **Phase B** | `MainApp` 启动装配 + `settings_sheet` 剩余交互 + `diagnostics_actions` + `app_fonts` | Seam #1、#2 + 字体接缝 | +~560 行 | **~86.0% → ~90.3%** |
| **Phase C** | `SoLoudAudioEngine` + `AudioOutputProbe` + `AudioOutputMonitor` + Native Audio Ports | Seam #3、#4 | +~220 行 | **~90.3% → ~92.0%** |
| **Phase D** | Native 平台层（Window / Exit / Crash HTTP / DB & Log Bootstrap）+ `logging/` + `dirs.dart` + `error_handling.dart` | Seam #5、#6、#7、#8 | +~520 行 | **~92.0% → ~96.0%** |
| **Phase E** | 83 个小缺口文件长尾扫荡 + `lib/db/table/**` 口径对齐 + 最终三维门禁锁定 | 轻量补测 + 配置收口 | +~150 行（并剔除 24 行假分母） | **~96.0% → ~97.0%+** |

### 4.1 Phase A 明细（高 ROI 零重构清扫）
1. **竞赛状态机与编排层（目标 `lib/contest_run/` ≥ 97.5%）**：
   - `single_call_run_state_machine.dart`（118 行）：补齐 Pileup 完整匹配矩阵（`PileupMatchPartial`、`PileupMatchAmbiguous` 候选收窄、`PileupMatchNone` 主呼号回退、`HeRepeatingCall` 再次匹配、各状态空呼号按快捷键发出 `NotifyIgnoredShortcut`、`Sp*` 状态日志字段）。
   - `contest_state_change_handler.dart`（87 行）：`PlayNrRequest` 音频拼接、S&P 远程呼号/交换组装、`_txGeneration` 过期取消、提交失败兜底。
   - `contest_manager.dart`（84 行）：`pauseContest` → `beginResume` → `completeResume` 全周期、定时器到期自动 `duration_elapsed` 停赛、`abortedReason` 回放中止与清理 `pendingReplay`、呼号池空/交换校验失败阻止开赛、`recentCurrentRunQsoTimes` 查询。
   - `contest_running_manager.dart`（28）、`contest_timer.dart`（22）、`contest_operation_event_handler.dart`（16）、`run_plan.dart`（13）及 `contest_type/`、`training/`、`dxcc/`、`state_machine/`、`settings/` 剩余长尾。
2. **纯 DSP/PCM 与音频播放逻辑**：
   - `ssb_passband.dart`（69）、`pcm_to_wav.dart`（20）、`wav_to_pcm.dart`（15）、`pcm_level.dart`（18）、`ssb_baseband_sim.dart`（31）：全类型 `Biquad` 工厂与热调谐（`setLowPass`/`setHighPass`/`setBandPass`/`reset`）、WAV 头编码与损坏头解码防御、电平测量与噪声整形边界。
   - `audio_player.dart`（65）、`payload_to_audio.dart`（18）、`audio_loader.dart`（22）、`audio_alert_state.dart`（18）、`audio_check_service.dart`（12）。
3. **纯 UI 组件与 0% 对话框**：
   - `qso_voice_replay_dialog.dart`（142 行，从 0% 拉满）：空列表态、多条纠错项渲染、当前播放行高亮态、点击切换播放、右上角与底部关闭按钮。
   - `session_panel.dart`（57）、`qso_console.dart`（35）、`qso_result_list.dart`（25）、`release_channel_controls.dart`（19）、`key_reference_dialog.dart`（18）、`qso_voice_replay_cubit.dart`（18）、`voice_warm_up_chip.dart`（15）、`training_review_overlay.dart`（14）、`settings_cubits.dart`（13）、`audio_alert_toaster.dart`（12）、`qso_log_panel.dart`（10）。

### 4.2 Phase B 明细（核心交互 UI 与启动装配）
- 落地 **Seam #1 + Seam #2 + `app_fonts` 接缝**。
- 补齐 `main_app.dart`（298）+ `home_page.dart`（22）启动与异常全链路 Widget/Unit 测试。
- 补齐 `settings_sheet.dart`（180）剩余交互：历史备份恢复（确认/取消/成功/`HistoryBackupException`）、自定义训练种子弹窗输入校验与保存、诊断摘要复制与导出按钮、Web 持久化存储状态展示（通过 `PlatformCapabilities.debugIsWebOverride = true` 覆盖）。
- 补齐 `diagnostics_actions.dart`（34，Mock `Clipboard` 通道成功 Toast 与异常回退 `SelectableText` 对话框，及导出成功/取消/失败）与 `app_fonts.dart`（28）。

### 4.3 Phase C 明细（音频原生适配层）
- 落地 **Seam #3 + Seam #4**。
- 补齐 `audio_engine.dart`（105）、`audio_output_probe.dart`（97）、`audio_output_monitor.dart`（21）及 `lib/platform/audio/{audio_bootstrap_native,audio_monitor_ui_native,voice_pack_native}.dart`（16）。

### 4.4 Phase D 明细（Native 平台层、日志与错误链路）
- 落地 **Seam #5 + Seam #6 + Seam #7 + Seam #8**。
- 完整覆盖：
  - 日志体系：`log_bootstrap_native.dart`（99）、`crash_payload.dart`（46）、`log_paths.dart`（40）、`app_logger.dart`（31）、`boot_trace.dart`（29）、`log_session.dart`（14）、`crash_issue_reporter.dart`（9）、`redaction.dart`（5）、`boot_trace_reader.dart`（5）；
  - 平台与系统：`crash_reporter_native.dart`（67）、`database_bootstrap_native.dart`（49）、`window_geometry.dart`（45）、`exit_port_native.dart`（36）、`dirs.dart`（36）、`window_port_native.dart`（29）、`window_visibility.dart`（27）、`compute_pool_native.dart`（23）、`environment_native.dart`（22）、`boot_diagnostics_native.dart`（21）；
  - 全局错误处理：`error_handling.dart`（34）。

### 4.5 Phase E 明细（长尾扫荡、口径校准与门禁锁定）
- 补齐剩余小缺口高价值文件：`lib/l10n/{domain_l10n,locale_resolution,app_l10n}.dart`（21）、`lib/db/history_backup.dart`（17）、`lib/callsign/callsign_loader.dart`（3）以及 `lib/platform/` 零星适配文件（`database_connection_native`、`database_status`、`export_port_native`、`database_info`、`database_health_native`、`crash_verification_native`、`external_link_native`、`immersive_input_native`、`multi_tab_*`、`restart_app_native`）。
- **口径校准**：在 [`tool/ci/coverage_thresholds.yaml`](../../tool/ci/coverage_thresholds.yaml) 与 [`codecov.yml`](../../codecov.yml) 同步追加排除 `"lib/db/table/**"`（24 行 Drift 编译期 schema DSL，与 `lib/db/app_database.g.dart` 保持一致）。
- 锁定最终三维门禁配置。

---

## 5. 覆盖率门禁同步演进策略（棘轮防回退）

达成 95%+ 后，如果 PR 增量门禁停留在 75%，后续业务迭代会迅速把总覆盖率拉破 95%。因此 [`tool/ci/coverage_thresholds.yaml`](../../tool/ci/coverage_thresholds.yaml) 必须随各阶段同步收紧（每项底线按实测值减 0.8%–1.0% 缓冲，仅升不降）：

| 门禁维度 | 现状 | Phase A 后 | Phase B–C 后 | Phase D–E 终态 |
|---|---:|---:|---:|---:|
| `total.min_percent`（全局棘轮） | `77.4%` | `85.0%` | `91.0%` | **`95.5%`**（实测 ~96.5%–97.2%） |
| `diff.min_percent`（PR 增量） | `75.0%` | `82.0%` | `88.0%` | **`92.0%`** |
| `lib/training/` | `93.2%` | `97.0%` | `97.0%` | `97.5%` |
| `lib/settings/` | `94.3%` | `97.0%` | `97.0%` | `97.5%` |
| `lib/dxcc/` | `90.7%` | `96.0%` | `96.0%` | `96.0%` |
| `lib/contest_type/` | `90.0%` | `97.0%` | `97.0%` | `97.0%` |
| `lib/state_machine/` | `83.8%` | `95.0%` | `95.0%` | `95.0%` |
| `lib/contest_run/` | `82.8%` | `96.0%` | `96.0%` | `96.5%` |
| `lib/db/` | `82.1%` | `88.0%` | `90.0%` | `95.0%`（排除表 DSL 后） |
| `lib/audio/` | `81.5%` | `90.0%` | `95.5%` | `95.5%` |
| `lib/ui/`（**新增纳管**） | — | `85.0%` | `94.0%` | **`94.5%`** |
| `lib/platform/`（**新增纳管**） | — | — | `50.0%` | **`90.0%`** |
| `lib/logging/`（**新增纳管**） | — | — | `75.0%` | **`94.5%`** |
| `lib/common/`（**新增纳管**） | — | — | — | **`95.0%`** |
| `lib/l10n/`（**新增纳管**） | — | — | — | **`94.0%`** |

---

## 6. 测试工程质量规范与性能护栏

1. **禁止伪测试（Coverage Gaming）**：
   - 每条新增测试必须验证可观察契约（状态转移与 Effects、落库行内容、日志结构化字段、UI 渲染文案与交互效果、DSP 频响/电平特征），禁止只调用不校验的“刷行用例”；
   - 禁止在生产代码中引入 `if (kTestMode)` 分支，所有可测性均通过标准依赖注入达成。
2. **测试依赖与公共夹具沉淀**：
   - 在 `dev_dependencies` 中显式声明 `path_provider_platform_interface` 与 `fake_async`（若通过传递依赖存在，显式声明以遵守 `depend_on_referenced_packages`，不新增任何 `// ignore`）；
   - 沿用仓库现有手写极简 Fake 风格，不引入 `mockito` / `mocktail` 代码生成开销；
   - 在 `test/helpers/` 沉淀复用夹具：`FakeSoLoudClient`、`FakeWindow`、`TempPathProvider`、`TestMainAppHarness`，避免跨文件复制样板。
3. **随机执行顺序与资源清理**：
   - 凡触及全局单例或静态状态（`AppLogger`、`PathProviderPlatform.instance`、`PlatformCapabilities`、`AppInfo`、`boot`、`database_bootstrap`、`app_fonts`）的测试，必须通过 `addTearDown` 严格恢复；
   - 所有临时目录（`Directory.systemTemp.createTempSync`）与本地 `HttpServer` 必须在 `addTearDown` 中关闭并递归删除。
4. **CI 运行时长护栏**：
   - 当前 742 项测试全量带覆盖率耗时约 47s；所有新增定时/防抖/重试/看门狗用例必须使用 `fake_async` 或极短可注入超时，禁止真实 `Future.delayed` 等待和大音频渲染，确保 1,100+ 项用例全量覆盖率运行时间控制在 **≤ 90s**。

---

## 7. 风险评估与应对

| 风险 | 影响 | 应对措施 |
|---|---|---|
| 接缝重构误改 `MainApp` / `AudioEngine` / `ExitPort` 生产行为 | 桌面启动、声音或退出流程回归 | 所有接缝默认参数 100% 指向原生产实现；Phase B–D 均需通过全平台 `compile-*` 与桌面 smoke test（含退出挂起检查）验证 |
| 新增可测性参数导致函数体量或圈复杂度触发 `static_checks.dart` 失败 | CI `Static Analysis` 阻断 | 对已入 `complexity.baseline` 的函数（如 `_MainAppCubit.load`、`MainAppState.build`、`ContestManager.startContest`）顺手拆出小私有方法，确保基线只降不升 |
| Linux CI 与本地 macOS 覆盖率存在 OS 分支差值 | 本地 95.1% 但 CI 94.9% 踩线失败 | ① 涉及 `Platform.isMacOS`/`isWindows` 的逻辑通过注入参数在 Linux 上全覆盖；② 目标实测冲至 **96.5%–97.0%**，为 `95.5%` 门禁留足 ≥ 1.0% 安全余量 |
| 随机测试顺序暴露全局静态状态串扰 | 测试偶发失败 | 每个涉及全局状态的接缝强制配备 `resetForTesting()` 并在 `addTearDown` 调用，本地复现跑多轮 `--test-randomize-ordering-seed random` |
| 过度追求 99%–100% 导致脆弱测试与维护负担 | 每次重构大量无关单测报错 | 明确以 **96.5%–97.5%** 为健康收口区间，不强追 `main.dart` 和极端不可达防御性分支 |

---

## 8. 最终验收标准

Phase A–E 全部合入 `main` 后，须同时满足：

1. **权威 CI 覆盖率达标**：GitHub Actions `Test & Coverage`（Ubuntu Linux，全量锚点口径）报告 `lib/` 总体覆盖率 **≥ 95.5%**（目标 **96.5%–97.5%**），且 `coverage_thresholds.yaml` 处于 `mode: enforce`、`total.min_percent >= 95.5`、`diff.min_percent >= 92.0`、13 个核心目录底线全部开启并通过。
2. **全量静态门禁零违例**：`dart format --output=none --set-exit-if-changed lib test tool`、`flutter analyze --fatal-infos --fatal-warnings`（主项目及 3 个子包）、`bloc lint lib test`、`tool/ci/bin/static_checks.dart` 全部退出码 `0`，且 `complexity.baseline` 无任何条目升高。
3. **测试稳定性与速度**：`flutter test --coverage --test-randomize-ordering-seed random` 连续多轮不同 seed 100% 通过，全量耗时可控，无泄漏定时器、临时文件或后台进程。
4. **跨平台构建与烟雾测试全绿**：`web-build`、`compile-windows`、`compile-linux`、`compile-macos` 及现有桌面烟雾测试全部通过。
