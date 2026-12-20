# CI 全量测试性能优化与耗时观测：实施记录

> 对应设计：[ci_test_performance_and_observability_design.md](ci_test_performance_and_observability_design.md)
> 基线：`main@2d1c1fd`（`2d1c1fdb89c045ad53e4988eb9a4bcf4fbeb6765`）
> 候选：`feat/ci-test-performance-observability`，最终代码提交 `9a889ba`（本记录随后提交）
> 实测日期：2026-12-19–20

## 1. 已实施内容

### P2 耗时观测（提交 `a5f471b`）

- `run-full-suite` 在同一个 Flutter 进程上追加 `--file-reporter=json:<本轮临时目录>`；
  临时目录写探针失败时退回原命令并记 `reporter_temp_dir_not_writable`，观测状态为
  `unavailable`。原始事件文件在解析、汇总后删除，不进入任何产物。
- `tool/ci/lib/src/timing.dart` 流式解析 `suite` / `testStart` / `testDone` / `done`，
  按 `suite.id` 归一为仓库相对路径，按 `testStart.test.id` 与 `testDone.testID` 配对，
  记录文件跨度、用例耗时和、加载/隐藏/跳过事件、未知事件、缺失字段、截断尾行和
  未配对用例；只保留计数、毫秒与仓库相对路径，不保存测试名、消息或绝对路径。
- 版本化汇总 JSON（`schema_version: 1`、`kind: test_timing_summary`）包含运行身份、
  资源（CPU 型号、nproc、并发、内存、容器 CPU/内存限额，区分 `unlimited` 与
  `unavailable` 原因）、依赖/原生缓存命中与原生重建标记、结果、最慢文件、阶段
  与观测完整性。启动和收尾在退出后读文件的口径下为 `null`，只计算同一个报告器时钟
  的用例执行区间，并单列计时外的报告分析耗时（`timing-record-analysis`）。
- `run-test-coverage` 在现有作业摘要追加总耗时、预算余量、seed、资源、缓存、最慢
  文件与完整性；独立上传 `test-timing-<run_id>-<run_attempt>`，只含汇总 JSON；
  汇总写入、上传和报告分析计时都 `continue-on-error`，仅告警，不改动测试与门禁结果。
- 只读 `timing-trend`：按事件/引用/架构/Runner 规格/容器/Flutter/并发/覆盖率参数分组，
  去重取首次尝试（重跑另列，首次失败不会被覆盖），最近 20 个完整通过样本（超预算仍
  纳入，并给出最大值和超预算次数），最近秩法（20 个时 P50 第 10 项、P95 第 19 项），
  不足 20 个不宣称达标；标注 CPU、缓存与套件规模变化。

### P1 状态机等待改造（提交 `076d2c4`）

- 删除 `_settle()` 的 26 处 750 ms 固定等待。`_RigTracker` 跟踪每个 transition 的
  effect 链，`nextState` / `nextEvent` / `waitForAnswerCalls` 在触发前注册有界完成
  信号，超时信息带原因。
- 通过 `ContestHandlerTiming` 记录类型注入 listening-timeout timer factory 和 500 ms
  发报暂停等待；`_ManualTimerScheduler` 按 499 ms → 再 1 ms 推进边界（含暂停后恢复、
  重试、B11 失败恢复等路径）。
- Esc、重复提交、换题、销毁先断言取消，再推进超过原截止点，确认没有迟到的提交、
  焦点移动或重复入库。
- 114 个用例通过；等待不再依赖墙钟时间。

### P1 音频分析改造（提交 `f63d7b8`）

分段测量（seed 7、24 s、qrn=0 的同一输入）：

| 段 | 耗时 |
| --- | ---: |
| `generateNoiseBedPcm` | 65–96 ms / 24 s 一次（48 s 一次 149 ms） |
| 窗口统计（`_windowRmsDb` 等） | 约几十 ms |
| 窄带峰值搜索 `_narrowPeakDb(pcm, 250, 2700)` | 5.59 s |

- `_bandPower` 改为一次遍历 PCM 同时推进 24 个频率的 Goertzel 递推，去掉原先每个
  频率各扫一遍 PCM 的 24 倍读取与串行依赖；`_narrowPeakDb` 从 5.59 s 降到 1.53 s，
  返回原始值逐位一致：`3.514432741648984`（前后相同）。
- `_noiseBed` 只对完全相同的 seed、时长、sampleRate、层配置复用只读 PCM；确定性
  双重生成、不同种子、48 s 事件分布与 24 s 生成性能检查仍直接调用
  `generateNoiseBedPcm`，性能检查仍真实生成数据。
