# ==============================================================================
# Atelier 05 — Lancer l'auto-évaluation depuis Windows PowerShell
# Exécute verifier-dockerfile.sh avec le Bash de Git for Windows (Git Bash).
# MSYS_NO_PATHCONV=1 empêche Git Bash de transformer /tmp ou /health en chemins Windows.
# Usage : .\scripts\verifier-dockerfile.ps1 <chemin du Dockerfile> <image>
#   ex. : .\scripts\verifier-dockerfile.ps1 ~\campus-app\notifier\Dockerfile campus-notifier:durci
# ==============================================================================
param(
  [Parameter(Mandatory = $true)][string]$Dockerfile,
  [Parameter(Mandatory = $true)][string]$Image
)
$bash = Join-Path $env:ProgramFiles 'Git\bin\bash.exe'
if (-not (Test-Path $bash)) { Write-Host "ERREUR : Git Bash introuvable ($bash) : installe Git for Windows (winget install Git.Git)." -ForegroundColor Red; exit 1 }
if (-not (Test-Path $Dockerfile)) { Write-Host "ERREUR : Dockerfile introuvable : $Dockerfile" -ForegroundColor Red; exit 1 }
$env:MSYS_NO_PATHCONV = '1'
$env:Path = (Join-Path $HOME '.formation-securite\bin') + ';' + $env:Path
$chemin = (Resolve-Path $Dockerfile).Path -replace '\\', '/'
& $bash (Join-Path $PSScriptRoot 'verifier-dockerfile.sh') $chemin $Image
$code = $LASTEXITCODE
# Le terminal retrouve son état : Git Bash convertit de nouveau les chemins pour tes autres commandes
Remove-Item Env:MSYS_NO_PATHCONV -ErrorAction SilentlyContinue
exit $code
