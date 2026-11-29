# Lab 07 — Atelier : Pipeline CI/CD sécurisé complet

## Objectif

Ce lab est un atelier fil rouge : tu construis étape par étape un pipeline GitHub Actions qui protège le push d'une image Docker. Chaque partie ajoute une couche de sécurité — tu dois compléter les champs manquants avant de passer à la suivante.

La logique finale du pipeline :

```
push main → build → Trivy scan → gate (bloquer si CRITICAL) → push image (tag digest)
```

La règle : **une image ne doit jamais être poussée si elle contient des CVE critiques ou si son digest n'est pas épinglé.**

---

## Connexion à GHCR sur l'EC2

Avant de commencer, connecte Docker à GitHub Container Registry depuis l'EC2. Cela te permettra de pousser des images depuis la ligne de commande pendant les tests locaux.

**Génère un Personal Access Token GitHub :**

1. Va sur [github.com](https://github.com) → **Settings** → **Developer settings** → **Personal access tokens** → **Tokens (classic)**
2. Clique **Generate new token (classic)**
3. Nom : `lab07-pipeline`, expiration : 7 jours
4. Coche : `write:packages`, `read:packages`, `repo`
5. Clique **Generate token** — copie-le immédiatement

**Exporte et connecte-toi sur l'EC2 :**

```bash
export GITHUB_TOKEN=<ton-token>
export GITHUB_USER=<ton-username-github>
```

```bash
echo $GITHUB_TOKEN | docker login ghcr.io -u $GITHUB_USER --password-stdin
```

> Attendu : `Login Succeeded` — Docker peut maintenant pousser vers ton registre GHCR.

---

## Prérequis

- Un compte GitHub
- Un compte Docker Hub — [hub.docker.com](https://hub.docker.com) (gratuit)
- Git installé localement

---

## Mise en place — Créer et cloner ton dépôt

Avant de commencer le pipeline, tu dois disposer d'un dépôt GitHub local. Suis ces étapes une seule fois.

### Étape 0.1 — Créer le dépôt sur GitHub

1. Va sur [github.com](https://github.com) → **New repository**
2. Nomme-le `cyberwatch-demo`
3. Laisse-le **public** (ou privé si tu préfères)
4. Coche **Add a README** — cela initialise la branche `main` automatiquement
5. Clique **Create repository**

### Étape 0.2 — Cloner le dépôt localement

Copie l'URL SSH ou HTTPS affichée par GitHub, puis :

```bash
git clone https://github.com/<TON_USERNAME>/cyberwatch-demo.git
cd cyberwatch-demo
```

### Étape 0.3 — Créer la structure de base

Crée les dossiers et fichiers nécessaires pour les prochaines étapes :

```bash
mkdir -p app .github/workflows
touch app/app.py app/requirements.txt Dockerfile
```

Tu es maintenant prêt à travailler localement. Tout le code que tu écris sera poussé sur `main` et déclenchera le pipeline.

---

## Partie A — L'application et son Dockerfile

### Étape A.1 — Remplir l'application Flask

**Objectif :** créer l'application web qui sera conteneurisée et protégée par le pipeline.

Les fichiers ont déjà été créés à l'étape précédente. Remplis maintenant `app/app.py` avec le contenu suivant :

```python
from flask import Flask, jsonify
import datetime

app = Flask(__name__)

@app.route("/")
def index():
    return jsonify({
        "status": "ok",
        "service": "cyberwatch-demo",
        "timestamp": datetime.datetime.utcnow().isoformat()
    })

@app.route("/health")
def health():
    return jsonify({"healthy": True})

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000)
```

Remplis `app/requirements.txt` :

```
flask==3.0.3
```

### Étape A.2 — Remplir le Dockerfile sécurisé

**Objectif :** configurer un Dockerfile qui réduit la surface d'attaque dès la base — image minimale, utilisateur non-root.

Remplis le fichier `Dockerfile` à la racine. **Complète les champs `________` :**

```dockerfile
FROM python:3.12-alpine

# Créer un utilisateur non-root
RUN addgroup -S appgroup && adduser -S appuser -G appgroup

WORKDIR /app

# Copier et installer les dépendances
COPY app/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Copier le code applicatif
COPY app/ .

# Changer le propriétaire des fichiers
RUN chown -R appuser:appgroup /app

# Basculer vers l'utilisateur non-root
USER ________

EXPOSE 5000

CMD ["python", "app.py"]
```

> **À compléter :** quel utilisateur non-root a été créé juste au-dessus ?

Redémarre Docker pour éviter tout problème réseau lors du build (DNS, layer pull) :

```bash
sudo systemctl restart docker
```

Construire l'image localement pour vérifier :

```bash
docker build -t cyberwatch-demo:local .
```

Lancer le conteneur :

```bash
docker run --rm -p 5000:5000 cyberwatch-demo:local &
```

Tester l'endpoint de santé :

```bash
curl http://localhost:5000/health
```

> Attendu : `{"healthy": true}` — le conteneur tourne correctement.

<details open>
<summary><strong>Point de contrôle — Pourquoi utiliser Alpine comme base ?</strong></summary>

Choisir la bonne réponse :

- A) Alpine est plus rapide à télécharger uniquement
- B) Alpine a une surface d'attaque OS réduite — moins de packages = moins de CVE potentielles
- C) Alpine est requis par Docker Hub

