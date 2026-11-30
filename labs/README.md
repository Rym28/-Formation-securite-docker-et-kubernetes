# Cahier des ateliers — Sécuriser Docker et Kubernetes

Ce cahier regroupe les **14 ateliers pratiques** de la formation Dawan « Sécuriser Docker et Kubernetes » (3 jours). Ils suivent une seule application, le **Campus Summer Portal** (`campus-app/`), de son analyse de risques jusqu'au plan de durcissement final.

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
- Chaque atelier dure **45 à 85 min** et suit l'histoire du précédent, mais il est **indépendant** : son **Étape 0** lance les scripts de son dossier `scripts/starter/` :
  - `01-installer-prerequis` installe les outils dont il a besoin (versions épinglées, empreintes vérifiées) ;
  - `02-preparer-environnement` prépare son point de départ (copie de campus-app, déploiement…), en sauvegardant ton travail précédent ;
  - chaque script existe en `.ps1` (**Windows PowerShell**) et en `.sh` (**Linux / macOS**) ; quand une commande diffère, le README la donne dans les deux variantes.
- Tu travailles **depuis ton poste** : Docker Desktop pour le Module 1, puis le cluster AWS piloté à distance par `kubectl` et `helm` (fichier `KUBECONFIG` produit par l'atelier 00).
- Les fichiers fournis (avec parfois des trous à compléter) sont à **inspecter dans VS Code** avant de les utiliser : les premières questions de chaque atelier portent sur eux.
- Tu peux donc faire n'importe quel atelier seul, ou reprendre après un retard : seul le cluster de l'atelier 00 est un prérequis.
- Chaque exercice contient des questions **« À toi de répondre »** et des **indices repliés** : ouvre-les seulement si tu bloques.
- Chaque atelier se termine par ses **critères de validation**. Les ateliers marqués 🎯 sont les ateliers fil rouge des modules : ils produisent un livrable évalué.

---

## Environnement

Avant le premier atelier sur Kubernetes : **[Atelier 00 — Installation du cluster](./00-Installation-Cluster/README.md)** (kubeadm, 1 control plane + 2 workers, CNI Calico). C'est le **seul cluster** de la formation.

---

## Jour 1 — Conteneurs Docker (Modules 1 et 2)

| Atelier | Titre | Contenu | Durée |
| :---: | :--- | :--- | :---: |
| **[01](./01-S%C3%A9curit%C3%A9%20des%20conteneurs/Atelier-01-Risques-Conteneurs/README.md)** 🎯 | Analyser les risques d'une architecture conteneurisée | Conteneur vs VM, root, outils exposés, ports, secrets, CIS Docker → `RISQUES.md` | ≈ 45 min |
| **[02](./01-S%C3%A9curit%C3%A9%20des%20conteneurs/Atelier-02-Durcir-Image-Execution/README.md)** | Durcir l'image et l'exécution des conteneurs | Images épinglées par digest, multi-étapes, non-root, `.dockerignore`, capabilities, volumes, compose durci | ≈ 75 min |
| **[03](./01-S%C3%A9curit%C3%A9%20des%20conteneurs/Atelier-03-Secrets-Vulnerabilites-Registre/README.md)** | Secrets, vulnérabilités et registre privé | Fuite par `ENV`/`ARG`/couches, secrets à l'exécution, Trivy et seuils, GHCR et jeton minimal, digest | ≈ 75 min |
| **[04](./01-S%C3%A9curit%C3%A9%20des%20conteneurs/Atelier-04-Scans-Images-CI-CD/README.md)** | Intégrer les scans d'images dans la chaîne CI/CD pour limiter les vulnérabilités en production | Pipeline build → Hadolint → scan Trivy bloquant → push par digest, preuve du blocage, scan des pull requests en lecture seule, rescan quotidien des images en production avec ticket automatique, Dependabot | ≈ 65 min |
| **[05](./01-S%C3%A9curit%C3%A9%20des%20conteneurs/Atelier-05-Fil-Rouge-Dockerfile-Politique/README.md)** 🎯 | Atelier fil rouge : durcir un Dockerfile existant et définir une politique de scan d'images adaptée | Durcissement en autonomie du Dockerfile de `campus-notifier` (cahier des charges, Hadolint, Trivy, auto-évaluation en 13 points), politique de scan par classe d'images → `POLITIQUE-ANALYSE-IMAGES.md`, seuils par classe appliqués à la chaîne CI/CD | ≈ 55 min |

## Jour 2 — Cluster Kubernetes et analyse statique (Modules 3 et 4)

| Atelier | Titre | Contenu | Durée |
| :---: | :--- | :--- | :---: |
| **[06](./02-S%C3%A9curit%C3%A9%20Kubernetes/Atelier-06-Acces-Cluster-API-RBAC/README.md)** | Protéger l'accès au cluster : API server, Secrets et RBAC | Surface d'attaque, vol de token, chiffrement etcd, ServiceAccounts, rôles d'équipe, identité CI | ≈ 90 min |
| **[07](./02-S%C3%A9curit%C3%A9%20Kubernetes/Atelier-07-Pods-Durcis-NetworkPolicies/README.md)** | Durcir les pods et cloisonner le réseau | Pod Security Admission `restricted`, `securityContext`, NetworkPolicies zero trust | ≈ 70 min |
| **[08](./02-S%C3%A9curit%C3%A9%20Kubernetes/Atelier-08-Admission-Modele-Entreprise/README.md)** 🎯 | Atelier fil rouge : proposer un modèle de RBAC et de Network Policies pour un cluster Kubernetes d'entreprise (avec Gatekeeper) | Gatekeeper, compromission rejouée → `MODELE-RBAC-NETPOL.md` + manifests | ≈ 65 min |
| **[09](./03-Int%C3%A9grer%20la%20s%C3%A9curit%C3%A9%20Kubernetes%20dans%20les%20pipelines%20et%20la%20supervision/Atelier-09-Analyse-Statique-Helm-Terraform/README.md)** | Analyser les manifests, le chart Helm et le Terraform | Kubesec, Checkov, tfsec, politique maison | ≈ 75 min |

## Jour 3 — Supervision, compromission et amélioration continue (Modules 4 et 5)

| Atelier | Titre | Contenu | Durée |
| :---: | :--- | :--- | :---: |
| **[10](./03-Int%C3%A9grer%20la%20s%C3%A9curit%C3%A9%20Kubernetes%20dans%20les%20pipelines%20et%20la%20supervision/Atelier-10-Logs-Audit-Metriques/README.md)** | Centraliser logs, événements, audit logs et métriques | Loki, événements du cluster, audit logs, Prometheus et alertes | ≈ 80 min |
| **[11](./03-Int%C3%A9grer%20la%20s%C3%A9curit%C3%A9%20Kubernetes%20dans%20les%20pipelines%20et%20la%20supervision/Atelier-11-Falco-Chaine-Controle/README.md)** 🎯 | Atelier fil rouge : définir une chaîne de contrôle de sécurité de la build à la production pour les déploiements Kubernetes (avec Falco) | Falco, routage des alertes, corrélation → `CHAINE-CONTROLE.md` | ≈ 85 min |
| **[12](./04-Limiter-Impact-Compromission-Amelioration-Continue/Atelier-12-Contenir-Compromission/README.md)** | Cloisonner pour contenir une compromission | Quotas, LimitRange, PDB, anti-affinité, compromission avant/après | ≈ 55 min |
| **[13](./04-Limiter-Impact-Compromission-Amelioration-Continue/Atelier-13-Mises-A-Jour-Vulnerabilites/README.md)** | Mettre à jour et gérer les vulnérabilités | Inventaire, priorisation, rolling update et rollback, drain de nœud | ≈ 50 min |
| **[14](./04-Limiter-Impact-Compromission-Amelioration-Continue/Atelier-14-Audit-Plan-Durcissement/README.md)** 🎯 | Atelier fil rouge final : construire un plan de durcissement par étapes d'un contexte Docker / Kubernetes existant | kube-bench, Docker Bench, revue périodique → `PLAN-DURCISSEMENT.md` + feuille de route | ≈ 75 min |
