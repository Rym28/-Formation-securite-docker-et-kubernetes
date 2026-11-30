# ==============================================================================
# Atelier fil rouge du Module 5 — Point de départ : fin de l'atelier 14 (exercices 1 et 2) — Windows PowerShell
#   - nettoie un passage précédent (sondes, nœuds cordonnés, namespaces campus, campus-legacy
#     et audit, conteneur campus-pg-audit, contraintes Gatekeeper) ;
#   - copie fraîche de campus-app dans $HOME\campus-app (ton travail est sauvegardé) ;
#     tes RISQUES.md, PRIORISATION-CVE.md, PLAN-DURCISSEMENT.md, securite\module5\legacy\ et tes
#     rapports d'audit sont repris de la sauvegarde (sinon : liste de risques minimale, fiche vierge,
#     gabarit du plan) ;
#   - values-digests.yaml régénéré à partir des digests du registre ;
#   - namespace campus recréé et release campus épinglée, 6 NetworkPolicies, autre-equipe ;
#   - contexte existant campus-legacy : chart d'ORIGINE tel que livré + RoleBinding hérité,
#     indicateurs de départ dans securite\module5\legacy-avant.txt ;
#   - compteurs de CVE des images exécutées (securite\module5\cve-avant.txt) ;
#   - CronJob kube-bench (namespace audit) et premier rapport securite\module5\kube-bench-avant.txt.
# Relançable (8 à 12 min). Usage (dossier de l'atelier) : .\scripts\starter\02-preparer-environnement.ps1
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')
$Fichiers = Join-Path $PSScriptRoot 'fichiers'

Write-Etape 'Accès au cluster'
kubectl get nodes *> $null
if ($LASTEXITCODE -ne 0) { Stop-Erreur "kubectl ne joint pas le cluster : lance d'abord 01-installer-prerequis.ps1." }
Test-Calico
Clear-RestesModules

Write-Etape "Restes d'un passage précédent"
Get-Job | Where-Object Name -like 'sonde-*' | Remove-Job -Force
Get-Job -Name campus-pf -ErrorAction SilentlyContinue | Remove-Job -Force
kubectl delete pod sonde -n autre-equipe --ignore-not-found *> $null
kubectl get nodes -o name | ForEach-Object { kubectl uncordon $_ | Out-Null }
kubectl get crd constrainttemplates.templates.gatekeeper.sh *> $null
if ($LASTEXITCODE -eq 0) { kubectl delete constraints --all *> $null }
docker rm -f campus-pg-audit *> $null
helm uninstall campus -n campus *> $null
helm uninstall campus-legacy -n campus-legacy *> $null
kubectl delete namespace campus campus-legacy audit --ignore-not-found --wait=true --timeout=300s

Write-Etape 'Digests des trois images (épinglage de fin d''atelier 13)'
$dBackend = Get-Digest regaieg/campus:backend-1.0.0
$dFrontend = Get-Digest regaieg/campus:frontend-1.0.0
$dPostgres = Get-Digest postgres:16-alpine

$sauvegarde = New-CopieCampus
Set-Location $App
Write-Etape "Fichiers de fin d'atelier 14 et gabarits du livrable"
Copy-Contenu (Join-Path $Fichiers 'campus-chart') campus-chart
Copy-Contenu (Join-Path $Fichiers 'securite') securite
New-Item -ItemType Directory -Force -Path securite\module5, securite\acces, .github\workflows | Out-Null
Copy-Contenu (Join-Path $Fichiers 'module5') securite\module5
Copy-Item (Join-Path $Fichiers 'modeles\PLAN-DURCISSEMENT-gabarit.md') securite\module5\ -Force
Copy-Item (Join-Path $Fichiers 'github\audit-images-hebdo.yml') .github\workflows\ -Force
Write-Texte campus-chart\values-digests.yaml @"
# Épinglage par digest — atelier 13 (s'ajoute à values-securise.yaml et values-resilience.yaml)
database:
  image:
    tag: "16-alpine@$dPostgres"
backend:
  image:
    tag: "backend-1.0.0@$dBackend"
frontend:
  image:
    tag: "frontend-1.0.0@$dFrontend"

