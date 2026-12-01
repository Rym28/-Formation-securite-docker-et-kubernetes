# ==============================================================================
# Bibliothèque commune des starters — version Windows PowerShell (5.1 et 7)
# ------------------------------------------------------------------------------
# Chargée par les scripts scripts/starter/*.ps1 de chaque atelier :
#   . "$PSScriptRoot\..\..\..\..\labs\_commun\starter.ps1"   (via Import-Starter)
# Outils installés dans $HOME\.formation-securite\bin (versions épinglées,
# empreinte SHA-256 vérifiée), dossier ajouté au PATH de l'utilisateur.
# Les fichiers modifiés sont réécrits en UTF-8 sans BOM et en fins de ligne LF.
# ==============================================================================
# Windows PowerShell 5.1 transforme en erreur bloquante tout texte écrit sur stderr par une
# commande native (docker, kubectl…) quand $ErrorActionPreference vaut Stop : on garde
# Continue pour les commandes natives (jugées sur $LASTEXITCODE) et Stop pour les cmdlets.
$ErrorActionPreference = 'Continue'
$PSDefaultParameterValues['*:ErrorAction'] = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$script:Formation = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path   # racine du dépôt (labs\_commun\..\..)
$script:Formation = Split-Path -Parent $script:Formation
$script:SourceApp = Join-Path $script:Formation 'campus-app'
$script:App = Join-Path $HOME 'campus-app'
$script:Bin = Join-Path $HOME '.formation-securite\bin'
$script:Manque = $false
# Dossier d'où le script est lancé : il y revient à la fin (et en cas d'erreur), car un .ps1
# lancé par .\script.ps1 partage le dossier courant de ton terminal
$script:DossierDepart = (Get-Location).Path
# Outils déjà installés par un atelier précédent : visibles dès le chargement de la bibliothèque
if ((Test-Path $script:Bin) -and (($env:Path -split ';') -notcontains $script:Bin)) { $env:Path = $script:Bin + ';' + $env:Path }

function Write-Etape([string]$Texte) { Write-Host "==> $Texte" }
function Write-Ok([string]$Texte) { Write-Host "    ok : $Texte" }
function Stop-Erreur([string]$Texte) { Write-Host "ERREUR : $Texte" -ForegroundColor Red; Set-Location $script:DossierDepart; exit 1 }

function Test-Outil([string]$Commande, [string]$Origine) {
  if (Get-Command $Commande -ErrorAction SilentlyContinue) { Write-Ok $Commande }
  else { Write-Host "    MANQUANT : $Commande ($Origine)" -ForegroundColor Red; $script:Manque = $true }
}

# Outils de base du poste (atelier 00, « Prérequis logiciels ») et démon Docker
function Test-PrerequisBase([switch]$Kubernetes) {
  Write-Etape 'Outils de base du poste'
  Test-Outil docker 'Docker Desktop'
  Test-Outil git 'winget install Git.Git'
  Test-Outil jq 'winget install jqlang.jq'
  Test-Outil curl.exe 'fourni par Windows 10 et plus'
  if ($Kubernetes) {
    Test-Outil kubectl 'winget install Kubernetes.kubectl'
    Test-Outil helm 'winget install Helm.Helm'
  }
  Write-Etape 'Docker Compose et démon Docker'
  docker compose version *> $null
  if ($LASTEXITCODE -eq 0) { Write-Ok "docker compose $(docker compose version --short)" }
  else { Write-Host '    MANQUANT : docker compose (fourni par Docker Desktop)' -ForegroundColor Red; $script:Manque = $true }
  docker info *> $null
  if ($LASTEXITCODE -eq 0) { Write-Ok "démon Docker $(docker version --format '{{.Server.Version}}')" }
  else { Write-Host '    ERREUR : démon Docker injoignable : démarre Docker Desktop et attends « Engine running ».' -ForegroundColor Red; $script:Manque = $true }
  if ($Kubernetes) {
    if (-not $env:KUBECONFIG) {
      Write-Host '    ERREUR : KUBECONFIG est vide. Depuis la racine du dépôt :' -ForegroundColor Red
      Write-Host '             $env:KUBECONFIG = "$PWD\labs\00-Installation-Cluster\terraform\kubeconfig.yaml"' -ForegroundColor Red
      $script:Manque = $true
    } else {
      kubectl get nodes *> $null
      if ($LASTEXITCODE -eq 0) { Write-Ok 'cluster joignable (kubectl get nodes)' }
      else { Write-Host '    ERREUR : cluster injoignable : vérifie KUBECONFIG et que le Learner Lab est démarré (atelier 00).' -ForegroundColor Red; $script:Manque = $true }
    }
  }
  if ($script:Manque) { Stop-Erreur 'prérequis incomplets : installe ce qui manque (atelier 00, « Prérequis logiciels »), puis relance ce script.' }
}

