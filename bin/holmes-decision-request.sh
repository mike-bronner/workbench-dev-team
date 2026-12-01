#!/usr/bin/env bash
set -u

REPO="${1:-}" PR="${2:-}"
[[ "$REPO" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] && [[ "$PR" =~ ^[0-9]+$ ]] && [ $# -gt 2 ] \
  || { echo "usage: $0 <owner/repo> <pr_number> <role>=<login>..." >&2; exit 2; }
shift 2

size=$(gh pr view "$PR" -R "$REPO" --json additions,deletions) || exit 2
asks=$(bash "$(dirname "$0")/app-comments.sh" "$REPO" "$PR" "<!-- watson-blocked: tactical -->" "$@") || exit 2
jq -r --argjson asks "$asks" \
  'if ($asks | map(select(.role == "watson")) | length > 0) and ((.additions + .deletions) < 5) then "decision-request" else "review" end' <<< "$size" || exit 2
