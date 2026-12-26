# llm-evaluation-service Helm Chart

Deploys the LLM evaluation service, optional background worker, and optional Streamlit
console to Kubernetes.

The chart is intentionally small. It covers the API Deployment, Service, ServiceAccount,
ConfigMap, optional Secret, optional demo Postgres, NetworkPolicy rules, optional
worker workload, optional console workload, and optional Ingress. It can also run
Alembic migrations as a Helm pre-install/pre-upgrade Job.

The chart refuses unsafe settings when `config.environment` is not `local`: auth off,
the `latest` image tag, the demo Postgres and a short signing secret. See
`docs/security.md` from the repository root.

## Values Files

```text
values.yaml                Safe defaults and shared chart settings
values-local.yaml          Local cluster demo with in-cluster Postgres
values-dev.yaml            Managed-runtime example with external secrets
values-prod-example.yaml   Production-shaped example values
```

## Validate

```bash
helm lint charts/llm-evaluation-service

helm template llm-evaluation-service \
  charts/llm-evaluation-service \
  -f charts/llm-evaluation-service/values-local.yaml
```

The chart includes `values.schema.json`, so Helm validates value types and allowed
options, and refuses unknown keys.

Run the chart tests from the repository root:

```bash
./scripts/test-chart.sh
```

Render all provided values files:

```bash
helm template llm-evaluation-service charts/llm-evaluation-service \
  -f charts/llm-evaluation-service/values-local.yaml

helm template llm-evaluation-service charts/llm-evaluation-service \
  -f charts/llm-evaluation-service/values-dev.yaml

helm template llm-evaluation-service charts/llm-evaluation-service \
  -f charts/llm-evaluation-service/values-prod-example.yaml
```

## Local Install

`values-local.yaml` enables demo Postgres, creates demo Secret values, enables demo JWT
auth, runs migrations as a regular Kubernetes Job, runs the API and worker as separate
Deployments, and enables the companion Streamlit console.

```bash
helm upgrade --install llm-evaluation-service \
  charts/llm-evaluation-service \
  --namespace llm-evaluation \
  --create-namespace \
  -f charts/llm-evaluation-service/values-local.yaml
```

Check rollout:

```bash
kubectl -n llm-evaluation wait --for=condition=complete job \
  -l app.kubernetes.io/component=migrations --timeout=180s
kubectl -n llm-evaluation rollout status deployment/llm-evaluation-service
kubectl -n llm-evaluation rollout status deployment/llm-evaluation-service-worker
kubectl -n llm-evaluation get pods
```

Port-forward:

```bash
kubectl -n llm-evaluation port-forward service/llm-evaluation-service 8000:80
kubectl -n llm-evaluation port-forward service/llm-evaluation-service-console 8501:80
```

Test:

```bash
curl -s http://localhost:8000/health/ready
```

Expected response:

```json
{"status":"ready"}
```

Create a local demo bearer token from the service repository and use it for evaluation
requests or paste it into the console sidebar:

```bash
APP_AUTH_DEMO_SECRET=local-demo-secret \
python scripts/create_demo_jwt.py --tenant-id demo-tenant --subject local-user
```

Open the console at:

```text
http://localhost:8501
```

For the complete local platform flow, see `docs/local-platform.md` from the repository
root.

## Managed Runtime Install

Managed environments should provide secrets externally and use a managed Postgres
connection string. Do not enable demo Postgres outside local development.
For the full managed Kubernetes flow, see `docs/managed-kubernetes.md` from the
repository root.

Example with a pre-created Kubernetes Secret:

```bash
export APP_DATABASE_URL='<managed-postgres-connection-url>'
export APP_AUTH_DEMO_SECRET="$(openssl rand -hex 32)"

kubectl -n llm-evaluation create secret generic llm-evaluation-service-secrets \
  --from-literal=APP_DATABASE_URL="$APP_DATABASE_URL" \
  --from-literal=APP_AUTH_DEMO_SECRET="$APP_AUTH_DEMO_SECRET"
```

Both keys are needed. If one is missing, the pods do not start, so the service cannot
fall back to the public demo values that are built into its image.

The demo auth secret is suitable for local and non-production demonstration only.
Production deployments should use OIDC/JWKS or platform auth instead of the demo
shared-secret validator.

Install with the dev values and an immutable image tag:

```bash
helm upgrade --install llm-evaluation-service \
  charts/llm-evaluation-service \
  --namespace llm-evaluation \
  --create-namespace \
  -f charts/llm-evaluation-service/values-dev.yaml \
  --set image.tag=<service-full-commit-sha> \
  --set console.image.tag=sha-<console-full-commit-sha>
```

## Database Migrations

`values-dev.yaml` and `values-prod-example.yaml` enable the migration Job:

```yaml
migrations:
  enabled: true
```

By default the Job runs as a Helm `pre-install,pre-upgrade` hook:

```text
alembic upgrade head
```

The application config sets:

```yaml
config:
  autoCreateSchema: false
```

That keeps schema changes as an explicit deployment step instead of relying on app
startup to create tables.

