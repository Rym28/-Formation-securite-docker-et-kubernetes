#!/usr/bin/env bash
# ==============================================================================
# Atelier 14 — Point de départ : fin d'atelier 13 (durci, résilient, épinglé, scanné)
# ------------------------------------------------------------------------------
# - ~/campus-app : chart d'origine + durcissement + résilience + values-digests.yaml
#   (régénéré à partir des digests du registre) ; ServiceAccounts, NetworkPolicies,
#   scripts du Module 5 ; PRIORISATION-CVE.md (ta version est conservée) ;
#   securite/RISQUES.md de l'atelier 01 (sinon la liste minimale du starter).
#   Tout fichier écrasé est d'abord sauvegardé dans ~/campus-app.sauvegarde-<date>.
# - Cluster : namespace campus recréé (PSA, quota, LimitRange, SA), release campus
#   épinglée par digest, 6 NetworkPolicies, autre-equipe ; namespace audit et
#   conteneur campus-pg-audit supprimés ; aucun nœud cordonné.
# - Contexte existant à durcir (exercice 3) : namespace campus-legacy recréé avec le
#   chart d'ORIGINE tel que livré (release campus-legacy, 1 réplica par composant,
#   Ingress désactivé pour ne pas entrer en conflit avec campus) et un RoleBinding
#   hérité ; ses indicateurs de départ sont écrits dans /tmp/module5/legacy-avant.txt.
# - securite/PLAN-DURCISSEMENT.md : gabarit installé s'il n'existe pas (ton plan est conservé).
# - /tmp/module5/cve-avant.txt : compteurs de CVE des images exécutées (Trivy).
# Relançable : les namespaces campus et campus-legacy sont recréés à chaque exécution (≈ 6 à 9 min).
# Usage : bash scripts/starter/02-preparer-environnement.sh
# ==============================================================================
set -euo pipefail

STARTER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORMATION="$(cd "$STARTER/../../../../.." && pwd)"
FICHIERS="$STARTER/fichiers"
SOURCE_APP="$FORMATION/campus-app"
APP="$HOME/campus-app"
SAUVEGARDE=""
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

die() { echo "ERREUR : $*" >&2; exit 1; }
sauvegarder() {   # une seule sauvegarde complète par exécution, avant la première écriture
  if [ -z "$SAUVEGARDE" ] && [ -d "$APP" ]; then
    SAUVEGARDE="$HOME/campus-app.sauvegarde-$(date +%Y%m%d-%H%M%S)"
    cp -a "$APP" "$SAUVEGARDE"
    echo "    Ton travail existant est sauvegardé dans $SAUVEGARDE"
  fi
}
installer_fichier() {   # installer_fichier <source> <destination> : copie, en sauvegardant si différent
  if [ -f "$2" ] && cmp -s "$1" "$2"; then return 0; fi
  [ -f "$2" ] && sauvegarder
  mkdir -p "$(dirname "$2")"
  cp "$1" "$2"
  echo "    $2"
}
digest_registre() {   # digest_registre <image:tag> : digest du registre, via docker pull
  docker pull -q "$1" >/dev/null || return 0
  docker inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' "$1" \
    | grep "^${1%:*}@" | sed -n 1p | sed 's/.*@//' || true
}

echo "==> Vérifications préalables"
[ -d "$SOURCE_APP/campus-chart" ] || die "campus-app introuvable dans $FORMATION (lance le script depuis le dépôt de formation)."
for outil in kubectl helm docker openssl jq trivy column; do
  command -v "$outil" >/dev/null 2>&1 || die "$outil absent : lance d'abord 01-installer-prerequis.sh."
done
kubectl get nodes >/dev/null 2>&1 || die "cluster injoignable : vérifie le kubeconfig de bootstrap (atelier 00)."

echo "==> Copie de travail ~/campus-app"
if [ ! -d "$APP" ]; then
  cp -r "$SOURCE_APP" "$APP"
  echo "    copie créée depuis $SOURCE_APP"
