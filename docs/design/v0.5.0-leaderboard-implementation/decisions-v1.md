# Protocol v1 实施裁决记录（G1 / R1–R12）

> 本记录关闭阶段 1 §3 的全部待决项，并给出各裁决在实现中的落点。规范正文见
> [protocol-v1.md](./protocol-v1.md)。未列入的细节以该规范与共享夹具
> `fixtures/leaderboard/v1/` 为准；若实现与本研究文档冲突，以本记录与规范为准并
> 同步回写研究文档。

| 编号 | 最终结论 | 实现落点 |
|---|---|---|
| R1 | 客户端 `packHash` 不符为语义拒绝 `422`（消费票）；清单/条目/包字节/哈希/满分上界等自控事实不一致返回 `503 not_committed` / `pack_integrity_failed`，不消费票、写告警并冻结相关批次。`POST /runs/{runId}/result` 区分 `200`、`202`、`503 not_committed`、`503 outcome_unknown`；`GET /runs/{runId}/result` 只读查证。首次裁决不随复核变化。 | Worker `submission`、`settlement`；错误矩阵夹具 |
| R2 | 保持 `runs.payload_sha256` 非空。无合法规范载荷的耗尽型拒绝写独立 `submission_rejections`（`run_id` 主键、`ticket_id` 唯一，无伪造哈希）；结构耗尽后续请求先按此表回执，待确认 `202`，确认后回放 `422`。语义拒绝仍写 `runs(status=rejected)`。 | 迁移 `0001`、共享拒绝原语 |
| R3 | 所有合格成绩写入时同时维护 `all`、`week`、`month` 三窗；窗口按 `ended_at` 的 UTC 桶归属；公共 API 与内部物化覆盖三窗。 | `player_board_scores` canonical 重算 |
| R4 | 明细持久化属于成功提交路径：接受型裁决（`verified`/`quarantined`）先在私有 R2 写 `runs/{runId}/{payloadSha256}` 对象并确认可读，再进入 D1 消费批；写入失败 `503` 不消费；D1 失败允许孤儿按引用清理。 | `details` 模块、R2 绑定 |
| R5 | 单局排序 `verifiedScore DESC, verifiedQsoCount DESC, rate DESC, endedAt ASC, runId ASC`；best_3 的 `best_*` 必须全部来自组内排名第一的那一局；`run_count` 不封顶；速率由服务端 `verifiedQsoCount` 与票面时长计算。 | `leaderboard` 重算 SQL、夹具/测试 |
| R6 | Web 同源入口注册/找回只 `Set-Cookie`、body 无 token；桌面无凭据入口走独立主机（部署配置，不对 Web 源开放 CORS、不用 Cookie）。`POST /me/privacy` 需恢复码、持久化 `hideCallsign`、写审计+安全日志、推进缓存 epoch。首次上传同意由受鉴权的 `POST /me/consent` 落库，领票时快照进票，提交写入 run 审计。 | Worker 主机模式配置、`identity`、`lifecycle` |
| R7 | 时间锚点原点为服务端 `startedAt`；`start` 返回 `startedAt` 与 `serverNow`，客户端用同进程单调时钟与 RTT 中点映射；`RTT/2 + 计时精度 > 5000ms` 或错过首题 65s 窗口则失败/放弃，不提交不自洽时间轴。v0.5.0 不支持进程重启续跑。 | 客户端锚点模块、阶段 10 文档 |
| R8 | 领票请求携带 128 bit `issueAttemptId`；同玩家 attempt 唯一。重试先查票/投影：已确认返回同票当前状态，未确认按同事件幂等补账本并确认后才返回；过期/已消费只返回终态；不同 attempt 仍受“一玩家一 open”约束。 | 迁移唯一索引、`tickets` 发票流程 |
| R9 | 供给阈值只收紧新发票；已发票未过期票的 `start`/提交不因停止新发票失效。显式 incident 模式经双人批准可暂停在途提交，写入前返回 `503 not_committed`，在途写入按查证。 | `supply`、`flags`、管理审批 |
| R10 | `score > maxScoreForServed`、`maxScoreForServed > pack.maxScore` 或违反 `packLength` 独立绝对上界均按服务端故障 `503 not_committed`，不截断、不写榜、不写 rejected；冻结相关批次并告警。 | 结算上限校验 |
| R11 | 安全与生命周期日志独立于 D1 恢复边界、只追加；覆盖凭据高水位、注销/撤销、墓碑、可见性/隔离/认领资格、`hide_callsign`、封禁；只存不透明 ID/版本/原因/HMAC。发放账本事件含 `issueAttemptId` 与 `ticketId`，用于重建 `ledger_issued_packs`、`ledger_issued_attempts`、`player_quota_high_water`、`daily_budget_high_water`，且是发票 gate 输入。恢复时先只读对账；`intent+aborted` 忽略，凭据 intent-only 保守失效，收紧状态视为已发生，放宽状态不自动生效。 | 外部适配器（R2/本地）、恢复工具、测试 |
| R12 | 扩展 `GET /me` 返回 `quota{limit,used,remaining,resetsAt}` 与 `currentTicket`（仅已确认、未过期、本人 `open` 票；同形票面 + 只读 `status`/`startedAt`，否则 `null`），`no-store`，只按凭据玩家返回。 | `/me` 处理器、票视图 |

