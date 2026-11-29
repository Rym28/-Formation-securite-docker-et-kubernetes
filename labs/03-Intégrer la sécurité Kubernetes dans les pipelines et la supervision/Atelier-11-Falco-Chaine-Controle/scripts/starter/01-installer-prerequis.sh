#!/usr/bin/env bash
# ==============================================================================
# Atelier 11 — Prérequis (machine de lab bootstrap)
# ------------------------------------------------------------------------------
# Installe UNIQUEMENT ce dont cet atelier a besoin hors du cluster :
#   - GitHub CLI (gh) 2.65.0, vérifié par empreinte SHA-256 (Exercice 4, Étape 4) ;
#   - Kubesec 2.14.2 et tfsec 1.28.14 (empreintes SHA-256 vérifiées) et
#     Checkov 3.4.0 (~/.venv-securite) : utilisés par l'auto-évaluation
#     scripts/verifier-chaine.sh (Exercice 4), mêmes versions que le pipeline ;
#   - l'image Hadolint v2.15.1 (Docker), pour la même auto-évaluation ;
#   - jq, openssl et python3-venv (paquets Ubuntu) s'ils manquent.
# Falco s'installe DANS le cluster (Helm, Exercice 1).
# Vérifie aussi kubectl, helm, git, curl, ssh (atelier 00), l'accès au cluster
# et l'Ingress Controller Traefik (test de la NetworkPolicy du frontend).
# Relançable : un outil déjà présent dans la bonne version est sauté.
# Usage : bash scripts/starter/01-installer-prerequis.sh
# ==============================================================================
set -euo pipefail

GH_VERSION=2.65.0
KUBESEC_VERSION=2.14.2
TFSEC_VERSION=1.28.14
CHECKOV_VERSION=3.4.0
HADOLINT_IMAGE=hadolint/hadolint:v2.15.1

STARTER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORMATION="$(cd "$STARTER/../../../../.." && pwd)"
die() { echo "ERREUR : $*" >&2; exit 1; }

echo "==> Outils de base attendus (installés par l'atelier 00)"
MANQUANTS=()
for outil in kubectl helm git curl ssh tar sha256sum python3; do
  if command -v "$outil" >/dev/null 2>&1; then echo "    $outil : OK"; else echo "    $outil : ABSENT"; MANQUANTS+=("$outil"); fi
done
[ "${#MANQUANTS[@]}" -eq 0 ] || die "outil(s) manquant(s) : ${MANQUANTS[*]}. Ils sont installés par l'atelier 00 sur bootstrap : préviens le formateur."
helm version --short | grep -q '^v3\.' || die "Helm 3 est attendu (trouvé : $(helm version --short))."

echo "==> Paquets Ubuntu nécessaires (jq, openssl, python3-venv)"
A_INSTALLER=()
for p in jq openssl; do command -v "$p" >/dev/null 2>&1 || A_INSTALLER+=("$p"); done
python3 -c 'import ensurepip' >/dev/null 2>&1 || A_INSTALLER+=(python3-venv)
if [ "${#A_INSTALLER[@]}" -gt 0 ]; then
  echo "    installation : ${A_INSTALLER[*]}"
  sudo apt-get update -qq
  sudo apt-get install -y -qq "${A_INSTALLER[@]}" >/dev/null
else
  echo "    déjà installés"
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "==> GitHub CLI (gh) ${GH_VERSION}"
if gh --version 2>/dev/null | grep -q "gh version ${GH_VERSION} "; then
  echo "    déjà installé"
else
  ARCHIVE="gh_${GH_VERSION}_linux_amd64.tar.gz"
  ( cd "$TMP"
    curl -fsSLO "https://github.com/cli/cli/releases/download/v${GH_VERSION}/${ARCHIVE}"
    curl -fsSLO "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_checksums.txt"
    grep " ${ARCHIVE}$" "gh_${GH_VERSION}_checksums.txt" | sha256sum -c -       || { echo "ERREUR : empreinte gh invalide : binaire NON installé." >&2; exit 1; }
    tar -xzf "$ARCHIVE"
    sudo install -m 0755 "gh_${GH_VERSION}_linux_amd64/bin/gh" /usr/local/bin/gh )
fi

echo "==> Kubesec ${KUBESEC_VERSION} (auto-évaluation de l'Exercice 4)"
if kubesec version 2>/dev/null | grep -q "${KUBESEC_VERSION}"; then
  echo "    déjà installé"
