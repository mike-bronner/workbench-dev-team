#!/bin/bash
# Guards agent tool grants. Run directly: ./lint-agent-tool-grants.sh
#
# A LINTER, not a test: it reads the shipped Markdown and compares frontmatter
# against prose. It executes none of the plugin's shell logic, so the `lint-`
# prefix keeps it out of the suite's test loop and out of what the suite claims
# to guarantee about behaviour.
#
# A subagent's frontmatter `tools:` line is a STRICT allowlist — a tool the body
# instructs the agent to call but the allowlist omits is silently unavailable at
# runtime, so the instruction dies at the harness with nothing logged. v0.18.0
# shipped `create_issue` prose for Holmes and Watson without granting the tool;
# this catches that whole class. For every agents/*.md, each mcp__ tool cited in
# the body must appear in that file's frontmatter `tools:` list, and each
# /workbench-dev-team skill the body says the agent follows must be preloaded
# through its frontmatter `skills:` list.

set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
PASS=0
FAIL=0
. "$DIR/tools-line.sh"

for file in "$DIR"/*.md; do
  agent="$(basename "$file" .md)"

  # Frontmatter = lines between the first two `---` fences; body = everything after.
  frontmatter="$(awk 'NR==1 && $0=="---"{f=1;next} f && $0=="---"{exit} f{print}' "$file")"
  body="$(awk 'b{print} $0=="---"{n++; if(n==2)b=1}' "$file")"

  # Granted: the mcp__ tools on the frontmatter `tools:` line, one per line.
  granted="$(printf '%s\n' "$frontmatter" | grep -E '^tools:' \
    | sed 's/^tools://' | tr ',' '\n' \
    | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' \
    | grep -E '^mcp__' || true)"

  # Referenced: mcp__ tool tokens the body cites (server may hold hyphens; tool is snake_case).
  referenced="$(printf '%s\n' "$body" \
    | grep -oE 'mcp__[A-Za-z0-9_-]+__[A-Za-z0-9_]+' | sort -u || true)"

  missing=""
  while IFS= read -r tool; do
    [ -z "$tool" ] && continue
    if ! printf '%s\n' "$granted" | grep -Fqx "$tool"; then
      missing="$missing $tool"
    fi
  done <<EOF
$referenced
EOF

  count="$(printf '%s\n' "$referenced" | grep -c . || true)"
  if [ -z "$missing" ]; then
    PASS=$((PASS + 1))
    echo "  ✅ $agent — all $count referenced mcp tools granted"
  else
    FAIL=$((FAIL + 1))
    echo "  ❌ $agent — body calls tools absent from frontmatter tools:"
    for m in $missing; do echo "       • $m"; done
  fi

  # Skills the body says the agent FOLLOWS must be preloaded through the
  # frontmatter `skills:` line. An agent with no Skill tool and no path cannot
  # load one on its own, so "follows /x" with no preload is an instruction the
  # agent has no way to carry out. Each preloaded skill must also exist here,
  # or the harness only logs "specified in frontmatter was not found".
  preloaded="$(printf '%s\n' "$frontmatter" | grep -E '^skills:' \
    | sed 's/^skills://' | tr ',' '\n' \
    | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep . || true)"
  # Joined into one line first: prose wraps, and "follows" often ends the line
  # before the skill name starts the next.
  followed="$(printf '%s\n' "$body" | tr '\n' ' ' \
    | grep -oiE 'follows?[^.]{0,40}/workbench-dev-team:[a-z-]+' \
    | grep -oE '/workbench-dev-team:[a-z-]+' | sed 's#^/##' | sort -u || true)"
  unloaded=""
  while IFS= read -r skill; do
    [ -z "$skill" ] && continue
    printf '%s\n' "$preloaded" | grep -Fqx "$skill" || unloaded="$unloaded $skill"
  done <<EOF
$followed
EOF
  absent=""
  while IFS= read -r skill; do
    [ -z "$skill" ] && continue
    [ -f "$DIR/../skills/${skill#workbench-dev-team:}/SKILL.md" ] || absent="$absent $skill"
  done <<EOF
$preloaded
EOF
  if [ -z "$unloaded" ] && [ -z "$absent" ]; then
    PASS=$((PASS + 1))
    echo "  ✅ $agent — every followed skill is preloaded, and every preload exists"
  else
    FAIL=$((FAIL + 1))
    for m in $unloaded; do echo "  ❌ $agent — follows $m but its frontmatter skills: does not preload it"; done
    for m in $absent; do echo "  ❌ $agent — preloads $m, which is not a skill in this plugin"; done
  fi
done

# Mike ruled that all three agents search the vault's feedback/ folder before
# they work: Watson before building, Holmes before judging or answering, and
# Lestrade before writing AC. His corrections bind every stage, and a stage that
# never reads them never catches a violation. The rule needs two halves, and each
# can go missing alone: the frontmatter has to grant the search tool, or the
# instruction dies at the harness, and every run path has to tell the agent to
# search. A mention anywhere in the agent is not enough: Holmes's answer mode
# and Lestrade's Sweep mode both exit before the section that held it.
for agent in watson holmes lestrade; do
  frontmatter="$(awk 'NR==1 && $0=="---"{f=1;next} f && $0=="---"{exit} f{print}' "$DIR/$agent.md")"
  if printf '%s\n' "$frontmatter" | grep -E '^tools:' | grep -q 'mcp__plugin_workbench-core_memory__search'; then
    PASS=$((PASS + 1))
    echo "  ✅ $agent — is granted memory search"
  else
    FAIL=$((FAIL + 1))
    echo "  ❌ $agent — its frontmatter tools: does not grant memory search"
  fi
done

OLD_BOARD='mcp__the-index__'
NEW_BOARD='mcp__plugin_workbench-dev-team_workbench-board__'
STANDALONE_BOARD='mcp__workbench-board__'
SETUP_TOOLS='check_setup|check_chores|setup_board|list_boards|propose_settings|open_settings_pr|open_chores_pr'
BOARD_TOOLS="get_item|list_items|describe_board|next_items|claim_item|release_item|move_item|add_comment|submit_review|update_fields|set_acceptance_criteria|tick_acceptance_criteria|create_issue|add_blocked_by|close_as_duplicate|$SETUP_TOOLS"

stale_board() {
  local tool
  printf '%s\n' "$1" | grep -E '^mcp__' | while IFS= read -r tool; do
    case "$tool" in
      "$OLD_BOARD"*|"${OLD_BOARD%__}"|"$STANDALONE_BOARD"*|"${STANDALONE_BOARD%__}") echo "$tool" ;;
      "$NEW_BOARD"*) ;;
      *) printf '%s\n' "${tool##*__}" | grep -Eqx "$BOARD_TOOLS" && echo "$tool" ;;
    esac
  done
  return 0
}
for probe in "${OLD_BOARD}move|${OLD_BOARD}move" "${OLD_BOARD}*|${OLD_BOARD}*" "${OLD_BOARD%__}|${OLD_BOARD%__}" "mcp__workbench-board__move_item|mcp__workbench-board__move_item" \
  "mcp__workbench-board__list_boards|mcp__workbench-board__list_boards" "mcp__workbench-board__open_chores_pr|mcp__workbench-board__open_chores_pr" \
  "mcp__workbench-board__*|mcp__workbench-board__*" "mcp__workbench-board|mcp__workbench-board" "mcp__workbench-board__check_chores|mcp__workbench-board__check_chores" \
  "mcp__workbench-boardx__get_item|mcp__workbench-boardx__get_item" "mcp__workbench-boards|" \
  "${NEW_BOARD}move_item|" "${NEW_BOARD}*|" "mcp__plugin_workbench-core_memory__search|"; do
  IFS='|' read -r tools want <<< "$probe"
  got="$(stale_board "$tools")"
  if [ "$got" = "$want" ]; then PASS=$((PASS + 1)); echo "  ✅ board-prefix probe: $tools flags '${want:-nothing}'"
  else FAIL=$((FAIL + 1)); echo "  ❌ board-prefix probe: $tools flags '$got', want '$want'"; fi
done
tools_probe() {
  local got shown
  got="$(tools_line "$(printf '%b' "$1")" | paste -sd' ' -)"
  shown="$(printf '%b' "$1" | tr -d '\r' | paste -sd' ' -)"
  if [ "$got" = "$2" ]; then PASS=$((PASS + 1)); echo "  ✅ tools reader probe: $shown reads as '$2'"
  else FAIL=$((FAIL + 1)); echo "  ❌ tools reader probe: $shown reads as '$got', want '$2'"; fi
}
tools_probe '---\ntools: Read, Grep, Glob\n---\nbody' 'list Read Grep Glob'
tools_probe '---\nname: x\ntools: Read,Grep\nmodel: opus\n---\nbody' 'list Read Grep'
tools_probe '---\ntools: *, mcp__plugin_workbench-core_memory__read\n---' 'list * mcp__plugin_workbench-core_memory__read'
tools_probe '---\r\ntools: Read, Bash\r\nmodel: opus\r\n---\r\nbody' 'list Read Bash'
tools_probe '---\nname: x\n---\nbody' 'none'
tools_probe '---\ntools:\n---' 'none'
tools_probe '---\ntools: ~\n---' 'none'
tools_probe '---\ntools: null\nmodel: opus\n---' 'none'
tools_probe 'no frontmatter at all' 'none'
tools_probe '---\ntools: Read' 'unreadable'
tools_probe '---\ntools:\n\n  Read, Bash\n---' 'unreadable'
tools_probe '---\ntools: Read,\n\n  Bash\n---' 'unreadable'
tools_probe '---\ntools: Read,\n  Bash\n---' 'unreadable'
tools_probe '---\ntools: Read\n\nmodel: opus\n---' 'unreadable'
tools_probe '---\ntools: Read\ntools: Bash\n---' 'unreadable'
tools_probe '---\ntools: Read Grep Glob\n---' 'unreadable'
tools_probe '---\ntools: [Read, Grep]\n---' 'unreadable'
tools_probe '---\ntools: Read, Grep # a comment\n---' 'unreadable'
tools_probe '---\ntools: Read, Bash(git:*)\n---' 'unreadable'
tools_probe '---\ntools: "*"\n---' 'unreadable'
tools_probe "---\ntools: Read, '*'\n---" 'unreadable'
tools_probe '---\ntools: Read,\n---' 'unreadable'
tools_probe '---\ntools:Read, Grep\n---' 'unreadable'
tools_probe '---\ntools: Read\nmodel:opus\n---' 'unreadable'
tools_probe '---\ntools:\n  - Read\n  - Bash\n---' 'unreadable'
tools_probe '---\ntools: >\n\n  Read, Bash\n---' 'unreadable'
tools_probe '---\ntools: |\n\n  Read, Bash\n---' 'unreadable'

tools_entries() { printf '%s\n' "$1" | sed 1d; }

board_verdict() {
  local read_tools cited
  read_tools="$(tools_line "$1")"
  [ "$(printf '%s\n' "$read_tools" | head -1)" = unreadable ] && { echo "unreadable"; return 0; }
  cited="$(printf '%s\n' "$1" | awk 'b{print} $0=="---"{n++; if(n==2)b=1}' | grep -oE 'mcp__[A-Za-z0-9_-]+__[A-Za-z0-9_*]+' || true)"
  stale_board "$(tools_entries "$read_tools")
$cited" | sort -u | paste -sd' ' -
}
board_report() {
  case "$2" in
    '') PASS=$((PASS + 1)); echo "  ✅ $1 — every board tool it grants or cites carries the $NEW_BOARD prefix" ;;
    unreadable) FAIL=$((FAIL + 1)); echo "  ❌ $1 — its tools: value is not in the plain form this check reads, so its board grants cannot be checked. $TOOLS_LINE_HINT" ;;
    *) FAIL=$((FAIL + 1)); echo "  ❌ $1 — grants or cites a board tool outside the $NEW_BOARD prefix: $2" ;;
  esac
}
for probe in "---\ntools: Read, ${NEW_BOARD}get_item\n---\nbody|" "---\ntools: Read, ${OLD_BOARD}move\n---\nbody|${OLD_BOARD}move" \
  "---\ntools: [Read, ${NEW_BOARD}get_item]\n---\nbody|unreadable" "---\ntools:Read\n---\nbody|unreadable" \
  "---\nname: x\n---\ncalls ${NEW_BOARD}get_item|" "---\nname: x\n---\ncalls ${OLD_BOARD}move|${OLD_BOARD}move" \
  "---\ntools: Read, mcp__workbench-board__*\n---\nbody|mcp__workbench-board__*" "---\ntools: Read, mcp__workbench-board\n---\nbody|mcp__workbench-board"; do
  text="${probe%|*}" want="${probe##*|}"
  got="$(board_verdict "$(printf '%b' "$text")")"
  shown="$(printf '%b' "$text" | paste -sd' ' -)"
  if [ "$got" = "$want" ]; then PASS=$((PASS + 1)); echo "  ✅ board-prefix verdict probe: $shown gives '${want:-nothing}'"
  else FAIL=$((FAIL + 1)); echo "  ❌ board-prefix verdict probe: $shown gives '$got', want '${want:-nothing}'"; fi
done
report_probe() {
  local out
  out="$(PASS=0 FAIL=0; "$1" probe "$2"; echo "pass=$PASS fail=$FAIL")"
  if printf '%s\n' "$out" | tail -1 | grep -qx "$3"; then PASS=$((PASS + 1)); echo "  ✅ $1 probe: '${2:-nothing}' gives $3"
  else FAIL=$((FAIL + 1)); echo "  ❌ $1 probe: '${2:-nothing}' gives $(printf '%s\n' "$out" | tail -1), want $3"; fi
}
report_probe board_report unreadable 'pass=0 fail=1'
report_probe board_report '' 'pass=1 fail=0'
for file in "$DIR"/*.md; do
  board_report "$(basename "$file" .md)" "$(board_verdict "$(cat "$file")")"
done

setup_verdict() {
  local read_tools held
  read_tools="$(tools_line "$1")"
  case "$(printf '%s\n' "$read_tools" | head -1)" in
    none) echo "no tools"; return 0 ;;
    unreadable) echo "unreadable"; return 0 ;;
  esac
  held="$(tools_entries "$read_tools" | grep -E "^(\\*|${NEW_BOARD%__}(__(\\*|$SETUP_TOOLS))?)\$" | paste -sd' ' -)"
  echo "${held:+holds $held}"
}
for probe in "tools: Read, ${NEW_BOARD}check_setup|holds ${NEW_BOARD}check_setup" \
  "tools: Read, ${NEW_BOARD}check_chores|holds ${NEW_BOARD}check_chores" \
  "tools: ${NEW_BOARD}setup_board|holds ${NEW_BOARD}setup_board" \
  "tools: ${NEW_BOARD}list_boards|holds ${NEW_BOARD}list_boards" \
  "tools: Read, ${NEW_BOARD}get_item, ${NEW_BOARD}propose_settings|holds ${NEW_BOARD}propose_settings" \
  "tools: ${NEW_BOARD}open_settings_pr|holds ${NEW_BOARD}open_settings_pr" \
  "tools: ${NEW_BOARD}open_chores_pr|holds ${NEW_BOARD}open_chores_pr" \
  "tools: ${NEW_BOARD}*|holds ${NEW_BOARD}*" "tools: ${NEW_BOARD%__}|holds ${NEW_BOARD%__}" \
  "tools: *|holds *" "tools: Read, *, Grep|holds *" \
  "---\r\ntools: Read, ${NEW_BOARD}setup_board\r\nmodel: opus\r\n---\r\nbody|holds ${NEW_BOARD}setup_board" \
  "tools: \"${NEW_BOARD}setup_board\"|unreadable" "tools: [Read, *]|unreadable" "tools: Read, * # every tool|unreadable" \
  "tools: Read,\n  *|unreadable" "tools:\n\n  Read, *|unreadable" "tools: Read\ntools: *|unreadable" "tools: Read *|unreadable" \
  "name: x\nmodel: opus|no tools" "tools:|no tools" "tools: ~|no tools" "tools: null|no tools" \
  "tools: Read\nmodel: opus|" "tools: Read, ${NEW_BOARD}get_item, ${NEW_BOARD}list_items|" "tools: ${NEW_BOARD}open_chores_pr_draft|" "tools: Read|"; do
  frontmatter="${probe%|*}" want="${probe##*|}"
  case "$frontmatter" in ---*) ;; *) frontmatter="---\n$frontmatter\n---\nbody" ;; esac
  got="$(setup_verdict "$(printf '%b' "$frontmatter")")"
  shown="$(printf '%b' "$frontmatter" | tr -d '\r' | paste -sd' ' -)"
  if [ "$got" = "$want" ]; then PASS=$((PASS + 1)); echo "  ✅ setup grant probe: $shown gives '${want:-nothing}'"
  else FAIL=$((FAIL + 1)); echo "  ❌ setup grant probe: $shown gives '$got', want '$want'"; fi
done
for file in "$DIR"/*.md; do
  agent="$(basename "$file" .md)"
  verdict="$(setup_verdict "$(cat "$file")")"
  case "$verdict" in
    '') PASS=$((PASS + 1)); echo "  ✅ $agent — holds no board setup tool" ;;
    'no tools') FAIL=$((FAIL + 1)); echo "  ❌ $agent — has no tools: list, or an empty or null one, so it inherits every tool, the board setup tools included" ;;
    unreadable) FAIL=$((FAIL + 1)); echo "  ❌ $agent — its tools: value is not in the plain form this check reads, so it may hold a board setup tool. $TOOLS_LINE_HINT" ;;
    *) FAIL=$((FAIL + 1)); echo "  ❌ $agent — holds a board setup tool, which only the human's setup session may call: ${verdict#holds }" ;;
  esac
done
unsorted_tools() { printf '%s\n' "$1" | grep -Evx "$BOARD_TOOLS" | paste -sd' ' -; }
for probe in "check_chores|" "get_item\ncheck_setup|" "check_chores\nfind_item|find_item" "check_chores_draft|check_chores_draft"; do
  names="${probe%|*}" want="${probe##*|}"
  got="$(unsorted_tools "$(printf '%b' "$names")")"
  if [ "$got" = "$want" ]; then PASS=$((PASS + 1)); echo "  ✅ server tool probe: $(printf '%b' "$names" | paste -sd' ' -) leaves '${want:-nothing}' unsorted"
  else FAIL=$((FAIL + 1)); echo "  ❌ server tool probe: $(printf '%b' "$names" | paste -sd' ' -) leaves '$got' unsorted, want '${want:-nothing}'"; fi
done
server_tools="$(jq -r '.tools[].name' "$DIR/../evals/lane-calibration/board-tools.json" 2>/dev/null)"
unsorted="$(unsorted_tools "$server_tools")"
if [ -z "$server_tools" ]; then FAIL=$((FAIL + 1)); echo "  ❌ the pinned board server's tool list in evals/lane-calibration/board-tools.json could not be read"
elif [ -n "$unsorted" ]; then FAIL=$((FAIL + 1)); echo "  ❌ the pinned board server lists tools this check sorts neither as an agent tool nor as a setup tool: $unsorted"
else PASS=$((PASS + 1)); echo "  ✅ every tool the pinned board server lists is sorted as an agent tool or a setup tool"; fi

reviewer_held() {
  local banned="Write Edit NotebookEdit WebFetch $OLD_BOARD" tool held=""
  case "$1" in holmes-local|holmes-lens) banned="$banned $NEW_BOARD" ;; esac
  for tool in $banned; do
    case "$tool" in
      mcp__*) printf '%s\n' "$2" | grep -Eq "^${tool%__}(__|\$)" && held="$held $tool*" ;;
      *) printf '%s\n' "$2" | grep -Fqx "$tool" && held="$held $tool" ;;
    esac
  done
  printf '%s' "$held"
}
for probe in "holmes-board|Bash\nWrite|Write" "holmes-lens|Read\nWebFetch|WebFetch" "holmes-local|Read\n${OLD_BOARD}move|${OLD_BOARD}*" "holmes-board|Read\n${OLD_BOARD}move|${OLD_BOARD}*" "holmes-lens|Read\n${NEW_BOARD}move_item|${NEW_BOARD}*" "holmes-local|Read\n${NEW_BOARD}*|${NEW_BOARD}*" "holmes-board|Read\n${NEW_BOARD}move_item|" "holmes-local|Read\n${NEW_BOARD%__}|${NEW_BOARD}*" "holmes-lens|Read\n${NEW_BOARD%__}|${NEW_BOARD}*" "holmes-board|Read\n${OLD_BOARD%__}|${OLD_BOARD}*"; do
  IFS='|' read -r agent tools want <<< "$probe"
  got="$(reviewer_held "$agent" "$(printf '%b' "$tools")")"
  if [ "${got# }" = "$want" ]; then PASS=$((PASS + 1)); echo "  ✅ reviewer grant probe: $agent with $(printf '%b' "$tools" | tr '\n' ',') flags '${want:-nothing}'"
  else FAIL=$((FAIL + 1)); echo "  ❌ reviewer grant probe: $agent flags '$got', want '$want'"; fi
done
reviewer_verdict() {
  local read_tools held
  read_tools="$(tools_line "$2")"
  case "$(printf '%s\n' "$read_tools" | head -1)" in
    none) echo "no tools"; return 0 ;;
    unreadable) echo "unreadable"; return 0 ;;
  esac
  held="$(reviewer_held "$1" "$(tools_entries "$read_tools")")"
  echo "${held:+granted$held}"
}
reviewer_report() {
  case "$2" in
    '') PASS=$((PASS + 1)); echo "  ✅ $1 — a reviewer, grants no write tool and no WebFetch" ;;
    'no tools') FAIL=$((FAIL + 1)); echo "  ❌ $1 — has no tools: list, or an empty or null one, so it inherits every tool, Write and WebFetch included" ;;
    unreadable) FAIL=$((FAIL + 1)); echo "  ❌ $1 — its tools: value is not in the plain form this check reads, so it may grant a write tool. $TOOLS_LINE_HINT" ;;
    *) FAIL=$((FAIL + 1)); echo "  ❌ $1 — a reviewer is ${2}" ;;
  esac
}
for probe in "holmes-lens|---\ntools: Bash, Read\n---|" "holmes-board|---\ntools: Read, Write\n---|granted Write" \
  "holmes-lens|---\nname: x\n---|no tools" "holmes-lens|---\ntools: ~\n---|no tools" \
  "holmes-lens|---\ntools: [Bash, Read]\n---|unreadable" "holmes-lens|---\ntools:Read\n---|unreadable"; do
  IFS='|' read -r agent text want <<< "$probe"
  got="$(reviewer_verdict "$agent" "$(printf '%b' "$text")")"
  if [ "$got" = "$want" ]; then PASS=$((PASS + 1)); echo "  ✅ reviewer verdict probe: $agent with $(printf '%b' "$text" | paste -sd' ' -) gives '${want:-nothing}'"
  else FAIL=$((FAIL + 1)); echo "  ❌ reviewer verdict probe: $agent with $(printf '%b' "$text" | paste -sd' ' -) gives '$got', want '${want:-nothing}'"; fi
done
report_probe reviewer_report unreadable 'pass=0 fail=1'
report_probe reviewer_report 'no tools' 'pass=0 fail=1'
report_probe reviewer_report '' 'pass=1 fail=0'
for file in "$DIR"/holmes*.md; do
  reviewer_report "$(basename "$file" .md)" "$(reviewer_verdict "$(basename "$file" .md)" "$(cat "$file")")"
done

read_only_verdict() {
  local fm keys read_tools extra
  fm="$(printf '%s\n' "$1" | tr -d '\r' | awk 'NR==1 && $0=="---"{f=1;next} f && $0=="---"{exit} f{print}')"
  keys="$(printf '%s\n' "$fm" | grep -oE '^[^[:space:]#][^:]*:' | tr -d ':' | grep -vxE 'name|description|tools|model' | paste -sd' ' -)"
  [ -z "$keys" ] || { echo "has the frontmatter key $keys"; return 0; }
  read_tools="$(tools_line "$1")"
  case "$(printf '%s\n' "$read_tools" | head -1)" in
    none) echo "has no tools: list, or an empty or null one, so it inherits every tool"; return 0 ;;
    unreadable) echo "has a tools: value this check cannot read"; return 0 ;;
  esac
  extra="$(tools_entries "$read_tools" | grep -vxE 'Read|Grep|Glob' | paste -sd' ' -)"
  echo "${extra:+holds $extra}"
}
for probe in "tools: Read, Grep, Glob|" "tools: Read, Grep, Glob\nmodel: sonnet|" \
  "tools: Read, Bash|holds Bash" "tools: Read, Agent|holds Agent" "tools: Read, Write, Edit|holds Write Edit" \
  "tools: Read, mcp__plugin_workbench-core_memory__read|holds mcp__plugin_workbench-core_memory__read" \
  "tools: Read, ${NEW_BOARD}get_item|holds ${NEW_BOARD}get_item" "tools: *|holds *" "tools: Read, WebFetch|holds WebFetch" \
  "tools: [Read, Grep]|has a tools: value this check cannot read" "tools: Read # , Bash|has a tools: value this check cannot read" \
  "tools: Read\ntools: Bash|has a tools: value this check cannot read" "tools:\n  - Read\n  - Bash|has a tools: value this check cannot read" \
  "tools:|has no tools: list, or an empty or null one, so it inherits every tool" "tools: ~|has no tools: list, or an empty or null one, so it inherits every tool" \
  "name: x|has no tools: list, or an empty or null one, so it inherits every tool" \
  "tools: Read\nmcpServers: x|has the frontmatter key mcpServers" "tools: Read\nskills: x|has the frontmatter key skills" \
  "tools: Read\npermissionMode: bypassPermissions|has the frontmatter key permissionMode"; do
  frontmatter="${probe%|*}" want="${probe##*|}"
  got="$(read_only_verdict "$(printf '%b' "---\n$frontmatter\n---\nbody")")"
  if [ "$got" = "$want" ]; then PASS=$((PASS + 1)); echo "  ✅ read-only grant probe: $(printf '%b' "$frontmatter" | paste -sd' ' -) gives '${want:-nothing}'"
  else FAIL=$((FAIL + 1)); echo "  ❌ read-only grant probe: $(printf '%b' "$frontmatter" | paste -sd' ' -) gives '$got', want '${want:-nothing}'"; fi
done
if [ -f "$DIR/lestrade-lens.md" ]; then
  verdict="$(read_only_verdict "$(cat "$DIR/lestrade-lens.md")")"
  case "$verdict" in
    '') PASS=$((PASS + 1)); echo "  ✅ lestrade-lens — can only read and search files" ;;
    'has a tools: value this check cannot read') FAIL=$((FAIL + 1)); echo "  ❌ lestrade-lens — $verdict. $TOOLS_LINE_HINT" ;;
    *) FAIL=$((FAIL + 1)); echo "  ❌ lestrade-lens — $verdict, but Lestrade's helpers may hold only Read, Grep and Glob" ;;
  esac
else
  FAIL=$((FAIL + 1)); echo "  ❌ lestrade-lens — agents/lestrade-lens.md is missing"
fi

# section <file> <heading prefix> — the body under the heading line that starts
# with the prefix, through the line before the next heading at the same or a
# higher level. The heading line itself is left out: Holmes's §4a.5 heading says
# "Search `feedback/`", so a match against it passed whatever the body said.
# Lines inside a code fence are never headings, so a `# comment` there cannot end
# it.
section() {
  awk -v prefix="$2" '
    /^```/ { fence = !fence }
    !fence && /^#+ / {
      level = length($0) - length(substr($0, index($0, " ")))
      if (on && level <= depth) exit
      if (!on && index($0, prefix) == 1) { on = 1; depth = level; next }
    }
    on { print }
  ' "$1"
}

# instructs_search — true when one sentence of the text on stdin tells the agent
# to search feedback/: it names both a search and feedback. A mention of the
# folder alone, such as "corrections live under feedback/", is not an
# instruction. Sentences end at a full stop and a space, so `§4a.5` holds.
instructs_search() {
  tr '\n' ' ' | awk '{ gsub(/\. /, ".\n"); print }' | grep -i 'search' | grep -q 'feedback'
}

# One row per run path that decides, answers, or writes something Mike's rules
# bind: <agent>|<file under the plugin root>|<heading prefix>|<path name>.
while IFS='|' read -r agent rel heading label; do
  [ -n "$agent" ] || continue
  text="$(section "$DIR/../$rel" "$heading")"
  if [ -z "$text" ]; then
    FAIL=$((FAIL + 1))
    echo "  ❌ $agent — $label: no section in $rel starts with \"$heading\""
  elif printf '%s\n' "$text" | instructs_search; then
    PASS=$((PASS + 1))
    echo "  ✅ $agent — $label searches feedback/"
  else
    FAIL=$((FAIL + 1))
    echo "  ❌ $agent — $label never tells it to search the vault's feedback/ folder"
  fi
done <<'EOF'
watson|agents/watson.md|## Direct mode|Direct mode
watson|skills/develop/SKILL.md|## 2. Plan before coding|/develop §2, which Direct mode follows
watson|references/watson/board-mode-pipeline.md|### 6. Implement|Board mode (step 6)
holmes|agents/holmes.md|### 2.5. Decision request?|answer mode (§2.5)
holmes|agents/holmes.md|##### 4a.5. Search `feedback/`|Board review (§4a.5)
holmes|references/holmes/local-review.md|## §L4a|Local mode (§L4a)
lestrade|agents/lestrade.md|### 2.5. Scope kickback|scope-kickback sharpen (step 2.5)
lestrade|agents/lestrade.md|### 4. Generate acceptance criteria|Item mode (step 4)
lestrade|references/lestrade/sweep-mode.md|### 4. Consolidate|Sweep mode (step 4)
EOF

# ── Each mode file holds every tool its mode calls for ───────────────────────
# bin/compose-agents.sh gives each mode file its own `tools:` line, so a mode
# loses any tool its recipe leaves out, even one the public file grants. The
# loss is silent: the instruction dies at the harness. Round 2 of Phase 3 left
# lestrade-sweep without the memory search its reference requires and without
# the Read its own text names. So each composed mode file is held two ways.
#
# 1. Detection. Every tool the mode's text calls for must be on its `tools:`
#    line. The text is the mode file's body, each skill its frontmatter
#    preloads, and every reference file any of those reads, followed
#    transitively: Holmes's Local mode is held to review-phases.md, which
#    local-review.md sends it to, and Watson to /develop and its references.
#    A text calls for a tool when it has:
#      - an mcp__ name
#      - a built-in in backticks, or after "use" or "call" ("use the Read
#        tool"); "the Agent tool that spawns you" and "dispatched through the
#        Agent tool" describe, and call for nothing
#      - `subagent_type`, which only the Agent tool takes
#      - a ```bash fence, or a backticked `git`, `gh`, `jq` or `rg` command,
#        which only the Bash tool runs
#      - a sentence that tells it to search `feedback/` (the memory search) or
#        to read `top-lessons.md` (the memory read)
#      - a sentence that tells it to use, follow, load or format via a
#        /plugin:skill it does not preload, which only the Skill tool loads
#    A clause that forbids a write tool ("no `Write`", "never give a sub-agent
#    a write tool") is struck out before the text is read, and the rest of its
#    line still counts.
# 2. The recipe's stated set. Some needs no prose spells out: a development mode
#    writes files with Write and Edit whether or not a sentence says so. Each
#    recipe's `requires:` line names the built-ins its mode needs. Every one
#    must be on the mode file's `tools:` line, and every built-in on the
#    `tools:` line must be in `requires:`. A recipe without one fails.
BUILTINS='Read|Write|Edit|Grep|Glob|Bash|Agent|Skill'

# The reference files a text reads, one path per line, from the plugin root:
# ${CLAUDE_PLUGIN_ROOT}/references/... anywhere, and `references/...` in
# backticks, which in a skill's SKILL.md or in a file of its references/ folder
# names that skill's own references/ folder. A full skills/... path is cited for
# its reasons, never read, so it is not one.
refs_of() {
  local file="$1" base="references"
  case "$file" in
    */skills/*) base="skills/$(printf '%s' "$file" | sed 's|.*/skills/\([^/]*\)/.*|\1|')/references" ;;
  esac
  grep -oE '\$\{CLAUDE_PLUGIN_ROOT\}/references/[A-Za-z0-9_./-]+\.md' "$file" | sed 's|^\${CLAUDE_PLUGIN_ROOT}/||'
  grep -oE '`references/[A-Za-z0-9_./-]+\.md' "$file" | sed "s|^\`references/|$base/|"
  return 0
}

