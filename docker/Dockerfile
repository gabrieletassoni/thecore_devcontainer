# The app image, in two stages: gems are compiled on the full base (thecore-common), the app runs
# on the deploy image (thecore, on the slim thecore-runtime), which has no compiler. Both bases have
# the same Ruby patch, RubyGems and Bundler, and the same bundle settings (Dockerfile.deploy).
# An app with its own Dockerfile must build the same way, bundle clean included.
# The images are build args only so that test/images.sh can build on images it built itself.
ARG THECORE_BUILDER_IMAGE=gabrieletassoni/thecore-common:3
ARG THECORE_RUNTIME_IMAGE=gabrieletassoni/thecore:3

FROM ${THECORE_BUILDER_IMAGE} AS gems

WORKDIR /app

# Copy the Rails Appplication leaving out what .dockerignore excludes (docker-build.sh provides a default one)
ADD . /app

SHELL ["/bin/bash", "-c"]

# The deploy image's bundle settings, then the gems; bundle clean drops the versions the lock does
# not select, which the apps' CI cache brings into vendor/bundle (#65).
RUN --mount=type=secret,id=bundle_env \
    set -a; [ -f /run/secrets/bundle_env ] && . /run/secrets/bundle_env; set +a; \
    bundle config set path "/app/vendor/bundle" \
    && bundle config set without development test \
    && bundle config build.nokogiri --use-system-libraries \
    && bundle config get path \
    && bundle install \
    && bundle clean \
    && rm -rf tmp/cache/* /tmp/*

FROM ${THECORE_RUNTIME_IMAGE}

# The app with its installed bundle; the bundle settings are already the deploy image's own.
COPY --from=gems /app /app
