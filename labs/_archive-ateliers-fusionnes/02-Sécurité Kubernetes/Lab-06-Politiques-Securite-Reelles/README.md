# Lab 06 — Écriture et enforcement de politiques Kubernetes réelles


---

## Objectif

Passer d'une règle unique à de vraies politiques de plateforme.

À la fin de ce lab, vous serez capable de :

- comprendre quelles données Gatekeeper évalue
- écrire des politiques Rego simples et lisibles
- enforcer plusieurs politiques de sécurité simultanément
- observer comment les workloads échouent pour plusieurs raisons
- corriger les workloads étape par étape jusqu'à leur conformité

---

## Partie 1 — Ce que Gatekeeper évalue

Gatekeeper évalue l'objet Kubernetes en cours de création.

Pour les Pods, l'entrée pertinente est :

```
input.review.object
```

Cela inclut : metadata, spec, containers, images, securityContext, resource limits.

> Gatekeeper n'analyse pas les workloads en cours d'exécution. Il évalue uniquement la **configuration demandée** au moment de l'admission.

---

## Partie 2 — Politique 1 : Interdire le tag `latest`

Le tag `latest` est dangereux : il est mutable, les builds ne sont pas reproductibles, les rollbacks sont peu fiables.

---

### Étape 1 — Définir la logique de la politique

**Objectif :** écrire la ConstraintTemplate Rego qui définit la règle d'interdiction du tag `:latest`.

Créer `deny-latest-template.yaml` :

```yaml
apiVersion: templates.gatekeeper.sh/v1
kind: ConstraintTemplate
metadata:
  name: k8sdenylatest
spec:
  crd:
    spec:
      names:
        kind: K8sDenyLatest
  targets:
    - target: admission.k8s.gatekeeper.sh
      rego: |
        package k8sdenylatest

        violation[{"msg": msg}] {
          container := input.review.object.spec.containers[_]
          endswith(container.image, ":latest")
          msg := sprintf("Image %s utilise le tag 'latest' interdit", [container.image])
        }
```

Appliquer :

```bash
kubectl apply -f deny-latest-template.yaml
```

---

### Étape 2 — Activer la politique

**Objectif :** déployer la Constraint qui active la template et la lie aux ressources à contrôler.

Créer `deny-latest-constraint.yaml` :

```yaml
apiVersion: constraints.gatekeeper.sh/v1beta1
kind: K8sDenyLatest
metadata:
  name: deny-latest-images
spec:
  match:
    kinds:
      - apiGroups: [""]
        kinds: ["Pod"]
```

Appliquer :

```bash
kubectl apply -f deny-latest-constraint.yaml
```

---

### Étape 3 — Déclencher la violation

**Objectif :** confirmer que Gatekeeper bloque bien un pod utilisant le tag `:latest`.

Créer `latest-pod.yaml` :

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: latest-pod
spec:
  containers:
    - name: bad
      image: nginx:latest
      command: ["sleep", "3600"]
```

Appliquer :

```bash
kubectl apply -f latest-pod.yaml
```

Le pod est rejeté. Le message d'erreur mentionne le tag `latest` interdit.

---

### Étape 4 — Corriger le pod

**Objectif :** déployer un pod conforme en utilisant un tag versionné et vérifier qu'il passe la validation.

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: latest-pod-fixed
spec:
  containers:
    - name: app
      image: nginx:1.25
      command: ["sleep", "3600"]
```

Appliquer :

```bash
kubectl apply -f latest-pod.yaml
```

Ce pod est accepté.

---

## Aparté — Trois mécanismes pour les ressources : lequel utiliser ?

Kubernetes propose trois approches pour contrôler les ressources. Elles ne s'excluent pas — elles se complètent.

| Mécanisme | Niveau d'action | Qui le configure | Ce qu'il bloque |
|---|---|---|---|
| `ResourceQuota` | Namespace | Admin cluster | Dépasse le quota total du namespace (ex : 10 pods max) |
| `LimitRange` | Namespace | Admin cluster | Pod sans limites → applique des valeurs par défaut |
| `K8sRequiredResources` (Gatekeeper) | Admission | Admin cluster | Pod sans limites CPU/mémoire → bloqué à l'API server |

### ResourceQuota — plafond global du namespace

`ResourceQuota` fixe un plafond cumulatif sur l'ensemble du namespace. Un pod individuel peut ne pas avoir de limites, mais la somme de toutes les ressources demandées dans le namespace ne peut pas dépasser le quota.

```yaml
apiVersion: v1
kind: ResourceQuota
metadata:
  name: namespace-quota
  namespace: production
spec:
  hard:
    requests.cpu: "8"       # total CPU demandé ≤ 8 cores
    requests.memory: 16Gi   # total mémoire demandée ≤ 16 Gi
    limits.cpu: "16"
    limits.memory: 32Gi
    pods: "50"              # max 50 pods dans ce namespace
```

> **Limitation** : si un pod n'a pas de `resources.requests`, Kubernetes l'accepte mais ne peut pas comptabiliser sa consommation dans le quota. Le quota devient inefficace.

### LimitRange — valeurs par défaut et plafonds par conteneur

`LimitRange` s'applique à chaque conteneur individuellement. Il peut **injecter des valeurs par défaut** si le pod n'en spécifie pas, et fixer des plafonds min/max.

```yaml
apiVersion: v1
kind: LimitRange
metadata:
  name: container-limits
  namespace: production
spec:
  limits:
  - type: Container
    default:          # appliqué si le conteneur ne définit pas de limits
      cpu: "500m"
      memory: "256Mi"
    defaultRequest:   # appliqué si le conteneur ne définit pas de requests
      cpu: "100m"
      memory: "64Mi"
    max:              # valeurs maximales autorisées
      cpu: "2"
      memory: "2Gi"
```