else
  ( cd "$TMP"
    curl -fsSLO "https://github.com/controlplaneio/kubesec/releases/download/v${KUBESEC_VERSION}/kubesec_linux_amd64.tar.gz"
    curl -fsSLO "https://github.com/controlplaneio/kubesec/releases/download/v${KUBESEC_VERSION}/kubesec_checksums.txt"
    grep ' kubesec_linux_amd64.tar.gz$' kubesec_checksums.txt | sha256sum -c -       || { echo "ERREUR : empreinte Kubesec invalide : binaire NON installé." >&2; exit 1; }
    tar -xzf kubesec_linux_amd64.tar.gz kubesec
    sudo install -m 0755 kubesec /usr/local/bin/kubesec )
fi

echo "==> tfsec ${TFSEC_VERSION} (auto-évaluation de l'Exercice 4)"
if tfsec --version 2>/dev/null | grep -q "${TFSEC_VERSION}"; then
  echo "    déjà installé"
else
  ( cd "$TMP"
    curl -fsSLO "https://github.com/aquasecurity/tfsec/releases/download/v${TFSEC_VERSION}/tfsec-linux-amd64"
    curl -fsSLO "https://github.com/aquasecurity/tfsec/releases/download/v${TFSEC_VERSION}/tfsec_checksums.txt"
    grep ' tfsec-linux-amd64$' tfsec_checksums.txt | sha256sum -c -       || { echo "ERREUR : empreinte tfsec invalide : binaire NON installé." >&2; exit 1; }
    sudo install -m 0755 tfsec-linux-amd64 /usr/local/bin/tfsec )
fi

echo "==> Checkov ${CHECKOV_VERSION} (environnement virtuel ~/.venv-securite)"
if [ -x "$HOME/.venv-securite/bin/checkov" ] && "$HOME/.venv-securite/bin/checkov" --version 2>/dev/null | grep -q "${CHECKOV_VERSION}"; then
  echo "    déjà installé"
else
  python3 -m venv "$HOME/.venv-securite"
  "$HOME/.venv-securite/bin/pip" install -q "checkov==${CHECKOV_VERSION}"
fi
sudo ln -sf "$HOME/.venv-securite/bin/checkov" /usr/local/bin/checkov

echo "==> Image Hadolint ${HADOLINT_IMAGE#*:} (auto-évaluation de l'Exercice 4)"
if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  docker pull -q "$HADOLINT_IMAGE" >/dev/null && echo "    prête" || echo "    ATTENTION : téléchargement impossible (réessaie plus tard)"
else
  echo "    ATTENTION : Docker indisponible : l'exigence C1 de l'auto-évaluation restera KO."
fi

echo "==> Accès au cluster"
kubectl get nodes >/dev/null 2>&1 || die "kubectl ne joint pas le cluster : vérifie que les 3 nœuds de l'atelier 00 sont démarrés."
kubectl get nodes

echo "==> Ingress Controller Traefik (atelier 00)"
INGRESS_OK=$(kubectl get pods -n traefik -l app.kubernetes.io/name=traefik --no-headers 2>/dev/null | grep -c " Running " || true)
[ "$INGRESS_OK" -ge 1 ] || die "le contrôleur Traefik n'est pas Running (kubectl get pods -n traefik -l app.kubernetes.io/name=traefik). Relance la création du cluster (atelier 00)."
echo "    contrôleur Running"

echo "==> Clé SSH des nœuds (audit logs sur k8s-control)"
CLE_SSH=$(find "$FORMATION" "$HOME" -maxdepth 6 -name labsuser.pem 2>/dev/null | sed -n 1p)
if [ -n "$CLE_SSH" ]; then
  echo "    trouvée : $CLE_SSH"
else
  echo "    ATTENTION : labsuser.pem introuvable sous $FORMATION ni $HOME."
  echo "    Sans elle, 02-preparer-environnement.sh ne peut pas activer l'audit de l'API server"
  echo "    (l'atelier fonctionne quand même, sans la corrélation avec l'audit)."
fi

echo "==> Versions"
kubectl version --client | sed -n 1p
helm version --short
gh --version | sed -n 1p
jq --version
echo "kubesec $(kubesec version 2>&1 | sed -n 1p)"
tfsec --version
echo "checkov $(checkov --version)"

echo
echo "==> Prérequis de l'atelier 11 en place. Lance maintenant :"
echo "    bash scripts/starter/02-preparer-environnement.sh"
