# 阶段 10：客户端排位流程

> 前置：阶段 2（G2）、阶段 3（G3）、阶段 5–9（G5–G9）。后续：阶段 11、14。完成门：**G10**。
> 依据：[业务文档](../../research/v0.5.0-leaderboard-business-logic.md) §5.3、§7.8–§7.9、§8、§9.3–§9.5；[后端文档](../../research/v0.5.0-leaderboard-backend.md) §5.3–§5.5。
> 目标：把已有客户端和已稳定的服务端接成**一个用户可完成、故障可预期、绝不伪造事实**的排位闭环，并提供榜单/我的名次/结果页入口。本阶段仍不默认开放生产流量。

## 1. 入口、边界与不动的东西

- 排位入口独立于练习局与挑战；练习局不默认上传。用户必须主动选择排位，读完同意内容并勾选后，才能请求票/上传。
- 练习局继续离线、可暂停/更正/重放、保留 raw 反馈；本阶段不把暂停或更正能力带进排位局。
- 所有结果以服务端返回为准；客户端不提交分数、QSO 数、正确数、`startedAt`/`endedAt` 或自我判定的正确标志。
- 客户端不得发送“我在本机已校验过”的结果作为授权；服务端不依赖客户端预检。
- 首版只提供 `CQ-WPX` + 30 分钟；其他赛制/时长入口不出现或明确不可用，不能悄悄把练习配置传入排位 API。

### 1.1 客户端分层、落点与工程红线（对齐 `release/v0.5.0` 严格门禁）

本阶段的客户端实现必须严格贴合 `tool/ci/static_checks.yaml`（Ratchet Guard 禁止新增 `architecture.allow` 或 `cycles.allowed`）、`tool/ci/coverage_thresholds.yaml` 与体积/冷启动门禁：

- **零豁免架构分层与目录落点**：
  - 纯 Dart 协议/预检/包哈希逻辑复用阶段 2 的 `packages/leaderboard_core/`；应用领域编排复用既有受管目录（`lib/contest_run/`、`lib/training/`、`lib/db/`）。如确需新增顶层 `lib/leaderboard/`，须在同一 PR 同步更新 `static_checks.yaml`（`domain_paths`）与 `coverage_thresholds.yaml`（`directories`）；
  - 平台传输与凭据存储落入 `lib/platform/leaderboard/`（含 `*_web.dart` / `*_native.dart` 条件导入）：`package:web` / `dart:js_interop`（Web 同源 Cookie + CSRF double-submit）只允许位于 `lib/platform/**`、`lib/**/*_web.dart` 或 `lib/**/web/**`；桌面独立主机 Bearer HTTP 与系统安全存储（Keychain / DPAPI / libsecret）经抽象 Port 注入，使桌面适配逻辑可在 Dart VM 下通过假依赖测到 100% 覆盖；
  - Riverpod 3 状态与会话编排落入 `lib/state/leaderboard/`：遵守 `state_forbidden`（禁止导入 `lib/ui/**`、Flutter widgets、`package:drift/**`、`package:sqlite3/**`、`package:toastification/**`、`package:catcher_2/**`），经仓储/端口访问持久化、网络与安全存储；
  - UI 落入 `lib/ui/leaderboard/` 并接入已拆分的 `lib/ui/main_page/session/*`、`lib/ui/main_page/settings/*`、`lib/ui/main_page/main_page_pause_guard.dart`：遵守 `ui_forbidden`（禁止导入 Drift / SharedPreferences / Logger 等）、单文件 ≤ 300 行、Widget `build` ≤ 80 行、函数/构造参数 ≤ 4、无位置 `bool` 参数、无显式 `dynamic`、零 `// ignore`。
- **冷启动、包体积与跨平台依赖门禁**：
  - **冷启动（+10%，`tool/ci/check_cold_start.py`）**：安全存储读取、HTTP 客户端初始化、本地 journal 检查、离线时延清单加载必须**严格懒加载**，禁止进入 `lib/state/app/*_bootstrap.dart` 首帧前同步启动路径；
  - **包体积（+3%，`tool/ci/check_binary_size.py`）与依赖检查**：引入 HTTP / 加密 / 桌面安全存储依赖前须验证全平台二进制体积增幅、OSV High/Critical 0 阻塞、`check_outdated_deps.py` 合格，以及 `ci-linux:22.04` 固定镜像（零 `apt-get`）的原生构建兼容性。

