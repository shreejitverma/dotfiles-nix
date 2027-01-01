#!/bin/bash
#
# ic_doctor_test.sh: sandbox regression test for files/bin/ic-doctor's per-tool
# manual checks (the cross-tool ~/AGENTS.md chain, Grok, and Gemini).
#
# Runs the real ic-doctor against a fake $HOME. It must:
#   - accept ~/AGENTS.md linked to the tool-neutral agents/AGENTS.md, fail when
#     it resolves to Claude's manual instead, fail when it dangles, fail naming
#     bin/build-manuals when the repo is cloned but the neutral build is not
#     generated, and accept the Claude fallback only with no agents repo at all
#   - fail when any of the four manuals has lost the 'Default development
#     system' routing section, not only when Claude's has
#   - skip Grok checks when ~/.grok is absent
#   - accept a single official binary at ~/.local/bin/grok plus GROK.md wiring
#   - fail when grok on PATH is not ~/.local/bin/grok
#   - fail when a second grok binary is on PATH
#   - fail when ~/.grok/AGENTS.md is not a symlink to ~/github/agents/GROK.md,
#     naming the actual target, whether or not GROK.md or the agents repo exists
#   - check every ~/github/agents/grok/agents/*.md link, whatever the names
#   - fail on a dangling ~/.grok/agents link whose agents-repo source is gone
#   - never check ~/.grok/config.toml (Grok owns and rewrites that file)
#   - warn once, without failing, when ~/github/agents is not cloned
#   - name the missing source when the agents repo lacks GROK.md (FAIL) or
#     grok/agents (warn only: agent definitions are optional)
#   - skip Gemini checks when ~/.gemini is absent, and otherwise fail when
#     ~/.gemini/AGENTS.md is not linked to GEMINI.md, naming the actual target
#     whether or not GEMINI.md or the agents repo exists, when GEMINI.md is
#     missing from the repo, when ~/.gemini/GEMINI.md (Gemini's memory file) has
#     been made a symlink, or when a linked manual is not listed in
#     context.fileName, while never blaming context.fileName where no manual is
#     linked at all
#   - skip Muse checks when its config directory is absent, accept its native
#     AGENTS.md linked to MUSE.md, warn without failing on a hand-written one,
#     and fail when it is missing, points at another manual, or MUSE.md is
#     missing from the repo
#   - FAIL, naming the forks, when the last real sync run failed for any, even
#     with a later dry run in the same or a newer log, name the install command
#     for a fork whose reinstall failed, FAIL on a run that stopped on a
#     manifest error, and never report a cut-off run as healthy
#   - on macOS, FAIL on a user launchd agent whose program, script, or Nix store
#     path is gone and can be identified in the arguments or the wrapped
#     command, never on a path right after an option flag unless it is a store
#     path, and warn on one that is stopped after a failed run
#   - warn, without failing, when memos reports the memory node unhealthy
#   - report the section 6 claude quota read as ok only for a real quota row
#     with a numeric percentage, and warn on attention lines alone
#   - check Claude subagent and rule links from ~/github/agents, including
#     dangling ones, every hook script settings.json runs, and whether
#     build-manuals --check reports the generated manuals current
#   - on macOS, accept the linked C++ lint tools and only warn, naming each,
#     when one is missing or dangling; off macOS, skip that check
#
# Other ic-doctor sections (checkout path, forks, host binaries) still run and
# may FAIL; this suite only asserts the C++ lint-tool lines of section 3, the
# sync-result, launchd, and memory lines of section 5, and sections 6 and 7.
# Nothing touches the real home directory. Honours DEBUG_KEEP_SANDBOX=1.
#
# Run: bash tests/ic_doctor_test.sh
set -uo pipefail

REPO_ROOT="$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && cd .. && pwd)"
SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/ic-doctor-test.XXXXXX")"
# ic-doctor resolves Muse's config directory through XDG_CONFIG_HOME, so an
# inherited value would point the sandboxed run at the real one.
unset XDG_CONFIG_HOME
# The same set ic-doctor derives: skills from other repos plus files/skills.
# shellcheck source=../setup/lib/skills.sh
. "$REPO_ROOT/setup/lib/skills.sh"
SKILLS="archify axi chrome-devtools-axi diagram-design gh-axi gnhf lavish no-mistakes quota-axi stow tasks-axi x-axi $(ic_owned_skills "$REPO_ROOT" | tr '\n' ' ')"

# shellcheck disable=SC2329  # invoked by the EXIT trap
cleanup() {
  if [ "${DEBUG_KEEP_SANDBOX:-0}" = "1" ]; then
    echo "DEBUG_KEEP_SANDBOX=1: sandbox left at $SANDBOX"
  else
    rm -rf "$SANDBOX"
  fi
}
trap cleanup EXIT

