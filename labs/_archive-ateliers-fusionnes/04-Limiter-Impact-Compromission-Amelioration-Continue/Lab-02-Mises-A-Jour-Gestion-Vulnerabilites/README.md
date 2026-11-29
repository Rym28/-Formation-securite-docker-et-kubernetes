# Lab 02 — Mises à jour et gestion des vulnérabilités


## Points clés

- Les rolling updates remplacent les pods progressivement pour maintenir la disponibilité
- Épingler les images par digest garantit la reproductibilité et détecte les modifications
- Le cycle cordon → drain → update → uncordon protège la disponibilité pendant la maintenance
- Trivy peut scanner les images en cours d'exécution pour identifier les CVE à corriger
- La mise à jour de Kubernetes suit un ordre strict et ne doit jamais sauter de version mineure

---

## Objectif

Les vulnérabilités s'accumulent dans les images et les composants Kubernetes. Sans processus de mise à jour structuré, le cluster accumule de la dette de sécurité jusqu'à ce qu'une CVE critique soit exploitée. Ce lab établit les procédures de mise à jour sûres pour les images et Kubernetes lui-même.

Tu vas :
- Scanner les images en cours d'exécution pour identifier les CVE à corriger
- Effectuer une mise à jour d'image avec rolling update et valider la continuité de service
- Épingler les images par digest SHA256 pour garantir la reproductibilité
- Appliquer la procédure cordon/drain/update sur un nœud

---

## Étape 1 — Scanner les images en cours d'exécution

**Objectif :** identifier les CVE présentes dans les images actuellement déployées sur le cluster.

Lister toutes les images en cours d'exécution dans le cluster :

```bash
kubectl get pods --all-namespaces -o jsonpath='{range .items[*]}{.spec.containers[*].image}{"\n"}{end}' | \
  sort -u | grep -v "^$" | head -20
```

Scanner une image spécifique avec Trivy :

```bash
# Installer Trivy
sudo snap install trivy

# Scanner l'image nginx
IMAGE="nginx:1.25-alpine"
trivy image --severity HIGH,CRITICAL --quiet $IMAGE 2>/dev/null | tail -20
```

Scanner toutes les images en cours d'exécution et compter les CVE critiques par image :

> Cette commande enchaîne : lister les images → dédupliquer → scanner chacune avec Trivy → afficher le nombre de CVE critiques.

```bash
kubectl get pods --all-namespaces -o jsonpath='{range .items[*]}{.spec.containers[*].image}{"\n"}{end}' | \
  sort -u | while read img; do
    [ -z "$img" ] && continue
    count=$(trivy image --severity CRITICAL --quiet "$img" 2>/dev/null | grep -c "CRITICAL" || echo 0)
    echo "$img: $count CVE critiques"
  done 2>/dev/null | head -20
```

<details open>
<summary><strong>Point de contrôle — Pourquoi scanner les images en cours d'exécution et pas seulement au build ?</strong></summary>

Choisir la bonne réponse :

- A) Les images changent après le déploiement — une image peut se modifier automatiquement
- B) De nouvelles CVE sont découvertes après le déploiement — une image propre au build peut devenir vulnérable des semaines plus tard
- C) Le scan en cours d'exécution est plus précis que le scan au build

<details>
<summary>Réponse</summary>

**B — de nouvelles CVE sont découvertes en permanence.**

Une image scannée propre au moment du build peut devenir vulnérable le lendemain si une CVE est publiée pour l'un de ses packages. Le scan continu des images en production identifie les images qui nécessitent une mise à jour même sans changement de code. C'est pourquoi Trivy doit s'exécuter régulièrement sur les images déployées, pas seulement dans le pipeline CI.

</details>
</details>

---

## Étape 2 — Mise à jour d'image avec rolling update

**Objectif :** mettre à jour une image vers une version corrigée sans interruption de service via un rolling update.

```bash
kubectl create namespace update-lab
```

Déployer une version ancienne avec 3 réplicas :

```bash
kubectl create deployment webapp --image=nginx:1.24-alpine -n update-lab
kubectl scale deployment webapp --replicas=3 -n update-lab
```

```bash
kubectl wait --for=condition=Available deployment/webapp -n update-lab --timeout=60s
```

---

### Scanner l’image actuelle (avant mise à jour)

```bash
IMAGE="nginx:1.24-alpine"
trivy image --severity HIGH,CRITICAL --quiet $IMAGE | tail -20
```

---

### Vérifier la version actuelle

