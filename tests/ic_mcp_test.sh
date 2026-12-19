#!/bin/bash
#
# ic_mcp_test.sh: sandbox regression test for files/bin/ic-mcp.
#
# Runs the real ic-mcp against fake $HOME directories. The five agent CLIs
# (claude, codex, grok, gemini, agy) are one stub planted in the sandbox's
# ~/.local/bin, which ic_default_path puts first on PATH. The stub parses each
# tool's real `mcp add` / `mcp remove` syntax, writes the same config file and
# format the real tool writes (JSON for claude, gemini and agy, TOML for codex
# and grok), refuses to re-add an existing name the way Claude does, and logs
# every call. ic-mcp reads those files back, so every assertion is on the
# resulting configuration, not on the script's source.
#
# Honours DEBUG_KEEP_SANDBOX=1 to leave the scratch directory on disk.
set -uo pipefail

REPO_ROOT="$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && cd .. && pwd)"
SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/ic-mcp-test.XXXXXX")"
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
assert_eq() { if [ "$1" = "$2" ]; then ok "$3"; else fail "$3 (got '$1', want '$2')"; fi; }
assert_grep() { if grep -q -- "$2" "$1" 2>/dev/null; then ok "$3"; else fail "$3 (no '$2' in $1)"; fi; }
assert_not_grep() { if grep -q -- "$2" "$1" 2>/dev/null; then fail "$3 (unexpected '$2' in $1)"; else ok "$3"; fi; }

# The harness's own interpreter, which reads TOML (3.11+). ic-mcp never sees
# it directly: it is reached only through the shims planted below.
PY=""
for c in python3 python3.15 python3.14 python3.13 python3.12 python3.11; do
  p=$(command -v "$c" 2>/dev/null) || continue
  if "$p" -c 'import tomllib' 2>/dev/null; then PY="$p"; break; fi
done
[ -n "$PY" ] || { echo "ic_mcp_test: needs a python3 3.11+ on PATH"; exit 1; }

# A python3 that reports 3.9 and has no tomllib, as /usr/bin/python3 does on a
# stock Mac: the real interpreter started with a sitecustomize that rewrites
# its version and hides the module.
OLD_SITE="$SANDBOX/py39-site"
mkdir -p "$OLD_SITE"
cat >"$OLD_SITE/sitecustomize.py" <<'PY'
import collections, sys
sys.version_info = collections.namedtuple("version_info", "major minor micro releaselevel serial")(3, 9, 6, "final", 0)
sys.modules["tomllib"] = None
PY
plant_python() { # path new|old|broken
  if [ "$2" = broken ]; then
    printf '#!/bin/sh\necho "python3: no interpreter behind this shim" >&2\nexit 127\n' >"$1"
  elif [ "$2" = old ]; then
    printf '#!/bin/sh\nPYTHONPATH="%s" exec "%s" "$@"\n' "$OLD_SITE" "$PY" >"$1"
  else
    printf '#!/bin/sh\nexec "%s" "$@"\n' "$PY" >"$1"
  fi
  chmod +x "$1"
}

# The stub: one program, five names. Config paths and formats match the real
# tools (verified against claude 2.1, codex, grok 1.x, gemini and agy).
write_stub() { # home
  local home="$1" t
  mkdir -p "$home/.local/bin"
  printf '#!%s\n' "$PY" >"$home/.local/bin/mcp-stub"
  cat >>"$home/.local/bin/mcp-stub" <<'PY'
import json, os, sys

tool = os.path.basename(sys.argv[0])
argv = sys.argv[1:]
home = os.environ["HOME"]
with open(os.path.join(home, "mcp-calls.log"), "a") as log:
    log.write(tool + " " + " ".join(argv) + "\n")
path = {
    "claude": ".claude.json", "codex": ".codex/config.toml", "grok": ".grok/config.toml",
    "gemini": ".gemini/settings.json", "agy": ".gemini/config/mcp_config.json",
}[tool]
path = os.path.join(home, path)
key = "mcp_servers" if path.endswith(".toml") else "mcpServers"
store = path + ".stub.json" if path.endswith(".toml") else path

def load():
    try:
        with open(store) as f:
            return json.load(f)
    except FileNotFoundError:
        return {}

def save(doc):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(store, "w") as f:
        json.dump(doc, f)
    if path.endswith(".toml"):
        with open(path, "w") as f:
            f.write('model = "kept"\n')
            for name, s in doc.get(key, {}).items():
                f.write("\n[mcp_servers.%s]\n" % json.dumps(name))
                f.write("command = %s\nargs = %s\n" % (json.dumps(s["command"]), json.dumps(s["args"])))
                for k in ("enabled",):
                    if k in s:
                        f.write("%s = %s\n" % (k, "true" if s[k] else "false"))

if argv[:1] != ["mcp"]:
    sys.exit(0)
op, rest = argv[1], argv[2:]
while rest and rest[0] in ("-s", "--scope"):
    rest = rest[2:]
name, rest = rest[0], rest[1:]
doc = load()
servers = doc.setdefault(key, {})
if op == "remove":
    servers.pop(name, None)
    save(doc)
    sys.exit(0)
if op != "add":
    sys.exit(2)
if tool == "claude" and name in servers:
    print("MCP server %s already exists in user config" % name, file=sys.stderr)
    sys.exit(1)
if tool == "gemini":
    cmd, args = rest[0], [a for a in rest[1:] if a != "--"]
else:
    rest = rest[1:] if rest[:1] == ["--"] else rest
    cmd, args = rest[0], rest[1:]
entry = dict(servers.get(name, {}))
entry.update(command=cmd, args=args)
servers[name] = entry
save(doc)
PY
  chmod +x "$home/.local/bin/mcp-stub"
  for t in claude codex grok gemini agy; do
    ln -sf mcp-stub "$home/.local/bin/$t"
  done
  # A fixed node and python3, so the recorded commands do not depend on the host.
  printf '#!/bin/sh\nexit 0\n' >"$home/.local/bin/node"
  chmod +x "$home/.local/bin/node"
  plant_python "$home/.local/bin/python3" new
}

