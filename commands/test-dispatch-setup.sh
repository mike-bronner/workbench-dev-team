#!/usr/bin/env bash
# Run: bash commands/test-dispatch-setup.sh
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
SRC="$REPO/commands/setup.md"
WORK=$(mktemp -d)
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT

pass=0; fail=0
ok()  { echo "  ok   — $1"; pass=$((pass+1)); }
bad() { echo "  FAIL — $1"; fail=$((fail+1)); }
expect_eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: expected [$2] got [$3]"; fi; }
expect_has() { case "$3" in *"$2"*) ok "$1" ;; *) bad "$1: expected to contain [$2] in [$3]" ;; esac; }

for block in board-ready board-owners dispatcher-install dispatcher-allow dispatch-prompt dispatch-schedule; do
  awk "/# >>> $block >>>/{f=1;next} /# <<< $block <<</{f=0} f" "$SRC" > "$WORK/$block.sh"
  [ -s "$WORK/$block.sh" ] || { echo "FAIL: could not extract the $block block from $SRC"; exit 1; }
done

SHELLS="bash"
command -v zsh >/dev/null 2>&1 && SHELLS="bash zsh"

fake_src() {
  local root="$WORK/src-$1-${2:-pass}-${3:-whole}" f
  mkdir -p "$root/bin" "$root/.claude-plugin"
  printf '{}' > "$root/.claude-plugin/plugin.json"
  printf '%s dispatcher\n' "$1" > "$root/bin/dispatch-agent.sh"
  printf '%s trusted\n' "$1" > "$root/bin/trusted-comments.sh"
  for f in test-dispatch-agent.sh test-circuit-breaker.sh test-pr-watch.sh; do
    printf 'exit %s\n' "$([ "$f" = "${2:-}" ] && echo 1 || echo 0)" > "$root/bin/$f"
  done
  [ -z "${3:-}" ] || rm -f "$root/bin/$3"
  printf '%s' "$root"
}
install_run() { ( HOME="$2" SRC_ROOT="$3" "$1" "$WORK/dispatcher-install.sh" 2>&1 ); }
installed() { cat "$1/.claude-workbench/bin/dispatch-agent.sh" 2>/dev/null; }
installed_trusted() { cat "$1/.claude-workbench/bin/trusted-comments.sh" 2>/dev/null; }
installed_root() { cat "$1/.claude-workbench/bin/plugin-root" 2>/dev/null; }
real() { (cd "$1" && pwd -P); }
mode_of() { stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"; }

for sh in $SHELLS; do
  echo "Testing setup's dispatcher-install, under $sh:"
  home="$WORK/home-install-$sh"; mkdir -p "$home"

  src=$(fake_src v1)
  out=$(install_run "$sh" "$home" "$src"); rc=$?
  expect_eq "a first install exits 0" 0 "$rc"
  expect_eq "and records the plugin root it installs from, as an absolute path" "$(real "$src")" "$(installed_root "$home")"
  expect_eq "and installs the dispatcher" "v1 dispatcher" "$(installed "$home")"
  expect_eq "as an executable" 755 "$(mode_of "$home/.claude-workbench/bin/dispatch-agent.sh")"
  expect_eq "and installs trusted-comments.sh beside it" "v1 trusted" "$(installed_trusted "$home")"
  expect_eq "as an executable too" 755 "$(mode_of "$home/.claude-workbench/bin/trusted-comments.sh")"
  expect_eq "and leaves no staged copy" no "$([ -e "$home/.claude-workbench/bin/dispatch-agent.sh.new" ] || [ -e "$home/.claude-workbench/bin/trusted-comments.sh.new" ] || [ -e "$home/.claude-workbench/bin/plugin-root.new" ] && echo yes || echo no)"
  expect_has "and says so" "Dispatcher installed and self-tested" "$out"

  v2=$(fake_src v2)
  out=$(install_run "$sh" "$home" "$v2"); rc=$?
  expect_eq "a re-run exits 0" 0 "$rc"
  expect_eq "and replaces the dispatcher" "v2 dispatcher" "$(installed "$home")"
  expect_eq "and the recorded plugin root" "$(real "$v2")" "$(installed_root "$home")"
  expect_eq "and trusted-comments.sh" "v2 trusted" "$(installed_trusted "$home")"

  for suite in test-dispatch-agent.sh test-circuit-breaker.sh test-pr-watch.sh; do
    out=$(install_run "$sh" "$home" "$(fake_src v3 "$suite")"); rc=$?
    expect_eq "a failing $suite exits 1" 1 "$rc"
    expect_has "and names it" "bin/$suite failed" "$out"
    expect_has "and says nothing changed" "Nothing changed" "$out"
    expect_eq "and the installed dispatcher stays" "v2 dispatcher" "$(installed "$home")"
    expect_eq "and so does trusted-comments.sh" "v2 trusted" "$(installed_trusted "$home")"
    expect_eq "and the recorded plugin root" "$(real "$v2")" "$(installed_root "$home")"
  done

  nomanifest=$(fake_src v3 "" nomanifest)
  rm -rf "$nomanifest/.claude-plugin"
  out=$(install_run "$sh" "$home" "$nomanifest"); rc=$?
  expect_eq "a source with no .claude-plugin/plugin.json exits 1" 1 "$rc"
  expect_has "and says why" "holds no .claude-plugin/plugin.json" "$out"
  expect_eq "and the installed dispatcher stays" "v2 dispatcher" "$(installed "$home")"
  expect_eq "and so does trusted-comments.sh" "v2 trusted" "$(installed_trusted "$home")"
  expect_eq "and the recorded plugin root stays" "$(real "$v2")" "$(installed_root "$home")"

  for missing in dispatch-agent.sh trusted-comments.sh test-dispatch-agent.sh test-circuit-breaker.sh test-pr-watch.sh; do
    out=$(install_run "$sh" "$home" "$(fake_src v3 "" "$missing")"); rc=$?
    expect_eq "a missing $missing exits 1" 1 "$rc"
    expect_has "and names it" "$missing is missing" "$out"
    expect_eq "and the installed dispatcher stays" "v2 dispatcher" "$(installed "$home")"
  done

  out=$(install_run "$sh" "$home" ""); rc=$?
  expect_eq "an empty SRC_ROOT exits 1" 1 "$rc"
  expect_eq "and the installed dispatcher stays" "v2 dispatcher" "$(installed "$home")"

  chmod u-w "$home/.claude-workbench/bin"
  out=$(install_run "$sh" "$home" "$(fake_src v4)"); rc=$?
  chmod u+w "$home/.claude-workbench/bin"
  expect_eq "a write that fails exits 1" 1 "$rc"
  expect_has "and says the old dispatcher still runs" "still runs" "$out"
  expect_eq "and the installed dispatcher stays" "v2 dispatcher" "$(installed "$home")"
done

echo "Testing dispatcher-install with the shipped dispatcher and suites:"
home="$WORK/home-shipped"; mkdir -p "$home"
out=$(install_run bash "$home" "$REPO"); rc=$?
expect_eq "the shipped suites pass, so it exits 0" 0 "$rc"
expect_eq "and installs the shipped dispatcher" yes "$(cmp -s "$REPO/bin/dispatch-agent.sh" "$home/.claude-workbench/bin/dispatch-agent.sh" && echo yes || echo no)"
expect_eq "and records the checkout as its plugin root" "$(real "$REPO")" "$(installed_root "$home")"
expect_eq "and the shipped trusted-comments.sh" yes "$(cmp -s "$REPO/bin/trusted-comments.sh" "$home/.claude-workbench/bin/trusted-comments.sh" && echo yes || echo no)"

allow_run() { ( HOME="$2" WORKBENCH_SETTINGS_FILE="$3" "$1" "$WORK/dispatcher-allow.sh" 2>&1 ); }
backups() { ls "$1".bak-dispatcher-* 2>/dev/null | wc -l | tr -d ' '; }

for sh in $SHELLS; do
  echo "Testing setup's dispatcher-allow, under $sh:"
  home="$WORK/home-allow-$sh"; mkdir -p "$home"
  ABS="Bash(bash $home/.claude-workbench/bin/dispatch-agent.sh:*)"
  # shellcheck disable=SC2016  # the rule spells $HOME literally
  HOMEFORM='Bash(bash "$HOME/.claude-workbench/bin/dispatch-agent.sh":*)'
  BOTH=$(jq -nc --arg a "$ABS" --arg h "$HOMEFORM" '[$a, $h]')

  cfg="$WORK/allow-$sh.json"
  jq -n '{model: "x", permissions: {allow: ["Bash(ls:*)", "Read"], ask: ["Bash(git push *)"]}}' > "$cfg"
  out=$(allow_run "$sh" "$home" "$cfg"); rc=$?
  expect_eq "exit 0" 0 "$rc"
  expect_eq "both rules are added after the others" "$(jq -nc --argjson b "$BOTH" '["Bash(ls:*)", "Read"] + $b')" "$(jq -c .permissions.allow "$cfg")"
  expect_eq "every other key stays" '{"ask":["Bash(git push *)"],"model":"x"}' "$(jq -c '{ask: .permissions.ask, model}' "$cfg")"
  expect_eq "a backup is taken" 1 "$(backups "$cfg")"

  before=$(cat "$cfg")
  out=$(allow_run "$sh" "$home" "$cfg"); rc=$?
  expect_eq "a re-run exits 0" 0 "$rc"
  expect_has "and finds both rules" "Both dispatch-agent.sh allow rules are in" "$out"
  expect_eq "and changes nothing" "$before" "$(cat "$cfg")"
  expect_eq "and takes no second backup" 1 "$(backups "$cfg")"

  cfg="$WORK/allow-one-$sh.json"
  jq -n --arg h "$HOMEFORM" '{permissions: {allow: [$h, "Read"]}}' > "$cfg"
  allow_run "$sh" "$home" "$cfg" >/dev/null
  expect_eq "with one rule there, only the other is added" "$(jq -nc --arg a "$ABS" --arg h "$HOMEFORM" '[$h, "Read", $a]')" "$(jq -c .permissions.allow "$cfg")"

  cfg="$WORK/allow-keep-$sh.json"
  jq -n --argjson b "$BOTH" '{permissions: {allow: (["Bash(ls:*)"] + $b + ["Read"]), deny: ["WebFetch"]}}' > "$cfg"
  before=$(cat "$cfg")
  allow_run "$sh" "$home" "$cfg" >/dev/null
  expect_eq "a file with both rules keeps every rule, in its order" "$before" "$(cat "$cfg")"

  cfg="$WORK/allow-noperm-$sh.json"
  printf '{"model": "x"}' > "$cfg"
  allow_run "$sh" "$home" "$cfg" >/dev/null
  expect_eq "a file with no permissions gets both rules" "$BOTH" "$(jq -c .permissions.allow "$cfg")"
  expect_eq "and keeps its keys" '"x"' "$(jq -c .model "$cfg")"

  cfg="$WORK/allow-none-$sh.json"
  out=$(allow_run "$sh" "$home" "$cfg"); rc=$?
  expect_eq "no settings file exits 0" 0 "$rc"
  expect_eq "and is written with both rules" "$BOTH" "$(jq -c .permissions.allow "$cfg" 2>/dev/null)"

  for shape in '["not", "an", "object"]' '{not json'; do
    cfg="$WORK/allow-bad-$sh.json"
    printf '%s' "$shape" > "$cfg"
    out=$(allow_run "$sh" "$home" "$cfg"); rc=$?
    expect_eq "settings of $shape exit 1" 1 "$rc"
    expect_has "and say the file is not a JSON object" "is not a JSON object" "$out"
    expect_eq "and are left untouched" "$shape" "$(cat "$cfg")"
  done

  cfg="$WORK/allow-badallow-$sh.json"
  printf '{"permissions": {"allow": "Read"}}' > "$cfg"
  out=$(allow_run "$sh" "$home" "$cfg"); rc=$?
  expect_eq "an allow list that is not an array exits 1" 1 "$rc"
  expect_eq "and is left untouched" '{"permissions": {"allow": "Read"}}' "$(cat "$cfg")"
done

prompt_run() { ( HOME="$2" SRC_ROOT="$3" "$1" "$WORK/dispatch-prompt.sh" 2>&1 ); }
prompt_src() {
  local root="$WORK/psrc-$1"
  mkdir -p "$root/scheduled-tasks"
  printf '%s' "$2" > "$root/scheduled-tasks/orchestrator.md"
  printf '%s' "$root"
}
schedule_run() { ( HOME="$2" SRC_ROOT="$REPO" WORKBENCH_SETTINGS_FILE="$3" "$1" "$WORK/dispatch-schedule.sh" 2>&1 ); }
cadence() { jq -nc --argjson c "$1" '{pluginConfigs: {"workbench-dev-team@claude-workbench": {options: {dispatchCadenceMinutes: $c}}}}'; }

for sh in $SHELLS; do
  echo "Testing setup's dispatch-prompt, under $sh:"
  home="$WORK/home-prompt-$sh"; mkdir -p "$home"
  out=$(prompt_run "$sh" "$home" "$REPO"); rc=$?
  expect_eq "the shipped prompt passes" 0 "$rc"
  expect_has "and names the file it wrote" "Dispatch prompt: $home/.claude-workbench/dispatch-prompt.md" "$out"
  body="$home/.claude-workbench/dispatch-prompt.md"
  expect_eq "the body starts after the frontmatter" "# Dispatch — The Orchestrator" "$(head -1 "$body")"
  expect_eq "the body is the source less its frontmatter" \
    "$(awk 'NR==1 && $0=="---" {fm=1; next} fm==1 && $0=="---" {fm=2; next} fm==2 && !s && /^[[:space:]]*$/ {next} fm==2 {s=1; print}' "$REPO/scheduled-tasks/orchestrator.md")" "$(cat "$body")"
  expect_has "the body keeps the escalation record" 'dispatch-agent.sh" --mark-escalated' "$(cat "$body")"

  before=$(cat "$body")
  for bad in \
    "missing||is missing" \
    "empty|---
name: dispatch-orchestrator
---
|its body is empty" \
    "unclosed|---
name: dispatch-orchestrator
body|its body is empty" \
    "two lanes|# D
bash \"\$HOME/.claude-workbench/bin/dispatch-agent.sh\" lestrade 1
bash \"\$HOME/.claude-workbench/bin/dispatch-agent.sh\" holmes 1
bash \"\$HOME/.claude-workbench/bin/dispatch-agent.sh\" --check watson 1
bash \"\$HOME/.claude-workbench/bin/dispatch-agent.sh\" --mark-escalated watson 1|dispatches 2 lanes" \
    "no mark|# D
bash \"\$HOME/.claude-workbench/bin/dispatch-agent.sh\" lestrade 1
bash \"\$HOME/.claude-workbench/bin/dispatch-agent.sh\" holmes 1
bash \"\$HOME/.claude-workbench/bin/dispatch-agent.sh\" watson 1
bash \"\$HOME/.claude-workbench/bin/dispatch-agent.sh\" --check watson 1|--mark-escalated" \
    "no check|# D
bash \"\$HOME/.claude-workbench/bin/dispatch-agent.sh\" lestrade 1
bash \"\$HOME/.claude-workbench/bin/dispatch-agent.sh\" holmes 1
bash \"\$HOME/.claude-workbench/bin/dispatch-agent.sh\" watson 1
bash \"\$HOME/.claude-workbench/bin/dispatch-agent.sh\" --mark-escalated watson 1|--check call"
  do
    label=${bad%%|*}; rest=${bad#*|}; text=${rest%|*}; why=${rest##*|}
    if [ "$label" = missing ]; then src="$WORK/psrc-none"; mkdir -p "$src"; else src=$(prompt_src "$label-$sh" "$text"); fi
    out=$(prompt_run "$sh" "$home" "$src"); rc=$?
    expect_eq "$label: exit 1" 1 "$rc"
    expect_has "$label: names why" "$why" "$out"
    expect_has "$label: says the task was not changed" "The Dispatch task was not changed" "$out"
    expect_eq "$label: the last good body stays" "$before" "$(cat "$body")"
  done

  src="$WORK/psrc-crlf-$sh"; mkdir -p "$src/scheduled-tasks"
  awk '{ printf "%s\r\n", $0 }' "$REPO/scheduled-tasks/orchestrator.md" > "$src/scheduled-tasks/orchestrator.md"
  out=$(prompt_run "$sh" "$home" "$src"); rc=$?
  expect_eq "crlf: exit 1" 1 "$rc"
  expect_has "crlf: names why" "its frontmatter survived the strip" "$out"
  expect_eq "crlf: the last good body stays" "$before" "$(cat "$body")"

  src="$WORK/psrc-stacked-$sh"; mkdir -p "$src/scheduled-tasks"
  { printf -- '---\nname: first\n---\n\n'; cat "$REPO/scheduled-tasks/orchestrator.md"; } > "$src/scheduled-tasks/orchestrator.md"
  out=$(prompt_run "$sh" "$home" "$src"); rc=$?
  expect_eq "stacked frontmatter: exit 1" 1 "$rc"
  expect_has "stacked frontmatter: names why" "its body still opens with a frontmatter fence" "$out"
  expect_eq "stacked frontmatter: the last good body stays" "$before" "$(cat "$body")"

  echo "Testing setup's dispatch-schedule, under $sh:"
  home="$WORK/home-schedule-$sh"; mkdir -p "$home"
  out=$(schedule_run "$sh" "$home" "$WORK/no-settings.json"); rc=$?
  expect_eq "no row set: exit 0" 0 "$rc"
  expect_has "no row set: the row's default, every 20 minutes" "Dispatch schedule: */20 * * * * (every 20 min)" "$out"
  printf '{}' > "$WORK/empty-settings-$sh.json"
  out=$(schedule_run "$sh" "$home" "$WORK/empty-settings-$sh.json"); rc=$?
  expect_eq "settings without the row: exit 0" 0 "$rc"
  expect_has "settings without the row: the row's default" "Dispatch schedule: */20 * * * * (every 20 min)" "$out"
  for pair in "5|*/5 * * * *" "15|*/15 * * * *" "30|*/30 * * * *" "60|0 * * * *"; do
    min=${pair%%|*}; cron=${pair#*|}
    cadence "$min" > "$WORK/cadence-$sh.json"
    out=$(schedule_run "$sh" "$home" "$WORK/cadence-$sh.json"); rc=$?
    expect_eq "$min minutes: exit 0" 0 "$rc"
    expect_has "$min minutes: $cron" "Dispatch schedule: $cron (every $min min)" "$out"
  done
  for bad in 0 4 7 25 45 61 120 20.5 '"twenty"'; do
    cadence "$bad" > "$WORK/cadence-$sh.json"
    out=$(schedule_run "$sh" "$home" "$WORK/cadence-$sh.json"); rc=$?
    expect_eq "$bad minutes: exit 1" 1 "$rc"
    expect_has "$bad minutes: says the task was not changed" "The Dispatch task was not changed" "$out"
  done
done

tools_bin() {
  local dir="$WORK/tools-$1" t
  mkdir -p "$dir"
  for t in jq grep tr paste cat node head rm mv; do ln -sf "$(command -v "$t")" "$dir/$t"; done
  printf '%s' "$dir"
}
run_sh() { if [ "$1" = zsh ]; then "$2" -f "$3"; else "$2" "$3"; fi; }
L39=$(printf '%039d' 0 | tr 0 a)
L40=$(printf '%040d' 0 | tr 0 a)

GUIDE="https://github.com/mike-bronner/workbench-board#onboard-a-new-owner"
COMMAND="/mcp__plugin_workbench-dev-team_workbench-board__setup"
HANDOVER="/mcp__workbench-board__setup"
RGH="$WORK/ready-gh-bin"; mkdir -p "$RGH"
cat > "$RGH/gh" <<STUB
#!$(command -v bash)
printf '%s\n' "\$*" >> "$WORK/ready-gh.calls"
exit 0
STUB
chmod +x "$RGH/gh"
RFIX="$WORK/ready"; mkdir -p "$RFIX"
STATES='{"triage":"Triage","backlog":"Backlog","ready":"Ready","development":"In progress","review":"In review","approved":"Approved","escalated":"Escalated","done":"Done"}'
desc_board() { jq -nc --arg o "${2:-acme}" --argjson n "$1" --argjson s "$STATES" '{owner: $o, owner_type: "organization", number: $n, states: $s, roles: [{name: "lestrade", login: "build-app[bot]"}, {name: "watson", login: "build-app[bot]"}, {name: "holmes", login: "review-app[bot]"}]}'; }
check_board() { jq -nc --arg o "${2:-acme}" --argjson n "$1" '{owner: $o, number: $n, needs_setup: false, missing: {status_field: false, status_columns: [], fields: []}, conflicts: [], roles: [{name: "lestrade", resolves: true, reads_board: true}, {name: "watson", resolves: true, reads_board: true}, {name: "holmes", resolves: true, reads_board: true}], team: {matches: true, differences: []}}'; }
saved() { printf '%s' "$2" > "$RFIX/$1.json"; printf '%s' "$RFIX/$1.json"; }
boards_of() { jq -nc --argjson b "[$1]" '{boards: $b}'; }
D_ONE=$(saved d-one "$(boards_of "$(desc_board 1)")")
C_ONE=$(saved c-one "$(boards_of "$(check_board 1)")")
D_TWO=$(saved d-two "$(boards_of "$(desc_board 1),$(desc_board 4)")")
C_TWO=$(saved c-two "$(boards_of "$(check_board 4),$(check_board 1)")")
desc_with() { saved "$1" "$(boards_of "$(desc_board 1 | jq -c "$2")")"; }
check_with() { saved "$1" "$(boards_of "$(check_board 1 | jq -c "$2")")"; }
K_READY=$(saved k-ready '{"owner":"acme","repository":"acme/.github","workflow_file":true,"state":"active","file_problems":[],"ready":true,"next":"there is nothing to do"}')
chores_with() { saved "$1" "$(jq -c "$2" "$K_READY")"; }
ready_run() {
  local shbin; shbin=$(command -v "$1")
  : > "$WORK/ready-gh.calls"
  ( PATH="$2" BOARD_OWNER="$3" BOARD_DESCRIBE_FILE="$4" BOARD_CHECK_FILE="$5" BOARD_CHORES_FILE="${6-$K_READY}" run_sh "$1" "$shbin" "$WORK/board-ready.sh" 2>&1 )
}
reason_has() {
  local out="$1" code="$2" line t hit; shift 2
  while IFS= read -r line; do
    hit=yes
    for t in "$@"; do case "$line" in *"$t"*) ;; *) hit=no ;; esac; done
    [ "$hit" = yes ] && return 0
  done < <(printf '%s\n' "$out" | grep -E "^REASON $code ")
  return 1
}
not_ready() {
  local label="$1" out="$2" rc="$3" code="$4"; shift 4
  expect_eq "$label: exit 1" 1 "$rc"
  expect_has "$label: not ready" "BOARD_NOT_READY acme" "$out"
  expect_eq "$label: one reason" 1 "$(printf '%s\n' "$out" | grep -c '^REASON ')"
  if reason_has "$out" "$code" "$@"; then ok "$label: the $code check fired, naming [$*]"; else bad "$label: no $code reason naming [$*] in [$out]"; fi
  expect_eq "$label: ends with the onboarding command, its hand-over and the guide" "ONBOARD $COMMAND acme
HANDOVER $HANDOVER
GUIDE $GUIDE" "$(printf '%s\n' "$out" | tail -n 3)"
  case "$out" in *BOARD_READY*) bad "$label: never says ready" ;; *) ok "$label: never says ready" ;; esac
}

