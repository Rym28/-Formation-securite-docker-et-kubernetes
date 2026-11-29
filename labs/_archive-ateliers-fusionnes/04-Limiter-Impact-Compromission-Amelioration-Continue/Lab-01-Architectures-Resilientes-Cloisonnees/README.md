# Lab 01 — Architectures résilientes et cloisonnées


## Objectif


La sécurité ne consiste pas seulement à empêcher les attaques — elle consiste aussi à les contenir quand elles réussissent. Une compromission est inévitable sur le long terme. La question est : combien de dégâts peut-elle causer ? Peut-elle se propager d'un pod à tous les autres ? D'un namespace à l'ensemble du cluster ?

L'architecture résiliente répond à cette question en appliquant le principe de cloisonnement à tous les niveaux : namespaces avec PSA, anti-affinité pour distribuer les workloads sur plusieurs nœuds, taints/tolerations pour isoler les charges sensibles, ResourceQuotas pour contenir les explosions de ressources, PodDisruptionBudgets pour maintenir la disponibilité.

Dans ce lab, tu vas concevoir et mettre en œuvre une architecture qui limite le rayon d'impact d'une compromission.

Tu vas :
- Créer des namespaces avec des profils PSA appropriés (baseline pour les apps standard, restricted pour les données sensibles)
- Configurer l'anti-affinité pour garantir qu'aucun nœud unique ne porte tous les réplicas critiques
- Utiliser les taints et tolerations pour réserver des nœuds aux workloads sensibles
- Mettre en place des ResourceQuotas par namespace pour prévenir les attaques par épuisement de ressources
- Configurer des PodDisruptionBudgets pour maintenir la disponibilité lors des opérations de maintenance
- Valider chaque isolation par des tests concrets : tentative de communication inter-namespaces, simulation de panne de nœud

La règle : **concevoir pour la compromission, pas seulement contre elle. Quand un pod est compromis, l'impact doit rester local.**


---

## Points clés

- Les namespaces avec PSA fournissent une isolation logique et appliquent des profils de sécurité
- L'anti-affinité distribue les workloads sur plusieurs nœuds physiques
- Les taints/tolerations réservent des nœuds à des workloads spécifiques
- Les ResourceQuotas empêchent qu'un namespace monopolise les ressources du cluster
- Les PodDisruptionBudgets maintiennent la disponibilité pendant la maintenance

---

## Étape 1 — Namespaces avec profils PSA appropriés

**Objectif :** organiser les workloads en namespaces cloisonnés avec des profils PSA adaptés à leur criticité.

On crée 2 espaces séparés dans Kubernetes, appelés **namespaces**.

Chaque namespace a des règles de sécurité différentes pour les pods :
*   **app-standard** → sécurité normale (baseline)
*   **app-sensitive** → sécurité renforcée (restricted)

Les **labels** permettent de classer les namespaces (production, données sensibles, etc.) et d’appliquer des politiques automatiquement.

> En gros : séparer les applications normales et les applications sensibles pour mieux sécuriser et organiser le cluster.

```bash
# Namespace pour les applications standard (baseline)
kubectl apply -f - << 'YAML'  # Apply a resource from inline YAML (stdin)
apiVersion: v1
kind: Namespace

# Namespace pour applications standard : sécurité baseline, adapté aux workloads classiques en production
metadata:
  name: app-standard
  labels:
    pod-security.kubernetes.io/enforce: baseline
    pod-security.kubernetes.io/enforce-version: latest
    environment: production

---

apiVersion: v1
kind: Namespace

# Namespace pour applications sensibles : sécurité stricte (restricted) + classification des données critiques
metadata:
  name: app-sensitive
  labels:
    pod-security.kubernetes.io/enforce: restricted
    pod-security.kubernetes.io/enforce-version: latest
    environment: production
    data-classification: sensitive
YAML  # End of inline YAML block

kubectl get namespaces app-standard app-sensitive --show-labels  # List both namespaces and display their labels
```

<details open>
<summary><strong>Point de contrôle — Quelle est la différence entre PSA baseline et restricted ?</strong></summary>

Choisir la bonne réponse :

- A) Il n'y a pas de différence pratique entre les deux profils
- B) Baseline interdit les configurations activement dangereuses (privileged, hostPID) ; Restricted ajoute runAsNonRoot, readOnlyRootFilesystem, et capabilities.drop ALL
- C) Restricted est uniquement pour les namespaces kube-system

<details>
<summary>Réponse</summary>

**B — baseline bloque le danger critique, restricted enforçe le durcissement complet.**

