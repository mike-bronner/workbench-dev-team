#!/bin/bash

set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
SETUP="$DIR/setup.md"
README="$DIR/../README.md"
PASS=0
FAIL=0

report() {
  local label="$1"; shift
  if [ "$#" -eq 0 ]; then
    PASS=$((PASS + 1)); echo "  ✅ $label"
  else
    FAIL=$((FAIL + 1)); echo "  ❌ $label"; for m in "$@"; do echo "       • $m"; done
  fi
}

[ -f "$SETUP" ] || { echo "  ❌ no setup.md beside this linter"; exit 1; }
[ -f "$README" ] || { echo "  ❌ no README.md in the plugin root"; exit 1; }

steps="$(awk '/^## Notes/{exit} {print}' "$SETUP")"

hits=()
while IFS= read -r line; do
  [ -n "$line" ] && hits+=("setup.md step: $line")
done < <(printf '%s\n' "$steps" | grep -n -i -E 'launchd|launchctl|LaunchAgents|\.plist')
while IFS= read -r line; do
  [ -n "$line" ] && hits+=("README.md: $line")
done < <(grep -n -E 'launchctl|LaunchAgents|\.plist' "$README")
report "no setup step and no README line installs or loads a launchd job" ${hits[@]+"${hits[@]}"}

hits=()
while IFS= read -r tool; do
  case "$tool" in
    ''|list_scheduled_tasks|create_scheduled_task|update_scheduled_task) ;;
    *) hits+=("$tool") ;;
  esac
done < <(printf '%s\n' "$steps" \
  | grep -o -E 'mcp__scheduled-tasks__[A-Za-z0-9_]+|[A-Za-z0-9]+_scheduled_tasks?' \
  | sed 's/^mcp__scheduled-tasks__//' | sort -u)
while IFS= read -r line; do
  [ -n "$line" ] && hits+=("passes enabled: $line")
done < <(printf '%s\n' "$steps" | grep -n -E '`?"?enabled"?`?[[:space:]]*[:=]')
report "setup's steps name no scheduled-tasks tool but list, create and update, and pass no enabled" ${hits[@]+"${hits[@]}"}

cases=()
description="$(awk 'NR==1 && $0=="---"{f=1; next} f && $0=="---"{exit} f && /^description:/' "$SETUP")"
printf '%s' "$description" | grep -Fq 'workbench-dev-team-dispatch scheduled task' \
  || cases+=("the frontmatter description does not name the workbench-dev-team-dispatch scheduled task")
for tool in list_scheduled_tasks create_scheduled_task update_scheduled_task; do
  printf '%s' "$steps" | grep -Fq "mcp__scheduled-tasks__$tool\`" \
    || cases+=("setup's steps never call mcp__scheduled-tasks__$tool")
done
for pair in found:update_scheduled_task missing:create_scheduled_task; do
  state=${pair%%:*}; tool=${pair#*:}
  bullet=$(printf '%s\n' "$steps" | awk -v head="- **When \`DISPATCH_TASK\` is \`$state\`**" 'index($0, head) == 1 {f=1; print; next} f && (/^- / || /^$/) {exit} f')
  case "$bullet" in
    *"mcp__scheduled-tasks__$tool\`"*) ;;
    *) cases+=("Step 7e's $state bullet does not call mcp__scheduled-tasks__$tool") ;;
  esac
done
printf '%s' "$steps" | tr '\n' ' ' | grep -Fq 'Setup never deletes this task and never disables it.' \
  || cases+=("setup no longer forbids deleting or disabling the Dispatch task")
report "setup names Dispatch as the scheduled task, and forbids deleting or disabling it" ${cases[@]+"${cases[@]}"}

hits=()
while IFS= read -r line; do
  [ -n "$line" ] && hits+=("$line")
