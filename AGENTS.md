# Project agent memory

This file is the project's committed home for project-intrinsic agent knowledge: build, test, release, architecture, and sharp-edge notes that should travel with the code.

## Deliberate decisions - do NOT silently revert them

- `homebrew.onActivation.cleanup = "none"` in `nix/host.nix` is intentional. Packages installed manually with `brew` are left alone; do not harden it to `uninstall` or `zap` until the declared lists are the full source of truth for this machine.
- App configs under `files/` are linked into place with `mkOutOfStoreSymlink` so they can be edited without a rebuild. Keep new app configs in `files/` and wire them through `home.file` in `nix/home/desktop.nix`; do not copy them into the Nix store.
- `~/.config/nvim` is deliberately NOT managed by this repo. It is a separate git checkout of github.com/shreejitverma/kickstart.nvim; do not add a `home.file` symlink for it or copy an editor config into `files/`.
- Never commit `.no-mistakes/` validation evidence to this public repo. `.no-mistakes/` is gitignored; if a validation pipeline stages evidence into a branch, drop it before merging.
- `setup/mac.sh` generates `flake.lock` as the invoking user before the `sudo` activation, so the rebuild never leaves a root-owned lock file inside the repo. Keep that block ahead of the activation step.
- `files/bin/ic-link` builds its links from the `dotfilesDir` literal in the entry module for the platform it is running on, deliberately not from `${BASH_SOURCE[0]}`. It writes durable symlinks into `$HOME` that are read long after it exits, so a source path derived from the invoking tree would point them at a git worktree that gets deleted on cleanup. `files/bin/up` and `files/bin/ic-doctor` are correctly `BASH_SOURCE`-derived and must stay that way: `up` rebuilds the checkout it is in and `ic-doctor` reports on the checkout it is in.
- `setup/mac.sh` fails fast when the checkout path does not match the `dotfilesDir` literal in `nix/user.nix`. `mkOutOfStoreSymlink` does not require its target to exist, so without this guard a clone at any other path activates with a zero exit status and silently leaves the app config symlinks, the `files/bin` PATH entry, the zsh workflow layer, and the `sync-forks` agent all dangling. Keep the guard ahead of the Nix install, and keep it tolerant of a `nix/user.nix` that declares no literal in the expected shape (an unreadable file is a separate, reported condition).

