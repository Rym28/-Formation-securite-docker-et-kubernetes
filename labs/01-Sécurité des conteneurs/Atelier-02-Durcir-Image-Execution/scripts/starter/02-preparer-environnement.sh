#!/usr/bin/env bash
# ==============================================================================
# Atelier 02 — Préparer le point de départ (Linux, macOS)
#   - copie fraîche de campus-app dans ~/campus-app (ton travail est sauvegardé),
#     avec ton securite/RISQUES.md (atelier 01) ou son gabarit ;
#   - pile d'origine démarrée, image backend nommée campus-backend:1.0.0,
#     image frontend d'origine campus-frontend:1.0.0 ;
#   - Dockerfiles d'origine conservés dans securite/origine/ ;
#   - fichiers à compléter : backend/Dockerfile (durci, à trous),
#     docker-compose.securise.yml (à trous), securite/demo-contexte.Dockerfile.
# Relançable. Usage (dossier de l'atelier) : bash scripts/starter/02-preparer-environnement.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"
FICHIERS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/fichiers"

docker info >/dev/null 2>&1 || erreur "démon Docker injoignable : démarre Docker, puis lance 01-installer-prerequis.sh."

arreter_piles_campus
copie_campus
mkdir -p "$APP/securite"
cp -R "$FICHIERS/securite/." "$APP/securite/"
if [ -n "$SAUVEGARDE" ] && [ -f "$SAUVEGARDE/securite/RISQUES.md" ]; then
  cp "$SAUVEGARDE/securite/RISQUES.md" "$APP/securite/RISQUES.md"
  echo "    ton livrable securite/RISQUES.md est repris de la sauvegarde"
fi

etape "Démarrage de la pile d'origine (build Maven : quelques minutes)"
cd "$APP"
docker compose -f docker-compose.local.yml up -d --build
docker tag campus-app-campus-backend:latest campus-backend:1.0.0

etape "Dockerfiles d'origine dans securite/origine/ et image campus-frontend:1.0.0"
mkdir -p securite/origine
cp backend/Dockerfile securite/origine/backend-1.0.0.Dockerfile
cp frontend/Dockerfile securite/origine/frontend-1.0.0.Dockerfile
docker build -q -t campus-frontend:1.0.0 -f securite/origine/frontend-1.0.0.Dockerfile frontend >/dev/null

etape "Fichiers à compléter"
cp "$FICHIERS/a-completer/backend.Dockerfile" backend/Dockerfile
cp "$FICHIERS/a-completer/demo-contexte.Dockerfile" securite/demo-contexte.Dockerfile
cp "$FICHIERS/a-completer/docker-compose.securise.yml" docker-compose.securise.yml
echo "    backend/Dockerfile, docker-compose.securise.yml, securite/demo-contexte.Dockerfile"

etape "Attente de l'API (jusqu'à 4 min)"
for _ in $(seq 1 48); do
  curl -fs http://localhost:8081/api/departments >/dev/null 2>&1 && break
  sleep 5
done

etape "Vérification"
docker compose -f docker-compose.local.yml ps --format '{{.Service}} {{.State}}'
EN_COURS=$(docker compose -f docker-compose.local.yml ps --status running -q | wc -l | tr -d ' ')
[ "$EN_COURS" -eq 5 ] || erreur "$EN_COURS service(s) sur 5 démarrés (docker compose -f docker-compose.local.yml logs)"
docker image inspect campus-backend:1.0.0 campus-frontend:1.0.0 >/dev/null || erreur "images campus-backend:1.0.0 ou campus-frontend:1.0.0 absentes"
curl -fs http://localhost:8081/api/departments >/dev/null || erreur "l'API ne répond pas sur http://localhost:8081 (docker logs campus-backend-local)"
echo "    API campus-app joignable sur http://localhost:8081"

echo
etape "Environnement prêt pour l'atelier 02"
