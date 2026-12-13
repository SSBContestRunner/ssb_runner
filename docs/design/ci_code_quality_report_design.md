# CI 代码质量与安全报告（Code Quality & Security Report）技术方案

> 状态：已实施（[#120](https://github.com/SSBContestRunner/ssb_runner/pull/120)）。
> 分支：`docs/ci-code-quality-report-design`（基于 `origin/main@23a9620`）
> 日期：`2026-12-12`
> 费用约束：100% 免费开源方案（`$0`；公开仓库 `SSBContestRunner/ssb_runner`）
> 关联文档：[ci_coverage_and_static_analysis_design.md](./ci_coverage_and_static_analysis_design.md)、[ci_linux_deps_zero_apt_design.md](./ci_linux_deps_zero_apt_design.md)、[ci_macos_queue_reduction_design.md](./ci_macos_queue_reduction_design.md)、[test_coverage_95_design.md](./test_coverage_95_design.md)
> 适用范围：现有文件 [static_checks.dart](../../tool/ci/bin/static_checks.dart)、[complexity.dart](../../tool/ci/lib/src/static/complexity.dart)、[static_checks.yaml](../../tool/ci/static_checks.yaml)、[ci.yml](../../.github/workflows/ci.yml)、[README.md](../../README.md)、[README.zh-CN.md](../../README.zh-CN.md)、[.gitignore](../../.gitignore)；设计中新增的文件`tool/ci/lib/src/static/quality_report.dart`、`sonar-project.properties`、`.github/workflows/security.yml`

---

## 0. 结论摘要

| # | 议题 | 已确认决策 |
|---|---|---|
| 1 | 总体方案 | **方案 C（三轨全链路 `$0` 免费方案）**：GitHub 原生自包含质量报告 + SonarQube Cloud 开源免费版 + GitHub Security 原生安全与供应链扫描。 |
| 2 | 交付策略 | 当前代码库规模较小，采用**单 PR 一次性完整交付**（不拆 Phase），基于最新 `main` 在独立干净分支实施。 |
| 3 | SonarQube Cloud 标识与认证 | 已完成组织与项目创建：`sonar.organization=ssbcontestrunner`、`sonar.projectKey=SSBContestRunner_ssb_runner`；认证采用已开启的 **Secretless Analysis（GitHub OIDC）**（零长期静态密钥，无需配置 `SONAR_TOKEN` Secret）。 |
| 4 | GitHub 原生质量报告 | 扩展 `tool/ci/` 输出 `quality/report/{summary.md, metrics.json, index.html}`，追加目录健康度、Top-10 热点与技术债台账至 `$GITHUB_STEP_SUMMARY`，并在 `static-analysis` 上传 `quality-report` Artifact（保留 7 天）。 |
| 5 | 安全与供应链扫描 | 新增独立工作流 `.github/workflows/security.yml`，包含 CodeQL `@v4`（`javascript-typescript`、`python`、`actions`）与 OSV-Scanner（5 份锁文件 → SARIF 上传 Security Tab），配合仓库后台开启 Dependabot alerts（仅告警）。 |
| 6 | CI 与工程约束 | 业务 CI 全程 **0 次运行期 `apt-get`**、不动 [ci-linux.Dockerfile](../../.github/docker/ci-linux.Dockerfile)、不二次执行 `flutter test`、不改动 Required Checks 名称（`Static Analysis`、`Test & Coverage`）、不消耗 macOS/Windows runner、Fork PR 绝不使用 `pull_request_target`。 |
| 7 | 本次落盘边界 | 本文档仅固化最终技术方案与实施规范，**不修改任何代码、工作流或配置文件**。 |

---

## 1. 现状核验与核心缺口

经核验当前 `main` 分支（[ci.yml](../../.github/workflows/ci.yml)、[static_checks.dart](../../tool/ci/bin/static_checks.dart)、[static_checks.yaml](../../tool/ci/static_checks.yaml)、[codecov.yml](../../codecov.yml)），**“当前仅有 Test Coverage Report，缺少完整的 Code Quality Report”** 的判断成立。

### 1.1 已有能力对比

| 维度 | 现状 | 说明 |
|---|---|---|
| **测试覆盖率报告（Test Coverage Report）** | **已完整闭环** | [ci.yml](../../.github/workflows/ci.yml) 的 `test-and-coverage` job 通过 [coverage.dart](../../tool/ci/bin/coverage.dart) 实现全量导入锚点、LCOV 过滤、三维覆盖率门禁（PR Diff / 目录底线 / 全局棘轮），同时产出 `$GITHUB_STEP_SUMMARY` 分目录报表、PR 原地更新评论、Files Changed 行内漏测注解、`genhtml` 逐行 HTML Artifact（`coverage-report`），并接入 Codecov 开源版展示长期趋势与 [README.md](../../README.md) 徽章。 |
| **静态分析硬门禁（Static Analysis Gate）** | **已到位** | [ci.yml](../../.github/workflows/ci.yml) 的 `static-analysis` job 已运行 `dart format`、`flutter analyze --fatal-infos --fatal-warnings`（启用 `very_good_analysis` + 3 项 `strict-*` 开关）、`bloc lint`、[static_checks.dart](../../tool/ci/bin/static_checks.dart)（架构分层、循环依赖、圈复杂度/嵌套/行数基线、死文件、`// ignore` 审计）、`actionlint`、`biome` 与 `ruff`。 |

### 1.2 确认缺失的 3 类 Code Quality Report 缺口

1. **无持久化报告与可视化**：[static_checks.dart](../../tool/ci/bin/static_checks.dart) 虽写出 `coverage/report/static-checks.md` 并向 `$GITHUB_STEP_SUMMARY` 追加了一张 5 行 `pass/fail` 简表，但 `static-analysis` job **未上传任何 Artifact**（跑完即丢弃），缺少离线可浏览的 HTML 报告与结构化指标快照。
2. **无目录健康度、热点榜单与长期趋势**：[static_checks.yaml](../../tool/ci/static_checks.yaml) 中登记了 **46 条存量复杂度 baseline**、**1 条架构例外**、**1 条历史循环依赖**及 **2 条敏感 `cancel_subscriptions` ignore**，但当前输出只呈现汇总总数（如 `46 baseline`），无法直观查看按目录的质量分布、Top-N 热点函数与历史偿债曲线；全仓亦未接入外部看板或 README 质量徽章。
3. **质量与安全维度存在盲区**：当前完全缺少**代码重复率（Copy-Paste / Duplication, CPD）**、**认知复杂度（Cognitive Complexity）**、**可维护性评级与技术债工时估算（Maintainability / Tech Debt）**，以及**非 Dart 代码 SAST 与依赖漏洞（CVE）扫描报告**。

---

## 2. 总体架构与 CI 拓扑

延续“**GitHub 原生负责硬门禁与自包含报告，外部开源免费 SaaS 与 Security Tab 负责全景看板与长期趋势（永不阻断主干）**”的双轨解耦原则：

```text
push / PR / merge_group
 ├─► static-analysis (现有 ci.yml，ubuntu-latest，Required Check 名称不变)
 │     └─ tool/ci/bin/static_checks.dart --repo ../..
 │          ├─ 硬门禁：架构分层 / 循环依赖 / 复杂度基线 / 死文件 / ignore 审计（保持不变）
 │          ├─ 报告产物：quality/report/{summary.md, metrics.json, index.html}
 │          ├─ 追加目录健康度 + Top-10 热点 + 技术债台账至 $GITHUB_STEP_SUMMARY
 │          └─ actions/upload-artifact@v7 (name: quality-report, if: always(), 7d)
 │
 ├─► test-and-coverage (现有 ci.yml，ci-linux:22.04，Required Check 名称不变)
 │     └─ 上传 coverage-report Artifact (含 coverage/lcov.filtered.info)
 │           │
 │           └─► code-quality (新增 ci.yml job，ubuntu-latest，与 compile-* 并行，非阻断)
 │                 ├─ permissions: contents: read, id-token: write
 │                 ├─ actions/checkout@v7 (fetch-depth: 0) + flutter pub get
 │                 ├─ actions/download-artifact 复用 coverage/lcov.filtered.info（不重跑测试）
 │                 ├─ SonarSource/sonarqube-auth-action@v1 (OIDC 获取短期临时令牌)
 │                 └─ SonarSource/sonarqube-scan-action (continue-on-error: true)
 │
 └─► security.yml (独立工作流：push main / PR main / 每周一 cron / workflow_dispatch)
       ├─► codeql (github/codeql-action/*@v4: javascript-typescript, python, actions) ─► Security Tab
       └─► osv-scanner (5 份锁文件 → osv.sarif → upload-sarif@v4) ───────────────────► Security Tab
```

### 工程红线核对

- **零 `apt-get`**：所有新增作业均在标准 `ubuntu-latest` 上运行，不修改 [ci-linux.Dockerfile](../../.github/docker/ci-linux.Dockerfile)。
- **不拖慢主干门禁**：`code-quality` 在 `test-and-coverage` 之后与 `compile-*` 并行执行，直接复用 `coverage-report` Artifact，不二次执行 `flutter test`；`static-analysis` 仍保持分钟级反馈。
- **Required Checks 与 Merge Queue 安全**：不重命名现有 `Static Analysis` 与 `Test & Coverage` job，不把新增的 `code-quality` 或 `security.yml` 设为 Required Check，避免影响 `merge_group` 与外部 Fork PR。
- **稀缺队列零占用**：CodeQL 不启用 `cpp`/`swift`，不消耗 macOS/Windows runner。
- **Fork PR 安全**：绝不使用 `pull_request_target` 运行不可信 PR 代码；`code-quality` 显式排除 Fork PR，`upload-sarif` 对只读 Token 优雅降级。

---

## 3. 轨道一：GitHub 原生自包含质量报告（扩展 `tool/ci/`）

目标：即使不登录外部平台或处于 Fork PR / 离线评审场景，也能直接在 GitHub Actions Summary 与下载的 Artifact 中查看完整、可交互的代码质量报告。

### 3.1 AST 指标采集增强（`tool/ci/lib/src/static/complexity.dart`）

在现有 [complexity.dart](../../tool/ci/lib/src/static/complexity.dart) 的单次 AST 遍历中顺带完成全量采集（零额外文件解析开销）：

1. **保留全量函数度量**：`checkComplexity()` 除产出超标阻断列表外，同时返回/传出全部受测函数的 `FunctionMetrics`（当前仅收集了 `offenders`），用于计算全仓及各目录统计分布。
2. **新增纯 AST 认知复杂度（Cognitive Complexity）**：
   - 在 `_BodyMetrics` 中增加 `cognitive` 计数：
     - 控制流结构（`if`/`else if`/`else`、循环、`switch`、`catch`、三元表达式、`&&`/`||` 序列切换）产生基础增量；
     - 嵌套层级每加深 1 层，对嵌套内部的控制流分支施加 `+nesting` 权重，直观反映人类阅读理解难度。
   - 保持现有硬门禁口径（`max_cyclomatic: 15`、`max_nesting: 4`、`max_lines: 80`）不变，新增的认知复杂度首先用于质量报表与热点排序，不引入未约定的阻断失败。

### 3.2 报告生成器设计（新增 `tool/ci/lib/src/static/quality_report.dart`）

基于全量函数指标、5 项静态检查结果与 [repo_index.dart](../../tool/ci/lib/src/static/repo_index.dart) 的 `internalGraph`，生成 4 个维度的结构化报告：

1. **目录健康度表**：按 `lib/` 顶层模块（如 `lib/audio/`、`lib/contest_run/`、`lib/contest_type/`、`lib/db/`、`lib/dxcc/`、`lib/logging/`、`lib/platform/`、`lib/settings/`、`lib/state_machine/`、`lib/training/`、`lib/ui/` 及根文件）聚合：
   - 文件数、有效代码行（SLOC）、函数数；
   - 圈复杂度（均值 / P95 / 最大值）、认知复杂度（均值 / 最大值）、最大嵌套深度；
   - 存量 baseline 命中数。
2. **Top-10 复杂度 / 体量热点函数榜**：按认知复杂度与圈复杂度综合排序列出全仓前 10 热点函数、所在文件行号、各项指标与 baseline 状态。
3. **依赖耦合热点（Fan-in / Fan-out Top-10）**：复用 `RepoIndex.internalGraph` 统计文件级被依赖数（Fan-in）与依赖数（Fan-out）Top-10，辅助识别 God File 与高扇出协调器。
4. **技术债台账**：汇总 [static_checks.yaml](../../tool/ci/static_checks.yaml) 中当前存量债务（46 条复杂度 baseline、1 条架构例外、1 条历史环、敏感 `// ignore` 清单），并高亮展示“已低于 recorded ceiling 可收紧”或“已失效可清理”的条目。

### 3.3 产物规格与 CI 接线

1. **输出目录与产物**：
   - 将 [static_checks.dart](../../tool/ci/bin/static_checks.dart) 的默认 `--report-dir` 从 `coverage/report` 改为 **`quality/report`**，与测试覆盖率产物目录彻底解耦（同时将 `quality/` 加入 [.gitignore](../../.gitignore)）。
   - 生成 3 份报告文件：
     - `quality/report/summary.md`：包含 5 项门禁状态表、目录健康度表、Top-10 热点函数与债务台账，并写入 `$GITHUB_STEP_SUMMARY`。
     - `quality/report/metrics.json`：完整机器可读 JSON 快照（全仓汇总、目录聚合、全量/热点函数指标、耦合排行、债务清单），便于后续趋势比对或外部脚本消费。
     - `quality/report/index.html`：单文件无外链（零外部 CDN）静态 HTML 质量看板，内置轻量交互表（支持按目录/是否 baseline 过滤，按 CC、认知复杂度、嵌套深度、SLOC 排序），体验与 `coverage/html/index.html` 对称。
2. **`static-analysis` job 改动**：
   - 在 [ci.yml](../../.github/workflows/ci.yml) 的 `static-analysis` job 末尾新增上传步骤：
     - `uses: actions/upload-artifact@v7`
     - `if: always()`
     - `name: quality-report`
     - `path: quality/report/**`
     - `retention-days: 7`
3. **不将存量 baseline 上报为 SARIF**：
   - 明确不把 46 条存量 baseline 函数转换为 SARIF 上传至 GitHub Security 标签页，防止已评审接受的历史债占满安全面板、淹没真实新增安全漏洞。

---

## 4. 轨道二：SonarQube Cloud 开源免费版（Secretless OIDC）

### 4.1 免费资质与多语言覆盖

- 仓库 `SSBContestRunner/ssb_runner` 为 GitHub Public 公开仓库，符合 SonarQube Cloud **Open Source 免费计划**（`$0`，不限代码行数 LOC）。
- 单一看板同时覆盖仓库内的 **Dart/Flutter**（`lib/`、`tool/`）、**TypeScript/JS**（`deploy/cloudflare/`）与 **Python**（`tool/*.py`），全面补齐：
  - **Reliability / Security / Maintainability 三维 A–E 评级与技术债修复时间估算**；
  - **Security Hotspots** 审查视图；
  - **Token 级代码重复率（CPD）**（跨文件/跨目录识别复制粘贴代码）；
  - **认知复杂度**分布与热点文件定位；
  - **LCOV 覆盖率联动**：消费 `test-and-coverage` 产出的 `coverage/lcov.filtered.info`，在同一界面实现“覆盖率 × 复杂度 × 重复率 × 技术债”联合分析。

### 4.2 认证与后台配置（已启用 Secretless OIDC）

1. **认证方式**：已开启 **Secretless Analysis for GitHub Actions（OIDC）**。
   - 仅在 `code-quality` 单个 job 授予 `id-token: write` 权限；
   - 执行扫描前调用 `SonarSource/sonarqube-auth-action@v1` 动态换取默认 30 分钟有效、仅限绑定项目的短期临时令牌；
   - **无需生成、存储或轮换任何 `SONAR_TOKEN` Repository Secret**。
2. **SonarQube Cloud 项目后台设置确认项**：
   - **关闭 Automatic Analysis**：Dart 分析器依赖 `flutter pub get` 解析 `.dart_tool/package_config.json`，必须完全由 CI 驱动分析。
   - **关闭自动 PR 评论**（或保持仅 Check 状态）：避免在 PR 页面与现有 `<!-- ssb-runner-coverage-report -->` sticky comment 重复刷屏。

### 4.3 `sonar-project.properties` 定稿配置

仓库根目录新增 `sonar-project.properties`，排除口径与 [analysis_options.yaml](../../analysis_options.yaml) 及 [coverage_thresholds.yaml](../../tool/ci/coverage_thresholds.yaml) 保持一致：

```properties
sonar.organization=ssbcontestrunner
sonar.projectKey=SSBContestRunner_ssb_runner
sonar.sourceEncoding=UTF-8

sonar.sources=lib,deploy/cloudflare/crash-proxy/src,deploy/cloudflare/scripts,tool
sonar.tests=test,deploy/cloudflare/test,deploy/cloudflare/crash-proxy/test

sonar.exclusions=\
  lib/**/*.g.dart,\
  lib/dxcc/generated/**,\
  lib/l10n/generated/**,\
  deploy/cloudflare/crash-proxy/worker-configuration.d.ts,\
  **/node_modules/**,\
  build/**,\
  .dart_tool/**,\
  coverage/**,\
  quality/**

sonar.coverage.exclusions=\
  lib/**/*_web.dart,\
  lib/**/web/**,\
  lib/**/*.g.dart,\
  lib/dxcc/generated/**,\
  lib/l10n/generated/**,\
  tool/**

sonar.cpd.exclusions=\
  lib/**/*.g.dart,\
  lib/dxcc/generated/**,\
  lib/l10n/generated/**,\
  test/**

sonar.dart.lcov.reportPaths=coverage/lcov.filtered.info
```

### 4.4 `ci.yml` 中 `code-quality` job 规格

在 [ci.yml](../../.github/workflows/ci.yml) 新增独立 job `code-quality`：

- **依赖与运行环境**：`needs: [test-and-coverage]`，`runs-on: ubuntu-latest`（与 `compile-*` 并行，不被任何编译/打包 job 依赖）。
- **最小权限**：`permissions: contents: read` + `id-token: write`。
- **触发条件**：
  ```yaml
  if: >-
    always() &&
    (github.event_name == 'push' ||
      (github.event_name == 'pull_request' &&
        github.event.pull_request.head.repo.full_name == github.repository))
  ```
  - 跳过 `merge_group` 与外部 Fork PR（Fork PR 无权以原仓库身份通过 OIDC 向绑定项目上报），绝不使用 `pull_request_target`。
  - 使用 `always()` 确保即使测试/覆盖率红灯，只要产出了 `lcov.filtered.info` 仍可记录质量数据点（与 Codecov 策略一致）。
- **执行步骤**：
  1. `actions/checkout@v7`（**`fetch-depth: 0`**，供 Sonar 读取完整 git blame 与 New Code 归属；实施时实测无 `assets` submodule 时 Sonar 内置 Dart 分析器是否会报 `pubspec.yaml` 资源路径告警，若会则加 `submodules: recursive` 浅克隆）。
  2. `subosito/flutter-action@v2`（读取 `.fvmrc` + `cache: true`）+ `flutter pub get`（生成 `.dart_tool/package_config.json`）。
  3. `actions/download-artifact`（拉取 `coverage-report` 到 `coverage/`，直接复用 `coverage/lcov.filtered.info`；`continue-on-error: true` 防止前置未产出覆盖率时阻塞分析）。
  4. `SonarSource/sonarqube-auth-action@v1`（通过 GitHub OIDC 获取短期分析令牌并注入环境）。
  5. `SonarSource/sonarqube-scan-action`（实施时核对并锁定最新稳定主版本 tag，设置 **`continue-on-error: true`**，确保 SonarCloud 服务波动永不阻断 PR）。

### 4.5 双语 README 徽章

在 [README.md](../../README.md) 与 [README.zh-CN.md](../../README.zh-CN.md) 顶部徽章栏（紧邻现有 Codecov 徽章）新增 SonarQube Cloud Quality Gate 徽章，链接指向 `https://sonarcloud.io/summary/new_code?id=SSBContestRunner_ssb_runner`：

- 英文版：`[![Quality Gate Status](https://sonarcloud.io/api/project_badges/measure?project=SSBContestRunner_ssb_runner&metric=alert_status)](https://sonarcloud.io/summary/new_code?id=SSBContestRunner_ssb_runner)`
- 中文版：`[![代码质量门禁](https://sonarcloud.io/api/project_badges/measure?project=SSBContestRunner_ssb_runner&metric=alert_status)](https://sonarcloud.io/summary/new_code?id=SSBContestRunner_ssb_runner)`

---

## 5. 轨道三：GitHub Security 原生安全与供应链扫描（`.github/workflows/security.yml`）

### 5.1 独立工作流理由

1. [ci.yml](../../.github/workflows/ci.yml) 已达 1359 行，且安全扫描需要**每周定时巡检（`schedule`）**以在无代码提交时捕获上游新披露的 CVE，拆为独立 `.github/workflows/security.yml` 更清晰且不影响常规构建拓扑。
2. GitHub 对 Public 仓库完全免费提供 Code Scanning（CodeQL + 第三方 SARIF 上传）与 Dependabot alerts。

### 5.2 触发与最小权限

- **触发条件**：
  - `push`：`branches: [main]`
  - `pull_request`：`branches: [main]`
  - `schedule`：`cron: '17 3 * * 1'`（每周一 UTC 03:17，错开整点波峰）
  - `workflow_dispatch`
- **权限**：顶层 `permissions: contents: read`；按 job 精细授予 `security-events: write`（CodeQL 另需 `actions: read`）。

### 5.3 Job 1：`codeql`（非 Dart 多语言 SAST）

- 采用 **`github/codeql-action/init@v4`** 与 **`github/codeql-action/analyze@v4`**（基于 Node 24 运行时，对齐仓库现有 `@v7` Actions 栈）。
- 矩阵语言（均设 `build-mode: none`）：
  - `javascript-typescript`：扫描 `deploy/cloudflare/**` 中的 Workers 代理、WAF 脚本及测试的数据流安全问题（注入、SSRF、不安全解析等）。
  - `python`：扫描 `tool/*.py`（字体裁剪、呼号生成、音频转码脚本）。
  - `actions`：扫描 `.github/workflows/*.yml` 中的供应链安全隐患（如不安全的事件上下文脚本注入、过宽权限等），与 `actionlint` 形成互补。
- **不纳管 `cpp` / `swift`**：避免触发重型跨平台编译，不占用 macOS/Windows runner。

### 5.4 Job 2：`osv-scanner`（全仓锁文件漏洞扫描 → SARIF）

- 下载固定稳定版本的 Google 开源 `osv-scanner`（如 `v2.7.1`，并校验官方发布页 SHA256 校验和）。
- 一次性扫描仓库全部 **5 份锁文件**：
  1. `pubspec.lock`（主 Flutter 应用）
  2. `tool/ci/pubspec.lock`（CI 质量工具包）
  3. `tool/web/builder/pubspec.lock`（Web 构建工具包）
  4. `tool/packaging/dry_run/pubspec.lock`（打包契约校验包）
  5. `deploy/cloudflare/package-lock.json`（Cloudflare Workers 部署包）
- 生成标准 SARIF（`osv.sarif`），通过 `github/codeql-action/upload-sarif@v4`（`category: osv-scanner`）汇入仓库 **Security → Code scanning alerts**，并向 `$GITHUB_STEP_SUMMARY` 输出漏洞汇总表。
- **退出码处理**：`osv-scanner` 检出漏洞时返回退出码 `1`，工具本身异常返回 `>= 2`。工作流应显式捕获退出码：
  - `0` / `1`：继续上传 SARIF 与写 Summary（若为 `1` 可输出 `::warning::` 提示，不阻断紧急修复类 PR）；
  - `>= 2`：立即报错失败，防止扫描器静默失效。

### 5.5 GitHub 后台 Dependabot alerts

- 开启仓库原生的 **Dependabot alerts**（免费覆盖 `pub` / `npm` / `GitHub Actions`；可通过 Repository Settings → Code security 开启，或通过 `gh api -X PUT repos/SSBContestRunner/ssb_runner/vulnerability-alerts` 启用）。
- **暂不开启全量 Dependabot version-updates 自动升级 PR**：[pubspec.yaml](../../pubspec.yaml) 存在与 Flutter `3.50` / Drift WASM（`web/sqlite3.wasm` 与 `web/drift_worker.js`）强绑定的版本约束，全量自动提 PR 易产生破坏配对的噪音；漏洞以 Security Tab 告警 + 人工受控升级为准。

---

## 6. 单 PR 一次性交付清单

实施时基于最新 `main` 在独立干净的 git worktree 创建特性分支（例如 `feat/ci-code-quality-report`，绝不污染进行中的分支），单 PR 涵盖全部改动：

| 序号 | 文件路径 | 操作 | 说明 |
|---|---|---|---|
| 1 | `tool/ci/lib/src/static/complexity.dart` | 修改 | 保留全量 `FunctionMetrics`，补充 AST 认知复杂度计算 |
| 2 | `tool/ci/lib/src/static/quality_report.dart` | 新增 | 目录聚合、Top-10 热点、Fan-in/out、债务台账、Markdown/JSON/HTML 渲染 |
| 3 | `tool/ci/bin/static_checks.dart` | 修改 | 默认输出至 `quality/report/`，接入 `quality_report.dart` |
| 4 | `sonar-project.properties` | 新增 | 绑定 `ssbcontestrunner` / `SSBContestRunner_ssb_runner` 与排除/LCOV 口径 |
| 5 | `.github/workflows/ci.yml` | 修改 | `static-analysis` 上传 `quality-report` Artifact；新增非阻断 OIDC `code-quality` job |
| 6 | `.github/workflows/security.yml` | 新增 | CodeQL `@v4`（3 语言）+ OSV-Scanner（5 份锁文件 → SARIF） |
| 7 | `README.md`、`README.zh-CN.md` | 修改 | 补充 SonarQube Cloud Quality Gate 徽章 |
| 8 | `.gitignore` | 修改 | 追加 `quality/` 忽略本地报告产物 |

**配套后台核对（非代码）**：
- SonarQube Cloud 项目中确认已关闭 **Automatic Analysis** 且已关闭重复 PR 评论；
- GitHub Repository Settings 中确认已开启 **Dependabot alerts**。

---

## 7. 风险评估与应对

| 风险 | 影响 | 应对措施 |
|---|---|---|
| **SonarQube Cloud 免费版偶发限流或维护** | 若直接设为强门禁会导致 PR 误红 | `code-quality` 独立于构建链路、设 `continue-on-error: true`、不加入 Branch Protection Required Checks |
| **外部 Fork PR 触发工作流** | Fork PR 无权通过 OIDC 上报目标项目且无安全写权限 | `code-quality` 条件显式排除 Fork PR；绝不使用 `pull_request_target`；`security.yml` 只读降级不报错 |
| **Sonar 内置 Dart 规则与 `flutter analyze` 口径差异** | 同一问题两边提示不一致 | 合并硬门禁仍以仓库内 `very_good_analysis` + `tool/ci` 为唯一权威；Sonar 仅承担质量看板、重复率与趋势报告 |
| **`submodules: false` 下 Sonar Dart 分析器对 `pubspec.yaml` 报资源缺失** | 产生无关告警噪音 | 实施时实测验证；若触发则与 `static-analysis` 一样在 `code-quality` 浅克隆 `assets` submodule |
| **CodeQL / `security.yml` 首次扫描暴露存量工作流或脚本告警** | Security 标签页出现待处理告警 | 实施 PR 合并前先观察首次运行结果，清理真实高危隐患，确保主干零未评估高危告警 |
| **OSV-Scanner 检出漏洞（退出码 1）或网络下载失败** | 误阻断正常代码合并 | 显式区分退出码 `1`（上传 SARIF + 写 Summary + warning，不阻断）与 `>= 2`（失败）；下载二进制执行 SHA256 校验 |
| **本地并行分支有未提交修改** | 误修改或误提交无关代码 | 严格在基于 `main` 的独立干净 git worktree 中实施，按文件显式 `git add` |

---

## 8. 最终验收标准

实施 PR 合并前须同时满足以下全部验收项：

1. **本地与 `static-analysis` 全绿**：
   - `dart format --output=none --set-exit-if-changed lib test tool`、`flutter analyze --fatal-infos --fatal-warnings`、`tool/ci` 自身 `dart analyze --fatal-infos --fatal-warnings` 均为 0 issues；
   - `actionlint` 校验修改后的 [ci.yml](../../.github/workflows/ci.yml) 与新增 `.github/workflows/security.yml` 均为 0 issues；
   - `static-analysis` 的 `$GITHUB_STEP_SUMMARY` 完整展示目录健康度表、Top-10 热点与技术债台账，`quality-report` Artifact 可下载并在本地浏览器离线正常打开 `index.html`（无外链请求）。
2. **SonarQube Cloud 端到端闭环**：
   - `code-quality` job 通过 GitHub OIDC（无 `SONAR_TOKEN` Secret）成功复用 `coverage/lcov.filtered.info` 完成上报；
   - SonarQube Cloud 公开页面展示 `SSBContestRunner_ssb_runner` 的 Quality Gate、Reliability/Security/Maintainability 评级、代码重复率、认知复杂度与一致的 LCOV 覆盖率；
   - [README.md](../../README.md) 与 [README.zh-CN.md](../../README.zh-CN.md) 质量徽章正常渲染且跳转正确。
3. **GitHub Security 原生收录**：
   - `.github/workflows/security.yml` 中 `codeql`（`javascript-typescript`、`python`、`actions`）与 `osv-scanner`（5 份锁文件）均成功执行，并在仓库 **Security → Code scanning alerts** 中可见对应分类记录；
   - 仓库 **Dependabot alerts** 处于开启状态。
4. **费用与稳定性红线**：
   - 全链路新增费用为 **`$0`**；
   - 业务 CI 全程 **0 次 `apt-get`**；Required Checks 未被破坏，`merge_group` 与 Fork PR 安全无阻断。