- 文件内用例耗时合计从约 13.7 s 降到约 5.25 s。

### P1 Widget 帧数改造（提交 `1998093`）

以持久帧回调统计实际渲染帧数（临时插桩，未提交），四个文件共 121 个用例：

| 文件 | 改前帧数 | 改后帧数 |
| --- | ---: | ---: |
| `test/ui/main_page_layout_test.dart` | 376 | 332 |
| `test/ui/main_app/main_app_test.dart` | 355 | 251 |
| `test/ui/qso_console_test.dart` | 568 | 349 |
| `test/ui/settings_sheet_test.dart` | 220 | 220（未改） |
| **合计** | **1519** | **1152（−24.2%）** |

- `qso_console_test.dart`：删除 `_pumpConsole` 末尾与 phase-hint 循环中重复的
  `pump()`（`pumpWidget` 已构建首帧；循环后每组合少一次全树重建）。
- `main_page_layout_test.dart` / `main_app_test.dart`：对话框、抽屉、Tab 与下拉
  动画改用有界 `pump()` + `pump(400 ms)`；undo toast 按 `toastification` 默认
  600 ms 动画拆成 2 帧 + 600 ms（`pumpAndSettle` 换成显式帧）。
- 每个用例仍各自建 Provider、焦点、持久化状态与视口；断言与字体、语言、文字缩放、
  完整启动/路由/跨组件场景未改变。
- **墙钟诚实结论**：Widget 批的成对墙钟差值中位数仅 0.03 s（详见下表），落在噪声内，
  不宣称有墙钟收益；保留改动只因为它消除冗余帧且不降低覆盖。未合并测试文件（未取得
  可证明的全量收益）。

### P1 后续：状态复用与小文件合并（提交 `bc0e477`、`d2e0720`、`a442009`、`9a889ba`）

- `session_panel_end_confirm_test.dart`：5 语言 × 2 缩放 × 4 状态的 40 次整页
  `pumpWidget` 改为每个 locale/scale 只建一次 MainPage，再用 `setPhase` / `armReplay`
  依次驱动 running → paused → resuming → armed；CI 文件 span 16.0 s → 9.7 s。
- 按设计 §2.3 的“文件加载开销占主导”路线合并共享夹具小文件：122 个 `*_test.dart`
  改名为 `*_test_case.dart`，用 16 个 `*_merged_test.dart` 入口（前缀 import 调用
  各 `main()` 并放进 group）替代，`test_files` 220 → 150。`tests_passed` 保持 2145，
  `anchor_libraries` 482 不变。
- 试验后回退：logging 目录合并使版本串用例互相污染；audio 目录合并被 Flake check 捕获
  4 个 payload-to-audio 缓存用例在部分随机序下失败；`test/ui` 顶层目录合并有用例失败。
  三者均恢复原文件，仅保留通过两种子验证的 16 个合并组。
- CI（`--concurrency 4`，seed 1996369762）：全量 **179.31 s**（余量 120.69 s），
  `within_budget=true`、observability `complete`、2145 通过；`Flake check` 通过。
  同批工作前两次为 323.63 s 与 348.90 s（均 duration-gate fail）。
- 另修：`allSuites` / `debug` reporter 事件不再记为 unknown（`3d12c0f`）；CodeQL
  compiled-web-assets 关闭 diff-informed 过滤（`bc0e477` 的 security.yml 部分）；
  native warm-up / native-reuse 的 `app_info_test.dart` 路径随重命名更新（`a442009`）。

## 2. 成对测量

### 方法与环境

| 项 | 值 |
| --- | --- |
| 主机 | macOS 27.3（Darwin 27.3.0 arm64），Apple M1 Max，10 逻辑 CPU，64 GiB |
| 工具链 | Flutter 3.50.3（Framework 493b58a7f9），Dart 3.14.3 |
| 命令 | `/usr/bin/time -p flutter test --no-pub --concurrency=4 --test-randomize-ordering-seed=<seed> --reporter=json <files>` |
| 种子 | `3949801806`、`990400982`、`20261219` |
| 交替顺序 | 第 1 对 B→C，第 2 对 C→B，第 3 对 B→C |
| 预热 | 每批、每侧先执行一次同命令（不计入样本） |
| 计时口径 | `/usr/bin/time -p` 的 `real` 秒数（含 Flutter 进程启动） |
| 环境噪声 | 测量期间 1 分钟 load average 约 3.7–7.6，基线与候选中交替同一区间 |

