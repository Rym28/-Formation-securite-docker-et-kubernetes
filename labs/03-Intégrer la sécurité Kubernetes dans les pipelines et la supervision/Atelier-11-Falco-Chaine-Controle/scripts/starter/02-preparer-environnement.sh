#!/usr/bin/env bash
# ==============================================================================
# Atelier 11 — Préparer le point de départ (Linux, macOS)
# Recrée l'état de fin de l'atelier 10, sans supposer qu'il a été fait :
#   - copie fraîche de campus-app dans ~/campus-app (ton travail est sauvegardé),
#     avec le chart durci (ateliers 08-09) et securite/module4 (outils, valeurs,
#     manifests, Terraform) ;
#   - contraintes Gatekeeper et Falco d'un passage précédent retirés ;
#   - campus-app d'ORIGINE dans campus ; Loki, kube-prometheus-stack, event-exporter,
#     ServiceMonitor et règles d'alerte installés ou mis à jour ;
#   - audit de l'API server activé sur k8s-control (pod de débogage du nœud),
#     sauf avec --sans-audit.
# Relançable. Usage (dossier de l'atelier) : bash scripts/starter/02-preparer-environnement.sh [--sans-audit]
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"
FICHIERS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/fichiers"
SANS_AUDIT=0; [ "${1:-}" = "--sans-audit" ] && SANS_AUDIT=1
audit_actif() { kubectl -n kube-system get pods -l component=kube-apiserver -o jsonpath='{.items[0].spec.containers[0].command}' 2>/dev/null | grep -q audit-policy-file; }

etape "Accès au cluster"
kubectl get nodes >/dev/null 2>&1 || erreur "kubectl ne joint pas le cluster : lance d'abord 01-installer-prerequis.sh."
verifier_calico

copie_campus
cd "$APP"
etape "Chart durci (ateliers 08-09) et dossier securite/module4"
mkdir -p securite/origine securite/module4
cp -R campus-chart securite/origine/campus-chart
cp -R "$FICHIERS/campus-chart/." campus-chart/
cp -R "$FICHIERS/module4/." securite/module4/

etape "Contrôles d'admission et Falco d'un passage précédent retirés"
pkill -f "kubectl port-forward" 2>/dev/null || true
# Les templates aussi : leur suppression emporte les contraintes, même quand le cache de kubectl
# ne connaît pas encore la catégorie « constraints » (types recréés par un passage précédent)
if kubectl get crd constrainttemplates.templates.gatekeeper.sh >/dev/null 2>&1; then
  kubectl delete constraints --all >/dev/null 2>&1 || true
  kubectl delete constrainttemplate k8scampusimagetag k8scampusresources k8scampusnoprivileged --ignore-not-found >/dev/null 2>&1 || true
fi
helm status falco -n falco >/dev/null 2>&1 && helm uninstall falco -n falco
kubectl delete ns falco --ignore-not-found --wait=true
kubectl delete prometheusrule -n campus --all --ignore-not-found >/dev/null 2>&1 || true

etape "campus-app d'origine dans campus (sans surcouche ni label Pod Security)"
helm uninstall campus -n campus >/dev/null 2>&1 || true
kubectl delete ns campus --ignore-not-found --wait=true
helm install campus securite/origine/campus-chart -n campus --create-namespace --set ingress.enabled=false
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
kubectl rollout status deploy/campus-backend  -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s

etape "Loki 2.10.2 et kube-prometheus-stack 92.14.1 (état de fin de l'atelier 10)"
helm upgrade --install loki grafana/loki-stack --version 2.10.2 --namespace monitoring --create-namespace -f securite/module4/loki-values.yaml --wait --timeout 5m
MDP="$(kubectl -n monitoring get secret kube-prometheus-stack-grafana -o jsonpath='{.data.admin-password}' 2>/dev/null | base64 --decode 2>/dev/null || true)"
[ -n "$MDP" ] || MDP="$(head -c 18 /dev/urandom | base64 | tr -d '/+=')"
helm upgrade --install kube-prometheus-stack prometheus-community/kube-prometheus-stack --version 92.14.1 --namespace monitoring -f securite/module4/kps-values.yaml --set grafana.adminPassword="$MDP" --wait --timeout 10m
unset MDP
etape "event-exporter, ServiceMonitor et règles d'alerte campus"
kubectl apply -f securite/module4/event-exporter.yaml -f securite/module4/campus-servicemonitor.yaml -f securite/module4/campus-alertes.yaml
kubectl rollout status deploy/event-exporter -n monitoring --timeout=120s

etape "Audit de l'API server"
if [ "$SANS_AUDIT" = 1 ]; then echo "    --sans-audit : non modifié"
elif audit_actif; then echo "    déjà actif"
else
  SCRIPT="$(cat "$FICHIERS/audit/activer-audit.sh")"
  SCRIPT="${SCRIPT/@POLITIQUE@/$(cat "$FICHIERS/audit/policy.yaml")}"
  script_noeud "$SCRIPT" 90
  sleep 20
  attendre_api && ok "API server revenu" || erreur "l'API server ne revient pas : préviens le formateur"
fi
etape "Attente de la pile de supervision"
kubectl wait --for=condition=Ready pods --all -n monitoring --timeout=240s >/dev/null 2>&1 || true

etape "Vérification"
grep -q required campus-chart/templates/postgres.yaml || erreur "chart durci absent"
[ "$(grep -c '^kind:' campus-chart/templates/networkpolicy.yaml)" -eq 7 ] || erreur "le chart durci devrait contenir 7 NetworkPolicies"
kubectl exec -n campus deploy/campus-backend -- id | grep -q 'uid=0' || erreur "le backend devrait tourner en root (version d'origine)"
kubectl get servicemonitor campus-backend -n campus >/dev/null || erreur "ServiceMonitor campus absent"
helm list -A
if audit_actif; then echo "    info : audit de l'API server actif"; else echo "    info : audit de l'API server inactif"; fi

echo
etape "Environnement prêt pour l'atelier 11"
echo "    Charge maintenant les variables du terminal : source scripts/starter/env.sh"
