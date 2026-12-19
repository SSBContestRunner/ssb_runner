# v0.5.0 在线排行榜实施证据索引（G1–G14）

> 本文件记录每个阶段退出条件的实现落点与可复跑验证入口。规范正文见
> [protocol-v1.md](./protocol-v1.md) 与 [decisions-v1.md](./decisions-v1.md)；
> 运行手册位于 `docs/ops/leaderboard/`。

## 共享契约与黄金向量（G1）

- 规范：[protocol-v1.md](./protocol-v1.md)；裁决：[decisions-v1.md](./decisions-v1.md)。
- 夹具：`fixtures/leaderboard/v1/vectors.json`、`manifest.test.json`、
  `trust.test.json`、`pack.small.lbp1.bin`、`pack.legacy.lbp1.bin`、
  `nfkc_ascii.tsv`、`test_signing_key.json`（测试专用）。
- Dart 侧验证：`packages/leaderboard_core/test/vectors_test.dart` 与
  `cd packages/leaderboard_core && dart run bin/verify_vectors.dart`。
- Worker/Node 侧验证：`deploy/cloudflare/leaderboard/test/vectors.test.ts`，与
  Dart 读取同一夹具，覆盖归一化、LBC1/哈希、完整包、计分、时间轴、榜单键、
  清单验签与错误矩阵。
- 内容时延清单：`fixtures/leaderboard/content/content_latency_v1.json`
  （离线由 `tool/leaderboard_packs/bin/build_content_latency_manifest.dart`
  从音频资源字节计算，客户端与服务端只读）。

## 阶段 2：客户端排位本地地基（G2）

- 纯 Dart 核心：`packages/leaderboard_core`（显式 PRNG、排位配平生成器、严格
  归一化、完整包编解码与 `packHash`、verified 一次性结算、时间轴校验、列表键）。
- Flutter 集成：
  - `lib/training/session_random.dart`：冻结 32 位显式 PRNG，移除
    `dart:math Random` 对题目序列的依赖；独立子流保持原有流隔离。
  - `lib/training/ranked_run_summary.dart`、`lib/training/session_review*.dart`：
    `TrainingRunReview` 可选 `RankedRunSummary` 第 4 参数，旧数据缺失时保持
    未排位可读。
  - `lib/training/training_session.dart`、`share_payload*.dart`、
    `pending_challenge.dart`、`run_plan_resolver.dart`：挑战链接记录
    `generatorVersion` 与 `profile`，旧链接与版本不一致链接命中
    `ReplayAbortReason.challengeInvalid`。
  - `lib/contest_run/new/contest_answer_generator.dart`：`SkipPolicy.discard`
    供挑战/排位跳过丢弃不回池；练习保持 `requeue` 行为。
  - `lib/contest_run/qso_duplicates.dart`：新增真值呼号去重入口，旧键入呼号
    接口保持签名不变。
  - `lib/contest_run/ranked/`：`RankedTicket`、`RankedPoolBuilder`、
    `RankedPrecheck`、`RankedVerifiedPreview`、`RankedJournal`（`ranked.*`
    事件，不混入练习 QSO/复盘）与 `ranked_journal_events.dart`。
  - `lib/db/history_backup*.dart`：导出与导入均排除本地 `ranked.*` 草稿事件。
- 测试：`test/training/ranked_run_summary_test.dart`、
  `test/training/ranking_generation_payload_test.dart`、
  `test/contest_run/ranked_ticket_test.dart`、
  `test/contest_run/ranked_precheck_test.dart`、
  `test/contest_run/ranked_journal_test.dart`、
  `test/contest_run/qso_duplicates_test.dart`、`test/session_random_test.dart`、
  `test/share_payload_test.dart`、`test/run_plan_resolver_test.dart`、
  `test/contest_challenge_flow_test.dart` 等；新增 `lib/` 文件行覆盖率 100%。

## 阶段 3：题包生产与签名清单（G3）

- 独立包：`tool/leaderboard_packs/`（`dart analyze --fatal-infos
  --fatal-warnings`、`dart test` 52 项）。
- 内容时延清单生成：`tool/leaderboard_packs/bin/build_content_latency_manifest.dart`；
- 生成、带宽、仿真、签名、批次与补池元数据：`tool/leaderboard_packs/lib/src/*`
  与 `tool/leaderboard_packs/test/*`（命令示例见
  `tool/leaderboard_packs/README.md`）。
- 测试密钥仅位于 `fixtures/leaderboard/v1/test_signing_key.json`；生产私钥不
  进入仓库、CI、Worker 或 R2。

## 阶段 4–9、11–13：Worker 后端

- 代码与迁移：`deploy/cloudflare/leaderboard/src/**`、
  `deploy/cloudflare/leaderboard/migrations/0001_init.sql`、
  `migrations/0002_ops_indexes.sql`。
- 配置：`wrangler.jsonc`（stable/nightly 独立 D1/R2 绑定、路由、
  observability）、`wrangler.ingest.jsonc`（窄入库入口）、
  `wrangler.desktop.jsonc`（桌面独立无凭据主机入口）。