### 状态机批（`test/contest_state_change_handler_test.dart`，114 用例）

| 对 | 种子 | 基线 s | 候选 s | 差值 s |
| --- | --- | ---: | ---: | ---: |
| 1 | 3949801806 | 30.02 | 5.79 | 24.23 |
| 2 | 990400982 | 29.39 | 5.66 | 23.73 |
| 3 | 20261219 | 29.32 | 5.65 | 23.67 |

- 差值中位数 **23.73 s**；最慢候选样本 5.79 s（最慢基线 30.02 s）；
- 报告器 `done` 累计中位：27.74 s → 3.95 s；用例耗时之和中位：25.57 s → 1.88 s。

### 音频批（`test/audio/noise_bed_test.dart`，21 用例）

| 对 | 种子 | 基线 s | 候选 s | 差值 s |
| --- | --- | ---: | ---: | ---: |
| 1 | 3949801806 | 17.15 | 8.61 | 8.54 |
| 2 | 990400982 | 17.26 | 8.77 | 8.49 |
| 3 | 20261219 | 17.28 | 8.73 | 8.55 |

- 差值中位数 **8.54 s**；最慢候选样本 8.77 s（最慢基线 17.28 s）；
- 报告器 `done` 累计中位：15.60 s → 7.12 s；用例耗时之和中位：13.78 s → 5.26 s。

### Widget 批（layout / main_app / settings_sheet / qso_console，共 121 用例）

| 对 | 种子 | 基线 s | 候选 s | 差值 s |
| --- | --- | ---: | ---: | ---: |
| 1 | 3949801806 | 11.70 | 11.67 | 0.03 |
| 2 | 990400982 | 11.20 | 11.20 | 0.00 |
| 3 | 20261219 | 11.48 | 11.17 | 0.31 |

- 差值中位数 **0.03 s**；最慢候选样本 11.67 s（最慢基线 11.70 s）；
- 该批墙钟变化在噪声内：瓶颈是每文件约 2.7 s 的加载与并行重叠，不是已消除的帧；
- 不以该批的墙钟收益作为保留依据，保留依据只有帧数下降与覆盖/随机序等价。

### 附加报告器开销对照（Widget 批，seed 3949801806）

同命令分别不加/加 `--file-reporter=json:<临时文件>`，交替三对：

| 对 | 关闭 s | 开启 s | 差值（开启−关闭）s |
| --- | ---: | ---: | ---: |
| 1 | 11.16 | 11.10 | −0.06 |
| 2 | 11.22 | 11.20 | −0.02 |
| 3 | 11.24 | 11.16 | −0.08 |

差值中位 −0.06 s，未观察到可分辨的变慢；两侧用例数与通过数一致，控制台输出仍
保留。未出现测试失败，因此保留附加报告器。

## 3. 解析边界与门禁回归

- `tool/ci/test/timing_test.dart`：交错 suite、loading/hidden/skipped 事件、未知事件、
  缺失字段、坏行与截断尾行、未配对 testStart/testDone、仓库外路径（`null` 且不泄漏），
  以及空/缺失/不可读事件文件的原因。
- `tool/ci/test/timing_cli_test.dart`：失败退出仍写汇总并保持原退出码；事件缺失为
  `unavailable`；汇总写入失败只告警且不改退出码；报告分析时间更新；trend CLI。
- `tool/ci/test/timing_trend_test.dart`：最近秩法（20 → 第 10 / 第 19 项）、最近 20 个、
  超预算样本（310 s）仍入样本并计 `over_budget_count`、首次尝试、重跑、取消、原生
  重建、缺测、分组与注释。
- `tool/ci/test/coverage_cli_test.dart` 的 300 s 边界（300,000 ms 过 / 300,001 ms 败）
  仍然通过。
- `tool/ci`：`dart analyze --fatal-infos --fatal-warnings` 无问题；`dart test` 183 个
  通过；根包 `flutter analyze --fatal-infos --fatal-warnings` 无问题。
- `preflight --fast` 通过；`preflight --pr --base-ref origin/main` 通过：
  PR diff coverage 100.0%（5/5），新文件无，整体与分支门槛不受影响。
- 全量验证与五轮变更复跑由 PR 的 CI 执行（本地改动仅含测试与 CI 工具）。

## 4. 结论与限制

- 状态机批与音频批在交替成对测量中分别取得 23.73 s / 8.54 s 的差值中位数；
  Widget 批只降低帧数（−24.2%），该批单独墙钟差值在噪声内。
