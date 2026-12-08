# Deploy and Host Trigger.dev on Railway

Trigger.dev is an open source platform for background jobs and AI agent workflows in TypeScript: long-running tasks with no timeouts, retries, queues, schedules, waits and realtime run updates. This template runs the full self-hosted stack (Apache-2.0, v4.9.4), **including the worker that executes your tasks**, inside one Railway project. No Trigger.dev Cloud account, no external server and no Kubernetes cluster are needed.

## About Hosting Trigger.dev

A self-hosted Trigger.dev has two halves. The webapp is the dashboard, API and run engine. The supervisor executes each task run in its own container, which upstream expects to get from a host Docker socket or Kubernetes. Railway provides neither, so other Railway templates either leave tasks unable to run or rent a separate server for them. Here the supervisor runs its own Docker engine inside its Railway service, so runs start right next to the webapp on the private network.

Services:

- **webapp**: dashboard, API and run engine (upstream image, public). Applies Postgres and ClickHouse migrations on every start.
- **supervisor**: dequeues runs and starts one container per run, with the machine size you pick per task enforced as a memory and CPU limit (private).
- **registry**: a password-protected Docker registry that `trigger.dev deploy` pushes your task images to (public).
- **Postgres**, **Redis**, **ClickHouse** and **Electric**: state, queues, run analytics and realtime sync (private).
- **trigger-packets** bucket: large payloads and outputs.

Every secret is generated per deploy. You type one value: your email address.

## Common Use Cases

- Long-running AI agent and LLM workflows that would time out on serverless functions.
- Background jobs from a Next.js, Remix or Node.js app: emails, webhooks, video and PDF processing, data syncs.
- Scheduled (cron) tasks with retries, queues and concurrency limits.
- Keep task payloads, logs and the code that runs them on your own infrastructure.

## Dependencies for Trigger.dev Hosting

- PostgreSQL 17, Redis 7.4, ClickHouse 26.2 and Electric 1.2.4 (included)
- A Railway bucket (included)
- On the machine that deploys your tasks: Node.js and Docker (the CLI builds your task image locally, as with every self-hosted Trigger.dev)

### Deployment Dependencies

- Source: https://github.com/triggerdotdev/trigger.dev
- Self-hosting docs: https://trigger.dev/docs/self-hosting/overview
- This template's images and build sheet: https://github.com/hmseeb/trigger-dev-railway

### Implementation Details

**Sign in.** Open the webapp's public URL and enter the email address you gave at deploy time (`ADMIN_EMAIL`). No email provider is configured, so the magic link is printed to the logs instead of being emailed: open the **webapp** service, **Deploy Logs**, search for `sendEmail`, and open the link in the same browser. Only `ADMIN_EMAIL` can sign in; other addresses get "This email address isn't allowed to sign in on this instance". Then create an organization and a project.

**Deploy your first task.** In your app's repo:

```bash
npx trigger.dev@4.9.4 login -a https://YOUR_WEBAPP_DOMAIN --profile railway
npx trigger.dev@4.9.4 init -p YOUR_PROJECT_REF -a https://YOUR_WEBAPP_DOMAIN --profile railway
docker login YOUR_REGISTRY_DOMAIN -u trigger
npx trigger.dev@4.9.4 deploy --profile railway
```

The registry password is the `REGISTRY_PASSWORD` variable on the **registry** service. Keep the CLI and `@trigger.dev/sdk` on the same version as the webapp (4.9.4). The deploy builds an image on your machine, pushes it to the registry, and the supervisor pulls it when a run starts. `npx trigger.dev dev` works too and runs tasks on your machine against this instance.

**Trigger tasks from your app.** Use the API keys under **API keys** in the dashboard and point the SDK at your instance: `TRIGGER_SECRET_KEY=tr_prod_...` and `TRIGGER_API_URL=https://YOUR_WEBAPP_DOMAIN`.

**First boot.** The webapp takes one to three minutes to run its migrations. The supervisor logs `waiting for the webapp` until then, and `Connected to platform` once it is ready. Runs triggered before that stay queued and start afterwards.

**Email (optional).** To get magic links and alert emails by email, add `EMAIL_TRANSPORT=resend`, `RESEND_API_KEY` and `FROM_EMAIL` (or `EMAIL_TRANSPORT=smtp` with `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASSWORD`) to the webapp. Sign-in stays limited to `ADMIN_EMAIL`. To let teammates in, set `WHITELISTED_EMAILS` to a regex such as `@yourcompany\.com` (a bare `@domain` matches any address at that domain). Anyone who can sign in can run code on this project's compute, so never leave it open.

**Custom domain.** Add it to the webapp service. `APP_ORIGIN`, `LOGIN_ORIGIN` and `API_ORIGIN` follow the Railway domain, so set all three to your domain (with `https://`). For the registry, add a domain to the registry service and set `DEPLOY_REGISTRY_HOST` on the webapp and `DOCKER_REGISTRY_URL` on the supervisor to it.

**Scaling.** The supervisor runs every task container on its own replica, so its CPU and memory are your task capacity. Each run gets the machine preset you choose per task (`small-1x` by default). Run one supervisor replica. Task images are cached until the supervisor restarts and pulled again after that. Images in the registry accumulate with each deploy; old versions can be deleted through the registry API.

**Upgrades.** Change the webapp image tag and the supervisor image tag to the same release, then redeploy both. The webapp applies new migrations when it starts. Update the CLI and SDK in your project to match. Raise the ClickHouse version only, never lower it.

**What is not included.** Checkpoints (CRIU), so a waiting run keeps its container alive instead of being frozen; realtime streams v2 (this template uses the Redis-backed v1, set by `REALTIME_STREAMS_DEFAULT_VERSION=v1`); GitHub-connected deploys and preview branches, which need Trigger.dev Cloud's build service.

**Troubleshooting.**

- *Runs stay queued.* Check the supervisor logs for `Connected to platform`. If it says the worker token is invalid, redeploy the webapp: on every start it re-points the worker group at `TRIGGER_WORKER_TOKEN` and logs `now accepts TRIGGER_WORKER_TOKEN`.
- *`trigger.dev deploy` fails at the push step.* Run `docker login YOUR_REGISTRY_DOMAIN -u trigger` with the `REGISTRY_PASSWORD` from the registry service.
- *A run fails with an image pull error.* The supervisor pulls through the registry's public domain. Check the registry is up and that `DOCKER_REGISTRY_PASSWORD` on the supervisor matches the registry's password.
- *Do not attach a volume to the supervisor.* Services with a volume run without the privileges its Docker engine needs, and every run fails to start.

## Why Deploy Trigger.dev on Railway?

Railway is a singular platform to deploy your infrastructure stack. Railway will host your infrastructure so you don't have to deal with configuration, while allowing you to vertically and horizontally scale it.

By deploying Trigger.dev on Railway, you are one step closer to supporting a complete full-stack application with minimal burden. Host your servers, databases, AI agents, and more on Railway.
