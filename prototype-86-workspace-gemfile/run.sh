#!/bin/bash
# PROTOTYPE #86: entry point.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
docker run --rm -u "$(id -u):$(id -g)" -v "$here:/proto" gabrieletassoni/vscode-devcontainers-thecore:3 bash /proto/inside.sh
