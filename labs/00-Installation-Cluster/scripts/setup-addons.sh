#!/bin/bash
# ==============================================================================
# Installation des composants additionnels de formation
# À exécuter sur k8s-control une fois que tous les nœuds sont en état 'Ready'
# ==============================================================================
set -euo pipefail

echo "==> [1/4] Installation de Helm 3"
curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash

echo "==> [2/4] Configuration de l'autocomplétion kubectl et des alias utiles"
if ! grep -q "kubectl completion bash" ~/.bashrc; then
  cat <<'EOF' >>~/.bashrc

# Kubernetes aliases and completion
source <(kubectl completion bash)
alias k=kubectl
complete -o default -F __start_kubectl k
alias kgp="kubectl get pods"
alias kgs="kubectl get svc"
alias kgn="kubectl get nodes"
EOF
fi

echo "==> [3/4] Déploiement de Rancher local-path-provisioner (StorageClass par défaut)"
kubectl apply -f https://raw.githubusercontent.com/rancher/local-path-provisioner/v0.0.30/deploy/local-path-storage.yaml
kubectl patch storageclass local-path -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}'

echo "==> [4/4] Déploiement de l'Ingress Controller Traefik (NodePort 30080/30443)"
# Version épinglée : Traefik v3.7.20 (chart 42.4.3), compatible Kubernetes >= 1.30.
# Traefik remplace ingress-nginx, dont la maintenance a cessé en mars 2026.
# Namespace 'traefik' : les NetworkPolicies des ateliers n'autorisent l'entrée
# du frontend que depuis ce namespace. IngressClass 'traefik' par défaut.
TRAEFIK_CHART_VERSION="42.4.3"
helm repo add traefik https://traefik.github.io/charts --force-update >/dev/null
helm repo update traefik >/dev/null
helm upgrade --install traefik traefik/traefik \
  --version "${TRAEFIK_CHART_VERSION}" \
  --namespace traefik --create-namespace \
  --set deployment.replicas=1 \
  --set ingressClass.enabled=true \
  --set ingressClass.isDefaultClass=true \
  --set ingressClass.name=traefik \
  --set service.spec.type=NodePort \
  --set ports.web.nodePort=30080 \
  --set ports.websecure.nodePort=30443 \
  --set resources.requests.cpu=100m \
  --set resources.requests.memory=128Mi \
  --set resources.limits.memory=256Mi \
  --wait --timeout 5m
kubectl rollout status deployment/traefik -n traefik --timeout=180s

# Metrics-Server n'est volontairement pas installé ici : il est déployé par les ateliers qui en ont besoin.

echo "------------------------------------------------------------------"
echo "Addons installés avec succès ! Vérification avec 'kubectl get pods -A'"

