# ==============================================================================
# Outils du Module 5 (ateliers 13 et 14) — Windows PowerShell — chargés par env.ps1
# Ouvre ce fichier dans VS Code : chaque fonction regroupe quelques commandes
# kubectl / helm / trivy que tu connais déjà, pour garder les mêmes commandes qu'en Bash.
# Les résultats sont rangés dans ~/campus-app/securite/module5/.
# ------------------------------------------------------------------------------
#   deployer_campus [options helm]    helm upgrade campus avec les 3 surcouches + mot de passe
#   inventaire_images                 image et digest de chaque conteneur de campus (inventaire.txt)
#   scanner_images                    scan Trivy de chaque image de campus, compteurs (cve-avant.txt)
#   top_cve                           10 CVE CRITICAL/HIGH corrigeables de l'image la plus touchée
#   digest_campus <app>               digest de l'image exécutée par un composant (campus-backend…)
#   ecrire_digests [tag_postgres]     écrit campus-chart/values-digests.yaml (images par digest)
#   sonde_dispo <nom>                 sonde de disponibilité de l'API (2 req/s) en arrière-plan
#   bilan_sonde <nom>                 arrête la sonde et compte les réponses par code HTTP
#   candidature_temoin, compter_temoin   crée / compte la candidature « Temoin Module5 »
#   cible_postgres                    dernier correctif de postgres:16-alpine, avec son digest
#   noeud_postgres, noeud_maintenance worker de PostgreSQL / worker à mettre en maintenance
#   lancer_sonde_noeud <nœud>         pod « sonde » dans autre-equipe, épinglé sur ce nœud
#   bilan_sonde_noeud                 codes HTTP vus par ce pod « sonde »
# Atelier 14 :
#   kube_bench <nom>                  job kube-bench-<nom> lancé depuis le CronJob, rapport kube-bench-<nom>.txt
#   fails_kube_bench <nom>            contrôles [FAIL] de ce rapport
#   profilage                         option --profiling des pods kube-scheduler et kube-controller-manager
#   bench_conteneur <nom>             Docker Bench (section 5) sur campus-pg-audit, journal docker-bench-<nom>.log
#   bench_demon                       Docker Bench sur la configuration du démon Docker (section 2)
#   comparer_charts                   échecs HIGH/CRITICAL de trivy config : chart d'origine / chart durci
# ==============================================================================
$global:M5 = Join-Path $HOME 'campus-app\securite\module5'
# Racine du dépôt de formation (contient campus-app/ tel que livré)
$global:FORMATION = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

