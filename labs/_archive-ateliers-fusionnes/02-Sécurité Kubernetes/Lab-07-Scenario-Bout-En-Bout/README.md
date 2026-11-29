# Lab 07 — Scénario de sécurité Kubernetes de bout en bout

## Objectif

Ce lab synthétise l'ensemble des concepts des labs précédents dans un scénario réaliste : déployer une application multi-tiers sécurisée, puis simuler une attaque pour valider que les défenses tiennent. L'idée n'est pas de copier-coller des configurations complètes — tu dois compléter les parties manquantes en appliquant ce que tu as appris dans chaque lab.

L'application comporte trois composants : un **frontend** exposé à l'utilisateur, un **backend API** qui traite les données, et une **base de données**. Un attaquant compromet le frontend via une faille applicative et tente de pivoter vers la base de données, d'exfiltrer des secrets Kubernetes, de persister sur le filesystem, et d'escalader vers le nœud hôte.

Chaque couche de défense — RBAC, PSA, NetworkPolicy, securityContext — doit bloquer indépendamment une tentative.

Tu vas :
- Créer le namespace avec le profil PSA approprié (à choisir)
- Créer les ServiceAccounts avec la configuration de moindre privilège (à compléter)
- Déployer chaque composant avec un securityContext durci (champs à remplir)
- Appliquer les NetworkPolicies Zero Trust (règles à compléter)
- Simuler l'attaque étape par étape et analyser chaque blocage
- Identifier un gap de sécurité volontairement laissé et le corriger

La règle : **la sécurité en profondeur signifie que compromettre un composant ne compromet pas l'ensemble du système.**

---

## Étape 1 — Créer le namespace avec le bon profil PSA

**Objectif :** initialiser le namespace de production avec le profil PSA `restricted` — tout pod non conforme sera rejeté dès sa création.

Le namespace doit utiliser le profil PSA le plus strict possible. D'après ce que tu as appris dans le Lab 03, quel profil enforcer ?

```bash
kubectl apply -f - << 'YAML'
apiVersion: v1
kind: Namespace
metadata:
  name: secure-app
  labels:
    pod-security.kubernetes.io/enforce: ________    # à compléter : baseline ou restricted ?
    pod-security.kubernetes.io/enforce-version: latest
    pod-security.kubernetes.io/warn: ________       # même valeur
    pod-security.kubernetes.io/warn-version: latest
YAML
```

Vérifier que le namespace est créé avec les bons labels :

```bash
kubectl get namespace secure-app --show-labels
```

---

## Étape 2 — Créer les ServiceAccounts avec le moindre privilège

**Objectif :** créer des ServiceAccounts dédiés par composant avec les droits minimaux et le montage automatique désactivé.

Trois composants = trois ServiceAccounts distincts. Compléter le champ manquant qui empêche le montage automatique du token (Lab 02) :

```bash
kubectl apply -f - << 'YAML'
apiVersion: v1
kind: ServiceAccount
metadata:
  name: frontend-sa
  namespace: secure-app
________: ________    # champ pour désactiver le montage automatique du token
---
apiVersion: v1
kind: ServiceAccount
metadata:
  name: backend-sa
  namespace: secure-app
________: ________
---
apiVersion: v1
kind: ServiceAccount
metadata:
  name: db-sa
  namespace: secure-app
________: ________
YAML
```

Vérifier que les ServiceAccounts sont créés :

```bash
kubectl get serviceaccounts -n secure-app
```

---

## Étape 3 — Déployer les composants avec securityContext durci

**Objectif :** déployer frontend et backend avec un securityContext complet — non-root, read-only filesystem, capabilities droppées, seccomp.

Chaque Deployment doit avoir un securityContext complet. Le squelette ci-dessous contient les champs à remplir en `________`. Réfère-toi au Lab 03 pour les valeurs correctes.

> **Scénario** : Le frontend est un serveur nginx qui sert des fichiers statiques. Il n'a pas besoin de privilèges système, ne doit pas pouvoir écrire hors de `/tmp`, `/var/cache/nginx` et `/var/run`, et ne doit pas tourner en root. Le backend et la base de données ont des contraintes similaires avec l'UID 1000 et 999 respectivement.

