# ==============================================================================
# Atelier 02 — Vérifier les prérequis du poste (Windows PowerShell)
# Docker Desktop, Docker Compose, git, jq, curl.exe, espace disque ; image alpine:3.20.
# Relançable. Usage (dossier de l'atelier) : .\scripts\starter\01-installer-prerequis.ps1
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')

Test-PrerequisBase
Write-Etape 'Image de démonstration'
Install-ImageDocker 'alpine:3.20'
Test-EspaceDisque 8

Write-Host ''
Write-Etape "Prérequis de l'atelier 02 vérifiés. Lance maintenant 02-preparer-environnement.ps1."