function Test-EspaceDisque([int]$MinGo = 8) {
  Write-Etape 'Espace disque'
  $libre = [math]::Floor((Get-PSDrive -Name ($env:SystemDrive.TrimEnd(':'))).Free / 1GB)
  if ($libre -lt $MinGo) { Write-Host "    ATTENTION : $libre Go libres ; prévois au moins $MinGo Go (docker system prune pour libérer)." -ForegroundColor Yellow }
  else { Write-Ok "$libre Go libres" }
}

# Ajoute $HOME\.formation-securite\bin au PATH de l'utilisateur et de la session
function Add-BinAuPath {
  New-Item -ItemType Directory -Force -Path $script:Bin | Out-Null
  $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
  if (-not $userPath) { $userPath = '' }
  if (($userPath -split ';') -notcontains $script:Bin) {
    [Environment]::SetEnvironmentVariable('Path', ($script:Bin + ';' + $userPath).TrimEnd(';'), 'User')
  }
  if (($env:Path -split ';') -notcontains $script:Bin) { $env:Path = $script:Bin + ';' + $env:Path }
}

# Télécharge une archive GitHub, vérifie son SHA-256, extrait l'exécutable dans le bin
#   -Sha256 : empreinte attendue, ou -FichierSommes : URL d'un fichier « <sha>  <nom> »
function Install-Binaire([string]$Nom, [string]$Url, [string]$Exe, [string]$Sha256 = '', [string]$FichierSommes = '') {
  Add-BinAuPath
  $tmp = Join-Path ([IO.Path]::GetTempPath()) ("formation-" + [guid]::NewGuid())
  New-Item -ItemType Directory -Path $tmp | Out-Null
  try {
    $archive = Join-Path $tmp ([IO.Path]::GetFileName($Url))
    # Trois tentatives : un incident réseau passager ne doit pas arrêter toute la préparation
    for ($essai = 1; $essai -le 3; $essai++) {
      try { Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $archive; break }
      catch { if ($essai -eq 3) { Stop-Erreur "téléchargement de $Nom impossible ($Url) : vérifie le réseau, puis relance le script" }; Start-Sleep 3 }
    }
    if ($FichierSommes) {
      $sommes = (Invoke-WebRequest -UseBasicParsing -Uri $FichierSommes).Content
      if ($sommes -is [byte[]]) { $sommes = [Text.Encoding]::UTF8.GetString($sommes) }
      $ligne = ($sommes -split "`n") | Where-Object { $_ -match ('\s\*?' + [regex]::Escape([IO.Path]::GetFileName($Url)) + '\s*$') } | Select-Object -First 1
      if (-not $ligne) { Stop-Erreur "empreinte de $([IO.Path]::GetFileName($Url)) absente de $FichierSommes" }
      $Sha256 = ($ligne -split '\s+')[0]
    }
    $calcule = (Get-FileHash -Algorithm SHA256 $archive).Hash
    if ($calcule -ne $Sha256.ToUpper()) { Stop-Erreur "empreinte SHA-256 incorrecte pour $Nom (attendue $Sha256, obtenue $calcule)" }
    if ($archive -like '*.zip') {
      Expand-Archive -Path $archive -DestinationPath $tmp -Force
    } elseif ($archive -like '*.tar.gz') {
      tar -xzf $archive -C $tmp
    } else {
      Copy-Item $archive (Join-Path $tmp $Exe)
    }
    $trouve = Get-ChildItem -Path $tmp -Recurse -Filter $Exe | Select-Object -First 1
    if (-not $trouve) { Stop-Erreur "$Exe introuvable dans l'archive de $Nom" }
    Copy-Item $trouve.FullName (Join-Path $script:Bin $Exe) -Force
  } finally { Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue }
}

