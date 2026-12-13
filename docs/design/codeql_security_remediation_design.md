# GitHub CodeQL 三项告警整改设计（Drift Worker 与 Cloudflare WAF 测试）

> 状态：代码整改已实施。2026-12-13 核查时，原告警 #1、#2、#3 均为 Fixed。Nightly 与正式环境发布验收仍需核对记录（[#135](https://github.com/SSBContestRunner/ssb_runner/pull/135)）。
>
> **核查日期** 2026-12-13
>
> **基线** [main@51b77a9](https://github.com/SSBContestRunner/ssb_runner/commit/51b77a9d9c7844899ecd06e2ebebedcf952760cb)。告警对应的扫描提交为 [01c54bc](https://github.com/SSBContestRunner/ssb_runner/commit/01c54bc51d6c8c773d3cb5fe8e885d53e0ae9093)，两次提交之间仅新增分享页设计文档。
>
> **关联设计** [CI 质量与安全报告](./ci_code_quality_report_design.md) · [Web 静态部署](./web_static_deployment_design.md)

## 1. 决策与风险边界

三条 High 告警归结为两个问题。建议用一个实现 PR 处理两个根因并补齐回归测试。以主分支复扫结果、实际发布产物和浏览器验证共同验收。

| GitHub 告警 | 规则与命中位置 | 已确认的风险 | 处理决策 |
| --- | --- | --- | --- |
| [#1](https://github.com/SSBContestRunner/ssb_runner/security/code-scanning/1) · High | `js/redos` · [drift_worker.js 第 13665 行](https://github.com/SSBContestRunner/ssb_runner/blob/51b77a9/web/drift_worker.js#L13665) | 异常堆栈识别可能指数级回溯，长时间占用数据库 Worker。尚未证实外部请求可控制该输入。 | 修复上游依赖的解析逻辑，重新编译并验证发布产物。 |
| [#2](https://github.com/SSBContestRunner/ssb_runner/security/code-scanning/2) · High | `js/incomplete-url-substring-sanitization` · [WAF 测试第 36 行](https://github.com/SSBContestRunner/ssb_runner/blob/51b77a9/deploy/cloudflare/test/waf-rules.test.ts#L36) | 正式域名出现在任意位置即可通过断言，无法证明规则覆盖正式环境。 | 精确验证正式环境的路由、主机和来源。 |
| [#3](https://github.com/SSBContestRunner/ssb_runner/security/code-scanning/3) · High | 同上 · [WAF 测试第 37 行](https://github.com/SSBContestRunner/ssb_runner/blob/51b77a9/deploy/cloudflare/test/waf-rules.test.ts#L37) | Nightly 域名也存在同样的漏检。 | 与正式环境共用校验逻辑，分别验证各自的配置。 |

后两条命中测试。仓库中的 [WAF 规则](../../deploy/cloudflare/waf/rules.json) 已使用主机集合和精确路径比较，[Crash Proxy](../../deploy/cloudflare/crash-proxy/src/index.ts) 也检查来源和 Turnstile 主机集合。现有证据不能推断线上 WAF 可被绕过。本次核对范围止于仓库配置，未读取 Cloudflare 线上生效规则。

## 2. 消除数据库 Worker 的正则回溯风险

### 2.1 确认来源和兼容性约束

[pubspec.lock](../../pubspec.lock) 锁定 Drift 2.35.4、sqlite3 3.9.2 和 stack_trace 1.12.2。按 SHA-256 逐一比对，仓库中的两个资源均与 Drift 2.35.4 包内对应文件一致。下表供追溯旧版本，修复后须重新记录产物摘要。

| 仓库文件 | Drift 包内来源 | 修复前 SHA-256 |
| --- | --- | --- |
| `web/drift_worker.js` | `drift_worker.js` | `48c950cd8e3bc3cddb34816c860e228be8832bef07a297c27e9907c057ff8162` |
| `web/sqlite3.wasm` | `extension/devtools/build/sqlite3.wasm` | `e7451780e78c56ff864fe9317a0fbcd6aeb2e8de3beba7f5efd963202f7ec3d9` |

命中模式与 [stack_trace 的 Firefox / Safari 堆栈识别逻辑](https://github.com/dart-lang/tools/blob/main/pkgs/stack_trace/lib/src/trace.dart#L45-L67) 一致。识别函数名与参数时，同一段文本可以被重复分组以多种方式匹配。识别失败时，正则引擎可能反复尝试这些组合。详见 [CodeQL 对 ReDoS 的说明](https://codeql.github.com/codeql-query-help/javascript/js-redos/)。

核查时，[Drift 2.36.0 发布包](https://pub.dev/packages/drift/versions/2.36.0) 中的预编译 Worker 仍含相同模式。主应用单独升级 Dart 依赖也不会改变已提交的 JavaScript 文件。实施前重新检查上游，已有修复时优先采用通过下述验证的官方版本。

### 2.2 依赖修复与退出条件

1. **隔离构建依赖。** 在 `tool/web/` 下为 Worker 建立独立的 Dart 入口和锁文件，采用 [Drift 官方编译方式](https://drift.simonbinder.eu/platforms/web/#compilation) 与公开的 `WasmDatabase.workerMainForOpen` 入口。固定 SDK、编译参数、依赖版本和来源，校验与主应用解析出的 Drift 版本一致。
2. **修复源码。** 若上游仍未修复，针对锁定的 stack_trace 源码维护最小补丁。逐行、单向扫描堆栈帧，识别可选成员描述、参数、位置和行列号，避免对同一区间反复试探。保留无法识别时的既有降级路径。记录补丁来源、许可、上游跟踪项和适用版本。源文件摘要变化或补丁无法精确应用时停止构建。禁止改动共享 Pub 缓存或手改压缩 JS。
3. **检查影响范围。** 独立构建的补丁只影响 Worker。对实际编译出的主应用和其他 Web Worker 同步检查。若发现同一模式，在受影响的编译入口使用相同修复并重复验收，避免只替换一个文件就宣布完成。
4. **移除临时补丁。** 上游发布修复后，在无补丁的干净环境重建，完成复杂度、堆栈兼容、浏览器数据库和产物复扫。全部通过后，在同一升级 PR 删除补丁及其专用覆盖配置，保留自动构建和回归测试。

### 2.3 生成、校验和发布

保留仓库中的 `web/drift_worker.js` 作为机器生成文件，停止从依赖包手工复制。这样可继续支持 [本地调试使用的默认 URL](../../lib/platform/database/database_connection_web.dart)，也保留现有 CodeQL 对该路径的扫描。只有统一生成流程可以更新该文件。

| 环节 | 实施要求 | 失败处理 |
| --- | --- | --- |
| 更新依赖 | 固定构建环境，从锁文件重建 Worker，记录输入版本、补丁摘要及两个资源的 SHA-256。复核 [pubspec.yaml 的 WASM 配套要求](../../pubspec.yaml#L112-L118)。 | 缺少来源、版本不符或配套不明时停止更新。 |
| PR 校验 | 在干净目录重新生成并与提交文件逐字节比对。先确认两次干净构建一致，消除路径、时间戳等不稳定输入。 | 任一差异均列出文件与摘要并阻断合并。 |
| Web 构建 | [Web builder](../../tool/web/builder/bin/build_web.dart) 在计算资源名之前验证输入。保留内容哈希、URL 注入、预加载和 [Service Worker](../../web/sw.js) 缓存策略。 | 拒绝旧文件回退、未哈希残留和引用失配。 |
| 发布前 | [部署流程](../../.github/workflows/deploy-web.yml) 校验本次待上传目录内 Worker 和 WASM 的完整摘要、引用和扫描结果。对实际主应用 JS 也执行回归检查。 | 任一产物缺失、检查未运行或结果不符时停止部署。 |

当前 WASM 来自 Drift 包。历史上直接使用 sqlite3 3.9.0 发布的 WASM 曾因缺少 `dart.dispatch_trace` 导入而启动失败。自行编译后还需验证实际解析到的 sqlite3 绑定与 WASM 导入接口，不能仅凭版本号或哈希认定兼容。无须为本次正则修复强制替换已验证可用的 WASM。

### 2.4 回归验证

- **解析正确性**：覆盖 Firefox、Safari 的常见帧、缺少成员名、带参数、缺少列号、空行和原生帧。确认 V8 等其他格式的识别顺序、正常堆栈输出和异常降级行为保持一致。
- **复杂度**：在隔离测试中逐级增加合法及格式不完整的堆栈长度。优先检查扫描位置单向前进及总访问次数随长度线性增长。用独立进程超时兜底，记录运行环境和多轮耗时，避免单次计时波动决定验收。
- **浏览器行为**：Chrome、Firefox、Safari 分别验证首次打开、写入、关闭后重开、升级后读取既有记录和数据库异常返回。按浏览器能力分别覆盖 OPFS 与 IndexedDB 回退，确认持久化场景未静默切换至内存。记录实际后端和浏览器版本。
- **缓存升级**：从旧版已缓存页面升级，分别验证旧标签页与新页面。新页面必须加载同一次构建的主程序、Worker 和 WASM，旧数据仍可读取。验证离线重开和恢复联网后的更新。

## 3. 让 WAF 测试验证完整的路由与规则

### 3.1 分开维护实际配置和独立预期

[WAF 测试](../../deploy/cloudflare/test/waf-rules.test.ts#L31-L89) 在第 36、37 行查找域名子串，第 84–87 行又在配置原文和三条规则中重复查找。域名即使只出现在注释或 Origin 条件里，测试也可能通过。被测对象是 Cloudflare 规则表达式和 JSONC 配置，不能把整段文本当作一个 URL 解析。参见 [CodeQL 子串校验说明](https://codeql.github.com/codeql-query-help/javascript/js-incomplete-url-substring-sanitization/)。

从 [Wrangler 配置](../../deploy/cloudflare/crash-proxy/wrangler.jsonc) 分别读取顶层和 `env.nightly` 的路由及变量。复用 [现有配置测试](../../deploy/cloudflare/test/wrangler-config.test.ts) 的 JSONC 解析能力，排除注释，保留字符串内容。与下表的独立预期逐项比较，避免两份配置发生同样的错误时互相证明正确。

| 环境 | 唯一路由 | 唯一允许的 Origin | Turnstile 主机 |
| --- | --- | --- | --- |
| 正式 | `app.ssbrunner.com/api/crash` | `https://app.ssbrunner.com` | `app.ssbrunner.com` |
| Nightly | `nightly.ssbrunner.com/api/crash` | `https://nightly.ssbrunner.com` | `nightly.ssbrunner.com` |

两个环境的 Zone 均为 `ssbrunner.com`，Turnstile 均为必需，动作均为 `crash_report`。先检查条目数量与唯一性，再精确比较集合及环境归属。多余条目、重复条目、错误协议或路径均应失败。

### 3.2 验证三条完整表达式

按阶段和唯一的 `ref` 定位 [受管规则](../../deploy/cloudflare/waf/rules.json)。测试侧依据独立预期构造三条完整表达式，逐个比较词法单元。只忽略字符串字面量以外的无意义空白，保留引号内内容、括号、运算符、否定范围及条件顺序。固定主机集合的生成顺序，等价重排需要显式评审。无需引入通用规则解释器，也不复用部署侧的表达式生成逻辑作为测试预期。

三条规则均须启用，动作均为阻断，范围均严格限定为表中两台主机与精确路径 `/api/crash`。主机集合使用 Cloudflare 的集合成员判断，路径和来源使用相等比较，具体语义见 [Cloudflare 规则运算符](https://developers.cloudflare.com/ruleset-engine/rules-language/operators/)。

| 规则 | 阶段 | 额外核对内容 |
| --- | --- | --- |
| `ssb_crash_proxy_edge_filter` | P0 | 仅允许 POST，检查 JSON 内容类型前缀、同源请求标志、主机与 HTTPS Origin 的逐一配对。保留缺少必要请求头时拒绝请求的逻辑。 |
| `ssb_crash_proxy_require_turnstile_header` | P1 | 令牌头长度为 20–2048，包含边界。缺失或长度不符时阻断。令牌真实性仍由 Worker 验证。 |
| `ssb_crash_proxy_ip_rate_limit` | P0 | 按机房和来源 IP 计数，当前配置为 10 秒 3 次、缓解期 10 秒。检查计数维度、阈值、窗口和动作。 |

继续覆盖 Free 计划规则数量限制、[仅选择 P0 与全量选择](../../deploy/cloudflare/scripts/apply-waf-rules.mjs)、移除内部阶段字段，以及合并时保留非受管规则。整改以测试为主，不需要向 Cloudflare 写入规则。

### 3.3 反向测试与行为测试

每次只对内存中的一份配置副本改变一个条件。原始配置应通过，变体必须因对应字段或规则失败。错误信息包含环境、规则标识和差异位置。

| 变体 | 应发现的问题 |
| --- | --- |
| 删除、增加或重复任一主机，域名仅保留在注释或其他条件中 | 集合、数量或有效路由与预期不一致 |
| 互换两环境的 Origin 或 Turnstile 主机，同时改错 Wrangler 与 WAF | 独立预期能识别环境错配及同步误改 |
| 放宽主机或路径比较，改动逻辑连接词、括号、否定范围 | 完整表达式比较失败 |
| 移除请求头检查，改变令牌长度上下界，停用任一受管规则 | 条件或启用状态退化 |
| 改动限流作用域、计数维度、窗口或缓解期 | 限流策略发生偏移 |

配置测试验证仓库声明。另在现有 Crash Proxy 请求测试中验证正常同源请求、跨环境来源、缺少必要请求头与令牌校验失败的处理。分别执行 P0 和全量的本地部署预演。预演只验证待提交内容，不能证明线上配置已经生效。

## 4. 持续检查和仓库设置

| 层次 | 后续实施动作 | 判定依据 |
| --- | --- | --- |
| 现有 [CI](../../.github/workflows/ci.yml) | 将反向用例接入现有 Cloudflare 测试。Web 构建增加干净重建、资源配对和发布目录校验。 | 测试失败、摘要不同或关键文件缺失均阻断。 |
| 现有 [Security 工作流](../../.github/workflows/security.yml) | 保留 JavaScript/TypeScript、Python、Actions 和每周扫描。保留原扫描类别与路径，新增独立的 Web 产物分析，显式纳入生成的主程序与 Worker。 | 检查分析文件清单，确认目标 JS 实际被分析。另对最终文件检查已知危险模式，避免压缩文件被跳过时出现假通过。 |
| GitHub 合并保护 | 仓库管理员在针对 `main` 的 [Ruleset](https://docs.github.com/en/code-security/how-tos/find-and-fix-code-vulnerabilities/manage-your-configuration/set-merge-protection) 中要求 CodeQL 结果，安全阈值选 High or higher。 | 启用前验证普通 PR、Fork PR 与文档专用 `[skip ci]` PR。若缺少结果会导致误阻断，先解决触发条件与权限兼容，再强制执行。 |
| 依赖与密钥管理 | 将 Worker 新锁文件纳入 OSV 扫描和摘要。建议按严重程度阻断 High/Critical，缺少评级时单列审查。建议管理员另行开启 Secret Scanning。 | 保留 SARIF 和扫描失败信息。密钥扫描与 OSV 加固独立记录，不作为三条 CodeQL 告警已修复的证据。 |

构建与扫描应使用同一提交的产物，记录提交号、构建参数、产物摘要及扫描类别。发布若因环境变量不同而重新构建，必须检查重新构建的文件。不得为了上传扫描结果向不受信任的 PR 授予写权限或部署密钥。

## 5. 交付、验收与回滚

### 5.1 一个实现 PR，三个独立提交

1. 更新 WAF 与 Wrangler 的测试，补齐三个受管规则和两个环境的正反向用例。
2. 引入 Worker 源码入口、锁文件、必要的临时补丁、配套资源校验和重新生成的文件，更新构建及维护说明。
3. 接入 CI 与发布产物检查，保留原有 CodeQL 扫描。仓库管理员单独记录合并保护与密钥扫描的实际启用情况。

### 5.2 完成标准

- [ ] **合并前**，WAF 原始配置通过、所有反向用例按预期失败、两种部署预演通过。无需为使测试通过而放宽生产规则。
- [ ] **合并前**，独立重建结果一致，Worker 和主应用均已检查，浏览器、存储、异常堆栈与缓存升级验证有记录。没有排除测试目录、生成文件或对应查询。
- [ ] **合并后**，核对 `main` 最新实现提交的 CodeQL 分析已完成，原告警 #1、#2、#3 均显示为 Fixed，且无因文件移动、重命名或扫描类别变化产生的等价新告警。手动关闭告警不计入完成。
- [ ] **发布时**，先在 Nightly 核对资源摘要、版本切换和既有数据，再验证正式环境本次构建。两次发布分别保留构建和扫描记录。

### 5.3 失败处理与回滚

- **测试或构建失败**：停止合并或部署。按配置差异、依赖锁、补丁适用性、编译器版本和 WASM 兼容性排查。不得自动回退到未修复的官方 Worker。
- **Nightly 出现数据库异常**：暂停正式发布，切回上一套已验证的完整 Web 产物，包括主程序、Worker、WASM、入口页及 Service Worker。保留用户数据库，不通过清空本地数据解决版本错配。
- **回滚版本仍含原告警**：明确标记风险重新存在，保持整改任务开放。恢复发布前重新通过完整验收。WAF 测试与运行时资产可独立回退，无须变更线上防火墙。
