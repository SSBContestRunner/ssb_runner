---
name: worktree-branch-cleanup
description: >-
  Cleans up local Git branches with no active remote tracking branch (upstream
  [gone] after fetch --prune, or no upstream configured) along with their
  associated linked worktrees in the current Git repository. Auto-cleans clean,
  merged items and asks for confirmation before removing dirty worktrees or
  unmerged branches. Use when the user asks to clean up, prune, or remove
  stale or untracked Git branches and worktrees.
---

# Worktree & Branch Cleanup

Safely discovers and removes local Git branches that lack an active remote
tracking branch—either because their upstream branch was deleted on the remote
(`[gone]`) or because no upstream was ever configured—along with their
corresponding linked worktrees.

Clean, merged candidates (including squash-merged and cherry/rebase-merged PR
branches) are cleaned up automatically; anything with uncommitted changes,
unmerged commits, locks, in-progress Git operations, active shell CWD, or a
detached HEAD requires explicit user confirmation before removal.

## Safety Invariants (Never Violate)

1. **Always anchor commands at `primary_root`** (`git -C "$primary_root" ...`),
   resolved from the first `worktree` entry in `git worktree list --porcelain`,
   so removing a linked worktree never invalidates subsequent Git commands.
2. **Never delete or remove**:
   - The primary checkout (the first entry in `git worktree list --porcelain`).
   - The repository's default/base branch (`origin/HEAD` target, `main`,
     `master`) or whichever branch is currently checked out in `primary_root`.
   - Any branch whose remote tracking branch still exists (`upstream` is
     non-empty and `upstream:track` is not `[gone]`).
   - Any remote branch (`git push --delete` is strictly forbidden).
3. **Never pass `--force` to `git worktree remove` during automatic cleanup.**
4. **Never use `status` as a shell variable name** (`status` is read-only in
   `zsh`). Use `merge_state` / `wt_state` and run multi-line loops under `bash`.

## Steps

### 1. Sync Remote Refs & Resolve Context

Run all discovery and classification commands under `bash`:

```bash
caller_cwd="$(pwd -P)"
primary_root="$(git worktree list --porcelain | awk '/^worktree / {print substr($0, 10); exit}')"
```

Fetch and prune remote tracking branches first so `[gone]` status reflects the
current remote state:

```bash
git -C "$primary_root" fetch --all --prune
```

> **Stop if `fetch --all --prune` fails** (for example, due to being offline or
> an authentication error). Warn the user and do not classify `[gone]`
> branches from stale remote refs.

Resolve `base_ref` in priority order to test merge status against:

```bash
base_ref=""
if origin_head="$(git -C "$primary_root" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null)"; then
  base_ref="$origin_head"
else
  for candidate in origin/main origin/master main master; do
    if git -C "$primary_root" rev-parse --verify --quiet "$candidate" >/dev/null; then
      base_ref="$candidate"
      break
    fi
  done
fi
```

If `base_ref` is still empty, stop and ask the user which base ref to compare
against before classifying branches.

Identify protected branch names (never candidates for cleanup):
- `primary_branch`: branch currently checked out at `primary_root` (`git -C "$primary_root" branch --show-current`).
- `default_branch`: short branch name of `origin/HEAD` (e.g., `main`), plus `main` and `master`.

### 2. Discover Candidate Branches & Worktrees

Parse `git -C "$primary_root" worktree list --porcelain` (stanzas separated by
blank lines) to record for every worktree:
- `wt_path` (`worktree <path>`)
- `is_primary` (`1` for the first stanza, `0` for linked worktrees)
- `wt_branch` (`branch refs/heads/<name>` stripped to `<name>`, or empty if `detached`)
- `is_detached` (`1` if `detached` line is present)
- `is_locked` (`1` if `locked` line is present)
- `is_prunable` (`1` if `prunable` line is present)

List all local branches with tracking metadata:

```bash
git -C "$primary_root" for-each-ref --format='%(refname:short)	%(upstream:short)	%(upstream:track)' refs/heads
```

Select non-protected local branches matching either condition:
- `upstream:track == "[gone]"` → `reason="gone"`
- `upstream:short == ""` → `reason="no-upstream"`

Also record any linked worktree (`is_primary == 0`) with `is_detached == 1`
separately so it is surfaced under **Needs Confirmation** (detached worktrees
have no branch name to check upstream tracking against and must never be
auto-removed).

### 3. Classify Safe (Auto-Clean) vs Risky (Needs Confirmation)

#### A. Worktree Risk Checks (when a candidate branch is attached to a linked worktree)

For each linked worktree attached to a candidate branch:

1. **Prunable** (`is_prunable == 1`, meaning the directory on disk is already
   missing): mark `wt_state="prunable"` (safe to prune).
2. **Locked** (`is_locked == 1`): mark `wt_risk="locked"`.
3. **Active caller CWD**: resolve `wt_real="$(cd "$wt_path" 2>/dev/null && pwd -P)"`; if `caller_cwd == "$wt_real"` or `caller_cwd == "$wt_real/"*`, add `active-cwd` to risks.
4. **In-progress Git operation**: resolve `git_dir="$(git -C "$wt_path" rev-parse --git-dir 2>/dev/null)"` (if relative, resolve under `wt_path`). If any of `MERGE_HEAD`, `REBASE_HEAD`, `rebase-merge`, `rebase-apply`, `CHERRY_PICK_HEAD`, or `BISECT_LOG` exists inside `git_dir`, add `in-progress-op` to risks.
5. **Working tree cleanliness**: run
   `git -C "$wt_path" status --porcelain=v1 --untracked-files=normal`.
   - If non-empty: add `dirty` to risks and summarize counts (staged, modified,
     untracked files).
   - If empty (and no other risks): mark `wt_state="clean"`.

