# ==============================================================================
# Atelier fil rouge du Module 4 — Variables et fonctions du terminal (Linux, macOS) — à SOURCER
# Usage, dans chaque nouveau terminal, depuis le dossier de l'atelier :
#   source scripts/starter/env.sh
# Charge $APISERVER, $CTRL_IP, campus_pf, campus_ingress, et les outils du
# Module 4 (logql, promql, alertes…) de ~/campus-app/securite/module4.
# ==============================================================================
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../_commun/cluster.sh"
if [ -f "$HOME/campus-app/securite/module4/outils.sh" ]; then
  source "$HOME/campus-app/securite/module4/outils.sh"
else
  echo "⚠️  ~/campus-app/securite/module4/outils.sh absent : lance d'abord 02-preparer-environnement.sh."
fi
