#!/usr/bin/env bash
# ==============================================================================
# Atelier 13 — Vérifier et installer les prérequis du poste (Linux, macOS)
# kubectl, helm, jq, curl, Docker, l'accès au cluster de l'atelier 00 (KUBECONFIG),
# et Trivy 0.76.2 (empreinte SHA-256 vérifiée).
# Relançable. Usage (dossier de l'atelier) : bash scripts/starter/01-installer-prerequis.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"

prerequis_base kubernetes
installer_trivy
etape "Nœuds du cluster"
kubectl get nodes
etape "Ingress Controller Traefik (namespace traefik)"
if kubectl get pods -n traefik --no-headers 2>/dev/null | grep -q Running; then ok "contrôleur Traefik : Running"
else echo "    ⚠️  Traefik ne tourne pas : relance la création du cluster (atelier 00)." >&2; fi
rappel_path

echo
etape "Prérequis de l'atelier 13 en place. Lance maintenant 02-preparer-environnement.sh."
