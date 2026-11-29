# Lab 01 — Modèle de menace Kubernetes et sécurité de l'API server

## Objectif

Kubernetes expose une API centrale — le kube-apiserver — qui contrôle absolument tout : créer des pods, lire des secrets, modifier des déploiements, escalader des privilèges. Cette API est le cœur du cluster. Qui peut l'appeler, avec quels droits, depuis où — ce sont les questions fondamentales de la sécurité Kubernetes.

Dans ce lab, tu vas :
- Cartographier la surface d'attaque de l'API server depuis l'intérieur du cluster
- Comprendre comment Kubernetes authentifie les utilisateurs via certificats X.509
- Simuler un pod compromis qui tente d'accéder aux secrets via son token
- Auditer les permissions RBAC des ServiceAccounts
- Désactiver l'authentification anonyme sur l'API server

La règle : **chaque appel à l'API server doit être authentifié, autorisé par RBAC, et journalisé.**

---

## Étape 1 — Identifier la surface d'attaque de l'API server

**Objectif :** localiser l'adresse interne du kube-apiserver et comprendre ce qu'un attaquant peut tenter d'y faire sans credentials.

### Qu'est-ce qu'un endpoint ?

Dans Kubernetes, un **endpoint** est l'adresse IP et le port réels derrière un Service. Quand tu interroges `kubectl get endpoints kubernetes`, tu obtiens l'adresse à laquelle l'API server écoute réellement — pas le nom DNS du Service, mais l'IP + port concrets.

Récupère l'adresse interne du kube-apiserver :

```bash
kubectl get endpoints kubernetes -n default
```

> Résultat attendu : `kubernetes   10.x.x.x:6443   <age>` — c'est l'adresse interne de ton kube-apiserver.

Vérifie la configuration de l'API server (ports exposés, bind-address) :

```bash
kubectl get pod kube-apiserver-$(hostname) -n kube-system -o yaml | grep -E "port|bind-address|insecure"
```

<details open>
<summary><strong>Point de contrôle — Que retourne l'API server sans credentials ?</strong></summary>

Choisir la bonne réponse :

- A) Une erreur 404 — le endpoint n'existe pas
- B) Une réponse 200 avec la liste des namespaces — l'accès anonyme est autorisé
- C) Une erreur 401 Unauthorized — toute requête non authentifiée est rejetée

<details>
<summary>Réponse</summary>

**C — 401 Unauthorized.**

Par défaut avec kubeadm, l'accès anonyme est désactivé pour les endpoints sensibles. L'API server retourne `401 Unauthorized` sans credentials valides.

</details>
</details>

---

## Étape 2 — S'authentifier avec un certificat client X.509

**Objectif :** comprendre comment kubectl s'authentifie auprès de l'API server via certificats X.509, et inspecter ces certificats directement sur le nœud.

### Inspecter le kubeconfig

Affiche la configuration kubectl actuelle :

```bash
kubectl config view
```

Affiche le contexte actif :

```bash
kubectl config current-context
kubectl config get-contexts
```

### Inspecter et préparer les fichiers de certificat

Les certificats admin sont dans `/etc/kubernetes/pki/` et appartiennent à `root`. `sudo` est requis.

Vérifie les fichiers et leurs permissions :

```bash
sudo ls -lh /etc/kubernetes/pki/apiserver-kubelet-client.*
```

> `apiserver-kubelet-client.crt` → certificat client PEM — commence par `-----BEGIN CERTIFICATE-----`
> `apiserver-kubelet-client.key` → clé privée RSA PEM — commence par `-----BEGIN RSA PRIVATE KEY-----`

Lis le sujet du certificat — CN = nom utilisateur K8s, O = groupe RBAC :

```bash
sudo openssl x509 -in /etc/kubernetes/pki/apiserver-kubelet-client.crt -noout -subject -issuer
```

> Résultat attendu :
> ```
> subject=O=system:masters, CN=kube-apiserver-kubelet-client
> issuer=CN=kubernetes
> ```
> Le groupe `system:masters` est automatiquement lié au rôle `cluster-admin`.

Vérifie que la clé est bien RSA PEM :

