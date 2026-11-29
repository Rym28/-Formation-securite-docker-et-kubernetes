#!/usr/bin/env bash
# ==============================================================================
# Atelier 08 — Point de départ : campus-app durci (pods restricted + NetworkPolicies)
# ------------------------------------------------------------------------------
# Recrée à partir de zéro, sans supposer qu'un autre atelier a été fait :
#   1. vérifie le cluster, Calico et l'Ingress Controller ;
#   2. supprime les restes d'un passage précédent de l'atelier 08 (contraintes
#      Gatekeeper, namespaces et rôles du modèle, pods de test de l'auto-évaluation)
#      et repart d'un namespace campus vierge ;
#   3. installe dans ~/campus-app le chart d'origine + les templates
#      paramétrables + values-securise.yaml COMPLET + ServiceAccounts, rôles
#      d'équipe et NetworkPolicies (sauvegarde ton travail avant) ;
#   4. génère le mot de passe de la base hors Git (s'il n'existe pas) ;
#   5. crée campus en Pod Security restricted, identités, RBAC, release campus,
#      puis les 6 NetworkPolicies, et vérifie.
# Gatekeeper n'est pas installé ici (exercice 1) ; s'il l'est déjà, il reste en place
# sans contrainte. Le chiffrement etcd et le certificat d'alice ne sont pas nécessaires.
# Relançable.
# Usage : bash scripts/starter/02-preparer-environnement.sh
# ==============================================================================
set -euo pipefail

STARTER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORMATION="$(cd "$STARTER/../../../../.." && pwd)"
SOURCE_APP="$FORMATION/campus-app"
FICHIERS="$STARTER/fichiers"
APP="$HOME/campus-app"

[ -d "$SOURCE_APP/campus-chart" ] || {
  echo "ERREUR : $SOURCE_APP/campus-chart introuvable (racine de la formation : $FORMATION)." >&2
  exit 1
}

echo "==> Accès au cluster"
kubectl get nodes >/dev/null 2>&1 || {
  echo "ERREUR : kubectl ne joint pas le cluster. Lance d'abord 01-installer-prerequis.sh." >&2
  exit 1
}

echo "==> CNI Calico (indispensable pour que les NetworkPolicies soient appliquées)"
if kubectl get pods -A -l k8s-app=calico-node --no-headers 2>/dev/null | grep -q Running; then
  echo "    Calico présent"
else
  echo "ERREUR : aucun pod calico-node en Running : préviens le formateur (n'installe pas un second CNI)." >&2
  exit 1
fi

echo "==> Namespace campus vierge"
pkill -f "port-forward svc/campus-frontend" 2>/dev/null || true
helm uninstall campus -n campus --wait 2>/dev/null || true
kubectl delete namespace campus demo-evasion --ignore-not-found
# Namespaces et rôles du modèle d'entreprise (exercice 4) ; lab02 : ancien libellé, nettoyé aussi
kubectl delete namespace -l 'cree-par in (securite-kubernetes,lab02)' --ignore-not-found
kubectl delete clusterrole,clusterrolebinding -l 'cree-par in (securite-kubernetes,lab02)' --ignore-not-found
# Restes d'une auto-évaluation interrompue (scripts/verifier-modele.sh) : pods de test, namespace temporaire
kubectl delete pod -A -l verif-modele=sonde --ignore-not-found >/dev/null 2>&1 || true
kubectl delete namespace -l verif-modele=temporaire --ignore-not-found
rm -f /tmp/pod-presse.yaml
if kubectl get crd constrainttemplates.templates.gatekeeper.sh >/dev/null 2>&1; then
  echo "    retrait des contraintes Gatekeeper d'un passage précédent (Gatekeeper lui-même reste installé)"
  kubectl delete constraints --all 2>/dev/null || true
  kubectl delete constrainttemplate k8scampusimagetag k8scampusresources k8scampusnoprivileged --ignore-not-found
fi

