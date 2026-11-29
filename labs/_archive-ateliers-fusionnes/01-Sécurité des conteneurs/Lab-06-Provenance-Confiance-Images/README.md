# Lab 06 — Provenance et confiance des images


---

## Objectif


Comment savoir qu'une image Docker que tu utilises en production est bien celle que tu as construite, et pas une version modifiée par un tiers ? Comment certifier qu'une image a traversé ton pipeline de sécurité complet — SAST, SCA, scan Trivy — avant d'être déployée ?

La chaîne d'approvisionnement logicielle (supply chain) est aujourd'hui l'une des cibles d'attaque les plus sophistiquées. L'attaque SolarWinds, l'incident log4shell, les compromissions de registres Docker publics : dans tous ces cas, des acteurs malveillants ont injecté du code malveillant dans la chaîne de construction et de distribution du logiciel.

Cosign et la signature cryptographique sont la réponse technique à cette menace. Signer une image, c'est créer une preuve cryptographique infalsifiable que cette image précise (identifiée par son digest SHA256, pas son tag mutable) a été produite par une identité spécifique à un moment spécifique.

Dans ce lab, tu vas :
- Comprendre pourquoi les tags Docker sont mutables et donc non fiables comme identifiant de sécurité
- Signer une image avec Cosign en mode avec paire de clés locale (cosign generate-key-pair)
- Vérifier cryptographiquement qu'une image est authentique avant de la déployer
- Générer un SBOM (Software Bill of Materials) — l'inventaire complet de ce que contient l'image
- Comprendre la différence entre un tag (mutable) et un digest SHA256 (immuable et vérifiable)
- Mettre en place une politique d'admission Kubernetes qui refuse les images non signées

La règle : **en production, tu ne déploies que des images signées dont tu as vérifié la signature. Tout le reste est de la confiance aveugle.**


---

## Modèle mental

> Si vous ne savez pas qui a construit l'image, vous ne savez pas ce que vous exécutez.

---

## Partie A — Tags, digests et mutabilité

## Étape 1 — Télécharger une image via un tag

**Objectif :** récupérer l'image de référence pour comprendre la différence entre tag (mutable) et digest (immuable).

```bash
docker pull nginx:latest
docker images nginx
```

---

## Étape 2 — Comprendre pourquoi `latest` est risqué

**Objectif :** comprendre que le tag `latest` n'est pas un identifiant fiable — il peut pointer vers un contenu différent à chaque pull.

Le tag `latest` ne signifie pas la version la plus récente, ni un contenu immuable, ni un contenu garanti identique demain.

Il signifie uniquement : ce que l'éditeur avait décidé de pousser en dernier sous ce nom.

---

## Étape 3 — Démontrer la mutabilité des tags

**Objectif :** observer concrètement que l'ID d'une image identifiée par tag peut changer, contrairement à un digest SHA256.

```bash
docker inspect nginx:latest --format='{{.Id}}'
```

| Identifiant | Caractéristique |
|---|---|
| Tag (`latest`) | Lisible, modifiable |
| Digest (`sha256:...`) | Exact, immuable |

---

## Étape 4 — Télécharger la même image par digest

**Objectif :** utiliser le digest SHA256 pour télécharger une version immuable et vérifiable de l'image.

Pour trouver le digest d'une image sur Docker Hub :