# A clause that forbids a write tool, struck out of a line so the rest of the
# line still counts: a negation word, then the forbidden tool within the same
# clause. The clause ends at punctuation or a backtick, so "If the file does not
# exist, use `Write` to create it" keeps its call.
#
# POSIX ERE only, because macOS runs this under BSD sed and CI under GNU sed. BSD
# sed has no \b, so a \b here strikes nothing on a Mac and strikes in CI. The
# word boundary is spelled as a non-letter or the line start, kept by \1.
FORBID='(^|[^A-Za-z])([Nn]o|[Nn]ever|[Nn]ot|[Ww]ithout)[[:space:]][^.,;:!?`]{0,30}(`?(Write|Edit|NotebookEdit)`?(/`?(Write|Edit)`?)?|write tool)'

# The tools the text on stdin calls for, one per line. $1 is the mode's
# preloaded skills, one per line, which need no Skill tool.
tools_called() {
  local text sentences preloaded="$1"
  text="$(sed -E "s#$FORBID#\\1#g")"
  sentences="$(printf '%s\n' "$text" | tr '\n' ' ' | awk '{ gsub(/\. /, ".\n"); print }')"
  printf '%s\n' "$text" | grep -oE 'mcp__[A-Za-z0-9_-]+__[A-Za-z0-9_]+' || true
  printf '%s\n' "$text" | grep -oE "\`($BUILTINS)\`|(use|using|call|calling) the ($BUILTINS) tool" \
    | grep -oE "$BUILTINS" || true
  printf '%s\n' "$text" | grep -q 'subagent_type' && echo Agent
  printf '%s\n' "$text" | grep -qE '^```bash|`(git|gh|jq|rg) [^`]+`' && echo Bash
  printf '%s\n' "$text" | instructs_search && echo mcp__plugin_workbench-core_memory__search
  printf '%s\n' "$sentences" | grep -i 'read' | grep -q 'top-lessons' && echo mcp__plugin_workbench-core_memory__read
  printf '%s\n' "$sentences" | grep -iE '(^|[^a-z])(use|uses|using|via|follow|follows|invoke|load|format|formatted)([^a-z]|$)' \
    | grep -oE '/[a-z][a-z0-9-]*:[a-z][a-z0-9-]*' | sed 's|^/||' | sort -u \
    | while IFS= read -r skill; do
        printf '%s\n' "$preloaded" | grep -Fqx "$skill" || echo Skill
      done
  return 0
}