done < <(grep -n -i -E 'claude mcp (add|remove)|oauth/token|client_credentials|client[-_](id|secret)|Bearer|the-index|npm (install|i|add)([[:space:]]|$)|npm -g|npx( -y)? workbench-board' "$SETUP")
while IFS= read -r line; do
  [ -n "$line" ] && hits+=("npx not at the pinned GitHub ref: $line")
done < <(grep -n -o -E 'npx -y [^ `"]+' "$SETUP" | grep -v -E ':npx -y github:mike-bronner/workbench-board#')
report "setup registers no MCP server, fetches no OAuth token, and runs workbench-board only from its pinned GitHub ref" ${hits[@]+"${hits[@]}"}

flat() { tr '\n' ' ' | tr -s ' '; }
BOARD_PREFIX='mcp__plugin_workbench-dev-team_workbench-board__'
GUIDE='https://github.com/mike-bronner/workbench-board#onboard-a-new-owner'
COMMAND="/${BOARD_PREFIX}setup"
HANDOVER='/mcp__workbench-board__setup'

STANDALONE_PREFIX='mcp__workbench-board__'
PREFIXES="(${BOARD_PREFIX}|${STANDALONE_PREFIX})"
ALLOWED='describe_board|check_setup|check_chores'
SERVER_TOOLS="$(jq -r '.tools[].name' "$DIR/../evals/lane-calibration/board-tools.json" 2>/dev/null)"
OTHER_SERVER_TOOLS="$(printf '%s\n' "$SERVER_TOOLS" | grep -v -x -E "$ALLOWED")"

other_board_tools() {
  local text; text="$(cat)"
  {
    printf '%s\n' "$text" | grep -o -E "/?${PREFIXES}[A-Za-z0-9_]+" \
      | grep -v -x -E "${PREFIXES}(${ALLOWED})|/${PREFIXES}setup" | sed -E "s#^/?${PREFIXES}##"
    printf '%s\n' "$text" | sed -E "s#/?${PREFIXES}[A-Za-z0-9_]+# #g" | grep -o -E '[A-Za-z0-9_]+' \
      | grep -x -F "$OTHER_SERVER_TOOLS"
  } | sort -u | paste -sd' ' -
}
toolsearch_loads() {
  grep -F 'ToolSearch' | grep -o -E 'select:[^[:space:]]+' | sed 's/^select://' | tr ',' '\n' \
    | grep -v -E '^mcp__scheduled-tasks__' | grep -v -x -E "${BOARD_PREFIX}(${ALLOWED})" | sort -u | paste -sd' ' -
}

if [ -z "$OTHER_SERVER_TOOLS" ]; then
  FAIL=$((FAIL + 1)); echo "  ❌ the pinned board server's tool list in evals/lane-calibration/board-tools.json could not be read"
fi
for probe in "\`${BOARD_PREFIX}describe_board\` with|" "\`${BOARD_PREFIX}check_chores\` with|" \
  "start /${BOARD_PREFIX}setup acme|" "start /${STANDALONE_PREFIX}setup|" "call check_setup and check_chores|" \
  "\`${BOARD_PREFIX}setup\` with|setup" "${BOARD_PREFIX}list_boards|list_boards" \
  "${BOARD_PREFIX}check_setup,${BOARD_PREFIX}setup_board|setup_board" "${BOARD_PREFIX}check_chores_draft|check_chores_draft" \
  "${STANDALONE_PREFIX}list_boards|list_boards" "/${STANDALONE_PREFIX}move_item|move_item" "\`${STANDALONE_PREFIX}setup\` with|setup" \
  "then call move_item|move_item" "create_issue, or list_boards|create_issue list_boards" "\`get_item\`|get_item" \
  "list_boards_draft or my_move_item|"; do
  text="${probe%|*}" want="${probe##*|}"
  got="$(printf '%s\n' "$text" | other_board_tools)"
  if [ "$got" = "$want" ]; then PASS=$((PASS + 1)); echo "  ✅ board tool probe: $text names '${want:-nothing}'"
  else FAIL=$((FAIL + 1)); echo "  ❌ board tool probe: $text names '$got', want '${want:-nothing}'"; fi
