[English](README.md) | [简体中文](README.zh-CN.md)

<p align="center">
  <img src="img/logo_128.png" width="96" alt="SSB Runner 图标">
</p>

<h1 align="center">SSB Runner</h1>

<p align="center">SSB 比赛收听与抄收训练软件</p>

<p align="center">
  <a href="https://github.com/SSBContestRunner/ssb_runner/releases/latest"><img src="https://img.shields.io/github/v/release/SSBContestRunner/ssb_runner?label=release&color=0059BA" alt="最新版本"></a>
  <img src="https://img.shields.io/badge/platforms-Windows%20%7C%20macOS%20%7C%20Linux%20%7C%20Web-0059BA" alt="支持平台">
  <a href="https://codecov.io/gh/SSBContestRunner/ssb_runner"><img src="https://img.shields.io/codecov/c/github/SSBContestRunner/ssb_runner?color=0059BA" alt="测试覆盖率"></a>
  <a href="https://sonarcloud.io/summary/new_code?id=SSBContestRunner_ssb_runner"><img src="https://sonarcloud.io/api/project_badges/measure?project=SSBContestRunner_ssb_runner&metric=alert_status" alt="代码质量门禁"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Source--Available%20(NC--NoClaude)-blue" alt="许可证"></a>
</p>

<p align="center">
  <a href="https://app.ssbrunner.com/"><strong>在线训练</strong></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/SSBContestRunner/ssb_runner/releases/latest"><strong>下载桌面版</strong></a>
  &nbsp;·&nbsp;
  <a href="https://ssbrunner.com/">官网</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/SSBContestRunner/ssb_runner/releases">全部版本</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/SSBContestRunner/ssb_runner/issues/new">报告问题</a>
</p>

![SSB Runner 主界面](img/hero-main-zh.png)

