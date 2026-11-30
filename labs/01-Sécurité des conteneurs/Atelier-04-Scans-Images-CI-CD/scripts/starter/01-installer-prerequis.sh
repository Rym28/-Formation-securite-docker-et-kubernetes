#!/usr/bin/env bash
# ==============================================================================
# Atelier 04 — Installer les prérequis du poste (Linux, macOS)
# Vérifie Docker, Docker Compose, git, jq, curl ; installe Trivy 0.76.2 et
# GitHub CLI (gh) 2.65.0 (empreintes SHA-256 vérifiées) dans
# ~/.formation-securite/bin ; tire l'image Hadolint v2.15.1.
# Relançable. Usage (dossier de l'atelier) : bash scripts/starter/01-installer-prerequis.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"

prerequis_base
installer_trivy 0.76.2
installer_gh 2.65.0
etape "Hadolint v2.15.1 (analyseur de Dockerfile, exécuté en conteneur)"
image_docker hadolint/hadolint:v2.15.1
espace_disque 8

echo
rappel_path
etape "Prérequis de l'atelier 04 installés. Lance maintenant 02-preparer-environnement.sh."
