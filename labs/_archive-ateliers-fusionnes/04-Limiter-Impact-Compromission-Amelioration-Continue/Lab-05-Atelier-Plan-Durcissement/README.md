# Lab 05 — Atelier Fil Rouge : Plan de durcissement par étapes

---

## Objectif

Construire et exécuter un plan de durcissement complet pour un contexte Docker/Kubernetes existant. Tu partiras d'un état de départ non sécurisé, diagnostiqueras chaque lacune, et appliqueras les corrections dans l'ordre correct.

---

# PHASE 0 — Déploiement de l'environnement initial non sécurisé

## Objectif

Créer un contexte de départ réaliste — tel qu'on peut le trouver dans une organisation qui a déployé Kubernetes sans contraintes de sécurité initiales.

---

## Étape 0.1 — Créer le Namespace

**Objectif :** initialiser le namespace de travail pour l'atelier de durcissement.

```bash
kubectl apply -f - << 'YAML'
apiVersion: v1
kind: Namespace
metadata:
  name: cyberwatch-prod
YAML
```

## Étape 0.2 — Déployer le Deployment non sécurisé

**Objectif :** déployer une application intentionnellement non sécurisée qui servira de point de départ au plan de durcissement.

```bash
kubectl apply -f - << 'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: cyberwatch
  namespace: cyberwatch-prod
spec:
  replicas: 3
  selector:
    matchLabels:
      app: cyberwatch
  template:
    metadata:
      labels:
        app: cyberwatch
    spec:
      containers:
        - name: cyberwatch
          image: nginx:latest
          ports:
            - containerPort: 80
YAML
```

## Étape 0.3 — Déployer le Service

**Objectif :** exposer l'application pour qu'elle soit accessible pendant les tests.

```bash
kubectl apply -f - << 'YAML'
apiVersion: v1
kind: Service
metadata:
  name: cyberwatch
  namespace: cyberwatch-prod
spec:
  selector:
    app: cyberwatch
  ports:
    - port: 80
      targetPort: 80
      nodePort: 31080
  type: NodePort
YAML
```

## Étape 0.4 — Vérifier l'état initial

**Objectif :** confirmer que l'environnement non sécurisé est opérationnel avant de commencer l'audit.

```bash
kubectl get pods -n cyberwatch-prod -o wide
kubectl get svc -n cyberwatch-prod
```

---

# PHASE 1 — Diagnostic : identifier toutes les lacunes

## Objectif

Auditer l'état de l'environnement de façon méthodique avant d'appliquer quoi que ce soit.

---

## Étape 1.1 — Vérifier les images non épinglées

**Objectif :** détecter l'utilisation de tags `:latest` qui rendent les déploiements non reproductibles.

```bash
kubectl get pods -n cyberwatch-prod \
  -o jsonpath='{range .items[*]}{.spec.containers[*].image}{"\n"}{end}' \
  | grep ":latest" \
  && echo "PROBLÈME: images avec tag :latest détectées" \
  || echo "OK: pas de :latest"
```

> **À noter :** pourquoi un tag `:latest` est-il dangereux en production ? Que garantit un tag épinglé comme `nginx:1.25-alpine` qu'un `:latest` ne garantit pas ?

## Étape 1.2 — Vérifier le SecurityContext

**Objectif :** identifier les conteneurs tournant en root sans restrictions de capabilities ou de filesystem.

```bash
kubectl get pods -n cyberwatch-prod -o json | python3 -c "
import json, sys
data = json.load(sys.stdin)
for item in data.get('items', []):
    pod = item['metadata']['name']
    for c in item.get('spec', {}).get('containers', []):
        sc = c.get('securityContext', {})
        issues = []
        if not sc.get('runAsNonRoot'): issues.append('runAsNonRoot manquant')
        if not sc.get('readOnlyRootFilesystem'): issues.append('readOnlyRootFilesystem manquant')
        if 'ALL' not in sc.get('capabilities', {}).get('drop', []): issues.append('capabilities non droppées')
        if issues:
            print(f'  {pod}/{c[\"name\"]}: {\" | \".join(issues)}')
"
```

## Étape 1.3 — Vérifier les Resource Limits

**Objectif :** détecter l'absence de limites CPU/mémoire qui expose le cluster à des attaques par épuisement de ressources.