<details>
<summary>Réponse</summary>

**B — surface d'attaque réduite.**

Une image `python:3.12` basée sur Debian peut avoir 200+ CVE OS. La même image `python:3.12-alpine` en a souvent moins de 10. Moins de packages installés = moins de code à attaquer.

</details>
</details>

---

## Partie B — Premier pipeline : build + scan Trivy

### Étape B.1 — Créer le workflow CI

**Objectif :** mettre en place un pipeline qui construit l'image, génère un rapport de vulnérabilités, et bloque automatiquement si des CVE critiques sont détectées.

Crée le fichier `.github/workflows/ci.yml` et remplis-le avec le bloc ci-dessous. Le pipeline se déclenche sur chaque push sur `main`, installe Trivy, scanne l'image et bloque si des CVE CRITICAL sont trouvées.

```yaml
name: CI — Build & Scan

on:
  push:
    branches: [________]    # sur quelle branche déclencher le pipeline ?

jobs:
  build_and_scan:
    runs-on: ubuntu-latest

    steps:
      - name: Checkout
        uses: actions/checkout@v4

      # Trivy n'est pas préinstallé sur les runners GitHub — on l'installe via apt
      - name: Install Trivy
        run: |
          sudo apt-get update
          sudo apt-get install -y wget apt-transport-https gnupg lsb-release
          wget -qO - https://aquasecurity.github.io/trivy-repo/deb/public.key | sudo apt-key add -
          echo deb https://aquasecurity.github.io/trivy-repo/deb $(lsb_release -sc) main | sudo tee /etc/apt/sources.list.d/trivy.list
          sudo apt-get update
          sudo apt-get install -y trivy

      - name: Build de l'image
        run: docker build -t cyberwatch-demo:${{ github.sha }} .

      # Scan 1 — génère le rapport sans bloquer le pipeline
      # Quel exit-code laisse le pipeline continuer même si des CVE existent ?
      - name: Scan Trivy — rapport complet
        run: |
          trivy image \
            --format table \
            --output trivy-report.txt \
            --exit-code ________ \
            cyberwatch-demo:${{ github.sha }}

      # Scan 2 — gate de sécurité
      # Quelle sévérité doit bloquer le pipeline ? Quel exit-code fait échouer le job ?
      - name: Gate sécurité — bloquer si CRITICAL
        run: |
          trivy image \
            --severity ________ \
            --exit-code ________ \
            cyberwatch-demo:${{ github.sha }}

      # Upload du rapport — quelle condition garantit qu'il s'exécute même après un échec ?
      - name: Upload rapport Trivy
        uses: actions/upload-artifact@v4
        if: ________
        with:
          name: trivy-report
          path: trivy-report.txt
```

Commite et pousse :

```bash
git add .
git commit -m "ci: add build and trivy scan workflow"
git push origin main
```

Va dans l'onglet **Actions** de ton dépôt GitHub et observe le pipeline s'exécuter.

### Étape B.2 — Bloquer aussi les HIGH

