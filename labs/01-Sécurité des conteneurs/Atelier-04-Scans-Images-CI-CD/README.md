# Atelier 04 — Intégrer les scans d'images dans la chaîne CI/CD pour limiter les vulnérabilités en production

**Objectifs pédagogiques**

- écrire un pipeline GitHub Actions build → analyse → scan bloquant → publication par digest, sans jeton personnel ;
- prouver par un rejet constaté que le pipeline bloque une régression ;
- scanner chaque pull request, rescanner chaque jour les images en production, et faire proposer les correctifs par Dependabot.

**La règle :** une image est scannée à chaque étape de sa vie (pull request, publication, production), pas une seule fois au build.

**Point de départ :** l'image backend est durcie, les secrets sont hors de l'image et les dépendances sont corrigées (atelier 03). Mais tout reste manuel, et personne ne surveille les images déjà en production.

> **🖥️ Où taper les commandes ?**
> Sur **ton poste** : **PowerShell** sous Windows, **Terminal** sous macOS ou Linux. Les commandes `git` et `gh` sont les mêmes partout. GitHub Actions est asynchrone : lance une exécution, réponds aux questions pendant qu'elle tourne (2 à 4 min), puis reviens à l'onglet **Actions**.

---

## Étape 0 — Préparer l'environnement

▶️ **À faire :** prépare ton poste et ta copie de l'application, en quatre temps :

1. Démarre **Docker Desktop**.
2. Dans un terminal, place-toi à la racine de ton clone du dépôt de formation (`formation`).
3. Lance les deux scripts du starter :

**Windows (PowerShell)**

```powershell
# Aller dans le dossier de l'atelier (depuis la racine du dépôt de formation)
cd "labs\01-Sécurité des conteneurs\Atelier-04-Scans-Images-CI-CD"
# Vérifier les outils, installer Trivy et GitHub CLI (gh)
.\scripts\starter\01-installer-prerequis.ps1
# Recréer le point de départ de l'atelier dans ~/campus-app
.\scripts\starter\02-preparer-environnement.ps1
```

**Linux / macOS (Bash)**

```bash
# Aller dans le dossier de l'atelier (depuis la racine du dépôt de formation)
cd "labs/01-Sécurité des conteneurs/Atelier-04-Scans-Images-CI-CD"
# Vérifier les outils, installer Trivy et GitHub CLI (gh)
bash scripts/starter/01-installer-prerequis.sh
# Rendre les outils installés visibles dans ce terminal
export PATH="$HOME/.formation-securite/bin:$PATH"
# Recréer le point de départ de l'atelier dans ~/campus-app
bash scripts/starter/02-preparer-environnement.sh
```

**Résultat attendu :** `2 digests, Spring Boot 3.5.16, aucun mot de passe en clair, secrets/ ignoré, pas de dépôt Git`, puis `==> Environnement prêt pour l'atelier 04`.

4. Place-toi dans ta copie de l'application et ouvre-la dans **VS Code** :

```bash
# Aller dans ta copie de l'application (toutes les commandes suivantes partent d'ici)
cd ~/campus-app
```

Le starter a déposé les fichiers de la chaîne :

| Fichier | Rôle | Exercice |
| :--- | :--- | :--- |
| `.github/workflows/image-backend.yml` | Pipeline de publication, **à compléter** | 1 |
| `securite/ci/scan-pr.yml` | Scan de chaque pull request | 3 |
| `securite/ci/rescan-production.yml` | Rescan quotidien des images en production | 4 |
| `securite/ci/images-production.txt` | Liste des images déployées, **à compléter** | 4 |
| `securite/ci/dependabot.yml` | Mises à jour automatiques | 5 |

<details>
<summary><strong>💡 Indice : <code>gh</code> ou <code>trivy</code> n'est pas reconnu</strong></summary>

Ferme et rouvre ton terminal : le starter a ajouté `~/.formation-securite/bin` au PATH.

</details>

<details>
<summary><strong>Repartir de zéro</strong></summary>

Supprime le dépôt GitHub de l'atelier, puis relance `02-preparer-environnement` (il sauvegarde `~/campus-app`, `.git` compris) :

```bash
# Supprimer le dépôt GitHub de l'atelier (demande une confirmation)
gh repo delete campus-app-securite
```

</details>

---

