# Lab 02 – Principe du moindre privilège dans les conteneurs

## Objectif

Un conteneur qui tourne en `root` est une bombe à retardement. Dans les labs précédents tu as vu que par défaut, Docker lance les processus en tant que root – l'utilisateur le plus puissant du système. Si ton application a une faille (injection, mauvaise config, dépendance compromise), l'attaquant opère avec les droits root dans le conteneur. Et si la configuration Docker est permissive, il peut s'en échapper vers la machine hôte.

Le principe du moindre privilège s'applique ici : un processus doit avoir exactement les droits dont il a besoin pour fonctionner, et pas un de plus. Pour un serveur web, c'est lire des fichiers et écouter sur un port – pas administrer le système.

Dans ce lab, tu vas :
- Créer un utilisateur dédié avec des droits limités dans un Dockerfile
- Mesurer concrètement la différence entre root et un utilisateur non-privilégié
- Comprendre ce qu'un attaquant peut et ne peut **pas** faire avec un utilisateur limité
- Appliquer le principe du moindre privilège à une image réelle et vérifier que l'application fonctionne toujours
- Comprendre pourquoi `readOnlyRootFilesystem` et `allowPrivilegeEscalation: false` existent et quand les utiliser

La règle : **si l'application n'a pas besoin de root pour fonctionner – et c'est presque toujours le cas – elle ne doit pas tourner en root.**

---

## Étape 1 – Vérifier l'utilisateur par défaut d'une image courante

**Objectif :** confirmer que les images officielles tournent en root par défaut, avant toute modification.

Lance nginx et affiche immédiatement l'utilisateur courant :

```bash
docker run --rm nginx:1.25-alpine whoami
```

<details open>
<summary><strong>Point de contrôle – Sous quel utilisateur nginx tourne-t-il ?</strong></summary>

Choisir la bonne réponse :

- A) `nginx` – un utilisateur dédié sans privilèges
- B) `root` – l'administrateur du système
- C) `nobody` – l'utilisateur le plus restreint possible

<details>
<summary>Réponse</summary>

**B – `root`.**

L'image officielle nginx tourne par défaut en tant que root. Si un attaquant exploite une vulnérabilité dans nginx (buffer overflow, injection de commande), il obtient un shell root dans le conteneur. C'est exactement ce qu'on veut éviter.

</details>
</details>

---

## Étape 2 – Créer un Dockerfile avec utilisateur dédié

**Objectif :** écrire un Dockerfile qui crée un utilisateur non-privilégié et force le processus à s'exécuter sous cet utilisateur.

Crée le fichier `Dockerfile.secure` :

```dockerfile
FROM nginx:1.25-alpine

# Créer un groupe et un utilisateur sans privilèges
RUN addgroup -S appgroup && adduser -S appuser -G appgroup

# Copier les fichiers de configuration
COPY --chown=appuser:appgroup . /usr/share/nginx/html/

# Utiliser l'utilisateur dédié – plus jamais root
USER appuser

EXPOSE 8080
```

Construis l'image :

```bash
docker build -f Dockerfile.secure -t nginx-secure:test .
```

---

## Étape 3 – Vérifier l'utilisateur dans la nouvelle image

**Objectif :** confirmer que l'instruction `USER` dans le Dockerfile a bien effet sur l'utilisateur d'exécution du conteneur.

Lance le conteneur et affiche l'utilisateur courant :

```bash
docker run --rm nginx-secure:test whoami
```

<details open>
<summary><strong>Point de contrôle – L'utilisateur a-t-il changé ?</strong></summary>

Choisir la bonne réponse :

- A) Non – Docker ignore l'instruction USER dans le Dockerfile
- B) Oui – le conteneur tourne maintenant en tant que `appuser`
- C) Oui, mais seulement si on ajoute `--user appuser` au lancement

<details>
<summary>Réponse</summary>

**B – le conteneur tourne maintenant en tant que `appuser`.**

L'instruction `USER` dans le Dockerfile définit l'utilisateur par défaut pour toutes les commandes suivantes dans le Dockerfile et pour le processus principal au lancement du conteneur.

