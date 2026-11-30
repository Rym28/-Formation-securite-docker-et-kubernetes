# ==============================================================================
# Atelier 01 — Préparer le point de départ (Windows PowerShell)
# Copie fraîche et non durcie de campus-app dans $HOME\campus-app, avec un
# dossier securite\ vide, et aucune pile campus en cours d'exécution.
# Ton travail précédent est sauvegardé, jamais écrasé. Relançable.
# Usage (dossier de l'atelier) : .\scripts\starter\02-preparer-environnement.ps1
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')

docker info *> $null
if ($LASTEXITCODE -ne 0) { Stop-Erreur 'démon Docker injoignable : démarre Docker Desktop, puis lance 01-installer-prerequis.ps1.' }

Stop-PilesCampus
New-CopieCampus | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $App 'securite') | Out-Null

Write-Etape 'Vérification'
foreach ($f in 'backend\Dockerfile', 'backend\pom.xml', 'frontend\Dockerfile', 'docker-compose.local.yml', 'securite') {
  if (-not (Test-Path (Join-Path $App $f))) { Stop-Erreur "$App\$f manquant" }
}
if (docker ps -q --filter 'label=com.docker.compose.project=campus-app') { Stop-Erreur 'une pile campus-app tourne encore' }
Get-ChildItem -Name $App

Write-Host ''
Write-Etape "Environnement prêt pour l'atelier 01"
Set-Location $DossierDepart
