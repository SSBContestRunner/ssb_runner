# SSB Runner 状态管理与依赖注入全面重构技术方案（Riverpod 3.x）

## 1. 背景、目标与边界

### 1.1 整改目标
在一个完整 PR 内一步到位完成以下重构，不保留 `flutter_bloc` 与 Riverpod 共存的过渡状态：
1. **彻底移除 `flutter_bloc` 与 `bloc_lint`**：清除 4 层隐式 Widget Tree 依赖链、弹窗 7 依赖 `.value` 手工搬运以及 13 个胶水 `Cubit`。
2. **建立显式、编译期安全的依赖注入与状态 DAG**：引入 `flutter_riverpod` 3.x（手写 API，不引入 `riverpod_generator` / `custom_lint`），在 `lib/state/` 下建立分层清晰的单向依赖图。
3. **收口分散的响应式机制**：将当前并存的「裸 `StreamController` + `settingsRevision` 计数器 + 胶水 `Cubit` + `StatefulWidget` 手工订阅」统一收口为声明式 `Provider` / `NotifierProvider` / `StreamProvider`。
4. **保持既有工程质量门禁 100% 通过**：
   - `dart format --output=none --set-exit-if-changed lib test tool`
   - `flutter analyze --fatal-infos --fatal-warnings`（`strict-casts` / `strict-inference` / `strict-raw-types` + `very_good_analysis`）
   - `tool/ci/bin/static_checks.dart`（架构分层、零新增循环依赖、圈复杂度/嵌套/80 行基线、零死文件、`// ignore` 审计）
   - `tool/ci/bin/coverage.dart report`（**PR Diff 覆盖率 ≥ 92.0%**、总覆盖率 ≥ 95.5%、各目录不低于 `coverage_thresholds.yaml` 底线）
   - Web 与 Desktop 双端条件编译、延迟加载（`deferred as sheet`）和首帧渲染时序零退化。

### 1.2 明确非目标（严格划清重构边界）
为控制单 PR 风险与验证复杂度，本次**不改动**以下纯 Dart 领域层和平台底层机制：
- **不重写实时引擎**：`lib/audio/`（SoLoud、PCM/DSP、`AudioPlayer`、`AudioLoader`）、`lib/contest_run/state_machine/`（QSO 状态机）、`lib/contest_run/new/contest_running_manager.dart`、`lib/dxcc/`、`lib/db/` 保持框架无关的纯 Dart 实现。
- **不改变用户可见行为与交互规范**：所有按键快捷键、首帧防白屏流程（[first_frame_white_screen_design.md](first_frame_white_screen_design.md)）、桌面端有界退出流程（[desktop_exit_design.md](desktop_exit_design.md)）、Web 音频告警与延迟加载策略均保持语义等价。
- **不引入代码生成器**：暂不引入 `riverpod_generator` 与 `riverpod_lint`，避免与 Dart `^3.14.0` + `drift_dev` 的 `analyzer` / `build_runner` 版本链冲突。

---

## 2. 目标分层架构与 Provider 依赖拓扑

### 2.1 新增 `lib/state/` 分层规范
新增顶层目录 `lib/state/` 专门承载 DI 组装、启动编排与 UI 响应式状态投影，并在 [static_checks.yaml](../../tool/ci/static_checks.yaml) 中固化硬约束：

| 层级 | 目录 | 允许依赖 | 严格禁止 |
| :--- | :--- | :--- | :--- |
| **领域与引擎层** | `lib/contest_run/**`, `lib/contest_type/**`, `lib/state_machine/**`, `lib/training/**`, `lib/dxcc/**`, `lib/audio/**`, `lib/db/**`, `lib/settings/**` | 纯 Dart、基础设施与平台接口 | `lib/ui/**`、`lib/state/**`、`package:flutter_riverpod/**`、`package:riverpod/**` |
| **状态与 DI 组装层（新增）** | `lib/state/**` | 领域/引擎层、`lib/platform/**`、`package:flutter_riverpod/**` | `lib/ui/**`、`package:material_ui/**`、`TextEditingController`、`FocusNode`、`toastification` |
| **表现层** | `lib/ui/**` | `lib/state/**`、领域模型、`material_ui` | 直接实例化核心服务、自行维护跨组件业务 `StreamSubscription` |

### 2.2 整体 Provider 依赖图（DAG）

