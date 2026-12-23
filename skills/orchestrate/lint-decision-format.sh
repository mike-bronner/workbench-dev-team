#!/bin/bash
# Run directly: bash skills/orchestrate/lint-decision-format.sh
#
# A LINTER, not a test: it greps English prose in the shipped Markdown and runs
# none of the plugin's shell logic.
#
# Why: Mike reads sessions in an 80x50 terminal. One heading per option, or a
# numbered pros/cons list, scrolled the grades a decision depended on off the
# screen, and a decision relayed as prose left him to scroll back for it. The
# Clear output style (workbench-core rules 4 and 6) asks for one table with the
# columns Option, Pros, Cons, and Grade, and for AskUserQuestion on every
# decision.
#
# Checks:
#   1. No shipped Markdown carries a per-option heading or a pros/cons list
#      (numbered, bulleted, or bold-labelled).
#   2. Holmes's AC dispute and Lestrade's oversized-unit escalation post the
#      table and the recommendation after it, keep their HTML marker, and still
#      take a numbered reply. Each section must end at its own end marker, so a
#      section that runs on into unrelated text fails instead of passing.
#   3. Holmes's Local-mode rubric dispute uses the table and the
#      recommendation, and is written for AskUserQuestion.
#   4. Watson's blocked-fork comment uses the table and a recommendation.
#   5. The develop skill puts the recommendation after the table.
#  8a. A sub-agent never asks to commit, and no report template invites one.
#   9. The README names every lint script, with the right count.

set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); echo "  ✅ $1"; }
bad() { FAIL=$((FAIL + 1)); echo "  ❌ $1"; }
has() { [[ $1 == *"$2"* ]]; }
check() { if has "$1" "$2"; then ok "$3"; else bad "$4"; fi; }
TABLE='| Option | Pros | Cons | Grade |'

# The text from the line holding $2 up to the line holding $3, joined into one
# line with comment leaders and runs of spaces collapsed, because prose wraps.
# Empty when the end marker never appears, so a section cannot silently run on.
between() {
  awk -v a="$2" -v b="$3" '
    !f && index($0, a) { f = 1 }
    f && index($0, b) && !index($0, a) { found = 1; exit }
    f { buf = buf $0 "\n" }
    END { if (found) printf "%s", buf }' "$ROOT/$1" | sed -E 's/^[[:space:]]*# ?//' | tr '\n' ' ' | tr -s ' '
}
section() { # $1 file, $2 start, $3 end, $4 label
  s="$(between "$1" "$2" "$3")"
  [ -n "$s" ] || bad "$4 — no section from '$2' to '$3' in $1"
}
# The dev-team session rules (hooks/mods/session-rules.ts) as the model reads
# them: the RULES template literal, its backticks unescaped, joined into one
# line. It fails, under pipefail, when the literal is not found or never
# closes, and the text is then emptied so every check on it fails too.
rules_text() {
  awk '
    /^export const RULES = `/ { f = 1; sub(/^export const RULES = `/, "") }
    f && /[^\\]`$/ { sub(/`$/, ""); print; found = 1; exit }
    f { print }
    END { exit !found }' "$ROOT/hooks/mods/session-rules.ts" | sed 's/\\`/`/g' | tr '\n' ' ' | tr -s ' '
}
if ! RULES_TEXT="$(set -o pipefail; rules_text)" || [ -z "$RULES_TEXT" ]; then
  bad "hooks/mods/session-rules.ts — no closed RULES template literal found"
  RULES_TEXT=""
fi
# Shipped files, NUL-separated so a path with a space or newline stays whole.
shipped() { (cd "$ROOT" && git ls-files -z -co --exclude-standard -- "$@"); }

# 1. The old formats, anywhere in shipped Markdown.
old="$(shipped '*.md' | (cd "$ROOT" && xargs -0 perl -ne '
  print "$ARGV:$.: $_" if
       /^#{1,6}\s.*\bOption\s+(?:[A-C]|\d+)\b/i
    || /^\s*(?:\d+[.)]|[-*])\s.*\bpros\b\**:.*\bcons\b/i
    || /^\s*(?:[-*]\s+)?(?:\*\*|\*)?(?:Pros|Cons)(?:\*\*|\*)?\s*:/i
    || /\*\*(?:Pros|Cons):?\*\*|\*(?:pros|cons):\*/i;
  close ARGV if eof'))"
if [ -z "$old" ]; then ok "no per-option heading or pros/cons list in shipped Markdown"; else bad "old option format still shipped: $old"; fi

