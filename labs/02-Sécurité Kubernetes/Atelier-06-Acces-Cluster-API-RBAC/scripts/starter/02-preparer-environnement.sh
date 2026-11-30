#!/usr/bin/env bash
# ==============================================================================
# Atelier 06 — Préparer le point de départ (Linux, macOS)
#   - vérifie Calico ; supprime les restes des ateliers 06 à 08 (release campus,
#     namespaces et rôles du modèle, CSR, contraintes Gatekeeper) ;
#   - copie fraîche de campus-app dans ~/campus-app (ton travail est sauvegardé) ;
#   - templates d'origine du chart conservés dans securite/origine/templates/,
#     templates paramétrables de l'atelier installés dans le chart ;
#   - fichiers de l'atelier (securite/*.yaml, securite/acces/, values-securise.yaml)
#     et mot de passe aléatoire securite/acces/db-password (hors Git) ;
#   - release campus déployée TELLE QUE LIVRÉE (sans surcouche : non durcie).
# Le chiffrement des Secrets au repos (exercice 2) n'est PAS annulé.
# Relançable. Usage (dossier de l'atelier) : bash scripts/starter/02-preparer-environnement.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"
STARTER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ATELIER="$(cd "$STARTER/../.." && pwd)"
LABEL='cree-par in (securite-kubernetes,lab02)'

etape "Accès au cluster"
kubectl get nodes >/dev/null 2>&1 || erreur "kubectl ne joint pas le cluster : lance d'abord 01-installer-prerequis.sh."
verifier_calico

etape "Suppression des restes d'un passage précédent (ateliers 06 à 08)"
pkill -f "port-forward svc/campus-frontend" 2>/dev/null || true
helm uninstall campus -n campus --wait >/dev/null 2>&1 || true
kubectl delete namespace campus demo-evasion --ignore-not-found
kubectl delete namespace -l "$LABEL" --ignore-not-found
kubectl delete clusterrole,clusterrolebinding,csr -l "$LABEL" --ignore-not-found
kubectl delete csr alice --ignore-not-found
if kubectl get crd constrainttemplates.templates.gatekeeper.sh >/dev/null 2>&1; then
  kubectl delete constraints --all 2>/dev/null || true
  kubectl delete constrainttemplate k8scampusimagetag k8scampusresources k8scampusnoprivileged --ignore-not-found
fi

copie_campus
cd "$APP"
etape "Templates d'origine dans securite/origine/templates/, templates paramétrables dans le chart"
mkdir -p securite/origine/templates
for t in backend frontend postgres; do
  cp "campus-chart/templates/$t.yaml" "securite/origine/templates/$t.yaml"
  cp "$ATELIER/manifests/campus-chart/templates/$t.yaml" "campus-chart/templates/$t.yaml"
done
etape "Fichiers de l'atelier"
cp -R "$STARTER/fichiers/." "$APP/"
chmod 700 securite/acces
[ -s securite/acces/db-password ] || head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n' > securite/acces/db-password
chmod 600 securite/acces/db-password
echo "    securite/serviceaccounts.yaml, rbac-equipes.yaml, rbac-ci.yaml, acces/, campus-chart/values-securise.yaml"

etape "Déploiement de campus-app tel que livré (Ingress campus.local compris)"
helm install campus campus-chart -n campus --create-namespace
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
kubectl rollout status deploy/campus-backend  -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s

etape "Vérification de l'application"
if ! verifier_app; then
  echo "    API pas encore prête : redémarrage du backend"
  kubectl rollout restart deploy/campus-backend -n campus
  kubectl rollout status deploy/campus-backend -n campus --timeout=300s
  verifier_app || erreur "l'application ne répond pas. Lis : kubectl get pods -n campus"
fi
etape "Accès par l'Ingress Controller (NodePort 30080, hôte campus.local)"
verifier_ingress

echo
etape "Environnement prêt pour l'atelier 06"
echo "    Charge maintenant les variables du terminal : source scripts/starter/env.sh"
