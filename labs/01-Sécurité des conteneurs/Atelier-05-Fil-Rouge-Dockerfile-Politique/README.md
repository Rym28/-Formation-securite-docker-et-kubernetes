# Atelier 05 — Atelier fil rouge : durcir un Dockerfile existant et définir une politique de scan d'images adaptée

**Objectifs pédagogiques**

- durcir **seul** un Dockerfile que tu découvres, à partir d'un cahier des charges, et prouver sa conformité ;
- définir une politique de scan **adaptée** : un seuil par classe d'image, des moments d'analyse, des exceptions datées, des responsabilités ;
- faire appliquer cette politique par la chaîne CI/CD de l'atelier 04.

**Le contexte.** La chaîne de l'atelier 04 a bloqué une pull request : le Dockerfile du nouveau composant **`campus-notifier`** (Python/Flask), livré à la va-vite. Cette fois, personne ne te donne les commandes : tu as un **cahier des charges** et un script d'auto-évaluation.

> **🖥️ Où taper les commandes ?**
> Sur **ton poste** : **PowerShell** sous Windows, **Terminal** sous macOS ou Linux, Docker Desktop démarré. Quand une commande diffère, elle est donnée en deux variantes.
>
> **Mode d'emploi.** L'exercice 1 se fait en **autonomie** (seul ou en binôme). Les indices renvoient vers l'atelier où la notion a été pratiquée, sans donner la solution. Réponds aux questions pendant les builds et les scans, dans `securite/notes-atelier.md`.

---

## Étape 0 — Préparer l'environnement

▶️ **À faire :** prépare ton poste en trois gestes :

1. Démarre **Docker Desktop**.
2. Dans un terminal, place-toi à la racine de ton clone du dépôt de formation (`formation`).
3. Lance les deux scripts du starter :

**Windows (PowerShell)**

```powershell
# Aller dans le dossier de l'atelier (depuis la racine du dépôt de formation)
cd "labs\01-Sécurité des conteneurs\Atelier-05-Fil-Rouge-Dockerfile-Politique"
# Vérifier les outils, installer Trivy et GitHub CLI (gh)
.\scripts\starter\01-installer-prerequis.ps1
# Recréer le point de départ de l'atelier dans ~/campus-app
.\scripts\starter\02-preparer-environnement.ps1
```

**Linux / macOS (Bash)**

```bash
# Aller dans le dossier de l'atelier (depuis la racine du dépôt de formation)
cd "labs/01-Sécurité des conteneurs/Atelier-05-Fil-Rouge-Dockerfile-Politique"
# Vérifier les outils, installer Trivy et GitHub CLI (gh)
bash scripts/starter/01-installer-prerequis.sh
# Rendre les outils installés visibles dans ce terminal
export PATH="$HOME/.formation-securite/bin:$PATH"
# Recréer le point de départ de l'atelier dans ~/campus-app
bash scripts/starter/02-preparer-environnement.sh
```

**Résultat attendu :** `==> Environnement prêt pour l'atelier 05`.

▶️ **À faire :** reste dans le dossier de l'atelier (le script d'auto-évaluation `scripts/verifier-dockerfile` s'y trouve), et ouvre `~/campus-app` dans **VS Code**. Le starter y a déposé :

| Fichier | Rôle | Exercice |
| :--- | :--- | :--- |
| `notifier/` | Le composant tel que livré, **à durcir** | 1 |
| `securite/origine/Dockerfile.notifier` | Son Dockerfile d'origine, pour comparer | 1 |
| `securite/POLITIQUE-ANALYSE-IMAGES.md` | Gabarit de la politique, **à compléter** | 2 |
| `securite/ci/scan-pr-classes.yml` | Scan de pull request par classe, **à compléter** | 3 |

> Ton dépôt Git de l'atelier 04 n'est pas perdu : il est sur GitHub (et dans `~/campus-app.sauvegarde-<date>/.git`). L'exercice 3 le reclone à part.

---

## Exercice 1 — Durcir en autonomie le Dockerfile de campus-notifier

### Étape 1 — Inspecter et mesurer le Dockerfile livré

▶️ **À faire :** ouvre `notifier/Dockerfile`, `notifier/requirements.txt` et `notifier/app.py` dans VS Code.

> **⭐ 🕵️ Enquête — relis ce Dockerfile livré à la va-vite**
> 1. Relève dans le Dockerfile tout ce qui contredit les ateliers 02 et 03 (image de base, `ADD`, utilisateur, secret, outils installés, ports).
> 2. Dans `app.py`, comment l'application lit-elle le mot de passe SMTP ? Quelles deux sources accepte-t-elle ?

