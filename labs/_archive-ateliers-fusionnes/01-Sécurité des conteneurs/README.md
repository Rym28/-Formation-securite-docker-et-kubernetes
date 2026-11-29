# Lab 01 — Sécuriser les conteneurs Docker

---

## Objectif

> **Module(s) Dawan : 1 — Comprendre les risques et principes de sécurité des conteneurs · 2 — Sécuriser les images, registres et exécutions Docker** · **Objectifs visés : 1, 2, 3** · **Durée indicative : 4 h 00**

Le Campus Summer Portal tourne « tel quel » sur ta machine : le backend Java s'exécute en **root**, PostgreSQL écoute sur toutes les interfaces de l'hôte avec le mot de passe `campus`, pgAdmin et Prometheus sont tirés en `:latest`. Un attaquant qui obtient une exécution de code dans le backend se retrouve root, avec un shell, un gestionnaire de paquets et un accès direct à la base. Et rien, dans la chaîne de livraison, n'empêche une image vulnérable d'atteindre le registre.

Tu vas :
- analyser campus-app « avec les yeux d'un attaquant » et **lister ses principaux risques** (livrable du Module 1) ;
- durcir l'image backend : runtime minimal, utilisateur non-root, base épinglée par digest, `.dockerignore` ;
- restreindre l'exécution : capabilities, système de fichiers en lecture seule, réseau cloisonné, volumes ;
- sortir les secrets de l'image et les injecter à l'exécution ;
- mesurer les vulnérabilités avec Trivy, corriger, et fixer un seuil bloquant ;
- publier l'image dans un registre privé (GHCR) avec un jeton à portée minimale, et la référencer par digest ;
- construire un pipeline build → scan bloquant → push par digest et **rédiger une politique d'analyse d'images** (livrable du Module 2).

**La règle : aucune image ne sort de la machine de build sans être non-root, minimale, sans secret, scannée sous un seuil défini, et référencée par son digest.**

---

## Le fil rouge — Campus Summer Portal

Le portail « Horizon Stages » de l'Université Horizon publie des offres de stage et reçoit des candidatures. Le navigateur appelle le **frontend NGINX**, qui relaie `/api/*` et `/actuator/*` vers le **backend Spring Boot** ; le backend lit et écrit dans **PostgreSQL** et expose ses métriques sur `/actuator/prometheus`. En local, `docker-compose.local.yml` ajoute pgAdmin et Prometheus.

| Composant | Image (compose d'origine) | Port conteneur | Publié sur l'hôte |
| :--- | :--- | :--- | :--- |
| Frontend | `nginxinc/nginx-unprivileged:1.27-alpine` | 8080 | `0.0.0.0:8081` |
| Backend | construite depuis `backend/Dockerfile` (runtime `eclipse-temurin:21-jre`) | 8080 | `0.0.0.0:8080` |
| PostgreSQL | `postgres:16-alpine` | 5432 | `0.0.0.0:5432` |
| pgAdmin | `dpage/pgadmin4:latest` | 80 | `0.0.0.0:5050` |
| Prometheus | `prom/prometheus:latest` | 9090 | `0.0.0.0:9090` |

Endpoints utiles : `GET /api/dashboard`, `GET /api/departments`, `GET /api/internships`, `GET|POST /api/applications`, `/actuator/health`, `/actuator/info`, `/actuator/prometheus`.

Dans cet atelier, tu attaques puis durcis **l'image backend** (`campus-backend:1.0.0` → `campus-backend:1.1.0`), **l'exécution** de toute la pile (`docker-compose.securise.yml`) et **la chaîne de publication** (GHCR + GitHub Actions). Tout se passe en Docker sur l'EC2 de lab : pas de Kubernetes ici.

---

## Prérequis — Vérifier un départ propre

**Durée : ≈ 10 min.** **Objectif :** disposer des outils, d'une copie fraîche de campus-app et d'une machine sans restes d'un passage précédent.

Connecte-toi à l'EC2 de lab et vérifie les outils :

```bash
docker version --format 'Docker {{.Server.Version}}'
docker compose version
git --version
jq --version
df -h / | tail -1      # prévois au moins 8 Go libres (images Maven/JDK)
```

Installe Trivy s'il est absent, **en version épinglée et en vérifiant l'empreinte** de l'archive (tu appliques déjà la règle de provenance à tes outils) :

```bash
trivy --version 2>/dev/null || {
  TRIVY_VERSION=0.58.1
  cd /tmp
  curl -sSLO "https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz"
  curl -sSLO "https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/trivy_${TRIVY_VERSION}_checksums.txt"
  grep "trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz" "trivy_${TRIVY_VERSION}_checksums.txt" | sha256sum -c - \
    && tar -xzf "trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz" trivy \
    && sudo install -m 0755 trivy /usr/local/bin/trivy
  cd ~
}
trivy --version
```

> **💡 Version de Trivy :** utilise la version validée par la formatrice si elle diffère. Ne prends jamais « la dernière » sans contrôle : en 2025-2026, plusieurs actions et binaires de la chaîne CI/CD ont été compromis en réécrivant des tags de version (voir Partie F).

Repère les restes d'un passage précédent :

```bash
docker ps -a --format '{{.Names}}' | grep -E 'campus|backend-durci' || echo "aucun conteneur campus"
docker volume ls --format '{{.Name}}' | grep -E 'campus' || echo "aucun volume campus"
ls -d ~/campus-app 2>/dev/null && echo "ATTENTION : ~/campus-app existe déjà"
```

S'il reste quelque chose, supprime-le (et mets de côté une ancienne copie de campus-app plutôt que de l'écraser) :

```bash
[ -f ~/campus-app/docker-compose.local.yml ] && (cd ~/campus-app && docker compose -f docker-compose.local.yml down -v)
[ -f ~/campus-app/docker-compose.securise.yml ] && (cd ~/campus-app && docker compose -f docker-compose.securise.yml down -v)
docker rm -f backend-durci 2>/dev/null || true
[ -d ~/campus-app ] && mv ~/campus-app ~/campus-app.bak.$(date +%Y%m%d%H%M)
```

Récupère campus-app. Tu travailles **toujours dans ta copie `~/campus-app`**, jamais dans le dépôt de formation :

```bash
[ -d ~/formation ] || git clone <URL_DU_DEPOT_DE_FORMATION> ~/formation
cp -r ~/formation/campus-app ~/campus-app
mkdir -p ~/campus-app/securite
cd ~/campus-app && ls
```

---

## Partie A — Analyser campus-app avec les yeux d'un attaquant (≈ 35 min)

### Étape 1 — Démarrer la pile d'origine

**Objectif :** lancer campus-app exactement comme le livre l'équipe de développement.

```bash
cd ~/campus-app
docker compose -f docker-compose.local.yml up -d --build
```

Le build Maven prend quelques minutes. **Pendant ce temps**, ouvre `docker-compose.local.yml` et `backend/Dockerfile` et note tout ce qui te choque. Quand tout est démarré :

```bash
docker compose -f docker-compose.local.yml ps
curl -s http://localhost:8081/api/departments | jq '.[0]'
```

Donne à l'image backend construite par Compose le nom de référence de l'atelier :

```bash
docker tag campus-app-campus-backend:latest campus-backend:1.0.0
docker images campus-backend
```

