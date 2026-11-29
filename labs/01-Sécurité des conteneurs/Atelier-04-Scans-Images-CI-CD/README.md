# Atelier 04 — Intégrer les scans d'images dans la chaîne CI/CD pour limiter les vulnérabilités en production

> **Module Dawan : 2 — Sécuriser les images, registres et exécutions Docker** · **Objectifs visés : 2 et 3** · **Jour 1** · **Durée : ≈ 65 min**

## Objectifs pédagogiques

- Tu sauras **écrire** un pipeline GitHub Actions build → analyse du Dockerfile → scan d'image bloquant → push par digest, sans jeton personnel.
- Tu sauras **prouver** par un rejet constaté que le pipeline bloque une régression de sécurité.
- Tu sauras **scanner avant la fusion** : chaque pull request est analysée avec un jeton en lecture seule, avant que le code n'atteigne `main`.
- Tu sauras **limiter les vulnérabilités en production** : rescanner chaque jour les images réellement déployées et ouvrir automatiquement un ticket quand une nouvelle CVE les touche.
- Tu sauras **automatiser les mises à jour** des images de base, des dépendances et des actions avec Dependabot.

**La règle : une image est scannée à chaque étape de sa vie (pull request, publication, production), pas une seule fois au build ; aucune image vulnérable ne doit entrer en production, et aucune image en production ne doit le devenir sans que quelqu'un soit prévenu.**

---

## Contexte métier

À l'atelier 03, tu as mesuré les vulnérabilités du backend avec Trivy, fixé un seuil bloquant et publié l'image sur GHCR par son digest. Mais tout cela repose sur **ta** discipline, à la main, sur **ta** machine. Et même automatisé au build, un scan ne protège qu'au moment où il tourne : une image saine aujourd'hui devient vulnérable dans un mois, sans qu'aucune ligne de code ait changé, parce qu'une nouvelle CVE est publiée sur une bibliothèque qu'elle contient. Pour **limiter les vulnérabilités en production**, la chaîne doit scanner avant la fusion, bloquer à la publication, **surveiller en continu** ce qui tourne, et proposer elle-même les mises à jour.

---

### Le fil rouge — Campus Summer Portal

Le portail « Horizon Stages » de l'Université Horizon publie des offres de stage et reçoit des candidatures. Le navigateur appelle le **frontend NGINX**, qui relaie `/api/*` et `/actuator/*` vers le **backend Spring Boot** ; le backend lit et écrit dans **PostgreSQL**.

