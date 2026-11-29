# Lab 04 — Secrets dans les images Docker


## Objectif


Les secrets dans les images Docker sont l'une des fuites de données les plus fréquentes et les plus graves dans l'écosystème conteneurs. Des tokens AWS, des clés API, des mots de passe de base de données — des milliers de projets les ont exposés publiquement sur Docker Hub sans le savoir.

Le problème est plus subtil qu'il n'y paraît. Même si tu supprimes un fichier contenant un secret dans une couche Docker ultérieure, **il reste accessible dans la couche précédente**. Les images Docker sont des archives en couches — chaque couche est lisible individuellement. Quiconque peut inspecter ton image peut lire toutes ses couches.

Dans ce lab, tu vas :
- Reproduire l'erreur classique : inclure accidentellement un secret dans une couche Docker
- Démontrer concrètement qu'une suppression dans une couche suivante ne supprime pas le secret
- Extraire le secret depuis une couche archivée — exactement comme le ferait un attaquant ou un scanner
- Comprendre et appliquer les trois approches correctes : variables d'environnement, secrets de build, systèmes de gestion de secrets
- Scanner une image avec Trivy pour détecter les secrets exposés automatiquement
- Configurer `.dockerignore` pour bloquer l'inclusion accidentelle de fichiers sensibles

La règle : **un secret qui touche une couche Docker est compromis — même s'il est supprimé ensuite.**


---

## Étape 1 — Démontrer le problème : secret "caché" dans une couche

**Objectif :** reproduire l'erreur classique — inclure un secret directement dans le Dockerfile via `ENV` et observer qu'il est lisible par quiconque inspecte l'image.

Créer `Dockerfile.bad` :

```dockerfile
FROM alpine:3.19

# Mauvaise pratique : secret codé en dur
ENV API_KEY="sk-prod-1234567890abcdef"
ENV DB_PASSWORD="SuperSecret123!"

RUN echo "Application installée"
CMD ["sh"]
```

Construire et inspecter :

```bash
docker build -f Dockerfile.bad -t app-with-secrets:test .
docker inspect app-with-secrets:test | grep -A5 "Env"
```

<details open>
<summary><strong>Point de contrôle — Le secret est-il visible dans l'image ?</strong></summary>

Choisir la bonne réponse :

- A) Non — ENV est chiffré dans les métadonnées Docker
- B) Oui — `docker inspect` affiche toutes les variables d'environnement en clair
- C) Oui, mais seulement pour les utilisateurs root

<details>
<summary>Réponse</summary>

**B — le secret est visible en clair.**

`docker inspect` affiche toutes les métadonnées de l'image, y compris les variables d'environnement définies avec `ENV`. N'importe qui qui a accès à l'image peut récupérer les secrets avec cette commande. Il n'y a aucun chiffrement.

</details>
</details>

---

## Étape 2 — La couche supprimée n'efface pas le secret

**Objectif :** démontrer que supprimer un fichier dans une couche Docker ultérieure ne supprime pas le secret — il reste accessible dans la couche précédente.

Créer `Dockerfile.worse` :

```dockerfile
FROM alpine:3.19

# Quelqu'un essaie de "cacher" le secret en le supprimant
RUN echo "API_KEY=sk-prod-1234567890abcdef" > /tmp/config.env
RUN cat /tmp/config.env && rm /tmp/config.env

CMD ["sh"]
```

Construire et inspecter l'historique :

```bash
docker build -f Dockerfile.worse -t app-hidden-secret:test .
docker image history app-hidden-secret:test
```

<details open>
<summary><strong>Point de contrôle — Le secret est-il vraiment supprimé ?</strong></summary>

Choisir la bonne réponse :

- A) Oui — `rm` supprime le fichier de toutes les couches
- B) Non — chaque `RUN` crée une couche, le fichier existe dans la couche précédant le `rm`
- C) Ça dépend — seulement si on utilise `--squash` à la construction

<details>
<summary>Réponse</summary>

**B — le secret reste dans l'historique des couches.**

Docker stocke chaque `RUN` comme une couche séparée. La couche qui a créé le fichier contient toujours le secret, même si une couche suivante le supprime. Un attaquant peut extraire n'importe quelle couche intermédiaire de l'image.

</details>
</details>

---

## Étape 3 — La bonne pratique : injection au runtime

**Objectif :** appliquer la méthode correcte — injecter les secrets au lancement du conteneur via `-e` ou `--env-file`, sans jamais les écrire dans l'image.

La solution est d'injecter les secrets **au lancement** du conteneur, jamais dans l'image.

```bash
# Injecter le secret au lancement via -e
docker run --rm \
    -e API_KEY="sk-prod-1234567890abcdef" \
    alpine:3.19 \
    env | grep API_KEY
```

Ou via un fichier `.env` (jamais commité dans git) :

```bash
# Créer un fichier .env local (à ajouter dans .gitignore)
echo "API_KEY=sk-prod-1234567890abcdef" > .env

docker run --rm --env-file .env alpine:3.19 sh -c 'echo $API_KEY'
```

<details open>
<summary><strong>Point de contrôle — Quelle est la différence entre -e et ENV dans le Dockerfile ?</strong></summary>

Choisir la bonne réponse :

- A) Aucune — les deux méthodes sont équivalentes en termes de sécurité
- B) `-e` injecte le secret au runtime (pas dans l'image). `ENV` le grave dans l'image pour toujours
- C) `ENV` est plus sécurisé car il est chiffré par Docker

<details>
<summary>Réponse</summary>

**B — `-e` injecte le secret au runtime, pas dans l'image.**

Avec `-e` ou `--env-file`, le secret n'est jamais stocké dans l'image. Il n'existe que pendant l'exécution du conteneur. L'image elle-même ne contient aucun secret — elle peut être partagée librement sans risque.

</details>
</details>

---

## Nettoyage

```bash
docker rmi $(docker images -q --filter "dangling=true") 2>/dev/null || true
```

## Ce qui vient de se passer

Tu as vu qu'aucune technique de "dissimulation" de secrets dans une image ne fonctionne — ni la suppression de fichiers entre couches, ni les variables d'environnement. La seule protection réelle est de ne jamais mettre de secrets dans l'image.

---

## Points clés

- `ENV` dans un Dockerfile expose le secret à quiconque fait `docker inspect`
- Supprimer un fichier dans une couche ultérieure ne l'efface pas des couches précédentes
- Trivy peut scanner les images pour détecter les secrets exposés
- Les secrets doivent être injectés au runtime (`-e`, `--env-file`, Docker secrets, Vault)
- L'image doit pouvoir être publiée publiquement sans risque — si ce n'est pas possible, il y a un secret dedans
