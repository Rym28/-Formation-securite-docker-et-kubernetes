# Atelier fil rouge du Module 3 — Proposer un modèle de RBAC et de Network Policies pour un cluster d'entreprise

**Objectifs pédagogiques**

- concevoir **en autonomie** un modèle RBAC et Network Policies pour un cluster d'entreprise, à partir d'un cahier des charges ;
- justifier chaque droit et chaque flux dans un livrable écrit, avant d'écrire le moindre manifest ;
- traduire le modèle en manifests (namespaces, rôles, ServiceAccounts, NetworkPolicies, contraintes d'admission) ;
- prouver la conformité par une auto-évaluation qui teste autant ce qui doit être **refusé** que ce qui doit passer.

**La règle :** chaque droit et chaque flux ouvert est justifié, et prouvé par un test, y compris ce qui doit être **refusé**.

**Le scénario :** l'Université Horizon veut héberger sur **un seul cluster** le développement et la production du portail campus, la supervision et l'Ingress Controller. Tu repars de l'état de fin des exercices 1 et 2 de l'atelier 08 : `campus` en `restricted`, `securityContext` complets, 6 NetworkPolicies, Gatekeeper et ses règles « pas de `latest` » et « `requests`/`limits` obligatoires », actives sur `campus` seulement. Il manque un modèle pour **tout** le cluster.

> **🖥️ Où taper les commandes ?**
> Sur **ton poste**, le cluster AWS étant piloté à distance. Reste dans le **dossier de l'atelier**. Quand une commande diffère, elle est donnée en deux variantes.

---

## Étape 0 — Préparer l'environnement

**Windows (PowerShell)**

```powershell
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
$env:KUBECONFIG = "$PWD\labs\00-Installation-Cluster\terraform\kubeconfig.yaml"
# Aller dans le dossier de l'atelier
cd "labs\02-Sécurité Kubernetes\Atelier-Fil-Rouge-Module-3-Modele-RBAC-NetPol"
# Vérifier les outils du poste et l'accès au cluster
.\scripts\starter\01-installer-prerequis.ps1
# Recréer l'état de fin des exercices 1 et 2 de l'atelier 08 (Gatekeeper compris) et préparer ~/campus-app
.\scripts\starter\02-preparer-environnement.ps1
# Charger $NODE_IP et les fonctions campus_pf, campus_ingress
. .\scripts\starter\env.ps1
```

**Linux / macOS (Bash)**

```bash
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
export KUBECONFIG=$PWD/labs/00-Installation-Cluster/terraform/kubeconfig.yaml
# Aller dans le dossier de l'atelier
cd "labs/02-Sécurité Kubernetes/Atelier-Fil-Rouge-Module-3-Modele-RBAC-NetPol"
# Vérifier les outils du poste et l'accès au cluster
bash scripts/starter/01-installer-prerequis.sh
# Recréer l'état de fin des exercices 1 et 2 de l'atelier 08 (Gatekeeper compris) et préparer ~/campus-app
bash scripts/starter/02-preparer-environnement.sh
# Charger $NODE_IP et les fonctions campus_pf, campus_ingress
source scripts/starter/env.sh
```

▶️ **À faire :** teste ensuite les deux accès à l'application :

```bash
# Accès par port-forward
campus_pf
# Accès par l'Ingress Traefik
campus_ingress
```

<details>
<summary>🔧 Ce que fait <code>campus_pf</code></summary>

```bash
# Ouvrir un tunnel du port 8080 du poste vers le Service campus-frontend (namespace campus), en arrière-plan
kubectl port-forward svc/campus-frontend 8080:8080 -n campus &
# Laisser au tunnel le temps de s'ouvrir (la fonction attend jusqu'à 15 s qu'il réponde)
sleep 3
# Code HTTP de la page d'accueil, servie par le frontend
curl -s -o /dev/null -w "frontend: %{http_code}  " http://localhost:8080/
# Code HTTP de l'API, relayée par le frontend vers le backend
curl -s -o /dev/null -w "api: %{http_code}\n" http://localhost:8080/api/departments
```

</details>

<details>
<summary>🔧 Ce que fait <code>campus_ingress</code></summary>

```bash
# Page d'accueil par Traefik (NodePort 30080 de k8s-control), avec l'hôte déclaré dans l'Ingress
curl -s -o /dev/null -w "ingress /: %{http_code}  " -H "Host: campus.local" "http://$NODE_IP:30080/"
# L'API par la même entrée
curl -s -o /dev/null -w "ingress /api: %{http_code}\n" -H "Host: campus.local" "http://$NODE_IP:30080/api/departments"
```

</details>

**Résultat attendu :** les contraintes `campus-image-tag` et `campus-resources`, 6 NetworkPolicies, `==> Environnement prêt pour l'atelier fil rouge du Module 3`, puis `frontend: 200  api: 200` et `ingress /: 200  ingress /api: 200`.

▶️ **À faire :** ouvre `~/campus-app` dans **VS Code**. Les fichiers de l'atelier sont dans `securite/` :

| Fichier | Rôle |
| :--- | :--- |
| `MODELE-RBAC-NETPOL.md` | Gabarit du livrable, **à compléter** (repris de la sauvegarde si tu l'avais commencé) |
| `modele/` | Dossier de tes manifests, **à créer** (repris de la sauvegarde s'il existait) |
| `contrainte-image-tag.yaml`, `contrainte-resources.yaml` | Contraintes Gatekeeper de l'atelier 08, **à étendre** (E13) |
| `rbac-equipes.yaml`, `netpol-campus.yaml` | Rôles d'équipe et NetworkPolicies de `campus` : des exemples à décliner |
| `demo/pod-evasion.yaml` | Pod `hostPID` **volontairement non sécurisé** (mouvement M5 de l'atelier 08) |

<details>
<summary><strong>Repartir de zéro</strong></summary>

Relance `02-preparer-environnement` : il supprime les contraintes, les namespaces du modèle et les pods de test, puis recrée `campus` et les règles Gatekeeper de l'atelier 08. Ton livrable et tes manifests sont repris de la sauvegarde : pour repartir du gabarit vierge, supprime-les dans `~/campus-app/securite/` après le script.

</details>

---

## Exercice 1 — Concevoir en autonomie le modèle RBAC et Network Policies de l'entreprise

L'Université Horizon veut héberger sur **un seul cluster** :
- le développement (`campus-dev`) et la production (`campus-prod`) du portail ;
- la supervision (`monitoring` : Prometheus collecte `/actuator/prometheus` sur le backend, port 8080) ;
- l'Ingress Controller (Traefik, namespace `traefik`).

Quatre sujets y travaillent : les développeurs (groupe `campus-devs`), l'exploitation (`campus-ops`), l'équipe sécurité qui audite (`securite-audit`), et le pipeline CI/CD (ServiceAccount `campus-ci-deployer`).

Cet exercice se fait **en autonomie** : c'est un cahier des charges, pas une suite de commandes. Le script `scripts/verifier-modele` contrôle chaque exigence.

### Étape 1 — Mesurer l'état de départ

▶️ **À faire :** ouvre `scripts/verifier-modele.sh` dans VS Code et parcours ses 14 blocs `debut E…`.

▶️ **À faire :** lance l'auto-évaluation sur le cluster tel qu'il est :

> **🔮 Ton pari** — sur les 14 exigences, combien seront déjà `OK` avant que tu aies écrit la moindre ligne ?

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

> **⭐ 🪤 Question piège** — `kubectl auth can-i get secrets -n campus-prod --as=alice --as-group=campus-devs` répond déjà `no`. Pourquoi E3 est-elle quand même `KO` ? Qu'est-ce qu'un test de refus seul ne prouve pas ?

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
| E13 | Les contraintes `campus-image-tag` et `campus-resources` couvrent aussi `campus-dev` et `campus-prod` (`deny` en prod) ; un pod `hostPID` est refusé dans les deux | Atelier 08 |
| E14 | Le livrable `MODELE-RBAC-NETPOL.md` est complet : aucun `______` ni case vide | Cette étape |

▶️ **À faire :** ouvre `securite/MODELE-RBAC-NETPOL.md` et complète-le (une ligne d'exemple est fournie dans chaque tableau), **avant** d'écrire le moindre manifest. Sa section 0 reprend le tableau M1 à M5 que tu as rempli à l'atelier 08, exercice 3.

<details>
<summary><strong>Tu n'as pas fait l'atelier 08 ? Rejouer les mouvements M1 à M5</strong></summary>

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

Pour chaque mouvement, note le résultat observé et la couche qui l'a bloqué (NetworkPolicy, ServiceAccount, `securityContext`, PSA, Gatekeeper).

</details>

> **💡 Pour chaque ligne**, demande-toi « que se passe-t-il si ce sujet est compromis ? ». Méfie-toi de la **lecture indirecte** : qui peut créer un pod ou modifier un Deployment peut y monter n'importe quel Secret du namespace.

> **⭐ 🎭 Dans la peau de l'attaquant** — tu as volé le jeton du pipeline de dev. Pourquoi un ServiceAccount CI **par environnement** te gêne-t-il plus qu'un seul compte lié dans les deux namespaces ?

<details>
<summary><strong>💡 Indice : quels niveaux PSA pour dev et prod ?</strong></summary>

En dev, on bloque au minimum les évasions connues (`baseline`) tout en **avertissant** de ce qui sera refusé en prod (`restricted`) ; en prod, le même profil que `campus`.

</details>

<details>
<summary><strong>💡 Indice : E6 — que doit pouvoir faire le pipeline ?</strong></summary>

Relis le rôle `campus-ci-deployer` de l'atelier 06 (`kubectl set image`, `kubectl rollout status`) et décline-le dans chaque namespace, chacun lié à son propre ServiceAccount.

</details>

### Étape 3 — Traduire le modèle en manifests

▶️ **À faire :** crée tes manifests dans `~/campus-app/securite/modele/` (dossier préparé par le starter), en fichiers numérotés :

| Fichier | Contenu attendu |
| :--- | :--- |
| `00-namespaces.yaml` | E1 |
| `10-rbac-humains.yaml` | E2 à E5 |
| `15-rbac-ci.yaml` | E6 |
| `20-netpol-prod.yaml`, `25-netpol-dev.yaml` | E8 à E12 |

▶️ **À faire :** applique d'abord les namespaces **pour de vrai** (les autres fichiers en dépendent), puis le reste :

```bash
# Créer les namespaces
kubectl apply -f $HOME/campus-app/securite/modele/00-namespaces.yaml
# Valider tout le dossier contre l'API server
kubectl apply --dry-run=server -f $HOME/campus-app/securite/modele/
# Appliquer tout le dossier
kubectl apply -f $HOME/campus-app/securite/modele/
```

▶️ **À faire :** déploie dans `campus-prod` les **doublures** fournies, pour que les tests de flux aient des cibles : trois petits serveurs BusyBox avec **exactement les labels du chart**. Ouvre d'abord `manifests/doublures-campus-prod.yaml` (dossier de l'atelier) :

```bash
# Déployer les doublures de campus-app dans campus-prod
kubectl apply -f manifests/doublures-campus-prod.yaml
# Attendre qu'elles soient prêtes
kubectl rollout status deploy/campus-frontend deploy/campus-backend deploy/campus-postgres -n campus-prod --timeout=120s
```

▶️ **À faire :** étends enfin les deux contraintes Gatekeeper (`contrainte-image-tag.yaml`, `contrainte-resources.yaml`) aux nouveaux namespaces (E13), puis réapplique-les.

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

▶️ **À faire :** relance l'auto-évaluation (même commande qu'à l'étape 1), jusqu'à `14 OK` :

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

> **⭐ 💥 Et si… ton YAML était valide, mais faux ?** Le script teste des flux **réels** : cite deux erreurs qu'une relecture du YAML laisserait passer.

<details>
<summary><strong>💡 Indice : un flux autorisé reste « bloqué »</strong></summary>

Vérifie : (1) le flux est autorisé **des deux côtés** ; (2) tes sélecteurs ont exactement les labels des pods (`kubectl get pods -n campus-prod --show-labels`) ; (3) pour Traefik et Prometheus, namespace ET label sont dans le **même** élément de `from`.

</details>

<details>
<summary><strong>💡 Indice : E13 est KO alors que tes contraintes sont appliquées</strong></summary>

Lis la contrainte : `kubectl get k8scampusimagetag campus-image-tag -o yaml`. En prod, `warn` ne suffit pas : il faut `deny`.

</details>

**Livrable attendu** : `MODELE-RBAC-NETPOL.md` complété, le dossier `securite/modele/` et la sortie `14 OK, 0 KO`.

<details>
<summary>💬 Pour aller plus loin : 4 questions d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)* — comment le script teste-t-il un flux réseau ? Que crée-t-il, et que supprime-t-il à la fin ?

> **💥 Et si… le pipeline déployait la prod avec Helm ?** *(étape 2)* Quels droits lui faudrait-il ? Pourquoi le cahier des charges ne le fait-il pas ?

> **🎭 Dans la peau de l'attaquant** *(étape 4)* — tu as volé l'identité de carol (`securite-audit`) : elle lit les pods de tout le cluster, sans `get secrets`. Peux-tu quand même voir un mot de passe ?

> **⚖️ Tu tranches** *(étape 4)* — pourquoi un `ClusterRoleBinding` pour l'audit ? Et quel risque si la liste de ressources est mal écrite ?
> A) Un seul objet couvre tous les namespaces, même futurs · B) un `RoleBinding` ne peut pas viser un groupe · C) il donne moins de droits qu'un `RoleBinding`

