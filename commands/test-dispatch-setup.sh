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

for block in board-settings-read board-apps chores-state chores-secrets chores-run board-owners dispatcher-install dispatcher-allow dispatch-prompt dispatch-schedule; do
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

SEC="$WORK/sec-bin"; mkdir -p "$SEC"
cat > "$SEC/security" <<STUB
#!$(command -v bash)
printf '%s\n' "\$*" >> "$WORK/security.calls"
case "\$*" in *" -w"|*" -w "*|*" -g"|*" -g "*) exit 99 ;; esac
[ "\$#" -eq 5 ] && [ "\$1 \$2 \$4" = "find-generic-password -s -a" ] || exit 98
[ "\$3 \$5" = "\${STUB_ERROR:-}" ] && exit 36
printf '%s\n' "\${STUB_PRESENT:-}" | grep -Fqx -- "\$3 \$5" && exit 0
exit 44
STUB
chmod +x "$SEC/security"
PIN="github:mike-bronner/workbench-board#0123456789abcdef0123456789abcdef01234567"
manifest() { jq -n --arg a "$1" '{mcpServers: {"workbench-board": {command: "npx", args: ["-y", $a]}}}' > "$WORK/manifest-$2.json"; printf '%s' "$WORK/manifest-$2.json"; }
L39=$(printf '%039d' 0 | tr 0 a)
L40=$(printf '%040d' 0 | tr 0 a)
L129=$(printf '%0129d' 0 | tr 0 a)
NBSP=$(printf '\302\240')
pinned_manifest() { manifest "\${WORKBENCH_BOARD_PACKAGE:-$1}" "$2"; }
GOOD_MANIFEST=$(pinned_manifest "$PIN" good)
SHARED="workbench-board build-app
workbench-board review-app"
ACME="workbench-board acme/build-app
workbench-board acme/review-app"

FIX="$WORK/settings"; mkdir -p "$FIX"
printf '# no settings file\n' > "$FIX/none.yml"; F_NONE="$FIX/none.yml"
: > "$FIX/empty.yml"
cat > "$FIX/generated.yml" <<'YML'
boards:
  - owner: mike-bronner
    ownerType: organization
    project: 3
    repos:
      - mike-bronner/workbench-dev-team
    statuses:
      triage: Triage
      escalated: "Escalated: waiting for a decision from the person who owns the board, written long enough to fold"
identities:
  build-app:
    mode: app
    appId: 11
    privateKey:
      keychain:
        service: workbench-board
        account: build-app
      env: BUILD_APP_KEY
roles:
  watson:
    kind: build
    identity: build-app
claims:
  byField: Claimed by
  atField: Claimed at
  staleAfterMinutes: 240
flare: {}
YML
F_GEN="$FIX/generated.yml"
printf 'roles:\n  watson:\n    kind: build\n    identity: build-app # a\302\240#comment\n' > "$FIX/nbsp.yml"
F_NBSP="$FIX/nbsp.yml"

ANS="$WORK/answers"; mkdir -p "$ANS"
app_id() { jq -nc --arg s "$1" --arg a "$2" --argjson id "$3" '{mode: "app", appId: $id, privateKey: {keychain: {service: $s, account: $a}, env: "APP_KEY"}}'; }
TOKEN_ID='{"mode":"token","env":"REVIEW_TOKEN"}'
answer() {
  jq -n --arg o "$2" --arg bn "$3" --argjson bi "$4" --arg rn "$5" --argjson ri "$6" '
    {owner: $o, owner_type: "organization",
     boards: [{project: 1, repos: ["\($o)/api"]}], shared_repos: [],
     proposal: {
       boards: [{owner: $o, ownerType: "organization", project: 1, repos: ["\($o)/api"], statuses: {triage: "Triage"}}],
       identities: ({($bn): $bi} + {($rn): $ri}),
       roles: {lestrade: {kind: "triage", identity: $bn}, watson: {kind: "build", identity: $bn, lane: ["ready", "development"]}, holmes: {kind: "review", identity: $rn}},
       claims: {byField: "Claimed by", atField: "Claimed at", staleAfterMinutes: 240},
       flare: {}},
     file: null}
    | .inputs_needed = [.proposal.identities | to_entries[] | select(.value.mode == "app" and .value.appId == null) | "identities.\(.key).appId"]
    | '"${7:-.}" > "$ANS/$1.json"
  printf '%s' "$ANS/$1.json"
}
new_apps() { answer "$1" "$2" build-app "$(app_id workbench-board "$3/build-app" null)" review-app "$(app_id workbench-board "$3/review-app" null)" "${4:-.}"; }
shared_apps() { answer "$1" "$2" build-app "$(app_id "${3-workbench-board}" "${4-build-app}" 11)" review-app "$(app_id "${5-workbench-board}" "${6-review-app}" 12)" "${7:-.}"; }
A_NEW=$(new_apps new acme acme)
A_NEW_BETA=$(new_apps newbeta beta beta)
A_SHARED=$(shared_apps shared acme)
A_LIVE=$(shared_apps live mike-bronner)
A_MIXED=$(answer mixed acme build-app "$(app_id workbench-board build-app 11)" review-app "$(app_id workbench-board acme/review-app null)")
A_OTHER=$(shared_apps other acme workbench-board acme/team@build workbench-board "team+review:1")
A_TOKENROLE=$(answer tokenrole acme build-app "$(app_id workbench-board build-app 11)" review-token "$TOKEN_ID")
A_NAMES=$(shared_apps names acme workbench-board build-app workbench-board review-app '.proposal.roles = {scout: {kind: "triage", identity: "review-app"}, builder: {kind: "build", identity: "build-app"}, reviewer: {kind: "review", identity: "review-app"}}')
A_FIRST=$(shared_apps first acme workbench-board build-app workbench-board review-app '.proposal.roles = ({early: {kind: "review", identity: "build-app"}} + .proposal.roles)')

run_sh() { if [ "$1" = zsh ]; then "$2" -f "$3"; else "$2" "$3"; fi; }
apps_run() {
  local shbin; shbin=$(command -v "$1")
  ( if [ -n "${PKG:-}" ]; then export WORKBENCH_BOARD_PACKAGE="$PKG"; else unset WORKBENCH_BOARD_PACKAGE; fi
    export STUB_PRESENT="${PRESENT:-}" STUB_ERROR="${ERR:-}" BOARD_SETTINGS_KEPT="${BOARD_SETTINGS_KEPT:-}"
    PATH="$2" BOARD_OWNER="$3" PLUGIN_MANIFEST="$4" BOARD_SETTINGS_FILE="$5" BOARD_PROPOSAL_FILE="$6" run_sh "$1" "$shbin" "$WORK/board-apps.sh" 2>&1 )
}
sec_calls() { cat "$WORK/security.calls" 2>/dev/null; }
no_npx() { case "$2" in *npx*) bad "$1" ;; *) ok "$1" ;; esac; }

