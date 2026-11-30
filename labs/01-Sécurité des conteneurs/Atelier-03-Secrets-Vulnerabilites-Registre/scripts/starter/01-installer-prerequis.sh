#!/usr/bin/env bash
# ==============================================================================
# Atelier 03 — Installer les prérequis du poste (Linux, macOS)
# Vérifie Docker, Docker Compose, git, jq, curl ; installe Trivy 0.76.2
# (empreinte SHA-256 vérifiée) dans ~/.formation-securite/bin ; tire alpine:3.20.
# Relançable. Usage (dossier de l'atelier) : bash scripts/starter/01-installer-prerequis.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"

prerequis_base
installer_trivy 0.76.2
etape "Image de démonstration"
image_docker alpine:3.20
espace_disque 10

echo
rappel_path
etape "Prérequis de l'atelier 03 installés. Lance maintenant 02-preparer-environnement.sh."
