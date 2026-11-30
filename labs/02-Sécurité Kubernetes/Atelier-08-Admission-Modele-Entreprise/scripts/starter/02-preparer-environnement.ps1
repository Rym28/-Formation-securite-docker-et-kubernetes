# ==============================================================================
# Atelier 08 — Préparer le point de départ (Windows PowerShell)
# Recrée l'état de fin de l'atelier 07, sans supposer qu'il a été fait :
#   - vérifie Calico ; supprime les restes d'un passage précédent (contraintes
#     Gatekeeper, namespaces et rôles du modèle, doublures, pods de l'auto-évaluation) ;
#   - copie fraîche de campus-app dans $HOME\campus-app (ton travail est sauvegardé,
#     et ton MODELE-RBAC-NETPOL.md est repris), avec les fichiers de l'atelier ;
#   - namespace campus en Pod Security restricted (enforce, warn, audit, v1.30),
#     identités, rôles, release campus durcie, 6 NetworkPolicies.
# Gatekeeper n'est PAS installé : c'est l'objet de l'exercice 1.
# Relançable. Usage (dossier de l'atelier) : .\scripts\starter\02-preparer-environnement.ps1
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')
$Fichiers = Join-Path $PSScriptRoot 'fichiers'
$Label = 'cree-par in (securite-kubernetes,lab02)'

Write-Etape 'Accès au cluster'
kubectl get nodes *> $null
if ($LASTEXITCODE -ne 0) { Stop-Erreur "kubectl ne joint pas le cluster : lance d'abord 01-installer-prerequis.ps1." }
Test-Calico

Write-Etape "Namespace campus vierge et restes d'un passage précédent supprimés"
Get-Job -Name campus-pf -ErrorAction SilentlyContinue | Remove-Job -Force
helm uninstall campus -n campus --wait *> $null
kubectl delete namespace campus demo-evasion --ignore-not-found
kubectl delete namespace -l $Label --ignore-not-found
kubectl delete clusterrole,clusterrolebinding -l $Label --ignore-not-found
kubectl delete pod -A -l verif-modele=sonde --ignore-not-found *> $null
kubectl delete namespace -l verif-modele=temporaire --ignore-not-found
kubectl get crd constrainttemplates.templates.gatekeeper.sh *> $null
if ($LASTEXITCODE -eq 0) {
  Write-Host "    retrait des contraintes Gatekeeper d'un passage précédent (Gatekeeper reste installé)"
  kubectl delete constraints --all *> $null
  kubectl delete constrainttemplate k8scampusimagetag k8scampusresources k8scampusnoprivileged --ignore-not-found
}

$sauvegarde = New-CopieCampus
Set-Location $App
Write-Etape "Fichiers de fin d'atelier 07 et fichiers de l'atelier 08"
Copy-Contenu $Fichiers $App
if ($sauvegarde -and (Test-Path "$sauvegarde\securite\MODELE-RBAC-NETPOL.md")) {
  Copy-Item "$sauvegarde\securite\MODELE-RBAC-NETPOL.md" securite\MODELE-RBAC-NETPOL.md -Force
  Write-Host '    ton MODELE-RBAC-NETPOL.md est repris de la sauvegarde'
}
New-Item -ItemType Directory -Force -Path securite\acces, securite\modele | Out-Null
if (-not (Test-Path securite\acces\db-password)) {
  $octets = New-Object byte[] 16
  [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($octets)
  Write-Texte securite\acces\db-password (-join ($octets | ForEach-Object { $_.ToString('x2') }))
}

Write-Etape 'Namespace campus en Pod Security restricted, identités, rôles et release durcie'
kubectl create namespace campus
kubectl label --overwrite ns campus pod-security.kubernetes.io/enforce=restricted pod-security.kubernetes.io/enforce-version=v1.30 pod-security.kubernetes.io/warn=restricted pod-security.kubernetes.io/warn-version=v1.30 pod-security.kubernetes.io/audit=restricted pod-security.kubernetes.io/audit-version=v1.30
kubectl apply -f securite\serviceaccounts.yaml -f securite\rbac-equipes.yaml
helm install campus campus-chart -n campus -f campus-chart\values-securise.yaml --set-file database.credentials.password=securite/acces/db-password
if ($LASTEXITCODE -ne 0) { Stop-Erreur 'échec du helm install' }
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
kubectl rollout status deploy/campus-backend -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s
Write-Etape 'NetworkPolicies de campus (refus par défaut, DNS, 3 flux)'
kubectl apply -f securite\netpol-campus.yaml

Write-Etape "Vérification de l'application"
if (-not (Test-AppCampus)) {
  Write-Host '    API pas encore prête : redémarrage du backend'
  kubectl rollout restart deploy/campus-backend -n campus
  kubectl rollout status deploy/campus-backend -n campus --timeout=300s
  if (-not (Test-AppCampus)) { Stop-Erreur "l'application ne répond pas. Lis : kubectl get pods -n campus" }
}
kubectl get networkpolicy -n campus
Write-Etape "Accès par l'Ingress Controller (NodePort 30080, hôte campus.local)"
Test-IngressCampus

Write-Host ''
Write-Etape "Environnement prêt pour l'atelier 08"
Write-Host '    Charge maintenant les variables du terminal : . .\scripts\starter\env.ps1'
Set-Location $DossierDepart
