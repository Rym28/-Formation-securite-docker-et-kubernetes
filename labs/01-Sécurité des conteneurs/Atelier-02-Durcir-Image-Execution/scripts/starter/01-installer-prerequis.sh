#!/usr/bin/env bash
# ==============================================================================
# Atelier 02 — Vérifier les prérequis du poste (Linux, macOS)
# Docker, Docker Compose, git, jq, curl, espace disque ; image alpine:3.20.
# Relançable. Usage (dossier de l'atelier) : bash scripts/starter/01-installer-prerequis.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"

prerequis_base
etape "Image de démonstration"
image_docker alpine:3.20
espace_disque 8

echo
etape "Prérequis de l'atelier 02 vérifiés. Lance maintenant 02-preparer-environnement.sh."
