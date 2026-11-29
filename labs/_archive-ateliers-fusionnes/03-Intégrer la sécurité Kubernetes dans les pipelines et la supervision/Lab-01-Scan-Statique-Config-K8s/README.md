# Lab 01 — Analyse statique des configurations Kubernetes

## Objectif

Un manifeste Kubernetes mal configuré — `privileged: true`, pas de limites de ressources, `hostPath` vers `/etc` — compromet le cluster avant même que l'application ne démarre. L'analyse statique détecte ces erreurs **avant** le déploiement. Ce lab couvre Kubesec (score numérique) et Checkov (audit multi-règles), d'abord en mode basique puis en mode avancé avec l'API HTTP et des scénarios réalistes.

La règle : **aucun manifeste ne doit atteindre le cluster sans avoir passé une analyse statique.**

---

## Étape 1 — Préparer les manifestes de test

**Objectif :** créer trois manifestes aux profils de sécurité différents — critique, moyen, et conforme — pour couvrir des cas réels.

```bash
mkdir -p /tmp/k8s-scan-lab && cd /tmp/k8s-scan-lab
```

**Manifeste critique** — `privileged: true`, pas de securityContext, image latest :

```bash
cat > deployment-bad.yaml << 'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: webapp
  namespace: default
spec:
  replicas: 1
  selector:
    matchLabels:
      app: webapp
  template:
    metadata:
      labels:
        app: webapp
    spec:
      containers:
      - name: webapp
        image: nginx:latest
        securityContext:
          privileged: true
        ports:
        - containerPort: 80
YAML
```

**Manifeste moyen** — pas de `privileged` mais manque les bonnes pratiques :

```bash
cat > deployment-medium.yaml << 'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: webapp-medium
  namespace: default
spec:
  replicas: 1
  selector:
    matchLabels:
      app: webapp-medium
  template:
    metadata:
      labels:
        app: webapp-medium
    spec:
      containers:
      - name: webapp
        image: nginx:1.25-alpine
        ports:
        - containerPort: 80
YAML
```

**Manifeste conforme** — toutes les bonnes pratiques :

```bash
cat > deployment-good.yaml << 'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: webapp-secure
  namespace: default
spec:
  replicas: 1
  selector:
    matchLabels:
      app: webapp-secure
  template:
    metadata:
      labels:
        app: webapp-secure
    spec:
      securityContext:
        runAsNonRoot: true
        runAsUser: 1000
        seccompProfile:
          type: RuntimeDefault
      containers:
      - name: webapp
        image: nginx:1.25-alpine
        securityContext:
          allowPrivilegeEscalation: false
          readOnlyRootFilesystem: true
          capabilities:
            drop: ["ALL"]
        resources:
          limits:
            cpu: "200m"
            memory: "128Mi"
YAML
```

Vérifie :

```bash
ls -lh /tmp/k8s-scan-lab/
```

Résultat attendu :
```
-rw-r--r-- deployment-bad.yaml
-rw-r--r-- deployment-medium.yaml
-rw-r--r-- deployment-good.yaml
```

---

## Étape 2 — Installer Kubesec

**Objectif :** installer Kubesec depuis GitHub releases.

```bash
curl -sSL \
  https://github.com/controlplaneio/kubesec/releases/latest/download/kubesec_linux_amd64.tar.gz \
  -o /tmp/kubesec.tar.gz
tar xzf /tmp/kubesec.tar.gz -C /tmp/
sudo mv /tmp/kubesec /usr/local/bin/kubesec
sudo chmod +x /usr/local/bin/kubesec
kubesec version
```

Résultat attendu :
```
kubesec version 2.x.x ...
```

---

## Étape 3 — Scanner avec Kubesec

**Objectif :** scorer les trois manifestes pour quantifier la différence entre critique, moyen, et conforme, puis utiliser l'API HTTP de Kubesec comme un vrai pipeline CI le ferait.

### 3.1 — Score des trois manifestes

```bash
cd /tmp/k8s-scan-lab

for f in deployment-bad.yaml deployment-medium.yaml deployment-good.yaml; do
  score=$(kubesec scan "$f" | python3 -c "
import json, sys
d = json.load(sys.stdin)
d = d[0] if isinstance(d, list) else d
print(d.get('score', 0))")
  echo "$f → score: $score"
done
```

