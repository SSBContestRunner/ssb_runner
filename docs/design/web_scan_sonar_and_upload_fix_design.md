# Compiled Web SARIF 后处理工具 SonarQube 问题与上传门禁修复方案

> **状态** 方案已实施，待合并后按第 6 节验收。实现覆盖 SonarQube 问题修复、`scan-web` 上传与阻断门禁加固及配套回归测试。
>
> **适用分支 / PR** `fix/codeql-web-sarif-postprocessing`（PR [#148](https://github.com/SSBContestRunner/ssb_runner/pull/148)，基线提交 `62493642`） · **核查日期** `2026-12-13`
>
> **扫描基线** SonarQube Cloud（分析 UUID `d7c77a4f-0e6c-4d83-834a-1c66db1b1f99`） · CI Run `49114998496`（Job `151085522238`） · Security Run `49114998443`（Job `151083182672`）
>
> **关联文档** [Flutter Web 编译产物的 CodeQL SARIF 后处理设计](./codeql_web_sarif_postprocessing_design.md) · [SonarQube Cloud 扫描问题修复技术方案](./sonar_issues_remediation_design.md)
>
> **本次实施涉及文件** [tool/ci/check_web_scan.py](../../tool/ci/check_web_scan.py)、[tool/ci/test_check_web_scan.py](../../tool/ci/test_check_web_scan.py)、[.github/actions/scan-web/action.yml](../../.github/actions/scan-web/action.yml)

---

## 0. 结论摘要

| # | 议题 | 已定稿决策 |
| --- | --- | --- |
| 1 | 修复目标 | 清零 PR [#148](https://github.com/SSBContestRunner/ssb_runner/pull/148) 在 SonarQube Cloud 检出的全部 `9` 个 Open Issues（`7` Vulnerabilities + `2` Code Smells），将 `new_security_rating` 从 **C (`3.0`)** 恢复至 **A (`1.0`)**，并修复 `scan-web` 的静默跳过上传与阻断失效缺陷。 |
| 2 | `python:S8786`（`2` 项，L552–553） | 删除两处存在非线性回溯风险的 `re.search`，复用已有 `tokenize()` 与 `IDENTIFIER_RE` 新增 $O(n)$ 词法序列辅助函数 `has_trailing_slash_sanitizer()`。 |
| 3 | `pythonsecurity:S8707`（`7` 项 + `3` 处同源分支） | 采用纯代码纵深防御修复、**零 Sonar 忽略豁免**，沿用 PR #125 已验证范式：`GITHUB_STEP_SUMMARY` 与 `GITHUB_OUTPUT` 改从受信任环境变量读取；其余 CLI 路径参数按所属根目录（`os.getcwd()` 与 `$RUNNER_TEMP` / `tempfile.gettempdir()`）执行 `os.path.realpath` + `startswith(root + os.sep)` 边界校验。 |
| 4 | 顺带修复 `scan-web` 静默上传与阻断失效 | 从环境读取 `GITHUB_OUTPUT` 自动根治漏传 `--github-output` 导致的输出全空问题；同时在 [.github/actions/scan-web/action.yml](../../.github/actions/scan-web/action.yml) 的失败兜底步骤中显式阻断 `inputs.upload == 'always' && steps.upload.outcome != 'success'`。 |
| 5 | 交付边界 | 本次仅在既有分支 `fix/codeql-web-sarif-postprocessing` 落盘本设计文档，不新建分支，不修改代码、测试、工作流或配置文件。 |

---

## 1. 故障现状与问题全量台账

### 1.1 CI 与 SonarQube Cloud 门禁结果

在 PR [#148](https://github.com/SSBContestRunner/ssb_runner/pull/148)（提交 `62493642`）的检查中，仅 **2 项 SonarQube Cloud 检查失败**，其余工作流检查（Static Analysis、Test & Coverage、Compile、CodeQL、OSV-Scanner、Packaging Verification、Web build）均未报异常：

1. **`SonarCloud Code Analysis`（FAILURE）**：内置 `Sonar way` Quality Gate 在 `new_security_rating` 不通过。
2. **`CI / Code Quality (SonarQube Cloud)`（FAILURE）**：[check_sonar_gate.py](../../tool/ci/check_sonar_gate.py) 强制要求 Overall Code 与 New Code 均为 `0 issues` 且 `0 security issues`，门禁拦截退出。

| 指标 | 实际值 | 阈值 / 要求 | 状态 |
| --- | ---: | ---: | :---: |
| `violations` / `new_violations` | `9` | `0` | FAIL |
| `software_quality_security_issues` / `new_software_quality_security_issues` | `7` | `0` | FAIL |
| `new_security_rating` | `3.0` (C) | `1.0` (A) | FAIL |
| `new_reliability_rating` | `1.0` (A) | `1.0` (A) | PASS |
| `new_maintainability_rating` | `1.0` (A) | `1.0` (A) | PASS |

### 1.2 Open 问题全量台账（`tool/ci/check_web_scan.py`）

由于 [sonar-project.properties](../../sonar-project.properties#L5) 将整个 `tool` 目录列为 `sonar.sources`，SonarQube Cloud 对 [tool/ci/check_web_scan.py](../../tool/ci/check_web_scan.py) 检出以下全部 `9` 个 Open Issues（均处于 `OPEN` 状态）：

| # | Issue Key | 规则 | 类型 / MQR 严重度 | 位置与函数 | 告警信息与污点链路 |
| :---: | :--- | :--- | :--- | :--- | :--- |
| 1 | `AaJvm1qOzVP6PkO6XjlQ` | `pythonsecurity:S8707` | Vulnerability / SECURITY **HIGH** | L246 `load_entries()` | `Path Traversal via faulty LLM-supplied CLI arguments`（L771 `parse_args` → L776 `args.manifest` → L244 `load_entries` → L246 `path.read_text()`） |
| 2 | `AaJvm1qOzVP6PkO6XjlU` | `pythonsecurity:S8707` | Vulnerability / SECURITY **HIGH** | L314 `parse_lockfile()` | `Path Traversal via faulty LLM-supplied CLI arguments`（L771 `parse_args` → L776 `args.lockfile` → L332 `apply_version_pins` → L314 `path.read_text()`） |
| 3 | `AaJvm1qOzVP6PkO6XjlS` | `pythonsecurity:S8707` | Vulnerability / SECURITY **HIGH** | L353 `read_digests()` | `Path Traversal via faulty LLM-supplied CLI arguments`（L771 `parse_args` → L777 `args.pre_scan_digests` → L380 `verify_inputs` → L353 `path.read_text()`） |
| 4 | `AaJvm1qOzVP6PkO6XjlN` | `python:S8786` | Code Smell / RELIABILITY **MEDIUM** | L552 `match_entry()` | `Simplify this regular expression to reduce its runtime, as it has super-linear performance due to backtracking.`（`re.search(r'\w+=\w+\.\w+\("/\+\$"', window)`） |
| 5 | `AaJvm1qOzVP6PkO6XjlO` | `python:S8786` | Code Smell / RELIABILITY **MEDIUM** | L553 `match_entry()` | `Simplify this regular expression to reduce its runtime, as it has super-linear performance due to backtracking.`（`re.search(r'\w+=\w+\.\w+\([^)]*,""\)', window)`） |
| 6 | `AaJvm1qOzVP6PkO6XjlR` | `pythonsecurity:S8707` | Vulnerability / SECURITY **HIGH** | L653 `read_inputs()` | `Path Traversal via faulty LLM-supplied CLI arguments`（L771 `parse_args` → L775 `args.inputs_file` → L653 `path.read_text()`） |
| 7 | `AaJvm1qOzVP6PkO6XjlT` | `pythonsecurity:S8707` | Vulnerability / SECURITY **HIGH** | L721 `write_summary()` | `Path Traversal via faulty LLM-supplied CLI arguments`（L771 `parse_args` → L833 `args.summary` → L721 `path.open("a")`） |
| 8 | `AaJvm1qOzVP6PkO6XjlV` | `pythonsecurity:S8707` | Vulnerability / SECURITY **HIGH** | L740 `write_record()` | `Path Traversal via faulty LLM-supplied CLI arguments`（L771 `parse_args` → L831 `args.review_json` → L740 `path.write_text()`） |
| 9 | `AaJvm1qOzVP6PkO6XjlP` | `pythonsecurity:S8707` | Vulnerability / SECURITY **HIGH** | L828 `main()` | `Path Traversal via faulty LLM-supplied CLI arguments`（L771 `parse_args` → L828 `args.upload_sarif.write_text()`） |

> **同源潜在分支（必须一并纳入修复）**：除上述 `7` 条已报出的 `S8707` 外，脚本内还存在 `3` 条同源 `args.*` 路径流入文件 sink 的分支：`write_failure_summary()`（L728，`args.summary` → `path.open("a")`）、`write_github_outputs()`（L749，`args.github_output` → `path.open("a")`）以及 `except ProcessFailure:` 分支中的 `write_record(args.review_json, ...)`（L857）。若仅修表面 `7` 处而遗漏这些分支，复扫时仍可能暴露新告警或残留越界写风险。

### 1.3 顺带发现的严重隐患：`scan-web` 上传被静默跳过且阻断门禁失效

核查 `Security / CodeQL (compiled Web assets)` 日志（Run `49114998443` / Job `151083182672`）发现：

- [.github/actions/scan-web/action.yml](../../.github/actions/scan-web/action.yml#L71-L79) 在调用 `python3 tool/ci/check_web_scan.py` 时，**漏传了 `--github-output "$GITHUB_OUTPUT"`**（而脚本中 `--github-output` 默认为 `None`）。
- 审核步骤执行完成并输出 `Reviewed compiled Web SARIF: 30 raw, 30 filtered, 0 retained, 0 blocking` 后，因未写入 `$GITHUB_OUTPUT`，`steps.review.outputs`（`upload-sarif`、`review-json`、`failed`、`blocking`）**全部为空字符串**，直接导致以下 3 个后果：
  1. **`Upload reviewed SARIF to GitHub Security` 被跳过（`outcome=skipped`）**：L86 条件 `steps.review.outputs.upload-sarif != ''` 为假，未执行上传；随后的 `Record upload status`（L109）实际打印了 `##[error]Reviewed SARIF upload failed: outcome=skipped`，但该步骤未 `exit 1`，掩盖了失败并让整个 job 呈现绿勾；
  2. **证据归档缺漏**：`Preserve raw and reviewed evidence`（L118–120）仅归档了原始 `*.sarif`，漏掉了审核后 SARIF 与 `review.json`；
  3. **阻断门禁失效**：`Fail on blocking findings or process failure`（L125–128）仅检查 `steps.review.outputs.failed == 'true'` 与 `steps.review.outputs.blocking == 'true'`，输出为空时即使存在真实 ReDoS 或未审核 High 告警也无法阻断任务。

---

## 2. 问题组 1 修复设计：消除正则非线性能回溯（`python:S8786`，2 项）

### 2.1 根因说明

[tool/ci/check_web_scan.py](../../tool/ci/check_web_scan.py#L552-L553) 在 `match_entry()` 的 `share_payload_fallback` 分支中使用了两条无起始锚点、前导 `\w+` 的 `re.search`：

```python
trailing_slash = re.search(r'\w+=\w+\.\w+\("/\+\$"', window)
replace_call = re.search(r'\w+=\w+\.\w+\([^)]*,""\)', window)
```

当输入包含连续 `\w` 字符且后续无法匹配 `=` 或 `)` 时（第 2 条还叠加了 `[^)]*`），回溯型正则引擎会在每个位置重复扫描并回退，最坏时间复杂度为 $O(n^2)$，触发 `python:S8786`。

### 2.2 线性时间替代方案

删除第 552–553 行的两条 `re.search`，复用文件内已有的 `tokenize()`（其底层 `TOKEN_RE` 未触发 `S8786`）与 `IDENTIFIER_RE`，新增纯线性时间 $O(n)$ 辅助函数 `has_trailing_slash_sanitizer(window_lines: list[str]) -> bool`，逐行检查 token 序列：

1. **条件 1（`trailing_slash`）**：存在连续 token `[ID, "=", ID, ".", ID, "(", '"/+$"']`（支持 `"` 或 `'` 包裹且字面量内容为 `/+$`，以及含 `$` 的 JS 标识符，且用 `IDENTIFIER_RE.fullmatch` 校验 `ID`）。
2. **条件 2（`replace_call`）**：存在连续 token `[ID, "=", ID, ".", ID, "("]`，随后单向扫描到同一行中匹配的闭合 `")"`（可按括号深度或同语句闭合扫描），且紧邻该 `")"` 之前的两个 token 为 `","` 与 `'""'`（同样兼容 `""` 与 `''`）。

在 `match_entry()`（L551–556）中改为传入行列表切片 `lines[max(0, line_index - 8) : line_index - 1]`：

```python
if not has_trailing_slash_sanitizer(lines[max(0, line_index - 8) : line_index - 1]):
    return False, "fallback is not used by the trailing-slash sanitizer"
```

该实现与同文件 `helper_context_ok()` / `canonical_line()` 的词法分析风格一致，时间复杂度严格为 $O(n)$，同时比原正则更准确（原生支持 JS `$` 标识符，且不会被字符串字面量内的 `)` 误截断）。

---

## 3. 问题组 2 修复设计：Agentic 路径穿越防护（`pythonsecurity:S8707`，7+3 项）

### 3.1 运行期目录分布实证

在套用根目录边界校验前，必须明确 GitHub Actions 运行期各路径参数所处的真实目录（已通过 `151083182672` 日志核实），**切勿**将 [generate_callsign_pool.py](../../tool/generate_callsign_pool.py#L94-L102) 的单 `os.getcwd()` 边界不加区分地套用到全部参数：

| 参数 / 变量 | 运行期实际位置（CI 日志实证） | 所属信任根 | 处理策略 |
| --- | --- | --- | --- |
| `--manifest` | `tool/ci/web_scan_reviews.json`（位于工作区） | `os.getcwd()` | 校验位于工作区根内 |
| `--lockfile` | `pubspec.lock`（位于工作区） | `os.getcwd()` | 校验位于工作区根内 |
| `--bundle` | `build/web`（位于工作区） | `os.getcwd()` | 顺带校验位于工作区根内保持一致 |
| `--pre-scan-digests` | `$RUNNER_TEMP/web.sha256`（`/home/runner/work/_temp/...`，**工作区外**） | `RUNNER_TEMP` | 校验位于临时目录根内 |
| `--inputs-file` | `$RUNNER_TEMP/web-scan-inputs.env` | `RUNNER_TEMP` | 校验位于临时目录根内 |
| `--upload-sarif` | `$RUNNER_TEMP/web-scan-reviewed.sarif` | `RUNNER_TEMP` | 校验位于临时目录根内 |
| `--review-json` | `$RUNNER_TEMP/web-scan-review.json` | `RUNNER_TEMP` | 校验位于临时目录根内（且须先于 `try:` 执行） |
| `--results`（`RESULTS`） | `/home/runner/work/ssb_runner/results`（**工作区父目录，既不在 `cwd` 也不在 `$RUNNER_TEMP`**） | CodeQL Action 输出目录 | 实测未触发 `S8707`；**不得误套 `cwd` 或 `RUNNER_TEMP` 边界** |
| `$GITHUB_STEP_SUMMARY` | GitHub Runner 注入的命令文件 | 环境变量 | 移除 CLI 参数，直接读取环境变量 |
| `$GITHUB_OUTPUT` | GitHub Runner 注入的命令文件 | 环境变量 | 移除 CLI 参数，直接读取环境变量 |

### 3.2 分层 A：Runner 命令文件改由受信任环境变量读取

参照 [check_sonar_gate.py](../../tool/ci/check_sonar_gate.py#L388-L393) 与 [check_sonar_gate.py](../../tool/ci/check_sonar_gate.py#L405) 的已通过扫描写法：

1. 从 `main()` 的 `argparse` 定义中移除 `--summary` 与 `--github-output`。
2. 调整函数签名为 `main(argv: list[str] | None = None, *, env: Mapping[str, str] | None = None) -> int`，内部取 `active_env = os.environ if env is None else env`。
3. 辅助读取：
   - `summary_path = active_env.get("GITHUB_STEP_SUMMARY", "").strip()`（为空时跳过写摘要）；
   - `github_output_path = active_env.get("GITHUB_OUTPUT", "").strip()`（为空时跳过写输出）。
4. 一次性切断 `write_summary()`（L721）、`write_failure_summary()`（L728）和 `write_github_outputs()`（L749）上的 `argparse` 污点链。

### 3.3 分层 B：CLI 路径参数按根目录做 `realpath` + `startswith` 边界校验

参照 [generate_callsign_pool.py](../../tool/generate_callsign_pool.py#L94-L102) 已通过 SonarQube Cloud 校验的 `S8707` Sanitizer 范式，新增统一校验函数：

```python
def resolve_confined_path(
    raw_path: Path | str,
    base_dir: Path | str,
    *,
    stage: str,
) -> Path:
    """Resolve raw_path and ensure it stays strictly inside base_dir."""
    root = os.path.realpath(base_dir)
    resolved = os.path.realpath(raw_path)
    if not resolved.startswith(root + os.sep):
        raise ProcessFailure(
            stage,
            f"Path {raw_path!s} escapes allowed directory {root}",
        )
    return Path(resolved)
```

必须严格遵守以下实现约束（直接对应 Sonar `S8707` 污点引擎识别规则）：

1. **必须带尾部路径分隔符 `root + os.sep`**：防止 Partial Path Traversal（如 `/tmp/work-sibling/file` 错误匹配 `/tmp/work`），同时拒绝目录本身（`resolved == root`）。
2. **禁止将校验条件藏进 `any(...)` 生成器表达式**：保持直线式 `os.path.realpath` → `startswith(root + os.sep)` 结构，确保 Sonar 静态污点分析引擎稳定识别 sanitizer。
3. **分组根目录映射**：
   - **工作区根** `workspace_root = os.getcwd()`：校验 `--manifest`（`stage="manifest"`）、`--lockfile`（`stage="manifest"`）及 `--bundle`（`stage="artifacts"`）；
   - **临时目录根** `temp_root = active_env.get("RUNNER_TEMP", "").strip() or tempfile.gettempdir()`：校验 `--pre-scan-digests`（`stage="artifacts"`）、`--inputs-file`（`stage="artifacts"`）、`--upload-sarif`（`stage="reconciliation"`）、`--review-json`（`stage="artifacts"`）。
4. **异常处理顺序（关键）**：
   - 必须在进入 `try:` 块之前先校验 `review_json`（先初始化 `review_json_path: Path | None = None` 并赋值，或放在外层 `try` 之外）：
     - 若 `--review-json` 本身越界，直接记录失败摘要、打印 `::error::`、写出 `outputs = {"failed": "true", "blocking": "false"}` 并返回 `1`，**绝不在 `except ProcessFailure:` 中调用 `write_record(args.review_json, ...)`**；
     - 其余受控 `ProcessFailure` 才在 `except ProcessFailure:` 中写入经过边界校验的 `review_json_path`。
   - 这样既防止恶意越界 `--review-json` 在失败分支被写入宿主机任意文件，也彻底消除 `L857 → L740` 的潜在 `S8707` 路径。

### 3.4 方案对比归档（为何不做 Sonar 规则豁免）

| 选项 | 机制概述 | 评估结论 |
| --- | --- | --- |
| **纯代码分层修复（已选定）** | `S8786` 改用 $O(n)$ token 匹配；`S8707` 区分环境变量与双根目录 `realpath` + `startswith(root + os.sep)` 边界校验 | **采纳**：保持仓库全仓零 Sonar 豁免，具备真实纵深防御价值，且一并修复 `GITHUB_OUTPUT` 静默失效缺陷。 |
| 在 `sonar-project.properties` 配置 `sonar.issue.ignore.multicriteria` | 仅修 2 处 `S8786`，对 `tool/ci/check_web_scan.py` 屏蔽 `pythonsecurity:S8707` | **不采纳**：违背 PR #125 确立的零豁免基线，仍可能因 `GITHUB_OUTPUT` 漏传导致上传失效。 |

---

## 4. 顺带修复设计：`scan-web` 上传门禁与输出链路加固

针对第 1.3 节定位的 [.github/actions/scan-web/action.yml](../../.github/actions/scan-web/action.yml) 缺陷，后续实施需同步完成以下两项微调：

1. **简化 `Review and classify raw SARIF` 调用参数（L71–79）**：
   - 删除 `--summary "$GITHUB_STEP_SUMMARY"`（`check_web_scan.py` 直接从环境读取 `GITHUB_STEP_SUMMARY` 与 `GITHUB_OUTPUT`，不再依赖容易漏传的 CLI 开关）。
   - 一旦 `GITHUB_OUTPUT` 正常写入，`Upload reviewed SARIF to GitHub Security` 与 `Preserve raw and reviewed evidence` 即可自动恢复工作（同时归档 raw SARIF、reviewed SARIF 与 `review.json`）。
2. **加固 `Fail on blocking findings or process failure` 条件（L124–129）**：
   - 改为带 `always()` 的门禁判断，覆盖“要求上传但上传被跳过或失败”的情形：

   ```yaml
   - name: Fail on blocking findings or process failure
     if: >-
       always() && (
         steps.scan.outcome != 'success' ||
         steps.review.outputs.failed == 'true' ||
         steps.review.outputs.blocking == 'true' ||
         (inputs.upload == 'always' && steps.upload.outcome != 'success')
       )
   ```

   - 同时在 `Record upload status` 或失败日志中明确打印 `inputs.upload`、`steps.upload.outcome`、`steps.review.outputs.failed`、`steps.review.outputs.blocking`，杜绝“日志报 `::error::` 但 job 仍绿灯通过”的静默假绿。

---

## 5. 单元测试改造与回归用例设计（`tool/ci/test_check_web_scan.py`）

### 5.1 CI `Static Analysis` 环境避坑点

在 GitHub Actions `Static Analysis` 作业中，运行器环境变量已预设 `RUNNER_TEMP=/home/runner/work/_temp`，而 Python `tempfile.TemporaryDirectory()` 默认创建在 `/tmp` 下。若测试不显式控制当前工作目录与 `env`，本地测试通过的代码在 CI 中会因路径不在 `cwd` 或 `$RUNNER_TEMP` 下而失败。

### 5.2 夹具改造与新增回归用例

参照 [test_generate_callsign_pool.py](../../tool/test_generate_callsign_pool.py#L51-L75) 的已验证模式：

1. **夹具隔离**：在 `Harness` / `TestCase.setUp` 中保存原 `os.getcwd()` 并在 `addCleanup` 恢复，测试期间 `os.chdir(self.root)` 使 `bundle`、`manifest`、`lockfile` 位于当前工作目录内；调用 `cws.main(argv, env=...)` 时显式注入：
   - `RUNNER_TEMP=str(self.root)`
   - `GITHUB_STEP_SUMMARY=str(self.summary)`
   - `GITHUB_OUTPUT=str(self.github_output)`
2. **新增 `S8707` 越界防护用例**：
   - 分别覆盖工作区参数（`--manifest`、`--lockfile`、`--bundle`）与临时目录参数（`--pre-scan-digests`、`--inputs-file`、`--upload-sarif`、`--review-json`）；
   - 测试越界形态：`../outside`、目录外绝对路径、根目录本身 `.`、同前缀兄弟目录（`<root>-sibling/file`）以及指向根目录外的符号链接；
   - 断言全部返回失败（退出码 `1`）、不写出 `upload.sarif`、且当 `--review-json` 本身越界时不向越界目标写文件（`--review-json` 越界时仍可通过 `GITHUB_STEP_SUMMARY` 与 `GITHUB_OUTPUT` 看到 `failed=true`）。
3. **新增 `S8786` 词法替换与环境变量输出用例**：
   - 验证 `share_payload_fallback` 在含 `$` 标识符、长连续非匹配标识符序列（性能无退化）、字符串字面量内含 `)` 时正确识别，且在缺失 `/+$` 或 `""` 替换调用时正确拒绝过滤；
   - 验证无需 `--summary` / `--github-output` 参数即可从 `env` 写入摘要与输出，且在模拟宿主环境存在无关 `RUNNER_TEMP=/tmp/unrelated` 时通过传入 `env` 仍稳定通过。

---

## 6. 后续实施与验收清单

代码实施后需逐项确认：

1. **本地验证**：
   - `python3 -m unittest discover -s tool/ci -p 'test_check_web_scan.py' -v`（并在 `RUNNER_TEMP=/tmp/unrelated` 环境下复跑确认隔离性）
   - `pipx run ruff==0.17.7 check tool`
   - `pipx run ruff==0.17.7 format --check tool`
2. **PR #148 远端 CI 复验**：
   - `SonarCloud Code Analysis` 与 `CI / Code Quality (SonarQube Cloud)` 均通过，PR #148 Open Issues 从 `9` 降为 `0`，`new_security_rating` 恢复 `A (1.0)`；
   - `Security / CodeQL (compiled Web assets)` 日志中确认 `Upload reviewed SARIF to GitHub Security` 不再 `skipped`，且摘要出现 `Code Scanning upload: reviewed copy processed`（若出现权限或处理错误则正确阻断）；
   - 工件 `web-codeql-<run_id>-<attempt>` 同时包含原始 SARIF、审核后 SARIF 与 `web-scan-review.json`。
