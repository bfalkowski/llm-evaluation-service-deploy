# Secrets

Do not commit real secrets.

The pods read these keys from one Kubernetes Secret:

| Key | Needed |
| --- | --- |
| `APP_DATABASE_URL` | Always |
| `APP_AUTH_DEMO_SECRET` | When `config.authEnabled=true`, which is the default |
| `POSTGRES_PASSWORD` | Only for the local demo Postgres |

Each key is read by name. If a needed key is missing, the pod does not start. This stops
the service from using its built-in demo values, which are public. See `docs/security.md`.

Make the signing secret long and random, for example:

```bash
openssl rand -hex 32
```

Managed environments should provide secrets through the platform, deployment pipeline,
or a dedicated secret operator.

`APP_AUTH_DEMO_SECRET` supports the service's local/demo HMAC JWT validator. Production
deployments should replace that demo auth path with OIDC/JWKS or platform-managed
identity integration and should not store identity-provider secrets in values files.
