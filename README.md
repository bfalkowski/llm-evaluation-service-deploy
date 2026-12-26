# llm-evaluation-service-deploy

[![CI](https://github.com/bfalkowski/llm-evaluation-service-deploy/actions/workflows/ci.yml/badge.svg)](https://github.com/bfalkowski/llm-evaluation-service-deploy/actions/workflows/ci.yml)

A Helm chart that runs an LLM evaluation stack on Kubernetes: a FastAPI service, a
background worker, a Streamlit console and database migrations.

This repository is the deployment part of a three-repository project. The other two
repositories build the container images. This one decides how they run: which image,
which settings, which secrets, and who can talk to whom on the network.

| Repository | What it holds | What it publishes |
| --- | --- | --- |
| [llm-evaluation-service-base](https://github.com/bfalkowski/llm-evaluation-service-base) | FastAPI service and worker, storage, tests | `ghcr.io/bfalkowski/llm-evaluation-service-starter` |
| [llm-evaluation-service-console](https://github.com/bfalkowski/llm-evaluation-service-console) | Streamlit console | `ghcr.io/bfalkowski/llm-evaluation-console` |
| **llm-evaluation-service-deploy** (this one) | Helm chart, values for each environment, runbooks, chart tests | Kubernetes manifests |

The two source repositories were renamed on GitHub. The image names keep the old names, so existing tags and pulls continue to work.

## What the chart deploys

```mermaid
flowchart LR
    user([Operator])
    client([API client])

    subgraph release["One Helm release"]
        console["Console<br/>Streamlit"]
        api["API<br/>FastAPI"]
        worker["Worker"]
        migrate["Migration Job<br/>alembic upgrade head"]
    end

    db[("Postgres<br/>managed, or demo in local")]
    otel["OpenTelemetry Collector<br/>not part of the chart"]

    user --> console
    client --> api
    console --> api
    api --> db
    worker --> db
    migrate --> db
    api -.-> otel
    worker -.-> otel
```

- The **API** takes evaluation jobs and answers status requests.
- The **worker** takes queued jobs from Postgres and scores them.
- The **console** is a web page for an operator. It calls the API inside the cluster.
- The **migration Job** updates the database schema before new pods start.

## Quick start on a local cluster

You need a local Kubernetes cluster (Docker Desktop, kind, k3s or minikube), `kubectl`
and Helm.

```bash
helm upgrade --install llm-evaluation-service \
  charts/llm-evaluation-service \
  --namespace llm-evaluation \
  --create-namespace \
  -f charts/llm-evaluation-service/values-local.yaml

kubectl -n llm-evaluation wait --for=condition=complete job \
  -l app.kubernetes.io/component=migrations --timeout=180s
kubectl -n llm-evaluation port-forward service/llm-evaluation-service 8000:80
curl -s http://localhost:8000/health/ready
```

[docs/local-platform.md](docs/local-platform.md) has the full local runbook: tokens, a
first evaluation request, the console, and cleanup.

## Security model

The chart is strict by default, and it refuses unsafe settings outside local use.
[docs/security.md](docs/security.md) explains each rule and its limits.

| Area | What the chart does |
| --- | --- |
| Containers | Every container runs as a non-root user, with a read-only root filesystem, no Linux capabilities, no privilege escalation and the default seccomp profile. This includes the demo Postgres. |
| Kubernetes API | No pod gets a Kubernetes API token. |
| Network | All pods of the release refuse incoming traffic by default. The chart then opens only the paths in the diagram above. Other pods in the cluster cannot reach the API, the console or the database unless you list them. |
| Secrets | Pods read each secret value from a named Secret key. A missing key stops the pod, so the service cannot fall back to its built-in demo values. |
| Auth | Bearer-token auth is on by default. It can only be turned off in a local environment. |
| Images | The `latest` tag is refused outside a local environment. Use a commit tag or a `sha256` digest. |
| Demo parts | The demo Postgres and short signing secrets are refused outside a local environment. |
| Values | A JSON schema checks every value and refuses unknown keys, so a typing error cannot pass silently. |

The token check in the service is a demo: tokens are signed with one shared secret. A
real production setup needs an identity provider. See the limits in
[docs/security.md](docs/security.md).

## Tests and CI

Every push and pull request runs three jobs.

| Job | What it proves |
| --- | --- |
| Chart tests | `scripts/test-chart.sh` lints and renders every values file, then checks each safety rule with one accepted case and one refused case. `kubeconform` validates the manifests against the Kubernetes schemas. `kube-linter` checks them against security and reliability rules. |
| Script and workflow lint | `shellcheck` and `actionlint`. |
| Install on a real cluster | `scripts/smoke-test.sh` installs the chart on a kind cluster. It then checks that the API refuses a missing token and a forged token, that no container runs as root or can write to its filesystem, that the network rules block other pods, and that an upgrade of the same release works. |

Run the same checks on your machine:

```bash
./scripts/test-chart.sh     # needs only helm
./scripts/smoke-test.sh     # needs a cluster; makes and removes its own namespace
```

The workflow has read-only permissions and uses no secrets. Actions are pinned to a
commit and tools to an image digest.

## Environments

| Values file | Use | Database | Secrets | Image tags |
| --- | --- | --- | --- | --- |
| `values-local.yaml` | Demo on your machine | Demo Postgres in the cluster, no stored data | Public demo values in the file | `latest` |
| `values-dev.yaml` | Shared dev cluster | Managed Postgres | A Secret that the platform manages | Commit tag or digest |
| `values-prod-example.yaml` | Example of a production shape | Managed Postgres | A Secret that the platform manages | Commit tag or digest |

Do not commit real secrets. See [docs/secrets.md](docs/secrets.md).

## Repository layout

```text
charts/llm-evaluation-service/   The chart: templates, values files, values schema
scripts/test-chart.sh            Offline chart tests
scripts/smoke-test.sh            Live install test
docs/                            Runbooks and background
.github/workflows/ci.yml         CI
```

## More documentation

- [Chart README](charts/llm-evaluation-service/README.md): install commands and all values.
- [Security](docs/security.md): the rules, the reasons and the limits.
- [Local platform](docs/local-platform.md): run everything on a local cluster.
- [Managed Kubernetes](docs/managed-kubernetes.md): deploy to a shared cluster.
- [Release flow](docs/release-flow.md): from a source commit to a deployment, and rollback.
- [Deployment flow](docs/deployment-flow.md) and [platform map](docs/platform-map.md): how the three repositories fit together.
- [Secrets](docs/secrets.md), [image tags](docs/image-tags.md), [telemetry](docs/telemetry.md), [managed Postgres](docs/managed-postgres.md).
- [Roadmap](docs/roadmap.md): what is done and what is not.

## License

[MIT](LICENSE)
