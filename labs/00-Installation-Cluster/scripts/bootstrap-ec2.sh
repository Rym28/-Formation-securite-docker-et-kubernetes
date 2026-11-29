#!/bin/bash
# ==============================================================================
# Poste de travail « bootstrap » sur AWS Academy (EC2 Ubuntu 24.04)
#
# Remplace l'installation des outils sur votre PC : cette instance reçoit
# Docker, Minikube, kubectl v1.30, Terraform, AWS CLI v2 et Helm, clone le
# dépôt de la formation, puis lance create-cluster.sh pour monter le cluster
# kubeadm (k8s-control + 2 workers).
#
# Identifiants AWS : aucun à copier. L'instance doit porter le rôle IAM
# « LabInstanceProfile » du Learner Lab ; AWS CLI et Terraform l'utilisent
# automatiquement.
#
# Lancement : automatique au premier démarrage (User Data posé par launch-bootstrap.sh, Atelier 01, exercice 2).
# Relançable à la main sur l'instance :
#   sudo bash ~/formation/labs/00-Installation-Cluster/scripts/bootstrap-ec2.sh
#
# Variables facultatives :
#   AUTO_CREATE_CLUSTER=0   installe les outils sans créer le cluster
# ==============================================================================
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "À lancer avec sudo." >&2; exit 1; }

USER_NAME="ubuntu"
USER_HOME="/home/${USER_NAME}"
REPO_URL="https://github.com/Rym28/-Formation-securite-docker-et-kubernetes.git"
REPO_DIR="${USER_HOME}/formation"
LAB_DIR="${REPO_DIR}/labs/00-Installation-Cluster"
K8S_MINOR="v1.30"
AUTO_CREATE_CLUSTER="${AUTO_CREATE_CLUSTER:-1}"
LOG="/var/log/bootstrap-ec2.log"

exec > >(tee -a "$LOG") 2>&1
export DEBIAN_FRONTEND=noninteractive

step() { printf '\n==> [%s/7] %s\n' "$1" "$2"; }

case "$(uname -m)" in
  x86_64) ARCH=amd64; AWS_ARCH=x86_64 ;;
  aarch64) ARCH=arm64; AWS_ARCH=aarch64 ;;
  *) echo "Architecture non prise en charge : $(uname -m)" >&2; exit 1 ;;
esac

# Métadonnées EC2 (IMDSv2)
imds() {
  local token
  token=$(curl -fsS -X PUT "http://169.254.169.254/latest/api/token" -H "X-aws-ec2-metadata-token-ttl-seconds: 300")
  curl -fsS -H "X-aws-ec2-metadata-token: ${token}" "http://169.254.169.254/latest/meta-data/$1"
}
REGION="$(imds placement/region || echo us-east-1)"

# ------------------------------------------------------------------------------
step 1 "Paquets de base"
# ------------------------------------------------------------------------------
hostnamectl set-hostname bootstrap
apt-get update -y
apt-get install -y ca-certificates curl gnupg lsb-release unzip jq git bash-completion openssh-client
install -m 0755 -d /etc/apt/keyrings
CODENAME="$(lsb_release -cs)"

# ------------------------------------------------------------------------------
step 2 "Docker Engine (driver de Minikube)"
# ------------------------------------------------------------------------------
if ! command -v docker >/dev/null; then
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor --yes -o /etc/apt/keyrings/docker.gpg
  echo "deb [arch=${ARCH} signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu ${CODENAME} stable" \
    >/etc/apt/sources.list.d/docker.list
  apt-get update -y
  apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
fi
systemctl enable --now docker
usermod -aG docker "$USER_NAME"

# ------------------------------------------------------------------------------
step 3 "kubectl ${K8S_MINOR}, Terraform, AWS CLI v2"
# ------------------------------------------------------------------------------
curl -fsSL "https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/deb/Release.key" | gpg --dearmor --yes -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/deb/ /" \
  >/etc/apt/sources.list.d/kubernetes.list

curl -fsSL https://apt.releases.hashicorp.com/gpg | gpg --dearmor --yes -o /etc/apt/keyrings/hashicorp.gpg
echo "deb [arch=${ARCH} signed-by=/etc/apt/keyrings/hashicorp.gpg] https://apt.releases.hashicorp.com ${CODENAME} main" \
  >/etc/apt/sources.list.d/hashicorp.list

apt-get update -y
apt-get install -y kubectl terraform

if ! command -v aws >/dev/null; then
  tmp="$(mktemp -d)"
  curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-${AWS_ARCH}.zip" -o "${tmp}/awscliv2.zip"
  unzip -q "${tmp}/awscliv2.zip" -d "$tmp"
  "${tmp}/aws/install" --update
  rm -rf "$tmp"
fi

# ------------------------------------------------------------------------------
step 4 "Minikube et Helm"
# ------------------------------------------------------------------------------
if ! command -v minikube >/dev/null; then
  curl -fsSL "https://storage.googleapis.com/minikube/releases/latest/minikube-linux-${ARCH}" -o /tmp/minikube
  install -m 0755 /tmp/minikube /usr/local/bin/minikube
  rm -f /tmp/minikube
