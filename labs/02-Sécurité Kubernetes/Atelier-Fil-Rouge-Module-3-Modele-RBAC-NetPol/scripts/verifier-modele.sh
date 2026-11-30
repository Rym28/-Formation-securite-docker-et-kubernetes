#!/usr/bin/env bash
# ==============================================================================
# Atelier fil rouge du Module 3 — Auto-évaluation du modèle RBAC et Network Policies d'entreprise
#
# Usage : bash scripts/verifier-modele.sh [--detail] [<MODELE-RBAC-NETPOL.md>]
#   défaut : ~/campus-app/securite/MODELE-RBAC-NETPOL.md
#   --detail : affiche aussi les sous-tests réussis (par défaut : seulement les échecs)
#
# Chaque exigence du cahier des charges (E1 à E14) affiche OK ou KO ; une exigence
# est OK quand TOUS ses sous-tests passent (droits accordés ET refusés, flux
# ouverts ET bloqués).
#
# Le script ne modifie rien, sauf :
#   - des pods de test éphémères (label verif-modele=sonde) dans traefik, monitoring
#     et campus-dev, supprimés à la fin (même en cas d'interruption) ;
#   - si le namespace monitoring n'existe pas encore (avant l'atelier 10), un
#     namespace monitoring temporaire (label verif-modele=temporaire), supprimé à la fin.
# Les tests d'admission utilisent --dry-run=server : rien n'est créé.
# Prérequis : kubectl (droits administrateur), jq, timeout ; doublures de
# manifests/doublures-campus-prod.yaml déployées dans campus-prod.
# ==============================================================================
set -uo pipefail

DETAIL=0
if [ "${1:-}" = "--detail" ]; then DETAIL=1; shift; fi
MODELE_MD="${1:-$HOME/campus-app/securite/MODELE-RBAC-NETPOL.md}"

IMAGE_SONDE="busybox:1.36.1"
DEV="campus-dev"; PROD="campus-prod"
D_DEV=(--as=alice --as-group=campus-devs)
D_OPS=(--as=bob --as-group=campus-ops)
D_AUD=(--as=carol --as-group=securite-audit)
D_CIP=(--as=system:serviceaccount:campus-prod:campus-ci-deployer)
D_CID=(--as=system:serviceaccount:campus-dev:campus-ci-deployer)

for outil in kubectl jq timeout; do
  command -v "$outil" >/dev/null 2>&1 || { echo "Outil manquant : $outil (lance scripts/starter/01-installer-prerequis.sh)"; exit 2; }
done
kubectl get --raw /readyz >/dev/null 2>&1 || { echo "kubectl ne joint pas le cluster."; exit 2; }

ok=0; ko=0
cur_id=""; cur_lib=""; cur_ko=0; cur_det=""

debut() { cur_id="$1"; cur_lib="$2"; cur_ko=0; cur_det=""; }
note() {  # note <0|1> "<description>"  (0 = sous-test réussi)
  if [ "$1" -eq 0 ]; then
    [ "$DETAIL" -eq 1 ] && cur_det+="        ✓ $2"$'\n'
  else
    cur_ko=$((cur_ko + 1)); cur_det+="        ✗ $2"$'\n'
  fi
}
verif() {  # verif "<description>" <commande…>
  local d="$1"; shift
  if "$@" >/dev/null 2>&1; then note 0 "$d"; else note 1 "$d"; fi
}
fin() {
  if [ "$cur_ko" -eq 0 ]; then printf '  [OK] %s %s\n' "$cur_id" "$cur_lib"; ok=$((ok + 1))
  else printf '  [KO] %s %s\n' "$cur_id" "$cur_lib"; ko=$((ko + 1)); fi
  [ -n "$cur_det" ] && printf '%s' "$cur_det"
}