```bash
kubectl get pods -n cyberwatch-prod -o json | python3 -c "
import json, sys
data = json.load(sys.stdin)
for item in data.get('items', []):
    pod = item['metadata']['name']
    for c in item.get('spec', {}).get('containers', []):
        limits = c.get('resources', {}).get('limits', {})
        if not limits.get('cpu') or not limits.get('memory'):
            print(f'  {pod}/{c[\"name\"]}: limits CPU/mémoire manquants')
"
```

## Étape 1.4 — Vérifier les NetworkPolicies et le ServiceAccount

**Objectif :** confirmer l'absence de NetworkPolicies et l'utilisation du ServiceAccount par défaut.

```bash
NP=$(kubectl get networkpolicies -n cyberwatch-prod --no-headers 2>/dev/null | wc -l)
[[ $NP -eq 0 ]] && echo "PROBLÈME: aucune NetworkPolicy" || echo "OK: $NP NetworkPolicy(s)"

SA=$(kubectl get pods -n cyberwatch-prod -o jsonpath='{.items[0].spec.serviceAccountName}' 2>/dev/null)
[[ "$SA" == "default" || -z "$SA" ]] && echo "PROBLÈME: ServiceAccount par défaut ($SA)" || echo "OK: $SA"
```

## Étape 1.5 — Vérifier l'automount du token ServiceAccount

**Objectif :** détecter le montage automatique du token SA qui expose l'API server en cas de compromission.

```bash
kubectl get pods -n cyberwatch-prod -o json | python3 -c "
import json, sys
data = json.load(sys.stdin)
for item in data.get('items', []):
    name = item['metadata']['name']
    automount = item['spec'].get('automountServiceAccountToken', True)
    if automount is not False:
        print(f'  PROBLÈME: {name} — automountServiceAccountToken: {automount}')
"
```

<details>
<summary><strong>Résultats attendus de l'audit complet</strong></summary>

```
PROBLÈME: images avec tag :latest détectées
cyberwatch-xxx/cyberwatch: runAsNonRoot manquant | readOnlyRootFilesystem manquant | capabilities non droppées
cyberwatch-xxx/cyberwatch: limits CPU/mémoire manquants
PROBLÈME: aucune NetworkPolicy dans cyberwatch-prod
PROBLÈME: ServiceAccount par défaut utilisé (default)
PROBLÈME: cyberwatch-xxx — automountServiceAccountToken: True
```

6 lacunes identifiées — chacune sera corrigée dans les phases suivantes.

</details>

---

# PHASE 2 — Durcissement du Deployment

## Objectif

Corriger toutes les lacunes du Deployment identifiées en Phase 1.

---

## Étape 2.1 — Créer un ServiceAccount dédié

**Objectif :** remplacer le ServiceAccount `default` par un SA dédié avec le montage automatique désactivé.

**Complète les `________` :**

```bash
kubectl apply -f - << 'YAML'
apiVersion: v1
kind: ServiceAccount
metadata:
  name: ________
  namespace: cyberwatch-prod
automountServiceAccountToken: ________
YAML
```

> **Indices :** quel nom descriptif pour le ServiceAccount de cette application ? Quelle valeur booléenne désactive le montage automatique du token ?

## Étape 2.2 — Ajouter le securityContext au niveau du Pod

**Objectif :** configurer le contexte de sécurité au niveau Pod — runAsNonRoot, seccompProfile.

Dans le Deployment durci, commence par définir le `securityContext` au niveau du Pod. **Complète les `________` :**

```yaml
    spec:
      serviceAccountName: ________
      automountServiceAccountToken: ________
      securityContext:
        runAsNonRoot: ________
        runAsUser: 101
        runAsGroup: 101
        seccompProfile:
          type: ________
```

> **Indices :** quel profil seccomp est fourni par défaut par le runtime container ?

## Étape 2.3 — Configurer l'anti-affinité

**Objectif :** distribuer les réplicas sur des nœuds différents pour limiter le rayon d'impact en cas d'incident.

Toujours dans le Pod spec, ajoute la règle d'anti-affinité pour distribuer les réplicas. **Complète les `________` :**

