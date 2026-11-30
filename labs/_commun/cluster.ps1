# ==============================================================================
# Bibliothèque commune « cluster » — version Windows PowerShell — à charger par « . »
# ------------------------------------------------------------------------------
# Chargée par scripts\starter\env.ps1 des ateliers 06 à 14. Le cluster est piloté
# à distance depuis ton poste, avec le kubeconfig de l'atelier 00 ($env:KUBECONFIG).
# Définit :
#   $env:APISERVER  adresse de l'API server (lue dans ton kubeconfig)
#   $env:CTRL_IP    IP publique de k8s-control (Elastic IP)
#   $env:NODE_IP    IP utilisée pour joindre l'Ingress Traefik (NodePort 30080) : CTRL_IP
#   campus_pf       accès à l'application par port-forward (http://localhost:8080)
#   campus_ingress  accès à l'application par l'Ingress (hôte campus.local)
# Commandes « sur k8s-control » : pas de SSH depuis le poste, mais un pod de débogage
# du nœud : kubectl debug node/k8s-control -it --profile=sysadmin --image=ubuntu:24.04 -- chroot /host bash
# ==============================================================================

if (-not $env:KUBECONFIG) {
  Write-Host '⚠️  KUBECONFIG est vide. Depuis la racine du dépôt de formation :' -ForegroundColor Yellow
  Write-Host '    $env:KUBECONFIG = "$PWD\labs\00-Installation-Cluster\terraform\kubeconfig.yaml"' -ForegroundColor Yellow
}

$env:APISERVER = kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}' 2>$null
$env:CTRL_IP = $env:APISERVER -replace '^https://([^:/]+).*$', '$1'
$env:NODE_IP = $env:CTRL_IP
# Raccourcis utilisables directement dans les commandes : $APISERVER, $CTRL_IP, $NODE_IP
$global:APISERVER = $env:APISERVER; $global:CTRL_IP = $env:CTRL_IP; $global:NODE_IP = $env:NODE_IP

# (Re)lance l'accès à l'application par port-forward ; à rappeler après chaque redéploiement
function global:campus_pf {
  Get-Job -Name campus-pf -ErrorAction SilentlyContinue | Remove-Job -Force
  Start-Job -Name campus-pf -ScriptBlock { kubectl port-forward svc/campus-frontend 8080:8080 -n campus } | Out-Null
  # Attendre que le tunnel réponde (15 s au plus)
  for ($i = 0; $i -lt 15; $i++) { curl.exe -s -o NUL -m 2 http://localhost:8080/; if ($LASTEXITCODE -eq 0) { break }; Start-Sleep 1 }
  $f = curl.exe -s -o NUL -w '%{http_code}' http://localhost:8080/
  $a = curl.exe -s -o NUL -w '%{http_code}' http://localhost:8080/api/departments
  Write-Host "frontend: $f  api: $a"
}

# Accès par l'Ingress Controller Traefik de l'atelier 00 (NodePort HTTP 30080, hôte campus.local)
function global:campus_ingress {
  $f = curl.exe -s -o NUL -m 10 -w '%{http_code}' -H 'Host: campus.local' "http://$($env:NODE_IP):30080/"
  $a = curl.exe -s -o NUL -m 10 -w '%{http_code}' -H 'Host: campus.local' "http://$($env:NODE_IP):30080/api/departments"
  Write-Host "ingress /: $f  ingress /api: $a"
}

Write-Host "API server : $env:APISERVER   control plane : $env:CTRL_IP"
Write-Host "Fonctions campus_pf (port-forward) et campus_ingress (Ingress, $($env:NODE_IP):30080) chargées."
