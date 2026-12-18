# Pile-up 随机起播延迟实施方案

> 2026-12-18 · 基线 `origin/main` / `3c0e730` · 已实施，桌面与 Web 对照试听待人工执行。复选框供后续实现 PR 使用。

**目标**　第一台照常立即开口。后续每台在前一台开始后随机等一段时间再加入，给用户留出辨认呼号开头和结尾的机会。标准难度三台、每台 2 秒的固定样例中，三台同时播放的时间占单台时长的比例应从约 85% 降到 60% 以下。真实语音另做听辨验收。

**实施顺序**　先按第 1 节复现，再按第 2～5 节逐项改动，最后执行第 6 节。若与[早期分层设计](pileup_ambient_separation_design.md)中的起播建议冲突，本次实现以本文为准。保留[任意来台选台](pileup_caller_matching_design.md)和[未命中回读](qso_enter_space_input_fix.md)的行为。

## 1. 复现并划定改动范围

- [x] 按 [AGENTS.md](../../AGENTS.md) 从最新 `origin/main` 建独立实现工作树，按[开发指引](../development.zh-CN.md)准备环境。记录基线提交和测试结果。以下命令均在实现工作树中运行。

```bash
git rev-parse --show-toplevel
git branch --show-current
git status --short --branch
git submodule update --init --recursive
fvm install
fvm flutter pub get
rg -n 'pileupStaggerSamples|staggerMs|hash % 601|_composePileupPcm|_roundGeneration' lib test
fvm flutter test test/training/training_profile_test.dart test/audio/pileup_mix_test.dart test/contest_state_change_handler_test.dart test/replay_test.dart
```

- [x] 在 [接收副作用执行器](../../lib/contest_run/new/contest_state_change_handler.dart) 定位 `_composePileupPcm`。当前首台偏移为 0，后续台按下标乘固定步长，再加呼号散列的余数 0～600 个采样点。24 kHz 下只抖动 0～25 ms，同一呼号的抖动不随题目变化。
- [x] 核对[接收链](../../lib/audio/channel_sim/app_integration.dart)的 `processIncoming`。Standard 和 Advanced 的 3,600 点基础步长经过 1.08、1.18 倍速后只剩约 139、127 ms。对照 US 语音库的 26 个 ICAO 字母和 10 个单数字，文件时长中位数约 348 ms，后一台常在首字符中途加入。
- [x] 只调整多台呼号的相对起播位置。保留[出题器](../../lib/contest_run/new/contest_answer_generator.dart)的台数、顺序和未通联电台留存规则。保留增益、语速、字母间停顿、频移、音色、QSB、底噪、限幅、计分和快捷键。无需改设置界面、数据表、分享格式、素材、Run 或 S&P。

## 2. 替换难度参数

下表均为**整体变速后，相邻两台开头之间的毫秒数**，含上下界。下一台无需等待上一台念完。统计值按满组、未触发第 4 节时长限制计算。

| 难度 | 满组台数 | 原步长（采样点） | 最小间隔 ms | 最大间隔 ms | 平均间隔 ms | 末台平均 / 最晚起播 ms |
|---|---:|---:|---:|---:|---:|---:|
| Beginner | 2 | 7,200 | 500 | 800 | 650 | 650 / 800 |
| Standard | 3 | 3,600 | 350 | 600 | 475 | 950 / 1,200 |
| Advanced | 4 | 3,600 | 250 | 450 | 350 | 1,050 / 1,350 |

- [x] 在 [training_profile.dart](../../lib/training/training_profile.dart) 将 `TrainingDifficulty.pileupStaggerSamples` 替换为两个整数 `pileupMinGapMs` 和 `pileupMaxGapMs`。同步更新三档常量、构造参数、字段、英文注释和 `AudioTrainingProfile` 的转发 getter。保留 `pileupLetterGapSamples`，它只影响一台内部的字符节奏。
- [x] 在 [training_profile_test.dart](../../test/training/training_profile_test.dart) 和 [pileup_mix_test.dart](../../test/audio/pileup_mix_test.dart) 逐档断言表中的精确值和 getter。删除旧的 100～350 ms 断言。旧峰值测试用 9,600 点短音和显式固定偏移 0、3,600、7,200、10,800 点保留重叠压力，继续检查峰值和首台独播电平。另加第 6 节的新时序测试，勿用新间隔把旧测试变成互不重叠的短音。
- [x] 使用实际收到的 `calls.length`。出题池不足、历史题、歧义子集都可能少于表中台数。按第 5 节接入后，确认 `lib/`、`test/` 中旧字段及旧偏移公式均无残留。