## Exercice 1 — Bloquer à la publication

### Étape 1 — Créer le dépôt privé et y pousser campus-app

▶️ **À faire :** connecte `gh` à ton compte GitHub. Choisis **GitHub.com**, **HTTPS**, puis **Login with a web browser** :

```bash
# Se connecter à GitHub (le jeton reste dans le coffre de gh, jamais dans un fichier du dépôt)
gh auth login
# Afficher le compte connecté et les droits (scopes) du jeton obtenu
gh auth status
```

▶️ **À faire :** remplace `<TON_COMPTE>` par ton compte GitHub dans `backend/Dockerfile` (ligne `LABEL`), puis enregistre.

▶️ **À faire :** vérifie qu'aucun secret ne sera commité, puis crée le premier commit :

```bash
# Créer le dépôt Git local sur la branche main
git init -b main
# Lister les fichiers qui seront suivis : ni secrets/ ni .env ne doivent apparaître
git status --short --untracked-files=all
# Tout ajouter et créer le premier commit
git add .
# Enregistrer les modifications dans un commit
git commit -m "campus-app : image backend durcie, compose sécurisé"
```

▶️ **À faire :** crée le dépôt **privé** sur GitHub et pousse-y le code :

```bash
# Créer le dépôt privé campus-app-securite à partir du dossier courant, et pousser main
gh repo create campus-app-securite --private --source . --push
```

▶️ **À faire :** autorise ce dépôt à publier dans le package `campus-backend`, s'il existe déjà (atelier 03) : **Packages → campus-backend → Package settings → Manage Actions access → Add repository → `campus-app-securite`, rôle Write**.

> **⭐ 💥 Et si… `secrets/db_password` était commité, puis supprimé dans un commit suivant ?** Que se passerait-il ? Fais le parallèle avec les couches d'image.

<details>
<summary><strong>💡 Indice : la ligne <code>git commit</code> réclame ton identité</strong></summary>

Indique ton nom et ton e-mail pour ce dépôt : `git config user.name "Ton Nom"`, puis `git config user.email "toi@exemple.fr"`. Relance le commit.

</details>

### Étape 2 — Inspecter puis compléter le pipeline de publication

▶️ **À faire :** ouvre `.github/workflows/image-backend.yml` dans VS Code et lis-le sans rien modifier.

> **⭐ 🕵️ Enquête** — lis le pipeline comme un auditeur :
> 1. Quels événements déclenchent ce pipeline (`on:`) ?
> 2. Le pipeline ne lit aucun secret que tu aurais configuré. Avec quel jeton publie-t-il sur GHCR (étape « Publier ») ? Où ses droits sont-ils déclarés ?
> 3. Dans quel ordre s'enchaînent Hadolint, le build, l'analyse du Dockerfile, le scan de l'image et la publication ? Pourquoi cet ordre empêche-t-il de publier une image non conforme ?
> 4. Pourquoi Trivy analyse-t-il une archive (`docker save`) plutôt que de monter le socket Docker ?

▶️ **À faire :** complète maintenant les 5 champs `________` :

<details>
<summary><strong>💡 Indices</strong></summary>

- `packages:` : le droit qui permet de **publier** un package.
- Le rapport complet ne doit jamais faire échouer le job : quel code de sortie ?
- La porte reprend le seuil de l'atelier 03 : quelle sévérité, quel code de sortie en cas de CVE ?
- La condition qui exécute une étape « quoi qu'il arrive » est une expression `${{ … }}` d'un seul mot.

</details>

> **💡 Pourquoi Hadolint ne bloque-t-il que sur les erreurs ?** Le `HEALTHCHECK` en forme shell (`wget … || exit 1`) déclenche un simple avertissement (`DL3025`). La politique de l'atelier 05 tranchera.

▶️ **À faire :** commite le pipeline et pousse-le :

```bash
# Ajouter le pipeline et le fichier d'exceptions
git add .github .trivyignore
# Commiter
git commit -m "ci : Hadolint, analyse Trivy bloquante, push GHCR par digest"
# Pousser : le pipeline démarre sur GitHub
git push
```

▶️ **À faire :** suis l'exécution dans l'onglet **Actions**, ou dans ton terminal :

```bash
# Suivre en direct la dernière exécution
gh run watch
```

