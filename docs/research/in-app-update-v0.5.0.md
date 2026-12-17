# 桌面端应用内升级复核 · v0.5.0

2026-12-16，基于 `release/v0.5.0` 的 [de1f4f4](https://github.com/SSBContestRunner/ssb_runner/tree/de1f4f49bbdc3ba48d0d73b477745974bf2ef6c2)。这是对[原设计](../design/in-app-update.md)的研究补充，未改变客户端、打包或发布行为。

**建议先做发布清单，再做客户端。** 已经能从现有六个包生成一份 Dart 可验证的清单。直接沿用旧稿有三个问题：发布目录混入了质量报告，预发布后缀只在 tag 上，静默运行 Inno 后应用不会自行重启。前两项决定能否选对包，第三项决定能否安全完成升级。

**[桌面更新交互原型](../design/in-app-update-prototype.html)已通过评审。** 顶栏右侧的挑战奖杯左边预留更新区，切换状态时品牌、版本号、比赛信息和工具图标保持原位。后台只检查。发现适用版本后只显示「更新」按钮，点击立即下载。校验通过后安装仍需单独确认，macOS 和便携版仅定位文件。

更新渠道仅在「设置 → 系统」选择。默认「正式版」只接收正式发布，「预览版」还接收 alpha 版。下文的技术实现仍为建议。

## 1. 用已发布包验证假设

### 1.1 tag、版本与安装包

当前分支 [pubspec.yaml](../../pubspec.yaml) 仍为 `0.4.0+400003`，分支名不能当作当前版本。下表来自 Git tag 对应的 pubspec 与 GitHub Releases 元数据。

| Release | pubspec | GitHub prerelease | 用途 |
|---|---|---|---|
| [v0.3.0](https://github.com/SSBContestRunner/ssb_runner/releases/tag/v0.3.0) | 0.3.0+300009 | false | 本次 REST latest 的返回值 |
| [v0.4.0-alpha02](https://github.com/SSBContestRunner/ssb_runner/releases/tag/v0.4.0-alpha02) | 0.4.0+400002 | true | 同一核心版本升级起点 |
| [v0.4.0-alpha03](https://github.com/SSBContestRunner/ssb_runner/releases/tag/v0.4.0-alpha03) | 0.4.0+400003 | true | 六种分发形式的样本 |

下载 alpha03 的六个包，共 **122,982,209 字节**。逐个对照 GitHub [资产元数据](https://docs.github.com/en/rest/releases/assets)的 `size`、`digest`，以及同版本 `SHA256SUMS.txt`，六个全部吻合。只读解包和检查元数据，未在本机运行安装器。

| 文件尾缀 | 字节 | 读到的版本信息 |
|---|---:|---|
| `-windows-setup.exe` | 17,004,339 | 只验证包大小、摘要及 Range。安装后的 DisplayVersion 仍需 Windows 验证 |
| `-windows.zip` | 22,864,492 | `ssb_runner.exe` 资源中 ProductVersion 字符串为 `0.4.0+400003` |
| `-linux.AppImage` | 18,184,696 | `data/flutter_assets/version.json` 给出 `0.4.0` 和 `400003` |
| `-linux.deb` | 14,667,438 | `ssb-runner`、`amd64`、`0.4.0+400003`，包内 version.json 与 AppImage 一致 |
| `-linux.zip` | 19,645,227 | version.json 同上 |
| `-macos.dmg` | 30,616,017 | Info.plist 的 CFBundleShortVersionString 为 `0.4.0`，CFBundleVersion 为 `400003` |

另取 alpha02 的 deb 并核对 SHA256SUMS，control 的 Version 为 `0.4.0+400002`。两次打包都保留了构建号，实际路径为 `/opt/ssb_runner/ssb_runner`。仅检查 `/usr/bin/ssb-runner` 会漏判。Windows 的 `package_info_plus 10.2.2` 按 `+` 拆分 ProductVersion 字符串，不能改用数值型文件版本的末段。以上证据不代表三平台插件运行时均已验证，发布冒烟仍须记录实际读数。

### 1.2 两个容易被忽略的反例

- **打包输出中有其他文件。** alpha03 共 10 个资产。除六个包与 `SHA256SUMS.txt`，还有 `index.html`、`metrics.json`、`summary.md`，三个文件也都在校验清单内。[预检](../../.github/workflows/_preflight.yml)调用的[静态分析](../../.github/actions/run-static-analysis/action.yml)上传了 `quality-report`，而 [release.yml](../../.github/workflows/release.yml) 下载全部 artifact、合并再拍平。[校验脚本](../../.github/scripts/generate-checksums.sh)如实计算目录内文件的摘要。修复点在收集阶段，不能把“已列入校验清单”当成可安装的依据。
- **Atom 有条目，Release 可能不存在。** 本次 [Atom](https://github.com/SSBContestRunner/ssb_runner/releases.atom) 返回 10 条，首条为 alpha03。其中 `v0.3.0-alpha04` 和 `v0.3.0-alpha05` 在本地有 tag，按 tag 查询 Release 均返回 404。[GitHub latest](https://docs.github.com/en/rest/releases/releases#get-the-latest-release) 排除草稿和预发布，也不能代替两个渠道的版本比较。单取 Atom 第一条或只取 latest 都会漏掉候选。

复核方法（在空目录中使用已登录的 gh，公开资产可能随时间变化）：

```sh
repo=SSBContestRunner/ssb_runner
tag=v0.4.0-alpha03
gh api "repos/$repo/releases/tags/$tag" --jq '.assets[] | [.name,.size,.digest] | @tsv'
gh release download "$tag" -R "$repo" -p 'ssb_runner-*' -p SHA256SUMS.txt
grep '  ssb_runner-' SHA256SUMS.txt | shasum -a 256 -c -
ar p ./*.deb control.tar.zst | tar -xOf - ./control
gh api "repos/$repo/releases/latest" --jq .tag_name
curl -fsSL "https://github.com/$repo/releases.atom" | grep 'rel="alternate"'
gh api "repos/$repo/releases/tags/v0.3.0-alpha05" --jq .tag_name
```

最后一条在本次采样时预期 404。解开 control 需支持 zstd 的 tar。

## 2. 发布端应先冻结的约定

### 2.1 版本判定

1. 新 tag 建议限定为 `vX.Y.Z` 或 `vX.Y.Z-(alpha|beta|rc)NN`，沿用 `alpha03`。旧的 `alpha-02` 等只做历史展示。去掉前缀和预发布后缀后与 pubspec 的三段版本逐项相等，构建号来自 `+` 后的十进制整数，禁止从 `NN` 推导。预发布标志由 tag 生成，发布前与草稿复核。
2. 沿用仓库 `MM_NN_PP_BBB` 规则，校验 `build = ((major × 100 + minor) × 100 + patch) × 1000 + serial`，minor、patch 各至多两位，serial 取 0–999。同一核心版本每次发布必须增加 serial，包括从预发布转正式。不得复用已签发的构建号或对同一 tag 换包。P0 应保存已签发记录，重跑仅接受同一清单摘要。
3. 「正式版」只选正式发布。「预览版」取正式版和 alpha 版中最高的**已验签构建号**。两个渠道均排除 beta、rc 和未知后缀。先按渠道过滤，再比较构建号。每个渠道分别记录已验证的最高构建及清单摘要，拒绝回退或同号异包。切换渠道不降低当前安装版本。缺失、不可解析、与核心版本矛盾的本机构建号均只提供手动下载入口。
4. `AppInfo.version` 和 `buildNumber` 足以比较，不能从这两项推断用户选择的渠道。即使首装 alpha 也默认选择「正式版」，由用户显式切换渠道。

| 本机 | 渠道与候选（假设清单有效） | 结果 |
|---|---|---|
| 300009 | 正式版，300009 正式 + 400003 alpha | 已是该渠道最新 |
| 400002 | 预览版，400003 alpha | 允许下载，即使核心版本相同 |
| 400003 | 切回正式版，最高 300009 | 保留当前版本，等待更高正式版 |
| 400003 | 正式版，400004 正式（假设） | 允许下载 |
| 400003 | 同号重发或更低版本 | 禁止安装，同号异包报冲突 |
| 任意 | 只有未签名候选或发现失败 | 提示无法验证，提供发布页，不能显示已是最新 |

### 2.2 清单与签名

建议在首次发布前将原稿 §4.2 的平台分组改为扁平数组，用 `(platform, arch, kind)` 做唯一键。下方是**本地实验向量**，资产来自 alpha03，签名仅供测试。该历史 Release 没有发布签名清单。不要把测试公钥编进产品。

> **架构说明（v0.5.0 起）**：下方示例清单是基于历史 `v0.4.0-alpha03` 的实验向量，保留了当时的 `arch: "universal"` 与 `-macos.dmg` 命名。自 `v0.5.0` 起 macOS 桌面端仅支持 Apple Silicon，清单条目已变更为 `arch: "arm64"` 与 `-macos-arm64.dmg`（见 [macOS 仅支持 Apple Silicon 设计](../design/macos_apple_silicon_only_design.md)）。

```json
{
  "schemaVersion": 1,
  "keyId": "local-test",
  "repository": "SSBContestRunner/ssb_runner",
  "tag": "v0.4.0-alpha03",
  "version": "0.4.0",
  "buildNumber": 400003,
  "prerelease": true,
  "assets": [
    {"platform": "windows", "arch": "x64", "kind": "inno-installer", "name": "ssb_runner-0.4.0+400003-windows-setup.exe", "size": 17004339, "sha256": "cb659c52fb7f6fba8d23498913b12a8d1993a22e40e756a26d06511eda102643"},
    {"platform": "windows", "arch": "x64", "kind": "portable-zip", "name": "ssb_runner-0.4.0+400003-windows.zip", "size": 22864492, "sha256": "6d93ed5b65164c2785d303bf13873b0b1f0305e0b4c99fad3168540912533955"},
    {"platform": "linux", "arch": "x64", "kind": "appimage", "name": "ssb_runner-0.4.0+400003-linux.AppImage", "size": 18184696, "sha256": "f5cc38b1fadd85dca2e86daa230259a1f9ca1041eb3925d1a0735b12ce90c30a"},
    {"platform": "linux", "arch": "x64", "kind": "deb", "name": "ssb_runner-0.4.0+400003-linux.deb", "size": 14667438, "sha256": "d332f0db4703224d5b0666442d4f8836a93a4f24510e637ab39e81c0fb1a04e3"},
    {"platform": "linux", "arch": "x64", "kind": "portable-zip", "name": "ssb_runner-0.4.0+400003-linux.zip", "size": 19645227, "sha256": "a73217dbed3c2bd7bdcb265e2cc2d9962ec2a6a132720b2d3f0d9c830a65ccd2"},
    {"platform": "macos", "arch": "universal", "kind": "dmg", "name": "ssb_runner-0.4.0+400003-macos.dmg", "size": 30616017, "sha256": "f1737f322de5d31825bd1b5ff097ad78df0583de3f18ec07639cd5ee9611e7a1"}
  ]
}
```

复现实验时，将上方 JSON 保存到 `example.json`，按展示顺序用 Node 的 `JSON.stringify(JSON.parse(...))` 还原紧凑的 UTF-8 输入，无 BOM、无末尾换行。**仅为还原这份排版后的示例**。实际客户端始终验证收到的原始字节，不能解析后重新序列化再验签。

```js
const fs = require('node:fs');
const { createHash, verify } = require('node:crypto');
const assert = require('node:assert/strict');
const doc = JSON.parse(fs.readFileSync('example.json', 'utf8'));
const bytes = Buffer.from(JSON.stringify(doc));
const digest = b => createHash('sha256').update(b).digest('hex');
const key = { format: 'jwk', key: { kty: 'OKP', crv: 'Ed25519',
  x: Buffer.from('4RY4asIC/M/DD6xmRH0ZTVtGRss6Em/cazijfWw9FvQ=', 'base64').toString('base64url') } };
const sig = Buffer.from('SBe7m/YIiePK474xa8g6oomrMyife1yyhmpK2NXyJ+HLMdLEDJUDBCCdIiOli/ObqpEcrayjWuOYgIqgh/CgBg==', 'base64');
assert.equal(digest(bytes), 'd7bc62d573e246d940fa2db98ced5118462cd40bc6ab76d0f2ed1d23561cd359');
assert(verify(null, bytes, key, sig));
assert(!verify(null, Buffer.concat([bytes, Buffer.from('\n')]), key, sig));
for (const asset of doc.assets) {
  const file = fs.readFileSync(asset.name);
  assert.equal(file.length, asset.size);
  assert.equal(digest(file), asset.sha256);
}
```

上述独立复核脚本保存为 `verify.cjs`，在 §1.2 的下载目录中运行 `node verify.cjs`。原实验用 Node 26.15.0 临时生成 Ed25519 密钥并签名，Dart 3.14.2 独立项目用 `cryptography 2.9.0` 验签、`crypto 3.0.8` 流式计算六个摘要。1,325 字节清单、32 字节原始公钥、64 字节签名通过，追加 LF 或改用另一把公钥均失败。未将这些依赖加入 Flutter 项目。

**生产校验顺序**：

1. 分别限制 `update-manifest.json` 与 `.sig` 的响应大小（建议 64 KiB / 128 B）。后者为标准 Base64 编码的 [Ed25519](https://www.rfc-editor.org/rfc/rfc8032.html#section-5.1) 签名。用内置的少量有效公钥逐一验原文，再解析并核对命中的 keyId。拒绝重复 JSON 字段、未知 schema、仓库或 tag 不匹配、渠道矛盾及重复资产键。
2. 按固定表从核心版本、构建号、平台和 kind 推导完整文件名，与清单逐字比较。只接受六个约定条目、正整数大小、64 位小写十六进制摘要。下载地址与说明页由固定仓库和校验后的路径段构造，文件名中的 `+` 编码为 `%2B`。无需让清单指定任意 URL、本地路径、命令或尚不可知的正式发布时间。
3. 验签保证来源和完整性，无法单独证明“最新”。已见最高版本可以阻止部分重放，首次安装、清空缓存、撤回已签版本仍有盲区。需要强制撤回时，应先设计独立、可过期的签名渠道索引与可信时间策略，不能把删除 Release 当成撤销密钥。

### 2.3 release.yml 的最小变更顺序

| 顺序 | 建议操作 | 失败处理 |
|---|---|---|
| 1 | 保留四个 smoke 依赖。仅按确切名称下载 `ssb-runner-windows`、`ssb-runner-linux`、`ssb-runner-macos` 到独立目录 | 报告留在 Actions。合并前发现缺包、重名、链接、异常文件或版本不符即停止 |
| 2 | 从三个目录各取 2、3、1 个包到空的 staging。用同一张表生成清单和预发布标志 | 不从全目录通配符推断 kind，不为单平台手动构建签生产清单 |
| 3 | 仅受保护 tag 的独立签名步骤可读专用私钥。固定工具版本，按原文签名，使用随客户端发布的公钥回验 | 禁止把私钥传给 Flutter 构建、PR、日志或 artifact。现有 release job 未安装 Dart，若用 Dart 须显式准备独立工具环境 |
| 4 | 在六个包和清单、签名就位后运行现有 `generate-checksums.sh`。设置 `prerelease`，继续创建草稿 | 预期 SHA256SUMS 8 行，草稿 9 个资产（不计 GitHub 自动生成的源码归档）。按名称、大小与远端摘要逐项复核，缺摘要则回下载复算 |
| 5 | 人工发布前复核 tag、渠道与全部字节。变更包需重新走构建和签名流程 | 禁止直接替换已签包。可评估 [immutable releases](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases)，其预发布标志仍可修改 |

密钥由发布负责人保管并离线备份，与崩溃上报及排行榜签名完全分离。正常轮换先通过旧密钥签发同时包含新旧公钥的过渡客户端，验证覆盖后再切换签发。错过过渡版本的客户端需要可验证的过渡入口或手动安装。旧私钥泄露时停签、撤销 CI 访问并通过独立可信渠道重新分发客户端，换一个 keyId 无法保护只信旧公钥的存量安装。

## 3. 从发现到就绪

**发现。** 首选 Atom 收集固定仓库的合法 tag，合并正式版 latest 候选，失败或候选不足时用公开 Releases API 补查，排除草稿。限制条目数、请求次数和总耗时。按核心版本与预发布序号安排请求顺序，最终排序仅依据已验签的构建号。逐一尝试同一 tag 下的清单和签名，404 可继续查下一项，不能因一条孤立 tag 停止整个检查。无签名旧包只能手动下载。遇到签名错误先从官方源复核，仍失败则停止自动操作并提示校验异常。候选窗口不完整、可能更新的候选未能验证时，保留已验证的下载，不宣称最新，待复核后才开放更新操作。只在当前渠道候选已核实且比较成功时写入检查成功时间。

**下载触发条件。** 自动检查和「立即检查」只访问版本元数据、清单与签名。包大小从签名清单读取。用户点击前禁止向安装包发出任何请求，包括 HEAD 探测、Range 试读、镜像测速和断点续传。切换渠道或发现更高构建后，旧点击不能授权下载新目标。

**传输。** 本机对 alpha03 的 setup 发送 `Range: bytes=1024-2047`。curl 与 Dart HttpClient 均取得 206，Dart 跟随重定向至 `release-assets.githubusercontent.com`，返回 `Content-Range: bytes 1024-2047/17004339`，与完整文件同区间一致（curl 用 cmp，Dart 比较 SHA-256）。此样本仅证明本次链路支持 Range，未测大陆各运营商、企业代理和第三方镜像。

| 场景 | 客户端处理 |
|---|---|
| 下载中断 | 在私有缓存用清单摘要、资产键和 SHA-256 绑定 `.part`。请求 identity 编码，按实际长度续传，不长期保存临时跳转 URL |
| 206 | 按 [RFC 9110 §14.4](https://www.rfc-editor.org/rfc/rfc9110.html#section-14.4) 检查起点、终点、总长和实际收取长度。只追加连续区间，拒绝多段、越界和意外编码 |
| 续传返回 200 / 416 | 200 从零覆盖。416 先检查本地是否等长且摘要匹配，否则清理重试。换源或实体标识变化时首版从零开始 |
| 取消、空间不足、超长、摘要不符 | 关闭请求与文件句柄。用户取消后停止重试与切源，等待再次点击，越界立即终止，损坏文件删除。完整校验后同目录改名，再原子写状态 |
| 重启、切换渠道、安装前 | 重验原始签名、渠道、版本及文件摘要。缓存记录只作定位线索，不能直接执行其路径。多个实例共享互斥锁，旧任务回调不得覆盖新渠道状态 |

网络默认走 GitHub 和用户配置的代理。[Dart 环境代理](https://api.dart.dev/dart-io/HttpClient/findProxyFromEnvironment.html)与系统代理分别验收，遵守绕行列表和显式代理约束。镜像只用于传输，建议先让用户选择，不默认把请求发给社区站点。所有重定向限制 HTTPS、允许的来源和跳数，不携带认证头跨域，不记录查询参数。官网若支持同步，可优先分发同一份签名元数据。**大陆可用性仍待验证**，至少分别记录发现、清单、首字节、完整下载、断点恢复五项结果，不能用 Ping 替代。

## 4. 客户端接入与退出时序

### 4.1 适配 Riverpod 3

原稿 §6 的 Cubit 和 MultiRepositoryProvider 已退出本分支。用以下边界接入，首帧、启动和录音链路均不等待网络。

| 位置 | 职责 |
|---|---|
| [MainPage](../../lib/ui/main_page/main_page.dart) / [启动状态](../../lib/state/app/app_boot_providers.dart) | AppBootReady 后在桌面端启动应用级 Notifier，首个延时任务 30 秒。打开设置前也能检查，关闭设置不销毁任务，退出时取消定时器、请求和订阅 |
| [AppInfo](../../lib/common/app_info.dart) | 复用启动时读取的版本，单独建桌面更新渠道。Web 的 stable/nightly/local 和 Service Worker 保持原样 |
| [首页顶栏](../../lib/ui/main_page/app_topbar.dart) | 保留[品牌与比赛信息](../../lib/ui/main_page/app_topbar_leading.dart)的布局。在右侧挑战奖杯左边预留更新区。点击「更新」直接开始下载，原位显示取消、进度、重试和就绪操作。五份 ARB 同步 |
| [系统设置](../../lib/ui/main_page/settings/settings_system_panel.dart) | 仅在此处选择更新渠道（正式版 / 预览版）。另提供自动检查、立即检查、检查结果、跳过版本与发布页。使用同一 Notifier，关闭设置不影响首页提示 |
| [平台能力](../../lib/platform/capabilities.dart) | 通过条件导入隔离网络、文件、安装和系统浏览器，Web 用空实现。当前 [native 外链实现](../../lib/platform/navigation/external_link_native.dart)始终返回 false，需补桌面打开发布页能力，失败后可复制地址 |
| 持久化 | AppSettings 仅存渠道、自动检查、跳过版本等偏好。单一运行状态文件按渠道记录成功时间、失败次数和缓存引用，消除原稿两处 lastCheckAt。安装事务另存，按安装目录隔离 |

每 24 小时自动检查，失败 1 小时后重试，每天最多重试 3 次。手动检查绕过节流，与在途检查合并。关闭自动检查仅停止定时检查。跳过版本时隐藏该版本的首页提示，更高版本仍会提示。

**首页操作**（[完整状态表](../design/in-app-update.md#65-ui-与本地化)）：

1. 候选可信、适用且未被跳过时进入 `available`。顶栏持续显示「更新」按钮，不靠短时通知、设置红点或用户悬停。检查结果不会抢走呼号输入焦点。
2. 点击「更新」即锁定当前渠道、清单摘要和资产键，先切到 `downloading` 再异步连接。首字节到达前也有反馈，之后按已收字节显示进度。重复点击只启动一个任务。训练期间限制下载和校验对音频线程的影响。
3. 取消回到 `available`。重启只复核本地状态，未完成的下载等待用户再次点击。切换渠道时终止旧任务并忽略迟到回调。下载或校验失败可在首页重试。
4. 文件收齐先显示「校验中」。只有复核成功才进入 `ready`，原位显示「安装并重启」「打开安装器」「定位 DMG」或「定位 ZIP」。下载完成不自动弹窗或退出。

### 4.2 空闲与保存完成之间有时间差

[ContestManager.stopContest](../../lib/contest_run/new/contest_manager.dart) 先发出 idle，再异步调用 `_completeRun`。即使等到复盘出现，也有两条写入还需要确认：

- [persistEvents](../../lib/contest_run/new/contest_run_records.dart) 捕获事务异常并记录日志，调用方无法从正常返回判断写入成功。
- [finish](../../lib/contest_run/new/contest_run_review.dart) 发布复盘前调用 [saveSessionReview](../../lib/settings/app_settings_replay.dart)，后者没有等待偏好写入完成。

[现有退出流程](../../lib/state/app/main_app_bootstrap.dart)处理音频、计算任务和日志，[桌面退出端口](../../lib/platform/exit/exit_port_native.dart)有 5 秒兜底。不能把等待下载、安装器或数据库提交塞进这个时限。

建议顺序如下。

1. 安装确认框绑定精确目标和清单摘要。再次读取 [sessionPhaseProvider](../../lib/state/contest/contest_core_providers.dart)，running、paused、resuming 都算训练中。按原稿二次确认中断，默认取消。弹窗期间目标或训练发生变化则重新确认。
2. 锁住新开局和重复安装。若确认中断，通过正常停止流程结束训练。即使已经 idle，也等所有待保存的 runId 完成。为事件、复盘、偏好写入增加可等待且能报告失败的结果，不能只订阅下一次复盘。超时或失败时恢复操作，保留 ready，不退出、不启动安装。
3. 复核安装形态、目标路径和包摘要。原子写入安装事务，包含事务 ID、源与目标 build、安装身份、清单摘要和阶段。先确认外部 helper 已就绪，再通过现有窗口退出请求走 [MainAppLifecycle](../../lib/ui/main_app/main_app_lifecycle.dart)。helper 拉起失败则撤销事务、解除锁定。
4. helper 等待旧进程真实结束并核对本次交接授权。退出取消、超时、异常结束或其他实例仍在使用时中止。下次启动仅当同一安装身份与目标 build 一致时确认成功。旧版本未变显示日志与重试入口，其他版本需重新检查。**重启后不凭遗留标记再次执行安装**。

### 4.3 逐个平台开放安装

| 形态 | 识别、处理与放行条件 |
|---|---|
| Windows Inno | [配置](../../windows/packaging/exe/make_config.yaml)已有固定 AppId、per-user、默认 `Programs\SSB_Runner`。[模板](../../windows/packaging/exe/installer.iss)读取 HKCU 卸载项。须把登记目录与实际 exe 规范路径比对，避免安装版和便携版共存时升级错副本 |
| Windows / Linux ZIP | [应用数据根目录](../../lib/common/dirs.dart)和[数据库](../../lib/platform/database/database_bootstrap_native.dart)可能回退到 exe 同级的 db、log。首版定位已验证 ZIP 并提示解压到新目录，提醒备份。未来需有明确的包文件清单、路径检查和故障恢复验证后才能原位替换 |
| Linux deb | 用 dpkg 查询实际可执行文件归属并确认包名 `ssb-runner`。用户确认后打开系统安装器，无处理程序则定位文件，不自行提权。仅打开安装器不算成功 |
| Linux AppImage | 检查 APPIMAGE 指向实际可写文件，避免修改挂载目录。先在目标同一文件系统暂存、验包、设置执行位，保留旧文件再原子替换。失败保留手动恢复方式，不自动回滚数据库 |
| macOS | [Release 沙箱](../../macos/Runner/Release.entitlements)开启并允许出站连接，[DebugProfile](../../macos/Runner/DebugProfile.entitlements)不同。仅定位校验后的 DMG，不挂载、不退出。用真正 Release 包验证 Finder 能否选中容器内文件，失败提供导出或发布页 |
| 未知、多个信号冲突或不支持的架构 | 不猜测便携版，不修改目标目录，只显示手动下载入口 |

**Windows 重启由谁负责？** 现有模板 `CloseApplications=yes`、`RestartApplications=no`，唯一的 [Run 项](https://jrsoftware.org/inno-setup/documentation/topic_runsection.htm) 带 `skipifsilent`。原稿建议对所有 WizardSilent 自动拉起，会改变普通静默安装和[现有冒烟测试](../../.github/scripts/smoke-test-windows-installer.ps1)的行为。建议由安装目录外的专用 helper 独占重启职责，避免拼接临时命令脚本。只在通过复核、用户确认的应用内升级中调用安装器，按 [Inno 参数](https://jrsoftware.org/inno-setup/documentation/topic_setupcmdline.htm)禁用自动关停其他程序与系统重启，用独立退出码区分待重启。成功且无需重启系统时只拉起一次，非零失败码或文件占用保留日志供人工恢复。

模板 `SplitVersion` 会去掉 `+` 后的构建号，alpha02 和 alpha03 在这一层可能同属“覆盖”。helper 必须在执行前再读目标 exe 的 ProductVersion，防止下载期间另一个安装器已更新到更高 build。保留模板现有的目录清理限制。应用验签与系统代码签名各有用途，不能承诺消除 SmartScreen 或 Gatekeeper 提示。

## 5. 建议拆分与验收

| 批次 | 最小闭环 | 必测反例 |
|---|---|---|
| P0 发布端 | 从三个 artifact 产生六个合法包，生成并自验签名，校验清单、草稿资产与渠道一致 | 混入质量报告、同名覆盖、缺 Windows ZIP、错误 tag、同号换包、签名错误、手动构建接触生产密钥 |
| P1 检查与下载 | 假时钟和本地 HTTP fixture 验证两种检查都触发首页提示，点击前安装包请求为零，点击后显示进度，校验通过才显示就绪操作 | Atom 孤立 tag、正式版掉出窗口、限流、错误 206、磁盘满、取消后迟到回调、切换渠道、损坏缓存、Web 无更新请求 |
| P2 Windows 安装 | 两个测试构建 N → N+1，使用相同核心版本不同构建号。确认后只重启一次，设置、历史与回放可读 | 保存仍在进行、保存失败、用户取消、多个实例、进程卡死、普通静默安装零拉起、更新期间外部已装 N+2 |
| P3 Linux 与 macOS | Debian 12 双包升级、AppImage 替换恢复、macOS Release 定位 DMG，便携版保留备份路径 | 目标只读、跨文件系统、未知包归属、无系统安装器、沙箱拒绝、数据位于安装目录 |

P1 另做首页组件测试。在[最小内容尺寸 1108 × 772](../../lib/platform/window/window_geometry.dart)下覆盖五份本地化资源、音频告警与设置红点同时出现的情况。分别记录无更新、可下载、下载中、校验中、失败和就绪时的布局，断言品牌块、比赛信息和工具图标的边界保持不变。预置渠道偏好，不打开设置即可验证顶栏操作。仅发布更高的 alpha 时，断言「正式版」隐藏「更新」按钮，「预览版」显示按钮且点击即下载。再验证更高的正式版在两个渠道均可下载。延迟返回首字节，检查点击后立即显示「下载中」，双击不重复创建任务。取消或带部分文件重启后推进假时钟，确认检查定时器不会续传。

**本次已验证**：六个包的大小与摘要、跨语言签名及两个负例、真实 Range 内容、文中独立复核脚本。还用六个真实包、实验清单与签名运行了仓库校验脚本，得到 8 行摘要、9 个待发布文件，逐项回验通过。未创建 Release。

**上线前仍需确认**：生产签名负责人和密钥轮换演练，官网同步与镜像选择，境内网络样本，以及三个系统的真实安装或定位验收。第一版含更新器的客户端需要手动分发，第二个带签名的更高构建才可验证完整升级。建议下一个 PR 只实施 P0，先用测试密钥在隔离目录演练，不让客户端依赖未发布的清单。