## 3. 固定每轮的输入和随机序列

### 3.1 把启动时确定的值传到合成入口

| 位置 | 要做的改动 |
|---|---|
| [contest_manager.dart](../../lib/contest_run/new/contest_manager.dart) | 在 `startContest` 调用 `_createContestRunningManager` 时增加必传的 `audioSeed`，取已解析的 `plan.audioSeed`。工厂签名及内部构造调用同步透传。原 `seed: questionSeed` 保留 |
| [contest_running_manager.dart](../../lib/contest_run/new/contest_running_manager.dart) | 新增只读音频种子。构建 `ContestStateChangeHandler` 时传入它和现有的 `_difficulty`。原 `_sessionRandom` 继续服务出题和拼读 |
| [contest_state_change_handler.dart](../../lib/contest_run/new/contest_state_change_handler.dart) | 构造器必传 `audioSeed`、`difficulty`，保存为只读字段。合成时使用这份难度，与播放器安装的档位一致。不要在每次播放时再读设置页的种子或难度 |
| [测试内的 _rig](../../test/contest_state_change_handler_test.dart) 和 [共享测试夹具](../../test/helpers/qso_test_rig.dart) | 补齐两处构造调用，默认显式传入测试种子和夹具难度。让时序用例可指定种子和档位，生产构造器不设测试默认值 |

首题由 `ContestRunningManager._setupStateMachine` 直接出题，执行器的 `_roundGeneration` 为 **0**。后续题已在 `_generateNextAnswer` 中自增一次。沿用这个编号，不再增加计数器。它与从 1 开始的诊断题号 `_questionIndex` 相差一位。

- [x] 在 `_playAudioByPlayType` 和 `_prefetchAnswerAudio` 进入异步等待前分别保存本次轮次。两条路径调用 `_composePileupPcm` 时传入快照。加载素材完成后不要再用可能已改变的轮次派生延迟。
- [x] 预合成的标识沿用 `_pileupKey` 的轮次、呼号顺序和口音。种子和难度在同一执行器内固定。保留现有取消、失效检查和准备失败回退。在多台合成返回后、调用 `prepareNextAudio` 前，若已释放、轮次已变或任务已由取消路径完成，结束该任务并返回，不能覆盖新题的准备槽。
- [x] 注意正常消费路径会先清空 `_preparedAudioTask` 再等待 `task.ready`。不要根据槽位为空判断任务已取消。可以给 `_PreparedAudioTask` 增加只读的 `isCompleted`，转发内部 `Completer.isCompleted`。丢弃结果时调用已有的幂等 `task.complete(false)`，确保等待方能退出。

### 3.2 为每组呼号生成可复现的台间间隔

- [x] 在 [session_random.dart](../../lib/training/session_random.dart) 的 `SessionRandom` 内增加无状态静态方法 `pileupGapsMs`。输入为音频种子、难度 ID 字符串、轮次、按播放顺序排列的呼号、最小和最大毫秒数。返回长度为 `max(0, 台数 − 1)` 的整数列表。只传标量和呼号列表，避免从这里反向导入训练配置。
- [x] 使用以下固定算法。它只需要局部整数，便于在桌面和 Web 对照计算。不要消耗已有的呼号、交换、拼读、噪声随机流，也不要用系统时间、运行 ID 或 Dart 的 `hashCode`。

1. 将版本标记 `pileup-delay-v1`、`difficulty.id`、十进制轮次、用英文逗号连接的原始呼号列表用竖线连接。无空格，不排序、不去重、不加尾部分隔符。例如 `pileup-delay-v1|standard|0|K1ABC,JA1XYZ,DL2DEF`。
2. 用现有 `_derive(audioSeed, tag)` 得到初值。它已将 0 映射为 1。若结果恰好等于模数 2,147,483,647，也改为 1。
3. 对每个间隔先执行一次 Park–Miller 递推，下一状态为当前状态乘 48,271 后对 2,147,483,647 取余。间隔为最小值加上新状态对区间宽度的余数。宽度等于最大值减最小值再加 1。逐项使用新状态，不重置，不为首台抽数。
4. 例如音频种子 42 配合上例标签，初值为 108745134，后两次状态依次为 786330046 和 164189741。对 251 取余再加 350 得到 357 和 449 ms。完整对照见第 6 节。

