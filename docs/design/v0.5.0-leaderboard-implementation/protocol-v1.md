# Protocol v1 规范（G1 冻结实现）

> 状态：已冻结。实现与测试以本文件和 `fixtures/leaderboard/v1/` 为唯一契约输入。
> 决策记录见 [decisions-v1.md](./decisions-v1.md)；黄金向量与测试夹具位于
> `fixtures/leaderboard/v1/vectors.json`，Dart 与 Worker/Node 两侧必须读取同一份文件。
> 上游依据：[业务逻辑](../../research/v0.5.0-leaderboard-business-logic.md) §3–§6、§9、§11.7；
> [后端选型](../../research/v0.5.0-leaderboard-backend.md) §4–§6。

## 1. 标识、整数与 JSON 约定（C1）

| 名称 | 形态 | 说明 |
|---|---|---|
| `playerId` | `pl_` + 32 位小写十六进制 | 至少 128 bit CSPRNG；只用于恢复/内部键，不进公开榜 |
| `publicId` | `pb_` + 32 位小写十六进制 | 独立 128 bit CSPRNG；与 `playerId` 无推导关系 |
| `ticketId` | `tkt_` + 32 位小写十六进制 | 不可枚举 |
| `runId` | `run_` + 32 位小写十六进制 | 交卷幂等键；同时用于 URL 路径 |
| `issueAttemptId` | 32 位小写十六进制 | 客户端每次领票尝试生成的 128 bit 随机值 |
| `variantNonce` | 32 位小写十六进制 | 每个 `(seed, stationContinent)` 独立 128 bit CSPRNG |
| `eventId` / `claimId` 等 | `evt_` / `clm_` + 32 位小写十六进制 | 只追加日志、审计与待归档事件 |
| `packHash` / `payload_sha256` | 64 位小写十六进制 | 不带算法前缀；算法固定 SHA-256 |
| 时间 | Unix 毫秒整数（UTC） | 全部为 Python/JS 安全整数，`0 <= t < 2^53` |
| `questionSeed` / `audioSeed` | JSON number（< 2^53）或十进制字符串 | 生产选择 `< 2^53` 的 CSPRNG number；解码时两种都要接受 |
| 字符串长度上限 | 未注明时 256 个 Unicode 标量；提交字段原始长度 ≤ 16 | 以 Unicode code point 计数（Dart `runes.length` / JS `[...s].length`） |

- 拒绝浮点、未声明 `null`、未知字段、重复 JSON 键；所有整数必须先验类型与安全范围。
- JSON 响应使用 UTF-8；`Content-Type: application/json; charset=utf-8`；错误使用
  `application/problem+json`（RFC 9457）。
- 除公开榜读取（`GET /leaderboards`，仍返回 `Cache-Control: no-store` 并由 Worker
  内部 Cache API 短缓存）外，所有响应（含成功写响应、`/me`、`/mine`、`/runs/*`）
  必须 `Cache-Control: no-store`。所有响应带 `x-content-type-options: nosniff`、
  `referrer-policy: no-referrer`。

## 2. 规范编码与哈希（C2）

### 2.1 LBC1 二进制编码

使用大端字节序，类型标签固定：

| 类型 | 标签 | 载荷 |
|---|---|---|
| 有符号整数 | `0x01` | 8 字节 big-endian 二进制补码（范围 `[-2^53+1, 2^53-1]`） |
| 字符串 | `0x02` | u32 字节长度 + UTF-8 字节 |
| 布尔 | `0x03` | 1 字节 `0x00`/`0x01` |
| 数组 | `0x04` | u32 元素数 + 逐元素编码（顺序保留） |
| 对象/Map | `0x05` | u32 键数 + 按键 UTF-8 字节升序的 `(字符串键编码, 值编码)` |
| 字节串 | `0x06` | u32 长度 + 原始字节 |

