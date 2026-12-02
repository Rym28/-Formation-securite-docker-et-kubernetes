#!/usr/bin/env bash
# ==============================================================================
# Atelier fil rouge du Module 4 — Auto-évaluation de la chaîne de contrôle campus (build → production)
#
# Usage : bash scripts/verifier-chaine.sh [dépôt]
#   dépôt : ton dépôt local de la chaîne (défaut : ~/campus-devsecops)
#
# Chaque exigence du cahier des charges (C1 à C14) affiche [OK] ou [KO], avec la
# raison du premier écart trouvé. Le script ne modifie RIEN : il lit le dépôt,
# rend le chart dans un dossier temporaire (supprimé à la fin), interroge le
# cluster en lecture seule et soumet un pod privilégié en --dry-run=server
# (rien n'est créé).
# Prérequis : kubectl, helm, jq, git (atelier 00) ; kubesec, checkov, tfsec et
# Docker (image Hadolint) installés par scripts/starter/01-installer-prerequis.sh.
# Ce que le script ne peut PAS vérifier : qu'un run GitHub a réellement bloqué
# puis été approuvé, et que les personnes citées dans CHAINE-CONTROLE.md sont
# bien prévenues. C'est le rôle de la revue par le formateur.
# ==============================================================================
set -u

DEPOT="${1:-$HOME/campus-devsecops}"
DEPOT="${DEPOT%/}"
HADOLINT_IMAGE="hadolint/hadolint:v2.15.1"
SA_CI="system:serviceaccount:campus:campus-ci-deployer"
K=(kubectl --request-timeout=10s)
ok=0; ko=0; RAISON=""

TMPD="$(mktemp -d)"
trap 'rm -rf "$TMPD"' EXIT
# Sous Git Bash (Windows), git, helm, jq et tfsec sont des programmes Windows :
# ils ne comprennent ni /c/Users/… ni /tmp/…, d'où des chemins au format C:/Users/…
if command -v cygpath >/dev/null 2>&1; then
  DEPOT="$(cygpath -m "$DEPOT")"
  TMPD="$(cygpath -m "$TMPD")"
fi
# u <chemin> : chemin au format Git Bash (/c/…, /tmp/…) pour les lanceurs Docker kubesec et checkov
u() { if command -v cygpath >/dev/null 2>&1; then cygpath -u "$1"; else printf '%s\n' "$1"; fi; }

# ------------------------------------------------------------------------------
# Outils internes
# ------------------------------------------------------------------------------
check() {  # check "<exigence>" <fonction>
  local label="$1"; shift
  RAISON=""
  if "$@" >/dev/null 2>&1; then
    printf '  [OK] %s\n' "$label"; ok=$((ok + 1))
  else
    printf '  [KO] %s\n' "$label"
    [ -n "$RAISON" ] && printf '       -> %s\n' "$RAISON"
    ko=$((ko + 1))
  fi
}
r() { RAISON="$*"; }                       # mémorise la raison d'un KO