# 2. GitHub escalations: table, recommendation, marker, reply by number.
section agents/holmes.md '#### 🛑 ESCALATE' 'The PR waits for Mike to pick an option' holmes
if [ -n "$s" ]; then
  check "$s" "$TABLE" "holmes AC dispute posts the graded table" "holmes — the AC dispute comment lost the Option | Pros | Cons | Grade table"
  check "$s" 'then one or two sentences naming your recommendation' "holmes AC dispute puts the recommendation after the table" "holmes — the AC dispute lost the recommendation after the table"
  check "$s" '<!-- holmes-ac-dispute -->' "holmes AC dispute keeps its marker" "holmes — the AC dispute comment lost <!-- holmes-ac-dispute -->"
  check "$s" 'reply with just the option number' "holmes AC dispute still takes a numbered reply" "holmes — the AC dispute no longer lets Mike reply with a number"
fi

section agents/lestrade.md '**If step 4.5 flagged' '### 8. Report' lestrade
if [ -n "$s" ]; then
  check "$s" "$TABLE" "lestrade oversized unit posts the graded table" "lestrade — the oversized-unit comment lost the Option | Pros | Cons | Grade table"
  check "$s" 'then one or two sentences naming your recommendation' "lestrade oversized unit puts the recommendation after the table" "lestrade — the oversized-unit escalation lost the recommendation after the table"
  check "$s" '<!-- lestrade-oversized-unit -->' "lestrade oversized unit keeps its marker" "lestrade — the oversized-unit comment lost <!-- lestrade-oversized-unit -->"
  check "$s" 'reply with a number' "lestrade oversized unit still takes a numbered reply" "lestrade — the oversized-unit escalation no longer lets Mike reply with a number"
fi

# 3. Local-mode rubric dispute.
section references/holmes/local-review.md '**🛑 Rubric dispute**' '**Follow-ups are reported' local-review
if [ -n "$s" ]; then
  check "$s" 'Option, Pros, Cons, and Grade' "local rubric dispute uses the graded table" "local-review — the rubric dispute no longer uses the Option, Pros, Cons, and Grade table"
  check "$s" 'then one or two sentences naming your recommendation' "local rubric dispute puts the recommendation after the table" "local-review — the rubric dispute lost the recommendation after the table"
  check "$s" 'through `AskUserQuestion`' "local rubric dispute is written for AskUserQuestion" "local-review — the rubric dispute no longer names AskUserQuestion"
fi

# 4. Watson's blocked-fork comment in the pipeline.
section references/watson/board-mode-pipeline.md '#### If a fork blocks you' 'Then move the item' board-mode-pipeline
if [ -n "$s" ]; then
  check "$s" 'one graded table (Option, Pros, Cons, Grade)' "watson blocked fork uses the graded table" "board-mode-pipeline — the blocked-fork comment lost the graded table"
  check "$s" 'then a short recommendation' "watson blocked fork carries a recommendation" "board-mode-pipeline — the blocked-fork comment lost its recommendation"
fi

# 5. The develop skill's format section.
section skills/develop/SKILL.md '**Format when presenting options.**' '**What happens next depends on your lane.**' develop
if [ -n "$s" ]; then
  check "$s" 'After the table, one or two sentences name the recommendation, its grade, and its reason' "develop puts the recommendation after the table" "develop — the format lost the recommendation after the table"
  check "$s" 'Show the table in the reply first, even a sub-agent'"'"'s, whose hand-back the human never sees' "develop shows a relayed table in the reply first" "develop — a relayed table no longer goes in the reply before the question"
  check "$s" 'Never name an option the reply does not show' "develop bans a label for options the reply does not show" "develop — lost 'Never name an option the reply does not show'"
fi

# 6. Orchestrate brings every returned decision home through AskUserQuestion.
section skills/orchestrate/SKILL.md '**Decisions come home through' '- **You never do the work' orchestrate
if [ -n "$s" ]; then
  check "$s" 'Put each one to the human through `AskUserQuestion`' "orchestrate puts each decision through AskUserQuestion" "orchestrate — the decisions bullet no longer routes them through AskUserQuestion"
  check "$s" 'show it in the reply, just above the call' "orchestrate shows the agent's table in the reply before the call" "orchestrate — the agent's options table no longer goes in the reply before the call"
  check "$s" 'with its grades and recommendation' "orchestrate shows the table with its grades and recommendation" "orchestrate — the shown table lost its grades and recommendation"
  check "$s" 'Never ask with a label for options the reply does not show' "orchestrate bans a label for options the reply does not show" "orchestrate — lost 'Never ask with a label for options the reply does not show'"
  for kind in 'fork' 'rubric dispute' 'questions only the human can settle' 'never as prose' 'grade' 'warning' 'recommended option first'; do
    check "$s" "$kind" "orchestrate decisions bullet names: $kind" "orchestrate — the decisions bullet lost: $kind"
  done