```mermaid
flowchart TD
    subgraph Root["Root ProviderScope (位于 MaterialApp 之上, retry: null)"]
        direction TB
        subgraph Infra["1. 基础设施与启动组装 (app_providers.dart)"]
            bootCfg["appBootstrapProvider"]
            db["appDatabaseProvider"]
            audioLoader["audioLoaderProvider"]
            audioPlayer["audioPlayerProvider"]
            callsigns["callsignLoaderProvider"]
            dxcc["dxccManagerProvider"]
            geo["windowGeometryProvider"]
            audioTracker["audioInitTrackerProvider"]
            exitSig["appExitSignalProvider"]
            audioMon["audioOutputMonitorProvider (native/web)"]
            bootState["appBootProvider (AppBootNotifier)"]
            settingsRaw["appSettingsProvider (Ready后非空)"]
        end

        subgraph Prefs["2. 根级外观偏好 (app_preferences_providers.dart)"]
            lang["appLanguageProvider"]
            theme["appThemeModeProvider"]
        end

        subgraph Settings["3. 设置单一数据源与派生 (settings_providers.dart)"]
            settingsState["settingsStateProvider (SettingsNotifier)"]
            effContest["effectiveContestProvider"]
            stationCall["stationCallsignProvider"]
            trainOpts["trainingOptionsProvider"]
            pendingReplay["pendingReplayProvider"]
            fnKeysRev["functionKeysRevisionProvider"]
            readiness["settingsReadinessProvider"]
        end

        subgraph Domain["4. 竞赛运行服务与流投影 (contest_providers.dart)"]
            inputH["contestInputHandlerProvider"]
            dataMgr["contestDataManagerProvider"]
            contestMgr["contestManagerProvider"]
            timer["contestTimerProvider"]
            phase["sessionPhaseProvider"]
            running["isContestRunningProvider"]
            runId["currentRunIdProvider"]
            contestType["activeContestTypeProvider"]
            elapsed["sessionElapsedProvider"]
            totalDur["sessionTotalDurationProvider"]
            score["sessionScoreProvider"]
            speed["qsoSpeedProvider"]
            review["sessionReviewProvider"]
            warmUp["audioWarmUpProvider"]
            monSnap["audioMonitorSnapshotProvider"]
        end

        subgraph Feature["5. 控制台与日志回放 (qso_console / qso_log)"]
            consoleState["qsoConsoleStateProvider"]
            exchangeRe["allowedExchangeRegexProvider"]
            ignoredKey["ignoredShortcutProvider"]
            qsoList["qsoRecordListProvider (Drift watch)"]
            qsoCorr["qsoCorrectionsProvider"]
            voiceReplay["qsoVoiceReplayProvider (Notifier)"]
        end
    end

    bootCfg --> db & audioLoader & audioPlayer & callsigns & geo & bootState
    db --> dxcc
    db & dxcc & callsigns & audioTracker & exitSig --> bootState
    bootState --> settingsRaw
    bootState -.启动同步.-> lang & theme
    settingsRaw --> settingsState
    settingsState --> effContest & stationCall & trainOpts & pendingReplay & fnKeysRev
    settingsState & dxcc & phase --> readiness

    audioLoader & audioPlayer & settingsRaw & db & callsigns & dxcc & inputH --> dataMgr
    dataMgr --> contestMgr --> timer
    contestMgr --> phase & running & runId & contestType & review
    timer --> elapsed
    phase & timer & trainOpts --> totalDur
    runId & contestMgr --> score
    elapsed & contestMgr --> speed
    audioLoader --> warmUp
    audioMon --> monSnap

    running & contestMgr --> consoleState & ignoredKey
    contestType --> exchangeRe
    runId & phase & db --> qsoList --> qsoCorr
    phase & contestMgr & audioLoader & audioPlayer --> voiceReplay
```

### 2.3 `lib/state/` 模块文件划分（6 个文件）
1. **`lib/state/app_providers.dart`**：基础设施服务 Provider、`appBootProvider`（替代原 `MainAppBootCubit`）、`appSettingsProvider`、`audioOutputMonitorProvider`。
2. **`lib/state/app_preferences_providers.dart`**：`appLanguageProvider`、`appThemeModeProvider`（替代 `_MainAppState` 持有的两个 `ValueNotifier`，同时供 `MaterialApp` 与设置页读写）。
3. **`lib/state/settings_providers.dart`**：`SettingsSnapshot` 不可变快照、`SettingsNotifier` 与所有细粒度派生 Provider（替代 `MainSettingsCubit`、`ContestSettingCubit`、`StationCallsignCubit`、`TrainingOptionsCubit` 及全部 `settingsRevision` 监听）。
4. **`lib/state/contest_providers.dart`**：`ContestInputHandler`、`ContestDataManager`、`ContestManager`、`ContestTimer` 组装，以及全部比赛运行态流投影与派生计算（替代 `_ScoreCubit`、`_TimerCubit`、`_QsoSpeedCubit`、`_RunBtnCubit`）。
5. **`lib/state/qso_console_providers.dart`**：控制台运行态投影、操作事件分发与 `allowedExchangeRegexProvider`（替代 `QsoConsoleCubit` 与 `_ContestTypeCubit`）。
6. **`lib/state/qso_log_providers.dart`**：Drift QSO 表响应式查询与语音回放状态机（替代 `QsoRecordListCubit` 与 `QsoVoiceReplayCubit`）。

---

## 3. 六大核心技术决策与细节设计

