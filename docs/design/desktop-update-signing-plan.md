# SSB Runner 桌面更新签名与发布验证实施计划

> 桌面端验签方案已确定，尚未集成。发布端选型待定。基线为 [main · 1efc338](https://github.com/SSBContestRunner/ssb_runner/tree/1efc338893f9161bec433148a512a1aae1b2ed45)，覆盖 Windows x64、Linux x64 和 macOS arm64。本文只规划桌面更新与相关发布流程，Web 部署保持独立。

**首次发布带更新器的客户端时，直接内置 ML-DSA-87 公钥。** 客户端验证更新清单的签名，再按清单中的大小和 SHA-256 校验所选安装包。发布端拟为全部九个资产生成 GitHub Artifact Attestations，通过验收后发布为 Immutable Release。

[应用内更新设计](in-app-update.md)和[桌面升级复核](../research/in-app-update-v0.5.0.md)继续定义交互、渠道、资产选择与安装行为。两份文档中的 Ed25519、Schema V1、密钥配置及签名长度约定由本计划取代。第 2 节固定协议和客户端选型。第 3 节列出待评审的发布方案，生产密钥托管和审批流程可独立决定。

## 1. 迁移边界与信任关系

[已发布的 v0.4.1](https://github.com/SSBContestRunner/ssb_runner/tree/v0.4.1) 未包含当前更新器。Ed25519 实现随后由 [PR #175](https://github.com/SSBContestRunner/ssb_runner/pull/175) 引入。首次上线前复查其间是否分发过依赖 V1 的正式版或预览版。若仍只有内部构建使用 V1，通知测试者手动安装首个 V2 版本，无需生产双签。若发现公开 V1 客户端，暂停切换，单独评审迁移路径。

| 用户或维护者要确认的事 | 依据 | 信任边界 |
|---|---|---|
| 更新是否由项目授权 | 客户端内置公钥验证 ML-DSA-87 签名 | 下载源、镜像、缓存和远端声明的算法均不能新增信任 |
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
- **9 个资产**。在上述八个文件上加校验表。先精确检查目录集合，再用 [actions/attest](https://github.com/actions/attest) 对九个文件本身生成 SLSA 构建来源证明。每个文件均应可独立验证。质量报告、日志、签名交接材料和 GitHub 按需生成的源码归档均不计入。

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

## 3. 密钥与发布流程（待定）

### 3.1 签名端选择

**离线签名和 AWS KMS 均为备选。** 首次生成生产密钥前确定托管方式、签名授权和审批流程。客户端开发与 P0.1 验收可先使用独立测试密钥和同一组 V2 样本。两种方式均须用客户端实际信任的公钥回验，禁止只用签名端自行导出的公钥自检。

| 方案 | 签名与授权 | 上线前必须验证 |
|---|---|---|
| 离线设备 | 维护者在可信设备上使用支持 ML-DSA 的 [OpenSSL 3.5 或更高版本](https://docs.openssl.org/3.5/man7/EVP_SIGNATURE-ML-DSA/)。独立核对源提交、六包名称及重算的摘要，通过后只返回签名 | 密钥加密备份、隔离保管、恢复演练和签名记录。无法恢复时停止发布 |
| AWS KMS | 使用 [ML_DSA_87 密钥](https://docs.aws.amazon.com/kms/latest/developerguide/symm-asymm-choose-key-spec.html)与 [GitHub OIDC](https://docs.github.com/en/actions/how-tos/secure-your-work/security-harden-deployments/oidc-in-aws)。角色按仓库、受保护环境及受众限制，环境仅允许审核后的发布 Tag。签名权限限定到指定密钥 | 采用 [Sign API](https://docs.aws.amazon.com/kms/latest/APIReference/API_Sign.html) 的 ML_DSA_SHAKE_256 与 RAW。发布端实测最大清单并限制为 4,096 字节，超限阻断。不得截断或临时改用其他签名模式 |

生产、演练、测试密钥分开。核对并记录公钥指纹、标识、用途、保管人和启用版本。生产公钥通过审查后随客户端编译。私钥、助记材料、备份和可导出的生产种子不得进入仓库、工作流输入、日志或构建产物。迁移完成后移除旧签名种子的读取路径。

### 3.2 拟议的发布顺序与权限

以 [Release Desktop](../../.github/workflows/release.yml) 的一次受保护 Tag 推送为主线。限制 `v*` 的创建、移动和删除，核实提交来自受审查的发布来源。现有手动打包入口仅演练，选择 Tag 也不能触发生产授权、证明或草稿创建。

| 顺序 | 负责环节 | 交付物与阻断条件 |
|---|---|---|
| 1 | 构建与冒烟测试 | 保留预检、三平台打包和四项冒烟测试。仅从同一次运行取回受测产物。校验六包白名单、版本及构建号后生成清单 |
| 2 | 签名与回验 | 冻结六包及清单，记录 Tag、完整提交、运行 ID、尝试序号、产物 ID 和清单摘要。审核后取回签名，按客户端公钥验签并重新核对六包。任何输入变化均需重新审核 |
| 3 | 来源证明 | 生成并回验八行校验表，冻结九个文件。仅该环节需要写入证明的权限，并需申请 OIDC 身份。Action 固定完整提交 SHA。任一文件缺证明或来源不符则停止 |
| 4 | 草稿 | 仅发布环节持有仓库内容写权限。校验已证明的同一组文件后创建草稿。比较远端文件名、数量、大小和摘要，缺少远端摘要则回下载重算。拒绝旧草稿残留与同名覆盖 |
| 5 | 正式发布 | 启用 Immutable Releases 后，在人工确认前再次核对 Tag 指向与草稿九件资产。发布后确认不可变状态，验证发布证明，并从公开下载地址逐件复验。保留审计记录 |

工作流默认仅授予 `contents: read`。按 Job 授予额外权限。跨运行取回材料需要 `actions: read`，生成证明需要 `attestations: write` 和 `id-token: write`，查询证明需要 `attestations: read`，上传草稿需要 `contents: write`。若使用 KMS，签名环节也需要 OIDC，独立限制其云角色，证明环节不得使用该角色。

**离线交接建议。** 原 Tag 运行在[受保护环境](https://docs.github.com/en/actions/reference/workflows-and-actions/deployments-and-environments)等待批准。单独的手动接收流程只接收公开的签名和关联标识，保存为短期 Actions 产物，无签名或发版权限。审核者确认回传记录后放行原运行。原运行按仓库、接收工作流、来源分支和关联标识查找唯一成功记录，按[运行 ID 和产物 ID 下载](https://github.com/actions/download-artifact)。回传内容一律按不可信数据处理，只读取限定长度的签名并验证原清单。超时、重复、错配或产物过期则停止。重试不得拼接不同尝试的文件。

**验证说明。** 随发布说明同步提供中英文指引。普通用户按[发布资产验证](https://docs.github.com/en/code-security/how-tos/secure-your-supply-chain/secure-your-dependencies/verify-release-integrity)核对指定版本与本地文件。维护者按[构建来源验证](https://cli.github.com/manual/gh_attestation_verify)进一步限定仓库、`.github/workflows/release.yml`、完整 Tag 引用、独立确认的提交 SHA 和 GitHub 托管 Runner。证明查询暂不可用时限定重试次数，失败不得放行。

## 4. 分阶段交付与验收

P0 的四个阶段依序验收，全部通过后才能首次正式发布。开发和演练全程使用测试密钥，生产公钥登记与实际签名由维护者按发布流程独立完成。

| 阶段 | 实施范围 | 可核验的完成条件 |
|---|---|---|
| P0.1 三端集成验收 | 按第 2.4 节集成验签包。复核固定源码和许可证，检查导出符号、原生构建缓存复用及六包内的加载路径 | 用标准测试向量和独立签名端交叉验签。记录三平台打包前后体积、冷启动与验签耗时。无额外系统库安装要求，Web 构建排除原生依赖 |
| P0.2 协议与客户端 | 更新[可信公钥](../../lib/update/trusted_keys.dart)、[清单模型](../../lib/update/update_manifest.dart)、[长度限制](../../lib/update/update_constants.dart)、[解析与验签](../../lib/update/update_manifest_parser.dart)、[下载检查](../../lib/update/update_checker.dart)及缓存恢复。验签接口可注入 | [客户端测试](../../test/update/)与[发布工具测试](../../tool/update/test/)共用 V2 样本，覆盖下表全部拒绝路径。禁止 V1 回退 |
| P0.3 签名与密钥 | 改造[清单入口](../../tool/update/bin/generate_manifest.dart)、[密钥工具](../../tool/update/bin/keygen.dart)及[发布工具](../../tool/update/lib/src/release.dart)，分离生成、签名与回验。选定并演练一种托管方式 | 归档公钥指纹核对、备份或服务恢复、错密钥拒绝、交接超时与重试记录。确认生产安装包不信任测试密钥 |
| P0.4 发布验证 | 更新发布工作流、[打包契约](../../tool/packaging/packaging_contract.dart)及双语说明。先在隔离仓库演练证明与不可变发布，再配置正式仓库的环境与 Tag 保护 | 实测手动演练不能发版。完成一次从旧客户端手动安装到 V2，再由 V2 验证下一版本的演练。留存九个远端摘要、来源证明、发布证明与三端验证结果 |
| P1 密钥与镜像 | 演练轮换、撤销、跨渠道重放及降级场景。为 [CI Linux 镜像](../../.github/workflows/ci-linux-image.yml)的实际推送 digest 生成证明 | 验证轮换期间跳版本路径。保留镜像工具链自检，通过评审更新使用方固定的 digest，错误来源或摘要不能进入正式打包 |
| P2 长期恢复 | 评估离线根、阈值授权、过期策略及 [SLH-DSA](https://csrc.nist.gov/pubs/fips/205/final) 备用根签名 | 在独立设计中明确根轮换、时钟异常、丢钥恢复与旧客户端兼容性，经演练后再变更信任协议 |

### 必测场景

每次演练记录源提交、工具和依赖版本、平台、测试结果及失败原因。P0.1 任一平台未通过时，阻断发布并修复集成问题。若确需更换验签库，须单独评审并重跑同一组测试。

| 场景 | 判定标准 |
|---|---|
| 平台兼容 | Windows x64 保持 Windows 10 1607 导入基线，Linux x64 保持 glibc 2.35 基线，macOS arm64 验证原生切片。六种包均能在打包后调用验签，沿用现有体积与冷启动门禁 |
| 字节互操作 | 同一合法清单由实际签名端签署后，三个客户端均能验证。原文改变一个字节、增删换行、错公钥、截断签名、非法 Base64、超限响应与原生库加载失败均不能获得安装授权 |
| 语义与缓存 | 用测试密钥签署错误仓库、错误 Tag、重复字段、版本冲突、缺包及额外包样本，全部拒绝。篡改缓存、替换下载文件、重启后密钥禁用均不能绕过复验 |
| 发布链路 | 检查手动运行、外来产物、不同运行混用、错签、缺证明、草稿替换和 Tag 移动。任何一项出现都应阻断发布。对同一合法文件使用错误工作流、Tag 或提交验证时必须失败 |

## 5. 轮换、事故与回退

- **计划轮换**。先用旧密钥签发同时信任新旧公钥的过渡版本。确认主要客户端群体已升级后切换签名密钥，再发版移除旧公钥。只信任旧密钥的客户端可能因跳过过渡版本而无法更新，保留官方手动安装路径并明确通知。演练时覆盖候选窗口中混有不同代密钥的情况。
- **密钥疑似泄露**。立即冻结签名与发布，撤销服务授权，核查审计记录并公告影响版本。已安装的客户端不会因服务端停用密钥而自动撤销内置信任。没有独立可信恢复路径时，经独立渠道公布新安装包与验证信息，要求手动重建信任。
- **发布前失败**。保留诊断记录，停止发布。需要重新打包时从受测产物开始重走完整签名与证明流程。不得为恢复发版而关闭验签或重新启用 Ed25519。
- **发布后失败**。停止推广问题版本，发布更高构建号和新 Tag 的修复版，保留原有证据。客户端无法安全自更新时提供手动恢复说明。签名只授权具体内容，无法单独识别镜像长期隐藏新版本的情况，后续由新鲜度策略处理。
