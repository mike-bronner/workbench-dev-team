#!/bin/bash
# Guards Holmes's Local mode. Run directly: ./lint-holmes-local-mode.sh
#
# A LINTER, not a test: every check below is a grep over English prose and
# Markdown structure in the shipped files. It executes none of the plugin's
# shell logic, so the `lint-` prefix keeps it out of the suite's test loop and
# out of what the suite claims to guarantee about behaviour.
#
# Holmes used to take `Item ID: <n>` and nothing else, so work Watson handed
# back from Direct mode — an uncommitted working tree — had no review path at
# all. Local mode closes that loop, and it is held together by prose in four
# files at once: the mode detection and the limits in agents/holmes.md, the
# replaced steps in the reference, the sub-agent prompt skeletons in
# review-phases.md that the reference rewrites by quoting them, and the routing
# in the orchestrate skill that an orchestrating session reads before it picks an
# agent. A rule dropped from any one of them breaks the mode while the other
# three still describe it, so all four are checked here rather than in four
# linters that each stay green.
#
# A fifth file joins them without being checked for prose: the review guard at
# hooks/mods/review-guard.ts enforces the no-write limit at the harness level.
# It is the answer to a lens sub-agent that ran `chmod` against the human's tree
# with the prohibition sitting verbatim in its own prompt. This linter runs the
# guard's own classifier (tests/review-classify.mjs, which needs node) rather
# than re-describing what it refuses, so the prose and the enforcement cannot
# drift apart. The guard's own behaviour is tested in tests/guards.test.ts and
# tests/differential.mjs, which are tests and say so.
#
# What is pinned, and why each one:
#   1. Local mode is the DEFAULT and ambiguous prose resolves to it. The cheap
#      error is a throwaway report; the expensive one posts an App-signed verdict
#      onto somebody else's PR. A flip here is silent otherwise.
#   3. The rubric is the brief's Acceptance list, and is never amended.
#   5. No destructive command inside any fenced block in the reference, and the
#      prohibition reaches every sub-agent Local mode dispatches. What counts
#      as destructive is not decided here: the fenced blocks are fed to the
#      shipped guard's own classifier, so the documentation is held to the rule
#      the harness enforces rather than to a second copy of it that can drift.
#   5c. The fallback path has a local replacement. `§4-fallback` in
#      review-phases.md is the one path no substitution row reaches, and its own
#      prose sends a local reviewer to a checkout and to acceptance criteria
#      that do not exist. Unlike a missed skeleton row — a harmless no-op that
#      leaves a correct prompt standing — a missed fallback leaves a wrong
#      instruction standing.
#   5b. Every prompt skeleton in review-phases.md words its evidence-room line
#      identically, so the reference's one substitution row reaches all of them.
#      A skeleton worded its own way is one the substitution misses, and that
#      sub-agent reads the live tree under a clone path Local mode never makes.
#   6. The local vault note never touches the top-lessons digest, and its path is
#      keyed on something a local review can supply rather than a PR number.

set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
HOLMES="$DIR/holmes.md"
LOCAL="$ROOT/references/holmes/local-review.md"
PHASES="$ROOT/references/holmes/review-phases.md"
ORCH=("$ROOT/skills/orchestrate/SKILL.md" "$ROOT/skills/orchestrate-github/SKILL.md" "$ROOT/skills/orchestrate-modes/SKILL.md")
GUARD="$ROOT/hooks/mods/review-guard.ts"
CLASSIFY="$ROOT/tests/review-classify.mjs"
OLD_BOARD='mcp__the-index__'
. "$DIR/tools-line.sh"
PASS=0
FAIL=0

# The one evidence-room line every prompt skeleton carries, written once here.
# The reference substitutes it for the human's workdir by matching this literal
# text, so the check below holds the skeletons and the substitution row to the
# same string rather than to two hand-kept copies of it.
EVIDENCE='Checkout (already prepared, do not re-clone): <checkout path>'

report() {
  local label="$1"; shift
  if [ "$#" -eq 0 ]; then
    PASS=$((PASS + 1)); echo "  ✅ $label"
  else
    FAIL=$((FAIL + 1)); echo "  ❌ $label"; for m in "$@"; do echo "       • $m"; done
  fi
}

for f in "$HOLMES" "$LOCAL" "$PHASES" "${ORCH[@]}" "$GUARD" "$CLASSIFY"; do
  [ -f "$f" ] || { echo "  ❌ missing file: $f"; exit 1; }
done

# Sections are joined into one string before grepping. Prose in these files wraps
# at 80 columns, so a line-scoped grep for a phrase reddens on the wrap and
# teaches the next author to fight the formatter instead of keeping the rule.
section() { awk -v h="$1" '$0 ~ h {f=1; next} f && /^## /{exit} f' "$2" | tr '\n' ' '; }