# The forbid strike, probed on whichever sed runs this: BSD sed on a Mac, GNU
# sed in CI. Each probe line pins one reading, and the verdicts must be the same
# under both.
#   1. A tool named beside a prohibition still counts (Holmes's Agent grant).
#   2. A backticked forbidden tool is struck, so it is not counted.
#   3. A real call after an unrelated negation, past a comma, survives.
forbid_probe() { # forbid_probe <label> <line> <tool> <want: counted|struck>
  local got
  if printf '%s\n' "$2" | tools_called '' | grep -qx "$3"; then got=counted; else got=struck; fi
  if [ "$got" = "$4" ]; then
    PASS=$((PASS + 1)); echo "  ✅ forbid strike: $1"
  else
    FAIL=$((FAIL + 1)); echo "  ❌ forbid strike: $1 — $3 is $got, want $4"
  fi
}
forbid_probe "a tool beside a prohibition still counts" \
  '- `Agent` — dispatch the lenses. Never give a sub-agent a write tool. You have no Write/Edit.' Agent counted
forbid_probe "a backticked forbidden tool is struck" 'You have no `Write`.' Write struck
forbid_probe "a backticked pair after a negation is struck" 'It is never `Write`/`Edit` here.' Edit struck
forbid_probe "a real call after an unrelated negation survives" \
  'If the file does not exist, use `Write` to create it.' Write counted