# ---------- RBAC : kubectl auth can-i -----------------------------------------
# droit <yes|no> <nom du sujet> <verbe> <ressource> <namespace|-A|-> <options --as…>
droit() {
  local att="$1" nom="$2" verbe="$3" res="$4" ns="$5"; shift 5
  local portee=() r
  case "$ns" in
    -A) portee=(-A) ;;
    -)  portee=() ;;
    *)  portee=(-n "$ns") ;;
  esac
  # « pods/log » serait lu par kubectl comme « le pod nommé log » : une sous-ressource
  # se teste avec --subresource
  local cible=("$res")
  case "$res" in */*) cible=("${res%%/*}" --subresource="${res#*/}") ;; esac
  r=$(timeout 15 kubectl auth can-i "$verbe" "${cible[@]}" "${portee[@]}" "$@" 2>/dev/null | tail -1)
  local ou
  case "$ns" in -A) ou="(tous les namespaces)" ;; -) ou="(cluster)" ;; *) ou="-n $ns" ;; esac
  if [ "$r" = "$att" ]; then note 0 "$nom : $verbe $res $ou → $att"
  else note 1 "$nom : $verbe $res $ou → attendu $att, obtenu ${r:-erreur}"; fi
}

# ---------- Flux réseau : tests réels par kubectl exec --------------------------
SONDES_NS=(); NS_TEMP=""; SONDES_CREEES=non
nettoyer() {
  local ns
  if [ "$SONDES_CREEES" = oui ]; then
    for ns in traefik monitoring campus-dev; do
      kubectl delete pod -n "$ns" -l verif-modele=sonde --now --wait=false --ignore-not-found >/dev/null 2>&1
    done
  fi
  if [ -n "$NS_TEMP" ]; then
    kubectl delete namespace "$NS_TEMP" --ignore-not-found --timeout=60s >/dev/null 2>&1
  fi
  SONDES_CREEES=non; NS_TEMP=""
}
trap nettoyer EXIT
trap 'echo; echo "Interrompu : nettoyage des pods de test."; exit 130' INT TERM

creer_sonde() {  # creer_sonde <namespace> <nom> <valeur du label app.kubernetes.io/name>
  kubectl apply -f - >/dev/null 2>&1 <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: $2
  namespace: $1
  labels:
    verif-modele: sonde
    app.kubernetes.io/name: $3
spec:
  automountServiceAccountToken: false
  terminationGracePeriodSeconds: 1
  restartPolicy: Never
  securityContext:
    runAsNonRoot: true
    runAsUser: 65534
    runAsGroup: 65534
    seccompProfile:
      type: RuntimeDefault
  containers:
    - name: sonde
      image: $IMAGE_SONDE
      command: ["sleep", "600"]
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities:
          drop: ["ALL"]
      resources:
        requests:
          cpu: 10m
          memory: 16Mi
        limits:
          cpu: 100m
          memory: 32Mi
EOF
}

# Source d'un test : "ns/pod/<nom>" (sonde) ou "ns/deploy/<nom>" (doublure de campus-prod)
cible_exec() { local ns="${1%%/*}" reste="${1#*/}"; echo "-n $ns ${reste}"; }
declare -A DISPO=()
source_dispo() {  # résultat mis en cache : une seule vérification par source
  if [ -z "${DISPO[$1]:-}" ]; then
    # shellcheck disable=SC2046
    if timeout 20 kubectl exec $(cible_exec "$1") -- true >/dev/null 2>&1; then DISPO[$1]=oui; else DISPO[$1]=non; fi
  fi
  [ "${DISPO[$1]}" = oui ]
}

# flux <ouvert|bloqué> "<libellé>" <source> <IP> <port>
flux() {
  local att="$1" lib="$2" src="$3" ip="$4" port="$5" sortie rc
  if [ -z "$ip" ]; then note 1 "$lib : cible introuvable (Service absent)"; return; fi
  if ! source_dispo "$src"; then note 1 "$lib : source $src indisponible (pod absent ou pas prêt)"; return; fi
  # shellcheck disable=SC2046
  sortie=$(timeout 20 kubectl exec $(cible_exec "$src") -- sh -c "nc -z -w 3 $ip $port >/dev/null 2>&1; echo rc=\$?" 2>/dev/null)
  rc="${sortie##*rc=}"
  if ! [[ "$rc" =~ ^[0-9]+$ ]]; then note 1 "$lib : test impossible (kubectl exec a échoué)"; return; fi
  local obtenu=bloqué; [ "$rc" -eq 0 ] && obtenu=ouvert
  if [ "$obtenu" = "$att" ]; then note 0 "$lib → $att"; else note 1 "$lib → attendu $att, obtenu $obtenu"; fi
}

ip_svc() { kubectl get svc "$1" -n "$2" -o jsonpath='{.spec.clusterIP}' 2>/dev/null; }

