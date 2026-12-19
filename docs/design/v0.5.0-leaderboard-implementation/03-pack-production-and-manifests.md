# 阶段 3：题包生产与签名清单

> 前置：阶段 1（G1）、阶段 2（G2）。后续：阶段 6、7、12、13。完成门：**G3**。
> 依据：[业务文档](../../research/v0.5.0-leaderboard-business-logic.md) §5.2–§5.3、§5.7、§6.4；[后端文档](../../research/v0.5.0-leaderboard-backend.md) §4、§5.4、§6.5。
> 目标：由离线 Dart job 产出可验证、可复现、可审核的 6 变体题包与签名清单，并定义供窄入库通道消费的元数据。此阶段不开放排位票。

## 1. 交付物与禁区

建议落点是研究文档已定出的 `tool/leaderboard_packs/`：

1. **内容时延清单**：按 `contentVersion` 版本化的离线数据，给出所有题的 `minServeMs`/`minAnswerMs`。
2. **候选生成与筛选报告**：每批的候选数、每大洲接受率、质量向量、拒绝原因与带宽计算依据。
3. **二进制题包**：内容寻址对象、完整包 `packHash`、`packObjectKey`、`packLength`、`maxScore`。
4. **签名清单**：按 `manifestVersion` 签名，带显式算法、有效期、版本范围和条目。
5. **补池批次**：带单调 `poolEpoch`、`pick_rank` 与入库元数据的批次报告。
6. **可重复的测试夹具**：包含测试签名密钥、小包/固定 seed 向量，只供本地与 CI 使用。

**包形态与 CI 接线（对齐 `release/v0.5.0` 独立包门禁）**：

- `tool/leaderboard_packs/` 必须是**独立纯 Dart 包**（自带 `pubspec.yaml`、`pubspec.lock`、`analysis_options.yaml`，与 `tool/ci`、`tool/web/builder`、`tool/packaging/dry_run` 一致），通过 `path` 依赖阶段 2 抽出的纯 Dart 核心包 `packages/leaderboard_core/`，避免 `dart run` 触发主工程 `flutter_soloud`/`cnativeapi`/`sqlite3` 的原生构建钩子；
- 须同步接入仓库静态与安全门禁：根 `analysis_options.yaml` 的 `analyzer.exclude` 添加 `tool/leaderboard_packs/**`；`.github/actions/run-static-analysis/action.yml` 将其加入独立包 `dart analyze --fatal-infos --fatal-warnings`、`dart test` 与 `dart format`（`page_width: 80`）；满足 `tool/ci/static_checks.yaml` 对 `tool/**` 的零 `ignore_for_file`/新增 `ignore` 与 `hygiene` 规则；将 `tool/leaderboard_packs/pubspec.lock` 加入 `.github/workflows/security.yml` 的 `osv-scanner` 扫描清单。

**禁区**：

- 不在 Worker 中运行题目生成器，不把请求内重放作为 fallback。
- 不在客户端、CI 日志或 Worker 里写入清单签名私钥；不在 CI 环境放入生产 D1 直写凭证。
- 不在本阶段自动发布生产清单或写生产 `seed_pool`；先由第 12、13 阶段建立信任与入库边界。

## 2. 数据契约

### 2.1 内容时延清单

每个 `contentVersion` 对应一份不可变清单，至少包含：

- 内容/音频/口音与速度枚举的版本快照；
- 对每个题项，在所有**允许**口音与播放速度中取实际时延的**下确界**得出的 `minServeMs`、`minAnswerMs`；
- 生成这些值时使用的基线来源（音频资源哈希/离线测量版本），而非运行时解码结果；
- 清单自身的版本与完整性哈希，它被 `contentVersion` 引用，由阶段 2 的包模型只读消费。

规则：

- 最短时延必须覆盖“短音频 + 高语速”的合法玩家，否则会被判 `422`，所以取所有允许配置的下确界而不是常见值。
- `minServeMs/minAnswerMs` 一旦随某 `contentVersion` 发布就不再改写；内容、口音、速度、语音引擎或规则导致下界变化时，生成新的 `contentVersion` 与新的池/清单。
- 客户端与离线 job 不重新解码音频计算该表；Web/桌面的 `packHash` 一致性由“同一表、同一编码”保证。
- 随客户端打包的离线内容时延清单必须采用紧凑编码（避免膨胀 JSON），以满足 `tool/ci/check_binary_size.py` 的 +3% 体积预算，且在客户端按需懒加载，不进入首帧冷启动路径（`tool/ci/check_cold_start.py`，+10% 预算）。

### 2.2 候选、变体与包

