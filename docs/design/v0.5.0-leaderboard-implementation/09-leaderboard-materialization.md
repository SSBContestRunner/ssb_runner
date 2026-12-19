# 阶段 9：榜单物化与读取路径

> 前置：阶段 8（G8）的结算模块、阶段 4（G4）。后续：阶段 10、11、12。完成门：**G9**。
> 依据：[业务文档](../../research/v0.5.0-leaderboard-business-logic.md) §6、§7.5、§7.7、§9.1；[后端文档](../../research/v0.5.0-leaderboard-backend.md) §6.2–§6.4。
> 目标：把合格的 verified 成绩变成可由 `runs` 完全重建的 `player_board_scores`，并提供公开榜与“我的名次”读取。只有本阶段完成后，阶段 8 的提交端点才允许开放。

## 1. 榜单键、窗口与资格

### 1.1 `boardKey`

由以下字段按固定顺序/编码计算不透明标识，不含 `window`：

- `contestId`、`modeId`、`difficultyId`、`durationBucket`；
- `rulesetVersion`、`contentVersion`、`generatorVersion`、`seedPoolVersion`。

不进入 `boardKey`：`packHash`、`window`、`accentId`、`stationContinent`。首版固定 `CQ-WPX / run / standard / 1800s / auto`，口音映射随内容版本管理，但键仍按全部维度构造，未来扩展不重编旧键。所有输入来自服务端票/run，不接受客户端任意字符串拼键；查询参数先经过枚举/版本白名单映射。

### 1.2 窗口

- `window_key`：`all`、UTC ISO 周的 `week:YYYY-Www`、UTC 月的 `month:YYYY-MM`。周从周一 00:00 UTC 起，跨年周使用 ISO 周-年（12 月末可能属于下一年的第 1 周），月用 UTC 年-月。
- 每笔加入聚合的成绩按 `ended_at = started_at + durationSeconds` 归到 all + 所在周 + 所在月**三行**；不是按提交时刻，也不是用提交时的“当前周/月”。
- 固定 30 分钟局仍可能在周/月边界前开始、边界后结束：按 `ended_at` 落入的那个桶归属，不做拆分或重复。窗口边界测试覆盖恰好周一边界前 1ms/后 1ms、年末跨 ISO 周。
- 三种窗口从第一笔成绩开始就物化并由阶段 8 的同批写入维护；界面是否在首版展示周/月榜由发布 flag 决定。**不在读时临时聚合三套规则**。

## 2. 资格与 canonical 重算

### 2.1 入榜与入聚合的资格

一份 run 进入某个窗口的聚合，当且仅当：

- `status=verified`（quarantined/rejected 永不进入）；
- `visibility=public`（隐藏不进入）；
- 所属玩家此刻 `status=active`（封禁、待删除、已删除都不进入）；
- `verified_qso_count > 0`；
- `leaderboard_eligible=1`。认领争议中原持有者对应旧绑定的成绩永久置 0。复核、取消隐藏和恢复不得覆盖该限制。
- 按 `ended_at` 属于该窗口、维度匹配该 `board_key`。

正确 QSO 大于零但罚至零分时，其他条件满足仍计入局数。`verified` 但 0 正确 QSO 的 run 保留审计，不改变 `run_count`/top-3；quarantined 不改变；被复核降级、隐藏、封禁、删号后该 run 从所有相关窗口移除，解除/恢复后按同一规则重新加入。

### 2.2 单局排序与 top-3

对同一玩家、同一 `boardKey`、同一 `windowKey` 的合格 run，按以下顺序取前三：

1. `verifiedScore DESC`；
2. `verifiedQsoCount DESC`；
3. 速率 `verifiedQsoCount × 3600 / durationSeconds` 的**精确有理数**比较（同 board 时长固定，因此与有效 QSO 数同序；不要用客户端上报速率，不要用舍入后的浮点数作为排序键）；
4. `endedAt ASC`（服务端 `startedAt + durationSeconds`）；
5. `runId ASC`（唯一兜底，保证稳定）。

`qsosPerHour` 在展示与风险中是有效 QSO/票面时长，不读取客户端时间；`verifiedQsoCount` 是正确 QSO 数，不是 attempts。

物化行存：

