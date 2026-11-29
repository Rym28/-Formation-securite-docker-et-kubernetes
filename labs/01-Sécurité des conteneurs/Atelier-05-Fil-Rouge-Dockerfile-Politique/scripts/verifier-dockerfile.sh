#!/usr/bin/env bash
# ==============================================================================
# Atelier 05 — Auto-évaluation du Dockerfile durci de campus-notifier
#
# Usage : bash scripts/verifier-dockerfile.sh <Dockerfile> <image>
#   ex. : bash scripts/verifier-dockerfile.sh ~/campus-app/notifier/Dockerfile campus-notifier:durci
#
# Chaque exigence du cahier des charges affiche OK ou KO. Le script ne modifie
# rien, sauf un conteneur de test éphémère (verif-notifier) supprimé aussitôt.
# Prérequis : docker, trivy (installé par scripts/starter/01-installer-prerequis.sh).
# ==============================================================================
set -u
DOCKERFILE="${1:?Usage : $0 <Dockerfile> <image>}"
IMAGE="${2:?Usage : $0 <Dockerfile> <image>}"
HADOLINT_IMAGE="hadolint/hadolint:v2.15.1"
TAILLE_MAX_MO=300
ok=0; ko=0

check() {  # check "<exigence>" <commande…>
  local label="$1"; shift
  if "$@" >/dev/null 2>&1; then printf '  [OK] %s\n' "$label"; ok=$((ok + 1))
  else printf '  [KO] %s\n' "$label"; ko=$((ko + 1)); fi
}
cfg() { docker image inspect "$IMAGE" --format "$1" 2>/dev/null; }

[ -f "$DOCKERFILE" ] || { echo "Dockerfile introuvable : $DOCKERFILE"; exit 2; }
docker image inspect "$IMAGE" >/dev/null 2>&1 || { echo "Image introuvable : $IMAGE (construis-la d'abord)"; exit 2; }

echo "=== Le Dockerfile ==="
check "E1 Toutes les images de base sont épinglées par digest (@sha256:)" \
  sh -c "grep -iE '^[[:space:]]*FROM[[:space:]]' '$DOCKERFILE' | grep -vqiE '@sha256:[0-9a-f]{64}' && exit 1 || exit 0"
check "E2 Aucune instruction ADD (COPY uniquement)" \
  sh -c "! grep -qiE '^[[:space:]]*ADD[[:space:]]' '$DOCKERFILE'"
check "E3 Hadolint ne signale aucun avertissement ni erreur" \
  sh -c "docker run --rm -i '$HADOLINT_IMAGE' hadolint --failure-threshold warning - < '$DOCKERFILE'"

echo "=== L'image construite ==="
check "E4 Utilisateur non root défini (USER numérique, différent de 0)" \
  sh -c "u='$(cfg '{{.Config.User}}')'; u=\${u%%:*}; [ -n \"\$u\" ] && [ \"\$u\" != root ] && [ \"\$u\" != 0 ] && [ \"\$u\" -eq \"\$u\" ] 2>/dev/null"
check "E5 Aucun secret dans les variables d'environnement de l'image" \
  sh -c "! docker image inspect '$IMAGE' --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -qiE '^[A-Z_]*(PASSWORD|SECRET|TOKEN|APIKEY|API_KEY)[A-Z_]*='"
check "E6 Aucun secret dans l'historique des couches" \
  sh -c "! docker history --no-trunc --format '{{.CreatedBy}}' '$IMAGE' | grep -qiE '(PASSWORD|SECRET|TOKEN)[A-Z_]*='"
check "E7 Aucun outil d'attaque ou de compilation (curl, wget, nc, vim, gcc)" \
  sh -c "out=\$(docker run --rm --entrypoint sh '$IMAGE' -c 'for t in curl wget nc vim gcc; do command -v \$t; done' 2>/dev/null); [ -z \"\$out\" ]"
check "E8 Seul le port applicatif 5000 est exposé" \
  test "$(cfg '{{range $p, $v := .Config.ExposedPorts}}{{$p}} {{end}}')" = "5000/tcp "
check "E9 Un HEALTHCHECK est défini" \
  sh -c "[ -n \"$(cfg '{{if .Config.Healthcheck}}{{.Config.Healthcheck.Test}}{{end}}')\" ]"
check "E10 Image de moins de ${TAILLE_MAX_MO} Mo" \
  sh -c "[ $(( $(cfg '{{.Size}}' || echo 0) / 1000000 )) -lt $TAILLE_MAX_MO ]"
check "E11 Aucune vulnérabilité HIGH ou CRITICAL corrigeable (Trivy)" \
  trivy image --quiet --scanners vuln --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 "$IMAGE"

echo "=== L'exécution ==="
docker rm -f verif-notifier >/dev/null 2>&1
docker run -d --name verif-notifier --read-only --tmpfs /tmp --cap-drop ALL \
  --security-opt no-new-privileges -p 127.0.0.1:15000:5000 "$IMAGE" >/dev/null 2>&1
sleep 4
check "E12 Le service démarre en lecture seule, sans capabilities, et /health répond UP" \
  sh -c "curl -fsS http://127.0.0.1:15000/health | grep -q UP"
uid_exec=$(docker exec verif-notifier id -u 2>/dev/null \
  || docker top verif-notifier -eo pid,uid 2>/dev/null | awk 'NR==2 {print $2}')
check "E13 Le processus tourne sous un UID différent de 0" \
  sh -c "[ -n '$uid_exec' ] && [ '$uid_exec' -eq '$uid_exec' ] && [ '$uid_exec' != 0 ]"
docker rm -f verif-notifier >/dev/null 2>&1

echo ""
echo "Résultat : ${ok} OK, ${ko} KO"
if [ "$ko" -eq 0 ]; then echo "Tous les voyants sont au vert : Dockerfile conforme au cahier des charges."; else exit 1; fi