- 每个候选 seed 由 CSPRNG 产生，不做顺序小整数/时间戳/可枚举编号；同一 seed 的 6 个 `(seed, stationContinent)` 变体各自独立生成 128 bit `variantNonce`，不得由 seed、其他大洲 nonce 或公式派生。
- 包内必须含完整题项真值（已归一化）、`prefix`、`continent`、时延参数、`maxScore`、`packLength`、`stationContinent`、`variantNonce` 和绑定版本。
- `packHash` 覆盖完整包（各题字段 + 时间参数 + 满分 + `variantNonce` + `stationContinent`）；**不包含** `poolEpoch`。包对象另以 `sha256(packBytes)` 内容寻址。
- `packLength` 的选题数必须覆盖 30 分钟内的物理上限（研究文档以 512 为参考）；若异常快导致题包耗尽，按已服务内容结算，不补题。
- 生成期的断言必须包含：
  - 真值呼号唯一；呼号为 `trim + upper` 且只含大写字母、数字、`/`，交换为规则归一化后的形式；
  - `0 <= minAnswerMs < minServeMs`，验证最快合法路径的题量上限，不要求在 30 分钟内服务完整包；
  - 同洲固定 25%，其他五洲按题库权重重归一化，不用分位带放宽；
  - 每包各质量向量齐全且满足全局带宽。

### 2.3 清单与受信配置

清单至少含：`alg`（`Ed25519` 或 `ECDSA-P256` 白名单）、`manifestVersion`、`issuedAt`、`expiresAt`、`minManifestVersion`，以及 `packHash` 到 `objectKey`、`length`、`maxScore`、`stationContinent`、`variantNonce` 的条目。

还必须满足：

- **版本唯一映射**：Worker 的只读信任配置把每个允许的 `manifestVersion` 唯一绑定到 `keyId` + 公钥或固定的已签清单字节摘要；禁止“任一受信公钥可验所有版本”，也禁止把一条版本范围当作撤销手段。
- **两类允许集合分开**：
  - `accept_existing`：用于已发票票的验签，保留旧版本直至票的最长可交卷时间和审计窗口结束；
  - `issue_new`：新发票只能选当前允许的清单版本，吊销/轮换后不包含旧版本。
- **有效期**：清单 `expiresAt` 覆盖它可能服务的最后一张票的 `expiresAt` + 审计窗口；过期不用于新清单轮换之外的正常新发票，也不能让已发票票在有效期内变成永远 `503`。
- **缓存与策略分层**：未来 Worker 可缓存 `(manifestVersion, manifestBytesDigest, keyId, packHash)` 的验签结果；最低版本、有效期、允许集合与版本到密钥绑定必须每次请求重新判断（详见阶段 7、12）。
- **签名**：签名前对清单做规范化字节编码，签名域、密钥、公钥摘要和 `keyId` 写入发布记录。私钥只在离线/受审批环境，双人复核；CI 与补池 job 只验证公钥签名和哈希。

### 2.4 入库元数据与 `poolEpoch`

每个可发票变体导入 `seed_pool` 时至少包含：

- `seed`、`pool_epoch`、`station_continent`、`variant_nonce`、赛制/模式/难度、内容/生成器/规则/种子池版本、`manifest_version`；
- `pack_hash`、`pack_object_key`、`pack_length`、`max_score`、质量向量、`pick_rank`、`status=available`、创建时间；
- 批次报告中的全局唯一性检查结果（本批与历史 `packHash` 不冲突）。

约束：

- `poolEpoch` 单调递增，不复用历史 seed；它只进 `seed_pool` 主键/审计，**不进 `packHash`**。跨 epoch 的同一包内容不得再次入池，`seed_pool_pack_unique` 与 CI 检查双重保证。
- `pick_rank` 必须是补池时用 CSPRNG 打乱的稳定随机序，非空、不可重复（按发票候选范围执行唯一约束），不能来自行号/生成顺序。发票按它排序并只取一条。
- 批次默认目标为 90 天 + 20% 余量（可用研究文档的 450 包/日估算容量），按大洲分别看产出；AF/NA 的接受率只用来预估候选量，不改变质量带宽。
- 入库由具备自身凭证的窄入库通道完成（阶段 13 详细规定）；打包与生成 job 不持有生产 D1 写权限。

## 3. 生产流水线

### 3.1 固定输入并留痕

每批记录并锁定：Flutter/Dart 运行环境、`contentVersion` 及其时延清单哈希、`generatorVersion`、`rulesetVersion`、`seedPoolVersion`、`poolEpoch`、目标包数/大洲分布、质量带宽版本和仿真模型版本。输入组合不可变；改任何一项都产生新批次并重新审核。

