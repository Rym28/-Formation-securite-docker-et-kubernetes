#!/usr/bin/env bash
# ==============================================================================
# Atelier 13 — Prérequis hors cluster (à lancer sur bootstrap)
# ------------------------------------------------------------------------------
# Trivy en version épinglée, vérifié par empreinte SHA-256 : un scanner téléchargé
# sans vérification est lui-même un risque de chaîne d'approvisionnement.
# Relançable : un outil déjà présent dans la bonne version est sauté.
# Usage : bash scripts/starter/01-installer-prerequis.sh
# ==============================================================================
set -euo pipefail

TRIVY_VERSION=0.76.2
OUTILS="$HOME/outils"

echo "==> Outils de base attendus sur bootstrap (installés à l'atelier 00)"
manque=0
for outil in kubectl helm docker curl git terraform ssh; do
  if command -v "$outil" >/dev/null 2>&1; then
    echo "    $outil : présent"
  else
    echo "    $outil : ABSENT"
    manque=1
  fi
done
if [ "$manque" -ne 0 ]; then
  echo "ERREUR : un outil de base manque. L'instance bootstrap de l'atelier 00 les fournit tous :" >&2
  echo "         vérifie que tu travailles bien sur bootstrap (et pas sur un nœud du cluster)." >&2
  exit 1
fi
docker info >/dev/null 2>&1 || { echo "ERREUR : Docker ne répond pas (groupe docker ? relance ta session)." >&2; exit 1; }

echo "==> Paquets Ubuntu de l'atelier (jq, openssl, column)"
paquets=()
command -v jq >/dev/null 2>&1 || paquets+=(jq)
command -v openssl >/dev/null 2>&1 || paquets+=(openssl)
command -v column >/dev/null 2>&1 || paquets+=(bsdextrautils)
if [ "${#paquets[@]}" -eq 0 ]; then
  echo "    déjà installés"
else
  sudo apt-get update -qq
  sudo apt-get install -y -qq "${paquets[@]}" >/dev/null
  echo "    installés : ${paquets[*]}"
fi

echo "==> Trivy ${TRIVY_VERSION}"
if trivy --version 2>/dev/null | grep -q "Version: ${TRIVY_VERSION}$"; then
  echo "    déjà installé"
else
  mkdir -p "$OUTILS" && cd "$OUTILS"
  curl -sSLO "https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz"
  curl -sSLO "https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/trivy_${TRIVY_VERSION}_checksums.txt"
  grep " trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz$" "trivy_${TRIVY_VERSION}_checksums.txt" | sha256sum -c -
  tar -xzf "trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz" trivy
  sudo install -m 0755 trivy /usr/local/bin/trivy
  rm -f trivy
fi

echo "==> Ingress Controller du cluster (Traefik, installé à l'atelier 00)"
if ! kubectl get nodes >/dev/null 2>&1; then
  echo "ERREUR : cluster injoignable depuis bootstrap : vérifie le kubeconfig (atelier 00)." >&2
  exit 1
fi
if kubectl get pods -n traefik -l app.kubernetes.io/name=traefik --no-headers 2>/dev/null | grep -q Running; then
  echo "    contrôleur Traefik Running (NodePort HTTP 30080)"
else
  echo "ERREUR : aucun pod Traefik Running dans le namespace traefik." >&2
  echo "         Relance la création du cluster (atelier 00) : elle installe l'Ingress Controller." >&2
  exit 1
fi

echo "==> Versions"
kubectl version --client 2>/dev/null | sed -n 1p
helm version --short
docker version --format 'Docker {{.Server.Version}}'
trivy --version | sed -n 1p
jq --version

echo "==> Prérequis de l'atelier 13 installés. Lance maintenant 02-preparer-environnement.sh."
