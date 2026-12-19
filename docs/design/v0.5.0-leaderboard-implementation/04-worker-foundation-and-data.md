# 阶段 4：Worker 地基与数据模型

> 前置：阶段 1（G1）。后续：阶段 5–9、11–13。完成门：**G4**。
> 依据：[后端文档](../../research/v0.5.0-leaderboard-backend.md) §4–§6；[业务文档](../../research/v0.5.0-leaderboard-business-logic.md) §3、§5、§6、§7.3、§7.7、§8.1。
> 目标：建立独立排行榜 Worker 的部署边界、D1/R2 模型、请求/错误基座与本地测试台。**还不开放任何业务端点**。

## 1. 先定的边界

- 运行时代码位于研究文档定出的 `deploy/cloudflare/leaderboard/`，与静态站、崩溃代理、分享页独立部署、独立回滚。
- stable/nightly 使用不同 Worker 环境、D1 数据库、R2 bucket、签名信任配置、预算与域名；测试/夜间成绩永不进主榜。
- Web API 与 Flutter Web 页面同域：`https://app.ssbrunner.com/api/lb/v1/*` / `nightly.ssbrunner.com`。无现有凭据、需要从响应 body 取 Bearer 的桌面端点走**另一个主机名**；这个主机不能向 Web 页面源开放可读 CORS，不使用 Cookie 鉴权，不能只靠同源不同路径、UA 或自定义头区分。具体主机名、证书与 CORS 白名单作为环境配置和发布前置，不在源码里写死。
- D1 写权限是数据库级，等同可伪造票与成绩。运行时 Worker、补池入库通道、管理操作分别使用独立凭证/入口；CI 与打包 job 没有生产 D1 直写凭证。本阶段建立**受保护的管理访问、操作者身份、双人审批记录与 `admin_audit` 写入骨架**（第 11 阶段的认领等流程依赖它）；具体复核/密钥管理操作在 12 阶段、窄入库在 13 阶段开通。
- 题目包和清单的签名私钥永不进入 Worker、D1、R2 或 CI。Worker 只持有只读的公钥/摘要配置，按 `manifestVersion` 唯一映射。
- 工程工具链与 CI 接线（对齐 `release/v0.5.0` 的 `deploy/cloudflare/` 门禁）：
  - `deploy/cloudflare/biome.json` 的 `files.includes` 纳入 `leaderboard/src/**/*.ts` 与 `leaderboard/test/**/*.ts`；
  - `deploy/cloudflare/package.json` 扩展 `types:leaderboard`、`typecheck`（覆盖 `leaderboard/tsconfig.json`）、`test:leaderboard`（接入 `npm test`）、`dry-run:leaderboard` 与 `dry-run:leaderboard:nightly`；
  - `deploy/cloudflare/test/wrangler-config.test.ts` 纳入 `leaderboard/wrangler.jsonc`（校验有效 UTC `compatibility_date` 以及 `observability.enabled=true` 与 `traces.enabled=true`）；
  - 新增 npm 依赖（含本地 `workerd`/测试台依赖）锁定在 `deploy/cloudflare/package-lock.json` 并通过 `.github/workflows/security.yml` 的 `osv-scanner` High/Critical 门禁。

## 2. 逻辑模块与依赖方向

不要把所有规则放进路由处理函数。G4 即建立如下边界，后续阶段往里填实现：

