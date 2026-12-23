#!/bin/bash
# Every dev-team agent makes scratch the same way, and the dev-team mod deletes it.
# Run directly: bash agents/lint-scratch-cleanup.sh
#
# A LINTER, not a test: it greps English prose in the shipped Markdown and runs
# none of the plugin's shell logic. tests/scratch.test.ts holds the mod that
# carries the rule out.
#
#   3. Every helper skeleton in review-phases.md carries the same validation
#      block: run the existing tests in place, and copy nothing into scratch.
#      One skeleton worded its own way is a helper that makes a copy again.
#   4. The review guard's deny text sends a reviewer to the tests in place, and
#      never to a copy in scratch (Mike, 2026-10-09: reviews work in place).

set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
PHASES="$ROOT/references/holmes/review-phases.md"
GUARD="$ROOT/hooks/mods/review-guard.ts"
PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); echo "  ✅ $1"; }
bad() { FAIL=$((FAIL + 1)); echo "  ❌ $1"; }

. "$DIR/tools-line.sh"
scratch_kind() {
  local read_tools
  read_tools="$(tools_line "$1")"
  case "$(printf '%s\n' "$read_tools" | head -1)" in
    unreadable) echo "unreadable"; return 0 ;;
    none) echo "needs a section"; return 0 ;;
  esac
  if printf '%s\n' "$read_tools" | sed 1d | grep -Fqx Bash; then echo "needs a section"
  elif printf '%s\n' "$1" | grep -q '^## Scratch folders'; then echo "shell-less with a section"
  else echo "shell-less"; fi
}
for probe in "---\ntools: Read, Bash\n---\nbody|needs a section" "---\nname: x\n---\nbody|needs a section" \
  "---\ntools: null\n---\nbody|needs a section" "---\ntools: Read, Grep\n---\nbody|shell-less" \
  "---\ntools: Read\n---\n## Scratch folders\ntext|shell-less with a section" \
  "---\ntools: [Read, Bash]\n---\nbody|unreadable" "---\ntools: Read, Bash(git:*)\n---\nbody|unreadable" \
  "---\ntools: Read # Bash\n---\nbody|unreadable" "---\ntools:Read\n---\nbody|unreadable"; do
  text="${probe%|*}" want="${probe##*|}"
  got="$(scratch_kind "$(printf '%b' "$text")")"
  if [ "$got" = "$want" ]; then ok "scratch kind probe: $(printf '%b' "$text" | paste -sd' ' -) gives '$want'"
  else bad "scratch kind probe: $(printf '%b' "$text" | paste -sd' ' -) gives '$got', want '$want'"; fi
done
n=0
for file in "$DIR"/*.md; do
  agent="$(basename "$file" .md)"; n=$((n + 1))
  case "$(scratch_kind "$(cat "$file")")" in
    unreadable) bad "$agent — its tools: value is not in the plain form this check reads, so it cannot tell whether the agent holds Bash. $TOOLS_LINE_HINT"; continue ;;
    'shell-less with a section') bad "$agent — holds no Bash, so it makes no scratch, but carries a '## Scratch folders' section it cannot follow"; continue ;;
    shell-less) ok "$agent holds no Bash, so it makes no scratch and carries no scratch section"; continue ;;
  esac
  section="$(awk '/^## Scratch folders/{f=1; next} f && /^## /{exit} f{print}' "$file" | tr '\n' ' ' | tr -s ' ')"
  if [ -z "$section" ]; then
    bad "$agent — no '## Scratch folders' section"
    continue
  fi
  missing=()
  for phrase in \
    'The dev-team mod makes a scratch folder of your own when your run starts' \
    'the session scratchpad, or `~/Developer/scratchpad` when the session has none' \
    'The context you receive at your start names that folder.' \
    "Make every temporary folder with \`mktemp -d '<your folder>/tmp.XXXXXXXX'\`" \
    "a temporary file with \`mktemp '<your folder>/tmp.XXXXXXXX'\`" \
    'The mod refuses a bare `mktemp`' \
    'It deletes that folder when your run ends' \
    'Touch only what your own `mktemp` made.' \
    'Never touch another run'"'"'s folder' \
    "If your start named no folder, the mod's refusal of a bare \`mktemp -d\` names it." \
    'If a bare `mktemp` is not refused, the mod is not running' \
    'with `rm -rf` and its literal path, as a command of its own' \
    'Never ask the human to delete your scratch, and never hand them a `!` command' \
    'Leave git branches and stashes where they are'; do
    [[ $section == *"$phrase"* ]] || missing+=("$phrase")
  done
  if [ ${#missing[@]} -eq 0 ]; then
    ok "$agent states the scratch rule in full"
  else
    for m in "${missing[@]}"; do bad "$agent — the section lacks: $m"; done
  fi
done
[ "$n" -ge 4 ] && ok "$n agent files checked" || bad "only $n agent files found in $DIR"

# ── 2. No <scratch root> template outside the Watson pipeline's clone ──────────
templated="$(cd "$ROOT" && grep -rn --include='*.md' 'mktemp -d <scratch root>' agents skills references \
  | grep -v '^references/watson/board-mode-pipeline.md:' \
  | grep -Ev '^agents/(holmes|holmes-board|lestrade|lestrade-item)\.md:[0-9]+:mktemp -d <scratch root>/(holmes|lestrade)\.XXXXXX ')"
if [ -z "$templated" ]; then
  ok "no Markdown instruction makes scratch from a <scratch root> template outside the three shared clones"
else
  while IFS= read -r line; do bad "templated mktemp: $line"; done <<< "$templated"
fi

# ── 3. One validation block, in every helper skeleton ─────────────────────────
VALIDATE='even to undo it after. Validate by running the existing tests in that tree and
reading them. Write no probe script, copy no repository, change no code, and
trim no test file. Run no mutation testing of any kind: judge test strength by
reading the tests. Report a
hole no test covers as a finding that names the missing test.'
skeletons="$(grep -c '^Checkout (' "$PHASES")"
blocks="$(python3 -c 'import sys; print(open(sys.argv[1]).read().count(sys.argv[2]))' "$PHASES" "$VALIDATE")"
if [ "$skeletons" -gt 0 ] && [ "$skeletons" = "$blocks" ]; then
  ok "all $skeletons helper skeletons carry the same validation block"
else
  bad "$blocks of $skeletons helper skeletons carry the validation block word for word"
fi

# ── 4. The guard's deny text sends a reviewer to the tests in place ───────────
if grep -Fq "'Validate by running the existing tests in place and reading them." "$GUARD" \
  && ! grep -Eq 'runs on a copy|probe copy' "$GUARD"; then
  ok "the review guard's deny text sends a reviewer to the tests in place, never to a copy"
else
  bad "the review guard's deny text no longer sends a reviewer to the tests in place, or still offers a copy"
fi

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