fi
section skills/orchestrate/SKILL.md '- **The human sees only your reply text.**' '- **Failures surface verbatim.**' orchestrate
if [ -n "$s" ]; then
  for kind in 'hand-back, peer message, task notification, and tool output is invisible' 'the options with their grades, the findings, the reasons, the risks, and the test results' 'No sentence count caps it' 'Never paste the raw transcript'; do
    check "$s" "$kind" "orchestrate visibility bullet names: $kind" "orchestrate — the visibility bullet lost: $kind"
  done
fi
if grep -Fq 'two or three sentences' "$ROOT/skills/orchestrate/SKILL.md"; then
  bad "orchestrate — a sentence count caps the relay of a hand-back again"
else
  ok "orchestrate sets no sentence count on a relayed hand-back"
fi
if grep -Fq 'Relay them to the user untouched' "$ROOT/skills/orchestrate/SKILL.md"; then
  bad "orchestrate — forks are relayed untouched as prose again"
else
  ok "orchestrate no longer relays forks as prose"
fi

section skills/git-commit/SKILL.md '## Committing and pushing' '**Run it as a plain git line' git-commit
gc="$s"
section skills/orchestrate/SKILL.md '### Direct-mode work comes back committed' '## The brief' orchestrate
oc="$s"
APPROVAL_PL='
  next if $ARGV =~ m{/testdata/};
  (my $t = $_) =~ s/\s+/ /g;
  for my $s (split /(?<=[.!?])\s+/, $t) {
    print "$ARGV: $s\n" if $s =~ /"Commit it"|\bCommit it\b.*\bpick\b|"Not yet"|approves exactly those actions|typed prompts? (?:count|approves?)|never approves a release|only prompt for its commit|commit question|\b(?:the|a) commit offer|\bapprov\w*\b[^.]*\b(?:covers?|includes?|extends? to)\b[^.]*\bpush|\b(?:typed|types|prompt)\b[^.]*\bapproves?\b|\bapproves? (?:(?:a|the|one|each|every|its|that) )?(?:commit|push|release)|\bpick\b[^.]*\b(?:approv|cover)\w*[^.]*\bpush|\bpush of (?:that|its|the) commit/i;
  }
  close ARGV'
for fixture in 'A "Commit it" pick approves one commit.' 'A pick approves the commit and the push of that commit.' 'A prompt the human types that names commit approves exactly those actions.' 'Ask the commit question alone.' 'Only the human'"'"'s own typed prompts count.' 'A pick never approves a release.' 'A commit approval also covers the push.' 'A typed request approves a release.' 'A prompt the human types approves a commit.'; do
  [ -n "$(printf '%s' "$fixture" | perl -0777 -ne "$APPROVAL_PL")" ] && ok "the approval check flags: $fixture" || bad "the approval check misses: $fixture"
done
for fixture in 'The orchestrator takes the uncommitted tree from there.' 'Board-mode development commits and pushes unattended.' 'The human picks them.' 'Holmes approves the PR when every criterion is met.' 'Pick a branch, then push it.' 'The pipeline never waits for approval: board dispatch is the approval.'; do
  [ -z "$(printf '%s' "$fixture" | perl -0777 -ne "$APPROVAL_PL")" ] && ok "the approval check passes: $fixture" || bad "the approval check flags a clean line: $fixture"
done
restated="$(shipped '*.md' '*.txt' | (cd "$ROOT" && xargs -0 perl -0777 -ne "$APPROVAL_PL"))"
restated="$restated$(printf '%s' "$RULES_TEXT" | perl -0777 -ne "$APPROVAL_PL" | sed 's|^-: |session rules: |')"
if [ -z "$restated" ]; then ok "no shipped text or session rule restates core's commit approval"; else bad "core's commit approval is restated in: $restated"; fi

for f in agents/watson.md agents/watson-direct.md; do
  joined="$(tr '\n' ' ' < "$ROOT/$f" | tr -s ' ')"
  check "$joined" 'the full `git status --short --untracked-files=all` output of the tree' "$f hands back the whole status list" "$f — the hand-back no longer carries the full git status list"
  check "$joined" 'never trimmed to your own file list' "$f hands back the status list untrimmed" "$f — no longer says the status list is never trimmed to its own file list"
  check "$joined" '**Direct mode commits as the work goes, and pushes nothing.**' "$f commits as the work goes and pushes nothing" "$f — no longer says Direct mode commits as the work goes and pushes nothing"
  check "$joined" 'The orchestrator takes the committed work from there.' "$f leaves the committed work to the orchestrator" "$f — no longer says the orchestrator takes the committed work"
  check "$joined" 'A green run is followed by one push and then the merge-approval question, unless the human already said how the branch lands. A red run comes back to you as a bounded fix, and the final run repeats. These still ask the human: a rebasing pull, a release, a history rewrite, a branch reset, a remote-tracking ref update, `gh alias set`, and a default-branch API write.' "$f states the push after a green run and what still asks" "$f — no longer states the one push after a green run and which actions still ask"
  [[ $joined == *'The orchestrator takes the uncommitted tree from there.'* ]] && bad "$f — still leaves an uncommitted tree to the orchestrator" || ok "$f leaves no uncommitted tree to the orchestrator"
