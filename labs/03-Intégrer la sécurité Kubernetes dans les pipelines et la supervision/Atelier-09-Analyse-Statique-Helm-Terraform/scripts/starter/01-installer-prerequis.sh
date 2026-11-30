#!/usr/bin/env bash
# ==============================================================================
# Atelier 09 — Installer les prérequis du poste (Linux, macOS)
# Vérifie kubectl, helm, jq, curl, Docker et l'accès au cluster ;
# installe tfsec v1.28.14 (empreinte SHA-256 vérifiée) ; crée les lanceurs
# kubesec (image kubesec/kubesec:v2.14.2) et checkov (image bridgecrew/checkov:3.4.0),
# qui s'exécutent sur le dossier courant. Relançable.
# Usage (dossier de l'atelier) : bash scripts/starter/01-installer-prerequis.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"

prerequis_base kubernetes
installer_tfsec 1.28.14
enveloppe_docker kubesec kubesec/kubesec:v2.14.2
enveloppe_docker checkov bridgecrew/checkov:3.4.0
etape "Versions"
checkov --version
tfsec --version 2>/dev/null | tail -1

echo
rappel_path
etape "Prérequis de l'atelier 09 installés. Lance maintenant 02-preparer-environnement.sh."
