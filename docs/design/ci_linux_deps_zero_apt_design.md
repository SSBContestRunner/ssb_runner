# CI 零运行期 APT 依赖与 Linux 预构建容器镜像技术方案

> 状态：设计已确认，待实施（2026-12-08）
> 分支：`docs/ci-zero-apt-design`（基于 `main@07b5ca8`）
> 日期：2026-12-08
> 关联 CI Run：[48078439653](https://github.com/SSBContestRunner/ssb_runner/actions/runs/48078439653)（Job `147523247325` `Web build (static)`）；同提交对照 Run：[48078439495](https://github.com/SSBContestRunner/ssb_runner/actions/runs/48078439495)（`Deploy Web (Cloudflare)`）；历史关联 Run：`46730220060`、`43034797431`、`43060885441`、`47470138995`
> 关联文档：[ci-run-43677974432-failure-analysis.md](../research/ci-run-43677974432-failure-analysis.md)、[ci-run-43702798064-failure-analysis.md](../research/ci-run-43702798064-failure-analysis.md)、[web_static_deployment_design.md](./web_static_deployment_design.md)、[development.zh-CN.md](../development.zh-CN.md)
> 适用范围：[.github/workflows/ci.yml](../../.github/workflows/ci.yml)、[.github/workflows/deploy-web.yml](../../.github/workflows/deploy-web.yml)、`.github/workflows/ci-linux-image.yml`（新增）、`.github/docker/ci-linux.Dockerfile`（新增）、[.github/scripts/install-appimagetool.sh](../../.github/scripts/install-appimagetool.sh)、`tool/web/`、[analysis_options.yaml](../../analysis_options.yaml)、[docs/development.md](../development.md)、[docs/development.zh-CN.md](../development.zh-CN.md)

---

## 0. 结论摘要

| # | 议题 | 结论 |
|---|---|---|
| 1 | 故障定性 | Run `48078439653` 中 `Web build (static)` 分配至 AWS `us-east-1` 的 `ubuntu-26.04` Runner，因 `us-east-1.ec2.archive.ubuntu.com` 出现 ~75 KB/s 慢速滴流导致 `Install Linux native dependencies`（`apt-get`）三次均未完成并触发 8 分钟超时；**深层原因是 Web Job 不该依赖 GTK3/APT**，且现行重试脚本对滴流镜像无切源逃逸能力。 |
| 2 | 第一层方案（Web 工具独立包） | 沿用 [`tool/packaging/dry_run/`](../../tool/packaging/dry_run/pubspec.yaml) 的成熟隔离模式，将 `build_web.dart` / `run_web_dev.dart` 迁入独立轻量 Dart 包 `tool/web/builder/`（仅依赖 `crypto`、`path`），彻底消除 `dart run` 对根包 Native Assets Build Hooks（`cnativeapi`）的误触发，**直接删除** `ci.yml` 与 `deploy-web.yml` 中的 `Install Linux native dependencies` 步骤。 |
| 3 | 第二层方案 B（GHCR 容器镜像） | 对真正需要 Linux 原生依赖的 `analyze`、`compile-linux`、`package-linux` 三个 Job，统一切换至预构建并托管于 `ghcr.io/ssbcontestrunner/ci-linux:22.04` 的 `ubuntu:22.04` 容器镜像，实现 **CI 运行期 0 次 `apt-get`**，同时将测试、编译、打包三环节锁定在完全一致的 Ubuntu 22.04 / glibc 2.35 基线上。 |
| 4 | 费用与权限 | `SSBContestRunner/ssb_runner` 为 Public 公开仓库，GHCR 存储与拉取带宽、Actions 与 GHCR 间推拉流量、每周定时构建镜像所消耗的标准 Linux Runner 分钟数均为 **0 美元（免费）**。组织管理员已禁用 Public package 可见性，因此镜像是 **Private** 包，改由容器 Job 通过 `permissions: packages: read` + `GITHUB_TOKEN` 认证拉取，无需额外 PAT。 |
| 5 | 预期收益 | 全仓库 5 处脆弱的 `apt-get` 重试代码块全部退役；Web 构建/部署摆脱 APT 风险并每次提速 **~3 分钟**；Linux 测试与构建摆脱宿主镜像双云波动并每次省去 20–30 秒装包时间。 |
| 6 | 本次落盘边界 | 本文档仅固化最终架构结论与详细实施方案，**不修改任何代码、工作流或配置文件**。 |

---

## 1. 故障复盘与实证数据

### 1.1 Run `48078439653` 失败概况

在提交 `07b5ca8`（`feat(web): prewarm receiver bed and sync first-launch audio (#92)`）触发的 `CI` 工作流 Run `48078439653` 中：

- **`Web build (static)`（Job ID `147523247325`）**：在 Step 6 `Install Linux native dependencies` 卡死，触发 `timeout-minutes: 8` 强杀失败，导致后续的 `Build and validate the static bundle`、`Set up Node.js`、`Validate Cloudflare Workers configs and dry-run deploys`、`Upload the deployable bundle` 全部跳过。
- **同 Run 附注**：`Compile (macos)`（Job ID `147523247253`）因 GitHub 托管 macOS arm64 Runner 队列容量不足（`The job was not acquired by Runner of type hosted even after multiple attempts`）在 15m1s 后取消，属于上游 Runner 资源供给事件，与本问题完全独立。

### 1.2 同一提交的跨云镜像对照

同一次提交 `07b5ca8` 同时触发了 `CI` 与 `Deploy Web (Cloudflare)`，三个结构完全相同的 `Install Linux native dependencies` / `Install Linux test dependencies` 步骤却因调度到的云底座不同而呈现截然不同的结果：

| Job / Run | 所在云厂商与区域 | Runner 镜像 | APT 上游镜像源 | 结果与耗时 |
|---|---|---|---|---|
| `Analyze & Test`（Run `48078439653` / `147519602028`） | Azure (`westus3`) | `ubuntu-26.04`（`20261129.15.1`） | `azure.archive.ubuntu.com` | **成功**，23 秒（`14:12:06Z`–`14:12:29Z`） |
| `Build & deploy web (nightly)`（Run `48078439495`） | Azure (`eastus2`) | `ubuntu-26.04` | `azure.archive.ubuntu.com` | **成功**，~20 秒 |
| `Web build (static)`（Run `48078439653` / `147523247325`） | **AWS (`us-east-1`)** | `ubuntu-26.04`（`20261129.15.1`） | `us-east-1.ec2.archive.ubuntu.com` | **失败**，8 分钟超时 |

### 1.3 `Web build (static)` 失败时间线与流量特征

日志显示 `apt-get install -y libgtk-3-dev libx11-dev libxi-dev` 需要 **23 个升级包 + 97 个新增包（共 120 个包，31.3 MB）**：

1. **Attempt 1（`14:16:56Z`–`14:20:02Z`）**：`apt-get update` 耗时 ~6 秒完成；`apt-get install` 逐个拉包时，单个几 KB 到几十 KB 的包耗时达 15–17 秒（TCP 未断开，持续以极低速率回传数据）。拉到 `Get:80 ... mesa-libgallium amd64 26.2.4-1ubuntu1~26.04.1 [12.4 MB]` 时撞上 `timeout 180` 强制终止，此时尚余 18.0 MB 未下载。
2. **Attempt 2（`14:20:17Z`–`14:23:18Z`）**：续传 `mesa-libgallium`（12.4 MB）即消耗约 **167 秒**（有效速率仅 **~75 KB/s**），随后拉至第 10 个剩余包 `libgles2` 时再次撞上 `timeout 180`。
3. **Attempt 3（`14:23:48Z`–`14:25:09Z`）**：继续龟爬下载剩余 5.2 MB（如 `libgles-dev` 50.6 kB 耗时 17s、`libopengl-dev` 3.4 kB 耗时 16s），于 `14:25:09Z` 触及步骤级 `timeout-minutes: 8` 被 GitHub Actions Runner 强杀。

### 1.4 隐性浪费实证：`Deploy Web` 每次空耗 ~2 分 40 秒

查看同一提交成功完成的 `Deploy Web (Cloudflare)`（Run `48078439495`）日志可见：

- `14:13:18.936Z`：执行 `dart run tool/web/build_web.dart ...`；
- `14:14:48.114Z`–`14:15:55.310Z`：Dart 工具链先在后台静默运行根包 Native Assets Build Hooks（编译 `cnativeapi`、`flutter_soloud`、`sqlite3` 等 Linux 原生库）；
- `14:15:58.372Z`：才真正打印 `> .../flutter build web --release ...` 开始构建 Web 产物。

也就是说，**即使 APT 镜像完全正常，Web 构建与部署每次也在白白编译 Web 目标永远不会链接的 Linux C++ 动态库，固定浪费约 2 分 40 秒**。

---

## 2. 三层根本原因分析

本次故障由三层结构性问题叠加触发：

### 2.1 第一层（架构根因）：Web 工具脚本挂载在根 Flutter 包下，导致 `dart run` 强制触发原生 C++ Build Hooks

1. [`tool/web/build_web.dart`](../../tool/web/build_web.dart#L27-L32) 的导入极其轻量，仅使用 Dart 标准库（`dart:convert`、`dart:io`、`dart:typed_data`）与两个纯 Dart 包（`package:crypto`、`package:path`）。
2. 但该脚本直接位于根包（[`pubspec.yaml`](../../pubspec.yaml#L54-L58)）目录树下，而根包依赖 `window_manager` / `nativeapi` / `cnativeapi`、`flutter_soloud`、`sqlite3` 等带 `hook/build.dart` 的包。
3. Dart SDK 的 `dart run` 经过 `dartdev` Native Assets 管线调度，**会在被执行脚本的 `main()` 启动前，为根包依赖树中所有带构建钩子的包执行 `hook/build.dart`**（即便目标脚本完全不 import 这些包）。
4. 在 Linux 宿主机上，`cnativeapi`（`0.6.3`）的 `hook/build.dart` 无条件执行 `pkg-config --cflags/--libs gtk+-3.0 x11 xi` 并编译完整 C++17 动态库——历史 Run `46730220060` 曾因此直接以 `Bad state: pkg-config --cflags gtk+-3.0 x11 xi failed` 报错退出，迫使 [`ci.yml`](../../.github/workflows/ci.yml#L210-L234) 与 [`deploy-web.yml`](../../.github/workflows/deploy-web.yml#L281-L297) 的 Web Job 被动引入 `Install Linux native dependencies`（`apt-get` 安装 GTK3/X11/Xi）。

### 2.2 第二层（机制根因）：现行 `apt-get` 重试脚本在“慢速滴流镜像”场景下失效

仓库在 5 处重复复制了同一段 `apt-get` 重试逻辑（[`ci.yml#L81-L98`](../../.github/workflows/ci.yml#L81-L98)、[`ci.yml#L218-L234`](../../.github/workflows/ci.yml#L218-L234)、[`ci.yml#L358-L375`](../../.github/workflows/ci.yml#L358-L375)、[`ci.yml#L592-L609`](../../.github/workflows/ci.yml#L592-L609)、[`deploy-web.yml#L282-L297`](../../.github/workflows/deploy-web.yml#L282-L297)），存在四处设计缺陷：

1. **只防断连、不防滴流**：`-o Acquire::http::Timeout=15` 仅在套接字连续 15 秒无任何字节到达时生效；面对 ~75 KB/s 慢速滴流的劣化源，APT 不会判定为超时失败，而是持续等待直至外层 `timeout 180` 砍断。
2. **重试不切源**：`for attempt in 1 2 3` 仅原地重试，始终请求 `/etc/apt/apt-mirrors.txt` 返回的同一个劣化节点（`us-east-1.ec2.archive.ubuntu.com`），没有切换备用上游的逃逸机制。
3. **下载面被非必要放大**：未传递 `--no-install-recommends` 且允许触发关联包升级，使 3 个头包扩展成 120 个包（31.3 MB），其中仅升级 `mesa-libgallium` 一项就占 **12.4 MB（近 40%）**，并额外拉取 `bzip2-doc` 等文档包。
4. **无关源与服务重启开销**：`apt-get update` 一并拉取 `packages.microsoft.com`，安装结束后还触发 `needrestart` 扫描并重启宿主机 `systemd-udevd`、`polkit` 等服务。

### 2.3 第三层（环境根因）：`ubuntu-latest` 升级至 `ubuntu-26.04` 且随机调度双云 Runner

GitHub Actions 的 `ubuntu-latest` 已滚动升级至 `ubuntu-26.04`（`resolute`），同时托管队列在 **Azure** 与 **AWS EC2** 两种基础设施间动态调度。不仅 Web Job，使用 `ubuntu-latest` 的 `Analyze & Test` 以及使用 `ubuntu-22.04` 的 `Compile (linux)` / `Package (linux)` 都暴露在运行期实时访问 Ubuntu 外部镜像的风险之下。

---

## 3. 架构选型与决策矩阵

### 3.1 第一层选型：彻底剥离 Web 工具与根包的依赖图耦合

| 候选方案 | 核心机制 | 评估与结论 |
|---|---|---|
| **方案 1A：独立轻量 Dart 工具包（采纳）** | 效仿 [`tool/packaging/dry_run/`](../../tool/packaging/dry_run/pubspec.yaml)，新建独立包 `tool/web/builder/`，仅声明 `crypto`、`path`（`flutter_lints` 为 dev 依赖），彻底不含任何 Native Hook 依赖。 | **采纳**。从 Dart 依赖图根源上斩断 Native Assets Hook 触发链，对未来任何 Dart/Flutter SDK 版本升级永久免疫；同时消除本地开发与 CI 的 ~2m40s 无效编译，Web Job 可彻底删除 `apt-get`。 |
| **方案 1B：将 `dart run` 改为 `dart <file>`（不采纳）** | 利用当前 Dart 3.14.2 VM 直接执行 `.dart` 文件不走 `dartdev` hooks 管线的特性绕过构建钩子（类似 `ci.yml` 中 `dart tool/packaging/validate_packaging.dart`）。 | **不采纳**。Dart SDK 上游（`dart-lang/sdk#61964` / `#61996`）将 `dart` 与 `dart run` 在 Build Hooks 上的行为差异视为待统一缺陷，未来 SDK 升级后随时可能失效；且本地文档与开发者习惯仍可能使用 `dart run`，维护隐性假设成本高。 |

### 3.2 第二层选型：彻底消除 Linux 测试/编译/打包 Job 的运行期 APT 依赖

| 候选方案 | 核心机制 | 评估与结论 |
|---|---|---|
| **方案 2A：统一运行时切源安装脚本** | 抽离 `.github/scripts/install-linux-deps.sh`，遇超时按次覆写镜像源（`mirrors.edge.kernel.org` / `archive.ubuntu.com`）并启用 `--no-install-recommends`。 | 可解决单源滴流，但每个 Linux Job 每次运行仍强依赖外部 Ubuntu APT 镜像可达性与仓库状态，属于“增强兜底”而非“彻底根治”。 |
| **方案 2B：GHCR 预构建 `ubuntu:22.04` 容器镜像（采纳）** | 维护 `.github/docker/ci-linux.Dockerfile` 并每周通过 GitHub Actions 构建推送至 `ghcr.io/ssbcontestrunner/ci-linux:22.04`；`analyze`、`compile-linux`、`package-linux` 直接通过 `container:` 运行在该镜像中。 | **采纳**。CI 运行期 **0 次 `apt-get`**、0% 外部 Ubuntu 镜像波动风险；测试、编译、打包三环节统一到同一套 Ubuntu 22.04 / glibc 2.35 工具链；每个 Job 再省 20–30 秒。 |
| **反面排除：`actions/cache` 缓存 `.deb`（不采纳）** | 使用 `awalsh128/cache-apt-pkgs-action` 缓存 `.deb` 包。 | 历史 Run `43060885441` 已证伪：冷缓存仍需访问问题源，且上游 Action 曾在未下载任何包时错误返回成功导致静默失败（见 `ci.yml#L78-L80` 注释）。 |

### 3.3 成本与配额确认（方案 2B）

已确认 `SSBContestRunner/ssb_runner` 仓库为 **`PUBLIC`（公开仓库）**，但组织管理员已禁用 Public/Internal package 可见性，因此 `ci-linux` 保持 **Private**：

- **GHCR 存储与拉取带宽**：仓库为 Public，GitHub Packages 的存储与流量按 Public 仓库政策免费；镜像可见性为 Private，不依赖 Public package 开关。
- **GitHub Actions 内网传输**：Actions Runner 使用 `GITHUB_TOKEN` 推拉 GHCR 镜像不计入带宽配额；容器 Job 声明 `permissions: packages: read` 并在 `container.credentials` 中使用 `${{ secrets.GITHUB_TOKEN }}` 完成私有镜像拉取。
- **镜像构建耗时**：公开仓库使用标准 `ubuntu-latest` / `ubuntu-24.04` Runner 的 Actions 分钟数免费（每周定时重建耗时约 1–2 分钟）。

---

## 4. 第一层详细设计：独立 Web 构建工具包（`tool/web/builder/`）

### 4.1 目标目录结构

```text
tool/web/
├── noise_bed_worker_entry.dart   # 必须留在根包作用域（导入 package:ssb_runner/... 与 package:web/web.dart）
└── builder/                      # 新增：独立纯 Dart 工具包（零 Native Assets Hooks）
    ├── pubspec.yaml              # name: ssb_web_builder; dependencies: crypto, path; dev: flutter_lints
    ├── analysis_options.yaml     # include: package:flutter_lints/flutter.yaml
    └── bin/
        ├── build_web.dart        # 由原 tool/web/build_web.dart 迁移并适配仓库根路径定位
        └── run_web_dev.dart      # 由原 tool/web/run_web_dev.dart 迁移，保持本地开发入口一致
```

> **关于原路径的过渡兼容**：迁移后直接将 [`docs/development.md`](../development.md#L56-L65)、[`docs/development.zh-CN.md`](../development.zh-CN.md#L53-L61) 与相关设计文档引用切换到 `tool/web/builder`（或在原 `tool/web/` 下不保留重复脚本以免两份漂移）。实施前需全仓 grep `build_web.dart` / `run_web_dev.dart`（已知引用分布于 `.github/workflows/ci.yml`、`.github/workflows/deploy-web.yml`、`tool/web/`、`docs/development*.md` 与多份 `docs/design/` 文档）。

### 4.2 独立包 `pubspec.yaml` 与静态分析隔离

1. **`tool/web/builder/pubspec.yaml`**：
   - `environment: sdk: ^3.14.0`（与根 [`pubspec.yaml`](../../pubspec.yaml#L22) 对齐，不引入 Flutter SDK 依赖）；
   - `dependencies` 仅包含 `crypto: ^3.0.6`、`path: ^1.9.1`（精确对应 [`build_web.dart`](../../tool/web/build_web.dart#L31-L32) 与 [`run_web_dev.dart`](../../tool/web/run_web_dev.dart#L25) 实际使用的第三方库）；
   - `dev_dependencies` 包含 `flutter_lints: ^6.0.0`，通过 `tool/web/builder/analysis_options.yaml` 保持与主项目相同的 `--fatal-infos` lint 基线（完全复刻 [`tool/packaging/dry_run/`](../../tool/packaging/dry_run/pubspec.yaml) 模式）。
2. **根 [`analysis_options.yaml`](../../analysis_options.yaml#L19-L21)**：
   - 在 `analyzer.exclude` 中新增 `- tool/web/builder/**`（紧邻现有的 `- tool/packaging/dry_run/**` 排除规则），避免根 `flutter analyze` 因独立包未共用 `.dart_tool/package_config.json` 而报错。
   - 在 `ci.yml` 的 `web-build`（或 `packaging-contract` 同级门禁）与 `deploy-web.yml` 的 `deploy-web` 中，增加独立包校验步骤：
     ```bash
     working-directory: tool/web/builder
     dart pub get
     dart analyze --fatal-infos
     ```

### 4.3 关键路径与 Worker 编译隔离机制

[`tool/web/noise_bed_worker_entry.dart`](../../tool/web/noise_bed_worker_entry.dart#L17-L19) 导入了 `package:ssb_runner/audio/pcm_level.dart`、`package:ssb_runner/audio/ssb_baseband_sim.dart` 与 `package:web/web.dart`，**绝对不能放进 `tool/web/builder/` 目录树内**（否则 Dart 会按就近 `pubspec.yaml` 查找包配置，导致找不到 `package:ssb_runner` 和 `package:web`）。

`tool/web/builder/bin/build_web.dart` 与 `run_web_dev.dart` 从子包目录运行时，必须显式处理工作目录与包解析边界：

1. **仓库根目录定位**：新增 `_resolveRepoRoot()`（支持 `--repo-root=<path>` 显式参数，默认从 `Directory.current` 向上查找同时存在 `pubspec.yaml`（`name: ssb_runner`）与 `web/index.html` 的目录，兼容“从仓库根目录执行 `dart run tool/web/builder/bin/build_web.dart`”与“在 `tool/web/builder/` 内执行 `dart run bin/build_web.dart`”两种调用习惯）。
2. **所有进程调用与文件 IO 锚定仓库根目录**：
   - 读写 `web/`、`.dart_tool/ssb/`、`build/web`、`.fvm/flutter_sdk` 均基于 `repoRoot` 解析，不隐式依赖进程启动时的 `cwd`。
   - 调用 `dart compile js ... tool/web/noise_bed_worker_entry.dart` 时，**显式传 `workingDirectory: repoRoot` 且传入 `--packages=${p.join(repoRoot, '.dart_tool', 'package_config.json')}`**，确保编译目标使用主应用的包依赖图；`dart compile js` 目标为 JavaScript，不会触发任何原生 C++ Build Hooks。
   - 调用 `flutter build web` 时同样传入 `workingDirectory: repoRoot`。
   - **前提顺序**：调用 `build_web.dart` 前仍需确保根仓库已执行过 `flutter pub get`（CI 中既有 `Install dependencies` 步骤已在前置位置满足该条件）。

### 4.4 Web 工作流瘦身与顺带清理项

1. **[`.github/workflows/ci.yml`](../../.github/workflows/ci.yml#L207-L241)（`web-build` Job）**：
   - 保留 `flutter pub get`（供 `flutter build web` 与 `noise_bed_worker_entry.dart` 使用）。
   - **彻底删除** Step `Install Linux native dependencies`（原 L210–L234）。
   - 修改 `Build and validate the static bundle` 为在 `tool/web/builder` 安装并校验后执行构建：
     ```yaml
     - name: Analyze and run web builder
       run: |
         dart pub --directory=tool/web/builder get
         dart analyze --fatal-infos tool/web/builder
         dart run tool/web/builder/bin/build_web.dart --output=build/web --base-href=/
     ```
     （注：具体 CLI 用 `working-directory` 或 `--directory` 按 Dart 3.14.2 实测最稳妥写法——以 `working-directory: tool/web/builder` 执行 `dart pub get && dart analyze --fatal-infos && dart run bin/build_web.dart ...` 可绝对保证 `dart run` 解析子包的 `.dart_tool/package_config.json`，完全不碰根包的 `.dart_tool/`。）
2. **[`.github/workflows/deploy-web.yml`](../../.github/workflows/deploy-web.yml#L275-L322)（`deploy-web` Job）**：
   - **彻底删除** Step `Install Linux native dependencies`（原 L281–L297）。
   - 同样改用 `tool/web/builder` 的 `dart pub get` + `dart analyze --fatal-infos` + `dart run bin/build_web.dart "${args[@]}"`。
3. **同源冗余 Hook 备忘（P1 可选）**：
   - 当前 [`ci.yml`](../../.github/workflows/ci.yml#L322)（`compile-windows`）与 [`ci.yml`](../../.github/workflows/ci.yml#L767)（`package-windows`）中的 `dart run tool/check_windows_imports.dart ...` 同样直接挂在根包下用 `dart run` 执行，在 Run `47470138995` 中空耗了约 1 分 41 秒跑 Hook；后续可按同一模式迁入轻量纯 Dart 工具包或直接 `dart tool/check_windows_imports.dart`。

---

## 5. 第二层方案 B 详细设计：GHCR 预构建 `ubuntu:22.04` CI 容器镜像

### 5.1 Job 容器化覆盖矩阵

并不是所有 Linux Job 都应该或能够放进容器执行。按职责与技术约束划分如下：

| Job（[`ci.yml`](../../.github/workflows/ci.yml)） | 是否使用 GHCR 容器 | 运行环境 | 决策依据 |
|---|---|---|---|
| `analyze`（Analyze & Test） | **是** | `ubuntu-latest` + `container: ghcr.io/ssbcontestrunner/ci-linux:22.04` | `flutter test` 会触发 `cnativeapi` 的 Linux build hook，需要 `pkg-config` + `gtk+-3.0`/`x11`/`xi`；放入 22.04 容器可彻底免除 `apt-get`，且让单元测试环境与发布基线完全一致。 |
| `compile-linux`（Compile (linux)） | **是** | `ubuntu-22.04`（或 `ubuntu-latest`）+ `container: ghcr.io/ssbcontestrunner/ci-linux:22.04` | 需要完整 Linux C++ / GTK3 / Ninja 编译工具链，同时必须链接 Ubuntu 22.04 的 `glibc 2.35` / `libstdc++`（`GLIBCXX_3.4.30`）；容器内原生提供 22.04 系统库，不再受宿主云镜像波动影响。 |
| `package-linux`（Package (linux)） | **是** | `ubuntu-22.04`（或 `ubuntu-latest`）+ `container: ghcr.io/ssbcontestrunner/ci-linux:22.04` | 与 `compile-linux` 相同，且通过 `APPIMAGE_EXTRACT_AND_RUN=1` 在无 FUSE 的容器内运行 `appimagetool`。 |
| `web-build` / `deploy-web` | 否 | 宿主机 `ubuntu-latest` | 第一层实施后已零 APT 依赖，无需额外拉取容器镜像。 |
| `setup` / `packaging-contract` / `release` | 否 | 宿主机 `ubuntu-latest` | 仅跑 bash、纯 Dart 脚本（`dart tool/packaging/...`）与文件归档，无任何 APT 调用，秒级完成。 |
| `validate-packaging-linux` | 否 | 宿主机 `ubuntu-22.04` | 仅下载预校验的 `appimagetool` 并执行 `dpkg-deb`（宿主已预装），零 APT 调用。 |
| `smoke-test-debian` | **否（禁止进容器）** | 宿主机 `ubuntu-latest` | [`.github/scripts/smoke-test-debian.sh`](../../.github/scripts/smoke-test-debian.sh) 需要在宿主机上执行 `docker run debian:12` 启动纯净 Debian 12 容器做安装与 Xvfb 冒烟测试，工作在标准 GitHub Runner 宿主机 Docker daemon 上最稳定，无 APT 操作。 |

> **关于宿主 Runner 标签选择**：使用 `container:` 后，编译器与动态链接目标均由容器内根文件系统（`ubuntu:22.04`，glibc 2.35）决定，不再依赖宿主机的 OS 版本；`compile-linux` 与 `package-linux` 仍可保留 `runs-on: ubuntu-22.04` 或统一使用资源最充足的 `ubuntu-latest` 宿主以减少排队。

### 5.2 镜像规格与 `.github/docker/ci-linux.Dockerfile` 设计

官方 `ubuntu:22.04` 基础镜像极度精简，缺少 GitHub 托管 VM 默认预装的多项底层命令行工具。Dockerfile 需一次性补齐三类依赖：

1. **基础镜像**：`FROM ubuntu:22.04`（锁定 Ubuntu 22.04 LTS / glibc 2.35 / `GLIBCXX_3.4.30` 发行底线，满足 [`ci.yml#L119-L123`](../../.github/workflows/ci.yml#L119-L123) 与 `smoke-test-debian.sh` 的符号校验契约）。
2. **GitHub Actions Runner & Flutter SDK 运行前置**：
   - `ca-certificates`、`curl`、`git`、`unzip`、`xz-utils`、`zip`、`tar`、`gzip`（支撑 `actions/checkout@v7`、`subosito/flutter-action@v2`、`actions/cache@v5` 解压缓存与克隆 `assets` 子模块）。
3. **Linux 原生编译与打包工具链**：
   - `clang`、`cmake`、`ninja-build`、`pkg-config`、`build-essential`、`libstdc++-12-dev`
   - `libgtk-3-dev`、`libx11-dev`、`libxi-dev`、`liblzma-dev`
   - `dpkg-dev`、`fakeroot`、`desktop-file-utils`、`patchelf`、`file`（供 `fastforge` / `flutter_app_packager` 的 `deb`、`appimage`、`zip` maker 调用）
4. **刻意排除的组件（降低镜像体积并消除历史坑点）**：
   - **不安装 JDK**：托管 VM 上因预装了 JDK，导致 `appimagetool` / `flutter_app_packager` 曾扫描 Android 专用 `libdartjni.so` 并将 ~24 MB 的宿主机 `libjvm.so` 错误打进 AppImage（见 [`.github/scripts/trim-appimage-libjvm.sh`](../../.github/scripts/trim-appimage-libjvm.sh#L5-L10)）。干净的容器内无 JDK，`libjvm.so` 问题从源头消失，同时 `trim-appimage-libjvm.sh` L52–L56 已内置 `if [[ ! -f "$appdir/usr/lib/libjvm.so" ]]; then return 0; fi` 的幂等逻辑，可无缝兼容。
   - **不安装 `libfuse2`**：Docker 容器默认没有 `/dev/fuse` 设备，装了也无法挂载 FUSE；配合 `APPIMAGE_EXTRACT_AND_RUN=1` 即可直接执行 `appimagetool`。
5. **Dockerfile 构建规范**：
   - 设置 `ENV DEBIAN_FRONTEND=noninteractive`。
   - 所有 `apt-get install` 均带 `--no-install-recommends`，并在同一 `RUN` 层末尾执行 `rm -rf /var/lib/apt/lists/*`，控制镜像压缩体积。

### 5.3 必须遵守的 4 项工程细节与契约兼容点

#### 细节 1：兼容 L0 打包契约（`install-appimagetool.sh`）
- [`tool/packaging/packaging_contract.dart`](../../tool/packaging/packaging_contract.dart#L499-L505) 明确强制检查：
  - `ci.yml` 源码必须包含对 `.github/scripts/install-appimagetool.sh` 的调用（防止 `package-linux` 与 `validate-packaging-linux` 的 SHA-256 固定版本发生漂移）。
- 因此：**不在 Dockerfile 中把 `appimagetool` 写死并删除 CI 中的脚本调用**，而是保留 `package-linux` 中的 `run: bash .github/scripts/install-appimagetool.sh`（脚本仅下载 ~1 MB 单文件并做 SHA-256 校验，耗时 <1 秒，且走 GitHub Releases 而非 Ubuntu APT）。
- **必须修改的一处兼容性**：[`.github/scripts/install-appimagetool.sh`](../../.github/scripts/install-appimagetool.sh#L25) 末行当前为 `sudo mv appimagetool /usr/local/bin/appimagetool`。极简 `ubuntu:22.04` 容器默认以 `root` 运行且不含 `sudo`，需将其改为 root 兼容写法：
  ```bash
  if [[ "$(id -u)" -eq 0 ]]; then
    mv appimagetool /usr/local/bin/appimagetool
  else
    sudo mv appimagetool /usr/local/bin/appimagetool
  fi
  ```
  （同时保留宿主机 `validate-packaging-linux` 在非 root 用户下的原有行为。）

#### 细节 2：容器内无 FUSE 运行 `appimagetool`
- `package-linux` 的 `Build & package` 与 `Trim libjvm.so copied into the AppImage` 两个步骤需注入环境变量：
  ```yaml
  env:
    APPIMAGE_EXTRACT_AND_RUN: '1'
  ```
- 该做法已在 [`ci.yml#L506-L508`](../../.github/workflows/ci.yml#L506-L508) 的 `validate-packaging-linux` 中长期验证可行。`fastforge` 调用 `appimagetool` 以及 `trim-appimage-libjvm.sh` 内部调用 `appimagetool` 都会自动走自解压模式，不依赖宿主机 `/dev/fuse`。

#### 细节 3：容器用户权限与 GitHub Actions 工具链兼容
- 保持容器默认 `root` 用户运行（不切换非特权 UID），可避免 GitHub Runner 宿主机挂载的工作区 `/__w/ssb_runner` 与工具缓存 `/__t`（`RUNNER_TOOL_CACHE`）发生权限拒绝；同时注意检查 `git config --global --add safe.directory` 与 `git config --global url.https://github.com/.insteadOf git@github.com:` 在容器内均写入容器的 `~/.gitconfig`（即 `/root/.gitconfig`），与 `actions/checkout@v7` 和 `subosito/flutter-action@v2`（要求 `curl`、`xz`、`unzip`、`git` 均已在镜像内就绪）协同工作。
- `actions/cache@v5` 与 `subosito/flutter-action@v2` 的 `cache: true` 依赖标准容器内的 `tar` / `zstd`（或内置 `@actions/tool-cache`）；在镜像构建工作流（§5.4）中通过内置冒烟验证确保工具链完整。

#### 细节 4：镜像构建与定时刷新工作流（`.github/workflows/ci-linux-image.yml`）
- **镜像命名**：`ghcr.io/ssbcontestrunner/ci-linux:22.04`（并同时打上 `sha-<short>` 不可变标签，便于问题回溯）。
- **触发条件**：
  - `push` 到 `main`（`paths` 限定 `.github/docker/ci-linux.Dockerfile` 与 `.github/workflows/ci-linux-image.yml`）；
  - `schedule`（如每周一凌晨定时重建一次，自动吸收 Ubuntu 22.04 LTS 安全补丁）；
  - `workflow_dispatch`（支持手工随时触发重建）。
- **权限**：最小权限 `contents: read` + `packages: write`（直接复用内置 `GITHUB_TOKEN` 登录 `ghcr.io`，无需配置额外 PAT 或付费 Secret）。
- **推送前容器内工具链自检**：构建完镜像后、推送到 GHCR 前，先在本地刚构建的镜像内运行一次断言：
  - `pkg-config --exists gtk+-3.0 x11 xi`
  - `command -v clang cmake ninja dpkg-deb patchelf git curl unzip xz zip`
  - `ldd --version` 确认为 Ubuntu 22.04 / GLIBC 2.35
  - 确保不包含 `java` / `libjvm.so`，防止未来无意引入。
- **构建期自身防 APT 抖动**：镜像本身每周构建一次且构建时才运行 `apt-get`，Dockerfile 内同样使用 `--no-install-recommends` 与 `-o Acquire::Retries=3 -o Acquire::ForceIPv4=true`；若在 CI 构建阶段遇到瞬时源抖动，可在 `ci-linux-image.yml` 中配置多源替换或仅在构建镜像时使用镜像切换逻辑，做到**即使镜像刷新偶发失败，也绝不影响日常业务 PR 的 CI（业务 CI 继续稳稳使用上一版已发布的 `ci-linux:22.04` 镜像）**。
- **包可见性**：组织策略禁用了 Public/Internal package，因此 `ci-linux` 保持 **Private**。容器 Job 通过 `permissions: packages: read` 与 `container.credentials`（`${{ secrets.GITHUB_TOKEN }}`）拉取；发布该包的仓库会被自动授权，如组织策略另有要求，只需在 Package 的 `Manage Actions access` 中确认 `ssb_runner` 具备 **Read** 权限（无需公开包，也无需外部 Token）。

---

## 6. 分阶段实施路线与回滚方案

### 6.1 分阶段落地顺序（避免鸡生蛋问题）

| 阶段 | 内容 | 目的与门禁 |
|---|---|---|
| **Phase 1：先产出 GHCR 镜像** | 新建 `.github/docker/ci-linux.Dockerfile` 与 `.github/workflows/ci-linux-image.yml`，合入后运行一次生成 `ghcr.io/ssbcontestrunner/ci-linux:22.04`。镜像保持 Private（组织策略禁用了 Public package）。 | 确保镜像真实存在、已通过内部工具链自检，且发布仓库具备拉取权限，避免后续切入 `ci.yml` 时 PR 卡在镜像拉取。 |
| **Phase 2A：落地第一层（Web 独立工具包）** | 创建 `tool/web/builder/`、更新根 `analysis_options.yaml`、删除 `ci.yml`（`web-build`）和 `deploy-web.yml`（`deploy-web`）的 `Install Linux native dependencies`、更新 `docs/development*.md`。 | 立刻使 Web 构建/部署脱离 `apt-get` 与根包 Hook 拖累。 |
| **Phase 2B：落地第二层方案 B（切换 Linux 容器）** | 更新 `.github/scripts/install-appimagetool.sh` 兼容 root；在 `ci.yml` 中为 `analyze`、`compile-linux`、`package-linux` 添加 `container: ghcr.io/ssbcontestrunner/ci-linux:22.04`，删除三处 `Install Linux * dependencies` 步骤，并在 `package-linux` 设置 `APPIMAGE_EXTRACT_AND_RUN: '1'`。 | 全仓库 5 处运行期 `apt-get` 清零。 |

*(注：Phase 2A 与 Phase 2B 在 Phase 1 镜像就绪后可拆成两个小 PR 或合并为一个 PR 提交，视评审粒度而定。)*

### 6.2 可逆性与回滚方案

- **Phase 1 零影响**：新增 Dockerfile 与独立发布 Workflow 对现有 `CI` 与 `Deploy Web` 零影响。
- **Phase 2 快速回滚**：
  - 若容器化阶段出现预期外的 Actions 缓存或环境变量差异，只需回退 `ci.yml` 中对应 Job 的 `container:` 与删去的 `Install Linux` 步骤即可恢复原貌，无需改动任何业务代码。
  - 若 GHCR `22.04` 某次定时重建引入不兼容补丁，可将 `ci.yml` 的镜像标签临时钉回上一个 `sha-<short>` 不可变镜像摘要，不影响业务分支合入。

---

## 7. 验证与验收标准

实施完成后需通过以下全部验证：

1. **本地静态与工具校验**：
   - `fvm flutter analyze --fatal-infos` 通过（含对 `tool/web/builder/**` 的正确排除）。
   - 进入 `tool/web/builder` 执行 `fvm dart pub get && fvm dart analyze --fatal-infos` 通过，无 info/warning。
   - 本地执行 `fvm dart run tool/web/builder/bin/build_web.dart --output=build/web --base-href=/`：
     - 日志中**不再出现** `Running build hooks...` 或 `cnativeapi` 编译行为；
     - `build/web` 产物及其 `_validate()` 校验（含 `noise_bed_worker.<hash>.js`、`assets/voice_packs/manifest.json`、preload 清单与 SW 校验）全部通过。
   - `fvm dart tool/packaging/validate_packaging.dart` 通过（验证 L0 打包契约未受损）。
2. **PR 阶段 CI 验收（`ci.yml`）**：
   - `Analyze & Test` 在 `ci-linux:22.04` 容器中直接运行 `flutter test` 成功，步骤列表中不再出现 `apt-get`；
   - `Web build (static)` 在宿主机直接运行 `build_web.dart` 成功，无 `Install Linux native dependencies` 步骤，且端到端耗时较此前（~8–9 分钟含 Hook/APT）显著下降；
   - `Compile (linux)`、`Packaging contract`、`Validate packaging (linux)` 全部通过。
3. **Linux 完整打包与冒烟验收**：
   - 通过 `workflow_dispatch`（`platform=linux`）触发完整构建：
     - `Package (linux)` 在 `ci-linux:22.04` 容器内成功产出 `.deb`、`.AppImage`、`.zip`；
     - `Smoke test (Debian 12)` 在宿主机 Docker 上通过 `debian:12` 容器完成 `.deb` 安装、`.AppImage` 解包与符号表（`GLIBC_2.35` / `GLIBCXX_3.4.30`）及 Xvfb 启动退出校验。
4. **Web 部署验收（`deploy-web.yml`）**：
   - 合入 `main` 后 `Build & deploy web (nightly)` 无 `apt-get` 步骤且直接跳过原生 Hook 编译，成功部署至 Nightly 环境。

---

## 8. 本次落盘不改范围

- 本次仅在分支 `docs/ci-zero-apt-design` 上新增本技术设计文档（`docs/design/ci_linux_deps_zero_apt_design.md`）。
- **未修改**任何 `.dart` 源码、`.github/workflows/*.yml`、`.github/scripts/*`、`pubspec.yaml`、`analysis_options.yaml` 或 `docs/development*.md` 文件。
