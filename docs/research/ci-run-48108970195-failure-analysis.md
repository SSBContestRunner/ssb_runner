# CI run 48108970195 失败分析：CI 镜像缺少 `jq`，flutter-action 在 Set up Flutter 阶段直接退出

> 分析时间：2026-12-09
> 关联 CI run：[48108970195](https://github.com/SSBContestRunner/ssb_runner/actions/runs/48108970195)（`pull_request` #94，分支 `feat/ci-zero-apt`，2026-12-08T16:41:01Z 起）
> 失败 job：[Analyze & Test / 147643728869](https://github.com/SSBContestRunner/ssb_runner/actions/runs/48108970195/job/147643728869)
> 被验证提交：`10ee65b Revert "fix(ci): authenticate private CI image pulls with the job token"`
> 结论置信度：CI 日志 + 固定 SHA 的 action 源码 + 镜像 Dockerfile 三方互证。
> 实施状态：**已实施并合并**（2026-12-09）：`jq` 修复见 PR [#95](https://github.com/SSBContestRunner/ssb_runner/pull/95)（`6b7076f`），容器化 PR [#94](https://github.com/SSBContestRunner/ssb_runner/pull/94) 同期补修了验证中暴露的 `/__t` 工具缓存 dubious ownership 问题（见 §10）。

---

## 0. 结论

本轮失败与权限、网络、Flutter 版本均无关，根因只有一个：

**`ghcr.io/ssbcontestrunner/ci-linux:22.04` 镜像里没有 `jq`，而 `subosito/flutter-action@v2` 的 `setup.sh` 在解析任何输入之前就无条件要求 `jq` 存在。**

| 项 | 判断 |
|---|---|
| 是否仍是权限问题 | **否**。同一 run 的 `Initialize containers` 步骤 success，镜像已能被工作流拉取，说明 GHCR 可见性/权限调整已生效 |
| 失败阶段 | `Analyze & Test` 的第 5 步 `Set up Flutter`，job 开始后约 21 秒退出 |
| 失败信息 | `jq not found. Install it from https://stedolan.github.io/jq`，`exit code 1` |
| 影响面 | `Analyze & Test` 红 → 依赖它的 `Compile (linux/macos/windows)`、`Package (*)`、`Smoke test (*)`、`Draft GitHub Release` 全部 skip |
| 性质 | **镜像规格缺陷**：把 job 从 `ubuntu-latest` 宿主机迁进极简 `ubuntu:22.04` 容器时，漏掉了宿主镜像预装的 `jq`；镜像自检清单同样漏了它，所以坏镜像能通过自检并发布 |
| 是否会连带其他平台 | 不会。`compile-linux` / `package-linux` 与本 job 走同一条 `Set up Flutter` 路径，修完镜像后三处一并恢复 |

---

## 1. 本轮作业结果

| 作业 | 结果 | 说明 |
|---|---|---|
| Packaging contract | 通过 | 宿主机 `ubuntu-latest`，宿主预装 `jq`，action 正常 |
| Analyze & Test | **失败** | 容器 `ci-linux:22.04`，`Set up Flutter` 缺 `jq` |
| Resolve build matrix | 通过 | 纯 bash |
| Validate packaging (linux / macos / windows) | 通过 | 均在宿主机运行 |
| Compile (linux / macos / windows) | 跳过 | `needs: analyze` |
| Package (linux / macos / windows) | 跳过 | `needs: analyze` |
| Smoke test (Debian 12 / macOS / Windows ×2) | 跳过 | 依赖 Package 产物 |
| Web build (static) | 跳过 | `needs: analyze` |
| Draft GitHub Release | 跳过 | 依赖前序产物 |

`Analyze & Test` 内部：`Set up job` / `Initialize containers` / `Clone submodules over HTTPS` / `Checkout` 全部 success，紧接的 `Set up Flutter` 在 65ms 内失败，其后 `Install dependencies` / `Analyze` / `Test` 全部 skipped。

环境：`subosito/flutter-action@v2`，解析到 SHA `1a449444c387b1966244ae4d4f8c696479add0b2`；Flutter 版本来源 [.fvmrc](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/.fvmrc)（`3.50.2`）。

---

## 2. 失败证据

### 2.1 日志原文

```text
Analyze & Test  Set up Flutter  2026-12-08T17:02:16.0429330Z  -f '.fvmrc' \
Analyze & Test  Set up Flutter  2026-12-08T17:02:16.0982440Z jq not found. Install it from https://stedolan.github.io/jq
Analyze & Test  Set up Flutter  2026-12-08T17:02:16.1027276Z ##[error]Process completed with exit code 1.
Analyze & Test  Set up Flutter  2026-12-08T17:02:16.1036366Z ##[end-action ...;outcome=failure;conclusion=failure;duration_ms=65]
```

### 2.2 同一 run 中容器拉取成功

```text
Analyze & Test  Initialize containers  conclusion=success
Analyze & Test  Stop containers        519b099619504483b725c171593e148d_ghcriossbcontestrunnercilinux2204_0873f4
```

`ghcr.io/ssbcontestrunner/ci-linux:22.04` 已被匿名/凭据成功拉取，**排除镜像不可达、GHCR 权限未生效**这一类原因。

---

## 3. 根因链

1. **action 的 `jq` 检查是无条件的，且在最前面。** 在本次 run 实际解析到的 SHA 上，[setup.sh](https://github.com/subosito/flutter-action/blob/1a449444c387b1966244ae4d4f8c696479add0b2/setup.sh#L8-L11) 的第 8–11 行为：

   ```bash
   if ! check_command jq; then
       echo "jq not found. Install it from https://stedolan.github.io/jq"
       exit 1
   fi
   ```

   这段在任何参数解析、版本文件读取之前执行，因此**没有任何 action 输入可以绕过它**（即使把 `flutter-version-file` 换成写死 `flutter-version` 也一样）。

2. **`.fvmrc` 这条路径本身就依赖 `jq`。** 同一脚本第 108 行：

   ```bash
   if [[ "$VERSION_FILE" == *".fvmrc" ]]; then
       VERSION="$(jq -r '.flutter' "$VERSION_FILE")"
   ```

   即本项目使用的 `flutter-version-file: .fvmrc` 在 action 内部必须借助 `jq` 解析，`jq` 不是可选项而是解析器本身。

3. **镜像的 apt 列表中缺少 `jq`。** [ci-linux.Dockerfile](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/.github/docker/ci-linux.Dockerfile#L28-L56) 第 1 组（Actions plumbing）为 `ca-certificates / curl / git / gzip / tar / unzip / xz-utils / zip / zstd`，没有 `jq`。`ubuntu:22.04` 是极简基础镜像，不预装 `jq`，于是容器内 `command -v jq` 失败。

4. **本 PR 把三个 job 从宿主切换进容器，从「有 jq」变成「无 jq」。** [ci.yml](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/.github/workflows/ci.yml#L44-L45)（`analyze`）、[ci.yml](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/.github/workflows/ci.yml#L295-L296)（`compile-linux`）、[ci.yml](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/.github/workflows/ci.yml#L510-L511) 新增 `container:`。这三个 job 都在容器内调用 `subosito/flutter-action@v2`，故三者同时命中缺 `jq`。宿主机 job（`packaging-contract`、`web-build`、`compile-macos`、`compile-windows` 等）因 GitHub 托管镜像预装 `jq` 不受影响，这也是为什么只有 `Analyze & Test` 先红。

5. **镜像自检未能拦截。** [ci-linux-image.yml](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/.github/workflows/ci-linux-image.yml#L54-L69) 在推送前断言工具存在，但循环列表为 `clang cmake ninja dpkg-deb patchelf file git curl unzip xz zip tar gzip`，**没有 `jq`**，所以缺 `jq` 的镜像顺利通过门禁并覆盖了 `:22.04` 滚动标签。

6. **设计文档同样漏项，属于同类错误的源头。** [ci_linux_deps_zero_apt_design.md](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/docs/design/ci_linux_deps_zero_apt_design.md#L207-L208) §5.2 第 2 组「GitHub Actions Runner & Flutter SDK 运行前置」只列了 `curl / git / unzip / xz / zip / tar / gzip`，未列 `jq`；§5.4 的自检清单（第 255–259 行）同样只列了 `clang cmake ninja dpkg-deb patchelf git curl unzip xz zip`。文档与实现一致地漏掉同一个前置，导致自检无法发现偏差。

---

## 4. 为什么不能靠改工作流绕开

在 action 内部，`jq` 同时承担两件事：**前置存在性检查** 与 **`.fvmrc` 的 JSON 解析**。因此：

- 改 `flutter-version-file` → `flutter-version: 3.50.2`：第 8 行仍先退出，无效；
- 改 `channel` / `arch` / `cache` 任一输入：无效；
- 关闭 `cache: true`：无效。

结论：只要继续使用 `subosito/flutter-action@v2`，**镜像内必须有 `jq`**。

---

## 5. 方案 A：镜像内补 `jq`（选定方案）

### 5.1 改动点总览

| # | 文件 | 改动 | 目的 |
|---|---|---|---|
| 1 | [.github/docker/ci-linux.Dockerfile](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/.github/docker/ci-linux.Dockerfile#L28-L56) | apt 列表第 1 组加 `jq`，并补注释说明用途 | 修复直接根因 |
| 2 | [.github/workflows/ci-linux-image.yml](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/.github/workflows/ci-linux-image.yml#L59-L61) | 自检工具循环加 `jq` | 让同类缺项在镜像构建期失败，而不是在业务 CI 才暴露 |
| 3 | [docs/design/ci_linux_deps_zero_apt_design.md](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/docs/design/ci_linux_deps_zero_apt_design.md#L207-L208) | §5.2 第 2 组与 §5.4 自检清单补 `jq` 及理由 | 保持文档与实现同步，避免下次重建镜像再次漏项 |

不改 `ci.yml`，不改 `install-appimagetool.sh`，不引入任何运行期 `apt-get`。

### 5.2 改动 1：Dockerfile 安装 `jq`

第 1 组依赖的注释说明扩写为“Actions plumbing”，并在列表中按字母序插入 `jq`（`git` 与 `gzip` 之间）：

```dockerfile
# Three groups of packages:
#   1. Actions plumbing: checkout clones the assets submodule over HTTPS and
#      subosito/flutter-action unpacks the SDK cache (curl/git/tar/xz/zip).
#      jq is non-optional for that action: setup.sh checks for it before
#      parsing any input and uses it to read the version from .fvmrc.
#   2. The Flutter Linux toolchain (docs.flutter.dev/platform-integration/linux).
#   3. The makers fastforge drives: dpkg-deb, appimagetool (itself an AppImage
#      run with APPIMAGE_EXTRACT_AND_RUN=1) and the zip maker.
...
        ca-certificates \
        curl \
        git \
        jq \
        gzip \
        tar \
        unzip \
        xz-utils \
        zip \
        zstd \
```

体积影响：`jq` 及其依赖 `libjq1` / `libonig5` 在 1 MB 量级，对镜像压缩体积无实质影响；`--no-install-recommends` 与末尾 `rm -rf /var/lib/apt/lists/*` 的既有规范保持不变。

### 5.3 改动 2：镜像自检断言 `jq`

[ci-linux-image.yml](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/.github/workflows/ci-linux-image.yml#L54-L69) 的 `Verify the toolchain inside the image` 步骤，工具循环改为：

```yaml
          docker run --rm "$IMAGE:22.04" bash -euc '
            pkg-config --exists gtk+-3.0 x11 xi
            for tool in jq clang cmake ninja dpkg-deb patchelf file git curl unzip xz zip tar gzip; do
              command -v "$tool" >/dev/null || { echo "missing tool: $tool"; exit 1; }
            done
```

原则：自检清单必须覆盖“容器内 job 会调用到的所有外部命令”，`jq` 是唯一只被第三方 action（而非业务流程命令）依赖的项，也正因如此最容易被漏掉。

### 5.4 改动 3：设计文档同步

- §5.2 第 2 组：把 `jq` 加进前置工具列表，并注明「`subosito/flutter-action@v2` 的 `setup.sh` 无条件检查 `jq`，并用它解析 `.fvmrc`」；
- §5.4「推送前容器内工具链自检」：断言命令补 `jq`。

同步的目的不是补文档债，而是让后续任何一次“按文档重建镜像”都不会复现本轮故障。

### 5.5 为什么不选其他方案

| 备选 | 结论 | 原因 |
|---|---|---|
| B. 容器内弃用 action，自装 Flutter SDK | 不选 | 需自建 SDK 下载与 `actions/cache` 等价缓存（SDK 约 1.5 GB）；且与宿主机 12 处仍用 action 的 job 形成两套版本来源，`.fvmrc` 变更时极易漂移 |
| C. 换成第三方自带 Flutter 的镜像 | 不选 | 失去对 glibc 2.35 / `GLIBCXX_3.4.30` 基线的完全控制，而该基线是 issue #23 的发行底线，正是本镜像存在的理由 |
| D. 运行期 `curl` 静态 `jq` 到 `/usr/local/bin` | 不选 | 把依赖从镜像构建期挪到每次运行期，正是本次零 apt 改造要消除的抖动类型（外部网络可在任意一次 PR 上失手） |
| E. 停止使用容器，回退到宿主机 + `apt-get` | 不选 | 直接推翻 PR #94 的目标，且宿主机 APT 抖动是本轮改造的原始动因 |

---

## 6. 实施顺序（关键：镜像必须先于业务 CI 更新）

镜像工作流只在 `push` 到 `main` 且 `paths` 命中 Dockerfile 或该工作流时自动重建；因此改动必须**先发布镜像、后合并**，否则 PR #94 会继续拉到旧 `:22.04` 而再次失败。

1. **建分支**：从最新 `main` 新建 `fix/ci-image-jq`，提交上述三处改动（Conventional Commits，英文提交信息，例如 `fix(ci): install jq in the prebuilt Linux CI image`）。
2. **先发镜像**（不等待 PR 合并），用分支代码手动触发镜像工作流：
   ```bash
   gh workflow run "CI Linux image" --repo SSBContestRunner/ssb_runner --ref fix/ci-image-jq
   gh run watch --repo SSBContestRunner/ssb_runner
   ```
   要求该 run 的 `Verify the toolchain inside the image` 步骤通过（含新增的 `jq` 断言），且 `Publish the rolling and immutable tags` 成功。
3. **确认镜像可拉取且含 `jq`**（任意有 Docker 的机器）：
   ```bash
   docker run --rm ghcr.io/ssbcontestrunner/ci-linux:22.04 jq --version
   ```
   期望输出 `jq-1.6`。
4. **重跑 PR #94 的失败 job**：
   ```bash
   gh run rerun 48108970195 --repo SSBContestRunner/ssb_runner --failed
   ```
   期望 `Analyze & Test`、`Compile (linux)`、`Package (linux)` 全绿（`Package` 仅在 tag / 手动 dispatch 时运行，PR 上按既有规则 skip）。
5. **合并 `fix/ci-image-jq`**。合并会再次触发镜像重建（内容相同，幂等覆盖 `:22.04` 与新的 `sha-<short>` 标签）。

> 若省略第 2 步直接合并，main 上的 `Analyze & Test` 会在镜像重建完成前拉旧镜像而出现一次预期内的红，重建完成后需再手动重跑一次；因此推荐按上面的顺序执行。

---

## 7. 验收标准

1. 镜像工作流的自检步骤包含 `jq`，且新镜像 `docker run ... jq --version` 成功；
2. PR #94（`feat/ci-zero-apt`）的 `Analyze & Test` 通过，`Compile (linux)` 通过；
3. 合并后 main 的 `ci.yml` 全绿；后续任意 PR 上 `analyze` / `compile-linux` / `package-linux` 不再出现 `jq not found`；
4. 全仓库运行期 `apt-get` 数量保持为 0：
   ```bash
   grep -rn "apt-get install\|apt install" .github/workflows/ | grep -v ci-linux-image.yml
   ```
   期望无输出（仅镜像构建工作流允许 `apt-get`）；
5. 镜像体积增量在 2 MB 以内（`jq` + `libjq1` + `libonig5`）。

---

## 8. 风险与回滚

| 风险 | 评估 | 处置 |
|---|---|---|
| `apt` 源抖动导致镜像重建失败 | 低（镜像工作流每日仅周一构建一次，且 Dockerfile 内已带 `Acquire::Retries=3` / `ForceIPv4`） | 失败时业务 CI 继续使用上一版 `:22.04`，不会更坏；重新触发 `workflow_dispatch` 即可 |
| 新镜像引入非预期工具变化 | 低（仅增加 `jq` 及两个依赖库） | 用 `sha-<short>` 不可变标签回溯；必要时把 `ci.yml` 的 `container.image` 临时钉到上一版 `sha-*` |
| 手动触发工作流时用了错误的分支 | 中 | 触发前确认 `--ref fix/ci-image-jq`，并在该 run 的日志里核对 `docker build` 使用的 Dockerfile 含 `jq` |
| 合并后 main 瞬时红 | 可规避 | 按 §6 顺序先发镜像再合并 |

回滚：仅需在 `ci.yml` 的三个 `container.image` 上把 `:22.04` 换成上一个可用的 `sha-<short>` 标签，或直接 revert 本修复 PR（镜像本身无需回滚）。

---

## 9. 参考

- [ci-linux.Dockerfile](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/.github/docker/ci-linux.Dockerfile)
- [ci-linux-image.yml](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/.github/workflows/ci-linux-image.yml)
- [ci.yml](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/.github/workflows/ci.yml)
- [ci_linux_deps_zero_apt_design.md](file:///Users/wafer-li/FlutterProjects/ssb_contest_runner/docs/design/ci_linux_deps_zero_apt_design.md)
- `subosito/flutter-action@1a449444` 的 [setup.sh](https://github.com/subosito/flutter-action/blob/1a449444c387b1966244ae4d4f8c696479add0b2/setup.sh#L8-L11)（`jq` 前置检查）与 [第 108 行](https://github.com/subosito/flutter-action/blob/1a449444c387b1966244ae4d4f8c696479add0b2/setup.sh#L108)（`.fvmrc` 解析）
- 关联 PR：[#93](https://github.com/SSBContestRunner/ssb_runner/pull/93)（镜像定义，已合并）、[#94](https://github.com/SSBContestRunner/ssb_runner/pull/94)（业务 CI 容器化，已合并）

---

## 10. 实施结果与追加修复

`jq` 修复按 §6 顺序发布镜像后，run 48108970195 的 `Analyze & Test` 越过 `Set up Flutter`，但在 `Install dependencies` 换成了另一个容器化缺陷：

```text
fatal: detected dubious ownership in repository at '/__t/flutter/stable-3.50.2-x64/flutter'
To add an exception for this directory, call:
	git config --global --add safe.directory /__t/flutter/stable-3.50.2-x64/flutter
```

根因：容器 job 以 `root` 运行，而 runner 挂载的工具缓存 `/__t` 属主是宿主机用户；`flutter pub get` 会在 SDK 目录里调用 `git`，git 因属主不一致拒绝读取。Ubuntu 22.04 的 git 2.34 不支持 `safe.directory` 通配符，因此不能用 `'*'` 兜底。

修复（PR #94 追加 `658d3b5`）：在 `analyze` / `compile-linux` / `package-linux` 三个容器 job 的 `Set up Flutter` 之后各加一步，用 action 导出的 `FLUTTER_ROOT` 精确声明安全目录：

```yaml
- name: Trust the Flutter SDK cache
  run: git config --global --add safe.directory "$FLUTTER_ROOT"
```

验证：PR #94 的 run 48116893061 `Analyze & Test` / `Compile (linux)` / `Compile (windows)` / `Web build` 全部通过；合并后 main 的镜像重建 run 48128544869 success；`.github/workflows` 内已无运行期 `apt-get install`（§7 第 4 条）。期间 `Compile (macos)` 的取消均为 macOS runner 排队/调度问题，与本次改动无关。
