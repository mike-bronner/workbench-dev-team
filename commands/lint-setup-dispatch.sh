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
done < <(grep -n -o -E 'npx -y [^ `"]+' "$SETUP" | grep -v -E ':npx -y (github:mike-bronner/workbench-board#|\$BA_PKG$)')
report "setup registers no MCP server, fetches no OAuth token, and runs workbench-board only from its pinned GitHub ref" ${hits[@]+"${hits[@]}"}

cases=()
for tool in describe_board check_setup setup_board propose_settings open_settings_pr; do
  printf '%s' "$steps" | grep -Fq "mcp__plugin_workbench-dev-team_workbench-board__$tool" \
    || cases+=("setup's steps never name mcp__plugin_workbench-dev-team_workbench-board__$tool")
done
for state in triage backlog ready development review approved escalated 'done'; do
  printf '%s\n' "$steps" | grep -Fq "| \`$state\` |" \
    || cases+=("setup's state table has no row for $state")
done
report "setup prepares the boards with workbench-board's tools, and maps all eight logical states" ${cases[@]+"${cases[@]}"}

cases=()
repair="$(printf '%s\n' "$steps" | awk '/^### 4e\./{f=1} /^### 4f\./{exit} f')"
[ -n "$repair" ] || cases+=("setup's steps have no 4e section")
for head in \
  '- **`workflows.status_setting` lists names.** Warn the human, and name each' \
  '- **`workflows.status_setting` is null.** The workflows could not be read.' \
  '- **`workflows.status_setting` is empty.** Say nothing about workflows. A' \
  '- **A board has no `workflows`.**'; do
  printf '%s\n' "$repair" | grep -Fq -- "$head" \
    || cases+=("4e has no bullet starting: $head")
done
for field in '`workflows.warning`' '`workflows.unmapped_columns`' '`workflows.error`'; do
  printf '%s' "$repair" | grep -Fq -- "$field" || cases+=("4e never reads $field")
done
printf '%s' "$repair" | tr '\n' ' ' | grep -Fq 'A workflow warning never stops Step 4.' \
  || cases+=("4e no longer says a workflow warning never stops Step 4")
summary="$(awk '/^## Step 8/{f=1} /^## Notes/{exit} f' "$SETUP")"
printf '%s' "$summary" | grep -Fq '`⚠ workflows that set Status:`' \
  || cases+=("the Step 8 summary does not repeat the workflow warning")
printf '%s' "$summary" | grep -Fq '`⚠ workflows not checked`' \
  || cases+=("the Step 8 summary does not say when the workflows were not checked")
report "setup's 4e shows check_setup's status-setting workflows as a warning, and nothing when there are none" ${cases[@]+"${cases[@]}"}

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
