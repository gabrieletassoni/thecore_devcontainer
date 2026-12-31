#!/bin/bash
# Test suite for the image tag the pipeline gives, THECORE_IMAGE_TAG (#142): app-compile.sh pushes
# the image under it, docker-deploy.sh installs it, both record the release candidate's number.
# Usage: bash test/image-tag.sh
# Needs nothing but bash and ruby: fake `docker`, `ssh` and `rsync`. The fake ssh runs the remote
# commands here, on a Docker host that is a text file of images.

set -euo pipefail
cd "$(dirname "$0")/.."
REPO=$PWD

PASS=0; FAIL=0
ok() { echo "  ok: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
assert_eq() { if [[ "$1" == "$2" ]]; then ok "$3"; else fail "$3 — expected '$2', got '$1'"; fi; }
assert_contains() { if [[ "$1" == *"$2"* ]]; then ok "$3"; else fail "$3 — expected to find '$2' in: $1"; fi; }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
IMAGE=reg.example/grp/app/backend
DIGEST="sha256:89752e4ca018819124905ecbc6990f385c0e2aab3b7cf7ccb104d7ad3fc5ab5b"

# Fake docker. IN_USE lists the images that have a container, in any state. `image rm` behaves as
# Docker 29's: without -f it refuses them, but only for an image's last tag; one that has another tag
# too (TWO_TAGS, a promoted rc) is untagged.
mkdir -p "$WORK/bin" "$WORK/home"
cat > "$WORK/bin/docker" <<'SH'
#!/bin/bash
echo "$*" >> "$DOCKER_LOG"
case "$1 ${2:-}" in
  "login "*) cat > /dev/null ;;
  "create "*) echo cid123 ;;
  "export "*) root=$(mktemp -d); mkdir -p "$root/app"; touch "$root/app/a.rb"; tar -C "$root" -cf - .; rm -rf "$root" ;;
  "run "*)
    case "$*" in
      *"--format cyclonedx"*) printf '{"bomFormat":"CycloneDX","specVersion":"1.7","metadata":{"component":{"properties":[{"name":"aquasecurity:trivy:RepoDigest","value":"%s@%s"}]}},"components":[]}\n' "${*: -1}" "$MOCK_DIGEST" ;;
      *) echo '{"SchemaVersion":2,"Results":[]}' ;;
    esac ;;
  "compose "*)
    printf 'image=%s rc=%s\n' "$IMAGE_TAG_BACKEND" "${THECORE_RELEASE_CANDIDATE-unset}" >> "$UP_LOG"
    echo "$IMAGE_TAG_BACKEND" >> "$HOST_IMAGES" ;;
  "ps -a") printf '%s\n' postgres:15-bookworm "${IN_USE:-}" ;;
  "image ls") repo="${*: -1}"; sed -n "s|^$repo:||p" "$HOST_IMAGES" ;;
  "image rm")
    for image in "${@:3}"; do
      if grep -qxF "$image" <<< "${IN_USE:-}" && ! grep -qxF "$image" <<< "${TWO_TAGS:-}"; then
        echo "Error response from daemon: conflict: unable to delete $image (must be forced)" >&2; exit 1
      fi
      grep -vxF "$image" "$HOST_IMAGES" > "$HOST_IMAGES.new"; mv "$HOST_IMAGES.new" "$HOST_IMAGES"
    done ;;
