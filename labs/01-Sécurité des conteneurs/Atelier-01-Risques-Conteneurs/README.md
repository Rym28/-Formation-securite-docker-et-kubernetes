# Atelier 01 — Analyser les risques d'une architecture conteneurisée

> **Module Dawan : 1 — Comprendre les risques et principes de sécurité des conteneurs** · **Objectifs visés : 1 et 2** · **Jour 1** · **Durée : ≈ 45 min** · 🎯 **Atelier fil rouge du Module 1**

## Objectifs pédagogiques

- Tu sauras **distinguer** l'isolation d'un conteneur de celle d'une machine virtuelle, preuves à l'appui.
- Tu sauras **inventorier** la surface d'attaque d'une image (utilisateur, outils, distribution, couches).
- Tu sauras **cartographier** l'exposition réseau et les secrets lisibles d'une pile Docker Compose.
- Tu sauras **rattacher** chaque risque observé à une recommandation du CIS Docker Benchmark.
- Tu sauras **rédiger** une liste de risques argumentée (livrable fil rouge du Module 1 : `RISQUES.md`).

**La règle : un risque sans preuve est une opinion. Chaque risque listé s'appuie sur une commande ou une observation reproductible.**

---

## Contexte métier

Le Campus Summer Portal tourne « tel quel » sur ta machine : le backend Java s'exécute en **root**, PostgreSQL écoute sur toutes les interfaces de l'hôte avec le mot de passe `campus`, pgAdmin et Prometheus sont tirés en `:latest`. Un attaquant qui obtient une exécution de code dans le backend se retrouve root, avec un shell, un gestionnaire de paquets et un accès direct à la base. Et rien, dans la chaîne de livraison, n'empêche une image vulnérable d'atteindre le registre. Avant de corriger quoi que ce soit, tu vas **regarder cette pile avec les yeux d'un attaquant** et nommer ses risques.

### Le fil rouge — Campus Summer Portal

Le portail « Horizon Stages » de l'Université Horizon publie des offres de stage et reçoit des candidatures. Le navigateur appelle le **frontend NGINX**, qui relaie `/api/*` et `/actuator/*` vers le **backend Spring Boot** ; le backend lit et écrit dans **PostgreSQL** et expose ses métriques sur `/actuator/prometheus`. En local, `docker-compose.local.yml` ajoute pgAdmin et Prometheus.

