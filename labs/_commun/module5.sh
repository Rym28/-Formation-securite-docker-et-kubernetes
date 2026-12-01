# ==============================================================================
# Outils du Module 5 (ateliers 13 et 14) — Bash (Linux, macOS) — sourcés par env.sh
# Ouvre ce fichier dans VS Code : chaque fonction regroupe quelques commandes
# kubectl / helm / trivy que tu connais déjà, pour garder les mêmes commandes qu'en PowerShell.
# Les résultats sont rangés dans ~/campus-app/securite/module5/.
# ------------------------------------------------------------------------------
#   deployer_campus [options helm]    helm upgrade campus avec les 3 surcouches + mot de passe
#   inventaire_images                 image et digest de chaque conteneur de campus (inventaire.txt)
#   scanner_images                    scan Trivy de chaque image de campus, compteurs (cve-avant.txt)
#   top_cve                           10 CVE CRITICAL/HIGH corrigeables de l'image la plus touchée
#   digest_campus <app>               digest de l'image exécutée par un composant (campus-backend…)
#   ecrire_digests [tag_postgres]     écrit campus-chart/values-digests.yaml (images par digest)
#   sonde_dispo <nom>                 sonde de disponibilité de l'API (2 req/s) en arrière-plan
#   bilan_sonde <nom>                 arrête la sonde et compte les réponses par code HTTP
#   candidature_temoin, compter_temoin   crée / compte la candidature « Temoin Module5 »
#   cible_postgres                    dernier correctif de postgres:16-alpine, avec son digest
#   noeud_postgres, noeud_maintenance worker de PostgreSQL / worker à mettre en maintenance
#   lancer_sonde_noeud <nœud>         pod « sonde » dans autre-equipe, épinglé sur ce nœud
#   bilan_sonde_noeud                 codes HTTP vus par ce pod « sonde »
# Atelier 14 :
#   kube_bench <nom>                  job kube-bench-<nom> lancé depuis le CronJob, rapport kube-bench-<nom>.txt
#   fails_kube_bench <nom>            contrôles [FAIL] de ce rapport
#   profilage                         option --profiling des pods kube-scheduler et kube-controller-manager
#   bench_conteneur <nom>             Docker Bench (section 5) sur campus-pg-audit, journal docker-bench-<nom>.log
#   bench_demon                       Docker Bench sur la configuration du démon Docker (section 2)
#   comparer_charts                   échecs HIGH/CRITICAL de trivy config : chart d'origine / chart durci
# ==============================================================================
export M5="$HOME/campus-app/securite/module5"
# Racine du dépôt de formation (contient campus-app/ tel que livré)
export FORMATION="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