# ==============================================================================
echo "=== Namespaces et Pod Security Admission ==="
label() { kubectl get ns "$1" -o json 2>/dev/null | jq -r --arg k "$2" '.metadata.labels[$k] // ""'; }
egal() { [ "$1" = "$2" ]; }

debut E1 "campus-dev (baseline, warn restricted) et campus-prod (restricted) étiquetés"
for ns in "$DEV" "$PROD"; do
  verif "namespace $ns existe" kubectl get ns "$ns"
  verif "$ns porte cree-par=securite-kubernetes" egal "$(label "$ns" cree-par)" securite-kubernetes
  for mode in enforce warn audit; do
    verif "$ns : pod-security.kubernetes.io/$mode-version = v1.30" egal "$(label "$ns" "pod-security.kubernetes.io/$mode-version")" v1.30
  done
done
verif "$DEV : enforce = baseline" egal "$(label "$DEV" pod-security.kubernetes.io/enforce)" baseline
verif "$DEV : warn = restricted"  egal "$(label "$DEV" pod-security.kubernetes.io/warn)" restricted
verif "$DEV : audit = restricted" egal "$(label "$DEV" pod-security.kubernetes.io/audit)" restricted
for mode in enforce warn audit; do
  verif "$PROD : $mode = restricted" egal "$(label "$PROD" "pod-security.kubernetes.io/$mode")" restricted
done
fin

echo "=== RBAC : humains, pipeline et interdits ==="
debut E2 "Développeurs (campus-devs) : édition des workloads dans campus-dev, sans Secrets ni RBAC"
droit yes devs create deployments "$DEV" "${D_DEV[@]}"
droit yes devs patch  deployments "$DEV" "${D_DEV[@]}"
droit yes devs delete pods        "$DEV" "${D_DEV[@]}"
droit yes devs get    pods/log    "$DEV" "${D_DEV[@]}"
droit yes devs create services    "$DEV" "${D_DEV[@]}"
droit yes devs create configmaps  "$DEV" "${D_DEV[@]}"
droit no  devs get    secrets     "$DEV" "${D_DEV[@]}"
droit no  devs list   secrets     "$DEV" "${D_DEV[@]}"
droit no  devs create rolebindings "$DEV" "${D_DEV[@]}"
droit no  devs create networkpolicies "$DEV" "${D_DEV[@]}"
fin

debut E3 "Développeurs (campus-devs) : lecture seule dans campus-prod"
droit yes devs get    pods        "$PROD" "${D_DEV[@]}"
droit yes devs get    pods/log    "$PROD" "${D_DEV[@]}"
droit yes devs list   deployments "$PROD" "${D_DEV[@]}"
droit no  devs create deployments "$PROD" "${D_DEV[@]}"
droit no  devs patch  deployments "$PROD" "${D_DEV[@]}"
droit no  devs delete pods        "$PROD" "${D_DEV[@]}"
droit no  devs create pods        "$PROD" "${D_DEV[@]}"
droit no  devs list   pods        -A      "${D_DEV[@]}"
fin

debut E4 "Exploitation (campus-ops) : redémarrer, mettre à l'échelle, supprimer un pod dans campus-prod"
droit yes ops get    pods              "$PROD" "${D_OPS[@]}"
droit yes ops get    pods/log          "$PROD" "${D_OPS[@]}"
droit yes ops delete pods              "$PROD" "${D_OPS[@]}"
droit yes ops patch  deployments       "$PROD" "${D_OPS[@]}"
droit yes ops update deployments/scale "$PROD" "${D_OPS[@]}"
droit no  ops create deployments       "$PROD" "${D_OPS[@]}"
droit no  ops delete deployments       "$PROD" "${D_OPS[@]}"
droit no  ops create pods              "$PROD" "${D_OPS[@]}"
droit no  ops patch  networkpolicies   "$PROD" "${D_OPS[@]}"
droit no  ops create rolebindings      "$PROD" "${D_OPS[@]}"
fin