fi

echo "==> Digests des trois images (épinglage de fin d'atelier 13)"
D_BACKEND="$(digest_registre regaieg/campus:backend-1.0.0)"
D_FRONTEND="$(digest_registre regaieg/campus:frontend-1.0.0)"
D_POSTGRES="$(digest_registre postgres:16-alpine)"
for d in "$D_BACKEND" "$D_FRONTEND" "$D_POSTGRES"; do
  case "$d" in sha256:*) ;; *) die "digest introuvable (accès au registre Docker Hub ?)." ;; esac
done

echo "==> Chart de fin d'atelier 13 (origine + durcissement + résilience + digests)"
cp -r "$SOURCE_APP/campus-chart" "$TMP/campus-chart"
cp -r "$FICHIERS/campus-chart/." "$TMP/campus-chart/"
cat > "$TMP/campus-chart/values-digests.yaml" << EOF
# Épinglage par digest — atelier 13 (s'ajoute à values-securise.yaml et values-resilience.yaml)
database:
  image:
    tag: "16-alpine@${D_POSTGRES}"
backend:
  image:
    tag: "backend-1.0.0@${D_BACKEND}"
frontend:
  image:
    tag: "frontend-1.0.0@${D_FRONTEND}"
EOF
if diff -rq "$TMP/campus-chart" "$APP/campus-chart" >/dev/null 2>&1; then
  echo "    déjà en place"
else
  sauvegarder
  rm -rf "$APP/campus-chart"
  cp -r "$TMP/campus-chart" "$APP/campus-chart"
  echo "    chart installé avec values-digests.yaml régénéré"
fi
cat "$APP/campus-chart/values-digests.yaml"

echo "==> Fichiers de sécurité (ServiceAccounts, NetworkPolicies, scripts du Module 5)"
for f in serviceaccounts.yaml netpol-campus.yaml netpol-campus-prometheus.yaml \
         module5/namespace-campus.yaml module5/pf.sh module5/rayon-impact.sh; do
  installer_fichier "$FICHIERS/securite/$f" "$APP/securite/$f"
done
if [ -f "$APP/securite/module5/PRIORISATION-CVE.md" ]; then
  echo "    PRIORISATION-CVE.md de l'atelier 13 conservé"
else
  cp "$FICHIERS/securite/module5/PRIORISATION-CVE.md" "$APP/securite/module5/"
  echo "    PRIORISATION-CVE.md vierge installé : complète-le (Étape 0)"
fi
installer_fichier "$FICHIERS/securite/PLAN-DURCISSEMENT-gabarit.md" "$APP/securite/module5/PLAN-DURCISSEMENT-gabarit.md"
if [ -f "$APP/securite/PLAN-DURCISSEMENT.md" ]; then
  echo "    PLAN-DURCISSEMENT.md existant conservé (gabarit de l'exercice 3 : securite/module5/PLAN-DURCISSEMENT-gabarit.md)"
else
  cp "$FICHIERS/securite/PLAN-DURCISSEMENT-gabarit.md" "$APP/securite/PLAN-DURCISSEMENT.md"
  echo "    gabarit PLAN-DURCISSEMENT.md installé (exercice 3)"
fi
if [ -f "$APP/securite/RISQUES.md" ]; then
  echo "    RISQUES.md de l'atelier 01 conservé"
else
  cp "$FICHIERS/securite/RISQUES-minimal.md" "$APP/securite/RISQUES.md"
  echo "    RISQUES.md absent : liste minimale du starter installée"
fi
mkdir -p "$APP/securite/acces" /tmp/module5
chmod 700 "$APP/securite/acces"
if [ ! -s "$APP/securite/acces/db-password" ]; then
  openssl rand -hex 16 > "$APP/securite/acces/db-password"
  echo "    mot de passe PostgreSQL généré dans securite/acces/db-password"
fi
chmod 600 "$APP/securite/acces/db-password"

