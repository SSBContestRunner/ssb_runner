# Web 端语言切换刷新与字体竞态修复执行方案

> **待实施**。基线 `main` / `3c0e730`（对应用户反馈诊断包 `v0.4.0+400004` / `bea0e9a`）。
> 本文只交付实施方案与验收脚本，供后续实现 PR 按顺序逐项落地。

**验收目标**　在 Web 端（包括浏览器语言为 `en-HK` 等非 CJK 环境的冷启动）打开设置抽屉并从英文切换到简体中文、繁体中文或日文时：
1. 页面与设置抽屉 4 个页签中的所有控件（包括未激活页签内已挂载的 `难度`、`来台口音`、`音标类型`、`语言`、`比赛名称` 与 `交换信息`）在同一帧同步刷新为目标语言，无需再次点击下拉项或关闭重开抽屉；
2. 设置抽屉内的所有枚举选择框均为纯选择交互（不可作为文本输入框键入字符），点击选项立即生效；
3. 目标语种的按需 CJK 字体子集下载完成后才原子切换 `MaterialApp.locale`，切换过程零空白闪烁、零 `https://fonts.gstatic.com` 外部字体回退请求，且快速连续切换语言不会出现乱序回退。

---

## 1. 现象、根因与变更边界

### 1.1 诊断包证据与浏览器复现

用户反馈诊断包 `ssb-runner-diagnostics-20261218-093031(1)`（原始诊断包仅作本地排查，**不要提交入库**）记录的运行环境：
- `app=ssb_runner version=0.4.0+400004`，`runtime=web`，`channel=stable`，`commit=bea0e9a`
- `browser=Chrome / macOS 10_15_7`（Flutter Web 中 `TargetPlatform.macOS`）
- `language=en-HK`，`tz=中国标准时间`

在本地 Chrome（CanvasKit）复现确认了以下三类现象：
1. 在设置抽屉 `系统` 页签将语言从英文切到 `简体中文` 后，切回 `训练` / `音频` 页签，`难度` 仍显示 `Standard`、`来台口音` 仍显示 `Auto`、`音标类型` 仍显示 `Standard`；点开下拉菜单后选项已是中文，**只有点击某个选项（或关闭重开抽屉）后，框内展示文字才变成中文**。
2. 在 macOS Chrome 上，`DropdownMenu` 默认作为可编辑 `TextField` 聚焦；向语言框输入文本会拼接出 `English简体中文`，回车时触发 `onSelected(null)` 并关闭菜单，语言不切换。
3. 当浏览器未预加载目标 CJK 字体子集（如 `en-HK` 首次切 `简体中文`，或 `zh-CN` 首次切 `繁體中文` / `日本語`）时，切换后首帧缺失的汉字呈**空白**，同时 CanvasKit 的 `FallbackFontService` 立即向 `https://fonts.gstatic.com/s/notosanssc/...woff2` 发起 29–38 个外部字体请求。

### 1.2 根本原因

