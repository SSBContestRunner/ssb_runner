# 同题挑战开始 RUN 后挑战信息保持与实时对比展示设计

> 状态：技术方案定稿（待代码实施）
> 日期：2026-12-13
> 分支：`docs/challenge-active-display-design`（基于 `main@446fe3f`）
> 适用范围：Flutter 桌面端（Windows / macOS / Linux）与桌面 Web（`app.ssbrunner.com` / `nightly.ssbrunner.com`）的训练主界面与设置抽屉
> 关联文档：[赛后成绩分享与同题挑战设计](./session_share_and_challenge_design.md)、[赛制/交换错配设计](./replay_contest_mismatch_design.md)
> 待实施涉及文件清单（本文档所在分支**不修改任何代码**）：
> - [lib/contest_run/new/contest_manager.dart](../../lib/contest_run/new/contest_manager.dart)
> - [lib/ui/main_page/settings_cubits.dart](../../lib/ui/main_page/settings_cubits.dart)
> - [lib/ui/main_page/main_page.dart](../../lib/ui/main_page/main_page.dart)
> - [lib/ui/main_page/challenge_armed_banner.dart](../../lib/ui/main_page/challenge_armed_banner.dart)
> - [lib/ui/main_page/session_panel.dart](../../lib/ui/main_page/session_panel.dart)
> - [lib/ui/main_page/settings_sheet.dart](../../lib/ui/main_page/settings_sheet.dart)
> - `lib/l10n/app_en.arb`、`app_zh.arb`、`app_zh_Hans.arb`、`app_zh_Hant.arb`、`app_ja.arb`（及生成代码）
> - `test/contest_challenge_flow_test.dart`、`test/settings/settings_cubits_test.dart`、`test/share_ui_test.dart`、`test/ui/main_page_layout_test.dart`、`test/ui/settings_sheet_test.dart`

---

## 0. 结论摘要