for sh in $SHELLS; do
  echo "Testing setup's board-apps, under $sh:"
  TOOLS=$(tools_bin "apps-$sh")
  P="$SEC:$TOOLS"

  : > "$WORK/security.calls"
  out=$(PRESENT="$ACME" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_NONE" "$A_NEW"); rc=$?
  expect_eq "new Apps, both of the owner's own keys present: exit 0" 0 "$rc"
  expect_eq "and no init is offered" "BOARD_APP build present: workbench-board acme/build-app
BOARD_APP review present: workbench-board acme/review-app" "$out"
  expect_eq "it asks for the owner's own entries, and never for a secret" "find-generic-password -s workbench-board -a acme/build-app
find-generic-password -s workbench-board -a acme/review-app" "$(sec_calls)"

  out=$(apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_NONE" "$A_NEW"); rc=$?
  expect_eq "new Apps with no key: exit 0" 0 "$rc"
  expect_eq "and init is offered for both Apps at the pinned ref" "BOARD_APP build missing: npx -y $PIN init build --org acme
BOARD_APP review missing: npx -y $PIN init review --org acme" "$out"

  : > "$WORK/security.calls"
  out=$(PRESENT="$SHARED
$ACME" apps_run "$sh" "$P" beta "$GOOD_MANIFEST" "$F_NONE" "$A_NEW_BETA"); rc=$?
  expect_eq "two owners on one Mac, second owner with no keys: exit 0" 0 "$rc"
  expect_eq "the shared and the other owner's keys do not count for it" "BOARD_APP build missing: npx -y $PIN init build --org beta
BOARD_APP review missing: npx -y $PIN init review --org beta" "$out"
  expect_eq "and only its own entries are read" "find-generic-password -s workbench-board -a beta/build-app
find-generic-password -s workbench-board -a beta/review-app" "$(sec_calls)"

  out=$(PRESENT="$SHARED
workbench-board beta/build-app" apps_run "$sh" "$P" beta "$GOOD_MANIFEST" "$F_NONE" "$A_NEW_BETA"); rc=$?
  expect_eq "second owner with only its build key: init review only" "BOARD_APP build present: workbench-board beta/build-app
BOARD_APP review missing: npx -y $PIN init review --org beta" "$out"

  : > "$WORK/security.calls"
  out=$(PRESENT="$ACME" apps_run "$sh" "$P" beta "$GOOD_MANIFEST" "$F_NONE" "$A_NEW"); rc=$?
  expect_eq "an answer for another owner: exit 1" 1 "$rc"
  expect_has "and says the answer is for another owner" "because the saved answer is for another owner." "$out"
  expect_eq "and the first owner's keys are never read for it" "" "$(sec_calls)"
  case "$out" in *present*) bad "and the first owner's App is never reported as present" ;; *) ok "and the first owner's App is never reported as present" ;; esac

  : > "$WORK/security.calls"
  out=$(PRESENT="$SHARED" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_GEN" "$A_SHARED"); rc=$?
  expect_eq "Apps kept from a file that propose_settings generated: exit 0" 0 "$rc"
  expect_eq "and both Apps are kept" "BOARD_APP build kept: workbench-board build-app
BOARD_APP review kept: workbench-board review-app" "$out"
  no_npx "and no App is created for it" "$out"
  expect_eq "and the entries the answer names are read" "find-generic-password -s workbench-board -a build-app
find-generic-password -s workbench-board -a review-app" "$(sec_calls)"

  out=$(PRESENT="$SHARED" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_NBSP" "$A_SHARED"); rc=$?
  expect_eq "the settings file's text is never parsed by setup, a non-breaking space included" "BOARD_APP build kept: workbench-board build-app
BOARD_APP review kept: workbench-board review-app" "$out"

  out=$(PRESENT="$ACME" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_GEN" "$A_SHARED"); rc=$?
  expect_eq "kept Apps whose entries are not on this Mac: exit 0" 0 "$rc"
  expect_eq "are named as not on this Mac, even when the owner's own entries exist" "BOARD_APP build kept, not on this Mac: workbench-board build-app
BOARD_APP review kept, not on this Mac: workbench-board review-app" "$out"
  no_npx "and no init is offered for them" "$out"

  : > "$WORK/security.calls"
  out=$(PRESENT="$SHARED" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_GEN" "$A_MIXED"); rc=$?
  expect_eq "a kept build App and a new review App" "BOARD_APP build kept: workbench-board build-app
BOARD_APP review missing: npx -y $PIN init review --org acme" "$out"
  expect_eq "check the kept entry and the owner's own entry" "find-generic-password -s workbench-board -a build-app
find-generic-password -s workbench-board -a acme/review-app" "$(sec_calls)"

  for kept in "" yes; do
    : > "$WORK/security.calls"
    out=$(BOARD_SETTINGS_KEPT=$kept PRESENT="$SHARED" apps_run "$sh" "$P" mike-bronner "$GOOD_MANIFEST" "$F_GEN" "$A_LIVE"); rc=$?
    expect_eq "the live shape, one board and the shared accounts [kept=$kept]: exit 0" 0 "$rc"
    expect_eq "the live shape [kept=$kept]: both Apps are kept" "BOARD_APP build kept: workbench-board build-app
BOARD_APP review kept: workbench-board review-app" "$out"
    no_npx "the live shape [kept=$kept]: a re-run creates no App" "$out"
  done

  : > "$WORK/security.calls"
  out=$(BOARD_SETTINGS_KEPT=yes PRESENT="$SHARED" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_GEN" "$A_NEW"); rc=$?
  expect_eq "kept settings on token identities, so the proposal names new Apps: exit 0" 0 "$rc"
  expect_eq "and no App is offered for them" "BOARD_APP build not used: the kept settings give this role no App
BOARD_APP review not used: the kept settings give this role no App" "$out"
  expect_eq "and no Keychain lookup is made" "" "$(sec_calls)"
  out=$(BOARD_SETTINGS_KEPT=yes PRESENT="$SHARED" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_GEN" "$A_MIXED"); rc=$?
  expect_eq "kept settings with one App: the App is checked and the other role gets none" "BOARD_APP build kept: workbench-board build-app
BOARD_APP review not used: the kept settings give this role no App" "$out"
  out=$(PRESENT="$SHARED" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_GEN" "$A_NEW"); rc=$?
  expect_eq "token settings with the boards picked again: init is offered, because the proposal adds Apps" "BOARD_APP build missing: npx -y $PIN init build --org acme
BOARD_APP review missing: npx -y $PIN init review --org acme" "$out"

  out=$(PRESENT="$SHARED" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_GEN" "$A_TOKENROLE"); rc=$?
  expect_eq "a token identity in the proposal needs no App" "BOARD_APP build kept: workbench-board build-app
BOARD_APP review not used: the proposal gives this role a token identity" "$out"
  out=$(PRESENT="$SHARED" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_GEN" "$A_NAMES"); rc=$?
  expect_eq "roles named builder and reviewer are read by kind" "BOARD_APP build kept: workbench-board build-app
BOARD_APP review kept: workbench-board review-app" "$out"
  out=$(PRESENT="$SHARED" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_GEN" "$A_FIRST"); rc=$?
  expect_eq "the first role of each kind names the App" "BOARD_APP build kept: workbench-board build-app
BOARD_APP review kept: workbench-board build-app" "$out"

  out=$(PRESENT="$ACME" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_NONE" "$(new_apps mixedowner Acme acme)"); rc=$?
  expect_eq "an answer whose owner is in mixed case is the same owner" "BOARD_APP build present: workbench-board acme/build-app
BOARD_APP review present: workbench-board acme/review-app" "$out"

  L128=$(printf 'a.b_%0124d' 0 | tr 0 c)
  : > "$WORK/security.calls"
  out=$(PRESENT="workbench-board $L128" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_GEN" "$(shared_apps long acme workbench-board "$L128")"); rc=$?
  expect_eq "a kept account of exactly 128 characters with a dot and an underscore: exit 0" 0 "$rc"
  expect_has "and it is checked" "BOARD_APP build kept: workbench-board $L128" "$out"
  expect_eq "and the Keychain gets that entry" "find-generic-password -s workbench-board -a $L128" "$(sec_calls | head -n 1)"

  : > "$WORK/security.calls"
  out=$(PRESENT="$SHARED" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_GEN" "$(shared_apps number acme workbench-board build-app workbench-board review-app '.proposal.identities["build-app"].privateKey.keychain.account = 7')"); rc=$?
  expect_eq "an account that is a number: exit 1" 1 "$rc"
  expect_has "an account that is a number: says setup cannot check it" "the answer names a Keychain account for the build App that setup cannot check." "$out"
  expect_eq "an account that is a number: reads no Keychain entry" "" "$(sec_calls)"

  SECOND="$WORK/second-jq-$sh"; mkdir -p "$SECOND"
  cat > "$SECOND/jq" <<STUB
#!$(command -v bash)
case " \$* " in *" -cs "*) printf '%s\n' "\$SECOND_APPS"; exit 0 ;; esac
exec $(command -v jq) "\$@"
STUB
  chmod +x "$SECOND/jq"
  SECOND_TOOLS=$(tools_bin "second-$sh"); rm -f "$SECOND_TOOLS/jq"
  for entry in "a;b" "-x" "$L129"; do
    : > "$WORK/security.calls"
    export SECOND_APPS
    out=$(SECOND_APPS=$(jq -nc --arg a "$entry" '{apps: [{app: "build", use: "kept", service: "workbench-board", account: $a}, {app: "review", use: "kept", service: "workbench-board", account: "review-app"}]}') \
      apps_run "$sh" "$SEC:$SECOND:$SECOND_TOOLS" acme "$GOOD_MANIFEST" "$F_GEN" "$A_SHARED"); rc=$?
    expect_eq "the second name check [$entry]: exit 1" 1 "$rc"
    expect_has "the second name check [$entry]: says so" "The Keychain account of the build App failed setup's second name check." "$out"
    expect_eq "the second name check [$entry]: reads no Keychain entry" "" "$(sec_calls)"
    case "$out" in *"$entry"*) bad "the second name check [$entry]: does not print the name" ;; *) ok "the second name check [$entry]: does not print the name" ;; esac
  done

  : > "$WORK/security.calls"
  out=$(PRESENT="workbench-board acme/team@build" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_GEN" "$A_OTHER"); rc=$?
  expect_eq "names with an at sign, a plus and a colon are checked: exit 0" 0 "$rc"
  expect_eq "in the entries the answer names" "BOARD_APP build kept: workbench-board acme/team@build
BOARD_APP review kept, not on this Mac: workbench-board team+review:1" "$out"
  expect_eq "and the Keychain gets exactly those entries" "find-generic-password -s workbench-board -a acme/team@build
find-generic-password -s workbench-board -a team+review:1" "$(sec_calls)"

  for entry in "gh:github.com|someone|outside the service workbench-board" "github-cli|build-app|outside the service workbench-board" "workbench-board|beta/build-app|under another owner" "workbench-board|Acme/build-app|under another owner" "workbench-board|acme/x/build-app|under another owner" "workbench-board|acme/|under another owner" "workbench-board|/build-app|under another owner"; do
    service=${entry%%|*}; rest=${entry#*|}; account=${rest%%|*}; why=${rest#*|}
    : > "$WORK/security.calls"
    out=$(PRESENT="$service $account" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_GEN" "$(shared_apps foreign acme "$service" "$account")"); rc=$?
    expect_eq "kept entry [$service / $account]: exit 1" 1 "$rc"
    expect_has "kept entry [$service / $account]: says why" "$why" "$out"
    expect_eq "kept entry [$service / $account]: reads no Keychain entry" "" "$(sec_calls)"
    no_npx "kept entry [$service / $account]: offers no init" "$out"
    case "$out" in *BOARD_APP*) bad "kept entry [$service / $account]: reports no App" ;; *) ok "kept entry [$service / $account]: reports no App" ;; esac
  done

  expect_refused() {
    : > "$WORK/security.calls"
    out=$(PRESENT="$SHARED
$ACME" apps_run "$sh" "${4:-$P}" acme "$GOOD_MANIFEST" "${5-$F_GEN}" "$3"); rc=$?
    expect_eq "$1: exit 1" 1 "$rc"
    expect_has "$1: says why" "$2" "$out"
    expect_eq "$1: no Keychain lookup" "" "$(sec_calls)"
    no_npx "$1: no init offered" "$out"
    case "$out" in *BOARD_APP*) bad "$1: reports no App" ;; *) ok "$1: reports no App" ;; esac
  }
  printf 'nonsense' > "$ANS/notjson.json"
  printf '{"owner":"acme"}\n{"owner":"acme"}\n' > "$ANS/two.json"
  printf '[]' > "$ANS/array.json"
  expect_refused "an answer that is not JSON" "is not JSON" "$ANS/notjson.json"
  expect_refused "two JSON values" "the saved file does not hold exactly one JSON answer." "$ANS/two.json"
  expect_refused "an answer that is a list" "the saved answer is not a JSON object." "$ANS/array.json"
  expect_refused "an answer that reports an existing file it cannot read" "propose_settings could not read the existing settings file, so it kept no App." "$(new_apps problem acme acme '.existing_file_problem = "This proposal was not compared"')"
  expect_refused "an answer for a user account" "the saved answer is not for an organization." "$(new_apps user acme acme '.owner_type = "user"')"
  expect_refused "an answer with no owner" "the saved answer is for another owner." "$(new_apps noowner acme acme 'del(.owner)')"
  expect_refused "an answer with no inputs_needed" "the saved answer has no inputs_needed list." "$(new_apps noinputs acme acme 'del(.inputs_needed)')"
  expect_refused "a shared repository with no board yet" "a repository that several boards hold has no board yet. Place it in repo_boards" "$(new_apps unplaced acme acme '.proposal = null | .file = null | .inputs_needed = ["repo_boards.acme/api"] | .shared_repos = [{repo: "acme/api", boards: [1, 2], served_by: null}]')"
  expect_refused "an answer with no proposal" "the saved answer holds no proposal." "$(new_apps noproposal acme acme 'del(.proposal)')"
  expect_refused "a proposal with no roles" "the proposal has no roles." "$(new_apps noroles acme acme 'del(.proposal.roles)')"
  expect_refused "a proposal with no identities" "the proposal has no identities." "$(new_apps noidentities acme acme '.proposal.identities = []')"
  expect_refused "a proposal with no review role" "the proposal has no role of kind review." "$(new_apps noreview acme acme 'del(.proposal.roles.holmes)')"
  expect_refused "a role with no identity" "the first build role of the proposal names no identity." "$(new_apps noname acme acme '.proposal.roles.watson.identity = 7')"
  expect_refused "a role whose identity is missing" "the proposal does not hold the identity of the first review role." "$(new_apps lost acme acme 'del(.proposal.identities["review-app"])')"
  expect_refused "an unknown identity mode" "the identity of the first build role has an unknown mode." "$(new_apps oauth acme acme '.proposal.identities["build-app"].mode = "oauth"')"
  expect_refused "an App with no Keychain entry" "the review App names no Keychain entry." "$(new_apps nokey acme acme 'del(.proposal.identities["review-app"].privateKey.keychain)')"
  expect_refused "a new App in another owner's entry" "the new build App is not in the owner's own Keychain entry." "$(new_apps foreign acme beta)"
  expect_refused "a new App in the shared entry" "the new review App is not in the owner's own Keychain entry." "$(new_apps sharednew acme acme '.proposal.identities["review-app"].privateKey.keychain.account = "review-app"')"
  expect_refused "a new App under another service" "the new build App is not in the owner's own Keychain entry." "$(new_apps service acme acme '.proposal.identities["build-app"].privateKey.keychain.service = "other-service"')"
  expect_refused "a null App id that inputs_needed does not name" "the null App id of the new review App is not among the inputs the answer needs." "$(new_apps unnamed acme acme '.inputs_needed = ["identities.build-app.appId"]')"
  for id in '"11"' 0 1.5 true; do
    expect_refused "an App id of $id" "the build App has an App id that is not a whole number." "$(shared_apps "id$id" acme workbench-board build-app workbench-board review-app ".proposal.identities[\"build-app\"].appId = $id")"
  done
  expect_refused "no saved answer" "No saved answer of propose_settings was given" ""
  expect_refused "a saved answer that does not exist" "No saved answer of propose_settings was given" "$ANS/absent.json"
  : > "$ANS/empty.json"
  expect_refused "an empty saved answer" "No saved answer of propose_settings was given" "$ANS/empty.json"
  for missing in "" "$FIX/absent.yml" "$FIX/empty.yml"; do
    expect_refused "no settings file from 4b [$missing]" "No settings file that 4b read was given" "$A_SHARED" "$P" "$missing"
  done
  NOJQ=$(tools_bin "nojq-$sh"); rm -f "$NOJQ/jq"
  expect_refused "no jq" "jq is missing" "$A_SHARED" "$SEC:$NOJQ"

  out=$(BOARD_SETTINGS_KEPT=yes apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_NONE" "$A_SHARED"); rc=$?
  expect_eq "keeping settings that do not exist: exit 1" 1 "$rc"
  expect_has "and says there is no file to keep" "has no settings file to keep" "$out"
  out=$(BOARD_SETTINGS_KEPT=maybe apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_GEN" "$A_SHARED"); rc=$?
  expect_eq "BOARD_SETTINGS_KEPT that is not yes: exit 1" 1 "$rc"
  expect_has "and says it must be yes or unset" "must be yes or unset" "$out"

  hostile() {
    local label="$1" field="$2" value="$3" leak="$4" app kind f
    app=${field%-*}; kind=${field#*-}
    case "$field" in
      build-service) f=$(shared_apps hostile acme "$value" build-app workbench-board review-app) ;;
      build-account) f=$(shared_apps hostile acme workbench-board "$value" workbench-board review-app) ;;
      review-service) f=$(shared_apps hostile acme workbench-board build-app "$value" review-app) ;;
      review-account) f=$(shared_apps hostile acme workbench-board build-app workbench-board "$value") ;;
    esac
    rm -f "$WORK/ran"; : > "$WORK/security.calls"
    out=$(PRESENT="$SHARED" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_GEN" "$f"); rc=$?
    expect_eq "$field [$label]: exit 1" 1 "$rc"
    expect_has "$field [$label]: says setup cannot check that name" "names a Keychain $kind for the $app App that setup cannot check." "$out"
    expect_eq "$field [$label]: reads no Keychain entry" "" "$(sec_calls)"
    expect_eq "$field [$label]: runs nothing" no "$([ -e "$WORK/ran" ] && echo yes || echo no)"
    no_npx "$field [$label]: prints no npx command" "$out"
    case "$out" in *"$leak"*) bad "$field [$label]: does not print the name" ;; *) ok "$field [$label]: does not print the name" ;; esac
  }
  for field in build-service build-account review-service review-account; do
    hostile "a command substitution" "$field" "x\$(touch $WORK/ran)" "touch"
    hostile "a backtick" "$field" "x\`touch $WORK/ran\`" "touch"
    hostile "a single quote" "$field" "o'brien" "o'brien"
    hostile "a leading dash" "$field" "-xdash" "-xdash"
    hostile "a space" "$field" "a bspace" "a bspace"
    hostile "a semicolon" "$field" "a;bsemi" "a;bsemi"
    hostile "a non-breaking space" "$field" "nb${NBSP}sp" "nb${NBSP}sp"
    hostile "a trailing newline" "$field" $'trail\n' "trail"
    hostile "a letter outside ASCII" "$field" "bäld" "bäld"
    hostile "an empty name" "$field" "" "BOARD_APP"
    hostile "129 characters" "$field" "$L129" "$L129"
  done
  f=$(new_apps nbspnew acme acme ".proposal.identities[\"build-app\"].privateKey.keychain.account = \"acme/build-app${NBSP}\"")
  : > "$WORK/security.calls"
  out=$(apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_GEN" "$f"); rc=$?
  expect_eq "a new App's account with a trailing non-breaking space: exit 1" 1 "$rc"
  expect_has "and says setup cannot check it" "names a Keychain account for the build App that setup cannot check." "$out"
  expect_eq "and reads no Keychain entry" "" "$(sec_calls)"

  out=$(PRESENT="$ACME" apps_run "$sh" "$P" Acme "$GOOD_MANIFEST" "$F_NONE" "$A_NEW"); rc=$?
  expect_eq "an owner in mixed case reads its lowercase entries" "BOARD_APP build present: workbench-board acme/build-app
BOARD_APP review present: workbench-board acme/review-app" "$out"
  out=$(apps_run "$sh" "$P" Acme "$GOOD_MANIFEST" "$F_NONE" "$A_NEW"); rc=$?
  expect_has "and init names the owner as given" "init build --org Acme" "$out"

  out=$(ERR="workbench-board acme/review-app" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_NONE" "$A_NEW"); rc=$?
  expect_eq "a Keychain that cannot be read: exit 1" 1 "$rc"
  expect_has "and says so" "could not be read for the review App's key" "$out"
  case "$out" in *"BOARD_APP review"*) bad "and offers no init for it" ;; *) ok "and offers no init for it" ;; esac

  out=$(ERR="workbench-board build-app" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_GEN" "$A_SHARED"); rc=$?
  expect_eq "a kept entry that cannot be read: exit 1" 1 "$rc"
  expect_has "and says the Keychain could not be read" "could not be read for the build App's key" "$out"
  case "$out" in *"not on this Mac"*) bad "and is not taken for a missing entry" ;; *) ok "and is not taken for a missing entry" ;; esac

  out=$(PKG="github:mike-bronner/workbench-board#v1.2.0" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_NONE" "$A_NEW"); rc=$?
  expect_eq "a pinned GitHub override: exit 0" 0 "$rc"
  expect_has "and init runs at the override" "npx -y github:mike-bronner/workbench-board#v1.2.0 init build --org acme" "$out"

  for pkg in "workbench-board" "workbench-board@1.0.0" "github:someone-else/workbench-board#abc" "github:mike-bronner/workbench-board" "github:mike-bronner/workbench-board#main;x" $'github:mike-bronner/workbench-board#abc\nx'; do
    : > "$WORK/security.calls"
    out=$(apps_run "$sh" "$P" acme "$(pinned_manifest "$pkg" bad)" "$F_NONE" "$A_NEW"); rc=$?
    expect_eq "package $pkg: exit 1" 1 "$rc"
    expect_has "package $pkg: says it is not a pinned GitHub ref" "not start workbench-board from a pinned GitHub ref" "$out"
    no_npx "package $pkg: prints no npx command" "$out"
    expect_eq "package $pkg: reads no Keychain entry" "" "$(sec_calls)"
  done

  out=$(PKG="workbench-board" apps_run "$sh" "$P" acme "$GOOD_MANIFEST" "$F_NONE" "$A_NEW"); rc=$?
  expect_eq "an npm override: exit 1" 1 "$rc"
  expect_has "an npm override: says it is not a pinned GitHub ref" "not start workbench-board from a pinned GitHub ref" "$out"
  no_npx "an npm override: prints no npx command" "$out"

  out=$(apps_run "$sh" "$P" acme "$WORK/no-manifest.json" "$F_NONE" "$A_NEW"); rc=$?
  expect_eq "no manifest: exit 1" 1 "$rc"
  expect_has "no manifest: says it is not a pinned GitHub ref" "not start workbench-board from a pinned GitHub ref" "$out"

  for owner in "" "acme;x" "-acme" "acme-" "acme corp" "a\$(id)" $'acme\nx' "$L40"; do
    : > "$WORK/security.calls"
    out=$(apps_run "$sh" "$P" "$owner" "$GOOD_MANIFEST" "$F_NONE" "$A_NEW"); rc=$?
    expect_eq "owner [$owner]: exit 1" 1 "$rc"
    expect_has "owner [$owner]: says it is not a login" "is not a GitHub login" "$out"
    expect_eq "owner [$owner]: reads no Keychain entry" "" "$(sec_calls)"
    no_npx "owner [$owner]: prints no npx command" "$out"
  done

  for owner in a "$L39"; do
    : > "$WORK/security.calls"
    out=$(apps_run "$sh" "$P" "$owner" "$GOOD_MANIFEST" "$F_NONE" "$(new_apps "owner-$sh-${#owner}" "$owner" "$owner")"); rc=$?
    expect_eq "owner [$owner]: exit 0" 0 "$rc"
    expect_has "owner [$owner]: init names it" "init build --org $owner" "$out"
    expect_eq "owner [$owner]: both entries are read" 2 "$(sec_calls | grep -c .)"
  done

  out=$(apps_run "$sh" "$TOOLS" acme "$GOOD_MANIFEST" "$F_NONE" "$A_NEW"); rc=$?
  expect_eq "no security on PATH: exit 1, so the real Keychain is never reached" 1 "$rc"
  expect_has "and says security is missing" "security is missing" "$out"
done

GHB="$WORK/gh-bin"; mkdir -p "$GHB"
cat > "$GHB/gh" <<STUB
#!$(command -v bash)
printf '%s\n' "\$*" >> "$WORK/gh.calls"
case "\${GH_STUB:-found}" in
  found) printf 'roles: {}\n' ;;
  missing) printf '{"message":"Not Found","status":"404"}'; echo 'gh: Not Found (HTTP 404)' >&2; exit 1 ;;
  refused) printf '{"message":"Bad credentials","status":"401"}'; echo 'gh: Bad credentials (HTTP 401)' >&2; exit 1 ;;
esac
STUB
chmod +x "$GHB/gh"
read_run() {
  local shbin; shbin=$(command -v "$1")
  ( PATH="$2" GH_STUB="$3" BOARD_OWNER="$4" BOARD_SETTINGS_FILE="$5" run_sh "$1" "$shbin" "$WORK/board-settings-read.sh" 2>&1 )
}

for sh in $SHELLS; do
  echo "Testing setup's board-settings-read, under $sh:"
  P="$GHB:$(tools_bin "read-$sh")"
  dest="$WORK/read-$sh.yml"

  : > "$WORK/gh.calls"
  out=$(read_run "$sh" "$P" found acme "$dest"); rc=$?
  expect_eq "a settings file: exit 0" 0 "$rc"
  expect_eq "and says it was found" "BOARD_SETTINGS found: $dest" "$out"
  expect_eq "and writes the file exactly as GitHub returns it" "roles: {}" "$(cat "$dest")"
  expect_eq "and reads the owner's .github repository" "api repos/acme/.github/contents/.workbench-board.yml -H Accept: application/vnd.github.raw" "$(cat "$WORK/gh.calls")"

  out=$(read_run "$sh" "$P" missing acme "$dest"); rc=$?
  expect_eq "a 404: exit 0" 0 "$rc"
  expect_eq "and says there is no settings file" "BOARD_SETTINGS none" "$out"
  expect_eq "and leaves a comment-only file, never the 404 body" "# no settings file" "$(cat "$dest")"
  expect_eq "and leaves no partial file" no "$([ -e "$dest.part" ] && echo yes || echo no)"

  read_run "$sh" "$P" found acme "$dest" >/dev/null
  out=$(read_run "$sh" "$P" refused acme "$dest"); rc=$?
  expect_eq "any other read error: exit 1" 1 "$rc"
  expect_has "and says the file could not be read" "could not be read: gh: Bad credentials (HTTP 401)" "$out"
  expect_eq "and leaves the settings file empty, not an earlier one, for 4c to refuse" "" "$(cat "$dest")"
  expect_eq "and keeps none of the error body" "" "$(cat "$dest.part" 2>/dev/null)"
  out=$(apps_run "$sh" "$SEC:$(tools_bin "read-apps-$sh")" acme "$GOOD_MANIFEST" "$dest" "$A_SHARED"); rc=$?
  expect_eq "and 4c refuses that file: exit 1" 1 "$rc"
  expect_has "and 4c says no settings file was read" "No settings file that 4b read was given" "$out"
  no_npx "and 4c offers no init over it" "$out"

  for owner in "" "acme;x" "a\$(id)" "$L40"; do
    : > "$WORK/gh.calls"
    out=$(read_run "$sh" "$P" found "$owner" "$dest"); rc=$?
    expect_eq "owner [$owner]: exit 1" 1 "$rc"
    expect_eq "owner [$owner]: gh is never called" "" "$(cat "$WORK/gh.calls")"
  done

  : > "$WORK/gh.calls"
  out=$(read_run "$sh" "$P" found acme ""); rc=$?
  expect_eq "no destination: exit 1" 1 "$rc"
  expect_eq "no destination: gh is never called" "" "$(cat "$WORK/gh.calls")"
done

echo "Testing board-apps with the shipped manifest:"
out=$(apps_run bash "$SEC:$(tools_bin shipped)" acme "$REPO/.claude-plugin/plugin.json" "$F_NONE" "$A_NEW"); rc=$?
expect_eq "exit 0" 0 "$rc"
if printf '%s\n' "$out" | grep -Eq '^BOARD_APP build missing: npx -y github:mike-bronner/workbench-board#[0-9a-f]{40} init build --org acme$'; then
  ok "the shipped manifest pins a full commit"
else
  bad "the shipped manifest pins a full commit: got [$out]"
fi

CGH="$WORK/chores-gh-bin"; mkdir -p "$CGH"
BLOB1="1111111111111111111111111111111111111111"
BLOB2="2222222222222222222222222222222222222222"
HEAD1="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
cat > "$CGH/gh" <<STUB
#!$(command -v bash)
printf '%s\n' "\$*" >> "$WORK/gh.calls"
case "\$1 \$2" in
  "api repos/"*)
    case "\$2 \$3" in
      *"/contents/.github/workflows/board-chores.yml -H")
        case "\${CGH_FILE:-found}" in
          found) printf 'name: Board chores\n' ;;
          missing) printf '{"message":"Not Found"}'; echo 'gh: Not Found (HTTP 404)' >&2; exit 1 ;;
          *) printf '{"message":"Bad credentials"}'; echo 'gh: Bad credentials (HTTP 401)' >&2; exit 1 ;;
        esac ;;
      *"/contents/.github/workflows/board-chores.yml --jq")
        [ "\${CGH_BLOB_RC:-0}" = 0 ] || exit 1
        printf '%s\n' "\${CGH_BLOB-$BLOB1}" ;;
      *"/contents/.github/workflows/board-chores.yml?ref="*" --jq")
        [ "\${CGH_RAN_RC:-0}" = 0 ] || exit 1
        printf '%s\n' "\${CGH_RAN-\${CGH_BLOB-$BLOB1}}" ;;
      *"/actions/workflows/board-chores.yml --jq")
        [ "\${CGH_STATE_RC:-0}" = 0 ] || exit 1
        printf '%s\n' "\${CGH_STATE:-active}" ;;
      *"/actions/workflows/board-chores.yml/runs?per_page=1 --jq")
        [ "\${CGH_RUNS_RC:-0}" = 0 ] || exit 1
        [ -z "\${CGH_RUNS:-}" ] || printf '%s\n' "\$CGH_RUNS" ;;
      *"/actions/workflows?per_page=100 --jq")
        [ "\${CGH_PATHS_RC:-0}" = 0 ] || exit 1
        [ -z "\${CGH_PATHS:-}" ] || printf '%s\n' "\$CGH_PATHS" ;;
      *) exit 64 ;;
    esac ;;
  "secret list")
    [ "\${CGH_LIST_RC:-0}" = 0 ] || exit 1
    cat "$WORK/secrets.list" 2>/dev/null ;;
  "secret set")
    cat > "$WORK/secret.stdin"
    [ "\${CGH_SET_RC:-0}" = 0 ] || exit 1
    printf '%s\n' "\$3" >> "$WORK/secrets.list" ;;
  "run list")
    n=\$(cat "$WORK/runlist.count" 2>/dev/null || echo 0); n=\$((n + 1)); echo "\$n" > "$WORK/runlist.count"
    if [ "\$n" -eq 1 ]; then [ "\${CGH_PREV_RC:-0}" = 0 ] || exit 1; printf '%s\n' "\${CGH_PREV:-}"; else printf '%s\n' "\${CGH_NEW:-}"; fi ;;
  "workflow run") exit "\${CGH_DISPATCH_RC:-0}" ;;
  "run view")
    case "\$*" in
      *--log*) printf 'chores\tboard\tadded 3 issues\nchores\tclaims\tcleared 0 claims\n' ;;
      *) printf '%s %s\n' "\${CGH_STATUS:-completed}" "\${CGH_END:-success}" ;;
    esac ;;
  *) exit 64 ;;
