# macOS 桌面端仅支持 Apple Silicon（arm64）技术方案

> **状态**：方案已落盘（待代码实施，未修改代码）
>
> **日期**：2026-12-17
>
> **目标分支与基线**：`release/v0.5.0`（基于 `origin/release/v0.5.0` 当前提交 `41fcccf`）
>
> **核心决策**：采用 **方案 B**——macOS 桌面端移除 `x86_64` 切片、仅支持 Apple Silicon（`arm64`），产物采用显式架构后缀命名 `ssb_runner-<version>+<build>-macos-arm64.dmg`
>
> **关联文档**：[桌面端应用内升级复核 · v0.5.0](../research/in-app-update-v0.5.0.md) · [桌面端应用内升级设计](./in-app-update.md) · [CI macOS Runner 队列降载技术方案](./ci_macos_queue_reduction_design.md) · [Web 静态部署设计](./web_static_deployment_design.md)

---

## 0. 结论摘要与变更矩阵

### 0.1 背景与动机

1. **Web 兜底已就位**：仓库已落地 Web（Chromium）静态部署目标（见 [Web 静态部署设计](./web_static_deployment_design.md)），可在桌面端 Chrome / Edge 100+ 上完整承载训练与比赛模拟能力，覆盖包括 Intel Mac 在内的非目标桌面硬件。
2. **历史 `x86_64` 切片长期处于“未启动验证的胖二进制负担”**：
   - 如 [README.md](../../README.md) 与 [scoring-and-scope.md](../features/scoring-and-scope.md) 所述，macOS 桌面版对 Intel 一直仅为“尽力支持”，发布流水线只包含 `arm64` 切片验证（`lipo` 检查），从未在 Intel 真机或 Intel CI runner 上实际启动过。
   - 同时，[ci_pr163_macos_recovery_and_share_test_design.md](./ci_pr163_macos_recovery_and_share_test_design.md) 也记录了 GitHub `macos-15-intel` 曾出现无日志假死至超时的历史教训，且 Intel runner 将随 macOS 15 一并于 2027 年底退场。
3. **单架构（`arm64`）收益**：
   - **体积极大缩减**：实测本地 Release `.app` 内 9 个双切片 Mach-O 二进制合计约 **64.5 MB**（64,492,368 字节），裁掉 `x86_64` 后未压缩 `.app` 预计减少 **~31–32 MB**，`.dmg` 预计减少 **~10–15 MB**。
   - **构建提速**：AOT `gen_snapshot`、Dart Native Hooks（`sqlite3`、`flutter_soloud`、`cnativeapi`、`objective_c`）以及 Swift / SwiftPM 编译均由双架构降为单架构。
   - **消除假性兼容风险**：不再分发未经运行时验证的 `x86_64` 代码切片，通过 **方案 B** 的 `-macos-arm64.dmg` 命名让 Intel Mac 用户在 Releases 页面一眼识别并转向 Web 版。

### 0.2 兼容性窗口结论

`main` 分支以及历史版本（`v0.3.0`、`v0.4.0-alpha01..03`）均不包含应用内更新模块（`lib/update/`），历史上也从未随 Release 发布过签名清单 `update-manifest.json`。因此，**当前线上不存在任何已安装的旧客户端强依赖 `arch: "universal"` 清单条目**，在 `v0.5.0` 正式发版前一次性切换为 `arm64` + `-macos-arm64.dmg` 无历史包袱。

### 0.3 变更模块总览表

