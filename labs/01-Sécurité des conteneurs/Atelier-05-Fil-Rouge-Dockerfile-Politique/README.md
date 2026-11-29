# Atelier 05 — Atelier fil rouge : durcir un Dockerfile existant et définir une politique de scan d'images adaptée

> **Module Dawan : 2 — Sécuriser les images, registres et exécutions Docker** · **Objectifs visés : 2 et 3** · **Jour 1** · **Durée : ≈ 55 min** · 🎯 **Atelier fil rouge du Module 2**

## Objectifs pédagogiques

- Tu sauras **durcir en autonomie** un Dockerfile que tu découvres, à partir d'un cahier des charges, et **prouver** sa conformité par une auto-évaluation.
- Tu sauras **définir une politique de scan d'images adaptée** : des seuils qui dépendent de l'exposition de chaque image, des moments d'analyse, des exceptions justifiées et datées, des responsabilités claires.
- Tu sauras **faire appliquer** cette politique par la chaîne CI/CD de l'atelier 04, avec un seuil par classe d'image.

**La règle : aucune image ne sort de la machine de build sans être non-root, minimale, sans secret, scannée sous le seuil fixé par la politique pour sa classe, et référencée par son digest.**

---

## Contexte métier

Aux ateliers 02 et 03, tu as durci **pas à pas** le backend ; à l'atelier 04, tu as construit une chaîne qui scanne les images à chaque étape de leur vie. Cette chaîne a bloqué une pull request : le Dockerfile du nouveau composant **`campus-notifier`**, livré à la va-vite par l'équipe Notifications. Cette fois, personne ne te donne les commandes : tu reçois un **cahier des charges**, tu durcis le Dockerfile toi-même, et un script d'auto-évaluation te dit si tu as réussi. Ensuite, tu écris la **politique de scan** qui s'appliquera à toutes les images de campus-app (une image exposée sur Internet n'appelle pas les mêmes seuils qu'un service interne), et tu la fais appliquer par la chaîne. C'est l'atelier fil rouge du Module 2.

---

### Le fil rouge — Campus Summer Portal

Le portail « Horizon Stages » de l'Université Horizon publie des offres de stage et reçoit des candidatures. Le navigateur appelle le **frontend NGINX**, qui relaie `/api/*` et `/actuator/*` vers le **backend Spring Boot** ; le backend lit et écrit dans **PostgreSQL**. Nouveau venu : **`campus-notifier`** (Python/Flask), qui envoie les notifications.

