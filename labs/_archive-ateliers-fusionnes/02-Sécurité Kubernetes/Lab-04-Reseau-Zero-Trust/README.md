# Lab 04 — Réseau Kubernetes et Zero Trust

## Objectif

Par défaut, le réseau Kubernetes est entièrement plat : tout pod peut communiquer avec tout autre pod, dans n'importe quel namespace, sur n'importe quel port. Un seul pod compromis peut scanner l'ensemble du cluster, accéder aux bases de données, appeler les APIs internes, et exfiltrer des données.

Le modèle Zero Trust appliqué au réseau Kubernetes signifie : refuser tout par défaut, autoriser explicitement uniquement ce qui est nécessaire. Les NetworkPolicies sont l'outil natif pour implémenter ce modèle.

Tu vas :
- Démontrer que la communication inter-pods est totalement ouverte par défaut
- Appliquer une politique de refus par défaut (default-deny) sur un namespace
- Créer des NetworkPolicies précises pour autoriser uniquement les flux légitimes
- Comprendre comment les labels définissent les relations de confiance
- Valider chaque règle par des tests de connectivité concrets

La règle : **tout trafic non explicitement autorisé doit être refusé. Les namespaces ne sont pas des frontières réseau sans NetworkPolicies.**

---

## Prérequis — Installer Calico (CNI requis pour les NetworkPolicies)

Les NetworkPolicies nécessitent un CNI compatible. Installe Calico si ce n'est pas déjà fait :

```bash
kubectl apply -f https://raw.githubusercontent.com/projectcalico/calico/v3.27.2/manifests/calico.yaml
```

Attends que tous les pods Calico soient en `Running` avant de continuer :

```bash
kubectl wait --for=condition=Ready pod -l k8s-app=calico-node -n kube-system --timeout=120s
kubectl get pods -n kube-system | grep calico
```

> Si Flannel est déjà installé comme CNI, ce lab fonctionne aussi avec Flannel — les NetworkPolicies sont supportées. Dans ce cas, passe directement à l'Étape 1.

---

## Étape 1 — Démontrer le réseau ouvert par défaut

**Objectif :** confirmer que sans NetworkPolicy, tout pod peut communiquer avec tout autre pod — même dans des namespaces différents.

```bash
kubectl create namespace network-lab
kubectl create namespace network-lab-b
```

Déployer les pods de test dans `network-lab` :

```bash
kubectl run frontend --image=nginx:alpine -n network-lab --expose --port=80
kubectl run backend --image=nginx:alpine -n network-lab --expose --port=80
```

Déployer un pod dans le second namespace :

```bash
kubectl run isolated --image=nginx:alpine -n network-lab-b --expose --port=80
```

```bash
kubectl wait --for=condition=Ready pod/frontend pod/backend -n network-lab --timeout=60s
kubectl wait --for=condition=Ready pod/isolated -n network-lab-b --timeout=60s
```

Récupérer l'IP du backend :

```bash
BACKEND_IP=$(kubectl get pod backend -n network-lab -o jsonpath='{.status.podIP}')
echo "Backend IP: $BACKEND_IP"
```

Récupérer l'IP du pod isolé :

```bash
ISOLATED_IP=$(kubectl get pod isolated -n network-lab-b -o jsonpath='{.status.podIP}')
echo "Isolated IP: $ISOLATED_IP"
```

Depuis frontend, joindre le backend (même namespace) :

```bash
kubectl exec -n network-lab frontend -- wget -qO- http://$BACKEND_IP --timeout=3 | head -3
```

> Attendu : réponse HTML de nginx — la communication est libre dans le même namespace.

Depuis frontend, joindre isolated (namespace différent) :

```bash
kubectl exec -n network-lab frontend -- wget -qO- http://$ISOLATED_IP --timeout=3 | head -3
```

> Attendu : réponse HTML aussi — **sans NetworkPolicy, les namespaces ne sont pas des frontières réseau.**

<details open>
<summary><strong>Point de contrôle — Un pod peut-il joindre un pod dans un autre namespace par défaut ?</strong></summary>