不允许 `null`、浮点、未知类型。实现必须拒绝任何多余尾字节。参考实现与固定向量见
`fixtures/leaderboard/v1/vectors.json` 的 `payloads`、`packs.hashes` 与 `board.boardKey`。

### 2.2 域分离哈希

- `payload_sha256 = hex(sha256(ASCII("lb:v1:submit\n") || LBC1(payloadMap)))`
  - `payloadMap` 精确包含：`schemaVersion(=1)`、`ticketId`、`runId`、`packHash`、
    `finishedAtMs`、`served`（`{ordinal, atMs}` 数组）、`answers`
    （`{ordinal, atMs, callsign, exchange}` 数组，保留客户端原始字符串）。
- `packHash = hex(sha256(ASCII("lb:v1:pack\n") || LBC1(packMap)))`
- `boardKey = "lb1:" + hex(sha256(ASCII("lb:v1:board\n") || LBC1(boardMap)))`
- 清单签名域：`ASCII("lb:v1:manifest\n") || LBC1(unsignedManifestMap)`。
- `packObjectKey = "packs/sha256/" + hex(sha256(packBytes))`；
  `packBytes = ASCII("LBP1") || LBC1(packMap)`。

### 2.3 完整包 `packMap`

必须字段（全部参与 `packHash`）：

```json
{
  "packFormat": "lb.pack.v1",
  "contestId": "CQ-WPX",
  "modeId": "run",
  "difficultyId": "standard",
  "durationSeconds": 1800,
  "rulesetVersion": 1,
  "contentVersion": "2026-12-15.v1",
  "generatorVersion": 1,
  "seedPoolVersion": 1,
  "stationContinent": "AS",
  "variantNonce": "<32 hex>",
  "packLength": 6,
  "maxScore": 84,
  "items": [
    {
      "ordinal": 0,
      "callsign": "JA1ABC",
      "exchange": "1",
      "prefix": "JA1",
      "continent": "AS",
      "minServeMs": 1200,
      "minAnswerMs": 600
    }
  ]
}
```

- `packFormat` 固定 `lb.pack.v1`；`packLength == items.length`；`items[i].ordinal == i`。
- 真值不变量：`callsign == normalizeCallsign(callsign)`、`exchange == normalizeExchange(exchange, contestId)`；
  真值呼号在合法新包内必须唯一；`0 <= minAnswerMs < minServeMs <= 600000`。
- `maxScore` 必须等于整包公式：`Σ base(所有题) × |{prefix}|`（站台大洲取包 `stationContinent`）。
- `poolEpoch` 不进入 `packMap` 与 `packHash`；`manifestVersion` 不进入 `packMap`。
- 严格解码器必须拒绝：错误 magic、尾随字节、字段缺失/多余、长度不符、ordinal 非
  0..n-1、真值未归一化、时间不变量失败、满分公式不符、非法大洲（只允许
  `AF AS EU NA OC SA`）、非 32 hex nonce。

## 3. 呼号/交换归一化（C3）

`normalizeCallsign(raw)`：

1. 输入必须是字符串，且原始长度（Unicode 标量）≤ 16；
2. 对每个码点应用 Unicode NFKC（仅接受可映射为 ASCII 的结果；其余非 ASCII 一律
   失败）。Dart 侧使用 `fixtures/leaderboard/v1/nfkc_ascii.tsv` 生成的映射表，Worker
   侧使用 `String.prototype.normalize('NFKC')` 后再做 ASCII 校验；
3. 去掉首尾 ASCII 空白 `{space, \t, \r, \n, \f, \v}`；
4. ASCII `a-z` 转 `A-Z`；
5. 必须整体匹配 `^[A-Z0-9/]{3,12}$`。不得删除非法字符；零宽字符/同形字/非 ASCII
   直接失败。

`normalizeExchange(raw, contestId)`：