function global:deployer_campus {
  # helm upgrade avec values-securise + values-resilience (+ values-digests s'il existe)
  $app = Join-Path $HOME 'campus-app'
  $f = @('-f', "$app\campus-chart\values-securise.yaml", '-f', "$app\campus-chart\values-resilience.yaml")
  if (Test-Path "$app\campus-chart\values-digests.yaml") { $f += '-f', "$app\campus-chart\values-digests.yaml" }
  $mdp = (Get-Content -Raw "$app\securite\acces\db-password").Trim()
  helm upgrade campus "$app\campus-chart" -n campus @f --set "database.credentials.password=$mdp" @args
}
function global:inventaire_images {
  $p = kubectl get pods -n campus -o json | ConvertFrom-Json
  $l = $p.items | ForEach-Object { $_.status.containerStatuses } | ForEach-Object { "$($_.image)  ->  $($_.imageID)" } | Sort-Object -Unique
  $l | Set-Content -Encoding utf8 (Join-Path $global:M5 'inventaire.txt'); $l
}
function global:scanner_images {
  $dossier = Join-Path $global:M5 'trivy'; New-Item -ItemType Directory -Force -Path $dossier | Out-Null
  $images = (kubectl get pods -n campus -o json | ConvertFrom-Json).items | ForEach-Object { $_.spec.containers.image } | Sort-Object -Unique
  $l = foreach ($img in $images) {
    $f = Join-Path $dossier (($img -replace '[/:@]', '_') + '.json')
    trivy image --quiet --scanners vuln --format json --output $f $img
    $v = @((Get-Content -Raw $f | ConvertFrom-Json).Results | ForEach-Object { $_.Vulnerabilities } | Where-Object { $_ })
    $c = @($v | Where-Object Severity -eq 'CRITICAL').Count; $h = @($v | Where-Object Severity -eq 'HIGH').Count
    $k = @($v | Where-Object { $_.Severity -in 'CRITICAL', 'HIGH' -and $_.FixedVersion }).Count
    '{0,-40} CRITICAL={1,-4} HIGH={2,-4} corrigeables={3}' -f $img, $c, $h, $k
  }
  $l | Set-Content -Encoding utf8 (Join-Path $global:M5 'cve-avant.txt'); $l
}
function global:top_cve {
  $f = Get-ChildItem (Join-Path $global:M5 'trivy\*.json') | Sort-Object Length -Descending | Select-Object -First 1
  "Rapport : $($f.Name)"
  (Get-Content -Raw $f.FullName | ConvertFrom-Json).Results | ForEach-Object { $_.Vulnerabilities } |
    Where-Object { $_ -and $_.Severity -in 'CRITICAL', 'HIGH' -and $_.FixedVersion } |
    ForEach-Object { [pscustomobject]@{ CVE = $_.VulnerabilityID; Severite = $_.Severity; CVSS = [double]($_.CVSS.nvd.V3Score | Select-Object -First 1); Paquet = $_.PkgName; Installee = $_.InstalledVersion; Corrigee = $_.FixedVersion } } |
    Sort-Object CVSS -Descending | Select-Object -First 10 | Format-Table -AutoSize
}
function global:digest_campus([string]$App) {
  (kubectl get pods -n campus -l app.kubernetes.io/name=$App -o jsonpath='{.items[0].status.containerStatuses[0].imageID}') -replace '.*@', ''
}
function global:ecrire_digests([string]$TagPostgres = '') {
  # Sans argument : backend seul (exercice 2) ; avec un tag postgres : les trois images
  $l = @('# Épinglage par digest — atelier 13 (s''ajoute à values-securise.yaml et values-resilience.yaml)')
  if ($TagPostgres) { $l += 'database:', '  image:', "    tag: `"$TagPostgres`"" }
  $l += 'backend:', '  image:', "    tag: `"backend-1.0.0@$(digest_campus campus-backend)`""
  if ($TagPostgres) { $l += 'frontend:', '  image:', "    tag: `"frontend-1.0.0@$(digest_campus campus-frontend)`"" }
  $f = Join-Path $HOME 'campus-app\campus-chart\values-digests.yaml'
  [IO.File]::WriteAllText($f, (($l -join "`n") + "`n"), (New-Object Text.UTF8Encoding $false))
  Get-Content -Encoding UTF8 $f
}
function global:sonde_dispo([string]$Nom) {
  Get-Job -Name "sonde-$Nom" -ErrorAction SilentlyContinue | Remove-Job -Force
  Start-Job -Name "sonde-$Nom" -ScriptBlock {
    $fin = (Get-Date).AddMinutes(10)
    while ((Get-Date) -lt $fin) { curl.exe -s -o NUL -w '%{http_code}' --max-time 2 http://localhost:8080/api/dashboard; ''; Start-Sleep -Milliseconds 500 }
  } | Out-Null
  "sonde $Nom lancée (2 requêtes/s sur /api/dashboard, 10 min au plus)"
}
function global:bilan_sonde([string]$Nom) {
  Stop-Job -Name "sonde-$Nom"
  $codes = Receive-Job -Name "sonde-$Nom" | Where-Object { $_ }
  $codes | Set-Content -Encoding utf8 (Join-Path $global:M5 "dispo-$Nom.log")
  $codes | Group-Object | ForEach-Object { '{0,5} x HTTP {1}' -f $_.Count, $_.Name }
}
function global:candidature_temoin {
  $offre = ((curl.exe -s http://localhost:8080/api/internships | ConvertFrom-Json) | Where-Object status -eq 'PUBLISHED' | Select-Object -First 1).id
  $corps = @{ studentName = 'Temoin Module5'; studentEmail = 'temoin.module5@example.com'; track = 'securite'; notes = 'candidature avant mise a jour'; offerId = $offre } | ConvertTo-Json -Compress
  $r = Invoke-RestMethod -Method Post -Uri http://localhost:8080/api/applications -ContentType 'application/json' -Body $corps
  "candidature $($r.id) créée : $($r.studentName)"
}
function global:compter_temoin { "candidatures témoin : " + @((curl.exe -s http://localhost:8080/api/applications | ConvertFrom-Json) | Where-Object studentName -eq 'Temoin Module5').Count }
function global:cible_postgres {
  $patch = (docker run --rm postgres:16-alpine postgres --version).Split(' ')[2]
  docker pull -q "postgres:$patch-alpine" | Out-Null
  $ref = docker inspect --format '{{index .RepoDigests 0}}' "postgres:$patch-alpine"
  "$patch-alpine@$($ref.Split('@')[1])"
}
function global:noeud_postgres { kubectl get pod -n campus -l app.kubernetes.io/name=campus-postgres -o jsonpath='{.items[0].spec.nodeName}' }
function global:noeud_maintenance {
  $pg = noeud_postgres
  (kubectl get nodes -l '!node-role.kubernetes.io/control-plane' -o jsonpath='{.items[*].metadata.name}') -split ' ' | Where-Object { $_ -and $_ -ne $pg } | Select-Object -First 1
}
function global:lancer_sonde_noeud([string]$Noeud) {
  $yaml = @"
apiVersion: v1
kind: Pod
metadata: {name: sonde, namespace: autre-equipe, labels: {run: sonde}}
spec:
  nodeName: $Noeud
  restartPolicy: Never
  containers:
    - name: sonde
      image: curlimages/curl:8.11.0
      command: ["sh", "-c", "for i in `$(seq 1 360); do curl -s -o /dev/null -w '%{http_code}\n' --max-time 2 http://campus-frontend.campus:8080/api/dashboard; sleep 0.5; done"]
"@
  $yaml | kubectl apply -f -
}
function global:bilan_sonde_noeud {
  kubectl logs sonde -n autre-equipe | Where-Object { $_ } | Group-Object | ForEach-Object { '{0,5} x HTTP {1}' -f $_.Count, $_.Name }
}

# --- Atelier 14 ---
function global:kube_bench([string]$Nom) {
  kubectl delete job "kube-bench-$Nom" -n audit --ignore-not-found | Out-Null
  kubectl create job "kube-bench-$Nom" --from=cronjob/kube-bench-hebdo -n audit
  kubectl wait --for=condition=complete "job/kube-bench-$Nom" -n audit --timeout=180s | Out-Null
  $f = Join-Path $global:M5 "kube-bench-$Nom.txt"
  kubectl logs -n audit "job/kube-bench-$Nom" | Set-Content -Encoding utf8 $f
  Select-String -Path $f -Pattern '== Summary total ==' -Context 0, 4 | ForEach-Object { $_.Line; $_.Context.PostContext }
}
function global:fails_kube_bench([string]$Nom) {
  Select-String -Path (Join-Path $global:M5 "kube-bench-$Nom.txt") -Pattern '^\[FAIL\]' | ForEach-Object Line
}
function global:profilage {
  foreach ($c in 'kube-scheduler', 'kube-controller-manager') {
    $cmd = kubectl get pod -n kube-system -l component=$c -o jsonpath='{.items[0].spec.containers[0].command}'
    $opt = ($cmd -split '[,\[\]"]' | Where-Object { $_ -like '--profiling*' }) -join ' '
    if (-not $opt) { $opt = '(absente : profilage actif par défaut)' }
    '{0,-25} {1}' -f $c, $opt
  }
}
function global:Invoke-DockerBench {
  docker run --rm --net host --pid host --userns host --cap-add audit_control -v /var/run/docker.sock:/var/run/docker.sock:ro -v /etc:/etc:ro -v "$($global:M5):/sortie" formation/docker-bench-security:1.6.0 @args
}
function global:bench_conteneur([string]$Nom) {
  # Docker Bench ajoute au journal existant : on repart d'un journal vide
  Remove-Item (Join-Path $global:M5 "docker-bench-$Nom.log") -ErrorAction SilentlyContinue
  Invoke-DockerBench -c container_runtime -i campus-pg-audit -l "/sortie/docker-bench-$Nom.log" *> $null
  $warn = Get-Content (Join-Path $global:M5 "docker-bench-$Nom.log") | ForEach-Object { $_ -replace '\x1b\[[0-9;]*m', '' } | Where-Object { $_ -match '^\[WARN\] \d' }
  $warn; "=> $(@($warn).Count) contrôles en WARN"
}
function global:bench_demon {
  Invoke-DockerBench -c docker_daemon_configuration 2>$null | ForEach-Object { $_ -replace '\x1b\[[0-9;]*m', '' } | Where-Object { $_ -match '^\[WARN\] \d' }
}
function global:Get-EchecsChart([string]$Chart, [string[]]$Valeurs) {
  $v = foreach ($x in $Valeurs) { '--helm-values', $x }
  $r = trivy config --quiet --severity HIGH,CRITICAL --format json @v $Chart | ConvertFrom-Json
  @($r.Results | ForEach-Object { $_.Misconfigurations } | Where-Object { $_ -and $_.Status -eq 'FAIL' })
}
function global:comparer_charts {
  $c = Join-Path $HOME 'campus-app\campus-chart'
  $origine = Get-EchecsChart (Join-Path $global:FORMATION 'campus-app\campus-chart') @()
  $durci = Get-EchecsChart $c @("$c\values-securise.yaml", "$c\values-resilience.yaml", "$c\values-digests.yaml")
  "Chart d'origine : $($origine.Count) échecs HIGH/CRITICAL"
  "Chart durci     : $($durci.Count) échecs HIGH/CRITICAL"
  $durci | ForEach-Object { '  {0,-9} {1,-11} {2}' -f $_.Severity, $_.ID, $_.Title } | Sort-Object -Unique
}
Write-Host 'Outils du Module 5 chargés : deployer_campus, inventaire_images, scanner_images, top_cve, ecrire_digests, sonde_dispo, bilan_sonde…'
