# ==============================================================================
# Atelier fil rouge du Module 3 — Lancer l'auto-évaluation depuis Windows PowerShell
# Exécute verifier-modele.sh avec le Bash de Git for Windows (Git Bash).
# MSYS_NO_PATHCONV=1 empêche Git Bash de transformer les chemins /… en chemins Windows.
# Usage : .\scripts\verifier-modele.ps1 [--detail]
# ==============================================================================
$bash = Join-Path $env:ProgramFiles 'Git\bin\bash.exe'
if (-not (Test-Path $bash)) { Write-Host "ERREUR : Git Bash introuvable ($bash) : installe Git for Windows (winget install Git.Git)." -ForegroundColor Red; exit 1 }
$env:MSYS_NO_PATHCONV = '1'
$env:Path = (Join-Path $HOME '.formation-securite\bin') + ';' + $env:Path
& $bash (Join-Path $PSScriptRoot 'verifier-modele.sh') @args
$code = $LASTEXITCODE
# Le terminal retrouve son état : Git Bash convertit de nouveau les chemins pour tes autres commandes
Remove-Item Env:MSYS_NO_PATHCONV -ErrorAction SilentlyContinue
exit $code