# Fleet clones with only the files each server spec needs.
make_clones() { # home
  local g="$1/github"
  mkdir -p "$g/colibri/c" "$g/diagram-design/skills/diagram-design/scripts" \
    "$g/gods-eye-view/server/mcp" "$g/gods-eye-view/node_modules"
  touch "$g/colibri/c/coli" "$g/diagram-design/skills/diagram-design/scripts/mcp_server.py" \
    "$g/gods-eye-view/server/mcp/stdio.js"
}

run_mcp() { # home [args...]
  local home="$1"
  shift
  HOME="$home" CODEX_HOME="$home/.codex" bash "$REPO_ROOT/files/bin/ic-mcp" "$@"
}

entry() { # home tool server -> "command arg..." from the tool's own config file
  HOME="$1" "$PY" - "$2" "$3" <<'PY'
import json, os, sys, tomllib
tool, name = sys.argv[1], sys.argv[2]
home = os.environ["HOME"]
p = os.path.join(home, {"claude": ".claude.json", "codex": ".codex/config.toml", "grok": ".grok/config.toml",
    "gemini": ".gemini/settings.json", "agy": ".gemini/config/mcp_config.json"}[tool])
d = tomllib.load(open(p, "rb")).get("mcp_servers", {}) if p.endswith(".toml") else json.load(open(p)).get("mcpServers", {})
s = d.get(name)
print("" if s is None else " ".join([s["command"]] + s["args"]))
PY
}

echo "== scenario 1: first run registers every server in every tool =="
H1="$SANDBOX/h1"
write_stub "$H1"
make_clones "$H1"
# A server the user added by hand, which ic-mcp must never touch.
printf '{"mcpServers": {"x-axi": {"type": "stdio", "command": "x-axi", "args": ["mcp"]}}}\n' >"$H1/.claude.json"
run_mcp "$H1" >"$SANDBOX/run1.out" 2>&1
assert_eq "$?" 0 "1: ic-mcp exits 0"
for t in claude codex grok gemini agy; do
  assert_eq "$(entry "$H1" "$t" colibri)" "$H1/.local/bin/python3 $H1/github/colibri/c/coli mcp" "1: colibri recorded in $t with absolute python3"
  assert_eq "$(entry "$H1" "$t" diagram-design)" "$H1/.local/bin/python3 $H1/github/diagram-design/skills/diagram-design/scripts/mcp_server.py" "1: diagram-design recorded in $t"
  assert_eq "$(entry "$H1" "$t" gods-eye-view)" "$H1/.local/bin/node $H1/github/gods-eye-view/server/mcp/stdio.js --api-base http://localhost:4173" "1: gods-eye-view recorded in $t, flags passed to the server"
done
assert_eq "$(entry "$H1" claude x-axi)" "x-axi mcp" "1: a hand-added server is left untouched"
assert_eq "$(grep -c ' mcp add ' "$H1/mcp-calls.log")" 15 "1: exactly one add per server per tool"
assert_grep "$SANDBOX/run1.out" "registered gods-eye-view in agy" "1: each registration is reported"