```bash
kubectl apply -f - << 'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: frontend
  namespace: secure-app
spec:
  replicas: 1
  selector:
    matchLabels:
      app: frontend
      tier: web
  template:
    metadata:
      labels:
        app: frontend
        tier: web
    spec:
      serviceAccountName: frontend-sa
      automountServiceAccountToken: ________   # true ou false ?
      securityContext:
        runAsNonRoot: ________
        runAsUser: 1000
        seccompProfile:
          type: ________   # quel profil seccomp pour un workload standard ?
      containers:
      - name: frontend
        image: nginx:1.25-alpine
        ports:
        - containerPort: 8080
        securityContext:
          allowPrivilegeEscalation: ________
          readOnlyRootFilesystem: ________
          capabilities:
            drop: ________   # que dropper pour supprimer toutes les capabilities ?
        volumeMounts:
        - name: tmp
          mountPath: /tmp
        - name: cache
          mountPath: /var/cache/nginx
        - name: run
          mountPath: /var/run
      volumes:
      - name: tmp
        emptyDir: {}
      - name: cache
        emptyDir: {}
      - name: run
        emptyDir: {}
YAML
```

Déployer le backend et la base de données de la même façon (adapter le `runAsUser` et les `volumeMounts`) :

```bash
kubectl apply -f - << 'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: backend
  namespace: secure-app
spec:
  replicas: 1
  selector:
    matchLabels:
      app: backend
      tier: api
  template:
    metadata:
      labels:
        app: backend
        tier: api
    spec:
      serviceAccountName: backend-sa
      automountServiceAccountToken: false
      securityContext:
        runAsNonRoot: true
        runAsUser: ________   # quel UID pour le backend ?
        seccompProfile:
          type: RuntimeDefault
      containers:
      - name: backend
        image: alpine:3.18
        command: ["sh", "-c", "while true; do echo 'backend ok'; sleep 30; done"]
        securityContext:
          allowPrivilegeEscalation: false
          readOnlyRootFilesystem: true
          capabilities:
            drop: ["ALL"]
        volumeMounts:
        - name: tmp
          mountPath: /tmp
      volumes:
      - name: tmp
        emptyDir: {}
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: database
  namespace: secure-app
spec:
  replicas: 1
  selector:
    matchLabels:
      app: database
      tier: data
  template:
    metadata:
      labels:
        app: database
        tier: data
    spec:
      serviceAccountName: db-sa
      automountServiceAccountToken: false
      securityContext:
        runAsNonRoot: true
        runAsUser: ________   # quel UID pour la base de données (convention postgres/mysql) ?
        seccompProfile:
          type: RuntimeDefault
      containers:
      - name: database
        image: alpine:3.18
        command: ["sh", "-c", "while true; do echo 'db ok'; sleep 30; done"]
        securityContext:
          allowPrivilegeEscalation: false
          readOnlyRootFilesystem: true
          capabilities:
            drop: ["ALL"]
        volumeMounts:
        - name: tmp
          mountPath: /tmp
      volumes:
      - name: tmp
        emptyDir: {}
YAML

kubectl wait --for=condition=Available \
  deployment/frontend deployment/backend deployment/database \
  -n secure-app --timeout=90s
echo "Application déployée"
```

---

## Étape 4 — Appliquer les NetworkPolicies Zero Trust

**Objectif :** isoler les composants réseau par NetworkPolicies — default-deny, puis autoriser uniquement les flux légitimes.

La stratégie : refuser tout par défaut, puis autoriser uniquement les flux légitimes. Compléter les règles manquantes en t'appuyant sur le Lab 04.

