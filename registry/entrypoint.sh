#!/bin/sh
set -eu
: "${REGISTRY_USERNAME:?REGISTRY_USERNAME is required; this registry never runs without auth}"
: "${REGISTRY_PASSWORD:?REGISTRY_PASSWORD is required; this registry never runs without auth}"
mkdir -p /auth
htpasswd -Bbn "$REGISTRY_USERNAME" "$REGISTRY_PASSWORD" > /auth/htpasswd
export REGISTRY_AUTH=htpasswd
export REGISTRY_AUTH_HTPASSWD_REALM="Trigger.dev registry"
export REGISTRY_AUTH_HTPASSWD_PATH=/auth/htpasswd
# A bare :port is dual-stack in Go (Railway's private network is IPv6, its healthcheck
# IPv4). Not [::]:port: the registry parses env overrides as YAML, where [ starts a list.
export REGISTRY_HTTP_ADDR=":${PORT:-5000}"
export REGISTRY_STORAGE_DELETE_ENABLED=true
exec registry serve /etc/docker/registry/config.yml
