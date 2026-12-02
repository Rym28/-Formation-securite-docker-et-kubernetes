# Atelier 01 — Analyser les risques d'une architecture conteneurisée

**Objectifs pédagogiques**

- montrer qu'un conteneur n'est pas une machine virtuelle ;
- inventorier la surface d'attaque d'une image et d'une pile Docker Compose ;
- rédiger une liste de risques argumentée, rattachée au CIS Docker Benchmark (`RISQUES.md`).

**La règle :** un risque sans preuve est une opinion. Chaque risque s'appuie sur une commande.

**Le fil rouge.** Le *Campus Summer Portal* publie des offres de stage. Le navigateur appelle le **frontend NGINX**, qui relaie `/api/*` vers le **backend Spring Boot**, qui lit et écrit dans **PostgreSQL**. En local, le compose ajoute pgAdmin et Prometheus. Cet atelier ne corrige rien : il **mesure** et **documente**.

> **🖥️ Où taper les commandes ?**
> Sur **ton poste**, dans un terminal : **PowerShell** sous Windows, **Terminal** sous macOS ou Linux. Docker Desktop doit être démarré.
> Une commande qui diffère selon le système est donnée en deux variantes ; sinon, un seul bloc vaut partout.

---

## Étape 0 — Préparer l'environnement

▶️ **À faire :** prépare ton poste et ta copie de l'application, en quatre temps :

1. Démarre **Docker Desktop** et attends l'état « Engine running ».
2. Ouvre un terminal et place-toi à la racine de ton clone du dépôt de formation (`formation`, atelier 00, étape 7.2).
3. Va dans le dossier de l'atelier, puis lance les deux scripts du starter :

**Windows (PowerShell)**

```powershell
# Aller dans le dossier de l'atelier (depuis la racine du dépôt de formation)
cd "labs\01-Sécurité des conteneurs\Atelier-01-Risques-Conteneurs"
# Vérifier et installer les outils de l'atelier
.\scripts\starter\01-installer-prerequis.ps1
# Recréer le point de départ de l'atelier dans ~/campus-app
.\scripts\starter\02-preparer-environnement.ps1
```

**Linux / macOS (Bash)**

```bash
# Aller dans le dossier de l'atelier (depuis la racine du dépôt de formation)
cd "labs/01-Sécurité des conteneurs/Atelier-01-Risques-Conteneurs"
# Vérifier et installer les outils de l'atelier
bash scripts/starter/01-installer-prerequis.sh
# Recréer le point de départ de l'atelier dans ~/campus-app
bash scripts/starter/02-preparer-environnement.sh
```

**Résultat attendu :** chaque outil marqué `ok`, puis la ligne `==> Environnement prêt pour l'atelier 01`. Une copie fraîche de l'application est dans `~/campus-app` (`C:\Users\<toi>\campus-app` sous Windows). Si une sauvegarde est annoncée, ton ancien travail y reste.

4. Ouvre le dossier `~/campus-app` dans **VS Code** (*Fichier → Ouvrir le dossier*). Tu y travailles pendant tout le Module 1, jamais dans le dépôt de formation.

<details>
<summary><strong>💡 Indice : « l'exécution de scripts est désactivée sur ce système »</strong></summary>

Autorise une fois les scripts locaux pour ton compte, puis relance :

```powershell
# Autoriser les scripts locaux pour ton compte (une seule fois)
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
```

</details>

<details>
<summary><strong>Repartir de zéro</strong></summary>

Arrête la pile, supprime l'image de référence, puis relance `02-preparer-environnement` (il sauvegarde `~/campus-app` avant de le recréer) :

```bash
# Aller dans ta copie de l'application
cd ~/campus-app
# Arrêter la pile d'origine et supprimer ses volumes
docker compose -f docker-compose.local.yml down -v
# Supprimer l'image de référence
docker rmi campus-backend:1.0.0
```

</details>

---

