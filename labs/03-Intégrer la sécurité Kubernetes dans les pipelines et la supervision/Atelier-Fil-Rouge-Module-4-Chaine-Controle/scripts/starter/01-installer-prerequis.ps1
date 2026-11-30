# ==============================================================================
# Atelier fil rouge du Module 4 — Installer les prérequis du poste (Windows PowerShell)
# Vérifie kubectl, helm, jq, curl.exe, Docker Desktop, Git Bash et l'accès au cluster ;
# installe gh 2.65.0 et tfsec 1.28.14 (empreintes SHA-256 vérifiées) ; crée les lanceurs
# kubesec et checkov (images Docker) ; tire Hadolint v2.15.1 ; prépare les dépôts Helm
# (falcosecurity, grafana, prometheus-community). Relançable.
# Usage (dossier de l'atelier) : .\scripts\starter\01-installer-prerequis.ps1
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')

Test-PrerequisBase -Kubernetes
Write-Etape "Git Bash (auto-évaluation verifier-chaine)"
if (Test-Path (Join-Path $env:ProgramFiles 'Git\bin\bash.exe')) { Write-Ok 'Git Bash' } else { Stop-Erreur 'Git Bash introuvable : installe Git for Windows (winget install Git.Git).' }
Install-Gh '2.65.0'
Install-Tfsec '1.28.14'
Install-EnveloppeDocker kubesec 'kubesec/kubesec:v2.14.2'
Install-EnveloppeDocker checkov 'bridgecrew/checkov:3.4.0'
Write-Etape 'Hadolint v2.15.1 (image Docker)'
Install-ImageDocker 'hadolint/hadolint:v2.15.1'
Write-Etape 'Dépôts Helm (falcosecurity, grafana, prometheus-community)'
helm repo add falcosecurity https://falcosecurity.github.io/charts --force-update | Out-Null
helm repo add grafana https://grafana.github.io/helm-charts --force-update | Out-Null
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update | Out-Null
helm repo update falcosecurity grafana prometheus-community | Out-Null
Write-Ok 'dépôts à jour'
Write-Etape 'Ingress Controller Traefik'
if (kubectl get pods -n traefik --no-headers 2>$null | Select-String Running) { Write-Ok 'contrôleur Traefik : Running' }
else { Write-Host '    ⚠️  Traefik ne tourne pas : relance la création du cluster (atelier 00).' -ForegroundColor Yellow }

Write-Host ''
Write-RappelPath
Write-Etape "Prérequis de l'atelier fil rouge du Module 4 installés. Lance maintenant 02-preparer-environnement.ps1."
