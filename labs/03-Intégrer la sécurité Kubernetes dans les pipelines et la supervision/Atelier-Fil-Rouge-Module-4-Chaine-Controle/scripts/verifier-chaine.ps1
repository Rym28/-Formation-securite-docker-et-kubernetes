# ==============================================================================
# Atelier fil rouge du Module 4 — Lancer l'auto-évaluation depuis Windows PowerShell
# Exécute verifier-chaine.sh avec le Bash de Git for Windows (Git Bash).
# MSYS_NO_PATHCONV=1 empêche Git Bash de transformer les chemins /… en chemins Windows.
# Usage : .\scripts\verifier-chaine.ps1 <dépôt campus-devsecops>
# ==============================================================================
$bash = Join-Path $env:ProgramFiles 'Git\bin\bash.exe'
if (-not (Test-Path $bash)) { Write-Host "ERREUR : Git Bash introuvable ($bash) : installe Git for Windows (winget install Git.Git)." -ForegroundColor Red; exit 1 }
$env:MSYS_NO_PATHCONV = '1'
$env:Path = (Join-Path $HOME '.formation-securite\bin') + ';' + $env:Path
# Chemins convertis au format de Git Bash (/c/Users/...) : c'est aussi le chemin vu par les
# conteneurs des scanners, qui montent ton dossier personnel au même endroit
$arguments = @(foreach ($a in $args) {
  if (Test-Path $a) { $c = (Resolve-Path $a).Path; '/' + $c.Substring(0, 1).ToLower() + ($c.Substring(2) -replace '\\', '/') } else { $a }
})
& $bash (Join-Path $PSScriptRoot 'verifier-chaine.sh') @arguments
$code = $LASTEXITCODE
# Le terminal retrouve son état : Git Bash convertit de nouveau les chemins pour tes autres commandes
Remove-Item Env:MSYS_NO_PATHCONV -ErrorAction SilentlyContinue
exit $code
