#!/usr/bin/env bash
# ==============================================================================
# Atelier fil rouge du Module 5 — Auto-évaluation du plan de durcissement et des quick wins appliqués
#
# Usage : bash scripts/verifier-plan.sh [PLAN] [RISQUES]       plan (E1-E7) + cluster (E8-E14)
#         bash scripts/verifier-plan.sh --plan-seulement [PLAN] [RISQUES]
#         bash scripts/verifier-plan.sh --indicateurs           indicateurs bruts (clé=valeur)
#   PLAN    : défaut ~/campus-app/securite/PLAN-DURCISSEMENT.md
#   RISQUES : défaut ~/campus-app/securite/RISQUES.md
#   NS      : (variable) namespace du contexte existant, défaut campus-legacy
#   AVANT   : (variable) indicateurs de départ, défaut $HOME/campus-app/securite/module5/legacy-avant.txt
#
# E1 à E7 contrôlent le livrable PLAN-DURCISSEMENT.md, E8 à E14 les quick wins
# appliqués au contexte existant. Chaque exigence affiche OK ou KO.
# Le script ne modifie rien, sauf un pod de test éphémère (verif-plan-…) supprimé aussitôt.
# Prérequis : bash, awk, grep ; kubectl et jq pour la partie cluster.
# ==============================================================================
set -u

MODE=complet
case "${1:-}" in
  --plan-seulement) MODE=plan; shift ;;
  --indicateurs)    MODE=indicateurs; shift ;;
esac
PLAN="${1:-$HOME/campus-app/securite/PLAN-DURCISSEMENT.md}"
RISQUES="${2:-$HOME/campus-app/securite/RISQUES.md}"
NS="${NS:-campus-legacy}"
AVANT="${AVANT:-$HOME/campus-app/securite/module5/legacy-avant.txt}"
K="kubectl --request-timeout=15s"
AUJOURDHUI="$(date +%F)"
ok=0; ko=0; DETAIL=""; CLUSTER_ERR=""

check() {  # check "<exigence>" <fonction> : la fonction renvoie 0 (OK) ou 1 (KO) et peut remplir DETAIL
  local label="$1"; shift
  DETAIL=""
  if "$@" >/dev/null 2>&1; then printf '  [OK] %s\n' "$label"; ok=$((ok + 1))
  else
    printf '  [KO] %s\n' "$label"; ko=$((ko + 1))
    [ -n "$DETAIL" ] && printf '%s\n' "$DETAIL" | sed 's/^/       → /'
  fi
  return 0
}

# ---------- Lecture du plan (Markdown) ----------
section() {      # lignes d'une section "## …" dont le titre correspond à l'expression $1
  awk -v re="$1" '/^## / { f = ($0 ~ re); next } f' "$PLAN"
}
sous_section() { # lignes d'une sous-section "### …" dont le titre correspond à $1
  awk -v re="$1" '/^### / { f = ($0 ~ re); next } /^## / { f = 0 } f' "$PLAN"
}
donnees() {      # lignes de données des tableaux lus sur l'entrée (sans en-têtes ni séparateurs), \| neutralisé
  grep '^[[:space:]]*|' | sed 's/\\|/¦/g' | awk '
    /^[[:space:]]*\|[[:space:]:|-]+\|[[:space:]]*$/ { prec = ""; next }
    { if (prec != "") print prec; prec = $0 }
    END { if (prec != "") print prec }'
}
DATE_RE='[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'

e1_structure() {
  [ -f "$PLAN" ] || { DETAIL="fichier absent : $PLAN"; return 1; }
  local manque="" t reste
  for t in '^## 0\..*[Tt]raçabilit' '^## 1\..*[Dd]iagnostic' '^## 2\..*[Pp]rincipes' '^## 3\..*[Pp]hases' \
           '^### Phase 1' '^### Phase 2' '^### Phase 3' '^## 4\..*[Ee]xceptions' \
           '^## 5\..*[Ff]euille de route' '^### 5\.1' '^### 5\.2' '^### 5\.3'; do
    grep -qE "$t" "$PLAN" || manque="$manque  « ${t#^} »"
  done
  reste=$(grep -cE '<(…|\.\.\.|à compléter|AAAA)[^>]*>|_{4,}|AAAA-MM-JJ' "$PLAN")
  [ -z "$manque" ] && [ "$reste" -eq 0 ] && return 0
  [ -n "$manque" ] && DETAIL="section(s) absente(s) :$manque"
  if [ "$reste" -gt 0 ]; then
    DETAIL="${DETAIL:+$DETAIL
}$reste ligne(s) encore à compléter, dont : $(grep -nE '<(…|\.\.\.|à compléter|AAAA)[^>]*>|_{4,}|AAAA-MM-JJ' "$PLAN" | head -3 | cut -c1-70 | tr '\n' ' ')"
  fi
  return 1
}