| 模块 | 改造目标 | 涉及核心文件 |
| --- | --- | --- |
| **模块一：构建层（Xcode / Flutter / SwiftPM）** | 锁定 `ARCHS = arm64` 与 `EXCLUDED_ARCHS = x86_64` | [macos/Runner.xcodeproj/project.pbxproj](../../macos/Runner.xcodeproj/project.pbxproj) |
| **模块二：产物命名与打包契约（方案 B）** | 输出 `ssb_runner-<ver>+<build>-macos-arm64.dmg` 并纳入 L0 契约 | [release.yml](../../.github/workflows/release.yml)、[dry_run_packaging.dart](../../tool/packaging/dry_run/bin/dry_run_packaging.dart)、[packaging_contract.dart](../../tool/packaging/packaging_contract.dart)、[packaging_contract_test.dart](../../test/packaging/packaging_contract_test.dart) |
| **模块三：CI 架构门禁与基线** | 将 universal 校验反转为仅 `arm64` 校验，前移到 PR 阶段，并刷新体积基线 | `.github/scripts/verify-macos-arm64.sh`（替换 [verify-macos-universal.sh](../../.github/scripts/verify-macos-universal.sh)）、[ci.yml](../../.github/workflows/ci.yml)、[release.yml](../../.github/workflows/release.yml)、[binary_size_baseline.json](../../tool/ci/binary_size_baseline.json) |
| **模块四：应用内更新与签名清单** | 更新模型与清单工具切换为 `arm64` / `-macos-arm64.dmg`，修复既有 `-macos-dmg` 拼写缺陷，补齐探测与单测 | [update_asset.dart](../../lib/update/update_asset.dart)、[update_asset_keys.dart](../../lib/update/update_asset_keys.dart)、[install_probe.dart](../../lib/platform/update/install_probe.dart)、[update_install_model.dart](../../lib/update/update_install_model.dart)、[manifest.dart](../../tool/update/lib/src/manifest.dart) 及对应测试 |
| **模块五：文档与发布说明** | 明确 macOS 桌面版仅支持 Apple Silicon，引导 Intel Mac 用户使用 Web 版 | [README.md](../../README.md)、[README.zh-CN.md](../../README.zh-CN.md)、[scoring-and-scope.md](../features/scoring-and-scope.md)、[scoring-and-scope.zh-CN.md](../features/scoring-and-scope.zh-CN.md)、[release-bump/SKILL.md](../../.agents/skills/release-bump/SKILL.md)、[in-app-update-v0.5.0.md](../research/in-app-update-v0.5.0.md) |

---

## 1. 现状实证与工具链机制核查

### 1.1 当前 `.app` Mach-O 切片实测

对本地 Release 构建产物 `build/macos/Build/Products/Release/SSB Runner.app` 执行 `lipo -info` 与 `stat -f "%z %N"` 实测结果如下（全 bundle `du -sh` 约 `67M`）：

| 二进制文件（`.app` 内部） | `lipo -info` 切片 | 当前字节数 | 占比说明 |
| --- | --- | ---: | --- |
| `Contents/Frameworks/FlutterMacOS.framework/Versions/A/FlutterMacOS` | `x86_64 arm64` | 30,217,168 | Flutter 引擎 |
| `Contents/Frameworks/App.framework/Versions/A/App` | `x86_64 arm64` | 20,516,496 | Dart AOT 快照 |
| `Contents/Frameworks/flutter_soloud_plugin.framework/Versions/A/flutter_soloud_plugin` | `x86_64 arm64` | 6,549,744 | SoLoud 音频引擎 |
| `Contents/Frameworks/sqlite3.framework/Versions/A/sqlite3` | `x86_64 arm64` | 3,356,992 | SQLite3 原生资产 |
| `Contents/Frameworks/cnativeapi.framework/Versions/A/cnativeapi` | `x86_64 arm64` | 2,257,312 | `nativeapi` / `window_manager` |
| `Contents/MacOS/SSB Runner` | `x86_64 arm64` | 1,012,048 | Runner 主可执行文件 |
| `Contents/Frameworks/objective_c.framework/Versions/A/objective_c` | `x86_64 arm64` | 366,912 | Dart `objective_c` 绑定 |
| `Contents/Frameworks/FlutterFramework_-35AC8DEE1728A85C_PackageProduct.framework/Versions/A/...` | `x86_64 arm64` | 109,792 | SwiftPM 桥接产物 |
| `Contents/Frameworks/flutter-soloud.framework/Versions/A/flutter-soloud` | `x86_64 arm64` | 105,904 | `flutter_soloud` 包装框架 |
| **Mach-O 合计（9 份双切片二进制）** | `x86_64 arm64` | **64,492,368** | **~61.5 MiB / 64.5 MB** |

裁掉 `x86_64` 切片后，上述 9 份二进制体积接近减半（预计减少 **~31–32 MB**），叠加压缩后 `.dmg` 预计减少 **~10–15 MB**。

### 1.2 Flutter 3.50.2 单架构串联实证

通过核查项目 `.fvmrc` 锁定的 Flutter `3.50.2` 工具链源码，确认仅在 Xcode 工程配置中设置 `ARCHS = arm64` 与 `EXCLUDED_ARCHS = x86_64` 即可驱动整条链路（包括 SwiftPM 插件与 Dart Native Hooks）产出纯 `arm64` 包：

