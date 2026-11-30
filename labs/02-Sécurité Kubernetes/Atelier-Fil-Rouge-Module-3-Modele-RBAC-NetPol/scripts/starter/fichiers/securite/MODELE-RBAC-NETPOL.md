# Modèle RBAC et Network Policies — cluster Université Horizon

Auteur : ______  Date : ______

## 0. Vérification sur campus (atelier 08, exercice 3)

| Mouvement | Résultat observé | Couche qui a bloqué |
| :--- | :--- | :--- |
| M1 Pivot frontend -> PostgreSQL | | |
| M2 Vol du token de ServiceAccount | | |
| M3 Dépôt d'un script dans le site | | |
| M4 Opérations privilégiées | | |
| M5 Création d'un pod hostPID | | |

## 1. Hypothèses

- Authentification des humains : ______ (certificats courts signés par le cluster ? annuaire OIDC ?)
- Qui détient cluster-admin, combien de personnes, comment l'accès est tracé : ______
- Hors périmètre : ______

## 2. Namespaces

| Namespace | Rôle | PSA enforce / warn / audit | ResourceQuota / LimitRange (atelier 12) | Default-deny réseau |
| :--- | :--- | :--- | :--- | :--- |
| campus-prod | Production du portail | restricted / restricted / restricted | prévu / prévu | entrée et sortie |
| campus-dev | | | | |
| monitoring | | | | |
| traefik | | | | |

## 3. Matrice RBAC (humains et pipeline)

Règle : verbes et ressources explicites, pas de joker `*`, pas de cluster-admin pour un usage courant.

| Sujet (Group / SA) | Namespace(s) | Ressources | Verbes | Role ou ClusterRole + binding | Justification |
| :--- | :--- | :--- | :--- | :--- | :--- |
| Group campus-devs | campus-dev | pods, pods/log, deployments, services, configmaps | get, list, watch, create, update, patch, delete | Role campus-dev-edition + RoleBinding | Les développeurs itèrent en dev ; pas de Secrets ni de RBAC |
| Group campus-devs | campus-prod | | | | |
| Group campus-ops | campus-prod | | | | |
| Group securite-audit | tous | | | | |
| SA campus-ci-deployer | campus-dev | | | | |
| SA campus-ci-deployer | campus-prod | | | | |

Droits explicitement interdits à tous les sujets non administrateurs, et pourquoi :
- `secrets` en lecture en production : ______
- `pods/exec` en production : ______
- verbes `escalate`, `bind`, `impersonate` : ______
- `create pods` / `patch deployments` (lecture indirecte des Secrets) : ______
- Helm dans le pipeline (releases stockées dans des Secrets) : ______

## 4. ServiceAccounts applicatifs

| ServiceAccount | Namespace | Token monté ? | Droits API | Justification |
| :--- | :--- | :--- | :--- | :--- |
| campus-backend | campus-prod | non | aucun | N'appelle jamais l'API Kubernetes |
| campus-frontend | campus-prod | | | |
| campus-postgres | campus-prod | | | |
| prometheus | monitoring | | | |

## 5. Matrice des flux réseau (tout le reste est refusé)

| Source (ns / app) | Destination (ns / app) | Port | Justification | NetworkPolicy (nom, côté) |
| :--- | :--- | :--- | :--- | :--- |
| campus-prod / campus-backend | campus-prod / campus-postgres | 5432/TCP | Accès JDBC de l'API | backend-egress (egress) + postgres-ingress (ingress) |
| traefik / traefik | campus-prod / campus-frontend | | | |
| campus-prod / campus-frontend | campus-prod / campus-backend | | | |
| monitoring / prometheus | campus-prod / campus-backend | | | |
| tous les pods de campus-prod | kube-system / kube-dns | | | |
| campus-dev / * | campus-prod / * | | | |

## 6. Contrôles d'admission

| Règle | Mécanisme (PSA, Gatekeeper) | Namespaces | Mode (warn, dryrun, deny) | Exceptions documentées |
| :--- | :--- | :--- | :--- | :--- |
| Pas de tag latest | Gatekeeper K8sCampusImageTag | | | |
| requests/limits obligatoires | | | | |
| Pas de pod privilégié | | | | |
| Pas d'espace de noms de l'hôte (hostPID…) | | | | |

## 7. Vérification du modèle

Résumé de `verifier-modele.sh` (ligne « Résultat ») et date : ______
Un risque que ce modèle ne couvre pas encore, et l'atelier qui le traitera : ______
