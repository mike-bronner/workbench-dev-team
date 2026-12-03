#!/bin/bash
set -u
export LC_ALL=C
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); echo "  ✅ $1"; }
bad() { FAIL=$((FAIL + 1)); echo "  ❌ $1"; }

BANNED='mcp__the-index|https?://[^[:space:]]*the-index|the-index\.[a-z0-9-]+\.[a-z]|inspector-g-lestrade|dr-john-h-watson|mr-sherlock-holmes|casebook|watson-index|holmes-index|index[-_ ]?mode'

SKIPPED=(
  'n8n/'
  'tests/oracle/local-review-guard.sh'
  'evals/lane-calibration/fixtures/'
  'tests/lint-no-the-index.sh'
)

ALLOWED=(
  'bin/dispatch-agent.sh|DENIED_TOOLS+=(mcp__plugin_workbench-dev-team_workbench-board mcp__the-index)'
  'bin/test-dispatch-agent.sh|workbench-board\nmcp__the-index\n'
  "agents/lint-agent-tool-grants.sh|OLD_BOARD='mcp__the-index__'"
  "agents/lint-external-mode.sh|OLD_BOARD='mcp__the-index__'"
  "agents/lint-holmes-local-mode.sh|OLD_BOARD='mcp__the-index__'"
  'agents/holmes.md|`mcp__the-index__`'
  'agents/holmes-local.md|`mcp__the-index__`'
  'references/agent-modes/holmes-local.recipe|`mcp__the-index__`'
  'references/holmes/local-review.md|`mcp__the-index__`'
  "tests/verdict-guard.test.ts|'mcp__the-index__submit_review', 'mcp__the-index__move'"
  "tests/verdict-guard.test.ts|isWatched('mcp__the-index__get_item')"
  "bin/test-pr-watch.sh|\$(comment 'dr-john-h-watson[bot]' Bot"
  'evals/lane-calibration/fake_gh.py|DEV_TEAM_APPS = {"inspector-g-lestrade", "mr-sherlock-holmes", "dr-john-h-watson"}'
  'evals/lane-calibration/test_calibrate.py|"mcp__the-index__move"'
  'evals/lane-calibration/test_calibrate.py|{"author": {"login": "inspector-g-lestrade"}'
  'evals/lane-calibration/test_calibrate.py|{"login": "inspector-g-lestrade[bot]", "type": "Bot"}'
)

LEAD='sub(/^[ \t]*([#>*]+|\/\/|-[ \t])?[ \t]*/, "")'

joined() {
  awk 'BEGIN { ORS = "" }
    { '"$LEAD"'
      if (NR > 1) print (last ~ /-$/ ? "" : " ")
      print; last = $0 }
    END { print "\n" }'
}

skipped() {
  local skip
  for skip in "${SKIPPED[@]}"; do
    case "$skip" in
      */) case "$1" in "$skip"*) return 0 ;; esac ;;
      *) [ "$1" = "$skip" ] && return 0 ;;
    esac
  done
  return 1
}

hits() { grep -oiE "$BANNED" | sort -u || true; }

strip_allowed() {
  local entry lits=""
  for entry in "${ALLOWED[@]}"; do
    [ "${entry%%|*}" = "$1" ] && lits="$lits${entry#*|}"$'\034'
  done
  LITS="$lits" awk 'BEGIN { n = split(ENVIRON["LITS"], lit, "\034") }
    { for (i = 1; i < n; i++) while ((at = index($0, lit[i])) > 0) $0 = substr($0, 1, at - 1) substr($0, at + length(lit[i]))
      print }'
}

scan() { joined | strip_allowed "$1" | hits; }

locate() {
  awk '{ '"$LEAD"'; line[NR] = $0 }
    END { for (i = 1; i <= NR; i++) print i "\t" line[i]
          for (i = 1; i < NR; i++) print i "-" i + 1 "\t" line[i] (line[i] ~ /-$/ ? "" : " ") line[i + 1] }' \
    | strip_allowed "$1" \
    | BANNED="$BANNED" awk -F '\t' '{
        at = $1; text = tolower(substr($0, length(at) + 2)); pair = index(at, "-")
        while (match(text, ENVIRON["BANNED"])) {
          term = substr(text, RSTART, RLENGTH); text = substr(text, RSTART + RLENGTH)
          if (!pair) { seen[term, at] = 1; print at + 0 "\tline " at ": " term }
          else if (!seen[term, substr(at, 1, pair - 1)] && !seen[term, substr(at, pair + 1)]) print at + 0 "\tlines " at ": " term
        } }' | sort -u | sort -s -n | cut -f2-
}