Le profil `baseline` est adapté aux applications standard — il bloque ce qui est vraiment dangereux (privileged, hostPID, hostNetwork) sans être trop contraignant. Le profil `restricted` est pour les workloads sensibles — il exige un securityContext complet et bloque root, ce qui peut nécessiter une adaptation des applications.

</details>
</details>

---

## Étape 2 — Anti-affinité pour distribuer les workloads critiques

**Objectif :** Déploiement d’une application critique:

### 1. Haute Disponibilité (HA)
- **Réplication :** Maintenir 3 pods actifs.
- **Distribution :** Répartir les pods sur différents nœuds (via `topologySpreadConstraints` ou `podAntiAffinity`).
- **Objectif :** Garantir la continuité de service en cas de défaillance d'un nœud.

### 2. Sécurité de Base
- **Privilèges :** Interdire l'escalade de privilèges (`allowPrivilegeEscalation: false`).
- **Profil Seccomp :** Utiliser le profil par défaut du runtime (`RuntimeDefault`).

### 3. Organisation
- **Namespace :** Déployer dans `app-standard`.
- **Isolation :** Séparer ce workload des données sensibles et des autres environnements critiques.

```bash
# Applique un taint sur le nœud control-plane pour empêcher le scheduling de nouveaux pods
# Les pods sans tolérance correspondante ne pourront pas être planifiés sur ce nœud
kubectl taint nodes <nom-du-control-plane> node-role.kubernetes.io/control-plane:NoSchedule
```

```bash
kubectl apply -f - << 'YAML'
apiVersion: apps/v1
kind: Deployment

# Déploiement d’une application critique dans le namespace standard avec 3 réplicas
metadata:
  name: critical-app
  namespace: app-standard

spec:
  replicas: 3

  # Sélection des pods basée sur le label app=critical-app
  selector:
    matchLabels:
      app: critical-app

  template:
    metadata:
      labels:
        app: critical-app

    spec:
      # Anti-affinité stricte pour répartir les pods sur différents nœuds
      affinity:
        podAntiAffinity:
          requiredDuringSchedulingIgnoredDuringExecution:
          - labelSelector:
              matchLabels:
                app: critical-app
            topologyKey: kubernetes.io/hostname

      # Contexte de sécurité global du pod (autorise root mais applique seccomp par défaut)
      securityContext:
        runAsNonRoot: false
        seccompProfile:
          type: RuntimeDefault

      containers:
      - name: app
        image: nginx:1.25-alpine
        imagePullPolicy: Always
        # Sécurité du conteneur : aucune capacité par défaut + privilèges limités
        securityContext:
          allowPrivilegeEscalation: false
          capabilities:
            add: ["NET_BIND_SERVICE"] # Permet d’écouter sur des ports <1024 (ex : port 80) sans donner tous les privilèges root
YAML

kubectl wait --for=condition=Available deployment/critical-app -n app-standard --timeout=60s

# Vérifier la distribution sur les nœuds
kubectl get pods -n app-standard -o wide -l app=critical-app
```

---

## Étape 3 — ResourceQuotas pour limiter le rayon d'impact

**Objectif :** plafonner la consommation de ressources par namespace pour qu'un incident ne puisse pas saturer le cluster entier.

* Empêcher une application défaillante ou mal configurée de consommer tout le CPU ou la mémoire
* Garantir une répartition équitable des ressources entre les équipes et les workloads
* Maintenir la stabilité et la disponibilité globale du cluster
* Limiter l’impact des pics de charge ou des attaques (ex : boucle infinie, fuite mémoire)
* Contrôler le nombre d’objets Kubernetes (pods, services, volumes, etc.) pour éviter la surcharge
* Forcer les bonnes pratiques en imposant des limites et des requests par défaut
* Faciliter la gestion des coûts en évitant la surconsommation des ressources

```bash
kubectl apply -f - << 'YAML'
apiVersion: v1
kind: ResourceQuota

# Définit des limites globales de ressources pour le namespace (CPU, mémoire, objets)
metadata:
  name: app-standard-quota
  namespace: app-standard

spec:
  hard:
    requests.cpu: "4"
    requests.memory: 4Gi
    limits.cpu: "8"
    limits.memory: 8Gi
    pods: "20"
    services: "10"
    secrets: "20"
    configmaps: "20"
    persistentvolumeclaims: "5"

---

apiVersion: v1
kind: LimitRange

# Définit des valeurs par défaut et minimales/maximales pour les conteneurs (évite les abus)
metadata:
  name: app-standard-limits
  namespace: app-standard

spec:
  limits:
  - default:
      cpu: "500m"
      memory: "256Mi"
    defaultRequest:
      cpu: "100m"
      memory: "64Mi"
    type: Container
YAML

kubectl describe resourcequota -n app-standard
kubectl describe limitrange -n app-standard
```