echo "==> Fichiers de départ dans ~/campus-app"
CIBLE="$(mktemp -d)"
trap 'rm -rf "$CIBLE"' EXIT
cp -r "$SOURCE_APP/campus-chart" "$CIBLE/"
cp -r "$FICHIERS/campus-chart/." "$CIBLE/campus-chart/"
mkdir -p "$CIBLE/securite"
cp "$FICHIERS"/securite/*.yaml "$CIBLE/securite/"

NOUVELLE_COPIE=non
if [ ! -d "$APP" ]; then
  cp -r "$SOURCE_APP" "$APP"
  NOUVELLE_COPIE=oui
  echo "    copie créée depuis $SOURCE_APP"
fi
A_JOUR=oui
diff -rq "$CIBLE/campus-chart" "$APP/campus-chart" >/dev/null 2>&1 || A_JOUR=non
for f in "$CIBLE"/securite/*.yaml; do
  cmp -s "$f" "$APP/securite/$(basename "$f")" || A_JOUR=non
done
if [ "$A_JOUR" = oui ]; then
  echo "    chart et fichiers securite/ déjà dans l'état de départ : rien à remplacer"
else
  if [ "$NOUVELLE_COPIE" = non ]; then
    SAUVEGARDE="$HOME/campus-app.sauvegarde-$(date +%Y%m%d-%H%M%S)"
    cp -a "$APP" "$SAUVEGARDE"
    echo "    ⚠️  ton travail existant est sauvegardé dans $SAUVEGARDE"
  fi
  rm -rf "$APP/campus-chart"
  cp -r "$CIBLE/campus-chart" "$APP/"
  mkdir -p "$APP/securite"
  cp "$CIBLE"/securite/*.yaml "$APP/securite/"
  echo "    chart (templates paramétrables + values-securise.yaml complet) et securite/*.yaml installés"
fi

echo "==> Mot de passe de la base (hors Git, lisible par toi seul)"
mkdir -p "$APP/securite/acces"
chmod 700 "$APP/securite/acces"
if [ -s "$APP/securite/acces/db-password" ]; then
  echo "    déjà présent : conservé"
else
  openssl rand -hex 16 > "$APP/securite/acces/db-password"
  echo "    généré dans ~/campus-app/securite/acces/db-password"
fi
chmod 600 "$APP/securite/acces/db-password"

echo "==> Namespace campus en Pod Security restricted, identités, RBAC et déploiement du chart"
kubectl create namespace campus
kubectl label --overwrite ns campus   pod-security.kubernetes.io/enforce=restricted pod-security.kubernetes.io/enforce-version=v1.30   pod-security.kubernetes.io/warn=restricted    pod-security.kubernetes.io/warn-version=v1.30   pod-security.kubernetes.io/audit=restricted   pod-security.kubernetes.io/audit-version=v1.30
kubectl apply -f "$APP/securite/serviceaccounts.yaml" -f "$APP/securite/rbac-equipes.yaml"
helm install campus "$APP/campus-chart" -n campus -f "$APP/campus-chart/values-securise.yaml" \
  --set database.credentials.password="$(cat "$APP/securite/acces/db-password")"
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
kubectl rollout status deploy/campus-backend  -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s

echo "==> NetworkPolicies de campus (refus par défaut, DNS, 3 flux déclarés des deux côtés)"
kubectl apply -f "$APP/securite/netpol-campus.yaml"

# Vérifie frontend et API par un port-forward temporaire (port 18080, refermé ensuite)
verifier_app() {
  local pf code_f code_a i
  kubectl port-forward svc/campus-frontend 18080:8080 -n campus >/dev/null 2>&1 &
  pf=$!
  for i in $(seq 1 12); do
    sleep 5
    code_f=$(curl -s -o /dev/null -w '%{http_code}' http://localhost:18080/ || true)
    code_a=$(curl -s -o /dev/null -w '%{http_code}' http://localhost:18080/api/departments || true)
    [ "$code_f" = 200 ] && [ "$code_a" = 200 ] && break
  done
  kill "$pf" 2>/dev/null || true
  echo "    frontend: $code_f  api: $code_a"
  [ "$code_f" = 200 ] && [ "$code_a" = 200 ]
}

echo "==> Vérification"
kubectl get ns campus --show-labels | tr ',' '
' | grep pod-security
kubectl get networkpolicy -n campus
for d in campus-frontend campus-backend campus-postgres; do
  echo "    $d : uid $(kubectl exec -n campus deploy/$d -- id -u)"
done
if ! verifier_app; then
  echo "    API pas encore prête : redémarrage du backend (PostgreSQL était peut-être en cours d'initialisation)"
  kubectl rollout restart deploy/campus-backend -n campus
  kubectl rollout status deploy/campus-backend -n campus --timeout=300s
  verifier_app || { echo "ERREUR : l'application ne répond pas. Lis : kubectl get pods -n campus" >&2; exit 1; }
fi

echo "==> Accès par l'Ingress Controller (NodePort 30080, hôte campus.local)"
NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')
CODE_I=000
for i in $(seq 1 6); do
  CODE_I=$(curl -s -o /dev/null -m 5 -w '%{http_code}' -H "Host: campus.local" "http://$NODE_IP:30080/" || true)
  [ "$CODE_I" = 200 ] && break
  sleep 5
done
if [ "$CODE_I" = 200 ]; then
  echo "    ingress /: 200 (nœud $NODE_IP)"
else
  echo "    ⚠️  ingress /: $CODE_I : l'Ingress Controller ne répond pas ; campus_pf reste l'accès de secours."
  echo "       Vérifie : kubectl get pods -n traefik ; sinon relance la création du cluster (atelier 00)."
fi

echo
echo "==> Environnement prêt pour l'atelier 08"
echo "    Charge maintenant la fonction campus_pf : source scripts/starter/env.sh"
