#!/bin/bash
# Test suite for the Workspace guide (spec #77): its generated command reference and
# bin/check-workspace-guide, the blocking consistency check of the guide, help and CLAUDE.md.
# Usage: bash test/workspace-guide.sh
# Needs Ruby (the tool is standard library only): CI's runner has it; on a host without one, run
# the suite in the dev image (docs/agents/testing.md). No docker, no network.
# The check runs on the real sources, on the clean fixture tree test/fixtures/workspace-guide/clean
# (must pass) and on one copy of it per failure rule (must fail, naming the broken item).

set -euo pipefail
cd "$(dirname "$0")/.."
REPO=$(pwd)

PASS=0; FAIL=0
ok() { echo "  ok: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
check() { local desc=$1; shift; if "$@"; then ok "$desc"; else fail "$desc"; fi; }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
TOOL=$REPO/workspace-tool/bin/thecore-workspace
CLEAN=$REPO/test/fixtures/workspace-guide/clean
mapfile -t COMMANDS < <("$TOOL" help | sed -n 's/^  \([a-z][a-z0-9-]*\) .*/\1/p')

# ── the reference: help --reference, rendered into docs/guide/ and stamped ───
echo "=== the command reference ==="
check "the tool lists commands (${#COMMANDS[@]})" [ "${#COMMANDS[@]}" -gt 0 ]
ref=$("$TOOL" help --reference)
for c in "${COMMANDS[@]}"; do
  check "help --reference has a heading for $c" grep -qx "### $c" <<< "$ref"
  intent=$(sed -n '3p' <<< "$("$TOOL" help "$c")" | sed 's/</\\</g')
  check "help --reference gives $c's intent from the command source" grep -qxF "$intent" <<< "$ref"
done
check "help --reference leaves a <placeholder> alone in a code span" grep -qF '`URL: https://<gem server>`' <<< "$ref"
rc=0; "$TOOL" help --reference db > /dev/null 2>&1 || rc=$?
check "help --reference takes no command (rc $rc)" [ "$rc" -eq 2 ]

WS=$WORK/ws
THECORE_WORKSPACE_MANIFEST=$WORK/manifest scripts/thecore-workspace-render.sh "$WS" guide-test 3 > /dev/null
page=$WS/docs/guide/reference/README.md
check "the renderer copies the guide to docs/guide/" [ -f "$WS/docs/guide/README.md" ]
check "the rendered reference page is help --reference between its markers" \
  [ "$(sed -n '/^<!-- BEGIN thecore-workspace reference/,/^<!-- END thecore-workspace reference/p' "$page" | sed '1d;$d')" = "$ref" ]
check "the reference page is a stamped generated file" grep -qx docs/guide/reference/README.md "$WORK/manifest"
cp "$page" "$WORK/page.1"
scripts/thecore-workspace-render.sh "$WS" guide-test 3 > /dev/null
check "rendering again gives the same reference page" cmp -s "$WORK/page.1" "$page"

# ── the check on the real sources and on the clean fixture ────────────────────
echo "=== the consistency check ==="
rc=0; out=$(bin/check-workspace-guide 2>&1) || rc=$?
check "the real guide, help and CLAUDE.md template are consistent (rc $rc)" [ "$rc" -eq 0 ]
[ "$rc" -eq 0 ] || echo "$out"
# What the check can't know from a fixture: the by-hand pages lead to their skill's source, and a
# reader reaches every page from its folder's index (the rule pages from the guide's).
for page in workspace-guide/by-hand/*.md; do
  flow=$(basename "$page" .md); [ "$flow" != README ] || continue
  check "the /$flow by-hand page links the skill's source" \
    grep -qF "(https://github.com/mattpocock/skills/blob/main/skills/engineering/$flow/SKILL.md)" "$page"
done
for page in workspace-guide/*/*.md; do
  name=$(basename "$page"); dir=$(dirname "$page"); index=$dir/README.md; link=$name
  [ "$name" != README.md ] || { index=workspace-guide/README.md; link=$(basename "$dir")/README.md; }
  [ "$dir" != workspace-guide/rules ] || { index=workspace-guide/README.md; link=rules/$name; }
  check "${page#workspace-guide/} is linked from ${index#workspace-guide/}" grep -qF "]($link)" "$index"
done
rc=0; out=$(bin/check-workspace-guide --root "$CLEAN" 2>&1) || rc=$?
check "the clean fixture passes (rc $rc)" [ "$rc" -eq 0 ]
[ "$rc" -eq 0 ] || echo "$out"

# A copy of the clean fixture, broken by the given command run in it; the check must
# fail (exit 1) and print a line matching the pattern.
n=0
expect_failure() {
  local desc=$1 pattern=$2 cmd=$3 dir out rc=0
  n=$((n + 1)); dir=$WORK/fixture-$n
  cp -r "$CLEAN" "$dir"
  (cd "$dir" && bash -c "$cmd")
  out=$(bin/check-workspace-guide --root "$dir" 2>&1) || rc=$?
  if [ "$rc" -eq 1 ] && grep -qE "$pattern" <<< "$out"; then ok "$desc"
  else fail "$desc (rc $rc)"; echo "$out" | sed 's/^/    /'; fi
}
g=workspace-guide t=workspace-template/generated/CLAUDE.md
expect_failure "a command missing from the reference fails naming it" \
  "reference/README.md: command ${COMMANDS[0]} is missing from the reference" \
  "sed -i '/thecore-workspace reference/d' $g/reference/README.md"
expect_failure "no reference page fails naming every command" \
  "command ${COMMANDS[-1]} is missing from the reference" "rm $g/reference/README.md"
expect_failure "a command missing from CLAUDE.md's command section fails naming it" \
  "CLAUDE.md: command ${COMMANDS[0]} is missing from the command section" \
  "sed -i '/thecore-workspace commands/d' $t"
expect_failure "a rule page not imported by CLAUDE.md fails naming it" \
  "rule page workspace-guide/rules/third-rule.md is not imported" "printf '# Third rule\n' > $g/rules/third-rule.md"
expect_failure "CLAUDE.md importing a non-rule guide page fails naming it" \
  "imports docs/guide/start/README.md, which is not a rule page" "echo '@docs/guide/start/README.md' >> $t"
expect_failure "CLAUDE.md importing a by-hand page fails naming it" \
  "imports docs/guide/by-hand/tdd.md" "echo 'See @docs/guide/by-hand/tdd.md' >> $t"
for flow in tdd implement implement-spec to-spec to-tickets code-review triage diagnosing-bugs wayfinder; do
  expect_failure "the skill flow /$flow without a by-hand page fails naming it" \
    "by-hand/$flow.md: the skill flow /$flow has no by-hand page" "rm $g/by-hand/$flow.md"
done
expect_failure "a missing task folder fails naming it" "workspace-guide/maintaining/" "rm -r $g/maintaining"
expect_failure "so does the missing annexes folder" "workspace-guide/annexes/" "rm -r $g/annexes"
expect_failure "a guide without its index fails" "has no index page" "mv $g/README.md $g/INDEX.md"
expect_failure "a broken relative link fails naming page, line and target" \
  "workspace-guide/start/README.md:5: link ../rules/no-such-rule.md does not resolve" \
  "printf '\n[x](../rules/no-such-rule.md)\n' >> $g/start/README.md"
expect_failure "a broken #anchor on another page fails naming it" \
  "link rules/first-rule.md#no-such-section has no anchor" "echo '[x](rules/first-rule.md#no-such-section)' >> $g/README.md"
expect_failure "a broken #anchor on the same page fails naming it" \
  "link #nowhere has no anchor" "echo '[x](#nowhere)' >> $g/rules/second-rule.md"
expect_failure "a broken link in CLAUDE.md fails naming it" \
  "CLAUDE.md:[0-9]+: link docs/guide/nothing.md does not resolve" "echo '[x](docs/guide/nothing.md)' >> $t"
expect_failure "an absolute link fails" "link /docs/guide/README.md is not relative" "echo '[x](/docs/guide/README.md)' >> $g/README.md"
expect_failure "a link to a host outside the allowlist fails naming it" \
  "link https://git.example.com/team/repo goes to a host outside the public allowlist" \
  "echo '[x](https://git.example.com/team/repo)' >> $g/by-hand/triage.md"
expect_failure "a bare URL to a host outside the allowlist fails" \
  "link https://tracker.example.org/x goes to a host" "echo 'See https://tracker.example.org/x.' >> $g/daily-work/README.md"
expect_failure "another GitHub owner is outside the allowlist" \
  "link https://github.com/someone-else/repo goes to a host" "echo '<https://github.com/someone-else/repo>' >> $g/README.md"
expect_failure "a look-alike of an allowed host fails" \
  "link https://semver.org.example.com/ goes to a host" "echo '[x](https://semver.org.example.com/)' >> $g/README.md"
expect_failure "a vendor's documentation is allowed, its other hosts are not" \
  "link https://gist.github.com/someone/x goes to a host" "echo '[x](https://gist.github.com/someone/x)' >> $g/annexes/README.md"
expect_failure "a non-https scheme fails" "link mailto:someone@example.com is not an https link" \
  "echo '[x](mailto:someone@example.com)' >> $g/README.md"

expect_failure "a link whose text wraps over two lines is checked, at its line" \
  "daily-work/README.md:[0-9]+: link nowhere.md does not resolve" "printf '\nSee [a text that\nwraps](nowhere.md).\n' >> $g/daily-work/README.md"
expect_failure "a wrapped link to a private host fails" \
  "link https://git.acme.it/x goes to a host" "printf '\nSee [a text that\nwraps](https://git.acme.it/x).\n' >> $g/README.md"
expect_failure "a link around an image is checked" "link gone.md does not resolve" "echo '[![x](README.md)](gone.md)' >> $g/README.md"
expect_failure "a reference without its definition fails naming it" \
  "README.md:[0-9]+: reference \[no-such-ref\] is not defined" "printf '\nSee [the page][no-such-ref].\n' >> $g/README.md"
expect_failure "so does a collapsed one" "reference \[The page\] is not defined" "printf '\nSee [The page][].\n' >> $g/README.md"
expect_failure "raw HTML fails naming the tag" \
  "README.md:[0-9]+: raw HTML <a href=.*(only Markdown)" "echo '<a href=\"https://git.acme.it/x\">x</a>' >> $g/README.md"
expect_failure "a placeholder outside a code span is raw HTML, which a reader would not see" "raw HTML <name>" "echo 'Run it for <name>.' >> $g/README.md"
expect_failure "a private URL in a fenced block fails" "names https://git.acme.it/team/x, a host outside" \
  "printf '\n1. a step\n\n   \`\`\`bash\n   git clone https://git.acme.it/team/x\n   \`\`\`\n' >> $g/README.md"
expect_failure "a private URL in a code span fails" "names https://git.acme.it, a host outside" "echo 'Open \`https://git.acme.it\`.' >> $g/README.md"
expect_failure "an SSH address in a fenced block fails" "names git.acme.it, a host outside" \
  "printf '\n\`\`\`\ngit clone git@git.acme.it:team/x.git\n\`\`\`\n' >> $g/README.md"
expect_failure "a private host name without a scheme fails, in prose too" "names git.acme.it, a host outside" "echo 'It is on git.acme.it today.' >> $t"
n=$((n + 1)); cp -r "$CLEAN" "$WORK/allowed"
cat >> "$WORK/allowed/$g/README.md" <<'MD'

See [the first
rule][first] and [First], on rubygems.org or gitlab.com.

[first]: rules/first-rule.md

The vendors: [1](https://docs.github.com/en), [2](https://cli.github.com/manual/), [3](https://docs.gitlab.com/user/ssh/),
[4](https://learn.microsoft.com/en-us/windows/wsl/), [5](https://man.openbsd.org/ssh_config),
[6](https://marketplace.visualstudio.com/items?itemName=x.y), [7](https://open-vsx.org/extension/x/y).

```bash
git clone https://git.example.com/team/repo && git clone git@git.example.test:team/repo.git
gem push x-1.0.gem --host https://<gem server>   # <a href> here is text
curl http://localhost:3000 "https://$HOST/x" https://github.com/<owner>
```

Write `https://<forge host>/<owner>` or `gems.example.com`; `</a>` in code is text. config.order.total and app.rb are no hosts.
MD
rc=0; out=$(bin/check-workspace-guide --root "$WORK/allowed" 2>&1) || rc=$?
check "defined references, the vendors' sites, example hosts, placeholders and code are fine (rc $rc)" [ "$rc" -eq 0 ]
[ "$rc" -eq 0 ] || echo "$out"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
