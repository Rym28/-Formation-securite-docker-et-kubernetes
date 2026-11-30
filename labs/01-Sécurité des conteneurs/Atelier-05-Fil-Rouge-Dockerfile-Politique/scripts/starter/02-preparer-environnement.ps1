# ==============================================================================
# Atelier 05 — Préparer le point de départ (Windows PowerShell)
# Recrée l'état de fin de l'atelier 03, sans supposer qu'il a été fait :
#   - copie fraîche de campus-app dans $HOME\campus-app, SANS dépôt Git
#     (ton travail, y compris son .git, est sauvegardé) ;
#   - Dockerfiles durcis (bases épinglées par digest), compose à secrets,
#     .trivyignore avec ses exceptions datées, secret secrets\db_password ;
#   - pom.xml corrigé : versions forcées supprimées, Spring Boot 3.5.16 + surcharges ;
#   - notifier tel que livré (Dockerfile d'origine aussi dans securite\origine\) ;
#   - gabarit securite\POLITIQUE-ANALYSE-IMAGES.md et workflow securite\ci\scan-pr-classes.yml (à trous).
# Aucun build local : le pipeline GitHub Actions construit l'image lui-même.
# Relançable. Usage (dossier de l'atelier) : .\scripts\starter\02-preparer-environnement.ps1
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')
$Fichiers = Join-Path $PSScriptRoot 'fichiers'
$SpringBoot = '3.5.16'

docker info *> $null
if ($LASTEXITCODE -ne 0) { Stop-Erreur 'démon Docker injoignable : démarre Docker Desktop, puis lance 01-installer-prerequis.ps1.' }

Stop-PilesCampus
$sauvegarde = New-CopieCampus
Set-Location $App

Write-Etape "Dockerfiles d'origine conservés dans securite\origine\"
New-Item -ItemType Directory -Force -Path securite\origine | Out-Null
Copy-Item backend\Dockerfile securite\origine\backend-1.0.0.Dockerfile -Force
Copy-Item frontend\Dockerfile securite\origine\frontend-1.0.0.Dockerfile -Force
Copy-Item notifier\Dockerfile securite\origine\Dockerfile.notifier -Force

Write-Etape "Fichiers de fin d'atelier 03 et fichiers de l'atelier 05"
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

Write-Etape "Secret d'exécution secrets\db_password (hors image, ignoré par Git)"
New-Item -ItemType Directory -Force -Path secrets | Out-Null
$octets = New-Object byte[] 18
[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($octets)
Write-Texte secrets\db_password ([Convert]::ToBase64String($octets))
Write-Texte .gitignore "secrets/`n.env`n*.tar`n"

Write-Etape "Dépendances corrigées (atelier 03) : Spring Boot $SpringBoot"
# Supprimer les versions forcées de micrometer-registry-prometheus et postgresql
Update-FichierRegex backend\pom.xml '(<artifactId>(micrometer-registry-prometheus|postgresql)</artifactId>)\n[ \t]*<version>[^<]*</version>' '$1'
# Monter le parent Spring Boot (première occurrence de 3.2.4)
$pom = Read-Texte backend\pom.xml
$i = $pom.IndexOf('<version>3.2.4</version>')
if ($i -ge 0) { $pom = $pom.Substring(0, $i) + "<version>$SpringBoot</version>" + $pom.Substring($i + 24) }
# Surcharger les bibliothèques corrigées depuis la 3.5.16
if ($pom -notmatch '<tomcat.version>') {
  $pom = ([regex]'<properties>').Replace($pom, "<properties>`n    <tomcat.version>10.1.62</tomcat.version>`n    <jackson-bom.version>2.21.9</jackson-bom.version>`n    <postgresql.version>42.7.15</postgresql.version>", 1)
}
Write-Texte backend\pom.xml $pom

Write-Etape 'Vérification'
if ((Select-String -Path backend\Dockerfile -Pattern '@sha256:').Count -ne 2) { Stop-Erreur 'le Dockerfile backend devrait contenir 2 digests' }
if ((Read-Texte backend\pom.xml) -notmatch "spring-boot-starter-parent</artifactId>\s*<version>$([regex]::Escape($SpringBoot))</version>") { Stop-Erreur "parent Spring Boot non passé en $SpringBoot" }
if (Select-String -Path backend\pom.xml -Pattern '<version>42.6.0</version>' -Quiet) { Stop-Erreur 'pilote postgresql encore forcé en 42.6.0' }
if (Select-String -Path docker-compose.securise.yml -Pattern 'PASSWORD: ' -Quiet) { Stop-Erreur 'mot de passe en clair dans le compose' }
foreach ($f in 'secrets\db_password', '.trivyignore', 'securite\RISQUES.md', 'backend\.dockerignore', 'securite\POLITIQUE-ANALYSE-IMAGES.md', 'securite\ci\scan-pr-classes.yml', 'notifier\Dockerfile') {
  if (-not (Test-Path $f)) { Stop-Erreur "$f manquant" }
}
if (Test-Path .git) { Stop-Erreur "$App ne devrait pas encore être un dépôt Git" }
docker compose -f docker-compose.securise.yml config -q
if ($LASTEXITCODE -ne 0) { Stop-Erreur 'docker-compose.securise.yml invalide' }
Write-Host "    2 digests, Spring Boot $SpringBoot, aucun mot de passe en clair, secrets/ ignoré, pas de dépôt Git"

Write-Host ''
Write-Etape "Environnement prêt pour l'atelier 05"
Set-Location $DossierDepart
