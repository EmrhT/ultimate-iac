#!/usr/bin/env bash
set -Eeuo pipefail

umask 077
export PATH=/usr/local/bin:/usr/bin:/bin

SOURCE_KUBECONFIG="${SOURCE_KUBECONFIG:-/home/iacuser/.kube/config}"
OUTPUT_KUBECONFIG="${OUTPUT_KUBECONFIG:-/home/iacuser/.kube/homelab-backup-config}"

token="$(KUBECONFIG="${SOURCE_KUBECONFIG}" kubectl -n vault get secret \
  homelab-backup-token -o jsonpath='{.data.token}' | base64 -d)"
ca_data="$(KUBECONFIG="${SOURCE_KUBECONFIG}" kubectl -n vault get secret \
  homelab-backup-token -o jsonpath='{.data.ca\.crt}')"
server="$(KUBECONFIG="${SOURCE_KUBECONFIG}" kubectl config view --minify \
  -o jsonpath='{.clusters[0].cluster.server}')"

[[ -n "${token}" && -n "${ca_data}" && -n "${server}" ]]
install -d -m 0700 "$(dirname "${OUTPUT_KUBECONFIG}")"
tmp_file="$(mktemp "$(dirname "${OUTPUT_KUBECONFIG}")/.homelab-backup-config.XXXXXX")"
trap 'rm -f "${tmp_file}"; unset token ca_data' EXIT

cat >"${tmp_file}" <<EOF
apiVersion: v1
kind: Config
clusters:
  - name: homelab
    cluster:
      certificate-authority-data: ${ca_data}
      server: ${server}
users:
  - name: homelab-backup
    user:
      token: ${token}
contexts:
  - name: homelab-backup
    context:
      cluster: homelab
      user: homelab-backup
      namespace: vault
current-context: homelab-backup
EOF
chmod 0600 "${tmp_file}"
mv "${tmp_file}" "${OUTPUT_KUBECONFIG}"
unset token ca_data

KUBECONFIG="${OUTPUT_KUBECONFIG}" kubectl auth can-i get pod/vault-0 -n vault | grep -qx yes
KUBECONFIG="${OUTPUT_KUBECONFIG}" kubectl auth can-i create pods --subresource=portforward -n vault | grep -qx yes
# `auth can-i` cannot include the resourceName required by this Role, so make
# and immediately discard a short-lived token as the least-privilege check.
KUBECONFIG="${OUTPUT_KUBECONFIG}" kubectl -n vault create token vault-backup --duration=10m >/dev/null
KUBECONFIG="${OUTPUT_KUBECONFIG}" kubectl auth can-i create pods --subresource=exec -n keycloak | grep -qx yes
KUBECONFIG="${OUTPUT_KUBECONFIG}" kubectl auth can-i create leases.coordination.k8s.io -n monitoring | grep -qx yes
if KUBECONFIG="${OUTPUT_KUBECONFIG}" kubectl auth can-i get secrets -A | grep -qx yes; then
  echo "Backup identity unexpectedly has permission to read Secrets" >&2
  exit 1
fi

echo "Installed least-privilege kubeconfig at ${OUTPUT_KUBECONFIG}"
