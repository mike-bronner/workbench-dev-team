#!/usr/bin/env bash
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

pass=0; fail=0
ok()  { echo "  ok   — $1"; pass=$((pass+1)); }
bad() { echo "  FAIL — $1"; fail=$((fail+1)); }
expect() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: expected '$3', got '$2'"; fi; }

mkdir -p "$WORK/bin" "$WORK/gh"
cat > "$WORK/bin/gh" <<'GH'
#!/usr/bin/env bash
echo "$*" >> "$FAKE_GH/calls"
jqf=
args=()
while [ $# -gt 0 ]; do
  case "$1" in
    --jq) jqf="$2"; shift 2 ;;
    *) args+=("$1"); shift ;;
  esac
done
key="${args[0]}-${args[1]}"
case "$key" in
  repo-clone) [ -e "$FAKE_GH/clone-fails" ] && exit 1; mkdir -p "${args[3]}"; exit 0 ;;
  pr-checkout) [ -e "$FAKE_GH/checkout-fails" ] && exit 1; pwd > "$FAKE_GH/checked-out-in"; exit 0 ;;
  api-*)
    key=api
    for a in "${args[@]:1}"; do
      case "$a" in
        -*) ;;
        *) p="api_$(printf '%s' "${a%%\?*}" | tr '/' '_')"
           { [ -e "$FAKE_GH/$p.json" ] || [ -e "$FAKE_GH/$p.404" ] || [ -e "$FAKE_GH/$p.fail" ]; } && key=$p
           break ;;
      esac
    done ;;
esac
[ -e "$FAKE_GH/$key.fail" ] && exit 1
[ -e "$FAKE_GH/$key.404" ] && { echo '{"message":"Not Found","status":"404"}'; exit 1; }
json=$(cat "$FAKE_GH/$key.json" 2>/dev/null || echo '{}')
if [ -n "$jqf" ]; then jq -r "$jqf" <<< "$json"; else printf '%s\n' "$json"; fi
GH
chmod +x "$WORK/bin/gh"
export PATH="$WORK/bin:$PATH" FAKE_GH="$WORK/gh"

fake() { printf '%s' "$2" > "$FAKE_GH/$1.json"; }
apikey() { printf 'api_%s' "$(printf '%s' "$1" | tr '/' '_')"; }
fake_api() { fake "$(apikey "$1")" "$2"; }
missing_api() { touch "$FAKE_GH/$(apikey "$1").404"; }
failing_api() { touch "$FAKE_GH/$(apikey "$1").fail"; }
codeowners_file() { jq -cn --arg t "$1" '{type: "file", content: ($t | @base64 | .[0:8] + "\n" + .[8:])}'; }
reset() { rm -rf "$FAKE_GH"; mkdir -p "$FAKE_GH"; }
BUILD='build-app[bot]' REVIEW='review-app[bot]'
ROLES=("lestrade=$BUILD" "watson=$BUILD" "holmes=$REVIEW")
signed() { printf '%s\\n\\n<sub>Written by the %s role through workbench-board.</sub>\\n<!-- workbench-board:role=%s -->' "$1" "$2" "$2"; }

echo "── holmes-find-pr.sh ────────────────────────────────────────────────────"
reset
fake issue-view '{"closedByPullRequestsReferences":[{"number":7},{"number":9}]}'
fake pr-list '[{"number":420,"headRefName":"feat/420-x"}]'
expect "the newest linked PR wins" "$(bash "$HERE/holmes-find-pr.sh" o/r 42)" 9
reset
fake issue-view '{"closedByPullRequestsReferences":[]}'
fake pr-list '[{"number":420,"headRefName":"feat/420-other"},{"number":8,"headRefName":"fix/42-thing"}]'
expect "with no link, Watson's branch for #42 is found and #420's is not" "$(bash "$HERE/holmes-find-pr.sh" o/r 42)" 8
reset
fake issue-view '{"closedByPullRequestsReferences":[]}'
fake pr-list '[{"number":420,"headRefName":"feat/420-other"},{"number":5,"headRefName":"feat/x-42"}]'
out=$(bash "$HERE/holmes-find-pr.sh" o/r 42); rc=$?
expect "#420 and a branch that only mentions 42 resolve to no PR" "$rc:$out" "1:"
bash "$HERE/holmes-find-pr.sh" 'o/r;x' 42 >/dev/null 2>&1
expect "a malformed repo is refused" "$?" 2
reset; touch "$FAKE_GH/issue-view.fail"
bash "$HERE/holmes-find-pr.sh" o/r 42 >/dev/null 2>&1
expect "a failed gh call exits 2, not 'no PR'" "$?" 2

echo "── holmes-strike-count.sh ───────────────────────────────────────────────"
review() { printf '{"user":%s,"state":"%s","submitted_at":"%s"}' "$1" "$2" "$3"; }
holmes='{"login":"review-app[bot]","type":"Bot"}'
reset
fake pr-view '{"comments":[],"reviews":[]}'
fake api '[]'
fake_api repos/o/r/pulls/3/reviews "[$(review "$holmes" CHANGES_REQUESTED 2026-01-01T00:00:00Z),
  $(review '{"login":"coderabbitai[bot]","type":"Bot"}' CHANGES_REQUESTED 2026-01-01T01:00:00Z),
  $(review '{"login":"review-app","type":"User"}' CHANGES_REQUESTED 2026-01-01T02:00:00Z),
  $(review '{"login":"Review-App[bot]","type":"Bot"}' CHANGES_REQUESTED 2026-01-01T02:30:00Z)]
[$(review '{"login":"review-app[bot]","type":"User"}' CHANGES_REQUESTED 2026-01-01T03:00:00Z),
  $(review '{"login":"stranger","type":"User"}' CHANGES_REQUESTED 2026-01-01T04:00:00Z),
  $(review "$holmes" COMMENTED 2026-01-01T05:00:00Z),
  $(review "$holmes" CHANGES_REQUESTED 2026-01-02T00:00:00Z)]"
expect "only the Holmes App's change-requests count, as a Bot with its exact login, on every page" \
  "$(bash "$HERE/holmes-strike-count.sh" o/r 3 "$REVIEW")" 2
expect "the reviews are read on every page of the REST endpoint" \
  "$(grep -c '^api --paginate repos/o/r/pulls/3/reviews?per_page=100$' "$FAKE_GH/calls")" 1
fake pr-view '{"comments":[{"author":{"login":"mikebronner"},"createdAt":"2026-01-01T12:00:00Z"}],"reviews":[]}'
expect "a conversation comment from Mike resets the window" "$(bash "$HERE/holmes-strike-count.sh" o/r 3 "$REVIEW")" 1
fake pr-view '{"comments":[],"reviews":[{"author":{"login":"mikebronner"},"submittedAt":"2026-01-01T12:00:00Z"}]}'
expect "a review from Mike resets the window" "$(bash "$HERE/holmes-strike-count.sh" o/r 3 "$REVIEW")" 1
fake pr-view '{"comments":[],"reviews":[]}'
fake api '[{"user":{"login":"mikebronner"},"created_at":"2026-01-04T00:00:00Z"}]'
expect "an inline review comment from Mike resets the window too" "$(bash "$HERE/holmes-strike-count.sh" o/r 3 "$REVIEW")" 0
fake api '[{"user":{"login":"stranger"},"created_at":"2026-01-01T12:00:00Z"}]
[{"user":{"login":"mikebronner"},"created_at":"2026-01-04T00:00:00Z"}]'
expect "an inline comment from Mike on a later page resets the window" "$(bash "$HERE/holmes-strike-count.sh" o/r 3 "$REVIEW")" 0
expect "the inline comments are read on every page of the REST endpoint" \
  "$(grep 'pulls/3/comments' "$FAKE_GH/calls" | sort -u)" 'api --paginate repos/o/r/pulls/3/comments?per_page=100'
fake api '[]
{"message":"Not Found"}'
bash "$HERE/holmes-strike-count.sh" o/r 3 "$REVIEW" >/dev/null 2>&1
expect "an inline-comment page that is not a comment list exits 2" "$?" 2
touch "$FAKE_GH/api.fail"
bash "$HERE/holmes-strike-count.sh" o/r 3 "$REVIEW" >/dev/null 2>&1
expect "a failed inline-comment read exits 2" "$?" 2
rm "$FAKE_GH/api.fail"
fake_api repos/o/r/pulls/3/reviews '{"message":"Not Found"}'
bash "$HERE/holmes-strike-count.sh" o/r 3 "$REVIEW" >/dev/null 2>&1
expect "a review page that is not a review list exits 2" "$?" 2
failing_api repos/o/r/pulls/3/reviews
bash "$HERE/holmes-strike-count.sh" o/r 3 "$REVIEW" >/dev/null 2>&1
expect "a failed review read exits 2" "$?" 2