echo "== scenario 2: a second run and a check are no-ops =="
: >"$H1/mcp-calls.log"
run_mcp "$H1" >"$SANDBOX/run2.out" 2>&1
assert_eq "$?" 0 "2: re-run exits 0"
assert_eq "$(wc -c <"$H1/mcp-calls.log" | tr -d ' ')" 0 "2: re-run calls no tool CLI"
run_mcp "$H1" --check >"$SANDBOX/check2.out" 2>&1
assert_eq "$?" 0 "2: --check exits 0 when everything is registered"
assert_eq "$(grep -c '^  ok ' "$SANDBOX/check2.out")" 15 "2: --check reports one ok per server per tool"
assert_eq "$(wc -c <"$H1/mcp-calls.log" | tr -d ' ')" 0 "2: --check never runs a tool CLI"

echo "== scenario 3: a stale entry fails the check and is repaired =="
HOME="$H1" "$PY" - <<'PY'
import json, os
p = os.path.join(os.environ["HOME"], ".claude.json")
d = json.load(open(p))
d["mcpServers"]["colibri"]["args"] = ["/old/clone/c/coli", "mcp"]
json.dump(d, open(p, "w"))
PY
run_mcp "$H1" --check >"$SANDBOX/check3.out" 2>&1
assert_eq "$?" 1 "3: --check exits 1 on a stale entry"
assert_grep "$SANDBOX/check3.out" "FAIL  colibri: stale in claude" "3: the stale entry is named"
: >"$H1/mcp-calls.log"
run_mcp "$H1" >"$SANDBOX/run3.out" 2>&1
assert_eq "$?" 0 "3: repair run exits 0"
assert_grep "$H1/mcp-calls.log" "claude mcp remove -s user colibri" "3: claude's stale entry is removed first (claude refuses to re-add)"
assert_eq "$(entry "$H1" claude colibri)" "$H1/.local/bin/python3 $H1/github/colibri/c/coli mcp" "3: claude entry repaired"
assert_eq "$(grep -c ' mcp add ' "$H1/mcp-calls.log")" 1 "3: only the stale entry is rewritten"

echo "== scenario 4: a server disabled in a tool stays disabled =="
HOME="$H1" "$PY" - <<'PY'
import json, os
p = os.path.join(os.environ["HOME"], ".gemini", "config", "mcp_config.json")
d = json.load(open(p))
d["mcpServers"]["gods-eye-view"]["disabled"] = True
d["mcpServers"]["gods-eye-view"]["args"] = ["old"]
json.dump(d, open(p, "w"))
PY
: >"$H1/mcp-calls.log"
run_mcp "$H1" >/dev/null 2>&1
assert_not_grep "$H1/mcp-calls.log" "agy mcp add gods-eye-view" "4: disabled server not re-added"
run_mcp "$H1" --check >"$SANDBOX/check4.out" 2>&1
assert_eq "$?" 0 "4: a disabled server is not a failure"
assert_grep "$SANDBOX/check4.out" "warn  gods-eye-view: disabled in agy" "4: --check names the disabled server"

echo "== scenario 5: servers that cannot run are never registered =="
H5="$SANDBOX/h5"
write_stub "$H5"
make_clones "$H5"
rm -rf "$H5/github/gods-eye-view/node_modules" "$H5/github/colibri"
rm -f "$H5/.local/bin/grok" "$H5/.local/bin/agy"
run_mcp "$H5" >"$SANDBOX/run5.out" 2>&1
assert_eq "$?" 0 "5: ic-mcp exits 0 with servers skipped"
assert_not_grep "$H5/mcp-calls.log" "gods-eye-view" "5: gods-eye-view without node_modules is not registered"
assert_not_grep "$H5/mcp-calls.log" "colibri" "5: colibri without a clone is not registered"
assert_not_grep "$H5/mcp-calls.log" "^grok \|^agy " "5: tools not installed are skipped"
assert_eq "$(grep -c ' mcp add .*diagram-design' "$H5/mcp-calls.log")" 3 "5: the runnable server lands in the three installed tools"
assert_grep "$SANDBOX/run5.out" "warn  gods-eye-view: not registered, dependencies not installed" "5: a plain run names the skipped server too"
assert_grep "$SANDBOX/run5.out" "warn  colibri: not registered, no clone" "5: a plain run names the missing clone too"
run_mcp "$H5" --check >"$SANDBOX/check5.out" 2>&1
assert_eq "$?" 0 "5: missing clones and dependencies are warnings, not failures"
assert_grep "$SANDBOX/check5.out" "warn  gods-eye-view: not registered, dependencies not installed" "5: the missing dependency is named with its fix"
assert_grep "$SANDBOX/check5.out" "warn  colibri: not registered, no clone" "5: the missing clone is named"

