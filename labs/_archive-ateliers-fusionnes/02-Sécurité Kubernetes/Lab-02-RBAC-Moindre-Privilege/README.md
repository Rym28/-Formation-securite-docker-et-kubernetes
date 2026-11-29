# Lab 02 — RBAC et moindre privilège en pratique

## Objectif

RBAC (Role-Based Access Control) est le système d'autorisation de Kubernetes. Chaque action sur le cluster — créer un pod, lire un secret, lister des déploiements — est contrôlée par des règles RBAC. Bien configuré, RBAC est une défense en profondeur puissante. Mal configuré, il crée des vecteurs d'escalade de privilèges catastrophiques.

L'erreur la plus courante est d'attribuer des droits excessifs par commodité : un ServiceAccount avec `cluster-admin`, des wildcards `*` dans les verbes ou les ressources, des RoleBindings dans le namespace `kube-system`. Chacun de ces excès est une porte ouverte pour un attaquant qui compromet un pod.

Dans ce lab, tu vas partir d'une configuration RBAC volontairement trop permissive, identifier chaque excès, et le corriger jusqu'à atteindre le principe du moindre privilège.

Tu vas :
- Comprendre la hiérarchie : ServiceAccount → Role / ClusterRole → RoleBinding / ClusterRoleBinding
- Identifier les droits excessifs avec `kubectl auth can-i` et les outils d'audit RBAC
- Créer des Roles précis avec des verbes spécifiques sur des ressources spécifiques
- Démontrer qu'une mauvaise configuration RBAC permet l'escalade de privilèges depuis un pod compromis
- Mettre en place un ServiceAccount avec `automountServiceAccountToken: false`
- Comprendre la différence entre Role (namespaced) et ClusterRole (cluster-wide)

La règle : **des verbes précis, des ressources nommées, dans le namespace strict. Pas de wildcards, pas de cluster-admin pour des workloads applicatifs.**

---

## Étape 1 — Créer une configuration RBAC trop permissive

**Objectif :** déployer une configuration RBAC volontairement excessive pour observer les droits qu'un attaquant pourrait exploiter depuis un pod compromis.

Créer un namespace de test, un ServiceAccount, et un pod qui l'utilise — tout en yaml pour contrôler exactement ce qui est déployé :

```bash
kubectl create namespace rbac-lab
```

Créer le ServiceAccount applicatif :

```bash
kubectl create serviceaccount app-sa -n rbac-lab
```

Lui accorder `cluster-admin` — la mauvaise pratique à démontrer :

```bash
kubectl create clusterrolebinding app-sa-admin \
  --clusterrole=cluster-admin \
  --serviceaccount=rbac-lab:app-sa
```

Vérifier ce que ce ServiceAccount peut faire :

```bash
kubectl auth can-i --list --as=system:serviceaccount:rbac-lab:app-sa | head -20
```

<details open>
<summary><strong>Point de contrôle — Combien d'actions peut faire ce ServiceAccount ?</strong></summary>

Choisir la bonne réponse :

- A) Uniquement lire les pods de son namespace
- B) Toutes les actions sur toutes les ressources de son namespace
- C) Toutes les actions sur toutes les ressources de tout le cluster

<details>
<summary>Réponse</summary>

**C — toutes les actions sur tout le cluster.**

`cluster-admin` est le rôle le plus permissif de Kubernetes. Un ServiceAccount avec ce rôle peut créer des pods privilégiés, lire tous les secrets, modifier les règles RBAC elles-mêmes, ou supprimer des namespaces entiers. C'est le pire anti-pattern RBAC.

</details>
</details>

---

## Étape 2 — Démontrer l'escalade de privilèges depuis un pod compromis

**Objectif :** depuis un pod utilisant un ServiceAccount trop permissif, démontrer concrètement ce qu'un attaquant peut faire avec des droits excessifs.

Déployer le pod via un manifest YAML pour associer explicitement le ServiceAccount :

```bash
kubectl apply -f - << 'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: attacker-pod
  namespace: rbac-lab
spec:
  serviceAccountName: app-sa        # le pod hérite des droits cluster-admin de ce SA
  automountServiceAccountToken: true # token JWT monté automatiquement dans /var/run/secrets/...
  containers:
  - name: kubectl
    image: bitnami/kubectl:latest
    command: ["sleep", "3600"]
YAML

kubectl wait --for=condition=Ready pod/attacker-pod -n rbac-lab --timeout=60s
```

