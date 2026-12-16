# CI run 49764346367 失败分析：PR #175 门禁失败根因与修复方案

> 分析时间：2026-12-16
> 关联 PR & 分支：[PR #175](https://github.com/SSBContestRunner/ssb_runner/pull/175)（`feat/in-app-update` -> `release/v0.5.0`）
> 关联 CI run：[49764346367](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49764346367)（`Static Analysis` job [153306903860](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49764346367/job/153306903860)、`Test & Coverage` job [153306904432](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49764346367/job/153306904432)）；独立 Flake check run：[49764346279](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49764346279)
> 被验证提交：分支顶提交 `d2fe53e34a4210e2a58fccca65a6c5e97d76ee64`（CI 合并测试提交 `0dc3f5dfdb58204791a2a6096aa24d714c7793ef`，基线 `release/v0.5.0@2f0d9ff1dbd2679ac6fae18ea8a0e17ea3a3b9a9`）
> 关联设计文档：[应用内更新 v0.5.0 调研](../research/in-app-update-v0.5.0.md) · [CI 本地预检与静态分析防复发加固方案](../design/ci_preflight_and_static_analysis_hardening_design.md)
> 实施状态：**方案已落盘（待代码实施，本文档提交不修改任何代码）**

---

## 0. 结论摘要

PR #175 本轮 CI 共触发 9 项 Check，当前有 **2 项标红失败**、3 项通过、4 项因上游失败被跳过：

- **`CI / Static Analysis`（失败，耗时 38s）**：第 1 步 `Check formatting` 检出 3 个 PR 新增文件不符合 [analysis_options.yaml](../../analysis_options.yaml) 锁定的 `page_width: 80` 规范，导致后续所有静态检查步骤在 CI 上被跳过，PR 评论仅留下占位提示。
- **`CI / Test & Coverage`（失败，耗时 11m58s）**：全量测试（242.07s < 300s 预算）与变更测试 5 轮随机复跑均**全部通过**，全局覆盖率 `98.4%`、分支覆盖率 `92.8%` 及 14 个目录底线均达标；但 `coverage-analysis` 阶段触发 [coverage_thresholds.yaml](../../tool/ci/coverage_thresholds.yaml) 的两项硬门禁：
  - `PR diff` 覆盖率 `93.2% (2107/2261)` < `95.0%`（跨 27 个文件共 154 行未覆盖）；
  - `New files` 覆盖率 `93.5% (2089/2235)` < **`100.0%`**（25 个新增文件共 146 行未覆盖）。
- **已通过检查**：`CI / Code Quality (SonarQube Cloud)`（2m18s，0 issues / 0 security issues）、`SonarCloud Code Analysis`（1m02s）及独立 `Flake check`（22m46s，20 轮随机重放全过）。
- **被跳过检查**：`CI / Web build (static)` 与 `CI / Compile (linux / macos / windows)` 因 `needs: [static-analysis, test-and-coverage]` 被上游阻塞，尚未执行。

使用与 CI 一致的 Flutter `3.50.2` 工具链在本地对 `d2fe53e` 补跑被跳过的静态检查后确认：`flutter analyze --fatal-infos --fatal-warnings`、各独立子包 `dart analyze`、`actionlint`、工具单测与 [static_checks.dart](../../tool/ci/bin/static_checks.dart) 全部 11 项高阶门禁**均已通过**。因此 PR #175 的直接阻塞点集中于：**3 个文件补齐格式化** + **154 行未覆盖代码的测试补全与少量死代码清理**。同时还发现一处合并到 `main` 后会暴露的遗漏：新增子包 `tool/update/pubspec.lock` 尚未加入 [security.yml](../../.github/workflows/security.yml) 的 `osv-scanner` 锁文件清单。

---

## 1. 本轮 CI 作业结果与本地全量静态检查对照

### 1.1 PR #175 全量 Check 状态

| Check 名称 | 结果 | 耗时 | 说明 |
| :--- | :--- | ---: | :--- |
| `CI / Static Analysis` | **失败** | 38s | `Check formatting` 失败（3 文件未格式化），后续步骤 skipped |
| `CI / Test & Coverage` | **失败** | 11m58s | 测试全过，`PR diff`（93.2%）与 `New files`（93.5%）未达门禁 |
| `CI / Code Quality (SonarQube Cloud)` | 通过 | 2m18s | SonarQube 质量门禁（0 issues / 0 security issues）通过 |
| `SonarCloud Code Analysis` | 通过 | 1m02s | — |
| `Flake check` | 通过 | 22m46s | 20 轮随机排序重放 `audio` / `state_machine` / `contest_run` / `state` 全过 |
| `CI / Web build (static)` | 跳过 | — | 依赖 `static-analysis` 与 `test-and-coverage` |
| `CI / Compile (linux / macos / windows)` | 跳过 | — | 依赖 `static-analysis` 与 `test-and-coverage`；Windows/macOS 3% 体积预算待验证 |

### 1.2 `Static Analysis` 内部各步骤排查对照

对照 [run-static-analysis/action.yml](../../.github/actions/run-static-analysis/action.yml) 的所有步骤，在本地对 `feat/in-app-update@d2fe53e` 逐项复核：

| 步骤 | CI 结果 | 本地复现（Flutter `3.50.2`） | 说明 |
| :--- | :--- | :--- | :--- |
| `Check formatting` | **失败** | **失败** | `Formatted 775 files (3 changed)` |
| `Analyze` (`flutter analyze --fatal-infos --fatal-warnings`) | 跳过 | 通过 | `No issues found!` |
| `Analyze the independent Dart packages` | 跳过 | 通过（4 个变更/常用子包） | `tool/web/builder`、`tool/web/worker`、`tool/ci`、`tool/update` 均 0 issues（`tool/packaging/dry_run` 未触及且本地无 fastforge 依赖缓存） |
| `Lint the workflows (actionlint)` | 跳过 | 通过 | 0 issues |
| `Test the quality tooling` | 跳过 | 通过 | `tool/ci` 104 tests passed；`tool/update` 8 tests passed |
| `High-level static checks` (`tool/ci/bin/static_checks.dart`) | 跳过 | 通过 | 11/11 项全部 pass（含 `Complexity`、`Architecture`、`Cycles`、`Dead files`、`Ignores`、`Hygiene`、`Test quality`、`Ratchet guard`） |
| `Require a regression test for fix pull requests` | 跳过 | 不适用 | PR 标题为 `feat(update): ...` |
| `Type-check and lint the Cloudflare Workers package` | 跳过 | 未触及 | 本 PR 未修改 `deploy/cloudflare/**` |
| `Lint the Python helper scripts (ruff)` | 跳过 | 未触及 | 本 PR 未修改 `tool/**/*.py` |
| `Test the Python helpers` | 跳过 | 通过 | `tool/ci` 下 98 个 Python `unittest` 全部通过 |

**关键前瞻校验**：对未格式化的 `lib/update/update_install_scripts.dart` 预演 `dart format` 后确认，`buildWindowsUpgradeScript` 由 40 行增至 43 行，仍低于 [static_checks.yaml](../../tool/ci/static_checks.yaml) 的 50 行函数上限，格式化后不会反过来触发复杂度失败。

---

## 2. 根因剖析与精确证据

### 2.1 `CI / Static Analysis` 失败根因：`dart format` 格式漂移

- **执行命令**：`dart format --output=none --set-exit-if-changed lib test tool`（受 [analysis_options.yaml](../../analysis_options.yaml) 中 `formatter.page_width: 80` 约束）。
- **失败输出**：`Formatted 775 files (3 changed)`，`exit code 1`。
- **涉及文件（共 3 个，均为本 PR 新增文件）**：
  1. `lib/update/update_install_scripts.dart`：`buildWindowsUpgradeScript` 函数签名与三目字符串缩进、`_powerShellLiteral` 单行长度超出 80 字符；
  2. `test/platform/update_host_actions_test.dart`：多处 `test(...)` 回调与集合字面量未按 `page_width: 80` 折行；
  3. `test/state/update_controller_test.dart`：多处 `test(...)`、`expect(...)` 与构造函数调用未按 `page_width: 80` 折行。
- **连带现象**：因为该步骤在 [run-static-analysis/action.yml](../../.github/actions/run-static-analysis/action.yml) 中直接 `exit 1`，后续分析与质量报告步骤全部跳过，PR 评论机器人只能输出：
  `Static analysis did not reach the quality report step.`

### 2.2 `CI / Test & Coverage` 失败根因：`PR diff` 与 `New files` 覆盖率未达硬门禁

[Job 153306904432](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49764346367/job/153306904432) 的执行阶段摘要如下：

- `native-prepare`：pass（prebuild `v1.0.2`，warm-up 175s，verification 106s，无二次重编译）；
- `full-suite`：pass（全部测试通过，耗时 `242068ms`，种子 `2444668033`）；
- `duration-gate`：pass（`242.07s`，低于 `300s` 预算）；
- `changed-tests`：pass（9 个变更测试文件，5/5 轮随机复跑通过）；
- `coverage-analysis`：**fail**（`Report status: threshold_failed`）。

各项覆盖率指标对照 [coverage_thresholds.yaml](../../tool/ci/coverage_thresholds.yaml)：

| 维度 | 实测值 | 门禁阈值 | 结果 |
| :--- | ---: | ---: | :--- |
| `lib/` overall | `98.4% (18747/19045)` | `97.0%` | pass |
| Branches | `92.8% (6361/6857)` | `90.0%` | pass |
| 14 个目录底线 | 最低 `lib/platform/` `91.1%`（底线 `90.0%`） | 各目录底线 | 全部 pass |
| **PR diff** | **`93.2% (2107/2261)`** | **`95.0%`** | **fail（缺 154 行）** |
| **New files** | **`93.5% (2089/2235)`** | **`100.0%`** | **fail（缺 146 行）** |

按代码层级与成因对全部 **154 行未覆盖代码**（覆盖 27 个文件，其中 25 个为新增文件、2 个为修改文件）分类清单如下：

#### 类别 A：原生平台适配层缺少可测 Seam 或未注入测试替身（4 个新增文件，67 行，占比 44%）

1. `lib/platform/update/io_update_transport.dart`（**36 行**）：`27-29, 31, 33-35, 51, 58-62, 65, 67, 69, 76, 78-79, 81, 83, 90-92, 98-102, 105-108, 110-111`
   - **根因**：构造函数已经预留 `{HttpClient? client}` 注入参数，但当前测试只调用了拒绝明文 `http://` 的早退路径，未注入 fake `HttpClient` 覆盖正常请求/响应头转发（`_wrap`）、多跳 HTTPS 重定向、剥离 `Authorization` 头、超过 5 跳拦截、非法重定向 host 拦截（`_allowedHost`），以及 `SocketException` / `HandshakeException` / `TimeoutException` / 通用异常映射。
2. `lib/platform/update/update_host_actions_native.dart`（**13 行**）：`22-23, 25, 27, 34-35, 37, 40, 43, 45-46, 51-52`
   - **根因**：文件顶部默认 port 函数（`_runProcess`、`_startDetached`、`_requestWindowClose`、`_copyFile`）未在任何测试中触发；更关键的是 `_requestWindowClose` 第 40 行**硬编码裸调 `exit(0)`**（未遵循同目录 [exit_port_native.dart](../../lib/platform/exit/exit_port_native.dart) 中 `ExitProcessPorts` 的可注入 `exitProcess` 回调模式），导致 Dart VM 单元测试一旦触发该分支就会直接杀掉测试进程。
3. `lib/platform/update/update_platform_native.dart`（**13 行**）：`15-17, 20, 23-27, 29, 34, 42`
   - **根因**：`createUpdatePlatformServices()` 内部硬编码直接调用 `getApplicationSupportDirectory()`、`Platform.resolvedExecutable`、`Platform.operatingSystem`、`Platform.environment`、`Process.run` 与 `Abi.current()`，未暴露依赖注入参数，导致整个文件几乎零覆盖。
4. `lib/platform/update/io_update_file_store.dart`（**5 行**）：`64, 122-123, 135-136`
   - **根因**：`_replaceFile` 在目标文件已存在且 `rename` 抛 `FileSystemException` 时先删后重命名的回退分支（第 64 行），以及 `_IoSink.write` / `_IoSink.close` 的 `FileSystemException` 转译为 `UpdateException(UpdateFailure.disk)` 分支（第 122-123、135-136 行）未被测试覆盖。

#### 类别 B：UI 交互与状态分支未测（5 个文件，42 行，占比 27%）

1. `lib/ui/main_page/settings/settings_update_section.dart`（**19 行**）：`111, 158, 162, 171, 181, 186, 188-198, 209`
   - **根因**：UI 测试未覆盖点击“立即检查”按钮触发 `controller.check(manual: true)`（第 111 行）、checking/failed/unsupported/upToDate 文案分支、无选中 asset 时仅展示 tag（第 209 行），以及 `_failureText` 对所有 `UpdateFailure` 枚举值的映射（第 186-198 行）。
2. `lib/ui/main_page/update_confirm_dialogs.dart`（**10 行**）：`29-30, 105, 108, 112-114, 136-138`
   - **根因**：未测 `revealZip` 成功/失败提示（第 29-30 行）、`openInstaller` 确认弹窗文案（第 136-138 行）与 `install()` 返回 `false` 时按 `training` 区分错误提示（第 105、108、112-114 行）。
3. `lib/ui/main_page/main_page_update_reactions.dart`（**10 行**）：`33, 37-38, 41-47`
   - **根因**：`listenStartupOutcome` 监听器在收到 `succeeded` / `failed` 状态后弹出 SnackBar 并调用 `consumeStartupOutcome()` 的路径未被 Widget 测试触发。
4. `lib/ui/main_page/main_page.dart`（**2 行，修改文件**）：`115-116`
   - **根因**：`appBootProvider` 从未就绪转为 `AppBootReady` 时触发 `_maybeStartUpdates()` 的 `ref.listen` 分支未覆盖。
5. `lib/ui/main_page/update_topbar.dart`（**1 行**）：`253`
   - **根因**：`_readyLabel` 中 `UpdateInstallAction.revealZip` 分支未测。

#### 类别 C：Riverpod Provider 默认工厂体与 Controller 边缘分支（5 个新增文件，16 行，占比 10%）

1. `lib/state/update/update_dependency_providers.dart`（**6 行**）：`14, 19, 24, 29-31`
   - **根因**：所有 `update_controller_test.dart` / `update_ui_test.dart` 用例均 override 了这几个依赖 Provider，导致 `updateTrustedKeysProvider`、`updateClockProvider`、`updateSessionBarrierProvider`、`updateInstalledProvider` 的默认工厂体从未在测试中被直接求值一次。
2. `lib/state/update/update_controller_download_finalize.dart`（**4 行**）：`23, 107-109`
   - **根因**：下载校验通过后 `detectInstallForm` 返回不支持形态时进入 `_emitUnsupportedReady` 的兜底分支未覆盖。
3. `lib/state/update/update_controller_check.dart`（**2 行**）：`97-98`
   - **根因**：自动检查 `Timer` 触发回调未覆盖（需要 `fakeAsync` 或短延迟时钟验证）。
4. `lib/state/update/update_controller_download.dart`（**2 行**）：`136-137`
   - **根因**：`_applyDownloadResult` 收到 `DownloadStatus.cancelled` 返回值后的清理路径未覆盖。
5. `lib/state/update/update_controller_install_support.dart`（**2 行**）：`64-65`
   - **根因**：私有类 `_DownloadEpoch` 仅用于对比 epoch 整数值，定义了未被引用的 `hashCode`（第 64-65 行）。

#### 类别 D：领域层 `lib/update/**` 与 `lib/settings/**` 零散分支及未调用 getter（13 个新增文件，25 行，占比 16%）

| 文件 | 未覆盖行 | 说明 |
| :--- | :--- | :--- |
| `lib/update/update_fetcher.dart` | `30, 32, 47, 49` | `fetchText` 异常路径与 `fetchBytes` 格式/超时异常映射 |
| `lib/update/update_asset.dart` | `80-81, 162` | `UpdateAssetKey.toString()` 与 `expectedAssetName` 非法 key 防御抛错 |
| `lib/update/update_selection.dart` | `56-57, 264` | `UpdateSelection.canDownload` getter 与 `_candidateFromProof` `FormatException` 捕获 |
| `lib/update/update_cancel_token.dart` | `26, 52` | 已取消 token 调用 `onCancel` 与 `cancellableStream` 订阅时已取消早退 |
| `lib/update/update_checker.dart` | `88, 147` | `latestStableTag` 不在 `maxCandidates` 前 N 个窗口内时追加；manifest `FormatException` |
| `lib/update/update_downloader.dart` | `55, 58` | 已有 `.part` 大于预期字节或读长度异常时清理 `.part` |
| `lib/update/update_downloader_transfer.dart` | `30, 101` | HTTP 请求构造超时分支与写入校验失败分支 |
| `lib/update/update_errors.dart` | `23, 25` | `UpdateException.toString()` 无 `detail` 与有 `detail` 两个分支 |
| `lib/update/update_manifest_parser.dart` | `197, 218` | 签名非 ASCII 字节捕获与公钥 base64 解码 `FormatException` |
| `lib/update/update_manifest.dart` | `33` | `UpdateManifest.prerelease` 转发 getter 未被调用 |
| `lib/update/update_ui_state.dart` | `66` | `UpdateOffer.hasUpdate` getter 未被调用 |
| `lib/update/update_version.dart` | `41` | `ReleaseVersion.tag` 在非预发布版本（`vX.Y.Z`）分支未测 |
| `lib/settings/app_settings_update.dart` | `21` | `updateSkippedTag = null` / `''` 时清除持久化键分支未测 |

#### 类别 E：`ContestManager` 新增保存屏障方法未测（1 个修改文件，6 行，占比 4%）

- `lib/contest_run/new/contest_manager.dart`（**6 行**）：`334, 337-338, 340, 345-346`
  - **根因**：本 PR 新增的 `stopForUpdateInstall({Duration timeout})`（停止运行中竞赛并等待 `_pendingCompletion` 落盘，超时或异常返回 `false`）在 `test/contest_run/` 下没有任何直接单元测试。

### 2.3 门禁刚性约束与伴随发现

1. **禁止放宽门禁或掩盖文件**：[ratchet_guard.dart](../../tool/ci/lib/src/static/ratchet_guard.dart) 强制校验相对基准分支 `origin/release/v0.5.0` 不得降低任何覆盖率阈值、不得把 `mode` 从 `enforce` 降级、也不得随意扩大排除列表。因此 154 行缺口只能通过“**补齐 Seam/单测 + 删除无调用冗余代码**”解决。
2. **安全扫描锁文件遗漏风险**：PR #175 新增了独立子包 `tool/update/`，虽已纳入 `analysis_options.yaml` 与 `.github/actions/run-static-analysis/action.yml`，但遗漏了 [security.yml](../../.github/workflows/security.yml) 中 `osv-scanner` 的 `--lockfile=tool/update/pubspec.lock`（因本 PR 指向 `release/v0.5.0`，`security.yml` 仅监听 `main`，合并入 `main` 后才会暴露）。
3. **下游二进制体积门禁尚未跑通**：PR #175 在 `pubspec.yaml` 中新增了 `crypto` 与 `cryptography` 依赖。待 `Static Analysis` 与 `Test & Coverage` 转绿后，首次触发的 `Compile (windows)` 和 `Compile (macos)` 会执行 `tool/ci/check_binary_size.py`（3% 体积增幅预算），推送修复后需重点关注其结果。

---

## 3. 针对 PR #175 的一次性修复方案（待在 `feat/in-app-update` 实施）

按以下 4 步一次性处理完后再推送，避免多轮排队：

### 步骤 1：补齐 `lib/platform/update/` 可测 Seam 与单测（清零 67 行缺口）

1. **`update_host_actions_native.dart`**：
   - 参照 [exit_port_native.dart](../../lib/platform/exit/exit_port_native.dart) 的 `ExitProcessPorts` 模式，将 `_requestWindowClose` 中的 `resolveCurrentAppWindow` 与 `exit` 提取为可注入字段（默认仍指向生产实现），使测试可安全验证“有窗口时 `window.close()`、无窗口时调用 `exitProcess(0)`”。
   - 补充测试用临时文件/轻量系统命令（如 `dart --version` 或测试内临时可执行脚本），覆盖默认 `_runProcess`、`_startDetached`（成功与不可执行文件失败分支）以及 `_copyFile`（成功与源文件不存在失败分支）。
2. **`update_platform_native.dart`**：
   - 为 `createUpdatePlatformServices` 增加可选命名参数（默认指向 `getApplicationSupportDirectory`、`Platform.resolvedExecutable`、`Platform.operatingSystem`、`Platform.environment`、`Process.run`、`Abi.current().toString()`），通过测试注入 fake 回调同时覆盖正常目录解析与 `getApplicationSupportDirectory` 抛异常回退 `Directory.systemTemp` 的两条路径。
3. **`io_update_transport.dart`**：
   - 利用已有的 `{HttpClient? client}` 参数，编写轻量 fake `HttpClient` / `HttpClientRequest` / `HttpClientResponse`（实现于 `test/platform/update_transport_test.dart`），完整覆盖：非 HTTPS / 空 host、`hop > 0` 非白名单 host、重定向 302 剥离 `Authorization` 头、超过 5 跳抛 `http`、`_wrap` 合并响应头，以及 `SocketException` / `HandshakeException` / `TimeoutException` / 通用异常映射。
4. **`io_update_file_store.dart`**：
   - 补齐 `_replaceFile` 回退分支（在 Windows 语义模拟或目标替换异常场景）和 `_IoSink.write` / `close` 异常转 `UpdateException(UpdateFailure.disk)` 的测试。

### 步骤 2：清理无调用冗余成员并补齐其余 87 行单测

1. **先剪枝无生产调用方的便捷成员**（减少无谓测试负担）：
   - 核查 `UpdateManifest.prerelease`、`UpdateOffer.hasUpdate`、`UpdateSelection.canDownload`、`UpdateAssetKey.toString`、`_DownloadEpoch.hashCode`：确实无业务或日志调用方且不需要对外暴露的直接删除，确需保留的补齐断言覆盖。
2. **补齐 `ContestManager.stopForUpdateInstall` 单测**（6 行）：
   - 在 `test/contest_run/` 新增测试覆盖：① `idle` 且无 pending 保存时返回 `true`；② 运行中调用时触发 `stopContest(reason: 'update_install')` 并等待保存完成返回 `true`；③ `_pendingCompletion` 超时或抛异常时返回 `false`。
3. **补齐 UI、State 与 Domain 剩余覆盖率**（81 行）：
   - `settings_update_section.dart`、`update_confirm_dialogs.dart`、`main_page_update_reactions.dart`、`main_page.dart`、`update_topbar.dart`：补全立即检查点击、各 `UpdateFailure` 状态文案、启动结果 SnackBar 展示与消费、`openInstaller` / `revealZip` / `training` 失败提示及 `AppBootReady` 转换监听；
   - `update_dependency_providers.dart`、`update_controller_*`、`app_settings_update.dart`、`lib/update/**`：补齐默认 Provider 求值测试、自动检查定时器（`fakeAsync`）、取消下载分支、不支持形态兜底与各防御异常分支。

### 步骤 3：补齐格式与安全扫描配置

1. 执行统一格式化：
   ```bash
   fvm dart format lib test tool
   ```
2. 在 [security.yml](../../.github/workflows/security.yml) 的 `osv-scanner` 命令参数及摘要 `lockfiles` 列表中补加 `tool/update/pubspec.lock`。

### 步骤 4：本地全量验收后再推送

推送 `feat/in-app-update` 前，在对应 worktree 本地依次运行并确认全部退出码为 `0`：

```bash
# 1. 格式与基础静态分析
fvm dart format --output=none --set-exit-if-changed lib test tool
fvm flutter analyze --fatal-infos --fatal-warnings
(cd tool/update && fvm dart pub get && fvm dart analyze --fatal-infos --fatal-warnings && fvm dart test)

# 2. 高阶静态检查（含 Complexity、Ratchet、Public API）
(cd tool/ci && fvm dart run bin/static_checks.dart --repo ../.. --base-ref origin/release/v0.5.0)

# 3. 本地覆盖率核验：确认 New files == 100.0% 且 PR diff >= 95.0%
(cd tool/ci && fvm dart run bin/coverage.dart anchor --repo ../..)
fvm flutter test --coverage
(cd tool/ci && fvm dart run bin/coverage.dart report --repo ../.. --base-ref origin/release/v0.5.0)
rm -f test/.coverage_all_files_test.dart
```

（若本机为 macOS，可先对新增/变更单测跑局部 `flutter test --coverage` 并过滤核验新增文件达到 100%，再推送交由 CI 容器执行 Linux 全量回归；推送后重点观察 `Compile (windows / macos)` 的二进制体积门禁表现。）