**Résultat attendu :** le pipeline est vert, et le résumé du job affiche `ghcr.io/<ton-compte>/campus-backend@sha256:…`. **Note ce digest** : c'est l'image « en production » de l'exercice 4.

▶️ **À faire :** lis le rapport (artefact `trivy-report`) si la porte bloque : corrige la dépendance si un correctif existe, sinon ajoute une exception datée dans `.trivyignore`. Ne baisse jamais le seuil.

> **⭐ 🎭 Dans la peau de l'attaquant** — `actions/checkout` est épinglé par numéro de version, Trivy et Hadolint par tag. Souviens-toi de ton tag réécrit (atelier 03, exercice 3) : est-ce suffisant ?

<details>
<summary><strong>💡 Indice : Trivy échoue au téléchargement de sa base</strong></summary>

En cas de `TOOMANYREQUESTS`, ajoute `--db-repository public.ecr.aws/aquasecurity/trivy-db:2` aux commandes `image` du workflow.

</details>

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)* — quels scopes affiche `gh auth status` ? Sont-ils plus larges que nécessaire pour pousser du code ? Que proposerais-tu en entreprise ?

</details>

---

## Exercice 2 — Prouver que la publication bloque une régression

Un contrôle n'est prouvé que par un rejet constaté.

▶️ **À faire :** introduis une régression volontaire, en deux temps :

1. Joue le développeur qui « simplifie » : dans `backend/Dockerfile`, mets la ligne `USER 10001:10001` en commentaire (`# USER 10001:10001`). Enregistre.
2. Commite et pousse :

```bash
# Commiter la régression volontaire
git commit -am "test : régression volontaire (root)"
# Pousser : le pipeline démarre
git push
# Suivre l'exécution
gh run watch
```

**Résultat attendu :** l'étape **Analyser le Dockerfile** échoue (`DS-0002`), les étapes suivantes sont ignorées, et **aucune nouvelle image** n'apparaît dans le package.

> **⭐ 🕵️ Enquête** — ouvre l'exécution rouge dans l'onglet **Actions** :
> 1. Quelle étape a échoué, et pourquoi la publication n'a-t-elle pas eu lieu ?
> 2. L'artefact `trivy-report` est-il disponible pour cette exécution ? Pourquoi ?

▶️ **À faire :** annule la régression et vérifie que le pipeline redevient vert :

```bash
# Créer un commit qui annule le précédent
git revert --no-edit HEAD
# Pousser et suivre l'exécution
git push
# Suivre en direct la dernière exécution
gh run watch
```

> **Variantes (facultatives) :**
> - Remets `<version>42.6.0</version>` sous la dépendance `postgresql` du `pom.xml` : c'est la **porte de sécurité** sur l'image qui bloque.
> - Remplace un `COPY` du Dockerfile par `ADD` : c'est **Hadolint** qui bloque (`DL3020`).

> **⭐ 💥 Et si… tu jouais les variantes ?** Pourquoi est-ce une étape **différente** qui bloque ? Qu'est-ce que cela dit de l'intérêt d'avoir plusieurs analyses ?

<details>
<summary><strong>💡 Indice : le pipeline ne s'est pas déclenché</strong></summary>

`on.push.paths` ne réagit qu'à `backend/**`, `.trivyignore` et au workflow. Relance-le à la main avec `gh workflow run image-backend.yml`.

</details>

---

## Exercice 3 — Scanner avant la fusion

▶️ **À faire :** ouvre `securite/ci/scan-pr.yml` dans VS Code et lis-le.

> **⭐ 🕵️ Enquête**
> 1. Quel événement déclenche ce workflow ? Quels composants analyse-t-il (`matrix`) ?
> 2. Il ne déclare que `contents: read`. Pourquoi est-ce indispensable pour une pull request, surtout si elle vient d'un *fork* ?
> 3. À quoi sert `fail-fast: false` ?

▶️ **À faire :** active-le sur une nouvelle branche, puis ouvre la pull request :

> **🔮 Ton pari** — deux scans vont tourner, `backend` et `notifier` : combien seront verts ?

