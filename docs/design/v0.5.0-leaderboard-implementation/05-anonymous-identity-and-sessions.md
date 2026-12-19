# 阶段 5：匿名身份与会话

> 前置：阶段 4（G4）、阶段 1（G1）。后续：阶段 6、10、11。完成门：**G5**。
> 依据：[业务文档](../../research/v0.5.0-leaderboard-business-logic.md) §7.6–§7.7、§8、§9.1、§9.5、§11.3 #57、§11.4 #65、§11.5 #70、§11.6 #75/#79；[后端文档](../../research/v0.5.0-leaderboard-backend.md) §5.3、§6.2。
> 目标：先建立“谁能被认作一个玩家、凭据如何轮换/撤回、Web 与桌面如何安全下发 token”的最小身份系统。**不含**改呼号、认领、隐藏成绩、注销与冷却撤销（阶段 11）。

## 1. 身份与凭据模型

| 对象 | 规则 |
|---|---|
| `playerId` | ≥128 bit CSPRNG 的不透明内部/恢复键；用于 `/me/token/recover` 的定位，**不用于公开榜**，也不得与公开标识互换 |
| `publicId` | 独立 CSPRNG 的公开不透明标识，用于公开榜“匿名玩家”；随机空间足够大且不可枚举；与 `playerId` 无数学关系 |
| 访问 token | 32 字节 CSPRNG，客户端只拿到一次；服务端仅存 `sha256(token)`；每次鉴权校验摘要、`token_version`、绝对到期与空闲到期。v0.5.0 一个玩家只有一个当前 token |
| 恢复码 | 16 字符 Base32（约 80 bit）CSPRNG；服务端只存 `sha256(code)`；恒定时间比较；新码只在成功响应中返回一次，不落日志、不持久化到客户端业务库 |
| `station_callsign` | 注册时按 G1 归一化后写入；与 `display_name` 分开；作为领票/计分/大洲解析来源 |
| `station_continent` | 由呼号前缀映射得到的派生缓存；注册时计算，改呼号时同事务重算；**领票时仍以当前呼号实时解析为准**，不能只信缓存 |
| `display_name` | 受限别名（长度 ≤24、字符白名单、无零宽/同形字、不得等于任何有效呼号或他人 station callsign）；默认取呼号；展示时主身份仍为呼号并带 `callsign_verified` 标记 |
| 同意 | `consent_version`、`consented_at` 在**首次上传前**写入；未同意的账号可以注册，但不能发起排位提交/上传（具体入口在阶段 10） |

**寿命与版本**：

- token 绝对到期 90 天、空闲到期 30 天；每个请求验证 `token_version == players.token_version` 与时间。空闲时间以 `last_seen_at` 为准；写入可按时间节流（例如每天最多一次），不能用节流导致已过期 token 被接受。
- token 轮换、恢复、恢复码轮换、吊销/删除都会递增 `token_version`，旧 token 立即失效。多设备 token 列表不在 v0.5.0 范围。
- 恢复码不是永久口令：成功找回与主动轮换都替换恢复码；旧码立即失效。v0.5.0 的单 token 模型意味着这些操作会吊销所有旧会话。

## 2. 注册与 challenge

### 2.1 无状态 PoW

- `POST /players/challenge` 生成带服务端 HMAC 的 challenge：nonce、时间窗、过期、绑定的 IP/ASN HMAC、难度/算法版本；签名密钥与数据分离。
- 不把每个 challenge 写 D1；不实现可通过静态 hashcash 预计算的格式。challenge 在短 TTL 内的重放是研究文档接受的残余风险，由 TTL、端点限流和注册预算兜底，不声称一次性。
- 校验 PoW 时同时验证时间窗、绑定网络（IP/ASN HMAC）、签名和难度；不足或过期返回机器可读的 `problem`，不创建身份。
- Web 额外校验 Turnstile；桌面只用 PoW。Turnstile 校验通过后 token 一次使用，失败同样不注册。

### 2.2 注册写入

