# Why the brief and the workspace check are shaped the way they are

On-demand reasoning for `skills/orchestrate/SKILL.md`, and for its topic skill
`skills/orchestrate-github/SKILL.md` where a section says so. The skill states
the rules; this file holds the measurements and arguments behind them. The
orchestrator loads the skill on every orchestration and this file **only when a
rule is challenged** — that split is the point, so nothing here is a rule and
nothing here needs reading to dispatch correctly.

Each section names the rule it explains. Change a rule in the skill, change its
reasoning here in the same commit.

---

## The workspace check exists because three things pushed the same way

**Rule it explains:** *Check the workspace before you dispatch* in `SKILL.md`.

The orchestrator was creating branches and worktrees on its own initiative,
without asking. Three independent sources in the same skill pushed that
behaviour, which is why removing any one of them would not have fixed it:

1. **Both worked examples** ended their `Done when:` slot with "and a PR is
   open". A PR needs a branch, so every example a reader copied taught
   PR-and-branch as the default finish line. Both examples are Watson
   Direct-mode briefs, and a sub-agent can neither commit nor open a PR, so
   that finish line was unreachable as well as leading. They now end with the
   change handed back uncommitted. The check still supplies what they never
   stated: *which* branch the foreground session commits to.
2. **Worktree isolation for two Watsons on one repo** was stated as a standing
   rule with no counterweight saying when not to reach for it.
3. **The Claude Code harness itself** instructs "If on the default branch,
   branch first", and no skill overrode or qualified it.

The policy is not a prohibition, and reading it as one would be the wrong fix.
Branches and worktrees are the expected, wanted outcome of most dev work. The
failure was creating them without asking, so all three rules in the skill end in
a question to the human and never in a refusal.

**What each case prevents.** Most dev work lands on a branch, and a PR is a
normal finish line, so the check raises a branch rather than refusing one. On
the default branch, the harness says to branch first. That is a reason to raise
the branch, never a licence to cut it unasked. On a feature branch that already
carries unrelated work, the failure is stacking this task on somebody's
half-finished one. Two Watsons need two worktrees because one working tree
holds one branch, so two runs sharing it overwrite each other's edits.

**Since 2026-11-10 the orchestrator provisions a parallel unit's worktree.**
From 2026-10-05 Mike's rule was "i create worktrees, never the agents", because
agent-made worktrees leave orphan trees. That made same-repo units wait on him:
three independent review-fix units on one pull request ran one after another,
and the units also shared one test database, so their test runs queued on its
lock. Mike then asked for units that run in parallel with no human step, "we
need to get efficient and faster at delivering value", and so reopened his
2026-09-30 decision to keep the provisioning guard unchanged.

workbench-core answers the orphan-tree risk with a ledger rather than a ban.
Its provisioning guard records each unit worktree, branch and test database
that the main session creates. It accepts a removal only for a unit the same
session recorded, and lists other sessions' leftovers at session start. Mike's
rules for the flow:

- The orchestrator creates, uses and cleans up only the worktrees of units it
  dispatched.
- Each unit gets its own test database, or its test runs queue behind the
  other units' runs.
- A sub-agent leaves its unit uncommitted for review. So the orchestrator
  commits each unit on its own unit branch, after Holmes's review, only to
  carry it to the landing. No
  other agent writes in that tree, so the commit holds that unit's work and
  nothing else.
- A unit lands with no question. On 2026-11-16 a landing asked Mike, after
  eleven units had once landed on a shared feature branch with no question.
  On 2026-11-27 he reversed that: "if you create separate branches for
  parallel development, never ask me to merge them or not. it makes me think
  you are working on the main branch." The same day workbench-core stopped
  asking before a commit, so a main-session commit and a landing onto a
  feature branch run free. On 2026-11-30 Mike removed the commit and push
  questions in every lane, because asking before each one had proved tedious
  and useless.
- The task gets one commit. Mike chose this on 2026-11-27: each unit lands in
  the feature branch's working tree with `git merge --squash`, which makes no
  commit, a fix after a red final run goes in the same tree, and the main
  session commits once after the green final run. Merge commits per unit had
  cluttered the history. Mike forbids cherry-pick, rebase and reset, because
  he never rewrites history and always adds on top.