#### B. Merge Status Checks (against `base_ref`)

GitHub repositories frequently squash-merge PRs, which rewrites commit SHAs so
`git branch -d` / `merge-base --is-ancestor` alone reports squash-merged
branches as unmerged. Check merge equivalence in this exact order:

```bash
if git -C "$primary_root" merge-base --is-ancestor "$branch" "$base_ref" 2>/dev/null; then
  merge_state="merged"
else
  mb="$(git -C "$primary_root" merge-base "$base_ref" "$branch" 2>/dev/null || true)"
  if [[ -n "$mb" ]]; then
    tmp_commit="$(git -C "$primary_root" commit-tree "${branch}^{tree}" -p "$mb" -m "_")"
    if git -C "$primary_root" cherry "$base_ref" "$tmp_commit" | grep -q '^-'; then
      merge_state="squash-merged"
    elif ! git -C "$primary_root" cherry "$base_ref" "$branch" | grep -q '^+'; then
      merge_state="cherry-merged"
    else
      merge_state="unmerged"
    fi
  else
    merge_state="unmerged"
  fi
fi
```

When `merge_state == "unmerged"`, also record:
- Unique commit count: `git -C "$primary_root" rev-list --count "$base_ref..$branch"` (or total commit count if no merge-base).
- Latest commit subject: `git -C "$primary_root" log -1 --format='%h %s' "$branch"`.

#### C. Bucketing Rules

- **Auto-Clean**:
  `merge_state` is `merged`, `squash-merged`, or `cherry-merged`, **AND**
  either the branch has no linked worktree or its worktree is `clean` or
  `prunable` with none of `locked`, `dirty`, `in-progress-op`, or `active-cwd`.
- **Needs Confirmation**:
  Anything with `merge_state == "unmerged"`, any worktree risk (`dirty`,
  `locked`, `in-progress-op`, `active-cwd`), or any detached-HEAD linked
  worktree.

### 4. Auto-Clean Safe Candidates

If there are no auto-clean candidates, skip to Step 5.

For each **Auto-Clean** item, always remove the linked worktree **before**
deleting its branch (Git refuses to delete a branch that is still checked out
in a worktree):

1. If the branch has a clean linked worktree:
   ```bash
   git -C "$primary_root" worktree remove "$wt_path"
   ```
   (Do **not** pass `--force`. If `worktree remove` fails unexpectedly, move the
   item into **Needs Confirmation** and continue.)
2. If the branch has a prunable linked worktree:
   ```bash
   git -C "$primary_root" worktree prune
   ```
3. Delete the local branch:
   - If `merge_state == "merged"`:
     ```bash
     git -C "$primary_root" branch -d "$branch"
     ```
   - If `merge_state == "squash-merged"` or `merge_state == "cherry-merged"`:
     ```bash
     git -C "$primary_root" branch -D "$branch"
     ```
4. Run a final `git -C "$primary_root" worktree prune` after the batch.

> Never `rm -rf` parent wrapper directories outside `wt_path`.

### 5. Confirm & Handle Risky Candidates

If **Needs Confirmation** is non-empty, present a clear summary table to the
user before touching any risky branch or worktree:

| Branch | Tracking Reason | Worktree Path | Risk Details |
| :--- | :--- | :--- | :--- |
| `<branch>` | `gone` / `no-upstream` / `detached` | `<wt_path or ->` | e.g. `dirty (2 modified, 1 untracked)`, `unmerged (3 commits: abc1234 feat: ...)` |

Ask the user which items to force-remove and which to keep (for example, ask
them to confirm removing all listed items, specific branches, or none).

For **only** the items explicitly approved by the user:
1. If the linked worktree is `locked`:
   ```bash
   git -C "$primary_root" worktree unlock "$wt_path"
   ```
2. If the linked worktree exists on disk:
   ```bash
   git -C "$primary_root" worktree remove --force "$wt_path"
   ```
3. If deleting a branch (skip for detached-HEAD worktrees):
   ```bash
   git -C "$primary_root" branch -D "$branch"
   ```
4. Run `git -C "$primary_root" worktree prune` afterward.

### 6. Verify & Report Summary

Run post-cleanup checks from `primary_root`:

```bash
git -C "$primary_root" worktree list
git -C "$primary_root" branch -vv
```

Report a concise final summary to the user:
1. **Auto-cleaned**: each removed branch/worktree, its tracking reason (`gone` / `no-upstream`), and merge state (`merged` / `squash-merged` / `cherry-merged`).
2. **Removed after confirmation**: each user-approved branch/worktree removed.
3. **Kept / skipped**: any remaining untracked or risky branches/worktrees the user chose to keep (plus any active tracked branches left untouched).
4. **Repository state**: confirm `primary_root` remains intact on its branch and state the remaining worktree and local branch counts.
