#!/usr/bin/env bash
# ==============================================================================
# Atelier 10 — Prérequis (machine de lab bootstrap)
# ------------------------------------------------------------------------------
# Cet atelier n'a besoin d'aucun scanner : Loki, kube-prometheus-stack et
# event-exporter s'installent DANS le cluster pendant les exercices (Helm).
#   - vérifie kubectl, helm, curl et ssh (installés par l'atelier 00) ;
#   - installe jq (lecture des réponses JSON) et openssl (mot de passe Grafana)
#     s'ils manquent ;
#   - vérifie l'accès au cluster et la présence de la clé SSH des nœuds
#     (Exercice 3 : audit logs sur k8s-control).
# Relançable sans effet de bord.
# Usage : bash scripts/starter/01-installer-prerequis.sh
# ==============================================================================
set -euo pipefail

STARTER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORMATION="$(cd "$STARTER/../../../../.." && pwd)"
die() { echo "ERREUR : $*" >&2; exit 1; }

echo "==> Outils de base attendus (installés par l'atelier 00)"
MANQUANTS=()
for outil in kubectl helm curl ssh; do
  if command -v "$outil" >/dev/null 2>&1; then echo "    $outil : OK"; else echo "    $outil : ABSENT"; MANQUANTS+=("$outil"); fi
done
[ "${#MANQUANTS[@]}" -eq 0 ] || die "outil(s) manquant(s) : ${MANQUANTS[*]}. Ils sont installés par l'atelier 00 sur bootstrap : préviens le formateur."
helm version --short | grep -q '^v3\.' || die "Helm 3 est attendu (trouvé : $(helm version --short))."

echo "==> Paquets Ubuntu nécessaires (jq, openssl)"
A_INSTALLER=()
for p in jq openssl; do command -v "$p" >/dev/null 2>&1 || A_INSTALLER+=("$p"); done
if [ "${#A_INSTALLER[@]}" -gt 0 ]; then
  echo "    installation : ${A_INSTALLER[*]}"
  sudo apt-get update -qq
  sudo apt-get install -y -qq "${A_INSTALLER[@]}" >/dev/null
else
  echo "    déjà installés"
fi

echo "==> Accès au cluster"
kubectl get nodes >/dev/null 2>&1 || die "kubectl ne joint pas le cluster : vérifie que les 3 nœuds de l'atelier 00 sont démarrés."
kubectl get nodes

echo "==> Clé SSH des nœuds (Exercice 3)"
CLE_SSH=$(find "$FORMATION" "$HOME" -maxdepth 6 -name labsuser.pem 2>/dev/null | sed -n 1p)
if [ -n "$CLE_SSH" ]; then
  echo "    trouvée : $CLE_SSH"
else
  echo "    ATTENTION : labsuser.pem introuvable sous $FORMATION ni $HOME."
  echo "    Télécharge-la (AWS Details > Download PEM) dans $FORMATION/labs/00-Installation-Cluster/terraform/"
  echo "    avant l'Exercice 3 (session SSH sur k8s-control)."
fi

echo "==> Versions"
kubectl version --client | sed -n 1p
helm version --short
jq --version
openssl version

echo
echo "==> Prérequis de l'atelier 10 en place. Lance maintenant :"
echo "    bash scripts/starter/02-preparer-environnement.sh"
