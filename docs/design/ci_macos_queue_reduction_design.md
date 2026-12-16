# CI macOS Runner 队列降载技术方案（路径门控、去重与 Dart 瘦身）

> 状态：已实施（2026-12-09）
> 分支：`docs/ci-macos-queue-reduction-design`（基于 `main@b949448`）
> 日期：2026-12-09
> 关联 CI Run：[48149732580](https://github.com/SSBContestRunner/ssb_runner/actions/runs/48149732580)（`Validate packaging (macos)` 排队 901s 取消）、[48145626964](https://github.com/SSBContestRunner/ssb_runner/actions/runs/48145626964)（`Validate packaging (macos)` 排队 901s 取消）、[48141593419](https://github.com/SSBContestRunner/ssb_runner/actions/runs/48141593419)（`Validate packaging (macos)` 排队 900s 取消）、[48115871120](https://github.com/SSBContestRunner/ssb_runner/actions/runs/48115871120)（`Compile (macos)` 排队 900s 取消）、[48078439653](https://github.com/SSBContestRunner/ssb_runner/actions/runs/48078439653)（`Compile (macos)` 排队 901s 取消）
> 关联文档：[ci-run-43702798064-failure-analysis.md](../research/ci-run-43702798064-failure-analysis.md)、[ci_validate_package_mutual_exclusion.md](./ci_validate_package_mutual_exclusion.md)、[ci_linux_deps_zero_apt_design.md](./ci_linux_deps_zero_apt_design.md)、[ci_pr163_macos_recovery_and_share_test_design.md](./ci_pr163_macos_recovery_and_share_test_design.md)（二期自愈与测试稳定化方案）
> 适用范围：[.github/workflows/ci.yml](../../.github/workflows/ci.yml)、[docs/research/ci-run-43702798064-failure-analysis.md](../research/ci-run-43702798064-failure-analysis.md)（实施阶段同步决策记录）

---

## 0. 结论摘要

| # | 议题 | 结论 |
|---|---|---|
| 1 | 根因定性 | GitHub 托管 `macos-latest` 当前映射到 `macos-26-arm64`（`MacCloud` 公开库免费标准池，3 vCPU / 7 GB RAM）。因上游 Apple Silicon 容量持续紧张，排队以 ~300s 阶梯重试，满 **900s（15 分钟）** 直接判 `cancelled`（0 steps）。仓库侧在每个 PR 无差别申请 2 个独立 macOS runner、合入 `main` 后再次重复编译，并在纯 Dart 的打包干跑中拉取 2.1 GB Flutter 缓存，显著放大了命中超时的概率。 |
| 2 | 1A：Job 级路径门控 | 新增轻量 `changes` 作业（`ubuntu-latest`），在 `pull_request` 上通过 `dorny/paths-filter@v4` 计算变更集合，在 `merge_group` 上 fail-open 恒输出 `true`；用 **Job 级 `if`** 分别门控 `Compile (macos)` 与 `Validate packaging (macos)`，严格遵守既有决策 **D1**（不使用 workflow 级 `paths`）。 |
| 3 | 1B：移除普通分支 `push` 重复编译 | 从 `Compile (macos)` 的触发条件中移除非 tag 分支 `push`。`Protect main` 已强制 PR + squash merge，合入后无需立即二次编译；发版 tag（`v*`）与手工 `workflow_dispatch` 仍全量跑 `Package (macos)` + `Smoke test (macOS)`。 |
| 4 | 1C-ii：`Validate packaging (macos)` 瘦身 | [`tool/packaging/dry_run/`](../../tool/packaging/dry_run/pubspec.lock) 已核验为纯 Dart 包（无 `sdk: flutter` 依赖）。将 `Validate packaging (macos)` 中的 `subosito/flutter-action@v2` 替换为 `dart-lang/setup-dart@v1`（`sdk: stable`），省去每次 ~2.1 GB Flutter 缓存下载解压，单次占坑时长从 ~2.5 分钟降至 1 分钟以内。 |
| 5 | 兼容性与安全边界 | 完全遵守决策 **D1**（`merge_group` 与 required checks 语义）与 **D10**（validate 与 package 事件互斥），兼容现有 L0 契约 [`packaging_contract.dart`](../../tool/packaging/packaging_contract.dart#L441-L536) 与全部 9 个单测 fixture，不削弱任何合并前或发版前安全门禁。 |
| 6 | 本次落盘边界 | 本文档仅固化最终架构结论与详细实施方案，**不修改任何代码、工作流或配置文件**。 |

---

## 1. 现状诊断与实证数据

### 1.1 平台侧：`macos-latest` (`macos-26-arm64`) 15 分钟分配超时

从最近 25 次 `CI` 工作流运行记录及作业日志（如 Run `48145626964`）确认：

- **实际镜像**：`macos-latest` 映射到 `macos-26-arm64`（macOS 26.7.2，Image `20261130.0538.1`，Provisioner `Hosted Compute Agent`，Cloud `MacCloud`）。
- **官方失败 Annotation**（以 Run `48145626964` / Job `147759162394` 为例）：
  - `notice`: `Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times.`
  - `failure`: `The job was not acquired by Runner of type hosted even after multiple attempts`
- **阶梯排队与 900s 硬上限**：调度重试间隔稳定落在 **~300 秒（5 分钟）** 档位；三次分配失败后在 900–901 秒直接被取消，0 steps 执行：

| CI Run | 事件 | 作业名 | 结论 | 排队耗时 | 执行耗时 | 现象说明 |
|---|---|---|---|---|---|---|
| `48149732580` | `pull_request` | `Validate packaging (macos)` | `cancelled` | `901s` | `0s` | 未分配到 runner，15m01s 取消 |
| `48149732580` | `pull_request` | `Compile (macos)` | `success` | `303s` | `645s` | 命中第 2 轮重试（~5m），随后编译通过 |
| `48145626964` | `pull_request` | `Validate packaging (macos)` | `cancelled` | `901s` | `0s` | 同 Run 内 `Compile (macos)` 2s 拿到机子并成功，PR 仍被干跑排队拖红 |
| `48141593419` | `pull_request` | `Validate packaging (macos)` | `cancelled` | `900s` | `0s` | 同上，`Compile (macos)` 成功但整体 PR 失败 |
| `48135230429` | `pull_request` | `Validate packaging (macos)` | `success` | `602s` | `107s` | 纯文档 PR（`docs/ci-image-jq-analysis`），排队 10m 仍触发 2 台 macOS |
| `48128595669` | `push` (`main`) | `Compile (macos)` | `success` | `606s` | `882s` | PR 合入后立即重复编译，排队 10m + 执行 14m42s |
| `48115871120` | `pull_request` | `Compile (macos)` | `cancelled` | `900s` | `0s` | 纯 Linux CI 镜像修复 PR（`fix/ci-image-jq`），仍因 macOS 排队失败 |
| `48078439653` | `push` (`main`) | `Compile (macos)` | `cancelled` | `901s` | `0s` | `main` push 重复编译在 15m01s 取消 |

### 1.2 仓库侧：[.github/workflows/ci.yml](../../.github/workflows/ci.yml) 的三处放大器

本仓库共有 4 个作业使用 `runs-on: macos-latest`（`compile-macos` [`ci.yml#L342`](../../.github/workflows/ci.yml#L342)、`validate-packaging-macos` [`ci.yml#L474`](../../.github/workflows/ci.yml#L474)、`package-macos` [`ci.yml#L741`](../../.github/workflows/ci.yml#L741)、`smoke-test-macos` [`ci.yml#L943`](../../.github/workflows/ci.yml#L943)）。后两者仅在发版 tag / 手工 dispatch 触发，真正造成日常拥堵的放大器全部集中在 PR 与 `push` 阶段：

1. **单次 PR 双重抢占**：每个 PR 都会独立申请 `Validate packaging (macos)` 与 `Compile (macos)` 两台 macOS runner。若单次分配超时概率为 $p$，两次独立申请使单次 PR 至少一次撞上 900s 取消的概率上升至 $1 - (1 - p)^2 \approx 2p$。
2. **无差别触发 + 合并后二次编译**：最近 100 个提交中仅 15 个触及 `macos/`，但纯文档、纯 Web、纯 Linux/Windows 修复的 PR 仍全量消耗 2 台 macOS；合入 `main` 瞬间，`push` 又立即再申请 1 台 macOS 执行 ~11–15 分钟的重复编译，与并行 PR 争夺组织级 5 个 macOS 免费并发槽位。
3. **非必要的大体积 SDK 缓存拉取**：`Validate packaging (macos)` 实际只执行纯 Dart 干跑工具 [`dry_run_packaging.dart`](../../tool/packaging/dry_run/bin/dry_run_packaging.dart) 与 `appdmg`，却在 [`ci.yml#L479-L484`](../../.github/workflows/ci.yml#L479-L484) 调用 `subosito/flutter-action@v2`，每次都要从缓存下载并解压约 **2.1 GB** 的 Flutter SDK（占去 ~2 分钟）。

---

## 2. 方案详情（1A + 1B + 1C-ii）

### 2.1 方案边界（不做项）

为控制改动面与风险，本次明确**不实施**以下事项：

- **不切换 Runner 标签**：保持 `runs-on: macos-latest`。不切 `macos-15`（保留作为后续独立可选项，需考虑 2027-08 弃用计划），也不切 `macos-*-intel`（本仓库提交 `22d2ebdd` 已记录 Intel VM 频繁假死无日志超时取消的历史教训）。
- **不合并 `Validate packaging (macos)` 与 `Compile (macos)`**：保留两者独立作业结构，延续 [ci-run-43702798064-failure-analysis.md](../research/ci-run-43702798064-failure-analysis.md#L245) 中“编译失败与打包配置失败解耦定位、支持单独重跑”的设计，也避免修改 L0 契约的 `requireJob('validate-packaging-macos')` 断言。
- **不动 tag / dispatch 发版链路**：`package-macos`（含 `lipo` universal 切片校验）与 `smoke-test-macos` 保持原样。
- **不动 Windows / Linux 作业**：`compile-windows`、`compile-linux`、`validate-packaging-windows`、`validate-packaging-linux` 的触发与环境保持原样。
- **不引入外部 / 自建 macOS runner**：零新增基础设施与维护面；`workflow_run` 自动重试 watcher 已在二期按 [ci_pr163_macos_recovery_and_share_test_design.md](./ci_pr163_macos_recovery_and_share_test_design.md) §3 实施（2026-12-16）。

---

### 2.2 1A：新增 `changes` 作业 + macOS Job 级路径门控

#### 2.2.1 `changes` 作业设计

沿用 `setup` 作业（[`ci.yml#L86-L119`](../../.github/workflows/ci.yml#L86-L119)）的既定模式，新增前置轻量作业 `changes`（`runs-on: ubuntu-latest`）：

- **触发条件**：
  ```text
  if: github.event_name == 'pull_request' || github.event_name == 'merge_group'
  ```
  - 在分支 `push`、tag `v*`、`workflow_dispatch` 事件上直接跳过，不额外消耗 Linux runner。
  - 结合 1B，下游消费 `needs.changes` 的两个 macOS 作业同样仅在 `pull_request` / `merge_group` 触发，因此 `needs` 依赖图完全闭环，无需任何 `always()` 兼容写法。
- **权限**：作业级局部声明：
  ```yaml
  permissions:
    contents: read
    pull-requests: read
  ```
  全局仍保持 `permissions: { contents: read }`（[`ci.yml#L28-L29`](../../.github/workflows/ci.yml#L28-L29)），最小权限原则不受破坏。
- **双事件求值逻辑**：
  1. **`pull_request`**：执行 `dorny/paths-filter@v4`（无 `actions/checkout`，直接调用 GitHub PR Files API，耗时约 2–3 秒），按下方白名单输出 `macos_compile` 与 `macos_packaging`（字符串 `'true'` / `'false'`）。
  2. **`merge_group`**：采用 **fail-open**，跳过 `paths-filter`，直接通过单行 shell 步骤输出 `macos_compile=true` 与 `macos_packaging=true`（耗时 ~1 秒，零 checkout 成本，且合并队列必跑完整门禁，消除 shallow clone / diff 边界风险）。
- **作业输出**：
  - `macos_compile`：`github.event_name == 'merge_group'` 时为 `'true'`，否则取 `steps.filter.outputs.macos_compile`。
  - `macos_packaging`：`github.event_name == 'merge_group'` 时为 `'true'`，否则取 `steps.filter.outputs.macos_packaging`。

#### 2.2.2 路径白名单与依据

路径规则经对照仓库根目录、[pubspec.yaml](../../pubspec.yaml)、[dry_run_packaging.dart](../../tool/packaging/dry_run/bin/dry_run_packaging.dart)、[make_config.yaml](../../macos/packaging/dmg/make_config.yaml) 逐项核验：

| 输出标签 | 匹配路径白名单 | 纳入依据 |
|---|---|---|
| `macos_compile` | `macos/**` | macOS Runner Swift / ObjC / Xcode 工程与配置 |
| | `lib/**` | 编译进 `App.framework` 的 Dart 代码（含 `lib/platform/**`、FFI 与插件调用） |
| | `pubspec.yaml`、`pubspec.lock` | 依赖图、原生 build hooks（`flutter_soloud`、`sqlite3`、`window_manager`）、资产声明 |
| | `l10n.yaml` | `flutter build macos` 会执行 `gen-l10n` 代码生成 |
| | `.fvmrc` | Flutter SDK 版本变更直接影响 macOS 引擎与工具链 |
| | `.gitmodules`、`assets` | `assets` 为 git submodule，被 `pubspec.yaml` 打包进 macOS bundle |
| | `fonts/**` | [`pubspec.yaml#L166-L206`](../../pubspec.yaml#L166-L206) 声明为内置资产与字体 |
| | `.github/workflows/ci.yml` | 工作流自身变更必须在 PR 上自验 |
| `macos_packaging` | `macos/packaging/**` | `dmg/make_config.yaml` 与 dmg 打包资源 |
| | `macos/Runner/Configs/AppInfo.xcconfig` | [`dry_run_packaging.dart#L211-L220`](../../tool/packaging/dry_run/bin/dry_run_packaging.dart#L211-L220) 读取 `PRODUCT_NAME` 构造 stub `.app` 名称 |
| | `macos/Runner/Info.plist` | macOS Bundle 版本与元信息配置 |
| | `pubspec.yaml` | [`dry_run_packaging.dart#L50-L51`](../../tool/packaging/dry_run/bin/dry_run_packaging.dart#L50-L51) 读取 `name` 与 `version` 生成预期 dmg 文件名；发版版本 bump PR 自动命中 |
| | `tool/packaging/dry_run/**` | 干跑脚本本体及 `flutter_app_packager` 版本 pin |
| | `.github/workflows/ci.yml` | 工作流自身变更必须在 PR 上自验 |

以下高频无关目录**不在**上述白名单中，仅改动这些路径的 PR 将直接跳过对应 macOS 作业：
`docs/**`、`README*.md`、`AGENTS.md`、`.agents/**`、`test/**`、`web/**`、`deploy/**`、`tool/web/**`、`linux/**`、`windows/**`、`android/**`、`ios/**`、`.github/docker/**`、`.github/workflows/deploy-web.yml`、`.github/workflows/ci-linux-image.yml`。

> 注：纯 `test/**` 改动不进入 `macos_compile`，因为 `flutter test` 已由必跑的 `Analyze & Test`（Ubuntu 预构建镜像）完整覆盖，且 `flutter build macos --release` 不会编译 `test/**`。

#### 2.2.3 下游 macOS 作业条件

- **`compile-macos`**（[`ci.yml#L335-L342`](../../.github/workflows/ci.yml#L335-L342)）：
  - `needs: [analyze, changes]`
  - `if: (github.event_name == 'pull_request' && needs.changes.outputs.macos_compile == 'true') || github.event_name == 'merge_group'`
- **`validate-packaging-macos`**（[`ci.yml#L468-L474`](../../.github/workflows/ci.yml#L468-L474)）：
  - `needs: [packaging-contract, changes]`
  - `if: (github.event_name == 'pull_request' && needs.changes.outputs.macos_packaging == 'true') || github.event_name == 'merge_group'`

---

### 2.3 1B：移除普通分支 `push` 上的重复 `Compile (macos)`

- **变更**：从 `compile-macos` 的 `if` 中删除 `(github.event_name == 'push' && !startsWith(github.ref, 'refs/tags/v'))`（合并写入 2.2.3 的目标 `if`）。
- **安全依据**：
  1. 仓库远端仅有 `main` 分支（无远端 `dev` 分支），且 `Protect main` ruleset 已强制 PR + squash merge + linear history，不存在绕过 PR 的常规直接推送。
  2. 每次合入 `main` 前，若涉及 macOS 相关文件，PR 阶段已经通过 `Compile (macos)`；发版前 tag（`v*`）与手工 `workflow_dispatch` 仍会执行完整的 `Package (macos)`（含 universal 切片 `lipo` 校验）与 `Smoke test (macOS)`。
- **已知边界**：若某个 PR 基于落后于 `main` 的提交合入，且与期间其他 PR 产生仅在 macOS 原生编译期暴露的语义冲突，该冲突将推迟到下一次命中 `macos_compile` 的 PR 或发版 tag 时被发现。这是本方案明确接受的取舍；未来若启用 GitHub Merge Queue，则 `merge_group` 上的必跑机制会彻底闭合该窗口。

---

### 2.4 1C-ii：`Validate packaging (macos)` 改用 `dart-lang/setup-dart@v1` 瘦身

- **纯 Dart 依赖核验**：
  - [`tool/packaging/dry_run/pubspec.yaml`](../../tool/packaging/dry_run/pubspec.yaml#L9-L25) 仅声明 `flutter_app_packager: 0.6.13`、`path: ^1.9.0`、`yaml: ^3.1.0` 与 `dev_dependencies: flutter_lints: ^6.0.0`。
  - [`tool/packaging/dry_run/pubspec.lock`](../../tool/packaging/dry_run/pubspec.lock#L260-L261) 的 SDK 约束仅包含 `dart: ">=3.14.0 <4.0.0"`，全部传递依赖均无 `sdk: flutter`。
  - 作业内步骤（[`ci.yml#L486-L495`](../../.github/workflows/ci.yml#L486-L495)）仅执行 `npm install -g appdmg`、`dart pub get` 与 `dart run bin/dry_run_packaging.dart --platform=macos`，全程不调用 `flutter` CLI。
- **变更**：将 `validate-packaging-macos` 中的：
  - `subosito/flutter-action@v2`（`flutter-version-file: .fvmrc`、`channel: stable`、`cache: true`）
  替换为：
  - `dart-lang/setup-dart@v1`（`sdk: stable`）。
- **收益**：消除约 **2.1 GB** Flutter SDK 缓存的下载与解压开销（每次约 2 分钟），将 `validate-packaging-macos` 执行时长从 ~2.5 分钟缩短至 1 分钟以内，降低 runner 占坑时长与并发槽位压力。
- **边界说明**：`sdk: stable` 始终拉取最新稳定版 Dart（当前 >= 3.14，满足 `pubspec.lock` 的 `>=3.14.0 <4.0.0` 约束）。若未来根项目升级到尚未发布到 Dart stable 的预览版本，再按需显式指定版本号即可。

---

## 3. 改造后事件与变更触发矩阵

| 事件 / 变更场景 | `changes` | `Validate packaging (macos)` | `Compile (macos)` | `Package` / `Smoke (macos)` | 单次 macOS runner 申请数 |
|---|---|---|---|---|---|
| PR：仅改 `docs/**`、`web/**`、`test/**`、`linux/**`、`windows/**` 等无关文件 | 跑（~3s） | 跳过 | 跳过 | 跳过 | **0**（原 2） |
| PR：改 `lib/**`、`macos/Runner/**`、`fonts/**` 等（未改打包配置与 `pubspec.yaml`） | 跑（~3s） | 跳过 | 跑 | 跳过 | **1**（原 2） |
| PR：改 `macos/packaging/**`、`AppInfo.xcconfig`、`pubspec.yaml`、`ci.yml` | 跑（~3s） | 跑（`setup-dart` 瘦身版） | 跑 | 跳过 | **2**（前者瘦身 ~2m） |
| `merge_group` | 跑（~1s，恒 `true`） | 跑（瘦身版） | 跑 | 跳过 | **2**（完整门禁） |
| `push` 到 `main`（非 tag） | 跳过 | 跳过 | 跳过 | 跳过 | **0**（原 1） |
| `push` tag `v*` / `workflow_dispatch` | 跳过 | 跳过 | 跳过 | 跑（不变） | 不变 |

---

## 4. 与既有决策和 L0 契约的兼容性核对

| 既有规则 / 资产 | 核对结论 |
|---|---|
| **决策 D1**（[ci-run-43702798064-failure-analysis.md](../research/ci-run-43702798064-failure-analysis.md#L397)）：禁止 workflow 级 `paths` 过滤，保留 `merge_group` | **完全遵守**：采用 Job 级 `if`，workflow 级触发器不变；`merge_group` 上 `changes` 恒输出 `true`，不出现 required check 永久 pending。 |
| **§6.5 预留降载口径**（[ci-run-43702798064-failure-analysis.md](../research/ci-run-43702798064-failure-analysis.md#L384)） | **完全一致**：原文档明确指出“若后续觉得昂贵，优先把 L2/L3 改为仅在打包相关路径变更时触发（注意路径过滤必须用 job 级 `if`，不能在工作流级 `paths`）”。 |
| **决策 D10**（[ci_validate_package_mutual_exclusion.md](./ci_validate_package_mutual_exclusion.md#L67-L84)）：Validate 与 Package 按事件结构性互斥 | **完全遵守**：`validate-packaging-macos` 的 `if` 仅含 `pull_request` 与 `merge_group`，不含 `workflow_dispatch` 与 tag 条件。 |
| **L0 契约校验**（[`packaging_contract.dart#L441-L536`](../../tool/packaging/packaging_contract.dart#L441-L536)） | **完全兼容**：`validate-packaging-macos` 作业保留、不含 `workflow_dispatch`、`package-macos` 仍依赖 `packaging-contract`、`merge_group` 与 `pull_request` 触发器保持不变。 |
| **契约单元测试**（[`packaging_contract_test.dart#L168-L210`](../../test/packaging/packaging_contract_test.dart#L168-L210)） | **完全兼容**：现有 `workflow_dispatch` 互斥 fixture 针对 `validate-packaging-windows`，不受本次 macOS 改动影响。 |
| **未来 Required Checks** | GitHub 原生将被 job 级 `if` 跳过的 required check 视作通过，将来若把 `Compile (macos)` / `Validate packaging (macos)` 加入 `Protect main` required checks，不会阻塞无关 PR 合并。 |

---

## 5. 被否决 / 延后的备选方案

| 方案 | 结论与理由 |
|---|---|
| 使用 workflow 级 `on.pull_request.paths` | **否决**：违反决策 D1，路径未命中时整条 workflow 不触发，required check 会永久 pending。 |
| 把 `Validate packaging (macos)` 合并进 `Compile (macos)` | **否决**：破坏“编译失败与打包配置失败解耦定位、独立重跑”的原设计，且需破坏 L0 契约对独立 `validate-packaging-macos` 作业的断言；实施 1A 后绝大多数 PR 已不再触发干跑，合并的边际收益很小。 |
| 切换至 `macos-26-intel` / `macos-15-intel` | **否决**：本仓库已有 Intel VM 频繁假死无日志超时取消的记录（提交 `22d2ebdd`），且 Intel runner 将于 2027 年秋退场。 |
| 切换至 `macos-15`（arm64） | **延后观察**：可作为 1A+1B+1C-ii 落地后若 `macos-latest` 仍频繁超时的低成本试验项（注意其 2027-08 弃用计划）。 |
| 自建公网 / 本地 Mac self-hosted runner | **否决（PR 阶段）**：本仓库为 `PUBLIC` 公开库，直接挂载常驻自建 runner 跑 fork PR 存在严重任意代码执行与宿主机横向风险；若将来确实需要，仅考虑 Tart ephemeral VM 隔离且限定在 `tags`/`workflow_dispatch` 使用。 |
| 新增 `workflow_run` 自动重试 watcher | **已实施（2026-12-16）**：降载落地后（12-14 至 12-16，含 PR #163 Run `49811063205`）实测 `Validate packaging (macos)` 分配超时率仍达 21.4%（3/14），已按 [ci_pr163_macos_recovery_and_share_test_design.md](./ci_pr163_macos_recovery_and_share_test_design.md) §3 落地 `.github/workflows/macos-runner-recovery.yml`、`tool/ci/recover_macos_runner.py` 与单元测试。 |

---

## 6. 后续实施清单与验收标准

实施阶段须从最新 `main` 切出独立分支（建议 `perf/ci-macos-queue-reduction`），按以下顺序交付与验收：

### 6.1 实施变更清单

1. 修改 [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml)：
   - 新增 `changes` 作业（`ubuntu-latest`，`dorny/paths-filter@v4` + `merge_group` fail-open）；
   - 更新 `compile-macos` 的 `needs` 与 `if`（实施 1A + 1B）；
   - 更新 `validate-packaging-macos` 的 `needs`、`if` 并将 `subosito/flutter-action@v2` 替换为 `dart-lang/setup-dart@v1`（实施 1A + 1C-ii）。
2. 文档同步：
   - 在 [ci-run-43702798064-failure-analysis.md](../research/ci-run-43702798064-failure-analysis.md#L395-L407) §7 追加决策条目（`D11`），记录 `Validate packaging (macos)` 路径门控与 `setup-dart` 瘦身，并将本文档状态更新为“已实施”。

### 6.2 验收清单

1. **本地静态与单测验收**：
   - `dart tool/packaging/validate_packaging.dart` 通过（0 error）；
   - `flutter test test/packaging/packaging_contract_test.dart` 全部通过。
2. **实施 PR 在线验收**（PR 改动了 `.github/workflows/ci.yml`，应同时命中两个白名单）：
   - `changes` 作业在 ~3–5 秒内完成，输出 `macos_compile=true` 与 `macos_packaging=true`；
   - `Validate packaging (macos)` 使用 `dart-lang/setup-dart@v1` 完成干跑与 dmg 挂载校验，日志中不再下载 Flutter SDK 缓存，实际执行耗时明显低于改造前（目标 < 60s）；
   - `Compile (macos)` 正常完成编译通过。
3. **合入 `main` 后验收**（验证 1B）：
   - 该次 `main` 分支 `push` 触发的 CI run 中，`changes`、`Validate packaging (macos)`、`Compile (macos)` 均为 `skipped`；`Analyze & Test`、`Packaging contract`、`Web build (static)`、`Compile (windows)`、`Compile (linux)` 正常通过。
4. **无关路径 PR 验收**（验证 1A 负例）：
   - 后续首个纯 `docs/**` 或纯 `web/**` PR 上，`changes` 输出两个 `false`，`Validate packaging (macos)` 与 `Compile (macos)` 均为 `skipped`，整次 PR 的 macOS runner 申请数为 `0`。
5. **发版链路回归验收**：
   - 下一次 `workflow_dispatch`（`platform=macos`）或 tag `v*` 构建时，`Package (macos)` 与 `Smoke test (macOS)` 正常触发，且 `changes` 与 `Validate packaging (macos)` 保持 `skipped`（D10 互斥不变）。
