# Detection enrollment and exception inventory

Reviewed against Git on 24 December 2026. This is an inventory of **declared
configuration**, not proof that a workload is running, that a Helm chart applied
the labels to every Pod, or that an alert was delivered. Live state, deployed
revisions, image digests and PagerDuty/Keycloak/Vault configuration may differ.
The linked manifests and rules are authoritative; do not put credentials here.

## Falco and Talon workload enrollment

Columns are the seven custom, label-gated Falco detections. `Y` means the Git
Pod template or Helm values declare the label `true`; `N` means `false`. `—`
means no quarantine enrollment label is declared in that source, not that all
Falco detections are disabled. A rule also has its own matching conditions.
The two reviewed built-in Falco rules are not represented by these seven labels.
Talon requires `falco-talon-quarantine=true` **and** a matching reviewed rule;
the runtime quarantine label is applied to an individual Pod, not its controller.

| Workload / scope | Reverse shell | Web process | Listener | Payload | Escape | Root | SA token access | Talon | Source |
|---|---|---|---|---|---|---|---|---|---|
| Podinfo, four `lab-{a,b}-{dev,prod}-podinfo` namespaces | Y | Y | Y | Y | Y | Y | Y | Y | [deployment](../argocd/applications/podinfo/base/deployment.yaml) |
| MkDocs general, infra and security nginx; `lab-a-dev-mkdocs` | Y | N | N | Y | Y | Y | N | Y | [nginx](../argocd/applications/mkdocs/base/deployments-nginx.yaml) |
| MkDocs general, infra and security OAuth2 proxies; `lab-a-dev-mkdocs` | Y | N | N | Y | Y | Y | N | Y | [proxies](../argocd/applications/mkdocs/base/deployments-oauth2-proxy.yaml) |
| Keycloak | Y | N | N | Y | Y | Y | Y | — | [values](../argocd/infra-security/keycloak/base/values.yaml) |
| Traefik | Y | N | N | Y | Y | N | N | — | [values](../argocd/infra-security/traefik/base/values.yaml) |
| cloudflared | Y | N | N | Y | Y | N | Y | — | [deployment](../argocd/infra-security/cloudflared/base/deployment.yaml) |
| DefectDojo chart Pod labels | Y | N | N | Y | Y | Y | Y | — | [values](../argocd/security-tools/defectdojo/base/values.yaml) |
| Trivy server chart Pod labels | Y | N | N | Y | Y | N | Y | — | [values](../argocd/security-tools/trivy/base/values.yaml) |
| ZAP | Y | N | N | Y | Y | N | Y | — | [deployment](../argocd/security-tools/zap/base/deployment.yaml) |
| SonarQube chart Pod labels | Y | N | N | N | Y | N | Y | Y | [values](../argocd/security-tools/sonarqube/base/values.yaml) |
| Grafana chart Pod labels | Y | N | N | N | Y | N | N | — | [values](../argocd/infra-security/kube-prometheus-stack/base/values.yaml) |

The web-process and unexpected-listener detections use Podinfo-specific process
and port assumptions. SonarQube disables payload detection because its init
container executes a script from `/tmp`. The payload rule separately excludes
the exact Argo CD `argocd-repo-server-*` `copyutil` container; the escape rule
excludes specified `runc` process identities, and the listener rule exempts
port 9898 and two specific local probe addresses. See the full [Falco rules](../argocd/infra-security/falco/base/values.yaml)
and [Talon rules](../argocd/infra-security/falco-talon/base/configmap.yaml).
Workloads absent from this table must not be assumed to have these custom
label-gated detections; inspect rendered Pods for inherited/chart labels.

## Trivy scan and paging scope

