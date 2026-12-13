# SonarQube Cloud 扫描问题修复技术方案

> 状态：已实施，CI 已启用质量门禁（[#125](https://github.com/SSBContestRunner/ssb_runner/pull/125)）。
> 分支：`docs/sonar-issues-remediation-design`（基于 `origin/main@b19ac43`）
> 日期：`2026-12-12`
> 扫描基线：`SonarQube Cloud`（组织 `ssbcontestrunner`、项目 `SSBContestRunner_ssb_runner`、`main` 分支分析 `2026-12-12T13:47:08Z`，commit `b19ac434`）
> 关联文档：[ci_code_quality_report_design.md](./ci_code_quality_report_design.md)
> 设计阶段的改动范围：
> - 修改：[deploy/cloudflare/crash-proxy/src/index.ts](../../deploy/cloudflare/crash-proxy/src/index.ts)、[deploy/cloudflare/crash-proxy/test/index.test.ts](../../deploy/cloudflare/crash-proxy/test/index.test.ts)、[tool/generate_callsign_pool.py](../../tool/generate_callsign_pool.py)、[tool/prune_callsigns.dart](../../tool/prune_callsigns.dart)（仅注释）、[.github/workflows/ci.yml](../../.github/workflows/ci.yml)（`code-quality` job 追加 CI Quality Gate 校验步骤）
> - 新增：`tool/test_generate_callsign_pool.py`、`tool/ci/check_sonar_gate.py`、`tool/ci/test_check_sonar_gate.py`
> - 本次落盘边界：仅固化设计方案文档，**不修改任何代码、测试或配置**

---

## 0. 结论摘要

| # | 议题 | 已确认决策 |
|---|---|---|
| 1 | 修复目标 | 清零 SonarQube Cloud `main` 基线的全部 `5` 个 Open 问题（`3` Vulnerabilities + `2` Code Smells），将 `security_rating` 从 **C (3.0)** 恢复至 **A (1.0)**。 |
| 2 | `typescript:S8786`（2 项） | 在 [deploy/cloudflare/crash-proxy/src/index.ts](../../deploy/cloudflare/crash-proxy/src/index.ts) 中抽取无正则、严格 $O(n)$ 的 `normalizeOrigin()` 辅助函数，替换第 81 行与第 555 行的 `.replace(/\/+$/, '')`。 |
| 3 | `pythonsecurity:S8707`（2 项） | 在 [tool/generate_callsign_pool.py](../../tool/generate_callsign_pool.py) 中新增 `resolve_workspace_path()`，遵循 Sonar 识别的 `os.path.realpath` + `startswith(base_dir + os.sep)` 范式约束 `--existing` 与 `--out` 不越出当前工作目录。 |
| 4 | `pythonsecurity:S8706`（1 项，**已确认方案 A**） | 移除 `--scp` CLI 参数，改由受信任环境变量 `SCP_DB_PATH` 指定 `SCP.DB` 路径，校验文件存在后以只读 URI（`?mode=ro`）打开 SQLite；同步更新 [tool/generate_callsign_pool.py](../../tool/generate_callsign_pool.py) 文档头与 [tool/prune_callsigns.dart](../../tool/prune_callsigns.dart) 注释。 |
| 5 | 自定义 Quality Gate（CI 门禁替代） | SonarQube Cloud Free 计划服务端禁止绑定自定义 Quality Gate（`POST /api/qualitygates/select` 返回 `403`）；改为在 [.github/workflows/ci.yml](../../.github/workflows/ci.yml) 的 `code-quality` job 中新增纯标准库脚本 `tool/ci/check_sonar_gate.py`，复用 OIDC 短期 `SONAR_TOKEN` 与 `.scannerwork/report-task.txt` 轮询 Compute Engine 完成后，在保留内置 `Sonar way` 检查的基础上，强制校验 **Overall Code + New Code 均为 `0 issues` 且 `0 security issues`**。 |
| 6 | 代码重复项（`0.3%`，6 块 / 5 文件） | 远低于 3% 质量门禁且无 Issue，明确**不在本次修复范围内**。 |
| 7 | 本次落盘边界 | 本文档仅固化方案设计，**不修改任何代码、测试、工作流或配置文件**。 |

---

## 1. 扫描报告基线与问题全量台账

通过 `sonar` CLI（`v1.14.0`，连接 `https://sonarcloud.io`，项目 `SSBContestRunner_ssb_runner`）拉取的 `main` 最新扫描（分析 UUID：`7e08b659-eaf0-4fcb-bffe-8ff25a77770e`，时间 `2026-12-12T13:47:08+0000`，提交 `b19ac434`）结果如下。

### 1.1 全量指标快照（`main@b19ac434`）

| 指标 | 当前值 | 评级 / 状态 | 说明 |
|---|---|---|---|
| 代码行数（`ncloc`） | `38,925` | — | Dart `36,801` / PowerShell `826` / TypeScript `680` / Python `459` / JavaScript `159` |
| 测试覆盖率（`coverage`） | `96.2%` | 良好 | `13,556` 行待覆盖，`520` 行未覆盖 |
| 重复行密度（`duplicated_lines_density`） | `0.3%` | 良好 | `168` 行 / `6` 块 / `5` 文件，远低于 3% 阈值 |
| Bugs（`bugs`） | `0` | Reliability **A** (`1.0`) | MQR Reliability 问题 `2`（对应下面 2 条 TS 正则回溯问题） |
| Vulnerabilities（`vulnerabilities`） | **`3`** | **Security C (`3.0`)** | MQR Security 问题 `3`（2 HIGH + 1 MEDIUM） |
| Code Smells（`code_smells`） | **`2`** | Maintainability **A** (`1.0`) | legacy 技术债 `40min`，MQR Maintainability 问题 `0` |
| Security Hotspots | `0` | Security Review **A** (`1.0`) | `security_hotspots_reviewed = 100.0%` |
| Quality Gate | `Not computed`（`main`） | PR `#105`/`#120`/`#121` 均为 `OK` | `main` 目前仅 1 次基线分析，尚无 New Code 对比周期；近期 PR 新增问题均为 `0` |
| Open Issues 总数 | **`5`** | 预计总修复耗时 `130min` | 无 `CONFIRMED` / `ACCEPTED` / `FALSE_POSITIVE` 状态的其余问题 |

> 当前 Dart 代码（`lib/`、`tool/**/*.dart`）为 **0 问题**；全部 5 个 Open 问题均落在 2 个非 Dart 文件中。

### 1.2 Open 问题台账

| # | Issue Key | 规则 | 类型 / MQR 严重度 | 文件与位置 | 估算工时 | 告警信息与污点链路 |
|---|---|---|---|---|---|---|
| 1 | `AaJqgr_LFgSv61fTvsmc` | `typescript:S8786` | Code Smell / Reliability **MEDIUM** | [index.ts](../../deploy/cloudflare/crash-proxy/src/index.ts#L81)（L81，cols 40–46） | `20min` | `Simplify this regular expression to reduce its runtime, as it has super-linear performance due to backtracking.` |
| 2 | `AaJqgr_LFgSv61fTvsmd` | `typescript:S8786` | Code Smell / Reliability **MEDIUM** | [index.ts](../../deploy/cloudflare/crash-proxy/src/index.ts#L555)（L555，cols 50–56） | `20min` | 同上（直接处理外部 HTTP 请求头 `Origin`） |
| 3 | `AaJqgr9qFgSv61fTvsmb` | `pythonsecurity:S8707` | Vulnerability / Security **HIGH** | [generate_callsign_pool.py](../../tool/generate_callsign_pool.py#L101)（L101，cols 9–37） | `30min` | `Path Traversal via faulty LLM-supplied CLI arguments in generate_callsign_pool.load_existing()`（污点链：L89 `parse_args` → L151 `args` → L162 `args.existing` → L99 `load_existing` → L101 `open()`） |
| 4 | `AaJqgr9qFgSv61fTvsma` | `pythonsecurity:S8707` | Vulnerability / Security **HIGH** | [generate_callsign_pool.py](../../tool/generate_callsign_pool.py#L169)（L169，cols 9–60） | `30min` | `Path Traversal via faulty LLM-supplied CLI arguments in generate_callsign_pool.main()`（污点链：L89 `parse_args` → L151 `args` → L169 `open(args.out, "w", ...)`） |
| 5 | `AaJqgr9qFgSv61fTvsmZ` | `pythonsecurity:S8706` | Vulnerability / Security **MEDIUM** | [generate_callsign_pool.py](../../tool/generate_callsign_pool.py#L117)（L117，cols 11–32） | `30min` | `Connection String Injection via faulty LLM-supplied CLI arguments in generate_callsign_pool.load_scp()`（污点链：L89 `parse_args` → L151 `args` → L161 `args.scp` → L116 `load_scp` → L117 `sqlite3.connect()`） |

---

## 2. 问题组 1 修复设计：Crash Proxy 正则回溯（`typescript:S8786`）

### 2.1 根因分析

1. [parseAllowedOrigins](../../deploy/cloudflare/crash-proxy/src/index.ts#L77-L85)（L81）与 [handleCrashRequest](../../deploy/cloudflare/crash-proxy/src/index.ts#L554-L555)（L555）均调用了无起始锚点的正则 `.replace(/\/+$/, '')` 去除 Origin 末尾的斜杠。
2. 当输入串包含大量连续 `/` 且结尾不是 `/`（例如 `'/' .repeat(n) + 'x'`）时，回溯型正则引擎会在每个位置上反复匹配 `/` 并在末尾 `$` 失败后回溯，最坏时间复杂度为 $O(n^2)$。其中第 555 行直接作用在外部不可信 HTTP 请求头 `Origin` 上，存在被构造长输入拉高 Worker CPU 耗时的风险。
3. 核查 [index.ts](../../deploy/cloudflare/crash-proxy/src/index.ts) 全文其余正则（L335、L403、L404、L409、L410、L411、L489、L668），均已具备 `^...$` 全串锚定或单步无歧义字符类匹配，不存在同类回溯隐患。

### 2.2 具体改动设计

在 [deploy/cloudflare/crash-proxy/src/index.ts](../../deploy/cloudflare/crash-proxy/src/index.ts) 中抽取纯线性时间 $O(n)$、无正则的辅助函数 `normalizeOrigin`，同时消除两处重复归一化逻辑：

```ts
function normalizeOrigin(raw: string): string {
  const trimmed = raw.trim();
  let end = trimmed.length;
  while (end > 0 && trimmed.charCodeAt(end - 1) === 47 /* '/' */) {
    end--;
  }
  return end === trimmed.length ? trimmed : trimmed.slice(0, end);
}
```

两处调用点替换如下：

1. **Line 81（`parseAllowedOrigins`）**：
   ```ts
   for (const part of raw.split(',')) {
     const trimmed = normalizeOrigin(part);
     if (trimmed) result.add(trimmed);
   }
   ```
2. **Line 555（`handleCrashRequest`）**：
   ```ts
   const origin = normalizeOrigin(request.headers.get('origin') ?? '');
   ```

边界输入行为等价对照：

| 输入示例 | 原 `.trim().replace(/\/+$/, '')` 输出 | `normalizeOrigin` 输出 | 说明 |
|---|---|---|---|
| `'https://app.ssbrunner.com'` | `'https://app.ssbrunner.com'` | `'https://app.ssbrunner.com'` | 无尾部 `/` 时零切片直接返回 |
| `'  https://app.ssbrunner.com///  '` | `'https://app.ssbrunner.com'` | `'https://app.ssbrunner.com'` | 去除首尾空白及全部末尾 `/` |
| `'///'` | `''` | `''` | `parseAllowedOrigins` 中跳过；请求校验返回 `403` |
| `''` 或缺失 `Origin` 头 | `''` | `''` | 请求校验返回 `403` |

### 2.3 单元测试补强

在 [deploy/cloudflare/crash-proxy/test/index.test.ts](../../deploy/cloudflare/crash-proxy/test/index.test.ts) 中新增测试用例，验证：

1. `ALLOWED_ORIGINS` 配置项及请求头 `Origin` 携带单个/多个尾部 `/` 与前后空白（如 `'  https://app.ssbrunner.com///  '`）时，仍可精确归一化并匹配放行。
2. 仅由 `/` 构成的恶意或异常 `Origin`（如 `'///'`）归一化为空串后被 `403` 拒绝。

---

## 3. 问题组 2 修复设计：呼号池生成脚本 Agentic 安全加固（`pythonsecurity:S8707` & `S8706`，方案 A）

### 3.1 根因与规则机制

1. SonarQube Cloud 启用了 Agentic Security 污点规则（`pythonsecurity:S8706`、`pythonsecurity:S8707`），将 `argparse.ArgumentParser.parse_args()` 的返回值视为可能由 LLM 代理在 prompt injection 下控制的不可信源。
2. 两条规则的污点链路与机制差异如下：
   - **`S8707`（Path Traversal）**：`args.existing`（L162 → L101 `open()`）与 `args.out`（L169 `open(..., "w")`）未经工作目录边界校验，存在越界读取或覆盖宿主机任意文件的风险。收紧为工作目录内规范路径属于合理的纵深防御改进。
   - **`S8706`（Connection String Injection / CWE-15）**：`args.scp`（L161 → L117 `sqlite3.connect(path)`）被静态污点引擎判定为 CLI 参数流向数据库连接创建。虽然 Python `sqlite3.connect()` 默认 `uri=False` 并不解析 `?mode=...` 等 URI 查询参数，但**关键约束在于 Sonar 污点引擎按漏洞类别绑定 sanitizer**：仅在路径上应用 `os.path.realpath + startswith`（路径穿越 sanitizer）无法保证消除 `S8706`，必须从污点源或 sink 侧切断 CLI 参数直达 `sqlite3.connect()`。

### 3.2 `S8707` 修复设计（Lines 101 & 169）

在 [tool/generate_callsign_pool.py](../../tool/generate_callsign_pool.py) 中引入路径规范化与工作目录边界校验函数 `resolve_workspace_path`：

```python
import os
from pathlib import Path


def resolve_workspace_path(raw_path: str) -> str:
    """Resolve raw_path and ensure it stays strictly inside the working directory."""
    base_dir = os.path.realpath(os.getcwd())
    resolved = os.path.realpath(raw_path)
    if not resolved.startswith(base_dir + os.sep):
        raise ValueError(
            f"path {raw_path!r} is outside the allowed directory {base_dir!r}"
        )
    return resolved
```

必须遵守的安全约束（直接对应 Sonar `S8707` 规则要求）：

1. **必须带尾部路径分隔符 `base_dir + os.sep`**：防止 Partial Path Traversal（例如 `/repo-secret/file` 错误匹配 `startswith("/repo")`）。同时 `resolved.startswith(base_dir + os.sep)` 天然拒绝目录本身（`resolved == base_dir`）。
2. **禁止依赖 `os.path.join(base_dir, raw_path)` 做安全边界**：Python 中若 `raw_path` 为绝对路径，`os.path.join` 会直接丢弃 `base_dir`；直接使用 `os.path.realpath(raw_path)` 对相对路径与绝对路径统一规范化，并用 `startswith(base_dir + os.sep)` 拦截越界与符号链接逃逸。
3. **严格保持执行顺序**：`transform/receive (raw_path) → normalize (os.path.realpath) → sanitize (startswith(base_dir + os.sep)) → use (open)`。
4. **应用位置**：
   - `load_existing(path, stats)`（L101）：改为 `with open(resolve_workspace_path(path), encoding="utf-8") as handle:`。
   - `main()` 写出文件（L169）：先 `out_path = resolve_workspace_path(args.out)`，再 `with open(out_path, "w", encoding="utf-8", newline="\n") as fh:`。

### 3.3 `S8706` 修复设计（Line 117 — 已确认方案 A）

根据已确认的 **方案 A（环境变量读取 `SCP_DB_PATH`）**，将 `SCP.DB` 路径从 CLI 参数迁移至受信任环境变量，彻底切断 `argparse` 到 `sqlite3.connect()` 的污点路径：

1. **移除 `--scp` CLI 参数**：从 `parse_args()` 中移除 `parser.add_argument("--scp", ...)`。
2. **新增 `resolve_scp_db_path()` 并以只读 URI 连接**：

   ```python
   SCP_DB_ENV = "SCP_DB_PATH"


   def resolve_scp_db_path() -> Path:
       raw = os.environ.get(SCP_DB_ENV, "").strip()
       if not raw:
           raise SystemExit(
               f"Missing {SCP_DB_ENV} environment variable. "
               f"Set {SCP_DB_ENV}=/path/to/SCP.DB before running this script."
           )
       db_path = Path(raw).resolve()
       if not db_path.is_file():
           raise SystemExit(f"{SCP_DB_ENV} does not point to a file: {db_path}")
       return db_path
   ```

   在 `load_scp(db_path: Path, min_rate, phone_only, stats)` 中改为：

   ```python
   conn = sqlite3.connect(f"{db_path.as_uri()}?mode=ro", uri=True)
   ```

   设计要点：
   - **100% 匹配 Sonar `S8706` 官方 Compliant Solution**：连接目标仅来源于 `os.environ["SCP_DB_PATH"]`，无任何 CLI 参数参与拼接。
   - **事前存在性校验 + 只读模式**：`db_path.is_file()` + `?mode=ro` 避免路径拼错时 `sqlite3.connect` 静默新建空 `.db` 文件，同时保证脚本绝不修改上游 `SCP.DB`。
   - **跨平台 URI 编码安全**：使用 `Path.as_uri()` 生成合规 `file://` URI（兼容 POSIX 与 Windows 盘符及空格路径）。

3. **迁移后的使用方式**：
   ```bash
   SCP_DB_PATH=/path/to/SCP.DB \
   python3 tool/generate_callsign_pool.py \
       --existing assets/callsign/callsigns.txt \
       --min-rate 100 \
       --phone-only \
       --out assets/callsign/callsigns.txt
   dart run tool/prune_callsigns.dart assets/callsign/callsigns.txt
   ```

4. **全仓文档与注释同步范围**（经全仓 `grep` 核验仅涉及以下 2 处）：
   - [tool/generate_callsign_pool.py](../../tool/generate_callsign_pool.py#L40-L48) 顶部模块 docstring 的 `Usage` 示例。
   - [tool/prune_callsigns.dart](../../tool/prune_callsigns.dart#L6-L10) 顶部文件注释中的前置命令示例。

### 3.4 方案选型对比归档（为何选择方案 A）

| 选项 | 机制概述 | 优点 | 缺点 / 取舍理由 |
|---|---|---|---|
| **方案 A（已选定）** | 移除 `--scp`，改为 `SCP_DB_PATH` 环境变量 + `is_file()` + `?mode=ro` | 100% 对齐 Sonar `S8706` 官方合规范例；维护者无需把下载在仓库外的 `SCP.DB`（如 `~/Downloads/SCP.DB`）拷入仓库目录；无 WAL 文件限制 | CLI 调用格式由 `--scp` 变为前缀环境变量（已核实全仓仅 2 处注释引用） |
| 方案 B（备选未选） | 保留 `--scp`，先 `resolve_workspace_path` 再 `open(..., "rb")` 读入内存后 `sqlite3.connect(":memory:").deserialize()` | 保持 CLI 参数完全不变 | 强制要求 `SCP.DB` 放在仓库工作目录内；不支持 WAL 模式数据库 |
| 方案 C（治标未选） | 不改代码，在 SonarCloud 将 `AaJqgr9qFgSv61fTvsmZ` 标为 `FALSE_POSITIVE` | 零代码改动 | 依赖平台手工状态操作，且未补齐工作目录只读校验与错误提示 |

### 3.5 Python 单元测试与代码规范约束

1. **新增测试文件 `tool/test_generate_callsign_pool.py`**：
   使用 Python 标准库 `unittest` + `tempfile.TemporaryDirectory`（零第三方依赖），覆盖以下场景：
   - 正常合并去重、`--min-rate` 阈值过滤、`--phone-only` 与 `--all-modes`、非法字符清洗与排序输出；
   - `S8707` 边界防护：`--existing` 与 `--out` 传入 `../outside.txt`、仓库外绝对路径、工作目录本身以及同前缀兄弟目录欺骗（如 `<cwd>-sibling/file.txt`）时均抛出 `ValueError` 并拒绝访问；
   - `S8706` 环境与数据库校验：`SCP_DB_PATH` 缺失/空白、指向不存在路径、指向目录时以明确信息退出；有效只读 SQLite 可正常读取而不产生写文件或修改时间变化。
2. **注意 `sonar-project.properties` 与 CI Ruff 约束**：
   - [sonar-project.properties](../../sonar-project.properties#L5) 将整个 `tool` 目录列为 `sonar.sources`（而非 `sonar.tests`），因此新增的 `tool/test_generate_callsign_pool.py` 同样会被 SonarQube Cloud 扫描；编写测试时须直接调用 `main([...])` 与内部函数、避免读取 `sys.argv`、妥善关闭 `sqlite3.Connection`（配合 `with` 或 `try/finally`）。
   - CI `static-analysis` 对 `tool/` 执行 `pipx run ruff==0.17.7 check tool` 与 `pipx run ruff==0.17.7 format --check tool`（规则见 [ruff.toml](../../ruff.toml)），修改与新增 Python 代码须严格通过 `ruff` 检查与格式化检查。

---

## 4. CI 侧 Quality Gate 强制门禁设计（替代 SonarCloud Free 套餐限制）

### 4.1 背景与平台限制实证

1. **SonarQube Cloud Free 套餐限制**：经通过 `sonar` CLI 实测验证，组织 `ssbcontestrunner` 的订阅级别为 `"subscription": "FREE"`。虽然服务端允许通过 API 复制内置 `Sonar way`（`id=9`）生成自定义 Quality Gate，但在尝试通过 `POST /api/qualitygates/select` 将其绑定至项目 `SSBContestRunner_ssb_runner` 时，服务端返回：
   ```json
   HTTP 403: {"errors":[{"msg":"Organization '17a9d415-4dfe-4979-a0fc-7349420ed157' is not allowed to modify Quality gates"}]}
   ```
   Web 控制台亦不向 Free 组织开放自定义门禁绑定入口（未生效的临时门禁 `id=168682` 已清理销毁，组织内仅保留内置 `Sonar way`）。
2. **内置 `Sonar way` 的缺口**：内置 `Sonar way` 仅校验 New Code 的评级、覆盖率（`≥ 80%`）、重复率（`≤ 3%`）与安全热点审阅（`100%`）。在 MQR 模式下，少量 `LOW`/`MEDIUM` Code Smell 仍可能维持 Maintainability A 而不触发阻断；同时 `main` 分支存量 `5` 个问题也不会触发内置门禁失败，无法满足 **`0 issues` 且 `0 security issues`** 的硬约束。

### 4.2 总体架构与无竞态同步机制

在 [.github/workflows/ci.yml](../../.github/workflows/ci.yml) 的 `code-quality` job 中直接复用已接入的 Secretless OIDC 认证与扫描产出，新增纯 Python 标准库门禁脚本 `tool/ci/check_sonar_gate.py`：

```text
Authenticate with SonarQube Cloud (OIDC)  [sonarqube-auth-action@v1 -> 写入短期 SONAR_TOKEN 到 GITHUB_ENV]
   │
   ▼
Scan with SonarQube Cloud                 [sonarqube-scan-action@v8.5.1 -> 生成 .scannerwork/report-task.txt]
   │
   ▼
Enforce SonarQube Quality Gate            [python3 tool/ci/check_sonar_gate.py]
   ├─ 1. 读取 .scannerwork/report-task.txt -> 白名单校验 serverUrl & ceTaskUrl (https://sonarcloud.io)
   ├─ 2. 轮询 ceTaskUrl (Bearer $SONAR_TOKEN, 每 3s, 上限 300s) -> 等待 status=SUCCESS 并取 analysisId
   ├─ 3. 检查 /api/qualitygates/project_status?analysisId=... -> 保留内置 Sonar way 校验
   ├─ 4. 检查 /api/measures/component (branch 或 pullRequest) -> Overall + New Code 均须为 0
   └─ 5. 失败时拉取 /api/issues/search 明细 -> 输出表格至 stdout & $GITHUB_STEP_SUMMARY 并 exit 1
```

无竞态与安全校验要点：

1. **零长期密钥**：直接读取 `SonarSource/sonarqube-auth-action@v1` 自动导出至环境变量的 30 分钟短期、项目级 OIDC `SONAR_TOKEN`，无需在仓库配置长期 `SONAR_TOKEN` Secret。
2. **固定本地路径 + URL 白名单防 SSRF**：脚本仅读取固定路径 `.scannerwork/report-task.txt`（不接收外部路径参数）；解析后强制校验 `serverUrl == "https://sonarcloud.io"` 且 `ceTaskUrl` 以 `"https://sonarcloud.io/api/ce/task?id="` 开头，防止意外凭据外泄。
3. **Compute Engine 同步等待**：`sonarqube-scan-action` 上传扫描包后服务端异步计算指标；必须先轮询 `ceTaskUrl` 直至 `task.status == "SUCCESS"` 并拿到 `analysisId`，才能查询对应本次分析的 Quality Gate 与度量结果（`FAILED`、`CANCELED` 或 300 秒超时均立即失败退出）。
4. **精准识别扫描维度**：优先从 `report-task.txt` 的 `dashboardUrl` 查询参数提取 `pullRequest=<N>` 或 `branch=<name>`；若缺失则兜底读取 GitHub Actions 环境变量（`GITHUB_EVENT_NAME` / `GITHUB_REF_NAME`）。

### 4.3 双层校验规则与实测 API 结构

脚本依次执行两层门禁校验，任一层不满足即判定失败：

1. **检查 1 — 保留内置 `Sonar way` 门禁**
   调用 `GET /api/qualitygates/project_status?analysisId=<analysisId>`：
   - 要求 `projectStatus.status` 为 `"OK"` 或 `"NONE"`（保留覆盖率 `≥ 80%`、重复率 `≤ 3%`、安全热点 `100%` 审阅及三项 A 评级；其中 `"NONE"` 仅在分支首轮扫描尚无 New Code 基线时返回，此时由检查 2 的 Overall 指标兜底拦截）。
   - 若返回 `"ERROR"` 或 `"WARN"`，直接输出失败条件清单并判定门禁不通过。

2. **检查 2 — 强制 `0 issues` + `0 security issues`（Overall Code + New Code）**
   调用 `GET /api/measures/component`（参数 `component=SSBContestRunner_ssb_runner`，按本次维度附带 `branch=<name>` 或 `pullRequest=<N>`，`metricKeys=violations,software_quality_security_issues,new_violations,new_software_quality_security_issues`）。
   经实测 SonarQube Cloud 该接口返回结构存在两类字段位置，脚本须按指标分类解析：

   | 指标 Key | 作用域 | JSON 取值路径 | 门禁条件 | 说明 |
   |---|---|---|---|---|
   | `violations` | Overall Code | `measure["value"]` | `int(val) == 0` | 全量未解决 Issues 必须为 0 |
   | `software_quality_security_issues` | Overall Code | `measure["value"]` | `int(val) == 0` | 全量 Security Issues 必须为 0 |
   | `new_violations` | New Code | `measure["periods"][0]["value"]` | `int(val) == 0` | 新增 Issues 必须为 0（注意无顶层 `value`） |
   | `new_software_quality_security_issues` | New Code | `measure["periods"][0]["value"]` | `int(val) == 0` | 新增 Security Issues 必须为 0（注意无顶层 `value`） |

   > **PR 与 `main` 语义差异说明**：在 PR 扫描中，SonarQube Cloud 自动将 `violations` 与 `software_quality_security_issues` 限定为该 PR 变更集范围；在 `main` 分支扫描中，则反映仓库全量基线。因此该组规则可同时保证“PR 零引入”与“主干零存量”。

### 4.4 失败诊断输出与 `$GITHUB_STEP_SUMMARY`

当任一指标 `> 0` 或内置 `Sonar way` 失败时，脚本执行以下诊断输出：

1. 调用 `GET /api/issues/search?componentKeys=SSBContestRunner_ssb_runner&[branch|pullRequest]=...&resolved=false&ps=20` 拉取最多 20 条未解决明细。
2. 向标准输出及 `$GITHUB_STEP_SUMMARY`（如环境变量存在）写入 Markdown 报告：
   - **门禁指标汇总表**：逐项列出内置 `Sonar way` 状态及 4 项 `0` 阈值指标的当前值与通过状态；
   - **违规 Issue 明细表**：展示 Key、规则、MQR 严重度/类型、文件与行号、摘要信息；
   - **直达链接**：输出 `dashboardUrl`，方便开发者一键跳转 SonarQube Cloud 查看完整上下文。
3. 以非零退出码（`1`）终止步骤。

### 4.5 `.github/workflows/ci.yml` 改动与降级/安全边界

在 [.github/workflows/ci.yml](../../.github/workflows/ci.yml) 的 `code-quality` job（L406–L417）调整如下：

1. **`Authenticate with SonarQube Cloud (OIDC)`**：保留 `continue-on-error: true`（避免上游 OIDC 握手偶发不可用时在无凭证情况下触发未知错误）。
2. **`Scan with SonarQube Cloud`**：设置 `id: sonar-scan` 并移除 `continue-on-error: true`（仅当 `steps.sonar-auth.outcome == 'success'` 时运行）。
3. **新增 `Enforce SonarQube Quality Gate (0 issues / 0 security issues)`**：
   ```yaml
   - name: Enforce SonarQube Quality Gate (0 issues / 0 security issues)
     if: steps.sonar-auth.outcome == 'success' && steps.sonar-scan.outcome == 'success'
     run: python3 tool/ci/check_sonar_gate.py
   ```
   不设置 `continue-on-error`，指标违规时 `Code Quality (SonarQube Cloud)` job 直接标红。
4. **Fork PR 与 Required Checks 安全边界**：
   - Job 级 `if:` 已严格排除 Fork PR（`github.event.pull_request.head.repo.full_name == github.repository`），绝不向外部 Fork 暴露 OIDC Token。
   - `Code Quality (SonarQube Cloud)` 默认保持在 GitHub 分支保护 Required Checks 之外（保留 `Static Analysis` 与 `Test & Coverage` 作为硬合并门禁），待运行稳定且确认无需防范外部 SaaS 偶发故障卡住合并队列时，再按需由仓库管理员手动加入 Required Checks。

### 4.6 脚本自检与单元测试（`tool/ci/test_check_sonar_gate.py`）

1. **`tool/ci/check_sonar_gate.py` 规范约束**：
   - 仅使用 Python 标准库（`urllib.request`、`urllib.error`、`urllib.parse`、`json`、`os`、`sys`、`time`、`pathlib`），零第三方包、零运行期 `pip install`。
   - 不接收命令行文件路径参数、仅通过固定常量路径读取 `.scannerwork/report-task.txt`、严格校验 `https://sonarcloud.io` 前缀，确保自身通过 `ruff==0.17.7` 与 SonarQube Python 安全规则（零新问题）。
2. **新增 `tool/ci/test_check_sonar_gate.py`**：
   使用 `unittest` 与本地 HTTP mock / `urllib` stub 覆盖以下场景：
   - `main` 分支全量与增量均为 `0`、`Sonar way` 为 `OK` 或首轮 `NONE` 时返回 `0`；
   - PR 维度全通过；
   - `violations > 0`、`software_quality_security_issues > 0`、`new_violations > 0`（`periods[0].value`）、`new_software_quality_security_issues > 0` 任一项超标时拉取明细并退出 `1`；
   - 内置 `Sonar way` 状态为 `ERROR` 时退出 `1`；
   - Compute Engine 任务 `FAILED`、`CANCELED` 或轮询超时时失败退出；
   - 非法 `serverUrl` / 非 `https://sonarcloud.io` 域名被安全校验拦截拒绝。

---

## 5. 扫描报告中的代码重复项说明（非阻塞，不在本次范围）

SonarQube Cloud 当前报出 `6` 处重复块（全仓重复行密度 `0.3%`，远低于 3% 门禁，且未产生任何 Issue）：

1. [tool/web/builder/bin/run_web_dev.dart](../../tool/web/builder/bin/run_web_dev.dart#L75-L123) ↔ [tool/web/builder/bin/build_web.dart](../../tool/web/builder/bin/build_web.dart#L266-L314)（49 行重复）
2. [lib/audio/ssb_baseband_sim.dart](../../lib/audio/ssb_baseband_sim.dart#L1524-L1542) ↔ [lib/audio/ssb_baseband_sim.dart](../../lib/audio/ssb_baseband_sim.dart#L1593-L1611)（文件内 19 行重复）
3. [lib/contest_run/new/contest_manager.dart](../../lib/contest_run/new/contest_manager.dart#L606-L621) ↔ [lib/ui/main_app/main_app_bootstrap.dart](../../lib/ui/main_app/main_app_bootstrap.dart#L215-L230)（16 行重复）

上述重复不影响 Quality Gate 或任何评级，且改动涉及 Dart 运行逻辑与构建脚本，为控制修复变更面、避免引入回归，明确**保持现状、不在本次修复范围内**。

---

## 6. 实施步骤与验收清单

### 6.1 实施分支、前置顺序与改动文件清单

从最新 `main` 创建修复分支 `fix/sonar-quality-and-security-issues`，**必须在同一 PR 中同步完成以下 5 个已知问题的代码修复与 CI 门禁上线**（否则在 5 个存量问题未清零前启用 `check_sonar_gate.py` 会导致合并后的 `main` 扫描立即标红）。单 PR 交付以下 8 个文件：

| 文件路径 | 操作 | 变更内容 |
|---|---|---|
| [deploy/cloudflare/crash-proxy/src/index.ts](../../deploy/cloudflare/crash-proxy/src/index.ts) | 修改 | 新增 `normalizeOrigin()` 替换第 81 行与第 555 行正则 |
| [deploy/cloudflare/crash-proxy/test/index.test.ts](../../deploy/cloudflare/crash-proxy/test/index.test.ts) | 修改 | 补充 Origin 尾部 `/`、空白及纯 `/` 拒绝测试用例 |
| [tool/generate_callsign_pool.py](../../tool/generate_callsign_pool.py) | 修改 | 新增 `resolve_workspace_path()` 与 `resolve_scp_db_path()`，移除 `--scp`，启用 `SCP_DB_PATH` + `?mode=ro`，更新 docstring |
| [tool/prune_callsigns.dart](../../tool/prune_callsigns.dart) | 修改 | 更新顶部注释中的 `generate_callsign_pool.py` 调用示例（仅注释） |
| `tool/test_generate_callsign_pool.py` | 新增 | 呼号池脚本功能与路径/环境变量安全校验单元测试 |
| [.github/workflows/ci.yml](../../.github/workflows/ci.yml) | 修改 | `code-quality` job 移除扫描步骤 `continue-on-error` 并追加 `check_sonar_gate.py` 门禁步骤 |
| `tool/ci/check_sonar_gate.py` | 新增 | 轮询 SonarCloud CE 任务并强制校验 `Sonar way` + Overall/New Code `0 issues` / `0 security issues` |
| `tool/ci/test_check_sonar_gate.py` | 新增 | `check_sonar_gate.py` 的 HTTP mock 单元测试 |

### 6.2 本地验收命令

实施完成后，必须在提交前本地跑通全部对应语言门禁：

```bash
# 1. Cloudflare crash-proxy（TypeScript 类型检查 + Biome lint + 单元测试）
cd deploy/cloudflare
npm run typecheck
npm run lint
npm run test:crash-proxy

# 2. Python 脚本（ruff 检查与格式校验 + 呼号池与 Sonar 门禁脚本单元测试，版本对齐 CI）
pipx run ruff==0.17.7 check tool
pipx run ruff==0.17.7 format --check tool
python3 -m unittest discover -s tool -p "test_*.py"
python3 -m unittest discover -s tool/ci -p "test_*.py"

# 3. GitHub Actions workflow 校验（与 CI static-analysis 对齐）
bash <(curl --silent --show-error --fail --location \
  https://raw.githubusercontent.com/rhysd/actionlint/v1.7.7/scripts/download-actionlint.bash)
./actionlint -color
```

### 6.3 远端 SonarQube Cloud 验收标准

1. **PR 阶段**：GitHub Actions `Code Quality (SonarQube Cloud)` job 执行成功，`Enforce SonarQube Quality Gate (0 issues / 0 security issues)` 步骤通过，PR 维度 `Sonar way` 为 `OK` 且 `violations = 0`、`software_quality_security_issues = 0`、`new_violations = 0`、`new_software_quality_security_issues = 0`。
2. **合入 `main` 并完成主干扫描后**，`Code Quality (SonarQube Cloud)` job 保持绿色通过，且执行以下命令行核验全部达成：

   ```bash
   sonar list issues -p SSBContestRunner_ssb_runner
   sonar qg status -p SSBContestRunner_ssb_runner
   sonar api get "/api/measures/component?component=SSBContestRunner_ssb_runner&metricKeys=bugs,vulnerabilities,code_smells,security_rating,reliability_rating,sqale_rating"
   ```

   预期全部达成：
   - Open Issues 总数 = `0`
   - `vulnerabilities` = `0`、`code_smells` = `0`、`bugs` = `0`
   - `security_rating` = `1.0`（**A**，由 C 恢复为 A）
   - `reliability_rating` = `1.0`（**A**）
   - `sqale_rating` = `1.0`（**A**）

---

## 7. 风险与回滚

1. **CLI 接口变更影响**：[tool/generate_callsign_pool.py](../../tool/generate_callsign_pool.py) 仅为维护者离线刷新呼号池时手动运行的辅助脚本，不参与 Flutter App 运行、打包发布或任何自动化 CI 流水线；移除 `--scp` 改为 `SCP_DB_PATH` 的变更已通过全仓检索确认仅涉及 2 处注释/文档，且缺失环境变量时脚本会输出明确的设置指引并快速失败。
2. **工作目录边界约束影响**：`--existing` 与 `--out` 均按仓库内路径设计（如 `assets/callsign/callsigns.txt`），与既有设计完全兼容；若从仓库外部路径直接调用，需在工作目录内执行。
3. **SonarQube Cloud 外部服务延迟或波动风险**：`check_sonar_gate.py` 依赖 SonarQube Cloud Compute Engine 异步计算完成（设定 300 秒轮询上限），且依赖 `.github/workflows/ci.yml` 中 `SonarSource/sonarqube-scan-action@v8.5.1` 默认在仓库根目录生成的 `.scannerwork/report-task.txt`。为此保留认证步骤 `continue-on-error: true` 且默认不将 `Code Quality (SonarQube Cloud)` 列为 GitHub Required Check，确保 SonarCloud 维护或瞬时抖动不会锁死正常合并队列。
4. **回滚策略**：实施 PR 仅改动非 App 运行时文件与 CI 后置脚本，不涉及 Dart 业务逻辑；如出现意外行为，可对实施 PR 执行单次 `git revert` 秒级回滚。