| Composant | Image (compose d'origine) | Port conteneur | Publié sur l'hôte |
| :--- | :--- | :--- | :--- |
| Frontend | `nginxinc/nginx-unprivileged:1.27-alpine` | 8080 | `0.0.0.0:8081` |
| Backend | construite depuis `backend/Dockerfile` (runtime `eclipse-temurin:21-jre`) | 8080 | `0.0.0.0:8080` |
| PostgreSQL | `postgres:16-alpine` | 5432 | `0.0.0.0:5432` |
| pgAdmin | `dpage/pgadmin4:latest` | 80 | `0.0.0.0:5050` |
| Prometheus | `prom/prometheus:latest` | 9090 | `0.0.0.0:9090` |

Endpoints utiles : `GET /api/dashboard`, `GET /api/departments`, `GET /api/internships`, `GET|POST /api/applications`, `/actuator/health`, `/actuator/info`, `/actuator/prometheus`.

Dans les ateliers 01 à 05, tu attaques puis durcis **l'image backend** (`campus-backend:1.0.0` → `campus-backend:1.1.0`), **l'exécution** de toute la pile (`docker-compose.securise.yml`) et **la chaîne de publication** (GHCR + GitHub Actions). Tout se passe en Docker sur l'EC2 de lab : pas de Kubernetes ici. Cet atelier-ci ne corrige rien : il **mesure** et **documente**.

---

## Étape 0 — Préparer l'environnement (≈ 10 min)

**Objectif :** disposer des outils, d'une copie fraîche de campus-app et d'une machine sans restes d'un passage précédent.

Le dossier `scripts/starter/` de l'atelier prépare ce point de départ, que tu aies déjà travaillé sur campus-app ou non :

| Fichier | Contenu |
| :--- | :--- |
| `01-installer-prerequis.sh` | Vérifie les outils de base de `bootstrap` (Docker, Docker Compose, `git`, `jq`, `curl`, `ss`), l'accès au démon Docker et l'espace disque libre (au moins 8 Go pour les images Maven/JDK). Cet atelier n'a besoin d'**aucun outil supplémentaire**. |
| `02-preparer-environnement.sh` | Arrête les piles campus-app d'un passage précédent (conteneurs, réseaux, volumes), **sauvegarde** ton ancien `~/campus-app` dans `~/campus-app.sauvegarde-<date>`, puis copie une version fraîche et non durcie de campus-app dans `~/campus-app`, avec un dossier `securite/` vide. |

Connecte-toi à `bootstrap`, place-toi dans le dossier de l'atelier (dans `~/formation`, ton clone du dépôt de formation), puis lance les deux scripts :

```bash
cd ~/formation/labs/"01-Sécurité des conteneurs"/Atelier-01-Risques-Conteneurs
bash scripts/starter/01-installer-prerequis.sh
bash scripts/starter/02-preparer-environnement.sh
```

Résultat attendu : chaque outil marqué `ok`, puis le contenu de `~/campus-app` (notamment `backend`, `frontend`, `docker-compose.local.yml`, `securite`) et la dernière ligne `==> Environnement prêt pour l'atelier 01`. Si le script annonce une sauvegarde, tes anciens fichiers restent récupérables dans le dossier `~/campus-app.sauvegarde-<date>` qu'il indique.

Tu travailles **toujours dans ta copie `~/campus-app`**, jamais dans le dépôt de formation :

```bash
cd ~/campus-app && ls
```

<details>
<summary><strong>💡 Indice : le dossier <code>~/formation</code> n'existe pas</strong></summary>

Le dépôt de formation est cloné dans `~/formation` par le script d'installation de `bootstrap` (atelier 00). Si ton clone est ailleurs, remplace `~/formation` par son chemin : les scripts se repèrent par rapport à leur propre dossier et trouvent `campus-app/` à la racine du dépôt.

</details>

**Pendant que les scripts tournent**, relis le tableau du fil rouge ci-dessus et repère, rien qu'à la lecture, les composants qui te semblent les plus exposés : tu confronteras cette intuition aux mesures des exercices 1 et 2.

<details>
<summary><strong>Repartir de zéro</strong></summary>

Si l'atelier part dans une mauvaise direction (pile à moitié démarrée, fichiers modifiés par erreur), arrête la pile, supprime l'image de référence, puis relance le script de préparation : il met `~/campus-app` de côté dans `~/campus-app.sauvegarde-<date>` et recrée une copie fraîche.

```bash
cd ~/campus-app && docker compose -f docker-compose.local.yml down -v
docker rmi campus-backend:1.0.0 2>/dev/null || true
cd ~/formation/labs/"01-Sécurité des conteneurs"/Atelier-01-Risques-Conteneurs
bash scripts/starter/02-preparer-environnement.sh
```

</details>

---

## Exercice 1 — Démarrer la pile et constater qu'un conteneur n'est pas une VM (≈ 10 min)

> **Ce que tu vas comprendre :** un conteneur n'est qu'un processus de l'hôte qui partage son noyau. Sans espace de noms utilisateur, son root **est** le root de l'hôte.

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

> **❓ À toi de répondre**
> 1. Pendant le build, qu'as-tu noté de choquant dans `docker-compose.local.yml` et `backend/Dockerfile` ? Garde ta liste : tu la confronteras aux mesures des étapes suivantes.
> 2. Pourquoi l'atelier a-t-il besoin d'un nom d'image stable (`campus-backend:1.0.0`) plutôt que du nom généré par Compose ?

<details>
<summary><strong>💡 Indice : la commande <code>docker tag</code> échoue</strong></summary>

Compose nomme l'image `<nom du projet>-<nom du service>`, et le nom du projet est celui du dossier. Si tu n'as pas copié campus-app dans `~/campus-app` exactement, le nom diffère : retrouve-le avec `docker images | grep campus-backend`.

</details>

### Étape 2 — Constater qu'un conteneur n'est pas une VM

**Objectif :** mesurer ce que l'isolation d'un conteneur ne fournit pas.

Une VM embarque son propre noyau, isolé par l'hyperviseur. Un conteneur n'est qu'un **processus de l'hôte**, cloisonné par des namespaces et des cgroups, qui partage le noyau de l'hôte.

```bash
echo "Noyau de l'hôte      : $(uname -r)"
echo "Noyau du conteneur   : $(docker exec campus-backend-local uname -r)"
ps -eo user,pid,cmd | grep '[j]ava -jar'
```

> **❓ À toi de répondre**
> 1. Que t'apprennent ces trois lignes ?
>    - A) Le conteneur a son propre noyau et son processus est invisible depuis l'hôte
>    - B) Même noyau, et le processus Java apparaît sur l'hôte, exécuté par `root`
>    - C) Même noyau, mais le processus apparaît sous l'utilisateur `ubuntu`
> 2. Une faille du noyau est exploitée depuis le conteneur : qui est touché ? Compare avec la même faille exploitée dans une machine virtuelle.

