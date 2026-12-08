# Upstream supervisor plus its own Docker engine, so task runs execute inside the
# Railway project instead of needing a host Docker socket or a Kubernetes cluster.
# Railway replicas are VMs with full capabilities and cgroup2; boot.sh remounts
# cgroup2 from inside the replica's cgroup namespace, starts dockerd, then runs
# upstream's supervisor unchanged. Probed live 2026-12-08, see ../template.json.
ARG TRIGGER_VERSION=v4.9.4
FROM ghcr.io/triggerdotdev/supervisor:${TRIGGER_VERSION}

USER root
# docker-engine pulls in containerd and runc; bash for `wait -n` in boot.sh.
RUN apk add --no-cache docker-engine docker-cli bash

# Runners share the replica's network: they reach the workload API on loopback
# and the webapp, Redis and the registry over Railway's private network.
ENV DOCKER_RUNNER_NETWORKS=host \
    TRIGGER_WORKLOAD_API_DOMAIN=127.0.0.1

COPY --chmod=755 boot.sh /boot.sh
ENTRYPOINT ["/usr/bin/dumb-init", "--", "/boot.sh"]
CMD ["node", "/app/apps/supervisor/dist/index.js"]
