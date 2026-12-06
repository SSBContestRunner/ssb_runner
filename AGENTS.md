---
description: Repository workflow guardrails for ssb_contest_runner.
---

# Repository Guidelines

## Git Branching & Pull Requests

- The `main` branch is protected by repository policy and can only be updated via Pull Requests.
- **Never make code or file edits directly on `main`**, and never commit or push directly to `main`.
- Before modifying repository files, check the current branch (`git branch --show-current`). If on `main`, create and switch to a descriptive feature/fix branch first (e.g., `feat/<topic>`, `fix/<topic>`, `perf/<topic>`, `docs/<topic>`), starting from an up-to-date `main`.
- Deliver changes by committing on the feature branch, pushing to `origin`, and opening a Pull Request targeting `main`.

## Language Conventions

- Commit messages must be written in English.
- PR descriptions must be written in English.
- Code comments must be written in English.
- User-facing copy (UI text and l10n resources) follows the product's multi-language setup and is exempt from the restriction above.

## Commits & Staging

- Follow the existing Conventional Commits style, e.g., `fix(windows): reword same-version prompt to emphasize file overwrite`.
- Stage files using explicit file paths with `git add`; never use `git add -A`, to avoid staging unrelated files.

## Release Descriptions

- Every release must include both Chinese and English release descriptions, kept aligned and updated in sync.
- Place them under `docs/release/` using the fixed naming convention:
  - `docs/release/<version>-zh.md` (Chinese)
  - `docs/release/<version>-en.md` (English)
- Example: `docs/release/0.2.0-alpha-02-zh.md` and `docs/release/0.2.0-alpha-02-en.md`.
