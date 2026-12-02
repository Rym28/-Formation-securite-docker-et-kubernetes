# Cahier des ateliers — Sécuriser Docker et Kubernetes

Ce cahier regroupe les **14 ateliers pratiques** et les **ateliers fil rouge des Modules 3 à 5** de la formation Dawan « Sécuriser Docker et Kubernetes » (3 jours). Ils suivent une seule application, le **Campus Summer Portal** (`campus-app/`), de son analyse de risques jusqu'au plan de durcissement final.

---

## Le fil rouge — Campus Summer Portal

| Composant | Rôle | Image d'origine |
| :--- | :--- | :--- |
| `campus-frontend` | Site statique NGINX, relaie `/api/*` vers le backend | `regaieg/campus:frontend-1.0.0` |
| `campus-backend` | API REST Spring Boot | `regaieg/campus:backend-1.0.0` |
| `campus-postgres` | Base de données des stages et candidatures | `postgres:16-alpine` |

La version livrée est **volontairement non durcie**. Tu travailles toujours dans ta copie `~/campus-app`, jamais dans le dépôt de formation.

---

## Organisation des ateliers

- Les ateliers sont rangés dans **4 dossiers**, un par bloc du programme : `01-Sécurité des conteneurs`, `02-Sécurité Kubernetes`, `03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision`, `04-Limiter-Impact-Compromission-Amelioration-Continue`. Chaque dossier a son propre `README.md` (objectifs, ateliers, livrables).
- Chaque atelier suit l'histoire du précédent, mais il est **indépendant** : son **Étape 0** lance les scripts de son dossier `scripts/starter/` :
  - `01-installer-prerequis` installe les outils dont il a besoin (versions épinglées, empreintes vérifiées) ;
  - `02-preparer-environnement` prépare son point de départ (copie de campus-app, déploiement…), en sauvegardant ton travail précédent ;
  - chaque script existe en `.ps1` (**Windows PowerShell**) et en `.sh` (**Linux / macOS**) ; une commande identique dans les deux systèmes (fonctions de `env`, `kubectl`, `helm`, chemins en `$HOME/…`) n'est écrite qu'une fois ; quand elle diffère, le README donne les deux variantes.
