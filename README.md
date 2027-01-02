# k8s-onprem

A highly available Kubernetes cluster on Proxmox: **3 control-plane and 3 worker nodes**. It's built from an Ubuntu automation host with Terraform and Ansible.
Step 2 adds sign-in through Microsoft Entra ID (OIDC) and namespace RBAC.
Step 3 is the fully on-prem alternative: sign-in through Active Directory and Keycloak, with no internet needed.
Step 4 adds HashiCorp Vault, and step 5 Argo CD, which deploys a Go app to dev, uat and prod.
Step 6 adds Prometheus, Tempo and Grafana: metrics of the cluster and the Go app, and traces of the app's requests (OpenTelemetry).

## Architecture

| VM ID | Name | IP (default) | Role | vCPU | RAM | Disk | Storage |
|---|---|---|---|---|---|---|---|
| 10111 | k8s-master-01 | 192.168.9.111 | control plane + etcd | 2 | 4 GB | 50 GB | disk-sdb |
| 10112 | k8s-master-02 | 192.168.9.112 | control plane + etcd | 2 | 4 GB | 50 GB | disk-sdc |
| 10113 | k8s-master-03 | 192.168.9.113 | control plane + etcd | 2 | 4 GB | 50 GB | disk-sdd |
| 10121 | k8s-worker-01 | 192.168.9.121 | worker | 4 | 4 GB | 50 GB | disk-sdb |
| 10122 | k8s-worker-02 | 192.168.9.122 | worker | 4 | 4 GB | 50 GB | disk-sdc |
| 10123 | k8s-worker-03 | 192.168.9.123 | worker | 4 | 4 GB | 50 GB | disk-sdd |
| – | API VIP | 192.168.9.110 | kube-vip (ARP), `:6443` | | | | |

**Total: 18 vCPU, 24 GB RAM, 300 GB disk** (100 GB on each of `disk-sdb`, `disk-sdc`, `disk-sdd`). Each etcd member sits on its own physical disk. kubeadm won't run a control plane on less than 2 vCPU and about 1.7 GB of RAM.

| Component | Choice |
|---|---|
| OS image | Ubuntu 24.04 LTS cloud image, downloaded to Proxmox by Terraform |
| Provisioning | Terraform `bpg/proxmox`, cloud-init for IP, user and SSH key |
| Kubernetes | kubeadm v1.37 (stacked etcd) |
| Container runtime | containerd 2.4 + runc |
| API high availability | kube-vip static pods holding a VIP |
| CNI | Calico 3.33 (operator), pod CIDR `10.244.0.0/16` |
| API certificate SANs | VIP, master IPs and names, `k8s.zone21.zoroto.net` |

## Prerequisites

* Proxmox VE 8.x at `https://192.168.1.250:8006`, with:
  * a storage pool with **ISO image** content enabled (default `local`), which holds the cloud image
  * storage pools `disk-sdb`, `disk-sdc`, `disk-sdd` for VM disks (with *Disk image* content enabled)
  * SSH enabled for root. Terraform needs it to import the image as a VM disk.
* An Ubuntu automation host (`ansible@192.168.88.x`) that can reach Proxmox and the VM subnet, and that has internet access.
* 7 free IPs in the VM subnet: 6 for the nodes and 1 for the VIP. Steps 3 to 6 use 7 more: 192.168.9.150 to .156.

## Usage (on the Ubuntu host)

```bash
# 1. Get the code
git clone https://github.com/tspenchev000/k8s-onprem.git && cd k8s-onprem

# 2. Install the tools (terraform, ansible, kubectl, helm) and create an SSH key if there is none
bash scripts/setup-ubuntu.sh

# 3. Proxmox credentials. Keep the file outside the repo.
cp scripts/proxmox.env.example ~/.proxmox.env && chmod 600 ~/.proxmox.env
vi ~/.proxmox.env
source ~/.proxmox.env

# 4. Network and storage settings
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
vi terraform/terraform.tfvars        # only if you differ from the defaults

# 5. Build everything (about 10–15 min)
bash scripts/deploy.sh               # or: deploy.sh infra  /  deploy.sh k8s

# 6. Use the cluster
export KUBECONFIG=$PWD/kubeconfig/admin.conf
kubectl get nodes -o wide
kubectl get pods -A
```

