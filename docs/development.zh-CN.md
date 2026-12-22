[English](development.md) | 简体中文

[SSB Runner](../README.zh-CN.md) › 开发

# 开发

> **许可证与贡献**：本仓库采用自定义的 Source-Available 非商用且禁止 Claude 协议（[LICENSE](../LICENSE)），**并非** OSI 认证开源协议；严禁使用 Claude / Claude Code 读取、分析或修改本仓库内容。所有 Pull Request 均适用 [CONTRIBUTING.md](../CONTRIBUTING.md) 中的可商业化再授权条款。

## 环境要求

- **Flutter 3.50.3 / Dart 3.14.3**，由 `.fvmrc` 固定。
- 推荐使用 **FVM**，自动使用固定版本 SDK。
- `assets` git 子模块提供呼号表、DXCC 数据和语音素材。
- 平台工具链：
  - Windows：带 C++ 桌面工作负载的 Visual Studio；安装包需要 Inno Setup。
  - macOS：带 macOS SDK 的 Xcode。
  - Linux：GTK 3、GL/EGL 和 ALSA/PulseAudio 开发包。

## 初始化

```bash
git clone --recurse-submodules git@github.com:SSBContestRunner/ssb_runner.git
cd ssb_contest_runner
fvm install
fvm flutter pub get
```

如果克隆时没有带子模块：

```bash
git submodule update --init --recursive
```

## 分析与测试

```bash
fvm flutter analyze --fatal-infos
fvm flutter test
```

Info 级 lint 也会阻断 CI，因此 `--fatal-infos` 必须保持干净。

## 本地预检与 Git Hooks

每个克隆只需启用一次仓库 Hooks，所有 linked worktree 共享该配置：

```bash
git config core.hooksPath .githooks
```

- `pre-commit` 执行 `preflight --fast --staged`：对暂存区改动执行 Dart 格式化、分析器、受影响的 `tool/*` 子包分析、`static_checks.dart` 以及本地已安装的可选 linter；纯文档提交会直接放行。
- `pre-push` 执行 `preflight --pr`：运行完整 fast 检查（含基于基线的 Public API 与 ratchet 守卫），随后运行本地覆盖率门禁。它会为变更的测试文件生成临时覆盖率锚点，强制 `PR diff >= 95.0%` 与 `New files == 100.0%`，失败时打印精确的未覆盖行号。基线分支会从 `origin/main`、`origin/dev` 或 `origin/release/*` 自动推断，也可通过 `PREFLIGHT_BASE_REF=origin/...` 覆盖。

也可以在 `tool/ci` 目录手动运行同一套检查：

```bash
(cd tool/ci && fvm dart run bin/preflight.dart --fast)
(cd tool/ci && fvm dart run bin/preflight.dart --fast --staged)
(cd tool/ci && fvm dart run bin/preflight.dart --pr --base-ref origin/release/v0.5.0)
(cd tool/ci && fvm dart run bin/preflight.dart --pr --all-tests)
```

若 `lib/` 有改动但本次没有对应的变更测试文件，请使用 `--all-tests` 运行全量测试。本地覆盖率门禁只强制 PR diff 与新增文件两项阈值；全局、分支与目录下限依赖全量测试，仍由 CI 强制执行。

## 运行

```bash
fvm flutter run -d macos
fvm flutter run -d windows
fvm flutter run -d linux
fvm flutter run -d chrome
```

直接运行 `fvm flutter run -d chrome` 缺少 COOP/COEP 响应头与底噪 Worker，会改变音频表现（SoLoud 退化为单线程、底噪在主线程合成）。本地调试 Web 请使用对齐生产的入口：

```bash
fvm dart run tool/web/builder/bin/run_web_dev.dart            # 增量编译底噪 Worker 并注入头部
fvm dart run tool/web/builder/bin/run_web_dev.dart --rebuild  # 强制重新编译 Worker
```

Web 构建从 v0.4.0 起是正式发布目标。桌面安装包由 macOS、Windows 和 Linux runner 构建。

## 构建与打包

- **Web 静态产物**：`fvm dart run tool/web/builder/bin/build_web.dart`
- **字体**：`python3 tool/build_fonts.py`
- **语音素材转码**：在资源仓库（或 `assets` 子模块）根目录运行 `python3 tool/voice/transcode_voice.py`（见 [资源仓库](https://github.com/SSBContestRunner/ssb_runner_assets)）
- **打包契约与 dry run**：`tool/packaging/`
- **CI 工作流**：[.github/workflows/ci.yml](../.github/workflows/ci.yml)

打包 dry run 会在合并前执行 Inno Setup、`dpkg-deb`、`appimagetool` 和 `appdmg`。只有构建了对应平台，才会产出该平台的包并运行 smoke test。

## 文档地图

- `docs/design/` —— 实现设计与状态机说明。
- `docs/research/` —— 平台与打包调研。
- `docs/release/` —— 中英文发布说明。
- `docs/features/` —— 面向用户的功能文档。

赛制、计分和重放行为分别位于 `lib/contest_type/`、`lib/training/` 和 `lib/contest_run/`。

---

[← 返回 README](../README.zh-CN.md)