## Exercice 1 — Démarrer la pile et constater qu'un conteneur n'est pas une VM

### Étape 1 — Démarrer la pile d'origine

▶️ **À faire :** place-toi dans ta copie de l'application, puis démarre la pile telle que l'équipe la livre :

```bash
# Aller dans ta copie de l'application
cd ~/campus-app
# Construire les images et démarrer la pile d'origine en arrière-plan
docker compose -f docker-compose.local.yml up -d --build
```

▶️ **À faire :** pendant le build Maven (quelques minutes), ouvre dans VS Code `docker-compose.local.yml` et `backend/Dockerfile`, et note tout ce qui te choque.

▶️ **À faire :** quand la commande rend la main, vérifie que les services tournent et que l'API répond :

**Windows (PowerShell)**

```powershell
# Lister les services de la pile et leur état
docker compose -f docker-compose.local.yml ps
# Interroger l'API et afficher le premier département
curl.exe -s http://localhost:8081/api/departments | jq '.[0]'
```

**Linux / macOS (Bash)**

```bash
# Lister les services de la pile et leur état
docker compose -f docker-compose.local.yml ps
# Interroger l'API et afficher le premier département
curl -s http://localhost:8081/api/departments | jq '.[0]'
```

**Résultat attendu :** 5 services `running`, puis un département au format JSON. Si l'API ne répond pas, attends 30 secondes que Spring Boot démarre.

▶️ **À faire :** donne à l'image backend un nom stable, utilisé par tous les ateliers du module :

```bash
# Donner à l'image backend un nom stable
docker tag campus-app-campus-backend:latest campus-backend:1.0.0
# Lister les versions de l'image backend
docker images campus-backend
```

> **⭐ 🕵️ Enquête** — qu'as-tu noté de choquant dans le compose et le Dockerfile ? Garde ta liste pour les étapes suivantes.

<details>
<summary><strong>💡 Indice : <code>docker tag</code> échoue</strong></summary>

Compose nomme l'image `<dossier>-<service>`. Si ton dossier ne s'appelle pas `campus-app`, retrouve le nom avec `docker images`.

</details>

### Étape 2 — Constater qu'un conteneur n'est pas une VM

Une VM a son propre noyau ; un conteneur est un **processus** de l'hôte Docker (avec Docker Desktop, une petite VM Linux cachée) et partage son noyau.

▶️ **À faire :** affiche le noyau vu par deux conteneurs différents, puis cherche le processus Java depuis l'hôte :

> **🔮 Ton pari** — Alpine d'un côté, le backend Ubuntu de l'autre : même version de noyau, ou deux versions différentes ?

```bash
# Noyau vu par un conteneur Alpine
docker run --rm alpine:3.20 uname -r
# Noyau vu par le conteneur backend
docker exec campus-backend-local uname -r
# Lister les processus de l'hôte Docker (repère java -jar et son utilisateur)
docker run --rm --pid host alpine:3.20 ps -o user,pid,args
```

**Résultat attendu :** le même noyau deux fois. Dans la liste des processus, repère la ligne `java -jar /app/app.jar` et la colonne `USER`.

> **⭐ ⚖️ Tu tranches** — que t'apprennent ces commandes ?
> A) Chaque conteneur a son propre noyau, et son processus est invisible depuis l'hôte · B) Même noyau, et le processus Java apparaît sur l'hôte, exécuté par `root` · C) Même noyau, mais le processus apparaît sous un utilisateur ordinaire
>
> **⭐ 💥 Et si… une faille du noyau était exploitée depuis un conteneur ?** Qui est touché ? Et dans une VM ?

<details>
<summary><strong>💡 Indice : lire la liste des processus</strong></summary>

`--pid host` montre les processus de l'hôte Docker. La colonne `USER` est l'utilisateur **de l'hôte**. Qu'est-ce qu'un hyperviseur place entre une VM et l'hôte ? Et Docker ?