1. **`build_macos.dart`（`packages/flutter_tools/lib/src/macos/build_macos.dart`，L248–L324）**：
   - `flutter build macos --release` 会先通过 `buildSettingsForBuildInfo` 读取 Xcode 项目的 `EXCLUDED_ARCHS`；
   - 若项目配置了 `EXCLUDED_ARCHS = x86_64`，`build_macos.dart` 会将其作为命令行参数 `EXCLUDED_ARCHS=x86_64` 显式传给 `xcodebuild`（注释中明确说明：这是为了修复 Swift Package Manager 不自动继承项目级 `EXCLUDED_ARCHS` 的问题）；
   - 同时 `binaryContainsX86Slice` 判定为 `false`，可避免未来 Xcode 27 发出关于 `x86_64` 切片的告警。
   - **为什么不用 `flutter config --enable-macos-arm64-only`**：该命令仅写入本机 `~/.flutter_settings`，不随 Git 仓库提交，在 GitHub Actions 托管 runner 或协作者环境中均不具备可复现性。
2. **`xcode_backend.dart`（`packages/flutter_tools/bin/xcode_backend.dart`，L667–L690）**：
   - `Run Script` 阶段将 Xcode 传入的 `ARCHS`（即 `arm64`）转为 `-dDarwinArchs=arm64` 传递给 `flutter assemble`。
3. **`targets/macos.dart`（`packages/flutter_tools/lib/src/build_system/targets/macos.dart`，L83–L87、L290–L355）**：
   - `UnpackMacOS` 读取 `environment.defines[kDarwinArchs]`（`'arm64'`），自动调用 `thinFramework`（内部执行 `lipo -extract arm64`）把 `FlutterMacOS.framework` 裁剪为单架构 `arm64`；
   - `CompileMacOSFramework` 按 `getCpuArchsFromEnv` 仅对 `arm64` 执行一次 `gen_snapshot` 并生成单切片 `App.framework`。
4. **`isolated/native_assets/targets.dart`（`packages/flutter_tools/lib/src/isolated/native_assets/targets.dart`，L133–L146）**：
   - Dart Build Hooks（`sqlite3`、`flutter_soloud`、`cnativeapi`、`objective_c`）同样从 `getCpuArchsFromEnv(environmentDefines)` 获取目标架构列表，因此也只会针对 `macOS arm64` 编译/链接一次。

### 1.3 `fastforge 0.6.12` + `flutter_app_packager 0.6.13` 命名实证

核查本地 pub cache 中与 CI 锁定的相同版本包源码：
- `unified_distributor 0.2.12`（`fastforge 0.6.12` 的核心依赖）在 `command_package.dart` 中支持 `--artifact-name` CLI 选项，并将其作为 `'artifact_name'` 传入 `MakeConfig`。
- `flutter_app_packager 0.6.13`（`lib/src/api/make_config.dart`）使用 **Mustache** 模板渲染产物文件名（`package:mustache_template/mustache.dart`），其内置默认模板为：
  ```text
  {{name}}{{#flavor}}-{{flavor}}{{/flavor}}-{{build_name}}{{#has_build_number}}+{{build_number}}{{/has_build_number}}{{#is_profile}}-{{build_mode}}{{/is_profile}}-{{platform}}{{#is_installer}}-setup{{/is_installer}}{{#ext}}.{{ext}}{{/ext}}
  ```
- 因此，通过 `--artifact-name`（在 `release.yml` 中）和 `arguments['artifact_name']`（在 `dry_run_packaging.dart` 中），即可在不改用自定义 maker 的前提下精确产出 `ssb_runner-<version>+<build>-macos-arm64.dmg`。

### 1.4 顺带发现的既有缺陷

