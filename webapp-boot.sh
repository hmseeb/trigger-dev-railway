#!/bin/sh
# Trigger.dev webapp boot on Railway. Runs from the image's WORKDIR (/triggerdotdev).
# Upstream's entrypoint.sh (migrations, then the server) is unchanged; this adds two things.
set -eu

# 1. Sign-in allowlist from ADMIN_EMAIL. Upstream matches WHITELISTED_EMAILS and ADMIN_EMAILS
#    as anchored regexes, so a plain address is escaped first ("." and "+" are regex syntax).
#    Values you set yourself win.
if [ -n "${ADMIN_EMAIL:-}" ]; then
  escaped=$(printf '%s' "$ADMIN_EMAIL" | sed 's/[][\.*^$+?(){}|]/\\&/g')
  export WHITELISTED_EMAILS="${WHITELISTED_EMAILS:-$escaped}"
  export ADMIN_EMAILS="${ADMIN_EMAILS:-$escaped}"
  echo "[railway-boot] sign-in limited to WHITELISTED_EMAILS=$WHITELISTED_EMAILS"
fi

# 2. Worker token. Upstream's bootstrap creates the worker group on first boot and only prints
#    its random token, which a separate supervisor service cannot read. Once the group exists,
#    point its token hash at TRIGGER_WORKER_TOKEN (shared with the supervisor by reference).
#    Idempotent: runs every boot, and an unchanged hash is a no-op update.
if [ -n "${TRIGGER_WORKER_TOKEN:-}" ]; then
  node --input-type=module -e '
    const { loadPostgresClient, connectionOptions } = await import("/triggerdotdev/scripts/migration-lock.mjs");
    const { createHash } = await import("node:crypto");
    const { pooled, ...opts } = connectionOptions(process.env.DIRECT_URL || process.env.DATABASE_URL);
    const sql = loadPostgresClient()({ ...opts, max: 1, onnotice: () => {} });
    const group = process.env.TRIGGER_BOOTSTRAP_WORKER_GROUP_NAME || "bootstrap";
    const hash = createHash("sha256").update(process.env.TRIGGER_WORKER_TOKEN).digest("hex");
    for (let i = 0; i < 180; i++) {
      try {
        const rows = await sql`UPDATE "WorkerGroupToken" t SET "tokenHash" = ${hash}
          FROM "WorkerInstanceGroup" g WHERE g.name = ${group} AND g."tokenId" = t.id RETURNING t.id`;
        if (rows.length) { console.log(`[railway-boot] worker group "${group}" now accepts TRIGGER_WORKER_TOKEN`); break; }
      } catch (e) {
        if (i % 12 === 0) console.log(`[railway-boot] waiting for worker group "${group}": ${e.message}`);
      }
      await new Promise((r) => setTimeout(r, 5000));
    }
    await sql.end({ timeout: 2 });
  ' &
fi

exec ./scripts/entrypoint.sh
