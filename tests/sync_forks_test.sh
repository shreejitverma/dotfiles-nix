#!/bin/bash
#
# sync_forks_test.sh: end-to-end regression test for files/bin/sync-forks.
#
# Runs the real script against sandboxed $HOME directories containing real git
# repositories wired to local bare "origin" and "upstream" remotes, so every
# fetch, fast-forward, and push is a genuine git operation with observable
# state. Nothing touches the network or the real machine: the script's PATH
# (built by ic_default_path) leads with the sandbox's ~/.local/bin, where stub
# gh / osascript / notify-send executables record their invocations instead of
# calling GitHub or posting notifications. The stubs also read stdin, so a
# regression that drops the deliberate </dev/null redirects inside the
# manifest while-read loop surfaces as later manifest entries being slurped
# and never processed.
#
# Honours DEBUG_KEEP_SANDBOX=1 to leave the scratch directory on disk.
set -uo pipefail

REPO_ROOT="$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && cd .. && pwd)"
SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/sync-forks-test.XXXXXX")"
REMOTES="$SANDBOX/remotes"
mkdir -p "$REMOTES" "$SANDBOX/seed"

cleanup() {
  if [ "${DEBUG_KEEP_SANDBOX:-0}" = "1" ]; then
    echo "DEBUG_KEEP_SANDBOX=1: sandbox left at $SANDBOX"
  else
    rm -rf "$SANDBOX"
  fi
}
trap cleanup EXIT

# Fixture git operations must not read the invoking user's real config
# (a host-level commit.gpgsign or hook path would break commits).
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_NOSYSTEM=1