▶️ **À faire :** ouvre aussi le script d'auto-évaluation `scripts/verifier-dockerfile.sh` (dans le dossier de l'atelier) et repère ses trois groupes d'exigences.

▶️ **À faire :** construis l'image livrée, puis fais-la analyser par Hadolint et par Trivy :

> **🔮 Ton pari** — combien de vulnérabilités HIGH ou CRITICAL Trivy va-t-il trouver dans l'image livrée : une dizaine, une cinquantaine, ou environ 200 ?

**Windows (PowerShell)**

```powershell
# Construire l'image telle que livrée
docker build -t campus-notifier:origine $HOME/campus-app/notifier
# Hadolint lit le TEXTE du Dockerfile (envoyé sur son entrée standard)
Get-Content ~/campus-app/notifier/Dockerfile | docker run --rm -i hadolint/hadolint:v2.15.1 hadolint -
# Trivy analyse l'IMAGE construite : ligne de total des vulnérabilités HIGH/CRITICAL
trivy image --quiet --scanners vuln --severity HIGH,CRITICAL campus-notifier:origine | Select-String '^Total'
# Taille de l'image
docker images campus-notifier:origine
```

**Linux / macOS (Bash)**

```bash
# Construire l'image telle que livrée
docker build -t campus-notifier:origine $HOME/campus-app/notifier
# Hadolint lit le TEXTE du Dockerfile (envoyé sur son entrée standard)
docker run --rm -i hadolint/hadolint:v2.15.1 hadolint - < ~/campus-app/notifier/Dockerfile
# Trivy analyse l'IMAGE construite : ligne de total des vulnérabilités HIGH/CRITICAL
trivy image --quiet --scanners vuln --severity HIGH,CRITICAL campus-notifier:origine | grep '^Total'
# Taille de l'image
docker images campus-notifier:origine
```

▶️ **À faire :** lance enfin l'auto-évaluation sur l'image d'origine :

**Windows (PowerShell)**

```powershell
# Auto-évaluation : 13 exigences (lancée par Git Bash)
.\scripts\verifier-dockerfile.ps1 ~\campus-app\notifier\Dockerfile campus-notifier:origine
```

**Linux / macOS (Bash)**

```bash
# Auto-évaluation : 13 exigences
bash scripts/verifier-dockerfile.sh ~/campus-app/notifier/Dockerfile campus-notifier:origine
```

**Résultat attendu :** Hadolint signale 8 problèmes (dont `DL3020` sur `ADD` et `DL3064` sur le mot de passe dans `ENV`), Trivy compte environ 200 vulnérabilités, l'image pèse plus de 1,5 Go, et l'auto-évaluation affiche `0 OK, 13 KO`.

> **⭐ 🕵️ Enquête**
> 1. Hadolint et Trivy ne voient pas les mêmes problèmes. Cite un problème que seul l'un des deux peut voir.

### Étape 2 — Durcir le Dockerfile selon le cahier des charges

▶️ **À faire :** réécris dans VS Code `notifier/Dockerfile`, `notifier/requirements.txt` et un nouveau `notifier/.dockerignore`, pour satisfaire les 13 exigences :

| N° | Exigence | Déjà pratiqué à |
| :--- | :--- | :--- |
| E1 | Toutes les images de base (`FROM`) épinglées **par digest** | Atelier 02 |
| E2 | Aucune instruction `ADD`, et un `.dockerignore` | Atelier 02 |
| E3 | Hadolint ne signale **aucun avertissement ni erreur** | Étape 1 |
| E4 | Utilisateur dédié **non-root**, `USER` numérique | Atelier 02 |
| E5 | Aucun secret dans les variables d'environnement de l'image | Atelier 03 |
| E6 | Aucun secret dans l'historique des couches | Atelier 03 |
| E7 | Aucun outil d'attaque ou de compilation (`curl`, `wget`, `nc`, `vim`, `gcc`) | Atelier 02 (multi-étapes) |
| E8 | Seul le port `5000` est exposé | Atelier 01 |
| E9 | Un `HEALTHCHECK` (sans `curl` ni `wget`) | Atelier 02 |
| E10 | Image finale de moins de 300 Mo | Atelier 02 |
| E11 | Aucune vulnérabilité HIGH ou CRITICAL **corrigeable** | Atelier 03 |
| E12 | Démarre en **lecture seule**, sans capabilities, et `/health` répond `UP` | Atelier 02 |
| E13 | Le processus tourne sous un UID différent de 0 | Atelier 02 |

