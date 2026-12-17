[English](README.md) | [简体中文](README.zh-CN.md)

<p align="center">
  <img src="img/logo_128.png" width="96" alt="SSB Runner 图标">
</p>

<h1 align="center">SSB Runner</h1>

<p align="center">SSB 比赛收听与抄收训练软件</p>

<p align="center">
  <a href="https://github.com/SSBContestRunner/ssb_runner/releases/latest"><img src="https://img.shields.io/github/v/release/SSBContestRunner/ssb_runner?label=release&color=0059BA" alt="最新版本"></a>
  <img src="https://img.shields.io/badge/platforms-Windows%20%7C%20macOS%20%7C%20Linux-0059BA" alt="支持平台">
  <a href="https://codecov.io/gh/SSBContestRunner/ssb_runner"><img src="https://img.shields.io/codecov/c/github/SSBContestRunner/ssb_runner?color=0059BA" alt="测试覆盖率"></a>
  <a href="https://sonarcloud.io/summary/new_code?id=SSBContestRunner_ssb_runner"><img src="https://sonarcloud.io/api/project_badges/measure?project=SSBContestRunner_ssb_runner&metric=alert_status" alt="代码质量门禁"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-blue" alt="许可证"></a>
</p>

<p align="center">
  <a href="https://github.com/SSBContestRunner/ssb_runner/releases/latest"><strong>下载最新版本</strong></a>
  &nbsp;·&nbsp;
  <a href="https://ssbrunner.com/">官网</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/SSBContestRunner/ssb_runner/releases">全部版本</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/SSBContestRunner/ssb_runner/issues/new">报告问题</a>
</p>

![SSB Runner 主界面](img/hero-main-zh.png)

灵感来自 [MorseRunner](https://github.com/w7sst/MorseRunner)。

## 下载

桌面版现已发布。浏览器版从 **v0.4.0** 起成为正式发布目标，当前 **0.3.x** 不包含 Web 下载。

| 平台 | 可用 | 产物 | 最低要求 |
| --- | --- | --- | --- |
| Windows x64 | 是 | `.exe` 安装包 / `.zip` 便携包 | Windows 10 1607（build 14393）及以上，或 Windows 11 |
| macOS（Apple Silicon） | 是 | `.dmg` | macOS 13 Ventura 及以上 |
| Linux x86_64 | 是 | `.deb` / `.AppImage` / `.zip` | glibc 2.35 及以上 |
| Web（Chromium） | 计划中 | — | v0.4.0（桌面 Chrome/Edge 100+；不支持手机） |

### 产物说明

- **Windows** —— `.exe` 是单文件、按用户安装的安装包，无需管理员权限，安装到
  `%LOCALAPPDATA%\Programs\SSB_Runner`，并写入开始菜单和卸载项。`.zip` 为便携包。
  两者都内置 MSVC 运行库 DLL。
- **macOS** —— `.dmg`（`-macos-arm64.dmg`）是仅支持 Apple Silicon（M 系列芯片）
  的应用。不支持 Intel Mac；请直接使用浏览器 Web 版（桌面 Chrome / Edge 100+）。
- **Linux** —— `.deb` 可用 `apt` 安装，并自动拉取 EGL/GLES 运行库。`.AppImage`
  内含 libstdc++ 和 libgcc，但不含 glibc；挂载需要 FUSE 2（`libfuse2` /
  `fusermount`），否则请使用 `--appimage-extract-and-run` 运行。`.zip` 为便携包。
- **Web** —— 仅支持 Chromium 的浏览器版计划于 v0.4.0 发布，面向桌面端
  Chrome/Edge 100+ 与 Android 平板；手机端会在加载时被拦截，因为训练控制台依赖
  F1–F12 物理键盘。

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

日志写在应用数据目录下的 `log/`：

- Windows：`%APPDATA%\com.ssbrunner\ssb_runner\log`
- macOS（发布版运行在沙盒中）：
  `~/Library/Containers/com.ssbrunner.app/Data/Library/Application Support/com.ssbrunner.app/log`
  （非沙盒调试版使用 `~/Library/Application Support/com.ssbrunner.app/log`）
- Linux：`~/.local/share/com.ssbrunner.app/log`

同样的操作也可在 **设置 → 系统 → 诊断** 中找到。请在
[GitHub 提 issue](https://github.com/SSBContestRunner/ssb_runner/issues/new)，
并附上导出的 zip 或相关日志。

---

[功能文档](docs/features/practice-formats.zh-CN.md) · [开发](docs/development.zh-CN.md) · [设计文档](docs/design) · [发布说明](docs/release) · [许可证](LICENSE) · [官网](https://ssbrunner.com/) · [Issues](https://github.com/SSBContestRunner/ssb_runner/issues)
