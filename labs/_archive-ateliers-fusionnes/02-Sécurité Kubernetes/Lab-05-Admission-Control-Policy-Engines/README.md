# Lab 05 — Contrôle d'admission et moteurs de politique

## Objectif

Le contrôle d'admission est la dernière ligne de défense avant qu'une ressource ne soit créée dans le cluster. Quand kubectl envoie un manifeste à l'API server, il traverse une chaîne de contrôleurs d'admission qui peuvent le valider, le modifier, ou le rejeter — avant même que le scheduler ne l'examine.

Pod Security Admission est intégré. OPA Gatekeeper et Kyverno sont des moteurs de politique externes qui permettent d'écrire des règles personnalisées en code, versionnables et testables.

Tu vas :
- Comprendre la chaîne d'admission : authentification → autorisation → admission controllers
- Utiliser Pod Security Admission pour bloquer les pods non conformes
- Installer et configurer OPA Gatekeeper pour des politiques personnalisées
- Écrire une ConstraintTemplate qui bloque les images sans tag explicite (pas de `:latest`)
- Tester le blocage et la validation en temps réel

La règle : **le contrôle d'admission enforçe les politiques de sécurité sur chaque ressource, indépendamment de qui la crée.**

---

## Étape 1 — Comprendre la chaîne d'admission

**Objectif :** visualiser comment chaque requête API traverse la chaîne d'admission avant d'être persistée — et où PSA et Gatekeeper s'insèrent.

```bash
# Voir les admission plugins activés sur le cluster
kubectl get pod kube-apiserver-$(hostname) -n kube-system -o yaml | \
  grep -A5 "enable-admission"

# Les plugins standard incluent :
# - NodeRestriction : limite ce que kubelet peut modifier
# - ResourceQuota : enforçe les quotas de namespace
# - PodSecurity : Pod Security Admission (PSA)
# - MutatingAdmissionWebhook : webhooks qui modifient les ressources
# - ValidatingAdmissionWebhook : webhooks qui valident les ressources
echo "Admission plugins vérifiés"
```

<details open>
<summary><strong>Point de contrôle — Dans quel ordre s'appliquent les contrôleurs d'admission ?</strong></summary>

Choisir la bonne réponse :

- A) Validating d'abord, puis Mutating — pour valider avant de modifier
- B) Mutating d'abord, puis Validating — pour valider la version finale modifiée
- C) L'ordre est aléatoire et dépend de la charge du cluster

<details>
<summary>Réponse</summary>

**B — Mutating d'abord, puis Validating.**

Les webhooks Mutating s'exécutent en premier pour modifier les ressources (injecter des sidecars, ajouter des labels, définir des defaults). Les webhooks Validating s'exécutent ensuite sur la ressource finale modifiée. Si un validating webhook rejette la ressource après mutation, la création échoue.

</details>
</details>

---

## Étape 2 — Pod Security Admission en mode warn + enforce

**Objectif :** configurer PSA sur un namespace pour rejeter automatiquement les pods non conformes au profil `restricted`.

Créer un namespace avec PSA en mode `warn` (avertit sans bloquer) :

```bash
kubectl apply -f - << 'YAML'
apiVersion: v1
kind: Namespace
metadata:
  name: admission-lab-warn
  labels:
    pod-security.kubernetes.io/warn: restricted
    pod-security.kubernetes.io/warn-version: latest
YAML
```

Tenter de créer un pod non conforme — avertissement mais création autorisée :

```bash
kubectl run root-pod --image=nginx:alpine -n admission-lab-warn 2>&1
```

> Attendu : le pod est créé mais un avertissement indique les violations PSA `restricted`. Mode `warn` = informer sans bloquer.

Créer un namespace avec PSA en mode `enforce` (bloque) :

```bash
kubectl apply -f - << 'YAML'
apiVersion: v1
kind: Namespace
metadata:
  name: admission-lab-enforce
  labels:
    pod-security.kubernetes.io/enforce: restricted
    pod-security.kubernetes.io/enforce-version: latest
YAML
```

Tenter la même création — doit être bloqué :

```bash
kubectl run root-pod --image=nginx:alpine -n admission-lab-enforce 2>&1
```

> Attendu : `Error from server (Forbidden): ... violates PodSecurity` — le pod n'est pas créé.

---

## Étape 3 — Installer OPA Gatekeeper

**Objectif :** déployer Gatekeeper pour disposer d'un moteur de politiques extensible capable d'aller au-delà des profils PSA standard.

Installer Gatekeeper :

```bash
kubectl apply -f https://raw.githubusercontent.com/open-policy-agent/gatekeeper/v3.14.0/deploy/gatekeeper.yaml
```

Attendre que Gatekeeper soit prêt :

```bash
kubectl wait --for=condition=Ready pod \
  -l control-plane=controller-manager \
  -n gatekeeper-system \
  --timeout=120s
```

Vérifier les pods :

```bash
kubectl get pods -n gatekeeper-system
```

---

## Étape 4 — Créer une politique : interdire les images :latest

**Objectif :** écrire une ConstraintTemplate et une Constraint Gatekeeper pour bloquer tout déploiement utilisant un tag d'image `:latest`.

**1. Appliquer la ConstraintTemplate** (définit la logique de détection en Rego) :

