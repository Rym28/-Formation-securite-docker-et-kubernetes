# ==============================================================================
# Atelier 06 — Vérifier les prérequis du poste (Windows PowerShell)
# kubectl, helm, jq, curl.exe, Docker Desktop (openssl lancé en conteneur) et
# l'accès au cluster de l'atelier 00 ($env:KUBECONFIG). Aucun scanner n'est nécessaire.
# Relançable. Usage (dossier de l'atelier) : .\scripts\starter\01-installer-prerequis.ps1
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')

Test-PrerequisBase -Kubernetes
Write-Etape 'Versions'
kubectl version --client | Select-Object -First 1
helm version --short
if (-not ((helm version --short) -match '^v3\.')) { Stop-Erreur 'Helm 3 est attendu.' }
Write-Etape 'Image utilisée pour openssl (exercice 4)'
Install-ImageDocker 'alpine:3.20'
Write-Etape 'Nœuds du cluster'
kubectl get nodes
Write-Etape 'Ingress Controller Traefik (namespace traefik)'
if (kubectl get pods -n traefik --no-headers 2>$null | Select-String Running) { Write-Ok 'contrôleur Traefik : Running' }
else { Write-Host '    ⚠️  Traefik ne tourne pas : relance la création du cluster (atelier 00).' -ForegroundColor Yellow }

Write-Host ''
Write-Etape "Prérequis de l'atelier 06 vérifiés. Lance maintenant 02-preparer-environnement.ps1."