```bash
kubectl get deployment webapp -n update-lab -o jsonpath='{.spec.template.spec.containers[0].image}'
echo ""
```

---

### Mise à jour (rolling update sans interruption)

```bash
kubectl set image deployment/webapp webapp=nginx:1.25-alpine -n update-lab --record=true
```

```bash
kubectl rollout status deployment/webapp -n update-lab --timeout=60s
```

> Les pods sont remplacés progressivement — aucun downtime.

---

### Scanner la nouvelle image (après mise à jour)

```bash
IMAGE="nginx:1.25-alpine"
trivy image --severity HIGH,CRITICAL --quiet $IMAGE | tail -20
```

---

### Vérifier la nouvelle version

```bash
kubectl get deployment webapp -n update-lab -o jsonpath='{.spec.template.spec.containers[0].image}'
echo ""
```

---

### Historique du rollout

```bash
kubectl rollout history deployment/webapp -n update-lab
```

---

## Résultat attendu

* Les CVE critiques diminuent après mise à jour
* Les pods sont remplacés progressivement sans interruption
* Le service reste disponible pendant toute l’opération

---

## Étape 3 — Épingler les images par digest

**Objectif :** remplacer les tags mutables par des digests SHA256 immuables pour garantir la reproductibilité des déploiements.

```bash
# Récupérer le digest SHA256 d'une image
DIGEST=$(docker inspect nginx:1.25-alpine --format='{{index .RepoDigests 0}}' 2>/dev/null || \
  echo "nginx@sha256:2d194184b067db3598771b4cf326cfe6ad5051937ba1132b8b7d4b0184e0d0a6")

echo "Digest: $DIGEST"

# Déployer avec digest pour une reproductibilité garantie
kubectl apply -f - << YAML
apiVersion: apps/v1
kind: Deployment
metadata:
  name: webapp-pinned
  namespace: update-lab
spec:
  replicas: 1
  selector:
    matchLabels:
      app: webapp-pinned
  template:
    metadata:
      labels:
        app: webapp-pinned
    spec:
      containers:
      - name: webapp
        image: ${DIGEST:-nginx:1.25-alpine}
        securityContext:
          allowPrivilegeEscalation: false
          capabilities:
            drop: ["ALL"]
            add: ["NET_BIND_SERVICE"]
YAML
```

---

## Étape 4 — Procédure de maintenance d'un nœud

**Objectif :** drainer un nœud pour maintenance puis le réintégrer sans impacter les workloads en production.

Identifier le nœud à maintenir :

```bash
NODE=$(kubectl get nodes -o jsonpath='{.items[0].metadata.name}')
echo "Nœud: $NODE"
```

**Étape 1 — Cordon** : empêcher de nouveaux pods d'être schedulés sur ce nœud :

```bash
kubectl cordon $NODE
```

```bash
kubectl get node $NODE
```

> Le nœud passe en statut `SchedulingDisabled` — les pods existants continuent de tourner, aucun nouveau pod n'est schedulé.

**Étape 2 — Drain** : déplacer les pods existants vers d'autres nœuds :

```bash
kubectl drain $NODE \
  --ignore-daemonsets \
  --delete-emptydir-data \
  --timeout=60s 2>/dev/null || echo "Drain: certains pods peuvent nécessiter --force"
```

> `--ignore-daemonsets` : les DaemonSets (Falco, Promtail...) sont ignorés car ils doivent rester sur chaque nœud. Ici on effectuerait la mise à jour du nœud ou de Kubernetes.

**Étape 3 — Uncordon** : réautoriser le scheduling après maintenance :

```bash
kubectl uncordon $NODE
```

```bash
kubectl get node $NODE
```

> Le nœud repasse en statut `Ready` — le scheduler peut de nouveau y placer des pods.

---

## Nettoyage

```bash
kubectl delete namespace update-lab
```

---

## Ce qui vient de se passer

Tu as scanné les images en cours d'exécution pour identifier les CVE, effectué une mise à jour rolling sans interruption de service, épinglé une image par digest pour garantir la reproductibilité, et appliqué la procédure cordon/drain/uncordon pour une maintenance de nœud sécurisée.

---

## Points clés

- Scanner les images en production régulièrement — les CVE sont découvertes après le déploiement
- Les rolling updates remplacent les pods progressivement sans interruption de service
- Épingler les images par digest SHA256 garantit la reproductibilité exacte
- cordon → drain → update → uncordon est la procédure standard de maintenance de nœud
- La mise à jour de Kubernetes suit un ordre strict : control plane d'abord, workers ensuite, jamais plus d'une version mineure à la fois
