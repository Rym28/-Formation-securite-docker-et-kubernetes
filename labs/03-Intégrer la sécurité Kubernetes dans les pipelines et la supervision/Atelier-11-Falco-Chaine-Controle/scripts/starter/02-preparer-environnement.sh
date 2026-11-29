#!/usr/bin/env bash
# ==============================================================================
# Atelier 11 — Point de départ, recréé à partir de zéro
# ------------------------------------------------------------------------------
# Ne suppose AUCUN atelier précédent. Prépare :
#   1. ~/campus-app : copie neuve de campus-app (dépôt de formation) + chart
#      durci et corrigé (fin de l'atelier 09) + ~/campus-app/securite/module4
#      (fin des ateliers 09 et 10 : .checkov.yaml, politiques/, terraform/,
#      terraform-corrige/, outils.sh, loki-values.yaml, kps-values.yaml,
#      event-exporter.yaml, campus-servicemonitor.yaml, campus-alertes.yaml).
#      Un ~/campus-app existant et différent est d'abord SAUVEGARDÉ dans
#      ~/campus-app.sauvegarde-<date>.
#   2. Cluster : aucune contrainte Gatekeeper ni label Pod Security sur campus,
#      pas de Falco (l'Exercice 1 l'installe), la version D'ORIGINE de
#      campus-app, Loki 2.10.2 et kube-prometheus-stack 92.14.1 (ressources
#      limitées), event-exporter, ServiceMonitor et règles d'alerte campus.
#   3. Audit de l'API server (comme à la fin de l'atelier 10), activé par SSH
#      sur k8s-control. Option --sans-audit pour ne pas y toucher.
# Relançable : ce qui est déjà dans l'état attendu n'est pas refait.
# Usage : bash scripts/starter/02-preparer-environnement.sh [--sans-audit]
# ==============================================================================
set -euo pipefail

STARTER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORMATION="$(cd "$STARTER/../../../../.." && pwd)"
FICHIERS="$STARTER/fichiers"
CHART_ORIGINE="$FORMATION/campus-app/campus-chart"
DATE="$(date +%Y%m%d-%H%M%S)"
AVEC_AUDIT=1
[ "${1:-}" = "--sans-audit" ] && AVEC_AUDIT=0

LOKI_STACK_VERSION=2.10.2
KPS_VERSION=92.14.1

die() { echo "ERREUR : $*" >&2; exit 1; }

[ -d "$CHART_ORIGINE" ] || die "campus-app introuvable dans $FORMATION (lance le script depuis ton clone du dépôt de formation)."
command -v jq >/dev/null 2>&1 || die "jq absent : lance d'abord bash scripts/starter/01-installer-prerequis.sh"
command -v openssl >/dev/null 2>&1 || die "openssl absent : lance d'abord bash scripts/starter/01-installer-prerequis.sh"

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
echo "==> Copie de travail ~/campus-app (fin des ateliers 09 et 10)"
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
M4="$HOME/campus-app/securite/module4"

# ------------------------------------------------------------------------------
echo "==> Contrôles d'admission de l'atelier 08 retirés (le pod privilégié de l'Exercice 2 doit passer pour être observé)"
if kubectl get crd constrainttemplates.templates.gatekeeper.sh >/dev/null 2>&1; then
  kubectl delete constraints --all 2>/dev/null || true
  echo "    contraintes Gatekeeper supprimées (Gatekeeper reste installé, sans contrainte)"
else
  echo "    Gatekeeper absent : rien à faire"
fi

# ------------------------------------------------------------------------------
echo "==> Pas de Falco d'un passage précédent (l'Exercice 1 l'installe)"
pkill -f "kubectl port-forward" 2>/dev/null || true
helm status falco -n falco >/dev/null 2>&1 && helm uninstall falco -n falco
kubectl delete ns falco --ignore-not-found --wait=true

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
kubectl delete pod campus-debug-priv campus-debug campus-scan campus-image-inconnue -n campus --ignore-not-found
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
kubectl rollout status deploy/campus-backend  -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s

