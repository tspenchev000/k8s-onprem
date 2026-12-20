# k8s-onprem

A highly available Kubernetes cluster on Proxmox: **3 control-plane and 3 worker nodes**. It's built from an Ubuntu automation host with Terraform and Ansible.
Step 2 adds sign-in through Microsoft Entra ID (OIDC) and namespace RBAC.
Step 3 is the fully on-prem alternative: sign-in through Active Directory and Keycloak, with no internet needed.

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
| API certificate SANs | VIP, master IPs and names, `k8s.zoroto.net` (ready for step 2) |

## Prerequisites

* Proxmox VE 8.x at `https://192.168.1.250:8006`, with:
  * a storage pool with **ISO image** content enabled (default `local`), which holds the cloud image
  * storage pools `disk-sdb`, `disk-sdc`, `disk-sdd` for VM disks (with *Disk image* content enabled)
  * SSH enabled for root. Terraform needs it to import the image as a VM disk.
* An Ubuntu automation host (`ansible@192.168.88.x`) that can reach Proxmox and the VM subnet, and that has internet access.
* 7 free IPs in the VM subnet: 6 for the nodes and 1 for the VIP.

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

`deploy.sh k8s` can be re-run safely: nodes that are already initialised or joined are skipped.
To tear everything down, run `bash scripts/destroy.sh`.

## Entra ID sign-in (step 2)

1. Run `bash scripts/entra-setup.sh` where the Azure CLI is signed in to the tenant. It creates the app registration and the groups `SG-K8S-PROJECT-A-RO` and `SG-K8S-PROJECT-A-RW`, and prints four IDs.
2. Put the IDs in `ansible/inventory/group_vars/all.yml`.
3. On the Ubuntu host, copy `scripts/acme.env.example` to `~/.k8s-acme.env`, fill in your DNS provider, and run `bash scripts/setup-cert-renewal.sh`. It gets the Let's Encrypt certificate for `k8s.zoroto.net` and installs a daily renewal timer.
4. Run `bash scripts/deploy.sh entra`. It restarts the API servers one at a time. Certificate renewals don't restart them.
5. Point `k8s.zoroto.net` at the API: internally to the VIP, externally to the firewall, which forwards TCP 6443 to the VIP **without TLS inspection**.

### For users