```yaml
      affinity:
        podAntiAffinity:
          preferredDuringSchedulingIgnoredDuringExecution:
            - weight: 100
              podAffinityTerm:
                labelSelector:
                  matchLabels:
                    app: ________
                topologyKey: ________
```

> **Indice :** quelle clé de topologie permet de distribuer les pods sur des nœuds différents ?

## Étape 2.4 — Ajouter le securityContext au niveau du conteneur

**Objectif :** durcir le conteneur — désactiver l'escalade de privilèges, activer le filesystem read-only, dropper toutes les capabilities.

Dans la spec du conteneur, ajoute les contraintes de sécurité. **Complète les `________` :**

```yaml
          securityContext:
            allowPrivilegeEscalation: ________
            readOnlyRootFilesystem: ________
            capabilities:
              drop: [________]
```

## Étape 2.5 — Définir les resource limits

**Objectif :** plafonner la consommation CPU/mémoire pour protéger le cluster contre l'épuisement de ressources.

```yaml
          resources:
            requests:
              cpu: "________"
              memory: "________"
            limits:
              cpu: "________"
              memory: "________"
```

> **Indice :** les `requests` sont garanties, les `limits` sont le plafond. Pour une app nginx légère : requests ~50m CPU / 64Mi RAM, limits ~200m CPU / 128Mi RAM.

## Étape 2.6 — Monter les volumes temporaires

**Objectif :** monter les répertoires en écriture nécessaires à nginx via `emptyDir` tout en maintenant `readOnlyRootFilesystem: true`.

Nginx a besoin de volumes en écriture même avec `readOnlyRootFilesystem: true`. **Complète les `________` :**

```yaml
          volumeMounts:
            - name: tmp
              mountPath: /tmp
            - name: nginx-cache
              mountPath: ________
            - name: nginx-run
              mountPath: /var/run
      volumes:
        - name: tmp
          emptyDir: {}
        - name: nginx-cache
          emptyDir: {}
        - name: nginx-run
          emptyDir: {}
```

## Étape 2.7 — Appliquer le Deployment durci complet

**Objectif :** assembler toutes les sections durcies et déployer le Deployment sécurisé.

Une fois toutes les sections complétées, applique l'ensemble :

```bash
kubectl apply -f - << 'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: cyberwatch
  namespace: cyberwatch-prod
spec:
  replicas: 3
  strategy:
    type: RollingUpdate
    rollingUpdate:
      maxUnavailable: 0
      maxSurge: 1
  selector:
    matchLabels:
      app: cyberwatch
  template:
    metadata:
      labels:
        app: cyberwatch
    spec:
      # --- colle ici les sections 2.2 à 2.6 complétées ---
YAML
```

## Étape 2.8 — Vérifier le rollout

**Objectif :** confirmer que le Deployment durci démarre correctement et que le securityContext est bien appliqué.

```bash
kubectl rollout status deployment/cyberwatch -n cyberwatch-prod
kubectl get pods -n cyberwatch-prod -o wide
kubectl describe pod -n cyberwatch-prod -l app=cyberwatch | grep -A10 "Security Context"
```

<details>
<summary><strong>SecurityContext attendu</strong></summary>

```
Security Context:
  Run As Group:   101
  Run As Non Root: true
  Run As User:    101
  Seccomp Profile:
    Type: RuntimeDefault
  Container Security Context:
    Capabilities:
      Drop: ALL
    Allow Privilege Escalation: false
    Read Only Root Filesystem: true
```

</details>

---

# PHASE 3 — Isolation réseau

## Objectif

Appliquer le modèle zero-trust réseau au namespace `cyberwatch-prod`.

---

## Étape 3.1 — Règle de refus par défaut

**Objectif :** bloquer tout le trafic entrant et sortant par défaut — poser la base du modèle Zero Trust réseau.

**Complète les `________` :**

```bash
kubectl apply -f - << 'YAML'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: default-deny-all
  namespace: cyberwatch-prod
spec:
  podSelector: {}
  policyTypes:
    - ________
    - ________
YAML
```

> **Indice :** quels sont les deux types de trafic à bloquer par défaut ?

## Étape 3.2 — Autoriser le trafic HTTP entrant vers CyberWatch

**Objectif :** rouvrir uniquement le port 8080 en entrée vers les pods de l'application.