# ------------------------------------------------------------------------------
echo "==> Loki ${LOKI_STACK_VERSION} et kube-prometheus-stack ${KPS_VERSION} (état de fin de l'atelier 10)"
helm repo add grafana https://grafana.github.io/helm-charts >/dev/null 2>&1 || true
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null 2>&1 || true
helm repo update grafana prometheus-community >/dev/null
helm upgrade --install loki grafana/loki-stack --version "$LOKI_STACK_VERSION" \
  --namespace monitoring --create-namespace \
  -f "$M4/loki-values.yaml" --wait --timeout 5m
# Mot de passe Grafana : conservé s'il existe, sinon généré (jamais écrit dans un fichier)
GRAFANA_PASS="$(kubectl -n monitoring get secret kube-prometheus-stack-grafana -o jsonpath='{.data.admin-password}' 2>/dev/null | base64 -d 2>/dev/null || true)"
[ -n "$GRAFANA_PASS" ] || GRAFANA_PASS="$(openssl rand -base64 18)"
helm upgrade --install kube-prometheus-stack prometheus-community/kube-prometheus-stack --version "$KPS_VERSION" \
  --namespace monitoring -f "$M4/kps-values.yaml" \
  --set grafana.adminPassword="$GRAFANA_PASS" --wait --timeout 10m
unset GRAFANA_PASS

echo "==> event-exporter, ServiceMonitor et règles d'alerte campus"
kubectl apply -f "$M4/event-exporter.yaml" -f "$M4/campus-servicemonitor.yaml" -f "$M4/campus-alertes.yaml"
kubectl rollout status deploy/event-exporter -n monitoring --timeout=120s

# ------------------------------------------------------------------------------
echo "==> Audit de l'API server"
audit_actif() {
  kubectl -n kube-system get pods -l component=kube-apiserver \
    -o jsonpath='{.items[0].spec.containers[0].command}' 2>/dev/null | grep -q audit-policy-file
}
if [ "$AVEC_AUDIT" -eq 0 ]; then
  echo "    --sans-audit : non modifié"
elif audit_actif; then
  echo "    déjà actif"
else
  CLE_SSH=$(find "$FORMATION" "$HOME" -maxdepth 6 -name labsuser.pem 2>/dev/null | sed -n 1p)
  APISERVER=$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')
  CTRL_IP=$(echo "$APISERVER" | sed -E 's#https://([^:/]+).*#\1#')
  if [ -z "$CLE_SSH" ]; then
    echo "    ATTENTION : clé labsuser.pem introuvable : audit NON activé."
    echo "    L'atelier fonctionne quand même, sans la corrélation avec l'audit (Exercice 2, Étape 3)."
  else
    chmod 600 "$CLE_SSH" 2>/dev/null || true
    SSH=(ssh -i "$CLE_SSH" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 "ubuntu@$CTRL_IP")
    echo "    activation sur k8s-control ($CTRL_IP) : l'API server redémarre (≈ 1 min)"
    if "${SSH[@]}" 'sudo mkdir -p /etc/kubernetes/audit /var/log/kubernetes/audit && sudo tee /etc/kubernetes/audit/policy.yaml > /dev/null' < "$FICHIERS/audit/policy.yaml" \
      && "${SSH[@]}" 'sudo bash -s' <<'DISTANT'
set -euo pipefail
M=/etc/kubernetes/manifests/kube-apiserver.yaml
# Sauvegarde HORS de /etc/kubernetes/manifests (sinon le kubelet lancerait un second API server)
test -f /root/kube-apiserver.yaml.avant-audit || cp "$M" /root/kube-apiserver.yaml.avant-audit
if ! grep -q 'audit-policy-file' "$M"; then
  sed -i '/^    - kube-apiserver$/a\    - --audit-policy-file=/etc/kubernetes/audit/policy.yaml\n    - --audit-log-path=/var/log/kubernetes/audit/audit.log\n    - --audit-log-maxage=7\n    - --audit-log-maxbackup=3\n    - --audit-log-maxsize=50' "$M"
  sed -i '/^    volumeMounts:$/a\    - mountPath: /etc/kubernetes/audit\n      name: audit-policy\n      readOnly: true\n    - mountPath: /var/log/kubernetes/audit\n      name: audit-log' "$M"
  sed -i '/^  volumes:$/a\  - hostPath:\n      path: /etc/kubernetes/audit\n      type: DirectoryOrCreate\n    name: audit-policy\n  - hostPath:\n      path: /var/log/kubernetes/audit\n      type: DirectoryOrCreate\n    name: audit-log' "$M"
