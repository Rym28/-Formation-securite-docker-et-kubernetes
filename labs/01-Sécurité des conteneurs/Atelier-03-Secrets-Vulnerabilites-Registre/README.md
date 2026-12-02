# Atelier 03 — Secrets, vulnérabilités et registre privé

**Objectifs pédagogiques**

- extraire un secret d'une image, puis l'injecter à l'exécution plutôt que dans l'image ;
- mesurer et corriger les vulnérabilités d'une image avec Trivy, avec un seuil bloquant et des exceptions datées ;
- publier une image dans un registre privé et la référencer par son digest.

**Point de départ :** l'image `1.1.0` et la pile sont durcies (atelier 02). Il reste trois portes : deux mots de passe « PROVISOIRE » en clair dans le compose, des CVE jamais mesurées, et aucune publication maîtrisée.

> **🖥️ Où taper les commandes ?**
> Sur **ton poste** : **PowerShell** sous Windows, **Terminal** sous macOS ou Linux, Docker Desktop démarré. Quand une commande diffère, elle est donnée en deux variantes. Sinon, le bloc est le même partout.

---

## Étape 0 — Préparer l'environnement

▶️ **À faire :** prépare ton poste et ta copie de l'application, en cinq temps :

1. Démarre **Docker Desktop**.
2. Dans un terminal, place-toi à la racine de ton clone du dépôt de formation (`formation`).
3. Lance les deux scripts du starter (deux builds Maven : une dizaine de minutes) :

**Windows (PowerShell)**

```powershell
# Aller dans le dossier de l'atelier (depuis la racine du dépôt de formation)
cd "labs\01-Sécurité des conteneurs\Atelier-03-Secrets-Vulnerabilites-Registre"
# Vérifier les outils et installer Trivy 0.76.2
.\scripts\starter\01-installer-prerequis.ps1
# Recréer le point de départ de l'atelier dans ~/campus-app
.\scripts\starter\02-preparer-environnement.ps1
```

**Linux / macOS (Bash)**

```bash
# Aller dans le dossier de l'atelier (depuis la racine du dépôt de formation)
cd "labs/01-Sécurité des conteneurs/Atelier-03-Secrets-Vulnerabilites-Registre"
# Vérifier les outils et installer Trivy 0.76.2
bash scripts/starter/01-installer-prerequis.sh
# Rendre les outils installés visibles dans ce terminal
export PATH="$HOME/.formation-securite/bin:$PATH"
# Recréer le point de départ de l'atelier dans ~/campus-app
bash scripts/starter/02-preparer-environnement.sh
```

**Résultat attendu :** `Version: 0.76.2`, 3 services démarrés, et la ligne `==> Environnement prêt pour l'atelier 03`.

4. Place-toi dans ta copie de l'application, puis ouvre-la dans **VS Code** :

```bash
# Aller dans ta copie de l'application (toutes les commandes suivantes partent d'ici)
cd ~/campus-app
```