echo "==> Arrêt des restes d'un passage précédent (port-forward, sonde, audit, conteneur Docker)"
pkill -f "port-forward -n campus svc/campus-frontend" 2>/dev/null || true
kubectl delete pod sonde -n autre-equipe --ignore-not-found >/dev/null 2>&1 || true
kubectl delete namespace audit --ignore-not-found --wait=true --timeout=300s
docker rm -f campus-pg-audit >/dev/null 2>&1 && echo "    conteneur campus-pg-audit supprimé" || true

echo "==> Remise en service de tous les nœuds (uncordon)"
for n in $(kubectl get nodes -o name); do
  kubectl uncordon "$n" >/dev/null
done

echo "==> Gatekeeper (atelier 08)"
if kubectl get crd constrainttemplates.templates.gatekeeper.sh >/dev/null 2>&1; then
  contraintes="$(kubectl get constraints -o name 2>/dev/null || true)"
  if [ -n "$contraintes" ]; then
    echo "$contraintes" | xargs -r -I{} kubectl patch {} --type merge -p '{"spec":{"enforcementAction":"dryrun"}}' >/dev/null
    echo "    contraintes passées en dryrun : remets-les en deny au nettoyage"
  else
    echo "    installé, aucune contrainte"
  fi
else
  echo "    absent : rien à faire"
fi

echo "==> Namespace campus recréé avec ses garde-fous (PSA, quota, LimitRange, SA)"
helm uninstall campus -n campus >/dev/null 2>&1 && echo "    ancienne release campus désinstallée" || true
kubectl delete namespace campus --ignore-not-found --wait=true --timeout=300s
kubectl create namespace campus
kubectl label namespace campus --overwrite \
  pod-security.kubernetes.io/enforce=baseline pod-security.kubernetes.io/enforce-version=v1.30 \
  pod-security.kubernetes.io/warn=restricted pod-security.kubernetes.io/audit=restricted
kubectl apply -f "$APP/securite/module5/namespace-campus.yaml"
kubectl patch serviceaccount default -n campus -p '{"automountServiceAccountToken": false}'
kubectl apply -f "$APP/securite/serviceaccounts.yaml"

echo "==> Release campus durcie et épinglée (3 surcouches)"
cd "$APP"
helm install campus campus-chart -n campus \
  -f campus-chart/values-securise.yaml -f campus-chart/values-resilience.yaml -f campus-chart/values-digests.yaml \
  --set database.credentials.password="$(cat securite/acces/db-password)"
kubectl rollout status deployment/campus-postgres -n campus --timeout=180s
kubectl rollout status deployment/campus-backend -n campus --timeout=300s
kubectl rollout status deployment/campus-frontend -n campus --timeout=180s
kubectl apply -f "$APP/securite/netpol-campus.yaml"

echo "==> Application de l'autre équipe (namespace autre-equipe)"
kubectl create namespace autre-equipe --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl create deployment web -n autre-equipe --image=nginxinc/nginx-unprivileged:1.27-alpine \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl expose deployment web -n autre-equipe --port 8080 --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl rollout status deployment/web -n autre-equipe --timeout=120s

echo "==> Contexte existant à durcir : namespace campus-legacy (chart d'origine, tel que livré)"
# VOLONTAIREMENT NON SÉCURISÉ — contexte hérité : root, token monté, ServiceAccount default,
# images par tag, mot de passe par défaut, aucune NetworkPolicy, ni PSA ni quota, droit d'édition hérité.
helm uninstall campus-legacy -n campus-legacy >/dev/null 2>&1 && echo "    ancienne release campus-legacy désinstallée" || true
kubectl delete namespace campus-legacy --ignore-not-found --wait=true --timeout=300s
kubectl create namespace campus-legacy
helm install campus-legacy "$SOURCE_APP/campus-chart" -n campus-legacy \
  --set ingress.enabled=false --set backend.replicaCount=1 --set frontend.replicaCount=1