| Composant | Image (compose d'origine) | Port conteneur | Publié sur l'hôte |
| :--- | :--- | :--- | :--- |
| Frontend | `nginxinc/nginx-unprivileged:1.27-alpine` | 8080 | `0.0.0.0:8081` |
| Backend | construite depuis `backend/Dockerfile` (runtime `eclipse-temurin:21-jre`) | 8080 | `0.0.0.0:8080` |
| PostgreSQL | `postgres:16-alpine` | 5432 | `0.0.0.0:5432` |
| Notifier | construite depuis `notifier/Dockerfile` (livré par une autre équipe, durci à l'atelier 05) | 5000 | — |

**Au départ de cet atelier** (état préparé par `scripts/starter/`) : l'image backend durcie, les secrets injectés à l'exécution, les dépendances corrigées (Spring Boot 3.5.16) et la politique d'exceptions `.trivyignore` sont prêts. Mais tout reste manuel : rien n'empêche une régression d'être publiée, et personne ne surveille les images déjà en production.

---

> **Mode d'emploi**
> - Toutes les commandes sont données. Les champs `________` du premier workflow sont à compléter : les indices repliés t'aident.
> - Les blocs **« ❓ À toi de répondre »** contiennent les questions : réponds **pendant les exécutions du pipeline** (2 à 4 minutes chacune), dans `~/campus-app/securite/notes-atelier.md`.
> - GitHub Actions est asynchrone : lance une exécution, passe à la lecture de l'étape suivante, puis reviens à l'onglet **Actions**.

## Étape 0 — Préparer l'environnement (≈ 5 min)

**Objectif :** repartir de l'état de fin de l'atelier 03 (image durcie, secrets hors de l'image, dépendances corrigées), que tu aies fait cet atelier ou non.

Le dossier `scripts/starter/` de l'atelier recrée ce point de départ :

| Fichier | Contenu |
| :--- | :--- |
| `01-installer-prerequis.sh` | Vérifie les outils de base de `bootstrap` (Docker, Docker Compose, `git`, `jq`, `curl`, `ss`) et l'accès au démon Docker ; installe `openssl` s'il manque, **Trivy 0.76.2** (version épinglée, empreinte SHA-256 vérifiée) et l'image **Hadolint v2.15.1**. |
| `02-preparer-environnement.sh` | Arrête les piles campus-app, **sauvegarde** ton ancien `~/campus-app` (y compris un éventuel `.git`) dans `~/campus-app.sauvegarde-<date>`, recrée une copie fraîche de campus-app **sans dépôt Git**, applique les fichiers de fin d'atelier 03, calcule sur ta machine les digests des images de base, crée le secret d'exécution `secrets/db_password` (ignoré par Git) et corrige le `pom.xml` (Spring Boot `3.5.16`). Aucun build local : le pipeline construit l'image lui-même. |
| `fichiers/backend/Dockerfile`, `fichiers/frontend/Dockerfile` | Dockerfiles durcis, avec des marqueurs `<DIGEST_…>` remplacés par le script. |
| `fichiers/backend/.dockerignore` | Exclusions du contexte de build backend. |
| `fichiers/docker-compose.securise.yml` | Pile durcie dont les mots de passe sont injectés par des secrets Docker Compose. |
| `fichiers/.trivyignore` | Fichier d'exceptions Trivy (gabarit commenté, aucune exception active). |
| `fichiers/securite/RISQUES.md` | Gabarit du livrable de l'atelier 01 (remplacé par ton propre `RISQUES.md` s'il existe dans la sauvegarde). |

Place-toi dans le dossier de l'atelier, puis lance les deux scripts :

```bash
cd ~/formation/labs/"01-Sécurité des conteneurs"/Atelier-04-Scans-Images-CI-CD
bash scripts/starter/01-installer-prerequis.sh
bash scripts/starter/02-preparer-environnement.sh
cd ~/campus-app
```

Résultat attendu : la ligne `2 digests, Spring Boot 3.5.16, aucun mot de passe en clair, secrets/ ignoré, pas de dépôt Git`, puis `==> Environnement prêt pour l'atelier 04`.

Définis ensuite ton compte GitHub (variable utilisée dans tout l'atelier, à refaire dans chaque nouveau terminal) :

```bash
export GH_USER=$(echo "<ton-compte-github>" | tr 'A-Z' 'a-z')   # GHCR exige des minuscules
echo "$GH_USER"
```

**Pendant que les scripts tirent les images de base**, crée sur GitHub le dépôt privé `campus-app-securite` et le jeton fine-grained décrits à l'exercice 1, étape 1.

<details>
<summary><strong>💡 Indice : le dossier <code>~/formation</code> n'existe pas</strong></summary>

Le dépôt de formation est cloné dans `~/formation` par le script d'installation de `bootstrap` (atelier 00). Si ton clone est ailleurs, remplace `~/formation` par son chemin : les scripts se repèrent par rapport à leur propre dossier et trouvent `campus-app/` à la racine du dépôt.

</details>

<details>
<summary><strong>Repartir de zéro</strong></summary>

Si le dépôt local est dans un état incohérent (historique Git cassé, remote erroné), vide le cache d'identifiants Git puis relance le script de préparation : il met `~/campus-app` (et donc son `.git`) de côté dans `~/campus-app.sauvegarde-<date>` et recrée le point de départ.

```bash
git credential-cache exit 2>/dev/null || true
cd ~/formation/labs/"01-Sécurité des conteneurs"/Atelier-04-Scans-Images-CI-CD
bash scripts/starter/02-preparer-environnement.sh
```

Côté GitHub, supprime le dépôt `campus-app-securite` (**Settings → Danger Zone → Delete this repository**) puis recrée-le vide à l'exercice 1, étape 1.

</details>

---

## Exercice 1 — Bloquer à la publication : build → scan bloquant → push par digest (≈ 20 min)

> **Ce que tu vas comprendre :** un pipeline peut publier sans aucun jeton personnel, avec des droits déclarés dans le fichier ; ses outils s'épinglent comme des images ; et l'ordre des étapes suffit à garantir qu'aucune image non conforme n'est publiée.

### Étape 1 — Pousser ta copie de campus-app dans un dépôt privé

**Objectif :** disposer d'un dépôt GitHub qui portera la chaîne.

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

Si le package `campus-backend` existe déjà (atelier 03, exercice 3), autorise le dépôt à y publier : **Packages → campus-backend → Package settings → Manage Actions access → Add repository → `campus-app-securite`, rôle Write**.

> **❓ À toi de répondre**
> 1. Pourquoi un jeton **fine-grained** ici, alors que l'atelier 03 a utilisé un jeton classique pour GHCR ?
> 2. Que se passerait-il si `secrets/db_password` était commité puis supprimé dans un commit suivant ? Fais le parallèle avec les couches d'image.

<details>
<summary><strong>💡 Indice : le <code>git push</code> est refusé (403)</strong></summary>

Vérifie que le jeton fine-grained cible bien le dépôt `campus-app-securite` et possède **Contents : Read and write**. Si tu as saisi un mauvais jeton, le cache Git le resservira : vide-le avec `git credential-cache exit`, puis relance `git push -u origin main`.

</details>

### Étape 2 — Écrire le pipeline de publication

**Objectif :** automatiser le seuil de l'atelier 03 dans GitHub Actions.

Le pipeline n'utilise **aucun jeton personnel** : il publie avec le `GITHUB_TOKEN` éphémère du job, dont les droits sont déclarés dans le fichier. Hadolint et Trivy tournent dans des conteneurs épinglés ; Trivy analyse une archive de l'image (`docker save`), sans monter le socket Docker. **Complète les champs `________`** :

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
  TRIVY_IMAGE: aquasec/trivy:0.76.2    # à épingler par digest (voir la politique de l'atelier 05)
  HADOLINT_IMAGE: hadolint/hadolint:v2.15.1

jobs:
  build-scan-push:
    runs-on: ubuntu-24.04
    permissions:
      contents: read
      packages: ________               # quel droit faut-il pour publier sur GHCR ?
    steps:
      - name: Récupérer le code
        uses: actions/checkout@v4.2.2

      - name: Linter le Dockerfile (Hadolint, bloquant sur les erreurs)
        run: docker run --rm -i "$HADOLINT_IMAGE" hadolint --failure-threshold error - < backend/Dockerfile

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
          image --input image.tar --scanners vuln,secret --format table --output trivy-report.txt --exit-code ________

      - name: Porte de sécurité (bloquante)
        run: >
          docker run --rm -v "$PWD:/src:ro" -w /src -v "$HOME/.cache/trivy:/root/.cache/trivy" "$TRIVY_IMAGE"
          image --input image.tar --scanners vuln,secret --severity ________ --ignore-unfixed --exit-code ________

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
<summary><strong>💡 Indices</strong></summary>

- Le rapport doit toujours être produit : son code de sortie ne doit jamais faire échouer le job.
- La porte reprend le seuil de l'atelier 03, exercice 2, étape 3.
- La condition GitHub Actions qui exécute une étape « quoi qu'il arrive » est une expression `${{ … }}` d'un seul mot.
- Les étapes s'exécutent dans l'ordre et s'arrêtent à la première en échec : la publication ne peut donc pas avoir lieu si une analyse a échoué.

</details>

> **💡 Pourquoi Hadolint ne bloque-t-il ici que sur les erreurs ?** Le Dockerfile backend contient un `HEALTHCHECK` en forme shell (`wget … || exit 1`), que Hadolint signale par un avertissement (`DL3025`). Bloquer sur les erreurs (comme `ADD`, `DL3020`) et traiter les avertissements par une correction planifiée est un choix que la politique de l'atelier 05 formalisera.

```bash
git add .github .trivyignore && git commit -m "ci : Hadolint, analyse Trivy bloquante, push GHCR par digest"
git push
```

Ouvre l'onglet **Actions** du dépôt et suis l'exécution. Si la porte bloque dès le premier passage, lis le rapport (artefact `trivy-report`) : corrige la dépendance si un correctif existe, sinon documente une exception datée dans `.trivyignore` (atelier 03, exercice 2, étape 3). Ne baisse pas le seuil pour « faire passer ».

**Note le digest** affiché dans le résumé du job (`ghcr.io/<ton-compte>/campus-backend@sha256:…`) : c'est l'image que tu considéreras comme « en production » à l'exercice 4.

> **💡 Limitation de débit :** si Trivy échoue au téléchargement de sa base (`TOOMANYREQUESTS`), ajoute `--db-repository public.ecr.aws/aquasecurity/trivy-db:2` aux commandes `image`.

> **❓ À toi de répondre**
> 1. Le pipeline ne lit aucun secret que tu aurais configuré dans GitHub. D'où vient son droit de publier, et combien de temps vit-il ?
> 2. `actions/checkout` est épinglé par numéro de version, les images Trivy et Hadolint par tag. Au regard de l'atelier 03, exercice 3, étape 3, est-ce suffisant ? Que proposerais-tu ?

---

## Exercice 2 — Prouver que la publication bloque une régression (≈ 10 min)

> **Ce que tu vas comprendre :** un contrôle de sécurité n'est prouvé que par un rejet constaté. Un pipeline vert ne dit rien tant qu'on ne l'a pas vu devenir rouge pour la bonne raison.

### Étape 1 — Introduire une régression volontaire et constater le rejet

**Objectif :** vérifier par un rejet constaté que le contrôle fonctionne.

Simule un développeur qui « simplifie » le Dockerfile en supprimant l'utilisateur non-root :

```bash
sed -i 's/^USER 10001:10001$/# USER supprimé pour test/' backend/Dockerfile
git commit -am "test : régression volontaire (root)" && git push
```

Attendu : l'étape **Analyser le Dockerfile** échoue (`DS002`), les étapes suivantes sont ignorées, **aucune nouvelle image** n'apparaît dans le package.

> **❓ À toi de répondre**
> 1. Quelle étape a échoué, et pourquoi la publication n'a-t-elle pas eu lieu ?
> 2. L'artefact `trivy-report` est-il disponible pour cette exécution en échec ? Pourquoi ?

Annule ensuite la régression et vérifie que le pipeline redevient vert :

```bash
git revert --no-edit HEAD && git push
```

> **Variantes (facultatives) :**
> - Remets `<version>42.6.0</version>` sous la dépendance `postgresql` du `pom.xml` : c'est alors la **porte de sécurité** sur l'image qui doit bloquer (CVE-2024-1597, CRITICAL, corrigée).
> - Remplace une ligne `COPY` du `backend/Dockerfile` par `ADD` : c'est alors **Hadolint** qui bloque (`DL3020`), avant même la construction de l'image.

> **❓ À toi de répondre**
> 1. Dans les variantes, pourquoi est-ce à chaque fois une étape **différente** qui bloque ? Qu'est-ce que cela dit de l'intérêt d'avoir plusieurs analyses (texte du Dockerfile, image construite) ?
> 2. Le digest affiché par l'exécution verte après le `revert` est-il le même que celui d'une exécution précédente sur le même code ? Qu'en déduis-tu sur ce qu'il faut référencer au déploiement ?

<details>
<summary><strong>💡 Indice : le pipeline ne s'est pas déclenché</strong></summary>

Le déclencheur `on.push.paths` ne réagit qu'aux modifications de `backend/**`, `.trivyignore` ou du workflow lui-même. Vérifie avec `git show --stat HEAD` que ton commit touche bien `backend/Dockerfile`. Tu peux aussi relancer le pipeline à la main : onglet **Actions → Image backend → Run workflow** (`workflow_dispatch`).

</details>

---

## Exercice 3 — Scanner avant la fusion : chaque pull request est analysée (≈ 10 min)

> **Ce que tu vas comprendre :** plus un problème est détecté tôt, moins il coûte. Une pull request est scannée avec un jeton **en lecture seule** : elle ne peut rien publier, même si son code est malveillant, et le relecteur voit le verdict avant de fusionner.

### Étape 1 — Ajouter un scan sur les pull requests, pour tous les composants

**Objectif :** analyser chaque image construite par une pull request, backend **et** notifier, avant qu'elle n'atteigne `main`.

```bash
cat > .github/workflows/scan-pr.yml << 'EOF'
name: Scan des images (pull request)

on:
  pull_request:
    branches: [main]
    paths: ["backend/**", "notifier/**", ".trivyignore", ".github/workflows/scan-pr.yml"]

permissions:
  contents: read                       # lecture seule : une pull request ne publie jamais rien

env:
  TRIVY_IMAGE: aquasec/trivy:0.76.2
  HADOLINT_IMAGE: hadolint/hadolint:v2.15.1

jobs:
  scan:
    runs-on: ubuntu-24.04
    strategy:
      fail-fast: false                 # un composant en échec n'arrête pas l'analyse des autres
      matrix:
        composant: [backend, notifier]
    steps:
      - name: Récupérer le code de la pull request
        uses: actions/checkout@v4.2.2

      - name: Linter le Dockerfile
        run: docker run --rm -i "$HADOLINT_IMAGE" hadolint --failure-threshold error - < ${{ matrix.composant }}/Dockerfile

      - name: Construire l'image
        run: docker build -t "pr-${{ matrix.composant }}:${{ github.sha }}" ${{ matrix.composant }}

      - name: Scanner l'image et publier le verdict dans le résumé
        run: |
          docker save "pr-${{ matrix.composant }}:${{ github.sha }}" -o image.tar
          set +e
          docker run --rm -v "$PWD:/src:ro" -w /src -v "$HOME/.cache/trivy:/root/.cache/trivy" "$TRIVY_IMAGE" \
            image --input image.tar --scanners vuln,secret --severity HIGH,CRITICAL --ignore-unfixed \
            --exit-code 1 --format table > rapport.txt
          code=$?
          set -e
          { echo "### ${{ matrix.composant }} : $([ $code -eq 0 ] && echo 'conforme' || echo 'BLOQUÉ')"; echo '```'; head -c 60000 rapport.txt; echo '```'; } >> "$GITHUB_STEP_SUMMARY"
          exit $code
EOF
git checkout -b ci/scan-pr
git add .github/workflows/scan-pr.yml && git commit -m "ci : scan des images sur chaque pull request"
git push -u origin ci/scan-pr
```

Sur GitHub, ouvre la pull request proposée (**Compare & pull request**), puis regarde les vérifications en bas de la page.

> Résultat attendu : `scan (backend)` est **vert** ; `scan (notifier)` est **rouge** dès l'étape « Linter le Dockerfile » : Hadolint refuse son `ADD` (erreur `DL3020`). La porte la plus en amont bloque d'abord, avant même la construction de l'image et le scan des vulnérabilités. Le Dockerfile du notifier, livré tel quel par une autre équipe, sera durci à l'atelier 05 : **ne fusionne pas** cette pull request pour l'instant.

> **💡 Rendre le scan obligatoire.** En entreprise, une **règle de protection de branche** (ou un *ruleset*) sur `main` exige que les vérifications `scan (…)` soient vertes pour fusionner. Sur un dépôt **privé** d'un compte GitHub gratuit, cette fonction n'est pas disponible : le verdict reste visible, mais la fusion n'est pas bloquée techniquement.

> **❓ À toi de répondre**
> 1. Ce workflow ne déclare que `contents: read`. Pourquoi est-ce indispensable pour un workflow déclenché par une pull request, en particulier si elle vient d'un *fork* ?
> 2. Le scan de la pull request utilise le seuil HIGH,CRITICAL alors que la porte de publication de l'exercice 1 se contente peut-être de CRITICAL. Est-ce incohérent, ou est-ce un choix défendable ? Que devra trancher la politique de l'atelier 05 ?

<details>
<summary><strong>💡 Indice : la pull request n'affiche aucune vérification</strong></summary>

Le déclencheur `paths` ne réagit qu'aux fichiers listés : ta pull request ne modifie que `.github/workflows/scan-pr.yml`, qui fait partie de la liste, donc le workflow doit apparaître. Vérifie l'indentation YAML (`matrix:` sous `strategy:`), puis l'onglet **Actions** : une erreur de syntaxe y est signalée en rouge sans exécuter de job.

</details>

---

## Exercice 4 — Limiter les vulnérabilités en production : rescanner chaque jour ce qui tourne (≈ 10 min)

> **Ce que tu vas comprendre :** les CVE sont publiées après la mise en production. Ce qui compte n'est pas l'état de l'image le jour du build, mais celui des images **réellement déployées**, réévalué chaque jour avec la base de vulnérabilités du jour, avec une alerte qui arrive à quelqu'un.

### Étape 1 — Déclarer les images en production et planifier le rescan

**Objectif :** rescanner chaque jour, par leur digest, les images listées comme déployées, et ouvrir un ticket si l'une d'elles devient vulnérable.

Reviens sur `main`, puis déclare les images « en production ». Mets-y le digest publié à l'exercice 1, **et** l'ancienne image publique `regaieg/campus:backend-1.0.0`, encore déployée sur un ancien cluster que personne n'a mis à jour :

```bash
git checkout main
mkdir -p deploy
docker pull -q regaieg/campus:backend-1.0.0
ANCIENNE=$(docker image inspect regaieg/campus:backend-1.0.0 --format '{{index .RepoDigests 0}}')
cat > deploy/images-production.txt << EOF
# Images actuellement déployées, toujours référencées par digest (une par ligne)
# Mis à jour par chaque déploiement en production.
ghcr.io/$GH_USER/campus-backend@sha256:<DIGEST_DE_L_EXERCICE_1>
docker.io/$ANCIENNE
EOF
nano deploy/images-production.txt     # remplace <DIGEST_DE_L_EXERCICE_1> par le digest noté à l'exercice 1
cat deploy/images-production.txt
```

Écris le workflow de rescan planifié :

```bash
cat > .github/workflows/rescan-production.yml << 'EOF'
name: Rescan quotidien des images en production

on:
  schedule:
    - cron: "0 5 * * *"                # chaque jour à 05:00 UTC
  workflow_dispatch:

permissions:
  contents: read

env:
  TRIVY_IMAGE: aquasec/trivy:0.76.2

jobs:
  rescan:
    runs-on: ubuntu-24.04
    permissions:
      contents: read
      packages: read                   # tirer les images privées de GHCR
      issues: write                    # ouvrir un ticket en cas de nouvelle vulnérabilité
    steps:
      - name: Récupérer la liste des images en production
        uses: actions/checkout@v4.2.2

      - name: Se connecter à GHCR en lecture
        run: echo "${{ secrets.GITHUB_TOKEN }}" | docker login ghcr.io -u "${{ github.actor }}" --password-stdin

      - name: Rescanner chaque image déployée avec la base de vulnérabilités du jour
        run: |
          : > rapport.md
          grep -vE '^[[:space:]]*(#|$)' deploy/images-production.txt | while read -r ref; do
            docker pull -q "$ref" >/dev/null
            docker save "$ref" -o image.tar
            if docker run --rm -v "$PWD:/src:ro" -w /src -v "$HOME/.cache/trivy:/root/.cache/trivy" "$TRIVY_IMAGE" \
                 image --input image.tar --scanners vuln --severity HIGH,CRITICAL --ignore-unfixed \
                 --exit-code 1 --format table > scan.txt; then
              echo "- ✅ \`$ref\` : aucune vulnérabilité HIGH/CRITICAL corrigeable" >> rapport.md
            else
              echo "- ❌ \`$ref\` : $(grep '^Total' scan.txt | paste -sd ';' - | sed 's/;/ ; /g')" >> rapport.md
              echo 1 > echec
            fi
          done
          cat rapport.md >> "$GITHUB_STEP_SUMMARY"
          if [ -f echec ]; then echo "VULNERABLE=1" >> "$GITHUB_ENV"; fi

      - name: Ouvrir un ticket pour l'équipe
        if: env.VULNERABLE == '1'
        env:
          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}
        run: |
          gh issue create --repo "$GITHUB_REPOSITORY" \
            --title "Rescan du $(date +%F) : image en production vulnérable" \
            --body "$(printf 'Le rescan quotidien a trouvé des vulnérabilités HIGH/CRITICAL corrigeables :\n\n%s\n\nDétail : %s/%s/actions/runs/%s' "$(cat rapport.md)" "$GITHUB_SERVER_URL" "$GITHUB_REPOSITORY" "$GITHUB_RUN_ID")"
          exit 1

      - name: Se déconnecter du registre
        if: always()
        run: docker logout ghcr.io
EOF
git add deploy .github/workflows/rescan-production.yml
git commit -m "ci : rescan quotidien des images en production"
git push
```

Le rescan s'exécutera demain matin ; lance-le tout de suite à la main : onglet **Actions → Rescan quotidien des images en production → Run workflow**.

> Résultat attendu : le job échoue, le résumé affiche ✅ pour ton image durcie et ❌ pour `regaieg/campus:backend-1.0.0`, et un **ticket** apparaît dans l'onglet **Issues** du dépôt.

> **❓ À toi de répondre**
> 1. Ton image durcie était conforme à la publication. Pourquoi pourrait-elle apparaître ❌ dans un mois, sans que personne ne l'ait modifiée ? Que doit faire l'équipe à réception du ticket ?
> 2. Pourquoi la liste `deploy/images-production.txt` référence-t-elle les images **par digest** et non par tag ? Que rescannerait-on si on utilisait le tag `latest` ?
> 3. Qui maintient cette liste, et comment éviter qu'elle diverge de ce qui tourne vraiment (indice : le Module 4 interroge directement le cluster) ?

<details>
<summary><strong>💡 Indice : le job échoue dès la connexion ou le <code>docker pull</code></strong></summary>

`denied` sur `ghcr.io` : le package `campus-backend` n'autorise pas ce dépôt à le lire (exercice 1, étape 1 : **Manage Actions access**). `manifest unknown` : le digest de `deploy/images-production.txt` est mal recopié (il doit commencer par `sha256:` et compter 64 caractères hexadécimaux). Corrige le fichier, commite, puis relance le workflow.

</details>

---

## Exercice 5 — Faire proposer les mises à jour par Dependabot (≈ 5 min)

> **Ce que tu vas comprendre :** un rescan qui ouvre des tickets ne suffit pas si personne ne prépare le correctif. Dependabot propose lui-même des pull requests pour les images de base (y compris celles épinglées par digest), les dépendances Maven et Python et les actions GitHub ; chacune passe par le scan de l'exercice 3 avant d'être fusionnée.

### Étape 1 — Activer les mises à jour automatiques

**Objectif :** que la chaîne propose d'elle-même les correctifs, et non qu'elle se contente de les réclamer.

```bash
cat > .github/dependabot.yml << 'EOF'
version: 2
updates:
  - package-ecosystem: "docker"            # images de base des Dockerfiles, y compris épinglées par digest
    directories: ["/backend", "/frontend", "/notifier"]
    schedule:
      interval: "weekly"
  - package-ecosystem: "maven"             # dépendances du backend
    directory: "/backend"
    schedule:
      interval: "weekly"
  - package-ecosystem: "pip"               # dépendances du notifier
    directory: "/notifier"
    schedule:
      interval: "weekly"
  - package-ecosystem: "github-actions"    # actions utilisées par les workflows
    directory: "/"
    schedule:
      interval: "weekly"
EOF
git add .github/dependabot.yml && git commit -m "ci : mises à jour automatiques par Dependabot" && git push
```

Active aussi les alertes de sécurité : **Settings → Code security → Dependabot alerts → Enable** (gratuit, y compris pour un dépôt privé). Après quelques minutes, ouvre **Insights → Dependency graph → Dependabot** : chaque écosystème affiche sa dernière vérification, et les premières pull requests de mise à jour apparaissent dans l'onglet **Pull requests**.

> Résultat attendu : au moins une pull request Dependabot (par exemple la montée de version de Flask et Werkzeug du notifier), sur laquelle le workflow `scan-pr.yml` de l'exercice 3 s'exécute automatiquement.

> **❓ À toi de répondre**
> 1. Dependabot ouvre une pull request qui met à jour le digest de l'image de base du backend. Qu'est-ce qui garantit qu'elle n'introduit pas de nouvelle vulnérabilité ou de régression avant la fusion ?
> 2. Rescan quotidien (exercice 4) et Dependabot (cet exercice) : en quoi sont-ils complémentaires ? Que manquerait-il si tu n'avais que l'un des deux ?

<details>
<summary><strong>💡 Indice : aucune pull request Dependabot n'apparaît</strong></summary>

Dependabot travaille en tâche de fond : les premières vérifications peuvent prendre plusieurs minutes. Dans **Insights → Dependency graph → Dependabot**, un écosystème en erreur affiche son message (fichier introuvable, syntaxe de `dependabot.yml`). Tu peux forcer une vérification avec **Check for updates**.

</details>

---

## Et pour l'atelier suivant ?

L'[atelier 05](../Atelier-05-Fil-Rouge-Dockerfile-Politique/README.md) est l'**atelier fil rouge du Module 2** : tu y durcis **en autonomie** le Dockerfile du notifier (celui que la pull request de l'exercice 3 a bloqué), puis tu écris la **politique de scan adaptée** qui fixe les seuils, les moments d'analyse et les exceptions que la chaîne de cet atelier applique. Il repart de son propre `scripts/starter/` ; garde ton dépôt `campus-app-securite` et sa pull request `ci/scan-pr` ouverte : l'atelier 05 la fera passer au vert.

## Nettoyage

Ne supprime pas ton dépôt GitHub : l'atelier 05 s'en sert. Arrête seulement ce qui tourne en local :

```bash
cd ~/campus-app
docker compose -f docker-compose.securise.yml down -v 2>/dev/null || true
docker rmi regaieg/campus:backend-1.0.0 2>/dev/null || true
```

<details>
<summary><strong>Nettoyage complet (si tu t'arrêtes ici)</strong></summary>

```bash
docker logout ghcr.io 2>/dev/null || true
git -C ~/campus-app config --unset credential.helper 2>/dev/null; git credential-cache exit 2>/dev/null || true
```

Sur GitHub : désactive le workflow de rescan (**Actions → Rescan quotidien… → … → Disable workflow**) pour qu'il ne tourne plus chaque matin, révoque le jeton fine-grained, et supprime le dépôt `campus-app-securite` et le package `campus-backend` si tu n'en as plus besoin.

</details>

## Points clés

- Une image se scanne à **chaque étape de sa vie** : pull request (lecture seule, avant fusion), publication (porte bloquante, push par digest), production (rescan quotidien de ce qui tourne).
- Un pipeline publie avec un jeton éphémère dont les droits sont déclarés dans le fichier (`permissions:`), jamais avec un jeton personnel ; l'ordre des étapes garantit qu'aucune image non conforme n'est publiée.
- Un contrôle se prouve par un rejet constaté : une régression volontaire doit faire échouer le pipeline sans publier d'image.
- Les vulnérabilités en production apparaissent **après** le build : seul un rescan régulier des images déployées, référencées par digest, avec une alerte vers l'équipe, permet de les limiter dans le temps.
- Dependabot transforme l'alerte en correctif proposé ; le scan de pull request vérifie ce correctif avant fusion.

## Pour aller plus loin (hors programme)

- **Résultats dans l'onglet Security de GitHub** : `trivy image --format sarif --output trivy.sarif …`, puis l'action `github/codeql-action/upload-sarif` (permission `security-events: write`). Disponible sur les dépôts publics, et sur les dépôts privés avec GitHub Advanced Security.
- **Épingler les actions par SHA de commit** (`actions/checkout@<sha40>`) plutôt que par version, et laisser Dependabot les mettre à jour.
- **Alimenter `deploy/images-production.txt` depuis le cluster** : le Module 4 liste les images réellement exécutées (`kubectl get pods -A -o jsonpath=…imageID`) au lieu d'une liste tenue à la main.
- **Rescanner un SBOM plutôt que l'image** : `trivy image --format cyclonedx` au build, puis `trivy sbom` chaque jour, sans retélécharger l'image.

## Critères de validation

- [ ] Le dépôt privé `campus-app-securite` existe ; `git ls-files secrets .env` ne renvoie rien.
- [ ] `.github/workflows/image-backend.yml` lance Hadolint et Trivy, déclare `packages: write` au niveau du job et `contents: read` par défaut, et n'utilise aucun secret personnel ; une exécution verte affiche un digest `@sha256:` dans son résumé.
- [ ] Le commit de régression (suppression de `USER`) a fait échouer le pipeline à l'étape « Analyser le Dockerfile » sans publier d'image.
- [ ] La pull request `ci/scan-pr` affiche `scan (backend)` vert et `scan (notifier)` rouge, avec le verdict dans le résumé du job.
- [ ] Le workflow `rescan-production.yml` est planifié chaque jour ; son exécution manuelle a signalé `regaieg/campus:backend-1.0.0` et ouvert un ticket dans **Issues**.
- [ ] `.github/dependabot.yml` couvre Docker, Maven, pip et GitHub Actions ; au moins une pull request Dependabot a été ouverte et scannée.
