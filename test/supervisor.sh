#!/usr/bin/env bash
# Contract test for the supervisor image (supervisor/Dockerfile + boot.sh).
# Usage: test/supervisor.sh [image]   (default: builds supervisor/ as trigger-supervisor:test)
#
# Proves, locally under a privileged container with its own cgroup namespace (the same
# shape as a Railway replica: root, all caps, cgroup2, private cgroupns):
#   1. the image runs as root and ships dockerd, docker, bash and /boot.sh
#   2. boot.sh remounts cgroup2, starts dockerd and runs its arguments as the main process
#   3. a nested container starts on the host network with a memory limit (what the
#      supervisor's DockerWorkloadManager asks for with ENFORCE_MACHINE_PRESETS=1)
#   4. the default CMD is still upstream's supervisor entrypoint
set -euo pipefail
cd "$(dirname "$0")/.."
IMG=${1:-trigger-supervisor:test}
if [ -z "${1:-}" ]; then docker build -q --platform linux/amd64 -t "$IMG" supervisor >/dev/null; fi
fail() { echo "FAIL: $*"; exit 1; }

user=$(docker image inspect "$IMG" --format '{{.Config.User}}')
[ "$user" = "root" ] || [ "$user" = "0" ] || fail "image user is '$user', want root"
docker run --rm --entrypoint sh "$IMG" -c 'command -v dockerd && command -v docker && command -v bash && test -x /boot.sh' >/dev/null \
  || fail "dockerd/docker/bash//boot.sh missing"
echo "ok 1 root + binaries"

cmd=$(docker image inspect "$IMG" --format '{{json .Config.Cmd}}')
[ "$cmd" = '["node","/app/apps/supervisor/dist/index.js"]' ] || fail "CMD is $cmd"
ep=$(docker image inspect "$IMG" --format '{{json .Config.Entrypoint}}')
[ "$ep" = '["/usr/bin/dumb-init","--","/boot.sh"]' ] || fail "ENTRYPOINT is $ep"
echo "ok 2 entrypoint dumb-init /boot.sh, CMD upstream supervisor"

# Harness only: overlay cannot stack on this test container's own overlay root, so give dockerd a
# volume. On Railway the supervisor has no volume (it would lose its VM) and its root is ext4.
out=$(docker run --rm --privileged --cgroupns=private --platform linux/amd64 -v /var/lib/docker "$IMG" \
  sh -c 'docker run --rm --network host -m 256m alpine:3.20 sh -c "echo NESTED_OK; cat /sys/fs/cgroup/memory.max"' 2>&1) \
  || { echo "$out" | tail -20; fail "nested run failed"; }
echo "$out" | grep -q NESTED_OK || { echo "$out" | tail -20; fail "no NESTED_OK"; }
echo "$out" | grep -qx 268435456 || { echo "$out" | tail -20; fail "memory limit not applied"; }
echo "ok 3 nested container with host network and 256m limit"

# 5. With TRIGGER_API_URL set, the main command waits until <url>/healthcheck answers.
docker rm -f trg-sup-wait >/dev/null 2>&1 || :
docker run -d --name trg-sup-wait --privileged --cgroupns=private --platform linux/amd64 -v /var/lib/docker \
  -e TRIGGER_API_URL=http://127.0.0.1:18999 "$IMG" sh -c 'echo MAIN_STARTED; sleep 30' >/dev/null
sleep 15
docker logs trg-sup-wait 2>&1 | grep -q MAIN_STARTED && { docker rm -f trg-sup-wait >/dev/null; fail "main started before the webapp was up"; }
docker logs trg-sup-wait 2>&1 | grep -q 'waiting for the webapp' || { docker logs trg-sup-wait 2>&1 | tail; docker rm -f trg-sup-wait >/dev/null; fail "no waiting log"; }
docker exec trg-sup-wait sh -c 'mkdir -p /www && echo ok > /www/healthcheck && (busybox httpd -p 127.0.0.1:18999 -h /www &)'
sleep 12
logs=$(docker logs trg-sup-wait 2>&1); docker rm -f trg-sup-wait >/dev/null
echo "$logs" | grep -q 'webapp is up' && echo "$logs" | grep -q MAIN_STARTED || { echo "$logs" | tail; fail "main did not start after the webapp came up"; }
echo "ok 5 waits for the webapp before starting the supervisor"

# boot.sh must be POSIX-clean enough that Railway's raw exec of the ENTRYPOINT works: no CRLF.
! grep -q $'\r' supervisor/boot.sh || fail "CRLF in boot.sh"
echo "ok 4 boot.sh clean"
echo PASS