1. 先做端点限流与注册预算（原子计数、全局日预算、来源分区）检查；再做 PoW/Turnstile 与呼号结构验证。
2. 呼号校验复用 G1 的单一规范化函数：`name_norm` 唯一和 90 天墓碑检查必须使用同一校验入口。此阶段尚无“改呼号/认领”路由，但注册必须已经读取墓碑，为后续三路一致打基础。
3. 在一个原子写中创建 `players`：`playerId`、`publicId`、呼号与派生大洲、`display_name` 默认值、**`callsign_verified=0`**、token 摘要/到期/版本、恢复码摘要、状态、创建/最后活跃时间。冲突时整笔失败，不返回已创建的半成品。没有账号的申诉者可显式选择阶段 11 的受限注册，仍走相同防滥用与凭据流程。
4. 配额不在注册时发放；新号首日 1 次、次日起 3 次的规则由阶段 6 的发票路径按 UTC 日和账户创建日计算。

### 2.3 token 下发：按主机边界，而不是按 UA 猜

这是 G5 的重点，也是 Web 安全链是否能闭合的关键。

- **Web 同源入口**（`app.ssbrunner.com` / `nightly.ssbrunner.com` 的 `/api/lb/v1`）：`POST /players`、`POST /me/token/recover` 只通过 `Set-Cookie` 下发 token；响应 body **不得包含 token**。body 必须返回 `playerId` 与一次性的 `recoveryCode`，但不得写日志/URL/公共缓存。
- **桌面无现有凭据入口**：为让桌面客户端从 body 读取 Bearer，注册与找回必须部署在**Web 页面源不可读取的独立主机**上。该主机：
  - 不对 Web 源开放可读 CORS；不使用 Cookie 鉴权；不根据 UA/自定义头/请求体字段切换到“桌面分支”；
  - 响应 body 可以包含 token；仍必须通过相应的 PoW（找回还要恢复码）校验与限流；
  - 主机名、证书与路径前缀是部署配置，客户端不得把“同源路径加个桌面标记”当作隔离。
- 如果暂时没有独立主机，**不开放桌面 Web 无凭据入口**，不能先做一个同源“临时桌面分支”。Web 端也无权通过跨源脚本读取这个主机的响应。

### 2.4 Web Cookie 与 CSRF

- Cookie 属性：`__Host-` 前缀、`Path=/`、`Secure`、`SameSite=Strict`、无 Domain；`Max-Age` 不超过 token 的绝对有效期。服务端每次鉴权仍独立检查 idle expiry，不能只依赖浏览器过期。
- 写请求校验精确 `Origin` 与 double-submit：一个非 HttpOnly 的 CSRF cookie/匿名随机值 + 客户端可发送的请求头，服务端比较二者；比较失败 403 且无副作用。不要用可被 UA/自定义头伪造的“桌面开关”。
- token 绝不进入 Web 的 localStorage/sessionStorage；JS 可读的只有非敏感 CSRF 值。CSP、Origin 白名单和 HSTS 域配置作为部署前提（注册页 Turnstile 的 CSP 隔离见阶段 10/14）。
- Cookie 模式下任何**已有会话**的 token 下发（rotate / recovery-code rotate）只能 `Set-Cookie`，body 不含 token；Bearer 模式才在 body 返回。这是由凭据类型决定的，不是由客户端声明决定。

## 3. 会话端点

