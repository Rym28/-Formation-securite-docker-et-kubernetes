#!/bin/bash
# ==============================================================================
# Atelier 01, exercice 2 : pilote l'instance « bootstrap » depuis AWS CloudShell
#
# Installé dans CloudShell par launch-bootstrap.sh sous le nom « bootstrap ».
# Passe par EC2 Instance Connect : une clé SSH propre à CloudShell est poussée
# sur l'instance (valable 60 s) avant chaque connexion. Aucun PEM à télécharger.
#
#   bootstrap               terminal sur bootstrap (sortie : exit)
#   bootstrap logs          suit l'installation ; s'arrête seul à la fin
#   bootstrap <commande>    exécute une commande, ex. : bootstrap kubectl get nodes
# ==============================================================================
set -euo pipefail

REGION="${AWS_REGION:-${AWS_DEFAULT_REGION:-us-east-1}}"
export AWS_DEFAULT_REGION="$REGION"
NAME="bootstrap"
PROJECT_TAG="Kubernetes-Bootstrap"
OS_USER="ubuntu"
LOG="/var/log/bootstrap-ec2.log"
KEY="${HOME}/.ssh/bootstrap_ed25519"

die() { printf '\033[31mERREUR : %s\033[0m\n' "$1" >&2; exit 1; }

if [ ! -f "$KEY" ]; then
  mkdir -p "${HOME}/.ssh" && chmod 700 "${HOME}/.ssh"
  ssh-keygen -q -t ed25519 -N '' -C cloudshell-bootstrap -f "$KEY"
fi

read -r ID IP < <(aws ec2 describe-instances \
  --filters "Name=tag:Name,Values=${NAME}" "Name=tag:Project,Values=${PROJECT_TAG}" \
            "Name=instance-state-name,Values=running" \
  --query "Reservations[0].Instances[0].[InstanceId,PublicIpAddress]" --output text)
[ -n "${ID:-}" ] && [ "$ID" != "None" ] \
  || die "aucune instance bootstrap en marche dans ${REGION} : lancez d'abord launch-bootstrap.sh."

SSH_OPTS=(-i "$KEY" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null
          -o LogLevel=ERROR -o ConnectTimeout=5 -o ServerAliveInterval=30)

# Pousse la clé puis attend que SSH réponde (premier démarrage : 1 à 2 minutes)
ready=0
for i in $(seq 1 36); do
  if aws ec2-instance-connect send-ssh-public-key --instance-id "$ID" \
       --instance-os-user "$OS_USER" --ssh-public-key "file://${KEY}.pub" >/dev/null 2>&1 \
     && ssh "${SSH_OPTS[@]}" -n "${OS_USER}@${IP}" true 2>/dev/null; then
    ready=1; break
  fi
  [ "$i" -eq 1 ] && echo "Attente de SSH sur bootstrap (${IP})..."
  sleep 5
done
[ "$ready" -eq 1 ] || die "bootstrap (${IP}) ne répond pas en SSH (port 22 de bootstrap-sg ?)."

# La clé poussée reste valable 60 s : on la renvoie juste avant la vraie session
aws ec2-instance-connect send-ssh-public-key --instance-id "$ID" \
  --instance-os-user "$OS_USER" --ssh-public-key "file://${KEY}.pub" >/dev/null

# Pseudo-terminal seulement en usage interactif : une sortie redirigée
# (bootstrap cat fichier > copie) doit rester intacte, sans \r ajoutés
TTY=(-T)
[ -t 0 ] && [ -t 1 ] && TTY=(-t)

case "${1:-}" in
  "")
    exec ssh "${SSH_OPTS[@]}" -t "${OS_USER}@${IP}" ;;
  logs)
    # -F attend la création du journal ; la lecture s'arrête sur la ligne finale
    exec ssh "${SSH_OPTS[@]}" -t "${OS_USER}@${IP}" \
      "while IFS= read -r l; do printf '%s\n' \"\$l\"; case \"\$l\" in *'Instance bootstrap prête'*) exit 0 ;; esac; done < <(sudo tail -n +1 -F ${LOG} 2>/dev/null)" ;;
  *)
    exec ssh "${SSH_OPTS[@]}" "${TTY[@]}" "${OS_USER}@${IP}" "bash -lc $(printf '%q' "$*")" ;;
esac