"@
# Tes livrables des ateliers précédents, repris de la sauvegarde ; sinon les modèles du starter
$livrables = @{
  'securite\RISQUES.md'                    = 'modeles\RISQUES-minimal.md'
  'securite\module5\PRIORISATION-CVE.md'   = 'module5\PRIORISATION-CVE.md'
  'securite\PLAN-DURCISSEMENT.md'          = 'modeles\PLAN-DURCISSEMENT-gabarit.md'
}
foreach ($l in $livrables.Keys) {
  if ($sauvegarde -and (Test-Path "$sauvegarde\$l")) { Copy-Item "$sauvegarde\$l" $l -Force; Write-Host "    $l : le tien est repris" }
  else { Copy-Item (Join-Path $Fichiers $livrables[$l]) $l -Force; Write-Host "    $l : modèle du starter installé" }
}
# Tes traces de phase 1 et tes rapports d'audit de l'atelier 14, repris de la sauvegarde
if ($sauvegarde -and (Test-Path "$sauvegarde\securite\module5\legacy")) {
  Copy-Item -Recurse -Force "$sauvegarde\securite\module5\legacy" securite\module5\
  Write-Host '    securite\module5\legacy\ : le tien est repris'
}
if ($sauvegarde -and (Test-Path "$sauvegarde\securite\module5")) {
  Get-ChildItem -File "$sauvegarde\securite\module5" | Where-Object { $_.Name -like 'kube-bench-*.txt' -or $_.Name -like 'docker-bench-*.log' } | ForEach-Object {
    Copy-Item $_.FullName securite\module5\ -Force
    Write-Host "    securite\module5\$($_.Name) : le tien est repris"
  }
}
$octets = New-Object byte[] 16
[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($octets)
Write-Texte securite\acces\db-password (-join ($octets | ForEach-Object { $_.ToString('x2') }))

Write-Etape 'Namespace campus et ses garde-fous (PSA, quota, LimitRange, ServiceAccounts)'
kubectl create namespace campus
kubectl label namespace campus --overwrite pod-security.kubernetes.io/enforce=baseline pod-security.kubernetes.io/enforce-version=v1.30 pod-security.kubernetes.io/warn=restricted pod-security.kubernetes.io/audit=restricted
kubectl apply -f securite\module5\namespace-campus.yaml
kubectl patch serviceaccount default -n campus --patch-file securite\module5\sa-default-sans-jeton.yaml
kubectl apply -f securite\serviceaccounts.yaml

Write-Etape 'Release campus durcie et épinglée (3 surcouches)'
$mdp = (Get-Content -Raw securite\acces\db-password).Trim()
helm install campus campus-chart -n campus -f campus-chart\values-securise.yaml -f campus-chart\values-resilience.yaml -f campus-chart\values-digests.yaml --set "database.credentials.password=$mdp"
if ($LASTEXITCODE -ne 0) { Stop-Erreur 'helm install a échoué.' }
kubectl rollout status deployment/campus-postgres -n campus --timeout=180s
kubectl rollout status deployment/campus-backend -n campus --timeout=300s
kubectl rollout status deployment/campus-frontend -n campus --timeout=180s
kubectl apply -f securite\netpol-campus.yaml

Write-Etape "Application de l'autre équipe (namespace autre-equipe)"
kubectl create namespace autre-equipe --dry-run=client -o yaml | kubectl apply -f - | Out-Null
kubectl create deployment web -n autre-equipe --image=nginxinc/nginx-unprivileged:1.27-alpine --dry-run=client -o yaml | kubectl apply -f - | Out-Null
kubectl expose deployment web -n autre-equipe --port 8080 --dry-run=client -o yaml | kubectl apply -f - | Out-Null
kubectl rollout status deployment/web -n autre-equipe --timeout=120s

Write-Etape "Contexte existant à durcir : namespace campus-legacy (chart d'origine, tel que livré)"
# VOLONTAIREMENT NON SÉCURISÉ — contexte hérité : root, token monté, ServiceAccount default,
# images par tag, mot de passe par défaut, aucune NetworkPolicy, ni PSA ni quota, droit d'édition hérité.
kubectl create namespace campus-legacy
helm install campus-legacy (Join-Path $SourceApp 'campus-chart') -n campus-legacy --set ingress.enabled=false --set backend.replicaCount=1 --set frontend.replicaCount=1
kubectl apply -f (Join-Path $Fichiers 'legacy\rolebinding-prestataire.yaml')
kubectl rollout status deployment/campus-postgres -n campus-legacy --timeout=180s
kubectl rollout status deployment/campus-backend -n campus-legacy --timeout=300s
kubectl rollout status deployment/campus-frontend -n campus-legacy --timeout=180s
$indicateurs = & (Join-Path $PSScriptRoot '..\verifier-plan.ps1') --indicateurs
Write-Texte securite\module5\legacy-avant.txt (($indicateurs -join "`n") + "`n")
$indicateurs | ForEach-Object { "    $_" }

Write-Etape 'Compteurs de CVE des images exécutées (2 à 4 min au premier lancement de Trivy)'
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\module5.ps1') | Out-Null
scanner_images

Write-Etape 'CronJob kube-bench et premier benchmark CIS (atelier 14, exercice 1)'
kubectl apply -f securite\module5\kube-bench-cronjob.yaml
kube_bench avant
if (-not (Select-String -Quiet -Path securite\module5\kube-bench-avant.txt -Pattern 'checks FAIL')) { Stop-Erreur "rapport kube-bench absent (kubectl get pods -n audit)." }

Write-Etape 'Vérification'
$epingles = @(kubectl get pods -n campus -o jsonpath='{.items[*].spec.containers[*].image}' | ForEach-Object { $_ -split ' ' } | Sort-Object -Unique | Where-Object { $_ -match '@sha256:' }).Count
$netpol = @(kubectl get networkpolicy -n campus --no-headers).Count
$legacy = @(kubectl get deployment -n campus-legacy --no-headers | Where-Object { $_ -match '\s1/1\s' }).Count
Write-Host "    images épinglées par digest : $epingles/3 ; NetworkPolicies : $netpol ; campus-legacy : $legacy/3 Deployments disponibles"
if ($epingles -ne 3) { Stop-Erreur 'les trois images ne sont pas épinglées par digest.' }
if ($netpol -ne 6) { Stop-Erreur 'NetworkPolicies incomplètes.' }
if ($legacy -ne 3) { Stop-Erreur "le contexte existant campus-legacy n'est pas entièrement disponible." }
if (-not (Select-String -Quiet -Path securite\module5\legacy-avant.txt -Pattern '^pods_root=')) { Stop-Erreur 'indicateurs de départ absents (securite\module5\legacy-avant.txt).' }
$profil = kubectl get pod -n kube-system -l component=kube-scheduler -o jsonpath='{.items[0].spec.containers[0].command}'
if ($profil -match 'profiling=false') { Write-Host '    INFO : --profiling=false est déjà posé (passage précédent) : 1.3.2 et 1.4.1 seront déjà PASS.' }

Write-Host ''
Write-Etape "Environnement prêt pour l'atelier fil rouge du Module 5"
Write-Host '    Charge maintenant les variables et les outils du terminal : . .\scripts\starter\env.ps1'
Set-Location $DossierDepart
