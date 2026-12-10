# Linux AppImage 打包 `ldd` "not found" 故障分析与修复方案

> 状态：已实施（分支 `fix/ci-linux-appimage-ldd`，2026-12-10）
> 分支：`fix/ci-linux-appimage-ldd`（基于 `main@bd02000`）
> 日期：2026-12-10
> 关联 CI Run：[48317423672](https://github.com/SSBContestRunner/ssb_runner/actions/runs/48317423672)（tag `v0.4.0-alpha02`，Job `Package (linux)` / `148353649281`）
> 对照 CI Run：[48317242599](https://github.com/SSBContestRunner/ssb_runner/actions/runs/48317242599)（同提交 main push，成功）、[47717062604](https://github.com/SSBContestRunner/ssb_runner/actions/runs/47717062604)（tag `v0.4.0-alpha01`，成功）
> 关联文档：[ci_linux_deps_zero_apt_design.md](./ci_linux_deps_zero_apt_design.md)
> 适用范围：[.github/workflows/ci.yml](../../.github/workflows/ci.yml)（仅 `package-linux` 的 `Build & package` 步骤）
> 实施范围：仅 [.github/workflows/ci.yml](../../.github/workflows/ci.yml) 的 `package-linux` → `Build & package` 步骤（方案 A）；不修改 Dockerfile、`distribute_options.yaml`、依赖版本与 smoke test 脚本。

---

## 0. 结论摘要

| # | 议题 | 结论 |
|---|---|---|
| 1 | 失败对象 | main HEAD `bd02000` 的 push CI（Run `48317242599`）是成功的；失败的是同一提交上 `v0.4.0-alpha02` tag 触发的 Run `48317423672` 中的 `Package (linux)`。该 Job 由 [ci.yml](../../.github/workflows/ci.yml#L586-L591) 的 `if` 限定为仅在 tag push / `workflow_dispatch` 时运行，PR 与 main push 都不执行，因此回归直到发版才暴露。 |
| 2 | 直接原因 | `flutter_app_packager` 0.6.13 的 AppImage maker 对 `AppDir/lib` 下每个 `.so` 执行 `ldd -d`，把 `libogg.so.0 => not found` 中的查询结果 `not` 误当作文件路径，最终执行 `cp not <AppDir>/usr/lib` 并以 `cp: cannot stat 'not'` 失败。 |
| 3 | 深层原因 | `flutter_soloud 5.5.0` 的 Dart build hook 将预编译 Xiph 动态库（`libFLAC.so.14`、`libogg.so.0`、`libvorbis*`、`libopus.so.0`）作为 code asset 放入 `bundle/lib`；`libFLAC`/`libvorbisfile` 的 `NEEDED` 指向 `libogg.so.0`/`libvorbis.so.0`，但这些预编译库没有 `$ORIGIN` RUNPATH，因此脱离运行时 `LD_LIBRARY_PATH` 直接执行 `ldd` 时无法解析同目录兄弟库。 |
| 4 | 触发条件 | PR #94（`161b647`）将 `package-linux` 切换到 `ghcr.io/ssbcontestrunner/ci-linux:22.04` 容器；该镜像只安装 GTK/X11 开发包，没有 `libogg0`/`libvorbis0a` 等音频运行库。alpha01 当时跑在宿主 `ubuntu-22.04` Runner 上，系统自带 `/lib/x86_64-linux-gnu/libogg.so.0`，`ldd` 能解析，所以未触发该缺陷。 |
| 5 | 修复方案（采纳） | 方案 A：在 `package-linux` 的 `Build & package` 步骤注入 `LD_LIBRARY_PATH=${{ github.workspace }}/build/linux/x64/release/bundle/lib`，让 `ldd` 从刚构建出的 bundle 中解析 `libogg`/`libvorbis`，`cp` 拿到的是真实存在的 bundled 库。改动仅一处 `env`，无需重建 CI 镜像。 |
| 6 | 不采纳的方案 | 方案 B（Dockerfile 补 `libogg0`/`libvorbis0a`）需要重建并发布镜像，且只是恢复旧行为；方案 C（`patchelf --set-rpath '$ORIGIN'` 或修复上游 `ldd` 解析）改动面更大，作为后续技术债。 |
| 7 | 验证方式 | 在修复分支上通过 `workflow_dispatch`（`platform=linux`）手动触发打包 Job，不需要打 release tag；断言 `Package (linux)` 成功、`ssb-runner-linux` 产物包含 `.AppImage`、`Smoke test (Debian 12)` 通过。 |

---

## 1. 故障复盘

### 1.1 现象

Run `48317423672`（`v0.4.0-alpha02` tag push）的 `Package (linux)` 在 `Build & package` 步骤失败，后续 `Trim libjvm.so`、`Upload artifacts`、`Smoke test (Debian 12)`、`Draft GitHub Release` 全部跳过。其余平台打包（macOS、Windows）成功。

失败日志关键片段：

```text
$ ldd -d .../ssb_runner.AppDir/lib/libFLAC.so.14
        libogg.so.0 => not found
        libm.so.6 => /lib/x86_64-linux-gnu/libm.so.6
$ cp /lib/x86_64-linux-gnu/libgcc_s.so.1 /lib/x86_64-linux-gnu/libstdc++.so.6 .../AppDir/usr/lib
$ cp not .../ssb_runner.AppDir/usr/lib
cp: cannot stat 'not': No such file or directory
MakeError: cp: cannot stat 'not': No such file or directory
#0  AppPackageMakerAppImage._make.<anonymous closure>.<anonymous closure>
    (package:flutter_app_packager/src/makers/appimage/app_package_maker_appimage.dart:238:15)
#7  main (file:///github/home/.pub-cache/hosted/pub.dev/fastforge-0.6.12/bin/main.dart:13:5)
```

同一日志里还能看到 `libvorbisfile.so.3.3.8 => not found` 与 `libvorbis.so.0.4.9 => not found`，属于同一类解析失败。

### 1.2 为什么 main push 是绿的

[ci.yml](../../.github/workflows/ci.yml#L586-L591) 中 `package-linux` 的触发条件为：

```yaml
if: >-
  startsWith(github.ref, 'refs/tags/v') ||
  (github.event_name == 'workflow_dispatch' && contains(needs.setup.outputs.matrix, '"platform":"linux"'))
```

因此 Run `48317242599`（main push）中 `Package (linux)` 被跳过（0s），只有 `Resolve build matrix`、`Analyze & Test`、`Packaging contract`、`Compile (linux)`、`Web build (static)` 等 Job 运行。打包链路的回归在合并后近 8 小时内没有任何 CI 覆盖。

### 1.3 与 alpha01 的差异实证

| 运行 | Runner 环境 | `libogg.so.0` 的 `ldd` 解析结果 | 结果 |
|---|---|---|---|
| `v0.4.0-alpha01`（Run `47717062604`） | 宿主 `ubuntu-22.04`（`apt-get` 安装 GTK/构建依赖） | `/lib/x86_64-linux-gnu/libogg.so.0` | 成功 |
| `v0.4.0-alpha02`（Run `48317423672`） | `ghcr.io/ssbcontestrunner/ci-linux:22.04` 容器 | `not found` | 失败 |

alpha01 日志中可检索到 `libogg.so.0 => /lib/x86_64-linux-gnu/libogg.so.0`；alpha02 容器内同一行变为 `libogg.so.0 => not found`。两者的差异来自 PR #94 的容器化，而不是应用代码或依赖版本（两个 tag 的 `pubspec.lock` 均为 `flutter_soloud 5.5.0`）。

---

## 2. 根因分析

### 2.1 缺陷链

1. **打包产物携带了 Xiph 音频库。** `flutter_soloud 5.5.0` 在 Linux 上通过 Dart build hook（`hook/build.dart`，见 pub cache `flutter_soloud-5.5.0/hook/build.dart` 第 738–784 行）下载预编译 Xiph 库，并按运行时 SONAME 作为 code asset 打进 `build/linux/x64/release/bundle/lib`。
2. **预编译库缺少自身目录的 RUNPATH。** `libFLAC.so.14` 与 `libvorbisfile.so.3.3.8` 的 `NEEDED` 分别包含 `libogg.so.0`、`libvorbis.so.0.4.9`，但它们没有 `$ORIGIN` RUNPATH。运行时由 Flutter runner 的 RPATH 或 AppImage `AppRun` 的 `LD_LIBRARY_PATH` 兜底，直接 `ldd` 单个文件时则无法解析。
3. **打包工具的 `ldd` 解析存在缺陷。** `fastforge 0.6.12` 依赖 `flutter_app_packager ^0.6.13`。其 `_getSharedDependencies` 用 `ldd -d` 输出中的 `=>` 右侧字符串直接作为 `cp` 源路径；对 `libX => not found` 会得到 `not`。随后 `AppPackageMakerAppImage._make` 在 `app_package_maker_appimage.dart:238` 抛出 `MakeError`。
4. **容器镜像缺少运行时音频库。** [ci-linux.Dockerfile](../../.github/docker/ci-linux.Dockerfile#L30-L59) 的软件包列表只包含 GTK/X11 开发依赖与打包工具，没有 `libogg0`/`libvorbis0a`。于是 `ldd` 必须依赖 bundle 内的兄弟库，而第 2 步已说明默认搜索路径找不到它们。

### 2.2 为什么不是应用代码问题

- `.deb`/`.zip` 已在同一 Job 中成功产出（日志可见 `Successfully packaged ...-linux.deb`），说明编译与链接没有问题。
- 只有 AppImage maker 的 `ldd` 依赖扫描会执行 `cp`，失败点完全落在打包工具内部。
- 运行期不受影响：`AppRun` 设置 `LD_LIBRARY_PATH=usr/lib`，且 Flutter runner 自带 `$ORIGIN/lib` RPATH；alpha01 的产物即可正常启动。

---

## 3. 方案选型

| 方案 | 做法 | 优点 | 缺点 | 结论 |
|---|---|---|---|---|
| **A. 打包时注入 `LD_LIBRARY_PATH`** | 在 `Build & package` 的 `env` 中指向 `build/linux/x64/release/bundle/lib` | 单点改动；无需重建镜像；`ldd` 解析到与 `libFLAC` 同源的 bundled 库；可立即恢复发版 | 属于对上游 `ldd` 扫描的规避，工具升级后仍需复查；`usr/lib` 会多出少量重复库 | **采纳** |
| B. Dockerfile 补运行库 | 增加 `libogg0 libvorbis0a`（后者依赖前者） | 镜像行为与真实 Ubuntu 桌面一致；任何 `ldd` 类工具都能解析 | 需重建并发布 `ci-linux:22.04`；只是恢复旧 Runner 的偶然条件，未解决工具缺陷 | 作为后续加固 |
| C. 治本 | bundle 内 xiph `.so` 执行 `patchelf --set-rpath '$ORIGIN'`；或修 `flutter_app_packager` 的 `not found` 解析并通过 `dependency_overrides`/升级使用 | 从根本上消除对系统库与 `LD_LIBRARY_PATH` 的依赖 | 改动面更大，涉及上游包或构建产物后处理，回归验证成本高 | 作为技术债 |

选择 A 的核心理由：故障发生在打包工具的 `ldd` 扫描阶段，而 bundle 内已经存在正确的库；只要让 `ldd` 看见它们，`cp` 就会复制真实文件，产物与 alpha01 的可用产物等价，且不引入新的系统依赖。

---

## 4. 方案 A 详细设计

### 4.1 改动点

仅在 [ci.yml](../../.github/workflows/ci.yml#L645-L654) 的 `package-linux` → `Build & package` 步骤新增一个环境变量：

```yaml
      - name: Build & package
        # Containers have no /dev/fuse, so appimagetool must run extracted; the
        # packager inherits this for the AppImage maker.
        env:
          APPIMAGE_EXTRACT_AND_RUN: '1'
          # flutter_soloud bundles prebuilt Xiph libraries (libFLAC, libogg,
          # libvorbis*) into the app bundle. Those libraries declare NEEDED
          # libogg.so.0 / libvorbis.so.0 but carry no $ORIGIN RUNPATH, and the
          # ci-linux image ships no system copies. Without this, fastforge's
          # `ldd -d` scan reports "not found" and the AppImage maker then runs
          # `cp not ...`. Pointing the loader at the freshly built bundle makes
          # ldd resolve the siblings to real files.
          LD_LIBRARY_PATH: ${{ github.workspace }}/build/linux/x64/release/bundle/lib
        run: >-
          dart pub global run fastforge:main package --platform=linux
          --targets=deb,appimage,zip
          --build-dart-define CRASH_ISSUE_TOKEN=${{ secrets.CRASH_ISSUE_TOKEN }}
```

不修改 Dockerfile、`distribute_options.yaml`、依赖版本、`trim-appimage-libjvm.sh` 或 smoke test 脚本。

### 4.2 生效原理

1. `fastforge` 先执行 `flutter build linux --release`，产物位于 `build/linux/x64/release/bundle/lib`。
2. AppImage maker 将 bundle 复制为 `...AppDir`（`AppDir/lib` 与 bundle `lib` 内容一致），然后对 `AppDir/lib` 下每个 `.so` 执行 `ldd -d`。
3. `ldd` 继承父进程的 `LD_LIBRARY_PATH`，因此 `libFLAC.so.14` 的 `NEEDED libogg.so.0`、`libvorbisfile` 的 `NEEDED libvorbis.so.0.4.9` 解析为 bundle 内的真实文件，不再出现 `not found`。
4. maker 计算 `referencedSharedLibs = ldd 依赖 - libflutter_linux_gtk.so 依赖`，将 bundle 内的 `libogg.so.0`、`libvorbis*` 等复制进 `AppDir/usr/lib`，`cp` 成功。
5. AppImage 运行期 `AppRun` 设置 `LD_LIBRARY_PATH=usr/lib`，`usr/lib` 中是 bundled 库，与 `libFLAC`/`libopus` 同源，ABI 一致；原有 `RPATH=$ORIGIN/lib` 路径不受影响。

### 4.3 影响与边界

| 项 | 评估 |
|---|---|
| 改动范围 | `ci.yml` 单个步骤的 `env`，不涉及应用代码与产物格式。 |
| `.deb` / `.zip` | 与本次故障无关，行为不变。 |
| AppImage 体积 | `usr/lib` 会多出 `libogg.so.0`、`libvorbis.so.0.4.9`、`libvorbisenc`、`libvorbisfile` 等若干百 KB 级文件（alpha01 也是同样布局），增量可忽略。 |
| 构建期工具链 | `LD_LIBRARY_PATH` 仅对 `fastforge` 进程及其子进程生效；目录在 `flutter build` 完成后才存在，之前为空路径，不影响 Dart/CMake/Ninja 工具链。若未来出现同名库冲突，可将打包拆成两步：`--targets=deb,zip` 不带该环境变量，`appimage` 单独带。 |
| 运行期 | 不改变 `AppRun` 与 runner RPATH 的优先级关系；`usr/lib` 中为 bundled 版本。 |
| 安全/权限 | 无新增 secret 或权限需求。 |

---

## 5. 验证方案

### 5.1 CI 验证（主要手段）

1. 在实现分支（例如 `fix/ci-linux-appimage-ldd`）提交改动并推送。
2. 在该分支上手动触发 CI：`gh workflow run ci.yml --ref fix/ci-linux-appimage-ldd -f platform=linux`，或使用 GitHub UI 的 `Run workflow` 选择 `linux`。
3. 断言：
   - `Package (linux)` 成功，`Build & package` 步骤不再出现 `cp: cannot stat 'not'`；
   - 日志中出现把 `bundle/lib/libogg.so.0` 等复制到 `AppDir/usr/lib` 的记录；
   - `ssb-runner-linux` artifact 包含 `.deb`、`.AppImage`、`.zip`；
   - `Smoke test (Debian 12)` 通过（AppImage 解包、符号表与 Xvfb 启动退出校验）。
4. 验证通过后再合并，`main` 保持绿色；下一次 tag 发版即可正常产出 Linux 三件套。

### 5.2 本地补充验证（可选）

若需在本地复现容器路径，可构建同一镜像后执行打包：

```bash
docker run --rm -v "$PWD:/work" -w /work \
  -e APPIMAGE_EXTRACT_AND_RUN=1 \
  -e LD_LIBRARY_PATH=/work/build/linux/x64/release/bundle/lib \
  ghcr.io/ssbcontestrunner/ci-linux:22.04 \
  bash -lc 'flutter build linux --release && ldd -d build/linux/x64/release/bundle/lib/libFLAC.so.14'
```

`ldd` 输出应显示 `libogg.so.0 => /work/build/linux/x64/release/bundle/lib/libogg.so.0`，而不是 `not found`。

---

## 6. 回滚方案

删除 `Build & package` 步骤中的 `LD_LIBRARY_PATH` 一行即可回滚，无数据、产物格式或兼容性影响。回滚后 AppImage 打包会重新失败，因此仅在需要排查其他打包问题时临时回滚。

---

## 7. 后续（不在本次范围）

1. **镜像加固（方案 B）：** 在 [ci-linux.Dockerfile](../../.github/docker/ci-linux.Dockerfile) 增加 `libogg0 libvorbis0a`，使容器与真实 Ubuntu 桌面环境的动态库可用性一致；需要重建并发布镜像后重新 dispatch 打包验证。
2. **上游治本（方案 C）：** 给 bundle 内 xiph 库补 `$ORIGIN` RUNPATH，或向 `flutter_app_packager` 提交 "忽略 `not found` 行" 的修复并在可用后升级/覆盖依赖。
3. **防回归：** 当前 `package-linux` 只在 tag 时运行，打包链路（Dockerfile、`distribute_options.yaml`、`pubspec.lock` 中 `flutter_soloud` 版本）变更无法在 PR 阶段被发现。建议对这类路径变更增加一次 path-gated 的 Linux 打包验证，或在镜像重建后强制手动 dispatch 一次 `platform=linux`。
