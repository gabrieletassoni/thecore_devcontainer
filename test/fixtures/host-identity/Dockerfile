# The derived image a Workspace devcontainer builds (#74): the published dev
# image plus one RUN of the rename script, with the host identity that
# .devcontainer/host-identity.sh writes to .devcontainer/.env passed as build
# args. Used by test/host-identity.sh.
ARG DEV_IMAGE=gabrieletassoni/vscode-devcontainers-thecore:3
FROM ${DEV_IMAGE}
ARG HOST_USER
ARG HOST_UID
ARG HOST_GID
ARG HOST_HOME
USER root
RUN thecore-host-user.sh "${HOST_USER}" "${HOST_UID}" "${HOST_GID}" "${HOST_HOME}"
USER ${HOST_USER:-vscode}
