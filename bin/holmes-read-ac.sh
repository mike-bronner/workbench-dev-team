#!/usr/bin/env bash
set -u

REPO="${1:-}" ISSUE="${2:-}"
[[ "$REPO" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] && [[ "$ISSUE" =~ ^[0-9]+$ ]] && [ $# -gt 2 ] \
  || { echo "usage: $0 <owner/repo> <issue_number> <role>=<login>..." >&2; exit 2; }
shift 2

issue=$(gh issue view "$ISSUE" -R "$REPO" --json body) || exit 2
comments=$(bash "$(dirname "$0")/app-comments.sh" "$REPO" "$ISSUE" "<!-- acceptance-criteria -->" "$@") || exit 2

ac=$(jq -r --arg external "${WORKBENCH_DEV_TEAM_EXTERNAL:-}" '[.[].body | select(split("\n")[0] | rtrimstr("\r") == "<!-- acceptance-criteria -->")] | last // empty
  | split("\n")[1:]
  | map(select(gsub("^\\s+|\\s+$"; "") | test("^(<sub>Written by the [a-z][a-z0-9-]* role through workbench-board\\.</sub>|<!-- workbench-board:role=[a-z][a-z0-9-]* -->)$") | not))
  | if $external == "1" then map(select(gsub("^\\s+|\\s+$"; "") | test("^(<!-- workbench:[a-z]+ -->|🤖 Generated with Claude Code)$") | not)) else . end
  | join("\n")' <<< "$comments") || exit 2
if [ -z "$ac" ]; then
  ac=$(jq -r '.body // ""' <<< "$issue" | awk '
    /^## Acceptance Criteria[[:space:]]*$/ { on = 1; print; next }
    on && /^#{1,2} / { exit }
    on { print }')
fi
[ -n "$(printf '%s' "$ac" | tr -d '[:space:]')" ] || exit 1
printf '%s\n' "$ac"