esac
STUB
chmod +x "$CGH/gh"
CSEC="$WORK/chores-sec-bin"; mkdir -p "$CSEC"
cat > "$CSEC/security" <<STUB
#!$(command -v bash)
printf '%s\n' "\$*" >> "$WORK/security.calls"
case "\$*" in *" -g"|*" -g "*) exit 99 ;; esac
[ "\$1 \$2 \$4" = "find-generic-password -s -a" ] || exit 98
[ "\$3 \$5" = "\${STUB_ERROR:-}" ] && exit 36
printf '%s\n' "\${STUB_PRESENT:-}" | grep -Fqx -- "\$3 \$5" || exit 44
if [ "\$#" -eq 6 ] && [ "\$6" = "-w" ]; then printf '%s\n' "\${STUB_KEY-}"; exit 0; fi
[ "\$#" -eq 5 ] || exit 98
exit 0
STUB
chmod +x "$CSEC/security"
SLEEPB="$WORK/sleep-bin"; mkdir -p "$SLEEPB"
printf '#!%s\nprintf "%%s\\n" "$*" >> "%s/sleep.calls"\n' "$(command -v bash)" "$WORK" > "$SLEEPB/sleep"
chmod +x "$SLEEPB/sleep"
chores_tools() {
  local dir; dir=$(tools_bin "chores-$1")
  for t in cut tail; do ln -sf "$(command -v "$t")" "$dir/$t"; done
  printf '%s' "$dir"
}
gh_calls() { cat "$WORK/gh.calls" 2>/dev/null; }
fresh() { : > "$WORK/gh.calls"; : > "$WORK/security.calls"; : > "$WORK/sleep.calls"; rm -f "$WORK/runlist.count" "$WORK/secret.stdin"; }

