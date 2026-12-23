#!/bin/bash
# PROTOTYPE #86: runs inside the dev image, /proto = this folder.
set -uo pipefail
export PATH=/usr/local/bundle/bin:$PATH
cd /proto
rm -rf gemserver /tmp/pub; mkdir -p gemserver/gems /tmp/pub
for a in atom_a atom_b; do
  cp -r atoms/$a /tmp/pub/$a
  echo 1.0.0 > /tmp/pub/$a/VERSION
  sed -i 's/ORIGIN = "local"/ORIGIN = "published"/' /tmp/pub/$a/lib/$a.rb
  (cd /tmp/pub/$a && gem build -q $a.gemspec -o /proto/gemserver/gems/$a-1.0.0.gem >/dev/null)
done
gem generate_index -q -d gemserver >/dev/null

APP=/proto/apps/host
cd $APP
rm -f Gemfile.lock Gemfile.workspace* ; rm -rf .bundle
bundle install --prefer-local --quiet || { echo "baseline install failed"; exit 1; }
sum() { sha256sum Gemfile Gemfile.lock | sha256sum | cut -c1-16; }
BASE=$(sum)
result() { echo "RESULT variant=$1 scenario=$2 check=$3 => $4"; }

origins() { # what each runner sees
  echo "  bin/rails test:          $(bin/rails test 2>/tmp/err | grep '\[host\]')"
  echo "    stderr warning: $(grep -c LINKED /tmp/err)"
  echo "  bundle exec rails test:  $(bundle exec rails test 2>/tmp/err | grep '\[host\]')"
  echo "    stderr warning: $(grep -c LINKED /tmp/err)"
  echo "  BUNDLE_GEMFILE=… bin/rails test: $(BUNDLE_GEMFILE=$APP/$(bundle config get gemfile --parseable | cut -d= -f2) bin/rails test 2>/tmp/err | grep '\[host\]')"
}

echo "== baseline (published)"; origins
for v in a b; do
  for scen in "atom_b" "atom_a" "atom_a atom_b"; do
    echo; echo "== variant $v, link: $scen"
    ruby /proto/link.rb $v $APP $scen
    bundle install --prefer-local --quiet 2>/tmp/inst; rc=$?
    result $v "$scen" "bundle install" "$([ $rc = 0 ] && echo ok || echo "FAIL $(cat /tmp/inst)")"
    echo "  warning on bundle install: $(grep -c LINKED /tmp/inst)"
    echo "  resolved: $(bundle list 2>/dev/null | grep atom_ | tr -s ' ' | paste -sd ' ')"
    origins
    result $v "$scen" "real files unchanged after link" "$([ "$(sum)" = "$BASE" ] && echo ok || echo FAIL)"
    ruby /proto/link.rb unlink $APP
    echo "  after unlink: $(bin/rails test 2>/dev/null | grep '\[host\]') ; $(bundle exec rails test 2>/dev/null | grep '\[host\]')"
    result $v "$scen" "real files unchanged after unlink" "$([ "$(sum)" = "$BASE" ] && echo ok || echo FAIL)"
    ls Gemfile.workspace* 2>/dev/null && result $v "$scen" "unlink cleanup" FAIL
  done
done
echo; echo "== Gemfile.workspace, variant a, link atom_a atom_b:"
ruby /proto/link.rb a $APP atom_a atom_b; cat Gemfile.workspace; ruby /proto/link.rb unlink $APP
echo "== Gemfile.workspace, variant b, link atom_a atom_b:"
ruby /proto/link.rb b $APP atom_a atom_b; cat Gemfile.workspace; ruby /proto/link.rb unlink $APP

# Realistic Gemfile shapes: group block, a multi-line declaration with options, and the ATOM
# declared in a file the Gemfile pulls in with eval_gemfile.
echo; echo "== host2: group, multi-line gem with require:, eval_gemfile"
rm -rf /tmp/ws; mkdir -p /tmp/ws/apps; cp -r /proto/apps/host /tmp/ws/apps/host2; cp -r /proto/atoms /tmp/ws/atoms
cd /tmp/ws/apps/host2; rm -rf Gemfile.lock Gemfile.workspace* .bundle
cat > Gemfile <<'G'
source "https://rubygems.org"

gem "railties", "~> 8.1.4"
group :test do
  gem "minitest", "~> 5.20"
end
eval_gemfile "Gemfile.atoms"
G
cat > Gemfile.atoms <<'G'
source "file:///proto/gemserver" do
  gem "atom_b",
      "~> 1.0",
      require: "atom_b"
end
G
bundle install --prefer-local --quiet >/dev/null 2>&1 || echo "host2 baseline install failed"
B2=$(sha256sum Gemfile Gemfile.atoms Gemfile.lock | sha256sum)
for v in a b; do
  for scen in "atom_b" "atom_a atom_b"; do
    ruby /proto/link.rb $v /tmp/ws/apps/host2 $scen
    bundle install --prefer-local --quiet 2>/tmp/inst; rc=$?
    result $v "host2 $scen" "bundle install" "$([ $rc = 0 ] && echo ok || echo "FAIL: $(grep -m1 -iE 'error|cannot|twice' /tmp/inst)")"
    echo "  bin/rails test: $(bin/rails test 2>/dev/null | grep '\[host\]')"
    ruby /proto/link.rb unlink /tmp/ws/apps/host2
    result $v "host2 $scen" "real files unchanged" "$([ "$(sha256sum Gemfile Gemfile.atoms Gemfile.lock | sha256sum)" = "$B2" ] && echo ok || echo FAIL)"
  done
done
