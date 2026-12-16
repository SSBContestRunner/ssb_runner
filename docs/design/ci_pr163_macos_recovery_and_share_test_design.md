# PR #163 CI 稳定性根因分析与双轨自愈方案（macOS Runner 自动恢复与 Share UI 测试去竞态）

> **状态**：代码已实施（2026-12-16，双轨交付；轨 1 面向 `main`、轨 2 面向 `release/v0.5.0`，待 PR 验证合入）
>
> **日期**：2026-12-16
>
> **基线**：`main@f4f9749`（轨 1 目标基线）与 `release/v0.5.0@774e7b5`（轨 2 目标基线）
>
> **关联 PR / Run**：
> - [PR #163](https://github.com/SSBContestRunner/ssb_runner/pull/163)（`release/v0.5.0` → `main`）
> - 当前 HEAD `774e7b5`：`Packaging Verification` Run [`49811063205`](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49811063205)（`Validate packaging (macos)` Job `153468604459` 排队 901s、0 steps 取消）、`CI` Run [`49811063123`](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49811063123)（全 7 作业最终通过，其中 `Compile (macos)` 排队 304s 后在第 2 轮重试获得机器）、`Flake check` Run [`49811063125`](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49811063125)（通过）、`Security` Run [`49811063352`](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49811063352)（通过）
> - 同 PR 前两次提交：`41800d5` `CI` Run [`49801683322`](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49801683322) 与 `fee71e6` `CI` Run [`49787574220`](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49787574220)（`Test & Coverage` / `changed-tests` 连续两次挂在 [`test/share_ui_test.dart`](../../test/share_ui_test.dart)）
> - 其他同模式超时证据：`49794636463`（`feat/in-app-update` `Compile (macos)` 排队 901s 取消）、`49340725074` 与 `49336447053`（`Validate packaging (macos)` 排队 901s / 900s 取消）
>
> **关联文档**：[CI macOS Runner 队列降载技术方案](./ci_macos_queue_reduction_design.md)（一期降载方案） · [CI 本地预检与静态分析防复发加固方案](./ci_preflight_and_static_analysis_hardening_design.md) · [CI 工作流拆分方案](./ci_workflow_split_design.md) · [CI Run 43702798064 失败分析](../research/ci-run-43702798064-failure-analysis.md)

---

## 0. 结论摘要与双轨交付策略（选项 2）

PR #163（`release/v0.5.0` → `main`）近三轮提交连续变红，并非单一偶发问题，而是由 **1 个正在直接标红的基础设施根因** 与 **1 个此前连续两次打红 PR、本轮仅侥幸通过的测试竞态定时炸弹** 共同构成。

| # | 根因类别 | 直接表现与证据 | 一劳永逸修复模块 | 交付轨道 |
|---|---|---|---|---|
| 1 | GitHub `macos-latest` (`macos-26-arm64`) 托管池容量分配超时 + 长生命周期发版 PR 放大 | `774e7b5` 上 `Validate packaging (macos)` 排队 901s、0 steps 取消；2026-12-14 至 12-16 非取代干跑超时率仍达 **21.4%（3/14）** | **模块 B（轨 1）**：`workflow_run` 自动自愈工作流 `.github/workflows/macos-runner-recovery.yml` + 5 重门禁决策脚本 `tool/ci/recover_macos_runner.py` + 单元测试 `tool/ci/test_recover_macos_runner.py` | **先合入 `main`**（立即生效） |
| 2 | [`test/share_ui_test.dart`](../../test/share_ui_test.dart) 使用固定壁钟睡眠赌 1080×1440 离屏 PNG 渲染与字体加载完成 | `41800d5` 与 `fee71e6` 均在 `changed-tests`（112 文件、`shards=4` 并发压测）第 1 轮失败（L342 `copiedPng == null` / L609 Toast 未出现） | **模块 A（轨 2）**：改用 `Completer` 事件完成信号 + `_pumpUntil` 带上限条件等待 + 显式加载字体后 `pumpAndSettle` | **合入 `release/v0.5.0`** |

### 为什么采用“选项 2（双轨交付）”而非合进同一分支？

1. **GitHub Actions `workflow_run` 的分支生效规则**：GitHub Actions 规定 `workflow_run` 事件**仅执行默认分支（`main`）上的工作流定义**。如果仅把 `.github/workflows/macos-runner-recovery.yml` 合进 `release/v0.5.0`，在 PR #163 合入 `main` 之前它不会自动触发；只有先通过独立小 PR 合入 `main`，自愈机制才能**当天立即覆盖 PR #163（`release/v0.5.0`）以及所有在途 PR 和发版流水线**。
2. **零合并冲突证明**：
   - 轨 1 新增的 3 个文件（`.github/workflows/macos-runner-recovery.yml`、`tool/ci/recover_macos_runner.py`、`tool/ci/test_recover_macos_runner.py`）在 `release/v0.5.0` 上**不重复新增也不做修改**。
   - 轨 2 仅修改 `release/v0.5.0` 上的 [`test/share_ui_test.dart`](../../test/share_ui_test.dart)（以及本文档与跨文档链接状态）。
   - 以 `main` 与 `release/v0.5.0` 的共同祖先 `362526b` 为三方合并基线，未来 PR #163 squash-merge 合入 `main` 时，Git 自动保留轨 1 新增的 3 个文件与轨 2 的测试修复，**文件集合完全不相交，100% 零合并冲突**，且 PR #163 的 diff 保持干净聚焦于 `v0.5.0` 发布内容。

---

## 1. PR #163 全量现状与实证诊断

### 1.1 HEAD `774e7b5` 全量 Workflow 状态

针对 `release/v0.5.0@774e7b5`（`feat(update): implement signed in-app desktop updates (#175)`），GitHub Actions 共触发 4 条工作流：

| Workflow | Run ID | 状态 / 结论 | 起止时间（UTC） | 关键细节 |
|---|---|---|---|---|
| **Packaging Verification** | [`49811063205`](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49811063205) | **`failure`** | `13:44:52Z` → `14:00:50Z` | `Packaging contract`、`Validate packaging (linux)`、`Validate packaging (windows)` 均在 13:46 前 `success`；**`Validate packaging (macos)`（Job `153468604459`）自 `13:45:48Z` 排队至 `14:00:49Z`（901s）直接 `cancelled`（0 steps）** |
| **CI** | [`49811063123`](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49811063123) | **`success`** | `13:44:52Z` → `14:20:02Z` | `Static Analysis`、`Test & Coverage`、`Code Quality (SonarQube Cloud)`、`Web build (static)`、`Compile (linux)`、`Compile (windows)`、`Compile (macos)` 最终全过；其中 `Compile (macos)` 在 `14:01:56Z` 入队，排队 **304s** 至 `14:07:00Z` 第 2 轮重试才拿到机器 |
| **Flake check** | [`49811063125`](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49811063125) | **`success`** | `13:44:52Z` → `14:06:58Z` | 20 轮随机排序重放全部通过 |
| **Security** | [`49811063352`](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49811063352) | **`success`** | `13:44:52Z` → `13:54:03Z` | CodeQL / OSV-Scanner / Dependency freshness 全部通过 |

**结论**：`774e7b5` 的全部代码、测试、安全与跨平台编译均已通过，**唯一标红阻塞项是 `Packaging Verification / Validate packaging (macos)` 在未分配到托管 runner 的情况下被 900s 硬上限取消**。

### 1.2 一期降载落地后的 20 次实证统计（2026-12-14 至 12-16）

尽管仓库已于 2026-12-09 实施 [ci_macos_queue_reduction_design.md](./ci_macos_queue_reduction_design.md)（路径门控、`setup-dart` 瘦身至 ~1 分钟、移除普通分支 `push` 重复编译），近 20 次运行数据表明 macOS 池容量超时依然高频存在：

| 工作流 | 统计范围 | 有效触发数（排除 `skipped`） | 成功 | 新提交并发取代 | 900s 分配超时取消（0 steps） | 有效基础设施失败率 |
|---|---|---|---|---|---|---|
| `Packaging Verification` | 近 20 次含 `macos` 触发的运行（共 15 次非跳过） | 15 | 11 | 1（`49336238715`） | **3**（`49811063205`、`49340725074`、`49336447053`） | **3 / 14 = 21.4%** |
| `CI` | `Compile (macos)` 近期样本 | — | — | — | `49794636463`（`feat/in-app-update` 901s 取消）；`49811063123`（排队 304s 险过） | 高峰期同样触发 900s 硬上限 |

### 1.3 PR #163 前两轮连续失败记录（`41800d5` 与 `fee71e6`）

在 `774e7b5` 之前，PR #163 连续两次在 `CI / Test & Coverage` 标红，且每次都在 **全量测试通过** 之后挂在 `changed-tests`（112 个变更测试文件、`shards=4` 并发、Round 1/5、`357 passed, 1 failed`）：

| 提交 | CI Run | `full-suite` | `changed-tests` 失败点 |
|---|---|---|---|
| `41800d5` | [`49801683322`](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49801683322) | `pass`（226.26s） | [`test/share_ui_test.dart#L342`](../../test/share_ui_test.dart#L342)：`expect(copiedPng, isNotNull)` 失败（实际为 `<null>`） |
| `fee71e6` | [`49787574220`](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49787574220) | `pass`（281.11s） | [`test/share_ui_test.dart#L609-L614`](../../test/share_ui_test.dart#L609-L614)：未找到 Toast 文案 `'Copying an image is unavailable here; use Save PNG instead.'` |

---

## 2. 根因深度剖析

### 2.1 macOS 托管池容量超时与长生命周期发版 PR 放大效应

1. **平台侧不可抗力（GitHub Hosted `macos-arm64` 池）**：
   - Job `153468604459` 返回 GitHub 官方两条 Annotation：
     - `notice`：`Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times.`
     - `failure`：`The job was not acquired by Runner of type hosted even after multiple attempts`
   - 调度器以约 300s 间隔重试 3 次，满 900–901s 自动取消且 0 steps 执行。
2. **长生命周期发版 PR（#163）的放大效应**：
   - 经过多轮开发合入后，PR #163（`release/v0.5.0` → `main`）的累积 diff 已包含 `pubspec.yaml`、[`.github/workflows/packaging.yml`](../../.github/workflows/packaging.yml) 以及 `macos/Runner.xcodeproj/project.pbxproj`。
   - 根据 [.github/workflows/packaging.yml#L87-L94](../../.github/workflows/packaging.yml#L87-L94) 与 [.github/workflows/ci.yml#L112-L123](../../.github/workflows/ci.yml#L112-L123)，只要 PR diff 中包含上述路径，**后续往 `release/v0.5.0` 合入的每一个子 PR 都会同时申请 `Validate packaging (macos)` 与 `Compile (macos)` 两台 macOS runner**。
   - 若单台 macOS runner 获取超时的概率约为 $p \approx 21.4\%$，则每次向 `release/v0.5.0` 合并至少撞红 1 个 macOS 检查的概率为 $1 - (1 - p)^2 \approx 38.2\%$。
3. **为什么更换 Runner 标签或自建 Runner 无法作为首选治本手段？**
   - `Validate packaging (macos)` 真实调用 `appdmg` / `hdiutil` 生成 `.dmg`，`Compile (macos)` 真实调用 `xcodebuild`，均无法迁出 macOS。
   - GitHub 的容量通知覆盖整个 **macOS arm64 标准池**，`macos-15` 同受 arm64 资源池限制且将于 **2027-08-02** 进入弃用周期（**2027-11-29** 彻底下线）。
   - `macos-15-intel` 在本仓库提交 `22d2ebdd` 中已留有“间歇性无日志假死至超时取消”的历史教训，且 Intel runner 也将随 macOS 15 一并于 2027 年底退场。
   - 在公开仓库为任意 PR 挂载常驻自建 macOS runner 会引入不可接受的不可信代码执行（RCE）安全风险（已在 [ci_macos_queue_reduction_design.md](./ci_macos_queue_reduction_design.md#L194) §5 明确否决）。
   - 因此，在一期降载之外，落实 [ci_macos_queue_reduction_design.md](./ci_macos_queue_reduction_design.md#L195) §5 预留的 **“`workflow_run` 自动重试 watcher”** 是兼顾零基础设施成本、零安全风险与高可用性的必然选择。

### 2.2 `test/share_ui_test.dart` 固定壁钟睡眠竞态

1. **生产代码真实异步链路**：
   - 在 [`lib/ui/share/share_session_dialog.dart#L105-L171`](../../lib/ui/share/share_session_dialog.dart#L105-L171) 中，点击“复制图片”或“保存 PNG”分别触发 `_copyImage` / `_savePng`：
     1. 置 `_exporting = true`；
     2. `await loadAppFontsForLocale(_language.locale)`；
     3. `await _buildPainter(payload).renderPng()`——在测试真实异步环境下执行 **1080×1440 离屏 `Picture.toImage` 光栅化与 PNG 编码**；
     4. `await widget.actions.copyPng(bytes)`（或 `savePng`）；
     5. `_showToast(...)` 挂载提示框；
     6. `finally` 置 `_exporting = false`。
   - 切换分享海报语言时，[`lib/ui/share/share_session_dialog.dart#L247-L250`](../../lib/ui/share/share_session_dialog.dart#L247-L250) 通过 `unawaited(_ensurePosterFonts(next))` 在后台加载对应字集。
2. **测试文件中的 4 处固定壁钟盲等**：
   - [`test/share_ui_test.dart#L337-L343`](../../test/share_ui_test.dart#L337-L343)：点击 `shareCopyImageButton` 后 `tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)))` → 立即 `expect(copiedPng, isNotNull)`（在 `49801683322` 失败）。
   - [`test/share_ui_test.dart#L345-L350`](../../test/share_ui_test.dart#L345-L350)：点击 `shareSavePngButton` 后盲等 `250ms` → 立即 `expect(savedName, ...)`。
   - [`test/share_ui_test.dart#L587-L591`](../../test/share_ui_test.dart#L587-L591)：切换到 `日本語` 后盲等 `100ms`。
   - [`test/share_ui_test.dart#L601-L614`](../../test/share_ui_test.dart#L601-L614)：点击 `shareCopyImageButton` 后盲等 `250ms` → 立即断言 `find.text('Copying an image is unavailable here; use Save PNG instead.')`（在 `49787574220` 失败）。
3. **为什么 `full-suite` 常过而 `changed-tests` 连败？**
   - `changed-tests` 在 PR #163 上以 **`shards=4`** 在 2 vCPU 的 GitHub Linux 容器上并发运行 4 个 `flutter test` 进程（共 112 个变更测试文件），同时还可能并行执行其他作业。CPU 与图形光栅化线程高竞争下，1080×1440 离屏 PNG 渲染极易超过 250ms，固定睡眠直接抢跑导致断言失败。
4. **全仓 `runAsync` 审计结论**：
   - 检索全仓 `test/` 下所有 `runAsync` 调用后确认：[`test/share_ui_test.dart`](../../test/share_ui_test.dart) 是**唯一**使用固定壁钟 `Future.delayed` 赌异步 UI 渲染完成时间的测试文件。仓库其他类似测试均已采用状态轮询或直接 `await` 真实 Future（如 [`test/ui/settings_sheet_actions_test.dart#L113-L144`](../../test/ui/settings_sheet_actions_test.dart#L113-L144) 的 `_pumpUntil` 与 [`test/ui/session_panel_controls_test.dart#L241-L247`](../../test/ui/session_panel_controls_test.dart#L241-L247) 的 `_waitForStart`）。

---

## 3. 轨 1 设计：托管 macOS Runner 分配超时自动自愈（PR → `main`）

### 3.1 工作流设计（`.github/workflows/macos-runner-recovery.yml`）

- **工作流名称**：`name: macOS Runner Recovery`
- **触发器**：
  ```yaml
  on:
    workflow_run:
      workflows:
        - CI
        - Packaging Verification
        - Release Desktop
      types: [completed]
  ```
- **最小权限边界**：
  - 顶层声明 `permissions: { contents: read }`；
  - 唯一作业 `recover` 显式提升为：
    ```yaml
    permissions:
      actions: write
      checks: read
      contents: read
    ```
- **并发与短路过滤**：
  - `concurrency`: `group: macos-runner-recovery-${{ github.event.workflow_run.id }}`，`cancel-in-progress: false`（确保同一个失败 run 的恢复流程不被意外中断，也不会跨 run 互相阻塞）。
  - Job 级 `if`:
    ```yaml
    if: >-
      github.event.workflow_run.conclusion == 'failure' ||
      github.event.workflow_run.conclusion == 'cancelled'
    ```
    所有 `success` / `skipped` 的正常完成事件在队列入口直接跳过，**零 runner 消耗**。
- **执行环境与步骤**：
  - `runs-on: ubuntu-latest`、`timeout-minutes: 5`（轻量且几乎无排队；单次恢复仅消耗 ~1 分钟免费 Linux 配额，零 macOS 消耗）。
  - Step 1：使用与 [`ci.yml`](../../.github/workflows/ci.yml) 一致的固定 SHA 检出默认分支（`main`）：
    ```yaml
    - name: Checkout
      uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
    ```
    **严禁**检出 `github.event.workflow_run.head_sha` 或执行任何来自 PR/Fork 的脚本。
  - Step 2：通过 `env:` 传递上下文元信息（禁止将 `${{ github.event.workflow_run.* }}` 直接拼接进 `run:` shell 代码），执行 `python3 tool/ci/recover_macos_runner.py`。
- **与 `main` 既有门禁的集成**：
  - `origin/main@f4f9749` 上的 [`.github/actions/run-static-analysis/action.yml`](../../.github/actions/run-static-analysis/action.yml) 已自动扫描所有 `.github/workflows/*.yml`（`actionlint v1.7.7`）、`tool/` 下所有 Python 脚本（`ruff==0.17.7` `check` + `format --check`）及 `tool/ci/test_*.py`（`python3 -m unittest discover -s . -p 'test_*.py'`）。轨 1 无需改动任何现有工作流即可原生纳入全量静态与单测保护。

### 3.2 决策与执行脚本（`tool/ci/recover_macos_runner.py`）

采用纯 Python 标准库（`argparse`、`dataclasses`、`json`、`os`、`sys`、`time`、`urllib.error`、`urllib.request`）实现，风格对齐同目录 [`tool/ci/check_sonar_gate.py`](../../tool/ci/check_sonar_gate.py) 与 [`tool/ci/check_binary_size.py`](../../tool/ci/check_binary_size.py)。核心决策引擎注入可替换端口（`api_client` / `opener`、`sleep_fn`），实现无网络、无真实等待的 100% 确定性单元测试。

执行 **5 重严格门禁**，任一门禁不满足即安全跳过并向 `$GITHUB_STEP_SUMMARY` 输出明确原因：

| 门禁序号 | 检查内容与 API 调用 | 拦截目标 | 放行条件 |
|---|---|---|---|
| **1. 结论门禁** | 检查 `WORKFLOW_CONCLUSION`（`failure` / `cancelled`） | 正常通过、跳过或未知终态 | `conclusion in {"failure", "cancelled"}` |
| **2. 尝试次数上限** | 检查 `WORKFLOW_RUN_ATTEMPT < max_attempts`（默认 `max_attempts = 3`，即最多自动重跑 2 次） | 防止平台长期故障引发无限重试风暴 | `1 <= run_attempt < 3`（将 21.4% 失败率降至 $0.214^3 \approx 0.98\%$） |
| **3. 新鲜度门禁（防复活过期 Run）** | ① `GET /repos/{owner}/{repo}/actions/workflows/{workflow_id}/runs?branch={head_branch}&event={event}&per_page=20`，过滤同 `head_branch` 与 `event`，检查是否存在 `id > run_id` 的更新 run；<br>② 若 `event == "pull_request"`，调用 `GET /repos/{owner}/{repo}/actions/runs/{run_id}` 读取 `pull_requests`（并在必要时按 `GET /repos/{owner}/{repo}/pulls/{pr_number}` 核对），确认至少存在一个仍为 `open` 且 `head.sha == workflow_run.head_sha` 的关联 PR | 绝不复活已被新 push 取代、已合入或已关闭 PR 的旧运行 | 当前 `run_id` 为同分支同事件最新 run，且对 `pull_request` 而言关联 PR 仍打开且 `head.sha` 一致 |
| **4. 精确作业与 Annotation 指纹门禁** | ① 分页拉取当前 attempt 全量作业：`GET /repos/{owner}/{repo}/actions/runs/{run_id}/attempts/{run_attempt}/jobs?per_page=100`；<br>② 若任意 job `conclusion in {"failure", "timed_out", "action_required"}` → 立即跳过（真实编译/测试/打包错误）；<br>③ 若任意 job `conclusion == "cancelled"` 且 `len(job.get("steps") or []) > 0` → 立即跳过（已拿到机器运行后才被人工或超时取消）；<br>④ 收集候选集：`conclusion == "cancelled"` 且 `steps == []` 且 `not job.get("runner_name")`；若为空则跳过；<br>⑤ 对候选集中**每一个** job 调用 `GET /repos/{owner}/{repo}/check-runs/{job_id}/annotations`，校验其 annotations 中必须存在 `message` 包含 `"The job was not acquired by Runner of type hosted"` 的记录；若存在任一零步骤取消作业缺少该指纹，视为混合取消原因并跳过（注：`success`、`skipped`、`neutral` 作业均不阻断，确保下游因 macOS 取消而被跳过的 job 如 `release` 不影响恢复） | 100% 杜绝误重试代码错误、真实超时或人工手动取消 | 非正常作业全部为零步骤未分配取消，且 100% 命中 GitHub 托管池未分配指纹 |
| **5. 退避与精准重跑** | ① 调用 `sleep_fn(backoff_seconds)`（默认 **60s**，CLI 可配），避开 GitHub 后端状态落盘竞态与瞬时池拥堵；<br>② 调用 `POST /repos/{owner}/{repo}/actions/runs/{run_id}/rerun-failed-jobs` | 只重跑未拿到 runner 的失败/取消 macOS 作业，保留全部已通过的 Linux / Windows / Test & Coverage / SonarQube 成果 | 返回 `201 Created` 记为 `rerun_triggered`；若因并发已被人工重跑或权限限制返回 `403`/`409`/`422`，记录结构化跳过原因与诊断日志并正常退出，避免次生假告警 |

### 3.3 单元测试矩阵（`tool/ci/test_recover_macos_runner.py`）

采用 `unittest`（零第三方依赖）覆盖以下全部路径与边界分支：

1. **三类受监控工作流 Happy Path**：分别模拟 `Packaging Verification`、`CI`、`Release Desktop` 中 macOS 作业 `cancelled` + `steps=[]` + 命中 `"The job was not acquired by Runner of type hosted"`，其余作业为 `success` / `skipped`（含 `release` 被跳过场景），验证调用 `sleep_fn(60)` 一次并触发 `POST .../rerun-failed-jobs`。
2. **尝试次数上限拦截**：`run_attempt == 3` 时不拉取多余 API 或直接短路跳过（`max_attempts_reached`）。
3. **非失败/取消结论拦截**：`conclusion == "success"` 等跳过。
4. **过期运行拦截**：同分支同事件存在 `id > run_id` 的更新 run → `superseded_by_newer_run`。
5. **PR 状态漂移拦截**：`event == "pull_request"` 且关联 PR 已关闭，或 PR 当前 `head.sha` 已推进 → `pr_closed_or_moved`。
6. **真实失败绝不误重试**：同次运行存在 `Test & Coverage` `failure` 即使 `Validate packaging (macos)` 也 `cancelled` → `has_real_job_failure`。
7. **运行中人工取消/超时拦截**：`cancelled` 但 `steps` 非空（或 `runner_name` 非空）→ `cancelled_after_start`。
8. **并发取消/无指纹拦截**：`cancelled` 且 `steps == []` 但 annotations 为空或仅含其他提示 → `missing_unacquired_annotation`；多个 `cancelled` 零步骤作业中仅部分命中指纹 → `mixed_cancellation_reasons`。
9. **全成功/无未分配取消作业拦截**：未找到符合条件的候选 job → `no_unacquired_cancelled_jobs`。
10. **分页与容错边界**：`jobs` 超过 100 条触发 `Link` / 页码分页拉取；`rerun-failed-jobs` 返回 HTTP `409` / `403` / `422` 时优雅记录摘要而退出码为 0；5xx 网络异常抛出明确错误。
11. **Step Summary 输出验证**：校验写入 `$GITHUB_STEP_SUMMARY` 的 Markdown 包含 Run ID、Attempt、决策结论与涉及作业名。

### 3.4 安全与兼容性边界

- **Fork PR 安全性**：`workflow_run` 运行在默认分支 `main` 上下文且持有 `actions: write`，但工作流**既不检出 PR 代码也不执行任何 PR 产物**，仅通过环境变量读取受控元数据与调用只读查询 + `rerun-failed-jobs` API，彻底免疫 `pwn request` 攻击面。
- **既有契约兼容性**：不修改 [`ci.yml`](../../.github/workflows/ci.yml)、[`packaging.yml`](../../.github/workflows/packaging.yml) 与 [`release.yml`](../../.github/workflows/release.yml) 的任何作业名、触发条件或脚本引用，100% 兼容 [`tool/packaging/packaging_contract.dart`](../../tool/packaging/packaging_contract.dart)、`Protect main` 必需检查语义与决策 D1 / D10。

---

## 4. 轨 2 设计：消除 `test/share_ui_test.dart` 固定壁钟睡眠竞态（PR → `release/v0.5.0`）

### 4.1 改造原则

1. **消灭任意固定毫秒睡眠**：禁止用 `Future<void>.delayed(Duration(milliseconds: 250))` 或 `100ms` 猜测真实离屏光栅化或字体加载耗时。
2. **事件信号 + 带上限条件泵帧**：复用仓库既有模式（参考 [`test/ui/settings_sheet_actions_test.dart#L113-L144`](../../test/ui/settings_sheet_actions_test.dart#L113-L144)），在 `test/share_ui_test.dart` 中引入文件内局部辅助函数 `_pumpUntil`（基于真实时间上限 `timeout = const Duration(seconds: 10)`，轮询间隔 `20ms` 并穿插 `tester.pump()`）与 `Completer` 回调信号。
3. **合规守卫**：
   - 保持 [`tool/ci/static_checks.yaml`](../../tool/ci/static_checks.yaml) 要求的 `test_quality`（`min_assertion_ratio >= 1.5`、`require_assertion_per_test`、禁止在非 `test/logging/**` 断言日志文本）；
   - 保持 `hygiene`（禁止位置布尔参数、禁止显式 `dynamic`）与 `page_width: 80` 格式化；
   - 不删减任何已有业务断言，确保测试语义等价且更严格。

### 4.2 4 处具体改造点

1. **用例 `ShareSessionDialog triggers all 5 sharing actions and privacy/VS switches`**（[`test/share_ui_test.dart#L298-L351`](../../test/share_ui_test.dart#L298-L351)）：
   - **Copy PNG（L337–L343）**：
     - 在 `ShareSessionActions.copyPng` 注入回调中完成 `final copyDone = Completer<void>();`（在赋完 `copiedPng = bytes;` 后 `if (!copyDone.isCompleted) copyDone.complete();`）。
     - 点击 `shareCopyImageButton` 后，通过 `_pumpUntil(tester, () => copyDone.isCompleted, ...)` 交替执行真实事件循环与 `tester.pump()`（不能在 `tester.runAsync` 中直接等待 Completer，否则 fake-async 侧继续执行会被饿死）等待真实 `renderPng()` 与 `copyPng` 回调完成；随后调用 `await tester.pumpAndSettle()` 驱动 Toast 与按钮 `_exporting` 状态重置，再断言 `expect(copiedPng, isNotNull)` 与 `expect(copiedPng!.length, greaterThan(1000))`。
   - **Save PNG（L345–L350）**：
     - 同理为 `ShareSessionActions.savePng` 绑定 `final saveDone = Completer<void>();`。
     - 点击 `shareSavePngButton` 后通过 `_pumpUntil(tester, () => saveDone.isCompleted, ...)` 等待回调完成，再 `await tester.pumpAndSettle()`，最后断言 `savedName`。
2. **用例 `ShareSessionDialog switches theme/language and surfaces unsupported copy status`**（[`test/share_ui_test.dart#L557-L615`](../../test/share_ui_test.dart#L557-L615)）：
   - **切换语言至 `日本語`（L587–L591）**：
     - 删除 `Future<void>.delayed(const Duration(milliseconds: 100))`。
     - 点击 `find.text('日本語').last` 并 `await tester.pump()` 后，直接 `await tester.runAsync(() => loadAppFontsForLocale(const Locale('ja')))`，再 `await tester.pumpAndSettle()`，确定性等待日文字体加载与海报重绘完成。
   - **不支持复制图片时的降级 Toast（L601–L614）**：
     - 在 `ShareSessionActions.copyPng` 注入回调中完成 `final unsupportedCopyDone = Completer<void>();`。
     - 点击 `shareCopyImageButton` 后，先通过 `_pumpUntil(tester, () => unsupportedCopyDone.isCompleted, ...)` 等待回调完成；再使用 `_pumpUntil` 等待 `find.text('Copying an image is unavailable here; use Save PNG instead.')` 出现在 widget 树中（含短促 `pumpAndSettle()`），最后执行 `expect(..., findsOneWidget)`。

### 4.3 压力与门禁验证方法

1. 本地高并发随机序压测（模拟 CI `changed-tests` 4-shard 并发 CPU 争抢）：
   ```bash
   for i in $(seq 1 10); do
     flutter test --test-randomize-ordering-seed random test/share_ui_test.dart
   done
   ```
   必要时同时起 4 个后台 `flutter test test/share_ui_test.dart` 进程模拟 4-shard 并发，确认零超时、零竞态。
2. 推送前严格执行 `preflight --pr --base-ref origin/release/v0.5.0`（覆盖 `dart format`、`flutter analyze --fatal-infos --fatal-warnings`、`static_checks.dart` 与 `PR diff >= 95%` 覆盖率校验）。

---

## 5. 实施顺序、立即解阻操作与验收清单

### 5.1 立即解阻 PR #163 当前标红（无需等待合并）

对已全部通过代码编译与测试的 Run `49811063205` 直接执行失败作业重跑，使 PR #163 立即转绿：

```bash
gh run rerun 49811063205 --repo SSBContestRunner/ssb_runner --failed
```

### 5.2 分阶段实施与验收清单

| 阶段 | 分支与基线 | 交付内容 | 验收标准 |
|---|---|---|---|
| **阶段 1（轨 1：PR → `main`）** | 基于 `origin/main` 建独立 linked worktree 分支 `ci/macos-runner-recovery` | `.github/workflows/macos-runner-recovery.yml`、`tool/ci/recover_macos_runner.py`、`tool/ci/test_recover_macos_runner.py` | ① 本地通过 `ruff check tool`、`ruff format --check tool`、`python3 -m unittest discover -s tool/ci -p 'test_*.py'`、`actionlint` 及 `preflight --pr --base-ref origin/main`；<br>② PR 在 `main` CI 全绿并合入后，立即对 `release/v0.5.0`（PR #163）及所有后续 PR 生效 |
| **阶段 2（轨 2：PR → `release/v0.5.0`）** | 基于 `origin/release/v0.5.0` 建独立 linked worktree 分支 `fix/share-ui-test-deterministic-sync` | [`test/share_ui_test.dart`](../../test/share_ui_test.dart) 确定性同步改造 + 更新本文档与 [ci_macos_queue_reduction_design.md](./ci_macos_queue_reduction_design.md) 状态 | ① 10 轮随机排序 + 4 进程并发压测 `test/share_ui_test.dart` 100% 通过；<br>② `preflight --pr --base-ref origin/release/v0.5.0` 全过；<br>③ 合入 `release/v0.5.0` 后，PR #163 `changed-tests` 彻底消除 `share_ui_test` 随机变红 |
| **阶段 3（PR #163 合入 `main`）** | `release/v0.5.0` → `main` | 合并整个 `v0.5.0` 发布分支 | ① 轨 1 新增文件与轨 2 变更文件零合并冲突；<br>② 合入后 `main` 完整保留 `macos-runner-recovery.yml` 与脚本，自愈能力长期延续 |
