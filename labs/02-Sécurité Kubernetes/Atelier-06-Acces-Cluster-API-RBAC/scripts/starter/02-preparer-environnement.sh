#!/usr/bin/env bash
# ==============================================================================
# Atelier 06 — Point de départ : campus-app déployé TEL QUE LIVRÉ (non durci)
# ------------------------------------------------------------------------------
# Recrée à partir de zéro, sans supposer qu'un autre atelier a été fait :
#   1. vérifie le cluster et Calico (CNI qui applique les NetworkPolicies) ;
#   2. supprime les restes des ateliers 06 à 08 (release campus, namespaces,
#      rôles, CSR, contraintes Gatekeeper) ;
#   3. remet dans ~/campus-app le chart d'ORIGINE (sauvegarde ton travail avant) ;
#   4. déploie la release Helm campus dans le namespace campus (avec son Ingress) ;
#   5. vérifie l'application et l'accès SSH à k8s-control.
# Le chiffrement des Secrets au repos (exercice 2) n'est PAS annulé : il est sans
# effet sur les autres ateliers, et l'exercice détecte qu'il est déjà en place.
# Relançable.
# Usage : bash scripts/starter/02-preparer-environnement.sh
# ==============================================================================
set -euo pipefail

STARTER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORMATION="$(cd "$STARTER/../../../../.." && pwd)"
SOURCE_APP="$FORMATION/campus-app"
APP="$HOME/campus-app"
LABEL_ATELIERS='cree-par in (securite-kubernetes,lab02)'   # lab02 : ancien libellé, nettoyé aussi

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
  echo "ERREUR : aucun pod calico-node en Running. Le cluster n'est pas celui de l'atelier 00" >&2
  echo "         (ou Calico est en panne). N'installe pas un second CNI : préviens le formateur." >&2
  exit 1
fi

echo "==> Suppression des restes d'un passage précédent (ateliers 06 à 08)"
pkill -f "port-forward svc/campus-frontend" 2>/dev/null || true
helm uninstall campus -n campus --wait 2>/dev/null || true
kubectl delete namespace campus demo-evasion --ignore-not-found
kubectl delete namespace -l "$LABEL_ATELIERS" --ignore-not-found
kubectl delete clusterrole,clusterrolebinding,csr -l "$LABEL_ATELIERS" --ignore-not-found
kubectl delete csr alice --ignore-not-found
if kubectl get crd constrainttemplates.templates.gatekeeper.sh >/dev/null 2>&1; then
  kubectl delete constraints --all 2>/dev/null || true
  kubectl delete constrainttemplate k8scampusimagetag k8scampusresources k8scampusnoprivileged --ignore-not-found
fi
rm -f /tmp/campus-token /tmp/campus-ca.crt

echo "==> Copie de travail ~/campus-app avec le chart d'origine"
if [ ! -d "$APP" ]; then
  cp -r "$SOURCE_APP" "$APP"
  echo "    copie créée depuis $SOURCE_APP"
elif diff -rq "$SOURCE_APP/campus-chart" "$APP/campus-chart" >/dev/null 2>&1; then
  echo "    chart déjà identique à l'original : rien à remplacer"
else
  SAUVEGARDE="$HOME/campus-app.sauvegarde-$(date +%Y%m%d-%H%M%S)"
  cp -a "$APP" "$SAUVEGARDE"
  echo "    ⚠️  ton travail existant est sauvegardé dans $SAUVEGARDE"
  rm -rf "$APP/campus-chart"
  cp -r "$SOURCE_APP/campus-chart" "$APP/"
  echo "    chart d'origine remis en place"
fi
mkdir -p "$APP/securite/acces"
chmod 700 "$APP/securite/acces"

echo "==> Déploiement de campus-app tel que livré (Ingress campus.local compris)"
helm install campus "$APP/campus-chart" -n campus --create-namespace
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
kubectl rollout status deploy/campus-backend  -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s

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

echo "==> Vérification de l'application"
if ! verifier_app; then
  # Le backend a pu démarrer avant que PostgreSQL soit prêt : on le relance une fois
  echo "    API pas encore prête : redémarrage du backend"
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

echo "==> Accès SSH à k8s-control (exercices 1 et 2)"
APISERVER=$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')
CTRL_IP=$(echo "$APISERVER" | sed -E 's#https://([^:/]+).*#\1#')
CLE_SSH=$(find "$FORMATION" "$HOME" -maxdepth 6 -name labsuser.pem 2>/dev/null | sed -n 1p)
if [ -z "$CLE_SSH" ]; then
  echo "    ⚠️  clé labsuser.pem introuvable sous $FORMATION ni sous $HOME :"
  echo "       les exercices 1 et 2 (commandes « Sur k8s-control ») en ont besoin. Préviens le formateur."
else
  chmod 400 "$CLE_SSH" 2>/dev/null || true
  if NOM=$(ssh -i "$CLE_SSH" -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new \
          ubuntu@"$CTRL_IP" hostname 2>/dev/null); then
    echo "    SSH OK vers $NOM ($CTRL_IP)"
  else
    echo "    ⚠️  SSH vers ubuntu@$CTRL_IP impossible avec $CLE_SSH (port 22 filtré ?)."
    echo "       Le reste de l'atelier fonctionne ; préviens le formateur pour les exercices 1 et 2."
  fi
fi

echo
echo "==> Environnement prêt pour l'atelier 06"
echo "    Charge maintenant les variables du terminal : source scripts/starter/env.sh"
