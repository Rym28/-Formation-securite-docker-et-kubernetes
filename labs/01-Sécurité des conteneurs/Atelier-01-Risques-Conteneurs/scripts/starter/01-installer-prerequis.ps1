# ==============================================================================
# Atelier 01 — Vérifier les prérequis du poste (Windows PowerShell)
# Docker Desktop, Docker Compose, git, jq, curl.exe et l'espace disque.
# Cet atelier n'installe aucun outil supplémentaire. Relançable.
# Usage (dossier de l'atelier) : .\scripts\starter\01-installer-prerequis.ps1
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')

Test-PrerequisBase
Test-EspaceDisque 8

Write-Host ''
Write-Etape "Prérequis de l'atelier 01 vérifiés. Lance maintenant 02-preparer-environnement.ps1."
