#!/bin/bash

set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); echo "  ✅ $1"; }
bad() { FAIL=$((FAIL + 1)); echo "  ❌ $1"; }
MARKED='def holmes_marked: ([(.body // "") | split("\n")[] | gsub("^\\s+|\\s+$"; "") | select(. != "")] | last) == "<!-- workbench-board:role=holmes -->";'
ROLE_MARKED='def role_marked: ([(.body // "") | split("\n")[] | gsub("^\\s+|\\s+$"; "") | select(. != "")] | last // "") | test("^<!-- workbench-board:role=[a-z]+ -->$");'

for rel in agents/holmes.md agents/holmes-board.md; do
  file="$ROOT/$rel"
  [ -f "$file" ] || { bad "$rel — missing"; continue; }
  reads=$(grep -c 'gh api --paginate' "$file")
  [ "$reads" -ge 1 ] && ok "$rel has $reads paginated gh reads" || bad "$rel — no paginated gh read found"
  while IFS= read -r line; do
    [[ $line =~ ^[[:space:]]*[A-Z_]+=\$\(gh\ api\ --paginate\ \"[^\"]*\"\)\ \|\|\ exit\ 2$ ]] \
      && ok "$rel captures and checks: ${line#"${line%%[![:space:]]*}"}" \
      || bad "$rel — a paginated read is not captured with '|| exit 2' before it is filtered: $line"
  done < <(grep 'gh api --paginate' "$file")
  filters=$(grep -c '<<< "\$[A-Z_]*_PAGES"' "$file")
  [ "$filters" -eq "$reads" ] && ok "$rel filters each of its $reads captured reads" \
    || bad "$rel — $reads paginated reads but $filters filters of captured pages"
  while IFS= read -r line; do
    [[ $line == *'|| exit 2' ]] && ok "$rel filters captured pages and stops on a bad page" \
      || bad "$rel — a filter of captured pages does not end in '|| exit 2': $line"
  done < <(grep '<<< "\$[A-Z_]*_PAGES"' "$file")
  grep -q 'If the read exits 2, gh failed on some page' "$file" \
    && ok "$rel says what the bounce read does after a failure" \
    || bad "$rel — the bounce read does not say what Holmes does when it exits 2"
  grep -q 'A failed read does not mean the PR has no strikes' "$file" \
    && ok "$rel says a failed strike read is not zero strikes" \
    || bad "$rel — the strike read does not say a failed read is not zero strikes"
  logins=$(grep -noE '[a-z0-9-]+\[bot\]' "$file" | head -1)
  [ -z "$logins" ] && ok "$rel names no hard-coded App login" \
    || bad "$rel — a hard-coded App login, where describe_board gives the login: $logins"
  keyed=$(grep -cF -- '--arg holmes "$HOLMES_LOGIN"' "$file")
  [ "$keyed" -ge 1 ] && ok "$rel keys $keyed review reads on HOLMES_LOGIN" \
    || bad "$rel — no review read keys on HOLMES_LOGIN"
  [ "$(grep -cF '.user.login? == $holmes' "$file")" -eq "$keyed" ] \
    && ok "$rel matches each keyed read's author against \$holmes" \
    || bad "$rel — a keyed read does not match its author against \$holmes"
  while IFS= read -r line; do
    [[ $line == *'.user.login? == $holmes and (.user.type? == "Bot" or holmes_marked)'* ]] \
      && ok "$rel takes a \$holmes match only from a Bot or a holmes-marked body" \
      || bad "$rel — a \$holmes match lacks the Bot-or-marker test, so a user login's own reviews count: $line"
  done < <(grep -F '.user.login? == $holmes' "$file")
  while IFS= read -r line; do
    [[ $line == *"$MARKED"* ]] && ok "$rel defines holmes_marked on the body's last non-empty line" \
      || bad "$rel — a keyed read does not define holmes_marked as the last non-empty line: $line"
  done < <(grep -F -e '--arg holmes "$HOLMES_LOGIN"' "$file")
  since=$(grep -cF 'SINCE=$(jq' "$file")
  [ "$(grep -F 'SINCE=$(jq' "$file" | grep -cF "$ROLE_MARKED")" -eq "$since" ] \
    && ok "$rel defines role_marked on the body's last non-empty line in each of its $since window starts" \
    || bad "$rel — the window start does not define role_marked as any role marker on the last non-empty line"
  mike=$(grep -cE '(author|user)\.login +== \$mike' "$file")
  [ "$(grep -cE '(author|user)\.login +== \$mike and \(role_marked \| not\)' "$file")" -eq "$mike" ] \
    && ok "$rel leaves role-marked entries out of each of its $mike reads of Mike's activity" \
    || bad "$rel — a read of Mike's activity counts a role-marked entry, so an agent acting as Mike resets the window"
  grep -nF '$ROLE_LOGINS' "$file" | head -1 | grep -q . \
    && bad "$rel — passes \$ROLE_LOGINS unquoted, which zsh neither splits nor leaves unglobbed" \
    || ok "$rel writes each role pair as its own quoted word"
  [ "$(grep -cF '[ -n "$HOLMES_LOGIN" ] || exit 2' "$file")" -eq "$keyed" ] \
    && ok "$rel stops each keyed read on an empty HOLMES_LOGIN" \
    || bad "$rel — a keyed read runs on an empty HOLMES_LOGIN, which counts no strikes"
  grep -qF "the \`holmes\` role's \`login\` is \`HOLMES_LOGIN\`" "$file" \
    && ok "$rel takes HOLMES_LOGIN from describe_board" \
    || bad "$rel — HOLMES_LOGIN does not come from describe_board"
done

pipeline="$ROOT/references/watson/board-mode-pipeline.md"
calls=$(grep -c 'bin/trusted-comments.sh" <repo> <issue_number>' "$pipeline")
[ "$calls" -ge 1 ] && ok "the pipeline reads trusted issue comments ($calls calls)" \
  || bad "the pipeline has no trusted-comments.sh call on the issue"
while IFS= read -r line; do
  [[ $line == *'bin/trusted-comments.sh" <repo> <issue_number> --no-issue-author'* ]] \
    && ok "the architecture-answer read gives the issue's author no trust" \
    || bad "the pipeline's trusted-comments.sh call lacks --no-issue-author: $line"
done < <(grep 'bin/trusted-comments.sh" <repo> <issue_number>' "$pipeline")
bullet="$(awk '/^- \*\*Architecture:\*\*/{f=1} f && /^- \*\*Tactical:\*\*/{exit} f{print}' "$pipeline" | tr '\n' ' ' | tr -s ' ')"
[[ $bullet == *'Take the newest comment in that list whose `created_at` is later than your own escalation comment.'* ]] \
  && ok "the Architecture bullet takes the newest trusted reply after the escalation" \
  || bad "the Architecture bullet does not say which trusted reply wins"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
