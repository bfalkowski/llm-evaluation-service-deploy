#!/usr/bin/env bash
# Offline tests for the Helm chart. Needs only helm.
#
# Each safety rule has two cases: one that the chart must accept and one that
# it must refuse. A rule with only a "refuse" case can pass for the wrong
# reason, for example because every render fails.
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1
CHART=charts/llm-evaluation-service
DIGEST=sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
LONG_SECRET=0123456789abcdef0123456789abcdef

passed=0
failed=0

render() {
  helm template llm-evaluation-service "$CHART" "$@" 2>&1
}

ok() {
  passed=$((passed + 1))
  echo "ok    $1"
}

not_ok() {
  failed=$((failed + 1))
  echo "FAIL  $1"
  if [ -n "${2:-}" ]; then
    echo "$2" | tail -n 5 | sed 's/^/      /'
  fi
}

# accepts <name> <helm args...>: the render must succeed.
accepts() {
  local name=$1 out
  shift
  if out=$(render "$@"); then ok "accepts: $name"; else not_ok "accepts: $name" "$out"; fi
}

# refuses <name> <text> <helm args...>: the render must fail with this text.
refuses() {
  local name=$1 text=$2 out
  shift 2
  if out=$(render "$@"); then
    not_ok "refuses: $name (the render passed)"
  elif grep -qF -- "$text" <<<"$out"; then
    ok "refuses: $name"
  else
    not_ok "refuses: $name (failed, but not with '$text')" "$out"
  fi
}

# has <name> <text> <helm args...>: the rendered output must contain the text.
has() {
  local name=$1 text=$2 out
  shift 2
  out=$(render "$@") || {
    not_ok "has: $name (render failed)" "$out"
    return
  }
  if grep -qF -- "$text" <<<"$out"; then ok "has: $name"; else not_ok "has: $name"; fi
}

# has_not <name> <text> <helm args...>: the output must not contain the text.
has_not() {
  local name=$1 text=$2 out
  shift 2
  out=$(render "$@") || {
    not_ok "has not: $name (render failed)" "$out"
    return
  }
  if grep -qF -- "$text" <<<"$out"; then not_ok "has not: $name"; else ok "has not: $name"; fi
}

local_values=(-f "$CHART/values-local.yaml")
dev_values=(-f "$CHART/values-dev.yaml")
prod_values=(-f "$CHART/values-prod-example.yaml")
all_values=(values-local.yaml values-dev.yaml values-prod-example.yaml)

echo "== lint"
if out=$(helm lint "$CHART" 2>&1); then ok "lint values.yaml"; else not_ok "lint values.yaml" "$out"; fi
for values in "${all_values[@]}"; do
  if out=$(helm lint "$CHART" -f "$CHART/$values" 2>&1); then
    ok "lint $values"
  else
    not_ok "lint $values" "$out"
  fi
done

echo "== every provided values file renders"
accepts "default values"
accepts "values-local.yaml" "${local_values[@]}"
accepts "values-dev.yaml" "${dev_values[@]}"
accepts "values-prod-example.yaml" "${prod_values[@]}"

echo "== image tags"
refuses "latest service tag outside local" "image.tag=latest is only allowed" \
  "${dev_values[@]}" --set image.tag=latest
refuses "latest console tag outside local" "console.image.tag=latest is only allowed" \
  "${dev_values[@]}" --set console.image.tag=latest
accepts "latest tag in local" "${local_values[@]}" --set image.tag=latest
accepts "digest in place of a tag outside local" \
  "${dev_values[@]}" --set image.tag=latest --set image.digest=$DIGEST
has "digest is used in the image reference" \
  "ghcr.io/bfalkowski/llm-evaluation-service-starter@$DIGEST" \
  "${dev_values[@]}" --set image.digest=$DIGEST
refuses "digest that is not a sha256 digest" "digest" \
  "${dev_values[@]}" --set image.digest=not-a-digest

echo "== auth"
refuses "auth off outside local" "config.authEnabled=false is only allowed" \
  "${dev_values[@]}" --set config.authEnabled=false
accepts "auth off in local" "${local_values[@]}" --set config.authEnabled=false
has "auth on: signing secret comes from an explicit Secret key" \
  "key: APP_AUTH_DEMO_SECRET" "${dev_values[@]}" --show-only templates/deployment.yaml
has "auth on: worker gets the same explicit Secret key" \
  "key: APP_AUTH_DEMO_SECRET" "${dev_values[@]}" --show-only templates/worker-deployment.yaml
has_not "auth off: signing secret is not referenced" \
  "APP_AUTH_DEMO_SECRET" "${local_values[@]}" --set config.authEnabled=false
has "database URL comes from an explicit Secret key" \
  "key: APP_DATABASE_URL" "${dev_values[@]}" --show-only templates/deployment.yaml
