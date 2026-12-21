# SSB Runner 应用内更新技术方案

> **签名方案更新**。桌面更新采用 ML-DSA-87 和 Schema V2。客户端选定 `mldsa-native`、Dart Build Hooks 与 `@Native`，发布端通过 GitHub OIDC 授权 Cloudflare Workers Free 签署清单。清单格式、密钥管理和发布验证以[桌面更新签名与发布验证实施计划](desktop-update-signing-plan.md)为准。

> **2026-12-16 补充**：[v0.5.0 桌面升级复核](../research/in-app-update-v0.5.0.md)记录六个真实发布包的验证结果、可复现的签名样例和分阶段验收。复核中关于官网同步、镜像选择、Linux deb 安装和密钥保管的建议以本文[第 11 节](#11-已确定的产品与发布决策)为准。实施前请先看复核中的版本与清单约定、Riverpod 接入、训练记录保存和平台安装限制。
>
> 调研与撰写日期：2026-10-29
> 范围：Windows / macOS / Linux 桌面端
> 关联文件：`.github/workflows/ci.yml`、`windows/packaging/exe/make_config.yaml`、`macos/Runner/Release.entitlements`、`docs/research/cicd-cross-platform.md`
> 2026-12-16，[桌面更新交互原型](in-app-update-prototype.html)已通过评审。顶栏布局、更新操作和渠道选择以 [§6.5](#65-ui-与本地化) 为准。技术方案仍待评审。

---

## 0. 结论摘要（TL;DR）

1. **更新源按需求固定为 GitHub Releases**，但更新元数据不直接依赖 GitHub API：
   - 用 `releases.atom` 发现最新版本（不消耗 REST API 配额、体积小，实测约 59 KB）；
   - 每个 Release 额外上传 **签名后的 `update-manifest.json`**，客户端用内置 ML-DSA-87 公钥验签后，才信任版本号、资产名、大小和 SHA-256。
2. **更新渠道**默认为「正式版」，只接收正式发布。用户可在「设置 → 系统 → 更新渠道」选择「预览版」，同时接收正式版和 alpha 版。
3. **中国网络的关键瓶颈不是 `github.com` 网页，而是 Release 资产的下载主机**：`github.com/.../releases/download/...` 会 302 到 `release-assets.githubusercontent.com`（Azure Blob 后端），该域名在境内可达性明显弱于主站。方案因此内置**多下载源探测与失败切换**（GitHub 直连和用户选中的内置镜像），并强制校验签名与哈希，镜像只当传输通道，不建立信任。
4. **安装一律由用户触发，不做自动安装**：安装包校验通过后，首页原位显示安装或定位文件的操作。安装需要另行确认。
   - Windows（Inno Setup 安装版）：确认后静默升级并自动重启；
   - Linux AppImage：确认后替换文件并自动重启；
   - Windows / Linux 便携 ZIP：定位已校验的 ZIP，由用户解压到新目录；
   - Linux deb：确认后仅打开系统安装器；
   - macOS：**不做应用内安装**，点击后仅用 Finder 打开 DMG 所在位置（`open -R`），由用户自行安装。
5. **后台只检查，首页点按下载**。启动 30 秒后自动检查（24 小时内不重复）。发现可用更新后，首页顶栏持续显示「更新」按钮。用户点击「更新」后立即原位显示「下载中」，无需打开设置。

---

## 1. 需求拆解

| 编号 | 需求 | 说明 |
|---|---|---|
| R1 | 自动检查更新 | 启动后与长时间运行时周期性检查 |
| R2 | 手动检查更新 | 设置页按钮，随时可触发 |
| R3 | 首页提示与手动下载 | 自动和手动检查均止于提示。点击「更新」才下载，安装另行确认，macOS 仅定位 DMG |
| R4 | 更新渠道 | 正式版 / 预览版（正式版和 alpha 版） |
| R5 | 下载来源 | GitHub Releases 资产 |
| R6 | 中国大陆可用 | 不依赖单一 GitHub 域名；可切换镜像；失败可回退到下载页 |

---

## 2. 项目现状与约束

| 维度 | 现状 | 对更新的影响 |
|---|---|---|
| 应用框架 | Flutter 桌面端，FVM 固定 Flutter 3.47.5 | 用纯 Dart 实现更新器，避免引入重原生依赖 |
| 版本号 | `pubspec.yaml`：`version: 0.2.0+200006`，构建号方案 `MM_NN_PP_BBB` | 构建号单调递增，可作为版本比较主键 |
| Release 资产 | `-linux.AppImage` / `.deb` / `.zip`、`-macos.dmg`、`-windows.zip` | 下次发版需确认 `-windows-setup.exe` 已上传（v0.2.0 的 Release 中缺失） |
| Windows 安装器 | Inno Setup，per-user 安装到 `%LOCALAPPDATA%\Programs\SSB Runner`，无需 UAC；支持 `script_template` 自定义 | 用户确认后可 `/VERYSILENT` 静默安装 |
| macOS | Release 签名是 ad-hoc，**App Sandbox = true** | 沙箱禁止写 `/Applications`，因此应用内不做安装，仅定位 DMG |
| 签名/公证 | 三平台均未签名，未有 Apple Developer Program | Windows SmartScreen、macOS Gatekeeper 仍会警告首次安装 |
| CI | tag `v*` 触发三平台打包、冒烟测试、创建 draft Release | 需增加清单生成、签名、资产完整性校验 |
| 官网 | `https://ssbrunner.com`，响应头 `server: cloudflare` | 首版不向官网同步签名清单 |
| 现有网络层 | 无 `http` 直接依赖，可用 `dart:io HttpClient`；已有 `xml` 依赖 | HTTP 沿用现有网络层，清单验签由 mldsa-native 提供 |

---

## 3. GitHub Release 在中国境内的连通性调研

### 3.1 方法与重要前提

- 调研时间：**2026-10-29**。
- 本机实测（`curl`、`dig`、DNS over HTTPS）：**不能代表中国大陆网络**。本机 DNS 返回 `198.18.0.0/15` 的 fake-ip，出口 IP 为 `212.87.194.95`（Tokyo, JP），即所有请求经代理出海。因此本机数值仅用于验证“端点拓扑、重定向链、镜像 URL 是否可用”，不能作为境内速度结论。
- 境内可达性补充使用站长工具（chinaz）多节点 Ping；该结果是 ICMP，不能证明大文件吞吐，只能说明主站域名可解析、可连通。

### 3.2 下载链路拓扑（实测重定向）

对真实资产发起 HEAD：

```
https://github.com/SSBContestRunner/ssb_runner/releases/download/v0.2.0/ssb_runner-0.2.0+200006-windows.zip
  -> HTTP 302
  -> https://release-assets.githubusercontent.com/github-production-release-asset/...（带短期签名参数）
  -> HTTP 200, content-length: 30564560
```

结论：**网页/API 在 `github.com`，二进制资产最终在 `release-assets.githubusercontent.com`（Azure Blob）**。旧资料中常见的 `objects.githubusercontent.com` 是早期资产域名。用户能否更新，主要取决于资产主机而不是 `github.com`。

### 3.3 实测结果

下表中的镜像地址仅为测试样本。客户端实际提供的选项以源码中的镜像列表为准。

| 端点 | 本机结果（经东京代理） | 说明 |
|---|---|---|
| `https://github.com` | 200，TLS 0.09 s，总 0.26 s | 主站可用 |
| `https://api.github.com` | **403** `API rate limit exceeded`，出口 IP `212.87.194.95` | 未认证 API 按 IP 限 60 次/小时；共享出口会直接耗尽 |
| `https://github.com/.../releases.atom` | 200，59,262 B，0.73 s | 不消耗 API 配额，可发现版本 |
| Release 资产直链 | 302 → `release-assets...` → 200 | 资产主机与主站分离 |
| `https://gh-proxy.com/<原始资产 URL>` | 206，Range 生效，约 1.96 MB/s | 镜像可用，支持断点续传 |
| `https://ghfast.top/<原始资产 URL>` | 206，约 1.13 MB/s | 镜像可用 |
| `https://gh.llkk.cc/<原始资产 URL>` | 206，约 1.14 MB/s | 镜像可用 |
| `https://hub.gitmirror.com/<原始资产 URL>` | 连接失败 | 本次测试不可用 |

境内多节点 Ping（chinaz，2026-10-29）：

| 域名 | 境内节点结果 |
|---|---|
| `github.com` | 40+ 个电信/联通/移动节点有响应，71–148 ms，绝大多数解析到 `20.205.243.166` |
| `api.github.com` | 该次查询未取得节点数据（工具侧无返回），**不能据此判定被墙** |
| `release-assets.githubusercontent.com` | 同上，无节点数据；结合社区反馈，按“高风险、不可依赖”处理 |

### 3.4 社区与官方证据

- 阿里云开发者社区（2026-09-30）：GitHub 未在中国大陆部署服务器与 CDN，全部走跨境出口，表现为“网页时通时断、图片/Release 下载失败”。
- JetStream 博客：网页 HTML 与 Release 附件走不同域名，附件 CDN 域名在境内的可达性通常比主站更差。
- 2026 年 10 月的镜像实测文章：`ghfast.top`、`gh-proxy.com`、`gh.llkk.cc` 三种方式均可用，偶发超时重试即可。
- GitHub 官方文档：未认证 REST API 为 **60 请求/小时/IP**，超额返回 403/429。

### 3.5 调研结论与设计影响

1. **不要用 `api.github.com` 作为唯一检查入口**：共享出口 IP 很容易 403。首选 `releases.atom`，API 仅作降级。
2. **下载源选择**。默认使用 GitHub 直连。用户选择内置镜像后，探测和失败切换仅限于 GitHub 和所选镜像。
3. **镜像不可信**：第三方镜像可能限速、改写内容或下线。安全性必须由**签名清单 + SHA-256**保证，而不是由下载源保证。
4. **官网同步**。首版不向 `ssbrunner.com` 同步签名清单。后续根据中国大陆网络下的版本发现、清单获取和下载实测结果，决定是否增加官网备用源。
5. **系统代理支持是必需项**：国内大量用户通过 Clash/Surge 等系统代理上网，而 Dart `HttpClient` 默认不读取系统代理。更新器需显式支持环境变量、Windows 注册表代理、macOS `scutil --proxy`，否则“浏览器能开、应用更新失败”。

---

## 4. 总体设计

### 4.1 信任链

```
内置 ML-DSA-87 公钥（随 App 编译）
        │ 验签
        ▼
update-manifest.json  ── 版本号/构建号/渠道/资产名/大小/SHA-256
        │ 首页点击「更新」后按清单下载
        ▼
资产字节（GitHub 直链或用户选中的内置镜像）
        │ 校验大小 + SHA-256
        ▼
等待用户操作（Inno / AppImage / deb 安装，DMG / ZIP 仅定位文件）
```

- 清单与签名都作为 Release 资产上传：`update-manifest.json`、`update-manifest.json.sig`。
- 镜像只改传输路径，签名和哈希不变；任何被篡改的资产都会被拒绝。
- 没有签名清单的 Release 不提供应用内更新，只提供“打开下载页”入口。

### 4.2 清单格式（Schema V2）

字段及六包清单以[签名实施计划](desktop-update-signing-plan.md)第 2 节为准。对紧凑 UTF-8 JSON 原始字节做 ML-DSA-87 签名，`update-manifest.json.sig` 存储标准 Base64 签名。验签前不得重新序列化清单。

- 清单内的 `name` 必须匹配白名单正则，且扩展名必须与 `kind` 一致，防止路径穿越或诱导执行任意文件。
- 清单中的 `tag`、`version`、`buildNumber` 必须与当前 Release 的 tag 和 `pubspec.yaml` 一致，CI 校验后才会生成。

### 4.3 检查流程

```
自动/手动触发
  │
  ├─ 1. 拉取 releases.atom（主站直连 + 已选内置镜像，逐个超时 5 s）
  │     解析最近 N 条 entry，得到 tag 列表
  │
  ├─ 2. 按渠道筛选候选 tag
  │     stable     -> 只取无预发布后缀的 tag
  │     preview    -> 取正式版和 alpha 版，排除其他预发布类型
  │
  ├─ 3. 逐个拉取候选 tag 的 update-manifest.json（直连 + 已选内置镜像）
  │     验签、校验 schema/tag/version/buildNumber/平台
  │
  ├─ 4. 取已验签候选中最高的构建号，与本机 buildNumber 比较
  │     仅当候选构建号更大才提示；禁止降级
  │
  └─ 5. 未跳过且有适用包 → available，首页显示「更新」按钮，等待点击
```

降级路径：

1. `releases.atom` 失败 → 用 `api.github.com/repos/.../releases?per_page=20`（带 `User-Agent`、`ETag`，403 时记录并放弃）；
2. API 也失败 → 正式版尝试 `https://github.com/.../releases/latest/download/update-manifest.json`（单次请求即可）；
3. 全部失败 → 状态标记“检查失败”，UI 提供“打开下载页”，不阻塞应用。

### 4.4 更新渠道语义

| 渠道 | 候选版本 | 发现适用更新后 |
|---|---|---|
| 正式版（默认） | 仅正式发布的 `vX.Y.Z` | 顶栏显示「更新」按钮 |
| 预览版 | 正式版和 alpha 版中已验签的最高构建 | 顶栏显示「更新」按钮 |

- 切换渠道时终止原任务并重新筛选。没有更高构建时隐藏「更新」按钮，仍可选择渠道。已安装 alpha 后切回正式版也不降级。
- CI 需保证 tag 与 Release 的 `prerelease` 标志一致：tag 含 `-` 时设置 `prerelease: true`。
- 按发布约定识别 `vX.Y.Z-alphaNN`（如 `v0.4.0-alpha03`）。两个渠道均排除 beta、rc 和未知后缀，不能仅凭 `prerelease: true` 纳入预览版。

### 4.5 版本比较

- 主键：`buildNumber`（`MM_NN_PP_BBB` 单调递增），候选构建号 > 当前构建号才允许更新。
- 次键：SemVer 比较，用于构建号缺失或相等时的展示与排序。
- 当前版本从 `package_info_plus` 读取，清单构建号必须与之同源（CI 从 `pubspec.yaml` 生成）。

### 4.6 下载策略

检查阶段仅请求版本元数据、清单和签名。安装包的 HEAD、Range 探测、预取和续传都要等到用户点击「更新」或「重试」。不提供自动下载安装包的开关。以下策略只作用于用户已启动的单次下载，取消后立即停止切源与重试。

1. 生成候选 URL 列表：
   - GitHub 直链：`https://github.com/SSBContestRunner/ssb_runner/releases/download/<tag>/<asset>`
   - 用户选中镜像时，从源码内置列表查找对应的 HTTPS 前缀，拼接 GitHub 直链。未选中的镜像不参与探测、下载或重试。
2. 逐个探测：连接超时 10 s、首字节超时 15 s；响应必须为 200/206。
3. 选中后下载到 `.../update/<tag>/<asset>.part`，支持 HTTP Range 断点续传；镜像不支持 Range 时从头重下。
4. 下载中监测速度：连续 10 s 低于 50 KB/s 视为劣化，保留 `.part` 并切换下一候选。
5. 完成后校验 `size` 与 `sha256`；失败则删除文件、切换下一源、重试（最多 3 轮）。
6. 全程不上报任何隐私数据；日志仅记录资产名、源编号、耗时、字节数，不记录带签名的完整跳转 URL。

### 4.7 下载与安装时序

```
发现适用且已验签的新版本
  → 首页显示「更新」按钮，等待用户
  → 用户点击「更新」 → 原位显示「下载中」和取消操作
  → 下载结束 → 校验中 → 校验通过后进入 ready
  → Windows 安装版和 Linux AppImage 显示「安装并重启」，等待用户点击
  → 弹窗展示版本、体积、影响说明；用户确认
  → 刷新数据库/日志 → 写 pending-install 标记
  → 启动 detached 安装 helper → 应用退出
  → 安装器/helper 完成替换并拉起新版本
  → 下次启动读取 pending-install：
        版本已变化 → 清理安装包，toast “更新成功”
        版本未变化 → 提示失败并给出安装日志路径
```

- **任何平台都不会自动安装**；只有用户点击并确认后才进入安装流程。
- Linux deb 在用户确认后打开系统安装器。macOS 和便携版分别提供「定位 DMG」「定位 ZIP」，只定位文件，保持应用运行。
- 若确认安装时比赛正在进行，弹窗明确提示“安装会中断当前比赛”，默认按钮为“取消”；用户必须二次确认才能继续。
- 取消确认或关闭弹窗后保持 `ready` 状态，首页保留安装操作，可稍后再次点击。
- 退出前必须完成 `SoLoud.deinit()`、`flushLogs()`，与现有 `AppLifecycleListener.onExitRequested` 保持一致。

### 4.8 状态机

```
idle → checking → upToDate / checkFailed / available
available   → 点击「更新」 → downloading
downloading → 取消 → available
downloading → 传输完成 → verifying → 校验通过 → ready
downloading / verifying → 失败 → downloadFailed → 点击「重试」 → downloading
ready → 点击「安装并重启」并确认 → installing → exit
ready → 点击「打开安装器」并确认 → 交由系统安装器处理
ready → 取消安装确认或定位文件 → ready
```

---

## 5. 平台安装实现

### 5.1 能力矩阵

| 平台 / 安装形态 | 检测方式 | 更新资产 | 用户操作及结果 | 备注 |
|---|---|---|---|---|
| Windows Inno 安装版 | 注册表卸载项 / 安装目录 | `-windows-setup.exe` | 静默安装并自动重启 | 使用 `/VERYSILENT` |
| Windows 便携 ZIP | 非 Inno 安装 | `-windows.zip` | 定位 ZIP | 手动解压到新目录 |
| Linux AppImage | `APPIMAGE` 环境变量 | `.AppImage` | 替换文件并自动重启 | 需可写 |
| Linux 便携 ZIP | 非 dpkg/AppImage | `.zip` | 定位 ZIP | 手动解压到新目录 |
| Linux deb | `dpkg -S` 判定 | `.deb` | 打开系统安装器 | 授权由系统安装器处理 |
| macOS | 固定 | `.dmg` | **不安装，Finder 定位 DMG** | `open -R <dmg>`，用户手动安装 |

### 5.2 Windows（Inno Setup）

**安装器改造**：新增 `windows/packaging/exe/inno_setup.iss`，在 `make_config.yaml` 加 `script_template: inno_setup.iss`。关键改动：

```ini
[Setup]
; 静默升级时由 Restart Manager 处理占用文件的进程；重启交给下面的 [Run] 控制
CloseApplications=yes
RestartApplications=no
DisableStartupPrompt=yes

[Run]
; 原有交互式安装的启动项保留
Filename: "{app}\ssb_runner.exe"; Description: "{cm:LaunchProgram,SSB Runner}"; Flags: nowait postinstall skipifsilent
; 静默更新专用：安装完成后自动拉起新版本
Filename: "{app}\ssb_runner.exe"; Flags: nowait; Check: WizardSilent
```

**更新流程（在用户确认后执行）**：

1. 用户确认后，应用先把 `pending-install.json` 写入数据目录，刷新日志与数据库。
2. 用 `Process.start(..., mode: ProcessStartMode.detached)` 启动一个临时 `.cmd` helper；helper 等待当前 PID 退出后执行：
   ```
   setup.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /LOG="%TEMP%\ssb-update.log"
   ```
3. 应用立即正常退出；安装器完成后由 `[Run]` 的 `WizardSilent` 项拉起 `ssb_runner.exe`。
4. 新版本启动后读取 `pending-install.json` 校验结果，成功则删除安装包与标记。

- 安装器为 per-user、`PrivilegesRequired=lowest`，静默升级不会弹 UAC。
- 便携版点击「定位 ZIP」后选中已校验的文件，提醒用户备份数据并解压到新目录，保留原安装目录。
- v0.2.0 的 Release 资产中没有 `-windows-setup.exe`，因此清单生成时**必须校验该资产存在**；缺失则本次发布失败，避免用户确认后无法完成更新。

### 5.3 Linux

- **AppImage**：通过 `Platform.environment['APPIMAGE']` 取得当前文件路径。以下 helper 在用户确认后启动：
  ```sh
  while kill -0 "$PID" 2>/dev/null; do sleep 1; done
  mv -f "$NEW" "$TARGET"
  chmod +x "$TARGET"
  nohup "$TARGET" >/dev/null 2>&1 &
  ```
  若目标不可写，提示用户手动替换或改用 deb。
- **便携 ZIP** 与 Windows 便携版相同，仅定位已校验的文件。
- **deb**：用 `dpkg -S` 查询实际可执行文件归属并确认包名为 `ssb-runner`。用户确认后仅用 `xdg-open` 打开已校验的 deb 包，由系统安装器处理授权与安装。没有可用的安装器时定位文件。应用不调用 `pkexec` 或 `sudo`，也不提供提权安装开关。

### 5.4 macOS

**产品决定：macOS 不做应用内安装。**

技术约束：`macos/Runner/Release.entitlements` 中 `com.apple.security.app-sandbox = true`，沙箱应用不能写 `/Applications`；签名又是 ad-hoc，无法使用需要 Developer ID 的 Sparkle/XPC 方案。即使关闭沙箱，也需要迁移旧沙箱数据，成本与风险都不适合本次更新功能。

**实现方式**：

1. 首页显示「更新」按钮，用户点击「更新」后下载 `.dmg`，校验 size 与 SHA-256；
2. 校验通过后在原位显示「定位 DMG」；
3. 用户点击「定位 DMG」后，执行 `open -R <dmg 路径>`，由 Finder 选中该文件；
4. 用户自行双击 DMG、拖拽安装，应用不做挂载、复制、提权，也不退出。

- DMG 仍有效时，首页保留定位入口，直至用户安装并启动新版本。
- 不新增 `-macos.zip` 资产，不修改沙箱配置。

---

## 6. 客户端实现

### 6.1 模块划分

```
lib/update/
  update_channel.dart        // stable / preview
  update_version.dart        // SemVer + buildNumber 比较
  update_manifest.dart       // 清单模型、JSON 解析、ML-DSA-87 验签
  update_source.dart         // releases.atom 解析、候选版本选择、清单拉取
  update_downloader.dart     // 多源探测、Range 续传、SHA-256 校验
  update_installer.dart      // 抽象接口 + 平台分派
  install/windows_installer.dart
  install/linux_installer.dart
  install/macos_reveal.dart      // 仅用 Finder 定位 DMG，不安装
  update_store.dart          // lastCheckAt / skippedTag / pending-install 持久化
  update_service.dart        // 编排、定时、状态流
  update_state.dart          // sealed 状态
  trusted_keys.dart          // 内置公钥（keyId -> base64）
```

- 依赖：`xml`（已有）解析 Atom；`crypto`（已有传递依赖，提为直接依赖）做 SHA-256；通过 `@Native` 调用 `mldsa-native` 验签；HTTP 用 `dart:io HttpClient`，不引入新网络库。
- 首页顶栏和设置共用同一个 Riverpod 更新状态。UI 只订阅状态并转发用户操作，检查成功回调不能调用下载器。

### 6.2 初始化位置

- `AppBootReady` 后由桌面端 `MainPage` 启动应用级更新服务，首次检查延迟 30 秒。用户无需打开设置。
- 更新服务随应用销毁，退出时取消定时器与在途请求。顶栏重建、设置开合和窗口缩放均不启动下载。

### 6.3 设置项（`AppSettings`）

| 键 | 类型 | 默认 | 说明 |
|---|---|---|---|
| `setting_update_channel` | string | `stable` | `stable`（正式版） / `preview`（预览版） |
| `setting_update_auto_check` | bool | `true` | 自动检查 |
| `setting_update_last_check_at` | int | 0 | 毫秒时间戳 |
| `setting_update_skipped_tag` | string? | null | 跳过此版本 |
| `setting_update_mirror_id` | string? | null | 仅保存内置镜像 ID，空值表示 GitHub 直连 |

**镜像列表硬编码在客户端源码中。** 仅由 `wafer-li` 维护镜像 ID、显示名称和 HTTPS 前缀。列表变更随新版客户端发布，不支持远程下发。

检查更新和下载安装包共用这份列表。客户端只按 ID 查表，遇到未知或已移除的 ID 时恢复 GitHub 直连。忽略旧版 `setting_update_custom_mirror` 中的地址，禁止将设置值直接用作 URL。

运行态（`update/state.json`，放在应用支持目录）：

```json
{
  "lastCheckAt": 0,
  "lastError": null,
  "downloaded": {
    "tag": "v0.2.1",
    "version": "0.2.1",
    "buildNumber": 200007,
    "asset": "ssb_runner-0.2.1+200007-windows-setup.exe",
    "path": "...",
    "size": 12345678,
    "sha256": "...",
    "downloadedAt": 0
  },
  "pendingInstall": {
    "tag": "v0.2.1",
    "asset": "ssb_runner-0.2.1+200007-windows-setup.exe",
    "installerPath": "...",
    "startedAt": 0
  }
}
```

- 缓存已验签的候选清单和签名，重启后复核渠道、版本、跳过记录与适用性。即使尚未到下次检查时间，也能恢复首页「更新」按钮。
- `downloaded` 仅记录已完成的包。重验文件通过后恢复首页 `ready` 操作。只有 `.part` 时恢复待下载提示，等待用户再次点击后才续传。

### 6.4 检查调度

- 启动后 30 秒检查一次（若 `now - lastCheckAt < 24h` 则跳过）。
- 应用持续运行时每 24 小时检查一次。
- 失败后 1 小时重试，最多 3 次/天；手动检查不受限制。
- 检查失败不弹窗，设置中可查看失败原因。检查重试只涉及元数据，不能启动或恢复安装包下载。

### 6.5 UI 与本地化

用本地浏览器打开[已通过评审的原型](in-app-update-prototype.html)。原型仅展示顶栏和设置抽屉中与更新相关的区域。「原型演示」用于模拟发布情况、平台、下载状态和训练中安装，不进入正式界面。

**桌面首页是更新入口。** 在 [AppTopbar](../../lib/ui/main_page/app_topbar.dart) 右侧、挑战奖杯图标左边放置更新控件。顶栏保持 64 高，品牌、版本号和比赛信息沿用原布局。更新区右对齐，按当前语言和字号下最宽的状态预留空间。无适用版本时留空，不显示占位控件。按钮出现、消失或切换状态时，比赛信息的可用宽度和右侧工具图标的位置保持不变。

可下载时只显示带下载图标的「更新」按钮，沿用 `secondaryContainer` 的浅色填充样式。顶栏不显示渠道或额外提示文字，不抢输入焦点，不弹窗。设置红点和音频告警保持独立。

| 状态 | 首页顶栏示意 | 操作 |
|---|---|---|
| 可下载 | [↓ 更新] | 一次点击直接开始下载，无需进入详情页或再次确认下载 |
| 下载中 | [取消]　下载中 42% | 首字节到达前先显示「下载中」。按实际字节更新进度，取消按钮避开原点击位置，防止双击误取消 |
| 校验中 | 校验中… | 此时不可安装，进度达到 100% 也要等校验通过 |
| 失败 | 下载失败　[重试] | 原位提供重试，校验失败明确告知原因并清理损坏文件 |
| 已就绪 | [安装并重启] / [打开安装器] / [定位 DMG] / [定位 ZIP] | 按平台与安装形式只显示一种操作，安装另行确认 |

- 目标版本与包大小放在按钮的悬停提示、键盘焦点提示和无障碍名称中。键盘聚焦后可触发，训练输入框中的 Enter 不应误触更新。
- 仅在「设置 → 系统 → 更新渠道」使用分段控件选择渠道。默认「正式版」仅接收正式发布，「预览版」还接收 alpha 版。选中后立即更新下方说明并重新筛选候选，不触发下载。
- 「设置 → 系统 → 更新下载源」提供 GitHub 直连和内置镜像的单选列表。用户只能切换选项，不能添加、编辑或删除镜像，也没有 URL 输入框。
- 设置还可提供自动检查、立即检查、上次检查结果、跳过版本与发布页。手动检查发现更新也同步到首页。跳过仅隐藏该版本，后续更高版本重新提示。
- 五份 ARB 同步覆盖提示、进度、取消、校验、重试及平台操作。Web 更新横幅与渠道切换保持原样。

### 6.6 网络与代理

- 更新器需要支持：
  - 环境变量 `HTTPS_PROXY` / `HTTP_PROXY`（`HttpClient.findProxyFromEnvironment`）；
  - Windows 系统代理（注册表 `ProxyEnable` / `ProxyServer`，`win32_registry` 目前是传递依赖，使用时需提为直接依赖）；
  - macOS 系统代理（`scutil --proxy` 解析）；
  - 直连回退。
- 所有请求带 `User-Agent: SSB-Runner/<version>`；GitHub 要求 UA。
- 设置 `connectionTimeout`、空闲读取超时，避免代理挂起导致界面卡死。

---

## 7. CI/CD 改造

### 7.1 新增 Release 资产

每次 tag 发布额外上传：

- `update-manifest.json`
- `update-manifest.json.sig`
- `SHA256SUMS.txt`，列出六个安装包、清单和分离签名的摘要。

### 7.2 清单生成与签名

发布工具校验 Tag、`pubspec.yaml` 版本、构建号和六包集合，逐包计算大小与 SHA-256，生成并冻结 V2 清单。维护者审核后，签名 Job 使用 GitHub OIDC 令牌请求独立的 Cloudflare Worker 签署原文。CI 只接收分离签名，使用客户端内置公钥回验并再次核对六包。私钥由签名 Worker 保管，CI 无权读取私钥或部署签名服务。

### 7.3 工作流改动

- 按[签名实施计划](desktop-update-signing-plan.md)第 3 节拆分签名、来源证明和草稿上传权限。只允许受保护的 Tag 推送触发发布，手动打包仅供演练。
- 生成并回验校验表，对全部九个文件生成并验证 GitHub Artifact Attestations，再上传同一组文件到草稿。
- 发布仍需人工从 draft 点发布；**draft 不会被 `releases.atom`/`latest` 看到**，可避免半成品被客户端发现。

### 7.4 资产命名约束

- 保持 fastforge 现有命名：`ssb_runner-<version>-<platform>.<ext>`。
- 版本中的 `+` 在 URL 中必须编码为 `%2B`（实测直接使用 `%2B` 可正常 302）。
- 清单只按文件名引用，不拼接用户输入；下载 URL 用 `Uri.encodeComponent` 处理资产名。

---

## 8. 安全设计

| 风险 | 对策 |
|---|---|
| 第三方镜像篡改资产 | 清单 ML-DSA-87 验签 + 资产 SHA-256；失败立即终止 |
| 清单被镜像替换 | 公钥内置 App，签名不通过即拒绝；公钥不通过网络获取 |
| 降级攻击 | 只接受 buildNumber 更大的版本；拒绝同版本重装 |
| 路径穿越 / 任意执行 | 资产名白名单 + 扩展名与 kind 匹配；只交给预期安装器 |
| 假更新/钓鱼 Release | 仓库固定为 `SSBContestRunner/ssb_runner`，只认该仓库的 tag 与签名 |
| 私钥泄露 | 隔离签名 Worker 部署权限，离线加密备份。疑似泄露时冻结发布，按签名实施计划第 5 节恢复信任 |
| 日志泄露 | 不记录带签名的资产跳转 URL、代理认证信息、私钥 |
| 安装器被中断 | pending-install 标记 + 启动校验 + 安装日志路径提示 |
| 比赛中执行安装 | 确认弹窗提示会中断比赛，默认取消，需二次确认 |

补充：应用内验签不替代系统代码签名。SmartScreen / Gatekeeper 的实际行为需在目标系统验证，不能保证静默升级时没有系统提示。

---

## 9. 测试计划

### 9.1 单元测试

- SemVer + buildNumber 比较：正式版、alpha、跨版本、降级拒绝。
- 渠道筛选：正式版排除所有预发布。预览版仅接收正式版和 alpha，覆盖两类各自构建号更高、仅有 alpha、切回正式版不降级的场景。
- 清单解析与验签：正确签名通过；篡改一个字节失败；错误 keyId 失败；schemaVersion 不支持失败。
- SHA-256 / size 校验：截断文件、错误 hash、空文件。
- 镜像选择仅显示 GitHub 和内置选项。未选择镜像时只请求 GitHub，选择后仅允许在 GitHub 和所选镜像间切换。验证旧版自定义地址、伪造 ID 和已移除 ID 均不会触发对相应地址的请求。
- 下载时验证超时切源、206 续传和不支持 Range 时从头重下。
- 跳过版本与 24 小时节流逻辑。

### 9.2 集成测试

- 用 `dart:io HttpServer` 搭建本地假 GitHub：
  - `/releases.atom`、`/releases/download/<tag>/update-manifest.json`、资产文件；
  - 模拟 403、超时、连接重置、206 分段、错误哈希。
- 用固定 fixture 跑完整“检查 → 首页提示 → 点击更新 → 下载 → 校验 → ready”流程，不触达真实网络。
- 统计安装包端点所有请求。自动检查、手动检查、重建和重启后点击前均为 0（含 HEAD、Range）。点击后立即显示下载中，快速双击只创建一个任务。取消后定时器不得恢复下载。

### 9.3 平台验收

| 场景 | 断言 |
|---|---|
| Windows Inno 安装版升级 | 用户确认后静默安装，新版本启动、版本号变化、设置与数据库保留、旧安装目录无残留 exe |
| Windows / Linux 便携 ZIP | 校验通过后点击「定位 ZIP」，只选中文件，不退出应用或覆盖原目录 |
| Linux AppImage 升级 | 用户确认后文件替换、可执行位保留、自动重启 |
| Linux deb 升级 | 用户确认后仅打开系统安装器，无可用安装器时定位文件。确认应用不发起提权命令 |
| macOS 定位 DMG | 首页点击更新，校验通过后点击「定位 DMG」，Finder 选中文件，不执行安装 |
| 首页可见性 | 从未打开设置也能发现更新、开始下载、取消、重试及执行就绪操作。最小窗口下与音频告警、设置红点共存 |
| 顶栏布局 | 在同一窗口、语言和字号下切换无更新、可下载、下载中、校验中、失败和就绪状态，品牌、版本号、比赛信息和工具图标的边界保持不变 |
| 重启恢复 | 未下载时恢复提示，部分下载等待点击，已校验的包复核后恢复就绪操作。取消安装确认仍保留就绪操作 |
| 断网 / 镜像全挂 | 提示检查失败，提供下载页，不崩溃 |
| 磁盘不足 / 下载取消 | 明确错误提示，可恢复重试 |

### 9.4 CI

- `flutter test` 覆盖上述单元与集成测试。
- release job 增加“清单自验”步骤，签名失败即失败发布。
- Windows 冒烟测试可扩展为：安装旧版本 → 本地 fixture 发现更新 → 模拟首页点击并下载完成 → 模拟用户确认 → 静默安装 → 断言新版本；可作为 P2。

---

## 10. 实施阶段

| 阶段 | 内容 | 交付物 |
|---|---|---|
| P0 基础设施 | 清单 schema、签名工具、CI 上传清单/签名、prerelease 标志、tag 校验 | 每次 Release 带可验证清单 |
| P1 检查与下载 | 更新模块、设置项、首页提示与手动下载、确认弹窗、代理支持、镜像切换、Windows Inno 安装 | Windows 可检查/下载并确认安装 |
| P2 Linux | AppImage 替换、ZIP 定位、deb 识别与引导、helper 脚本 | Linux 可检查/下载并确认安装 |
| P3 macOS 与增强 | macOS 首页手动下载与 Finder 定位、境内网络实测、CI 升级冒烟 | macOS 可下载并定位 DMG，留存境内网络测试结果 |

> 首个带更新器的版本无法由旧版本通过应用内更新升级，用户需手动安装一次；从该版本之后才能形成闭环。

---

## 11. 已确定的产品与发布决策

- 顶栏在挑战奖杯左侧保留固定更新区。后台只检查，发现适用版本才显示「更新」，点击立即下载。
- 渠道仅在系统设置中选择。默认「正式版」，「预览版」额外接收 alpha 版。
- **安装另行确认**：校验通过后原位显示可用操作，不主动安装或退出。
- **macOS 不做应用内安装**：点击后仅用 `open -R` 打开 DMG 所在位置，由用户手动安装。
- **官网同步**。首版不向 `ssbrunner.com` 同步签名清单，后续根据境内网络实测结果决定。
- **镜像选择**。仅 `wafer-li` 维护硬编码在客户端源码中的镜像列表。用户只能选择 GitHub 直连或内置镜像，不能自行配置地址。
- **Linux deb**。用户确认后仅打开系统安装器，应用不自行提权。
- **生产签名**。`wafer-li` 负责保管生产签名密钥、离线加密备份、部署签名 Worker 和轮换密钥。详见[签名实施计划第 3.1 节](desktop-update-signing-plan.md#31-密钥与部署权限)。

---

## 12. 参考资料

- GitHub REST API 速率限制（未认证 60 次/小时/IP）：<https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api>
- GitHub 连通性排障：<https://docs.github.com/en/get-started/using-github/troubleshooting-connectivity-problems>
- 阿里云开发者社区：GitHub Release 下载慢、老中断（2026-09-30）：<https://developer.aliyun.com/article/1767403>
- JetStream：GitHub 中国访问加速指南（附件域名与主站不同）：<https://jetstream.fit/blog/github-china-access-acceleration-guide>
- GH-Proxy 文档（Release / Raw / Archive 前缀代理）：<https://gh-proxy.com/docs/github-accelerator>
- 2026 年 10 月镜像实测：<https://zachthinking.github.io/posts/github-proxy-mirror/>
- Inno Setup 命令行参数：<https://jrsoftware.org/ishelp/topic_setupcmdline.htm>
- Inno Setup `CloseApplications`：<https://jrsoftware.org/ishelp/topic_setup_closeapplications.htm>
- fastforge Windows EXE 打包与自定义模板：<https://fastforge.dev/makers/exe>
- Sparkle 沙箱说明（仅作 macOS 备选参考）：<https://sparkle-project.org/documentation/sandboxing/>