Simuler les actions d'un attaquant depuis ce pod compromis :

Lister tous les secrets de tous les namespaces :

```bash
kubectl exec -n rbac-lab attacker-pod -- \
  kubectl get secrets --all-namespaces
```

> Avec `cluster-admin`, l'attaquant voit les secrets de chaque namespace — tokens, credentials cloud, certificats.

Lire les secrets de `kube-system` :

```bash
kubectl exec -n rbac-lab attacker-pod -- \
  kubectl get secrets -n kube-system -o name | head -5
```

Vérifier s'il peut créer des pods dans kube-system :

```bash
kubectl exec -n rbac-lab attacker-pod -- \
  kubectl auth can-i create pods -n kube-system
```

> Attendu : `yes` — l'attaquant pourrait créer un pod `privileged: true` dans kube-system pour s'échapper vers le nœud hôte.

<details open>
<summary><strong>Point de contrôle — Que peut faire un attaquant depuis ce pod ?</strong></summary>

Choisir la bonne réponse :

- A) Rien — le pod est isolé dans son namespace
- B) Lire les secrets de son namespace uniquement
- C) Lire tous les secrets du cluster, créer des pods privilégiés, modifier RBAC

<details>
<summary>Réponse</summary>

**C — compromission complète du cluster.**

Avec `cluster-admin`, l'attaquant peut exfiltrer tous les secrets (credentials cloud, tokens d'autres services), créer un pod `privileged: true` dans n'importe quel namespace pour prendre le contrôle du nœud hôte, ou modifier les règles RBAC pour se créer une backdoor persistante.

</details>
</details>

---

## Étape 3 — Corriger : créer un Role au moindre privilège

**Objectif :** remplacer le ClusterRole excessif par un Role namespaced précis — uniquement les verbes et ressources strictement nécessaires.

### Supprimer le binding dangereux

```bash
kubectl delete clusterrolebinding app-sa-admin
```

> Le `ClusterRoleBinding` qui donnait `cluster-admin` à `app-sa` est supprimé. Le ServiceAccount existe toujours mais n'a plus aucun droit — aucun Role ne lui est lié.

### Créer un Role précis — uniquement lire les pods du namespace rbac-lab

```bash
kubectl apply -f - << 'YAML'
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: pod-reader
  namespace: rbac-lab
rules:
- apiGroups: [""]       # "" = API core (pods, secrets, services...)
  resources: ["pods"]   # uniquement les pods
  verbs: ["get", "list", "watch"]  # lecture seule — pas de create/delete/patch
YAML
```

> Un `Role` est **namespaced** : il n'a d'effet que dans le namespace où il est créé (`rbac-lab`). Contrairement à un `ClusterRole`, il ne peut pas accorder de droits sur d'autres namespaces.

### Lier le Role au ServiceAccount

```bash
kubectl create rolebinding app-sa-pod-reader \
  --role=pod-reader \
  --serviceaccount=rbac-lab:app-sa \
  -n rbac-lab
```

> `RoleBinding` = colle entre un **sujet** (ici le ServiceAccount `rbac-lab:app-sa`) et un **Role** (`pod-reader`). Sans ce binding, le Role existait mais n'était lié à personne.

### Vérifier les nouveaux droits

```bash
kubectl auth can-i --list --as=system:serviceaccount:rbac-lab:app-sa -n rbac-lab
```

> `--as=system:serviceaccount:<namespace>:<name>` simule l'identité de ce ServiceAccount sans avoir à créer un token. La commande liste toutes les paires `(verbe, ressource)` autorisées — la liste doit être très courte : uniquement `get/list/watch` sur `pods`.

Vérifier que l'escalade n'est plus possible :

Tenter de lire les secrets — doit retourner 403 :

```bash
kubectl exec -n rbac-lab attacker-pod -- \
  kubectl get secrets -n rbac-lab 2>&1
```

> Attendu : `Error from server (Forbidden)` — le Role `pod-reader` n'autorise pas l'accès aux secrets.

Tenter d'accéder à kube-system — doit échouer :

```bash
kubectl exec -n rbac-lab attacker-pod -- \
  kubectl get secrets -n kube-system 2>&1
```

> Attendu : `Error from server (Forbidden)` — le Role est namespaced, il ne donne aucun droit hors de `rbac-lab`.

Lister les pods du namespace — doit réussir :