5. Enregistre ton compte GitHub, en minuscules (GHCR l'exige). Il sert à l'exercice 3 et doit être redéfini dans chaque nouveau terminal :

**Windows (PowerShell)**

```powershell
# Ton compte GitHub, converti en minuscules
$GH_USER = "<ton-compte-github>".ToLower()
```

**Linux / macOS (Bash)**

```bash
# Ton compte GitHub, converti en minuscules
GH_USER=$(echo "<ton-compte-github>" | tr 'A-Z' 'a-z')
```

> **💡 Version de Trivy.** Ne prends jamais « la dernière » sans contrôle : en 2025-2026, plusieurs binaires de la chaîne CI/CD ont été compromis en réécrivant des tags de version. Tu le démontreras à l'exercice 3.

<details>
<summary><strong>💡 Indice : <code>trivy</code> n'est pas reconnu</strong></summary>

Le starter l'a installé dans `~/.formation-securite/bin` et ajouté au PATH, mais un terminal déjà ouvert ne le voit pas : ferme-le et rouvre-le.

</details>

<details>
<summary><strong>Repartir de zéro</strong></summary>

Supprime l'image de démonstration et déconnecte-toi de GHCR, puis relance `02-preparer-environnement` (il sauvegarde `~/campus-app`) :

```bash
# Supprimer l'image de démonstration
docker rmi campus-backend:fuite
# Effacer tes identifiants GHCR
docker logout ghcr.io
```

</details>

---

## Exercice 1 — Sortir les secrets de l'image

### Étape 1 — Inspecter le Dockerfile de la fuite

▶️ **À faire :** ouvre `securite/demo-secret/Dockerfile.fuite` dans VS Code. Il est **volontairement non sécurisé**.

> **🔮 Ton pari** — la dernière instruction supprime le fichier. Le jeton a-t-il disparu de l'image ?

### Étape 2 — Extraire les secrets de l'image

▶️ **À faire :** construis l'image avec un **faux** jeton GitHub :

```bash
# Construire l'image de démonstration avec un faux jeton passé en argument de build
docker build -t campus-backend:fuite -f securite/demo-secret/Dockerfile.fuite --build-arg GHCR_TOKEN=ghp_FAUXFAUXFAUXFAUXFAUXFAUXFAUXFAUXFAUX securite/demo-secret
```

▶️ **À faire :** observe les avertissements de BuildKit (`SecretsUsedInArgOrEnv`), puis récupère les secrets par les métadonnées et par l'historique :

**Windows (PowerShell)**

```powershell
# 1. Les métadonnées : le mot de passe apparaît dans les variables d'environnement
docker inspect campus-backend:fuite --format '{{json .Config.Env}}' | jq
# 2. L'historique : la valeur de l'ARG apparaît dans la commande RUN
docker history --no-trunc campus-backend:fuite --format '{{.CreatedBy}}' | Select-String ghp_
```

**Linux / macOS (Bash)**

```bash
# 1. Les métadonnées : le mot de passe apparaît dans les variables d'environnement
docker inspect campus-backend:fuite --format '{{json .Config.Env}}' | jq
# 2. L'historique : la valeur de l'ARG apparaît dans la commande RUN
docker history --no-trunc campus-backend:fuite --format '{{.CreatedBy}}' | grep ghp_
```

▶️ **À faire :** pour le troisième chemin, les couches, ouvre `securite/demo-secret/extraire-couches.sh` et lis-le.

▶️ **À faire :** sauvegarde l'image dans une archive, puis lance le script dans un conteneur Alpine :

```bash
# Sauvegarder l'image (toutes ses couches) dans une archive
docker save campus-backend:fuite -o securite/demo-secret/fuite.tar
# Chercher le fichier « supprimé » dans chaque couche de l'archive
docker run --rm -v "${PWD}/securite/demo-secret:/d" alpine:3.20 sh /d/extraire-couches.sh
```

**Résultat attendu :** `token=ghp_FAUX…`, trouvé dans une couche.

▶️ **À faire :** laisse enfin un scanner le trouver à ta place :

```bash
# Rechercher les secrets dans les couches et la configuration de l'image
trivy image --scanners secret --image-config-scanners secret campus-backend:fuite
```

> **⭐ 🕵️ Enquête** — et ton pari ? Le `rm` de la dernière couche a-t-il protégé le jeton ?
>
> **⭐ 🎭 Dans la peau de l'attaquant** — lequel des trois chemins un scanner peut-il manquer ? Pourquoi faut-il quand même empêcher le secret d'entrer dans le build ?

<details>
<summary><strong>💡 Indice : une couche peut-elle être modifiée ?</strong></summary>

Chaque instruction produit une couche, et `docker save` livre **toutes** les couches. Dans quelle couche le fichier a-t-il été écrit ? Qu'a changé la couche du `rm` ?

</details>

### Étape 3 — Inspecter le secret d'exécution

Le starter a créé un secret **hors de l'image et hors de Git**.

▶️ **À faire :** ouvre dans VS Code `secrets/db_password` et `.gitignore`.

### Étape 4 — Injecter le secret à l'exécution

▶️ **À faire :** ouvre `docker-compose.securise.yml`, repère les deux lignes `PROVISOIRE`, puis remplace-les dans VS Code par une lecture du secret :

1. Service `postgres` : remplace la ligne `POSTGRES_PASSWORD: campus  # PROVISOIRE…` par :

```yaml
      POSTGRES_PASSWORD_FILE: /run/secrets/db_password
```

2. Service `campus-backend` : remplace la ligne `SPRING_DATASOURCE_PASSWORD: campus  # PROVISOIRE…` par :

```yaml
      SPRING_CONFIG_IMPORT: "configtree:/run/secrets/"
```

3. Ajoute les blocs `secrets`, au même niveau que `environment:` pour les services, et en colonne 0 à la fin du fichier :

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

Enregistre. PostgreSQL lit son mot de passe dans le fichier monté. Spring Boot lit `/run/secrets` comme une configuration, où le nom du fichier donne la propriété.

▶️ **À faire :** valide le compose, puis recrée la pile et le volume PostgreSQL :

```bash
# Valider la syntaxe du compose (aucune sortie = valide)
docker compose -f docker-compose.securise.yml config -q
# Arrêter la pile et supprimer le volume de la base (initialisé avec l'ancien mot de passe)
docker compose -f docker-compose.securise.yml down -v
# Redémarrer et attendre que les services soient en bonne santé
docker compose -f docker-compose.securise.yml up -d --wait
```

▶️ **À faire :** vérifie que l'API répond, et qu'aucun mot de passe n'est visible :

**Windows (PowerShell)**

```powershell
# L'API répond toujours
curl.exe -s http://127.0.0.1:8081/api/departments | jq 'length'
# Plus aucun mot de passe dans les variables du backend
docker inspect campus-sec-campus-backend-1 --format '{{json .Config.Env}}' | jq
# Plus aucun mot de passe en clair dans le compose (aucune ligne attendue)
Select-String -Path docker-compose.securise.yml -Pattern 'PASSWORD: '
```

**Linux / macOS (Bash)**

```bash
# L'API répond toujours
curl -s http://127.0.0.1:8081/api/departments | jq 'length'
# Plus aucun mot de passe dans les variables du backend
docker inspect campus-sec-campus-backend-1 --format '{{json .Config.Env}}' | jq
# Plus aucun mot de passe en clair dans le compose (aucune ligne attendue)
grep -n 'PASSWORD: ' docker-compose.securise.yml
```

> **💡 Et si le build a besoin d'un secret** (dépôt Maven privé) ? Utilise un secret BuildKit, monté le temps d'une instruction et jamais écrit dans une couche : `RUN --mount=type=secret,id=maven_settings,target=/root/.m2/settings.xml mvn -B package`.

> **⚠️ Limite :** l'application lit toujours le secret dans le conteneur, c'est son but ; mais il n'est plus dans l'image, ni dans `docker inspect`, ni dans Git. En production, il viendrait d'un coffre ou d'un Secret Kubernetes (Module 3).

> **⭐ 🎭 Dans la peau de l'attaquant** — tu accèdes au poste : le mot de passe y est-il encore lisible quelque part ? Où, et par qui ?

<details>
<summary><strong>💡 Indice : <code>config -q</code> affiche une erreur</strong></summary>

Le YAML est sensible à l'indentation : les `secrets:` de service s'alignent sur `environment:` (4 espaces), le `secrets:` final est en colonne 0, comme `networks:`.

</details>

<details>
<summary>💬 Pour aller plus loin : 5 questions d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)* — par quels trois moyens ce Dockerfile fait-il entrer un secret dans l'image ?

