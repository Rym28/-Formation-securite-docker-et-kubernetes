# ==============================================================================
# Atelier 12 — Variables et fonctions du terminal (Windows PowerShell) — à charger par « . »
# Usage, dans chaque nouveau terminal, depuis le dossier de l'atelier :
#   . .\scripts\starter\env.ps1
# Définit $APISERVER, $CTRL_IP, $NODE_IP et les fonctions campus_pf, campus_ingress et rayon_impact.
# Rend aussi « curl » utilisable tel quel (le vrai curl.exe, pas Invoke-WebRequest),
# et passe les tubes en UTF-8 : les commandes de l'atelier sont alors les mêmes qu'en Bash.
# ==============================================================================
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\environnement.ps1')
. (Join-Path $PSScriptRoot '..\..\..\..\_commun\cluster.ps1')

# rayon_impact <nom> : exécute securite\module5\rayon-impact.sh DANS le pod campus-backend, comme le ferait
# l'attaquant, affiche le résultat et l'enregistre dans securite\module5\rayon-<nom>.txt.
# Le script voyage encodé en base64 : ni BOM ni fin de ligne Windows n'atteignent le Bash du pod.
function global:rayon_impact([string]$Nom = 'avant') {
  $dossier = Join-Path $HOME 'campus-app\securite\module5'
  $octets = [Text.Encoding]::UTF8.GetBytes([IO.File]::ReadAllText((Join-Path $dossier 'rayon-impact.sh')))
  $b64 = [Convert]::ToBase64String($octets)
  $sortie = kubectl exec -n campus deploy/campus-backend -c backend -- bash -c "echo $b64 | base64 -d | tr -d '\r' | bash" 2>$null
  $sortie
  $sortie | Enregistrer (Join-Path $dossier "rayon-$Nom.txt")
}
Write-Host 'Fonction rayon_impact chargée (rayon_impact avant, puis rayon_impact apres).'