```bash
sudo head -1 /etc/kubernetes/pki/apiserver-kubelet-client.key
```

> Doit afficher : `-----BEGIN RSA PRIVATE KEY-----`

Vérifie l'intégrité de la clé :

```bash
sudo openssl rsa -in /etc/kubernetes/pki/apiserver-kubelet-client.key -check -noout
```

> Résultat attendu : `RSA key ok`

### Tester l'authentification depuis l'intérieur du nœud

Copie les certificats dans `/tmp` pour les rendre lisibles sans sudo :

```bash
sudo cp /etc/kubernetes/pki/apiserver-kubelet-client.crt /tmp/client.crt
sudo cp /etc/kubernetes/pki/apiserver-kubelet-client.key /tmp/client.key
sudo chmod 644 /tmp/client.crt /tmp/client.key
```

Appelle l'API server avec ces certificats depuis le nœud :

```bash
curl -k \
  --cert /tmp/client.crt \
  --key  /tmp/client.key \
  https://127.0.0.1:6443/api/v1/namespaces | python3 -m json.tool | head -20
```

> `--cert` = certificat client (`.crt`) — prouve ton identité (CN=kube-apiserver-kubelet-client)
> `--key` = clé privée (`.key`) — prouve que tu possèdes ce certificat

<details open>
<summary><strong>Point de contrôle — Comment Kubernetes identifie-t-il un utilisateur via certificat ?</strong></summary>

Choisir la bonne réponse :

- A) Par un nom d'utilisateur et mot de passe stockés dans etcd
- B) Par un certificat client X.509 — le CN devient le nom d'utilisateur, l'O devient le groupe
- C) Par une clé SSH associée au compte Linux sur le nœud

<details>
<summary>Réponse</summary>

**B — certificat client X.509.**

Le champ **CN** (Common Name) devient le nom d'utilisateur Kubernetes. Le champ **O** (Organization) devient le groupe RBAC. `O=system:masters` est automatiquement lié au rôle `cluster-admin`.

</details>
</details>

---

## Étape 3 — Ce qu'un pod compromis peut faire : accéder aux secrets

**Objectif :** simuler un pod compromis qui tente d'utiliser son token de ServiceAccount pour appeler l'API server depuis l'intérieur du cluster.

### Contexte : les fichiers montés automatiquement dans chaque pod

Chaque pod Kubernetes reçoit automatiquement trois fichiers dans `/var/run/secrets/kubernetes.io/serviceaccount/` :

| Fichier | Rôle |
|---|---|
| `token` | JWT signé par Kubernetes — identifie le ServiceAccount du pod |
| `ca.crt` | Certificat de la CA du cluster — permet de vérifier le TLS du kube-apiserver |
| `namespace` | Nom du namespace courant |

Ce mécanisme est pratique pour les pods qui ont besoin d'appeler l'API server — mais il devient un vecteur d'attaque si le pod est compromis.

### Lancer le pod de test

```bash
kubectl run api-test --image=curlimages/curl:latest -it -- sh
```

Une fois dans le shell du pod, exécuter les commandes suivantes une par une :

### Lire les fichiers montés automatiquement

Affiche le namespace courant :

```bash
cat /var/run/secrets/kubernetes.io/serviceaccount/namespace
```

> Affiche `default` — le namespace du pod.

Charge le token JWT dans une variable :

```bash
TOKEN=$(cat /var/run/secrets/kubernetes.io/serviceaccount/token)
```

Sauvegarde le token dans un fichier accessible depuis l'extérieur du pod :

```bash
cat /var/run/secrets/kubernetes.io/serviceaccount/token > /tmp/pod-token.txt
```

Quitte le pod temporairement pour décoder le token depuis le nœud (où `python3` est disponible) :

```bash
exit
```

Depuis le nœud EC2, récupère le fichier et décode le payload JWT :

```bash
kubectl cp api-test:/tmp/pod-token.txt /tmp/pod-token.txt 2>/dev/null || true
```

```bash
cat /tmp/pod-token.txt | cut -d. -f2 | tr '_-' '/+' | base64 -d 2>/dev/null | python3 -m json.tool
```