WF_FICHIERS=()
for f in "$DEPOT"/.github/workflows/*.yml "$DEPOT"/.github/workflows/*.yaml; do
  [ -f "$f" ] && WF_FICHIERS+=("$f")
done
WF=""                                      # tous les workflows, lignes de commentaire retirées
[ "${#WF_FICHIERS[@]}" -gt 0 ] && WF="$(cat "${WF_FICHIERS[@]}" | grep -vE '^[[:space:]]*#')"
wf()  { printf '%s\n' "$WF" | grep -qE  -e "$1"; }
wfi() { printf '%s\n' "$WF" | grep -qiE -e "$1"; }
wf_present() { [ -n "$WF" ] || { r "aucun workflow dans $DEPOT/.github/workflows/"; return 1; }; }

CLUSTER=0
"${K[@]}" get --raw /readyz >/dev/null 2>&1 && CLUSTER=1
cluster_present() { [ "$CLUSTER" -eq 1 ] || { r "cluster injoignable (kubectl get --raw /readyz)"; return 1; }; }

urienc() { jq -rn --arg v "$1" '$v|@uri'; }
# Appel d'API HTTP d'un service de monitoring, par le proxy de l'API server
# (aucun port-forward nécessaire), sinon par un port-forward local déjà ouvert.
svc_api() {  # svc_api <service> <port> <chemin?requête>
  local s="$1" p="$2" chemin="$3" rep
  rep=$("${K[@]}" get --raw "/api/v1/namespaces/monitoring/services/$s:$p/proxy/$chemin" 2>/dev/null) \
    && [ -n "$rep" ] && { printf '%s' "$rep"; return 0; }
  rep=$(curl -s -m 5 "http://localhost:$p/$chemin" 2>/dev/null) && [ -n "$rep" ] && { printf '%s' "$rep"; return 0; }
  return 1
}
prom_q() { svc_api kube-prometheus-stack-prometheus 9090 "api/v1/query?query=$(urienc "$1")"; }

# ------------------------------------------------------------------------------
# Pipeline (dépôt local)
# ------------------------------------------------------------------------------
c1() {  # Avant build : Dockerfile analysé et non-root
  wf_present || return 1
  wfi 'hadolint' || { r "le pipeline n'analyse pas le Dockerfile avec Hadolint"; return 1; }
  wf 'failure-threshold' || { r "Hadolint sans seuil explicite (--failure-threshold)"; return 1; }
  { wf 'config[[:space:]].*--exit-code[[:space:]]+1' || wf "scan-type:[[:space:]]*['\"]?config"; } \
    || { r "pas d'analyse Trivy config bloquante (--exit-code 1) du Dockerfile"; return 1; }
  local df="$DEPOT/backend/Dockerfile" u
  [ -f "$df" ] || { r "$df introuvable"; return 1; }
  u=$(awk 'toupper($1)=="FROM"{s=""} {s=s $0 "\n"} END{printf "%s", s}' "$df" \
      | grep -iE '^[[:space:]]*USER[[:space:]]' | tail -1 | awk '{print $2}')
  u="${u%%:*}"
  { [ -n "$u" ] && [ "$u" != root ] && [ "$u" != 0 ]; } \
    || { r "backend/Dockerfile : l'étape finale n'a pas de USER non-root"; return 1; }
  command -v docker >/dev/null 2>&1 || { r "docker absent : impossible de lancer Hadolint en local"; return 1; }
  timeout 120 docker run --rm -i "$HADOLINT_IMAGE" hadolint --failure-threshold error - < "$df" \
    || { r "Hadolint signale au moins une erreur sur backend/Dockerfile (ou image $HADOLINT_IMAGE indisponible)"; return 1; }
}

c2() {  # Image : scan bloquant avant publication, digest, rescan planifié, exceptions datées
  wf_present || return 1
  local porte push
  porte=$(printf '%s\n' "$WF" | grep -nE 'image[[:space:]]' | grep -E -e '--exit-code[[:space:]]+1' | grep CRITICAL | head -1 | cut -d: -f1)
  if [ -z "$porte" ] && wf "scan-type:[[:space:]]*['\"]?image" && wf "exit-code:[[:space:]]*['\"]?1"; then
    porte=$(printf '%s\n' "$WF" | grep -nE "scan-type:[[:space:]]*['\"]?image" | head -1 | cut -d: -f1)
  fi
  [ -n "$porte" ] || { r "pas de scan Trivy de l'image bloquant (--exit-code 1, CRITICAL au moins)"; return 1; }
  push=$(printf '%s\n' "$WF" | grep -nE 'docker[[:space:]]+push|push:[[:space:]]*true' | head -1 | cut -d: -f1)
  [ -n "$push" ] || { r "l'image n'est jamais publiée (docker push absent)"; return 1; }
  [ "$push" -gt "$porte" ] || { r "la publication précède le scan bloquant de l'image"; return 1; }
  wf 'refs/heads/main' || { r "la publication n'est pas réservée à la branche main"; return 1; }
  wfi 'digest|RepoDigests' || { r "le digest de l'image publiée n'est pas relevé"; return 1; }
  { wf '^[[:space:]]*schedule:' && wfi 'trivy'; } \
    || { r "aucun rescan planifié (schedule:) des images en production"; return 1; }
  if [ -f "$DEPOT/.trivyignore" ]; then
    awk '/^[[:space:]]*$/ {prec=""; next}
         /^[[:space:]]*#/  {prec="c"; next}
         { if (prec != "c" || $0 !~ /exp:[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/) mauvais=1; prec="" }
         END { exit mauvais }' "$DEPOT/.trivyignore" \
      || { r ".trivyignore : une exception sans commentaire de justification juste au-dessus ou sans exp:AAAA-MM-JJ"; return 1; }
  fi
}

c3() {  # Chart : rendu, Kubesec >= 10, Checkov, exceptions justifiées, garde-fou
  wf_present || return 1
  { wf 'helm[[:space:]]+template' && wf 'values-securise'; } \
    || { r "le pipeline ne rend pas le chart avec values-securise.yaml (helm template)"; return 1; }
  { wfi 'kubesec' && wf 'score[[:space:]]*(<|-lt|>=|-ge)[[:space:]]*10'; } \
    || { r "pas de Kubesec avec un seuil de score 10 par Deployment dans le pipeline"; return 1; }
  wf 'checkov.*\.checkov\.yaml' || { r "Checkov n'utilise pas le fichier d'exceptions .checkov.yaml dans le pipeline"; return 1; }
  wfi 'grep.*password' || { r "pas de garde-fou contre un mot de passe en clair dans les values du chart"; return 1; }
  local ck="$DEPOT/.checkov.yaml" ch="$DEPOT/campus-chart"
  [ -f "$ck" ] || { r ".checkov.yaml absent à la racine du dépôt"; return 1; }
  [ -f "$ch/values-securise.yaml" ] || { r "$ch/values-securise.yaml introuvable"; return 1; }
  if grep -E '^[[:space:]]*-[[:space:]]*CKV' "$ck" | grep -vqE '#[[:space:]]*[^[:space:]].{9,}'; then
    r ".checkov.yaml : une exception sans justification en commentaire"; return 1
  fi
  if grep -rhE 'checkov\.io/skip' "$ch/templates" 2>/dev/null | grep -vqE '=[^=]{10,}'; then
    r "une annotation checkov.io/skip sans justification après le '='"; return 1
  fi
  helm template campus "$ch" -n campus -f "$ch/values-securise.yaml" \
    --set database.credentials.password=FACTICE-verif > "$TMPD/rendu.yaml" 2> "$TMPD/helm.err" \
    || { r "helm template échoue : $(head -c 160 "$TMPD/helm.err")"; return 1; }
  helm template campus "$ch" -n campus -f "$ch/values-securise.yaml" --set ingress.enabled=true \
    --set database.credentials.password=FACTICE-verif > "$TMPD/rendu-ingress.yaml" 2>/dev/null
  if awk '/^kind: Ingress/{i=1} /^---/{i=0} i' "$TMPD/rendu-ingress.yaml" | grep -q 'name: campus-backend'; then
    r "avec values-securise.yaml, l'Ingress route encore vers campus-backend (ingress.backendDirect)"; return 1
  fi
  command -v kubesec >/dev/null 2>&1 || { r "kubesec absent : lance scripts/starter/01-installer-prerequis.sh"; return 1; }
  timeout 60 kubesec scan "$(u "$TMPD/rendu.yaml")" > "$TMPD/kubesec.json" 2>/dev/null
  local nb bas
  nb=$(jq '[.[] | select(.object|startswith("Deployment/"))] | length' "$TMPD/kubesec.json" 2>/dev/null || echo 0)
  bas=$(jq -r '[.[] | select(.object|startswith("Deployment/")) | select(.score < 10) | "\(.object)=\(.score)"] | join(", ")' "$TMPD/kubesec.json" 2>/dev/null)
  [ "${nb:-0}" -ge 3 ] || { r "Kubesec : moins de 3 Deployments analysés dans le rendu"; return 1; }
  [ -z "$bas" ] || { r "Kubesec : score < 10 pour $bas"; return 1; }
  command -v checkov >/dev/null 2>&1 || { r "checkov absent : lance scripts/starter/01-installer-prerequis.sh"; return 1; }
  timeout 300 checkov --config-file "$(u "$ck")" -f "$(u "$TMPD/rendu.yaml")" --framework kubernetes \
    || { r "Checkov signale des échecs sur le rendu du chart (relance-le pour les lire)"; return 1; }
}

c4() {  # IaC : tfsec et politique maison
  wf_present || return 1
  { wfi 'tfsec' && wf '--minimum-severity[[:space:]]+(HIGH|MEDIUM|LOW)'; } \
    || { r "pas de tfsec bloquant sur HIGH (--minimum-severity HIGH) dans le pipeline"; return 1; }
  { wf 'CKV2_CAMPUS_1' && wf 'external-checks-dir'; } \
    || { r "pas de politique Checkov maison CKV2_CAMPUS_1 sur le Terraform dans le pipeline"; return 1; }
  ls "$DEPOT"/terraform/*.tf >/dev/null 2>&1 || { r "aucun fichier .tf dans $DEPOT/terraform/"; return 1; }
  [ -d "$DEPOT/politiques" ] || { r "dossier politiques/ (CKV2_CAMPUS_1) absent du dépôt"; return 1; }
  command -v tfsec >/dev/null 2>&1 || { r "tfsec absent : lance scripts/starter/01-installer-prerequis.sh"; return 1; }
  timeout 120 tfsec "$DEPOT/terraform" --minimum-severity HIGH --no-color \
    || { r "tfsec : problème HIGH ou CRITICAL dans terraform/"; return 1; }
  command -v checkov >/dev/null 2>&1 || { r "checkov absent : lance scripts/starter/01-installer-prerequis.sh"; return 1; }
  timeout 300 checkov -d "$(u "$DEPOT/terraform")" --framework terraform --external-checks-dir "$(u "$DEPOT/politiques")" \
    --check CKV2_CAMPUS_1 --compact --quiet \
    || { r "Checkov CKV2_CAMPUS_1 : mot de passe écrit dans le Terraform"; return 1; }
}

c5() {  # Versions épinglées et tenues à jour
  wf_present || return 1
  local mauvais manque="" v
  mauvais=$(printf '%s\n' "$WF" | grep -E '^[[:space:]-]*uses:' \
    | sed -E 's/^[[:space:]-]*uses:[[:space:]]*//; s/[[:space:]].*$//; s/["'"'"']//g' \
    | grep -vE '@(v?[0-9]+\.[0-9]+\.[0-9]+|[0-9a-f]{40})$' | grep -vE '^\./|^docker://[^[:space:]]+(:v?[0-9]|@sha256:)' \
    | head -3 | tr '\n' ' ')
  [ -z "$mauvais" ] || { r "action(s) non épinglée(s) par version complète ou SHA : $mauvais"; return 1; }
  wf 'runs-on:.*-latest' && { r "runner non épinglé (ubuntu-latest) : choisis une version, ex. ubuntu-24.04"; return 1; }
  wf ':latest([^A-Za-z0-9._-]|$)' && { r "une image ':latest' dans le pipeline"; return 1; }
  wf 'install[[:space:]]+checkov([[:space:]]|$)' && { r "Checkov installé sans version (checkov==3.4.0)"; return 1; }
  for v in v2.15.1 0.76.2 2.14.2 3.4.0 1.28.14; do
    printf '%s\n' "$WF" | grep -qF "$v" || manque="$manque $v"
  done
  [ -z "$manque" ] || { r "versions d'outils absentes du pipeline :$manque (Hadolint, Trivy, Kubesec, Checkov, tfsec)"; return 1; }
  local dep=""
  for f in "$DEPOT/.github/dependabot.yml" "$DEPOT/.github/dependabot.yaml"; do [ -f "$f" ] && dep="$f"; done
  [ -n "$dep" ] || { r ".github/dependabot.yml absent : personne ne tient ces versions à jour"; return 1; }
  grep -q 'github-actions' "$dep" || { r "dependabot.yml ne surveille pas l'écosystème github-actions"; return 1; }
}

