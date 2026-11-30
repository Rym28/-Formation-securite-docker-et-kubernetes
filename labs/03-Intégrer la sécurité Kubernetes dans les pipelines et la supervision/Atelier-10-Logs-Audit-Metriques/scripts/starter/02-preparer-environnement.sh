#!/usr/bin/env bash
# ==============================================================================
# Atelier 10 — Préparer le point de départ (Linux, macOS)
#   - copie fraîche de campus-app dans ~/campus-app (ton travail est sauvegardé),
#     avec le chart corrigé de l'atelier 09 et le dossier securite/module4
#     (outils, fichiers de valeurs, manifests, politique d'audit, Terraform) ;
#   - contraintes Gatekeeper, supervision et Falco d'un passage précédent retirés ;
#   - campus-app d'ORIGINE déployée dans campus (backend en root, sans NetworkPolicy).
# L'audit de l'API server n'est PAS activé : c'est l'objet de l'exercice 3.
# Relançable. Usage (dossier de l'atelier) : bash scripts/starter/02-preparer-environnement.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"
FICHIERS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/fichiers"

etape "Accès au cluster"
kubectl get nodes >/dev/null 2>&1 || erreur "kubectl ne joint pas le cluster : lance d'abord 01-installer-prerequis.sh."
verifier_calico

copie_campus
cd "$APP"
etape "Chart corrigé de l'atelier 09 et dossier securite/module4"
mkdir -p securite/origine securite/module4
cp -R campus-chart securite/origine/campus-chart
cp -R "$FICHIERS/campus-chart/." campus-chart/
cp -R "$FICHIERS/module4/." securite/module4/

etape "Contrôles d'admission, supervision et Falco d'un passage précédent retirés"
pkill -f "kubectl port-forward" 2>/dev/null || true
if kubectl get crd constrainttemplates.templates.gatekeeper.sh >/dev/null 2>&1; then kubectl delete constraints --all >/dev/null 2>&1 || true; fi
helm status falco -n falco >/dev/null 2>&1 && helm uninstall falco -n falco
helm status kube-prometheus-stack -n monitoring >/dev/null 2>&1 && helm uninstall kube-prometheus-stack -n monitoring
helm status loki -n monitoring >/dev/null 2>&1 && helm uninstall loki -n monitoring
kubectl delete clusterrolebinding,clusterrole event-exporter-lecture-evenements --ignore-not-found
kubectl delete ns monitoring falco --ignore-not-found --wait=true

etape "campus-app d'origine dans campus"
helm uninstall campus -n campus >/dev/null 2>&1 || true
kubectl delete ns campus --ignore-not-found --wait=true
helm install campus securite/origine/campus-chart -n campus --create-namespace --set ingress.enabled=false
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
kubectl rollout status deploy/campus-backend  -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s

etape "Vérification"
grep -q required campus-chart/templates/postgres.yaml || erreur "chart corrigé absent"
[ -f securite/module4/outils.sh ] || erreur "outils du Module 4 absents"
kubectl exec -n campus deploy/campus-backend -- id | grep -q 'uid=0' || erreur "le backend devrait tourner en root (version d'origine)"
kubectl get pods -n campus
if kubectl -n kube-system get pods -l component=kube-apiserver -o jsonpath='{.items[0].spec.containers[0].command}' | grep -q audit-policy-file; then
  echo "    audit de l'API server déjà actif (passage précédent) : l'exercice 3 le détectera"
fi

echo
etape "Environnement prêt pour l'atelier 10"
echo "    Charge maintenant les variables du terminal : source scripts/starter/env.sh"