</details>

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **💥 Et si… ton dossier s'appelait autrement ?** *(étape 1)* Pourquoi un nom stable (`campus-backend:1.0.0`) plutôt que le nom généré par Compose ?

</details>

---

## Exercice 2 — Cartographier la surface d'attaque

### Étape 1 — Inventorier ce que l'attaquant trouve dans le backend

▶️ **À faire :** lance ces commandes **dans le conteneur** backend : utilisateur, outils présents, distribution, taille et couches de l'image.

```bash
# Utilisateur du processus backend
docker exec campus-backend-local id
# Chercher les outils utiles à un attaquant dans le backend
docker exec campus-backend-local sh -c 'for t in bash sh apt apt-get dpkg curl wget perl python3 nc; do command -v $t >/dev/null && echo present: $t; done'
# Distribution de l'image backend
docker exec campus-backend-local grep -e ^NAME= -e ^VERSION= /etc/os-release
# Afficher la taille de l'image backend
docker images campus-backend:1.0.0 --format 'Taille : {{.Size}}'
# Couches de l'image : taille et instruction qui les a créées
docker history campus-backend:1.0.0 --format '{{.Size}}\t{{.CreatedBy}}'
```

> **⭐ 🎭 Dans la peau de l'attaquant** — dans cet inventaire, qu'est-ce qui sert l'application, et qu'est-ce qui te sert, à toi ?

<details>
<summary><strong>💡 Indice : de quoi l'application a-t-elle besoin ?</strong></summary>

Relis la ligne `ENTRYPOINT` de `backend/Dockerfile`. Tout outil qui n'y sert pas est disponible pour quelqu'un d'autre.

</details>

### Étape 2 — Cartographier l'exposition réseau et les secrets

▶️ **À faire :** liste les ports publiés, les images et mots de passe du compose, les variables du backend, puis ce que révèle l'Actuator :

**Windows (PowerShell)**

```powershell
# Lister les conteneurs et leurs ports publiés
docker ps --format '{{.Names}}  {{.Ports}}'
# Repérer images, mots de passe et ports dans le compose
Select-String -Path docker-compose.local.yml -Pattern 'image:|PASSWORD|ports:|- "'
# Variables d'environnement du backend (mots de passe compris)
docker inspect campus-backend-local --format '{{json .Config.Env}}' | jq
# Lire l'état de santé détaillé exposé par l'Actuator
curl.exe -s http://localhost:8081/actuator/health | jq
# Lire les informations exposées par l'Actuator
curl.exe -s http://localhost:8081/actuator/info | jq
```

**Linux / macOS (Bash)**

```bash
# Lister les conteneurs et leurs ports publiés
docker ps --format '{{.Names}}  {{.Ports}}'
# Repérer images, mots de passe et ports dans le compose
grep -nE 'image:|PASSWORD|ports:|- "' docker-compose.local.yml
# Variables d'environnement du backend (mots de passe compris)
docker inspect campus-backend-local --format '{{json .Config.Env}}' | jq
# Lire l'état de santé détaillé exposé par l'Actuator
curl -s http://localhost:8081/actuator/health | jq
# Lire les informations exposées par l'Actuator
curl -s http://localhost:8081/actuator/info | jq
```

▶️ **À faire :** connecte-toi à la base **comme n'importe qui sur ton réseau**, avec le mot de passe lu dans le compose :

> **⭐ 🔮 Ton pari** — connexion refusée, ou tables affichées ? Et si elles s'affichent, combien ?

```bash
# Se connecter à PostgreSQL par le port publié et lister les tables
docker run --rm --add-host=host.docker.internal:host-gateway postgres:16-alpine psql "postgresql://campus:campus@host.docker.internal:5432/campus" -c '\dt'
```

**Résultat attendu :** la liste des 3 tables de l'application.

