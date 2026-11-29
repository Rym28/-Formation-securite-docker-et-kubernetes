#!/usr/bin/env bash
# ==============================================================================
# Atelier 01 — Préparer le point de départ
# ------------------------------------------------------------------------------
# Point de départ : une copie fraîche et non durcie de campus-app dans
# ~/campus-app, avec un dossier securite/ vide, et aucune pile campus en cours
# d'exécution (l'exercice 1 démarre lui-même la pile d'origine).
# Ton travail précédent (~/campus-app) est sauvegardé, jamais écrasé.
# Relançable : chaque exécution remet l'atelier à son point de départ.
# Usage : bash scripts/starter/02-preparer-environnement.sh
# ==============================================================================
set -euo pipefail

STARTER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORMATION="$(cd "$STARTER/../../../../.." && pwd)"
SOURCE_APP="$FORMATION/campus-app"
APP="$HOME/campus-app"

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

echo "==> Copie fraîche de campus-app dans $APP"
cp -r "$SOURCE_APP" "$APP"
mkdir -p "$APP/securite"

echo "==> Vérification"
for f in backend/Dockerfile backend/pom.xml frontend/Dockerfile docker-compose.local.yml; do
  [ -f "$APP/$f" ] || { echo "ERREUR : $APP/$f manquant" >&2; exit 1; }
done
[ -d "$APP/securite" ] || { echo "ERREUR : $APP/securite manquant" >&2; exit 1; }
if docker ps -q --filter "label=com.docker.compose.project=campus-app" | grep -q .; then
  echo "ERREUR : une pile campus-app tourne encore" >&2; exit 1
fi
ls "$APP"

echo
echo "==> Environnement prêt pour l'atelier 01"