`tool/update/lib/src/manifest.dart` 第 70 行当前将 macOS 资产后缀写为 `suffix: '-macos-dmg'`（连字符），而客户端 [lib/update/update_asset.dart](../../lib/update/update_asset.dart#L140) 为 `'-macos.dmg'`。若不修正，首次带 tag 发布执行 `generate_manifest.dart` 时 `stageReleaseArtifacts` 会因找不到 `-macos-dmg` 后缀文件而失败。本方案实施时需统一修正为 `'-macos-arm64.dmg'`。

---

## 2. 模块一：Xcode 与 Flutter 构建配置

### 2.1 修改 [macos/Runner.xcodeproj/project.pbxproj](../../macos/Runner.xcodeproj/project.pbxproj)

在 Project（`PBXProject "Runner"`）级别的三个 `XCBuildConfiguration` 块中统一加入 `ARCHS` 与 `EXCLUDED_ARCHS`：

- `Profile`（`338D0CE9231458BD00FA5F75`，约 L433–L483）
- `Debug`（`33CC10F92044A3C60003C045`，约 L511–L568）
- `Release`（`33CC10FA2044A3C60003C045`，约 L569–L619）

在各自 `buildSettings` 中追加：

```text
ARCHS = arm64;
EXCLUDED_ARCHS = x86_64;
```

设计说明：
1. **为何三个配置统一设置**：`Runner` 与 `RunnerTests` target 默认继承 Project 级 `buildSettings`。将 `Debug`、`Profile`、`Release` 统一锁定为 `arm64`，可以防止本机 `Debug` 构建依赖缓存与 `Release` / CI 行为不一致。若未来确实需要允许 Intel Mac 贡献者在本地跑 `flutter run -d macos`，再将 `Debug` 配置放开即可，当前不保留该例外。
2. **关于 `Debug` 的 `ONLY_ACTIVE_ARCH = YES`**：在 Apple Silicon 主机上 `ONLY_ACTIVE_ARCH = YES` 与 `ARCHS = arm64; EXCLUDED_ARCHS = x86_64;` 完全兼容。

### 2.2 [macos/Runner/Info.plist](../../macos/Runner/Info.plist) 无需修改

当 `.app` 主程序及全部 Framework 均仅包含 `arm64` 切片时，macOS LaunchServices 与 `dyld` 会在 Intel Mac 双击启动时由系统原生拒绝运行（提示此 Mac 不支持该应用），无需在 Swift 层编写额外的架构拦截代码，也不应添加已被 Apple 废弃的 `LSArchitecturePriority`。

---

## 3. 模块二：方案 B 产物命名（`-macos-arm64.dmg`）与打包契约

### 3.1 统一文件名规范

- 新文件名模板：`ssb_runner-<version>+<buildNumber>-macos-arm64.dmg`
- 示例：`ssb_runner-0.5.0+500001-macos-arm64.dmg`
- 与 Windows/Linux 产物的关系：Windows 与 Linux 仅支持 `x64`，保持既有命名；macOS 由于历史认知惯性（用户容易假定 Mac `.dmg` 为 Universal），通过显式 `-arm64` 后缀在 GitHub Releases 页面直接劝退 Intel 用户误下载，引导其使用 Web 版。

### 3.2 [.github/workflows/release.yml](../../.github/workflows/release.yml)（`package-macos`）

在 `Build & package` 步骤（约 L214–L218）为 `fastforge:main package` 传入 `--artifact-name`：

```yaml
      - name: Build & package
        run: >-
          dart pub global run fastforge:main package --platform=macos
          --targets=dmg
          --artifact-name='{{name}}-{{build_name}}{{#has_build_number}}+{{build_number}}{{/has_build_number}}-{{platform}}-arm64.{{ext}}'
          --build-dart-define CRASH_ISSUE_TOKEN=${{ secrets.CRASH_ISSUE_TOKEN }}
```

关键细节：
- Mustache 占位符使用 `{{...}}`，不含 `$` 前缀，**不会**被 GitHub Actions 的 `${{ ... }}` 表达式解析器误解析。
- 参数值必须使用单引号包裹，防止 Bash 对 `#`、空格或大括号做意外展开，同时满足 `actionlint` 校验。

### 3.3 [tool/packaging/dry_run/bin/dry_run_packaging.dart](../../tool/packaging/dry_run/bin/dry_run_packaging.dart)

L1–L3 干跑脚本直接调用 `FlutterAppPackager().package(...)`，必须与 `release.yml` 保持同一命名模板：

1. 在组装 `expected` 文件路径（约 L72–L77）时，对 `options.platform == 'macos'` 追加 `-arm64` 后缀，使其期望路径为：
   `'$name-$buildName$buildNumber-macos-arm64.dmg'`。
2. 在调用 `FlutterAppPackager().package(...)` 的参数 map（约 L90–L95）中，当 `options.platform == 'macos'` 时传入：
   ```dart
   'artifact_name':
       '{{name}}-{{build_name}}{{#has_build_number}}+{{build_number}}{{/has_build_number}}-{{platform}}-arm64.{{ext}}',
   ```

### 3.4 L0 打包契约防漂移（[packaging_contract.dart](../../tool/packaging/packaging_contract.dart) & [packaging_contract_test.dart](../../test/packaging/packaging_contract_test.dart)）

在 `packaging_contract.dart` 的 macOS 检查（`_checkMacos`）与相关测试中补充以下静态契约，确保配置、打包、干跑与更新清单四处不会漂移：

1. **Xcode 架构锁死校验**：读取 `macos/Runner.xcodeproj/project.pbxproj`，校验 `Release` 与 `Profile`（以及统一配置后的 `Debug`）均包含 `EXCLUDED_ARCHS = x86_64` 与 `ARCHS = arm64`，防止后续 Xcode 迁移脚本或手动修改将其冲掉。
2. **方案 B 产物命名一致性校验**：校验 `.github/workflows/release.yml` 中 `package-macos` 的 `fastforge` 命令包含 `--artifact-name=` 且模板含 `-arm64`（与 `dry_run_packaging.dart` 及 `tool/update/lib/src/manifest.dart` 的 `-macos-arm64.dmg` 保持一致）。
3. **脚本引用校验**：确认 `release.yml` 与 `ci.yml` 调用 `.github/scripts/verify-macos-arm64.sh` 且仓库不再残留旧脚本 `verify-macos-universal.sh`（可选在契约中显式断言）。

### 3.5 下游脚本兼容性确认

经核查，以下下游脚本与步骤均通过通配符或目录枚举获取 `.dmg`，**无需修改路径匹配逻辑**：
- [.github/scripts/smoke-test-macos.sh](../../.github/scripts/smoke-test-macos.sh)（L40：`find artifacts -name '*.dmg' -print -quit`）
- [.github/workflows/packaging.yml](../../.github/workflows/packaging.yml)（L281：`find build/packaging-dry-run/macos/dist -name '*.dmg'`）
- [.github/workflows/release.yml](../../.github/workflows/release.yml)（L433：`find artifacts -name '*.dmg'`）
- [.github/scripts/generate-checksums.sh](../../.github/scripts/generate-checksums.sh)（按 `release/` 目录实际文件自动生成与校验 `SHA256SUMS.txt`）

---

## 4. 模块三：CI 架构门禁与基线管理

### 4.1 架构验证脚本：新增 `.github/scripts/verify-macos-arm64.sh`（移除 `verify-macos-universal.sh`）

删除旧脚本 [.github/scripts/verify-macos-universal.sh](../../.github/scripts/verify-macos-universal.sh)，新建 `.github/scripts/verify-macos-arm64.sh`，并在原有检查主程序 + `Contents/Frameworks/*.framework` 的基础上，补全对 bundle 内所有 Mach-O 文件的扫描，防止第三方插件或 native assets 引入嵌套 `.dylib` 或隐藏 `x86_64` 切片：

- 核心校验逻辑要求：
  1. 定位 `build/macos/Build/Products/Release/*.app`；
  2. 检查主可执行文件 `Contents/MacOS/<executable>` 与 `Contents/Frameworks/*.framework` 二进制是否存在；
  3. 遍历 `.app` 内所有文件，使用 `file` 识别所有 Mach-O 二进制（覆盖主程序、framework 与任何嵌套 `.dylib`/工具二进制）；
  4. 对每个 Mach-O 二进制执行 `lipo -info "$bin"`：
     - **必须包含 `arm64`**；
     - **严禁包含 `x86_64`**（即应为 `Non-fat file: ... is architecture: arm64`）；
     - 任一二进制仍为 fat binary 或含 `x86_64` 切片时输出 `::error::` 并以非 0 退出。

### 4.2 工作流集成（[release.yml](../../.github/workflows/release.yml) & [ci.yml](../../.github/workflows/ci.yml)）

1. **[.github/workflows/release.yml](../../.github/workflows/release.yml)**（`package-macos`，约 L220–L223）：
   - 将步骤名称 `Verify universal slices (arm64 + x86_64)` 改为 `Verify arm64-only slices`；
   - 执行 `bash .github/scripts/verify-macos-arm64.sh`。
2. **[.github/workflows/ci.yml](../../.github/workflows/ci.yml)**（`compile-macos`，约 L528–L531）：
   - 在 `flutter build macos --release` 之后增加一步 `Verify arm64-only slices`，直接执行 `bash .github/scripts/verify-macos-arm64.sh`，并更新相应注释；
   - 这样 PR 阶段（而非等到打 tag 发布时）即可捕获意外重新引入 `x86_64` 切片的依赖或配置回退。
3. **Runner 标签**：`ci.yml`、`packaging.yml`、`release.yml` 均已使用 `runs-on: macos-latest`（GitHub 托管 Apple Silicon runner），无需变更。

### 4.3 体积与冷启动基线刷新

- **[tool/ci/binary_size_baseline.json](../../tool/ci/binary_size_baseline.json)**：当前仅包含 `"macos": 136895687`。由于 [check_binary_size.py](../../tool/ci/check_binary_size.py) 仅在体积增长 `> 3.0%` 时报错，移除 `x86_64` 导致 `.app` 缩水 ~31 MB 后不会立即打红门禁；但若不刷新基线，后续即使发生 +25 MB 的严重体积回退也不会触发告警。
  - **动作**：代码合入 `release/v0.5.0` 后，分别通过 `ci.yml` 与 `release.yml` 的 `workflow_dispatch`（勾选 `write_baselines: true`，`include_macos: true` / `platform: macos`）重新采样并提交更新后的 `binary_size_baseline.json`（含 `macos` `.app` 及 `dmg`）与 [cold_start_baseline.json](../../tool/ci/cold_start_baseline.json)。

---

## 5. 模块四：应用内更新系统与签名清单（v0.5.0）

为保证客户端运行期架构识别、安装形式判断、清单验签与 CI 发布打包严格对齐，需同步改造以下文件：

### 5.1 生产代码改造清单

1. **[lib/update/update_asset.dart](../../lib/update/update_asset.dart)**：
   - `UpdateArch` 枚举（L22–L38）：将 `universal('universal')` 替换为 `arm64('arm64')`；
   - `updateAssetRules`（L134–L141）：将 macOS 规则更新为：
     ```dart
     UpdateAssetRule(
       UpdateAssetKey(
         platform: UpdatePlatform.macos,
         arch: UpdateArch.arm64,
         kind: UpdateAssetKind.dmg,
       ),
       '-macos-arm64.dmg',
     ),
     ```
2. **[lib/update/update_asset_keys.dart](../../lib/update/update_asset_keys.dart)**（L33–L37）：
   - `macosDmgKey` 的 `arch` 从 `UpdateArch.universal` 改为 `UpdateArch.arm64`。
3. **[lib/platform/update/install_probe.dart](../../lib/platform/update/install_probe.dart)**（L38–L39）：
   - 当前 `archFromAbi(String abi)` 仅识别 `abi.endsWith('_x64')`，在 Apple Silicon Mac（`Abi.macosArm64` → `'macos_arm64'`）上会返回 `null`；
   - 改为同时识别 `_x64` 与 `_arm64`：
     ```dart
     UpdateArch? archFromAbi(String abi) {
       if (abi.endsWith('_x64')) return UpdateArch.x64;
       if (abi.endsWith('_arm64')) return UpdateArch.arm64;
       return null;
     }
     ```
4. **[lib/update/update_install_model.dart](../../lib/update/update_install_model.dart)**（L59–L67）：
   - 当前 `UpdatePlatform.macos => InstallForm.macosDmg` 无条件放行，未校验宿主架构；
   - 改为与 `_windowsForm`、`_linuxForm` 一致的架构门禁 `_macosForm(host)`：仅当 `host.arch == UpdateArch.arm64` 时返回 `InstallForm.macosDmg`，否则（如万一在 Rosetta `x64` 进程或未知架构下运行旧构建）返回 `InstallForm.unsupported`。
5. **[tool/update/lib/src/manifest.dart](../../tool/update/lib/src/manifest.dart)**（L66–L72）：
   - 将 `releaseAssetSpecs` 中的 macOS 条目更新为：
     ```dart
     ReleaseAssetSpec(
       platform: 'macos',
       arch: 'arm64',
       kind: 'dmg',
       suffix: '-macos-arm64.dmg',
       artifactGroup: 'ssb-runner-macos',
     ),
     ```
   - 同步修复原第 70 行 `'-macos-dmg'`（缺 `.` 导致与客户端及打包产物不匹配）的既有错误。

### 5.2 配套单元测试改造清单

按仓库覆盖率门禁（`preflight --pr` 对新增及修改代码覆盖率要求），需同步更新并补充以下测试：

1. **[test/update/update_version_manifest_test.dart](../../test/update/update_version_manifest_test.dart)**：
   - 更新 `UpdateArch.universal` → `UpdateArch.arm64`；
   - 更新测试清单 JSON 中 macOS 条目的 `'arch': 'arm64'` 与 `'name': 'ssb_runner-0.4.0+400003-macos-arm64.dmg'`。
2. **[test/update/update_download_install_test.dart](../../test/update/update_download_install_test.dart)**：
   - 更新 macOS manifest / install 测试中的 `arch: UpdateArch.arm64`；
   - 原第 894 行 `expect(archFromAbi('linux_arm64'), isNull)` 改为 `expect(archFromAbi('linux_arm64'), UpdateArch.arm64)`（并在 `detectInstallForm` 测试中验证 `linux/arm64` 仍返回 `InstallForm.unsupported`，因为 `_linuxForm` 明确要求 `host.arch == UpdateArch.x64`）；
   - 新增 `archFromAbi('macos_arm64') == UpdateArch.arm64`、`archFromAbi('macos_x64') == UpdateArch.x64` 以及 `detectInstallForm` 在 `macos/arm64`（返回 `InstallForm.macosDmg`）与 `macos/x64`（返回 `InstallForm.unsupported`）分支的覆盖。
3. **[test/platform/update_platform_native_test.dart](../../test/platform/update_platform_native_test.dart)**：
   - 为 macOS 用例传入确定性的 `abi: 'macos_arm64'` 断言 `resolved.profile.host.arch == UpdateArch.arm64`，避免在非 arm64 宿主机（如 CI Ubuntu x64 容器）上行为不一致。
4. **[test/state/update_controller_test.dart](../../test/state/update_controller_test.dart)** & **[test/ui/update_ui_test.dart](../../test/ui/update_ui_test.dart)**：
   - 更新硬编码的 `UpdateArch.universal` 引用并核对相关 fixture 资产名。
5. **[tool/update/test/manifest_test.dart](../../tool/update/test/manifest_test.dart)**：
   - 验证生成的清单 JSON 中 macOS 资产 `arch == 'arm64'` 且文件名以 `-macos-arm64.dmg` 结尾。

---

## 6. 模块五：文档、发布说明与用户引导（Web 兜底）

实施阶段需同步更新以下面向用户与发布流程的文档：

1. **[README.md](../../README.md) & [README.zh-CN.md](../../README.zh-CN.md)**：
   - 下载表平台列：`macOS universal` / `macOS 通用` → `macOS (Apple Silicon)` / `macOS（Apple Silicon）`；
   - `Packages` / `产物说明` 与 `Platform notes` / `平台说明`：移除“包含 Apple Silicon 和 Intel 的通用应用 / Intel 尽力支持”，明确写出 **macOS 桌面包（`-macos-arm64.dmg`）仅支持 Apple Silicon（M 系列芯片），Intel Mac 请直接使用浏览器访问 Web 版（桌面 Chrome / Edge 100+）**。
2. **[docs/features/scoring-and-scope.md](../features/scoring-and-scope.md) & [docs/features/scoring-and-scope.zh-CN.md](../features/scoring-and-scope.zh-CN.md)**：
   - 将“macOS Intel 支持为尽力支持”更新为“macOS 桌面端仅支持 Apple Silicon；Intel Mac 用户请使用 Web 版”。
3. **[.agents/skills/release-bump/SKILL.md](../../.agents/skills/release-bump/SKILL.md)**：
   - 更新 `Known Limitations` 与 `Platforms and Installation` 模板说明，要求发行说明中标注 macOS `.dmg` 为 Apple Silicon 专用（`-macos-arm64.dmg`）并附带 Intel Mac 使用 Web 版的引导。
4. **[docs/research/in-app-update-v0.5.0.md](../research/in-app-update-v0.5.0.md)**：
   - 补充说明该研究文档第 2.2 节示例清单为基于历史 `v0.4.0-alpha03` 的实验向量，实际自 `v0.5.0` 起 macOS 清单条目已变更为 `arch: "arm64"` 与 `-macos-arm64.dmg`。
5. **v0.5.0 发行说明（`docs/release/0.5.0-{zh,en}.md`，发版时编写）**：
   - 在 `Platforms and Installation` 与 `Known Limitations` 明确说明 macOS 桌面端已切换为仅支持 Apple Silicon，Intel Mac 请使用 Web 版。
6. **历史设计文档说明**：[ci_workflow_split_design.md](./ci_workflow_split_design.md) 为已落地阶段的设计归档，记录了拆分时引入 `verify-macos-universal.sh` 的背景，无需篡改其历史文本，只需在后续架构演进记录中引用本文档即可。

---

## 7. 实施步骤、验证清单与风险控制

### 7.1 推荐实施节奏

1. **阶段 A（面向 `release/v0.5.0` 的单一实施 PR）**：
   - 按模块一至模块五完成全部代码、脚本、工作流、契约、单测与用户文档修改，本地验证通过后提 PR 合入 `release/v0.5.0`。
2. **阶段 B（合入后基线刷新）**：
   - PR 合入 `release/v0.5.0` 后，通过 `workflow_dispatch` 触发 `CI`（`write_baselines: true, include_macos: true`）与 `Release`（`write_baselines: true, platform: macos`），取回更新后的基线文件通过小 PR 提交，使新的单架构体积基线与冷启动基线立即生效。

### 7.2 端到端验证清单

| 验证层次 | 执行命令 / 触发方式 | 通过标准 |
| --- | --- | --- |
| **本地单架构编译与切片核验**（Apple Silicon Mac） | `fvm flutter clean && fvm flutter build macos --release && bash .github/scripts/verify-macos-arm64.sh` | 退出码为 `0`；`.app` 内全部 Mach-O 文件仅含 `arm64`、无任何 `x86_64`；记录 `.app` 体积下降值 |
| **L0 打包契约** | `fvm dart run tool/packaging/validate_packaging.dart` | 输出 `packaging contract: OK` 并退出 `0` |
| **L1–L3 macOS DMG 干跑** | `cd tool/packaging/dry_run && fvm dart pub get && fvm dart run bin/dry_run_packaging.dart --platform=macos` | 成功生成 `ssb_runner-<ver>-macos-arm64.dmg` 并通过产物命名校验 |
| **更新工具包测试** | `cd tool/update && fvm dart pub get && fvm dart test` | 全部用例通过，确认清单输出 `arch: "arm64"` 与 `-macos-arm64.dmg` |
| **本地代码预检** | `preflight --fast` 与 `preflight --pr --base-ref origin/release/v0.5.0` | 格式、静态分析（含 `--fatal-infos`）、架构检查及新增/改动行覆盖率全部达标 |
| **PR CI 验证** | GitHub Actions `CI` & `Packaging Verification` | `Compile (macos)` 编译并运行 `verify-macos-arm64.sh` 通过；`Validate packaging (macos)` 干跑生成 `-macos-arm64.dmg` 通过 |
| **发布全链路演练** | 手动触发 `release.yml`（`platform: macos`） | `package-macos` 产包文件名、校验通过、`smoke-test-macos` 窗口关闭与冷启动通过 |

### 7.3 风险与缓解

| 风险 | 影响 | 缓解措施 |
| --- | --- | --- |
| 第三方插件或预编译 `.xcframework` 携带 `x86_64` 且未受 `EXCLUDED_ARCHS` 约束 | 包体重新膨胀或 `verify-macos-arm64.sh` 报错 | 在 `ci.yml` 的 `compile-macos` 与 `release.yml` 的 `package-macos` 双重运行 `verify-macos-arm64.sh`，并在脚本中遍历 `.app` 下所有 Mach-O 文件（含嵌套 `.dylib`） |
| `release.yml` 与 `dry_run_packaging.dart` / `manifest.dart` 的 Mustache 命名模板漂移 | 打 tag 发布阶段 `stageReleaseArtifacts` 失败 | 在 `packaging_contract.dart` 的 L0 检查中静态绑定四处命名契约，PR 秒级拦截 |
| 未及时刷新 `binary_size_baseline.json` | 砍掉 ~31 MB 后基线偏大，后续 3% 体积回归门禁短期失效 | 合入后立即使用 `workflow_dispatch`（`write_baselines: true`）回写新基线 |
| Intel Mac 开发者无法再本地运行 `flutter run -d macos` | 本机桌面调试受限 | 开发者可通过 Web 版（`flutter run -d chrome`）或测试套件验证逻辑；桌面端真机调试与构建统一在 Apple Silicon Mac / `macos-latest` CI 进行 |
