# ==============================================================================
# Atelier 13 — Vérifier et installer les prérequis du poste (Windows PowerShell)
# kubectl, helm, jq, curl.exe, Docker Desktop, l'accès au cluster de l'atelier 00
# ($env:KUBECONFIG), et Trivy 0.76.2 (empreinte SHA-256 vérifiée).
# Relançable. Usage (dossier de l'atelier) : .\scripts\starter\01-installer-prerequis.ps1
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')

Test-PrerequisBase -Kubernetes
Install-Trivy
Write-Etape 'Nœuds du cluster'
kubectl get nodes
Write-Etape 'Ingress Controller Traefik (namespace traefik)'
if (kubectl get pods -n traefik --no-headers 2>$null | Select-String Running) { Write-Ok 'contrôleur Traefik : Running' }
else { Write-Host '    ⚠️  Traefik ne tourne pas : relance la création du cluster (atelier 00).' -ForegroundColor Yellow }
Write-RappelPath

Write-Host ''
Write-Etape "Prérequis de l'atelier 13 en place. Lance maintenant 02-preparer-environnement.ps1."
Set-Location $DossierDepart