## 2. 客户端网络与身份接入

### 2.1 API 客户端和凭据

- Web 固定使用同源 `/api/lb/v1`（stable/nightly 由所在页面决定），请求带 credentials，token 只存在服务端下发的 `HttpOnly` Cookie 中；JS 不读取 token、不写 localStorage/sessionStorage。写请求带 Origin 与 G1 冻结的 CSRF double-submit 头。
- 桌面默认使用受信任的 API 地址；注册/找回在**无现有凭据**时只能走阶段 5/14 的独立桌面主机（不能在 Web 源读取其响应）。已有会话的 rotate/recovery-code rotate 仍按凭据类型接收响应。API 客户端按平台分别实现传输适配器，不让业务层判断 UA 或拼接“桌面模式” header。
- 桌面 token 存系统安全存储（macOS Keychain、Windows DPAPI/Credential Manager、Linux libsecret）；无安全存储/无 keyring 时拒绝保存并提示，不静默回落明文或业务数据库。Web 的 token 不进业务库/日志/崩溃上报；Cookie 只由平台管理。
- 注册和每次换码成功后仅展示一次含 `playerId` 与新恢复码的恢复资料；要求用户保存并确认。恢复码和 token 不进入日志、分享内容、URL、截图化错误详情。恢复/轮换成功后立即丢弃旧码与旧 token；结果不明时按阶段 5 §3.3 查证，不假定旧凭据可用。退出登录调用 revoke 并删除本地 token。
- 首次上传同意：显示说明并通过阶段 5 的受鉴权同意写入口（默认 `POST /api/lb/v1/me/consent`）记录 `consentVersion`/`consentedAt` 到服务端；声明必须包含“verified 只证明…不证明本人操作/逐题实时抄收”、隐私范围、呼号与数据保留/删除说明、非官方非赛事提交声明。未同意当前版本不得请求票或上传；同意版本变化时重新征得。客户端本地标记不能替代服务端记录。
- Web 注册若使用 Turnstile，必须在独立的注册页面或等价独立 CSP 壳里加载 challenge，不得把 `challenges.cloudflare.com` 放宽进主应用 CSP。桌面/Web 的统一 PoW 由客户端计算；不把 PoW 私密解写日志。

### 2.2 未完成身份与恢复

- 注册/找回/轮换的响应分支与阶段 5 一致：Web 同源 body 不含 token；桌面独立主机才从 body 取 Bearer。客户端不能通过添加 header/body 字段“请求桌面分支”。
- 收到 401 时提示用恢复码找回或重新注册，不自动创建新身份覆盖原身份，不自动把当前票绑定到别的玩家。401 不触发任何一次自动重提；用户明确找回后再按 G1 决定是否能在窗口内重试原票。
- 找回后旧 token/旧恢复码立即失效；若用户手上还有旧设备，明确提示所有旧会话已下线。

## 3. 排位局状态机

```text
未开始 → 同意/版本检查 → 请求票 → 本地完整包预检 → start → 运行中 → 提交中 → 结果
                                        │                 │          └→ 结果未知 → 本人查询 → 确认或继续等待
                                        └ 预检失败 → abandon（不 start，不自动重领）
运行中 → 用户放弃 / 截止失败 / 进程结束 → 中断/无成绩
```

### 3.1 请求票与预检（60 秒窗口内）

