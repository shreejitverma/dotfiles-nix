---
name: diskguard
description: Diagnose and reclaim disk space on this Mac with diskguard - free space, where the space went, AI-agent worktrees and whether each is removable, build artifacts and caches, and verified archiving of cold data to Google Drive. Use when a task mentions low disk space, "disk full", ENOSPC or "No space left on device", cleaning up agent or git worktrees, large caches or node_modules, DerivedData, or archiving or restoring old projects or downloads.
---

# diskguard

diskguard (`~/github/diskguard`, the owner's own repo) keeps the disk of an agent-heavy Mac free.
It is installed as a uv tool from that clone (`~/.local/bin/diskguard`), and the daily fleet sync pulls the clone and reinstalls it, so never install it another way (`pip`, `pipx`, `uv tool install git+...`), which would put a second copy on `PATH`.
Its own README (`~/github/diskguard/README.md`) is the authoritative reference for flags, the safety model, and configuration; read the section you need before acting on anything below.

## 0. Look before anything else

```sh
diskguard                    # status: free space, leaked Chrome clones, archives, schedule
diskguard report             # where the space is, by category, with how to reclaim each
diskguard worktrees --sizes  # every AI-agent worktree and whether it is removable, and why not
```

Output is tab-separated with a summary line first and a `next:` hint last.
Quote the numbers you act on; never estimate space from memory or from `du` guesses when diskguard can measure it.

## 1. Commands by risk

Read-only, run whenever they help:

| Command | Answers |
|---|---|
| `diskguard` / `diskguard status` | free space and what the schedule is doing |
| `diskguard report [--category ai\|dev-cache\|vm\|user]` | the biggest consumers and how to reclaim each |
| `diskguard worktrees [--sizes]` | agent worktrees, each with a removable verdict and the reason |
| `diskguard candidates` | repos idle 90+ days and downloads unused 60+ days |
| `diskguard archives` | what is already archived on the remote |
| `diskguard config` | effective configuration |
| `diskguard sweep --dry-run` | exactly what a sweep would remove |

Removes data, so run only when the user asked to free space in this session, and always after showing the `--dry-run` result:

| Command | Effect |
|---|---|
| `diskguard sweep [--only chrome,worktrees,treehouse,artifacts,xcode,caches]` | deletes provably regenerable data under the safety model |
| `diskguard archive PATH... --dry-run`, then without it | uploads to Drive, deletes the local copy only after the MD5 matches |
| `diskguard restore PATH [--to DIR]` | streams an archive back |

Never run, unless the user asks for exactly this: `diskguard install` or `install --uninstall` (rewrites the three launchd agents `com.diskguard.chrome`, `.watch`, `.daily`), and `diskguard config --init` (writes a config template).

## 2. Rules that keep data safe

- A worktree that `diskguard worktrees` marks not removable stays: its reason (dirty, untracked files, an ignored `.env` or `data/`, a detached commit, in use) is the point.
  Never remove it with `git worktree remove --force`, `rm -rf`, or `treehouse destroy` to get around the verdict.
- Treehouse pools are pruned by `treehouse prune` through the sweep; never destroy leased or unmerged pool worktrees directly.
- `archive` deletes the local copy after verification, so it is a deletion: name every path to the user, show the dry run, and get a yes for that list.
  It streams to the rclone remote that `diskguard config` names (`remote`, `gdrive` here), which the user set up; if the dry run or rclone reports that remote missing or signed out, say so and stop, and never run `rclone config` yourself.
  `diskguard archives` reads the local manifest, so it lists past archives even when the remote is unreachable.
- Free space is the goal, not the deletion: when the report shows the space is in user data (VMs, downloads, media), recommend `candidates` and `archive` to the user instead of sweeping harder.

## 3. When a build or agent run fails on disk space

1. `diskguard` to confirm free space is the cause.
2. `diskguard sweep --dry-run`, show the user what it would reclaim.
3. With their yes, `diskguard sweep` (or `--only` the categories that matter), then rerun the failed command.
