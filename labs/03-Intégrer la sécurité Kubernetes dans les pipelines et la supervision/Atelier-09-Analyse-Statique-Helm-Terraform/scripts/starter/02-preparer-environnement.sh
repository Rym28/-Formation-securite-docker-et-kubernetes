#!/usr/bin/env bash
# ==============================================================================
# Atelier 09 — Préparer le point de départ (Linux, macOS)
#   - copie fraîche de campus-app dans ~/campus-app (ton travail est sauvegardé),
#     avec l'état de fin de l'atelier 08 (templates paramétrables, values-securise.yaml,
#     securite/serviceaccounts.yaml, securite/netpol-campus.yaml) ;
#   - chart d'origine conservé dans securite/origine/campus-chart ;
#   - dossier de travail securite/module4 (filtres jq, extraits, Terraform, politiques) ;
#   - contraintes Gatekeeper et supervision d'un passage précédent retirées ;
#   - campus-app d'ORIGINE déployée dans campus (celle que les ateliers 10 et 11 attaquent).
# Relançable. Usage (dossier de l'atelier) : bash scripts/starter/02-preparer-environnement.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"
FICHIERS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/fichiers"

etape "Accès au cluster"
kubectl get nodes >/dev/null 2>&1 || erreur "kubectl ne joint pas le cluster : lance d'abord 01-installer-prerequis.sh."
verifier_calico

copie_campus
cd "$APP"
etape "Chart d'origine conservé, état de fin d'atelier 08 et dossier securite/module4"
mkdir -p securite/origine securite/module4
cp -R campus-chart securite/origine/campus-chart
cp -R "$FICHIERS/campus-chart/." campus-chart/
cp -R "$FICHIERS/securite/." securite/
cp -R "$FICHIERS/module4/." securite/module4/

etape "Contrôles d'admission et supervision d'un passage précédent retirés"
if kubectl get crd constrainttemplates.templates.gatekeeper.sh >/dev/null 2>&1; then
  kubectl delete constraints --all >/dev/null 2>&1 || true
  echo "    contraintes Gatekeeper retirées (Gatekeeper reste installé)"
fi
helm status falco -n falco >/dev/null 2>&1 && helm uninstall falco -n falco
helm status kube-prometheus-stack -n monitoring >/dev/null 2>&1 && helm uninstall kube-prometheus-stack -n monitoring
helm status loki -n monitoring >/dev/null 2>&1 && helm uninstall loki -n monitoring
kubectl delete ns monitoring falco --ignore-not-found --wait=true

etape "campus-app d'origine dans campus (sans surcouche, sans NetworkPolicy, sans label Pod Security)"
helm uninstall campus -n campus >/dev/null 2>&1 || true
kubectl delete ns campus --ignore-not-found --wait=true
helm install campus securite/origine/campus-chart -n campus --create-namespace --set ingress.enabled=false
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
kubectl rollout status deploy/campus-backend  -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s

etape "Vérification"
[ "$(grep -c 'runAsNonRoot: true' campus-chart/values-securise.yaml)" -eq 3 ] || erreur "values-securise.yaml incomplet"
[ -f securite/module4/terraform/main.tf ] || erreur "dossier securite/module4 incomplet"
[ -z "$(kubectl get networkpolicy -n campus --no-headers 2>/dev/null)" ] || erreur "des NetworkPolicies existent encore dans campus"
kubectl get pods -n campus

echo
etape "Environnement prêt pour l'atelier 09"
