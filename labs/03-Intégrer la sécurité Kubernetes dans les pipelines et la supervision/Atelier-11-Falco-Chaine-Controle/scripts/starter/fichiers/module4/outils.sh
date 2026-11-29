# Fonctions d'interrogation de Loki et Prometheus — à charger avec : source outils.sh
logql() {
  # logql '<requête LogQL>' ["30 minutes ago"] [limite]
  curl -s -G "http://localhost:3100/loki/api/v1/query_range" \
    --data-urlencode "query=$1" \
    --data-urlencode "start=$(date -d "${2:-30 minutes ago}" +%s)000000000" \
    --data-urlencode "end=$(date +%s)000000000" \
    --data-urlencode "limit=${3:-30}" \
    --data-urlencode "direction=forward" \
  | jq -r '.data.result[] | (.stream.pod // .stream.rule // .stream.source // "-") as $s | .values[] | "\($s) | \(.[1])"'
}
logql_count() {
  # logql_count '<requête métrique LogQL>'
  curl -s -G "http://localhost:3100/loki/api/v1/query" \
    --data-urlencode "query=$1" --data-urlencode "time=$(date +%s)000000000" \
  | jq -r '.data.result[] | "\(.metric | tostring) => \(.value[1])"'
}
promql() {
  # promql '<requête PromQL>'
  curl -s -G "http://localhost:9090/api/v1/query" --data-urlencode "query=$1" \
  | jq -r '.data.result[] | "\(.metric | del(.__name__) | tostring) => \(.value[1])"'
}