> Le token est un **JWT** (JSON Web Token) en 3 parties séparées par des points : `header.payload.signature`. `cut -d. -f2` extrait la partie payload (encodée en base64url). `tr '_-' '/+'` convertit l'alphabet base64url → base64 standard avant le décodage. Le résultat JSON contient `"sub": "system:serviceaccount:default:default"` — l'identité du ServiceAccount, son namespace, et le nom du pod.

Reviens dans le pod pour continuer :

```bash
kubectl exec -it api-test -- sh
```

### Définir les variables de connexion

```bash
CA=/var/run/secrets/kubernetes.io/serviceaccount/ca.crt
APISERVER=https://kubernetes.default.svc
```

> `ca.crt` — la CA racine du cluster. `curl --cacert $CA` l'utilise pour valider l'identité TLS du kube-apiserver, évitant les attaques man-in-the-middle internes.
>
> `kubernetes.default.svc` — le nom DNS interne du kube-apiserver. Il résout vers la ClusterIP du Service `kubernetes` dans le namespace `default` (typiquement `10.96.0.1`) — accessible depuis tout pod du cluster.

### Tenter de lister les pods

```bash
curl -s --cacert $CA -H "Authorization: Bearer $TOKEN" $APISERVER/api/v1/namespaces/default/pods
```

> `-H "Authorization: Bearer $TOKEN"` envoie le JWT dans le header HTTP. Le kube-apiserver décode le JWT, identifie le ServiceAccount, consulte RBAC pour décider d'autoriser ou refuser.
>
> **Résultat attendu :** `403 Forbidden` — le ServiceAccount `default` n'a pas le droit `list pods` par défaut depuis Kubernetes 1.24.

### Tenter de lire les secrets du namespace default

```bash
curl -s --cacert $CA \
  -H "Authorization: Bearer $TOKEN" \
  $APISERVER/api/v1/namespaces/default/secrets
```

> Résultat attendu : `403 Forbidden` — le ServiceAccount `default` n'a pas le droit `get secrets`.

### Tenter de lire les secrets de kube-system

```bash
curl -s --cacert $CA \
  -H "Authorization: Bearer $TOKEN" \
  $APISERVER/api/v1/namespaces/kube-system/secrets
```

> Résultat attendu : `403 Forbidden` — accès refusé sur un namespace différent.

<details open>
<summary><strong>Point de contrôle — Le ServiceAccount par défaut a-t-il accès aux secrets ?</strong></summary>

Choisir la bonne réponse :

- A) Oui — le ServiceAccount `default` a accès à tous les secrets du namespace
- B) Non — le ServiceAccount `default` a des droits très limités depuis Kubernetes 1.24
- C) Oui — tous les pods ont accès à tous les secrets du cluster

<details>
<summary>Réponse</summary>

**B — droits très limités depuis Kubernetes 1.24.**

Depuis 1.24, le ServiceAccount `default` n'a presque aucun droit RBAC. Les appels aux secrets retournent `403 Forbidden`. Ce n'était pas toujours le cas dans les versions antérieures.

</details>
</details>

---

## Étape 4 — Auditer les permissions des ServiceAccounts

**Objectif :** inspecter méthodiquement les ServiceAccounts, ClusterRoles et bindings pour identifier les permissions excessives — avant d'utiliser `auth can-i`.

### Différence entre un pod avec SA par défaut et un pod sans SA

| Situation | Token monté ? | Accès API server ? | Risque si compromis |
|---|---|---|---|
| Pod avec SA `default` | ✅ Oui | ✅ Oui (droits limités) | Faible mais réel |
| Pod avec SA dédié + droits excessifs | ✅ Oui | ✅ Oui (droits larges) | **Critique** |
| Pod avec `automountServiceAccountToken: false` | ❌ Non | ❌ Non | Minimal |

Un pod avec le SA `default` peut toujours appeler l'API server — il peut explorer la surface d'attaque même sans droits. Un pod avec `automountServiceAccountToken: false` n'a aucun token — même s'il est compromis, l'attaquant ne peut pas s'authentifier auprès de l'API server.

Quitter le pod de test :

```bash
exit
```

---

### Lister tous les ServiceAccounts du cluster

```bash
kubectl get serviceaccounts --all-namespaces
```

