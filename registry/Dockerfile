# registry:2 with basic auth from two variables. Upstream mounts a hand-made
# htpasswd file; Railway has no file mounts and the password is generated per
# deploy, so the bcrypt line is written at boot.
FROM registry:2.8.3
RUN apk add --no-cache apache2-utils
COPY --chmod=755 entrypoint.sh /railway-entrypoint.sh
ENTRYPOINT ["/railway-entrypoint.sh"]
