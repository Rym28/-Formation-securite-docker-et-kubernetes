# ==============================================================================
# Atelier 06 — Préparer le point de départ (Windows PowerShell)
#   - vérifie Calico ; supprime les restes des ateliers 06 à 08 (release campus,
#     namespaces et rôles du modèle, CSR, contraintes Gatekeeper) ;
#   - copie fraîche de campus-app dans $HOME\campus-app (ton travail est sauvegardé) ;
#   - templates d'origine du chart conservés dans securite\origine\templates\,
#     templates paramétrables de l'atelier installés dans le chart ;
#   - fichiers de l'atelier (securite\*.yaml, securite\acces\, values-securise.yaml)
#     et mot de passe aléatoire securite\acces\db-password (hors Git) ;
#   - release campus déployée TELLE QUE LIVRÉE (sans surcouche : non durcie).
# Le chiffrement des Secrets au repos (exercice 2) n'est PAS annulé.
# Relançable. Usage (dossier de l'atelier) : .\scripts\starter\02-preparer-environnement.ps1
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')
$Atelier = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$Fichiers = Join-Path $PSScriptRoot 'fichiers'
$Label = 'cree-par in (securite-kubernetes,lab02)'

Write-Etape 'Accès au cluster'
kubectl get nodes *> $null
if ($LASTEXITCODE -ne 0) { Stop-Erreur "kubectl ne joint pas le cluster : lance d'abord 01-installer-prerequis.ps1." }
Test-Calico

Write-Etape "Suppression des restes d'un passage précédent (ateliers 06 à 08)"
Get-Job -Name campus-pf -ErrorAction SilentlyContinue | Remove-Job -Force
helm uninstall campus -n campus --wait *> $null
kubectl delete namespace campus demo-evasion --ignore-not-found
kubectl delete namespace -l $Label --ignore-not-found
kubectl delete clusterrole,clusterrolebinding,csr -l $Label --ignore-not-found
kubectl delete csr alice --ignore-not-found
kubectl get crd constrainttemplates.templates.gatekeeper.sh *> $null
if ($LASTEXITCODE -eq 0) {
  kubectl delete constraints --all *> $null
  kubectl delete constrainttemplate k8scampusimagetag k8scampusresources k8scampusnoprivileged --ignore-not-found
}

$sauvegarde = New-CopieCampus
Set-Location $App
Write-Etape "Templates d'origine dans securite\origine\templates\, templates paramétrables dans le chart"
New-Item -ItemType Directory -Force -Path securite\origine\templates | Out-Null
foreach ($t in 'backend', 'frontend', 'postgres') {
  Copy-Item "campus-chart\templates\$t.yaml" "securite\origine\templates\$t.yaml" -Force
  Copy-Item "$Atelier\manifests\campus-chart\templates\$t.yaml" "campus-chart\templates\$t.yaml" -Force
}
Write-Etape "Fichiers de l'atelier"
Copy-Contenu $Fichiers $App
if (-not (Test-Path securite\acces\db-password)) {
  $octets = New-Object byte[] 16
  [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($octets)
  Write-Texte securite\acces\db-password (-join ($octets | ForEach-Object { $_.ToString('x2') }))
}
Write-Host '    securite\serviceaccounts.yaml, rbac-equipes.yaml, rbac-ci.yaml, acces\, campus-chart\values-securise.yaml'

Write-Etape 'Déploiement de campus-app tel que livré (Ingress campus.local compris)'
helm install campus campus-chart -n campus --create-namespace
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
Write-Etape "Accès par l'Ingress Controller (NodePort 30080, hôte campus.local)"
Test-IngressCampus

Write-Host ''
Write-Etape "Environnement prêt pour l'atelier 06"
Write-Host '    Charge maintenant les variables du terminal : . .\scripts\starter\env.ps1'
Set-Location $DossierDepart
