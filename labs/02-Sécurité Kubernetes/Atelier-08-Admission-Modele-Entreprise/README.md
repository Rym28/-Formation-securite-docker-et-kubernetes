# Atelier 08 — Atelier fil rouge : contrôle d'admission et modèle RBAC / Network Policies d'entreprise

> **Module 3** · **Objectifs 1 et 2** · **Jour 2** · **≈ 75 min** · 🎯 **Atelier fil rouge du Module 3**

**À la fin, tu sauras :**

- installer Gatekeeper et écrire des règles d'admission (tags d'images, ressources), en mode audit puis en refus ;
- vérifier, en rejouant une compromission, que chaque couche bloque un mouvement différent ;
- concevoir **en autonomie** un modèle RBAC et Network Policies pour un cluster d'entreprise, et le prouver par une auto-évaluation.

**La règle :** chaque droit et chaque flux ouvert est justifié, et prouvé par un test, y compris ce qui doit être **refusé**.

**Point de départ :** l'état de fin de l'atelier 07 (`campus` en `restricted`, `securityContext` complets, 6 NetworkPolicies). Il manque des règles « maison » (pas de `latest`, ressources obligatoires) et un modèle pour tout le cluster.

> **🖥️ Où taper les commandes ?**
> Sur **ton poste**, le cluster AWS étant piloté à distance. Reste dans le **dossier de l'atelier**. Quand une commande diffère, elle est donnée en deux variantes.

---

## Étape 0 — Préparer l'environnement (≈ 5 min)

**Windows (PowerShell)**

```powershell
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
$env:KUBECONFIG = "$PWD\labs\00-Installation-Cluster\terraform\kubeconfig.yaml"
# Aller dans le dossier de l'atelier
cd "labs\02-Sécurité Kubernetes\Atelier-08-Admission-Modele-Entreprise"
# Vérifier les outils du poste et l'accès au cluster
.\scripts\starter\01-installer-prerequis.ps1
# Recréer l'état de fin de l'atelier 07 et préparer ~/campus-app
.\scripts\starter\02-preparer-environnement.ps1
# Charger $NODE_IP et les fonctions campus_pf, campus_ingress
. .\scripts\starter\env.ps1
```

**Linux / macOS (Bash)**

```bash
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
export KUBECONFIG=$PWD/labs/00-Installation-Cluster/terraform/kubeconfig.yaml
# Aller dans le dossier de l'atelier
cd "labs/02-Sécurité Kubernetes/Atelier-08-Admission-Modele-Entreprise"
# Vérifier les outils du poste et l'accès au cluster
bash scripts/starter/01-installer-prerequis.sh
# Recréer l'état de fin de l'atelier 07 et préparer ~/campus-app
bash scripts/starter/02-preparer-environnement.sh
# Charger $NODE_IP et les fonctions campus_pf, campus_ingress
source scripts/starter/env.sh
```

Teste ensuite les deux accès :

```bash
# Accès par port-forward
campus_pf
# Accès par l'Ingress Traefik
campus_ingress
```

**Résultat attendu :** 6 NetworkPolicies, `==> Environnement prêt pour l'atelier 08`, puis `frontend: 200  api: 200` et `ingress /: 200  ingress /api: 200`.

Ouvre `~/campus-app` dans **VS Code**. Fichiers de l'atelier, dans `securite/` :

| Fichier | Rôle | Exercice |
| :--- | :--- | :--- |
| `gatekeeper-image-tag.yaml`, `contrainte-image-tag.yaml` | Règle « pas de `latest` » et son activation | 1 |
| `gatekeeper-resources.yaml`, `contrainte-resources.yaml` | Règle « `requests`/`limits` obligatoires » | 2 |
| `demo/pod-presse.yaml` | Pod non conforme, **à corriger** | 2 |
| `gatekeeper-privileged.yaml` | Inventaire des pods privilégiés (audit) | 2 |
| `demo/pod-evasion.yaml` | Pod `hostPID` **volontairement non sécurisé** | 3 |
| `MODELE-RBAC-NETPOL.md` | Gabarit du livrable, **à compléter** | 4 |