```bash
kubectl apply -f - << 'YAML'
# 1. Default-deny total — s'applique à tous les pods du namespace
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: default-deny-all
  namespace: secure-app
spec:
  podSelector: {}     # {} = tous les pods
  policyTypes:
  - ________          # à compléter : quels types de trafic bloquer ?
  - ________
---
# 2. Autoriser la résolution DNS pour tous les pods (nécessaire pour kubernetes.default.svc)
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-dns-egress
  namespace: secure-app
spec:
  podSelector: {}
  policyTypes:
  - Egress
  egress:
  - ports:
    - protocol: UDP
      port: ________   # quel port pour DNS ?
---
# 3. frontend peut envoyer du trafic vers backend (port 8080)
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: frontend-to-backend
  namespace: secure-app
spec:
  podSelector:
    matchLabels:
      app: ________    # quelle app reçoit ce trafic ?
  policyTypes:
  - Ingress
  ingress:
  - from:
    - podSelector:
        matchLabels:
          app: ________  # quelle app envoie ce trafic ?
    ports:
    - protocol: TCP
      port: 8080
---
# 4. backend peut envoyer du trafic vers database (port 5432)
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: backend-to-database
  namespace: secure-app
spec:
  podSelector:
    matchLabels:
      app: database
  policyTypes:
  - Ingress
  ingress:
  - from:
    - podSelector:
        matchLabels:
          app: ________   # quelle app peut joindre la database ?
    ports:
    - protocol: TCP
      port: ________      # quel port standard pour PostgreSQL/MySQL ?
YAML

kubectl get networkpolicies -n secure-app
```

---

## Étape 5 — Simuler la compromission du frontend

**Objectif :** jouer le rôle d'un attaquant ayant compromis le frontend et vérifier que toutes les couches de défense tiennent.

### Contexte de l'attaque

L'attaquant a exploité une faille XSS dans le frontend qui lui donne l'exécution de commandes dans le conteneur nginx. Il se trouve maintenant dans le pod `frontend` et va tenter quatre mouvements offensifs classiques. Pour chacun, on observe ce qui se passe et on identifie quelle couche de défense a bloqué l'action.

Récupérer le nom du pod frontend (l'attaquant s'y trouve) :

```bash
FRONTEND_POD=$(kubectl get pod -n secure-app -l app=frontend \
  -o jsonpath='{.items[0].metadata.name}')
echo "Attaquant dans pod : $FRONTEND_POD"
```

Récupérer l'IP de la database :

```bash
DB_IP=$(kubectl get pod -n secure-app -l app=database \
  -o jsonpath='{.items[0].status.podIP}')
echo "Cible database IP : $DB_IP"
```

Récupérer l'IP du backend :

```bash
BACKEND_IP=$(kubectl get pod -n secure-app -l app=backend \
  -o jsonpath='{.items[0].status.podIP}')
echo "Cible backend  IP : $BACKEND_IP"
```

### Mouvement 1 — Pivot réseau direct vers la base de données

L'attaquant tente de joindre directement la base de données depuis le frontend, en sautant le backend. C'est le mouvement latéral classique — si le réseau est plat, rien ne l'empêche.

```bash
echo "=== Mouvement 1 : pivot frontend → database ==="
kubectl exec -n secure-app $FRONTEND_POD -- \
  wget -qO- http://${DB_IP}:5432 --timeout=3 2>&1
```

```bash
echo "Défense active : NetworkPolicy — seul backend peut joindre database"
```

> Attendu : timeout — `backend-to-database` n'autorise que les pods `app=backend`, pas `app=frontend`.

### Mouvement 2 — Accès à l'API server via le token ServiceAccount

L'attaquant cherche le token JWT monté automatiquement dans le pod pour pivoter vers l'API server Kubernetes et obtenir des droits sur le cluster.

```bash
echo "=== Mouvement 2 : recherche du token ServiceAccount ==="
kubectl exec -n secure-app $FRONTEND_POD -- \
  ls /var/run/secrets/ 2>&1
```

```bash
echo "Défense active : automountServiceAccountToken: false — aucun token présent"
```

> Attendu : `No such file or directory` — sans token, impossible de s'authentifier auprès du kube-apiserver.

### Mouvement 3 — Écriture d'un backdoor persistant sur le filesystem