> **🕵️ Enquête** *(étape 2)* — que fait ce script ? Pourquoi s'exécute-t-il dans un conteneur Alpine plutôt que sur ton poste ?

> **🕵️ Enquête** *(étape 3)* — que contient `secrets/db_password` ? Quelle ligne de `.gitignore` l'empêche d'être poussé sur GitHub ?

> **💥 Et si… ce dossier était sur un serveur Linux ?** *(étape 3)* Quels droits faudrait-il au dossier `secrets/` ?

> **💥 Et si… tu sautais le `down -v` ?** *(étape 4)* Pourquoi faut-il `down -v` (et perdre les données) pour que PostgreSQL prenne le nouveau mot de passe ?

</details>

---

## Exercice 2 — Analyser les vulnérabilités avec Trivy

### Étape 1 — Comparer les vulnérabilités de 1.0.0 et 1.1.0

▶️ **À faire :** ouvre `securite/resume-cve.jq` : ce filtre résume un rapport Trivy.

▶️ **À faire :** scanne les deux versions dans des rapports JSON, puis résume-les (le premier scan télécharge la base de vulnérabilités) :

```bash
# Scanner l'image d'origine et enregistrer le rapport
trivy image --quiet --format json -o securite/scan-1.0.0.json campus-backend:1.0.0
# Scanner l'image durcie et enregistrer le rapport
trivy image --quiet --format json -o securite/scan-1.1.0.json campus-backend:1.1.0
# Résumer : nombre de CVE par classe et par sévérité, pour chaque version
jq -r -f securite/resume-cve.jq securite/scan-1.0.0.json
# Même résumé pour l'image durcie
jq -r -f securite/resume-cve.jq securite/scan-1.1.0.json
```