- `run_count` = 该窗口内**所有**合格 run 数（不是 top3 数）；
- `top1`、`top2`、`top3` 为上述前三名的分数；不足三局时缺位为空；
- `board_total = top1+top2+top3`，整数排序键；
- `board_score = board_total / 3`，只在 `run_count >= 3` 时有展示含义；
- `best_qso`、`best_rate`、`best_end`、`best_run_id`：**全部来自上述排好序的第一名那一局**，不是各取三个最大值。分数相同的名次也用同一局比较。
- `<3` 局显示“未定级”，不进公开榜；`run_count` 继续累计（超过 3 后仍增长，top 值不变）。

玩家之间的排名顺序固定为：`board_total DESC, best_qso DESC, best_rate DESC, best_end ASC, best_run_id ASC`。排序索引要与该顺序对应；真实速率比较使用精确值/已存整数标度，展示字段的浮点格式不得影响并列结果。

### 2.3 一个 canonical 重算函数

实现必须是“给定 `(playerId, boardKey, windowKeys)` 从 `runs` 重新计算物化行”的**唯一 canonical 重算单元**：在 D1 事务内用固定的集合式 SQL 从 `runs` 计算并 upsert/delete `player_board_scores`，不是 Worker 先读 `runs`、回应用层算完、再在另一个 batch 写回的增量逻辑。

- 初次提交成功：阶段 8 的同一 D1 事务 batch 内、在带条件插入新 run 之后执行它，从包含新 run 的 `runs` 集合重算 all/本周/本月；不得用 `changes()` 返回值当 JavaScript 分支，是否重算由同一组 SQL 条件保护。
- 复核通过/降级、隐藏/恢复、封禁/解封、删号、呼号认领：改完 run/player 的同一事务/batch 内执行它重算受影响的全部窗口；如果当前规则/版本/可见性使玩家不再合格，必须删除对应空物化行。
- 不做“提交时增量累加、复核时重建”两套逻辑，避免两条实现漂移。D1 写入后 `runs` 已是权威来源，读取只读 `player_board_scores`。
- 低于 3 局仍可物化 0–2 个 top 值以便恢复/展示；公开榜查询以 `run_count >=3` 为硬过滤。玩家被禁用/删除时不能只改玩家状态后等缓存过期。
- 重算与状态变更是**同一原子单元**；只改 `runs.status` 不重算、或先改状态后异步补榜都算事故。针对单个 `(player, board, window)` 的重算必须在同一 D1 事务中完成；固定的 SQL 集合必须由存储层封装并用并发/故障测试证明，不能写成应用层读后写或依赖“稍后重试”。
- 变更后必须使公开榜缓存失效（§3.2）；即使读请求刚好在提交中途，也不能返回前后混合的 JSON。

### 2.4 与阶段 8 的接入顺序

阶段 8 先完成结算/风险/消费/明细模块，但**提交端点保持关闭**。本阶段把 canonical 重算的集合式 SQL 接入同一 D1 batch，并验证以下矩阵：

- verified 且正确 QSO>0 → 消费票 + run + 三窗口物化行，一次性提交；
- verified 且 0 正确 QSO → 只消费 + run，不写物化行；
- quarantined/rejected → 不写物化行；
- 任何一步失败 → 整个 D1 batch 回滚，不消费（R2 明细对象是提交前准备，失败可能留下孤儿，由清理任务按引用删除；不在这个原子声明内）。

只有上述路径通过后，提交端点才可以在 flag 后开启；不存在“先写 run、榜单稍后补”的公开路径。

## 3. 读取路径与缓存

### 3.1 公开榜

`GET /api/lb/v1/leaderboards` 接受已冻结的 board 维度、`window`（默认 `all`）、分页/限制参数：

- 对完整维度+窗口+版本计算/映射 `board_key`；无效/未知版本/窗口或注入字符串 `400`，不返回数据也不泄露查询错误细节。
- 只读 `player_board_scores` + 玩家公开资料；不扫 `runs`。过滤 `run_count >=3`，按 §2.2 的最终排序，用稳定的键游标或确定的偏移/限制；分页间若有新写入，使用契约定义的一致性策略，不能重复/漏读数超过声明范围。最低要求是同一快照内顺序稳定、总分相同不乱序。
- 公开字段只含：名次、窗口有效局数、公开玩家标识（`publicId` 或隐藏呼号时的匿名标识）、`displayName`（若有）、呼号（未隐藏时）、呼号验证标记、大洲、`board_total`/`board_score`（按展示约定）、`best_qso`/速率、`endedAt`/必要窗口信息。绝不含 `playerId`、token/恢复码、run 明细、风险标志/证据、内部 `runId`（若作不透明键也需单独评估）。
- “隐藏呼号”必须隐藏主身份呼号，返回 `Anonymous` + `publicId`；`displayName` 不能继续泄露被隐藏的呼号。展示名不得被拿来当主身份。历史最佳三局平均须标明统计窗口与有效局数，说明参赛次数会影响最佳成绩。`publicId` 与恢复用 `playerId` 不同。
- 无鉴权响应可被公共缓存，但实现必须按 §3.2 的缓存规则处理；不得缓存非 200、错误或鉴权响应。

