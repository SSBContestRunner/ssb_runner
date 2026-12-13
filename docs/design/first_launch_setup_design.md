# 首次启动电台呼号与训练时长配置引导技术方案

> 状态：已实施（[#91](https://github.com/SSBContestRunner/ssb_runner/pull/91)）。
> 分支：`feat/first-launch-setup`（基于 `main@ec71a15`）
> 日期：2026-12-07
> 适用范围：桌面端（macOS / Windows / Linux）与 Web 端首次启动配置引导、持久化判定、主界面同步与多语言文案
> 关联文档：[UI 重构技术方案（A · Console）](./ui_rework_a_console_design.md)、[窗口尺寸基线设计](./window_geometry_design.md)、[Web 音频提示设计](./web_audio_alert_design.md)

---

## 0. 结论摘要

| # | 议题 | 结论 |
| --- | --- | --- |
| 1 | 需求目标 | 解决新用户首次启动后需跨 3 个界面、执行 6～8 次操作才能发起首次模拟的痛点；在首次进入主界面时直接引导配置**电台呼号**与**训练时长**。 |
| 2 | 承载形态（方案 A） | 在主界面首帧后自动弹出轻量居中 MD3 引导对话框（宽度 460dp、圆角 28dp），呼号与时长**同屏配置**；不自动展开 `SettingsSheet`，避免跨 Tab 切换与 Web 延迟分包加载开销。 |
| 3 | 确认后动作（D1） | 提供**「完成设置」**（主按钮）与**「稍后设置」**（次按钮）。点击「完成设置」仅保存配置并关闭弹窗，回到已变为「已就绪」状态的主界面，由用户自主点击「开始训练」，**不自动开赛**、不改动 `SessionPanel` 开赛编排链路。 |
| 4 | 跳过策略（D2-A） | 点击「稍后设置」（或按 `Esc` / 点击遮罩关闭）后，持久化 `firstLaunchSetupDismissed = true`，后续重启**不再自动弹出**；主界面保留既有的红点、`2 项待处理` chip 与 `SettingsIssuesDialog` 兜底路径。 |
| 5 | 时长输入策略（D3） | **不预填默认时长、不替用户做预设选择**，训练时长由用户主动填写（正整数 `1..120` 分钟）；全新安装时输入为空（不显示 `0`），若存在已有正整数时长则回显。`AppSettings.contestDuration` 底层默认返回值仍保持 `0`。 |
| 6 | 表单范围（D4） | 严格极简，仅包含**电台呼号**与**训练时长**两个输入项；其余配置保持默认（`CQ WPX · 主叫 · 标准`），并在弹窗内附一行只读说明，提示可随时在右上角设置中修改。 |
| 7 | 老用户与测试兼容 | 已同时配置呼号和正整数时长的老用户升级后静默跳过，零打扰；`MainPage` 默认关闭自动弹窗（`enableFirstLaunchPrompt = false`），仅由 `HomePage` 显式传入 `true`，保障现有全部 `MainPage` Widget 测试零回归。 |

---

## 1. 背景与现状问题

### 1.1 全新安装的初始状态

在 `SharedPreferences` 为空时，[`AppSettings`](../../lib/settings/app_settings.dart#L79-L173) 的初始值如下：

- `stationCallsign`：`''`（[L103](../../lib/settings/app_settings.dart#L103)）
- `contestDuration`：`0`（[L138](../../lib/settings/app_settings.dart#L138)）
- `contestId`：`'CQ-WPX'`（`ContestRegistry.all.first.id`，[L80](../../lib/settings/app_settings.dart#L80)）
- `contestModeId`：`'run'`（主叫，[L92](../../lib/settings/app_settings.dart#L92)）
- `difficulty`：`TrainingDifficulty.standard`（标准，[L164](../../lib/settings/app_settings.dart#L164)）

默认比赛 `CQ WPX` 的 [`myExchangePlan`](../../lib/contest_type/contest_definition.dart#L102-L105) 声明 `fields: []`、`sendsSerial: true`，不需要配置额外电台交换字段。因此新用户只要填完**呼号**与**训练时长**，[`checkSettingsReadiness`](../../lib/settings/settings_readiness.dart#L12-L89) 即返回空列表，立即具备开练条件。

### 1.2 现状操作链路痛点

当前 [`checkSettingsReadiness`](../../lib/settings/settings_readiness.dart#L19-L42) 将两项缺失项分别指向设置抽屉的两个不同 Tab：

- 呼号缺失 → `SettingsTab.contestStation`（Tab 1：比赛与电台 › 我的电台）
- 时长缺失 → `SettingsTab.training`（Tab 2：训练）

新用户首次启动后要完成一次模拟，必须经历 6～8 次操作、跨越 3 个界面：

```text
启动落到主界面（看到「2 项待处理」与设置红点）
  → 点击「开始训练」
  → 弹出 SettingsIssuesDialog（「尚无法开始」清单）
  → 点击「打开设置」→ 关闭清单 → 打开设置抽屉 Tab 1（Web 端还需等待 deferred 分包加载）
  → 输入呼号
  → 发现 Tab 2 仍有红点 → 手动切换到 Tab 2（「训练」）
  → 清空默认「0」并输入时长
  → 关闭设置抽屉
  → 回到主界面再次点击「开始训练」
```

---

## 2. 架构选型对比

| 维度 | 方案 A：主界面之上弹出首次引导对话框（**采纳**） | 方案 B：独立全屏欢迎页（`_MainAppCubit` 新增状态） | 方案 C：首次启动自动展开 `SettingsSheet` |
| --- | --- | --- | --- |
| **同屏配置呼号 + 时长** | 是，单屏完成，无需切 Tab | 是 | 否（呼号在 Tab 1，时长在 Tab 2，信息干扰多） |
| **Web 首屏加载开销** | 极小（独立轻量组件，不触发 [`settings_sheet.dart`](../../lib/ui/main_page/settings_sheet_launcher_web.dart#L6) 的 `deferred` 分包下载） | 极小 | 首次进入即触发延迟分包下载 |
| **WebAudio 手势解锁** | 极佳（点击输入框或按钮即可触发 [`main_app.dart`](../../lib/ui/main_app/main_app.dart#L195-L204) 顶层 `Listener.onPointerDown` 提前解锁音频） | 同样触发，但后台预热时机需调整 | 同 A |
| **后台语音包预热并行** | `_Ready` 后 [`_scheduleDeferredUiPrefetch`](../../lib/ui/main_app/main_app.dart#L606-L630) 与用户填表并行执行，填完开练更快出声 | 需在欢迎态单独调度或延后预热 | 同 A |
| **空间认知与跳过成本** | 透过 scrim 遮罩可感知控制台布局；点击「稍后设置」零成本退回主界面 | 看不到主控制台，跳过需额外路由/状态切换 | 信息密度高，新用户易迷失 |
| **改动半径** | 最小，无需修改 `ContestManager` / `SessionPanel` / `_MainAppCubit` 状态机 | 需改造 `_MainAppCubit` 状态枚举与引导后预热时序 | 仍无法解决跨 Tab 痛点 |

**选型结论**：采用**方案 A**。

---

## 3. 已确认的产品与交互决策（D1–D4）

| 编号 | 决策项 | 确认结论 |
| --- | --- | --- |
| **D1** | 弹窗操作按钮与确认后行为 | 仅提供**「完成设置」**（Primary `FilledButton`）与**「稍后设置」**（`TextButton`）。点击「完成设置」校验通过后持久化呼号、时长与引导完成标记并关闭弹窗，停留在已就绪的主界面，由用户自行点击「开始训练」。 |
| **D2** | 「稍后设置」的持久化策略 | **选项 A（永久不再自动弹出）**：用户通过「稍后设置」、`Esc` 或点击遮罩关闭弹窗后，均持久化 `firstLaunchSetupDismissed = true`，后续冷启动不再自动弹出；未完成配置由既有主界面红点、`2 项待处理` chip 和 `SettingsIssuesDialog` 承接。 |
| **D3** | 训练时长默认值与输入方式 | **不预填默认时长，不提供默认选中档位**，由用户主动填写正整数（`1..120` 分钟）。全新安装时输入框初始为空白（带占位/提示，不填 `0`）；若 `settings.contestDuration > 0`（如部分配置场景）则回显原值。 |
| **D4** | 引导表单范围 | 严格仅包含**电台呼号**与**训练时长**两个字段；比赛、训练模式、难度均保持系统默认（`CQ WPX · 主叫 · 标准`），弹窗内附一行只读默认配置说明，告知可在右上角设置中修改。 |

---

## 4. 详细技术设计

### 4.1 持久化字段与触发判定纯函数

#### 1. 新增持久化键（[`lib/settings/app_settings.dart`](../../lib/settings/app_settings.dart)）

- 键名：`const _settingFirstLaunchSetupDismissed = 'setting_first_launch_setup_dismissed';`
- 读写属性：
  ```dart
  /// Whether the first-launch setup dialog has been completed or skipped.
  bool get firstLaunchSetupDismissed =>
      _prefs.getBool(_settingFirstLaunchSetupDismissed) ?? false;

  set firstLaunchSetupDismissed(bool value) {
    _prefs.setBool(_settingFirstLaunchSetupDismissed, value);
  }
  ```
- **约束**：不修改 `AppSettings.contestDuration` 缺失时返回 `0` 的既有行为（保护 [`settings_readiness_test.dart`](../../test/settings/settings_readiness_test.dart#L46-L62) 与就绪校验契约）；`firstLaunchSetupDismissed` 不影响开赛就绪校验，因此不需要调用 `_bumpSettingsRevision()`。

#### 2. 触发判定纯函数（建议新增 `lib/settings/first_launch_setup.dart`）

```dart
/// Returns true when the first-launch setup dialog should open on startup.
///
/// Existing users who upgraded with both callsign and a positive duration
/// already saved skip the dialog silently without needing the flag written.
bool shouldShowFirstLaunchSetup(AppSettings settings) {
  if (settings.firstLaunchSetupDismissed) return false;
  if (settings.stationCallsign.trim().isNotEmpty &&
      settings.contestDuration > 0) {
    return false;
  }
  return true;
}
```

#### 3. 状态矩阵

| 场景 | `firstLaunchSetupDismissed` | `stationCallsign` | `contestDuration` | 判定结果 |
| --- | --- | --- | --- | --- |
| 全新安装首次启动 | `false` | `''` | `0` | **弹出** |
| 半配置（仅填呼号，未填时长） | `false` | `'BI1QJQ'` | `0` | **弹出**（回显呼号，时长为空） |
| 半配置（仅填时长，未填呼号） | `false` | `''` | `15` | **弹出**（呼号为空，回显 `15`） |
| 老用户升级（已有完整配置） | `false` | `'BI1QJQ'` | `30` | **不弹**（静默兼容） |
| 新用户点击「完成设置」后再次启动 | `true` | `'BI1QJQ'` | `15` | **不弹** |
| 新用户点击「稍后设置」后再次启动 | `true` | `''` | `0` | **不弹**（D2-A） |
| 已完成引导的用户后来在设置里清空呼号并重启 | `true` | `''` | `15` | **不弹**（由 `SettingsIssuesDialog` 负责） |

---

### 4.2 挂载层级与现有测试隔离

现有 [`test/ui/main_page_layout_test.dart`](../../test/ui/main_page_layout_test.dart)（20+ 个用例）与 [`test/ui/session_panel_end_confirm_test.dart`](../../test/ui/session_panel_end_confirm_test.dart) 均直接 `pumpWidget(const Scaffold(body: MainPage()))` 并使用空 `InMemorySharedPreferencesAsync`，且断言主界面首屏直接可见 `2 to fix`、`Start training` 等元素。

为避免破坏现有 `MainPage` 布局测试，采用显式参数注入隔离：

- [`MainPage`](../../lib/ui/main_page/main_page.dart#L19-L24) 新增可选参数：
  ```dart
  class MainPage extends StatefulWidget {
    const MainPage({
      super.key,
      this.enableFirstLaunchPrompt = false,
    });

    final bool enableFirstLaunchPrompt;
    ...
  }
  ```
- [`HomePage`](../../lib/ui/main_app/home_page.dart#L42) 改为：
  ```dart
  child: const Scaffold(
    body: MainPage(enableFirstLaunchPrompt: true),
  ),
  ```
- 在 `_MainPageState.initState` 的 `WidgetsBinding.instance.addPostFrameCallback` 中触发：
  1. 先保留既有的 `takeFunctionKeyRepairNotice()` 检查；
  2. 若 `widget.enableFirstLaunchPrompt && shouldShowFirstLaunchSetup(settings)`，调用 `unawaited(_promptFirstLaunchSetup())`；
  3. 仅在单次 `MainPage` 生命周期内触发一次（`_firstLaunchPrompted` 保护位，防止任何重复拉起）。

---

### 4.3 引导弹窗 UI 结构、校验与交互规范

新增独立文件 `lib/ui/main_page/first_launch_setup_dialog.dart`（不放入 `settings_sheet.dart` 延迟分包中）。

#### 1. 视觉与布局规格（遵循 [UI 重构方案](./ui_rework_a_console_design.md) 晴空 MD3 令牌）

- 使用标准 `AlertDialog`（自动继承 [`AppTheme.dialogTheme`](../../lib/ui/theme/app_theme.dart#L396-L406)：`surfaceContainerHigh`、圆角 `28`、`insetPadding: EdgeInsets.all(24)`，自动适配浅色/深色主题，不硬编码颜色）。
- 内容区宽度固定 `SizedBox(width: 440)`（与 [`SettingsIssuesDialog`](../../lib/ui/main_page/settings_issues_dialog.dart#L40) 一致），外包 `ConstrainedBox(maxHeight: media.height * 0.72)` + `SingleChildScrollView`，确保在桌面最小内容区 `1108×772`、Web 窄屏 `900×640` 以及 `1.3x / 1.5x` 字体缩放下无溢出。
- 顶部信息层级：
  - 标题：`l10n.firstLaunchTitle`（如「欢迎使用 SSB Runner」/「快速配置电台」）
  - 副标题：`l10n.firstLaunchSubtitle`（一行说明：先填写电台呼号和训练时长即可开始练习）
- 表单区（垂直间距 16dp）：
  1. **电台呼号输入框**（`Key('firstLaunchCallsignField')`）：
     - 复用 [`_CallsignField`](../../lib/ui/main_page/settings_sheet.dart#L1483-L1487) 完全一致的 `inputFormatters`：
       - `UpperCaseTextFormatter()`（保留 IME 组合态保护，见 [`upper_case_formatter.dart`](../../lib/common/upper_case_formatter.dart#L19)）
       - `LengthLimitingTextInputFormatter(maxCallsignLength)`（15）
       - `FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9/]'))`
     - `autofocus: true`（若呼号已预填而时长为空，则改由时长框 `autofocus: true`）
     - `textInputAction: TextInputAction.next`（按 Enter 跳到时长框）
     - 初始值：`settings.stationCallsign`
     - `InputDecoration`：`labelText: l10n.stationCallsignLabel`、`hintText: l10n.firstLaunchCallsignHint`（例如 `BI1QJQ`）、`errorText: _callsignError`
  2. **训练时长输入框**（`Key('firstLaunchDurationField')`）：
     - `inputFormatters: [FilteringTextInputFormatter.digitsOnly]`
     - `keyboardType: TextInputType.number`
     - `textInputAction: TextInputAction.done`，`onSubmitted: (_) => _submit()`
     - 初始值：`settings.contestDuration > 0 ? settings.contestDuration.toString() : ''`（**全新启动为空，不显示 `0`，不预填默认值**，严格遵守 D3）
     - `InputDecoration`：`labelText: l10n.durationLabel`、`suffixText: l10n.durationUnit`、`helperText: l10n.firstLaunchDurationHelper(maxDurationInMinutesPerRun)`（例如「1–120 分钟」）、`errorText: _durationError`
  3. **默认配置摘要提示行**（只读，遵守 D4）：
     - 轻量次级文本（`bodySmall` + `onSurfaceVariant`），动态读取当前有效默认配置（不硬编码中文比赛名），示例：
       `默认配置：CQ WPX · 主叫 · 标准，可在右上角设置中随时调整。`
- 底部按钮区（`AlertDialog.actions`）：
  - 次按钮：`TextButton`（`Key('firstLaunchLaterButton')`）→ `l10n.firstLaunchLater`（「稍后设置」）
  - 主按钮：`FilledButton`（`Key('firstLaunchConfirmButton')`）→ `l10n.firstLaunchConfirm`（「完成设置」）

#### 2. 表单校验与提交逻辑

- **保持「完成设置」按钮可点击，提交时执行内联校验**（而非禁用按钮导致用户按 Enter 无反馈）：
  1. 呼号校验：`final callsign = normalizeCallsign(_callsignController.text);`
     - 若 `callsign.isEmpty` → `_callsignError = l10n.callsignRequired`
  2. 时长校验：`final parsedDuration = int.tryParse(_durationController.text.trim());`
     - 若 `parsedDuration == null || parsedDuration <= 0` → `_durationError = l10n.durationRequired`
     - 若 `parsedDuration > maxDurationInMinutesPerRun`（120）→ `_durationError = l10n.maxDurationWarning(maxDurationInMinutesPerRun)`
  3. 若存在任一错误：刷新错误文案并将焦点移至第一个出错输入框，不关闭弹窗、不写入 `AppSettings`。
  4. 用户修改对应输入框时，即时清除该字段已显示的 `_callsignError` / `_durationError`。
  5. 全部通过时，原子化写入并关闭：
     ```dart
     settings
       ..stationCallsign = callsign
       ..contestDuration = parsedDuration
       ..firstLaunchSetupDismissed = true;
     Navigator.of(dialogContext).pop(true);
     ```
- **统一覆盖所有关闭路径（D2-A）**：
  - `showFirstLaunchSetupDialog` 等待 `await showDialog<bool>(...)` 返回；
  - 若点击「稍后设置」、按 `Esc` 键或点击遮罩关闭（返回值非 `true`），且 `context.mounted` 仍为 `true`（排除关闭应用窗口导致树卸载的极端情况），则写入 `settings.firstLaunchSetupDismissed = true`，不修改呼号与时长。

---

### 4.4 状态同步链路验证

无需新增额外 Cubit 或回调，直接复用现有响应式链路：

```text
用户点击「完成设置」
  ├─ settings.stationCallsign = callsign     ──► _bumpSettingsRevision()
  ├─ settings.contestDuration = duration     ──► _bumpSettingsRevision()
  └─ settings.firstLaunchSetupDismissed = true
         │
         ├──► StationCallsignCubit._syncFromSettings() ──► AppTopbar 立即显示新呼号
         ├──► TrainingOptionsCubit._syncFromSettings() ──► 同步 duration & durationController.text
         ├──► AppTopbar ValueListenableBuilder         ──► checkSettingsReadiness() 为空，红点消失
         └──► SessionPanel ValueListenableBuilder      ──► 状态 chip 由「2 项待处理」变为蓝色「已就绪」
                                                           倒计时与进度条立即更新为所填分钟数
```

> **核实细节**：引导弹窗打开期间 `SettingsSheet` 未打开，因此 `TrainingOptionsCubit.durationFocusNode.hasFocus == false`。[`TrainingOptionsCubit._syncFromSettings`](../../lib/ui/main_page/settings_cubits.dart#L148-L160) 会同步更新 `durationController.text`，保证用户后续再打开设置抽屉的「训练」Tab 时看到的也是刚填写的时长。

---

### 4.5 多平台与并发流程交互排查

| 交互面 | 现状分析 | 本方案处理 |
| --- | --- | --- |
| **Web 音频自动播放策略** | [`main_app.dart`](../../lib/ui/main_app/main_app.dart#L195-L204) 顶层 `Listener(onPointerDown)` 在首次点击时调用 `ensureAudioInitialized()` | 用户在引导弹窗内点击输入框或按钮自然完成首次手势解锁；随后点「开始训练」无额外解锁卡顿。 |
| **后台语音包与设置抽屉预热** | `_Ready` 后 [`_scheduleDeferredUiPrefetch`](../../lib/ui/main_app/main_app.dart#L606-L630) 在 idle 时预加载 `SettingsSheet`、`KeyReferenceDialog` 与语音包 | 与用户填写呼号/时长并行进行，互不阻塞；`VoiceWarmUpChip` 位于底层 `Stack`，不抢焦点。 |
| **桌面端音频预检** | [`confirmRunAudioPreflight`](../../lib/ui/main_page/audio_preflight_dialog.dart#L14-L31) 在点击「开始训练」时触发 | 因 D1 不自动开赛，完全不存在引导弹窗与音频预检弹窗叠加的风险。 |
| **启动警告 Toast** | [`_showStartupWarning`](../../lib/ui/main_app/main_app.dart#L634-L642) 使用最外层 `ToastificationWrapper` | 悬浮层级高于 `Navigator` Dialog，非致命启动警告仍可见且不互相遮挡。 |
| **键盘快捷键与 IME** | 待机态 [`KeyEventHandler`](../../lib/contest_run/key_event_handler.dart) 不拦截全局键；[`_QsoInputArea`](../../lib/ui/main_page/qso_console.dart#L329-L392) 无 `autofocus` | `showDialog` 自带 `FocusScope` 焦点隔离；呼号框复用 `UpperCaseTextFormatter` 避免中/日文 IME 组合态拼音溢出。 |
| **换机恢复历史备份用户** | 历史恢复入口位于设置 › 系统 › 恢复历史 | 点击「稍后设置」即可直接进入主界面操作恢复，不会被引导弹窗锁死。 |
| **Web 手机端门禁** | 手机端在 `web/index.html` 阶段即拦截，不启动 Flutter 引擎 | 无任何冲突。 |

---

## 5. 文案与多语言规划（5 语言 ARB）

以下新增键需同步补齐至 `lib/l10n/app_en.arb`、`app_zh.arb`、`app_zh_Hans.arb`、`app_zh_Hant.arb`、`app_ja.arb`（校验错误文案直接复用已有 `callsignRequired`、`durationRequired`、`maxDurationWarning`，字段名复用 `stationCallsignLabel`、`durationLabel`、`durationUnit`）：

| ARB Key | 简体中文参考 | English 参考 |
| --- | --- | --- |
| `firstLaunchTitle` | 快速配置电台 | Quick station setup |
| `firstLaunchSubtitle` | 填写电台呼号和训练时长，即可开始首次练习。 | Enter your station callsign and practice duration to get started. |
| `firstLaunchCallsignHint` | 例如 BI1QJQ | e.g. W1AW |
| `firstLaunchDurationHelper` | 请输入 1–{minutes} 之间的整数 | Enter a number from 1 to {minutes} |
| `firstLaunchDefaultsNote` | 默认：{contest} · {mode} · {difficulty}，可随时在右上角设置中修改。 | Defaults: {contest} · {mode} · {difficulty}. You can change these anytime in Settings. |
| `firstLaunchConfirm` | 完成设置 | Finish setup |
| `firstLaunchLater` | 稍后设置 | Set up later |

> 繁体中文（`app_zh_Hant.arb`）与日文（`app_ja.arb`）实施时按既有词表（如「呼號」「コールサイン」「練習」「コンテスト」）保持一致。

---

## 6. 预期改动文件清单（实施阶段参考）

> 本文档阶段**未修改任何代码**，以下为后续编码实施的精确改动范围：

1. **新增** `lib/settings/first_launch_setup.dart`：`shouldShowFirstLaunchSetup` 纯函数。
2. **修改** [`lib/settings/app_settings.dart`](../../lib/settings/app_settings.dart)：新增 `firstLaunchSetupDismissed` getter/setter 与 key 常量。
3. **新增** `lib/ui/main_page/first_launch_setup_dialog.dart`：首次启动引导弹窗 UI、表单校验与统一关闭持久化封装。
4. **修改** [`lib/ui/main_page/main_page.dart`](../../lib/ui/main_page/main_page.dart)：新增 `enableFirstLaunchPrompt`（默认 `false`）及首帧后单次拉起逻辑。
5. **修改** [`lib/ui/main_app/home_page.dart`](../../lib/ui/main_app/home_page.dart)：向 `MainPage` 传入 `enableFirstLaunchPrompt: true`。
6. **修改** `lib/l10n/app_{en,zh,zh_Hans,zh_Hant,ja}.arb` 及生成产物（`flutter gen-l10n`）。
7. **新增测试**：
   - `test/settings/first_launch_setup_test.dart`
   - `test/ui/first_launch_setup_dialog_test.dart`

**明确不改动**：`session_panel.dart`、`contest_manager.dart`、`main_app.dart`、`settings_sheet.dart`、`settings_readiness.dart`。

---

## 7. 测试与验收计划

### 7.1 单元测试（`test/settings/first_launch_setup_test.dart`）
- 覆盖 §4.1 状态矩阵全部 7 种组合（全新、半配置两种、老用户升级、完成后重启、跳过后重启、完成后清空呼号重启）。
- 验证 `firstLaunchSetupDismissed` 持久化读写。

### 7.2 Widget 测试（`test/ui/first_launch_setup_dialog_test.dart`）
1. **自动弹出与隔离**：
   - `MainPage(enableFirstLaunchPrompt: true)` + 空 prefs → 首帧后弹出引导框；
   - `MainPage()`（默认 `false`）+ 空 prefs → 不弹出引导框（保障既有测试）；
   - 老用户已有呼号+时长 + `enableFirstLaunchPrompt: true` → 不弹出。
2. **输入与校验**：
   - 全新启动时呼号与时长输入均为空（不为 `'0'`）；
   - 呼号自动转大写、过滤非法字符、限制 15 位；
   - 空呼号 / 空时长 / `0` / `> 120` 点击「完成设置」均展示对应内联错误、不关闭弹窗、不写入 `AppSettings`；修正输入后错误即时消失。
3. **完成设置闭环**：
   - 填好呼号与时长点击「完成设置」（以及在时长框按 `Enter`）→ 弹窗关闭、`AppSettings` 写入正确值与 `firstLaunchSetupDismissed == true`、顶栏展示呼号且红点消失、`SessionPanel` 状态 chip 变为 `Ready`、倒计时/进度条显示新时长。
4. **稍后设置 / 取消路径（D2-A）**：
   - 点击「稍后设置」、按 `Esc`、点击遮罩分别验证：弹窗关闭、呼号/时长保持未配置、`firstLaunchSetupDismissed == true`、主界面保留 `2 to fix` 与红点；重新挂载 `MainPage(enableFirstLaunchPrompt: true)` 不再弹出。
5. **布局与多语言适配**：
   - 5 语言（`en` / `zh` / `zh_Hans` / `zh_Hant` / `ja`）× `1108×772` 与 `900×640` × `textScale 1.3` 无溢出、无异常；
   - 浅色与深色主题下渲染正常。

### 7.3 回归门禁
- `flutter analyze` 无新增告警；
- `flutter test` 全量通过（含既有 `test/ui/main_page_layout_test.dart` 与 `test/settings/settings_readiness_test.dart`）。

---

## 8. 风险与非本期范围

- **非本期范围**：
  - 不在引导弹窗内自动发起训练（D1）；
  - 不为训练时长提供默认预填值或快捷档位（D3）；
  - 不在引导弹窗内暴露比赛/模式/难度/音频配置（D4）；
  - 不改变 `SettingsIssuesDialog` 的现有交互（用户点「稍后设置」后再点「开始训练」仍沿用现有就绪清单）。
- **低风险提示**：
  - 若用户选择「稍后设置」后在之后某次打开时忘记自己未配置，主界面已有醒目的 `2 项待处理` 错误态 chip、顶栏设置按钮红点，以及点击「开始训练」时的深链跳转清单，能确保可发现性不受损。