1. 首版只接受 `contestId == "CQ-WPX"`，其他值返回不支持；
2. 同上的长度检查、NFKC-ASCII 展开、ASCII 空白裁剪；
3. 必须匹配 `^[0-9]{1,6}$`，空串非法；
4. 去掉前导零但至少保留一位（`"000" -> "0"`，`"001" -> "1"`）。不做字符删除。

结构错误归类：任一归一化失败（包括长度/字符集）按提交结构错误 `400` 计入
`malformed_attempts`，不进入判错罚分。通过 schema 但与真值不等才是错呼号/错交换。

## 4. 计分（C4）

去重严格先于判对错：

1. 按 `served` 升序扫描，以 `pack.items[ordinal].callsign`（归一化真值呼号）为键，
   只保留首次出现的 `served` ordinal；
2. 在保留下来的 ordinal 内按 `answers` 升序以所引用题目的真值呼号去重，保留首次
   出现的答案；引用被丢弃 ordinal 的答案一并丢弃；
3. 被丢弃的重复项不计正确、不计乘数、不计罚分，不把后面的答案捡回来。

随后按去重后的答案计算（站台大洲取票面 `stationContinent`）：

- `base = 1`（题目 `continent == stationContinent`）否则 `3`；
- 正确答案：`normalizeCallsign(callsign) == item.callsign` 且
  `normalizeExchange(exchange) == item.exchange`；
- 错呼号（归一化成功但不等于真值呼号，不论交换）：`penalizedBase += base(item)`；
- 错交换但呼号正确：NIL，不罚分、不计乘数；
- `correctBase = Σ base`（仅正确）；`correctMultipliers = 正确题的不同 prefix 数`；
- `verifiedScore = max(0, correctBase × correctMultipliers − 2 × penalizedBase)`；
- `verifiedQsoCount = 正确题数`；
- 未上报的答案不进入任何项；
- `maxScoreForServed = (去重后 served 的 base 之和) × (去重后 served 的不同 prefix 数)`；
- `normalizedScore = verifiedScore / pack.maxScore`（展示浮点；分母固定整包满分）。

上限校验：任何 `score > maxScoreForServed`、`maxScoreForServed > pack.maxScore`、或
独立绝对上界（`packLength` 推出的全对上限）越界都按服务端完整性故障 `503
not_committed`，不得截断、不得写榜、不得调用拒绝原语。

## 5. 时间轴、墙钟与事件（C5）

常量（进入 `rulesetVersion=1`）：`START_GRACE_MS = 60000`、
`SUBMIT_GRACE_MS = 30000`、`CLOCK_TOLERANCE_MS = 5000`、
`durationSeconds = 1800`、`durationMs = 1800000`、
`expiresAt = issuedAt + 60000 + 1800000 + 30000`、`firstServedMaxMs = 65000`。

校验顺序与规则（`now` 为本请求唯一服务端时间）：

1. 结构已保证 `served/answers` 按 ordinal 严格升序、`1 <= len(served) <= packLength`、
   `len(answers) <= len(served)`、`finishedAtMs` 为整数。
2. 票状态：仅已确认、未过期的 `open` 票可交（`expired -> 410`、`voided -> 410`、
   `abandoned -> 409`、`frozen -> 503 outcome_unknown`）。
3. `startedAt` 必须存在且 `issuedAt <= startedAt <= issuedAt + 60000`：缺失按语义拒绝
   `not_started`；锚点损坏按服务端完整性故障 `503 not_committed`。
4. 墙钟下限：`now >= startedAt + durationMs - CLOCK_TOLERANCE`，否则语义拒绝
   `timeline_invalid`；墙钟上限：`now <= expiresAt`，否则 `410 ticket_expired`。
5. 逻辑终点：`finishedAtMs == durationMs` 且
   `finishedAtMs <= now - startedAt + CLOCK_TOLERANCE`，否则 `timeline_invalid`。
