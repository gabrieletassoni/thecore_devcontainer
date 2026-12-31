#!/bin/bash
# Test suite for the release gate (#118): main.yml pushes the images only after the GitHub forge
# acceptance (forge-acceptance.yml, called) passed on the same commit, and a red one is named in the
# run summary by bin/release-gate-summary.
# Usage: bash test/release-gate.sh
# Reads the workflows and runs the summary script on fixtures: needs Ruby, no docker, no network.

set -euo pipefail
cd "$(dirname "$0")/.."

PASS=0; FAIL=0
ok() { echo "  ok: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
check() { local desc=$1; shift; if "$@"; then ok "$desc"; else fail "$desc"; fi; }
has() { grep -qF -- "$1" <<< "$2"; }
lacks() { ! has "$@"; }

BUILD=.github/workflows/main.yml
ACCEPTANCE=.github/workflows/forge-acceptance.yml
CALLED=./$ACCEPTANCE

# wf <file> '<ruby expression>' with y (the workflow, `on` as "on"), jobs, and gated(id): whether the
# job needs, directly or through other jobs, the job calling the acceptance.
wf() { ruby -ryaml -rjson -e '
  y = YAML.safe_load(File.read(ARGV[0]), aliases: false).transform_keys { |k| k == true ? "on" : k }
  jobs = y["jobs"] || {}
  callers = jobs.select { |_, j| j["uses"] == ARGV[2] }.keys
  needs = ->(id) { Array(jobs.dig(id, "needs")) }
  gated = ->(id, seen = []) { needs.(id).any? { |n| callers.include?(n) || (!seen.include?(n) && gated.(n, seen + [n])) } }
  puts eval(ARGV[1])' "$1" "$2" "$CALLED"; }

echo "=== the gate ($BUILD) ==="
check "it runs on push to release/3, every night and by hand" \
  [ "$(wf "$BUILD" '[y["on"]["push"]["branches"], y["on"].key?("schedule"), y["on"].key?("workflow_dispatch")].inspect')" = '[["release/3"], true, true]' ]
check "one job calls the forge acceptance of this same checkout" [ "$(wf "$BUILD" 'callers.size')" = 1 ]
check "it passes the App's two secrets by name, nothing else" \
  [ "$(wf "$BUILD" 'jobs[callers[0]]["secrets"].to_json')" = '{"ACCEPTANCE_APP_ID":"${{ secrets.ACCEPTANCE_APP_ID }}","ACCEPTANCE_APP_PRIVATE_KEY":"${{ secrets.ACCEPTANCE_APP_PRIVATE_KEY }}"}' ]
check "it gives the acceptance only what its jobs declare (contents read, issues write)" \
  [ "$(wf "$BUILD" 'jobs[callers[0]]["permissions"].sort.inspect')" = '[["contents", "read"], ["issues", "write"]]' ]
check "the workflow itself grants only contents read" [ "$(wf "$BUILD" 'y["permissions"].to_json')" = '{"contents":"read"}' ]
pushing='jobs.select { |_, j| j.to_s.match?(/bin\/build\b|bin\/push|docker push|docker-push|image-release github-release|build-push-action/) }.keys'
check "a job pushes the images" [ "$(wf "$BUILD" "$pushing.size")" -ge 1 ]
check "every job that pushes or releases needs the acceptance" [ "$(wf "$BUILD" "$pushing.reject { |id| gated.(id) }.inspect")" = '[]' ]
check "and none runs it anyway when the acceptance is not green (no always(), failure() or cancelled())" \
  [ "$(wf "$BUILD" "$pushing.select { |id| jobs[id][\"if\"].to_s.match?(/always|failure|cancelled|!/) }.inspect")" = '[]' ]
check "only release/3 is built and announced: a run started by hand on another branch stops at the acceptance" \
  [ "$(wf "$BUILD" "$pushing.map { |id| jobs[id]['if'] }.uniq.to_json")" = "[\"github.ref == 'refs/heads/release/3'\"]" ]
check "there is no input, so nothing skips the gate" [ "$(wf "$BUILD" 'y["on"].values.compact.select { |t| t.is_a?(Hash) && t.key?("inputs") }.size')" = 0 ]
check "no job of it skips the acceptance by condition" [ "$(wf "$BUILD" 'jobs[callers[0]].key?("if")')" = false ]
check "a red acceptance is named in the run summary" \
  [ "$(wf "$BUILD" 'jobs.values.select { |j| j["needs"].to_s.include?(callers[0]) && j["if"].to_s.include?("always()") && j.to_s.include?("bin/release-gate-summary") && j.to_s.include?("GITHUB_STEP_SUMMARY") }.size')" = 1 ]
check "that job may read the run's jobs, nothing more" \
  [ "$(wf "$BUILD" 'jobs.values.find { |j| j.to_s.include?("bin/release-gate-summary") }["permissions"].to_json')" = '{"actions":"read"}' ]

echo "=== the candidate (#119) ==="
PROMOTE=.github/workflows/promote.yml
steps='jobs["build-and-push-to-docker-hub"]["steps"]'
# at <text>: the index of the build job's step holding it.
at() { wf "$BUILD" "$steps.index { |s| s.to_s.include?('$1') }.to_i"; }
check "each build has a candidate tag of its own" \
  [ "$(wf "$BUILD" 'jobs["build-and-push-to-docker-hub"]["env"]["CANDIDATE"]')" = '${{ github.run_id }}-${{ github.run_attempt }}' ]
check "built, recorded, its record kept, and only then announced to GitLab" \
  [ "$(at bin/build)" -lt "$(at 'image-release record')" -a "$(at 'image-release record')" -lt "$(at upload-artifact)" -a "$(at upload-artifact)" -lt "$(at 'image-release announce')" ]
check "the record lasts 14 days, as the candidate tags do" \
  [ "$(wf "$BUILD" "$steps.find { |s| s['uses'].to_s.include?('upload-artifact') }['with'].slice('name', 'retention-days', 'if-no-files-found').to_json")$(at 'image-release cleanup --days 14' | sed 's/^[1-9].*/ cleaned/')" \
    = '{"name":"${{ steps.record.outputs.artifact }}","retention-days":14,"if-no-files-found":"error"} cleaned' ]
check "the night is red when the last candidate was never promoted, without holding the build" \
  [ "$(wf "$BUILD" 'id, j = jobs.find { |_, x| x.to_s.include?("image-release overdue") }; [j["if"], jobs.values.any? { |x| Array(x["needs"]).include?(id) }].to_json')" = "[\"github.event_name == 'schedule'\",false]" ]

check "the build makes no GitHub Release and may write nothing in the repo: that is the promotion's" \
  [ "$(wf "$BUILD" '[y.to_s.include?("github-release"), jobs.values.map { |j| j.dig("permissions", "contents") }.include?("write")].to_json')" = '[false,false]' ]

echo "=== the promotion ($PROMOTE) ==="
check "it is started only on demand, with one digest; skipping GitLab's result is off unless asked for" \
  [ "$(wf "$PROMOTE" '[y["on"].keys, y["on"]["workflow_dispatch"]["inputs"].transform_values { |i| i.slice("required", "type", "default") }].to_json')" \
    = '[["workflow_dispatch"],{"digest":{"required":true,"type":"string"},"without_gitlab":{"required":false,"type":"boolean","default":false}}]' ]
check "the promotion is told who started it, as GitHub knows it, and whether GitLab is skipped" \
  [ "$(wf "$PROMOTE" 's = jobs.values[0]["steps"].find { |x| x["run"].to_s.include?("image-release promote") }; [s["env"].slice("STARTER", "WITHOUT_GITLAB"), s["run"].include?(%q(--starter "$STARTER" --without-gitlab "$WITHOUT_GITLAB"))].to_json')" \
    = '[{"STARTER":"${{ github.event.sender.type }}","WITHOUT_GITLAB":"${{ inputs.without_gitlab }}"},true]' ]
check "from release/3's own copy" [ "$(wf "$PROMOTE" 'jobs.values.map { |j| j["if"] }.uniq.to_json')" = "[\"github.ref == 'refs/heads/release/3'\"]" ]
check "one at a time, none cut short" [ "$(wf "$PROMOTE" 'y["concurrency"].to_json')" = '{"group":"promote-images","cancel-in-progress":false}' ]
check "its run is found by the digest" [ "$(wf "$PROMOTE" 'y["run-name"]')" = 'Promote ${{ inputs.digest }}' ]
check "the digest reaches no script as text" [ "$(wf "$PROMOTE" 'jobs.values.flat_map { |j| j["steps"] }.count { |s| s["run"].to_s.include?("${{") }')" = 0 ]
check "it may read the runs and write the GitHub Release, nothing more" \
  [ "$(wf "$PROMOTE" '[y["permissions"], *jobs.values.map { |j| j["permissions"] }].to_json')" = '[{"contents":"read"},{"actions":"read","contents":"write"}]' ]
check "the tags move before the GitHub Release is made, and nothing is built" \
  [ "$(wf "$PROMOTE" 's = jobs.values[0]["steps"].map(&:to_s); [s.index { |x| x.include?("image-release promote") } < s.index { |x| x.include?("image-release github-release") }, s.join.match?(/docker build|bin\/build/)].to_json')" = '[true,false]' ]

check "Trivy scans what a promotion released, and is red on findings after each" \
  [ "$(wf .github/workflows/trivy.yml '[y["on"]["workflow_run"]["workflows"], jobs["scan"]["steps"].filter_map { |s| s["if"] }.uniq].to_json')" = "[[\"$(wf "$PROMOTE" 'y["name"]')\"],[\"github.event_name == 'workflow_run'\"]]" ]

echo "=== the acceptance, called ($ACCEPTANCE) ==="
check "it can be called, with the App's two secrets (not required: the token check names missing ones) and no input" \
  [ "$(wf "$ACCEPTANCE" 'c = y["on"]["workflow_call"]; [c["inputs"], c["secrets"].transform_values { |s| s["required"] }].to_json')" = '[null,{"ACCEPTANCE_APP_ID":false,"ACCEPTANCE_APP_PRIVATE_KEY":false}]' ]
check "its nightly and manual runs stay" [ "$(wf "$ACCEPTANCE" '[y["on"].key?("schedule"), y["on"].key?("workflow_dispatch")].inspect')" = '[true, true]' ]
check "one acceptance at a time, whoever starts it, none cancelled by another" \
  [ "$(wf "$ACCEPTANCE" 'y["concurrency"].to_json')" = '{"group":"forge-acceptance","cancel-in-progress":false}' ]
check "its group is not the build's own (a shared one deadlocks the called run)" \
  [ "$(wf "$BUILD" 'y["concurrency"]["group"]')" != forge-acceptance ]
check "the red issue is the nightly's: a gated run does not open it" \
  has "contains(github.workflow_ref, '/.github/workflows/forge-acceptance.yml@')" "$(wf "$ACCEPTANCE" 'jobs["report"]["if"]')"

echo "=== the summary of a red gate (bin/release-gate-summary) ==="
# The run's jobs as `gh api --paginate .../actions/runs/<id>/jobs | jq -c '.jobs[]'` gives them.
job() { printf '{"name":"%s","conclusion":%s,"steps":[%s]}\n' "$@"; }
step() { printf '{"name":"%s","conclusion":%s}' "$1" "$2"; }
summary() { bin/release-gate-summary --result "$1" --sha 0123abc 2>&1; }

red=$( { job "Forge acceptance / acceptance" '"failure"' "$(step "Set up job" '"success"'),$(step "Build the dev image" '"failure"'),$(step "Delete what is left" '"skipped"')"
         job "Forge acceptance / report" '"skipped"' ""
         job "Not pushed" null "$(step "Set up job" null)"; } | summary failure)
check "it says the images of that commit were not pushed" has "The images of \`0123abc\` were not pushed: the forge acceptance is failure." "$red"
check "it names the failed step and its job" has '- `Forge acceptance / acceptance`: step `Build the dev image` failure' "$red"
check "and only that one" [ "$(grep -c '^- ' <<< "$red")" = 1 ]

late=$( { job "Forge acceptance / acceptance" '"cancelled"' "$(step "Create the repos and wait for their first run" '"cancelled"'),$(step "Delete what is left" '"success"')"; } | summary cancelled)
check "a run cancelled or timed out names the step it stopped in" has '- `Forge acceptance / acceptance`: step `Create the repos and wait for their first run` cancelled' "$late"

early=$( { job "Forge acceptance / acceptance" '"failure"' ""; } | summary failure)
check "a job that never ran a step is named as such" has '- `Forge acceptance / acceptance`: failure before any step' "$early"

none=$(summary failure < /dev/null)
check "with no job to show it still says why nothing was pushed" has "were not pushed: the forge acceptance is failure." "$none"
rc=0; bin/release-gate-summary --sha x < /dev/null > /dev/null 2>&1 || rc=$?
check "it refuses to run without --result (rc $rc)" [ "$rc" = 2 ]

echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
