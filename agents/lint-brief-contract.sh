#!/bin/bash
# Guards both halves of the brief contract. Run directly: ./lint-brief-contract.sh
#
# A LINTER, not a test: every check below is a grep over English sentences in
# the shipped Markdown. It executes none of the plugin's shell logic, so the
# `lint-` prefix keeps it out of the suite's test loop and out of what the
# suite claims to guarantee about behaviour.
#
# The sending rule lives in skills/orchestrate/SKILL.md, and a sending rule the
# receiver never checks is the design that already failed. Over 14 days of real
# main-agent traffic, 101 dispatches went to generic sub-agents against 71 to
# Watson, and 70 Direct-mode briefs ran to a 4,788-character median with 64 of
# them carrying a literal shell command. All of that satisfied the prose while
# ignoring it. So every agents/*.md carries the receiving rules, and this test is
# what a *fourth* agent inherits — add an agent file without the contract block
# and the suite goes red on that file alone.
#
# Checks, per agent file:
#   1. The `## The brief contract` section exists.
#   2. It names all six slots, in order, read off the fenced template.
#   3. It states the refusal, and the two fixed-token exemptions.
#   4. `Constraints:` may read "none" and `Context:` may not. The pair was
#      stated the other way round once, and a flip back is silent otherwise.
#   5. It states the ask-back rule, and the bar that stops it firing on
#      everything.
#   6. The `## Working-context budget` section is present, states its figure,
#      and states that the dev-team mod measures it and stops nothing — with
#      both reasons nothing can stop the run.
# Then the consumers of `Acceptance:` (Watson's and Holmes's Index-mode mapping
# of the triage AC, and /develop's grading), Watson's mode default, and a sweep
# over the sending docs: the template governs every handoff, that rule carries
# its fan-out exemption in the same section, no YAML frontmatter description
# names a stale slot, every `Workdir:`
# template still carries the branch-or-worktree widening while a bare path stays
# valid, and no length figure survives anywhere near the brief — the
# working-context budget excepted, which measures the other side of the handoff.

set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
PASS=0
FAIL=0

# The six slots, in canonical order, written once. The template check and the
# frontmatter check both read this array, so a rename lands here alone and
# reddens every doc still carrying the old name. Two hand-kept copies of the
# list is how a rename half-lands, which is the defect this array closes.
SLOTS=(Workdir Goal Context Constraints Acceptance "Done when")
SLOTS_CSV="$(IFS=,; printf '%s' "${SLOTS[*]}")"     # Workdir,Goal,…
SLOTS_ALT="$(IFS='|'; printf '%s' "${SLOTS[*]}")"   # Workdir|Goal|…
SLOTS_SLASH="${SLOTS_CSV//,/ / }"                   # Workdir / Goal / …

fail_file() { FAIL=$((FAIL + 1)); echo "  ❌ $1"; shift; for m in "$@"; do echo "       • $m"; done; }

MOD_CHECKS_BRIEF='The dev-team mod refuses a Holmes Local dispatch that lacks a slot'
mod_checks_brief() {
  grep -q '^# Composed by bin/compose-agents.sh from agents/holmes.md ' "$1" \
    && awk '/^## The brief contract/{f=1} f && /^## /&& !/^## The brief contract/{exit} f{print}' "$1" | tr '\n' ' ' | grep -Fq "$MOD_CHECKS_BRIEF" \
    && grep -q 'missingSlotsOf(routed.prompt)' "$ROOT/hooks/register.ts" \
    && grep -Fq 'a Holmes Local dispatch carries the six-slot brief, from any caller' "$ROOT/tests/spawn.test.ts"
}

names_dispatch_token() {
  [[ $1 == *'`Item ID: <n>`'* || $1 == *'`Item ID: <owner/repo#n>`'* || $1 == *'`Repo sweep: <owner/repo>`'*
    || $1 == *'`External issue: <owner/repo#n>`'* || $1 == *'`External review: <owner/repo#n>`'*
    || $1 == *'`External criteria: <owner/repo#n>`'* ]]
}
for probe in 'Take `Item ID: <n>` only.|named' 'Take `Item ID: <owner/repo#n>` only.|named' 'Take `Item ID: <owner/repo>` only.|unnamed'; do
  IFS='|' read -r text want <<< "$probe"
  if names_dispatch_token "$text"; then got=named; else got=unnamed; fi
  if [ "$got" = "$want" ]; then PASS=$((PASS + 1)); echo "  ✅ dispatch-token probe: '$text' is $want"
  else FAIL=$((FAIL + 1)); echo "  ❌ dispatch-token probe: '$text' is $got, want $want"; fi
