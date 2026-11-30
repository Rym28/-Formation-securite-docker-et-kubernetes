# ==============================================================================
# Atelier fil rouge du Module 3 — Variables et fonctions du terminal (Windows PowerShell) — à charger par « . »
# Usage, dans chaque nouveau terminal, depuis le dossier de l'atelier :
#   . .\scripts\starter\env.ps1
# Définit $APISERVER, $CTRL_IP, $NODE_IP et les fonctions campus_pf et campus_ingress.
# Rend aussi « curl » utilisable tel quel (le vrai curl.exe, pas Invoke-WebRequest),
# et passe les tubes en UTF-8 : les commandes de l'atelier sont alors les mêmes qu'en Bash.
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\environnement.ps1')
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\cluster.ps1')