### Étape 2 — Constater qu'un conteneur n'est pas une VM

**Objectif :** mesurer ce que l'isolation d'un conteneur ne fournit pas.

Une VM embarque son propre noyau, isolé par l'hyperviseur. Un conteneur n'est qu'un **processus de l'hôte**, cloisonné par des namespaces et des cgroups, qui partage le noyau de l'hôte.

```bash
echo "Noyau de l'hôte      : $(uname -r)"
echo "Noyau du conteneur   : $(docker exec campus-backend-local uname -r)"
ps -eo user,pid,cmd | grep '[j]ava -jar'
```

<details open>
<summary><strong>Point de contrôle — Que t'apprennent ces trois lignes ?</strong></summary>

- A) Le conteneur a son propre noyau et son processus est invisible depuis l'hôte
- B) Même noyau, et le processus Java apparaît sur l'hôte, exécuté par `root`
- C) Même noyau, mais le processus apparaît sous l'utilisateur `ubuntu`

<details>
<summary><strong>Réponse</strong></summary>

**B.** Le noyau est partagé : une faille noyau exploitée depuis le conteneur touche l'hôte entier. Et sans espace de noms utilisateur (*user namespace*), le `root` du conteneur **est** l'UID 0 de l'hôte : seuls les namespaces, les capabilities et seccomp le retiennent. C'est l'« isolation limitée » du programme.

</details>
</details>

### Étape 3 — Inventorier ce que l'attaquant trouve dans le backend

**Objectif :** mesurer la surface d'attaque de l'image `campus-backend:1.0.0`.

```bash
docker exec campus-backend-local id
docker exec campus-backend-local sh -c 'for t in bash sh apt apt-get dpkg curl wget perl python3 nc; do command -v $t >/dev/null && echo "présent : $t"; done'
docker exec campus-backend-local sh -c 'grep -E "^(NAME|VERSION)=" /etc/os-release'
docker images campus-backend:1.0.0 --format 'Taille : {{.Size}}'
docker history campus-backend:1.0.0 --format '{{.Size}}\t{{.CreatedBy}}' | head -15
```

<details open>
<summary><strong>Point de contrôle — Qu'est-ce qui sert l'application, et qu'est-ce qui sert l'attaquant ?</strong></summary>

<details>
<summary><strong>Réponse</strong></summary>

L'application n'a besoin que d'une JVM et de `app.jar`. Tout le reste (shell `bash`, `apt`/`dpkg` pour installer des outils, éventuellement `curl`/`wget` pour télécharger une charge ou exfiltrer des données, une distribution Ubuntu complète) **sert l'attaquant**, et chaque paquet est une source de CVE. Le tout s'exécute en `uid=0(root)` : aucune instruction `USER` dans le Dockerfile. Le build multi-étapes est déjà là (Maven ne part pas en production) : c'est un bon point, mais l'étage d'exécution reste lourd.

</details>
</details>

### Étape 4 — Cartographier l'exposition réseau et les secrets

**Objectif :** repérer ce qui est joignable et ce qui est lisible sans aucune exploitation.

```bash
sudo ss -tlnp | grep -E ':(5432|5050|9090|8080|8081)\b'
grep -nE 'image:|PASSWORD|ports:|- "' docker-compose.local.yml
docker inspect campus-backend-local --format '{{json .Config.Env}}' | jq
curl -s http://localhost:8081/actuator/health | jq
curl -s http://localhost:8081/actuator/info | jq
```

Teste maintenant l'accès direct à la base **depuis l'hôte**, avec le mot de passe lu dans le compose :

```bash
docker run --rm --network host postgres:16-alpine \
  psql "postgresql://campus:campus@127.0.0.1:5432/campus" -c '\dt'
```

> **⚠️ Docker et le pare-feu :** les ports publiés sont écrits directement dans les règles `iptables` par Docker, **en contournant `ufw`**. Seul le groupe de sécurité AWS protège encore 5432, 5050 et 9090 sur cette EC2. Une règle de groupe de sécurité trop large, et la base des candidatures est sur Internet.

<details open>
<summary><strong>Point de contrôle — Combien de « portes » as-tu trouvées sans rien exploiter ?</strong></summary>

<details>
<summary><strong>Réponse</strong></summary>

