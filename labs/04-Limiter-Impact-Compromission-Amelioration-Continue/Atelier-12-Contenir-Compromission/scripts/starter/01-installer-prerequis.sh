#!/usr/bin/env bash
# ==============================================================================
# Atelier 12 — Prérequis hors cluster (à lancer sur bootstrap)
# ------------------------------------------------------------------------------
# Cet atelier n'utilise que kubectl, Helm, curl, jq et openssl.
# Relançable : un outil déjà présent est sauté.
# Usage : bash scripts/starter/01-installer-prerequis.sh
# ==============================================================================
set -euo pipefail

echo "==> Outils de base attendus sur bootstrap (installés à l'atelier 00)"
manque=0
for outil in kubectl helm curl git; do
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

echo "==> Paquets Ubuntu de l'atelier (jq, openssl)"
paquets=()
command -v jq >/dev/null 2>&1 || paquets+=(jq)
command -v openssl >/dev/null 2>&1 || paquets+=(openssl)
if [ "${#paquets[@]}" -eq 0 ]; then
  echo "    déjà installés"
else
  sudo apt-get update -qq
  sudo apt-get install -y -qq "${paquets[@]}" >/dev/null
  echo "    installés : ${paquets[*]}"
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
jq --version
openssl version

echo "==> Prérequis de l'atelier 12 installés. Lance maintenant 02-preparer-environnement.sh."