kubectl apply -f "$FICHIERS/legacy/rolebinding-prestataire.yaml"
kubectl rollout status deployment/campus-postgres -n campus-legacy --timeout=180s
kubectl rollout status deployment/campus-backend -n campus-legacy --timeout=300s
kubectl rollout status deployment/campus-frontend -n campus-legacy --timeout=180s
bash "$STARTER/../verifier-plan.sh" --indicateurs > /tmp/module5/legacy-avant.txt \
  || echo "    ATTENTION : indicateurs de départ non calculés (relance le script)"
sed 's/^/    /' /tmp/module5/legacy-avant.txt

echo "==> Compteurs de CVE des images exécutées (≈ 2 à 4 min au premier lancement de Trivy)"
mkdir -p /tmp/module5/trivy
for img in $(kubectl get pods -n campus -o jsonpath='{range .items[*]}{.spec.containers[*].image}{"\n"}{end}' | sort -u); do
  f=/tmp/module5/trivy/$(echo "$img" | tr '/:@' '___').json
  trivy image --quiet --scanners vuln --format json --output "$f" "$img"
  jq -r --arg img "$img" '[.Results[]?.Vulnerabilities[]?] as $v
    | "\($img)\tCRITICAL=\([$v[]|select(.Severity=="CRITICAL")]|length)\tHIGH=\([$v[]|select(.Severity=="HIGH")]|length)\tcorrigeables=\([$v[]|select(.Severity=="CRITICAL" or .Severity=="HIGH")|select((.FixedVersion // "")!="")]|length)"' "$f"
done | column -t | tee /tmp/module5/cve-avant.txt

echo "==> Port-forward vers le frontend (accès de secours)"
bash "$APP/securite/module5/pf.sh"

echo "==> Vérification"
epingles="$(kubectl get pods -n campus -o jsonpath='{range .items[*]}{.spec.containers[*].image}{"\n"}{end}' | sort -u | grep -c '@sha256:' || true)"
netpol="$(kubectl get networkpolicy -n campus --no-headers | wc -l)"
cordonnes="$(kubectl get nodes --no-headers | grep -c SchedulingDisabled || true)"
echo "    images épinglées par digest : $epingles/3 ; NetworkPolicies : $netpol ; nœuds cordonnés : $cordonnes"
[ "$epingles" -eq 3 ] || die "les trois images ne sont pas épinglées par digest."
[ "$netpol" -eq 6 ] || die "NetworkPolicies incomplètes."
[ "$cordonnes" -eq 0 ] || die "un nœud est encore cordonné."
[ -s /tmp/module5/cve-avant.txt ] || die "/tmp/module5/cve-avant.txt est vide (scan Trivy interrompu ?)."
legacy="$(kubectl get deployment -n campus-legacy --no-headers 2>/dev/null | awk '$2 ~ /^1\/1$/' | wc -l)"
echo "    contexte existant campus-legacy : $legacy/3 Deployments disponibles ; indicateurs de départ : /tmp/module5/legacy-avant.txt"
[ "$legacy" -eq 3 ] || die "le contexte existant campus-legacy n'est pas entièrement disponible."
grep -q '^pods_root=' /tmp/module5/legacy-avant.txt 2>/dev/null || die "indicateurs de départ absents de /tmp/module5/legacy-avant.txt."
profil="$(kubectl get pod -n kube-system -l component=kube-scheduler -o jsonpath='{.items[0].spec.containers[0].command}' 2>/dev/null | grep -c 'profiling=false' || true)"
if [ "$profil" -ge 1 ]; then
  echo "    INFO : --profiling=false est déjà posé sur le control plane (passage précédent) :"
  echo "           les contrôles 1.3.2 et 1.4.1 seront déjà PASS dans le premier rapport kube-bench."
fi
[ -d "$HOME/outils/docker-bench-security" ] || echo "    ATTENTION : Docker Bench absent, relance 01-installer-prerequis.sh (exercice 2, facultatif)."

echo "==> Environnement prêt pour l'atelier 14"