> **❓ À toi de répondre**
> Pendant le déploiement, ouvre `campus-chart/values.yaml` : quels tags d'images et quelles `resources` chaque composant utilise-t-il ? Ce sont les deux points que tes règles Gatekeeper vont contrôler.

<details>
<summary><strong>Repartir de zéro</strong></summary>

Relance `02-preparer-environnement` : il supprime les contraintes, les namespaces du modèle et les pods de test, puis recrée `campus`. Pour refaire aussi l'installation de Gatekeeper : `helm uninstall gatekeeper -n gatekeeper-system`, puis `kubectl delete namespace gatekeeper-system`.

</details>

---

## Exercice 1 — Installer Gatekeeper et interdire latest (≈ 12 min)

Chaque requête vers l'API server traverse : **authentification** → **autorisation** RBAC → **admission** (contrôleurs *mutating*, puis *validating*) → écriture dans etcd. PSA est un contrôleur intégré aux règles figées. **OPA Gatekeeper** est un webhook qui applique **tes** règles, écrites en Rego : une `ConstraintTemplate` décrit la logique, une `Constraint` l'active sur un périmètre.

### Étape 1 — Installer Gatekeeper

Regarde d'abord les contrôleurs d'admission activés, puis installe Gatekeeper (version épinglée) :

```bash
# Contrôleurs d'admission ajoutés explicitement à l'API server
kubectl -n kube-system get pod kube-apiserver-k8s-control -o json | jq -r --arg motif admission -f scripts/requetes/options-apiserver.jq
# Dépôt du chart Gatekeeper
helm repo add gatekeeper https://open-policy-agent.github.io/gatekeeper/charts
helm repo update gatekeeper
# Installer Gatekeeper 3.17.1, une seule réplique
helm upgrade --install gatekeeper gatekeeper/gatekeeper --version 3.17.1 -n gatekeeper-system --create-namespace --set replicas=1
# Attendre le contrôleur
kubectl -n gatekeeper-system rollout status deploy/gatekeeper-controller-manager --timeout=180s
# Gatekeeper s'enregistre comme webhook de validation
kubectl get validatingwebhookconfigurations
```

**Résultat attendu :** seul `NodeRestriction` est ajouté explicitement (`PodSecurity` et les webhooks sont actifs par défaut), puis `gatekeeper-validating-webhook-configuration`.

> **❓ À toi de répondre**
> 1. PSA est intégré à l'API server, Gatekeeper est un webhook externe. Quel avantage, quel inconvénient ?
> 2. Que deviennent les créations de pods si Gatekeeper tombe en panne ? Tout est bloqué, ou tout passe ?

<details>
<summary><strong>💡 Indice : que fait l'API server quand le webhook ne répond pas ?</strong></summary>

Lis le champ `failurePolicy` : `kubectl get validatingwebhookconfigurations gatekeeper-validating-webhook-configuration -o yaml`. `Ignore` laisse passer, `Fail` rejette.

</details>

### Étape 2 — Interdire latest et les images sans tag

Un tag `latest` (ou absent) est mobile : la même ligne de manifest peut déployer demain une autre image, non analysée.

Ouvre `securite/gatekeeper-image-tag.yaml` et `securite/contrainte-image-tag.yaml`.

> **❓ À toi de répondre**
> 1. Dans le Rego, que représente `conteneurs[c]` ? Pourquoi quatre lignes ?
> 2. Quels sont les deux cas de `violation` ?
> 3. Sur quels namespaces et quels types d'objets la contrainte s'applique-t-elle ? Pourquoi viser aussi les Deployments, et pas seulement les Pods ?

Applique la règle :

```bash
# Créer la ConstraintTemplate (la logique)
kubectl apply -f $HOME/campus-app/securite/gatekeeper-image-tag.yaml
```

Attends une dizaine de secondes que Gatekeeper crée le type `K8sCampusImageTag`, puis active la contrainte :

```bash
# La template est-elle prise en compte ? (attendu : true)
kubectl get constrainttemplate k8scampusimagetag -o jsonpath='{.status.created}'
# Valider puis créer la Constraint (l'activation sur campus)
kubectl apply --dry-run=server -f $HOME/campus-app/securite/contrainte-image-tag.yaml
kubectl apply -f $HOME/campus-app/securite/contrainte-image-tag.yaml
```

