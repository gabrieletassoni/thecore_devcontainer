#!/bin/bash
# Test suite for bin/forge-acceptance, the nightly forge acceptance (#93), against the fake forge
# (test/fixtures/fake-forge) and a stand-in for thecore-workspace: no real repo or issue is touched.
# Usage: bash test/forge-acceptance.sh
# Needs Ruby and git: on a host without Ruby run it in the dev image (docs/agents/testing.md).

set -euo pipefail
cd "$(dirname "$0")/.."
REPO=$(pwd)

PASS=0; FAIL=0
ok() { echo "  ok: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
check() { local desc=$1; shift; if "$@"; then ok "$desc"; else fail "$desc"; fi; }
has() { grep -qF -- "$1" <<< "$2"; }
lacks() { ! has "$@"; }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
export PATH="$REPO/test/fixtures/forge-acceptance:$REPO/test/fixtures/fake-forge:$PATH"
APP=ws-acceptance-r12a1-app ATOM=ws_acceptance_r12a1_atom

GREEN='{"polls":3,"conclusion":"success","jobs":[]}'
# job <name> <conclusion> <failed step>
job() { printf '{"id":9,"name":"%s","conclusion":"%s","steps":[{"name":"Set up job","conclusion":"success"},{"name":"%s","conclusion":"failure"}]}' "$1" "$2" "$3"; }
red() { printf '{"polls":2,"conclusion":"failure","jobs":[{"id":1,"name":"Lint","conclusion":"success"},%s]}' "$1"; }
UNPUBLISHED=$(red "$(job 'atom-ci / Publish + Tag' failure 'Publish the gem')")

# A fresh fake forge whose app's and ATOM's first runs are $1 and $2, holding repos that are not
# the run's: one like a throwaway but not quite, an old and a recent leftover, another owner's.
forge() {
  export FAKE_FORGE_ROOT=$WORK/forge-$((++N))
  mkdir -p "$FAKE_FORGE_ROOT"
  printf '{"%s":%s,"%s":%s}' "$APP" "$1" "$ATOM" "$2" > "$FAKE_FORGE_ROOT/runs.json"
  local now; now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  cat > "$FAKE_FORGE_ROOT/state.json" <<JSON
{"next_id":100,"projects":{
 "test-dev/precious":{"full_name":"test-dev/precious","name":"precious","created_at":"2020-01-01T00:00:00Z"},
 "test-dev/ws-acceptance-notes":{"full_name":"test-dev/ws-acceptance-notes","name":"ws-acceptance-notes","created_at":"2020-01-01T00:00:00Z"},
 "test-dev/ws_acceptance_r1a1_atom":{"full_name":"test-dev/ws_acceptance_r1a1_atom","name":"ws_acceptance_r1a1_atom","created_at":"2020-01-01T00:00:00Z"},
 "test-dev/ws-acceptance-r2a1":{"full_name":"test-dev/ws-acceptance-r2a1","name":"ws-acceptance-r2a1","created_at":"$now"},
 "other/ws-acceptance-r3a1":{"full_name":"other/ws-acceptance-r3a1","name":"ws-acceptance-r3a1","created_at":"2020-01-01T00:00:00Z"}}}
JSON
}
N=0
run() { bin/forge-acceptance run --forge github --owner test-dev --id r12a1 --public --poll 0 --summary "$WORK/summary" "$@" 2>&1; }
repos() { ruby -rjson -e 'puts JSON.parse(File.read(ARGV[0]))["projects"].keys.sort.join(" ")' "$FAKE_FORGE_ROOT/state.json"; }
KEPT="other/ws-acceptance-r3a1 test-dev/precious test-dev/ws-acceptance-notes test-dev/ws-acceptance-r2a1"

echo "=== a green night ==="
forge "$GREEN" "$UNPUBLISHED"
rc=0; out=$(run) || rc=$?
check "green when both first runs are (rc $rc: $out)" [ "$rc" -eq 0 ]
check "it runs new, add-app --new and add-atom --new on the forge" [ "$(cat "$FAKE_FORGE_ROOT/commands")" = "\
new ws-acceptance-r12a1 --forge github --owner test-dev --public
add-app --new $APP --forge github --owner test-dev --public
add-atom --new $ATOM --forge github --owner test-dev --public" ]
check "the gem push refused for want of a key is expected, and said" has "Publish + Tag stopped at 'Publish the gem', as expected" "$out"
check "its repos and the old leftover are deleted, nothing else" [ "$(repos)" = "$KEPT" ]
check "the summary says green" grep -qx Green. "$WORK/summary"

echo "=== red nights ==="
forge "$(red "$(job 'test / Test suite' failure 'Host app tests and coverage')")" "$GREEN"
rc=0; out=$(run) || rc=$?
check "a red job of the app's first run is red (rc $rc)" [ "$rc" -eq 1 ]
check "naming repo, job and step in the summary" grep -qx -- "- $APP: job test / Test suite: failure (Host app tests and coverage)" "$WORK/summary"
check "the job's log is kept in the output" has "log of the red job in $APP" "$out"
check "the repos are deleted" [ "$(repos)" = "$KEPT" ]

forge "$GREEN" "$(red "$(job 'atom-ci / Publish + Tag' failure 'Check the SBOM')")"
rc=0; run > /dev/null || rc=$?
check "the publish job failing before the gem push is red (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q "Check the SBOM" "$1"' "$rc" "$WORK/summary"

forge "$GREEN" "$(red "$(job 'atom-ci / Publish + Tag' failure 'Publish the gem'),$(job 'atom-ci / Lint' cancelled rubocop)")"
rc=0; run > /dev/null || rc=$?
check "another red job next to the refused push is red (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q "atom-ci / Lint: cancelled" "$1"' "$rc" "$WORK/summary"

forge '{"polls":2,"conclusion":"startup_failure","jobs":[]}' "$GREEN"
rc=0; run > /dev/null || rc=$?
check "a run that could not start is red (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q startup_failure "$1"' "$rc" "$WORK/summary"

forge '{"polls":null}' "$GREEN"
rc=0; run --timeout 0 > /dev/null || rc=$?
check "a run that never ends is red at the timeout (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q "no finished first run after 0 minutes" "$1"' "$rc" "$WORK/summary"
check "and its repos are deleted" [ "$(repos)" = "$KEPT" ]

forge '{"polls":4,"error":2,"conclusion":"success","jobs":[]}' "$GREEN"
rc=0; out=$(run) || rc=$?
check "a forge error while waiting is retried (rc $rc)" [ "$rc" -eq 0 ]

forge "$GREEN" "$GREEN"
rc=0; out=$(STUB_FAIL=add-app run) || rc=$?
check "add-app failing is red, named (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -qF "\`thecore-workspace add-app --new $2\` failed" "$1"' "$rc" "$WORK/summary" "$APP"
check "the ATOM is still tried" has "$ATOM: first run green" "$out"
check "the half-made repo is deleted too" [ "$(repos)" = "$KEPT" ]

forge "$GREEN" "$GREEN"
rc=0; out=$(STUB_FAIL=new run) || rc=$?
check "new failing is red and stops there (rc $rc)" bash -c '[ "$0" -eq 1 ] && [ "$(wc -l < "$1/commands")" -eq 1 ]' "$rc" "$FAKE_FORGE_ROOT"
check "its repo is deleted" [ "$(repos)" = "$KEPT" ]

forge "$GREEN" "$GREEN"
rc=0; out=$(FAKE_GH_UNDELETABLE=-r12a1-app run) || rc=$?
check "a repo that cannot be deleted is red, named (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q "$2 was NOT deleted" "$1"' "$rc" "$WORK/summary" "$APP"
check "the others are deleted all the same" [ "$(repos)" = "other/ws-acceptance-r3a1 test-dev/precious test-dev/ws-acceptance-notes test-dev/$APP test-dev/ws-acceptance-r2a1" ]

forge "$GREEN" "$GREEN"
rc=0; out=$(FAKE_GH_AUTH=none run) || rc=$?
check "without a login it is red and creates nothing (rc $rc)" bash -c '[ "$0" -eq 1 ] && [ ! -e "$1/commands" ]' "$rc" "$FAKE_FORGE_ROOT"

echo "=== cleanup ==="
forge "$GREEN" "$GREEN"
rc=0; out=$(bin/forge-acceptance cleanup --forge github --owner test-dev --id r2a1 2>&1) || rc=$?
check "cleanup deletes only that run's repos (rc $rc)" \
  [ "$(repos)" = "other/ws-acceptance-r3a1 test-dev/precious test-dev/ws-acceptance-notes test-dev/ws_acceptance_r1a1_atom" ]
rc=0; bin/forge-acceptance cleanup --forge github --owner test-dev --id r2a1 > /dev/null 2>&1 || rc=$?
check "nothing left to delete is fine (rc $rc)" [ "$rc" -eq 0 ]
for id in notes '' 'r1a1/../x' '*'; do
  rc=0; bin/forge-acceptance cleanup --forge github --owner test-dev --id "$id" > /dev/null 2>&1 || rc=$?
  check "the id '$id' is refused (rc $rc)" [ "$rc" -eq 2 ]
done

echo "=== report ==="
forge "$GREEN" "$GREEN"
echo "- something broke" > "$WORK/summary"
report() { bin/forge-acceptance report --forge github --repo o/r --run-url "$1" --summary "$2" 2>&1; }
calls() { ruby -rjson -e 'File.foreach(ARGV[0]) { |l| c = JSON.parse(l); puts [c["method"], c["endpoint"], c["body"].to_json].join(" ") if c["method"] == "POST" }' "$FAKE_FORGE_ROOT/calls.jsonl"; }
rc=0; out=$(report https://example.test/run/1 "$WORK/summary") || rc=$?
check "the first red run opens an issue (rc $rc: $out)" bash -c '[ "$0" -eq 0 ] && [ "$(wc -l <<< "$1")" -eq 1 ]' "$rc" "$(calls)"
for text in '"labels":["needs-triage"]' https://example.test/run/1 "something broke"; do
  check "the issue holds $text" has "$text" "$(calls)"
done
rc=0; report https://example.test/run/2 "$WORK/missing" > /dev/null || rc=$?
last=$(calls | tail -1)
check "the next one comments on it (rc $rc)" bash -c '[[ "$0" == "POST repos/o/r/issues/1/comments "*run/2* ]]' "$last"
check "saying so when the run left no summary" has "stopped before its checks" "$last"

echo "=== usage ==="
for args in "" "run --forge github --owner o" "run --forge nope --owner o --id r1a1" "report --forge github --repo o/r" "nope --forge github"; do
  rc=0; bin/forge-acceptance $args > /dev/null 2>&1 || rc=$?
  check "'$args' is a usage error (rc $rc)" [ "$rc" -eq 2 ]
done

echo; echo "$PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