done
[ -n "$gc" ] && check "$gc" 'Every main-session commit and every ordinary push runs with no question, on any branch, the default branch included.' "git-commit states the auto commit and push rule" "git-commit — no longer says every main-session commit and ordinary push runs with no question"
[ -n "$gc" ] && check "$gc" 'onto a branch other than the default branch, a parallel unit'"'"'s landing included.' "git-commit lets a feature-branch merge run with no question" "git-commit — no longer says a merge onto a non-default branch runs with no question"
[ -n "$gc" ] && check "$gc" 'These still ask the human: - a pull that rebases, which asks as a history rewrite - a release, a history rewrite and a branch reset - a remote-tracking ref update, `gh alias set`, and a write to the default branch through the GitHub API' "git-commit keeps core's still-asking list" "git-commit — the still-asking list no longer matches core's"
[ -n "$oc" ] && check "$oc" "read the tree itself, never only the report's file list" "orchestrate reads the tree, not the report's file list" "orchestrate — no longer reads the tree itself rather than the report's file list"
check "$RULES_TEXT" 'During development Watson and the orchestrator commit as the work goes, and push nothing until the end.' "the session rules commit as the work goes and push at the end" "session rules — no longer say Watson and the orchestrator commit as the work goes and push nothing until the end"

GC_ALL="$(tr '\n' ' ' < "$ROOT/skills/git-commit/SKILL.md" | tr -s ' ')"
check "$GC_ALL" 'A push that forces or deletes remote refs (`--force`, `-f`, a `+` refspec, `--mirror`, `--delete`, `-d`, a `:branch` refspec, `--prune`) is refused outright.' "git-commit keeps force push blocked in every lane" "git-commit — lost the rule that a push that forces or deletes is refused outright"
PU_ALL="$(tr '\n' ' ' < "$ROOT/skills/orchestrate/references/parallel-units.md" | tr -s ' ')"
README_ALL="$(tr '\n' ' ' < "$ROOT/README.md" | tr -s ' ')"
check "$PU_ALL" '**These still ask the human:** - a pull that rebases, which asks as a history rewrite - a release, a history rewrite and a branch reset - a remote-tracking ref update, `gh alias set`, and a write to the default branch through the GitHub API' "parallel-units keeps core's still-asking list" "parallel-units — the still-asking list no longer matches core's"
check "$README_ALL" 'These still ask you: a rebasing pull, a release, a history rewrite, a branch reset, a remote-tracking ref update, `gh alias set`, and a default-branch API write.' "README keeps core's still-asking list" "README — the still-asking list no longer matches core's"

