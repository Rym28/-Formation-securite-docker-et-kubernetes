#!/usr/bin/env bash
# ==============================================================================
# Atelier fil rouge du Module 3 — Préparer le point de départ (Linux, macOS)
# Recrée l'état de fin des exercices 1 et 2 de l'atelier 08, sans supposer qu'il a été fait :
#   - vérifie Calico ; supprime les restes d'un passage précédent (contraintes
#     Gatekeeper, namespaces et rôles du modèle, doublures, pods de l'auto-évaluation) ;
#   - copie fraîche de campus-app dans ~/campus-app (ton travail est sauvegardé,
#     et ton MODELE-RBAC-NETPOL.md et ton dossier securite/modele sont repris) ;
#   - namespace campus en Pod Security restricted (enforce, warn, audit, v1.30),
#     identités, rôles, release campus durcie, 6 NetworkPolicies ;
#   - Gatekeeper 3.17.1 et les règles « pas de latest » et « requests/limits
#     obligatoires », activées sur campus seulement (les étendre fait partie du cahier des charges).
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
etape "Fichiers de fin d'atelier 08 (exercices 1 et 2) et gabarit du livrable"
cp -R "$STARTER/fichiers/." "$APP/"
if [ -n "$SAUVEGARDE" ] && [ -f "$SAUVEGARDE/securite/MODELE-RBAC-NETPOL.md" ]; then
  cp "$SAUVEGARDE/securite/MODELE-RBAC-NETPOL.md" securite/MODELE-RBAC-NETPOL.md
  echo "    ton MODELE-RBAC-NETPOL.md est repris de la sauvegarde"
fi
mkdir -p securite/acces securite/modele && chmod 700 securite/acces
if [ -n "$SAUVEGARDE" ] && ls "$SAUVEGARDE"/securite/modele/*.yaml >/dev/null 2>&1; then
  cp "$SAUVEGARDE"/securite/modele/*.yaml securite/modele/
  echo "    tes manifests securite/modele/ sont repris de la sauvegarde (non appliqués)"
fi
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

etape "Gatekeeper 3.17.1 (atelier 08, exercice 1)"
helm repo add gatekeeper https://open-policy-agent.github.io/gatekeeper/charts >/dev/null 2>&1 || true
helm repo update gatekeeper >/dev/null
helm upgrade --install gatekeeper gatekeeper/gatekeeper --version 3.17.1 -n gatekeeper-system --create-namespace --set replicas=1 \
  || erreur "échec de l'installation de Gatekeeper"
kubectl -n gatekeeper-system rollout status deploy/gatekeeper-controller-manager --timeout=180s
etape "Règles « pas de latest » et « requests/limits obligatoires » sur campus (atelier 08, exercices 1 et 2)"
kubectl apply -f securite/gatekeeper-image-tag.yaml -f securite/gatekeeper-resources.yaml
# Gatekeeper crée le type de chaque contrainte après avoir lu sa template : on attend les deux CRD
for k in k8scampusimagetag k8scampusresources; do
  pret=non
  for _ in $(seq 30); do kubectl get crd "$k.constraints.gatekeeper.sh" >/dev/null 2>&1 && { pret=oui; break; }; sleep 3; done
  [ "$pret" = oui ] || erreur "le type $k n'a pas été créé par Gatekeeper. Lis : kubectl get constrainttemplate"
done
# Le webhook peut refuser une contrainte toute neuve quelques secondes : on réessaie
pret=non
for _ in $(seq 10); do
  kubectl apply -f securite/contrainte-image-tag.yaml -f securite/contrainte-resources.yaml >/dev/null 2>&1 && { pret=oui; break; }
  sleep 5
done
[ "$pret" = oui ] || erreur "les contraintes campus-image-tag et campus-resources sont refusées. Lis : kubectl get constrainttemplate"
kubectl get constraints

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
etape "Environnement prêt pour l'atelier fil rouge du Module 3"
echo "    Charge maintenant les variables du terminal : source scripts/starter/env.sh"