> **Avantage** : un pod sans `resources` voit ses limites injectées automatiquement — transparent pour les développeurs.
> **Limitation** : le pod est accepté même sans limites — LimitRange les ajoute après coup. Il ne **bloque** pas à l'admission.

### K8sRequiredResources (Gatekeeper) — blocage strict à l'admission

`K8sRequiredResources` est une politique Gatekeeper qui **refuse** tout pod ne définissant pas explicitement ses limites. Contrairement à LimitRange, il n'injecte rien — il bloque.

```yaml
# Le pod suivant sera REFUSÉ par K8sRequiredResources
apiVersion: v1
kind: Pod
spec:
  containers:
  - name: app
    image: nginx:1.25
    # pas de resources.limits → 403 Forbidden à l'admission
```

> **Quand utiliser quoi ?**
> - `LimitRange` seul : environnement de développement — pratique, pas bloquant
> - `ResourceQuota` seul : contrôle du coût total d'un namespace
> - `K8sRequiredResources` : production — les développeurs **doivent** définir leurs ressources, pas d'injection silencieuse
> - Les trois ensemble : protection complète à tous les niveaux

---

## Partie 3 — Politique 2 : Exiger des limites de ressources

Sans limites de ressources, un seul pod peut épuiser la mémoire du nœud et provoquer une indisponibilité de service.

---

### Étape 1 — Définir la politique

Créer `require-limits-template.yaml` :

```yaml
apiVersion: templates.gatekeeper.sh/v1
kind: ConstraintTemplate
metadata:
  name: k8srequiredresources
spec:
  crd:
    spec:
      names:
        kind: K8sRequiredResources
  targets:
    - target: admission.k8s.gatekeeper.sh
      rego: |
        package k8srequiredresources

        violation[{"msg": msg}] {
          container := input.review.object.spec.containers[_]
          not container.resources.limits.cpu
          msg := "Une limite CPU est requise pour tous les conteneurs"
        }

        violation[{"msg": msg}] {
          container := input.review.object.spec.containers[_]
          not container.resources.limits.memory
          msg := "Une limite mémoire est requise pour tous les conteneurs"
        }
```

Appliquer :

```bash
kubectl apply -f require-limits-template.yaml
```

---

### Étape 2 — Activer la politique

**Objectif :** déployer la Constraint qui active l'enforcement des resource limits.

Créer `require-limits-constraint.yaml` :

```yaml
apiVersion: constraints.gatekeeper.sh/v1beta1
kind: K8sRequiredResources
metadata:
  name: require-resource-limits
spec:
  match:
    kinds:
      - apiGroups: [""]
        kinds: ["Pod"]
```

Appliquer :

```bash
kubectl apply -f require-limits-constraint.yaml
```

---

### Étape 3 — Déclencher la violation

**Objectif :** observer Gatekeeper rejeter un pod sans resource limits.

Créer `no-limits-pod.yaml` :

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: no-limits-pod
spec:
  containers:
    - name: app
      image: nginx:1.25
      command: ["sleep", "3600"]
```

Appliquer :

```bash
kubectl apply -f no-limits-pod.yaml
```

Le pod est rejeté. Les erreurs mentionnent les limites CPU et mémoire manquantes.

---

### Étape 4 — Corriger le pod

**Objectif :** déployer un pod conforme avec des resource limits et vérifier qu'il est accepté.

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: limits-pod-fixed
spec:
  containers:
    - name: app
      image: nginx:1.25
      command: ["sleep", "3600"]
      resources:
        limits:
          cpu: "100m"
          memory: "128Mi"
```

Appliquer :

```bash
kubectl apply -f no-limits-pod.yaml
```

Ce pod est accepté.

---

## Partie 4 — Plusieurs politiques actives simultanément

Déployer un pod qui viole **toutes les règles enforçées** :

Créer `bad-pod.yaml` :

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: bad-pod
spec:
  containers:
    - name: bad
      image: nginx:latest
      securityContext:
        privileged: true
      command: ["sleep", "3600"]
```

Appliquer :

```bash
kubectl apply -f bad-pod.yaml
```

Le pod est rejeté. Plusieurs messages de violation apparaissent simultanément.

> C'est le comportement attendu dans de vrais clusters. Les politiques sont évaluées ensemble.

---

### Étape 5 — Corriger toutes les violations

**Objectif :** identifier et corriger tous les pods existants en violation simultanée des deux politiques.

Créer `fully-compliant-pod.yaml` :

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: fully-compliant-pod
spec:
  containers:
    - name: app
      image: nginx:1.25
      command: ["sleep", "3600"]
      resources:
        limits:
          cpu: "100m"
          memory: "128Mi"
```

Appliquer :

```bash
kubectl apply -f fully-compliant-pod.yaml
```

Ce pod est accepté.

---

## Nettoyage

```bash
kubectl delete namespace policy-lab 2>/dev/null || true
kubectl delete constrainttemplate --all 2>/dev/null || true
```

## Points clés

- Gatekeeper évalue la configuration, pas le runtime
- Chaque politique introduit une garantie de sécurité claire
- Les violations sont explicites et actionnables
- Les workloads sont corrigés itérativement
- Plusieurs politiques enforçent une sécurité en couches
- Le contrôle d'admission fait évoluer la sécurité automatiquement

Les politiques définissent les règles. L'API server les enforce. Rien d'unsafe ne s'exécute jamais.
