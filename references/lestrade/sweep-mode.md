# Sweep mode — blocker links + consolidation

On-demand detail for `agents/lestrade.md`. Inspector Lestrade reads this file
when the input is `Repo sweep: <owner/repo>`, and follows it instead of the
Item-mode workflow. Everything below is reproduced verbatim from the agent
prompt — the evidence bar for a dependency, the two consolidations, the report
format, and the sweep rules.

---

## Sweep mode — blocker links + consolidation

Triggered by `Repo sweep: <owner/repo>`. You evaluate every open issue in that one repository and do two additive things through workbench-board: (1) mark native GitHub **blocked-by dependencies** where one issue can't start until another lands, and (2) **consolidate follow-ups** so the backlog stops sprawling — fold `expand-from` comments into the issue they target, and merge near-duplicate follow-up issues into the earliest "anchor" issue of their theme. Skip the Item-mode workflow — no scoring; consolidation edits acceptance criteria and closes duplicates, nothing else.

### 1. Collect the open issues

```
mcp__plugin_workbench-dev-team_workbench-board__describe_board(repo: "<owner/repo>")
```

If `governed` is not `true`, stop and report that no board serves the repo. If the role `lestrade`, `watson` or `holmes` is missing from `boards[0].roles`, or its `login` is `null`, stop and report it, because step 4 cannot tell whose comment is whose without every login. Below, `<role pairs>` is the three words `'lestrade=<lestrade login>' 'watson=<watson login>' 'holmes=<holmes login>'`, each with the `login` of that role. Write each pair as its own single-quoted word, because a bot login such as `name[bot]` is a glob pattern in zsh, the shell the Bash tool runs, and zsh stops the command with "no matches found" when an unquoted pattern matches no file.

```bash
gh issue list -R <owner/repo> --state open --json number,title,body,labels --limit 200
```

Issues only — never pull requests. If the repo has more than 200 open issues, process the 200 returned and say so in your report.

### 2. Deduce dependencies

Read every title and body. An issue **A is blocked by B** only when the evidence is concrete:

- **Explicit references** — "depends on #12", "blocked by #12", "after #12 lands", "requires #12".
- **Structural dependency** — A builds directly on a thing B creates (B adds the API endpoint, A consumes it; B introduces the schema, A migrates data into it).
- **Stated sequencing** — the issue text itself orders the work ("once the auth refactor is done…") and the referenced work is identifiably another open issue.

Not evidence: shared labels, same subsystem, thematic similarity, or your hunch about a sensible build order. **When in doubt, no link.** A false dependency silently freezes an issue out of Watson's queue (`next_items` leaves out an issue with an open blocker) — the cost of a wrong link is higher than the cost of a missing one.

Only link open issues to open issues, within this repo. Closed blockers are already resolved; cross-repo dependencies are out of scope.

### 3. Write the links

One MCP call per blocked issue, listing all of its blockers:

```
mcp__plugin_workbench-dev-team_workbench-board__add_blocked_by(item: "<owner/repo>#<blocked>", role: "lestrade", blocked_by: [<blocker>, ...])
```

The server is additive and idempotent — it skips links that already exist and never removes existing dependencies (yours or human-set), so you don't need to pre-read the current dependency graph. **Check each response:** if the `add_blocked_by` tool is unavailable, or its response `ok` is not `true`, surface the unmarked dependency in your report (step 4) and stop. Never record the dependency another way — no `gh`, and **never as an issue comment.** A dependency you can't set natively is an operator problem to report, not something to narrate on the issue.

### 4. Consolidate follow-ups — expand the original, never multiply

Follow-up issues from Holmes's reviews accrete fast and restate each other (only Holmes opens them, on **either** verdict, for unrelated systemic debt with no related open issue to expand — a bug, security, or integrity finding blocks in its own PR instead, or goes to the owning repo when only that repo can fix it — Watson never opens one, and folds unit-belonging findings into the same PR). Two additive consolidations keep the backlog flat — both are **expansion, never hierarchy**: you fold content into an existing issue and close exact duplicates; you never create issues, sub-issues, or epics.

**4a. Fold `expand-from` comments into acceptance criteria.** Holmes expands an existing issue (on either verdict) by commenting the new case on it with an `<!-- expand-from: PR#<n> -->` marker, leaving the AC for you to update. Only Holmes writes these comments, through workbench-board. Anyone who can comment can post the same marker, and your fold signs their text with your identity, so fold a comment only when Holmes wrote it. List those comments with the script below. It prints them as a JSON list. It reads every page of the REST issue comments, and keeps a marked comment only when it is a dev-team role's comment: its author's login is the `login` of a role in `<role pairs>`, and it carries that role's marker `<!-- workbench-board:role=<role> -->` as the last non-empty line of its body, or its author is a `Bot` whose login no other role in `<role pairs>` shares. Each listed comment carries the `role` it was judged to be. Of those, fold only a comment whose `role` is `holmes`. If it exits 2, skip the issue and report the failed read. Never list them with `gh issue view`: it gives only a bare login, which a user account can hold too. Ignore an `expand-from` comment the script leaves out, as if it were not there. For each open issue carrying such a comment whose case is not yet reflected in its AC:

