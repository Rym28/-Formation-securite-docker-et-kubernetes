# ==============================================================================
# Atelier 12 — Variables et fonctions du terminal (Linux, macOS) — à SOURCER
# Usage, dans chaque nouveau terminal, depuis le dossier de l'atelier :
#   source scripts/starter/env.sh
# Définit APISERVER, CTRL_IP, NODE_IP et les fonctions campus_pf, campus_ingress et rayon_impact.
# ==============================================================================
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../_commun/cluster.sh"

# rayon_impact <nom> : exécute securite/module5/rayon-impact.sh DANS le pod campus-backend, comme le ferait
# l'attaquant, affiche le résultat et l'enregistre dans securite/module5/rayon-<nom>.txt.
rayon_impact() {
  local dossier="$HOME/campus-app/securite/module5"
  kubectl exec -i -n campus deploy/campus-backend -c backend -- bash -s < "$dossier/rayon-impact.sh" 2>/dev/null | tee "$dossier/rayon-${1:-avant}.txt"
}
echo "Fonction rayon_impact chargée (rayon_impact avant, puis rayon_impact apres)."