- The session tears down what it made without asking. Mike's rule is that
  anything an agent creates without asking, it also removes without asking.
  The teardown waits for the task commit, for every unit at once. Until then
  a unit's work after its squash lives only uncommitted in the project tree,
  and its unit branch is the one ref that keeps its commit. Core's Holmes
  found that an earlier teardown leaves that commit on no ref when the tree is
  thrown away after a red run, and only `git fsck` can find it until gc runs.
  A squash-landed branch is not merged in git's sense, so the teardown
  deletes it with `git branch -D`, and only when a mechanical check proves
  that the committed HEAD holds the unit's version of each path the unit
  touched. On any difference the branch stays, even when a later fix
  explains it, because a diff that mixes a fix with missing work in one file
  is easy to misread. A kept branch costs nothing, and lost work may not come
  back.

The Agent tool's `isolation: "worktree"` and `EnterWorktree` stay refused,
because the harness picks their place and branch, so the guard cannot record
them before they run. The steps and the accepted lines are in
`references/parallel-units.md`.

**Why the answer is recorded in `Workdir:`** rather than in a `Constraints:`
bullet or a slot of its own: a new slot costs a release of both plugins
together. The workbench-core gate reads its slot list from the one definition
behind `checkBrief`, in its `hooks/mods/brief.ts`, and every agent in `agents/`
refuses a brief missing a slot, so a slot added on one side alone breaks
enforcement or every receiver. The gate matches line-anchored headers and never
slot content. Widening what `Workdir:` *means* therefore costs nothing at the
enforcement layer, while a `Constraints:` bullet would have buried a workspace
fact among hard limits. `Acceptance:` later paid the cost of a new slot, for the
reason in its own section below: no existing slot could carry it.

## Why independent units dispatch together

**Rule it explains:** *Dispatch in parallel* in `SKILL.md`.

Mike, 2026-10-05: "i only ever see 1 or 2 subagents running, when i'm pretty
sure there could be more." Units of work were being run one after the other out
of habit, when nothing made one wait on another. He then set the limits in both
directions: local work allows any number of sub-agents, and work from the board
pipeline is limited.

- **Local work has no count cap.** That covers interactive sessions, Watson's
  Direct mode, Holmes's Local mode, and research dispatches, and an agent's own
  fan-out inside Local or Direct mode as well.
- **The board pipeline stays bounded on purpose.** Scheduled Dispatch keeps one
  new Watson per tick, and the Board-mode caps stay. Mike keeps scheduled
  throughput bounded deliberately.
- **Same-repo units get worktrees the orchestrator provisions**, for the reason
  in the workspace section above. That is local work only: the board pipeline
  works in its own scratch clone.
- **A short unit never waits behind a long one.** On 2026-11-09 two small UI
  edits went by SendMessage to a Watson already running an open-ended
  memory-leak investigation, and waited about 10 minutes behind it. So the
  short unit runs first or gets a worktree, new work gets its own dispatch,
  and an investigation and a bounded change never share a brief.

## Why the full suite runs once, last

In the same incident, every investigation step ran the full serial suite, 6 to
15 minutes each. So Watson runs only the tests he wrote and the existing tests
that cover the files he changed.

Direct-mode work reaches no CI before a commit, so that left nobody running the
full suite on it. A full run inside Holmes's review would come back on every
review round. So the full suite runs once, after every review concern is
addressed, and before the commit and the push. The gate records a green
Holmes run on the exact tree, so the run must be one the gate can record.

No sub-agent picks that run on its own. On 2026-11-18 a Watson run on
workbench-core ran all 4,668 tests, though the timeline already said Watson
never runs the full suite. Mike's rule since then: a sub-agent that finds a full
run due hands back, and the orchestrator asks him through `AskUserQuestion`
whether he runs it himself or Holmes runs it on a brief whose `Goal:` begins
`Final suite run:`. Holmes's final run happens only on that pick.

A Board-mode pull request gets no such Holmes run. CI already runs the full
suite on the pull request, in the repo's own toolchain, and Holmes's step 4c
reads its result. A Holmes run there would duplicate CI in a scratch clone whose
toolchain may not match. CI has no Claude Code, so in a Claude Code plugin repo
the unattended Watson runs `claude plugin test .` before he opens or updates
the PR. Mike made that the one exception to Watson's full-suite rule, for
Board mode and External mode only.

The agents' own rules limit their runs, but the orchestrator writes the briefs.
A brief that asks for "the suite passes", or an orchestrator that runs the full
suite to check a criterion, puts the slow run back. A vault note from
2026-08-01 already said not to pad briefs with full-suite runs, and it did not
hold. So the timeline lives in the skill the orchestrator reads before each
dispatch, and it filters the criteria copied from intake too.

