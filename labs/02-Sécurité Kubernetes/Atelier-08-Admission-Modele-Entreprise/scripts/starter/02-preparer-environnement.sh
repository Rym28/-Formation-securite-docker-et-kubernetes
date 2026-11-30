#!/usr/bin/env bash
# ==============================================================================
# Atelier 08 — Préparer le point de départ (Linux, macOS)
# Recrée l'état de fin de l'atelier 07, sans supposer qu'il a été fait :
#   - vérifie Calico ; supprime les restes d'un passage précédent (contraintes
#     Gatekeeper, namespaces et rôles du modèle, doublures, pods de l'auto-évaluation) ;
#   - copie fraîche de campus-app dans ~/campus-app (ton travail est sauvegardé,
#     et ton MODELE-RBAC-NETPOL.md est repris), avec les fichiers de l'atelier ;
#   - namespace campus en Pod Security restricted (enforce, warn, audit, v1.30),
#     identités, rôles, release campus durcie, 6 NetworkPolicies.
# Gatekeeper n'est PAS installé : c'est l'objet de l'exercice 1.
# Relançable. Usage (dossier de l'atelier) : bash scripts/starter/02-preparer-environnement.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"
STARTER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LABEL='cree-par in (securite-kubernetes,lab02)'

etape "Accès au cluster"
kubectl get nodes >/dev/null 2>&1 || erreur "kubectl ne joint pas le cluster : lance d'abord 01-installer-prerequis.sh."
verifier_calico

etape "Namespace campus vierge et restes d'un passage précédent supprimés"
pkill -f "port-forward svc/campus-frontend" 2>/dev/null || true
helm uninstall campus -n campus --wait >/dev/null 2>&1 || true
kubectl delete namespace campus demo-evasion --ignore-not-found
kubectl delete namespace -l "$LABEL" --ignore-not-found
kubectl delete clusterrole,clusterrolebinding -l "$LABEL" --ignore-not-found
kubectl delete pod -A -l verif-modele=sonde --ignore-not-found >/dev/null 2>&1 || true
kubectl delete namespace -l verif-modele=temporaire --ignore-not-found
if kubectl get crd constrainttemplates.templates.gatekeeper.sh >/dev/null 2>&1; then
  echo "    retrait des contraintes Gatekeeper d'un passage précédent (Gatekeeper reste installé)"
  kubectl delete constraints --all 2>/dev/null || true
  kubectl delete constrainttemplate k8scampusimagetag k8scampusresources k8scampusnoprivileged --ignore-not-found
fi

copie_campus
cd "$APP"
etape "Fichiers de fin d'atelier 07 et fichiers de l'atelier 08"
cp -R "$STARTER/fichiers/." "$APP/"
if [ -n "$SAUVEGARDE" ] && [ -f "$SAUVEGARDE/securite/MODELE-RBAC-NETPOL.md" ]; then
  cp "$SAUVEGARDE/securite/MODELE-RBAC-NETPOL.md" securite/MODELE-RBAC-NETPOL.md
  echo "    ton MODELE-RBAC-NETPOL.md est repris de la sauvegarde"
fi
mkdir -p securite/acces securite/modele && chmod 700 securite/acces
[ -s securite/acces/db-password ] || head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n' > securite/acces/db-password
chmod 600 securite/acces/db-password

etape "Namespace campus en Pod Security restricted, identités, rôles et release durcie"
kubectl create namespace campus
kubectl label --overwrite ns campus pod-security.kubernetes.io/enforce=restricted pod-security.kubernetes.io/enforce-version=v1.30 pod-security.kubernetes.io/warn=restricted pod-security.kubernetes.io/warn-version=v1.30 pod-security.kubernetes.io/audit=restricted pod-security.kubernetes.io/audit-version=v1.30
kubectl apply -f securite/serviceaccounts.yaml -f securite/rbac-equipes.yaml
helm install campus campus-chart -n campus -f campus-chart/values-securise.yaml --set-file database.credentials.password=securite/acces/db-password
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
kubectl rollout status deploy/campus-backend  -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s
etape "NetworkPolicies de campus (refus par défaut, DNS, 3 flux)"
kubectl apply -f securite/netpol-campus.yaml

etape "Vérification de l'application"
if ! verifier_app; then
  echo "    API pas encore prête : redémarrage du backend"
  kubectl rollout restart deploy/campus-backend -n campus
  kubectl rollout status deploy/campus-backend -n campus --timeout=300s
  verifier_app || erreur "l'application ne répond pas. Lis : kubectl get pods -n campus"
fi
kubectl get networkpolicy -n campus
etape "Accès par l'Ingress Controller (NodePort 30080, hôte campus.local)"
verifier_ingress

echo
etape "Environnement prêt pour l'atelier 08"
echo "    Charge maintenant les variables du terminal : source scripts/starter/env.sh"