- 测试（Node 原生 TS + `node:sqlite` D1 测试台 + 内存 R2）：
  `deploy/cloudflare/leaderboard/test/{vectors,migrations,http,identity,tickets,submission,settlement,leaderboard,lifecycle,moderation,ops,ingest}.test.ts`
  （107 项通过）；运行 `cd deploy/cloudflare && npm run test:leaderboard`、
  `npm run typecheck`、`npm run lint`、`npm run dry-run:leaderboard` 与
  `npm run dry-run:leaderboard:nightly`。
- 运维手册：`docs/ops/leaderboard/`（`README.md`、`supply-pooling.md`、
  `d1-restore.md`、`key-rotation.md`、`moderation.md`、`purge-retention.md`、
  `acceptance-matrix.md`）。

## 阶段 10：客户端排位流程（G10）

- 平台层：`lib/platform/leaderboard/`（Web `fetch` + Cookie/CSRF、桌面
  HTTPS Bearer、Keychain/secret-tool/DPAPI 凭据存储，失败关闭）；测试
  `test/platform/leaderboard/**` 52 项通过。
- Web 注册隔离壳：`web/leaderboard_register.html` + `web/leaderboard_register.js`
  与 `web/_headers` 中的独立 CSP 规则（仅该路径允许 Turnstile）；构建脚本
  `tool/web/builder/bin/build_web.dart` 把 `--turnstile-site-key` /
  `TURNSTILE_SITE_KEY` 注入页面，未配置时页面失败关闭。
- 状态层：`lib/state/leaderboard/`（API 客户端、账户/同意/恢复码、领票→预检→
  start→单调计时锚点→运行→提交/待确认/未知/拒绝/过期/作废状态机、结果与
  榜单/我的名次控制器）；测试 `test/state/leaderboard/**` 166 项通过。
- 生产装配：`leaderboard_asset_latency_loader.dart`（按需读取打包的离线时延清单）、
  `leaderboard_preferences_pending_store.dart`（持久化 attempt/run 标记）、
  `leaderboard_audio_voice.dart` / `leaderboard_audio_builder.dart` /
  `leaderboard_audio_adapter.dart`（复用既有语音/播放器与 30 分钟音效配置），
  默认 provider 与装配测试见 `test/state/leaderboard/leaderboard_composition_ports_test.dart`。
- 界面与多语言：`lib/ui/leaderboard/`（大厅/注册找回/恢复资料/同意/运行 HUD/
  结果/公开榜/我的名次/账户安全与隐私，16 个文件）、`lib/ui/main_page/app_topbar.dart`
  与 `app_topbar_actions.dart` 入口、`lib/l10n/app_*.arb`（新增 `leaderboard*`
  全部文案，5 语言无未翻译项）与重新生成的 `fonts/` 子集；
  测试 `test/ui/leaderboard/**` 77 项通过，覆盖 5 语言与 372dp/1.3x 布局。
- 测试与覆盖率：新增 `lib/ui/leaderboard/**`、`lib/state/leaderboard/**`、
  `lib/platform/leaderboard/**`（VM 可达文件）与 `ranked_pow.dart`、
  `ranked_time_anchor.dart` 行覆盖率 100%；Dart VM LCOV 不产生分支记录，
  分支语义由表驱动与控件测试覆盖。
- 实现说明：为满足 Stage 2 的跨平台显式 PRNG，`SessionRandom` 改为
  xorshift32；既有声道仿真测试对填充尾部单个噪声样本过敏感的断言已改为
  校验有效语音区间 RMS 接近 `referenceSpeechRms`，不依赖特定随机尾部样本。

## 阶段 14：放量、验收与回滚（G14）

- 功能开关默认关闭，按 `docs/ops/leaderboard/rollout.md` 分级开放；stable 与
  nightly 的 D1/R2/信任配置/账本独立。
- 生产前置（独立桌面主机、Turnstile 独立 CSP 页、外部账本与安全日志、
  离线签名密钥、Access 管理入口、隐私政策与同意版本）在部署配置与手册中
  逐项列明，未满足时保持只读/夜间。
  - 隔离注册页 CSP 已在 `web/_headers` 落地（仅 `/leaderboard_register.html`
    允许 `challenges.cloudflare.com`）；主 Flutter 应用严格 CSP（含构建期内联
    脚本 hash 与 Service Worker 更新对齐）仍列为上线前部署门禁：当前基线
    `web/_headers` 未启用主应用 CSP，开启前须同时核对既有崩溃验证 Turnstile
    路径与独立脚本哈希，不能把注册依赖带回主应用 CSP。
  - 桌面构建需在发布流水线注入 `LEADERBOARD_API_BASE` 与
    `LEADERBOARD_ENTRY_BASE`（见 `docs/ops/leaderboard/README.md`）；未配置时
    客户端在打开排位入口时失败关闭并提示，不会回落到 Web 源。
- 总验收矩阵见本文件末尾与各阶段测试；CI 门禁命令：
  - `dart run tool/ci/bin/static_checks.dart --repo . --base-ref origin/main`
  - `tool/ci` 覆盖率报告与 `tool/ci/check_binary_size.py` /
    `tool/ci/check_cold_start.py`
  - `cd deploy/cloudflare && npm run lint && npm run typecheck && npm test`
  - `cd packages/leaderboard_core && dart analyze --fatal-infos --fatal-warnings && dart test`
  - `cd tool/leaderboard_packs && dart analyze --fatal-infos --fatal-warnings && dart test`
