# Atelier 04 — Pipeline sécurisé et politique d'analyse d'images

> **Module Dawan : 2 — Sécuriser les images, registres et exécutions Docker** · **Objectifs visés : 2 et 3** · **Jour 1** · **Durée : ≈ 55 min**

## Objectifs pédagogiques

- Tu sauras **publier** ton code dans un dépôt privé avec un jeton fine-grained limité à un dépôt et à deux permissions.
- Tu sauras **écrire** un pipeline GitHub Actions build → analyse du Dockerfile → scan d'image bloquant → push par digest, sans jeton personnel.
- Tu sauras **prouver** par un rejet constaté que le pipeline bloque une régression de sécurité.
- Tu sauras **rédiger** une politique d'analyse d'images dont chaque règle correspond à un contrôle vérifiable (livrable fil rouge du Module 2, avec le Dockerfile durci).

**La règle : aucune image ne sort de la machine de build sans être non-root, minimale, sans secret, scannée sous un seuil défini, et référencée par son digest.**

---

## Contexte métier

À l'atelier 02, tu as durci le Dockerfile du backend et l'exécution de la pile ; à l'atelier 03, tu as sorti les secrets de l'image, corrigé les dépendances vulnérables, fixé un seuil bloquant et publié l'image sur GHCR en la référençant par son digest. Mais tout cela repose sur **ta** discipline, à la main, sur **ta** machine. Il reste à garantir que **toute** future version passe par les mêmes contrôles, automatiquement, et à écrire la règle du jeu : qui scanne quoi, quand, avec quel seuil, et qui décide quand le pipeline bloque. C'est l'atelier fil rouge du Module 2 : un Dockerfile durci **et** une politique d'analyse d'images.

---

## Étape 0 — Préparer l'environnement (≈ 5 min)

**Objectif :** repartir de l'état de fin de l'atelier 03 (image durcie, secrets hors de l'image, dépendances corrigées), que tu aies fait cet atelier ou non.

Le dossier `scripts/starter/` de l'atelier recrée ce point de départ :

| Fichier | Contenu |
| :--- | :--- |
| `01-installer-prerequis.sh` | Vérifie les outils de base de `bootstrap` (Docker, Docker Compose, `git`, `jq`, `curl`, `ss`) et l'accès au démon Docker ; installe `openssl` s'il manque et **Trivy 0.58.1** (version épinglée, empreinte SHA-256 vérifiée), utile pour la vérification locale facultative avant le push. |
| `02-preparer-environnement.sh` | Arrête les piles campus-app, **sauvegarde** ton ancien `~/campus-app` (y compris un éventuel `.git`) dans `~/campus-app.sauvegarde-<date>`, recrée une copie fraîche de campus-app **sans dépôt Git**, range les Dockerfiles d'origine dans `securite/origine/`, applique les fichiers de fin d'atelier 03, calcule sur ta machine les digests des images de base, crée le secret d'exécution `secrets/db_password` (ignoré par Git) et corrige le `pom.xml` (versions forcées supprimées, Spring Boot `3.5.16`). Aucun build local : le pipeline construit l'image lui-même. |
| `fichiers/backend/Dockerfile`, `fichiers/frontend/Dockerfile` | Dockerfiles durcis, avec des marqueurs `<DIGEST_…>` remplacés par le script. |
| `fichiers/backend/.dockerignore` | Exclusions du contexte de build backend. |
| `fichiers/docker-compose.securise.yml` | Pile durcie dont les mots de passe sont injectés par des secrets Docker Compose. |
| `fichiers/.trivyignore` | Fichier d'exceptions Trivy (gabarit commenté, aucune exception active). |
| `fichiers/securite/RISQUES.md` | Gabarit du livrable de l'atelier 01 (remplacé par ton propre `RISQUES.md` s'il existe dans la sauvegarde). |

Place-toi dans le dossier de l'atelier, puis lance les deux scripts :

