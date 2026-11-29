#!/usr/bin/env bash
# ==============================================================================
# Atelier 13 — Point de départ : campus-app durci et résilient (fin d'atelier 12)
# ------------------------------------------------------------------------------
# - ~/campus-app : chart d'origine + templates paramétrables, values-securise.yaml,
#   values-resilience.yaml, PDB ; ServiceAccounts, NetworkPolicies ; scripts
#   securite/module5/ (pf.sh, rayon-impact.sh, namespace-campus.yaml) ;
#   mot de passe aléatoire hors Git. Tout fichier écrasé est d'abord sauvegardé
#   dans ~/campus-app.sauvegarde-<date>.
# - Cluster : namespace campus recréé (PSA, quota, LimitRange, SA default neutralisé),
#   release campus (3 backend, 3 frontend, 1 postgres), 6 NetworkPolicies,
#   application web de autre-equipe, aucun nœud cordonné, aucune sonde résiduelle.
# Relançable : le namespace campus est recréé à chaque exécution (≈ 3 à 5 min).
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

echo "==> Vérifications préalables"
[ -d "$SOURCE_APP/campus-chart" ] || die "campus-app introuvable dans $FORMATION (lance le script depuis le dépôt de formation)."
for outil in kubectl helm openssl curl; do
  command -v "$outil" >/dev/null 2>&1 || die "$outil absent : lance d'abord 01-installer-prerequis.sh."
done
kubectl get nodes >/dev/null 2>&1 || die "cluster injoignable : vérifie le kubeconfig de bootstrap (atelier 00)."

echo "==> Copie de travail ~/campus-app"
if [ ! -d "$APP" ]; then
  cp -r "$SOURCE_APP" "$APP"
  echo "    copie créée depuis $SOURCE_APP"
fi

echo "==> Chart durci de fin d'atelier 12 (chart d'origine + fichiers du starter)"
cp -r "$SOURCE_APP/campus-chart" "$TMP/campus-chart"
cp -r "$FICHIERS/campus-chart/." "$TMP/campus-chart/"
if diff -rq "$TMP/campus-chart" "$APP/campus-chart" >/dev/null 2>&1; then
  echo "    déjà en place"
else
  sauvegarder
  rm -rf "$APP/campus-chart"
  cp -r "$TMP/campus-chart" "$APP/campus-chart"
  echo "    chart installé (sans values-digests.yaml : tu le crées à l'exercice 2)"
fi

echo "==> Fichiers de sécurité (ServiceAccounts, NetworkPolicies, scripts du Module 5)"
for f in serviceaccounts.yaml netpol-campus.yaml netpol-campus-prometheus.yaml \
         module5/namespace-campus.yaml module5/pf.sh module5/rayon-impact.sh; do
  installer_fichier "$FICHIERS/securite/$f" "$APP/securite/$f"
done
mkdir -p "$APP/securite/acces" /tmp/module5
chmod 700 "$APP/securite/acces"
if [ ! -s "$APP/securite/acces/db-password" ]; then
  openssl rand -hex 16 > "$APP/securite/acces/db-password"
  echo "    mot de passe PostgreSQL généré dans securite/acces/db-password"
fi
chmod 600 "$APP/securite/acces/db-password"

echo "==> Arrêt d'un port-forward et d'une sonde résiduels"
pkill -f "port-forward -n campus svc/campus-frontend" 2>/dev/null || true
kubectl delete pod sonde -n autre-equipe --ignore-not-found >/dev/null 2>&1 || true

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

echo "==> Release campus durcie (values-securise.yaml + values-resilience.yaml)"
cd "$APP"
helm install campus campus-chart -n campus \
  -f campus-chart/values-securise.yaml -f campus-chart/values-resilience.yaml \
  --set database.credentials.password="$(cat securite/acces/db-password)"
kubectl rollout status deployment/campus-postgres -n campus --timeout=180s
kubectl rollout status deployment/campus-backend -n campus --timeout=300s
kubectl rollout status deployment/campus-frontend -n campus --timeout=180s

echo "==> Cloisonnement réseau (6 NetworkPolicies)"
kubectl apply -f "$APP/securite/netpol-campus.yaml"

echo "==> Application de l'autre équipe (namespace autre-equipe)"
kubectl create namespace autre-equipe --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl create deployment web -n autre-equipe --image=nginxinc/nginx-unprivileged:1.27-alpine \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl expose deployment web -n autre-equipe --port 8080 --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl rollout status deployment/web -n autre-equipe --timeout=120s

echo "==> Port-forward vers le frontend"
bash "$APP/securite/module5/pf.sh"

echo "==> Vérification"
backend="$(kubectl get deploy campus-backend -n campus -o jsonpath='{.status.readyReplicas}')"
frontend="$(kubectl get deploy campus-frontend -n campus -o jsonpath='{.status.readyReplicas}')"
pdb="$(kubectl get pdb -n campus --no-headers | wc -l)"
netpol="$(kubectl get networkpolicy -n campus --no-headers | wc -l)"
cordonnes="$(kubectl get nodes --no-headers | grep -c SchedulingDisabled || true)"
api="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 http://localhost:8080/api/dashboard || true)"
node_ip="$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')"
ingress="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 -H 'Host: campus.local' "http://${node_ip}:30080/" || true)"
echo "    backend prêts : $backend/3 ; frontend prêts : $frontend/3 ; PDB : $pdb ; NetworkPolicies : $netpol"
echo "    nœuds cordonnés : $cordonnes ; /api/dashboard (port-forward) : HTTP $api ; portail par l'Ingress : HTTP $ingress"
[ "$backend" = "3" ] && [ "$frontend" = "3" ] || die "tous les réplicas ne sont pas prêts (kubectl get pods -n campus)."
[ "$pdb" -eq 2 ] && [ "$netpol" -eq 6 ] || die "PDB ou NetworkPolicies incomplets."
[ "$cordonnes" -eq 0 ] || die "un nœud est encore cordonné."
[ "$api" = "200" ] || echo "    ATTENTION : l'API ne répond pas encore 200 ; attends 30 s puis relance bash ~/campus-app/securite/module5/pf.sh"
command -v trivy >/dev/null 2>&1 || echo "    ATTENTION : Trivy absent, lance 01-installer-prerequis.sh avant l'exercice 1."

echo "==> Environnement prêt pour l'atelier 13"