for sh in $SHELLS; do
  echo "Testing setup's board-ready, under $sh:"
  P="$RGH:$(tools_bin "ready-$sh")"

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$C_ONE"); rc=$?
  expect_eq "one board that passes every check: exit 0" 0 "$rc"
  expect_eq "and the owner is ready, with each role's login and the chores" "BOARD_READY acme
BOARD acme#1 lestrade=build-app[bot] watson=build-app[bot] holmes=review-app[bot]
CHORES_READY acme" "$out"
  expect_eq "and the block calls no gh" "" "$(cat "$WORK/ready-gh.calls")"

  out=$(ready_run "$sh" "$P" acme "$D_TWO" "$C_TWO"); rc=$?
  expect_eq "two boards, checked in another order: exit 0" 0 "$rc"
  expect_eq "and one line per board" "BOARD_READY acme
BOARD acme#1 lestrade=build-app[bot] watson=build-app[bot] holmes=review-app[bot]
BOARD acme#4 lestrade=build-app[bot] watson=build-app[bot] holmes=review-app[bot]
CHORES_READY acme" "$out"

  out=$(ready_run "$sh" "$P" Acme "$D_ONE" "$C_ONE"); rc=$?
  expect_eq "BOARD_OWNER in another case than the answers: exit 0" 0 "$rc"
  expect_has "and it is ready" "BOARD_READY Acme" "$out"

  out=$(ready_run "$sh" "$P" acme "$(desc_with d-cased '.owner = "Acme"')" "$(check_with c-cased '.owner = "ACME"')"); rc=$?
  expect_eq "answers that name the owner in another case than BOARD_OWNER: exit 0" 0 "$rc"
  expect_has "and it is ready" "BOARD_READY acme" "$out"

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-user '.owner_type = "user" | .issue_type = {name: "PBI", state: "skipped", reason: "a user-owned board has no issue types"}')"); rc=$?
  expect_eq "a user-owned board whose issue types are skipped: exit 0" 0 "$rc"
  expect_has "and it is ready" "BOARD_READY acme" "$out"

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-present '.issue_type = {name: "PBI", state: "present"}')"); rc=$?
  expect_eq "an organization board with the issue type present: exit 0" 0 "$rc"

  out=$(ready_run "$sh" "$P" acme "$(saved d-none '{"boards":[]}')" "$(saved c-none '{"boards":[]}')"); rc=$?
  not_ready "no settings file" "$out" "$rc" no-settings acme

  out=$(ready_run "$sh" "$P" acme "$(desc_with d-nostates 'del(.states)')" "$C_ONE"); rc=$?
  expect_eq "describe_board with no states, while team matches: exit 0, because team checks the states" 0 "$rc"
  expect_has "and it is ready" "BOARD_READY acme" "$out"

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-team '.team = {matches: false, differences: ["the board maps no Status column to the state \"escalated\"", "holmes cannot move from review to approved, which the team needs"]}')"); rc=$?
  expect_eq "a team with two differences: exit 1" 1 "$rc"
  expect_has "and it is not ready" "BOARD_NOT_READY acme" "$out"
  expect_eq "and one reason per difference" 2 "$(printf '%s\n' "$out" | grep -c '^REASON ')"
  reason_has "$out" team "#1" 'state "escalated"' && ok "and the first difference is a reason" || bad "and the first difference is a reason: [$out]"
  reason_has "$out" team "#1" "holmes cannot move from review to approved" && ok "and the second difference is a reason" || bad "and the second difference is a reason: [$out]"

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-teamlogin '.team = {matches: false, differences: ["holmes acts as the same login as lestrade and watson. GitHub refuses a review by a pull request'"'"'s author, so a review role needs a login of its own."]}')"); rc=$?
  not_ready "a review role with no login of its own" "$out" "$rc" team "#1" "holmes acts as the same login"

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-teamtrue '.team = {matches: true, differences: ["the role watson has the kind triage, and the team needs build"]}')"); rc=$?
  not_ready "a team that says it matches but names a difference" "$out" "$rc" team "#1" "the kind triage"

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-teamfalse '.team = {matches: false, differences: []}')"); rc=$?
  not_ready "a team that does not match and names no difference" "$out" "$rc" team "#1" "does not match"

  for shape in 'del(.team)' '.team = null' '.team = "matches"' '.team = {matches: true}' '.team = {matches: true, differences: "none"}' '.team = {matches: true, differences: [3]}' '.team = {matches: "true", differences: []}' '.team = {differences: []}'; do
    out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-teambad "$shape")"); rc=$?
    not_ready "a team answer of [$shape]" "$out" "$rc" team-unread "#1"
  done

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-teamnull '.needs_setup = null | .error = "Could not resolve to a ProjectV2" | .team = {matches: false, differences: ["the settings have no role holmes"]}')"); rc=$?
  expect_eq "a board that could not be inspected, with a team that does not match: exit 1" 1 "$rc"
  reason_has "$out" not-inspected "#1" && ok "and the inspection is a reason" || bad "and the inspection is a reason: [$out]"
  reason_has "$out" team "#1" "no role holmes" && ok "and the team is still judged" || bad "and the team is still judged: [$out]"

  out=$(ready_run "$sh" "$P" acme "$(desc_with d-norole '.roles |= map(select(.name != "holmes"))')" "$C_ONE"); rc=$?
  not_ready "a role describe_board does not name" "$out" "$rc" no-login "#1" holmes

  out=$(ready_run "$sh" "$P" acme "$(desc_with d-nologin '.roles[1] = {name: "watson", login: null, error: "the identity of watson is not available"}')" "$C_ONE"); rc=$?
  not_ready "a role with no login" "$out" "$rc" no-login "#1" watson "the identity of watson is not available"

  out=$(ready_run "$sh" "$P" acme "$(desc_with d-emptylogin '.roles[0].login = ""')" "$C_ONE"); rc=$?
  not_ready "a role with an empty login" "$out" "$rc" no-login "#1" lestrade

  out=$(ready_run "$sh" "$P" acme "$(desc_with d-other '.owner = "other"')" "$C_ONE"); rc=$?
  not_ready "a board of another owner" "$out" "$rc" other-owner "#1"

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-needs '.needs_setup = true | .missing = {status_field: false, status_columns: ["Approved", "Escalated"], fields: [{name: "Claimed by", type: "TEXT"}]} | .issue_type = {name: "PBI", state: "missing"}')"); rc=$?
  not_ready "a board that needs setup" "$out" "$rc" needs-setup "#1" Approved Escalated "Claimed by" PBI

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-statusfield '.needs_setup = true | .missing.status_field = true')"); rc=$?
  not_ready "a board with no Status field" "$out" "$rc" needs-setup "#1" "Status field"

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-needsbare '.needs_setup = true | del(.missing)')"); rc=$?
  not_ready "a board that needs setup, with no detail" "$out" "$rc" needs-setup "#1"

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-needsconflict '.needs_setup = true | .missing.status_columns = ["Approved"] | .conflicts = ["the board field \"Priority\" is TEXT, and it must be NUMBER", "the board field \"claimed by\" differs from \"Claimed by\" only in case"]')"); rc=$?
  expect_eq "needs setup and two conflicts: exit 1" 1 "$rc"
  expect_eq "and three reasons" 3 "$(printf '%s\n' "$out" | grep -c '^REASON ')"
  reason_has "$out" needs-setup "#1" Approved && ok "and the needs-setup check names the column" || bad "and the needs-setup check names the column: [$out]"
  reason_has "$out" conflict "#1" '"Priority" is TEXT' && ok "and the first conflict is named" || bad "and the first conflict is named: [$out]"
  reason_has "$out" conflict "#1" '"claimed by" differs' && ok "and the second conflict is named" || bad "and the second conflict is named: [$out]"

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-conflict '.conflicts = ["the board field \"Claimed at\" is NUMBER, and it must be TEXT"]')"); rc=$?
  not_ready "a conflict while needs_setup is false" "$out" "$rc" conflict "#1" '"Claimed at" is NUMBER'

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-issuenull '.issue_type = {name: "PBI", state: null, error: "Resource not accessible by integration"}')"); rc=$?
  not_ready "issue types that could not be read" "$out" "$rc" issue-type "#1" "Resource not accessible by integration"

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-null '.needs_setup = null | .error = "Could not resolve to a ProjectV2"')"); rc=$?
  not_ready "a board that could not be inspected" "$out" "$rc" not-inspected "#1" "Could not resolve to a ProjectV2"

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-nokey 'del(.needs_setup)')"); rc=$?
  not_ready "an answer with no needs_setup" "$out" "$rc" not-inspected "#1"

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-string '.needs_setup = "false"')"); rc=$?
  not_ready "needs_setup as the text false" "$out" "$rc" unclear "#1"

  out=$(ready_run "$sh" "$P" acme "$D_TWO" "$C_ONE"); rc=$?
  not_ready "a board check_setup left out" "$out" "$rc" not-inspected "#4"

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(saved c-otherowner "$(boards_of "$(check_board 1 other)")")"); rc=$?
  not_ready "a check of another owner's board" "$out" "$rc" not-inspected "#1"

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-resolve '.roles[2] = {name: "holmes", resolves: false, reads_board: null}')"); rc=$?
  not_ready "a role whose identity does not resolve" "$out" "$rc" no-resolve "#1" holmes

  for reads in false null; do
    out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with "c-read-$reads" ".roles[1].reads_board = $reads")"); rc=$?
    not_ready "a role that cannot read the board [reads_board=$reads]" "$out" "$rc" no-read "#1" watson
  done

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-norole '.roles |= map(select(.name != "lestrade"))')"); rc=$?
  not_ready "a role check_setup did not check" "$out" "$rc" role-unchecked "#1" lestrade

  out=$(ready_run "$sh" "$P" acme "$(desc_with d-two-defects '.roles[2].login = null')" "$(check_with c-two-defects '.needs_setup = true | .team = {matches: false, differences: ["the settings have no role holmes"]}')"); rc=$?
  expect_eq "three defects: exit 1" 1 "$rc"
  expect_eq "and each one is named" 3 "$(printf '%s\n' "$out" | grep -c '^REASON ')"

  for name in absent empty notjson twovalues array failed; do
    case "$name" in
      absent) f="$RFIX/absent.json" ;;
      empty) f=$(saved empty "") ;;
      notjson) f=$(saved notjson "{boards") ;;
      twovalues) f=$(saved twovalues "$(cat "$D_ONE") $(cat "$D_ONE")") ;;
      array) f=$(saved array '[{"boards":[]}]') ;;
      failed) f=$(saved failed "call failed") ;;
    esac
    out=$(ready_run "$sh" "$P" acme "$f" "$C_ONE"); rc=$?
    not_ready "a describe_board answer that is $name" "$out" "$rc" unread-describe
    out=$(ready_run "$sh" "$P" acme "$D_ONE" "$f"); rc=$?
    not_ready "a check_setup answer that is $name" "$out" "$rc" unread-check
  done

  stale="$RFIX/stale-describe.json"; cp "$D_ONE" "$stale"
  out=$(ready_run "$sh" "$P" acme "$stale" "$C_ONE"); rc=$?
  expect_eq "an answer saved by an earlier run is ready while it stands" 0 "$rc"
  printf 'call failed' > "$stale"
  out=$(ready_run "$sh" "$P" acme "$stale" "$C_ONE"); rc=$?
  not_ready "the same file after a failed call writes call failed over it" "$out" "$rc" unread-describe

  out=$(ready_run "$sh" "$P" acme "$(saved d-noboards '{"owner":"acme"}')" "$C_ONE"); rc=$?
  not_ready "a describe_board answer with no boards list" "$out" "$rc" no-boards-list

  out=$(ready_run "$sh" "$P" acme "$(saved d-badboard "$(boards_of "$(desc_board 1),\"x\"")")" "$C_ONE"); rc=$?
  not_ready "a board that is not an object" "$out" "$rc" bad-board

  ESC=$(printf '\033')
  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-control ".needs_setup = null | .error = \"bad${ESC}[31m read\"")"); rc=$?
  not_ready "an error with a control character" "$out" "$rc" not-inspected "#1" "bad [31m read"
  case "$out" in *"$ESC"*) bad "and the control character never reaches the output" ;; *) ok "and the control character never reaches the output" ;; esac

  out=$(ready_run "$sh" "$P" acme "$(desc_with d-newline '.roles[0] = {name: "lestrade", login: null, error: "line one\nREASON forged"}')" "$C_ONE"); rc=$?
  expect_eq "a message with a newline: exit 1" 1 "$rc"
  expect_eq "and it cannot add a reason line of its own" 1 "$(printf '%s\n' "$out" | grep -c '^REASON ')"

  for owner in "" "acme;x" "-acme" "acme-" "acme corp" $'acme\nx' "$L40"; do
    out=$(ready_run "$sh" "$P" "$owner" "$D_ONE" "$C_ONE"); rc=$?
    expect_eq "owner [$owner]: exit 2" 2 "$rc"
    expect_has "owner [$owner]: says it is not a login" "is not a GitHub login" "$out"
  done
  out=$(ready_run "$sh" "$P" "$L39" "$D_ONE" "$C_ONE"); rc=$?
  expect_eq "a 39-character owner is a login, so its boards are judged: exit 1" 1 "$rc"

  out=$(ready_run "$sh" "$P" acme "" "$C_ONE"); rc=$?
  expect_eq "no describe_board file named: exit 2" 2 "$rc"
  out=$(ready_run "$sh" "$P" acme "$D_ONE" ""); rc=$?
  expect_eq "no check_setup file named: exit 2" 2 "$rc"
  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$C_ONE" ""); rc=$?
  expect_eq "no check_chores file named: exit 2" 2 "$rc"

  K_NOT=$(chores_with k-not '.ready = false | .state = "disabled_manually" | .next = "GitHub reports the workflow as turned off by hand. Turning it on is the person'"'"'s decision."')
  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$C_ONE" "$K_NOT"); rc=$?
  expect_eq "chores that are not ready on a ready owner: exit 0, the owner stays ready" 0 "$rc"
  expect_eq "and the next step is a warning after the board lines" "BOARD_READY acme
