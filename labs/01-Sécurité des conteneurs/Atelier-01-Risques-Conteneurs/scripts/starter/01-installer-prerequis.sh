#!/usr/bin/env bash
# ==============================================================================
# Atelier 01 — Vérifier les prérequis du poste (Linux, macOS)
# Docker, Docker Compose, git, jq, curl et l'espace disque.
# Cet atelier n'installe aucun outil supplémentaire. Relançable.
# Usage (dossier de l'atelier) : bash scripts/starter/01-installer-prerequis.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"

prerequis_base
espace_disque 8

echo
etape "Prérequis de l'atelier 01 vérifiés. Lance maintenant 02-preparer-environnement.sh."