fi
sleep 30
for i in $(seq 1 36); do
  if curl -sk https://127.0.0.1:6443/readyz 2>/dev/null | grep -q '^ok'; then echo "    API server prêt"; exit 0; fi
  sleep 5
done
echo "    API server KO après 3 min : restauration du manifest d'origine" >&2
cp /root/kube-apiserver.yaml.avant-audit "$M"
exit 1
DISTANT
    then
      until kubectl get --raw /readyz >/dev/null 2>&1; do sleep 5; done
      for i in $(seq 1 12); do audit_actif && break; sleep 5; done
      audit_actif && echo "    audit actif" || echo "    ATTENTION : audit non visible dans le pod kube-apiserver (vérifie sur k8s-control)."
    else
      echo "    ATTENTION : activation de l'audit impossible (SSH ou redémarrage de l'API server)."
      echo "    L'atelier fonctionne quand même, sans la corrélation avec l'audit (Exercice 2, Étape 3)."
      until kubectl get --raw /readyz >/dev/null 2>&1; do sleep 5; done
    fi
  fi
fi

# Le redémarrage de l'API server (activation de l'audit) coupe brièvement les clients
# du cluster : kube-state-metrics, l'opérateur… redémarrent. On attend qu'ils soient prêts.
echo "==> Attente de la pile de supervision après le redémarrage de l'API server"
kubectl wait --for=condition=Ready pods --all -n monitoring --timeout=240s >/dev/null 2>&1 \
  && echo "    tous les pods de monitoring sont prêts" \
  || echo "    certains pods de monitoring ne sont pas encore prêts (voir la vérification ci-dessous)"

# ------------------------------------------------------------------------------
echo "==> Vérification"
ERREURS=0
verifier() { if eval "$2" >/dev/null 2>&1; then echo "    OK  $1"; else echo "    KO  $1"; ERREURS=$((ERREURS+1)); fi; }
verifier "chart durci : mot de passe obligatoire" '[ "$(grep -c required ~/campus-app/campus-chart/templates/postgres.yaml)" -eq 1 ]'
verifier "chart durci : 7 NetworkPolicies" '[ "$(grep -c "^kind:" ~/campus-app/campus-chart/templates/networkpolicy.yaml)" -eq 7 ]'
verifier "outils.sh, kps-values.yaml, campus-alertes.yaml" '[ -f "$M4/outils.sh" ] && [ -f "$M4/kps-values.yaml" ] && [ -f "$M4/campus-alertes.yaml" ]'
verifier "releases campus, loki, kube-prometheus-stack deployed" '[ "$(helm list -A -o json | jq "[.[] | select(.name==\"campus\" or .name==\"loki\" or .name==\"kube-prometheus-stack\") | select(.status==\"deployed\")] | length")" -eq 3 ]'
verifier "tous les pods de monitoring Running" '[ "$(kubectl get pods -n monitoring --no-headers | grep -v -e " Running " -e " Completed " | wc -l)" -eq 0 ]'
verifier "backend en root (version d origine)" 'kubectl exec -n campus deploy/campus-backend -- id | grep -q "uid=0"'
verifier "ServiceMonitor et PrometheusRule campus" 'kubectl get servicemonitor campus-backend -n campus && kubectl get prometheusrule campus-securite -n campus'
verifier "pas de Falco" '! helm status falco -n falco'
[ "$ERREURS" -eq 0 ] || die "$ERREURS vérification(s) en échec : relance le script ; si l'échec persiste, préviens le formateur."
audit_actif && echo "    info : audit de l'API server actif" || echo "    info : audit de l'API server inactif"

echo
echo "==> Environnement prêt pour l'atelier 11"
