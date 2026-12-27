# k8s-onprem

HA Kubernetes on Proxmox (Terraform + Ansible), with sign-in through Entra ID or through on-prem AD + Keycloak.
`README.md` is the user documentation. This file is the state of the work and what isn't obvious from the code.

**This repo is public.** Never commit passwords, private keys, certificates, `*.env`, `terraform.tfvars`, Terraform state or kubeconfigs.

## Status (2026-12-27)

| Step | State |
|---|---|
| 1. Cluster: 3 masters, 3 workers, kube-vip, Calico | Worked on Proxmox (2026-12-19) |
| 2. Entra ID sign-in, `project-a` RBAC | Worked on Proxmox with the old domain. The read-write group was never confirmed. |
| 3. Samba AD + Keycloak on two nodes (`deploy.sh ad`) | Tested in local containers only: `test-ad.sh`, and loss of the database primary (sign-in back in about 30 s). `test-ad.sh --offline` passed only with the earlier single Keycloak. |
| Move to `zone21.zoroto.net` with one wildcard certificate | AD tested in containers with a fake CA. Entra: settings and syntax checked only |
| 4. Vault on the same three VMs (`deploy.sh vault`) | Tested in local containers only: loss of the active node, `unseal`, `cert`, access per environment |
| 5. Envoy Gateway, Argo CD, Go app in dev, uat, prod (`deploy.sh argocd`) | Tested in local containers only, with a local Git server instead of GitHub |
| 6. Prometheus, Tempo and Grafana on `monitor-01` (`deploy.sh monitoring`) | Tested in local containers only (kind cluster, fake CA): new install, second run, certificate change, Prometheus or Tempo away for a short time |
| Go app metrics (0.1.2) and OpenTelemetry traces (0.1.3), `metrics.go` and `tracing.go` in the other repo | Tested locally. `uat` and `prod` show as down in Grafana until they get at least 0.1.2 |
| Image `zorotonet/goargo` from GitHub Actions | Works: `goargo-v0.1.2` published (2026-12-27). `dev` is set to 0.1.2, `uat` and `prod` to 0.1.0 |

Next: the owner makes a clean install of everything on 2026-12-28, following "Clean install of everything" in the README. Ask how that went, then update this table and the README roadmap. To check there, because containers couldn't show it: the "Disk used" panels in Grafana, and a successful Vault read in a trace of `/secrets`.

Open: goargo 0.1.3 (traces) isn't published yet. Push the tag `goargo-v0.1.3` in the other repo, then set `newTag` in `dev`, later in `uat` and `prod`.

## Layout and flow

* Everything runs from an Ubuntu host through `scripts/deploy.sh [all|infra|k8s|entra|ad|vault|unseal|argocd|monitoring|cert]`. It isn't run from the PC where the code is edited, so changes must be pushed and pulled there.
* All settings are in `ansible/inventory/group_vars/all.yml`. VM sizes and addresses are in `terraform/variables.tf`, `terraform/ad/variables.tf` and `terraform/monitoring/variables.tf`.
* `terraform/ad` has its own state, so those VMs (`dc-01`, `keycloak-01`, `keycloak-02`) never affect the cluster. The same goes for `terraform/monitoring` (`monitor-01`).
* The Go app (image `zorotonet/goargo`) has its source in another repo: `aks-azure-csi-lab`, folder `goapp/`. GitHub Actions there publishes it for tags `goargo-v<version>`. Argo CD deploys it from `argocdk8s/` here, from `main` on GitHub: nothing changes in the cluster before a push. `argocd/` installs Argo CD.
* One sign-in method is active at a time. `deploy.sh` remembers it in `ansible/inventory/auth_provider` (not in git).

## Decisions

