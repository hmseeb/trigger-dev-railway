# Trigger.dev on Railway

[![Deploy on Railway](https://railway.com/button.svg)](https://railway.com/deploy/triggerdev-official-image)

Railway template for self-hosted [Trigger.dev](https://github.com/triggerdotdev/trigger.dev) v4.9.4, with task runs executing **inside the Railway project**.

Upstream's supervisor starts every run as a container through a host Docker socket or Kubernetes. Railway exposes neither, so the supervisor here runs its own `dockerd`:

- A Railway service **without a volume** runs as a VM replica: root, every capability, cgroup2, ext4 root.
- `/sys/fs/cgroup` there is the VM root's cgroup2, mounted twice (rw, then a read-only layer). runc fails on both. `supervisor/boot.sh` mounts a fresh cgroup2 from inside the replica's cgroup namespace and delegates controllers, the way moby's dind script does. Then it starts `dockerd --bridge=none --iptables=false`, waits for the webapp, and runs upstream's supervisor unchanged.
- Runners use the host network. They reach the workload API on `127.0.0.1:8020` and everything else over Railway's private network. Machine presets are enforced as cgroup limits.
- A service **with** a volume is placed as a plain container instead: one read-only cgroup2 mount, and `umount`/`mount` return EPERM. So the supervisor must never get a volume.

All of this was probed live on 2026-12-08. The evidence is in `template.json`'s `$note` keys.

## Layout

| Path | What |
|---|---|
| `template.json` | Build sheet: every service, variable, start command, with the reasons |
| `supervisor/` | `ghcr.io/hmseeb/trigger-dev-railway-supervisor`: upstream supervisor + Alpine docker-engine + `boot.sh` |
| `registry/` | `ghcr.io/hmseeb/trigger-dev-railway-registry`: `registry:2.8.3` with basic auth from `REGISTRY_USERNAME`/`REGISTRY_PASSWORD` |
| `webapp-boot.sh` | Webapp start script (shipped as a variable): sign-in allowlist from `ADMIN_EMAIL`, worker-token handoff, then upstream's entrypoint |
| `clickhouse/` | Upstream's ClickHouse config files, shipped as variables |
| `test/` | Contract tests, run in CI against the pushed images |
| `TEMPLATE_OVERVIEW.md` | Marketplace listing and deployer guide |
| `upsert.py`, `build_source.py`, `deploy_as_stranger.py`, `status.py`, `publish.py` | Railway API pipeline |

## Worker token handoff

The webapp's bootstrap creates the worker group on first boot and prints a random token once. A separate supervisor service cannot read that file. So `webapp-boot.sh` sets the bootstrap group's `tokenHash` to `sha256(TRIGGER_WORKER_TOKEN)` once the group exists, on every boot. The supervisor references the same variable. Upstream stores the token as a plain sha256, see `workerGroupTokenService.server.ts`.

## Images

`.github/workflows/build.yml` builds both images on push, then runs `test/supervisor.sh`, `test/registry.sh` and `test/webapp-boot.sh`. Bump `TAG` in the workflow and in `template.json` together.