Attends encore 10 secondes, puis teste avec un déploiement « pressé » qui utilise `latest` :

```bash
# Un Deployment en latest dans campus (attendu : rejet par Gatekeeper)
kubectl create deployment demo-latest -n campus --image=nginxinc/nginx-unprivileged:latest
```

**Résultat attendu :** des avertissements PSA (`would violate PodSecurity`), puis le **rejet** : `admission webhook "validation.gatekeeper.sh" denied the request: [campus-image-tag] … tag 'latest' interdit`. Deux contrôleurs, deux couches.

> **❓ À toi de répondre**
> 1. Pourquoi PSA a-t-il seulement averti, alors que Gatekeeper a rejeté ?
> 2. La règle accepte `postgres:16-alpine`. Est-ce suffisant pour garantir que l'image sera la même demain ?

<details>
<summary><strong>💡 Indice : <code>no matches for kind "K8sCampusImageTag"</code></strong></summary>

Gatekeeper crée le type de la contrainte **après** avoir lu la template. Attends quelques secondes que `status.created` vaille `true`, puis réapplique la contrainte.

</details>

---

## Exercice 2 — Exiger des ressources et inventorier les pods privilégiés (≈ 13 min)

### Étape 1 — Exiger requests et limits

Sans `limits`, un pod emballé (fuite mémoire, minage après compromission) affame tout le nœud ; sans `requests`, l'ordonnanceur place les pods à l'aveugle.

Ouvre `securite/gatekeeper-resources.yaml` et `securite/contrainte-resources.yaml`.

> **❓ À toi de répondre**
> Combien de violations différentes cette règle peut-elle produire pour un même conteneur ?

Applique la règle, attends 10 secondes, puis active la contrainte :

```bash
# Créer la ConstraintTemplate des ressources
kubectl apply -f $HOME/campus-app/securite/gatekeeper-resources.yaml
```

```bash
# La template est-elle prise en compte ? (attendu : true)
kubectl get constrainttemplate k8scampusresources -o jsonpath='{.status.created}'
# Activer la contrainte sur campus
kubectl apply -f $HOME/campus-app/securite/contrainte-resources.yaml
```

Ouvre maintenant `securite/demo/pod-presse.yaml` : conforme à `restricted`, mais en `latest` et sans ressources. Tente de le créer :

```bash
# Créer le pod non conforme (attendu : rejet)
kubectl apply -f $HOME/campus-app/securite/demo/pod-presse.yaml
```

**Résultat attendu :** le rejet liste **toutes** les violations à la fois : `tag 'latest' interdit`, puis les quatre `requests`/`limits` manquants. PSA, lui, n'a rien à redire.

**À toi :** corrige `securite/demo/pod-presse.yaml` dans VS Code (tag `1.27-alpine`, `requests` 10m/32Mi, `limits` 100m/64Mi, et un `emptyDir` sur `/tmp` pour NGINX), puis vérifie qu'il passe, et que campus-app est toujours accepté :

```bash
# Le pod corrigé passe-t-il ? (attendu : created (server dry run))
kubectl apply --dry-run=server -f $HOME/campus-app/securite/demo/pod-presse.yaml
# Redémarrer PostgreSQL d'abord (base vierge), puis le backend et le frontend
kubectl rollout restart deploy/campus-postgres -n campus
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
kubectl rollout restart deploy/campus-backend deploy/campus-frontend -n campus
kubectl rollout status deploy/campus-backend -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s
# L'application répond toujours
campus_pf
```

**Résultats attendus :** `pod/pod-presse created (server dry run)`, campus-app redémarre sans rejet, puis `frontend: 200  api: 200`.

<details>
<summary><strong>💡 Indice : où placer <code>resources</code> et le volume <code>/tmp</code> ?</strong></summary>

`resources` va **dans** le conteneur (même niveau que `image`), avec `requests` et `limits`. Le volume se déclare en deux morceaux : `volumeMounts` (dans le conteneur : `name` + `mountPath: /tmp`) et `volumes` (au niveau de `spec` : `name` + `emptyDir: {}`), avec le même `name`.

</details>

