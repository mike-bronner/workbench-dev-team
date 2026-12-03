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

for block in board-apps board-owners dispatcher-install dispatcher-allow dispatch-prompt dispatch-schedule; do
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
  for t in jq grep tr paste cat; do ln -sf "$(command -v "$t")" "$dir/$t"; done
  printf '%s' "$dir"
}

SEC="$WORK/sec-bin"; mkdir -p "$SEC"
cat > "$SEC/security" <<STUB
#!$(command -v bash)
printf '%s\n' "\$*" >> "$WORK/security.calls"
case "\$*" in
  *" -w"|*" -w "*|*" -g"|*" -g "*) exit 99 ;;
  "find-generic-password -s workbench-board -a build-app") exit "\${STUB_BUILD:-0}" ;;
  "find-generic-password -s workbench-board -a review-app") exit "\${STUB_REVIEW:-0}" ;;
  *) exit 98 ;;
esac
STUB
chmod +x "$SEC/security"
PIN="github:mike-bronner/workbench-board#0123456789abcdef0123456789abcdef01234567"
manifest() { jq -n --arg a "$1" '{mcpServers: {"workbench-board": {command: "npx", args: ["-y", $a]}}}' > "$WORK/manifest-$2.json"; printf '%s' "$WORK/manifest-$2.json"; }
L39=$(printf '%039d' 0 | tr 0 a)
L40=$(printf '%040d' 0 | tr 0 a)
pinned_manifest() { manifest "\${WORKBENCH_BOARD_PACKAGE:-$1}" "$2"; }
GOOD_MANIFEST=$(pinned_manifest "$PIN" good)
apps_run() {
  local shbin; shbin=$(command -v "$1")
  ( if [ -n "${7:-}" ]; then export WORKBENCH_BOARD_PACKAGE="$7"; else unset WORKBENCH_BOARD_PACKAGE; fi
    PATH="$2" BOARD_OWNER="$3" PLUGIN_MANIFEST="$4" STUB_BUILD="${5:-0}" STUB_REVIEW="${6:-0}" "$shbin" "$WORK/board-apps.sh" 2>&1 )
}
sec_calls() { cat "$WORK/security.calls" 2>/dev/null; }

for sh in $SHELLS; do
  echo "Testing setup's board-apps, under $sh:"
  TOOLS=$(tools_bin "apps-$sh")
  P="$SEC:$TOOLS"

  : > "$WORK/security.calls"
  out=$(apps_run "$sh" "$P" acme "$GOOD_MANIFEST" 0 0); rc=$?
  expect_eq "both keys present: exit 0" 0 "$rc"
  expect_eq "both keys present: no init is offered" "BOARD_APP build present
BOARD_APP review present" "$out"
  expect_eq "it asks for each App's entry, and never for a secret" "find-generic-password -s workbench-board -a build-app
find-generic-password -s workbench-board -a review-app" "$(sec_calls)"

  out=$(apps_run "$sh" "$P" acme "$GOOD_MANIFEST" 44 0); rc=$?
  expect_eq "build key missing: exit 0" 0 "$rc"
  expect_eq "build key missing: init build at the pinned ref" "BOARD_APP build missing: npx -y $PIN init build --org acme
BOARD_APP review present" "$out"

  out=$(apps_run "$sh" "$P" acme "$GOOD_MANIFEST" 0 44); rc=$?
  expect_eq "review key missing: exit 0" 0 "$rc"
  expect_eq "review key missing: init review at the pinned ref" "BOARD_APP build present
