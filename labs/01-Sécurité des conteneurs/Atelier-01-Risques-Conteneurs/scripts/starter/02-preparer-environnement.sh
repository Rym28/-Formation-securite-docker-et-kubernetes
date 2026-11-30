#!/usr/bin/env bash
# ==============================================================================
# Atelier 01 — Préparer le point de départ (Linux, macOS)
# Copie fraîche et non durcie de campus-app dans ~/campus-app, avec un dossier
# securite/ vide, et aucune pile campus en cours d'exécution.
# Ton travail précédent est sauvegardé, jamais écrasé. Relançable.
# Usage (dossier de l'atelier) : bash scripts/starter/02-preparer-environnement.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"

docker info >/dev/null 2>&1 || erreur "démon Docker injoignable : démarre Docker, puis lance 01-installer-prerequis.sh."

arreter_piles_campus
copie_campus
mkdir -p "$APP/securite"

etape "Vérification"
for f in backend/Dockerfile backend/pom.xml frontend/Dockerfile docker-compose.local.yml securite; do
  [ -e "$APP/$f" ] || erreur "$APP/$f manquant"
done
[ -z "$(docker ps -q --filter label=com.docker.compose.project=campus-app)" ] || erreur "une pile campus-app tourne encore"
ls "$APP"

echo
etape "Environnement prêt pour l'atelier 01"