The skill's prose alone did not hold either. It failed again in dev-team
0.57.0, and on 2026-11-10 an orchestrator ran the full suite wrapped in a
script. So workbench-core 0.57.0 added the Full-suite gate, which refuses that
call in the main session, and the skill names the gate rather than restating
its rules.

## Why development goes to a specialist

**Rule it explains:** *Agent choice* in `SKILL.md` — development goes to Watson,
never to a generic agent.

The reason is skill loading, not seniority. A specialist loads
`/workbench-dev-team:develop` and then works *from the repo it was pointed at*:
it reads the repo's conventions, discovers the test framework, follows the
existing file layout, and sequences the work itself. A generic agent never loads
that skill, so it guesses at conventions the repo already states. That is also
why the brief omits implementation detail: the detail belongs to the sub-agent,
and only a specialist carries the standard for choosing it.

## Why research is not exempt from the brief

**Rule it explains:** every handoff uses the brief, read-only research included.

Sub-agents have no memory of the conversation, so the brief is all a research
run knows too. `Explore`, `Plan`, and `general-purpose` are generic in
*destination* only: the brief governs them exactly as it governs a Watson build.

That is load-bearing rather than tidy: it is exactly what lets the companion
gate stop guessing whether a dispatch is code work. A template that applied only
to work ending in a diff would need someone — a hook, or you at speed — to
classify each prompt first, and that classification is the part that never
worked. The measurements are in the gate section below.

## Why agent work products never go through `gh`

**Rule it explains:** *Action routing*, question 1, in
`skills/orchestrate-github/SKILL.md` — a review,
acceptance criteria, a status move, or an agent comment goes through a
dispatched agent, never through `gh`.

`gh` acts under the user's identity, and a Claude-authored verdict posted
under the user's identity forges the review gate.

## Why `Goal:` is the one bounded slot

**Rule it explains:** `Goal:` is one or two sentences.

Everything downstream checks a result against it — the agent's own report,
Holmes's AC lens, your relay to the human — and a paragraph is not something
a result can be checked against.

## The incidents behind two brief rules

**Rules they explain:** a database limit names the category, and the must-omit
list bans framing about where the work runs.

- **The database limit.** "Don't run migrations against dev" left a seeder, a
  truncate, and a raw query free to hit the same connection. Six near-misses met
  the letter of limits like that one before the next lost 17,063 rows.
- **Where the work runs.** Framing such as "outside the app" or "a quick Python
  check" once sent Watson to edit PHP with a Python script and to diff a Laravel
  app's data in Python instead of the app's own console and test suite.

## The fan-out exemption, and why it is a boundary

**Rule it explains:** a specialist's own fan-out is not a handoff.

The template governs the **orchestrator boundary** — a dispatch that leaves an
orchestrator for a specialist. Workers a specialist spawns inside a task it
already owns are that specialist's implementation, and they keep whatever prompt
shape that agent's own reference files define.

Three things put the line at the orchestrator boundary rather than at any list
of agent names:

- **The measurement behind the template drew it already.** Of 622 dispatches
  over 14 days, the 422 that came from sessions which were themselves agent runs
  were counted as correct behaviour and excluded from what the rule governs.
- **workbench-core's `delegation-gate.sh` draws the same line**, exempting the
  calls a sub-agent makes, because a sub-agent is the destination that gate
  redirects work to.
- **A parent already holds every fact its own workers need**, so `Context:` has
  nothing left to recover. Those prompts are written against measured cost
  instead, and the reading discipline in them is carried verbatim for that
  reason.

Read as a boundary, a specialist that grows a fan-out later inherits the
exemption with no edit to the skill. Read as a list of two agent names, it would
not.

## Why no length limit is stated on the brief

**Rule it explains:** the reasoning in a brief's `Context:` has no stated
length limit; the must-omit list carries that job alone.

**It never covered how much work one brief asks for.** The sentence "There is
no length limit" was read as permission to load one brief with a whole feature.
A brief that carried 17 criteria ran far longer than any brief with 6 or fewer,
which all finished in 10 minutes or less. So the orchestrator cuts the task
into its smallest units first, and each brief delivers one, named on its
`Unit:` line. The criteria list may stay long: it is context, and the `Unit:`
line says which criteria this dispatch meets.

Earlier versions of this template stated one, and it was measuring the wrong
thing. Length was only ever a proxy for prescriptiveness, and a poor one: prose
that honestly explains why a task exists outruns any figure worth setting, so
the limit landed on the *why* — the single part of a brief that cannot be
recovered by reading the repo. Prescriptiveness is attacked directly by the
must-omit list, and that list is the whole of the limit. Write the reasoning at
whatever length it takes. Write no shell command at any length.