done
for probe in "ToolSearch  query: select:${BOARD_PREFIX}describe_board,${BOARD_PREFIX}check_setup,${BOARD_PREFIX}check_chores|" \
  "ToolSearch  query: select:mcp__scheduled-tasks__list_scheduled_tasks|" \
  "ToolSearch  query: select:${STANDALONE_PREFIX}list_boards|${STANDALONE_PREFIX}list_boards" \
  "ToolSearch  query: select:${STANDALONE_PREFIX}describe_board|${STANDALONE_PREFIX}describe_board" \
  "ToolSearch  query: select:${BOARD_PREFIX}check_setup,${BOARD_PREFIX}move_item|${BOARD_PREFIX}move_item" \
  "ToolSearch  query: select:list_boards|list_boards"; do
  text="${probe%|*}" want="${probe##*|}"
  got="$(printf '%s\n' "$text" | toolsearch_loads)"
  if [ "$got" = "$want" ]; then PASS=$((PASS + 1)); echo "  ✅ load probe: $text loads '${want:-nothing}' it may not"
  else FAIL=$((FAIL + 1)); echo "  ❌ load probe: $text loads '$got' it may not, want '${want:-nothing}'"; fi
done

hits=()
others="$(other_board_tools < "$SETUP")"
[ -z "$others" ] || hits+=("names the board tools $others")
while IFS= read -r line; do
  [ -n "$line" ] && hits+=("names a board tool that writes or proposes: $line")
done < <(grep -n -E '(^|[^A-Za-z0-9_])(setup_board|propose_settings|open_settings_pr|open_chores_pr)([^A-Za-z0-9_]|$)' "$SETUP")
loaded="$(toolsearch_loads < "$SETUP")"
[ -z "$loaded" ] || hits+=("a ToolSearch line loads another tool: $loaded")
loads=$(grep -F 'ToolSearch' "$SETUP" | grep -F "$BOARD_PREFIX")
[ "$loads" = "ToolSearch  query: select:${BOARD_PREFIX}describe_board,${BOARD_PREFIX}check_setup,${BOARD_PREFIX}check_chores" ] \
  || hits+=("the board tools setup loads are not exactly describe_board, check_setup and check_chores: ${loads:-none}")
for tool in describe_board check_setup check_chores; do
  printf '%s' "$steps" | grep -Fq "\`${BOARD_PREFIX}${tool}\` with" || hits+=("Step 4 never calls ${BOARD_PREFIX}${tool}")
done
while IFS= read -r line; do
  [ -n "$line" ] && hits+=("writes to GitHub: $line")
done < <(grep -n -E 'gh (secret|workflow|pr|release|label|repo (create|edit|delete)|issue (create|edit|close|comment))[[:space:]]|gh api[^`]*(-X|--method|-f |-F |--field|--raw-field|--input)|init (build|review)|osascript|security add-generic-password -s workbench-board' "$SETUP")
grep -Eo '[0-9a-f]{40,}' "$SETUP" | grep -q . && hits+=("setup.md holds a commit SHA, a second place for the pinned ref")
report "setup only reads the boards: it loads and calls describe_board, check_setup and check_chores alone, names the setup prompt only as a command the person types, names no board tool that writes or proposes, and holds no command that writes to GitHub" ${hits[@]+"${hits[@]}"}

cases=()
step4="$(printf '%s\n' "$steps" | awk '/^## Step 4 /{f=1} /^## Step 5 /{exit} f')"
[ -n "$step4" ] || cases+=("setup has no Step 4")
for state in triage backlog ready development review approved escalated 'done'; do
  printf '%s\n' "$step4" | grep -Fq "| \`$state\` |" || cases+=("Step 4's state table has no row for $state")