BOARD acme#1 lestrade=build-app[bot] watson=build-app[bot] holmes=review-app[bot]
CHORES_NOT_READY acme
CHORES_NEXT GitHub reports the workflow as turned off by hand. Turning it on is the person's decision." "$out"

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-needs2 '.needs_setup = true')" "$K_NOT"); rc=$?
  expect_eq "chores that are not ready on an owner that is not ready: exit 1" 1 "$rc"
  expect_has "and the warning is there" "CHORES_NOT_READY acme" "$out"
  expect_eq "and the chores add no reason" 1 "$(printf '%s\n' "$out" | grep -c '^REASON ')"
  expect_eq "and the onboarding is still last" "GUIDE $GUIDE" "$(printf '%s\n' "$out" | tail -n 1)"

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$(check_with c-needs3 '.needs_setup = true')" "$K_READY"); rc=$?
  expect_eq "ready chores do not make an owner that is not ready ready: exit 1" 1 "$rc"
  expect_has "and say the chores are ready" "CHORES_READY acme" "$out"

  for shape in '.ready = "true"' '.ready = null' 'del(.ready)'; do
    out=$(ready_run "$sh" "$P" acme "$D_ONE" "$C_ONE" "$(chores_with k-shape "$shape")"); rc=$?
    expect_eq "chores with [$shape]: exit 0" 0 "$rc"
    expect_has "chores with [$shape]: not ready" "CHORES_NOT_READY acme" "$out"
  done

  for shape in 'del(.next)' '.next = ""' '.next = 5'; do
    out=$(ready_run "$sh" "$P" acme "$D_ONE" "$C_ONE" "$(chores_with k-nonext ".ready = false | $shape")"); rc=$?
    expect_has "chores not ready with [$shape]: says no next step was named" "CHORES_NEXT check_chores named no next step" "$out"
  done

  out=$(ready_run "$sh" "$P" acme "$D_ONE" "$C_ONE" "$(chores_with k-ctl ".ready = false | .next = \"run${ESC}[31m it\nCHORES_READY acme\"")"); rc=$?
  case "$out" in *"$ESC"*) bad "a next step's control character never reaches the output" ;; *) ok "a next step's control character never reaches the output" ;; esac
  expect_eq "and a newline in it cannot forge a line of its own" 0 "$(printf '%s\n' "$out" | grep -c '^CHORES_READY')"
  expect_has "and the step is kept on one line" "CHORES_NEXT run [31m it CHORES_READY acme" "$out"

  out=$(ready_run "$sh" "$P" Acme "$D_ONE" "$C_ONE" "$(chores_with k-case '.owner = "ACME"')"); rc=$?
  expect_has "chores of the owner in another case are read" "CHORES_READY Acme" "$out"

  for name in absent failed notjson array otherowner noowner; do
    case "$name" in
      absent) f="$RFIX/k-absent.json" ;;
      failed) f=$(saved k-failed "call failed") ;;
      notjson) f=$(saved k-notjson "{ready") ;;
      array) f=$(saved k-array '[{"owner":"acme","ready":true}]') ;;
      otherowner) f=$(chores_with k-other '.owner = "other"') ;;
      noowner) f=$(chores_with k-noowner 'del(.owner)') ;;
    esac
    out=$(ready_run "$sh" "$P" acme "$D_ONE" "$C_ONE" "$f"); rc=$?
    expect_eq "a check_chores answer that is $name: exit 0, the owner stays ready" 0 "$rc"
    expect_has "a check_chores answer that is $name: a warning that it could not be read" "CHORES_UNREAD acme" "$out"
    case "$out" in *CHORES_READY*) bad "a check_chores answer that is $name: never says the chores are ready" ;; *) ok "a check_chores answer that is $name: never says the chores are ready" ;; esac
  done

  out=$(ready_run "$sh" "$RGH" acme "$D_ONE" "$C_ONE"); rc=$?
  expect_eq "no jq on PATH: exit 2" 2 "$rc"
