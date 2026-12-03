#!/usr/bin/env bash
# Run: bash bin/test-dispatch-tick.sh
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/dispatch-tick.sh"
FAKE="$HERE/../tests/fake-board.mjs"
MANIFEST="$HERE/../.claude-plugin/plugin.json"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

for need in node jq; do
  command -v "$need" >/dev/null 2>&1 || { echo "FAIL: $need is required"; exit 1; }
done

mkdir -p "$WORK/home" "$WORK/stub"
export HOME="$WORK/home"
LOG="$WORK/board.log"

cat > "$WORK/stub/npx" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$WORK/npx.argv"
printf '%s\n' "\${WORKBENCH_BOARD_OWNERS-unset}" >> "$WORK/npx.owners"
exec node "$FAKE"
EOF
cat > "$WORK/stub/security" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$WORK/security.calls"
exit 44
EOF
chmod +x "$WORK/stub/"*

pass=0; fail=0
ok()  { echo "  ok   — $1"; pass=$((pass+1)); }
bad() { echo "  FAIL — $1"; fail=$((fail+1)); }
expect_eq()    { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: expected [$2] got [$3]"; fi; }
expect_has()   { case "$3" in *"$2"*) ok "$1" ;; *) bad "$1: expected to contain [$2] in [$3]" ;; esac; }

reset() {
  : > "$LOG"; rm -f "$WORK/npx.argv" "$WORK/npx.owners" "$WORK/security.calls" "$WORK/server.pid"
  printf '%s' "${1:-{\}}" > "$WORK/scenario.json"
}