| Scope / exception | Effect | Source |
|---|---|---|
| Cluster-wide discovery with namespace exclusions `lab-a-dev,lab-a-prod,lab-a-prod-*,lab-b-*` | Canonical application deployments are `lab-a-dev-podinfo` and `lab-a-dev-mkdocs`; excluded namespaces are not scanned by this operator. | [operator values](../argocd/security-tools/trivy-operator/base/values.yaml) |
| Label key `security.no-name.win/trivy-scan-excluded` | Workloads with the configured skip label are excluded; the control-plane and worker kube-bench CronJobs and Pod templates set it. | [operator values](../argocd/security-tools/trivy-operator/base/values.yaml), [control plane](../argocd/security-tools/kube-bench/base/control-plane-cronjob.yaml), [worker](../argocd/security-tools/kube-bench/base/worker-cronjob.yaml) |
| Current revisions; reports expire after 24 hours | Historical workload revisions are not the intended scan target; expiration triggers a rescan subject to scheduling and errors. | [operator values](../argocd/security-tools/trivy-operator/base/values.yaml) |
| `emrht/podinfo-emrah` and `emrht/mkdocs-content-{general,infra,security}` with or without `ghcr.io/` | Excluded **only from the CVSS 9+ PagerDuty expression**; this exclusion does not itself disable scans or Dojo imports. OAuth2 Proxy is not included in this paging exception. | [Prometheus rule](../argocd/security-tools/trivy/base/prometheusrule.yaml) |
| Operator severity `HIGH,CRITICAL` | The scanner's severity filter is separate from downstream Dojo normalization; do not assume all vendor-UNKNOWN CVEs reach reports or paging. | [operator values](../argocd/security-tools/trivy-operator/base/values.yaml), [Dojo transform](../argocd/security-tools/trivy-dojo/base/values.yaml) |

### Exact image scan exclusions

These entries exclude the exact tag and/or digest in `excludeImages`, not all
versions of a repository. The abbreviated identities below aid review; the
complete image references and digests in [operator values](../argocd/security-tools/trivy-operator/base/values.yaml)
are the matching authority. An image upgrade can make an entry stale and return
the new image to scanning; verify against live workload image references.

| Image identities in configured exclusion list | Review |
|---|---|
| Argo CD, Dex and Redis: exact digests | Recheck after chart or image upgrades. |
| kube-apiserver, kube-controller-manager, kube-scheduler, kube-proxy: `v1.35.4` | **Stale candidate:** inventory now pins Kubernetes `1.36.4`. |
| kube-vip `v1.0.3`; kubelet-csr-approver `v1.1.0`; CoreDNS `v1.12.4`; cluster-proportional-autoscaler `v1.8.8`; node-local DNS `1.25.0` | Check exact deployed tags; old version entries do not exclude newer versions. |
| Hubble UI and UI backend `v0.13.3` with exact digests | Review deployed references. |
| Vault `1.21.2` and Falco Talon `0.3.0` with exact digests | Review after image upgrades. |
| Elasticsearch exact digest; SonarQube `26.7.0.124771-community` | Review the Elasticsearch digest against the current manifest and the SonarQube tag. |
| ZAP `2.17.0`, DefectDojo Django, DefectDojo nginx, and DefectDojo PostgreSQL with exact digests | Recheck each reference after upgrades. |
| Nuclei `v3.11.1` and netshoot `v0.16` with exact digests | Short-lived scanner and diagnostic image exclusions; verify necessity. |

## Audit detection exceptions

These describe alert classification, **not Kubernetes RBAC grants**. Event
retention is not the same as paging. Exact conditions and rule order are in the
[OTel audit transforms](../argocd/infra-security/elastic-stack/base/security-events-otel-collector.yaml)
and [ElastAlert rules](../argocd/infra-security/elastalert2/base/values.yaml).

| Detection | Approved or suppressed scope | Residual coverage / caution |
|---|---|---|
| Successful interactive Pod access | Groups matching `keycloak:/platform/admins`, `kubeadm:cluster-admins`, or `system:masters`; classification ends as `admin`. | Non-admin/service-account access remains eligible unless a narrower exception applies. |
| Backup Pod access | `system:serviceaccount:vault:homelab-backup` only for `create` port-forward to `vault/vault-0` and `create` exec to `keycloak/keycloak-postgresql-0`. | Other targets or operations remain alertable. |
| RBAC mutation | Normal approved-writer classification for Keycloak admins, `system:masters`, and Argo CD application controller. API-server `dryRun=All` requests are retained but suppressed. | High-risk grants are reclassified separately and are not universally suppressed for approved writers. `kubeadm:cluster-admins` is not listed in the RBAC approved-writer expression. |
| Controller cleanup | Exact garbage-collector metadata/finalizer patch shape; namespace-controller `deletecollection` of namespaced Roles/RoleBindings with the specified delete options. | Ordinary RBAC edits by those identities remain subject to detection. |
| High-risk GitOps grants | Exact tracked Argo CD objects: `keycloak-platform-admins`, Longhorn `longhorn-role`, namespaced `longhorn`, and `longhorn-support-bundle`, MetalLB `metallb:speaker` and `metallb-pod-lister`, with the conditions in the transform. | Review full identity, object, tracking and where specified subject/role conditions in source; these are not namespace-wide exceptions. |
| Impersonation | Audit records contain both `user` and `impersonatedUser`; current transforms classify `user`. | A test using `kubectl --as` can alert on the original caller rather than the impersonated identity. |