| Composant | Image (compose d'origine) | Port conteneur | Publié sur l'hôte |
| :--- | :--- | :--- | :--- |
| Frontend | `nginxinc/nginx-unprivileged:1.27-alpine` | 8080 | `0.0.0.0:8081` |
| Backend | construite depuis `backend/Dockerfile` (runtime `eclipse-temurin:21-jre`) | 8080 | `0.0.0.0:8080` |
| PostgreSQL | `postgres:16-alpine` | 5432 | `0.0.0.0:5432` |
| **Notifier** | construite depuis `notifier/Dockerfile` (**`python:latest`, à durcir**) | 5000 | — |

**Au départ de cet atelier** (état préparé par `scripts/starter/`) : l'image backend durcie, les secrets injectés à l'exécution et les dépendances corrigées (Spring Boot 3.5.16) sont prêts. Le Dockerfile de `campus-notifier`, lui, est tel que l'équipe l'a livré. Si tu as fait l'atelier 04, ton dépôt `campus-app-securite` sur GitHub porte la chaîne de scan et la pull request `ci/scan-pr` bloquée par le notifier.

---

> **Mode d'emploi**
> - L'**exercice 1** se fait en **autonomie** (seul ou en binôme) : c'est un cahier des charges, pas une suite de commandes. Les indices renvoient vers l'atelier où la notion a été pratiquée ; ils ne donnent pas la solution.
> - Les blocs **« ❓ À toi de répondre »** contiennent les questions : réponds pendant les attentes (builds, scans) dans `~/campus-app/securite/notes-atelier.md`.
> - Ordre de l'atelier : **durcir** (exercice 1) → **définir la politique** (exercice 2) → **la faire appliquer** par la chaîne (exercice 3).

## Étape 0 — Préparer l'environnement (≈ 5 min)

**Objectif :** repartir de l'état de fin de l'atelier 03 (image backend durcie, secrets hors de l'image, dépendances corrigées) avec le notifier tel que livré, que tu aies fait les ateliers précédents ou non.

Le dossier `scripts/starter/` de l'atelier recrée ce point de départ :

| Fichier | Contenu |
| :--- | :--- |
| `01-installer-prerequis.sh` | Vérifie les outils de base de `bootstrap` (Docker, Docker Compose, `git`, `jq`, `curl`, `ss`) et l'accès au démon Docker ; installe `openssl` s'il manque, **Trivy 0.76.2** (version épinglée, empreinte SHA-256 vérifiée) et l'image **Hadolint v2.15.1** (analyseur de Dockerfile). |
| `02-preparer-environnement.sh` | Arrête les piles campus-app, **sauvegarde** ton ancien `~/campus-app` (y compris un éventuel `.git`) dans `~/campus-app.sauvegarde-<date>`, recrée une copie fraîche de campus-app (avec `notifier/` tel que livré), range les Dockerfiles d'origine dans `securite/origine/`, applique les fichiers de fin d'atelier 03, calcule les digests des images de base, crée le secret `secrets/db_password` (ignoré par Git) et corrige le `pom.xml` (Spring Boot `3.5.16`). |
| `fichiers/…` | Dockerfiles durcis du backend et du frontend, `.dockerignore`, compose sécurisé, `.trivyignore` et gabarit `RISQUES.md` (repris de ta sauvegarde s'il existe). |
| `../verifier-dockerfile.sh` | **Auto-évaluation** de l'exercice 1 : 13 exigences, chacune `OK` ou `KO`. |

Place-toi dans le dossier de l'atelier, puis lance les deux scripts :

```bash
cd ~/formation/labs/"01-Sécurité des conteneurs"/Atelier-05-Fil-Rouge-Dockerfile-Politique
bash scripts/starter/01-installer-prerequis.sh
bash scripts/starter/02-preparer-environnement.sh
```

Résultat attendu : `==> Environnement prêt pour l'atelier 05`. Vérifie que le composant à durcir est bien là : `ls ~/campus-app/notifier` affiche `Dockerfile  README.md  app.py  requirements.txt`.

> Ton dépôt Git de l'atelier 04 n'est pas perdu : il est dans `~/campus-app.sauvegarde-<date>/.git` et, surtout, sur GitHub. L'exercice 3 le reclone à part.

<details>
<summary><strong>💡 Indice : le dossier <code>~/formation</code> n'existe pas</strong></summary>

Le dépôt de formation est cloné dans `~/formation` par le script d'installation de `bootstrap` (atelier 00). Si ton clone est ailleurs, remplace `~/formation` par son chemin : les scripts se repèrent par rapport à leur propre dossier et trouvent `campus-app/` à la racine du dépôt.

</details>

<details>
<summary><strong>Repartir de zéro</strong></summary>

Relance simplement le script de préparation : il met `~/campus-app` de côté dans `~/campus-app.sauvegarde-<date>` et recrée le point de départ.

```bash
cd ~/formation/labs/"01-Sécurité des conteneurs"/Atelier-05-Fil-Rouge-Dockerfile-Politique
bash scripts/starter/02-preparer-environnement.sh
```

</details>

---

## Exercice 1 — Durcir en autonomie le Dockerfile existant de campus-notifier (≈ 25 min)

> **Ce que tu vas comprendre :** durcir une image n'est pas une recette propre au backend Java : c'est une liste d'exigences vérifiables que tu sais maintenant appliquer seul à n'importe quel Dockerfile, et qu'un outil peut contrôler à ta place.

### Étape 1 — Mesurer l'état du Dockerfile livré

**Objectif :** établir le constat de départ avec trois regards différents : un linter de Dockerfile, un scanner d'image et l'auto-évaluation.

Lis d'abord le Dockerfile livré, puis construis l'image et passe-la aux outils :

```bash
cd ~/campus-app/notifier
cat Dockerfile
docker build -t campus-notifier:origine .
docker run --rm -i hadolint/hadolint:v2.15.1 hadolint - < Dockerfile
trivy image --quiet --scanners vuln --severity HIGH,CRITICAL campus-notifier:origine | grep -E "^Total|^Python|^campus"
docker images campus-notifier:origine --format 'Taille : {{.Size}}'
```

Lance ensuite l'auto-évaluation sur cette image d'origine :

```bash
VERIF=~/formation/labs/"01-Sécurité des conteneurs"/Atelier-05-Fil-Rouge-Dockerfile-Politique/scripts/verifier-dockerfile.sh
bash "$VERIF" ~/campus-app/notifier/Dockerfile campus-notifier:origine
```

> Résultat attendu : Hadolint signale 8 problèmes (dont l'erreur `DL3020` sur `ADD` et l'avertissement `DL3064` sur le mot de passe dans `ENV`), Trivy compte environ 200 vulnérabilités HIGH/CRITICAL (dans les paquets Debian de `python:latest`, et 8 dans Flask et Werkzeug), l'image pèse plus de 1,5 Go, et l'auto-évaluation affiche `0 OK, 13 KO`.

> **❓ À toi de répondre**
> 1. Hadolint et Trivy ne voient pas les mêmes problèmes. Lequel analyse le **texte** du Dockerfile, lequel analyse l'**image construite** ? Cite un problème que seul l'un des deux peut voir.
> 2. Le mot de passe SMTP est « factice ». Montre, avec une commande vue à l'atelier 03, qu'il serait lisible par toute personne qui récupère l'image.

### Étape 2 — Durcir le Dockerfile selon le cahier des charges

**Objectif :** réécrire `~/campus-app/notifier/Dockerfile` (et les fichiers qui l'accompagnent) pour satisfaire les 13 exigences, sans commande fournie.

| N° | Exigence | Déjà pratiqué à |
| :--- | :--- | :--- |
| E1 | Toutes les images de base (`FROM`) sont épinglées **par digest** | Atelier 02, exercice 1 |
| E2 | Aucune instruction `ADD` : `COPY` uniquement, et un `.dockerignore` limite le contexte | Atelier 02, exercice 1 |
| E3 | Hadolint ne signale **aucun avertissement ni erreur** | Cet exercice, étape 1 |
| E4 | Un utilisateur dédié **non-root**, déclaré par un `USER` numérique | Atelier 02, exercice 1 |
| E5 | Aucun secret dans les variables d'environnement de l'image | Atelier 03, exercice 1 |
| E6 | Aucun secret dans l'historique des couches | Atelier 03, exercice 1 |
| E7 | Aucun outil d'attaque ou de compilation dans l'image finale (`curl`, `wget`, `nc`, `vim`, `gcc`) | Atelier 02, exercice 1 (build multi-étapes) |
| E8 | Seul le port applicatif `5000` est exposé | Atelier 01, exercice 2 |
| E9 | Un `HEALTHCHECK` est défini (sans `curl` ni `wget`, absents de l'image) | Atelier 02, exercice 1 |
| E10 | Image finale de moins de 300 Mo | Atelier 02, exercice 1 |
| E11 | Aucune vulnérabilité HIGH ou CRITICAL **corrigeable** (Trivy) | Atelier 03, exercice 2 |
| E12 | Le service démarre en **lecture seule**, sans capabilities, et `/health` répond `UP` | Atelier 02, exercice 3 |
| E13 | Le processus tourne sous un UID différent de 0 | Atelier 02, exercice 2 |

Garde le Dockerfile d'origine pour comparer, puis écris ta version :

```bash
cd ~/campus-app/notifier
cp Dockerfile ~/campus-app/securite/origine/Dockerfile.notifier
nano Dockerfile            # ta version durcie
nano requirements.txt      # dépendances à jour
nano .dockerignore         # contexte de build minimal
docker build -t campus-notifier:durci .
```

Le mot de passe SMTP ne disparaît pas : il sera fourni **à l'exécution** (variable `SMTP_PASSWORD` ou fichier `/run/secrets/smtp_password`, que `app.py` sait déjà lire), comme à l'atelier 03.

<details>
<summary><strong>💡 Indice : quelle image de base, et comment l'épingler ?</strong></summary>

Une variante **`slim`** d'une version précise de Python (par exemple `python:3.12-slim`) remplace `python:latest`. Pour l'épingler, récupère son digest comme à l'atelier 02 : `docker pull python:3.12-slim` puis `docker image inspect python:3.12-slim --format '{{index .RepoDigests 0}}'`, et écris `FROM python:3.12-slim@sha256:…`.

</details>

<details>
<summary><strong>💡 Indice : E7 — installer les dépendances sans garder les outils</strong></summary>

Une première étape `AS build` installe les dépendances Python dans un dossier à part (`pip install --no-cache-dir --prefix=/install -r requirements.txt`) ; l'étape finale repart de l'image `slim` et ne copie que ce dossier (`COPY --from=build /install /usr/local`) et `app.py`. Aucun `apt-get install` n'est nécessaire : Flask est du Python pur.

</details>

<details>
<summary><strong>💡 Indice : E9 — un HEALTHCHECK sans curl</strong></summary>

L'image contient Python : une ligne de Python suffit pour appeler `http://127.0.0.1:5000/health`, avec la forme JSON (`CMD ["python", "-c", "…"]`) que Hadolint attend.

</details>

<details>
<summary><strong>💡 Indice : E11 reste KO alors que tes dépendances sont à jour</strong></summary>

Lis le rapport : `trivy image --scanners vuln --severity HIGH,CRITICAL --ignore-unfixed campus-notifier:durci`. Si la vulnérabilité vient d'un **paquet Debian de l'image de base** (et non de Flask), deux options s'offrent à toi : appliquer les correctifs de sécurité du système dans l'image (`apt-get update && apt-get upgrade -y --no-install-recommends`, puis suppression de `/var/lib/apt/lists/*`), ou documenter une **exception datée** en attendant que l'image officielle soit reconstruite. Ce choix est exactement ce que ta politique (exercice 2) doit trancher : note ton raisonnement.

</details>

### Étape 3 — Prouver la conformité par l'auto-évaluation

**Objectif :** obtenir 13 `OK`, puis comparer avant et après.

```bash
bash "$VERIF" ~/campus-app/notifier/Dockerfile campus-notifier:durci
docker images campus-notifier --format '{{.Tag}} : {{.Size}}'
docker run --rm -i hadolint/hadolint:v2.15.1 hadolint - < ~/campus-app/notifier/Dockerfile && echo "Hadolint : aucun problème"
```

> Résultat attendu : `13 OK, 0 KO` et `Tous les voyants sont au vert` ; l'image durcie pèse moins de 200 Mo contre plus de 1,5 Go à l'origine.

Lance enfin le service durci comme il le serait en production, avec son secret fourni à l'exécution :

```bash
printf 'secret-de-demo' > /tmp/smtp_password
docker run -d --name notifier-durci --read-only --tmpfs /tmp --cap-drop ALL --security-opt no-new-privileges \
  -v /tmp/smtp_password:/run/secrets/smtp_password:ro -p 127.0.0.1:5000:5000 campus-notifier:durci
sleep 3
curl -s http://127.0.0.1:5000/health
curl -s -X POST http://127.0.0.1:5000/notify -H 'Content-Type: application/json' -d '{"email":"etudiant@horizon.example"}'
docker rm -f notifier-durci; rm -f /tmp/smtp_password
```

> Résultat attendu : `{"smtp_configured":true,"status":"UP"}`, puis `{"status":"queued","to":"etudiant@horizon.example"}`.

> **❓ À toi de répondre**
> 1. Parmi les 13 exigences, lesquelles un **relecteur humain** aurait pu laisser passer, et lesquelles seule l'**exécution** de l'image permet de vérifier ? Qu'en déduis-tu sur ce qu'un pipeline doit contrôler ?
> 2. Une exigence de ce cahier des charges ne figure dans aucun outil standard : laquelle ? Comment l'intégrerais-tu quand même à ta politique ?

<details>
<summary><strong>💡 Indice : E12 est KO (le service ne démarre pas en lecture seule)</strong></summary>

Regarde le journal du conteneur de test : `docker run --rm --read-only --tmpfs /tmp --cap-drop ALL campus-notifier:durci` en avant-plan. Un `Permission denied` ou `Read-only file system` vient en général de Python qui essaie d'écrire des fichiers `.pyc` à côté du code : la variable `PYTHONDONTWRITEBYTECODE=1` l'en empêche.

</details>

---

## Exercice 2 — Définir la politique de scan d'images adaptée (livrable fil rouge Module 2) (≈ 15 min)

> **Ce que tu vas comprendre :** une politique « adaptée » ne fixe pas un seuil unique pour tout : elle classe les images selon leur exposition, choisit des contrôles différents pour le Dockerfile, l'image et le registre, et dit qui décide en cas d'exception. Une politique sans contrôle automatique n'est qu'une intention.

### Étape 1 — Compléter le gabarit de politique

**Objectif :** formaliser qui scanne quoi, quand, avec quel seuil selon la classe de l'image, et ce qui se passe en cas d'échec.

Crée le gabarit et **complète chaque section** en t'appuyant sur ce que tu as mesuré aux ateliers 02 et 03 et à l'exercice 1. Chaque règle doit correspondre à un contrôle vérifiable (une étape du pipeline, une commande, une revue planifiée) : c'est ce que l'exercice 3 mettra en œuvre.

```bash
cat > ~/campus-app/securite/POLITIQUE-ANALYSE-IMAGES.md << 'EOF'
# Politique de scan des images de conteneurs — campus-app

Version : 1.0 — Date : <date> — Propriétaire : <rôle> — Prochaine revue : <date>

## 1. Périmètre et classes d'images
| Classe | Images de campus-app | Exposition | Seuil bloquant |
| :--- | :--- | :--- | :--- |
| A — Exposée à Internet | campus-frontend | Trafic utilisateur direct | <ex. HIGH et CRITICAL corrigeables> |
| B — Interne, données personnelles | campus-backend, campus-notifier | <…> | <…> |
| C — Tierce (non construite par l'équipe) | postgres, <…> | <…> | <…> |
| D — Images de base autorisées | <python:3.12-slim, eclipse-temurin:21-jre-alpine…> | — | <…> |
- Registres autorisés : <…>   Registres interdits : <…>

## 2. Exigences de construction (Dockerfile)
| Exigence | Contrôle automatique | Réf. CIS |
| :--- | :--- | :--- |
| Image de base minimale et épinglée par digest | <…> | 4.2, 4.3 |
| Utilisateur non-root déclaré (`USER` numérique) | trivy config (DS002), hadolint | 4.1 |
| Aucun secret dans ENV/ARG/couches ; `.dockerignore` présent | <hadolint DL3064, trivy --scanners secret…> | 4.10 |
| `COPY` plutôt que `ADD` | <…> | 4.9 |
| <…> | <…> | <…> |

## 3. Moments d'analyse
| Moment | Outil / commande | Bloquant ? |
| :--- | :--- | :--- |
| Poste du développeur (avant commit) | <hadolint, trivy…> | Non |
| Pipeline, avant publication | <…> | <…> |
| Images déjà publiées (périodicité : <…>) | <…> | <…> |
| Avant déploiement en production | <…> | <…> |

## 4. Seuils de blocage (à décliner par classe, section 1)
| Constat | Correctif disponible | Décision | Délai de correction |
| :--- | :--- | :--- | :--- |
| Vulnérabilité CRITICAL | Oui | <…> | <…> |
| Vulnérabilité CRITICAL | Non | <…> | <…> |
| Vulnérabilité HIGH | Oui | <…> | <…> |
| Vulnérabilité dans un paquet de l'image de base (corrigée en amont, image non reconstruite) | Oui | <mise à jour dans l'image ? exception datée ?> | <…> |
| MEDIUM / LOW | — | <…> | <…> |
| Secret détecté | — | <…> | <révocation immédiate ?> |
| Erreur Hadolint / mauvaise configuration HIGH-CRITICAL (Dockerfile) | — | <…> | <…> |
| Avertissement Hadolint | — | <…> | <…> |

## 5. Exceptions
- Support : `.trivyignore` versionné, une entrée par CVE avec `exp:<AAAA-MM-JJ>` ; règles Hadolint ignorées dans `.hadolint.yaml`, chacune commentée.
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
- <ex. nombre d'exceptions actives, délai moyen de correction des CRITICAL, part des images épinglées par digest…>
EOF
```

> **💡 Pour t'aider :** relis tes mesures de l'atelier 03, exercice 2 (étapes 1 à 3), l'attaque de l'atelier 03, exercice 3, étape 3, les quatre moments de scan de l'atelier 04 (pull request, publication, rescan quotidien, Dependabot) et l'exercice 1 de cet atelier (notamment le cas d'une CVE dans un paquet de l'image de base). Ta politique doit expliquer pourquoi chacun de ces résultats est acceptable ou non, **selon la classe de l'image**.

> **❓ À toi de répondre**
> 1. Pourquoi `campus-frontend` (classe A) mérite-t-il un seuil plus strict que `campus-notifier` (classe B), alors que le notifier manipule des adresses e-mail ? Ton choix inverse se défendrait-il ?
> 2. Ta section 5 fixe une durée maximale d'exception. Que se passe-t-il concrètement dans le pipeline le lendemain de la date `exp:` d'une exception, et qui doit en être prévenu avant ?
> 3. Dans ta section 7, une même personne peut-elle à la fois corriger une CVE bloquante et approuver l'exception qui la contourne ? Pourquoi ?

<details>
<summary><strong>💡 Indice : par où commencer ?</strong></summary>

Remplis d'abord les cases que tu sais **déjà** contrôler : section 2 (Hadolint, DS002, digest), section 3 (les moments de scan mis en place à l'atelier 04 : pull request, publication, rescan quotidien), section 4 (CRITICAL avec correctif). Tu verras alors ce qui manque encore : seuils différents par classe, épinglage des actions par SHA, approbation des exceptions. L'exercice 3 fait appliquer les seuils par classe à la chaîne.

</details>

Ta politique sera versionnée et appliquée à la chaîne CI/CD de l'atelier 04 à l'exercice 3.

---


---

## Exercice 3 — Faire appliquer ta politique par la chaîne CI/CD (≈ 10 min)

> **Ce que tu vas comprendre :** une politique adaptée se traduit en paramètres de la chaîne : un seuil **par classe d'image**, et non un seuil unique codé en dur. Ton Dockerfile durci passe alors la porte que l'atelier 04 avait fermée.

### Étape 1 — Un seuil par classe dans le scan de pull request

**Objectif :** reporter les seuils de ta section 1 dans le workflow `scan-pr.yml` de l'atelier 04, ajouter le frontend, et faire passer au vert la pull request bloquée par le notifier.

Reclone ton dépôt de l'atelier 04 à part, place-toi sur la branche de la pull request, et apporte-y ton notifier durci :

```bash
export GH_USER=$(echo "<ton-compte-github>" | tr 'A-Z' 'a-z')
git clone https://github.com/$GH_USER/campus-app-securite.git ~/campus-app-securite
cd ~/campus-app-securite && git checkout ci/scan-pr
cp ~/campus-app/notifier/{Dockerfile,requirements.txt,.dockerignore} notifier/
git status --short notifier
```

Remplace la matrice du workflow par une matrice **par classe**, en recopiant les seuils de ta politique (section 1) dans les champs `________` :

```bash
cat > .github/workflows/scan-pr.yml << 'EOF'
name: Scan des images (pull request)

on:
  pull_request:
    branches: [main]
    paths: ["backend/**", "frontend/**", "notifier/**", ".trivyignore", ".github/workflows/scan-pr.yml"]

permissions:
  contents: read

env:
  TRIVY_IMAGE: aquasec/trivy:0.76.2
  HADOLINT_IMAGE: hadolint/hadolint:v2.15.1

jobs:
  scan:
    runs-on: ubuntu-24.04
    strategy:
      fail-fast: false
      matrix:
        include:
          - composant: frontend
            classe: A                  # exposée à Internet
            seuil: ________            # ex. HIGH,CRITICAL
          - composant: backend
            classe: B
            seuil: ________
          - composant: notifier
            classe: B
            seuil: ________
    steps:
      - name: Récupérer le code de la pull request
        uses: actions/checkout@v4.2.2

      - name: Linter le Dockerfile
        run: docker run --rm -i "$HADOLINT_IMAGE" hadolint --failure-threshold error - < ${{ matrix.composant }}/Dockerfile

      - name: Construire l'image
        run: docker build -t "pr-${{ matrix.composant }}:${{ github.sha }}" ${{ matrix.composant }}

      - name: Scanner l'image au seuil de sa classe
        run: |
          docker save "pr-${{ matrix.composant }}:${{ github.sha }}" -o image.tar
          set +e
          docker run --rm -v "$PWD:/src:ro" -w /src -v "$HOME/.cache/trivy:/root/.cache/trivy" "$TRIVY_IMAGE" \
            image --input image.tar --scanners vuln,secret --severity "${{ matrix.seuil }}" --ignore-unfixed \
            --exit-code 1 --format table > rapport.txt
          code=$?
          set -e
          { echo "### ${{ matrix.composant }} (classe ${{ matrix.classe }}, seuil ${{ matrix.seuil }}) : $([ $code -eq 0 ] && echo 'conforme' || echo 'BLOQUÉ')"; echo '```'; head -c 60000 rapport.txt; echo '```'; } >> "$GITHUB_STEP_SUMMARY"
          exit $code
EOF
nano .github/workflows/scan-pr.yml      # remplace les trois ________ par les seuils de ta politique
git add notifier .github/workflows/scan-pr.yml
git commit -m "notifier durci ; scan des pull requests avec un seuil par classe (politique)"
git push
```

Retourne sur la pull request : les vérifications se relancent.

> Résultat attendu : `scan (notifier, …)` passe au **vert** ; `scan (backend, …)` reste vert ; le résultat de `scan (frontend, …)` dépend du seuil que ta politique fixe pour la classe A. S'il est rouge, ce n'est pas un échec de l'exercice : c'est ta politique qui parle. Applique alors ta section 4 (mise à jour de l'image de base ou exception datée dans `.trivyignore`), puis fusionne la pull request quand tout est vert.

> **❓ À toi de répondre**
> 1. Le frontend (classe A) est-il bloqué avec ton seuil ? Quelle décision ta politique prévoit-elle, qui la prend, et quelle trace en reste-t-il dans le dépôt ?
> 2. La porte de publication de l'atelier 04 (`image-backend.yml`) et le rescan quotidien utilisent encore un seuil codé en dur. Que faudrait-il modifier pour qu'ils appliquent eux aussi le seuil de la classe de chaque image ?

<details>
<summary><strong>💡 Indice : tu n'as pas fait l'atelier 04 (pas de dépôt ni de pull request)</strong></summary>

Applique ta politique **localement**, avec les mêmes commandes que la chaîne : pour chaque image, `trivy image --scanners vuln,secret --severity <seuil de sa classe> --ignore-unfixed --exit-code 1 <image>` et `docker run --rm -i hadolint/hadolint:v2.15.1 hadolint --failure-threshold error - < <composant>/Dockerfile`. Construis d'abord le frontend et le notifier (`docker build -t campus-frontend:local ~/campus-app/frontend`). Note les verdicts dans `notes-atelier.md` : ce sont ceux qu'afficherait la pull request.

</details>

---

## Et pour l'atelier suivant ?

Cet atelier clôt le Module 2 et le travail Docker de la journée. L'[atelier 06](../../02-S%C3%A9curit%C3%A9%20Kubernetes/Atelier-06-Acces-Cluster-API-RBAC/README.md) (Module 3) passe sur le cluster Kubernetes de l'atelier 00 et déploie campus-app depuis des images publiques : il repart de son propre `scripts/starter/` et ne dépend pas de ta pile Docker locale. Garde tes livrables `securite/RISQUES.md` et `securite/POLITIQUE-ANALYSE-IMAGES.md` (copie-les aussi dans ton dépôt `campus-app-securite`) : la colonne « Risques qui relèvent de Kubernetes » est reprise aux Modules 3 et 4, et le plan de durcissement du Module 5 repart de `RISQUES.md`.

## Nettoyage

Fin du travail Docker : nettoie tout ce que les ateliers 01 à 05 ont créé sur l'EC2.

```bash
cd ~/campus-app
docker compose -f docker-compose.securise.yml down -v 2>/dev/null || true
docker compose -f docker-compose.local.yml down -v 2>/dev/null || true
docker rm -f backend-durci notifier-durci verif-notifier 2>/dev/null || true
docker rmi campus-backend:fuite campus-notifier:origine campus-notifier:durci regaieg/campus:backend-1.0.0 2>/dev/null || true
docker image prune -f
rm -rf /tmp/fuite /tmp/df-orig /tmp/id-avant /tmp/smtp_password
docker logout ghcr.io 2>/dev/null || true
git credential-cache exit 2>/dev/null || true
```

Puis, sur GitHub : **désactive le workflow de rescan quotidien** (**Actions → Rescan quotidien… → Disable workflow**) s'il ne doit pas continuer après la formation, **révoque les jetons** de la journée (`ghcr-atelier03` et le jeton fine-grained), et supprime le dépôt `campus-app-securite` et le package `campus-backend` si tu n'en as plus besoin. Garde `~/campus-app/securite/` (livrables) : les Modules 3 à 5 s'en servent.

---

## Ce qui vient de se passer

Tu es parti d'une pile qui fonctionnait parfaitement et qui offrait pourtant à un attaquant un compte root, un shell, un gestionnaire de paquets, une base joignable avec un mot de passe trivial et des images au contenu imprévisible. Tu as d'abord **nommé ces risques avec des preuves** (atelier 01), puis tu les as fermés couche par couche, pas à pas : l'image et l'exécution (atelier 02), les secrets, les dépendances et la publication (atelier 03), puis une chaîne qui scanne les images à chaque étape de leur vie, jusqu'en production (atelier 04). Dans cet atelier fil rouge, tu as montré que tu sais le refaire **seul**, sur un Dockerfile inconnu, avec une preuve chiffrée (13 exigences au vert, une image près de dix fois plus légère), et tu as écrit la **politique de scan adaptée** qui donne ses seuils à cette chaîne.

## Points clés

- Durcir un Dockerfile, c'est satisfaire une liste d'exigences **vérifiables** : base minimale épinglée par digest, `COPY` seulement, multi-étapes, utilisateur non-root, aucun secret ni outil superflu, `HEALTHCHECK`, exécution en lecture seule.
- Un linter (Hadolint) lit le **texte** du Dockerfile, un scanner (Trivy) analyse l'**image construite** : les deux voient des problèmes différents, une politique s'appuie sur les deux.
- Une politique de scan **adaptée** classe les images selon leur exposition, fixe un seuil par classe, et encadre les exceptions (justification, mesure compensatoire, approbateur, date d'expiration).
- Une politique sans contrôle automatique n'est qu'une intention : ses seuils deviennent des paramètres de la chaîne CI/CD.

## Pour aller plus loin (hors programme)

- **Image distroless** : remplace la base d'exécution du notifier par `gcr.io/distroless/python3-debian12:nonroot` (épinglée par digest) et compare taille, CVE et outils présents ; adapte le `HEALTHCHECK`.
- **Signer l'image publiée avec Cosign** (mode *keyless* dans GitHub Actions) : la signature prouve **qui** a construit l'image ; le digest prouve **quoi**.
- **Seuils centralisés** : range les seuils par classe dans un fichier versionné (`securite/seuils.yml`) lu par tous les workflows, pour qu'une modification de la politique s'applique partout en un seul commit.
- **Audit de l'hôte Docker** : *Docker Bench for Security* confronte la configuration du démon et des conteneurs au CIS Docker Benchmark (repris au Module 5).

## Questions de réflexion

1. Ton backend durci tourne en UID 10001 avec `--cap-drop ALL`. Quelle classe d'attaque reste possible malgré tout, et quelle mesure du programme (Modules 3 à 5) la réduirait ?
2. Ton équipe veut garder `curl` dans l'image « pour déboguer en production ». Quels arguments opposes-tu, et quelle alternative proposes-tu ?
3. La porte de sécurité bloque une mise en production urgente à cause d'une CVE CRITICAL sans correctif. Qui décide, sur quels critères, et quelle trace doit rester ?
4. Pourquoi une image qui passe le scan aujourd'hui peut-elle être bloquante dans un mois sans qu'aucune ligne de code n'ait changé ? Quel maillon de la chaîne de l'atelier 04 le détecte, et que prévoit ta politique ?
5. Parmi les risques de ton `RISQUES.md`, lesquels ne peuvent pas être corrigés au niveau Docker et devront l'être dans Kubernetes ?

## Critères de validation

- [ ] `verifier-dockerfile.sh ~/campus-app/notifier/Dockerfile campus-notifier:durci` affiche `13 OK, 0 KO` ; l'image d'origine affichait `0 OK, 13 KO`.
- [ ] Le service `campus-notifier` durci démarre en lecture seule, sans capabilities, avec son mot de passe SMTP fourni à l'exécution, et `/health` répond `UP`.
- [ ] `~/campus-app/securite/POLITIQUE-ANALYSE-IMAGES.md` est complété : classes d'images et seuils associés, moments d'analyse, exceptions avec expiration, responsabilités, action en cas d'échec.
- [ ] `scan-pr.yml` applique un seuil par classe ; la pull request `ci/scan-pr` affiche `scan (notifier, …)` au vert (ou, sans dépôt, les verdicts locaux sont notés pour chaque image).
- [ ] Les jetons GitHub de la journée sont révoqués et le rescan quotidien est désactivé s'il ne doit pas continuer.