function Install-Trivy([string]$Version = '0.76.2') {
  Write-Etape "Trivy $Version"
  Add-BinAuPath
  $actuelle = if (Get-Command trivy -ErrorAction SilentlyContinue) { trivy --version 2>$null | Select-Object -First 1 }
  if ($actuelle -eq "Version: $Version") { Write-Host '    déjà installé'; return }
  $base = "https://github.com/aquasecurity/trivy/releases/download/v$Version"
  Install-Binaire -Nom 'Trivy' -Url "$base/trivy_${Version}_windows-64bit.zip" -Exe 'trivy.exe' -FichierSommes "$base/trivy_${Version}_checksums.txt"
  Write-Ok "$(trivy --version | Select-Object -First 1)"
}

function Install-Gh([string]$Version = '2.65.0') {
  Write-Etape "GitHub CLI (gh) $Version"
  Add-BinAuPath
  $actuelle = if (Get-Command gh -ErrorAction SilentlyContinue) { gh --version 2>$null | Select-Object -First 1 }
  if ($actuelle -match "gh version $([regex]::Escape($Version)) ") { Write-Host '    déjà installé'; return }
  $base = "https://github.com/cli/cli/releases/download/v$Version"
  Install-Binaire -Nom 'gh' -Url "$base/gh_${Version}_windows_amd64.zip" -Exe 'gh.exe' -FichierSommes "$base/gh_${Version}_checksums.txt"
  Write-Ok "$(gh --version | Select-Object -First 1)"
}

function Install-ImageDocker([string]$Image) {
  docker image inspect $Image *> $null
  if ($LASTEXITCODE -eq 0) { Write-Host "    déjà présente : $Image"; return }
  docker pull -q $Image | Out-Null
  if ($LASTEXITCODE -ne 0) { Stop-Erreur "impossible de tirer $Image" }
  Write-Ok $Image
}

# Arrête les piles campus d'un passage précédent (conteneurs, réseaux, volumes)
function Stop-PilesCampus {
  Write-Etape "Arrêt des piles campus-app d'un passage précédent (conteneurs, réseaux, volumes)"
  foreach ($projet in 'campus-app', 'campus-sec') {
    $filtre = "label=com.docker.compose.project=$projet"
    $ids = docker ps -aq --filter $filtre; if ($ids) { docker rm -f $ids | Out-Null }
    $ids = docker network ls -q --filter $filtre; if ($ids) { docker network rm $ids | Out-Null }
    $ids = docker volume ls -q --filter $filtre; if ($ids) { docker volume rm $ids | Out-Null }
  }
  docker rm -f backend-durci *> $null
}

# Met l'ancien ~/campus-app de côté et recopie campus-app depuis le dépôt ; renvoie le dossier de sauvegarde
function New-CopieCampus {
  if (-not (Test-Path (Join-Path $script:SourceApp 'docker-compose.local.yml'))) {
    Stop-Erreur "campus-app introuvable dans $script:Formation : lance ce script depuis ton clone du dépôt de formation."
  }
  $sauvegarde = ''
  if (Test-Path $script:App) {
    $sauvegarde = "$script:App.sauvegarde-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    Move-Item $script:App $sauvegarde
    Write-Etape "Ton travail précédent est sauvegardé dans $sauvegarde"
  }
  Write-Etape "Copie fraîche de campus-app dans $script:App"
  Copy-Item -Recurse $script:SourceApp $script:App
  return $sauvegarde
}

# Digest (sha256:…) d'une image, tirée depuis son registre
function Get-Digest([string]$Image) {
  docker pull -q $Image | Out-Null
  if ($LASTEXITCODE -ne 0) { Stop-Erreur "impossible de tirer $Image" }
  ((docker inspect --format '{{index .RepoDigests 0}}' $Image) -split '@')[1]
}

