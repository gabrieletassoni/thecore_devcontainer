#!/bin/bash -e
# Writes a Thecore Workspace from the Workspace template (spec #75), the single
# source of every Workspace's devcontainer, CLAUDE.md and layout.
# Usage: thecore-workspace-render.sh <target folder> <workspace name> <thecore major>
#
# - Always rewrites the generated parts: the template's generated/ files, the
#   Workspace guide (docs/guide/), the folders in MANAGED_DIRS replaced whole
#   (keeping KEEP, per-host files), and the managed block of .gitignore.
# - Creates the Workspace-owned parts (the template's owned/ files) once, and
#   never overwrites them.
# - Asks nothing, reads no other input. Rendering twice changes nothing.
# The template is $THECORE_WORKSPACE_TEMPLATE, else ../workspace-template next
# to this script (a thecore_devcontainer checkout), else the dev image's
# /usr/share/thecore/workspace-template. The guide is $THECORE_WORKSPACE_GUIDE,
# else the workspace-guide folder next to the template. The template's README
# says how to add files.
# CLAUDE.md's command section (between COMMANDS_BEGIN and COMMANDS_END) is
# filled with `thecore-workspace help --markdown`, the tool's command source:
# $THECORE_WORKSPACE_TOOL, else ../workspace-tool/bin/thecore-workspace next to
# this script (a checkout), else thecore-workspace on PATH (the dev image).
# With THECORE_WORKSPACE_MANIFEST=<file>, the generated files (paths relative to
# the target, one per line) are written to <file>: thecore-workspace stamps them.
# Tested by test/workspace.sh and test/workspace-tool.sh.

# Generated folders replaced whole at every render.
MANAGED_DIRS=(.devcontainer docs/guide)
# Files inside them that belong to the host and survive a render.
KEEP=(.devcontainer/.env)
BEGIN_MARK='# BEGIN thecore-workspace'
END_MARK='# END thecore-workspace'
COMMANDS_BEGIN='<!-- BEGIN thecore-workspace commands'
COMMANDS_END='<!-- END thecore-workspace commands'

die() { echo "thecore-workspace-render.sh: $*" >&2; exit 1; }
usage() { echo "usage: thecore-workspace-render.sh <target folder> <workspace name> <thecore major>" >&2; exit 2; }

[ $# -eq 3 ] || usage
target=$1 name=$2 major=$3
[[ "$name" =~ ^[a-z0-9][a-z0-9_-]*$ ]] \
  || die "workspace name '$name' must be lowercase letters, digits, '-' and '_', starting with a letter or digit (it names the compose project)"
[[ "$major" =~ ^[0-9]+$ ]] || die "thecore major '$major' must be a number"

template=${THECORE_WORKSPACE_TEMPLATE:-}
if [ -z "$template" ]; then
  template="$(cd "$(dirname "$0")" && pwd)/../workspace-template"
  [ -d "$template/generated" ] || template=/usr/share/thecore/workspace-template
fi
[ -d "$template/generated" ] && [ -d "$template/owned" ] && [ -f "$template/gitignore.block" ] \
  || die "no Workspace template at $template"
guide=${THECORE_WORKSPACE_GUIDE:-$template/../workspace-guide}
[ -d "$guide/rules" ] || die "no Workspace guide at $guide"
tool=${THECORE_WORKSPACE_TOOL:-}
if [ -z "$tool" ]; then
  tool="$(cd "$(dirname "$0")" && pwd)/../workspace-tool/bin/thecore-workspace"
  [ -x "$tool" ] || tool=$(command -v thecore-workspace) || die "thecore-workspace not found (it fills CLAUDE.md's command section)"
fi
commands=$("$tool" help --markdown) || die "$tool help --markdown failed"

subst() { sed -e "s/{{WORKSPACE_NAME}}/$name/g" -e "s/{{THECORE_MAJOR}}/$major/g" "$1"; }

# Writes template file $1 to $2 with the placeholders replaced, keeping its mode.
put() {
  mkdir -p "$(dirname "$2")"
  subst "$1" > "$2.render.$$"
  chmod "$(stat -c %a "$1")" "$2.render.$$"
  mv -f "$2.render.$$" "$2"
}

mkdir -p "$target"
target=$(cd "$target" && pwd)

# Generated: managed folders emptied first (except KEEP), then every file written.
for dir in "${MANAGED_DIRS[@]}"; do
  [ -d "$target/$dir" ] || continue
  while IFS= read -r -d '' f; do
    rel=${f#"$target/"}
    keep=no
    for k in "${KEEP[@]}"; do [ "$rel" = "$k" ] && keep=yes; done
    [ "$keep" = yes ] || rm -f "$f"
  done < <(find "$target/$dir" \( -type f -o -type l \) -print0)
  find "$target/$dir" -mindepth 1 -type d -empty -delete
done
(cd "$template/generated" && find . -type f -print0) | while IFS= read -r -d '' rel; do
  put "$template/generated/$rel" "$target/${rel#./}"
done
# CLAUDE.md's command section, from the tool's command source.
claude=$target/CLAUDE.md
if grep -q "^$COMMANDS_BEGIN" "$claude" 2> /dev/null; then
  printf '%s\n' "$commands" > "$claude.commands.$$"
  awk -v begin="$COMMANDS_BEGIN" -v end="$COMMANDS_END" -v body="$claude.commands.$$" '
    index($0, begin) == 1 { print; while ((getline line < body) > 0) print line; skip = 1; next }
    skip && index($0, end) == 1 { skip = 0 }
    skip { next }
    { print }
  ' "$claude" > "$claude.render.$$"
  rm -f "$claude.commands.$$"
  mv -f "$claude.render.$$" "$claude"
fi
# The Workspace guide, whose rule pages CLAUDE.md imports.
(cd "$guide" && find . -type f -print0) | while IFS= read -r -d '' rel; do
  put "$guide/$rel" "$target/docs/guide/${rel#./}"
done

# Workspace-owned: created once.
(cd "$template/owned" && find . -type f -print0) | while IFS= read -r -d '' rel; do
  [ -e "$target/${rel#./}" ] || put "$template/owned/$rel" "$target/${rel#./}"
done

# .gitignore: the managed block replaced in place (appended the first time),
# every other line kept.
gi=$target/.gitignore
block=$(subst "$template/gitignore.block")
touch "$gi"
awk -v begin="$BEGIN_MARK" -v end="$END_MARK" -v block="$block" '
  index($0, begin) == 1 { if (!done) print block; done = 1; skip = 1; next }
  skip && index($0, end) == 1 { skip = 0; next }
  skip { next }
  { print }
  END { if (!done) { if (NR > 0) print ""; print block } }
' "$gi" > "$gi.render.$$"
mv -f "$gi.render.$$" "$gi"

# The generated files, for the version stamp.
if [ -n "${THECORE_WORKSPACE_MANIFEST:-}" ]; then
  {
    (cd "$template/generated" && find . -type f) | sed 's|^\./||'
    (cd "$guide" && find . -type f) | sed 's|^\./|docs/guide/|'
  } | sort > "$THECORE_WORKSPACE_MANIFEST"
fi

echo "thecore-workspace-render.sh: rendered Workspace $name (Thecore $major) in $target"
