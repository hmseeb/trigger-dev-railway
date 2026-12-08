#!/usr/bin/env bash
# Contract test for the registry image (registry/Dockerfile + entrypoint.sh).
# Usage: test/registry.sh [image]
#   1. no credentials -> the container refuses to start (never an open registry)
#   2. /v2/ answers 401 without auth and 200 with REGISTRY_USERNAME/REGISTRY_PASSWORD
#   3. a real docker push and pull round-trip through it
#   4. listens on PORT, on IPv6 too (Railway's private network)
set -euo pipefail
cd "$(dirname "$0")/.."
IMG=${1:-trigger-registry:test}
if [ -z "${1:-}" ]; then docker build -q --platform linux/amd64 -t "$IMG" registry >/dev/null; fi
fail() { echo "FAIL: $*"; docker rm -f trg-reg >/dev/null 2>&1 || true; exit 1; }

if docker run --rm --platform linux/amd64 "$IMG" >/dev/null 2>&1; then fail "started without credentials"; fi
echo "ok 1 refuses to start without credentials"

PW='p@ss w0rd$x'
docker rm -f trg-reg >/dev/null 2>&1 || true
docker run -d --name trg-reg --platform linux/amd64 -p 15055:5000 -e PORT=5000 \
  -e REGISTRY_USERNAME=trigger -e "REGISTRY_PASSWORD=$PW" "$IMG" >/dev/null
for _ in $(seq 30); do curl -s -o /dev/null localhost:15055/v2/ && break; sleep 1; done
[ "$(curl -s -o /dev/null -w '%{http_code}' localhost:15055/v2/)" = 401 ] || fail "no-auth not 401"
[ "$(curl -s -o /dev/null -w '%{http_code}' -u "trigger:$PW" localhost:15055/v2/)" = 200 ] || fail "auth not 200"
echo "ok 2 basic auth enforced"

echo "$PW" | docker login -u trigger --password-stdin localhost:15055 >/dev/null
docker pull -q --platform linux/amd64 alpine:3.20 >/dev/null
docker tag alpine:3.20 localhost:15055/trigger/probe:1
docker push -q localhost:15055/trigger/probe:1 >/dev/null || fail "push"
docker rmi -f localhost:15055/trigger/probe:1 >/dev/null
docker pull -q localhost:15055/trigger/probe:1 >/dev/null || fail "pull"
docker logout localhost:15055 >/dev/null
echo "ok 3 push/pull round trip"

docker exec trg-reg sh -c 'netstat -ltn 2>/dev/null | grep -q ":::5000"' || fail "not listening on [::]:5000"
echo "ok 4 dual-stack listener"
docker rm -f trg-reg >/dev/null
echo PASS