Then turn on one sign-in method: [Entra ID](#entra-id-sign-in-step-2) or [AD and Keycloak](#on-prem-sign-in-with-ad-and-keycloak-step-3). Both need the [wildcard certificate](#domain-and-certificate). With the default settings, `deploy.sh` and `deploy.sh k8s` already need it too.

`deploy.sh k8s` can be re-run safely: nodes that are already initialised or joined are skipped.
To tear everything down, run `bash scripts/destroy.sh monitoring` and `bash scripts/destroy.sh ad` (if you have those VMs), then `bash scripts/destroy.sh`.

## Clean install of everything

All steps in order, with AD sign-in. Before you start:

* The changes you want are on `main` on GitHub: the Ubuntu host pulls them, and Argo CD deploys the app from there.
* The [DNS names and the wildcard certificate](#domain-and-certificate) are in place.
* You have copied what you still need: Vault's secrets and accounts you created in AD by hand are deleted with their VMs.

```bash
cd k8s-onprem && git pull
source ~/.proxmox.env

# 1. Remove the old installation. Skip the lines for VMs that don't exist.
bash scripts/destroy.sh monitoring      # skip it as well to keep the recorded metrics
bash scripts/destroy.sh ad              # AD, Keycloak and Vault
bash scripts/destroy.sh                 # the cluster

# 2. Build it again. Wait for each step to end without errors.
bash scripts/deploy.sh infra
AUTH_PROVIDER=none bash scripts/deploy.sh k8s
bash scripts/deploy.sh ad
bash scripts/deploy.sh vault
bash scripts/deploy.sh argocd
bash scripts/deploy.sh monitoring

# 3. Check
export KUBECONFIG=$PWD/kubeconfig/admin.conf
kubectl get nodes                       # 6 nodes, Ready
bash scripts/test-ad.sh                 # sign-in of the test users
kubectl -n argocd get applications      # go-dev, go-uat, go-prod: Synced, Healthy
kubectl -n monitoring get pods          # all Running
```

Then open `/secrets` on https://go-dev.zone21.zoroto.net: it shows the values from Vault. A minute later the request is in the dashboard *Go app* at https://grafana.zone21.zoroto.net, under *Traces*.

* Copy the new `~/.k8s-vault/` to a safe place: it has new unseal keys.
* The passwords in `~/.k8s-ad/` and `~/.k8s-monitoring/` are used again. Vault's `admin` keeps its password too. Argo CD gets a new one.
* The VMs have new SSH keys. If `ssh` warns about that, run `ssh-keygen -R` with the address.

## Domain and certificate

Everything uses `zone21.zoroto.net` (`base_domain` in `ansible/inventory/group_vars/all.yml`) and one publicly trusted wildcard certificate for `*.zone21.zoroto.net`.

Before `deploy.sh entra` or `deploy.sh ad`, put these files on the Ubuntu host:

```
~/k8s-api-tls/star.zone21.zoroto.net.fullchain.pem    # server certificate first, then the intermediates
~/k8s-api-tls/star.zone21.zoroto.net.privkey.pem      # without a passphrase; chmod 600
```

| Name | Points to | Used for |
|---|---|---|
| `k8s.zone21.zoroto.net` | 192.168.9.110 (API VIP) | Kubernetes API, kubeconfig download |
| `key-ad.zone21.zoroto.net` | 192.168.9.154 (Keycloak VIP) | Keycloak, port 8443 (step 3) |
| `vault.zone21.zoroto.net` | 192.168.9.150 (Vault VIP) | Vault, port 443 (step 4) |
| `argocd.zone21.zoroto.net` | 192.168.9.155 (gateway VIP) | Argo CD (step 5) |
| `go-dev`, `go-uat`, `go-prod` `.zone21.zoroto.net` | 192.168.9.155 (gateway VIP) | the Go app (step 5) |
| `grafana.zone21.zoroto.net` | 192.168.9.156 (`monitor-01`) | Grafana, Prometheus on port 9090, traces on 4318 (step 6) |
| `dc-01.zone21.zoroto.net` | 192.168.9.151 | AD domain controller (step 3). Users don't need it. |

Create all of them except `dc-01` on your DNS server. A wildcard covers one level only, so a new name must be directly under `zone21.zoroto.net`.

## Entra ID sign-in (step 2)

1. Run `bash scripts/entra-setup.sh` where the Azure CLI is signed in to the tenant. It creates the app registration and the groups `SG-K8S-PROJECT-A-RO` and `SG-K8S-PROJECT-A-RW`, and prints four IDs.
2. Put the IDs in `ansible/inventory/group_vars/all.yml`.
3. In Entra, add `zone21.zoroto.net` as a custom domain, verify it with the TXT record that Entra shows, and create the users as `user11@zone21.zoroto.net`. Add them to one of the two groups.
4. Put the wildcard certificate in place (see above).
5. Run `bash scripts/deploy.sh entra`. It restarts the API servers one at a time.
6. Point `k8s.zone21.zoroto.net` at the API: internally to the VIP, externally to the firewall, which forwards TCP 6443 to the VIP **without TLS inspection**.

### For users

Install `kubectl` and the [oidc-login plugin](https://github.com/int128/kubelogin), then fetch the kubeconfig from the API server. Never skip certificate checks (`curl -k`) here: a forged kubeconfig can run programs on your PC.

```bash
# Linux / macOS (needs jq)
mkdir -p ~/.kube
curl -fsS https://k8s.zone21.zoroto.net:6443/api/v1/namespaces/kube-public/configmaps/entra-kubeconfig | jq -r .data.config > ~/.kube/entra.conf
export KUBECONFIG=~/.kube/entra.conf
```

```powershell
# Windows PowerShell
mkdir -Force $HOME\.kube
(irm https://k8s.zone21.zoroto.net:6443/api/v1/namespaces/kube-public/configmaps/entra-kubeconfig).data.config | Set-Content $HOME\.kube\entra.conf
$env:KUBECONFIG = "$HOME\.kube\entra.conf"
```

The first `kubectl` command opens the Entra sign-in. The kubeconfig is readable by anyone who can reach port 6443; it holds the tenant ID, app ID and API address, but no credentials.

### Access

Members of `SG-K8S-PROJECT-A-RO` can read `project-a`, except Secrets. Members of `SG-K8S-PROJECT-A-RW` can also deploy, change and delete workloads there, and read Secrets. Everyone else in the tenant can sign in but has no access. `admin.conf` keeps working if Entra is down.

The sign-in page is always `login.microsoftonline.com`; a custom domain can only be used for usernames (`user11@zone21.zoroto.net`).

## On-prem sign-in with AD and Keycloak (step 3)

```
kubectl + oidc-login ──sign-in──> Keycloak ──LDAPS──> Active Directory (Samba AD DC)
        └──── ID token ─────────> kube-apiserver (trusts Keycloak's issuer)
```

| VM ID | Name | IP | Role | vCPU | RAM | Disk | Storage |
|---|---|---|---|---|---|---|---|
| 10151 | dc-01 | 192.168.9.151 | Samba AD DC for `zone21.zoroto.net`: LDAPS, Kerberos, DNS | 2 | 3 GB | 20 GB | disk-sdb |
| 10152 | keycloak-01 | 192.168.9.152 | Keycloak 26 on `:8443`, PostgreSQL | 2 | 4 GB | 20 GB | disk-sdc |
| 10153 | keycloak-02 | 192.168.9.153 | Keycloak 26 on `:8443`, PostgreSQL | 2 | 4 GB | 20 GB | disk-sdd |

Vault (step 4) runs on the same three VMs.

Keycloak survives the loss of one node: users connect to a virtual IP (192.168.9.154, keepalived) that moves to the other node, both nodes share the sessions, and Patroni makes the second PostgreSQL the primary. Patroni needs a majority of three, so a small etcd runs on all three VMs. AD is a single server: while `dc-01` is down, nobody can sign in anew.

Samba stands in for Windows AD. It uses the same protocols, so Keycloak is configured as it would be for a real domain.

```bash
source ~/.proxmox.env
bash scripts/deploy.sh ad               # creates the three VMs, switches the API servers one at a time
bash scripts/test-ad.sh                 # signs in as each test user and checks their access
bash scripts/test-ad.sh --offline       # the same with the internet blocked and all services restarted
```

`deploy.sh ad` uses an existing cluster and **replaces** Entra sign-in. `deploy.sh entra` switches back. `admin.conf` works in both cases. `destroy.sh ad` deletes only these three VMs, including Vault.

On a new cluster that never uses Entra, run `deploy.sh infra`, then `AUTH_PROVIDER=none bash scripts/deploy.sh k8s`, then `deploy.sh ad`. The wildcard certificate is needed only for the last step.

An AD domain can't be renamed. If the VMs still hold `ad.zoroto.net`, `deploy.sh ad` stops before changing anything on the servers. Then run `destroy.sh ad` and `deploy.sh ad`: this deletes the old domain, including accounts you created by hand.

How a sign-in works:

1. `kubectl` starts the oidc-login plugin, which opens Keycloak in the browser.
2. Keycloak checks the password against AD over LDAPS and reads the user's groups named `SG-K8S-*`, including nested ones.
3. Keycloak issues an ID token with the username and groups, valid for 5 minutes. The plugin renews it by itself during the session, for up to 10 hours.
4. The API server verifies the token with Keycloak's public keys. It sees the user as `ad:alice` and the groups as `ad:SG-K8S-...`, and RBAC decides what they may do.

### Test users

| User | AD group | Access to `project-a` |
|---|---|---|
| alice | `SG-K8S-PROJECT-A-RO` | read, except Secrets |
| bob | `SG-K8S-PROJECT-A-RW` | read, deploy, change, delete, Secrets |
| carol | none | none |
| dave | `SG-TEAM-SUPPORT`, nested in `SG-K8S-PROJECT-A-RO` | read, except Secrets |

Sign in with the short name (`alice`) or the full one (`alice@zone21.zoroto.net`). Kubernetes sees `ad:alice` in both cases.

Passwords are generated in `~/.k8s-ad/` on the Ubuntu host. For the AD accounts, add `-1` to the end of the stored value:

```bash
echo "$(cat ~/.k8s-ad/test-users.password)-1"           # alice, bob, carol, dave
echo "$(cat ~/.k8s-ad/ad-administrator.password)-1"     # Administrator of the domain
cat ~/.k8s-ad/keycloak-admin.password                   # "admin" in the Keycloak web console
```

Back up `~/.k8s-ad/`.

### Managing users

AD accounts and groups are managed on the domain controller (`ssh ansible@192.168.9.151`):

```bash
sudo samba-tool user create NAME --userou=OU=Staff --given-name=First --surname=Last --mail-address=NAME@zone21.zoroto.net
sudo samba-tool group addmembers SG-K8S-PROJECT-A-RO NAME       # or SG-K8S-PROJECT-A-RW
sudo samba-tool group removemembers SG-K8S-PROJECT-A-RO NAME
sudo samba-tool group listmembers SG-K8S-PROJECT-A-RO
sudo samba-tool user setpassword NAME
sudo samba-tool user disable NAME
```

The Keycloak web console is `https://key-ad.zone21.zoroto.net:8443/admin` (user `admin`). Use it to look at sessions and settings only: `deploy.sh ad` rebuilds the `onprem` realm whenever `realm.json.j2` changes, so make changes there.

### Cluster administrators

Members of the AD group `SG-K8S-ADMINS` control the whole cluster. `deploy.sh ad` creates it empty. Use personal accounts, not the test users, and fill in the names and email, which Keycloak requires:

```bash
ssh -t ansible@192.168.9.151 "sudo samba-tool user create YOURNAME --userou=OU=Staff --given-name=First --surname=Last --mail-address=YOURNAME@zone21.zoroto.net"
ssh ansible@192.168.9.151 "sudo samba-tool group addmembers SG-K8S-ADMINS YOURNAME"
```

Keep `admin.conf` for emergencies, such as Keycloak being down.

### Signing in

1. Install `kubectl` and the [oidc-login plugin](https://github.com/int128/kubelogin), then download the kubeconfig. Never use `curl -k` here: a forged kubeconfig can run programs on your PC.

   ```bash
   # Linux / macOS (needs jq)
   mkdir -p ~/.kube
   curl -fsS https://k8s.zone21.zoroto.net:6443/api/v1/namespaces/kube-public/configmaps/ad-kubeconfig | jq -r .data.config > ~/.kube/ad.conf
   export KUBECONFIG=~/.kube/ad.conf
   ```

   ```powershell
   # Windows PowerShell
   mkdir -Force $HOME\.kube
   (irm https://k8s.zone21.zoroto.net:6443/api/v1/namespaces/kube-public/configmaps/ad-kubeconfig).data.config | Set-Content $HOME\.kube\ad.conf
   $env:KUBECONFIG = "$HOME\.kube\ad.conf"
   ```

2. Make sure the PC resolves `key-ad.zone21.zoroto.net` to 192.168.9.154 and can reach 192.168.9.154:8443 and 192.168.9.110:6443. Don't forward all of `zone21.zoroto.net` to the domain controller: it knows only its own records, so other names in the zone would stop resolving.
3. Run `kubectl get pods`. On a machine without a browser, add `--grant-type=device-code` to the `args` in the kubeconfig.

Group changes in AD reach new sign-ins in about a minute. A token that was already issued stays valid for up to 5 minutes.

### Using a real Windows domain

In `ansible/inventory/group_vars/all.yml`, change the `ad_ldap_url`, `ad_users_dn`, `ad_groups_dn`, `ad_bind_upn` and `ad_bind_password` values. The bind account only needs to be an ordinary domain user. The domain controller's LDAPS certificate must be signed by a CA that Keycloak trusts (for a private CA, add its file to `truststore-paths` in `keycloak.conf.j2`). Only groups named `SG-K8S-*` are read. `deploy.sh ad` still creates the Samba VM, but nothing uses it then.

### What "without internet" covers

Signing in and using the cluster needs no internet. **Building** it still does: apt packages, container images, Keycloak and Terraform providers are downloaded. A fully air-gapped build would also need a local apt mirror and image registry. The nodes also need an internal NTP server there, because tokens are rejected when clocks drift apart.

## Vault (step 4)

```bash
source ~/.proxmox.env
bash scripts/deploy.sh vault      # creates the three VMs if needed, installs and configures Vault
```

Vault runs on `dc-01`, `keycloak-01` and `keycloak-02`. The nodes replicate the data themselves (Raft), and Vault survives the loss of any one. `https://vault.zone21.zoroto.net` is a virtual IP (192.168.9.150) that follows the active node. There is no reverse proxy: Vault answers on port 443 and Keycloak on 8443.

Then copy `~/.k8s-vault/` to a safe place, best a password manager:

* `init.json` has five unseal keys; any three of them unseal Vault. **If it is lost, the secrets are lost too** as soon as the nodes restart. For real use, give the keys to different people.
* `admin.password` is for the user `admin`. Sign in to the web console with the method *Username*. The root token is revoked at the end of the installation.

**After a restart of one of the VMs, Vault on it is sealed.** Run `bash scripts/deploy.sh unseal`. As long as two nodes are unsealed, Vault keeps working.

### Secrets

| Secret | Keys | Who can read it |
|---|---|---|
| `secret/dev` | `db_user`, `db_pass` | service account `goargo` in the namespace `go-dev` |
| `secret/uat` | `db_user`, `db_pass` | service account `goargo` in the namespace `go-uat` |
| `secret/prod` | `db_user`, `db_pass` | service account `goargo` in the namespace `go-prod` |

The first values are examples such as `dev_user` and `dev-<random>`. Change them in the web console; `deploy.sh vault` never overwrites them.

### How the app signs in

No password or Vault token is given to the app:

1. Kubernetes puts a token in the pod that is valid for 10 minutes and only for Vault (audience `vault`).
2. The app sends it to Vault. Vault checks the signature with the cluster's public key, and that the namespace and service account match the role.
3. Vault returns a token that lives for one minute and can only read the secret of that environment.

Anyone who can create pods in `go-prod` can read `secret/prod`, so limit who gets access to that namespace.
Vault keeps a copy of the cluster's public key: after rebuilding the cluster, run `deploy.sh vault` again.

### Backup

```bash
ssh -t ansible@192.168.9.152
export VAULT_ADDR=https://vault.zone21.zoroto.net
vault login -method=userpass username=admin
vault operator raft snapshot save vault.snap    # encrypted: restoring it needs the unseal keys
rm ~/.vault-token
```

## Argo CD and the Go app (step 5)

```bash
bash scripts/deploy.sh argocd     # needs the cluster and the wildcard certificate
```

This installs Envoy Gateway, which serves the web names on 192.168.9.155 with the wildcard certificate, and Argo CD. Sign in at `https://argocd.zone21.zoroto.net` as `admin` with the password from the command that `deploy.sh` prints. Change it, then delete the Secret `argocd-initial-admin-secret`.

Argo CD deploys the app from this repo, branch `main`, and keeps the cluster equal to it. Changes made with `kubectl` are undone.

| Folder | Namespace | URL |
|---|---|---|
| `argocdk8s/dev` | `go-dev` | https://go-dev.zone21.zoroto.net |
| `argocdk8s/uat` | `go-uat` | https://go-uat.zone21.zoroto.net |
| `argocdk8s/prod` | `go-prod` | https://go-prod.zone21.zoroto.net |

`argocdk8s/base` has what all three share. The app runs with one replica, and with three in `prod`. Each environment has its own image tag (`newTag` in `kustomization.yaml`). To release a version, change the tag in `dev`, commit and push, and then do the same in `uat` and `prod`. Argo CD looks for changes every few minutes.

The image is `zorotonet/goargo` on Docker Hub. The source is `goapp/` in [aks-azure-csi-lab](https://github.com/tspenchev000/aks-azure-csi-lab), where GitHub Actions builds and pushes it for every tag `goargo-v<version>`:

```bash
git tag goargo-v0.1.4 && git push origin goargo-v0.1.4    # in aks-azure-csi-lab, with the next free version
```

The tag only publishes the image. An environment gets it when its `newTag` is changed here. To see what each one runs: `grep newTag argocdk8s/*/kustomization.yaml`.

`/secrets` shows the values from Vault to everyone who can open the page. It is a demonstration: don't use real passwords.

## Monitoring (step 6)

```bash
source ~/.proxmox.env
bash scripts/deploy.sh monitoring     # creates the VM, installs everything, and the collectors in the cluster
```

| VM ID | Name | IP | Role | vCPU | RAM | Disk | Storage |
|---|---|---|---|---|---|---|---|
| 10156 | monitor-01 | 192.168.9.156 | Prometheus on `:9090`, Tempo on `:4318`, Grafana on `:443` | 2 | 4 GB | 40 GB | disk-sdb |

```
in the cluster: nodes, kubelets, API servers, Go app ──> Prometheus agent ──HTTPS──> Prometheus ──> Grafana   (monitor-01)
                Go app ──OTLP──> OpenTelemetry Collector ─────────HTTPS──> Tempo ───────┘
```

The data is on a VM of its own, so it's still there when the cluster is down or built again. The cluster has no persistent storage for it anyway. Prometheus can't reach the pods from outside, so an agent in the cluster (namespace `monitoring`) reads the metrics and sends them. If `monitor-01` is away for less than two hours, the agent sends the missing part later.

Sign in at `https://grafana.zone21.zoroto.net` as `admin`:

```bash
cat ~/.k8s-monitoring/grafana-admin.password       # for the first sign-in; changing it later is done in Grafana
cat ~/.k8s-monitoring/prometheus-admin.password    # user admin on https://grafana.zone21.zoroto.net:9090
```

The folder *Kubernetes* has two dashboards. They are files in `ansible/roles/monitoring_server/files/dashboards`; to change one in the browser, save it under another name.

* **Kubernetes cluster**: nodes, API servers, pods with problems, the largest pods, and what can't be read.
* **Go app**: requests, errors and response times per environment and page, CPU, memory and the running version, and the traces of single requests.

The Go app has metrics from version 0.1.2 on, on port 9090 of the pod, which isn't public. An environment with an older version shows its pods as down there. Any other pod is read too when it has these annotations:

```yaml
prometheus.io/scrape: "true"
prometheus.io/port: "9090"
prometheus.io/path: /metrics     # optional
```

### Traces

From version 0.1.3 on, the Go app sends an OpenTelemetry trace of every request, except the Kubernetes probes. The dashboard *Go app* lists the latest and the failed ones. Click a trace ID to see how long each part took: for `/secrets` that is the sign-in to Vault and the reading of the secret. When Vault fails, the app writes the trace ID to its log, so you can go from one to the other. For your own searches use *Explore* with the data source *Tempo*, for example:

```
{resource.k8s.namespace.name="go-prod" && kind=server && duration>100ms}
```

A trace contains the page, the query string, the status, the browser's user agent and the address of the caller, but no headers, bodies, tokens or secrets. Trace headers sent by visitors are ignored.

Other apps in the cluster can send traces to `http://otel-collector.monitoring:4318` (OTLP over HTTP). Only this collector may write to Tempo: it has a client certificate, created in `~/.k8s-monitoring`. If Tempo is away for less than 30 minutes, the collector sends the traces later. They are kept for 7 days (`tempo_retention`).

### Test load

In `dev`, every page waits a random time from 1 to 1000 ms (`RESPONSE_DELAY` in `argocdk8s/dev/kustomization.yaml`, from version 0.1.4 on), so there is something to see. In a trace this is the part *random delay*. To send 1000 requests to each of the five pages, which takes about half a minute:

```bash
bash scripts/perf-test.sh
REQUESTS=200 PARALLEL=5 PAGES="/ /about" bash scripts/perf-test.sh https://go-uat.zone21.zoroto.net
```

It prints the response times per page. Wait a minute before searching: Tempo finds new traces with a delay. The requests have their own user agent:

```
{span.user_agent.original="perf-test" && kind=server && duration>900ms}
```

### Limits

Metrics are kept for 30 days or 25 GB (`prometheus_retention_*` in `all.yml`). Not included: alerts by mail or chat, the three AD, Keycloak and Vault VMs, and etcd, the scheduler and the controller manager, which answer only on their own node.

## Repository layout

```
terraform/   Proxmox VMs (cloud image download, 6 VMs, cloud-init) and generation of the Ansible inventory
             ad/: the AD, Keycloak and Vault VMs, with their own state; monitoring/: the same for monitor-01
ansible/     site.yml: node prep (common), kubeadm init/join + kube-vip + Calico (control_plane), workers
             entra.yml: Entra ID sign-in and project-a RBAC
             ad.yml: Samba AD, Keycloak and the same RBAC; offline.yml: blocks the internet for test-ad.sh
             vault.yml: Vault, its policies and first secrets; unseal.yml: after a restart
             argocd.yml: Envoy Gateway and Argo CD
             monitoring.yml: Prometheus, Tempo and Grafana, and the agent and collector in the cluster
argocd/      installation of Argo CD, and which apps it deploys (apps.yaml)
argocdk8s/   the Go app: base, dev, uat, prod
CLAUDE.md    project status and conventions for Claude Code
scripts/     setup-ubuntu.sh, deploy.sh, destroy.sh, entra-setup.sh, setup-cert-renewal.sh, renew-cert.sh, test-ad.sh, perf-test.sh,
             proxmox.env.example
```

## Troubleshooting

* **Vault doesn't answer or says it's sealed.** Run `bash scripts/deploy.sh unseal`. Logs: `sudo journalctl -u vault -u keepalived` on the three VMs.
* **`/secrets` of the app shows an error.** The reason is in `kubectl -n go-dev logs deploy/goargo`. After a cluster rebuild, run `deploy.sh vault` again.
* **State of Keycloak's database.** On 192.168.9.152 or .153: `sudo patronictl -c /etc/patroni/config.yml list`.
* **An app name doesn't open.** `kubectl -n argocd get applications` shows whether Argo CD could deploy it, and `kubectl get gateway,httproute -A` whether the gateway has an address.
* **Grafana shows no data from the cluster.** `kubectl -n monitoring logs deploy/prometheus-agent` shows whether it can send. The pods need to reach 192.168.9.156:9090. On the VM: `sudo journalctl -u prometheus -u grafana-server`.
* **There are no traces.** `kubectl -n monitoring logs deploy/otel-collector` shows whether it can send, and `kubectl -n go-dev logs deploy/goargo` whether the app reaches it. On the VM: `sudo journalctl -u tempo`.
* **Terraform fails with an SSH error on the disk import.** Check that `PROXMOX_VE_SSH_USERNAME`/`PROXMOX_VE_SSH_PASSWORD` are set, and that `ssh root@192.168.1.250` works from the Ubuntu host.
* **Ansible can't reach the VMs.** The Ubuntu host (192.168.88.x) needs a route to the VM subnet. Run `ssh ansible@192.168.9.111` to test.
* **The VIP doesn't answer.** Run `kubectl -n kube-system logs kube-vip-k8s-master-01`. The VIP must be in the same L2 segment as the masters.
* **AD sign-in fails.** Run `bash scripts/test-ad.sh` on the Ubuntu host: it shows which user and which check fails. Logs: `sudo journalctl -u keycloak -u patroni -u keepalived` on 192.168.9.152 and .153, and `sudo journalctl -u samba-ad-dc` on 192.168.9.151.
* **AD sign-in works, but `kubectl` says `Forbidden`.** The user is in no `SG-K8S-*` group, or the group changed after the token was issued. `kubectl auth whoami` shows the groups that Kubernetes sees.
* **`kubectl` says `Unauthorized`.** Compare the clocks (`timedatectl`) on the masters and Keycloak, and check that the masters reach `https://key-ad.zone21.zoroto.net:8443`.
* Console login: every VM has a serial console. On Proxmox, run `qm terminal 10111`.

## Certificate renewal

Replace the two files in `~/k8s-api-tls/` before the certificate expires, then run `bash scripts/deploy.sh cert`. It checks the certificate, copies it to the masters, the domain controller, Keycloak, Vault, Grafana, Prometheus, Tempo and the gateway, and restarts Samba, Keycloak, Grafana and Tempo if it changed. An expired certificate stops Keycloak sign-in, Vault, the web names and the kubeconfig download; `admin.conf` keeps working.

Optional: `bash scripts/setup-cert-renewal.sh` installs `k8s-cert-renew.timer`, which does the copying every day. It doesn't issue certificates.

```bash
systemctl list-timers k8s-cert-renew.timer      # next run
journalctl -u k8s-cert-renew.service -n 50      # last result
sudo systemctl start k8s-cert-renew.service     # run now
```

## Roadmap

Steps 2 to 6 are built. They are ticked once they have run on Proxmox with the current domain; until then, 3 to 6 are tested in local containers.

- [x] Step 1: HA cluster on Proxmox
- [ ] Step 2: Entra ID OIDC sign-in (`k8s.zone21.zoroto.net`). `SG-K8S-PROJECT-A-RO` gets read-only and `SG-K8S-PROJECT-A-RW` gets edit access to the `project-a` namespace.
- [ ] Step 3: on-prem sign-in with Active Directory (Samba) and Keycloak, tested with the internet blocked.
- [ ] Step 4: Vault on the three AD and Keycloak VMs, with secrets for dev, uat and prod.
- [ ] Step 5: Argo CD deploys the Go app to `go-dev`, `go-uat` and `go-prod`.
- [ ] Step 6: Prometheus and Grafana monitor the cluster and the Go app, and Tempo has the traces of its requests.

## License

[MIT](LICENSE)