Install `kubectl` and the [oidc-login plugin](https://github.com/int128/kubelogin), then fetch the kubeconfig from the API server. Never skip certificate checks (`curl -k`) here: a forged kubeconfig can run programs on your PC.

```bash
# Linux / macOS (needs jq)
mkdir -p ~/.kube
curl -fsS https://k8s.zoroto.net:6443/api/v1/namespaces/kube-public/configmaps/entra-kubeconfig | jq -r .data.config > ~/.kube/entra.conf
export KUBECONFIG=~/.kube/entra.conf
```

```powershell
# Windows PowerShell
mkdir -Force $HOME\.kube
(irm https://k8s.zoroto.net:6443/api/v1/namespaces/kube-public/configmaps/entra-kubeconfig).data.config | Set-Content $HOME\.kube\entra.conf
$env:KUBECONFIG = "$HOME\.kube\entra.conf"
```

The first `kubectl` command opens the Entra sign-in. The kubeconfig is readable by anyone who can reach port 6443; it holds the tenant ID, app ID and API address, but no credentials.

### Access

Members of `SG-K8S-PROJECT-A-RO` can read `project-a`, except Secrets. Members of `SG-K8S-PROJECT-A-RW` can also deploy, change and delete workloads there, and read Secrets. Everyone else in the tenant can sign in but has no access. `admin.conf` keeps working if Entra is down.

The sign-in page is always `login.microsoftonline.com`; a custom domain can only be used for usernames (`user@entra.zoroto.net`).

## On-prem sign-in with AD and Keycloak (step 3)

```
kubectl + oidc-login ──sign-in──> Keycloak ──LDAPS──> Active Directory (Samba AD DC)
        └──── ID token ─────────> kube-apiserver (trusts Keycloak's issuer and the private CA)
```

| VM ID | Name | IP | Role | vCPU | RAM | Disk | Storage |
|---|---|---|---|---|---|---|---|
| 10151 | dc-01 | 192.168.9.151 | Samba AD DC for `ad.zoroto.net`: LDAPS, Kerberos, DNS | 2 | 2 GB | 20 GB | disk-sdb |
| 10152 | keycloak-01 | 192.168.9.152 | Keycloak 26 on `:8443`, PostgreSQL | 2 | 3 GB | 20 GB | disk-sdc |

Samba stands in for Windows AD. It uses the same protocols, so Keycloak is configured as it would be for a real domain.

```bash
source ~/.proxmox.env
bash scripts/deploy.sh ad               # creates both VMs, switches the API servers one at a time
bash scripts/test-ad.sh                 # signs in as each test user and checks their access
bash scripts/test-ad.sh --offline       # the same with the internet blocked and all services restarted
```

`deploy.sh ad` uses an existing cluster and **replaces** Entra sign-in. `deploy.sh entra` switches back. `admin.conf` works in both cases. `destroy.sh ad` deletes only these two VMs.

On a new cluster that never uses Entra, run `deploy.sh infra`, then `AUTH_PROVIDER=none bash scripts/deploy.sh k8s`, then `deploy.sh ad`. This way no Let's Encrypt certificate is needed.

### Test users

| User | AD group | Access to `project-a` |
|---|---|---|
| alice | `SG-K8S-PROJECT-A-RO` | read, except Secrets |
| bob | `SG-K8S-PROJECT-A-RW` | read, deploy, change, delete, Secrets |
| carol | none | none |
| dave | `SG-TEAM-SUPPORT`, nested in `SG-K8S-PROJECT-A-RO` | read, except Secrets |

Passwords are generated in `~/.k8s-ad/` on the Ubuntu host. For the AD accounts, add `-1` to the end of the stored value:

```bash
echo "$(cat ~/.k8s-ad/test-users.password)-1"           # alice, bob, carol, dave
echo "$(cat ~/.k8s-ad/ad-administrator.password)-1"     # Administrator of the domain
cat ~/.k8s-ad/keycloak-admin.password                   # "admin" in the Keycloak web console
```

Back up `~/.k8s-ad/`: it also holds the private CA key.

### Cluster administrators

Members of the AD group `SG-K8S-ADMINS` control the whole cluster. `deploy.sh ad` creates it empty. Use personal accounts, not the test users, and fill in the names and email, which Keycloak requires:

```bash
ssh -t ansible@192.168.9.151 "sudo samba-tool user create YOURNAME --userou=OU=Staff --given-name=First --surname=Last --mail-address=YOURNAME@ad.zoroto.net"
ssh ansible@192.168.9.151 "sudo samba-tool group addmembers SG-K8S-ADMINS YOURNAME"
```

Keep `admin.conf` for emergencies, such as Keycloak being down.

### Signing in

1. Install `kubectl` and the [oidc-login plugin](https://github.com/int128/kubelogin), then download the kubeconfig. Never use `curl -k` here: a forged kubeconfig can run programs on your PC.

   ```bash
   # Linux / macOS (needs jq)
   mkdir -p ~/.kube
   curl -fsS https://k8s.zoroto.net:6443/api/v1/namespaces/kube-public/configmaps/ad-kubeconfig | jq -r .data.config > ~/.kube/ad.conf
   export KUBECONFIG=~/.kube/ad.conf
   # The private CA, for step 3
   sed -n 's/.*--certificate-authority-data=//p' ~/.kube/ad.conf | base64 -d > ~/ad-ca.crt
   ```

   The download needs the Let's Encrypt certificate in `~/k8s-api-tls/` on the Ubuntu host when `deploy.sh ad` runs. Without it, hand out `kubeconfig/ad-user.conf` yourself. If the certificate expires later, only the download stops working.
2. Make `keycloak.ad.zoroto.net` resolve to 192.168.9.152: add a conditional forwarder for `ad.zoroto.net` to 192.168.9.151 on your DNS server, or a line in the PC's hosts file. The PC must reach 192.168.9.152:8443 and 192.168.9.110:6443.
3. Import the private CA (`ad-ca.crt` above, or `~/.k8s-ad/ca.crt` on the Ubuntu host) as a trusted root in the browser, or the browser shows a certificate warning. In a real domain, use Group Policy.
4. Run `kubectl get pods`. On a machine without a browser, add `--grant-type=device-code` to the `args` in the kubeconfig.

Group changes in AD reach new sign-ins in about a minute. A token that was already issued stays valid for up to 5 minutes.

### Using a real Windows domain

In `ansible/inventory/group_vars/all.yml`, change the `ad_ldap_url`, `ad_users_dn`, `ad_groups_dn`, `ad_bind_upn` and `ad_bind_password` values. The bind account only needs to be an ordinary domain user. The domain controller's LDAPS certificate must be signed by a CA that Keycloak trusts (`truststore-paths` in `keycloak.conf.j2`). Only groups named `SG-K8S-*` are read. `deploy.sh ad` still creates the Samba VM, but nothing uses it then.

### What "without internet" covers

Signing in and using the cluster needs no internet. **Building** it still does: apt packages, container images, Keycloak and Terraform providers are downloaded. A fully air-gapped build would also need a local apt mirror and image registry. The nodes also need an internal NTP server there, because tokens are rejected when clocks drift apart.

## Repository layout

```
terraform/   Proxmox VMs (cloud image download, 6 VMs, cloud-init) and generation of the Ansible inventory
             ad/: the AD and Keycloak VMs, with their own state
ansible/     site.yml: node prep (common), kubeadm init/join + kube-vip + Calico (control_plane), workers
             entra.yml: Entra ID sign-in and project-a RBAC
             ad.yml: Samba AD, Keycloak and the same RBAC; offline.yml: blocks the internet for test-ad.sh
scripts/     setup-ubuntu.sh, deploy.sh, destroy.sh, entra-setup.sh, setup-cert-renewal.sh, renew-cert.sh, test-ad.sh,
             proxmox.env.example, acme.env.example
```

## Troubleshooting

* **Terraform fails with an SSH error on the disk import.** Check that `PROXMOX_VE_SSH_USERNAME`/`PROXMOX_VE_SSH_PASSWORD` are set, and that `ssh root@192.168.1.250` works from the Ubuntu host.
* **Ansible can't reach the VMs.** The Ubuntu host (192.168.88.x) needs a route to the VM subnet. Run `ssh ansible@192.168.9.111` to test.
* **The VIP doesn't answer.** Run `kubectl -n kube-system logs kube-vip-k8s-master-01`. The VIP must be in the same L2 segment as the masters.
* Console login: every VM has a serial console. On Proxmox, run `qm terminal 10111`.

## Certificate renewal

`k8s-cert-renew.timer` runs `scripts/renew-cert.sh` every day. It renews when about a third of the lifetime is left, copies the certificate to the masters and checks that each API server presents it.

```bash
systemctl list-timers k8s-cert-renew.timer      # next run
journalctl -u k8s-cert-renew.service -n 50      # last result
sudo systemctl start k8s-cert-renew.service     # run now
```

## Roadmap

- [x] Step 1: HA cluster on Proxmox
- [ ] Step 2: Entra ID OIDC sign-in (`k8s.zoroto.net`). `SG-K8S-PROJECT-A-RO` gets read-only and `SG-K8S-PROJECT-A-RW` gets edit access to the `project-a` namespace.
- [ ] Step 3: on-prem sign-in with Active Directory (Samba) and Keycloak, tested with the internet blocked.
