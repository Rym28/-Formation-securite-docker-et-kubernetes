#!/usr/bin/env bash
# ==============================================================================
# Atelier fil rouge du Module 4 — Préparer le point de départ (Linux, macOS)
# Recrée l'état de fin de l'atelier 11 (exercices 1 à 3), sans supposer qu'il a été fait :
#   - copie fraîche de campus-app dans ~/campus-app (ton travail est sauvegardé, et tes
#     manifests de securite/module4 sont repris), avec le chart durci et securite/module4
#     (outils, valeurs, Terraform corrigé, politiques, pipeline naïf et gabarit du livrable) ;
#     ton dépôt ~/campus-devsecops n'est pas touché ;
#   - contraintes Gatekeeper d'un passage précédent retirées ;
#   - supervision de l'atelier 10 : Loki, kube-prometheus-stack, event-exporter, ServiceMonitor,
#     règles d'alerte, audit de l'API server (sauf avec --sans-audit) ;
#   - Falco 9.2.1 et Falcosidekick, et une première alerte campus routée vers Loki ;
#   - campus-app avec le chart durci, un mot de passe aléatoire et l'Ingress activé.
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
# Tes propres manifests (identité CI, règle d'alerte…) sont repris, sans écraser les fichiers fournis
if [ -n "$SAUVEGARDE" ] && [ -d "$SAUVEGARDE/securite/module4" ]; then
  for f in "$SAUVEGARDE"/securite/module4/*; do
    [ -f "$f" ] || continue
    [ -e "securite/module4/$(basename "$f")" ] && continue
    cp "$f" securite/module4/
    echo "    repris de la sauvegarde : securite/module4/$(basename "$f")"
  done
fi

etape "Contrôles d'admission d'un passage précédent retirés"
pkill -f "kubectl port-forward" 2>/dev/null || true
# Les templates aussi : leur suppression emporte les contraintes, même quand le cache de kubectl
# ne connaît pas encore la catégorie « constraints » (types recréés par un passage précédent)
if kubectl get crd constrainttemplates.templates.gatekeeper.sh >/dev/null 2>&1; then
  kubectl delete constraints --all >/dev/null 2>&1 || true
  kubectl delete constrainttemplate k8scampusimagetag k8scampusresources k8scampusnoprivileged --ignore-not-found >/dev/null 2>&1 || true
fi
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

etape "Falco 9.2.1 et Falcosidekick (atelier 11, exercice 1)"
helm upgrade --install falco falcosecurity/falco --version 9.2.1 --namespace falco --create-namespace -f securite/module4/falco-values.yaml --wait --timeout 10m || true
# Le driver eBPF peut faire redémarrer un pod Falco une fois : on attend tout le DaemonSet
kubectl rollout status daemonset/falco -n falco --timeout=5m || erreur "Falco n'est pas prêt sur tous les nœuds. Lis : kubectl get pods -n falco"

etape "Une première alerte Falco campus routée vers Loki (atelier 11, exercice 2)"
# Lecture de /etc/shadow dans le backend d'origine (root) : règle « Read sensitive file untrusted »
REQUETE="$(jq -rn --arg v 'sum(count_over_time({source="syscall"} |= "campus" [6h]))' '$v|@uri')"
n=0
for i in $(seq 0 11); do
  [ $((i % 4)) -eq 0 ] && { kubectl exec -n campus deploy/campus-backend -- cat /etc/shadow >/dev/null 2>&1 || true; }
  sleep 10
  n=$(kubectl get --raw "/api/v1/namespaces/monitoring/services/loki:3100/proxy/loki/api/v1/query?query=$REQUETE" 2>/dev/null \
      | jq -r '.data.result[0].value[1] // 0' 2>/dev/null || echo 0)
  [ "${n:-0}" -ge 1 ] 2>/dev/null && break
done
if [ "${n:-0}" -ge 1 ] 2>/dev/null; then ok "$n alerte(s) Falco campus dans Loki"
else echo "    ⚠️  aucune alerte campus dans Loki pour le moment : Falco ou Falcosidekick ne routent pas encore (C11 sera KO)." >&2; fi

etape "Chart durci, mot de passe aléatoire et Ingress (atelier 11, exercice 3)"
# Mot de passe aléatoire de la base, écrit dans aucun fichier
PG_PASS="$(head -c 18 /dev/urandom | base64 | tr -d '/+=')"
helm upgrade campus campus-chart -n campus -f campus-chart/values-securise.yaml --set database.credentials.password="$PG_PASS" --set ingress.enabled=true \
  || erreur "échec du helm upgrade avec le chart durci"
unset PG_PASS
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
kubectl rollout status deploy/campus-backend  -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s

etape "Vérification"
grep -q required campus-chart/templates/postgres.yaml || erreur "chart durci absent"
[ "$(grep -c '^kind:' campus-chart/templates/networkpolicy.yaml)" -eq 7 ] || erreur "le chart durci devrait contenir 7 NetworkPolicies"
kubectl exec -n campus deploy/campus-backend -- id | grep -q 'uid=10001' || erreur "le backend devrait tourner en non-root (chart durci)"
kubectl get servicemonitor campus-backend -n campus >/dev/null || erreur "ServiceMonitor campus absent"
verifier_app || erreur "l'application ne répond pas. Lis : kubectl get pods -n campus"
verifier_ingress
helm list -A
if audit_actif; then echo "    info : audit de l'API server actif"; else echo "    info : audit de l'API server inactif"; fi

echo
etape "Environnement prêt pour l'atelier fil rouge du Module 4"
echo "    Charge maintenant les variables du terminal : source scripts/starter/env.sh"