```bash
kubectl apply -f - << 'YAML'
apiVersion: templates.gatekeeper.sh/v1
kind: ConstraintTemplate
metadata:
  name: k8sblocklatestimage
spec:
  crd:
    spec:
      names:
        kind: K8sBlockLatestImage
  targets:
  - target: admission.k8s.gatekeeper.sh
    rego: |
      package k8sblocklatestimage

      violation[{"msg": msg}] {
        container := input.review.object.spec.containers[_]
        endswith(container.image, ":latest")
        msg := sprintf("Container '%v' utilise l'image ':latest' — tag explicite requis", [container.name])
      }

      violation[{"msg": msg}] {
        container := input.review.object.spec.containers[_]
        not contains(container.image, ":")
        msg := sprintf("Container '%v' n'a pas de tag — tag explicite requis", [container.name])
      }
YAML
```

> La `ConstraintTemplate` définit **la logique** : deux règles Rego détectent les images sans tag et les images avec `:latest`. Elle enregistre aussi un nouveau CRD `K8sBlockLatestImage` dans l'API Kubernetes.

Attendre que le CRD soit enregistré par l'API server :

```bash
sleep 10
kubectl get crd | grep k8sblock
```

> Si la commande ne retourne rien après 10 secondes, attendre encore 10 secondes. Gatekeeper doit synchroniser le CRD avant qu'on puisse créer des Constraints.

**2. Appliquer la Constraint** (active la politique sur les namespaces cibles) :

```bash
kubectl apply -f - << 'YAML'
apiVersion: constraints.gatekeeper.sh/v1beta1
kind: K8sBlockLatestImage
metadata:
  name: block-latest-image
spec:
  match:
    kinds:
    - apiGroups: [""]
      kinds: ["Pod"]
    excludedNamespaces:
    - kube-system
    - gatekeeper-system
YAML
```

> La `Constraint` **active** la politique définie dans la ConstraintTemplate. Elle précise où appliquer la règle : sur les `Pod` dans tous les namespaces, sauf `kube-system` et `gatekeeper-system` (les pods système doivent pouvoir utiliser n'importe quelle image).

Laisser Gatekeeper synchroniser et confirmer le déploiement :

```bash
sleep 5
echo "Politique déployée"
```

Tester la politique :

```bash
kubectl create namespace gatekeeper-test
```

Tenter de créer un pod sans tag — doit être bloqué :

```bash
kubectl run no-tag-pod --image=nginx -n gatekeeper-test 2>&1
```

> Attendu : `[block-latest-image] Container 'no-tag-pod' n'a pas de tag — tag explicite requis`

Tenter avec `:latest` — doit aussi être bloqué :

```bash
kubectl run latest-pod --image=nginx:latest -n gatekeeper-test 2>&1
```

> Attendu : violation Gatekeeper — `:latest` est explicitement interdit.

Créer avec un tag versionné — doit passer :

```bash
kubectl run pinned-pod --image=nginx:1.25-alpine -n gatekeeper-test
```

```bash
kubectl wait --for=condition=Ready pod/pinned-pod -n gatekeeper-test --timeout=60s
echo "Pod avec tag explicite créé avec succès"
```

<details open>
<summary><strong>Point de contrôle — Pourquoi interdire les images :latest ?</strong></summary>

Choisir la bonne réponse :

- A) Pour des raisons de performance — les tags versionnés sont mis en cache plus efficacement
- B) Pour garantir la reproductibilité — `:latest` peut pointer vers des images différentes selon le moment du pull, introduisant des comportements imprévisibles et des vulnérabilités inconnues
- C) C'est une exigence de Kubernetes pour les environnements de production

<details>
<summary>Réponse</summary>

**B — reproductibilité et sécurité.**

`:latest` est un tag mobile : la même image peut être différente selon quand elle est tirée. Une mise à jour de l'image upstream peut introduire des breaking changes ou des vulnérabilités sans que le déploiement soit modifié. Épingler les images par tag explicite (ou mieux, par digest SHA256) garantit que chaque déploiement utilise exactement l'image testée et approuvée.

</details>
</details>

---

## Étape 5 — Auditer les violations existantes

**Objectif :** utiliser le mode audit de Gatekeeper pour détecter les ressources déjà déployées qui violent les politiques, sans les bloquer immédiatement.

```bash
# Voir toutes les violations détectées par Gatekeeper
kubectl get k8sblocklatestimage block-latest-image -o jsonpath='{.status.violations}' | \
  python3 -m json.tool 2>/dev/null | head -30 || \
  echo "Aucune violation sur les ressources existantes"

# Lister toutes les contraintes actives
kubectl get constraints
```

---

## Nettoyage

```bash
kubectl delete namespace admission-lab-warn admission-lab-enforce gatekeeper-test
# Optionnel : désinstaller Gatekeeper
# kubectl delete -f https://raw.githubusercontent.com/open-policy-agent/gatekeeper/v3.14.0/deploy/gatekeeper.yaml
```

---

## Ce qui vient de se passer

Tu as configuré deux niveaux de contrôle d'admission : Pod Security Admission natif pour les profils de sécurité standards, et OPA Gatekeeper pour des politiques métier personnalisées. La politique `:latest` bloque maintenant toute image non versionnée avant même que le scheduler ne la voie.

---

## Points clés

- Le contrôle d'admission s'exécute avant que les workloads n'existent — c'est un gate préventif
- Mutating webhooks modifient d'abord, Validating webhooks valident ensuite
- OPA Gatekeeper = ConstraintTemplate (logique Rego) + Constraint (application)
- Interdire `:latest` garantit la reproductibilité et la traçabilité des déploiements
- Les politiques Gatekeeper sont versionnables, testables, et auditables
- PSA warn permet de détecter les violations sans bloquer — utile pour la migration