mode="$(section '^## Mode detection' "$HOLMES")"
detect=()
[ -n "$mode" ] || detect+=("no '## Mode detection' section in holmes.md")
printf '%s' "$mode" | grep -Fq '**Local mode is the default.**' \
  || detect+=("mode detection no longer declares Local mode the default")
printf '%s' "$mode" | grep -Fq 'Ambiguous prose resolves to Local mode' \
  || detect+=("ambiguous prose is no longer resolved to Local mode")
printf '%s' "$mode" | grep -Fq 'Item ID: <owner/repo#n>' \
  || detect+=("the 'Item ID: <owner/repo#n>' token that enters Board mode is not named")
printf '%s' "$mode" | grep -Eq 'Ambiguous prose resolves to (The )?Board mode|Default to Board mode' \
  && detect+=("the direction is inverted: ambiguous prose resolves to the board")
report "detection — Local mode is the default, Board mode needs the token" ${detect[@]+"${detect[@]}"}

# ── 2. The three limits, stated where a local run reads them ──────────────────
localsec="$(section '^## Local mode' "$HOLMES")"
limits=()
[ -n "$localsec" ] || limits+=("no '## Local mode' section in holmes.md")
printf '%s' "$localsec" | grep -Fq '**No board call of any kind**' \
  || limits+=("the no-board-call limit is gone: a guessed key writes to a live board item")
for prefix in "$OLD_BOARD" 'mcp__plugin_workbench-dev-team_workbench-board__'; do
  printf '%s' "$localsec" | grep -Fq "\`$prefix\` tool" \
    || limits+=("the no-board-call limit does not name the $prefix prefix")
done
printf '%s' "$localsec" | grep -Fq 'No GitHub write of any kind' \
  || limits+=("the no-GitHub-write limit is gone: nothing posts under the human's identity unasked")
# The no-write limit is pinned as the CLASS it now states, never as one verb.
# A roster of spellings is what let `git restore` — the modern replacement for
# `git checkout --`, and the single most destructive command available here —
# sit unnamed in all five places that enumerated the others, and a file-mode
# change go unnamed in every one of them while being what the first real breach
# actually used. Two clauses carry the class, and both are pinned: git is
# read-only with every other verb refused, and nothing changes a file's content,
# location, existence, or metadata.
printf '%s' "$localsec" | grep -Fq '**Git is read-only here**' \
  || limits+=("the no-write limit no longer states git as read-only, so it is a roster again")
printf '%s' "$localsec" | grep -Fq '**every other git verb is refused**' \
  || limits+=("the git rule no longer refuses every verb outside the read-only set")
printf '%s' "$localsec" | grep -Fq "content, location, existence, or metadata" \
  || limits+=("the no-write limit no longer covers file metadata, which is what the first breach changed")
printf '%s' "$localsec" | grep -Fq 'restore' \
  || limits+=("the most destructive command available locally, git restore, is not named")
printf '%s' "$localsec" | grep -Fq 'references/holmes/local-review.md' \
  || limits+=("the Local-mode section no longer routes to its reference")
# The harness-level backstop, named where a local run reads its limits. Prose
# alone was measured failing on this mode's first exercise.
printf '%s' "$localsec" | grep -Fq 'hooks/mods/review-guard.ts' \
  || limits+=("the Local-mode section no longer names the hook that enforces the no-write limit")
report "limits — no board call, no GitHub write, no write to the tree" ${limits[@]+"${limits[@]}"}

# ── 3. The rubric is the brief, and Holmes never amends it ────────────────────
# Same line he never crosses on acceptance criteria. Without it the agent that
# cannot make the tree pass rewrites the target instead of reporting the dispute.
# The declaring sentence, not merely the token pair — the pair also appears in
# the section's list of what the reference carries, which would hold this green
# with the rule itself deleted.
rubric=()
printf '%s' "$localsec" | grep -Fq '**The rubric is the brief.**' \
  || rubric+=("holmes.md no longer declares the brief to be the local rubric")
printf '%s' "$localsec" | grep -Fq 'Its `Acceptance:` list is the local acceptance' \
  || rubric+=("holmes.md no longer names the brief's Acceptance list as the local rubric")
# Each clause is pinned where it is DECLARED. A bare 'never amend' grep is
# satisfied by the section's own pointer list and by the substitution table, both
# of which restate the rule — so it survives the rule being struck from the two
# sentences that impose it.
printf '%s' "$localsec" | grep -Fq '**you never amend them**' \
  || rubric+=("holmes.md no longer forbids amending the local rubric")
