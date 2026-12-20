# 顶栏右侧操作层级

主界面顶栏右侧动作的排布依据 Material 3 top app bar 的层级规则：trailing actions 按使用频率从左到右排列，最常用的操作最靠近 leading edge；需要强调主操作时，只把一个 icon button 改成 filled/tonal 的宽图标按钮，其他操作保持同层级的 standard icon button。

参考：[Top app bar guidelines](https://m3.material.io/components/app-bars/guidelines)、[Top app bar specs](https://m3.material.io/components/app-bars/specs)、[Toolbars guidelines](https://m3.material.io/components/toolbars/guidelines)。

## 排布

原先宽 tonal 的「听力复盘」夹在「排行榜」与「同题挑战」之间；设置按钮又是另一个 tonal 图标按钮，顶栏存在两个同权重的强调操作。现在从左到右为：

1. 更新区（固定宽度，保持既有换态不位移约束）
2. **听力复盘**：唯一的 tonal 宽图标按钮，位于操作组最前，作为顶栏主操作
3. 排行榜
4. 同题挑战
5. 键盘速查
6. 主题切换
7. 音频状态徽标（仅异常时出现）
8. 设置：standard 图标按钮，仍带 `settingsIssueBadge` 红点

窗口宽度小于 1000 时，「听力复盘」收起为同位置的 tonal 图标按钮；其余顺序不变。

## 保持不变

- [更新区](in-app-update.md)保持固定宽度，切态时品牌、比赛信息与工具图标边界不动。
- 各入口的 tooltip、禁用态、设置红点与音频状态徽标不变。
- [主界面测试](../../test/ui/main_page_layout_test.dart)固定了横向顺序，以及「顶栏只有一个 tonal 图标操作」的层级。