Résultat attendu :
```
deployment-bad.yaml    → score: -30
deployment-medium.yaml → score: 0
deployment-good.yaml   → score: 7
```

> **Lecture des scores :** `-30` = configurations activement dangereuses (`privileged: true` pénalise -30 pts seul). `0` = pas de configuration dangereuse mais aucune bonne pratique implémentée. `7` = bonnes pratiques actives. Le gate CI recommandé est `score >= 1` — le manifeste moyen **échoue** aussi.

Détail des violations critiques sur le manifeste bad :

```bash
kubesec scan deployment-bad.yaml | python3 -c "
import json, sys
d = json.load(sys.stdin)
d = d[0] if isinstance(d, list) else d
print(f'Score: {d[\"score\"]}')
for r in d.get('scoring', {}).get('critical', []):
    print(f'  ❌ CRITIQUE: {r[\"selector\"]}')
    print(f'     Raison: {r[\"reason\"]}')
    print(f'     Points: {r[\"points\"]}')
"
```

Résultat attendu :
```
Score: -30
  ❌ CRITIQUE: containers[] .securityContext .privileged == true
     Raison: Privileged containers can allow almost completely unrestricted host access
     Points: -30
```

Améliorations possibles sur le manifeste moyen :

```bash
kubesec scan deployment-medium.yaml | python3 -c "
import json, sys
d = json.load(sys.stdin)
d = d[0] if isinstance(d, list) else d
print(f'Score: {d[\"score\"]} — {len(d.get(\"scoring\",{}).get(\"advise\",[]))} améliorations disponibles')
for r in d.get('scoring', {}).get('advise', [])[:5]:
    print(f'  ⚠️  {r[\"selector\"]} (+{r[\"points\"]} pts)')
"
```

Résultat attendu :
```
Score: 0 — 8 améliorations disponibles
  ⚠️  containers[] .securityContext .runAsNonRoot == true (+1 pts)
  ⚠️  containers[] .resources .limits .cpu (+1 pts)
  ⚠️  containers[] .resources .limits .memory (+1 pts)
  ...
```

> Le manifeste moyen n'est pas dangereux mais il n'implémente aucune bonne pratique. En production, score = 0 doit être bloquant — un cluster sans limites de ressources est vulnérable aux attaques DoS.

### 3.2 — API HTTP Kubesec (scénario pipeline avancé)

**Objectif :** utiliser Kubesec en mode serveur pour simuler un service centralisé que tous les pipelines CI interrogent — c'est le pattern en entreprise où Kubesec tourne comme microservice.

Lance Kubesec en mode serveur :

```bash
kubesec http 8080 &
sleep 2
curl -s http://localhost:8080/ | head -3
```

Résultat attendu :
```
{"version":"2.x.x","status":"ok"}
```

> Le serveur Kubesec écoute en arrière-plan. En production, ce serveur est déployé une fois et tous les pipelines y soumettent leurs manifestes — évitant d'installer Kubesec sur chaque runner CI.

Scanne les trois manifestes via l'API et génère un rapport :

```bash
for f in deployment-bad.yaml deployment-medium.yaml deployment-good.yaml; do
  result=$(curl -s -X POST \
    --data-binary @"$f" \
    http://localhost:8080/scan)
  score=$(echo "$result" | python3 -c "
import json, sys
d = json.load(sys.stdin)
d = d[0] if isinstance(d, list) else d
print(d.get('score', 0))")
  status=$( [ "$score" -ge 1 ] && echo "✅ PASS" || echo "❌ FAIL" )
  echo "$status | score=$score | $f"
done
```

Résultat attendu :
```
❌ FAIL | score=-30 | deployment-bad.yaml
❌ FAIL | score=0   | deployment-medium.yaml
✅ PASS | score=7   | deployment-good.yaml
```

> Deux des trois manifestes échouent le gate. En CI, cela se traduit par `exit 1` sur chaque `FAIL` — le pipeline est bloqué jusqu'à correction.

Arrête le serveur :