grep -Fq '## §L4a — the rubric is the brief, and you never amend it' "$LOCAL" \
  || rubric+=("the reference's §L4a no longer forbids amending the local rubric")
grep -Fq 'Never paraphrase the criteria, never widen them' "$LOCAL" \
  || rubric+=("the reference no longer blocks the quiet narrowing that makes a failing tree pass")
grep -Fq 'Paste the list **verbatim**' "$LOCAL" \
  || rubric+=("the rubric is no longer pasted verbatim into the lens prompts")
report "rubric — the brief's Acceptance list, never amended" ${rubric[@]+"${rubric[@]}"}

# ── 4. Every board-coupled step has a stated local answer ─────────────────────
# "Documented end to end" is the requirement. A reference that silently drops one
# step leaves the agent to invent an answer for it at review time.
steps=()
for step in \
  '§1 fetch the item' '§2 find the PR' '§2.5 decision request' '§3 strike count' \
  '§4a read the issue and AC' '§4b check out the PR' '§4c CI status' \
  '§5 verdict' '§5.5 learnings'; do
  grep -Fq "$step" "$LOCAL" || steps+=("no local answer stated for Board-mode $step")
done
for anchor in '§L3' '§L4a' '§L4b' '§L4c' '§L4-fallback' '§L5' '§L5.5' '§L6'; do
  grep -Fq "## $anchor" "$LOCAL" || steps+=("the reference has no $anchor section")
done
grep -Fq '**A review pass runs the covering tests, and leaves the full suite to §L6.**' "$LOCAL" \
  || steps+=("the reference no longer keeps the full suite out of a review pass, so every review round runs it")
printf '%s' "$localsec" | grep -Fq '`Final suite run:`' \
  || steps+=("holmes.md no longer names the Final suite run: brief, so the one full-suite run has no dispatch")
grep -Fq 'review-phases.md' "$LOCAL" \
  || steps+=("the reference never hands off to review-phases.md, so Phases B-D are unreachable")
report "steps — every board-coupled step has a local replacement" ${steps[@]+"${steps[@]}"}

# ── 5. No destructive command inside any fenced block in the reference ────────
# EVERY fence, not just ```bash ones. The reference's sub-agent prompt, its
# verdict body, and its vault-write call are all untagged fences, and a `rm -rf`
# pasted into one of those deletes the human's tree exactly as fast as one in a
# bash fence. A check that stays green while the hazard is present is worse than
# no check: it tells the next author the danger was considered and handled.
#
# WHAT COUNTS AS DESTRUCTIVE IS NOT DECIDED HERE. The blocks are fed to the
# shipped guard's own classifier (tests/review-classify.mjs), the same code that
# refuses these commands at the harness level. A second copy of the rule living
# in this file is exactly how the old one rotted: it listed stash, checkout,
# reset, clean, commit, and push, and so it never saw `git restore` — the modern
# spelling of the most destructive thing available here — or a `chmod`, which is
# what the mode's first real breach used. The guard states the rule by
# inversion: git's reading verbs are enumerated and every other verb is refused,
# so a verb git ships next year is caught on the day it ships.
#
# What keeps that from reddening on the prohibition itself: the classifier
# reads each line as shell, so a verb counts only in COMMAND POSITION — the
# start of a line or of a shell statement.
# Prose that merely names the verbs names them mid-sentence ("every other git
# verb is forbidden. That includes restore, stash..."), which is never a command
# position, so the warning text stays legal and nobody is taught to delete it to
# get green.
fenced="$(awk '/^```/{f=!f; next} f' "$LOCAL")"
destructive=()
if ! classified="$(printf '%s\n' "$fenced" | node "$CLASSIFY" 2>&1)"; then
  while IFS= read -r line; do
    [ -n "$line" ] && destructive+=("a fenced block runs: $line")
  done <<< "$classified"
fi
# And the prohibition itself reaches the sub-agents, which read the same live
# tree and are the half the parent's own posture does not cover. Naming the
# panel roles is the point: Local mode always takes Phase C's panel track, so
# the attacker, the defender, and the auditor are the only verifiers it ever
# dispatches — a prohibition addressed to "lenses and verifiers" left all three
# of them out, because none of their skeletons calls itself a verifier.
#
# Scoped to §L4, where the prohibition is stated, never the whole file: §L3
# names the same three roles when it explains which Phase C track a local review
# takes, and a file-wide grep would hold this green with the prohibition itself
# addressed to nobody.
subagents="$(section '^## §L4 —' "$LOCAL")"
printf '%s' "$subagents" | grep -Fq 'every other git verb is forbidden' \
  || destructive+=("the sub-agent prompt no longer forbids mutating the human's tree")
printf '%s' "$subagents" | grep -Fq 'content, location, existence, or metadata' \
  || destructive+=("the sub-agent prompt no longer forbids a file-metadata change, which is what the first breach used")