FAILS=0
ok()   { printf 'ok: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; FAILS=$((FAILS + 1)); }

assert_grep() {
  if grep -qE "$2" <<<"$1" 2>/dev/null; then ok "$3"; else fail "$3 (no match for '$2')"; fi
}
assert_not_grep() {
  if grep -qE "$2" <<<"$1" 2>/dev/null; then fail "$3 (unexpected match for '$2')"; else ok "$3"; fi
}
assert_line_count() {
  local n
  n=$(grep -cE "$2" <<<"$1" 2>/dev/null || true)
  if [ "$n" = "$3" ]; then ok "$4"; else fail "$4 (got $n lines matching '$2', want $3)"; fi
}

new_home() {
  local home="$SANDBOX/home-$1"
  mkdir -p "$home"
  printf '%s\n' "$home"
}

plant_grok_bin() {
  local dest="$1"
  local version="${2:-grok 1.0.34 (deadbeef) [stable]}"
  mkdir -p "$(dirname "$dest")"
  printf '%s\n' '#!/bin/bash' "echo '$version'" >"$dest"
  chmod +x "$dest"
}

# Stub quota-axi so the auth section can be exercised without a live provider.
# `mode` picks the shape the real tool emits: a quota row with a numeric
# percentage when it can read the provider, or attention lines whose third
# field is a word when it cannot (rate limited, or not authenticated).
plant_quota_axi() {
  local dest="$1" mode="$2"
  mkdir -p "$(dirname "$dest")"
  {
    printf '%s\n' '#!/bin/bash'
    printf '%s\n' 'echo "quota[2]{provider,scope,effectivePercentRemaining}:"'
    if [ "$mode" = readable ]; then
      printf '%s\n' 'echo "  claude,all_models,63,0.8425,through_reset,established,five_hour"'
    else
      printf '%s\n' 'echo "  claude,all,stale,\"fetch failed rate limited\",none"'
      printf '%s\n' 'echo "  claude,all_models,headroom_unknown,five_hour + seven_day,none"'
    fi
  } >"$dest"
  chmod +x "$dest"
}

plant_grok_skills() {
  local home="$1"
  local s
  mkdir -p "$home/.grok/skills"
  for s in $SKILLS; do
    mkdir -p "$home/.agents/skills/$s"
    printf '%s\n' "# $s" >"$home/.agents/skills/$s/SKILL.md"
    ln -sfn "../../.agents/skills/$s" "$home/.grok/skills/$s"
  done
}

plant_wiring() {
  local home="$1"
  local repo="$home/github/agents"
  mkdir -p "$repo/claude" "$repo/grok/agents" "$home/.claude" "$home/.grok/agents"
  printf '%s\n' '# Claude operating manual' '## Default development system' >"$repo/CLAUDE.md"
  printf '%s\n' '# Tool-neutral manual' '## Default development system' >"$repo/AGENTS.md"
  printf '%s\n' '# Gemini operating manual' '## Default development system' >"$repo/GEMINI.md"
  printf '%s\n' '# Muse operating manual' '## Default development system' >"$repo/MUSE.md"
  printf '%s\n' '# Grok operating manual' '## Default development system' >"$repo/GROK.md"
  printf '%s\n' 'opinions' >"$repo/OPINIONS.md"
  printf '%s\n' 'voice' >"$repo/VOICE.md"
  printf '%s\n' '{}' >"$repo/claude/settings.json"
  printf '%s\n' 'default = "grok-4.6"' >"$repo/grok/config.toml"
  printf '%s\n' '# implementer' >"$repo/grok/agents/implementer.md"
  printf '%s\n' '# reviewer' >"$repo/grok/agents/reviewer.md"
  ln -sfn "$repo/AGENTS.md" "$home/AGENTS.md"
  ln -sf "$repo/CLAUDE.md" "$home/.claude/CLAUDE.md"
  ln -sf "$repo/GROK.md" "$home/.grok/AGENTS.md"
  printf '%s\n' 'auto_update = true' >"$home/.grok/config.toml"
  ln -sf "$repo/grok/agents/implementer.md" "$home/.grok/agents/implementer.md"
  ln -sf "$repo/grok/agents/reviewer.md" "$home/.grok/agents/reviewer.md"
  ln -sf "$repo/OPINIONS.md" "$home/OPINIONS.md"
  ln -sf "$repo/VOICE.md" "$home/VOICE.md"
  ln -sf "$repo/claude/settings.json" "$home/.claude/settings.json"
  plant_grok_skills "$home"
}

plant_gemini() {
  local home="$1"
  mkdir -p "$home/.gemini"
  printf '%s\n' '## Gemini Added Memories' >"$home/.gemini/GEMINI.md"
  printf '%s\n' '{"context": {"fileName": ["AGENTS.md", "GEMINI.md"]}}' >"$home/.gemini/settings.json"
  ln -sfn "$home/github/agents/GEMINI.md" "$home/.gemini/AGENTS.md"
}

plant_muse() {
  local home="$1"
  mkdir -p "$home/.config/muse"
  printf '%s\n' '{"meta":"credential"}' >"$home/.config/muse/auth.json"
  ln -sfn "$home/github/agents/MUSE.md" "$home/.config/muse/AGENTS.md"
}

run_section7() {
  local home="$1"
  local log
  log="$SANDBOX/$(basename "$home").log"
  env -u NVM_DIR HOME="$home" "$REPO_ROOT/files/bin/ic-doctor" >"$log" 2>&1 || true
  awk '/\[7\/7\]/,0' "$log"
}

# --- skip when Grok is not installed ---
home=$(new_home no-grok)
section=$(run_section7 "$home")
assert_grep "$section" 'warn  grok not set up \(~/.grok absent\); skipping' \
  "skips Grok checks when ~/.grok is absent"
assert_not_grep "$section" 'FAIL  grok' \
  "does not FAIL grok checks when ~/.grok is absent"

# --- healthy official binary and personal layer ---
home=$(new_home healthy)
plant_wiring "$home"
plant_grok_bin "$home/.local/bin/grok"
section=$(run_section7 "$home")
assert_grep "$section" 'ok    grok grok 1\.0\.34 \(deadbeef\) \[stable\]' \
  "accepts the official grok binary at ~/.local/bin/grok"
assert_grep "$section" 'ok    grok: ~/.grok/AGENTS.md -> ~/github/agents/GROK.md' \
  "accepts ~/.grok/AGENTS.md linked to GROK.md"
assert_grep "$section" 'ok    GROK.md declares the default development system' \
  "accepts GROK.md with the default development system section"
assert_grep "$section" 'ok    grok: all skills linked' \
  "accepts grok skill mirrors"
assert_grep "$section" 'ok    grok: 2 agent definitions linked' \
  "accepts grok agent definitions linked from the agents repo"
assert_not_grep "$section" 'config\.toml' \
  "does not check the Grok-owned regular file ~/.grok/config.toml"
assert_grep "$section" 'ok    personal layer versioned in ~/github/agents' \
  "personal layer check passes without any ~/.grok entry"
assert_not_grep "$section" 'FAIL  grok' \
  "does not FAIL grok checks when wiring and the official binary are healthy"
assert_not_grep "$section" 'FAIL  GROK' \
  "does not FAIL GROK.md when it declares the default development system"

# --- grok on PATH is not the official installer path ---
home=$(new_home wrong-path)
plant_wiring "$home"
plant_grok_bin "$home/go/bin/grok"
section=$(run_section7 "$home")
assert_grep "$section" 'FAIL  grok on PATH is .*/go/bin/grok, want ~/.local/bin/grok' \
  "fails when grok on PATH is not ~/.local/bin/grok"

# --- second grok binary on PATH ---
home=$(new_home dup)
plant_wiring "$home"
plant_grok_bin "$home/.local/bin/grok"
plant_grok_bin "$home/go/bin/grok"
section=$(run_section7 "$home")
assert_grep "$section" 'FAIL  grok: 2 copies on PATH:' \
  "fails when a second grok binary is on PATH"
assert_grep "$section" 'keep ~/.local/bin/grok; npm uninstall -g @xai-official/grok' \
  "names the official binary and the npm uninstall to drop the extra copy"

# --- AGENTS.md must not point at Claude's file ---
home=$(new_home claude-pointer)
plant_wiring "$home"
plant_grok_bin "$home/.local/bin/grok"
ln -sfn "$home/AGENTS.md" "$home/.grok/AGENTS.md"
section=$(run_section7 "$home")
assert_grep "$section" "FAIL  grok: ~/.grok/AGENTS.md points at $home/AGENTS\.md, not ~/github/agents/GROK\.md \(run: ic-link\)" \
  "fails naming Claude's manual as the target when ~/.grok/AGENTS.md points at it"
assert_line_count "$section" 'FAIL .*\.grok/AGENTS\.md' 1 \
  "a mislinked ~/.grok/AGENTS.md yields exactly one FAIL line"

# --- a missing GROK.md must not hide a link to Claude's manual ---
home=$(new_home claude-pointer-no-manual)
plant_wiring "$home"
plant_grok_bin "$home/.local/bin/grok"
rm "$home/github/agents/GROK.md"
ln -sfn "$home/AGENTS.md" "$home/.grok/AGENTS.md"
section=$(run_section7 "$home")
assert_grep "$section" 'FAIL  grok: ~/github/agents/GROK\.md missing' \
  "reports the missing GROK.md source"
assert_grep "$section" "FAIL  grok: ~/.grok/AGENTS.md points at $home/AGENTS\.md, not ~/github/agents/GROK\.md \(add ~/github/agents/GROK\.md, then run: ic-link\)" \
  "still names Claude's manual as the target, as its own line, when GROK.md is missing"

# --- nor must an uncloned agents repo ---
home=$(new_home claude-pointer-no-repo)
mkdir -p "$home/.grok"
plant_grok_skills "$home"
plant_grok_bin "$home/.local/bin/grok"
ln -sfn ".claude/CLAUDE.md" "$home/AGENTS.md"
ln -sfn "$home/AGENTS.md" "$home/.grok/AGENTS.md"
section=$(run_section7 "$home")
assert_grep "$section" "FAIL  grok: ~/.grok/AGENTS.md points at $home/AGENTS\.md, not ~/github/agents/GROK\.md" \
  "names Claude's manual as the target even when ~/github/agents is not cloned"
assert_line_count "$section" 'warn  grok: private agents repo not cloned' 1 \
  "still warns once about the uncloned agents repo"

# --- a regular file is not Grok's versioned manual ---
home=$(new_home manual-regular-file)
plant_wiring "$home"
plant_grok_bin "$home/.local/bin/grok"
rm "$home/.grok/AGENTS.md"
printf '%s\n' 'loose manual' >"$home/.grok/AGENTS.md"
section=$(run_section7 "$home")
assert_grep "$section" 'FAIL  grok: ~/.grok/AGENTS.md is missing or not a symlink to ~/github/agents/GROK\.md \(run: ic-link\)' \
  "fails when ~/.grok/AGENTS.md is a regular file"

# --- any version string is accepted at the official path ---
home=$(new_home other-channel)
plant_wiring "$home"
plant_grok_bin "$home/.local/bin/grok" "grok 2.0.0 (cafef00d) [canary]"
section=$(run_section7 "$home")
assert_grep "$section" 'ok    grok grok 2\.0\.0 \(cafef00d\) \[canary\]' \
  "accepts an unrecognised channel label from the binary at ~/.local/bin/grok"
assert_not_grep "$section" 'FAIL  grok' \
  "does not FAIL on the version string format"

# --- agent definitions follow the repo, not a fixed name list ---
home=$(new_home renamed-agent)
plant_wiring "$home"
plant_grok_bin "$home/.local/bin/grok"
mv "$home/github/agents/grok/agents/reviewer.md" "$home/github/agents/grok/agents/auditor.md"
section=$(run_section7 "$home")
assert_grep "$section" 'FAIL  grok: agent definitions not linked: auditor\.md \(run: ic-link\)' \
  "fails naming an agent definition that is in the repo but not linked"
ln -sf "$home/github/agents/grok/agents/auditor.md" "$home/.grok/agents/auditor.md"
section=$(run_section7 "$home")
assert_grep "$section" 'ok    grok: 2 agent definitions linked' \
  "accepts a renamed agent definition once it is linked"
assert_grep "$section" 'FAIL  grok: dangling agent links, source gone from ~/github/agents/grok/agents: reviewer\.md \(remove: cd ~/.grok/agents && rm reviewer\.md\)' \
  "fails naming the dangling link a rename leaves behind, with the command that removes it"
rm "$home/.grok/agents/reviewer.md"
ln -s "$home/elsewhere/mine.md" "$home/.grok/agents/mine.md"
section=$(run_section7 "$home")
assert_not_grep "$section" 'FAIL  (grok|GROK)' \
  "passes once the dangling link is removed, ignoring a dangling link that never pointed into the agents repo"
assert_not_grep "$section" 'reviewer' \
  "does not expect an agent name the repo no longer has"

# --- Grok installed, private agents repo not cloned ---
home=$(new_home no-agents-repo)
mkdir -p "$home/.grok"
printf '%s\n' 'auto_update = true' >"$home/.grok/config.toml"
plant_grok_skills "$home"
plant_grok_bin "$home/.local/bin/grok"
section=$(run_section7 "$home")
assert_line_count "$section" 'warn  grok: private agents repo not cloned' 1 \
  "warns once when Grok is installed but ~/github/agents is not cloned"
assert_grep "$section" 'ok    grok: all skills linked' \
  "still checks the skill mirrors without the agents repo"
assert_not_grep "$section" 'FAIL  (grok|GROK)' \
  "does not FAIL grok checks when ~/github/agents is not cloned"

# --- agents repo as the README describes it: GROK.md, no grok/agents ---
home=$(new_home no-grok-agents)
plant_wiring "$home"
plant_grok_bin "$home/.local/bin/grok"
rm -rf "$home/github/agents/grok/agents"
rm "$home/.grok/agents/implementer.md" "$home/.grok/agents/reviewer.md"
section=$(run_section7 "$home")
assert_line_count "$section" 'warn  grok: no agent definitions at ~/github/agents/grok/agents/\*\.md' 1 \
  "warns once when the agents repo has no grok/agents"
assert_not_grep "$section" 'FAIL  (grok|GROK)' \
  "passes the Grok checks without any agent definitions"

# --- agents repo present but missing the Grok sources ---
home=$(new_home no-grok-sources)
plant_wiring "$home"
plant_grok_bin "$home/.local/bin/grok"
rm -rf "$home/github/agents/GROK.md" "$home/github/agents/grok/agents"
section=$(run_section7 "$home")
assert_grep "$section" 'FAIL  grok: ~/github/agents/GROK\.md missing' \
  "names the missing GROK.md source file"
assert_line_count "$section" 'FAIL .*\.grok/AGENTS\.md' 0 \
  "does not blame a ~/.grok/AGENTS.md that already points at GROK.md for the missing source"
assert_line_count "$section" 'warn  grok: no agent definitions at ~/github/agents/grok/agents/\*\.md' 1 \
  "warns once, naming the missing grok/agents source"
assert_not_grep "$section" 'FAIL  grok: no agent definitions' \
  "does not FAIL on the absent optional grok/agents source"
assert_grep "$section" 'FAIL  grok: dangling agent links, source gone from ~/github/agents/grok/agents: implementer\.md reviewer\.md \(remove: cd ~/.grok/agents && rm implementer\.md reviewer\.md\)' \
  "names every link left dangling when the repo has no agent definitions at all"
assert_not_grep "$section" 'FAIL  (grok|GROK)[^(]*\(run: ic-link\)' \
  "does not offer a bare 'run: ic-link' when the source is absent"

# --- the cross-tool ~/AGENTS.md chain carries the tool-neutral manual ---
home=$(new_home neutral-manual)
plant_wiring "$home"
section=$(run_section7 "$home")
assert_grep "$section" 'ok    ~/AGENTS.md -> agents/AGENTS.md \(tool-neutral\)' \
  "accepts ~/AGENTS.md linked to the tool-neutral manual"
assert_not_grep "$section" 'FAIL  ~/AGENTS.md' \
  "does not FAIL the cross-tool chain when it carries the neutral manual"
assert_grep "$section" 'ok    agents/AGENTS.md declares the default development system' \
  "checks the routing section in the manual Codex resolves to, not only Claude's"

# --- the neutral manual Codex reads has lost the routing section ---
home=$(new_home neutral-manual-no-routing)
plant_wiring "$home"
printf '%s\n' '# Tool-neutral manual' >"$home/github/agents/AGENTS.md"
section=$(run_section7 "$home")
assert_grep "$section" "FAIL  agents/AGENTS.md missing the 'Default development system' section" \
  "fails when the neutral manual no longer declares the default development system"
assert_grep "$section" 'ok    CLAUDE.md declares the default development system' \
  "still reports Claude's own manual separately, since Claude reads it directly"

# --- ~/AGENTS.md pointing at Claude's manual while a neutral build exists ---
home=$(new_home neutral-manual-claude-pointer)
plant_wiring "$home"
ln -sfn ".claude/CLAUDE.md" "$home/AGENTS.md"
section=$(run_section7 "$home")
assert_grep "$section" "FAIL  ~/AGENTS.md still resolves to Claude's manual, so Codex reads Claude-only rules \(run: ic-link\)" \
  "fails when ~/AGENTS.md resolves to Claude's manual though a neutral build exists"

# --- agents repo cloned, neutral manual never generated ---
home=$(new_home neutral-manual-not-generated)
plant_wiring "$home"
rm "$home/github/agents/AGENTS.md"
ln -sfn ".claude/CLAUDE.md" "$home/AGENTS.md"
section=$(run_section7 "$home")
assert_grep "$section" 'FAIL  ~/github/agents/AGENTS.md not generated.*\(run: ~/github/agents/bin/build-manuals, then ic-link\)' \
  "fails naming build-manuals when the repo is cloned but the neutral build is missing"
assert_not_grep "$section" 'ok    ~/AGENTS.md' \
  "does not report the Claude fallback as ok while the agents repo is cloned"

# --- no agents repo at all: the Claude fallback is the only target there is ---
home=$(new_home no-agents-repo-fallback)
mkdir -p "$home/.claude"
printf '%s\n' '# Claude operating manual' '## Default development system' >"$home/.claude/CLAUDE.md"
ln -sfn ".claude/CLAUDE.md" "$home/AGENTS.md"
section=$(run_section7 "$home")
assert_grep "$section" 'ok    ~/AGENTS.md -> ~/.claude/CLAUDE.md \(no agents repo; neutral manual unavailable\)' \
  "accepts the Claude fallback when the agents repo is not cloned"

# --- the same fallback target, with nothing behind it ---
home=$(new_home agents-md-dangling)
ln -sfn ".claude/CLAUDE.md" "$home/AGENTS.md"
section=$(run_section7 "$home")
assert_grep "$section" 'FAIL  ~/AGENTS.md is missing or dangles, so Codex reads nothing \(clone ~/github/agents, then run: ic-link\)' \
  "fails on a dangling ~/AGENTS.md rather than accepting its target as the fallback"
assert_not_grep "$section" 'FAIL  ~/AGENTS.md[^(]*\(run: ic-link\)$' \
  "does not offer a bare 'run: ic-link', which is what created the dangling link"

# --- the same dangling link with the agents repo cloned, where ic-link is the fix ---
home=$(new_home agents-md-dangling-with-repo)
plant_wiring "$home"
rm "$home/.claude/CLAUDE.md"
ln -sfn ".claude/CLAUDE.md" "$home/AGENTS.md"
section=$(run_section7 "$home")
assert_grep "$section" 'FAIL  ~/AGENTS.md is missing or dangles, so Codex reads nothing \(run: ic-link\)' \
  "offers ic-link for a dangling ~/AGENTS.md once there is a manual to point it at"

# --- the repo cloned, but bin/build-manuals never run, so there is still no target ---
home=$(new_home agents-md-dangling-no-manuals)
plant_wiring "$home"
rm "$home/github/agents/AGENTS.md" "$home/github/agents/CLAUDE.md"
ln -sfn ".claude/CLAUDE.md" "$home/AGENTS.md"
section=$(run_section7 "$home")
assert_grep "$section" 'FAIL  ~/AGENTS.md is missing or dangles, so Codex reads nothing \(run: ~/github/agents/bin/build-manuals, then ic-link\)' \
  "names build-manuals when the repo is cloned but no manual is generated to point at"
assert_not_grep "$section" 'FAIL  ~/AGENTS.md[^(]*\(run: ic-link\)$' \
  "does not offer a bare 'run: ic-link' when rerunning it would recreate the dangling link"

# --- Claude's manual is not a substitute for the neutral one the link needs ---
home=$(new_home agents-md-dangling-claude-manual-only)
plant_wiring "$home"
rm "$home/github/agents/AGENTS.md" "$home/.claude/CLAUDE.md"
ln -sfn ".claude/CLAUDE.md" "$home/AGENTS.md"
section=$(run_section7 "$home")
assert_grep "$section" 'FAIL  ~/AGENTS.md is missing or dangles, so Codex reads nothing \(run: ~/github/agents/bin/build-manuals, then ic-link\)' \
  "names build-manuals when only Claude's manual is generated, since ic-link cannot make a neutral one"

# --- skip when Muse is not installed ---
home=$(new_home muse-absent)
plant_wiring "$home"
section=$(run_section7 "$home")
assert_grep "$section" "warn  muse not set up \\($home/\\.config/muse absent\\); skipping" \
  "skips Muse checks when its config directory is absent"
assert_not_grep "$section" 'FAIL  muse' \
  "does not FAIL muse checks when Muse is not installed"

# --- healthy Muse wiring ---
home=$(new_home muse-healthy)
plant_wiring "$home"
plant_muse "$home"
section=$(run_section7 "$home")
assert_grep "$section" "ok    muse: $home/\\.config/muse/AGENTS\\.md -> agents/MUSE\\.md" \
  "accepts Muse's native AGENTS.md linked to Muse's own manual"
assert_grep "$section" 'ok    MUSE.md declares the default development system' \
  "checks the routing section in the manual Muse loads"
assert_not_grep "$section" 'FAIL  muse' \
  "does not FAIL muse checks when the manual is linked"

# --- manual not linked: Muse falls back to Claude's manual ---
home=$(new_home muse-manual-unlinked)
plant_wiring "$home"
plant_muse "$home"
rm "$home/.config/muse/AGENTS.md"
section=$(run_section7 "$home")
assert_grep "$section" "FAIL  muse: $home/\\.config/muse/AGENTS\\.md is missing, so Muse falls back to Claude's manual \\(run: ic-link\\)" \
  "fails naming the fix when Muse's native AGENTS.md is missing"

# --- a link at another tool's manual is a FAIL ---
home=$(new_home muse-claude-pointer)
plant_wiring "$home"
plant_muse "$home"
ln -sfn "$home/.claude/CLAUDE.md" "$home/.config/muse/AGENTS.md"
section=$(run_section7 "$home")
assert_grep "$section" "FAIL  muse: $home/\\.config/muse/AGENTS\\.md points at $home/\\.claude/CLAUDE\\.md, not ~/github/agents/MUSE\\.md \\(run: ic-link\\)" \
  "fails naming Claude's manual when Muse's AGENTS.md points at it"
assert_line_count "$section" 'FAIL .*muse/AGENTS\.md' 1 \
  "a mislinked Muse AGENTS.md yields exactly one FAIL line"

# --- a hand-written native file is the user's own rules: warn, never FAIL ---
home=$(new_home muse-hand-written)
plant_wiring "$home"
plant_muse "$home"
rm "$home/.config/muse/AGENTS.md"
printf '%s\n' '# my own muse rules' >"$home/.config/muse/AGENTS.md"
section=$(run_section7 "$home")
assert_grep "$section" "warn  muse: $home/\\.config/muse/AGENTS\\.md is a hand-written file" \
  "warns when Muse's AGENTS.md is a hand-written file"
assert_not_grep "$section" 'FAIL  muse' \
  "does not FAIL a hand-written Muse AGENTS.md"

# --- MUSE.md missing from the agents repo ---
home=$(new_home muse-no-manual)
plant_wiring "$home"
plant_muse "$home"
rm "$home/github/agents/MUSE.md"
section=$(run_section7 "$home")
assert_grep "$section" "FAIL  muse: $home/github/agents/MUSE\\.md missing, so there is no manual to link \\(run: ~/github/agents/bin/build-manuals, then ic-link\\)" \
  "fails naming build-manuals when the agents repo lacks MUSE.md"

# --- skip when Gemini is not installed ---
home=$(new_home gemini-absent)
plant_wiring "$home"
section=$(run_section7 "$home")
assert_grep "$section" 'warn  gemini not set up \(~/.gemini absent\); skipping' \
  "skips Gemini checks when ~/.gemini is absent"
assert_not_grep "$section" 'FAIL  gemini' \
  "does not FAIL gemini checks when ~/.gemini is absent"

# --- healthy Gemini wiring ---
home=$(new_home gemini-healthy)
plant_wiring "$home"
plant_gemini "$home"
section=$(run_section7 "$home")
assert_grep "$section" 'ok    gemini: ~/.gemini/AGENTS.md -> agents/GEMINI.md' \
  "accepts ~/.gemini/AGENTS.md linked to Gemini's own manual"
assert_grep "$section" 'ok    gemini: context.fileName lists AGENTS.md' \
  "accepts a settings.json whose context.fileName lists AGENTS.md"
assert_grep "$section" 'ok    GEMINI.md declares the default development system' \
  "checks the routing section in the manual Gemini loads, as it does for the other three"
assert_not_grep "$section" 'FAIL  gemini' \
  "does not FAIL gemini checks when the manual is linked and actually loaded"
assert_not_grep "$section" 'FAIL  GEMINI' \
  "does not FAIL GEMINI.md when it declares the default development system"

# --- the manual Gemini loads has lost the routing section ---
home=$(new_home gemini-manual-no-routing)
plant_wiring "$home"
plant_gemini "$home"
printf '%s\n' '# Gemini operating manual' >"$home/github/agents/GEMINI.md"
section=$(run_section7 "$home")
assert_grep "$section" "FAIL  GEMINI.md missing the 'Default development system' section" \
  "fails when the manual Gemini loads no longer routes work through firstmate"
assert_grep "$section" 'ok    gemini: ~/.gemini/AGENTS.md -> agents/GEMINI.md' \
  "still reports the link itself as healthy, since only the manual's content regressed"

# --- Gemini's own memory file must stay a real file ---
home=$(new_home gemini-memory-symlinked)
plant_wiring "$home"
plant_gemini "$home"
ln -sfn "$home/github/agents/GEMINI.md" "$home/.gemini/GEMINI.md"
section=$(run_section7 "$home")
assert_grep "$section" "FAIL  gemini: ~/.gemini/GEMINI.md is a symlink; it is Gemini's own memory file and must stay a real file \(replace the link with a real file holding what it points at\)" \
  "fails when Gemini's memory file has been replaced with a symlink, naming the fix"

# --- manual not linked ---
home=$(new_home gemini-manual-unlinked)
plant_wiring "$home"
plant_gemini "$home"
rm "$home/.gemini/AGENTS.md"
section=$(run_section7 "$home")
assert_grep "$section" 'FAIL  gemini: ~/.gemini/AGENTS.md is missing or not a symlink to ~/github/agents/GEMINI\.md \(run: ic-link\)' \
  "fails naming the source when ~/.gemini/AGENTS.md is not linked"

# --- a hand-made link at another tool's manual is a FAIL in every state ---
home=$(new_home gemini-claude-pointer)
plant_wiring "$home"
plant_gemini "$home"
ln -sfn "$home/.claude/CLAUDE.md" "$home/.gemini/AGENTS.md"
section=$(run_section7 "$home")
assert_grep "$section" "FAIL  gemini: ~/.gemini/AGENTS.md points at $home/.claude/CLAUDE\.md, not ~/github/agents/GEMINI\.md \(run: ic-link\)" \
  "fails naming Claude's manual as the target when ~/.gemini/AGENTS.md points at it"
assert_line_count "$section" 'FAIL .*\.gemini/AGENTS\.md' 1 \
  "a mislinked ~/.gemini/AGENTS.md yields exactly one FAIL line"

# --- and is still a FAIL with no agents repo, the state every hand-made link is in ---
home=$(new_home gemini-claude-pointer-no-repo)
mkdir -p "$home/.gemini" "$home/.claude"
printf '%s\n' '# Claude operating manual' '## Default development system' >"$home/.claude/CLAUDE.md"
ln -sfn "$home/.claude/CLAUDE.md" "$home/.gemini/AGENTS.md"
section=$(run_section7 "$home")
assert_grep "$section" "FAIL  gemini: ~/.gemini/AGENTS.md points at $home/.claude/CLAUDE\.md, not ~/github/agents/GEMINI\.md \(clone ~/github/agents, then run: ic-link\)" \
  "names Claude's manual as the target, and the clone to do first, when ~/github/agents is absent"
assert_not_grep "$section" 'gemini.*bin/build-manuals' \
  "does not name a build script that is not on disk until the repo is cloned"
assert_not_grep "$section" 'gemini.*manual not linked' \
  "does not also claim no manual is linked, when the wrong one is"
assert_grep "$section" 'warn  gemini: private agents repo not cloned \(~/github/agents\); manual not checked' \
  "says what was not checked rather than asserting a link state"

# --- a hand-made link at the manual a missing repo would provide ---
home=$(new_home gemini-dangling-no-repo)
mkdir -p "$home/.gemini"
printf '%s\n' '## Gemini Added Memories' >"$home/.gemini/GEMINI.md"
ln -sfn "$home/github/agents/GEMINI.md" "$home/.gemini/AGENTS.md"
section=$(run_section7 "$home")
assert_grep "$section" 'warn  gemini: ~/.gemini/AGENTS.md points at ~/github/agents/GEMINI.md, which does not exist until the private agents repo is cloned' \
  "reports a dangling hand-made link rather than falling silent about Gemini"
assert_line_count "$section" '(ok|warn|FAIL)  gemini' 1 \
  "says exactly one thing about Gemini in that state"

# --- agents repo present but missing the Gemini source ---
home=$(new_home gemini-no-manual-source)
plant_wiring "$home"
plant_gemini "$home"
rm "$home/github/agents/GEMINI.md"
section=$(run_section7 "$home")
assert_grep "$section" "FAIL  gemini: $home/github/agents/GEMINI\.md missing, so there is no manual to link \(run: ~/github/agents/bin/build-manuals, then ic-link\)" \
  "names build-manuals, since GEMINI.md is generated and must not be hand-written"
assert_line_count "$section" 'FAIL  gemini' 1 \
  "a missing GEMINI.md source yields exactly one Gemini FAIL line"

# --- the link alone is not enough: Gemini reads only the listed filenames ---
home=$(new_home gemini-settings-without-agents-md)
plant_wiring "$home"
plant_gemini "$home"
printf '%s\n' '{"context": {"fileName": ["GEMINI.md"]}}' >"$home/.gemini/settings.json"
section=$(run_section7 "$home")
assert_grep "$section" 'FAIL  gemini: ~/.gemini/settings.json context.fileName does not list AGENTS.md, so the linked manual is never loaded \(add "AGENTS.md" to context.fileName by hand; ic-link never writes settings.json, which is Gemini.s own file\)' \
  "fails naming the hand step, since ic-link deliberately never writes settings.json"

# --- Gemini installed, private agents repo not cloned ---
home=$(new_home gemini-no-agents-repo)
mkdir -p "$home/.gemini"
printf '%s\n' '{"context": {"fileName": ["GEMINI.md"]}}' >"$home/.gemini/settings.json"
section=$(run_section7 "$home")
assert_line_count "$section" 'warn  gemini: private agents repo not cloned \(~/github/agents\); manual not checked' 1 \
  "warns once when Gemini is installed but ~/github/agents is not cloned"
assert_not_grep "$section" 'FAIL  gemini' \
  "does not blame context.fileName on a fresh Gemini install with no manual to load"

# --- and the same with the settings file Gemini has not written yet ---
home=$(new_home gemini-no-agents-repo-no-settings)
mkdir -p "$home/.gemini"
section=$(run_section7 "$home")
assert_line_count "$section" 'warn  gemini: private agents repo not cloned \(~/github/agents\); manual not checked' 1 \
  "warns once when Gemini is installed with no settings.json at all"
assert_not_grep "$section" 'FAIL  gemini' \
  "does not FAIL on a missing settings.json when no manual is linked"

# --- a missing manual source must not draw a second FAIL about loading it ---
home=$(new_home gemini-no-manual-source-fresh-settings)
plant_wiring "$home"
plant_gemini "$home"
rm "$home/github/agents/GEMINI.md" "$home/.gemini/settings.json"
section=$(run_section7 "$home")
assert_line_count "$section" 'FAIL  gemini' 1 \
  "names only the missing GEMINI.md source, never context.fileName, when nothing is linked"

run_section6() {
  local home="$1" log
  log="$SANDBOX/$(basename "$home").auth.log"
  env -u NVM_DIR HOME="$home" "$REPO_ROOT/files/bin/ic-doctor" >"$log" 2>&1 || true
  awk '/\[6\/7\]/,/\[7\/7\]/' "$log"
}

run_section5() {
  local log
  log="$SANDBOX/$(basename "$1").s5.log"
  env -u NVM_DIR HOME="$1" "$REPO_ROOT/files/bin/ic-doctor" >"$log" 2>&1 || true
  awk '/\[5\/7\]/,/\[6\/7\]/' "$log"
}

# --- the newest sync run's result, not just its existence ---
home=$(new_home sync-result)
synclog="$home/github/.fleet/logs/sync-20270101.log"
mkdir -p "$(dirname "$synclog")"
done_line() { # failed forks
  echo "2027-01-01 08:56:54 ===== done. synced:[ gnhf ] diverged:[ ] skipped:[ ] failed:[ $1] manual:[ firstmate ] ====="
}
start_line() { # dry-run value
  echo "2027-01-01 08:56:40 ===== sync-forks start (dry-run=$1, manifest=$home/github/.fleet/manifest.yaml) ====="
}
{ start_line 0; done_line "axi treehouse "; } >"$synclog"
section=$(run_section5 "$home")
assert_grep "$section" 'FAIL  last sync failed for: axi treehouse \(see .*sync-20270101\.log, then run: syncforks\)' \
  "fails naming the forks the newest sync run failed for"
assert_not_grep "$section" 'ok    last log' \
  "does not also report that run as ok"
{ start_line 1; done_line ""; } >>"$synclog"
section=$(run_section5 "$home")
assert_grep "$section" 'FAIL  last sync failed for: axi treehouse ' \
  "a later dry run does not hide the failed real run"
{ start_line 1; done_line ""; } >"${synclog%20270101.log}20270102.log"
section=$(run_section5 "$home")
assert_grep "$section" 'FAIL  last sync failed for: axi treehouse \(see .*sync-20270101\.log' \
  "a dry run in a newer log does not hide it either"
rm "${synclog%20270101.log}20270102.log"
{ start_line 0; done_line ""; } >>"$synclog"
section=$(run_section5 "$home")
assert_grep "$section" 'ok    last log \(sync-20270101\.log\)' \
  "accepts a later run that failed for nothing"
start_line 0 >>"$synclog"
section=$(run_section5 "$home")
assert_grep "$section" 'warn  last sync is still running or was cut off' \
  "warns when the newest run never logged its end"
{
  start_line 0
  echo "2027-01-01 10:00:05 manifest: 0 sync-eligible entries"
  echo "2027-01-01 10:00:05 ERROR: manifest exists but yielded 0 sync-eligible entries (format drift?)"
} >>"$synclog"
section=$(run_section5 "$home")
assert_grep "$section" 'FAIL  last sync stopped: ERROR: manifest exists but yielded 0 .*fix .*manifest\.yaml, then run: syncforks' \
  "fails when the run stopped on a manifest error"
{
  start_line 0
  echo "2027-01-01 10:01:00 [gnhf] reinstall FAILED (pnpm install && { true; (pnpm run build); })"
  echo "2027-01-01 10:02:00 [axi] reinstall FAILED (pnpm install)"
  echo "2027-01-01 10:02:05 [axi] push to origin FAILED (auth/network?)"
  done_line "gnhf axi axi treehouse "
} >>"$synclog"
section=$(run_section5 "$home")
assert_grep "$section" "FAIL  last sync could not reinstall gnhf .*run: \\(cd $home/github/gnhf && pnpm install && \\{ true; \\(pnpm run build\\); \\}\\) && syncforks\\)" \
  "names the install command for a fork whose reinstall failed"
assert_grep "$section" "FAIL  last sync could not reinstall axi .*run: \\(cd $home/github/axi && pnpm install\\) && syncforks\\)" \
  "names the install command for a fork that also failed its push"
assert_grep "$section" 'FAIL  last sync failed for: axi treehouse \(see .*, then run: syncforks\)' \
  "keeps syncforks for the push failure and the other forks"

# --- user launchd agents (macOS only) ---
plant_agent() { # home, label, program arguments...
  local home="$1" label="$2" arg
  shift 2
  mkdir -p "$home/Library/LaunchAgents"
  {
    printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' '<plist version="1.0"><dict>'
    printf '<key>Label</key><string>%s</string><key>ProgramArguments</key><array>\n' "$label"
    for arg in "$@"; do printf '<string>%s</string>\n' "$arg"; done
    printf '%s\n' '</array></dict></plist>'
  } >"$home/Library/LaunchAgents/$label.plist"
}
plant_launchctl() { # home, launchctl list rows...
  local home="$1"
  shift
  mkdir -p "$home/.local/bin"
  {
    printf '%s\n' '#!/bin/bash' '[ "$1" = list ] || exit 0' 'cat <<ROWS' "PID	Status	Label"
    printf '%s\n' "$@"
    printf '%s\n' 'ROWS'
  } >"$home/.local/bin/launchctl"
  chmod +x "$home/.local/bin/launchctl"
}
if [ "$(uname -s)" = Darwin ]; then
  home=$(new_home launchd-healthy)
  plant_agent "$home" test.good /bin/sh -c "exec /usr/bin/true --log $home/not-created-yet.log"
  plant_agent "$home" test.recovered /usr/bin/true
  plant_agent "$home" test.loggedout /usr/bin/true "--out" "$home/also-not-created"
  plant_agent "$home" test.optionvalues /usr/bin/true serve --out "$home/no-out" -m "$home/no-model"
  plant_agent "$home" test.shelloptions /bin/zsh -lc \
    "test -e $home/optional || exec /usr/bin/true --out $home/no-out -m $home/no-model &gt; $home/no-log 2&gt;&amp;1"
  plant_agent "$home" test.pipe /bin/sh -c "/usr/bin/true | /usr/bin/tee $home/no-log"
  plant_agent "$home" test.scriptoption /bin/bash /usr/bin/true -c "$home/no-config"
  mkdir -p "$home/App Support"
  : >"$home/App Support/run me.sh"
  plant_agent "$home" test.spaces /usr/bin/env python3 "$home/App Support/run me.sh"
  plant_agent "$home" test.quoted /bin/sh -c "exec /bin/sh '$home/App Support/run me.sh'"
  plant_launchctl "$home" "-	0	test.good" "42	1	test.recovered" "-	-15	test.loggedout"
  section=$(run_section5 "$home")
  assert_grep "$section" 'ok    launchd: 9 user agents: no identifiable program, script, or store path is missing, and no failed last run' \
    "accepts a recovered service, a logout SIGTERM, paths with spaces, and option values, redirections, and pipes naming files not created yet"

  home=$(new_home launchd-broken)
  plant_agent "$home" test.gone "$home/bin/gone"
  plant_agent "$home" test.script /bin/bash "$home/gone.sh"
  plant_agent "$home" org.nix-community.home.waiter /bin/sh -c \
    "/bin/wait4path /nix/store &amp;&amp; exec /nix/store/00000000000000000000000000000000-gone/bin/tool serve"
  plant_agent "$home" org.git-scm.git.hourly /nix/store/00000000000000000000000000000000-git/bin/git
  plant_agent "$home" test.exited /usr/bin/true
  plant_agent "$home" test.env /usr/bin/env python3 "$home/App Support/gone script.py" --publish
  plant_agent "$home" test.runjob /usr/bin/true backup "$home/bin/gone-tool" backup
  plant_agent "$home" test.fallback /bin/zsh -c \
    "/usr/bin/true has-session 2&gt;/dev/null || /usr/bin/true new-session -x 200 -y 50 $home/gone-run.sh"
  plant_agent "$home" test.envshell /usr/bin/env bash -c "exec '$home/App Support/gone tool' serve;"
  plant_agent "$home" org.nix-community.home.runner-up /bin/sh -c \
    "/bin/wait4path /nix/store &amp;&amp; exec /bin/sh /usr/bin/true $home/go/bin/runner-up serve"
  plant_agent "$home" org.nix-community.home.sync-forks /bin/sh -c \
    "/bin/wait4path /nix/store &amp;&amp; exec /bin/sh /usr/bin/true $home/files/bin/sync-forks"
  mkdir -p "$home/github/.fleet"
  printf '%s\n' '- name: axi' '  install: "pnpm install"' '- name: runner-up' \
    '  install: "$HOME/github/.fleet/bin/install-runner-up.sh"' >"$home/github/.fleet/manifest.yaml"
  plant_launchctl "$home" "-	0	test.gone" "-	1	test.exited"
  section=$(run_section5 "$home")
  assert_grep "$section" "FAIL  launchd: test\.gone runs a missing path: $home/bin/gone \(reinstall the tool that owns it, or remove .*test\.gone\.plist\)" \
    "fails on an agent whose program is gone"
  assert_grep "$section" "FAIL  launchd: test\.script runs a missing path: $home/gone\.sh" \
    "fails on an agent whose interpreter exists but whose script is gone"
  assert_grep "$section" 'FAIL  launchd: org\.nix-community\.home\.waiter runs a missing path: /nix/store/0+-gone/bin/tool \(run: rebuild\)' \
    "fails on a store path buried in a wait4path wrapper, which would wait forever"
  assert_grep "$section" "FAIL  launchd: test\.env runs a missing path: $home/App Support/gone script\.py \(reinstall" \
    "fails on a script behind env and an interpreter, in a path with spaces"
  assert_grep "$section" "FAIL  launchd: test\.runjob runs a missing path: $home/bin/gone-tool \(reinstall" \
    "fails on a program passed as argument 2 of a job runner"
  assert_grep "$section" "FAIL  launchd: test\.fallback runs a missing path: $home/gone-run\.sh \(reinstall" \
    "fails on a script in the last command of a shell string"
  assert_grep "$section" "FAIL  launchd: test\.envshell runs a missing path: $home/App Support/gone tool \(reinstall" \
    "fails on a quoted program in a shell started through env"
  assert_grep "$section" "FAIL  launchd: org\.nix-community\.home\.runner-up runs a missing path: $home/go/bin/runner-up \(.*syncforks.*run: cd $home/github/runner-up && \\\$HOME/github/\.fleet/bin/install-runner-up\.sh\)" \
    "names the fleet install, not rebuild, for a missing fleet binary in a wrapper"
  assert_grep "$section" "FAIL  launchd: org\.nix-community\.home\.sync-forks runs a missing path: $home/files/bin/sync-forks \(reinstall the tool that owns it\)" \
    "does not suggest rebuild for a missing path outside the store"
  assert_grep "$section" "FAIL  launchd: org\.git-scm\.git\.hourly .* \(run: git -C $REPO_ROOT maintenance stop\)" \
    "names git's own command for its maintenance agents, runnable from any directory"
  assert_grep "$section" 'warn  launchd: test\.exited last exited with status 1' \
    "warns on a stopped agent whose last run failed"
  assert_not_grep "$section" 'ok    launchd: [0-9]+ user agents' \
    "does not report the agents healthy beside a broken one"
fi

# --- agent memory node ---
home=$(new_home memory)
mkdir -p "$home/.local/bin"
for state in true false; do
  printf '%s\n' '#!/bin/bash' 'echo "watchdog_ok: true"' "echo 'ok: $state'" >"$home/.local/bin/memos"
  chmod +x "$home/.local/bin/memos"
  section=$(run_section5 "$home")
  if [ "$state" = true ]; then
    assert_grep "$section" 'ok    agent memory healthy' "accepts a healthy memory node"
  else
    assert_grep "$section" 'warn  agent memory reports a problem \(run: memos doctor\)' \
      "warns when only the overall memory status is false"
  fi
done

# --- C++ lint tools (macOS only) ---
run_section3() {
  local log
  log="$SANDBOX/$(basename "$1").s3.log"
  env -u NVM_DIR HOME="$1" "$REPO_ROOT/files/bin/ic-doctor" >"$log" 2>&1 || true
  awk '/\[3\/7\]/,/\[4\/7\]/' "$log"
}
home=$(new_home llvm-tools)
if [ "$(uname -s)" = Darwin ]; then
  mkdir -p "$home/.local/share/ic/llvm-tools" "$home/keg"
  for t in clang-format clang-tidy run-clang-tidy; do
    printf '#!/bin/sh\nexit 0\n' >"$home/keg/$t"
    chmod +x "$home/keg/$t"
    ln -s "$home/keg/$t" "$home/.local/share/ic/llvm-tools/$t"
  done
  section=$(run_section3 "$home")
  assert_grep "$section" 'ok    C\+\+ lint tools linked' \
    "accepts the C++ lint tools when all three links resolve"
  rm "$home/keg/clang-tidy" "$home/.local/share/ic/llvm-tools/run-clang-tidy"
  section=$(run_section3 "$home")
  assert_grep "$section" 'warn  C\+\+ lint tools missing or dangling in ~/.local/share/ic/llvm-tools: clang-tidy run-clang-tidy \(run: brew install llvm, then rebuild\)' \
    "warns naming a dangling link and a missing one, with the fix"
  assert_not_grep "$section" 'FAIL  C\+\+' \
    "never FAILs over the optional C++ lint tools"
else
  section=$(run_section3 "$home")
  assert_not_grep "$section" 'C\+\+ lint tools' \
    "skips the C++ lint tools check off macOS, where nothing links them"
fi

# --- quota-axi readable: the check must pass ---
home=$(new_home quota-readable)
plant_quota_axi "$home/.local/bin/quota-axi" readable
section=$(run_section6 "$home")
assert_grep "$section" 'ok    quota-axi reads live claude quota' \
  "a quota row with a numeric percentage reads as live claude quota"

# --- quota-axi cannot read the provider: the check must warn, not pass ---
# The attention lines here also start with "  claude," so this is what stops the
# check being satisfied by any line mentioning the provider.
home=$(new_home quota-unreadable)
plant_quota_axi "$home/.local/bin/quota-axi" unreadable
section=$(run_section6 "$home")
assert_grep "$section" 'warn  quota-axi cannot read claude quota' \
  "attention lines alone do not count as a live claude quota read"
assert_not_grep "$section" 'ok    quota-axi reads live claude quota' \
  "an unreadable provider never reports the quota read as ok"

# --- Claude subagents, rules, hook scripts, and manual drift (personal layer) ---
plant_claude_layer() {
  local home="$1"
  local repo="$home/github/agents"
  mkdir -p "$repo/claude/agents" "$repo/claude/rules" "$repo/claude/hooks" "$home/.claude/agents" "$home/.claude/rules"
  printf '%s\n' '# cpp-reviewer' >"$repo/claude/agents/cpp-reviewer.md"
  printf '%s\n' '# cpp rule' >"$repo/claude/rules/cpp.md"
  printf '%s\n' '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"python3 \"$HOME/github/agents/claude/hooks/guard.py\" bash"}]}]}}' >"$repo/claude/settings.json"
  printf '%s\n' '# guard' >"$repo/claude/hooks/guard.py"
  ln -sf "$repo/claude/agents/cpp-reviewer.md" "$home/.claude/agents/cpp-reviewer.md"
  ln -sf "$repo/claude/rules/cpp.md" "$home/.claude/rules/cpp.md"
}

home=$(new_home claude-layer-healthy)
plant_wiring "$home"
plant_claude_layer "$home"
section=$(run_section7 "$home")
assert_grep "$section" 'ok    claude: 1 agents linked from ~/github/agents/claude/agents' \
  "accepts Claude subagents linked from the agents repo"
assert_grep "$section" 'ok    claude: 1 rules linked from ~/github/agents/claude/rules' \
  "accepts Claude rules linked from the agents repo"
assert_grep "$section" 'ok    claude: hook scripts present and python3 available \(guard.py\)' \
  "accepts the guard hook when settings.json runs it and the script exists"
assert_not_grep "$section" 'FAIL  claude' \
  "does not FAIL the healthy Claude layer"

home=$(new_home claude-layer-unlinked)
plant_wiring "$home"
plant_claude_layer "$home"
rm -f "$home/.claude/rules/cpp.md"
section=$(run_section7 "$home")
assert_grep "$section" 'FAIL  claude: rules not linked into ~/.claude/rules: cpp.md \(run: ic-link\)' \
  "fails naming each versioned rule that is not linked"

home=$(new_home claude-layer-real-file)
plant_wiring "$home"
plant_claude_layer "$home"
rm -f "$home/.claude/rules/cpp.md"
printf '%s\n' '# hand-written' >"$home/.claude/rules/cpp.md"
section=$(run_section7 "$home")
assert_grep "$section" 'FAIL  claude: ~/.claude/rules/cpp.md is a real file, not a link \(merge it into ~/github/agents/claude/rules/cpp.md, remove it, then run ic-link\)' \
  "fails naming the merge-and-remove remedy for a hand-written rule file"
assert_not_grep "$section" 'rules not linked' \
  "does not tell ic-link to fix a real file it deliberately leaves alone"
assert_not_grep "$section" 'ok    claude: .* rules linked' \
  "does not also report the rules as linked beside the real-file FAIL"

home=$(new_home claude-layer-dangling)
plant_wiring "$home"
plant_claude_layer "$home"
ln -sf "$home/github/agents/claude/agents/gone.md" "$home/.claude/agents/gone.md"
ln -sf "$SANDBOX/elsewhere.md" "$home/.claude/agents/foreign.md"
section=$(run_section7 "$home")
assert_grep "$section" 'FAIL  claude: dangling ~/.claude/agents links, source gone from ~/github/agents/claude/agents: gone.md' \
  "fails on a dangling subagent link whose agents-repo source is gone"
assert_not_grep "$section" 'foreign\.md' \
  "ignores a dangling link that never pointed into the agents repo"

home=$(new_home claude-guard-missing)
plant_wiring "$home"
plant_claude_layer "$home"
rm -f "$home/github/agents/claude/hooks/guard.py"
section=$(run_section7 "$home")
assert_grep "$section" 'FAIL  claude: settings.json runs claude/hooks/guard.py, which is missing' \
  "fails when settings.json runs a guard hook script that does not exist"

home=$(new_home claude-post-edit-missing)
plant_wiring "$home"
plant_claude_layer "$home"
printf '%s\n' '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"python3 \"$HOME/github/agents/claude/hooks/guard.py\" bash"}]}],"PostToolUse":[{"matcher":"Edit","hooks":[{"type":"command","command":"python3 \"$HOME/github/agents/claude/hooks/post_edit.py\""}]}]}}' >"$home/github/agents/claude/settings.json"
section=$(run_section7 "$home")
assert_grep "$section" 'FAIL  claude: settings.json runs claude/hooks/post_edit.py, which is missing' \
  "fails naming every hook script settings.json runs that does not exist, not just the guard"
assert_not_grep "$section" 'guard.py, which is missing' \
  "does not blame a hook script that is present"
assert_not_grep "$section" 'ok    claude: hook scripts present' \
  "does not report the hooks healthy beside a missing one"
printf '%s\n' '# post_edit' >"$home/github/agents/claude/hooks/post_edit.py"
section=$(run_section7 "$home")
assert_grep "$section" 'ok    claude: hook scripts present and python3 available \(guard.py post_edit.py\)' \
  "names every hook script once all are present"

home=$(new_home manuals-stale)
plant_wiring "$home"
mkdir -p "$home/github/agents/bin"
printf '%s\n' '#!/bin/bash' 'echo "build-manuals: warning: GEMINI.md is 99999 chars, over the 40000 ceiling for gemini" >&2' 'echo "build-manuals: CLAUDE.md is stale or hand-edited (run: bin/build-manuals)" >&2' 'exit 1' >"$home/github/agents/bin/build-manuals"
chmod +x "$home/github/agents/bin/build-manuals"
section=$(run_section7 "$home")
assert_grep "$section" 'FAIL  agents manuals are stale or hand-edited: build-manuals: CLAUDE.md is stale' \
  "fails, quoting build-manuals, when a generated manual is stale"
assert_not_grep "$section" 'FAIL  agents manuals are stale or hand-edited: build-manuals: warning' \
  "quotes the stale-manual line rather than an earlier size-ceiling warning"

home=$(new_home manuals-current)
plant_wiring "$home"
mkdir -p "$home/github/agents/bin"
printf '%s\n' '#!/bin/bash' 'exit 0' >"$home/github/agents/bin/build-manuals"
chmod +x "$home/github/agents/bin/build-manuals"
section=$(run_section7 "$home")
assert_grep "$section" 'ok    agents manuals match their sources' \
  "accepts manuals that build-manuals --check reports current"

echo
if [ "$FAILS" -eq 0 ]; then
  echo "ic_doctor_test: all checks passed"
  exit 0
fi
echo "ic_doctor_test: $FAILS failure(s)"
exit 1
