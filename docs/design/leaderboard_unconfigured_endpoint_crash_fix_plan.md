# 在线排行榜桌面端未配置端点崩溃修复执行计划

- **文档定位**：本文档仅落盘根因分析与分阶段执行计划，不包含任何代码、资源、测试或 CI 工作流改动。
- **关联诊断包**：`debug/ssb-runner-diagnostics-20261221-013207`
- **影响版本与环境**：`0.4.1+401001`（`runtime=native`，`macos Version 27.3 (Build 26C62)`，`arch=macos_arm64`，`dart=3.14.3`）
- **遵循契约**：
  - `docs/design/v0.5.0-leaderboard-implementation/acceptance-evidence.md`（桌面未配置端点时打开排位入口应失败关闭并提示，不得回落到 Web 源）
  - `docs/ops/leaderboard/rollout.md`（第 8 条：桌面构建未传入 `--dart-define` 时应 fail-closed）
  - `docs/ops/leaderboard/README.md`（客户端构建与桌面独立入口主机边界）

---

## 一、问题现象与崩溃调用链

### 1.1 复现环境与关键日志时间线

根据诊断包 `diagnostic-summary.txt`：

- `2026-12-20T17:31:52.487203Z`：`application ready`，应用正常完成启动。
- `2026-12-20T17:31:58.597612Z`：用户打开排行榜页面后，触发未处理的 `ProviderException`，被 Catcher 2 记录为崩溃（`ERROR crash msg="Unhandled error" error_type="ProviderException"`）：
  - 根异常：`Bad state: leaderboard endpoint is not configured: pass a base URI or define LEADERBOARD_API_BASE`

### 1.2 完整崩溃调用链

1. 用户点击顶栏 `LeaderboardEntryButton`（`lib/ui/leaderboard/leaderboard_entry.dart`），push 进入 `LeaderboardPage`。
2. `_LeaderboardPageState.initState`（`lib/ui/leaderboard/leaderboard_page.dart:24-31`）通过 `WidgetsBinding.instance.addPostFrameCallback` + `unawaited(...)` 异步调用 `ref.read(leaderboardAccountControllerProvider.notifier).refresh()`。
3. `_refreshAccount`（`lib/state/leaderboard/leaderboard_account_controller_session.dart:14`）无保护地调用 `c.providerRef.read(leaderboardEndpointProvider)`。
4. `leaderboardEndpointProvider`（`lib/state/leaderboard/leaderboard_transport_providers.dart:11-13`）直接调用 `LeaderboardEndpoint.forPlatform()`。
5. 在原生桌面端（`PlatformCapabilities.isWeb == false`），`LeaderboardEndpoint._configuredBase`（`lib/state/leaderboard/leaderboard_endpoint.dart:88-97`）读取到 `LEADERBOARD_API_BASE` 为空，抛出 `StateError`。
6. Riverpod 将 `leaderboardEndpointProvider` 置为错误态并在 `Ref.read` 处抛出 `ProviderException`；异步帧回调无人捕获，最终演变为未处理崩溃。

---

## 二、根因分析（三层叠加缺陷）

### 2.1 缺陷 1（主因）：Provider 初始化期直接抛异常，违背 Fail-Closed 契约

设计文档与运维手册明确要求：桌面构建未注入 `LEADERBOARD_API_BASE` / `LEADERBOARD_ENTRY_BASE` 时，客户端应在打开排行榜入口时**失败关闭并提示用户**，绝不回落到 Web 源。

但当前实现将 `leaderboardEndpointProvider` 声明为非空 `Provider<LeaderboardEndpoint>` 并在工厂中直接 `throw StateError`，导致全部 4 类消费路径在未配置桌面构建中均存在崩溃风险：