- `nix/home/common.nix` sets `programs.zsh.initContent` with `lib.mkOrder 1050`, and the number is load-bearing. Home Manager injects the starship, direnv, and atuin integrations at order 1000, its own shell aliases at 1100, and zsh-syntax-highlighting at 1200. 1050 is the only slot that keeps `ic-workflow.zsh` sourced after the tool integrations, before HM's aliases (so a same-named HM alias still wins), and before syntax-highlighting (which upstream requires to load after all custom widgets and keybindings). Before the file was split out of `nix/user.nix` this position was reached by accident, as a tie-break among order-1000 definitions; splitting the file reversed that tie and silently moved the block. Do not change the number, and do not switch it to a bare `mkAfter`.
- Each platform entry module (`nix/user.nix`, `nix/linux-user.nix`, `nix/wsl-user.nix`) declares its own one-line `dotfilesDir` literal, and each carries two assertions: that the literal equals `config.ic.dotfilesDir`, and that `"${dotfilesDir}/files/bin"` is still in `config.home.sessionPath`. Keep both. The first catches drift between the literal and the shared definition, but is close to tautological on its own; the second is the end-to-end check that the path is actually wired into the activation, and it fails the build if the `home.sessionPath` entry in `nix/home/common.nix` is ever edited away. The literal is not decorative: `setup/mac.sh`, `setup/linux.sh`, `files/bin/ic-link`, and `files/bin/ic-doctor` parse it textually. Keep it on one line in the existing shape, or those consumers silently stop finding it and their guards degrade to no-ops.
- `nix/home/dotfiles.nix` is the single definition of `dotfilesDir` that the four layers read, which is what removes the previous seven-way duplication. Its `readOnly` is only a backstop: nixpkgs throws for `readOnly` only once there is more than one real definition, and the value there is a default rather than a definition, so the first `ic.dotfilesDir = ...` added anywhere would be accepted silently and repoint every layer. The entry-module assertions are what actually enforce the invariant. Do not reintroduce a per-layer `let dotfilesDir = "${config.home.homeDirectory}/..."`, and do not fold the entry-module literals into it: the entry modules keep theirs because the shell-side guards parse them, and the assertions are what tie the two together.
- `ic_declared_dotfiles_rel` and `ic_flake_user` in `setup/lib/platform.sh` parse those literals (and the `username` literal in `flake.nix`) with the shell alone, no `sed` or `awk`. That is deliberate: the guards run on lean userlands, and a parser binary that is missing would empty the answer and silently disable the guard. They also separate "declares no literal" (exit 1, tolerated silently) from "could not read the file at all" (exit 2, reported). Keep both properties in any future rewrite.
- `setup/lib/platform.sh` derives the Home Manager profile names from the `username` literal in `flake.nix` rather than restating them, and `ic_profile_for` returns non-zero for an architecture the flake has no output for. Both failures must stay ahead of the Nix install in `setup/install.sh`, `setup/linux.sh`, and `files/bin/up`; otherwise they resurface as an opaque missing-attribute or system-mismatch error from `nix build`, on a host that already has Nix on it. `IC_FLAKE_USER` is an override for an unreadable `flake.nix`, not the primary source.
- `programs.bash.enable` belongs in `nix/home/linux.nix`, never in `nix/home/common.nix`. Linux and WSL log in with bash, so without it the session PATH, environment, and aliases exist only in the generated `.zshrc`. `common.nix` is shared with macOS, which already logs in with zsh, and enabling bash there would generate a `.bashrc`/`.profile` that nothing on that machine reads. The bash alias set is `config.programs.zsh.shellAliases` rather than a second copy, so the two cannot drift and the platform-specific `rebuild` alias is inherited; `files/zsh/ic-workflow.zsh` is zsh-only and is deliberately not sourced from bash.
- `setup/lib/platform.sh` is the single source of truth for platform detection, the literal parsers, log locations, notifications, and the minimal PATH. `setup/install.sh`, `setup/mac.sh`, `setup/linux.sh`, `files/bin/up`, `files/bin/ic-doctor`, `files/bin/ic-link`, and `files/zsh/ic-workflow.zsh` all source it. Do not reintroduce a second copy of that logic in any of them. `ic-workflow.zsh` is sourced by every interactive shell, so it settles macOS from `$OSTYPE` and only sources `platform.sh` elsewhere; resolve the platform once at the top of that file rather than per alias.
- `programs.eza` in `nix/home/common.nix` keeps its shell integration off. That integration adds bare `ls=eza`, `ll`, `la`, and `lt` aliases at Home Manager's alias order, which shadow the listing commands in `files/zsh/ic-workflow.zsh`, and a bare `eza` off a terminal reads file names from stdin, so agents and scripts got an empty listing or a hang. The workflow layer owns those commands, and `tests/ic_workflow_listing_test.sh` covers them.
- `files/bin/ic-link` deliberately does not link `~/.grok/config.toml`, and `files/bin/ic-doctor` deliberately does not check it. Grok rewrites that file in place, which replaces a symlink with a regular file: a link there made `ic-doctor` FAIL after any Grok run, and rerunning `ic-link` silently discarded what Grok had written. Do not reintroduce the link or the check, and never let `ic-link` create, overwrite, or delete that file.
- `files/bin/ic-link` never links, replaces, or deletes `~/.gemini/GEMINI.md`. That file is Gemini's own memory, written by `/memory add`, so the manual is linked at `~/.gemini/AGENTS.md` instead and `ic-doctor` FAILs if the memory file is ever turned into a symlink. Covered by the `gemini-present` scenario in `tests/ic_link_test.sh` and `gemini-memory-symlinked` in `tests/ic_doctor_test.sh`.
- Skills owned by this repo are discovered, not listed: `setup/lib/skills.sh` returns every `files/skills/<name>/SKILL.md` in the invoking checkout, and `ic-link`, `ic-doctor`, and both test suites all read that one helper, so a new skill needs no list edit and the suites cannot drift from the scripts. Skill links go through `link_skill` in `ic-link`, which refuses a real directory: `ln -sfn` onto a real directory silently creates the link inside it, and `~/.agents/skills` holds real directories from `npx skills`. Do not reintroduce a bare `ln -sfn` for skill links.
- The `~/AGENTS.md` fallback to Claude's manual in `files/bin/ic-link` is gated on the private agents repo being absent, not on the tool-neutral `AGENTS.md` being missing. A cloned but ungenerated repo must warn and leave the link alone, because silently handing Codex Claude-only rules is the exact fault the per-tool manuals exist to remove, and `ic-doctor` FAILs that state rather than accepting it. Covered by the `agents-md-absent` and `agents-md-no-repo` scenarios in `tests/ic_link_test.sh`.

## Cross-platform layout

macOS is activated by nix-darwin, which owns the whole machine. Linux and WSL are activated by standalone Home Manager, which owns the user environment only; nix-darwin has no equivalent for an existing distro, so there is deliberately no system-level layer there.

- Entry points: `nix/user.nix` (macOS), `nix/linux-user.nix`, `nix/wsl-user.nix`.
- Layers they compose, in `nix/home/`: `dotfiles.nix` (the shared `dotfilesDir`), `common.nix` (cross-platform), `desktop.nix` (fonts and linked app configs; not composed into WSL, which has no display server), `darwin.nix` (launchd agents, macOS home), `linux.nix` (systemd user timer, Linux home, `programs.home-manager.enable`), `wsl.nix` (Windows interop aliases, timer left disabled).
- `flake.nix` exposes `darwinConfigurations.mac` plus four `homeConfigurations`: `<user>@linux`, `<user>@linux-aarch64`, `<user>@wsl`, `<user>@wsl-aarch64`. The per-architecture split exists so an ARM machine does not rebuild for x86_64; each configuration is passed its own name as `profileName` so its `rebuild` alias points back at the profile it was built from.
- Nix has no native Windows support. `setup/windows.ps1` therefore sets up WSL2 and runs the Linux bootstrap inside it; it never installs anything on Windows proper. It must clone into the distro's own filesystem, not `/mnt/c`, because the config links out of the checkout by absolute path.