| 模块 | 职责 | 禁止 |
|---|---|---|
| 协议/纯领域 | 规范化、计分、时间轴判定、规范编码/哈希、`boardKey`/`window_key` 构造、错误分类 | 不读 D1/R2、不依赖请求对象、不读取系统时间 |
| 信任/清单 | 加载只读版本→唯一密钥映射；验签；判断有效期/最低版本/允许集合；读取清单条目 | 不信任清单自选算法/密钥；缓存不跨策略 |
| 题包访问 | 按对象键取 R2、严格解码、核对完整哈希；isolate 内小 LRU | 不加载生成器、不查完整 cty 表、不暴露 `packObjectKey` |
| 身份/会话 | 注册、恢复码、token 摘要/版本、Cookie/Bearer 入口、同意 | 不落明文 secret；不在日志中输出 secret |
| 票/供给 | 原子发票、`start`、弃票、配额、预算、外部发放账本客户端 | 不用先写后判；不从 seed_pool 状态推导交卷授权 |
| 提交 | 鉴权→归属→结构→幂等→时间→包→结算的单一管线 | 不在错误路径里消费票、不重复计分公式 |
| 榜单 | 物化重算、公开读取、个人名次、缓存版本 | 不在读请求中扫 `runs`; 不从不同 run 拼接 best_* |
| 存储/CAS | D1 batch 封装、条件更新、run/board 原子重算、额度高水位 | 不用无条件的读后写；不把 D1 当外部账本 |
| 管理/入库 | 双人复核、审计、窄入库、撤销、备份工具 | 不进公共路由的未鉴权入口；不接受任意 SQL |

所有领域函数必须可脱离 HTTP 和数据库单测；请求处理函数不自行实现第二份计分或时间逻辑。

## 3. D1 数据模型

以下是**逻辑模型**，不是可照抄的 SQL。字段命名可随仓库风格微调，但每条约束必须在迁移和测试中存在。

### 3.1 表与关键约束