1. **账号刷新入口（本次崩溃点）**：`_refreshAccount`（`lib/state/leaderboard/leaderboard_account_controller_session.dart:14`），进入 `LeaderboardPage` 即触发。
2. **未登录视图 build 期**：`LeaderboardSignedOutView.build`（`lib/ui/leaderboard/leaderboard_signed_out_view.dart:60`）直接执行 `ref.watch(leaderboardEndpointProvider).usesCookies`，切换到账户 Tab 或排位未登录态时会在 build 阶段直接崩溃。
3. **公开榜 Tab 自动加载**：`LeaderboardBoardTab.initState`（`lib/ui/leaderboard/leaderboard_board_tab.dart:24-28`）触发 `LeaderboardBoardController.refresh()`（`lib/state/leaderboard/leaderboard_board_controller.dart:41-42, 79`），通过 `leaderboardApiProvider` → `leaderboardApiClientProvider` → `leaderboardEndpointProvider` 触发同一异常。
4. **其余账号操作与排位运行控制器**：
   - `lib/state/leaderboard/leaderboard_account_controller_credentials.dart`（行 11、29、57、88、117）；
   - `lib/state/leaderboard/leaderboard_account_controller_privacy.dart`（行 15、39、60、79、112、152）；
   - `lib/state/leaderboard/leaderboard_account_controller_session.dart`（行 54、92、113、140、196）；
   - `lib/state/leaderboard/leaderboard_run_controller.dart:117-118` 及各 part（`prepare.dart:124`、`query.dart:50`、`running.dart:252`、`start.dart:60, 92`、`submit.dart:12, 100, 159`）。

### 2.2 缺陷 2（隐藏的 AOT Release 缺陷）：非 `const` 调用 `String.fromEnvironment`

`lib/state/leaderboard/leaderboard_endpoint.dart:88-90` 当前写法为：

```dart
static Uri _configuredBase(String define, String? override) {
  final raw = override ?? String.fromEnvironment(define);
```

此处 `define` 是运行期参数，并非 `const` 字面量。Dart SDK 文档（`lib/core/string.dart` 中 `String.fromEnvironment` 注释）明确指出：**`String.fromEnvironment` 仅在作为 `const` 构造函数调用时保证生效**，在 AOT 编译平台（Flutter macOS / Windows / Linux Release 构建）中非 `const` 调用无法读取 `--dart-define` 值。

仓库内其余编译期配置（如 `lib/common/app_info.dart:7-17`）均使用顶层 `const String ... = String.fromEnvironment('...')`。若不修正此处，即便未来发布流水线正确注入了 `LEADERBOARD_API_BASE` 和 `LEADERBOARD_ENTRY_BASE`，桌面 Release 包仍会读到空字符串并再次触发未配置失败。

### 2.3 缺陷 3（测试盲区与构建现状）

- **测试盲区**：
  - 所有控制器与 UI 测试夹具（`test/state/leaderboard/leaderboard_test_support.dart:887`）都强制覆写了 `leaderboardEndpointProvider`；
  - 唯一覆盖未配置桌面端点的用例（`test/state/leaderboard/leaderboard_infrastructure_test_case.dart:426-445`）仅断言 `container.read(leaderboardEndpointProvider)` 会抛错，未验证未配置状态下打开 `LeaderboardPage` 或调用各 controller 方法的行为。
- **构建现状**：
  - 本地 `flutter run` 以及当前 CI 发布脚本（`.github/workflows/release.yml:104, 219`、`.github/scripts/package-windows.ps1:36`）均未注入 `LEADERBOARD_API_BASE` / `LEADERBOARD_ENTRY_BASE`。在桌面端正式放量前，这种构建属于合法常态，客户端必须优雅处理。

---

## 三、目标架构与关键设计决策

### 3.1 决策 1：`LeaderboardEndpoint?` 可空化 + `LeaderboardApiClient` 单点失败关闭

- 将 `leaderboardEndpointProvider` 改为 `Provider<LeaderboardEndpoint?>`，内部调用 `LeaderboardEndpoint.tryForPlatform()`，**绝不在 provider 构造期抛异常**。
- 将 `LeaderboardApiClient.endpoint` 改为 `LeaderboardEndpoint?`，并在 `lib/state/leaderboard/leaderboard_api_transport.dart` 的 `_send()` 入口处做**唯一判空兜底**：若 `endpoint == null`，抛出 `LeaderboardApiFailure.endpointNotConfigured()`；非空时将 `endpoint` 传入 `_headersFor()`。
- **保持 `leaderboardApiClientProvider` 和 `leaderboardApiProvider` 为非空**：
  - 避免在 3 个控制器合计 15 处 `read(leaderboardApiProvider)` / 24 处调用点重复堆砌不可达的 `if (api == null)` 死分支；
  - 既通过既有的 `on LeaderboardApiFailure` 捕获链实现全链路纵深防御，也能自然满足仓库的代码覆盖率门禁（避免因死分支拉低行覆盖率）。