6. 首题：`served[0].atMs <= 65000`，否则 `timeline_invalid`。
7. 事件范围：所有 `served/answers` 满足 `0 <= atMs < finishedAtMs`，否则
   `event_invalid`；事件上界：`atMs <= now - startedAt + CLOCK_TOLERANCE`，否则
   `event_invalid`。
8. 连续服务：`served` 的 ordinal 必须为 `0..len-1`（缺口/负值/越界 -> `event_invalid`）；
   相邻服务时刻差 `served[i].atMs - served[i-1].atMs >= pack.items[i-1].minServeMs`，
   否则 `timeline_invalid`。
9. 答案范围：`0 <= ordinal < len(served)`、唯一、不重复，否则 `event_invalid`；
   最短作答：`answer.atMs >= served[ordinal].atMs + pack.items[ordinal].minAnswerMs`；
   下一题上界：`answer.atMs < served[ordinal+1].atMs`（末题取 `finishedAtMs`），否则
   `timeline_invalid`。
10. `payload.packHash != ticket.packHash` -> 语义拒绝 `pack_hash_mismatch`。
11. `payload.ticketId != ticket.id` -> 结构错误 `400 malformed_payload`；
    `path.runId / payload.runId / ticket.runId` 不一致 -> `409 run_mismatch`（不计数）。

`answers` 允许为 `served` 子集。RST/重放/更正不属于排位协议。客户端 `atMs` 原点为
服务端 `startedAt` 映射到同进程单调时钟；`start` 响应返回 `startedAt` 与 `serverNow`，
客户端用 RTT 中点映射，误差预算 `RTT/2 + timerPrecision > 5000ms` 时停止并放弃。
`finishedAtMs = 1800000` 独立进入载荷哈希。

## 6. 错误矩阵与状态机（C6）

### 6.1 枚举

- 票 `status`：`open | consumed | expired | frozen | voided`；
  `consumed_reason`：`submitted | abandoned | rejected`。
- run `initial_status` / 历史 `status`：`verified | quarantined | rejected`；
  `visibility`：`public | hidden`；`leaderboard_eligible`：0/1。
- 玩家 `status`：`active | pending_deletion | banned`（`hidden` 不用于玩家状态）。
- 提交结果摘要 `state`：`open | pending | settled | abandoned | expired | voided`。
- `rejectReason`（机器码）：`not_started`、`pack_hash_mismatch`、`timeline_invalid`、
  `event_invalid`、`malformed_attempts_exceeded`。

### 6.2 统一问题体

```json
{
  "type": "https://ssbrunner.com/lb/problems/<code>",
  "code": "<code>",
  "title": "<英文短标题>",
  "status": 422,
  "detail": "<可选，不含内部信息>",
  "retryAfter": 30
}
```

`Content-Type: application/problem+json; charset=utf-8`。不得回显堆栈、SQL、对象键、
内部 ID、真值、token、恢复码。

### 6.3 交卷错误矩阵（规范表，与 `vectors.json.errors` 对应）

