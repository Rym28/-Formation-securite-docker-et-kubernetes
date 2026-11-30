#!/usr/bin/env bash
# ==============================================================================
# Atelier 03 — Préparer le point de départ (Linux, macOS)
# Recrée l'état de fin de l'atelier 02, sans supposer qu'il a été fait :
#   - copie fraîche de campus-app dans ~/campus-app (ton travail est sauvegardé) ;
#   - images d'origine 1.0.0 et durcies 1.1.0 (bases épinglées par digest) ;
#   - pile durcie démarrée, avec ses deux mots de passe « PROVISOIRE » ;
#   - secret d'exécution secrets/db_password (hors image, ignoré par Git) ;
#   - fichiers de l'atelier : securite/demo-secret/, securite/*.jq.
# Relançable. Usage (dossier de l'atelier) : bash scripts/starter/02-preparer-environnement.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"
FICHIERS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/fichiers"

docker info >/dev/null 2>&1 || erreur "démon Docker injoignable : démarre Docker, puis lance 01-installer-prerequis.sh."

arreter_piles_campus
etape "Nettoyage des artefacts de démonstration de cet atelier"
docker rmi campus-backend:fuite >/dev/null 2>&1 || true
copie_campus
cd "$APP"

etape "Dockerfiles d'origine et images 1.0.0 (build Maven : quelques minutes)"
mkdir -p securite/origine
cp backend/Dockerfile securite/origine/backend-1.0.0.Dockerfile
cp frontend/Dockerfile securite/origine/frontend-1.0.0.Dockerfile
docker build -q -t campus-backend:1.0.0 backend >/dev/null
docker build -q -t campus-frontend:1.0.0 frontend >/dev/null

etape "Fichiers de fin d'atelier 02 et fichiers de l'atelier 03"
cp -R "$FICHIERS/." "$APP/"
if [ -n "$SAUVEGARDE" ] && [ -f "$SAUVEGARDE/securite/RISQUES.md" ]; then
  cp "$SAUVEGARDE/securite/RISQUES.md" securite/RISQUES.md
  echo "    ton livrable securite/RISQUES.md est repris de la sauvegarde"
fi

etape "Épinglage des images de base par digest"
remplacer backend/Dockerfile "s|<DIGEST_MAVEN>|$(digest maven:3.9.11-eclipse-temurin-21)|" "s|<DIGEST_JRE>|$(digest eclipse-temurin:21-jre-alpine)|"
remplacer frontend/Dockerfile "s|<DIGEST_NGINX>|$(digest nginxinc/nginx-unprivileged:1.27-alpine)|"
remplacer docker-compose.securise.yml "s|<DIGEST_POSTGRES>|$(digest postgres:16-alpine)|"

etape "Images durcies 1.1.0"
docker build -q -t campus-backend:1.1.0 backend >/dev/null
docker build -q -t campus-frontend:1.1.0 frontend >/dev/null

etape "Secret d'exécution secrets/db_password (hors image, ignoré par Git)"
mkdir -p secrets && chmod 700 secrets
head -c 18 /dev/urandom | base64 | tr -d '\r\n' > secrets/db_password
chmod 644 secrets/db_password
printf 'secrets/\n.env\n*.tar\n' > .gitignore

etape "Démarrage de la pile durcie (attente des healthchecks)"
docker compose -f docker-compose.securise.yml up -d --wait --wait-timeout 300

etape "Vérification"
docker compose -f docker-compose.securise.yml ps --format '{{.Service}} {{.State}} {{.Health}}'
for img in campus-backend:1.0.0 campus-backend:1.1.0 campus-frontend:1.0.0 campus-frontend:1.1.0; do
  docker image inspect "$img" >/dev/null 2>&1 || erreur "image $img absente"
done
[ "$(grep -c 'PROVISOIRE' docker-compose.securise.yml)" -eq 2 ] || erreur "2 lignes PROVISOIRE attendues dans le compose"
[ "$(docker run --rm --entrypoint id campus-backend:1.1.0 -u)" = "10001" ] || erreur "campus-backend:1.1.0 ne tourne pas en UID 10001"
curl -fs http://127.0.0.1:8081/api/departments >/dev/null || erreur "l'API ne répond pas sur http://127.0.0.1:8081"
echo "    4 images présentes, pile durcie joignable sur http://127.0.0.1:8081"
if command -v trivy >/dev/null; then echo "    $(trivy --version | sed -n 1p)"; else echo "    ATTENTION : Trivy absent, lance 01-installer-prerequis.sh" >&2; fi

echo
etape "Environnement prêt pour l'atelier 03"