Au moins : 5 ports publiés sur `0.0.0.0` dont **PostgreSQL** et **pgAdmin** (outil d'administration, mot de passe `admin`) ; des mots de passe en clair dans le compose et dans `docker inspect` ; `/actuator/health` qui détaille la base (`show-details: always`) et `/actuator/*` relayé publiquement par le frontend ; deux images en `:latest` (contenu non maîtrisé, non reproductible) ; aucune image épinglée par digest. Bon point à souligner : le frontend utilise déjà `nginx-unprivileged` (non-root, port 8080).

</details>
</details>

### Étape 5 — Rédiger la liste des risques (livrable fil rouge Module 1)

**Objectif :** formaliser les risques de l'architecture campus-app et les rattacher au CIS Docker Benchmark.

Le **CIS Docker Benchmark** est le référentiel public de configuration sécurisée de Docker (hôte, démon, images, exécution). Les fournisseurs cloud publient des recommandations équivalentes pour leurs registres et runtimes (ECR, ACR, Artifact Registry). Les numéros ci-dessous suivent la v1.6.0 : vérifie-les dans la version que ta structure applique.

| Section CIS (v1.6.0) | Recommandation |
| :--- | :--- |
| 4.1 | Créer un utilisateur pour le conteneur (pas de root) |
| 4.2 | N'utiliser que des images de base de confiance |
| 4.3 | Ne pas installer de paquets inutiles |
| 4.4 | Scanner les images et les reconstruire avec les correctifs |
| 4.6 | Ajouter une instruction `HEALTHCHECK` |
| 4.10 | Ne pas stocker de secrets dans les Dockerfiles |
| 5.3 | Restreindre les capabilities Linux |
| 5.5 | Ne pas monter de répertoires sensibles de l'hôte |
| 5.8 / 5.13 | N'ouvrir que les ports nécessaires / lier le trafic entrant à une interface précise |
| 5.10 / 5.28 | Limiter la mémoire / le nombre de processus |
| 5.12 | Monter le système de fichiers racine en lecture seule |
| 5.25 | Empêcher l'acquisition de privilèges supplémentaires (`no-new-privileges`) |
| 5.31 | Ne pas monter le socket Docker dans un conteneur |

Crée le fichier du livrable :

```bash
cat > ~/campus-app/securite/RISQUES.md << 'EOF'
# Risques de l'architecture campus-app (exécution Docker Compose d'origine)

Auteur : <ton nom> — Date : <date>
Périmètre : docker-compose.local.yml, backend/Dockerfile, frontend/Dockerfile

| # | Risque | Composant | Preuve (commande / observation) | Impact si exploité | Réf. CIS Docker | Corrigé en |
| :-- | :--- | :--- | :--- | :--- | :--- | :--- |
| R1 | Processus applicatif exécuté en root | backend | `docker exec campus-backend-local id` → uid=0 | Exécution de code = root dans le conteneur, UID 0 sur l'hôte en cas d'évasion | 4.1 | Partie B |
| R2 | Base de données publiée sur toutes les interfaces | postgres | `ss -tlnp` → 0.0.0.0:5432 ; `psql` depuis l'hôte OK | Lecture/modification des candidatures si le port devient joignable | 5.8, 5.13 | Partie C |
| R3 | | | | | | |
| R4 | | | | | | |
| R5 | | | | | | |
| R6 | | | | | | |
| R7 | | | | | | |
| R8 | | | | | | |

## Les 3 risques à traiter en priorité (et pourquoi)
1.
2.
3.

## Risques qui relèvent de Kubernetes (à reprendre aux Modules 3 et 4)
-
EOF
```

Complète **au moins 8 risques** à partir des étapes 2 à 4 (images `latest`, absence de digest, outils dans l'image, image Ubuntu complète, mots de passe en clair, pgAdmin exposé, Actuator bavard et relayé, capabilities par défaut, système de fichiers inscriptible, pas de limite mémoire/processus, pas de scan…). Garde la colonne « Corrigé en » à jour au fil des parties.

> **💡** Ce fichier est réutilisé à la fin de la formation (Module 5, plan de durcissement par étapes). Soigne la colonne « Preuve » : un risque sans preuve est une opinion.

---

## Partie B — Durcir l'image backend (≈ 35 min)

### Étape 6 — Épingler les images de base par digest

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

### Étape 7 — Réécrire le Dockerfile du backend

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

<details>
<summary><strong>Réponse — champs à compléter</strong></summary>

- `FROM eclipse-temurin:21-jre-alpine@sha256:…` : un JRE (pas de JDK, pas de compilateur) sur Alpine (musl + busybox, quelques dizaines de paquets au lieu de plusieurs centaines).
- `USER 10001:10001` : l'UID numérique plutôt que le nom, pour que Docker comme Kubernetes (`runAsNonRoot`) puissent vérifier qu'il ne s'agit pas de root sans lire `/etc/passwd`.

</details>

> **💡 Pourquoi un `HEALTHCHECK` ?** CIS 4.6 : Docker (et Compose avec `depends_on: condition: service_healthy`) sait alors si l'application répond vraiment, pas seulement si le processus existe. Le endpoint `liveness` ne révèle rien sur la base, contrairement à `/actuator/health` détaillé.

### Étape 8 — Ajouter un `.dockerignore` au contexte backend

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

### Étape 9 — Construire et comparer 1.0.0 et 1.1.0

**Objectif :** vérifier par la mesure que la surface d'attaque a diminué.

```bash
docker build -t campus-backend:1.1.0 backend
docker images campus-backend --format 'table {{.Tag}}\t{{.Size}}'
for v in 1.0.0 1.1.0; do
  echo "== $v : $(docker history -q campus-backend:$v | wc -l) couches, utilisateur : $(docker run --rm --entrypoint id campus-backend:$v -u)"
  docker run --rm --entrypoint sh campus-backend:$v -c 'for t in bash apt apk curl wget; do command -v $t >/dev/null && printf "%s " $t; done; echo'
done
```

<details open>
<summary><strong>Point de contrôle — Qu'est-ce qui a changé, et qu'est-ce qui reste ?</strong></summary>

<details>
<summary><strong>Réponse</strong></summary>

La 1.1.0 est nettement plus petite, s'exécute en UID `10001`, ne contient plus `bash` ni `apt`. Il reste `sh`, `apk` et `wget` (busybox) : Alpine est minimal, pas vide. Pour aller plus loin, une image *distroless* (`gcr.io/distroless/java21-debian12:nonroot`) ne contient ni shell ni gestionnaire de paquets, au prix d'un débogage plus difficile (et d'un `HEALTHCHECK` à porter ailleurs).

</details>
</details>

### Étape 10 — Appliquer la même démarche au frontend

**Objectif :** rendre visible et vérifiable une bonne pratique déjà présente.

Le frontend part déjà d'une image non-root, mais son Dockerfile ne le **déclare** pas : un scanner de configuration le signalera comme « exécuté en root » (Partie E). Épingle la base et rends l'utilisateur explicite :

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

---

## Partie C — Restreindre l'exécution des conteneurs (≈ 35 min)

### Étape 11 — Mesurer les privilèges par défaut d'un conteneur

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

### Étape 12 — Comprendre le danger des volumes et du socket Docker

**Objectif :** constater qu'un montage de l'hôte annule l'isolation.

```bash
# Root dans le conteneur + fichier de l'hôte monté = root sur ce fichier
docker run --rm -v /etc/shadow:/hote-shadow:ro alpine:3.20 sh -c 'cut -d: -f1 /hote-shadow | head -3; echo "-> fichier des mots de passe de l hote lu"'
docker run --rm --user 10001:10001 -v /etc/shadow:/hote-shadow:ro alpine:3.20 cat /hote-shadow || echo "-> refusé en non-root"
```

Le cas extrême est `-v /var/run/docker.sock:/var/run/docker.sock` : le conteneur pilote alors le démon Docker, donc peut lancer un conteneur privilégié monté sur `/` de l'hôte. **Aucun conteneur applicatif ne doit monter le socket** (CIS 5.31), ni `/`, `/etc`, `/proc`, `/var/run` de l'hôte (CIS 5.5). Les montages légitimes de configuration se font en `:ro`.

### Étape 13 — Lancer le backend 1.1.0 avec des options restrictives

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

<details open>
<summary><strong>Point de contrôle — Pourquoi `CapBnd` est-il à zéro ici et pas pour un simple `USER` non-root ?</strong></summary>

<details>
<summary><strong>Réponse</strong></summary>

Un processus non-root a des capabilities effectives nulles, mais l'ensemble limite (`CapBnd`) reste celui par défaut : un binaire setuid ou une faille pourrait les récupérer. `--cap-drop ALL` vide l'ensemble limite et `no-new-privileges` interdit toute acquisition ultérieure. Les deux mesures sont complémentaires de `USER`, pas redondantes.

</details>
</details>

```bash
docker rm -f backend-durci
```

### Étape 14 — Reporter le durcissement dans un `docker-compose.securise.yml`

**Objectif :** rendre ces options reproductibles pour toute la pile, avec un réseau cloisonné.

Récupère le digest de PostgreSQL puis écris le compose durci. pgAdmin et Prometheus sont retirés : un outil d'administration n'a rien à faire dans une pile exposée (surface d'attaque).

```bash
cd ~/campus-app
docker pull -q postgres:16-alpine
PG_DIGEST=$(docker inspect --format '{{index .RepoDigests 0}}' postgres:16-alpine | cut -d@ -f2)
cat > docker-compose.securise.yml << 'EOF'
# Pile campus-app durcie — Lab 01 (Partie C, secrets en Partie D)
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
      POSTGRES_PASSWORD: campus        # PROVISOIRE — remplacé par un secret en Partie D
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
      SPRING_DATASOURCE_PASSWORD: campus   # PROVISOIRE — Partie D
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

### Étape 15 — Vérifier le cloisonnement

**Objectif :** prouver que chaque risque d'exécution de la Partie A est fermé.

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

---

## Partie D — Sortir les secrets de l'image (≈ 20 min)

### Étape 16 — Démontrer la fuite d'un secret par `ENV`, `ARG` et les couches

**Objectif :** extraire un secret d'une image comme le ferait quiconque peut la tirer.

```bash
mkdir -p ~/campus-app/securite/demo-secret && cd ~/campus-app/securite/demo-secret
cat > Dockerfile.fuite << 'EOF'
# VOLONTAIREMENT NON SÉCURISÉ — démonstration
FROM campus-backend:1.0.0
ARG GHCR_TOKEN
ENV SPRING_DATASOURCE_PASSWORD=campus
RUN echo "token=${GHCR_TOKEN}" > /app/config-demo.env
RUN rm /app/config-demo.env
EOF
docker build -t campus-backend:fuite -f Dockerfile.fuite \
  --build-arg GHCR_TOKEN=ghp_FAUXFAUXFAUXFAUXFAUXFAUXFAUXFAUXFAUX .
```

Observe les avertissements de BuildKit (`SecretsUsedInArgOrEnv`), puis récupère les secrets par trois chemins :

```bash
# 1. Les métadonnées de l'image
docker inspect campus-backend:fuite --format '{{json .Config.Env}}' | jq
# 2. L'historique : la valeur de l'ARG apparaît dans la commande RUN
docker history --no-trunc campus-backend:fuite --format '{{.CreatedBy}}' | grep -o 'ghp_[A-Za-z]*'
# 3. Les couches : le fichier « supprimé » existe toujours dans la couche précédente
mkdir -p /tmp/fuite && docker save campus-backend:fuite | tar -x -C /tmp/fuite
for b in /tmp/fuite/blobs/sha256/*; do tar -tf "$b" 2>/dev/null | grep -q 'app/config-demo.env' && tar -xOf "$b" app/config-demo.env; done
```

Laisse un scanner le trouver à ta place :

```bash
trivy image --scanners secret --image-config-scanners secret campus-backend:fuite
```

<details open>
<summary><strong>Point de contrôle — Le `rm` de la dernière couche a-t-il protégé le jeton ?</strong></summary>

<details>
<summary><strong>Réponse</strong></summary>

Non. Chaque instruction produit une couche immuable ; la couche qui a écrit le fichier le contient toujours, et `docker save` la livre à quiconque possède l'image. De plus, la valeur de l'`ARG` est gravée dans l'historique. **Un secret qui a touché une couche est compromis : il faut le révoquer**, pas seulement le supprimer.

</details>
</details>

### Étape 17 — Injecter les secrets à l'exécution

**Objectif :** remplacer les mots de passe en clair du compose durci par un secret fourni au démarrage.

Crée le secret **hors de l'image et hors de Git**, dans un répertoire accessible à toi seul :

```bash
cd ~/campus-app
mkdir -p secrets && chmod 700 secrets
openssl rand -base64 24 | tr -d '\n' > secrets/db_password
chmod 644 secrets/db_password      # lisible par l'UID du conteneur ; le répertoire 700 protège sur l'hôte
printf 'secrets/\n.env\n*.tar\n' >> .gitignore
```

Modifie `docker-compose.securise.yml` :

```bash
# postgres : lit le mot de passe depuis un fichier (fonction native de l'image officielle)
sed -i 's|      POSTGRES_PASSWORD: campus        # PROVISOIRE — remplacé par un secret en Partie D|      POSTGRES_PASSWORD_FILE: /run/secrets/db_password|' docker-compose.securise.yml
# backend : Spring Boot lit /run/secrets comme un arbre de configuration (nom du fichier = nom de la propriété)
sed -i 's|      SPRING_DATASOURCE_PASSWORD: campus   # PROVISOIRE — Partie D|      SPRING_CONFIG_IMPORT: "configtree:/run/secrets/"|' docker-compose.securise.yml
grep -n 'PASSWORD\|CONFIG_IMPORT' docker-compose.securise.yml
```

Ajoute ensuite à la main, avec `nano docker-compose.securise.yml` :

```yaml
# sous le service postgres (même niveau que "environment:")
    secrets: [db_password]

# sous le service campus-backend (même niveau que "environment:")
    secrets:
      - source: db_password
        target: spring.datasource.password

# à la fin du fichier, au premier niveau
secrets:
  db_password:
    file: ./secrets/db_password
```

Le volume PostgreSQL a été initialisé avec l'ancien mot de passe : recrée-le, puis redémarre.

```bash
docker compose -f docker-compose.securise.yml down -v
docker compose -f docker-compose.securise.yml up -d
sleep 60
curl -s http://127.0.0.1:8081/api/departments | jq 'length'
docker compose -f docker-compose.securise.yml ps -q campus-backend | xargs docker inspect --format '{{json .Config.Env}}' | jq
grep -n 'PASSWORD: ' docker-compose.securise.yml || echo "-> plus aucun mot de passe en clair"
```

> **💡 Et si le build lui-même a besoin d'un secret** (dépôt Maven privé) ? Utilise un secret de build BuildKit, monté le temps d'une instruction et jamais écrit dans une couche : `RUN --mount=type=secret,id=maven_settings,target=/root/.m2/settings.xml mvn -B package`, construit avec `docker build --secret id=maven_settings,src=$HOME/.m2/settings.xml …`.

> **⚠️ Limite :** le secret reste lisible **dans** le conteneur par l'application (c'est son but). Ce que tu as gagné : il n'est plus dans l'image, ni dans `docker inspect`, ni dans le dépôt Git. En production, il viendrait d'un coffre (Vault, AWS Secrets Manager) ou d'un Secret Kubernetes chiffré au repos (Module 3).

---

## Partie E — Analyser les vulnérabilités avec Trivy (≈ 30 min)

### Étape 18 — Comparer les vulnérabilités de 1.0.0 et 1.1.0

**Objectif :** mesurer l'effet du durcissement sur les CVE et localiser celles qui restent.

```bash
cd ~/campus-app
for v in 1.0.0 1.1.0; do
  echo "== campus-backend:$v"
  trivy image --quiet --format json campus-backend:$v \
    | jq -r '[.Results[] | {cls: .Class, sev: (.Vulnerabilities // [])[].Severity}] | group_by(.cls) | map("\(.[0].cls) : " + (group_by(.sev) | map("\(.[0].sev)=\(length)") | join(" "))) | .[]'
done
```

| Sévérité (CVSS) | Lecture pratique |
| :--- | :--- |
| CRITICAL (9.0-10) | Exploitable à distance, souvent sans authentification, impact maximal |
| HIGH (7.0-8.9) | Exploitable sous conditions, impact fort |
| MEDIUM / LOW | Conditions restrictives ou impact limité : à suivre, rarement bloquant |

<details open>
<summary><strong>Point de contrôle — D'où viennent les CVE qui restent dans la 1.1.0 ?</strong></summary>

<details>
<summary><strong>Réponse</strong></summary>

Le passage à Alpine a fait chuter les CVE de classe `os-pkgs` (paquets du système). Celles qui restent sont surtout de classe `lang-pkgs` : les **bibliothèques Java embarquées dans `app.jar`** (Trivy ouvre le JAR Spring Boot et ses dépendances). Changer d'image de base n'y peut rien : il faut corriger les **dépendances** (`pom.xml`).

</details>
</details>

### Étape 19 — Corriger les dépendances du backend

**Objectif :** traiter la cause des CVE applicatives, puis vérifier par un second scan.

Liste les bibliothèques vulnérables CRITICAL et HIGH qui ont un correctif :

```bash
trivy image --quiet --format json --severity CRITICAL,HIGH --ignore-unfixed campus-backend:1.1.0 \
  | jq -r '.Results[] | select(.Class=="lang-pkgs") | .Vulnerabilities[]? | "\(.Severity)\t\(.PkgName) \(.InstalledVersion) -> \(.FixedVersion)\t\(.VulnerabilityID)"' | sort -u
grep -n -B2 '<version>' backend/pom.xml | grep -E 'artifactId|version'
```

Tu dois retrouver le pilote `org.postgresql:postgresql` en 42.6.0 (CVE-2024-1597, injection SQL, CRITICAL). Regarde le `pom.xml` : cette version est **forcée** à la main et écrase celle, corrigée, que gère le parent Spring Boot. Même erreur pour `micrometer-registry-prometheus`. Corrige en deux temps :

```bash
# 1. Supprimer les versions forcées : le parent Spring Boot gère des versions cohérentes et maintenues
sed -i '/<artifactId>micrometer-registry-prometheus<\/artifactId>/{n;/<version>/d}' backend/pom.xml
sed -i '/<artifactId>postgresql<\/artifactId>/{n;/<version>/d}' backend/pom.xml
# 2. Monter le parent Spring Boot sur la dernière version corrective de la branche supportée
#    (consulte https://spring.io/projects/spring-boot#learn — remplace 3.5.X par la version exacte)
sed -i '0,/<version>3.2.4<\/version>/s//<version>3.5.X<\/version>/' backend/pom.xml
grep -n -A1 'spring-boot-starter-parent' backend/pom.xml
```

Reconstruis la 1.1.0 (le téléchargement des nouvelles dépendances prend quelques minutes) et rescanne :

```bash
docker images -q campus-backend:1.1.0 > /tmp/id-avant
docker build -t campus-backend:1.1.0 backend
echo "ID avant : $(cat /tmp/id-avant)  —  ID après : $(docker images -q campus-backend:1.1.0)"
trivy image --quiet --severity CRITICAL,HIGH --ignore-unfixed campus-backend:1.1.0
```

> **💡 Note au passage :** tu viens de **réécrire le tag `1.1.0`** : même nom, contenu différent (l'ID a changé). Garde cette observation en tête pour la Partie F.

### Étape 20 — Fixer un seuil bloquant et gérer les exceptions

**Objectif :** transformer le scan en porte de sécurité et encadrer les exceptions.

```bash
trivy image --quiet --severity CRITICAL --ignore-unfixed --exit-code 1 campus-backend:1.0.0; echo "1.0.0 -> code $?"
trivy image --quiet --severity CRITICAL --ignore-unfixed --exit-code 1 campus-backend:1.1.0; echo "1.1.0 -> code $?"
```

Un code `1` fait échouer l'étape d'un pipeline : l'image n'est pas publiée. `--ignore-unfixed` évite de bloquer sur des CVE sans correctif disponible (elles restent visibles dans le rapport complet).

Analyse aussi le **Dockerfile lui-même** (mauvaises configurations) :

```bash
mkdir -p /tmp/df-orig && cp securite/origine/backend-1.0.0.Dockerfile /tmp/df-orig/Dockerfile
trivy config --quiet /tmp/df-orig       # Dockerfile d'origine
trivy config --quiet backend            # Dockerfile durci
trivy config --quiet frontend           # Dockerfile frontend avec USER explicite
```

<details open>
<summary><strong>Point de contrôle — Quelle règle échoue sur le Dockerfile d'origine ?</strong></summary>

<details>
<summary><strong>Réponse</strong></summary>

`DS002` (*Image user should not be 'root'*, HIGH) : aucune instruction `USER`. Le Dockerfile durci la passe. Sur le frontend, la même règle échouerait sans la ligne `USER 101:101`, alors que l'image de base est non-root : un scanner ne lit que ce qui est **déclaré**. Rends tes bonnes pratiques explicites.

</details>
</details>

Si une CVE CRITICAL subsiste sans correctif applicable à court terme, **ne baisse pas le seuil** : documente une exception datée dans `.trivyignore`, à la racine du dépôt :

```bash
cat > ~/campus-app/.trivyignore << 'EOF'
# Exceptions acceptées — format : <ID> exp:<AAAA-MM-JJ>
# Chaque ligne DOIT être précédée de : composant, justification, mesure compensatoire, approbateur.
# Exemple (factice, à supprimer) :
# Composant : exemple-lib 1.2.3 — Justification : code vulnérable non appelé par campus-backend
# Mesure compensatoire : endpoint non exposé — Approbateur : RSSI — Revue : à l'expiration
# CVE-0000-00000 exp:2026-12-31
EOF
```

> **⚠️** Une exception sans date d'expiration devient une faille permanente. Trivy ignore automatiquement une ligne dont la date `exp:` est dépassée : la CVE redevient bloquante.

---

## Partie F — Publier dans un registre privé et raisonner en digest (≈ 20 min)

### Étape 21 — Créer un jeton à portée minimale et s'authentifier sur GHCR

**Objectif :** pousser vers un registre avec le strict minimum de droits.

Sur GitHub : **Settings → Developer settings → Personal access tokens → Tokens (classic) → Generate new token (classic)**. Nom `ghcr-lab01`, expiration **7 jours**, coche **uniquement `write:packages`** (qui inclut `read:packages`). Ne coche ni `repo`, ni `delete:packages`, ni « tout ».

> **💡 Pourquoi un jeton classique ?** Les jetons « fine-grained » ne couvrent pas encore le registre de conteneurs GitHub. À défaut de granularité par dépôt, tu réduis la portée (un seul scope) et la durée (7 jours).

Saisis le jeton sans qu'il apparaisse à l'écran ni dans l'historique du shell :

```bash
export GH_USER=$(echo "<ton-compte-github>" | tr 'A-Z' 'a-z')   # GHCR exige des minuscules
read -rs -p "Jeton GHCR : " GHCR_TOKEN; echo
echo "$GHCR_TOKEN" | docker login ghcr.io -u "$GH_USER" --password-stdin
unset GHCR_TOKEN
```

Regarde où Docker l'a rangé :

```bash
jq '.auths | keys' ~/.docker/config.json
jq -r '.auths["ghcr.io"].auth' ~/.docker/config.json | base64 -d | cut -c1-12; echo "…"
```

> **⚠️** Sans *credential helper*, le jeton est stocké **encodé en base64, pas chiffré** dans `~/.docker/config.json`. Sur une machine partagée, utilise un credential helper (`docker-credential-pass`, `secretservice`) ou déconnecte-toi (`docker logout ghcr.io`) dès la fin du push. C'est une raison de plus pour un jeton court et à portée minimale.

### Étape 22 — Pousser l'image et relever son digest

**Objectif :** publier `campus-backend:1.1.0` et identifier son contenu de façon immuable.

```bash
docker tag campus-backend:1.1.0 ghcr.io/$GH_USER/campus-backend:1.1.0
docker push ghcr.io/$GH_USER/campus-backend:1.1.0
REF_DIGEST=$(docker inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' ghcr.io/$GH_USER/campus-backend:1.1.0 | grep ghcr.io)
echo "$REF_DIGEST" | tee ~/campus-app/securite/digest-backend-1.1.0.txt
```

Vérifie l'**autorisation** : un package poussé depuis la ligne de commande est **privé** par défaut. Déconnecté, tu ne peux plus le tirer :

```bash
docker logout ghcr.io
docker rmi ghcr.io/$GH_USER/campus-backend:1.1.0
docker pull ghcr.io/$GH_USER/campus-backend:1.1.0 || echo "-> accès anonyme refusé"
```

Sur GitHub, onglet **Packages → campus-backend → Package settings** : repère la visibilité (*Private*), la section **Manage access** (qui peut lire/écrire) et **Manage Actions access** (quels dépôts peuvent y publier depuis un workflow : tu t'en serviras en Partie G).

### Étape 23 — Démontrer qu'un tag ne garantit rien

**Objectif :** constater qu'un tag peut être réécrit et qu'un digest ne peut pas l'être.

Joue l'attaquant qui a volé un jeton `write:packages` : il republie l'image vulnérable et root **sous le tag `1.1.0`**.

```bash
read -rs -p "Jeton GHCR : " GHCR_TOKEN; echo
echo "$GHCR_TOKEN" | docker login ghcr.io -u "$GH_USER" --password-stdin; unset GHCR_TOKEN
docker tag campus-backend:1.0.0 ghcr.io/$GH_USER/campus-backend:1.1.0
docker push ghcr.io/$GH_USER/campus-backend:1.1.0
docker rmi ghcr.io/$GH_USER/campus-backend:1.1.0
echo "Par tag    : $(docker run --rm --pull always --entrypoint id ghcr.io/$GH_USER/campus-backend:1.1.0 -u)"
echo "Par digest : $(docker run --rm --pull always --entrypoint id $(cat ~/campus-app/securite/digest-backend-1.1.0.txt) -u)"
```

<details open>
<summary><strong>Point de contrôle — Que tire un déploiement qui référence `campus-backend:1.1.0` ?</strong></summary>

<details>
<summary><strong>Réponse</strong></summary>

L'image piégée, en root (`0`) : aucun changement de code, aucun changement de pipeline, et pourtant un autre contenu. Le digest, lui, renvoie toujours l'image durcie (`10001`). C'est le même mécanisme qui a permis des compromissions de chaîne CI/CD réelles (par exemple l'action GitHub `tj-actions/changed-files` en mars 2025, dont les tags de version ont été redirigés vers un commit malveillant) : **on épingle par digest (images) ou par SHA de commit (actions)**.

</details>
</details>

Restaure le tag puis déconnecte-toi :

```bash
docker tag campus-backend:1.1.0 ghcr.io/$GH_USER/campus-backend:1.1.0
docker push ghcr.io/$GH_USER/campus-backend:1.1.0
docker logout ghcr.io
```

> **💡 Et l'analyse de vulnérabilités côté registre ?** GHCR n'analyse pas les images. D'autres registres le font (Amazon ECR *scan on push* via Inspector, Docker Scout sur Docker Hub, Harbor avec Trivy intégré). Avec GHCR, l'analyse doit donc vivre **dans le pipeline**, et être **rejouée périodiquement** sur les images publiées : une image saine aujourd'hui sera vulnérable quand une nouvelle CVE sera publiée.

---

## Partie G — Atelier fil rouge : durcir un Dockerfile existant et définir une politique d'analyse d'images (≈ 50 min)

Tu as durci le Dockerfile du backend (Partie B). Il reste à garantir que **toute** future version passe par les mêmes contrôles, automatiquement, et à écrire la règle du jeu.

### Étape 24 — Pousser ta copie de campus-app dans un dépôt privé

**Objectif :** disposer d'un dépôt GitHub qui portera le pipeline.

1. Sur GitHub, crée un dépôt **privé** `campus-app-securite`, **sans** README.
2. Crée un jeton **fine-grained** dédié au push Git : **Settings → Developer settings → Fine-grained tokens**, expiration 7 jours, *Repository access* : **Only select repositories → `campus-app-securite`**, permissions **Contents : Read and write** et **Workflows : Read and write**. Rien d'autre.

```bash
cd ~/campus-app
sed -i "s|<TON_COMPTE>|$GH_USER|" backend/Dockerfile
git init -b main
git config user.name "<ton nom>"; git config user.email "<ton e-mail>"
git config credential.helper 'cache --timeout=3600'     # en mémoire, jamais en clair sur disque
cat .gitignore; git status --short | grep -E 'secrets|\.env' && echo "STOP : secret suivi" || echo "aucun secret suivi"
git add . && git commit -m "campus-app : image backend durcie, compose sécurisé"
git remote add origin https://github.com/$GH_USER/campus-app-securite.git
git push -u origin main      # identifiant : ton compte ; mot de passe : le jeton fine-grained
```

Si le package `campus-backend` existe déjà (Partie F), autorise le dépôt à y publier : **Packages → campus-backend → Package settings → Manage Actions access → Add repository → `campus-app-securite`, rôle Write**.

### Étape 25 — Écrire le pipeline build → scan bloquant → push par digest

**Objectif :** automatiser la règle de l'atelier dans GitHub Actions.

Le pipeline n'utilise **aucun jeton personnel** : il publie avec le `GITHUB_TOKEN` éphémère du job, dont les droits sont déclarés dans le fichier. Trivy tourne dans un conteneur épinglé et analyse une archive de l'image (`docker save`), sans monter le socket Docker. **Complète les champs `________`** :

```bash
mkdir -p .github/workflows
cat > .github/workflows/image-backend.yml << 'EOF'
name: Image backend — build, scan, push

on:
  push:
    branches: [main]
    paths: ["backend/**", ".trivyignore", ".github/workflows/image-backend.yml"]
  workflow_dispatch:

permissions:
  contents: read                       # droits par défaut minimaux pour tous les jobs

env:
  TRIVY_IMAGE: aquasec/trivy:0.58.1    # à épingler par digest (voir politique)

jobs:
  build-scan-push:
    runs-on: ubuntu-24.04
    permissions:
      contents: read
      packages: ________               # quel droit faut-il pour publier sur GHCR ?
    steps:
      - name: Récupérer le code
        uses: actions/checkout@v4.2.2

      - name: Calculer le nom de l'image (minuscules)
        run: echo "IMAGE=ghcr.io/${GITHUB_REPOSITORY_OWNER,,}/campus-backend" >> "$GITHUB_ENV"

      - name: Construire l'image
        run: docker build -t "$IMAGE:${GITHUB_SHA}" backend

      - name: Analyser le Dockerfile (bloquant sur HIGH/CRITICAL)
        run: >
          docker run --rm -v "$PWD:/src:ro" "$TRIVY_IMAGE"
          config --severity HIGH,CRITICAL --exit-code 1 /src/backend

      - name: Exporter l'image pour l'analyse
        run: docker save "$IMAGE:${GITHUB_SHA}" -o image.tar

      - name: Rapport complet (non bloquant)
        run: >
          docker run --rm -v "$PWD:/src" -w /src -v "$HOME/.cache/trivy:/root/.cache/trivy" "$TRIVY_IMAGE"
          image --input image.tar --format table --output trivy-report.txt --exit-code ________

      - name: Porte de sécurité (bloquante)
        run: >
          docker run --rm -v "$PWD:/src:ro" -w /src -v "$HOME/.cache/trivy:/root/.cache/trivy" "$TRIVY_IMAGE"
          image --input image.tar --severity ________ --ignore-unfixed --exit-code ________

      - name: Archiver le rapport
        if: ________                    # le rapport doit être disponible même si la porte a bloqué
        uses: actions/upload-artifact@v4.4.3
        with:
          name: trivy-report
          path: trivy-report.txt
          retention-days: 30

      - name: Publier sur GHCR et relever le digest
        run: |
          echo "${{ secrets.GITHUB_TOKEN }}" | docker login ghcr.io -u "${{ github.actor }}" --password-stdin
          docker push "$IMAGE:${GITHUB_SHA}"
          DIGEST=$(docker inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' "$IMAGE:${GITHUB_SHA}" | grep ghcr.io)
          echo "### Image publiée" >> "$GITHUB_STEP_SUMMARY"
          echo "\`$DIGEST\`" >> "$GITHUB_STEP_SUMMARY"

      - name: Se déconnecter du registre
        if: always()
        run: docker logout ghcr.io
EOF
```

<details>
<summary><strong>Indices</strong></summary>

- Le rapport doit toujours être produit : son code de sortie ne doit jamais faire échouer le job.
- La porte reprend le seuil de l'étape 20 (ou celui que fixera ta politique).
- La condition GitHub Actions qui exécute une étape « quoi qu'il arrive » est une expression `${{ … }}` d'un seul mot.
- Les étapes s'exécutent dans l'ordre et s'arrêtent à la première en échec : la publication ne peut donc pas avoir lieu si une analyse a échoué.

</details>

```bash
git add .github .trivyignore && git commit -m "ci : build, analyse Trivy bloquante, push GHCR par digest"
git push
```

Ouvre l'onglet **Actions** du dépôt et suis l'exécution. Si la porte bloque dès le premier passage, lis le rapport (artefact `trivy-report`) : corrige la dépendance si un correctif existe, sinon applique la procédure d'exception de ta politique (étape 27). Ne baisse pas le seuil pour « faire passer ».

> **💡 Limitation de débit :** si Trivy échoue au téléchargement de sa base (`TOOMANYREQUESTS`), ajoute `--db-repository public.ecr.aws/aquasecurity/trivy-db:2` aux deux commandes `image`.

### Étape 26 — Prouver que la chaîne bloque une régression

**Objectif :** vérifier par un rejet constaté que le contrôle fonctionne.

Simule un développeur qui « simplifie » le Dockerfile en supprimant l'utilisateur non-root :

```bash
sed -i 's/^USER 10001:10001$/# USER supprimé pour test/' backend/Dockerfile
git commit -am "test : régression volontaire (root)" && git push
```

Attendu : l'étape **Analyser le Dockerfile** échoue (`DS002`), les étapes suivantes sont ignorées, **aucune nouvelle image** n'apparaît dans le package. Annule ensuite la régression et vérifie que le pipeline redevient vert, avec le digest affiché dans le résumé du job :

```bash
git revert --no-edit HEAD && git push
```

> **Variante (facultative) :** remets `<version>42.6.0</version>` sous la dépendance `postgresql` du `pom.xml` : c'est alors la **porte de sécurité** sur l'image qui doit bloquer (CVE-2024-1597, CRITICAL, corrigée).

### Étape 27 — Rédiger la politique d'analyse d'images (livrable fil rouge Module 2)

**Objectif :** formaliser qui scanne quoi, quand, avec quel seuil, et ce qui se passe en cas d'échec.

Crée le gabarit et **complète chaque section** en t'appuyant sur ce que tu as mesuré dans l'atelier. Une politique n'est pas une liste de vœux : chaque règle doit correspondre à un contrôle vérifiable (une étape du pipeline, une commande, une revue planifiée).

```bash
cat > ~/campus-app/securite/POLITIQUE-ANALYSE-IMAGES.md << 'EOF'
# Politique d'analyse des images de conteneurs — campus-app

Version : 1.0 — Date : <date> — Propriétaire : <rôle> — Prochaine revue : <date>

## 1. Périmètre
- Images concernées : <images construites par l'équipe, images de base, images tierces (postgres…)>
- Registres autorisés : <…>   Registres interdits : <…>

## 2. Exigences de construction (Dockerfile)
| Exigence | Contrôle automatique | Réf. CIS |
| :--- | :--- | :--- |
| Image de base minimale et épinglée par digest | <…> | 4.2, 4.3 |
| Utilisateur non-root déclaré (`USER` numérique) | trivy config (DS002) | 4.1 |
| Aucun secret dans ENV/ARG/couches ; `.dockerignore` présent | <…> | 4.10 |
| <…> | <…> | <…> |

## 3. Moments d'analyse
| Moment | Outil / commande | Bloquant ? |
| :--- | :--- | :--- |
| Poste du développeur (avant commit) | <…> | Non |
| Pipeline, avant publication | <…> | <…> |
| Images déjà publiées (périodicité : <…>) | <…> | <…> |
| Avant déploiement en production | <…> | <…> |

## 4. Seuils de blocage
| Sévérité | Correctif disponible | Décision | Délai de correction |
| :--- | :--- | :--- | :--- |
| CRITICAL | Oui | <…> | <…> |
| CRITICAL | Non | <…> | <…> |
| HIGH | Oui | <…> | <…> |
| MEDIUM / LOW | — | <…> | <…> |
| Secret détecté | — | <…> | <révocation immédiate ?> |
| Mauvaise configuration HIGH/CRITICAL (Dockerfile) | — | <…> | <…> |

## 5. Exceptions
- Support : `.trivyignore` versionné, une entrée par CVE avec `exp:<AAAA-MM-JJ>`.
- Champs obligatoires : <composant, justification, mesure compensatoire, approbateur, date d'expiration>
- Durée maximale d'une exception : <…>   Approbateur : <…>
- Revue des exceptions : <…>

## 6. Publication et provenance
- Référence des images déployées : <tag ? digest ?>
- Identité qui publie : <jeton du pipeline ? jeton personnel ?>   Droits : <…>
- Épinglage des actions et outils du pipeline : <tag de version ? SHA de commit ? digest ?>

## 7. Rôles et responsabilités
| Activité | Développeur | Responsable sécurité | Ops / plateforme |
| :--- | :--- | :--- | :--- |
| Corriger une CVE bloquante | <R/A/C/I> | <…> | <…> |
| Accorder une exception | <…> | <…> | <…> |
| Rescanner les images publiées | <…> | <…> | <…> |
| Faire évoluer cette politique | <…> | <…> | <…> |

## 8. Que faire quand l'analyse échoue
1. <…>
2. <…>
3. <…>

## 9. Indicateurs suivis
- <ex. nombre d'exceptions actives, délai moyen de correction des CRITICAL…>
EOF
```

> **💡 Pour t'aider :** relis tes mesures des étapes 18 à 20, l'attaque de l'étape 23 et le rejet de l'étape 26. Ta politique doit expliquer pourquoi chacun de ces résultats est acceptable ou non.

Versionne les deux livrables :

```bash
cd ~/campus-app && git add securite/RISQUES.md securite/POLITIQUE-ANALYSE-IMAGES.md && git commit -m "livrables Modules 1 et 2" && git push
```

---

## Pour aller plus loin (hors programme)

- **Signer l'image publiée avec Cosign** (mode *keyless* dans GitHub Actions) : ajoute `id-token: write` aux permissions du job, installe Cosign avec `sigstore/cosign-installer`, puis `cosign sign --yes "$DIGEST"` ; vérifie avec `cosign verify --certificate-identity-regexp 'https://github.com/<ton-compte>/campus-app-securite/.*' --certificate-oidc-issuer https://token.actions.githubusercontent.com <image>@sha256:…`. La signature prouve **qui** a construit l'image ; le digest prouve **quoi**. Une image retaguée par un attaquant (étape 23) n'aurait pas de signature valide.
- **SBOM** : `trivy image --format cyclonedx --output sbom.json campus-backend:1.1.0`, puis `trivy sbom sbom.json` pour rescanner sans l'image.
- **Image distroless** : remplace la base d'exécution par `gcr.io/distroless/java21-debian12:nonroot` (épinglée par digest) et compare taille, CVE et outils présents.
- **Audit de l'hôte Docker** : *Docker Bench for Security* confronte la configuration du démon et des conteneurs au CIS Docker Benchmark (repris au Module 5).
- **Espaces de noms utilisateur** (`userns-remap`) ou **Docker rootless** : le root du conteneur n'est plus l'UID 0 de l'hôte.

---

## Nettoyage

```bash
cd ~/campus-app
docker compose -f docker-compose.securise.yml down -v
docker compose -f docker-compose.local.yml down -v
docker rm -f backend-durci 2>/dev/null || true
docker rmi campus-backend:fuite ghcr.io/$GH_USER/campus-backend:1.1.0 2>/dev/null || true
docker image prune -f
rm -rf /tmp/fuite /tmp/df-orig /tmp/id-avant
docker logout ghcr.io 2>/dev/null || true
git config --unset credential.helper; git credential-cache exit 2>/dev/null || true
```

Puis, sur GitHub : **révoque les deux jetons** (`ghcr-lab01` et le jeton fine-grained), et supprime le package `campus-backend` si tu n'en as plus besoin. Garde `~/campus-app` (images `campus-backend:1.0.0` / `1.1.0`, compose sécurisé, livrables dans `securite/`) : les ateliers suivants peuvent s'en servir.

---

## Ce qui vient de se passer

Tu es parti d'une pile qui fonctionnait parfaitement et qui offrait pourtant à un attaquant un compte root, un shell, un gestionnaire de paquets, une base joignable avec un mot de passe trivial et des images au contenu imprévisible. Tu as d'abord **nommé ces risques avec des preuves**, puis tu les as fermés couche par couche : l'image (runtime minimal, non-root, base épinglée), l'exécution (capabilities retirées, système de fichiers en lecture seule, réseau interne, un seul port en boucle locale), les secrets (hors de l'image, injectés au démarrage), les dépendances (CVE corrigées dans le `pom.xml`, pas dans l'image de base), et la publication (registre privé, jeton minimal, digest). Enfin, tu as rendu tout cela **non négociable** : un pipeline qui refuse de publier une régression, et une politique qui dit qui décide quand il bloque.

---

## Points clés

- Un conteneur est un processus de l'hôte qui partage son noyau : sans `USER`, son root est l'UID 0 de l'hôte, retenu seulement par les namespaces, les capabilities et seccomp.
- Tout ce qui est dans l'image sert l'attaquant : build multi-étapes, runtime minimal (JRE Alpine ou distroless), utilisateur non-root numérique, application en lecture seule.
- `USER`, `--cap-drop ALL`, `no-new-privileges`, `--read-only` + `tmpfs` et un réseau `internal` sont complémentaires : chacun ferme une porte différente.
- Un secret qui a touché une couche (`ENV`, `ARG`, fichier supprimé ensuite) est compromis : on l'injecte à l'exécution et on révoque celui qui a fui.
- Les CVE restantes d'une image durcie viennent souvent des dépendances applicatives : on corrige le `pom.xml`, pas le seuil.
- Un tag est mutable, un digest ne l'est pas : on publie et on déploie par digest, on épingle les actions par version précise ou SHA.
- Une politique d'analyse sans contrôle automatique n'est qu'une intention ; un contrôle sans politique ne dit pas qui décide en cas d'exception.

---

## Questions de réflexion

1. Ton backend durci tourne en UID 10001 avec `--cap-drop ALL`. Quelle classe d'attaque reste possible malgré tout, et quelle mesure du programme (Modules 3 à 5) la réduirait ?
2. Ton équipe veut garder `curl` dans l'image « pour déboguer en production ». Quels arguments opposes-tu, et quelle alternative proposes-tu ?
3. La porte de sécurité bloque une mise en production urgente à cause d'une CVE CRITICAL sans correctif. Qui décide, sur quels critères, et quelle trace doit rester ?
4. Pourquoi une image qui passe le scan aujourd'hui peut-elle être bloquante dans un mois sans qu'aucune ligne de code n'ait changé ? Comment ta politique traite-t-elle ce cas ?
5. Le pipeline publie avec le `GITHUB_TOKEN`. Qu'est-ce qui empêche encore une personne disposant d'un jeton `write:packages` de remplacer une image en production, et comment le détecterais-tu ?
6. Parmi les risques de ton `RISQUES.md`, lesquels ne peuvent pas être corrigés au niveau Docker et devront l'être dans Kubernetes ?

---

## Checklist de validation

- [ ] `~/campus-app/securite/RISQUES.md` contient au moins 8 risques, chacun avec une preuve, un impact et une référence CIS.
- [ ] `docker run --rm --entrypoint id campus-backend:1.1.0 -u` → `10001` ; la même commande sur `1.0.0` → `0`.
- [ ] `grep FROM ~/campus-app/backend/Dockerfile` → deux images épinglées par `@sha256:` ; `trivy config ~/campus-app/backend` → aucune erreur HIGH/CRITICAL.
- [ ] `docker compose -f docker-compose.securise.yml up -d` → l'API répond sur `127.0.0.1:8081`, `sudo ss -tlnp` ne montre ni 5432, ni 8080, ni 5050, ni 9090.
- [ ] `docker exec` dans le backend durci : écriture dans `/app` refusée, `CapBnd` à `0000000000000000`.
- [ ] `docker inspect` du backend sécurisé ne montre aucun mot de passe ; `docker-compose.securise.yml` n'en contient aucun en clair ; `secrets/` n'est pas suivi par Git.
- [ ] `trivy image --severity CRITICAL --ignore-unfixed --exit-code 1 campus-backend:1.1.0` → code `0` (ou exceptions datées et justifiées dans `.trivyignore`).
- [ ] Le pull anonyme de `ghcr.io/<compte>/campus-backend:1.1.0` est refusé ; `securite/digest-backend-1.1.0.txt` contient une référence `@sha256:`.
- [ ] Le commit de régression (suppression de `USER`) a fait échouer le pipeline sans publier d'image ; le commit suivant est vert et affiche un digest.
- [ ] `~/campus-app/securite/POLITIQUE-ANALYSE-IMAGES.md` est complété (seuils, moments d'analyse, exceptions avec expiration, responsabilités, action en cas d'échec) et versionné.
