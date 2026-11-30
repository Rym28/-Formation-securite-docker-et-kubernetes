# ==============================================================================
# Atelier 07 — Préparer le point de départ (Windows PowerShell)
# Recrée l'état de fin de l'atelier 06, sans supposer qu'il a été fait :
#   - vérifie Calico ; repart d'un namespace campus vierge (sans labels Pod Security
#     ni NetworkPolicy ; contraintes Gatekeeper retirées) ;
#   - copie fraîche de campus-app dans $HOME\campus-app (ton travail est sauvegardé),
#     avec les templates paramétrables, la surcouche values-securise.yaml (identités),
#     les ServiceAccounts, les rôles d'équipe et les fichiers de l'atelier 07 ;
#   - mot de passe aléatoire securite\acces\db-password (hors Git) ;
#   - release campus déployée avec la surcouche.
# Relançable. Usage (dossier de l'atelier) : .\scripts\starter\02-preparer-environnement.ps1
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')
$Fichiers = Join-Path $PSScriptRoot 'fichiers'

Write-Etape 'Accès au cluster'
kubectl get nodes *> $null
if ($LASTEXITCODE -ne 0) { Stop-Erreur "kubectl ne joint pas le cluster : lance d'abord 01-installer-prerequis.ps1." }
Test-Calico

Write-Etape "Namespace campus vierge (restes d'un passage précédent supprimés)"
Get-Job -Name campus-pf -ErrorAction SilentlyContinue | Remove-Job -Force
helm uninstall campus -n campus --wait *> $null
kubectl delete namespace campus demo-evasion --ignore-not-found
kubectl get crd constrainttemplates.templates.gatekeeper.sh *> $null
if ($LASTEXITCODE -eq 0) {
  kubectl delete constraints --all *> $null
  kubectl delete constrainttemplate k8scampusimagetag k8scampusresources k8scampusnoprivileged --ignore-not-found
}
kubectl create namespace campus

New-CopieCampus | Out-Null
Set-Location $App
Write-Etape "Fichiers de fin d'atelier 06 et fichiers de l'atelier 07"
Copy-Contenu $Fichiers $App
New-Item -ItemType Directory -Force -Path securite\acces | Out-Null
if (-not (Test-Path securite\acces\db-password)) {
  $octets = New-Object byte[] 16
  [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($octets)
  Write-Texte securite\acces\db-password (-join ($octets | ForEach-Object { $_.ToString('x2') }))
}

Write-Etape "Identités dédiées, rôles d'équipe et release campus (surcouche : identités)"
kubectl apply -f securite\serviceaccounts.yaml -f securite\rbac-equipes.yaml
helm install campus campus-chart -n campus -f campus-chart\values-securise.yaml --set-file database.credentials.password=securite/acces/db-password
if ($LASTEXITCODE -ne 0) { Stop-Erreur 'échec du helm install' }
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
kubectl rollout status deploy/campus-backend -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s

Write-Etape "Vérification de l'application"
if (-not (Test-AppCampus)) {
  Write-Host '    API pas encore prête : redémarrage du backend'
  kubectl rollout restart deploy/campus-backend -n campus
  kubectl rollout status deploy/campus-backend -n campus --timeout=300s
  if (-not (Test-AppCampus)) { Stop-Erreur "l'application ne répond pas. Lis : kubectl get pods -n campus" }
}
kubectl get pods -n campus -o custom-columns=POD:.metadata.name,STATUT:.status.phase,SA:.spec.serviceAccountName
Write-Etape "Accès par l'Ingress Controller (NodePort 30080, hôte campus.local)"
Test-IngressCampus

Write-Host ''
Write-Etape "Environnement prêt pour l'atelier 07"
Write-Host '    Charge maintenant les variables du terminal : . .\scripts\starter\env.ps1'
Set-Location $DossierDepart