1. 开始前用 `GET /me` 读取服务端 `quota` 与 `currentTicket`（阶段 1 R12）。只显示服务端给出的剩余次数/重置时间，不用本机计数推算；若有未过期的已确认 `open` 票且只读字段 `startedAt == null`，可用该视图的票面继续预检/开始；若 `startedAt != null`，本版不能重建时间轴，只显示已中断并无成绩，不重新预检/start，由用户显式放弃或等过期。没有可继续的票才请求新票。只接受服务端票面参数展示给用户；不提供种子、时长、大洲、难度或 `variantNonce` 编辑入口。验证 `CQ-WPX / run / standard / 1800s / auto` 和版本化官方快照，禁用本地难度与口音覆盖，`start` 不传口音。
2. 拿到票后立刻（不等待用户再确认）用**票面** `questionSeed + stationContinent + variantNonce`、正确 profile/版本和本地生成器生成该大洲的完整变体，按阶段 2 的编码算完整 `packHash`。
3. 预检必须比较：完整包哈希、`packLength`、`maxScore`、`stationContinent`/`variantNonce`、`contentVersion`/`generatorVersion`/`rulesetVersion`、离线时延表、资产完整性。预检必须在 `issuedAt + START_GRACE` 内完成；本地生成的长耗时与平台差异要纳入 UI 预算。
4. 预检不一致：**不调用 `start`**，向用户说明是客户端/内容/服务端包问题，调用 `abandon` 并带结构化 `precheck_fail` 原因；不自动重领票。若是服务端包问题，提示用户上报/等待维护，不把失败说成“重试即可”。
5. 预检通过才可调用 `start`。预检是本地自检，不产生上传证明；服务端只信票/包/时间。

### 3.2 `start` 与单调时间轴

- `start` 请求在票的 60 秒开跑窗口内发出；成功响应再取一次票状态。网络失败/超时但结果不明时，立即在窗口内重发同一 `start`（阶段 6 的幂等语义）直到有明确响应；**不能仅因本地时间超过 60 秒就当作过期**——服务端可能已经成功 start，此时重发会返回原 `startedAt`。只有服务端明确对未 start 的票返回 `410` 才按过期结束。如果找回 `startedAt` 时已无法满足首题 65 秒窗口，判本轮失败、让用户显式放弃或等过期，不提交自洽性已坏的时间轴；不能自己写 `startedAt`。
- **时间锚点**：`atMs=0` 的原点必须是服务端 `startedAt`。`start` 响应需提供服务端 `startedAt` 与响应采样时刻；客户端用同一进程单调时钟测得的 RTT 和这两个时刻把服务端 `startedAt` 映射为本地单调锚点（协议固定的对称/误差处理），之后 `served.atMs`、`answers.atMs`、`submitElapsedMs` 全部从该锚点的单调差值得到。不要用墙上时钟、日期时间差、`utcInSeconds`，也不要简单把成功响应到达的时刻当成 0 点。
- 映射存在 RTT/时钟不确定性：G1/C5 必须规定估算方法和预算；若不确定性超出容差预算、或已错过首题 65 秒窗口，停止并走失败/放弃路径，不提交一个明知不自洽的时间轴。服务端始终按自己的 `now/startedAt` 判验，客户端锚点是估计，不是新的权威时间。
- `start` 成功后**立即**服务第一题并产生第一条 `served`；不显示可停留的等待页、倒计时确认页或“准备好了再开始”。
- 到达 1800000 ms 时冻结输入并记录 `finishedAtMs=1800000`。拒收截止时刻及其后的出题与答案。尾题可跨界，无需填充事件。耗尽后等到终点，主动提前结束走放弃。提交宽限只传输。

### 3.3 运行中限制

- 禁用暂停、历史更正、赛后/RST 重放；`F1/F8` 跳过只消耗当前题、不回池；不能先跳过之后回补答案；答案必须在下一题服务前提交。任何“返回上一题”“重新听题”“编辑已提交答案”的入口必须移除或禁用，并说明原因。
- 每题服务时记录一条 `served`（包括未作答即跳过），答案提交时记录键入值与 `atMs`；不要把已播出答案、正确标记或事件日志当作键入答案。`answers` 只含真正上报的答案，少报是允许的成绩口径；不要用客户端本地识别错题后自动省略来规避罚分（那是修改版行为，诚实客户端按用户实际键入记录）。
- 全部时间用 `submitElapsedMs`/毫秒，原点为服务端 `startedAt` 对应的本地单调锚点；写入本地排位 journal 时保留单调性和 ordinal 排序。应用失去焦点不暂停计时，不能利用切后台停表。
- 放弃由用户显式确认：调用 abandon，消耗配额、无成绩。不得因 `maxScore` 较低自动弃票；不使用“关闭界面”假装放弃，关闭只让票留到过期（仍占配额）。

