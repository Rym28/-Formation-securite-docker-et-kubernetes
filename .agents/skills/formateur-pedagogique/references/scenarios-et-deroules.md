# Modèles & Templates de Déroulés Pédagogiques

## Template : Conducteur Pédagogique Minuté (Guide de l'Animateur)

Utilisez ce modèle pour structurer chaque module de formation de façon opérationnelle :

```markdown
# FICHE CONDUCTEUR PÉDAGOGIQUE

**Titre de la formation** : [Ex: Kubernetes Fondamentaux & Production]
**Public cible** : [Ex: Développeurs, Administrateurs Sys, DevOps]
**Prérequis** : [Ex: Connaissances Linux de base, notions de conteneurisation Docker]
**Durée totale** : [Ex: 2 jours (14 heures)]

---

### Séquence 1 : Introduction & Fondamentaux de l'Architecture (09h00 - 10h30)

| Horaires | Étape / Sous-thème | Objectif Pédagogique | Activité Apprenant | Méthode & Modalité | Supports & Outils | Rôle de l'Animateur |
| :---: | :--- | :--- | :--- | :--- | :--- | :--- |
| **09h00 - 09h25** | Accueil & Brise-glace | Créer le climat de confiance et clarifier les attentes | Tour de table "Mon premier bug en prod" + post-its attentes | Active / Échange | Miro / Tableau blanc | Facilitateur, note les attentes |
| **09h25 - 09h40** | Architecture du Cluster | Identifier les composants du Control Plane et Worker Nodes | Écoute active, quiz d'association flash | Interrogative / Déductive | Slides 1 à 8, Schéma dynamique | Questionne et fait émerger les rôles |
| **09h40 - 10h15** | TP 1 : Déploiement guidé | Créer un premier Pod et analyser son cycle de vie | Manipulation en binôme sur console cloud | Active / Expérientielle | Fiche TP 1, Console / kubectl | Circule, aide sans donner la solution directe |
| **10h15 - 10h30** | Débriefing TP 1 | Valider la compréhension des commandes clés | Restitution des pièges rencontrés par un binôme volontaire | Collective | Tableau de synthèse | Ancre les 3 messages clés |
| **10h30 - 10h45** | **PAUSE** | Assimilation cognitive | Détente / Pause café | - | - | - |
```

---

## Template : Fiche d'Activité / Travail Pratique (Lab)

```markdown
# LAB PRATIQUE : [Titre du Lab]

### Objectif Opérationnel
À la fin de ce lab, vous serez capable de :
- [Verbe d'action univoque + condition + critère]

### Durée estimée : [XX] minutes (Travail individuel / binôme)

### Contexte Métier
[Description d'une situation professionnelle réelle où ce problème se pose]

### Prérequis techniques
- [Outil ou accès nécessaire]

### Consignes Étape par Étape
1. **Étape 1** : ...
2. **Étape 2** : ...
3. **Étape 3 (Défi Bonus)** : ...

### Auto-évaluation (Critères de succès)
- [ ] Le service répond avec un code HTTP 200 sur le port attendu.
- [ ] Le pod redémarre automatiquement en cas d'échec simulé.
- [ ] Aucun secret n'apparaît en clair dans le code source.
```
