#!/usr/bin/env bash
# ==============================================================================
# Atelier 11 — Point de départ : cluster propre + campus-app TEL QUE LIVRÉ
# ------------------------------------------------------------------------------
# - ~/campus-app : chart d'origine (le reste de ta copie est conservé, ton
#   securite/RISQUES.md compris) ; tout travail écrasé est d'abord sauvegardé
#   dans ~/campus-app.sauvegarde-<date>.
# - Cluster : aucune release campus, aucun namespace campus / autre-equipe / audit,
#   aucun nœud cordonné ; contraintes Gatekeeper éventuelles en dryrun.
# Relançable : le résultat est toujours le même.
# Usage : bash scripts/starter/02-preparer-environnement.sh
# ==============================================================================
set -euo pipefail

STARTER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORMATION="$(cd "$STARTER/../../../../.." && pwd)"
SOURCE_APP="$FORMATION/campus-app"
APP="$HOME/campus-app"
SAUVEGARDE=""

die() { echo "ERREUR : $*" >&2; exit 1; }
sauvegarder() {   # une seule sauvegarde complète par exécution, avant la première écriture
  if [ -z "$SAUVEGARDE" ] && [ -d "$APP" ]; then
    SAUVEGARDE="$HOME/campus-app.sauvegarde-$(date +%Y%m%d-%H%M%S)"
    cp -a "$APP" "$SAUVEGARDE"
    echo "    Ton travail existant est sauvegardé dans $SAUVEGARDE"
  fi
}

echo "==> Vérifications préalables"
[ -d "$SOURCE_APP/campus-chart" ] || die "campus-app introuvable dans $FORMATION (lance le script depuis le dépôt de formation)."
for outil in kubectl helm; do
  command -v "$outil" >/dev/null 2>&1 || die "$outil absent : lance d'abord 01-installer-prerequis.sh."
done
kubectl get nodes >/dev/null 2>&1 || die "cluster injoignable : vérifie le kubeconfig de bootstrap (atelier 00)."

echo "==> Copie de travail ~/campus-app avec le chart d'origine"
if [ ! -d "$APP" ]; then
  cp -r "$SOURCE_APP" "$APP"
  echo "    copie créée depuis $SOURCE_APP"
elif diff -rq "$SOURCE_APP/campus-chart" "$APP/campus-chart" >/dev/null 2>&1; then
  echo "    chart déjà dans son état d'origine"
else
  sauvegarder
  rm -rf "$APP/campus-chart"
  cp -r "$SOURCE_APP/campus-chart" "$APP/campus-chart"
  echo "    chart réinitialisé à l'état livré"
fi
mkdir -p "$APP/securite/module5" "$APP/securite/acces" /tmp/module5
chmod 700 "$APP/securite/acces"
[ -f "$APP/securite/RISQUES.md" ] && echo "    RISQUES.md de l'atelier 01 conservé"

echo "==> Arrêt d'un port-forward éventuel"
pkill -f "port-forward -n campus svc/campus-frontend" 2>/dev/null || true

echo "==> Suppression des restes d'un passage précédent (release, namespaces, conteneur d'audit)"
helm uninstall campus -n campus >/dev/null 2>&1 && echo "    release campus désinstallée" || true
kubectl delete namespace campus autre-equipe audit --ignore-not-found --wait=true --timeout=300s
if command -v docker >/dev/null 2>&1; then
  docker rm -f campus-pg-audit >/dev/null 2>&1 && echo "    conteneur campus-pg-audit supprimé" || true
fi

echo "==> Remise en service de tous les nœuds (uncordon)"
for n in $(kubectl get nodes -o name); do
  kubectl uncordon "$n" >/dev/null
done

echo "==> Gatekeeper (atelier 07)"
if kubectl get crd constrainttemplates.templates.gatekeeper.sh >/dev/null 2>&1; then
  contraintes="$(kubectl get constraints -o name 2>/dev/null || true)"
  if [ -n "$contraintes" ]; then
    echo "$contraintes" | xargs -r -I{} kubectl patch {} --type merge -p '{"spec":{"enforcementAction":"dryrun"}}' >/dev/null
    echo "    contraintes passées en dryrun (le chart d'origine tourne en root) : remets-les en deny au nettoyage"
  else
    echo "    installé, aucune contrainte"
  fi
else
  echo "    absent : rien à faire"
fi

echo "==> Vérification"
prets="$(kubectl get nodes --no-headers | awk '$2 ~ /^Ready$/' | wc -l)"
cordonnes="$(kubectl get nodes --no-headers | grep -c SchedulingDisabled || true)"
calico="$(kubectl get pods -A -l k8s-app=calico-node --no-headers 2>/dev/null | grep -c Running || true)"
echo "    nœuds Ready : $prets (attendu : 3) ; cordonnés : $cordonnes ; pods calico-node Running : $calico"
[ "$calico" -ge 1 ] || die "Calico absent : les NetworkPolicies de l'exercice 3 seraient ignorées. Utilise le cluster de l'atelier 00."
[ "$cordonnes" -eq 0 ] || die "un nœud est encore cordonné."
[ -z "$(helm list -n campus -q 2>/dev/null)" ] || die "une release subsiste dans le namespace campus."
[ "$prets" -ge 3 ] || echo "    ATTENTION : moins de 3 nœuds Ready ; la répartition de l'exercice 3 sera incomplète."
ls -d "$APP/securite/module5" >/dev/null

echo "==> Environnement prêt pour l'atelier 11"
