# ==============================================================================
# Atelier 11 — Variables du terminal (à SOURCER, pas à exécuter)
# ------------------------------------------------------------------------------
# Usage, dans chaque nouveau terminal :
#   source ~/formation/"labs/03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision/Atelier-11-Falco-Chaine-Controle/scripts/starter/env.sh"
# Définit :
#   FORMATION  racine du clone du dépôt de formation (contient campus-app/)
#   APISERVER  URL de l'API server lue dans ton kubeconfig
#   CTRL_IP    adresse du nœud k8s-control (session SSH, audit logs)
#   CLE_SSH    chemin de la clé labsuser.pem des nœuds (cherchée, jamais codée en dur)
# et charge les fonctions logql, logql_count et promql si outils.sh existe déjà.
# ==============================================================================

_ENV_STARTER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export FORMATION="$(cd "$_ENV_STARTER/../../../../.." && pwd)"
unset _ENV_STARTER

export APISERVER="$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}' 2>/dev/null)"
export CTRL_IP="$(echo "$APISERVER" | sed -E 's#https://([^:/]+).*#\1#')"

CLE_SSH="$(find "$FORMATION" "$HOME" -maxdepth 6 -name labsuser.pem 2>/dev/null | head -1)"
if [ -n "$CLE_SSH" ]; then
  export CLE_SSH
  chmod 600 "$CLE_SSH" 2>/dev/null || true
  echo "Clé SSH des nœuds : $CLE_SSH"
else
  unset CLE_SSH
  echo "ATTENTION : clé labsuser.pem introuvable sous $FORMATION ni $HOME."
  echo "            Télécharge-la (AWS Details > Download PEM) dans $FORMATION/labs/00-Installation-Cluster/terraform/,"
  echo "            puis recharge ce fichier. Elle ne sert qu'à la session SSH sur k8s-control."
fi
echo "k8s-control : ${CTRL_IP:-inconnu (kubectl ne trouve pas de kubeconfig)}"

if [ -f "$HOME/campus-app/securite/module4/outils.sh" ]; then
  source "$HOME/campus-app/securite/module4/outils.sh"
  echo "Fonctions logql, logql_count et promql chargées."
fi
