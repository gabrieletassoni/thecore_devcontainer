#!/bin/bash
# Prints " linked" when the current folder is in an app that `thecore-workspace
# link` put on local ATOMs: the nearest .bundle/config, from here up, sets
# Bundler's gemfile to Gemfile.workspace. The dev image's prompt runs it at
# every command (Dockerfile.dev), so it starts no other program than grep.
# Tested by test/workspace-tool.sh.

dir=$PWD
while [ -n "$dir" ]; do
  if [ -f "$dir/.bundle/config" ]; then
    grep -q '^BUNDLE_GEMFILE:.*Gemfile\.workspace"\?$' "$dir/.bundle/config" && printf ' linked'
    exit 0
  fi
  dir=${dir%/*}
done
exit 0
