# CI 测试覆盖率与高严格度代码静态分析技术方案

> 状态：Phase 1–4 已实施，三维覆盖率门禁已启用（[#109](https://github.com/SSBContestRunner/ssb_runner/pull/109)）。
> 分支：`docs/ci-coverage-and-static-analysis-design`（基于本地 `main@35de06d`）
> 日期：2026-12-11
> 费用约束：100% 免费开源方案（无商业工具与付费 SaaS；仓库 `SSBContestRunner/ssb_runner` 为 Public 仓库）
> 关联文档：[analyzer_infos_cleanup.md](./analyzer_infos_cleanup.md)、[test_coverage_audit.md](./test_coverage_audit.md)、[ci_linux_deps_zero_apt_design.md](./ci_linux_deps_zero_apt_design.md)、[ci_macos_queue_reduction_design.md](./ci_macos_queue_reduction_design.md)
> 适用范围：[`analysis_options.yaml`](../../analysis_options.yaml)、[`pubspec.yaml`](../../pubspec.yaml)、[`tool/packaging/dry_run/analysis_options.yaml`](../../tool/packaging/dry_run/analysis_options.yaml)、[`tool/web/builder/analysis_options.yaml`](../../tool/web/builder/analysis_options.yaml)、`tool/ci/`（新增独立工具包）、[`.github/workflows/ci.yml`](../../.github/workflows/ci.yml)、[`.github/docker/ci-linux.Dockerfile`](../../.github/docker/ci-linux.Dockerfile)、[`.github/workflows/ci-linux-image.yml`](../../.github/workflows/ci-linux-image.yml)、[`deploy/cloudflare/`](../../deploy/cloudflare/package.json)、[`.gitignore`](../../.gitignore)

---

## 0. 结论摘要

| # | 议题 | 已确认决策 |
|---|---|---|
| 1 | 静态分析工具链 | **100% 免费开源 4 层防线**：Dart 3.14 内置三项类型严格开关（`strict-casts` / `strict-inference` / `strict-raw-types`）+ `very_good_analysis` + `dart format`（80 字符行宽）+ `bloc_lint` + 独立纯 Dart 工具包 `tool/ci/`（基于 `package:analyzer` 实现架构边界、循环依赖、圈复杂度、孤立文件与 `ignore` 审计）+ `actionlint` / `Biome` / `Ruff`。不引入商业 DCM。 |
| 2 | 代码格式规范 | `dart format` 固定 `page_width: 80`（Dart 官方默认），作为 CI 硬门禁；关闭与 Dart 3.7+/3.14 tall-style 格式化器冲突的 `require_trailing_commas`，并关闭 `lines_longer_than_80_chars` 与 `public_member_api_docs`。 |
| 3 | 覆盖率统计口径 | 通过 CI 临时生成的全量导入锚点消除 `flutter test --coverage` 忽略 0% 未加载文件的“虚高陷阱”；精准剔除生成代码（`*.g.dart`、`lib/l10n/generated/**`）及 VM 不可达的 26 个 `*_web.dart` 条件导入文件。 |
| 4 | 覆盖率门禁策略 | **三维组合门禁**（配置化管理）：**① PR 增量 Diff 覆盖率 ≥ 75% → 80%**（核心硬门禁）+ **② 核心目录分层底线**（只升不降）+ **③ 全局覆盖率棘轮防回退**。Phase 1 先以观测模式跑通并摸清最新真实基线，Phase 4 正式开启硬拦截。 |
| 5 | 覆盖率展示与外部集成 | **GitHub 原生做门禁**（`$GITHUB_STEP_SUMMARY` + 原地更新 PR Comment + Files Changed 行内注解 + `genhtml` HTML Artifact），**叠加免费接入 Codecov 开源版**用于长期趋势图与 README 徽章（`fail_ci_if_error: false`，永不阻断 CI）。 |
| 6 | CI 架构与容器约束 | 将 `Analyze & Test` 拆分为并行的 `static-analysis`（`ubuntu-latest` 极速跑完）与 `test-and-coverage`（复用 `ghcr.io/ssbcontestrunner/ci-linux:22.04`）。仅在周更镜像 [`ci-linux.Dockerfile`](../../.github/docker/ci-linux.Dockerfile) 中预装 `lcov`，继续严守业务 CI 零 `apt-get` 与 `merge_group` 兼容约束。 |
| 7 | 本次落盘边界 | 本文档仅固化最终架构决策与实施规范，**不修改任何代码、工作流或配置文件**。 |

---

## 1. 现状诊断与核心问题

基于当前仓库实测（Flutter `3.50.2` / Dart `3.14.2`，见 [`.fvmrc`](../../.fvmrc)）：

### 1.1 代码库规模与多语言边界

| 资产类别 | 现状统计 | 说明 |
|---|---|---|
| 应用源码（`lib/`） | 236 个 `.dart` 文件（非生成代码 ~36.7k 行） | 含 `flutter_bloc` 183 处引用；含 26 个 `*_web.dart` 条件导入实现 |
| 测试代码（`test/`） | 62 个 `.dart` 文件（无 `integration_test/`） | 较 2026-10-31 审计时的 25 个文件大幅增长 |
| 根工具与独立子包（`tool/`） | 6 个根工具文件 + 2 个独立 Dart 子包 | [`tool/packaging/dry_run`](../../tool/packaging/dry_run/pubspec.yaml)、[`tool/web/builder`](../../tool/web/builder/pubspec.yaml) 各自维护独立 `pubspec.yaml` 与 `analysis_options.yaml` |
| 生成代码 | 3 处 | [`lib/db/app_database.g.dart`](../../lib/db/app_database.g.dart)、[`lib/dxcc/generated/prefix_data.g.dart`](../../lib/dxcc/generated/prefix_data.g.dart)、`lib/l10n/generated/**`（gitignored） |
| 非 Dart 资产 | Workers TS、Python、原生 C++/Swift、CI YAML | [`deploy/cloudflare/`](../../deploy/cloudflare/package.json)（已开 `tsc --noEmit` + `strict` + `noUncheckedIndexedAccess`）、`tool/*.py`（3 个脚本）、Windows `/W4 /WX`、Linux `-Wall -Werror`、1096 行 [`ci.yml`](../../.github/workflows/ci.yml) |

### 1.2 静态分析现状的 5 个核心短板

1. **规则集过于宽松**：根 [`analysis_options.yaml`](../../analysis_options.yaml) 仅包含 `package:flutter_lints/flutter.yaml`（~70 条基础规则）。尽管 [`analyzer_infos_cleanup.md`](./analyzer_infos_cleanup.md) 已将 CI 收紧为 `--fatal-infos`，但规则池本身深度不足，未覆盖异步安全、资源泄漏、隐式 `dynamic`、状态管理规范等高危缺陷类。
2. **类型系统严格模式全关**：`strict-casts`、`strict-inference`、`strict-raw-types` 均未启用，JSON 解码、泛型集合、未标类型参数的 `Future`/`Stream`/`Completer` 仍可静默退化为 `dynamic`。
3. **缺少格式门禁**：实测 `dart format --output=none --set-exit-if-changed lib test tool` 在 335 个文件中检出 **62 个格式漂移文件**。
4. **`// ignore` 缺少治理与防退化机制**：全仓存在 71 处 `// ignore` 指令，其中 **55 处为 `depend_on_referenced_packages`**（`shared_preferences_platform_interface` 38 处、`shared_preferences` 17 处），且未开启 `unnecessary_ignores` 与 `document_ignores`，导致过期或无原因的抑制指令可长期残留。
5. **跨子包与多语言校验割裂**：`tool/packaging/dry_run` 与 `tool/web/builder` 各自复制了一份基础配置；`deploy/cloudflare` 缺少 linter；1096 行 [`ci.yml`](../../.github/workflows/ci.yml) 缺少 `actionlint` 静态校验；`lib/` 缺少架构分层依赖边界与循环依赖检查。

### 1.3 测试覆盖率现状的 4 个核心短板

1. **CI 无覆盖率采集与反馈**：[`ci.yml`](../../.github/workflows/ci.yml) 的 `analyze` job 仅执行 `flutter test`，PR 评审无法看到覆盖率变化与新增代码漏测位置。
2. **`lcov` 虚高陷阱**：`flutter test --coverage` 只对被至少一个测试 `import` 过的库插桩；未被任何测试加载的文件完全不出现在 `lcov.info` 中（[`test_coverage_audit.md`](./test_coverage_audit.md) 曾实测“已插桩 62.3% vs 真实含 0% 文件约 46%”的巨大落差）。
3. **跨平台条件导入未分口径**：项目有 26 个 `*_web.dart` 文件（分布在 `lib/platform/**/*_web.dart`、`lib/audio/mp3_to_pcm_web.dart`、`lib/ui/main_page/*_web.dart`），在 Dart VM 下根本不会被编译和执行，必须与 VM 覆盖率分母明确解耦。
4. **容器工具缺口**：预构建容器 `ghcr.io/ssbcontestrunner/ci-linux:22.04`（[`.github/docker/ci-linux.Dockerfile`](../../.github/docker/ci-linux.Dockerfile)）未预装 `lcov`，直接用外部 action 在业务 CI 中 `apt-get install lcov` 会破坏既有“零运行期 `apt-get`”约束。

---

## 2. 高严格度代码静态分析方案（4 层免费防线）

设计目标：在不引入任何付费工具的前提下，让静态分析从“基础风格提示”升级为**“类型安全 + 并发/资源防泄漏 + 框架约束 + 架构治理”**的完整工程防线。

### 2.1 第 1 层：Dart 类型系统严格模式

在根 [`analysis_options.yaml`](../../analysis_options.yaml) 及所有独立 Dart 子包中启用全部 3 项语言严格开关：

```yaml
analyzer:
  language:
    strict-casts: true
    strict-inference: true
    strict-raw-types: true
```

| 开关 | 拦截的典型缺陷 |
|---|---|
| `strict-casts` | 禁止 `dynamic` 隐式向下转型（常见于 `jsonDecode`、MethodChannel/platform map 返回值、未泛型化 mock） |
| `strict-inference` | 禁止泛型/集合推断失败静默退化为 `dynamic`（如 `[]`、`{}`、`Completer()`、无参 `StreamController()`） |
| `strict-raw-types` | 禁止裸写泛型类（如 `List`、`Map`、`Future`、`Bloc` 必须补全类型参数） |

### 2.2 第 2 层：`very_good_analysis` 底座 + 高危 `error` 提级

1. **底座替换**：以开源的 **`very_good_analysis`**（pub.dev 最新兼容 Dart 3.14 的 `11.x` 系列）替换 `flutter_lints`，覆盖 180+ 条经过大规模生产验证的 Effective Dart 与 Flutter 规则。
2. **高危缺陷提级为 `error`**：虽然 CI 已开启 `--fatal-infos --fatal-warnings`，但将以下高危规则在 `analyzer.errors` 中显式提升为 `error`，可确保在本地 IDE 中直接标红阻断而非弱提示：
   - **异步与并发高危**：
     - `unawaited_futures: error`
     - `discarded_futures: error`
     - `avoid_void_async: error`
     - `use_build_context_synchronously: error`
   - **资源与流生命周期（音频、状态机、Stream 密集场景重点保护）**：
     - `cancel_subscriptions: error`
     - `close_sinks: error`
   - **类型与运行时正确性**：
     - `avoid_dynamic_calls: error`
     - `body_might_complete_normally_nullable: error`
     - `invalid_annotation_target: error`
     - `only_throw_errors: error`
     - `literal_only_boolean_expressions: error`
     - `no_adjacent_strings_in_list: error`
   - **死代码与防逃逸**：
     - `dead_code: error`
     - `unused_import: error`
     - `unused_local_variable: error`
     - `unused_element: warning`
     - `unnecessary_ignores: error`（过期 ignore 立刻报错，杜绝历史 ignore 堆积）
     - `document_ignores: warning`（强制每一条 `// ignore:` 必须附带文字原因说明）
3. **针对本项目的规则取舍清单（严格但零无意义噪声）**：

| 规则 / 配置 | 决策 | 原因 |
|---|---|---|
| `formatter.page_width` | 显式锁定 `80` | 已确认采用 Dart 官方默认 80 字符行宽，与所有 Dart 工具链默认行为一致 |
| `require_trailing_commas` | **关闭（`false`）** | Dart 3.7+（本项目为 3.14）采用 tall-style formatter，由格式化器自动维护尾逗号；开启该 lint 会与 `dart format` 产生规则打架 |
| `lines_longer_than_80_chars` | **关闭（`false`）** | 代码换行由 `dart format`（`page_width: 80`）统一保障；关闭该 lint 可避免长注释、URL、测试描述文本反复误报 |
| `public_member_api_docs` | **关闭（`false`）** | 本项目是私有发布（`publish_to: 'none'`）的终端应用而非 pub.dev SDK，强开会产生数千条低信息量样板文档注释 |
| `depend_on_referenced_packages` | **保持开启（清零 55 处 ignore）** | 将测试直接引用的 `shared_preferences_platform_interface` 等规范补入 `dev_dependencies`，一次性消除 55 处历史 ignore |
| `analyzer.exclude` | 排除生成代码与独立子包 | 保留现有平台目录与独立子包排除，补充 `lib/db/*.g.dart`、`lib/dxcc/generated/**`、`lib/l10n/generated/**`、`tool/ci/**`；同时在 [`tool/generate_prefix_data.dart`](../../tool/generate_prefix_data.dart) 生成头中补加 `// ignore_for_file: type=lint` |

### 2.3 第 3 层：代码格式门禁 + `bloc_lint` + 自研纯 Dart 免费工具包 `tool/ci/`

#### (1) 代码格式硬门禁
- CI 运行：`dart format --output=none --set-exit-if-changed lib test tool`（独立子包 `tool/packaging/dry_run`、`tool/web/builder`、`tool/ci` 均纳入检查）。

#### (2) `flutter_bloc` 专项分析（`bloc_lint` + `bloc_tools`）
- 在 `dev_dependencies` 中引入官方开源的 `bloc_lint`，在 CI 中激活 `bloc_tools` 并执行 `bloc lint .`（或按配置接入推荐规则集）。
- 重点约束：禁止 Bloc/Cubit 暴露公共可变字段、禁止 Bloc 层直接依赖 Flutter UI / `BuildContext`、规范事件/状态及 `BlocProvider` 使用方式。

#### (3) 独立纯 Dart 质量工具包 `tool/ci/`（免费替代 DCM 核心能力）
沿用 [`tool/web/builder/`](../../tool/web/builder/pubspec.yaml) 的成熟隔离模式，新建独立纯 Dart 包 `tool/ci/`（仅依赖开源 `analyzer`、`yaml`、`glob`、`path`）：
- **为何必须独立建包**：避免 `dart run` 触发根包的 Native Assets Build Hooks（`cnativeapi` / `sqlite3` / `flutter_soloud`），确保在轻量 `ubuntu-latest` Runner 上无需 GTK3/X11 秒级运行，且不污染主应用依赖树。
- **内置 5 项高阶静态检查**：

| # | 检查项 | 实现原理（纯开源） | 门禁口径 |
|---|---|---|---|
| 1 | **架构分层依赖边界** | 解析 `lib/` 内所有 `import` / `export` URI，按预设分层矩阵校验方向 | **硬门禁**：<br>• 领域内核层（`contest_run`、`contest_type`、`state_machine`、`training`、`dxcc`）禁止依赖 `lib/ui/**`、`package:material_ui`、`package:flutter/widgets.dart`<br>• 非 `lib/platform/**` 禁止直接导入 `package:web`、`dart:js_interop` 或桌面窗口原生插件<br>• `lib/` 生产代码禁止 `print()` / `debugPrint()`（统一走 `AppLogger`） |
| 2 | **模块循环依赖检测** | 构建 `lib/` 内部 import 有向图，运行 Tarjan 强连通分量检测环 | **硬门禁**：禁止新增跨目录循环依赖；若存量存在历史环，写入受控白名单且只减不增 |
| 3 | **圈复杂度与函数体量护栏** | 基于 `package:analyzer` AST 遍历函数/方法体，统计圈复杂度（CC）、最大嵌套深度、函数有效行数 | **增量强门禁 + 存量防劣化**：<br>• PR 新增或修改函数必须满足：`CC ≤ 15`、`嵌套深度 ≤ 4`、`有效行数 ≤ 80`（可按文件/函数通过带原因注释的局部豁免标记处理极端状态机表驱动方法）<br>• 存量超标函数不阻断合并，但不得继续升高 |
| 4 | **孤立死文件检测** | 从 `lib/main.dart`、条件导入分支及 `test/` 入口构建可达文件图，反查未被引用的 `.dart` 文件 | **硬门禁**：检出既不被生产入口引用也不被测试引用的孤立死文件（排除显式声明的入口清单） |
| 5 | **敏感 `ignore` 审计** | 扫描 `lib/`、`test/`、`tool/` 注释节点 | **硬门禁**：<br>• 禁止非生成文件出现 `// ignore_for_file: type=lint`<br>• 对高危规则（`unawaited_futures`、`cancel_subscriptions`、`close_sinks`、`avoid_dynamic_calls`）的局部 ignore 必须带明确原因且在 PR Summary 中高亮公示 |

### 2.4 第 4 层：独立子包与非 Dart 资产统一纳管

| 资产范围 | 免费检查工具 | 执行方式 |
|---|---|---|
| `tool/packaging/dry_run`、`tool/web/builder`、`tool/ci` | `very_good_analysis` + 相同 `strict-*` + `dart format` | 在各自目录执行 `dart analyze --fatal-infos --fatal-warnings` 与格式检查 |
| `deploy/cloudflare`（Cloudflare Workers TS） | 现有 `tsc --noEmit` + 新增 **Biome**（`biome ci`） | 一次校验 TypeScript lint + 格式，零多插件配置，毫秒级完成 |
| `.github/workflows/*.yml` | **`actionlint`**（内置 `shellcheck`） | 校验 1096 行 [`ci.yml`](../../.github/workflows/ci.yml) 等工作流的表达式、输入输出引用、权限与内嵌 Shell 脚本 |
| `tool/*.py`（字体裁剪、呼号生成、音频转码） | **`ruff check`** + **`ruff format --check`** | 毫秒级检查 Python 静态错误与格式 |
| 原生 C++ / Swift（`windows/`、`linux/`、`macos/`） | 维持现有编译器严控门禁 | Windows 已有 `/W4 /WX`、Linux 已有 `-Wall -Werror`，继续在 `compile-*` 中强制把关 |

---

## 3. 测试覆盖率（Test Coverage）方案

### 3.1 消除“虚高陷阱”：全量真实口径锚点机制

- **问题根源**：`flutter test --coverage` 仅收集被测试加载的库，完全未测文件从分母中消失，会导致覆盖率虚高。
- **方案设计**：
  1. 在执行 `flutter test --coverage` 前，由 `tool/ci` 生成临时文件 `test/.coverage_all_files_test.dart`（加入 [`.gitignore`](../../.gitignore)，绝不提交进仓库）。
  2. 脚本遍历 `lib/**/*.dart`，跳过以下文件后，为每个受检文件生成一条 `// ignore: unused_import` + `import 'package:ssb_runner/...';` 语句及空 `void main() {}`：
     - 属于排除清单的生成文件（`*.g.dart`、`lib/l10n/generated/**`）；
     - 属于 VM 不可达的 Web 条件实现（`*_web.dart` 及 `lib/**/web/**` 子目录）；
     - `part of` 子文件（由其主库加载，不能直接 `import`）。
  3. Dart VM 运行测试时会编译所有受检库，为从未执行过的可执行行写出精确的 `DA:<line>,0` 记录，从而得到**100% 真实的全量行覆盖率**。
  4. 测试结束后立即清理该临时文件（本地开发者也可通过同一命令一键复现 CI 真实覆盖率）。

### 3.2 精确排除清单与跨平台分母边界

在 `tool/ci` 的 LCOV 过滤配置（`tool/ci/coverage_thresholds.yaml`）中固化排除规则：

| 排除类别 | Glob 规则 | 排除理由 |
|---|---|---|
| Drift / DXCC 生成代码 | `lib/**/*.g.dart`、`lib/dxcc/generated/**` | 机器生成代码（含 4856 行 TSV 常量），不应计入人工测试覆盖率 |
| 国际化生成代码 | `lib/l10n/generated/**` | `flutter gen-l10n` 自动生成，已由 `test/l10n/` 验证逻辑 |
| Web 平台条件实现（26 个 `*_web.dart` 文件 + `lib/platform/web/**`、`lib/platform/audio/web/**` 子目录） | `lib/**/*_web.dart`、`lib/**/web/**` | Dart VM 无法编译/执行 `dart:js_interop` / `package:web` 分支；未来如需统计 Web 覆盖率，应作为独立 `chrome` 维度单独报告，不污染 VM 分母 |
| 测试辅助/锚点 | `test/**` | 仅统计 `lib/` 生产代码 |

> 注：`lib/main.dart`（应用组合根）**保留在全局统计中**以便透明观测，但归类在启动壳层，不设高额单文件硬门槛。

### 3.3 三维覆盖率门禁与配置文件设计

所有阈值集中维护在仓库内配置文件 `tool/ci/coverage_thresholds.yaml`，随代码评审演进，不硬编码在工作流 YAML 中：

```yaml
# Phase 4 已按 Phase 1–3 实测基线回填真实 floor，并切换为 enforce
mode: enforce

exclude:
  - "lib/**/*.g.dart"
  - "lib/dxcc/generated/**"
  - "lib/l10n/generated/**"
  - "lib/**/*_web.dart"

# 维度一：PR 增量 Diff 覆盖率（核心强门禁）
diff:
  min_percent: 75.0        # Phase 4 初期 75%，稳定 2~4 周后提升至 80%
  min_changed_lines: 5     # 极小改动（如仅改 1~4 行可执行代码）避免单行抖动误伤，仍做报告不拦截

# 维度二：核心目录分层底线（只升不降）
directories:
  - path: "lib/training/"
    min_percent: 93.2      # 实测基线（94.2%）- 1%
  - path: "lib/dxcc/"
    min_percent: 90.7      # 实测基线（91.7%）- 1%
  - path: "lib/contest_type/"
    min_percent: 90.0      # 实测基线（91.0%）- 1%
  - path: "lib/state_machine/"
    min_percent: 83.8      # 实测基线（84.8%）- 1%
  - path: "lib/contest_run/"
    min_percent: 82.8      # 实测基线（83.8%）- 1%
  - path: "lib/db/"
    min_percent: 82.1      # 实测基线（83.1%）- 1%
  - path: "lib/settings/"
    min_percent: 94.3      # 实测基线（95.3%）- 1%
  - path: "lib/audio/"
    min_percent: 81.5      # 实测基线（82.5%）- 1%
  # lib/ui/ 与 lib/platform/ 不设目录硬底线，纳入观测表并由 PR Diff 门禁自然拉升

# 维度三：全局覆盖率棘轮（防回退）
total:
  min_percent: 77.4        # 实测基线（78.4%）- 1%，棘轮只升不降
```

> 实施说明（2026-12-12）：原设计草案中的 `total.max_drop_percent` 未被实现——棘轮改为把容许波动直接折算进 `total.min_percent`（实测基线 - 1%），既能容忍纯重构带来的微小抖动，又不需要额外持久化历史基线，因此该键已从配置与解析代码中移除。

### 3.4 报告输出、HTML 报告与 Codecov 免费集成

采用**“GitHub 原生做门禁 + Codecov 免费版做趋势可视化”**的双轨模式：

1. **纯 Dart LCOV 处理引擎（`tool/ci`）**：
   - 解析 `coverage/lcov.info`，规范 `SF:` 为仓库相对路径，执行排除过滤，写出干净的 `coverage/lcov.filtered.info`。
   - 结合 `git diff -U0 <base_sha>...HEAD` 提取 PR 新增/修改行号，与过滤后的 LCOV 交叉计算精确 **Diff 覆盖率**与逐行漏测位置。
   - 按 `coverage_thresholds.yaml` 执行三维门禁判定（`report_only` 模式永返回 0，`enforce` 模式未达标返回非 0 阻断合并）。
2. **GitHub 原生 4 维展示（零成本、零外部依赖、作为权威门禁反馈）**：
   - **Job Summary（`$GITHUB_STEP_SUMMARY`）**：输出总覆盖率、PR Diff 覆盖率、核心目录达成状态表（Pass/Fail）、新增漏测文件明细。
   - **PR 单条原地更新评论**：通过 `actions/github-script` 查找固定标记注释（如 `<!-- ssb-runner-coverage-report -->`）原地更新评论，不产生垃圾评论刷屏。
   - **Files Changed 行内注解**：对 PR 中未覆盖的新增代码块输出 `::warning file=<path>,line=<start>,endLine=<end>::Uncovered lines in PR diff`，Code Review 界面直接标出。
   - **HTML 逐行报告 Artifact**：使用容器中预装的 `genhtml` 将 `coverage/lcov.filtered.info` 渲染为 HTML 报告，与过滤后的 `lcov.filtered.info` 一同上传 Artifact（`retention-days: 7`）。
3. **Codecov 免费开源版集成（仅展示与趋势，不阻断 CI）**：
   - 本仓库为 Public 公开仓库，可免费使用 Codecov Open Source 计划获取长期覆盖率趋势曲线、Sunburst 视图与 README 徽章。
   - 在 `test-and-coverage` 末尾使用官方 `codecov/codecov-action` 上传 `coverage/lcov.filtered.info`（携带 `flags: dart-vm`）：
     - 强制配置 **`fail_ci_if_error: false`**，确保 Codecov 服务波动或限流永不阻断 PR；
     - 在 `codecov.yml` 中关闭 Codecov 自身的 PR Comment 与 Status Check 拦截（避免与 GitHub 原生门禁和评论重复冲突），仅保留数据采集与趋势展示；
     - 可选按需配置 `CODECOV_TOKEN` 仓库 Secret（如未配置或 Fork PR 无 Secret，因 `fail_ci_if_error: false` 可优雅跳过）。
4. **Cloudflare Workers TS 覆盖率联动**：
   - 在现有 `web-build` job 中，给 `deploy/cloudflare` 的 Node 24 原生 `node --test` 补充 `--experimental-test-coverage`，将 TS 测试覆盖率摘要一并输出到该 Job 的 `$GITHUB_STEP_SUMMARY`（并可按需作为独立 flag 上传 Codecov）。

---

## 4. CI 流水线架构与安全设计

### 4.1 Job 拆分与并行拓扑

将当前 [`ci.yml`](../../.github/workflows/ci.yml) 中耦合的 `analyze`（`Analyze & Test`）拆分为两个职责单一、并行执行的快速质量门禁 Job：

```text
                       ┌──► static-analysis (ubuntu-latest，无容器，预计 40~70s) ────────────┐
push / PR / merge_group┼──► test-and-coverage (ci-linux:22.04 容器，含 assets submodule) ────┼──► web-build / compile-*
                       └──► packaging-contract (现有) ────────────────────────────────────────┘
```

### 4.2 `static-analysis` Job 设计
- **运行环境**：`ubuntu-latest`（无需拉取 GHCR 自定义容器镜像）。
- **Submodule 优化验证点**：静态分析不需要庞大音频 MP3 资产，实施时需实测在无 `assets/` 子模块情况下 `flutter analyze --fatal-infos` 是否会触发 `pubspec.yaml` 的 `asset_directory_does_not_exist` warning；若触发，则保留浅克隆 submodule 或仅在存在占位目录时规避，确保不引入误报。
- **执行步骤**：
  1. Checkout + `subosito/flutter-action@v2`（读取 `.fvmrc` + 缓存）
  2. `flutter pub get`
  3. 格式硬门禁：`dart format --output=none --set-exit-if-changed lib test tool`
  4. 根项目静态分析：`flutter analyze --fatal-infos --fatal-warnings`
  5. 独立 Dart 子包分析：`tool/packaging/dry_run`、`tool/web/builder`、`tool/ci` 分别执行 `dart pub get` + `dart analyze --fatal-infos --fatal-warnings`
  6. Bloc 专项分析：`dart pub global activate bloc_tools` + `bloc lint .`
  7. 高阶质量分析：`tool/ci` 执行架构边界、循环依赖、圈复杂度（PR 增量）、孤立文件与 `ignore` 审计
  8. CI 工作流静态检查：`actionlint` 校验 `.github/workflows/*.yml`
  9. （Phase 3 纳入）`deploy/cloudflare` 的 `npm run typecheck` + `biome ci`、`tool/*.py` 的 `ruff`

### 4.3 `test-and-coverage` Job 设计
- **运行环境**：继续使用 `ghcr.io/ssbcontestrunner/ci-linux:22.04` 容器 + `submodules: recursive`（满足 `cnativeapi` 的 GTK3/X11/Xi 链接与 `dxcc_loader_test` 资产读取，保持零运行期 `apt-get`）。
- **浅拉取 Diff 基线优化**：
  - `pull_request` 事件下无需 `fetch-depth: 0` 拉全仓历史；浅克隆后仅按需执行 `git fetch --no-tags --depth=1 origin "${{ github.event.pull_request.base.sha }}"`，即可精确执行 `git diff -U0`，兼顾速度与准确性。
  - `push` / `merge_group` 事件无 PR Diff，自动跳过 Diff 维度计算，仍执行全量 + 核心目录分层门禁。
- **执行步骤**：
  1. Checkout（含 HTTPS submodule 重写与 `safe.directory`）+ Flutter Setup + `flutter pub get`
  2. `tool/ci` 准备依赖并生成临时全量覆盖率锚点 `test/.coverage_all_files_test.dart`
  3. 执行测试与覆盖率：`flutter test --coverage --test-randomize-ordering-seed random`（随机化测试顺序，顺带暴露隐式全局状态污染）
  4. 清理临时锚点文件
  5. `tool/ci` 过滤 `lcov.info`、计算三维覆盖率指标、执行门禁判定、输出 `$GITHUB_STEP_SUMMARY` 与行内 Annotation、生成 PR Comment Markdown
  6. `genhtml coverage/lcov.filtered.info -o coverage/html --quiet` 生成 HTML 报告
  7. 上传 Artifact（`coverage/lcov.filtered.info` + `coverage/html/**`，`retention-days: 7`）
  8. 原地更新 PR Comment（仅 `pull_request` 且具写权限时执行；Fork PR 自动降级跳过）
  9. 上传 `coverage/lcov.filtered.info` 到 Codecov（`fail_ci_if_error: false`）

### 4.4 预构建容器镜像增量（零运行期 `apt-get`）
- 仅在 [`.github/docker/ci-linux.Dockerfile`](../../.github/docker/ci-linux.Dockerfile) 的 `apt-get install` 清单中追加 **`lcov`**（为 `genhtml` 提供支持）与 **`gnupg`**（`codecov-action` 校验其下载的 CLI 时需要 `gpg`）。
- 同步在 [`.github/workflows/ci-linux-image.yml`](../../.github/workflows/ci-linux-image.yml) 的工具链验证步骤（`Verify the toolchain inside the image`）中把 `genhtml` 与 `gpg` 加入必检工具清单，确保镜像刷新不会丢失工具。
- 镜像刷新前，`Test & Coverage` 的两处外部工具消费点自动降级：`genhtml` 缺失时跳过 HTML Artifact 并输出 warning，`gpg` 缺失时 `codecov-action` 临时关闭 CLI 签名校验；镜像重建后两条路径自动恢复完整能力。
- 业务 CI 全程依然 **0 次 `apt-get`**。

### 4.5 权限安全、Fork PR 与受保护分支迁移
1. **最小权限原则**：
   - 工作流顶层维持 `permissions: contents: read`。
   - 仅在 `test-and-coverage` job 级声明 `pull-requests: write`（用于更新 PR 评论）。
   - 面对外部 Fork PR（GitHub 自动降权为只读 `GITHUB_TOKEN`），评论步骤通过前置判断或容错处理优雅跳过，仍完整输出 `$GITHUB_STEP_SUMMARY` 与门禁状态；**绝不使用 `pull_request_target`** 运行不可信 PR 代码。
2. **下游 Job 依赖更新**：
   - `web-build`、`compile-windows`、`compile-linux`、`compile-macos` 的 `needs` 由 `analyze` 改为 `[static-analysis, test-and-coverage]`，确保静态分析或测试/覆盖率失败时不浪费稀缺的 macOS/Windows runner 队列。
3. **Branch Protection 与 `merge_group` 平滑切换**：
   - `main` 为受保护分支且工作流已注册 `merge_group`（见 [`ci.yml`](../../.github/workflows/ci.yml) D1 注释）。
   - 将原 `Analyze & Test` 拆分为 `Static Analysis` 与 `Test & Coverage` 时，合入 Phase 1 PR 后需**同步在 GitHub Repository Settings → Branch Protection Rules 中替换 Required Status Checks**（移除旧 `Analyze & Test`，勾选 `Static Analysis` 与 `Test & Coverage`），避免后续 PR 或 Merge Queue 卡在永久 pending 状态。

---

## 5. 分阶段渐进落地路线图（4 个独立 PR）

为避免单个巨型 PR 一次性冒出大量存量告警并阻塞业务开发，分 4 个独立小 PR 依次合入：

| 阶段 | 目标与主要改动 | 门禁状态 | 验收口径 |
|---|---|---|---|
| **Phase 1**<br>基础设施 + 格式门禁 + 覆盖率观测 | • [`ci-linux.Dockerfile`](../../.github/docker/ci-linux.Dockerfile) 预装 `lcov` 并刷新镜像<br>• 拆分 `static-analysis` 与 `test-and-coverage` job<br>• 一次性 `dart format` 清理 62 个漂移文件并锁死格式门禁（`page_width: 80`）<br>• 接入 `actionlint`<br>• 建立 `tool/ci/` 覆盖率模块（全量锚点 + LCOV 过滤 + Diff 统计 + Summary/PR Comment/HTML Artifact + Codecov 接入） | 静态格式 + `actionlint` + 现有 lint **强拦截**；覆盖率设为 **`report_only` 观测模式** | CI 全绿；PR 上可见真实全量覆盖率、分目录表、Diff 覆盖率与 Codecov 数据；记录最新真实基线 |
| **Phase 2**<br>类型严格模式 + 高危正确性 Lint | • 根项目与 3 个子包切换至 `very_good_analysis`<br>• 开启 `strict-casts`、`strict-inference`、`strict-raw-types`<br>• 开启全部高危正确性/异步/泄漏类规则为 `error`（存量纯风格规则若量大可暂按清单临时豁免，留待 Phase 3 清零）<br>• 规范 `dev_dependencies`，清零 55 处 `depend_on_referenced_packages` ignore | `--fatal-infos --fatal-warnings` **全量强拦截** | 0 analyzer issues；存量潜在 `unawaited_futures` / `cancel_subscriptions` / `strict-casts` 隐患全部修复；全套测试通过 |
| **Phase 3**<br>全量严格规则 + `bloc_lint` + `tool/ci/` 高阶静态检查 | • 使用 `dart fix --apply` 与手工精修清零剩余风格类 lint，补齐 `document_ignores` 原因注释<br>• 接入 `bloc_lint` 门禁<br>• 上线 `tool/ci/` 5 项高阶静态分析（架构边界、循环依赖、PR 增量圈复杂度、孤立死文件、敏感 `ignore` 审计）<br>• 接入 `deploy/cloudflare` Biome 与 `tool/*.py` Ruff | 4 层静态分析全部 **强拦截** | 0 analyzer issues、0 bloc lint issues、0 架构违规与新增环、0 非生成文件 `type=lint` ignore |
| **Phase 4**<br>覆盖率三维硬门禁生效 | • 根据 Phase 1–3 稳定后的真实基线回填 `tool/ci/coverage_thresholds.yaml`<br>• 将 `mode` 由 `report_only` 切换为 `enforce`<br>• 开启 PR Diff ≥ 75%（稳定后提至 80%）+ 核心目录分层底线 + 全局棘轮防回退<br>• 可选更新 README 覆盖率徽章（指向 Codecov） | 覆盖率三维门禁 **正式强拦截** | 人为构造漏测 PR 验证 Diff 门禁正确失败、行内 Annotation 准确标注；补测后转绿 |

---

## 6. 风险评估与应对

| 风险 | 影响 | 应对措施 |
|---|---|---|
| **一次性切换严格 lint 产生大量改动，与并行功能分支冲突** | 合并冲突成本高 | 严格按 Phase 1–4 拆分；Phase 1 先完成格式化基线统一；Phase 2 优先清高危正确性规则，纯风格规则延至 Phase 3 用 `dart fix --apply` 集中处理 |
| **`--test-randomize-ordering-seed random` 暴露隐藏的测试耦合** | 原本按固定顺序能过的脆弱测试偶发失败 | CI 打印每次运行的随机种子（`seed`）便于本地 100% 复现；若 Phase 1 首次开启暴露历史耦合，优先修复污染源（通常是静态单例或未重置全局状态） |
| **Required Checks 改名导致 PR 卡在等待旧检查** | 短暂阻塞合并 | Phase 1 合入后第一时间同步更新 GitHub Branch Protection Rules 中的 Required Checks 清单 |
| **无 `assets/` submodule 时 `flutter analyze` 报资产目录缺失 warning** | `static-analysis` 误报失败 | Phase 1 实测确认；如触发则保留浅克隆 submodule 或使用轻量处理，绝不通过放宽 `--fatal-infos` 绕过 |
| **Codecov 服务抖动、限流或 Fork PR 缺少 Token** | 若配置不当会导致 CI 误红 | 强制 `fail_ci_if_error: false`，且门禁判断 100% 由 GitHub 原生 `tool/ci` 承担，Codecov 仅做辅助可视化 |
| **极小 PR 改动导致 Diff 覆盖率剧烈波动** | 例如只改 2 行异常兜底代码，覆盖率从 0% 或 100% 二值跳变 | 设置 `min_changed_lines: 5` 保护阈值：少于 5 行可执行改动仍展示报告与注解，但不因极小分母硬拦 |

---

## 7. 最终验收标准

全部 4 个阶段实施完成后，需同时满足以下本地与 CI 验收口径：

1. **静态分析零容忍**：
   - `fvm dart format --output=none --set-exit-if-changed lib test tool` 退出码 `0`（80 字符行宽）；
   - `fvm flutter analyze --fatal-infos --fatal-warnings` 在主项目及 3 个独立子包（`tool/packaging/dry_run`、`tool/web/builder`、`tool/ci`）均为 `0 issues`；
   - `bloc lint .`、`actionlint`、`tool/ci` 架构/环/复杂度/死文件/ignore 检查、`deploy/cloudflare`（`typecheck` + `biome ci`）全部退出码 `0`。
2. **覆盖率真实可信**：
   - CI 报告的覆盖率明确包含所有非排除 `lib/` 文件（0% 未加载文件已计入分母），排除 `*.g.dart`、`lib/l10n/generated/**`、`*_web.dart`；
   - PR 页面稳定展示单条原地更新评论、`$GITHUB_STEP_SUMMARY` 分目录表、Files Changed 漏测行注解、可下载 HTML Artifact，以及 Codecov 趋势更新；
   - 故意提交未测试的新增代码可稳定触发 PR Diff 门禁失败，补齐测试后通过。
3. **费用与稳定性红线**：
   - 全链路费用为 **\$0**（仅使用开源工具、Public 仓库免费 GitHub Actions/GHCR 与 Codecov 开源版）；
   - 业务 CI 全程 **0 次 `apt-get`**；Codecov 断网或报错时 CI 仍可正常通过。

---

## 8. 实施记录

### Phase 2（本 PR）

1. **规则底座切换**：主项目与 `tool/packaging/dry_run`、`tool/web/builder`、`tool/ci` 统一改用 `very_good_analysis: ^11.0.0`（替换 `flutter_lints`），并在各自的 `analysis_options.yaml` 中显式重复声明三项 `strict-*` 开关——`very_good_analysis` 已内置这三项，重复声明用于把契约钉在仓库里，升级底座时不会静默回退。
2. **高危规则提级的两点实现差异**（与 §2.2 的字面写法不同，以分析器实际诊断码为准）：
   - `unnecessary_ignores` 的正确诊断码是 **`unnecessary_ignore`（单数）**，写复数会报 `unrecognized_error_code`；
   - `body_might_complete_normally_nullable` 与 `invalid_annotation_target` 是**分析器内置诊断**而不是 lint 规则，只能放在 `analyzer.errors` 里提级，写进 `linter.rules` 会报 `undefined_lint`。
3. **存量缺陷修复**：共修复 94 条 error 级问题——`discarded_futures` 73 条、`unawaited_futures` 17 条、`cancel_subscriptions` 2 条、`no_adjacent_strings_in_list` 2 条，统一用 `unawaited(...)` / `Future.ignore()` 表达“确实不等待”，并修正 `qso_console` 两处裸 `StreamSubscription` 泛型参数。`audio_output_monitor` 的两条 `cancel_subscriptions` 是规则“同函数内取消”启发式的误报（订阅在 `_subscribe*` 创建、在 `stop()` 取消），按 §2.3 的敏感 ignore 规范加了带原因说明的局部 `// ignore`。
4. **`depend_on_referenced_packages` 清零**：55 处历史 ignore 全部移除，改为在 `dev_dependencies` 显式声明 `shared_preferences_platform_interface`（`shared_preferences` 本身已是直接依赖），并保留该 lint 开启。
5. **纯风格规则的临时豁免**：按 §5 Phase 2 约定，纯风格规则以清单方式关闭，集中在根 `analysis_options.yaml` 的 “Phase 3 backlog” 段；三个独立子包只豁免各自实际命中的子集，并注明完整清单在根配置。Phase 3 需在开启后配合 `dart fix --apply` 清零。
6. **生成代码**：`tool/generate_prefix_data.dart` 的生成头补 `// ignore_for_file: type=lint` 并重新生成 `lib/dxcc/generated/prefix_data.g.dart`；`analysis_options.yaml` 新增 `lib/**/*.g.dart`、`lib/dxcc/generated/**`、`lib/l10n/generated/**` 排除。
7. **验收口径**：`dart format --output=none --set-exit-if-changed lib test tool` 通过；主项目与 3 个子包 `--fatal-infos --fatal-warnings` 均 0 issues；`flutter test` 742 项全部通过；CI 无需改动（`static-analysis` job 已在执行同一组命令）。

### Phase 3（本 PR）

1. **全量风格规则开启**：删除根与三个子包 `analysis_options.yaml` 的 “Phase 3 backlog” 段，仅保留与格式化器绑定的三项豁免（`require_trailing_commas` / `lines_longer_than_80_chars` / `public_member_api_docs`）。`dart fix --apply` 自动修复 1100+ 处（`unnecessary_type_name_in_constructor` 384、`prefer_int_literals` 156、`cascade_invocations`、`avoid_redundant_argument_values` 等），其余手工精修（`cascade_invocations` 124、`avoid_catches_without_on_clauses` 89、`comment_references` 31、`async_return_with_no_await` 20 等），最终主项目与三个子包 `--fatal-infos --fatal-warnings` 均 0 issues。两处自动修复需要人工回填：`math.min/max` 的整数字面量会把泛型推断成 `num`（改用 `math.min<double>(…)`），`avoid_redundant_argument_values` 会留下空参数列表。
2. **`bloc_lint` 接入的三个实现约束**（与 §2.3 的字面描述有差异）：
   - 规则集从 `analysis_options.yaml` 的 **`bloc:` 段**读取（不是独立的 `bloc_lint.yaml`），未配置时 CLI 直接报 `No files found`；
   - `bloc` CLI 只接受**文件或目录参数**（`bloc lint lib test`），不接受无参调用；
   - CLI 跳过路径中含点号分段的文件，因此 worktree 放在 `.worktrees/` 下时本地无法直接跑，CI 路径不受影响。
   启用 `avoid_public_bloc_methods`、`avoid_public_fields`、`avoid_flutter_imports` 三条硬门禁；`prefer_void_public_cubit_methods` 未启用（本项目 Cubit 有意暴露只读 stream/getter 给 widget 层），`prefer_file_naming_conventions` 未启用（需要大规模重命名文件）。据此把 `TrainingOptionsCubit` 的两个 controller/focus node 字段改为私有 + getter。
3. **`tool/ci` 五项高阶检查**：新增 `bin/static_checks.dart` 与配置 `static_checks.yaml`（基于 `package:analyzer`，聚合成一份 summary 并写 `$GITHUB_STEP_SUMMARY`）：
   - **架构分层**：域层（`contest_run`/`contest_type`/`state_machine`/`training`/`dxcc`）禁止 `lib/ui/**`、`package:material_ui`、`package:flutter/{widgets,material,cupertino}.dart`；非 `lib/platform/**` 禁止 `dart:js_interop*`、`package:web`、`package:window_manager`、`package:nativeapi`（`*_web.dart` 与 `**/web/**` 例外，因为 VM 不编译这些分支）；`lib/` 生产代码禁止 `print()`/`debugPrint()`。据此把 `window_geometry.dart`、`window_visibility.dart` 从 `lib/ui/main_app/` 迁入 `lib/platform/window/`；`contest_running_manager` 对 `WidgetsBinding` 的依赖登记为**受控例外**（抽出 lifecycle port 是独立改动），例外一旦不再命中即报错，保证清单只减不增。
   - **循环依赖**：Tarjan 强连通分量；唯一存量环（`qso_effect` / `single_call_run_event` / `single_call_run_state` 三文件）写入白名单，条目失效时同样报错。
   - **圈复杂度与体量**：`CC ≤ 15`、嵌套 `≤ 4`、有效行数 `≤ 80`。存量超标的 49 个函数写入 `complexity.baseline`（`--print-baseline` 生成，随修复下调），新增函数必须达标，存量函数一旦变差即失败。
   - **孤立死文件**：从 `lib/main.dart`、条件导入的所有分支与 `test/` 建立可达图；据此删除 `lib/common/streams.dart` 与 `lib/contest_run/contests.dart` 两个真实死文件。
   - **`ignore` 审计**：非生成文件禁止 `ignore_for_file: type=lint`；对 `unawaited_futures`/`cancel_subscriptions`/`close_sinks`/`avoid_dynamic_calls` 的局部 ignore 必须带原因，并在 summary 中公示（当前 2 条 `cancel_subscriptions`）。
4. **非 Dart 资产纳管**：`deploy/cloudflare` 新增 `biome.json` 与 `npm run lint`（`biome ci`，单引号 + 80 列，排除 wrangler 生成的 `worker-configuration.d.ts`，测试目录关闭 `noExplicitAny`）；`tool/*.py` 新增根 `ruff.toml`（`py311`、`E4/E7/E9/F/I/B/SIM/UP`、88 列）并修复 3 条告警、统一格式化；`.ruff_cache/` 加入 `.gitignore`。
5. **CI 接线**：`static-analysis` job 增加四步——`bloc lint lib test`（`bloc_tools` 固定 `0.1.0-dev.27`）、`tool/ci` 五项检查、`deploy/cloudflare` 的 `npm ci` + `typecheck` + `biome ci`、`pipx run ruff==0.17.7`（check + format --check）。
6. **验收口径**：`dart format` 0 changed；主项目与 3 个子包 0 issues；`bloc lint` 0 issues；五项高阶检查全部 pass；`biome ci` 与 `ruff` 退出码 0；`flutter test` 全绿。

### Phase 4（已实施）

[覆盖率配置](../../tool/ci/coverage_thresholds.yaml)已切换为 `mode: enforce`，强制检查 PR 增量覆盖率、核心目录覆盖率和全局覆盖率。后续阈值调整见[覆盖率提升方案](test_coverage_95_design.md)。
