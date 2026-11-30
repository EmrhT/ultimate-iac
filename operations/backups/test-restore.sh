#!/usr/bin/env bash
set -Eeuo pipefail

umask 077
export PATH=/usr/local/bin:/usr/bin:/bin
export KUBECONFIG="${RESTORE_KUBECONFIG:-/home/iacuser/.kube/config}"

BACKUP_ROOT="${BACKUP_ROOT:-/home/iacuser/homelab-backups}"
VAULT_BACKUP="${VAULT_BACKUP:-$(find "${BACKUP_ROOT}/vault" -maxdepth 1 -type f -name 'vault-*.snap' -printf '%T@ %p\n' | sort -nr | head -n1 | cut -d' ' -f2-)}"
KEYCLOAK_BACKUP="${KEYCLOAK_BACKUP:-$(find "${BACKUP_ROOT}/keycloak" -maxdepth 1 -type f -name 'keycloak-*.dump' -printf '%T@ %p\n' | sort -nr | head -n1 | cut -d' ' -f2-)}"
TEST_NAMESPACE="homelab-restore-test-$(date -u +%Y%m%dt%H%M%Sz | tr '[:upper:]' '[:lower:]')"

[[ -s "${VAULT_BACKUP}" && -s "${KEYCLOAK_BACKUP}" ]]
gzip -t "${VAULT_BACKUP}"

vault_image="$(kubectl -n vault get statefulset vault -o jsonpath='{.spec.template.spec.containers[0].image}')"
postgres_image="$(kubectl -n keycloak get statefulset keycloak-postgresql -o jsonpath='{.spec.template.spec.containers[0].image}')"

cleanup() {
  unset init_json unseal_key root_token
  kubectl delete namespace "${TEST_NAMESPACE}" --wait=false >/dev/null 2>&1 || true
}
trap cleanup EXIT

kubectl create namespace "${TEST_NAMESPACE}" >/dev/null
cat <<EOF | kubectl -n "${TEST_NAMESPACE}" apply -f - >/dev/null
apiVersion: v1
kind: ConfigMap
metadata:
  name: vault-config
data:
  config.hcl: |
    storage "raft" {
      path = "/vault/data"
      node_id = "restore-test"
    }
    listener "tcp" {
      address = "0.0.0.0:8200"
      tls_disable = 1
    }
    api_addr = "http://127.0.0.1:8200"
    cluster_addr = "http://127.0.0.1:8201"
    disable_mlock = true
---
apiVersion: v1
kind: Pod
metadata:
  name: vault-restore
spec:
  automountServiceAccountToken: false
  restartPolicy: Never
  containers:
    - name: vault
      image: ${vault_image}
      command: ["vault"]
      args: ["server", "-config=/vault/config/config.hcl"]
      env:
        - name: VAULT_ADDR
          value: http://127.0.0.1:8200
      securityContext:
        capabilities:
          add: ["IPC_LOCK"]
      volumeMounts:
        - name: config
          mountPath: /vault/config
        - name: data
          mountPath: /vault/data
  volumes:
    - name: config
      configMap:
        name: vault-config
    - name: data
      emptyDir: {}
---
apiVersion: v1
kind: Pod
metadata:
  name: keycloak-postgresql-restore
spec:
  automountServiceAccountToken: false
  restartPolicy: Never
  containers:
    - name: postgresql
      image: ${postgres_image}
      env:
        - name: POSTGRES_DB
          value: keycloak
        - name: POSTGRES_USER
          value: keycloak
        - name: POSTGRES_PASSWORD
          value: restore-test-only
      volumeMounts:
        - name: data
          mountPath: /var/lib/postgresql/data
  volumes:
    - name: data
      emptyDir: {}
EOF

kubectl -n "${TEST_NAMESPACE}" wait --for=condition=Ready pod/vault-restore --timeout=180s >/dev/null
kubectl -n "${TEST_NAMESPACE}" wait --for=condition=Ready pod/keycloak-postgresql-restore --timeout=180s >/dev/null

# A Pod without a readiness probe can become Ready just before Vault binds its
# listener. Accept Vault status 0 (unsealed) or 2 (sealed and ready to init).
vault_api_ready=false
for _ in {1..60}; do
  if kubectl -n "${TEST_NAMESPACE}" exec vault-restore -- sh -c \
    'vault status >/dev/null 2>&1; rc=$?; [ "$rc" -eq 0 ] || [ "$rc" -eq 2 ]' \
    >/dev/null 2>&1; then
    vault_api_ready=true
    break
  fi
  sleep 2
done
[[ "${vault_api_ready}" == "true" ]]

init_json="$(kubectl -n "${TEST_NAMESPACE}" exec vault-restore -- \
  vault operator init -key-shares=1 -key-threshold=1 -format=json)"
unseal_key="$(jq -er '.unseal_keys_b64[0]' <<<"${init_json}")"
root_token="$(jq -er '.root_token' <<<"${init_json}")"
kubectl -n "${TEST_NAMESPACE}" exec vault-restore -- \
  vault operator unseal "${unseal_key}" >/dev/null
kubectl -n "${TEST_NAMESPACE}" cp "${VAULT_BACKUP}" \
  vault-restore:/tmp/production.snap -c vault
local_vault_size="$(stat -c %s "${VAULT_BACKUP}")"
remote_vault_size="$(kubectl -n "${TEST_NAMESPACE}" exec vault-restore -- \
  stat -c %s /tmp/production.snap)"
[[ "${local_vault_size}" == "${remote_vault_size}" ]]
kubectl -n "${TEST_NAMESPACE}" exec vault-restore -- env VAULT_TOKEN="${root_token}" \
  vault operator raft snapshot restore -force /tmp/production.snap >/dev/null
unset init_json unseal_key root_token
echo "Vault accepted the Raft snapshot restore into isolated storage"

kubectl -n "${TEST_NAMESPACE}" cp "${KEYCLOAK_BACKUP}" \
  keycloak-postgresql-restore:/tmp/keycloak.dump -c postgresql
local_keycloak_size="$(stat -c %s "${KEYCLOAK_BACKUP}")"
remote_keycloak_size="$(kubectl -n "${TEST_NAMESPACE}" exec keycloak-postgresql-restore -- \
  stat -c %s /tmp/keycloak.dump)"
[[ "${local_keycloak_size}" == "${remote_keycloak_size}" ]]
kubectl -n "${TEST_NAMESPACE}" exec keycloak-postgresql-restore -- \
  pg_restore --exit-on-error --no-owner --no-acl --username=keycloak \
    --dbname=keycloak /tmp/keycloak.dump >/dev/null
table_count="$(kubectl -n "${TEST_NAMESPACE}" exec keycloak-postgresql-restore -- \
  psql --username=keycloak --dbname=keycloak --tuples-only --no-align \
    --command="select count(*) from information_schema.tables where table_schema='public';")"
realm_count="$(kubectl -n "${TEST_NAMESPACE}" exec keycloak-postgresql-restore -- \
  psql --username=keycloak --dbname=keycloak --tuples-only --no-align \
    --command='select count(*) from realm;')"
[[ "${table_count}" -gt 0 && "${realm_count}" -gt 0 ]]
echo "Keycloak restore contains ${table_count} public tables and ${realm_count} realm records"
echo "Restore validation succeeded; deleting ${TEST_NAMESPACE}"
