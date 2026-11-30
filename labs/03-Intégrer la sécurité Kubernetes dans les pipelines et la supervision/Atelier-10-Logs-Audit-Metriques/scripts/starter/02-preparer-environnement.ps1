# ==============================================================================
# Atelier 10 — Préparer le point de départ (Windows PowerShell)
#   - copie fraîche de campus-app dans $HOME\campus-app (ton travail est sauvegardé),
#     avec le chart corrigé de l'atelier 09 et le dossier securite\module4
#     (outils, fichiers de valeurs, manifests, politique d'audit, Terraform) ;
#   - contraintes Gatekeeper, supervision et Falco d'un passage précédent retirés ;
#   - campus-app d'ORIGINE déployée dans campus (backend en root, sans NetworkPolicy).
# L'audit de l'API server n'est PAS activé : c'est l'objet de l'exercice 3.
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
Write-Etape "Chart corrigé de l'atelier 09 et dossier securite\module4"
New-Item -ItemType Directory -Force -Path securite\origine, securite\module4 | Out-Null
Copy-Item -Recurse campus-chart securite\origine\campus-chart
Copy-Contenu (Join-Path $Fichiers 'campus-chart') campus-chart
Copy-Contenu (Join-Path $Fichiers 'module4') securite\module4

Write-Etape "Contrôles d'admission, supervision et Falco d'un passage précédent retirés"
Get-Job -Name 'pf-*', 'campus-pf' -ErrorAction SilentlyContinue | Remove-Job -Force
kubectl get crd constrainttemplates.templates.gatekeeper.sh *> $null
if ($LASTEXITCODE -eq 0) { kubectl delete constraints --all *> $null }
foreach ($r in @(@('falco', 'falco'), @('kube-prometheus-stack', 'monitoring'), @('loki', 'monitoring'))) {
  helm status $r[0] -n $r[1] *> $null
  if ($LASTEXITCODE -eq 0) { helm uninstall $r[0] -n $r[1] }
}
kubectl delete clusterrolebinding,clusterrole event-exporter-lecture-evenements --ignore-not-found
kubectl delete ns monitoring falco --ignore-not-found --wait=true

Write-Etape "campus-app d'origine dans campus"
helm uninstall campus -n campus *> $null
kubectl delete ns campus --ignore-not-found --wait=true
helm install campus securite\origine\campus-chart -n campus --create-namespace --set ingress.enabled=false
if ($LASTEXITCODE -ne 0) { Stop-Erreur 'échec du helm install' }
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
kubectl rollout status deploy/campus-backend -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s

Write-Etape 'Vérification'
if (-not (Select-String -Path campus-chart\templates\postgres.yaml -Pattern 'required' -Quiet)) { Stop-Erreur 'chart corrigé absent' }
if (-not (Test-Path securite\module4\outils.ps1)) { Stop-Erreur 'outils du Module 4 absents' }
if (-not ((kubectl exec -n campus deploy/campus-backend -- id) -match 'uid=0')) { Stop-Erreur "le backend devrait tourner en root (version d'origine)" }
kubectl get pods -n campus
$audit = kubectl -n kube-system get pods -l component=kube-apiserver -o jsonpath='{.items[0].spec.containers[0].command}'
if ($audit -match 'audit-policy-file') { Write-Host "    audit de l'API server déjà actif (passage précédent) : l'exercice 3 le détectera" }

Write-Host ''
Write-Etape "Environnement prêt pour l'atelier 10"
Write-Host '    Charge maintenant les variables du terminal : . .\scripts\starter\env.ps1'
Set-Location $DossierDepart
