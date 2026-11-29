#!/usr/bin/env bash
# ==============================================================================
# Atelier 09 — Point de départ, recréé à partir de zéro
# ------------------------------------------------------------------------------
# Ne suppose AUCUN atelier précédent. Prépare :
#   1. ~/campus-app : copie neuve de campus-app (dépôt de formation) + état de
#      fin de l'atelier 08 (templates paramétrables, values-securise.yaml,
#      securite/serviceaccounts.yaml et securite/netpol-campus.yaml) ;
#      dossier de travail ~/campus-app/securite/module4.
#      Un ~/campus-app existant et différent est d'abord SAUVEGARDÉ dans
#      ~/campus-app.sauvegarde-<date>.
#   2. Cluster : aucune pile de supervision (Loki, kube-prometheus-stack, Falco),
#      aucune contrainte Gatekeeper, et la version D'ORIGINE de campus-app
#      (chart du dépôt, values.yaml, Ingress désactivé) dans le namespace campus.
# Relançable : ce qui est déjà dans l'état attendu n'est pas refait.
# Usage : bash scripts/starter/02-preparer-environnement.sh
# ==============================================================================
set -euo pipefail

STARTER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORMATION="$(cd "$STARTER/../../../../.." && pwd)"
FICHIERS="$STARTER/fichiers"
CHART_ORIGINE="$FORMATION/campus-app/campus-chart"
DATE="$(date +%Y%m%d-%H%M%S)"

die() { echo "ERREUR : $*" >&2; exit 1; }

[ -d "$FORMATION/campus-app/campus-chart" ] || die "campus-app introuvable dans $FORMATION (lance le script depuis ton clone du dépôt de formation)."

# ------------------------------------------------------------------------------
echo "==> Cluster joignable, 3 nœuds Ready et Calico en marche"
kubectl get nodes >/dev/null 2>&1 || die "kubectl ne joint pas le cluster : vérifie que les nœuds de l'atelier 00 sont démarrés."
PRETS=$(kubectl get nodes --no-headers | awk '$2=="Ready"' | wc -l)
[ "$PRETS" -ge 3 ] || die "seulement $PRETS nœud(s) Ready sur 3 attendus."
CALICO_KO=$(kubectl get pods -A -l k8s-app=calico-node --no-headers 2>/dev/null | awk '$4!="Running"' | wc -l)
CALICO_NB=$(kubectl get pods -A -l k8s-app=calico-node --no-headers 2>/dev/null | wc -l)
[ "$CALICO_NB" -ge 3 ] && [ "$CALICO_KO" -eq 0 ] || die "Calico n'est pas prêt (kubectl get pods -A -l k8s-app=calico-node)."
echo "    OK ($PRETS nœuds, $CALICO_NB pods calico-node)"