probe() {
  local got
  if [ -n "$(printf '%b' "$2" | joined | hits)" ]; then got=flagged; else got=passed; fi
  if [ "$got" = "$3" ]; then ok "probe: $1 is $3"; else bad "probe: $1 is $got, want $3"; fi
}
probe "the old tool prefix" 'call mcp__the-index__move_item' flagged
probe "the old server in a deny list" 'DENIED_TOOLS+=(mcp__the-index)' flagged
probe "an https URL of the old server" 'curl https://the-index.example.dev/mcp' flagged
probe "the old server under a URL path" 'http://localhost:8080/the-index/mcp' flagged
probe "the old server's host name" 'reach the-index.example.dev' flagged
probe "Lestrade's old App login" 'by inspector-g-lestrade[bot]' flagged
probe "Watson's old App login" 'by dr-john-h-watson[bot]' flagged
probe "Holmes's old App login" 'by mr-sherlock-holmes[bot]' flagged
probe "the old board's name" 'the Casebook board' flagged
probe "the old Watson mode agent" 'workbench-dev-team:watson-index' flagged
probe "the old Holmes mode agent" 'workbench-dev-team:holmes-index' flagged
probe "the old mode name" 'in Index mode' flagged
probe "the old mode name, hyphenated" 'an Index-mode run' flagged
probe "the old mode name, joined" 'INDEX_MODE=1' flagged
probe "the old mode name across a line break" 'runs in Index\nmode' flagged
probe "the old mode name across a commented line break" '# runs in Index\n# mode' flagged
probe "the old mode name across a bulleted line break" 'runs in Index\n- mode' flagged
probe "an old login broken after its hyphen" 'by dr-john-\nh-watson' flagged
probe "the new tool prefix" 'call mcp__plugin_workbench-dev-team_workbench-board__move_item' passed
probe "the new mode" 'in Board mode, with watson-board and holmes-board' passed
probe "an index that is not the old server" 'the git index and indexDispatchOf' passed

if [ "$(printf '%s\n' 'no `mcp__the-index__` tool' | strip_allowed agents/holmes.md)" = 'no  tool' ]; then
  ok "an allowed literal is struck only in its own file"
else
  bad "an allowed literal was not struck in its own file"
fi
if [ -n "$(printf '%s\n' 'no `mcp__the-index__` tool' | strip_allowed agents/watson.md | hits)" ]; then
  ok "an allowed literal still counts in another file"
else
  bad "an allowed literal was struck in a file the allowlist does not name"
fi

mixed="$(printf '%s\n' 'no `mcp__the-index__` tool' 'then in Index' '  mode' | scan agents/holmes.md)"
if [ "$mixed" = 'index mode' ] || [ "$mixed" = 'Index mode' ]; then
  ok "a banned term still counts in a file that also holds an allowed literal"
else
  bad "a file with an allowed literal hid its other banned term (got '$mixed')"
fi
where="$(printf '%s\n' 'first line' 'runs in Index' 'mode here' 'call mcp__the-index__move' | locate agents/watson.md | paste -sd'|' -)"
if [ "$where" = 'lines 2-3: index mode|line 4: mcp__the-index' ]; then
  ok "a hit across a line break is reported by the two lines it spans"
else
  bad "a hit was located as '$where'"
fi
for probe in 'tests/lint-no-the-index.sh|skipped' 'tests/lint-no-the-index.sh.bak|read' 'tests/oracle/local-review-guard.sh.orig|read' 'n8n/workflow.json|skipped' 'evals/lane-calibration/fixtures/x/y.json|skipped'; do
  IFS='|' read -r rel want <<< "$probe"
  if skipped "$rel"; then got=skipped; else got="read"; fi
  if [ "$got" = "$want" ]; then ok "skip probe: $rel is $want"; else bad "skip probe: $rel is $got, want $want"; fi
done

for entry in "${ALLOWED[@]}"; do
  rel="${entry%%|*}"
  if [ -f "$ROOT/$rel" ] && joined < "$ROOT/$rel" | grep -qF -- "${entry#*|}"; then
    ok "allowed in $rel: ${entry#*|}"
  else
    bad "the allowlist names text $rel no longer holds, so drop it: ${entry#*|}"
  fi
done

files=0
while IFS= read -r rel; do
  [ -f "$ROOT/$rel" ] || continue
  skipped "$rel" && continue
  grep -Iq . "$ROOT/$rel" 2>/dev/null || continue
  files=$((files + 1))
  found="$(scan "$rel" < "$ROOT/$rel")"
  if [ -n "$found" ]; then
    bad "$rel names The Index: $(printf '%s' "$found" | paste -sd, -)"
    locate "$rel" < "$ROOT/$rel" | sed 's/^/       • /'
  fi
done < <(git -C "$ROOT" ls-files --cached --others --exclude-standard | sort -u)

if [ "$files" -gt 100 ]; then
  ok "$files files read, outside the kept history and the ban lists"
else
  bad "only $files files read, so the file list is broken"
fi

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
