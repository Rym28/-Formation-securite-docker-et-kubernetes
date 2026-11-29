#!/usr/bin/env bash
# ==============================================================================
# Atelier 04 — Préparer le point de départ
# ------------------------------------------------------------------------------
# Recrée l'état de fin de l'atelier 03, sans supposer qu'il a été fait :
#   - copie fraîche de campus-app dans ~/campus-app, SANS dépôt Git ;
#   - Dockerfiles d'origine conservés dans securite/origine/ ;
#   - fichiers de fin d'atelier 03 (fichiers/) : Dockerfiles durcis,
#     backend/.dockerignore, docker-compose.securise.yml avec ses secrets,
#     .trivyignore, gabarit securite/RISQUES.md ;
#   - images de base épinglées par digest, calculés sur cette machine ;
#   - secret d'exécution secrets/db_password (hors image, ignoré par Git) ;
#   - pom.xml corrigé : versions forcées supprimées, Spring Boot 3.5.16.
# Aucun build local : le pipeline GitHub Actions construit l'image lui-même.
# Ton travail précédent (~/campus-app, y compris son .git) est sauvegardé.
# Relançable : chaque exécution remet l'atelier à son point de départ.
# Usage : bash scripts/starter/02-preparer-environnement.sh
# ==============================================================================
set -euo pipefail

SPRING_BOOT_VERSION=3.5.16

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
command -v openssl >/dev/null || { echo "ERREUR : openssl absent. Lance d'abord 01-installer-prerequis.sh." >&2; exit 1; }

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

echo "==> Fichiers de fin d'atelier 03"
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

echo "==> Secret d'exécution hors de l'image et hors de Git (atelier 03, exercice 1, étape 2)"
mkdir -p secrets && chmod 700 secrets
openssl rand -base64 24 | tr -d '\r\n' > secrets/db_password
chmod 644 secrets/db_password
printf 'secrets/\n.env\n*.tar\n' >> .gitignore

echo "==> Dépendances corrigées (atelier 03, exercice 2, étape 2) : Spring Boot ${SPRING_BOOT_VERSION}"
sed -i '/<artifactId>micrometer-registry-prometheus<\/artifactId>/{n;/<version>/d}' backend/pom.xml
sed -i '/<artifactId>postgresql<\/artifactId>/{n;/<version>/d}' backend/pom.xml
sed -i "0,/<version>3.2.4<\/version>/s//<version>${SPRING_BOOT_VERSION}<\/version>/" backend/pom.xml
# Spring Boot 3.5 n'a plus de version libre après 3.5.16 : surcharge des bibliothèques corrigées depuis (atelier 03)
grep -q "<tomcat.version>" backend/pom.xml || sed -i 's#<properties>#<properties>\n    <tomcat.version>10.1.62</tomcat.version>\n    <jackson-bom.version>2.21.9</jackson-bom.version>\n    <postgresql.version>42.7.15</postgresql.version>#' backend/pom.xml

echo "==> Vérification"
[ "$(grep -c '@sha256:' backend/Dockerfile)" -eq 2 ] || { echo "ERREUR : le Dockerfile backend devrait contenir 2 digests" >&2; exit 1; }
grep -A1 'spring-boot-starter-parent' backend/pom.xml | grep -q "<version>${SPRING_BOOT_VERSION}</version>" \
  || { echo "ERREUR : parent Spring Boot non passé en ${SPRING_BOOT_VERSION}" >&2; exit 1; }
! grep -q '<version>42.6.0</version>' backend/pom.xml || { echo "ERREUR : pilote postgresql encore forcé en 42.6.0" >&2; exit 1; }
! grep -q 'PASSWORD: ' docker-compose.securise.yml || { echo "ERREUR : mot de passe en clair dans le compose" >&2; exit 1; }
for f in secrets/db_password .trivyignore securite/RISQUES.md backend/.dockerignore; do
  [ -f "$f" ] || { echo "ERREUR : $f manquant" >&2; exit 1; }
done
grep -qx 'secrets/' .gitignore || { echo "ERREUR : secrets/ non ignoré par Git" >&2; exit 1; }
[ ! -d .git ] || { echo "ERREUR : ~/campus-app ne devrait pas encore être un dépôt Git" >&2; exit 1; }
docker compose -f docker-compose.securise.yml config -q || { echo "ERREUR : docker-compose.securise.yml invalide" >&2; exit 1; }
echo "    2 digests, Spring Boot ${SPRING_BOOT_VERSION}, aucun mot de passe en clair, secrets/ ignoré, pas de dépôt Git"

echo
echo "==> Environnement prêt pour l'atelier 04"