> **💡 Refuser, compléter, plafonner.** Gatekeeper **refuse** un pod sans ressources. Un **LimitRange** **complète** un pod avec des valeurs par défaut (admission *mutante*), un **ResourceQuota** **plafonne** le namespace (atelier 12). Ordre de la chaîne : authentification → RBAC → admission mutante → validation du schéma → admission validante (PSA, quotas, Gatekeeper) → etcd.

> **❓ À toi de répondre**
> 1. Le refus de `pod-presse` a-t-il lieu avant ou après le choix d'un nœud ? Le pod existe-t-il dans `kubectl get pods` ?
> 2. D'où viennent les `requests`/`limits` de campus-app ? Que se passerait-il si quelqu'un les retirait de `values.yaml` ?

### Étape 2 — (Option) Inventorier les pods privilégiés en mode audit

Avant d'imposer une règle à tout le cluster, on la pose en `enforcementAction: dryrun` : Gatekeeper ne bloque rien, mais son **audit** (toutes les 60 s) liste les objets qui la violent.

Ouvre `securite/gatekeeper-privileged.yaml`, puis applique-le. Si la contrainte est refusée (`no matches for kind`), relance la commande 10 secondes plus tard :

```bash
# Template et contrainte en mode audit (dryrun), sur tout le cluster sauf kube-system et gatekeeper-system
kubectl apply -f $HOME/campus-app/securite/gatekeeper-privileged.yaml
```

Après une à deux minutes, lis le résultat de l'audit :

```bash
# Nombre de violations, puis les pods privilégiés trouvés
kubectl get k8scampusnoprivileged cluster-no-privileged -o json | jq -r -f scripts/requetes/violations.jq
```

**Résultat attendu :** quelques violations légitimes, typiquement les pods `calico-node` et `csi-node-driver` de `calico-system` (un CNI a besoin de privilèges). Tu verras peut-être aussi des pods `default/node-debugger-k8s-control-…` : ce sont les shells de nœud de l'atelier 06 (`kubectl debug node --profile=sysadmin` crée un pod **privilégié**). D'où l'intérêt de l'audit : décider des **exceptions documentées** avant de passer en `deny`, et repérer ce qui traîne.

> **❓ À toi de répondre**
> 1. Cite une règle que PSA ne sait pas exprimer, et une que Gatekeeper fait moins bien que PSA.
> 2. Que se passerait-il en `deny` sans exclure `calico-system`, après le redémarrage d'un nœud ?

---

## Exercice 3 — Rejouer la compromission du frontend (≈ 8 min)

Tu es l'attaquant : tu exécutes des commandes dans le frontend. Rejoue cinq mouvements :

```bash
# M1 : pivot vers la base
kubectl exec -n campus deploy/campus-frontend -- wget -T 3 -qO- http://campus-postgres:5432
# M2 : vol du token de l'API
kubectl exec -n campus deploy/campus-frontend -- ls /var/run/secrets/kubernetes.io/serviceaccount
# M3 : persistance, dépôt d'un script dans le site
kubectl exec -n campus deploy/campus-frontend -- sh -c 'echo x > /usr/share/nginx/html/porte-derobee.js'
# M4 : privilèges
kubectl exec -n campus deploy/campus-frontend -- sh -c 'id; grep CapEff /proc/1/status'
# M5 : création d'un pod hostPID (fichier securite/demo/pod-evasion.yaml)
kubectl apply -f $HOME/campus-app/securite/demo/pod-evasion.yaml
```

Note les résultats dans le tableau de la section 0 de `securite/MODELE-RBAC-NETPOL.md` (exercice 4) :

| Mouvement | Résultat observé | Couche qui a bloqué |
| :--- | :--- | :--- |
| M1 Pivot frontend → PostgreSQL | | |
| M2 Vol du token | | |
| M3 Dépôt d'un script | | |
| M4 Opérations privilégiées | | |
| M5 Pod `hostPID` | | |

Aucune couche n'est suffisante seule : si une NetworkPolicy était mal écrite, l'absence de token et le système de fichiers en lecture seule tiendraient encore. C'est la **défense en profondeur**.