e2_diagnostic() {
  [ -f "$PLAN" ] || { DETAIL="plan absent"; return 1; }
  local s n
  s="$(section '^## 1\.')"
  printf '%s\n' "$s" | grep -qi 'kube-bench' || { DETAIL="la section 1 ne cite pas le résultat kube-bench"; return 1; }
  n=$(printf '%s\n' "$s" | donnees | awk -F'|' '$4 ~ /[0-9]/ && $5 ~ /[0-9]/' | wc -l)
  [ "$n" -ge 6 ] && return 0
  DETAIL="$n indicateur(s) chiffré(s) avant ET après phase 1 dans la section 1 (6 attendus)"
  return 1
}

e3_tracabilite() {
  [ -f "$PLAN" ] || { DETAIL="plan absent"; return 1; }
  [ -f "$RISQUES" ] || { DETAIL="liste de risques absente : $RISQUES"; return 1; }
  local ids s id ligne manquants="" incomplets=""
  ids=$(grep -E '^[[:space:]]*\|[[:space:]]*R[0-9]+[[:space:]]*\|' "$RISQUES" | sed 's/\\|/¦/g' \
        | awk -F'|' '{ id = $2; r = $3; gsub(/[[:space:]]/, "", id); gsub(/^[[:space:]]+|[[:space:]]+$/, "", r); if (r != "") print id }' \
        | sort -u -V)
  [ -n "$ids" ] || { DETAIL="aucun risque R1, R2… renseigné dans $RISQUES"; return 1; }
  s="$(section '^## 0\.' | donnees)"
  for id in $ids; do
    ligne=$(printf '%s\n' "$s" | awk -F'|' -v id="$id" '{ c = $2; gsub(/[[:space:]]/, "", c); if (c == id) { print; exit } }')
    if [ -z "$ligne" ]; then manquants="$manquants $id"; continue; fi
    printf '%s\n' "$ligne" | awk -F'|' '{ st = $4; m = $5; gsub(/[[:space:]]/, "", st)
      if (st == "" || (m !~ /(P1|P2|C)-[0-9]/ && tolower(m) !~ /exception/)) exit 1 }' || incomplets="$incomplets $id"
  done
  [ -z "$manquants" ] && [ -z "$incomplets" ] && return 0
  [ -n "$manquants" ] && DETAIL="risque(s) absent(s) de la section 0 :$manquants"
  [ -n "$incomplets" ] && DETAIL="${DETAIL:+$DETAIL
}sans statut ou sans mesure (P1-…, P2-…, C-…) ni exception :$incomplets"
  return 1
}

mesures() { section '^## 3\.' | grep -E '^[[:space:]]*\|[[:space:]]*(P1|P2|C)-[0-9]+[[:space:]]*\|' | sed 's/\\|/¦/g'; }

e4_phases() {
  [ -f "$PLAN" ] || { DETAIL="plan absent"; return 1; }
  local m n1 n2 n3 objs o manque=""
  m="$(mesures)"
  n1=$(printf '%s\n' "$m" | grep -cE '^[[:space:]]*\|[[:space:]]*P1-')
  n2=$(printf '%s\n' "$m" | grep -cE '^[[:space:]]*\|[[:space:]]*P2-')
  n3=$(printf '%s\n' "$m" | grep -cE '^[[:space:]]*\|[[:space:]]*C-')
  objs=$(printf '%s\n' "$m" | awk -F'|' '{ print $10 }' | tr -cd '0-9')
  for o in 1 2 3 4; do case "$objs" in *"$o"*) ;; *) manque="$manque $o" ;; esac; done
  if [ "$n1" -ge 4 ] && [ "$n2" -ge 3 ] && [ "$n3" -ge 3 ] && [ $((n1 + n2 + n3)) -ge 12 ] && [ -z "$manque" ] \
     && printf '%s\n' "$m" | grep -qiE 'docker|compose|démon|daemon'; then return 0; fi
  DETAIL="mesures : $n1 quick wins (≥ 4), $n2 moyen terme (≥ 3), $n3 continues (≥ 3), total $((n1 + n2 + n3)) (≥ 12)"
  [ -n "$manque" ] && DETAIL="$DETAIL