1. Va sur [hub.docker.com](https://hub.docker.com) et cherche `nginx` dans la barre de recherche
2. Clique sur l'image officielle nginx dans les résultats
3. Sur la droite de la page, tu vois un encadré avec un menu déroulant **Tags** — sélectionne un tag (ex: `latest`)
4. Le digest SHA256 s'affiche directement en dessous du tag sélectionné

Utilise ce digest pour télécharger une version précise et immuable de l'image :

```bash
docker pull nginx@sha256:<digest-de-l-image>
docker images nginx
```

<details open>
<summary><strong>Point de contrôle 1</strong></summary>

- L'identifiant de l'image a-t-il changé ?
- Cette image peut-elle être modifiée après coup ?

> Non. Un digest est immuable par définition.

---

</details>

## Étape 5 — Comment les attaquants exploitent les tags

**Objectif :** comprendre le scénario d'attaque concret lié à la mutabilité des tags.

Scénario d'attaque :

1. Vous déployez `nginx:latest`
2. L'éditeur du registre met à jour le tag
3. Votre prochain déploiement télécharge un contenu différent
4. Vous exécutez quelque chose que vous n'avez jamais examiné

Aucun changement de code. Aucun changement de pipeline. Image différente.

---

## Étape 6 — Images officielles vs images communautaires

**Objectif :** distinguer les niveaux de confiance entre les types de sources d'images Docker.

| Image officielle | Image communautaire |
|---|---|
| Maintenue par l'éditeur | Maintenue par n'importe qui |
| Documentée | Souvent non documentée |
| Revue | Aucune garantie |

> Les images publiques sont du code que vous n'avez pas écrit.

---

## Étape 7 — Registres publics vs registres privés

**Objectif :** comprendre les risques propres aux registres publics et les avantages d'un registre privé contrôlé.

### Registres publics

Exemples : Docker Hub, GitHub Container Registry (public)

Risques : empoisonnement d'image, détournement de tag, éditeurs inconnus.

### Registres privés

Exemples : GHCR (privé), ECR, ACR, GCR

Avantages : contrôle d'accès, journaux d'audit, éditeurs contrôlés.

> Les registres font partie de votre périmètre de sécurité.

---

## Étape 8 — Bonnes pratiques

**Objectif :** synthétiser les règles à appliquer pour garantir la traçabilité et l'intégrité des images utilisées en production.

| Pratique | Recommandation |
|---|---|
| Tags `latest` | À éviter |
| Tags versionnés | À utiliser |
| Digest pinning | À privilégier |
| Images officielles | À préférer |
| Contrôle des pushs | À restreindre |

Correct :

```
nginx@sha256:abcdef...
```

À éviter :

```
nginx:latest
```

---

## Principes de sécurité abordés

**Conteneurs immuables** : si le contenu de l'image change, c'est un nouvel artefact.

**Confiance explicite** : la provenance est aussi importante que les vulnérabilités.

---

## Points clés

- Les tags sont mutables, les digests sont immuables
- `latest` n'est ni sûr ni prévisible
- La source d'une image conditionne sa fiabilité
- Les registres sont des surfaces d'attaque à part entière
- La confiance doit être explicite, pas implicite

---

## Partie B — Signature d'images avec Cosign

### Objectif

Créer une preuve cryptographique qu'une image a été construite par une source connue et qu'elle n'a pas été modifiée.

---

### Étape 1 — Installer Cosign

**Objectif :** installer l'outil de signature cryptographique Cosign sur le système.

```bash
sudo curl -sSL \
  "https://github.com/sigstore/cosign/releases/download/v2.2.4/cosign-linux-amd64" \
  -o /usr/local/bin/cosign
sudo chmod +x /usr/local/bin/cosign
cosign version
```

---

### Étape 2 — Créer un token GitHub et se connecter à GHCR

**Objectif :** générer les credentials nécessaires pour pousser une image vers GitHub Container Registry depuis l'EC2.

**Créer un token GitHub (Personal Access Token) :**

1. Va sur [github.com](https://github.com) → ton profil → **Settings**
2. Dans le menu gauche → **Developer settings** → **Personal access tokens** → **Tokens (classic)**
3. Clique **Generate new token (classic)**
4. Donne-lui un nom (ex: `cosign-lab`), une expiration de 7 jours
5. Coche les permissions : `write:packages`, `read:packages`, `delete:packages`
6. Clique **Generate token** — copie le token, il ne s'affiche qu'une seule fois

**Exporte le token sur l'EC2 :**

```bash
export GITHUB_TOKEN=<ton-token-ici>
export GITHUB_USER=<ton-username-github>
```

**Connecte Docker à GHCR :**

```bash
echo $GITHUB_TOKEN | docker login ghcr.io -u $GITHUB_USER --password-stdin
```

> Attendu : `Login Succeeded`

**Crée un Dockerfile minimal pour ce lab :**

```bash
mkdir -p ~/lab06-cosign && cd ~/lab06-cosign

cat > Dockerfile << 'EOF'
FROM alpine:3.19
CMD ["echo", "lab06-cosign-demo"]
EOF
```

**Construis et pousse l'image vers GHCR :**

```bash
docker build -t ghcr.io/$GITHUB_USER/lab06-demo:latest .
docker push ghcr.io/$GITHUB_USER/lab06-demo:latest
```

> Attendu : l'image est maintenant visible sur `https://github.com/<ton-username>?tab=packages`

---

### Étape 3 — Récupérer le digest exact de l'image

**Objectif :** obtenir l'empreinte cryptographique exacte de l'image — c'est ce que Cosign signe, pas le tag.

```bash
docker inspect ghcr.io/$GITHUB_USER/lab06-demo:latest \
  --format='{{.Id}}'
```

Le digest `sha256:...` est l'empreinte cryptographique exacte du contenu.

---

### Étape 4 — Générer une paire de clés et signer l'image

**Objectif :** créer une preuve cryptographique infalsifiable que cette image précise a été produite par une identité connue, en utilisant une clé locale.

Génère une paire de clés Cosign — cela crée `cosign.key` (clé privée) et `cosign.pub` (clé publique) :

```bash
cosign generate-key-pair
```

> Tu seras invité à entrer un mot de passe pour protéger la clé privée. Tu peux laisser vide pour ce lab.

> ⚠️ Ne partage jamais `cosign.key` — c'est ta clé privée. `cosign.pub` peut être distribuée librement pour vérifier les signatures.

Signe l'image avec la clé privée :

```bash
cosign sign --key cosign.key ghcr.io/$GITHUB_USER/lab06-demo:latest
```

La signature est stockée dans le registre GHCR à côté de l'image.

---

### Étape 5 — Vérifier la signature

**Objectif :** confirmer qu'une image est authentique et n'a pas été modifiée depuis sa signature.

```bash
cosign verify --key cosign.pub ghcr.io/$GITHUB_USER/lab06-demo:latest | jq
```

> `| jq` formate la sortie JSON pour la rendre lisible — tu verras le digest de l'image, l'heure de signature, et les métadonnées du certificat.

<details open>
<summary><strong>Point de contrôle</strong></summary>

La vérification retourne les informations du certificat :
- Identité du signataire
- Émetteur OIDC
- Digest de l'image

Si l'image est modifiée après signature, la vérification échoue.

</details>

---

### Étape 6 — Modifier l'image et prouver la détection

**Objectif :** démontrer que toute modification d'une image signée invalide la signature — preuve de l'intégrité garantie par Cosign.

```bash
# Récupérer l'ID du conteneur arrêté
docker run --name tampered ghcr.io/$GITHUB_USER/lab06-demo:latest sh -c "echo tampered > /tmp/x"
docker commit tampered ghcr.io/$GITHUB_USER/lab06-demo:tampered
docker push ghcr.io/$GITHUB_USER/lab06-demo:tampered
```

```bash
# Tenter de vérifier l'image modifiée avec la même clé publique
cosign verify --key cosign.pub ghcr.io/$GITHUB_USER/lab06-demo:tampered | jq
```

<details open>
<summary><strong>Point de contrôle</strong></summary>

La vérification doit **échouer** : `no matching signatures`

Le digest de l'image modifiée ne correspond plus à la signature.
C'est la preuve que les signatures Cosign détectent toute altération.

</details>

---

---

## Récapitulatif : triangle de confiance

| Contrôle | Outil | Ce qu'il garantit |
|---|---|---|
| Vulnérabilités | Trivy | Absence de CVE critiques (HIGH/CRITICAL) |
| Authenticité | Cosign | Qui a construit l'image |
| Immuabilité | Digest sha256 | L'image n'a pas changé |
