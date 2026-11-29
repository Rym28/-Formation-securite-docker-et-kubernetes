#!/usr/bin/env bash
# ==============================================================================
# Atelier 14 — Prérequis hors cluster (à lancer sur bootstrap)
# ------------------------------------------------------------------------------
# Trivy (vérifié par empreinte SHA-256) et Docker Bench for Security (vérifié par
# l'empreinte du commit de son tag) en versions épinglées : un outil d'audit
# téléchargé sans vérification est lui-même un risque de chaîne d'approvisionnement.
# kube-bench n'est pas installé ici : il tourne dans le cluster (image épinglée).
# Relançable : un outil déjà présent dans la bonne version est sauté.
# Usage : bash scripts/starter/01-installer-prerequis.sh
# ==============================================================================
set -euo pipefail

TRIVY_VERSION=0.76.2
DOCKER_BENCH_VERSION=1.6.0
DOCKER_BENCH_COMMIT=b7a5284ce47cfa0a23c1704d86060a8ec7c8e88b   # commit du tag v1.6.0
OUTILS="$HOME/outils"

echo "==> Outils de base attendus sur bootstrap (installés à l'atelier 00)"
manque=0
for outil in kubectl helm docker curl git terraform ssh; do
  if command -v "$outil" >/dev/null 2>&1; then
    echo "    $outil : présent"
  else
    echo "    $outil : ABSENT"
    manque=1
  fi
done
if [ "$manque" -ne 0 ]; then
  echo "ERREUR : un outil de base manque. L'instance bootstrap de l'atelier 00 les fournit tous :" >&2
  echo "         vérifie que tu travailles bien sur bootstrap (et pas sur un nœud du cluster)." >&2
  exit 1
fi
docker info >/dev/null 2>&1 || { echo "ERREUR : Docker ne répond pas (groupe docker ? relance ta session)." >&2; exit 1; }

echo "==> Paquets Ubuntu de l'atelier (jq, openssl, column)"
paquets=()
command -v jq >/dev/null 2>&1 || paquets+=(jq)
command -v openssl >/dev/null 2>&1 || paquets+=(openssl)
command -v column >/dev/null 2>&1 || paquets+=(bsdextrautils)
if [ "${#paquets[@]}" -eq 0 ]; then
  echo "    déjà installés"
else
  sudo apt-get update -qq
  sudo apt-get install -y -qq "${paquets[@]}" >/dev/null
  echo "    installés : ${paquets[*]}"
fi

mkdir -p "$OUTILS"

echo "==> Trivy ${TRIVY_VERSION}"
if trivy --version 2>/dev/null | grep -q "Version: ${TRIVY_VERSION}$"; then
  echo "    déjà installé"
else
  cd "$OUTILS"
  curl -sSLO "https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz"
  curl -sSLO "https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/trivy_${TRIVY_VERSION}_checksums.txt"
  grep " trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz$" "trivy_${TRIVY_VERSION}_checksums.txt" | sha256sum -c -
  tar -xzf "trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz" trivy
  sudo install -m 0755 trivy /usr/local/bin/trivy
  rm -f trivy
fi

echo "==> Docker Bench for Security ${DOCKER_BENCH_VERSION} (~/outils/docker-bench-security)"
DB="$OUTILS/docker-bench-security"
if [ -d "$DB/.git" ] && [ "$(git -C "$DB" rev-parse HEAD)" = "$DOCKER_BENCH_COMMIT" ]; then
  echo "    déjà présent"
else
  rm -rf "$DB"
  git clone -q --depth 1 --branch "v${DOCKER_BENCH_VERSION}" \
    https://github.com/docker/docker-bench-security.git "$DB"
  if [ "$(git -C "$DB" rev-parse HEAD)" != "$DOCKER_BENCH_COMMIT" ]; then
    rm -rf "$DB"
    echo "ERREUR : le tag v${DOCKER_BENCH_VERSION} ne pointe pas sur le commit attendu : téléchargement refusé." >&2
    exit 1
  fi
  echo "    commit ${DOCKER_BENCH_COMMIT} vérifié"
fi

echo "==> Versions"
kubectl version --client 2>/dev/null | sed -n 1p
helm version --short
docker version --format 'Docker {{.Server.Version}}'
trivy --version | sed -n 1p
ls "$DB/docker-bench-security.sh"

echo "==> Prérequis de l'atelier 14 installés. Lance maintenant 02-preparer-environnement.sh."
