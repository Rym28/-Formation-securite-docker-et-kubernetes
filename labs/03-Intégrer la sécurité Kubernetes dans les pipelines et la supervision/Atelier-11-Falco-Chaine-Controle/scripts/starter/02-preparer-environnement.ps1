# ==============================================================================
# Atelier 11 — Préparer le point de départ (Windows PowerShell)
# Recrée l'état de fin de l'atelier 10, sans supposer qu'il a été fait :
#   - copie fraîche de campus-app dans $HOME\campus-app (ton travail est sauvegardé),
#     avec le chart durci (ateliers 08-09) et securite\module4 (outils, valeurs,
#     manifests, Terraform) ;
#   - contraintes Gatekeeper et Falco d'un passage précédent retirés ;
#   - campus-app d'ORIGINE dans campus ; Loki, kube-prometheus-stack, event-exporter,
#     ServiceMonitor et règles d'alerte installés ou mis à jour ;
#   - audit de l'API server activé sur k8s-control (pod de débogage du nœud),
#     sauf avec -SansAudit.
# Relançable. Usage (dossier de l'atelier) : .\scripts\starter\02-preparer-environnement.ps1 [-SansAudit]
# ==============================================================================
param([switch]$SansAudit)
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')
$Fichiers = Join-Path $PSScriptRoot 'fichiers'

Write-Etape 'Accès au cluster'
kubectl get nodes *> $null
if ($LASTEXITCODE -ne 0) { Stop-Erreur "kubectl ne joint pas le cluster : lance d'abord 01-installer-prerequis.ps1." }
Test-Calico

New-CopieCampus | Out-Null
Set-Location $App
Write-Etape 'Chart durci (ateliers 08-09) et dossier securite\module4'
New-Item -ItemType Directory -Force -Path securite\origine, securite\module4 | Out-Null
Copy-Item -Recurse campus-chart securite\origine\campus-chart
Copy-Contenu (Join-Path $Fichiers 'campus-chart') campus-chart
Copy-Contenu (Join-Path $Fichiers 'module4') securite\module4

Write-Etape "Contrôles d'admission et Falco d'un passage précédent retirés"
Get-Job -Name 'pf-*', 'campus-pf' -ErrorAction SilentlyContinue | Remove-Job -Force
kubectl get crd constrainttemplates.templates.gatekeeper.sh *> $null
# Les templates aussi : leur suppression emporte les contraintes, même quand le cache de kubectl
# ne connaît pas encore la catégorie « constraints » (types recréés par un passage précédent)
if ($LASTEXITCODE -eq 0) {
  kubectl delete constraints --all *> $null
  kubectl delete constrainttemplate k8scampusimagetag k8scampusresources k8scampusnoprivileged --ignore-not-found *> $null
}
helm status falco -n falco *> $null
if ($LASTEXITCODE -eq 0) { helm uninstall falco -n falco }
kubectl delete ns falco --ignore-not-found --wait=true
kubectl delete prometheusrule -n campus --all --ignore-not-found *> $null

Write-Etape "campus-app d'origine dans campus (sans surcouche ni label Pod Security)"
helm uninstall campus -n campus *> $null
kubectl delete ns campus --ignore-not-found --wait=true
helm install campus securite\origine\campus-chart -n campus --create-namespace --set ingress.enabled=false
if ($LASTEXITCODE -ne 0) { Stop-Erreur 'échec du helm install' }
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
kubectl rollout status deploy/campus-backend -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s

Write-Etape "Loki 2.10.2 et kube-prometheus-stack 92.14.1 (état de fin de l'atelier 10)"
helm upgrade --install loki grafana/loki-stack --version 2.10.2 --namespace monitoring --create-namespace -f securite\module4\loki-values.yaml --wait --timeout 5m
$mdp = kubectl -n monitoring get secret kube-prometheus-stack-grafana -o jsonpath='{.data.admin-password}' 2>$null
if ($mdp) { $mdp = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($mdp)) }
else { $mdp = -join ((48..57) + (65..90) + (97..122) | Get-Random -Count 24 | ForEach-Object { [char]$_ }) }
helm upgrade --install kube-prometheus-stack prometheus-community/kube-prometheus-stack --version 92.14.1 --namespace monitoring -f securite\module4\kps-values.yaml --set grafana.adminPassword=$mdp --wait --timeout 10m
Remove-Variable mdp
Write-Etape "event-exporter, ServiceMonitor et règles d'alerte campus"
kubectl apply -f securite\module4\event-exporter.yaml -f securite\module4\campus-servicemonitor.yaml -f securite\module4\campus-alertes.yaml
kubectl rollout status deploy/event-exporter -n monitoring --timeout=120s

Write-Etape "Audit de l'API server"
$commande = kubectl -n kube-system get pods -l component=kube-apiserver -o jsonpath='{.items[0].spec.containers[0].command}'
if ($SansAudit) { Write-Host '    -SansAudit : non modifié' }
elseif ($commande -match 'audit-policy-file') { Write-Host '    déjà actif' }
else {
  $script = (Get-Content -Raw -Encoding UTF8 (Join-Path $Fichiers 'audit\activer-audit.sh')).Replace('@POLITIQUE@', (Get-Content -Raw -Encoding UTF8 (Join-Path $Fichiers 'audit\policy.yaml')).TrimEnd())
  Invoke-ScriptNoeud $script 90
  Start-Sleep 20
  if (Wait-Api) { Write-Ok "API server revenu" } else { Stop-Erreur "l'API server ne revient pas : préviens le formateur" }
}
Write-Etape 'Attente de la pile de supervision'
kubectl wait --for=condition=Ready pods --all -n monitoring --timeout=240s *> $null

Write-Etape 'Vérification'
if (-not (Select-String -Path campus-chart\templates\postgres.yaml -Pattern 'required' -Quiet)) { Stop-Erreur 'chart durci absent' }
if ((Select-String -Path campus-chart\templates\networkpolicy.yaml -Pattern '^kind:').Count -ne 7) { Stop-Erreur 'le chart durci devrait contenir 7 NetworkPolicies' }
if (-not ((kubectl exec -n campus deploy/campus-backend -- id) -match 'uid=0')) { Stop-Erreur "le backend devrait tourner en root (version d'origine)" }
kubectl get servicemonitor campus-backend -n campus *> $null
if ($LASTEXITCODE -ne 0) { Stop-Erreur 'ServiceMonitor campus absent' }
helm list -A
$commande = kubectl -n kube-system get pods -l component=kube-apiserver -o jsonpath='{.items[0].spec.containers[0].command}'
if ($commande -match 'audit-policy-file') { Write-Host "    info : audit de l'API server actif" } else { Write-Host "    info : audit de l'API server inactif" }

Write-Host ''
Write-Etape "Environnement prêt pour l'atelier 11"
Write-Host '    Charge maintenant les variables du terminal : . .\scripts\starter\env.ps1'
Set-Location $DossierDepart