deployer_campus() {
  # helm upgrade avec values-securise + values-resilience (+ values-digests s'il existe)
  local app="$HOME/campus-app" f=()
  f=(-f "$app/campus-chart/values-securise.yaml" -f "$app/campus-chart/values-resilience.yaml")
  [ -f "$app/campus-chart/values-digests.yaml" ] && f+=(-f "$app/campus-chart/values-digests.yaml")
  helm upgrade campus "$app/campus-chart" -n campus "${f[@]}" \
    --set database.credentials.password="$(cat "$app/securite/acces/db-password")" "$@"
}
inventaire_images() {
  kubectl get pods -n campus -o jsonpath='{range .items[*]}{range .status.containerStatuses[*]}{.image}{"  ->  "}{.imageID}{"\n"}{end}{end}' \
    | sort -u | tee "$M5/inventaire.txt"
}
scanner_images() {
  local img f
  mkdir -p "$M5/trivy"
  for img in $(kubectl get pods -n campus -o jsonpath='{range .items[*]}{.spec.containers[*].image}{"\n"}{end}' | sort -u); do
    f="$M5/trivy/$(echo "$img" | tr '/:@' '___').json"
    trivy image --quiet --scanners vuln --format json --output "$f" "$img"
    jq -r --arg img "$img" '[.Results[]?.Vulnerabilities[]?] as $v
      | ($v | map(select(.Severity=="CRITICAL")) | length) as $c
      | ($v | map(select(.Severity=="HIGH")) | length) as $h
      | ($v | map(select((.Severity=="CRITICAL" or .Severity=="HIGH") and ((.FixedVersion // "") != ""))) | length) as $k
      | "\($img)  CRITICAL=\($c)  HIGH=\($h)  corrigeables=\($k)"' "$f"
  done | tee "$M5/cve-avant.txt"
}
top_cve() {
  local f; f="$(ls -S "$M5"/trivy/*.json | head -1)"; echo "Rapport : $(basename "$f")"
  jq -r '.Results[]?.Vulnerabilities[]? | select(.Severity=="CRITICAL" or .Severity=="HIGH") | select((.FixedVersion // "") != "")
    | [.VulnerabilityID, .Severity, ((.CVSS.nvd.V3Score // 0)|tostring), .PkgName, .InstalledVersion, .FixedVersion] | @tsv' "$f" \
    | sort -t$'\t' -k3 -rn | head -10 | column -t
}
digest_campus() {
  kubectl get pods -n campus -l app.kubernetes.io/name="$1" -o jsonpath='{.items[0].status.containerStatuses[0].imageID}' | sed 's/.*@//'
}
ecrire_digests() {
  # Sans argument : backend seul (exercice 2) ; avec un tag postgres : les trois images
  local f="$HOME/campus-app/campus-chart/values-digests.yaml"
  {
    echo "# Épinglage par digest — atelier 13 (s'ajoute à values-securise.yaml et values-resilience.yaml)"
    [ -n "${1:-}" ] && printf 'database:\n  image:\n    tag: "%s"\n' "$1"
    printf 'backend:\n  image:\n    tag: "backend-1.0.0@%s"\n' "$(digest_campus campus-backend)"
    [ -n "${1:-}" ] && printf 'frontend:\n  image:\n    tag: "frontend-1.0.0@%s"\n' "$(digest_campus campus-frontend)"
  } > "$f"
  cat "$f"
}
sonde_dispo() {
  [ -f "$M5/dispo-$1.pid" ] && kill "$(cat "$M5/dispo-$1.pid")" 2>/dev/null
  ( for i in $(seq 1 1200); do curl -s -o /dev/null -w "%{http_code}\n" --max-time 2 http://localhost:8080/api/dashboard; sleep 0.5; done ) > "$M5/dispo-$1.log" 2>/dev/null &
  echo $! > "$M5/dispo-$1.pid"
  echo "sonde $1 lancée (2 requêtes/s sur /api/dashboard, 10 min au plus)"
}
bilan_sonde() {
  kill "$(cat "$M5/dispo-$1.pid")" 2>/dev/null; rm -f "$M5/dispo-$1.pid"
  sort "$M5/dispo-$1.log" | uniq -c | sed 's/^ *\([0-9]*\) \(.*\)/\1 x HTTP \2/'
}
candidature_temoin() {
  local offre
  offre=$(curl -s http://localhost:8080/api/internships | jq '[.[]|select(.status=="PUBLISHED")][0].id')
  curl -s -X POST http://localhost:8080/api/applications -H 'Content-Type: application/json' \
    -d "{\"studentName\":\"Temoin Module5\",\"studentEmail\":\"temoin.module5@example.com\",\"track\":\"securite\",\"notes\":\"candidature avant mise a jour\",\"offerId\":${offre}}" \
    | jq -r '"candidature \(.id) créée : \(.studentName)"'
}
compter_temoin() { echo "candidatures témoin : $(curl -s http://localhost:8080/api/applications | jq '[.[]|select(.studentName=="Temoin Module5")]|length')"; }
cible_postgres() {
  local patch ref
  patch=$(docker run --rm postgres:16-alpine postgres --version | awk '{print $3}')
  docker pull -q "postgres:${patch}-alpine" >/dev/null
  ref=$(docker inspect --format '{{index .RepoDigests 0}}' "postgres:${patch}-alpine")
  echo "${patch}-alpine@${ref#*@}"
}
noeud_postgres() { kubectl get pod -n campus -l app.kubernetes.io/name=campus-postgres -o jsonpath='{.items[0].spec.nodeName}'; }
noeud_maintenance() {
  kubectl get nodes -l '!node-role.kubernetes.io/control-plane' -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' \
    | grep -vx "$(noeud_postgres)" | head -1
}
lancer_sonde_noeud() {
  kubectl apply -f - << EOF
apiVersion: v1
kind: Pod
metadata: {name: sonde, namespace: autre-equipe, labels: {run: sonde}}
spec:
  nodeName: $1
  restartPolicy: Never
  containers:
    - name: sonde
      image: curlimages/curl:8.11.0
      command: ["sh", "-c", "for i in \$(seq 1 360); do curl -s -o /dev/null -w '%{http_code}\\\\n' --max-time 2 http://campus-frontend.campus:8080/api/dashboard; sleep 0.5; done"]
EOF
}
bilan_sonde_noeud() { kubectl logs sonde -n autre-equipe | sort | uniq -c | sed 's/^ *\([0-9]*\) \(.*\)/\1 x HTTP \2/'; }

# --- Atelier 14 ---
kube_bench() {
  kubectl delete job "kube-bench-$1" -n audit --ignore-not-found >/dev/null
  kubectl create job "kube-bench-$1" --from=cronjob/kube-bench-hebdo -n audit
  kubectl wait --for=condition=complete "job/kube-bench-$1" -n audit --timeout=180s >/dev/null
  kubectl logs -n audit "job/kube-bench-$1" > "$M5/kube-bench-$1.txt"
  grep -A4 "== Summary total ==" "$M5/kube-bench-$1.txt"
}
fails_kube_bench() { grep "^\[FAIL\]" "$M5/kube-bench-$1.txt"; }
profilage() {
  local c opt
  for c in kube-scheduler kube-controller-manager; do
    opt=$(kubectl get pod -n kube-system -l component=$c -o jsonpath='{.items[0].spec.containers[0].command}' | tr ',[]"' '\n' | grep -e '^--profiling' | tr '\n' ' ')
    printf '%-25s %s\n' "$c" "${opt:-(absente : profilage actif par défaut)}"
  done
}
_docker_bench() {
  docker run --rm --net host --pid host --userns host --cap-add audit_control \
    -v /var/run/docker.sock:/var/run/docker.sock:ro -v /etc:/etc:ro -v "$M5:/sortie" \
    formation/docker-bench-security:1.6.0 "$@"
}
bench_conteneur() {
  rm -f "$M5/docker-bench-$1.log"   # Docker Bench ajoute au journal existant : on repart d'un journal vide
  _docker_bench -c container_runtime -i campus-pg-audit -l "/sortie/docker-bench-$1.log" >/dev/null 2>&1
  sed 's/\x1b\[[0-9;]*m//g' "$M5/docker-bench-$1.log" | grep -E '^\[WARN\] [0-9]' | tee /dev/stderr | wc -l | sed 's/^ */=> /; s/$/ contrôles en WARN/'
}
bench_demon() { _docker_bench -c docker_daemon_configuration 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g' | grep -E '^\[WARN\] [0-9]'; }
_echecs_chart() {  # _echecs_chart <chart> [values…] : échecs HIGH/CRITICAL de trivy config (JSON)
  local chart="$1" v=(); shift
  for x in "$@"; do v+=(--helm-values "$x"); done
  trivy config --quiet --severity HIGH,CRITICAL --format json "${v[@]}" "$chart" | jq -c '[.Results[]?.Misconfigurations[]? | select(.Status=="FAIL")]'
}
comparer_charts() {
  local c="$HOME/campus-app/campus-chart" o d
  o=$(_echecs_chart "$FORMATION/campus-app/campus-chart")
  d=$(_echecs_chart "$c" "$c/values-securise.yaml" "$c/values-resilience.yaml" "$c/values-digests.yaml")
  echo "Chart d'origine : $(echo "$o" | jq length) échecs HIGH/CRITICAL"
  echo "Chart durci     : $(echo "$d" | jq length) échecs HIGH/CRITICAL"
  echo "$d" | jq -r '.[] | "  \(.Severity)  \(.ID)  \(.Title)"' | sort -u
}
echo "Outils du Module 5 chargés : deployer_campus, inventaire_images, scanner_images, top_cve, ecrire_digests, sonde_dispo, bilan_sonde…"