> **❓ À toi de répondre**
> 1. M1 répond `download timed out`, et non une erreur immédiate. Où le paquet a-t-il été arrêté ?
> 2. Si l'attaquant avait compromis le **backend**, quel flux autorisé pourrait-il exploiter ? Quelle couche le limiterait encore ?
> 3. Lequel des mouvements réussirait si les NetworkPolicies disparaissaient ?

<details>
<summary><strong>💡 Indice : M5 est rejeté par une autre règle que prévu</strong></summary>

Le pod passe par PSA (`restricted` interdit `hostPID`) **et** par Gatekeeper (ni tag épinglé sûr, ni ressources). Le message peut citer l'un, l'autre ou les deux. Note la couche observée, et l'autre comme seconde barrière.

</details>

---

## Exercice 4 — Concevoir en autonomie le modèle RBAC et Network Policies de l'entreprise (≈ 42 min)

L'Université Horizon veut héberger sur **un seul cluster** :
- le développement (`campus-dev`) et la production (`campus-prod`) du portail ;
- la supervision (`monitoring` : Prometheus collecte `/actuator/prometheus` sur le backend, port 8080) ;
- l'Ingress Controller (Traefik, namespace `traefik`).

Quatre sujets y travaillent : les développeurs (groupe `campus-devs`), l'exploitation (`campus-ops`), l'équipe sécurité qui audite (`securite-audit`), et le pipeline CI/CD (ServiceAccount `campus-ci-deployer`).

Cet exercice se fait **en autonomie** : c'est un cahier des charges, pas une suite de commandes. Le script `scripts/verifier-modele` contrôle chaque exigence.

### Étape 1 — Mesurer l'état de départ

Ouvre `scripts/verifier-modele.sh` dans VS Code et parcours ses 14 blocs `debut E…`.

> **❓ À toi de répondre**
> Comment le script teste-t-il un flux réseau ? Que crée-t-il, et que supprime-t-il à la fin ?

Lance l'auto-évaluation :

**Windows (PowerShell)**

```powershell
# Auto-évaluation du modèle (lancée par Git Bash)
.\scripts\verifier-modele.ps1
```

**Linux / macOS (Bash)**

```bash
# Auto-évaluation du modèle
bash scripts/verifier-modele.sh
```

**Résultat attendu :** `Résultat : 0 OK, 14 KO`. Même E7, une liste d'interdits, est `KO` : un interdit ne prouve rien tant que le sujet n'a, par ailleurs, aucun droit. Le script ne modifie rien, sauf des pods de test éphémères qu'il supprime à la fin.

> **❓ À toi de répondre**
> `kubectl auth can-i get secrets -n campus-prod --as=alice --as-group=campus-devs` répond déjà `no`. Pourquoi E3 est-elle quand même `KO` ? Qu'est-ce qu'un test de refus seul ne prouve pas ?

### Étape 2 — Rédiger le modèle à partir du cahier des charges

**Cahier des charges**