| 能力 | 端点（按研究文档） | 约束与结果 |
|---|---|---|
| challenge | `POST /players/challenge` | 无鉴权、限流、短期 HMAC 无状态凭证；不写业务表 |
| 注册 | `POST /players` | PoW/Turnstile + 预算 + 唯一/墓碑原子校验；Web 只 Set-Cookie，桌面独立主机可 body 返回 token；一次性返回 `playerId` 与恢复码 |
| 当前账号 | `GET /me` | Bearer 或 Web Cookie；返回展示资料、呼号/验证状态、`publicId`、`hideCallsign`、token 到期时间、同意状态；不返回 token、恢复码、内部 `playerId` 或敏感历史。阶段 6 会在此响应上扩展当日配额摘要与已确认的当前 open 票视图（阶段 1 R12），不在 G5 验收该后置字段 |
| token 轮换 | `POST /me/token/rotate` | 需要当前有效会话；递增版本并生成新 token；旧 token 立即失效；响应形式由凭据类型决定；无恢复码要求 |
| token 吊销 | `POST /me/token/revoke` | 需要当前有效会话；使当前及同版本会话失效，不返回新 token；客户端删除安全存储/Cookie |
| 找回 | `POST /me/token/recover` | 输入 `playerId` + 当前恢复码；以旧恢复码摘要做 CAS，成功时原子替换恢复码、递增 `token_version`、吊销所有旧 token，返回新 token（按主机/凭据下发）与新恢复码一次；并发最多一个成功；失败不泄露玩家是否存在 |
| 恢复码轮换 | `POST /me/recovery-code/rotate` | 当前有效 token + 当前恢复码；与找回同样的 CAS/轮换/撤销全部旧会话；按当前凭据类型重签 token 并返回新恢复码一次 |
| 首次上传同意 | `POST /me/consent`（G1 冻结的等价入口） | 需要当前有效会话；只接受受支持的 `consentVersion`，原子写入 `consent_version`/`consented_at`；`GET /me` 可读回。未同意当前版本时阶段 6 拒绝领票；领票时把版本快照到票，提交后写入 run 审计 |

### 3.1 找回与轮换的并发写法

- 两个并发 `/recover` 读同一个旧恢复码时，只能有一个条件更新成功；成功后旧摘要不再存在。失败方即使看到成功方刚换的新码，也不能再次使用旧码。
- 成功后必须同时完成：`recovery_hash` 替换、`token_version` 递增、旧 token 失效、签发新 token、响应里的新恢复码与 token 同步生成。**D1 原子组内**任何一步失败都不得先把旧凭据吊销；D1 提交之后的日志 committed 失败按 §3.2 处理，不得把已生效并只生成一次的 secret 改成 5xx 丢掉。
- 旧 token 先手轮换后，真主仍能用旧恢复码找回；但恢复码泄露一次就会失效，攻击者在旧码失效后不能再靠它夺回。错误恢复码、过期 token、已撤销 token 的响应不泄露账号/凭据是否存在。
- 恢复码校验失败按 `playerId`（必要时叠加 IP）累计并告警；与端点级 IP 限流分开，IP 代理轮换不能绕过玩家维度。

### 3.2 凭据轮换与外部安全日志（阶段 1 R11）

安全/生命周期日志在 G5 就接入，不等阶段 11，因为 token/恢复码轮换已经会改变外部不可回滚的凭据状态。每个会改变凭据/会话的请求（rotate、revoke、recover、recovery-code rotate）都使用稳定 eventId 追加只追加日志事件：不透明玩家 ID、操作类型、credential epoch/token_version 高水位、intent/committed 状态、时间；**不写 token、恢复码或其哈希**。

写入协议必须避免“新凭据已生成、旧凭据已失效，却因日志写失败只返回 5xx”而丢掉唯一的登录能力：

1. 请求校验与并发 CAS 条件成立后，先追加 `intent`；追加失败则不修改 D1、不使旧凭据失效、直接 `5xx`。旧 token/恢复码保持原样。
2. D1 原子提交新的摘要/版本。D1 明确失败时旧凭据保持原样、返回 `5xx`，并追加 `aborted` 事件（同 eventId/outcome）；恢复看到 intent+aborted 必须忽略，不能把已确认失败的请求在将来恢复时当作已轮换。若连 `aborted` 也写不进日志，恢复只能把该账号标为待人工复核/重新认证，不能自动认定旧凭据应被替换；只有 intent 而无法确认 committed 或 aborted 的“结果不确定”状态，才进入保守失效。
3. D1 一旦成功，新凭据已经生效、旧凭据已不可用；对于会一次性返回新 token/恢复码的操作，**必须返回 2xx 与已生成的新凭据**，不能因为 `committed` 事件写入失败改成 5xx 或换取另一组 secret。把待补的 committed 事件放入可重试的修复记录并重试；只有 D1 成功后才生成并返回的那一组凭据有效。
4. `committed` 确认失败但 D1 成功时，恢复/对账必须把“有 intent、无 committed、无 aborted”的凭据变更视为**保守失效**：不得让快照里的旧 token/旧恢复码重新工作；账号可被要求重新找回或由管理端重置，不能自动放宽。已有 `aborted` 的 intent 按未发生处理，不因恢复而吊销用户仍可用的旧凭据。
5. 重试已成功的凭据变更不得再次返回一组新 secret；新凭据只展示一次。D1 提交后进程在响应前崩溃的极端情况仍无法交付这一次的 secret，只能要求用户用仍有效的恢复路径或管理端重置；这与是否写日志无关，不能用日志回滚旧凭据来“修复”。
6. D1 调用超时/结果不明（既不能确认成功也不能确认失败）时，不得当作明确失败、不得生成第二组 secret 或重复扣状态；以 eventId/玩家读取当前凭据版本判定是否已提交，仍无法判定就留作 intent-only 的不确定状态，由恢复按保守失效处理，客户端之后以实际鉴权结果/管理端重置为准。不能因为超时又回退并激活旧摘要。