| 情况 | HTTP | `code` | 票 | 计数 | run/审计 | 读正文 |
|---|---|---|---|---|---|---|
| 未鉴权/无效 token | 401 | `unauthorized` | 不变 | 0 | 无 | 否 |
| 票不存在/非本人 | 404 | `not_found` | 不变 | 0 | 无 | 否 |
| 结构无效第 1/2 次 | 400 | `malformed_payload` | `open` | +1 | 无 | 是 |
| 第 3 次结构错误 | 422 | `malformed_attempts_exceeded` | `consumed(rejected)` | +1 | `submission_rejections` | 是 |
| 超限/chunked/非 identity | 413 | `payload_too_large` | `open`（前两次） | +1 | 第 3 次同上 | 否 |
| 同哈希已确认 | 200/422 | 首次响应 | 不变 | 0 | 无（`duplicate=true`） | 是 |
| 同 runId 异哈希 | 409 | `run_payload_conflict` | 不变 | 0 | 无 | 是 |
| `runId` 路径/载荷/票面不一致 | 409 | `run_mismatch` | 不变 | 0 | 无 | 是 |
| 已放弃 | 409 | `abandoned` | 不变 | 0 | 无 | 否 |
| 过期/开跑超时 | 410 | `ticket_expired` | `expired` | 0 | 无 | 否 |
| 作废 | 410 | `ticket_voided` | `voided` | 0 | 无 | 否 |
| 语义拒绝（含未 start/时间轴/事件/包哈希） | 422 | `semantic_rejection`（含 `rejectReason`） | `consumed(rejected)` | 0 | `runs(rejected)` | 是 |
| 清单缺失/未受信/过期/验签失败 | 503 | `manifest_untrusted` | 不变 | 0 | 无 | 是 |
| 服务端条目/包/票面不一致、哈希/满分越界 | 503 | `pack_integrity_failed` | 不变 | 0 | 无；告警+停发批次 | 是 |
| 写前依赖失败/事务明确回滚 | 503 | `not_committed` | 不变 | 0 | 无 | 是 |
| 提交结果不明/冻结 | 503 | `outcome_unknown` | 待查证 | 0 | 无 | 是 |
| D1 已落库待外部回执 | 202 | `pending` | 已消费 | 0 | 待归档重试 | 是 |
| 端点限流 | 429 | `rate_limited` + `Retry-After` | 不变 | 0 | 仅限流计数 | 否 |

统一拒绝写入原语：在单个 D1 事务 batch 中执行带条件的票消费 + 对应审计
（`runs(rejected)` 或 `submission_rejections`）+ `settlement_outbox`；每条语句自带
相同前置条件，不在语句间读 `changes()`。

### 6.4 校验顺序（唯一管线）

`0 鉴权 -> 1 路径票归属 -> 1a submission_rejections 回执 -> 2 结构/大小 ->
3 规范化+幂等（先于票状态）-> 4 票面/同意/绑定/配置 -> 5 开跑与终点/包哈希 ->
6 信任与题包 -> 7 事件语义 -> 8 结算与风险`。
`401/404` 无副作用；结构计数仅在归属通过且票逻辑上仍 `open` 时发生；幂等同哈希回放
先于票状态检查。

## 7. 榜单键与窗口键（C8）

- `boardMap` 精确 8 字段：`contestId`、`modeId`、`difficultyId`、`durationBucket`
  （`"${durationSeconds}s"`）、`rulesetVersion`、`contentVersion`、
  `generatorVersion`、`seedPoolVersion`。
- `boardKey` 不含 `packHash`、`window`、`accentId`、`stationContinent`。
- `window_key`：`all`；`week:YYYY-Www`（UTC ISO 周，周一起，ISO 周年）；
  `month:YYYY-MM`（UTC）。归属由 `endedAt = startedAt + durationSeconds*1000` 决定。
- 单局排序：`verifiedScore DESC, verifiedQsoCount DESC, rate DESC, endedAt ASC,
  runId ASC`；`rate = verifiedQsoCount * 3600 / durationSeconds` 用精确整数比较。
- 三局聚合只取前三，`board_total = top1+top2+top3`（`top` 缺位为 0 计入总分，
  `board_score = board_total / 3` 仅 `run_count >= 3` 有展示含义）；
  `best_qso/best_rate/best_end/best_run_id` 全部来自排名第一的那一局。
- 玩家排序：`board_total DESC, best_qso DESC, best_rate DESC, best_end ASC,
  best_run_id ASC`；公开榜硬过滤 `run_count >= 3`。
- 资格：`status=verified`、`visibility=public`、玩家 `status=active`、
  `leaderboard_eligible=1`、`verified_qso_count > 0`、`ended_at` 落入窗口。

## 8. 版本与信任（C7）

- `contentVersion`、`generatorVersion`、`rulesetVersion`、`seedPoolVersion` 进
  `packMap`、票面、run 快照与 `boardKey`。
