# Merge Queue 与 PR 的统一 CI 调度设计

> **状态**　2026-12-19 已完成第 4 阶段。[文档候选 #207](https://github.com/SSBContestRunner/ssb_runner/actions/runs/50496688511) 跳过重任务，[代码候选 #208](https://github.com/SSBContestRunner/ssb_runner/actions/runs/50549370603) 的 10 项实际检查和 Gate 均通过。规则集 6116566 现仅要求 GitHub Actions（15368）的 `CI Gate`。第 5 阶段沿用 #204 已拆分的子工作流，移除 10 个转发 Gate 结论的兼容任务。下文现状描述以设计基线为准。
>
> **基线**　2026-12-19，`origin/main` 的 [3b51d1b](https://github.com/SSBContestRunner/ssb_runner/commit/3b51d1b65625fb2dc3a186cc1c2b0aaa751b1aeb)。
>
> **相关设计**　[纯文档路径过滤](./ci_docs_path_filtering_design.md) · [工作流拆分](./ci_workflow_split_design.md) · [macOS 队列优化](./ci_macos_queue_reduction_design.md)

## 1. 要解决的问题

[PR #200](https://github.com/SSBContestRunner/ssb_runner/pull/200) 只修改了 [一份训练设计文档](./training_difficulty_profiles_design.md)。进入合并队列后，GitHub 仍执行了全部 10 项必需检查。两个工作流并行运行，首项开始到末项结束共 **17 分 06 秒**。

| 队列运行 | 实际执行 | 首项开始至末项结束（UTC） |
| --- | --- | --- |
| [CI #50463216556](https://github.com/SSBContestRunner/ssb_runner/actions/runs/50463216556) | 静态分析、测试与覆盖率、Web 构建、Windows / Linux / macOS 编译 | 08:05:17 – 08:22:23 |
| [Packaging Verification #50463216557](https://github.com/SSBContestRunner/ssb_runner/actions/runs/50463216557) | 打包契约、Windows / Linux / macOS 打包验证 | 08:05:17 – 08:06:58 |

这是一次运行的实际时间跨度，不含入队前等待，也不能用作每次优化的固定收益。验收以执行的任务和分配的 runner 为准。

[CI](../../.github/workflows/ci.yml) 和 [Packaging Verification](../../.github/workflows/packaging.yml) 仅对 `pull_request` 读取文件列表。两者在 `merge_group` 事件中都执行 `Treat merge_group as a full run`，部分下游条件还单独放行所有队列运行。只改分类结果仍会触发这些任务。PR 端也有额外开销，例如 `Test & Coverage` 在容器启动后才判断是否需要测试。

**目标**是让每个待验证 SHA 在一次合并检查中只生成一份执行计划。确认纯文档时只运行两个轻量 Linux 任务 `Change Detection` 和 `CI Gate`。含代码的队列候选仍须完成现有 10 项检查。以后增加任务时，必须同时声明执行条件和结果验证方式。

## 2. 调度边界

[GitHub 合并队列](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/configuring-pull-request-merges/managing-a-merge-queue)为候选结果生成临时提交，可能包含前序 PR。保留 `pull_request` 和 `merge_group` 入口，在各自的 SHA 上报告检查。[跳过整个工作流可能使必需检查一直等待，条件跳过的作业则可满足检查要求](https://docs.github.com/en/pull-requests/how-tos/merge-and-close-pull-requests/troubleshooting-required-status-checks#handling-skipped-but-required-checks)。因此入口不按文档路径过滤，任务在分配 runner 前判断是否执行，最终由独立的 Gate 核对跳过是否合法。

### 2.1 同一事件只做一次决策

由 `ci.yml` 统一调度受管的 PR、队列和分支推送任务。`Change Detection` 读取事件、固定比较范围、生成计划。各任务直接读取计划中自己的开关，保留编译依赖测试、打包验证依赖打包契约等顺序。`CI Gate` 无条件收集结果并给出唯一的合并结论。保留每个平台独立的日志与失败信息。

| 职责 | 目标组织方式 | 约束 |
| --- | --- | --- |
| 路径与任务策略 | 以拟新增的 `.github/ci/change-filters.yml` 为唯一规则源 | 记录文档范围、任务标识、依赖和适用事件。默认保守执行 |
| 变更检测 | 共享的 `detect-changes` action | 仅需只读权限，不安装 Flutter、不初始化资源子模块、不执行候选分支提供的检测脚本 |
| 质量、构建、打包 | 由统一入口调用可复用工作流，沿用已有 composite actions | 每个子工作流必须显式验证并返回所负责的结果，详见第 4 节 |
| 安全扫描 | 对适用的 PR 和推送复用计划，定时与手动扫描保留独立入口 | 保留扫描权限与事件边界，单独评审是否纳入强制门禁 |
| 部署与发布 | [Deploy Web](../../.github/workflows/deploy-web.yml) 和 [Release](../../.github/workflows/release.yml) 独立 | 不从 PR 或队列触发部署，不向检测或汇总任务传递发布凭据 |

现有 [Security](../../.github/workflows/security.yml) 不监听 `merge_group`。SonarQube 仅在符合条件的同仓 PR 和 `main` 分支的推送或手动运行中执行。两者均不在当前 `main` 的 10 项必需检查内。迁移时继续报告各自的结果，避免无意扩大阻塞合并的范围。

### 2.2 每种事件如何确定差异

| 事件 | 比较范围或行为 |
| --- | --- |
| `pull_request` | 使用事件中的目标提交与 PR 头提交求合并基点，再与 PR 头提交比较。记录检查实际绑定的 SHA，区分 PR 头与测试合并提交 |
| `merge_group` | 以事件的 `base_sha`、`head_sha` 为起点，确认比较覆盖目标分支到整个候选结果的差异。检查和报告绑定到 `head_sha` |
| 分支 `push` | 已启动的运行比较事件的 `before` 与 `after`。保留现有纯文档推送零启动行为 |
| 手动、定时、发布标签 | 沿用各自入口和输入，保留手动补跑、基线写入、定时扫描和标签发布，禁止用文档分类跳过 |

**队列中的反例**　假设 A 修改 `lib/`，B 只改 README，B 的临时提交包含 A。若仅比较 B 自身，或只比较临时提交与其直接父提交，可能漏掉 A。检测时要固定本次读取的目标分支 SHA，验证事件基线是否在其已合入历史中，且为候选提交的祖先。若事件基线已经包含未合入的前序候选，应从该目标分支 SHA 与候选提交可验证的共同基点补查累计差异，取两组路径的并集。基线不唯一、历史不完整或无法证明范围时跑完整检查。队列重排或重建后按新事件重新计算，禁止复用 PR 的分类结论。

对固定提交按需获取 Git 对象，浅克隆缺少基点时补取历史。读取完整的、以 NUL 分隔的相对路径，关闭重命名折叠，同时保留删除路径和新增路径。检查 Git 命令退出状态。文件列表为空、截断或无法解析时不得判为纯文档。

## 3. 分类与执行计划

### 3.1 判定顺序

1. **先验证数据与策略。** 从受信任的目标分支版本读取分类器和策略。策略、工作流、构建脚本或其依赖发生变化时按代码处理，候选提交不能通过放宽自身规则获得豁免。对工作流与门禁定义的修改保留独立审查。
2. **只允许明确的文档范围。** 继承 `docs/**`、`**/*.md`（含根目录）、`img/**` 和根目录 `LICENSE`。差异非空且每条路径均命中时才可跳过。若将来构建或测试开始消费其中的文件，先将其声明为构建输入，优先级高于文档规则。
3. **其他场景执行适用检查。** 代码与文档混合、未知路径、子模块指针变化、差异不可用均采用当前事件适用的完整检查。无法生成有效的保守计划时，Gate 阻止合并。
4. **区分合并检查与推送过滤。** 保留 CI、Security 和 Deploy Web 的推送触发器。静态路径列表由规则源生成或由契约测试核对，避免手工维护时漂移。[GitHub 的触发器有差异文件数限制](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow)，因此不能用推送过滤结果证明队列候选是纯文档。

### 3.2 计划内容与任务范围

计划记录规则版本、事件、目标分支、比较的提交、待验证 SHA、分类理由、是否回退，以及每项任务的稳定 ID、是否执行、依赖与是否阻塞合并。汇总页展示命中类别、回退原因、计划和实际结果，便于从运行记录判断某个平台为何执行或跳过。

| 场景 | 质量与构建 | 打包验证 | 安全扫描与 SonarQube |
| --- | --- | --- | --- |
| 纯文档 PR 或队列候选 | 全跳过 | 全跳过 | 跳过或不适用 |
| 含代码的 `main` PR | 保留现有检查与 macOS 路径策略 | 保留契约及各平台现有策略 | 沿用各自触发和权限条件 |
| 含代码或无法可靠分类的 `main` 队列候选 | 静态分析、覆盖率、Web 和三个桌面平台全部执行 | 契约与三个平台全部执行 | 维持队列现状 |
| `dev`、`release/**` PR 或分支推送 | 保留对应入口原有范围 | 只在原本适用的事件执行 | 保留原范围 |

**后续增量构建**需单独验证依赖关系。纯测试改动可评估只做分析和测试，平台专属改动可评估只构建对应平台。公共 Dart 代码、依赖锁文件、资源和工具链变更继续覆盖所有受影响平台。多类变化取任务并集并补齐前置依赖。未验证的裁剪规则默认关闭。

## 4. CI Gate 如何防止错误放行

`CI Gate` 使用固定名称，直接依赖检测任务和全部受管任务或其汇总任务。使用 `always()` 在上游失败或跳过后仍核对结果，不能让默认的成功条件跳过 Gate。整个运行遭取消时不得产生通过结论。

| 计划 | 实际结果 | Gate 判定 |
| --- | --- | --- |
| 必须执行且阻塞合并 | 成功 | 该项通过 |
| 必须执行且阻塞合并 | 失败、取消、跳过、缺失 | 阻止合并，列出任务和原因 |
| 明确允许跳过 | 已跳过 | 该项通过 |
| 计划跳过却执行 | 任意 | 正式启用后阻止合并，并指出违反计划的任务 |
| 只报告、不阻塞 | 失败或取消 | 单独展示，不改变现有合并要求 |
| 检测失败、计划非法、任务清单不全、SHA 不匹配 | 任意 | 阻止合并 |

Gate 用受信任的任务清单校验计划的完整性，不能只遍历上游返回的成功项。必需任务的失败必须传递给 Gate。检测能可靠输出完整执行计划时允许保守回退，检测任务本身失败或没有输出时禁止将空值解释为允许跳过。

[GitHub Actions 的依赖上下文](https://docs.github.com/en/actions/reference/workflows-and-actions/contexts#needs-context)只暴露直接依赖。[可复用工作流](https://docs.github.com/en/actions/reference/workflows-and-actions/reusing-workflow-configurations)需要显式返回结果。若打包拆成子工作流，子工作流的汇总任务必须逐一核对契约与三个平台，返回覆盖的任务 ID 和结果。父 Gate 同时校验调用结论和返回清单。整个子工作流仅在计划明确允许其全部任务跳过时才能跳过，纯文档场景不为子流程启动额外汇总 runner。

## 5. 迁移与回滚

截至基线版本，`main` 的 [main-invariants](https://github.com/SSBContestRunner/ssb_runner/rules/6116566) 要求第 1 节的 10 项 GitHub Actions 检查，[main-pr-gate](https://github.com/SSBContestRunner/ssb_runner/rules/29964383) 管理合并队列。目标只收敛前者中的受管检查，保留检查来源、队列、签名、评审及其他分支保护。实施前重新核对实际规则并保存原配置。

| 阶段 | 动作 | 进入下一阶段的条件 |
| --- | --- | --- |
| 1. 验证分类 | 建立共享规则和回归样例，只在摘要记录新计划，现有任务照常执行 | 回放第 6 节样例，解释预期差异，确认无漏跑 |
| 2. 汇总现有检查 | 将 10 个任务作为顶层作业移入同一工作流，保留原检查名和事件范围，移除重复触发。此时 Gate 按原策略核对结果，包括 PR 中已启动但只做路径检测的任务。新计划仍只作对照 | 在面向 `main` 的 PR 和队列 SHA 上均能看到 10 个原检查和独立的 `CI Gate`，失败与取消样例不会误报成功 |
| 3. 双重保护 | 将 `CI Gate` 加为必需检查，保留原 10 项。确认新门禁生效后启用文档跳过 | 实测纯文档可合并、代码候选在队列中仍执行 10 项检查、必跑任务意外跳过时 Gate 失败，队列没有缺失检查 |
| 4. 收敛规则 | 经单独的仓库设置变更移除已由 Gate 覆盖的 10 项，检查来源继续限定为 GitHub Actions | 核对生效规则和真实队列运行，确认没有其他分支依赖旧名称 |
| 5. 整理工作流 | 按职责抽取子工作流，移除旧过滤条件。平台级增量优化另行评审 | 每个子工作流都能报告完整结果，契约检查通过，重跑失败任务时 Gate 重新核对 |

迁移期间需同步维护 [打包契约](../../tool/packaging/packaging_contract.dart) 与[对应测试](../../test/packaging/packaging_contract_test.dart)。现有契约直接读取 `packaging.yml` 的触发器和任务定义，移动任务时须同步验证新的调用关系，继续保证打包验证与正式发布互斥。若调整安全扫描的文件位置，也需更新[独立工具包注册检查](../../tool/ci/lib/src/static/independent_packages.dart)。这些均属于后续实施工作。

**回滚顺序**　分类异常时先关闭跳过优化，恢复完整检查并保留 Gate。若需撤回 Gate，先恢复原任务名与触发关系，在 PR 和队列上验证旧检查均已报告，再恢复原必需检查列表，最后移除新检查。任何阶段都不能让受保护分支出现无有效门禁的窗口。

## 6. 验收与防回归

| 验收场景 | 预期结果 |
| --- | --- |
| 回放 #200 的 `f1cdbcc` 到 `3b51d1b`，以及多个纯文档 PR 组成的候选 | 统一入口仅两个轻量 Linux 任务执行，10 项原检查均无需实际运行。无 Flutter 容器、Windows 或 macOS runner |
| 根目录 README、嵌套 Markdown、图片、LICENSE 的新增和删除 | 纯文档。路径包含空格或换行时结论不变 |
| 文档加 `lib/`、锁文件、工作流、未知目录或子模块变更 | 队列完整执行 10 项，任何一项失败都阻止合并 |
| 代码文件移入文档目录，或大量文档后还有一个代码文件 | 能识别旧路径和末尾的代码变更，禁止按纯文档放行 |
| 前序代码 PR 加后续文档 PR，随后前序 PR 出队 | 混合候选完整执行。队列重建后按新 SHA 重算，仅余文档时才能跳过 |
| 缺少基线、历史不完整、差异读取失败 | 输出完整计划并验证所有必需项，无法生成有效计划则 Gate 失败 |
| 上游失败导致编译跳过、子工作流漏报平台、检测任务取消 | 无成功的 Gate 结论，受保护分支不能合并 |
| 手动补跑、定时安全扫描、标签发布、纯文档推送 | 保持原有触发范围和权限，不因引入统一入口重复运行 |

后续在静态检查中比对工作流、任务清单、计划和 Gate 的依赖集合。新增受管任务漏注册、没有结果验证、下游自行对队列强制全跑、重复路径规则与规则源不一致时均应报错。对相同文件集分别生成 PR 和队列计划，要求文档分类一致，事件特有差异必须有明确的测试用例。

上线后按事件和分类记录实际启动的 runner、回退原因、代码任务等待时间和 Gate 结果。用纯文档运行的重型任务数为零、必跑检查无漏报作为验收标准，同时观察代码运行新增的调度成本。
