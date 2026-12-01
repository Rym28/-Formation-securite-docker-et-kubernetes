#!/usr/bin/env bash
# ==============================================================================
# Atelier 13 — Point de départ : campus-app durci et résilient (fin d'atelier 12) — Linux, macOS
#   - nettoie un passage précédent (sondes, ouverture temporaire, nœuds cordonnés,
#     release et namespace campus, contraintes Gatekeeper) ;
#   - copie fraîche de campus-app dans ~/campus-app (ton travail est sauvegardé) :
#     chart durci de fin d'atelier 12, ServiceAccounts, NetworkPolicies, securite/module5 ;
#   - recrée le namespace campus (PSA, quota, LimitRange, ServiceAccounts), déploie la
#     release campus (values-securise + values-resilience), les 6 NetworkPolicies et
#     l'application web de autre-equipe, puis vérifie le tout.
# Relançable (≈ 3 à 5 min). Usage (dossier de l'atelier) : bash scripts/starter/02-preparer-environnement.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"
FICHIERS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/fichiers"

etape "Accès au cluster"
kubectl get nodes >/dev/null 2>&1 || erreur "kubectl ne joint pas le cluster : lance d'abord 01-installer-prerequis.sh."
verifier_calico
liberer_ressources

etape "Restes d'un passage précédent"
for p in "$HOME"/campus-app/securite/module5/dispo-*.pid; do [ -f "$p" ] || continue; kill "$(cat "$p")" 2>/dev/null || true; rm -f "$p"; done
pkill -f "port-forward svc/campus-frontend" 2>/dev/null || true
kubectl delete pod sonde -n autre-equipe --ignore-not-found >/dev/null 2>&1 || true
for n in $(kubectl get nodes -o name); do kubectl uncordon "$n" >/dev/null; done
if kubectl get crd constrainttemplates.templates.gatekeeper.sh >/dev/null 2>&1; then kubectl delete constraints --all >/dev/null 2>&1 || true; fi
helm uninstall campus -n campus >/dev/null 2>&1 || true
kubectl delete namespace campus --ignore-not-found --wait=true --timeout=300s

copie_campus
cd "$APP"
etape "Fichiers de fin d'atelier 12 et de l'atelier 13"
cp -R "$FICHIERS/campus-chart/." campus-chart/
cp -R "$FICHIERS/securite/." securite/
mkdir -p securite/module5 securite/acces && chmod 700 securite/acces
cp -R "$FICHIERS/module5/." securite/module5/
if [ -n "$SAUVEGARDE" ] && [ -f "$SAUVEGARDE/securite/RISQUES.md" ]; then cp "$SAUVEGARDE/securite/RISQUES.md" securite/RISQUES.md; fi
head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n' > securite/acces/db-password
chmod 600 securite/acces/db-password

etape "Namespace campus et ses garde-fous (PSA, quota, LimitRange, ServiceAccounts)"
kubectl create namespace campus
kubectl label namespace campus --overwrite pod-security.kubernetes.io/enforce=baseline pod-security.kubernetes.io/enforce-version=v1.30 pod-security.kubernetes.io/warn=restricted pod-security.kubernetes.io/audit=restricted
kubectl apply -f securite/module5/namespace-campus.yaml
kubectl patch serviceaccount default -n campus --patch-file securite/module5/sa-default-sans-jeton.yaml
kubectl apply -f securite/serviceaccounts.yaml

etape "Release campus durcie (values-securise.yaml + values-resilience.yaml)"
helm install campus campus-chart -n campus -f campus-chart/values-securise.yaml -f campus-chart/values-resilience.yaml \
  --set database.credentials.password="$(cat securite/acces/db-password)" || erreur "helm install a échoué."
kubectl rollout status deployment/campus-postgres -n campus --timeout=180s
kubectl rollout status deployment/campus-backend -n campus --timeout=300s
kubectl rollout status deployment/campus-frontend -n campus --timeout=180s

etape "Cloisonnement réseau (6 NetworkPolicies)"
kubectl apply -f securite/netpol-campus.yaml

etape "Application de l'autre équipe (namespace autre-equipe)"
kubectl create namespace autre-equipe --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl create deployment web -n autre-equipe --image=nginxinc/nginx-unprivileged:1.27-alpine --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl expose deployment web -n autre-equipe --port 8080 --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl rollout status deployment/web -n autre-equipe --timeout=120s

etape "Vérification"
backend=$(kubectl get deploy campus-backend -n campus -o jsonpath='{.status.readyReplicas}')
frontend=$(kubectl get deploy campus-frontend -n campus -o jsonpath='{.status.readyReplicas}')
pdb=$(kubectl get pdb -n campus --no-headers | wc -l | tr -d ' ')
netpol=$(kubectl get networkpolicy -n campus --no-headers | wc -l | tr -d ' ')
cordonnes=$(kubectl get nodes --no-headers | grep -c SchedulingDisabled || true)
echo "    backend prêts : $backend/3 ; frontend prêts : $frontend/3 ; PDB : $pdb ; NetworkPolicies : $netpol ; nœuds cordonnés : $cordonnes"
[ "$backend" = 3 ] && [ "$frontend" = 3 ] || erreur "tous les réplicas ne sont pas prêts (kubectl get pods -n campus)."
[ "$pdb" = 2 ] && [ "$netpol" = 6 ] || erreur "PDB ou NetworkPolicies incomplets."
verifier_app || echo "    ⚠️  l'API ne répond pas encore 200 : attends 30 s, puis lance campus_pf." >&2
verifier_ingress

echo
etape "Environnement prêt pour l'atelier 13"
echo "    Charge maintenant les variables et les outils du terminal : source scripts/starter/env.sh"