```bash
cd ~/formation/labs/"01-Sécurité des conteneurs"/Atelier-04-Pipeline-Politique-Images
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

<details>
<summary><strong>💡 Indice : le dossier <code>~/formation</code> n'existe pas</strong></summary>

Le dépôt de formation est cloné dans `~/formation` par le script d'installation de `bootstrap` (atelier 00). Si ton clone est ailleurs, remplace `~/formation` par son chemin : les scripts se repèrent par rapport à leur propre dossier et trouvent `campus-app/` à la racine du dépôt.

</details>

**Pendant que les scripts tirent les images de base**, crée sur GitHub le dépôt privé `campus-app-securite` et le jeton fine-grained décrits à l'exercice 1, étape 1.

> **💡 Facultatif :** pour vérifier localement que la porte de sécurité passera, construis et scanne avant de pousser : `docker build -t campus-backend:1.1.0 backend && trivy image --quiet --severity CRITICAL --ignore-unfixed --exit-code 1 campus-backend:1.1.0; echo "code $?"`.

<details>
<summary><strong>Repartir de zéro</strong></summary>

Si le dépôt local est dans un état incohérent (historique Git cassé, remote erroné), vide le cache d'identifiants Git puis relance le script de préparation : il met `~/campus-app` (et donc son `.git`) de côté dans `~/campus-app.sauvegarde-<date>` et recrée le point de départ.

```bash
git credential-cache exit 2>/dev/null || true
cd ~/formation/labs/"01-Sécurité des conteneurs"/Atelier-04-Pipeline-Politique-Images
bash scripts/starter/02-preparer-environnement.sh
```

Côté GitHub, supprime le dépôt `campus-app-securite` (**Settings → Danger Zone → Delete this repository**) puis recrée-le vide à l'exercice 1, étape 1.

</details>

---

## Exercice 1 — Écrire le pipeline build → scan bloquant → push par digest (≈ 25 min)

> **Ce que tu vas comprendre :** un pipeline peut publier sans aucun jeton personnel, avec des droits déclarés dans le fichier ; ses outils s'épinglent comme des images ; et l'ordre des étapes suffit à garantir qu'aucune image non conforme n'est publiée.

### Étape 1 — Pousser ta copie de campus-app dans un dépôt privé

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

Si le package `campus-backend` existe déjà (atelier 03, exercice 3), autorise le dépôt à y publier : **Packages → campus-backend → Package settings → Manage Actions access → Add repository → `campus-app-securite`, rôle Write**.

> **❓ À toi de répondre**
> 1. Pourquoi un jeton **fine-grained** ici, alors que l'atelier 03 a utilisé un jeton classique pour GHCR ?
> 2. Que se passerait-il si `secrets/db_password` était commité puis supprimé dans un commit suivant ? Fais le parallèle avec les couches d'image.

<details>
<summary><strong>💡 Indice : le <code>git push</code> est refusé (403)</strong></summary>

Vérifie que le jeton fine-grained cible bien le dépôt `campus-app-securite` et possède **Contents : Read and write**. Si tu as saisi un mauvais jeton, le cache Git le resservira : vide-le avec `git credential-cache exit`, puis relance `git push -u origin main`.

</details>

### Étape 2 — Écrire le pipeline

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
<summary><strong>💡 Indices</strong></summary>

- Le rapport doit toujours être produit : son code de sortie ne doit jamais faire échouer le job.
- La porte reprend le seuil de l'atelier 03, exercice 2, étape 3 (ou celui que fixera ta politique).
- La condition GitHub Actions qui exécute une étape « quoi qu'il arrive » est une expression `${{ … }}` d'un seul mot.
- Les étapes s'exécutent dans l'ordre et s'arrêtent à la première en échec : la publication ne peut donc pas avoir lieu si une analyse a échoué.

</details>

```bash
git add .github .trivyignore && git commit -m "ci : build, analyse Trivy bloquante, push GHCR par digest"
git push
```

Ouvre l'onglet **Actions** du dépôt et suis l'exécution. Si la porte bloque dès le premier passage, lis le rapport (artefact `trivy-report`) : corrige la dépendance si un correctif existe, sinon applique la procédure d'exception de ta politique (exercice 3). Ne baisse pas le seuil pour « faire passer ».

> **💡 Limitation de débit :** si Trivy échoue au téléchargement de sa base (`TOOMANYREQUESTS`), ajoute `--db-repository public.ecr.aws/aquasecurity/trivy-db:2` aux deux commandes `image`.

> **❓ À toi de répondre**
> 1. Le pipeline ne lit aucun secret que tu aurais configuré dans GitHub. D'où vient son droit de publier, et combien de temps vit-il ?
> 2. `actions/checkout` est épinglé par numéro de version, l'image Trivy par tag. Au regard de l'atelier 03, exercice 3, étape 3, est-ce suffisant ? Que proposerait ta politique ?

---

## Exercice 2 — Prouver que la chaîne bloque une régression (≈ 10 min)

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
> 2. L'artefact `trivy-report` est-il disponible pour cette exécution en échec ? Quelle ligne du workflow le garantit ?

Annule ensuite la régression et vérifie que le pipeline redevient vert, avec le digest affiché dans le résumé du job :

```bash
git revert --no-edit HEAD && git push
```

> **Variante (facultative) :** remets `<version>42.6.0</version>` sous la dépendance `postgresql` du `pom.xml` : c'est alors la **porte de sécurité** sur l'image qui doit bloquer (CVE-2024-1597, CRITICAL, corrigée).

> **❓ À toi de répondre**
> 1. Dans la variante, pourquoi est-ce une étape **différente** qui bloque ? Qu'est-ce que cela dit de l'intérêt d'avoir deux analyses ?
> 2. Le digest affiché par l'exécution verte après le `revert` est-il le même que celui d'une exécution précédente sur le même code ? Qu'en déduis-tu sur ce qu'il faut référencer au déploiement : le commit, le tag ou le digest ?

<details>
<summary><strong>💡 Indice : le pipeline ne s'est pas déclenché</strong></summary>

Le déclencheur `on.push.paths` ne réagit qu'aux modifications de `backend/**`, `.trivyignore` ou du workflow lui-même. Vérifie avec `git show --stat HEAD` que ton commit touche bien `backend/Dockerfile`. Tu peux aussi relancer le pipeline à la main : onglet **Actions → Image backend → Run workflow** (`workflow_dispatch`).

</details>

---

## Exercice 3 — Rédiger la politique d'analyse d'images (livrable fil rouge Module 2) (≈ 15 min)

> **Ce que tu vas comprendre :** une politique d'analyse sans contrôle automatique n'est qu'une intention ; un contrôle sans politique ne dit pas qui décide en cas d'exception.

### Étape 1 — Compléter le gabarit de politique

**Objectif :** formaliser qui scanne quoi, quand, avec quel seuil, et ce qui se passe en cas d'échec.

Crée le gabarit et **complète chaque section** en t'appuyant sur ce que tu as mesuré dans les ateliers 02 à 04. Une politique n'est pas une liste de vœux : chaque règle doit correspondre à un contrôle vérifiable (une étape du pipeline, une commande, une revue planifiée).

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

> **💡 Pour t'aider :** relis tes mesures de l'atelier 03, exercice 2 (étapes 1 à 3), l'attaque de l'atelier 03, exercice 3, étape 3, et le rejet de l'exercice 2 de cet atelier. Ta politique doit expliquer pourquoi chacun de ces résultats est acceptable ou non.

> **❓ À toi de répondre**
> 1. Ta section 5 fixe une durée maximale d'exception. Que se passe-t-il concrètement dans le pipeline le lendemain de la date `exp:` d'une exception, et qui doit en être prévenu avant ?
> 2. Dans ta section 7, une même personne peut-elle à la fois corriger une CVE bloquante et approuver l'exception qui la contourne ? Pourquoi ?

Versionne les deux livrables :

```bash
cd ~/campus-app && git add securite/RISQUES.md securite/POLITIQUE-ANALYSE-IMAGES.md && git commit -m "livrables Modules 1 et 2" && git push
```

> **❓ À toi de répondre**
> 1. Pour chaque ligne de ta section 4, quel contrôle automatique ou quelle revue planifiée la fait respecter ? Une ligne sans contrôle est-elle une règle ?
> 2. Ta section 3 prévoit un rescan des images déjà publiées : quel mécanisme concret (planification du pipeline, outil du registre) l'exécutera ?

<details>
<summary><strong>💡 Indice : par où commencer ?</strong></summary>

Remplis d'abord les cases que ton pipeline applique **déjà** (section 2 : DS002 ; section 3 : « Pipeline, avant publication » ; section 4 : CRITICAL avec correctif ; section 6 : `GITHUB_TOKEN` et `packages: write`). Tu verras alors clairement ce qui manque encore : rescan périodique, épinglage des actions par SHA, approbation des exceptions.

</details>

---

## Et pour l'atelier suivant ?

Cet atelier clôt le Module 2 et le travail Docker de la journée. L'[atelier 05](../../02-S%C3%A9curit%C3%A9%20Kubernetes/Atelier-05-Acces-Cluster-API-RBAC/README.md) (Module 3) passe sur le cluster Kubernetes de l'atelier 00 et déploie campus-app depuis des images publiques : il repart de son propre `scripts/starter/` et ne dépend pas de ta pile Docker locale. Garde en revanche tes livrables `securite/RISQUES.md` et `securite/POLITIQUE-ANALYSE-IMAGES.md` (versionnés dans ton dépôt `campus-app-securite`) : la colonne « Risques qui relèvent de Kubernetes » est reprise aux Modules 3 et 4, et le plan de durcissement du Module 5 repart de `RISQUES.md`.

## Nettoyage

Fin du travail Docker : nettoie tout ce que les ateliers 01 à 04 ont créé sur l'EC2.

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

Puis, sur GitHub : **révoque les deux jetons** (`ghcr-atelier03`, si tu l'as créé et pas encore révoqué, et le jeton fine-grained), et supprime le package `campus-backend` si tu n'en as plus besoin. Garde `~/campus-app/securite/` (livrables) : les Modules 3 à 5 s'en servent.

---

## Ce qui vient de se passer

Tu es parti d'une pile qui fonctionnait parfaitement et qui offrait pourtant à un attaquant un compte root, un shell, un gestionnaire de paquets, une base joignable avec un mot de passe trivial et des images au contenu imprévisible. Tu as d'abord **nommé ces risques avec des preuves** (atelier 01), puis tu les as fermés couche par couche : l'image (runtime minimal, non-root, base épinglée) et l'exécution (capabilities retirées, système de fichiers en lecture seule, réseau interne, un seul port en boucle locale) à l'atelier 02 ; les secrets (hors de l'image, injectés au démarrage), les dépendances (CVE corrigées dans le `pom.xml`, pas dans l'image de base) et la publication (registre privé, jeton minimal, digest) à l'atelier 03. Enfin, tu as rendu tout cela **non négociable** : un pipeline qui refuse de publier une régression, et une politique qui dit qui décide quand il bloque.

## Points clés

- Un pipeline publie avec un jeton éphémère dont les droits sont déclarés dans le fichier (`permissions:`), jamais avec un jeton personnel.
- L'ordre des étapes est un contrôle : analyse du Dockerfile, puis porte de sécurité sur l'image, puis seulement publication ; le rapport, lui, est archivé quoi qu'il arrive.
- Un contrôle se prouve par un rejet constaté : une régression volontaire doit faire échouer le pipeline sans publier d'image.
- Un tag est mutable, un digest ne l'est pas : on publie et on déploie par digest, on épingle les actions par version précise ou SHA.
- Une politique d'analyse sans contrôle automatique n'est qu'une intention ; un contrôle sans politique ne dit pas qui décide en cas d'exception.

## Pour aller plus loin (hors programme)

- **Signer l'image publiée avec Cosign** (mode *keyless* dans GitHub Actions) : ajoute `id-token: write` aux permissions du job, installe Cosign avec `sigstore/cosign-installer`, puis `cosign sign --yes "$DIGEST"` ; vérifie avec `cosign verify --certificate-identity-regexp 'https://github.com/<ton-compte>/campus-app-securite/.*' --certificate-oidc-issuer https://token.actions.githubusercontent.com <image>@sha256:…`. La signature prouve **qui** a construit l'image ; le digest prouve **quoi**. Une image retaguée par un attaquant (atelier 03, exercice 3, étape 3) n'aurait pas de signature valide.
- **SBOM** : `trivy image --format cyclonedx --output sbom.json campus-backend:1.1.0`, puis `trivy sbom sbom.json` pour rescanner sans l'image.
- **Image distroless** : remplace la base d'exécution par `gcr.io/distroless/java21-debian12:nonroot` (épinglée par digest) et compare taille, CVE et outils présents.
- **Audit de l'hôte Docker** : *Docker Bench for Security* confronte la configuration du démon et des conteneurs au CIS Docker Benchmark (repris au Module 5).
- **Espaces de noms utilisateur** (`userns-remap`) ou **Docker rootless** : le root du conteneur n'est plus l'UID 0 de l'hôte.

## Questions de réflexion

1. Ton backend durci tourne en UID 10001 avec `--cap-drop ALL`. Quelle classe d'attaque reste possible malgré tout, et quelle mesure du programme (Modules 3 à 5) la réduirait ?
2. Ton équipe veut garder `curl` dans l'image « pour déboguer en production ». Quels arguments opposes-tu, et quelle alternative proposes-tu ?
3. La porte de sécurité bloque une mise en production urgente à cause d'une CVE CRITICAL sans correctif. Qui décide, sur quels critères, et quelle trace doit rester ?
4. Pourquoi une image qui passe le scan aujourd'hui peut-elle être bloquante dans un mois sans qu'aucune ligne de code n'ait changé ? Comment ta politique traite-t-elle ce cas ?
5. Le pipeline publie avec le `GITHUB_TOKEN`. Qu'est-ce qui empêche encore une personne disposant d'un jeton `write:packages` de remplacer une image en production, et comment le détecterais-tu ?
6. Parmi les risques de ton `RISQUES.md`, lesquels ne peuvent pas être corrigés au niveau Docker et devront l'être dans Kubernetes ?

## Critères de validation

- [ ] Le dépôt privé `campus-app-securite` existe ; `git ls-files secrets .env` ne renvoie rien.
- [ ] `.github/workflows/image-backend.yml` déclare `packages: write` au niveau du job et `contents: read` par défaut, et n'utilise aucun secret personnel.
- [ ] Le commit de régression (suppression de `USER`) a fait échouer le pipeline à l'étape « Analyser le Dockerfile » sans publier d'image ; le commit suivant est vert et affiche un digest `@sha256:` dans le résumé du job.
- [ ] L'artefact `trivy-report` est disponible pour chaque exécution, y compris celle qui a échoué.
- [ ] `~/campus-app/securite/POLITIQUE-ANALYSE-IMAGES.md` est complété (seuils, moments d'analyse, exceptions avec expiration, responsabilités, action en cas d'échec) et versionné.
- [ ] Les deux jetons GitHub de la journée sont révoqués.
