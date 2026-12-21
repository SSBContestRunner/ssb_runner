# SSB Runner 桌面更新签名与发布验证实施计划

> 桌面端选用 mldsa-native 验签，发布端选用 Cloudflare Workers Free 签名，由 GitHub OIDC 授权。两端均尚未集成。基线为 [main · 1efc338](https://github.com/SSBContestRunner/ssb_runner/tree/1efc338893f9161bec433148a512a1aae1b2ed45)，覆盖 Windows x64、Linux x64 和 macOS arm64。本文只规划桌面更新与相关发布流程，Web 部署保持独立。

**首次发布带更新器的客户端时，直接内置 ML-DSA-87 公钥。** 客户端验证更新清单的签名，再按清单中的大小和 SHA-256 校验所选安装包。发布端拟为全部九个资产生成 GitHub Artifact Attestations，通过验收后发布为 Immutable Release。

[应用内更新设计](in-app-update.md)和[桌面升级复核](../research/in-app-update-v0.5.0.md)继续定义交互、渠道、资产选择与安装行为。本计划取代早期的 Ed25519、Schema V1 和 CI 持有私钥的方案。第 2 节定义协议与客户端验签，第 3 节定义密钥托管、签名授权与发布审批。

## 1. 迁移边界与信任关系

[已发布的 v0.4.1](https://github.com/SSBContestRunner/ssb_runner/tree/v0.4.1) 未包含当前更新器。Ed25519 实现随后由 [PR #175](https://github.com/SSBContestRunner/ssb_runner/pull/175) 引入。首次上线前复查其间是否分发过依赖 V1 的正式版或预览版。若仍只有内部构建使用 V1，通知测试者手动安装首个 V2 版本，无需生产双签。若发现公开 V1 客户端，暂停切换，单独评审迁移路径。

| 用户或维护者要确认的事 | 依据 | 信任边界 |
|---|---|---|
| 更新是否由项目授权 | 客户端内置公钥验证 ML-DSA-87 签名 | 内置镜像只用于传输。下载源、缓存和远端声明的算法均不能新增信任 |
| 下载内容是否与授权清单一致 | 逐包检查文件名、平台、架构、大小和 SHA-256 | 单独下载的校验表只适合比对内容 |
| 文件由哪次构建产生 | [GitHub 构建来源证明](https://docs.github.com/en/actions/concepts/security/artifact-attestations) | 验证仓库、工作流、Tag 和提交，不能据此判断软件无漏洞 |
| 发布资产是否与公布版本一致 | [不可变发布及其发布证明](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases) | 发布后锁定资产与 Tag，草稿阶段仍须复核 |

选择 [FIPS 204](https://csrc.nist.gov/pubs/fips/204/final) 的 ML-DSA-87，采用安全类别 5。每次更新只需验证小型清单，可接受 4,627 字节的签名。迁移以长期信任与[后量子迁移规划](https://csrc.nist.gov/pubs/ir/8547/final)为依据，无需假设项目旧密钥已泄露。后量子保障范围限于更新清单签名，[Sigstore 的迁移](https://blog.sigstore.dev/pqc-sigstore/)独立演进。

**首次安装是信任起点。** v0.4.1 用户需从官方 Release 手动安装首个 V2 客户端。发布说明应提供独立的文件来源与发布证明验证方法。客户端后续更新不依赖 GitHub CLI、在线证明服务或用户导入公钥。Windows 发布者签名与 macOS 公证另行规划，未来引入时须先完成这些操作，再计算资产摘要。

## 2. V2 协议与客户端验签

### 2.1 文件与字节约定

| 项目 | 实施约定 |
|---|---|
| 清单 | 保持文件名 `update-manifest.json`。生成端输出紧凑 UTF-8 JSON，无 BOM、无尾随换行。接收上限沿用 64 KiB |
| 字段集合 | `schemaVersion` 固定为整数 2。保留 `keyId`、`repository`、`tag`、`version`、`buildNumber`、`prerelease`、`assets`，新增 `signatureAlgorithm`，唯一允许值为 `ML-DSA-87` |
| 签名输入 | 使用 FIPS 204 的纯 ML-DSA 模式与空上下文，直接签署清单原始字节。验证端保留下载原文，不重新序列化、不自行预哈希。签名密钥专用于本项目更新清单 |
| 分离签名 | 保持文件名 `update-manifest.json.sig`。采用标准带填充 Base64，单行 6,172 个 ASCII 字符，允许末尾一个 LF。下载限 8 KiB，解码后必须恰好 4,627 字节 |
| 可信公钥 | 本地唯一的 `keyId` 绑定算法、原始 2,592 字节公钥和启用状态。导入时明确区分原始字节和 PEM、DER 等封装。拒绝重复标识、未知密钥和长度异常 |
| 缓存 | 保存原始清单、清单摘要和签名。签名按原始签名字节做一次 Base64 编码。旧格式缓存失效后重新发现版本，保留已安装版本与防降级记录 |

签名算法由客户端内置策略限定。清单中的算法和密钥标识只用于与本地配置比对。遇到 V1、未知版本、算法不符、签名缺失或验签组件不可用时，禁止用旧算法、仅校验摘要或跳过验证继续安装。

### 2.2 六包与九资产

以[发布端资产定义](../../tool/update/lib/src/manifest.dart)和[客户端资产规则](../../lib/update/update_asset.dart)共同维护以下固定集合。文件名由核心版本、构建号和平台后缀生成，预发布后缀保留在 Tag 中。

| 平台 | 必须出现且只出现一次的文件后缀 |
|---|---|
| Windows x64 | `-windows-setup.exe`、`-windows.zip` |
| Linux x64 | `-linux.deb`、`-linux.AppImage`、`-linux.zip` |
| macOS arm64 | `-macos-arm64.dmg` |

- **6 项**。签名清单只列出安装包，每项严格包含平台、架构、类型、名称、大小和 SHA-256。拒绝缺项、额外项、重复键、未知字段、链接及目录穿越。仓库固定为 `SSBContestRunner/ssb_runner`，Tag、版本、构建号和预发布标记必须一致。
- **8 行**。六个包加清单和分离签名，由[校验脚本](../../.github/scripts/generate-checksums.sh)生成 `SHA256SUMS.txt` 并回验。校验表不包含自身。
- **9 个资产**。在上述八个文件上加校验表。先精确检查目录集合，再用 [actions/attest](https://github.com/actions/attest) 对九个文件本身生成 SLSA 构建来源证明。每个文件均应可独立验证。质量报告、日志、签名审计记录和 GitHub 按需生成的源码归档均不计入。

### 2.3 客户端决策顺序

1. 继续通过现有发现逻辑取得候选 Tag，限制网络响应和缓存读取大小。仅为格式检查和选择本地公钥解析未验证清单，不据此下载或执行任何资产。
2. 核对 Tag 和严格字段集合，按内置策略验证原始清单及签名。完整性失败可沿用官方源一次复查。仍失败时报告校验错误，禁止悄悄改选较旧候选。历史版本完全没有更新清单时按无候选处理，已有清单缺签名须单独处理。
3. 仅将验证成功的清单交给[渠道与版本选择](../../lib/update/update_selection.dart)。正式渠道只接受正式版，预览渠道额外接受 alpha。保留同构建号不同清单冲突检测与渠道最高可信构建号检查。
4. 按平台与安装类型选包。下载后和安装或定位文件前检查大小与 SHA-256。重启恢复时重新验签并检查当前密钥状态。失败时清除不可用的安装授权，保留现有程序和用户数据。
5. 维持用户确认安装的流程。macOS 与便携 ZIP 仅定位已校验文件。网络故障、版本不适用和签名异常分别呈现，提供官方发布页入口，不自动执行外部下载。

### 2.4 桌面客户端验签实现

采用 [mldsa-native](https://github.com/pq-code-package/mldsa-native) 的可移植 C 实现，通过 [Flutter `package_ffi`](https://docs.flutter.dev/interop/bind-native-code) 和 [Dart Build Hooks](https://dart.dev/tools/hooks) 将原生库随应用分发。Dart 侧使用 `dart:ffi` 的 `@Native` 绑定验签函数，由 SDK 根据 Code Asset 解析符号。三端共用构建脚本和绑定，避免分别维护动态库路径和手动查找符号的逻辑。

| 边界 | 实施约定 |
|---|---|
| 依赖 | 独立 Dart 包 `packages/update_signature` 随仓库保存固定版本的上游源码、许可证和来源提交。以原型验证过的 [v2.1.0](https://github.com/pq-code-package/mldsa-native/tree/c9999d77599a9f0f0281ad745ad59a83f177b22c) 为初始基线。升级时复核来源、许可证和源码变更，重跑三端验收 |
| 构建 | `hook/build.dart` 使用 `native_toolchain_c` 编译并登记 Code Asset。仅构建 ML-DSA-87，关闭密钥生成、签名和随机化 API，仅导出一个验签入口。通过条件导入隔离 Web，检查 Web 产物不携带该原生库 |
| 调用 | 更新器通过可注入的 Dart 接口传入原始清单、签名和本地可信公钥。进入原生代码前校验长度，使用空上下文。在线检查、缓存恢复和安装前复验共用该接口。加载、符号解析或验签失败均拒绝安装，不依赖系统 OpenSSL 或云端验签服务 |

**选型依据。** 在 macOS arm64 上，用 Flutter 3.50.3 附带的 Dart 3.14.3 构建独立 AOT 命令行原型。使用 OpenSSL 4.1.1 测试密钥签署 1,365 字节的 V2 样本。两种绑定调用同一份 69,744 字节的动态库，均通过合法签名并拒绝改动一个字节的清单。每种绑定测量 12 批，每批 2,000 次。先计算每批的平均验签耗时，再取 12 批的中位数，结果为 `@Native` 110.84 µs、手动查找符号 110.47 µs。选用 `@Native` 的主要收益是统一三端构建和加载。该实验未覆盖 Flutter 安装包、冷启动、Windows 或 Linux，仍需完成 P0.1。

## 3. Cloudflare Workers Free 签名与 GitHub OIDC 授权

### 3.1 密钥与部署权限

生产签名使用独立 Cloudflare 账户下的专用 Worker，启用 [Workers Web Crypto](https://developers.cloudflare.com/changelog/post/2026-09-28-webcrypto-modern-algorithms/) 的 `webcrypto_modern_algorithms` 兼容标志。GitHub Actions 只提交清单和短期身份令牌，取回分离签名。桌面客户端无需连接 Worker。

- **责任人**。`wafer-li` 负责生产签名密钥的保管、离线加密备份、签名 Worker 部署和密钥轮换。
- **密钥保管**。`wafer-li` 在可信设备生成专用 ML-DSA-87 密钥，离线加密备份，手动将紧凑的 PKCS#8 DER 编为 Base64 写入 [Worker Secret](https://developers.cloudflare.com/workers/configuration/secrets/)。注入前检查编码值符合单变量 5 KB 限制。记录 `keyId`、原始公钥指纹、保管人及启用版本，独立核对后将公钥编入客户端。生产、演练和测试使用不同的密钥、服务和授权配置。
- **部署隔离**。Worker 代码能读取 Secret，能修改其代码或绑定的人也可能取得私钥。签名服务单独审查、部署和审计。[Web 部署](../../.github/workflows/deploy-web.yml)使用的 `CLOUDFLARE_API_TOKEN` 无权访问签名账户，发布工作流也不持有该账户的部署凭据。私钥、种子和备份不得进入 GitHub Secrets、仓库、工作流、日志或产物。切换时移除旧 `UPDATE_SIGNING_KEY` 及读取路径。
- **免费额度**。只使用 [Workers Free](https://developers.cloudflare.com/workers/platform/limits/) 和 [D1 免费额度](https://developers.cloudflare.com/d1/platform/pricing/)。当前 Worker 每日上限 100,000 次请求，每次请求 CPU 上限 10 ms。超限、存储不可用或平台不支持所需算法时停止签名，不自动升级付费套餐或回退到 CI 本地签名。

### 3.2 签名请求与授权

签名 Job 在 [GitHub 受保护环境](https://docs.github.com/en/actions/reference/workflows-and-actions/deployments-and-environments) `production-signing` 等待维护者批准。审核者检查 Tag 指向、发布工作流变更、六包摘要和冻结清单的 SHA-256。获批后 Job 按产物 ID 取回同一份原文，重算摘要并比对，再申请 [GitHub OIDC 令牌](https://docs.github.com/en/actions/reference/security/oidc)。通过 HTTPS 向固定的 `POST /v2/sign` 端点发送原文字节，令牌仅放在 `Authorization: Bearer` 请求头，禁止重定向。

| Worker 校验项 | 接受条件 |
|---|---|
| 签发者与时效 | 固定 `iss=https://token.actions.githubusercontent.com`，只使用该签发者的 JWKS 和允许的签名算法验签。检查 `iat`、`nbf`、`exp` 和 `jti`。未知密钥刷新后仍无法验证则拒绝 |
| 仓库与环境 | `repository=SSBContestRunner/ssb_runner`、`repository_id=1002025275`、`repository_owner_id=216311773`、`environment=production-signing`。按仓库实际配置固定该环境的完整 `sub`，单独检查 Tag |
| 触发方式与工作流 | `event_name=push`、`ref_type=tag`，`ref` 必须是与清单一致且符合发布工具版本规则的完整 Tag 引用。`workflow_ref` 必须等于 `SSBContestRunner/ssb_runner/.github/workflows/release.yml@` 加该引用。要求 GitHub 托管 Runner，记录 `sha`、`run_id` 和 `run_attempt` |
| 受众与内容 | Job 使用专用受众 `urn:ssb-runner:production-signing:sha256:<digest>`，其中摘要为原文 SHA-256 的小写十六进制。Worker 读取正文时执行 64 KiB 上限，超限即拒绝。重算摘要后精确匹配整个 `aud`。按第 2.1、2.2 节检查 V2 字段、当前生产 `keyId`、版本和六包集合，拒绝重复 JSON 键 |

OIDC 证明发起请求的工作流身份。受众由 Job 选择，绑定摘要后，同一令牌只能用于这份清单。GitHub 不核验清单或安装包内容，因此必须保护工作流和 Tag，签名 Job 只执行受审查的步骤，所有 Action 固定到完整提交 SHA，不运行产物内的代码。

1. **防重放**。验证全部通过后，在专用 D1 表用单条 `INSERT` 原子登记请求。要求所有标识非空，对 `jti` 和 `(repository_id, run_id, run_attempt)` 分别设置唯一约束。仅成功新增一行时允许签名。并发重复、同一尝试换令牌、数据库异常均拒绝。
2. **签名与审计**。按第 2.1 节对收到的原文签名，记录 Tag、提交、运行及尝试序号、清单摘要、`keyId`、Worker 版本与结果。成功登记结果后仅返回标准 Base64 签名，禁止缓存。日志不保存令牌、请求头或私钥。CI 按客户端内置公钥回验。
3. **失败与重试**。超时或结果不明时保留已占用记录，核查审计信息后，以新的运行尝试重新冻结产物并审批。不得混用不同尝试的文件、重放旧请求或跳过审核。

### 3.3 发布顺序与最小权限

以 [Release Desktop](../../.github/workflows/release.yml) 的一次受保护 Tag 推送为主线。限制 `v*` 的创建、移动和删除，核实提交来自受审查的发布来源。签名、证明和草稿 Job 均须同时检查推送事件和 Tag 引用。手动打包仅供演练，即使选择 Tag 也不能触发这三个环节。

| 顺序 | 负责环节 | 交付物与阻断条件 |
|---|---|---|
| 1 | 构建与冒烟测试 | 保留预检、三平台打包和四项冒烟测试。仅从同一次运行取回受测产物。校验六包白名单、版本及构建号后生成清单 |
| 2 | 签名与回验 | 冻结六包及清单，记录 Tag、完整提交、运行 ID、尝试序号、产物 ID 和清单摘要。按第 3.2 节审批并请求签名，回验后重新核对六包。任何输入变化均需重新审核 |
| 3 | 来源证明 | 生成并回验八行校验表，冻结九个文件。仅该环节需要写入证明的权限，并需申请 OIDC 身份。Action 固定完整提交 SHA。任一文件缺证明或来源不符则停止 |
| 4 | 草稿 | 仅发布环节持有仓库内容写权限。校验已证明的同一组文件后创建草稿。比较远端文件名、数量、大小和摘要，缺少远端摘要则回下载重算。拒绝旧草稿残留与同名覆盖 |
| 5 | 正式发布 | 启用 Immutable Releases 后，在人工确认前再次核对 Tag 指向与草稿九件资产。发布后确认不可变状态，验证发布证明，并从公开下载地址逐件复验。保留审计记录 |

工作流默认仅授予 `contents: read`。签名 Job 额外授予 `id-token: write`。来源证明 Job 单独授予 `id-token: write` 和 `attestations: write`，不得使用签名环境。查询证明需要 `attestations: read`，上传草稿需要 `contents: write`。生成证明与上传草稿的 Job 均无权请求生产签名。

**验证说明。** 随发布说明同步提供中英文指引。普通用户按[发布资产验证](https://docs.github.com/en/code-security/how-tos/secure-your-supply-chain/secure-your-dependencies/verify-release-integrity)核对指定版本与本地文件。维护者按[构建来源验证](https://cli.github.com/manual/gh_attestation_verify)进一步限定仓库、`.github/workflows/release.yml`、完整 Tag 引用、独立确认的提交 SHA 和 GitHub 托管 Runner。证明查询暂不可用时限定重试次数，失败不得放行。

## 4. 分阶段交付与验收

P0 的四个阶段依序验收，全部通过后才能首次正式发布。开发和演练全程使用测试密钥。维护者核对生产公钥并审批发布，生产签名只由专用 Worker 完成。

| 阶段 | 实施范围 | 可核验的完成条件 |
|---|---|---|
| P0.1 三端集成验收 | 按第 2.4 节集成验签包。复核固定源码和许可证，检查导出符号、原生构建缓存复用及六包内的加载路径 | 用标准测试向量和独立签名端交叉验签。记录三平台打包前后体积、冷启动与验签耗时。无额外系统库安装要求，Web 构建排除原生依赖 |
| P0.2 协议与客户端 | 更新[可信公钥](../../lib/update/trusted_keys.dart)、[清单模型](../../lib/update/update_manifest.dart)、[长度限制](../../lib/update/update_constants.dart)、[解析与验签](../../lib/update/update_manifest_parser.dart)、[下载检查](../../lib/update/update_checker.dart)及缓存恢复。验签接口可注入 | [客户端测试](../../test/update/)与[发布工具测试](../../tool/update/test/)共用 V2 样本，覆盖下表的字节、语义和缓存拒绝路径。禁止 V1 回退 |
| P0.3 签名与密钥 | 改造[清单入口](../../tool/update/bin/generate_manifest.dart)、[密钥工具](../../tool/update/bin/keygen.dart)及[发布工具](../../tool/update/lib/src/release.dart)，分离生成、签名与回验。在隔离账户实现第 3 节的 Worker、OIDC 校验和 D1 防重放 | 在隔离仓库用真实 GitHub OIDC 和测试密钥验证签名授权、防重放和免费额度。演练从离线备份恢复并比对公钥指纹。确认生产安装包不信任测试密钥 |
| P0.4 发布验证 | 更新发布工作流、[打包契约](../../tool/packaging/packaging_contract.dart)及双语说明。先在隔离仓库演练证明与不可变发布，再配置正式仓库的环境与 Tag 保护 | 实测手动运行不能发版，证明 Job 不能签署清单，Web 部署凭据不能修改签名服务。完成一次从旧客户端手动安装到 V2，再由 V2 验证下一版本的演练。留存九个远端摘要、来源证明、发布证明与三端验证结果 |
| P1 密钥与镜像 | 演练轮换、撤销、跨渠道重放及降级场景。为 [CI Linux 镜像](../../.github/workflows/ci-linux-image.yml)的实际推送 digest 生成证明 | 验证轮换期间跳版本路径。保留镜像工具链自检，通过评审更新使用方固定的 digest，错误来源或摘要不能进入正式打包 |
| P2 长期恢复 | 评估离线根、阈值授权、过期策略及 [SLH-DSA](https://csrc.nist.gov/pubs/fips/205/final) 备用根签名 | 在独立设计中明确根轮换、时钟异常、丢钥恢复与旧客户端兼容性，经演练后再变更信任协议 |

### 原型结果与必测场景

本地 `workerd 2026-12-01` 已通过 Web Crypto 导入临时 PKCS#8 测试密钥，对 1,365 和 4,096 字节的测试输入分别生成 4,627 字节签名。Node.js 独立验签通过，改动一个字节后均被拒绝。V2 清单上限仍为 64 KiB。该实验未验证真实 OIDC、线上 CPU 用量或三端互操作。

每次演练记录源提交、工具和依赖版本、平台、测试结果及失败原因。P0.1 任一平台未通过时，阻断发布并修复集成问题。若确需更换验签库，须单独评审并重跑同一组测试。

| 场景 | 判定标准 |
|---|---|
| 平台兼容 | Windows x64 保持 Windows 10 1607 导入基线，Linux x64 保持 glibc 2.35 基线，macOS arm64 验证原生切片。六种包均能在打包后调用验签，沿用现有体积与冷启动门禁 |
| 字节互操作 | 同一合法清单由实际签名端签署后，三个客户端均能验证。原文改变一个字节、增删换行、错公钥、截断签名、非法 Base64、超限响应与原生库加载失败均不能获得安装授权 |
| 语义与缓存 | 用测试密钥签署错误仓库、错误 Tag、重复字段、版本冲突、缺包及额外包样本，全部拒绝。篡改缓存、替换下载文件、重启后密钥禁用均不能绕过复验 |
| 签名授权 | 使用真实受保护 Tag 演练。拒绝错误签发者、受众、仓库 ID、工作流、环境、事件、Tag、过期令牌及正文替换。以获准身份提交错误字段、重复键、错误密钥标识或非六包清单也必须失败 |
| 重放与恢复 | 并发重复请求最多一次签名。同一尝试再次申请令牌、D1 不可用、签名后响应丢失均不得重复签名。重新审批的新尝试可完成发布 |
| 免费版实测 | 在 Workers Free 上重复测试冷启动、JWKS 刷新和缓存命中，覆盖真实六包清单及大小边界。记录完整请求的 CPU 用量与失败率，含令牌验证、清单校验、D1 访问和签名。无法稳定满足 10 ms CPU 限制则阻断上线并重新评审 |
| 发布链路 | 检查手动运行、外来产物、不同运行混用、错签、缺证明、草稿替换和 Tag 移动。任何一项出现都应阻断发布。对同一合法文件使用错误工作流、Tag 或提交验证时必须失败 |

## 5. 轮换、事故与回退

- **计划轮换**。先用旧密钥签发同时信任新旧公钥的过渡版本。确认主要客户端群体已升级后切换签名密钥，再发版移除旧公钥。只信任旧密钥的客户端可能因跳过过渡版本而无法更新，保留官方手动安装路径并明确通知。演练时覆盖候选窗口中混有不同代密钥的情况。
- **密钥疑似泄露**。签名账户或 Worker 部署权限失陷时按私钥可能泄露处理。立即停用签名端点、冻结发布并撤销相关凭据，核查审计记录并公告影响版本。已安装的客户端不会因服务端停用密钥而自动撤销内置信任。没有独立可信恢复路径时，经独立渠道公布新安装包与验证信息，要求手动重建信任。
- **发布前失败**。保留诊断记录，停止发布。需要重新打包时从受测产物开始重走完整签名与证明流程。不得为恢复发版而关闭验签或重新启用 Ed25519。
- **发布后失败**。停止推广问题版本，发布更高构建号和新 Tag 的修复版，保留原有证据。客户端无法安全自更新时提供手动恢复说明。签名只授权具体内容，无法单独识别镜像长期隐藏新版本的情况，后续由新鲜度策略处理。