</details>

---

## Ce qui vient de se passer

Bilan du Module 3 :

| Atelier | Faille constatée | Remédiation | Preuve |
| :--- | :--- | :--- | :--- |
| 06 | Token dans chaque pod, Secret en clair dans etcd, `edit` sur `default` | Chiffrement au repos, identités dédiées sans token, rôles d'équipe, accès nominatif et CI courts | Token volé → `401` ; `k8s:enc:secretbox` dans etcd |
| 07 | Backend root, pod `hostPID` qui lit le nœud, réseau plat | PSA `restricted`, `securityContext` complets, refus par défaut + 3 flux | UID non root, `CapEff` nul ; matrice de 9 tests |
| 08 | Rien n'empêche `latest` ni un pod sans limites | Gatekeeper (règles maison, audit `dryrun`) ; compromission rejouée | Rejets Gatekeeper ; M1 à M5 bloqués |
| Fil rouge | Pas de modèle pour tout le cluster | Modèle en 14 exigences conçu en autonomie | `0 OK, 14 KO` → `14 OK, 0 KO` |

## Points clés

- Un modèle d'entreprise se rédige **avant** les manifests : chaque droit et chaque flux y est justifié par un besoin.
- Un ServiceAccount CI par environnement confine la compromission d'un pipeline à son namespace.
- `patch deployments` ou `create pods` valent presque `get secrets` : la lecture indirecte se traite comme un risque explicite.
- Prouver un modèle, c'est tester autant ce qui doit être **refusé** que ce qui doit passer, avec de vrais flux réseau.