done

for file in "$DIR"/*.md; do
  agent="$(basename "$file" .md)"

  # The contract section: `## The brief contract` up to the next `## ` heading.
  section="$(awk '/^## The brief contract/{f=1} f && /^## /&& !/^## The brief contract/{exit} f{print}' "$file")"

  # A fan-out worker takes no brief. The contract governs the orchestrator
  # boundary, and a worker another agent spawns inside its own task never
  # crosses it (agents/holmes-lens.md). Exempt by what the file declares, never
  # by its name, so the exemption stays a boundary: the file must carry a
  # `## Fan-out worker` section that names the boundary, and no contract.
  worker="$(awk '/^## Fan-out worker/{f=1} f && /^## / && !/^## Fan-out worker/{exit} f{print}' "$file" | tr '\n' ' ')"
  if [ -z "$section" ] && [[ $worker == *"orchestrator boundary"* ]]; then
    PASS=$((PASS + 1))
    echo "  ✅ $agent — a fan-out worker inside the orchestrator boundary, no brief contract"
    continue
  fi

  tokens_only="$(awk '/^## Input — a dispatch token, never a brief/{f=1} f && /^## / && !/^## Input — a dispatch token/{exit} f{print}' "$file" | tr '\n' ' ')"
  composed_from="$(sed -n 's|^# Composed by bin/compose-agents.sh from agents/\([a-z-]*\)\.md .*|\1|p' "$file" | head -1)"
  if [ -z "$section" ] && [ -n "$composed_from" ] && [ -f "$DIR/$composed_from.md" ] \
    && [[ $tokens_only == *"never a six-slot brief"* ]] \
    && names_dispatch_token "$tokens_only"; then
    PASS=$((PASS + 1))
    echo "  ✅ $agent — a token-only mode of $composed_from, no brief contract"
    continue
  fi

  if mod_checks_brief "$file"; then
    PASS=$((PASS + 1))
    echo "  ✅ $agent — a mode of $composed_from whose brief slots and fan-out exemption the dev-team mod holds (tests/spawn.test.ts, tests/spawn-rules.test.ts)"
    continue
  fi

  if [ -z "$section" ]; then
    fail_file "$agent — no '## The brief contract' section" \
      "every dev-team agent refuses an incomplete brief, including one with no prose mode yet"
    continue
  fi

  # Slots are read off the fenced template, never off the surrounding prose —
  # prose mentions every slot name while explaining which ones take "none", so
  # a prose-level grep stays green after a slot is dropped from the template.
  # Reading the template also gets slot ORDER checked for free.
  template="$(printf '%s\n' "$section" | awk '/^```/{f=!f; next} f')"
  order="$(printf '%s\n' "$template" \
    | grep -oE "^($SLOTS_ALT):" | tr -d ':' | paste -sd, -)"

  missing=()
  [ "$order" = "$SLOTS_CSV" ] \
    || missing+=("template slots are '${order:-none}', want '$SLOTS_CSV'")

  printf '%s\n' "$section" | grep -Fq 'is not work you start' \
    || missing+=("no refusal: the section never says an incomplete brief is not started")
  printf '%s\n' "$section" | grep -Fq 'Item ID:' \
    || missing+=("no exemption for the 'Item ID: <n>' or 'Item ID: <owner/repo#n>' dispatch token")
  printf '%s\n' "$section" | grep -Fq 'Repo sweep:' \
    || missing+=("no exemption for the 'Repo sweep: <owner/repo>' dispatch token")

  # Which slot may say "none", and which may not. An accepted "none" in
  # `Context:` becomes the default token and rebuilds the bare instruction the
  # template exists to kill, so the allowance belongs to `Constraints:` alone.
  case "$agent" in
    watson*|holmes*)
      printf '%s\n' "$section" | tr '\n' ' ' | grep -Fq '**`Constraints:` always carries the exact line "Run no mutation testing of any kind."**' \
        || missing+=("'Constraints:' is not held to the exact no-mutation line")
      ;;
    *)
      printf '%s\n' "$section" | grep -Fq '`Constraints:` may read "none"' \
        || missing+=("'Constraints:' is never allowed to read \"none\"")
      ;;
  esac
  printf '%s\n' "$section" | grep -Fq '`Context:` may not' \
    || missing+=("'Context:' is not held to carrying a reason the task exists")
  printf '%s\n' "$section" | grep -Eq '`Context:`( is the one slot that)? may (be empty|read "none")' \
    && missing+=("the pair is back to front: 'Context:' is allowed to be empty or \"none\"")

  # Ask-back, and its bar. Refusal and ask-back answer two different failures,
  # and the bar is what keeps the second one from firing on every dispatch.
  printf '%s\n' "$section" | grep -Fq 'send your questions back to the orchestrator' \
    || missing+=("no ask-back: a complete brief the agent cannot finish is never returned")
  printf '%s\n' "$section" | grep -Fq 'blocking uncertainty' \
    || missing+=("no bar on ask-back: an agent that asks about everything never works")

  if [ ${#missing[@]} -eq 0 ]; then
    PASS=$((PASS + 1))
    echo "  ✅ $agent — six slots, refusal, ask-back with its bar, both token exemptions"
  else
    fail_file "$agent — brief contract incomplete" "${missing[@]}"
  fi
done

# Who reads `Acceptance:`, and what stands in for it on the board. The template
# check above proves every agent requires the slot. It cannot prove anyone
# grades against it, and the slot is worth nothing if no one does. So each
# consumer is pinned where it reads the list, section-scoped like the contract:
#   - Watson and Holmes map the item's triage AC onto the list in The Index
#     mode, where no brief arrives. Lestrade writes those AC and reads no list,
#     so its file is deliberately not asked for this.
#   - /develop's Decision Protocol grades options against the criteria, and
#     points at /workbench-core:intake instead of restating the routine. A
#     second copy of the routine is how the old rules drifted apart.
acceptance_problems=()
for consumer in watson holmes; do
  consumer_section="$(awk '/^## The brief contract/{f=1} f && /^## /&& !/^## The brief contract/{exit} f{print}' "$DIR/$consumer.md" | tr '\n' ' ')"
  printf '%s' "$consumer_section" | grep -Fq 'written by Lestrade at triage, are your Acceptance list' \
    || acceptance_problems+=("$consumer — the brief contract no longer maps the item's triage AC onto the Acceptance list")
done
protocol="$(awk '/^## Decision Protocol/{f=1} f && /^## / && !/^## Decision Protocol/{exit} f{print}' "$ROOT/skills/develop/SKILL.md" | tr '\n' ' ')"
printf '%s' "$protocol" | grep -Fq 'grade each one against every acceptance criterion' \
  || acceptance_problems+=("develop — the Decision Protocol no longer grades every option against the criteria")
printf '%s' "$protocol" | grep -Fq '`/workbench-core:intake` is the one written copy' \
  || acceptance_problems+=("develop — the Decision Protocol no longer points at /workbench-core:intake as the routine's one source")
# The option format follows the Clear output style's rule 6 and rule 4: one
# table, not a heading per option, and the human's pick through AskUserQuestion.
printf '%s' "$protocol" | grep -Fq '### 🔹 Option' \
  && acceptance_problems+=("develop — the Decision Protocol presents options as per-option headings again, not one table")
printf '%s' "$protocol" | grep -Eq '\| Option +\| Pros +\| Cons +\| Grade +\|' \
  || acceptance_problems+=("develop — the Decision Protocol lost the Option | Pros | Cons | Grade table")
printf '%s' "$protocol" | grep -Fq 'A decision for the human goes through `AskUserQuestion`' \
  || acceptance_problems+=("develop — the Decision Protocol no longer routes the human's pick through AskUserQuestion")

if [ ${#acceptance_problems[@]} -eq 0 ]; then
  PASS=$((PASS + 1))
  echo "  ✅ acceptance — Watson and Holmes map triage AC onto the list, /develop grades against it"
else
  fail_file "the Acceptance list has lost a consumer" "${acceptance_problems[@]}"
fi

# Watson's mode default. Prose-only, so a grep is the whole guard: the marker
# line was dropped from every brief on the strength of this default, and a
# revert here silently routes ambiguous prose back onto the board.
watson="$DIR/watson.md"
mode_problems=()
grep -Fq '**Direct mode is the default.**' "$watson" \
  || mode_problems+=("mode detection no longer declares Direct mode the default")
grep -Fq 'Ambiguous prose resolves to Direct mode' "$watson" \
  || mode_problems+=("ambiguous prose is no longer resolved to Direct mode")
grep -Fq 'Default to The Index mode' "$watson" \
  && mode_problems+=("stale wording is back: 'Default to The Index mode'")

if [ ${#mode_problems[@]} -eq 0 ]; then
  PASS=$((PASS + 1))
  echo "  ✅ watson — Direct mode is the default, no stale Index-mode default wording"
else
  fail_file "watson — mode default" "${mode_problems[@]}"
fi

stop_problems=()
for stop_file in "$DIR/watson.md" "$DIR/watson-direct.md"; do
  tr '\n' ' ' < "$stop_file" | tr -s ' ' | grep -Fq "stop at \`/develop\` §7's checkpoint, or at 125k tokens of working context, whichever comes first." \
    || stop_problems+=("$(basename "$stop_file") — a non-converging investigation no longer stops at /develop §7's checkpoint or at 125k tokens")
done
if [ ${#stop_problems[@]} -eq 0 ]; then
  PASS=$((PASS + 1))
  echo "  ✅ watson — a non-converging investigation stops at §7's checkpoint or at 125k tokens"
else
  fail_file "watson — the investigation stop is gone" "${stop_problems[@]}"
fi

suite_problems=()
for suite_file in "$DIR/watson.md" "$DIR/watson-direct.md" "$DIR/watson-index.md" "$DIR/watson-external.md"; do
  suite_text="$(tr '\n' ' ' < "$suite_file" | tr -s ' ')"
  for phrase in \
    "**Never run the project's full test suite, in either mode.**" \
    "In Direct mode, when a full run is due, hand back and say so in your report: the orchestrator asks the human whether they run it or Holmes runs it in a \`Final suite run:\` dispatch." \
    "In a Claude Code plugin repo, the TypeScript tests cannot run per file. \`claude plugin test\` takes only a folder and runs every test file under it, and the full-suite gate refuses it for a sub-agent." \
    "In Direct mode, run the type-check and the shell tests that cover the change there, and report the TypeScript tests as not run in your hand-back. The orchestrator's final suite run covers them." \
    "In The Index mode and External mode, run \`claude plugin test .\` there before you open or update the PR, because CI has no Claude Code. That run is the one exception to this rule, and it holds only in those two unattended modes."; do
    printf '%s' "$suite_text" | grep -Fq -- "$phrase" \
      || suite_problems+=("$(basename "$suite_file") — the full-suite rule lost: $phrase")
  done
  printf '%s' "$suite_text" | grep -Fq -- "names its test files to \`claude plugin test\`" \
    && suite_problems+=("$(basename "$suite_file") — still tells Watson to name test files to claude plugin test, which takes only a folder")
done
if [ ${#suite_problems[@]} -eq 0 ]; then
  PASS=$((PASS + 1))
  echo "  ✅ watson — never runs the full suite, hands back when one is due, reports a plugin's TypeScript tests as not run in Direct mode, and runs them in the unattended modes"
else
  fail_file "watson — the full-suite rule is gone" "${suite_problems[@]}"
fi

plugin_problems=()
holmes_local_clause="If the brief's \`Context:\` says the dispatching Watson ran \`claude plugin test .\` on this range, cite that run and its result. Otherwise report the TypeScript tests as not run and leave them to the final suite run. An external review has no final suite run, and External mode step 4 says what it does instead."
holmes_external_clause="No final suite run covers a Claude Code plugin's TypeScript tests here. Name them as not run in the review body you write to the result file. Neither run them nor point at a final run."
for plugin_file in "$DIR/holmes.md" "$DIR/holmes-local.md" "$DIR/holmes-index.md" "$DIR/holmes-external.md"; do
  plugin_text="$(tr '\n' ' ' < "$plugin_file" | tr -s ' ')"
  printf '%s' "$plugin_text" | grep -Fq -- "$holmes_local_clause" \
    || plugin_problems+=("$(basename "$plugin_file") — the plugin-test clause of the Local-mode review is gone")
done
for plugin_file in "$DIR/holmes.md" "$DIR/holmes-external.md"; do
  plugin_text="$(tr '\n' ' ' < "$plugin_file" | tr -s ' ')"
  printf '%s' "$plugin_text" | grep -Fq -- "$holmes_external_clause" \
    || plugin_problems+=("$(basename "$plugin_file") — the external review no longer names a plugin's TypeScript tests as not run")
done
pipeline_text="$(tr '\n' ' ' < "$DIR/../references/watson/external-mode-pipeline.md" | tr -s ' ')"
for phrase in \
  "run \`claude plugin test .\` here, before each Holmes review in step 5 and so before you open or update the PR." \
  "In a Claude Code plugin repo, say that you ran \`claude plugin test .\` on this range in step 4, and give its result." \
  "fix every finding under \`## Issues Found\`, commit, run step 4's tests again, update the \`Context:\` line with the new result, then dispatch a fresh Holmes with that brief."; do
  printf '%s' "$pipeline_text" | grep -Fq -- "$phrase" \
    || plugin_problems+=("external-mode-pipeline.md — the plugin-suite run before the review is gone: $phrase")
done
if [ ${#plugin_problems[@]} -eq 0 ]; then
  PASS=$((PASS + 1))
  echo "  ✅ holmes — a plugin's TypeScript tests are cited from Watson's run, left to the final suite run, or named as not run in an external review"
else
  fail_file "holmes — the plugin-test clauses are gone" "${plugin_problems[@]}"
fi

unit_problems=()
for unit_file in "$DIR/watson.md" "$DIR/watson-direct.md"; do
  unit_section="$(awk '/^## Direct mode/{f=1} f && /^## / && !/^## Direct mode/{exit} f{print}' "$unit_file" | tr '\n' ' ' | tr -s ' ')"
  for phrase in \
    "A sub-agent whose brief carries a \`Unit:\` line delivers and grades only that line's criteria, reads the rest of \`Acceptance:\` as context, and hands back when its unit is done." \
    "They are not work to do." \
    "do not start the next unit" \
    "Your report states which unit you delivered and which criteria you met." \
    "It is not a seventh slot" \
    "A brief with no \`Unit:\` line makes every \`Acceptance:\` criterion your work, as before."; do
    printf '%s' "$unit_section" | grep -Fq "$phrase" \
      || unit_problems+=("$(basename "$unit_file") — the Direct mode section lost: $phrase")
  done
done
printf '%s' "$protocol" | grep -Fq "or only the criteria its \`Unit:\` line names" \
  || unit_problems+=("develop — the Decision Protocol no longer narrows a unit brief's grading to the Unit: line's criteria")
awk '/^## The brief contract/{f=1} f && /^```$/{n++} f && n==1{print} n==2{exit}' "$DIR/watson.md" | grep -q '^Unit:' \
  && unit_problems+=("watson — the brief template carries Unit: as a slot")
if [ ${#unit_problems[@]} -eq 0 ]; then
  PASS=$((PASS + 1))
  echo "  ✅ watson — a Unit: line narrows Direct mode to that unit's criteria, and stays optional"
else
  fail_file "watson — the unit rule is gone" "${unit_problems[@]}"
fi

# The working-context budget, on every agent file. Checked per file rather than
# per agent name for the same reason the brief contract is: a fourth agent
# inherits the rule by being an agents/*.md, and the suite reddens on the one
# file that shipped without it.
#
# What stands behind the figure is checked as hard as the figure, and that is
# the whole point. The dev-team mod measures each request and notifies the human
# once a run passes the budget, and nothing stops the run: the MaxBudgetUsd rows reach
# the scheduled dispatch path alone and the Agent tool exposes no budget
# parameter. A limit an agent believes is enforced is one it trusts and then
# exceeds silently, so a copy that keeps the figure and drops "stops nothing" is
# the regression this catches, and it is exactly the copy an editor trimming for
# length would produce.
budget_problems=()
for budget_file in "$DIR"/*.md; do
  budget_agent="$(basename "$budget_file" .md)"
  budget_section="$(awk '/^## Working-context budget/{f=1} f && /^## / && !/^## Working-context budget/{exit} f{print}' "$budget_file")"

  if [ -z "$budget_section" ]; then
    budget_problems+=("$budget_agent — no '## Working-context budget' section")
    continue
  fi
  printf '%s\n' "$budget_section" | grep -Eq '250k|250,000' \
    || budget_problems+=("$budget_agent — the budget names no figure to aim at")
  printf '%s\n' "$budget_section" | grep -Fq 'The dev-team mod measures it and stops nothing.' \
    || budget_problems+=("$budget_agent — the budget no longer says the mod measures it and stops nothing")
  printf '%s\n' "$budget_section" | grep -Fq 'MaxBudgetUsd' \
    || budget_problems+=("$budget_agent — the budget drops why: the MaxBudgetUsd rows reach only the scheduled path")
  printf '%s\n' "$budget_section" | grep -Fq 'no budget parameter' \
    || budget_problems+=("$budget_agent — the budget drops why: the Agent tool has no budget parameter")
done

if [ ${#budget_problems[@]} -eq 0 ]; then
  PASS=$((PASS + 1))
  echo "  ✅ budget — every agent carries the working-context target, measured and not enforced"
else
  fail_file "the working-context budget is missing or reads as enforced" "${budget_problems[@]}"
fi

# ── The sending half: every doc that describes the brief ──────────────────────
# The session rules (hooks/mods/session-rules.ts) are not one of them. They
# reach every session and every sub-agent, so Mike ruled they carry the routing
# and a pointer to /workbench-dev-team:orchestrate and no brief rules of their
# own.
#
# A token-only mode file (exempted above) describes no brief, so it is not one
# of them either.
BRIEF_DOCS=("$ROOT/skills/orchestrate/SKILL.md" "$ROOT/README.md")
for doc in "$DIR"/*.md; do
  grep -q '^## Input — a dispatch token, never a brief' "$doc" || mod_checks_brief "$doc" || BRIEF_DOCS+=("$doc")
done

# Scope of the template. Requiring it on read-only research too is what lets the
# companion hook stop guessing whether a dispatch is code work, so a doc that
# narrows the rule back to work ending in a changed file breaks the hook's
# premise without touching the hook.
handoff_problems=()
for doc in "${BRIEF_DOCS[@]}"; do
  grep -qiF 'every handoff' "$doc" \
    || handoff_problems+=("$(basename "$doc") no longer says the template governs every handoff")
done

if [ ${#handoff_problems[@]} -eq 0 ]; then
  PASS=$((PASS + 1))
  echo "  ✅ scope — every brief doc states the template governs every handoff"
else
  fail_file "brief scope narrowed to code work" "${handoff_problems[@]}"
fi

# The exemption that keeps the rule above honest, checked in the same section
# the rule is stated in. A specialist's dispatch to its own workers is not a
# handoff: the template governs the orchestrator boundary, and the parent holds
# every fact those workers need. Unguarded, that carve-out is the half of the
# pair nothing watches — a reader who meets "every handoff" with no exemption
# beside it converts a lens prompt to slots and regresses the spend those
# prompts are tuned for.
#
# Sectioned, never whole-file, and both halves are required. A whole-file grep
# for "fan-out" is satisfied by holmes.md's review prose, which discusses one at
# length and would hold this green with the exemption deleted. "orchestrator
# boundary" is checked alongside it because a carve-out written as two agent
# names is one a fourth agent does not inherit. A section runs from a heading of
# any level to the next; fenced blocks are skipped so a `# ` comment inside one
# cannot pose as a heading, and frontmatter — everything above the first heading
# — is a summary, not a place a carve-out belongs. That exclusion belongs to
# *this* check alone: slot names in frontmatter are checked below, because the
# same skip read as a blanket one is what let two `description:` fields ship a
# renamed slot.
#
# Each section is matched as one joined string rather than line by line. Prose
# here wraps at 80 columns, so a line-scoped grep for a two-word phrase reddens
# on the wrap and teaches the next author to fight the formatter.
exempt_problems=()
for doc in "${BRIEF_DOCS[@]}"; do
  while IFS= read -r problem; do
    [ -n "$problem" ] && exempt_problems+=("$(basename "$doc") — $problem")
  done < <(awk '
    /^```/ { fence = !fence; next }
    fence  { next }
    /^#+ / { head = $0; sub(/^#+ +/, "", head) }
    head == "" { next }
    { line = tolower($0); sub(/^[ \t]+/, "", line); body[head] = body[head] " " line }
    END {
      for (h in body) {
        if (!index(body[h], "every handoff")) continue
        if (!index(body[h], "fan-out"))
          print "§ " h " states the every-handoff rule with no fan-out exemption beside it"
        else if (!index(body[h], "orchestrator boundary"))
          print "§ " h " exempts a fan-out without the orchestrator boundary that scopes it"
      }
    }' "$doc")
done

if [ ${#exempt_problems[@]} -eq 0 ]; then
  PASS=$((PASS + 1))
  echo "  ✅ exemption — the fan-out carve-out sits with the rule, scoped to the orchestrator boundary"
else
  fail_file "the fan-out exemption is missing where the rule is stated" "${exempt_problems[@]}"
fi

# Slot names in YAML frontmatter — the blind spot the check above leaves open.
# Release 0.41.0 renamed the first slot from `Repo:` to `Workdir:` across every
# fenced template, worked example, and prose list, and shipped with both
# `description:` fields still naming `Repo`. A description is what a model reads
# while *choosing* a skill or an agent, before it opens the file, so a stale slot
# name there teaches the old name to precisely the reader who has not seen the
# corrected template — and the brief written from it is one the workbench-core
# gate refuses, because that gate matches the literal string.
#
# Enumerations only, and matched against the shared list above rather than a
# second hand-kept copy. A ` / `-joined run of three or more slot-shaped names is
# a slot list, and the only correct one is canonical in canonical order. Prose
# outside the frontmatter is not this check's job: the per-agent checks already
# read the slots off the fenced template, where order is checked too.
slotlist_problems=()
for doc in "${BRIEF_DOCS[@]}"; do
  frontmatter="$(awk 'NR == 1 && $0 != "---" { exit } NR > 1 && /^---$/ { exit } NR > 1' "$doc")"
  while IFS= read -r listing; do
    [ -n "$listing" ] && [ "$listing" != "$SLOTS_SLASH" ] \
      && slotlist_problems+=("$(basename "$doc") — frontmatter names the slots '$listing', want '$SLOTS_SLASH'")
  done < <(printf '%s\n' "$frontmatter" \
    | grep -oE '[A-Z][a-z]+( [a-z]+)?( / [A-Z][a-z]+( [a-z]+)?){2,}')
done

if [ ${#slotlist_problems[@]} -eq 0 ]; then
  PASS=$((PASS + 1))
  echo "  ✅ frontmatter — every slot list in a description is canonical, in order"
else
  fail_file "a frontmatter description names the wrong slots" "${slotlist_problems[@]}"
fi

# What `Workdir:` means, kept the same in every doc that defines it. The slot
# carries the absolute path AND the branch or worktree the human agreed to, so a
# workspace decision is recorded where the sub-agent reads it — no slot of its
# own, because a new slot needs a release of both plugins together: the
# workbench-core gate reads its slot list from its own hooks/mods/brief.ts, and
# every agent refuses a brief missing one.
#
# Template lines only (`Workdir: <…>`), which is where the slot is *defined*. The
# worked examples carry real paths and are instances, not definitions. A doc
# that reverts one template to a bare path teaches half the contract to whoever
# reads that file, which is the shape release 0.41.0 already shipped once with
# the old slot name.
#
# Fails closed on finding nothing: a renamed slot or a deleted template would
# otherwise pass this check by leaving it with no line to inspect.
workdir_problems=()
workdir_templates=0
for doc in "${BRIEF_DOCS[@]}"; do
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    workdir_templates=$((workdir_templates + 1))
    printf '%s\n' "$line" | grep -Eq 'branch|worktree' \
      || workdir_problems+=("$(basename "$doc") — template reads '$line', with no branch or worktree beside the path")
  done < <(grep -hE '^Workdir: <' "$doc")
done
[ "$workdir_templates" -gt 0 ] \
  || workdir_problems+=("no 'Workdir: <…>' template line anywhere — the slot is no longer defined")

# The README documents the widened meaning too. It is what a human reads before
# writing a brief by hand, and the bare-path allowance is the half that keeps
# every existing brief valid.
# Anchored on the sentence that *defines* the slot, never on any line mentioning
# both words: the workspace paragraph a few lines below names `Workdir:` and a
# branch too, and would hold this green with the definition itself reverted.
# Prose or worked example satisfies it — both document the widening, and the
# definition sentence carries them on one line, so nothing here tells them apart.
# The regression it catches is the README dropping both.
readme="$ROOT/README.md"
grep -q '`Workdir:` is the absolute path.*\(branch\|worktree\)' "$readme" \
  || workdir_problems+=("README.md — the Workdir definition no longer names a branch or worktree")
grep -q 'bare path' "$readme" \
  || workdir_problems+=("README.md — the bare-path allowance is gone; a Workdir with no branch must stay valid")

if [ ${#workdir_problems[@]} -eq 0 ]; then
  PASS=$((PASS + 1))
  echo "  ✅ workdir — every template carries the branch-or-worktree widening, bare paths still valid"
else
  fail_file "the Workdir slot's meaning has drifted between docs" "${workdir_problems[@]}"
fi

# No length figure, anywhere near the brief. Length was only ever a proxy for
# prescriptiveness: `Context:` is prose and outruns any figure worth setting, so
# a stated ceiling only ever pressured senders to cut the why. The must-omit
# list carries that job alone now. Scoped to lines that talk about the brief, so
# Holmes's vault-note ceiling and Lestrade's one-PR ceiling stay untouched.
#
# Run as two halves, because only one of them takes an exclusion.
#
# A figure in CHARACTERS is a brief-length figure wherever it appears, so that
# half is absolute and excludes nothing. The working-context budget every
# agents/*.md now carries is stated in tokens and never in characters, so a
# ceiling smuggled past this as "5,000 characters of working context" still
# reddens.
#
# The bare word `ceiling` is the half that needs the exclusion. That budget
# names the brief exactly once, to say the figure does NOT apply there — the two
# measure opposite sides of the handoff, one the context a receiver accumulates
# and one the prose a sender writes. So `ceiling` is excused on a line that also
# says "working context", and on no other line. Same per-case shape as the
# frontmatter skip above: one check, one exclusion, stated where it applies.
ceiling_problems=()
brief_lines="$(grep -HnE 'brief|slot|template|Goal:|Context:|Constraints:|Acceptance:|Done when:' "${BRIEF_DOCS[@]}")"

while IFS= read -r hit; do
  [ -n "$hit" ] && ceiling_problems+=("$hit")
done < <(printf '%s\n' "$brief_lines" \
  | grep -oE '^[^:]*:[0-9]+:.*[0-9][0-9,]*[- ]characters?' \
  | cut -c1-120)

while IFS= read -r hit; do
  [ -n "$hit" ] && ceiling_problems+=("$hit")
done < <(printf '%s\n' "$brief_lines" \
  | grep -vE '[Ww]orking[- ]context' \
  | grep -oE '^[^:]*:[0-9]+:.*ceiling' \
  | cut -c1-120)

if [ ${#ceiling_problems[@]} -eq 0 ]; then
  PASS=$((PASS + 1))
  echo "  ✅ length — no character ceiling stated on the brief"
else
  fail_file "a length ceiling is back on the brief" "${ceiling_problems[@]}"
fi

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
