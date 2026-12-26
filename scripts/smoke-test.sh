#!/usr/bin/env bash
# Live test: install the chart with values-local.yaml into the current kubectl
# cluster and check that it works and that its security rules hold.
#
#   ./scripts/smoke-test.sh [namespace]
#
# Environment:
#   KEEP=1                    keep the namespace at the end
#   CHECK_NETWORK_POLICY=0    skip the network checks (for a cluster whose
#                             network plugin does not enforce NetworkPolicy)
#   HELM_EXTRA_ARGS="..."     extra arguments for helm, for example image tags
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1

NAMESPACE=${1:-llm-evaluation-smoke}
RELEASE=llm-evaluation-service
CHART=charts/llm-evaluation-service
API_PORT=${API_PORT:-18000}
PROBE_IMAGE=busybox:1.37
# The public demo values from values-local.yaml.
DEMO_SECRET=local-demo-secret

step() { printf '\n== %s\n' "$*"; }
fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

kc() { kubectl -n "$NAMESPACE" "$@"; }

port_forward_pid=""
cleanup() {
  [ -n "$port_forward_pid" ] && kill "$port_forward_pid" 2>/dev/null
  if [ "${KEEP:-0}" != "1" ]; then
    helm uninstall "$RELEASE" --namespace "$NAMESPACE" >/dev/null 2>&1 || true
    kubectl delete namespace "$NAMESPACE" --wait=false >/dev/null 2>&1 || true
  fi
}
on_error() {
  echo
  echo "---- cluster state at failure ----"
  kc get pods,jobs,networkpolicy -o wide || true
  kc get events --sort-by=.lastTimestamp | tail -n 25 || true
  kc logs -l app.kubernetes.io/component=migrations --tail=30 || true
}
trap on_error ERR
trap cleanup EXIT

install() {
  # HELM_EXTRA_ARGS is split into words on purpose.
  # shellcheck disable=SC2086
  helm upgrade --install "$RELEASE" "$CHART" \
    --namespace "$NAMESPACE" --create-namespace \
    -f "$CHART/values-local.yaml" ${HELM_EXTRA_ARGS:-} "$@"
}

wait_ready() {
  kc wait --for=condition=complete job \
    -l app.kubernetes.io/component=migrations --timeout=300s
  for name in "$RELEASE" "$RELEASE-worker" "$RELEASE-console" "$RELEASE-postgres"; do
    kc rollout status "deployment/$name" --timeout=300s
  done
}

base64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }

# make_token <signing secret>: a one-hour demo token for tenant "smoke-tenant".
make_token() {
  local header payload signature now
  now=$(date +%s)
  header=$(printf '{"alg":"HS256","typ":"JWT"}' | base64url)
  payload=$(printf '{"iss":"llm-evaluation-service","aud":"llm-evaluation-service","sub":"smoke","tenant_id":"smoke-tenant","scopes":[],"iat":%d,"exp":%d}' \
    "$now" "$((now + 3600))" | base64url)
  signature=$(printf '%s.%s' "$header" "$payload" |
    openssl dgst -sha256 -hmac "$1" -binary | base64url)
  printf '%s.%s.%s' "$header" "$payload" "$signature"
}

# status <curl args...>: only the HTTP status code.
status() { curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$@"; }

expect_status() {
  local want=$1 name=$2 got
  shift 2
  got=$(status "$@") || true
  [ "$got" = "$want" ] || fail "$name: HTTP $got, expected $want"
  echo "ok    $name: HTTP $got"
}

probe_number=0
# probe <pod labels> <shell command>: run the command in a new pod with these
# labels. True if the command passes.
probe() {
  probe_number=$((probe_number + 1))
  kc run "probe-$probe_number" --rm -i --quiet --restart=Never \
    --image="$PROBE_IMAGE" --labels="$1" -- sh -c "$2" >/dev/null 2>&1
}

# A network plugin needs a moment to apply the rules to a new pod. So the
# allowed path may retry, and the blocked path waits before its one attempt.
can_connect() {
  probe "$1" "for i in 1 2 3 4 5 6 7 8 9 10; do nc -z -w 3 $2 $3 && exit 0; sleep 2; done; exit 1"
}
is_blocked() {
  ! probe "$1" "sleep 6; nc -z -w 5 $2 $3"
}

step "Install"
install
wait_ready

step "API health and auth"
kc port-forward "service/$RELEASE" "$API_PORT:80" >/dev/null 2>&1 &
port_forward_pid=$!
for _ in $(seq 1 30); do
  [ "$(status "http://127.0.0.1:$API_PORT/health/live" || true)" = "200" ] && break
  sleep 1
done
api="http://127.0.0.1:$API_PORT"
expect_status 200 "readiness" "$api/health/ready"
expect_status 401 "no token is refused" "$api/v1/evaluations"
expect_status 401 "token signed with a wrong secret is refused" \
  -H "Authorization: Bearer $(make_token wrong-secret)" "$api/v1/evaluations"
expect_status 200 "token signed with the release secret is accepted" \
  -H "Authorization: Bearer $(make_token "$DEMO_SECRET")" "$api/v1/evaluations"

step "Containers"
for component in service worker console postgres; do
  pod=$(kc get pod -l "app.kubernetes.io/component=$component" \
    --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}')
  uid=$(kc exec "$pod" -- id -u)
  [ "$uid" != "0" ] || fail "$component runs as root"
  if kc exec "$pod" -- sh -c 'touch /root-fs-write-test' >/dev/null 2>&1; then
    fail "$component can write to its root filesystem"
  fi
  if kc exec "$pod" -- test -e /var/run/secrets/kubernetes.io/serviceaccount/token 2>/dev/null; then
    fail "$component has a Kubernetes API token"
  fi
  echo "ok    $component: uid $uid, read-only root filesystem, no API token"
done

if [ "${CHECK_NETWORK_POLICY:-1}" = "1" ]; then
  step "Network policy"
  release_labels="app.kubernetes.io/name=$RELEASE,app.kubernetes.io/instance=$RELEASE"
  console_labels="$release_labels,app.kubernetes.io/component=console"
  # Allowed path first. If this fails, the "blocked" results below prove nothing.
  can_connect "$console_labels" "$RELEASE" 80 ||
    fail "a console pod cannot reach the API"
  echo "ok    console pod reaches the API"
  is_blocked "probe=outsider" "$RELEASE" 80 ||
    fail "a pod outside the release reached the API. Does this cluster enforce NetworkPolicy?"
  echo "ok    outside pod is blocked from the API"
  is_blocked "probe=outsider" "$RELEASE-postgres" 5432 ||
    fail "a pod outside the release reached Postgres"
  echo "ok    outside pod is blocked from Postgres"
  is_blocked "$console_labels" "$RELEASE-postgres" 5432 ||
    fail "a console pod reached Postgres"
  echo "ok    console pod is blocked from Postgres"
fi

step "Upgrade the same release"
# A changed setting must roll the pods and must run a new migration Job. The
# old chart failed here, because a Job cannot be changed in place.
install --set config.logLevel=DEBUG
wait_ready
level=$(kc exec "deployment/$RELEASE" -- printenv APP_LOG_LEVEL)
[ "$level" = "DEBUG" ] || fail "the API pod did not get the changed setting (APP_LOG_LEVEL=$level)"
echo "ok    upgrade passed and the pods run the changed setting"

step "Result"
echo "Smoke test passed."
