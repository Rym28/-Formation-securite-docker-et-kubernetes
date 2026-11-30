# ==============================================================================
# Outils du Module 4 — version Bash, Linux et macOS (chargée par scripts/starter/env.sh)
# ------------------------------------------------------------------------------
#   pf_loki, pf_prometheus, pf_alertmanager   ouvrent les port-forwards (3100, 9090, 9093)
#   logql '<requête>' [minutes] [limite]       lignes de logs Loki (par défaut : 30 min, 30 lignes)
#   logql_count '<requête métrique>'           résultat d'une requête métrique LogQL
#   promql '<requête>'                         résultat d'une requête PromQL
#   regles_campus                              état des règles d'alerte campus-securite
#   alertes                                    alertes campus et cluster dans Prometheus
#   alertes_am                                 les mêmes, vues par Alertmanager
#   code_http '<chemin>'                       code HTTP d'un chemin du frontend (localhost:8080)
#   attaque_rafale [secondes]                  simule un scanner de chemins (erreurs 404 et 400)
#   mdp_grafana                                affiche le mot de passe administrateur de Grafana
# ==============================================================================

_pf() {  # _pf <cible> <ports>
  pkill -f "kubectl port-forward -n monitoring $1 " 2>/dev/null
  kubectl port-forward -n monitoring "$1" "$2" >/dev/null 2>&1 &
  sleep 3
}
pf_loki()         { _pf svc/loki 3100:3100; curl -s http://localhost:3100/ready; echo; }
pf_prometheus()   { _pf svc/kube-prometheus-stack-prometheus 9090:9090; echo "Prometheus : http://localhost:9090"; }
pf_alertmanager() { _pf svc/kube-prometheus-stack-alertmanager 9093:9093; echo "Alertmanager : http://localhost:9093"; }

_assure() { curl -s -o /dev/null --max-time 2 "http://localhost:$1/" || "$2" >/dev/null; }  # rouvre le port-forward s'il est tombé
logql() {
  _assure 3100 pf_loki
  local fin debut; fin=$(date +%s); debut=$(( fin - 60 * ${2:-30} ))
  curl -s -G "http://localhost:3100/loki/api/v1/query_range" \
    --data-urlencode "query=$1" --data-urlencode "start=${debut}000000000" \
    --data-urlencode "end=${fin}000000000" --data-urlencode "limit=${3:-30}" \
    --data-urlencode "direction=forward" \
  | jq -r '.data.result[] | (.stream.pod // .stream.rule // "-") as $s | .values[] | "\($s) | \(.[1])"'
}
logql_count() {
  _assure 3100 pf_loki
  curl -s -G "http://localhost:3100/loki/api/v1/query" \
    --data-urlencode "query=$1" --data-urlencode "time=$(date +%s)000000000" \
  | jq -r '.data.result[] | "\(.metric | tostring) => \(.value[1])"'
}
promql() {
  _assure 9090 pf_prometheus
  curl -s -G "http://localhost:9090/api/v1/query" --data-urlencode "query=$1" \
  | jq -r '.data.result[] | "\(.metric | del(.__name__) | tostring) => \(.value[1])"'
}
regles_campus() {
  _assure 9090 pf_prometheus
  curl -s http://localhost:9090/api/v1/rules \
  | jq -r '.data.groups[] | select(.name=="campus-securite") | .rules[] | "\(.name) : \(.health)"'
}
alertes() {
  _assure 9090 pf_prometheus
  curl -s http://localhost:9090/api/v1/alerts \
  | jq -r '.data.alerts[] | select(.labels.alertname | test("^Campus|^Cluster")) | "\(.labels.alertname)\t\(.state)\t\(.annotations.summary)"'
}
alertes_am() {
  _assure 9093 pf_alertmanager
  curl -s http://localhost:9093/api/v2/alerts \
  | jq -r '.[] | select(.labels.alertname | test("^Campus|^Cluster")) | "\(.labels.alertname)\t\(.status.state)"'
}
code_http() { printf '%-22s %s\n' "$1" "$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:8080$1")"; }
attaque_rafale() {
  local fin=$((SECONDS + ${1:-90})) n=0
  while [ $SECONDS -lt $fin ]; do
    curl -s -o /dev/null "http://localhost:8080/api/admin/$RANDOM"
    curl -s -o /dev/null -X POST http://localhost:8080/api/applications -H 'Content-Type: application/json' -d '{}'
    n=$((n + 2)); sleep 0.2
  done
  echo "$n requêtes d'attaque envoyées en ${1:-90} s"
}
mdp_grafana() { kubectl get secret kube-prometheus-stack-grafana -n monitoring -o jsonpath='{.data.admin-password}' | base64 --decode; echo; }
echo "Fonctions pf_loki, pf_prometheus, pf_alertmanager, logql, logql_count, promql, regles_campus, alertes, alertes_am, code_http, attaque_rafale, mdp_grafana chargées."

# --- Falco (atelier 11) ---
regles_falco() {  # règles maison chargées, et erreurs éventuelles
  kubectl logs -n falco -l app.kubernetes.io/name=falco -c falco --tail=-1 --max-log-requests=5 | grep -iE 'campus-rules|error' | head -5
}
surveiller_falco() {  # flux des alertes Falco qui concernent campus (Ctrl+C pour arrêter)
  kubectl logs -n falco -l app.kubernetes.io/name=falco -c falco -f --max-log-requests=5 \
  | grep --line-buffered '^{' \
  | jq -r --unbuffered 'select(.output_fields["k8s.ns.name"]=="campus") | [.time[11:19], .priority, .rule, .output_fields["k8s.pod.name"]] | @tsv'
}
echo "Fonctions regles_falco et surveiller_falco chargées."
