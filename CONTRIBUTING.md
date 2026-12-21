# Contributing to SSB Runner

Thank you for your interest in contributing to SSB Runner!

Before submitting any Pull Request, patch, or issue attachment, please review the repository [LICENSE](LICENSE) and the contributor terms below. For environment setup, tests, and local preflight checks, see [docs/development.md](docs/development.md) ([简体中文](docs/development.zh-CN.md)).

## License & Contributor Agreement

SSB Runner is distributed under a custom **Source-Available Non-Commercial & No-Claude License** (see [LICENSE](LICENSE)), **NOT** an OSI-approved Open Source license.

By submitting a Pull Request, patch, issue attachment, or other contribution ("Contribution") to this repository, you confirm and agree that:

1. **No Claude / No Anthropic Tools**: You did NOT use Claude, Claude Code, or any Anthropic model, agent, API, IDE integration, MCP server, or third-party proxy routing to Claude to read, index, analyze, design, review, or generate any part of your Contribution.
2. **Originality & Dependency Compatibility**: Your Contribution is your original work (or you hold full rights to submit it), is not restricted by an employer IP agreement, and introduces no GPL, AGPL, LGPL, or other license-incompatible third-party code, fonts, or assets.
3. **Commercial-Capable Inbound License Grant (CLA)**: You retain copyright in your Contribution, and you grant `<COPYRIGHT HOLDER>` (and its successors and assigns) a perpetual, irrevocable, worldwide, non-exclusive, royalty-free, transferable, and sublicensable license under copyright and patent rights to use, reproduce, modify, distribute, publicly display, and **relicense your Contribution under any terms — including proprietary, commercial, and commercial storefront distributions (such as Steam)** — without further obligation or compensation.

## Workflow Summary

- Create a feature branch from the latest `main`.
- Keep commit messages, PR descriptions, and code comments in English following Conventional Commits (never include CI-skip markers such as `[skip ci]`).
- Enable repository hooks (`git config core.hooksPath .githooks`) and run the checks documented in [docs/development.md](docs/development.md).
- Complete every checkbox in the Pull Request compliance checklist.

---

## 简体中文摘要（以英文正文及 `LICENSE` 为准）

SSB Runner 采用自定义的 **Source-Available 非商用且禁止 Claude 协议**（见 [LICENSE](LICENSE)），**并非** OSI 认证开源协议。向本仓库提交 Pull Request、补丁或其他贡献（“Contribution”）即表示你确认并同意：

1. **严禁使用 Claude / Anthropic 工具**：贡献全过程（读取、索引、分析、设计、审查或生成代码/文档/测试）未使用 Claude、Claude Code 或任何 Anthropic 模型、API、IDE 插件、MCP 服务或转发代理。
2. **原创性与依赖兼容**：贡献为你的原创作品（或你拥有完整提交授权），不受雇主知识产权协议限制，且未引入 GPL/AGPL/LGPL 等与商业发行不兼容的第三方代码或素材。
3. **可商业化再授权（轻量 CLA）**：你保留自身贡献的著作权，同时授予 `<COPYRIGHT HOLDER>` 及其继受方与受让方一项永久、不可撤销、全球范围、非排他、免版税、可转让且可再授权的著作权与专利许可，允许其以任意条款使用、修改、分发并**再授权（包括闭源、商业化及 Steam 等商业商店发行）**你的贡献。

开发环境与检查流程请参见 [docs/development.zh-CN.md](docs/development.zh-CN.md)。
