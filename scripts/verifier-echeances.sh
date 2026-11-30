#!/usr/bin/env bash
# ==============================================================================
# Formateur — vérifier les échéances du dépôt avant une session
#
# Usage : bash scripts/verifier-echeances.sh [date-de-fin-de-session AAAA-MM-JJ]
#         (par défaut : aujourd'hui + 45 jours)
#
# Les exceptions Trivy (`exp:AAAA-MM-JJ`) et les dates de revue du plan corrigé
# de l'atelier 14 sont volontairement datées : une exception sans échéance est
# une faille permanente. Passé l'échéance, la porte Trivy (ateliers 03 à 05)
# bloque de nouveau, et l'auto-évaluation du plan corrigé (atelier 14, E6) passe
# en KO. Ce script les liste et signale celles qui tombent avant la fin de la
# session ; il ne modifie rien.
# ==============================================================================
set -u
RACINE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AUJ="$(date +%F)"
FIN="${1:-$(date -d "+45 days" +%F 2>/dev/null || date -v+45d +%F)}"
a_renouveler=0

echo "Échéances du dépôt — aujourd'hui : $AUJ — fin de session : $FIN"
echo

statut() {  # statut <date>
  if [[ "$1" < "$AUJ" ]]; then echo "EXPIRÉE"; elif [[ "$1" < "$FIN" || "$1" == "$FIN" ]]; then echo "À RENOUVELER"; else echo "OK"; fi
}

echo "=== Exceptions Trivy (exp:) dans les énoncés, starters et corrigés ==="
while IFS=: read -r fichier ligne texte; do
  d=$(grep -oE 'exp:[0-9]{4}-[0-9]{2}-[0-9]{2}' <<<"$texte" | head -1 | cut -d: -f2)
  id=$(grep -oE '(CVE|GHSA)-[0-9A-Za-z-]+' <<<"$texte" | head -1)
  s=$(statut "$d"); [ "$s" = OK ] || a_renouveler=$((a_renouveler + 1))
  printf '  %-13s %s  %-16s %s:%s\n' "$s" "$d" "${id:--}" "${fichier#"$RACINE"/}" "$ligne"
done < <(grep -rnE 'exp:[0-9]{4}-[0-9]{2}-[0-9]{2}' "$RACINE/labs" "$RACINE/corrections" \
           --include='*.md' --include='.trivyignore' --include='*.sh' 2>/dev/null \
         | grep -v '_archive' | grep -v 'AAAA' | grep -vE 'CVE-0000-00000')

PLAN="$RACINE/corrections/Atelier-Fil-Rouge-Module-5-Plan-Durcissement/PLAN-DURCISSEMENT.md"
if [ -f "$PLAN" ]; then
  echo
  echo "=== Dates de revue des exceptions du plan corrigé (atelier fil rouge du Module 5, exigence E6) ==="
  awk '/^## 4\. Exceptions/{p=1; next} /^## /{p=0} p && /^\| / && !/^\| :---/ && !/Date de revue/' "$PLAN" \
  | while IFS='|' read -r _ controle _ _ _ date _; do
      d=$(grep -oE '[0-9]{4}-[0-9]{2}-[0-9]{2}' <<<"$date" | head -1)
      [ -n "$d" ] || continue
      s=$(statut "$d"); printf '  %-13s %s  %s\n' "$s" "$d" "$(echo "$controle" | sed 's/^ *//; s/ *$//' | cut -c1-70)"
      [ "$s" = OK ] || echo x >> "${TMPDIR:-/tmp}/echeances.$$"
    done
  [ -f "${TMPDIR:-/tmp}/echeances.$$" ] && a_renouveler=$((a_renouveler + $(wc -l < "${TMPDIR:-/tmp}/echeances.$$"))) && rm -f "${TMPDIR:-/tmp}/echeances.$$"
fi

echo
if [ "$a_renouveler" -eq 0 ]; then
  echo "Aucune échéance avant le $FIN."
else
  cat <<EOF
$a_renouveler échéance(s) à traiter avant la session. Pour chacune :
  1. Exception Trivy : relancer le scan (trivy image … --ignore-unfixed). Si un correctif
     existe désormais, l'appliquer (version surchargée dans le pom.xml, atelier 03) et
     supprimer l'exception ; sinon reconduire l'exception avec une nouvelle date
     (énoncé de l'atelier 03 ET fichiers .trivyignore des starters 04 et 05).
  2. Plan corrigé de l'atelier fil rouge du Module 5 : décaler les dates de revue de la section 4, puis
     relancer verifier-plan.sh sur le cluster (14 OK attendus).
EOF
  exit 1
fi