```bash
kill %1 2>/dev/null || true
```

<details open>
<summary><strong>Point de contrôle</strong></summary>

- Score `-30` → `privileged: true` est la pénalité maximale Kubesec
- Score `0` → pas dangereux mais doit être bloquant en CI (aucune bonne pratique)
- Score `7` → conforme, gate passé
- L'API HTTP permet un service Kubesec centralisé — pattern entreprise

</details>

---

## Étape 4 — Scanner avec Checkov

**Objectif :** compléter l'analyse Kubesec avec Checkov pour identifier les violations de politique par règle individuelle, puis simuler un scénario d'escalade de privilèges pour démontrer ce que les scanners auraient manqué.

```bash
pip3 install checkov 2>/dev/null | tail -1
```

### 4.1 — Audit des trois manifestes

```bash
cd /tmp/k8s-scan-lab
checkov -d . --framework kubernetes --compact 2>/dev/null | grep -E "Passed|Failed|file"
```

Résultat attendu :
```
/tmp/k8s-scan-lab/deployment-bad.yaml
   Passed checks: 2, Failed checks: 14
/tmp/k8s-scan-lab/deployment-medium.yaml
   Passed checks: 4, Failed checks: 12
/tmp/k8s-scan-lab/deployment-good.yaml
   Passed checks: 14, Failed checks: 2
```

> `deployment-good.yaml` échoue encore 2 checks — il n'est pas parfait. En production, le niveau de conformité requis dépend de la politique de l'organisation. L'important est la tendance : bad(2) → medium(4) → good(14).

Détail des violations sur le manifeste bad :

```bash
checkov -f deployment-bad.yaml --framework kubernetes --compact 2>/dev/null \
  | grep "FAILED" | head -10
```

Résultat attendu :
```
FAILED for resource: Deployment.default.webapp
  Check: CKV_K8S_8: "Liveness Probe should be configured"
  Check: CKV_K8S_9: "Readiness Probe should be configured"
  Check: CKV_K8S_28: "Minimize the admission of containers with added capability"
  Check: CKV_K8S_30: "Apply security context to your pods and containers"
  Check: CKV_K8S_37: "Minimize the admission of containers with added capability"
  ...
```

### 4.2 — Scénario avancé : hostPath dangereux

**Objectif :** montrer qu'un manifeste peut avoir un score Kubesec positif tout en étant exploitable — les scanners statiques ont des limites, la défense en profondeur est nécessaire.

Crée un manifeste avec `hostPath` vers `/etc/kubernetes` — accès direct aux secrets du cluster :

```bash
cat > deployment-hostpath.yaml << 'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: webapp-hostpath
  namespace: default
spec:
  replicas: 1
  selector:
    matchLabels:
      app: webapp-hostpath
  template:
    metadata:
      labels:
        app: webapp-hostpath
    spec:
      securityContext:
        runAsNonRoot: true
        runAsUser: 1000
      containers:
      - name: webapp
        image: nginx:1.25-alpine
        securityContext:
          allowPrivilegeEscalation: false
          capabilities:
            drop: ["ALL"]
        resources:
          limits:
            cpu: "200m"
            memory: "128Mi"
        volumeMounts:
        - name: k8s-secrets
          mountPath: /mnt/secrets
          readOnly: true
      volumes:
      - name: k8s-secrets
        hostPath:
          path: /etc/kubernetes
          type: Directory
YAML
```

Score Kubesec :

```bash
kubesec scan deployment-hostpath.yaml | python3 -c "
import json, sys
d = json.load(sys.stdin)
d = d[0] if isinstance(d, list) else d
print(f'Score Kubesec: {d[\"score\"]}')
"
```

Résultat attendu :
```
Score Kubesec: 1
```

Analyse Checkov :

```bash
checkov -f deployment-hostpath.yaml --framework kubernetes --compact 2>/dev/null \
  | grep -E "PASSED|FAILED|hostPath|CKV_K8S_28"
```

Résultat attendu :
```
FAILED for resource: Deployment.default.webapp-hostpath
  Check: CKV_K8S_28: "Do not admit HostPath volumes"
```

