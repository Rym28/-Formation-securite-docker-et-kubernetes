# Atelier 08 — Contrôle d'admission avec Gatekeeper et compromission rejouée

**Objectifs pédagogiques**

- installer Gatekeeper et écrire des règles d'admission (tags d'images, ressources), en mode audit puis en refus ;
- vérifier, en rejouant une compromission, que chaque couche bloque un mouvement différent.

**La règle :** une règle d'admission n'est fiable que prouvée : par le rejet de ce qui doit être **refusé**, et par l'acceptation de ce qui doit passer.

**Point de départ :** l'état de fin de l'atelier 07 (`campus` en `restricted`, `securityContext` complets, 6 NetworkPolicies). Il manque des règles « maison » (pas de `latest`, ressources obligatoires), que PSA ne sait pas exprimer.

> **🖥️ Où taper les commandes ?**
> Sur **ton poste**, le cluster AWS étant piloté à distance. Reste dans le **dossier de l'atelier**. Quand une commande diffère, elle est donnée en deux variantes.

---

## Étape 0 — Préparer l'environnement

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

**Résultat attendu :** 6 NetworkPolicies, `==> Environnement prêt pour l'atelier 08`, puis `frontend: 200  api: 200` et `ingress /: 200  ingress /api: 200`.

▶️ **À faire :** ouvre `~/campus-app` dans **VS Code**. Les fichiers de l'atelier sont dans `securite/` :

| Fichier | Rôle | Exercice |
| :--- | :--- | :--- |
| `gatekeeper-image-tag.yaml`, `contrainte-image-tag.yaml` | Règle « pas de `latest` » et son activation | 1 |
| `gatekeeper-resources.yaml`, `contrainte-resources.yaml` | Règle « `requests`/`limits` obligatoires » | 2 |
| `demo/pod-presse.yaml` | Pod non conforme, **à corriger** | 2 |
| `gatekeeper-privileged.yaml` | Inventaire des pods privilégiés (audit) | 2 |
| `demo/pod-evasion.yaml` | Pod `hostPID` **volontairement non sécurisé** | 3 |

▶️ **À faire :** ouvre `campus-chart/values.yaml` dans VS Code et repère les tags d'images et les `resources` de chaque composant.

<details>
<summary><strong>Repartir de zéro</strong></summary>

Relance `02-preparer-environnement` : il supprime les contraintes, les pods de test (et les namespaces de l'atelier fil rouge s'ils existent), puis recrée `campus`. Pour refaire aussi l'installation de Gatekeeper : `helm uninstall gatekeeper -n gatekeeper-system`, puis `kubectl delete namespace gatekeeper-system`.

</details>

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **🕵️ Enquête** *(étape 0)* — pendant le déploiement, ouvre `campus-chart/values.yaml` : quels tags d'images et quelles `resources` chaque composant utilise-t-il ? Ce sont les deux points que tes règles Gatekeeper vont contrôler.

</details>

---

## Exercice 1 — Installer Gatekeeper et interdire latest

Chaque requête vers l'API server traverse : **authentification** → **autorisation** RBAC → **admission** (contrôleurs *mutating*, puis *validating*) → écriture dans etcd. PSA est un contrôleur intégré aux règles figées. **OPA Gatekeeper** est un webhook qui applique **tes** règles, écrites en Rego : une `ConstraintTemplate` décrit la logique, une `Constraint` l'active sur un périmètre.

### Étape 1 — Installer Gatekeeper

▶️ **À faire :** regarde d'abord quels contrôleurs d'admission sont activés, puis installe Gatekeeper (version épinglée) :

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

> **⭐ 💥 Et si… Gatekeeper tombait en panne ?** Que deviennent les créations de pods : tout est bloqué, ou tout passe ?

<details>
<summary><strong>💡 Indice : que fait l'API server quand le webhook ne répond pas ?</strong></summary>

Lis le champ `failurePolicy` : `kubectl get validatingwebhookconfigurations gatekeeper-validating-webhook-configuration -o yaml`. `Ignore` laisse passer, `Fail` rejette.

</details>

### Étape 2 — Interdire latest et les images sans tag

Un tag `latest` (ou absent) est mobile : la même ligne de manifest peut déployer demain une autre image, non analysée.

▶️ **À faire :** ouvre `securite/gatekeeper-image-tag.yaml` et `securite/contrainte-image-tag.yaml`.

> **⭐ 🕵️ Enquête**
> 1. Dans le Rego, que représente `conteneurs[c]` ? Pourquoi quatre lignes ?
> 2. Quels sont les deux cas de `violation` ?
> 3. Sur quels namespaces et quels types d'objets la contrainte s'applique-t-elle ? Pourquoi viser aussi les Deployments, et pas seulement les Pods ?