| 表 | 责任 | 必须存在的字段/约束 |
|---|---|---|
| `players` | 匿名身份与凭据摘要 | `id` 为不可公开的内部/恢复键；独立 `public_id`（公开榜不透明标识，不复用 `playerId`）；`claim_only`（仅限申诉的未绑定账号）、`binding_version`、`station_callsign`、`name_norm`、`station_continent`（解绑后三者为空）、`callsign_verified`、`callsign_changed_at`、`display_name`、`hide_callsign`；`token_hash`、`token_expires_at`、`token_version`、`last_seen_at`；`recovery_hash`；`consent_version`、`consented_at`；`status`、`delete_requested_at`、`purge_after`、`created_at`。`public_id` 全局唯一、`name_norm` 在活跃身份中唯一 |
| `deleted_callsigns` | 90 天呼号墓碑 | `name_hmac`、`key_version`、`source`（主动改呼号/删号/管理改判）、`deleted_at`、`purge_after`；只存 HMAC 与到期时间，不存明文呼号；墓碑键不存 D1 |
| `seed_pool` | 可用/已发/撤销的变体元数据 | 唯一 `pack_hash`；`pool_epoch`、seed、大洲、`variant_nonce`、版本、`pack_object_key`、`pack_length`、`max_score`、质量向量、`manifest_version`、`pick_rank`、`status`、`issued_at`；`pick_rank` 非空且在发票候选范围唯一；索引覆盖“维度+大洲+status+pick_rank” |
| `tickets` | 一次排位票的完整事实 | `id`、`player_id`、`run_id`（唯一）、`issue_attempt_id`（同一玩家内唯一）、赛制/模式/难度/时长/呼号/大洲/Seed/nonce/`pack_hash`/`pack_object_key`/长度/`max_score`/清单与全部版本/`binding_version`、`accent_id=auto`/`consent_version` 快照；`reserved_at`（D1 预留/配额归属时间）、`quota_day`、`reservation_expires_at`（未确认预留的存活上限）、`status`、`malformed_attempts`、`issued_at`（账本确认交付时写入）、`started_at`、`expires_at`、`consumed_at`、`consumed_reason`、`ledger_confirmed_at`（为空时不可交付/不可 start；与 `issued_at` 同时写入）。`run_id` 唯一索引；`pack_hash` **全表唯一**（含放弃/过期/被拒）；`(player_id) WHERE status=open` 唯一索引；`(player_id, quota_day)` 配额查询索引 |
| `runs` | 裁决结果、审计与榜单来源 | `id=run_id` 主键；票/玩家快照、成绩/计数/客户端 raw 不作为权威、`pack_hash`、各版本、`board_key`、`binding_version`、`finished_at_ms`、`initial_status`、当前 `status`、`review_reason`、`visibility`、`leaderboard_eligible`（默认 1，争议旧绑定永久置 0）、`risk_score/risk_flags`、`quarantined_at`、`review_*`、`reject_reason`、`started_at`、`submitted_at`、`ended_at`、`payload_sha256` **NOT NULL**（语义 rejected 均有合法规范载荷）、明细对象键与到期时间。`(player_id, pack_hash) WHERE status IN (verified,quarantined)` 唯一；榜单重建索引覆盖 `(player_id, board_key, status, visibility)` 与 `ended_at`。`ended_at = started_at + durationSeconds × 1000`（未开始即拒绝时为空），不用提交时刻 |
| `submission_rejections` | 没有合法规范载荷的耗尽型拒绝审计 | `run_id` 主键（与票 run_id 同源）、`ticket_id` 唯一、`reason`（含 `malformed_attempts_exceeded`）、尝试次数、发生时间；不存原始请求体/假 `payload_sha256`；成功/语义 run 不在本表；阶段 7 的共享拒绝写入原语同时负责带条件消费票和带条件写这张表 |
| `player_board_scores` | 每玩家每榜每窗口的物化 | 主键 `(player_id, board_key, window_key)`；`run_count`、`top1..top3`、`board_total`、`best_qso`、`best_rate`、`best_end`、`best_run_id`、更新时间。`board_total` 为整数排名键；`best_*` 必须来自同一局；排名索引匹配最终 `ORDER BY`。榜单查询只读本表 |
| `player_quota_high_water` | 账本恢复后的玩家配额下限 | `(player_id, utc_day)` 与高水位计数；发券时与票表实际计数取最大值，防止 D1 恢复回滚配额 |
| `daily_budget_high_water` | 账本恢复后的全局/分区预算下限 | `(utc_day, scope, partition)` 与高水位；发票 gate 对 D1 计数器与它取最大值，不能只恢复玩家配额 |
| `ledger_issued_packs` | 发放账本的恢复投影 | `pack_hash` 主键；由外部账本重建/校正；发票 gate 必须要求该 hash 不存在，即使快照中 `seed_pool` 行缺失或重新导入也不可再发 |
| `ledger_issued_attempts` | 已用领票 attempt 的恢复投影 | `(player_id, issue_attempt_id)` 主键与关联 `ticket_id`/`pack_hash`；由账本重建；同 attempt 重试不再触发新插入/烧包 |
| `rate_counters` | IP/ASN/恢复码失败等短时计数 | `day_bucket`、`scope`、`subject_hmac`、`count`、`expires_at`（48h）；只存 HMAC，不存明文 IP；密钥与库分离 |
| `daily_budget_counters` | 注册/发票全局日预算与分区 | `(utc_day, scope, partition)`、计数值；用原子条件递增，不可先读后写；上限与冻结策略由只读配置给出 |
| `callsign_claims` | 认领申请与复核状态（第 11 阶段细化） | 申请者/目标身份的不透明 ID、状态、证据引用、复核人、时间；不在该表存 token/恢复码/原始证件 |
| `admin_audit` | 管理操作审计 | 操作人、动作、目标、前后值摘要、原因、时间；`before/after` 禁止写 token/恢复码或其哈希，删除时脱敏呼号/展示名；双人审批记录必须可追溯 |
| `settlement_outbox` | D1 事务内待归档记录 | `run_id` 主键、`ticket_id` 与 `event_id` 唯一、密文摘要、加密终态、创建及确认时间。结构耗尽和放弃无 run 时亦可写入。字段与回执见后端 §6.3 |
| 结算日志与补偿 | D1 恢复边界外 | 按事件 ID 只追加、摘要冲突冻结。原票唯一的补偿审批与核销关联另存，恢复后不可二次使用 |
| 外部发放账本 | **不在 D1** | 独立只追加存储；记录已发 `packHash`、`issueAttemptId`/`ticketId`、玩家不透明关联、UTC 日/账户 cohort，从而可重建 quota/预算/已发/已用 attempt 投影；不存明文呼号/token/恢复码（阶段 6、13） |
| 外部安全与生命周期日志 | **不在 D1** | 独立只追加事件流；记录凭据版本高水位、注销/撤销、墓碑、隐藏/封禁等状态变更，用于 D1 恢复时阻止旧凭据/已删账号复活；只存不透明 ID/版本/HMAC，不存明文 secret（阶段 1 R11、11、13） |
| R2 明细对象 | 逐题提交证据 | 不是 D1 表；按 `runId + payloadHash` 定位的私有对象，内容、写入顺序、保留期由阶段 8、13 决定；没有公网读路径 |

