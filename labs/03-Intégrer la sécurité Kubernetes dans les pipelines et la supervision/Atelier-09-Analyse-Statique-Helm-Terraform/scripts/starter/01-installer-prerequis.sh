#!/usr/bin/env bash
# ==============================================================================
# Atelier 09 — Prérequis (machine de lab bootstrap)
# ------------------------------------------------------------------------------
# Installe UNIQUEMENT les scanners de cet atelier, en versions épinglées :
#   - Kubesec 2.14.2 et tfsec 1.28.14 (binaires vérifiés par empreinte SHA-256) ;
#   - Checkov 3.4.0 dans l'environnement Python ~/.venv-securite
#     (Ubuntu 24.04 refuse pip en global), lien /usr/local/bin/checkov.
# Vérifie aussi les outils de base de l'atelier 00 (kubectl, helm, curl, git).
# Un scanner téléchargé sans vérification serait le premier maillon compromis
# de la chaîne. Relançable : un outil déjà présent dans la bonne version est sauté.
# Usage : bash scripts/starter/01-installer-prerequis.sh
# ==============================================================================
set -euo pipefail

KUBESEC_VERSION=2.14.2
TFSEC_VERSION=1.28.14
CHECKOV_VERSION=3.4.0

die() { echo "ERREUR : $*" >&2; exit 1; }

echo "==> Outils de base attendus (installés par l'atelier 00)"
MANQUANTS=()
for outil in kubectl helm curl git tar sha256sum python3; do
  if command -v "$outil" >/dev/null 2>&1; then
    echo "    $outil : OK"
  else
    echo "    $outil : ABSENT"
    MANQUANTS+=("$outil")
  fi
done
[ "${#MANQUANTS[@]}" -eq 0 ] || die "outil(s) manquant(s) : ${MANQUANTS[*]}. Ils sont installés par l'atelier 00 sur bootstrap : préviens le formateur."
helm version --short | grep -q '^v3\.' || die "Helm 3 est attendu (trouvé : $(helm version --short))."

echo "==> Paquets Ubuntu nécessaires (jq, openssl, python3-venv)"
A_INSTALLER=()
command -v jq >/dev/null 2>&1 || A_INSTALLER+=(jq)
command -v openssl >/dev/null 2>&1 || A_INSTALLER+=(openssl)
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
cd "$TMP"

echo "==> Kubesec ${KUBESEC_VERSION}"
if kubesec version 2>/dev/null | grep -q "${KUBESEC_VERSION}"; then
  echo "    déjà installé"
else
  curl -fsSLO "https://github.com/controlplaneio/kubesec/releases/download/v${KUBESEC_VERSION}/kubesec_linux_amd64.tar.gz"
  curl -fsSLO "https://github.com/controlplaneio/kubesec/releases/download/v${KUBESEC_VERSION}/kubesec_checksums.txt"
  grep ' kubesec_linux_amd64.tar.gz$' kubesec_checksums.txt | sha256sum -c - \
    || die "empreinte Kubesec invalide : binaire NON installé."
  tar -xzf kubesec_linux_amd64.tar.gz kubesec
  sudo install -m 0755 kubesec /usr/local/bin/kubesec
fi

echo "==> tfsec ${TFSEC_VERSION}"
if tfsec --version 2>/dev/null | grep -q "${TFSEC_VERSION}"; then
  echo "    déjà installé"
else
  curl -fsSLO "https://github.com/aquasecurity/tfsec/releases/download/v${TFSEC_VERSION}/tfsec-linux-amd64"
  curl -fsSLO "https://github.com/aquasecurity/tfsec/releases/download/v${TFSEC_VERSION}/tfsec_checksums.txt"
  grep ' tfsec-linux-amd64$' tfsec_checksums.txt | sha256sum -c - \
    || die "empreinte tfsec invalide : binaire NON installé."
  sudo install -m 0755 tfsec-linux-amd64 /usr/local/bin/tfsec
fi

echo "==> Checkov ${CHECKOV_VERSION} (environnement virtuel ~/.venv-securite)"
if [ -x "$HOME/.venv-securite/bin/checkov" ] && "$HOME/.venv-securite/bin/checkov" --version 2>/dev/null | grep -q "${CHECKOV_VERSION}"; then
  echo "    déjà installé"
else
  python3 -m venv "$HOME/.venv-securite"
  "$HOME/.venv-securite/bin/pip" install -q "checkov==${CHECKOV_VERSION}"
fi
sudo ln -sf "$HOME/.venv-securite/bin/checkov" /usr/local/bin/checkov

echo "==> Versions"
kubectl version --client | sed -n 1p
helm version --short
echo "kubesec $(kubesec version 2>&1 | sed -n 1p)"
tfsec --version
echo "checkov $(checkov --version)"

echo
echo "==> Prérequis de l'atelier 09 en place. Lance maintenant :"
echo "    bash scripts/starter/02-preparer-environnement.sh"
