# ==============================================================================
# Atelier fil rouge du Module 4 — Préparer le point de départ (Windows PowerShell)
# Recrée l'état de fin de l'atelier 11 (exercices 1 à 3), sans supposer qu'il a été fait :
#   - copie fraîche de campus-app dans $HOME\campus-app (ton travail est sauvegardé, et tes
#     manifests de securite\module4 sont repris), avec le chart durci et securite\module4
#     (outils, valeurs, Terraform corrigé, politiques, pipeline naïf et gabarit du livrable) ;
#     ton dépôt $HOME\campus-devsecops n'est pas touché ;
#   - contraintes Gatekeeper d'un passage précédent retirées ;
#   - supervision de l'atelier 10 : Loki, kube-prometheus-stack, event-exporter, ServiceMonitor,
#     règles d'alerte, audit de l'API server (sauf avec -SansAudit) ;
#   - Falco 9.2.1 et Falcosidekick, et une première alerte campus routée vers Loki ;
#   - campus-app avec le chart durci, un mot de passe aléatoire et l'Ingress activé.
# Relançable. Usage (dossier de l'atelier) : .\scripts\starter\02-preparer-environnement.ps1 [-SansAudit]
# ==============================================================================
param([switch]$SansAudit)
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\starter.ps1')
$Fichiers = Join-Path $PSScriptRoot 'fichiers'

Write-Etape 'Accès au cluster'
kubectl get nodes *> $null
if ($LASTEXITCODE -ne 0) { Stop-Erreur "kubectl ne joint pas le cluster : lance d'abord 01-installer-prerequis.ps1." }
Test-Calico

$sauvegarde = New-CopieCampus
Set-Location $App
Write-Etape 'Chart durci (ateliers 08-09) et dossier securite\module4'
New-Item -ItemType Directory -Force -Path securite\origine, securite\module4 | Out-Null
Copy-Item -Recurse campus-chart securite\origine\campus-chart
Copy-Contenu (Join-Path $Fichiers 'campus-chart') campus-chart
Copy-Contenu (Join-Path $Fichiers 'module4') securite\module4
# Tes propres manifests (identité CI, règle d'alerte…) sont repris, sans écraser les fichiers fournis
if ($sauvegarde -and (Test-Path "$sauvegarde\securite\module4")) {
  Get-ChildItem -File "$sauvegarde\securite\module4" | Where-Object { -not (Test-Path (Join-Path 'securite\module4' $_.Name)) } | ForEach-Object {
    Copy-Item $_.FullName securite\module4\
    Write-Host "    repris de la sauvegarde : securite\module4\$($_.Name)"
  }
}

Write-Etape "Contrôles d'admission d'un passage précédent retirés"
Get-Job -Name 'pf-*', 'campus-pf' -ErrorAction SilentlyContinue | Remove-Job -Force
kubectl get crd constrainttemplates.templates.gatekeeper.sh *> $null
# Les templates aussi : leur suppression emporte les contraintes, même quand le cache de kubectl
# ne connaît pas encore la catégorie « constraints » (types recréés par un passage précédent)
if ($LASTEXITCODE -eq 0) {
  kubectl delete constraints --all *> $null
  kubectl delete constrainttemplate k8scampusimagetag k8scampusresources k8scampusnoprivileged --ignore-not-found *> $null
}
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

Write-Etape 'Falco 9.2.1 et Falcosidekick (atelier 11, exercice 1)'
helm upgrade --install falco falcosecurity/falco --version 9.2.1 --namespace falco --create-namespace -f securite\module4\falco-values.yaml --wait --timeout 10m
# Le driver eBPF peut faire redémarrer un pod Falco une fois : on attend tout le DaemonSet
kubectl rollout status daemonset/falco -n falco --timeout=5m
if ($LASTEXITCODE -ne 0) { Stop-Erreur "Falco n'est pas prêt sur tous les nœuds. Lis : kubectl get pods -n falco" }

Write-Etape 'Une première alerte Falco campus routée vers Loki (atelier 11, exercice 2)'
# Lecture de /etc/shadow dans le backend d'origine (root) : règle « Read sensitive file untrusted »
$requete = [uri]::EscapeDataString('sum(count_over_time({source="syscall"} |= "campus" [6h]))')
$n = 0
for ($i = 0; $i -lt 12 -and $n -lt 1; $i++) {
  if ($i % 4 -eq 0) { kubectl exec -n campus deploy/campus-backend -- cat /etc/shadow *> $null }
  Start-Sleep 10
  $reponse = kubectl get --raw "/api/v1/namespaces/monitoring/services/loki:3100/proxy/loki/api/v1/query?query=$requete" 2>$null
  if ($reponse) { try { $n = [int](($reponse | ConvertFrom-Json).data.result[0].value[1]) } catch { $n = 0 } }
}
if ($n -ge 1) { Write-Ok "$n alerte(s) Falco campus dans Loki" }
else { Write-Host '    ⚠️  aucune alerte campus dans Loki pour le moment : Falco ou Falcosidekick ne routent pas encore (C11 sera KO).' -ForegroundColor Yellow }

Write-Etape 'Chart durci, mot de passe aléatoire et Ingress (atelier 11, exercice 3)'
# Mot de passe aléatoire de la base, écrit dans aucun fichier
$PG_PASS = -join ((48..57) + (65..90) + (97..122) | Get-Random -Count 24 | ForEach-Object { [char]$_ })
helm upgrade campus campus-chart -n campus -f campus-chart\values-securise.yaml --set database.credentials.password=$PG_PASS --set ingress.enabled=true
if ($LASTEXITCODE -ne 0) { Stop-Erreur 'échec du helm upgrade avec le chart durci' }
Remove-Variable PG_PASS
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
kubectl rollout status deploy/campus-backend -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s

Write-Etape 'Vérification'
if (-not (Select-String -Path campus-chart\templates\postgres.yaml -Pattern 'required' -Quiet)) { Stop-Erreur 'chart durci absent' }
if ((Select-String -Path campus-chart\templates\networkpolicy.yaml -Pattern '^kind:').Count -ne 7) { Stop-Erreur 'le chart durci devrait contenir 7 NetworkPolicies' }
if (-not ((kubectl exec -n campus deploy/campus-backend -- id) -match 'uid=10001')) { Stop-Erreur 'le backend devrait tourner en non-root (chart durci)' }
kubectl get servicemonitor campus-backend -n campus *> $null
if ($LASTEXITCODE -ne 0) { Stop-Erreur 'ServiceMonitor campus absent' }
if (-not (Test-AppCampus)) { Stop-Erreur "l'application ne répond pas. Lis : kubectl get pods -n campus" }
Test-IngressCampus
helm list -A
$commande = kubectl -n kube-system get pods -l component=kube-apiserver -o jsonpath='{.items[0].spec.containers[0].command}'
if ($commande -match 'audit-policy-file') { Write-Host "    info : audit de l'API server actif" } else { Write-Host "    info : audit de l'API server inactif" }

Write-Host ''
Write-Etape "Environnement prêt pour l'atelier fil rouge du Module 4"
Write-Host '    Charge maintenant les variables du terminal : . .\scripts\starter\env.ps1'
Set-Location $DossierDepart
