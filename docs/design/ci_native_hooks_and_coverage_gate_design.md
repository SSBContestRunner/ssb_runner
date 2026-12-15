# CI 原生构建预热与覆盖率门禁修复方案

> **状态**　待实施，本文仅记录调查结果和技术方案。
>
> **基线**　2026-12-15，`release/v0.5.0@be834d4`。调查对象为 [PR #167](https://github.com/SSBContestRunner/ssb_runner/pull/167) 的 `f557016`，另分析发布 [PR #163](https://github.com/SSBContestRunner/ssb_runner/pull/163) 相对 `main@362526b` 的覆盖率缺口。
>
> **关联设计**　[严格质量门禁](quality_gates_strict.md) · [实施方案](quality_gates_strict_implementation_design.md) · [覆盖率与静态分析](ci_coverage_and_static_analysis_design.md)

## 1. 决策摘要

保留单次全量测试 **300 秒**、Dart 差异行 **95%**、新文件 **100%**、分支 **90%**、总体 **97%**、全部目录下限和现有 Sonar 门禁。差异行仍从 5 条可测行起阻断。阈值以 [coverage_thresholds.yaml](../../tool/ci/coverage_thresholds.yaml) 为准。

| 问题 | 决策 | 验收信号 |
|---|---|---|
| 原生插件预热成功后再次编译 | 在计时前验证构建结果可复用，给重建次数设上限 | 冷、热缓存下计时窗口内均无原生编译 |
| 超出预算后丢失覆盖率 | 分开记录测试、耗时、报告和复跑结果，最后统一判定 | 测试通过但超时仍能查看有效报告，作业保持失败 |
| Sonar 缺少 Dart 输入仍发布覆盖率 | 上传和消费两端校验同一份过滤后 LCOV | 缺失或损坏时明确失败，禁止发布不完整扫描 |
| 变更测试漏跑 | 提前验证基准提交，检查 Git 退出状态，覆盖根目录测试 | #167 的 5 个变更文件均进入 5 轮复跑 |
| 一次性 CN 语音生成脚本触发安全告警 | 从 #167 移除该脚本，保留已生成的语音资源和通用转码工具 | 99 个片段可打包，Sonar 复扫不再报告该问题 |
| 发布分支新增文件未全覆盖 | 在 #163 对应分支单独补齐场景 | 以发布 PR 的实际基准重新计算并达到 100% |

## 2. 故障证据

### 2.1 全量测试通过，计时步骤失败

[Run 49540834957 的测试日志](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49540834957/job/152529268854) 显示 1,582 个测试通过。脚本随后判定 326 秒超过 300 秒并退出。静态分析和[独立 Flake check](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49540834895) 均通过。Web、Windows、Linux、macOS 因依赖失败而跳过，尚无这些构建的结果。

| UTC 时间 | 事件 | 证据 |
|---|---|---|
| 12:34:03 | 缓存未命中，开始原生预热 | 运行 `test/common/app_info_test.dart` |
| 12:37:06 | 构建输入发生变化 | `File modified during build. Build must be rerun.` |
| 12:37:17 | 预热用例通过，正式计时开始 | 预热约 194 秒，已在计时窗口外 |
| 12:38:43 | 打印随机种子 `3495122616` | 计时窗口内再次出现与预热相同的 101 条 C++ 编译选项警告 |
| 12:42:43 | 全部测试通过，脚本因耗时退出 | 从随机种子到完成约 240 秒 |

下表用随机种子日志作为观察分界点。前段还包括 Flutter 启动等工作，不能把整段耗时精确归给编译器。正式门禁仍按完整命令计时，不扣除前段，也不依赖日志文本启动计时。

| CI Run | 预热提示重建 | 计时内重复编译 | 计时开始至种子 | 种子至完成 | 总耗时约 |
|---|---|---|---:|---:|---:|
| [49318561392](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49318561392) | 是 | 是 | 75.1 s | 227.0 s | 302 s |
| [49372755315](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49372755315) | 是 | 是 | 53.4 s | 178.2 s | 232 s |
| [49377111932](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49377111932) | 是 | 是 | 55.4 s | 179.0 s | 234 s |
| [49390347080](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49390347080) | 否 | 否 | 0.8 s | 180.7 s | 182 s |
| [49470023500](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49470023500) | 是 | 是 | 53.8 s | 189.9 s | 244 s |
| [49470400155](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49470400155) | 是 | 是 | 65.0 s | 211.8 s | 277 s |
| [49489925867](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49489925867) | 否 | 否 | 0.6 s | 177.7 s | 178 s |
| [49539357536](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49539357536) | 否 | 否 | 0.6 s | 173.8 s | 175 s |
| [49540834957](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49540834957) | 是 | 是 | 85.6 s | 240.0 s | 326 s |

这组样本中，6 次出现预热失效提示的运行都在正式计时内重复编译。另有两次原生缓存未命中但 Pub 缓存命中，预热后没有重复编译。单看原生缓存命中率无法判断预热是否有效。

### 2.2 原生构建失效的机制与待验证项

当前 [复合 Action](../../.github/actions/run-test-coverage/action.yml#L57-L120) 缓存 `.dart_tool/hooks_runner` 和 `build/native_assets`，并以一个轻量用例预热。该用例退出成功只证明本次构建可用，无法保证下一次调用能复用结果。

根据 [项目锁文件](../../pubspec.lock) 和 Flutter 3.50.2 携带的依赖，最可能的触发路径如下。

1. `flutter_soloud 5.5.0` 在首次构建中[准备 Xiph 预构建包](https://github.com/alnitak/flutter_soloud/blob/7aaa7611572f5a107859c7ac4c26610bf05141e1/hook/build.dart#L585-L600)，在插件包根目录下的 `.dart_tool/flutter_soloud/xiph/prebuild/` [写入版本和安装标记](https://github.com/alnitak/flutter_soloud/blob/7aaa7611572f5a107859c7ac4c26610bf05141e1/hook/build.dart#L914-L944)。此路径位于已解析的插件包内，不能假定它在应用根目录。
2. 插件将 Xiph 头文件目录加入编译输入。[native_toolchain_c 0.19.6](https://github.com/dart-lang/native/blob/native_toolchain_c-v0.19.6/pkgs/native_toolchain_c/lib/src/cbuilder/cbuilder.dart#L252-L270) 递归登记 include 目录内的文件。
3. [hooks_runner 1.6.4](https://github.com/dart-lang/native/blob/hooks_runner-v1.6.4/pkgs/hooks_runner/lib/src/dependencies_hash_file/dependencies_hash_file.dart#L50-L109) 给构建开始后修改的输入写入特殊哈希，在下次调用重新验证。[构建器](https://github.com/dart-lang/native/blob/hooks_runner-v1.6.4/pkgs/hooks_runner/lib/src/build_runner/build_runner.dart#L592-L605) 可以在打印重建提示后仍返回成功。

**证据边界**　日志已确认重新编译，未打印具体失效路径。Xiph 安装标记是待验证的触发文件。实施时先在同一镜像、SDK 和锁文件下分别清空、保留 Pub 与 hook 缓存，记录预热前后的依赖路径、时间戳和被判定过期的输入。仅记录必要的文件元数据，不输出完整环境。若定位到其他输入，按实际路径修正依赖准备步骤，保留可复用性验证。

### 2.3 为什么 Sonar 只得到 33.3%

计时步骤提前退出后，[默认成功条件](https://docs.github.com/en/actions/reference/workflows-and-actions/expressions#status-check-functions) 使获取基准提交和执行 [coverage.dart report](../../tool/ci/bin/coverage.dart) 的步骤被跳过。原始 `coverage/lcov.info` 存在，但过滤报告、HTML、PR 评论及 `coverage-report` 产物均未生成。

[Sonar 作业](../../.github/workflows/ci.yml#L200-L242) 在上游失败后仍运行，下载产物又允许失败。[扫描日志](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49540834957/job/152535450690) 记录了找不到 `coverage-report` 和 Dart LCOV，只有 Cloudflare LCOV 正常导入。[Sonar 新代码明细](https://sonarcloud.io/component_measures?id=SSBContestRunner_ssb_runner&pullRequest=167&metric=new_coverage&view=list) 中，两个 Dart 文件各计 0/1，`sync-share-i18n.mjs` 计 1/1，合计 1/3。

Codecov 自动发现并上传了原始 LCOV。将[该提交的行记录](https://api.codecov.io/api/v2/github/SSBContestRunner/repos/ssb_runner/commits/f55701685c8dc17a81a0ecf96008d089f0a806d6/) 与 `be834d4..f557016` 的 Dart 新增行相交，可见 6 条有记录的行全部命中。该交叉检查无法替代仓库的过滤报告或 Sonar 的重新计算。两个 Sonar 红灯来自同一次分析，另有一条独立安全告警，见第 4 节。

### 2.4 变更测试被误判为空

[变更测试复跑步骤](../../.github/actions/run-test-coverage/action.yml#L159-L214) 在上游失败后继续执行，但浅检出中缺少 `be834d4`。日志先报告 `fatal: bad object`，随后报告没有变更测试。进程替换中的 Git 退出状态未传给 `mapfile`，空输出被当成有效空集。

即使基准存在，现有 Git 路径表达式也只选中 3 个子目录测试。在含两个提交的检出中可用以下只读命令复核。

```sh
git diff --name-only --diff-filter=AM be834d4 f557016 -- 'test/**/*_test.dart'
git diff --name-only --diff-filter=AM be834d4 f557016 -- ':(glob)test/**/*_test.dart'
```

第二条应返回 5 个文件，额外包含 `test/accent_policy_test.dart` 和 `test/share_payload_test.dart`。单独的 [Flake check](../../.github/workflows/flake-check.yml) 只覆盖指定易波动区域，无法证明这 5 个文件均完成复跑。

## 3. CI 实施方案

改动集中在 [run-test-coverage](../../.github/actions/run-test-coverage/action.yml) 和 [ci.yml](../../.github/workflows/ci.yml)。保留现有必需检查名称和构建依赖。复合 Action 同时用于 [发布预检](../../.github/workflows/_preflight.yml)，关闭发布报告时仍执行相同测试与本地门禁。纯文档、fork、非 PR 和取消运行沿用现有适用范围与权限边界。

### 3.1 计时前建立可复用的原生构建

1. **固定输入。** 通过解析后的包配置定位插件目录。确认 Xiph 为失效来源后，将预构建包版本与摘要固定，在原生编译前准备并校验头文件及目标架构的库。优先复用上游支持的安装流程，不伪造安装标记、不改写依赖哈希、不修改系统时钟。
2. **拆分缓存。** 分别管理下载依赖与原生构建产物，缓存键覆盖系统、架构、镜像或编译器版本、Flutter 版本、锁文件、hook 配置及预构建包版本。恢复缓存后仍检查输入，缓存缺失必须能从零构建。仅保存通过验证的结果。
3. **验证预热。** 继续使用轻量 `app_info_test.dart`，保持 `--no-pub`、目标架构及构建配置一致。随后重复轻量调用，比较目标插件构建输出和 hook 执行记录，确认无需再编译。若验证时发生一次重建，允许再验证一次。仍然重建则标记原生准备失败，列出失效输入并终止该阶段。真实编译错误或测试失败直接保留原错误，禁止通过重试掩盖。
4. **只计一次全量命令。** 保持 `--coverage --branch-coverage`、随机顺序、每核一个 runner 和全量覆盖锚点。使用单调时钟记录命令起止时间和退出码。记录原生准备耗时、缓存命中情况、复用验证结果、全量耗时和随机种子。若计时中再次发生原生编译，报告预热失效，保留实测时长。不得重跑全量套件择优取值。

编译器警告数量和随机种子日志只用于历史分析。验收应检查实际的编译调用或构建记录，避免工具链更新后警告消失造成误判。保留整个测试作业的 25 分钟超时保护。

### 3.2 分开采集结果，统一执行阻断

复合 Action 在准备阶段获取 PR 事件的 `base.sha`，验证 Git 对象存在。继续对 PR 合并检出使用基准到 `HEAD` 的两点差异，与 [git_diff.dart](../../tool/ci/lib/src/git_diff.dart) 保持一致。非 PR 事件没有基准时明确标记差异检查不适用。基准获取失败不得降级为无差异。

每个阶段独立记录结果。区分通过、失败、前置条件缺失和不适用。收尾步骤读取真实退出码或步骤的 `outcome`，即使中间步骤允许继续，也必须在最后恢复所有必需检查的失败状态。任何应执行却缺失的结果均阻断。取消运行只做必要清理。

| 阶段 | 输入与运行条件 | 失败后的处理 |
|---|---|---|
| 全量测试 | 预热验证成功，清除旧报告，生成锚点 | 记录失败，清除锚点，禁止发布部分覆盖率 |
| 时长判定 | 全量命令已结束 | 超过 300 秒记录失败，测试成功时仍继续生成报告 |
| 覆盖率分析 | 全量成功且本次原始 LCOV 有效 | 区分阈值未达标和报告生成异常，前者仍发布完整报告 |
| 变更测试复跑 | PR 基准、测试环境及文件列表有效 | 独立运行，保留失败轮次和种子，不覆盖原始 LCOV |
| 产物发布 | 报告有效且 `publish-reports` 开启 | 必需产物上传失败时阻断，Codecov 服务故障只警告 |
| 汇总判定 | 未取消的运行均执行 | 汇总全部阻断项，一次性给出失败原因和相关报告链接 |

当前 [coverage.dart](../../tool/ci/bin/coverage.dart#L92-L169) 在判断阈值之前写入过滤 LCOV。实施时应提供机器可读的报告完成状态及阈值结果，避免用单一退出码或文件存在性推断报告有效。报告生成异常时，PR 摘要标明本次提交和缺失原因，避免旧评论被误读为最新结果。

### 3.3 约束覆盖率产物的生产与消费

- **生产端**　解析本次 `coverage/lcov.filtered.info`，确认包含可解析的 `lib/` 源文件、非空行记录及预期的分支记录。将提交 SHA、运行 ID、尝试次数、文件摘要和报告状态随产物保存。仅在上传成功后输出有效产物标识，避免同名重跑误取旧产物。
- **Sonar**　保留对符合条件的 PR 和主分支的扫描范围。即使时长或阈值失败，只要完整报告可用，仍可独立执行扫描。缺少必需输入时，检查明确失败并指向上游原因，不把整个必需检查静默跳过。下载后校验来源、摘要、路径和内容，再校验本次 Cloudflare LCOV，全部通过才执行扫描。路径与 [sonar-project.properties](../../sonar-project.properties) 保持一致。
- **Codecov**　显式指定同一份过滤 LCOV，禁用自动搜索。缺少有效报告时跳过上传并说明原因。禁止回退到原始文件或其他语言的报告。
- **构建**　保留对静态分析和测试门禁的依赖。上游问题修复后实际执行 Web 与各适用桌面构建，分别验证结果。

### 3.4 让变更测试复跑可核验

先单独执行 Git 差异命令并检查退出码，再读取以 NUL 分隔的路径列表。使用 `:(glob)test/**/*_test.dart`，纳入新增、修改及重命名后的目标测试，排除删除文件。只有成功得到空列表才可报告无需复跑。

在摘要中列出基准 SHA、文件数、分片数、轮次和随机种子。保留 5 轮随机复跑及大批量变更时的并发上限。复跑不使用覆盖率参数，不计入 300 秒。差异查询失败、分片失败或轮次不足均需显式失败。

## 4. 两个独立的业务分支修复

### 4.1 PR #167 移除一次性 CN 语音生成脚本

[语音生成脚本第 42 行](https://github.com/SSBContestRunner/ssb_runner/blob/f557016/tool/voice/generate_cn_voice.py#L42) 触发 `python:S6418`，安全评级 E，要求 A。该常量与 [TTSMaker 官方文档](https://ttsmaker.cn/developer-api-docs) 的公共测试值一致。本次未发现私人凭证泄露的证据。恢复 Dart 覆盖率无法消除此告警。

**决策**　在 #167 中删除本次新增的 `tool/voice/generate_cn_voice.py`。它只用于制作首批 CN 语音。检查 `f557016` 的其余受控文件，未发现对该脚本的引用。应用和构建直接使用 [assets 子模块中已提交的 MP3](https://github.com/SSBContestRunner/ssb_runner_assets/tree/396a7361a2f1c97bf5a0bdba2c1947cdb101c539/voice/CN)，无需在仓库中维护 TTS 客户端、配置凭证或增加生成步骤。保留现有 Sonar 规则和扫描范围。

**保留范围**　保持 `assets@396a736`、[pubspec.yaml 中的五个资源目录](https://github.com/SSBContestRunner/ssb_runner/blob/f557016/pubspec.yaml#L170-L174)、口音映射、预热逻辑和相关测试不变。保留 [CN 文本清单与后处理规范](https://github.com/SSBContestRunner/ssb_runner/blob/f557016/docs/research/v0.5.0-chinese-accent-tts-texts.md) 和通用的 [transcode_voice.py](../../tool/voice/transcode_voice.py)。同步更新 #167 的 PR 描述及研究文档 §5.2，说明首次生成属于离线素材制作，移除对仓库内一键重新生成的承诺。

**验收**　确认 #167 最终差异不含生成脚本。从干净检出初始化子模块，无需访问 TTSMaker 即可构建。核对构建产物内 CN 资源与子模块一致，共 99 个 MP3（Common 8、Alphabet 9、ICAO 26、Location 26、Number 30）。运行口音选择和预热测试，复扫确认该条 `python:S6418` 消失。第 3 节的原生预热和覆盖率修复仍需独立验收。

### 4.2 PR #163 的新增文件覆盖率

[发布 PR 的 Run 49539357536](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49539357536) 全量测试约 175 秒。其 `coverage-report` 记录总体 99.1%、分支 94.4%、差异行 99.6%，新增文件覆盖 9,609/9,619 行，低于 100%。以下行号固定在 `be834d4`。相对 #167 的基准，这两份文件已经存在，不能把发布 PR 的缺口归入 #167。

| 文件 | 未覆盖行 | 建议验证 |
|---|---|---|
| [deferred_ui_prefetch.dart](https://github.com/SSBContestRunner/ssb_runner/blob/be834d4/lib/ui/main_app/deferred_ui_prefetch.dart#L48-L49) | 48、49 | 未注入替代回调时，默认噪声预热路径传递正确难度和种子 |
| [qso_log_providers.dart](https://github.com/SSBContestRunner/ssb_runner/blob/be834d4/lib/ui/qso_result_table/qso_result_list/qso_log_providers.dart#L42-L54) | 46、47、49、50、53 | 非空 runId 建立订阅、接收行数据、更新状态及释放时取消订阅 |
| [同文件的回放状态处理](https://github.com/SSBContestRunner/ssb_runner/blob/be834d4/lib/ui/qso_result_table/qso_result_list/qso_log_providers.dart#L193-L311) | 206、235、310 | 验证初始化、合成及结束时会话切换的行为，检查 token 失效与提前返回的顺序 |

如状态机保证部分分支不可达，先以时序和不变量证明，再评审是否合并冗余防御逻辑。不得为追求行号命中绕过真实状态转换或增加覆盖率排除项。发布 PR 应始终按最新目标提交重算分母。

## 5. 落地顺序与回归验收

先在独立 CI PR 中补齐观测、报告完整性校验和变更测试选择，再验证原生预热修复。#167 可独立移除一次性生成脚本，#163 单独补齐覆盖场景。流水线改造需覆盖以下场景，实际结果附在实施 PR，本文不预先宣告通过。

| 验收场景 | 必须观察到的结果 |
|---|---|
| Pub 和原生缓存冷、热共四种组合 | 同一提交、镜像和锁文件下各运行至少一次，计时内原生编译次数为零，完整命令不超过 300 秒 |
| 预热输入连续失效 | 有界验证后明确失败，保留失效输入记录，不进入全量计时 |
| 注入模拟耗时 300 秒及超过 300 秒 | 前者通过时长门禁，后者失败，两者均保留完整有效报告 |
| 测试失败且存在残留 LCOV | 作业失败，旧报告和部分报告均不可上传 |
| 覆盖率低于阈值但报告完整 | 门禁失败，报告及未覆盖行仍可见，变更复跑独立执行 |
| 产物缺失、损坏或来自其他提交 | 明确指出输入错误，禁止不完整 Sonar 扫描和 Codecov 回退 |
| 基准缺失、空差异、根目录及重命名测试 | 分别验证失败、合法空集和正确选取，#167 样本为 5 个文件 × 5 轮 |
| 纯文档 PR、fork PR、发布预检 | 原有过滤与权限边界不变，预检不发布报告但仍执行门禁 |
| #167 移除生成脚本后的端到端验证 | 无 TTS 凭证或生成步骤，99 个 CN 片段完整打包。重新导入两种 LCOV，新代码覆盖率 ≥80%、安全评级 A、零问题且适用构建通过 |
| #163 发布分支验证 | 新文件覆盖率达到 100% |

如预构建包或缓存策略出现回归，可单独撤销该项优化并清理对应缓存版本，保留有界预热、报告校验和统一失败判定。禁止以抬高时限、降低阈值、忽略缺失报告或重复运行直到成功作为回退方案。
