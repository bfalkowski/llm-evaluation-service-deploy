# Platform Map

The project is split into three repositories with separate responsibilities.

```mermaid
flowchart LR
    service["llm-evaluation-service-base<br/>FastAPI API, worker, storage, telemetry"]
    console["llm-evaluation-service-console<br/>Streamlit operator console"]
    deploy["llm-evaluation-service-deploy<br/>Helm chart and environment values"]
    ghcr["GHCR<br/>container images"]
    k8s["Managed Kubernetes<br/>API, worker, console, migrations"]
    postgres["Managed Postgres"]
    otel["OpenTelemetry Collector"]

    service --> ghcr
    console --> ghcr
    deploy --> k8s
    ghcr --> k8s
    k8s --> postgres
    k8s --> otel
```

## Repositories

| Repository | Owns | Publishes |
| --- | --- | --- |
| `llm-evaluation-service-base` | FastAPI service, domain logic, storage, OpenAPI, tests | `ghcr.io/bfalkowski/llm-evaluation-service-starter` |
| `llm-evaluation-service-console` | Streamlit console and console API client | `ghcr.io/bfalkowski/llm-evaluation-console` |
| `llm-evaluation-service-deploy` | Helm chart, values, deployment runbooks | Kubernetes manifests rendered by Helm |

## Runtime Shape

- API pods serve job submission, job listing, status, and tenant-scoped details.
- Worker pods claim queued jobs from Postgres and score them.
- Console pods call the API through the in-cluster Service by default.
- Migration Jobs run Alembic before managed-environment rollouts.
- Managed Postgres stores job metadata and request payloads.
- The OTLP collector receives traces when `APP_OTEL_EXPORTER=otlp`.

## Local Shape

Local values enable:

- API Deployment.
- Worker Deployment.
- Console Deployment.
- Demo Postgres Deployment.
- Demo Secret values.
- Migration Job.

See `docs/local-platform.md`.

## Managed Shape

Managed values assume:

- Immutable image tags.
- Managed Postgres.
- Externally managed secrets.
- Migration Job enabled.
- Separate API and worker Deployments.
- Separate API and console ingress.
- Network policy that lists who may reach the API and the console.
- OTLP collector endpoint.

See `docs/managed-kubernetes.md`.