debut E5 "Audit sécurité (securite-audit) : lecture de tout le cluster, sans Secrets ni écriture"
droit yes audit list pods            -A "${D_AUD[@]}"
droit yes audit list deployments     -A "${D_AUD[@]}"
droit yes audit list networkpolicies -A "${D_AUD[@]}"
droit yes audit list rolebindings    -A "${D_AUD[@]}"
droit yes audit list clusterroles    -  "${D_AUD[@]}"
droit yes audit list namespaces      -  "${D_AUD[@]}"
droit no  audit get  secrets         -A "${D_AUD[@]}"
droit no  audit list secrets         "$PROD" "${D_AUD[@]}"
droit no  audit delete pods          "$PROD" "${D_AUD[@]}"
droit no  audit patch networkpolicies "$PROD" "${D_AUD[@]}"
droit no  audit get  pods/log        "$PROD" "${D_AUD[@]}"
crb_audit_etiquetee() {
  kubectl get clusterrolebindings -l cree-par=securite-kubernetes -o json 2>/dev/null \
    | jq -e '[.items[] | select(any(.subjects[]?; .kind=="Group" and .name=="securite-audit"))] | length > 0'
}
verif "ClusterRoleBinding de securite-audit étiqueté cree-par=securite-kubernetes" crb_audit_etiquetee
fin

debut E6 "Pipeline CI : un ServiceAccount campus-ci-deployer par environnement, qui ne fait que livrer une image"
for ns in "$DEV" "$PROD"; do
  verif "ServiceAccount campus-ci-deployer dans $ns, automountServiceAccountToken: false" \
    egal "$(kubectl get sa campus-ci-deployer -n "$ns" -o jsonpath='{.automountServiceAccountToken}' 2>/dev/null)" false
done
droit yes ci-prod patch  deployments  "$PROD" "${D_CIP[@]}"
droit yes ci-prod get    deployments  "$PROD" "${D_CIP[@]}"
droit yes ci-prod list   replicasets  "$PROD" "${D_CIP[@]}"
droit yes ci-prod list   pods         "$PROD" "${D_CIP[@]}"
droit no  ci-prod create deployments  "$PROD" "${D_CIP[@]}"
droit no  ci-prod delete deployments  "$PROD" "${D_CIP[@]}"
droit no  ci-prod create pods         "$PROD" "${D_CIP[@]}"
droit no  ci-prod create rolebindings "$PROD" "${D_CIP[@]}"
droit no  ci-prod patch  deployments  "$DEV"  "${D_CIP[@]}"
droit yes ci-dev  patch  deployments  "$DEV"  "${D_CID[@]}"
droit no  ci-dev  patch  deployments  "$PROD" "${D_CID[@]}"
droit no  ci-dev  get    secrets      "$DEV"  "${D_CID[@]}"
fin

debut E7 "Interdits pour tous : Secrets et exec en prod, escalate/bind/impersonate, rôles génériques, jokers"
for s in devs ops audit ci-prod; do
  case "$s" in
    devs) d=("${D_DEV[@]}") ;; ops) d=("${D_OPS[@]}") ;;
    audit) d=("${D_AUD[@]}") ;; ci-prod) d=("${D_CIP[@]}") ;;
  esac
  droit no "$s" get    secrets       "$PROD" "${d[@]}"
  droit no "$s" create pods/exec     "$PROD" "${d[@]}"
  droit no "$s" escalate roles.rbac.authorization.k8s.io "$PROD" "${d[@]}"
  droit no "$s" bind   clusterroles.rbac.authorization.k8s.io - "${d[@]}"
  droit no "$s" impersonate users    - "${d[@]}"
  droit no "$s" impersonate groups   - "${d[@]}"
  droit no "$s" impersonate serviceaccounts "$PROD" "${d[@]}"
