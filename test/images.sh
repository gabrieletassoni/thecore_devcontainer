#!/bin/bash
# Test suite for the four images and the two-stage app build (#78, spec #74 "Seam 2, images")
# Usage: bash test/images.sh
# Needs a docker daemon (plain or via sudo -n), Docker Hub (ruby base images) and rubygems.org.
# Builds thecore-runtime, thecore-common, the dev image and the deploy image locally, then the
# fixture app test/fixtures/two-stage-app through the shipped docker/Dockerfile; ~10 minutes cold.
#
# The images are tagged gabrieletassoni/<image>:images-test-<pid> (the Dockerfiles' FROM lines
# name gabrieletassoni/...:${THECORE_VERSION}), never pushed, and removed at the end.
# KEEP_IMAGES=1 keeps them for a look afterwards.

set -euo pipefail
cd "$(dirname "$0")/.."
REPO=$(pwd)

# The runtime image may not grow past this size. Raise it only deliberately, saying why in the
# commit: every production app image and every customer installation carries it. Measured at 538 MB
# when the budget was set (#78).
RUNTIME_BUDGET_MB=570

PASS=0; FAIL=0
ok() { echo "  ok: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

if docker info > /dev/null 2>&1; then DOCKER=(docker)
elif sudo -n docker info > /dev/null 2>&1; then DOCKER=(sudo -n docker)
else echo "ERROR: no docker daemon" >&2; exit 1; fi

V="images-test-$$"
RUNTIME=gabrieletassoni/thecore-runtime:$V
COMMON=gabrieletassoni/thecore-common:$V
DEV=gabrieletassoni/vscode-devcontainers-thecore:$V
DEPLOY=gabrieletassoni/thecore:$V
APP=thecore-test/two-stage-app:$$
APP_CONTAINER=thecore-test-two-stage-app-$$

WORK=$(mktemp -d)
cleanup() {
  "${DOCKER[@]}" rm -f "$APP_CONTAINER" > /dev/null 2>&1 || true
  if [ -z "${KEEP_IMAGES:-}" ]; then
    "${DOCKER[@]}" rmi -f "$APP" "$DEPLOY" "$DEV" "$COMMON" "$RUNTIME" > /dev/null 2>&1 || true
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT
# scripts/image-forbidden-paths.sh calls plain `docker`.
DOCKER_BIN=$(command -v docker)
mkdir -p "$WORK/bin"; printf '#!/bin/bash\nexec %s %s "$@"\n' "${DOCKER[*]:0:${#DOCKER[@]}-1}" "$DOCKER_BIN" > "$WORK/bin/docker"
chmod +x "$WORK/bin/docker"

# The build context: the repository's files as git sees them (tracked and new, not ignored).
CTX=$WORK/ctx; mkdir -p "$CTX"
git ls-files -co --exclude-standard -z | tar --null -T - -cf - | tar -xf - -C "$CTX"
mkdir -p "$CTX/build"
# A thecore_generators version not on rubygems.org yet: the gem bin/thecore-generators-gem built.
cp build/thecore_generators-*.gem "$CTX/build/" 2> /dev/null || true

build() { # build NAME DOCKERFILE TAG [docker build options]
  local rc=0
  "${DOCKER[@]}" build -f "$CTX/$2" --build-arg THECORE_VERSION="$V" "${@:4}" -t "$3" "$CTX" > "$WORK/$1.log" 2>&1 || rc=$?
  if [ "$rc" -eq 0 ]; then ok "$1 builds"; else fail "$1 build failed ($rc): $(tail -20 "$WORK/$1.log")"; fi
  return "$rc"
}

# Runs a shell command in an image, as root, without its entrypoint.
in_image() { "${DOCKER[@]}" run --rm --user root --entrypoint bash "$1" -c "$2" 2>&1; }

echo "=== builds: runtime, common, dev, deploy ==="
built=1
build thecore-runtime Dockerfile.runtime "$RUNTIME" || built=0
build thecore-common Dockerfile.common "$COMMON" || built=0
# A real major, so that the image also works as test/workspace-tool.sh's DEV_IMAGE.
build dev Dockerfile.dev "$DEV" --build-arg THECORE_IMAGE_VERSION="$(cat version).0.0.0-$V" || built=0
build deploy Dockerfile.deploy "$DEPLOY" || built=0
if [ "$built" -eq 0 ]; then echo; echo "Results: $PASS passed, $FAIL failed"; exit 1; fi

echo ""; echo "=== both bases on the same Ruby, RubyGems and Bundler ==="
versions() { in_image "$1" 'echo "ruby $(ruby -e "print RUBY_VERSION") rubygems $(gem -v) bundler $(bundle -v | grep -oE "[0-9.]+$")"'; }
rv=$(versions "$RUNTIME"); cv=$(versions "$COMMON")
if [ "$rv" = "$cv" ]; then ok "runtime and common agree: $rv"; else fail "runtime '$rv' vs common '$cv'"; fi
if [[ "$rv" == *"rubygems 4.0.20 bundler 4.0.20" ]]; then ok "RubyGems and Bundler are 4.0.20"; else fail "RubyGems/Bundler: $rv"; fi
pin=$(grep -m1 '^FROM ' Dockerfile.common | grep -oE 'ruby:[0-9.]+' | cut -d: -f2)
if [[ "$rv" == "ruby $pin "* ]]; then ok "the Ruby is the pinned patch $pin"; else fail "Ruby is not $pin: $rv"; fi

echo ""; echo "=== no debugger gem from Ruby itself ==="
# Ruby bundles debug 1.9.2 (CVE-2026-162279, CVE-2026-162280): no app lock selects it, so only the
# bases can drop it. Looked up as scanners do, by gemspec, wherever it is.
for img in "$RUNTIME" "$COMMON" "$DEV" "$DEPLOY"; do
  name=${img%%:*}; rc=0
  found=$(in_image "$img" "find /usr/local /app /home -name 'debug-[0-9]*.gemspec' 2> /dev/null; ruby -e 'print :end'") || rc=$?
  if [ "$rc" -eq 0 ] && [ "$found" = end ]; then ok "$name: no debug gem"; else fail "$name: debug gem ($rc): $found"; fi
done

echo ""; echo "=== the runtime base carries what a running app needs ==="
# curl: the deploy compose's default backend healthcheck calls it (docker/docker-compose.yml).
kept="iputils-ping poppler-utils imagemagick libvips42 smbclient ca-certificates curl locales
  libpq5 libxml2 libxslt1.1 libyaml-0-2 libffi8 zlib1g libssl3"
# shellcheck disable=SC2086 # one word per package
missing=$(in_image "$RUNTIME" "for p in $(echo $kept); do dpkg-query -W -f='\${Status}' \$p 2>/dev/null | grep -q 'install ok installed' || echo \$p; done")
if [ -z "$missing" ]; then ok "runtime packages installed"; else fail "runtime lacks: $(echo $missing)"; fi
for cmd in ping pdftoppm convert smbclient; do
  if in_image "$RUNTIME" "command -v $cmd" > /dev/null; then ok "$cmd runs"; else fail "$cmd missing"; fi
done
if in_image "$RUNTIME" 'test -x /usr/bin/thecore-app-dir.sh && test -f /etc/thecore/docker/docker-compose.yml' > /dev/null; then
  ok "the image scripts are under /usr/bin and /etc/thecore/docker"
else fail "image scripts missing"; fi

echo ""; echo "=== the runtime base carries nothing else ==="
for cmd in gcc cc g++ make git ssh sudo docker dockerd containerd nano vim vi; do
  if out=$(in_image "$RUNTIME" "command -v $cmd"); then fail "$cmd present: $out"; else ok "no $cmd"; fi
done
dev_pkgs=$(in_image "$RUNTIME" "dpkg-query -W -f='\${Package}\n' | grep -E -- '-dev(:|$)' || true")
if [ -z "$dev_pkgs" ]; then ok "no -dev package"; else fail "-dev packages: $(echo $dev_pkgs)"; fi
# Every item the research marked "drop" (spec #74), in every image. The .NET dependency set is
# liblttng-ust1: its other members (libgssapi-krb5-2, libicu-dev, libstdc++6) come with the Ruby base.
drop="locales-all software-properties-common libvips-dev libvips-tools libgirepository1.0-dev geoip-database
  gridsite-clients freetds-dev libcap-dev libcups2-dev liblttng-ust1 libgcc1 apt-transport-https lsb-release
  docker-ce containerd.io"
# The dev conveniences: they come from devcontainer features in a Workspace, never from an image.
conveniences="lsof htop strace net-tools psmisc ncdu nano vim-tiny less dialog man-db jq zip iproute2"
installed() { # installed IMAGE PACKAGES...: prints those installed
  in_image "$1" "for p in ${*:2}; do dpkg-query -W -f='\${Status}' \$p 2>/dev/null | grep -q 'install ok installed' && echo \$p; done; true"
}
# shellcheck disable=SC2086 # one word per package
present=$(installed "$RUNTIME" $drop $conveniences docker-ce-cli git openssh-client sudo build-essential)
if [ -z "$present" ]; then ok "none of the dropped packages"; else fail "dropped packages present: $(echo $present)"; fi

locale_checks() { # locale_checks IMAGE
  local loc others warn name=${1%%:*}
  loc=$(in_image "$1" 'echo "$LANG $LC_ALL $LANGUAGE"; locale -a')
  if [[ "$loc" == "en_US.UTF-8 en_US.UTF-8 en_US.UTF-8"* ]]; then ok "$name: LANG, LC_ALL, LANGUAGE are en_US.UTF-8"; else fail "$name: locale env: $loc"; fi
  if grep -qx 'en_US.utf8' <<< "$loc"; then ok "$name: en_US.UTF-8 is generated"; else fail "$name: en_US.UTF-8 not generated: $loc"; fi
  others=$(grep -vxE 'en_US\.UTF-8 .*|C|C\.utf8|POSIX|en_US\.utf8' <<< "$loc" || true)
  if [ -z "$others" ]; then ok "$name: no other locale"; else fail "$name: other locales: $(echo $others)"; fi
  warn=$(in_image "$1" 'locale > /dev/null' || true)
  if [ -z "$warn" ]; then ok "$name: locale settles without warnings"; else fail "$name: locale warns: $warn"; fi
}

echo ""; echo "=== locale: en_US.UTF-8 only ==="
locale_checks "$RUNTIME"
locale_checks "$COMMON"
locale_checks "$DEV"

echo ""; echo "=== the full base and the dev image: build, CI and development (#79) ==="
for img in "$COMMON" "$DEV"; do
  name=${img%%:*}
  # shellcheck disable=SC2086 # one word per package
  present=$(installed "$img" $drop $conveniences)
  if [ -z "$present" ]; then ok "$name: none of the dropped packages or dev conveniences"; else fail "$name: present: $(echo $present)"; fi
  missing=$(in_image "$img" 'for c in gcc g++ make git ssh rsync sudo wget unzip gpg ps curl ping pdftoppm convert smbclient docker; do command -v $c > /dev/null || echo $c; done')
  if [ -z "$missing" ]; then ok "$name: build tools, git, ssh, rsync, sudo, the Docker CLI and the runtime tools"; else fail "$name: lacks $(echo $missing)"; fi
  if in_image "$img" 'docker buildx version && docker compose version' > /dev/null; then ok "$name: docker buildx and compose plugins"
  else fail "$name: no buildx or compose plugin"; fi
  for cmd in dockerd containerd containerd-shim-runc-v2 runc; do
    if out=$(in_image "$img" "command -v $cmd"); then fail "$name: $cmd present: $out"; else ok "$name: no $cmd"; fi
  done
  missing=$(in_image "$img" "for p in libvips42 libpq5 libxml2 libxslt1.1 libyaml-0-2 libffi8 zlib1g libssl3; do dpkg-query -W -f='\${Status}' \$p 2>/dev/null | grep -q 'install ok installed' || echo \$p; done")
  if [ -z "$missing" ]; then ok "$name: the runtime base's libraries"; else fail "$name: lacks $(echo $missing)"; fi
done

echo ""; echo "=== the dev image as a CI job image: vscode, no devcontainer feature needed ==="
if [ "$("${DOCKER[@]}" run --rm "$DEV" whoami 2>&1)" = vscode ]; then ok "runs as vscode"; else fail "does not run as vscode"; fi
groups=$("${DOCKER[@]}" run --rm "$DEV" id -nG 2>&1)
for g in sudo docker; do
  if grep -qw "$g" <<< "$groups"; then ok "vscode is in $g"; else fail "vscode not in $g: $groups"; fi
done
if "${DOCKER[@]}" run --rm "$DEV" sudo -n true > /dev/null 2>&1; then ok "passwordless sudo"; else fail "sudo asks for a password"; fi
mode=$(in_image "$DEV" 'stat -c %a /usr/local/bundle')
if [ "$mode" = 1777 ]; then ok "/usr/local/bundle is 1777"; else fail "/usr/local/bundle is $mode"; fi
if "${DOCKER[@]}" run --rm "$DEV" touch /usr/local/bundle/probe > /dev/null 2>&1; then
  ok "vscode writes into /usr/local/bundle"
else fail "vscode cannot write into /usr/local/bundle"; fi
# One layer installs the global gems and opens /usr/local/bundle: a separate recursive chmod would
# copy every gem file into a second layer (~105 MB, research #38).
big_chmod=$("${DOCKER[@]}" history --no-trunc --format '{{.Size}}\t{{.CreatedBy}}' "$DEV" \
  | awk -F'\t' '$2 ~ /chmod[^;&]*\/usr\/local\/bundle/ && $2 !~ /gem install/ && $1 ~ /MB|GB/' || true)
if [ -z "$big_chmod" ]; then ok "no layer only re-permissions the installed gems"; else fail "duplicate chmod layer: $big_chmod"; fi
gems=$(in_image "$DEV" 'gem list --no-versions')
for g in rake rails foreman rufo; do
  if grep -qx "$g" <<< "$gems"; then ok "global gem $g"; else fail "global gem $g missing"; fi
done
if grep -qx ruby-lsp <<< "$gems"; then fail "global gem ruby-lsp still installed"; else ok "no global ruby-lsp"; fi
# What `thecore-workspace add-app --new`/`add-atom --new` generate with (#92): thecore_generators at
# the one version Dockerfile.dev pins, and the rubocop pair at the versions that gem names.
gen_pin=$(sed -n 's/^ARG THECORE_GENERATORS_VERSION=//p' Dockerfile.dev)
gen=$(in_image "$DEV" 'gem list -e thecore_generators; cat /usr/share/thecore/workspace-tool/THECORE_GENERATORS_VERSION' | tr '\n' ' ')
if [ "$gen" = "thecore_generators ($gen_pin) $gen_pin " ]; then ok "thecore_generators is exactly $gen_pin"; else fail "thecore_generators: $gen (pinned $gen_pin)"; fi
lint=$(in_image "$DEV" 'ruby -e '"'"'gem "thecore_generators"; require "generators/thecore/repo_files"
  f = Thecore::Generators::RepoFiles
  puts [["rubocop", f::RUBOCOP_VERSION], ["rubocop-rails", f::RUBOCOP_RAILS_VERSION]].all? { |n, v| Gem::Specification.find_all_by_name(n).map { |s| s.version.to_s } == [v] }'"'")
if [ "$lint" = true ]; then ok "rubocop and rubocop-rails are the versions thecore_generators names"; else fail "rubocop pair: $lint"; fi
if in_image "$DEV" 'ls /etc/thecore/*.vsix' > /dev/null; then fail "the bundled thecore.vsix is still there"; else ok "no bundled thecore.vsix"; fi
if in_image "$DEV" 'test -e /etc/thecore/thecore-version.txt || test -e /usr/bin/thecore-motd.sh || grep motd /home/vscode/.bashrc' > /dev/null; then fail "the check of the extension's version is still there"
else ok "nothing compares the image with the extension's version"; fi
if in_image "$DEV" 'test -x /usr/bin/thecore-host-user.sh && test -x /usr/bin/thecore-workspace-render.sh && test -d /usr/share/thecore/workspace-template && test -d /usr/share/thecore/workspace-guide' > /dev/null; then
  ok "the rename script, the renderer, the template and the guide are in place"
else fail "rename script, renderer, template or guide missing"; fi
if out=$("${DOCKER[@]}" run --rm "$DEV" bash -ic 'true' 2>&1); [ -z "$(grep -iE 'error|denied|not found|chown' <<< "$out")" ]; then
  ok "an interactive shell starts cleanly"
else fail "interactive shell: $out"; fi

echo ""; echo "=== OS licences kept in both bases ==="
for img in "$RUNTIME" "$COMMON"; do
  if in_image "$img" 'test -s /usr/share/doc/libc6/copyright && test -s /usr/share/doc/imagemagick/copyright' > /dev/null; then
    ok "${img%%:*}: /usr/share/doc/*/copyright kept"
  else fail "${img%%:*}: copyright files missing"; fi
done

echo ""; echo "=== the deploy image: on the runtime base, today's bundle settings ==="
if in_image "$DEPLOY" 'command -v gcc' > /dev/null; then fail "the deploy image has a compiler"; else ok "the deploy image has no compiler"; fi
settings=$(in_image "$DEPLOY" 'cd /app && bundle config get path; bundle config get without; bundle config get build.nokogiri')
for want in '"/app/vendor/bundle"' 'development' 'test' '"--use-system-libraries"'; do
  if grep -qF -- "$want" <<< "$settings"; then ok "bundle setting $want"; else fail "bundle setting $want missing: $settings"; fi
done
if in_image "$DEPLOY" 'test -x /bin/thecore_container/entrypoint.sh && test -x /bin/thecore_container/healthcheck-jobs.sh' > /dev/null; then
  ok "entrypoints and the worker's healthcheck are in place"
else fail "entrypoints missing"; fi

echo ""; echo "=== fixture app through the two-stage docker/Dockerfile ==="
rc=0
DOCKER_BUILDKIT=1 "${DOCKER[@]}" build -f "$REPO/docker/Dockerfile" --no-cache --network=host -t "$APP" \
  --build-arg THECORE_BUILDER_IMAGE="$COMMON" --build-arg THECORE_RUNTIME_IMAGE="$DEPLOY" \
  --secret "id=bundle_env,src=/dev/null" "$REPO/test/fixtures/two-stage-app" > "$WORK/app.log" 2>&1 || rc=$?
if [ "$rc" -eq 0 ]; then ok "the fixture app builds in two stages"; else fail "app build failed ($rc): $(tail -30 "$WORK/app.log")"; fi

if [ "$rc" -eq 0 ]; then
  base=$("${DOCKER[@]}" image inspect -f '{{range .RootFS.Layers}}{{println .}}{{end}}' "$DEPLOY")
  app_layers=$("${DOCKER[@]}" image inspect -f '{{range .RootFS.Layers}}{{println .}}{{end}}' "$APP")
  if [[ "$app_layers" == "$base"* ]]; then ok "the app image is the deploy image plus the app"; else fail "the app image is not built on the deploy image"; fi
  if in_image "$APP" 'command -v gcc' > /dev/null; then fail "the app image has a compiler"; else ok "the app image has no compiler"; fi

  # Bundler.require loads every gem of the default group; the controller touches each native library.
  req=$(in_image "$APP" 'cd /app && RAILS_ENV=production bundle exec ruby -e "
    require_relative %q(config/environment)
    puts PG.library_version, Nokogiri::XML(%q(<a>ok</a>)).root.text, Vips.version_string, TinyTds::VERSION
    puts Gem.loaded_specs.values.select { |s| s.extensions.any? }.map(&:full_name).sort.join(%q( ))"' || true)
  if grep -qx ok <<< "$req" && grep -qE '(^| )pg-[0-9.]+( |$)' <<< "$req" && grep -qE '(^| )nokogiri-[0-9.]+( |$)' <<< "$req"; then
    ok "every gem requires on the deploy image, pg and nokogiri built from source"
  else fail "require failed: $req"; fi
  if in_image "$APP" 'cd /app && bundle exec ruby -e "require %q(rubocop)"' > /dev/null; then
    fail "development gems are in the image"
  else ok "development and test gems are left out"; fi

  "${DOCKER[@]}" run -d --name "$APP_CONTAINER" --network=host -e RAILS_ENV=production -e PORT=0 \
    --entrypoint bash "$APP" -c 'cd /app && exec bundle exec puma -b tcp://127.0.0.1:39878 config.ru' > /dev/null
  body=""
  for _ in $(seq 1 60); do
    body=$("${DOCKER[@]}" exec "$APP_CONTAINER" ruby -rnet/http -e 'print Net::HTTP.get(URI("http://127.0.0.1:39878/native"))' 2>/dev/null) && break
    sleep 1
  done
  if [[ "$body" == *"nokogiri ok"* && "$body" == *"vips "* && "$body" == *"tiny_tds "* && "$body" == *"pg "* ]]; then
    ok "the app boots on the deploy image and serves a request using every native gem"
  else fail "the app does not serve: '$body' $("${DOCKER[@]}" logs "$APP_CONTAINER" 2>&1 | tail -15)"; fi
  "${DOCKER[@]}" rm -f "$APP_CONTAINER" > /dev/null 2>&1 || true

  rc=0; out=$(PATH="$WORK/bin:$PATH" bash scripts/image-forbidden-paths.sh "$APP" 2>&1) || rc=$?
  if [ "$rc" -eq 0 ]; then ok "the app image passes the forbidden-paths check"; else fail "forbidden paths: $out"; fi
fi

echo ""; echo "=== sizes ==="
size_mb() { "${DOCKER[@]}" image inspect -f '{{.Size}}' "$1" | awk '{ printf "%d", $1 / 1000000 }'; }
for img in "$RUNTIME" "$COMMON" "$DEV" "$DEPLOY"; do
  printf '  %-45s %6s MB\n' "${img%%:*}" "$(size_mb "$img")"
done
runtime_mb=$(size_mb "$RUNTIME")
if [ "$runtime_mb" -le "$RUNTIME_BUDGET_MB" ]; then ok "runtime ${runtime_mb} MB within its ${RUNTIME_BUDGET_MB} MB budget"
else fail "runtime ${runtime_mb} MB exceeds its ${RUNTIME_BUDGET_MB} MB budget"; fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