> **⚠️ Ports publiés sur `0.0.0.0`.** Ils sont joignables sur **toutes les interfaces de ton poste** : un voisin du même Wi-Fi atteint PostgreSQL, pgAdmin et Prometheus. Sur un serveur Linux, Docker contourne même le pare-feu `ufw`.

> **⭐ 🕵️ Enquête** — combien de « portes » as-tu trouvées dans ces sorties, sans rien exploiter ?

<details>
<summary><strong>💡 Indice : compter les « portes »</strong></summary>

Une porte : un port publié sur `0.0.0.0`, un mot de passe lisible, un endpoint de diagnostic accessible, une image `:latest` dont le contenu peut changer.

</details>

<details>
<summary>💬 Pour aller plus loin : 2 questions d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)* — dans `docker history`, quelles couches viennent de l'image de base, et lesquelles du Dockerfile ?

> **🎭 Dans la peau de l'attaquant** *(étape 2)* — pourquoi `/actuator/health` t'intéresse-t-il ?

</details>

---

## Exercice 3 — Rédiger la liste des risques

### Étape 1 — Rattacher les risques au CIS Docker Benchmark

Le **CIS Docker Benchmark** (v1.6.0) est le référentiel public de configuration sécurisée de Docker. Recommandations utiles ici :

| Section CIS | Recommandation |
| :--- | :--- |
| 4.1 | Créer un utilisateur pour le conteneur (pas de root) |
| 4.2 | N'utiliser que des images de base de confiance |
| 4.3 | Ne pas installer de paquets inutiles |
| 4.4 | Scanner les images et les reconstruire avec les correctifs |
| 4.6 | Ajouter une instruction `HEALTHCHECK` |
| 4.10 | Ne pas stocker de secrets dans les Dockerfiles |
| 5.3 | Restreindre les capabilities Linux |
| 5.5 | Ne pas monter de répertoires sensibles de l'hôte |
| 5.8 / 5.13 | N'ouvrir que les ports nécessaires / les lier à une interface précise |
| 5.10 / 5.28 | Limiter la mémoire / le nombre de processus |
| 5.12 | Système de fichiers racine en lecture seule |
| 5.25 | Empêcher l'acquisition de privilèges (`no-new-privileges`) |
| 5.31 | Ne pas monter le socket Docker dans un conteneur |

### Étape 2 — Rédiger `RISQUES.md`

▶️ **À faire :** rédige ta liste de risques argumentée :

1. Dans VS Code, crée le fichier `securite/RISQUES.md` (dans `~/campus-app`).
2. Colle ce gabarit : R1 et R2 montrent le niveau de détail attendu.

```markdown
# Risques de l'architecture campus-app (exécution Docker Compose d'origine)

Auteur : <ton nom> — Date : <date>
Périmètre : docker-compose.local.yml, backend/Dockerfile, frontend/Dockerfile

| # | Risque | Composant | Preuve (commande / observation) | Impact si exploité | Réf. CIS Docker | Corrigé en |
| :-- | :--- | :--- | :--- | :--- | :--- | :--- |
| R1 | Processus applicatif exécuté en root | backend | `docker exec campus-backend-local id` → uid=0 | Exécution de code = root dans le conteneur, UID 0 sur l'hôte en cas d'évasion | 4.1 | Atelier 02 |
| R2 | Base de données publiée sur toutes les interfaces | postgres | `docker ps` → 0.0.0.0:5432 ; `psql` depuis le réseau OK | Lecture/modification des candidatures par un voisin du réseau | 5.8, 5.13 | Atelier 02 |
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
```

3. Complète **au moins 8 risques** avec tes preuves des exercices 1 et 2, puis enregistre.

> **💡** Ce fichier te suit jusqu'au plan de durcissement final (Module 5). Soigne la colonne « Preuve ».

> **⭐ 🎭 Dans la peau de l'attaquant** — par quels 3 risques commencerais-tu ? Ce sont tes priorités : justifie par « facilité d'exploitation × impact ».
>
> **⭐ 🕵️ Enquête** — quel risque de ta liste ne pourra **pas** être corrigé au niveau de Docker, mais dans Kubernetes ?

