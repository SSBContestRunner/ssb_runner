# 项目规则

## 语言规范

- commit message 一律使用英文。
- PR description 一律使用英文。
- 代码注释一律使用英文。
- 用户可见文案（UI 文本、l10n 资源）按产品多语言方案处理，不适用上述限制。

## Commit 与 PR

- 沿用现有 Conventional Commits 风格，例如 `fix(windows): reword same-version prompt to emphasize file overwrite`。
- 暂存文件时使用具体文件路径执行 `git add`，禁止 `git add -A`，避免夹带无关文件。

## Release description

- 每个版本必须同时产出中英文两份 release description，内容一一对应、同步更新。
- 文件落在 `docs/release/`，命名固定为：

  - `docs/release/<version>-zh.md`（中文）
  - `docs/release/<version>-en.md`（英文）

- 示例：`docs/release/0.2.0-alpha-02-zh.md` 与 `docs/release/0.2.0-alpha-02-en.md`。
