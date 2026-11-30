# ==============================================================================
# Bibliothèque commune « cluster » — version Bash (Linux, macOS) — à SOURCER
# ------------------------------------------------------------------------------
# Chargée par scripts/starter/env.sh des ateliers 06 à 14. Le cluster est piloté
# à distance depuis ton poste, avec le kubeconfig de l'atelier 00 (KUBECONFIG).
# Définit :
#   APISERVER  adresse de l'API server (lue dans ton kubeconfig)
#   CTRL_IP    IP publique de k8s-control (Elastic IP)
#   NODE_IP    IP utilisée pour joindre l'Ingress Traefik (NodePort 30080) : CTRL_IP
#   campus_pf       accès à l'application par port-forward (http://localhost:8080)
#   campus_ingress  accès à l'application par l'Ingress (hôte campus.local)
# Commandes « sur k8s-control » : pas de SSH depuis le poste, mais un pod de débogage
# du nœud : kubectl debug node/k8s-control -it --profile=sysadmin --image=ubuntu:24.04 -- chroot /host bash
# ==============================================================================

if [ -z "${KUBECONFIG:-}" ]; then
  echo "⚠️  KUBECONFIG est vide. Depuis la racine du dépôt de formation :"
  echo '    export KUBECONFIG=$PWD/labs/00-Installation-Cluster/terraform/kubeconfig.yaml'
fi

export APISERVER="$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}' 2>/dev/null)"
export CTRL_IP="$(echo "$APISERVER" | sed -E 's#https://([^:/]+).*#\1#')"
export NODE_IP="$CTRL_IP"

# (Re)lance l'accès à l'application par port-forward ; à rappeler après chaque redéploiement :
# un port-forward reste attaché à un pod qui disparaît.
campus_pf() {
  pkill -f "port-forward svc/campus-frontend" 2>/dev/null
  kubectl port-forward svc/campus-frontend 8080:8080 -n campus >/dev/null 2>&1 &
  # Attendre que le tunnel réponde (15 s au plus)
  for _ in $(seq 15); do curl -s -o /dev/null -m 2 http://localhost:8080/ && break; sleep 1; done
  curl -s -o /dev/null -w "frontend: %{http_code}  " http://localhost:8080/
  curl -s -o /dev/null -w "api: %{http_code}\n" http://localhost:8080/api/departments
}

# Accès par l'Ingress Controller Traefik de l'atelier 00 (NodePort HTTP 30080, hôte campus.local)
campus_ingress() {
  curl -s -o /dev/null -m 10 -w "ingress /: %{http_code}  " -H "Host: campus.local" "http://$NODE_IP:30080/"
  curl -s -o /dev/null -m 10 -w "ingress /api: %{http_code}\n" -H "Host: campus.local" "http://$NODE_IP:30080/api/departments"
}

echo "API server : $APISERVER   control plane : $CTRL_IP"
echo "Fonctions campus_pf (port-forward) et campus_ingress (Ingress, $NODE_IP:30080) chargées."