- `manifestVersion` 进票面、`seed_pool`、清单；不进包哈希；只读信任配置将每个
  `manifestVersion` 唯一绑定到 `keyId + alg + 公钥`（Ed25519 raw 32-byte base64url）。
- 清单（unsigned）：`{alg:"Ed25519", manifestVersion, issuedAt, expiresAt,
  minManifestVersion, entries:[{packHash, objectKey, length, maxScore,
  stationContinent, variantNonce}]}`，`entries` 按 `packHash` 升序；`length` 等于
  `packLength`（题数）。签名为对签名域字节的 Ed25519，base64url（无 padding）。
- 受信配置分 `acceptExisting`（已发票验签）与 `issueNew`（新发票可选）集合；
  `MIN_MANIFEST_VERSION` 只升不降；每次请求重新评估版本/有效期/集合/密钥绑定；
  仅缓存 `(manifestVersion, manifestBytesDigest, keyId, packHash)` 的验签结果。
- 清单 `expiresAt` 必须 ≥ 票 `expiresAt + 90 天审计窗口`；清单条目必须与票面
  `packHash/objectKey/packLength/maxScore/stationContinent/variantNonce` 逐项一致。
- `seed_pool.status` 不参与交卷；`revoked` 只移出新发票可选集。`poolEpoch` 单调递增、
  不进 `packHash`；`pick_rank` 为 CSPRNG 打乱的唯一非空整数。

## 9. API 载荷与结果（C10）

统一前缀 `/api/lb/v1`。所有字段白名单、`no-store`、错误码见本文件与§6。

### 9.1 身份与会话

| 方法与路径 | 请求 | 成功响应 |
|---|---|---|
| `POST /players/challenge` | `{purpose?: "standard"\|"claim"}` | `200 {challenge, expiresAt, difficultyBits}` |
| `POST /players` | `{callsign, challenge, powNonce, purpose?, turnstileToken?}` | `201 {playerId, publicId, recoveryCode, token?}`；Web 同源无 `token`，仅 `Set-Cookie` |
| `GET /me` | 无 | `200 {publicId, displayName, stationCallsign, stationContinent, callsignVerified, hideCallsign, consentVersion, consentedAt, tokenExpiresAt, quota:{limit, used, remaining, resetsAt}, currentTicket}` |
| `POST /me/consent` | `{consentVersion}` | `200 {consentVersion, consentedAt}` |
| `POST /me/privacy` | `{hideCallsign, recoveryCode}` | `200 {hideCallsign}` |
| `POST /me/token/rotate` | `{}` | `200 {token?, tokenExpiresAt}`（Cookie 认证无 `token`，仅 `Set-Cookie`） |
| `POST /me/token/revoke` | `{}` | `200 {revoked:true}` + 过期 Cookie |
| `POST /me/token/recover` | `{playerId, recoveryCode}` | `200 {playerId, publicId, recoveryCode, token?}`（同注册主机规则） |
| `POST /me/recovery-code/rotate` | `{recoveryCode}` | `200 {recoveryCode, token?, tokenExpiresAt}` |
| `POST /me/callsign` | `{callsign, recoveryCode}` | `200 与 /me 同形` |
| `POST /me/callsign/claim` | `{callsign, evidenceRef}` | `201 {claimId, status:"pending"}` |
| `DELETE /me` | `{recoveryCode}` | `202 {status:"pending_deletion", purgeAfter}` |
| `POST /me/delete/cancel` | `{recoveryCode}` 或未鉴权 `{playerId, recoveryCode}` | `200 {status:"active"}` |

