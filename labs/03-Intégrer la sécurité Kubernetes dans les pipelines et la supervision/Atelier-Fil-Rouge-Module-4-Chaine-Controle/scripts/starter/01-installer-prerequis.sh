#!/usr/bin/env bash
# ==============================================================================
# Atelier fil rouge du Module 4 — Installer les prérequis du poste (Linux, macOS)
# Vérifie kubectl, helm, jq, curl, Docker et l'accès au cluster ; installe gh 2.65.0
# et tfsec 1.28.14 (empreintes SHA-256 vérifiées) ; crée les lanceurs kubesec et
# checkov (images Docker) ; tire Hadolint v2.15.1 ; prépare les dépôts Helm
# (falcosecurity, grafana, prometheus-community). Relançable.
# Usage (dossier de l'atelier) : bash scripts/starter/01-installer-prerequis.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"

prerequis_base kubernetes
installer_gh 2.65.0
installer_tfsec 1.28.14
enveloppe_docker kubesec kubesec/kubesec:v2.14.2
enveloppe_docker checkov bridgecrew/checkov:3.4.0
etape "Hadolint v2.15.1 (image Docker)"
image_docker hadolint/hadolint:v2.15.1
etape "Dépôts Helm (falcosecurity, grafana, prometheus-community)"
helm repo add falcosecurity https://falcosecurity.github.io/charts --force-update >/dev/null
helm repo add grafana https://grafana.github.io/helm-charts --force-update >/dev/null
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update >/dev/null
helm repo update falcosecurity grafana prometheus-community >/dev/null
ok "dépôts à jour"
etape "Ingress Controller Traefik"
if kubectl get pods -n traefik --no-headers 2>/dev/null | grep -q Running; then ok "contrôleur Traefik : Running"
else echo "    ⚠️  Traefik ne tourne pas : relance la création du cluster (atelier 00)." >&2; fi

echo
rappel_path
etape "Prérequis de l'atelier fil rouge du Module 4 installés. Lance maintenant 02-preparer-environnement.sh."
