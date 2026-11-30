# ==============================================================================
# Outils du Module 4 — version Windows PowerShell (chargée par scripts\starter\env.ps1)
# ------------------------------------------------------------------------------
#   pf_loki, pf_prometheus, pf_alertmanager   ouvrent les port-forwards (3100, 9090, 9093)
#   logql '<requête>' [minutes] [limite]       lignes de logs Loki (par défaut : 30 min, 30 lignes)
#   logql_count '<requête métrique>'           résultat d'une requête métrique LogQL
#   promql '<requête>'                         résultat d'une requête PromQL
#   regles_campus                              état des règles d'alerte campus-securite
#   alertes                                    alertes campus et cluster dans Prometheus
#   alertes_am                                 les mêmes, vues par Alertmanager
#   code_http '<chemin>'                       code HTTP d'un chemin du frontend (localhost:8080)
#   attaque_rafale [secondes]                  simule un scanner de chemins (erreurs 404 et 400)
#   mdp_grafana                                affiche le mot de passe administrateur de Grafana
# ==============================================================================

function global:Start-PortForward([string]$Nom, [string]$Cible, [string]$Ports) {
  Get-Job -Name $Nom -ErrorAction SilentlyContinue | Remove-Job -Force
  Start-Job -Name $Nom -ScriptBlock { param($c, $p) kubectl port-forward -n monitoring $c $p } -ArgumentList $Cible, $Ports | Out-Null
  Start-Sleep 3
}
function global:pf_loki { Start-PortForward pf-loki svc/loki 3100:3100; curl.exe -s http://localhost:3100/ready; '' }
function global:pf_prometheus { Start-PortForward pf-prometheus svc/kube-prometheus-stack-prometheus 9090:9090; 'Prometheus : http://localhost:9090' }
function global:pf_alertmanager { Start-PortForward pf-alertmanager svc/kube-prometheus-stack-alertmanager 9093:9093; 'Alertmanager : http://localhost:9093' }

function global:_assure([string]$Port, [string]$Pf) {  # rouvre le port-forward s'il est tombé
  curl.exe -s -o NUL --max-time 2 "http://localhost:$Port/"; if ($LASTEXITCODE -ne 0) { & $Pf | Out-Null }
}
function global:logql([string]$Requete, [int]$Minutes = 30, [int]$Limite = 30) {
  _assure 3100 pf_loki
  $fin = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds(); $debut = $fin - 60 * $Minutes
  $r = Invoke-RestMethod -Uri 'http://localhost:3100/loki/api/v1/query_range' -Body @{
    query = $Requete; start = "${debut}000000000"; end = "${fin}000000000"; limit = $Limite; direction = 'forward' }
  foreach ($flux in $r.data.result) {
    $source = $flux.stream.pod; if (-not $source) { $source = $flux.stream.rule }; if (-not $source) { $source = '-' }
    foreach ($v in $flux.values) { "$source | $($v[1])" }
  }
}
function global:logql_count([string]$Requete) {
  _assure 3100 pf_loki
  $t = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
  $r = Invoke-RestMethod -Uri 'http://localhost:3100/loki/api/v1/query' -Body @{ query = $Requete; time = "${t}000000000" }
  foreach ($x in $r.data.result) { "$($x.metric | ConvertTo-Json -Compress) => $($x.value[1])" }
}
function global:promql([string]$Requete) {
  _assure 9090 pf_prometheus
  $r = Invoke-RestMethod -Uri 'http://localhost:9090/api/v1/query' -Body @{ query = $Requete }
  foreach ($x in $r.data.result) {
    $m = $x.metric | Select-Object -Property * -ExcludeProperty __name__
    "$($m | ConvertTo-Json -Compress) => $($x.value[1])"
  }
}
function global:regles_campus {
  _assure 9090 pf_prometheus
  $r = Invoke-RestMethod -Uri 'http://localhost:9090/api/v1/rules'
  ($r.data.groups | Where-Object name -eq 'campus-securite').rules | ForEach-Object { "$($_.name) : $($_.health)" }
}
function global:alertes {
  _assure 9090 pf_prometheus
  $r = Invoke-RestMethod -Uri 'http://localhost:9090/api/v1/alerts'
  $r.data.alerts | Where-Object { $_.labels.alertname -match '^(Campus|Cluster)' } |
    ForEach-Object { $s = [Text.Encoding]::UTF8.GetString([Text.Encoding]::GetEncoding(28591).GetBytes($_.annotations.summary)); "$($_.labels.alertname)`t$($_.state)`t$s" }
}
function global:alertes_am {
  _assure 9093 pf_alertmanager
  $r = Invoke-RestMethod -Uri 'http://localhost:9093/api/v2/alerts'
  $r | Where-Object { $_.labels.alertname -match '^(Campus|Cluster)' } | ForEach-Object { "$($_.labels.alertname)`t$($_.status.state)" }
}
function global:code_http([string]$Chemin) {
  $code = curl.exe -s -o NUL -w '%{http_code}' "http://localhost:8080$Chemin"
  '{0,-22} {1}' -f $Chemin, $code
}
function global:attaque_rafale([int]$Secondes = 90) {
  $fin = (Get-Date).AddSeconds($Secondes); $n = 0
  while ((Get-Date) -lt $fin) {
    curl.exe -s -o NUL "http://localhost:8080/api/admin/$(Get-Random)"
    curl.exe -s -o NUL -X POST http://localhost:8080/api/applications -H 'Content-Type: application/json' -d '{}'
    $n += 2; Start-Sleep -Milliseconds 200
  }
  "$n requêtes d'attaque envoyées en $Secondes s"
}
function global:mdp_grafana {
  $b64 = kubectl get secret kube-prometheus-stack-grafana -n monitoring -o jsonpath='{.data.admin-password}'
  [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b64))
}
Write-Host 'Fonctions pf_loki, pf_prometheus, pf_alertmanager, logql, logql_count, promql, regles_campus, alertes, alertes_am, code_http, attaque_rafale, mdp_grafana chargées.'

# --- Falco (atelier 11) ---
function global:regles_falco {  # règles maison chargées, et erreurs éventuelles
  kubectl logs -n falco -l app.kubernetes.io/name=falco -c falco --tail=-1 --max-log-requests=5 | Select-String -Pattern 'campus-rules|error' | Select-Object -First 5
}
function global:surveiller_falco {  # flux des alertes Falco qui concernent campus (Ctrl+C pour arrêter)
  kubectl logs -n falco -l app.kubernetes.io/name=falco -c falco -f --max-log-requests=5 | ForEach-Object {
    if ($_ -like '{*') {
      $a = $_ | ConvertFrom-Json
      if ($a.output_fields.'k8s.ns.name' -eq 'campus') { "{0}`t{1}`t{2}`t{3}" -f $a.time.Substring(11, 8), $a.priority, $a.rule, $a.output_fields.'k8s.pod.name' }
    }
  }
}
Write-Host 'Fonctions regles_falco et surveiller_falco chargées.'