### 3.2 生成候选

1. 用 CSPRNG 产生候选 seed，按 6 个大洲分别独立生成 `variantNonce` 与题目。
2. 使用阶段 2 冻结的排位 profile 与跳过=丢弃的序列；每题都不依赖客户端动作回池。
3. 逐变体生成完整包、计算质量向量与时延不变量，拒绝不合格候选并记录原因（不得静默重试同一 seed 刷结果）。

### 3.3 全局带宽筛选与公平性仿真

- 质量带宽是**绝对带宽**：`maxScore` 相对池中位数的 ±2%、期望基分 ±1%、前缀数 ±2–3%、同洲比例恒 25%。判定基准是全局合格池，不是“每个大洲各自的中位数”；批次要合并历史可用池统计，不能让 NA 变体天然偏高。
- 以 512 题为首版基准，按连续 20 题分块，每块 5 道同洲题，尾块 12 题中 3 道。块内打乱并检查前 50、100、150、200、300 题及整包的同洲题数距 `N/4` 不超过 1。更换包长须为 4 的倍数，尾块同样 25%。这些约束属于 `generatorVersion`，生成顺序和不合格候选的处理须能由客户端重现。
- 每个检查点输出同洲数、唯一 WPX 前缀数、全对基分与乘积、呼号和交换长度、DXCC、口音构成与累计音频时长。整包达标但前段集中同洲或重复前缀的反例必须被分段检查或仿真检出。仅均匀打乱 128 道同洲题和 384 道异洲题时，前 100 题同洲数服从超几何分布，2.5% 和 97.5% 分位约为 18、33，全对基分为 234–264。该算例未含乘数，只用于检验模拟器。
- 用固定随机种子为初、中、高三档分别冻结反应、键入、跳题和误抄模型。使用官方 `standard` 快照、`auto` 实际音频时长、同一批模拟玩家跑 1800 秒。按包和技能层求重复试验均分 `E`，同层以六洲等权池均值 `M` 为基准。每洲每层与全池均要求 `P95(abs(E-M)/M) < 2%`。报告抽样量、置信区间、实际答题数与分段离群项，基准为零或精度不足不得宣称通过。
- 同一玩家每日三次机会，对照取首包与可见信息下最多弃两次、第三包必选的策略，比较所选单局期望分。按技能层和大洲报告相对收益，目标均小于 1%。另报同水平玩家 3、30、300 局取最佳三局的机会差异。保留配置、候选和入池分布、拒绝原因与可重跑命令。未通过则调整生成策略、重跑产出率并重新定版，不放宽指标。原有整包模拟不能代替这份报告。
- 结果报告按大洲列出候选数、接受数、接受率、拒绝分布和仿真结果；对照研究文档已测得的 AF/NA 产出数量级，确认补池容量足够，而不是把低产出大洲的包单独放宽。
- `maxScore` 与时间不变量是入池硬门槛；不能只依赖后续服务端 `score <= maxScore` 自证。

### 3.4 封包与内容寻址

- 用 C1/C2 冻结的二进制编码写出不可变包；计算完整包 `packHash` 与对象 `sha256(packBytes)`；用独立解码器验证读回哈希、长度、所有字段。
- 同一包至少在 Dart VM、Web 构建和独立测试解码器上产出同一字节哈希；客户端预检与服务端校验共用的 Hash 夹具保存在版本化测试向量中。
- 包对象只写私有 R2，不公开直链、不启用 listing；对象键按内容寻址。先写对象，再写引用它的清单/入库元数据。

### 3.5 离线签名与发布

1. 离线 job 生成 unsigned 包与候选报告。
2. 人工双人复核报告与哈希清单后，在离线签名环境签 `manifest`；私钥不进入 job 输出、CI 日志、R2 或 Worker。
3. 按“包对象 → 清单对象 → 元数据入库 → 发布/更新 Worker 信任配置”的顺序发布。任一步失败不进入下一步，不能留下指向不可读对象的可发票条目。
4. 发布记录固定：批次 ID、`poolEpoch`、`manifestVersion`、清单字节摘要、公钥 `keyId`、每洲数量、质量带宽摘要与签名复核人。
5. 旧包、旧清单不删除；可按审计窗口归档。撤销只影响新发票：把 `available` 的条目移出发票集合并记录审计，已有票的提交校验不看 `seed_pool.status`。
6. 仅轮换签名密钥/清单版本时不重建题包：签名工具必须能把现有 `packHash` 集合按同一对象键与条目值签进新 `manifestVersion`，由阶段 12 完成 `available` 行的 `manifest_version` 换绑（`packHash` 不变），旧清单继续只服务于已发票票；不能只发布新公钥而让存量可用池仍指旧版本。

