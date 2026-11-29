# Lab 01 — Surface d'attaque des images Docker

---

## Objectif

Quand tu déploies une application dans un conteneur Docker, tu ne livres pas seulement ton code. Tu livres **tout ce que l'image contient** — un système d'exploitation complet, des outils système, des compilateurs, des gestionnaires de paquets, des bibliothèques. Tout cela est accessible à l'intérieur du conteneur dès qu'il tourne.

La question de sécurité n'est pas "mon code est-il propre ?". La question est : **"si quelqu'un pénètre dans mon conteneur, qu'est-ce qu'il trouve ?"**

Dans ce lab, tu vas :
- Mesurer précisément le contenu d'une image populaire utilisée dans des millions de projets
- Identifier chaque outil présent comme un vecteur d'attaque potentiel
- Comprendre pourquoi un conteneur qui tourne en root est une bombe à retardement
- Comparer côte à côte deux images Node.js pour quantifier la réduction de surface d'attaque
- Voir concrètement ce qu'un attaquant peut faire avec les outils disponibles dans le conteneur

La règle d'or du durcissement par image : **tout ce qui est dans l'image est une arme potentielle. Ce qui n'y est pas ne peut pas être utilisé.**

---

## Étape 1 — Télécharger l'image officielle Node.js

**Objectif :** obtenir l'image de référence pour mesurer sa surface d'attaque réelle.

Télécharge l'image depuis Docker Hub :

```bash
docker pull node:18
```

Docker télécharge l'image depuis Docker Hub. Observe la progression — plusieurs couches se téléchargent en parallèle. Chaque couche correspond à une étape de construction de l'image.

---

## Étape 2 — Observer la taille de l'image

**Objectif :** prendre conscience du volume réel d'une image "officielle" en production.

Affiche la taille de l'image :

```bash
docker images node:18
```

<details open>
<summary><strong>Point de contrôle — Que vois-tu dans la colonne SIZE ?</strong></summary>

- A) Environ 1 Mo — c'est juste Node.js
- B) Environ 50 Mo — Node.js + quelques dépendances
- C) Environ 1 Go — un système d'exploitation complet avec des centaines d'outils

<details>
<summary><strong>Réponse</strong></summary>

**C — environ 1 Go.**

Cette image n'est pas "juste Node.js". Elle embarque Debian complet : un système d'exploitation entier, des centaines de paquets, des compilateurs C/C++, des outils réseau, des gestionnaires de paquets. Tout ça est accessible à l'intérieur du conteneur.

</details>
</details>

---

## Étape 3 — Inspecter les couches de l'image

**Objectif :** visualiser comment l'image a été construite couche par couche, et comprendre ce que chaque couche ajoute.

Affiche l'historique des couches :

```bash
docker image history node:18
```

Cette commande affiche chaque **couche** de l'image — chaque instruction Dockerfile qui a été exécutée lors de sa construction. Une couche = une opération = du contenu ajouté dans l'image finale.

<details open>
<summary><strong>Point de contrôle — Combien de couches comptes-tu ?</strong></summary>

- A) 1 à 3 couches — Node.js a juste été téléchargé et décompressé
- B) 5 à 8 couches — Node.js + quelques configurations système
- C) 10 couches ou plus — des installations OS, des scripts, des configurations en cascade

<details>
<summary><strong>Réponse</strong></summary>

**C — 10 couches ou plus.**

Chaque couche représente une opération de construction : installation de paquets OS, configuration du système, téléchargement de Node.js, configuration de npm. Toutes ces couches sont empaquetées dans l'image finale. Chaque couche peut contenir des fichiers, des binaires, des secrets accidentellement inclus.

</details>
</details>

---

## Étape 4 — Identifier l'utilisateur qui exécute le conteneur

**Objectif :** vérifier sous quel compte système le conteneur s'exécute par défaut, et comprendre les implications si une faille est exploitée.

Lance le conteneur et identifie immédiatement sous quel utilisateur il s'exécute :

```bash
docker run --rm -it node:18 bash
```

Tu es maintenant **à l'intérieur** du conteneur. Exécute :

```bash
whoami
```

<details open>
<summary><strong>Point de contrôle — Quel utilisateur es-tu dans le conteneur ?</strong></summary>

- A) Un utilisateur sans privilèges (`node`, `appuser`, ou similaire)
- B) `root` — l'administrateur absolu du système
- C) L'utilisateur de la machine hôte (`ubuntu`)

<details>
<summary><strong>Réponse</strong></summary>

**B — tu es `root`.**

Par défaut, les processus dans un conteneur Docker s'exécutent en tant que `root`. C'est l'utilisateur le plus puissant du système. Si un attaquant parvient à exécuter du code arbitraire dans ce conteneur, il le fait avec les droits root — il peut lire tous les fichiers, modifier la configuration, exfiltrer des données, et selon la configuration du système, potentiellement s'échapper du conteneur vers l'hôte.

</details>
</details>

---

## Étape 5 — Inventorier les outils disponibles

**Objectif :** lister les outils disponibles dans le conteneur qui pourraient être détournés par un attaquant.

Toujours dans le conteneur, vérifie si `curl` est présent — il permet de télécharger des fichiers ou exfiltrer des données :

