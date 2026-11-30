# ==============================================================================
# Atelier fil rouge du Module 5 — Variables et outils du terminal (Linux, macOS) — à SOURCER
# Usage, dans chaque nouveau terminal, depuis le dossier de l'atelier :
#   source scripts/starter/env.sh
# Définit NODE_IP, FORMATION, campus_pf, campus_ingress et les outils du Module 5
# (labs/_commun/module5.sh : kube_bench, bench_conteneur, comparer_charts…).
# ==============================================================================
_ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$_ICI/../../../../_commun/cluster.sh"
source "$_ICI/../../../../_commun/module5.sh"
export PATH="$HOME/.formation-securite/bin:$PATH"