state_run() {
  local shbin; shbin=$(command -v "$1")
  ( if [ -n "${PKG:-}" ]; then export WORKBENCH_BOARD_PACKAGE="$PKG"; else unset WORKBENCH_BOARD_PACKAGE; fi
    PATH="$2" BOARD_OWNER="$3" PLUGIN_MANIFEST="$4" CHORES_FILE_COPY="$5" run_sh "$1" "$shbin" "$WORK/chores-state.sh" 2>&1 )
}
REF40="0123456789abcdef0123456789abcdef01234567"

for sh in $SHELLS; do
  echo "Testing setup's chores-state, under $sh:"
  P="$CGH:$(chores_tools "state-$sh")"
  copy="$WORK/chores-copy-$sh.yml"

  fresh
  out=$(CGH_RUNS="42 completed success schedule $HEAD1" state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_eq "a working workflow: exit 0" 0 "$rc"
  expect_eq "it reports the pinned ref, the file, the state and the successful scheduled run" "CHORES_REF $REF40
CHORES_FILE present $copy
CHORES_WORKFLOW active
CHORES_RUN success 42 schedule" "$out"
  expect_eq "and writes the file exactly as GitHub returns it" "name: Board chores" "$(cat "$copy")"
  expect_eq "and only reads: the file, its state, its version, the runs and the version that run ran" "api repos/acme/.github/contents/.github/workflows/board-chores.yml -H Accept: application/vnd.github.raw
api repos/acme/.github/actions/workflows/board-chores.yml --jq .state
api repos/acme/.github/contents/.github/workflows/board-chores.yml --jq .sha
api repos/acme/.github/actions/workflows/board-chores.yml/runs?per_page=1 --jq .workflow_runs[0] // empty | \"\\(.id) \\(.status) \\(.conclusion) \\(.event) \\(.head_sha)\"
api repos/acme/.github/contents/.github/workflows/board-chores.yml?ref=$HEAD1 --jq .sha" "$(gh_calls)"

  out=$(CGH_RUNS="42 completed success workflow_dispatch $HEAD1" CGH_RAN="$BLOB2" state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_has "a success of an earlier file is an old run, not a working one" "CHORES_RUN old 42" "$out"
  case "$out" in *"CHORES_RUN success"*) bad "and it is never reported as a success" ;; *) ok "and it is never reported as a success" ;; esac
  out=$(CGH_RUNS="42 completed success schedule $HEAD1" CGH_RAN_RC=1 state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_has "a version the run ran that cannot be read: an old run" "CHORES_RUN old 42" "$out"
  fresh
  out=$(CGH_RUNS="42 completed success schedule x;id" state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_has "a head commit that is not a SHA: an old run" "CHORES_RUN old 42" "$out"
  case "$(gh_calls)" in *"?ref="*) bad "and that commit never reaches gh" ;; *) ok "and that commit never reaches gh" ;; esac
  out=$(CGH_RUNS="42 completed success \$(id) $HEAD1" state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_has "an unknown event is never echoed" "CHORES_RUN success 42 other" "$out"

  out=$(CGH_RUNS="43 completed failure schedule $HEAD1" state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_eq "a failed last run: exit 0" 0 "$rc"
  expect_has "and it says the run failed, with its conclusion" "CHORES_RUN failed 43 failure" "$out"
  out=$(CGH_RUNS="44 in_progress null schedule $HEAD1" state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_has "a run under way is reported as running" "CHORES_RUN running 44" "$out"
  out=$(CGH_RUNS="" state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_has "a merged file with no run yet: none" "CHORES_RUN none" "$out"
  out=$(CGH_RUNS="45 completed \$(id) schedule $HEAD1" state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_has "an unknown conclusion is never echoed" "CHORES_RUN failed 45 unknown" "$out"
  out=$(CGH_RUNS="4;id completed success schedule $HEAD1" state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_eq "a run id that is not a number: exit 1" 1 "$rc"
  case "$out" in *"CHORES_RUN success"*) bad "and it is never reported as a successful run" ;; *) ok "and it is never reported as a successful run" ;; esac
  out=$(CGH_RUNS="$(printf '%021d' 1) completed success schedule $HEAD1" state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_eq "a run id of 21 digits: exit 1" 1 "$rc"
  out=$(CGH_RUNS="$(printf '%020d' 1) completed success schedule $HEAD1" state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_has "a run id of 20 digits is read" "CHORES_RUN success $(printf '%020d' 1) schedule" "$out"
  out=$(CGH_RUNS_RC=1 state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_eq "runs that cannot be read: exit 1" 1 "$rc"

  for state in disabled_manually disabled_inactivity disabled_fork deleted; do
    out=$(CGH_STATE="$state" CGH_RUNS="42 completed success schedule $HEAD1" state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
    expect_eq "workflow state $state: exit 0" 0 "$rc"
    expect_has "workflow state $state: reported" "CHORES_WORKFLOW $state" "$out"
  done
  out=$(CGH_STATE='$(id)' state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_has "an unknown workflow state is never echoed" "CHORES_WORKFLOW unknown" "$out"
  out=$(CGH_STATE_RC=1 state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_eq "a workflow state that cannot be read: exit 1" 1 "$rc"
  case "$out" in *"CHORES_RUN"*) bad "and no run is reported" ;; *) ok "and no run is reported" ;; esac
  for blob in "" "x;id" "${BLOB1}0"; do
    out=$(CGH_BLOB="$blob" state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
    expect_eq "a file version [$blob]: exit 1" 1 "$rc"
  done

  fresh
  out=$(CGH_FILE=missing CGH_PATHS=".github/workflows/ci.yml
.github/workflows/x;id.yml
.github/workflows/sub/deep.yml
.github/workflows/$(printf '%098d' 0).yml
.github/workflows/$(printf '%099d' 0).yml
../evil.yml" state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_eq "no chores file: exit 0" 0 "$rc"
  expect_eq "it names the other workflow files up to 120 characters, and no path it cannot check" "CHORES_REF $REF40
CHORES_FILE none
CHORES_RUN none
CHORES_OTHER_WORKFLOW .github/workflows/ci.yml
CHORES_OTHER_WORKFLOW (a path that setup does not show)
CHORES_OTHER_WORKFLOW (a path that setup does not show)
CHORES_OTHER_WORKFLOW .github/workflows/$(printf '%098d' 0).yml
CHORES_OTHER_WORKFLOW (a path that setup does not show)
CHORES_OTHER_WORKFLOW (a path that setup does not show)" "$out"
  expect_eq "and leaves an empty copy, never the 404 body" "" "$(cat "$copy")"
  case "$(gh_calls)" in *"/runs"*|*".state"*) bad "and reads no runs or state of a file that is not there" ;; *) ok "and reads no runs or state of a file that is not there" ;; esac
  out=$(CGH_FILE=missing CGH_PATHS_RC=1 state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_eq "workflows that cannot be listed: exit 0" 0 "$rc"
  expect_has "and it says so" "CHORES_OTHER_WORKFLOW (the workflows could not be listed)" "$out"

  printf 'old\n' > "$copy"
  out=$(CGH_FILE=refused state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_eq "any other read error: exit 1" 1 "$rc"
  expect_has "and it says the file could not be read" "could not be read: gh: Bad credentials (HTTP 401)" "$out"
  expect_eq "and leaves the copy empty, not an earlier file" "" "$(cat "$copy")"

  for owner in "" "acme;x" "a\$(id)" "-acme" "$L40"; do
    fresh
    out=$(state_run "$sh" "$P" "$owner" "$GOOD_MANIFEST" "$copy"); rc=$?
    expect_eq "owner [$owner]: exit 1" 1 "$rc"
    expect_eq "owner [$owner]: gh is never called" "" "$(gh_calls)"
  done
  fresh
  out=$(state_run "$sh" "$P" acme "$GOOD_MANIFEST" ""); rc=$?
  expect_eq "no copy path: exit 1" 1 "$rc"
  expect_eq "no copy path: gh is never called" "" "$(gh_calls)"

  for pkg in "github:mike-bronner/workbench-board#main" "github:mike-bronner/workbench-board#0123456" "github:mike-bronner/workbench-board#${REF40}x" "github:someone/workbench-board#$REF40" "github:mike-bronner/workbench-board#0123456789ABCDEF0123456789abcdef01234567" "github:mike-bronner/workbench-board#\$(id)"; do
    fresh
    out=$(PKG="$pkg" state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
    expect_eq "ref from [$pkg]: exit 1" 1 "$rc"
    expect_eq "ref from [$pkg]: gh is never called" "" "$(gh_calls)"
  done
  out=$(PKG="github:mike-bronner/workbench-board#fedcba9876543210fedcba9876543210fedcba98" CGH_RUNS="1 completed success schedule $HEAD1" state_run "$sh" "$P" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_has "an override at a full commit gives that commit, as the server runs it" "CHORES_REF fedcba9876543210fedcba9876543210fedcba98" "$out"
  out=$(state_run "$sh" "$(chores_tools "state-nogh-$sh")" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_eq "no gh on PATH: exit 1" 1 "$rc"
  expect_has "and it says so" "jq or gh is missing" "$out"
  NOJQ=$(chores_tools "state-nojq-$sh"); rm -f "$NOJQ/jq"
  fresh
  out=$(state_run "$sh" "$CGH:$NOJQ" acme "$GOOD_MANIFEST" "$copy"); rc=$?
  expect_eq "no jq on PATH: exit 1" 1 "$rc"
  expect_eq "no jq on PATH: gh is never called" "" "$(gh_calls)"
done

echo "Testing chores-state with the shipped manifest:"
out=$(CGH_RUNS="1 completed success schedule $HEAD1" state_run bash "$CGH:$(chores_tools shipped)" acme "$REPO/.claude-plugin/plugin.json" "$WORK/chores-shipped.yml"); rc=$?
expect_eq "exit 0" 0 "$rc"
expect_eq "the ref is the commit the shipped manifest pins" "CHORES_REF $(jq -r '.mcpServers["workbench-board"].args[-1]' "$REPO/.claude-plugin/plugin.json" | sed -E 's/.*#([0-9a-f]{40})\}$/\1/')" "$(printf '%s\n' "$out" | head -n 1)"

CANS="$WORK/chores-answers"; mkdir -p "$CANS"
chores_answer() { jq -n --argjson s "$2" '{created: false, pull_request: null, branch: null, secrets: $s, warning: "w", file: "f", message: "m", next: "n"}' > "$CANS/$1.json"; printf '%s' "$CANS/$1.json"; }
S_ORG='[{"name":"BUILD_APP_KEY","required":true,"purpose":"p"},{"name":"BUILD_TOKEN","required":false,"purpose":"p"},{"name":"FLARE_TOKEN","required":true,"purpose":"p"}]'
C_ORG=$(chores_answer org "$S_ORG")
keyed() { app_id "$1" "$2" 11 | jq -c '.privateKey.env = "BUILD_APP_KEY"'; }
proposal_with() { answer "$1" "${3:-acme}" build-app "$2" build-token '{"mode":"token","env":"BUILD_TOKEN"}' "${4:-.}"; }
P_ORG=$(proposal_with chorep "$(keyed workbench-board acme/build-app)")
P_SHARED=$(proposal_with choreshared "$(keyed workbench-board build-app)")
P_BETA=$(proposal_with chorepbeta "$(keyed workbench-board beta/build-app)" beta)
P_MAC=$(proposal_with chorepmac "$(keyed workbench-board acme/build-app)" acme '.proposal.identities["mac-app"] = {mode: "app", appId: 12, privateKey: {keychain: {service: "workbench-board", account: "build-app"}, env: "build_app_key"}}')
P_SAMEKEY=$(proposal_with choresame "$(keyed workbench-board acme/build-app)" acme '.proposal.identities["twin-app"] = {mode: "app", appId: 12, privateKey: {keychain: {service: "workbench-board", account: "acme/build-app"}, env: "BUILD_APP_KEY"}}')
FAKE_BODY="FAKEBODY7f3a"
PEM_KEY="-----BEGIN RSA PRIVATE KEY-----
$FAKE_BODY
-----END RSA PRIVATE KEY-----"
HEX_KEY=$(printf '%s' "$PEM_KEY" | od -An -tx1 | tr -d ' \n')
secrets_run() {
  local shbin; shbin=$(command -v "$1")
  ( export STUB_PRESENT="${PRESENT:-}" STUB_ERROR="${ERR:-}" STUB_KEY="${KEY-$PEM_KEY}" CHORES_SECRET_SET="${SET:-}"
    PATH="$2" BOARD_OWNER="$3" CHORES_ANSWER_FILE="$4" BOARD_PROPOSAL_FILE="$5" run_sh "$1" "$shbin" "$WORK/chores-secrets.sh" 2>&1 )
}
no_key() { case "$2" in *"$FAKE_BODY"*|*2d2d2d2d2d*) bad "$1" ;; *) ok "$1" ;; esac; }
not_set() { case "$(gh_calls)" in *"secret set"*) bad "$1" ;; *) ok "$1" ;; esac; [ ! -e "$WORK/secret.stdin" ] && ok "$1: nothing reached gh's input" || bad "$1: nothing reached gh's input"; }

for sh in $SHELLS; do
  echo "Testing setup's chores-secrets, under $sh:"
  P="$CGH:$CSEC:$(chores_tools "secrets-$sh")"

  fresh; : > "$WORK/secrets.list"
  out=$(PRESENT="workbench-board acme/build-app" secrets_run "$sh" "$P" acme "$C_ORG" "$P_ORG"); rc=$?
  expect_eq "every secret missing: exit 0" 0 "$rc"
  expect_eq "it names each secret, whether every run needs it, and how it is set" "CHORES_SECRET missing required app BUILD_APP_KEY workbench-board acme/build-app
CHORES_SECRET missing optional token BUILD_TOKEN
CHORES_SECRET missing required flare FLARE_TOKEN
CHORES_SECRETS missing 2 required" "$out"
  expect_eq "it checks the Keychain without reading the key" "find-generic-password -s workbench-board -a acme/build-app" "$(sec_calls)"
  expect_eq "and lists only the secret names" "secret list --repo acme/.github --json name --jq .[].name" "$(gh_calls)"

  fresh
  out=$(PRESENT="workbench-board build-app" secrets_run "$sh" "$P" acme "$C_ORG" "$P_SHARED"); rc=$?
  expect_has "the shared account build-app, with no owner prefix, is accepted" "CHORES_SECRET missing required app BUILD_APP_KEY workbench-board build-app" "$out"

  printf 'build_app_key\nFLARE_TOKEN\n' > "$WORK/secrets.list"; fresh
  out=$(secrets_run "$sh" "$P" acme "$C_ORG" "$P_ORG"); rc=$?
  expect_eq "required secrets present, in any letter case: ready" "CHORES_SECRET present BUILD_APP_KEY
CHORES_SECRET missing optional token BUILD_TOKEN
CHORES_SECRET present FLARE_TOKEN
CHORES_SECRETS ready" "$out"
  expect_eq "and the Keychain is not read for a present key" "" "$(sec_calls)"

  : > "$WORK/secrets.list"; fresh
  out=$(secrets_run "$sh" "$P" acme "$C_ORG" "$P_ORG"); rc=$?
  expect_has "an App key whose entry is not on this Mac says so" "CHORES_SECRET missing required app-not-on-this-mac BUILD_APP_KEY workbench-board acme/build-app" "$out"
  out=$(ERR="workbench-board acme/build-app" secrets_run "$sh" "$P" acme "$C_ORG" "$P_ORG"); rc=$?
  expect_eq "a locked Keychain: exit 1" 1 "$rc"
  expect_has "and it says to unlock it" "Unlock it" "$out"

  fresh
  out=$(secrets_run "$sh" "$P" acme "$(chores_answer user '[{"name":"BUILD_TOKEN","required":true,"purpose":"p"}]')" "$P_ORG"); rc=$?
  expect_eq "a required token on a user-owned board" "CHORES_SECRET missing required token BUILD_TOKEN
CHORES_SECRETS missing 1 required" "$out"
  expect_eq "and the Keychain is never read for it" "" "$(sec_calls)"

  for refused in "gh:github.com|someone" "svc;id|acme/build-app" "github-cli|oauth" "workbench-board|beta/build-app" "workbench-board|Acme/build-app" "workbench-board|acme/x/build-app" "workbench-board|acme/" "workbench-board|/build-app" "workbench-board|acme/build app" "workbench-board|\$(id)"; do
    service=${refused%%|*}; account=${refused#*|}
    p=$(proposal_with refused "$(keyed "$service" "$account")")
    : > "$WORK/secrets.list"; fresh
    out=$(PRESENT="$service $account" SET=BUILD_APP_KEY secrets_run "$sh" "$P" acme "$C_ORG" "$p"); rc=$?
    expect_eq "entry [$service / $account], asked to set: exit 1" 1 "$rc"
    not_set "entry [$service / $account]: no upload"
    expect_eq "entry [$service / $account]: the Keychain is never asked" "" "$(sec_calls)"
    fresh
    out=$(PRESENT="$service $account" secrets_run "$sh" "$P" acme "$C_ORG" "$p"); rc=$?
    expect_has "entry [$service / $account]: reported as refused" "CHORES_SECRET missing required app-refused BUILD_APP_KEY" "$out"
    case "$out" in *"$account"*|*"$service"*) bad "entry [$service / $account]: the entry is never shown" ;; *) ok "entry [$service / $account]: the entry is never shown" ;; esac
  done

  for pair in "P_MAC|two identities, two entries" ; do
    : > "$WORK/secrets.list"; fresh
    out=$(PRESENT="workbench-board acme/build-app
workbench-board build-app" SET=BUILD_APP_KEY secrets_run "$sh" "$P" acme "$C_ORG" "$P_MAC"); rc=$?
    expect_eq "${pair#*|} for one secret name, asked to set: exit 1" 1 "$rc"
    not_set "${pair#*|} for one secret name: no upload"
    fresh
    out=$(secrets_run "$sh" "$P" acme "$C_ORG" "$P_MAC"); rc=$?
    expect_has "${pair#*|} for one secret name: reported as a conflict" "CHORES_SECRET missing required app-conflict BUILD_APP_KEY" "$out"
  done
  p=$(proposal_with appandtoken "$(keyed workbench-board acme/build-app)" acme '.proposal.identities["build-token"].env = "BUILD_APP_KEY"')
  : > "$WORK/secrets.list"; fresh
  out=$(PRESENT="workbench-board acme/build-app" SET=BUILD_APP_KEY secrets_run "$sh" "$P" acme "$C_ORG" "$p"); rc=$?
  expect_eq "an App and a token on one secret name, asked to set: exit 1" 1 "$rc"
  not_set "an App and a token on one secret name: no upload"
  : > "$WORK/secrets.list"; fresh
  out=$(PRESENT="workbench-board acme/build-app" SET=BUILD_APP_KEY secrets_run "$sh" "$P" acme "$C_ORG" "$P_SAMEKEY"); rc=$?
  expect_eq "two identities that name the same entry: the key is set" 0 "$rc"
  expect_eq "and it is that entry's key" "$PEM_KEY" "$(cat "$WORK/secret.stdin" 2>/dev/null)"

  for hostile in 'X;id' 'A B' '$(id)' '1ABC' 'GITHUB_TOKEN' 'github_x' "$(printf 'OK\nEVIL')" "$L129"; do
    fresh
    a=$(chores_answer hostile "$(jq -nc --arg n "$hostile" '[{name: $n, required: true, purpose: "p"}]')")
    out=$(secrets_run "$sh" "$P" acme "$a" "$P_ORG"); rc=$?
    expect_eq "secret name [$hostile]: exit 1" 1 "$rc"
    case "$out" in *"$hostile"*) bad "secret name [$hostile]: never printed" ;; *) ok "secret name [$hostile]: never printed" ;; esac
    expect_eq "secret name [$hostile]: gh is never called" "" "$(gh_calls)"
  done
  for shape in '{"secrets": []}' '{"secrets": [{"name": "A", "required": "yes"}]}' '{"secrets": "A"}' '[1]' 'not json'; do
    fresh; printf '%s' "$shape" > "$CANS/shape.json"
    out=$(secrets_run "$sh" "$P" acme "$CANS/shape.json" "$P_ORG"); rc=$?
    expect_eq "answer [$shape]: exit 1" 1 "$rc"
    expect_eq "answer [$shape]: gh is never called" "" "$(gh_calls)"
  done
  fresh
  out=$(secrets_run "$sh" "$P" acme "$C_ORG" "$P_BETA"); rc=$?
  expect_eq "a propose_settings answer for another owner: exit 1" 1 "$rc"
  expect_has "and it says so" "is for another owner" "$out"
  for owner in "" "acme;x" "a\$(id)" "$L40"; do
    fresh
    out=$(secrets_run "$sh" "$P" "$owner" "$C_ORG" "$P_ORG"); rc=$?
    expect_eq "owner [$owner]: exit 1" 1 "$rc"
    expect_eq "owner [$owner]: gh is never called" "" "$(gh_calls)"
  done
  fresh
  out=$(secrets_run "$sh" "$P" acme "$CANS/none.json" "$P_ORG"); rc=$?
  expect_eq "no saved answer: exit 1" 1 "$rc"
  expect_eq "no saved answer: gh is never called" "" "$(gh_calls)"
  out=$(secrets_run "$sh" "$P" acme "$C_ORG" "$CANS/none.json"); rc=$?
  expect_eq "no saved proposal: exit 1" 1 "$rc"
  expect_has "no saved proposal: says so" "No saved answer of propose_settings" "$out"
  expect_eq "no saved proposal: gh is never called" "" "$(gh_calls)"
  out=$(CGH_LIST_RC=1 secrets_run "$sh" "$P" acme "$C_ORG" "$P_ORG"); rc=$?
  expect_eq "secrets that cannot be listed: exit 1" 1 "$rc"
  fresh
  out=$(secrets_run "$sh" "$CSEC:$(chores_tools "secrets-nogh-$sh")" acme "$C_ORG" "$P_ORG"); rc=$?
  expect_eq "no gh on PATH: exit 1" 1 "$rc"
  expect_has "and it says so" "jq or gh is missing" "$out"
  NOJQ=$(chores_tools "secrets-nojq-$sh"); rm -f "$NOJQ/jq"
  out=$(secrets_run "$sh" "$CGH:$CSEC:$NOJQ" acme "$C_ORG" "$P_ORG"); rc=$?
  expect_eq "no jq on PATH: exit 1" 1 "$rc"
  expect_eq "no jq on PATH: gh is never called" "" "$(gh_calls)"
  : > "$WORK/secrets.list"; fresh
  out=$(SET=BUILD_APP_KEY secrets_run "$sh" "$CGH:$(chores_tools "secrets-nosec-$sh")" acme "$C_ORG" "$P_ORG"); rc=$?
  expect_eq "no security on PATH: exit 1" 1 "$rc"
  expect_has "and it says so" "security is missing" "$out"
  not_set "no security on PATH: no upload"

  : > "$WORK/secrets.list"; fresh
  out=$(SET=BUILD_APP_KEY PRESENT="workbench-board acme/build-app" secrets_run "$sh" "$P" acme "$C_ORG" "$P_ORG"); rc=$?
  expect_eq "setting a missing App key: exit 0" 0 "$rc"
  expect_eq "the key reaches gh secret set on its input" "$PEM_KEY" "$(cat "$WORK/secret.stdin" 2>/dev/null)"
  expect_has "gh secret set gets only the name and the repository" "secret set BUILD_APP_KEY --repo acme/.github" "$(gh_calls)"
  no_key "the key is never in a gh argument" "$(gh_calls)"
  no_key "the key is never in a security argument" "$(sec_calls)"
  no_key "the key is never printed" "$out"
  expect_eq "and the check after the set shows it" "CHORES_SECRET set BUILD_APP_KEY
CHORES_SECRET present BUILD_APP_KEY
CHORES_SECRET missing optional token BUILD_TOKEN
CHORES_SECRET missing required flare FLARE_TOKEN
CHORES_SECRETS missing 1 required" "$out"

  : > "$WORK/secrets.list"; fresh
  out=$(KEY="$HEX_KEY" SET=BUILD_APP_KEY PRESENT="workbench-board acme/build-app" secrets_run "$sh" "$P" acme "$C_ORG" "$P_ORG"); rc=$?
  expect_eq "a key in the hex form init stores: exit 0" 0 "$rc"
  expect_eq "and it reaches gh as the Keychain holds it" "$HEX_KEY" "$(cat "$WORK/secret.stdin" 2>/dev/null)"
  no_key "and it is never printed" "$out"
  for tail in 1 2; do
    : > "$WORK/secrets.list"; fresh
    if [ "$tail" = 1 ]; then value="${HEX_KEY}0a"; else value="${HEX_KEY}0a0a"; fi
    out=$(KEY="$value" SET=BUILD_APP_KEY PRESENT="workbench-board acme/build-app" secrets_run "$sh" "$P" acme "$C_ORG" "$P_ORG"); rc=$?
    expect_eq "a hex key with $tail trailing newlines: exit 0" 0 "$rc"
    expect_eq "a hex key with $tail trailing newlines: uploaded as stored" "$value" "$(cat "$WORK/secret.stdin" 2>/dev/null)"
  done
  UPPER_HEX=$(printf '%s' "$HEX_KEY" | tr 'abcdef' 'ABCDEF')
  : > "$WORK/secrets.list"; fresh
  out=$(KEY="$UPPER_HEX" SET=BUILD_APP_KEY PRESENT="workbench-board acme/build-app" secrets_run "$sh" "$P" acme "$C_ORG" "$P_ORG"); rc=$?
  expect_eq "hex in capitals: exit 0" 0 "$rc"

  for label in "an empty value" "a GitHub token" "a key of another kind" "a PEM header with no end" "hex of something else" "hex with a stray letter" "a PEM key with a line after its END line" "a hex key with a line after its END line"; do
    case "$label" in
      "an empty value") value="" ;;
      "a GitHub token") value="gho_FAKEBODY7f3a0123456789" ;;
      "a key of another kind") value="-----BEGIN OPENSSH PRIVATE KEY-----
$FAKE_BODY
-----END OPENSSH PRIVATE KEY-----" ;;
      "a PEM header with no end") value="-----BEGIN RSA PRIVATE KEY-----
$FAKE_BODY" ;;
      "hex of something else") value=$(printf 'gho_FAKEBODY7f3a' | od -An -tx1 | tr -d ' \n') ;;
      "hex with a stray letter") value="${HEX_KEY}g" ;;
      "a PEM key with a line after its END line") value="$PEM_KEY