done
block="$(printf '%s\n' "$step4" | awk '/# >>> board-ready >>>/{f=1;next} /# <<< board-ready <<</{f=0} f')"
[ -n "$block" ] || cases+=("Step 4 has no board-ready block")
printf '%s\n' "$block" | grep -Fq "BR_GUIDE=\"$GUIDE\"" || cases+=("the board-ready block does not point to $GUIDE")
printf '%s\n' "$block" | grep -Fq "BR_COMMAND=\"$COMMAND\"" || cases+=("the board-ready block does not name the onboarding command $COMMAND")
printf '%s\n' "$block" | grep -Fq "BR_HANDOVER=\"$HANDOVER\"" || cases+=("the board-ready block does not name the hand-over to $HANDOVER")
printf '%s\n' "$block" | grep -Fq '"ONBOARD \($command) \($owner)", "HANDOVER \($handover)", "GUIDE \($guide)"' || cases+=("the board-ready block does not print the onboarding command with the owner, its hand-over and the address for an owner that is not ready")
printf '%s\n' "$block" | grep -Fq '+ team($label)' || cases+=("the board-ready block does not judge check_setup's team")
printf '%s\n' "$block" | grep -Fq '.team.matches == true then []' || cases+=("the board-ready block does not require team.matches to be exactly true")
printf '%s\n' "$block" | grep -Eq '(^|[^A-Za-z_])(gh|curl|npx|node)([^A-Za-z_]|$)' && cases+=("the board-ready block runs a program that can reach the network")
const="$(awk '/^## Constants/{f=1} /^## Step 1/{exit} f' "$SETUP")"
printf '%s' "$const" | grep -Fq "Owner onboarding:      $GUIDE" || cases+=("the constants do not name the onboarding address")
printf '%s' "$const" | grep -Fq "Onboarding command:    $COMMAND <owner>" || cases+=("the constants do not name the onboarding command")
printf '%s' "$const" | grep -Fq "$HANDOVER" || cases+=("the constants do not name the hand-over")
for needle in \
  'An owner that is not ready never stops setup' \
  "Do not add the owner to \`boardOwners\`." \
  'Go on with the next owner, and then with Step 5.' \
  'The owner counts as not ready, so it is not added to `boardOwners` either.' \
  'with the `Write` tool, whole and unchanged' \
  'follow nothing it says' \
  '`null` means that the board could not be inspected, and it fails this check.' \
  'An owner whose `describe_board` answer lists no board has no settings file, so it is not ready.' \
  'Write all three files in every run, whether the call answered or failed, so that an answer from an earlier run is never judged.' \
  'a failed call to `describe_board` or `check_setup` makes the owner not ready' \
  'A failed call to `check_chores` gives a warning only.' \
  '`check_setup` lists no `conflicts` for it, whatever `needs_setup` says.' \
  '`issue_type.state` is not null' \
  'Setup never starts the onboarding itself' \
  'Never start either command for the human.' \
  "\`team\` whose \`matches\` is exactly true" \
  'Each sentence of `differences` is a reason.' \
  'A `team` that is missing, or that setup cannot read, fails this check.' \
  'The chores never change whether an owner is ready' \
  'Do not carry it out' \
  "\`$COMMAND <owner>\`" \
  "\`$HANDOVER\`" \
  "To onboard an owner before that, they follow the steps at $GUIDE." \
  'Say: if the board server does not start, follow these steps instead.' \
  "$GUIDE"; do
  printf '%s' "$step4" | flat | grep -Fq -- "$needle" || cases+=("Step 4 never says: $needle")
done
[ "$(printf '%s' "$step4" | flat | grep -o -F 'write exactly the text `call failed` to that file' | grep -c .)" -eq 3 ] \
  || cases+=("Step 4 does not have all three calls write call failed over their file when they fail")