# The skeptic is in the loop even though §L3 puts every local review on the
# panel track and so never dispatches one. The line is addressed to whoever a
# track reaches, and a role left out of the address is a sub-agent reading the
# human's tree with no prohibition in its prompt — which is the whole failure.
for role in attacker defender auditor skeptic; do
  printf '%s' "$subagents" | grep -Fq "$role" \
    || destructive+=("the no-write line is not addressed to the $role, a verifier a Local-mode track can reach")
done
report "safety — no fenced block mutates the working tree" ${destructive[@]+"${destructive[@]}"}

# ── 5b. One evidence-room wording, so one substitution row reaches every role ──
# The reference rewrites the skeletons by quoting them literally. When the five
# skeletons word that line five ways, the row reaches only the one it was quoted
# from and the rest keep a scratch-clone path Local mode never creates.
phases=()
total="$(grep -c '^Checkout (' "$PHASES")"
same="$(grep -cFx "$EVIDENCE" "$PHASES")"
[ "$total" -gt 0 ] \
  || phases+=("no prompt skeleton in review-phases.md states a checkout line at all")
[ "$total" = "$same" ] \
  || phases+=("$((total - same)) of $total skeleton checkout lines are worded differently — the substitution row reaches only the ones that match it")
grep -Fq "\`$EVIDENCE\`" "$LOCAL" \
  || phases+=("the reference's substitution row no longer quotes the skeletons' checkout line verbatim")
# Same failure, other half: the lens reading discipline used to say a bare
# `gh pr diff`, which no substitution row covers, so a local lens was told to
# read a pull request it has not got.
grep -n 'gh pr diff' "$PHASES" | grep -vq '<PR_NUM>' \
  && phases+=("review-phases.md says a bare 'gh pr diff' somewhere — no substitution row covers that form")
report "skeletons — one evidence-room wording, reachable by one substitution" ${phases[@]+"${phases[@]}"}

# ── 5c. The fallback path has a local replacement, not a substitution ─────────
# §4-fallback is the one path in review-phases.md that NO substitution row
# reaches: it words neither the evidence room nor the rubric the way the prompt
# skeletons do, so its own prose stands — and its own prose sends the reviewer
# to a checkout and judges against acceptance criteria, neither of which a local
# review has. It is reachable whenever `fanout` is false or a dispatch errors,
# so it is a live path.
#
# This is deliberately NOT the same complaint as 5b, which an adversarial
# verifier refuted and was right to: on the phase skeletons an unmatched
# substitution is a harmless no-op that leaves a correct prompt standing. Here
# it leaves a wrong instruction standing.
fallback=()
grep -Fq '## §L4-fallback' "$LOCAL" \
  || fallback+=("the reference has no §L4-fallback, so the inline path keeps review-phases.md's wording")
fb="$(section '^## §L4-fallback' "$LOCAL")"
printf '%s' "$fb" | grep -Fq '`Workdir:`' \
  || fallback+=("§L4-fallback does not send the inline reviewer to the workdir — review-phases.md sends it to a checkout")
printf '%s' "$fb" | grep -Fq '`Acceptance:` list' \
  || fallback+=("§L4-fallback does not name the brief as the inline reviewer's rubric — review-phases.md names the AC")
printf '%s' "$subagents" | grep -Fq 'replaced, not substituted' \
  || fallback+=("§L4 no longer records that the fallback is replaced rather than substituted")
report "fallback — the inline path carries instructions a local review can follow" ${fallback[@]+"${fallback[@]}"}

# ── 6. The vault note: own key, and the shared digest left alone ──────────────
# The digest ranks rejection categories by frequency to derive prevention rules,
# and local reviews are a different population whose counts would skew it.
note="$(section '^## §L5.5' "$LOCAL")"
vault=()
[ -n "$note" ] || vault+=("no '## §L5.5' learnings section in the reference")
printf '%s' "$note" | grep -Fq 'Do not read, increment, or write `dev-team/top-lessons.md`' \
  || vault+=("the reference no longer forbids touching the top-lessons digest")
# The write target, not every mention: the note's own body cites the digest by
# name to record that it is not counted there, and that sentence must stay legal.
printf '%s\n' "$fenced" | grep -Fq 'path: "dev-team/top-lessons.md"' \
  && vault+=("a write block targets the top-lessons digest from a local review")
printf '%s\n' "$fenced" | grep -Fq 'pr<pr_num>' \
  && vault+=("the local note path is still keyed on a PR number, which a local review has not got")
printf '%s\n' "$fenced" | grep -Fq -- '-local-<yyyy-mm-dd>-<hhmmss>-<token>.md' \
  || vault+=("the local note path no longer uses a key a local review can supply")
