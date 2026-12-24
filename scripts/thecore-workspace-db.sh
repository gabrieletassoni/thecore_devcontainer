#!/bin/bash -e
# Creates, drops, resets and prunes the databases of a Thecore Workspace's host
# apps, ATOMs and worktrees on the Workspace's Postgres (spec #75).
# Usage: thecore-workspace-db.sh create|drop|reset|prune [folder]
#
# The folder (default: the current directory) is an app, an ATOM or a worktree,
# or any folder inside one. Its databases are <base>_dev and <base>_test plus
# Rails' parallel-test copies (<base>_test_0, _1, ...), where <base> is the
# folder directly under the Workspace's apps/, atoms/ or worktrees/ with '-'
# turned into '_' (outside a Workspace: the git work tree's root folder), the
# same rule as the standard database.yml (workspace-template/rails/database.yml).
#   create  creates the missing _dev and _test databases (empty: Rails loads the schema)
#   drop    drops them, parallel copies included, closing open connections
#   reset   drop, then create
#   prune   drops every *_dev/*_test database of the folder's Workspace whose
#           folder no longer exists under apps/, atoms/ or worktrees/
# Server and role come from libpq's PGHOST/PGUSER (the Workspace devcontainer
# sets db/postgres); an unreachable server fails every action. Tested by test/workspace.sh.

LAYOUT_DIRS=(apps atoms worktrees)

die() { echo "thecore-workspace-db.sh: $*" >&2; exit 1; }
usage() { echo "usage: thecore-workspace-db.sh create|drop|reset|prune [folder]" >&2; exit 2; }

[ $# -ge 1 ] && [ $# -le 2 ] || usage
cmd=$1
case $cmd in create | drop | reset | prune) ;; *) usage ;; esac
folder=$(cd "${2:-.}" 2> /dev/null && pwd -P) || die "no such folder: ${2:-.}"

is_layout_dir() { local d; for d in "${LAYOUT_DIRS[@]}"; do [ "$1" = "$d" ] && return 0; done; return 1; }

# The Workspace root above $1 (the folder holding WORKSPACE.md), or nothing.
workspace_root() {
  local dir=$1
  while :; do
    [ -f "$dir/WORKSPACE.md" ] && { echo "$dir"; return; }
    [ "$dir" = / ] && return
    dir=$(dirname "$dir")
  done
}

# The database name base of folder $1 (see the header).
db_base() {
  local dir=$1 parent
  while [ "$dir" != / ]; do
    parent=$(dirname "$dir")
    if is_layout_dir "$(basename "$parent")" && [ -f "$(dirname "$parent")/WORKSPACE.md" ]; then
      basename "$dir" | tr - _; return
    fi
    dir=$parent
  done
  [ -z "$(workspace_root "$1")" ] \
    || die "$1 is not inside an app, an ATOM or a worktree (apps/<name>, atoms/<name>, worktrees/<name>)"
  dir=$1
  while [ "$dir" != / ]; do
    [ -e "$dir/.git" ] && { basename "$dir" | tr - _; return; }
    dir=$(dirname "$dir")
  done
  basename "$1" | tr - _
}

sql() { psql -X -q -v ON_ERROR_STOP=1 -d postgres -tA -c "$1"; }
quote() { printf '"%s"' "${1//\"/\"\"}"; }
databases() { sql "SELECT datname FROM pg_database WHERE NOT datistemplate ORDER BY datname"; }

# The existing databases of base $1: _dev, _test and their _N copies.
databases_of() {
  local base=$1 d all
  all=$(databases) || return
  while IFS= read -r d; do
    case $d in
      "${base}_dev" | "${base}_test") echo "$d" ;;
      "${base}_dev_"* | "${base}_test_"*) [[ ${d##*_} =~ ^[0-9]+$ ]] && echo "$d" ;;
    esac
  done <<< "$all"
  return 0
}

drop_db() { sql "DROP DATABASE IF EXISTS $(quote "$1") WITH (FORCE)"; echo "dropped $1"; }

create_base() {
  local name existing
  existing=$(databases)
  for name in "$1_dev" "$1_test"; do
    if grep -qxF "$name" <<< "$existing"; then echo "exists $name"
    else sql "CREATE DATABASE $(quote "$name")"; echo "created $name"; fi
  done
}

drop_base() {
  local d existing
  existing=$(databases_of "$1")
  while IFS= read -r d; do [ -z "$d" ] || drop_db "$d"; done <<< "$existing"
}

prune() {
  local root d base keep=() k found existing
  root=$(workspace_root "$folder")
  [ -n "$root" ] || die "$folder is not inside a Workspace (no WORKSPACE.md above it): nothing to prune against"
  for d in "${LAYOUT_DIRS[@]}"; do
    for k in "$root/$d"/*/; do [ -d "$k" ] && keep+=("$(basename "$k" | tr - _)"); done
  done
  existing=$(databases)
  while IFS= read -r d; do
    [[ $d =~ ^(.+)_(dev|test)(_[0-9]+)?$ ]] || continue
    base=${BASH_REMATCH[1]} found=no
    for k in "${keep[@]}"; do [ "$k" = "$base" ] && found=yes; done
    [ "$found" = yes ] || drop_db "$d"
  done <<< "$existing"
}

[ "$cmd" = prune ] && { prune; exit; }
base=$(db_base "$folder")
case $cmd in
  create) create_base "$base" ;;
  drop) drop_base "$base" ;;
  reset) drop_base "$base"; create_base "$base" ;;
esac