Choisir la bonne réponse :

- A) Non — les namespaces sont des frontières réseau par défaut
- B) Oui — sans NetworkPolicy, tout pod peut joindre tout pod sur le cluster
- C) Oui, mais uniquement en lecture seule

<details>
<summary>Réponse</summary>

**B — tout pod peut joindre tout pod.**

Les namespaces Kubernetes sont des frontières logiques (RBAC, quotas), pas des frontières réseau. Sans NetworkPolicy, le réseau est entièrement plat. Un attaquant qui compromet n'importe quel pod peut atteindre n'importe quel service du cluster, quelle que soit son namespace.

</details>
</details>

---

## Étape 2 — Appliquer une politique de refus par défaut

**Objectif :** bloquer tout le trafic entrant et sortant par défaut avec un `podSelector: {}` — poser la base du modèle Zero Trust réseau.

```bash
kubectl apply -f - << 'YAML'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: default-deny-all
  namespace: network-lab
spec:
  podSelector: {}
  policyTypes:
  - Ingress
  - Egress
YAML
```

Tester — la communication doit maintenant être bloquée :

```bash
kubectl exec -n network-lab frontend -- wget -qO- http://$BACKEND_IP --timeout=3 2>&1 || echo "BLOQUÉ — default-deny fonctionne"
```

> Attendu : timeout ou `BLOQUÉ` — `podSelector: {}` applique la règle à **tous** les pods du namespace.

<details open>
<summary><strong>Point de contrôle — `podSelector: {}` s'applique à quels pods ?</strong></summary>

Choisir la bonne réponse :

- A) Uniquement aux pods sans labels
- B) À tous les pods du namespace — le sélecteur vide correspond à tous
- C) Uniquement aux pods créés après l'application de la politique

<details>
<summary>Réponse</summary>

**B — tous les pods du namespace.**

Un `podSelector` vide `{}` sélectionne tous les pods du namespace. C'est le pattern standard pour une politique default-deny : appliquer à tous les pods, refuser tout trafic, puis ajouter des politiques plus permissives pour les flux légitimes.

</details>
</details>

---

## Étape 3 — Autoriser explicitement les flux légitimes

**Objectif :** rouvrir uniquement les flux nécessaires (frontend→backend, DNS) avec des NetworkPolicies précises, et vérifier que tout le reste reste bloqué.

Ajouter des labels pour identifier les pods :

```bash
kubectl label pod frontend app=frontend -n network-lab
kubectl label pod backend app=backend -n network-lab
```

> Les NetworkPolicies utilisent les labels pour sélectionner les pods — sans label, la politique ne peut pas cibler précisément.

Autoriser frontend → backend sur le port 80 :

```bash
kubectl apply -f - << 'YAML'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-frontend-to-backend
  namespace: network-lab
spec:
  podSelector:
    matchLabels:
      app: backend
  policyTypes:
  - Ingress
  ingress:
  - from:
    - podSelector:
        matchLabels:
          app: frontend
    ports:
    - protocol: TCP
      port: 80
YAML
```

> Cette politique autorise le trafic entrant (`Ingress`) vers les pods `app=backend`, mais uniquement depuis les pods `app=frontend`. Tout autre source reste bloquée par le default-deny.

Ajouter la politique EGRESS pour le frontend — lui permettre d'initier des connexions vers backend :

```bash
kubectl apply -f - << 'YAML'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-frontend-egress
  namespace: network-lab
spec:
  podSelector:
    matchLabels:
      app: frontend
  policyTypes:
  - Egress
  egress:
  - to:
    - podSelector:
        matchLabels:
          app: backend
    ports:
    - protocol: TCP
      port: 80
YAML
```

> Sans cette règle, le frontend est bloqué en sortie par le default-deny même si le backend accepte le trafic en entrée. Les deux politiques (Ingress sur backend + Egress sur frontend) sont nécessaires pour que la connexion fonctionne.

Autoriser la résolution DNS pour tous les pods (nécessaire pour utiliser les noms de service) :

