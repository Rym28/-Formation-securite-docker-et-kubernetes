#!/usr/bin/env bash
# ==============================================================================
# Atelier 10 — Installer les prérequis du poste (Linux, macOS)
# Vérifie kubectl, helm, jq, curl et l'accès au cluster ; prépare les dépôts Helm
# grafana et prometheus-community (Loki, kube-prometheus-stack). Relançable.
# Usage (dossier de l'atelier) : bash scripts/starter/01-installer-prerequis.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"

prerequis_base kubernetes
etape "Dépôts Helm (grafana, prometheus-community)"
helm repo add grafana https://grafana.github.io/helm-charts --force-update >/dev/null
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update >/dev/null
helm repo update grafana prometheus-community >/dev/null
ok "dépôts à jour"

echo
etape "Prérequis de l'atelier 10 installés. Lance maintenant 02-preparer-environnement.sh."
