# Atelier 02 — Durcir l'image et l'exécution des conteneurs

> **Module Dawan : 2 — Sécuriser les images, registres et exécutions Docker** · **Objectifs visés : 1 et 2** · **Jour 1** · **Durée : ≈ 75 min**

## Objectifs pédagogiques

- Tu sauras **épingler** les images de base par digest plutôt que par tag.
- Tu sauras **réécrire** un Dockerfile pour obtenir une image d'exécution minimale, non-root, dont l'application n'est pas modifiable.
- Tu sauras **mesurer** les privilèges qu'un conteneur reçoit par défaut (capabilities, montages de l'hôte).
- Tu sauras **appliquer** les options d'exécution restrictives (`--cap-drop`, `--read-only`, `no-new-privileges`, limites) et les **reporter** dans un compose durci au réseau cloisonné.
- Tu sauras **prouver** par des tests de rejet que chaque risque d'exécution est fermé.

**La règle : aucune image ne sort de la machine de build sans être non-root et minimale, et aucun conteneur ne s'exécute avec plus de privilèges, de ports ou d'accès réseau qu'il n'en a besoin.**

---

## Contexte métier

À l'atelier 01, tu as prouvé que le backend de campus-app s'exécute en root dans une distribution Ubuntu complète, avec shell et gestionnaire de paquets, que PostgreSQL, pgAdmin et Prometheus sont publiés sur toutes les interfaces, et que le conteneur reçoit par défaut des capabilities et un système de fichiers inscriptible. Tout cela est consigné dans `securite/RISQUES.md`. Il reste à **fermer ces portes couche par couche** : d'abord l'image (`campus-backend:1.0.0` → `campus-backend:1.1.0`), puis l'exécution de toute la pile (`docker-compose.securise.yml`). Les secrets, les vulnérabilités et le registre viendront à l'atelier 03.

---

### Le fil rouge — Campus Summer Portal

Le portail « Horizon Stages » de l'Université Horizon publie des offres de stage et reçoit des candidatures. Le navigateur appelle le **frontend NGINX**, qui relaie `/api/*` et `/actuator/*` vers le **backend Spring Boot** ; le backend lit et écrit dans **PostgreSQL**.

