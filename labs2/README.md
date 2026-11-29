# Cahier des Travaux Pratiques Kubernetes

Bienvenue dans le recueil d'ateliers pratiques Kubernetes. Ce cahier articule deux volets indispensables à tout ingénieur ou administrateur Kubernetes :

1. **L'Infrastructure & le Cluster** : Comprendre comment un cluster multi-nœuds est provisionné de zéro (Kubeadm sur AWS / Minikube) et ausculter les composants du plan de contrôle (*Control Plane*, `etcd`, `kubelet`, *Static Pods*, requêtes brutes).
2. **L'Application Fil Rouge** : Prendre en main, fiabiliser, interconnecter et sécuriser une application microservices d'entreprise réelle : le **Campus Summer Portal** (Portail Horizon Stages : Frontend Nginx + API Backend Spring Boot + Base de données PostgreSQL).

---

## L'Application Fil Rouge : Campus Summer Portal

L'application est découpée en 3 composants interdépendants :

1. **Frontend Web** (`campus-frontend`) : Interface utilisateur servie par Nginx (`regaieg/campus:frontend-1.0.0`).
2. **API Backend** (`campus-backend`) : API REST Spring Boot (`regaieg/campus:backend-1.0.0`) connectée à la base de données.
3. **Base de Données** (`campus-postgres`) : Instance relationnelle PostgreSQL (`postgres:16-alpine`) nécessitant un stockage persistant.

---

## Comment utiliser les indices d'aide ?

Dans chaque lab, cherchez les blocs d'indices interactifs progressifs :
<details>
<summary>💡 <b>Exemple d'indice pliable (Cliquez ici pour tester)</b></summary>

Bravo ! En cliquant sur cette ampoule, vous découvrez des explications méthodologiques, des pistes de réflexion ou des commandes de secours pour vous débloquer en toute autonomie.
</details>

---

## Synthèse des Ateliers Pratiques

### Jour 1 — Fondamentaux : Cluster, Pods & Déploiements

| Atelier | Titre de l'atelier | Concepts Clés Traités |
| :---: | :--- | :--- |
| **[Atelier 01](./01-Installation-Cluster/README.md)** | **Installation du Cluster** | Ex. 1 : cluster local Minikube. Ex. 2 : poste de travail EC2 `bootstrap` lancé depuis AWS CloudShell, qui crée par script le cluster multi-nœuds Kubeadm (Terraform, Calico). |
| **[Atelier 02](./02-Les%20Pods/README.md)** | **Premiers Pods** | Manifest d'un Pod, cycle de vie, `port-forward`, flux déclaratif `--dry-run=client`, limites du pod isolé, pilotage graphique avec Lens (FreeLens). |
| **[Atelier 03](./03-Les%20Deploiements%20&%20Scheduling/README.md)** | **Déploiements, Résilience & Rollback** | Base PostgreSQL de développement, contrôleur `Deployment`, ReplicaSets, Self-healing, RollingUpdate (`maxSurge`/`maxUnavailable`), Rollback ciblé, tâches ponctuelles (`Job`) et planifiées (`CronJob`) : rapport des candidatures et sauvegarde de la base. |

---

### Jour 2 — Ressources : Services, Configuration, Stockage & Accès

| Atelier | Titre de l'atelier | Concepts Clés Traités |
| :---: | :--- | :--- |
| **[Atelier 04](./04-Les%20Services/README.md)** | **Réseau, Services & Découverte DNS** | IP volatiles des pods, Service `ClusterIP` et Endpoints, découverte DNS CoreDNS, Service `NodePort` et répartition de charge. |
| **[Atelier 05](./05-Les%20Volumes/README.md)** | **Configuration & Stockage Persistant** | `ConfigMap` (literal/file), `Secret` encodé base64, `PersistentVolume` et `PersistentVolumeClaim`, PostgreSQL et crash-test de persistance SQL, `StorageClass` et provisionnement dynamique (sauvegardes planifiées conservées), `StatefulSet` et Service headless (bases de recette). |
| **[Atelier 07](./07-S%C3%A9curit%C3%A9%20Cluster/README.md)** | **Ressources & Accès — Quotas, LimitRange et RBAC** | LimitRange et ResourceQuota (réserver et plafonner les ressources de calcul), ServiceAccount, Role et RoleBinding, audit des droits avec `kubectl auth can-i`. |

---

### Jour 3 — Gestion, Supervision & Projet

| Atelier | Titre de l'atelier | Concepts Clés Traités |
| :---: | :--- | :--- |
| **[Atelier 06](./06-Administration%20%26%20Supervision/README.md)** | **Exploitation, Observabilité & Reverse Debugging** | `kubectl logs` et événements, `kubectl exec`, méthode de dépannage (`CrashLoopBackOff`, `OOMKilled`), Node Problem Detector et `cordon`, Metrics Server, Prometheus et Grafana. |
| **[Atelier 08](./08-Helm/README.md)** | **Helm — Packager et livrer le Campus** | Chart, values, release, `helm install` / `upgrade` / `rollback` / `uninstall`, template conditionnel. |
| **[Atelier 09](./09-Projet-Recapitulatif/README.md)** | **Projet Récapitulatif** | Déploiement autonome du Campus dans `campus-prod`, auto-évaluation et crash-test. |

---

## Prérequis pour démarrer
Consultez le [Guide d'installation de l'environnement](../docs/setup-environnement.md).
