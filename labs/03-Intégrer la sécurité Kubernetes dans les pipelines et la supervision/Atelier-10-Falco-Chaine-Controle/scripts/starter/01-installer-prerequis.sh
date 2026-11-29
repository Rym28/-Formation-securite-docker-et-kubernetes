#!/usr/bin/env bash
# ==============================================================================
# Atelier 10 — Prérequis (machine de lab bootstrap)
# ------------------------------------------------------------------------------
# Installe UNIQUEMENT ce dont cet atelier a besoin hors du cluster :
#   - GitHub CLI (gh) 2.65.0, vérifié par empreinte SHA-256 (Exercice 4) ;
#   - jq et openssl (paquets Ubuntu) s'ils manquent.
# Falco s'installe DANS le cluster (Helm, Exercice 1) ; les scanners du
# pipeline (Trivy, Kubesec, Checkov, tfsec, Semgrep) tournent sur les runners
# GitHub, pas sur bootstrap.
# Vérifie aussi kubectl, helm, git, curl, ssh (atelier 00), l'accès au cluster
# et l'Ingress Controller Traefik (test de la NetworkPolicy du frontend).
# Relançable : un outil déjà présent dans la bonne version est sauté.
# Usage : bash scripts/starter/01-installer-prerequis.sh
# ==============================================================================
set -euo pipefail

GH_VERSION=2.65.0

STARTER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORMATION="$(cd "$STARTER/../../../../.." && pwd)"
die() { echo "ERREUR : $*" >&2; exit 1; }

echo "==> Outils de base attendus (installés par l'atelier 00)"
MANQUANTS=()
for outil in kubectl helm git curl ssh tar sha256sum; do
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

echo "==> GitHub CLI (gh) ${GH_VERSION}"
if gh --version 2>/dev/null | grep -q "gh version ${GH_VERSION} "; then
  echo "    déjà installé"
else
  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  ARCHIVE="gh_${GH_VERSION}_linux_amd64.tar.gz"
  ( cd "$TMP"
    curl -fsSLO "https://github.com/cli/cli/releases/download/v${GH_VERSION}/${ARCHIVE}"
    curl -fsSLO "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_checksums.txt"
    grep " ${ARCHIVE}$" "gh_${GH_VERSION}_checksums.txt" | sha256sum -c - \
      || { echo "ERREUR : empreinte gh invalide : binaire NON installé." >&2; exit 1; }
    tar -xzf "$ARCHIVE"
    sudo install -m 0755 "gh_${GH_VERSION}_linux_amd64/bin/gh" /usr/local/bin/gh )
fi

echo "==> Accès au cluster"
kubectl get nodes >/dev/null 2>&1 || die "kubectl ne joint pas le cluster : vérifie que les 3 nœuds de l'atelier 00 sont démarrés."
kubectl get nodes

echo "==> Ingress Controller Traefik (atelier 00)"
INGRESS_OK=$(kubectl get pods -n traefik -l app.kubernetes.io/name=traefik --no-headers 2>/dev/null | grep -c " Running " || true)
[ "$INGRESS_OK" -ge 1 ] || die "le contrôleur Traefik n'est pas Running (kubectl get pods -n traefik -l app.kubernetes.io/name=traefik). Relance la création du cluster (atelier 00)."
echo "    contrôleur Running"

echo "==> Clé SSH des nœuds (audit logs sur k8s-control)"
CLE_SSH=$(find "$FORMATION" "$HOME" -maxdepth 6 -name labsuser.pem 2>/dev/null | head -1)
if [ -n "$CLE_SSH" ]; then
  echo "    trouvée : $CLE_SSH"
else
  echo "    ATTENTION : labsuser.pem introuvable sous $FORMATION ni $HOME."
  echo "    Sans elle, 02-preparer-environnement.sh ne peut pas activer l'audit de l'API server"
  echo "    (l'atelier fonctionne quand même, sans la corrélation avec l'audit)."
fi

echo "==> Versions"
kubectl version --client | head -1
helm version --short
gh --version | head -1
jq --version

echo
echo "==> Prérequis de l'atelier 10 en place. Lance maintenant :"
echo "    bash scripts/starter/02-preparer-environnement.sh"