```bash
kubectl exec -n rbac-lab attacker-pod -- \
  kubectl get pods -n rbac-lab
```

> C'est le seul droit accordé par le Role `pod-reader`.

<details open>
<summary><strong>Point de contrôle — Quelle est la différence entre Role et ClusterRole ?</strong></summary>

Choisir la bonne réponse :

- A) ClusterRole est plus sécurisé — il n'autorise que les actions au niveau cluster
- B) Role est namespaced (limité à un namespace), ClusterRole est cluster-wide (tous namespaces)
- C) Il n'y a pas de différence fonctionnelle, juste une convention de nommage

<details>
<summary>Réponse</summary>

**B — Role est namespaced, ClusterRole est cluster-wide.**

Un Role ne peut accorder des droits que dans le namespace où il est défini. Un ClusterRole peut accorder des droits sur l'ensemble du cluster, ou être utilisé via un RoleBinding pour restreindre son application à un namespace. Utiliser un ClusterRole avec un ClusterRoleBinding donne des droits sur tout le cluster — éviter pour les workloads applicatifs.

</details>
</details>

---

## Étape 4 — Désactiver le montage automatique du token

**Objectif :** éliminer le vecteur d'attaque principal en désactivant le montage automatique du token ServiceAccount sur les pods qui n'en ont pas besoin.

Pour les pods qui n'ont pas besoin d'appeler l'API server, couper le vecteur à la source :

```bash
kubectl apply -f - << 'YAML'
apiVersion: v1
kind: ServiceAccount
metadata:
  name: no-api-sa
  namespace: rbac-lab
automountServiceAccountToken: false   # aucun token ne sera monté dans les pods utilisant ce SA
---
apiVersion: v1
kind: Pod
metadata:
  name: no-token-pod
  namespace: rbac-lab
spec:
  serviceAccountName: no-api-sa
  containers:
  - name: app
    image: alpine:3.18
    command: ["sleep", "3600"]
YAML

kubectl wait --for=condition=Ready pod/no-token-pod -n rbac-lab --timeout=60s

# Vérifier que le répertoire du token n'existe pas
kubectl exec -n rbac-lab no-token-pod -- \
  ls /var/run/secrets/kubernetes.io/serviceaccount/ 2>&1
# Attendu : "No such file or directory" — aucun token accessible depuis ce pod
```

<details open>
<summary><strong>Point de contrôle — Pourquoi désactiver automountServiceAccountToken ?</strong></summary>

Choisir la bonne réponse :

- A) Pour améliorer les performances — le montage du token ralentit le démarrage
- B) Pour supprimer le vecteur d'accès à l'API server depuis un pod compromis qui n'en a pas besoin
- C) Obligatoire depuis Kubernetes 1.25

<details>
<summary>Réponse</summary>

**B — supprimer le vecteur d'accès à l'API server.**

Si un pod n'a pas besoin d'appeler l'API server Kubernetes, il ne doit pas avoir de token. Un attaquant qui compromet ce pod ne peut pas utiliser le token pour pivoter vers l'API server et escalader ses privilèges. C'est l'application du moindre privilège au niveau des credentials — supprimer ce qu'on n'utilise pas.

</details>
</details>

---

## Nettoyage

```bash
kubectl delete namespace rbac-lab
kubectl delete clusterrolebinding app-sa-admin 2>/dev/null || true
```

---

## Ce qui vient de se passer

Tu as démontré concrètement comment un ServiceAccount avec `cluster-admin` permet la compromission complète d'un cluster depuis un pod, déployé le pod via un manifest YAML pour contrôler explicitement le ServiceAccount associé, puis corrigé en appliquant le moindre privilège : Role namespaced avec verbes précis, et suppression du token pour les pods qui n'en ont pas besoin.

---

## Points clés

- Les pods héritent des droits RBAC de leur ServiceAccount — choisir le SA avec soin
- Déployer via `kubectl apply -f` plutôt que `kubectl run --serviceaccount` : le YAML documente explicitement le SA associé et est versionnable
- `cluster-admin` sur un ServiceAccount applicatif = compromission totale si le pod est compromis
- Role (namespaced) vs ClusterRole (cluster-wide) — toujours préférer le plus restrictif
- `automountServiceAccountToken: false` supprime le vecteur d'accès à l'API server pour les pods qui n'en ont pas besoin
- Pas de wildcards `*` dans les verbes ou ressources — des permissions explicites uniquement
