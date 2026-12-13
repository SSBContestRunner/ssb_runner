# Flutter Web 编译产物的 CodeQL SARIF 后处理设计

> **状态** 方案已实施，待合并后按第 6 节验收。实现覆盖扫描工作流、共用 Action、审核清单与回归测试；未直接改动 GitHub 告警状态。
>
> **核查日期** 2026-12-13 · **仓库基线** [main@446fe3f](https://github.com/SSBContestRunner/ssb_runner/commit/446fe3f0b58f88abfdd3527a39837d571c1d9a11) · **最近一次完整扫描** [a7eae46](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49104412232)。两次提交之间仅更新了文档。
>
> **关联设计** [Drift Worker 与 WAF 整改](./codeql_security_remediation_design.md) · [CI 路径过滤](./ci_docs_path_filtering_design.md) · [Web 静态部署](./web_static_deployment_design.md)

## 1. 决策

保留对实际 Web 构建产物的完整 CodeQL 扫描。每份构建产物只做一次审核，GitHub Code Scanning、工作流摘要和部署阻断共用审核结果。**原始 SARIF 留档，只有经过完整性校验和逐条审核的报告进入 GitHub Security。** 只有能证明属于已审核数据的结果才从上报副本中移除。

调整范围限于 [Security 工作流](../../.github/workflows/security.yml) 的 Web 产物任务、[共用扫描 Action](../../.github/actions/scan-web/action.yml) 和[审核工具](../../tool/ci/check_web_scan.py)及其配套清单与测试。继续执行 JavaScript/TypeScript、Python、Actions 源码扫描和 OSV 依赖扫描。保留现有触发条件、权限边界和带哈希的发布文件名。无需改动业务代码、依赖包或生成的 JavaScript。

## 2. 为什么检查通过后仍然有 30 条 High 告警

[扫描日志](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49104412232/job/151049639685)显示，CodeQL 已完成原始报告上传，随后审核工具才验证入口文件并将 28 + 2 条结果识别为已审核数据。当前审核只影响任务退出状态，无法改变已经上传的结果。

| 主分支扫描 | 主程序 | GitHub 告警 | 核查时状态 |
| --- | --- | --- | --- |
| [c7d7e7a](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49092456515) | `main.1e6a511f.js` | [#6](https://github.com/SSBContestRunner/ssb_runner/security/code-scanning/6)–[#35](https://github.com/SSBContestRunner/ssb_runner/security/code-scanning/35) | Fixed |
| [a7eae46](https://github.com/SSBContestRunner/ssb_runner/actions/runs/49104412232) | `main.0d6821d4.js` | [#36](https://github.com/SSBContestRunner/ssb_runner/security/code-scanning/36)–[#65](https://github.com/SSBContestRunner/ssb_runner/security/code-scanning/65) | Open |

两份原始 SARIF 的规则和数量相同，所有结果都关联到 dart2js 生成的同一个 RegExp 辅助函数（两次均在第 4931 行第 104 列）。主程序路径和命中行号已变化。旧告警显示 Fixed 的同时出现了等价的新告警，因此不能以旧编号关闭或手动批量 Dismiss 作为整改完成的依据。

### 三项审核依据

| 本次告警 | 规则 | 数据来源与判定依据 |
| --- | --- | --- |
| #36–#63，共 28 条 | `js/useless-regexp-character-escape` | [锁定版本](../../pubspec.lock)的 `characters` 1.4.1 在 `lib/src/grapheme_clusters/table.dart` 中使用 `_data` 保存 Unicode 字素分割数据。其中的 `\b` 表示数据值 8。逐处核对命中位置、数据表结构及完整字面量内容的 SHA-256。 |
| [#64](https://github.com/SSBContestRunner/ssb_runner/security/code-scanning/64) | `js/incomplete-hostname-regexp` | [SharePayload 的默认地址](../../lib/training/share_payload.dart#L442-L448) `https://s.ssbrunner.com` 只在地址为空时返回。实际正则用于移除末尾斜杠。必须验证空值回退分支和返回值的用途。 |
| [#65](https://github.com/SSBContestRunner/ssb_runner/security/code-scanning/65) | `js/incomplete-hostname-regexp` | `file_selector_platform_interface` 2.7.0 的 `lib/src/method_channel/method_channel_file_selector.dart` 将 `plugins.flutter.io/file_selector` 用作 MethodChannel 名称。必须核对通道构造位置和参数用途。 |

这些结论仅适用于已核实的上下文。共享辅助函数的位置只能辅助定位，不能单独证明误报。30 是本次样本的结果数，不能作为过滤条件或长期配额。

## 3. 扫描、审核与上报顺序

1. **锁定扫描对象。** 记录提交、非敏感构建参数、Flutter/Dart 和 CodeQL 版本及 JS/WASM 摘要。保留 Worker 配对检查和扫描前后的摘要比对。核对 CodeQL 源码归档中主程序、Drift Worker、Noise Bed Worker 各自唯一的入口及其字节内容，继续验证 `js/redos` 查询存在。
2. **生成并保留原始报告。** 允许上报的 Security 任务采用 [CodeQL Analyze 的 failure-only 模式](https://github.com/github/codeql-action/blob/v4/analyze/action.yml)，分析失败时保留诊断能力，成功时不自动上传原始结果。原始 SARIF 不做原地修改，沿用现有 7 天工件保留期。失败时也尽可能归档已有证据。
3. **校验并分类。** 检查报告结构、运行状态、规则索引、位置引用及严重度元数据。按第 4 节逐条审核。输出独立的上报副本、逐项审核记录和阻断结论。此时先记录需要阻断的结果，避免因提前退出而漏报。
4. **核对报告。** 上报副本只移除已确认误报，保留其他结果的原始顺序、位置、关联路径、指纹、规则定义和运行元数据。逐项验证原始结果均有唯一归属，且保留项与原始记录一致。原始条数必须等于已过滤条数加保留条数。
5. **上传并等待处理。** 仅在有上报权限且校验成功时，通过 [upload-sarif](https://docs.github.com/en/code-security/how-tos/find-and-fix-code-vulnerabilities/integrate-with-existing-tools/upload-sarif-file) 指定上报副本的确切路径。沿用工作流 `.github/workflows/security.yml`、任务 `web-artifacts` 和分类 `/web-artifacts/javascript-typescript`。同一次运行只上传一次该分类，保留原提交与分支归属。等待 GitHub 处理完成。
6. **执行阻断。** 所有保留结果都进入上报副本。保留结果中任一 `js/redos` 或安全严重度达到 7.0 的告警均使任务失败。其他结果照常报告。应上传却上传失败或处理失败时，任务也必须失败。

**有效的零结果与扫描失败必须区分。** 成功完成扫描、审核和核对后，即使保留结果为零，也要上传带有完整运行和规则信息的零结果报告，让 GitHub 更新同一分类的历史记录。扫描缺失、报告损坏、审核异常或核对失败时，停止上报并阻断任务，禁止用空报告覆盖上次有效分析。

### 各调用方的权限与行为

| 场景 | 扫描与审核 | GitHub Code Scanning 上报 |
| --- | --- | --- |
| Security 的主分支、定时、手动和具备权限的同仓 PR 运行 | 按现有触发条件执行，发现阻断项仍先上报 | 仅上传审核后的副本 |
| Fork PR | 保留扫描、审核和阻断，不引入写权限或部署凭据 | 分析阶段使用 `never`，不调用上传步骤 |
| [Deploy Web](../../.github/workflows/deploy-web.yml) 的 Nightly 和正式发布 | 对各自实际发布的构建重新检查，必须在使用上传凭据前通过 | 沿用 `never`，不覆盖 Security 的分析记录 |

发布参数可能改变产物。即使提交相同，也不能用 Security 对另一份构建的通过记录替代发布检查。纯文档变更按现有路径过滤规则处理，未执行的扫描不得生成零结果报告。

## 4. 误报审核与失效条件

在版本控制中维护结构化审核清单。每项记录稳定标识、规则 ID、源码或依赖及适用版本、内容指纹、预期使用上下文、误报理由、评审依据和重新审核条件。清单仅在后续实现 PR 中引入，变更须随对应证据和正反向测试一起评审。

只有来自**本次验证过的主程序**的结果才适用这三项审核。来源和关联位置必须各有一处且均能解析，并匹配已审核的辅助函数及对应数据用途。不能过滤整个目录、文件、规则或同名字符串。

沿用[现有审核逻辑](../../tool/ci/check_web_scan.py)对数据表完整字面量内容的 SHA-256 校验，当前值为 `371bbd525fb342f5811938f561db124eff7c855aab6f9d3275b131d6c37cdf91`。其余两项核对完整字符串与调用上下文。用 JavaScript 语法树或等价结构检查识别表达式和参数关系，避免绑定压缩变量名、文件名哈希或绝对行列号。

**证据不足时保留结果。** 报告有效但未匹配、匹配多项、用途变化或无法确认语义时，按原始规则和严重度执行阻断。新增同规则结果逐条判断。禁止在 CI 中自动学习例外或刷新指纹。

相关依赖版本、数据表指纹、编译器生成结构或 CodeQL 关联路径发生变化时，失效的条目停止过滤。维护者对照锁文件、源码、实际编译产物和原始报告重新确认，经过 PR 评审后方可恢复。清单损坏或审核工具执行失败按流程故障处理。

## 5. 可观测性与回归验证

每次运行在 Job Summary 记录提交与产物摘要、原始数、按审核项分组的过滤数、保留数、阻断数、未能判定的数量、上传状态及工件链接。阻断项和未能判定的结果均属于保留项。审核记录应能由原始报告中的结果序号追溯至规则、位置、清单条目及判定理由。

| 验证场景 | 预期结果 |
| --- | --- |
| 回放两次已审核的历史报告及对应产物 | 每份原始 30 条，三项分别过滤 28、1、1 条，保留 0 条，阻断 0 条。原始报告字节不变。 |
| 变更主程序文件哈希、行列或局部变量名，保持语义及引用一致 | 仍能识别相同数据，结果不依赖固定位置。 |
| 相同字符串出现在实际正则参数中、数据表内容变更、关联位置增加或结果来自 Worker | 不命中已有审核项，完整保留并按规则阻断。 |
| 混合已审核结果、普通告警、High/Critical 和 ReDoS | 仅移除已审核项。允许上报的任务先上传全部保留项再失败，部署停止。 |
| 缺少入口、产物摘要不符、缺少必要查询、报告损坏、清单异常或结果核对失败 | 任务失败，保留可用证据，不上传零结果。 |
| GitHub 拒绝上传或处理失败 | 有上报义务的任务失败，摘要记录失败阶段。 |
| Fork PR、纯文档 PR、Nightly 和正式发布 | 分别核对权限、跳过行为和实际发布产物，均不额外写入主分支分析。 |

原始工件保留期有限。实施时优先将可复现的最小样本及预期结果纳入测试，保留必要的来源和上下文。历史工件到期时，重新构建对应提交并核对实际差异，明确区分重建样本与原始扫描记录。

## 6. 上线验收与回滚

- [ ] **实现 PR 合并前**，通过上述回归验证，对照原始报告逐项确认只有三类已审核数据被移除。核对上传文件、分析分类、阻断顺序和权限边界。
- [ ] **合并后**，确认 `main` 实现提交的同一分析分类已成功处理，#36–#65 自动变为 Fixed，且没有等价新告警。若基线无其他变化，预期 Open 为 0。新增独立告警必须保留并单独处置。
- [ ] **后续构建**，至少核对两次主程序内容哈希不同的完整扫描，记录提交、运行链接、产物摘要与审核统计。确认同一批数据未因路径变化重新产生告警。
- [ ] **发布验证**，分别核对 Nightly 与正式发布的产物摘要、扫描结论和凭据使用顺序，确认仍在部署前阻断未通过的构建。

若发现误过滤，立即停用受影响的审核项，暂停受影响的发布并重新扫描。若后处理流程整体不可信，通过回滚 PR 恢复之前的原始报告上报和产物检查，接受已知告警暂时重现。保留审计证据，核对被遗漏的结果，补齐回归用例后再恢复过滤。不得通过关闭扫描、切换分类或手动清空历史告警回滚。
