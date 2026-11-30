#!/usr/bin/env bash
# ==============================================================================
# Atelier 05 — Préparer le point de départ (Linux, macOS)
# Recrée l'état de fin de l'atelier 03, sans supposer qu'il a été fait :
#   - copie fraîche de campus-app dans ~/campus-app, SANS dépôt Git
#     (ton travail, y compris son .git, est sauvegardé) ;
#   - Dockerfiles durcis (bases épinglées par digest), compose à secrets,
#     .trivyignore avec ses exceptions datées, secret secrets/db_password ;
#   - pom.xml corrigé : versions forcées supprimées, Spring Boot 3.5.16 + surcharges ;
#   - notifier tel que livré (Dockerfile d'origine aussi dans securite/origine/) ;
#   - gabarit securite/POLITIQUE-ANALYSE-IMAGES.md et workflow securite/ci/scan-pr-classes.yml (à trous).
# Aucun build local : le pipeline GitHub Actions construit l'image lui-même.
# Relançable. Usage (dossier de l'atelier) : bash scripts/starter/02-preparer-environnement.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"
FICHIERS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/fichiers"
SPRING_BOOT_VERSION=3.5.16

docker info >/dev/null 2>&1 || erreur "démon Docker injoignable : démarre Docker, puis lance 01-installer-prerequis.sh."

arreter_piles_campus
copie_campus
cd "$APP"

etape "Dockerfiles d'origine conservés dans securite/origine/"
mkdir -p securite/origine
cp backend/Dockerfile securite/origine/backend-1.0.0.Dockerfile
cp frontend/Dockerfile securite/origine/frontend-1.0.0.Dockerfile
cp notifier/Dockerfile securite/origine/Dockerfile.notifier

etape "Fichiers de fin d'atelier 03 et fichiers de l'atelier 05"
cp -R "$FICHIERS/." "$APP/"
if [ -n "$SAUVEGARDE" ] && [ -f "$SAUVEGARDE/securite/RISQUES.md" ]; then
  cp "$SAUVEGARDE/securite/RISQUES.md" securite/RISQUES.md
  echo "    ton livrable securite/RISQUES.md est repris de la sauvegarde"
fi

etape "Épinglage des images de base par digest"
remplacer backend/Dockerfile "s|<DIGEST_MAVEN>|$(digest maven:3.9.11-eclipse-temurin-21)|" "s|<DIGEST_JRE>|$(digest eclipse-temurin:21-jre-alpine)|"
remplacer frontend/Dockerfile "s|<DIGEST_NGINX>|$(digest nginxinc/nginx-unprivileged:1.27-alpine)|"
remplacer docker-compose.securise.yml "s|<DIGEST_POSTGRES>|$(digest postgres:16-alpine)|"

etape "Secret d'exécution secrets/db_password (hors image, ignoré par Git)"
mkdir -p secrets && chmod 700 secrets
head -c 18 /dev/urandom | base64 | tr -d '\r\n' > secrets/db_password
chmod 644 secrets/db_password
printf 'secrets/\n.env\n*.tar\n' > .gitignore

etape "Dépendances corrigées (atelier 03) : Spring Boot ${SPRING_BOOT_VERSION}"
# perl est présent sous Linux et macOS : mêmes remplacements sur plusieurs lignes partout
perl -0pi -e 's#(<artifactId>(micrometer-registry-prometheus|postgresql)</artifactId>)\n[ \t]*<version>[^<]*</version>#$1#g' backend/pom.xml
perl -0pi -e "s#<version>3\.2\.4</version>#<version>${SPRING_BOOT_VERSION}</version>#" backend/pom.xml
grep -q "<tomcat.version>" backend/pom.xml || perl -0pi -e 's#<properties>#<properties>\n    <tomcat.version>10.1.62</tomcat.version>\n    <jackson-bom.version>2.21.9</jackson-bom.version>\n    <postgresql.version>42.7.15</postgresql.version>#' backend/pom.xml

etape "Vérification"
[ "$(grep -c '@sha256:' backend/Dockerfile)" -eq 2 ] || erreur "le Dockerfile backend devrait contenir 2 digests"
grep -A1 'spring-boot-starter-parent' backend/pom.xml | grep -q "<version>${SPRING_BOOT_VERSION}</version>" || erreur "parent Spring Boot non passé en ${SPRING_BOOT_VERSION}"
! grep -q '<version>42.6.0</version>' backend/pom.xml || erreur "pilote postgresql encore forcé en 42.6.0"
! grep -q 'PASSWORD: ' docker-compose.securise.yml || erreur "mot de passe en clair dans le compose"
for f in secrets/db_password .trivyignore securite/RISQUES.md backend/.dockerignore securite/POLITIQUE-ANALYSE-IMAGES.md securite/ci/scan-pr-classes.yml notifier/Dockerfile; do
  [ -f "$f" ] || erreur "$f manquant"
done
[ ! -d .git ] || erreur "~/campus-app ne devrait pas encore être un dépôt Git"
docker compose -f docker-compose.securise.yml config -q || erreur "docker-compose.securise.yml invalide"
echo "    2 digests, Spring Boot ${SPRING_BOOT_VERSION}, aucun mot de passe en clair, secrets/ ignoré, pas de dépôt Git"

echo
etape "Environnement prêt pour l'atelier 05"
