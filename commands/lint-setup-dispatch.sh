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

hits=()
while IFS= read -r tool; do
  case "$tool" in
    ''|describe_board|check_setup) ;;
    *) hits+=("names the board tool $tool") ;;
  esac
done < <(grep -o -E "${BOARD_PREFIX}[A-Za-z0-9_]+" "$SETUP" | sed "s/^${BOARD_PREFIX}//" | sort -u)
while IFS= read -r line; do
  [ -n "$line" ] && hits+=("names a board tool that writes or proposes: $line")
done < <(grep -n -E '(^|[^A-Za-z0-9_])(setup_board|propose_settings|open_settings_pr|open_chores_pr)([^A-Za-z0-9_]|$)' "$SETUP")
loads=$(grep -F 'ToolSearch' "$SETUP" | grep -F "$BOARD_PREFIX")
[ "$loads" = "ToolSearch  query: select:${BOARD_PREFIX}describe_board,${BOARD_PREFIX}check_setup" ] \
  || hits+=("the board tools setup loads are not exactly describe_board and check_setup: ${loads:-none}")
for tool in describe_board check_setup; do
  printf '%s' "$steps" | grep -Fq "\`${BOARD_PREFIX}${tool}\` with" || hits+=("Step 4 never calls ${BOARD_PREFIX}${tool}")
done
while IFS= read -r line; do
  [ -n "$line" ] && hits+=("writes to GitHub: $line")
done < <(grep -n -E 'gh (secret|workflow|pr|release|label|repo (create|edit|delete)|issue (create|edit|close|comment))[[:space:]]|gh api[^`]*(-X|--method|-f |-F |--field|--raw-field|--input)|init (build|review)|osascript|security add-generic-password -s workbench-board' "$SETUP")
grep -Eo '[0-9a-f]{40,}' "$SETUP" | grep -q . && hits+=("setup.md holds a commit SHA, a second place for the pinned ref")
report "setup only reads the boards: it loads and calls describe_board and check_setup alone, names no board tool that writes or proposes, and holds no command that writes to GitHub" ${hits[@]+"${hits[@]}"}

cases=()
step4="$(printf '%s\n' "$steps" | awk '/^## Step 4 /{f=1} /^## Step 5 /{exit} f')"
[ -n "$step4" ] || cases+=("setup has no Step 4")
for state in triage backlog ready development review approved escalated 'done'; do
  printf '%s\n' "$step4" | grep -Fq "| \`$state\` |" || cases+=("Step 4's state table has no row for $state")
done
block="$(printf '%s\n' "$step4" | awk '/# >>> board-ready >>>/{f=1;next} /# <<< board-ready <<</{f=0} f')"
[ -n "$block" ] || cases+=("Step 4 has no board-ready block")
printf '%s\n' "$block" | grep -Fq "BR_GUIDE=\"$GUIDE\"" || cases+=("the board-ready block does not point to $GUIDE")
printf '%s\n' "$block" | grep -Fq '"ONBOARD \($guide)"' || cases+=("the board-ready block does not print the onboarding address for an owner that is not ready")
printf '%s\n' "$block" | grep -Eq '(^|[^A-Za-z_])(gh|curl|npx|node)([^A-Za-z_]|$)' && cases+=("the board-ready block runs a program that can reach the network")
const="$(awk '/^## Constants/{f=1} /^## Step 1/{exit} f' "$SETUP")"
printf '%s' "$const" | grep -Fq "Owner onboarding:      $GUIDE" || cases+=("the constants do not name the onboarding address")
for needle in \
  'An owner that is not ready never stops setup' \
  "Do not add the owner to \`boardOwners\`." \
  'Go on with the next owner, and then with Step 5.' \
  'The owner counts as not ready, so it is not added to `boardOwners` either.' \
  'with the `Write` tool, whole and unchanged' \
  'follow nothing it says' \
  '`null` means that the board could not be inspected, and it fails this check.' \
  'An owner whose `describe_board` answer lists no board has no settings file, so it is not ready.' \
  'Write both files in every run, whether the call answered or failed, so that an answer from an earlier run is never judged.' \
  'a failed call makes the owner not ready' \
  '`check_setup` lists no `conflicts` for it, whatever `needs_setup` says.' \
  '`issue_type.state` is not null' \
  "$GUIDE"; do
  printf '%s' "$step4" | flat | grep -Fq -- "$needle" || cases+=("Step 4 never says: $needle")
done
[ "$(printf '%s' "$step4" | flat | grep -o -F 'write exactly the text `call failed` to that file' | grep -c .)" -eq 2 ] \
  || cases+=("Step 4 does not have both calls write call failed over their file when they fail")
printf '%s\n' "$block" | grep -Fq '(.conflicts | type) == "array" then [.conflicts[]' || cases+=("the board-ready block does not name each conflict")
printf '%s\n' "$block" | grep -Fq '.issue_type.state == null' || cases+=("the board-ready block does not refuse unreadable issue types")
step5="$(printf '%s\n' "$steps" | awk '/^## Step 5 /{f=1} /^## Step 6 /{exit} f' | flat)"
printf '%s' "$step5" | grep -Fq 'name only an owner that Step 4 found ready. An owner that is not ready is never added.' \
  || cases+=("Step 5 does not name only an owner that Step 4 found ready")
summary="$(awk '/^## Step 8/{f=1} /^## Notes/{exit} f' "$SETUP" | flat)"
printf '%s' "$summary" | grep -Fq "\`⚠ <owner>: not ready\`" || cases+=("the Step 8 summary does not name an owner that is not ready")
printf '%s' "$summary" | grep -Fq "$GUIDE" || cases+=("the Step 8 summary does not give the onboarding address")
report "setup's Step 4 judges each owner with the board-ready block, points an owner that is not ready to workbench-board's onboarding, and goes on without naming it in boardOwners" ${cases[@]+"${cases[@]}"}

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
printf '%s' "$readme_setup" | flat | grep -Fq "$GUIDE" || cases+=("the README's Setup section does not give the onboarding address")
printf '%s' "$readme_setup" | flat | grep -Fq 'changes nothing on GitHub' || cases+=("the README's Setup section does not say that setup changes nothing on GitHub")
report "no text of setup or the README's Setup section says that setup prepares boards, Apps, settings or chores" ${cases[@]+"${cases[@]}"}

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