esac
exit 0
SH
# Fake ssh (HOST -p PORT COMMAND) and rsync (the remote folder is a local one).
cat > "$WORK/bin/ssh" <<'SH'
#!/bin/bash
exec bash -c "${*: -1}" < /dev/null
SH
cat > "$WORK/bin/rsync" <<'SH'
#!/bin/bash
dest="${*: -1}"; dest="${dest#*:}"
cp "$REPO"/docker/*.yml "$REPO"/docker/*.sh "$dest/"
cp -r "${@: -2:1}" "$dest/"
SH
chmod +x "$WORK"/bin/*
export REPO PATH="$WORK/bin:$PATH" HOME="$WORK/home" MOCK_DIGEST=$DIGEST PERSISTENCE_ROOT="$WORK/persistence" \
  DOCKER_LOG="$WORK/docker.log" UP_LOG="$WORK/up.log" HOST_IMAGES="$WORK/host-images" \
  CI_REGISTRY=reg.example CI_REGISTRY_USER=ci CI_REGISTRY_PASSWORD=ci-secret CI_REGISTRY_IMAGE=${IMAGE%/backend} \
  ATOM_CI_TRIVY_IMAGE="aquasec/trivy:0.75.0@$DIGEST"
unset THECORE_IMAGE_TAG THECORE_RELEASE_CANDIDATE TARGETENV DRY_RUN IN_USE TWO_TAGS

# run <script> [VAR=value ...]: the script on a fresh app of version 1.2.3; sets APP, OUT and RC.
run() {
  local script=$1; shift
  APP=$(mktemp -d "$WORK/app.XXXX"); RC=0
  echo "1.2.3" > "$APP/version"
  mkdir -p "$APP/vendor/deploytargets/provider"
  echo "ssh://host.example.com:22" | tee "$APP/vendor/deploytargets/provider/docker_test_host" > "$APP/vendor/deploytargets/provider/docker_host"
  echo "COMPOSE_PROJECT_NAME=one" > "$APP/vendor/deploytargets/provider/one.env"
  : > "$DOCKER_LOG"; : > "$UP_LOG"
  OUT=$(cd "$APP" && env CI_PROJECT_DIR="$APP" "$@" bash "$REPO/scripts/$script" 2>&1) || RC=$?
}
build_line() { grep '^build ' "$DOCKER_LOG" || true; }

echo "app-compile.sh with a release candidate's tag"
run app-compile.sh THECORE_IMAGE_TAG=1.2.3-rc.2
assert_eq "$RC" 0 "the build succeeds"
assert_eq "$(grep '^image push' "$DOCKER_LOG" || true)" "image push $IMAGE:1.2.3-rc.2" "pushes the image under that tag only"
assert_contains "$(build_line) " "--build-arg CI_COMMIT_TAG=1.2.3 " "the build is told the version, not the tag"
assert_eq "$(cat "$APP/version")" "1.2.3" "the version file, which the app reports, is untouched"
assert_contains "$(build_line)" "--label io.github.gabrieletassoni.thecore.release-candidate=2" "the image records the rc number on its own"
assert_eq "$(cd "$APP/sbom" 2> /dev/null && echo *.json)" "image-backend-1.2.3-rc.2.cdx.json" "the image SBOM is the rc's"

echo "app-compile.sh without a given tag"
run app-compile.sh
assert_eq "$RC" 0 "the build succeeds"
assert_eq "$(grep '^image push' "$DOCKER_LOG" || true)" "image push $IMAGE:1.2.3" "pushes the version file's tag, as before"
if [[ "$(build_line)" == *--label* ]]; then fail "no rc recorded — $(build_line)"; else ok "no rc recorded"; fi

echo "a tag that does not match the version file"
for tag in 1.2.4-rc.1 1.2.4 1.2.3-rc.0 1.2.3-rc 1.2.3-beta.1 v1.2.3 '1.2.3-rc.1;id'; do
  for script in app-compile.sh docker-deploy.sh; do
    run $script THECORE_IMAGE_TAG="$tag" TARGETENV=test
    if [[ "$RC" -eq 5 && ! -s "$DOCKER_LOG" && "$OUT" == *"1.2.3-rc.1)"* ]]; then ok "$script refuses $tag before touching docker, with an example"
    else fail "$script refuses $tag before touching docker, with an example — exit $RC: $OUT"; fi
  done
done

echo "docker-deploy.sh with a release candidate's tag"
printf '%s\n' $IMAGE:1.2.2 $IMAGE:1.2.3-rc.1 $IMAGE:1.2.2-rc.4 $IMAGE-other:1.2.3-rc.1 reg.example/grp/app2/backend:1.2.3-rc.1 > "$HOST_IMAGES"
run docker-deploy.sh THECORE_IMAGE_TAG=1.2.3-rc.2 TARGETENV=test
assert_eq "$RC" 0 "the deploy succeeds"
assert_eq "$(cat "$UP_LOG")" "image=$IMAGE:1.2.3-rc.2 rc=2" "installs that image and gives the stack the rc number"
assert_contains "$OUT" "release candidate 2 of version 1.2.3" "the log says which rc is installed"
assert_eq "$(sort "$HOST_IMAGES" | xargs)" "$(printf '%s\n' $IMAGE:1.2.2 $IMAGE:1.2.3-rc.2 $IMAGE-other:1.2.3-rc.1 reg.example/grp/app2/backend:1.2.3-rc.1 | sort | xargs)" \
  "the app's superseded rcs leave the host, stable versions and other apps' images stay"

echo "an rc another installation still uses"
echo "$IMAGE:1.2.3-rc.1" > "$HOST_IMAGES"
run docker-deploy.sh THECORE_IMAGE_TAG=1.2.3-rc.2 TARGETENV=test IN_USE="$IMAGE:1.2.3-rc.1"
assert_eq "$RC $(xargs < "$HOST_IMAGES")" "0 $IMAGE:1.2.3-rc.1 $IMAGE:1.2.3-rc.2" "stays, and the deploy succeeds"
run docker-deploy.sh THECORE_IMAGE_TAG=1.2.3-rc.2 TARGETENV=test IN_USE="$IMAGE:1.2.3-rc.1" TWO_TAGS="$IMAGE:1.2.3-rc.1"
assert_contains "$(xargs < "$HOST_IMAGES")" "$IMAGE:1.2.3-rc.1" "keeps its tag too, when the image has another one"
if grep -Eq '^image rm.* (-f|--force)' "$DOCKER_LOG"; then fail "an image is never removed by force"; else ok "an image is never removed by force"; fi

echo "a newer rc, which another deploy may have just pulled"
printf '%s\n' $IMAGE:1.2.3-rc.9 $IMAGE:1.2.3-rc.11 $IMAGE:1.2.4-rc.1 > "$HOST_IMAGES"
run docker-deploy.sh THECORE_IMAGE_TAG=1.2.3-rc.10 TARGETENV=test
assert_eq "$RC $(xargs < "$HOST_IMAGES")" "0 $IMAGE:1.2.3-rc.11 $IMAGE:1.2.4-rc.1 $IMAGE:1.2.3-rc.10" "stays: only older ones leave"

echo "docker-deploy.sh with the stable tag"
echo "$IMAGE:1.2.3-rc.2" > "$HOST_IMAGES"
run docker-deploy.sh THECORE_IMAGE_TAG=1.2.3
assert_eq "$RC $(cat "$UP_LOG")" "0 image=$IMAGE:1.2.3 rc=" "installs X.Y.Z, which is no rc"
assert_eq "$(cat "$HOST_IMAGES")" "$IMAGE:1.2.3" "its rcs leave the host"

echo "docker-deploy.sh without a given tag"
echo "$IMAGE:1.2.3-rc.1" > "$HOST_IMAGES"
run docker-deploy.sh TARGETENV=test THECORE_RELEASE_CANDIDATE=9
assert_eq "$RC $(cat "$UP_LOG")" "0 image=$IMAGE:1.2.3 rc=" "installs the version file's tag, as before, and names no rc"
assert_eq "$(xargs < "$HOST_IMAGES")" "$IMAGE:1.2.3-rc.1 $IMAGE:1.2.3" "removes no tagged image, as before"

echo "the deploy compose"
for service in backend worker; do
  # shellcheck disable=SC2016 # ${...} is the compose file's own text
  if ruby -ryaml -e 's = YAML.load_file(ARGV[0], aliases: true)["services"][ARGV[1]]
    exit s["environment"]["THECORE_RELEASE_CANDIDATE"] == "${THECORE_RELEASE_CANDIDATE:-}"' docker/docker-compose.yml $service; then
    ok "$service carries THECORE_RELEASE_CANDIDATE, empty outside an rc"
  else fail "$service carries THECORE_RELEASE_CANDIDATE, empty outside an rc"; fi
done

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