### 3.2 决策 2：严格 Fail-Closed URI 校验

- Web 平台保持返回 `LeaderboardEndpoint.web()`（同源相对路径 `/api/lb/v1/`，cookie + CSRF）。
- Native 桌面平台对 `apiBase` 与 `entryBase`（优先显式参数，其次测试 override，最后顶层 `const String.fromEnvironment` 常量）执行：
  - `trim()` 去首尾空白；
  - `Uri.tryParse` 安全解析（避免畸形字符串抛 `FormatException`）；
  - 校验绝对 HTTP(S) URI：`scheme == 'https' || scheme == 'http'` 且 `host.isNotEmpty`。
- 任一项缺失或非法均返回 `null`（fail-closed），**绝不回落到 Web 相对路径**。

### 3.3 决策 3：UI 入口策略

- 顶栏 `LeaderboardEntryButton` 保持可见（与 `acceptance-evidence.md` 及 `rollout.md` 一致）。
- 打开 `LeaderboardPage` 后，若 `leaderboardEndpointProvider` 为 `null`：
  - 直接渲染带 `AppBar(title: Text(l10n.leaderboardTitle))` 的失败关闭提示页（可正常返回主界面）；
  - 不挂载 `TabBarView` 及 `LeaderboardRankedTab` / `LeaderboardBoardTab` / `LeaderboardAccountTab`；
  - `initState` 的 post-frame 回调跳过自动 `refresh()`。
- 同时对 `LeaderboardSignedOutView` 做单独的可空保护，确保即便未来脱离 `LeaderboardPage` 单独挂载也不会崩溃。

---

## 四、分阶段执行计划

### 阶段 0：准备执行环境

- [ ] 从最新 `origin/main` 创建独立代码 worktree（例如分支 `fix/leaderboard-endpoint-fail-closed`），切勿在主检出目录编辑。
- [ ] 确认 `git config core.hooksPath .githooks` 已配置。
- [ ] 确认修改前工作区目录与分支：`git rev-parse --show-toplevel` 与 `git branch --show-current`。

### 阶段 1：修复编译期读取与端点安全解析

- [ ] **`lib/state/leaderboard/leaderboard_endpoint.dart`**
  - 新增顶层或 `static const` 字面量读取环境变量，确保 AOT Release 正常生效：
    ```dart
    const String _envLeaderboardApiBase = String.fromEnvironment(
      'LEADERBOARD_API_BASE',
    );
    const String _envLeaderboardEntryBase = String.fromEnvironment(
      'LEADERBOARD_ENTRY_BASE',
    );
    ```
  - 新增 `factory LeaderboardEndpoint.tryForPlatform({bool? isWeb, Uri? apiBase, Uri? entryBase}) -> LeaderboardEndpoint?`：
    - `isWeb ?? PlatformCapabilities.isWeb` 为真时返回 `LeaderboardEndpoint.web()`；
    - 否则解析并严格校验 `apiBase` 与 `entryBase`（`trim()`、`Uri.tryParse`、`http`/`https` 且 `host.isNotEmpty`），任一缺失或非法返回 `null`；
    - 合法时规范化末尾斜杠并返回 `LeaderboardEndpoint(..., authMode: LeaderboardAuthMode.nativeBearer)`。
  - 保留 `LeaderboardEndpoint.forPlatform(...)`（供需要严格断言的调用或测试复用）：内部调用 `tryForPlatform(...)`，返回 `null` 时抛出带明确缺失/非法字段说明的 `StateError`。
  - 移除或收拢旧的非 `const` `_configuredBase(String define, String? override)` 实现。

### 阶段 2：失败码模型与 API 传输层单点兜底