printf '%s\n' "$fenced" | grep -Fq '"local-review"' \
  || vault+=("the local-review tag is gone, so the two populations stop being separable")
report "vault — a local note with its own key, the digest untouched" ${vault[@]+"${vault[@]}"}

# Local mode was added beside the pipeline, never on top of it. The board has no
# other review path, so a regression here breaks every scheduled tick.
board=()
grep -Fq '## The Board-mode workflow' "$HOLMES" \
  || board+=("the Board-mode workflow heading is gone from holmes.md")
for tool in get_item submit_review move_item; do
  call="mcp__plugin_workbench-dev-team_workbench-board__$tool("
  grep -Fq "$call" "$HOLMES" || board+=("the board path no longer calls $call")
done
for step in '### 1. Fetch the item' '### 3. Compute the strike count' \
            '### 5. Submit your verdict' '### 5.5. Record review learnings'; do
  grep -Fq "$step" "$HOLMES" || board+=("the board workflow lost '$step'")
done
report "board — the board review path is unchanged and complete" ${board[@]+"${board[@]}"}

cap=()
l3="$(awk '/^## §L3/{f=1;next} f && /^## /{exit} f' "$LOCAL" | tr '\n' ' ')"
printf '%s' "$l3" | grep -Fq 'The 10-verification cap does not apply' \
  || cap+=("§L3 no longer lifts the 10-verification cap in Local mode")
grep -Fq 'Cap: 10 verifications per review, in priority order, in Board mode only.' "$PHASES" \
  || cap+=("Phase C no longer caps Board mode at 10 verifications, or no longer scopes the cap to it")
report "cap — Phase C's verification cap binds Board mode, never Local mode" ${cap[@]+"${cap[@]}"}

# ── 7c. Each composed mode file carries its own mode, and only it ─────────────
modes=()
LOCAL_MODE="$DIR/holmes-local.md"
BOARD_MODE="$DIR/holmes-board.md"
for f in "$LOCAL_MODE" "$BOARD_MODE"; do
  [ -f "$f" ] || modes+=("missing mode file: $(basename "$f")")
done
if [ -f "$LOCAL_MODE" ] && [ -f "$BOARD_MODE" ]; then
  local_mode_sec="$(section '^## Local mode' "$LOCAL_MODE" | tr '\n' ' ')"
  for line in 'Code holds the three limits of the mode' 'references/holmes/local-review.md` first, before any other action in this mode' '**The rubric is the brief.**'; do
    printf '%s' "$local_mode_sec" | grep -Fq "$line" \
      || modes+=("holmes-local.md's Local-mode section lost: $line")
  done
  grep -Fq 'describe('"'"'a reviewer reaches GitHub through gh read verbs only' "$ROOT/tests/guards.test.ts" \
    || modes+=("tests/guards.test.ts no longer proves the review guard refuses a reviewer's gh writes, which holmes-local.md leaves to code")
  local_tools="$(tools_line "$(cat "$LOCAL_MODE")")"
  case "$(printf '%s\n' "$local_tools" | head -1)" in
    none) modes+=("holmes-local.md has no tools: list, or an empty or null one, so it inherits every tool, the board's included") ;;
    unreadable) modes+=("holmes-local.md's tools: value is not in the plain form this check reads. $TOOLS_LINE_HINT") ;;
  esac
  for prefix in "$OLD_BOARD" 'mcp__plugin_workbench-dev-team_workbench-board__'; do
    printf '%s\n' "$local_tools" | sed 1d | grep -Fq "$prefix" \
      && modes+=("holmes-local.md grants a $prefix tool, which Local mode never calls")
    printf '%s' "$local_mode_sec" | grep -Fq "\`$prefix\`" \
      || modes+=("holmes-local.md's limits do not name the $prefix prefix")
  done
  for step in '### 0. The config line' '##### 4a.5. Search `feedback/`' '#### 4d. Check conformance' '#### 4e. Defects and observations'; do
    grep -Fq "$step" "$LOCAL_MODE" || modes+=("holmes-local.md lost '$step', which local-review.md carries over")
  done
  grep -Fq '### 5. Submit your verdict' "$LOCAL_MODE" \
    && modes+=("holmes-local.md carries the board verdict, which Local mode replaces")
  for step in '## The Board-mode workflow' '### 1. Fetch the item' '### 3. Compute the strike count' \
              '### 5. Submit your verdict' '### 5.5. Record review learnings'; do
    grep -Fq "$step" "$BOARD_MODE" || modes+=("holmes-board.md lost '$step'")
  done
  grep -q '^## Local mode' "$BOARD_MODE" \
    && modes+=("holmes-board.md carries the Local-mode section")
