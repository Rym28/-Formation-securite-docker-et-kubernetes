# ==============================================================================
# Atelier 11 — Variables de l'atelier (à SOURCER, pas à exécuter)
#   source scripts/starter/env.sh
# À relancer dans chaque nouveau terminal (chemin absolu affiché ci-dessous).
# ==============================================================================
STARTER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORMATION="$(cd "$STARTER/../../../../.." && pwd)"   # racine du dépôt de formation (contient campus-app/)
ST="$STARTER/fichiers"                                # état de fin du Module 3, repris à l'exercice 3
export STARTER FORMATION ST
mkdir -p /tmp/module5
# Accès par l'Ingress (Traefik, NodePort 30080 sur chaque nœud) :
#   curl -H "Host: campus.local" "$INGRESS/"
NODE_IP="$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}' 2>/dev/null)"
INGRESS="http://${NODE_IP}:30080"
export NODE_IP INGRESS

echo "FORMATION = $FORMATION"
echo "INGRESS   = $INGRESS (en-tête Host: campus.local)"
echo "ST        = $ST"
echo "Dans un nouveau terminal : source \"$STARTER/env.sh\""