| # | 议题 | 已确认结论 |
| --- | --- | --- |
| 1 | **问题现象** | 装载「同题挑战」后点击「开始挑战（RUN）」，`SessionPanel` 顶栏的挑战胶囊（`ChallengeStatusCapsule`）与副标题中的模式/难度瞬间消失，赛制名称、`AppTopbar` 标题与 `RulesCard` 赛制规则、以及暂停时打开的 `SettingsSheet` 全部回退到用户常规设置；本局音频虽按挑战种子/参数运行，但界面完全丢失挑战上下文。 |
| 2 | **核心根因** | 1. **状态层**：按「挑战不覆写常规设置」设计，`ContestManager.startContest()` 开局校验通过后直接调用 `settings.clearPendingChallenge()` 并触发 `settingsRevision`；而保存本局锁定参数的 `_activeRun`（`TrainingRunMetadata`）既未对外暴露也未在 `stopContest()` 清空，`ContestSettingCubit` / `TrainingOptionsCubit` 仅监听 `AppSettings` 导致立刻回退。<br>2. **展示层**：[session_panel.dart](../../lib/ui/main_page/session_panel.dart#L85-L87) 在非空闲态硬编码 `pendingChallenge = isActive ? null : settings.pendingChallenge`，主动隐藏了胶囊与副标题元数据。 |
| 3 | **单一真实数据源原则** | **严禁通过延迟清空 `pendingChallenge` 来绕过**（否则崩溃或浏览器刷新后会在下次启动意外残留）。待命态（`idle`）读取 `AppSettings.pendingChallenge` / `effective*`；运行、暂停与恢复倒计时期间（`running / paused / resuming`）统一以内存中的 `ContestManager.activeRun` 为唯一数据源；`stopContest()` 清空 `_activeRun` 后自动恢复常规设置。 |
| 4 | **双态胶囊与横幅策略** | 抽象 `ChallengeDisplayInfo` 视图模型区分 `待命态（可取消并撤销）` 与 `进行中（只读，不可取消）`。运行态继续在 `SessionPanel` 顶栏显示 `ChallengeStatusCapsule`（点击弹层展示「挑战进行中」与全部 6 项锁定参数，隐藏取消按钮），并在 `SettingsSheet` 对应面板顶部展示只读横幅。 |
| 5 | **已确认新增展示：紧凑实时挑战目标行** | **用户确认选择方案 1**：在 `SessionPanel` 的 `_SessionStatsBlock` 内（校验分/原始分行正下方、速率/QSO 分隔线上方）仅在活跃挑战态额外渲染一行紧凑信息（`Key('challengeLiveTargetRow')`），左侧展示对手呼号与目标分，右侧基于**校验分**实时计算并展示当前分差（领先/平局/落后），通过微调卡片内垂直间距保持 1024×700 运行态零滚动、零溢出。 |
| 6 | **文案与交付边界** | 仅新增 2 个 ARB key（`challengeActiveTitle`、`challengeActiveHint`），同步 4 语种（`en / zh / zh_Hans / zh_Hant / ja`）；本分支仅固化设计方案，**不修改任何代码文件**。 |

---

## 1. 问题现象与现状时序

### 1.1 用户侧观察到的异常表现

当用户在常规设置（例如 `CQ WW · 主叫 · 初级 · 10 分钟`）下通过顶栏入口或 Web `?challenge=` 装载了一个参数不同的同题挑战（例如 `BA4YYY · CQ WPX · 堆叠 · 高级 · 日本口音 · 15 分钟 · 9,870 分`）后：

1. **待命态正常**：`SessionPanel` 顶栏显示 `挑战 BA4YYY · 9,870 ▾` 胶囊与 `CQ WPX · 堆叠 · 高级 · 15 分钟` 副标题，`AppTopbar` 与 `RulesCard` 也同步预览 `CQ WPX`。
2. **点击「开始挑战」进入 RUN 后异常**：
   - `SessionPanel` 顶栏胶囊直接消失，副标题退化为 `CQ WW · 15 分钟`（赛制跳回常规设置，模式与难度消失，仅计时器总时长保留 15 分钟）；
   - `AppTopbar` 主副标题与右下角 `RulesCard` 赛制规则卡片同时跳回 `CQ WW · 主叫 · 初级`，与耳中实际运行的 `CQ WPX` 堆叠题目规则发生错配；
   - 运行或暂停期间打开 `SettingsSheet`，挑战待命横幅消失，抽屉内只读展示的赛制、模式、难度、口音与时长均显示为用户的常规设置而非本局真实参数。

### 1.2 现状执行时序

```mermaid
sequenceDiagram
    participant U as "用户点击「开始挑战」"
    participant CM as "ContestManager"
    participant AS as "AppSettings"
    participant SC as "ContestSettingCubit / TrainingOptionsCubit"
    participant UI as "SessionPanel / AppTopbar / RulesCard"

    U->>CM: "startContest()"
    CM->>CM: "RunPlanResolver.resolve() -> RunPlanSource.challenge"
    CM->>CM: "_applyPlanOutcome() -> settings.clearPendingChallenge()"
    CM->>AS: "移除 setting_pending_challenge_v1"
    AS-->>SC: "settingsRevision++"
    SC->>AS: "重算 effectiveContestId / effectiveModeId / effectiveDifficultyId"
    Note over AS,SC: "pendingChallenge 已为空 -> 回退读取常规设置"
    SC-->>UI: "emit(常规设置)"
    CM->>CM: "_activeRun = TrainingRunMetadata(challengeTarget: ...)"
    CM-->>UI: "isContestRunning = true / phase = running"
    Note over UI: "SessionPanel 判定 isActive == true, 将 pendingChallenge 置空, 胶囊与元数据消失"
```

---

## 2. 根本原因剖析

逐文件排查后，确认问题由**状态层**与**展示层**两组耦合缺陷共同导致：

### 2.1 状态层根因

1. **开局即消费 `pendingChallenge` 且不回写常规设置，但缺少运行期数据源承接**：
   - 依据 [contest_manager.dart](../../lib/contest_run/new/contest_manager.dart#L502-L510)，本地重放（`RunPlanSource.pending`）会调用 `settings.commitRunSpec(plan)` 覆写常规设置；而同题挑战（`RunPlanSource.challenge`）按设计不改写常规设置，仅调用 `settings.clearPendingChallenge()`。
   - `clearPendingChallenge()` 触发 `settingsRevision` 递增，此时 [settings_cubits.dart](../../lib/ui/main_page/settings_cubits.dart#L36-L168) 中的 `ContestSettingCubit` 和 `TrainingOptionsCubit` 立刻重读 `AppSettings.effective*`，由于 `pendingChallenge` 已被清空，两个 Cubit 全部回退到常规设置。
2. **`_activeRun` 未对外暴露且生命周期不完整**：
   - `ContestManager` 在 [contest_manager.dart](../../lib/contest_run/new/contest_manager.dart#L295-L310) 创建了包含本局完整赛制、模式、难度、口音、锁定时长与 `challengeTarget` 的 `_activeRun`（`TrainingRunMetadata`），但该字段是私有的，UI 层无法读取。
   - 同时 [contest_manager.dart](../../lib/contest_run/new/contest_manager.dart#L610-L649) 的 `stopContest()` 在结束后并未将 `_activeRun` 置回 `null`，若直接对外暴露会造成结束后仍残留上一局元数据。
3. **待命态设置守卫与部分选项对齐存在缺口**：
   - `AppSettings._hasArmedReplay`（[app_settings.dart](../../lib/settings/app_settings.dart#L704-L707)）已包含 `_settingPendingChallenge`，但 [settings_cubits.dart](../../lib/ui/main_page/settings_cubits.dart#L53-L60) 的 `ContestSettingCubit.changeContest` 与 `TrainingOptionsCubit._isReplayArmed`（line 175）仅检查了 `pendingReplay != null`。
   - `TrainingOptionsCubit._readOptions`（[settings_cubits.dart](../../lib/ui/main_page/settings_cubits.dart#L147-L154)）在待命态直接读取 `settings.contestDuration` 与 `settings.incomingAccent`，未优先读取 `pendingChallenge` 锁定的时长和口音。

### 2.2 展示层根因

1. **`SessionPanel` 运行态显式抹除挑战显示**：
   - [session_panel.dart](../../lib/ui/main_page/session_panel.dart#L85-L87) 硬编码：
     ```dart
     final pendingChallenge = isActive ? null : settings.pendingChallenge;
     ```
   - 导致进入 `running / paused / resuming` 后，`_SessionHeader._buildTitleRow`（lines 415-421）不再渲染 `ChallengeStatusCapsule`，`_HeaderMetadataLine`（lines 369-387）不再填充模式和难度，赛制名也回落为常规 `contest.name`。
2. **`AppTopbar`、`RulesCard` 与 `SettingsSheet` 跟随回退**：
   - [app_topbar.dart](../../lib/ui/main_page/app_topbar.dart#L25-L68) 与 [rules_card.dart](../../lib/ui/main_page/rules_card.dart#L15-L18) 消费 `ContestSettingCubit` 和 `TrainingOptionsCubit`，开局后直接展示常规赛制和规则，与运行态考题脱节。
   - [settings_sheet.dart](../../lib/ui/main_page/settings_sheet.dart#L393-L450) 仅根据 `settings.pendingChallenge` 渲染 `ChallengeArmedBanner`，运行或暂停期间打开设置抽屉无法看到任何挑战进行中的说明。

---

## 3. 设计原则与反模式排除

### 3.1 排除「推迟调用 `clearPendingChallenge()`」的反模式

表面上看，如果把 `settings.clearPendingChallenge()` 从 `startContest()` 推迟到 `stopContest()`，似乎也能在运行期间保留挑战胶囊，但该方案存在**不可接受的副作用**，必须排除：

1. **破坏跨重启与页面刷新语义**：`pendingChallenge` 持久化在 `SharedPreferencesWithCache` 中。若推迟清空，在桌面端异常退出或浏览器标签页刷新后，下一局冷启动会再次自动装载同一场挑战，违背「挑战仅驱动当前这一局」的契约。
2. **违背既有行为契约与测试**：[contest_challenge_flow_test.dart](../../test/contest_challenge_flow_test.dart#L106-L108) 已明确断言开局成功瞬间 `settings.pendingChallenge` 必须为 `null`，而前置校验（如缺少呼号/交换字段）失败时才保留。
3. **待命与运行语义混淆**：待命态挑战允许「取消挑战（带撤销 toast）」，运行态挑战只能通过「结束本次训练」中止；保留 `pendingChallenge` 会让两套操作入口互相冲突。

### 3.2 核心设计原则

1. **单一真实数据源**：
   - `idle` 待命态：由 `AppSettings`（`pendingChallenge` / `pendingReplay` / 常规设置）驱动。
   - `running / paused / resuming` 活跃态：由内存中的 `ContestManager.activeRun` 驱动，与 `SharedPreferences` 彻底解耦。
   - `stopContest()` 回到 `idle` 时：`activeRun` 置空，UI 自动无缝恢复用户原始常规设置。
2. **明确区分「待命」与「进行中」**：UI 文案、弹层及横幅明确区分 `ChallengeArmed`（待命，可取消）与 `ChallengeActive`（进行中，只读不可取消）。
3. **运行态补全实时对手目标与分差感知**：在 `SessionPanel` 得分区域增加一行紧凑的实时 VS 对比（对手目标分 + 当前校验分差），既避免窄屏胶囊折叠后看不到目标分，又在局内持续提供竞技反馈。
4. **严格保持 1024×700 零溢出与零滚动**：在增加实时目标行后，同步微调运行态卡片内边距与行间距，确保最小窗口与大字号/多语种下不触及滚动与裁剪阈值。

---

## 4. 详细技术方案

### 4.1 `ContestManager` 活跃运行态生命周期

修改目标：[lib/contest_run/new/contest_manager.dart](../../lib/contest_run/new/contest_manager.dart)

1. **暴露只读活跃运行快照**：
   - 新增 getter：
     ```dart
     TrainingRunMetadata? get activeRun => _activeRun;
     bool get isActiveChallenge => _activeRun?.challengeTarget != null;
     ```
2. **调整 `startContest()` 中的赋值顺序以消除单帧闪烁**：
   - 将 `_activeRun = TrainingRunMetadata(...)` 的构造与赋值**提前到 `_applyPlanOutcome(...)` 之前**（此时 `callsignPoolEmpty` 与 `_stationExchangeErrors(plan)` 等所有前置校验已通过，且两者之间没有任何 `await`）。
   - 这样当 `_applyPlanOutcome` 内部调用 `settings.clearPendingChallenge()` 同步触发 `settingsRevision` 通知监听者时，`contestManager.activeRun` 已经就绪，UI 不会出现一帧常规设置闪烁。
3. **在 `stopContest()` 中及时清空 `_activeRun`**：
   - 进入 `stopContest()` 后，先用局部变量 `final run = _activeRun;` 捕获本局元数据供后续异步 `_finishRun(run, ...)` 落库使用，随即将 `_activeRun = null;` 置于广播 `_isContestRunningStreamController.sink.add(false)` 与 `_setSessionPhase(ContestSessionPhase.idle)` **之前**。
   - 保证所有监听流在收到结束事件的同一同步帧读取 `activeRun` 时已为 `null`，从而干净恢复常规设置。

```mermaid
stateDiagram-v2
    [*] --> IdleArmed: "armChallenge() 写入 pendingChallenge"
    IdleArmed --> IdleArmed: "前置校验失败: 保留 pendingChallenge"
    IdleArmed --> Running: "startContest() 通过校验: 先设 _activeRun, 再 clearPendingChallenge()"
    Running --> Paused: "pauseContest(): 保持 _activeRun"
    Paused --> Resuming: "beginResume(): 保持 _activeRun"
    Resuming --> Running: "completeResume(): 保持 _activeRun"
    Running --> IdleOrdinary: "stopContest(): 快照 run -> _activeRun = null -> 发 Review"
    Paused --> IdleOrdinary: "stopContest(): 快照 run -> _activeRun = null -> 发 Review"
    IdleOrdinary --> [*]: "UI 自动恢复常规设置"
```

### 4.2 `ContestSettingCubit` 与 `TrainingOptionsCubit` 运行期锁定投影

修改目标：[lib/ui/main_page/settings_cubits.dart](../../lib/ui/main_page/settings_cubits.dart)、[lib/ui/main_page/main_page.dart](../../lib/ui/main_page/main_page.dart)

1. **依赖注入与流订阅**：
   - 为 `ContestSettingCubit` 与 `TrainingOptionsCubit` 增加可选参数 `ContestManager? contestManager`（默认 `null`，兼容现有直接实例化它们的单元测试）。
   - 在 [main_page.dart](../../lib/ui/main_page/main_page.dart#L73-L84) 创建这两个 Cubit 时传入 `contestManager: context.read<ContestManager>()`。
   - 两个 Cubit 在构造函数中除 `appSettings.settingsRevision` 外，额外订阅 `contestManager?.isContestRunningStream`，并在 `close()` 中取消订阅。
2. **三层优先级投影**：`activeRun`（运行/暂停期） > `pendingChallenge / pendingReplay`（待命期） > 常规设置。
   - **`ContestSettingCubit`**：
     - 若 `activeRun != null`，投影 `ContestRegistry.byId(activeRun.contestId)`；否则回退 `ContestRegistry.byId(_appSettings.effectiveContestId)`。
     - `changeContest` 的写保护除 `pendingReplay != null` 外，同步覆盖 `pendingChallenge != null`。
   - **`TrainingOptionsCubit`**：
     - 运行期（`activeRun != null`）直接从 `activeRun` 投影：`modeId`、`difficultyId`、`configuredDurationMinutes ?? settings.contestDuration`、`IncomingAccent.fromId(activeRun.accentId)`，使 `AppTopbar` 副标题与运行期 `SettingsSheet` 完全反映本局真实锁定参数。
     - 待命期（`activeRun == null`）若存在 `pendingChallenge`，`duration` 与 `incomingAccent` 也优先读取 `pendingChallenge` 的锁定值（`durationMinutes`、`accentId`），消除待命期设置抽屉「训练」与「音频」页签中表单值与顶部挑战横幅不一致的问题。
     - `_isReplayArmed`（或重命名为 `_hasArmedPlan`）同步检查 `_settings.pendingReplay != null || _settings.pendingChallenge != null`。

### 4.3 统一挑战展示视图模型与双态组件

修改目标：[lib/ui/main_page/challenge_armed_banner.dart](../../lib/ui/main_page/challenge_armed_banner.dart)

1. **引入不可变视图模型 `ChallengeDisplayInfo`**：
   - 字段：`contestId`、`contestName`、`modeId`、`difficultyId`、`accentId`、`durationMinutes`、`target`（`ChallengeTarget`）、`isActive`（`bool`）、`pending`（`PendingChallenge?`）。
   - 提供两个命名构造/工厂方法：
     - `ChallengeDisplayInfo.fromPending(PendingChallenge pending)`：`isActive = false`，保留 `pending` 引用以支持取消与撤销 toast。
     - `ChallengeDisplayInfo.fromActiveRun(TrainingRunMetadata run)`：要求 `run.challengeTarget != null`，设置 `isActive = true`、`pending = null`——**从类型层面保证运行态绝不会渲染「取消挑战」与撤销操作**。
   - 共享标签格式化辅助函数（`challengeContestLabel`、`challengeModeLabel`、`challengeDifficultyLabel`、`challengeTargetName`、`challengeTargetCapsuleText`）改为面向 `ChallengeDisplayInfo`（或提供兼容封装）。
2. **扩展 `ChallengeStatusCapsule` 为双态**：
   - 同时支持传入 `ChallengeDisplayInfo`（可保留现有 `PendingChallenge` 兼容构造，避免破坏外部调用或测试签名）。
   - 胶囊胶囊按钮本身继续展示 `🏆 挑战 <对手> · <目标分> ▾`（受 `showTarget` 控制）。
   - 弹层差异：
     - **待命态（`!info.isActive`）**：保持现有标题「挑战待命」、提示「赛制、模式、难度、口音与时长已被挑战锁定。」以及底部「取消挑战」（`Key('challengePanelCancel')`）按钮。
     - **进行中（`info.isActive`）**：Tooltip 与弹层标题切换为「挑战进行中」（`l10n.challengeActiveTitle`）；保留赛制、模式、难度、口音、时长、对手目标分 6 项只读明细；底部提示切换为 `l10n.challengeActiveHint`；**不渲染「取消挑战」按钮**。
3. **扩展 `ChallengeArmedBanner` 为双态**：
   - 在进行中态展示 `l10n.challengeActiveTitle` 标题、挑战详情与目标行、以及 `l10n.challengeActiveHint`，并隐藏右下角的「取消挑战」按钮。

### 4.4 `SessionPanel` 顶栏延续与紧凑实时挑战目标行（已确认）

修改目标：[lib/ui/main_page/session_panel.dart](../../lib/ui/main_page/session_panel.dart)

#### 4.4.1 顶栏胶囊与元数据延续

1. 在 `_SessionCard` 中区分「用于开始按钮的待命挑战」与「用于展示的挑战信息」：
   - `pendingChallenge = isActive ? null : settings.pendingChallenge`（仅驱动 `idle` 态 `_RunButton` 文案「开始挑战」）。
   - `activeRun = isActive ? context.read<ContestManager>().activeRun : null`。
   - `displayChallenge`：若 `activeRun?.challengeTarget != null` 取 `ChallengeDisplayInfo.fromActiveRun(activeRun!)`；否则若 `pendingChallenge != null` 取 `ChallengeDisplayInfo.fromPending(pendingChallenge)`；否则为 `null`。
   - 注：因为 `_RunBtnCubit` 监听 `contestManager.sessionPhaseStream`，每次 `idle <-> running <-> paused <-> resuming` 阶段切换都会触发 `_SessionCard` 重建，及时读取最新 `activeRun`。
2. `_SessionHeader` 统一接收 `displayChallenge`：
   - `_layoutCapsules` 与 `_fitChallengeCapsule` 在四态下均按当前 `_StatusChip` 实际宽度（`Ready` / `Running` / `Paused` / `Resuming`）动态计算预算，确保 `1024×700` 下任何语种都不会发生顶栏溢出。
   - `_buildTitleRow` 在 `running / paused / resuming` 期间继续渲染 `ChallengeStatusCapsule`。
   - `_buildMetadataItems` 只要 `displayChallenge != null` 就输出其锁定的 `赛制 · 模式 · 难度 · 时长`（`duration` 由 `frozenTotal.inMinutes` 提供）。

#### 4.4.2 新增紧凑实时挑战目标与分差行（用户确认方案 1）

在 `_SessionStatsBlock` 内增加独立紧凑组件 `_ChallengeLiveTargetRow`（`Key('challengeLiveTargetRow')`）：

1. **展示时机**：
   - **仅在活跃挑战态**（`isActive && activeChallenge != null`，包含 `running / paused / resuming`）渲染。
   - 待命态（`idle`）与普通局/重放局不渲染，保证待命态的既有布局与断言完全不变。
2. **组件位置与数据绑定**：
   - 将 `activeTarget = isActive ? activeRun?.challengeTarget : null` 传入 `_SessionStatsBlock`。
   - 摆放在 `_SessionStatsBlock` 的 `BlocBuilder<_ScoreCubit, _ScoreData>` 内部：位于「校验分 / 原始分」行正下方、「速率 / QSO / 系数」顶部分隔线上方。
   - 直接复用 `_ScoreCubit` 广播的 `verifiedScore.score` 实时计算，**不新增额外 Stream 订阅或定时器**。
3. **文案、口径与视觉规范**：
   - **分差口径**：`final delta = score.score - target.score;`（严格使用**校验分** `verifiedScore`，与赛后 `_VsCard` 结算口径 100% 一致，避免开局虚高或错报）。
   - **单行结构**（高度约 `20–22dp`，内边距 `horizontal: 8, vertical: 3`，圆角 `6dp`，背景为 `scheme.tertiaryContainer.withValues(alpha: 0.35)`，细边框 `scheme.tertiary.withValues(alpha: 0.22)`）：
     - **左侧**：奖杯小图标（`Icons.emoji_events_outlined`, `12dp`, `scheme.tertiary`）+ 对手目标文案 `l10n.challengeVsTarget(targetName, target.score)`，包裹在 `Expanded` 中以 `maxLines: 1, overflow: TextOverflow.ellipsis` 兜底极长呼号。
     - **右侧**：实时分差徽标文本，完全复用赛后 `_VsCard` 文案：
       - `delta > 0`：`l10n.challengeVsWin(delta)`（如 `领先 +320 分` / `Ahead by 320 pts`），前景色 `context.semanticColors.onSuccessContainer`（或 `semantic.success`）；
       - `delta == 0`：`l10n.challengeVsTie`（`平局` / `Tie`），前景色 `scheme.primary`；
       - `delta < 0`：`l10n.challengeVsBehind(-delta)`（如 `差距 -150 分` / `Behind by 150 pts`），前景色 `scheme.onSurfaceVariant`。
     - 字体采用 `AppDataText.style(context, fontSize: 11)`（等宽表格数字 `tabularFigures`），分值跳动时右侧宽度稳定不抖动。
4. **1024×700 运行态垂直高度预算**：
   - 700dp 视口下，`AppTopbar` 占 `64dp`，主网格上下内边距 `4 + 16 = 20dp`，`RulesCard` 约 `175dp` 含间距 `12dp`，留给 `SessionPanel` 总高约 `429dp`。
   - 扣除运行态 `_SessionHeader`（`68dp`）与运行态 `_RunSection`（运行按钮 `52dp` + `8dp` + 结束按钮 `40dp` + `8dp` + 状态注记 `16dp` + 底距 `18dp` ≈ `142dp`）后，中间 `SingleChildScrollView` 可视高度约 **`219–227dp`**。
   - 当前中间滚动体内容高度约 `210dp`（仅余 `9–17dp` 空间），直接插入 `22dp` 目标行在运行态下会触发微小滚动条。因此，当且仅当 `_ChallengeLiveTargetRow` 存在时，对其周边垂直间隙做如下紧凑收紧（净释放 `18dp`）：
     - 滚动体底内边距：`16 -> 10`（`-6dp`）；
     - `_ProgressBlock` 与 `_SessionStatsBlock` 间距：`14 -> 10`（`-4dp`）；
     - 校验分行底部间距：`10 -> 6`（`-4dp`）；
     - `_SessionStatsBlock` 顶部分隔线内边距：`12 -> 8`（`-4dp`）。
   - 收紧后总内容高度约 `210 - 18 + 22 = 214dp <= 219dp`，在 `1024×700` 运行态与暂停态下依然保持 `maxScrollExtent == 0`。

### 4.5 `SettingsSheet` 与 4 语种文案增量

1. **`SettingsSheet`（[settings_sheet.dart](../../lib/ui/main_page/settings_sheet.dart)）**：
   - 在 `_ContestStationPanel`（lines 389-433）与 `_TrainingPanel`（lines 442-576）中，当 `isRunning` 且 `context.read<ContestManager>().activeRun?.challengeTarget != null` 时，构建 `ChallengeDisplayInfo.fromActiveRun(activeRun)` 并渲染只读的 `ChallengeArmedBanner`。
   - 同时保留或折叠与普通运行锁定提示的衔接（若已展示进行中挑战横幅，其自身已携带「参数锁定 + 结束后恢复」语义，可避免与 `settingsRunningLock` 重复堆叠）。
2. **ARB 文案增量（同步 `app_en.arb`、`app_zh.arb`、`app_zh_Hans.arb`、`app_zh_Hant.arb`、`app_ja.arb`）**：
   - `challengeActiveTitle`：
     - `en`: `"Challenge active"`
     - `zh` / `zh_Hans`: `"挑战进行中"`
     - `zh_Hant`: `"挑戰進行中"`
     - `ja`: `"チャレンジ進行中"`
   - `challengeActiveHint`：
     - `en`: `"This session is locked to the challenge parameters. Your ordinary settings will be restored when it ends."`
     - `zh` / `zh_Hans`: `"本局按挑战锁定参数运行，结束后将恢复你的常规设置。"`
     - `zh_Hant`: `"本局按挑戰鎖定參數執行，結束後將恢復你的常規設定。"`
     - `ja`: `"このセッションはチャレンジ設定に固定されています。終了後に通常設定へ戻ります。"`

---

## 5. 边界场景与回归保护矩阵

| # | 边界场景 | 预期行为 |
| --- | --- | --- |
| 1 | **前置校验失败**（如挑战 `ARRL-DX` 但缺少州/省交换配置） | `startContest()` 返回 `started: false`，`_activeRun` 保持 `null`，`settings.pendingChallenge` **不被消耗**，待命胶囊与待命横幅继续保留以便补全设置后重试。 |
| 2 | **无效挑战中止**（如来自更高版本的未知赛制 ID） | `RunPlanResolver` 回退至 `RunPlanSource.settings` 并带出 `ReplayAbortReason.challengeInvalid`；`_activeRun.challengeTarget` 为 `null`；UI 弹出 `challengeAbortedToast` 并按普通局展示，**不显示**挑战胶囊与目标行。 |
| 3 | **运行 -> 暂停 -> 3-2-1 恢复倒计时** | `phase` 在 `running / paused / resuming` 间切换时，`isContestRunning` 与 `_activeRun` 均保持不变；胶囊、`AppTopbar`、`RulesCard`、`SettingsSheet` 及实时目标分差行全程保持一致。 |
| 4 | **结束训练**（正常计时结束 / 呼号池耗尽 / 手动提前结束） | `stopContest()` 先快照 `run` 供保存 `TrainingRunReview`，随即清空 `_activeRun` 并回到 `idle`；挑战胶囊与实时目标行消失，`ContestSettingCubit` / `TrainingOptionsCubit` 与 `RulesCard` 立即恢复用户原有常规设置；紧接着弹出的 `TrainingReviewOverlay` 仍基于已保存的 `review.metadata.challengeTarget` 展示赛后 `_VsCard`。 |
| 5 | **运行中崩溃或浏览器刷新** | `pendingChallenge` 已在开局校验通过时消费，重启或刷新后不会重复装载旧挑战，保持常规设置干净。 |
| 6 | **本地重放局（`PendingReplay`）与普通局** | `activeRun.challengeTarget` 为 `null`，行为与现有逻辑 100% 一致：不渲染 `ChallengeStatusCapsule` 与 `challengeLiveTargetRow`，不触及待命态布局。 |
| 7 | **窄屏 1024×700 与大字号（`1.3x`）** | 顶栏 `_fitChallengeCapsule` 先隐藏胶囊内的目标分摘要再压缩 `_StatusChip` 文字；即便胶囊只显示 `挑战 ▾`，下方 `challengeLiveTargetRow` 仍让用户无需点击即可在主面板直观看见对手目标分与实时分差。 |

---

## 6. 测试与验收计划

1. **状态与业务流单测**：
   - [test/contest_challenge_flow_test.dart](../../test/contest_challenge_flow_test.dart)：
     - 开局成功后验证 `manager.activeRun` 非空且携带 `challengeTarget`、`settings.pendingChallenge` 为 `null`、常规设置未变；
     - `stopContest()` 后验证 `manager.activeRun` 恢复为 `null`，且生成的 `TrainingRunReview` 仍完整保留挑战参数与 `challengeTarget`；
     - 验证前置校验失败时 `manager.activeRun` 为 `null` 且 `pendingChallenge` 保留；无效挑战中止时 `activeRun.challengeTarget` 为 `null`。
   - [test/settings/settings_cubits_test.dart](../../test/settings/settings_cubits_test.dart)：
     - 验证注入 `ContestManager` 后，挑战运行期 `ContestSettingCubit` 与 `TrainingOptionsCubit` 锁定输出挑战参数，`stopContest()` 后自动恢复常规设置；
     - 验证 `pendingChallenge` 存在时 `changeContest` / `setMode` / `setDifficulty` 被拒绝且常规设置不被污染。
2. **组件与主页面 Widget 测试**：
   - [test/share_ui_test.dart](../../test/share_ui_test.dart)：补充 `ChallengeStatusCapsule` 在进行中态（`ChallengeDisplayInfo.fromActiveRun`）渲染「挑战进行中」且隐藏 `challengePanelCancel` 的断言。
   - [test/ui/settings_sheet_test.dart](../../test/ui/settings_sheet_test.dart)：补充挑战运行/暂停期间打开抽屉显示只读挑战横幅且展示挑战参数（赛制/模式/难度/时长/口音）的测试。
   - 新增或扩展端到端 UI 测试（可在 `test/ui/main_page_layout_test.dart` 或独立测试文件）：
     - 构造常规设置与挑战参数完全不同的场景，点击「开始挑战」进入 RUN 与暂停态：
       - 验证 `SessionPanel` 顶栏持续存在 `challengeStatusCapsule` 与挑战 `赛制 · 模式 · 难度 · 时长`；
       - 验证 `challengeLiveTargetRow` 显示对手呼号、目标分及校验分差变化（未得分时显示落后，得分变化时同步更新）；
       - 验证 `AppTopbar` 与 `RulesCard` 持续显示挑战赛制规则而非回退常规赛制；
       - 点击胶囊确认弹层显示「挑战进行中」且无取消按钮；
       - 点击结束训练确认后，验证常规设置与规则卡片立即恢复；
     - 在 `1024×700`（`en` / `zh_Hans` / `ja`）运行态与暂停态下校验 `maxScrollExtent == 0`、`tester.takeException() == null` 及无文本裁剪溢出。
