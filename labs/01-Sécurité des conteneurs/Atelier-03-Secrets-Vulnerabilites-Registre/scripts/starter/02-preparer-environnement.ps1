# ==============================================================================
# Atelier 03 — Préparer le point de départ (Windows PowerShell)
# Recrée l'état de fin de l'atelier 02, sans supposer qu'il a été fait :
#   - copie fraîche de campus-app dans $HOME\campus-app (ton travail est sauvegardé) ;
#   - images d'origine 1.0.0 et durcies 1.1.0 (bases épinglées par digest) ;
#   - pile durcie démarrée, avec ses deux mots de passe « PROVISOIRE » ;
#   - secret d'exécution secrets\db_password (hors image, ignoré par Git) ;
#   - fichiers de l'atelier : securite\demo-secret\, securite\*.jq.
# Relançable. Usage (dossier de l'atelier) : .\scripts\starter\02-preparer-environnement.ps1
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')
$Fichiers = Join-Path $PSScriptRoot 'fichiers'

docker info *> $null
if ($LASTEXITCODE -ne 0) { Stop-Erreur 'démon Docker injoignable : démarre Docker Desktop, puis lance 01-installer-prerequis.ps1.' }

Stop-PilesCampus
Write-Etape 'Nettoyage des artefacts de démonstration de cet atelier'
docker rmi campus-backend:fuite *> $null
$sauvegarde = New-CopieCampus
Set-Location $App

Write-Etape "Dockerfiles d'origine et images 1.0.0 (build Maven : quelques minutes)"
New-Item -ItemType Directory -Force -Path securite\origine | Out-Null
Copy-Item backend\Dockerfile securite\origine\backend-1.0.0.Dockerfile -Force
Copy-Item frontend\Dockerfile securite\origine\frontend-1.0.0.Dockerfile -Force
docker build -q -t campus-backend:1.0.0 backend | Out-Null
if ($LASTEXITCODE -ne 0) { Stop-Erreur 'échec du build de campus-backend:1.0.0' }
docker build -q -t campus-frontend:1.0.0 frontend | Out-Null

Write-Etape "Fichiers de fin d'atelier 02 et fichiers de l'atelier 03"
Copy-Contenu $Fichiers $App
if ($sauvegarde -and (Test-Path "$sauvegarde\securite\RISQUES.md")) {
  Copy-Item "$sauvegarde\securite\RISQUES.md" securite\RISQUES.md -Force
  Write-Host '    ton livrable securite\RISQUES.md est repris de la sauvegarde'
}

Write-Etape 'Épinglage des images de base par digest'
Update-Fichier backend\Dockerfile '<DIGEST_MAVEN>' (Get-Digest 'maven:3.9.11-eclipse-temurin-21')
Update-Fichier backend\Dockerfile '<DIGEST_JRE>' (Get-Digest 'eclipse-temurin:21-jre-alpine')
Update-Fichier frontend\Dockerfile '<DIGEST_NGINX>' (Get-Digest 'nginxinc/nginx-unprivileged:1.27-alpine')
Update-Fichier docker-compose.securise.yml '<DIGEST_POSTGRES>' (Get-Digest 'postgres:16-alpine')

Write-Etape 'Images durcies 1.1.0'
docker build -q -t campus-backend:1.1.0 backend | Out-Null
if ($LASTEXITCODE -ne 0) { Stop-Erreur 'échec du build de campus-backend:1.1.0' }
docker build -q -t campus-frontend:1.1.0 frontend | Out-Null

Write-Etape "Secret d'exécution secrets\db_password (hors image, ignoré par Git)"
New-Item -ItemType Directory -Force -Path secrets | Out-Null
$octets = New-Object byte[] 18
[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($octets)
Write-Texte secrets\db_password ([Convert]::ToBase64String($octets))
Write-Texte .gitignore "secrets/`n.env`n*.tar`n"

Write-Etape 'Démarrage de la pile durcie (attente des healthchecks)'
docker compose -f docker-compose.securise.yml up -d --wait --wait-timeout 300
if ($LASTEXITCODE -ne 0) { Stop-Erreur 'la pile durcie ne démarre pas (docker compose -f docker-compose.securise.yml logs)' }

Write-Etape 'Vérification'
docker compose -f docker-compose.securise.yml ps --format '{{.Service}} {{.State}} {{.Health}}'
foreach ($img in 'campus-backend:1.0.0', 'campus-backend:1.1.0', 'campus-frontend:1.0.0', 'campus-frontend:1.1.0') {
  docker image inspect $img *> $null
  if ($LASTEXITCODE -ne 0) { Stop-Erreur "image $img absente" }
}
if ((Select-String -Path docker-compose.securise.yml -Pattern 'PROVISOIRE').Count -ne 2) { Stop-Erreur '2 lignes PROVISOIRE attendues dans le compose' }
if ((docker run --rm --entrypoint id campus-backend:1.1.0 -u) -ne '10001') { Stop-Erreur 'campus-backend:1.1.0 ne tourne pas en UID 10001' }
curl.exe -fs http://127.0.0.1:8081/api/departments *> $null
if ($LASTEXITCODE -ne 0) { Stop-Erreur "l'API ne répond pas sur http://127.0.0.1:8081" }
Write-Host '    4 images présentes, pile durcie joignable sur http://127.0.0.1:8081'
if (Get-Command trivy -ErrorAction SilentlyContinue) { Write-Host "    $(trivy --version | Select-Object -First 1)" }
else { Write-Host '    ATTENTION : Trivy absent, lance 01-installer-prerequis.ps1' -ForegroundColor Yellow }

Write-Host ''
Write-Etape "Environnement prêt pour l'atelier 03"
Set-Location $DossierDepart