# Lecture / écriture de texte en UTF-8 sans BOM, fins de ligne LF
function Read-Texte([string]$Chemin) { [IO.File]::ReadAllText((Resolve-Path $Chemin).Path).Replace("`r`n", "`n") }
function Write-Texte([string]$Chemin, [string]$Texte) {
  $plein = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Chemin)
  [IO.File]::WriteAllText($plein, $Texte.Replace("`r`n", "`n"), (New-Object Text.UTF8Encoding $false))
}
# Remplacement littéral (pas d'expression régulière) dans un fichier
function Update-Fichier([string]$Chemin, [string]$Cherche, [string]$Remplace) {
  Write-Texte $Chemin ((Read-Texte $Chemin).Replace($Cherche, $Remplace))
}
# Remplacement par expression régulière (options .NET : (?m) multiligne…)
function Update-FichierRegex([string]$Chemin, [string]$Motif, [string]$Remplace) {
  Write-Texte $Chemin ([regex]::Replace((Read-Texte $Chemin), $Motif, $Remplace))
}

# Copie récursive du contenu d'un dossier dans un autre (équivalent de cp -r src/. dst/)
function Copy-Contenu([string]$Source, [string]$Destination) {
  New-Item -ItemType Directory -Force -Path $Destination | Out-Null
  Get-ChildItem -Force $Source | ForEach-Object { Copy-Item -Recurse -Force $_.FullName $Destination }
}

# Après installation d'outils : rappel si le PATH du terminal ouvert doit être rechargé
function Write-RappelPath {
  Write-Host "    Les outils sont dans $script:Bin (ajouté à ton PATH)."
  Write-Host '    Dans un AUTRE terminal déjà ouvert, recharge le PATH ou rouvre-le.'
}

# ------------------------------------------------------------------------------
# Fonctions « cluster » (ateliers 06 à 14) : le cluster est piloté depuis le poste
# ------------------------------------------------------------------------------
function Get-ApiServer { kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}' }
function Get-IpControl { (Get-ApiServer) -replace '^https://([^:/]+).*$', '$1' }

function Test-Calico {
  Write-Etape 'CNI Calico (indispensable pour que les NetworkPolicies soient appliquées)'
  if (-not (kubectl get pods -A -l k8s-app=calico-node --no-headers 2>$null | Select-String Running)) {
    Stop-Erreur "aucun pod calico-node en Running : le cluster n'est pas celui de l'atelier 00 (préviens le formateur)."
  }
  Write-Ok 'Calico présent'
}

# Vérifie frontend et API par un port-forward temporaire (port 18080, refermé ensuite)
function Test-AppCampus {
  $pf = Start-Process kubectl -ArgumentList 'port-forward', 'svc/campus-frontend', '18080:8080', '-n', 'campus' -WindowStyle Hidden -PassThru
  $codeF = '000'; $codeA = '000'
  for ($i = 0; $i -lt 12; $i++) {
    Start-Sleep 5
    $codeF = curl.exe -s -o NUL -w '%{http_code}' http://localhost:18080/
    $codeA = curl.exe -s -o NUL -w '%{http_code}' http://localhost:18080/api/departments
    if ($codeF -eq '200' -and $codeA -eq '200') { break }
  }
  Stop-Process -Id $pf.Id -Force -ErrorAction SilentlyContinue
  Write-Host "    frontend: $codeF  api: $codeA"
  return ($codeF -eq '200' -and $codeA -eq '200')
}

# Accès par l'Ingress Traefik depuis le poste : IP publique de k8s-control, NodePort 30080
function Test-IngressCampus {
  $ip = Get-IpControl; $code = '000'
  for ($i = 0; $i -lt 6; $i++) {
    $code = curl.exe -s -o NUL -m 5 -w '%{http_code}' -H 'Host: campus.local' "http://${ip}:30080/"
    if ($code -eq '200') { break }
    Start-Sleep 5
  }
  if ($code -eq '200') { Write-Ok "ingress /: 200 (${ip}:30080)" }
  else { Write-Host "    ⚠️  ingress /: $code : NodePort 30080 injoignable depuis ton poste ; campus_pf reste l'accès de secours." -ForegroundColor Yellow }
}

function Install-Tfsec([string]$Version = '1.28.14') {
  Write-Etape "tfsec $Version"
  Add-BinAuPath
  $actuelle = if (Get-Command tfsec -ErrorAction SilentlyContinue) { tfsec --version 2>$null }
  if ($actuelle -match [regex]::Escape("v$Version")) { Write-Host '    déjà installé'; return }
  $base = "https://github.com/aquasecurity/tfsec/releases/download/v$Version"
  Install-Binaire -Nom 'tfsec' -Url "$base/tfsec-windows-amd64.exe" -Exe 'tfsec.exe' -FichierSommes "$base/tfsec_checksums.txt"
  Write-Ok "tfsec $(tfsec --version)"
}

