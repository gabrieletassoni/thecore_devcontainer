#!/bin/bash
# Test suite for bin/maintainer-setup, the guided GitHub and registry setup of spec #101 (#102), against
# stand-ins for GitHub and RubyGems (test/fixtures/maintainer-setup: an HTTP stand-in, a fake gh and a
# fake browser that does what each page asks): no real account, App, organisation or gem is touched.
# Cases: a full run, a run stopped half way and resumed, a run with nothing left to do, refused steps.
# Usage: bash test/maintainer-setup.sh
# Needs Ruby only: on a host without Ruby run it in the dev image (docs/agents/testing.md).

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
PIDS=()
trap 'for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null || true; done; rm -rf "$WORK"' EXIT
FIX=$REPO/test/fixtures/maintainer-setup
export PATH="$FIX:$PATH"
GEMS="model_driven_api thecore_auth_commons thecore_backend_commons thecore_background_jobs thecore_dataentry_commons
thecore_download_documents thecore_generators thecore_print_commons thecore_settings thecore_tcp_debug thecore_ui_commons
thecore_ui_rails_admin"

# A fresh stand-in whose scenario is $1 (JSON); sets STANDIN_ROOT and STANDIN_URL.
N=0
standin() {
  export STANDIN_ROOT=$WORK/standin-$((++N))
  mkdir -p "$STANDIN_ROOT"
  printf '%s' "${1:-{\}}" > "$STANDIN_ROOT/scenario.json"
  ruby "$FIX/stand-in" "$STANDIN_ROOT" 2> "$STANDIN_ROOT/stand-in.log" &
  PIDS+=($!)
  for _ in $(seq 100); do [ -f "$STANDIN_ROOT/port" ] && break; sleep 0.1; done
  export STANDIN_URL=http://127.0.0.1:$(cat "$STANDIN_ROOT/port")
}
# Runs the command with standard input $1 (each line one answer), against the current stand-in.
run() {
  printf '%b' "$1" | MAINTAINER_SETUP_GITHUB_API=$STANDIN_URL/api MAINTAINER_SETUP_GITHUB_WEB=$STANDIN_URL/web \
    MAINTAINER_SETUP_RUBYGEMS=$STANDIN_URL/rubygems MAINTAINER_SETUP_BROWSER=${BROWSER_STANDIN:-$FIX/browser} \
    MAINTAINER_SETUP_STATE=$STANDIN_ROOT/progress.json MAINTAINER_SETUP_WAIT=${WAIT:-20} \
    bin/maintainer-setup 2>&1
}
st() { ruby -rjson -e 'd = JSON.parse(File.read(ARGV[0])); puts(eval(ARGV[1]))' "$STANDIN_ROOT/state.json" "$1"; }
calls() { grep -c "\"method\":\"$1\",\"path\":\"$2\"" "$STANDIN_ROOT/calls.jsonl" || true; }
# Every gem has exactly one trusted publisher: its repo, workflow atom-ci.yml of gabrieletassoni/thecore.
publishers_right() {
  ruby -rjson -e '
    d = JSON.parse(File.read(ARGV[0]))["publishers"]
    ok = ARGV[1].split.all? do |g|
      d[g] == [{ "repository_owner" => "gabrieletassoni", "repository_name" => g, "workflow_filename" => "atom-ci.yml",
                 "environment" => nil, "workflow_repository_owner" => "gabrieletassoni", "workflow_repository_name" => "thecore" }]
    end
    exit(ok ? 0 : 1)' "$STANDIN_ROOT/state.json" "$GEMS"
}
# No secret the run handled is in its output or in the progress file.
no_secret() {
  local out=$1 pem; pem=$(st 'd["app"]["pem"].lines[1]' | tr -d '\n')
  lacks "$pem" "$out" && lacks "rubygems_good" "$out" && lacks "ghs_standin" "$out" && lacks "gho_standin" "$out" &&
    lacks "standin-client-secret" "$out" && ! grep -qF -- "$pem" "$STANDIN_ROOT/progress.json" &&
    ! grep -qE 'rubygems_|ghs_|gho_|PRIVATE KEY' "$STANDIN_ROOT/progress.json"
}

echo "=== usage ==="
rc=0; out=$(bin/maintainer-setup --help 2>&1) || rc=$?
check "--help exits 0 (rc $rc)" [ "$rc" -eq 0 ]
for text in "organisation thecore-acceptance" "nightly acceptance's GitHub App" "RubyGems trusted publishers of the 12 ATOM gems" \
  "trusted publisher on Open VSX" "Visual Studio Marketplace"; do
  check "--help names what it sets up: $text" has "$text" "$out"
done
check "--help says the nightly-watcher App command follows" has "nightly-watcher" "$out"
rc=0; bin/maintainer-setup --bogus > /dev/null 2>&1 || rc=$?
check "an unknown option is a usage error (rc $rc)" [ "$rc" -eq 2 ]

