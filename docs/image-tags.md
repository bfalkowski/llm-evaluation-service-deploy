# Image Tags

Use immutable image tags for managed Kubernetes environments.

The service repository publishes:

```text
ghcr.io/bfalkowski/llm-evaluation-service-starter:latest
ghcr.io/bfalkowski/llm-evaluation-service-starter:<full-commit-sha>
```

The console repository publishes:

```text
ghcr.io/bfalkowski/llm-evaluation-console:latest
ghcr.io/bfalkowski/llm-evaluation-console:sha-<full-commit-sha>
```

The two repositories name their commit tags differently: the console tag has a `sha-`
prefix and the service tag does not.

`latest` is only for local demos. The chart refuses `latest` when `config.environment`
is not `local`, because a moving tag makes a rollout impossible to repeat or to roll
back.

For the strongest pin, use a digest. A digest names exact image content, and a tag can
be moved:

```yaml
image:
  digest: sha256:<64 hex characters>
```

When `image.digest` is set, the chart uses it and ignores `image.tag`.

The source repositories are:

```text
https://github.com/bfalkowski/llm-evaluation-service-base
https://github.com/bfalkowski/llm-evaluation-service-console
```