objectif(s) Dawan absent(s) de la colonne Obj. :$manque"
  printf '%s\n' "$m" | grep -qiE 'docker|compose|démon|daemon' || DETAIL="$DETAIL
aucune mesure ne couvre le volet Docker (compose, hôte, démon)"
  return 1
}

e5_mesures_completes() {
  [ -f "$PLAN" ] || { DETAIL="plan absent"; return 1; }
  local m fautes
  m="$(mesures)"
  [ -n "$m" ] || { DETAIL="aucune mesure P1-…, P2-…, C-… dans la section 3"; return 1; }
  fautes=$(printf '%s\n' "$m" | awk -F'|' -v dre="$DATE_RE" '
    function t(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
    { id = t($2); pb = ""
      if (NF < 11) pb = pb " colonnes manquantes"
      if (t($7) == "") pb = pb " responsable"
      if (id ~ /^P[12]-/ && $8 !~ dre) pb = pb " échéance datée (AAAA-MM-JJ)"
      if (id ~ /^C-/ && t($8) == "") pb = pb " fréquence"
      if (index($9, "`") == 0 && tolower($9) !~ /kpi/) pb = pb " vérification observable (commande entre backquotes ou KPI)"
      if (pb != "") print id " :" pb }')
  [ -z "$fautes" ] && return 0
  DETAIL="$fautes"
  return 1
}

e6_exceptions() {
  [ -f "$PLAN" ] || { DETAIL="plan absent"; return 1; }
  local lignes n fautes
  lignes="$(section '^## 4\.' | donnees)"
  n=$(printf '%s\n' "$lignes" | grep -c '|')
  fautes=$(printf '%s\n' "$lignes" | grep '|' | awk -F'|' -v dre="$DATE_RE" -v auj="$AUJOURDHUI" '
    function t(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
    { pb = ""
      if (t($3) == "") pb = pb " raison"
      if (t($4) == "") pb = pb " contrôle compensatoire"
      if (t($5) == "") pb = pb " responsable"
      if (match($6, dre)) { d = substr($6, RSTART, RLENGTH); if (d < auj) pb = pb " date de revue dépassée (" d ")" }
      else pb = pb " date de revue (AAAA-MM-JJ)"
      if (pb != "") print t($2) " :" pb }')
  [ "$n" -ge 2 ] && [ -z "$fautes" ] && return 0
  DETAIL="$n exception(s) (2 attendues au moins)"
  [ -n "$fautes" ] && DETAIL="$DETAIL
$fautes"
  return 1
}

e7_feuille_route() {
  [ -f "$PLAN" ] || { DETAIL="plan absent"; return 1; }
  local kpi n fautes mat rythme nr
  kpi="$(sous_section '^### 5\.2' | donnees)"
  n=$(printf '%s\n' "$kpi" | grep -c '|')
  fautes=$(printf '%s\n' "$kpi" | grep '|' | awk -F'|' '
    function t(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
    { pb = ""
      if ($4 !~ /[0-9]/) pb = pb " départ"
      if ($5 !~ /[0-9]/) pb = pb " après phase 1"
      if ($6 !~ /[0-9]/) pb = pb " cible"
      if (t($7) == "") pb = pb " fréquence"
      if (pb != "") print t($2) " : valeur manquante ou non chiffrée :" pb }')
  mat="$(sous_section '^### 5\.1')"
  rythme="$(sous_section '^### 5\.3' | donnees)"
  nr=$(printf '%s\n' "$rythme" | grep '|' | awk -F'|' '{ v = 1; for (i = 2; i < NF; i++) { c = $i; gsub(/[[:space:]]/, "", c); if (c == "") v = 0 } ; if (v) n++ } END { print n + 0 }')
  if [ "$n" -ge 6 ] && [ -z "$fautes" ] && [ "$nr" -ge 4 ] \
     && printf '%s\n' "$mat" | grep -qE 'Niveau de départ[^:]*:[[:space:]]*[0-3]' \
     && printf '%s\n' "$mat" | grep -qE 'Après phase 1[^:]*:[[:space:]]*[0-3]' \
     && printf '%s\n' "$mat" | grep -qE 'Cible[^:]*:[[:space:]]*[0-3]'; then return 0; fi
  DETAIL="$n KPI (6 attendus au moins, chacun avec départ, après phase 1 et cible chiffrés, et une fréquence) ; $nr ligne(s) complète(s) de rythme de revue (4 attendues)"
  [ -n "$fautes" ] && DETAIL="$DETAIL
$fautes"
  printf '%s\n' "$mat" | grep -qE 'Niveau de départ[^:]*:[[:space:]]*[0-3]' || DETAIL="$DETAIL
section 5.1 : niveaux de maturité (départ, après phase 1, cible) non chiffrés de 0 à 3"
  return 1
}

# ---------- Mesures dans le cluster (lecture seule) ----------
PODS='{"items":[]}'; NETPOL='{"items":[]}'; QUOTAS='{"items":[]}'; DEPLOYS='{"items":[]}'
NB_LR=0; PSA=""; SA_DROITS=""; CLUSTER_OK=0

lire_cluster() {
  command -v kubectl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 || { CLUSTER_ERR="kubectl ou jq absent"; return 1; }
  $K get namespace "$NS" >/dev/null 2>&1 || { CLUSTER_ERR="namespace $NS introuvable (relance 02-preparer-environnement.sh)"; return 1; }
  PODS=$($K get pods -n "$NS" -o json 2>/dev/null | jq -c '{items: [.items[]
          | select(.metadata.name | startswith("verif-plan-") | not)
          | select(.status.phase == "Running" or .status.phase == "Pending")]}') || PODS='{"items":[]}'
  NETPOL=$($K get networkpolicy -n "$NS" -o json 2>/dev/null) || NETPOL='{"items":[]}'
  QUOTAS=$($K get resourcequota -n "$NS" -o json 2>/dev/null) || QUOTAS='{"items":[]}'
  DEPLOYS=$($K get deployment -n "$NS" -o json 2>/dev/null) || DEPLOYS='{"items":[]}'
  NB_LR=$($K get limitrange -n "$NS" --no-headers 2>/dev/null | wc -l)
  PSA=$($K get namespace "$NS" -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/enforce}' 2>/dev/null)
  local sa
  SA_DROITS=""
  for sa in $($K get serviceaccount -n "$NS" -o jsonpath='{.items[*].metadata.name}' 2>/dev/null); do
    if [ "$($K auth can-i get secrets -n "$NS" --as="system:serviceaccount:$NS:$sa" 2>/dev/null)" = yes ] \
       || [ "$($K auth can-i create pods -n "$NS" --as="system:serviceaccount:$NS:$sa" 2>/dev/null)" = yes ]; then
      SA_DROITS="$SA_DROITS $sa"
    fi
  done
  CLUSTER_OK=1
}

jqp() { printf '%s' "$PODS" | jq -r "$1"; }
ind_pods()        { jqp '.items | length'; }
ind_pods_root()   { jqp '[.items[] | . as $p | select(([.spec.containers[], (.spec.initContainers // [])[]] | map(
                        ((if .securityContext.runAsNonRoot != null then .securityContext.runAsNonRoot
                          else ($p.spec.securityContext.runAsNonRoot // false) end) == true)
                        and ((if .securityContext.runAsUser != null then .securityContext.runAsUser
                              else ($p.spec.securityContext.runAsUser // 1) end) != 0)) | all) | not)] | length'; }
ind_pods_token()  { jqp '[.items[] | select([.spec.volumes[]? | .projected.sources[]? | select(.serviceAccountToken)] | length > 0)] | length'; }
ind_pods_sa_def() { jqp '[.items[] | select((.spec.serviceAccountName // "default") == "default")] | length'; }
ind_img_tag()     { jqp '[.items[].spec | (.containers[], (.initContainers // [])[]) | .image | select(test("@sha256:[0-9a-f]{64}$") | not)] | length'; }
ind_sans_ress()   { jqp '[.items[].spec.containers[] | select((.resources.requests.cpu and .resources.requests.memory and .resources.limits.cpu and .resources.limits.memory) | not)] | length'; }
ind_netpol()      { printf '%s' "$NETPOL" | jq '.items | length'; }
ind_deny()        { printf '%s' "$NETPOL" | jq '[.items[] | select(
                        ((.spec.podSelector.matchLabels // {}) | length) == 0 and ((.spec.podSelector.matchExpressions // []) | length) == 0
                        and ((.spec.policyTypes // []) | map(select(. == "Ingress")) | length) > 0
                        and ((.spec.policyTypes // []) | map(select(. == "Egress")) | length) > 0
                        and ((.spec.ingress // []) | length) == 0 and ((.spec.egress // []) | length) == 0)] | length'; }
ind_quota()       { printf '%s' "$QUOTAS" | jq '.items | length'; }
ind_sa_droits()   { set -- $SA_DROITS; echo $#; }

INDICATEURS="pods pods_root pods_token pods_sa_default sa_avec_droits netpol default_deny psa_enforce images_par_tag conteneurs_sans_ressources resourcequota limitrange"
libelle() {
  case "$1" in
    pods) echo "Pods applicatifs" ;;
    pods_root) echo "Pods dont un conteneur peut tourner en root" ;;
    pods_token) echo "Pods avec token ServiceAccount monté" ;;
    pods_sa_default) echo "Pods sous le ServiceAccount default" ;;
    sa_avec_droits) echo "ServiceAccounts pouvant lire les Secrets ou créer des pods" ;;
    netpol) echo "NetworkPolicies" ;;
    default_deny) echo "NetworkPolicy default-deny (Ingress + Egress)" ;;
    psa_enforce) echo "Pod Security Admission (enforce)" ;;
    images_par_tag) echo "Conteneurs dont l'image n'est pas épinglée par digest" ;;
    conteneurs_sans_ressources) echo "Conteneurs sans requests/limits CPU et mémoire" ;;
    resourcequota) echo "ResourceQuota" ;;
    limitrange) echo "LimitRange" ;;
  esac
}
valeur() {
  case "$1" in
    pods) ind_pods ;; pods_root) ind_pods_root ;; pods_token) ind_pods_token ;;
    pods_sa_default) ind_pods_sa_def ;; sa_avec_droits) ind_sa_droits ;; netpol) ind_netpol ;;
    default_deny) ind_deny ;; psa_enforce) echo "${PSA:-aucun}" ;; images_par_tag) ind_img_tag ;;
    conteneurs_sans_ressources) ind_sans_ress ;; resourcequota) ind_quota ;; limitrange) echo "$NB_LR" ;;
  esac
}

