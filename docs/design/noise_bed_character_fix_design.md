# 短波 SSB 复基带与 8 阶椭圆中频信道方案

- 状态：已实现并试听验收通过
- 日期：2026-12-05
- 范围：接收机中频滤波器（`lib/audio/ssb_if_filter.dart`）、复基带底噪/干扰模拟器（`lib/audio/ssb_baseband_sim.dart`）、会话接收链（`lib/audio/channel_sim/app_integration.dart`）、共享底噪入口（`lib/audio/noise_bed.dart`）与通带噪声整形（`lib/audio/ssb_passband.dart`）
- 关联：[audio_realism_design.md](./audio_realism_design.md)

## 1. 背景与根因

前期在音频域直接拼接白噪子带、人工慢包络、S3–S8 大幅底噪跳变以及多类合成音效时，在真实 Run 流程中暴露出三个核心失真：

1. **滤波裙边过软**：2 阶/4 阶 Butterworth 滚降平缓，200–280 Hz 与 2.8–3.5 kHz 残余能量偏高，缺乏真实短波晶体/DSP 滤波器的紧致“砖墙”质感。
2. **人工调制感明显**：大幅底噪起伏、周期门控 babble、大频偏颤音口哨、锯齿市电谐波与长气浪 QRN 叠加后显得像电子合成音效。
3. **远台语音与底噪割裂**：入站远台语音未经过与底噪相同的 300–2700 Hz 中频滤波，导致全带宽语音“浮”在收音机底噪上方。

## 2. 新方案核心架构

参考 `debug/ssb_noise_sim/ssb_noise_sim.py` 的物理接收机思路，所有信号与干扰在基带合成后统一经过同一把 **8 阶椭圆带通中频滤波器（300–2700 Hz，通带纹波 0.2 dB，阻带衰减 ≥ 60 dB）** 与乘积检波输出：

| 模块 | 文件 | 核心实现 |
|---|---|---|
| 8 阶椭圆 SSB IF 滤波器 | `lib/audio/ssb_if_filter.dart` | 纯 Dart 实现 Landen 变换椭圆模拟原型 + LP→BP + 双线性变换，输出 8 节归一化二阶节（SOS）并以 DF-II 转置级联滤波；按参数缓存系数。 |
| 复基带底噪与干扰模拟器 | `lib/audio/ssb_baseband_sim.dart` | 复高斯白噪底噪 + 泊松重尾对数正态天电（2.2 ms / 10 ms 双极点指数衰减）+ 晶振稳频差拍（微幅相位慢漂 + 8% QSB）+ 4 ms 键控沿间歇 CW + 45.45 波特 170 Hz 频移间歇 RTTY + 解析共振峰合成语音（同频偏频 QRM + 邻频滤裙泄漏 + 包络调制溅射）；200 ms 等功率接缝交叉淡化 + 5 ms 前瞻峰值限制器（99.9% 线性以保持 60 dB 阻带）。 |
| 会话接收链与难度标定 | `lib/audio/channel_sim/app_integration.dart` | 30 s 循环底噪按难度标定（Beginner：纯椭圆底噪 + 轻天电；Standard：20m 竞赛频段；Advanced：拥挤 40m 夜间频段）；入站远台语音经轻度发射机语音压缩 → 微小每台频偏 → **同一 8 阶椭圆 300–2700 Hz IF 滤波** → 有效区间 RMS 重标定 → 轻微台间强弱起伏 + 连续平滑 QSB + 信号内椭圆噪声；本台发射音频保持不处理。 |
| 兼容与共享通带 | `lib/audio/noise_bed.dart`、`lib/audio/ssb_passband.dart` | `generateNoiseBedPcm` 与 `SsbPassbandFilter` / `SsbNoiseShaper` 统一迁移到同一 8 阶椭圆 IF 与复基带模拟器，保持 `noiseBedReferenceRms = 0.12` 与现有 SNR 预算模型完全兼容。 |

## 3. 验证与试听

- 静态分析：`fvm dart analyze` 零告警。
- 自动化测试：`test/audio/` 全部单元测试通过（含椭圆通带/阻带响应、确定性、接缝连续、泊松天电、SNR 标定、Pile-up 竞台余量、入站语音带外抑制及 `AudioPlayer` 行为）。
- 真实 Run 试听：通过 `fvm dart run tool/ssb_run_audition.dart` 使用 `assets/voice/` 真实多口音素材渲染三档完整 3-QSO Run 试听音频并确认验收。