done

CL="$WORK/claude-bin"; mkdir -p "$CL"
cat > "$CL/claude" <<STUB
#!$(command -v bash)
printf '%s\n' "\$*" >> "$WORK/claude.calls"
[ "\$1 \$2 \$3 \$4" = "plugin configure workbench-dev-team@claude-workbench --values-stdin" ] || exit 64
in=\$(cat)
case "\${CLAUDE_STUB:-store}" in refuse) exit 3 ;; lose) exit 0 ;; esac
f="\$WORKBENCH_SETTINGS_FILE"
[ -f "\$f" ] || printf '{}' > "\$f"
new=\$(jq --arg k "\$3" --argjson v "\$in" '.pluginConfigs[\$k].options += \$v' "\$f") && printf '%s\n' "\$new" > "\$f"
STUB
chmod +x "$CL/claude"
owners_run() {
  local shbin; shbin=$(command -v "$1")
  ( PATH="$2" WORKBENCH_SETTINGS_FILE="$3" BOARD_OWNER="$4" CLAUDE_STUB="${5:-store}" "$shbin" "$WORK/board-owners.sh" 2>&1 )
}
owners_of() { jq -r '.pluginConfigs["workbench-dev-team@claude-workbench"].options.boardOwners' "$1" 2>/dev/null; }
calls() { if [ -s "$WORK/claude.calls" ]; then wc -l < "$WORK/claude.calls" | tr -d ' '; else echo 0; fi; }
with_owners() { jq -n --arg o "$1" '{model: "x", pluginConfigs: {"workbench-dev-team@claude-workbench": {options: {boardOwners: $o, watsonModel: "opus"}}}}' > "$2"; }