## Questions de réflexion

1. bob (ops) ne peut pas `get secrets`, mais peut `patch deployments`. Comment obtiendrait-il le mot de passe PostgreSQL, et comment ton modèle en tient-il compte ?
2. Tes NetworkPolicies filtrent par labels. Qui, dans ton modèle, peut modifier ces labels ?
3. Ton pipeline a `patch deployments` en prod. Que ferait un attaquant avec son jeton, et quelles couches le limiteraient ?
4. Un éditeur fournit un DaemonSet qui exige `privileged: true`. Quelle démarche suis-tu avant de l'accepter ?

## 🧠 Quiz de fin de module 3

1. Tu rejoues le token volé d'un pod `campus-backend` contre l'API, et `kubectl` répond `403`. Pourquoi ?
   A) Le token a expiré pendant l'exfiltration · B) l'API reconnaît bien `system:serviceaccount:campus:default`, mais ce compte n'a presque aucun droit · C) un token de pod ne fonctionne que depuis l'intérieur du cluster
2. Les Secrets sont désormais chiffrés au repos (`k8s:enc:secretbox` dans etcd). Que renvoie `kubectl get secret campus-postgres-secret -n campus -o yaml` à un administrateur ?
   A) Le texte chiffré, illisible sans la clé · B) une erreur, tant que la clé n'est pas dans le kubeconfig · C) le mot de passe, lisible comme avant : le chiffrement protège etcd et ses sauvegardes, pas l'API