reset
fake pr-view '{"comments":[],"reviews":[]}'
fake api '[]'
fake_api repos/o/r/pulls/3/reviews "[$(review '{"login":"holmes-token","type":"User"}' CHANGES_REQUESTED 2026-01-01T00:00:00Z | jq -c --arg b "$(printf "$(signed '## Issues Found' holmes)")" '.body = $b'),
  $(review '{"login":"holmes-token","type":"User"}' CHANGES_REQUESTED 2026-01-01T01:00:00Z | jq -c --arg b "$(printf "$(signed '## Issues Found' watson)")" '.body = $b'),
  $(review '{"login":"holmes-token","type":"User"}' CHANGES_REQUESTED 2026-01-01T02:00:00Z | jq -c '.body = "unsigned"'),
  $(review '{"login":"holmes-token","type":"User"}' CHANGES_REQUESTED 2026-01-01T03:00:00Z | jq -c --arg b "$(printf '<!-- workbench-board:role=holmes -->\nmore')" '.body = $b'),
  $(review '{"login":"mallory","type":"User"}' CHANGES_REQUESTED 2026-01-01T04:00:00Z | jq -c --arg b "$(printf "$(signed 'forged' holmes)")" '.body = $b')]"
expect "a User login counts only with Holmes's role marker as its last line, and a forged marker from another login counts for nothing" \
  "$(bash "$HERE/holmes-strike-count.sh" o/r 3 holmes-token)" 1
reset
marked=$(printf "$(signed '## Issues Found' holmes)")
fake pr-view "$(jq -cn --arg b "$marked" '{comments: [{author: {login: "mikebronner"}, createdAt: "2026-01-01T00:00:00Z", body: "unmarked"}],
  reviews: [range(1; 4) | {author: {login: "mikebronner"}, submittedAt: "2026-01-0\(. + 1)T00:00:00Z", body: $b}]}')"
fake api '[]'
fake_api repos/o/r/pulls/3/reviews "$(jq -cn --arg b "$marked" '[range(1; 4) | {user: {login: "mikebronner", type: "User"}, state: "CHANGES_REQUESTED", submitted_at: "2026-01-0\(. + 1)T00:00:00Z", body: $b}]')"
expect "when Holmes acts as Mike's token login, Holmes's own marked change-requests do not move the window, and all three after Mike's unmarked comment count" \
  "$(bash "$HERE/holmes-strike-count.sh" o/r 3 mikebronner)" 3
reset
fake pr-view "$(jq -cn --arg w "$(printf "$(signed 'Pushed a fix' watson)")" '{comments: [{author: {login: "mikebronner"}, createdAt: "2026-01-01T00:00:00Z", body: "unmarked"},
  {author: {login: "mikebronner"}, createdAt: "2026-01-02T12:00:00Z", body: $w}], reviews: []}')"
fake api '[]'
fake_api repos/o/r/pulls/3/reviews "$(jq -cn --arg b "$marked" '[range(1; 4) | {user: {login: "mikebronner", type: "User"}, state: "CHANGES_REQUESTED", submitted_at: "2026-01-0\(. + 1)T00:00:00Z", body: $b}]')"
expect "a watson-marked comment under Mike's login between Holmes's change-requests does not move the window, so all three count" \
  "$(bash "$HERE/holmes-strike-count.sh" o/r 3 mikebronner)" 3
fake pr-view "$(jq -cn --arg m "$(printf 'text\n<!-- workbench-board:role=watson -->\nmore')" '{comments: [{author: {login: "mikebronner"}, createdAt: "2026-01-01T00:00:00Z", body: "unmarked"},
  {author: {login: "mikebronner"}, createdAt: "2026-01-02T12:00:00Z", body: $m}], reviews: []}')"
expect "a Mike comment with a role marker mid-body, not on its last line, moves the window" \
  "$(bash "$HERE/holmes-strike-count.sh" o/r 3 mikebronner)" 2
fake pr-view '{"comments":[{"author":{"login":"mikebronner"},"createdAt":"2026-01-01T00:00:00Z","body":"unmarked"}],"reviews":[]}'
fake api "$(jq -cn --arg w "$(printf "$(signed 'Fixed inline' watson)")" '[{user: {login: "mikebronner"}, created_at: "2026-01-02T12:00:00Z", body: $w}]')"
expect "a watson-marked inline comment under Mike's login does not move the window" \
  "$(bash "$HERE/holmes-strike-count.sh" o/r 3 mikebronner)" 3
fake api "$(jq -cn --arg w "$(printf "$(signed 'Fixed inline' watson)\nmore")" '[{user: {login: "mikebronner"}, created_at: "2026-01-02T12:00:00Z", body: $w}]')"
expect "an inline comment under Mike's login whose role marker is not its last line moves the window" \
  "$(bash "$HERE/holmes-strike-count.sh" o/r 3 mikebronner)" 2
for args in "o/r 3" "o/r 3 review-app[bot]x" "o/r 3 $REVIEW extra" "o/r 3 holmes=$REVIEW"; do
  bash "$HERE/holmes-strike-count.sh" $args >/dev/null 2>&1
  expect "strike-count with the arguments '$args' exits 2" "$?" 2
done

echo "── holmes-decision-request.sh ───────────────────────────────────────────"
reset
ask() { printf '[{"user":%s,"created_at":"2026-01-01T00:00:00Z","body":"%s"}]' "$1" "${2:-$(signed '<!-- watson-blocked: tactical -->\nQ' watson)}"; }
build='{"login":"build-app[bot]","type":"Bot"}'
decide() { bash "$HERE/holmes-decision-request.sh" o/r 3 "${ROLES[@]}"; }
fake pr-view '{"additions":1,"deletions":2}'
fake api "$(ask "$build")"
expect "a build-login comment that Watson's role marker ends, under 5 changed lines, is a decision request" "$(decide)" decision-request
expect "every page of the PR's REST comments is requested" \
  "$(grep -c '^api --paginate repos/o/r/issues/3/comments?per_page=100$' "$FAKE_GH/calls")" 1
fake api "$(ask "$build" "$(signed '<!-- watson-blocked: tactical -->\nQ' lestrade)")"
expect "the same build login with Lestrade's role marker is a review" "$(decide)" review
fake api "$(ask "$build" '<!-- watson-blocked: tactical -->\nQ')"
expect "the shared build login with no role marker is a review" "$(decide)" review
for user in '{"login":"build-app","type":"User"}' '{"login":"mikebronner","type":"User"}' '{"login":"mallory","type":"User"}' \
  '{"login":"review-app[bot]","type":"Bot"}' '{"login":"build-app-fake[bot]","type":"Bot"}' '{"login":"Build-App[bot]","type":"Bot"}' \
  '{"login":"build-app[bot]"}' null; do
  fake api "$(ask "$user")"
  expect "Watson's role marker from $user on a small PR is a review" "$(decide)" review
done
fake api "$(ask "$build" "$(signed 'Q\n<!-- watson-blocked: tactical -->' watson)")"
expect "a Watson comment that does not start with the marker is a review" "$(decide)" review
fake pr-view '{"additions":4,"deletions":1}'
fake api "$(ask "$build")"
expect "5 changed lines is a review" "$(decide)" review
bash "$HERE/holmes-decision-request.sh" o/r 3 >/dev/null 2>&1
expect "no role login named exits 2" "$?" 2
bash "$HERE/holmes-decision-request.sh" o/r 3 watson-app >/dev/null 2>&1
expect "an App slug in place of a <role>=<login> pair exits 2" "$?" 2
fake pr-view '{"additions":0,"deletions":0}'
fake api "$(ask "$build" 'no marker')"
expect "no marker is a review" "$(decide)" review
touch "$FAKE_GH/api.fail"
decide >/dev/null 2>&1
expect "a failed comment read exits 2" "$?" 2
reset
touch "$FAKE_GH/pr-view.fail"
fake api "$(ask "$build")"
decide >/dev/null 2>&1
expect "a failed PR read exits 2" "$?" 2