▶️ **À faire :** applique la logique de la règle (la ConstraintTemplate) :

```bash
# Créer la ConstraintTemplate (la logique)
kubectl apply -f $HOME/campus-app/securite/gatekeeper-image-tag.yaml
```

▶️ **À faire :** attends une dizaine de secondes que Gatekeeper crée le type `K8sCampusImageTag`, puis active la contrainte :

```bash
# La template est-elle prise en compte ? (attendu : true)
kubectl get constrainttemplate k8scampusimagetag -o jsonpath='{.status.created}'
# Valider puis créer la Constraint (l'activation sur campus)
kubectl apply --dry-run=server -f $HOME/campus-app/securite/contrainte-image-tag.yaml
kubectl apply -f $HOME/campus-app/securite/contrainte-image-tag.yaml
```

▶️ **À faire :** attends encore 10 secondes, puis teste avec un déploiement « pressé » qui utilise `latest` :

> **🔮 Ton pari** — ce Deployment en `latest` : qui va réagir, PSA, Gatekeeper ou les deux ? Et qui va vraiment le rejeter ?

```bash
# Un Deployment en latest dans campus
kubectl create deployment demo-latest -n campus --image=nginxinc/nginx-unprivileged:latest
```

**Résultat attendu :** des avertissements PSA (`would violate PodSecurity`), puis le **rejet** : `admission webhook "validation.gatekeeper.sh" denied the request: [campus-image-tag] … tag 'latest' interdit`. Deux contrôleurs, deux couches.

> **⭐ 🕵️ Enquête** — relis la sortie : pourquoi PSA a-t-il seulement averti, alors que Gatekeeper a rejeté ?

<details>
<summary><strong>💡 Indice : <code>no matches for kind "K8sCampusImageTag"</code></strong></summary>

Gatekeeper crée le type de la contrainte **après** avoir lu la template. Attends quelques secondes que `status.created` vaille `true`, puis réapplique la contrainte.

</details>

<details>
<summary>💬 Pour aller plus loin : 2 questions d'approfondissement</summary>

> **⚖️ Tu tranches** *(étape 1)* — PSA est intégré à l'API server, Gatekeeper est un webhook externe. Quel avantage, quel inconvénient pour Gatekeeper ?
> A) Règles libres, mais un composant de plus qui peut tomber · B) plus rapide, mais limité aux Pods · C) aucun : il fait la même chose que PSA

> **🪤 Question piège** *(étape 2)* — la règle accepte `postgres:16-alpine`. Est-ce suffisant pour garantir que l'image sera la même demain ?

</details>

---

## Exercice 2 — Exiger des ressources et inventorier les pods privilégiés

### Étape 1 — Exiger requests et limits

Sans `limits`, un pod emballé (fuite mémoire, minage après compromission) affame tout le nœud ; sans `requests`, l'ordonnanceur place les pods à l'aveugle.

▶️ **À faire :** ouvre `securite/gatekeeper-resources.yaml` et `securite/contrainte-resources.yaml`.

▶️ **À faire :** applique la règle, attends 10 secondes, puis active la contrainte :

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

▶️ **À faire :** ouvre `securite/demo/pod-presse.yaml` (conforme à `restricted`, mais en `latest` et sans ressources), puis tente de le créer :

```bash
# Créer le pod non conforme (attendu : rejet)
kubectl apply -f $HOME/campus-app/securite/demo/pod-presse.yaml
```

**Résultat attendu :** le rejet liste **toutes** les violations à la fois : `tag 'latest' interdit`, puis les quatre `requests`/`limits` manquants. PSA, lui, n'a rien à redire.

▶️ **À faire :** corrige `securite/demo/pod-presse.yaml` dans VS Code (tag `1.27-alpine`, `requests` 10m/32Mi, `limits` 100m/64Mi, et un `emptyDir` sur `/tmp` pour NGINX), puis vérifie qu'il passe, et que campus-app est toujours accepté :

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

> **⭐ ⚖️ Tu tranches** — quand le refus de `pod-presse` a-t-il lieu ? Le pod existe-t-il dans `kubectl get pods` ?
> A) Avant le choix d'un nœud · B) après le choix d'un nœud, au démarrage · C) sur le nœud, à la première requête
>
> **⭐ 💥 Et si… quelqu'un retirait les `resources` de `values.yaml` ?** D'où viennent les `requests`/`limits` de campus-app, et que se passerait-il ?

### Étape 2 — (Option) Inventorier les pods privilégiés en mode audit

Avant d'imposer une règle à tout le cluster, on la pose en `enforcementAction: dryrun` : Gatekeeper ne bloque rien, mais son **audit** (toutes les 60 s) liste les objets qui la violent.