BOARD_APP review missing: npx -y $PIN init review --org acme" "$out"

  out=$(apps_run "$sh" "$P" acme "$GOOD_MANIFEST" 0 36); rc=$?
  expect_eq "a Keychain that cannot be read: exit 1" 1 "$rc"
  expect_has "and says so" "could not be read for the review App's key" "$out"
  case "$out" in *"BOARD_APP review"*) bad "and offers no init for it" ;; *) ok "and offers no init for it" ;; esac

  out=$(apps_run "$sh" "$P" acme "$GOOD_MANIFEST" 44 0 "github:mike-bronner/workbench-board#v1.2.0"); rc=$?
  expect_eq "a pinned GitHub override: exit 0" 0 "$rc"
  expect_has "and init runs at the override" "npx -y github:mike-bronner/workbench-board#v1.2.0 init build --org acme" "$out"

  for pkg in "workbench-board" "workbench-board@1.0.0" "github:someone-else/workbench-board#abc" "github:mike-bronner/workbench-board" "github:mike-bronner/workbench-board#main;x" $'github:mike-bronner/workbench-board#abc\nx'; do
    : > "$WORK/security.calls"
    out=$(apps_run "$sh" "$P" acme "$(pinned_manifest "$pkg" bad)" 44 44); rc=$?
    expect_eq "package $pkg: exit 1" 1 "$rc"
    expect_has "package $pkg: says it is not a pinned GitHub ref" "not start workbench-board from a pinned GitHub ref" "$out"
    case "$out" in *npx*) bad "package $pkg: prints no npx command" ;; *) ok "package $pkg: prints no npx command" ;; esac
    expect_eq "package $pkg: reads no Keychain entry" "" "$(sec_calls)"
  done

  out=$(apps_run "$sh" "$P" acme "$GOOD_MANIFEST" 44 44 "workbench-board"); rc=$?
  expect_eq "an npm override: exit 1" 1 "$rc"
  case "$out" in *npx*) bad "an npm override: prints no npx command" ;; *) ok "an npm override: prints no npx command" ;; esac

  out=$(apps_run "$sh" "$P" acme "$WORK/no-manifest.json" 44 44); rc=$?
  expect_eq "no manifest: exit 1" 1 "$rc"

  for owner in "" "acme;x" "-acme" "acme-" "acme corp" "a\$(id)" $'acme\nx' "$L40"; do
    : > "$WORK/security.calls"
    out=$(apps_run "$sh" "$P" "$owner" "$GOOD_MANIFEST" 44 44); rc=$?
    expect_eq "owner [$owner]: exit 1" 1 "$rc"
    expect_has "owner [$owner]: says it is not a login" "is not a GitHub login" "$out"
    expect_eq "owner [$owner]: reads no Keychain entry" "" "$(sec_calls)"
    case "$out" in *npx*) bad "owner [$owner]: prints no npx command" ;; *) ok "owner [$owner]: prints no npx command" ;; esac
  done

  for owner in a "$L39"; do
    : > "$WORK/security.calls"
    out=$(apps_run "$sh" "$P" "$owner" "$GOOD_MANIFEST" 44 0); rc=$?
    expect_eq "owner [$owner]: exit 0" 0 "$rc"
    expect_has "owner [$owner]: init names it" "init build --org $owner" "$out"
    expect_eq "owner [$owner]: both entries are read" 2 "$(sec_calls | grep -c .)"
  done

  out=$(apps_run "$sh" "$TOOLS" acme "$GOOD_MANIFEST" 44 44); rc=$?
  expect_eq "no security on PATH: exit 1, so the real Keychain is never reached" 1 "$rc"
  expect_has "and says security is missing" "security is missing" "$out"
done

echo "Testing board-apps with the shipped manifest:"
out=$(apps_run bash "$SEC:$(tools_bin shipped)" acme "$REPO/.claude-plugin/plugin.json" 44 44); rc=$?
expect_eq "exit 0" 0 "$rc"
if printf '%s\n' "$out" | grep -Eq '^BOARD_APP build missing: npx -y github:mike-bronner/workbench-board#[0-9a-f]{40} init build --org acme$'; then
  ok "the shipped manifest pins a full commit"
else
  bad "the shipped manifest pins a full commit: got [$out]"
fi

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