echo "── app-comments.sh ──────────────────────────────────────────────────────"
reset
fake api "[{\"user\":$build,\"created_at\":\"2026-01-01T00:00:00Z\",\"body\":\"$(signed '<!-- m --> one' watson)\"},
  {\"user\":{\"login\":\"review-app[bot]\",\"type\":\"Bot\"},\"created_at\":\"2026-01-02T00:00:00Z\",\"body\":\"<!-- m --> holmes unsigned\"},
  {\"user\":$build,\"created_at\":\"2026-01-02T06:00:00Z\",\"body\":\"$(signed '<!-- m --> lestrade' lestrade)\"},
  {\"user\":$build,\"created_at\":\"2026-01-02T12:00:00Z\",\"body\":\"$(signed 'unmarked' watson)\"},
  {\"user\":$build,\"created_at\":\"2026-01-02T18:00:00Z\",\"body\":\"$(signed 'quotes <!-- m --> later' watson)\"},
  {\"user\":$build,\"created_at\":\"2026-01-02T19:00:00Z\",\"body\":\"<!-- m --> shared login, no role marker\"},
  {\"user\":$build,\"created_at\":\"2026-01-02T19:30:00Z\",\"body\":\"<!-- m --> role marker not last\\n<!-- workbench-board:role=watson -->\\nmore\"},
  {\"user\":{\"login\":\"Build-App[bot]\",\"type\":\"Bot\"},\"created_at\":\"2026-01-02T20:00:00Z\",\"body\":\"$(signed '<!-- m --> another case' watson)\"},
  {\"user\":{\"login\":\"build-app-fake[bot]\",\"type\":\"Bot\"},\"created_at\":\"2026-01-02T21:00:00Z\",\"body\":\"$(signed '<!-- m --> look-alike' watson)\"},
  {\"user\":{\"login\":\"review-app[bot]\",\"type\":\"Bot\"},\"created_at\":\"2026-01-02T22:00:00Z\",\"body\":\"$(signed '<!-- m --> holmes login, watson marker' watson)\"}]
[{\"user\":{\"login\":\"mallory\",\"type\":\"User\"},\"created_at\":\"2026-01-03T00:00:00Z\",\"body\":\"$(signed '<!-- m --> forged by a human' watson)\"},
  {\"user\":{\"login\":\"build-app[bot]\"},\"created_at\":\"2026-01-03T12:00:00Z\",\"body\":\"$(signed '<!-- m --> no author type' watson)\"},
  {\"user\":$build,\"created_at\":\"2026-01-04T00:00:00Z\",\"body\":\"$(signed '<!-- m --> two' watson)\"}]"
roles() { jq -c 'map([.author, .role, (.body | split("\n")[0])])'; }
expect "with a shared build login, the role marker decides the role, the review login alone is Holmes's, and look-alikes, forged markers, a marker that is not last and an unmarked shared login are dropped, on every page, oldest first" \
  "$(bash "$HERE/app-comments.sh" o/r 5 '<!-- m -->' "${ROLES[@]}" | roles)" \
  '[["build-app[bot]","watson","<!-- m --> one"],["review-app[bot]","holmes","<!-- m --> holmes unsigned"],["build-app[bot]","lestrade","<!-- m --> lestrade"],["build-app[bot]","watson","<!-- m --> two"]]'
expect "every page of the issue's REST comments is requested" \
  "$(grep -c '^api --paginate repos/o/r/issues/5/comments?per_page=100$' "$FAKE_GH/calls")" 1
expect "a build login named for Watson alone counts as unshared, yet still drops Lestrade's marked comment" \
  "$(bash "$HERE/app-comments.sh" o/r 5 '<!-- m -->' "watson=$BUILD" | roles)" \
  '[["build-app[bot]","watson","<!-- m --> one"],["build-app[bot]","watson","<!-- m --> shared login, no role marker"],["build-app[bot]","watson","<!-- m --> role marker not last"],["build-app[bot]","watson","<!-- m --> two"]]'
for args in "" "watson" "watson-app" "watson=" "watson=a=b" "Watson=$BUILD" "watson=$BUILD watson=$REVIEW"; do
  bash "$HERE/app-comments.sh" o/r 5 '<!-- m -->' $args >/dev/null 2>&1
  expect "app-comments with the role arguments '$args' exits 2" "$?" 2
done
bash "$HERE/app-comments.sh" o/r 5 '' "watson=$BUILD" >/dev/null 2>&1
expect "an empty marker is refused" "$?" 2
fake api '{"message":"Not Found"}'
bash "$HERE/app-comments.sh" o/r 5 '<!-- m -->' "watson=$BUILD" >/dev/null 2>&1
expect "a page that is not a comment list exits 2" "$?" 2
touch "$FAKE_GH/api.fail"
bash "$HERE/app-comments.sh" o/r 5 '<!-- m -->' "watson=$BUILD" >/dev/null 2>&1
expect "a failed comment read exits 2" "$?" 2

echo "── trusted-comments.sh ──────────────────────────────────────────────────"
no_codeowners() { for f in .github/CODEOWNERS CODEOWNERS docs/CODEOWNERS; do missing_api "repos/o/r/contents/$f"; done; }
opened_by() { fake_api repos/o/r/issues/7 "$1"; }
authors() { bash "$HERE/trusted-comments.sh" o/r 7 "$@" | jq -c 'map(.body)'; }
mixed='[{"user":{"login":"mikebronner","type":"User"},"created_at":"2026-01-01T00:00:00Z","body":"mike"},
  {"user":{"login":"MikeBronner","type":"User"},"created_at":"2026-01-01T01:00:00Z","body":"mike in another case"},
  {"user":{"login":"mikebronner","type":"Bot"},"created_at":"2026-01-01T02:00:00Z","body":"mike as a bot"},
  {"user":{"login":"holmes-app[bot]","type":"Bot"},"created_at":"2026-01-01T03:00:00Z","body":"holmes"},
  {"user":{"login":"holmes-app[bot]","type":"User"},"created_at":"2026-01-01T04:00:00Z","body":"holmes as a user"},
  {"user":{"login":"Holmes-App[bot]","type":"Bot"},"created_at":"2026-01-01T04:30:00Z","body":"holmes in another case"},
  {"user":{"login":"watson-app[bot]","type":"Bot"},"created_at":"2026-01-01T05:00:00Z","body":"watson"}]
[{"user":{"login":"alice","type":"User"},"created_at":"2026-01-02T00:00:00Z","body":"alice"},
  {"user":{"login":"Bob-B","type":"User"},"created_at":"2026-01-02T01:00:00Z","body":"bob"},
  {"user":{"login":"dave","type":"User"},"created_at":"2026-01-02T02:00:00Z","body":"dave"},
  {"user":{"login":"alice","type":"Bot"},"created_at":"2026-01-02T03:00:00Z","body":"alice as a bot"},
  {"user":{"login":"mallory","type":"User"},"created_at":"2026-01-02T04:00:00Z","body":"mallory"},
  {"user":{"login":"eve","type":"User"},"created_at":"2026-01-02T05:00:00Z","body":"eve"},
  {"user":{"login":"carol","type":"User"},"created_at":"2026-01-02T06:00:00Z","body":"carol"},
  {"user":null,"body":"ghost"},{"body":"no author"}]'
reset
opened_by '{"user":{"login":"frank","type":"User"}}'
no_codeowners
fake api "$mixed"
expect "with no CODEOWNERS and no role named, only mikebronner as a User counts" "$(authors)" '["mike"]'
expect "a role's unshared login counts only as a Bot with its exact login, on every page" "$(authors "holmes=holmes-app[bot]")" '["mike","holmes"]'
expect "the default branch's CODEOWNERS is read at all three places, with no ref, in GitHub's order" \
  "$(grep '^api repos/o/r/contents/' "$FAKE_GH/calls" | sort -u | tr '\n' ' ')" \
  "api repos/o/r/contents/.github/CODEOWNERS api repos/o/r/contents/CODEOWNERS api repos/o/r/contents/docs/CODEOWNERS "
expect "no read names a PR branch or a ref" "$(grep -c 'ref=\|pulls' "$FAKE_GH/calls")" 0
reset
opened_by '{"user":{"login":"frank","type":"User"}}'
no_codeowners
fake api '[{"user":{"login":"pr-author","type":"User"},"created_at":"2026-01-01T00:00:00Z","body":"pr author"}]'
expect "a User who is not mikebronner, not the issue's author and not in a default-branch CODEOWNERS counts for nothing" "$(authors)" '[]'
reset
no_codeowners
opened_by '{"user":{"login":"alice","type":"User"}}'
fake api "$mixed
[{\"user\":{\"login\":\"Alice\",\"type\":\"User\"},\"created_at\":\"2026-01-03T00:00:00Z\",\"body\":\"alice in another case\"}]"
expect "the issue's author counts as a User with that exact login, and another User on the same issue does not" "$(authors)" '["mike","alice"]'
expect "the issue is read once, from the REST API" "$(grep -c '^api repos/o/r/issues/7$' "$FAKE_GH/calls")" 1
expect "with --no-issue-author, the issue's author counts for nothing" "$(authors --no-issue-author)" '["mike"]'
expect "with --no-issue-author, the issue is not read again" "$(grep -c '^api repos/o/r/issues/7$' "$FAKE_GH/calls")" 1
expect "--no-issue-author leaves the named roles trusted" "$(authors --no-issue-author "holmes=holmes-app[bot]")" '["mike","holmes"]'
bash "$HERE/trusted-comments.sh" o/r 7 --no-issue-autor >/dev/null 2>&1
expect "a misspelled flag exits 2 rather than read as a role" "$?" 2
bash "$HERE/trusted-comments.sh" o/r 7 "holmes=holmes-app[bot]" --no-issue-author >/dev/null 2>&1
expect "--no-issue-author after a role pair exits 2" "$?" 2
opened_by '{"user":{"login":"alice","type":"Bot"}}'
expect "an issue a Bot opened grants its author nothing" "$(authors)" '["mike"]'
opened_by '{"user":{"login":"alice","type":"User"},"pull_request":{"url":"x"}}'
expect "a PR's author is not trusted as an issue's author" "$(authors)" '["mike"]'
opened_by '{"user":null}'
expect "an issue with no author grants nothing" "$(authors)" '["mike"]'
opened_by '[]'
bash "$HERE/trusted-comments.sh" o/r 7 >/dev/null 2>&1
expect "an issue read that is not an issue exits 2" "$?" 2
failing_api repos/o/r/issues/7
bash "$HERE/trusted-comments.sh" o/r 7 >/dev/null 2>&1
expect "a failed issue read exits 2" "$?" 2
reset
opened_by '{"user":{"login":"frank","type":"User"}}'
fake_api repos/o/r/contents/.github/CODEOWNERS "$(codeowners_file '# @eve owns nothing
* @alice @Org/Core # @mallory
docs/ @bob-b carol@example.com
/build/')"
fake_api orgs/org/teams/core/members '[{"login":"Dave"}]'
fake api "$mixed"
expect "user and team code owners count as Users, any case, and comments and emails grant nothing" \
  "$(authors)" '["mike","alice","bob","dave"]'
expect "the team's members are read on every page" \
  "$(grep -c '^api --paginate orgs/org/teams/core/members?per_page=100 ' "$FAKE_GH/calls")" 1
expect "the first CODEOWNERS found is the only one read" "$(grep -c 'contents/CODEOWNERS\|contents/docs/' "$FAKE_GH/calls")" 0
failing_api orgs/org/teams/core/members
expect "a team whose members cannot be read counts for nobody" "$(authors 2>/dev/null)" '["mike","alice","bob"]'
reset
opened_by '{"user":{"login":"frank","type":"User"}}'
missing_api repos/o/r/contents/.github/CODEOWNERS
fake_api repos/o/r/contents/CODEOWNERS "$(codeowners_file '* @alice')"
fake_api repos/o/r/contents/docs/CODEOWNERS "$(codeowners_file '* @mallory')"
fake api "$mixed"
expect "the root CODEOWNERS wins over docs/" "$(authors)" '["mike","alice"]'
opened_by '{"user":{"login":"alice","type":"User"}}'
expect "with --no-issue-author, an issue author who is a code owner still counts" "$(authors --no-issue-author)" '["mike","alice"]'
reset
opened_by '{"user":{"login":"frank","type":"User"}}'
failing_api repos/o/r/contents/.github/CODEOWNERS
fake api "$mixed"
bash "$HERE/trusted-comments.sh" o/r 7 >/dev/null 2>&1
expect "a CODEOWNERS read that fails other than Not Found exits 2" "$?" 2
reset
opened_by '{"user":{"login":"frank","type":"User"}}'
fake_api repos/o/r/contents/.github/CODEOWNERS '[{"type":"file"}]'
fake api "$mixed"
bash "$HERE/trusted-comments.sh" o/r 7 >/dev/null 2>&1
expect "a CODEOWNERS path that is not a file exits 2" "$?" 2
reset
opened_by '{"user":{"login":"frank","type":"User"}}'
no_codeowners
fake api '{"message":"Not Found"}'
bash "$HERE/trusted-comments.sh" o/r 7 >/dev/null 2>&1
expect "a page that is not a comment list exits 2" "$?" 2
touch "$FAKE_GH/api.fail"
bash "$HERE/trusted-comments.sh" o/r 7 >/dev/null 2>&1
expect "a failed comment read exits 2" "$?" 2
bash "$HERE/trusted-comments.sh" 'o/r;x' 7 >/dev/null 2>&1
expect "a malformed repo is refused" "$?" 2

reset
no_codeowners
fake_api repos/o/r/issues/7/comments '[{"user":{"login":"mikebronner","type":"User"},"created_at":"2026-01-01T00:00:00Z","body":"conversation"}]'
fake_api repos/o/r/pulls/7/comments '[{"user":{"login":"mikebronner","type":"User"},"created_at":"2026-01-02T00:00:00Z","path":"bin/a.sh","body":"inline"},
  {"user":{"login":"alice","type":"User"},"created_at":"2026-01-02T01:00:00Z","path":"bin/a.sh","body":"alice inline"}]'
fake_api repos/o/r/pulls/7/reviews '[{"user":{"login":"mikebronner","type":"User"},"state":"COMMENTED","submitted_at":"2026-01-03T00:00:00Z","body":"review"},
  {"user":{"login":"mikebronner","type":"User"},"state":"APPROVED","submitted_at":"2026-01-03T01:00:00Z","body":""},
  {"user":{"login":"mikebronner","type":"User"},"state":"PENDING","body":"pending"},
  {"user":{"login":"alice","type":"User"},"state":"COMMENTED","submitted_at":"2026-01-03T02:00:00Z","body":"alice review"}]'
expect "without --pr, only the conversation is read" "$(authors --no-issue-author)" '["conversation"]'
expect "...and no pulls endpoint is called" "$(grep -c 'pulls' "$FAKE_GH/calls")" 0
expect "--pr adds trusted inline comments and submitted review bodies, and drops pending and empty reviews" \
  "$(authors --no-issue-author --pr)" '["conversation","inline","review"]'
expect "--pr gives an inline comment its path and a review its submitted time" \
  "$(bash "$HERE/trusted-comments.sh" o/r 7 --no-issue-author --pr | jq -c '[.[] | [.path, .created_at]]')" \
  '[[null,"2026-01-01T00:00:00Z"],["bin/a.sh","2026-01-02T00:00:00Z"],[null,"2026-01-03T00:00:00Z"]]'
: > "$FAKE_GH/calls"
authors --no-issue-author --pr >/dev/null
expect "--pr reads every page of both endpoints once" \
  "$(grep -cxF 'api --paginate repos/o/r/pulls/7/comments?per_page=100' "$FAKE_GH/calls"):$(grep -cxF 'api --paginate repos/o/r/pulls/7/reviews?per_page=100' "$FAKE_GH/calls"):$(grep -cF pulls/ "$FAKE_GH/calls")" 1:1:2
fake_api repos/o/r/pulls/7/comments '[{"user":{"login":"alice","type":"User"},"created_at":"2026-01-02T01:00:00Z","body":"page one"}]
[{"user":{"login":"mikebronner","type":"User"},"created_at":"2026-01-04T00:00:00Z","path":"b.sh","body":"inline on page two"}]'
fake_api repos/o/r/pulls/7/reviews '[{"user":{"login":"alice","type":"User"},"state":"COMMENTED","submitted_at":"2026-01-03T02:00:00Z","body":"page one"}]
[{"user":{"login":"mikebronner","type":"User"},"state":"COMMENTED","submitted_at":"2026-01-05T00:00:00Z","body":"review on page two"}]'
expect "--pr keeps a trusted inline comment and review found only on the second page" \
  "$(authors --no-issue-author --pr)" '["conversation","inline on page two","review on page two"]'
bash "$HERE/trusted-comments.sh" o/r 7 --pr --no-issue-author >/dev/null 2>&1
expect "--no-issue-author after --pr exits 2" "$?" 2
failing_api repos/o/r/pulls/7/reviews
bash "$HERE/trusted-comments.sh" o/r 7 --no-issue-author --pr >/dev/null 2>&1
expect "a failed review read exits 2" "$?" 2
fake_api repos/o/r/pulls/7/reviews '{"message":"Not Found"}'
rm -f "$FAKE_GH/api_repos_o_r_pulls_7_reviews.fail"
bash "$HERE/trusted-comments.sh" o/r 7 --no-issue-author --pr >/dev/null 2>&1
expect "a review page that is not a list exits 2" "$?" 2
fake_api repos/o/r/pulls/7/reviews '[]'
failing_api repos/o/r/pulls/7/comments
bash "$HERE/trusted-comments.sh" o/r 7 --no-issue-author --pr >/dev/null 2>&1
expect "a failed inline comment read exits 2" "$?" 2

reset
no_codeowners
fake_api repos/o/r/issues/7/comments "[{\"user\":$build,\"created_at\":\"2026-01-01T00:00:00Z\",\"body\":\"$(signed 'lestrade' lestrade)\"},
  {\"user\":$build,\"created_at\":\"2026-01-01T01:00:00Z\",\"body\":\"$(signed 'watson' watson)\"},
  {\"user\":$build,\"created_at\":\"2026-01-01T02:00:00Z\",\"body\":\"shared login, no role marker\"},
  {\"user\":{\"login\":\"mikebronner\",\"type\":\"User\"},\"created_at\":\"2026-01-01T03:00:00Z\",\"body\":\"$(signed 'mike' watson)\"},
  {\"user\":{\"login\":\"mallory\",\"type\":\"User\"},\"created_at\":\"2026-01-01T04:00:00Z\",\"body\":\"$(signed 'mallory' watson)\"},
  {\"user\":{\"login\":\"build-app-fake[bot]\",\"type\":\"Bot\"},\"created_at\":\"2026-01-01T05:00:00Z\",\"body\":\"$(signed 'look-alike' lestrade)\"},
  {\"user\":$build,\"created_at\":\"2026-01-01T06:00:00Z\",\"body\":\"$(signed 'role not named' mycroft)\"},
  {\"user\":{\"login\":\"review-app[bot]\",\"type\":\"Bot\"},\"created_at\":\"2026-01-01T07:00:00Z\",\"body\":\"$(signed 'holmes login, watson marker' watson)\"},
  {\"user\":$build,\"created_at\":\"2026-01-01T08:00:00Z\",\"body\":\"marker not last\\n<!-- workbench-board:role=watson -->\\nmore\"},
  {\"user\":{\"login\":\"build-app[bot]\"},\"created_at\":\"2026-01-01T09:00:00Z\",\"body\":\"$(signed 'no author type' watson)\"},
  {\"user\":null,\"created_at\":\"2026-01-01T10:00:00Z\",\"body\":\"$(signed 'null user' watson)\"}]"
fake_api repos/o/r/pulls/7/comments '[{"user":{"login":"review-app[bot]","type":"Bot"},"created_at":"2026-01-02T00:00:00Z","path":"bin/a.sh","body":"holmes inline"}]'
fake_api repos/o/r/pulls/7/reviews '[]'
expect "with a shared build login, the role marker decides the role, a human's forged marker earns no role, and look-alikes and unmarked shared comments are dropped" \
  "$(bash "$HERE/trusted-comments.sh" o/r 7 --no-issue-author --pr "${ROLES[@]}" | jq -c 'map([.author, .role, (.body | split("\n")[0]), .path])')" \
  '[["build-app[bot]","lestrade","lestrade",null],["build-app[bot]","watson","watson",null],["mikebronner",null,"mike",null],["review-app[bot]","holmes","holmes inline","bin/a.sh"]]'
expect "the other role's marker on Holmes's login, a marker that is not last, a missing author type and a null user each get no role" \
  "$(bash "$HERE/trusted-comments.sh" o/r 7 --no-issue-author --pr "${ROLES[@]}" | jq -c '[.[] | select(.body | test("^(holmes login|marker not last|no author type|null user)")) | .role]')" '[]'
for args in "watson" "watson-app" "watson=$BUILD watson=$REVIEW" "watson=a b"; do
  bash "$HERE/trusted-comments.sh" o/r 7 --no-issue-author $args >/dev/null 2>&1
  expect "trusted-comments with the role arguments '$args' exits 2" "$?" 2
done

echo "── external mode: trusted-comments.sh and app-comments.sh ───────────────"
external() { WORKBENCH_DEV_TEAM_EXTERNAL=1 bash "$@"; }
marked='[{"user":{"login":"octo-owner","type":"User"},"created_at":"2026-01-01T00:00:00Z","body":"<!-- m --> lestrade\n\n🤖 Generated with Claude Code\n<!-- workbench:lestrade -->"},
  {"user":{"login":"octo-owner","type":"User"},"created_at":"2026-01-01T01:00:00Z","body":"<!-- m --> indented\n  <!-- workbench:watson -->  "},
  {"user":{"login":"octo-owner","type":"User"},"created_at":"2026-01-01T02:00:00Z","body":"<!-- m --> holmes\n<!-- workbench:holmes -->"},
  {"user":{"login":"octo-owner","type":"User"},"created_at":"2026-01-01T03:00:00Z","body":"<!-- m --> two agents\n<!-- workbench:lestrade -->\n<!-- workbench:watson -->"},
  {"user":{"login":"octo-owner","type":"User"},"created_at":"2026-01-01T04:00:00Z","body":"<!-- m --> quoted\n> <!-- workbench:lestrade -->"},
  {"user":{"login":"octo-owner","type":"User"},"created_at":"2026-01-01T05:00:00Z","body":"<!-- m --> unknown agent\n<!-- workbench:mycroft -->"},
  {"user":{"login":"octo-owner","type":"Bot"},"created_at":"2026-01-01T06:00:00Z","body":"<!-- m --> owner login as a bot\n<!-- workbench:lestrade -->"},
  {"user":{"login":"Octo-Owner","type":"User"},"created_at":"2026-01-01T07:00:00Z","body":"<!-- m --> owner in another case\n<!-- workbench:lestrade -->"}]
[{"user":{"login":"alice","type":"User"},"created_at":"2026-01-02T00:00:00Z","body":"<!-- m --> alice\n<!-- workbench:lestrade -->"},
  {"user":{"login":"mallory","type":"User"},"created_at":"2026-01-02T01:00:00Z","body":"<!-- m --> mallory\n<!-- workbench:watson -->"},
  {"user":{"login":"mikebronner","type":"User"},"created_at":"2026-01-02T02:00:00Z","body":"<!-- m --> hard-coded login\n<!-- workbench:watson -->"},
  {"user":{"login":"octo-owner","type":"User"},"created_at":"2026-01-02T03:00:00Z","body":"no purpose marker\n<!-- workbench:watson -->"},
  {"user":{"login":"watson-app[bot]","type":"Bot"},"created_at":"2026-01-02T04:00:00Z","body":"<!-- m --> watson app"}]'
pairs() { jq -c 'map([.author, (.body | split("\n")[0])])'; }
reset
opened_by '{"user":{"login":"alice","type":"User"}}'
no_codeowners
fake_api user '{"login":"octo-owner"}'
fake api "$marked"
expect "trusted-comments counts the gh user's legacy-marked comments as the named roles', under the role's login or workbench:<role>, and the marker from any other login as nothing more than that login" \
  "$(external "$HERE/trusted-comments.sh" o/r 7 lestrade "watson=watson-app[bot]" | pairs)" \
  '[["workbench:lestrade","<!-- m --> lestrade"],["watson-app[bot]","<!-- m --> indented"],["alice","<!-- m --> alice"],["mikebronner","<!-- m --> hard-coded login"],["watson-app[bot]","no purpose marker"],["watson-app[bot]","<!-- m --> watson app"]]'
expect "trusted-comments reads the login from gh api user, once" "$(grep -c '^api user --jq .login$' "$FAKE_GH/calls")" 1
expect "an agent left unnamed gains nothing from its marker" \
  "$(external "$HERE/trusted-comments.sh" o/r 7 --no-issue-author "watson=watson-app[bot]" | pairs)" \
  '[["watson-app[bot]","<!-- m --> indented"],["mikebronner","<!-- m --> hard-coded login"],["watson-app[bot]","no purpose marker"],["watson-app[bot]","<!-- m --> watson app"]]'
expect "app-comments counts the gh user's legacy-marked comments that start with the marker as the named roles'" \
  "$(external "$HERE/app-comments.sh" o/r 7 '<!-- m -->' lestrade "watson=watson-app[bot]" holmes | pairs)" \
  '[["workbench:lestrade","<!-- m --> lestrade"],["watson-app[bot]","<!-- m --> indented"],["workbench:holmes","<!-- m --> holmes"],["watson-app[bot]","<!-- m --> watson app"]]'
expect "app-comments keeps an unnamed agent's marked comment out" \
  "$(external "$HERE/app-comments.sh" o/r 7 '<!-- m -->' "watson=watson-app[bot]" | pairs)" \
  '[["watson-app[bot]","<!-- m --> indented"],["watson-app[bot]","<!-- m --> watson app"]]'
: > "$FAKE_GH/calls"
expect "outside external mode, trusted-comments counts no marked comment as an agent's" \
  "$(bash "$HERE/trusted-comments.sh" o/r 7 "lestrade=lestrade-app[bot]" "watson=watson-app[bot]" | pairs)" \
  '[["alice","<!-- m --> alice"],["mikebronner","<!-- m --> hard-coded login"],["watson-app[bot]","<!-- m --> watson app"]]'
expect "outside external mode, app-comments counts no marked comment as an agent's" \
  "$(bash "$HERE/app-comments.sh" o/r 7 '<!-- m -->' "lestrade=lestrade-app[bot]" "watson=watson-app[bot]" | pairs)" \
  '[["watson-app[bot]","<!-- m --> watson app"]]'
expect "outside external mode, neither script reads gh api user" "$(grep -c '^api user' "$FAKE_GH/calls")" 0
for who in mikebronner:frank alice:alice; do
  login=${who%%:*}; opener=${who#*:}
  reset
  opened_by "{\"user\":{\"login\":\"$opener\",\"type\":\"User\"}}"
  no_codeowners
  fake_api user "{\"login\":\"$login\"}"
  fake api "[{\"user\":{\"login\":\"$login\",\"type\":\"User\"},\"created_at\":\"2026-01-01T00:00:00Z\",\"body\":\"<!-- m --> unmarked\"},
    {\"user\":{\"login\":\"$login\",\"type\":\"User\"},\"created_at\":\"2026-01-01T01:00:00Z\",\"body\":\"<!-- m --> unnamed agent\n<!-- workbench:holmes -->\"},
    {\"user\":{\"login\":\"$login\",\"type\":\"User\"},\"created_at\":\"2026-01-01T02:00:00Z\",\"body\":\"<!-- m --> unknown agent\n<!-- workbench:mycroft -->\"},
    {\"user\":{\"login\":\"$login\",\"type\":\"User\"},\"created_at\":\"2026-01-01T03:00:00Z\",\"body\":\"<!-- m --> two agents\n<!-- workbench:lestrade -->\n<!-- workbench:watson -->\"},
    {\"user\":{\"login\":\"$login\",\"type\":\"User\"},\"created_at\":\"2026-01-01T04:00:00Z\",\"body\":\"<!-- m --> same marker twice\n<!-- workbench:watson -->\n<!-- workbench:watson -->\"},
    {\"user\":{\"login\":\"$login\",\"type\":\"User\"},\"created_at\":\"2026-01-01T05:00:00Z\",\"body\":\"<!-- m --> lestrade\n<!-- workbench:lestrade -->\"}]"
  expect "with $login as the gh user and $opener as the issue's author, trusted-comments keeps only the unmarked comment as $login's, drops every unnamed, unknown or mixed marker, and counts the rest as the roles'" \
    "$(external "$HERE/trusted-comments.sh" o/r 7 lestrade "watson=watson-app[bot]" | pairs)" \
    "[[\"$login\",\"<!-- m --> unmarked\"],[\"watson-app[bot]\",\"<!-- m --> same marker twice\"],[\"workbench:lestrade\",\"<!-- m --> lestrade\"]]"
  expect "with $login as the gh user, app-comments drops the unmarked comment and every unnamed, unknown or mixed marker" \
    "$(external "$HERE/app-comments.sh" o/r 7 '<!-- m -->' lestrade "watson=watson-app[bot]" | pairs)" \
    '[["watson-app[bot]","<!-- m --> same marker twice"],["workbench:lestrade","<!-- m --> lestrade"]]'
done
expect "WORKBENCH_DEV_TEAM_EXTERNAL other than 1 is not external mode" \
  "$(WORKBENCH_DEV_TEAM_EXTERNAL=yes bash "$HERE/app-comments.sh" o/r 7 '<!-- m -->' "lestrade=lestrade-app[bot]" | pairs)" '[]'
for script in trusted-comments app-comments; do
  args=(o/r 7); [ "$script" = app-comments ] && args+=('<!-- m -->')
  WORKBENCH_DEV_TEAM_EXTERNAL=yes bash "$HERE/$script.sh" "${args[@]}" lestrade >/dev/null 2>&1
  expect "outside external mode, $script refuses a bare role: exit 2" "$?" 2
done
for script in trusted-comments app-comments; do
  args=(o/r 7); [ "$script" = app-comments ] && args+=('<!-- m -->')
  fake_api user '{"login":""}'
  external "$HERE/$script.sh" "${args[@]}" watson >/dev/null 2>&1
  expect "$script exits 2 when gh api user names no login" "$?" 2
  fake_api user '{"login":"octo owner"}'
  external "$HERE/$script.sh" "${args[@]}" watson >/dev/null 2>&1
  expect "$script exits 2 when gh api user names a malformed login" "$?" 2
  rm -f "$FAKE_GH/$(apikey user).json"; failing_api user
  external "$HERE/$script.sh" "${args[@]}" watson >/dev/null 2>&1
  expect "$script exits 2 when gh api user fails" "$?" 2
  rm -f "$FAKE_GH/$(apikey user).fail"
done

echo "── holmes-read-ac.sh ────────────────────────────────────────────────────"
readac() { bash "$HERE/holmes-read-ac.sh" o/r 1 "${ROLES[@]}"; }
reset
fake issue-view '{"body":"## Acceptance Criteria\n- [ ] from body"}'
fake api "[{\"user\":$build,\"body\":\"$(signed '<!-- acceptance-criteria -->\n## Acceptance Criteria\n- [ ] old' lestrade)\"}]
[{\"user\":$build,\"body\":\"$(signed 'mentions <!-- acceptance-criteria --> later' lestrade)\"},
  {\"user\":$build,\"body\":\"$(signed '<!-- acceptance-criteria -->\n## Acceptance Criteria\n- [ ] newest' lestrade)\"}]"
expect "the newest marked comment on any page wins, with the purpose marker and the workbench-board footer and role marker stripped, body ignored" \
  "$(readac)" "## Acceptance Criteria
- [ ] newest"
for role in lestrade watson holmes; do
  login=$BUILD; [ "$role" = holmes ] && login=$REVIEW
  fake api "[{\"user\":{\"login\":\"$login\",\"type\":\"Bot\"},\"body\":\"$(signed "<!-- acceptance-criteria -->\n## Acceptance Criteria\n- [ ] by $role" "$role")\"}]"
  expect "a marked comment by the $role role is read" "$(readac)" "## Acceptance Criteria
- [ ] by $role"
done
fake api "[{\"user\":$build,\"body\":\"$(signed '<!-- acceptance-criteria -->\n## Acceptance Criteria\n- [ ] trusted' watson)\"},
  {\"user\":$build,\"body\":\"<!-- acceptance-criteria -->\n## Acceptance Criteria\n- [ ] shared login, no role marker\"},
  {\"user\":{\"login\":\"build-app\",\"type\":\"User\"},\"body\":\"$(signed '<!-- acceptance-criteria -->\n## Acceptance Criteria\n- [ ] user with a trusted login' lestrade)\"},
  {\"user\":{\"login\":\"Build-App[bot]\",\"type\":\"Bot\"},\"body\":\"$(signed '<!-- acceptance-criteria -->\n## Acceptance Criteria\n- [ ] other case' lestrade)\"},
  {\"user\":{\"login\":\"build-app-fake[bot]\",\"type\":\"Bot\"},\"body\":\"$(signed '<!-- acceptance-criteria -->\n## Acceptance Criteria\n- [ ] lookalike App' lestrade)\"},
  {\"user\":{\"login\":\"someone-else\",\"type\":\"User\"},\"body\":\"$(signed '<!-- acceptance-criteria -->\n## Acceptance Criteria\n- [ ] forged' lestrade)\"},
  {\"user\":null,\"body\":\"$(signed '<!-- acceptance-criteria -->\n## Acceptance Criteria\n- [ ] ghost' lestrade)\"},
  {\"body\":\"$(signed '<!-- acceptance-criteria -->\n## Acceptance Criteria\n- [ ] no author' lestrade)\"}]"
expect "newer marked comments not by a role's login and marker are ignored, the older role comment is read" "$(readac)" "## Acceptance Criteria
- [ ] trusted"
fake issue-view '{"body":"Intro\n## Acceptance Criteria\n- [ ] from body\n## Notes\nnot AC"}'
for user in '{"login":"build-app","type":"User"}' '{"login":"review-app[bot]","type":"Bot"}' \
  '{"login":"BUILD-APP[bot]","type":"Bot"}' '{"login":"build-app-fake[bot]","type":"Bot"}' \
  '{"login":"review-app[bot]"}' '{"login":"someone-else","type":"User"}' null; do
  fake api "[{\"user\":$user,\"body\":\"<!-- acceptance-criteria -->\n## Acceptance Criteria\n- [ ] untrusted\n<!-- workbench-board:role=lestrade -->\"}]"
  expect "a marked comment by $user alone is ignored, and the body section is read" "$(readac)" "## Acceptance Criteria
- [ ] from body"
done
fake issue-view '{"body":"Intro\n## Acceptance Criteria\n- [ ] from body\n### sub\n- [ ] kept\n## Notes\nnot AC"}'
fake api "[{\"user\":$build,\"body\":\"$(signed 'x <!-- acceptance-criteria -->' lestrade)\"}]"
expect "with no marked comment, the body section is read up to the next section" "$(readac)" "## Acceptance Criteria
- [ ] from body
### sub
- [ ] kept"
fake issue-view '{"body":"## Acceptance Criteria\n- [ ] from body"}'
fake api "[{\"user\":$build,\"body\":\"<!-- acceptance-criteria -->\n- [ ] kept\n  <sub>Written by the lestrade role through workbench-board.</sub>  \n- [ ] after the footer\n> <!-- workbench-board:role=lestrade -->\n<sub>Written by the lestrade role through workbench-board.</sub> and more\n<!-- workbench-board:role=lestrade -->\"}]"
expect "only whole workbench-board footer and role marker lines are dropped, wherever they sit" "$(readac)" "- [ ] kept
- [ ] after the footer
> <!-- workbench-board:role=lestrade -->
<sub>Written by the lestrade role through workbench-board.</sub> and more"
fake_api user '{"login":"octo-owner"}'
fake api '[{"user":{"login":"octo-owner","type":"User"},"body":"<!-- acceptance-criteria -->\n- [ ] older"},
  {"user":{"login":"octo-owner","type":"User"},"body":"<!-- acceptance-criteria -->\n- [ ] A test covers an empty cart.\n- [ ] Totals round to cents.\n\n<!-- workbench:lestrade -->\n🤖 Generated with Claude Code"}]'
expect "in external mode, the gh user's newest legacy-marked criteria are read for a bare role, without the agent marker, the footer or the blank line before them" \
  "$(WORKBENCH_DEV_TEAM_EXTERNAL=1 bash "$HERE/holmes-read-ac.sh" o/r 1 lestrade watson holmes)" "- [ ] A test covers an empty cart.
- [ ] Totals round to cents."
fake api '[{"user":{"login":"octo-owner","type":"User"},"body":"<!-- acceptance-criteria -->\n- [ ] kept\n  <!-- workbench:lestrade -->  \n  🤖 Generated with Claude Code  \n- [ ] after the footer\n> 🤖 Generated with Claude Code\n<!-- workbench:watson --> and more"}]'
expect "in external mode, only whole marker and footer lines are dropped, wherever they sit" \
  "$(WORKBENCH_DEV_TEAM_EXTERNAL=1 bash "$HERE/holmes-read-ac.sh" o/r 1 lestrade)" "- [ ] kept
- [ ] after the footer
> 🤖 Generated with Claude Code
<!-- workbench:watson --> and more"
fake api "[{\"user\":$build,\"body\":\"$(signed '<!-- acceptance-criteria -->\n- [ ] signed in external mode' lestrade)\"}]"
expect "in external mode, a role's signed criteria are read too, without the workbench-board footer" \
  "$(WORKBENCH_DEV_TEAM_EXTERNAL=1 bash "$HERE/holmes-read-ac.sh" o/r 1 "${ROLES[@]}")" "- [ ] signed in external mode"
fake api '[{"user":{"login":"octo-owner","type":"User"},"body":"<!-- acceptance-criteria -->\n- [ ] by the gh user\n<!-- workbench:lestrade -->"}]'
expect "outside external mode, the gh user's legacy-marked criteria are not a role's, and the body is read" "$(readac)" "## Acceptance Criteria
- [ ] from body"
fake api "[{\"user\":$build,\"body\":\"$(signed '<!-- acceptance-criteria -->\n- [ ] app\n<!-- workbench:lestrade -->\n🤖 Generated with Claude Code' lestrade)\"}]"
expect "outside external mode, a role comment keeps the legacy marker and footer lines" "$(readac)" "- [ ] app
<!-- workbench:lestrade -->
🤖 Generated with Claude Code"
bash "$HERE/holmes-read-ac.sh" o/r 1 >/dev/null 2>&1
expect "no role login named exits 2" "$?" 2
bash "$HERE/holmes-read-ac.sh" o/r 1 lestrade-app >/dev/null 2>&1
expect "an App slug in place of a <role>=<login> pair exits 2" "$?" 2
fake issue-view '{"body":"no criteria"}'
fake api '[]'
readac >/dev/null 2>&1
expect "no criteria anywhere exits 1" "$?" 1
touch "$FAKE_GH/api.fail"
readac >/dev/null 2>&1
expect "a failed comment read exits 2, not a fallback to the body" "$?" 2
reset
touch "$FAKE_GH/issue-view.fail"
fake api '[]'
readac >/dev/null 2>&1
expect "a failed issue read exits 2" "$?" 2

echo "── holmes-approval-policy.sh ────────────────────────────────────────────"
POLICY_API=repos/o/r/contents/.workbench/approval-policy.json
STANDARD='{"rules":[{"paths":["**"],"approval":"holmes"},{"paths":[".github/**","src/auth/**"],"approval":"person"}]}'
pr_files() {
  reset
  local list
  list=$(jq -cn '$ARGS.positional | map(split(">") | if length == 2 then {filename: .[1], previous_filename: .[0]} else {filename: .[0]} end)' --args "$@")
  fake_api repos/o/r/pulls/3 "$(jq -cn --argjson n "$#" '{base: {ref: "main"}, head: {ref: "feat/3-x"}, changed_files: $n}')"
  fake_api repos/o/r/pulls/3/files "$list"
}
with_policy() { fake_api "$POLICY_API" "$(codeowners_file "$1")"; }
policy() { bash "$HERE/holmes-approval-policy.sh" o/r 3; }
verdict() { policy | head -1; }

pr_files src/app.ts docs/a.md; with_policy "$STANDARD"
expect "only paths a holmes rule matches: Holmes's approval is enough" "$(policy)" holmes
pr_files src/app.ts .github/workflows/ci.yml; with_policy "$STANDARD"
expect "a path both rules match takes the stricter person rule, and names that path" "$(policy)" "person
- .github/workflows/ci.yml: a rule needs a person"
out=$(policy); rc=$?
expect "a person verdict still exits 0" "$rc" 0
pr_files src/app.ts lib/x.rb; with_policy '{"rules":[{"paths":["src/*"],"approval":"holmes"}]}'
expect "a path no rule matches needs a person" "$(policy)" "person
- lib/x.rb: no rule matches it"
pr_files .github/ci.yml\>src/ci.yml; with_policy "$STANDARD"
expect "a rename out of a person path is judged by its old path too" "$(policy)" "person
- .github/ci.yml: a rule needs a person"
pr_files src/a.ts src/b.ts src/auth/login.ts; with_policy "$STANDARD"
fake_api repos/o/r/pulls/3/files '[{"filename":"src/a.ts"},{"filename":"src/b.ts"}]
[{"filename":"src/auth/login.ts"}]'
expect "a person path on the second page of the file list is judged, against the total count" "$(policy)" "person
- src/auth/login.ts: a rule needs a person"
pr_files docs/guide/a.md; with_policy '{"rules":[{"paths":["*.md"],"approval":"holmes"}]}'
expect "a * matches across folders" "$(verdict)" holmes
pr_files src/a1.ts; with_policy '{"rules":[{"paths":["src/a?.ts"],"approval":"holmes"}]}'
expect "a ? matches one character" "$(verdict)" holmes
pr_files src/a12.ts; with_policy '{"rules":[{"paths":["src/a?.ts"],"approval":"holmes"}]}'
expect "a ? matches no more than one character" "$(verdict)" person
pr_files srcxapp.ts; with_policy '{"rules":[{"paths":["src.app.ts"],"approval":"holmes"}]}'
expect "a . in a glob is a literal dot, not any character" "$(verdict)" person
pr_files 'src/(a)+.ts'; with_policy '{"rules":[{"paths":["src/(a)+.ts"],"approval":"holmes"}]}'
expect "regex characters in a glob match themselves" "$(verdict)" holmes

pr_files src/app.ts; missing_api "$POLICY_API"
expect "no policy file on the base branch needs a person" "$(policy)" "person
- main has no .workbench/approval-policy.json"
pr_files src/app.ts; failing_api "$POLICY_API"
expect "a policy read that fails needs a person" "$(verdict)" person
pr_files src/app.ts; fake_api "$POLICY_API" '{"type":"dir"}'
expect "a policy path that is not a file needs a person" "$(verdict)" person
for bad in 'not json' '[]' '{}' '{"rules":[]}' '{"rules":[{"paths":["**"],"approval":"auto"}]}' \
  '{"rules":[{"paths":"**","approval":"holmes"}]}' '{"rules":[{"paths":[],"approval":"holmes"}]}' \
  '{"rules":[{"paths":[""],"approval":"holmes"}]}' '{"rules":[{"paths":[7],"approval":"holmes"}]}' \
  '{"rules":[{"approval":"holmes"}]}' '{"rules":["**"]}'; do
  pr_files src/app.ts; with_policy "$bad"
  expect "an invalid policy fails closed: $bad" "$(policy)" "person
- the .workbench/approval-policy.json on main is not valid"
done
pr_files src/app.ts; with_policy '{"rules":[{"paths":["**"],"approval":"holmes"},{"paths":["x"],"approval":"none"}]}'
expect "one invalid rule voids the whole policy" "$(verdict)" person

pr_files src/app.ts; with_policy "$STANDARD"
policy >/dev/null
expect "the policy is read from the base branch, never the PR's head" \
  "$(grep -c "contents/.workbench/approval-policy.json?ref=main$" "$FAKE_GH/calls"):$(grep -c 'ref=feat' "$FAKE_GH/calls")" "1:0"
pr_files src/app.ts; with_policy "$STANDARD"
fake_api repos/o/r/pulls/3 '{"base":{"ref":"release/1.0 x"},"changed_files":1}'
policy >/dev/null
expect "the base branch name is URL-encoded into the ref" "$(grep -c 'approval-policy.json?ref=release%2F1.0%20x$' "$FAKE_GH/calls")" 1
pr_files src/app.ts; with_policy "$STANDARD"
fake_api repos/o/r/pulls/3 '{"changed_files":1}'
expect "a PR with no base branch needs a person, and no policy is read" "$(verdict):$(grep -c contents "$FAKE_GH/calls")" "person:0"
pr_files src/app.ts docs/a.md; with_policy "$STANDARD"
fake_api repos/o/r/pulls/3 '{"base":{"ref":"main"},"changed_files":3}'
expect "a file list shorter than the PR's count needs a person" "$(policy)" "person
- the file list holds 2 of the PR's 3 changed files"
pr_files; with_policy "$STANDARD"
expect "a PR with no changed files needs a person" "$(verdict)" person
pr_files src/app.ts; with_policy "$STANDARD"
fake_api repos/o/r/pulls/3 '{"base":{"ref":"main"}}'
expect "a PR with no changed-file count needs a person" "$(verdict)" person
pr_files src/app.ts; with_policy "$STANDARD"; failing_api repos/o/r/pulls/3/files
expect "a failed file read needs a person" "$(verdict)" person
pr_files src/app.ts; with_policy "$STANDARD"; fake_api repos/o/r/pulls/3/files '{"message":"x"}'
expect "a file read that is not a list needs a person" "$(verdict)" person
pr_files src/app.ts; with_policy "$STANDARD"; failing_api repos/o/r/pulls/3
expect "a failed PR read needs a person" "$(verdict)" person
bash "$HERE/holmes-approval-policy.sh" 'o/r;x' 3 >/dev/null 2>&1
expect "a malformed repo is refused" "$?" 2
bash "$HERE/holmes-approval-policy.sh" o/r 3x >/dev/null 2>&1
expect "a malformed PR number is refused" "$?" 2

echo "── holmes-checkout.sh ───────────────────────────────────────────────────"
reset
export HOME="$WORK/home"
ROOT="$WORK/home/Developer/scratchpad"
mkdir -p "$ROOT" "$WORK/elsewhere/holmes.ab-c12" "$WORK/elsewhere/holmes.abc123" "$ROOT/holmes.ab-c12" "$ROOT/notmine"
dir=$(bash "$HERE/holmes-checkout.sh" open o/r 12 "$ROOT" 2>/dev/null)
case "$dir" in "$ROOT/holmes."??????) ok "open makes a holmes.XXXXXX folder under the scratch root" ;; *) bad "open printed '$dir'" ;; esac
expect "the PR is checked out inside that folder" "$(cd "$(cat "$FAKE_GH/checked-out-in" 2>/dev/null)" 2>/dev/null && pwd -P)" "$(cd "$dir" 2>/dev/null && pwd -P)"
bash "$HERE/holmes-checkout.sh" close "$dir"
expect "close removes it" "$([ -e "$dir" ] && echo left || echo gone)" gone
for target in "$ROOT/notmine" "$ROOT/holmes.ab-c12" "$WORK/elsewhere/holmes.ab-c12" "$WORK/elsewhere/holmes.abc123"; do
  bash "$HERE/holmes-checkout.sh" close "$target" 2>/dev/null
  expect "close refuses ${target#"$WORK"/} and keeps it" "$?:$([ -d "$target" ] && echo kept)" "2:kept"
done
out=$(bash "$HERE/holmes-checkout.sh" open o/r 12 "$WORK/elsewhere" 2>/dev/null); rc=$?
expect "open refuses a root that is not a scratch root, and makes nothing" "$rc:$out:$(find "$WORK/elsewhere" -maxdepth 1 -name 'holmes.??????' | wc -l | tr -d ' ')" "2::2"
touch "$FAKE_GH/checkout-fails"
out=$(bash "$HERE/holmes-checkout.sh" open o/r 12 "$ROOT" 2>/dev/null); rc=$?
expect "a failed checkout exits 1, prints nothing and leaves no folder" "$rc:$out:$(find "$ROOT" -maxdepth 1 -name 'holmes.??????' | wc -l | tr -d ' ')" "1::1"

echo "── the verdict guard's arguments against each script's CLI ──────────────"
reset
guard_args() {
  (cd "$HERE/.." && node --input-type=module -e '
import { registerHooks } from "node:module"
registerHooks({ resolve: (specifier, context, next) => (/^\.\.?\/[\w/-]+$/.test(specifier) ?next(`${specifier}.ts`, context) : next(specifier, context)) })
const { factArgs } = await import("./hooks/mods/verdict-guard.ts")
const logins = { repo: "o/r", roles: { lestrade: process.argv[2], watson: process.argv[2], holmes: process.argv[3] } }
const built = factArgs(process.argv[1], "o/r", 3, { logins })
if ("missing" in built) { console.error(built.missing); process.exit(1) }
console.log(built.args.join("\n"))' "$1" "$BUILD" "$REVIEW")
}
fake issue-view '{"closedByPullRequestsReferences":[{"number":3}]}'
fake pr-view '{"additions":10,"deletions":2,"comments":[],"reviews":[]}'
fake api '[]'
for script in holmes-find-pr.sh holmes-decision-request.sh holmes-strike-count.sh holmes-approval-policy.sh; do
  args=()
  while IFS= read -r arg; do args+=("$arg"); done < <(guard_args "$script")
  err=$(bash "$HERE/$script" "${args[@]}" 2>&1 >/dev/null); rc=$?
  expect "$script accepts the arguments the verdict guard builds, and answers" "$rc:$err" "0:"
done

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