迁移验收时逐项核对：`players.public_id`、`players.hide_callsign`、`players` 的 token 生命周期状态、`tickets.issue_attempt_id`/`consent_version`/`reserved_at`/`quota_day`/`reservation_expires_at`/`ledger_confirmed_at`、`runs.started_at`/明细对象键/到期时间、`submission_rejections`、`player_quota_high_water`、`daily_budget_high_water`、`ledger_issued_packs`、`ledger_issued_attempts`、`daily_budget_counters`、`callsign_claims`，以及 §5 的外部安全生命周期日志。这些是补全，不改变业务规则；若与研究对象字段名冲突，在 G1/C12 的决策记录里对齐。

### 3.2 约束与状态的执行原则

- 唯一索引是并发安全的最后防线：`tickets.run_id`、`tickets.pack_hash`、`tickets_one_open`、`seed_pool.pack_hash`、`runs` 的进榜唯一索引不能省；条件插入/条件更新失败要通过重读判定冲突类型，不能笼统当 `422`。
- `status` / `visibility` / `consume_reason` 的值必须是枚举白名单；状态组合用 CHECK（或在 D1 能力范围内用迁移测试证明）与写入函数共同约束，不能只靠路由里的 `if`。
- 所有时间存 UTC 毫秒整数；日/周/月边界由服务端统一计算。客户端传入的时间戳只作待校验数据，不能写入 `started_at`、`ended_at`、`issued_at`、`now`。
- 发券、消费票、写成绩与重算榜单使用 D1 batch 原子执行。批次里不能依赖上一条语句的 `changes()` 做分支，也不能在两条语句之间回到 Worker 读 `changes()` 再决定下一步；每条写入必须自己带同样的条件（条件插入/条件更新），整个 batch 在同一事务中串行执行，提交后再读持久化结果判胜负。具体事务布局在阶段 6、8、9 固化。
- 不增加业务逻辑触发器；D1 约束和索引负责不变量，业务状态转换由唯一的写入函数负责，便于测试和审计。
- 迁移只前进、向后兼容：先加列/表/索引，再部署依赖它们的代码；破坏性清理另起阶段并在旧 Worker 不再需要该列后做。每个迁移须在空库与上一版样本库上连续执行、重复执行安全，测试中保留 rollout 期间新旧 Worker 共存的最小兼容断言。

## 4. HTTP 请求与安全基座

### 4.1 统一请求管线

- 路由统一在 `/api/lb/v1` 下，版本化；响应错误统一 `application/problem+json`，机器可读 `type`/`code` 由 G1 冻结，不回显堆栈、SQL、对象键或内部 ID。
- 一个请求只采一次 `now`（服务端时钟）放入 RequestContext；鉴权耗时后不复用被污染的时间。测试可注入该时钟。
- 交卷路由在**读正文前**完成鉴权与按路径 `runId` 的票归属查询（阶段 7 实现）；通用中间件不能提前解析/缓存完整 body，否则破坏 `401/403` 无副作用与 `413` 先计数语义。
- 通用错误映射集中管理：`202/400/401/403/409/410/413/422/429/5xx` 的分类和副作用只在一处产生；禁止在业务函数里随手返回另一个码。
- 安全响应头：JSON `content-type` + charset；`cache-control: no-store` 默认，只有显式标注的公开榜读接口可短缓存；`x-content-type-options: nosniff`、`referrer-policy: no-referrer`。CORS 只对白名单 Web origin 精确开放；Cookie 模式才允许 credentials；桌面独立主机不向 Web 源开放可读 CORS。
- Cookie（阶段 5 落地）：`__Host-` 前缀、`Path=/`、`Secure`、`SameSite=Strict`、无 Domain；写请求做 Origin 校验与 double-submit；token 不进 localStorage。Web 入口的 token 下发行为边界见阶段 5。