fi
report "modes — holmes-local carries the limits, holmes-board the board path" ${modes[@]+"${modes[@]}"}

# ── 8. The orchestrate skill dispatches the mode it now describes ─────────────
# This is the file an orchestrating session reads before choosing an agent.
routing=()
grep -Fq '**Board mode only**' "${ORCH[@]}" \
  && routing+=("the team table still calls Holmes Board-mode only")
grep -Fq 'Lestrade and Holmes are coupled to The Index board' "${ORCH[@]}" \
  && routing+=("the skill still says Holmes is board-coupled")
grep -hF 'workbench-dev-team:holmes' "${ORCH[@]}" | grep -Fq 'Local mode' \
  || routing+=("the team table's Holmes row does not offer Local mode")
grep -Fq '**Holmes** Local mode' "${ORCH[@]}" \
  || routing+=("the routing table has no row sending local review work to Holmes")
report "routing — the orchestrate skill offers and routes Local mode" ${routing[@]+"${routing[@]}"}

range=()
printf '%s' "$localsec" | grep -Fq '**A committed range** — when `Workdir:` names one beside the path' \
  || range+=("holmes.md no longer names a committed range as a Local-mode target")
printf '%s' "$localsec" | grep -Fq '**Never unwind commits' \
  || range+=("holmes.md no longer forbids unwinding commits to fake an uncommitted tree")
grep -Fq '**A committed range** — when `Workdir:` names one beside the path' "$LOCAL" \
  || range+=("the reference no longer names a committed range as a Local-mode target")
l4b="$(section '^## §L4b' "$LOCAL")"
for cmd in 'git -C <workdir> diff <base>...HEAD' 'git -C <workdir> log --oneline <base>..HEAD' \
  'git -C <workdir> rev-parse --verify <base>' 'git -C <workdir> ls-remote <remote> refs/heads/<branch>' \
  'git -C <workdir> rev-parse HEAD' 'cd <workdir> && gh pr view <n> --json headRefOid --jq .headRefOid' \
  'git -C "<workdir>" config --get "branch.<head>.remote"' 'git -C "<workdir>" config --get "branch.<head>.merge"' \
  'git -C "<workdir>" ls-remote "<head-remote>" "<head-ref>"'; do
  printf '%s' "$l4b" | grep -Fq "$cmd" \
    || range+=("§L4b no longer establishes a committed range with '$cmd'")
done
printf '%s' "$l4b" | tr -s ' ' | grep -Fq '**When `Workdir:` names the PR number (`pr: <n>`), compare HEAD with the PR itself.**' \
  || range+=("§L4b no longer compares HEAD with the PR named by the pr: field")
grep -Fq 'range: origin/main...HEAD, pr: 15)' "$LOCAL" \
  || range+=("the reference's target text no longer shows the pr: field")
for f in "$HOLMES" "$DIR/holmes-local.md"; do
  grep -Fq 'range: origin/main...HEAD, pr: 15)' "$f" \
    || range+=("$(basename "$f") no longer shows the pr: field in the Workdir: form")
done
printf '%s' "$l4b" | grep -Fq 'refs/pull/<n>/head' \
  || range+=("§L4b no longer covers a fork PR whose merge ref is refs/pull/<n>/head")
for f in "$HOLMES" "$DIR/holmes-local.md"; do
  tr '\n' ' ' < "$f" | grep -Fq 'A committed-range review is the exception: on another branch the range is not the one the sender meant, so report that and stop.' \
    || range+=("$(basename "$f") no longer stops a range review on the wrong branch")
done
printf '%s' "$l4b" | grep -Fq '**They differ, or `ls-remote` fails or prints nothing:** stop.' \
  || range+=("§L4b no longer stops a range review on a stale base")
printf '%s' "$l4b" | grep -Fq 'If the base looks stale, say so' \
  && range+=("§L4b reviews a stale base with a note instead of stopping")
l4b_flat="$(printf '%s' "$l4b" | tr -s ' ')"
printf '%s' "$l4b_flat" | grep -Fq '**They differ:** stop. Report a stale head with both SHAs.' \
  || range+=("§L4b no longer stops a range review at a stale PR head")
for want in \
  'A brief that reviews a pull request always names `pr:`, so a `Workdir:` with no `pr:` is local work.' \
  'git -C <workdir> merge-base --is-ancestor <remote-tip> HEAD' \
  'git -C <workdir> log --oneline <remote-tip>..HEAD' \
  'On exit 0 from the first line, `HEAD` is the remote tip or ahead of it, and its `HEAD` is the head.' \
  'list the unpushed commits the second line prints in the verdict, or say that there are none.'; do
  printf '%s' "$l4b_flat" | grep -Fq -- "$want" \
    || range+=("§L4b's unpushed-commits skip lost: $want")