1. **根因 A（直接导致“切语言没变、点选项后才变中文”）：`IndexedStack` 常驻挂载 + `DropdownMenu` 内部 `TextEditingController` 缓存旧语言文本**
   - [lib/ui/main_page/settings_sheet.dart](../../lib/ui/main_page/settings_sheet.dart#L275-L285) 使用 `IndexedStack` 同时挂载 4 个设置页签。
   - [lib/ui/main_page/settings_sheet.dart](../../lib/ui/main_page/settings_sheet.dart#L622-L636)（难度）、[L714-L728](../../lib/ui/main_page/settings_sheet.dart#L714-L728)（来台口音）、[L736-L747](../../lib/ui/main_page/settings_sheet.dart#L736-L747)（音标类型）、[L894-L931](../../lib/ui/main_page/settings_sheet.dart#L894-L931)（语言）均使用 `material_ui 1.12.0` 的 `DropdownMenu<T>`。
   - `material_ui` 的 `_DropdownMenuState.didUpdateWidget` 在 `dropdownMenuEntries` 变更时仅更新 `filteredEntries`，**不更新内部 `_localTextEditingController.value`**；只有 `oldWidget.initialSelection != widget.initialSelection` 才重写文本。切语言时枚举 `value` 不变、仅 `label` 变化，因此显示文本冻结在旧语言，直到用户点击某个菜单项触发 `MenuItemButton.onPressed` 重写控制器文本。此外 `_DropdownMenuState._initialMenu` 仅首次构建时缓存，也不随本地化失效。
2. **根因 B：`DropdownMenu` 在桌面/Web 端默认可编辑且通过 post-frame 回调派发选择**
   - 上述 5 处 `DropdownMenu`（含 [L1387](../../lib/ui/main_page/settings_sheet.dart#L1387) 的比赛选择）均未传 `selectOnly: true` / `requestFocusOnTap: false`。在 `TargetPlatform.macOS` / `windows` / `linux` 上默认允许聚焦编辑；同时 `MenuItemButton._handleSelect` 将 `onPressed` 推迟到 `SchedulerBinding.instance.addPostFrameCallback`。
3. **根因 C：Web 端 `MaterialApp.locale` 抢跑在按需 CJK 字体下载完成之前**
   - [lib/ui/theme/app_fonts.dart](../../lib/ui/theme/app_fonts.dart#L108-L114) 的 `loadInitialAppFonts()` 仅检查系统语言；`en-HK` 解析为 `en`（`AppFontScript.latin`），启动时不加载任何 CJK 字体。
   - [lib/ui/main_app/main_app.dart](../../lib/ui/main_app/main_app.dart#L106-L122) 与 [L193-L225](../../lib/ui/main_app/main_app.dart#L193-L225) 中，`_language` 改变时 `ValueListenableBuilder<AppLanguage>` 立刻重建 `MaterialApp.locale`，而 `_ensureFontsForCurrentLanguage()` 只是 `unawaited` 后台加载字体且无代数防抖（generation guard）。字体到达前 CanvasKit 无法使用系统字体 `PingFang SC`，导致空白并触发 `fonts.gstatic.com` 回退风暴。
   - 同一竞态也存在于冷启动阶段：当浏览器为 `en-HK` 但 `SharedPreferences` 已保存 `zh-Hans` 时，[lib/ui/main_app/main_app_boot.dart](../../lib/ui/main_app/main_app_boot.dart#L182-L186) 构造 `AppSettings` 会同步写 `_language.value`，未等待 CJK 字体就绪即放行主界面。

### 1.3 范围与非目标

- **本次修改范围**：
  - 新增：`lib/ui/main_page/settings_select_field.dart`
  - 修改：`lib/ui/main_page/settings_sheet.dart`
  - 修改：`lib/ui/theme/app_fonts.dart`
  - 修改：`lib/ui/main_app/main_app_bootstrap.dart`
  - 修改：`lib/ui/main_app/main_app.dart`
  - 修改：`lib/ui/main_app/main_app_boot.dart`
  - 修改：`test/helpers/main_app_harness.dart`
  - 修改：`test/ui/theme/app_fonts_test.dart`
  - 修改：`test/ui/main_app/main_app_boot_test.dart`
  - 修改：`test/ui/main_app/main_app_test.dart`
  - 修改：`test/ui/settings_sheet_test.dart`
  - 修改：`test/ui/settings_sheet_actions_test.dart`
- **明确不做**：
  - 不修改任何 `lib/l10n/*.arb` 文案或新增 l10n key；
  - 不修改 `tool/build_fonts.py`、字体子集文件、`web/sw.js` 或 `web/index.html`；
  - 不删除 [lib/ui/theme/app_theme.dart](../../lib/ui/theme/app_theme.dart#L518) 中现有的 `dropdownMenuTheme`（保持主题 API 兼容）；
  - 不新增第三方依赖；不提交 `debug/` 下任何文件；
  - 不改动 `lib/ui/main_page/key_reference_dialog.dart` 和 `lib/ui/share/share_session_dialog.dart`（它们已使用 `DropdownButtonFormField`，且不在 `IndexedStack` 跨页签热切场景中）。

### 1.4 建立专用工作区

按 [AGENTS.md](../../AGENTS.md) 要求，保持主工作树在 `main` 不动，为实施任务新建独立 linked worktree（分支名和目录名须唯一）：

```bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
git worktree list
test "$(git branch --show-current)" = main
if test -d .fvm/flutter_sdk; then
  FLUTTER_ROOT="$(cd .fvm/flutter_sdk && pwd -P)"
  export FLUTTER_ROOT
  export PATH="$FLUTTER_ROOT/bin:$PATH"
fi
command -v flutter
command -v dart
branch="fix/web-locale-switch-$(date +%Y%m%d%H%M%S)"
wt="$(dirname "$(pwd -P)")/ssb_contest_runner.worktrees/${branch#fix/}"
git fetch origin main
git worktree add --no-track -b "$branch" "$wt" origin/main
cd "$wt"
git rev-parse --show-toplevel
git branch --show-current
test "$(git rev-parse --show-toplevel)" = "$(pwd -P)"
test "$(git branch --show-current)" = "$branch"
git submodule update --init --recursive --depth 1 -- assets
flutter pub get
```

---

## 2. 按顺序实现

> **全仓静态门禁红线（[analysis_options.yaml](../../analysis_options.yaml)）**：
> - `strict-casts: true`、`strict-inference: true`、`strict-raw-types: true`：所有泛型集合、`Completer<void>()` 等必须显式声明类型参数。
> - `unawaited_futures: error`、`discarded_futures: error`、`avoid_void_async: error`、`use_build_context_synchronously: error`。
> - `bloc_lint` 强制 `avoid_flutter_imports: error`：**在 `lib/ui/main_app/main_app_boot.dart`（含 `Cubit`）中严禁导入 `package:flutter/...`**，仅允许 `dart:ui` 和 `package:material_ui/material_ui.dart` 及项目内非 Flutter 文件。
> - 全部代码注释、提交信息、PR 标题和描述必须使用**英文**。
> - `dart format` 行宽锁定 80 列，CI 运行 `flutter analyze --fatal-infos --fatal-warnings`。

### Step A：新增纯受控选择组件 `SettingsSelectField<T>` 并替换 `SettingsSheet` 全部 5 处 `DropdownMenu`

1. **新增文件 `lib/ui/main_page/settings_select_field.dart`**：
   - 导入 `package:material_ui/material_ui.dart`。
   - 定义不可变选项数据类 `SettingsSelectOption<T>`：
     ```dart
     @immutable
     class SettingsSelectOption<T> {
       const new({required this.value, required this.label});

       final T value;
       final String label;
     }
     ```
   - 定义无状态受控选择组件 `SettingsSelectField<T> extends StatelessWidget`：
     - 构造参数：
       - `super.key`
       - `required this.label` (`String`)
       - `required this.value` (`T`)
       - `required this.options` (`List<SettingsSelectOption<T>>`)
       - `required this.onSelected` (`ValueChanged<T?>`)
       - `this.enabled = true` (`bool`)
     - `build(BuildContext context)` 实现要点：
       - **严禁使用 `DropdownMenu`、`DropdownButtonFormField`（其 `value` 参数在 Flutter 3.33+ 已弃用，而 `initialValue` 不响应外部 Cubit 更新）或任何 `TextEditingController`**。
       - 使用 `Semantics(label: label, child: InputDecorator(...))` 包裹 `DropdownButtonHideUnderline` + `DropdownButton<T>`：
         - `InputDecorator`：
           - `decoration: InputDecoration(labelText: label, enabled: enabled)`（自动复用 `AppTheme.inputDecorationTheme` 的填充色、圆角边框、标签样式和内边距，与同行的 `TextFormField` 高度对齐）。
           - `isEmpty: false`。
         - `DropdownButton<T>`：
           - `value: value`
           - `isExpanded: true`
           - `isDense: true`
           - `dropdownColor: scheme.surfaceContainerLowest`
           - `borderRadius: BorderRadius.circular(12)`
           - `style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: enabled ? scheme.onSurface : scheme.onSurface.withValues(alpha: 0.38))`
           - `iconEnabledColor: scheme.onSurfaceVariant`
           - `iconDisabledColor: scheme.onSurface.withValues(alpha: 0.38)`
           - `onChanged: enabled ? onSelected : null`
           - `items`: 用 `options.map((option) => DropdownMenuItem<T>(value: option.value, child: Text(option.label, overflow: TextOverflow.ellipsis))).toList()` 每次 `build` 实时生成。
       - 防御性说明：因为没有内部 `TextEditingController`，只要 `AppLocalizations.of(context)` 改变，`IndexedStack` 中所有已挂载页签的 `SettingsSelectField<T>` 都会在同一帧以最新 `option.label` 重绘，不存在“点击后才刷新”的状态滞留。

2. **在 [lib/ui/main_page/settings_sheet.dart](../../lib/ui/main_page/settings_sheet.dart) 中导出并全量替换 5 处 `DropdownMenu`**：
   - 文件顶部 `import` 并 `export 'package:ssb_runner/ui/main_page/settings_select_field.dart';`（便于测试文件从 `settings_sheet.dart` 或 `settings_select_field.dart` 均可引用 `SettingsSelectField`）。
   - **替换 1–3（`_menu<T>`，现第 1939–1958 行）**：
     - 将 `_menu<T>` 改为接收 `required List<SettingsSelectOption<T>> options` 并直接返回 `SettingsSelectField<T>(...)`（或直接删除 `_menu<T>` 在三处调用点使用 `SettingsSelectField<T>`，更直观）：
       1. `_DurationDifficultyFields`（现第 622–636 行）：`SettingsSelectField<TrainingDifficulty>`
       2. `_AudioPanel._buildAccentMenu`（现第 714–728 行）：`SettingsSelectField<IncomingAccent>`
       3. `_AudioPanel._buildPhonicMenu`（现第 736–747 行）：`SettingsSelectField<PhonicType>`
   - **替换 4（`_SystemPanel._buildLanguageSelector`，现第 894–931 行）**：
     - 将 `Semantics` + `DropdownMenu<AppLanguage>` 替换为 `SettingsSelectField<AppLanguage>`，继续包在 `ValueListenableBuilder<AppLanguage>(valueListenable: settings.languageNotifier, ...)` 内，`onSelected: (value) { if (value != null) settings.language = value; }`。
   - **替换 5（`_ContestFields`，现第 1340–1423 行）**：
     - 将 `_ContestFields` 从 `StatefulWidget` 简化为 `StatelessWidget`（彻底移除 `_contestNameController`、`_contestExchangeController`、`_syncedContest`、`_syncedL10n` 与 `_syncControllers`）：
       - 在 `build(BuildContext context)` 中读取 `final l10n = AppLocalizations.of(context);` 与 `final contest = context.watch<ContestSettingCubit>().state;`。
       - 比赛名称使用 `SettingsSelectField<String>`：
         - `enabled: enabled`
         - `label: l10n.contestNameLabel`
         - `value: contest.id`
         - `options: ContestRegistry.all.map((it) => SettingsSelectOption<String>(value: it.id, label: it.name)).toList()`
         - `onSelected: (id) { if (id != null) context.read<ContestSettingCubit>().changeContest(id); }`
       - 只读交换信息使用 `InputDecorator` + `Text`：
         - `decoration: InputDecoration(labelText: l10n.contestExchangeFieldLabel, enabled: enabled)`
         - `child: Text(l10n.contestExchangeLabel(contest.id, contest.exchangeLabel), style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: enabled ? scheme.onSurface : scheme.onSurface.withValues(alpha: 0.38)))`
   - 完成后核对：`git grep -n "DropdownMenu" -- lib/ui/main_page/settings_sheet.dart` 必须返回空结果。

### Step B：在 `app_fonts.dart` 暴露同步就绪查询

修改 [lib/ui/theme/app_fonts.dart](../../lib/ui/theme/app_fonts.dart)：
- 在 `loadAppFontsForLocale` 上方新增顶层同步查询函数：
  ```dart
  /// Whether the bundled font subset required by [locale] is already loaded.
  ///
  /// Latin locales rely solely on Iosevka, which is declared in `pubspec.yaml`,
  /// so they are always ready without downloading a CJK subset.
  bool areAppFontsLoadedForLocale(Locale locale) {
    final script = appFontScriptForLocale(locale);
    return script == AppFontScript.latin || _loadedScripts.contains(script);
  }
  ```
- `loadAppFontsForLocale`、`loadInitialAppFonts`、`_load` 与 `resetAppFontsForTesting` 保持现有幂等去重与失败清理语义不变。

### Step C：为 `MainAppBootstrap` 与 `TestMainAppHarness` 增加 `areFontsLoaded` 注入点

1. 修改 [lib/ui/main_app/main_app_bootstrap.dart](../../lib/ui/main_app/main_app_bootstrap.dart)：
   - 在 `MainAppBootstrap` 构造函数与字段中新增：
     - 构造参数：`this.areFontsLoaded = _areFontsLoaded,`
     - 字段：`final bool Function(Locale locale) areFontsLoaded;`
   - 文件底部新增默认实现：
     ```dart
     bool _areFontsLoaded(Locale locale) => areAppFontsLoadedForLocale(locale);
     ```
2. 修改 [test/helpers/main_app_harness.dart](../../test/helpers/main_app_harness.dart)：
   - 构造函数新增可选参数：`bool Function(Locale locale)? areFontsLoaded,`
   - 在 `TestMainAppHarness` 中维护 `final Set<Locale> _loadedFontLocales = <Locale>{};`
   - 在 `bootstrap` 初始化中：
     - `areFontsLoaded`: 若调用方传入则使用调用方函数；否则使用：
       `(locale) => appFontScriptForLocale(locale) == AppFontScript.latin || _loadedFontLocales.contains(locale)`
     - `loadFonts`:
       ```dart
       loadFonts: (locale) async {
         loadedFontLocales.add(locale);
         await (loadFonts ?? (_) async {})(locale);
         _loadedFontLocales.add(locale);
       },
       ```
   - **注意**：不要让默认的 `areFontsLoaded` 对 CJK 返回 `true`，否则现有测试 `test/ui/main_app/main_app_test.dart` 中 `expect(harness.loadedFontLocales, contains(const Locale('ja')))` 会因为走了同步快路径而跳过 `loadFonts` 调用导致断言失败。上述跟踪 `_loadedFontLocales` 的实现既忠实模拟真实 `app_fonts.dart` 行为，又能保证首次加载 CJK 必走 `loadFonts`、二次切回走同步快路径。

### Step D：在 `MainApp` 实现“字体先行、原子切换 Locale”状态机

修改 [lib/ui/main_app/main_app.dart](../../lib/ui/main_app/main_app.dart)：

1. `_MainAppState` 混入 `WidgetsBindingObserver`：
   ```dart
   class _MainAppState extends State<MainApp> with WidgetsBindingObserver {
   ```
   - 在 `initState()` 中调用 `WidgetsBinding.instance.addObserver(this);`
   - 在 `dispose()` 中调用 `WidgetsBinding.instance.removeObserver(this);`
2. 新增两个私有状态字段：
   - `AppLanguage _appliedLanguage = AppLanguage.auto;`：真正交给 `MaterialApp.locale` 的已就绪语言。
   - `int _localeSwitchGeneration = 0;`：单调递增代数，丢弃过期的并发异步完成回调。
3. 替换原有的 `_handleLanguageChanged()` / `_ensureFontsForCurrentLanguage()`（现第 106–122 行）为统一通道：
   - 辅助解析函数：
     ```dart
     Locale _resolveLocaleFor(AppLanguage language) {
       final explicit = appLanguageLocale(language);
       return resolveAppLocale(
         explicit == null
             ? WidgetsBinding.instance.platformDispatcher.locales
             : <Locale>[explicit],
         AppLocalizations.supportedLocales,
       );
     }
     ```
   - 监听回调：
     ```dart
     void _handleLanguageChanged() {
       _applyLanguage(_language.value);
     }

     void _applyLanguage(AppLanguage target) {
       final resolved = _resolveLocaleFor(target);
       final generation = ++_localeSwitchGeneration;
       if (widget.bootstrap.areFontsLoaded(resolved)) {
         if (_appliedLanguage != target) {
           setState(() => _appliedLanguage = target);
         }
         return;
       }
       unawaited(_loadFontsAndApplyLanguage(target, resolved, generation));
     }

     Future<void> _loadFontsAndApplyLanguage(
       AppLanguage target,
       Locale resolved,
       int generation,
     ) async {
       await widget.bootstrap.loadFonts(resolved);
       if (!mounted || generation != _localeSwitchGeneration) {
         return;
       }
       if (_appliedLanguage != target) {
         setState(() => _appliedLanguage = target);
       } else {
         setState(() {});
       }
     }
     ```
   - 响应系统语言变更（当用户停留在 `AppLanguage.auto` 时）：
     ```dart
     @override
     void didChangeLocales(List<Locale>? locales) {
       if (_language.value != AppLanguage.auto) {
         return;
       }
       final resolved = resolveAppLocale(
         locales ?? WidgetsBinding.instance.platformDispatcher.locales,
         AppLocalizations.supportedLocales,
       );
       if (widget.bootstrap.areFontsLoaded(resolved)) {
         return;
       }
       final generation = ++_localeSwitchGeneration;
       unawaited(
         _loadFontsAndApplyLanguage(AppLanguage.auto, resolved, generation),
       );
     }
     ```
4. 更新 `build(BuildContext context)`（现第 192–226 行）：
   - 移除直接监听 `_language` 的 `ValueListenableBuilder<AppLanguage>`，让 `ToastificationWrapper` 直接包裹 `ValueListenableBuilder<ThemeMode>`；
   - `MaterialApp` 使用 `locale: appLanguageLocale(_appliedLanguage)`；
   - 保持 `localeListResolutionCallback: resolveAppLocale`、`localizationsDelegates: appLocalizationsDelegates`、`supportedLocales: AppLocalizations.supportedLocales`、`builder` 内 `AppL10n.current = AppLocalizations.of(context);` 以及传给 `_MainAppHome` 的 `language: _language` 不变。

### Step E：冷启动持久化语言字体对齐（`MainAppBootCubit`）

修改 [lib/ui/main_app/main_app_boot.dart](../../lib/ui/main_app/main_app_boot.dart)：
- 顶部新增导入（**禁止导入 `package:flutter/...`**，遵守 `bloc_lint` 的 `avoid_flutter_imports`）：
  ```dart
  import 'package:ssb_runner/l10n/locale_resolution.dart';
  ```
- 在 `_loadSettings` 中，构造 `AppSettings(...)` 之后、应用日志级别之后（`return settings;` 之前），补充等待持久化语言字体就绪：
  ```dart
  final explicitLocale = appLanguageLocale(settings.language);
  if (explicitLocale != null && !_bootstrap.areFontsLoaded(explicitLocale)) {
    await _bootstrap.loadFonts(explicitLocale);
    if (_aborted()) {
      return null;
    }
  }
  ```
- **并发说明**：`AppSettings` 构造函数会给 `_language.value` 赋值并触发 `_MainAppState._handleLanguageChanged()`；由于 [app_fonts.dart](../../lib/ui/theme/app_fonts.dart#L75) 的 `_pending[script]` 去重机制，两处 `loadFonts` 共享同一个在途 `Future`，不会产生重复下载；同时 `_BootSplash` 会停留到 CJK 字体加载完毕后再切入 `HomePage`，避免冷启动空白与 `fonts.gstatic.com` 回退请求。

### Step F：更新受影响的既有测试并补齐防回归测试

1. **更新既有测试的下拉控件查找器**（7 处）：
   - [test/ui/settings_sheet_test.dart](../../test/ui/settings_sheet_test.dart)：
     - 第 396、446、480 行：`DropdownMenu<String>` → `SettingsSelectField<String>`（仍断言 `.enabled` 为 `isFalse` / `isTrue`）
     - 第 462 行：`DropdownMenu<TrainingDifficulty>` → `SettingsSelectField<TrainingDifficulty>`（仍断言 `.enabled` 为 `isFalse`）
     - 第 548 行：`DropdownMenu<IncomingAccent>` → `SettingsSelectField<IncomingAccent>`
   - [test/ui/settings_sheet_actions_test.dart](../../test/ui/settings_sheet_actions_test.dart)：
     - 第 400 行：`DropdownMenu<String>` → `SettingsSelectField<String>`
     - 第 506 行：`DropdownMenu<AppLanguage>` → `SettingsSelectField<AppLanguage>`
2. **新增单元测试与 Widget 回归测试**：
   - [test/ui/theme/app_fonts_test.dart](../../test/ui/theme/app_fonts_test.dart)：
     - 新增 `areAppFontsLoadedForLocale` 测试组：验证 `en` 始终为 `true`；未加载的 `zh_Hans`/`zh_Hant`/`ja` 为 `false`；加载成功后为 `true`；加载失败时仍为 `false`；`resetAppFontsForTesting()` 后恢复为 `false`。
   - [test/ui/main_app/main_app_boot_test.dart](../../test/ui/main_app/main_app_boot_test.dart)：
     - 新增用例 `preloads CJK fonts for a persisted language before emitting ready`：向 `InMemorySharedPreferencesAsync.withData({'setting_language': 'zh-Hans'})` 注入持久化简体中文，用 `Completer<void>` 门控 `loadFonts`，断言在 `Completer` 完成前 `cubit.state` 仍为 `MainAppBootLoading`，完成后进入 `MainAppBootReady` 且 `harness.loadedFontLocales` 包含 `Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans')`。
     - 验证默认 `auto`（无持久化语言）启动时不额外调用 `loadFonts`。
   - [test/ui/main_app/main_app_test.dart](../../test/ui/main_app/main_app_test.dart)：
     - **用例 1（字体门控原子切换）**：用 `Completer<void>` 拦截 `zh_Hans` 的 `loadFonts`。切 `settings.language = AppLanguage.simplifiedChinese` 后 `pump()`：断言此时 `MaterialApp.locale` 仍为 `null`（英文界面 `This session` 可见，`本次练习` 不可见）；随后 `completer.complete()` + `pumpAndSettle()`：断言 `MaterialApp.locale == Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans')` 且界面立即显示中文。
     - **用例 2（快速连续切换乱序防回归）**：依次触发 `zh_Hans`（`c1`）和 `ja`（`c2`），先完成 `c2` 再完成 `c1`，断言最终 `MaterialApp.locale == Locale('ja')` 且中文不会覆盖日文。
     - **用例 3（同步快路径）**：已加载过 `ja` 后切回 `en` 再切回 `ja`，断言 `loadedFontLocales` 仅记录 1 次 `Locale('ja')` 且第一帧同步生效。
     - **用例 4（核心端到端回归：设置抽屉常驻页签热切换全量刷新）**：
       - 启动 `MainApp`（英文），打开设置抽屉；
       - 依次点击 `Training`、`Audio`、`System` 确保全部 4 个页签均已挂载且布局完成；
       - 在 `System` 页签通过 `SettingsSelectField<AppLanguage>` 选择 `简体中文`；
       - **不关闭抽屉、不点击任何其他下拉框**，直接断言：
         1. `System` 页签及背景主界面已变为中文；
         2. 切到 `训练` 页签：`SettingsSelectField<TrainingDifficulty>` 内显示 `标准`（`find.text('Standard')` 为空）；
         3. 切到 `音频` 页签：`SettingsSelectField<IncomingAccent>` 内显示 `自动`（`find.text('Auto')` 为空），`SettingsSelectField<PhonicType>` 内显示 `标准`（`find.text('Standard')` 为空）；
         4. 切到 `比赛与电台` 页签：`交换信息` 显示 `59 序号`；
       - 回到 `系统` 页签切回 `English`，断言上述 4 处全部立即恢复英文（`Standard` / `Auto` / `Standard` / `59 Serial`）。

---

## 3. 可执行验收

### 3.1 静态分析、格式化与自动化测试

在任务工作树根目录执行（每条命令均须返回 `0`）：

```bash
set -euo pipefail
dart format --output=none --set-exit-if-changed lib test
flutter analyze --fatal-infos --fatal-warnings
dart pub global run bloc_tools:bloc lint lib || true
flutter test \
  test/ui/theme/app_fonts_test.dart \
  test/ui/main_app/main_app_boot_test.dart \
  test/ui/main_app/main_app_test.dart \
  test/ui/settings_sheet_test.dart \
  test/ui/settings_sheet_actions_test.dart \
  test/l10n/locale_resolution_test.dart
flutter test
```

> 说明：如本机未全局安装 `bloc_tools`，按 CI 方式用 `dart run bloc_lint` 或查看 `.github/workflows/ci.yml` 中的 `bloc lint` 命令；确保 `lib/ui/main_app/main_app_boot.dart` 无任何 `package:flutter/` 导入。

### 3.2 Web 产包与 Chrome 真实浏览器验收

1. 使用仓库 Web 构建器重新构建静态产包：
   ```bash
   (cd tool/web/builder && dart run bin/build_web.dart --output=build/web --base-href=/)
   ```
2. 启动带跨源隔离响应头的本地静态服务（仅用于本地验收，结束即关闭）：
   ```bash
   python3 -c "
   import http.server, socketserver, os
   os.chdir('build/web')
   class H(http.server.SimpleHTTPRequestHandler):
       extensions_map = {**http.server.SimpleHTTPRequestHandler.extensions_map, '.wasm': 'application/wasm', '.js': 'application/javascript', '.otf': 'font/otf', '.ttf': 'font/ttf'}
       def end_headers(self):
           self.send_header('Cross-Origin-Opener-Policy', 'same-origin')
           self.send_header('Cross-Origin-Embedder-Policy', 'credentialless')
           super().end_headers()
   socketserver.TCPServer.allow_reuse_address = True
   with socketserver.TCPServer(('127.0.0.1', 18765), H) as httpd:
       print('SERVING 18765', flush=True)
       httpd.serve_forever()
   "
   ```
3. 使用干净的 Chrome 配置，将浏览器首选语言设为 **`en-HK`**（或 `--lang=en-HK`），访问 `http://127.0.0.1:18765/` 并打开 DevTools Network 面板：
   - **检查 1（英文首屏零 CJK 下载）**：页面以英文呈现，Network 中**没有**任何 `NotoSansSC-*-sub.otf` 或 `fonts.gstatic.com` 请求。
   - **检查 2（切中文全量刷新且零外部字体请求）**：打开设置抽屉，先点一遍 `Training`、`Audio`、`System`，在 `System` 中将 `Language` 切为 `简体中文`（可配合 Network Throttling = Slow 3G 观察）：
     - 下载 3 个本地 `assets/fonts/noto/NotoSansSC-zhHans-{Regular,Medium,Bold}-sub.otf` 期间界面保持清晰英文、无空白文字；
     - 字体下载完成瞬间，抽屉与背景主界面原子切换为完整中文；
     - Network 中 **`fonts.gstatic.com` 请求数量必须为 `0`**；
     - 不关闭抽屉、不点击任何下拉项，切回 `训练` 与 `音频` 页签，确认 `难度` 显示 `标准`、`来台口音` 显示 `自动`、`音标类型` 显示 `标准`；
     - 切回 `比赛与电台` 页签，确认 `交换信息` 显示 `59 序号`。
   - **检查 3（纯选择不可编辑）**：点击 `语言` / `难度` / `来台口音` / `音标类型` / `比赛名称` 选择框，确认不弹出文本光标、无法键入字符、点击选项立即生效。
   - **检查 4（冷启动持久化中文）**：保持 `简体中文` 选中并刷新页面（浏览器语言仍为 `en-HK`），确认首帧之后直接进入清晰中文主界面，无空白闪烁且 **`fonts.gstatic.com` 请求数量为 `0`**。
   - **检查 5（控制台零报错）**：全程 DevTools Console 无未捕获异常。

---

## 4. 交付与 PR 检查清单

- 按 [AGENTS.md](../../AGENTS.md) 规范，仅通过明确文件路径 `git add <path>...` 暂存本任务文件（严禁 `git add -A`，严禁提交 `debug/` 或 `build/`）。
- 提交信息遵循英文 Conventional Commits，建议：`fix(web): refresh mounted selectors and gate locale switch on CJK fonts`。
- 推送任务分支并向 `main` 创建英文、**非草稿** PR（省略 `--draft`），在 PR 描述中汇总静态分析、全量单测与 Chrome `en-HK` 浏览器验收结果（未执行的项如实注明原因）。
- 创建后执行 `gh pr view --json isDraft,baseRefName,url` 确认 `isDraft` 为 `false`、`baseRefName` 为 `main`，并执行 `git status -sb` 确认工作树干净且与远端同步。
