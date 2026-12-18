#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT

export CALLS="$scratch/calls"
export PATH="$scratch:$PATH"
export K0S_STATE_DIR="$scratch/state"
export K0S_BIN="$K0S_STATE_DIR/bin/k0s"
export K0S_KUBECONFIG="$K0S_STATE_DIR/admin.conf"
export K0S_INSTALLED_CONFIG="$scratch/etc/k0s/k0s.yaml"
export K0S_DATA_DIR="$scratch/k0s-data"
export K0S_IMAGE_ENGINE=podman
export K0S_IMAGE_TAR="$K0S_STATE_DIR/images/joke-app.tar"
: >"$CALLS"
mkdir -p "$(dirname -- "$K0S_BIN")"
cases=0

cat >"$scratch/kubectl" <<'SH'
#!/usr/bin/env bash
printf 'kubectl %s\n' "$*" >>"$CALLS"
joined=$*
if [[ $joined == *cluster-info* ]]; then
    [[ ${STUB_CLUSTER_DOWN:-} != yes ]]
    exit
fi
if [[ $joined == *'wait --for=condition=Ready nodes --all'* ||
      $joined == *'wait --for=condition=Ready pods --all'* ]]; then
    exit 0
fi
if [[ $joined == *'get namespace '* && $joined == *jsonpath=*managed* ]]; then
    ns=${joined#*get namespace }
    ns=${ns%% *}
    if [[ -n ${STUB_NAMESPACE_OWNER:-} ]]; then
        printf '%s' "$STUB_NAMESPACE_OWNER"
    else
        printf '%s' "${ns#em-}"
    fi
    exit 0
fi
if [[ $joined == *'get namespace '* ]]; then
    [[ ${STUB_NAMESPACE_PRESENT:-} == yes ]]
    exit
fi
if [[ $joined == *'get deployment joke-app'* && $joined == *'.spec.replicas'* ]]; then
    printf '2'
    exit
fi
if [[ $joined == *'get deployment joke-app'* && $joined == *'.status.readyReplicas'* ]]; then
    printf '%s' "${STUB_READY_REPLICAS:-2}"
    exit
fi
if [[ $joined == *'get pods'* && $joined == *'.status.conditions'* ]]; then
    printf 'True\nTrue\n'
    exit
fi
if [[ $joined == *'get endpoints joke-app'* ]]; then
    printf '10.0.0.1 10.0.0.2'
    exit
fi
if [[ $joined == *'exec deployment/joke-app'* ]]; then
    if [[ $joined == */health/hostname* ]]; then
        printf '(Served by: %s)' "${STUB_DNS_POD:-joke-app-abc12-def34}"
    else
        printf 'Ok'
    fi
    exit
fi
if [[ $joined == *'get pods'* && $joined == *'-o name'* ]]; then
    printf 'pod/joke-app-abc12-def34\npod/joke-app-efgh1-23456\n'
fi
exit 0
SH

cat >"$scratch/sudo" <<'SH'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$CALLS"
cmd=${1:-}
shift || true
case "$cmd" in
    test|cat|cmp|install) exec "$cmd" "$@" ;;
    "$K0S_BIN") exec "$cmd" "$@" ;;
    *) exit 1 ;;
esac
SH

cat >"$scratch/podman" <<'SH'
#!/usr/bin/env bash
printf 'podman %s\n' "$*" >>"$CALLS"
case "${1:-}" in
    --version) printf 'podman version test\n' ;;
    image) [[ ${STUB_IMAGE_PRESENT:-} == yes ]] ;;
    build) exit 0 ;;
    save)
        while (($#)); do
            if [[ $1 == -o ]]; then
                shift
                : >"$1"
                exit 0
            fi
            shift
        done
        exit 1
        ;;
    *) exit 1 ;;
esac
SH

cat >"$K0S_BIN" <<'SH'
#!/usr/bin/env bash
printf 'k0s %s\n' "$*" >>"$CALLS"
if [[ ${1:-} == ctr && ${2:-} == images ]]; then
    case "${3:-}" in
        import) exit 0 ;;
        ls) printf '%s\n' "${STUB_IMAGES:-}" ;;
    esac
