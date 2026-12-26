# Security

This page lists the security rules of the chart, the reason for each rule, and the
limits that remain.

The service image has demo defaults built in, so that it starts on a laptop with no
setup. Two of them matter here: a default database URL and a default token signing
secret, `local-demo-secret`. That value is public. The main job of the chart is to make
sure that a shared environment never runs on those defaults by accident.

## Rules that the chart enforces

The chart checks the values before it renders anything. A refused setting stops
`helm install`, `helm upgrade` and `helm template` with a message that says what to
change. The checks are in `charts/llm-evaluation-service/templates/_validate.tpl`.

The rules below apply when `config.environment` is not `local`.

| Setting | Refused | Reason |
| --- | --- | --- |
| `config.authEnabled` | `false` | Without auth the API trusts the tenant id in the request. |
| `image.tag`, `console.image.tag` | `latest` | A moving tag makes a rollout impossible to repeat or to roll back. Use a commit tag or set `image.digest`. |
| `postgresDemo.enabled` | `true` | The demo database has no stored data and its password is in the values. |
| `secrets.authDemoSecret` | Fewer than 32 characters, when the chart creates the Secret | Tokens are signed with this value. |

These rules apply in every environment.

| Setting | Refused | Reason |
| --- | --- | --- |
| `secrets.create` with `secrets.existingSecretName` | Both set | The chart must not overwrite a Secret that it does not own. |
| `migrations.useHelmHooks` with `secrets.create` | Both `true` | The pre-install hook runs before Helm creates the Secret, so the migration cannot read the database URL. |
| Any value | Unknown key or wrong type | `values.schema.json` refuses it, so a typing error cannot turn a safety setting off silently. |

## Secrets

Each pod reads its secret values one key at a time, with a `secretKeyRef`.

| Key | Used by | When |
| --- | --- | --- |
| `APP_DATABASE_URL` | API, worker, migration Job | Always |
| `APP_AUTH_DEMO_SECRET` | API, worker | When `config.authEnabled=true` |
| `POSTGRES_PASSWORD` | Demo Postgres | Only in a local environment |

If a key is missing, Kubernetes does not start the container
(`CreateContainerConfigError`). This is on purpose.

Example of the failure that this prevents: the platform Secret holds only
`APP_DATABASE_URL`, and auth is on. If the pod started, the service would sign and check
tokens with the public value `local-demo-secret`, and anyone could make a valid token
for any tenant. With the explicit key the pod does not start, and the error names the
missing key.

The pods do not load the whole Secret into their environment. Extra settings go in
`extraEnv`, one named key at a time.

## Containers

Every container in the release, including the demo Postgres, has these settings:

- `runAsNonRoot: true` with a fixed user id.
- `readOnlyRootFilesystem: true`. A small in-memory `/tmp` is the only writable path.
  The demo Postgres also has in-memory data and socket directories.
- `allowPrivilegeEscalation: false` and all Linux capabilities dropped.
- `seccompProfile: RuntimeDefault`.
- CPU and memory requests and limits.
- No Kubernetes API token (`automountServiceAccountToken: false`). The workloads do not
  call the Kubernetes API.

These settings meet the Kubernetes "restricted" Pod Security Standard.

## Network

With `networkPolicy.enabled=true` (the default), all pods of the release refuse incoming
traffic. The chart then opens these paths only.

| From | To | Port |
| --- | --- | --- |
| Console pods | API pods | API port |
| Peers in `networkPolicy.apiIngressFrom` | API pods | API port |
| Peers in `networkPolicy.consoleIngressFrom` | Console pods | Console port |
| API, worker and migration pods | Demo Postgres | Postgres port |

Outgoing traffic:

- The console may only do name lookups and call the API pods.
- The demo Postgres has no outgoing traffic.
- The API, the worker and the migration Job have open outgoing traffic. The chart cannot
  know the address of a managed database, a collector or a model provider.

To let an ingress controller or Prometheus reach the API, list it:

```yaml
networkPolicy:
  apiIngressFrom:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: ingress-nginx
```

`kubectl port-forward` and kubelet health probes still work with these rules.

NetworkPolicy only works when the network plugin of the cluster enforces it. Run
`scripts/smoke-test.sh` on the cluster to check: the test fails if a pod outside the
release can reach the API or the database.

## How the rules are tested

- `scripts/test-chart.sh` checks each rule with one case that must pass and one case
  that must be refused.
- `scripts/smoke-test.sh` installs the chart on a real cluster and checks the result:
  the token check, the container user and filesystem, the network paths and an upgrade.
- CI runs both, and also `kubeconform` and `kube-linter`.

## Limits

This chart is a reference deployment, not a finished production platform.

- **Demo auth.** The service checks tokens that are signed with one shared secret
  (HMAC). Production needs an identity provider with OIDC and JWKS, or platform
  identity. That is a change in the service, not in the chart.
- **The console has no login.** An operator pastes a bearer token into it. Protect the
  console with ingress auth or keep it internal, and list who may reach it in
  `networkPolicy.consoleIngressFrom`.
- **TLS** ends at the ingress controller. Traffic inside the cluster is plain HTTP.
- **Secret values in Helm values** (`secrets.create=true`) are stored in the Helm
  release record in the cluster. Use `secrets.existingSecretName` with a Secret from the
  platform or a secret operator for a shared environment.
- **Images are not signed or scanned here.** The service repository audits its Python
  dependencies. Image scanning and signature checks are on the roadmap.
- **The demo Postgres image** is referenced by tag, and its data is lost when the pod
  restarts.

## Report a problem

Open an issue in this repository. For a problem that should not be public, use the
"Report a vulnerability" button on the Security tab of the repository.
