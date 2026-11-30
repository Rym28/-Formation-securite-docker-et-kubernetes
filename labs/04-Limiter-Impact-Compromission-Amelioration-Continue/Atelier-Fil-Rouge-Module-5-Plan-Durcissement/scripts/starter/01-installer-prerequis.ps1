# ==============================================================================
# Atelier fil rouge du Module 5 — Vérifier et installer les prérequis du poste (Windows PowerShell)
# kubectl, helm, jq, curl.exe, Docker Desktop, l'accès au cluster de l'atelier 00,
# Git Bash (pour l'auto-évaluation verifier-plan), Trivy 0.76.2 (SHA-256 vérifiée),
# et l'image Docker Bench for Security 1.6.0, construite depuis le commit du tag v1.6.0.
# kube-bench, lui, tourne dans le cluster (image épinglée de l'exercice 1).
# Relançable. Usage (dossier de l'atelier) : .\scripts\starter\01-installer-prerequis.ps1
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')
$DockerBenchCommit = 'b7a5284ce47cfa0a23c1704d86060a8ec7c8e88b'   # commit du tag v1.6.0

Test-PrerequisBase -Kubernetes
if (-not (Test-Path (Join-Path $env:ProgramFiles 'Git\bin\bash.exe'))) { Stop-Erreur 'Git Bash introuvable : installe Git for Windows (winget install Git.Git).' }
Write-Ok 'Git Bash (auto-évaluation verifier-plan)'
Install-Trivy

Write-Etape 'Docker Bench for Security 1.6.0 (image formation/docker-bench-security:1.6.0)'
docker image inspect formation/docker-bench-security:1.6.0 *> $null
if ($LASTEXITCODE -eq 0) { Write-Host '    déjà construite' }
else {
  docker build -q -t formation/docker-bench-security:1.6.0 "https://github.com/docker/docker-bench-security.git#$DockerBenchCommit" | Out-Null
  if ($LASTEXITCODE -ne 0) { Stop-Erreur "construction de l'image Docker Bench impossible (accès à GitHub ?)." }
  Write-Ok "construite depuis le commit $DockerBenchCommit"
}

Write-Etape 'Nœuds du cluster'
kubectl get nodes
Write-RappelPath

Write-Host ''
Write-Etape "Prérequis de l'atelier fil rouge du Module 5 en place. Lance maintenant 02-preparer-environnement.ps1."
Set-Location $DossierDepart
