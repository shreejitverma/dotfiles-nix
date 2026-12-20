#!/bin/bash
#
# ic_typesafe_wrapper_test.sh: regression test for the macOS `claude` and
# `grok` wrappers in files/zsh/ic-workflow.zsh.
#
# Each wrapper reads the TypeSafe key from the login Keychain and hands it to
# that one command as TYPESAFE_API_KEY. Claude Code replays the user's shell
# functions into its own shells from a snapshot that keeps the wrappers but
# drops functions whose names start with a single underscore, so a wrapper that
# delegated to a shared `_helper` failed there with "command not found". The
# contract tested here is the one that survives any such snapshot: each wrapper,
# replayed on its own with `typeset -f` into a fresh zsh, still
#   - passes the Keychain key to its own command, and only to that command
#   - runs the command without the variable when the Keychain has no key
#   - passes every argument through unchanged
#
# `security`, `claude`, and `grok` are stubs on PATH, so the suite needs no
# Keychain item and no real agent CLI. It runs only where the wrappers are
# defined (macOS). Honours DEBUG_KEEP_SANDBOX=1.
#
# Run: bash tests/ic_typesafe_wrapper_test.sh
set -uo pipefail

REPO_ROOT="$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && cd .. && pwd)"
SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/ic-typesafe-wrapper-test.XXXXXX")"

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
assert_eq() {
  if [ "$1" = "$2" ]; then ok "$3"; else fail "$3 (got '$1', want '$2')"; fi
}

if ! command -v zsh >/dev/null 2>&1; then
  echo "ic_typesafe_wrapper_test: zsh not available; skipping"
  exit 0
fi
if [ "$(uname -s)" != Darwin ]; then
  echo "ic_typesafe_wrapper_test: the wrappers are macOS-only; skipping"
  exit 0
fi

mkdir -p "$SANDBOX/bin"
# Stub Keychain: answers only the exact lookup the wrappers must make, with the
# key from STUB_KEY, and fails like `security` does when no item exists.
cat >"$SANDBOX/bin/security" <<'EOF'
#!/bin/bash
if [ "$*" = "find-generic-password -a $USER -s typesafe-api-key -w" ] && [ -n "${STUB_KEY:-}" ]; then
  printf '%s\n' "$STUB_KEY"
  exit 0
fi
echo "security: SecKeychainSearchCopyNext: The specified item could not be found in the keychain." >&2
exit 44
EOF
for tool in claude grok; do
  cat >"$SANDBOX/bin/$tool" <<EOF
#!/bin/bash
printf '$tool key=%s args=' "\${TYPESAFE_API_KEY-unset}"
printf '[%s]' "\$@"
printf '\n'
EOF
done
chmod +x "$SANDBOX/bin/"*

# Source the workflow layer and print one wrapper's definition, as a snapshot
# would capture it.
snapshot_of() { # <function>
  env -i HOME="$SANDBOX" PATH="$SANDBOX/bin:/usr/bin:/bin" zsh -f -c '
    source "$1" >/dev/null 2>&1
    typeset -f "$2"
  ' zsh "$REPO_ROOT/files/zsh/ic-workflow.zsh" "$1"
}

# Replay a snapshot into a fresh zsh that has nothing else defined, then run a
# command there. `env -i` starts from an empty environment, so a key the outer
# shell already exports can never stand in for one the wrapper failed to pass.
# STUB_KEY is passed through for the stub Keychain only.
replay() { # <snapshot-file> <command>
  env -i HOME="$SANDBOX" USER="${USER:-tester}" PATH="$SANDBOX/bin:/usr/bin:/bin" STUB_KEY="${STUB_KEY:-}" \
    zsh -f -c 'source "$1"; eval "$2"' zsh "$1" "$2" 2>&1
}

for tool in claude grok; do
  snap="$SANDBOX/$tool.snapshot.zsh"
  snapshot_of "$tool" >"$snap"
  if [ ! -s "$snap" ]; then
    fail "$tool: the workflow layer defines no $tool wrapper on macOS"
    continue
  fi

  out=$(STUB_KEY=k-123 replay "$snap" "$tool --version")
  assert_eq "$out" "$tool key=k-123 args=[--version]" "$tool replayed alone passes the Keychain key to $tool"

  out=$(STUB_KEY='' replay "$snap" "$tool --version")
  assert_eq "$out" "$tool key=unset args=[--version]" "$tool replayed alone runs $tool without the variable when no key is stored"

  out=$(STUB_KEY=k-123 replay "$snap" "$tool -p 'two words' --flag; printf 'after=%s\n' \"\${TYPESAFE_API_KEY-unset}\"")
  assert_eq "$out" "$tool key=k-123 args=[-p][two words][--flag]
after=unset" "$tool passes arguments through and leaves the key out of the calling shell"
done

echo
if [ "$FAILS" -eq 0 ]; then
  echo "ic_typesafe_wrapper_test: all checks passed"
else
  echo "ic_typesafe_wrapper_test: $FAILS check(s) failed"
  exit 1
fi
