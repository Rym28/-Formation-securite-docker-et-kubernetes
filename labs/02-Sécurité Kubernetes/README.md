# Module 3 — Renforcer la sécurité d'un cluster Kubernetes

> Formation Dawan « Sécuriser Docker et Kubernetes » (CYB102776-F) · **Jour 2** · 3 ateliers, ≈ 3 h 40 de pratique

Ce dossier regroupe les ateliers du **module 3** du programme : namespaces, RBAC et comptes de service pour limiter les privilèges ; protection de l'API server, de l'accès au cluster et des Secrets ; Network Policies ; contrôleurs d'admission. Il se termine par l'atelier fil rouge du module : **proposer un modèle de RBAC et de Network Policies pour un cluster d'entreprise**.

## Objectifs officiels couverts

1. **Comprendre les risques propres aux conteneurs et aux orchestrateurs** : surface d'attaque du control plane, vol de token de ServiceAccount, Secret en clair dans etcd, pod privilégié qui prend le nœud, réseau plat.
2. **Appliquer les bonnes pratiques de sécurisation des clusters Kubernetes** : chiffrement des Secrets au repos, ServiceAccounts dédiés sans token, RBAC au moindre privilège, accès nominatifs courts, Pod Security Admission `restricted`, `securityContext`, NetworkPolicies *zero trust*, contrôle d'admission Gatekeeper.

## Les ateliers

| Atelier | Titre | Contenu | Durée |
| :---: | :--- | :--- | :---: |
| **[05](./Atelier-05-Acces-Cluster-API-RBAC/README.md)** | Protéger l'accès au cluster : API server, Secrets et RBAC | Surface d'attaque (API server, kubelet, etcd), accès anonyme, vol de token, chiffrement etcd `secretbox`, ServiceAccounts dédiés, rôles d'équipe, certificat nominatif de 8 h | ≈ 85 min |
| **[06](./Atelier-06-Pods-Durcis-NetworkPolicies/README.md)** | Durcir les pods et cloisonner le réseau | Pod privilégié vs nœud, Pod Security Admission (`warn` → `enforce` `restricted`), `securityContext` des 3 composants, NetworkPolicies default-deny + flux légitimes, matrice de tests (dont l'Ingress Controller) | ≈ 70 min |
| **[07](./Atelier-07-Admission-Modele-Entreprise/README.md)** 🎯 | Contrôle d'admission et modèle RBAC / Network Policies d'entreprise | Gatekeeper (pas de `latest`, `requests`/`limits` obligatoires, audit `dryrun`), compromission rejouée, modèle d'entreprise traduit en manifests | ≈ 65 min |

🎯 = atelier fil rouge du module (livrable évalué).

## Chaque atelier est indépendant

Tu peux faire les ateliers dans l'ordre (ils racontent une progression sur campus-app), ou en commencer un sans avoir fait le précédent. Chaque atelier commence par une **Étape 0** qui s'appuie sur son dossier `scripts/starter/` :

- `01-installer-prerequis.sh` : vérifie les outils (`kubectl`, `helm`…), l'accès au cluster et l'Ingress Controller, installe ce qui manque à cet atelier ;
- `02-preparer-environnement.sh` : recrée **à partir de zéro** le point de départ exact de l'atelier (copie `~/campus-app`, release Helm `campus`, namespaces, identités, NetworkPolicies…) ; il **sauvegarde** ton travail existant dans `~/campus-app.sauvegarde-<date>` avant de le remplacer ;
- `env.sh` : à sourcer dans chaque terminal, il définit les variables et les fonctions d'accès (`campus_pf`, `campus_ingress`…) ;
- `fichiers/` (ateliers 06 et 07) : les fichiers d'état utilisés par le script.

Prérequis communs : le cluster de l'[atelier 00](../00-Installation-Cluster/README.md) (kubeadm 1 control plane + 2 workers, Calico, Ingress Controller Traefik dans le namespace `traefik`), piloté depuis la machine de lab `bootstrap`.

## Livrables du module

| Livrable | Produit à | Contenu |
| :--- | :--- | :--- |
| `~/campus-app/securite/serviceaccounts.yaml`, `rbac-equipes.yaml`, `acces/alice.kubeconfig` | Atelier 05 | Identités dédiées, rôles d'équipe, accès nominatif court |
| `~/campus-app/campus-chart/values-securise.yaml` + templates paramétrables | Ateliers 05 et 06 | Chart campus durci (non-root, `readOnlyRootFilesystem`, capabilities supprimées, seccomp) |
| `~/campus-app/securite/netpol-campus.yaml` | Atelier 06 | 6 NetworkPolicies, prouvées par une matrice de tests |
| `~/campus-app/securite/gatekeeper-*.yaml` | Atelier 07 | Règles d'admission maison |
| 🎯 `~/campus-app/securite/MODELE-RBAC-NETPOL.md` + `~/campus-app/securite/modele/` | Atelier 07 | Modèle RBAC × flux justifié pour un cluster d'entreprise, manifests validés en `--dry-run=server` |