echo "== scenario 6: an unreadable config is reported, never overwritten =="
H6="$SANDBOX/h6"
write_stub "$H6"
make_clones "$H6"
printf '{not json' >"$H6/.claude.json"
run_mcp "$H6" >"$SANDBOX/run6.out" 2>&1
assert_eq "$?" 1 "6: ic-mcp exits 1"
assert_grep "$SANDBOX/run6.out" "FAIL  colibri: claude config unreadable" "6: the unreadable file is named"
assert_eq "$(cat "$H6/.claude.json")" "{not json" "6: the unreadable file is left byte-for-byte"
assert_not_grep "$H6/mcp-calls.log" "^claude " "6: claude's CLI is never run against it"

echo "== scenario 7: a first python3 too old is passed over for a newer one =="
H7="$SANDBOX/h7"
write_stub "$H7"
make_clones "$H7"
plant_python "$H7/.local/bin/python3" old
plant_python "$H7/.local/bin/python3.15" new
run_mcp "$H7" >"$SANDBOX/run7.out" 2>&1
assert_eq "$?" 0 "7: ic-mcp exits 0"
for t in claude codex grok gemini agy; do
  assert_eq "$(entry "$H7" "$t" colibri)" "$H7/.local/bin/python3.15 $H7/github/colibri/c/coli mcp" "7: colibri recorded in $t with the 3.10+ interpreter"
  assert_eq "$(entry "$H7" "$t" diagram-design)" "$H7/.local/bin/python3 $H7/github/diagram-design/skills/diagram-design/scripts/mcp_server.py" "7: diagram-design recorded in $t with python3, which meets its 3.9 floor"
done
run_mcp "$H7" --check >"$SANDBOX/check7.out" 2>&1
assert_eq "$?" 0 "7: --check reads the TOML configs with the newer interpreter"

echo "== scenario 8: with only a python3 3.9, TOML configs are not misreported =="
H8="$SANDBOX/h8"
write_stub "$H8"
make_clones "$H8"
for v in "" .15 .14 .13 .12 .11 .10; do
  plant_python "$H8/.local/bin/python3$v" old
done
run_mcp "$H8" >"$SANDBOX/run8.out" 2>&1
assert_eq "$?" 1 "8: ic-mcp exits 1"
assert_grep "$SANDBOX/run8.out" "warn  colibri: not registered, needs python3 3.10+" "8: colibri is skipped, naming the version it needs"
assert_not_grep "$H8/mcp-calls.log" "colibri" "8: colibri is never registered under 3.9"
for t in claude gemini agy; do
  assert_eq "$(entry "$H8" "$t" diagram-design)" "$H8/.local/bin/python3 $H8/github/diagram-design/skills/diagram-design/scripts/mcp_server.py" "8: diagram-design (3.9+) recorded in $t, whose JSON config reads on 3.9"
done
for t in codex grok; do
  assert_grep "$SANDBOX/run8.out" "FAIL  diagram-design: $t config not read, needs python3 3.11+" "8: $t names the missing TOML parser"
  assert_not_grep "$H8/mcp-calls.log" "^$t " "8: $t's CLI is never run"
done
assert_not_grep "$SANDBOX/run8.out" "unreadable" "8: a missing parser is never reported as an unreadable config"
assert_eq "$(grep -c 'uv python install 3.13' "$SANDBOX/run8.out")" "$(grep -c 'FAIL\|warn' "$SANDBOX/run8.out")" "8: every skip and failure names the uv-managed Python fix"

echo "== scenario 9: with no working python3 at all, one failure and nothing run =="
H9="$SANDBOX/h9"
write_stub "$H9"
make_clones "$H9"
for v in "" .15 .14 .13 .12 .11 .10; do
  plant_python "$H9/.local/bin/python3$v" broken
done
for mode in "" --check; do
  run_mcp "$H9" ${mode:+"$mode"} >"$SANDBOX/run9.out" 2>&1
  assert_eq "$?" 1 "9: ic-mcp ${mode:-(plain)} exits 1"
  assert_eq "$(cat "$SANDBOX/run9.out")" "  FAIL  no working python3 on PATH to read the agent configs, nothing registered (run: uv python install 3.13, or rebuild)" "9: ic-mcp ${mode:-(plain)} prints one failure naming the fix, never a per-tool tomllib failure"
done
assert_eq "$(cat "$H9/mcp-calls.log" 2>/dev/null)" "" "9: no tool CLI is run"

echo "== scenario 10: bad usage =="
run_mcp "$H6" --bogus >/dev/null 2>&1
assert_eq "$?" 2 "10: an unknown argument exits 2"

echo
if [ "$FAILS" -eq 0 ]; then
  echo "ic_mcp_test: ALL PASS"
else
  echo "ic_mcp_test: $FAILS FAILURE(S)"
  exit 1
fi