### 3.3 明确哪些操作改变间隔

| 操作 | 期望 |
|---|---|
| 新题、完成 QSO 后补台、F1 / F8 触发换题 | 用新轮次重新计算。即使仍有相同呼号也使用新轮次。允许随机结果偶尔相同 |
| 同题整组首次播放、预合成失败回退、AGN、空闲重试、未命中后重播 | 同一组、同一顺序使用同一组间隔。己方语音及原有 500 ms 停顿、10 秒空闲计时保持原语义 |
| 歧义缩小到多台 | 直接用 `PlayPileup.calls` 中的有序子集派生，子集首台从 0 开始。重复同一子集可复现。AGN 恢复整组后也恢复原时间表 |
| 只剩一台或已选台单独回答 | 沿用单台路径，不增加前置等待 |
| 录制题重练或挑战 | 同版本、同音频种子、同难度、同轮次与有序列表得到相同原始间隔。第 4 节还依赖各台素材长度。旧记录按新算法播放，不迁移历史数据，也不承诺还原旧版本的混音 |

## 4. 从间隔计算混音偏移

- [x] 新增纯计算文件 `lib/audio/pileup_timing.dart`。将随机抽取与时长计算分开，测试可直接提供间隔。建议函数名 `planPileupTiming`。输入为各台处理后的采样点数、原始台间间隔列表、档位最小间隔和整体播放倍率。返回各台最终起播毫秒数、对应采样偏移、是否压缩、预计总时长。
- [x] 输入按同一台序对齐。空列表返回空计划，单台返回偏移 0。多台须有恰好 N−1 个间隔，长度不匹配抛出 `ArgumentError`。本节时间单位统一为毫秒，采样率 24 kHz，首台下标为 0。

### 4.1 限制长呼号造成的额外等待

**优先级**　保留完整音频、满足最小间隔、尽量在 4,500 ms 内播完。4,500 ms 是软目标。遇到超长呼号只收紧间隔中高于最小值的部分，不剪音频、不改语速、不丢台。

1. 先完成各台的字符拼接、台内变速和现有音效。取每台单声道 16 位 PCM 的字节数除以 2，得到采样点数。每台时长 `D[i]` 为采样点数除以 `24 × playbackRate` 后向上取整。此处只估算整组变速后的时长。
2. 令 `m` 为最小间隔。从末台向前计算下标 1 及以上各台的最晚起播时间 `L[i]`。先取 `4500 − D[i]`。若有下一台，再取它与 `L[i+1] − m` 中较小的值。最后将结果下限设为 `i × m`。这一步给后续每台留出最小间隔。
3. 从前向后计算。首台 `S[0] = 0`，后续 `S[i]` 取 `S[i−1] + 第 i 个原始间隔` 和 `L[i]` 中较小的值。间隔列表从 0 编号，所以第 i 个间隔在下标 `i−1`。任一实际间隔变短就标记压缩。
4. 预计总时长取所有 `S[i] + D[i]` 的最大值。首台或中间台都可能最后结束。即使超出软目标也完整播放。

| Standard 样例，最小间隔 350 ms | 各台时长 ms | 原始间隔 ms | 最终起播 ms | 预计总长 ms |
|---|---|---|---|---:|
| 普通三台 | 2000 / 2000 / 2000 | 420 / 540 | 0 / 420 / 960 | 2960 |
| 末台很长，需提前第二台 | 2000 / 2000 / 3700 | 600 / 600 | 0 / 450 / 800 | 4500 |
| 中间台最长 | 2000 / 4100 / 2000 | 600 / 600 | 0 / 400 / 1000 | 4500 |
| 最小间隔也无法满足目标 | 2000 / 2000 / 4000 | 600 / 600 | 0 / 350 / 700 | 4700 |

### 4.2 补偿接收链的整体变速

每台混音偏移为 **最终累计起播毫秒数 × 24 × playbackRate，四舍五入到最近的整数采样点**。只在最后取整一次。不要把每段间隔先取整再累加，也不要再乘各台独立语速。Standard 的 420、960 ms 分别对应 10,886 和 24,883 点。若漏乘 1.08，用户听到的间隔会再次变短。

[混音器](../../lib/audio/mix_pileup.dart) 已按各台结束位置的最大值分配输出，随后[播放器](../../lib/audio/audio_player.dart)才统一变速。两处均无需修改。无需逐台创建播放器、计时器或异步等待。

