#!/usr/bin/env bash
# ==============================================================================
# Atelier 06 — Vérifier les prérequis du poste (Linux, macOS)
# kubectl, helm, jq, curl, Docker (openssl lancé en conteneur) et l'accès au
# cluster de l'atelier 00 (KUBECONFIG). Aucun scanner n'est nécessaire.
# Relançable. Usage (dossier de l'atelier) : bash scripts/starter/01-installer-prerequis.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"

prerequis_base kubernetes
etape "Versions"
kubectl version --client | sed -n 1p
helm version --short
helm version --short | grep -q '^v3\.' || erreur "Helm 3 est attendu."
etape "Image utilisée pour openssl (exercice 4)"
image_docker alpine:3.20
etape "Nœuds du cluster"
kubectl get nodes
etape "Ingress Controller Traefik (namespace traefik)"
if kubectl get pods -n traefik --no-headers 2>/dev/null | grep -q Running; then ok "contrôleur Traefik : Running"
else echo "    ⚠️  Traefik ne tourne pas : relance la création du cluster (atelier 00)." >&2; fi

echo
etape "Prérequis de l'atelier 06 vérifiés. Lance maintenant 02-preparer-environnement.sh."