<details>
<summary><strong>💡 Indice : je bloque à 5 ou 6 risques</strong></summary>

Reprends chaque ligne du tableau CIS : as-tu une preuve qu'elle n'est pas respectée ? Les capabilities par défaut (5.3), le système de fichiers inscriptible (5.12), l'absence de limites (5.10 / 5.28) et de `HEALTHCHECK` (4.6) sont des risques à part entière.

</details>

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)* — dans ce tableau, lesquelles portent sur l'**image**, et lesquelles sur l'**exécution** ?

</details>

---

## Points clés

- Un conteneur est un processus de l'hôte qui partage son noyau : sans `USER`, son root est le root de l'hôte.
- Tout ce qui est dans l'image sert l'attaquant : shell, gestionnaire de paquets, outils réseau.
- Un port publié sur `0.0.0.0` est joignable depuis tout le réseau.
- Les mots de passe d'un compose se lisent avec `docker inspect`.

## 🧠 Quiz de fin de module 1

1. Le conteneur Alpine et le backend Ubuntu affichent la même version avec `uname -r`. Pourquoi ?
   A) Les deux images embarquent la même version du noyau · B) Les conteneurs partagent le noyau de l'hôte Docker · C) Docker émule un noyau commun à tous les conteneurs
2. `docker exec campus-backend-local id` renvoie `uid=0(root)`. D'où cela vient-il ?
   A) `backend/Dockerfile` ne contient aucune instruction `USER` · B) `docker exec` ouvre toujours une session en root · C) Le compose lance le backend avec `privileged: true`
3. Quelle commande t'a montré le mot de passe de la base, passé au backend par le compose ?
   A) `docker ps` · B) `docker inspect campus-backend-local --format '{{json .Config.Env}}'` · C) `docker history campus-backend:1.0.0`
4. `docker ps` affiche `0.0.0.0:5432->5432/tcp` pour PostgreSQL. Qui peut tenter de s'y connecter ?
   A) Seulement les autres conteneurs de la pile · B) Seulement ton propre poste, par `localhost` · C) Toute machine qui joint ton poste sur le réseau
5. Le backend contient `bash`, `apt` et `dpkg`, alors que son `ENTRYPOINT` ne lance que `java -jar /app/app.jar`. À quelle recommandation CIS Docker rattaches-tu ce risque ?
   A) 4.3 — Ne pas installer de paquets inutiles · B) 5.12 — Système de fichiers racine en lecture seule · C) 4.6 — Ajouter une instruction `HEALTHCHECK`

## Critères de validation

- [ ] `docker compose -f docker-compose.local.yml ps` montre les 5 services, et l'API répond sur `http://localhost:8081/api/departments`.
- [ ] `docker run --rm --entrypoint id campus-backend:1.0.0 -u` → `0`.
- [ ] `securite/RISQUES.md` contient au moins 8 risques, chacun avec une preuve, un impact et une référence CIS.
- [ ] Les sections « 3 risques prioritaires » et « Risques qui relèvent de Kubernetes » sont remplies.

## Et après ?

L'[atelier 02](../Atelier-02-Durcir-Image-Execution/README.md) durcit l'image backend puis l'exécution de la pile. Son starter reprend ton `securite/RISQUES.md` : rien à nettoyer.

<details>
<summary><strong>Nettoyage complet (si tu t'arrêtes ici)</strong></summary>

```bash
# Aller dans ta copie de l'application
cd ~/campus-app
# Arrêter la pile d'origine et supprimer ses volumes
docker compose -f docker-compose.local.yml down -v
# Supprimer les images backend de l'atelier
docker rmi campus-backend:1.0.0 campus-app-campus-backend:latest
# Supprimer les images inutilisées
docker image prune -f
```

Garde `securite/RISQUES.md` : il sert jusqu'au Module 5.

</details>