board() {
  [ $# -gt 0 ] || set -- --board
  BOUT=$(FAKE_BOARD_SCENARIO="$WORK/scenario.json" FAKE_BOARD_LOG="$LOG" FAKE_BOARD_PID="$WORK/server.pid" \
    PATH="$WORK/stub:$PATH" bash "$SCRIPT" "$@" 2>"$WORK/board.err")
  RC=$?
  BERR=$(cat "$WORK/board.err")
  BREASON=$(printf '%s\n' "$BERR" | awk 'NF { last = $0 } END { print last }')
}

trail() { jq -r 'if .method == "tools/call" then "\(.params.name) \(.params.arguments | tojson)" else .method end' "$LOG"; }
lanes() { printf '%s' "$BOUT" | jq -r '[.lanes | to_entries[] | if .value.error then "\(.key):error" else "\(.key):\(.value.items | length)" end] | join(" ")'; }
items() { jq -nc --argjson items "$1" '{result: {boards: [], items: $items}}'; }
item()  { jq -nc --arg key "$1" --arg kind "${2:-issue}" '{key: $key, repo: "o/a", number: 1, kind: $kind, title: "Title \($key)", url: "u", status: "S", logical_state: "triage", labels: []}'; }

PINNED=$(jq -r '.mcpServers["workbench-board"].args[1]' "$MANIFEST" | sed -e 's/^\${WORKBENCH_BOARD_PACKAGE:-//' -e 's/}$//')
LIST_CALLS='list_items {"role":"lestrade","lane":"lestrade","order":"oldest","limit":25}
list_items {"role":"holmes","lane":"holmes","order":"oldest","limit":25}
list_items {"role":"watson","lane":"watson","order":"oldest","limit":25}'

echo "— any argument but --board is refused before anything starts"
for args in "" "--boards" "--board extra" "board"; do
  reset
  # shellcheck disable=SC2086
  if [ -z "$args" ]; then OUT=$(PATH="$WORK/stub:$PATH" bash "$SCRIPT" 2>&1); RC=$?; else board $args; OUT=$BERR; fi
  expect_eq "'$args' exits 2" 2 "$RC"
  expect_eq "'$args' prints the usage alone" "usage: dispatch-tick.sh --board" "$OUT"
  expect_eq "'$args' starts no server" no "$([ -e "$WORK/npx.argv" ] && echo yes || echo no)"
done

echo "— the board: the manifest's server, initialize, describe_board, then the three lane lists"
SCENARIO=$(jq -nc --argjson l "$(items "[$(item o/a#1), $(item o/b#2)]")" \
  --argjson h "$(items "[$(item o/a#7 pull_request)]")" \
  --argjson w "$(items "[$(item o/a#3), $(item o/a#4), $(item o/b#5)]")" \
  '{tools: {"list_items#lestrade": $l, "list_items#holmes": $h, "list_items#watson": $w}}')
reset "$SCENARIO"
sleep 1
touch "$WORK/before"
board
expect_eq "exit 0" 0 "$RC"
expect_eq "prints nothing on stderr" "" "$BERR"
expect_eq "starts the manifest's server: npx -y and the pinned package" "-y $PINNED" "$(cat "$WORK/npx.argv")"
expect_has "the pinned package is the workbench-board repo" "github:mike-bronner/workbench-board#" "$PINNED"
expect_eq "initializes, then describes the board, then lists each lane, and nothing else" \
"initialize
notifications/initialized
describe_board {}
$LIST_CALLS" "$(trail)"
expect_eq "initialize names its protocol and client" "2025-06-18 workbench-dev-team-board-pane" \
  "$(jq -r 'select(.method == "initialize") | "\(.params.protocolVersion) \(.params.clientInfo.name)"' "$LOG")"
expect_eq "stdout holds the three lanes, by role" "lestrade:2 holmes:1 watson:3" "$(lanes)"
expect_eq "a lane carries its states from describe_board, across boards" '["triage"] ["review"] ["backlog","development","approved"]' \
  "$(printf '%s' "$BOUT" | jq -c '.lanes[].states' | tr '\n' ' ' | sed 's/ $//')"
expect_eq "each lane carries its limit" "25 25 25" "$(printf '%s' "$BOUT" | jq -r '[.lanes[].limit] | join(" ")')"
expect_eq "an item keeps its key, kind and title, and nothing else" '{"key":"o/a#1","isPr":false,"title":"Title o/a#1"}' \
  "$(printf '%s' "$BOUT" | jq -c '.lanes.lestrade.items[0]')"
expect_eq "a pull request is marked as one" "o/a#7 true" "$(printf '%s' "$BOUT" | jq -r '.lanes.holmes.items[0] | "\(.key) \(.isPr)"')"
expect_eq "stdout is one JSON line" 1 "$(printf '%s\n' "$BOUT" | wc -l | tr -d ' ')"
expect_eq "writes nothing under HOME" "" "$(find "$HOME" -newer "$WORK/before" -print)"
expect_eq "reads no Keychain item" no "$([ -e "$WORK/security.calls" ] && echo yes || echo no)"
sleep 0.5
expect_eq "the server is gone once the client is done" gone "$(kill -0 "$(cat "$WORK/server.pid")" 2>/dev/null && echo alive || echo gone)"

echo "— the server is started as the manifest says, with its variables expanded"
reset
WORKBENCH_BOARD_PACKAGE=/some/local/board CLAUDE_PLUGIN_OPTION_BOARDOWNERS="acme beta" board
expect_eq "WORKBENCH_BOARD_PACKAGE replaces the pinned package" "-y /some/local/board" "$(cat "$WORK/npx.argv")"
expect_eq "the board owners option reaches the server as WORKBENCH_BOARD_OWNERS" "acme beta" "$(cat "$WORK/npx.owners")"
reset
WORKBENCH_BOARD_PACKAGE='' board
expect_eq "an empty WORKBENCH_BOARD_PACKAGE keeps the pinned package" "-y $PINNED" "$(cat "$WORK/npx.argv")"
expect_eq "with no owners option, WORKBENCH_BOARD_OWNERS is empty" "" "$(cat "$WORK/npx.owners")"

echo "— a line on the server's stdout that is no JSON-RPC is skipped"
reset '{"noise": true}'
board
expect_eq "exit 0" 0 "$RC"
expect_eq "the lanes still list" "lestrade:0 holmes:0 watson:0" "$(lanes)"

echo "— a lane's own failure is that lane's error, and the others still list"
reset '{"tools": {"list_items#holmes": {"isError": "the identity of the holmes role is not available"}, "list_items#watson": {"result": {"data": []}}, "list_items#lestrade": {"result": {"items": [{"title": "no key"}]}}}}'
board
expect_eq "exit 0" 0 "$RC"
expect_eq "the tool's error text is the lane's" "the identity of the holmes role is not available" "$(printf '%s' "$BOUT" | jq -r '.lanes.holmes.error')"
expect_eq "a reply with no items list is an error" "answered with no items list" "$(printf '%s' "$BOUT" | jq -r '.lanes.watson.error')"
expect_eq "an item with no key is an error" "answered with an item that has no key" "$(printf '%s' "$BOUT" | jq -r '.lanes.lestrade.error')"
reset '{"tools": {"list_items#watson": {"raw": "not json"}}}'
board
expect_eq "a reply that is no JSON is an error" "list_items answered with something that is not JSON" "$(printf '%s' "$BOUT" | jq -r '.lanes.watson.error')"

echo "— a role no board names is an error, and its lane is never listed"
reset '{"tools": {"describe_board": {"result": {"boards": [{"roles": [{"name": "lestrade", "lane": ["triage"]}, {"name": "watson", "lane": ["development"]}]}]}}}}'
board
expect_eq "exit 0" 0 "$RC"
expect_eq "the lane says no board has the role" "no board has a holmes role" "$(printf '%s' "$BOUT" | jq -r '.lanes.holmes.error')"
expect_eq "the other two are listed" 'list_items {"role":"lestrade","lane":"lestrade","order":"oldest","limit":25}
list_items {"role":"watson","lane":"watson","order":"oldest","limit":25}' "$(trail | grep '^list_items')"

echo "— every failure of the whole fetch exits 1, with its reason as the last line on stderr"
check_fail() {
  board
  expect_eq "$1: exit 1" 1 "$RC"
  expect_eq "$1: the reason" "$2" "$BREASON"
  expect_eq "$1: nothing on stdout" "" "$BOUT"
}
reset '{"tools": {"describe_board": {"isError": "No board is loaded. Name an owner or set WORKBENCH_BOARD_OWNERS."}}}'
check_fail "describe_board fails" "The board could not be described: No board is loaded. Name an owner or set WORKBENCH_BOARD_OWNERS."
expect_eq "no lane is listed" "" "$(trail | grep '^list_items')"
reset '{"tools": {"describe_board": {"result": {"repo": "o/a"}}}}'
check_fail "describe_board has no boards list" "describe_board answered with no boards list."
reset '{"initialize": {"code": -32602, "message": "unsupported protocol"}}'
check_fail "initialize refused" "The board server refused initialize with JSON-RPC error -32602: unsupported protocol"
reset '{"tools": {"list_items#holmes": {"rpcError": {"code": -32601, "message": "no such tool"}}}}'
check_fail "a JSON-RPC error" "The board server refused list_items with JSON-RPC error -32601: no such tool"
reset '{"tools": {"describe_board": {"exit": 3}}}'
check_fail "the server exits early" "The board server exited with code 3 before it answered."
reset '{"tools": {"list_items#lestrade": {"hang": true}}}'
DISPATCH_BOARD_TIMEOUT_MS=1500 check_fail "the server never answers" "The board server did not answer within 2 seconds."
sleep 0.5
expect_eq "the silent server is stopped" gone "$(kill -0 "$(cat "$WORK/server.pid")" 2>/dev/null && echo alive || echo gone)"

echo "— a missing node or npx, in pane wording"
for missing in node npx; do
  MINPATH="$WORK/minpath-$missing"
  mkdir -p "$MINPATH"
  for t in dirname basename node; do
    [ "$t" = "$missing" ] || ln -sf "$(command -v "$t")" "$MINPATH/$t"
  done
  reset
  BOUT=$(PATH="$MINPATH" "$(command -v bash)" "$SCRIPT" --board 2>"$WORK/board.err")
  RC=$?
  BERR=$(cat "$WORK/board.err")
  expect_eq "$missing missing: exit 1" 1 "$RC"
  expect_eq "$missing missing: nothing on stdout" "" "$BOUT"
  case "$missing" in
    node) expect_eq "node missing: the reason" "node is not on PATH, so the board cannot be fetched." "$BERR" ;;
    npx) expect_eq "npx missing: the reason" "npx could not start the board server." "$BERR" ;;
  esac
done

echo "— a copied plugin with its own manifest: every expansion form, and every bad manifest"
PLUGIN="$(cd "$WORK" && pwd -P)/plugin"
mkdir -p "$PLUGIN/bin" "$PLUGIN/.claude-plugin"
cp "$SCRIPT" "$HERE/board-client.mjs" "$PLUGIN/bin/"
manifest() { printf '%s' "$1" > "$PLUGIN/.claude-plugin/plugin.json"; }
copied() {
  reset
  BOUT=$(FAKE_BOARD_SCENARIO="$WORK/scenario.json" FAKE_BOARD_LOG="$LOG" FAKE_BOARD_PID="$WORK/server.pid" \
    PATH="$WORK/stub:$PATH" bash "$PLUGIN/bin/dispatch-tick.sh" --board 2>"$WORK/board.err")
  RC=$?
  BERR=$(cat "$WORK/board.err")
}
manifest '{"mcpServers": {"workbench-board": {"command": "npx", "args": ["${CLAUDE_PLUGIN_ROOT}''/server", "[${X}]"]}}}'
X=x-value copied
expect_eq "the copied plugin fetches the board" "0 lestrade:0 holmes:0 watson:0" "$RC $(lanes)"
expect_eq "\${CLAUDE_PLUGIN_ROOT} is the plugin folder, and a set \${X} is its value" "$PLUGIN/server [x-value]" "$(cat "$WORK/npx.argv")"
unset X
copied
expect_eq "an unset \${X} is empty" "$PLUGIN/server []" "$(cat "$WORK/npx.argv")"
X='' copied
expect_eq "an empty \${X} is empty" "$PLUGIN/server []" "$(cat "$WORK/npx.argv")"
check_manifest() {
  manifest "$2"
  copied
  expect_eq "$1: exit 1" 1 "$RC"
  expect_eq "$1: the reason" "$3" "$BERR"
  expect_eq "$1: nothing on stdout" "" "$BOUT"
  expect_eq "$1: starts no server" no "$([ -e "$WORK/npx.argv" ] && echo yes || echo no)"
}
NO_SERVER="The plugin's manifest has no workbench-board server to start."
check_manifest "an unknown form" '{"mcpServers": {"workbench-board": {"command": "npx", "args": ["${a b}"]}}}' \
  "The plugin's workbench-board entry holds \${a b}, which the board client cannot expand."
check_manifest "an invalid manifest" '{"mcpServers": ' "The plugin's manifest could not be read, so the board server cannot start."
check_manifest "no workbench-board entry" '{"mcpServers": {"other": {"command": "npx"}}}' "$NO_SERVER"
check_manifest "no mcpServers" '{}' "$NO_SERVER"
check_manifest "a command that is no string" '{"mcpServers": {"workbench-board": {"command": 5}}}' "$NO_SERVER"
check_manifest "an args value that is no string" '{"mcpServers": {"workbench-board": {"command": "npx", "args": [1]}}}' "$NO_SERVER"
check_manifest "args that are no list" '{"mcpServers": {"workbench-board": {"command": "npx", "args": "-y"}}}' "$NO_SERVER"
check_manifest "an env value that is no string" '{"mcpServers": {"workbench-board": {"command": "npx", "env": {"A": 1}}}}' "$NO_SERVER"
check_manifest "an env that is no object" '{"mcpServers": {"workbench-board": {"command": "npx", "env": ["A"]}}}' "$NO_SERVER"
rm -f "$PLUGIN/.claude-plugin/plugin.json"
copied
expect_eq "a missing manifest: exit 1" 1 "$RC"
expect_eq "a missing manifest: the reason" "The plugin's manifest could not be read, so the board server cannot start." "$BERR"
expect_eq "a missing manifest: nothing on stdout" "" "$BOUT"

echo
echo "dispatch-tick: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
