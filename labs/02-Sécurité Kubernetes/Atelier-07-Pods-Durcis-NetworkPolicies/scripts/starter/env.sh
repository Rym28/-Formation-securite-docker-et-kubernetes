# ==============================================================================
# Atelier 07 — Fonction du terminal (à SOURCER, pas à exécuter)
# ------------------------------------------------------------------------------
# Usage, dans chaque nouveau terminal :
#   source ~/formation/"labs/02-Sécurité Kubernetes/Atelier-07-Pods-Durcis-NetworkPolicies/scripts/starter/env.sh"
# Définit NODE_IP et les fonctions campus_pf et campus_ingress.
# ==============================================================================

# (Re)lance l'accès à l'application ; à rappeler après chaque redéploiement :
# un port-forward reste attaché à un pod qui disparaît.
campus_pf() {
  pkill -f "port-forward svc/campus-frontend" 2>/dev/null
  kubectl port-forward svc/campus-frontend 8080:8080 -n campus >/dev/null 2>&1 &
  sleep 3
  curl -s -o /dev/null -w "frontend: %{http_code}  " http://localhost:8080/
  curl -s -o /dev/null -w "api: %{http_code}\n" http://localhost:8080/api/departments
}

# Accès par l'Ingress Controller Traefik de l'atelier 00 (NodePort HTTP 30080, hôte campus.local).
# NODE_IP : IP interne d'un nœud, joignable depuis bootstrap (même VPC).
export NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')
campus_ingress() {
  curl -s -o /dev/null -m 10 -w "ingress /: %{http_code}  " -H "Host: campus.local" "http://$NODE_IP:30080/"
  curl -s -o /dev/null -m 10 -w "ingress /api: %{http_code}\n" -H "Host: campus.local" "http://$NODE_IP:30080/api/departments"
}

echo "Fonctions campus_pf (port-forward, accès de secours) et campus_ingress (via l'Ingress, nœud $NODE_IP) chargées."