### 4.2 请求大小与输入

- 通用写接口上限 256 KiB；要求 `Content-Length` 存在且可解析，拒绝 `Transfer-Encoding: chunked` 与非 `identity` 的 `Content-Encoding`；超限在读取/解析正文前拒绝。
- 只接受已声明 `Content-Type` 的 JSON；拒绝未知字段、浮点、`null`（除 schema 明示可空）、超长字符串与深度异常对象。长度/字段上限由 G1 常量统一导出。
- 公开榜单的维度参数、窗口、排序/分页参数走枚举/数值白名单，查询只用参数化语句；禁止字符串拼接 `ORDER BY`，禁止信任 `X-Forwarded-For`。客户端 IP 只取 `CF-Connecting-IP`，ASN 只取平台提供的同源字段。
- 限流分两层：Cloudflare Rate Limiting/WAF 是第一层，端点和玩家/网络的业务计数是第二层；端点级超频返回 `429` 与 `Retry-After`。IP/ASN 研究阈值默认是软标记/风险信号，不能自动变成对共享出口的硬封。

### 4.3 日志与观察性

- 结构化日志只含请求 ID、路由模板、状态码、错误码、耗时、必要的计数/版本；**不记录**正文、token、Cookie、恢复码、呼号明文、完整答案或对象键。请求 ID 不可从客户端注入敏感内容。
- 观察性开关与采样遵循现有 Cloudflare 部署方式；本阶段先定义字段和基本计数，完整阈值、告警与降级在阶段 13。
- Worker 不向响应/错误/日志暴露 `packObjectKey`、密钥材料、内部 SQL 或完整清单内容。

### 4.4 信任配置与 R2

- 启动/请求读取只读配置：`manifestVersion → keyId/公钥或摘要`、`accept_existing`、`issue_new`、最低版本、有效期策略、`START_GRACE_MS`、`SUBMIT_GRACE_MS`、`CLOCK_TOLERANCE_MS`、内容/规则常量。缺关键项或配置格式不合法时整个环境 fail-closed，而不是默认放行。
- R2 bucket 私有，关闭 `r2.dev`/公开域名/listing；只读绑定给运行时。包对象按内容寻址；可加 isolate 内 LRU，但缓存键至少含 `packHash`/对象键/版本，不能把“验签策略”随对象缓存。
- 题目包取用必须先过阶段 7 的验签/交叉断言；G4 只提供 trust/pack 接口与拒绝无效配置的单测，不开放取包路由。

## 5. 环境、迁移与本地测试台

- Wrangler 配置在 G4 就区分 stable/nightly 绑定；本地用 workerd + 本地 D1/R2 运行。测试环境自带符合阶段 1 协议的测试签名公钥、小型合成包/清单、空数据库与时延向量，足以验证 schema/trust/pack 接口；**不依赖阶段 3 的真实离线生成流水线**，阶段 3 完成后可把真实格式测试包追加进同一装载器。测试资源不能与生产绑定。
- 提供仅本地/CI 使用的 fixture 装载器，通过受控导入接口创建玩家/票/run；生产不注册这条路由/工具。禁止用环境变量在线上开启测试后门。
- 并发/故障注入是测试台的一等能力：并发执行同一条件插入、并发消费同一票、D1/R2 读失败、清单读取失败、写事务中途失败、R2 对象缺失、重复 runId 重试。测试应断言：无部分行、无错误消费、无 5xx 变成 `rejected`。
- 迁移测试要覆盖：空库 → 最新版；上一版本样本库 → 最新版；连续两次启动不重复应用；`EXPLAIN`/查询计划确认榜单索引可用。G4 只要求关键唯一约束和基本查询的索引命中，榜单读的完整性能验证在阶段 9。

