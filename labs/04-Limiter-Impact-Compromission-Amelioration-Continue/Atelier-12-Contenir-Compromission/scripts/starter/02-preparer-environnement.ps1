# ==============================================================================
# Atelier 12 — Préparer le point de départ (Windows PowerShell)
#   - supprime les restes d'un passage précédent (release campus, namespaces campus,
#     autre-equipe et audit, contraintes Gatekeeper) et remet les nœuds en service ;
#   - copie fraîche de campus-app dans $HOME\campus-app (ton travail est sauvegardé,
#     ton securite\RISQUES.md est repris), avec les templates paramétrables du Module 3,
#     values-securise.yaml, les ServiceAccounts et NetworkPolicies, et securite\module5 ;
#   - mot de passe aléatoire securite\acces\db-password (hors Git).
# campus-app n'est PAS déployée : c'est l'objet de l'exercice 1.
# Relançable. Usage (dossier de l'atelier) : .\scripts\starter\02-preparer-environnement.ps1
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')
$Fichiers = Join-Path $PSScriptRoot 'fichiers'

Write-Etape 'Accès au cluster'
kubectl get nodes *> $null
if ($LASTEXITCODE -ne 0) { Stop-Erreur "kubectl ne joint pas le cluster : lance d'abord 01-installer-prerequis.ps1." }
Test-Calico
Clear-RestesModules

Write-Etape "Restes d'un passage précédent"
Get-Job -Name campus-pf -ErrorAction SilentlyContinue | Remove-Job -Force
helm uninstall campus -n campus *> $null
kubectl delete namespace campus autre-equipe audit --ignore-not-found --wait=true --timeout=300s
kubectl get nodes -o name | ForEach-Object { kubectl uncordon $_ | Out-Null }
kubectl get crd constrainttemplates.templates.gatekeeper.sh *> $null
if ($LASTEXITCODE -eq 0) { kubectl delete constraints --all *> $null }

$sauvegarde = New-CopieCampus
Set-Location $App
Write-Etape 'Fichiers du Module 3 et de l''atelier 12'
Copy-Contenu (Join-Path $Fichiers 'campus-chart') campus-chart
Copy-Contenu (Join-Path $Fichiers 'securite') securite
New-Item -ItemType Directory -Force -Path securite\module5, securite\acces | Out-Null
Copy-Contenu (Join-Path $Fichiers 'module5') securite\module5
if ($sauvegarde -and (Test-Path "$sauvegarde\securite\RISQUES.md")) {
  Copy-Item "$sauvegarde\securite\RISQUES.md" securite\RISQUES.md -Force
  Write-Host '    ton RISQUES.md (atelier 01) est repris de la sauvegarde'
}
if (-not (Test-Path securite\acces\db-password)) {
  $octets = New-Object byte[] 16
  [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($octets)
  Write-Texte securite\acces\db-password (-join ($octets | ForEach-Object { $_.ToString('x2') }))
}

Write-Etape 'Vérification'
if (kubectl get nodes --no-headers | Select-String SchedulingDisabled) { Stop-Erreur 'un nœud est encore cordonné' }
if (helm list -n campus -q 2>$null) { Stop-Erreur 'une release subsiste dans le namespace campus' }
Get-ChildItem -Name securite\module5

Write-Host ''
Write-Etape "Environnement prêt pour l'atelier 12"
Write-Host '    Charge maintenant les variables du terminal : . .\scripts\starter\env.ps1'
Set-Location $DossierDepart
