#!/usr/bin/env bash
# One-time setup of the Ubuntu automation host (run as the 'ansible' user, needs sudo).
# Installs: terraform, ansible, kubectl, helm, git, jq + creates an SSH key if missing.
set -euo pipefail

K8S_MINOR="${K8S_MINOR:-v1.37}"

sudo apt-get update
sudo apt-get install -y curl gpg git jq unzip software-properties-common lsb-release
sudo apt-get install -y iputils-ping bind9-dnsutils

# Terraform (HashiCorp apt repo)
if ! command -v terraform >/dev/null; then
  curl -fsSL https://apt.releases.hashicorp.com/gpg | sudo gpg --dearmor -o /usr/share/keyrings/hashicorp.gpg
  echo "deb [signed-by=/usr/share/keyrings/hashicorp.gpg] https://apt.releases.hashicorp.com $(lsb_release -cs) main" \
    | sudo tee /etc/apt/sources.list.d/hashicorp.list >/dev/null
fi

# kubectl (pkgs.k8s.io)
if ! command -v kubectl >/dev/null; then
  sudo mkdir -p /etc/apt/keyrings
  curl -fsSL "https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/deb/Release.key" \
    | sudo gpg --dearmor --yes -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
  echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/deb/ /" \
    | sudo tee /etc/apt/sources.list.d/kubernetes.list >/dev/null
fi

sudo apt-get update
sudo apt-get install -y terraform ansible kubectl

# Helm (handy for step 2 and later)
if ! command -v helm >/dev/null; then
  curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
fi

# SSH key that Terraform injects into the VMs
[[ -f ~/.ssh/id_ed25519 ]] || ssh-keygen -t ed25519 -N "" -f ~/.ssh/id_ed25519 -C "ansible@k8s-onprem"

echo
terraform version | head -1
ansible --version | head -1
kubectl version --client
echo "Done."
