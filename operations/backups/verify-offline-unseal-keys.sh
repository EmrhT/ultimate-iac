#!/usr/bin/env bash
set -Eeuo pipefail

umask 077
export PATH=/usr/local/bin:/usr/bin:/bin
export KUBECONFIG="${KUBECONFIG:-/home/iacuser/.kube/homelab-backup-config}"

cat <<'EOF'
This check must be performed against the real production Vault unseal keys.
Confirm all of the following before continuing:

  1. The keys are readable.
  2. The keys are stored outside Kubernetes.
  3. The keys are stored outside iac-controller.
  4. The storage is accessible during a total cluster rebuild.

Do not enter or copy the keys into this program.
EOF
read -r -p 'Type VERIFIED to record the offline-key check: ' confirmation
[[ "${confirmation}" == "VERIFIED" ]] || {
  echo "Offline-key verification was not recorded" >&2
  exit 1
}

checked_at="$(date -u +%Y-%m-%dT%H:%M:%S.000000Z)"
cat <<EOF | kubectl apply -f - >/dev/null
apiVersion: coordination.k8s.io/v1
kind: Lease
metadata:
  name: homelab-vault-unseal-key-check
  namespace: monitoring
spec:
  holderIdentity: operator-attestation
  leaseDurationSeconds: 15552000
  renewTime: "${checked_at}"
EOF

echo "Recorded offline Vault unseal-key verification at ${checked_at}"
