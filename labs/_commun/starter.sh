#!/usr/bin/env bash
# ==============================================================================
# Bibliothèque commune des starters — version Bash (Linux et macOS)
# ------------------------------------------------------------------------------
# Chargée par les scripts scripts/starter/*.sh de chaque atelier :
#   source "<racine du dépôt>/labs/_commun/starter.sh"
# Outils installés dans ~/.formation-securite/bin (versions épinglées, empreinte
# SHA-256 vérifiée), dossier ajouté au PATH par ~/.bashrc et ~/.zshrc.
# Compatible GNU (Linux) et BSD (macOS) : pas de sed -i, xargs -r, df -B.
# ==============================================================================
set -euo pipefail

FORMATION="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SOURCE_APP="$FORMATION/campus-app"
APP="$HOME/campus-app"
BIN="$HOME/.formation-securite/bin"
MANQUE=0
# Outils déjà installés par un atelier précédent : visibles dès le chargement de la bibliothèque
case ":$PATH:" in *":$BIN:"*) ;; *) export PATH="$BIN:$PATH" ;; esac

etape()  { echo "==> $*"; }
ok()     { echo "    ok : $*"; }
erreur() { echo "ERREUR : $*" >&2; exit 1; }

case "$(uname -s)" in
  Darwin) OS=macos ;;
  Linux)  OS=linux ;;
  *)      erreur "système non pris en charge ($(uname -s)) : sous Windows, utilise les scripts .ps1" ;;
esac
case "$(uname -m)" in
  x86_64|amd64)  ARCH=amd64 ;;
  arm64|aarch64) ARCH=arm64 ;;
  *)             erreur "architecture non prise en charge : $(uname -m)" ;;
esac

verifier() {
  # $1 = commande, $2 = comment l'installer
  if command -v "$1" >/dev/null 2>&1; then ok "$1"
  else echo "    MANQUANT : $1 ($2)" >&2; MANQUE=1; fi
}

# Outils de base du poste (atelier 00, « Prérequis logiciels ») et démon Docker
prerequis_base() {
  local kube="${1:-}"
  etape "Outils de base du poste"
  verifier docker "Docker Desktop (macOS) ou Docker Engine (Linux)"
  verifier git    "brew install git / apt-get install git"
  verifier jq     "brew install jq / apt-get install jq"
  verifier curl   "brew install curl / apt-get install curl"
  if [ "$kube" = kubernetes ]; then
    verifier kubectl "brew install kubectl / snap install kubectl --classic"
    verifier helm    "brew install helm / snap install helm --classic"
  fi
  etape "Docker Compose et démon Docker"
  if docker compose version >/dev/null 2>&1; then ok "docker compose $(docker compose version --short 2>/dev/null)"
  else echo "    MANQUANT : docker compose" >&2; MANQUE=1; fi
  if docker info >/dev/null 2>&1; then ok "démon Docker $(docker version --format '{{.Server.Version}}')"
  else echo "    ERREUR : démon Docker injoignable : démarre Docker Desktop (ou 'sudo systemctl start docker')." >&2; MANQUE=1; fi
  if [ "$kube" = kubernetes ]; then
    if [ -z "${KUBECONFIG:-}" ]; then
      echo "    ERREUR : KUBECONFIG est vide. Depuis la racine du dépôt :" >&2
      echo '             export KUBECONFIG=$PWD/labs/00-Installation-Cluster/terraform/kubeconfig.yaml' >&2
      MANQUE=1
    elif kubectl get nodes >/dev/null 2>&1; then ok "cluster joignable (kubectl get nodes)"
    else echo "    ERREUR : cluster injoignable : vérifie KUBECONFIG et que le Learner Lab est démarré (atelier 00)." >&2; MANQUE=1; fi
  fi
  [ "$MANQUE" -eq 0 ] || erreur "prérequis incomplets : installe ce qui manque (atelier 00, « Prérequis logiciels »), puis relance ce script."
}

espace_disque() {
  local min="${1:-8}" libre
  etape "Espace disque"
  libre=$(df -Pk "$HOME" | awk 'NR==2 {print int($4/1048576)}')
  if [ "${libre:-0}" -lt "$min" ]; then echo "    ATTENTION : ${libre} Go libres ; prévois au moins ${min} Go (docker system prune pour libérer)." >&2
  else ok "${libre} Go libres"; fi
}