3. `campus` passe en PSA `enforce: restricted`, puis tu redémarres le backend qui tourne en root. Que se passe-t-il ?
   A) Le nouveau ReplicaSet reste à 0 pod (`FailedCreate`), et les anciens pods continuent de tourner · B) les anciens pods sont tués immédiatement · C) Kubernetes relance le backend en non-root automatiquement
4. Sous `default-deny`, tu autorises la sortie du frontend vers le backend:8080, mais pas l'entrée du backend depuis le frontend. Le flux passe-t-il ?
   A) Oui : la sortie autorisée suffit · B) oui, mais seulement pour les requêtes DNS · C) non : sous refus par défaut, un flux doit être autorisé des deux côtés
5. Avant d'interdire les pods privilégiés dans tout le cluster, tu veux savoir lesquels existent déjà, sans rien bloquer. Quel réglage de la contrainte Gatekeeper choisis-tu ?
   A) `enforcementAction: dryrun`, puis lecture des violations de l'audit · B) `failurePolicy: Ignore` sur le webhook · C) `enforcementAction: deny`, en excluant `kube-system`

## Critères de validation

- [ ] `MODELE-RBAC-NETPOL.md` est complété, tableau M1 à M5 compris (section 0).
- [ ] `kubectl apply --dry-run=server -f $HOME/campus-app/securite/modele/` passe.
- [ ] Les contraintes `campus-image-tag` et `campus-resources` couvrent `campus`, `campus-dev` et `campus-prod`.
- [ ] L'auto-évaluation passe de `0 OK, 14 KO` à `14 OK, 0 KO`.

## Et après ?

Le Module 3 se termine. Les ateliers suivants repartent chacun de leur propre starter. Garde `~/campus-app/securite/` : les ServiceAccounts CI de ton modèle préfigurent la chaîne de l'atelier 11, la règle Prometheus → backend sera celle de l'atelier 10, et le modèle servira au plan de durcissement du Module 5.

<details>
<summary><strong>Nettoyage complet du Module 3 (si le formateur le demande)</strong></summary>

```bash
# Supprimer la release et les namespaces des ateliers 06 à 08 et du fil rouge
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