| N° | Exigence | Déjà pratiqué à |
| :--- | :--- | :--- |
| E1 | Deux namespaces étiquetés `cree-par: securite-kubernetes` : `campus-dev` en PSA `enforce: baseline`, `warn` et `audit: restricted` ; `campus-prod` en `restricted` pour les trois modes ; versions `v1.30` | Atelier 07 |
| E2 | Développeurs (`campus-devs`) dans `campus-dev` : créer, modifier, supprimer Deployments, pods, Services, ConfigMaps, lire les journaux ; **ni** Secrets, **ni** RBAC, **ni** NetworkPolicies | Atelier 06 |
| E3 | Développeurs dans `campus-prod` : **lecture seule** (pods, journaux, Services, Deployments) ; aucun droit hors de leurs deux namespaces | Atelier 06 |
| E4 | Exploitation (`campus-ops`) dans `campus-prod` : lire, redémarrer, mettre à l'échelle, supprimer un pod ; **ni** créer/supprimer un Deployment, **ni** créer un pod, **ni** toucher aux NetworkPolicies ou au RBAC | Atelier 06 |
| E5 | Audit (`securite-audit`) : **lecture de tout le cluster** (pods, workloads, namespaces, NetworkPolicies, RBAC), **sans** Secrets, sans journaux des pods, sans écriture ; liaison étiquetée `cree-par: securite-kubernetes` | Atelier 06 |
| E6 | Pipeline : un ServiceAccount `campus-ci-deployer` **par environnement**, sans token monté, qui ne sait que changer l'image d'un Deployment et suivre le rollout dans **son** namespace | Atelier 06 |
| E7 | Interdits pour **tous** : Secrets de `campus-prod`, `pods/exec` en prod, `escalate`, `bind`, `impersonate` ; aucune liaison vers `cluster-admin`, `admin` ou `edit` ; aucun joker `*` | Atelier 06 |
| E8 | Réseau : refus par défaut dans `campus-prod` (entrée et sortie), **en entrée** dans `campus-dev` ; seul le DNS est ouvert à tous les pods de prod ; aucune règle ouverte à « tout le monde » ; aucun pod de prod ne joint l'API Kubernetes | Atelier 07 |
| E9 | Traefik (namespace `traefik`, pods `app.kubernetes.io/name: traefik`) → frontend:8080, seul flux entrant du frontend ; Traefik ne joint ni le backend ni la base | Atelier 07 |
| E10 | frontend → backend:8080, déclaré **des deux côtés** ; le frontend ne joint pas la base ; un pod de `campus-dev`, même étiqueté `campus-frontend`, ne joint pas le backend de prod | Atelier 07 |
| E11 | backend → PostgreSQL:5432, déclaré des deux côtés, seul accès à la base ; le backend ne sort vers rien d'autre | Atelier 07 |
| E12 | Prometheus (namespace `monitoring`, pods `app.kubernetes.io/name: prometheus`) → backend:8080, et rien d'autre ; un autre pod de `monitoring` ne joint pas le backend | Atelier 07 |
| E13 | Les contraintes `campus-image-tag` et `campus-resources` couvrent aussi `campus-dev` et `campus-prod` (`deny` en prod) ; un pod `hostPID` est refusé dans les deux | Cet atelier |
| E14 | Le livrable `MODELE-RBAC-NETPOL.md` est complet : aucun `______` ni case vide | Cette étape |

Ouvre `securite/MODELE-RBAC-NETPOL.md` et complète-le (une ligne d'exemple est fournie dans chaque tableau), **avant** d'écrire le moindre manifest.

> **💡 Pour chaque ligne**, demande-toi « que se passe-t-il si ce sujet est compromis ? ». Méfie-toi de la **lecture indirecte** : qui peut créer un pod ou modifier un Deployment peut y monter n'importe quel Secret du namespace.

> **❓ À toi de répondre**
> 1. Pourquoi un ServiceAccount CI **par environnement**, plutôt qu'un seul compte lié dans les deux namespaces ?
> 2. Quels droits faudrait-il au pipeline s'il déployait la prod avec Helm ? Pourquoi le cahier des charges ne le fait-il pas ?

<details>
<summary><strong>💡 Indice : quels niveaux PSA pour dev et prod ?</strong></summary>

En dev, on bloque au minimum les évasions connues (`baseline`) tout en **avertissant** de ce qui sera refusé en prod (`restricted`) ; en prod, le même profil que `campus`.

</details>

<details>
<summary><strong>💡 Indice : E6 — que doit pouvoir faire le pipeline ?</strong></summary>

Relis le rôle `campus-ci-deployer` de l'atelier 06 (`kubectl set image`, `kubectl rollout status`) et décline-le dans chaque namespace, chacun lié à son propre ServiceAccount.

</details>

### Étape 3 — Traduire le modèle en manifests

Crée tes manifests dans `~/campus-app/securite/modele/` (dossier préparé par le starter), en fichiers numérotés :

| Fichier | Contenu attendu |
| :--- | :--- |
| `00-namespaces.yaml` | E1 |
| `10-rbac-humains.yaml` | E2 à E5 |
| `15-rbac-ci.yaml` | E6 |
| `20-netpol-prod.yaml`, `25-netpol-dev.yaml` | E8 à E12 |

Applique d'abord les namespaces **pour de vrai** (les autres fichiers en dépendent), puis le reste :

```bash
# Créer les namespaces
kubectl apply -f $HOME/campus-app/securite/modele/00-namespaces.yaml
# Valider tout le dossier contre l'API server
kubectl apply --dry-run=server -f $HOME/campus-app/securite/modele/
# Appliquer tout le dossier
kubectl apply -f $HOME/campus-app/securite/modele/
```

Pour que les tests de flux aient des cibles, déploie dans `campus-prod` les **doublures** fournies : trois petits serveurs BusyBox avec **exactement les labels du chart**. Ouvre d'abord `manifests/doublures-campus-prod.yaml` (dossier de l'atelier) :