done
printf '%s' "$l4b_flat" | grep -Fq 'exit 0: HEAD is ahead' \
  && range+=("§L4b says exit 0 means HEAD is ahead again, but it also exits 0 when HEAD is the remote tip")
tr '\n' ' ' < "$LOCAL" | tr -s ' ' | grep -Fq 'A brief that reviews a pull request always names `pr:`, but a review of local work' \
  || range+=("§L5.5 no longer says a PR-range brief always names pr:")
grep -Fq 'Always name `pr: <n>`: a range with no `pr:` reads as unpushed local work.' "$ROOT/skills/orchestrate-github/SKILL.md" \
  || range+=("orchestrate-github no longer tells the session to always name pr: on a PR-range brief")
printf '%s' "$l4b_flat" | grep -Fq '**`ls-remote` or `gh pr view` fails or prints nothing,** or the branch has a configured remote and no merge ref, or a merge ref and no remote: stop.' \
  || range+=("§L4b no longer stops when the PR head cannot be looked up, or the branch is half-configured")
printf '%s' "$l4b_flat" | grep -Fq 'When `Workdir:` names no `pr:`, and both `config` reads print nothing, the branch has no configured remote and no merge ref. It exists only in the workdir, so its `HEAD` is the head.' \
  || range+=("§L4b no longer takes a never-pushed branch, with no pr: and neither config read, as its own head")
printf '%s' "$l4b_flat" | grep -Fq 'Ask the sender to name the PR number in `Workdir:` as `pr: <n>`, which needs no tracking' \
  || range+=("§L4b's lookup stop no longer gives a remedy that changes the outcome")
printf '%s' "$l4b_flat" | grep -Fq 'ask the sender to update `<base>` and dispatch again' \
  || range+=("§L4b's stale-base stop has lost its remedy")
printf '%s' "$l4b_flat" | grep -Fq 'Ask the sender to bring the local branch to the PR'"'"'s current head' \
  || range+=("§L4b's stale-head stop has lost its remedy")
printf '%s' "$l4b_flat" | grep -Fq 'ask the sender to restore `gh` access to the repository instead' \
  || range+=("§L4b's failed gh pr view stop has lost its remedy")
printf '%s' "$l4b_flat" | grep -Eiq 'prints nothing,?\*\*[^.]*(\. )?[^.]*Go on|as for a PR from a fork|sets that upstream, for a PR from a fork too' \
  && range+=("§L4b goes on with a head it could not check, or claims gh sets an upstream for fork PRs")
printf '%s' "$l4b_flat" | grep -Fq 'for-each-ref' \
  && range+=("§L4b reads the head through a remote-tracking upstream, which a refs/pull fork checkout has not got")
printf '%s' "$l4b_flat" | grep -Fq 'ls-remote <remote> refs/heads/<head>' \
  && range+=("§L4b looks the PR head up under its local name on the base's remote")
first="$(printf '%s' "$l4b_flat" | grep -bo 'confirm you are in it first' | head -1 | cut -d: -f1)"
basechk="$(printf '%s' "$l4b_flat" | grep -bo 'Check the base against its remote' | head -1 | cut -d: -f1)"
{ [ -n "$first" ] && [ -n "$basechk" ] && [ "$first" -lt "$basechk" ]; } \
  || range+=("§L4b no longer confirms the Workdir: branch before the base and head checks")
printf '%s' "$l4b" | grep -Fq 'With a range, the same holds when the range has no commits' \
  || range+=("§L4b no longer fails closed on an empty range")
printf '%s' "$l4b" | grep -Fq 'With no range, if both the diff and the untracked list come back empty' \
  || range+=("§L4b no longer fails closed on an empty uncommitted tree")
printf '%s' "$l4b" | grep -Fq 'Never pick a base the brief did not name.' \
  || range+=("§L4b no longer forbids choosing a base the brief did not name")
reads="$(awk '/^## §L4b/{s=1;next} s && /^## /{exit} s && /^```/{f=!f;next} s && f' "$LOCAL" \
  | grep -E '<base>|<remote>|<head|<n>' | sed -e 's/ *#.*$//' -e 's/<workdir>/\/repo/g' -e 's/<base>/origin\/main/g' \
    -e 's/<remote>/origin/g' -e 's/<branch>/main/g' -e 's/<head-remote>/git@github.com:o\/r.git/g' \
    -e 's/<head-ref>/refs\/pull\/15\/head/g' -e 's/<head>/fix\/x/g' -e 's/<n>/15/g')"
[ "$(printf '%s\n' "$reads" | grep -c 'origin\|fix/x\|refs/pull\| 15 ')" -ge 10 ] \
  || range+=("§L4b's range commands could not be read, so the guard cannot be asked about them")