`values-local.yaml` runs migrations as a regular Kubernetes Job with Helm hooks disabled
because the demo Postgres Deployment may not be ready before a pre-install hook runs.
For a fresh local namespace, API pods may be ready before the migration Job completes;
wait for the migration Job before submitting evaluations.

A Kubernetes Job cannot be changed after it exists. So the regular Job has the release
revision in its name (`llm-evaluation-service-migrations-<revision>`): each
`helm upgrade` makes a new Job and removes the old one. The hook Job keeps a fixed name,
because Helm deletes it and makes it again for each release.

The hook Job runs before Helm creates the other resources. It needs
`secrets.existingSecretName`, because a Secret that the chart creates does not exist yet
at that time. The chart refuses `migrations.useHelmHooks=true` with `secrets.create=true`.

## API And Worker Split

The chart can run evaluation processing in the API pods or in a separate worker
Deployment.

```yaml
worker:
  enabled: true
```

When `worker.enabled=true`, API pods run with `APP_PROCESS_ROLE=api` and worker pods run:

```text
python -m app.worker
```

Both workloads use the same service image, ConfigMap, Secret, and database. Pods restart
when a `config.*` value changes. Keep
`worker.enabled=true` for managed environments where API replicas should stay focused on
request handling and worker replicas should process queued jobs.

## Image Tags

The service repo publishes:

```text
ghcr.io/bfalkowski/llm-evaluation-service-starter:latest
ghcr.io/bfalkowski/llm-evaluation-service-starter:<full-commit-sha>
```

The console repo publishes:

```text
ghcr.io/bfalkowski/llm-evaluation-console:latest
ghcr.io/bfalkowski/llm-evaluation-console:sha-<full-commit-sha>
```

Use `latest` with `image.pullPolicy=Always` for quick local demos so the cluster does
not reuse a stale cached image. Use full commit SHA tags for managed runtime
deployments.

## Important Values

| Value | Purpose |
| --- | --- |
| `image.repository` | Container image repository |
| `image.tag` | Image tag to deploy. `latest` is refused outside a local environment |
| `image.digest` | Optional `sha256:` digest. When set, it is used and the tag is ignored |
| `replicaCount` | Number of API replicas |
| `service.annotations` | Optional Service annotations, including scrape metadata for `/metrics` |
| `config.environment` | Service environment label. Any value other than `local` turns on the strict checks |
| `config.processRole` | Default service process role when no separate worker is enabled |
| `config.otelExporter` | `console`, `otlp`, or `none` |
| `config.otelOtlpEndpoint` | OTLP collector endpoint |
| `config.workerStaleJobSeconds` | Age threshold for worker recovery of stale `running` jobs |
| `config.autoCreateSchema` | Whether the app creates tables on startup |
| `config.authEnabled` | Require bearer-token auth for evaluation routes. Default `true` |
| `config.authIssuer` | Expected demo JWT issuer |
| `config.authAudience` | Expected demo JWT audience |
| `worker.enabled` | Render a separate worker Deployment and set API pods to API-only mode |
| `worker.replicaCount` | Number of worker replicas |
| `extraEnv` | Extra environment variables for the API and worker containers |
| `serviceAccount.name` | Name of the ServiceAccount to create or to use |
| `secrets.create` | Create a Kubernetes Secret from values. For local demos |
| `secrets.authDemoSecret` | Local/demo HMAC secret for demo JWT auth |
| `secrets.existingSecretName` | Use an externally managed Secret. Not allowed together with `secrets.create` |
| `migrations.enabled` | Render the Alembic migration Job |
| `migrations.useHelmHooks` | Run the Job as a pre-install/pre-upgrade hook, or as a regular Job |
| `migrations.ttlSecondsAfterFinished` | Time after which Kubernetes deletes the finished Job |
| `postgresDemo.enabled` | Enable local demo Postgres. Refused outside a local environment |
| `networkPolicy.enabled` | Render NetworkPolicy resources. Default `true` |
| `networkPolicy.apiIngressFrom` | Who may reach the API from outside the release, as NetworkPolicy peers |
| `networkPolicy.consoleIngressFrom` | Who may reach the console, as NetworkPolicy peers |
| `ingress.enabled` | Render Ingress resource |
| `console.enabled` | Render the Streamlit console Deployment and Service |
| `console.image.tag` | Console image tag to deploy, in the form `sha-<full-commit-sha>` |
| `console.image.digest` | Optional `sha256:` digest for the console image |
| `console.config.apiBaseUrl` | Optional API URL override; defaults to the in-cluster service URL |
| `console.ingress.enabled` | Render console Ingress resource |

## Cleanup

```bash
helm uninstall llm-evaluation-service --namespace llm-evaluation
kubectl delete namespace llm-evaluation
```

## Notes

- Secret values in `values-local.yaml` are only for local demos.
- Production deployments should replace demo JWT validation with OIDC/JWKS or platform auth.
- Managed environments should inject secrets through the platform or deployment pipeline.
- NetworkPolicy only works when the network plugin of the cluster enforces it. `scripts/smoke-test.sh` checks this on a live cluster.
- With the network policy on, an ingress controller or Prometheus in another namespace must be listed in `networkPolicy.apiIngressFrom`.
- The chart does not install an OpenTelemetry Collector; it only configures the service to export to one.