### 3.2 缓存与失效

- 缓存键必须包含所有维度、`window`、分页/限制、排序参数、公开数据版本/缓存 epoch 的规范化哈希；不能字符串拼接。只缓存公开、匿名可共享的 200 响应。不同 board/window/页不能串。
- 初始实现可以采用 Worker 内部 Cache API 的短 TTL（30–60 秒），对客户端响应使用 `Cache-Control: no-store`，只让内部版本化缓存命中；这样 `hide/封禁/删号` 等不能靠浏览器缓存延迟生效。若改用浏览器/CDN 可缓存响应，必须证明可按全部受影响 URL 主动清缓存，并保留删除矩阵要求，不能只等 TTL。
- 维护一个由 D1 事务更新的公开数据 epoch（全局或按 board 均可）：任何影响榜单可见性/分数的变更在同一事务内递增该 epoch；缓存键带 epoch，旧条目自然不可达并按 TTL 过期。变更后的下一次请求必须看到新结果，不依赖清缓存成功。
- `/leaderboards/mine`、`/runs/{runId}`、`/me` 与所有写响应必须 `Cache-Control: no-store`，不得进共享缓存。`/mine` 如加内部缓存，键至少含 `player_id + board_key + window_key + token_version`，TTL 30 秒，绝不跨用户复用；初始版本可先不加额外缓存。

### 3.3 我的名次

`GET /api/lb/v1/leaderboards/mine`：

- 必须有效 Bearer/Cookie；玩家身份只从凭据条件取得，不接受 query 指定 `playerId`。只返回当前玩家在指定 board/window 的结果。
- 查询走物化表与排名索引，按与公开榜相同的比较键数出更靠前的行：`board_total` 大、或同 total 时 `best_qso` 大、或同 qso 时速率大、或同速率时 `best_end` 早、或同结束时间时 `best_run_id` 小。不得用自己的 `runId` 或 `playerId` 做可预测公开 ID。
- `<3` 局返回“未定级”/无 rank，不伪造名次；被隐藏、quarantined、pending deletion、banned 的玩家不进入结果。`total` 是符合条件的公开玩家总数，不应把不公开/inflight 的行算进去。
- 响应 `no-store`；分页/缓存的任何键都包含 token version 或等效会话版本。限流按玩家/端点执行。

### 3.4 公开/私有边界与脱敏

公开响应不能同时带可用于恢复账号的字段或精确历史明细。`displayName` 也按 G1 的受限别名规则输出。玩家隐藏呼号后旧缓存（若任何）不得再包含原呼号；验证字符串/HTML 转义与 JSON 序列化在客户端正确显示但不会执行。

## 4. 变更触发与对账

以下事件必须调用同一个重算函数并以同一原子写入更新受影响的物化行：

| 事件 | 范围 |
|---|---|
| 新 verified、正确 QSO>0 提交 | 该玩家该 board 的 all + endedAt 周/月 |
| 复核通过、隔离降级 | 该玩家该 board 的 all + endedAt 周/月 |
| 隐藏/恢复成绩 | 同上；更新可见性后重算 |
| 封禁/解封、注销请求/撤销、删号 | 该玩家所有 board 的相关窗口；必要时删除空行 |
| 认领、改呼号、展示名变化 | 重算双方受影响的榜并推进缓存版本。争议绑定不再展示，身份和成绩所有者不变，不能把旧局归给新呼号持有人 |
| 版本/规则变更 | 不重算旧 `boardKey`；新版本建新 board；旧板按发布策略只读/下线 |

提供一个管理侧对账能力：以 `runs` 为真值重建一个 board/window 或所有玩家的物化行，并报告差异、修复。不要把对账 SQL 放进公共读路径；日常提交与生命周期变更仍用 canonical 函数，不做“等对账修复”。对账发现差异时必须可告警、可重复执行且不影响正在服务的快照一致性。