modes=0
for file in "$DIR"/*.md; do
  grep -q '^# Composed by bin/compose-agents.sh' "$file" || continue
  modes=$((modes + 1))
  mode="$(basename "$file" .md)"
  frontmatter="$(awk 'NR==1 && $0=="---"{f=1;next} f && $0=="---"{exit} f{print}' "$file")"
  granted="$(printf '%s\n' "$frontmatter" | grep -E '^tools:' | sed 's/^tools://' | tr ',' '\n' \
    | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
  preloaded="$(printf '%s\n' "$frontmatter" | grep -E '^skills:' | sed 's/^skills://' | tr ',' '\n' \
    | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep . || true)"

  # The body, then each preloaded skill and every reference, transitively.
  called="$(awk 'b{print} $0=="---"{n++; if(n==2)b=1}' "$file" | tools_called "$preloaded")"
  queue="$(refs_of "$file"; printf '%s\n' "$preloaded" | sed -n 's|^workbench-dev-team:\(.*\)|skills/\1/SKILL.md|p')"
  seen=""
  while [ -n "$queue" ]; do
    ref="$(printf '%s\n' "$queue" | head -1)"
    queue="$(printf '%s\n' "$queue" | sed 1d)"
    case " $seen " in *" $ref "*) continue ;; esac
    seen="$seen $ref"
    if [ ! -f "$DIR/../$ref" ]; then
      FAIL=$((FAIL + 1)); echo "  ❌ $mode — reads $ref, which does not exist"; continue
    fi
    called="$called
$(tools_called "$preloaded" < "$DIR/../$ref")"
    queue="$(printf '%s\n%s\n' "$queue" "$(refs_of "$DIR/../$ref" | sed "s|^$DIR/../||")" | grep . || true)"
  done

  # The recipe's stated set of built-ins.
  recipe="$(sed -n 's|^# Composed by bin/compose-agents.sh from agents/[a-z-]*\.md and \([^ ]*\.recipe\)\..*|\1|p' "$file")"
  required="$(sed -n 's/^requires://p' "$DIR/../$recipe" 2>/dev/null | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep . || true)"
  if [ -z "$required" ]; then
    FAIL=$((FAIL + 1)); echo "  ❌ $mode — its recipe ${recipe:-(none found)} states no requires: line"
  fi

  # Every built-in on the tools line must be in requires:, so no tool there is
  # protected by detection alone, which finds no Write or Edit for Watson and no
  # built-in outside BUILTINS. Dropping a tool takes an edit of both lines.
  unrequired=""
  while IFS= read -r tool; do
    case "$tool" in ''|mcp__*) continue ;; esac
    printf '%s\n' "$required" | grep -Fqx "$tool" || unrequired="$unrequired $tool"
  done <<EOF
$granted
EOF
  if [ -n "$unrequired" ]; then
    FAIL=$((FAIL + 1))
    echo "  ❌ $mode — its tools: line holds built-ins its recipe's requires: line does not name:"
    for m in $unrequired; do echo "       • $m"; done
  fi

  missing=""
  while IFS= read -r tool; do
    [ -n "$tool" ] || continue
    printf '%s\n' "$granted" | grep -Fqx "$tool" || missing="$missing $tool"
  done <<EOF
$(printf '%s\n%s\n' "$called" "$required" | sort -u)
EOF
  if [ -z "$missing" ]; then
    PASS=$((PASS + 1))
    echo "  ✅ $mode — holds every tool its recipe requires and its text, skills and references ($(printf '%s' "$seen" | wc -w | tr -d ' ')) call for"
  else
    FAIL=$((FAIL + 1))
    echo "  ❌ $mode — its recipe requires, or its text calls for, tools its tools: line lacks:"
    for m in $missing; do echo "       • $m"; done
  fi
done
if [ "$modes" -ge 6 ]; then
  PASS=$((PASS + 1)); echo "  ✅ $modes composed mode files checked"
else
  FAIL=$((FAIL + 1)); echo "  ❌ only $modes composed mode files found, want 6"
fi

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
