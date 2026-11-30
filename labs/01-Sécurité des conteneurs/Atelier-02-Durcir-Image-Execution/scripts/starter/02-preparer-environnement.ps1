# ==============================================================================
# Atelier 02 — Préparer le point de départ (Windows PowerShell)
#   - copie fraîche de campus-app dans $HOME\campus-app (ton travail est sauvegardé),
#     avec ton securite\RISQUES.md (atelier 01) ou son gabarit ;
#   - pile d'origine démarrée, image backend nommée campus-backend:1.0.0,
#     image frontend d'origine campus-frontend:1.0.0 ;
#   - Dockerfiles d'origine conservés dans securite\origine\ ;
#   - fichiers à compléter : backend\Dockerfile (durci, à trous),
#     docker-compose.securise.yml (à trous), securite\demo-contexte.Dockerfile.
# Relançable. Usage (dossier de l'atelier) : .\scripts\starter\02-preparer-environnement.ps1
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')
$Fichiers = Join-Path $PSScriptRoot 'fichiers'

docker info *> $null
if ($LASTEXITCODE -ne 0) { Stop-Erreur 'démon Docker injoignable : démarre Docker Desktop, puis lance 01-installer-prerequis.ps1.' }

Stop-PilesCampus
$sauvegarde = New-CopieCampus
Copy-Contenu (Join-Path $Fichiers 'securite') (Join-Path $App 'securite')
if ($sauvegarde -and (Test-Path "$sauvegarde\securite\RISQUES.md")) {
  Copy-Item "$sauvegarde\securite\RISQUES.md" "$App\securite\RISQUES.md" -Force
  Write-Host '    ton livrable securite\RISQUES.md est repris de la sauvegarde'
}

Write-Etape "Démarrage de la pile d'origine (build Maven : quelques minutes)"
Set-Location $App
docker compose -f docker-compose.local.yml up -d --build
if ($LASTEXITCODE -ne 0) { Stop-Erreur 'échec du démarrage de la pile (docker compose -f docker-compose.local.yml logs)' }
docker tag campus-app-campus-backend:latest campus-backend:1.0.0

Write-Etape "Dockerfiles d'origine dans securite\origine\ et image campus-frontend:1.0.0"
New-Item -ItemType Directory -Force -Path securite\origine | Out-Null
Copy-Item backend\Dockerfile securite\origine\backend-1.0.0.Dockerfile -Force
Copy-Item frontend\Dockerfile securite\origine\frontend-1.0.0.Dockerfile -Force
docker build -q -t campus-frontend:1.0.0 -f securite\origine\frontend-1.0.0.Dockerfile frontend | Out-Null

Write-Etape 'Fichiers à compléter'
Copy-Item "$Fichiers\a-completer\backend.Dockerfile" backend\Dockerfile -Force
Copy-Item "$Fichiers\a-completer\demo-contexte.Dockerfile" securite\demo-contexte.Dockerfile -Force
Copy-Item "$Fichiers\a-completer\docker-compose.securise.yml" docker-compose.securise.yml -Force
Write-Host '    backend\Dockerfile, docker-compose.securise.yml, securite\demo-contexte.Dockerfile'

Write-Etape "Attente de l'API (jusqu'à 4 min)"
$pret = $false
for ($i = 0; $i -lt 48 -and -not $pret; $i++) {
  curl.exe -fs http://localhost:8081/api/departments *> $null
  if ($LASTEXITCODE -eq 0) { $pret = $true } else { Start-Sleep 5 }
}

Write-Etape 'Vérification'
docker compose -f docker-compose.local.yml ps --format '{{.Service}} {{.State}}'
$enCours = @(docker compose -f docker-compose.local.yml ps --status running -q).Count
if ($enCours -ne 5) { Stop-Erreur "$enCours service(s) sur 5 démarrés (docker compose -f docker-compose.local.yml logs)" }
docker image inspect campus-backend:1.0.0 campus-frontend:1.0.0 *> $null
if ($LASTEXITCODE -ne 0) { Stop-Erreur 'images campus-backend:1.0.0 ou campus-frontend:1.0.0 absentes' }
if (-not $pret) { Stop-Erreur "l'API ne répond pas sur http://localhost:8081 (docker logs campus-backend-local)" }
Write-Host '    API campus-app joignable sur http://localhost:8081'

Write-Host ''
Write-Etape "Environnement prêt pour l'atelier 02"
Set-Location $DossierDepart