ticket 响应（`POST /tickets` 与 `/me.currentTicket` 同形）字段：
`ticketId, runId, contestId, modeId, difficultyId, accentId, durationSeconds,
stationCallsign, stationContinent, questionSeed, audioSeed, variantNonce, packHash,
packLength, maxScore, manifestVersion, rulesetVersion, generatorVersion,
contentVersion, seedPoolVersion, startGraceSeconds, submitGraceSeconds, issuedAt,
expiresAt`；`currentTicket` 额外带只读 `status`、`startedAt`（可为 null）。绝不返回
`packObjectKey`、清单全文、其他大洲 nonce、内部排序。

### 9.2 票、提交、结果

| 方法与路径 | 请求 | 成功响应 |
|---|---|---|
| `POST /tickets` | `{issueAttemptId}` | `201` 票面（同提示重试 `200` 同一票） |
| `POST /tickets/{ticketId}/start` | `{}`（出现 `accentId` 等字段 -> `400`） | `200 {ticketId, runId, startedAt, serverNow, expiresAt}` |
| `POST /tickets/{ticketId}/abandon` | `{reason?: "user"\|"precheck_fail", precheckReason?}` | `202 {ticketId, status:"consumed", consumedReason:"abandoned"}`（确认后重放 `200`） |
| `POST /runs/{runId}/result` | §2 载荷 | `200 {runId, initialStatus, status, reviewReason, verifiedScore, verifiedQsoCount, normalizedScore, rejectReason, duplicate}`；待归档 `202 {state:"pending", retryAfter}` |
| `GET /runs/{runId}/result` | 无 | `200 {runId, state, initialStatus?, status?, reviewReason?, verifiedScore?, verifiedQsoCount?, normalizedScore?, rejectReason?, retryAfter?}` |
| `GET /runs/{runId}` | 无 | `200 {runId, status, visibility, result:{...}, finishedAtMs, served, answers}`（本人 `verified/quarantined` 且 `public`；无真值/对象键） |
| `POST /me/runs/{runId}/hide` / `unhide` | `{recoveryCode}` | `200 {runId, visibility}` |
| `GET /leaderboards` | query 8 维度 + `window` + `limit` + `cursor` | `200 {boardKey, windowKey, total, nextCursor, entries:[{rank, publicId, displayName?, callsign?, callsignVerified, continent, runCount, boardTotal, boardScore, bestQso, bestRate, bestEndedAt}]}` |
| `GET /leaderboards/mine` | 同上 query | `200 {boardKey, windowKey, ranked, rank, total, runCount, boardTotal, boardScore, bestQso, bestRate, bestEndedAt}` |

- `precheck_fail` 仅告警/审计，不自动熔断；客户端可上报 `precheckReason`。
- `POST /tickets` 成功响应前必须完成：D1 预留（`reserved_at`, `quota_day`,
  `reservation_expires_at`, 票插入唯一 gate）→ 外部发放账本幂等追加 → D1 写入
  `issued_at = ledger_confirmed_at = now`、`expires_at = now + 1890000` 与投影。
  账本不可确认成功时无票响应（`503 not_committed`）；同 `issueAttemptId` 重试先查票，
  已确认返回该票当前状态，未确认按同事件幂等补账本与确认。
- `start` 幂等：已 start 的票重放原 `startedAt` + 当前 `serverNow`；首次超过
  `issuedAt + 60000` 拒绝 `410` 并惰性置过期；已 start 的票在 `expiresAt` 前重试不置过期。
- 惰性过期：未确认超过 `reservation_expires_at`、已确认未 start 超过
  `issuedAt + 60000`、已 start 超过 `expiresAt`，在需读取票的已鉴权路径（`/tickets`、
  `start`、交卷、`/me`、`abandon`）用条件更新置 `expired`；不返还配额、不回池。
- `DELETE /me`：`pending_deletion`，`purge_after = now + 7d`；立即隐藏全部成绩并重算
  榜单+推进缓存 epoch。pending 期间只允许 `/me` 与 `/me/delete/cancel`。
- `POST /me/delete/cancel` 支持无 token 的 `{playerId, recoveryCode}` 再次认证，只
  兑换撤销删除，不签发 token；成功恢复 `active` 并重算可见性/缓存。

