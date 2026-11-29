#!/usr/bin/env bash
# ==============================================================================
# Atelier 02 — Installer les prérequis sur bootstrap
# ------------------------------------------------------------------------------
# Outils de base attendus (installés par bootstrap-ec2.sh, atelier 00) :
# Docker, Docker Compose, git, jq, curl, ss. Seul ajout de cet atelier :
# capsh (paquet Ubuntu libcap2-bin), pour décoder les capabilities (exercice 2),
# installé depuis les dépôts signés d'Ubuntu.
# Relançable : un outil déjà présent est sauté.
# Usage : bash scripts/starter/01-installer-prerequis.sh
# ==============================================================================
set -euo pipefail

MANQUE=0
verifier() {
  # $1 = commande, $2 = d'où elle vient
  if command -v "$1" >/dev/null 2>&1; then
    echo "    ok : $1"
  else
    echo "    MANQUANT : $1 ($2)" >&2
    MANQUE=1
  fi
}

echo "==> Outils de base de bootstrap"
verifier docker "Docker Engine, installé par bootstrap-ec2.sh"
verifier git    "paquet Ubuntu git"
verifier jq     "paquet Ubuntu jq"
verifier curl   "paquet Ubuntu curl"
verifier ss     "paquet Ubuntu iproute2"

echo "==> Docker Compose et accès au démon Docker"
if docker compose version >/dev/null 2>&1; then
  echo "    ok : $(docker compose version --short 2>/dev/null || echo 'docker compose')"
else
  echo "    MANQUANT : le plugin docker compose (paquet docker-compose-plugin)" >&2
  MANQUE=1
fi
if docker info >/dev/null 2>&1; then
  echo "    ok : démon Docker $(docker version --format '{{.Server.Version}}')"
else
  echo "    ERREUR : le démon Docker est injoignable. Si tu viens d'être ajouté au groupe" >&2
  echo "             docker, ferme ta session SSH et reconnecte-toi (ou lance 'newgrp docker')." >&2
  MANQUE=1
fi

if [ "$MANQUE" -ne 0 ]; then
  echo "==> Prérequis incomplets : relance 'sudo bash ~/formation/labs/00-Installation-Cluster/scripts/bootstrap-ec2.sh'" >&2
  echo "    ou installe les paquets manquants, puis relance ce script." >&2
  exit 1
fi

echo "==> capsh (paquet libcap2-bin)"
if command -v capsh >/dev/null 2>&1; then
  echo "    déjà installé"
else
  sudo apt-get update -qq
  sudo apt-get install -y -qq libcap2-bin >/dev/null
  command -v capsh >/dev/null && echo "    installé"
fi

echo "==> Espace disque"
LIBRE_GO=$(df -BG --output=avail / | tail -1 | tr -dc '0-9')
if [ "${LIBRE_GO:-0}" -lt 8 ]; then
  echo "    ATTENTION : ${LIBRE_GO} Go libres sur / ; prévois au moins 8 Go (images Maven/JDK)." >&2
  echo "    Libère de la place avec 'docker system prune' si besoin." >&2
else
  echo "    ok : ${LIBRE_GO} Go libres"
fi

echo
echo "==> Prérequis de l'atelier 02 installés. Lance maintenant 02-preparer-environnement.sh."