# The default-branch merge rule of workbench-core 0.76.0: each part of the one
# full statement in git-commit, then each file's pointer or short version.
[ -n "$gc" ] && check "$gc" '**Merging into the default branch.** This is the one full statement of the rule, and other files point here. It covers Mike'"'"'s interactive sessions only.' "git-commit scopes the merge rule to Mike's interactive sessions" "git-commit — the merge rule no longer says it covers Mike's interactive sessions only"
[ -n "$gc" ] && check "$gc" '**A direct repository** is one where no ruleset and no classic branch protection requires a pull request on the default branch, or one with no remote. There a pull request merge, a local merge, a pull that does not rebase, and a push of another branch onto the default branch run with no question. This holds too in a turn that a sub-agent'"'"'s report or another session opened.' "git-commit lets every merge into a direct repository's default branch run with no question" "git-commit — no longer defines a direct repository, or no longer lets its merges run with no question"
[ -n "$gc" ] && check "$gc" '**There a pull request merge runs free only by number or URL:** `gh pr merge <n>`, `gh pr merge <url>`, or `gh pr merge -R <owner/repo> <n>`.' "git-commit names the free pull request merge forms" "git-commit — no longer names the free pull request merge forms"
[ -n "$gc" ] && check "$gc" '**A repository that requires a pull request** refuses a local merge and a branch push into the default branch. Work lands through a pull request, and each merge needs Mike'"'"'s request or pick. A ruleset of type `pull_request` or `merge_queue` requires a pull request.' "git-commit lands through a pull request where one is required" "git-commit — no longer refuses a local merge where a pull request or merge queue is required"
[ -n "$gc" ] && check "$gc" '**Rules that cannot be read** make the session ask.' "git-commit asks when the rules cannot be read" "git-commit — no longer asks when the repository's rules cannot be read"
[ -n "$gc" ] && check "$gc" 'GitHub'"'"'s "protected" flag alone decides nothing, because rules that only block deletion and force pushes set it too.' "git-commit does not read the protected flag alone" "git-commit — no longer says the protected flag alone decides nothing"
[ -n "$gc" ] && check "$gc" '**These merges still ask:** `gh pr merge` with no number or URL, `gh pr merge` by branch name, `gh pr merge --admin`, a merge through `gh api`, and a line that also changes a remote or the git or gh configuration. `--auto` keeps its permission prompt.' "git-commit keeps the merges that still ask" "git-commit — the list of merges that still ask no longer matches core's"
[ -n "$gc" ] && check "$gc" '**A prompt in which Mike says not to merge, or to wait, holds the landing**, in a direct repository too. Merge nothing until he says to.' "git-commit holds a landing when Mike says not to merge or to wait" "git-commit — no longer holds a landing when Mike says not to merge or to wait"
[ -n "$gc" ] && check "$gc" '**A sub-agent, a top-level agent run, a `-p` run, the pipeline and a scheduled run merge nothing into a default branch.**' "git-commit keeps every unattended lane from merging into a default branch" "git-commit — no longer says a sub-agent, an agent run, a -p run, the pipeline and a scheduled run merge nothing into a default branch"
[ -n "$gc" ] && check "$gc" 'When Mike has not said how a feature branch lands, ask him once whether it lands through a pull request or a local merge. In a direct repository the branch then lands with no second question. Where a pull request is required, offer no local merge.' "git-commit asks the merge-approval question once" "git-commit — the merge-approval question no longer asks once, lands with no second question, and offers no local merge where a pull request is required"
check "$README_ALL" 'In a repository where no ruleset or classic protection requires a pull request on the default branch, or one with no remote, the merge then runs with no second question, unless you said not to merge or to wait. Where a pull request is required, no local merge is offered, and each merge needs your request or pick. Sub-agents, agent runs, `-p` runs, the pipeline and scheduled runs merge nothing into a default branch. The full merge rule is in `skills/git-commit/SKILL.md`.' "README states the short merge rule and points to git-commit" "README — the short merge rule or its pointer to git-commit changed"
check "$PU_ALL" '**A merge into the default branch follows the rule in `/workbench-dev-team:git-commit`.** No unit lands there.' "parallel-units points to git-commit for the merge rule" "parallel-units — no longer points to git-commit for the merge rule"
DEV_ALL="$(tr '\n' ' ' < "$ROOT/skills/develop/SKILL.md" | tr -s ' ')"
check "$DEV_ALL" 'A merge into the default branch follows the rule in `/workbench-dev-team:git-commit`.' "develop points to git-commit for the merge rule" "develop — no longer points to git-commit for the merge rule"
OG_ALL="$(tr '\n' ' ' < "$ROOT/skills/orchestrate-github/SKILL.md" | tr -s ' ')"
check "$OG_ALL" '`gh pr merge <n>` — the human asked for this merge. Ask only when the request leaves the repo or PR open, then merge as `/workbench-dev-team:git-commit` says.' "orchestrate-github merges on the human's request as git-commit says" "orchestrate-github — the merge row no longer answers the human's request as git-commit says"
check "$OG_ALL" 'when the human asked for a pull request or picks one at the merge-approval question. That question is asked only when the human has not said how the branch lands.' "orchestrate-github asks the merge-approval question only when the human has not said" "orchestrate-github — Opening a PR no longer asks the merge-approval question only when the human has not said how the branch lands"
check "$README_ALL" 'A pull request merge and a merge into the default branch are never delegated to agents, and run as the commit rules below say.' "README points merges to the commit rules" "README — a merge into the default branch no longer runs as the commit rules say"

# The old claim that every merge into the default branch asks, or needs a
# request or pick. A sentence about an older core may still say so.
OLD_MERGE_PL='
  (my $t = $_) =~ s/\s+/ /g;
  for my $s (split /(?<=[.!?])\s+/, $t) {
    next if $s =~ /\bolder core\b/i;
    print "$ARGV: $s\n" if $s =~ /merge or pull into the default branch|\b(?:merges?|merging) into the default branch,? (?:still |always )?(?:asks?|(?:needs?|requires?) (?:an? |your |Mike\x27s |the human\x27s |his )?(?:explicit )?(?:approval|request|pick))\b|\bevery merge into the default branch\b|\bmerges? into the default branch\b[^.]*\b(?:only (?:on|by|with|after)|stays?|remains?)\b[^.]*\b(?:request|pick|decision)\b|\bpull request merge\b[^.]*\bonly (?:on|by|with|after)\b[^.]*\b(?:request|pick)\b/i;
  }
  close ARGV'
