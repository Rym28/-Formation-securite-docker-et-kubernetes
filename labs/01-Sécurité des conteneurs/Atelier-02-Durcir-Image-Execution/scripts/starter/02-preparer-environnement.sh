#!/usr/bin/env bash
# ==============================================================================
# Atelier 02 — Préparer le point de départ
# ------------------------------------------------------------------------------
# Recrée l'état de fin de l'atelier 01, sans supposer qu'il a été fait :
#   - copie fraîche et non durcie de campus-app dans ~/campus-app ;
#   - gabarit securite/RISQUES.md (ou ton RISQUES.md précédent s'il existe) ;
#   - pile d'origine (docker-compose.local.yml) démarrée : le conteneur
#     campus-backend-local et le réseau campus-app_default sont utilisés ;
#   - image de référence campus-backend:1.0.0.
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

echo "==> Copie fraîche de campus-app et fichiers de fin d'atelier 01"
cp -r "$SOURCE_APP" "$APP"
cp -r "$STARTER/fichiers/." "$APP/"
if [ -n "$SAUVEGARDE" ] && [ -f "$SAUVEGARDE/securite/RISQUES.md" ]; then
  cp "$SAUVEGARDE/securite/RISQUES.md" "$APP/securite/RISQUES.md"
  echo "    ton livrable securite/RISQUES.md est repris de la sauvegarde"
fi

echo "==> Démarrage de la pile d'origine (build Maven : quelques minutes)"
cd "$APP"
docker compose -f docker-compose.local.yml up -d --build
docker tag campus-app-campus-backend:latest campus-backend:1.0.0

echo "==> Attente de l'API (jusqu'à 4 min)"
for _ in $(seq 1 48); do
  curl -fs http://localhost:8081/api/departments >/dev/null 2>&1 && break
  sleep 5
done

echo "==> Vérification"
docker compose -f docker-compose.local.yml ps --format '{{.Service}} {{.State}}'
EN_COURS=$(docker compose -f docker-compose.local.yml ps --status running -q | wc -l)
[ "$EN_COURS" -eq 5 ] || { echo "ERREUR : $EN_COURS service(s) sur 5 démarrés (docker compose -f docker-compose.local.yml logs)" >&2; exit 1; }
docker images campus-backend:1.0.0 --format '    image {{.Repository}}:{{.Tag}} ({{.Size}})'
docker network inspect campus-app_default >/dev/null || { echo "ERREUR : réseau campus-app_default absent" >&2; exit 1; }
[ -f securite/RISQUES.md ] || { echo "ERREUR : securite/RISQUES.md absent" >&2; exit 1; }
curl -fs http://localhost:8081/api/departments >/dev/null \
  || { echo "ERREUR : l'API ne répond pas sur http://localhost:8081 (docker logs campus-backend-local)" >&2; exit 1; }
echo "    API campus-app joignable sur http://localhost:8081"

echo
echo "==> Environnement prêt pour l'atelier 02"
