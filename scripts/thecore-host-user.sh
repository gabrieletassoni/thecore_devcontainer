#!/bin/bash -e
# Makes the dev image's user the host user: run as root in a Workspace's
# derived Dockerfile (#74), with the values .devcontainer/host-identity.sh
# captured on the host.
# Usage: thecore-host-user.sh <user> <uid> <gid> <home>
#
# - Renames `vscode` and its primary group to <user>, sets <uid> and <gid>,
#   moves HOME to <home>; the user keeps `sudo` (group-based sudoers rule,
#   passwordless) and `docker`.
# - <gid> already taken by another group (gid 20 on macOS): that group becomes
#   the user's primary group, no group is renamed, on this run or a later one.
# - <uid> already taken by another user: fails, naming both.
# - Any value empty (a Windows host): warns and changes nothing, the user stays
#   `vscode`.
# - Already done: changes nothing.
# Never chowns anything outside the moved home.
# Tested by test/host-identity.sh.

FROM_USER=vscode
user=$1 uid=$2 gid=$3 home=$4

die() { echo "thecore-host-user.sh: $*" >&2; exit 1; }

if [ -z "$user" ] || [ -z "$uid" ] || [ -z "$gid" ] || [ -z "$home" ]; then
  echo "thecore-host-user.sh: warning: no host identity given (user '$user', uid '$uid', gid '$gid', home '$home'); the user stays $FROM_USER" >&2
  exit 0
fi
[ "$(id -u)" -eq 0 ] || die "must run as root"
[[ "$uid" =~ ^[0-9]+$ && "$gid" =~ ^[0-9]+$ ]] || die "uid '$uid' and gid '$gid' must be numbers"
[[ "$home" == /* ]] || die "home '$home' must be an absolute path"

# The user to rename: vscode, or <user> when a previous run already renamed it.
if getent passwd "$FROM_USER" > /dev/null; then
  current=$FROM_USER
  getent passwd "$user" > /dev/null && [ "$user" != "$FROM_USER" ] \
    && die "user $user already exists in the image; cannot rename $FROM_USER to it"
elif getent passwd "$user" > /dev/null; then
  current=$user
else
  die "neither $FROM_USER nor $user exists in the image"
fi

owner=$(getent passwd "$uid" | cut -d: -f1)
[ -z "$owner" ] || [ "$owner" = "$current" ] \
  || die "uid $uid is taken by user $owner in the image; cannot give it to $user (renamed from $FROM_USER)"

# Primary group: the existing group with <gid>, or the user's own group renamed
# and renumbered. Only the user's own group (vscode's, or <user>'s after a
# previous run) is ever renamed, renumbered or deleted, never one of the
# image's, which the user may be in from a previous run.
old_group=$(id -gn "$current")
own=no
if [ "$old_group" = "$FROM_USER" ] || [ "$old_group" = "$user" ]; then own=yes; fi
taken=$(getent group "$gid" | cut -d: -f1)
if [ -n "$taken" ] && [ "$taken" != "$old_group" ]; then
  usermod -g "$gid" "$current"
  # The old own group, now nobody's primary group, goes with the rename.
  [ "$own" = no ] || groupdel "$old_group" 2> /dev/null || true
elif [ "$own" = yes ]; then
  if [ "$old_group" != "$user" ]; then
    getent group "$user" > /dev/null && die "group $user already exists in the image with another gid than $gid"
    groupmod -n "$user" "$old_group"
  fi
  [ "$(getent group "$user" | cut -d: -f3)" = "$gid" ] || groupmod -g "$gid" "$user"
elif [ -z "$taken" ]; then
  groupadd -g "$gid" "$user"
  usermod -g "$gid" "$current"
fi

[ "$current" = "$user" ] || usermod -l "$user" "$current"
[ "$(id -u "$user")" = "$uid" ] || usermod -u "$uid" "$user"

old_home=$(getent passwd "$user" | cut -d: -f6)
if [ "$old_home" != "$home" ]; then
  [ -e "$home" ] && die "$home already exists in the image; cannot move $old_home there"
  mkdir -p "$(dirname "$home")"
  usermod -d "$home" -m "$user"
fi
chown -R "$uid:$gid" "$home"

for g in sudo docker; do
  getent group "$g" > /dev/null || groupadd -r "$g"
  id -nG "$user" | tr ' ' '\n' | grep -qx "$g" || usermod -aG "$g" "$user"
done
grep -qsE '^%sudo[[:space:]]+ALL=\(ALL(:ALL)?\)[[:space:]]+NOPASSWD:[[:space:]]*ALL' /etc/sudoers /etc/sudoers.d/* \
  || { echo '%sudo ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/thecore-sudo; chmod 440 /etc/sudoers.d/thecore-sudo; }

echo "thecore-host-user.sh: $FROM_USER is now $user ($uid:$gid), home $home"