| Sévérité (CVSS) | Lecture pratique |
| :--- | :--- |
| CRITICAL (9.0-10) | Exploitable à distance, souvent sans authentification |
| HIGH (7.0-8.9) | Exploitable sous conditions, impact fort |
| MEDIUM / LOW | À suivre, rarement bloquant |

> **⭐ 🕵️ Enquête** — d'après les deux résumés, d'où viennent les CVE qui restent dans la 1.1.0 ?

<details>
<summary><strong>💡 Indice : <code>os-pkgs</code> ou <code>lang-pkgs</code> ?</strong></summary>

`os-pkgs` : les paquets du système de l'image de base. `lang-pkgs` : les bibliothèques de l'application (dans `app.jar`). Lequel le changement d'image de base pouvait-il réduire ?

</details>

<details>
<summary><strong>💡 Indice : Trivy échoue au téléchargement de sa base</strong></summary>

En cas de `TOOMANYREQUESTS`, ajoute `--db-repository public.ecr.aws/aquasecurity/trivy-db:2` à la commande.

</details>

### Étape 2 — Corriger les dépendances du backend

▶️ **À faire :** liste les bibliothèques vulnérables CRITICAL et HIGH qui ont un correctif :

```bash
# Scanner la 1.1.0 en ne gardant que CRITICAL et HIGH avec correctif
trivy image --quiet --format json --severity CRITICAL,HIGH --ignore-unfixed -o securite/scan-corrigeables.json campus-backend:1.1.0
# Lister bibliothèque, version installée -> corrigée, et CVE
jq -r -f securite/cve-corrigeables.jq securite/scan-corrigeables.json
```

Tu retrouves notamment le pilote `org.postgresql:postgresql` 42.6.0 (CVE-2024-1597, injection SQL, CRITICAL).

▶️ **À faire :** ouvre `backend/pom.xml` dans VS Code et repère les balises `<version>` des dépendances.

> **⭐ 🕵️ Enquête** — quelles dépendances ont une version **forcée** à la main ? Pourquoi est-ce dangereux, alors que le parent Spring Boot gère des versions corrigées ?

▶️ **À faire :** corrige le `pom.xml` dans VS Code :

1. Supprime la ligne `<version>` des dépendances `micrometer-registry-prometheus` et `postgresql` : le parent Spring Boot gère leurs versions.
2. Dans `<parent>`, passe `spring-boot-starter-parent` de `3.2.4` à `3.5.16`, la dernière version libre de la branche 3.5.
3. Juste après la balise `<properties>`, ajoute ces trois surcharges :