for fixture in 'These still ask the human: a merge or pull into the default branch, a rebasing pull.' 'What stays gated, such as a force push or a merge into the default branch, still asks or is refused.' 'A merge into the default branch asks.' 'Merges into the default branch always ask.' 'Every merge into the default branch needs approval.' $'Every merge into the\ndefault branch needs approval.' 'A merge into the default branch happens only on your explicit request or your pick.' "A merge into the default branch stays Mike's decision, made by his request or his pick." 'A pull request merge and a merge into the default branch happen only on your explicit request.' 'An older core asks before every merge into the default branch. A merge into the default branch still asks.' 'A merge into the default branch requires approval.' 'A merge into the default branch needs your approval.' "A merge into the default branch needs Mike's request or pick." 'Merging into the default branch needs a pick.'; do
  [ -n "$(printf '%s' "$fixture" | perl -0777 -ne "$OLD_MERGE_PL")" ] && ok "the old merge check flags: $fixture" || bad "the old merge check misses: $fixture"
done
for fixture in 'A merge into the default branch follows the rule in `/workbench-dev-team:git-commit`.' 'These still ask the human: a rebasing pull, a release.' 'The merge rule holds from workbench-core 0.76.0, and an older core asks before every merge into the default branch.' "Where a pull request is required, each merge needs Mike's request or pick." "Work lands through a pull request, and each merge needs Mike's request or pick." 'A pull request merge and a merge into the default branch are never delegated to agents, and run as the commit rules below say.'; do
  [ -z "$(printf '%s' "$fixture" | perl -0777 -ne "$OLD_MERGE_PL")" ] && ok "the old merge check passes: $fixture" || bad "the old merge check flags a clean line: $fixture"
done
old_merge="$(shipped '*.md' '*.txt' | (cd "$ROOT" && xargs -0 perl -0777 -ne "$OLD_MERGE_PL"))"
old_merge="$old_merge$(printf '%s' "$RULES_TEXT" | perl -0777 -ne "$OLD_MERGE_PL" | sed 's|^-: |session rules: |')"
if [ -z "$old_merge" ]; then ok "no shipped text or session rule says every merge into the default branch asks or needs a request or pick"; else bad "every merge into the default branch still asks in: $old_merge"; fi
GATE_PL='
  next if $ARGV =~ m{/testdata/};
  (my $t = $_) =~ s/\s+/ /g;
  for my $s (split /(?<=[.!?])\s+/, $t) {
    print "$ARGV: $s\n" if $s =~ /lands before (?:any|its first) push|\basks? how (?:the|a|it)\b[^.]{0,30}\blands\b|landing question|push (?:to|of) the default branch,? (?:unless|except|runs with no question only)|push to the default branch will ask|commit guard refuses (?:your (?:commit|push)|both|every (?:commit|push)|(?:a|the) sub-agent.s (?:commit|push))|(?:your|its) commit and (?:your |its )?push are refused|does not commit, merge, or push|commits, merges, and pushes nothing|every push still asks|\bcommits? nothing\b/i;
  }
  close ARGV'
for fixture in 'Ask how the feature branch lands before any push of it.' 'Then it asks how the feature branch lands.' 'These still ask: a push to the default branch, unless all its commits came from a green run.' 'So a push to the default branch will ask the human.' "workbench-core's commit guard refuses your commit and your push." 'You are a sub-agent, so your commit and push are refused.' 'A sub-agent does not commit, merge, or push, and never asks to.' 'A sub-agent commits, merges, and pushes nothing.' 'Every push still asks the human.' 'A sub-agent provisions nothing and commits nothing.'; do
  [ -n "$(printf '%s' "$fixture" | perl -0777 -ne "$GATE_PL")" ] && ok "the gate check flags: $fixture" || bad "the gate check misses: $fixture"
done
for fixture in 'The main session commits the tree after a green run, and pushes it, with no question.' 'A merge or pull into the default branch still asks.' 'A push that forces or deletes remote refs is refused outright.' 'The orchestrator takes the uncommitted tree from there.' 'The pipeline never merges a pull request.' "The commit guard refuses every force push outright." "The commit guard refuses a sub-agent's \`gh pr merge\`."; do
  [ -z "$(printf '%s' "$fixture" | perl -0777 -ne "$GATE_PL")" ] && ok "the gate check passes: $fixture" || bad "the gate check flags a clean line: $fixture"
