#!/bin/bash
# Start a Docker engine inside this Railway replica, then run the supervisor ("$@").
# Exits when either one exits, so Railway's restart policy brings both back.
set -euo pipefail
log() { echo "[boot] $*"; }

# Same CA-distrust preload upstream's entrypoint.sh puts on NODE_OPTIONS.
case " ${NODE_OPTIONS:-} " in
  *" --require=/app/scripts/distrust-cas.cjs "*) ;;
  *) export NODE_OPTIONS="--require=/app/scripts/distrust-cas.cjs${NODE_OPTIONS:+ $NODE_OPTIONS}" ;;
esac

# cgroup2. Railway mounts the VM root's cgroup2 twice at /sys/fs/cgroup (rw, then a
# read-only layer on top). Both show the VM root, not this replica's cgroup namespace,
# so runc gets EROFS on the top layer and ENOENT on the one below (nsdelegate refuses
# to migrate a process across the namespace boundary). A fresh mount made from inside
# the namespace is rooted at it. Then the moby dind dance: move every process into
# /init so the root can delegate controllers (no-internal-processes rule).
# (Detect via /proc/mounts: busybox `stat -f` does not print "cgroup2fs".)
if grep -q '^[^ ]* /sys/fs/cgroup cgroup2 ' /proc/mounts; then
  while grep -q ' /sys/fs/cgroup ' /proc/mounts; do umount /sys/fs/cgroup || break; done
  mount -t cgroup2 cgroup2 /sys/fs/cgroup
  mkdir -p /sys/fs/cgroup/init
  xargs -rn1 < /sys/fs/cgroup/cgroup.procs > /sys/fs/cgroup/init/cgroup.procs 2>/dev/null || :
  sed -e 's/ / +/g' -e 's/^/+/' < /sys/fs/cgroup/cgroup.controllers > /sys/fs/cgroup/cgroup.subtree_control
  log "cgroup2 delegated: $(cat /sys/fs/cgroup/cgroup.subtree_control)"
else
  log "no cgroup2 at /sys/fs/cgroup; dockerd will likely fail to start containers"
fi

# No bridge and no iptables: runners use the host network (DOCKER_RUNNER_NETWORKS=host).
rm -f /var/run/docker.pid
dockerd --host=unix:///var/run/docker.sock --bridge=none --iptables=false --ip6tables=false \
  --log-level="${DOCKERD_LOG_LEVEL:-warn}" &
dockerd_pid=$!
for _ in $(seq 90); do
  docker info >/dev/null 2>&1 && break
  kill -0 "$dockerd_pid" 2>/dev/null || { log "dockerd exited during startup"; exit 1; }
  sleep 1
done
docker info >/dev/null 2>&1 || { log "dockerd not ready after 90s"; exit 1; }
log "dockerd ready ($(docker version --format '{{.Server.Version}}'), storage $(docker info --format '{{.Driver}}'))"

# Each deploy of your tasks is a new image; drop ones no run has used for a while.
( while sleep 21600; do
    docker container prune -f >/dev/null 2>&1 || :
    docker image prune -af --filter "until=${IMAGE_PRUNE_AFTER:-72h}" >/dev/null 2>&1 || :
  done ) &

# On a fresh deploy the webapp spends a minute or two on migrations; the supervisor exits if it
# cannot connect, so wait here instead of crash-looping. No healthcheck on this service, so the
# wait has no deadline.
if [ -n "${TRIGGER_API_URL:-}" ]; then
  n=0
  until wget -q -O /dev/null -T 5 "${TRIGGER_API_URL%/}/healthcheck"; do
    kill -0 "$dockerd_pid" 2>/dev/null || { log "dockerd exited while waiting"; exit 1; }
    [ $((n % 6)) = 0 ] && log "waiting for the webapp at $TRIGGER_API_URL"
    n=$((n + 1)); sleep 5
  done
  log "webapp is up"
fi

"$@" &
main_pid=$!
trap 'kill -TERM "$main_pid" "$dockerd_pid" 2>/dev/null || :' TERM INT
set +e
wait -n "$main_pid" "$dockerd_pid"
code=$?
kill -TERM "$main_pid" "$dockerd_pid" 2>/dev/null
wait "$main_pid" 2>/dev/null
log "exiting with $code"
exit "$code"