Le mot de passe SMTP ne disparaît pas : il sera fourni **à l'exécution** (`/run/secrets/smtp_password`), comme à l'atelier 03.

▶️ **À faire :** construis ta version durcie autant de fois que nécessaire :

```bash
# Construire l'image durcie
docker build -t campus-notifier:durci $HOME/campus-app/notifier
```

<details>
<summary><strong>💡 Indice : quelle image de base, et comment l'épingler ?</strong></summary>

Une variante **`slim`** d'une version précise (`python:3.12-slim`) remplace `python:latest`. Récupère son digest comme à l'atelier 02 : `docker pull python:3.12-slim`, puis `docker image inspect python:3.12-slim --format '{{index .RepoDigests 0}}'`.

</details>

<details>
<summary><strong>💡 Indice : E7 — installer les dépendances sans garder les outils</strong></summary>

Une étape `AS build` installe les dépendances dans un dossier à part (`pip install --no-cache-dir --prefix=/install -r requirements.txt`). L'étape finale repart de l'image `slim` et ne copie que ce dossier (`COPY --from=build /install /usr/local`) et `app.py`.

</details>

<details>
<summary><strong>💡 Indice : E9 — un HEALTHCHECK sans curl</strong></summary>

L'image contient Python : une ligne de Python suffit pour appeler `http://127.0.0.1:5000/health`, en forme JSON (`CMD ["python", "-c", "…"]`).

</details>

<details>
<summary><strong>💡 Indice : E11 reste KO alors que tes dépendances sont à jour</strong></summary>

Lis le rapport : `trivy image --scanners vuln --severity HIGH,CRITICAL --ignore-unfixed campus-notifier:durci`. Si la vulnérabilité vient d'un **paquet Debian de l'image de base**, deux options : appliquer les correctifs du système dans l'image (`apt-get update && apt-get upgrade -y --no-install-recommends`, puis suppression de `/var/lib/apt/lists/*`), ou documenter une **exception datée**. Ta politique (exercice 2) doit trancher : note ton raisonnement.

</details>

<details>
<summary><strong>💡 Indice : E12 est KO (le service ne démarre pas en lecture seule)</strong></summary>

Lance l'image au premier plan pour lire son erreur : `docker run --rm --read-only --tmpfs /tmp --cap-drop ALL campus-notifier:durci`. Un `Read-only file system` vient souvent des fichiers `.pyc` : `ENV PYTHONDONTWRITEBYTECODE=1` l'évite.

</details>

### Étape 3 — Prouver la conformité

▶️ **À faire :** rejoue l'auto-évaluation sur ton image durcie, jusqu'à obtenir 13 `OK` :

> **🔮 Ton pari** — l'image d'origine pèse plus de 1,5 Go. Combien pèsera ta version durcie ?

**Windows (PowerShell)**

```powershell
# Auto-évaluation de l'image durcie
.\scripts\verifier-dockerfile.ps1 ~\campus-app\notifier\Dockerfile campus-notifier:durci
# Comparer la taille des deux images
docker images campus-notifier
```

**Linux / macOS (Bash)**

```bash
# Auto-évaluation de l'image durcie
bash scripts/verifier-dockerfile.sh ~/campus-app/notifier/Dockerfile campus-notifier:durci
# Comparer la taille des deux images
docker images campus-notifier
```

**Résultat attendu :** `13 OK, 0 KO`, et une image de moins de 200 Mo contre plus de 1,5 Go à l'origine.

▶️ **À faire :** lance enfin le service comme en production, avec son secret fourni à l'exécution :

1. Dans VS Code, crée le fichier `~/campus-app/secrets/smtp_password` contenant `secret-de-demo`.
2. Lance le conteneur restreint, puis teste-le :

**Windows (PowerShell)**

```powershell
# Lancer le notifier en lecture seule, sans capabilities, avec le secret monté en lecture seule
docker run -d --name notifier-durci --read-only --tmpfs /tmp --cap-drop ALL --security-opt no-new-privileges -v "$HOME/campus-app/secrets/smtp_password:/run/secrets/smtp_password:ro" -p 127.0.0.1:5000:5000 campus-notifier:durci
# Santé du service (attendu : smtp_configured true, status UP)
curl.exe -s http://127.0.0.1:5000/health
# Supprimer le conteneur de test
docker rm -f notifier-durci
```

