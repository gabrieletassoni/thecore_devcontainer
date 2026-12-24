#!/bin/bash -e
# Pre-build hook of the dev image, run by bin/build-image before the docker build step: removes any
# locally built thecore_generators gem (bin/thecore-generators-gem). What bin/build-image builds is
# published, so it takes the gem from rubygems.org only (#92).

rm -f build/thecore_generators-*.gem