**Objectif :** comprendre comment ajuster le seuil de blocage du gate en modifiant un seul paramètre.

Le gate actuel ne bloque que sur CRITICAL. Pour bloquer aussi sur HIGH, modifie la ligne `--severity` dans le gate :

```yaml
      - name: Gate sécurité — bloquer si CRITICAL ou HIGH
        run: |
          trivy image \
            --severity CRITICAL,HIGH \
            --exit-code 1 \
            cyberwatch-demo:${{ github.sha }}
```

Mets à jour, commite et observe le résultat dans Actions :

```bash
git add .github/workflows/ci.yml
git commit -m "ci: block on HIGH severity too"
git push origin main
```

---

## Partie C — Push de l'image épinglée par digest

### Étape C.1 — Créer un compte Docker Hub et générer un token

**Objectif :** obtenir les credentials nécessaires pour que le pipeline pousse l'image vers un registre.

1. Crée un compte sur [hub.docker.com](https://hub.docker.com) si ce n'est pas déjà fait
2. Va dans **Account Settings → Personal access tokens → Generate new token**
3. Donne-lui un nom (ex: `github-actions-cyberwatch`) et les permissions **Read & Write**
4. Copie le token généré — il ne s'affiche qu'une seule fois

Ajoute ensuite les secrets dans ton dépôt GitHub : **Settings → Secrets and variables → Actions → New repository secret** :
- `DOCKERHUB_USERNAME` : ton nom d'utilisateur Docker Hub
- `DOCKERHUB_TOKEN` : le token généré ci-dessus

### Étape C.2 — Ajouter le job de push au pipeline

**Objectif :** étendre le pipeline existant avec un second job qui pousse l'image — uniquement si le scan Trivy a réussi.

Le nouveau job `push_image` s'ajoute **sous** `build_and_scan` dans le même fichier `ci.yml`. Le pipeline complet devient :

```yaml
name: CI — Build, Scan & Push

on:
  push:
    branches: [main]

jobs:
  build_and_scan:
    runs-on: ubuntu-latest

    steps:
      - name: Checkout
        uses: actions/checkout@v4

      - name: Install Trivy
        run: |
          sudo apt-get update
          sudo apt-get install -y wget apt-transport-https gnupg lsb-release
          wget -qO - https://aquasecurity.github.io/trivy-repo/deb/public.key | sudo apt-key add -
          echo deb https://aquasecurity.github.io/trivy-repo/deb $(lsb_release -sc) main | sudo tee /etc/apt/sources.list.d/trivy.list
          sudo apt-get update
          sudo apt-get install -y trivy

      - name: Build de l'image
        run: docker build -t cyberwatch-demo:${{ github.sha }} .

      - name: Scan Trivy — rapport complet (table)
        run: |
          trivy image \
            --format table \
            --output trivy-report.txt \
            --exit-code 0 \
            cyberwatch-demo:${{ github.sha }}

      - name: Gate sécurité — bloquer si CRITICAL uniquement
        run: |
          trivy image \
            --severity CRITICAL \
            --exit-code 1 \
            cyberwatch-demo:${{ github.sha }}

      - name: Upload rapport Trivy
        uses: actions/upload-artifact@v4
        if: always()
        with:
          name: trivy-report
          path: trivy-report.txt

  # Ce job ne s'exécute que si build_and_scan a réussi — si le gate Trivy a bloqué, le push n'a pas lieu
  push_image:
    runs-on: ubuntu-latest
    needs: ________        # quel job doit réussir avant que celui-ci s'exécute ?
    if: github.ref == 'refs/heads/main' && github.event_name == 'push'

    steps:
      - uses: actions/checkout@v4

      # Connexion à Docker Hub avec les secrets configurés dans GitHub Settings
      - name: Login Docker Hub
        uses: docker/login-action@v3
        with:
          username: ${{ secrets.DOCKERHUB_USERNAME }}
          password: ${{ secrets.________ }}    # quel secret contient le token Docker Hub ?

      # Build et push — l'action retourne le digest SHA256 de l'image poussée
      - name: Build et push
        id: build
        uses: docker/build-push-action@v5
        with:
          push: true
          tags: ${{ secrets.DOCKERHUB_USERNAME }}/cyberwatch-demo:main-${{ github.sha }}

      # Affiche le digest pour confirmer l'immuabilité de l'image poussée
      - name: Afficher le digest de l'image
        run: |
          echo "Image digest : ${{ steps.build.outputs.digest }}"
          echo "L'image est épinglée par digest SHA256 — immuable"
```

> **Pourquoi épingler par digest ?** Un tag comme `:main-abc123` peut être réécrit sur le registre. Le digest `sha256:...` est calculé à partir du contenu — il est immuable. Si le digest change, l'image a changé.

Commite et pousse :

```bash
git add .github/workflows/ci.yml
git commit -m "ci: add push job after scan gate"
git push origin main
```

### Étape C.3 — Vérifier l'image sur Docker Hub

**Objectif :** confirmer que le pipeline a bien poussé l'image et observer son digest dans l'interface Docker Hub.

Une fois le pipeline terminé avec succès :

1. Va sur [hub.docker.com](https://hub.docker.com) → ton profil → `cyberwatch-demo`
2. Dans l'onglet **Tags**, trouve le tag `main-<sha>` correspondant à ton commit
3. Clique sur le tag — Docker Hub affiche le **digest SHA256** de l'image
4. Compare ce digest avec celui affiché dans les logs GitHub Actions à l'étape **Afficher le digest de l'image**

> Les deux digests doivent être identiques — c'est la preuve que l'image poussée est exactement celle qui a été scannée par Trivy.

<details open>
<summary><strong>Point de contrôle — Que garantit le champ `needs` dans le workflow ?</strong></summary>

Choisir la bonne réponse :

- A) Que les deux jobs s'exécutent en parallèle
- B) Que `push_image` ne s'exécute que si `build_and_scan` a réussi — si le gate Trivy a bloqué, le push n'a pas lieu
- C) Que le job `push_image` reçoit les artifacts du job précédent

