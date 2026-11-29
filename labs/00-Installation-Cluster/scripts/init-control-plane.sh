#!/bin/bash
# ==============================================================================
# Initialisation du Control Plane Kubernetes avec kubeadm & Calico CNI
# À exécuter sur le nœud k8s-control en tant qu'utilisateur ubuntu
# ==============================================================================
set -euo pipefail

# IP publique (Elastic IP) lue dans les métadonnées EC2 (IMDSv2) : elle est ajoutée au certificat
# de l'API Server pour que kubectl puisse la joindre depuis le poste du stagiaire.
IMDS_TOKEN=$(curl -fsS -X PUT "http://169.254.169.254/latest/api/token" -H "X-aws-ec2-metadata-token-ttl-seconds: 300")
PUBLIC_IP=$(curl -fsS -H "X-aws-ec2-metadata-token: ${IMDS_TOKEN}" http://169.254.169.254/latest/meta-data/public-ipv4)

echo "==> [1/4] Initialisation de kubeadm (CIDR Pods: 192.168.0.0/16 pour Calico, SAN: ${PUBLIC_IP})"
# Relançable : si le control plane existe déjà (relance après un échec de Calico), on passe à la suite.
if sudo test -f /etc/kubernetes/admin.conf; then
  echo "    control plane déjà initialisé : étape sautée"
else
  sudo kubeadm init --pod-network-cidr=192.168.0.0/16 --apiserver-cert-extra-sans="${PUBLIC_IP}"
fi

echo "==> [2/4] Configuration des accès kubectl pour l'utilisateur ubuntu"
mkdir -p "$HOME/.kube"
sudo cp -f /etc/kubernetes/admin.conf "$HOME/.kube/config"
sudo chown "$(id -u)":"$(id -g)" "$HOME/.kube/config"

echo "==> [3/4] Déploiement de Calico CNI v3.28.2 (indispensable pour les NetworkPolicies)"
CALICO_VERSION="v3.28.2"
# --server-side : le manifeste de l'opérateur dépasse la taille d'annotation d'un apply classique ;
# apply (et non create) rend l'étape relançable.
kubectl apply --server-side --force-conflicts -f "https://raw.githubusercontent.com/projectcalico/calico/${CALICO_VERSION}/manifests/tigera-operator.yaml"
# Attendre que l'API connaisse les types de l'opérateur avant de créer l'objet Installation
kubectl wait --for condition=established --timeout=180s \
  crd/installations.operator.tigera.io crd/apiservers.operator.tigera.io
# Sur AWS VPC, l'encapsulation VXLAN doit être active entre toutes les instances (VXLAN Always et non VXLANCrossSubnet)
# pour que le trafic réseau inter-noeuds ne soit pas bloqué par le contrôle source/dest d'AWS.
curl -fsSL "https://raw.githubusercontent.com/projectcalico/calico/${CALICO_VERSION}/manifests/custom-resources.yaml" \
  | sed 's/encapsulation: VXLANCrossSubnet/encapsulation: VXLAN/' \
  | kubectl apply -f -

echo "==> [4/4] Génération de la commande de jonction pour les workers"
echo "------------------------------------------------------------------"
echo "Exécutez la commande suivante avec 'sudo' sur chaque worker (k8s-worker-1 et k8s-worker-2) :"
echo ""
sudo kubeadm token create --print-join-command
echo "------------------------------------------------------------------"
echo "Vérifiez ensuite l'état des nœuds avec : kubectl get nodes -w"