done
gated="$(shipped '*.md' '*.txt' | (cd "$ROOT" && xargs -0 perl -0777 -ne "$GATE_PL"))"
gated="$gated$(printf '%s' "$RULES_TEXT" | perl -0777 -ne "$GATE_PL" | sed 's|^-: |session rules: |')"
if [ -z "$gated" ]; then ok "no shipped text or session rule asks before, or refuses, a plain commit or an ordinary push"; else bad "a plain commit or push is still gated in: $gated"; fi
check "$PU_ALL" 'run `git merge --squash <unit branch>`. It stages the unit'"'"'s changes in the feature branch'"'"'s working tree and makes no commit.' "parallel-units lands a unit with git merge --squash" "parallel-units — a unit no longer lands with git merge --squash <unit branch>"
check "$PU_ALL" '**Each unit lands as one commit.**' "parallel-units lands each unit as one commit" "parallel-units — lost 'Each unit lands as one commit'"
if [[ $PU_ALL == *'**Commit each landing right away.**'*'**Tear each unit down after its landing commit, unasked.**'*'`git diff --no-renames --name-only HEAD...<unit branch>`'*'`git diff --quiet <unit branch> HEAD -- <those paths>`'*'`git branch -D <unit branch>`'*'**Push once the run comes back green.**'* ]]; then
  ok "parallel-units tears each unit down after its landing commit, checking the committed HEAD with a --no-renames name list before git branch -D, and pushes once after the green run"
else
  bad "parallel-units — teardown no longer follows the landing commit, the --no-renames name list and the committed-HEAD check no longer come before git branch -D, or the one push no longer follows the green run"