## Upstream sync

This repo is a fork of `kunchenguid/dotfiles-mac-nix`, wired as the `upstream` remote.
Sync with `git fetch upstream && git merge upstream/main`, keeping the fork-specific layers above intact when resolving conflicts.
Upstream has marked itself superseded by `kunchenguid/dotfiles`, a different repo that is not this fork's parent, so that notice is deliberately not carried into this README.

Merge sync PRs with the "Create a merge commit" method, never squash or rebase.
A squash discards the merge parent, so `upstream/main` never becomes an ancestor of `main`: the same files re-conflict on every future manual sync, and the daily `sync-forks` run (fast-forward-only) reports the repo as diverged forever.
Earlier sync PRs were squash-merged for exactly this reason; the ancestry was restored afterward with a `git merge -s ours upstream/main` merge commit, which is the correct recovery if it ever happens again.

## The bootstrap scripts: never run them for real

`setup/mac.sh` installs Nix (via the Determinate installer) and runs a real `nix-darwin` system activation (`darwin-rebuild switch` / `sudo nix run ... switch`); `setup/linux.sh` installs Nix and activates a real Home Manager profile; `setup/install.sh` ends in `exec` on one of the two. Never execute any of the three, the real Determinate installer, `darwin-rebuild switch`, `sudo nix run ...`, the Homebrew installer, or the nvm installer against a dev machine or CI host - these mutate the host permanently. All validation of them must go through the suites below, which run the actual scripts with `PATH` masked to stub executables so nothing real is ever installed or activated.

## Fresh-machine single-pass contract

`setup/mac.sh` must bootstrap a brand-new Mac in one run, with no "run it again in a new shell" step. After the Determinate installer runs, the script sources the Nix daemon profile (`NIX_DAEMON_PROFILE`, defaults to `/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh`) into the current shell so `nix` is usable immediately, then activates nix-darwin for the first time via `sudo <absolute nix path> --extra-experimental-features "nix-command flakes" run nix-darwin/master#darwin-rebuild -- switch --flake ...` (absolute path because `sudo` doesn't inherit the newly-sourced PATH). `NIX_DAEMON_PROFILE` and `DARWIN_REBUILD_BIN` are both overridable via environment variables (defaulting to the real canonical paths) specifically so tests can point them at a sandbox instead of the real filesystem. Any future edit to this bootstrap logic must preserve: single-pass success on a fresh machine, and the existing already-installed fast path (`$DARWIN_REBUILD_BIN switch`) staying untouched.

## Testing

Nine suites:

```bash
bash tests/mac_setup_test.sh        # setup/mac.sh, stubbed
bash tests/install_dispatch_test.sh # setup/install.sh detection and dispatch, stubbed
bash tests/sync_forks_test.sh       # files/bin/sync-forks, sandboxed git fixtures
bash tests/ic_link_test.sh          # files/bin/ic-link per-tool manual wiring, sandboxed HOME
bash tests/ic_mcp_test.sh           # files/bin/ic-mcp MCP registration, stub agent CLIs
bash tests/ic_doctor_test.sh        # files/bin/ic-doctor lint-tool, background-job, auth, and cross-tool checks (sections 3, 5, 6, and 7), sandboxed HOME
bash tests/ic_workflow_listing_test.sh # files/zsh/ic-workflow.zsh listing commands off a terminal, stub eza
bash tests/ic_typesafe_wrapper_test.sh # files/zsh/ic-workflow.zsh claude and grok Keychain wrappers, stub security
bash tests/linux_e2e_docker.sh      # real Linux and WSL install in a container
```

All but the last install nothing and run anywhere; `linux_e2e_docker.sh` needs Docker and skips itself without it.

`tests/README.md` is the authoritative description of what each suite covers - the stubs, the scenarios, the fixture placement, and the sandbox guards - and is the file to update when a suite changes. Do not restate that detail here.

Two things are deliberately not covered by any suite, and claims about them must not be made: the Determinate installer branch of `setup/linux.sh` (the container image already ships Nix, so that branch is skipped, exactly as `setup/mac.sh`'s installer branch is never really run), and `setup/windows.ps1` in its entirety, which needs Windows and PowerShell.

## Maintaining this file

Keep this file for knowledge useful to almost every future agent session in this project.
Do not repeat what the codebase already shows; point to the authoritative file or command instead.
Prefer rewriting or pruning existing entries over appending new ones.
When updating this file, preserve this bar for all agents and keep entries concise.
