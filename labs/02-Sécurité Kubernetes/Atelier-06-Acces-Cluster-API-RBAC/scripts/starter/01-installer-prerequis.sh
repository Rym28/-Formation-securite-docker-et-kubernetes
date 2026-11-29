#!/usr/bin/env bash
# ==============================================================================
# Atelier 06 — Prérequis (machine de lab bootstrap)
# ------------------------------------------------------------------------------
# Cet atelier n'a besoin d'aucun scanner : seulement des outils de base.
#   - vérifie que kubectl, helm, curl, ssh, base64, awk et sed sont présents
#     (installés par l'atelier 00) ; Docker n'est pas utilisé ici ;
#   - installe jq et openssl s'ils manquent (paquets Ubuntu) ;
#   - vérifie l'accès au cluster.
# Relançable sans effet de bord.
# Usage : bash scripts/starter/01-installer-prerequis.sh
# ==============================================================================
set -euo pipefail

MANQUANTS=()

echo "==> Paquets Ubuntu nécessaires (jq, openssl)"
A_INSTALLER=()
for p in jq openssl; do
  if command -v "$p" >/dev/null 2>&1; then
    echo "    $p : déjà installé"
  else
    A_INSTALLER+=("$p")
  fi
done
if [ "${#A_INSTALLER[@]}" -gt 0 ]; then
  echo "    installation : ${A_INSTALLER[*]}"
  sudo apt-get update -qq
  sudo apt-get install -y -qq "${A_INSTALLER[@]}" >/dev/null
fi

echo "==> Outils de base attendus (installés par l'atelier 00)"
for outil in kubectl helm curl ssh base64 awk sed; do
  if command -v "$outil" >/dev/null 2>&1; then
    echo "    $outil : OK"
  else
    echo "    $outil : ABSENT"
    MANQUANTS+=("$outil")
  fi
done
if [ "${#MANQUANTS[@]}" -gt 0 ]; then
  echo "ERREUR : outil(s) manquant(s) : ${MANQUANTS[*]}." >&2
  echo "         Ils sont installés par l'atelier 00 sur bootstrap : préviens le formateur." >&2
  exit 1
fi

echo "==> Versions"
kubectl version --client | sed -n 1p
helm version --short
jq --version
openssl version

if ! helm version --short | grep -q '^v3\.'; then
  echo "ERREUR : Helm 3 est attendu." >&2
  exit 1
fi

echo "==> Accès au cluster"
if ! kubectl get nodes >/dev/null 2>&1; then
  echo "ERREUR : kubectl ne joint pas le cluster (kubeconfig absent ou cluster arrêté)." >&2
  echo "         Vérifie que les 3 nœuds de l'atelier 00 sont démarrés." >&2
  exit 1
fi
kubectl get nodes

echo "==> Ingress Controller Traefik (installé par l'atelier 00)"
if kubectl get pods -n traefik -l app.kubernetes.io/name=traefik --no-headers 2>/dev/null | grep -q Running; then
  echo "    contrôleur Traefik : Running"
else
  echo "    ⚠️  aucun pod Traefik en Running dans le namespace traefik :"
  echo "       l'accès par l'Ingress (campus_ingress) ne marchera pas ; campus_pf reste disponible."
  echo "       Pour le rétablir, relance la création du cluster (atelier 00)."
fi

echo
echo "==> Prérequis de l'atelier 06 en place. Lance maintenant :"
echo "    bash scripts/starter/02-preparer-environnement.sh"
