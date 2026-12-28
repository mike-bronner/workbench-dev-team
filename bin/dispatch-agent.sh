#!/usr/bin/env bash
# Dispatch one dev-team agent as a detached subprocess, behind the circuit breaker.
#
# Environment read:
#   DISPATCH_DRY_RUN=1  print the command that would run; spawn nothing, consume nothing
#   LOGDIR, DISPATCH_SETTINGS, DISPATCH_PLUGIN_KEY, RUNROOT  test overrides
#
# A malformed or absent setting never blocks a dispatch — every
# knob falls back to its default,
# and a knob with no default (model, effort) is left off, so the agent
# definition's own pin applies where it has one and Claude Code's default
# applies where it has none.
#
# The knobs are the plugin's userConfig rows, edited in /config. Claude Code
# keeps a value the user set in ~/.claude/settings.json, under
# .pluginConfigs["workbench-dev-team@claude-workbench"].options, and keeps no
# default there: a row the user never set is absent. So each default below
# matches the row's default in .claude-plugin/plugin.json, and
# bin/test-dispatch-agent.sh holds the two together.
set -u

SETTINGS="${DISPATCH_SETTINGS:-$HOME/.claude/settings.json}"
PLUGIN_KEY="${DISPATCH_PLUGIN_KEY:-workbench-dev-team@claude-workbench}"
LOGDIR="${LOGDIR:-$HOME/.claude-workbench/dev-team-logs}"
RUNROOT="${RUNROOT:-$HOME/Developer/scratchpad}"   # a scratch root; each run's folder goes here

MODE=dispatch
case "${1:-}" in
  --check) MODE=check; shift ;;
  --mark-escalated) MODE=mark; shift ;;
  --compact-digest) MODE=digest ;;
esac

DIGEST_CEILING=15000

digest_path() {
  local vault="${WORKBENCH_MEMORY_PATH:-}"
  [ -n "$vault" ] || vault=$(jq -r '.memory_path // empty' \
    "$HOME/.claude/plugins/data/workbench-core-claude-workbench/config.json" 2>/dev/null)
  printf '%s/dev-team/top-lessons.md' "${vault:-$HOME/Documents/Claude/Memory}"
}