```bash
# Créer une branche pour la modification
git checkout -b ci/scan-pr
# Copier le workflow à son emplacement actif
cp securite/ci/scan-pr.yml .github/workflows/
# Commiter et pousser la branche
git add .github/workflows/scan-pr.yml
# Enregistrer les modifications dans un commit
git commit -m "ci : scan des images sur chaque pull request"
# Pousser la nouvelle branche sur GitHub
git push -u origin ci/scan-pr
# Ouvrir la pull request vers main
gh pr create --fill
# Suivre les vérifications de la pull request
gh pr checks --watch
```

**Résultat attendu :** `scan (backend)` est **vert**. `scan (notifier)` est **rouge** dès « Linter le Dockerfile » : Hadolint refuse son `ADD` (`DL3020`), avant même le build. Le notifier sera durci à l'atelier 05 : **ne fusionne pas** cette pull request.

> **💡 Rendre le scan obligatoire.** En entreprise, une règle de protection de branche sur `main` exige que `scan (…)` soit vert pour fusionner. Elle n'est pas disponible sur un dépôt privé d'un compte gratuit.

> **⭐ ⚖️ Tu tranches** — le scan de pull request bloque sur HIGH et CRITICAL, la porte de publication sur CRITICAL seulement. Est-ce incohérent, ou défendable ?
> A) Incohérent : les deux doivent avoir le même seuil · B) Défendable, à condition de savoir pourquoi · C) Sans importance : seule la porte de publication compte

---

## Exercice 4 — Rescanner chaque jour ce qui tourne en production

Les CVE sont publiées **après** la mise en production. Il faut donc rescanner, chaque jour, les images réellement déployées.

▶️ **À faire :** ouvre `securite/ci/rescan-production.yml` dans VS Code et lis-le.

> **⭐ 🕵️ Enquête**
> 1. Quand ce workflow s'exécute-t-il (`schedule`, `cron`) ?
> 2. Quels droits demande-t-il, et pourquoi chacun ?
> 3. Que fait-il quand une image est vulnérable ?

▶️ **À faire :** reviens sur `main`, puis relève le digest de l'ancienne image publique `regaieg/campus:backend-1.0.0`, encore déployée sur un vieux cluster :

```bash
# Revenir sur la branche principale
git checkout main
# Tirer l'ancienne image
docker pull -q regaieg/campus:backend-1.0.0
# Afficher son digest
docker image inspect regaieg/campus:backend-1.0.0 --format '{{index .RepoDigests 0}}'
```

▶️ **À faire :** ouvre `securite/ci/images-production.txt` et complète-le : ton compte, le digest noté à l'exercice 1, et le digest de l'ancienne image. Enregistre.

▶️ **À faire :** active le rescan et lance-le tout de suite, sans attendre demain matin :

> **🔮 Ton pari** — ton image durcie et l'ancienne `regaieg/campus` : laquelle (ou lesquelles) le rescan marquera-t-il ❌ ?

```bash
# Ranger la liste et le workflow à leurs emplacements actifs
mkdir deploy
# Ranger la liste des images en production dans deploy/
cp securite/ci/images-production.txt deploy/
# Activer le workflow de rescan quotidien
cp securite/ci/rescan-production.yml .github/workflows/
# Commiter et pousser
git add deploy .github/workflows/rescan-production.yml
# Enregistrer les modifications dans un commit
git commit -m "ci : rescan quotidien des images en production"
# Pousser sur GitHub (le pipeline démarre)
git push
# Lancer le rescan à la main, puis le suivre
gh workflow run rescan-production.yml
# Suivre en direct la dernière exécution
gh run watch
```

**Résultat attendu :** le job échoue, le résumé affiche ✅ pour ton image durcie et ❌ pour `regaieg/campus`, et un **ticket** apparaît :

```bash
# Lister les tickets ouverts du dépôt
gh issue list
```

> **⭐ 💥 Et si… le prochain ticket visait ton image ?**
> 1. Ton image était conforme à la publication. Pourquoi pourrait-elle être ❌ dans un mois ? Que doit faire l'équipe à réception du ticket ?
> 2. Pourquoi la liste référence-t-elle les images par digest, et non par tag ?
> 3. Qui maintient cette liste ? Comment éviter qu'elle diverge de ce qui tourne vraiment ?

<details>
<summary><strong>💡 Indice : le job échoue dès le <code>docker pull</code></strong></summary>

`denied` : le package n'autorise pas ce dépôt à le lire (exercice 1, **Manage Actions access**). `manifest unknown` : un digest est mal recopié (`sha256:` suivi de 64 caractères hexadécimaux).

