# ==============================================================================
# Atelier 09 — Installer les prérequis du poste (Windows PowerShell)
# Vérifie kubectl, helm, jq, curl.exe, Docker Desktop et l'accès au cluster ;
# installe tfsec v1.28.14 (empreinte SHA-256 vérifiée) ; crée les lanceurs
# kubesec (image kubesec/kubesec:v2.14.2) et checkov (image bridgecrew/checkov:3.4.0),
# qui s'exécutent sur le dossier courant. Relançable.
# Usage (dossier de l'atelier) : .\scripts\starter\01-installer-prerequis.ps1
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')

Test-PrerequisBase -Kubernetes
Install-Tfsec '1.28.14'
Install-EnveloppeDocker kubesec 'kubesec/kubesec:v2.14.2'
Install-EnveloppeDocker checkov 'bridgecrew/checkov:3.4.0'
Write-Etape 'Versions'
checkov --version
tfsec --version 2>$null | Select-Object -Last 1

Write-Host ''
Write-RappelPath
Write-Etape "Prérequis de l'atelier 09 installés. Lance maintenant 02-preparer-environnement.ps1."