### 决策 1：单一根 `ProviderScope` 置于 `MaterialApp` 之上（根治弹窗透传）
- **关键陷阱规避**：绝对不能在 `MaterialApp.home` 内部再包一层子 `ProviderScope(overrides: [appSettingsProvider.overrideWithValue(...)])`。因为 Flutter 的 `showDialog` / `showGeneralDialog` 挂载在 `Navigator` 的 `Overlay` 上，位于 `home` 的**祖先位置**，子 `ProviderScope` 对所有弹窗（`SettingsSheet`、`QsoVoiceReplayDialog`、`KeyReferenceDialog`、`FirstLaunchSetupDialog`、`AudioPreflightDialog`）不可见。
- **正确做法**：
  - 在 [main.dart](../../lib/main.dart#L54) 的 `runApp(...)` 最外层包裹唯一的根 `ProviderScope`：
    - 显式配置 **`retry: (_, _) => null`**，关闭 Riverpod 3.0 默认的异步失败指数退避重试，确保本地 SQLite / 音频启动错误第一时间进入 `_StartupFailure` 故障页，不干扰 `BootTrace` 与用户重试按钮。
  - `appSettingsProvider` 直接注册在根 `ProviderScope` 中，内部读取 `appBootProvider`：当状态为 `AppBootReady` 时返回 `deps.settings`，否则抛出明确诊断信息的 `StateError`。
  - 因为 `MainPage` 及其触发的所有弹窗仅在 `AppBootReady` 之后才会挂载，所有页面和弹窗自动共享同一份根依赖图；**`SettingsSheet` 的 7 个 `.value` 搬运和 `QsoVoiceReplayDialog` 的 `BlocProvider.value` 全部删除**。
  - 在只测局部组件（如 `MainPage`、`SettingsSheet`、`SessionPanel`）的 Widget 测试中，只需在测试根 `ProviderScope` 中 `appSettingsProvider.overrideWithValue(settings)`，整个下游依赖图自动就位。

### 决策 2：首帧防白屏时序与桌面端退出生命周期保真
- **删除 `_BootGate` 与 `HomePage`**，但严格保留 [first_frame_white_screen_design.md](first_frame_white_screen_design.md) 的帧时序契约：
  - `appBootProvider`（`NotifierProvider<AppBootNotifier, AppBootState>`）初始状态为 `AppBootLoading()`，**不在 `build()` 中触发任何 IO**。
  - `MainApp` 改造为 `ConsumerStatefulWidget`：
    - `initState()` 中注册第一个 `addPostFrameCallback` 执行 `boot.markFirstFrame()` + `revealWindow()`，紧接着触发 `unawaited(ref.read(appBootProvider.notifier).start())`。
    - `AppBootNotifier.start()` 内部通过 `ref.read(...)` 读取 `appBootstrapProvider`、`appDatabaseProvider`、`dxccManagerProvider`、`callsignLoaderProvider`、`audioInitTrackerProvider`、`appExitSignalProvider`、`windowGeometryProvider`，保持原有全部启动步骤顺序、超时保护（`databaseHealthTimeout`）、`BootTrace` 打点与 `AppBootFailed(retryable/storage)` 语义。
    - 启动成功后，同步写入 `appLanguageProvider` / `appThemeModeProvider`，随后由 `ref.listen(appBootProvider, ...)` 触发：启动 `startAudioMonitor()`、调用 `prefetchDeferredUi(deps.settings)`、以及在 `warning != null` 时弹出启动警告 Toast。
- **退出清理与 `ref.onDispose` 分工**：
  - 桌面端进程退出（`AppLifecycleListener.onExitRequested`）必须走有界异步清理（[desktop_exit_design.md](desktop_exit_design.md)：置 `exitSignal.requested = true` -> `geometry.flush()` -> `requestAppExit`），继续由 `_MainAppState._handleExitRequest` 通过 `ref.read(...)` 编排，保证退出顺序不变。
  - `appDatabaseProvider`（`unawaited(db.close())`）、`windowGeometryProvider`（`geometry.dispose()`）、`contestManagerProvider`（清理内部 `StreamController`）均注册 `ref.onDispose`，确保 `ProviderContainer` 销毁与测试 `tearDown` 零泄漏。

### 决策 3：重构 `AppSettings` 响应链路，彻底消灭 `settingsRevision` 与 Cubit 内 UI 控制器
- **分层职责**：
  - [app_settings.dart](../../lib/settings/app_settings.dart) 保留为持久化读写与校验门面（保护其 97.5% 既有单测覆盖率），但不再要求外部通过构造参数塞入 `_MainAppState` 的 `ValueNotifier`；`language` / `themeMode` 统一经由 `appLanguageProvider` / `appThemeModeProvider` 更新并落盘。
  - 在 `lib/state/settings_providers.dart` 建立不可变值对象 `SettingsSnapshot`（覆盖 contest、mode、difficulty、duration、phonicType、incomingAccent、audioVolume、stationCallsign、pendingReplay、exchangeConfig 摘要、lowVolumeWarning、verboseLogging、functionKeysRevision 等字段，实现 `==`/`hashCode`），由 `SettingsNotifier` 作为**唯一写入口**管理变更：
    - 所有 UI 修改设置（选比赛、改呼号、改时长、改难度/口音/音量、切换语言/主题、修改站台交换字段、武装/取消 `pendingReplay`、修改 F1–F12 键位）统一调用 `ref.read(settingsStateProvider.notifier)` 的语义化方法。
    - 保留对 `AppSettings.settingsRevision` / `functionKeysRevision` 的向后兼容监听（在 `SettingsNotifier.build()` 中注册监听并于 `ref.onDispose` 移除），确保即便领域层或旧单测直接修改 `AppSettings` 属性，`SettingsNotifier` 也能自动同步刷新而不产生状态漂移。
  - 派生 Provider 精细拆分，避免大范围无效重绘：
    - `effectiveContestProvider`：`Provider<ContestDefinition>`（自动处理 armed replay 优先覆盖）
    - `stationCallsignProvider`：`Provider<String>`
    - `trainingOptionsProvider`：`Provider<TrainingOptions>`
    - `pendingReplayProvider`：`Provider<PendingReplay?>`
    - `settingsReadinessProvider`：`Provider<List<SettingsIssue>>`（组合 `settingsStateProvider` + `dxccManagerProvider` + `sessionPhaseProvider`：会话激活期固定返回空列表，待机期计算 `checkSettingsReadiness`——`AppTopbar` 红点与 `SessionPanel` 状态条共享同一结果，彻底移除 6 处 `ValueListenableBuilder(settingsRevision)`）
- **剥离 `TrainingOptionsCubit` 的 UI 耦合坏味道**：
  - 原 [settings_cubits.dart](../../lib/ui/main_page/settings_cubits.dart#L140-L236) 把 `TextEditingController`、`FocusNode` 与 `toastification.show()` 塞进了 Cubit。
  - 整改后：`SettingsNotifier.setDuration(int raw)` 仅做纯逻辑 clamp 并返回是否触发上限截断（`({int value, bool clamped})`）；`TextEditingController`、`FocusNode`、失焦回填和超限 Warning Toast 全部回归 `settings_sheet.dart` 中的 `_DurationField`（`ConsumerStatefulWidget`），并通过 `ref.listen(trainingOptionsProvider.select((o) => o.duration), ...)` 在未聚焦时同步外部变化。

### 决策 4：用声明式 Stream / 派生 Provider 消灭所有嵌套流胶水

| 原 Cubit / 手工订阅 | 痛点 | Riverpod 3.x 目标设计 |
| :--- | :--- | :--- |
| `MainSettingsCubit` + `_RunBtnCubit` | 分别订阅 `isContestRunningStream` 与 `sessionPhaseStream`，逻辑重叠 | `sessionPhaseProvider`（`NotifierProvider` 或 `StreamProvider` 带同步初值 `contestManager.sessionPhase`）+ `isContestRunningProvider`（派生 `phase != idle`）；退出到 `idle` 时由 `ref.listen` 或回调触发 `removeTrainingKeyGuard()` |
| `_ScoreCubit(context: context)` | 把 `BuildContext` 塞进 Cubit；手工监听 `contestRunIdStream` 再动态切 `ScoreManager` 双流 | `sessionScoreProvider`：`NotifierProvider<SessionScoreNotifier, SessionScoreState>`，在 `build()` 中 **`ref.watch(currentRunIdProvider)`**；每次 `runId` 切换自动重建初值、重新订阅当前 `ScoreManager` 的 raw/verified 流，并在 `ref.onDispose` 自动取消旧订阅 |
| `QsoRecordListCubit` | 监听 `contestRunIdStream` 漏存 `StreamSubscription` 未取消；手动拼接 `sessionPhase` | `qsoRecordListProvider`：`StreamProvider<List<QsoResult>>`（或 `NotifierProvider` 同步初值 `const []`），`ref.watch(currentRunIdProvider)` 驱动 Drift `select().watch()`，结合 `ref.watch(sessionPhaseProvider)` 实时映射 `qsoResultsFromRecords(...)`，旧流自动取消 |
| `_TimerCubit` + `_QsoSpeedCubit` | 各自维护 `StreamSubscription<Duration>` | `sessionElapsedProvider`（监听 `contestTimer.elapseTimeStream`，初值 `Duration.zero`）+ `qsoSpeedProvider`（`FutureProvider<double?>` 或 `AsyncNotifier`，`ref.watch(sessionElapsedProvider)` 自动重算，附带 `ref.mounted` 防并发乱序） |
| `QsoConsoleCubit` + `_ContestTypeCubit` | 4 条嵌套 `StreamSubscription` + 额外 `StreamController` 转发 | `qsoConsoleStateProvider`（`ref.watch(isContestRunningProvider)` 切换监听 `runningManager.stateStream`，暴露不可变 `QsoConsoleSnapshot(state, showPhaseHint)`）、`allowedExchangeRegexProvider`（投影 `activeContestTypeProvider`）、`ignoredShortcutProvider`；操作方法收口为 `qsoConsoleActionsProvider`（或由 `QsoConsoleNotifier` 提供）；`QsoConsole` 直接用 `ref.listen` 替代 `cubit.stream.listen` |
| `QsoVoiceReplayCubit` | 手工订阅 `sessionPhaseStream`；弹窗需 `BlocProvider.value` | `qsoVoiceReplayProvider`（`NotifierProvider<QsoVoiceReplayNotifier, QsoVoiceReplayState>`），用 `ref.listen(sessionPhaseProvider, ...)` 替代 `_phaseSubscription`，异步间隙增加 `if (!ref.mounted) return;`；`QsoRecordList` 用 `ref.listen` 弹 Toast；`QsoVoiceReplayDialog` 直接改 `ConsumerWidget` |
| `TrainingReviewOverlay` 局部订阅 | `didChangeDependencies` 中手动 `context.read<ContestManager>().reviewStream.listen` | `sessionReviewProvider`（`NotifierProvider<SessionReviewNotifier, TrainingRunReview?>`），监听 `contestManager.reviewStream` 提供 `dismiss()`，Overlay 退化为纯 `ConsumerWidget` |
| `VoiceWarmUpChip` | `context.read<AudioLoader>()` + `ValueListenableBuilder` | `audioWarmUpProvider` 桥接 `audioLoader.warmingUp`，组件退化为极简 `ConsumerWidget` |

> **关键细节：关于同步初始值与避免首帧闪烁**
> 对于 `sessionPhaseProvider`、`sessionElapsedProvider`、`qsoRecordListProvider` 等原本同步就有明确初值（如 `ContestSessionPhase.idle`、`Duration.zero`、`const []`）的流状态，优先采用 **`NotifierProvider` 在 `build()` 中同步返回当前值并订阅 `Stream`（在 `ref.onDispose` 取消）**，而非直接暴露 `AsyncValue<T>`。这样既能保留 Riverpod `ref.watch` 依赖自动重算与自动退订的全部优势，又不会让 UI 被迫处理无意义的 `AsyncLoading` 态或造成帧间闪烁。

### 决策 5：跨平台音频监控、延迟加载与可选依赖统一化
1. **Native / Web 音频监控统一**：
   - [audio_monitor_ui_native.dart](../../lib/platform/audio/audio_monitor_ui_native.dart) 删除 `flutter_bloc` 导入与 `wrapWithAudioMonitor(Widget child)`（改为导出平台工厂 `AudioOutputMonitor? resolveAudioOutputMonitor()`，Web 端返回 `null`）。
   - `audioOutputMonitorProvider`（`Provider<AudioOutputMonitor?>`）调用该工厂；`audioMonitorSnapshotProvider` 监听 `monitor.snapshot`；`confirmRunAudioPreflight(BuildContext context, WidgetRef ref)` 直接经 `ref.read` 获取 `monitor` 与 `appSettings`。
   - `AudioStatusBadge`、`AudioAlertToaster`、`WebAudioAlertToaster` 全部升级为 `ConsumerWidget` / `ConsumerStatefulWidget`，移除原 `WebAudioAlertToaster` 中用 `context.read<ContestManager>()` 的耦合。
2. **Web 延迟加载 `SettingsSheet` 保真**：
   - [settings_sheet_launcher_web.dart](../../lib/ui/main_page/settings_sheet_launcher_web.dart) 保持 `deferred as sheet` 不变。
   - `settings_sheet.dart` 的 `showSettingsSheet` 删除 7 个 `context.read` 与双层 `Multi*Provider`，直接 `showGeneralDialog` 返回 `SettingsSheet(...)`。因所有 Provider 位于 `lib/state/`（主包），延迟块加载后天然接入根 `ProviderScope`。
3. **消除 `ReleaseChannelBadge` 的异常控制流**：
   - [release_channel_controls.dart](../../lib/ui/main_page/release_channel_controls.dart#L57-L63) 原本靠 `try { context.read<ContestManager>() } on ProviderNotFoundException` 判断比赛是否运行。
   - 改为 `ReleaseChannelBadge` 使用 `ConsumerWidget`，并令 `isContestRunningProvider` 在 `appBootProvider` 非 `AppBootReady` 时直接返回 `false`，零异常控制流。

### 决策 6：生命周期策略与 `strict-*` 静态分析合规
- **生命周期约定（显式声明，避免误回收）**：
  - 应用基础设施、`appBootProvider`、`appPreferences`、`settingsStateProvider`、`contestManagerProvider`、`qsoRecordListProvider`、`qsoVoiceReplayProvider`、`sessionScoreProvider`、`qsoConsoleStateProvider` 均采用**非 `autoDispose`**（随根 `ProviderContainer` 存活），确保宽窄屏切换、打开/关闭弹窗、暂停会话期间不丢失任何内存状态或音频回放句柄。
  - 仅纯计算型/无状态临时派生（如单次弹窗辅助）或明确需要随组件卸载重置的场景才使用 `.autoDispose`。
- **与 `analysis_options.yaml` 兼容约束**：
  - 所有 `Provider` / `NotifierProvider` 显式写全泛型（满足 `strict-raw-types` 与 `strict-inference`）。
  - 所有 `StreamSubscription` 必须在 `ref.onDispose(() => unawaited(sub.cancel()))` 中显式取消（满足 `cancel_subscriptions: error` 与 `unawaited_futures: error`）。
  - 所有内部创建的 `StreamController` / `ChangeNotifier` 均在 `ref.onDispose` 中关闭（满足 `close_sinks: error`）。
  - 全仓禁止为了绕过 Riverpod 迁移新增未注明的 `// ignore:`。

---

## 4. 全量文件变更清单

### 4.1 依赖、静态检查与 CI 配置（5 个文件）
| 文件 | 变更内容 |
| :--- | :--- |
| [pubspec.yaml](../../pubspec.yaml) | 移除 `dependencies.flutter_bloc` 与 `dev_dependencies.bloc_lint`；新增 `dependencies.flutter_riverpod: ^3.5.0`（若纯 Dart 测试直接 import `package:riverpod/riverpod.dart`，同步显式声明 `riverpod` 以满足 `depend_on_referenced_packages`） |
| [analysis_options.yaml](../../analysis_options.yaml) | 移除末尾 `bloc:` 配置段（L107–L120） |
| [ci.yml](../../.github/workflows/ci.yml) | 移除 `Lint the Bloc/Cubit layer (bloc_lint)` 步骤（L103–L110），保持 `actionlint` 与其余门禁不变 |
| [static_checks.yaml](../../tool/ci/static_checks.yaml) | ① `architecture.domain_forbidden` 新增 `lib/state/**`、`package:flutter_riverpod/**`、`package:riverpod/**`；② 若扩展 `architecture` 支持 `state_paths`（或复查 `architecture.dart`），可进一步禁止 `lib/state/**` 导入 `lib/ui/**` 与 `package:material_ui/**`；③ 使用 `--print-baseline` 同步更新重构涉及的 `complexity.baseline` 条目（只允许下降或随函数重构清理，不允许膨胀） |
| [coverage_thresholds.yaml](../../tool/ci/coverage_thresholds.yaml) | 新增 `lib/state/` 目录覆盖率底线（建议 `min_percent: 95.0`），确保新架构层受同等测试门禁保护 |

### 4.2 新增文件（6 个生产文件 + 1 个测试夹具）
- `lib/state/app_providers.dart`
- `lib/state/app_preferences_providers.dart`
- `lib/state/settings_providers.dart`
- `lib/state/contest_providers.dart`
- `lib/state/qso_console_providers.dart`
- `lib/state/qso_log_providers.dart`
- `test/helpers/riverpod_test_harness.dart`（统一 `ProviderContainer.test` 与 `ProviderScope` 包装辅助）

### 4.3 删除文件（5 个）
- `lib/ui/main_app/home_page.dart`（纯 `MultiRepositoryProvider` 壳，彻底消失）
- `lib/ui/main_app/main_app_boot.dart`（逻辑迁入 `lib/state/app_providers.dart` 或独立为 `lib/state/app_boot_notifier.dart`）
- `lib/ui/main_page/settings_cubits.dart`（迁入 `lib/state/settings_providers.dart`）
- `lib/ui/qso_result_table/qso_result_list/qso_result_list_cubit.dart`（迁入 `lib/state/qso_log_providers.dart`）
- `lib/ui/qso_result_table/qso_voice_replay_cubit.dart`（迁入 `lib/state/qso_log_providers.dart`）

> 对应 `test/settings/settings_cubits_test.dart`、`test/settings/settings_cubits_actions_test.dart`、`test/ui/qso_voice_replay_cubit_test.dart` 同步重命名/迁移至 `test/state/` 下，保持测试路径与源码镜像一致。

### 4.4 生产代码重构清单（全部 21 个保留文件）
| 模块 | 文件 | 关键改造点 |
| :--- | :--- | :--- |
| **入口与启动** | [main.dart](../../lib/main.dart) | `runApp(ProviderScope(retry: (_, _) => null, child: const MainApp()))` |
| | [main_app.dart](../../lib/ui/main_app/main_app.dart) | 改 `ConsumerStatefulWidget`；删除 `_MainAppHome`、`_BootGate`、`MultiRepositoryProvider`、`BlocProvider`、`_language`/`_themeMode` 局部 `ValueNotifier`；`MaterialApp` 直接 watch `appLanguageProvider` / `appThemeModeProvider`；`_BootStateView` 改 `ConsumerWidget` 直接 switch `appBootProvider` |
| | [main_app_bootstrap.dart](../../lib/ui/main_app/main_app_bootstrap.dart) | 保留全部注入点（零破坏 `TestMainAppHarness` 能力），顺手将 `_warmUpVoices` 改为复用注入的 `AudioLoader`（避免临时 `new AudioLoader()`） |
| **主框架与顶栏** | [main_page.dart](../../lib/ui/main_page/main_page.dart) | 移除 `MultiBlocProvider`（6 个 Cubit 全部上移至 `lib/state/`）；`MainPage` / `_HiddenPauseGuard` 改 `ConsumerStatefulWidget` |
| | [app_topbar.dart](../../lib/ui/main_page/app_topbar.dart) | 改 `ConsumerWidget`；直接 watch `effectiveContestProvider`、`trainingOptionsProvider`、`stationCallsignProvider`、`settingsReadinessProvider`；移除 `ValueListenableBuilder(settingsRevision)` |
| | [release_channel_controls.dart](../../lib/ui/main_page/release_channel_controls.dart) | 改 `ConsumerWidget`；用 `ref.read(isContestRunningProvider)` 替代 `ProviderNotFoundException` 捕获 |
| | [rules_card.dart](../../lib/ui/main_page/rules_card.dart) | 改 `ConsumerWidget`，watch `effectiveContestProvider` |
| | [replay_armed_banner.dart](../../lib/ui/main_page/replay_armed_banner.dart) | `cancelReplayWithUndo` 接收 `WidgetRef`（或通过 `ProviderScope.containerOf(context, listen: false)`），调用 `settingsStateProvider.notifier` |
| | [training_review_overlay.dart](../../lib/ui/main_page/training_review_overlay.dart) | 改 `ConsumerWidget`，watch `sessionReviewProvider`，点击回放调用 `settingsStateProvider.notifier.armReplay(...)` |
| | [voice_warm_up_chip.dart](../../lib/ui/main_page/voice_warm_up_chip.dart) | 改 `ConsumerWidget`，watch `audioWarmUpProvider` |
| **设置抽屉** | [settings_sheet.dart](../../lib/ui/main_page/settings_sheet.dart) | 删除 `showSettingsSheet` 中 7 依赖搬运与双层 `Multi*Provider`；各 Tab 面板改 `ConsumerWidget`/`ConsumerStatefulWidget`；Duration 输入框持有本地 `TextEditingController`/`FocusNode` 并监听外部变化；消除 `ValueListenableBuilder(settingsRevision)` |
| **会话面板** | [session_panel.dart](../../lib/ui/main_page/session_panel.dart) | 删除 `MultiBlocProvider` 及文件底部的 4 个私有 Cubit（`_ScoreCubit`、`_TimerCubit`、`_QsoSpeedCubit`、`_RunBtnCubit`）；`_SessionCard` 及子块改 `ConsumerWidget`/`ConsumerStatefulWidget`，按字段细粒度 watch 各自 Provider（计时器高频更新仅重绘 `_TimerBlock` 与 `_ProgressBlock`，不触发整个卡片重绘） |
| **QSO 控制台** | [qso_console.dart](../../lib/ui/main_page/qso_console.dart) | 删除 `QsoConsoleCubit`、`_ContestTypeCubit` 与 `MultiBlocProvider`；`_QsoConsoleBody` 改 `ConsumerStatefulWidget`，用 `ref.listen(qsoConsoleStateProvider, ...)` 与 `ref.listen(ignoredShortcutProvider, ...)` 替代手动监听；`_ActionRow` watch `functionKeysRevisionProvider` 与 `isContestRunningProvider` |
| **QSO 日志与回放** | [qso_log_panel.dart](../../lib/ui/main_page/qso_log_panel.dart) | 改 `ConsumerWidget`，watch `qsoRecordListProvider` / `qsoCorrectionsProvider` |
| | [qso_result_list.dart](../../lib/ui/qso_result_table/qso_result_list/qso_result_list.dart) | 改 `ConsumerStatefulWidget`，用 `ref.listen(qsoVoiceReplayProvider.select((s) => s.notice), ...)` 替代 `BlocListener` |
| | [qso_voice_replay_dialog.dart](../../lib/ui/qso_result_table/qso_voice_replay_dialog.dart) | 删除 `BlocProvider.value` 包装；`QsoVoiceReplayDialog` 与 `_QsoVoiceReplayEntryRow` 改 `ConsumerWidget` |
| **音频监控与平台** | [audio_monitor_ui.dart](../../lib/platform/audio/audio_monitor_ui.dart) / [audio_monitor_ui_native.dart](../../lib/platform/audio/audio_monitor_ui_native.dart) / [audio_monitor_ui_web.dart](../../lib/platform/audio/audio_monitor_ui_web.dart) | 移除 `flutter_bloc` 和 `wrapWithAudioMonitor`；导出 `resolveAudioOutputMonitor()` 接入 `audioOutputMonitorProvider`；`confirmRunAudioPreflight` 改为接收 `WidgetRef`（或 `ProviderContainer`） |
| | [audio_status_badge.dart](../../lib/ui/main_page/audio_status_badge.dart) | 改 `ConsumerWidget`，watch `audioMonitorSnapshotProvider` |
| | [audio_alert_toaster.dart](../../lib/ui/main_page/audio_alert_toaster.dart) | 改 `ConsumerStatefulWidget`，通过 `ref.listen(sessionPhaseProvider, ...)` 与 `ref.listen(audioMonitorSnapshotProvider, ...)` 触发告警 |
| | [web_audio_alert_toaster.dart](../../lib/platform/audio/web/web_audio_alert_toaster.dart) | 改 `ConsumerStatefulWidget`，使用 `ref.listen(sessionPhaseProvider, ...)`（仍保留 `sessionRunning`/`phaseChanges` 测试缝隙） |
| **设置与领域轻调** | [app_settings.dart](../../lib/settings/app_settings.dart) | 保留全部现有 API 与测试契约，确认 `language` / `themeMode` 写入同时同步内部状态或与 `appLanguageProvider` / `appThemeModeProvider` 单向闭环 |

---

## 5. 测试体系重构与覆盖率保障方案

当前代码库有 **169 个测试文件**（覆盖率 ~98.5%），其中 **27 个测试文件**直接涉及 `flutter_bloc` / `Cubit` / `BlocProvider` / `RepositoryProvider`。这套测试资产是本次「单 PR 一步到位」最大的安全网。

### 5.1 统一测试夹具（`test/helpers/riverpod_test_harness.dart`）
提供两个核心测试工具，替代全库 112 处散落的 `MultiRepositoryProvider` / `MultiBlocProvider` 嵌套：
1. **`createTestContainer({List<Override> overrides = const [], ...})`**
   - 底层调用 Riverpod 3.0 新增的 **`ProviderContainer.test(retry: (_, _) => null, overrides: ...)`**（测试结束自动 `dispose`，无需手动 `addTearDown(container.dispose)`）。
   - 支持一键传入 `AppSettings`、`AppDatabase`、`ContestManager`、`DxccManager`、`AudioOutputMonitor` 等常用测试替身。
2. **`pumpScopedApp(WidgetTester tester, Widget child, {List<Override> overrides = const [], Locale locale = const Locale('en')})`**
   - 统一包裹 `ProviderScope(retry: (_, _) => null, overrides: ...)` + `ToastificationWrapper` + `MaterialApp` + 本地化配置，显著压缩所有 Widget 测试的样板代码。

### 5.2 27 个受影响测试文件的迁移分类
1. **启动与 Harness 测试（3 个）**：
   - [main_app_harness.dart](../../test/helpers/main_app_harness.dart)：新增 `List<Override> get providerOverrides`（覆写 `appBootstrapProvider`），同时兼容 `MainApp(bootstrap: ...)` 或直接通过 `ProviderScope(overrides: harness.providerOverrides)` 注入。
   - `test/ui/main_app/main_app_boot_test.dart`：改为用 `ProviderContainer.test()` 直接测 `appBootProvider` 的全状态机路径（Loading -> Ready / StorageFailed / Timeout / Aborted / Warning）。
   - `test/ui/main_app/main_app_test.dart`：包裹 `ProviderScope`，验证首帧 Splash、退出清理、多标签/存储警告及语言主题切换。
2. **状态层纯单元测试（迁入 `test/state/`，新增 + 改写约 6 个文件）**：
   - 将原 `settings_cubits_test.dart`、`settings_cubits_actions_test.dart`、`qso_voice_replay_cubit_test.dart`、`qso_voice_replay_paths_test.dart` 迁移为针对 `settingsStateProvider`、`qsoVoiceReplayProvider` 的 `ProviderContainer.test()` 单元测试。
   - 新增 `test/state/contest_providers_test.dart`、`test/state/qso_console_providers_test.dart`、`test/state/qso_log_providers_test.dart`，专门覆盖：
     - `runId` 切换时 `sessionScoreProvider` 与 `qsoRecordListProvider` 的旧流自动退订与状态重置；
     - `qsoSpeedProvider` 的 0 秒 / 空日志 / 少于 6 条 / 大于等于 6 条滚动速率分支；
     - `settingsReadinessProvider` 在待机 vs 运行/暂停态的差异行为；
     - `ref.mounted` 在异步操作完成前容器已释放的安全退出分支；
     - `appSettingsProvider` 在启动未完成前读取抛 `StateError` 的防御分支。
3. **Widget 与集成测试（约 18 个文件）**：
   - `main_page_layout_test.dart`、`settings_sheet_test.dart`、`settings_sheet_actions_test.dart`、`session_panel_controls_test.dart`、`session_panel_end_confirm_test.dart`、`qso_console_test.dart`、`qso_console_phase_test.dart`、`qso_log_panel_test.dart`、`qso_result_list_test.dart`、`qso_voice_replay_dialog_test.dart`、`audio_alert_toaster_test.dart`、`audio_status_badge_test.dart`、`audio_monitor_ui_native_test.dart`、`training_review_overlay_test.dart`、`training_review_overlay_extra_test.dart`、`voice_warm_up_chip_test.dart`、`release_channel_menu_test.dart`、`first_launch_setup_dialog_test.dart`、`audio/ssb_baseband_agc_test.dart`、`platform/compute_pool_test.dart`（后两个检查是否有注释/无关引用一并清理）。
   - 全部将 `MultiRepositoryProvider` / `MultiBlocProvider` 替换为 `ProviderScope(overrides: ...)`，并补充 `_DurationField` 失焦回填与超限 Toast 的 Widget 断言（补足从 `TrainingOptionsCubit` 移出后的 UI 覆盖率）。

---

## 6. 单 PR 内部实施顺序与最终验收门禁

虽然以**单个 PR** 交付，但实施时严格遵循 [AGENTS.md](../../AGENTS.md)（从最新 `main` 切出 `refactor/riverpod-3-state-management` 分支，绝不在 `main` 上操作），并按以下 7 个内部里程碑顺序推进，降低大重构过程中的排错成本：

1. **里程碑 1（骨架与依赖）**：修改 `pubspec.yaml` 引入 `flutter_riverpod: ^3.5.0`；建立 `lib/state/` 全部 6 个文件与 `test/helpers/riverpod_test_harness.dart`；跑通 `test/state/` 全部纯单元测试。
2. **里程碑 2（启动与根容器）**：改造 `lib/main.dart`、`main_app.dart`，删除 `home_page.dart`、`main_app_boot.dart`；跑通 `main_app_boot_test.dart` 与 `main_app_test.dart`。
3. **里程碑 3（设置与顶栏链路）**：改造 `settings_sheet.dart`、`app_topbar.dart`、`rules_card.dart`、`replay_armed_banner.dart`、`release_channel_controls.dart`，删除 `settings_cubits.dart`；跑通全部设置/顶栏/首启弹窗测试。
4. **里程碑 4（会话与日志回放链路）**：改造 `session_panel.dart`、`qso_log_panel.dart`、`qso_result_list.dart`、`qso_voice_replay_dialog.dart`、`training_review_overlay.dart`，删除 `qso_result_list_cubit.dart` 与 `qso_voice_replay_cubit.dart`；跑通会话/日志/回放测试。
5. **里程碑 5（控制台与跨平台音频监控）**：改造 `qso_console.dart`、`main_page.dart`、`voice_warm_up_chip.dart`、`audio_monitor_ui_*.dart`、`audio_status_badge.dart`、`audio_alert_toaster.dart`、`web_audio_alert_toaster.dart`；跑通全量 `flutter test`。
6. **里程碑 6（清除遗留与治理更新）**：
   - 从 `pubspec.yaml`、`analysis_options.yaml`、`.github/workflows/ci.yml` 彻底清除 `flutter_bloc` 与 `bloc_lint`；
   - 更新 `tool/ci/static_checks.yaml`（架构禁止规则 + 更新 `complexity.baseline`）与 `tool/ci/coverage_thresholds.yaml`（新增 `lib/state/` 底线）；
   - 全仓 `grep` 确认零残留 `flutter_bloc` / `BlocProvider` / `RepositoryProvider` / `Cubit` / `bloc_lint`。
7. **里程碑 7（全量本地门禁验收）**：按 CI 相同口径执行全部验收命令，全部退出码 `0` 后提交并开 PR：
   - `dart format --output=none --set-exit-if-changed lib test tool`
   - `flutter analyze --fatal-infos --fatal-warnings`
   - `tool/packaging/dry_run`、`tool/web/builder`、`tool/ci` 三个子包 `dart analyze --fatal-infos --fatal-warnings`
   - `(cd tool/ci && dart run bin/static_checks.dart --repo ../..)`
   - `flutter test --coverage` + `(cd tool/ci && dart run bin/coverage.dart report --repo ../.. --lcov ../../coverage/lcov.info --base main)`（确认 Diff ≥ 92.0%、所有目录 ≥ 底线、Total ≥ 95.5%）
   - `flutter build web --no-pub`（关键！验证 `*_web.dart` 条件导入与 `deferred as sheet` 延迟加载编译零错误，弥补 Dart VM 单测不编译 Web 分支的盲区）
   - `actionlint` 校验修改后的 `.github/workflows/ci.yml`

---

## 7. 风险矩阵与针对性兜底

| 风险项 | 触发原因 | 预防与兜底措施 |
| :--- | :--- | :--- |
| **弹窗找不到依赖** | 误在 `MaterialApp.home` 下嵌套子 `ProviderScope` 做 override | 严格坚持「全局唯一根 `ProviderScope` 位于 `MaterialApp` 之上」，并由 `settings_sheet_test.dart`、`qso_voice_replay_dialog_test.dart`、`main_app_test.dart` 端到端验证 |
| **Riverpod 3 默认自动重试干扰启动失败页** | 3.0 对失败异步 Provider 默认指数退避重试 10 次 | 在根 `ProviderScope` 与 `createTestContainer` 统一设置 `retry: (_, _) => null` |
| **Web 条件导入编译失败** | `flutter test` 运行在 Dart VM，不编译 `*_web.dart` 和 `lib/**/web/**` | 将 `flutter build web` 列为必跑验收门禁，专门验证 `audio_monitor_ui_web.dart`、`web_audio_alert_toaster.dart`、`settings_sheet_launcher_web.dart` |
| **首帧渲染时序或退出清理退化** | Provider 惰性求值时机改变导致 IO 提前到首帧前，或 dispose 顺序错乱 | `appBootProvider` 严格保持 `AppBootLoading` 初值且仅在 `addPostFrameCallback` 触发 `start()`；退出路径保留 `AppLifecycleListener.onExitRequested` 显式编排 |
| **圈复杂度 / 80 行门禁超标** | `AppTopbar.build`、`_SessionHeader.build`、`_TrainingPanel.build` 等函数已在 `complexity.baseline` 中 | 改写时将派生计算抽入 `lib/state/`，避免向已有大函数增加分支/行数，并用 `--print-baseline` 校验只降不升 |
| **单 PR 92% Diff 覆盖率门槛** | 大体量重构时，新增 `lib/state/` 若存在未覆盖的异常或边界分支会拉低 Diff 覆盖率 | 为 `lib/state/` 编写高密度 `ProviderContainer.test()` 单测，删除无用防御死代码，合入前本地直接运行 `tool/ci/bin/coverage.dart report --base main` 核验精确数值 |