> **Observation critique :** Kubesec donne un score de `1` (gate passé !) car le manifeste implémente `runAsNonRoot`, `drop ALL caps`, etc. Mais Checkov détecte le `hostPath` vers `/etc/kubernetes` — une backdoor complète vers les secrets du cluster. **Les deux outils sont complémentaires, aucun ne suffit seul.**

<details open>
<summary><strong>Point de contrôle</strong></summary>

- Kubesec score positif ≠ manifeste sécurisé — il peut manquer des patterns dangereux
- Checkov `CKV_K8S_28` détecte les `hostPath` — Kubesec ne le signale pas en critique
- En production, les deux gates sont nécessaires : score Kubesec **ET** zéro violation Checkov critique

</details>

---

## Étape 5 — Pipeline CI/CD avec double gate

**Objectif :** créer un dépôt GitHub avec un workflow qui bloque sur Kubesec (score < 1) ET sur Checkov (violation critique), démontrer l'échec puis la correction.

### Initialiser le dépôt

```bash
git clone https://github.com/<TON_USERNAME>/k8s-security-scan.git
cd k8s-security-scan
mkdir k8s
cp /tmp/k8s-scan-lab/deployment-bad.yaml k8s/
cp /tmp/k8s-scan-lab/deployment-good.yaml k8s/
cp /tmp/k8s-scan-lab/deployment-hostpath.yaml k8s/
mkdir -p .github/workflows
```

### Workflow CI avec double gate

```bash
cat > .github/workflows/k8s-scan.yml << 'YAML'
name: Scan sécurité manifestes K8s

on:
  push:
    branches: ["main"]

jobs:
  kubesec-scan:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Installer Kubesec
        run: |
          curl -sSL https://github.com/controlplaneio/kubesec/releases/latest/download/kubesec_linux_amd64.tar.gz \
            -o /tmp/kubesec.tar.gz
          tar xzf /tmp/kubesec.tar.gz -C /tmp/
          sudo mv /tmp/kubesec /usr/local/bin/kubesec
      - name: Gate Kubesec — score >= 1 requis
        run: |
          EXIT=0
          for f in $(find k8s -name "*.yaml"); do
            score=$(kubesec scan "$f" | python3 -c "
import json,sys; d=json.load(sys.stdin); d=d[0] if isinstance(d,list) else d; print(d.get('score',0))")
            echo "$f: score=$score"
            if [ "$score" -lt 1 ]; then
              echo "❌ ÉCHEC gate Kubesec: $f (score=$score)"
              EXIT=1
            fi
          done
          exit $EXIT

  checkov-scan:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Installer Checkov
        run: pip install checkov
      - name: Gate Checkov — zéro violation critique K8s
        run: |
          checkov -d k8s/ --framework kubernetes \
            --check CKV_K8S_28,CKV_K8S_6,CKV_K8S_8,CKV_K8S_30 \
            --compact
YAML
```

```bash
git add .
git commit -m "feat: add K8s manifests + double gate CI"
git push origin main
```

> **Résultat attendu dans Actions :** `kubesec-scan` échoue sur `deployment-bad.yaml` (score -30). `checkov-scan` échoue sur `deployment-hostpath.yaml` (CKV_K8S_28 — hostPath). **Deux gates, deux classes de problèmes différentes.**

### Corriger et repousser

```bash
# Supprimer les manifestes non conformes du pipeline
rm k8s/deployment-bad.yaml k8s/deployment-hostpath.yaml
git add .
git commit -m "fix: remove non-compliant manifests from CI scope"
git push origin main
```

> **Résultat attendu :** les deux jobs passent au vert — seul `deployment-good.yaml` reste.

---

## Points clés

- Kubesec score négatif = configuration activement dangereuse / score 0 = aussi bloquant en CI
- L'API HTTP Kubesec permet un service centralisé — tous les pipelines y soumettent leurs manifestes
- Kubesec et Checkov sont complémentaires : un manifeste peut passer Kubesec avec un `hostPath` dangereux
- Le double gate (Kubesec + Checkov) couvre score numérique ET violations de politique
- Trois niveaux de manifeste (critique/moyen/conforme) donnent une vision graduée de la sécurité
