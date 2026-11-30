# ==============================================================================
# Atelier 13 — Point de départ : campus-app durci et résilient (fin d'atelier 12) — Windows PowerShell
#   - nettoie un passage précédent (sondes, ouverture temporaire, nœuds cordonnés,
#     release et namespace campus, contraintes Gatekeeper) ;
#   - copie fraîche de campus-app dans $HOME\campus-app (ton travail est sauvegardé) :
#     chart durci de fin d'atelier 12, ServiceAccounts, NetworkPolicies, securite\module5 ;
#   - recrée le namespace campus (PSA, quota, LimitRange, ServiceAccounts), déploie la
#     release campus (values-securise + values-resilience), les 6 NetworkPolicies et
#     l'application web de autre-equipe, puis vérifie le tout.
# Relançable (≈ 3 à 5 min). Usage (dossier de l'atelier) : .\scripts\starter\02-preparer-environnement.ps1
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
helm uninstall campus -n campus *> $null
kubectl delete namespace campus --ignore-not-found --wait=true --timeout=300s

$sauvegarde = New-CopieCampus
Set-Location $App
Write-Etape "Fichiers de fin d'atelier 12 et de l'atelier 13"
Copy-Contenu (Join-Path $Fichiers 'campus-chart') campus-chart
Copy-Contenu (Join-Path $Fichiers 'securite') securite
New-Item -ItemType Directory -Force -Path securite\module5, securite\acces | Out-Null
Copy-Contenu (Join-Path $Fichiers 'module5') securite\module5
if ($sauvegarde -and (Test-Path "$sauvegarde\securite\RISQUES.md")) { Copy-Item "$sauvegarde\securite\RISQUES.md" securite\RISQUES.md -Force }
$octets = New-Object byte[] 16
[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($octets)
Write-Texte securite\acces\db-password (-join ($octets | ForEach-Object { $_.ToString('x2') }))

Write-Etape 'Namespace campus et ses garde-fous (PSA, quota, LimitRange, ServiceAccounts)'
kubectl create namespace campus
kubectl label namespace campus --overwrite pod-security.kubernetes.io/enforce=baseline pod-security.kubernetes.io/enforce-version=v1.30 pod-security.kubernetes.io/warn=restricted pod-security.kubernetes.io/audit=restricted
kubectl apply -f securite\module5\namespace-campus.yaml
kubectl patch serviceaccount default -n campus --patch-file securite\module5\sa-default-sans-jeton.yaml
kubectl apply -f securite\serviceaccounts.yaml

Write-Etape 'Release campus durcie (values-securise.yaml + values-resilience.yaml)'
$mdp = (Get-Content -Raw securite\acces\db-password).Trim()
helm install campus campus-chart -n campus -f campus-chart\values-securise.yaml -f campus-chart\values-resilience.yaml --set "database.credentials.password=$mdp"
if ($LASTEXITCODE -ne 0) { Stop-Erreur 'helm install a échoué.' }
kubectl rollout status deployment/campus-postgres -n campus --timeout=180s
kubectl rollout status deployment/campus-backend -n campus --timeout=300s
kubectl rollout status deployment/campus-frontend -n campus --timeout=180s

Write-Etape 'Cloisonnement réseau (6 NetworkPolicies)'
kubectl apply -f securite\netpol-campus.yaml

Write-Etape "Application de l'autre équipe (namespace autre-equipe)"
kubectl create namespace autre-equipe --dry-run=client -o yaml | kubectl apply -f - | Out-Null
kubectl create deployment web -n autre-equipe --image=nginxinc/nginx-unprivileged:1.27-alpine --dry-run=client -o yaml | kubectl apply -f - | Out-Null
kubectl expose deployment web -n autre-equipe --port 8080 --dry-run=client -o yaml | kubectl apply -f - | Out-Null
kubectl rollout status deployment/web -n autre-equipe --timeout=120s

Write-Etape 'Vérification'
$backend = kubectl get deploy campus-backend -n campus -o jsonpath='{.status.readyReplicas}'
$frontend = kubectl get deploy campus-frontend -n campus -o jsonpath='{.status.readyReplicas}'
$pdb = @(kubectl get pdb -n campus --no-headers).Count
$netpol = @(kubectl get networkpolicy -n campus --no-headers).Count
$cordonnes = @(kubectl get nodes --no-headers | Select-String SchedulingDisabled).Count
Write-Host "    backend prêts : $backend/3 ; frontend prêts : $frontend/3 ; PDB : $pdb ; NetworkPolicies : $netpol ; nœuds cordonnés : $cordonnes"
if ($backend -ne '3' -or $frontend -ne '3') { Stop-Erreur 'tous les réplicas ne sont pas prêts (kubectl get pods -n campus).' }
if ($pdb -ne 2 -or $netpol -ne 6) { Stop-Erreur 'PDB ou NetworkPolicies incomplets.' }
if (-not (Test-AppCampus)) { Write-Host "    ⚠️  l'API ne répond pas encore 200 : attends 30 s, puis lance campus_pf." -ForegroundColor Yellow }
Test-IngressCampus

Write-Host ''
Write-Etape "Environnement prêt pour l'atelier 13"
Write-Host '    Charge maintenant les variables et les outils du terminal : . .\scripts\starter\env.ps1'
Set-Location $DossierDepart
