# Is the repo governed by a board?

On-demand detail for `skills/orchestrate-github/SKILL.md`, "Action routing",
question 2.
Read it when a GitHub action request needs the governed-or-not answer, or an
item key.

A repo is governed when a workbench-board board serves it. Call
`mcp__plugin_workbench-dev-team_workbench-board__describe_board(repo:
"<owner/repo>")`. The answer `governed: true` means a board serves the repo,
and `governed: false` means none does. If the call fails or errors, the answer
is **inconclusive**. Say so, and ask the user through `AskUserQuestion` rather
than silently treat the repo as ungoverned.

Cache the answer per repo for the rest of the session.

To dispatch Lestrade, or Holmes in Board mode, you also need the **item key**
for the issue or PR, `owner/repo#n` (Holmes's Local mode needs none, because
it reads no board). Call
`mcp__plugin_workbench-dev-team_workbench-board__get_item(item:
"<owner/repo#n>", role: "<the agent you dispatch>")`.

- **`found: true`** — dispatch with `Item ID: <owner/repo#n>`.
- **`found: false`** is a normal answer, and its `reason` says why.
  `repo_not_on_board` and `not_on_board` mean the item has no board item. Each
  routing-table row names its no-item route: a PR review goes to Holmes Local
  mode, and for a fix or for triage you ask the user whether to add the issue
  to the board or work it off the board (Watson Direct mode, or criteria
  drafted inline). `no_such_item` means the repo has
  no issue or PR with that number: stop, and ask the user which one they meant.
- **The call fails or errors** — **stop and report**. Never fall back to `gh`
  for agent work products.