# Ajoute ~/.formation-securite/bin au PATH (session et fichiers de démarrage du shell)
bin_au_path() {
  mkdir -p "$BIN"
  case ":$PATH:" in *":$BIN:"*) ;; *) export PATH="$BIN:$PATH" ;; esac
  local f
  for f in "$HOME/.bashrc" "$HOME/.zshrc"; do
    [ -f "$f" ] || [ "$f" = "$HOME/.bashrc" ] || [ "$OS" = macos ] || continue
    grep -qs '.formation-securite/bin' "$f" || echo 'export PATH="$HOME/.formation-securite/bin:$PATH"' >> "$f"
  done
}

sha256() { if command -v sha256sum >/dev/null; then sha256sum "$1" | awk '{print $1}'; else shasum -a 256 "$1" | awk '{print $1}'; fi; }

# Télécharge une archive, vérifie son SHA-256 (empreinte, ou URL d'un fichier de sommes), installe l'exécutable
# installer_binaire <nom> <url> <exécutable> <sha256|-> [url du fichier de sommes]
installer_binaire() {
  local nom="$1" url="$2" exe="$3" attendu="$4" sommes="${5:-}" tmp fichier
  bin_au_path
  tmp=$(mktemp -d)
  fichier="$tmp/$(basename "$url")"
  # Trois tentatives : un incident réseau passager ne doit pas arrêter toute la préparation
  local essai
  for essai in 1 2 3; do
    curl -fsSL -o "$fichier" "$url" && break
    [ "$essai" = 3 ] && erreur "téléchargement de $nom impossible ($url) : vérifie le réseau, puis relance le script"
    sleep 3
  done
  if [ -n "$sommes" ]; then
    attendu=$(curl -fsSL "$sommes" | awk -v f="$(basename "$url")" '$2==f || $2=="*"f {print $1; exit}')
    [ -n "$attendu" ] || erreur "empreinte de $(basename "$url") absente de $sommes"
  fi
  [ "$(sha256 "$fichier")" = "$attendu" ] || erreur "empreinte SHA-256 incorrecte pour $nom"
  case "$fichier" in
    *.tar.gz) tar -xzf "$fichier" -C "$tmp" ;;
    *.zip)    unzip -q "$fichier" -d "$tmp" ;;
    *)        cp "$fichier" "$tmp/$exe" ;;
  esac
  local trouve; trouve=$(find "$tmp" -type f -name "$exe" | sed -n 1p)
  [ -n "$trouve" ] || erreur "$exe introuvable dans l'archive de $nom"
  install -m 0755 "$trouve" "$BIN/$exe"
  rm -rf "$tmp"
}

installer_trivy() {
  local v="${1:-0.76.2}" plateforme
  etape "Trivy $v"
  bin_au_path
  if trivy --version 2>/dev/null | grep -q "Version: ${v}$"; then echo "    déjà installé"; return; fi
  case "$OS-$ARCH" in
    linux-amd64) plateforme=Linux-64bit ;;   linux-arm64) plateforme=Linux-ARM64 ;;
    macos-amd64) plateforme=macOS-64bit ;;   macos-arm64) plateforme=macOS-ARM64 ;;
  esac
  local base="https://github.com/aquasecurity/trivy/releases/download/v$v"
  installer_binaire Trivy "$base/trivy_${v}_${plateforme}.tar.gz" trivy - "$base/trivy_${v}_checksums.txt"
  ok "$(trivy --version | sed -n 1p)"
}

installer_gh() {
  local v="${1:-2.65.0}" archive
  etape "GitHub CLI (gh) $v"
  bin_au_path
  if gh --version 2>/dev/null | grep -q "gh version $v "; then echo "    déjà installé"; return; fi
  case "$OS" in
    linux) archive="gh_${v}_linux_${ARCH}.tar.gz" ;;
    macos) archive="gh_${v}_macOS_${ARCH}.zip" ;;
  esac
  local base="https://github.com/cli/cli/releases/download/v$v"
  installer_binaire gh "$base/$archive" gh - "$base/gh_${v}_checksums.txt"
  ok "$(gh --version | sed -n 1p)"
}

image_docker() {
  if docker image inspect "$1" >/dev/null 2>&1; then echo "    déjà présente : $1"; return; fi
  docker pull -q "$1" >/dev/null || erreur "impossible de tirer $1"
  ok "$1"
}

# Arrête les piles campus d'un passage précédent (conteneurs, réseaux, volumes)
arreter_piles_campus() {
  etape "Arrêt des piles campus-app d'un passage précédent (conteneurs, réseaux, volumes)"
  local projet ids
  for projet in campus-app campus-sec; do
    ids=$(docker ps -aq --filter "label=com.docker.compose.project=$projet");      [ -z "$ids" ] || docker rm -f $ids >/dev/null
    ids=$(docker network ls -q --filter "label=com.docker.compose.project=$projet"); [ -z "$ids" ] || docker network rm $ids >/dev/null
    ids=$(docker volume ls -q --filter "label=com.docker.compose.project=$projet");  [ -z "$ids" ] || docker volume rm $ids >/dev/null
  done
  docker rm -f backend-durci >/dev/null 2>&1 || true
}

