# Module 3 — Renforcer la sécurité d'un cluster Kubernetes

> Formation Dawan « Sécuriser Docker et Kubernetes » (CYB102776-F) · **Jour 2** · 3 ateliers et l'atelier fil rouge

Ce dossier regroupe les ateliers du **module 3** du programme : namespaces, RBAC et comptes de service pour limiter les privilèges ; protection de l'API server, de l'accès au cluster et des Secrets ; Network Policies ; contrôleurs d'admission. Il se termine par l'atelier fil rouge du module : **proposer un modèle de RBAC et de Network Policies pour un cluster d'entreprise**.

## Objectifs officiels couverts

1. **Comprendre les risques propres aux conteneurs et aux orchestrateurs** : surface d'attaque du control plane, vol de token de ServiceAccount, Secret en clair dans etcd, pod privilégié qui prend le nœud, réseau plat.
2. **Appliquer les bonnes pratiques de sécurisation des clusters Kubernetes** : chiffrement des Secrets au repos, ServiceAccounts dédiés sans token, RBAC au moindre privilège, accès nominatifs courts, Pod Security Admission `restricted`, `securityContext`, NetworkPolicies *zero trust*, contrôle d'admission Gatekeeper.

## Les ateliers

| Atelier | Titre | Contenu |
| :---: | :--- | :--- |
| **[06](./Atelier-06-Acces-Cluster-API-RBAC/README.md)** | Protéger l'accès au cluster : API server, Secrets et RBAC | Surface d'attaque (API server, kubelet, etcd), accès anonyme, vol de token, chiffrement etcd `secretbox`, ServiceAccounts dédiés, rôles d'équipe, certificat nominatif de 8 h, identité CI au moindre privilège avec jeton court |
| **[07](./Atelier-07-Pods-Durcis-NetworkPolicies/README.md)** | Durcir les pods et cloisonner le réseau | Pod privilégié vs nœud, Pod Security Admission (`warn` → `enforce` `restricted`), `securityContext` des 3 composants, NetworkPolicies default-deny + flux légitimes, matrice de tests (dont l'Ingress Controller) |
| **[08](./Atelier-08-Admission-Modele-Entreprise/README.md)** | Contrôle d'admission avec Gatekeeper et compromission rejouée | Gatekeeper (pas de `latest`, `requests`/`limits` obligatoires, audit `dryrun`), compromission du frontend rejouée (M1 à M5) |
| **[Fil rouge](./Atelier-Fil-Rouge-Module-3-Modele-RBAC-NetPol/README.md)** 🎯 | Atelier fil rouge du Module 3 : proposer un modèle de RBAC et de Network Policies pour un cluster Kubernetes d'entreprise | **En autonomie** : modèle d'entreprise (cahier des charges en 14 exigences : PSA par namespace, rôles d'équipe, CI par environnement, interdits, flux zero trust, admission) rédigé, traduit en manifests et prouvé par l'auto-évaluation `verifier-modele.sh` |

🎯 = atelier fil rouge du module (livrable évalué).

## Chaque atelier est indépendant

Tu peux faire les ateliers dans l'ordre (ils racontent une progression sur campus-app), ou en commencer un sans avoir fait le précédent. Chaque atelier commence par une **Étape 0** qui s'appuie sur son dossier `scripts/starter/` :

Tu travailles **depuis ton poste** (Windows PowerShell, ou Bash sous Linux / macOS), le cluster de l'[atelier 00](../00-Installation-Cluster/README.md) étant piloté à distance par `kubectl` et `helm` (variable `KUBECONFIG`). Chaque script existe en deux versions, `.ps1` et `.sh` :

- `01-installer-prerequis` : vérifie les outils du poste et l'accès au cluster, installe ceux de l'atelier (versions épinglées, empreintes SHA-256 vérifiées) ;
- `02-preparer-environnement` : recrée le point de départ de l'atelier (copie fraîche de `~/campus-app`, releases Helm, namespaces…), en **sauvegardant d'abord** ton travail dans `~/campus-app.sauvegarde-<date>` ;
- `env` : à charger dans chaque terminal (`. .\scripts\starter\env.ps1` ou `source scripts/starter/env.sh`) : variables (`$NODE_IP`…) et fonctions d'accès (`campus_pf`, `campus_ingress`…) ;
- `fichiers/` : les fichiers fournis, à **inspecter dans VS Code** avant de les utiliser.

Les commandes « sur le nœud `k8s-control` » passent par un shell de débogage (`kubectl debug node/k8s-control …`), sans SSH.

## Livrables du module

| Livrable | Produit à | Contenu |
| :--- | :--- | :--- |
| `~/campus-app/securite/serviceaccounts.yaml`, `rbac-equipes.yaml`, `acces/alice.kubeconfig` | Atelier 06 | Identités dédiées, rôles d'équipe, accès nominatif court |
| `~/campus-app/campus-chart/values-securise.yaml` + templates paramétrables | Ateliers 06 et 07 | Chart campus durci (non-root, `readOnlyRootFilesystem`, capabilities supprimées, seccomp) |
| `~/campus-app/securite/netpol-campus.yaml` | Atelier 07 | 6 NetworkPolicies, prouvées par une matrice de tests |
| `~/campus-app/securite/gatekeeper-*.yaml` | Atelier 08 | Règles d'admission maison |
| 🎯 `~/campus-app/securite/MODELE-RBAC-NETPOL.md` + `~/campus-app/securite/modele/` | Atelier fil rouge du Module 3 | Modèle RBAC × flux justifié pour un cluster d'entreprise, manifests validés en `--dry-run=server` et prouvés par `verifier-modele.sh` (`14 OK, 0 KO`) |