```bash
# Déployer les doublures de campus-app dans campus-prod
kubectl apply -f manifests/doublures-campus-prod.yaml
# Attendre qu'elles soient prêtes
kubectl rollout status deploy/campus-frontend deploy/campus-backend deploy/campus-postgres -n campus-prod --timeout=120s
```

Étends enfin les deux contraintes Gatekeeper (`contrainte-image-tag.yaml`, `contrainte-resources.yaml`) aux nouveaux namespaces (E13), puis réapplique-les.

<details>
<summary><strong>💡 Indice : le <code>--dry-run=server</code> échoue sur un namespace introuvable</strong></summary>

En simulation, les namespaces ne sont pas créés : c'est pourquoi `00-namespaces.yaml` est appliqué en premier, pour de vrai. Vérifie : `kubectl get ns campus-dev campus-prod`.

</details>

<details>
<summary><strong>💡 Indice : E5 — lire tout le cluster avec un seul objet de liaison</strong></summary>

Une seule des combinaisons `Role`/`ClusterRole` + `RoleBinding`/`ClusterRoleBinding` donne un droit sur **tous** les namespaces, même futurs. Liste les ressources une par une : c'est la seule façon d'être sûr que `secrets` n'y figure pas.

</details>

<details>
<summary><strong>💡 Indice : E9 et E12 — autoriser un namespace ET un label de pod</strong></summary>

Un élément de `from` qui contient **à la fois** `namespaceSelector` et `podSelector` exige les deux conditions (ET). Chaque namespace porte le label `kubernetes.io/metadata.name: <nom>`.

</details>

<details>
<summary><strong>💡 Indice : un <code>podSelector</code> seul dans <code>from</code> laisse-t-il entrer campus-dev ?</strong></summary>

Non : sans `namespaceSelector`, il ne sélectionne que des pods du **même namespace**. À l'inverse, `namespaceSelector: {}` seul ouvrirait à tous les namespaces : le script le refuse (E8).

</details>

### Étape 4 — Prouver la conformité

Relance l'auto-évaluation (même commande qu'à l'étape 1), jusqu'à `14 OK` :

**Windows (PowerShell)**

```powershell
# Auto-évaluation ; --detail affiche aussi les sous-tests réussis
.\scripts\verifier-modele.ps1
```

**Linux / macOS (Bash)**

```bash
# Auto-évaluation ; --detail affiche aussi les sous-tests réussis
bash scripts/verifier-modele.sh
```

**Résultat attendu :** `Résultat : 14 OK, 0 KO` et `Tous les voyants sont au vert`, en une à deux minutes. Reporte cette ligne dans la section 7 de ton livrable.

> **❓ À toi de répondre**
> 1. Le script teste des flux **réels**. Cite deux erreurs qu'une relecture du YAML laisserait passer.
> 2. carol (`securite-audit`) lit les pods de tout le cluster, sans `get secrets`. Peut-elle quand même voir un mot de passe ?
> 3. Pourquoi un `ClusterRoleBinding` pour l'audit ? Quel risque si la liste de ressources est mal écrite ?

<details>
<summary><strong>💡 Indice : un flux autorisé reste « bloqué »</strong></summary>

Vérifie : (1) le flux est autorisé **des deux côtés** ; (2) tes sélecteurs ont exactement les labels des pods (`kubectl get pods -n campus-prod --show-labels`) ; (3) pour Traefik et Prometheus, namespace ET label sont dans le **même** élément de `from`.

</details>

<details>
<summary><strong>💡 Indice : E13 est KO alors que tes contraintes sont appliquées</strong></summary>

Lis la contrainte : `kubectl get k8scampusimagetag campus-image-tag -o yaml`. En prod, `warn` ne suffit pas : il faut `deny`.

</details>