> Chaque namespace a au minimum un SA `default` créé automatiquement.

### Lister les ClusterRoles applicatifs (hors système)

```bash
kubectl get clusterroles | grep -v "^system:"
```

> Les rôles préfixés `system:` sont gérés par Kubernetes — ne pas les modifier. Les autres sont applicatifs — ce sont eux à auditer.

### Lister les ClusterRoleBindings non-système

```bash
kubectl get clusterrolebindings | grep -v "^system:"
```

> Un ClusterRoleBinding lie un sujet (ServiceAccount, User ou Group) à un ClusterRole sur l'ensemble du cluster.

### Filtrer les bindings dangereux vers cluster-admin

```bash
kubectl get clusterrolebindings -o wide | grep "cluster-admin"
```

> Tout sujet lié à `cluster-admin` peut faire **n'importe quoi** sur le cluster.

### Vérifier les Roles namespaced dans kube-system

```bash
kubectl get roles,rolebindings -n kube-system | grep -v "^system:"
```

### Auditer les droits précis d'un ServiceAccount

```bash
kubectl auth can-i --list --as=system:serviceaccount:default:default
```

```bash
kubectl auth can-i get secrets --as=system:serviceaccount:default:default -n default
```

> Attendu : `no`

### Identifier les ServiceAccounts liés à cluster-admin

```bash
kubectl get clusterrolebindings -o json | python3 -c "
import json, sys
data = json.load(sys.stdin)

print('=== CRBs accordant cluster-admin ===')
found = False
for item in data['items']:
    if item['roleRef']['name'] == 'cluster-admin':
        print(f'Binding : {item[\"metadata\"][\"name\"]}')
        for s in item.get('subjects', []):
            kind = s.get('kind', '?')
            ns   = s.get('namespace', '-')
            name = s.get('name', '?')
            print(f'  → {kind}: {ns}/{name}')
        found = True
if not found:
    print('  Aucun (bonne nouvelle)')

print()
print('=== Tous les ServiceAccounts dans des CRBs ===')
for item in data['items']:
    for s in item.get('subjects', []):
        if s.get('kind') == 'ServiceAccount':
            print(f'  SA {s.get(\"namespace\",\"-\")}/{s.get(\"name\")}  →  {item[\"roleRef\"][\"name\"]}')
"
```

<details open>
<summary><strong>Point de contrôle — Quel est le risque d'un ServiceAccount avec cluster-admin ?</strong></summary>

Choisir la bonne réponse :

- A) Aucun risque — cluster-admin ne peut modifier que les ressources de son namespace
- B) Risque modéré — cluster-admin peut lire tous les secrets mais pas les modifier
- C) Risque critique — un pod avec ce ServiceAccount peut tout faire sur le cluster

<details>
<summary>Réponse</summary>

**C — risque critique.**

Un pod avec un ServiceAccount `cluster-admin` peut lire tous les secrets, créer des pods privilégiés qui s'échappent vers le nœud hôte, et modifier les règles RBAC pour créer une backdoor persistante.

</details>
</details>

---

## Étape 5 — Désactiver l'authentification anonyme

**Objectif :** modifier le manifest statique du kube-apiserver pour supprimer tout accès non authentifié — y compris les endpoints de discovery.

### 1 — Vérifier les droits anonymes actuels

```bash
kubectl auth can-i --list --as=system:anonymous
```

> Si la liste n'est pas vide, l'accès anonyme est trop permissif.

### 2 — Tester l'accès anonyme en interne

```bash
curl -k https://127.0.0.1:6443/api/v1/namespaces 2>/dev/null | python3 -m json.tool | head -15
```

> Attendu : `{"kind":"Status","code":401,...}` — sans credentials, l'API server refuse l'accès.

```bash
curl -k https://127.0.0.1:6443/version 2>/dev/null | python3 -m json.tool
```

> `/version` peut être accessible même avec `anonymous-auth=false` — il révèle la version du cluster.

### 3 — Lire l'état actuel du flag dans le manifest

```bash
sudo grep -n "anonymous-auth" /etc/kubernetes/manifests/kube-apiserver.yaml
```