```xml
    <tomcat.version>10.1.62</tomcat.version>
    <jackson-bom.version>2.21.9</jackson-bom.version>
    <postgresql.version>42.7.15</postgresql.version>
```

> **💡 Pourquoi surcharger ?** Spring Boot 3.5 n'intègre plus les correctifs après la 3.5.16. Ces propriétés remplacent une version gérée par le parent, sans la forcer dépendance par dépendance. C'est une mesure transitoire : la vraie correction est la migration vers Spring Boot 4.

▶️ **À faire :** note l'ID actuel de l'image, reconstruis la 1.1.0 (quelques minutes), puis rescanne :

> **🔮 Ton pari** — `pom.xml` corrigé : combien de CVE CRITICAL le rescan trouvera-t-il encore ?

```bash
# Noter l'ID actuel de campus-backend:1.1.0
docker images campus-backend
# Reconstruire la 1.1.0 avec le pom.xml corrigé
docker build -t campus-backend:1.1.0 backend
# Comparer : même tag 1.1.0, nouvel ID
docker images campus-backend
# Rescanner : CRITICAL et HIGH avec correctif
trivy image --quiet --severity CRITICAL,HIGH --ignore-unfixed campus-backend:1.1.0
```

**Résultat attendu (constaté le 29/11/2026) :** plus rien sur Tomcat, Jackson ni le pilote PostgreSQL. Il reste deux CRITICAL sur `org.springframework:spring-webmvc` 6.2.19 (`CVE-2026-47884`, `CVE-2026-47890`), corrigées seulement dans Spring Boot 4. Tu les traiteras à l'étape 3. La liste peut évoluer : de nouvelles CVE sortent chaque jour.

> **💡 Note :** tu viens de **réécrire le tag `1.1.0`** : même nom, contenu différent. Garde-le en tête pour l'exercice 3.

<details>
<summary><strong>💡 Indice : le build Maven échoue</strong></summary>

Vérifie le parent (`3.5.16`), la disparition de `42.6.0` et l'indentation des trois propriétés. `Could not transfer artifact` : problème réseau passager, relance le build.

</details>

### Étape 3 — Fixer un seuil bloquant et gérer les exceptions

▶️ **À faire :** transforme le scan en porte de sécurité : `--exit-code 1` renvoie un code d'échec dès qu'une CVE CRITICAL corrigeable est trouvée.

**Windows (PowerShell)**

```powershell
# Porte de sécurité sur l'image d'origine, puis affichage du code de retour
trivy image --quiet --severity CRITICAL --ignore-unfixed --exit-code 1 campus-backend:1.0.0; "1.0.0 -> code $LASTEXITCODE"
# Porte de sécurité sur l'image durcie
trivy image --quiet --severity CRITICAL --ignore-unfixed --exit-code 1 campus-backend:1.1.0; "1.1.0 -> code $LASTEXITCODE"
```

**Linux / macOS (Bash)**

```bash
# Porte de sécurité sur l'image d'origine, puis affichage du code de retour
trivy image --quiet --severity CRITICAL --ignore-unfixed --exit-code 1 campus-backend:1.0.0; echo "1.0.0 -> code $?"
# Porte de sécurité sur l'image durcie
trivy image --quiet --severity CRITICAL --ignore-unfixed --exit-code 1 campus-backend:1.1.0; echo "1.1.0 -> code $?"
```

Dans un pipeline, un code `1` fait échouer l'étape : l'image n'est pas publiée. `--ignore-unfixed` ne bloque pas sur une CVE sans correctif, qui reste visible dans le rapport complet.

▶️ **À faire :** analyse aussi les **Dockerfiles** eux-mêmes (mauvaises configurations) :

```bash
# Dockerfiles d'origine (backend et frontend)
trivy config --quiet securite/origine
# Dockerfile backend durci
trivy config --quiet backend
# Dockerfile frontend avec USER explicite
trivy config --quiet frontend
```