这条协议与阶段 11 §5.4 的安全日志是同一事件流；G5 用本地/夜间测试适配器验证所有失败点，生产适配器必须在阶段 13 通过独立/只追加证明后才能启用，测试适配器不能作为生产 fallback。普通不可回滚的删除/隐藏/封禁（不携带一次性新凭据）仍可在 D1 成功后重试 committed 并确认 2xx，不得把未确认状态当作无变更。

### 3.3 一次性凭据未送达

显式 `purpose=claim` 注册仅创建 `claim_only=1` 的未绑定身份，权限按阶段 11 §3 限制，核验成功后与绑定同批解除限制。注册和每次换码都交付含 `playerId` 与新恢复码的恢复资料，提示离线保存。恢复码不能单独定位账号。覆盖注册已提交但响应丢失、找回 CAS 成功后断链、安全存储写入失败。客户端保留原身份引用，提示“凭据更新待确认”，通过同一受信主机的 `GET /me` 验证当前会话。

仍有当前恢复码时走正常找回。全部凭据丢失时只接受阶段 12 的独立账号所有权复核。禁止重放一次性秘密、恢复旧摘要或凭呼号认领重置账号。无可靠证明时明确告知账号无法恢复，允许单独申请呼号认领。

## 4. 速率、预算与日志

- 端点级限流：challenge、注册、找回、恢复码轮换各自独立；注册再加 IP/ASN 的软计数、源分区预算；找回按玩家与 IP。
- 注册预算与限流用**原子** D1 计数/条件更新，不能用先读后写；预算触顶返回 `429` 与 `Retry-After`，不创建玩家。预算的精确公式/分区在本阶段记录，运行阈值由阶段 13 维持。
- IP/ASN 只存带服务端密钥的日 HMAC，TTL 48 小时；不落明文 IP，不把 HMAC 当匿名化；网络阈值初始为软标记，只有端点超频等硬限流拒绝。
- 日志/错误/监控中绝不出现 token、恢复码、Cookie、PoW 私密解或完整请求体。安全事件记录可使用不透明玩家 ID 与哈希后的主体，不写呼号明文。

## 5. 测试与验收

### 5.1 必须覆盖

- 注册：重复 `name_norm`、墓碑命中、失效/重复使用超 TTL 的 PoW、错误 IP/ASN 绑定、错误 Turnstile、注册预算耗尽均不创建玩家。
- 从数据库/日志/指标/响应错误中无法读到明文 token 或恢复码；`playerId` 不进入公开响应；`publicId` 与 `playerId` 无复用。
- Web 同源注册/找回的响应 body 不含 token，只有 `Set-Cookie`；桌面独立主机的 body 可含 token；伪造 UA、自定义头、额外 body 字段不会改变分支；从 Web 源跨域无法读取桌面主机响应。
- Cookie 属性齐全；缺少/错误的 Origin、CSRF 头、错误 SameSite 语义都导致写请求 403 且无状态变化；localStorage 中不存在 token。
- token 绝对到期与空闲到期（用注入时钟）、rotate/revoke 后旧 token 立即 401；`last_seen` 节流不影响过期判断。
- 两个并发 recover（或 recovery-code rotate）最多一个成功，失败方不撤销成功方的新凭据、不签发 token；成功后旧恢复码立即失败；找回成功后旧 token 全部失效。
- `GET /me` 只返回白名单字段；注册落库的 `callsign_verified` 必须为 0；同意写入口只接受已发布版本、写入时间且不覆盖既有同意时间为未授权值，未同意/旧版本无法写入当前版本（领票/提交处的实际拒绝由阶段 6/7 联调验收）。
- 安全日志：intent 写失败不改 D1/不吊销旧凭据；D1 成功后 committed 写失败仍返回当次新凭据且不重生成；intent+aborted 的恢复忽略、intent-only 的恢复按保守失效处理、不复活旧 token/旧码；日志不含 secret/hash。
- 失败恢复码按玩家维度累计；存在/不存在账号的响应时序/结构不出现可利用差异。