## Kyverno policy exceptions

Policies are configured to audit, not deny. This table is an index, not a
replacement for the exact CEL predicates, image digests, paths, ports and
capability lists in the linked policy files.

| Area | Declared exception groups | Authority |
|---|---|---|
| Image references | Exact `kube-system` component versions; Longhorn `v1.13.1` manager, engine and instance manager; SonarQube chart tag. Publisher/repository allowlists are separate. | [workload standards](../argocd/infra-security/kyverno-policies/base/workload-standards.yaml) |
| UID, privilege, capabilities | Longhorn kubelet-discovery Pod and Hubble collector exceptions; narrowly scoped Falco, Cilium, Cilium Envoy, kube-vip, NodeLocal DNS, Longhorn CSI, MetalLB speaker and Grafana init capability sets. | [pod security](../argocd/infra-security/kyverno-policies/base/pod-security.yaml) |
| Host access | Exact collector, Falco, Cilium, control-plane, Longhorn, MetalLB, node-exporter and kube-bench identities plus component-specific paths and ports. | [network and storage](../argocd/infra-security/kyverno-policies/base/network-storage.yaml) |

For the Cilium 1.19.12 rollout, the existing host-access and capability
exceptions also cover the exact 1.19.12 agent and chart Envoy image digests;
the host-access exception additionally covers the exact 1.19.12 operator
digest. Existing exact-image entries remain valid during rollout and rollback;
namespace, service account, container and capability restrictions are
unchanged. See the two policy sources above for exact references. These are
declared Git changes until synced; verify live policies and running image IDs.

**Review required:** image-reference and host-access exceptions still include
Kubernetes component tags `v1.35.4`, while the inventory now pins `v1.36.4`.
Do not assume the old exception applies to the new image. Confirm live reports
and review any new exception independently; this inventory does not whitelist it.
The [Kyverno README](../argocd/infra-security/kyverno-policies/README.md)
explains the policy's intended boundaries.

## Scheduled findings and coverage boundaries

| Source | Scope and schedule | Paging |
|---|---|---|
| Falco Dojo export | Previous six hours of selected Podinfo Falco events; every six hours at minute 15 UTC. | Separate near-real-time reviewed Critical rules page through ElastAlert. |
| Kyverno Dojo export | Selected Podinfo reports; every six hours at minute 30 UTC. | Selected admission violations page through OTel/ElastAlert. |
| Nuclei | Canonical Podinfo service; every six hours at minute 00 UTC. | No configured Nuclei PagerDuty path. |
| kube-bench | Control plane 22:00 UTC, workers 22:10 UTC. | Findings are imported into the CIS asset; not a real-time threat alert. |

Sources: [Falco export](../argocd/infra-security/falco-config/base/exporter-cronjob.yaml),
[Kyverno export](../argocd/infra-security/kyverno-policies/base/defectdojo-exporter-cronjob.yaml),
[Nuclei](../argocd/security-tools/nuclei/base/scanner-cronjob.yaml), and
[kube-bench](../argocd/security-tools/kube-bench/base/control-plane-cronjob.yaml).

## Maintenance and verification

When changing a workload's Falco or Talon labels, a Trivy exclusion, a paging
filter, an audit classification/exception, or a Kyverno exception, update the
corresponding table **in the same change**. Record the exact scope, reason,
effect, and source link; remove stale entries when the underlying exception is
removed. Review exceptions after component upgrades and when a new workload is
deployed. A `Y`/`N` matrix is not a replacement for reviewing rule conditions.

For a live audit, compare the deployed Pod labels and image IDs, Trivy reports,
and the configuration against this document, without printing credentials:

```bash
kubectl get pods -A -L security.no-name.win/falco-reverse-shell,security.no-name.win/falco-talon-quarantine
kubectl get vulnerabilityreports -A
kubectl get reports.openreports.io -A
```

Use rendered Helm manifests or the live Pods to verify chart labels, and review
the exact digest/tag lists in the linked sources. Runtime-managed exceptions or
PagerDuty settings outside this repository require a separate live review. This
document does not update itself; its maintenance relies on the change author
following this procedure.