**Complète les `________` :**

```bash
kubectl apply -f - << 'YAML'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-ingress-cyberwatch
  namespace: cyberwatch-prod
spec:
  podSelector:
    matchLabels:
      app: ________
  policyTypes:
    - Ingress
  ingress:
    - ports:
        - protocol: TCP
          port: ________
YAML
```

## Étape 3.3 — Autoriser le DNS (requis pour toute résolution)

**Objectif :** autoriser le trafic DNS sortant pour que les pods puissent résoudre les noms de service.

```bash
kubectl apply -f - << 'YAML'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-dns-egress
  namespace: cyberwatch-prod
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

## Étape 3.4 — Vérifier l'isolation

**Objectif :** confirmer que le namespace est bien isolé en testant qu'un pod sans le bon label est bloqué.

```bash
kubectl run test-isolation \
    --image=curlimages/curl:8.11.0 \
    --restart=Never \
    -n cyberwatch-prod \
    -- sh -c "curl -sf --max-time 5 http://cyberwatch/ && echo OUVERT || echo BLOQUE"

sleep 15
kubectl logs test-isolation -n cyberwatch-prod
kubectl delete pod test-isolation -n cyberwatch-prod --ignore-not-found
```

<details>
<summary><strong>Résultat attendu</strong></summary>

```
BLOQUE
```

Le pod `test-isolation` ne possède pas le label `app: cyberwatch`. Son trafic sortant est bloqué par `default-deny-all` (Egress). La NetworkPolicy protège le namespace de l'intérieur.

</details>

---

# PHASE 4 — Admission control et PSA

## Objectif

Appliquer des labels PSA et des contraintes Gatekeeper pour rendre les corrections permanentes.

---

## Étape 4.1 — Étiqueter le namespace avec PSA

**Objectif :** activer le profil PSA `restricted` sur le namespace pour que tout pod non conforme soit rejeté à l'admission.

**Complète les `________` :**

```bash
kubectl label namespace cyberwatch-prod \
    pod-security.kubernetes.io/enforce=________ \
    pod-security.kubernetes.io/enforce-version=latest \
    pod-security.kubernetes.io/audit=________ \
    pod-security.kubernetes.io/warn=________

kubectl get namespace cyberwatch-prod --show-labels
```

> **Indice :** quel profil PSA applique les contraintes les plus strictes (non-root, no privilege escalation, seccomp) ?

## Étape 4.2 — Tester le rejet PSA

**Objectif :** vérifier que PSA bloque bien les pods non conformes avant qu'ils atteignent le scheduler.

```bash
kubectl apply -f - << 'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: bad-pod
  namespace: cyberwatch-prod
spec:
  containers:
    - name: bad
      image: nginx:latest
      command: ["sleep", "3600"]
YAML
```

<details>
<summary><strong>Résultat attendu</strong></summary>

```
Error from server (Forbidden): pods "bad-pod" is forbidden:
violates PodSecurity "restricted:latest":
  allowPrivilegeEscalation != false
  unrestricted capabilities
  runAsNonRoot != true
  seccompProfile not set
```

PSA `restricted` bloque le pod avant qu'il n'atteigne le scheduler.

</details>

## Étape 4.3 — Vérifier Gatekeeper (si installé)

**Objectif :** valider que Gatekeeper complète PSA en bloquant les politiques métier non couvertes (tag `:latest`, etc.).

```bash
kubectl get constraints 2>/dev/null | head -10 || echo "Gatekeeper non installé — skipping"

kubectl apply -f - << 'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: test-gatekeeper
  namespace: cyberwatch-prod
spec:
  selector:
    matchLabels:
      app: test
  template:
    metadata:
      labels:
        app: test
    spec:
      containers:
        - name: test
          image: nginx:latest
