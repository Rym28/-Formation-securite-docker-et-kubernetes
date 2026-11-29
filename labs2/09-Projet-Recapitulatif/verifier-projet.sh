#!/bin/bash
# ==============================================================================
# Atelier 09 : auto-évaluation du projet récapitulatif (namespace campus-prod)
#
# Bash : Git Bash ou WSL sur votre poste, ou le terminal bootstrap (CloudShell).
#   bash labs/09-Projet-Recapitulatif/verifier-projet.sh
#
# Chaque contrôle affiche OK ou KO ; le script ne modifie rien, sauf un pod de
# test éphémère (audit-curl) supprimé aussitôt.
# ==============================================================================
NS=campus-prod
ok=0; ko=0
check() {
  local label="$1"; shift
  if "$@" >/dev/null 2>&1; then printf '  [OK] %s\n' "$label"; ok=$((ok + 1))
  else printf '  [KO] %s\n' "$label"; ko=$((ko + 1)); fi
}
jp() { kubectl get "$1" -n "$NS" -o jsonpath="$2" 2>/dev/null; }

echo "=== Exercice 1 : socle ==="
check "namespace campus-prod"            kubectl get namespace "$NS"
check "Secret prod-db-credentials"       kubectl get secret prod-db-credentials -n "$NS"
check "ConfigMap prod-backend-config"    kubectl get configmap prod-backend-config -n "$NS"
check "ResourceQuota prod-quota"         kubectl get resourcequota prod-quota -n "$NS"
check "LimitRange prod-limits"           kubectl get limitrange prod-limits -n "$NS"

echo "=== Exercice 2 : base persistante ==="
check "PVC prod-postgres-pvc Bound"      test "$(jp pvc/prod-postgres-pvc '{.status.phase}')" = "Bound"
check "PostgreSQL prêt (1/1)"            test "$(jp deployment/campus-postgres '{.status.readyReplicas}')" = "1"
check "Service postgres"                 kubectl get service postgres -n "$NS"

echo "=== Exercice 3 : API ==="
check "campus-backend : 2 réplicas prêts" test "$(jp deployment/campus-backend '{.status.readyReplicas}')" = "2"
check "Service campus-backend"           kubectl get service campus-backend -n "$NS"
check "/actuator/health répond UP"       sh -c "kubectl run audit-curl -n $NS --image=curlimages/curl:8.10.1 --rm -i --restart=Never --quiet -- curl -s http://campus-backend:8080/actuator/health | grep -q UP"

echo "=== Exercice 4 : frontend ==="
check "campus-frontend : 2 réplicas prêts" test "$(jp deployment/campus-frontend '{.status.readyReplicas}')" = "2"
check "Service NodePort 30089"           test "$(jp service/campus-frontend-svc '{.spec.ports[0].nodePort}')" = "30089"

echo "=== Exercice 5 : sauvegarde planifiée ==="
check "CronJob campus-sauvegarde"        kubectl get cronjob campus-sauvegarde -n "$NS"
check "Au moins une sauvegarde réussie"  sh -c "kubectl get pods -n $NS -l app=campus-sauvegarde --field-selector=status.phase=Succeeded -o name | grep -q pod"

echo ""
echo "Résultat : ${ok} OK, ${ko} KO"
[ "$ko" -eq 0 ] && echo "Tous les voyants sont au vert : projet validé !"
