#!/usr/bin/env bash
# ==============================================================================
# Atelier 12 — Préparer le point de départ (Linux, macOS)
#   - supprime les restes d'un passage précédent (release campus, namespaces campus,
#     autre-equipe et audit, contraintes Gatekeeper) et remet les nœuds en service ;
#   - copie fraîche de campus-app dans ~/campus-app (ton travail est sauvegardé,
#     ton securite/RISQUES.md est repris), avec les templates paramétrables du Module 3,
#     values-securise.yaml, les ServiceAccounts et NetworkPolicies, et securite/module5 ;
#   - mot de passe aléatoire securite/acces/db-password (hors Git).
# campus-app n'est PAS déployée : c'est l'objet de l'exercice 1.
# Relançable. Usage (dossier de l'atelier) : bash scripts/starter/02-preparer-environnement.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"
FICHIERS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/fichiers"

etape "Accès au cluster"
kubectl get nodes >/dev/null 2>&1 || erreur "kubectl ne joint pas le cluster : lance d'abord 01-installer-prerequis.sh."
verifier_calico
liberer_ressources

etape "Restes d'un passage précédent"
pkill -f "port-forward svc/campus-frontend" 2>/dev/null || true
helm uninstall campus -n campus >/dev/null 2>&1 || true
kubectl delete namespace campus autre-equipe audit --ignore-not-found --wait=true --timeout=300s
for n in $(kubectl get nodes -o name); do kubectl uncordon "$n" >/dev/null; done
if kubectl get crd constrainttemplates.templates.gatekeeper.sh >/dev/null 2>&1; then kubectl delete constraints --all >/dev/null 2>&1 || true; fi

copie_campus
cd "$APP"
etape "Fichiers du Module 3 et de l'atelier 12"
cp -R "$FICHIERS/campus-chart/." campus-chart/
cp -R "$FICHIERS/securite/." securite/
mkdir -p securite/module5 securite/acces && chmod 700 securite/acces
cp -R "$FICHIERS/module5/." securite/module5/
if [ -n "$SAUVEGARDE" ] && [ -f "$SAUVEGARDE/securite/RISQUES.md" ]; then
  cp "$SAUVEGARDE/securite/RISQUES.md" securite/RISQUES.md
  echo "    ton RISQUES.md (atelier 01) est repris de la sauvegarde"
fi
[ -s securite/acces/db-password ] || head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n' > securite/acces/db-password
chmod 600 securite/acces/db-password

etape "Vérification"
! kubectl get nodes --no-headers | grep -q SchedulingDisabled || erreur "un nœud est encore cordonné"
[ -z "$(helm list -n campus -q 2>/dev/null)" ] || erreur "une release subsiste dans le namespace campus"
ls securite/module5

echo
etape "Environnement prêt pour l'atelier 12"
echo "    Charge maintenant les variables du terminal : source scripts/starter/env.sh"
