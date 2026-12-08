#!/usr/bin/env bash
# Contract test for webapp-boot.sh, run inside the pinned upstream webapp image exactly as the
# Railway start command runs it (printenv the variable into a file, then sh it).
#   1. ADMIN_EMAIL with regex metacharacters becomes an escaped, exact-match allowlist
#   2. the worker-token pin rewrites the bootstrap group's token hash once the group exists,
#      using the image's own postgres client, and leaves other groups alone
#   3. the script ends by exec'ing upstream's ./scripts/entrypoint.sh from WORKDIR
set -euo pipefail
cd "$(dirname "$0")/.."
IMG=${WEBAPP_IMAGE:-ghcr.io/triggerdotdev/trigger.dev:v4.9.4}
NET=trg-boot-test
fail() { echo "FAIL: $*"; cleanup; exit 1; }
cleanup() { docker rm -f trg-boot-pg trg-boot-app >/dev/null 2>&1 || :; docker network rm $NET >/dev/null 2>&1 || :; }
cleanup; docker network create $NET >/dev/null

docker run -d --name trg-boot-pg --network $NET -e POSTGRES_PASSWORD=pw -e POSTGRES_DB=trigger postgres:17 >/dev/null
for _ in $(seq 30); do docker exec trg-boot-pg pg_isready -U postgres -d trigger >/dev/null 2>&1 && break; sleep 1; done
sleep 2

# Stub entrypoint: prints the allowlist it was given, then waits for the pin to land.
STUB='#!/bin/sh
echo "ENTRYPOINT_RAN cwd=$(pwd) WL=$WHITELISTED_EMAILS AD=$ADMIN_EMAILS"
sleep 20'
BOOT=$(cat webapp-boot.sh)
TOKEN=tr_wgt_testtoken123
docker run -d --name trg-boot-app --network $NET --user root \
  -e "BOOT=$BOOT" -e "STUB=$STUB" -e 'ADMIN_EMAIL=a.b+c@x.com' -e "TRIGGER_WORKER_TOKEN=$TOKEN" \
  -e 'DATABASE_URL=postgresql://postgres:pw@trg-boot-pg:5432/trigger?schema=public&sslmode=disable' \
  --entrypoint /bin/sh "$IMG" -c 'printenv STUB > scripts/entrypoint.sh && chmod +x scripts/entrypoint.sh && printenv BOOT > /tmp/boot.sh && exec /bin/sh /tmp/boot.sh' >/dev/null

sleep 4
# Tables appear after boot started, the way upstream's migrations create them under the pin's poll.
docker exec trg-boot-pg psql -qU postgres -d trigger -c '
  CREATE TABLE "WorkerGroupToken" (id text PRIMARY KEY, "tokenHash" text UNIQUE);
  CREATE TABLE "WorkerInstanceGroup" (id text PRIMARY KEY, name text, "tokenId" text UNIQUE);
  INSERT INTO "WorkerGroupToken" VALUES ($$t1$$, $$old1$$), ($$t2$$, $$old2$$);
  INSERT INTO "WorkerInstanceGroup" VALUES ($$g1$$, $$bootstrap$$, $$t1$$), ($$g2$$, $$other$$, $$t2$$);' >/dev/null
sleep 8
logs=$(docker logs trg-boot-app 2>&1)

echo "$logs" | grep -qF 'ENTRYPOINT_RAN cwd=/triggerdotdev WL=a\.b\+c@x\.com AD=a\.b\+c@x\.com' || { echo "$logs"; fail "allowlist/entrypoint"; }
docker run --rm --entrypoint node "$IMG" -e '
  const p = String.raw`a\.b\+c@x\.com`, m = (e) => new RegExp(`^(?:${p})$`).test(e);
  if (!m("a.b+c@x.com") || m("aXb+c@x.com") || m("a.bbc@x.com") || m("evil.a.b+c@x.com")) process.exit(1);' \
  || fail "escaped allowlist does not match exactly one address"
echo "ok 1 allowlist escaped, exact match, entrypoint exec'd from WORKDIR"

want=$(printf '%s' "$TOKEN" | shasum -a 256 | cut -d' ' -f1)
got=$(docker exec trg-boot-pg psql -tAU postgres -d trigger -c 'SELECT "tokenHash" FROM "WorkerGroupToken" ORDER BY id' | tr '\n' ' ')
[ "$got" = "$want old2 " ] || { echo "$logs"; fail "token hashes: $got"; }
echo "$logs" | grep -q 'now accepts TRIGGER_WORKER_TOKEN' || fail "no pin log line"
echo "ok 2 bootstrap group token pinned, other group untouched"
cleanup
echo PASS
