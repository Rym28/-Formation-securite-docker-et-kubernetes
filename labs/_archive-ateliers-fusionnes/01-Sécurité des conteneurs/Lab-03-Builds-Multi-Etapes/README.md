# Lab 03 — Builds multi-étapes


## Objectif


Pour compiler une application, tu as besoin d'outils : compilateurs, gestionnaires de dépendances, outils de build. Ces outils pèsent lourd et représentent une surface d'attaque considérable. Mais une fois l'application compilée, tu n'as plus besoin d'eux — tu as besoin uniquement du binaire final et de ses dépendances d'exécution.

Le problème : si tu construis et exécutes dans la même image, tous les outils de build restent dans le conteneur de production. Un attaquant qui pénètre dans le conteneur trouve un environnement de développement complet, avec les outils pour explorer, modifier, recompiler.

La solution : les **builds multi-étapes**. Tu utilises deux images distinctes — une pour compiler, une pour exécuter. Seul le résultat de la compilation passe dans l'image finale. Les outils de build, les fichiers sources, les dépendances de développement restent dans l'étape de build et n'existent pas dans l'image de production.

Dans ce lab, tu vas :
- Construire une image "naïve" avec tous les outils de build inclus et mesurer sa taille et son contenu
- Refactoriser en build multi-étapes et constater la réduction drastique de surface d'attaque
- Vérifier que l'image finale ne contient que le strict nécessaire
- Comprendre pourquoi `.dockerignore` est une ligne de défense supplémentaire critique
- Mesurer l'impact sur les CVE potentiels : moins de paquets = moins de vulnérabilités connues

La règle : **ce qui sert à construire l'application ne doit jamais se retrouver dans l'image qui l'exécute.**


---

## Étape 1 — Comprendre le problème avec une image classique

**Objectif :** visualiser ce qu'une image "tout-en-un" contient en production — outils de build inclus — et mesurer son impact sur la taille et la surface d'attaque.

Crée un dossier de travail dédié pour ce lab et place-toi dedans :

```bash
mkdir -p ~/lab03-multistage && cd ~/lab03-multistage
```

Crée le fichier `requirements.txt` — il liste les dépendances de l'application :

```bash
cat > requirements.txt << 'EOF'
flask==3.0.3
requests==2.31.0
EOF
```

Crée `app.py` — l'application minimale qui sera embarquée dans l'image :

```bash
cat > app.py << 'EOF'
from flask import Flask
app = Flask(__name__)

@app.route("/")
def index():
    return "ok"

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)
EOF
```

Crée `Dockerfile.bad` — une image qui embarque à la fois les dépendances runtime et les outils de build :

```bash
cat > Dockerfile.bad << 'EOF'
FROM python:3.12

WORKDIR /app
COPY requirements.txt .

# Installation des dépendances de build ET de runtime dans la même image
RUN pip install --no-cache-dir -r requirements.txt
RUN pip install --no-cache-dir pytest bandit black flake8

COPY . .
CMD ["python", "app.py"]
EOF
```

Construis l'image et observe sa taille :

```bash
docker build -f Dockerfile.bad -t app-single:test .
docker images app-single:test
```

<details open>
<summary><strong>Point de contrôle — Que contient cette image en plus de l'application ?</strong></summary>

Choisir la bonne réponse :

- A) Uniquement l'application et ses dépendances runtime
- B) L'application + pytest, bandit, black, flake8 — des outils qui n'ont rien à faire en production
- C) Trop peu — il faudrait ajouter plus d'outils de développement

<details>
<summary>Réponse</summary>

**B — l'image contient les outils de développement.**

pytest, bandit, black, flake8 ne sont jamais exécutés en production. Pourtant ils sont dans l'image, ils consomment de l'espace, et chacun de leurs paquets transitifs est une vulnérabilité potentielle. Un attaquant ayant accès au conteneur dispose de ces outils pour son propre usage.

</details>
</details>

---

## Étape 2 — Construire une image multi-étapes

**Objectif :** refactoriser le Dockerfile en deux étapes séparées (build / runtime) pour que seul le résultat compilé passe dans l'image finale.

Toujours dans le même dossier `~/lab03-multistage`, crée `Dockerfile.good` :

