#!/bin/bash
# ==============================================================================
# Atelier 01, exercice 2 : lance l'instance EC2 « bootstrap » avec l'AWS CLI
#
# À exécuter dans AWS CloudShell (console AWS > icône >_ en haut) : l'AWS CLI
# et les identifiants du Learner Lab y sont déjà présents. Rien à installer.
#
#   curl -fsSL https://raw.githubusercontent.com/Rym28/-Formation-securite-docker-et-kubernetes/main/labs/00-Installation-Cluster/scripts/launch-bootstrap.sh | bash
#
# Options (après « | bash -s -- ») :
#   --tools-only        installe les outils sans créer le cluster 
#   --type <type>       type d'instance (défaut : t3.large ; t3.medium sans Minikube)
#   --region <région>   us-east-1 ou us-west-2 (défaut : région de CloudShell)
#   --destroy           résilie bootstrap et supprime son groupe de sécurité
#                       (détruisez d'abord le cluster : bootstrap cluster-destroy -y)
#
# Relançable : si « bootstrap » existe déjà, elle est redémarrée au lieu
# d'être recréée. C'est la commande du matin.
# ==============================================================================
set -euo pipefail

REGION="${AWS_REGION:-${AWS_DEFAULT_REGION:-us-east-1}}"
INSTANCE_TYPE="t3.large"
AUTO_CREATE_CLUSTER=1
ACTION="launch"
NAME="bootstrap"
SG_NAME="bootstrap-sg"
PROJECT_TAG="Kubernetes-Bootstrap"
PROFILE="LabInstanceProfile"
REPO_URL="https://github.com/Rym28/-Formation-securite-docker-et-kubernetes.git"
RAW_URL="https://raw.githubusercontent.com/Rym28/-Formation-securite-docker-et-kubernetes/main/labs/00-Installation-Cluster/scripts"
INSTALL_SCRIPT="/home/ubuntu/formation/labs/00-Installation-Cluster/scripts/bootstrap-ec2.sh"

while [ $# -gt 0 ]; do
  case "$1" in
    --tools-only) AUTO_CREATE_CLUSTER=0 ;;
    --type) INSTANCE_TYPE="${2:-}"; shift ;;
    --region) REGION="${2:-}"; shift ;;
    --destroy) ACTION="destroy" ;;
    *) echo "Option inconnue : $1 (--tools-only, --type, --region, --destroy)" >&2; exit 1 ;;
  esac
  shift
done
case "$REGION" in us-east-1 | us-west-2) ;; *) echo "Région non autorisée par le Learner Lab : $REGION (us-east-1 ou us-west-2)" >&2; exit 1 ;; esac
export AWS_DEFAULT_REGION="$REGION"

step() { printf '\n\033[36m==> [%s/4] %s\033[0m\n' "$1" "$2"; }
die() { printf '\n\033[31mERREUR : %s\033[0m\n' "$1" >&2; exit 1; }
ok() { printf '\033[32m%s\033[0m\n' "$1"; }

# ------------------------------------------------------------------------------
step 1 "Accès AWS (région ${REGION})"
# ------------------------------------------------------------------------------
aws ec2 describe-vpcs --max-items 1 >/dev/null 2>&1 \
  || die "AWS refuse l'accès : le Learner Lab est-il démarré (voyant vert) ?"
ok "Connecté : $(aws sts get-caller-identity --query Arn --output text)"

existing="$(aws ec2 describe-instances \
  --filters "Name=tag:Name,Values=${NAME}" "Name=tag:Project,Values=${PROJECT_TAG}" \
            "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --query "Reservations[].Instances[].[InstanceId,State.Name]" --output text | sed -n 1p)"
ID="$(echo "$existing" | awk '{print $1}')"
STATE="$(echo "$existing" | awk '{print $2}')"
VPC_ID="$(aws ec2 describe-vpcs --filters Name=is-default,Values=true --query "Vpcs[0].VpcId" --output text)"
[ "$VPC_ID" != "None" ] || die "Aucun VPC par défaut dans ${REGION}."
SG_ID="$(aws ec2 describe-security-groups \
  --filters "Name=group-name,Values=${SG_NAME}" "Name=vpc-id,Values=${VPC_ID}" \
  --query "SecurityGroups[0].GroupId" --output text)"

# ------------------------------------------------------------------------------
# Suppression (fin de formation)
# ------------------------------------------------------------------------------
if [ "$ACTION" = "destroy" ]; then
  echo ""
  echo "ATTENTION : l'état Terraform du cluster (3 nœuds) est sur le disque de bootstrap."
  echo "Lancez d'abord « bootstrap cluster-destroy -y » dans CloudShell, sinon le cluster devra être supprimé à la main."
  if [ -n "$ID" ]; then
    step 2 "Résiliation de ${NAME} (${ID})"
    aws ec2 terminate-instances --instance-ids "$ID" >/dev/null
    aws ec2 wait instance-terminated --instance-ids "$ID"
  fi
  if [ "$SG_ID" != "None" ]; then
    step 3 "Suppression du groupe de sécurité ${SG_NAME}"
    aws ec2 delete-security-group --group-id "$SG_ID"
  fi
  ok "bootstrap supprimée."
  exit 0
fi

