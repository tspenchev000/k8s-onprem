# k8s-onprem

HA Kubernetes on Proxmox (Terraform + Ansible), with sign-in through Entra ID or through on-prem AD + Keycloak.
`README.md` is the user documentation. This file is the state of the work and what isn't obvious from the code.

**This repo is public.** Never commit passwords, private keys, certificates, `*.env`, `terraform.tfvars`, Terraform state or kubeconfigs.

## Status (2026-12-21)

| Step | State |
|---|---|
| 1. Cluster: 3 masters, 3 workers, kube-vip, Calico | Worked on Proxmox (2026-12-19) |
| 2. Entra ID sign-in, `project-a` RBAC | Worked on Proxmox with the old domain. The read-write group was never confirmed. |
| 3. Samba AD + Keycloak (`deploy.sh ad`) | Tested in local containers only, including `test-ad.sh --offline` |
| Move to `zone21.zoroto.net` with one wildcard certificate | AD tested in containers with a fake CA. Entra: settings and syntax checked only |

Next: the owner destroys everything and rebuilds from scratch with the new domain. Ask how that went, then update this table and the README roadmap.

## Layout and flow

* Everything runs from an Ubuntu host through `scripts/deploy.sh [all|infra|k8s|entra|ad|cert]`. It isn't run from the PC where the code is edited, so changes must be pushed and pulled there.
* All settings are in `ansible/inventory/group_vars/all.yml`. VM sizes and addresses are in `terraform/variables.tf` and `terraform/ad/variables.tf`.
* `terraform/ad` has its own state, so the AD VMs never affect the cluster.
* One sign-in method is active at a time. `deploy.sh` remembers it in `ansible/inventory/auth_provider` (not in git).

## Decisions

* `base_domain` is `zone21.zoroto.net`. The wildcard certificate covers one level, so names must be directly under it: `k8s`, `key-ad`, `dc-01`.
* The owner issues the certificate by hand and keeps it in `~/k8s-api-tls/` on the Ubuntu host as `star.<domain>.fullchain.pem` and `star.<domain>.privkey.pem`. The repo doesn't issue certificates; `deploy.sh cert` only distributes them.
* The same certificate serves the API (by SNI), Keycloak and LDAPS. There is no private CA. Connections to the API by IP keep the kubeadm certificate.
* The AD domain is `zone21.zoroto.net` itself. It can't be renamed: `deploy.sh ad` stops if the DC holds another domain.
* The Entra issuer is always `login.microsoftonline.com`; the custom domain is only for usernames.
* Users fetch their kubeconfig from the API server (ConfigMap in `kube-public`), not from a web page.
* kube-vip was chosen over keepalived.
* RBAC uses groups: `SG-K8S-PROJECT-A-RO`, `SG-K8S-PROJECT-A-RW`, and `SG-K8S-ADMINS` (AD only, cluster-admin, created empty).

## Pitfalls

* Changing cloud-init values such as `dns_domain` makes `deploy.sh infra` change all running VMs, possibly rebooting them together.
* The realm is imported from `realm.json.j2` and replaced on every change. Edits in the Keycloak console are lost.
* `kubeadm init phase control-plane apiserver` restarts the API server, so playbooks that use it run with `serial: 1`.

## Conventions

* LF line endings. Simple English in comments and docs; comments explain why.
* Before committing: `bash -n scripts/*.sh`, and `ansible-playbook --syntax-check` for changed playbooks.
* AD changes can be tested without Proxmox: systemd containers for the DC and Keycloak, a `kindest/node` container as a master, Ansible's docker connection, and a fake CA in every trust store.
* Work goes directly to `main`. Commit and push only when asked.
