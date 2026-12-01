#!/usr/bin/env bash
set -u

REPO="${1:-}" PR="${2:-}" HOLMES="${3:-}"
login='^[A-Za-z0-9][A-Za-z0-9-]*(\[bot\])?$'
[[ "$REPO" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] && [[ "$PR" =~ ^[0-9]+$ ]] && [[ "$HOLMES" =~ $login ]] && [ $# -eq 3 ] \
  || { echo "usage: $0 <owner/repo> <pr_number> <holmes_login>" >&2; exit 2; }

MIKE="${HOLMES_STRIKE_LOGIN:-mikebronner}"
activity=$(gh pr view "$PR" -R "$REPO" --json comments,reviews) || exit 2
inline=$(gh api --paginate "repos/$REPO/pulls/$PR/comments?per_page=100") || exit 2
inline=$(jq -s '[.[] | if type == "array" then .[] else error("not a comment list") end]' <<< "$inline") || exit 2
reviews=$(gh api --paginate "repos/$REPO/pulls/$PR/reviews?per_page=100") || exit 2

jq -rs --argjson a "$activity" --argjson i "$inline" --arg mike "$MIKE" --arg holmes "$HOLMES" '
  def by_holmes: ([(.body // "") | split("\n")[] | gsub("^\\s+|\\s+$"; "") | select(. != "")] | last) == "<!-- workbench-board:role=holmes -->";
  def role_marked: ([(.body // "") | split("\n")[] | gsub("^\\s+|\\s+$"; "") | select(. != "")] | last // "") | test("^<!-- workbench-board:role=[a-z]+ -->$");
  ([ ($a.comments[] | select(.author.login == $mike and (role_marked | not)) | .createdAt),
     ($a.reviews[]  | select(.author.login == $mike and (role_marked | not)) | .submittedAt),
     ($i[]          | select(.user.login   == $mike and (role_marked | not)) | .created_at) ] | max // "") as $since
  | [ .[] | if type == "array" then .[] else error("not a review list") end
      | select(.user.login? == $holmes and (.user.type? == "Bot" or by_holmes))
      | select(.state == "CHANGES_REQUESTED") | select($since == "" or .submitted_at > $since) ]
  | length' <<< "$reviews" || exit 2
