# ==============================================================================
# Atelier 03 — Installer les prérequis du poste (Windows PowerShell)
# Vérifie Docker Desktop, Docker Compose, git, jq, curl.exe ; installe Trivy 0.76.2
# (empreinte SHA-256 vérifiée) dans $HOME\.formation-securite\bin ; tire alpine:3.20.
# Relançable. Usage (dossier de l'atelier) : .\scripts\starter\01-installer-prerequis.ps1
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')

Test-PrerequisBase
Install-Trivy '0.76.2'
Write-Etape 'Image de démonstration'
Install-ImageDocker 'alpine:3.20'
Test-EspaceDisque 10

Write-Host ''
Write-RappelPath
Write-Etape "Prérequis de l'atelier 03 installés. Lance maintenant 02-preparer-environnement.ps1."