has_not "no pod loads a whole Secret into its environment" "secretRef" "${local_values[@]}"

echo "== secrets"
refuses "chart-made Secret with a short signing secret outside local" \
  "secrets.authDemoSecret must have 32 characters" \
  "${dev_values[@]}" --set secrets.existingSecretName= --set secrets.create=true \
  --set secrets.databaseUrl=x --set secrets.authDemoSecret=local-demo-secret \
  --set migrations.useHelmHooks=false
accepts "chart-made Secret with a long signing secret outside local" \
  "${dev_values[@]}" --set secrets.existingSecretName= --set secrets.create=true \
  --set secrets.databaseUrl=x --set secrets.authDemoSecret=$LONG_SECRET \
  --set migrations.useHelmHooks=false
refuses "create a Secret and also name an existing one" "Use one" \
  "${local_values[@]}" --set secrets.existingSecretName=someone-elses-secret
has_not "existing Secret: the chart renders no Secret" "kind: Secret" "${dev_values[@]}"
has "local: the chart renders the demo Secret" "kind: Secret" "${local_values[@]}"

echo "== demo Postgres"
refuses "demo Postgres outside local" "postgresDemo.enabled=true is only allowed" \
  "${dev_values[@]}" --set postgresDemo.enabled=true
accepts "demo Postgres in local" "${local_values[@]}"
has "demo Postgres does not run as root" "runAsUser: 70" \
  "${local_values[@]}" --show-only templates/postgres-demo.yaml

echo "== migrations"
refuses "pre-install hook with a chart-made Secret" "runs before Helm creates the Secret" \
  "${local_values[@]}" --set migrations.useHelmHooks=true
accepts "pre-install hook with an existing Secret" "${dev_values[@]}"
has_not "hook Job does not need the ConfigMap" "configMapRef" \
  "${dev_values[@]}" --show-only templates/migration-job.yaml
has_not "hook Job does not need the chart ServiceAccount" "serviceAccountName" \
  "${dev_values[@]}" --show-only templates/migration-job.yaml
has_not "hook Job has no revision in its name" "name: llm-evaluation-service-migrations-" \
  "${dev_values[@]}" --show-only templates/migration-job.yaml
has "plain Job has the release revision in its name" \
  "name: llm-evaluation-service-migrations-1" \
  "${local_values[@]}" --show-only templates/migration-job.yaml

echo "== network policy"
has "all pods of the release are closed by default" \
  "name: llm-evaluation-service-default-deny" "${local_values[@]}"
has_not "network policy can be turned off" "kind: NetworkPolicy" \
  "${local_values[@]}" --set networkPolicy.enabled=false
has "prod example lets the ingress controller in" \
  "kubernetes.io/metadata.name: ingress-nginx" \
  "${prod_values[@]}" --show-only templates/networkpolicy.yaml
has_not "API with no console and no listed peer has no ingress rule" "ingress:" \
  --show-only templates/networkpolicy.yaml
# An ingress rule that starts with "- ports:" has no "from" list, and that
# means every pod in the cluster may connect.
for values in "${all_values[@]}"; do
  out=$(render -f "$CHART/$values" --show-only templates/networkpolicy.yaml)
  after_ingress=$(grep -A1 -E '^  ingress:$' <<<"$out")
  if grep -qE '^    - ports:' <<<"$after_ingress"; then
    not_ok "$values: an ingress rule allows every source"
  else
    ok "$values: every ingress rule names its sources"
  fi
done

echo "== container hardening"
for values in "${all_values[@]}"; do
  out=$(render -f "$CHART/$values")
  containers=$(grep -cE '^ +image: ' <<<"$out")
  read_only=$(grep -cE '^ +readOnlyRootFilesystem: true$' <<<"$out")
  no_escalation=$(grep -cE '^ +allowPrivilegeEscalation: false$' <<<"$out")
  non_root=$(grep -cE '^ +runAsNonRoot: true$' <<<"$out")
  if [ "$containers" -gt 0 ] && [ "$containers" = "$read_only" ] &&
    [ "$containers" = "$no_escalation" ] && [ "$containers" = "$non_root" ]; then
    ok "$values: all $containers containers are non-root, read-only, no escalation"
  else
    not_ok "$values: $containers containers, $read_only read-only, $no_escalation no-escalation, $non_root non-root"
  fi
done
has_not "no pod mounts a Kubernetes API token" "automountServiceAccountToken: true" \
  "${local_values[@]}"

echo "== values schema"
refuses "unknown top-level key" "imagee" "${local_values[@]}" --set imagee.tag=x
refuses "unknown nested key" "tagg" "${local_values[@]}" --set image.tagg=x
refuses "wrong type" "replicaCount" "${local_values[@]}" --set replicaCount=two

echo
echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
