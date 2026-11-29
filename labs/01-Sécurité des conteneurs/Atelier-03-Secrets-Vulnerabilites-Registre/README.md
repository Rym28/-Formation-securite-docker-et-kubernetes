# Atelier 03 — Secrets, vulnérabilités et registre privé

> **Module Dawan : 2 — Sécuriser les images, registres et exécutions Docker** · **Objectifs visés : 2 et 3** · **Jour 1** · **Durée : ≈ 75 min**

## Objectifs pédagogiques

- Tu sauras **extraire** un secret d'une image par ses métadonnées, son historique et ses couches, puis le **détecter** avec un scanner.
- Tu sauras **injecter** un secret à l'exécution au lieu de l'embarquer dans l'image ou dans le compose.
- Tu sauras **mesurer** les vulnérabilités d'une image avec Trivy, **localiser** leur origine (système ou dépendances) et les **corriger**.
- Tu sauras **fixer** un seuil bloquant et **encadrer** les exceptions avec une date d'expiration.
- Tu sauras **publier** une image dans un registre privé avec un jeton à portée minimale et la **référencer** par son digest.

**La règle : aucun secret ne touche une couche d'image, aucune image n'est publiée sans être scannée sous un seuil défini, et toute image publiée est référencée par son digest.**

---

## Contexte métier

À l'atelier 02, tu as durci l'image backend (`campus-backend:1.1.0` : JRE Alpine épinglé par digest, UID 10001, JAR en lecture seule) et l'exécution de la pile (`docker-compose.securise.yml` : capabilities retirées, système de fichiers en lecture seule, réseau `back` interne, un seul port en boucle locale). Il reste trois portes ouvertes : le mot de passe de la base est **en clair** dans le compose (les deux lignes « PROVISOIRE ») ; personne n'a **mesuré** les CVE de l'image ni fixé ce qui est acceptable ; et l'image n'existe que sur l'EC2, sans **registre** ni identité immuable. Un développeur pressé qui glisse un jeton dans un `ARG`, une bibliothèque vulnérable dans le `pom.xml` ou un attaquant qui retague une image suffiraient à défaire le travail de l'atelier 02.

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

**Au départ de cet atelier** (état préparé par `scripts/starter/`) : les images `1.1.0` durcies (non-root, épinglées par digest) et la pile durcie tournent. Il reste des mots de passe « PROVISOIRE » en clair dans le compose, des dépendances vulnérables, et aucune publication maîtrisée. Tu sors ici les **secrets** de l'image, tu analyses les **vulnérabilités** et tu publies dans un **registre privé**.

---

## Étape 0 — Préparer l'environnement (≈ 5 min)

**Objectif :** repartir de l'état de fin de l'atelier 02 (images et pile durcies), que tu aies fait cet atelier ou non, et disposer de Trivy.

Le dossier `scripts/starter/` de l'atelier recrée ce point de départ :

| Fichier | Contenu |
| :--- | :--- |
| `01-installer-prerequis.sh` | Vérifie les outils de base de `bootstrap` (Docker, Docker Compose, `git`, `jq`, `curl`, `ss`) et l'accès au démon Docker ; installe `openssl` s'il manque et **Trivy 0.76.2**, en version épinglée et après vérification de l'empreinte SHA-256 de l'archive. Un outil déjà présent dans la bonne version est sauté. |
| `02-preparer-environnement.sh` | Arrête les piles campus-app, supprime les artefacts de démonstration de cet atelier, **sauvegarde** ton ancien `~/campus-app` dans `~/campus-app.sauvegarde-<date>`, recrée une copie fraîche de campus-app, range les Dockerfiles d'origine dans `securite/origine/`, construit `campus-backend:1.0.0` et `campus-frontend:1.0.0`, applique les fichiers durcis de l'atelier 02, calcule sur ta machine les digests des images de base, construit `campus-backend:1.1.0` et `campus-frontend:1.1.0`, puis démarre la pile durcie. |
| `fichiers/backend/Dockerfile`, `fichiers/frontend/Dockerfile` | Dockerfiles durcis de l'atelier 02, avec des marqueurs `<DIGEST_…>` remplacés par le script. |
| `fichiers/backend/.dockerignore` | Exclusions du contexte de build backend. |
| `fichiers/docker-compose.securise.yml` | Pile durcie de l'atelier 02, **avec ses deux mots de passe « PROVISOIRE »** que tu vas remplacer à l'exercice 1. |
| `fichiers/securite/RISQUES.md` | Gabarit du livrable de l'atelier 01 (remplacé par ton propre `RISQUES.md` s'il existe dans la sauvegarde). |

