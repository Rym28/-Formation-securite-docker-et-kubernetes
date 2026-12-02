# Atelier 02 — Durcir l'image et l'exécution des conteneurs

**Objectifs pédagogiques**

- construire une image backend minimale, non-root, épinglée par digest ;
- mesurer les privilèges qu'un conteneur reçoit par défaut ;
- lancer la pile avec des options restrictives et un réseau cloisonné.

**Point de départ :** le backend tourne en root dans une Ubuntu complète, et tous les ports sont publiés (atelier 01, `securite/RISQUES.md`). Tu fermes ces portes : d'abord l'image (`1.0.0` → `1.1.0`), puis l'exécution de la pile.

> **🖥️ Où taper les commandes ?**
> Sur **ton poste**, dans un terminal : **PowerShell** sous Windows, **Terminal** sous macOS ou Linux. Docker Desktop doit être démarré.
> Quand une commande diffère selon le système, elle est donnée en deux variantes. Sinon, le bloc est le même partout.

---

## Étape 0 — Préparer l'environnement

▶️ **À faire :** prépare ton poste et ta copie de l'application, en quatre temps :

1. Démarre **Docker Desktop**.
2. Dans un terminal, place-toi à la racine de ton clone du dépôt de formation (`formation`).
3. Lance les deux scripts du starter :

**Windows (PowerShell)**

```powershell
# Aller dans le dossier de l'atelier (depuis la racine du dépôt de formation)
cd "labs\01-Sécurité des conteneurs\Atelier-02-Durcir-Image-Execution"
# Vérifier et installer les outils de l'atelier
.\scripts\starter\01-installer-prerequis.ps1
# Recréer le point de départ de l'atelier dans ~/campus-app
.\scripts\starter\02-preparer-environnement.ps1
```

**Linux / macOS (Bash)**

```bash
# Aller dans le dossier de l'atelier (depuis la racine du dépôt de formation)
cd "labs/01-Sécurité des conteneurs/Atelier-02-Durcir-Image-Execution"
# Vérifier et installer les outils de l'atelier
bash scripts/starter/01-installer-prerequis.sh
# Recréer le point de départ de l'atelier dans ~/campus-app
bash scripts/starter/02-preparer-environnement.sh
```

**Résultat attendu :** 5 services `running` et la ligne `==> Environnement prêt pour l'atelier 02`. Le build Maven prend quelques minutes.

4. Ouvre le dossier `~/campus-app` dans **VS Code**. Le starter y a déposé :

| Fichier | Rôle |
| :--- | :--- |
| `securite/origine/backend-1.0.0.Dockerfile` | Le Dockerfile d'origine, pour comparer |
| `backend/Dockerfile` | Le Dockerfile durci, **à compléter** (exercice 1) |
| `securite/demo-contexte.Dockerfile` | Une démonstration du contexte de build (exercice 1) |
| `docker-compose.securise.yml` | Le compose durci, **à compléter** (exercice 3) |

<details>
<summary><strong>Repartir de zéro</strong></summary>

Supprime ce que l'atelier a créé, puis relance `02-preparer-environnement` (il sauvegarde `~/campus-app` avant de le recréer) :

```bash
# Supprimer le conteneur de test
docker rm -f backend-durci
# Aller dans ta copie de l'application
cd ~/campus-app
# Arrêter la pile durcie et supprimer ses volumes
docker compose -f docker-compose.securise.yml down -v
# Supprimer les images durcies
docker rmi campus-backend:1.1.0 campus-frontend:1.1.0
```

</details>

---

## Exercice 1 — Durcir l'image backend

### Étape 1 — Inspecter le Dockerfile durci