### 3.4 进程结束、刷新与中断

- v0.5.0 不承诺跨进程/刷新续跑：排位时间轴依赖同一进程的单调锚点，重启后不能可靠重建。应用在运行中退出/Web 刷新时，本轮视为中断、不产生可上传成绩；界面在离开/刷新前明确警告。
- 下次启动检测到未完成排位记录时，不重放旧音频、不重建时间轴、不提交部分答案，也**不自动调用 abandon**（放弃只能由用户显式触发）。提示用户本局已中断、配额已消耗，并显示票是否仍可能在有效期内；只有用户在界面明确确认放弃时才可调用 abandon，否则交给惰性过期，不自动领新票。
- 提交前持久化本账号的待查 runId。断网或重启后只允许重新查询该局的摘要。若仍在同一进程内且未过期，按 §4.2 重试原载荷。严禁跨进程补交、自动放弃或将未知结果标为作废。

## 4. 提交状态机与错误处理

### 4.1 构造与发送

- 提交只从本局 journal 构造，发往 `POST /api/lb/v1/runs/{runId}/result`：`schemaVersion`、`ticketId`、`runId`、`packHash`、`finishedAtMs`、按 ordinal 严格升序的 `served` 和 `answers`。绝不夹带 `score`、`qsoCount`、`correctCount`、`startedAt`、`endedAt`、客户端时间或正确标志；pack/answer 格式遵守 G1 的字段长度与归一化要求。
- 发送前固定规范化载荷和 `payload_sha256`，同一局的所有重试必须使用完全同一字节/哈希；不能因 Map 遍历、重新构建排序或重新计算时间改变顺序。单飞请求：同时只允许一个在途提交。
- 提交只需在票的 `expiresAt` 前到达；客户端用单调时钟/服务端到期信息控制重试截止，过期后不继续重发。请求正文/凭据不进入日志或崩溃上报。

### 4.2 响应语义

| 情形 | 客户端行为 |
|---|---|
| 200 首次/重复 | 只保存一次原始裁决和最新复核状态。以当前状态显示是否仍在隔离或已被拒绝。名次另查 |
| 202 pending | 已落库待确认。按 `Retry-After` 查询 `GET /runs/{runId}/result`，禁止重新计分或新建提交 |
| 400 / 413 | 诚实客户端视为自身/传输错误；不进入自动重试循环，不自动领新票。前两次票可能仍未消费，但用户修正后重试需仍在窗口内；第三次已 rejected，显示最终失败 |
| 401 | 停止提交，提示找回/恢复；不创建新身份覆盖旧身份，不自动重提 |
| 403 / 404 | 不暴露不存在的票/run；停止并提示无权限/本局无效，不重试 |
| 409 | 载荷冲突时只查结果摘要。`abandoned` 已放弃，无需等待 run |
| 410 | 票过期/开跑超时，结束；不再上传 |
| 422 | 最终拒绝；显示经本地化的 `rejectReason` 对应说明，不重试、不改载荷重交 |
| 429 | **不自动重试**；显示 `Retry-After`。若是频率限制，用户可在窗口内手动重试同载荷；若是领票配额/预算/池耗尽则停在领票阶段，显示相应提示，不自动重领 |
| 5xx / 网络超时 | 明确未提交且在窗口内时有限退避重试。结果未知先查摘要，仍 open 且未过期才重送原字节。截止后停止写入，保留“待确认”与查询入口 |

- 摘要状态机按业务 §3.5.1。`settled` 写入首次与当前状态。`open` 或 `pending` 不证明失败，`expired`、`abandoned` 和 `voided` 分别显示过期、放弃或事故处置与申诉入口。查询 404 或会话失效时不得自动切换账号。
- 若本地 verified 预览与服务端分数不同，显示服务端结果并提示“已按排位口径重算”，保留一条不含敏感内容的诊断标记。`quarantined` 显示“待复核，尚未进榜”，不得显示为公开成绩；`rejected` 不写入可上榜成绩。
- 收到 `rejected` 或终态错误后不得再发上传/重领请求；用户若要重来须新的一次显式领票并消耗新配额。

