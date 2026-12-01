#!/usr/bin/env bash
# ==============================================================================
# Atelier fil rouge du Module 5 — Point de départ : fin de l'atelier 14 (exercices 1 et 2) — Linux, macOS
#   - nettoie un passage précédent (sondes, nœuds cordonnés, namespaces campus, campus-legacy
#     et audit, conteneur campus-pg-audit, contraintes Gatekeeper) ;
#   - copie fraîche de campus-app dans ~/campus-app (ton travail est sauvegardé) ;
#     tes RISQUES.md, PRIORISATION-CVE.md, PLAN-DURCISSEMENT.md, securite/module5/legacy/ et tes
#     rapports d'audit sont repris de la sauvegarde (sinon : liste de risques minimale, fiche vierge,
#     gabarit du plan) ;
#   - values-digests.yaml régénéré à partir des digests du registre ;
#   - namespace campus recréé et release campus épinglée, 6 NetworkPolicies, autre-equipe ;
#   - contexte existant campus-legacy : chart d'ORIGINE tel que livré + RoleBinding hérité,
#     indicateurs de départ dans securite/module5/legacy-avant.txt ;
#   - compteurs de CVE des images exécutées (securite/module5/cve-avant.txt) ;
#   - CronJob kube-bench (namespace audit) et premier rapport securite/module5/kube-bench-avant.txt.
# Relançable (8 à 12 min). Usage (dossier de l'atelier) : bash scripts/starter/02-preparer-environnement.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"
STARTER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FICHIERS="$STARTER/fichiers"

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
docker rm -f campus-pg-audit >/dev/null 2>&1 || true
helm uninstall campus -n campus >/dev/null 2>&1 || true
helm uninstall campus-legacy -n campus-legacy >/dev/null 2>&1 || true
kubectl delete namespace campus campus-legacy audit --ignore-not-found --wait=true --timeout=300s

etape "Digests des trois images (épinglage de fin d'atelier 13)"
D_BACKEND=$(digest regaieg/campus:backend-1.0.0)
D_FRONTEND=$(digest regaieg/campus:frontend-1.0.0)
D_POSTGRES=$(digest postgres:16-alpine)

copie_campus
cd "$APP"
etape "Fichiers de fin d'atelier 14 et gabarits du livrable"
cp -R "$FICHIERS/campus-chart/." campus-chart/
cp -R "$FICHIERS/securite/." securite/
mkdir -p securite/module5 securite/acces .github/workflows && chmod 700 securite/acces
cp -R "$FICHIERS/module5/." securite/module5/
cp "$FICHIERS/modeles/PLAN-DURCISSEMENT-gabarit.md" securite/module5/
cp "$FICHIERS/github/audit-images-hebdo.yml" .github/workflows/
cat > campus-chart/values-digests.yaml << EOF
# Épinglage par digest — atelier 13 (s'ajoute à values-securise.yaml et values-resilience.yaml)
database:
  image:
    tag: "16-alpine@${D_POSTGRES}"
backend:
  image:
    tag: "backend-1.0.0@${D_BACKEND}"
frontend:
  image:
    tag: "frontend-1.0.0@${D_FRONTEND}"
EOF
# Tes livrables des ateliers précédents, repris de la sauvegarde ; sinon les modèles du starter
for paire in "securite/RISQUES.md:modeles/RISQUES-minimal.md" \
             "securite/module5/PRIORISATION-CVE.md:module5/PRIORISATION-CVE.md" \
             "securite/PLAN-DURCISSEMENT.md:modeles/PLAN-DURCISSEMENT-gabarit.md"; do
  l="${paire%%:*}"; m="${paire#*:}"
  if [ -n "$SAUVEGARDE" ] && [ -f "$SAUVEGARDE/$l" ]; then cp "$SAUVEGARDE/$l" "$l"; echo "    $l : le tien est repris"
  else cp "$FICHIERS/$m" "$l"; echo "    $l : modèle du starter installé"; fi
done
# Tes traces de phase 1 et tes rapports d'audit de l'atelier 14, repris de la sauvegarde
if [ -n "$SAUVEGARDE" ] && [ -d "$SAUVEGARDE/securite/module5/legacy" ]; then
  cp -R "$SAUVEGARDE/securite/module5/legacy" securite/module5/
  echo "    securite/module5/legacy/ : le tien est repris"
fi
if [ -n "$SAUVEGARDE" ]; then
  for f in "$SAUVEGARDE"/securite/module5/kube-bench-*.txt "$SAUVEGARDE"/securite/module5/docker-bench-*.log; do
    [ -f "$f" ] || continue
    cp "$f" securite/module5/
    echo "    securite/module5/$(basename "$f") : le tien est repris"
  done
fi
head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n' > securite/acces/db-password
chmod 600 securite/acces/db-password