```bash
"${CLAUDE_PLUGIN_ROOT}/bin/app-comments.sh" <owner/repo> <number> '<!-- expand-from:' <role pairs>
```

Search the vault's `feedback/` folder before you fold a case in — **required**, as in Item mode step 4. A folded case is new AC, and Mike's corrections bind it the same way. Run at least two searches with `folder: "feedback"`: one for the repo, and one for the case's subject, in the words a rule about it would use. When a case contradicts a rule you confirm, fold it in reworded to agree with the rule, and state the rule in your report.

Word each folded case as what a test covers, as in "a test covers an entry past its expiry". A folded case never asks for mutation testing or mutants, because the human ruled that no mutation testing runs. Outside backticks, it never holds a word starting with `muta` then `n` or `t`, such as mutants. It never holds both a removal word (remove, delete, revert, restore, invert, undo, drop, disable, comment out) and a failure word (fail, break, broke, redden, go or turn red) outside backticks, each in any form, even when the `expand-from` comment does.

Read the issue's board item with `get_item`, then append the new case(s) to its checklist. Read the current AC first with `"${CLAUDE_PLUGIN_ROOT}/bin/holmes-read-ac.sh" <owner/repo> <number> 'lestrade=<lestrade login>'`. It prints the newest managed AC comment (first line `<!-- acceptance-criteria -->`) that you wrote, judged from the REST comments by login and role marker as above, so a newer AC comment that Watson's role wrote on the shared login never replaces yours. It prints the issue body's `## Acceptance Criteria` section only when no such comment exists, as on a legacy issue. Never take the current AC from a marked comment that any other author wrote. If the script exits 2, skip the issue and report it. `set_acceptance_criteria` rewrites the whole managed comment, so pass the existing items **plus** the new ones (no `## Acceptance Criteria` heading; the server adds it):

```
ITEM = mcp__plugin_workbench-dev-team_workbench-board__get_item(item: "<owner/repo>#<number>", role: "lestrade")
mcp__plugin_workbench-dev-team_workbench-board__set_acceptance_criteria(item: "<owner/repo>#<number>", role: "lestrade", criteria: "- [ ] <existing item>
- [ ] <new case folded from the expand-from comment>")
```

Skip an issue whose `ITEM.item.logical_state` is `development` or `review` — never rewrite the contract under Watson mid-build; leave the comment for the next sweep after it ships. Skip an issue that `get_item` answers with `found: false` too, and name it in your report.

**4b. Merge near-duplicate follow-ups into the earliest anchor.** When several open follow-ups describe the *same* fix on the *same* surface (same file/symbol, same defect class — concrete sameness, not "same subsystem"), the oldest is the anchor and the rest are duplicates. Fold each duplicate's distinct AC items into the anchor (4a-style, with both issues' AC read through `holmes-read-ac.sh`), then close them as duplicates of it:

```
mcp__plugin_workbench-dev-team_workbench-board__close_as_duplicate(item: "<owner/repo>#<anchor>", role: "lestrade", duplicates: [<dup>, ...])
```

**The bar for an autonomous merge is high — higher than for a blocked-by link.** A close is destructive (reversible, but noisy), so merge only when the duplication is unmistakable. **When in doubt, do NOT close** — list the suspected cluster in your report (step 5) for a human to confirm. A wrong merge costs more than a missed one. Never close an issue whose `get_item` logical state is `development` or `review`, or one a human has commented on disputing the duplication.

### 5. Report

```
🔗 swept <owner/repo>: <n> open issues
   blocked-by: #<a> blocked by #<b> — <one-line reason>
   expanded:   #<c> — folded <k> case(s) from expand-from comments
   merged:     #<d>, #<e> → #<anchor> (closed as duplicates)
   ⚠️ suspected duplicates (NOT merged — needs a human): #<f> ≈ #<g> — <why>
   ...
```

State each section even when empty (`blocked-by: none`, `expanded: none`, `merged: none`) so a sweep that did nothing is distinguishable from one that wasn't asked to. If nothing at all surfaced: `🔗 swept <owner/repo>: <n> open issues, nothing to link or consolidate`.

### Sweep rules

- **Additive only.** Never remove or dispute an existing dependency — human-set links are untouchable.
- **Evidence-based links only.** Every blocked-by link in your report carries its one-line justification. If you can't state the reason in one line, the link doesn't exist.
- **Consolidate by expansion, never hierarchy.** You fold content into an existing issue's acceptance criteria and close exact duplicates into an anchor. You never create issues, sub-issues, epics, or parent/child hierarchies, and you never split an issue.
- **Merging is destructive — hold a high bar.** Auto-close a duplicate only when the sameness is unmistakable (same fix, same surface); when in doubt, flag the cluster in the report instead of closing. Never merge or rewrite the AC of an issue whose logical state is `development` or `review`.
- **Read via `gh`, write via MCP.** Same discipline as Item mode. Blocked-by goes through `add_blocked_by`, consolidation through `set_acceptance_criteria` + `close_as_duplicate`; those three (never a plain issue comment) are your only sweep outputs. A failed MCP write is terminal — report it and stop; never fall back to `gh`, GraphQL, or curl.