## 5. 客户端界面与本地数据

### 5.1 必须提供的入口

- 排位入口与说明：规则（CQ-WPX 30 分钟、在线、无暂停/更正/重放）、当前配额/剩余、已有 open 票状态（能据 `issueAttemptId`/本地记录安全恢复时显示“继续或放弃”，不能恢复时说明作废）、开始按钮与同意。
- 预检/开始状态：正在生成包、版本不匹配、包不一致、开跑窗口、开始后的立即开题。预检失败只提供放弃/报告，不提供“自动重试领票”。
- 运行界面：不可停的计时、题号、服务/作答状态、跳过与答案为即时行为、显式放弃二次确认、切后台/关闭警告、无暂停/回退/重放按钮。`served`/作答时间由单调锚点记录。
- 结果界面：verified/待复核/rejected/过期/中断及对应说明；分数、正确 QSO、normalized 展示、名次（服务端返回）；展示“已按排位口径重算”时只由服务端差异触发。
- 公开榜单与“我的名次”：显示窗口有效局数和最佳三局平均，总榜标明历史最佳表现，按 board/window 查询、分页、空榜/未定级、隐藏呼号显示 `Anonymous`、呼号未验证标记；未登录可看公开榜，“我的名次”需要登录。所有名次由服务端计算，客户端不自行排名。
- 账户安全入口（供阶段 11 接入）：保存新码、轮换恢复码、找回、改呼号、认领、隐藏成绩/注销说明的统一导航占位在本阶段至少能到相关页面；不要提前发布没有后端契约的按钮。呼号占用时允许主动选择 `purpose=claim` 进入受限申诉，明确不会取得对方账号或历史成绩，不自动注册。

### 5.2 多语言与诚实文案

- 所有新增用户文案进入仓库多语言资源并覆盖支持语言，不在 Widget 中写死；术语统一（排位分/verified、待复核、未定级、开跑锚点等）。
- 同意页、结果页、榜单页脚、分享入口至少各出现一次：`verified` 不等于本人亲手操作，也不等于逐题实时抄收；榜单是 CQ-WPX 非官方、非赛事提交成绩。
- 隐藏呼号必须隐藏主呼号，而不是只改显示别名；公开榜不能出现 `playerId`。UI 不提供上传 token/恢复码或把其写入分享的入口。

### 5.3 本地数据

- `TrainingRunReview` 只写服务端官方结果；`packHash`/版本/`verified*` 为可空扩展；旧历史显示“未排位”。练习 raw 反馈继续读旧字段。
- 排位 journal 保存运行所需的 served/answers 与相对毫秒、票/包指纹、`issueAttemptId`；成功上传/终态/中断后清理敏感运行数据，保留必要的结果摘要与审计标记。不要保存 token/恢复码或原始完整请求体到业务数据库。
- 本地 pending 状态不等同服务端成功；网络失败时 UI 显示可重试/已过期，不显示“已上榜”。

## 6. 测试与验收

### 6.1 端到端路径（本地 Worker + 本地 R2/D1 + 注入时钟）