| Composant | Image (compose d'origine) | Port conteneur | Publié sur l'hôte |
| :--- | :--- | :--- | :--- |
| Frontend | `nginxinc/nginx-unprivileged:1.27-alpine` | 8080 | `0.0.0.0:8081` |
| Backend | construite depuis `backend/Dockerfile` (runtime `eclipse-temurin:21-jre`) | 8080 | `0.0.0.0:8080` |
| PostgreSQL | `postgres:16-alpine` | 5432 | `0.0.0.0:5432` |
| pgAdmin | `dpage/pgadmin4:latest` | 80 | `0.0.0.0:5050` |
| Prometheus | `prom/prometheus:latest` | 9090 | `0.0.0.0:9090` |

**Au départ de cet atelier** (état préparé par `scripts/starter/`) : la pile d'origine tourne et ta liste de risques `securite/RISQUES.md` (atelier 01) est en place. Le backend s'exécute toujours en root dans une image complète. Tu durcis ici **l'image backend** (`1.0.0` → `1.1.0`) puis **l'exécution** de toute la pile (`docker-compose.securise.yml`).

---

## Étape 0 — Préparer l'environnement (≈ 5 min)

**Objectif :** repartir de l'état de fin de l'atelier 01 (pile d'origine démarrée, image de référence, gabarit de risques), que tu aies fait cet atelier ou non.

Le dossier `scripts/starter/` de l'atelier recrée ce point de départ :

| Fichier | Contenu |
| :--- | :--- |
| `01-installer-prerequis.sh` | Vérifie les outils de base de `bootstrap` (Docker, Docker Compose, `git`, `jq`, `curl`, `ss`), l'accès au démon Docker et l'espace disque ; installe `capsh` (paquet Ubuntu `libcap2-bin`) s'il manque, pour décoder les capabilities à l'exercice 2. |
| `02-preparer-environnement.sh` | Arrête les piles campus-app d'un passage précédent, **sauvegarde** ton ancien `~/campus-app` dans `~/campus-app.sauvegarde-<date>`, recrée une copie fraîche de campus-app, y dépose le gabarit `securite/RISQUES.md` (ou reprend ton `RISQUES.md` de la sauvegarde), démarre la pile d'origine (`docker-compose.local.yml`, build Maven) et nomme l'image backend `campus-backend:1.0.0`. |
| `fichiers/securite/RISQUES.md` | Gabarit du livrable de l'atelier 01 (risques R1 et R2 déjà rédigés). |

Place-toi dans le dossier de l'atelier, puis lance les deux scripts :

```bash
cd ~/formation/labs/"01-Sécurité des conteneurs"/Atelier-02-Durcir-Image-Execution
bash scripts/starter/01-installer-prerequis.sh
bash scripts/starter/02-preparer-environnement.sh
cd ~/campus-app
```

Résultat attendu : les 5 services (`postgres`, `pgadmin`, `prometheus`, `campus-backend`, `campus-frontend`) à l'état `running`, l'image `campus-backend:1.0.0`, l'API joignable sur `http://localhost:8081` et la dernière ligne `==> Environnement prêt pour l'atelier 02`.

<details>
<summary><strong>💡 Indice : le dossier <code>~/formation</code> n'existe pas</strong></summary>

Le dépôt de formation est cloné dans `~/formation` par le script d'installation de `bootstrap` (atelier 00). Si ton clone est ailleurs, remplace `~/formation` par son chemin : les scripts se repèrent par rapport à leur propre dossier et trouvent `campus-app/` à la racine du dépôt.

</details>

**Pendant le build Maven** (quelques minutes), lis `~/campus-app/securite/RISQUES.md` et l'exercice 1 : repère quels risques de la liste chaque étape va fermer.

<details>
<summary><strong>Repartir de zéro</strong></summary>

Si l'atelier part dans une mauvaise direction (Dockerfile cassé, compose qui ne démarre plus), supprime ce que l'atelier a créé, puis relance le script de préparation : il arrête toutes les piles campus, met `~/campus-app` de côté dans `~/campus-app.sauvegarde-<date>` et recrée le point de départ.

```bash
docker rm -f backend-durci 2>/dev/null || true
cd ~/campus-app && docker compose -f docker-compose.securise.yml down -v 2>/dev/null || true
docker rmi campus-backend:1.1.0 campus-frontend:1.0.0 campus-frontend:1.1.0 2>/dev/null || true
cd ~/formation/labs/"01-Sécurité des conteneurs"/Atelier-02-Durcir-Image-Execution
bash scripts/starter/02-preparer-environnement.sh
```

</details>

---

## Exercice 1 — Durcir l'image backend (≈ 35 min)

> **Ce que tu vas comprendre :** une image durcie se construit en retirant tout ce qui ne sert pas l'application (JDK, distribution complète, droits root) et en fixant son contenu par des empreintes immuables. Le gain se **mesure**.

### Étape 1 — Épingler les images de base par digest

**Objectif :** remplacer des tags mutables par des empreintes immuables.

Un tag (`21-jre-alpine`) est une étiquette que l'éditeur peut déplacer à tout moment ; un digest (`sha256:…`) est l'empreinte du contenu. Récupère les digests des deux images de base :

```bash
cd ~/campus-app
docker pull -q maven:3.9.11-eclipse-temurin-21
docker pull -q eclipse-temurin:21-jre-alpine
MAVEN_DIGEST=$(docker inspect --format '{{index .RepoDigests 0}}' maven:3.9.11-eclipse-temurin-21 | cut -d@ -f2)
JRE_DIGEST=$(docker inspect --format '{{index .RepoDigests 0}}' eclipse-temurin:21-jre-alpine | cut -d@ -f2)
echo "maven : $MAVEN_DIGEST"; echo "jre   : $JRE_DIGEST"
```

> **❓ À toi de répondre**
> 1. L'éditeur republie demain `eclipse-temurin:21-jre-alpine` avec un contenu différent. Que se passe-t-il au prochain build si ton Dockerfile référence le tag ? Et s'il référence le digest ?
> 2. Quel inconvénient l'épinglage par digest introduit-il, et comment le compenser ?

<details>
<summary><strong>💡 Indice : l'inconvénient</strong></summary>

Une image épinglée ne reçoit plus « toute seule » les correctifs de sécurité publiés sous le même tag. Pense à ce qui devra alors mettre à jour le digest régulièrement (Module 5 : planification des mises à jour).

</details>

### Étape 2 — Réécrire le Dockerfile du backend

**Objectif :** produire une image d'exécution minimale, non-root, dont l'application n'est pas modifiable.

Conserve l'original pour comparaison, puis écris la version durcie. **Complète les champs `________`** avant de construire :

```bash
mkdir -p securite/origine && cp backend/Dockerfile securite/origine/backend-1.0.0.Dockerfile   # hors de backend/ : sinon les scanners le liraient
cat > backend/Dockerfile << 'EOF'
# ── Étape 1 : build — JDK + Maven ne quittent jamais cette étape ─────────
FROM maven:3.9.11-eclipse-temurin-21@<DIGEST_MAVEN> AS build
WORKDIR /workspace
COPY pom.xml .
COPY src src
RUN mvn -B -DskipTests package

# ── Étape 2 : exécution — JRE seul, base Alpine, épinglée par digest ─────
FROM eclipse-temurin:________@<DIGEST_JRE>
LABEL org.opencontainers.image.title="campus-backend" \
      org.opencontainers.image.source="https://github.com/<TON_COMPTE>/campus-app-securite"

# Utilisateur dédié, UID fixe (> 10000), sans mot de passe, sans home, sans shell de connexion
RUN addgroup -S -g 10001 campus \
 && adduser -S -D -H -u 10001 -G campus -s /sbin/nologin campus

WORKDIR /app
# Le JAR appartient à root et n'est qu'en lecture : le processus applicatif ne peut pas le remplacer
COPY --from=build --chown=root:root --chmod=0444 /workspace/target/campus-backend-0.0.1-SNAPSHOT.jar /app/app.jar

USER ________

EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=3s --start-period=60s --retries=3 \
  CMD wget -qO- http://127.0.0.1:8080/actuator/health/liveness >/dev/null || exit 1
ENTRYPOINT ["java", "-XX:MaxRAMPercentage=75", "-jar", "/app/app.jar"]
EOF
sed -i "s|<DIGEST_MAVEN>|$MAVEN_DIGEST|; s|<DIGEST_JRE>|$JRE_DIGEST|" backend/Dockerfile
grep -n 'FROM\|USER' backend/Dockerfile
```

Le champ `<TON_COMPTE>` du label reste tel quel pour l'instant : tu le rempliras à l'atelier 04, quand tu créeras le dépôt GitHub.

<details>
<summary><strong>💡 Indice : champs à compléter</strong></summary>

- Image d'exécution : reprends le tag de l'image que tu as tirée à l'étape 1 pour l'étage d'exécution (un JRE, pas un JDK).
- `USER` : regarde les UID et GID créés par la ligne `addgroup`/`adduser` juste au-dessus. Demande-toi aussi si un nom d'utilisateur ou un identifiant numérique est plus facile à vérifier pour Docker ou Kubernetes (`runAsNonRoot`) sans lire `/etc/passwd`.

</details>

> **💡 Pourquoi un `HEALTHCHECK` ?** CIS 4.6 : Docker (et Compose avec `depends_on: condition: service_healthy`) sait alors si l'application répond vraiment, pas seulement si le processus existe. Le endpoint `liveness` ne révèle rien sur la base, contrairement à `/actuator/health` détaillé.

> **❓ À toi de répondre**
> 1. Pourquoi le JAR appartient-il à `root` avec les droits `0444`, alors que l'application tourne en UID 10001 ?
> 2. Que risquerait-on si l'utilisateur `campus` avait un shell de connexion et un répertoire personnel ?

### Étape 3 — Ajouter un `.dockerignore` au contexte backend

**Objectif :** empêcher qu'un fichier sensible entre dans le contexte de build.

Piège réel de campus-app : le `.dockerignore` existe à la racine `~/campus-app`, mais le contexte de build du backend est `backend/`. **Il ne s'applique donc pas.** Démontre-le avec une micro-démo jetable (Dockerfile lu sur l'entrée standard, contexte `backend/`) :

```bash
printf 'DB_PASSWORD=FAUX-mot-de-passe-de-demo\n' > backend/.env
printf 'FROM alpine:3.20\nCOPY . /ctx\nRUN ls -a /ctx\n' | docker build --no-cache --progress=plain -f - backend 2>&1 | grep -E '\.env|target' || true
```

Le `.env` part dans l'image dès que quelqu'un écrit un jour `COPY . .`. Crée le fichier d'exclusion du contexte backend et rejoue la démo :

```bash
cat > backend/.dockerignore << 'EOF'
# Jamais dans le contexte de build
.env
*.env
**/*.pem
**/*.key
secrets/
.git
target/
*.md
Dockerfile*
EOF
printf 'FROM alpine:3.20\nCOPY . /ctx\nRUN ls -a /ctx\n' | docker build --no-cache --progress=plain -f - backend 2>&1 | grep -E '\.env' || echo ".env absent du contexte"
rm backend/.env
```

> Le Dockerfile durci copie explicitement `pom.xml` et `src` (bonne pratique) : le `.dockerignore` est une **défense en profondeur** contre une modification future, et il réduit le contexte envoyé au démon.

> **❓ À toi de répondre**
> 1. Quelle règle détermine **quel** `.dockerignore` Docker applique lors d'un build ?
> 2. Pourquoi exclure aussi `Dockerfile*` et `*.md` du contexte, alors qu'ils ne contiennent pas de secret ?

<details>
<summary><strong>💡 Indice : la première démo n'affiche rien</strong></summary>

Le `grep` filtre la sortie de `RUN ls -a /ctx`. Vérifie que tu as bien créé `backend/.env` (et pas `~/campus-app/.env`) et que l'option `--progress=plain` est présente : sans elle, BuildKit n'affiche pas la sortie des commandes `RUN`.

</details>

### Étape 4 — Construire et comparer 1.0.0 et 1.1.0

**Objectif :** vérifier par la mesure que la surface d'attaque a diminué.

```bash
docker build -t campus-backend:1.1.0 backend
docker images campus-backend --format 'table {{.Tag}}\t{{.Size}}'
for v in 1.0.0 1.1.0; do
  echo "== $v : $(docker history -q campus-backend:$v | wc -l) couches, utilisateur : $(docker run --rm --entrypoint id campus-backend:$v -u)"
  docker run --rm --entrypoint sh campus-backend:$v -c 'for t in bash apt apk curl wget; do command -v $t >/dev/null && printf "%s " $t; done; echo'
done
```

> **❓ À toi de répondre**
> 1. Qu'est-ce qui a changé, et qu'est-ce qui reste ?

<details>
<summary><strong>💡 Indice : ce qui reste dans une image Alpine</strong></summary>

Alpine fournit ses commandes de base par **busybox** et son gestionnaire de paquets s'appelle `apk`. Compare la liste affichée pour chaque version avec ce dont l'`ENTRYPOINT` a réellement besoin.

</details>

### Étape 5 — Appliquer la même démarche au frontend

**Objectif :** rendre visible et vérifiable une bonne pratique déjà présente.

Le frontend part déjà d'une image non-root, mais son Dockerfile ne le **déclare** pas : un scanner de configuration le signalera comme « exécuté en root » (atelier 03, exercice 2, étape 3). Épingle la base et rends l'utilisateur explicite :

```bash
mkdir -p securite/origine && cp frontend/Dockerfile securite/origine/frontend-1.0.0.Dockerfile
docker build -q -t campus-frontend:1.0.0 -f securite/origine/frontend-1.0.0.Dockerfile frontend
docker pull -q nginxinc/nginx-unprivileged:1.27-alpine
NGINX_DIGEST=$(docker inspect --format '{{index .RepoDigests 0}}' nginxinc/nginx-unprivileged:1.27-alpine | cut -d@ -f2)
sed -i "s|^FROM nginxinc/nginx-unprivileged:1.27-alpine|FROM nginxinc/nginx-unprivileged:1.27-alpine@${NGINX_DIGEST}|" frontend/Dockerfile
echo 'USER 101:101' >> frontend/Dockerfile
cat frontend/Dockerfile
docker build -q -t campus-frontend:1.1.0 frontend
docker run --rm --entrypoint id campus-frontend:1.1.0
```

Mets à jour `securite/RISQUES.md` (colonne « Corrigé en ») pour R1 et les risques d'image traités.

> **❓ À toi de répondre**
> 1. `docker run --rm --entrypoint id campus-frontend:1.0.0` affiche déjà `uid=101`. Alors à quoi sert la ligne `USER 101:101` ?

---

## Exercice 2 — Mesurer les privilèges d'exécution par défaut (≈ 10 min)

> **Ce que tu vas comprendre :** même avec une bonne image, la façon de **lancer** le conteneur peut lui redonner des privilèges : capabilities accordées par défaut, montages de fichiers de l'hôte, socket Docker.

### Étape 1 — Mesurer les privilèges par défaut d'un conteneur

**Objectif :** voir les capabilities qu'un conteneur reçoit sans rien demander.

```bash
docker exec campus-backend-local grep -E 'Cap(Eff|Bnd)' /proc/1/status
docker exec campus-backend-local sh -c 'touch /app/porte-derobee && ls -l /app/porte-derobee'
```

Root dans un conteneur dispose par défaut d'une quinzaine de capabilities (`CHOWN`, `DAC_OVERRIDE`, `NET_RAW`, `SETUID`…). Micro-démo de `CAP_DAC_OVERRIDE`, qui permet d'ignorer les permissions des fichiers :

```bash
docker run --rm alpine:3.20 sh -c 'echo secret > /f && chmod 000 /f && cat /f && echo "-> lu malgré chmod 000"'
docker run --rm --cap-drop ALL alpine:3.20 sh -c 'echo secret > /f && chmod 000 /f && cat /f' || echo "-> refusé sans capabilities"
```

> **💡** `CapEff` est le masque des capabilities effectives (en hexadécimal). Pour le décoder sur l'hôte : `capsh --decode=<valeur>`.

> **❓ À toi de répondre**
> 1. Pourquoi le second `cat` échoue-t-il alors que le processus est toujours `root` dans le conteneur ?
> 2. La création de `/app/porte-derobee` dans `campus-backend-local` a réussi : quels deux défauts de l'image et de l'exécution d'origine cela révèle-t-il ?

<details>
<summary><strong>💡 Indice : la commande <code>capsh</code> est introuvable</strong></summary>

Sur Ubuntu, `capsh` est fourni par le paquet `libcap2-bin` (`sudo apt-get install -y libcap2-bin`). Tu peux aussi comparer directement les valeurs : `00000000a80425fb` est le jeu par défaut de Docker, `0000000000000000` signifie « aucune capability ».

</details>

### Étape 2 — Comprendre le danger des volumes et du socket Docker

**Objectif :** constater qu'un montage de l'hôte annule l'isolation.

```bash
# Root dans le conteneur + fichier de l'hôte monté = root sur ce fichier
docker run --rm -v /etc/shadow:/hote-shadow:ro alpine:3.20 sh -c 'cut -d: -f1 /hote-shadow | head -3; echo "-> fichier des mots de passe de l hote lu"'
docker run --rm --user 10001:10001 -v /etc/shadow:/hote-shadow:ro alpine:3.20 cat /hote-shadow || echo "-> refusé en non-root"
```

Le cas extrême est `-v /var/run/docker.sock:/var/run/docker.sock` : le conteneur pilote alors le démon Docker, donc peut lancer un conteneur privilégié monté sur `/` de l'hôte. **Aucun conteneur applicatif ne doit monter le socket** (CIS 5.31), ni `/`, `/etc`, `/proc`, `/var/run` de l'hôte (CIS 5.5). Les montages légitimes de configuration se font en `:ro`.

> **❓ À toi de répondre**
> 1. Le montage est en `:ro`. Pourquoi cela n'a-t-il pas empêché la lecture de `/etc/shadow` ?
> 2. Pourquoi monter le socket Docker revient-il à donner le root de l'hôte, même à un conteneur non-root ?

---

## Exercice 3 — Restreindre l'exécution de la pile (≈ 25 min)

> **Ce que tu vas comprendre :** `USER`, `--cap-drop ALL`, `no-new-privileges`, `--read-only` et un réseau `internal` sont complémentaires : chacun ferme une porte différente, et tous se reportent dans un compose reproductible.

### Étape 1 — Lancer le backend 1.1.0 avec des options restrictives

**Objectif :** appliquer les options d'exécution de `docker run` et vérifier qu'elles bloquent l'attaquant sans casser l'application.

Le backend durci rejoint le réseau de la pile d'origine (pour joindre `postgres`) **sans publier de port** :

```bash
docker run -d --name backend-durci \
  --network campus-app_default \
  --read-only --tmpfs /tmp \
  --cap-drop ALL \
  --security-opt no-new-privileges:true \
  --memory 768m --pids-limit 300 \
  -e SPRING_DATASOURCE_URL=jdbc:postgresql://postgres:5432/campus \
  -e SPRING_DATASOURCE_USERNAME=campus \
  -e SPRING_DATASOURCE_PASSWORD=campus \
  campus-backend:1.1.0
sleep 45; docker ps --filter name=backend-durci --format '{{.Names}} {{.Status}}'
```

| Option | Risque évité |
| :--- | :--- |
| `--read-only` + `--tmpfs /tmp` | Dépôt d'un outil ou modification du code dans le conteneur ; seul `/tmp` (en mémoire, `noexec`) reste inscriptible pour Tomcat et la JVM |
| `--cap-drop ALL` | Usage des privilèges noyau résiduels (raw sockets, contournement des permissions…) |
| `no-new-privileges` | Escalade via un binaire setuid (`su`, `ping`…) |
| `--memory`, `--pids-limit` | Déni de service de l'hôte (fuite mémoire, *fork bomb*) |
| Pas de `-p` | Exposition directe du backend : seul le frontend doit être joignable |

Vérifie le fonctionnement puis rejoue les gestes de l'attaquant :

```bash
docker exec backend-durci wget -qO- http://127.0.0.1:8080/api/departments | head -c 200; echo
docker exec backend-durci id
docker exec backend-durci grep -E 'Cap(Eff|Bnd)' /proc/1/status
docker exec backend-durci sh -c 'touch /app/porte-derobee' || echo "-> écriture refusée"
docker exec backend-durci sh -c 'apk add curl' || echo "-> installation refusée"
```

> **❓ À toi de répondre**
> 1. Pourquoi `CapBnd` est-il à zéro ici et pas pour un simple `USER` non-root ?

<details>
<summary><strong>💡 Indice : effectives ou limites ?</strong></summary>

`CapEff` est ce que le processus peut utiliser maintenant ; `CapBnd` (*bounding set*) est le plafond de ce qu'il pourrait **acquérir** plus tard, par exemple via un binaire setuid. Compare les deux lignes pour `campus-backend-local` (exercice 2) et pour `backend-durci`.

</details>

<details>
<summary><strong>💡 Indice : <code>backend-durci</code> n'est pas <code>healthy</code> ou s'arrête</strong></summary>

Lis ses journaux : `docker logs backend-durci | tail -30`. Un échec de connexion à `postgres` indique que la pile d'origine ne tourne plus (le réseau `campus-app_default` n'existe que si elle est démarrée : voir l'étape 0). Spring Boot peut aussi mettre plus de 45 secondes à démarrer : relance la commande `docker ps` un peu plus tard.

</details>

```bash
docker rm -f backend-durci
```

### Étape 2 — Reporter le durcissement dans un `docker-compose.securise.yml`

**Objectif :** rendre ces options reproductibles pour toute la pile, avec un réseau cloisonné.

Récupère le digest de PostgreSQL puis écris le compose durci. pgAdmin et Prometheus sont retirés : un outil d'administration n'a rien à faire dans une pile exposée (surface d'attaque).

```bash
cd ~/campus-app
docker pull -q postgres:16-alpine
PG_DIGEST=$(docker inspect --format '{{index .RepoDigests 0}}' postgres:16-alpine | cut -d@ -f2)
cat > docker-compose.securise.yml << 'EOF'
# Pile campus-app durcie — atelier 02 (secrets injectés à l'atelier 03)
name: campus-sec

x-durcissement: &durcissement
  read_only: true
  cap_drop: ["ALL"]
  security_opt: ["no-new-privileges:true"]
  restart: on-failure:5

services:
  postgres:
    <<: *durcissement
    image: postgres:16-alpine@<DIGEST_POSTGRES>
    user: "70:70"                      # UID de postgres dans l'image Alpine (999 dans l'image Debian)
    environment:
      POSTGRES_DB: campus
      POSTGRES_USER: campus
      POSTGRES_PASSWORD: campus        # PROVISOIRE — remplacé par un secret (atelier 03)
      PGDATA: /var/lib/postgresql/data/pgdata
    tmpfs: ["/var/run/postgresql", "/tmp"]
    volumes: ["pgdata:/var/lib/postgresql/data"]
    networks: [back]                   # aucun port publié
    mem_limit: 512m
    pids_limit: 200
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U campus -d campus"]
      interval: 10s
      timeout: 5s
      retries: 10

  campus-backend:                      # nom attendu par frontend/nginx.conf
    <<: *durcissement
    image: campus-backend:1.1.0
    depends_on:
      postgres: { condition: service_healthy }
    environment:
      SPRING_DATASOURCE_URL: jdbc:postgresql://postgres:5432/campus
      SPRING_DATASOURCE_USERNAME: campus
      SPRING_DATASOURCE_PASSWORD: campus   # PROVISOIRE — atelier 03
      MANAGEMENT_ENDPOINT_HEALTH_SHOW_DETAILS: never
      MANAGEMENT_INFO_ENV_ENABLED: "false"
    tmpfs: ["/tmp"]
    networks: [back, front]
    mem_limit: 768m
    pids_limit: 300

  campus-frontend:
    <<: *durcissement
    image: campus-frontend:1.1.0
    depends_on:
      campus-backend: { condition: service_healthy }
    tmpfs: ["/tmp"]
    ports: ["127.0.0.1:8081:8080"]     # seul port publié, lié à la boucle locale
    networks: [front]
    mem_limit: 128m
    pids_limit: 100

networks:
  front: {}
  back:
    internal: true                     # pas de sortie Internet pour la base et le backend

volumes:
  pgdata: {}
EOF
sed -i "s|<DIGEST_POSTGRES>|$PG_DIGEST|" docker-compose.securise.yml
docker compose -f docker-compose.securise.yml config -q && echo "compose valide"
```

Arrête la pile d'origine (elle occupe le port 8081) et démarre la pile durcie :

```bash
docker compose -f docker-compose.local.yml down
docker compose -f docker-compose.securise.yml up -d
sleep 60; docker compose -f docker-compose.securise.yml ps
```

> **❓ À toi de répondre**
> 1. Pourquoi le réseau `back` est-il déclaré `internal: true`, et pourquoi le backend est-il aussi branché sur `front` ?
> 2. Que se passerait-il si tu publiais le frontend sur `8081:8080` au lieu de `127.0.0.1:8081:8080` ?

<details>
<summary><strong>💡 Indice : qui parle à qui ?</strong></summary>

Relis `frontend/nginx.conf` : NGINX relaie `/api/` vers `http://campus-backend:8080`. Le frontend doit donc joindre le backend (réseau `front`), le backend doit joindre la base (réseau `back`), et le frontend n'a **aucune** raison de joindre la base.

</details>

### Étape 3 — Vérifier le cloisonnement

**Objectif :** prouver que chaque risque d'exécution relevé à l'atelier 01 est fermé.

```bash
curl -s http://127.0.0.1:8081/api/departments | jq 'length'
curl -s http://127.0.0.1:8081/actuator/health | jq
sudo ss -tlnp | grep -E ':(5432|5050|9090|8080|8081)\b'
docker compose -f docker-compose.securise.yml exec campus-frontend sh -c 'nc -z -w2 postgres 5432 && echo "postgres joignable" || echo "-> postgres injoignable depuis le frontend"'
docker compose -f docker-compose.securise.yml exec campus-backend sh -c 'wget -q -T3 -O- https://example.com >/dev/null && echo "Internet joignable" || echo "-> pas de sortie Internet"'
```

Résultats attendus : l'API répond ; `/actuator/health` ne renvoie plus que `{"status":"UP"…}` sans détail de la base ; seul `127.0.0.1:8081` écoute ; le frontend ne résout même pas `postgres` ; le backend ne sort pas sur Internet.

> **💡 Accès navigateur :** le port n'écoute que sur la boucle locale de l'EC2. Depuis ton poste, ouvre un tunnel : `ssh -L 8081:127.0.0.1:8081 ubuntu@<IP_EC2>` puis <http://localhost:8081>.

> **⚠️ Si un service redémarre en boucle**, lis `docker compose -f docker-compose.securise.yml logs <service>` : un message `Read-only file system` indique un répertoire inscriptible manquant (à ajouter en `tmpfs`), un `Permission denied` sur le volume indique un volume créé par un passage précédent (`down -v` puis `up -d`).

> **❓ À toi de répondre**
> 1. Quels risques de ton `RISQUES.md` peux-tu maintenant marquer « Corrigé en : atelier 02 » ? Mets la colonne à jour.
> 2. Quel risque reste **visiblement** ouvert dans `docker-compose.securise.yml` ?

---

## Et pour l'atelier suivant ?

L'[atelier 03](../Atelier-03-Secrets-Vulnerabilites-Registre/README.md) sort les secrets de l'image, mesure les vulnérabilités et publie l'image dans un registre privé. Il part de l'état que tu viens de construire (Dockerfiles durcis, `backend/.dockerignore`, `securite/origine/`, `docker-compose.securise.yml` avec ses deux mots de passe « PROVISOIRE », images `1.0.0` et `1.1.0`), mais il le recrée depuis son propre `scripts/starter/` : son script de préparation sauvegarde ton `~/campus-app` et reprend ton `securite/RISQUES.md`. Tu peux donc garder ton travail en place.

## Nettoyage

Rien d'obligatoire : le script de préparation de l'atelier 03 arrête lui-même les piles. Vérifie seulement que le conteneur de test a bien été supprimé :

```bash
docker rm -f backend-durci 2>/dev/null || true
```

<details>
<summary><strong>Nettoyage complet (si tu t'arrêtes ici)</strong></summary>

```bash
cd ~/campus-app
docker compose -f docker-compose.securise.yml down -v
docker compose -f docker-compose.local.yml down -v
docker rm -f backend-durci 2>/dev/null || true
docker image prune -f
```

Garde `~/campus-app/securite/RISQUES.md` : il sert jusqu'au Module 5.

</details>

---

## Points clés

- Un tag est mutable, un digest ne l'est pas : les images de base s'épinglent par `@sha256:`.
- Tout ce qui est dans l'image sert l'attaquant : build multi-étapes, runtime minimal (JRE Alpine ou distroless), utilisateur non-root numérique, application en lecture seule.
- Un `.dockerignore` ne s'applique qu'au contexte de build où il se trouve.
- `USER`, `--cap-drop ALL`, `no-new-privileges`, `--read-only` + `tmpfs` et un réseau `internal` sont complémentaires : chacun ferme une porte différente.
- Aucun conteneur applicatif ne monte le socket Docker ni un répertoire sensible de l'hôte ; seul le point d'entrée est publié, et sur une interface précise.

## Critères de validation

- [ ] `docker run --rm --entrypoint id campus-backend:1.1.0 -u` → `10001` ; la même commande sur `1.0.0` → `0`.
- [ ] `grep FROM ~/campus-app/backend/Dockerfile` → deux images épinglées par `@sha256:` ; `~/campus-app/backend/.dockerignore` existe.
- [ ] `docker run --rm --entrypoint id campus-frontend:1.1.0 -u` → `101`, et `frontend/Dockerfile` contient `USER 101:101`.
- [ ] `docker compose -f docker-compose.securise.yml up -d` → l'API répond sur `127.0.0.1:8081`, `sudo ss -tlnp` ne montre ni 5432, ni 8080, ni 5050, ni 9090.
- [ ] `docker compose -f docker-compose.securise.yml exec campus-backend sh -c 'touch /app/x'` est refusé et `grep CapBnd /proc/1/status` dans ce conteneur affiche `0000000000000000`.
- [ ] La colonne « Corrigé en » de `securite/RISQUES.md` est à jour.