## 6. 工作包

| 编号 | 工作 | 完成判据 |
|---|---|---|
| 4.1 | Worker 目录、环境配置、D1/R2 绑定与独立部署骨架 | stable/nightly 绑定分离；无业务路由；无生产写凭证进 CI；接入 `biome ci`、`tsc --noEmit`、`wrangler-config.test.ts`、`npm test` 与 `package-lock.json` OSV 检查 |
| 4.2 | D1 迁移与约束、索引、数据字典 | 表/列/枚举/唯一约束/条件唯一索引覆盖 §3；空库与旧库迁移通过 |
| 4.3 | 领域模块边界与纯函数接口 | 协议、存储、票、校验、榜单各有独立可测入口；无第二份计分/时间实现 |
| 4.4 | 请求管线与错误/安全/日志基座 | 错误 response 形状、大小限制、CORS/headers、单次 `now`、no-store 及注入能力可测 |
| 4.5 | trust/pack 只读接口与配置校验 | 缺版本/密钥冲突/配置不合法时 fail-closed；未开放业务取包 |
| 4.6 | 本地测试台与 fixture 装载 | 本地 D1/R2、时钟、并发与故障注入、测试密钥全可重复 |
| 4.7 | 管理访问、操作者身份、双人审批与 `admin_audit` 写入骨架 | Cloudflare Access/硬件密钥边界、审批记录和审计写入可测；供阶段 11 认领、阶段 12 复核使用；不开放公共路由 |

## 7. 测试与退出条件（G4）

- [ ] 空库与上一版样本库迁移通过；重复执行安全；关键唯一约束/条件唯一索引和发票、榜单、幂等查询的查询计划有证据。
- [ ] 同一并发场景在本地 D1 上能复现约束冲突并映射为稳定冲突，不出现部分写入或 5xx 误判。
- [ ] 请求基座能证明：超限/非法头/未知字段不进入业务；错误映射集中；请求只读一次时钟；`no-store` 与安全头达标；日志不含敏感值。
- [ ] 只读信任配置的缺失、冲突、未知算法和缺失密钥导致拒绝；R2 私有且无公开路径。
- [ ] 没有注册任何公开业务端点（健康检查与受保护的管理基座除外），所有预算/开关默认关闭；管理基座拒绝普通 token 与未完成双人审批的操作。
- [ ] 环境与凭证边界写入部署说明：stable/nightly 分离、桌面独立主机占位、测试后门不生产、CI 不持 D1 写凭证。
- [ ] 管理审计写入不包含 token/恢复码/其哈希或明文呼号，双人审批记录可追溯；阶段 11 的认领路径已经可以依赖这套基座。
- [ ] `deploy/cloudflare/leaderboard/` 已通过 `biome ci .`、`tsc --noEmit`、`wrangler-config.test.ts`、`npm test` 与 `osv-scanner`（`deploy/cloudflare/package-lock.json`）门禁。

G4 完成后，阶段 5 可以在真实身份数据模型上实现注册/会话；阶段 6 可以使用测试池实现发票；但生产数据仍应保持关闭，直到外部账本、清单信任和上线门槛全部通过。

## 完成证据入口（G4）

- 部署与配置：`deploy/cloudflare/leaderboard/wrangler.jsonc`、`wrangler.ingest.jsonc`、
  `wrangler.desktop.jsonc`、`src/config.ts`；`deploy/cloudflare/test/wrangler-config.test.ts`
  守卫兼容日期、observability/traces、stable/nightly 独立 D1/R2 绑定、路由、失败关闭变量与
  无密钥。
- 迁移与测试台：`migrations/0001_init.sql`、`migrations/0002_ops_indexes.sql`、
  `test/harness/{sqlite-d1,memory-r2,harness}.ts`、`test/migrations.test.ts`（空库→最新、
  幂等重放、索引/约束/枚举）。
- HTTP/PII/外部日志：`src/http/**`、`src/external/**`、`src/domain/{flags,outbox,securityLog}.ts`、
  `test/http.test.ts`。