## 5. 接入唯一的混音入口

按下列顺序调整 `ContestStateChangeHandler._composePileupPcm`。预合成与实时播放共用此方法。

- [x] 保持按呼号并行加载和原有全空返回 `null` 的行为。保留 `stationPcm`、`_pileupHash`、`_pileupRateJitter` 和 `_letterGapFor`。单台沿用直接返回首台 PCM 的分支。
- [x] 目前循环内会立即构造 `PileupInterferer`。改成先按原顺序收集首台和其余各台已处理的 PCM 引用。局部空素材也保留原下标，不要把后一台的口音、增益或延迟移给前一台。
- [x] 用第 3 节的方法生成 N−1 个间隔，再用第 4 节的方法得到 N 个采样偏移。仅对下标 1 到 N−1 创建 `PileupInterferer`，使用同下标的 PCM 和偏移，保持 `gain` 为 1。移除旧的固定步长、`hash % 601` 及近乎同时起播的旧注释。只调用一次 `mixPileup`，首台仍作为第一个参数。
- [x] 实时入队和预合成都保留 `isLevelNormalized` 与 `isQsbApplied` 为真。预合成命中后直接消费，勿再次随机、再次处理音频或重复入队。无需在状态机上存储延迟。
- [x] 把现有 `audio.pileup` 的 `pile-up mix` 调试记录移到得到时间表之后。保留台数、口音、增益等字段，移除 `staggerMs`。增加 `roundGeneration`、`difficulty`、`playbackRate`、`drawnGapsMs`、`startMs`、`offsetSamples`、`compressed`、`estimatedDurationMs`。列表按台序输出，不新增呼号或答案日志。该记录表示一次合成，预合成命中时无需再打一条。

## 6. 验收与交付

### 6.1 固定输入对照

- [x] 新建 `test/audio/pileup_timing_test.dart`。令 A、B、C、D 依次代表 `K1ABC`、`JA1XYZ`、`DL2DEF`、`G3ABC`。标签使用完整呼号。每台整体变速后恰好 2 秒，取 Beginner 48,000、Standard 51,840、Advanced 56,640 个混音前采样点。以下期望值直接写入断言，不能调用被测函数生成期望值。

| 难度 | 种子 | 轮次 | 台序 | 抽取间隔 ms | 最终起播 ms | 混音偏移（采样点） |
|---|---:|---:|---|---|---|---|
| Beginner | 42 | 0 | AB | 782 | 0 / 782 | 0 / 18768 |
| Standard | 42 | 0 | ABC | 357 / 449 | 0 / 357 / 806 | 0 / 9253 / 20892 |
| Standard | 42 | 1 | ABC | 514 / 404 | 0 / 514 / 918 | 0 / 13323 / 23795 |
| Standard | 43 | 0 | ABC | 406 / 362 | 0 / 406 / 768 | 0 / 10524 / 19907 |
| Standard | 42 | 0 | BC | 549 | 0 / 549 | 0 / 14230 |
| Advanced | 42 | 0 | ABCD | 371 / 395 / 306 | 0 / 371 / 766 / 1072 | 0 / 10507 / 21693 / 30359 |

- [x] 覆盖空组、单台、台数不足、错误长度、最小和最大间隔、首台超长、第 4 节全部样例。给同一组输入反复调用，中间插入其他组，结果应相同。交换呼号顺序要重新派生。比较两份相同种子的 `SessionRandom`，仅在一侧穿插延迟计算，四条原随机流后续取值仍相同。
- [x] 每档遍历轮次 0～99，检查首台为 0、每个相邻差落在闭区间内、出现多组不同间隔。将采样偏移除以倍率还原到最终采样位置，与 `startMs × 24` 比较，单台误差不超过 1 个采样点。检查接收链时使用[实际重采样函数](../../lib/audio/pcm_level.dart)和已知位置的合成测试脉冲，避免把文件开头的静音或 15 ms 淡入算成调度延迟。

**重叠率回归**　用 Standard、种子 42、ABC、轮次 0～99。按整段 PCM 的起止位置计算，包含内部停顿。每台 51,840 点，取末台起播偏移与首台终点之间的重叠长度，下限为 0，再除以 51,840。对 100 轮取算术平均。