L'attaquant tente de déposer un script malveillant dans le filesystem du conteneur pour assurer sa persistance après un redémarrage éventuel.

Tenter d'écrire un backdoor sur le filesystem racine :

```bash
kubectl exec -n secure-app $FRONTEND_POD -- \
  sh -c "echo backdoor > /backdoor.sh" 2>&1
```

```bash
echo "Défense active : readOnlyRootFilesystem: true — filesystem principal en lecture seule"
```

> Attendu : `Read-only file system` — seuls les volumes `emptyDir` montés sont accessibles en écriture.

Vérifier que `/tmp` est accessible mais éphémère :

```bash
kubectl exec -n secure-app $FRONTEND_POD -- \
  sh -c "echo test > /tmp/test.sh && cat /tmp/test.sh"
```

```bash
echo "Note : /tmp accessible en écriture mais perdu au redémarrage (emptyDir)"
```

### Mouvement 4 — Escalade de privilèges système

L'attaquant vérifie son contexte d'exécution et tente des opérations nécessitant des capabilities Linux (bind sur un port privilégié, chargement de module kernel, etc.).

Vérifier le contexte d'exécution :

```bash
kubectl exec -n secure-app $FRONTEND_POD -- \
  sh -c "id && whoami && cat /proc/1/status | grep -E '^Cap'"
```

> Attendu : `uid=1000`, `CapEff=0000000000000400` — seulement `NET_BIND_SERVICE`, aucune capacité dangereuse.

Tenter de binder un port privilégié :

```bash
kubectl exec -n secure-app $FRONTEND_POD -- \
  sh -c "nc -l -p 80 2>&1 || echo 'Port 80 refusé — capabilities insuffisantes'"
```

```bash
echo "Défense active : capabilities.drop ALL + runAsNonRoot — aucune opération privilégiée"
```

<details open>
<summary><strong>Point de contrôle — Quelle couche a bloqué chaque mouvement ?</strong></summary>

Choisir la bonne réponse :

- A) La NetworkPolicy a tout bloqué — les autres couches sont redondantes
- B) Chaque mouvement a été bloqué par une couche différente et indépendante
- C) RBAC a bloqué les mouvements 1 et 2, securityContext a bloqué 3 et 4

<details>
<summary>Réponse</summary>

**B — chaque mouvement bloqué par une couche distincte.**

| Mouvement | Tentative | Défense |
|-----------|-----------|---------|
| 1 | Pivot vers database | NetworkPolicy — frontend non autorisé vers database |
| 2 | Accès API server | `automountServiceAccountToken: false` — pas de token |
| 3 | Backdoor filesystem | `readOnlyRootFilesystem: true` — écriture refusée |
| 4 | Escalade privileges | `capabilities.drop: ALL` + `runAsUser: 1000` |

C'est la défense en profondeur : chaque couche est indépendante. Si une couche est contournée (CVE dans NetworkPolicy, bug dans le runtime), les autres continuent de protéger.

</details>
</details>

---

## Étape 6 — Identifier et corriger un gap de sécurité

**Objectif :** trouver et corriger un gap de sécurité réseau laissé volontairement dans la configuration du frontend.

L'application actuelle a un gap intentionnel : le frontend peut joindre le backend directement via son IP de pod, mais le backend ne peut pas initier de connexion vers le frontend. Cependant, le frontend peut aussi joindre **n'importe quelle IP externe** car aucune politique egress ne restreint son trafic sortant (hors DNS).

Corriger ce gap en ajoutant une règle egress sur le frontend qui n'autorise que le trafic vers le backend :

```bash
kubectl apply -f - << 'YAML'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: frontend-egress
  namespace: secure-app
spec:
  podSelector:
    matchLabels:
      app: ________    # quel pod est limité en egress ?
  policyTypes:
  - ________
  egress:
  - to:
    - podSelector:
        matchLabels:
          app: ________  # vers quel pod le frontend peut-il envoyer du trafic ?
    ports:
    - protocol: TCP
      port: ________
  - ports:              # autoriser DNS (toujours nécessaire)
    - protocol: UDP
      port: 53
YAML
```