* `base_domain` is `zone21.zoroto.net`. The wildcard certificate covers one level, so names must be directly under it: `k8s`, `key-ad`, `dc-01`, `vault`, `argocd`, `grafana`, `go-dev`, `go-uat`, `go-prod`.
* The owner issues the certificate by hand and keeps it in `~/k8s-api-tls/` on the Ubuntu host as `star.<domain>.fullchain.pem` and `star.<domain>.privkey.pem`. The repo doesn't issue certificates; `deploy.sh cert` only distributes them.
* The same certificate serves the API (by SNI), Keycloak, LDAPS, Vault and the gateway. Users never meet a private CA. Connections to the API by IP keep the kubeadm certificate.
* The AD domain is `zone21.zoroto.net` itself. It can't be renamed: `deploy.sh ad` stops if the DC holds another domain.
* The Entra issuer is always `login.microsoftonline.com`; the custom domain is only for usernames.
* Users fetch their kubeconfig from the API server (ConfigMap in `kube-public`), not from a web page.
* kube-vip was chosen over keepalived for the cluster. It also announces LoadBalancer addresses, so there is no MetalLB. keepalived is used only on the three VMs outside the cluster.
* AD, Keycloak and Vault share three VMs, as the owner decided (2026-12-26), and use different ports, without a reverse proxy: Vault 443, Keycloak 8443. Vault runs on all three, Keycloak on two, AD on one.
* Keycloak's PostgreSQL is run by Patroni on both Keycloak nodes, with etcd on all three VMs. These use an internal CA in `~/.k8s-ad/pki`, because the public certificate isn't valid for clients and IP addresses.
* Addresses: .150 Vault VIP, .151 to .153 the VMs, .154 Keycloak VIP, .155 gateway VIP, .156 `monitor-01`.
* Prometheus and Grafana are on their own VM: the history survives a rebuild of the cluster, which has no storage class, and the workers have only 4 GB. An agent in the cluster scrapes and pushes (remote write), because pod addresses can't be reached from outside. One name serves both: Grafana on 443, Prometheus on 9090, Tempo's receiver on 4318.
* Traces go from the app to an OpenTelemetry Collector in the cluster and from there to Tempo, so apps need no credential. Tempo has no passwords: writing needs the collector's client certificate, and queries are possible only from the VM itself (Grafana).
* The app's metrics use OpenTelemetry's names (`http_server_request_duration_seconds`), so they can move to its SDK, which now makes the traces, without a new dashboard.
* goapp signs in to Vault with its projected service account token (JWT auth, checked with `sa.pub`). Vault has no credential for the cluster, and the app has none for Vault. Vault role, namespace and secret all come from the environment name.
* The Vault root token is revoked after the first run. Later runs sign in as `admin`, with `~/.k8s-vault/admin.password`.
* The Go app runs with one replica, and with three in `prod`. A new image goes to `dev` first, then `uat` and `prod`, each with its own commit.
* RBAC uses groups: `SG-K8S-PROJECT-A-RO`, `SG-K8S-PROJECT-A-RW`, and `SG-K8S-ADMINS` (AD only, cluster-admin, created empty).

## Pitfalls

* Changing cloud-init values such as `dns_domain` makes `deploy.sh infra` change all running VMs, possibly rebooting them together.
* The realm is imported from `realm.json.j2` and replaced on every change. Edits in the Keycloak console are lost. Which version was imported is stored as a comment on the database.
* Restarting Vault seals the node. Certificates are therefore reloaded, and `vault.yml` runs with `serial: 1` and unseals each node before the next.
* `~/.k8s-vault/init.json` holds the only unseal keys. `vault.yml` stops if the file and the running cluster don't belong together.
* etcd on the three VMs is created with `initial-cluster-state: new`. A VM that was rebuilt empty can't join again by itself: remove and add its member with `etcdctl` first.
* `kubeadm init phase control-plane apiserver` restarts the API server, so playbooks that use it run with `serial: 1`.
* Grafana creates its administrator at the first start, so nothing may start it before `grafana.ini` is in place. That is why the role `monitoring_server` flushes its handlers only once, after everything is configured.
* The dashboards are provisioned from JSON files in the repo; Grafana doesn't let anyone save over them.

## Conventions

* LF line endings. Simple English in comments and docs; comments explain why.
* Before committing: `bash -n scripts/*.sh`, and `ansible-playbook --syntax-check` for changed playbooks.
* AD changes can be tested without Proxmox: systemd containers for the DC and Keycloak, a `kindest/node` container as a master, Ansible's docker connection, and a fake CA in every trust store. Vault and Argo CD can be tested the same way. What to watch for:
  * Pass the virtual IPs of the test network with `-e` (`group_vars` wins over the inventory), and `-e auth_provider=ad` as `deploy.sh ad` does.
  * The fake CA needs the key usage extension, and its certificates an authority key identifier.
  * The images of the Prometheus agent and the OpenTelemetry Collector don't know the fake CA: add a `ca_file` to both configs.
  * The PC may reach the real servers: `vault.zone21.zoroto.net` resolved to the owner's Vault in a test (2026-12-27). Give test pods another `VAULT_ADDR`.
  * Pods must resolve `vault.zone21.zoroto.net`: add it to CoreDNS.
* Work goes directly to `main`. Commit and push only when asked.