gho_FAKEBODY7f3a" ;;
      "a hex key with a line after its END line") value=$(printf '%s\ngho_FAKEBODY7f3a' "$PEM_KEY" | od -An -tx1 | tr -d ' \n') ;;
    esac
    : > "$WORK/secrets.list"; fresh
    out=$(KEY="$value" SET=BUILD_APP_KEY PRESENT="workbench-board acme/build-app" secrets_run "$sh" "$P" acme "$C_ORG" "$P_ORG"); rc=$?
    expect_eq "$label in the entry: exit 1" 1 "$rc"
    expect_has "$label in the entry: says it holds no RSA private key" "holds no RSA private key" "$out"
    not_set "$label in the entry: no upload"
    no_key "$label in the entry: never printed" "$out"
  done

  for target in FLARE_TOKEN BUILD_TOKEN BUILD_APP_KEY build_app_key OTHER; do
    : > "$WORK/secrets.list"; [ "$target" = BUILD_APP_KEY ] && printf 'BUILD_APP_KEY\n' > "$WORK/secrets.list"; fresh
    out=$(SET="$target" PRESENT="workbench-board acme/build-app" secrets_run "$sh" "$P" acme "$C_ORG" "$P_ORG"); rc=$?
    expect_eq "set [$target], not a missing App key: exit 1" 1 "$rc"
    not_set "set [$target]: no upload"
  done
  : > "$WORK/secrets.list"; fresh
  out=$(SET=BUILD_APP_KEY secrets_run "$sh" "$P" acme "$C_ORG" "$P_ORG"); rc=$?
  expect_eq "set a key whose entry is not on this Mac: exit 1" 1 "$rc"
  not_set "set a key whose entry is not on this Mac: no upload"
  for hostile in 'X;id' '$(id)' 'A B' '1A'; do
    fresh
    out=$(SET="$hostile" secrets_run "$sh" "$P" acme "$C_ORG" "$P_ORG"); rc=$?
    expect_eq "set [$hostile]: exit 1" 1 "$rc"
    expect_eq "set [$hostile]: gh is never called" "" "$(gh_calls)"
  done
  : > "$WORK/secrets.list"; fresh
  out=$(CGH_SET_RC=1 SET=BUILD_APP_KEY PRESENT="workbench-board acme/build-app" secrets_run "$sh" "$P" acme "$C_ORG" "$P_ORG"); rc=$?
  expect_eq "a refused gh secret set: exit 1" 1 "$rc"
  no_key "and the key is never printed" "$out"