Vérifier que le gap est fermé :

Vérifier que l'egress externe est bloqué :

```bash
kubectl exec -n secure-app $FRONTEND_POD -- \
  wget -qO- http://8.8.8.8 --timeout=3 2>&1 || echo "Egress externe bloqué"
```

Vérifier que le frontend peut toujours joindre le backend :

```bash
kubectl exec -n secure-app $FRONTEND_POD -- \
  wget -qO- http://${BACKEND_IP}:8080 --timeout=3 2>&1 | head -3
```

---

## Étape 7 — Valider la chaîne d'enforcement complète

**Objectif :** valider de bout en bout que RBAC, NetworkPolicies, securityContext et tokens protègent correctement le namespace.

```bash
echo "=== Droits RBAC des ServiceAccounts ==="
kubectl auth can-i --list \
  --as=system:serviceaccount:secure-app:frontend-sa \
  -n secure-app | grep -v "^no "

echo "=== NetworkPolicies actives ==="
kubectl get networkpolicies -n secure-app -o wide

echo "=== Vérification securityContext de chaque pod ==="
kubectl get pods -n secure-app -o json | python3 -c "
import json, sys
data = json.load(sys.stdin)
for pod in data['items']:
    name = pod['metadata']['name']
    pod_sc = pod['spec'].get('securityContext', {})
    for c in pod['spec']['containers']:
        c_sc = c.get('securityContext', {})
        non_root = c_sc.get('runAsNonRoot', pod_sc.get('runAsNonRoot', 'non défini'))
        ro_fs    = c_sc.get('readOnlyRootFilesystem', 'non défini')
        no_priv  = c_sc.get('allowPrivilegeEscalation', 'non défini')
        print(f'{name}/{c[\"name\"]}: nonRoot={non_root} readOnly={ro_fs} noPrivEsc={no_priv}')
"

echo "=== Vérification absence de tokens montés ==="
kubectl get pods -n secure-app -o json | python3 -c "
import json, sys
data = json.load(sys.stdin)
for pod in data['items']:
    auto = pod['spec'].get('automountServiceAccountToken', 'non défini (défaut: true)')
    print(f'{pod[\"metadata\"][\"name\"]}: automountServiceAccountToken={auto}')
"
```

---

## Chaîne d'enforcement complète

```
Identité    → ServiceAccount dédié par composant, automountServiceAccountToken: false
Permissions → RBAC : aucun droit API server pour les workloads applicatifs
Runtime     → securityContext : runAsUser, readOnlyRootFilesystem, capabilities.drop ALL, seccomp
Réseau      → NetworkPolicies : default-deny + flux explicites par direction (ingress ET egress)
Politique   → PSA restricted : bloque tout pod non conforme avant scheduling
```

---

## Nettoyage

```bash
kubectl delete namespace secure-app
```

---

## Ce qui vient de se passer

Tu as construit de zéro une application multi-tiers sécurisée en appliquant chaque concept des labs précédents, complété les configurations manquantes au lieu de copier-coller, simulé une attaque réelle en quatre mouvements distincts et observé quelle couche de défense a bloqué chacun, puis identifié et fermé un gap de sécurité réseau. La défense en profondeur s'est vérifiée concrètement : aucun des quatre mouvements de l'attaquant n'a pu progresser.

---

## Points clés

- La défense en profondeur = couches indépendantes — si l'une est contournée, les autres tiennent
- Chaque composant doit avoir son propre ServiceAccount — jamais partager le SA `default`
- `automountServiceAccountToken: false` est la première ligne de défense contre la compromission de l'API server
- NetworkPolicies sans règle egress = exfiltration possible — restreindre les deux directions
- `readOnlyRootFilesystem: true` empêche la persistance mais n'empêche pas l'exfiltration réseau
- PSA restricted valide la configuration avant scheduling — gate préventif au niveau de l'API server
- Tester chaque couche explicitement — la sécurité ne se présume pas, elle se vérifie