echo "=== a full run ==="
standin '{"rubygems_keys":{"rubygems_good":{}},"publishers":{"thecore_settings":[{"repository_owner":"gabrieletassoni","repository_name":"thecore_settings","workflow_filename":"atom-ci.yml","environment":null,"workflow_repository_owner":"gabrieletassoni","workflow_repository_name":"thecore"}]}}'
rc=0; out=$(run '\n\nrubygems_good\n\n\n') || rc=$?
check "every step done (rc $rc)" [ "$rc" -eq 0 ]
check "the organisation page was opened and the organisation exists" bash -c \
  'grep -q /web/account/organizations/new "$0/opened" && [ "$1" = thecore-acceptance ]' "$STANDIN_ROOT" "$(st 'd["org"]["login"]')"
check "the App is created in the organisation from the manifest" [ "$(st 'd["manifests"].map { |m| m["created_in"] }.join(",")')" = thecore-acceptance ]
check "the manifest asks for the least permissions" [ "$(st 'd["manifests"][0]["default_permissions"].sort.to_h.to_json')" = \
  '{"actions":"read","administration":"write","contents":"write","metadata":"read","workflows":"write"}' ]
check "the App is private (installable only on the organisation), no webhook, no events" \
  [ "$(st 'm = d["manifests"][0]; [m["public"], m.dig("hook_attributes", "active"), m["default_events"]].to_json')" = '[false,false,[]]' ]
check "the manifest returns to this computer only" has "http://127.0.0.1:" "$(st 'd["manifests"][0]["redirect_url"]')"
check "the App id and private key are stored as secrets of thecore_devcontainer" \
  [ "$(st 's = d["secrets"]["gabrieletassoni/thecore_devcontainer"]; [s["ACCEPTANCE_APP_ID"] == d["app"]["id"].to_s, s["ACCEPTANCE_APP_PRIVATE_KEY"] == d["app"]["pem"]].to_json')" = '[true,true]' ]
check "the installation page was opened" grep -q "/web/apps/thecore-acceptance-nightly/installations/new" "$STANDIN_ROOT/opened"
check "a token was minted and the organisation's repos listed with it" bash -c \
  '[ "$0" = true ] && grep -qF "thecore-acceptance/existing-repo" <<< "$1"' "$(st 'd["listed_with_installation_token"]')" "$out"
check "the installation token is revoked afterwards" [ "$(st 'd["installation_token_revoked"]')" = true ]
check "the RubyGems key page was opened" grep -q "/rubygems/profile/api_keys/new" "$STANDIN_ROOT/opened"
check "each gem's trusted publisher is registered once, with the expected values" publishers_right
check "a gem already registered is not registered again" [ "$(calls POST /rubygems/api/v1/gems/thecore_settings/trusted_publishers)" = 0 ]
check "each gem's publisher is read back" [ "$(grep -c '"method":"GET","path":"/rubygems/api/v1/gems/.*/trusted_publishers"' "$STANDIN_ROOT/calls.jsonl")" -ge 24 ]
check "the Open VSX and Marketplace pages were opened" bash -c \
  'grep -q open-vsx.org "$0/opened" && grep -q marketplace.visualstudio.com "$0/opened"' "$STANDIN_ROOT"