- [ ] **`lib/state/leaderboard/leaderboard_api_failure.dart`**
  - 在 `LeaderboardErrorCodes` 中新增 `static const String endpointNotConfigured = 'endpoint_not_configured';`。
  - 在 `LeaderboardApiFailure` 中新增工厂 `factory endpointNotConfigured()`（`statusCode: 0`，`code: LeaderboardErrorCodes.endpointNotConfigured`）及 getter `bool get isEndpointNotConfigured => code == LeaderboardErrorCodes.endpointNotConfigured;`。
- [ ] **`lib/state/leaderboard/leaderboard_operation_failure.dart`**
  - 在 `LeaderboardClientFailure` 枚举中新增 `endpointNotConfigured`。
- [ ] **`lib/state/leaderboard/leaderboard_api_client.dart`**
  - 将 `final LeaderboardEndpoint endpoint;` 调整为 `final LeaderboardEndpoint? endpoint;`（构造函数参数同步兼容，现有传入非空 `LeaderboardEndpoint` 的调用点无需改动）。
- [ ] **`lib/state/leaderboard/leaderboard_api_transport.dart`**
  - 在 `_send()` 入口检查 `final endpoint = client.endpoint;`：若 `endpoint == null`，直接 `throw LeaderboardApiFailure.endpointNotConfigured();`。
  - 将非空的 `endpoint` 作为参数传给 `_headersFor(client, call, endpoint)`，消除后续对 `client.endpoint` 的空安全重复断言。
- [ ] **`lib/state/leaderboard/leaderboard_transport_providers.dart`**
  - 将 `leaderboardEndpointProvider` 改为 `Provider<LeaderboardEndpoint?>((ref) => LeaderboardEndpoint.tryForPlatform())`。
  - `leaderboardApiClientProvider` 与 `leaderboardApiProvider` 保持非空，仅将其 `ref.watch(leaderboardEndpointProvider)` 透传给 `LeaderboardApiClient(endpoint: ...)`。

### 阶段 3：状态控制器直接读取点适配

仅需修改直接读取 `leaderboardEndpointProvider` 的 2 个文件；其余方法均通过 `_send()` 抛出的 `LeaderboardApiFailure` 被已有 `on LeaderboardApiFailure` 分支自动兜底：

- [ ] **`lib/state/leaderboard/leaderboard_account_controller_session.dart`**
  - `_refreshAccount`（行 14）：读取 `endpoint = c.providerRef.read(leaderboardEndpointProvider)`；若 `endpoint == null`，发出 `LeaderboardAccountState(status: LeaderboardAccountStatus.unavailable, snapshot: const LeaderboardAccountSnapshot(), failure: _clientFailure(LeaderboardClientFailure.endpointNotConfigured), recoveryInfo: c.accountState.recoveryInfo)` 并立即 `return`（**不触碰 OS 安全凭据库**）。
  - `_completeAuth`（行 196）：改为 `final usesCookies = c.providerRef.read(leaderboardEndpointProvider)?.usesCookies ?? false;`（或判空后早退为 `unavailable` + `endpointNotConfigured`，避免无意义的凭据写入）。
- [ ] **`lib/state/leaderboard/leaderboard_account_controller_credentials.dart`**
  - `_replaceDesktopToken`（行 88）与 `_clearDesktopCredentials`（行 117）：将 `endpoint.usesCookies` 适配为 `endpoint?.usesCookies ?? false`。
- [ ] **已自动覆盖路径复核（无需改动业务逻辑，但需单测验证）**：
  - `LeaderboardAccountController` 其余方法（`credentials`、`privacy`、`session`）；
  - `LeaderboardBoardController`（`refresh`、`loadMore`）；
  - `RankedRunController`（`prepare`、`start`、`submit`、`query`、`abandon`）。

### 阶段 4：UI 失败关闭页、错误文案与多语言 / 字体

- [ ] **`lib/ui/leaderboard/leaderboard_page.dart`**
  - `initState` 的 `addPostFrameCallback` 回调增加守卫：
    ```dart
    if (!mounted || ref.read(leaderboardEndpointProvider) == null) {
      return;
    }
    ```
  - `build()` 顶部执行 `final endpoint = ref.watch(leaderboardEndpointProvider);`；若 `endpoint == null`，直接返回失败关闭提示 `Scaffold`（包含 `AppBar(title: Text(l10n.leaderboardTitle))` 与居中/滚动安全布局展示的 `l10n.leaderboardFailureNotConfigured` 文案），不挂载 `TabBarView` 与任何子 Tab。