</details>

---

## Exercice 5 — Faire proposer les mises à jour par Dependabot

▶️ **À faire :** ouvre `securite/ci/dependabot.yml` dans VS Code et lis-le.

> **⭐ 🕵️ Enquête** — quels écosystèmes Dependabot surveille-t-il, et dans quels dossiers ?

▶️ **À faire :** active-le :

```bash
# Copier la configuration à son emplacement actif
cp securite/ci/dependabot.yml .github/
# Commiter et pousser
git add .github/dependabot.yml
# Enregistrer les modifications dans un commit
git commit -m "ci : mises à jour automatiques par Dependabot"
# Pousser sur GitHub (le pipeline démarre)
git push
```

▶️ **À faire :** active aussi les alertes (**Settings → Code security → Dependabot alerts → Enable**). Après quelques minutes, liste les pull requests ouvertes :

```bash
# Lister les pull requests (celles de Dependabot apparaissent après quelques minutes)
gh pr list
```

**Résultat attendu :** au moins une pull request Dependabot (par exemple Flask et Werkzeug du notifier), sur laquelle `scan-pr.yml` s'exécute.

> **⭐ 🕵️ Enquête** — ouvre une pull request Dependabot et ses vérifications :
> 1. Qu'est-ce qui garantit qu'une pull request Dependabot n'introduit pas de nouvelle vulnérabilité avant la fusion ?
> 2. Rescan quotidien et Dependabot : en quoi sont-ils complémentaires ?

<details>
<summary><strong>💡 Indice : aucune pull request Dependabot</strong></summary>

Les premières vérifications prennent plusieurs minutes. Dans **Insights → Dependency graph → Dependabot**, un écosystème en erreur affiche son message. **Check for updates** force une vérification.

</details>

---

## Points clés

- Une image se scanne à **chaque étape de sa vie** : pull request (lecture seule), publication (porte bloquante, push par digest), production (rescan quotidien).
- Un pipeline publie avec un jeton éphémère dont les droits sont déclarés (`permissions:`), jamais avec un jeton personnel.
- Un contrôle se prouve par un rejet constaté.
- Dependabot transforme l'alerte en correctif proposé ; le scan de pull request le vérifie avant fusion.

## Critères de validation

- [ ] Le dépôt privé `campus-app-securite` existe, et `git ls-files secrets .env` ne renvoie rien.
- [ ] `image-backend.yml` déclare `packages: write` au niveau du job et `contents: read` par défaut ; une exécution verte affiche un digest `@sha256:`.
- [ ] Le commit de régression a fait échouer le pipeline à « Analyser le Dockerfile », sans publier d'image.
- [ ] La pull request `ci/scan-pr` affiche `scan (backend)` vert et `scan (notifier)` rouge.
- [ ] Le rescan manuel a signalé `regaieg/campus:backend-1.0.0` et ouvert un ticket.
- [ ] Au moins une pull request Dependabot a été ouverte et scannée.

## Et après ?

L'[atelier 05](../Atelier-05-Fil-Rouge-Dockerfile-Politique/README.md), **fil rouge du Module 2**, te fait durcir en autonomie le Dockerfile du notifier et écrire la politique de scan. Garde ton dépôt `campus-app-securite` et sa pull request `ci/scan-pr` ouverte.

<details>
<summary><strong>Nettoyage complet (si tu t'arrêtes ici)</strong></summary>

```bash
# Désactiver le rescan quotidien
gh workflow disable rescan-production.yml
# Supprimer le dépôt GitHub de l'atelier (demande une confirmation)
gh repo delete campus-app-securite
# Supprimer l'ancienne image publique
docker rmi regaieg/campus:backend-1.0.0
```

Sur GitHub, supprime aussi le package `campus-backend` si tu n'en as plus besoin.

</details>

## Pour aller plus loin (hors programme)

- **Onglet Security de GitHub** : `trivy image --format sarif`, puis l'action `github/codeql-action/upload-sarif` (permission `security-events: write`).
- **Épingler les actions par SHA de commit** (`actions/checkout@<sha40>`), mises à jour par Dependabot.
- **Alimenter la liste des images depuis le cluster** (Module 4) : `kubectl get pods -A -o jsonpath=…imageID`.