pod_test() {  # pod_test <commande sh> : lance un pod busybox éphémère conforme à PSA restricted, renvoie sa sortie
  local nom="verif-plan-$$-$RANDOM" phase="" i
  POD_TEST="$nom"
  $K create -n "$NS" -f - >/dev/null 2>&1 << EOF || { echo "NON-LANCE"; return 0; }
{"apiVersion":"v1","kind":"Pod","metadata":{"name":"$nom","labels":{"app.kubernetes.io/name":"verif-plan"}},
 "spec":{"restartPolicy":"Never","automountServiceAccountToken":false,
  "securityContext":{"runAsNonRoot":true,"runAsUser":65534,"runAsGroup":65534,"seccompProfile":{"type":"RuntimeDefault"}},
  "containers":[{"name":"test","image":"busybox:1.36.1","command":["sh","-c",$(printf '%s' "$1" | jq -Rs .)],
   "securityContext":{"allowPrivilegeEscalation":false,"readOnlyRootFilesystem":true,"capabilities":{"drop":["ALL"]}},
   "resources":{"requests":{"cpu":"10m","memory":"16Mi"},"limits":{"cpu":"100m","memory":"32Mi"}}}]}}
EOF
  for i in $(seq 1 30); do
    phase=$($K get pod "$nom" -n "$NS" -o jsonpath='{.status.phase}' 2>/dev/null)
    case "$phase" in Succeeded|Failed) break ;; esac
    sleep 2
  done
  $K logs "$nom" -n "$NS" 2>/dev/null | tail -1
  $K delete pod "$nom" -n "$NS" --ignore-not-found --wait=false >/dev/null 2>&1
  POD_TEST=""
}
POD_TEST=""
trap '[ -n "$POD_TEST" ] && kubectl delete pod "$POD_TEST" -n "$NS" --ignore-not-found --wait=false >/dev/null 2>&1' EXIT

