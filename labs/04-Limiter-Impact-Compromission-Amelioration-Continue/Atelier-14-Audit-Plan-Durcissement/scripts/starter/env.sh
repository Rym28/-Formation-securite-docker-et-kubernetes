# ==============================================================================
# Atelier 14 — Variables et fonctions de l'atelier (à SOURCER, pas à exécuter)
#   source scripts/starter/env.sh
# À relancer dans chaque nouveau terminal (chemin absolu affiché ci-dessous).
# ==============================================================================
STARTER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORMATION="$(cd "$STARTER/../../../../.." && pwd)"   # racine du dépôt de formation (contient campus-app/ d'origine)
VERIF_PLAN="$(cd "$STARTER/.." && pwd)/verifier-plan.sh"   # auto-évaluation de l'exercice 3
export STARTER FORMATION VERIF_PLAN
mkdir -p /tmp/module5

# ssh_control : ouvre une session SSH sur k8s-control (ou y exécute une commande).
# La clé labsuser.pem est cherchée dans le dépôt puis dans ton répertoire personnel ;
# l'IP vient de l'état Terraform de l'atelier 00, sinon de l'IP interne du nœud.
ssh_control() {
  local cle ip
  cle="$(find "$FORMATION" "$HOME" -maxdepth 6 -name labsuser.pem 2>/dev/null | head -1)"
  if [ -z "$cle" ]; then
    echo "Clé labsuser.pem introuvable sous $FORMATION ni sous $HOME." >&2
    echo "Télécharge-la (AWS Academy : AWS Details > Download PEM) dans le dossier terraform de l'atelier 00." >&2
    return 1
  fi
  chmod 600 "$cle" 2>/dev/null
  ip="$(terraform -chdir="$(dirname "$cle")" output -raw control_plane_public_ip 2>/dev/null)" || ip=""
  if [ -z "$ip" ]; then
    ip="$(kubectl get nodes -l node-role.kubernetes.io/control-plane \
          -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}' 2>/dev/null)"
  fi
  if [ -z "$ip" ]; then
    echo "Adresse de k8s-control introuvable (ni sortie Terraform, ni nœud control-plane)." >&2
    return 1
  fi
  ssh -i "$cle" -o StrictHostKeyChecking=accept-new "ubuntu@$ip" "$@"
}

echo "FORMATION = $FORMATION"
echo "VERIF_PLAN = $VERIF_PLAN"
echo "Fonction ssh_control disponible."
echo "Dans un nouveau terminal : source \"$STARTER/env.sh\""