| 对照 | 末台混音偏移 | 平均全台重叠率 |
|---|---:|---:|
| 基线固定步长加呼号抖动 | 7,758 点 | 85.03% |
| 本方案按公式推算 | 平均 24,518.46 点 | 52.70% |

- [x] 断言新方案平均值小于 60%，并保留最小间隔和最大起播时间断言。上述数字是固定长度模型的计算结果，不能证明实际抄收率，也不保证中间台有独播片段。

### 6.2 播放链回归

在 [contest_state_change_handler_test.dart](../../test/contest_state_change_handler_test.dart) 复用 `_rig`、`_PileupPieceLoader`、`_StaticAnswerSource` 和可控计时器。给测试用播放器增加记录能力，分别截取 `prepareNextAudio` 与 `addAudioData` **进入接收链前**的 PCM 副本及标志，统计 `addPreparedAudio` 命中次数。只比较同一素材、同一轮次的混音。接收链的连续噪声随时间推进，不能据此要求最终扬声器波形逐字节相同。

| 验收项 | 驱动方式与断言 |
|---|---|
| 首题的参数传递 | 在 [contest_manager_test.dart](../../test/contest_run/contest_manager_test.dart) 中把 `contestModeId` 设为 `pileup`，选 Standard，呼号池补足三台，覆盖 `loadCallsignPieces` 返回非空片段。锁定题目种子 4242，分别锁定音频种子 42 和 43 启动。核对两次首题编号均为 0、档位及呼号与交换相同，按实际出题顺序核对延迟。不要假定抽题顺序就是 ABC |
| 调度确实进入混音 | 让测试加载器每台只返回一段等长的短非静音 PCM，例如 2,400 点、700 Hz 测试信号。各段长度小于最小间隔。检查预期偏移前静音、偏移后淡入区之后有能量，末台尾部完整。台内变速可能改变片长，不用它反推起播位置 |
| 预合成与回退 | 从签字走到下一题，复用既有预取用例。分别模拟预取早于和晚于签字结束，成功时都只消费一次准备槽。另一次让准备方法记录后返回失败，比较预合成和实时回退的混音字节和两个标志。应当完全一致 |
| 整组及子集 | 首播后依次触发 AGN、歧义子集重播、AGN 恢复、空闲重试和未命中重播。整组重复结果一致，子集从 0 开始。精确或唯一匹配后单台响应无额外等待 |
| 换题和取消 | 覆盖通联后补台、F1 / F8 换题、加载中取消、暂停和停止。用加载门闩阻塞旧请求，先使它失效再释放。旧请求不覆盖新题、不重复入队。原有 500 ms 与 10 秒计时测试继续通过 |
| 其他模式 | 运行现有 Run、S&P、重练、挑战及混音限幅测试。核对选台、交换、计分及录制事件格式均未变化 |

### 6.3 执行命令和试听

- [x] 在实现工作树中运行以下检查。第一条应无匹配，`rg` 返回 1 表示未命中。若有失败，先比对第 1 节基线。记录实际执行结果。

```bash
rg -n 'pileupStaggerSamples|staggerMs|hash % 601' lib test
fvm flutter test test/training/training_profile_test.dart test/audio/pileup_timing_test.dart test/audio/pileup_mix_test.dart test/audio/pileup_and_if_filter_branches_test.dart
fvm flutter test test/contest_state_change_handler_test.dart test/contest_run/contest_manager_test.dart test/replay_test.dart test/contest_challenge_flow_test.dart
fvm flutter analyze --fatal-infos
fvm flutter test
git diff --check
```

- [ ] 在桌面和 Web 各做一次对照试听。Web 按开发指引运行 `fvm dart run tool/web/builder/bin/run_web_dev.dart`。基线和实现版使用相同的录制题序、音频种子、音量和拼读设置。每档先听 10 组固定 US 口音，再听自动口音。包含同前缀、长短呼号混合和带斜杠呼号。
- [ ] 每组记录首听能抄出的完整呼号、可辨认的前后缀、是否仍有抢呼感、是否出现空等或截断。优先核对 Standard 首尾是否更清楚、Advanced 是否仍有多台重叠。若中间台仍难辨，单独记录样例，不顺带调音量或降噪。若出现明显轮流报号，先复核倍率和单位。
- [x] 实现 PR 交付时附上固定样例的实际日志、100 轮重叠率、测试结果和试听平台。将未完成的试听明确列出。只暂存相关路径，按仓库约定提交、推送并向 `main` 创建可审阅的非草稿 PR。