### 3.6 试点批次与 fixtures

- 在生产签名前，用测试密钥生成至少一批小规模、固定 seed 的 6 变体包；供阶段 4–7 的本地 Worker 完成“验签→取包→校验”的端到端测试。
- 另跑一批接近真实规模的离线生成+仿真，确认质量门和耗时预算（记录硬件与 Flutter SDK，不把该记录当 SLA）。
- 测试清单的有效期、版本、算法和密钥都必须与生产不同，测试信任配置不能在生产绑定里出现。

## 4. 测试与验收

### 4.1 题包与公平性

- 每批 6 变体、同洲 25%、其他五洲重归一化；各变体 `maxScore` 落在全局带宽；模拟 95 分位 < 2% 有可复算报告。
- 拒绝负时延、`minAnswerMs >= minServeMs`、真值未归一化、同包重复、同 seed 同 nonce 冲突、时延或满分未受哈希保护。
- `packHash` 对每个字段的变更都改变；`poolEpoch` 改变不改变；`variantNonce` 不相等则包不同且哈希不同；同 seed 六变体不可由当前票面 nonce 推导。
- 512 题的参考包在时延下界内可完成；包耗尽时按“已服务”结算的用例在阶段 7 联调。

### 4.2 清单与密钥

- 正例验签通过；改任意字节、换包条目、改版本、过期、未知算法、未知 `keyId`、旧密钥签新版本全部失败。
- 同一 `manifestVersion` 的两种公钥/摘要绑定在配置加载时即拒绝；`issue_new` 与 `accept_existing` 的差异有单测。
- 密钥轮换 fixture：新版本只由新密钥签；旧清单对旧票仍可验；旧版本不在 `issue_new` 后，新发票被拒。
- CI 与生成环境不出现私钥/生产 D1 直写凭证；打印的环境清单中密钥字段只显示 `keyId`。

### 4.3 入库前置

- 批内/历史 `packHash` 冲突、`pick_rank` 缺失/重复、缺一洲、清单条目缺字段都会被窄入库通道的前置校验拒绝。
- 入库后可用池数量、各大洲剩余天数、`pick_rank` 排序结果与报告一致；失败的写批次不留可发票条目。

## 5. 退出条件（G3）

- [ ] 固定 SDK 下可从冻结输入重跑得到同一批 6 变体的 `packHash` 与清单摘要。
- [ ] 逐段配平、整包带宽、时延、真值、分层时长模拟与挑包收益均达标，有独立复算报告。
- [ ] 完整包格式、清单格式、签名域与测试夹具通过 Dart VM/Web/独立解码器对拍。
- [ ] `manifestVersion` 唯一密钥绑定、有效期、`accept_existing`/`issue_new` 分离和测试密钥隔离都已落地到可验证的配置/fixture。
- [ ] 补池批次的 `poolEpoch`、`pick_rank`、元数据字段和“无生产 D1 直写”的边界通过本地入库 dry-run。
- [ ] `tool/leaderboard_packs/` 独立包已接入 `dart format`、独立 `dart analyze --fatal-infos --fatal-warnings`、`dart test`、`tool/**` 卫生门禁与 `osv-scanner`；离线内容时延清单采用紧凑编码并满足包体积/冷启动预算。
- [ ] 没有生产私钥、没有真实生产入库、没有开放任何排位端点。

G3 之后，阶段 6 才能用测试/夜间池实现发票；阶段 7 才能用真实格式的题包做验证；生产签名与真实池仍须通过阶段 12、13 的门槛。

## 完成证据入口（G3）

- 独立包：`tool/leaderboard_packs/`（`README.md`、`dart analyze --fatal-infos --fatal-warnings` 无问题、`dart test` 52 项）。
- 内容时延清单：`fixtures/leaderboard/content/content_latency_v1.json`（37 个片段、658 个音频源文件摘要，离线生成）。
- 命令入口：`bin/build_content_latency_manifest.dart`、`bin/generate_batch.dart`、`bin/sign_manifest.dart`、
  `bin/verify_manifest.dart`、`bin/rotate_manifest.dart`、`bin/verify_vectors.dart`。
- CI 接线：根 `analysis_options.yaml`、`.github/actions/run-static-analysis/action.yml`、
  `.github/workflows/security.yml` 已注册两个独立包与锁文件；`tool/ci` 的
  `independent_packages_test.dart` 通过。
