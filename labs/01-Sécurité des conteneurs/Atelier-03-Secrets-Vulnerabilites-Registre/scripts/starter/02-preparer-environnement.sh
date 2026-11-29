#!/usr/bin/env bash
# ==============================================================================
# Atelier 03 — Préparer le point de départ
# ------------------------------------------------------------------------------
# Recrée l'état de fin de l'atelier 02, sans supposer qu'il a été fait :
#   - copie fraîche de campus-app dans ~/campus-app ;
#   - Dockerfiles d'origine conservés dans securite/origine/ ;
#   - images d'origine campus-backend:1.0.0 et campus-frontend:1.0.0 ;
#   - fichiers durcis de l'atelier 02 (fichiers/) : Dockerfiles backend et
#     frontend, backend/.dockerignore, docker-compose.securise.yml (avec ses deux
#     mots de passe « PROVISOIRE »), gabarit securite/RISQUES.md ;
#   - images de base épinglées par digest, calculés sur cette machine ;
#   - images durcies campus-backend:1.1.0 et campus-frontend:1.1.0 ;
#   - pile durcie (projet campus-sec) démarrée.
# Ton travail précédent (~/campus-app) est sauvegardé, jamais écrasé.
# Relançable : chaque exécution remet l'atelier à son point de départ.
# Usage : bash scripts/starter/02-preparer-environnement.sh
# ==============================================================================
set -euo pipefail

STARTER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORMATION="$(cd "$STARTER/../../../../.." && pwd)"
SOURCE_APP="$FORMATION/campus-app"
APP="$HOME/campus-app"
SAUVEGARDE=""

[ -f "$SOURCE_APP/docker-compose.local.yml" ] || {
  echo "ERREUR : campus-app introuvable dans $FORMATION (attendu : $SOURCE_APP)." >&2
  echo "         Lance ce script depuis le dépôt de formation cloné (ex. ~/formation)." >&2
  exit 1
}
docker info >/dev/null 2>&1 || {
  echo "ERREUR : démon Docker injoignable. Lance d'abord 01-installer-prerequis.sh." >&2
  exit 1
}

# Digest (sha256:…) d'une image de base, tirée depuis son registre
digest() {
  docker pull -q "$1" >/dev/null
  docker inspect --format '{{index .RepoDigests 0}}' "$1" | cut -d@ -f2
}

echo "==> Arrêt des piles campus-app d'un passage précédent (conteneurs, réseaux, volumes)"
for projet in campus-app campus-sec; do
  docker ps -aq --filter "label=com.docker.compose.project=$projet" | xargs -r docker rm -f >/dev/null
  docker network ls -q --filter "label=com.docker.compose.project=$projet" | xargs -r docker network rm >/dev/null
  docker volume ls -q --filter "label=com.docker.compose.project=$projet" | xargs -r docker volume rm >/dev/null
done
docker rm -f backend-durci >/dev/null 2>&1 || true

echo "==> Nettoyage des artefacts de démonstration de cet atelier"
docker rmi campus-backend:fuite >/dev/null 2>&1 || true
rm -rf /tmp/fuite /tmp/df-orig /tmp/id-avant

if [ -e "$APP" ]; then
  SAUVEGARDE="$HOME/campus-app.sauvegarde-$(date +%Y%m%d-%H%M%S)"
  mv "$APP" "$SAUVEGARDE"
  echo "==> Ton travail précédent est sauvegardé dans $SAUVEGARDE"
fi

echo "==> Copie fraîche de campus-app et Dockerfiles d'origine"
cp -r "$SOURCE_APP" "$APP"
cd "$APP"
mkdir -p securite/origine
cp backend/Dockerfile securite/origine/backend-1.0.0.Dockerfile
cp frontend/Dockerfile securite/origine/frontend-1.0.0.Dockerfile

echo "==> Images d'origine 1.0.0 (build Maven : quelques minutes)"
docker build -q -t campus-backend:1.0.0 backend >/dev/null
docker build -q -t campus-frontend:1.0.0 frontend >/dev/null

echo "==> Fichiers de fin d'atelier 02"
cp -r "$STARTER/fichiers/." "$APP/"
if [ -n "$SAUVEGARDE" ] && [ -f "$SAUVEGARDE/securite/RISQUES.md" ]; then
  cp "$SAUVEGARDE/securite/RISQUES.md" securite/RISQUES.md
  echo "    ton livrable securite/RISQUES.md est repris de la sauvegarde"
fi

echo "==> Épinglage des images de base par digest"
MAVEN_DIGEST=$(digest maven:3.9.11-eclipse-temurin-21)
JRE_DIGEST=$(digest eclipse-temurin:21-jre-alpine)
NGINX_DIGEST=$(digest nginxinc/nginx-unprivileged:1.27-alpine)
PG_DIGEST=$(digest postgres:16-alpine)
sed -i "s|<DIGEST_MAVEN>|$MAVEN_DIGEST|; s|<DIGEST_JRE>|$JRE_DIGEST|" backend/Dockerfile
sed -i "s|<DIGEST_NGINX>|$NGINX_DIGEST|" frontend/Dockerfile
sed -i "s|<DIGEST_POSTGRES>|$PG_DIGEST|" docker-compose.securise.yml

echo "==> Images durcies 1.1.0"
docker build -q -t campus-backend:1.1.0 backend >/dev/null
docker build -q -t campus-frontend:1.1.0 frontend >/dev/null

echo "==> Démarrage de la pile durcie (attente des healthchecks)"
docker compose -f docker-compose.securise.yml up -d --wait --wait-timeout 300

echo "==> Vérification"
docker compose -f docker-compose.securise.yml ps --format '{{.Service}} {{.State}} {{.Health}}'
for img in campus-backend:1.0.0 campus-backend:1.1.0 campus-frontend:1.0.0 campus-frontend:1.1.0; do
  docker image inspect "$img" >/dev/null 2>&1 || { echo "ERREUR : image $img absente" >&2; exit 1; }
  echo "    image $img présente"
done
[ "$(grep -c '@sha256:' backend/Dockerfile)" -eq 2 ] || { echo "ERREUR : le Dockerfile backend devrait contenir 2 digests" >&2; exit 1; }
[ "$(grep -c 'PROVISOIRE' docker-compose.securise.yml)" -eq 2 ] || { echo "ERREUR : 2 lignes PROVISOIRE attendues dans le compose" >&2; exit 1; }
[ "$(docker run --rm --entrypoint id campus-backend:1.1.0 -u)" = "10001" ] || { echo "ERREUR : campus-backend:1.1.0 ne tourne pas en UID 10001" >&2; exit 1; }
curl -fs http://127.0.0.1:8081/api/departments >/dev/null \
  || { echo "ERREUR : l'API ne répond pas sur http://127.0.0.1:8081 (docker compose -f docker-compose.securise.yml logs)" >&2; exit 1; }
echo "    pile durcie joignable sur http://127.0.0.1:8081"
command -v trivy >/dev/null && echo "    $(trivy --version | sed -n 1p)" \
  || echo "    ATTENTION : Trivy absent, lance 01-installer-prerequis.sh" >&2

echo
echo "==> Environnement prêt pour l'atelier 03"