done

run_run() {
  local shbin; shbin=$(command -v "$1")
  ( PATH="$2" BOARD_OWNER="$3" run_sh "$1" "$shbin" "$WORK/chores-run.sh" 2>&1 )
}
for sh in $SHELLS; do
  echo "Testing setup's chores-run, under $sh:"
  P="$CGH:$SLEEPB:$(chores_tools "run-$sh")"

  fresh
  out=$(CGH_PREV=100 CGH_NEW=101 run_run "$sh" "$P" acme); rc=$?
  expect_eq "a first run that succeeds: exit 0" 0 "$rc"
  expect_eq "it reports the run, its result and what it printed" "CHORES_RUN_STARTED 101 https://github.com/acme/.github/actions/runs/101
CHORES_RUN_RESULT 101 success
CHORES_RUN_LOG the last 200 lines the run printed:
chores	board	added 3 issues
chores	claims	cleared 0 claims" "$out"
  expect_has "it starts the chores workflow of the owner" "workflow run board-chores.yml --repo acme/.github" "$(gh_calls)"
  expect_eq "every run lookup carries the workflow and event filters" 2 "$(gh_calls | grep -c -F 'run list --repo acme/.github --workflow board-chores.yml --event workflow_dispatch --limit 1 --json databaseId')"
  expect_eq "no run lookup goes without them" 2 "$(gh_calls | grep -c -F 'run list')"
  expect_has "and it reads the new run, not the earlier one" "run view 101 --repo acme/.github --json status,conclusion" "$(gh_calls)"
  case "$(gh_calls)" in *"run watch"*) bad "and it never waits with an unbounded gh run watch" ;; *) ok "and it never waits with an unbounded gh run watch" ;; esac

  fresh
  out=$(CGH_NEW=7 run_run "$sh" "$P" acme); rc=$?
  expect_eq "a first run with no run before it: exit 0" 0 "$rc"
  expect_has "and it finds the new run" "CHORES_RUN_RESULT 7 success" "$out"

  fresh
  out=$(CGH_PREV=100 CGH_NEW=101 CGH_END=failure run_run "$sh" "$P" acme); rc=$?
  expect_eq "a failed run: exit 1" 1 "$rc"
  expect_has "and it reports the failure" "CHORES_RUN_RESULT 101 failure" "$out"
  expect_has "and still shows what it printed" "added 3 issues" "$out"
  fresh
  out=$(CGH_PREV=100 CGH_NEW=101 CGH_END='$(id)' run_run "$sh" "$P" acme); rc=$?
  expect_has "an unknown conclusion is never echoed" "CHORES_RUN_RESULT 101 unknown" "$out"

  fresh
  out=$(CGH_PREV=100 CGH_NEW=101 CGH_STATUS=in_progress CGH_END=null run_run "$sh" "$P" acme); rc=$?
  expect_eq "a run still under way after the bound: exit 1" 1 "$rc"
  expect_has "it says the run is still running" "CHORES_RUN_RESULT 101 running" "$out"
  expect_has "and gives its URL" "https://github.com/acme/.github/actions/runs/101" "$out"
  case "$out" in *unknown*|*ecret*) bad "and it names no unknown result and no secret" ;; *) ok "and it names no unknown result and no secret" ;; esac
  expect_eq "the wait is bounded: 36 waits of 10 seconds" 36 "$(grep -c -x 10 "$WORK/sleep.calls")"
  case "$(gh_calls)" in *"--log"*) bad "and no log is read for an unfinished run" ;; *) ok "and no log is read for an unfinished run" ;; esac

  fresh
  out=$(CGH_DISPATCH_RC=1 CGH_PREV=100 CGH_NEW=101 run_run "$sh" "$P" acme); rc=$?
  expect_eq "a refused start: exit 1" 1 "$rc"
  case "$(gh_calls)" in *"run view"*) bad "and nothing is read" ;; *) ok "and nothing is read" ;; esac

  fresh
  out=$(CGH_PREV=100 CGH_NEW=100 run_run "$sh" "$P" acme); rc=$?
  expect_eq "a run that never shows up: exit 1" 1 "$rc"
  expect_eq "after a bounded wait: 18 waits of 5 seconds" 18 "$(grep -c -x 5 "$WORK/sleep.calls")"
  case "$(gh_calls)" in *"run view"*) bad "and the earlier run is never read" ;; *) ok "and the earlier run is never read" ;; esac

  fresh
  out=$(CGH_PREV=100 CGH_NEW='101;id' run_run "$sh" "$P" acme); rc=$?
  expect_eq "a new run id that is not a number: exit 1" 1 "$rc"
  case "$(gh_calls)" in *"run view"*) bad "and it is never read" ;; *) ok "and it is never read" ;; esac
  fresh
  out=$(CGH_PREV=100 CGH_NEW="$(printf '%021d' 1)" run_run "$sh" "$P" acme); rc=$?
  expect_eq "a new run id of 21 digits: exit 1" 1 "$rc"
  case "$(gh_calls)" in *"run view"*) bad "and it is never read" ;; *) ok "and it is never read" ;; esac
  fresh
  out=$(CGH_PREV=100 CGH_NEW="$(printf '%020d' 1)" run_run "$sh" "$P" acme); rc=$?
  expect_has "a new run id of 20 digits is read" "CHORES_RUN_RESULT $(printf '%020d' 1) success" "$out"
  fresh
  out=$(CGH_PREV='1 2' run_run "$sh" "$P" acme); rc=$?
  expect_eq "an earlier run id that is not a number: exit 1" 1 "$rc"
  case "$(gh_calls)" in *"workflow run"*) bad "and no run is started" ;; *) ok "and no run is started" ;; esac
  fresh
  out=$(CGH_PREV_RC=1 run_run "$sh" "$P" acme); rc=$?
  expect_eq "runs that cannot be read: exit 1" 1 "$rc"
  case "$(gh_calls)" in *"workflow run"*) bad "and no run is started" ;; *) ok "and no run is started" ;; esac
  out=$(run_run "$sh" "$SLEEPB:$(chores_tools "run-nogh-$sh")" acme); rc=$?
  expect_eq "no gh on PATH: exit 1" 1 "$rc"
  expect_has "and it says so" "gh is missing" "$out"

  for owner in "" "acme;x" "a\$(id)" "$L40"; do
    fresh
    out=$(run_run "$sh" "$P" "$owner"); rc=$?
    expect_eq "owner [$owner]: exit 1" 1 "$rc"
    expect_eq "owner [$owner]: gh is never called" "" "$(gh_calls)"
  done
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