<details>
<summary><strong>💡 Indice : lire la sortie de <code>ps</code></strong></summary>

La première colonne de `ps -eo user,pid,cmd` est l'utilisateur **de l'hôte** qui exécute le processus. Demande-toi ce qu'un hyperviseur place entre une VM et l'hôte, et ce que Docker place entre un conteneur et l'hôte.

</details>

---

## Exercice 2 — Cartographier la surface d'attaque (≈ 12 min)

> **Ce que tu vas comprendre :** sans rien exploiter, un attaquant trouve déjà dans cette pile un compte root, des outils, des ports ouverts et des mots de passe en clair.

### Étape 1 — Inventorier ce que l'attaquant trouve dans le backend

**Objectif :** mesurer la surface d'attaque de l'image `campus-backend:1.0.0`.

```bash
docker exec campus-backend-local id
docker exec campus-backend-local sh -c 'for t in bash sh apt apt-get dpkg curl wget perl python3 nc; do command -v $t >/dev/null && echo "présent : $t"; done'
docker exec campus-backend-local sh -c 'grep -E "^(NAME|VERSION)=" /etc/os-release'
docker images campus-backend:1.0.0 --format 'Taille : {{.Size}}'
docker history campus-backend:1.0.0 --format '{{.Size}}\t{{.CreatedBy}}' | head -15
```

> **❓ À toi de répondre**
> 1. Qu'est-ce qui sert l'application, et qu'est-ce qui sert l'attaquant ?
> 2. Dans `docker history`, quelles couches viennent de l'image de base et lesquelles de ton Dockerfile ?

<details>
<summary><strong>💡 Indice : de quoi l'application a-t-elle vraiment besoin ?</strong></summary>

Relis la dernière ligne de `backend/Dockerfile` (`ENTRYPOINT`) : elle dit exactement ce qu'il faut pour démarrer le backend. Tout outil de la liste qui n'y figure pas est disponible pour quelqu'un d'autre.

</details>

### Étape 2 — Cartographier l'exposition réseau et les secrets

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

> **❓ À toi de répondre**
> 1. Combien de « portes » as-tu trouvées sans rien exploiter ?
> 2. Pourquoi `/actuator/health` est-il intéressant pour un attaquant, alors qu'il ne renvoie « que » l'état de santé ?

<details>
<summary><strong>💡 Indice : compter les « portes »</strong></summary>

Une porte, c'est un port publié sur `0.0.0.0`, un mot de passe lisible sans exploitation, un endpoint d'administration ou de diagnostic accessible, ou une image dont le contenu peut changer sans que tu le saches (`:latest`). Reprends chaque ligne de sortie des commandes ci-dessus avec cette grille.

</details>

---

## Exercice 3 — Rédiger la liste des risques (livrable fil rouge Module 1) (≈ 13 min)

> **Ce que tu vas comprendre :** un référentiel public (CIS Docker Benchmark) transforme une impression de « pile mal sécurisée » en une liste de risques priorisée, opposable et réutilisable.

### Étape 1 — Rattacher les risques au CIS Docker Benchmark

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

> **❓ À toi de répondre**
> 1. Parmi ces recommandations, lesquelles portent sur l'**image** (ce qui est construit) et lesquelles sur l'**exécution** (la façon de lancer le conteneur) ?

### Étape 2 — Rédiger `RISQUES.md`

**Objectif :** produire le livrable du Module 1.

Crée le fichier du livrable :