> - `--anonymous-auth=true` → dangereux, à corriger
> - `--anonymous-auth=false` → correct
> - (rien) → la valeur par défaut dépend de la version de kubeadm

```bash
sudo grep -A 30 "^\s*- command:" /etc/kubernetes/manifests/kube-apiserver.yaml | head -20
```

### 4 — Ajouter le flag dans le manifest

Le manifest `/etc/kubernetes/manifests/kube-apiserver.yaml` est un Pod statique. **Kubelet surveille ce fichier — toute modification redémarre le kube-apiserver automatiquement.**

```bash
sudo nano /etc/kubernetes/manifests/kube-apiserver.yaml
```

Localise la section `command:` :

```yaml
spec:
  containers:
  - command:
    - kube-apiserver
    - --advertise-address=10.0.1.10
    - --authorization-mode=Node,RBAC
    - --client-ca-file=/etc/kubernetes/pki/ca.crt
```

Ajoute **une seule ligne** avec la même indentation (4 espaces + tiret + espace) :

```yaml
    - --anonymous-auth=false
```

Résultat :

```yaml
    - --authorization-mode=Node,RBAC
    - --anonymous-auth=false
    - --client-ca-file=/etc/kubernetes/pki/ca.crt
```

Sauvegarde : `Ctrl+O` → `Entrée` → `Ctrl+X`.

### 5 — Attendre le redémarrage du kube-apiserver

```bash
sudo watch -n 2 "kubectl get pod kube-apiserver-$(hostname) -n kube-system"
```

> Attendre que `STATUS` passe de `Terminating` → `Running`. Durée : 15 à 30 secondes.

### 6 — Vérifier de nouveau

Confirme que le flag est bien présent dans le manifest :

```bash
sudo grep "anonymous-auth" /etc/kubernetes/manifests/kube-apiserver.yaml
```

Teste l'accès anonyme — doit retourner 401 :

```bash
curl -k https://127.0.0.1:6443/api/v1/namespaces 2>/dev/null | python3 -m json.tool | head -10
```

Vérifie les droits anonymes via kubectl :

```bash
kubectl auth can-i --list --as=system:anonymous
```

<details open>
<summary><strong>Point de contrôle — Pourquoi désactiver l'authentification anonyme ?</strong></summary>

Choisir la bonne réponse :

- A) Ce n'est pas nécessaire — les droits anonymes sont vides par défaut
- B) Pour éviter tout accès non authentifié à l'API server, même pour les endpoints de discovery
- C) Pour améliorer les performances de l'API server

<details>
<summary>Réponse</summary>

**B — pour éviter tout accès non authentifié.**

Même avec des droits vides, l'accès anonyme expose `/version` qui révèle la version exacte du cluster — utile pour un attaquant qui cherche des CVE à exploiter. En production, `--anonymous-auth=false` est la référence CIS Benchmark.

</details>
</details>

---

## Nettoyage

```bash
kubectl delete deployment api-test 2>/dev/null || true
rm -f /tmp/client.crt /tmp/client.key
```

---

## Ce qui vient de se passer

Tu as cartographié la surface d'attaque de l'API server depuis l'intérieur du cluster, utilisé les certificats X.509 pour t'authentifier avec curl, simulé un pod compromis qui tente d'accéder aux secrets via son token JWT, audité les permissions RBAC en inspectant d'abord les ressources brutes, et désactivé l'authentification anonyme.

---

## Points clés

- Un **endpoint** Kubernetes est l'IP:port réel derrière un Service — `kubectl get endpoints kubernetes` révèle l'adresse interne du kube-apiserver
- `--cert` = certificat (`.crt`), `--key` = clé privée (`.key`) — ne jamais les inverser
- `CN` = nom utilisateur K8s, `O` = groupe RBAC (`system:masters` → `cluster-admin`)
- Tout pod reçoit automatiquement un token JWT — un pod sans `automountServiceAccountToken: false` peut toujours tenter d'appeler l'API server
- Inspecter avec `kubectl get` + `grep` avant d'auditer avec `auth can-i`
- Modifier `/etc/kubernetes/manifests/kube-apiserver.yaml` redémarre le kube-apiserver automatiquement via kubelet
