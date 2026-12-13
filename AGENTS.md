---
description: Repository workflow guardrails for ssb_contest_runner.
---

# Repository Guidelines

## Git Branching & Pull Requests

- The `main` branch is protected by repository policy and can only be updated via Pull Requests.
- **Never make code or file edits directly on `main`**, and never commit or push directly to `main`.
- Before modifying repository files, check the current branch (`git branch --show-current`). If on `main`, create and switch to a descriptive feature/fix branch first (e.g., `feat/<topic>`, `fix/<topic>`, `perf/<topic>`, `docs/<topic>`), starting from an up-to-date `main`.
- Deliver changes by committing on the feature branch, pushing to `origin`, and opening a Pull Request targeting `main`.
- **Never create a draft PR. Every PR must be ready for review from the moment it is opened.** Omit `--draft` when using `gh pr create`, explicitly set `draft: false` in API requests, and override any tool default that creates drafts. Verify that `isDraft` is `false` after creation.

## Language Conventions

- Commit messages must be written in English.
- PR descriptions must be written in English.
- Code comments must be written in English.
- User-facing copy (UI text and l10n resources) follows the product's multi-language setup and is exempt from the restriction above.

## Commits & Staging

- Follow the existing Conventional Commits style, e.g., `fix(windows): reword same-version prompt to emphasize file overwrite`.
- Stage files using explicit file paths with `git add`; never use `git add -A`, to avoid staging unrelated files.
- **Skip CI for docs-only commits**: When a commit modifies documentation files only (e.g., `docs/**`, `README*.md`, `AGENTS.md`, or other Markdown documentation with no impact on code, config, workflows, or assets), include `[skip ci]` in the commit message (e.g., `docs(agents): require [skip ci] for docs-only commits [skip ci]`) so GitHub Actions skips all CI checks. For docs-only Pull Requests, keep `[skip ci]` in the PR title as well so squash-merging into `main` also skips CI. If a commit touches any non-documentation file, do **not** include `[skip ci]`.

## Task Completion (Mandatory)

After completing any task that creates, modifies, or deletes repository files, you **MUST** complete both steps below before concluding your response (do not leave completed work uncommitted or unpushed unless the user explicitly asks not to commit or push):

1. **Commit all relevant changes**: Stage only the task-related files using explicit file paths (`git add <path>...`) and commit them on the current non-`main` branch following Conventional Commits.
2. **Push the corresponding branch**: Push the current branch to `origin` (`git push -u origin <branch>` if no upstream is set yet, or `git push`), and confirm with `git status` that no task changes remain uncommitted and the branch is up to date with `origin`.

## Release Descriptions

- Every release must include both Chinese and English release descriptions, kept aligned and updated in sync.
- Place them under `docs/release/` using the fixed naming convention:
  - `docs/release/<version>-zh.md` (Chinese)
  - `docs/release/<version>-en.md` (English)
- Example: `docs/release/0.2.0-alpha-02-zh.md` and `docs/release/0.2.0-alpha-02-en.md`.
