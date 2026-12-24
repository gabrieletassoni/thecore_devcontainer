#!/bin/bash
# Run on the HOST by devcontainer.json's initializeCommand, before the
# devcontainer image is built. Usage: host-identity.sh
#
# Writes the host user's identity to .devcontainer/.env, which compose reads:
#   HOST_USER, HOST_UID, HOST_GID, HOST_HOME
# The Workspace's derived Dockerfile passes them as build args to the dev
# image's rename script (/usr/bin/thecore-host-user.sh), so inside the
# container the developer is themselves: same name, uid, gid and HOME (#74).
#
# Only those four keys are rewritten; every other line of .env is kept.
# Where the host gives no identity (a Windows path, no `id`), the values are
# written empty with a warning, and the container stays `vscode`.
#
# No `-e`, and always exit 0: a failure here must never stop VS Code from
# opening the folder.
# Tested by thecore_devcontainer's test/host-identity.sh. Every copy of this
# file is identical: change it there, then copy it everywhere.

env_file="$(dirname "$0")/.env"

user="" uid="" gid="" home=""
case "$(uname -s 2> /dev/null)" in
  MINGW* | MSYS* | CYGWIN*) ;;
  *)
    user=$(id -un 2> /dev/null)
    uid=$(id -u 2> /dev/null)
    gid=$(id -g 2> /dev/null)
    home=$HOME
    ;;
esac
if [ -z "$user" ] || [ -z "$uid" ] || [ -z "$gid" ] || [ -z "$home" ]; then
  echo "host-identity.sh: warning: no host identity here; the devcontainer user stays vscode" >&2
  user="" uid="" gid="" home=""
fi

tmp="$env_file.tmp.$$"
{
  [ -f "$env_file" ] && grep -vE '^HOST_(USER|UID|GID|HOME)=' "$env_file"
  printf 'HOST_USER=%s\nHOST_UID=%s\nHOST_GID=%s\nHOST_HOME=%s\n' "$user" "$uid" "$gid" "$home"
} > "$tmp" 2> /dev/null && mv -f "$tmp" "$env_file" 2> /dev/null \
  || { rm -f "$tmp" 2> /dev/null; echo "host-identity.sh: warning: cannot write $env_file" >&2; }
exit 0