La 1.1.0 reste bloquée par les deux CVE de Spring MVC.

▶️ **À faire :** documente une exception datée pour ces deux CVE, **sans baisser le seuil** :

1. Dans VS Code, crée le fichier `.trivyignore` à la racine de `campus-app` :

```text
# Exceptions acceptées — format : <ID> exp:<AAAA-MM-JJ>
# Chaque ligne DOIT être précédée de : composant, justification, mesure compensatoire, approbateur.

# Composant : org.springframework:spring-webmvc 6.2.19 (Spring Boot 3.5.16, dernière version libre de la branche)
# Justification : correctif publié uniquement en Spring Framework 7.0.9 (Spring Boot 4) ; migration planifiée
# Mesure compensatoire : backend non exposé directement (accès par le frontend seulement), rescan quotidien
# Approbateur : responsable sécurité — Revue : à l'expiration
CVE-2026-47884 exp:2027-01-31
CVE-2026-47890 exp:2027-01-31
```

2. Rejoue la porte sur la 1.1.0 (la commande ci-dessus). **Résultat attendu :** `1.1.0 -> code 0`.

Si d'autres CVE CRITICAL apparaissent le jour de la formation, applique la même démarche : un correctif s'il existe, sinon une exception justifiée et datée.

> **⚠️** Une exception sans date devient une faille permanente. Quand la date `exp:` est dépassée, Trivy ignore la ligne et la CVE redevient bloquante.

> **⭐ 💥 Et si… l'équipe, pressée, baissait plutôt le seuil ?** Pourquoi est-ce plus dangereux qu'une exception datée sur une CVE précise ?

<details>
<summary>💬 Pour aller plus loin : 3 questions d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)* — que compte ce filtre, et par quoi regroupe-t-il les résultats ?

> **💥 Et si… tu avais écrit la version corrigée en dur ?** *(étape 2)* Pourquoi supprimer la ligne `<version>` est-il mieux ?

> **🕵️ Enquête** *(étape 3)* — quelle règle (`DS-xxxx`) échoue sur le Dockerfile backend d'origine, et pas sur le durci ?

</details>

---

## Exercice 3 — Publier dans un registre privé et raisonner en digest

### Étape 1 — Créer un jeton à portée minimale et s'authentifier

▶️ **À faire :** crée un jeton sur GitHub : **Settings → Developer settings → Personal access tokens → Tokens (classic) → Generate new token (classic)**.
- Nom : `ghcr-atelier03` ; expiration : **7 jours** ;
- coche **uniquement `write:packages`** (qui inclut `read:packages`).

▶️ **À faire :** copie le jeton, puis connecte-toi. Docker demande le mot de passe sans l'afficher : colle le jeton.

```bash
# Se connecter à GHCR avec ton compte ; colle le jeton quand le mot de passe est demandé
docker login ghcr.io -u $GH_USER
```

▶️ **À faire :** ouvre maintenant `~/.docker/config.json` dans VS Code (`C:\Users\<toi>\.docker\config.json` sous Windows) et repère s'il contient une ligne `credsStore`.

<details>
<summary><strong>💡 Indice : <code>credsStore</code></strong></summary>