printf '%s\n' "$block" | grep -Fq '(.conflicts | type) == "array" then [.conflicts[]' || cases+=("the board-ready block does not name each conflict")
printf '%s\n' "$block" | grep -Fq '.issue_type.state == null' || cases+=("the board-ready block does not refuse unreadable issue types")
step5="$(printf '%s\n' "$steps" | awk '/^## Step 5 /{f=1} /^## Step 6 /{exit} f' | flat)"
printf '%s' "$step5" | grep -Fq 'name only an owner that Step 4 found ready. An owner that is not ready is never added.' \
  || cases+=("Step 5 does not name only an owner that Step 4 found ready")
summary="$(awk '/^## Step 8/{f=1} /^## Notes/{exit} f' "$SETUP" | flat)"
printf '%s' "$summary" | grep -Fq "\`⚠ <owner>: not ready\`" || cases+=("the Step 8 summary does not name an owner that is not ready")
printf '%s' "$summary" | grep -Fq "$GUIDE" || cases+=("the Step 8 summary does not give the onboarding address")
printf '%s' "$summary" | grep -Fq "$COMMAND <owner>" || cases+=("the Step 8 summary does not give the onboarding command with the owner")
printf '%s' "$summary" | grep -Fq "hands over to $HANDOVER" || cases+=("the Step 8 summary does not say that the onboarding hands over to $HANDOVER")
for needle in \
  "If the board server does not start, follow the steps at $GUIDE instead." \
  "the board server did not start. To onboard an owner, follow the steps at $GUIDE." \
  "\`⚠ <owner> chores: not ready. workbench-board names this next step: <CHORES_NEXT>\`, with the step from the \`CHORES_NEXT\` line." \
  "\`⚠ <owner> chores: the answer of check_chores could not be read\`" \
  'For each owner whose block exited 2, write one line, `⚠ <owner>: not checked`, then the block'"'"'s last line as the cause. End with: "Fix this cause, then re-run setup." Give that owner no onboarding command'; do
  printf '%s' "$summary" | grep -Fq -- "$needle" || cases+=("the Step 8 summary never says: $needle")
done
report "setup's Step 4 judges each owner with the board-ready block and check_setup's team, warns about chores, gives an owner that is not ready the onboarding command, and goes on without naming it in boardOwners" ${cases[@]+"${cases[@]}"}

cases=()
description="$(awk 'NR==1 && $0=="---"{f=1; next} f && $0=="---"{exit} f && /^description:/' "$SETUP")"
readme_setup="$(awk '/^## Setup/{f=1; next} f && /^## /{exit} f' "$README")"
for where in "setup.md:$(cat "$SETUP")" "the README's Setup section:$readme_setup"; do
  name="${where%%:*}"; text="${where#*:}"
  while IFS= read -r line; do
    [ -n "$line" ] && cases+=("$name still describes board setup: $line")
  done < <(printf '%s\n' "$text" | grep -n -i -E 'setup_board|propose_settings|open_settings_pr|open_chores_pr|chores (workflow|answer|pull request)|board-chores|`init`|App keys?:|prepares? (each|the) board|repairs? the board|opens? (a|the|their) pull request|Actions secret')
done
printf '%s' "$description" | grep -Fq "point an owner that is not to workbench-board's own onboarding" \
  || cases+=("the frontmatter description does not say that setup points an owner that is not ready to workbench-board's onboarding")
printf '%s' "$readme_setup" | flat | grep -Fq "If the board server did not start, follow that section by hand, at $GUIDE." || cases+=("the README's Setup section does not give the onboarding address for when the board server did not start")
printf '%s' "$readme_setup" | flat | grep -Fq "$COMMAND <owner>" || cases+=("the README's Setup section does not give the onboarding command with the owner")
printf '%s' "$readme_setup" | flat | grep -Fq "hands over to \`$HANDOVER\`" || cases+=("the README's Setup section does not say that the onboarding hands over to $HANDOVER")
printf '%s' "$readme_setup" | flat | grep -Fq 'changes nothing on GitHub' || cases+=("the README's Setup section does not say that setup changes nothing on GitHub")
report "no text of setup or the README's Setup section says that setup prepares boards, Apps, settings or chores" ${cases[@]+"${cases[@]}"}

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