</details>
</details>

---

## Étape 4 – Comparer ce que les deux utilisateurs peuvent faire dans chaque container

**Objectif :** mesurer concrètement ce qu'un utilisateur root peut faire et ce qu'un utilisateur applicatif ne peut plus faire — en lançant la même commande dans chaque conteneur.

Lance la commande dans le conteneur standard (root) :

```bash
docker run --rm -it nginx:1.25-alpine sh -c "whoami && cat /etc/shadow && id"
```

Lance la même commande dans le conteneur sécurisé (appuser) :

```bash
docker run --rm -it nginx-secure:test sh -c "whoami && cat /etc/shadow && id"
```

<details open>
<summary><strong>Point de contrôle – Quelle commande échoue dans l'image sécurisée ?</strong></summary>

Choisir la bonne réponse :

- A) Les deux échouent – ni root ni appuser ne peuvent lire /etc/shadow
- B) `cat /etc/shadow` échoue dans l'image sécurisée – permission denied
- C) Aucune ne fait de différence – c'est le même conteneur Docker

<details>
<summary>Réponse</summary>

**B – `cat /etc/shadow` échoue pour `appuser`.**

`/etc/shadow` contient les mots de passe hashés du système. Seul root peut le lire. Avec `appuser`, la commande retourne `permission denied`. C'est exactement le comportement voulu – l'utilisateur applicatif ne peut pas accéder à des fichiers système sensibles.

</details>
</details>

---

## Étape 5 – Ajouter `readOnlyRootFilesystem` pour aller plus loin

**Objectif :** comprendre comment `--read-only` empêche un attaquant d'écrire des fichiers dans le conteneur, même avec un utilisateur non-root.

Contexte : même avec un utilisateur non-root, un attaquant peut écrire dans le système de fichiers du conteneur s'il n'est pas monté en lecture seule. `--read-only` supprime cette capacité d'écriture.

Lance le conteneur avec le flag `--read-only` et tente d'écrire dans `/tmp` :

```bash
docker run --rm --read-only nginx-secure:test sh -c "echo test > /tmp/test && echo OK"
```

<details open>
<summary><strong>Point de contrôle – Que se passe-t-il avec --read-only ?</strong></summary>

Choisir la bonne réponse :

- A) La commande réussit – `/tmp` est toujours accessible en écriture même en read-only, car c'est un répertoire temporaire spécial géré par le kernel indépendamment du filesystem principal
- B) La commande échoue – le système de fichiers entier est en lecture seule, `/tmp` inclus
- C) La commande réussit seulement pour root

<details>
<summary>Réponse</summary>

**B – la commande échoue avec une erreur `Read-only file system`.**

`--read-only` monte le système de fichiers racine du conteneur en lecture seule. Même root ne peut pas écrire. Pour les dossiers temporaires comme `/tmp`, on utilise des volumes `tmpfs` montés explicitement :

```bash
docker run --rm --read-only --tmpfs /tmp nginx-secure:test sh -c "echo test > /tmp/test && echo OK"
```

Ce pattern — `--read-only` + `--tmpfs /tmp` — est la configuration de référence pour les conteneurs de production.

</details>
</details>

---

## Nettoyage

```bash
docker rmi nginx-secure:test 2>/dev/null || true
```

## Ce qui vient de se passer

En changeant un seul utilisateur dans le Dockerfile, tu as considérablement réduit ce qu'un attaquant peut faire s'il parvient à exécuter du code dans ce conteneur. Il ne peut plus lire les fichiers système sensibles, modifier les configurations du système, ou escalader ses privilèges facilement.

---

## Points clés

- Les images populaires tournent souvent en root par défaut – c'est un choix de confort, pas de sécurité
- L'instruction `USER` dans le Dockerfile définit le contexte d'exécution du conteneur
- Un utilisateur dédié non-root limite l'accès aux fichiers, processus et ressources système
- `--read-only` combiné à `--tmpfs /tmp` est la configuration de référence pour les conteneurs de production
- Ces protections ne sont pas optionnelles – elles font partie du standard de sécurité des conteneurs