Docker Desktop confie le jeton au coffre du système (Gestionnaire d'identification Windows, trousseau macOS) : `credsStore` vaut `desktop`. Sans ce réglage, notamment sur un serveur Linux, le jeton est seulement **encodé en base64**, pas chiffré, dans `auths`. D'où l'intérêt d'un jeton court, à portée minimale, et d'un `docker logout` dès la fin.

</details>

### Étape 2 — Pousser l'image et relever son digest

▶️ **À faire :** donne à l'image son nom sur GHCR, puis pousse-la :

```bash
# Nommer l'image pour le registre ghcr.io/<compte>/
docker tag campus-backend:1.1.0 ghcr.io/$GH_USER/campus-backend:1.1.0
# Publier l'image
docker push ghcr.io/$GH_USER/campus-backend:1.1.0
```

▶️ **À faire :** relève son digest et garde-le dans un fichier :

**Windows (PowerShell)**

```powershell
# Lire le digest attribué par le registre
$REF_DIGEST = docker inspect --format '{{index .RepoDigests 0}}' ghcr.io/$GH_USER/campus-backend:1.1.0
# Afficher la référence et l'enregistrer
$REF_DIGEST
# Enregistrer la référence dans un fichier (encodage ASCII, sans BOM)
$REF_DIGEST | Out-File -Encoding ascii securite/digest-backend-1.1.0.txt
```

**Linux / macOS (Bash)**

```bash
# Lire le digest attribué par le registre
REF_DIGEST=$(docker inspect --format '{{index .RepoDigests 0}}' ghcr.io/$GH_USER/campus-backend:1.1.0)
# Afficher la référence et l'enregistrer
echo "$REF_DIGEST" | tee securite/digest-backend-1.1.0.txt
```

**Résultat attendu :** `ghcr.io/<compte>/campus-backend@sha256:…`.

▶️ **À faire :** vérifie l'**autorisation** : un package poussé en ligne de commande est **privé**. Déconnecté, tu ne peux plus le tirer :

```bash
# Se déconnecter du registre
docker logout ghcr.io
# Supprimer la copie locale
docker rmi ghcr.io/$GH_USER/campus-backend:1.1.0
# Tenter de tirer l'image sans être connecté (refus attendu)
docker pull ghcr.io/$GH_USER/campus-backend:1.1.0
```

▶️ **À faire :** ouvre sur GitHub **Packages → campus-backend → Package settings** : repère la visibilité (*Private*), **Manage access** et **Manage Actions access** (utile à l'atelier 04).

> **⭐ 🪤 Question piège** — le pull refusé prouve-t-il un contrôle d'**authentification** ou d'**autorisation** ? Que faudrait-il tester pour vérifier l'autre ?

<details>
<summary><strong>💡 Indice : <code>denied: permission_denied</code> au push</strong></summary>

`GH_USER` doit être ton compte **en minuscules**, et le jeton doit avoir le scope `write:packages`.

</details>

### Étape 3 — Démontrer qu'un tag ne garantit rien

▶️ **À faire :** joue l'attaquant qui a volé un jeton `write:packages` : republie l'image vulnérable et root **sous le tag `1.1.0`**.

```bash
# Se reconnecter avec le jeton « volé »
docker login ghcr.io -u $GH_USER
# Nommer l'image d'origine (root, vulnérable) comme si c'était la 1.1.0
docker tag campus-backend:1.0.0 ghcr.io/$GH_USER/campus-backend:1.1.0
# Publier par-dessus le tag 1.1.0
docker push ghcr.io/$GH_USER/campus-backend:1.1.0
# Supprimer la copie locale pour forcer un nouveau téléchargement
docker rmi ghcr.io/$GH_USER/campus-backend:1.1.0
```

▶️ **À faire :** tire maintenant la « même » image, par son tag puis par le digest relevé à l'étape 2 :

```bash
# Par le tag : quel utilisateur ?
docker run --rm --pull always --entrypoint id ghcr.io/$GH_USER/campus-backend:1.1.0 -u
# Par le digest : quel utilisateur ?
docker run --rm --pull always --entrypoint id $REF_DIGEST -u
```

> **⭐ 💥 Et si… la production redémarrait ce soir ?**
> 1. Que tire un déploiement qui référence `campus-backend:1.1.0` ?
> 2. Quelle règle en découle pour les images que tu déploies, et pour les actions GitHub de ton pipeline (atelier 04) ?

<details>
<summary><strong>💡 Indice : <code>$REF_DIGEST</code> est vide</strong></summary>

Tu as changé de terminal : relis-le dans le fichier, avec `$REF_DIGEST = Get-Content securite/digest-backend-1.1.0.txt` (PowerShell) ou `REF_DIGEST=$(cat securite/digest-backend-1.1.0.txt)` (Bash).

</details>

▶️ **À faire :** restaure le tag, puis déconnecte-toi :

```bash
# Renommer la vraie 1.1.0 pour le registre
docker tag campus-backend:1.1.0 ghcr.io/$GH_USER/campus-backend:1.1.0
# Republier la vraie 1.1.0
docker push ghcr.io/$GH_USER/campus-backend:1.1.0
# Effacer tes identifiants GHCR
docker logout ghcr.io
```

> **💡 Et l'analyse côté registre ?** GHCR n'analyse pas les images (contrairement à Amazon ECR, Docker Hub avec Scout, ou Harbor). L'analyse doit donc vivre **dans le pipeline** et être **rejouée** sur les images publiées : une image saine aujourd'hui sera vulnérable demain.

<details>
<summary>💬 Pour aller plus loin : 2 questions d'approfondissement</summary>

> **🎭 Dans la peau de l'attaquant** *(étape 1)* — pourquoi coller le jeton à l'invite plutôt que l'écrire dans la commande (`docker login -p <jeton>`) ? Pense aux traces qu'elle laisserait.

> **🕵️ Enquête** *(étape 1)* — ton `config.json` contient-il une ligne `credsStore` ? Où est donc rangé ton jeton ?

</details>

---

## Points clés

- Un secret qui a touché une couche est compromis : on l'injecte à l'exécution, et on révoque celui qui a fui.
- Les CVE d'une image durcie viennent souvent des dépendances : on corrige le `pom.xml`, pas le seuil.
- Un scan protège s'il **bloque** (`--exit-code 1`) ; une exception est justifiée et datée.
- Un tag est mutable, un digest ne l'est pas : on publie et on déploie par digest.

## Critères de validation

- [ ] `trivy image --scanners secret --image-config-scanners secret campus-backend:fuite` signale le secret de démonstration.
- [ ] `docker inspect` du backend ne montre aucun mot de passe, le compose n'en contient plus, et `.gitignore` contient `secrets/`.
- [ ] L'API répond sur `http://127.0.0.1:8081/api/departments` après le passage aux secrets.
- [ ] La porte `trivy image --severity CRITICAL --ignore-unfixed --exit-code 1 campus-backend:1.1.0` renvoie `0`, avec des exceptions datées dans `.trivyignore`.
- [ ] `trivy config backend` ne signale rien de HIGH/CRITICAL, alors que le Dockerfile d'origine échoue sur `DS-0002`.
- [ ] Le pull anonyme est refusé, et `securite/digest-backend-1.1.0.txt` contient une référence `@sha256:`.
- [ ] Après la réécriture du tag, `id -u` renvoie `0` par tag et `10001` par digest.

## Et après ?

L'[atelier 04](../Atelier-04-Scans-Images-CI-CD/README.md) met campus-app dans un dépôt GitHub privé, avec un pipeline build → scan bloquant → publication par digest. Son starter recrée l'état de fin de cet atelier et reprend ton `RISQUES.md`.

▶️ **À faire :** **révoque** dès maintenant le jeton `ghcr-atelier03`, qui ne sert plus (**Settings → Developer settings → Personal access tokens**).

<details>
<summary><strong>Nettoyage complet (si tu t'arrêtes ici)</strong></summary>

```bash
# Aller dans ta copie de l'application
cd ~/campus-app
# Arrêter la pile durcie et supprimer ses volumes
docker compose -f docker-compose.securise.yml down -v
# Supprimer l'image de démonstration et l'image nommée pour GHCR
docker rmi campus-backend:fuite ghcr.io/$GH_USER/campus-backend:1.1.0
# Supprimer les images inutilisées
docker image prune -f
# Effacer tes identifiants GHCR
docker logout ghcr.io
```

Sur GitHub, révoque le jeton `ghcr-atelier03` et supprime le package `campus-backend` si tu n'en as plus besoin.

</details>
