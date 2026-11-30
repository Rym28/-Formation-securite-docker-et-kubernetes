# Module 4 — Intégrer la sécurité Kubernetes dans les pipelines et la supervision

> **Formation Dawan « Sécuriser Docker et Kubernetes »** (réf. CYB102776-F) · **Jours 2 et 3** · **3 ateliers et l'atelier fil rouge**

Ce module fait passer campus-app (*Campus Summer Portal*) par une chaîne de contrôle complète : analyse statique **avant** le déploiement (manifests, chart Helm, Terraform), observation **pendant** l'exécution (logs, événements, audit logs, métriques, appels système), puis automatisation dans un pipeline à seuils bloquants.

## Objectifs officiels couverts

- **Objectif 3** — Intégrer des contrôles de sécurité dans les pipelines CI/CD liés aux conteneurs (atelier 09 et atelier fil rouge du Module 4).
- **Objectif 4** — Superviser la sécurité des environnements conteneurisés et limiter l'impact d'une compromission (ateliers 10 et 11, atelier fil rouge du Module 4).
- **Objectif 2** — Appliquer les bonnes pratiques de sécurisation des clusters (atelier 09 : faire entrer le durcissement dans le chart).

Contenus du programme traités : analyse des configurations (manifests, charts Helm, YAML) dans la CI/CD ; analyse statique Kubernetes et IaC (Terraform) ; centralisation des logs et événements de sécurité (audit logs, événements du cluster, pods) ; alertes sur comportements anormaux (pods privilégiés, escalades, scans internes).

## Ateliers

| Atelier | Titre | Contenu |
| :---: | :--- | :--- |
| **[09](./Atelier-09-Analyse-Statique-Helm-Terraform/README.md)** | Analyser les manifests, le chart Helm et le Terraform | Rendu du chart, Kubesec (seuil ≥ 10), Checkov et exceptions tracées, durcissement intégré au chart, tfsec et politique Checkov maison sur le Terraform |
| **[10](./Atelier-10-Logs-Audit-Metriques/README.md)** | Centraliser logs, événements, audit logs et métriques | Loki et LogQL, event-exporter à droits minimaux, audit logs de l'API server (niveau `Metadata` pour les Secrets), kube-prometheus-stack et règles d'alerte déclenchées par l'attaque |
| **[11](./Atelier-11-Falco-Chaine-Controle/README.md)** | Détecter une attaque avec Falco, corréler et remédier | Falco et règles maison routées vers Loki, attaque de l'intérieur et corrélation avec l'audit, remédiation par le chart durci (vérifiée par l'Ingress Traefik) |
| **[Fil rouge](./Atelier-Fil-Rouge-Module-4-Chaine-Controle/README.md)** 🎯 | Atelier fil rouge du Module 4 : définir une chaîne de contrôle de sécurité de la build à la production pour les déploiements Kubernetes | Chaîne de contrôle build → production **en autonomie** (cahier des charges en 14 exigences : Hadolint, Trivy, Kubesec, Checkov, tfsec, permissions, déploiement par digest et identité CI, Pod Security, Falco, audit, alertes ; auto-évaluation `scripts/verifier-chaine.sh`) → `CHAINE-CONTROLE.md` |

🎯 : atelier fil rouge du module (livrable évalué).

## Chaque atelier est indépendant

L'histoire se suit d'un atelier à l'autre, mais tu peux commencer par n'importe lequel : seul le cluster de l'[atelier 00](../00-Installation-Cluster/README.md) (kubeadm, Calico, Traefik) est un prérequis. L'**Étape 0** de chaque atelier lance les scripts de son dossier `scripts/starter/` :

Tu travailles **depuis ton poste** (Windows PowerShell, ou Bash sous Linux / macOS), le cluster de l'[atelier 00](../00-Installation-Cluster/README.md) étant piloté à distance par `kubectl` et `helm` (variable `KUBECONFIG`). Chaque script existe en deux versions, `.ps1` et `.sh` :

- `01-installer-prerequis` : vérifie les outils du poste et l'accès au cluster, installe ceux de l'atelier (versions épinglées, empreintes SHA-256 vérifiées) ;
- `02-preparer-environnement` : recrée le point de départ de l'atelier (copie fraîche de `~/campus-app`, releases Helm, namespaces…), en **sauvegardant d'abord** ton travail dans `~/campus-app.sauvegarde-<date>` ;
- `env` : à charger dans chaque terminal (`. .\scripts\starter\env.ps1` ou `source scripts/starter/env.sh`) : variables (`$NODE_IP`…) et fonctions d'accès (`campus_pf`, `campus_ingress`…) ;
- `fichiers/` : les fichiers fournis, à **inspecter dans VS Code** avant de les utiliser.

Les commandes « sur le nœud `k8s-control` » passent par un shell de débogage (`kubectl debug node/k8s-control …`), sans SSH.

Les scripts du module retirent les contraintes Gatekeeper de l'atelier 08 et redéploient la version **d'origine** de campus-app : la prévention du Module 3 empêcherait sinon d'observer les attaques que la supervision doit détecter.

## Livrables du module

- Atelier 09 : rendus et rapports de scan dans `~/campus-app/securite/module4/` (`kubesec-*.json`, `.checkov.yaml`, politique `CKV2_CAMPUS_1`, Terraform vulnérable et corrigé) ; chart `~/campus-app/campus-chart` qui passe Kubesec et Checkov.
- Atelier 10 : `event-exporter.yaml`, `campus-servicemonitor.yaml`, `campus-alertes.yaml` et la preuve, dans l'audit log, de la lecture du Secret de la base.
- Atelier 11 : alertes Falco routées vers Loki, chronologie de l'attaque reconstituée (Falco, audit), campus-app redéployé avec le chart durci.
- 🎯 Atelier fil rouge du Module 4 (évalué) : dépôt GitHub `campus-devsecops` avec le pipeline `.github/workflows/chaine-securite.yml` (au moins un run bloqué puis un run vert approuvé) et le fichier **`CHAINE-CONTROLE.md`** complété : la chaîne de contrôle de sécurité, de la build à la production.
