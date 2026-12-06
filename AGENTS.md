---
description: Repository workflow guardrails for ssb_contest_runner.
---

# Repository Guidelines

## Git Branching & Pull Requests

- The `main` branch is protected by repository policy and can only be updated via Pull Requests.
- **Never make code or file edits directly on `main`**, and never commit or push directly to `main`.
- Before modifying repository files, check the current branch (`git branch --show-current`). If on `main`, create and switch to a descriptive feature/fix branch first (e.g., `feat/<topic>`, `fix/<topic>`, `perf/<topic>`, `docs/<topic>`), starting from an up-to-date `main`.
- Deliver changes by committing on the feature branch, pushing to `origin`, and opening a Pull Request targeting `main`.
