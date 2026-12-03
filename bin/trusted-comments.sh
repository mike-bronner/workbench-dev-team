#!/usr/bin/env bash
set -u

REPO="${1:-}" NUMBER="${2:-}"
[[ "$REPO" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] && [[ "$NUMBER" =~ ^[0-9]+$ ]] \
  || { echo "usage: $0 <owner/repo> <issue_or_pr_number> [--no-issue-author] [--pr] [<role>=<login>]..." >&2; exit 2; }
shift 2
trust_author=1 pr=0
[ "${1:-}" = --no-issue-author ] && { trust_author=0; shift; }
[ "${1:-}" = --pr ] && { pr=1; shift; }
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

codeowners=
for path in .github/CODEOWNERS CODEOWNERS docs/CODEOWNERS; do
  if file=$(gh api "repos/$REPO/contents/$path"); then
    codeowners=$(jq -r 'if .type == "file" then .content | gsub("\\s"; "") | @base64d else error("not a file") end' <<< "$file") || exit 2
    break
  fi
  jq -e '.message == "Not Found"' <<< "$file" >/dev/null 2>&1 || exit 2
done

owners=()
while read -r owner; do
  if [[ "$owner" =~ ^[a-z0-9-]+$ ]]; then
    owners+=("$owner")
  elif [[ "$owner" =~ ^([a-z0-9_.-]+)/([a-z0-9_.-]+)$ ]]; then
    members=$(gh api --paginate "orgs/${BASH_REMATCH[1]}/teams/${BASH_REMATCH[2]}/members?per_page=100" --jq '.[].login') \
      || { echo "team @$owner: members unreadable, so it grants no trust" >&2; continue; }
    while read -r login; do [ -n "$login" ] && owners+=("$(tr '[:upper:]' '[:lower:]' <<< "$login")"); done <<< "$members"
  fi
done < <(sed -e 's/^[[:space:]]*#.*//' -e 's/[[:space:]]#.*//' <<< "$codeowners" \
  | awk '{ for (i = 2; i <= NF; i++) if ($i ~ /^@/) print tolower(substr($i, 2)) }' | sort -u)

author=
if [ "$trust_author" = 1 ]; then
  issue=$(gh api "repos/$REPO/issues/$NUMBER") || exit 2
  author=$(jq -r 'if type != "object" then error("not an issue")
    elif has("pull_request") or .user.type? != "User" then "" else .user.login // "" end' <<< "$issue") || exit 2
fi

pages=$(gh api --paginate "repos/$REPO/issues/$NUMBER/comments?per_page=100") || exit 2
if [ "$pr" = 1 ]; then
  inline=$(gh api --paginate "repos/$REPO/pulls/$NUMBER/comments?per_page=100") || exit 2
  reviews=$(gh api --paginate "repos/$REPO/pulls/$NUMBER/reviews?per_page=100") || exit 2
  reviews=$(jq -s '[.[] | if type == "array" then .[] else error("not a review list") end
    | select(.state? != "PENDING" and (.body // "") != "") | .created_at = .submitted_at]' <<< "$reviews") || exit 2
  pages=$(printf '%s\n%s\n%s' "$pages" "$inline" "$reviews")
fi
jq -s --arg author "$author" --arg me "$me" --args 'def board_role($named):
    (.user.login? // "") as $login | (.user.type? == "Bot") as $bot
    | select(.user.type? | IN("Bot", "User"))
    | (([(.body // "") | split("\n")[] | gsub("^\\s+|\\s+$"; "") | select(. != "")] | last // ""
        | capture("^<!-- workbench-board:role=(?<r>[a-z][a-z0-9-]*) -->$").r) // null) as $mark
    | [$named[] | select(.login != null and .login == $login)] as $mine
    | [$mine[] | select(if $mark != null then .role == $mark else $bot and ($mine | length) == 1 end)][0].role // empty;
  ($ARGS.positional | map(select(startswith("owner:")) | ltrimstr("owner:"))) as $owners
  | ($ARGS.positional | map(select(startswith("role:")) | ltrimstr("role:") | capture("^(?<role>[^=]+)(=(?<login>.+))?$"))) as $named
  | if ($named | map(.role) | unique | length) < ($named | length) then error("a role is named twice") else . end
  | [.[] | if type == "array" then .[] else error("not a comment list") end
  | (.user.login? // "") as $login
  | (if $me != "" and .user.type? == "User" and $login == $me
      then [(.body // "") | split("\n")[] | gsub("^\\s+|\\s+$"; "") | capture("^<!-- workbench:(?<a>[a-z]+) -->$").a] | unique
      else [] end) as $marks
  | ([board_role($named)][0]) as $role
  | if $marks != [] then
      ([$named[] | select(($marks | length) == 1 and .role == $marks[0])][0] // empty)
      | {author: (.login // ("workbench:" + .role)), role}
    elif $role != null then {author: $login, role: $role}
    else
      select(.user.type? == "User" and ($login == "mikebronner" or ($author != "" and $login == $author) or ($login | ascii_downcase | IN($owners[]))))
      | {author: .user.login}
    end
    + {created_at, body} + (if .path? then {path} else {} end)]' \
  "${@/#/role:}" "${owners[@]/#/owner:}" <<< "$pages" || exit 2