```bash
cat > Dockerfile.good << 'EOF'
# ─── Étape 1 : Build ──────────────────────────────────────────────────────
FROM python:3.12-slim AS builder

WORKDIR /build
COPY requirements.txt .

# Installer les dépendances dans un répertoire isolé
RUN pip install --no-cache-dir --prefix=/install -r requirements.txt

# ─── Étape 2 : Runtime (image finale) ────────────────────────────────────
FROM python:3.12-alpine AS runtime

# Utilisateur dédié
RUN addgroup -S appgroup && adduser -S appuser -G appgroup

WORKDIR /app

# Copier UNIQUEMENT les dépendances installées depuis l'étape de build
COPY --from=builder /install /usr/local

# Copier le code source
COPY --chown=appuser:appgroup app.py .

USER appuser
EXPOSE 8080
CMD ["python", "app.py"]
EOF
```

> **Pourquoi `COPY app.py .` au lieu de `COPY . .` ?** On copie uniquement le fichier applicatif nécessaire. `COPY . .` copierait aussi les Dockerfiles, les fichiers temporaires, etc.

Construis l'image multi-stage :

```bash
docker build -f Dockerfile.good -t app-multi:test .
```

---

## Étape 3 — Comparer les deux images

**Objectif :** mesurer concrètement la réduction de taille et de couches entre l'image monolithique et l'image multi-stage.

```bash
docker images | grep app-
```

```bash
echo "=== Image single-stage ===" && docker image history app-single:test | wc -l
echo "=== Image multi-stage ===" && docker image history app-multi:test | wc -l
```

<details open>
<summary><strong>Point de contrôle — Quelle est la différence de taille ?</strong></summary>

Choisir la bonne réponse :

- A) L'image multi-stage est légèrement plus petite — quelques Mo de différence
- B) L'image multi-stage est légèrement plus petite — quelques couches de moins, taille similaire
- C) L'image multi-stage est plus grande car elle a deux étapes

<details>
<summary>Réponse</summary>

**B — l'image multi-stage est légèrement plus petite, avec un nombre de couches similaire.**

La différence de taille ici est modeste car les deux images embarquent Python. Ce qui change vraiment, c'est le **contenu** : l'image multi-stage ne contient pas `pytest`, `bandit`, `black` ou `flake8`. En production c'est ce qui compte — pas les couches, mais ce que chaque couche embarque comme surface d'attaque.

</details>
</details>

---

## Étape 4 — Vérifier que les outils de build sont absents

**Objectif :** confirmer que les outils de développement ne sont pas présents dans l'image de production, même s'ils ont été utilisés lors du build.

Vérifier la présence de pytest :

```bash
docker run --rm app-multi:test sh -c "which pytest || echo 'pytest absent'"
```

Vérifier la présence de bandit :

```bash
docker run --rm app-multi:test sh -c "which bandit || echo 'bandit absent'"
```

Vérifier la présence de black :

```bash
docker run --rm app-multi:test sh -c "which black || echo 'black absent'"
```

> Attendu : chaque outil est trouvé dans l'image de test mais **absent** dans l'image de production.

<details open>
<summary><strong>Point de contrôle — Les outils de build sont-ils dans l'image finale ?</strong></summary>

Choisir la bonne réponse :

- A) Oui — COPY --from=builder copie tout depuis l'étape de build
- B) Non — seul `/install` a été copié, pas les outils globaux de l'étape builder
- C) Ça dépend de la version de Docker installée

<details>
<summary>Réponse</summary>

**B — les outils de build sont absents.**

`COPY --from=builder /install /usr/local` copie uniquement les packages Python installés dans `/install`. Les outils installés globalement dans l'image builder (`pytest`, `bandit`, etc.) ne sont jamais copiés. C'est tout l'intérêt du multi-stage : contrôle précis de ce qui entre dans l'image finale.

</details>
</details>

---

## Nettoyage

```bash
docker rmi $(docker images -q --filter "dangling=true") 2>/dev/null || true
docker image prune -f
```

## Ce qui vient de se passer

Tu as construit deux fois la même application. L'une contient des outils qui n'ont rien à faire en production. L'autre ne contient que ce dont l'application a besoin pour tourner. Sans changer une ligne de code, tu as réduit la surface d'attaque, la taille de l'image, et le nombre de vulnérabilités potentielles.

---

## Points clés

- Un Dockerfile classique met tout dans la même image — code + outils de build + dépendances de dev
- Le multi-stage build sépare la phase de construction de la phase d'exécution
- `COPY --from=<stage>` permet de copier uniquement ce qui est nécessaire entre les étapes
- L'image finale ne doit contenir que l'application et ses dépendances runtime
- Moins il y a de paquets dans l'image de production, moins il y a de CVE à gérer