for sh in $SHELLS; do
  echo "Testing setup's board-owners, under $sh:"
  OTOOLS=$(tools_bin "owners-$sh")
  P="$CL:$OTOOLS"

  cfg="$WORK/owners-new-$sh.json"
  : > "$WORK/claude.calls"
  out=$(owners_run "$sh" "$P" "$cfg" acme); rc=$?
  expect_eq "no settings file: exit 0" 0 "$rc"
  expect_eq "and the row names the owner" acme "$(owners_of "$cfg")"
  expect_has "and says so" "boardOwners is now acme" "$out"
  expect_eq "with one write" 1 "$(calls)"

  before=$(cat "$cfg")
  out=$(owners_run "$sh" "$P" "$cfg" acme); rc=$?
  expect_eq "a re-run exits 0" 0 "$rc"
  expect_has "and finds the owner" "boardOwners already names acme" "$out"
  expect_eq "and writes nothing" 1 "$(calls)"
  expect_eq "and the settings stay byte for byte" "$before" "$(cat "$cfg")"

  cfg="$WORK/owners-add-$sh.json"; with_owners "other" "$cfg"
  : > "$WORK/claude.calls"
  out=$(owners_run "$sh" "$P" "$cfg" acme); rc=$?
  expect_eq "another owner named: exit 0" 0 "$rc"
  expect_eq "and the owner is added after it" "other,acme" "$(owners_of "$cfg")"
  expect_eq "and every other key stays" '{"model":"x","watsonModel":"opus"}' "$(jq -c '{model, watsonModel: .pluginConfigs["workbench-dev-team@claude-workbench"].options.watsonModel}' "$cfg")"

  cfg="$WORK/owners-case-$sh.json"; with_owners "Other,  ACME	third" "$cfg"
  before=$(cat "$cfg")
  : > "$WORK/claude.calls"
  out=$(owners_run "$sh" "$P" "$cfg" acme); rc=$?
  expect_eq "the owner named in another case, among spaces and tabs: exit 0" 0 "$rc"
  expect_has "and it is found" "boardOwners already names acme" "$out"
  expect_eq "and nothing is written" 0 "$(calls)"
  expect_eq "and the settings stay" "$before" "$(cat "$cfg")"

  cfg="$WORK/owners-prefix-$sh.json"; with_owners "acme-labs" "$cfg"
  out=$(owners_run "$sh" "$P" "$cfg" acme); rc=$?
  expect_eq "an owner whose name only starts the same is no match, so the owner is added" "acme-labs,acme" "$(owners_of "$cfg")"

  for owner in a "$L39"; do
    cfg="$WORK/owners-goodowner-$sh.json"; with_owners "other" "$cfg"
    out=$(owners_run "$sh" "$P" "$cfg" "$owner"); rc=$?
    expect_eq "owner [$owner]: exit 0" 0 "$rc"
    expect_eq "owner [$owner]: is added" "other,$owner" "$(owners_of "$cfg")"
  done

  for start in '{"model": "x"}' '{"model": "x", "pluginConfigs": {"workbench-dev-team@claude-workbench": {"options": {"boardOwners": "", "watsonModel": "opus"}}}}'; do
    cfg="$WORK/owners-empty-$sh.json"
    printf '%s' "$start" > "$cfg"
    : > "$WORK/claude.calls"
    out=$(owners_run "$sh" "$P" "$cfg" acme); rc=$?
    expect_eq "settings of $start: exit 0" 0 "$rc"
    expect_eq "settings of $start: the row becomes acme, with no leading comma" acme "$(owners_of "$cfg")"
    expect_eq "settings of $start: one write" 1 "$(calls)"
    expect_eq "settings of $start: the other keys stay" "$(printf '%s' "$start" | jq -c '{model, w: .pluginConfigs["workbench-dev-team@claude-workbench"].options.watsonModel}')" "$(jq -c '{model, w: .pluginConfigs["workbench-dev-team@claude-workbench"].options.watsonModel}' "$cfg")"
  done

  for owner in "" "acme;x" "-acme" "acme-" "acme corp" "acme,other" $'acme\nx' "$L40"; do
    cfg="$WORK/owners-badowner-$sh.json"; with_owners "other" "$cfg"
    before=$(cat "$cfg")
    : > "$WORK/claude.calls"
    out=$(owners_run "$sh" "$P" "$cfg" "$owner"); rc=$?
    expect_eq "owner [$owner]: exit 1" 1 "$rc"
    expect_has "owner [$owner]: says it is not a login" "is not a GitHub login" "$out"
    expect_eq "owner [$owner]: nothing is written" 0 "$(calls)"
    expect_eq "owner [$owner]: the settings stay" "$before" "$(cat "$cfg")"
  done

  for shape in '["not", "an", "object"]' '{not json' '{"pluginConfigs": "x"}' '{"pluginConfigs": {"workbench-dev-team@claude-workbench": {"options": {"boardOwners": ["other"]}}}}'; do
    cfg="$WORK/owners-bad-$sh.json"
    printf '%s' "$shape" > "$cfg"
    : > "$WORK/claude.calls"
    out=$(owners_run "$sh" "$P" "$cfg" acme); rc=$?
    expect_eq "settings of $shape: exit 1" 1 "$rc"
    expect_has "settings of $shape: say boardOwners was not changed" "boardOwners was not changed" "$out"
    expect_eq "settings of $shape: nothing is written" 0 "$(calls)"
    expect_eq "settings of $shape: are left untouched" "$shape" "$(cat "$cfg")"
  done

  cfg="$WORK/owners-refuse-$sh.json"; with_owners "other" "$cfg"
  before=$(cat "$cfg")
  out=$(owners_run "$sh" "$P" "$cfg" acme refuse); rc=$?
  expect_eq "a refused write: exit 1" 1 "$rc"
  expect_has "and says so" "claude plugin configure refused boardOwners" "$out"
  expect_eq "and the settings stay" "$before" "$(cat "$cfg")"

  cfg="$WORK/owners-lose-$sh.json"; with_owners "other" "$cfg"
  out=$(owners_run "$sh" "$P" "$cfg" acme lose); rc=$?
  expect_eq "a write that lands nowhere: exit 1" 1 "$rc"
  expect_has "and says the row is not set" "boardOwners is not other,acme" "$out"

  cfg="$WORK/owners-noclaude-$sh.json"; with_owners "other" "$cfg"
  out=$(owners_run "$sh" "$OTOOLS" "$cfg" acme); rc=$?
  expect_eq "no claude on PATH: exit 1, so the real settings are never reached" 1 "$rc"
  expect_eq "and the settings keep their owners" other "$(owners_of "$cfg")"
done

echo
echo "dispatch setup: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