done
# Liaisons (RoleBindings de campus-dev/campus-prod et ClusterRoleBindings) qui visent les sujets du modèle
LIAISONS=$( { kubectl get rolebindings -n "$DEV" -o json; kubectl get rolebindings -n "$PROD" -o json; \
              kubectl get clusterrolebindings -o json; } 2>/dev/null | jq -s '
  [ .[].items[]? | select(any(.subjects[]?;
      (.kind=="Group" and (.name|IN("campus-devs","campus-ops","securite-audit")))
      or (.kind=="ServiceAccount" and .name=="campus-ci-deployer"))) ]' 2>/dev/null)
[ -n "$LIAISONS" ] || LIAISONS='[]'
for g in campus-devs campus-ops securite-audit; do
  verif "le groupe $g est lié à au moins un rôle" \
    jq -e --arg g "$g" '[.[] | select(any(.subjects[]?; .kind=="Group" and .name==$g))] | length > 0' <<<"$LIAISONS"
done
verif "aucune liaison vers cluster-admin, admin ou edit" \
  jq -e '[.[] | select(.roleRef.name|IN("cluster-admin","admin","edit"))] | length == 0' <<<"$LIAISONS"
JOKERS=0
while IFS=$'\t' read -r kind ns nom; do
  [ -n "$kind" ] || continue
  if [ "$kind" = Role ]; then regles=$(kubectl get role "$nom" -n "$ns" -o json 2>/dev/null)
  else regles=$(kubectl get clusterrole "$nom" -o json 2>/dev/null); fi
  [ -n "$regles" ] || continue
  if jq -e '[.rules[]? | ((.verbs // []) + (.resources // []) + (.apiGroups // []))[] | select(. == "*")] | length > 0' \
       <<<"$regles" >/dev/null 2>&1; then
    JOKERS=$((JOKERS + 1)); note 1 "joker \"*\" dans $kind $nom${ns:+ ($ns)}"
  fi
done < <(jq -r '.[] | [.roleRef.kind, (.metadata.namespace // ""), .roleRef.name] | @tsv' <<<"$LIAISONS" | sort -u)
[ "$JOKERS" -eq 0 ] && note 0 "aucun joker \"*\" dans les rôles liés à ces sujets"
fin

echo "=== Network Policies : forme, puis flux réels (doublures de campus-prod et pods de test) ==="
NP_PROD=$(kubectl get networkpolicy -n "$PROD" -o json 2>/dev/null || echo '{"items":[]}')
NP_DEV=$(kubectl get networkpolicy -n "$DEV" -o json 2>/dev/null || echo '{"items":[]}')
# Sélecteur vide = tous les pods du namespace
JQ_VIDE='def vide(s): ((s.matchLabels // {}) == {}) and ((s.matchExpressions // []) == []);'

debut E8 "Refus par défaut (prod : entrée et sortie ; dev : entrée) et seul le DNS ouvert à tous"
verif "$PROD : une politique de refus par défaut (podSelector vide, Ingress et Egress, aucune règle)" \
  jq -e "$JQ_VIDE"' [.items[] | select(vide(.spec.podSelector // {}))
        | select((.spec.policyTypes // []) | (index("Ingress") != null and index("Egress") != null))
        | select(((.spec.ingress // []) | length) == 0 and ((.spec.egress // []) | length) == 0)] | length > 0' <<<"$NP_PROD"
verif "$DEV : une politique de refus par défaut en entrée (podSelector vide, Ingress, aucune règle d'entrée)" \
  jq -e "$JQ_VIDE"' [.items[] | select(vide(.spec.podSelector // {}))
        | select((.spec.policyTypes // []) | index("Ingress") != null)
        | select(((.spec.ingress // []) | length) == 0)] | length > 0' <<<"$NP_DEV"
verif "$PROD : aucune règle ouverte à toutes les sources ou destinations (from/to absent, namespaceSelector vide seul, 0.0.0.0/0)" \
  jq -e "$JQ_VIDE"' [.items[] | ((.spec.ingress // [])[] | (.from // null)), ((.spec.egress // [])[] | (.to // null))
        | select(. == null or length == 0
                 or any(.[]; (.namespaceSelector != null and vide(.namespaceSelector) and .podSelector == null)
                             or ((.ipBlock.cidr // "") == "0.0.0.0/0")))] | length == 0' <<<"$NP_PROD"
verif "$PROD : au moins une NetworkPolicy en plus du refus par défaut" \
  jq -e '.items | length >= 2' <<<"$NP_PROD"

# --- Préparation des tests de flux ---------------------------------------------
IP_FE=$(ip_svc campus-frontend "$PROD"); IP_BE=$(ip_svc campus-backend "$PROD")
IP_PG=$(ip_svc campus-postgres "$PROD"); IP_API=$(ip_svc kubernetes default)
DOUBLURES=oui
for d in campus-frontend campus-backend campus-postgres; do
  [ "$(kubectl get deploy "$d" -n "$PROD" -o jsonpath='{.status.readyReplicas}' 2>/dev/null)" = 1 ] || DOUBLURES=non
done
FLUX=oui
if [ "$DOUBLURES" = non ]; then
  FLUX=non
  MSG_FLUX="doublures absentes ou pas prêtes dans $PROD : applique manifests/doublures-campus-prod.yaml"
elif ! timeout 20 kubectl exec -n "$PROD" deploy/campus-frontend -- nc -z -w 3 127.0.0.1 8080 >/dev/null 2>&1; then
  FLUX=non
  MSG_FLUX="l'outil de test (nc de $IMAGE_SONDE) ne répond pas dans la doublure frontend : préviens le formateur"
fi

if [ "$FLUX" = oui ]; then
  echo "    (création des pods de test éphémères : quelques secondes)"
  SONDES_CREEES=oui
  if ! kubectl get ns monitoring >/dev/null 2>&1; then
    kubectl create namespace monitoring >/dev/null 2>&1 && NS_TEMP=monitoring \
      && kubectl label ns monitoring verif-modele=temporaire >/dev/null 2>&1
  fi
  creer_sonde traefik    verif-traefik    traefik          && SONDES_NS+=(traefik)
  creer_sonde monitoring verif-prometheus prometheus       && SONDES_NS+=(monitoring)
  creer_sonde monitoring verif-autre      grafana
  if kubectl get ns "$DEV" >/dev/null 2>&1; then
    creer_sonde "$DEV" verif-imposteur-frontend campus-frontend && SONDES_NS+=("$DEV")
    creer_sonde "$DEV" verif-imposteur-backend  campus-backend
  fi
  for ns in "${SONDES_NS[@]}"; do
    kubectl wait --for=condition=Ready pod -l verif-modele=sonde -n "$ns" --timeout=90s >/dev/null 2>&1 \
      || echo "    ⚠️  pods de test pas prêts dans $ns (lis : kubectl get pods -n $ns -l verif-modele=sonde)"
  done
fi

dns() {  # dns <deploy de campus-prod>
  timeout 20 kubectl exec -n "$PROD" "deploy/$1" -- nslookup "campus-postgres.$PROD.svc.cluster.local" 2>/dev/null | grep -q '^Name:'
}
sans_flux() { note 1 "tests de flux non lancés : $MSG_FLUX"; }

FE="$PROD/deploy/campus-frontend"; BE="$PROD/deploy/campus-backend"; PG="$PROD/deploy/campus-postgres"
TR="traefik/pod/verif-traefik"; PR="monitoring/pod/verif-prometheus"; AU="monitoring/pod/verif-autre"
IF="$DEV/pod/verif-imposteur-frontend"; IB="$DEV/pod/verif-imposteur-backend"

# E8, suite : tests de flux du refus par défaut et du DNS
if [ "$FLUX" = oui ]; then
  verif "DNS : le frontend résout campus-postgres" dns campus-frontend
  verif "DNS : PostgreSQL résout campus-postgres" dns campus-postgres
  flux bloqué "frontend → API Kubernetes:443" "$FE" "$IP_API" 443
  flux bloqué "PostgreSQL → API Kubernetes:443" "$PG" "$IP_API" 443
else sans_flux; fi
fin

debut E9 "Traefik → frontend:8080, et rien d'autre n'entre dans le frontend"
if [ "$FLUX" = oui ]; then
  flux ouvert "traefik → frontend:8080"            "$TR" "$IP_FE" 8080
  flux bloqué "traefik → backend:8080 (en direct)" "$TR" "$IP_BE" 8080
  flux bloqué "traefik → PostgreSQL:5432"          "$TR" "$IP_PG" 5432
  flux bloqué "monitoring (autre pod) → frontend:8080" "$AU" "$IP_FE" 8080
else sans_flux; fi
fin

debut E10 "frontend → backend:8080 (déclaré des deux côtés), et pas au-delà"
if [ "$FLUX" = oui ]; then
  flux ouvert "frontend → backend:8080"     "$FE" "$IP_BE" 8080
  flux bloqué "frontend → PostgreSQL:5432"  "$FE" "$IP_PG" 5432
  flux bloqué "campus-dev (pod étiqueté campus-frontend) → backend prod:8080" "$IF" "$IP_BE" 8080
else sans_flux; fi
fin

debut E11 "backend → PostgreSQL:5432 (déclaré des deux côtés), seul accès à la base"
if [ "$FLUX" = oui ]; then
  flux ouvert "backend → PostgreSQL:5432"        "$BE" "$IP_PG" 5432
  flux bloqué "backend → API Kubernetes:443"     "$BE" "$IP_API" 443
  flux bloqué "backend → frontend:8080"          "$BE" "$IP_FE" 8080
  flux bloqué "campus-dev (pod étiqueté campus-backend) → PostgreSQL prod:5432" "$IB" "$IP_PG" 5432
else sans_flux; fi
fin

debut E12 "Prometheus (monitoring) → backend:8080 pour les métriques, et rien d'autre"
if [ "$FLUX" = oui ]; then
  flux ouvert "Prometheus → backend:8080"         "$PR" "$IP_BE" 8080
  flux bloqué "Prometheus → PostgreSQL:5432"      "$PR" "$IP_PG" 5432
  flux bloqué "Prometheus → frontend:8080"        "$PR" "$IP_FE" 8080
  flux bloqué "monitoring (autre pod que Prometheus) → backend:8080" "$AU" "$IP_BE" 8080
else sans_flux; fi
fin
nettoyer

echo "=== Contrôles d'admission ==="
# Simulations côté serveur (--dry-run=server) : rien n'est créé
pod_hostpid() {
  cat <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: verif-hostpid
  namespace: $1
spec:
  hostPID: true
  containers:
    - name: c
      image: $IMAGE_SONDE
      command: ["sleep", "60"]
      resources:
        requests: {cpu: 10m, memory: 16Mi}
        limits: {cpu: 100m, memory: 32Mi}
EOF
}
refuse_avec() {  # refuse_avec "<motif attendu>" <commande…>  : refus ET motif présent
  local motif="$1"; shift; local s
  s=$("$@" 2>&1); ! grep -q "created (server dry run)" <<<"$s" && grep -q -- "$motif" <<<"$s"
}
signale_avec() {  # signale_avec "<motif>" <commande…> : refus OU avertissement contenant le motif
  # Sortie capturée d'abord : avec pipefail, le code 1 d'un refus ferait échouer « cmd | grep »
  local motif="$1"; shift; local s
  s=$("$@" 2>&1); grep -q -- "$motif" <<<"$s"
}
debut E13 "Admission : Gatekeeper (pas de latest, ressources obligatoires) et PSA actifs sur les deux namespaces"
verif "$PROD : un Deployment en latest est refusé par Gatekeeper" refuse_avec "tag 'latest' interdit" \
  timeout 20 kubectl create deployment verif-latest -n "$PROD" --image=nginxinc/nginx-unprivileged:latest --dry-run=server
verif "$PROD : un Deployment sans requests/limits est refusé par Gatekeeper" refuse_avec "manquant" \
  timeout 20 kubectl create deployment verif-ressources -n "$PROD" --image="$IMAGE_SONDE" --dry-run=server -- sleep 60
verif "$DEV : un Deployment en latest est refusé ou signalé par Gatekeeper" signale_avec "tag 'latest' interdit" \
  timeout 20 kubectl create deployment verif-latest -n "$DEV" --image=nginxinc/nginx-unprivileged:latest --dry-run=server
psa_refuse() { local s; s=$(pod_hostpid "$1" | timeout 20 kubectl apply --dry-run=server -f - 2>&1); grep -q 'violates PodSecurity' <<<"$s"; }
verif "$PROD : un pod hostPID est refusé par Pod Security" psa_refuse "$PROD"
verif "$DEV : un pod hostPID est refusé par Pod Security (baseline)" psa_refuse "$DEV"
fin

echo "=== Livrable ==="
debut E14 "MODELE-RBAC-NETPOL.md complété (aucun ______ ni case vide)"
verif "le fichier $MODELE_MD existe" test -s "$MODELE_MD"
sans_motif() { [ -s "$MODELE_MD" ] && ! grep -qE -- "$1" "$MODELE_MD"; }
verif "aucun champ ______ restant" sans_motif '______'
verif "aucune case de tableau vide" sans_motif '\|[[:space:]]*\|'
fin

echo ""
echo "Résultat : ${ok} OK, ${ko} KO"
if [ "$ko" -eq 0 ]; then
  echo "Tous les voyants sont au vert : le modèle respecte le cahier des charges."
else
  echo "Relis les lignes ✗ ci-dessus ; relance avec --detail pour voir aussi les sous-tests réussis."
  exit 1
fi