**Linux / macOS (Bash)**

```bash
# Lancer le notifier en lecture seule, sans capabilities, avec le secret monté en lecture seule
docker run -d --name notifier-durci --read-only --tmpfs /tmp --cap-drop ALL --security-opt no-new-privileges -v "$HOME/campus-app/secrets/smtp_password:/run/secrets/smtp_password:ro" -p 127.0.0.1:5000:5000 campus-notifier:durci
# Santé du service (attendu : smtp_configured true, status UP)
curl -s http://127.0.0.1:5000/health
# Supprimer le conteneur de test
docker rm -f notifier-durci
```

**Résultat attendu :** `{"smtp_configured":true,"status":"UP"}`.

> **⭐ 🕵️ Enquête — reprends le tableau des 13 exigences**
> 1. Parmi les 13 exigences, lesquelles un **relecteur humain** aurait pu laisser passer, et lesquelles seule l'**exécution** permet de vérifier ? Qu'en déduis-tu pour un pipeline ?
> 2. Une exigence ne figure dans aucun outil standard : laquelle ? Comment l'intégrerais-tu quand même à ta politique ?

<details>
<summary>💬 Pour aller plus loin : 2 questions d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)* — le script vérifie 13 exigences en trois groupes : lesquels ? Quelles exigences demandent de **lancer** l'image pour être vérifiées ?

> **🎭 Dans la peau de l'attaquant** *(étape 1)* — tu viens de récupérer l'image sur un registre.
> 2. Le mot de passe SMTP est « factice ». Avec une commande de l'atelier 03, montre que tu peux le lire.

</details>

---

## Exercice 2 — Définir la politique de scan adaptée

▶️ **À faire :** ouvre `securite/POLITIQUE-ANALYSE-IMAGES.md` dans VS Code et parcours ses 9 sections.

> **⭐ 💥 Et si… on fixait un seuil unique pour toutes les images ?** Pourquoi la section 1 classe-t-elle les images (A, B, C, D) avant de fixer des seuils ? Que perdrait-on avec ce seuil unique ?

▶️ **À faire :** complète **chaque section**. Chaque règle doit correspondre à un contrôle vérifiable : une étape du pipeline, une commande, une revue planifiée. Appuie-toi sur tes mesures :
- atelier 03 : seuil, exceptions datées, tag réécrit ;
- atelier 04 : les quatre moments de scan ;
- exercice 1 : le cas d'une CVE dans un paquet de l'image de base.

> **⭐ ⚖️ Tu tranches** — 3. Une même personne peut-elle corriger une CVE bloquante **et** approuver l'exception qui la contourne ?
> A) oui, c'est elle qui connaît le mieux le sujet · B) non : celui qui contourne ne valide pas son propre contournement · C) oui, si la mise en production est urgente

<details>
<summary><strong>💡 Indice : par où commencer ?</strong></summary>

Remplis d'abord ce que tu sais **déjà** contrôler : section 2 (Hadolint, DS-0002, digest), section 3 (les moments de l'atelier 04), section 4 (CRITICAL avec correctif). Tu verras alors ce qui manque : seuils par classe, épinglage des actions par SHA, approbation des exceptions.

</details>

<details>
<summary>💬 Pour aller plus loin : 2 questions d'approfondissement</summary>

> **🪤 Question piège**
> 1. Pourquoi `campus-frontend` (classe A) mérite-t-il un seuil plus strict que `campus-notifier` (classe B), alors que le notifier manipule des adresses e-mail ?

> **💥 Et si… une exception expirait cette nuit ?**
> 2. Que se passe-t-il dans le pipeline le lendemain de la date `exp:` d'une exception ? Qui doit être prévenu avant ?

</details>

---

## Exercice 3 — Faire appliquer ta politique par la chaîne CI/CD

▶️ **À faire :** ouvre `securite/ci/scan-pr-classes.yml` dans VS Code et compare-le au `scan-pr.yml` de l'atelier 04.

> **⭐ 🕵️ Enquête** — qu'est-ce qui change dans la `matrix` ? Comment le seuil de chaque classe arrive-t-il jusqu'à la commande Trivy ?

▶️ **À faire :** remplace les trois `________` par les seuils de ta section 1 (par exemple `HIGH,CRITICAL`), puis enregistre.

