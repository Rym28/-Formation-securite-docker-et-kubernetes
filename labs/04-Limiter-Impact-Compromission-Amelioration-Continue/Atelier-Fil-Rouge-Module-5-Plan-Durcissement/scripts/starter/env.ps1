# ==============================================================================
# Atelier fil rouge du Module 5 — Variables et outils du terminal (Windows PowerShell) — à charger par « . »
# Usage, dans chaque nouveau terminal, depuis le dossier de l'atelier :
#   . .\scripts\starter\env.ps1
# Définit $NODE_IP, $FORMATION, campus_pf, campus_ingress et les outils du Module 5
# (labs\_commun\module5.ps1 : kube_bench, bench_conteneur, comparer_charts…).
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\environnement.ps1')
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\cluster.ps1')
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\module5.ps1')