YAML
```

<details>
<summary><strong>Résultat attendu avec Gatekeeper</strong></summary>

```
Error from server (Forbidden):
admission webhook "validation.gatekeeper.sh" denied the request:
[disallow-latest-tag] Conteneur 'test' utilise :latest.
```

Gatekeeper et PSA se complètent : PSA sur les profils de sécurité, Gatekeeper sur les politiques métier (comme le tag d'image).

</details>

---

# PHASE 5 — Audit final et rapport

## Objectif

Mesurer l'amélioration entre l'état initial (Phase 1) et l'état final (Phase 4).

---

## Étape 5.1 — Re-exécuter chaque vérification de la Phase 1

**Objectif :** mesurer l'amélioration entre l'état initial et l'état final en re-passant toutes les vérifications du diagnostic.

Répète les commandes des étapes 1.1 à 1.5 et note les résultats dans le tableau ci-dessous.

| Lacune | Phase 1 (avant) | Phase 5 (après) |
|--------|-----------------|-----------------|
| Images `:latest` | PROBLÈME | |
| SecurityContext | PROBLÈME | |
| Resource Limits | PROBLÈME | |
| NetworkPolicies | PROBLÈME | |
| ServiceAccount dédié | PROBLÈME | |
| Automount token | PROBLÈME | |
| Anti-affinité | ABSENT | |

> **À compléter :** remplis la colonne "après" avec `OK` ou `PROBLÈME` selon les résultats observés.

<details>
<summary><strong>Résultat final attendu</strong></summary>

```
--- 1. Images non épinglées ---
OK: aucune image :latest

--- 2. SecurityContext ---
  OK: tous les conteneurs ont un securityContext correct

--- 3. ResourceLimits ---
  OK: tous les conteneurs ont des limits définies

--- 4. NetworkPolicies ---
  OK: 3 NetworkPolicy(s) active(s)

--- 5. ServiceAccount ---
  OK: ServiceAccount dédié (cyberwatch-sa)

--- 6. Automount token ---
  OK: automount désactivé

--- 7. Anti-affinité ---
  OK: anti-affinité configurée
```

**Score : 7/7 lacunes corrigées.**

</details>

## Étape 5.2 — Générer le rapport de durcissement

**Objectif :** produire un rapport formel qui trace la progression par phase et sert de preuve de conformité.

```bash
python3 << 'PYEOF'
from datetime import datetime

phases = [
    {"phase": 0, "nom": "Déploiement initial non sécurisé",    "statut": "________"},
    {"phase": 1, "nom": "Diagnostic et audit",                  "statut": "________"},
    {"phase": 2, "nom": "Durcissement Deployment",              "statut": "________"},
    {"phase": 3, "nom": "Isolation réseau",                     "statut": "________"},
    {"phase": 4, "nom": "Admission control (PSA + Gatekeeper)", "statut": "________"},
    {"phase": 5, "nom": "Audit final",                          "statut": "________"},
]

print("=" * 60)
print(f"  RAPPORT DE DURCISSEMENT — {datetime.now().strftime('%Y-%m-%d %H:%M')}")
print(f"  Namespace : cyberwatch-prod")
print("=" * 60)
for p in phases:
    print(f"\n  [Phase {p['phase']}] {p['nom']}")
    print(f"    Statut : {p['statut']}")
print("\n" + "=" * 60)
PYEOF
```

> **À compléter :** remplace chaque `________` par le statut réel de la phase (`TERMINÉ`, `EN COURS`, `NON FAIT`).

---

# Récapitulatif du plan de durcissement

| Phase | Contrôles appliqués | Impact sécurité |
|---|---|---|
| 0 | Déploiement initial | Aucun — surface d'attaque maximale |
| 1 | Audit diagnostique | Visibilité sur les lacunes |
| 2 | Deployment durci | Isolation processus, filesystem, capabilities |
| 3 | NetworkPolicies | Isolation réseau, zéro mouvement latéral |
| 4 | PSA + Gatekeeper | Enforcement permanent, contournement impossible |
| 5 | Audit final | Score 7/7, rapport de conformité |

---

## Points clés

- Un audit diagnostique méthodique est indispensable avant d'appliquer des corrections
- L'ordre des phases est important : on corrige les workloads avant d'activer l'enforcement
- PSA et Gatekeeper se complètent : PSA sur les profils de sécurité, Gatekeeper sur les politiques métier
- L'anti-affinité distribue les workloads pour résister aux pannes et aux attaques localisées
- Un rapport de durcissement formel trace la progression et sert de preuve de conformité pour les audits

## Nettoyage

```bash
kubectl delete namespace cyberwatch-prod 2>/dev/null || true
```