fi
check "$PU_ALL" 'So keep its worktree, unit branch and database until its landing commit exists.' "parallel-units keeps each unit until its landing commit" "parallel-units — no longer keeps each unit until its landing commit"
check "$PU_ALL" 'Run `-D` only when the check above exits 0, with no exception.' "parallel-units deletes a unit branch only on a clean check" "parallel-units — git branch -D no longer depends only on the check exiting 0"
check "$PU_ALL" '**On any difference, keep the unit branch.** Report it in one line that names the branch and the differing paths.' "parallel-units keeps the branch on any difference" "parallel-units — no longer keeps the unit branch on any difference"
if [[ $PU_ALL == *'is expected'* ]]; then bad "parallel-units — calls a difference expected again, which reads as license to run -D"; else ok "parallel-units calls no check difference expected"; fi
if [[ $PU_ALL == *'tear each unit down right after its squash'* ]]; then bad "parallel-units — tells the session to tear a unit down right after its squash again"; else ok "parallel-units never tears a unit down right after its squash"; fi
NOPATH_PL='
  my $t = $_;
  my @cmds;
  push @cmds, $1 while $t =~ /`([^`\n]+)`/g;
  push @cmds, split /\n/, $1 while $t =~ /^[ \t]*```[^\n]*\n(.*?)^[ \t]*```/msg;
  for my $c (@cmds) {
    for my $seg (split /\s*(?:&&|\|\||;|\|)\s*/, $c) {
      next unless $seg =~ /^\s*git((?:\s+-[Cc]\s+\S+|\s+--?[\w-]+(?:=\S+)?)*)\s+commit(?=\s|$)(.*)$/;
      my @w = $2 =~ /(<[A-Za-z][^<>]*>|"(?:[^"\\]|\\.)*"|\x27[^\x27]*\x27|\S+)/g;
      my $bad = "";
      for (my $i = 0; $i < @w && !$bad; $i++) {
        my $a = $w[$i];
        next if $a eq "*" || $a =~ /^\d*[<>]/ && $a !~ /^<[A-Za-z]/;
        if ($a eq "--" || $a =~ /^--(?:only|include|patch|pathspec-from-file)(?:=|$)/) { $bad = $a; last }
        if ($a =~ /^--(?:message|file|reuse-message|reedit-message|author|date|cleanup|fixup|squash|trailer|template)$/) { $i++; next }
        next if $a =~ /^--/;
        if ($a =~ /^-(\w+)$/) {
          my @l = split //, $1;
          for my $k (0 .. $#l) {
            if ($l[$k] =~ /[poi]/) { $bad = $a; last }
            if ($l[$k] =~ /[mFCct]/) { $i++ if $k == $#l; last }
          }
          next;
        }
        $bad = $a;
      }
      print "$ARGV: $seg\n" if $bad ne "";
    }
  }
  close ARGV'
for fixture in 'Run `git commit -m x src/a.ts`.' 'Run `git -C /r commit -- a.txt`.' 'Run `git commit -p`.' 'Run `git commit --only -m x a`.' "Run \`git commit -m 'x' ':(exclude)a'\`."; do
  [ -n "$(printf '%s' "$fixture" | perl -0777 -ne "$NOPATH_PL")" ] && ok "the no-path check flags: $fixture" || bad "the no-path check misses: $fixture"
done
for fixture in 'Run `git commit -m "fix: x."`.' 'Run `git -C <repo> commit -F <absolute path>`.' 'Run `git -c user.name=x commit -am x`.' 'Rule `git commit *`.'; do
  [ -z "$(printf '%s' "$fixture" | perl -0777 -ne "$NOPATH_PL")" ] && ok "the no-path check passes: $fixture" || bad "the no-path check flags a clean line: $fixture"
done
pathy="$(shipped '*.md' | (cd "$ROOT" && xargs -0 perl -0777 -ne "$NOPATH_PL"))"
pathy="$pathy$(printf '%s' "$RULES_TEXT" | perl -0777 -ne "$NOPATH_PL" | sed 's|^-: |session rules: |')"
if [ -z "$pathy" ]; then ok "no git commit command in shipped Markdown or the session rules names a path or picks hunks"; else bad "a git commit command names paths or picks hunks: $pathy"; fi
[ -n "$gc" ] && check "$gc" 'A sub-agent may commit and push, and never asks to.' "git-commit lets a sub-agent commit and push, and bars it from asking to" "git-commit — lost 'A sub-agent may commit and push, and never asks to.'"
[ -n "$gc" ] && check "$gc" '**No lane asks before a plain commit or an ordinary push.**' "git-commit asks before no plain commit or ordinary push" "git-commit — lost 'No lane asks before a plain commit or an ordinary push.'"

# 8a. A sub-agent never asks to commit, and no report template invites one.
check "$(tr '\n' ' ' < "$ROOT/agents/watson.md" | tr -s ' ')" 'Your report never asks to commit and never invites a commit' "watson's Direct-mode report never invites a commit" "watson — the Direct-mode report no longer says it never invites a commit"
check "$(tr '\n' ' ' < "$ROOT/skills/develop/SKILL.md" | tr -s ' ')" 'The report never asks to commit and never invites a commit' "develop's sub-agent report never invites a commit" "develop — the sub-agent hand-back no longer says it never invites a commit"
check "$RULES_TEXT" 'A sub-agent may commit and push, never asks to, and never merges.' "the session rules bar a sub-agent from asking to commit" "session rules — lost 'never asks to' for sub-agents"
invite="$(shipped 'agents/*.md' 'skills/*.md' | (cd "$ROOT" && xargs -0 perl -0777 -ne '
  (my $t = $_) =~ s/\s+/ /g;
  print "$ARGV: $1\n" while $t =~ /((?:shall|should|may|can) I commit|want me to commit|ready to (?:be )?commit|say the word and I\S* commit)/gi;
  close ARGV'))"
if [ -z "$invite" ]; then ok "no agent or skill text invites a commit"; else bad "text invites a commit: $invite"; fi

for f in skills/git-commit/SKILL.md README.md; do
  check "$(tr '\n' ' ' < "$ROOT/$f" | tr -s ' ')" 'never asks about committing or pushing' "$f: Board mode never asks about committing or pushing" "$f — no longer says Board mode never asks about committing or pushing"
done
check "$RULES_TEXT" 'never asks about committing or pushing' "the session rules: Board mode never asks about committing or pushing" "session rules — no longer say Board mode never asks about committing or pushing"
check "$(tr '\n' ' ' < "$ROOT/skills/develop/SKILL.md" | tr -s ' ')" 'The pipeline never asks about committing or pushing, and never waits for approval' "develop: the pipeline never asks or waits" "develop — the pipeline lane no longer says it never asks or waits"
index_text="$(cat "$ROOT/references/watson/board-mode-pipeline.md"; awk '/^## Board mode/{f=1} /^## Rules/{f=0} f' "$ROOT/agents/watson.md")"
if printf '%s' "$index_text" | grep -Eqi 'AskUserQuestion|Commit it|approval to (commit|push)|wait for .*approv'; then
  bad "a Board-mode path asks, offers, or waits for commit or push approval"
else
  ok "no Board-mode path asks, offers, or waits for commit or push approval"
fi
[ -n "$gc" ] && check "$gc" 'as the mechanical backstop' "git-commit keeps the permission prompt as the backstop" "git-commit — the permission prompt is no longer the backstop"
[ -n "$oc" ] && check "$oc" 'Watson commits his Direct-mode work on the brief'"'"'s branch' "orchestrate has Watson commit his Direct-mode work" "orchestrate — no longer says Watson commits his Direct-mode work on the brief's branch"

# 9. The README names every lint script, with the right count.
lints=()
while IFS= read -r -d '' p; do lints+=("$p"); done < <(shipped '*lint-*.sh')
words=(zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty)
n=${#lints[@]}
# Scoped to the lint bullet: other README paragraphs name some lints too, and
# would hide a script dropped from the list.
section README.md '**`lint-*.sh`**' 'Every script sandboxes itself' README
if [ -n "$s" ]; then
  check "$s" "**\`lint-*.sh\`** — ${words[$n]:-$n} scripts" "README counts $n lint scripts" "README — the lint count is not '${words[$n]:-$n} scripts'"
  for p in "${lints[@]}"; do
    check "$s" "\`$p\`" "README lint list names $p" "README — the lint list does not name $p"
  done
fi

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