- [ ] **`lib/ui/leaderboard/leaderboard_signed_out_view.dart`**
  - 行 60 改为 `final usesCookies = ref.watch(leaderboardEndpointProvider)?.usesCookies ?? false;`。
- [ ] **`lib/ui/leaderboard/leaderboard_messages.dart`**
  - 在 `_apiFailureMessage` 中优先判断 `if (api.isEndpointNotConfigured) return l10n.leaderboardFailureNotConfigured;`；
  - 在 `_clientFailureMessage` 中映射 `LeaderboardClientFailure.endpointNotConfigured => l10n.leaderboardFailureNotConfigured`。
- [ ] **5 份 ARB 资源文件同步新增 `leaderboardFailureNotConfigured`**：
  - `lib/l10n/app_en.arb`：`"Online leaderboard is not configured in this build."`
  - `lib/l10n/app_zh.arb`：`"当前构建未配置在线排行榜服务。"`
  - `lib/l10n/app_zh_Hans.arb`：`"当前构建未配置在线排行榜服务。"`
  - `lib/l10n/app_zh_Hant.arb`：`"目前建置未設定線上排行榜服務。"`
  - `lib/l10n/app_ja.arb`：`"このビルドではオンラインリーダーボードが設定されていません。"`
- [ ] 运行 `flutter gen-l10n` 重新生成本地化代码。
- [ ] 运行 `python3 tool/build_fonts.py` 检查新增中日文字符是否已包含在子集字体中，如缺失则按脚本提示更新字体子集。

### 阶段 5：回归测试与覆盖率补齐

逐一更新/新增以下 8 个测试文件：

1. [ ] **`test/state/leaderboard/leaderboard_infrastructure_test_case.dart`**
   - 覆盖 `LeaderboardEndpoint.tryForPlatform`：Web 返回同源 cookie 配置；Native 空值、空白字符串、非法 URI、相对路径 URI、非 HTTP(S) scheme（如 `ftp://`）均返回 `null`；合法 `https://` 与 `http://` URI 规范化成功。
   - 更新原生未配置断言：验证 `leaderboardEndpointProvider` 返回 `null` **且不抛异常**；`leaderboardApiProvider` 仍可读取且返回 `LeaderboardApiClient`。
2. [ ] **`test/state/leaderboard/leaderboard_api_client_test_case.dart`**
   - 覆盖 `LeaderboardApiClient(http: ..., endpoint: null)` 调用接口时抛出 `LeaderboardApiFailure`，验证 `statusCode == 0`、`code == LeaderboardErrorCodes.endpointNotConfigured`、`isEndpointNotConfigured == true` 且不发出任何 HTTP 请求。
3. [ ] **`test/state/leaderboard/leaderboard_account_controller_test_case.dart`**
   - 覆盖 `leaderboardEndpointProvider` 为 `null` 时调用 `refresh()`：状态进入 `LeaderboardAccountStatus.unavailable`、`failure.client == LeaderboardClientFailure.endpointNotConfigured`，且不调用 credential store。
   - 覆盖使用 `endpoint: null` 的真实 `LeaderboardApiClient` 调用账号操作时，失败码正确映射为 `isEndpointNotConfigured`。
4. [ ] **`test/state/leaderboard/leaderboard_board_controller_test_case.dart`**
   - 覆盖 `endpoint: null` 下 `refresh()` / `loadMore()` 进入 `LeaderboardBoardStatus.error` 且 `failure.api.isEndpointNotConfigured == true`。
5. [ ] **`test/state/leaderboard/leaderboard_run_controller_test_case.dart`**
   - 覆盖 `endpoint: null` 下 `prepare()` 等路径捕获 `LeaderboardApiFailure.endpointNotConfigured()` 并安全中止，无未捕获异常。