if [ -n "$ID" ]; then
  # ----------------------------------------------------------------------------
  step 2 "bootstrap existe déjà (${ID}, ${STATE}) : redémarrage"
  # ----------------------------------------------------------------------------
  if [ "$STATE" = "stopping" ]; then
    aws ec2 wait instance-stopped --instance-ids "$ID"
    STATE="stopped"
  fi
  [ "$STATE" = "stopped" ] && aws ec2 start-instances --instance-ids "$ID" >/dev/null
  CREATED=0
else
  # ----------------------------------------------------------------------------
  step 2 "Groupe de sécurité ${SG_NAME} (SSH uniquement)"
  # ----------------------------------------------------------------------------
  if [ "$SG_ID" = "None" ]; then
    SG_ID="$(aws ec2 create-security-group --group-name "$SG_NAME" \
      --description "Poste bootstrap de la formation Kubernetes (SSH)" --vpc-id "$VPC_ID" \
      --tag-specifications "ResourceType=security-group,Tags=[{Key=Name,Value=${SG_NAME}},{Key=Project,Value=${PROJECT_TAG}}]" \
      --query GroupId --output text)"
    aws ec2 authorize-security-group-ingress --group-id "$SG_ID" \
      --ip-permissions 'IpProtocol=tcp,FromPort=22,ToPort=22,IpRanges=[{CidrIp=0.0.0.0/0,Description="SSH et EC2 Instance Connect"}]' >/dev/null
    echo "   Créé : ${SG_ID}"
  else
    echo "   Déjà présent : ${SG_ID}"
  fi

  # ----------------------------------------------------------------------------
  step 3 "Lancement de ${NAME} (${INSTANCE_TYPE}, Ubuntu 24.04, 30 Gio, rôle ${PROFILE})"
  # ----------------------------------------------------------------------------
  AMI="$(aws ssm get-parameter \
    --name /aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id \
    --query Parameter.Value --output text)"

  KEY_OPT=()
  if aws ec2 describe-key-pairs --key-names vockey >/dev/null 2>&1; then
    KEY_OPT=(--key-name vockey)
  fi

  USER_DATA="$(mktemp)"
  cat >"$USER_DATA" <<EOF
#!/bin/bash
git clone --depth 1 ${REPO_URL} /home/ubuntu/formation
AUTO_CREATE_CLUSTER=${AUTO_CREATE_CLUSTER} bash ${INSTALL_SCRIPT}
EOF

  ID="$(aws ec2 run-instances \
    --image-id "$AMI" --instance-type "$INSTANCE_TYPE" "${KEY_OPT[@]}" \
    --security-group-ids "$SG_ID" \
    --iam-instance-profile "Name=${PROFILE}" \
    --block-device-mappings 'DeviceName=/dev/sda1,Ebs={VolumeSize=30,VolumeType=gp3,DeleteOnTermination=true}' \
    --metadata-options 'HttpTokens=required,HttpEndpoint=enabled' \
    --user-data "file://${USER_DATA}" \
    --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=${NAME}},{Key=Project,Value=${PROJECT_TAG}}]" \
    --query "Instances[0].InstanceId" --output text)" \
    || die "Lancement refusé (profil ${PROFILE} absent ? type d'instance non autorisé ?)."
  rm -f "$USER_DATA"
  CREATED=1
fi

# ------------------------------------------------------------------------------
step 4 "Attente de l'état running"
# ------------------------------------------------------------------------------
aws ec2 wait instance-running --instance-ids "$ID"
IP="$(aws ec2 describe-instances --instance-ids "$ID" --query "Reservations[0].Instances[0].PublicIpAddress" --output text)"

echo ""
ok "=================================================================="
ok " bootstrap en marche : ${ID} (${IP})"
ok "=================================================================="

# Commande « bootstrap » dans CloudShell (le dossier personnel de CloudShell est conservé)
mkdir -p "${HOME}/.local/bin"
curl -fsSL "${RAW_URL}/connect-bootstrap.sh" -o "${HOME}/.local/bin/bootstrap" \
  && chmod +x "${HOME}/.local/bin/bootstrap" \
  || die "Téléchargement de connect-bootstrap.sh impossible."
export PATH="${HOME}/.local/bin:${PATH}"

echo ""
echo "Tout se pilote depuis CloudShell avec la commande « bootstrap » :"
echo "  bootstrap                   terminal sur bootstrap (sortie : exit)"
echo "  bootstrap logs              suivi de l'installation"
echo "  bootstrap kubectl get nodes une commande, sans ouvrir de terminal"
echo ""
if [ "$CREATED" -eq 1 ]; then
  if [ "$AUTO_CREATE_CLUSTER" = "1" ]; then
    echo "Installation en cours : outils (3 min) puis cluster kubeadm (environ 10 min)."
  else
    echo "Installation des outils en cours (3 min), sans cluster."
  fi
  echo "Suivi du journal ci-dessous (Ctrl+C pour le quitter, l'installation continue) :"
  echo ""
  # </dev/tty : sous « curl | bash », l'entrée standard est le script lui-même
  bootstrap logs </dev/tty || true
else
  echo "Installation du premier démarrage encore en cours ?  bootstrap logs"
  echo "Sinon, redémarrez le cluster :                       bootstrap cluster-create"
fi