check "the steps that cannot be read back say so and what proves them" [ "$(grep -c "cannot be read back.*the extension's next release proves it" <<< "$out")" = 2 ]
check "the values for Open VSX and the Marketplace are given" bash -c \
  'grep -q thecore_code_extension <<< "$0" && grep -q main.yml <<< "$0"' "$out"
check "the end names the nightly-watcher command that follows" has "nightly-watcher" "$out"
check "no secret printed or kept" no_secret "$out"

echo "=== nothing left to do ==="
before=$(st 'd["secret_writes"]')
rc=0; out=$(run '') || rc=$?
check "a run with every step done needs no input and ends green (rc $rc: $out)" [ "$rc" -eq 0 ]
check "it creates no second App and stores no secret again" bash -c \
  '[ "$0" = 1 ] && [ "$1" = "$2" ]' "$(st 'd["manifests"].size')" "$before" "$(st 'd["secret_writes"]')"
check "the token check it cannot repeat without the key names the run that does it" has "Every nightly forge acceptance proves it" "$out"

echo "=== stopped half way, then resumed ==="
standin '{"rubygems_keys":{"rubygems_good":{}}}'
rc=0; out=$(run '\n\n') || rc=$?
check "standard input ending at the RubyGems key stops the run, not done (rc $rc)" [ "$rc" -eq 1 ]
check "it says to run it again" has "run it again" "$out"
check "the App was stored before stopping" [ "$(st 'd["secrets"]["gabrieletassoni/thecore_devcontainer"].keys.sort.join(",")')" = "ACCEPTANCE_APP_ID,ACCEPTANCE_APP_PRIVATE_KEY" ]
rc=0; out=$(run 'rubygems_good\n\n\n') || rc=$?
check "the resumed run ends with every step done (rc $rc)" [ "$rc" -eq 0 ]
check "it skipped the organisation and the App" bash -c \
  '[ "$(grep -c account/organizations/new "$0/opened")" = 1 ] && [ "$1" = 1 ]' "$STANDIN_ROOT" "$(st 'd["manifests"].size')"
check "and registered the gems" publishers_right
check "no secret printed or kept" no_secret "$out"

echo "=== RubyGems asks for a one-time code ==="
standin '{"rubygems_keys":{"rubygems_good":{"otp":"654321"}}}'
rc=0; out=$(run '\n\nrubygems_good\n654321\n\n\n') || rc=$?
check "the code is asked for and the gems are registered (rc $rc)" bash -c '[ "$0" -eq 0 ]' "$rc"
check "every publisher right" publishers_right
check "the code is not printed" lacks 654321 "$out"

echo "=== refused steps ==="
standin '{"rubygems_keys":{"rubygems_noscope":{"refuse":true}}}'
rc=0; out=$(run '\n\nrubygems_noscope\n') || rc=$?
check "a key RubyGems refuses stops the run (rc $rc)" [ "$rc" -eq 1 ]
check "naming the gem and RubyGems' answer" has "This API key cannot perform the specified action" "$out"
check "and the scope the key needs" has "Configure trusted publishers" "$out"
check "the key is not printed" lacks rubygems_noscope "$out"
check "nothing registered" [ "$(st 'd["publishers"].values.flatten.size')" = 0 ]

standin '{"org_on_open":false}'
rc=0; out=$(run '\n') || rc=$?
check "an organisation still missing after the page is asked for again, and the run stops at end of input (rc $rc)" \
  bash -c '[ "$0" -eq 1 ] && grep -q "thecore-acceptance is not there yet" <<< "$1"' "$rc" "$out"
check "no App created without the organisation" [ "$(st '(d["manifests"] || []).size')" = 0 ]

standin '{"selection":"selected"}'
rc=0; out=$(run '\n\n') || rc=$?
check "an App installed on selected repos only is refused, saying to choose all (rc $rc)" \
  bash -c '[ "$0" -eq 1 ] && grep -q "All repositories" <<< "$1"' "$rc" "$out"

# refused_app DESC TEXT: the run stops, saying TEXT, with no secret stored, printed or kept.
refused_app() {
  local rc=0; out=$(run '\n\n') || rc=$?
  check "$1 (rc $rc: $(tail -1 <<< "$out"))" bash -c '[ "$0" -eq 1 ] && grep -qF -- "$2" <<< "$1"' "$rc" "$out" "$2"
  check "  and nothing is stored" [ "$(st 'd["secrets"].size')" = 0 ]
}
standin '{"org_role":"member"}'
refused_app "an organisation of that name owned by someone else is refused" "exists but you are not its owner"
standin '{"org_role":"admin","app":true}'
refused_app "an App whose key was not stored, what a run cut short leaves, is refused with the page to delete it" \
  "/web/organizations/thecore-acceptance/settings/apps/thecore-acceptance-nightly/advanced"
standin '{"org_role":"admin","app_owner":"someone-else"}'
refused_app "an App created under another account is refused" "created under someone-else, not thecore-acceptance"
no_secret "$out" && ok "  no secret printed or kept" || fail "  no secret printed or kept"
standin '{"org_role":"admin","app_permissions":{"actions":"read","metadata":"read"}}'
refused_app "an App with other permissions than asked is refused before its key is stored" 'permissions are {"actions":"read","metadata":"read"}'
check "  saying to delete it" has "delete it at $STANDIN_URL/web/organizations/thecore-acceptance/settings/apps/thecore-acceptance-nightly/advanced" "$out"
rc=0; out=$(run '\n\n') || rc=$?
check "  and the next run does not take it for done (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q "its key was not stored" <<< "$1"' "$rc" "$out"
standin '{"org_role":"admin"}'
BROWSER_STANDIN=true WAIT=1 refused_app "a browser GitHub never sends back stops the wait" "GitHub did not send the browser back"

standin '{"rubygems_keys":{"rubygems_good":{"otp":"654321"}}}'
rc=0; out=$(run '\n\nrubygems_good\n1\n2\n3\n') || rc=$?
check "three wrong one-time codes stop the run (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q "refused the one-time code three times" <<< "$1"' "$rc" "$out"
check "nothing registered" [ "$(st 'd["publishers"].values.flatten.size')" = 0 ]

standin '{"login":"someone-else"}'
rc=0; out=$(run '') || rc=$?
check "gh logged in as another account is refused at the start (rc $rc)" \
  bash -c '[ "$0" -eq 1 ] && grep -q "gabrieletassoni" <<< "$1"' "$rc" "$out"
check "naming the account it found" has "someone-else" "$out"

standin
rc=0; out=$(FAKE_GH_AUTH=none run '') || rc=$?
check "gh not logged in is refused with how to log in (rc $rc)" bash -c '[ "$0" -eq 1 ] && grep -q "gh auth login" <<< "$1"' "$rc" "$out"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