▶️ **À faire :** ouvre `securite/gatekeeper-privileged.yaml`, puis applique-le. Si la contrainte est refusée (`no matches for kind`), relance la commande 10 secondes plus tard :

```bash
# Template et contrainte en mode audit (dryrun), sur tout le cluster sauf kube-system et gatekeeper-system
kubectl apply -f $HOME/campus-app/securite/gatekeeper-privileged.yaml
```

▶️ **À faire :** attends une à deux minutes, puis lis le résultat de l'audit :

```bash
# Nombre de violations, puis les pods privilégiés trouvés
kubectl get k8scampusnoprivileged cluster-no-privileged -o json | jq -r -f scripts/requetes/violations.jq
```

**Résultat attendu :** quelques violations légitimes, typiquement les pods `calico-node` et `csi-node-driver` de `calico-system` (un CNI a besoin de privilèges). Tu verras peut-être aussi des pods `default/node-debugger-k8s-control-…` : ce sont les shells de nœud de l'atelier 06 (`kubectl debug node --profile=sysadmin` crée un pod **privilégié**). D'où l'intérêt de l'audit : décider des **exceptions documentées** avant de passer en `deny`, et repérer ce qui traîne.

<details>
<summary>💬 Pour aller plus loin : 3 questions d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)* — combien de violations différentes cette règle peut-elle produire pour un même conteneur ?

> **⚖️ Tu tranches** *(étape 2)* — laquelle de ces règles PSA ne sait-il pas exprimer ? Cite ensuite une règle que Gatekeeper fait moins bien que PSA.
> A) Interdire `hostPID` · B) interdire le tag `latest` · C) interdire `privileged: true`

> **💥 Et si… tu passais en `deny` sans exclure `calico-system` ?** *(étape 2)* Que se passerait-il après le redémarrage d'un nœud ?

</details>

---

## Exercice 3 — Rejouer la compromission du frontend

▶️ **À faire :** joue l'attaquant qui exécute des commandes dans le frontend, et rejoue ces cinq mouvements :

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

▶️ **À faire :** note les résultats dans le tableau ci-dessous ; tu le reporteras dans la section 0 du livrable de l'atelier fil rouge du Module 3 :

| Mouvement | Résultat observé | Couche qui a bloqué |
| :--- | :--- | :--- |
| M1 Pivot frontend → PostgreSQL | | |
| M2 Vol du token | | |
| M3 Dépôt d'un script | | |
| M4 Opérations privilégiées | | |
| M5 Pod `hostPID` | | |

Aucune couche n'est suffisante seule : si une NetworkPolicy était mal écrite, l'absence de token et le système de fichiers en lecture seule tiendraient encore. C'est la **défense en profondeur**.

> **⭐ 🎭 Dans la peau de l'attaquant** — tu as compromis le **backend**, pas le frontend. Quel flux autorisé exploites-tu ? Quelle couche te limite encore ?
>
> **⭐ 💥 Et si… les NetworkPolicies disparaissaient ?** Lequel des cinq mouvements réussirait ?

<details>
<summary><strong>💡 Indice : M5 est rejeté par une autre règle que prévu</strong></summary>

Le pod passe par PSA (`restricted` interdit `hostPID`) **et** par Gatekeeper (ni tag épinglé sûr, ni ressources). Le message peut citer l'un, l'autre ou les deux. Note la couche observée, et l'autre comme seconde barrière.

</details>

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **🕵️ Enquête** *(tableau M1 à M5)* — M1 répond `download timed out`, et non une erreur immédiate. Où le paquet a-t-il été arrêté ?

</details>

---

## Points clés

- Chaque requête traverse authentification → RBAC → admission (mutante puis validante) avant etcd.
- PSA et Gatekeeper se complètent : profils normalisés d'un côté, règles maison de l'autre, avec `dryrun` pour inventorier avant de bloquer.
- Aucune couche n'est suffisante seule : la compromission rejouée est bloquée par RBAC, PSA, `securityContext`, NetworkPolicies et Gatekeeper.

## Critères de validation

- [ ] Gatekeeper `3.17.1` tourne (`gatekeeper-controller-manager` `1/1`).
- [ ] `demo-latest` est rejeté par `[campus-image-tag]`, le `pod-presse` d'origine par `[campus-resources]`, et le `pod-presse` corrigé passe le dry-run.
- [ ] Le tableau M1 à M5 est rempli, avec la couche responsable de chaque blocage.

## Et après ?

Continue avec l'**[atelier fil rouge du Module 3](../Atelier-Fil-Rouge-Module-3-Modele-RBAC-NetPol/README.md)** : tu y conçois en autonomie le modèle RBAC et Network Policies de tout le cluster, et tu y reportes ton tableau M1 à M5. Son starter recrée l'état de fin des exercices 1 et 2 (Gatekeeper et ses deux règles) : ne nettoie rien.
