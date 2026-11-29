#!/usr/bin/env bash
# ==============================================================================
# Atelier 10 — Point de départ, recréé à partir de zéro
# ------------------------------------------------------------------------------
# Ne suppose AUCUN atelier précédent. Prépare :
#   1. ~/campus-app : copie neuve de campus-app (dépôt de formation) + état de
#      fin de l'atelier 09 : chart corrigé (templates, values.yaml sans mot de
#      passe, values-securise.yaml) et ~/campus-app/securite/module4
#      (.checkov.yaml, politiques/, terraform/, terraform-corrige/).
#      Un ~/campus-app existant et différent est d'abord SAUVEGARDÉ dans
#      ~/campus-app.sauvegarde-<date>.
#   2. Cluster : aucune contrainte Gatekeeper, aucune pile de supervision
#      (cet atelier installe Loki et kube-prometheus-stack lui-même), et la
#      version D'ORIGINE de campus-app (celle que l'attaquant va sonder) dans
#      le namespace campus.
# L'audit de l'API server n'est pas modifié : l'Exercice 3 l'active (sans
# effet s'il l'est déjà).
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

[ -d "$CHART_ORIGINE" ] || die "campus-app introuvable dans $FORMATION (lance le script depuis ton clone du dépôt de formation)."
command -v jq >/dev/null 2>&1 || die "jq absent : lance d'abord bash scripts/starter/01-installer-prerequis.sh"

# ------------------------------------------------------------------------------
echo "==> Cluster joignable, 3 nœuds Ready et Calico en marche"
kubectl get nodes >/dev/null 2>&1 || die "kubectl ne joint pas le cluster : vérifie que les nœuds de l'atelier 00 sont démarrés."
PRETS=$(kubectl get nodes --no-headers | awk '$2=="Ready"' | wc -l)
[ "$PRETS" -ge 3 ] || die "seulement $PRETS nœud(s) Ready sur 3 attendus."
CALICO_NB=$(kubectl get pods -A -l k8s-app=calico-node --no-headers 2>/dev/null | wc -l)
CALICO_KO=$(kubectl get pods -A -l k8s-app=calico-node --no-headers 2>/dev/null | awk '$4!="Running"' | wc -l)
[ "$CALICO_NB" -ge 3 ] && [ "$CALICO_KO" -eq 0 ] || die "Calico n'est pas prêt (kubectl get pods -A -l k8s-app=calico-node)."
echo "    OK ($PRETS nœuds, $CALICO_NB pods calico-node)"

# ------------------------------------------------------------------------------
echo "==> Copie de travail ~/campus-app (état de fin de l'atelier 09)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cp -r "$FORMATION/campus-app" "$TMP/campus-app"
cp -r "$FICHIERS/campus-chart/." "$TMP/campus-app/campus-chart/"
mkdir -p "$TMP/campus-app/securite/module4"
cp -r "$FICHIERS/module4/." "$TMP/campus-app/securite/module4/"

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
echo "==> Contrôles d'admission de l'atelier 08 retirés (le pod de test de l'Exercice 2 n'a ni requests ni limits)"
if kubectl get crd constrainttemplates.templates.gatekeeper.sh >/dev/null 2>&1; then
  kubectl delete constraints --all 2>/dev/null || true
  echo "    contraintes Gatekeeper supprimées (Gatekeeper reste installé, sans contrainte)"
else
  echo "    Gatekeeper absent : rien à faire"
fi

# ------------------------------------------------------------------------------
echo "==> Aucune supervision d'un passage précédent (Falco, kube-prometheus-stack, Loki, event-exporter)"
pkill -f "kubectl port-forward" 2>/dev/null || true
helm status falco -n falco >/dev/null 2>&1 && helm uninstall falco -n falco
helm status kube-prometheus-stack -n monitoring >/dev/null 2>&1 && helm uninstall kube-prometheus-stack -n monitoring
helm status loki -n monitoring >/dev/null 2>&1 && helm uninstall loki -n monitoring
kubectl delete clusterrolebinding,clusterrole event-exporter-lecture-evenements --ignore-not-found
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
kubectl delete pod campus-image-inconnue -n campus --ignore-not-found
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
kubectl rollout status deploy/campus-backend  -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s

# ------------------------------------------------------------------------------
echo "==> Vérification"
ERREURS=0
verifier() { if eval "$2" >/dev/null 2>&1; then echo "    OK  $1"; else echo "    KO  $1"; ERREURS=$((ERREURS+1)); fi; }
verifier "chart corrigé dans ~/campus-app (mot de passe obligatoire)" '[ "$(grep -c required ~/campus-app/campus-chart/templates/postgres.yaml)" -eq 1 ]'
verifier "dossier module4 (.checkov.yaml, politiques, terraform-corrige)" '[ -f ~/campus-app/securite/module4/.checkov.yaml ] && [ -d ~/campus-app/securite/module4/terraform-corrige ]'
verifier "5 pods campus Running" '[ "$(kubectl get pods -n campus --no-headers | grep -c " Running ")" -eq 5 ]'
verifier "backend en root (version d origine)" 'kubectl exec -n campus deploy/campus-backend -- id | grep -q "uid=0"'
verifier "aucun namespace monitoring ni falco" '[ -z "$(kubectl get ns monitoring falco --ignore-not-found -o name)" ]'
[ "$ERREURS" -eq 0 ] || die "$ERREURS vérification(s) en échec : relance le script ; si l'échec persiste, préviens le formateur."

if kubectl -n kube-system get pods -l component=kube-apiserver -o jsonpath='{.items[0].spec.containers[0].command}' | grep -q audit-policy-file; then
  echo "    info : l'audit de l'API server est déjà actif (l'Exercice 3 ne le réactivera pas)"
else
  echo "    info : l'audit de l'API server est inactif (tu l'actives à l'Exercice 3)"
fi

echo
echo "==> Environnement prêt pour l'atelier 10"
