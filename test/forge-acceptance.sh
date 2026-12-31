#!/bin/bash
# Test suite for bin/forge-acceptance, the nightly forge acceptance (#93, #94), against the fake forge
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
# On GitHub the nightly holds only a token of the acceptance App, installed on the organisation test-org
# (thecore-acceptance on the real forge): GitHub answers it as it answers an installation token.
export FAKE_GH_AUTH=app:test-org GH_TOKEN=app-token-1
APP=ws-acceptance-r12a1-app ATOM=ws_acceptance_r12a1_atom

GREEN='{"polls":3,"conclusion":"success","jobs":[]}'
# job <name> <conclusion> <failed step>
job() { printf '{"id":9,"name":"%s","conclusion":"%s","steps":[{"name":"Set up job","conclusion":"success"},{"name":"%s","conclusion":"failure"}]}' "$1" "$2" "$3"; }
red() { printf '{"polls":2,"conclusion":"failure","jobs":[{"id":1,"name":"Lint","conclusion":"success"},%s]}' "$1"; }
# A throwaway ATOM has no trusted publisher (thecore atom-ci/v3), so its publish job stops where it
# asks RubyGems for a credential.
UNREGISTERED=$(red "$(job 'atom-ci / Publish + Tag' failure 'Get a RubyGems credential')")

# A fresh fake forge whose app's and ATOM's first runs are $1 and $2, holding repos that are not
# the run's: one like a throwaway but not quite, an old and a recent leftover, another owner's.
forge() {
  export FAKE_FORGE_ROOT=$WORK/forge-$((++N))
  mkdir -p "$FAKE_FORGE_ROOT"
  printf '{"%s":%s,"%s":%s}' "$APP" "$1" "$ATOM" "$2" > "$FAKE_FORGE_ROOT/runs.json"
  local now; now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  cat > "$FAKE_FORGE_ROOT/state.json" <<JSON
{"next_id":100,"projects":{
 "test-org/precious":{"full_name":"test-org/precious","name":"precious","created_at":"2020-01-01T00:00:00Z"},
 "test-org/ws-acceptance-notes":{"full_name":"test-org/ws-acceptance-notes","name":"ws-acceptance-notes","created_at":"2020-01-01T00:00:00Z"},
 "test-org/ws_acceptance_r1a1_atom":{"full_name":"test-org/ws_acceptance_r1a1_atom","name":"ws_acceptance_r1a1_atom","created_at":"2020-01-01T00:00:00Z"},
 "test-org/ws-acceptance-r2a1":{"full_name":"test-org/ws-acceptance-r2a1","name":"ws-acceptance-r2a1","created_at":"$now"},
 "other/ws-acceptance-r3a1":{"full_name":"other/ws-acceptance-r3a1","name":"ws-acceptance-r3a1","created_at":"2020-01-01T00:00:00Z"}}}
JSON
}
N=0
run() { bin/forge-acceptance run --forge github --owner test-org --id r12a1 --public --poll 0 --summary "$WORK/summary" "$@" 2>&1; }
repos() { ruby -rjson -e 'puts JSON.parse(File.read(ARGV[0]))["projects"].keys.sort.join(" ")' "$FAKE_FORGE_ROOT/state.json"; }
KEPT="other/ws-acceptance-r3a1 test-org/precious test-org/ws-acceptance-notes test-org/ws-acceptance-r2a1"