6. [ ] **`test/ui/leaderboard/leaderboard_page_test_case.dart`**
   - 新增关键回归测试：**不覆写 `leaderboardEndpointProvider`**（仅设置 `PlatformCapabilities.debugIsWebOverride = false` 并清空测试 override，模拟真实原生未配置环境），打开 `LeaderboardPage` 并 `pumpAndSettle()`：
     - 验证 `tester.takeException()` 为 `null`；
     - 验证展示 `leaderboardTitle` 与 `leaderboardFailureNotConfigured`；
     - 验证未渲染 `TabBarView` / `leaderboardTabRanked` 等子 Tab；
     - 在 372dp / 1.3x 字号及多语言下无溢出。
7. [ ] **`test/ui/leaderboard/leaderboard_messages_test_case.dart`**
   - 覆盖 `LeaderboardApiFailure.endpointNotConfigured()` 与 `LeaderboardClientFailure.endpointNotConfigured` 均返回 `leaderboardFailureNotConfigured`。
8. [ ] **`test/ui/leaderboard/leaderboard_signed_out_view_test_case.dart`**
   - 覆盖覆写 `leaderboardEndpointProvider` 为 `null` 时单独挂载 `LeaderboardSignedOutView` 不抛异常且按非 cookie 形态渲染。

### 阶段 6：验证与门禁清单

- [ ] **定向测试**：
  ```bash
  flutter test test/state/leaderboard/leaderboard_state_merged_test.dart test/ui/leaderboard/leaderboard_ui_merged_test.dart
  ```
  预期：全部用例通过，无未捕获异常。
- [ ] **提交前快速预检**：
  ```bash
  preflight --fast
  ```
  预期：格式化、`flutter analyze --fatal-infos --fatal-warnings`、`static_checks.dart` 等全部通过。
- [ ] **推送前 PR 预检（含覆盖率门禁）**：
  ```bash
  preflight --pr --base-ref origin/main
  ```
  预期：全部新增/改动 `lib/**/*.dart` 文件满足 PR diff 覆盖率阈值及新增文件 `100.0%` 行覆盖率要求。
- [ ] **桌面 Debug 实机冒烟**：
  1. 不传 `--dart-define` 启动 macOS App → 点击顶栏排行榜图标 → 显示“当前构建未配置在线排行榜服务”提示页，日志中无 Catcher 2 `ProviderException` 崩溃 → 点击返回可正常回到主界面。
  2. 传入 `--dart-define=LEADERBOARD_API_BASE=https://<api>/api/lb/v1/` 与 `--dart-define=LEADERBOARD_ENTRY_BASE=https://<entry>/api/lb/v1/` 启动 → 正常进入三 Tab 界面（建议同步做一次 AOT Release 参数读取确认）。

### 阶段 7：后续独立放量事项（非本次修复 PR 范围）

待后端独立桌面入口主机满足 `docs/ops/leaderboard/rollout.md` 全部前置条件后，另开 PR 在以下发布脚本中注入 `--build-dart-define`：

- `.github/workflows/release.yml`（第 104、219 行附近，与现有 `CRASH_ISSUE_TOKEN` 注入方式对齐）；
- `.github/scripts/package-windows.ps1`（第 36 行附近）。

届时阶段 1 已修复的顶层 `const String.fromEnvironment` 会确保 Release AOT 包正确读取注入值。

---

## 五、风险与注意事项

1. **覆盖率 100.0% 约束**：采用“在 `LeaderboardApiClient._send()` 单点判空 + 保持 `leaderboardApiProvider` 非空”的设计，避免在控制器中堆砌无法触达的 `if (api == null)` 死分支，确保测试简洁且覆盖率达标。
2. **字体子集检查**：新增中文与日文文案可能引入子集字体未收录的字形，须在修改 ARB 后执行 `tool/build_fonts.py` 校验，避免 CI 字体门禁失败。
3. **异步帧回调生命周期**：`LeaderboardPage.initState` 的 `addPostFrameCallback` 必须先检查 `mounted` 再读取 `ref`，防止用户快速返回页面后的回调竞态。
4. **安全红线**：
   - 桌面端未配置或配置非法时，严禁回落到 Web 相对路径 `/api/lb/v1/`；
   - 严禁因端点未配置而降级为明文凭据存储或绕过任何安全校验；
   - 错误提示文案不得泄露内部变量名、异常堆栈或凭据信息。