▶️ **À faire :** reclone à part ton dépôt de l'atelier 04, place-toi sur la branche de la pull request bloquée, et apportes-y ton notifier durci et le nouveau workflow :

```bash
# Cloner ton dépôt de l'atelier 04 dans ~/campus-app-securite
gh repo clone campus-app-securite $HOME/campus-app-securite
# Aller dans le clone, sur la branche de la pull request bloquée
cd ~/campus-app-securite
# Se placer sur la branche de la pull request bloquée
git checkout ci/scan-pr
# Apporter le notifier durci (Dockerfile, dépendances, .dockerignore)
cp $HOME/campus-app/notifier/Dockerfile notifier/
# Copier les dépendances corrigées du notifier
cp $HOME/campus-app/notifier/requirements.txt notifier/
# Copier le .dockerignore du notifier
cp $HOME/campus-app/notifier/.dockerignore notifier/
# Remplacer le scan de pull request par la version « un seuil par classe »
cp $HOME/campus-app/securite/ci/scan-pr-classes.yml .github/workflows/scan-pr.yml
# Commiter et pousser : les vérifications de la pull request se relancent
git add notifier .github/workflows/scan-pr.yml
# Enregistrer les modifications dans un commit
git commit -m "notifier durci ; scan des pull requests avec un seuil par classe (politique)"
# Pousser sur GitHub (le pipeline démarre)
git push
# Suivre les vérifications
gh pr checks --watch
```

**Résultat attendu :** `scan (notifier, …)` passe au **vert**, `scan (backend, …)` reste vert. Le verdict de `scan (frontend, …)` dépend du seuil de ta classe A. S'il est rouge, ce n'est pas un échec : c'est ta politique qui parle. Applique ta section 4, puis fusionne quand tout est vert.

> **⭐ 🕵️ Enquête — lis le verdict de ta pull request, puis tes workflows**
> 1. Le frontend (classe A) est-il bloqué avec ton seuil ? Quelle décision ta politique prévoit-elle, qui la prend, et quelle trace en reste-t-il ?
> 2. La porte de publication et le rescan quotidien de l'atelier 04 utilisent encore un seuil codé en dur. Que faudrait-il modifier ?

<details>
<summary><strong>💡 Indice : tu n'as pas fait l'atelier 04</strong></summary>

Applique ta politique **localement**, avec les commandes de la chaîne : pour chaque image, `trivy image --scanners vuln,secret --severity <seuil de sa classe> --ignore-unfixed --exit-code 1 <image>`, et Hadolint sur son Dockerfile. Construis d'abord le frontend (`docker build -t campus-frontend:local $HOME/campus-app/frontend`). Note les verdicts.

</details>

---

## Ce qui vient de se passer

Tu es parti d'une pile qui fonctionnait parfaitement, mais qui offrait à un attaquant un compte root, un shell, une base joignable et des images imprévisibles. Tu as **nommé ces risques avec des preuves** (atelier 01), puis tu les as fermés pas à pas : l'image et l'exécution (02), les secrets, les dépendances et la publication (03), puis une chaîne qui scanne les images à chaque étape de leur vie (04). Ici, tu as montré que tu sais le refaire **seul**, sur un Dockerfile inconnu, et tu as écrit la **politique** qui donne ses seuils à la chaîne.

## Points clés

- Durcir un Dockerfile, c'est satisfaire une liste d'exigences **vérifiables**.
- Hadolint lit le **texte** du Dockerfile, Trivy analyse l'**image construite** : une politique s'appuie sur les deux.
- Une politique **adaptée** classe les images selon leur exposition et fixe un seuil par classe.
- Une politique sans contrôle automatique n'est qu'une intention : ses seuils deviennent des paramètres de la chaîne.

## 🧠 Quiz de fin de module 2

1. Atelier 02 : tu lances `docker run --rm --cap-drop ALL alpine:3.20 sh -c 'echo secret > /f && chmod 000 /f && cat /f'`. Que s'affiche-t-il ?
   A) `secret`, car le conteneur tourne en root · B) une erreur à la création de `/f`, car le conteneur n'a plus aucun droit d'écriture · C) `Permission denied`, car root sans capability ne contourne plus les permissions du fichier
2. Pourquoi les `FROM` des Dockerfiles durcis de campus-app sont-ils épinglés par digest (`@sha256:…`) plutôt que par tag ?
   A) le digest désigne un contenu exact, alors qu'un tag peut être réécrit · B) une image épinglée par digest se télécharge plus vite · C) Docker refuse les tags dans un build multi-étapes
