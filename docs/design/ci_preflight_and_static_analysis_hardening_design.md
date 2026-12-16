# CI 本地预检与静态分析防复发加固方案

> **状态**　已实施（2026-12-16，分支 `ci/preflight-static-hardening`）。第 3–6 节机制均已落地：`preflight.dart` 与 `.githooks/`、静态分析全阶段非短路汇总、`AGENTS.md` 规范与独立子包一致性守卫。
>
> **基线**　2026-12-16，`release/v0.5.0@2f0d9ff`。触发事件为 [PR #149](https://github.com/SSBContestRunner/ssb_runner/pull/149)（[CI run 49116491432](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49116491432)）与 [PR #175](https://github.com/SSBContestRunner/ssb_runner/pull/175)（[CI run 49764346367](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49764346367)）中同类“本地漏检 + 远端短路”导致的重复 CI 标红。
>
> **关联文档**　[PR #175 失败分析](../research/ci-run-49764346367-failure-analysis.md) · [PR #149 失败分析](../research/ci-run-49116491432-failure-analysis.md) · [覆盖率与静态分析](ci_coverage_and_static_analysis_design.md) · [原生构建预热与覆盖率门禁修复方案](ci_native_hooks_and_coverage_gate_design.md) · [严格质量门禁](quality_gates_strict.md)

---

## 1. 结论摘要与设计原则

**不放松任何既有质量门禁**：继续保留 `page_width: 80` 格式强门禁、`flutter analyze --fatal-infos --fatal-warnings`、单次测试 300s 预算、`PR diff >= 95.0%`、`New files == 100.0%`、`Branches >= 90.0%`、`Overall >= 97.0%`、14 个目录下限与 0 存量债务基线（全部受 [ratchet_guard.dart](../../tool/ci/lib/src/static/ratchet_guard.dart) 保护）。

解决反复踩红的根本途径，不是降低标准，而是把远端 12 分钟的延迟反馈前移到本机提交/推送前几秒，并消除静态分析门禁的“首错即短路”盲区：

| 机制 | 核心改造 | 一劳永逸解决的问题 | 验收信号 |
| :--- | :--- | :--- | :--- |
| **1. 统一本地预检 + Git Hooks** | 新增 `tool/ci/bin/preflight.dart`（`--fast` / `--pr`）与仓库级 `.githooks/` | 消灭 `dart format` 漂移与未测 `New files` 上推远端 CI | `pre-commit` 在 10 秒内拦下格式/静态/复杂度违例；`pre-push` 上报精确未覆盖行号 |
| **2. 静态分析全阶段汇总** | 改造 [run-static-analysis/action.yml](../../.github/actions/run-static-analysis/action.yml) 复用 [gate_stage.sh](../../tool/ci/gate_stage.sh) 分阶段裁决模式 | 消灭 `Check formatting` 失败后后续 10 步 skipped 导致的盲人摸象 | 即使第 1 步格式失败，CI 一轮仍跑完其余全部检查并在 PR 评论输出全表 |
| **3. 工程规范与 Seam 铁律** | 在 [AGENTS.md](../../AGENTS.md) 固化代码任务推前自检与 `lib/platform/**` 可注入约束 | 防止新增平台原生桥接代码因硬编码 `exit()` / `Platform.*` 卡死 100% 覆盖率 | 任何新增 `lib/platform/**` 均带默认可替换 Ports，可在 Dart VM 确定性全覆盖 |
| **4. 独立子包一致性守卫** | 在 [static_checks.dart](../../tool/ci/bin/static_checks.dart) 增加 `tool/**/pubspec.yaml` 注册表一致性校验 | 消灭新增独立 Dart 子包时漏配 `exclude` / `analyze` / `osv-scanner` | 漏配任一配置清单时 `Static Analysis` 直接精准报错指明缺失文件 |

---

## 2. 系统性问题诊断（为什么同类失败在 PR #149 与 PR #175 重复发生）

对比 [PR #149 失败分析](../research/ci-run-49116491432-failure-analysis.md) 与 [PR #175 失败分析](../research/ci-run-49764346367-failure-analysis.md)，可以确认这不是偶发失误，而是工程链路中的 4 个结构性缺口在持续制造重复失败：

### 2.1 本地与远端门禁缺少“单一权威”自检入口

1. **命令分散**：目前完整静态分析与覆盖率门禁分散在 [run-static-analysis/action.yml](../../.github/actions/run-static-analysis/action.yml) 与 [run-test-coverage/action.yml](../../.github/actions/run-test-coverage/action.yml) 的十余个步骤里（`dart format`、`flutter analyze`、多子包 `dart analyze`、`static_checks.dart`、`coverage.dart anchor / report`、`actionlint`、`ruff`、`npm run lint`）。
2. **缺少本地自动拦截**：仓库当前没有启用 `.githooks/`，[AGENTS.md](../../AGENTS.md) 的 `Task Completion` 只要求 commit + push，未约束推前门禁校验。开发或 AI 代理在本地只跑了关联 `flutter test` 通过即推送，往往直到 12 分钟后 CI 跑完才发现 3 行格式漂移或新增文件差几行到 100%。

### 2.2 `run-static-analysis` 仍是“首错即短路（fail-fast）”架构

[run-test-coverage/action.yml](../../.github/actions/run-test-coverage/action.yml) 已在 PR #172 中通过 [gate_stage.sh](../../tool/ci/gate_stage.sh) + `continue-on-error: true` + `finalize-gate` 实现了“单阶段失败不遮蔽其他阶段结果”。但 [run-static-analysis/action.yml](../../.github/actions/run-static-analysis/action.yml) 仍沿用默认串行硬退出：
- 只要第 1 步 `Check formatting` 返回非零（如 PR #149 的 8 个文件、PR #175 的 3 个文件），后续 `Analyze`、独立包 `dart analyze`、`actionlint`、工具测试、`static_checks.dart`、`deploy/cloudflare` 与 `ruff` **全部 `skipped`**；
- Sticky PR 评论退化为无任何诊断信息的 `Static analysis did not reach the quality report step.`；
- 在 PR #149 中，这种遮蔽直接掩盖了同时存在的 `bloc_lint` 与 `Complexity guard rails` 错误，迫使开发者在“修完一个、重新排队、再暴露下一个”的多轮循环中浪费时间。

### 2.3 `lib/platform/**` 新增代码缺乏可测 Seam 硬约束

[coverage_thresholds.yaml](../../tool/ci/coverage_thresholds.yaml) 对所有非排除的新增文件要求 **`100.0%` 行覆盖率**，且仅排除 `*_web.dart`、生成文件与 Drift schema DSL。
- 在 PR #175 中，仅 `lib/platform/update/` 下 4 个新增文件就贡献了 67/154（44%）的未覆盖行——核心原因包括 `update_host_actions_native.dart` 硬编码 `exit(0)`、`update_platform_native.dart` 硬编码 `getApplicationSupportDirectory()` / `Platform.*` / `Process.run` / `Abi.current()`。
- 这说明尽管项目中已经存在规范的 [exit_port_native.dart](../../lib/platform/exit/exit_port_native.dart)（通过 `ExitProcessPorts` 注入 `killPid` / `exitProcess`），但该实践尚未上升为全仓强制约束，新模块仍容易写出不可测的原生胶水代码。

### 2.4 独立 `tool/*` 子包注册靠人工同步，易漏项

由于根目录启用了 Native Assets Build Hooks，辅助工具采用“独立 `pubspec.yaml` 纯 Dart 包”模式（如 `tool/packaging/dry_run`、`tool/web/builder`、`tool/web/worker`、`tool/ci` 以及 PR #175 新增的 `tool/update`）。每增加一个子包，需要人工同步 4 处文件：
1. 根 [analysis_options.yaml](../../analysis_options.yaml) 的 `analyzer.exclude`；
2. [run-static-analysis/action.yml](../../.github/actions/run-static-analysis/action.yml) 的独立包 `dart analyze` 循环；
3. [run-static-analysis/action.yml](../../.github/actions/run-static-analysis/action.yml) 的 `dart test` 列表（若包含测试）；
4. [security.yml](../../.github/workflows/security.yml) 的 `osv-scanner` `--lockfile=...` 参数及摘要统计列表。

PR #175 就同步了前 3 处而遗漏了第 4 处。

---

## 3. 机制 1：统一本地预检工具 `tool/ci/bin/preflight.dart` 与 `.githooks/`

### 3.1 设计目标

在 `tool/ci/` 中新增单一权威 CLI 入口 `tool/ci/bin/preflight.dart`，用同一份 Dart 代码封装本地与 CI 共用的命令组合，提供两档模式：

| 模式 | 典型耗时 | 触发时机 | 执行检查项 |
| :--- | ---: | :--- | :--- |
| **`--fast`** | < 10 秒 | `.githooks/pre-commit` 或编码中途自检 | ① `dart format --output=none --set-exit-if-changed`（支持 `--staged` 只检暂存区改动文件，或全量 `lib test tool`）；<br>② 涉及代码变更时执行 `flutter analyze --fatal-infos --fatal-warnings` 及受影响 `tool/*` 子包 `dart analyze`；<br>③ 若变更触及 `lib/`、`test/`、`tool/`，运行 `static_checks.dart`（将报告写入临时目录避免污染工作区）；<br>④ 若变更触及 `.github/` 或 `deploy/cloudflare/` 或 `tool/**/*.py` 且本地装有对应工具，顺带跑 `actionlint` / `npm run lint` / `ruff`。 |
| **`--pr --base-ref <ref>`** | 1–4 分钟（增量） | `.githooks/pre-push` 或交付前必跑 | ① 完整 `--fast`（含 `--base-ref <ref>` 启用 `Public API` 与 `Ratchet guard`）；<br>② 自动筛选本次相对 `<ref>` 新增/修改的测试文件并跑 `flutter test --coverage`（若新增了 `lib/**` 非排除文件但缺少对应测试，允许通过 `--all-tests` 跑全量）；<br>③ 调用现有 `coverage.dart report --repo ../.. --base-ref <ref>` 解析 `lcov`，在本地直接打印 **New files (< 100%)** 与 **PR diff (< 95%)** 的精确文件及未覆盖行号并阻断失败；<br>④ 结束后自动清理临时锚点与临时报告目录，保持工作区干净。 |

### 3.2 工具链路径解析（兼容多 Worktree 与 FVM）

- `preflight.dart` 与 `.githooks/*` 通过以下优先级解析 Dart/Flutter 可执行文件，避免因用户 shell 未注入 `PATH` 而失败（如非交互式 GUI Git 客户端或子 shell）：
  1. `fvm`（若仓库根目录存在 `.fvmrc` 且 `command -v fvm` 存在，优先 `fvm dart` / `fvm flutter`）；
  2. 仓库 `.fvm/flutter_sdk/bin` 或 `$HOME/fvm/versions/<.fvmrc 版本>/bin`；
  3. 当前 `PATH` 中的 `dart` / `flutter`。
- **纯文档提交零开销**：若本次提交/推送相对基线仅修改 `docs/**`、`**/*.md`、`img/**`、`LICENSE`，`preflight` 在检测变更路径后直接快速放行（耗时 < 0.2s），不阻塞文档协作。

### 3.3 `.githooks/` 接入方式（一次配置覆盖全仓及全部 Linked Worktrees）

- 在仓库提交可执行脚本 `.githooks/pre-commit`（调用 `preflight --fast --staged`）与 `.githooks/pre-push`（自动推断远端基线如 `origin/main` 或 `origin/release/v0.5.0` 并调用 `preflight --pr`）。
- 由于 Git 的所有 linked worktrees 共享主仓库 `.git/config`，开发者或初始化脚本只需执行一次：
  ```bash
  git config core.hooksPath .githooks
  ```
  即可对主仓库与所有新建/既有 worktrees 同时生效，无需为每个 worktree 重复安装 hook。
- **可控逃生口**：允许开发者在本地尚未完成测试、仅作 WIP 暂存时使用 `--no-verify` 临时跳过 `pre-commit`，但在交付就绪推往 PR 分支及 `pre-push` 阶段严格执行（由 [AGENTS.md](../../AGENTS.md) 约束禁止在未过自检的情况下交付 PR）。

---

## 4. 机制 2：重构 `run-static-analysis` 为“全阶段采集 + 结构化 PR 评论 + 末步裁决”

直接复用 [run-test-coverage/action.yml](../../.github/actions/run-test-coverage/action.yml) 已验证成熟的“阶段解耦”模式改造 [run-static-analysis/action.yml](../../.github/actions/run-static-analysis/action.yml)：

### 4.1 阶段化执行流水线

1. 初始化阶段状态目录 `$STATIC_GATE_DIR`（复用 [gate_stage.sh](../../tool/ci/gate_stage.sh) 的 `gate_init` / `gate_record` 机制）。
2. 将以下相互独立的检查步骤全部设置为 `continue-on-error: true`，各自独立记录 `pass` / `fail` / `not_applicable` 与诊断摘要：
   - `format`：执行 `dart format --output=none --set-exit-if-changed lib test tool`，失败时捕获所有 `Changed ...` 文件清单；
   - `analyze`：`flutter analyze --fatal-infos --fatal-warnings`；
   - `independent-packages`：遍历独立包执行 `dart pub get && dart analyze --fatal-infos --fatal-warnings`，失败时记录具体出错子包；
   - `actionlint`：工作流与复合 Action 校验；
   - `tool-tests`：各独立工具包 `dart test`；
   - `static-checks`：执行 `tool/ci/bin/static_checks.dart`（即使前面 `format` 或 `analyze` 失败，只要语法可解析就继续产出完整复杂度/架构/死文件/卫生报告，不再被跳过）；
   - `fix-regression-test`：`fix:` PR 回归测试门禁；
   - `cloudflare`：`check:share-i18n`、`typecheck`、`lint`；
   - `ruff`：`ruff check` 与 `ruff format --check`；
   - `python-tests`：`tool/ci` Python `unittest`。
3. **`finalize-static` 统一裁决步骤**（`if: always() && !cancelled()`）：
   - 校验所有适用阶段的记录状态与真实 step `outcome`（防止某一步骤因前置环境异常被意外跳过而漏判）；
   - 生成统一的 Sticky PR 评论（保留原有标记 `<!-- ssb-runner-static-analysis-report -->`）：顶部展示 **全阶段通过/失败状态表 + 格式漂移/失败子包明细**，下方附带 `quality/report/summary.md` 的高阶质量报告，彻底消除无信息占位评论；
   - 只要存在任一 `fail` 或缺失的必检阶段，`finalize-static` 以非零退出码结束，保持 GitHub 分支保护所需的 `Static Analysis` Check 名称与强拦截语义完全不变。

### 4.2 改动收益

以 PR #149 为例：过去在 CI 上先挂 `format`，修完再推才暴露 `bloc_lint`，再修完推才暴露 `Complexity`；改造后 **1 次 CI 运行即可在一张 PR 评论里同时列齐 format 文件清单、analyze/tool 错误与复杂度超标明细**，把多轮往返压缩为 1 轮。

---

## 5. 机制 3：在 `AGENTS.md` 固化推前门禁与 Platform Seam 铁律

在 [AGENTS.md](../../AGENTS.md) 中补充两项工程硬规则（保留现有分支、worktree、语言与禁止 CI 跳过标记的规范）：

### 5.1 扩展 `Task Completion` 的代码任务校验义务

区分“纯文档任务”与“代码任务”（涉及 `lib/`、`test/`、`tool/`、`deploy/`、`.github/` 或原生平台目录）：
- **代码任务在 commit / push 前必须执行**：
  1. 统一预检 `preflight --fast`（或等效的 `dart format` + `flutter analyze --fatal-infos --fatal-warnings` + `static_checks.dart`）；
  2. 只要本次改动新增了 `lib/**/*.dart`（排除 `*_web.dart` 与生成文件），**推送前必须在本地验证新增文件行覆盖率达到 `100.0%`**（不得出现裸露未测的默认工厂、异常分支或硬编码 IO/进程调用）；
  3. 修改或新增了独立子包 `tool/<pkg>/` 时，必须确认其已纳入根配置、CI 分析与安全扫描清单。

### 5.2 新增 `Platform Seam` 编码规范

在 `lib/platform/**` 下编写与 OS、文件系统、网络、环境变量、子进程、退出流程交互的新代码时，遵循与 [exit_port_native.dart](../../lib/platform/exit/exit_port_native.dart) 一致的 Seam 模式：
- **禁止**在生产函数体内直接裸调 `exit(...)`、`Process.killPid(...)`、`Process.run(...)`、`Process.start(...)`、`Platform.*`、`Abi.current()`、`path_provider` 或 `HttpClient()` 而不提供测试替换入口；
- **必须**通过可选命名参数或轻量 `Ports` 配置类注入外部能力（默认值为生产实现），并配套在 `test/platform/` 中覆盖成功路径、异常映射与回退分支，确保 Dart VM 下可达到 `100%` 覆盖率而不依赖真实 OS 弹窗或杀死测试进程。

---

## 6. 机制 4：独立 `tool/*` 子包注册一致性静态守卫

在 [static_checks.dart](../../tool/ci/bin/static_checks.dart) 中新增一项轻量静态检查 `checkIndependentPackages`（可归入高阶静态检查体系，无需外部依赖）：

1. **自动发现**：扫描 `tool/**/pubspec.yaml`（排除 `.dart_tool/` 与 `build/`），收集所有独立 Dart 子包路径（例如 `tool/ci`、`tool/packaging/dry_run`、`tool/web/builder`、`tool/web/worker`、`tool/update`）。
2. **四端一致性比对**：
   - 根 [analysis_options.yaml](../../analysis_options.yaml)：`analyzer.exclude` 必须包含 `<pkg>/**`；
   - [run-static-analysis/action.yml](../../.github/actions/run-static-analysis/action.yml)：独立分析清单必须包含 `<pkg>`；若 `<pkg>/test/` 目录存在，则测试清单也必须包含 `<pkg>`；
   - [security.yml](../../.github/workflows/security.yml)：若 `<pkg>/pubspec.lock` 存在，则 `osv-scanner` 的 `--lockfile=` 参数与摘要 `lockfiles` 列表必须包含 `<pkg>/pubspec.lock`。
3. **自动放行特例**：若某子包本身是刚被扫描到的合法包且四处均已登记，直接 `pass`；任何一处漏登记立即输出精准文件路径与修复提示，从根本上杜绝类似 `tool/update/pubspec.lock` 漏扫的问题。

---

## 7. 分阶段实施计划与验收标准

原计划按以下 3 个阶段合入，实施已在单个 PR 中完整落地：

| 阶段 | 交付范围 | 关键修改文件 | 验收标准 |
| :--- | :--- | :--- | :--- |
| **Phase 1**<br>静态分析非短路改造 | 改造静态分析复合 Action 与汇总脚本，增加 `tool/ci` 单测 | `.github/actions/run-static-analysis/action.yml`、`tool/ci/bin/static_checks.dart`（或独立汇总入口）及 `tool/ci/test/` | ① 故意制造 format + analyze 双重错误时，PR 评论一次性列出两类问题，job 仍正确标红；② `actionlint` 与 `tool/ci` 单测全绿；③ Check 名称保持 `Static Analysis` 不变 |
| **Phase 2**<br>统一本地 Preflight 与 Git Hooks | 实现 `preflight.dart` 与 `.githooks/`，补充开发环境初始化说明 | `tool/ci/bin/preflight.dart`、`tool/ci/lib/src/preflight/`、`.githooks/pre-commit`、`.githooks/pre-push`、`docs/development*.md` | ① 对未格式化或新增未覆盖 100% 的样例分支运行 `preflight --pr`，本地直接拦截并打印未覆盖行号；② 纯文档变更 < 0.5s 放行；③ `git config core.hooksPath .githooks` 后在 linked worktree 中实测触发正常 |
| **Phase 3**<br>规范固化与独立子包守卫 | 增加 `checkIndependentPackages` 并更新项目规范 | `tool/ci/lib/src/static/`、`tool/ci/bin/static_checks.dart`、`AGENTS.md`、`.github/workflows/security.yml`（补全遗漏锁文件） | ① 在单测中模拟新增 `tool/dummy/pubspec.yaml` 漏配任一处时守卫报错；② 现有仓库所有 `tool/*` 子包全部对齐并通过 `Static Analysis` 与 `Security` |

---

## 8. 风险与兼容性说明

1. **与 `ratchet_guard.dart` 的兼容性**：本方案不降低任何阈值、不新增任何抑制或排除模式，完全符合 [ratchet_guard.dart](../../tool/ci/lib/src/static/ratchet_guard.dart) 棘轮规则。
2. **与 [ci.yml](../../.github/workflows/ci.yml) 及分支保护的兼容性**：所有改动均在现有 `Static Analysis` 复合 Action 内部与本地工具层完成，不改变 GitHub Actions 的 job 名称与 `needs` 拓扑。
3. **Hook 执行时间边界**：`pre-commit` 只做 `< 10s` 的增量格式/分析/静态检查，绝不把全量 `flutter test --coverage` 塞进 `pre-commit`；重度覆盖率检查放在 `pre-push`（且支持按变更模块筛选测试），兼顾开发心流与推前拦截率。