DIGEST_AWK='
function bytes(i) { return length(line[i]) + 1 }
{ line[NR] = $0 }
END {
  n = NR; s = 0; open = 0; size = 0; compacted = 0
  for (i = 1; i <= n; i++) {
    size += bytes(i)
    if (line[i] ~ /^## [0-9]+\. .+ — ~?[0-9]+ events?$/) {
      s++; first[s] = i; open = 1
      t = line[i]; sub(/.* — /, "", t); count[s] = t; sub(/ events?$/, "", t); approx[s] = t ~ /^~/ ? "~" : ""; sub(/^~/, "", t); tally[s] = t + 0
      nm = line[i]; sub(/^## [0-9]+\. /, "", nm); sub(/ — ~?[0-9]+ events?$/, "", nm); name[s] = nm
      kept[s] = 1
    } else if (line[i] ~ /^\*\*Compacted out/) {
      compacted = i; open = 0
    } else if (open && (line[i] ~ /^## / || line[i] == "---")) {
      open = 0
    }
    if (open) { owner[i] = s; secbytes[s] += bytes(i); last[s] = i }
  }
  if (s == 0) { print "OVER\t" real "\t" real; exit }
  at = compacted ? compacted : last[s] + 1
  entries = compacted ? substr(line[compacted], index(line[compacted], ":**") + 3) : ""
  sub(/^ +/, "", entries)
  before = real; left = s; dropped = ""
  header = "**Compacted out (tally kept, rules dropped; events in dev-team/review-learnings/):** "
  size += (compacted ? length(entries) - bytes(compacted) : 1) + length(header) + 1
  while (size > ceiling && left > 1) {
    pick = 0
    for (k = 1; k <= s; k++) if (kept[k] && (pick == 0 || tally[k] <= tally[pick])) pick = k
    kept[pick] = 0; left--
    entry = name[pick] " — " count[pick]
    size -= secbytes[pick]
    size += length(entry) + (entries == "" ? 0 : 2)
    entries = entries == "" ? entry : entries "; " entry
    dropped = dropped (dropped == "" ? "" : ", ") name[pick] " (" approx[pick] tally[pick] ")"
  }
  if (size > ceiling) { print "OVER\t" before "\t" size; exit }
  k = 0
  for (i = 1; i <= n; i++) {
    if (i == at) { print header entries > out; if (!compacted) print "" > out }
    if (i == compacted) continue
    if (owner[i] && !kept[owner[i]]) continue
    if (owner[i] && i == first[owner[i]]) { k++; l = line[i]; sub(/^## [0-9]+\./, "## " k ".", l); print l > out; continue }
    print line[i] > out
  }
  if (at > n) { print header entries > out }
  print "COMPACTED\t" before "\t" size "\t" dropped
}'

digest_warning() {
  printf 'DIGEST\t⚠️ %s is %s bytes, over its %s-byte ceiling, and %s. Holmes writes a count bump only until someone consolidates the digest by hand.\n' "$1" "$2" "$DIGEST_CEILING" "$3"
}

compact_digest() {
  local file dir real snap tmp verdict before after dropped
  file=$(digest_path)
  dir=$(dirname "$file")
  for _ in 1 2; do
    [ -f "$file" ] || return 0
    real=$(wc -c < "$file" | tr -d ' ')
    [ "${real:-0}" -le "$DIGEST_CEILING" ] && return 0
    snap=$(mktemp "$dir/.top-lessons.md.XXXXXX" 2>/dev/null) || snap=
    tmp=$(mktemp "$dir/.top-lessons.md.XXXXXX" 2>/dev/null) || tmp=
    if [ -z "$snap" ] || [ -z "$tmp" ] || ! cp -p "$file" "$snap" || ! cp -p "$file" "$tmp"; then
      rm -f -- ${snap:+"$snap"} ${tmp:+"$tmp"}
      digest_warning "$file" "$real" "its folder is not writable, so it could not be compacted"
      return 1
    fi
    real=$(wc -c < "$snap" | tr -d ' ')
    verdict=$(LC_ALL=C awk -v ceiling="$DIGEST_CEILING" -v real="$real" -v out="$tmp" "$DIGEST_AWK" "$snap")
    IFS=$'\t' read -r verdict before after dropped <<< "$verdict"
    if [ "$verdict" != COMPACTED ]; then
      rm -f -- "$snap" "$tmp"
      digest_warning "$file" "${before:-$real}" "compaction cannot bring it under: with only the most-cited lesson kept it is ${after:-?} bytes. The file is unchanged"
      return 1
    fi
    if ! cmp -s "$snap" "$file"; then
      rm -f -- "$snap" "$tmp"
      continue
    fi
    if mv -f "$tmp" "$file"; then
      rm -f -- "$snap"
      printf 'DIGEST\tcompacted %s from %s to %s bytes, under its %s-byte ceiling. Moved to the compacted-out line with their tallies: %s.\n' "$file" "$before" "$after" "$DIGEST_CEILING" "$dropped"
      return 0
    fi
    rm -f -- "$snap" "$tmp"
    digest_warning "$file" "$before" "the compacted copy could not replace it. The file is unchanged"
    return 1
  done
  digest_warning "$file" "$real" "it changed during both compaction attempts, so each compacted copy was discarded. The file keeps those changes"
  return 1
}

if [ "$MODE" = digest ]; then
  compact_digest
  exit
fi

is_key() { [[ "$1" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[1-9][0-9]*$ ]] && ! [[ "$1" =~ ^(\.\.?/|[^/]*/\.\.?#) ]]; }
slug() { printf '%s' "$1" | tr 'A-Z/#' 'a-z++'; }
usage() {
  {
    echo "usage: $(basename "$0") [--check|--mark-escalated] <lestrade|holmes|watson> <owner/repo#n|owner/repo>"
    echo "       $(basename "$0") watch <owner/repo#n> <watson-login>"
    echo "       $(basename "$0") --compact-digest"
  } >&2
  exit 2
}

EXTERNAL=
WATCH=
if [ "${1:-}" = watch ]; then
  if [ "$MODE" != dispatch ] || [ $# -ne 3 ] || ! is_key "${2:-}" \
    || ! [[ "${3:-}" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\[bot\])?$ ]]; then
    echo "usage: $(basename "$0") watch <owner/repo#n> <watson-login>" >&2
    exit 2
  fi
  WATCH_REPO=${2%#*}
  WATCH_ISSUE=${2##*#}
  WATCH_LOGIN=$3
  WATCH=1
  AGENT=watson
  TARGET=$2
  ID=$(slug "$TARGET")
  SWEEP=0
elif [ "${1:-}" = external ]; then
  EXTERNAL_USAGE="usage: $(basename "$0") [--check|--mark-escalated] external <issue|review> <owner/repo#n>"
  case "${2:-}" in
    issue) AGENT=watson ;;
    review) AGENT=holmes ;;
    *) echo "$EXTERNAL_USAGE" >&2; exit 2 ;;
  esac
  EXTERNAL=$2
  TARGET="${3:-}"
  if [ $# -ne 3 ] || ! is_key "$TARGET"; then
    echo "$EXTERNAL_USAGE" >&2
    exit 2
  fi
  SWEEP=0
  ID=$(slug "$TARGET")
else
  AGENT="${1:-}"
  TARGET="${2:-}"

  case "$AGENT" in
    lestrade|holmes|watson) ;;
    *) usage ;;
  esac

  if [ -z "$TARGET" ]; then
    echo "$(basename "$0"): missing target (an owner/repo#n item key, or owner/repo for a lestrade sweep)" >&2
    exit 2
  fi

  SWEEP=0
  case "$TARGET" in
    *#*)
      is_key "$TARGET" || usage
      ;;
    */*)
      is_key "$TARGET#1" || usage
      if [ "$AGENT" != lestrade ] || [ "$MODE" != dispatch ]; then
        echo "$(basename "$0"): only a lestrade dispatch takes a repo sweep target, got '$TARGET'" >&2
        exit 2
      fi
      SWEEP=1
      ;;
    *)
      usage
      ;;
  esac

  ID=$(slug "$TARGET")
fi
MARKER="$LOGDIR/$AGENT-$ID.escalated"   # presence => the breaker escalated this item before

# ── The circuit breaker ───────────────────────────────────────────────────────
#
# An agent can die on a fatal, non-recoverable error before it ever runs a tool
# — most notably `API Error: Output blocked by content filtering policy`. It then
# never moves its own item, so every tick re-dispatches it forever. The breaker
# reads the item's own run logs and lock, never its content, and prints one of
# DISPATCH, SKIP, REPRIEVE, or ESCALATE. The policy, lane by lane:
#
#   - A live run on this item holds it (SKIP). A dispatched agent writes its
#     status at the END of its run, so for its whole life the item still reads as
#     lane-eligible, and a second run would duplicate it and race its board
#     writes. The lock is per agent and per item. A dead PID reads as free.
#   - A human re-activation wins (REPRIEVE). The marker says the breaker escalated
#     this item before, so its return to the lane means a human moved it back.
#     One fresh run, at a raised budget. If it wedges again, escalation starts
#     from scratch, so each human touch buys one real attempt.
#   - The content filter escalates on the first hit, in any lane. The deliverable
#     itself trips it, so no retry can succeed.
#   - A hard USD budget kill escalates on the first hit for Lestrade and Holmes:
#     the same workload at the same cap hits the same wall. Two exceptions. Holmes
#     is dispatched instead when the dev lane logged a run after the killed
#     review, because Watson's push made the next review a different job (item
#     575, phpcs-rules#375). And Watson escalates only after CB_FATAL_STRIKES
#     consecutive budget kills, because it resumes on a persistent branch and each
#     capped run starts further along. Measured over 1,015 runs: 69 hard kills
#     across 52 items, and no item needed a 4th. Watson's graceful wind-down
#     never writes the kill signature and never escalates.
#   - Any other fatal escalates after CB_FATAL_STRIKES identical runs for
#     Lestrade and Holmes, and never for Watson: a 529 or a partial is not
#     provably terminal, and "tried too many times" is Holmes's call after review.
preflight() {
  CB_BUDGET_SIG='Exceeded USD budget'   # the HARD kill the harness writes
  # The last three lines of a run's log, not counting its permission refusals.
  # They print during the run and just before its final result, and they quote
  # the refused call, so a refused command that names a signature would
  # otherwise read as one.
  cb_tail() { grep -v '^Permission denied: ' "$1" 2>/dev/null | tail -3; }
  CB_FATAL_STRIKES=3
  local cb_latest cb_pid cb_f cb_sig cb_strikes cb_newer_watson
  cb_latest=$(ls -t "$LOGDIR/$AGENT-$ID-"*.log 2>/dev/null | head -1)
  if cb_pid=$(live_pid "$AGENT"); then
    printf 'SKIP\ta run dispatched on this item is still alive (pid %s) — a second one would duplicate its work and race its board writes\n' "$cb_pid"
  elif [ "$AGENT" = holmes ] && [ -z "$EXTERNAL" ] && cb_pid=$(live_pid watson); then
    printf 'SKIP\ta Watson run on this item is still alive (pid %s) and may still push to its branch, so a review now would read a head that is about to change\n' "$cb_pid"
  elif [ -f "$MARKER" ]; then
    printf 'REPRIEVE\thuman re-activated a previously-escalated item — granting one fresh run with a raised budget\n'
  elif [ -z "$cb_latest" ]; then
    echo DISPATCH
  elif cb_tail "$cb_latest" | grep -qi 'content filtering policy'; then
    printf 'ESCALATE\toutput blocked by the content filtering policy — a required deliverable trips the output content filter, so the run can never succeed on retry\n'
  elif cb_tail "$cb_latest" | grep -qF "$CB_BUDGET_SIG"; then
    if [ "$AGENT" = watson ]; then
      cb_strikes=0
      # Newest first, one path per line: ls -t is what orders by mtime.
      while IFS= read -r cb_f; do
        cb_tail "$cb_f" | grep -qF "$CB_BUDGET_SIG" || break   # streak broken
        cb_strikes=$((cb_strikes + 1))
      done < <(ls -t "$LOGDIR/$AGENT-$ID-"*.log 2>/dev/null)
      if [ "$cb_strikes" -ge "$CB_FATAL_STRIKES" ]; then
        printf 'ESCALATE\t%s consecutive runs were killed by the USD budget cap without reaching review — raise the watsonMaxBudgetUsd setting in /config or split the work, then move the item back to its lane for a raised-budget reprieve\n' "$cb_strikes"
      else
        echo DISPATCH
      fi
    else
      cb_newer_watson=$(ls -t "$LOGDIR/watson-$ID-"*.log 2>/dev/null | head -1)
      if [ "$AGENT" = holmes ] && [ -n "$cb_newer_watson" ] && [ "$cb_newer_watson" -nt "$cb_latest" ]; then
        echo DISPATCH   # the dev lane moved this item on — not the same wall
      else
        printf 'ESCALATE\tthe run hit the configured USD budget cap before completing, so re-running at the same cap will hit the same wall — raise the %sMaxBudgetUsd setting in /config or split the work, then move the item back to its lane for a raised-budget reprieve\n' "$AGENT"
      fi
    fi
  elif [ "$AGENT" = watson ]; then
    echo DISPATCH
  else
    cb_sig=$(cb_tail "$cb_latest" | grep -iE '^(API Error|Execution error|Error:)' | tail -1)
    if [ -z "$cb_sig" ]; then
      echo DISPATCH
    else
      cb_strikes=0
      while IFS= read -r cb_f; do
        cb_tail "$cb_f" | grep -qiF "$cb_sig" || break   # streak broken
        cb_strikes=$((cb_strikes + 1))
      done < <(ls -t "$LOGDIR/$AGENT-$ID-"*.log 2>/dev/null)
      if [ "$cb_strikes" -ge "$CB_FATAL_STRIKES" ]; then
        printf 'ESCALATE\t%s consecutive runs died with the same fatal error: %s\n' "$cb_strikes" "$cb_sig"
      else
        echo DISPATCH
      fi
    fi
  fi
}

live_pid() {
  local pid
  pid=$(cat "$LOGDIR/$1-$ID.lock" 2>/dev/null || true)
  case "$pid" in ''|0|*[!0-9]*) return 1 ;; esac   # `kill -0 0` hits our own process group — never a run
  kill -0 "$pid" 2>/dev/null && printf '%s' "$pid"
}

WATCH_TRIES=3
WATCH_FILE="$LOGDIR/watson-$ID.watch"
WATCH_JQ_COMMENTS='[.[] | if type == "array" then .[] else error("not a comment list") end
  | select(.user.login? == $login)
  | (.body // "" | split("\n") | map(rtrimstr("\r"))) as $lines
  | select(any($lines[]; . == "<!-- workbench-board:role=watson -->"))
  | ($lines[0] | capture("^<!-- watson-watch(?: read=(?<read>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z))?(?<asks> asks)? -->$")) as $m
  | {created_at, read: ($m.read // ""), asks: ($m.asks != null),
     summary: ($lines[1] // "" | gsub("[\t`]"; "") | .[0:200])}]'

watch_verdict() {
  local base branches branch mine pulls pr view facts last flags pages watch trusted tries
  base=$(gh repo view "$WATCH_REPO" --json defaultBranchRef) \
    && base=$(jq -er '.defaultBranchRef.name | strings' <<< "$base") \
    && branches=$(gh api --paginate "repos/$WATCH_REPO/branches?per_page=100") \
    && branches=$(jq -rs --arg re "^(build|chore|ci|docs|feat|feature|fix|perf|refactor|revert|style|test|watson)/$WATCH_ISSUE(-.*)?\$" \
      '.[] | if type == "array" then .[] else error("not a branch list") end | .name | strings | select(test($re))' <<< "$branches") \
    || { printf 'SKIP\tthe branches of %s could not be read\n' "$WATCH_REPO"; return; }
  case "$(printf '%s' "$branches" | grep -c .)" in
    0) printf 'IDLE\tno branch for #%s exists\n' "$WATCH_ISSUE"; return ;;
    1) branch=$branches ;;
    *) printf 'IDLE\tmore than one branch for #%s exists, so a person may own one, and the watch touches none\n' "$WATCH_ISSUE"; return ;;
  esac
  case "$branch" in
    watson/*) mine=1 ;;
    *) mine=$(gh api "repos/$WATCH_REPO/compare/$base...$branch") \
         && mine=$(jq -r --arg n "$WATCH_ISSUE" 'if (.commits | type) == "array" then
             [.commits[].commit.message // "" | split("\n")[] | rtrimstr("\r")
               | select(. == "Watson-Branch: #\($n)" or . == "chore: start work on #\($n)")] | if length > 0 then 1 else 0 end
             else error("not a comparison") end' <<< "$mine") \
         || { printf 'SKIP\tthe commits of branch %s could not be read\n' "$branch"; return; } ;;
  esac
  [ "$mine" = 1 ] || { printf 'IDLE\tbranch %s is not one Watson started, so it is not the watch'"'"'s to touch\n' "$branch"; return; }

  pulls=$(gh pr list -R "$WATCH_REPO" --head "$branch" --state all --limit 200 --json number,headRefName,isCrossRepository,state) \
    && pr=$(jq -r --arg b "$branch" 'if type == "array" then
        [.[] | select(.headRefName == $b and .isCrossRepository == false)][0] // {} | if .state == "OPEN" then .number else "" end
        else error("not a list") end' <<< "$pulls") \
    || { printf 'SKIP\tthe pull requests of %s could not be read\n' "$WATCH_REPO"; return; }
  [ -n "$pr" ] || { printf 'IDLE\tthe newest pull request on branch %s is not an open one from this repository\n' "$branch"; return; }

  view=$(gh pr view "$pr" -R "$WATCH_REPO" --json headRefName,isCrossRepository,isDraft,mergeable,statusCheckRollup,commits) \
    && facts=$(jq -r --arg b "$branch" '
      if (.isDraft | type) != "boolean" or (.commits | type) != "array" or .headRefName != $b or .isCrossRepository != false
      then error("not this repository'"'"'s pull request on the branch") else . end
      | [ (if .isDraft then "draft" else empty end),
          (if any(.statusCheckRollup[]?; (.conclusion // "" | IN("FAILURE", "TIMED_OUT", "STARTUP_FAILURE"))
                or (.state // "" | IN("FAILURE", "ERROR"))) then "failing-check" else empty end),
          (if .mergeable == "CONFLICTING" then "conflict" else empty end) ] as $flags
      | "\([.commits[].committedDate | strings] | max // "")\t\($flags | join(" "))"' <<< "$view") \
    || { printf 'SKIP\tpull request #%s of %s could not be read\n' "$pr" "$WATCH_REPO"; return; }
  IFS=$'\t' read -r last flags <<< "$facts"
  case " $flags " in
    *" draft "*) printf 'IDLE\tpull request #%s is a draft, so it waits on an answer, not on a fix\n' "$pr"; return ;;
  esac

  pages=$(gh api --paginate "repos/$WATCH_REPO/issues/$pr/comments?per_page=100") \
    && watch=$(jq -sc --arg login "$WATCH_LOGIN" "$WATCH_JQ_COMMENTS" <<< "$pages") \
    || { printf 'SKIP\tthe comments on pull request #%s could not be read\n' "$pr"; return; }
  if [ ! -f "$(dirname "$0")/trusted-comments.sh" ]; then
    printf 'SKIP\ttrusted-comments.sh is not beside %s, so no comment can be judged. Rerun /workbench-dev-team:setup\n' "$0"
    return
  fi
  trusted=$(WORKBENCH_DEV_TEAM_EXTERNAL='' bash "$(dirname "$0")/trusted-comments.sh" "$WATCH_REPO" "$pr" --no-issue-author --pr) \
    || { printf 'SKIP\tthe trusted comments on pull request #%s could not be read\n' "$pr"; return; }
  tries=$(jq -Rsc 'split("\n") | map(select(. != "") | split("\t") | {at: .[0], reasons: (.[2] // "")})' "$WATCH_FILE" 2>/dev/null) || tries='[]'

  jq -nr --argjson watch "$watch" --argjson trusted "$trusted" --argjson tries "$tries" --arg last "$last" \
    --arg flags "$flags" --arg pr "$pr" --argjson cap "$WATCH_TRIES" '
    ([$watch[] | .read | select(. != "")] | max) as $read
    | ([$watch[] | .created_at] | max // "") as $answered
    | (if $read == null or $last > $answered then [$read // "", $last] | max else $read end) as $since
    | any($trusted[]; .created_at > $since) as $new
    | (($flags | split(" ") | map(select(. != ""))) + (if $new then ["comment"] else [] end)) as $reasons
    | ($watch | max_by(.created_at) // {asks: false}) as $newest
    | if $newest.asks and ($new | not) then
        "IDLE\tthe newest watch comment on pull request #\($pr) asks a question, and no trusted comment has answered it"
      elif $reasons == [] then "IDLE\tpull request #\($pr) has no failing check, no conflict with its base and no new trusted comment"
      elif ($tries | length) >= $cap then
        ($tries[0].at) as $first
        | [$watch[] | select(.created_at > $first) | .summary] as $said
        | "ESCALATE\tthe PR watch stopped after \($tries | length) runs on pull request #\($pr), which still has: \($reasons | join(", ")). The runs were dispatched for: \([$tries | to_entries[] | "\(.key + 1). \(.value.reasons)"] | join(" ")). "
          + (if $said == [] then "None of them posted a watch comment."
             else "Their watch comments say: \([$said | to_entries[] | "\(.key + 1). \(.value)"] | join(" "))" end)
      else "WATCH\t\($pr)\t\($reasons | join(", "))\t\($since)" end' \
    || printf 'SKIP\tthe comments on pull request #%s could not be judged\n' "$pr"
}

if [ "$MODE" = check ]; then
  preflight
  exit 0
fi

if [ "$MODE" = mark ]; then
  # Called only after the escalation `move` succeeded: without a real escalation
  # there is nothing for a later re-activation to reprieve.
  mkdir -p "$LOGDIR"
  : > "$MARKER"
  [ "$AGENT" != watson ] || [ -n "$EXTERNAL" ] || rm -f "$WATCH_FILE"
  printf 'marked %s-%s escalated\n' "$AGENT" "$ID"
  exit 0
fi

if [ -n "$WATCH" ] && HOLMES_PID=$(live_pid holmes); then
  printf 'SKIP\ta Holmes review of this item is still alive (pid %s), and a push now would change the head it reads\n' "$HOLMES_PID"
  exit 0
fi

REPRIEVE=0
if [ "$SWEEP" = 0 ]; then
  VERDICT=$(preflight)
  case "$VERDICT" in
    SKIP*|ESCALATE*) printf '%s\n' "$VERDICT"; exit 0 ;;
  esac
  if [ -n "$WATCH" ]; then
    WATCH_LINE=$(watch_verdict)
    case "$WATCH_LINE" in
      WATCH$'\t'*) IFS=$'\t' read -r _ WATCH_PR WATCH_REASONS WATCH_SINCE <<< "$WATCH_LINE" ;;
      *) printf '%s\n' "$WATCH_LINE"; exit 0 ;;
    esac
  fi
  case "$VERDICT" in
    REPRIEVE*) printf '%s\n' "$VERDICT"; REPRIEVE=1 ;;
  esac
fi

# Per-agent defaults, used when the settings file is missing, malformed, or has
# no value for the row. Each matches the row's default in plugin.json, so a
# lost settings file cannot lift a cap. Model and effort have no default here on
# purpose. Their rows default to the agents' own pin, claude-opus-5-5[1m] at
# medium, and an absent value omits the flag, so the run falls back to the mode
# agent's own frontmatter, which bin/compose-agents.sh copies from the public
# agent file. A baked-in value here would be one more copy to drift.
case "$AGENT" in
  lestrade) DEFAULT_BUDGET=;      DEFAULT_FALLBACK=haiku ;;
  holmes)   DEFAULT_BUDGET=10.00; DEFAULT_FALLBACK=sonnet ;;
  watson)   DEFAULT_BUDGET=10.00; DEFAULT_FALLBACK=sonnet,haiku ;;
esac

cfg() {
  # cfg <row> <fallback>: the row's value, or the fallback when it is absent,
  # empty, or unreadable.
  local value
  value=$(jq -r --arg k "$PLUGIN_KEY" --arg f "$1" \
    '.pluginConfigs[$k].options[$f] // empty | tostring' "$SETTINGS" 2>/dev/null) || value=""
  [ -n "$value" ] && printf '%s' "$value" || printf '%s' "$2"
}

MODEL=$(cfg "${AGENT}Model" "")
EFFORT=$(cfg "${AGENT}Effort" "")
FALLBACK=$(cfg "${AGENT}Fallback" "$DEFAULT_FALLBACK")
BUDGET=$(cfg "${AGENT}MaxBudgetUsd" "$DEFAULT_BUDGET")

# Reprieve: a human re-activated a previously-escalated item, so they have
# accepted the cost — raise the cap for this one run. Inert on ordinary ticks.
if [ "$REPRIEVE" = 1 ] && [ -n "$BUDGET" ]; then
  MULT=$(cfg reprieveBudgetMultiplier 3)
  BUDGET=$(awk -v b="$BUDGET" -v m="$MULT" 'BEGIN{printf "%.2f", b*m}')
fi

STAMP=$(date +%Y%m%d-%H%M%S)

# The mode agent the run starts as. Each prompt below is a token that picks one
# mode, so the run loads only that mode's prompt: agents/<mode>.md, composed by
# bin/compose-agents.sh. `--agent` resolves a type before any hooks module
# loads, so these are agent files and never a type the dev-team mod registers.
case "$AGENT" in
  watson) MODE_TYPE=watson-board ;;
  holmes) MODE_TYPE=holmes-board ;;
  lestrade) if [ "$SWEEP" = 1 ]; then MODE_TYPE=lestrade-sweep; else MODE_TYPE=lestrade-item; fi ;;
esac
[ -z "$EXTERNAL" ] || MODE_TYPE=$AGENT-external

if [ "$SWEEP" = 1 ]; then
  PROMPT="Repo sweep: $TARGET"
  LOG="$LOGDIR/${AGENT}-sweep-$(printf '%s' "$TARGET" | tr '/' '-')-$STAMP.log"
  LOCK=
else
  PROMPT="Item ID: $TARGET"
  [ -z "$EXTERNAL" ] || PROMPT="External $EXTERNAL: $TARGET"
  [ -z "$WATCH" ] || PROMPT="Watch Item ID: $TARGET PR #$WATCH_PR: $WATCH_REASONS. Comments after: ${WATCH_SINCE:-none}"
  LOG="$LOGDIR/${AGENT}-${ID}-$STAMP.log"
  # In-flight lock: the pre-flight SKIPs this item while this PID lives. Sweeps
  # are not per-item and take no lock.
  LOCK="$LOGDIR/${AGENT}-${ID}.lock"
fi

# Tools no pipeline run may use. Before each run started in its own empty folder
# (see RUNDIR below), runs started in this repo and inherited these as deny rules
# from its .claude/settings.local.json. That file is personal and untracked, and
# the installed copy of this script runs from ~/.claude-workbench/bin, where no
# repo is in reach. So the list lives here, in the one file that is installed,
# and bin/test-dispatch-agent.sh pins every name. A bare tool name as a deny rule
# removes the tool from the run.
DENIED_TOOLS=(
  Workflow Artifact Monitor PushNotification RemoteTrigger SendMessage
  DesignSync ReportFindings
  CronCreate CronDelete CronList ScheduleWakeup
  TaskCreate TaskGet TaskList TaskOutput TaskStop TaskUpdate
  EnterWorktree ExitWorktree
  ListMcpResourcesTool ReadMcpResourceTool ReadMcpResourceDirTool
  NotebookEdit
  mcp__workbench-board
)
for tool in check_setup check_chores setup_board list_boards propose_settings open_settings_pr open_chores_pr; do
  DENIED_TOOLS+=("mcp__plugin_workbench-dev-team_workbench-board__$tool")
done

# MCP servers whose calls no pipeline run sends to the auto-mode classifier: the
# two every agent's frontmatter names. Under the old bypass mode no MCP call was
# ever judged, and the classifier's default rules name board writes and review
# approvals, which are these agents' whole job. An allow rule is matched before
# the classifier, and auto mode keeps an MCP allow rule where it drops a broad
# Bash or Agent one. A server's tools take a glob only after a literal
# mcp__<server>__ prefix, so each server is named here.
ALLOWED_TOOLS=('mcp__plugin_workbench-dev-team_workbench-board__*' 'mcp__plugin_workbench-core_memory__*')

if [ -n "$EXTERNAL" ]; then
  DENIED_TOOLS+=(mcp__plugin_workbench-dev-team_workbench-board mcp__the-index)
  ALLOWED_TOOLS=('mcp__plugin_workbench-core_memory__*')
fi

# --disallowedTools and --allowedTools take variadic lists. Each goes in as one
# comma-joined value, and an option always follows it, so neither can swallow
# the prompt.
plugin_root() {
  local here recorded root
  here=$(CDPATH='' cd "$(dirname "$0")" && pwd -P) || { printf 'the folder of %s could not be read' "$0"; return 1; }
  if [ -e "$here/plugin-root" ] || [ -L "$here/plugin-root" ]; then
    recorded=$(cat "$here/plugin-root" 2>/dev/null)
    case "$recorded" in
      /*) ;;
      *) printf 'the plugin root recorded in %s is not an absolute path. Run /workbench-dev-team:setup again' "$here/plugin-root"; return 1 ;;
    esac
    root=$(CDPATH='' cd "$recorded" 2>/dev/null && pwd -P) \
      || { printf 'the recorded plugin root %s is missing. Run /workbench-dev-team:setup again' "$recorded"; return 1; }
    [ -f "$root/.claude-plugin/plugin.json" ] \
      || { printf 'the recorded plugin root %s holds no .claude-plugin/plugin.json. Run /workbench-dev-team:setup again' "$root"; return 1; }
  else
    root=$(CDPATH='' cd "$here/.." && pwd -P)
    [ -f "$root/.claude-plugin/plugin.json" ] \
      || { printf '%s holds no .claude-plugin/plugin.json and no plugin root is recorded in %s/plugin-root' "$root" "$here"; return 1; }
  fi
  printf '%s' "$root"
}

if ! PLUGIN_ROOT=$(plugin_root); then
  echo "$(basename "$0"): $PLUGIN_ROOT; nothing dispatched" >&2
  exit 1
fi

set -- --plugin-dir "$PLUGIN_ROOT" --agent "workbench-dev-team:${MODE_TYPE}" \
  --disallowedTools "$(IFS=,; printf '%s' "${DENIED_TOOLS[*]}")" \
  --allowedTools "$(IFS=,; printf '%s' "${ALLOWED_TOOLS[*]}")"
[ -n "$MODEL" ]    && set -- "$@" --model "$MODEL"
[ -n "$EFFORT" ]   && set -- "$@" --effort "$EFFORT"
[ -n "$FALLBACK" ] && set -- "$@" --fallback-model "$FALLBACK"
[ -n "$BUDGET" ]   && set -- "$@" --max-budget-usd "$BUDGET"
# The permission mode is named, never left to the default: one -p run was seen
# starting in auto mode with no flag, where the docs say default. Auto mode lets
# the classifier judge what no rule decides, and `--permission-prompts none`
# denies anything that would still prompt, since nobody is at the keyboard.
# This replaced --dangerously-skip-permissions, which the classifier's own
# default rules name as an unsafe way to start an agent loop. stream-json, which
# needs --verbose, is the one output that reports every refusal, sub-agents'
# included. The renderer below turns it back into a plain-text log.
set -- "$@" --permission-mode auto --permission-prompts none \
  --output-format stream-json --verbose "$PROMPT"

# Mark the child as the autonomous pipeline. `hooks/scripts/pipeline-scope.sh`
# (PermissionRequest) reads the flag, and answers a prompt for one plain
# `git -C <dir>`, rm, or rmdir line with "allow" when every path is absolute and
# stays inside the roots: all
# of $TMPDIR, so another run's clone is in scope too, and the scratch roots.
# Nobody is at the keyboard, and `--permission-prompts none` denies every prompt
# the hook does not allow. The approval chain here is board dispatch,
# Holmes review, and the human's own PR merge.
#
# The dispatcher sets it, never the agent. It reaches exactly the process this
# script spawns and its children, so an interactive session on the same machine
# is untouched — the property the old host-wide /tmp/watson.lock could not offer.
export WORKBENCH_DEV_TEAM_PIPELINE=1
export CLAUDE_PLUGIN_ROOT="$PLUGIN_ROOT"

RESULT=
if [ -n "$EXTERNAL" ]; then
  case "$LOG" in /*) RESULT="${LOG%.log}.result.json" ;; *) RESULT="$PWD/${LOG%.log}.result.json" ;; esac
  export WORKBENCH_DEV_TEAM_EXTERNAL=1 WORKBENCH_DEV_TEAM_RESULT="$RESULT" WORKBENCH_DEV_TEAM_EXTERNAL_TARGET="$TARGET"
else
  unset WORKBENCH_DEV_TEAM_EXTERNAL WORKBENCH_DEV_TEAM_RESULT WORKBENCH_DEV_TEAM_EXTERNAL_TARGET
fi

write_result() {
  local tmp
  tmp=$(mktemp "$RESULT.XXXXXX" 2>/dev/null) || return 1
  if jq -n --arg state "$1" --arg error "${2:-}" \
      '{state: $state, prUrl: null, review: null, error: (if $error == "" then null else $error end)}' > "$tmp" \
    && mv -f "$tmp" "$RESULT"; then
    return 0
  fi
  rm -f -- "$tmp"
  return 1
}

finish_result() {
  [ -n "$RESULT" ] || return 0
  jq -e '(.state == "draft_pr" and (.prUrl | type) == "string")
      or (.state == "review_drafted" and (.review.event | IN("APPROVE", "REQUEST_CHANGES")) and (.review.body | type) == "string")
      or (.state == "needs_mike" and (.error | type) == "string")
      or .state == "failed"' "$RESULT" >/dev/null 2>&1 && return 0
  if [ "$(jq -r '.state // empty' "$RESULT" 2>/dev/null)" = running ]; then
    write_result failed "the run ended before it wrote a final state. Its log is ${RESULT%.result.json}.log"
  else
    write_result failed "the run ended with the result file holding no final state. Its log is ${RESULT%.result.json}.log"
  fi
}

if [ "${DISPATCH_DRY_RUN:-0}" = 1 ]; then
  printf 'claude -p'; printf ' %s' "$@"; printf '\n'
  printf 'log=%s\n' "$LOG"
  printf 'lock=%s\n' "${LOCK:-none}"
  printf 'runroot=%s\n' "$RUNROOT"
  # Read back the exported variable rather than restating the literal, so the
  # dry run cannot claim a carve-out the real invocation does not set.
  printf 'pipeline=%s\n' "${WORKBENCH_DEV_TEAM_PIPELINE:-unset}"
  printf 'plugin_root=%s\n' "${CLAUDE_PLUGIN_ROOT:-unset}"
  [ -z "$EXTERNAL" ] || printf 'external=%s\nresult=%s\ntarget=%s\n' "${WORKBENCH_DEV_TEAM_EXTERNAL:-unset}" "$WORKBENCH_DEV_TEAM_RESULT" "$WORKBENCH_DEV_TEAM_EXTERNAL_TARGET"
  exit 0
fi

# The run starts in a fresh, empty folder, never in the caller's cwd. A caller
# can sit in a repository, and a child started there would take that
# repository as its project folder. workbench-core's
# destructive-scope guard treats the project folder as in scope, so a pipeline
# `git reset --hard` or `rm -rf` there would run unprompted. The cost, accepted:
# the run loads no project CLAUDE.md and no project settings. The deny rules it
# used to take from there are passed as DENIED_TOOLS above. User-level settings
# still apply. CLAUDE_PROJECT_DIR is unset, so the child can only take its
# project folder from the new cwd.
#
# The folder is made in a scratch root, ~/Developer/scratchpad, because Mike's
# rule is that scratch lives in one and whoever makes it deletes it. A bare
# mktemp -d in $TMPDIR, as this used to be, was never deleted. A folder inside a
# git repository would make that repository the run's project, so one is
# refused. No clean folder, no run: falling back to the caller's cwd is the case
# this exists to prevent.
RUNDIR=
mkdir -p "$RUNROOT" 2>/dev/null && RUNDIR=$(mktemp -d "$RUNROOT/dispatch-$AGENT.XXXXXX" 2>/dev/null)
if [ -z "$RUNDIR" ] || [ ! -d "$RUNDIR" ]; then
  echo "$(basename "$0"): could not create a run folder under $RUNROOT; nothing dispatched" >&2
  exit 1
fi
if git -C "$RUNDIR" rev-parse --git-dir >/dev/null 2>&1; then
  rmdir "$RUNDIR"
  echo "$(basename "$0"): run folder $RUNDIR is inside a git repository; nothing dispatched" >&2
  exit 1
fi
unset CLAUDE_PROJECT_DIR

mkdir -p "$LOGDIR"

if [ -n "$RESULT" ] && ! write_result running; then
  rmdir "$RUNDIR"
  echo "$(basename "$0"): could not write the result file $RESULT; nothing dispatched" >&2
  exit 1
fi

CLAUDE_CODE_OAUTH_TOKEN=$(security find-generic-password -s "claude-code" -a "oauth-token" -w 2>/dev/null || true)
export CLAUDE_CODE_OAUTH_TOKEN

# Turns the run's stream-json into the plain-text log the breaker and a human
# read. Each refused tool call becomes one line, as it happens:
#   Permission denied: <tool>[ in a sub-agent] <input> -- <reason>
# The input is cut to 300 characters, and a file tool's content, old_string,
# new_string, and edits are left out, so a refused write never copies its
# content into the log. Three sources, because none of them sees every refusal: the permission_denied
# event (rules, unanswered prompts, the classifier, in sub-agents too), a
# tool result that starts "PreToolUse:" (a hook's deny, which that event
# skips), and the result's permission_denials list for anything else in the
# main thread. A call already printed is not printed twice. Then the final
# result prints as text mode prints it, so the log ends as it always has. A line
# that is not JSON passes through unchanged.
RENDER='
def clip: tostring | gsub("[\r\n]+"; " ") | if length > 300 then .[0:300] + "..." else . end;
def brief: if type == "object" then del(.content, .old_string, .new_string, .edits) else . end | tojson | clip;
def denied($tool; $sub; $input; $why):
  "Permission denied: \($tool // "tool")\(if $sub then " in a sub-agent" else "" end) \($input // "(input not seen)") -- \($why // "no reason given" | clip)";
def result_text:
  if .subtype == "success" then .result // ""
  elif .subtype == "error_during_execution" then "Execution error"
  elif .subtype == "error_max_turns" then "Error: Reached max turns"
  elif .subtype == "error_max_budget_usd" then "Error: Exceeded USD budget"
  else "Error: " + ((.errors // [])[0] // .subtype // "unknown result" | tostring) end;
foreach (inputs, null) as $line ({calls: {}, seen: {}, ended: false};
  .out = []
  | if $line == null then
      if .ended then . else .out = ["Error: No messages returned from query"] end
    else
      ($line | try fromjson catch null) as $m
      | if ($m | type) != "object" then .out = [$line]
        elif $m.type == "assistant" then
          reduce ($m.message.content[]? | objects | select(.type == "tool_use" and (.id | type) == "string")) as $c
            (.; .calls[$c.id] = {name: $c.name, input: ($c.input | brief)})
        elif $m.type == "system" and $m.subtype == "permission_denied" then
          .calls[$m.tool_use_id // ""] as $c
          | (if $m.tool_use_id then .seen[$m.tool_use_id] = true else . end)
          | .out = [denied($m.tool_name; $m.agent_id; $c.input; $m.message // $m.decision_reason)]
        elif $m.type == "user" then
          .calls as $calls
          | [ $m.message.content[]? | objects | select(.type == "tool_result" and .is_error == true)
              | {id: .tool_use_id, text: (.content | if type == "array" then map(.text? // "") | join(" ") else tostring end)}
              | select(.text | startswith("PreToolUse:")) ] as $blocked
          | reduce ($blocked[] | .id | strings) as $id (.; .seen[$id] = true)
          | .out = [$blocked[] | $calls[.id // ""] as $c | denied($c.name; $m.parent_tool_use_id; $c.input; .text)]
        elif $m.type == "result" then
          .seen as $seen
          | .ended = true
          | .out = [($m.permission_denials // [])[] | select(.tool_use_id == null or ($seen[.tool_use_id] | not))
                    | denied(.tool_name; null; (.tool_input | brief); "refused")]
                   + [$m | result_text]
        else . end
    end;
  .out[])'

DIGEST_LINE=
DIGEST_WARNING=
if [ "$AGENT" = holmes ]; then
  DIGEST_LINE=$(compact_digest) || DIGEST_WARNING=$DIGEST_LINE
fi

# The redirect opens in this script's cwd, so a relative LOGDIR still resolves
# where the pre-flight reads it. The wrapper subshell owns the run folder: its
# EXIT trap deletes it when the agent exits, on success or failure. A TERM ends
# the wrapper through that trap too, and a HUP is ignored, as nohup ignores it
# for the agent. $! is the wrapper's PID, which lives until the agent has exited
# and its folder is gone, so the lock holds for the whole run.
(
  trap '' HUP
  trap 'finish_result; rm -rf -- "$RUNDIR"' EXIT
  trap 'exit 143' TERM
  cd "$RUNDIR" || exit 1
  nohup claude -p "$@" | jq -nrR --unbuffered "$RENDER"
  [ -z "$DIGEST_WARNING" ] || printf '%s\n' "$DIGEST_WARNING"
) > "$LOG" 2>&1 &
DISPATCHED=$!
[ -n "$LOCK" ] && printf '%s' "$DISPATCHED" > "$LOCK"
disown 2>/dev/null || true

# One reprieve per human touch: the marker goes once the fresh run is spawned. If
# that run wedges too, the breaker escalates from scratch and writes a new one.
[ "$REPRIEVE" = 1 ] && rm -f "$MARKER"
[ -z "$WATCH" ] || printf '%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$WATCH_PR" "$WATCH_REASONS" >> "$WATCH_FILE"

if [ -n "$RESULT" ]; then
  printf 'dispatched %s pid=%s log=%s result=%s\n' "$AGENT" "$DISPATCHED" "$LOG" "$RESULT"
else
  printf 'dispatched %s pid=%s log=%s\n' "$AGENT" "$DISPATCHED" "$LOG"
fi
[ -z "$DIGEST_LINE" ] || printf '%s\n' "$DIGEST_LINE"