besoin_cluster() { [ "$CLUSTER_OK" -eq 1 ] || { DETAIL="$CLUSTER_ERR"; return 1; }; }

e8_psa() {
  besoin_cluster || return 1
  case "$PSA" in baseline|restricted) return 0 ;; esac
  DETAIL="label pod-security.kubernetes.io/enforce du namespace $NS : ${PSA:-absent}"
  return 1
}
e9_non_root() {
  besoin_cluster || return 1
  local n r; n=$(ind_pods); r=$(ind_pods_root)
  [ "$n" -ge 1 ] && [ "$r" -eq 0 ] && return 0
  DETAIL="$r pod(s) sur $n sans runAsNonRoot: true effectif (ou avec runAsUser: 0) : $(jqp '[.items[] | .metadata.name] | join(" ")' | cut -c1-120)"
  return 1
}
e10_identite() {
  besoin_cluster || return 1
  local d t s; d=$(ind_pods_sa_def); t=$(ind_pods_token); s=$(ind_sa_droits)
  [ "$(ind_pods)" -ge 1 ] && [ "$d" -eq 0 ] && [ "$t" -eq 0 ] && [ "$s" -eq 0 ] && return 0
  DETAIL="pods sous SA default : $d ; pods avec token monté : $t ; SA pouvant lire les Secrets ou créer des pods : $s${SA_DROITS:+ ($SA_DROITS )}"
  return 1
}
e11_reseau() {
  besoin_cluster || return 1
  local deny r1 r2
  deny=$(ind_deny)
  r1=$(pod_test 'if timeout 5 wget -q -T 3 -O /dev/null http://campus-backend:8080/actuator/health; then echo OUVERT; else echo BLOQUE; fi')
  r2=$(timeout 25 $K exec -n "$NS" deploy/campus-backend -c backend -- \
        bash -c 'if timeout 3 bash -c "</dev/tcp/example.com/80" 2>/dev/null; then echo OUVERT; else echo BLOQUE; fi' 2>/dev/null | tail -1)
  [ "$deny" -ge 1 ] && [ "$r1" = BLOQUE ] && [ "$r2" = BLOQUE ] && return 0
  DETAIL="NetworkPolicy default-deny (podSelector vide, Ingress + Egress, aucune règle) : $deny
pod quelconque du namespace → campus-backend:8080 : ${r1:-?} (BLOQUE attendu)
campus-backend → example.com:80 (Internet) : ${r2:-?} (BLOQUE attendu)"
  return 1
}
e12_digests() {
  besoin_cluster || return 1
  local n; n=$(ind_img_tag)
  [ "$(ind_pods)" -ge 1 ] && [ "$n" -eq 0 ] && return 0
  DETAIL="$n conteneur(s) non épinglé(s) : $(jqp '[.items[].spec.containers[].image | select(test("@sha256:") | not)] | unique | join(" ")')"
  return 1
}
e13_ressources() {
  besoin_cluster || return 1
  local r q min
  r=$(ind_sans_ress); q=$(ind_quota)
  min=$(printf '%s' "$QUOTAS" | jq -r '[.items[].spec.hard.secrets // empty | tonumber] | min // "aucun"')
  if [ "$r" -eq 0 ] && [ "$q" -ge 1 ] && [ "$NB_LR" -ge 1 ] && { [ "$min" = aucun ] || [ "$min" -ge 30 ]; }; then return 0; fi
  DETAIL="conteneurs sans requests/limits : $r ; ResourceQuota : $q ; LimitRange : $NB_LR"
  [ "$min" != aucun ] && [ "$min" -lt 30 ] && DETAIL="$DETAIL ; quota de Secrets à $min (< 30 : chaque révision Helm crée un Secret)"
  return 1
}
e14_service() {
  besoin_cluster || return 1
  local nd ko_d sante
  nd=$(printf '%s' "$DEPLOYS" | jq '.items | length')
  ko_d=$(printf '%s' "$DEPLOYS" | jq -r '[.items[] | select((.status.availableReplicas // 0) < .spec.replicas or .spec.replicas == 0) | .metadata.name] | join(" ")')
  sante=$(timeout 25 $K exec -n "$NS" deploy/campus-frontend -c frontend -- \
          wget -q -T 5 -O - http://campus-backend:8080/actuator/health 2>/dev/null)
  [ "$nd" -ge 3 ] && [ -z "$ko_d" ] && printf '%s' "$sante" | grep -q '"UP"' && return 0
  DETAIL="Deployments : $nd (3 attendus) ; indisponibles : ${ko_d:-aucun} ; santé du backend vue du frontend : ${sante:-pas de réponse}"
  return 1
}

# ---------- Exécution ----------
if [ "$MODE" = indicateurs ]; then
  lire_cluster || { echo "# $CLUSTER_ERR" >&2; exit 2; }
  echo "# Indicateurs du contexte existant : namespace $NS, $(date '+%F %H:%M')"
  for i in $INDICATEURS; do echo "$i=$(valeur "$i")"; done
  exit 0
fi

echo "=== Le livrable : $PLAN ==="
check "E1 Plan structuré (sections 0 à 5, phases 1 à 3) et aucun champ du gabarit à compléter" e1_structure
check "E2 Diagnostic chiffré : résultat kube-bench et au moins 6 indicateurs avant / après phase 1" e2_diagnostic
check "E3 Chaque risque de RISQUES.md est tracé (statut + mesure ou exception)" e3_tracabilite
check "E4 Au moins 12 mesures en 3 phases, objectifs Dawan 1 à 4 et volet Docker couverts" e4_phases
check "E5 Chaque mesure a un responsable, une échéance datée (ou une fréquence) et une vérification observable" e5_mesures_completes
check "E6 Au moins 2 exceptions justifiées, avec contrôle compensatoire, responsable et date de revue à venir" e6_exceptions
check "E7 Feuille de route : maturité chiffrée, au moins 6 KPI (départ, après phase 1, cible, fréquence), rythme de revue" e7_feuille_route

if [ "$MODE" = complet ]; then
  CLUSTER_ERR=""
  lire_cluster
  echo "=== Les quick wins appliqués au contexte existant : namespace $NS ==="
  check "E8 Pod Security Admission au moins baseline en enforce" e8_psa
  check "E9 Aucun conteneur ne peut tourner en root (runAsNonRoot effectif, UID ≠ 0)" e9_non_root
  check "E10 ServiceAccount dédié par pod, aucun token monté, aucun droit hérité sur les Secrets ou les pods" e10_identite
  check "E11 Réseau en refus par défaut : un pod quelconque ne joint pas le backend, le backend ne joint pas Internet" e11_reseau
  check "E12 Toutes les images sont épinglées par digest" e12_digests
  check "E13 requests/limits sur chaque conteneur, ResourceQuota et LimitRange posés" e13_ressources
  check "E14 Le service est toujours rendu : Deployments disponibles, le frontend obtient UP du backend" e14_service

  if [ "$CLUSTER_OK" -eq 1 ]; then
    echo ""
    echo "=== Indicateurs du contexte existant ($NS) ==="
    printf '  %-58s %-10s %s\n' "Indicateur" "Départ" "Maintenant"
    for i in $INDICATEURS; do
      av=$(grep -E "^$i=" "$AVANT" 2>/dev/null | head -1 | cut -d= -f2-)
      printf '  %-58s %-10s %s\n' "$(libelle "$i")" "${av:-?}" "$(valeur "$i")"
    done
    [ -f "$AVANT" ] || echo "  (indicateurs de départ absents : $AVANT est créé par 02-preparer-environnement)"
  fi
fi

echo ""
echo "Résultat : ${ok} OK, ${ko} KO"
if [ "$ko" -eq 0 ]; then if [ "$MODE" = plan ]; then echo "Tous les voyants sont au vert : plan complet."; else echo "Tous les voyants sont au vert : plan complet et phase 1 appliquée."; fi; else exit 1; fi