# Lanceur d'un outil fourni en image Docker : la commande s'exécute sur le dossier courant
# (monté dans le conteneur) ; on l'appelle donc avec des chemins RELATIFS.
function Install-EnveloppeDocker([string]$Commande, [string]$Image, [string]$Entree = '') {
  Write-Etape "$Commande (image $Image, lancée sur le dossier courant)"
  Add-BinAuPath
  Install-ImageDocker $Image
  $ep = if ($Entree) { "--entrypoint $Entree " } else { '' }
  $contenu = "@echo off`r`nrem $Commande : lancé dans l'image $Image, sur le dossier courant (chemins relatifs uniquement)`r`ndocker run --rm -i -v ""%CD%:/w"" -w /w $ep$Image %*`r`n"
  [IO.File]::WriteAllText((Join-Path $script:Bin "$Commande.cmd"), $contenu, (New-Object Text.UTF8Encoding $false))
  # Lanceur sans extension pour Git Bash (scripts d'auto-évaluation) : dossier personnel et /tmp montés au même chemin
  $bash = "#!/usr/bin/env bash`n# Lanceur Git Bash : exécute l'image $Image sur tes fichiers`nexec docker run --rm -i -v ""`$(cygpath -w ""`$HOME""):`$HOME"" -v ""`$(cygpath -w /tmp):/tmp"" -w ""`$PWD"" $Image ""`$@""`n"
  [IO.File]::WriteAllText((Join-Path $script:Bin $Commande), $bash, (New-Object Text.UTF8Encoding $false))
  Write-Ok (Join-Path $script:Bin "$Commande.cmd")
}

# Exécute un script Bash sur k8s-control, sans interaction, dans un pod de débogage du nœud
# (chroot sur le disque de l'hôte), puis affiche sa sortie.
function Invoke-ScriptNoeud([string]$Script, [int]$Attente = 120) {
  $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Script.Replace("`r`n", "`n")))
  $sortie = (kubectl debug node/k8s-control --profile=sysadmin --image=ubuntu:24.04 -- chroot /host bash -c "echo $b64 | base64 -d | bash" 2>&1) -join "`n"
  $pod = [regex]::Match($sortie, 'Creating debugging pod (\S+)').Groups[1].Value
  if (-not $pod) { Write-Host '    ⚠️  pod de débogage non créé sur k8s-control' -ForegroundColor Yellow; return }
  for ($i = 0; $i -lt [math]::Ceiling($Attente / 5); $i++) {
    $phase = kubectl get pod $pod -n default -o jsonpath='{.status.phase}' 2>$null
    if ($phase -eq 'Succeeded' -or $phase -eq 'Failed') { break }
    Start-Sleep 5
  }
  kubectl logs $pod -n default 2>$null
  kubectl delete pod $pod -n default --wait=false *> $null
}

function Wait-Api {  # attend que l'API server réponde (jusqu'à 5 min)
  for ($i = 0; $i -lt 60; $i++) { kubectl get --raw=/readyz *> $null; if ($LASTEXITCODE -eq 0) { return $true }; Start-Sleep 5 }
  return $false
}

# Module 5 : libère les ressources laissées par les modules 3 et 4 (supervision, Falco, campus-dev,
# campus-prod) et par un passage précédent (campus-legacy). Sans cela, les workers saturés
# empêchent de replanifier les pods évincés, et le drain de l'atelier 13 reste bloqué par les PDB.
function Clear-RestesModules {
  Write-Etape 'Ressources des modules précédents (supervision, Falco, Gatekeeper, campus-dev, campus-prod, campus-legacy)'
  # Gatekeeper (atelier 08) aussi : son PDB (minAvailable 1 pour 1 seul réplica) bloquerait tout drain
  $ns = 'monitoring', 'falco', 'campus-dev', 'campus-prod', 'campus-legacy', 'gatekeeper-system'
  foreach ($n in $ns) {
    foreach ($r in @(helm list -n $n -q 2>$null)) { if ($r) { helm uninstall $r -n $n *> $null; Write-Host "    release $r ($n) désinstallée" } }
  }
  kubectl delete namespace @ns --ignore-not-found --wait=true --timeout=300s
}
