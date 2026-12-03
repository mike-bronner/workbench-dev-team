#!/usr/bin/env bash
set -u

REPO="${1:-}" NUMBER="${2:-}" MARKER="${3:-}"
[[ "$REPO" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] && [[ "$NUMBER" =~ ^[0-9]+$ ]] && [ -n "$MARKER" ] && [ $# -gt 3 ] \
  || { echo "usage: $0 <owner/repo> <issue_or_pr_number> <marker> <role>=<login>..." >&2; exit 2; }
shift 3

external=0
[ "${WORKBENCH_DEV_TEAM_EXTERNAL:-}" = 1 ] && external=1
pair='^[a-z][a-z0-9-]*=[A-Za-z0-9][A-Za-z0-9-]*(\[bot\])?$'
for arg in "$@"; do
  [[ "$arg" =~ $pair ]] || { [ "$external" = 1 ] && [[ "$arg" =~ ^[a-z][a-z0-9-]*$ ]]; } \
    || { echo "$0: not a <role>=<login> pair: $arg" >&2; exit 2; }
done

me=
if [ "$external" = 1 ]; then
  me=$(gh api user --jq .login) || exit 2
  [[ "$me" =~ ^[A-Za-z0-9-]+$ ]] || { echo "$0: gh api user named no login" >&2; exit 2; }
fi

pages=$(gh api --paginate "repos/$REPO/issues/$NUMBER/comments?per_page=100") || exit 2
jq -s --arg marker "$MARKER" --arg me "$me" 'def board_role($named):
    (.user.login? // "") as $login | (.user.type? == "Bot") as $bot
    | select(.user.type? | IN("Bot", "User"))
    | (([(.body // "") | split("\n")[] | gsub("^\\s+|\\s+$"; "") | select(. != "")] | last // ""
        | capture("^<!-- workbench-board:role=(?<r>[a-z][a-z0-9-]*) -->$").r) // null) as $mark
    | [$named[] | select(.login != null and .login == $login)] as $mine
    | [$mine[] | select(if $mark != null then .role == $mark else $bot and ($mine | length) == 1 end)][0].role // empty;
  ($ARGS.positional | map(capture("^(?<role>[^=]+)(=(?<login>.+))?$"))) as $named
  | if ($named | map(.role) | unique | length) < ($named | length) then error("a role is named twice") else . end
  | [.[] | if type == "array" then .[] else error("not a comment list") end
  | select((.body // "") | startswith($marker))
  | (if $me != "" and .user.type? == "User" and (.user.login? // "") == $me
      then [.body | split("\n")[] | gsub("^\\s+|\\s+$"; "") | capture("^<!-- workbench:(?<a>[a-z]+) -->$").a] | unique
      else [] end) as $marks
  | if $marks != [] then
      ([$named[] | select(($marks | length) == 1 and .role == $marks[0])][0] // empty)
      | {author: (.login // ("workbench:" + .role)), role}
    else
      board_role($named) as $role | {author: .user.login, role: $role}
    end
    + {created_at, body}]' --args "$@" <<< "$pages" || exit 2