**对账验收**：随机生成成绩集合（含 0 答案、quarantined、hidden、banned、跨周/月、同分/同 QSO）后，物化表与从 `runs` 重算的期望逐格一致；删除所有物化行后可由该函数完全重建。

## 5. 测试与验收

- `boardKey`：8 个维度任一变化得到不同键；`window`、`packHash`、`accentId`、`stationContinent` 不进键；`generatorVersion`、`rulesetVersion`、`contentVersion` 变化确实隔离。
- 时间窗：all/周/月三行；`endedAt` 而非 `submittedAt`；UTC ISO 周跨年；边界 ±1ms。
- top-3：1/2/3/4 局；`run_count` 正确；同分用同一局的 `best_*`，不从不同局拼最大值；最后一层 `runId` 保证完全并列稳定。
- 资格：0 答案 verified、quarantined、rejected、hidden、banned、pending deletion、deleted 都不计入；解除/恢复/撤销后重算正确；没有残留空行或旧名次。
- 争议旧绑定的 `leaderboard_eligible=0` 成绩永不回榜。修改绑定、复核、恢复快照后检查双方成绩、公开标记与名次。普通补池只换 `poolEpoch` 和清单，三窗键、已有成绩和未定级进度不变。
- 公开榜：只读物化表、排序/分页稳定、无效参数 `400`、无泄漏字段、隐藏呼号用 `Anonymous + publicId`；不同 board/window/玩家不串缓存。
- 我的名次：与公开榜排序一致、未定级正确、`no-store`、身份只能从凭据取、无跨用户缓存。
- 原子性：verified 且 QSO>0 的消费/run/三窗口物化在同一 batch；失败全回滚；0 答案/quarantine 不写聚合。
- 刷新/隐藏/封禁/删号后下一次公开读取已不可见；缓存 epoch 在变更事务内更新，不依赖 TTL 或手工清缓存。
- 对账：随机数据/故障注入后可从 `runs` 重建；物化表与独立 oracle 一致；对账任务不写公共响应缓存。

## 6. 工作包

| 编号 | 工作 | 关键产出 |
|---|---|---|
| 9.1 | `boardKey`/`window_key` 编码与查询白名单 | 服务端键构造、UTC ISO 周/月、边界 fixture |
| 9.2 | 资格过滤器与 canonical 重算函数 | top-3、`board_total`、同一局 `best_*`、重建/删除空行 |
| 9.3 | 阶段 8 的原子同批接入 | verified(>0 QSO)/0 QSO/quarantine 三路径入榜矩阵、rejected 不写榜、flag 开关 |
| 9.4 | 公开榜读取与安全字段 | 稳定排序/分页、公开字段白名单、`Anonymous + publicId` |
| 9.5 | `/mine` 与鉴权读取 | 名次查询索引、未定级、`no-store`、无跨用户缓存 |
| 9.6 | 缓存 epoch/失效与对账工具 | 同事务 epoch、内部缓存键、全量重建/差异报告 |

## 7. 退出条件（G9）

- [ ] `boardKey`/窗口/资格/top-3/并列/排序索引全部通过表驱动与性质测试；`player_board_scores` 可由 `runs` 完整重建。
- [ ] 阶段 8 的提交与本阶段重算以同一原子 batch 接入；verified(>0 QSO) 与 0 答案/quarantine/rejected 的复合矩阵全部通过；开放提交 flag 只能在通过后打开。
- [ ] 公开榜与 `/mine` 的授权、字段白名单、隐藏呼号、分页/名次和 `no-store` 测试通过；不返回 `playerId`/明细/真值/风险证据。
- [ ] 缓存键覆盖全部维度和窗口，变更在同一事务递增 epoch，隐藏/封禁/删号后下一次请求不返回旧结果。
- [ ] 生命周期变更的每个触发点都已列为重算测试；没有仅改状态/可见性不重算的路径。
- [ ] 对账/重建工具与告警在本地可验证且不是日常读路径。

## 完成证据入口（G9）

- 实现：`src/leaderboard/{recompute,query}.ts`。
- 测试：`test/leaderboard.test.ts`（1–4 局/top3 同局 best_*、tie 排序、资格过滤、按 endedAt
  的三窗归属、公开字段/匿名/分页/非法查询、`/mine`、缓存 epoch 失效、从 runs 重算等价 oracle、
  reconcile、维度隔离）。
- 运维：`docs/ops/leaderboard/d1-restore.md`、`docs/ops/leaderboard/acceptance-matrix.md`。