**Livrable attendu** : `MODELE-RBAC-NETPOL.md` complété, le dossier `securite/modele/` et la sortie `14 OK, 0 KO`.

---

## Ce qui vient de se passer

Bilan du Module 3 :

| Atelier | Faille constatée | Remédiation | Preuve |
| :--- | :--- | :--- | :--- |
| 06 | Token dans chaque pod, Secret en clair dans etcd, `edit` sur `default` | Chiffrement au repos, identités dédiées sans token, rôles d'équipe, accès nominatif et CI courts | Token volé → `401` ; `k8s:enc:secretbox` dans etcd |
| 07 | Backend root, pod `hostPID` qui lit le nœud, réseau plat | PSA `restricted`, `securityContext` complets, refus par défaut + 3 flux | UID non root, `CapEff` nul ; matrice de 9 tests |
| 08 | Rien n'empêche `latest` ni un pod sans limites ; pas de modèle pour tout le cluster | Gatekeeper ; modèle en 14 exigences conçu en autonomie | Rejets Gatekeeper ; `0 OK, 14 KO` → `14 OK, 0 KO` |

## Points clés

- Chaque requête traverse authentification → RBAC → admission (mutante puis validante) avant etcd.
- PSA et Gatekeeper se complètent : profils normalisés d'un côté, règles maison de l'autre, avec `dryrun` pour inventorier avant de bloquer.
- Aucune couche n'est suffisante seule : la compromission rejouée est bloquée par RBAC, PSA, `securityContext`, NetworkPolicies et Gatekeeper.
- Prouver un modèle, c'est tester autant ce qui doit être **refusé** que ce qui doit passer.

## Questions de réflexion

1. bob (ops) ne peut pas `get secrets`, mais peut `patch deployments`. Comment obtiendrait-il le mot de passe PostgreSQL, et comment ton modèle en tient-il compte ?
2. Tes NetworkPolicies filtrent par labels. Qui, dans ton modèle, peut modifier ces labels ?
3. Ton pipeline a `patch deployments` en prod. Que ferait un attaquant avec son jeton, et quelles couches le limiteraient ?
4. Un éditeur fournit un DaemonSet qui exige `privileged: true`. Quelle démarche suis-tu avant de l'accepter ?

## Critères de validation

- [ ] Gatekeeper `3.17.1` tourne (`gatekeeper-controller-manager` `1/1`).
- [ ] `demo-latest` est rejeté par `[campus-image-tag]`, le `pod-presse` d'origine par `[campus-resources]`, et le `pod-presse` corrigé passe le dry-run.
- [ ] Le tableau M1 à M5 est rempli, avec la couche responsable de chaque blocage.
- [ ] L'auto-évaluation passe de `0 OK, 14 KO` à `14 OK, 0 KO`.
- [ ] `MODELE-RBAC-NETPOL.md` est complété, et `kubectl apply --dry-run=server -f $HOME/campus-app/securite/modele/` passe.

## Et après ?

Le Module 3 se termine. Les ateliers suivants repartent chacun de leur propre starter. Garde `~/campus-app/securite/` : les ServiceAccounts CI de ton modèle préfigurent la chaîne de l'atelier 11, et la règle Prometheus → backend sera celle de l'atelier 10.

<details>
<summary><strong>Nettoyage complet des ateliers 06 à 08 (si le formateur le demande)</strong></summary>

```bash
# Supprimer la release et les namespaces des ateliers 06 à 08
helm uninstall campus -n campus
kubectl delete namespace campus demo-evasion --ignore-not-found
kubectl delete namespace -l cree-par=securite-kubernetes --ignore-not-found
kubectl delete clusterrole,clusterrolebinding,csr -l cree-par=securite-kubernetes --ignore-not-found
# Supprimer les contraintes et règles Gatekeeper
kubectl delete constraints --all
kubectl delete constrainttemplate k8scampusimagetag k8scampusresources k8scampusnoprivileged --ignore-not-found
# Désinstaller Gatekeeper
helm uninstall gatekeeper -n gatekeeper-system
kubectl delete namespace gatekeeper-system --ignore-not-found
```

Le chiffrement des Secrets au repos est **conservé**. Garde `~/campus-app/securite/` : c'est ton livrable.

</details>