c6() {  # Permissions minimales
  wf_present || return 1
  local f top trop
  for f in "${WF_FICHIERS[@]}"; do
    top=$(grep -vE '^[[:space:]]*#' "$f" | awk '/^permissions:/{p=1; sub(/^permissions:[[:space:]]*/,""); print; next}
                                               p && /^[^[:space:]]/{p=0} p{print}')
    [ -n "$(printf '%s' "$top" | tr -d '[:space:]')" ] \
      || { r "$(basename "$f") : pas de bloc permissions: au niveau du workflow"; return 1; }
    printf '%s\n' "$top" | grep -qi 'write' \
      && { r "$(basename "$f") : droits en écriture accordés à tout le workflow"; return 1; }
    trop=$(grep -vE '^[[:space:]]*#' "$f" | grep -E '^[[:space:]]*[a-z-]+:[[:space:]]*write(-all)?[[:space:]]*(#.*)?$' \
      | grep -vE '^[[:space:]]+(packages|issues|id-token|security-events|attestations|pull-requests):[[:space:]]*write' | head -1)
    [ -z "$trop" ] || { r "$(basename "$f") : droit en écriture superflu ($(echo $trop))"; return 1; }
  done
}

c7() {  # Aucun secret en clair dans ce qui sera versionné
  [ -d "$DEPOT" ] || { r "dépôt $DEPOT introuvable"; return 1; }
  git -C "$DEPOT" rev-parse --git-dir >/dev/null 2>&1 || { r "$DEPOT n'est pas un dépôt Git (git init)"; return 1; }
  local gi="$DEPOT/.gitignore" m
  [ -f "$gi" ] || { r ".gitignore absent"; return 1; }
  for m in '\.pem' 'tfstate' 'kubeconfig' '\.env'; do
    grep -qE "$m" "$gi" || { r ".gitignore n'exclut pas les fichiers $m"; return 1; }
  done
  git -C "$DEPOT" ls-files -co --exclude-standard > "$TMPD/fichiers.txt"
  m=$(grep -E '(\.pem|\.key|\.tfstate(\.backup)?|kubeconfig[^/]*|(^|/)\.env)$' "$TMPD/fichiers.txt" | head -1)
  [ -z "$m" ] || { r "fichier sensible non ignoré : $m"; return 1; }
  m=$(cd "$DEPOT" && tr '\n' '\0' < "$TMPD/fichiers.txt" | xargs -0 -r grep -nIiE \
        '(password|passwd|token|api_?key|secret_?key|client_secret)[a-z_.]*["'"'"']?[[:space:]]*[:=][[:space:]]*["'"'"']?[A-Za-z0-9_+/!@%.-]{8,}' 2>/dev/null \
      | grep -viE 'FACTICE|\$\{\{|\{\{|\$\{|\$[A-Za-z_(]|secretKeyRef|valueFrom|required|optional|example|exemple' | head -1)
  [ -z "$m" ] || { r "secret probable en clair : $(echo "$m" | cut -c1-120)"; return 1; }
  m=$(cd "$DEPOT" && tr '\n' '\0' < "$TMPD/fichiers.txt" | xargs -0 -r grep -lIE \
        'ghp_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY|discord(app)?\.com/api/webhooks/[0-9]|client-key-data:' 2>/dev/null | head -1)
  [ -z "$m" ] || { r "jeton, clé ou webhook dans $m"; return 1; }
}

c8() {  # Déploiement : approuvé, par digest, identité CI minimale
  wf_present || return 1
  wf 'secrets\.[A-Za-z0-9_]*[Kk][Uu][Bb][Ee]' \
    && { r "le pipeline lit un kubeconfig dans les secrets GitHub : qui compromet le dépôt obtient le cluster"; return 1; }
  local job
  job=$(printf '%s\n' "$WF" | awk '
    function vider() { if (buf ~ /\n    environment:/) print buf; buf="" }
    /^jobs:/ {j=1; next}
    j && /^[^[:space:]]/ {vider(); j=0}
    j && /^  [A-Za-z0-9_-]+:/ {vider()}
    j {buf = buf "\n" $0}
    END {vider()}')
  [ -n "$job" ] || { r "aucun job de déploiement soumis à un environnement d'approbation (environment:)"; return 1; }
  printf '%s\n' "$job" | grep -q 'production' || { r "le job de déploiement n'utilise pas l'environnement production"; return 1; }
  printf '%s\n' "$job" | grep -q 'needs:' || { r "le job de déploiement ne dépend pas (needs:) des contrôles"; return 1; }
  printf '%s\n' "$job" | grep -qiE 'digest|@sha256' || { r "le job de déploiement ne désigne pas l'image par son digest"; return 1; }
  cluster_present || return 1
  "${K[@]}" get sa campus-ci-deployer -n campus >/dev/null 2>&1 || { r "ServiceAccount campus-ci-deployer absent du namespace campus"; return 1; }
  [ "$("${K[@]}" auth can-i patch deployments -n campus --as="$SA_CI" 2>/dev/null)" = yes ] \
    || { r "campus-ci-deployer ne peut pas mettre à jour un Deployment de campus"; return 1; }
  local t
  for t in "get secrets" "list secrets" "create pods" "delete deployments" "create rolebindings"; do
    # shellcheck disable=SC2086
    [ "$("${K[@]}" auth can-i $t -n campus --as="$SA_CI" 2>/dev/null)" = no ] \
      || { r "campus-ci-deployer a un droit superflu : $t"; return 1; }
  done
  [ "$("${K[@]}" auth can-i create pods --subresource=exec -n campus --as="$SA_CI" 2>/dev/null)" = no ] \
    || { r "campus-ci-deployer peut faire exec dans les pods"; return 1; }
  [ "$("${K[@]}" auth can-i patch deployments -n default --as="$SA_CI" 2>/dev/null)" = no ] \
    || { r "campus-ci-deployer a des droits hors du namespace campus"; return 1; }
}

# ------------------------------------------------------------------------------
# Cluster
# ------------------------------------------------------------------------------
c9() {  # Production : chart durci, images par digest
  cluster_present || return 1
  "${K[@]}" get deploy -n campus -o json > "$TMPD/deploy.json" 2>/dev/null || { r "lecture des Deployments de campus impossible"; return 1; }
  local d prets sansdigest np
  for d in campus-backend campus-frontend campus-postgres; do
    prets=$(jq -r --arg d "$d" '.items[] | select(.metadata.name==$d) | "\(.status.readyReplicas // 0)/\(.spec.replicas)"' "$TMPD/deploy.json")
    [ -n "$prets" ] || { r "Deployment $d absent"; return 1; }
    [ "${prets%/*}" = "${prets#*/}" ] || { r "$d : $prets réplicas prêts"; return 1; }
  done
  [ "$(jq -r '.items[] | select(.metadata.name=="campus-backend") | .spec.template.spec.securityContext.runAsNonRoot // false' "$TMPD/deploy.json")" = true ] \
    || { r "campus-backend ne tourne pas avec le chart durci (runAsNonRoot absent)"; return 1; }
  np=$("${K[@]}" get networkpolicy -n campus --no-headers 2>/dev/null | wc -l)
  [ "$np" -ge 7 ] || { r "$np NetworkPolicy dans campus (7 attendues avec le chart durci)"; return 1; }
  if "${K[@]}" get ingress -n campus -o json 2>/dev/null \
       | jq -e '[.items[].spec.rules[]?.http.paths[]?.backend.service.name] | index("campus-backend") != null' >/dev/null 2>&1; then
    r "l'Ingress route encore directement vers campus-backend (ingress.backendDirect)"; return 1
  fi
  sansdigest=$(jq -r '.items[] | select(.metadata.name|startswith("campus-")) | .spec.template.spec.containers[].image' "$TMPD/deploy.json" \
    | grep -vE '@sha256:[0-9a-f]{64}$' | head -3 | tr '\n' ' ')
  [ -z "$sansdigest" ] || { r "image(s) non désignée(s) par digest : $sansdigest"; return 1; }
}

c10() {  # Admission : un pod privilégié est refusé dans campus
  cluster_present || return 1
  local sortie
  if sortie=$("${K[@]}" run verif-chaine-priv -n campus --image=busybox:1.37.0 --restart=Never --dry-run=server \
       --overrides='{"spec":{"containers":[{"name":"verif-chaine-priv","image":"busybox:1.37.0","command":["sleep","5"],"securityContext":{"privileged":true}}]}}' 2>&1); then
    r "un pod privilégié est accepté dans campus (testé en --dry-run=server, rien n'a été créé)"; return 1
  fi
  printf '%s' "$sortie" | grep -qiE 'forbidden|denied|violates' || { r "refus inattendu : $(printf '%s' "$sortie" | head -c 120)"; return 1; }
}

c11() {  # Exécution : Falco sur chaque nœud, règles campus, alertes dans Loki
  cluster_present || return 1
  local ds voulu prets sk n
  ds=$("${K[@]}" get ds -n falco -l app.kubernetes.io/name=falco -o json 2>/dev/null)
  voulu=$(printf '%s' "$ds" | jq -r '.items[0].status.desiredNumberScheduled // 0' 2>/dev/null)
  prets=$(printf '%s' "$ds" | jq -r '.items[0].status.numberReady // 0' 2>/dev/null)
  { [ "${voulu:-0}" -ge 1 ] && [ "$voulu" = "$prets" ]; } || { r "Falco : ${prets:-0}/${voulu:-0} pods prêts (DaemonSet absent ou incomplet)"; return 1; }
  "${K[@]}" get cm -n falco -o json 2>/dev/null > "$TMPD/falco-cm.json"
  grep -q 'Shell dans un conteneur privilegie' "$TMPD/falco-cm.json" && grep -q 'Outil de reconnaissance reseau' "$TMPD/falco-cm.json" \
    || { r "les deux règles campus (campus-rules.yaml) ne sont pas dans la configuration de Falco"; return 1; }
  sk=$("${K[@]}" get deploy -n falco -l app.kubernetes.io/name=falcosidekick -o jsonpath='{.items[0].status.readyReplicas}' 2>/dev/null)
  [ "${sk:-0}" -ge 1 ] || { r "Falcosidekick absent ou non prêt"; return 1; }
  n=$(svc_api loki 3100 "loki/api/v1/query?query=$(urienc 'sum(count_over_time({source="syscall"} |= "campus" [6h]))')" \
      | jq -r '.data.result[0].value[1] // 0' 2>/dev/null)
  [ "${n:-0}" -ge 1 ] 2>/dev/null || { r "aucune alerte Falco concernant campus dans Loki sur les 6 dernières heures (Loki injoignable ou routage absent)"; return 1; }
}

c12() {  # Traces de l'API : audit logs et événements
  cluster_present || return 1
  local cmd ee
  cmd=$("${K[@]}" -n kube-system get pods -l component=kube-apiserver -o jsonpath='{.items[0].spec.containers[0].command}' 2>/dev/null)
  printf '%s' "$cmd" | grep -q 'audit-policy-file' && printf '%s' "$cmd" | grep -q 'audit-log-path' \
    || { r "audit de l'API server inactif (relance 02-preparer-environnement.sh sans --sans-audit, ou note l'écart dans CHAINE-CONTROLE.md)"; return 1; }
  ee=$("${K[@]}" get deploy event-exporter -n monitoring -o jsonpath='{.status.readyReplicas}' 2>/dev/null)
  [ "${ee:-0}" -ge 1 ] || { r "event-exporter absent ou non prêt dans monitoring"; return 1; }
}

c13() {  # Alertes Prometheus : cibles campus, règles campus, refus d'admission
  cluster_present || return 1
  local regles up
  regles=$(svc_api kube-prometheus-stack-prometheus 9090 "api/v1/rules") || { r "Prometheus injoignable (service kube-prometheus-stack-prometheus)"; return 1; }
  printf '%s' "$regles" | jq -e '[.data.groups[] | select(.name=="campus-securite") | .rules[] | select(.health=="ok")] | length >= 3' >/dev/null 2>&1 \
    || { r "le groupe de règles campus-securite (3 règles en état ok) n'est pas chargé"; return 1; }
  printf '%s' "$regles" | jq -e '[.data.groups[].rules[] | select(.type=="alerting" and .health=="ok")
        | select(.query|test("pod_security_evaluations_total|apiserver_admission_webhook_rejection"))] | length >= 1' >/dev/null 2>&1 \
    || { r "aucune règle d'alerte chargée sur les refus d'admission (Pod Security ou webhook) ; si tu viens de l'appliquer, relance dans une minute : Prometheus la recharge"; return 1; }
  up=$(prom_q 'sum(up{namespace="campus"})' | jq -r '.data.result[0].value[1] // 0' 2>/dev/null)
  [ "${up:-0}" -ge 1 ] 2>/dev/null || { r "aucune cible campus à 1 dans Prometheus (ServiceMonitor ou NetworkPolicy backend-depuis-monitoring)"; return 1; }
}

# ------------------------------------------------------------------------------
# Livrable
# ------------------------------------------------------------------------------
c14() {  # CHAINE-CONTROLE.md complet et versionné
  local d="$DEPOT/CHAINE-CONTROLE.md" s mot lignes reste
  [ -f "$d" ] || { r "$d absent"; return 1; }
  for s in 'Points de contrôle' 'Exceptions' 'Qui est alerté' 'Écarts'; do
    grep -qE "^#+ .*$s" "$d" || { r "section « $s » absente"; return 1; }
  done
  lignes=$(grep -cE '^\|[[:space:]]*[0-9]+[[:space:]]*\|' "$d")
  [ "$lignes" -ge 12 ] || { r "seulement $lignes points de contrôle numérotés (12 au moins)"; return 1; }
  reste=$(grep -nE '<[^<>/|!]{1,60}>' "$d" | head -1)
  [ -z "$reste" ] || { r "case à compléter restante : $(echo "$reste" | cut -c1-80)"; return 1; }
  grep -qF '…' "$d" && { r "il reste des « … » à remplacer"; return 1; }
  for mot in Hadolint Trivy Kubesec Checkov tfsec Falco Loki Prometheus audit; do
    grep -qi "$mot" "$d" || { r "le livrable ne cite pas $mot"; return 1; }
  done
  grep -qiE 'admission|pod security' "$d" || { r "le livrable ne cite pas le contrôle d'admission"; return 1; }
  git -C "$DEPOT" ls-files --error-unmatch CHAINE-CONTROLE.md >/dev/null 2>&1 \
    || { r "CHAINE-CONTROLE.md n'est pas commité"; return 1; }
  git -C "$DEPOT" diff --quiet HEAD -- CHAINE-CONTROLE.md 2>/dev/null \
    || { r "CHAINE-CONTROLE.md a des modifications non commitées"; return 1; }
}

# ------------------------------------------------------------------------------
echo "Dépôt vérifié : $DEPOT ($((${#WF_FICHIERS[@]})) workflow(s))"
[ -d "$DEPOT" ] || echo "ATTENTION : dossier introuvable, toutes les exigences du dépôt seront KO."
[ "$CLUSTER" -eq 1 ] || echo "ATTENTION : cluster injoignable, les exigences C8 à C13 seront KO."

echo "=== Pipeline : avant build, image, configurations, IaC ==="
check "C1 Dockerfile analysé avant build (Hadolint, Trivy config) et image non-root" c1
check "C2 Image scannée avant publication, digest relevé, rescan planifié, exceptions datées" c2
check "C3 Chart rendu et analysé (Kubesec >= 10, Checkov, exceptions justifiées, garde-fou)" c3
check "C4 Terraform analysé (tfsec HIGH, politique CKV2_CAMPUS_1)" c4
echo "=== Pipeline : hygiène ==="
check "C5 Actions, runners et outils épinglés, tenus à jour par Dependabot" c5
check "C6 Permissions minimales (lecture par défaut, écriture job par job)" c6
check "C7 Aucun secret en clair dans le dépôt" c7
echo "=== Déploiement et cluster ==="
check "C8 Déploiement approuvé, par digest, avec une identité CI minimale" c8
check "C9 Production : chart durci et images désignées par digest" c9
check "C10 Admission : un pod privilégié est refusé dans campus" c10
echo "=== Exécution et supervision ==="
check "C11 Falco sur chaque nœud, règles campus chargées, alertes dans Loki" c11
check "C12 Audit logs de l'API server et événements du cluster collectés" c12
check "C13 Alertes Prometheus : cibles campus, règles campus-securite, refus d'admission" c13
echo "=== Livrable ==="
check "C14 CHAINE-CONTROLE.md complet et commité" c14

echo ""
echo "Résultat : ${ok} OK, ${ko} KO"
if [ "$ko" -eq 0 ]; then echo "Tous les voyants sont au vert : chaîne conforme au cahier des charges."; else exit 1; fi
