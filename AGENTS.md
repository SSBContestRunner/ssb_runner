---
description: Repository workflow guardrails for ssb_contest_runner.
---

# Repository Guidelines

## Git Branching & Pull Requests

- The `main` branch is protected by repository policy and can only be updated via Pull Requests.
- **Never make code or file edits directly on `main`**, and never commit or push directly to `main`.
- **Keep the primary checkout on `main`. Never switch branches or detach HEAD there.** If you find it on another branch, report the mismatch and leave it untouched.
- **Use a dedicated linked worktree for each task.** Run `git worktree list` to identify the primary checkout (first entry) and existing worktrees. Never take over another agent's worktree or force a branch to be checked out twice.
  - For a new branch, run `git fetch origin main` followed by `git worktree add --no-track -b <branch> <path> origin/main`. Choose a descriptive branch name and a unique path outside the primary checkout.
  - To switch to an existing branch, move to its worktree for this task or run `git worktree add <path> <branch>` if it is free.
  - Run all edits, tests, commits, and pushes from the task worktree. Before editing, verify the directory and branch with `git rev-parse --show-toplevel` and `git branch --show-current`.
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
- **Never write CI-skip markers**: do not put `[skip ci]`, `[ci skip]`, `[no ci]`, `[skip actions]` or `[actions skip]` in a commit message, PR title or PR body. GitHub Actions reads the whole commit message, so a marker on one documentation-only commit survives a squash merge and silently skips the CI, Security and Deploy Web runs of a real code merge. Documentation-only changes are already skipped by the `paths-ignore` lists and path filters in `.github/workflows/`, so no marker is ever needed.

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