▶️ **À faire :** ouvre côte à côte, dans VS Code, `securite/origine/backend-1.0.0.Dockerfile` (l'origine) et `backend/Dockerfile` (la version durcie à compléter). Lis-les sans rien modifier.

> **⭐ 🕵️ Enquête** — compare les deux Dockerfiles comme un auditeur :
> 1. Le Dockerfile durci a deux `FROM`. Que contient chaque étape, et laquelle se retrouve dans l'image finale ?
> 2. Que font les lignes `addgroup` / `adduser` ? Pourquoi un UID fixe supérieur à 10000, sans shell ni répertoire personnel ?
> 3. Pourquoi le JAR est-il copié avec `--chown=root:root --chmod=0444`, alors que l'application ne tourne pas en root ?
> 4. À quoi sert le `HEALTHCHECK` ?

<details>
<summary><strong>💡 Indice : le <code>HEALTHCHECK</code></strong></summary>

Docker sait alors si l'application répond, et pas seulement si le processus existe (CIS 4.6). Compose s'en sert avec `depends_on: condition: service_healthy`.

</details>

### Étape 2 — Récupérer les digests des images de base

Un tag (`21-jre-alpine`) peut être déplacé par l'éditeur. Un digest (`sha256:…`) désigne un contenu précis.

▶️ **À faire :** télécharge les deux images de base, puis affiche leur digest :

```bash
# Tirer l'image de build
docker pull -q maven:3.9.11-eclipse-temurin-21
# Tirer l'image d'exécution
docker pull -q eclipse-temurin:21-jre-alpine
# Afficher le digest de l'image de build
docker inspect --format '{{index .RepoDigests 0}}' maven:3.9.11-eclipse-temurin-21
# Afficher le digest de l'image d'exécution
docker inspect --format '{{index .RepoDigests 0}}' eclipse-temurin:21-jre-alpine
```

**Résultat attendu :** deux lignes de la forme `image@sha256:…`.

> **⭐ 💥 Et si… l'éditeur republiait demain `21-jre-alpine` avec un autre contenu ?**
> 1. Que se passe-t-il au prochain build avec le tag ? Avec le digest ?
> 2. Quel inconvénient l'épinglage introduit-il ?

<details>
<summary><strong>💡 Indice : l'inconvénient</strong></summary>

L'image ne reçoit plus seule les correctifs publiés sous le même tag. Qui mettra le digest à jour ? (Module 5)

</details>

### Étape 3 — Compléter le Dockerfile durci

▶️ **À faire :** complète les champs marqués `À COMPLÉTER` dans `backend/Dockerfile` :

1. `<DIGEST_MAVEN>` et `<DIGEST_JRE>` : colle la partie `sha256:…` affichée à l'étape 2 ;
2. `eclipse-temurin:________` : le tag de l'image JRE ;
3. `USER ________` : l'UID et le GID créés par `adduser`, sous la forme `UID:GID`.

Enregistre. Laisse `<TON_COMPTE>` tel quel : tu le rempliras à l'atelier 04.

<details>
<summary><strong>💡 Indice : pourquoi des valeurs numériques ?</strong></summary>

Kubernetes (`runAsNonRoot`) vérifie qu'un `USER` numérique n'est pas 0 sans lire `/etc/passwd`. Avec un nom, il ne peut pas le prouver.

</details>

### Étape 4 — Ajouter un `.dockerignore` au backend

Piège : le `.dockerignore` est à la racine de `campus-app`, mais le contexte de build du backend est `backend/`. **Il ne s'applique pas.**

▶️ **À faire :** prouve-le avec un faux secret, puis corrige-le :

1. Ouvre `securite/demo-contexte.Dockerfile` et lis ses trois lignes.
2. Dans VS Code, crée le fichier `backend/.env` contenant `DB_PASSWORD=FAUX-mot-de-passe-de-demo`.
3. Lance la démonstration avec le contexte `backend/` :

```bash
# Construire la démo : la sortie liste le contexte envoyé au démon
docker build --no-cache --progress=plain -f securite/demo-contexte.Dockerfile backend
```

**Résultat attendu :** dans la sortie de l'étape `RUN ls -a /ctx`, tu vois `.env`.

4. Dans VS Code, crée `backend/.dockerignore` avec ce contenu :

```text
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
```

5. Relance la même commande `docker build`. **Résultat attendu :** `.env` n'apparaît plus.
6. Supprime `backend/.env`.

### Étape 5 — Construire et comparer 1.0.0 et 1.1.0

▶️ **À faire :** construis l'image durcie, puis compare la taille, l'utilisateur et les outils des deux versions :

```bash
# Construire l'image backend durcie
docker build -t campus-backend:1.1.0 backend
```


```bash
# Lister les versions de l'image backend
docker images campus-backend
# Utilisateur de l'image d'origine
docker run --rm --entrypoint id campus-backend:1.0.0
# Utilisateur de l'image durcie
docker run --rm --entrypoint id campus-backend:1.1.0
# Outils présents dans l'image d'origine
docker run --rm --entrypoint sh campus-backend:1.0.0 -c 'for t in bash apt apk curl wget; do command -v $t >/dev/null && echo $t; done'
# Outils présents dans l'image durcie
docker run --rm --entrypoint sh campus-backend:1.1.0 -c 'for t in bash apt apk curl wget; do command -v $t >/dev/null && echo $t; done'
```

**Résultat attendu :** `1.1.0` est bien plus petite et tourne en `uid=10001`.

> **⭐ 🎭 Dans la peau de l'attaquant** — entre la 1.0.0 et la 1.1.0, qu'est-ce qui a changé pour toi, et qu'est-ce qui te reste ?

<details>
<summary><strong>💡 Indice : ce qui reste dans Alpine</strong></summary>

Busybox fournit `wget` et `sh`. `apk` installe des paquets. L'`ENTRYPOINT` en a-t-il besoin ?

</details>

### Étape 6 — Faire de même pour le frontend

Le frontend tourne déjà en non-root, mais son Dockerfile ne le **déclare** pas : un scanner le signalera.

▶️ **À faire :** épingle et déclare l'utilisateur du frontend :

1. Affiche le digest de son image de base :

```bash
# Tirer l'image de base du frontend
docker pull -q nginxinc/nginx-unprivileged:1.27-alpine
# Afficher le digest de l'image du frontend
docker inspect --format '{{index .RepoDigests 0}}' nginxinc/nginx-unprivileged:1.27-alpine
```

2. Dans `frontend/Dockerfile`, ajoute ce digest au `FROM` (`FROM nginxinc/nginx-unprivileged:1.27-alpine@sha256:…`), puis ajoute à la fin la ligne `USER 101:101`. Enregistre.
3. Construis l'image et vérifie son utilisateur :

```bash
# Construire l'image frontend durcie
docker build -q -t campus-frontend:1.1.0 frontend
# Utilisateur de l'image frontend durcie
docker run --rm --entrypoint id campus-frontend:1.1.0
```

**Résultat attendu :** `uid=101`.

4. Dans `securite/RISQUES.md`, remplis la colonne « Corrigé en » pour les risques d'image traités.

<details>
<summary>💬 Pour aller plus loin : 3 questions d'approfondissement</summary>

> **🕵️ Enquête** *(étape 4)* — que fait `securite/demo-contexte.Dockerfile` ? Que prouve la présence de `.env` dans sa sortie ?

> **🕵️ Enquête** *(étape 4)* — relis la démonstration et ton `.dockerignore` :
> 1. Quel `.dockerignore` Docker applique-t-il lors d'un build ?
> 2. Pourquoi exclure aussi `Dockerfile*` et `*.md` ?

> **🪤 Question piège** *(étape 6)* — l'image `1.0.0` tourne déjà en `uid=101`. À quoi sert alors `USER 101:101` ?

</details>

---

## Exercice 2 — Mesurer les privilèges par défaut

### Étape 1 — Les capabilities accordées sans rien demander

▶️ **À faire :** affiche les capabilities du backend d'origine, puis crée un fichier dans son dossier applicatif :

```bash
# Capabilities effectives (CapEff) et maximales (CapBnd) du backend d'origine
docker exec campus-backend-local grep -E 'Cap(Eff|Bnd)' /proc/1/status
# Créer un fichier dans le dossier de l'application
docker exec campus-backend-local touch /app/porte-derobee
# Vérifier que le fichier a bien été créé
docker exec campus-backend-local ls -l /app/porte-derobee
```

▶️ **À faire :** lance deux fois le même test de lecture d'un fichier en `chmod 000` : avec les capabilities par défaut, puis sans aucune :

> **🔮 Ton pari** — root lit-il un fichier en `chmod 000` ? Et root privé de toute capability ?

```bash
# Root avec les capabilities par défaut tente de lire un fichier en chmod 000
docker run --rm alpine:3.20 sh -c 'echo secret > /f && chmod 000 /f && cat /f'
# Même test sans aucune capability
docker run --rm --cap-drop ALL alpine:3.20 sh -c 'echo secret > /f && chmod 000 /f && cat /f'
```

**Résultat attendu :** le premier affiche `secret`, le second `Permission denied`.

> **⭐ 🕵️ Enquête** — pourquoi le second `cat` échoue-t-il, alors que le processus est toujours root ?

<details>
<summary><strong>💡 Indice : la capability en jeu</strong></summary>

`CAP_DAC_OVERRIDE` permet à root d'ignorer les permissions des fichiers. `00000000a80425fb` est le jeu par défaut de Docker, `0000000000000000` signifie aucune capability.

</details>

### Étape 2 — Le danger des montages de l'hôte

▶️ **À faire :** monte le fichier des mots de passe de l'hôte Docker dans un conteneur, d'abord en root, puis en non-root :

> **🔮 Ton pari** — le montage est en lecture seule (`:ro`) : root pourra-t-il afficher les lignes de `/etc/shadow` ?

```bash
# En root : tenter de lire le fichier des mots de passe de l'hôte monté en lecture seule
docker run --rm -v /etc/shadow:/hote-shadow:ro alpine:3.20 head -3 /hote-shadow
# Même montage, en utilisateur non-root
docker run --rm --user 10001:10001 -v /etc/shadow:/hote-shadow:ro alpine:3.20 cat /hote-shadow
```

**Résultat attendu :** le premier affiche 3 lignes, le second `Permission denied`. Avec Docker Desktop, l'hôte est la VM Linux de Docker.

**À retenir :** un conteneur applicatif ne monte jamais le socket Docker (`/var/run/docker.sock`, CIS 5.31), ni `/`, `/etc`, `/proc` ou `/var/run` de l'hôte (CIS 5.5).

> **⭐ 🕵️ Enquête** — le montage est en `:ro`. Pourquoi n'a-t-il pas empêché la lecture ?
>
> **⭐ 🎭 Dans la peau de l'attaquant** — pourquoi un conteneur qui monte le socket Docker te donne-t-il le root de l'hôte ?

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **🎭 Dans la peau de l'attaquant** *(étape 1)* — tu as pu créer `/app/porte-derobee` : quels deux défauts cela te révèle-t-il ?

</details>

---

## Exercice 3 — Restreindre l'exécution de la pile

### Étape 1 — Lancer le backend 1.1.0 avec des options restrictives

▶️ **À faire :** lance le backend durci sur le réseau de la pile d'origine, sans publier de port :

**Windows (PowerShell)**

```powershell
# Lancer le backend 1.1.0 avec toutes les restrictions, sans port publié
docker run -d --name backend-durci `
  --network campus-app_default `
  --read-only --tmpfs /tmp `
  --cap-drop ALL `
  --security-opt no-new-privileges:true `
  --memory 768m --pids-limit 300 `
  -e SPRING_DATASOURCE_URL=jdbc:postgresql://postgres:5432/campus `
  -e SPRING_DATASOURCE_USERNAME=campus `
  -e SPRING_DATASOURCE_PASSWORD=campus `
  campus-backend:1.1.0
```

**Linux / macOS (Bash)**

```bash
# Lancer le backend 1.1.0 avec toutes les restrictions, sans port publié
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
```

| Option | Ce qu'elle empêche |
| :--- | :--- |
| `--read-only` + `--tmpfs /tmp` | Déposer un outil ou modifier le code |
| `--cap-drop ALL` | Utiliser les privilèges noyau restants |
| `no-new-privileges` | Escalader via un binaire setuid |
| `--memory`, `--pids-limit` | Saturer l'hôte |
| Pas de `-p` | Joindre le backend directement |

▶️ **À faire :** attends une minute, puis vérifie son état :

```bash
# État du backend durci (attendu : healthy)
docker ps --filter name=backend-durci
```

**Résultat attendu :** `Up … (healthy)`.

▶️ **À faire :** vérifie que l'API répond, puis rejoue les gestes de l'attaquant (écrire, installer un outil) :

```bash
# L'API fonctionne toujours
docker exec backend-durci wget -qO- http://127.0.0.1:8080/api/departments
# Utilisateur du processus
docker exec backend-durci id
# Capabilities : tout est à zéro
docker exec backend-durci grep -E 'Cap(Eff|Bnd)' /proc/1/status
# Tenter d'écrire dans l'application (refusé)
docker exec backend-durci touch /app/porte-derobee
# Tenter d'installer un outil (refusé)
docker exec backend-durci apk add curl
```

**Résultat attendu :** l'API répond, `uid=10001`, capabilities à zéro, puis deux refus (`Read-only file system`, `Permission denied`).

> **⭐ 🕵️ Enquête** — pourquoi `CapBnd` est-il à zéro ici, et pas avec un simple `USER` non-root ?

<details>
<summary><strong>💡 Indice : effectives ou limites ?</strong></summary>

`CapEff` : ce que le processus utilise. `CapBnd` : le plafond de ce qu'il pourrait acquérir (via un setuid, par exemple).

</details>

<details>
<summary><strong>💡 Indice : <code>backend-durci</code> s'arrête</strong></summary>

`docker logs backend-durci`. Si `postgres` est injoignable, la pile d'origine ne tourne plus : relance l'étape 0.

</details>

▶️ **À faire :** supprime le conteneur de test :

```bash
# Supprimer le conteneur de test
docker rm -f backend-durci
```

### Étape 2 — Inspecter puis compléter le compose durci

▶️ **À faire :** ouvre `docker-compose.securise.yml` dans VS Code et lis-le sans rien modifier.

> **⭐ 🕵️ Enquête** — lis le compose durci comme un auditeur :
> 1. Que fait le bloc `x-durcissement`, et comment chaque service le reprend-il (`<<: *durcissement`) ?
> 2. Quels services sont sur les réseaux `edge`, `front` et `back` ? Pourquoi le frontend est-il le seul sur `edge`, le seul réseau qui n'est pas `internal` ?
> 3. Combien de ports sont publiés ? Où sont passés pgAdmin et Prometheus ?
> 4. Pourquoi PostgreSQL reçoit-il des `tmpfs` ?

▶️ **À faire :** complète maintenant les champs `À COMPLÉTER`, en reprenant les options de l'étape 1 :

1. `read_only`, `cap_drop`, `security_opt` dans `x-durcissement` ;
2. l'adresse de publication du frontend : la boucle locale ;
3. `internal` du réseau `back` ;
4. `<DIGEST_POSTGRES>` : le digest affiché par les commandes ci-dessous.

```bash
# Tirer l'image PostgreSQL
docker pull -q postgres:16-alpine
# Afficher le digest de l'image PostgreSQL
docker inspect --format '{{index .RepoDigests 0}}' postgres:16-alpine
```

▶️ **À faire :** enregistre, puis vérifie la syntaxe :

```bash
# Valider la syntaxe du compose (aucune sortie = valide)
docker compose -f docker-compose.securise.yml config -q
```

**Résultat attendu :** aucune sortie (pas d'erreur).

<details>
<summary><strong>💡 Indice : valeurs attendues</strong></summary>

`true`, `ALL`, `no-new-privileges`, `127.0.0.1`, `true`.

</details>

<details>
<summary><strong>💡 Indice : qui parle à qui ?</strong></summary>

NGINX relaie `/api/` vers `campus-backend` (réseau `front`). Le backend joint la base (réseau `back`). Un réseau `internal` n'a pas de sortie Internet, et Docker n'y publie aucun port : le frontend a donc besoin d'un réseau ordinaire (`edge`) pour le port 8081.

</details>

▶️ **À faire :** arrête la pile d'origine, puis démarre la pile durcie :

```bash
# Arrêter la pile d'origine (elle occupe le port 8081)
docker compose -f docker-compose.local.yml down
# Démarrer la pile durcie en arrière-plan
docker compose -f docker-compose.securise.yml up -d
```

▶️ **À faire :** attends une minute, puis vérifie :

```bash
# Lister les services de la pile durcie et leur état
docker compose -f docker-compose.securise.yml ps
```

**Résultat attendu :** 3 services `running` (ou `healthy`).

> **⚠️ Un service redémarre en boucle ?** Lis `docker compose -f docker-compose.securise.yml logs <service>`. `Read-only file system` : il manque un `tmpfs`. `Permission denied` sur le volume : `down -v`, puis `up -d`.

### Étape 3 — Vérifier le cloisonnement

▶️ **À faire :** teste l'API et l'Actuator :

**Windows (PowerShell)**

```powershell
# Compter les départements renvoyés par l'API
curl.exe -s http://127.0.0.1:8081/api/departments | jq 'length'
# Vérifier que l'Actuator ne détaille plus la base
curl.exe -s http://127.0.0.1:8081/actuator/health
```

**Linux / macOS (Bash)**

```bash
# Compter les départements renvoyés par l'API
curl -s http://127.0.0.1:8081/api/departments | jq 'length'
# Vérifier que l'Actuator ne détaille plus la base
curl -s http://127.0.0.1:8081/actuator/health
```

▶️ **À faire :** liste les ports publiés, puis teste les deux chemins qui doivent être fermés (frontend → base, backend → Internet) :

```bash
# Lister les conteneurs et leurs ports publiés
docker ps --format '{{.Names}}  {{.Ports}}'
# Depuis le frontend, tenter de joindre PostgreSQL (doit échouer)
docker compose -f docker-compose.securise.yml exec campus-frontend nc -z -w2 postgres 5432
# Depuis le backend, tenter de sortir sur Internet (doit échouer)
docker compose -f docker-compose.securise.yml exec campus-backend wget -q -T3 -O- https://example.com
```

**Résultat attendu :**
- l'API répond ;
- `/actuator/health` ne renvoie que `{"status":"UP"…}`, sans détail de la base ;
- seul `127.0.0.1:8081` est publié ;
- le frontend ne trouve pas `postgres` (`bad address`) ;
- le backend ne sort pas sur Internet (`bad address`).

▶️ **À faire :** dans `securite/RISQUES.md`, remplis la colonne « Corrigé en » pour les risques d'exécution fermés par la pile durcie.

> **⭐ 🎭 Dans la peau de l'attaquant** — quel risque reste visiblement ouvert dans le compose ?

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **🕵️ Enquête** *(étape 3)* — quels risques de `RISQUES.md` marques-tu « Corrigé en : atelier 02 » ?

</details>

---

## Points clés

- Un tag est mutable, un digest ne l'est pas.
- Image minimale : multi-étapes, JRE seul, utilisateur non-root numérique, application en lecture seule.
- Un `.dockerignore` ne vaut que pour son contexte de build.
- `--cap-drop ALL`, `no-new-privileges`, `--read-only` et un réseau `internal` ferment chacun une porte différente.

## Critères de validation

- [ ] `docker run --rm --entrypoint id campus-backend:1.1.0 -u` → `10001` ; la même commande sur `1.0.0` → `0`.
- [ ] `backend/Dockerfile` : deux `FROM` épinglés par `@sha256:` ; `backend/.dockerignore` existe.
- [ ] `docker run --rm --entrypoint id campus-frontend:1.1.0 -u` → `101`, et `frontend/Dockerfile` contient `USER 101:101`.
- [ ] Avec `docker-compose.securise.yml`, l'API répond sur `127.0.0.1:8081` et `docker ps` ne montre aucun autre port publié.
- [ ] `docker compose -f docker-compose.securise.yml exec campus-backend touch /app/x` est refusé.
- [ ] La colonne « Corrigé en » de `securite/RISQUES.md` est à jour.

## Et après ?

L'[atelier 03](../Atelier-03-Secrets-Vulnerabilites-Registre/README.md) sort les secrets de l'image, scanne les vulnérabilités et publie l'image. Son starter recrée ton état actuel et reprend ton `RISQUES.md` : rien à nettoyer.

<details>
<summary><strong>Nettoyage complet (si tu t'arrêtes ici)</strong></summary>

```bash
# Aller dans ta copie de l'application
cd ~/campus-app
# Arrêter la pile durcie et supprimer ses volumes
docker compose -f docker-compose.securise.yml down -v
# Arrêter la pile d'origine et supprimer ses volumes
docker compose -f docker-compose.local.yml down -v
# Supprimer les images inutilisées
docker image prune -f
```

Garde `securite/RISQUES.md` : il sert jusqu'au Module 5.

</details>