### 5.2 必须保证不出现

- 用 UA、自定义头、路径前缀或 cookie 是否存在来为 Web 请求返回 body Bearer。
- 把 token 写进 localStorage 或 URL，或在日志中记录恢复码/PoW 解答。
- 注册校验只用缓存大洲/没有检查墓碑；恢复码轮换后旧 token 仍可读 `/me`。
- 为了注册通过而删除非 ASCII 字符/放宽呼号字符集。

## 6. 工作包

| 编号 | 工作 | 关键产物 |
|---|---|---|
| 5.1 | 身份存储与 token/恢复码摘要、版本与寿命 | `players` 相关列、会话验证、节流 `last_seen` |
| 5.2 | 无状态 PoW challenge/verify 与注册预算/限流 | challenge 签名校验、注册预算原子计数 |
| 5.3 | 注册原子写入与呼号/墓碑校验入口 | 失败无半成品；三路校验共享函数 |
| 5.4 | Cookie/Bearer 入口与独立主机路由配置 | 无 token 的 Web body；无 CORS 的桌面主机；CSRF 中间件 |
| 5.5 | rotate/revoke/recover/recovery-code rotate | CAS 并发轮换、旧凭据作废、按凭据类型响应 |
| 5.6 | `GET /me`、同意字段、最小化日志与安全测试 | 白名单响应、无敏感日志、安全验收表 |
| 5.7 | 凭据变更接入外部安全日志 | intent/committed、D1 提交后返回新凭据、committed 重试/保守恢复、无 secret 日志 |

## 7. 退出条件（G5）

- [ ] 无状态 PoW、Web Turnstile（按入口）、注册预算与呼号/墓碑校验在本地通过；不存在后门绕过。
- [ ] Web 同源入口只 Set-Cookie，桌面独立主机只走不可被 Web 源读取的 Bearer 主机边界；伪造头/UA 不改变行为。
- [ ] token/恢复码摘要与生命期、rotate/revoke/recover/恢复码轮换、并发 CAS 与所有旧凭据失效均通过测试。
- [ ] Origin/CSRF、`__Host-` Cookie、no-store、日志脱敏与数据库无明文 secret 的检查通过。
- [ ] `/me` 字段白名单与首次上传同意字段已准备好，响应丢失和安全存储失败已演练；没有开放改呼号/认领/删除端点。
- [ ] 注册初始 `callsign_verified=0`；首次上传同意有受鉴权写入口与版本/时间落库；未同意不得领票的强制检查已交给阶段 6 验收。
- [ ] 凭据变更使用外部安全日志 intent/committed；D1 提交后 committed 失败仍交付当次凭据而不丢 secret，恢复时 intent-only 不复活旧凭据。
- [ ] 运行环境仍关闭新发票与提交；身份数据只用于本地/nightly 测试。

G5 通过后，阶段 6 才可以用真实玩家记录开发票；阶段 11 会在此模型上增加改呼号、认领、隐藏与注销。

## 完成证据入口（G5）

- 实现：`src/identity/{pow,service}.ts`、`src/http/auth.ts`、`src/admin/auth.ts`。
- 测试：`test/identity.test.ts`（Web Cookie-only / 桌面 Bearer 主机模式、PoW、Turnstile 注入、
  注册日预算、token/恢复码轮换与并发 CAS、安全日志 intent/aborted/committed 语义、同意版本、
  claim-only 账号）。
