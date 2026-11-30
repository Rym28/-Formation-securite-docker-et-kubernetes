# ==============================================================================
# Atelier 05 — Installer les prérequis du poste (Windows PowerShell)
# Vérifie Docker Desktop, Docker Compose, git, jq, curl.exe ; installe Trivy 0.76.2
# et GitHub CLI (gh) 2.65.0 (empreintes SHA-256 vérifiées) dans
# $HOME\.formation-securite\bin ; tire l'image Hadolint v2.15.1.
# Relançable. Usage (dossier de l'atelier) : .\scripts\starter\01-installer-prerequis.ps1
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')

Test-PrerequisBase
Install-Trivy '0.76.2'
Install-Gh '2.65.0'
Write-Etape 'Hadolint v2.15.1 (analyseur de Dockerfile, exécuté en conteneur)'
Install-ImageDocker 'hadolint/hadolint:v2.15.1'
Test-EspaceDisque 8

Write-Host ''
Write-RappelPath
Write-Etape "Prérequis de l'atelier 05 installés. Lance maintenant 02-preparer-environnement.ps1."