etape "Namespace campus et ses garde-fous (PSA, quota, LimitRange, ServiceAccounts)"
kubectl create namespace campus
kubectl label namespace campus --overwrite pod-security.kubernetes.io/enforce=baseline pod-security.kubernetes.io/enforce-version=v1.30 pod-security.kubernetes.io/warn=restricted pod-security.kubernetes.io/audit=restricted
kubectl apply -f securite/module5/namespace-campus.yaml
kubectl patch serviceaccount default -n campus --patch-file securite/module5/sa-default-sans-jeton.yaml
kubectl apply -f securite/serviceaccounts.yaml

etape "Release campus durcie et épinglée (3 surcouches)"
helm install campus campus-chart -n campus -f campus-chart/values-securise.yaml -f campus-chart/values-resilience.yaml \
  -f campus-chart/values-digests.yaml --set database.credentials.password="$(cat securite/acces/db-password)" || erreur "helm install a échoué."
kubectl rollout status deployment/campus-postgres -n campus --timeout=180s
kubectl rollout status deployment/campus-backend -n campus --timeout=300s
kubectl rollout status deployment/campus-frontend -n campus --timeout=180s
kubectl apply -f securite/netpol-campus.yaml

etape "Application de l'autre équipe (namespace autre-equipe)"
kubectl create namespace autre-equipe --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl create deployment web -n autre-equipe --image=nginxinc/nginx-unprivileged:1.27-alpine --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl expose deployment web -n autre-equipe --port 8080 --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl rollout status deployment/web -n autre-equipe --timeout=120s

etape "Contexte existant à durcir : namespace campus-legacy (chart d'origine, tel que livré)"
# VOLONTAIREMENT NON SÉCURISÉ — contexte hérité : root, token monté, ServiceAccount default,
# images par tag, mot de passe par défaut, aucune NetworkPolicy, ni PSA ni quota, droit d'édition hérité.
kubectl create namespace campus-legacy
helm install campus-legacy "$SOURCE_APP/campus-chart" -n campus-legacy --set ingress.enabled=false --set backend.replicaCount=1 --set frontend.replicaCount=1
kubectl apply -f "$FICHIERS/legacy/rolebinding-prestataire.yaml"
kubectl rollout status deployment/campus-postgres -n campus-legacy --timeout=180s
kubectl rollout status deployment/campus-backend -n campus-legacy --timeout=300s
kubectl rollout status deployment/campus-frontend -n campus-legacy --timeout=180s
bash "$STARTER/../verifier-plan.sh" --indicateurs > securite/module5/legacy-avant.txt || true
sed 's/^/    /' securite/module5/legacy-avant.txt

etape "Compteurs de CVE des images exécutées (2 à 4 min au premier lancement de Trivy)"
set +u; source "$FORMATION/labs/_commun/module5.sh" >/dev/null; set -u
scanner_images

etape "CronJob kube-bench et premier benchmark CIS (atelier 14, exercice 1)"
kubectl apply -f securite/module5/kube-bench-cronjob.yaml
kube_bench avant
grep -q 'checks FAIL' securite/module5/kube-bench-avant.txt || erreur "rapport kube-bench absent (kubectl get pods -n audit)."

etape "Vérification"
epingles=$(kubectl get pods -n campus -o jsonpath='{range .items[*]}{.spec.containers[*].image}{"\n"}{end}' | sort -u | grep -c '@sha256:' || true)
netpol=$(kubectl get networkpolicy -n campus --no-headers | wc -l | tr -d ' ')
legacy=$(kubectl get deployment -n campus-legacy --no-headers | awk '$2 == "1/1"' | wc -l | tr -d ' ')
echo "    images épinglées par digest : $epingles/3 ; NetworkPolicies : $netpol ; campus-legacy : $legacy/3 Deployments disponibles"
[ "$epingles" = 3 ] || erreur "les trois images ne sont pas épinglées par digest."
[ "$netpol" = 6 ] || erreur "NetworkPolicies incomplètes."
[ "$legacy" = 3 ] || erreur "le contexte existant campus-legacy n'est pas entièrement disponible."
grep -q '^pods_root=' securite/module5/legacy-avant.txt || erreur "indicateurs de départ absents (securite/module5/legacy-avant.txt)."
if kubectl get pod -n kube-system -l component=kube-scheduler -o jsonpath='{.items[0].spec.containers[0].command}' | grep -q 'profiling=false'; then
  echo "    INFO : --profiling=false est déjà posé (passage précédent) : 1.3.2 et 1.4.1 seront déjà PASS."
fi

echo
etape "Environnement prêt pour l'atelier fil rouge du Module 5"
echo "    Charge maintenant les variables et les outils du terminal : source scripts/starter/env.sh"