# Met l'ancien ~/campus-app de côté (variable SAUVEGARDE) et recopie campus-app depuis le dépôt
SAUVEGARDE=""
copie_campus() {
  [ -f "$SOURCE_APP/docker-compose.local.yml" ] || erreur "campus-app introuvable dans $FORMATION : lance ce script depuis ton clone du dépôt de formation."
  if [ -e "$APP" ]; then
    SAUVEGARDE="$APP.sauvegarde-$(date +%Y%m%d-%H%M%S)"
    mv "$APP" "$SAUVEGARDE"
    etape "Ton travail précédent est sauvegardé dans $SAUVEGARDE"
  fi
  etape "Copie fraîche de campus-app dans $APP"
  cp -R "$SOURCE_APP" "$APP"
}

# Digest (sha256:…) d'une image, tirée depuis son registre
digest() {
  docker pull -q "$1" >/dev/null || erreur "impossible de tirer $1"
  docker inspect --format '{{index .RepoDigests 0}}' "$1" | cut -d@ -f2
}

# Remplacement en place portable GNU/BSD : remplacer <fichier> <expression sed>…
remplacer() {
  local f="$1"; shift
  local args=() e
  for e in "$@"; do args+=(-e "$e"); done
  sed "${args[@]}" "$f" > "$f.tmp.$$" && cat "$f.tmp.$$" > "$f" && rm -f "$f.tmp.$$"
}

rappel_path() {
  echo "    Les outils sont dans $BIN (ajouté à ton PATH)."
  echo "    Dans un AUTRE terminal déjà ouvert : export PATH=\"\$HOME/.formation-securite/bin:\$PATH\""
}

# ------------------------------------------------------------------------------
# Fonctions « cluster » (ateliers 06 à 14) : le cluster est piloté depuis le poste
# ------------------------------------------------------------------------------
api_server() { kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}'; }
ip_control() { api_server | sed -E 's#https://([^:/]+).*#\1#'; }

verifier_calico() {
  etape "CNI Calico (indispensable pour que les NetworkPolicies soient appliquées)"
  kubectl get pods -A -l k8s-app=calico-node --no-headers 2>/dev/null | grep -q Running \
    || erreur "aucun pod calico-node en Running : le cluster n'est pas celui de l'atelier 00 (préviens le formateur)."
  ok "Calico présent"
}

# Vérifie frontend et API par un port-forward temporaire (port 18080, refermé ensuite)
verifier_app() {
  local pf code_f=000 code_a=000 i
  kubectl port-forward svc/campus-frontend 18080:8080 -n campus >/dev/null 2>&1 &
  pf=$!
  for i in $(seq 1 12); do
    sleep 5
    code_f=$(curl -s -o /dev/null -w '%{http_code}' http://localhost:18080/ || true)
    code_a=$(curl -s -o /dev/null -w '%{http_code}' http://localhost:18080/api/departments || true)
    [ "$code_f" = 200 ] && [ "$code_a" = 200 ] && break
  done
  kill "$pf" 2>/dev/null || true
  echo "    frontend: $code_f  api: $code_a"
  [ "$code_f" = 200 ] && [ "$code_a" = 200 ]
}

# Accès par l'Ingress Traefik depuis le poste : IP publique de k8s-control, NodePort 30080
verifier_ingress() {
  local ip code=000 i
  ip=$(ip_control)
  for i in $(seq 1 6); do
    code=$(curl -s -o /dev/null -m 5 -w '%{http_code}' -H "Host: campus.local" "http://$ip:30080/" || true)
    [ "$code" = 200 ] && break
    sleep 5
  done
  if [ "$code" = 200 ]; then ok "ingress /: 200 ($ip:30080)"
  else echo "    ⚠️  ingress /: $code : NodePort 30080 injoignable depuis ton poste ; campus_pf reste l'accès de secours." >&2; fi
}

installer_tfsec() {
  local v="${1:-1.28.14}" nom
  etape "tfsec $v"
  bin_au_path
  if tfsec --version 2>/dev/null | grep -q "v$v"; then echo "    déjà installé"; return; fi
  case "$OS" in linux) nom="tfsec-linux-$ARCH" ;; macos) nom="tfsec-darwin-$ARCH" ;; esac
  local base="https://github.com/aquasecurity/tfsec/releases/download/v$v"
  installer_binaire tfsec "$base/$nom" tfsec - "$base/tfsec_checksums.txt"
  ok "tfsec $(tfsec --version)"
}