# ------------------------------------------------------------------------------
echo "==> Copie de travail ~/campus-app (état de fin de l'atelier 08)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cp -r "$FORMATION/campus-app" "$TMP/campus-app"
cp "$FICHIERS"/campus-chart/templates/*.yaml "$TMP/campus-app/campus-chart/templates/"
cp "$FICHIERS"/campus-chart/values-securise.yaml "$TMP/campus-app/campus-chart/"
mkdir -p "$TMP/campus-app/securite/module4"
cp "$FICHIERS"/securite/*.yaml "$TMP/campus-app/securite/"

if [ -d "$HOME/campus-app" ] && diff -rq "$TMP/campus-app" "$HOME/campus-app" >/dev/null 2>&1; then
  echo "    déjà dans l'état attendu"
else
  if [ -d "$HOME/campus-app" ]; then
    mv "$HOME/campus-app" "$HOME/campus-app.sauvegarde-$DATE"
    echo "    ton travail précédent est sauvegardé dans ~/campus-app.sauvegarde-$DATE"
  fi
  cp -r "$TMP/campus-app" "$HOME/campus-app"
  echo "    ~/campus-app recréé"
fi

# ------------------------------------------------------------------------------
echo "==> Contrôles d'admission de l'atelier 08 retirés (ils empêcheraient d'observer les attaques des ateliers 10 et 11)"
if kubectl get crd constrainttemplates.templates.gatekeeper.sh >/dev/null 2>&1; then
  kubectl delete constraints --all 2>/dev/null || true
  echo "    contraintes Gatekeeper supprimées (Gatekeeper reste installé, sans contrainte)"
else
  echo "    Gatekeeper absent : rien à faire"
fi

# ------------------------------------------------------------------------------
echo "==> Aucune pile de supervision d'un passage précédent (Falco, kube-prometheus-stack, Loki)"
helm status falco -n falco >/dev/null 2>&1 && helm uninstall falco -n falco
helm status kube-prometheus-stack -n monitoring >/dev/null 2>&1 && helm uninstall kube-prometheus-stack -n monitoring
helm status loki -n monitoring >/dev/null 2>&1 && helm uninstall loki -n monitoring
kubectl delete ns monitoring falco --ignore-not-found --wait=true

# ------------------------------------------------------------------------------
echo "==> campus-app D'ORIGINE dans le namespace campus"
campus_origine_ok() {
  helm status campus -n campus >/dev/null 2>&1 || return 1
  [ "$(helm get values campus -n campus -o json | jq -c .)" = '{"ingress":{"enabled":false}}' ] || return 1
  [ "$(helm list -n campus -o json | jq -r '.[] | select(.name=="campus") | .chart')" = "campus-chart-1.0.0" ] || return 1
  [ "$(kubectl get networkpolicy -n campus --no-headers 2>/dev/null | wc -l)" -eq 0 ] || return 1
  [ -z "$(kubectl get ns campus -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/enforce}')" ] || return 1
  [ -z "$(kubectl get deploy campus-backend -n campus -o jsonpath='{.spec.template.spec.serviceAccountName}')" ] || return 1
}
if campus_origine_ok; then
  echo "    version d'origine déjà déployée"
else
  echo "    (re)déploiement de la version d'origine : le namespace campus est recréé"
  helm uninstall campus -n campus >/dev/null 2>&1 || true
  kubectl delete ns campus --ignore-not-found --wait=true
  helm install campus "$CHART_ORIGINE" -n campus --create-namespace --set ingress.enabled=false
fi
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
kubectl rollout status deploy/campus-backend  -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s

# ------------------------------------------------------------------------------
echo "==> Vérification"
ERREURS=0
verifier() { if eval "$2" >/dev/null 2>&1; then echo "    OK  $1"; else echo "    KO  $1"; ERREURS=$((ERREURS+1)); fi; }
verifier "values-securise.yaml présent (3 runAsNonRoot)" '[ "$(grep -c "runAsNonRoot: true" ~/campus-app/campus-chart/values-securise.yaml)" -eq 3 ]'
verifier "template backend paramétrable (serviceAccountName)" '[ "$(grep -c serviceAccountName ~/campus-app/campus-chart/templates/backend.yaml)" -eq 2 ]'
verifier "NetworkPolicies de l'atelier 08 sans trou" '[ "$(grep -c "____" ~/campus-app/securite/netpol-campus.yaml)" -eq 0 ]'
verifier "dossier ~/campus-app/securite/module4" '[ -d ~/campus-app/securite/module4 ]'
verifier "5 pods campus Running" '[ "$(kubectl get pods -n campus --no-headers | grep -c " Running ")" -eq 5 ]'
verifier "aucune NetworkPolicy dans campus (version d origine)" '[ "$(kubectl get networkpolicy -n campus --no-headers 2>/dev/null | wc -l)" -eq 0 ]'
[ "$ERREURS" -eq 0 ] || die "$ERREURS vérification(s) en échec : relance le script ; si l'échec persiste, préviens le formateur."

echo
echo "==> Environnement prêt pour l'atelier 09"
