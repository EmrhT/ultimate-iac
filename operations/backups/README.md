# Homelab backups

This directory contains standalone controller-side backup automation. It has no
Kubespray or Argo CD runtime dependency beyond normal Kubernetes API access.

The daily job creates:

- a Vault integrated-storage snapshot in `~/homelab-backups/vault`;
- a custom-format Keycloak PostgreSQL dump in `~/homelab-backups/keycloak`.

Backups use owner-only permissions, receive SHA-256 checksum files, and are
retained for 14 days. The persistent timer catches a missed schedule after the
controller starts. Failed runs retry four times at 15-minute intervals.

Only Vault and Keycloak are considered essential recovery state. Other
homelab application data is intentionally reproducible or disposable.

## Install

```bash
chmod 0755 operations/backups/homelab-backup.sh
chmod 0755 operations/backups/install-backup-kubeconfig.sh
chmod 0755 operations/backups/test-restore.sh
chmod 0755 operations/backups/verify-offline-unseal-keys.sh
operations/backups/install-backup-kubeconfig.sh
sudo systemctl link "$PWD/operations/backups/homelab-backup.service"
sudo systemctl link "$PWD/operations/backups/homelab-backup.timer"
sudo systemctl daemon-reload
sudo systemctl enable --now homelab-backup.timer
```

Run and inspect a backup:

```bash
sudo systemctl start homelab-backup.service
systemctl status homelab-backup.service
journalctl -u homelab-backup.service
```

Verify stored checksums:

```bash
cd ~/homelab-backups/vault && sha256sum -c *.sha256
cd ~/homelab-backups/keycloak && sha256sum -c *.sha256
```

Every successful run renews the `monitoring/homelab-backup-heartbeat` Lease.
Prometheus pages through the existing security PagerDuty route if the heartbeat
is absent or older than 26 hours. The controller kubeconfig uses a dedicated,
namespace-scoped ServiceAccount and must remain mode `0600`.

## Restore validation

Run an isolated restore test after material Vault/Keycloak upgrades and at
least quarterly:

```bash
operations/backups/test-restore.sh
```

The script creates a temporary namespace, restores Keycloak into a clean
PostgreSQL instance, makes a fresh Vault Raft instance accept the production
snapshot, and always deletes the namespace. Production is not modified. Vault
data cannot be read after restoration without the production unseal keys; that
is deliberately tested as a separate offline operational control.

After physically checking the external key copy, record the six-month
attestation without entering the keys into the controller:

```bash
operations/backups/verify-offline-unseal-keys.sh
```

## Recovery requirements

Vault recovery requires the matching unseal keys. Keep those keys outside both
the Kubernetes cluster and this controller. Restore a snapshot only into a
fresh compatible Vault deployment using `vault operator raft snapshot restore`.

Restore the Keycloak dump into a clean compatible PostgreSQL instance with
`pg_restore`. Scale Keycloak down during database restoration, then start it
after the restore completes.
