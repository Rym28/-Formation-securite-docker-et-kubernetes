# ==============================================================================
# Atelier 09 — Préparer le point de départ (Windows PowerShell)
#   - copie fraîche de campus-app dans $HOME\campus-app (ton travail est sauvegardé),
#     avec l'état de fin de l'atelier 08 (templates paramétrables, values-securise.yaml,
#     securite\serviceaccounts.yaml, securite\netpol-campus.yaml) ;
#   - chart d'origine conservé dans securite\origine\campus-chart ;
#   - dossier de travail securite\module4 (filtres jq, extraits, Terraform, politiques) ;
#   - contraintes Gatekeeper et supervision d'un passage précédent retirées ;
#   - campus-app d'ORIGINE déployée dans campus (celle que les ateliers 10 et 11 attaquent).
# Relançable. Usage (dossier de l'atelier) : .\scripts\starter\02-preparer-environnement.ps1
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')
$Fichiers = Join-Path $PSScriptRoot 'fichiers'

Write-Etape 'Accès au cluster'
kubectl get nodes *> $null
if ($LASTEXITCODE -ne 0) { Stop-Erreur "kubectl ne joint pas le cluster : lance d'abord 01-installer-prerequis.ps1." }
Test-Calico

New-CopieCampus | Out-Null
Set-Location $App
Write-Etape "Chart d'origine conservé, état de fin d'atelier 08 et dossier securite\module4"
New-Item -ItemType Directory -Force -Path securite\origine, securite\module4 | Out-Null
Copy-Item -Recurse campus-chart securite\origine\campus-chart
Copy-Contenu (Join-Path $Fichiers 'campus-chart') campus-chart
Copy-Contenu (Join-Path $Fichiers 'securite') securite
Copy-Contenu (Join-Path $Fichiers 'module4') securite\module4

Write-Etape "Contrôles d'admission et supervision d'un passage précédent retirés"
kubectl get crd constrainttemplates.templates.gatekeeper.sh *> $null
if ($LASTEXITCODE -eq 0) { kubectl delete constraints --all *> $null; Write-Host '    contraintes Gatekeeper retirées (Gatekeeper reste installé)' }
foreach ($r in @(@('falco', 'falco'), @('kube-prometheus-stack', 'monitoring'), @('loki', 'monitoring'))) {
  helm status $r[0] -n $r[1] *> $null
  if ($LASTEXITCODE -eq 0) { helm uninstall $r[0] -n $r[1] }
}
kubectl delete ns monitoring falco --ignore-not-found --wait=true

Write-Etape "campus-app d'origine dans campus (sans surcouche, sans NetworkPolicy, sans label Pod Security)"
helm uninstall campus -n campus *> $null
kubectl delete ns campus --ignore-not-found --wait=true
helm install campus securite\origine\campus-chart -n campus --create-namespace --set ingress.enabled=false
if ($LASTEXITCODE -ne 0) { Stop-Erreur 'échec du helm install' }
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
kubectl rollout status deploy/campus-backend -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s

Write-Etape 'Vérification'
if ((Select-String -Path campus-chart\values-securise.yaml -Pattern 'runAsNonRoot: true').Count -ne 3) { Stop-Erreur 'values-securise.yaml incomplet' }
if (-not (Test-Path securite\module4\terraform\main.tf)) { Stop-Erreur 'dossier securite\module4 incomplet' }
if (kubectl get networkpolicy -n campus --no-headers 2>$null) { Stop-Erreur 'des NetworkPolicies existent encore dans campus' }
kubectl get pods -n campus

Write-Host ''
Write-Etape "Environnement prêt pour l'atelier 09"
Set-Location $DossierDepart