Place-toi dans le dossier de l'atelier, puis lance les deux scripts. Compte une dizaine de minutes (deux builds Maven) :

```bash
cd ~/formation/labs/"01-Sécurité des conteneurs"/Atelier-03-Secrets-Vulnerabilites-Registre
bash scripts/starter/01-installer-prerequis.sh
bash scripts/starter/02-preparer-environnement.sh
cd ~/campus-app
```

Résultat attendu : `Version: 0.76.2` pour Trivy, les 3 services de la pile durcie démarrés (`postgres` et `campus-backend` en `healthy`), les 4 images `campus-backend:1.0.0`, `campus-backend:1.1.0`, `campus-frontend:1.0.0`, `campus-frontend:1.1.0`, et la dernière ligne `==> Environnement prêt pour l'atelier 03`.

Définis enfin ton compte GitHub, utilisé à l'exercice 3 (à refaire dans chaque nouveau terminal) :

```bash
export GH_USER=$(echo "<ton-compte-github>" | tr 'A-Z' 'a-z')   # GHCR exige des minuscules
echo "$GH_USER"
```

> **💡 Version de Trivy :** utilise la version validée par la formatrice si elle diffère (variable `TRIVY_VERSION` en tête de `01-installer-prerequis.sh`). Ne prends jamais « la dernière » sans contrôle : en 2025-2026, plusieurs actions et binaires de la chaîne CI/CD ont été compromis en réécrivant des tags de version (tu le démontreras à l'exercice 3).

<details>
<summary><strong>💡 Indice : le dossier <code>~/formation</code> n'existe pas</strong></summary>

Le dépôt de formation est cloné dans `~/formation` par le script d'installation de `bootstrap` (atelier 00). Si ton clone est ailleurs, remplace `~/formation` par son chemin : les scripts se repèrent par rapport à leur propre dossier et trouvent `campus-app/` à la racine du dépôt.

</details>

**Pendant les builds**, lis l'exercice 1 et ouvre `~/formation/labs/"01-Sécurité des conteneurs"/Atelier-03-Secrets-Vulnerabilites-Registre/scripts/starter/fichiers/docker-compose.securise.yml` : repère les deux lignes « PROVISOIRE » et demande-toi qui peut les lire aujourd'hui.

<details>
<summary><strong>Repartir de zéro</strong></summary>

Supprime ce que cet atelier crée (image de démonstration, fichiers temporaires, identifiants GHCR), puis relance le script de préparation : il arrête les piles, met `~/campus-app` de côté dans `~/campus-app.sauvegarde-<date>` et recrée le point de départ.

```bash
docker rmi campus-backend:fuite 2>/dev/null || true
rm -rf /tmp/fuite /tmp/df-orig /tmp/id-avant
docker logout ghcr.io 2>/dev/null || true
cd ~/formation/labs/"01-Sécurité des conteneurs"/Atelier-03-Secrets-Vulnerabilites-Registre
bash scripts/starter/02-preparer-environnement.sh
```

</details>

---

## Exercice 1 — Sortir les secrets de l'image (≈ 20 min)

> **Ce que tu vas comprendre :** un secret qui a touché une couche (`ENV`, `ARG`, fichier supprimé ensuite) est lisible par quiconque peut tirer l'image. On l'injecte à l'exécution, et on révoque celui qui a fui.

### Étape 1 — Démontrer la fuite d'un secret par `ENV`, `ARG` et les couches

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

> **❓ À toi de répondre**
> 1. Le `rm` de la dernière couche a-t-il protégé le jeton ?
> 2. Lequel des trois chemins d'extraction un scanner de secrets peut-il manquer, et pourquoi faut-il quand même empêcher le secret d'entrer dans le build ?

<details>
<summary><strong>💡 Indice : une couche peut-elle être modifiée ?</strong></summary>

Chaque instruction du Dockerfile produit une couche, et `docker save` livre **toutes** les couches de l'image. Demande-toi dans quelle couche le fichier a été écrit, et ce que la couche suivante (`rm`) a réellement changé.

</details>

<details>
<summary><strong>💡 Indice : la boucle sur <code>/tmp/fuite/blobs</code> n'affiche rien</strong></summary>

Le format produit par `docker save` dépend de la version de Docker : à partir de Docker 25, c'est une archive au format OCI (`blobs/sha256/…`). Sur une version plus ancienne, les couches sont dans des dossiers `<id>/layer.tar` : vérifie avec `ls /tmp/fuite` et adapte le chemin de la boucle.

</details>

### Étape 2 — Injecter les secrets à l'exécution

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
sed -i 's|      POSTGRES_PASSWORD: campus        # PROVISOIRE — remplacé par un secret (atelier 03)|      POSTGRES_PASSWORD_FILE: /run/secrets/db_password|' docker-compose.securise.yml
# backend : Spring Boot lit /run/secrets comme un arbre de configuration (nom du fichier = nom de la propriété)
sed -i 's|      SPRING_DATASOURCE_PASSWORD: campus   # PROVISOIRE — atelier 03|      SPRING_CONFIG_IMPORT: "configtree:/run/secrets/"|' docker-compose.securise.yml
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

> **❓ À toi de répondre**
> 1. Pourquoi faut-il `down -v` (et donc perdre les données) pour que le nouveau mot de passe soit pris en compte par PostgreSQL ?
> 2. Le mot de passe est-il encore lisible quelque part sur l'hôte ? Où, et par qui ?

<details>
<summary><strong>💡 Indice : <code>docker compose config</code> refuse le fichier après ton édition</strong></summary>

Le YAML est sensible à l'indentation. Les deux blocs `secrets:` de service s'alignent sur `environment:` (4 espaces), le bloc `secrets:` final commence en colonne 0, comme `networks:` et `volumes:`. Vérifie avec `docker compose -f docker-compose.securise.yml config -q && echo "compose valide"`.

</details>

---

## Exercice 2 — Analyser les vulnérabilités avec Trivy (≈ 30 min)

> **Ce que tu vas comprendre :** changer d'image de base fait chuter les CVE du système, mais celles des dépendances applicatives se corrigent dans le `pom.xml`. Un scan ne protège que s'il **bloque** au-delà d'un seuil, et toute exception doit expirer.

### Étape 1 — Comparer les vulnérabilités de 1.0.0 et 1.1.0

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

> **❓ À toi de répondre**
> 1. D'où viennent les CVE qui restent dans la 1.1.0 ?

<details>
<summary><strong>💡 Indice : lire la colonne <code>Class</code></strong></summary>

Trivy classe ses résultats : `os-pkgs` désigne les paquets du système de l'image de base, `lang-pkgs` les bibliothèques applicatives qu'il a trouvées (ici, à l'intérieur de `app.jar`). Lequel des deux le changement d'image de base de l'atelier 02 pouvait-il réduire ?

</details>

<details>
<summary><strong>💡 Indice : Trivy échoue au téléchargement de sa base</strong></summary>

Le premier scan télécharge la base de vulnérabilités (quelques dizaines de Mo). En cas de limitation de débit (`TOOMANYREQUESTS`), ajoute `--db-repository public.ecr.aws/aquasecurity/trivy-db:2` à la commande `trivy image`.

</details>

### Étape 2 — Corriger les dépendances du backend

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
# 2. Monter le parent Spring Boot sur la dernière version corrective de la branche 3.5 (3.5.16)
sed -i '0,/<version>3.2.4<\/version>/s//<version>3.5.16<\/version>/' backend/pom.xml
# 3. Spring Boot 3.5 n'a plus de version gratuite après la 3.5.16 : surcharger les bibliothèques
#    qu'il embarque et dont un correctif est sorti depuis (propriétés prévues par Spring Boot)
sed -i 's#<properties>#<properties>\n    <tomcat.version>10.1.62</tomcat.version>\n    <jackson-bom.version>2.21.9</jackson-bom.version>\n    <postgresql.version>42.7.15</postgresql.version>#' backend/pom.xml
grep -n -A1 'spring-boot-starter-parent' backend/pom.xml
sed -n '/<properties>/,/<\/properties>/p' backend/pom.xml
```

> **💡 Pourquoi surcharger ?** Un parent Spring Boot fixe des versions cohérentes pour des dizaines de bibliothèques. Quand sa branche n'est plus maintenue gratuitement (c'est le cas de la 3.5 après la 3.5.16), les correctifs de Tomcat, Jackson ou du pilote PostgreSQL continuent de sortir, mais le parent ne les intègre plus. Spring Boot prévoit pour cela des propriétés (`tomcat.version`, `jackson-bom.version`, `postgresql.version`…) qui remplacent une version gérée **sans** la forcer dépendance par dépendance. C'est une mesure transitoire : la vraie correction est la migration vers une branche maintenue (Spring Boot 4), à planifier.

Reconstruis la 1.1.0 (le téléchargement des nouvelles dépendances prend quelques minutes) et rescanne :

```bash
docker images -q campus-backend:1.1.0 > /tmp/id-avant
docker build -t campus-backend:1.1.0 backend
echo "ID avant : $(cat /tmp/id-avant)  —  ID après : $(docker images -q campus-backend:1.1.0)"
trivy image --quiet --severity CRITICAL,HIGH --ignore-unfixed campus-backend:1.1.0
```

> Résultat attendu (constaté le 29/11/2026) : plus aucune vulnérabilité sur Tomcat, Jackson ni le pilote PostgreSQL ; il reste deux CRITICAL sur `org.springframework:spring-webmvc` 6.2.19 (`CVE-2026-47884`, `CVE-2026-47890`), corrigées **seulement** dans Spring Framework 7 (Spring Boot 4). Tu les traiteras par une exception datée à l'étape 3. La liste exacte peut évoluer : de nouvelles CVE sont publiées chaque jour.

> **💡 Note au passage :** tu viens de **réécrire le tag `1.1.0`** : même nom, contenu différent (l'ID a changé). Garde cette observation en tête pour l'exercice 3.

> **❓ À toi de répondre**
> 1. Pourquoi supprimer la ligne `<version>` est-il une meilleure correction que d'y écrire la version corrigée du pilote ?

<details>
<summary><strong>💡 Indice : le build Maven échoue</strong></summary>

Vérifie d'abord que les `sed` ont bien agi : `grep -n -A1 'spring-boot-starter-parent' backend/pom.xml` doit afficher `3.5.16`, et `grep -n '42.6.0\|1.12.4' backend/pom.xml` ne doit plus rien renvoyer. Si tu avais déjà modifié le `pom.xml` à la main, le `sed` du parent ne trouve plus `3.2.4` : corrige la version avec `nano backend/pom.xml`. Une erreur de téléchargement (`Could not transfer artifact`) indique un problème réseau passager : relance le build.

</details>

### Étape 3 — Fixer un seuil bloquant et gérer les exceptions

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

> **❓ À toi de répondre**
> 1. Quelle règle échoue sur le Dockerfile d'origine ?

<details>
<summary><strong>💡 Indice : retrouver la règle</strong></summary>

Chaque échec de `trivy config` porte un identifiant (`DSxxx`) et un titre. Compare la sortie sur le Dockerfile d'origine et sur le Dockerfile durci : quelle instruction est présente dans l'un et absente de l'autre ?

</details>

La 1.1.0 est encore bloquée par les deux CVE de Spring MVC : leur correctif n'existe que dans Spring Boot 4, une migration qui ne se fait pas en un jour. **Ne baisse pas le seuil** : documente une exception datée dans `.trivyignore`, à la racine du dépôt, puis rejoue la porte :

```bash
cat > ~/campus-app/.trivyignore << 'EOF'
# Exceptions acceptées — format : <ID> exp:<AAAA-MM-JJ>
# Chaque ligne DOIT être précédée de : composant, justification, mesure compensatoire, approbateur.

# Composant : org.springframework:spring-webmvc 6.2.19 (Spring Boot 3.5.16, dernière version libre de la branche)
# Justification : correctif publié uniquement en Spring Framework 7.0.9 (Spring Boot 4) ; migration planifiée
# Mesure compensatoire : backend non exposé directement (accès par le frontend seulement), rescan quotidien
# Approbateur : responsable sécurité — Revue : à l'expiration
CVE-2026-47884 exp:2027-01-31
CVE-2026-47890 exp:2027-01-31
EOF
trivy image --quiet --severity CRITICAL --ignore-unfixed --exit-code 1 campus-backend:1.1.0; echo "1.1.0 -> code $?"
```

> Résultat attendu : `1.1.0 -> code 0`. Si d'autres CVE CRITICAL apparaissent le jour de la formation, applique la même démarche : correctif s'il existe (version surchargée), sinon exception justifiée et datée.

> **⚠️** Une exception sans date d'expiration devient une faille permanente. Trivy ignore automatiquement une ligne dont la date `exp:` est dépassée : la CVE redevient bloquante.

> **❓ À toi de répondre**
> 2. Pourquoi baisser le seuil (par exemple bloquer seulement à partir de CRITICAL **avec** correctif publié depuis 30 jours) est-il plus dangereux qu'une exception datée sur une CVE précise ?

---

## Exercice 3 — Publier dans un registre privé et raisonner en digest (≈ 20 min)

> **Ce que tu vas comprendre :** un registre privé protège l'accès (authentification, autorisation), mais pas l'identité du contenu : un tag peut être réécrit par quiconque a le droit d'écrire. Seul le digest garantit ce que tu déploies.

### Étape 1 — Créer un jeton à portée minimale et s'authentifier sur GHCR

**Objectif :** pousser vers un registre avec le strict minimum de droits.

Sur GitHub : **Settings → Developer settings → Personal access tokens → Tokens (classic) → Generate new token (classic)**. Nom `ghcr-atelier03`, expiration **7 jours**, coche **uniquement `write:packages`** (qui inclut `read:packages`). Ne coche ni `repo`, ni `delete:packages`, ni « tout ».

> **💡 Pourquoi un jeton classique ?** Les jetons « fine-grained » ne couvrent pas encore le registre de conteneurs GitHub. À défaut de granularité par dépôt, tu réduis la portée (un seul scope) et la durée (7 jours).

Saisis le jeton sans qu'il apparaisse à l'écran ni dans l'historique du shell :

```bash
echo "Compte : $GH_USER"   # vide ? redéfinis-le comme à l'étape 0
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

> **❓ À toi de répondre**
> 1. Pourquoi `read -rs` et `--password-stdin` plutôt que `docker login -p <jeton>` ?

### Étape 2 — Pousser l'image et relever son digest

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

Sur GitHub, onglet **Packages → campus-backend → Package settings** : repère la visibilité (*Private*), la section **Manage access** (qui peut lire/écrire) et **Manage Actions access** (quels dépôts peuvent y publier depuis un workflow : tu t'en serviras à l'atelier 04).

> **❓ À toi de répondre**
> 1. Le pull refusé prouve-t-il un contrôle d'**authentification** ou d'**autorisation** ? Que faudrait-il tester pour vérifier l'autre ?

<details>
<summary><strong>💡 Indice : <code>denied: permission_denied</code> au push</strong></summary>

Vérifie que `GH_USER` est bien ton compte GitHub **en minuscules** (`echo $GH_USER`) et que le jeton a le scope `write:packages`. Un jeton sans ce scope permet le login mais pas le push.

</details>

### Étape 3 — Démontrer qu'un tag ne garantit rien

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

> **❓ À toi de répondre**
> 1. Que tire un déploiement qui référence `campus-backend:1.1.0` ?

<details>
<summary><strong>💡 Indice : comparer les deux lignes</strong></summary>

Les deux commandes demandent la « même » image : l'une par son tag, l'autre par le digest relevé à l'étape 2. Relis ce que l'attaquant a poussé, et sous quel nom.

</details>

> **❓ À toi de répondre**
> 2. Quelle règle d'épinglage en découle pour les images que tu déploies, et pour les actions GitHub de ton futur pipeline (atelier 04) ?

Restaure le tag puis déconnecte-toi :

```bash
docker tag campus-backend:1.1.0 ghcr.io/$GH_USER/campus-backend:1.1.0
docker push ghcr.io/$GH_USER/campus-backend:1.1.0
docker logout ghcr.io
```

> **💡 Et l'analyse de vulnérabilités côté registre ?** GHCR n'analyse pas les images. D'autres registres le font (Amazon ECR *scan on push* via Inspector, Docker Scout sur Docker Hub, Harbor avec Trivy intégré). Avec GHCR, l'analyse doit donc vivre **dans le pipeline**, et être **rejouée périodiquement** sur les images publiées : une image saine aujourd'hui sera vulnérable quand une nouvelle CVE sera publiée.

---

## Et pour l'atelier suivant ?

L'[atelier 04](../Atelier-04-Scans-Images-CI-CD/README.md) met ta copie de campus-app sous Git, dans un dépôt GitHub privé, et y ajoute un pipeline build → scan bloquant → push par digest. Il repart de son propre `scripts/starter/`, qui recrée l'état de fin de cet atelier (Dockerfile durci, `pom.xml` en Spring Boot `3.5.16`, `.trivyignore`, `.gitignore` qui exclut `secrets/`, compose sécurisé sans mot de passe en clair) en sauvegardant ton `~/campus-app` et en reprenant ton `securite/RISQUES.md`. Tu peux donc garder ton travail en place. Le package `campus-backend` sur GHCR est facultatif : l'atelier 04 l'autorise à recevoir les publications du pipeline s'il existe.

Le jeton classique `ghcr-atelier03` ne sert plus : le pipeline publiera avec le jeton éphémère du job. Tu peux le **révoquer dès maintenant** sur GitHub (**Settings → Developer settings → Personal access tokens**).

## Nettoyage

Le script de préparation de l'atelier 04 arrête lui-même les piles : supprime seulement les artefacts de démonstration de cet atelier.

```bash
docker rmi campus-backend:fuite 2>/dev/null || true
rm -rf /tmp/fuite /tmp/df-orig /tmp/id-avant
docker logout ghcr.io 2>/dev/null || true
```

<details>
<summary><strong>Nettoyage complet (si tu t'arrêtes ici)</strong></summary>

```bash
cd ~/campus-app
docker compose -f docker-compose.securise.yml down -v
docker compose -f docker-compose.local.yml down -v
docker rm -f backend-durci 2>/dev/null || true
docker rmi campus-backend:fuite ghcr.io/$GH_USER/campus-backend:1.1.0 2>/dev/null || true
docker image prune -f
rm -rf /tmp/fuite /tmp/df-orig /tmp/id-avant
docker logout ghcr.io 2>/dev/null || true
```

Puis, sur GitHub : **révoque le jeton** `ghcr-atelier03` et supprime le package `campus-backend` si tu n'en as plus besoin.

</details>

---

## Points clés

- Un secret qui a touché une couche (`ENV`, `ARG`, fichier supprimé ensuite) est compromis : on l'injecte à l'exécution et on révoque celui qui a fui.
- Les CVE restantes d'une image durcie viennent souvent des dépendances applicatives : on corrige le `pom.xml`, pas le seuil.
- Un scan ne protège que s'il bloque (`--exit-code 1`) au-delà d'un seuil défini ; une exception est nominative, justifiée et datée.
- Un scanner de configuration ne lit que ce qui est déclaré : rends tes bonnes pratiques explicites dans le Dockerfile.
- Un registre privé contrôle **qui** lit et écrit ; un tag est mutable, un digest ne l'est pas : on publie et on déploie par digest.

## Critères de validation

- [ ] `trivy image --scanners secret --image-config-scanners secret campus-backend:fuite` signale le secret de démonstration.
- [ ] `docker inspect` du backend sécurisé ne montre aucun mot de passe ; `grep -n 'PASSWORD: ' docker-compose.securise.yml` ne renvoie rien ; `grep secrets/ ~/campus-app/.gitignore` renvoie une ligne.
- [ ] `curl -s http://127.0.0.1:8081/api/departments | jq 'length'` renvoie un nombre après le passage aux secrets.
- [ ] `trivy image --severity CRITICAL --ignore-unfixed --exit-code 1 campus-backend:1.1.0` → code `0` (ou exceptions datées et justifiées dans `.trivyignore`).
- [ ] `trivy config ~/campus-app/backend` → aucune erreur HIGH/CRITICAL, alors que le Dockerfile d'origine échoue sur `DS002`.
- [ ] Le pull anonyme de `ghcr.io/<compte>/campus-backend:1.1.0` est refusé ; `securite/digest-backend-1.1.0.txt` contient une référence `@sha256:`.
- [ ] Après la réécriture du tag, `id -u` renvoie `0` par tag et `10001` par digest.
