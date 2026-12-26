# Roadmap

What the project has now, and what it still needs before it is a complete platform
slice.

## Done

- **Auth at the API.** The API reads the tenant from a signed bearer token. The chart
  turns auth on by default and refuses to turn it off outside a local environment. The
  token check is a demo with one shared secret.
- **API and worker split.** The API and the worker run as separate Deployments from one
  image. Workers claim queued jobs from Postgres and recover stale jobs.
- **Explicit migrations.** An Alembic Job updates the schema before new pods start.
- **Metrics.** The service exposes request, job status, scoring and queue depth metrics
  at `/metrics`. The chart supports scrape annotations.
- **Hardened workloads.** Non-root containers with a read-only filesystem, no Kubernetes
  API token, and network rules that are closed by default. See `docs/security.md`.
- **Chart tests in CI.** Rule tests, schema validation, a manifest linter and a live
  install on a test cluster.

## Next

### 1. Real identity provider

Replace the demo shared-secret tokens.

- The service checks tokens from an identity provider with OIDC and JWKS.
- The console signs the operator in through the ingress or an app login flow.
- The chart drops `APP_AUTH_DEMO_SECRET`.

### 2. Model provider adapter

The service scores with a mock evaluator. Replace it with a provider adapter.

- Provider calls sit behind an interface.
- Timeouts, retries and budget limits are explicit.
- Prompt and answer text is not logged or traced by default.
- The chart gets the provider key from a Secret and limits worker egress to the provider.

### 3. Supply chain checks

- Scan the container images for known vulnerabilities.
- Sign the images and check the signature before deployment.
- Deploy by digest and generate an SBOM.

### 4. GitOps automation

- An image publish opens a pull request in this repository with the new tag.
- CI validates the chart before the merge.
- A GitOps controller applies the values. A rollback is a revert.

### 5. Production data policy

- A documented retention period for prompts and answers.
- Durable, append-only audit events.
- Controlled and logged operator access to job details.

### 6. Environment promotion

- A staging values file that mirrors production controls at a lower scale.
- Promotion of the same image digest from dev to staging to production.

### 7. Availability

- PodDisruptionBudgets and autoscaling for the API and the worker.
- A health signal for the worker, so Kubernetes can restart a stuck worker.