## 其他冻结项

- **包哈希字段**：`packMap` 精确字段见 protocol-v1 §2.3；`poolEpoch` 与
  `manifestVersion` 不进包哈希；`variantNonce` 进入。
- **清单条目字段**：`{packHash, objectKey, length, maxScore, stationContinent,
  variantNonce}`，`length = packLength`（题数）；对象完整性由 `packObjectKey`
  内容寻址保证。
- **`/runs/{runId}` 权限**：本人且 `status in (verified, quarantined)` 且
  `visibility = public`；`hidden/rejected`、非本人、不存在统一 `404 not_found`；
  响应 `no-store`，不回传真值/前缀/大洲/对象键/风险证据。
- **隐藏后可见性**：`hidden` 不进入公开榜/`/mine`/`run_count`；`unhide` 后按同一资格
  重算。`quarantined -> rejected` 后仅本人结果摘要可见（不返回逐题明细）。
- **公开榜匿名字段**：`hideCallsign=1` 时返回 `callsign=null`、`displayName=null`，
  客户端以 `Anonymous` + `publicId` 展示；任何公开响应不含 `playerId`。
- **配额与预算**：每日 3 次（注册当日 1 次，自 `createdAt` UTC 日起算）；UTC 日桶；
  预留即计数；高水位与票表计数取最大值。预算 `min(DAU×3, available/60)`，按
  `new/old/whitelist` 分区；默认配置 `dau=150`、`availableReserveDivisor=60`、
  每分区上限可由只读配置覆盖。
- **供给阈值**：`<60` 补池准备、`<45` 告警、`<15` 停新号、`<7` 只留老号、
  `<3` 停止新发票并只读；已发票在途票不受影响。
- **结构错误计数**：每票每请求一次，`400/413` 通过条件更新原子递增，仅归属通过且票
  仍 `open`；第 3 次在共享拒绝原语中写 `submission_rejections` 并消费票。并发“第
  3 次”只有一个成功，其余重读返回终态。
- **`400` 判定包含**：非法 JSON/未知字段/类型错误/浮点/未声明 null/超长/
  `schemaVersion!=1`/`ticketId` 不符/数组非严格升序或重复 ordinal/超长数组/
  呼号或交换归一化失败。
- **限流**：`rate_counters` 使用 `HMAC(server_secret, day || subject)`，48 小时 TTL；
  端点级硬限流阈值由只读配置提供并返回 `429 + Retry-After`；IP/ASN 业务阈值只作
  软标记/风险信号。
- **PoW**：`POST /players/challenge` 返回无状态 HMAC token；解答为
  `sha256(token + ":" + counter)` 前 `difficultyBits` 位为零；校验绑定 IP/ASN HMAC、
  TTL 与签名；不落 D1。Web 额外校验 Turnstile（测试用注入验证器；生产由配置启用）。
- **管理认证**：Cloudflare Access JWT（EdDSA/RS256 固定公钥、`iss`/`aud`/`exp`）
  `Cf-Access-Jwt-Assertion` 头；`sub` 为操作者；双人审批表记录提议者与批准者且必须
  不同。测试提供注入验证端口与测试密钥。
- **窄入库**：独立 Worker 入口与独立凭据；只实现 `seed-pool/batches` 语义命令，
  校验清单签名/条目一致性、`packHash` 全局唯一、`pick_rank` 唯一、批次覆盖结构；
  不暴露 SQL 或任意表写。

## G1 完成证据

- 规范：本文件与 [protocol-v1.md](./protocol-v1.md)。
- 共享夹具：`fixtures/leaderboard/v1/vectors.json` 及同目录二进制包、测试清单、
  测试信任配置、NFKC 映射表。
- 双运行时验证：
  - Dart：`packages/leaderboard_core` 与 `tool/leaderboard_packs` 的测试读取同一夹具。
  - Worker/Node：`deploy/cloudflare/leaderboard/test/vectors.test.ts` 读取同一夹具。
- 错误矩阵副作用与状态机：`vectors.json.errors` 与 Worker 表驱动测试。