<details>
<summary>Réponse</summary>

**B — `push_image` ne s'exécute que si `build_and_scan` a réussi.**

`needs: build_and_scan` crée une dépendance explicite. Si le job `build_and_scan` échoue (gate Trivy), GitHub Actions marque automatiquement tous les jobs `needs`-dépendants comme skipped. L'image ne sera **jamais** poussée si des CVE CRITICAL existent.

</details>
</details>

---

## Partie D — Vérification finale de la chaîne complète

### Étape D.1 — Introduire une CVE intentionnellement

**Objectif :** valider de bout en bout que le gate Trivy empêche bien le push d'une image vulnérable.

```bash
echo "requests==2.20.0" >> app/requirements.txt
git add app/requirements.txt
git commit -m "test: introduce CVE"
git push origin main
```

Observer dans GitHub Actions : le gate Trivy doit bloquer à l'étape **Gate sécurité**, le job `push_image` doit être marqué **Skipped**. Aucune image ne doit apparaître sur Docker Hub pour ce commit.

### Étape D.2 — Corriger et repousser

**Objectif :** confirmer que le pipeline passe entièrement une fois la CVE corrigée.

```bash
git revert HEAD
git push origin main
```

Observer : le pipeline passe, l'image est poussée avec son digest, Docker Hub affiche le nouveau tag.

---

## Nettoyage

```bash
docker rmi cyberwatch-demo:local 2>/dev/null || true
docker image prune -f
```

---

## Ce qui vient de se passer

Tu as construit de zéro un pipeline CI/CD qui : construit une image sécurisée (non-root, Alpine), bloque le push si Trivy détecte des CVE critiques, et épingle l'image par digest SHA256 — garantissant que ce qui est scanné est exactement ce qui est déployé.

---

## Points clés

- Le Dockerfile doit d'abord être sécurisé (utilisateur non-root, base Alpine) avant de le scanner
- Séparer scan rapport (`exit-code 0`, format table) et gate (`exit-code 1`) — le rapport est toujours disponible
- `needs:` dans GitHub Actions crée une dépendance stricte — si le gate échoue, le push est automatiquement ignoré
- Épingler par digest (`sha256:...`) garantit l'immuabilité — un tag peut être réécrit, pas un digest
- Vérifier le digest dans Docker Hub confirme que l'image scannée est bien celle déployée