echo "=== a green night ==="
forge "$GREEN" "$UNREGISTERED"
rc=0; out=$(run) || rc=$?
check "green when both first runs are (rc $rc: $out)" [ "$rc" -eq 0 ]
check "it runs new, add-app --new and add-atom --new on the forge" [ "$(cat "$FAKE_FORGE_ROOT/commands")" = "\
new ws-acceptance-r12a1 --forge github --owner test-org --public
add-app --new $APP --forge github --owner test-org --public
add-atom --new $ATOM --forge github --owner test-org --public" ]
check "the credential refused for want of a trusted publisher is expected, and said" \
  has "Publish + Tag stopped at 'Get a RubyGems credential', as expected: the gem has no trusted publisher" "$out"
check "its repos and the old leftover are deleted, nothing else" [ "$(repos)" = "$KEPT" ]
check "the summary says green" grep -qx Green. "$WORK/summary"
gets() { ruby -rjson -e 'File.foreach(ARGV[0]) { |l| c = JSON.parse(l); puts c["endpoint"] if c["cli"] == "gh" && c["method"] == "GET" }' "$FAKE_FORGE_ROOT/calls.jsonl"; }
check "it lists the organisation's repos" grep -q '^orgs/test-org/repos?' <<< "$(gets)"
check "and asks nothing of a user, which an App token is not" bash -c '! grep -q "^user" <<< "$0"' "$(gets)"

echo "=== red nights ==="
forge "$(red "$(job 'test / Test suite' failure 'Host app tests and coverage')")" "$GREEN"
rc=0; out=$(run) || rc=$?
check "a red job of the app's first run is red (rc $rc)" [ "$rc" -eq 1 ]
check "naming repo, job and step in the summary" grep -qx -- "- $APP: job test / Test suite: failure (Host app tests and coverage)" "$WORK/summary"
check "the job's log, coloured on the forge, is kept in the output, without the escapes" \
  bash -c 'grep -qF "log of the red job in $1" <<< "$0" && ! grep -q "$(printf "\033")" <<< "$0"' "$out" "$APP"
check "the repos are deleted" [ "$(repos)" = "$KEPT" ]
forge "$(red "$(job 'test / Test suite' failure 'Host app tests and coverage')")" "$GREEN"
out=$(FAKE_GH_BEFORE_ESCAPES=1 run) || true
check "also with a gh that knows no --allow-escape-sequences" has "log of the red job in $APP" "$out"

forge "$GREEN" "$(red "$(job 'atom-ci / Publish + Tag' failure 'Check the SBOM')")"
rc=0; run > /dev/null || rc=$?
check "the publish job failing before the credential request is red (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q "Check the SBOM" "$1"' "$rc" "$WORK/summary"

forge "$GREEN" "$(red "$(job 'atom-ci / Publish + Tag' failure 'Publish the gem')")"
rc=0; run > /dev/null || rc=$?
check "the publish job failing at the gem push is red (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q "Publish the gem" "$1"' "$rc" "$WORK/summary"

forge "$GREEN" "$(red "$(job 'atom-ci / Publish + Tag' failure 'Get a RubyGems credential'),$(job 'atom-ci / Lint' cancelled rubocop)")"
rc=0; run > /dev/null || rc=$?
check "another red job next to the refused credential is red (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q "atom-ci / Lint: cancelled" "$1"' "$rc" "$WORK/summary"

forge "$GREEN" "$(red "$(job 'atom-ci / Lint' failure 'Get a RubyGems credential')")"
rc=0; run > /dev/null || rc=$?
check "the credential step's name in another job is red (rc $rc)" [ "$rc" -eq 1 ]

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
check "the others are deleted all the same" [ "$(repos)" = "other/ws-acceptance-r3a1 test-org/precious test-org/ws-acceptance-notes test-org/$APP test-org/ws-acceptance-r2a1" ]

forge "$GREEN" "$GREEN"
rc=0; out=$(FAKE_GH_AUTH=none run) || rc=$?
check "without a login it is red and creates nothing (rc $rc)" bash -c '[ "$0" -eq 1 ] && [ ! -e "$1/commands" ]' "$rc" "$FAKE_FORGE_ROOT"

echo "=== the token ==="
# --credential is what the workflow knows of the minting: missing (a secret is empty), refused (GitHub
# refused the App's id or key, or the App is not installed on the organisation), minted.
check_token() { bin/forge-acceptance check --forge github --owner test-org --summary "$WORK/summary" "$@" 2>&1; }
forge "$GREEN" "$GREEN"
rc=0; out=$(check_token --credential minted) || rc=$?
check "an App token that reaches only the organisation passes (rc $rc: $out)" [ "$rc" -eq 0 ]
rc=0; out=$(FAKE_GH_AUTH= check_token --credential minted) || rc=$?
check "a personal token is refused: the nightly runs only with the App (rc $rc)" \
  bash -c '[ "$0" -eq 1 ] && grep -q "not a GitHub App installation token" "$1"' "$rc" "$WORK/summary"
rc=0; out=$(FAKE_GH_AUTH=app:test-org,other check_token --credential minted) || rc=$?
check "an App that reaches a repo outside the organisation is refused, naming it (rc $rc)" \
  bash -c '[ "$0" -eq 1 ] && grep -q "other/ws-acceptance-r3a1" "$1"' "$rc" "$WORK/summary"
rc=0; out=$(FAKE_GH_AUTH=refused check_token --credential minted) || rc=$?
check "a token GitHub refuses is red, saying so (rc $rc)" \
  bash -c '[ "$0" -eq 1 ] && grep -q "GitHub refused the App token" "$1"' "$rc" "$WORK/summary"
forge "$GREEN" "$GREEN"
rc=0; out=$(GH_TOKEN= check_token --credential missing) || rc=$?
check "a missing App credential is red, naming both secrets (rc $rc)" \
  bash -c '[ "$0" -eq 1 ] && grep -q "missing" "$1" && grep -q ACCEPTANCE_APP_ID "$1" && grep -q ACCEPTANCE_APP_PRIVATE_KEY "$1"' "$rc" "$WORK/summary"
check "and asks GitHub nothing" [ ! -e "$FAKE_FORGE_ROOT/calls.jsonl" ]
rc=0; out=$(GH_TOKEN= check_token --credential refused) || rc=$?
check "a refused App credential is red, naming the secrets and the organisation (rc $rc)" \
  bash -c '[ "$0" -eq 1 ] && grep -q "GitHub refused the App credential" "$1" && grep -q ACCEPTANCE_APP_PRIVATE_KEY "$1" && grep -q test-org "$1"' "$rc" "$WORK/summary"
cp "$WORK/summary" "$WORK/refused-summary"
rc=0; out=$(check_token --credential nope) || rc=$?
check "an unknown --credential is a usage error (rc $rc)" [ "$rc" -eq 2 ]

echo "=== cleanup ==="
forge "$GREEN" "$GREEN"
rc=0; out=$(bin/forge-acceptance cleanup --forge github --owner test-org --id r2a1 2>&1) || rc=$?
check "cleanup deletes only that run's repos (rc $rc)" \
  [ "$(repos)" = "other/ws-acceptance-r3a1 test-org/precious test-org/ws-acceptance-notes test-org/ws_acceptance_r1a1_atom" ]
rc=0; bin/forge-acceptance cleanup --forge github --owner test-org --id r2a1 > /dev/null 2>&1 || rc=$?
check "nothing left to delete is fine (rc $rc)" [ "$rc" -eq 0 ]
# An App token lasts an hour: a run that outlives its own cannot delete its repos, the workflow's
# cleanup then runs with a second one, minted for it.
forge '{"polls":null}' "$GREEN"
rc=0; out=$(FAKE_GH_TOKEN_LIFE=5 run --timeout 0) || rc=$?
check "a run whose token expired cannot delete its repos, and says so (rc $rc)" \
  bash -c '[ "$0" -eq 1 ] && grep -q "$1 was NOT deleted, delete it by hand: .*Bad credentials" "$2"' "$rc" "$APP" "$WORK/summary"
rc=0; out=$(FAKE_GH_TOKEN_LIFE=5 GH_TOKEN=app-token-2 bin/forge-acceptance cleanup --forge github --owner test-org --id r12a1 2>&1) || rc=$?
check "the cleanup with a second token deletes them (rc $rc: $out)" [ "$rc $(repos)" = "0 $KEPT" ]
for id in notes '' 'r1a1/../x' '*'; do
  rc=0; bin/forge-acceptance cleanup --forge github --owner test-org --id "$id" > /dev/null 2>&1 || rc=$?
  check "the id '$id' is refused (rc $rc)" [ "$rc" -eq 2 ]
done

echo "=== report ==="
forge "$GREEN" "$GREEN"
echo "- something broke" > "$WORK/summary"
# The workflow's own GITHUB_TOKEN writes the issue: an installation token of its repo's owner.
report() { FAKE_GH_AUTH=app:o bin/forge-acceptance report --forge github --repo o/r --run-url "$1" --summary "$2" 2>&1; }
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
rc=0; report https://example.test/run/3 "$WORK/refused-summary" > /dev/null || rc=$?
check "a refused App credential is named in the red issue (rc $rc)" has "GitHub refused the App credential" "$(calls | tail -1)"

echo "=== the workflow (.github/workflows/forge-acceptance.yml) ==="
WF=.github/workflows/forge-acceptance.yml
# wf '<ruby expression>' over steps (the acceptance job's steps, in order), mints (the steps minting an
# App token), name(step) (its index by name), text (the whole file).
wf() { ruby -ryaml -e '
  text = File.read(ARGV[0]); y = YAML.load(text); steps = y["jobs"]["acceptance"]["steps"]
  mints = steps.select { |s| s["uses"].to_s.start_with?("actions/create-github-app-token@") }
  name = ->(n) { steps.index { |s| s["name"] == n } }
  puts eval(ARGV[1])' "$WF" "$1"; }
check "the personal token is gone from it" lacks ACCEPTANCE_GITHUB_TOKEN "$(cat "$WF")"
check "every action is pinned by commit" [ "$(wf 'y["jobs"].values.flat_map { |j| j["steps"] }.filter_map { |s| s["uses"] }.reject { |u| u.match?(/@\h{40}\z/) }.size')" = 0 ]
check "two App tokens are minted, for thecore-acceptance, from the App's two secrets" [ "$(wf 'mints.map { |m| m["with"].values_at("client-id", "private-key", "owner").join(" ") }.uniq.inspect')" = '["${{ secrets.ACCEPTANCE_APP_ID }} ${{ secrets.ACCEPTANCE_APP_PRIVATE_KEY }} thecore-acceptance"]' ]
check "the repos belong to thecore-acceptance" [ "$(wf 'y["jobs"]["acceptance"]["env"]["OWNER"]')" = thecore-acceptance ]
check "the first is minted after the image build, just before the token check and the run" \
  [ "$(wf '[name.("Build the dev image") < steps.index(mints[0]), steps[steps.index(mints[0]) + 1]["name"], steps[steps.index(mints[0]) + 2]["name"]].inspect')" = '[true, "Check the token", "Create the repos and wait for their first run"]' ]
check "the check is told how the minting went, and the run uses that token" \
  [ "$(wf 'id = mints[0]["id"]; [steps[name.("Check the token")]["run"].include?("--credential"), steps[name.("Check the token")]["env"]["GH_TOKEN"], steps[name.("Create the repos and wait for their first run")]["env"]["GH_TOKEN"]].uniq.map(&:to_s).inspect')" = "[\"true\", \"\${{ steps.$(wf 'mints[0]["id"]').outputs.token }}\"]" ]
check "the second is minted for the cleanup, after the run, even when it failed" \
  [ "$(wf 'm = mints[1]; [steps.index(m) == name.("Delete what is left") - 1, m["if"].to_s.include?("always()"), steps[name.("Delete what is left")]["env"]["GH_TOKEN"] == "${{ steps.#{m["id"]}.outputs.token }}"].inspect')" = "[true, true, true]" ]
check "the cleanup's token may only delete repos" [ "$(wf 'mints[1]["with"].select { |k, _| k.start_with?("permission-") }.map { |k, v| "#{k}: #{v}" }.join(",")')" = "permission-administration: write" ]

echo "=== GitLab ==="
export GITLAB_HOST=https://forge.example.test
# job <name> <status> <allow_failure>
gl_job() { printf '{"id":9,"name":"%s","status":"%s","allow_failure":%s,"failure_reason":"script_failure"}' "$1" "$2" "$3"; }
gl_red() { printf '{"polls":2,"conclusion":"failed","jobs":[{"id":1,"name":"atom-ci-lint","status":"success","allow_failure":false},{"id":2,"name":"atom-ci-publish","status":"skipped","allow_failure":false},%s]}' "$1"; }
gl_forge() {
  forge "$1" "$2"
  local now; now=$(date -u +%Y-%m-%dT%H:%M:%S.000Z)
  cat > "$FAKE_FORGE_ROOT/state.json" <<JSON
{"next_id":100,"projects":{
 "1":{"id":1,"key":"dev/sandbox/precious","created_at":"2020-01-01T00:00:00.000Z"},
 "2":{"id":2,"key":"dev/sandbox/ws-acceptance-notes","created_at":"2020-01-01T00:00:00.000Z"},
 "3":{"id":3,"key":"dev/sandbox/ws_acceptance_r1a1_atom","created_at":"2020-01-01T00:00:00.000Z"},
 "4":{"id":4,"key":"dev/sandbox/ws-acceptance-r2a1","created_at":"$now"},
 "5":{"id":5,"key":"dev/sandbox/ws-acceptance-r5a1","created_at":"2020-01-01T00:00:00.000Z","marked_for_deletion_on":"2020-01-01"},
 "6":{"id":6,"key":"dev/ws-acceptance-r3a1","created_at":"2020-01-01T00:00:00.000Z"}}}
JSON
}
gl_run() { bin/forge-acceptance run --forge gitlab --owner dev/sandbox --id r12a1 --poll 0 --summary "$WORK/summary" "$@" 2>&1; }
gl_repos() { ruby -rjson -e 'puts JSON.parse(File.read(ARGV[0]))["projects"].values.map { |p| p["key"] }.sort.join(" ")' "$FAKE_FORGE_ROOT/state.json"; }
GL_KEPT="dev/sandbox/precious dev/sandbox/ws-acceptance-notes dev/sandbox/ws-acceptance-r2a1 dev/sandbox/ws-acceptance-r5a1 dev/ws-acceptance-r3a1"

gl_forge "$GREEN" "$GREEN"
rc=0; out=$(gl_run) || rc=$?
check "green when both first pipelines are (rc $rc: $out)" [ "$rc" -eq 0 ]
check "it runs new, add-app --new and add-atom --new in the group" [ "$(cat "$FAKE_FORGE_ROOT/commands")" = "\
new ws-acceptance-r12a1 --forge gitlab --owner dev/sandbox
add-app --new $APP --forge gitlab --owner dev/sandbox
add-atom --new $ATOM --forge gitlab --owner dev/sandbox" ]
check "the private ATOM's gem server is one that never resolves" [ "$(cat "$FAKE_FORGE_ROOT/gem-server")" = https://gems.example.invalid ]
check "its projects and the old leftover are deleted, nothing else" [ "$(gl_repos)" = "$GL_KEPT" ]
check "every call goes to \$GITLAB_HOST" lacks '"host":"gitlab.com"' "$(cat "$FAKE_FORGE_ROOT/calls.jsonl")"

gl_forge "$GREEN" "$(gl_red "$(gl_job atom-ci-publish failed false),$(gl_job semgrep-sast failed true)")"
rc=0; out=$(gl_run) || rc=$?
check "a red job is red, a refused gem push too (rc $rc)" [ "$rc" -eq 1 ]
check "only that job is named, not the allowed failure nor the skipped one" [ "$(cat "$WORK/summary")" = "- $ATOM: job atom-ci-publish: failed (script_failure)" ]
check "the job's log is kept in the output" has "log of the red job in $ATOM" "$out"
check "the projects are deleted" [ "$(gl_repos)" = "$GL_KEPT" ]

gl_forge '{"polls":2,"conclusion":"failed","yaml_errors":"remote file not found","jobs":[]}' '{"polls":2,"conclusion":"skipped","jobs":[]}'
rc=0; gl_run > /dev/null || rc=$?
check "a pipeline with an invalid file and one that ran nothing are red (rc $rc)" [ "$rc $(sort "$WORK/summary")" = "1 \
- $APP: the pipeline ended in failed with no red job: remote file not found
- $ATOM: the pipeline ended in skipped with no red job" ]

gl_forge '{"polls":null}' '{"polls":4,"error":2,"conclusion":"success","jobs":[]}'
rc=0; gl_run --timeout 0 > /dev/null || rc=$?
check "a pipeline that never ends is red at the timeout (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q "no finished first run after 0 minutes" "$1"' "$rc" "$WORK/summary"
check "and its projects are deleted" [ "$(gl_repos)" = "$GL_KEPT" ]

gl_forge "$GREEN" "$GREEN"
rc=0; out=$(FAKE_GITLAB_DELETION=delayed gl_run) || rc=$?
check "where GitLab delays deletions, the projects are removed at once (rc $rc)" [ "$rc $(gl_repos)" = "0 $GL_KEPT" ]
gl_forge "$GREEN" "$GREEN"
rc=0; out=$(FAKE_GITLAB_DELETION=kept gl_run) || rc=$?
check "where it forbids that, they are left marked, and said (rc $rc)" bash -c '[ "$0" -eq 0 ] && grep -q "$2 is marked for deletion" <<< "$1"' "$rc" "$out" "$APP"
gl_forge "$GREEN" "$GREEN"
rc=0; out=$(FAKE_GITLAB_UNDELETABLE=-r12a1-app gl_run) || rc=$?
check "a project that cannot be deleted is red, named (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q "$2 was NOT deleted" "$1"' "$rc" "$WORK/summary" "$APP"

echo "=== GitLab's pipeline (forge-acceptance/gitlab-ci.yml) ==="
CI_FILE=forge-acceptance/gitlab-ci.yml
# The script of a job's section, as the runner gives it to the shell.
ci_script() { ruby -ryaml -e 'y = YAML.load_file(ARGV[0]); puts (y[ARGV[1]] || {}).fetch(ARGV[2])' "$CI_FILE" "$1" "$2"; }
# ci <job> <section>: runs it in $WORK/project, this checkout and the fakes in place of what before_script fetches.
ci() {
  (cd "$WORK/project" && CI_PIPELINE_ID=12 CI_JOB_ID=1 ACCEPTANCE_GROUP=dev/sandbox CI_PROJECT_PATH=dev/sandbox/acceptance \
    CI_PIPELINE_URL=https://forge.example.test/p/12 bash -eo pipefail -c "$(cd "$REPO" && ci_script "$1" "$2")" 2>&1)
}
mkdir -p "$WORK/project"; ln -s "$REPO" "$WORK/project/.acceptance"
check "its before_script is valid shell" bash -n <(ci_script .forge-acceptance before_script)
image=$(sed -nE 's/^ *image: (postgres:[^ ]+).*/\1/p' workspace-template/generated/.devcontainer/docker-compose.yml)
check "its Postgres is the Workspace's ($image)" grep -q "name: $image " "$CI_FILE"
# gl_key <job> <key>: that key as JSON; gl_key "" <key> a top-level one.
gl_key() { ruby -ryaml -rjson -e 'y = YAML.load_file(ARGV[0]); y = y.fetch(ARGV[1]) unless ARGV[1].empty?; puts y[ARGV[2]].to_json' "$CI_FILE" "$1" "$2"; }
check "only a schedule, a person or its own candidate search starts it" \
  [ "$(ruby -ryaml -e 'puts YAML.load_file(ARGV[0])["workflow"]["rules"].map { |r| r["if"] }' "$CI_FILE" | grep -oE '"(schedule|web|parent_pipeline|push|poll)"' | tr -d '"' | sort -u | xargs)" = "parent_pipeline poll schedule web" ]
echo "--- a candidate image (#119)"
check "its pipeline is named after the digest, how the search knows it was tested, and runs in that image" \
  [ "$(ruby -ryaml -rjson -e 'puts YAML.load_file(ARGV[0])["workflow"]["rules"][0].to_json' "$CI_FILE")" = '{"if":"$CI_PIPELINE_SOURCE == \"parent_pipeline\" && $ACCEPTANCE_DIGEST","variables":{"ACCEPTANCE_PIPELINE":"Candidate $ACCEPTANCE_DIGEST","ACCEPTANCE_DEV_IMAGE":"gabrieletassoni/vscode-devcontainers-thecore@$ACCEPTANCE_DIGEST"}}' ]
check "the search is the poll schedule's only job, the nightly schedule never runs it" \
  [ "$(gl_key candidate rules)" = '[{"if":"$CI_PIPELINE_SOURCE == \"schedule\" && $ACCEPTANCE_CANDIDATES == \"poll\""}]' ]
check "it hands the digest, and nothing else, to a pipeline of its own" \
  [ "$(gl_key candidate-acceptance variables) $(gl_key candidate-acceptance inherit) $(gl_key candidate-acceptance trigger)" \
    = '{"ACCEPTANCE_DIGEST":"$CANDIDATE_DIGEST"} {"variables":false} {"include":[{"local":".gitlab-ci.yml"}]}' ]
check "after the acceptance comes its record, then the promotion, then the report, which names a refused promotion too" \
  [ "$(gl_key "" stages)" = '["candidate","acceptance","passed","promote","report"]' ]
check "the report runs in the released image, never the candidate's: a broken candidate must still be reported" \
  [ "$(gl_key forge-acceptance-report image)" = '"gabrieletassoni/vscode-devcontainers-thecore:3"' ]
# pipeline NAME=VALUE...: the jobs GitLab puts in a pipeline with those variables, each with its `when`, by
# the first of its rules that matches; "none" when the workflow's rules refuse the pipeline.
pipeline() { ruby -ryaml -e '
  y = YAML.load_file(ARGV.shift); vars = ARGV.to_h { |a| a.split("=", 2) }
  holds = lambda do |rule|
    next true unless rule["if"]
    raise "not understood: #{rule["if"]}" unless rule["if"].gsub(/\$\w+|"[^"]*"|==|&&|\|\||\s/, "").empty?
    eval(rule["if"].gsub(/\$(\w+)(\s*==)?/) { $2 ? "vars.fetch(%p, %p) ==" % [$1, ""] : "!vars.fetch(%p, %p).empty?" % [$1, ""] })
  end
  abort "none" unless y["workflow"]["rules"].find(&holds)
  jobs = y.select { |name, j| j.is_a?(Hash) && j["stage"] && !name.start_with?(".") }
  puts jobs.filter_map { |name, j|
    rule = j["rules"].find(&holds)
    "#{name}:#{rule["when"] || "on_success"}" if rule && rule["when"] != "never"
  }.join(" ")' "$CI_FILE" "$@" 2>&1; }
# runs DESC JOBS NAME=VALUE...
runs() { local desc=$1 want=$2 got; shift 2; got=$(pipeline "$@") || true; check "$desc ($got)" [ "$got" = "$want" ]; }
full="forge-acceptance:on_success forge-acceptance-report:on_failure"
runs "the nightly schedule runs the acceptance and its report" "$full" CI_PIPELINE_SOURCE=schedule
runs "so does a person" "$full" CI_PIPELINE_SOURCE=web
runs "the poll schedule only searches: it never runs the acceptance itself" "candidate:on_success candidate-acceptance:on_success" \
  CI_PIPELINE_SOURCE=schedule ACCEPTANCE_CANDIDATES=poll
passed="forge-acceptance:on_success candidate-passed:on_success forge-acceptance-report:on_failure"
runs "a candidate's pipeline runs the acceptance, records it when green, and reports" "$passed" CI_PIPELINE_SOURCE=parent_pipeline ACCEPTANCE_DIGEST=sha256:12ab
runs "also when the poll's variable reaches it" "$passed" CI_PIPELINE_SOURCE=parent_pipeline ACCEPTANCE_DIGEST=sha256:12ab ACCEPTANCE_CANDIDATES=poll
runs "with no candidate it only says so" "no-candidate:on_success" CI_PIPELINE_SOURCE=parent_pipeline ACCEPTANCE_DIGEST=
runs "a push starts nothing" none CI_PIPELINE_SOURCE=push
# curl as the record's job calls it: its arguments, and the file it uploads.
mkdir -p "$WORK/curl-bin"
printf '#!/bin/bash\nprintf "%%s\\n" "$@" > "%s/curl-args"\nexit "${CURL_RC:-0}"\n' "$WORK" > "$WORK/curl-bin/curl"; chmod +x "$WORK/curl-bin/curl"
passed_job() { PATH="$WORK/curl-bin:$PATH" CI_JOB_TOKEN=job-token CI_API_V4_URL=https://forge.example.test/api/v4 CI_PROJECT_ID=9 \
  ACCEPTANCE_DIGEST=sha256:12ab ci candidate-passed script; }
rc=0; out=$(passed_job) || rc=$?
check "the record is a package of the acceptance project named after the digest (rc $rc: $out)" \
  [ "$rc $(tail -1 "$WORK/curl-args")" = "0 https://forge.example.test/api/v4/projects/9/packages/generic/candidate-passed/12ab/passed" ]
check "written with the job's own token, which the log does not show" \
  bash -c 'grep -qx "JOB-TOKEN: job-token" "$0" && ! grep -q job-token <<< "$1"' "$WORK/curl-args" "$out"
rc=0; CURL_RC=22 passed_job > /dev/null || rc=$?
check "a record GitLab refuses is red, so nothing is promoted (rc $rc)" [ "$rc" != 0 ]
check "it runs in the released image" [ "$(gl_key candidate-passed image)" = '"gabrieletassoni/vscode-devcontainers-thecore:3"' ]
check "the search's script is valid shell" bash -n <(ci_script candidate script)

gl_forge "$GREEN" "$GREEN"
rc=0; out=$(GITLAB_TOKEN= ci forge-acceptance script) || rc=$?
check "without the token it is red and creates nothing (rc $rc)" bash -c '[ "$0" -eq 1 ] && [ ! -e "$1/commands" ] && grep -q ACCEPTANCE_GITLAB_TOKEN "$2"' "$rc" "$FAKE_FORGE_ROOT" "$WORK/project/acceptance-summary"
rc=0; out=$(GITLAB_TOKEN=x STUB_FAIL=add-app ci forge-acceptance script) || rc=$?
check "its script is a run in the group, red with its summary (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q "add-app --new $2. failed" "$1"' "$rc" "$WORK/project/acceptance-summary" "$APP"
printf '{"next_id":100,"projects":{"1":{"id":1,"key":"dev/sandbox/%s"},"2":{"id":2,"key":"dev/sandbox/precious"}}}' "$APP" > "$FAKE_FORGE_ROOT/state.json"
rc=0; out=$(GITLAB_TOKEN=x ci forge-acceptance after_script) || rc=$?
check "its after_script deletes that run's projects (rc $rc)" [ "$rc $(gl_repos)" = "0 dev/sandbox/precious" ]
rc=0; out=$(ci forge-acceptance-report script) || rc=$?
check "the report job opens the issue (rc $rc: $out)" bash -c '[ "$0" -eq 0 ] && [ "$(wc -l <<< "$1")" -eq 1 ]' "$rc" "$(calls | grep issues)"
check "it does not ask to hold releases back: each one passes its own acceptance" lacks "is not released" "$(calls)"
for text in "each build passes its own acceptance" "POST projects/dev%2Fsandbox%2Facceptance/issues " '"labels":"needs-triage"' https://forge.example.test/p/12 "failed"; do
  check "the issue holds $text" has "$text" "$(calls)"
done
rc=0; out=$(ci forge-acceptance-report script) || rc=$?
check "the next red night comments on it (rc $rc)" has "POST projects/dev%2Fsandbox%2Facceptance/issues/1/notes " "$(calls | tail -1)"

rm -f "$WORK/project/acceptance-summary"
rc=0; out=$(ACCEPTANCE_DIGEST=sha256:12ab ci forge-acceptance-report script) || rc=$?
check "a red candidate is reported there too, by digest (rc $rc)" has "Candidate sha256:12ab was not released, or only in part. If its acceptance is green, its promotion was refused, failed or was cut short: its log names each tag it moved." "$(calls | tail -1)"

echo "=== usage ==="
for args in "" "run --forge github --owner o" "run --forge nope --owner o --id r1a1" "report --forge github --repo o/r" "nope --forge github"; do
  rc=0; bin/forge-acceptance $args > /dev/null 2>&1 || rc=$?
  check "'$args' is a usage error (rc $rc)" [ "$rc" -eq 2 ]
done

echo; echo "$PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