- 后续状态复用与 16 组小文件合并把 CI 全量从 323.63 / 348.90 s 降到 **179.31 s**
  （150 个套件，2145 用例，seed 1996369762），300 秒门禁通过、Flake check 通过。
- P50 ≤ 210 s、P95 ≤ 270 s 是趋势目标，需要 20 个可比 CI 样本后由 `timing-trend`
  判定；本次不宣称达成，也不因单次绿色放低 300 秒门禁。
- 300 秒预算、随机种子、每 CPU 执行器、覆盖率和所有检查名称保持不变。
## 5. 测试文件合并恢复 300 秒预算余量（2026-12-21）

> 触发：PR #216 全量 323.10 s（2,495 用例 / 187 文件）超预算 23.10 s，`CI Gate` 连带失败；此前 main 推送样本 289.3 s 仅余 10.7 s。对比同规模运行，套件本身无行为回归，根因是 #206/#213 新增 37 个独立测试文件使发现文件数从 #210 合并后的 150 升到 187，叠加 runner 吞吐波动后 main 基线贴近 300 秒上限。
> 基线：`main@3da1b9d53e67a12718b930fb20cad3037f6c13a0`。候选：分支 `perf/test-suite-headroom`。

### 实施内容

- 将 123 个独立小测试文件（#206/#213 新增 33 个、既有 90 个）改名为 `*_test_case.dart`，新增 17 个 `*_merged_test.dart` 入口并扩展 3 个既有入口（training、db、contest_run）；监听复盘 UI 拆为 detail、detail_controls、history、blind 四个入口，避免单文件串行化尾部。
- 发现的测试文件数 **187 → 81**；用例数保持 2,493（main 基线，PR #216 为 2,495）。未跳过用例、未删断言、未改动计时边界、随机种子或并发配置。
- 为隔离同进程全局状态，以下文件保留独立入口：`test/audio/payload_to_audio_cache_test.dart`（已知随机序缓存污染）、`test/platform/crash/crash_reporter_native_test.dart` 与 `test/platform/logging/log_bootstrap_native_test.dart`（同 isolate 会污染 HTTP mock / 启动阶段状态）、`test/logging/log_session_test.dart`、`test/logging/crash_payload_test.dart`、`test/logging/crash_payload_offline_test.dart`（`PackageInfo` 版本串单例）、`test/share_payload_difficulty_test.dart` 及 4 个未合并的新文件。
- `test/platform/compute_pool_test_case.dart` 一处堆栈断言随文件改名同步为 `compute_pool_test_case.dart`，断言目标不变。
- 随机序验证：20 个合并入口在种子 `990400982`、`20261219`、`1891782605`、`123456`、`7777777` 上共 1,440 个用例全部通过；全量本地种子 `3949801806` 通过 2,493 个用例。

### 成对测量

环境：macOS arm64（Apple M1 Max，10 逻辑 CPU，64 GiB），Flutter 3.50.3 / Dart 3.14.3；命令 `flutter test --no-pub --concurrency=4 --test-randomize-ordering-seed=<seed> --reporter=json`。定向批为原 126 个文件（1,440 用例）对 20 个合并入口（1,440 用例），每侧预热一次，第 1 对 B→C、第 2 对 C→B、第 3 对 B→C。本机 `flutter test` 完成后进程不退出，计时在 JSON 报告器 `done` 事件到达时记录（同时给出 `done_ms` 与含进程启动的墙钟秒数）：

| 对 | 种子 | 基线墙钟 s | 候选墙钟 s | 差值 s | 基线 `done_ms` | 候选 `done_ms` |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 1 | 3949801806 | 48.90 | 25.67 | 23.23 | 47,121 | 24,376 |
| 2 | 990400982 | 48.72 | 25.87 | 22.85 | 46,902 | 24,556 |
| 3 | 20261219 | 48.74 | 25.56 | 23.18 | 46,968 | 24,261 |

- 墙钟差值中位数 **23.18 s**（−47.4%）；最慢候选样本 25.87 s（最慢基线 48.90 s）。
- 本地全量（seed `3949801806`）：基线 187 文件 2,493 用例 `done_ms` 88,863 / 墙钟 90.74 s；候选 81 文件 2,493 用例 `done_ms` 64,067 / 墙钟 65.70 s（−24.8 s / −27.3%）。
- 限制：本地结果用于对照实验；CI 实际全量耗时以 PR 的 `test-timing-<run_id>-<run_attempt>` 产物为准。P50 ≤ 210 s / P95 ≤ 270 s 为 20 个可比样本后的趋势目标，单次绿色不代表目标达成。
