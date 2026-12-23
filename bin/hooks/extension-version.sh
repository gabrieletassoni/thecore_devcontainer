#!/bin/bash -e
# Pre-build hook of the dev image: writes build/thecore-version.txt, the version of the VS Code
# extension found in submodules/ (the motd compares it with a scaffold's, scripts/thecore-motd.sh).
# Run by bin/build-image before the docker build step. The extension itself is not packaged or
# bundled in the image: it comes from the extension stores (#79).
# Also removes any locally built thecore_generators gem (bin/thecore-generators-gem): what
# bin/build-image builds is published, so it takes the gem from rubygems.org only (#92).

mkdir -p build
rm -f build/*.vsix build/thecore-version.txt build/thecore_generators-*.gem

for d in submodules/*/; do
    if [[ -f "${d}extension.js" ]]; then
        node -p "require('./${d}package.json').version" > build/thecore-version.txt
        echo "Extension in ${d}: version $(cat build/thecore-version.txt) -> build/thecore-version.txt"
    fi
done
