# ==============================================================================
# Réglages du terminal PowerShell pour les ateliers (à charger par « . », via env.ps1)
# ------------------------------------------------------------------------------
#  - « curl » appelle le vrai curl.exe de Windows (et non l'alias Invoke-WebRequest) ;
#  - les tubes vers les commandes natives (kubectl, jq…) passent en UTF-8 ;
#  - les outils installés par les ateliers (~\.formation-securite\bin) sont dans le PATH.
# ==============================================================================
Remove-Item Alias:curl -Force -ErrorAction SilentlyContinue
$global:OutputEncoding = New-Object Text.UTF8Encoding $false
[Console]::OutputEncoding = New-Object Text.UTF8Encoding $false
$bin = Join-Path $HOME '.formation-securite\bin'
if ((Test-Path $bin) -and (($env:Path -split ';') -notcontains $bin)) { $env:Path = $bin + ';' + $env:Path }
Remove-Variable bin

function global:Enregistrer([string]$Chemin) {
  $plein = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Chemin)
  $texte = (@($input) -join "`n") + "`n"
  [IO.File]::WriteAllText($plein, $texte, (New-Object Text.UTF8Encoding $false))
  Write-Host "écrit : $Chemin"
}