- 注册/同意 → 领票 → 预检 → `start` → 立即服务第一题 → 跳过/作答/提交 → 结算 → 公开榜/我的名次/结果页；客户端预览与服务端分数一致。
- 时间锚点测试：用多组 `start` RTT/服务端 `serverNow` 夹具验证 atMs 原点映射到服务端 `startedAt`，而非响应到达时刻；在容差内可过、超过预算/首题窗口时停止不提交；不使用墙钟。
- 预检哈希不一致：不调用 start，调用 abandon 带原因，不自动重领；版本不匹配、内容时延表异常、包长度/满分不一致各有路径。
- `start` 超过 60 秒、未 start、提前结束、耗尽局、乱序答案、负时间/超墙钟、答案晚于下一题、semantic 422、`400/413` 第 1–3 次：UI 与重试状态符合 §4.2。
- 响应丢失、D1 结果未知、待归档、同载荷重试、超窗及刷新后只查证。断言只写一次本地结果，复核后更新当前状态，未知时不作废。
- 429 不自动重试，只显示 `Retry-After`；只有用户显式动作才可能同载荷手动重试，窗口内/过期行为正确。
- 进程退出/页面刷新后不重建时间轴、不补交；下次启动不自动 abandon，仅用户显式确认后才调用，否则等惰性过期；不自动领新票。
- 运行中暂停/更正/重放入口全部不可访问；练习局原行为回归通过；排位跳过不回池、挑战版本/跳过语义符合阶段 2。
- 公开榜/我的名次使用服务端结果；隐蔽呼号、未验证标记、空榜/未定级、无权限与 401 文案正确；无 token/恢复码/`playerId` 进入日志/分享/本地业务库。
- 严格门禁测试规范：新增 `lib/` 文件达到 100% 行覆盖率且分支覆盖率 ≥ 90%；状态机/重试/时间锚点测试全注入时钟与假端口，满足 300s 全量预算与 `flake-check.yml` 20 轮随机序复跑；遵守 `ban_internal_log_assertions_outside`（状态/行为断言写业务测试，日志脱敏断言集中放在 `test/logging/` 或通过注入端口验证）；冷启动、包体积与 `static_checks.dart --base-ref origin/release/v0.5.0` 全绿。

### 6.2 真实浏览器与平台

- Web：同源 Cookie 登录后 localStorage/sessionStorage 无 token；桌面主机跨源读取被 CORS 阻止；模拟伪造 UA/自定义头不得到 body token；CSRF 缺失被拒；注册页 Turnstile 在其独立 CSP 下可用、主应用 CSP 不被放宽；Service Worker 更新后 `index.html` 与 CSP hash 对齐。
- 桌面：安全存储可用时 token 只进 Keychain/DPAPI/libsecret，不可用时拒绝保存而非明文；独立桌面注册/找回主机返回 body Bearer，客户端不依赖 Cookie。
- 多语言文案与错误提示实际渲染；屏幕阅读/键盘可访问的运行界面不提供被禁操作。

## 7. 工作包

| 编号 | 工作 | 关键产出 |
|---|---|---|
| 10.1 | API 客户端、平台凭据适配、同意/注册/PoW/Turnstile 接入 | Web/桌面分流不靠 UA；安全存储/Cookie；同意版本 |
| 10.2 | 排位会话状态机与本地 journal | 领票→预检→start→运行→中断/提交的全状态、单调锚点 |
| 10.3 | 预检、版本/时延/包哈希客户端校验 | 不一致不 start；abandon 原因；不自动重领 |
| 10.4 | 运行限制与即时答题 UI | 无暂停/更正/重放；跳过=丢弃；切后台警告 |
| 10.5 | 提交/错误/重试状态机 | 固定载荷/哈希、单飞、窗口内同载荷重试、终态处理 |
| 10.6 | 结果、公开榜/我的名次与多语言文案 | 服务端权威结果、待复核/未定级、诚实说明、匿名展示 |
| 10.7 | 本地/浏览器/平台联调测试 | 端到端、故障矩阵、Cookie/安全存储/CSP 验证 |

## 8. 退出条件（G10）

- [ ] 一个真实本地闭环从注册/同意走到公开榜，客户端与服务端分数一致；练习局无回归。
- [ ] Web 同源只 Cookie 且本地存储无 token，桌面独立主机/安全存储、PoW/Turnstile 与多语言入口通过。
- [ ] 预检失败不 start、不自动重领；start 后立即开题；运行中无暂停/更正/重放；跳过与时间轴记录符合契约。
- [ ] 提交固定载荷/哈希、只在窗口内同载荷重试，错误矩阵与“进程结束不续跑”完整；没有隔夜 outbox、重复成绩或新身份覆盖。
- [ ] 结果/榜单/我的名次只显示服务端裁决，待复核/未定级/隐藏呼号/未验证/诚实说明齐全；结果异常提示正确。
- [ ] 所有测试在真实 Web/桌面目标与本地 Worker 上可重复；生产 flag 仍默认关闭。
- [ ] 架构分层（零 `allow`）、复杂度/文件度量、新增文件 100% 覆盖、分支 ≥ 90%、20 轮 `flake-check`、冷启动（+10%）与包体积（+3%）门禁全部通过。