FAILS=0
ok()   { printf 'ok: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; FAILS=$((FAILS + 1)); }

assert_grep() { # file pattern description
  if grep -q "$2" "$1" 2>/dev/null; then ok "$3"; else fail "$3 (no match for '$2' in $1)"; fi
}
assert_not_grep() { # file pattern description
  if grep -q "$2" "$1" 2>/dev/null; then fail "$3 (unexpected match for '$2' in $1)"; else ok "$3"; fi
}
assert_eq() { # actual expected description
  if [ "$1" = "$2" ]; then ok "$3"; else fail "$3 (got '$1', want '$2')"; fi
}
assert_file() { # file description
  if [ -f "$1" ]; then ok "$2"; else fail "$2 ($1 missing)"; fi
}
assert_no_file() { # file description
  if [ -f "$1" ]; then fail "$2 ($1 exists)"; else ok "$2"; fi
}

gcommit() { # dir message
  git -C "$1" -c user.name='Fixture' -c user.email='fixture@example.com' commit -q -m "$2"
}

# A sandboxed $HOME with the correct global identity and recording stubs ahead
# of everything else on the PATH sync-forks builds for itself.
new_home() { # name -> prints path
  local home="$SANDBOX/home-$1"
  mkdir -p "$home/.local/bin" "$home/github/.fleet" "$home/.config"
  printf '[user]\n\tname = Shreejit Verma\n\temail = shreejitverma@gmail.com\n' >"$home/.gitconfig"
  cat >"$home/.local/bin/gh" <<'EOF'
#!/bin/bash
cat >/dev/null
printf 'gh %s\n' "$*" >>"$HOME/gh-calls.log"
EOF
  cat >"$home/.local/bin/osascript" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$HOME/notifications.log"
EOF
  cp "$home/.local/bin/osascript" "$home/.local/bin/notify-send"
  chmod +x "$home/.local/bin/gh" "$home/.local/bin/osascript" "$home/.local/bin/notify-send"
  printf '%s\n' "$home"
}

# A fork fixture: bare upstream and origin remotes plus a local clone under
# $home/github/<name>, optionally <ahead> local-only commits and <behind>
# upstream-only commits.
make_fork() { # name behind ahead home
  local name="$1" behind="$2" ahead="$3" home="$4"
  local seed="$SANDBOX/seed/$name" up="$REMOTES/$name-up.git" or="$REMOTES/$name-or.git"
  local clone="$home/github/$name" i
  git init -q -b main "$seed"
  echo base >"$seed/f.txt"
  git -C "$seed" add -A && gcommit "$seed" "base"
  git clone -q --bare "$seed" "$up"
  git clone -q --bare "$seed" "$or"
  git clone -q "$or" "$clone"
  git -C "$clone" remote add upstream "$up"
  for ((i = 1; i <= ahead; i++)); do
    echo "local$i" >>"$clone/local.txt"
    git -C "$clone" add -A && gcommit "$clone" "local $i"
  done
  for ((i = 1; i <= behind; i++)); do
    echo "up$i" >>"$seed/up.txt"
    git -C "$seed" add -A && gcommit "$seed" "up $i"
  done
  [ "$behind" -gt 0 ] && git -C "$seed" push -q "$up" main
  return 0
}

run_sync() { # home [args...]
  local home="$1"
  shift
  env -u GIT_CONFIG_GLOBAL -u GIT_AUTHOR_NAME -u GIT_AUTHOR_EMAIL \
    -u GIT_COMMITTER_NAME -u GIT_COMMITTER_EMAIL -u EMAIL \
    HOME="$home" XDG_CONFIG_HOME="$home/.config" USER="${USER:-tester}" \
    GIT_CONFIG_NOSYSTEM=1 \
    bash "$REPO_ROOT/files/bin/sync-forks" "$@"
}

sha() { git -C "$1" rev-parse "${2:-main}"; }

TODAY="$(date +%Y%m%d)"

# =============================================================================
# Scenario group A: the main manifest-driven run.
# alpha-behind      2 behind, install command   -> ff, push, reinstall, synced
# bravo-uptodate    up to date, local identity override, install command
#                                               -> override stripped, no install
# charlie-diverged  1 ahead + 1 behind          -> DIVERGED, untouched
# delta-dirty       1 behind, dirty tree        -> skipped
# echo-branch       1 behind, on feature branch -> skipped
# foxtrot-nosync    sync: false, 1 behind       -> reported, branch and origin untouched
# golf-missing      in manifest, not cloned     -> skipped
# mike-ahead        2 ahead, 0 behind           -> reported, never published
# Expected notification: exactly one, "diverged" (no failures).
# =============================================================================
echo "== scenario A: manifest-driven sync run =="
HOME_A="$(new_home a)"
make_fork alpha-behind 2 0 "$HOME_A"
make_fork bravo-uptodate 0 0 "$HOME_A"
git -C "$HOME_A/github/bravo-uptodate" config user.email stale@university.edu
git -C "$HOME_A/github/bravo-uptodate" config user.name "Stale Name"
make_fork charlie-diverged 1 1 "$HOME_A"
make_fork delta-dirty 1 0 "$HOME_A"
echo dirty >>"$HOME_A/github/delta-dirty/f.txt"
make_fork echo-branch 1 0 "$HOME_A"
git -C "$HOME_A/github/echo-branch" checkout -q -b feature
make_fork foxtrot-nosync 1 0 "$HOME_A"
make_fork mike-ahead 0 2 "$HOME_A"

cat >"$HOME_A/github/.fleet/manifest.yaml" <<EOF
fleet:
  root: ~/github
repos:
- name: alpha-behind
  default_branch: main
  sync: true
  install: "cat >/dev/null && touch \$HOME/alpha-installed"
- name: bravo-uptodate
  sync: true
  install: "touch \$HOME/bravo-installed"
- name: charlie-diverged
  sync: true
- name: delta-dirty
  sync: true
- name: echo-branch
  sync: true
- name: foxtrot-nosync
  sync: false
- name: golf-missing
  sync: true
- name: mike-ahead
  sync: true
EOF

# Log rotation fixtures: a 40-day-old daily log must be deleted, a fresh one kept.
mkdir -p "$HOME_A/github/.fleet/logs"
touch "$HOME_A/github/.fleet/logs/sync-20200101.log"
touch -t 202001010000 "$HOME_A/github/.fleet/logs/sync-20200101.log"
touch "$HOME_A/github/.fleet/logs/sync-fresh.log"

CHARLIE_BEFORE="$(sha "$HOME_A/github/charlie-diverged")"
CHARLIE_ORIGIN_BEFORE="$(sha "$REMOTES/charlie-diverged-or.git")"
DELTA_BEFORE="$(sha "$HOME_A/github/delta-dirty")"
FOX_BEFORE="$(sha "$HOME_A/github/foxtrot-nosync")"
FOX_ORIGIN_BEFORE="$(sha "$REMOTES/foxtrot-nosync-or.git")"
MIKE_BEFORE="$(sha "$HOME_A/github/mike-ahead")"
MIKE_ORIGIN_BEFORE="$(sha "$REMOTES/mike-ahead-or.git")"

run_sync "$HOME_A" >"$SANDBOX/run-a.out" 2>&1
assert_eq "$?" 0 "A: sync-forks exits 0"

LOG_A="$HOME_A/github/.fleet/logs/sync-$TODAY.log"
assert_file "$LOG_A" "A: daily log created under ~/github/.fleet/logs"
assert_no_file "$HOME_A/github/.fleet/logs/sync-20200101.log" "A: 40-day-old log rotated away"
assert_file "$HOME_A/github/.fleet/logs/sync-fresh.log" "A: recent log kept by rotation"

# alpha: fast-forwarded to upstream, pushed to the fork, reinstalled.
ALPHA_UP="$(sha "$REMOTES/alpha-behind-up.git")"
assert_eq "$(sha "$HOME_A/github/alpha-behind")" "$ALPHA_UP" "A: alpha local main fast-forwarded to upstream head"
assert_eq "$(sha "$REMOTES/alpha-behind-or.git")" "$ALPHA_UP" "A: alpha fork origin pushed to upstream head"
assert_grep "$LOG_A" '\[alpha-behind\] fast-forwarded 2 commit' "A: alpha logged as fast-forwarded"
assert_file "$HOME_A/alpha-installed" "A: alpha install command re-ran after update"
assert_grep "$LOG_A" '\[alpha-behind\] reinstalled' "A: alpha reinstall logged"

# bravo: up to date -> install must NOT run; local identity override stripped.
assert_no_file "$HOME_A/bravo-installed" "A: bravo install NOT run without an update"
assert_grep "$LOG_A" '\[bravo-uptodate\] already up to date' "A: bravo already up to date"
assert_grep "$LOG_A" '\[bravo-uptodate\] removing local user.email override (stale@university.edu)' "A: bravo stale local user.email logged"
if git -C "$HOME_A/github/bravo-uptodate" config --local user.email >/dev/null 2>&1; then
  fail "A: bravo local user.email override removed"
else
  ok "A: bravo local user.email override removed"
fi
if git -C "$HOME_A/github/bravo-uptodate" config --local user.name >/dev/null 2>&1; then
  fail "A: bravo local user.name override removed"
else
  ok "A: bravo local user.name override removed"
fi

# charlie: diverged -> reported and left completely untouched.
assert_grep "$LOG_A" '\[charlie-diverged\] DIVERGED: 1 local, 1 upstream' "A: charlie reported DIVERGED"
assert_eq "$(sha "$HOME_A/github/charlie-diverged")" "$CHARLIE_BEFORE" "A: charlie local branch untouched"
assert_eq "$(sha "$REMOTES/charlie-diverged-or.git")" "$CHARLIE_ORIGIN_BEFORE" "A: charlie fork origin untouched"

# delta and echo: skipped, unmodified.
assert_grep "$LOG_A" '\[delta-dirty\] working tree dirty -> skipped' "A: delta dirty tree skipped"
assert_eq "$(sha "$HOME_A/github/delta-dirty")" "$DELTA_BEFORE" "A: delta branch untouched"
assert_grep "$LOG_A" "\\[echo-branch\\] on 'feature', not default 'main' -> skipped" "A: echo on feature branch skipped"
assert_eq "$(git -C "$HOME_A/github/echo-branch" symbolic-ref --short HEAD)" feature "A: echo still on feature branch"

# foxtrot (sync: false): measured and left untouched. golf: not cloned, skipped.
assert_grep "$LOG_A" '\[foxtrot-nosync\] manual-sync: behind=1 ahead=0' "A: sync:false repo reports how far behind it is"
assert_eq "$(sha "$HOME_A/github/foxtrot-nosync")" "$FOX_BEFORE" "A: sync:false local branch untouched"
assert_eq "$(sha "$REMOTES/foxtrot-nosync-or.git")" "$FOX_ORIGIN_BEFORE" "A: sync:false fork origin untouched"
assert_not_grep "$HOME_A/gh-calls.log" 'foxtrot-nosync' "A: gh repo sync NOT called for a sync:false repo"
assert_grep "$LOG_A" 'manual:\[ foxtrot-nosync \]' "A: summary names the behind sync:false repo"
assert_grep "$LOG_A" '\[golf-missing\] not cloned, skip' "A: uncloned repo skipped"

# mike: ahead-only -> reported, never auto-published to the fork origin.
assert_grep "$LOG_A" '\[mike-ahead\] ahead-only: 2 unpushed local commit(s), not publishing' "A: ahead-only fork reported"
assert_eq "$(sha "$HOME_A/github/mike-ahead")" "$MIKE_BEFORE" "A: ahead-only local branch untouched"
assert_eq "$(sha "$REMOTES/mike-ahead-or.git")" "$MIKE_ORIGIN_BEFORE" "A: ahead-only fork origin NOT pushed"

# Parsed sync-eligible entry count is logged.
assert_grep "$LOG_A" 'manifest: 7 sync-eligible entries' "A: parsed manifest entry count logged"

# gh repo sync: pinned to the branch, only for forks with no local-only commits.
assert_grep "$HOME_A/gh-calls.log" '^gh repo sync shreejitverma/alpha-behind -b main$' "A: gh repo sync called for alpha"
assert_grep "$HOME_A/gh-calls.log" '^gh repo sync shreejitverma/bravo-uptodate -b main$' "A: gh repo sync called for bravo"
assert_not_grep "$HOME_A/gh-calls.log" 'charlie-diverged' "A: gh repo sync NOT called for diverged fork"
assert_not_grep "$HOME_A/gh-calls.log" 'mike-ahead' "A: gh repo sync NOT called for ahead-only fork"

# Summary and notification: diverged only -> one "diverged forks" notification.
assert_grep "$LOG_A" 'synced:\[ alpha-behind bravo-uptodate \]' "A: summary lists synced repos"
assert_grep "$LOG_A" 'skipped:\[ delta-dirty echo-branch golf-missing mike-ahead \]' "A: summary counts ahead-only fork as skipped"
assert_grep "$LOG_A" 'failed:\[ \]' "A: summary shows no failures"
assert_eq "$(wc -l <"$HOME_A/notifications.log" | tr -d ' ')" 1 "A: exactly one notification"
assert_grep "$HOME_A/notifications.log" 'sync-forks: diverged forks' "A: diverged notification fired"
assert_grep "$HOME_A/notifications.log" 'charlie-diverged' "A: diverged notification names the fork"

# =============================================================================
# Scenario group B: failures escalate over divergence.
# hotel-noupstream  cloned without an upstream remote -> failed, not "up to date"
# india-diverged    diverged                          -> reported
# Expected notification: "failures" (failure outranks divergence).
# =============================================================================
echo "== scenario B: failure escalation =="
HOME_B="$(new_home b)"
make_fork hotel-noupstream 0 0 "$HOME_B"
git -C "$HOME_B/github/hotel-noupstream" remote remove upstream
make_fork india-diverged 1 1 "$HOME_B"
cat >"$HOME_B/github/.fleet/manifest.yaml" <<EOF
- name: hotel-noupstream
  sync: true
- name: india-diverged
  sync: true
EOF

run_sync "$HOME_B" >"$SANDBOX/run-b.out" 2>&1
assert_eq "$?" 0 "B: sync-forks exits 0"
LOG_B="$HOME_B/github/.fleet/logs/sync-$TODAY.log"
assert_grep "$LOG_B" '\[hotel-noupstream\] no upstream/main after fetch' "B: missing upstream remote is a failure, not up-to-date"
assert_grep "$LOG_B" '\[india-diverged\] DIVERGED' "B: diverged fork still reported"
assert_eq "$(wc -l <"$HOME_B/notifications.log" | tr -d ' ')" 1 "B: exactly one notification"
assert_grep "$HOME_B/notifications.log" 'sync-forks: failures' "B: failure notification outranks diverged"
assert_grep "$HOME_B/notifications.log" 'hotel-noupstream' "B: failure notification names the repo"

# =============================================================================
# Scenario group C: host without a fleet manifest -> logs and exits 0 quietly.
# =============================================================================
echo "== scenario C: no manifest =="
HOME_C="$(new_home c)"
rm -rf "$HOME_C/github/.fleet"
run_sync "$HOME_C" >"$SANDBOX/run-c.out" 2>&1
assert_eq "$?" 0 "C: exits 0 without a manifest"
assert_grep "$SANDBOX/run-c.out" 'no fleet manifest at .* nothing to sync' "C: says nothing to sync"
assert_no_file "$HOME_C/notifications.log" "C: no notification without a manifest"

# =============================================================================
# Scenario group D: --dry-run reports drift, mutates nothing, never notifies.
# A local identity override that a real run would strip must not fail the repo:
# the dry run evaluates identity as if the override were already removed.
# =============================================================================
echo "== scenario D: dry run =="
HOME_D="$(new_home d)"
make_fork juliet-behind 2 0 "$HOME_D"
git -C "$HOME_D/github/juliet-behind" config user.email stale@university.edu
cat >"$HOME_D/github/.fleet/manifest.yaml" <<EOF
- name: juliet-behind
  sync: true
  install: "touch \$HOME/juliet-installed"
EOF
JULIET_BEFORE="$(sha "$HOME_D/github/juliet-behind")"
JULIET_ORIGIN_BEFORE="$(sha "$REMOTES/juliet-behind-or.git")"

run_sync "$HOME_D" --dry-run >"$SANDBOX/run-d.out" 2>&1
assert_eq "$?" 0 "D: dry run exits 0"
LOG_D="$HOME_D/github/.fleet/logs/sync-$TODAY.log"
assert_grep "$LOG_D" '\[juliet-behind\] removing local user.email override (stale@university.edu)' "D: dry run reports the local override"
assert_not_grep "$LOG_D" '\[juliet-behind\] ERROR: author identity' "D: dry run evaluates identity as if the override were stripped"
assert_eq "$(git -C "$HOME_D/github/juliet-behind" config --local user.email)" "stale@university.edu" "D: dry run leaves the local override in place"
assert_grep "$LOG_D" '\[juliet-behind\] behind=2 ahead=0' "D: dry run reports drift"
assert_eq "$(sha "$HOME_D/github/juliet-behind")" "$JULIET_BEFORE" "D: dry run leaves local branch untouched"
assert_eq "$(sha "$REMOTES/juliet-behind-or.git")" "$JULIET_ORIGIN_BEFORE" "D: dry run leaves fork origin untouched"
assert_no_file "$HOME_D/juliet-installed" "D: dry run does not reinstall"
assert_no_file "$HOME_D/gh-calls.log" "D: dry run never calls gh"
assert_no_file "$HOME_D/notifications.log" "D: dry run never notifies"

# =============================================================================
# Scenario group E: a stray global identity (stale email) fails the repo
# instead of syncing with the wrong author, and fires the failure notification.
# =============================================================================
echo "== scenario E: wrong resolved identity =="
HOME_E="$(new_home e)"
printf '[user]\n\tname = Old Student\n\temail = stale@university.edu\n' >"$HOME_E/.gitconfig"
make_fork kilo-behind 1 0 "$HOME_E"
cat >"$HOME_E/github/.fleet/manifest.yaml" <<EOF
- name: kilo-behind
  sync: true
EOF
KILO_BEFORE="$(sha "$HOME_E/github/kilo-behind")"
KILO_ORIGIN_BEFORE="$(sha "$REMOTES/kilo-behind-or.git")"

run_sync "$HOME_E" >"$SANDBOX/run-e.out" 2>&1
assert_eq "$?" 0 "E: exits 0 (per-repo failure is non-fatal)"
LOG_E="$HOME_E/github/.fleet/logs/sync-$TODAY.log"
assert_grep "$LOG_E" '\[kilo-behind\] ERROR: author identity does not resolve to shreejitverma@gmail.com' "E: wrong identity fails the repo"
assert_eq "$(sha "$HOME_E/github/kilo-behind")" "$KILO_BEFORE" "E: repo left untouched on identity failure"
assert_eq "$(sha "$REMOTES/kilo-behind-or.git")" "$KILO_ORIGIN_BEFORE" "E: fork origin untouched on identity failure"
assert_grep "$HOME_E/notifications.log" 'sync-forks: failures' "E: failure notification fired"

# =============================================================================
# Scenario group G: manifest format drift (indented list items) parses to zero
# sync-eligible entries -> hard failure with a notification, not a silent
# all-clear that would let the fleet stop syncing unnoticed.
# =============================================================================
echo "== scenario G: manifest format drift =="
HOME_G="$(new_home g)"
cat >"$HOME_G/github/.fleet/manifest.yaml" <<EOF
repos:
  - name: lima-indented
    sync: true
EOF
run_sync "$HOME_G" >"$SANDBOX/run-g.out" 2>&1
assert_eq "$?" 1 "G: zero parsed entries exits non-zero"
LOG_G="$HOME_G/github/.fleet/logs/sync-$TODAY.log"
assert_grep "$LOG_G" 'manifest: 0 sync-eligible entries' "G: zero entry count logged"
assert_grep "$LOG_G" 'ERROR: manifest exists but yielded 0 sync-eligible entries' "G: format drift logged as an error"
assert_grep "$HOME_G/notifications.log" 'sync-forks: manifest parse failure' "G: parse failure notification fired"

# =============================================================================
# Scenario group H: transient fetch failures are retried once after a pause.
# november-flaky  1 behind, first fetch fails  -> retried, synced, no failure
# oscar-down      1 behind, every fetch fails  -> failed after exactly 2 attempts
# A PATH-leading git wrapper in this home fails `git fetch` while the repo's
# countdown file is positive, then delegates to the real git; the stub sleep
# records the requested pause and returns immediately so the retry is instant.
# Expected notification: one "failures", naming oscar-down only.
# =============================================================================
echo "== scenario H: fetch retry =="
HOME_H="$(new_home h)"
make_fork november-flaky 1 0 "$HOME_H"
make_fork oscar-down 1 0 "$HOME_H"
REAL_GIT="$(command -v git)"
mkdir -p "$HOME_H/fetch-fails"
echo 1 >"$HOME_H/fetch-fails/november-flaky"
echo 99 >"$HOME_H/fetch-fails/oscar-down"
cat >"$HOME_H/.local/bin/git" <<EOF
#!/bin/bash
if [ "\$1" = fetch ]; then
  cf="\$HOME/fetch-fails/\$(basename "\$PWD")"
  if [ -f "\$cf" ] && [ "\$(cat "\$cf")" -gt 0 ]; then
    n="\$(cat "\$cf")"
    echo "\$((n - 1))" >"\$cf"
    echo "simulated transient fetch failure" >&2
    exit 128
  fi
fi
exec "$REAL_GIT" "\$@"
EOF
cat >"$HOME_H/.local/bin/sleep" <<'EOF'
#!/bin/bash
printf 'sleep %s\n' "$*" >>"$HOME/sleep-calls.log"
EOF
chmod +x "$HOME_H/.local/bin/git" "$HOME_H/.local/bin/sleep"
cat >"$HOME_H/github/.fleet/manifest.yaml" <<EOF
- name: november-flaky
  sync: true
- name: oscar-down
  sync: true
EOF
OSCAR_BEFORE="$(sha "$HOME_H/github/oscar-down")"

run_sync "$HOME_H" >"$SANDBOX/run-h.out" 2>&1
assert_eq "$?" 0 "H: sync-forks exits 0"
LOG_H="$HOME_H/github/.fleet/logs/sync-$TODAY.log"
assert_grep "$LOG_H" '\[november-flaky\] fetch failed, retrying in 30s' "H: transient failure logs the retry"
assert_grep "$LOG_H" '\[november-flaky\] fast-forwarded 1 commit' "H: flaky repo fast-forwarded after the retry"
assert_eq "$(sha "$HOME_H/github/november-flaky")" "$(sha "$REMOTES/november-flaky-up.git")" "H: flaky repo local main at upstream head"
assert_eq "$(sha "$REMOTES/november-flaky-or.git")" "$(sha "$REMOTES/november-flaky-up.git")" "H: flaky repo fork origin pushed"
assert_grep "$HOME_H/sleep-calls.log" '^sleep 30$' "H: retry pauses via sleep 30"
assert_eq "$(wc -l <"$HOME_H/sleep-calls.log" | tr -d ' ')" 2 "H: exactly one pause per failing repo"
assert_grep "$LOG_H" '\[oscar-down\] fetch failed twice' "H: persistent failure logged after the retry"
assert_eq "$(cat "$HOME_H/fetch-fails/oscar-down")" 97 "H: persistent failure got exactly two fetch attempts"
assert_eq "$(sha "$HOME_H/github/oscar-down")" "$OSCAR_BEFORE" "H: persistently failing repo left untouched"
assert_grep "$LOG_H" 'synced:\[ november-flaky \]' "H: recovered repo counted as synced"
assert_grep "$LOG_H" 'failed:\[ oscar-down \]' "H: persistent failure counted as failed"
assert_eq "$(wc -l <"$HOME_H/notifications.log" | tr -d ' ')" 1 "H: exactly one notification"
assert_grep "$HOME_H/notifications.log" 'sync-forks: failures' "H: failure notification fired"
assert_grep "$HOME_H/notifications.log" 'oscar-down' "H: failure notification names the persistent repo"
assert_not_grep "$HOME_H/notifications.log" 'november-flaky' "H: recovered repo not reported as failed"

# =============================================================================
# Scenario group M: a sync:false fork that is behind is the notification when
# nothing else failed. The local branch and the fork remote stay put, and
# gh repo sync is not called. An ahead count does not suppress the report.
# =============================================================================
echo "== scenario M: sync:false behind notifies =="
HOME_M="$(new_home m)"
make_fork papa-manual 3 1 "$HOME_M"
PAPA_BEFORE="$(sha "$HOME_M/github/papa-manual")"
PAPA_ORIGIN_BEFORE="$(sha "$REMOTES/papa-manual-or.git")"
cat >"$HOME_M/github/.fleet/manifest.yaml" <<EOF
- name: papa-manual
  sync: false
EOF
run_sync "$HOME_M" >"$SANDBOX/run-m.out" 2>&1
assert_eq "$?" 0 "M: sync-forks exits 0"
LOG_M="$HOME_M/github/.fleet/logs/sync-$TODAY.log"
assert_grep "$LOG_M" '\[papa-manual\] manual-sync: behind=3 ahead=1' "M: behind and ahead both reported"
assert_eq "$(sha "$HOME_M/github/papa-manual")" "$PAPA_BEFORE" "M: local branch untouched"
assert_eq "$(sha "$REMOTES/papa-manual-or.git")" "$PAPA_ORIGIN_BEFORE" "M: fork origin untouched"
assert_not_grep "$HOME_M/gh-calls.log" 'papa-manual' "M: gh repo sync not called"
assert_eq "$(wc -l <"$HOME_M/notifications.log" | tr -d ' ')" 1 "M: exactly one notification"
assert_grep "$HOME_M/notifications.log" 'sync-forks: manual upstream sync' "M: manual notification fired"
assert_grep "$HOME_M/notifications.log" 'papa-manual' "M: notification names the fork"

# =============================================================================
# Scenario group N: a sync:false fork that cannot be measured fails rather than
# reading as behind or as up to date.
# quebec-noupstream  sync: false, no upstream remote          -> failed
# romeo-nobranch     sync: false, 2 behind, local main renamed -> failed
# sierra-behind      sync: false, 1 behind                    -> manual
# tango-nokey        no sync: key, 1 behind                   -> never mentioned
# Expected notification: exactly one, "failures", naming quebec and romeo.
# =============================================================================
echo "== scenario N: unmeasurable sync:false fork fails =="
HOME_N="$(new_home n)"
make_fork quebec-noupstream 1 0 "$HOME_N"
git -C "$HOME_N/github/quebec-noupstream" remote remove upstream
make_fork romeo-nobranch 2 0 "$HOME_N"
git -C "$HOME_N/github/romeo-nobranch" branch -m main work
make_fork sierra-behind 1 0 "$HOME_N"
make_fork tango-nokey 1 0 "$HOME_N"
cat >"$HOME_N/github/.fleet/manifest.yaml" <<EOF
- name: quebec-noupstream
  sync: false
- name: romeo-nobranch
  sync: false
- name: sierra-behind
  sync: false
- name: tango-nokey
EOF
run_sync "$HOME_N" >"$SANDBOX/run-n.out" 2>&1
assert_eq "$?" 0 "N: sync-forks exits 0"
LOG_N="$HOME_N/github/.fleet/logs/sync-$TODAY.log"
assert_grep "$LOG_N" '\[quebec-noupstream\] manual-sync: no upstream remote -> failed' "N: missing upstream remote fails"
assert_grep "$LOG_N" '\[romeo-nobranch\] manual-sync: no local main' "N: missing local branch fails"
assert_not_grep "$LOG_N" '\[romeo-nobranch\] manual-sync: behind=' "N: missing local branch not read as 0/0"
assert_grep "$LOG_N" 'failed:\[ quebec-noupstream romeo-nobranch \]' "N: summary lists both as failed"
assert_grep "$LOG_N" 'manual:\[ sierra-behind \]' "N: only the measured behind fork is manual"
assert_not_grep "$LOG_N" 'tango-nokey' "N: entry with no sync: key is ignored"
assert_eq "$(wc -l <"$HOME_N/notifications.log" | tr -d ' ')" 1 "N: exactly one notification"
assert_grep "$HOME_N/notifications.log" 'sync-forks: failures' "N: failure notification outranks manual"
assert_grep "$HOME_N/notifications.log" 'romeo-nobranch' "N: failure notification names the unmeasured fork"

# =============================================================================
# Scenario group O: is_fork: false entries are the owner's own repos. They
# have no parent, so they are pulled from their own origin: fast-forwarded and
# reinstalled, never pushed and never sent to gh repo sync. A sync:false own
# repo is passed over, not failed for lacking an upstream remote.
# uniform-own       own, 2 behind origin, install -> ff from origin, reinstalled
# victor-ownahead   own, 1 unpushed local commit  -> ahead-only, origin untouched
# whiskey-ownoff    own, sync: false              -> passed over, not failed
# Expected notification: none.
# =============================================================================
echo "== scenario O: own repos pull from origin =="
HOME_O="$(new_home o)"
make_own() { # name behind ahead home
  local name="$1" behind="$2" ahead="$3" home="$4"
  local seed="$SANDBOX/seed/$name" or="$REMOTES/$name-or.git" clone="$home/github/$name" i
  git init -q -b main "$seed"
  echo base >"$seed/f.txt"
  git -C "$seed" add -A && gcommit "$seed" "base"
  git clone -q --bare "$seed" "$or"
  git clone -q "$or" "$clone"
  for ((i = 1; i <= ahead; i++)); do
    echo "local$i" >>"$clone/local.txt"
    git -C "$clone" add -A && gcommit "$clone" "local $i"
  done
  for ((i = 1; i <= behind; i++)); do
    echo "or$i" >>"$seed/or.txt"
    git -C "$seed" add -A && gcommit "$seed" "origin $i"
  done
  [ "$behind" -gt 0 ] && git -C "$seed" push -q "$or" main
  return 0
}
make_own uniform-own 2 0 "$HOME_O"
make_own victor-ownahead 0 1 "$HOME_O"
make_own whiskey-ownoff 1 0 "$HOME_O"
cat >"$HOME_O/github/.fleet/manifest.yaml" <<EOF
- name: uniform-own
  is_fork: false
  sync: true
  install: "cat >/dev/null && touch \$HOME/uniform-installed"
- name: victor-ownahead
  is_fork: false
  sync: true
- name: whiskey-ownoff
  is_fork: false
  sync: false
EOF
UNIFORM_BEFORE="$(sha "$HOME_O/github/uniform-own")"
VICTOR_BEFORE="$(sha "$HOME_O/github/victor-ownahead")"
VICTOR_ORIGIN_BEFORE="$(sha "$REMOTES/victor-ownahead-or.git")"
WHISKEY_BEFORE="$(sha "$HOME_O/github/whiskey-ownoff")"

run_sync "$HOME_O" --dry-run >"$SANDBOX/run-o-dry.out" 2>&1
assert_eq "$?" 0 "O: dry run exits 0"
LOG_O="$HOME_O/github/.fleet/logs/sync-$TODAY.log"
assert_grep "$LOG_O" '\[uniform-own\] behind=2 ahead=0 vs origin/main' "O: dry run measures an own repo against origin"
assert_eq "$(sha "$HOME_O/github/uniform-own")" "$UNIFORM_BEFORE" "O: dry run leaves the own repo unmoved"
rm -f "$LOG_O"

run_sync "$HOME_O" >"$SANDBOX/run-o.out" 2>&1
assert_eq "$?" 0 "O: sync-forks exits 0"
assert_grep "$LOG_O" '\[uniform-own\] fast-forwarded 2 commit' "O: behind own repo fast-forwarded"
assert_eq "$(sha "$HOME_O/github/uniform-own")" "$(sha "$REMOTES/uniform-own-or.git")" "O: own repo local main at origin head"
assert_file "$HOME_O/uniform-installed" "O: own repo reinstalled after the fast-forward"
assert_not_grep "$LOG_O" 'no upstream/' "O: own repos not failed for lacking an upstream remote"
assert_grep "$LOG_O" '\[victor-ownahead\] ahead-only: 1 unpushed' "O: unpushed own commit reported"
assert_eq "$(sha "$HOME_O/github/victor-ownahead")" "$VICTOR_BEFORE" "O: ahead own repo local branch untouched"
assert_eq "$(sha "$REMOTES/victor-ownahead-or.git")" "$VICTOR_ORIGIN_BEFORE" "O: ahead own repo never published"
assert_grep "$LOG_O" '\[whiskey-ownoff\] manual-sync: own repo, not a fork' "O: sync:false own repo passed over"
assert_eq "$(sha "$HOME_O/github/whiskey-ownoff")" "$WHISKEY_BEFORE" "O: sync:false own repo untouched"
assert_not_grep "$HOME_O/gh-calls.log" 'repo sync' "O: gh repo sync never called for own repos"
assert_grep "$LOG_O" 'synced:\[ uniform-own \]' "O: pulled own repo counted as synced"
assert_grep "$LOG_O" 'failed:\[ \]' "O: no failures"
assert_no_file "$HOME_O/notifications.log" "O: no notification"

# =============================================================================
# Scenario group P: push_remote. A clone whose origin is the parent on purpose
# (no-mistakes opens pull requests against origin) publishes its fast-forward
# to the remote push_remote names. The parent rejects every push, as a parent
# the owner cannot write to does, so a push to origin would fail the repo.
# xray-contrib     origin = parent (rejects pushes), fork remote, 2 behind
#                  push_remote: fork       -> ff, pushed to the fork, synced
# yankee-noremote  push_remote: fork, no such remote, 1 behind
#                                          -> failed before anything moves
# Expected notification: one "failures", naming yankee only.
# =============================================================================
echo "== scenario P: push_remote =="
HOME_P="$(new_home p)"
make_fork xray-contrib 2 0 "$HOME_P"
make_fork yankee-noremote 1 0 "$HOME_P"
git -C "$HOME_P/github/xray-contrib" remote rename origin fork
git -C "$HOME_P/github/xray-contrib" remote add origin "$REMOTES/xray-contrib-up.git"
printf '#!/bin/sh\necho "parent: push refused" >&2\nexit 1\n' >"$REMOTES/xray-contrib-up.git/hooks/pre-receive"
chmod +x "$REMOTES/xray-contrib-up.git/hooks/pre-receive"
cat >"$HOME_P/github/.fleet/manifest.yaml" <<EOF
- name: xray-contrib
  push_remote: fork
  sync: true
- name: yankee-noremote
  push_remote: fork
  sync: true
EOF
XRAY_UP_BEFORE="$(sha "$REMOTES/xray-contrib-up.git")"
YANKEE_BEFORE="$(sha "$HOME_P/github/yankee-noremote")"
run_sync "$HOME_P" >"$SANDBOX/run-p.out" 2>&1
assert_eq "$?" 0 "P: sync-forks exits 0"
LOG_P="$HOME_P/github/.fleet/logs/sync-$TODAY.log"
assert_grep "$LOG_P" '\[xray-contrib\] fast-forwarded 2 commit' "P: contrib clone fast-forwarded"
assert_eq "$(sha "$REMOTES/xray-contrib-or.git")" "$(sha "$REMOTES/xray-contrib-up.git")" "P: fast-forward published to the fork remote"
assert_eq "$(sha "$REMOTES/xray-contrib-up.git")" "$XRAY_UP_BEFORE" "P: the parent behind origin is never pushed to"
assert_not_grep "$LOG_P" '\[xray-contrib\] push to' "P: no failed push for the contrib clone"
assert_grep "$LOG_P" "\[yankee-noremote\] no 'fork' remote to push the fork to" "P: a missing push remote is named"
assert_eq "$(sha "$HOME_P/github/yankee-noremote")" "$YANKEE_BEFORE" "P: a missing push remote fails the repo before it moves"
assert_grep "$LOG_P" 'synced:\[ xray-contrib \]' "P: contrib clone counted as synced"
assert_grep "$LOG_P" 'failed:\[ yankee-noremote \]' "P: missing push remote counted as failed"
assert_eq "$(wc -l <"$HOME_P/notifications.log" | tr -d ' ')" 1 "P: exactly one notification"
assert_not_grep "$HOME_P/notifications.log" 'xray-contrib' "P: contrib clone not reported as failed"

# =============================================================================
# Scenario group F: ic-workflow.zsh sources the generated fleet aliases.
# =============================================================================
echo "== scenario F: fleet aliases hook =="
if command -v zsh >/dev/null 2>&1; then
  HOME_F="$(new_home f)"
  cat >"$HOME_F/github/.fleet/aliases.zsh" <<'EOF'
fleet-status() { echo fleet-status-ok; }
EOF
  OUT_F="$(env HOME="$HOME_F" zsh -fc "source '$REPO_ROOT/files/zsh/ic-workflow.zsh' >/dev/null 2>&1; fleet-status" 2>&1)"
  assert_eq "$OUT_F" "fleet-status-ok" "F: fleet-status from generated aliases.zsh available after sourcing ic-workflow.zsh"
  rm -f "$HOME_F/github/.fleet/aliases.zsh"
  if env HOME="$HOME_F" zsh -fc "source '$REPO_ROOT/files/zsh/ic-workflow.zsh' >/dev/null 2>&1"; then
    ok "F: ic-workflow.zsh still sources cleanly without aliases.zsh"
  else
    fail "F: ic-workflow.zsh failed to source without aliases.zsh"
  fi
else
  echo "skip: zsh not available, fleet aliases hook not tested"
fi

echo
if [ "$FAILS" -eq 0 ]; then
  echo "sync_forks_test: ALL PASS"
else
  echo "sync_forks_test: $FAILS FAILURE(S)"
  exit 1
fi