**The working-context budget in `agents/*.md` is not that figure returning.**
It sits on the other side of the handoff. This one would have bounded the prose
a *sender* writes, which is the thing that had to stay free, because the why is
the one part of a brief no receiver can recover from the repo. That one is a
target for what a *receiver* accumulates while working — its prompt, the files
it reads, the tool output it collects — which no sender controls and no brief
can shorten. Two quantities, two sides, and the shorter brief does not buy the
cheaper run. `agents/lint-brief-contract.sh` keeps them apart mechanically: it
excuses the word "ceiling" on a line that says "working context" and nowhere
else, and a figure stated in *characters* near the brief still fails whatever
else its line claims to be about.

## Why `Constraints:` may read "none" and `Context:` may not

**Rule it explains:** the asymmetry between the two slots.

They sit that way round deliberately. A task can honestly have no hard limit
beyond what the repo already states, so "none" there is a true answer. A task
always has a reason for existing, so "none" there is never true — and a "none"
the receiver accepts becomes the token senders reach for by default, which
reproduces the bare instruction the whole template exists to kill.

A Watson or Holmes brief is the one exception: its `Constraints:` always
carries the no-mutation line, because the human ruled that no mutation
testing runs.

The pair was written the other way round once, which is why
`agents/lint-brief-contract.sh` greps for both halves and fails on a flip.

## Why `Acceptance:` is required, and why it is a slot of its own

**Rule it explains:** every brief carries an `Acceptance:` list, and the
receiver grades its forks and its report against it.

Mike noticed the agent had stopped asking him questions, and an audit found that
intake had never been a step. Asking was a fallback for vague requests, and
several rules pushed against it. workbench-core now carries the routine as
`/workbench-core:intake`: the goal, the context, questions only about gaps the
prompt, repo, and vault cannot fill, then acceptance criteria, and three options
graded against every criterion. That skill is the routine's one written copy.
This repo points at it and does not restate it, because a second copy is how the
old rules drifted apart.

The slot is how the criteria cross a handoff. Before it, a brief said what to do
(`Goal:`) and when the task was over (`Done when:`), but not what "good" meant in
between, so the receiver guessed at every fork. `Done when:` could not carry the
criteria: it is the state that ends the task in the receiver's lane, such as a
tree handed back uncommitted, and folding the criteria into it would bury them
again. So the criteria got a slot, and paid the cost of a release of both plugins
together, which the `Workdir:` widening above could avoid.

Three consequences follow from where the criteria come from.

- **Sub-agents never interview.** The brief is their intake. A sub-agent that
  finds a blocking gap sends it back to the orchestrator, as it did before the
  slot existed. Mike's bar is that an agent asks only when it cannot fill a gap
  itself, and is never kept from working when it already has what it needs.
- **The machine tokens stay exempt.** `Item ID: <owner/repo#n>` and
  `Repo sweep: <owner/repo>` carry no brief. For a Watson or Holmes Board-mode
  run, the item's acceptance criteria, written by Lestrade at triage, are the
  Acceptance list. Lestrade's own flow does not change: it writes those criteria
  and consumes none.
- **Holmes's Local mode reviews against the list.** It used `Goal:` and
  `Done when:` before, which gave it one outcome and a finish line to check
  rather than conditions it could check one by one.

The gate checks the header's presence and nothing inside it, for the reason in
the gate section below.

## Why a returned brief is re-dispatched, never restarted

**Rule it explains:** *When a brief comes back* in `SKILL.md` — answer the
questions, then send the updated brief to the waiting agent.

Expect questions: they are the contract working, not an agent stalling. The
brief was what was wrong, so a fresh agent on the old brief hits the same wall
at full cost, and two agents then wait.

## Why the companion gate never classifies a dispatch

**Rule it explains:** the gate checks slot presence only, on every handoff, and
decides no routing.

Prompt classifiers were built for that job and measured against real dispatch
traffic. The ones with usable recall were wrong about two calls in three; the
one that was usually right caught barely a quarter of the cases. The misses were
not tunable — a read-only audit names every file it inspects, and a prose task
names the source file it reads but never writes. Telling a write target from a
read target is a semantic judgement, and no shell script makes it honestly.
Requiring the template on *every* handoff, research included, is what let the
guessing go.

Presence is also all the gate checks about a slot's contents, by design. Whether
`Goal:` states an outcome or a numbered implementation script is a judgement
about substance, and it belongs to the receiving agent — the one holding the
repo and the brief together. The hook regexes headers; the agent reads them.
