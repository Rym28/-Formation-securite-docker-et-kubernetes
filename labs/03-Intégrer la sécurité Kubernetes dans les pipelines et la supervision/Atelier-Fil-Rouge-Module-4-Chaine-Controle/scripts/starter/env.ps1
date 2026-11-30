# ==============================================================================
# Atelier fil rouge du Module 4 — Variables et fonctions du terminal (Windows PowerShell) — à charger par « . »
# Usage, dans chaque nouveau terminal, depuis le dossier de l'atelier :
#   . .\scripts\starter\env.ps1
# Charge les réglages du terminal, $APISERVER, $CTRL_IP, campus_pf, campus_ingress,
# et les outils du Module 4 (logql, promql, alertes…) de ~\campus-app\securite\module4.
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\environnement.ps1')
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\cluster.ps1')
$outils = Join-Path $HOME 'campus-app\securite\module4\outils.ps1'
if (Test-Path $outils) { . $outils } else { Write-Host "⚠️  $outils absent : lance d'abord 02-preparer-environnement.ps1." -ForegroundColor Yellow }
Remove-Variable outils