```bash
cat > ~/campus-app/securite/RISQUES.md << 'EOF'
# Risques de l'architecture campus-app (exécution Docker Compose d'origine)

Auteur : <ton nom> — Date : <date>
Périmètre : docker-compose.local.yml, backend/Dockerfile, frontend/Dockerfile

| # | Risque | Composant | Preuve (commande / observation) | Impact si exploité | Réf. CIS Docker | Corrigé en |
| :-- | :--- | :--- | :--- | :--- | :--- | :--- |
| R1 | Processus applicatif exécuté en root | backend | `docker exec campus-backend-local id` → uid=0 | Exécution de code = root dans le conteneur, UID 0 sur l'hôte en cas d'évasion | 4.1 | Atelier 02 |
| R2 | Base de données publiée sur toutes les interfaces | postgres | `ss -tlnp` → 0.0.0.0:5432 ; `psql` depuis l'hôte OK | Lecture/modification des candidatures si le port devient joignable | 5.8, 5.13 | Atelier 02 |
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

Complète **au moins 8 risques** à partir des exercices 1 et 2 (images `latest`, absence de digest, outils dans l'image, image Ubuntu complète, mots de passe en clair, pgAdmin exposé, Actuator bavard et relayé, capabilities par défaut, système de fichiers inscriptible, pas de limite mémoire/processus, pas de scan…). Garde la colonne « Corrigé en » à jour au fil des ateliers 02 à 04.

> **💡** Ce fichier est réutilisé à la fin de la formation (Module 5, plan de durcissement par étapes). Soigne la colonne « Preuve » : un risque sans preuve est une opinion.

> **❓ À toi de répondre**
> 1. Quels sont tes 3 risques prioritaires ? Justifie l'ordre par la combinaison « facilité d'exploitation × impact ».
> 2. Quel risque de ta liste ne pourra **pas** être corrigé au niveau de Docker, et devra l'être dans Kubernetes ?

<details>
<summary><strong>💡 Indice : je bloque à 5 ou 6 risques</strong></summary>

Reprends une à une les sections CIS du tableau de l'étape 1 et demande-toi, pour chacune : « ai-je observé dans l'exercice 1 ou 2 une preuve que cette recommandation n'est pas respectée ? ». Les capabilities par défaut (5.3), le système de fichiers inscriptible (5.12), l'absence de limite mémoire et processus (5.10 / 5.28) et l'absence de `HEALTHCHECK` (4.6) sont des risques à part entière, même si tu ne les as pas encore exploités.

</details>

---

## Et pour l'atelier suivant ?

L'[atelier 02](../Atelier-02-Durcir-Image-Execution/README.md) durcit l'image backend puis l'exécution de la pile. Il repart de son propre `scripts/starter/` : son script de préparation sauvegarde ton `~/campus-app`, recrée une copie fraîche, redémarre la pile d'origine et reconstruit `campus-backend:1.0.0`. Tu peux garder ton travail en place : ton `securite/RISQUES.md` est repris automatiquement depuis la sauvegarde.

## Nettoyage

Rien d'obligatoire : le script de préparation de l'atelier 02 arrête lui-même la pile d'origine.

<details>
<summary><strong>Nettoyage complet (si tu t'arrêtes ici)</strong></summary>

```bash
cd ~/campus-app
docker compose -f docker-compose.local.yml down -v
docker rmi campus-backend:1.0.0 campus-app-campus-backend:latest 2>/dev/null || true
docker image prune -f
```

Garde `~/campus-app/securite/RISQUES.md` : il sert jusqu'au Module 5.

</details>

---

## Points clés

- Un conteneur est un processus de l'hôte qui partage son noyau : sans `USER`, son root est l'UID 0 de l'hôte, retenu seulement par les namespaces, les capabilities et seccomp.
- Tout ce qui est dans l'image sert l'attaquant : shell, gestionnaire de paquets, outils réseau et distribution complète élargissent la surface d'attaque et apportent des CVE.
- Les ports publiés par Docker contournent `ufw` : un port publié sur `0.0.0.0` n'est protégé que par le pare-feu externe.
- Les mots de passe en clair dans un compose se retrouvent dans `docker inspect`, donc chez quiconque peut parler au démon Docker.
- Le CIS Docker Benchmark fournit un vocabulaire commun pour nommer et prioriser les risques ; un risque sans preuve est une opinion.

## Critères de validation

- [ ] `docker compose -f docker-compose.local.yml ps` montre les 5 services démarrés et `curl -s http://localhost:8081/api/departments` répond.
- [ ] `docker run --rm --entrypoint id campus-backend:1.0.0 -u` → `0`.
- [ ] `~/campus-app/securite/RISQUES.md` contient au moins 8 risques, chacun avec une preuve, un impact et une référence CIS.
- [ ] La section « Les 3 risques à traiter en priorité » est remplie et justifiée.
- [ ] La section « Risques qui relèvent de Kubernetes » contient au moins un risque.