灵感来自 [MorseRunner](https://github.com/w7sst/MorseRunner)。

## 在线训练与桌面下载

[SSB Runner v0.4.0](docs/release/0.4.0-zh.md) 新增 Web 稳定版。无论在浏览器还是桌面客户端中，你都可以用单个字母从叠呼中选台、分享成绩海报，或邀请朋友挑战同一组题目。

| 平台 | 使用方式 | 系统与设备要求 |
| --- | --- | --- |
| Web | [打开网页版](https://app.ssbrunner.com/) | 电脑或 Android 平板上的 Chrome / Edge 100+，需要支持 F1–F12 的物理键盘 |
| Windows x64 | `.exe` 安装包 / `.zip` 便携包 | Windows 10 1607（build 14393）及以上，或 Windows 11 |
| macOS（Apple Silicon） | `.dmg` | macOS 13 Ventura 及以上 |
| Linux x86_64 | `.deb` / `.AppImage` / `.zip` | glibc 2.35 及以上 |

### 在浏览器中训练

手机可以扫码保存成绩海报，但不支持训练。训练需要较大的屏幕和物理键盘。同一站点一次只能在一个标签页中运行训练程序。

浏览器按站点将训练历史保存在本机。**清除站点数据会删除该站点的训练历史。** 请定期备份。从 Nightly 切换到稳定版时，按以下步骤转移记录。

1. 在 [Nightly](https://nightly.ssbrunner.com/) 中选择 **设置 → 系统 → 备份历史**，保存备份文件。
2. 打开 [Web 稳定版](https://app.ssbrunner.com/)。如果已有训练记录，请先单独备份。**恢复操作会替换目标站点的全部历史。**
3. 选择 **设置 → 系统 → 恢复历史**，选取 Nightly 的备份文件，核对 QSO 数量后确认 **替换历史**。

### 桌面安装包

- **Windows** —— `.exe` 是单文件、按用户安装的安装包，无需管理员权限，安装到
  `%LOCALAPPDATA%\Programs\SSB_Runner`，并写入开始菜单和卸载项。`.zip` 为便携包。
  两者都内置 MSVC 运行库 DLL。
- **macOS** —— `.dmg`（`-macos-arm64.dmg`）是仅支持 Apple Silicon（M 系列芯片）
  的应用。不支持 Intel Mac；请直接使用浏览器 Web 版（桌面 Chrome / Edge 100+）。
- **Linux** —— `.deb` 可用 `apt` 安装，并自动拉取 EGL/GLES 运行库。`.AppImage`
  内含 libstdc++ 和 libgcc，但不含 glibc；挂载需要 FUSE 2（`libfuse2` /
  `fusermount`），否则请使用 `--appimage-extract-and-run` 运行。`.zip` 为便携包。

### 平台说明

- 不支持 Windows 10 1507/1511（build 10240/10586）。在 1607 上进程不感知 DPI，
  因此 125%/150% 缩放时界面会被位图拉伸；逐显示器缩放从 1703 开始支持。
- 不支持 macOS 12。Flutter 3.50 为 sqlite3、cnativeapi、flutter_soloud、
  objective_c 等原生资产固定了 macOS 13 部署目标，旧系统上的 dyld 会拒绝加载。
- macOS 桌面端仅支持 Apple Silicon（`-macos-arm64.dmg`）。Intel Mac 用户请直接
  使用浏览器 Web 版（桌面 Chrome / Edge 100+）。

### 校验下载

每个版本都会发布 `SHA256SUMS.txt`，release notes 顶部也会列出相同的 SHA-256
指纹。

- **Linux** —— 在下载目录运行 `sha256sum -c SHA256SUMS.txt`。
- **macOS** —— 在下载目录运行 `shasum -a 256 -c SHA256SUMS.txt`。
- **Windows** —— 运行 `Get-FileHash -Algorithm SHA256 <file>`（或
  `certutil -hashfile <file> SHA256`），并与 release notes 中的值比较。

指纹一致只说明文件完整，不是代码签名，不能证明是谁构建了安装包。

### 首次启动

当前发布包**未签名**：

- **Windows** —— SmartScreen 可能提示未知发布者；选择 *更多信息 → 仍要运行*。
- **macOS** —— 右键应用并选择 *打开*，或在 *系统设置 → 隐私与安全性* 中允许。

## 了解训练功能

| 主题 | 摘要 | 阅读 |
| --- | --- | --- |
| 训练形式 | 五个赛制、主叫/搜索应答/叠呼、三级难度 | [打开](docs/features/practice-formats.zh-CN.md) |
| 接收真实感 | 底噪、QRN/QSB、干扰、口音与音标 | [打开](docs/features/receiver-realism.zh-CN.md) |
| 操作台与控制 | A Console、主题、语言、F1–F12、暂停与恢复 | [打开](docs/features/console-and-controls.zh-CN.md) |
| 复盘与重放 | 练习复盘、逐条 QSO 重放、种子重放校验 | [打开](docs/features/review-and-replay.zh-CN.md) |
| 计分与适用范围 | 罚分、训练定位、已知限制 | [打开](docs/features/scoring-and-scope.zh-CN.md) |

## 故障排查

![SSB Runner 崩溃页](img/crash-page-zh.png)

如果 SSB Runner 遇到未处理错误，会打开全屏错误页。使用 **导出日志** 或
**复制诊断信息** 收集证据。构建配置了崩溃上报端点时会显示 **发送报告**。
**关闭** 返回应用。

Web 版请在刷新或关闭标签页前点击 **导出日志** 下载诊断文件。桌面版将日志写入应用数据目录下的 `log/` 文件夹。

- Windows：`%APPDATA%\com.ssbrunner\ssb_runner\log`
- macOS（发布版运行在沙盒中）：
  `~/Library/Containers/com.ssbrunner.app/Data/Library/Application Support/com.ssbrunner.app/log`
  （非沙盒调试版使用 `~/Library/Application Support/com.ssbrunner.app/log`）
- Linux：`~/.local/share/com.ssbrunner.app/log`

同样的操作也可在 **设置 → 系统 → 诊断** 中找到。请在
[GitHub 提 issue](https://github.com/SSBContestRunner/ssb_runner/issues/new)，
并附上导出的 zip 或相关日志。

## 许可证

SSB Runner 采用自定义的 **SSB Runner Source-Available Non-Commercial & No-Claude License v1.0**（[LICENSE](LICENSE)），**并非** OSI 认证开源协议。

- **非商用自编译免费**：个人、业余无线电（HAM）爱好者、非营利俱乐部及教育/科研非营利机构可免费查看、修改并自行编译用于非商用目的。
- **禁止第三方再分发与公开托管**：无论是否收费，均禁止第三方再分发预编译安装包/可执行文件，或搭建面向公众的 Web 镜像站与托管服务。
- **保留全部商业化权利**：官方商业发行（包括计划中的 Steam 发行）及商业授权权利归 `<COPYRIGHT HOLDER>` 独享。商业授权联系：`<COMMERCIAL_CONTACT>`。
- **严禁 Anthropic / Claude 使用**：依 [LICENSE](LICENSE) 第 4–5 条，禁止 Anthropic 及任何人通过 Claude 或 Claude Code（CLI、IDE 插件、API、网页、MCP 或代理）读取、分析、训练或修改本仓库任何内容。

提交 Pull Request 前请先阅读 [CONTRIBUTING.md](CONTRIBUTING.md)。

---

[功能文档](docs/features/practice-formats.zh-CN.md) · [开发](docs/development.zh-CN.md) · [贡献指南](CONTRIBUTING.md) · [设计文档](docs/design) · [发布说明](docs/release) · [许可证](LICENSE) · [官网](https://ssbrunner.com/) · [Issues](https://github.com/SSBContestRunner/ssb_runner/issues)