## 完成证据入口（G10）

- 平台传输与凭据：`lib/platform/leaderboard/**`（Web 同源 Cookie + CSRF、桌面 HTTPS Bearer、Keychain/DPAPI/libsecret 失败关闭）与 `test/platform/leaderboard/**`（52 项）；Web 注册隔离壳 `web/leaderboard_register.html`、`web/leaderboard_register.js`、`web/_headers` 独立 CSP 规则，`tool/web/builder/bin/build_web.dart` 注入 `--turnstile-site-key`。
- 状态层：`lib/state/leaderboard/**`、`lib/contest_run/ranked/ranked_time_anchor.dart`、`lib/contest_run/ranked/ranked_pow.dart` 与 `test/state/leaderboard/**`（166 项），覆盖 `GET /me` 配额与当前票、同意版本、注册/找回/恢复码轮换、领票→预检→`start`→单调锚点→运行→提交/待确认/未知/拒绝/过期/作废状态机、公开榜与我的名次；新增 `lib/state/leaderboard/**` 文件行覆盖率 100%。
- 生产装配：`leaderboard_asset_latency_loader.dart`（按需读取打包时延清单）、`leaderboard_preferences_pending_store.dart`（持久化 attempt/run 标记）、`leaderboard_audio_{adapter,builder,voice}.dart`（复用既有语音合成/播放器与 30 分钟配置），默认 provider 与装配测试见 `leaderboard_composition_ports_test.dart`。
- 界面与入口：`lib/ui/leaderboard/**`（16 个文件，Messages/Dialogs/RecoveryDialog/SignedOut/Lobby/Progress/Active/Settled/Result/Board/Sections/Account/RankedTab/Page/Entry/CloseButton）与 `lib/ui/main_page/app_topbar.dart` 入口；`test/ui/leaderboard/**`（77 项）覆盖注册与找回、一次性恢复资料强制确认、同意与配额、开放票/已开始票中断提示、预检失败不 `start` 且携带原因 `abandon`、`startRetry` 手动重试、运行 HUD（无暂停/更正/重放，Enter 提交、跳过丢弃、显式放弃、返回拦截与失败保持）、提交中/待确认轮询/未知同载荷重试/422 本地化拒绝/过期/作废/结算（verified、待复核、服务端重算提示、隐藏与恢复可见性、分享诚实说明）、公开榜窗口与分页/匿名/未验证标记、我的名次、账户隐私/恢复码轮换/改呼号/认领/注销与取消注销/退出、5 语言与 372dp/1.3x 布局；`lib/ui/leaderboard/**` 新增文件行覆盖率 100%。
- 多语言与字体：`lib/l10n/app_{en,zh,zh_Hans,zh_Hant,ja}.arb` 新增全部 `leaderboard*` 文案，`flutter gen-l10n` 无未翻译项；运行 `tool/build_fonts.py` 重新生成 `fonts/` 子集并通过 `test/ui/font_coverage_test.dart`。
- 公开验证入口：`flutter test test/platform/leaderboard test/state/leaderboard test/ui/leaderboard`、`flutter analyze --fatal-infos --fatal-warnings lib test`、`dart run tool/ci/bin/static_checks.dart --repo . --base-ref origin/main`。
- 上线前部署门禁（不阻塞本地闭环）：独立桌面无凭据注册/找回主机仍为 `wrangler.desktop.jsonc` 占位；主 Flutter 应用严格 CSP 与 Service Worker 内联脚本 hash 对齐按阶段 14 与 `docs/ops/leaderboard/rollout.md` 执行，不把 Turnstile 依赖放宽进主应用 CSP。