fi
if ! command -v helm >/dev/null; then
  curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
fi

# ------------------------------------------------------------------------------
step 5 "Dépôt de la formation et environnement de l'utilisateur ${USER_NAME}"
# ------------------------------------------------------------------------------
if [ ! -d "${REPO_DIR}/.git" ]; then
  git clone --depth 1 "$REPO_URL" "$REPO_DIR"
fi
ln -sfn "${REPO_DIR}/labs" "${USER_HOME}/labs"

mkdir -p "${USER_HOME}/.aws" "${USER_HOME}/.kube"
cat >"${USER_HOME}/.aws/config" <<EOF
[default]
region = ${REGION}
EOF

# Bloc idempotent dans ~/.bashrc : complétion, alias k
if ! grep -q "# >>> formation-xw335 >>>" "${USER_HOME}/.bashrc"; then
  cat >>"${USER_HOME}/.bashrc" <<'EOF'
# >>> formation-xw335 >>>
source <(kubectl completion bash)
source <(minikube completion bash 2>/dev/null)
alias k=kubectl
complete -o default -F __start_kubectl k
complete -C "$(command -v aws_completer)" aws
# <<< formation-xw335 <<<
EOF
fi
chown -R "${USER_NAME}:${USER_NAME}" "$REPO_DIR" "${USER_HOME}/.aws" "${USER_HOME}/.kube" "${USER_HOME}/.bashrc"
chown -h "${USER_NAME}:${USER_NAME}" "${USER_HOME}/labs"

# Commandes courtes : cluster-create, cluster-stop, cluster-destroy
cat >/usr/local/bin/cluster-create <<EOF
#!/bin/bash
# Crée ou redémarre le cluster kubeadm, puis fusionne son kubeconfig dans ~/.kube/config
set -euo pipefail
bash "${LAB_DIR}/scripts/create-cluster.sh" --region "\${1:-${REGION}}"
NEW="${LAB_DIR}/terraform/kubeconfig.yaml"
mkdir -p "\$HOME/.kube"
if [ -f "\$HOME/.kube/config" ]; then
  KUBECONFIG="\$NEW:\$HOME/.kube/config" kubectl config view --flatten >"\$HOME/.kube/config.new"
  mv "\$HOME/.kube/config.new" "\$HOME/.kube/config"
else
  cp "\$NEW" "\$HOME/.kube/config"
fi
chmod 600 "\$HOME/.kube/config"
kubectl config use-context kubernetes-admin@kubernetes >/dev/null
echo ""
echo "kubectl pointe sur le cluster kubeadm (contexte kubernetes-admin@kubernetes)."
EOF
cat >/usr/local/bin/cluster-stop <<EOF
#!/bin/bash
# Arrête les 3 nœuds du cluster ; avec --all, arrête aussi cette instance bootstrap
set -euo pipefail
bash "${LAB_DIR}/scripts/stop-session.sh"
if [ "\${1:-}" = "--all" ]; then
  echo "Arrêt de l'instance bootstrap dans 1 minute (le matin, relancez launch-bootstrap.sh dans CloudShell)."
  sudo shutdown -h +1
fi
EOF
cat >/usr/local/bin/cluster-destroy <<EOF
#!/bin/bash
# Supprime définitivement les 3 nœuds (terraform destroy). L'instance bootstrap reste à supprimer dans la console.
set -euo pipefail
bash "${LAB_DIR}/scripts/destroy-cluster.sh" "\$@"
EOF
chmod 0755 /usr/local/bin/cluster-create /usr/local/bin/cluster-stop /usr/local/bin/cluster-destroy

# ------------------------------------------------------------------------------
step 6 "Vérification des outils et du rôle IAM"
# ------------------------------------------------------------------------------
docker --version
kubectl version --client | sed -n 1p
minikube version --short
terraform version | sed -n 1p
aws --version
helm version --short

ROLE="$(imds iam/security-credentials/ 2>/dev/null || true)"
if [ -z "$ROLE" ]; then
  echo ""
  echo "ATTENTION : aucun rôle IAM n'est attaché à cette instance."
  echo "  Console EC2 > bootstrap > Actions > Sécurité > Modifier le rôle IAM > LabInstanceProfile,"
  echo "  puis lancez dans CloudShell : bootstrap cluster-create"
  AUTO_CREATE_CLUSTER=0
else
  echo "Rôle IAM détecté : ${ROLE}"
fi

# ------------------------------------------------------------------------------
step 7 "Création du cluster kubeadm (environ 10 minutes)"
# ------------------------------------------------------------------------------
if [ "$AUTO_CREATE_CLUSTER" = "1" ]; then
  su - "$USER_NAME" -c "cluster-create ${REGION}" \
    || echo "La création du cluster a échoué : relancez dans CloudShell « bootstrap cluster-create » (étapes déjà faites sautées)."
else
  echo "Création automatique désactivée : lancez dans CloudShell « bootstrap cluster-create »."
fi

echo ""
echo "==> Instance bootstrap prête. Journal complet : ${LOG}"