```bash
kubectl apply -f - << 'YAML'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-dns
  namespace: network-lab
spec:
  podSelector: {}
  policyTypes:
  - Egress
  egress:
  - ports:
    - protocol: UDP
      port: 53
    - protocol: TCP
      port: 53
YAML
```

> Sans cette règle, `wget http://backend` échoue car le pod ne peut pas résoudre le nom DNS `backend`. Le port 53 est le port standard DNS — toujours autoriser en egress dans un namespace default-deny.

Tester que frontend peut joindre backend :

```bash
kubectl exec -n network-lab frontend -- wget -qO- http://backend --timeout=3 | head -2
```

> Attendu : réponse HTML nginx — la politique autorise explicitement ce flux.

Tester qu'isolated reste bloqué depuis frontend :

```bash
kubectl exec -n network-lab frontend -- wget -qO- http://$ISOLATED_IP --timeout=3 2>&1 || echo "BLOQUÉ — isolation inter-namespace OK"
```

> Attendu : `BLOQUÉ` — aucune politique n'autorise le trafic de `network-lab` vers `network-lab-b`.

---

## Étape 4 — Politique inter-namespace contrôlée

**Objectif :** contrôler le trafic entre namespaces via `namespaceSelector` pour autoriser uniquement les sources de confiance identifiées.

Autoriser uniquement les pods de `network-lab-b` → backend via namespace selector :

```bash
kubectl apply -f - << 'YAML'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-from-namespace-b
  namespace: network-lab
spec:
  podSelector:
    matchLabels:
      app: backend
  policyTypes:
  - Ingress
  ingress:
  - from:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: network-lab-b
      podSelector:
        matchLabels:
          run: isolated
    ports:
    - protocol: TCP
      port: 80
YAML
```

> `namespaceSelector` + `podSelector` dans le même objet = AND logique : le trafic doit venir d'un pod `run=isolated` **et** dans le namespace `network-lab-b`. Les deux conditions doivent être vraies simultanément.

Tester que isolated peut maintenant joindre backend :

```bash
kubectl exec -n network-lab-b isolated -- wget -qO- http://$BACKEND_IP --timeout=3 | head -2
```

> Attendu : réponse HTML nginx — la politique inter-namespace autorise ce flux précis.

<details open>
<summary><strong>Point de contrôle — Comment combiner namespaceSelector et podSelector dans une règle ingress ?</strong></summary>

Choisir la bonne réponse :

- A) Ils s'appliquent indépendamment — OR logique : tout pod du namespace OU le pod sélectionné
- B) Ils s'appliquent ensemble — AND logique : le pod doit être dans le namespace ET correspondre au podSelector
- C) namespaceSelector prend toujours priorité sur podSelector

<details>
<summary>Réponse</summary>

**B — AND logique quand ils sont dans le même élément de la liste `from`.**

Quand `namespaceSelector` et `podSelector` sont dans le même objet `{}` de la liste `from`, c'est un AND : le trafic doit venir d'un pod qui correspond aux deux sélecteurs simultanément. Si on les sépare en deux éléments distincts dans la liste `from`, c'est un OR.

</details>
</details>

---

## Nettoyage

```bash
kubectl delete namespace network-lab network-lab-b
```

---

## Ce qui vient de se passer

Tu as démontré que le réseau Kubernetes est totalement ouvert par défaut, appliqué une politique default-deny, puis rétabli les flux légitimes avec des NetworkPolicies précises. Les labels sont devenus les identifiants de confiance — seuls les pods avec les bons labels peuvent communiquer.

---

## Points clés

- Le réseau Kubernetes est plat par défaut — namespaces ≠ frontières réseau
- `podSelector: {}` + policyTypes Ingress + Egress = default-deny complet
- Les NetworkPolicies sont additives — plusieurs politiques s'appliquent en OR
- namespaceSelector + podSelector dans le même `from` = AND logique
- Le DNS (port 53) doit être explicitement autorisé en egress
- Les labels définissent les relations de confiance réseau