# Lanceur d'un outil fourni en image Docker. Il monte ton dossier personnel et le dossier
# temporaire AU MÊME CHEMIN dans le conteneur : chemins relatifs (sous ~) et absolus marchent.
# enveloppe_docker <commande> <image>
enveloppe_docker() {
  local cmd="$1" image="$2"
  etape "$cmd (image $image)"
  bin_au_path
  image_docker "$image"
  ecrire_lanceur_bash "$BIN/$cmd" "$image"
  ok "$BIN/$cmd"
}
ecrire_lanceur_bash() {  # ecrire_lanceur_bash <fichier> <image> : aussi utilisé sous Windows (Git Bash)
  cat > "$1" <<FIN
#!/usr/bin/env bash
# Lanceur : exécute l'image $2 sur tes fichiers (dossier personnel et temporaire montés au même chemin)
if command -v cygpath >/dev/null 2>&1; then   # Git Bash sous Windows
  exec docker run --rm -i -v "\$(cygpath -w "\$HOME"):\$HOME" -v "\$(cygpath -w /tmp):/tmp" -w "\$PWD" $2 "\$@"
fi
TMP_EXTRA=()
if [ -n "\${TMPDIR:-}" ] && [ "\${TMPDIR%/}" != /tmp ]; then TMP_EXTRA=(-v "\${TMPDIR%/}:\${TMPDIR%/}"); fi
# Linux, macOS : le conteneur tourne sous ton identité, sinon il ne lit pas tes fichiers (droits 700/750)
exec docker run --rm -i --user "\$(id -u):\$(id -g)" -e HOME=/tmp -v "\$HOME:\$HOME" -v /tmp:/tmp "\${TMP_EXTRA[@]}" -w "\$PWD" $2 "\$@"
FIN
  chmod 0755 "$1"
}

# Exécute un script Bash sur k8s-control, sans interaction, dans un pod de débogage du nœud
# (chroot sur le disque de l'hôte), puis affiche sa sortie. script_noeud "<script>" [attente en s]
script_noeud() {
  local b64 pod i phase
  b64=$(printf '%s' "$1" | base64 | tr -d '\n')
  pod=$(kubectl debug node/k8s-control --profile=sysadmin --image=ubuntu:24.04 -- chroot /host bash -c "echo $b64 | base64 -d | bash" 2>&1 \
        | sed -n 's/.*Creating debugging pod \([^ ]*\).*/\1/p')
  [ -n "$pod" ] || { echo "    ⚠️  pod de débogage non créé sur k8s-control" >&2; return 1; }
  for i in $(seq 1 $(( ${2:-120} / 5 ))); do
    phase=$(kubectl get pod "$pod" -n default -o jsonpath='{.status.phase}' 2>/dev/null || true)
    case "$phase" in Succeeded|Failed) break ;; esac
    sleep 5
  done
  kubectl logs "$pod" -n default 2>/dev/null || true
  kubectl delete pod "$pod" -n default --wait=false >/dev/null 2>&1 || true
}

attendre_api() {  # attend que l'API server réponde (jusqu'à 5 min)
  local i
  for i in $(seq 1 60); do kubectl get --raw=/readyz >/dev/null 2>&1 && return 0; sleep 5; done
  return 1
}

# Module 5 : libère les ressources laissées par les modules 3 et 4 (supervision, Falco, campus-dev,
# campus-prod) et par un passage précédent (campus-legacy). Sans cela, les workers saturés
# empêchent de replanifier les pods évincés, et le drain de l'atelier 13 reste bloqué par les PDB.
liberer_ressources() {
  etape "Ressources des modules précédents (supervision, Falco, Gatekeeper, campus-dev, campus-prod, campus-legacy)"
  local n r
  # Gatekeeper (atelier 08) aussi : son PDB (minAvailable 1 pour 1 seul réplica) bloquerait tout drain
  for n in monitoring falco campus-dev campus-prod campus-legacy gatekeeper-system; do
    for r in $(helm list -n "$n" -q 2>/dev/null); do helm uninstall "$r" -n "$n" >/dev/null 2>&1 || true; echo "    release $r ($n) désinstallée"; done
  done
  kubectl delete namespace monitoring falco campus-dev campus-prod campus-legacy gatekeeper-system --ignore-not-found --wait=true --timeout=300s
}
