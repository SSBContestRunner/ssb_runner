---
name: release-bump
description: >-
  Guides the SSB Runner release bump workflow: bump pubspec.yaml version and
  MM_NN_PP_BBB build number, write aligned Chinese and English release notes in
  docs/release/, validate the packaging contract, and commit, push, and open a
  PR targeting main. Use when the user asks to bump a version, cut a release or
  alpha preview, or prepare release notes.
---

# SSB Runner Release Bump

Automates preparing a version bump and release PR for `ssb_contest_runner`
while respecting `AGENTS.md` branch, commit, and bilingual release-note rules.

## Inputs to Confirm or Derive

1. **Target version (`<version>`)**: Strip any leading `v` and keep prerelease
   suffixes without an extra hyphen before the number (e.g., `0.4.0-alpha02`,
   `0.4.0`). Let `<base_version>` be the `M.N.P` part (e.g., `0.4.0`).
2. **Baseline ref (`<baseline>`)**: Use the user-specified tag or commit. If
   unspecified:
   - For a stable `M.N.P` release, default to the previous stable tag (`v*`
     without `-`).
   - For an incremental prerelease (`-alphaXX`), check recent tags and clarify
     whether the notes should cover commits since the previous alpha or since the
     previous stable tag.
3. **Delivery scope**: Confirm whether to only edit locally or also commit,
   push, and open a PR targeting `main`. **Never create or push a git tag**
   unless the user explicitly asks to tag.

## Steps

### 1. Branch Guard (`AGENTS.md`)

Follow the worktree rules in `AGENTS.md`. Keep the primary checkout on `main`
and never switch branches there. Check `git worktree list` for an existing
worktree for this release. For a new release branch, choose a unique path
outside the primary checkout and run

```bash
git fetch origin main
git worktree add --no-track -b chore/release-<version> <path> origin/main
```

Run all remaining steps in the release worktree. Verify the path and branch
before editing any file.

```bash
git rev-parse --show-toplevel
git status
git branch --show-current
```

If the release worktree has unrelated changes, stop and confirm with the user.

### 2. Gather Release Context

Collect the current version, tags, commits, schema changes, and prior release
notes style:

```bash
git tag --sort=-creatordate | head -n 20
git log <baseline>..HEAD --format="=== %h %s ===%n%b"
git log --stat <baseline>..HEAD --no-merges
git diff <baseline>..HEAD -- lib/db/app_database.dart
```

Also check:
- `pubspec.yaml` (`version:` line) for the current `M.N.P+BBB` value.
- `README.md` and `.github/workflows/deploy-web.yml` if platform support or Web
  deployment rules changed.
- The latest matching files under `docs/release/` (e.g.,
  `docs/release/0.4.0-alpha01-{zh,en}.md` or `docs/release/0.3.0-{zh,en}.md`) to
  match tone, section structure, and platform caveats.

### 3. Bump `pubspec.yaml` Version & Build Number

Update **only** the `version:` line in `pubspec.yaml`:

```yaml
version: <base_version>+<build_number> # VersionCode using scheme: MM_NN_PP_BBB
```

Build number calculation (`MM_NN_PP_BBB`, no leading zeros):

`build_number = M * 10_000_000 + N * 100_000 + P * 1_000 + BBB`

Examples:
- `0.3.0-alpha01` → `0.3.0+300001`
- `0.3.0` (after `alpha08` / `+300008`) → `0.3.0+300009`
- `0.4.0-alpha01` → `0.4.0+400001`
- `0.4.0-alpha02` → `0.4.0+400002`
- `0.4.1-alpha01` → `0.4.1+401001`

Rules:
- Omit prerelease suffixes (`-alphaXX`) from `pubspec.yaml` (`M.N.P+<build_number>` only).
- Increment `BBB` monotonically (`+1`) within the same `M.N.P`; reset `BBB` to `001` when `M.N.P` increases.
- Do **not** modify `pubspec.lock` or unrelated lines in `pubspec.yaml`.

### 4. Write Aligned Bilingual Release Notes

Create both files in sync:
- `docs/release/<version>-zh.md`
- `docs/release/<version>-en.md`

Use these exact headers:

- Chinese (`<version>-zh.md`):
  ```markdown
  # SSB Runner <version> 更新说明

  版本：`<base_version>+<build_number>`
  ```
- English (`<version>-en.md`):
  ```markdown
  # SSB Runner <version> Release Notes

  Version: `<base_version>+<build_number>`
  ```

Structure checklist (keep sections and bullet points 1-to-1 aligned between ZH and EN):
1. **Opening summary**: State what changed since `<baseline>`. For prereleases,
   explicitly warn that this is an alpha preview, not a stable release, and name
   the recommended stable version for real contest logging.
2. **Database & downgrade note**: State the current `appDatabaseSchemaVersion`
   from `lib/db/app_database.dart`, whether upgrading from the previous release
   requires migration, and any downgrade restrictions.
3. **User-facing feature & fix sections**: Group commits since `<baseline>` by
   area (e.g., Web Target, SSB Channel & Audio, Contest Controls, Bug Fixes).
   Describe only verified behavior from commits/files inspected in Step 2.
4. **Documentation & Under the Hood**: Summarize dependency/SDK bumps, CI checks,
   and documentation updates.
5. **Known Limitations** (append `（Alpha）` / `(Alpha)` for prereleases):
   Preview notice (if alpha), DB compatibility/downgrade floor, Web scope
   (supported browsers, phone block, per-origin storage backup reminder), desktop
   OS floors, the macOS Apple Silicon-only requirement (Intel Mac users should
   use the Web build), unsigned installers, and out-of-scope features.
6. **Platforms and Installation**: List desktop artifacts (Windows `.exe`/`.zip`,
   macOS `.dmg` — mark it as Apple Silicon-only and named `-macos-arm64.dmg`,
   directing Intel Mac users to the Web build, Linux `.deb`/`.AppImage`/`.zip`),
   Web channels (note that prerelease tags with `-` skip
   `https://app.ssbrunner.com` and preview on `https://nightly.ssbrunner.com`),
   and unsigned installer instructions (Windows SmartScreen, macOS Gatekeeper).

### 5. Validate Locally

Run the packaging contract validator (`fvm dart`, or `dart` if already on `PATH`):

```bash
fvm dart run tool/packaging/validate_packaging.dart
```

Confirm it exits `0` with `packaging contract: OK`. Then inspect the diff and
working tree to verify **only** the three expected files changed:

```bash
git diff pubspec.yaml
git status
```

Expected files:
- `pubspec.yaml`
- `docs/release/<version>-en.md`
- `docs/release/<version>-zh.md`

### 6. Commit, Push, and Open PR

1. Stage explicitly by file path (never `git add -A`):

   ```bash
   git add pubspec.yaml docs/release/<version>-en.md docs/release/<version>-zh.md
   ```

2. Commit with an English Conventional Commit message:

   ```bash
   git commit -m "chore: release v<version>" -m "Bump version to <base_version>+<build_number> and add bilingual release notes covering changes since <baseline>."
   ```

3. Push the feature branch and open a PR targeting `main` (English title and
   body):

   ```bash
   git push -u origin chore/release-<version>
   gh pr create --base main --head chore/release-<version> --title "chore: release v<version>" --body "..."
   ```

4. Report the modified/created file paths, validation result, commit hash, and
   PR URL. Remind the user not to create/push the `v<version>` tag until after
   the PR merges to `main`.