```bash
which curl
```

Vérifie si `apt` est présent — il permet d'installer n'importe quel outil supplémentaire :

```bash
which apt
```

Affiche les processus en cours :

```bash
ps aux | head -10
```

<details open>
<summary><strong>Point de contrôle — Ces outils représentent-ils une surface d'attaque ?</strong></summary>

- A) Non — ce sont des outils légitimes nécessaires à l'application
- B) Seulement `curl` est dangereux, `apt` est inoffensif
- C) Tous peuvent être détournés — un attaquant n'a besoin d'installer rien de plus

<details>
<summary><strong>Réponse</strong></summary>

**C — tous constituent une surface d'attaque.**

- `curl` permet de télécharger des outils malveillants ou d'exfiltrer des données vers un serveur distant
- `apt` permet d'installer n'importe quel outil supplémentaire — un keylogger, un scanner réseau, un reverse shell

Un attaquant qui entre dans ce conteneur n'a pas besoin d'apporter ses propres outils. **Tu les lui as déjà livrés.**

</details>
</details>

Sortir du conteneur :

```bash
exit
```

---

## Étape 6 — Comparer les couches des deux images

**Objectif :** mesurer concrètement la différence de surface d'attaque entre l'image standard et la version minimaliste Alpine — en nombre de couches par rapport à node:18.

Télécharge maintenant la version minimaliste et compare point par point le nombre de couches par rapport à node:18 :

```bash
docker pull node:18-alpine
```

Affiche les deux images côte à côte :

```bash
docker images | grep node
```

Compare le nombre de couches :

```bash
echo "=== Couches node:18 ===" && docker image history node:18 | wc -l
echo "=== Couches node:18-alpine ===" && docker image history node:18-alpine | wc -l
```

<details open>
<summary><strong>Point de contrôle — Quelle est la différence de taille et de nombre de couches ?</strong></summary>

- A) Alpine est légèrement plus petite, la différence est minime (10 à 20 %)
- B) Alpine est 3 à 5 fois plus petite avec légèrement moins de couches
- C) Alpine est 10 à 20 fois plus petite avec significativement moins de couches

<details>
<summary><strong>Réponse</strong></summary>

**C — Alpine est 10 à 20 fois plus petite.**

`node:18` pèse environ 1 Go (Debian complet). `node:18-alpine` pèse environ 50 à 80 Mo (Alpine Linux minimaliste). Moins de couches = moins d'opérations lors de la construction = moins de surface d'attaque potentielle à chaque étape.

</details>
</details>

---

## Étape 7 — Explorer l'image minimaliste dans chaque container

**Objectif :** entrer dans le conteneur Alpine et constater directement l'absence des outils dangereux présents dans node:18.

Lance un shell dans le conteneur Alpine :

```bash
docker run --rm -it node:18-alpine sh
```

Vérifie l'utilisateur courant dans le conteneur :

```bash
whoami
```

Vérifie si les outils réseau sont présents :

```bash
which curl
which apt
```

Affiche le contenu du fichier de configuration réseau pour voir ce qui est disponible :

```bash
cat /etc/os-release
```

<details open>
<summary><strong>Point de contrôle — Qu'est-ce qui est absent dans Alpine par rapport à Debian ?</strong></summary>

- A) Rien — Alpine a les mêmes outils, juste compressés différemment
- B) `bash` est absent (remplacé par `sh`), `apt` n'existe pas, bien moins de binaires disponibles
- C) Alpine est inutilisable — il manque trop de choses pour faire tourner Node.js

<details>
<summary><strong>Réponse</strong></summary>

**B.**

Alpine utilise `ash`/`sh` à la place de `bash`, `apk` à la place de `apt`, et embarque beaucoup moins de binaires système. Node.js fonctionne parfaitement — ce qui manque, c'est précisément tout ce dont un attaquant aurait besoin : les outils réseau avancés, les compilateurs, les gestionnaires de paquets capables d'installer des outils supplémentaires.

</details>
</details>

```bash
exit
```

---

## Nettoyage

```bash
docker rmi $(docker images -q --filter "dangling=true") 2>/dev/null || true
```

## Ce qui vient de se passer

Tu as inspecté une image Docker avec les yeux d'un attaquant. Ce que tu as découvert, c'est qu'une image "officielle" n'est pas une boîte noire minimaliste. C'est un système d'exploitation entier, livré avec des centaines d'outils dont la grande majorité n'a rien à voir avec l'exécution de l'application.

Chaque binaire présent est une arme potentielle. En passant à Alpine, tu as divisé la taille par 15 et éliminé la quasi-totalité des vecteurs d'attaque — sans modifier une seule ligne de code applicatif.

---

## Points clés

- Une image Docker est un système d'exploitation complet, pas juste un binaire applicatif
- Tout binaire présent dans l'image est disponible pour un attaquant qui obtient l'exécution de code
- Un conteneur qui tourne en `root` par défaut donne un accès total à l'attaquant
- Alpine réduit la surface d'attaque par un facteur 10 à 20 sans impact sur le fonctionnement
- Le choix de l'image de base est la première et la plus importante décision de sécurité d'un projet conteneurisé