3. Atelier 03 : le Dockerfile de la fuite écrit un jeton dans un fichier, puis le supprime par un `rm` dans une instruction suivante. Où en est le jeton ?
   A) il a disparu de l'image, puisque le fichier est supprimé · B) il reste lisible dans une couche de l'image, par exemple dans l'archive de `docker save` · C) il n'existe que dans le cache de build, jamais dans l'image publiée
4. Une CVE est listée dans `.trivyignore` avec `exp:` à une date passée depuis hier. Que fait la porte de sécurité au prochain scan ?
   A) elle continue d'ignorer la CVE, puisqu'elle figure dans le fichier · B) elle supprime la ligne expirée du `.trivyignore` · C) elle tient de nouveau compte de la CVE, qui redevient bloquante
5. Atelier 04 : dans la pull request, `scan (notifier)` échoue dès « Linter le Dockerfile », avant même le build. Pourquoi ?
   A) Hadolint lit le texte du Dockerfile et refuse son `ADD` (`DL3020`) · B) Trivy a trouvé environ 200 vulnérabilités dans l'image · C) le build exige des images de base épinglées par digest

## Critères de validation

- [ ] L'auto-évaluation affiche `13 OK, 0 KO` sur `campus-notifier:durci`, et `0 OK, 13 KO` sur l'image d'origine.
- [ ] Le notifier durci démarre en lecture seule, sans capabilities, avec son secret monté, et `/health` répond `UP`.
- [ ] `securite/POLITIQUE-ANALYSE-IMAGES.md` est complété : classes et seuils, moments d'analyse, exceptions avec expiration, responsabilités, action en cas d'échec.
- [ ] `scan-pr.yml` applique un seuil par classe, et `scan (notifier, …)` est vert (ou, sans dépôt, les verdicts locaux sont notés).

## Questions de réflexion

1. Ton backend tourne en UID 10001 avec `--cap-drop ALL`. Quelle classe d'attaque reste possible, et quelle mesure des Modules 3 à 5 la réduirait ?
2. Ton équipe veut garder `curl` dans l'image « pour déboguer en production ». Que réponds-tu, et quelle alternative proposes-tu ?
3. La porte bloque une mise en production urgente à cause d'une CVE CRITICAL sans correctif. Qui décide, sur quels critères, et quelle trace doit rester ?
4. Pourquoi une image conforme aujourd'hui peut-elle être bloquée dans un mois, sans changement de code ? Quel maillon le détecte ?

## Et après ?

Cet atelier clôt le travail Docker. L'[atelier 06](../../02-S%C3%A9curit%C3%A9%20Kubernetes/Atelier-06-Acces-Cluster-API-RBAC/README.md) (Module 3) passe sur le cluster Kubernetes de l'atelier 00, piloté depuis ton poste. Garde `securite/RISQUES.md` et `securite/POLITIQUE-ANALYSE-IMAGES.md` : le plan de durcissement du Module 5 en repart.

<details>
<summary><strong>Nettoyage de fin du travail Docker</strong></summary>

```bash
# Aller dans ta copie de l'application
cd ~/campus-app
# Arrêter les piles et supprimer leurs volumes
docker compose -f docker-compose.securise.yml down -v
# Arrêter la pile d'origine et supprimer ses volumes
docker compose -f docker-compose.local.yml down -v
# Supprimer les images de démonstration des ateliers 01 à 05
docker rmi campus-backend:fuite campus-notifier:origine campus-notifier:durci regaieg/campus:backend-1.0.0
# Supprimer les images inutilisées
docker image prune -f
# Effacer tes identifiants GHCR
docker logout ghcr.io
```

Sur GitHub : désactive le rescan quotidien (`gh workflow disable rescan-production.yml`, depuis `~/campus-app-securite`) s'il ne doit pas continuer, et supprime le dépôt `campus-app-securite` et le package `campus-backend` si tu n'en as plus besoin.

</details>

## Pour aller plus loin (hors programme)

- **Image distroless** : `gcr.io/distroless/python3-debian12:nonroot` comme base d'exécution du notifier ; compare taille, CVE et outils.
- **Signer l'image avec Cosign** (mode *keyless* dans GitHub Actions) : la signature prouve **qui** a construit, le digest prouve **quoi**.
- **Seuils centralisés** dans un fichier versionné (`securite/seuils.yml`) lu par tous les workflows.