fi
exit 0
SH
chmod +x "$scratch/kubectl" "$scratch/sudo" "$scratch/podman" "$K0S_BIN"

reset_state() {
    : >"$CALLS"
    rm -f "$K0S_KUBECONFIG" "$K0S_IMAGE_TAR"
    unset STUB_CLUSTER_DOWN STUB_NAMESPACE_PRESENT STUB_NAMESPACE_OWNER \
        STUB_IMAGE_PRESENT STUB_IMAGES STUB_READY_REPLICAS STUB_DNS_POD
}

fake_kubeconfig() {
    mkdir -p "$(dirname -- "$K0S_KUBECONFIG")"
    printf 'apiVersion: v1\nkind: Config\n' >"$K0S_KUBECONFIG"
}

assert_calls() {
    if ! diff -u <(cat) "$CALLS"; then
        echo 'Logged tool calls differ from expected calls' >&2
        exit 1
    fi
}

assert_output() {
    local expected
    if (($#)); then
        expected=$1
    else
        expected=$(cat)
    fi
    if [[ $(<"$scratch/output") != "$expected" ]]; then
        printf 'Unexpected output. Expected:\n%s\nObserved:\n' "$expected" >&2
        cat "$scratch/output" >&2
        exit 1
    fi
}

expect_failure() {
    local message=$1
    shift
    if bash "$repo/scripts/k0s-envs.sh" "$@" >"$scratch/output" 2>&1; then
        echo "Expected '$*' to fail" >&2
        exit 1
    fi
    grep -Fq -- "$message" "$scratch/output" || {
        echo "Missing message '$message' in output of '$*'" >&2
        cat "$scratch/output" >&2
        exit 1
    }
}

# Static manifest contract: values come from the same project env loader used by the workflow.
expected_image=$(bash -c 'source scripts/env-load.sh; printf "%s:%s\n" "$BACKEND_IMAGE" "$BACKEND_VERSION"')
python3 - "$repo" "$expected_image" <<'PY'
import pathlib
import sys
import yaml

repo = pathlib.Path(sys.argv[1])
expected_image = sys.argv[2]
base = list(yaml.safe_load_all((repo / "k0s/base/backend.yaml").read_text()))
deployment = next(item for item in base if item["kind"] == "Deployment")
service = next(item for item in base if item["kind"] == "Service")
assert deployment["spec"]["replicas"] == 2
container = deployment["spec"]["template"]["spec"]["containers"][0]
assert container["image"] == expected_image
assert service["spec"]["ports"][0]["targetPort"] == 8080

environments = {"dev", "test", "qa", "prod"}
overlays_dir = repo / "k0s/overlays"
assert {path.name for path in overlays_dir.iterdir() if path.is_dir()} == environments
for environment in sorted(environments):
    overlay = yaml.safe_load((overlays_dir / environment / "kustomization.yaml").read_text())
    assert overlay["namespace"] == f"em-{environment}"
    assert {item["name"]: item["count"] for item in overlay["replicas"]} == {"joke-app": 2}
    assert "../../base" in overlay["resources"]

cluster = yaml.safe_load((repo / "k0s/k0s.yaml").read_text())
assert cluster["apiVersion"] == "k0s.k0sproject.io/v1beta1"
assert cluster["kind"] == "ClusterConfig"
assert cluster["spec"]["telemetry"]["enabled"] is False
assert cluster["spec"]["storage"]["type"] == "etcd"
assert cluster["spec"]["api"]["port"] == 6443
PY
cases=$((cases + 1))

# 1. Unknown action prints the complete usage and makes no tool calls.
reset_state
if bash "$repo/scripts/k0s-envs.sh" unexpected >"$scratch/output" 2>&1; then
    echo 'Expected an unknown action to fail' >&2
    exit 1
fi
assert_output $'Usage: bash scripts/k0s-envs.sh {build|deploy|check|request|teardown}\n\n  build     Build the app image if needed and import it into the k0s containerd.\n  deploy    Create or reuse the environment namespaces and roll out two pods in each.\n  check     Verify two Ready pods per environment and answer each Service over cluster DNS.\n  request <env> <path>  Fetch one path from an environment Service over cluster DNS.\n  teardown  Delete only the namespaces this workflow labelled as managed.\n\nEnvironments are read from K0S_ENVIRONMENTS (default: dev test qa prod).'
test ! -s "$CALLS"
cases=$((cases + 1))

# 2. Build an absent image, save it, import it, and confirm it is visible in containerd.
reset_state
fake_kubeconfig
export STUB_IMAGES=localhost/joke-app:0.1.2
bash "$repo/scripts/k0s-envs.sh" build >"$scratch/output" 2>&1
assert_output $'Building localhost/joke-app:0.1.2 with podman\nImage imported into the k0s containerd: localhost/joke-app:0.1.2'
assert_calls <<EOF
kubectl --kubeconfig $K0S_KUBECONFIG cluster-info
podman image inspect localhost/joke-app:0.1.2
podman build -t localhost/joke-app:0.1.2 $repo/backend/src/backend
podman save --format docker-archive -o $K0S_IMAGE_TAR localhost/joke-app:0.1.2
sudo $K0S_BIN ctr images import $K0S_IMAGE_TAR
k0s ctr images import $K0S_IMAGE_TAR
sudo $K0S_BIN ctr images ls -q
k0s ctr images ls -q
EOF
cases=$((cases + 1))

# 3. Build fails if the imported image is not visible in k0s containerd.
reset_state
fake_kubeconfig
export STUB_IMAGES=
expect_failure 'is not in the k0s containerd' build
assert_output $'Building localhost/joke-app:0.1.2 with podman\nImage localhost/joke-app:0.1.2 is not in the k0s containerd after the import.'
assert_calls <<EOF
kubectl --kubeconfig $K0S_KUBECONFIG cluster-info
podman image inspect localhost/joke-app:0.1.2
podman build -t localhost/joke-app:0.1.2 $repo/backend/src/backend
podman save --format docker-archive -o $K0S_IMAGE_TAR localhost/joke-app:0.1.2
sudo $K0S_BIN ctr images import $K0S_IMAGE_TAR
k0s ctr images import $K0S_IMAGE_TAR
sudo $K0S_BIN ctr images ls -q
k0s ctr images ls -q
EOF
cases=$((cases + 1))

# 4. An existing image skips build but is still saved and imported.
reset_state
fake_kubeconfig
export STUB_IMAGE_PRESENT=yes STUB_IMAGES=localhost/joke-app:0.1.2
bash "$repo/scripts/k0s-envs.sh" build >"$scratch/output" 2>&1
assert_output $'Image localhost/joke-app:0.1.2 already exists in podman\nImage imported into the k0s containerd: localhost/joke-app:0.1.2'
assert_calls <<EOF
kubectl --kubeconfig $K0S_KUBECONFIG cluster-info
podman image inspect localhost/joke-app:0.1.2
podman save --format docker-archive -o $K0S_IMAGE_TAR localhost/joke-app:0.1.2
sudo $K0S_BIN ctr images import $K0S_IMAGE_TAR
k0s ctr images import $K0S_IMAGE_TAR
sudo $K0S_BIN ctr images ls -q
k0s ctr images ls -q
EOF
cases=$((cases + 1))

# 5. Deploy creates/labels each missing namespace, applies each overlay, and rolls it out.
reset_state
fake_kubeconfig
bash "$repo/scripts/k0s-envs.sh" deploy >"$scratch/output" 2>&1
assert_output $'Rolled out em-dev\nRolled out em-test\nRolled out em-qa\nRolled out em-prod\nDeployed dev, test, qa, prod with 2 pods each.'
assert_calls <<EOF
kubectl --kubeconfig $K0S_KUBECONFIG cluster-info
kubectl --kubeconfig $K0S_KUBECONFIG wait --for=condition=Ready nodes --all --timeout=180s
kubectl --kubeconfig $K0S_KUBECONFIG -n kube-system wait --for=condition=Ready pods --all --timeout=180s
kubectl --kubeconfig $K0S_KUBECONFIG get namespace em-dev
kubectl --kubeconfig $K0S_KUBECONFIG create namespace em-dev
kubectl --kubeconfig $K0S_KUBECONFIG label namespace em-dev k0s.kubernetes-lab.io/managed=dev
kubectl --kubeconfig $K0S_KUBECONFIG apply -k $repo/k0s/overlays/dev
kubectl --kubeconfig $K0S_KUBECONFIG -n em-dev rollout status deployment/joke-app --timeout=180s
kubectl --kubeconfig $K0S_KUBECONFIG get namespace em-test
kubectl --kubeconfig $K0S_KUBECONFIG create namespace em-test
kubectl --kubeconfig $K0S_KUBECONFIG label namespace em-test k0s.kubernetes-lab.io/managed=test
kubectl --kubeconfig $K0S_KUBECONFIG apply -k $repo/k0s/overlays/test
kubectl --kubeconfig $K0S_KUBECONFIG -n em-test rollout status deployment/joke-app --timeout=180s
kubectl --kubeconfig $K0S_KUBECONFIG get namespace em-qa
kubectl --kubeconfig $K0S_KUBECONFIG create namespace em-qa
kubectl --kubeconfig $K0S_KUBECONFIG label namespace em-qa k0s.kubernetes-lab.io/managed=qa
kubectl --kubeconfig $K0S_KUBECONFIG apply -k $repo/k0s/overlays/qa
kubectl --kubeconfig $K0S_KUBECONFIG -n em-qa rollout status deployment/joke-app --timeout=180s
kubectl --kubeconfig $K0S_KUBECONFIG get namespace em-prod
kubectl --kubeconfig $K0S_KUBECONFIG create namespace em-prod
kubectl --kubeconfig $K0S_KUBECONFIG label namespace em-prod k0s.kubernetes-lab.io/managed=prod
kubectl --kubeconfig $K0S_KUBECONFIG apply -k $repo/k0s/overlays/prod
kubectl --kubeconfig $K0S_KUBECONFIG -n em-prod rollout status deployment/joke-app --timeout=180s
EOF
cases=$((cases + 1))

# 6. Deploy refuses an existing namespace owned by someone else before applying.
reset_state
fake_kubeconfig
export STUB_NAMESPACE_PRESENT=yes STUB_NAMESPACE_OWNER=someone-else
expect_failure 'is not managed by the k0s workflow' deploy
assert_output 'Namespace em-dev exists but is not managed by the k0s workflow; refusing to modify it.'
if grep -Fq ' apply -k ' "$CALLS"; then
    echo 'Unexpected apply against an unmanaged namespace' >&2
    exit 1
fi
assert_calls <<EOF
kubectl --kubeconfig $K0S_KUBECONFIG cluster-info
kubectl --kubeconfig $K0S_KUBECONFIG wait --for=condition=Ready nodes --all --timeout=180s
kubectl --kubeconfig $K0S_KUBECONFIG -n kube-system wait --for=condition=Ready pods --all --timeout=180s
kubectl --kubeconfig $K0S_KUBECONFIG get namespace em-dev
kubectl --kubeconfig $K0S_KUBECONFIG get namespace em-dev -o jsonpath={.metadata.labels.k0s\.kubernetes-lab\.io/managed}
EOF
cases=$((cases + 1))

# 7. Check verifies the full healthy signal set in all four namespaces.
reset_state
fake_kubeconfig
bash "$repo/scripts/k0s-envs.sh" check >"$scratch/output" 2>&1
assert_output <<'EOF'
em-dev check passed: 2/2 pods Ready, 2 endpoints, and cluster DNS answered 'Ok'.
em-test check passed: 2/2 pods Ready, 2 endpoints, and cluster DNS answered 'Ok'.
em-qa check passed: 2/2 pods Ready, 2 endpoints, and cluster DNS answered 'Ok'.
em-prod check passed: 2/2 pods Ready, 2 endpoints, and cluster DNS answered 'Ok'.
Environment check passed: dev, test, qa, prod each run 2 pods.
EOF
# Every invocation is exact; the repeated per-environment sequence is generated here.
{
    printf 'kubectl --kubeconfig %s cluster-info\n' "$K0S_KUBECONFIG"
    printf 'kubectl --kubeconfig %s wait --for=condition=Ready nodes --all --timeout=180s\n' "$K0S_KUBECONFIG"
    printf 'kubectl --kubeconfig %s -n kube-system wait --for=condition=Ready pods --all --timeout=180s\n' "$K0S_KUBECONFIG"
    for env_name in dev test qa prod; do
        ns=em-$env_name
        printf 'kubectl --kubeconfig %s get namespace %s -o jsonpath={.metadata.labels.k0s\\.kubernetes-lab\\.io/managed}\n' "$K0S_KUBECONFIG" "$ns"
        printf 'kubectl --kubeconfig %s -n %s rollout status deployment/joke-app --timeout=180s\n' "$K0S_KUBECONFIG" "$ns"
        printf 'kubectl --kubeconfig %s -n %s get deployment joke-app -o jsonpath={.spec.replicas}\n' "$K0S_KUBECONFIG" "$ns"
        printf 'kubectl --kubeconfig %s -n %s get deployment joke-app -o jsonpath={.status.readyReplicas}\n' "$K0S_KUBECONFIG" "$ns"
        printf 'kubectl --kubeconfig %s -n %s get pods -l app=joke-app -o jsonpath={range .items[*]}{.status.conditions[?(@.type=="Ready")].status}{"\\n"}{end}\n' "$K0S_KUBECONFIG" "$ns"
        printf 'kubectl --kubeconfig %s -n %s get endpoints joke-app -o jsonpath={.subsets[*].addresses[*].ip}\n' "$K0S_KUBECONFIG" "$ns"
        printf 'kubectl --kubeconfig %s -n %s exec deployment/joke-app -- python -c import urllib.request; print(urllib.request.urlopen('\''http://joke-app.%s.svc.cluster.local/health'\'', timeout=5).read().decode().strip())\n' "$K0S_KUBECONFIG" "$ns" "$ns"
        printf 'kubectl --kubeconfig %s -n %s exec deployment/joke-app -- python -c import urllib.request; print(urllib.request.urlopen('\''http://joke-app.%s.svc.cluster.local/health/hostname'\'', timeout=5).read().decode().strip())\n' "$K0S_KUBECONFIG" "$ns" "$ns"
        printf 'kubectl --kubeconfig %s -n %s get pods -l app=joke-app -o name\n' "$K0S_KUBECONFIG" "$ns"
    done
} >"$scratch/expected"
if ! diff -u "$scratch/expected" "$CALLS"; then
    echo 'Logged tool calls differ from expected calls' >&2
    exit 1
fi
cases=$((cases + 1))

# 8. Check reports a ready-replica mismatch and stops before later probes.
reset_state
fake_kubeconfig
export STUB_READY_REPLICAS=1
expect_failure 'reports 1 ready replicas, expected 2' check
assert_output 'em-dev reports 1 ready replicas, expected 2.'
assert_calls <<EOF
kubectl --kubeconfig $K0S_KUBECONFIG cluster-info
kubectl --kubeconfig $K0S_KUBECONFIG wait --for=condition=Ready nodes --all --timeout=180s
kubectl --kubeconfig $K0S_KUBECONFIG -n kube-system wait --for=condition=Ready pods --all --timeout=180s
kubectl --kubeconfig $K0S_KUBECONFIG get namespace em-dev -o jsonpath={.metadata.labels.k0s\\.kubernetes-lab\\.io/managed}
kubectl --kubeconfig $K0S_KUBECONFIG -n em-dev rollout status deployment/joke-app --timeout=180s
kubectl --kubeconfig $K0S_KUBECONFIG -n em-dev get deployment joke-app -o jsonpath={.spec.replicas}
kubectl --kubeconfig $K0S_KUBECONFIG -n em-dev get deployment joke-app -o jsonpath={.status.readyReplicas}
kubectl --kubeconfig $K0S_KUBECONFIG -n em-dev get pods -o wide
EOF
cases=$((cases + 1))

# 9. Check rejects a Service DNS response from outside its namespace.
reset_state
fake_kubeconfig
export STUB_DNS_POD=joke-app-outside-99999
expect_failure 'which is not a pod in that namespace' check
assert_output 'Service DNS in em-dev answered from joke-app-outside-99999, which is not a pod in that namespace.'
if grep -Fq ' -n em-test ' "$CALLS"; then
    echo 'Check should stop after the first namespace failure' >&2
    exit 1
fi
[[ $(grep -c ' exec deployment/joke-app ' "$CALLS") -eq 2 ]]
cases=$((cases + 1))

# 10. Teardown deletes and waits for each namespace after verifying its owner.
reset_state
fake_kubeconfig
export STUB_NAMESPACE_PRESENT=yes
bash "$repo/scripts/k0s-envs.sh" teardown >"$scratch/output" 2>&1
assert_output $'Removed namespace em-dev.\nRemoved namespace em-test.\nRemoved namespace em-qa.\nRemoved namespace em-prod.\nTeardown passed: only the managed environment namespaces were removed.'
{
    printf 'kubectl --kubeconfig %s cluster-info\n' "$K0S_KUBECONFIG"
    for env_name in dev test qa prod; do
        ns=em-$env_name
        printf 'kubectl --kubeconfig %s get namespace %s\n' "$K0S_KUBECONFIG" "$ns"
        printf 'kubectl --kubeconfig %s get namespace %s -o jsonpath={.metadata.labels.k0s\\.kubernetes-lab\\.io/managed}\n' "$K0S_KUBECONFIG" "$ns"
        printf 'kubectl --kubeconfig %s delete namespace %s --wait=false\n' "$K0S_KUBECONFIG" "$ns"
        printf 'kubectl --kubeconfig %s wait --for=delete namespace/%s --timeout=180s\n' "$K0S_KUBECONFIG" "$ns"
    done
} >"$scratch/expected"
if ! diff -u "$scratch/expected" "$CALLS"; then
    echo 'Logged tool calls differ from expected calls' >&2
    exit 1
fi
cases=$((cases + 1))

# 11. Teardown refuses an unmanaged namespace without issuing a delete.
reset_state
fake_kubeconfig
export STUB_NAMESPACE_PRESENT=yes STUB_NAMESPACE_OWNER=someone-else
expect_failure 'refusing to delete it' teardown
assert_output 'Namespace em-dev is not managed by the k0s workflow; refusing to delete it.'
if grep -Fq ' delete namespace ' "$CALLS"; then
    echo 'Unexpected deletion of an unmanaged namespace' >&2
    exit 1
fi
assert_calls <<EOF
kubectl --kubeconfig $K0S_KUBECONFIG cluster-info
kubectl --kubeconfig $K0S_KUBECONFIG get namespace em-dev
kubectl --kubeconfig $K0S_KUBECONFIG get namespace em-dev -o jsonpath={.metadata.labels.k0s\\.kubernetes-lab\\.io/managed}
EOF
cases=$((cases + 1))

# 12. Teardown is a no-op without a kubeconfig or when the API is unreachable.
reset_state
bash "$repo/scripts/k0s-envs.sh" teardown >"$scratch/output" 2>&1
assert_output 'No reachable k0s cluster; no environment namespaces to remove.'
test ! -s "$CALLS"
fake_kubeconfig
: >"$CALLS"
export STUB_CLUSTER_DOWN=yes
bash "$repo/scripts/k0s-envs.sh" teardown >"$scratch/output" 2>&1
assert_output 'No reachable k0s cluster; no environment namespaces to remove.'
assert_calls <<EOF
kubectl --kubeconfig $K0S_KUBECONFIG cluster-info
EOF
cases=$((cases + 1))

# A missing kubectl is reported as such, not as an unreachable API.
if PATH=/usr/bin:/bin bash "$repo/scripts/k0s-envs.sh" request dev /health >"$scratch/missing" 2>&1; then
    echo 'request must fail when kubectl is missing' >&2
    exit 1
fi
grep -Fq 'kubectl is not on PATH' "$scratch/missing"
cases=$((cases + 1))

echo "$cases k0s envs cases passed"