### 9.3 管理与入库（受保护入口，非公开）

- `/api/lb/v1/admin/*`：使用 Cloudflare Access JWT（EdDSA/RS256 之一，配置固定
  公钥与 `iss/aud`）或等价强认证；验证后的 `sub` 为操作者身份。高影响操作必须先由
  操作者 A `POST /admin/approvals` 提议，再由不同操作者 B
  `POST /admin/approvals/{id}/approve` 执行；同一操作者批准返回 `403`。
  管理动作：`review`（approve/reject/keep/close_unresolved）、`ban`/`unban`、
  `hide`/`unhide`（admin）、`revoke_pack`、`reset_recovery`、`claim_decision`、
  `rebind_manifest`、`reconcile`、`purge`、`flags`。全部写 `admin_audit`（不含
  token/恢复码/其哈希/明文呼号）与外部安全日志（when applicable）。
- 窄入库 Worker：独立入口绑定（独立凭据），仅暴露
  `POST /api/lb/ingest/v1/seed-pool/batches`，校验签名清单、`packHash` 冲突、
  `pick_rank` 唯一、完整 6 变体/批次结构后写 `seed_pool` 与批次审计；任何其他表/
  命令拒绝。运行时 Worker 对 `seed_pool` 只有 `available -> issued` 条件窄写。

## 10. 外部日志、待归档与恢复（C12）

- **发放账本**（独立于 D1 恢复边界、只追加、幂等键 `ticketId`）：事件包含
  `eventId`, `ticketId`, `packHash`, `issueAttemptId`, `playerRef`（不透明 HMAC）、
  `reservedAt`, `quotaDay`, `cohort`, `partition`, `createdAt`, `seq`。启动先只读对账，
  据此重建 `ledger_issued_packs`、`ledger_issued_attempts`、`player_quota_high_water`、
  `daily_budget_high_water`；未对账完成前发票写路径只读。
- **安全与生命周期日志**（独立只追加事件流）：凭据版本高水位、token/恢复码轮换、
  注销/撤销/清理、墓碑建立/解除、成绩隐藏/恢复、隔离复核改判、争议资格限制、
  `hide_callsign`、封禁/解封、认领绑定。写入协议：先 `intent`，D1 原子提交，成功写
  `committed`；D1 明确失败写 `aborted`。恢复时丢弃 `intent+aborted`；`intent`-only
  对凭据强制失效、对收紧状态视为已发生、对放宽状态不自动生效。不存 token/恢复码
  明文或哈希。
- **结算日志**：`settlement_outbox` 在票消费/拒绝/放弃的同一 D1 batch 写入；
  批次成功后按 `eventId` 幂等追加加密摘要并确认，才返回终态；未确认返回 `202`；
  同 ID 异摘要立即冻结；清理任务不删未决 outbox。
- D1 快照恢复：先冻结写入，按账本与安全日志对账，旧 open/未确认票统一置 `frozen`；
  按结算日志幂等回放终态；未确认/冲突保持冻结人工处理；只有确认无结算且双人签认
  才可 `voided`。对账完成前对外只读，完成后由管理端分级解冻。

## 11. 测试夹具清单

`fixtures/leaderboard/v1/`：

- `vectors.json`：常量、归一化、完整包与哈希、载荷哈希、计分、时间轴、榜单键与
  窗口、清单元数据、错误矩阵。
- `pack.small.lbp1.bin` / `pack.legacy.lbp1.bin`：LBP1 二进制包。
- `manifest.test.json`：测试密钥签名的清单（`manifestVersion=1`）。
- `trust.test.json`：唯一版本→密钥绑定的测试信任配置。
- `nfkc_ascii.tsv`：Dart 侧 NFKC 到 ASCII 映射数据。

任何实现改动若改变本文件任一期望值，必须提升协议/规则版本并重新生成向量。