- Tu travailles **depuis ton poste** : Docker Desktop pour le Module 1, puis le cluster AWS piloté à distance par `kubectl` et `helm` (fichier `KUBECONFIG` produit par l'atelier 00).
- Les fichiers fournis (avec parfois des trous à compléter) sont à **inspecter dans VS Code** avant de les utiliser : les premières questions de chaque atelier portent sur eux.
- Tu peux donc faire n'importe quel atelier seul, ou reprendre après un retard : seul le cluster de l'atelier 00 est un prérequis.
- Chaque exercice contient des **indices repliés** : ouvre-les seulement si tu bloques.
- Chaque atelier se termine par ses **critères de validation**. Les ateliers marqués 🎯 sont les ateliers fil rouge des modules : ils produisent un livrable évalué.

---

## Comment lire un atelier

Deux repères reviennent dans tous les ateliers : ce que tu **fais**, et ce à quoi tu **réfléchis**.

**▶️ À faire :** une consigne. Elle annonce la commande ou la manipulation qui suit.

Les questions sont dans des encadrés. Leur étiquette te dit quel genre de réflexion on attend de toi :

| Étiquette | Ce qu'on attend de toi | Exemple |
| :--- | :--- | :--- |
| 🔮 **Ton pari** | Prédire le résultat **avant** de lancer la commande. Note ton pari, puis compare. | « Sur 30 pods demandés, combien vont réellement démarrer ? » |
| 🕵️ **Enquête** | Chercher la réponse dans un fichier fourni, ouvert dans VS Code. | « Lis le script comme un auditeur : quelles questions pose-t-il au pod ? » |
| 🎭 **Dans la peau de l'attaquant** | Changer de point de vue : que ferait un attaquant de ce que tu viens de voir ? | « Tu as un shell root dans le backend : qu'en fais-tu ? » |
| ⚖️ **Tu tranches** | Choisir entre A, B et C, et savoir justifier ton choix. | « Pourquoi `baseline` en enforce, et pas directement `restricted` ? » |
| 💥 **Et si… ?** | Imaginer un incident ou une erreur, et en prévoir les conséquences. | « Quelqu'un supprime une NetworkPolicy par erreur : qu'est-ce qui s'ouvre ? » |
| 🪤 **Question piège** | Une question dont la réponse évidente est fausse : prends le temps de vérifier. | « Quelle ligne fait passer les mots de passe en variables à 0 ? » |

Il n'y a pas de mauvaise réponse à un pari : il sert à rendre le résultat surprenant, donc mémorable. Les réponses sont discutées avec le formateur.

Trois autres repères :

- **⭐ devant une étiquette** (`⭐ 🕵️ Enquête`) : question **essentielle**, débriefée en groupe ; ce sont les seules affichées dans le fil de l'exercice, avec les paris. Les autres questions sont repliées en fin d'exercice, dans **💬 Pour aller plus loin** : à ouvrir si tu as le temps.
- **🔧 Ce que fait cette fonction** (encadré replié) : certaines commandes de l'atelier sont des fonctions chargées par `env`, pour t'éviter de longues lignes. Déplie l'encadré pour voir les vraies commandes `kubectl`, `helm` ou `docker` qu'elles lancent, et que tu réutiliseras chez toi.
- **(facultatif)** dans un titre : partie à faire si tu as le temps ; la suite ne dépend pas d'elle.

Chaque module se termine par un **🧠 Quiz de fin de module** de 5 questions, à la fin de son atelier fil rouge 🎯 : il te permet de vérifier, seul, ce que tu as retenu.

---

## Environnement

Avant le premier atelier sur Kubernetes : **[Atelier 00 — Installation du cluster](./00-Installation-Cluster/README.md)** (kubeadm, 1 control plane + 2 workers, CNI Calico). C'est le **seul cluster** de la formation.

---

## Jour 1 — Conteneurs Docker (Modules 1 et 2)

| Atelier | Titre | Contenu |
| :---: | :--- | :--- |
| **[01](./01-S%C3%A9curit%C3%A9%20des%20conteneurs/Atelier-01-Risques-Conteneurs/README.md)** 🎯 | Analyser les risques d'une architecture conteneurisée | Conteneur vs VM, root, outils exposés, ports, secrets, CIS Docker → `RISQUES.md` |
| **[02](./01-S%C3%A9curit%C3%A9%20des%20conteneurs/Atelier-02-Durcir-Image-Execution/README.md)** | Durcir l'image et l'exécution des conteneurs | Images épinglées par digest, multi-étapes, non-root, `.dockerignore`, capabilities, volumes, compose durci |
| **[03](./01-S%C3%A9curit%C3%A9%20des%20conteneurs/Atelier-03-Secrets-Vulnerabilites-Registre/README.md)** | Secrets, vulnérabilités et registre privé | Fuite par `ENV`/`ARG`/couches, secrets à l'exécution, Trivy et seuils, GHCR et jeton minimal, digest |
| **[04](./01-S%C3%A9curit%C3%A9%20des%20conteneurs/Atelier-04-Scans-Images-CI-CD/README.md)** | Intégrer les scans d'images dans la chaîne CI/CD pour limiter les vulnérabilités en production | Pipeline build → Hadolint → scan Trivy bloquant → push par digest, preuve du blocage, scan des pull requests en lecture seule, rescan quotidien des images en production avec ticket automatique, Dependabot |
| **[05](./01-S%C3%A9curit%C3%A9%20des%20conteneurs/Atelier-05-Fil-Rouge-Dockerfile-Politique/README.md)** 🎯 | Atelier fil rouge : durcir un Dockerfile existant et définir une politique de scan d'images adaptée | Durcissement en autonomie du Dockerfile de `campus-notifier` (cahier des charges, Hadolint, Trivy, auto-évaluation en 13 points), politique de scan par classe d'images → `POLITIQUE-ANALYSE-IMAGES.md`, seuils par classe appliqués à la chaîne CI/CD |

## Jour 2 — Cluster Kubernetes et analyse statique (Modules 3 et 4)

| Atelier | Titre | Contenu |
| :---: | :--- | :--- |
| **[06](./02-S%C3%A9curit%C3%A9%20Kubernetes/Atelier-06-Acces-Cluster-API-RBAC/README.md)** | Protéger l'accès au cluster : API server, Secrets et RBAC | Surface d'attaque, vol de token, chiffrement etcd, ServiceAccounts, rôles d'équipe, identité CI |
| **[07](./02-S%C3%A9curit%C3%A9%20Kubernetes/Atelier-07-Pods-Durcis-NetworkPolicies/README.md)** | Durcir les pods et cloisonner le réseau | Pod Security Admission `restricted`, `securityContext`, NetworkPolicies zero trust |
| **[08](./02-S%C3%A9curit%C3%A9%20Kubernetes/Atelier-08-Admission-Modele-Entreprise/README.md)** | Contrôle d'admission avec Gatekeeper et compromission rejouée | Gatekeeper (pas de `latest`, ressources obligatoires, audit), compromission du frontend rejouée |
| **[Fil rouge M3](./02-S%C3%A9curit%C3%A9%20Kubernetes/Atelier-Fil-Rouge-Module-3-Modele-RBAC-NetPol/README.md)** 🎯 | Atelier fil rouge du Module 3 : proposer un modèle de RBAC et de Network Policies pour un cluster Kubernetes d'entreprise | Modèle en autonomie (14 exigences), auto-évaluation → `MODELE-RBAC-NETPOL.md` + manifests |
| **[09](./03-Int%C3%A9grer%20la%20s%C3%A9curit%C3%A9%20Kubernetes%20dans%20les%20pipelines%20et%20la%20supervision/Atelier-09-Analyse-Statique-Helm-Terraform/README.md)** | Analyser les manifests, le chart Helm et le Terraform | Kubesec, Checkov, tfsec, politique maison |

## Jour 3 — Supervision, compromission et amélioration continue (Modules 4 et 5)

| Atelier | Titre | Contenu |
| :---: | :--- | :--- |
| **[10](./03-Int%C3%A9grer%20la%20s%C3%A9curit%C3%A9%20Kubernetes%20dans%20les%20pipelines%20et%20la%20supervision/Atelier-10-Logs-Audit-Metriques/README.md)** | Centraliser logs, événements, audit logs et métriques | Loki, événements du cluster, audit logs, Prometheus et alertes |
| **[11](./03-Int%C3%A9grer%20la%20s%C3%A9curit%C3%A9%20Kubernetes%20dans%20les%20pipelines%20et%20la%20supervision/Atelier-11-Falco-Chaine-Controle/README.md)** | Détecter une attaque avec Falco, corréler et remédier | Falco, routage des alertes, corrélation avec l'audit, remédiation par le chart durci |
| **[Fil rouge M4](./03-Int%C3%A9grer%20la%20s%C3%A9curit%C3%A9%20Kubernetes%20dans%20les%20pipelines%20et%20la%20supervision/Atelier-Fil-Rouge-Module-4-Chaine-Controle/README.md)** 🎯 | Atelier fil rouge du Module 4 : définir une chaîne de contrôle de sécurité de la build à la production pour les déploiements Kubernetes | Chaîne de contrôle en autonomie (14 exigences), auto-évaluation → `CHAINE-CONTROLE.md` |
| **[12](./04-Limiter-Impact-Compromission-Amelioration-Continue/Atelier-12-Contenir-Compromission/README.md)** | Cloisonner pour contenir une compromission | Quotas, LimitRange, PDB, anti-affinité, compromission avant/après |
| **[13](./04-Limiter-Impact-Compromission-Amelioration-Continue/Atelier-13-Mises-A-Jour-Vulnerabilites/README.md)** | Mettre à jour et gérer les vulnérabilités | Inventaire, priorisation, rolling update et rollback, drain de nœud |
| **[14](./04-Limiter-Impact-Compromission-Amelioration-Continue/Atelier-14-Audit-Plan-Durcissement/README.md)** | Auditer le cluster, Docker, le chart et les images, et programmer les audits | kube-bench, Docker Bench, `trivy config`, revue périodique des images |
| **[Fil rouge M5](./04-Limiter-Impact-Compromission-Amelioration-Continue/Atelier-Fil-Rouge-Module-5-Plan-Durcissement/README.md)** 🎯 | Atelier fil rouge final : construire un plan de durcissement par étapes pour un environnement Docker / Kubernetes existant | Contexte hérité `campus-legacy`, phase 1 appliquée, relecture en binôme → `PLAN-DURCISSEMENT.md` + feuille de route |