---

## Scénarios du testes

### 1. Pod sans ressources définies (hérite du LimitRange)

```bash
kubectl run test-default \
  --image=nginx:alpine \
  -n app-standard \
  --restart=Never
```

* Le pod va automatiquement recevoir :

  * request CPU: `100m`
  * request memory: `64Mi`
  * limit CPU: `500m`
  * limit memory: `256Mi`

---

### 2. Pods multiples pour consommer les quotas

```bash
# Crée plusieurs pods pour atteindre les limites
for i in $(seq 1 20); do
  kubectl run quota-test-$i \
    --image=nginx:alpine \
    -n app-standard \
    --restart=Never
done
```

* À partir d’un certain point → création refusée
* Erreur attendue : `exceeded quota`

---

### 3. Pod avec ressources élevées (test dépassement)

```bash
kubectl apply -f - << 'YAML'
apiVersion: v1
kind: Pod

metadata:
  name: stress-pod
  namespace: app-standard

spec:
  containers:
  - name: stress
    image: nginx:alpine
    resources:
      requests:
        cpu: "2"
        memory: "2Gi"
      limits:
        cpu: "4"
        memory: "4Gi"
YAML
```

* Peut être refusé si le quota restant est insuffisant

---

### 4. Vérifier l’état des quotas en temps réel

```bash
kubectl describe resourcequota -n app-standard
```

* Compare **Used vs Hard**
* Permet de voir rapidement si tu es proche de la limite

---

### 5. Observer les erreurs

```bash
kubectl get events -n app-standard --sort-by=.lastTimestamp
```

* Cherche :

  * `Exceeded quota`
  * `Forbidden`
  * `LimitRange`

---

## Résultat attendu

* Les pods sans config → utilisent les valeurs par défaut
* Les pods en excès → rejetés automatiquement
* Le namespace reste **contrôlé et stable même sous pression**

<details open>
<summary><strong>Point de contrôle — Pourquoi les ResourceQuotas limitent-ils le rayon d'impact d'une compromission ?</strong></summary>

Choisir la bonne réponse :

- A) Ils empêchent l'attaquant d'accéder au réseau
- B) Un attaquant qui compromet un pod dans ce namespace ne peut pas créer suffisamment de pods ou consommer suffisamment de ressources pour faire tomber le cluster ou d'autres namespaces
- C) Ils chiffrent les données du namespace

<details>
<summary>Réponse</summary>

**B — limitation du blast radius par épuisement de ressources.**

Sans ResourceQuota, un attaquant qui contrôle un namespace peut lancer une attaque par épuisement de ressources : créer des milliers de pods, des centaines de secrets, des PVC qui saturent le stockage. Les ResourceQuotas bornent ce que le namespace peut consommer, limitant l'impact à ce qui est alloué.

</details>
</details>

---

## Étape 4 — PodDisruptionBudget pour la disponibilité

**Objectif :** garantir qu'un nombre minimum de pods reste disponible lors des maintenances ou perturbations.

```bash
kubectl apply -f - << 'YAML'
apiVersion: policy/v1
kind: PodDisruptionBudget

# Garantit une haute disponibilité en limitant le nombre de pods indisponibles lors des interruptions
metadata:
  name: critical-app-pdb
  namespace: app-standard

spec:
  minAvailable: 2

  # S’applique aux pods avec le label app=critical-app
  selector:
    matchLabels:
      app: critical-app
YAML

kubectl get pdb -n app-standard

# Tenter de drainer un nœud — le PDB garantit que 2 réplicas restent disponibles
echo "Le PDB garantit qu'une opération de drain ne peut pas descendre sous 2 réplicas"
kubectl get pdb critical-app-pdb -n app-standard -o jsonpath='{.status}'
```

---

## Nettoyage

```bash
kubectl delete namespace app-standard app-sensitive
```

---

## Ce qui vient de se passer

Tu as créé des namespaces avec des profils PSA adaptés à leur sensibilité, configuré l'anti-affinité pour répartir les workloads critiques sur plusieurs nœuds, mis en place des ResourceQuotas pour borner le rayon d'impact, et des PodDisruptionBudgets pour maintenir la disponibilité.

---

## Points clés

- Les namespaces avec PSA fournissent une isolation logique et appliquent des profils de sécurité
- L'anti-affinité distribue les workloads — la perte d'un nœud ne supprime pas tous les réplicas
- Les ResourceQuotas empêchent qu'un namespace monopolise les ressources — limitation du blast radius
- Les PodDisruptionBudgets maintiennent la disponibilité pendant la maintenance et les incidents
- Concevoir pour la compromission signifie que chaque composant compromis a un impact local et borné
