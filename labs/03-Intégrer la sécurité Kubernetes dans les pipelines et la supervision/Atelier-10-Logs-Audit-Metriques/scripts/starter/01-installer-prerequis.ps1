# ==============================================================================
# Atelier 10 — Installer les prérequis du poste (Windows PowerShell)
# Vérifie kubectl, helm, jq, curl et l'accès au cluster ; prépare les dépôts Helm
# grafana et prometheus-community (Loki, kube-prometheus-stack). Relançable.
# Usage (dossier de l'atelier) : .\scripts\starter\01-installer-prerequis.ps1
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')

Test-PrerequisBase -Kubernetes
Write-Etape 'Dépôts Helm (grafana, prometheus-community)'
helm repo add grafana https://grafana.github.io/helm-charts --force-update | Out-Null
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update | Out-Null
helm repo update grafana prometheus-community | Out-Null
Write-Ok 'dépôts à jour'

Write-Host ''
Write-Etape "Prérequis de l'atelier 10 installés. Lance maintenant 02-preparer-environnement.ps1."
