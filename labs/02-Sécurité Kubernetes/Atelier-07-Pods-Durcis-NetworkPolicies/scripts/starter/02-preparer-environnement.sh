#!/usr/bin/env bash
# ==============================================================================
# Atelier 07 — Préparer le point de départ (Linux, macOS)
# Recrée l'état de fin de l'atelier 06, sans supposer qu'il a été fait :
#   - vérifie Calico ; repart d'un namespace campus vierge (sans labels Pod Security
#     ni NetworkPolicy ; contraintes Gatekeeper retirées) ;
#   - copie fraîche de campus-app dans ~/campus-app (ton travail est sauvegardé),
#     avec les templates paramétrables, la surcouche values-securise.yaml (identités),
#     les ServiceAccounts, les rôles d'équipe et les fichiers de l'atelier 07 ;
#   - mot de passe aléatoire securite/acces/db-password (hors Git) ;
#   - release campus déployée avec la surcouche.
# Relançable. Usage (dossier de l'atelier) : bash scripts/starter/02-preparer-environnement.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"
STARTER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

etape "Accès au cluster"
kubectl get nodes >/dev/null 2>&1 || erreur "kubectl ne joint pas le cluster : lance d'abord 01-installer-prerequis.sh."
verifier_calico

etape "Namespace campus vierge (restes d'un passage précédent supprimés)"
pkill -f "port-forward svc/campus-frontend" 2>/dev/null || true
helm uninstall campus -n campus --wait >/dev/null 2>&1 || true
kubectl delete namespace campus demo-evasion --ignore-not-found
if kubectl get crd constrainttemplates.templates.gatekeeper.sh >/dev/null 2>&1; then
  kubectl delete constraints --all 2>/dev/null || true
  kubectl delete constrainttemplate k8scampusimagetag k8scampusresources k8scampusnoprivileged --ignore-not-found
fi
kubectl create namespace campus

copie_campus
cd "$APP"
etape "Fichiers de fin d'atelier 06 et fichiers de l'atelier 07"
cp -R "$STARTER/fichiers/." "$APP/"
mkdir -p securite/acces && chmod 700 securite/acces
[ -s securite/acces/db-password ] || head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n' > securite/acces/db-password
chmod 600 securite/acces/db-password

etape "Identités dédiées, rôles d'équipe et release campus (surcouche : identités)"
kubectl apply -f securite/serviceaccounts.yaml -f securite/rbac-equipes.yaml
helm install campus campus-chart -n campus -f campus-chart/values-securise.yaml --set-file database.credentials.password=securite/acces/db-password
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
kubectl get pods -n campus -o custom-columns=POD:.metadata.name,STATUT:.status.phase,SA:.spec.serviceAccountName
etape "Accès par l'Ingress Controller (NodePort 30080, hôte campus.local)"
verifier_ingress

echo
etape "Environnement prêt pour l'atelier 07"
echo "    Charge maintenant les variables du terminal : source scripts/starter/env.sh"
