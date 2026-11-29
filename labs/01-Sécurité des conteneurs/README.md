# Sécurité des conteneurs — Ateliers 01 à 04 (Jour 1)

> **Modules Dawan couverts :**
> **1 — Comprendre les risques et principes de sécurité des conteneurs**
> **2 — Sécuriser les images, registres et exécutions Docker**

Ce bloc se déroule **entièrement en Docker**, sur l'EC2 `bootstrap` : aucun cluster Kubernetes n'est nécessaire. Tu y suis le Campus Summer Portal (`campus-app/`) de l'analyse de ses risques jusqu'à un pipeline qui refuse de publier une image non conforme.

## Objectifs officiels visés

1. **Comprendre les risques propres aux conteneurs** et aux orchestrateurs (ateliers 01 à 03).
2. **Appliquer les bonnes pratiques de sécurisation des images et des registres** (ateliers 02 à 04).
3. **Intégrer des contrôles de sécurité dans les pipelines CI/CD** liés aux conteneurs (ateliers 03 et 04).

## Les ateliers

| Atelier | Titre | Contenu | Durée |
| :---: | :--- | :--- | :---: |
| **[01](./Atelier-01-Risques-Conteneurs/README.md)** 🎯 | Analyser les risques d'une architecture conteneurisée | Conteneur vs VM, root, outils exposés, ports, secrets, CIS Docker Benchmark → `RISQUES.md` (fil rouge Module 1) | ≈ 45 min |
| **[02](./Atelier-02-Durcir-Image-Execution/README.md)** | Durcir l'image et l'exécution des conteneurs | Images épinglées par digest, build multi-étapes, non-root, `.dockerignore`, capabilities, volumes et socket Docker, compose durci au réseau cloisonné | ≈ 75 min |
| **[03](./Atelier-03-Secrets-Vulnerabilites-Registre/README.md)** | Secrets, vulnérabilités et registre privé | Fuite par `ENV`/`ARG`/couches, secrets à l'exécution, Trivy, seuil bloquant et exceptions datées, GHCR avec jeton minimal, tag contre digest | ≈ 75 min |
| **[04](./Atelier-04-Pipeline-Politique-Images/README.md)** 🎯 | Pipeline sécurisé et politique d'analyse d'images | GitHub Actions build → analyse du Dockerfile → scan bloquant → push par digest, régression rejetée → `POLITIQUE-ANALYSE-IMAGES.md` (fil rouge Module 2) | ≈ 55 min |

🎯 : atelier fil rouge, qui produit un livrable évalué.

## Chaque atelier est indépendant

Les ateliers racontent une histoire continue, mais aucun ne suppose que le précédent a été fait. L'**Étape 0** de chaque atelier lance les deux scripts de son dossier `scripts/starter/` :

- `01-installer-prerequis.sh` vérifie les outils de base de `bootstrap` et installe ceux dont l'atelier a besoin (versions épinglées, empreintes SHA-256 vérifiées, relançable) ;
- `02-preparer-environnement.sh` recrée le point de départ exact de l'atelier (copie fraîche de campus-app, fichiers de l'atelier précédent rangés dans `scripts/starter/fichiers/`, images construites, pile démarrée…). Il **sauvegarde** d'abord ton `~/campus-app` dans `~/campus-app.sauvegarde-<date>` et reprend ton `securite/RISQUES.md`.

Tu peux donc rattraper un retard ou recommencer un atelier à tout moment. Prérequis communs : l'EC2 `bootstrap` de l'[atelier 00](../00-Installation-Cluster/README.md) (Docker, `git`, `jq`, `curl`), le dépôt de formation cloné dans `~/formation`, et un compte GitHub personnel pour les ateliers 03 et 04.

## Livrables du bloc

| Livrable | Produit à | Réutilisé |
| :--- | :--- | :--- |
| `~/campus-app/securite/RISQUES.md` : au moins 8 risques prouvés, rattachés au CIS Docker Benchmark, priorisés | Atelier 01, colonne « Corrigé en » tenue à jour aux ateliers 02 à 04 | Modules 3 et 4 (risques Kubernetes), plan de durcissement du Module 5 |
| `backend/Dockerfile` durci (JRE Alpine par digest, UID 10001, JAR en lecture seule, `HEALTHCHECK`) et `docker-compose.securise.yml` | Ateliers 02 et 03 | Atelier 04 (pipeline) |
| Pipeline `.github/workflows/image-backend.yml` dans le dépôt privé `campus-app-securite`, avec rejet constaté d'une régression | Atelier 04 | Chaîne de contrôle du Module 4 |
| `~/campus-app/securite/POLITIQUE-ANALYSE-IMAGES.md` | Atelier 04 | Modules 4 et 5 |