if ! refused="$(printf '%s\n' "$reads" | node "$CLASSIFY" 2>&1)"; then
  range+=("the review guard refuses a range read §L4b documents: $refused")
fi
for f in "$HOLMES" "$LOCAL" "${ORCH[@]}" "$DIR/holmes-local.md"; do
  grep -Eiq 'does not review a (committed branch|pull request|PR)|never a PR|Its only target is uncommitted|has no agent path|reviews only (the )?uncommitted|only (target|reviews?) (is )?(the )?uncommitted|uncommitted (working )?tree only|only an uncommitted' "$f" \
    && range+=("$(basename "$f") still says Local mode reviews only an uncommitted tree")
done
grep -Fq '**Holmes** Local mode on the PR branch'"'"'s committed range' "${ORCH[@]}" \
  || range+=("the routing table no longer sends an off-board PR to Holmes Local mode on its range")
[ "$(cat "${ORCH[@]}" | grep -Fc 'range: origin/<base>...HEAD, pr: <n>)`')" -ge 2 ] \
  || range+=("the routing row or the modes paragraph no longer names the PR number in the Workdir: form")
grep -Fq '| Review a PR with no board item, or on an ungoverned repo | **Holmes** (Local mode, on the committed range) |' "${ORCH[@]}" \
  || range+=("the team's modes table no longer routes an off-board PR to Holmes Local mode")
grep -Fq '**Holmes'"'"'s Local mode also reviews a committed range.**' "${ORCH[@]}" \
  || range+=("the team's modes no longer says Local mode reviews a committed range")
l6_flat="$(section '^## §L6' "$LOCAL" | tr '\n' ' ' | tr -s ' ')"
printf '%s' "$l6_flat" | grep -Fq '**skip §L4b'"'"'s head check**' \
  || range+=("§L6 no longer skips the PR head check, so a final suite run on a landed, unpushed range stops before the suite")
printf '%s' "$l6_flat" | grep -Fq '**Run the suite on the branch as it stands.** The work is already committed, so a clean tree is the normal case here. Establish no change, need no range, and never stop on an empty change.' \
  || range+=("§L6 no longer runs the suite on the branch as it stands, so a final run on a clean, committed tree stops before the suite")
printf '%s' "$l6_flat" | grep -Fq 'If the change is empty, report that and stop.' \
  && range+=("§L6 stops on an empty change again, which every clean, committed final run is")
for f in "$HOLMES" "$DIR/holmes-local.md"; do
  tr '\n' ' ' < "$f" | tr -s ' ' | grep -Fq 'It runs the suite on the branch as it stands: the work is already committed, so it needs no range and never stops on an empty change.' \
    || range+=("$(basename "$f") no longer says the final suite run needs no range and never stops on an empty change")
done
printf '%s' "$l6_flat" | grep -Fq 'A PR-range review keeps the head check.' \
  || range+=("§L6 no longer keeps the head check for a PR-range review")
for f in "$HOLMES" "$DIR/holmes-local.md"; do
  grep -Fq 'range it skips the PR head check, because it judges no PR.' "$f" \
    || range+=("$(basename "$f") no longer says a final suite run on a range skips the PR head check")
done
report "range — Local mode reviews a named committed range, never an unwound one" ${range[@]+"${range[@]}"}

final=()
for f in "$HOLMES" "$DIR/holmes-local.md" "$DIR/holmes-board.md" "$DIR/holmes-external.md"; do
  flat="$(tr '\n' ' ' < "$f" | tr -s ' ')"
  for want in \
    'A `Final suite run:` brief asks for every suite, and the project'"'"'s own test command with it.' \
    'Run each suite'"'"'s entry point once, in the foreground, when it finishes within 600000 ms. Report each command you ran and its pass count.'; do
    printf '%s' "$flat" | grep -Fq -- "$want" || final+=("$(basename "$f") lost: $want")
  done
  printf '%s' "$flat" | grep -Eiq 'gate (can |cannot )?records?|suite-parts' \
    && final+=("$(basename "$f") still ties the final run to a gate record")
done
for want in \
  'Run each suite'"'"'s entry point once, in the foreground, when it finishes within 600000 ms.' \
  '- <each command run, and its pass count>'; do
  printf '%s' "$l6_flat" | grep -Fq -- "$want" || final+=("§L6 lost: $want")
done
printf '%s' "$l6_flat" | grep -Eiq 'gate (can |cannot )?records?|suite-parts|push will ask' \
  && final+=("§L6 still ties the final run or a push to a gate record")
report "final run — Holmes runs every suite once and reports each pass count" ${final[@]+"${final[@]}"}

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
