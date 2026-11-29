# Lab 04 — Monitoring de sécurité avec Prometheus et Grafana

## Objectif

Les métriques Kubernetes révèlent les anomalies que les logs manquent : crash loops silencieux, fuites mémoire, pics de requêtes refusées. Ce lab installe Prometheus + Grafana, génère trois événements à sévérités différentes, et les observe avec des requêtes PromQL progressivement avancées.

**La règle : ce qui n'est pas mesuré ne peut pas être détecté.**

> Ce lab est **autonome** — si tu as fait le Lab 03, vérifie d'abord que le namespace `monitoring` est supprimé.

---

## Prérequis

```bash
kubectl get namespace monitoring 2>/dev/null && echo "ATTENTION: supprimer d'abord" || echo "OK"
```

---

## Étape 1 — Installer kube-prometheus-stack

**Objectif :** déployer Prometheus + Grafana + Alertmanager en une commande.

```bash
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update
helm install kube-prometheus-stack prometheus-community/kube-prometheus-stack \
  --namespace monitoring \
  --create-namespace \
  --set prometheus.prometheusSpec.retention=7d \
  --set grafana.adminPassword=SecurePassword123 \
  --wait --timeout=300s
```

Vérifie :

```bash
kubectl get pods -n monitoring | grep -E "prometheus|grafana|alertmanager"
```

Résultat attendu :
```
alertmanager-kube-prometheus-stack-alertmanager-0    2/2   Running
kube-prometheus-stack-grafana-xxxxx                  3/3   Running
prometheus-kube-prometheus-stack-prometheus-0        2/2   Running
```

---

## Étape 2 — Accéder à Grafana

**Objectif :** exposer Grafana et se connecter à l'interface.

```bash
kubectl wait --for=condition=Ready pod -l app.kubernetes.io/name=grafana -n monitoring --timeout=120s

kubectl -n monitoring patch service kube-prometheus-stack-grafana \
  -p '{"spec": {"type": "NodePort","ports":[{"port":80,"nodePort":32000,"targetPort":3000}]}}'
```

Ouvre `http://<EC2-PUBLIC-IP>:32000` et récupère les credentials :

```bash
echo "User: $(kubectl -n monitoring get secret kube-prometheus-stack-grafana \
  -o jsonpath='{.data.admin-user}' | base64 --decode)"
echo "Pass: $(kubectl -n monitoring get secret kube-prometheus-stack-grafana \
  -o jsonpath='{.data.admin-password}' | base64 --decode)"
```

---

## Étape 3 — Vérifier Prometheus comme datasource

**Objectif :** confirmer que Grafana est connecté à Prometheus avant de générer des événements.

```bash
kubectl get configmap kube-prometheus-stack-grafana-datasource -n monitoring -o yaml | grep isDefault
```

Résultat attendu : `isDefault: true`

> Si `false` : `kubectl edit configmap kube-prometheus-stack-grafana-datasource -n monitoring` → mettre `true` → redémarrer le pod Grafana.

---

## Étape 4 — Générer trois événements à sévérités différentes

**Objectif :** créer un CrashLoop (critique), une fuite mémoire (moyen), et des requêtes RBAC refusées (faible) pour observer trois classes de métriques différentes.

**Critique — CrashLoopBackOff :**

```bash
kubectl run crash-test --image=alpine:3.18 --restart=Always -- sh -c "exit 1"
kubectl get pod crash-test --watch
```

> Arrête avec `Ctrl+C` quand tu vois `CrashLoopBackOff`. Le pod tente de redémarrer avec un délai croissant (10s, 20s, 40s...).

**Moyen — consommation mémoire anormale :**

```bash
kubectl run memory-hog \
  --image=alpine:3.18 \
  --restart=Never \
  --requests='memory=50Mi' \
  --limits='memory=200Mi' \
  -- sh -c "echo 'Consuming memory...'; dd if=/dev/zero bs=1M count=100 2>/dev/null | cat > /dev/null & sleep 120"
```

**Faible — tentatives d'accès RBAC refusées :**

```bash
# Crée un ServiceAccount sans permissions puis tente d'accéder aux secrets
kubectl create serviceaccount restricted-sa -n default
for i in $(seq 1 10); do
  kubectl auth can-i list secrets --as=system:serviceaccount:default:restricted-sa -n kube-system
  sleep 2
done
```

Résultat attendu des tentatives RBAC :
```
no
no
no
...
```

> Ces `no` correspondent à des requêtes 403 vers l'API Server — visibles dans les métriques `apiserver_request_total{code="403"}`.

---

## Étape 5 — Observer dans Grafana avec PromQL

**Objectif :** maîtriser les requêtes PromQL de base puis avancées pour détecter chaque classe d'événement.

Dans Grafana → **Explore** → datasource **Prometheus** → mode **Code**.

### 5.1 — Détecter le CrashLoop

**Requête de base :**

```promql
kube_pod_container_status_waiting_reason{pod="crash-test"}
```

> Prometheus retourne `1` pour le label `reason="CrashLoopBackOff"`. La valeur `1` = le container est actuellement dans cet état. `0` = plus dans cet état.

**Requête avancée — tous les pods en CrashLoop dans le cluster :**

```promql
kube_pod_container_status_waiting_reason{reason="CrashLoopBackOff"} == 1
```

> Cette requête montre tous les pods actuellement en CrashLoop sur l'ensemble du cluster — pas seulement `crash-test`. En production, c'est la requête d'alerte Alertmanager qui envoie une notification Slack.

**Requête avancée — taux de redémarrages sur 5 minutes :**

```promql
rate(kube_pod_container_status_restarts_total{pod="crash-test"}[5m]) * 60
```

> `rate()` calcule le taux de redémarrages par minute sur une fenêtre de 5 minutes. Un taux croissant = backoff exponentiel de Kubernetes. En production : alerte si `rate() > 0.5` (plus d'un redémarrage toutes les 2 minutes).

### 5.2 — Détecter la fuite mémoire

**Requête de base :**

```promql
container_memory_working_set_bytes{pod="memory-hog", container="memory-hog"}
```

> Valeur en octets. Divise par `1048576` pour obtenir les MiB.

**Requête avancée — ratio utilisation/limite pour tous les pods :**

```promql
(container_memory_working_set_bytes{namespace="default"}
  / on(pod, container)
  kube_pod_container_resource_limits{resource="memory", namespace="default"}) > 0.7
```

> Retourne tous les containers qui utilisent plus de 70% de leur limite mémoire. `memory-hog` doit apparaître. En production : alerte à 80%, incident à 95% (OOMKill imminent).

**Requête avancée — prédiction OOMKill dans N minutes :**

```promql
predict_linear(
  container_memory_working_set_bytes{pod="memory-hog"}[5m],
  300
)
```

> `predict_linear` extrapole linéairement : à ce taux de croissance, quelle sera la mémoire dans 300 secondes (5 min) ? Si la valeur prédite dépasse la limite, OOMKill est imminent.

### 5.3 — Détecter les refus RBAC

**Requête de base :**

```promql
apiserver_request_total{code="403"}
```

> Compte toutes les requêtes refusées vers l'API Server depuis le démarrage du cluster.

**Requête avancée — taux de refus sur 5 minutes :**

```promql
rate(apiserver_request_total{code="403"}[5m]) * 60
```

> Taux de requêtes 403 par minute. Un pic indique une tentative de scan de permissions ou d'escalade de privilèges. Normal en cluster actif : 0-2/min. Suspect : > 10/min.

**Requête avancée — codes d'erreur API groupés :**

```promql
sum by (code) (rate(apiserver_request_total[5m])) * 60
```

> Vue consolidée de tous les codes de retour API par minute. Permet de voir simultanément 200 (OK), 403 (Forbidden), 404 (Not Found), 429 (Rate limited).

### 5.4 — Surveiller les logs depuis kubectl

**Objectif :** corréler les métriques Prometheus avec les logs bruts pour comprendre la cause racine.

Logs du pod en CrashLoop :

```bash
kubectl logs crash-test --previous 2>/dev/null || echo "(pas de logs — le container s'arrête avant d'écrire)"
```

> Pas de logs = le container meurt avant d'écrire quoi que ce soit. C'est pourquoi la métrique `restart_count` est indispensable — les logs sont vides mais Prometheus dit tout.

Événements Kubernetes du pod crash :

```bash
kubectl get events --field-selector involvedObject.name=crash-test \
  --sort-by='.lastTimestamp' | tail -10
```

Résultat attendu :
```
Warning   BackOff   Pod/crash-test   Back-off restarting failed container
Warning   BackOff   Pod/crash-test   Back-off restarting failed container
```

> Les événements donnent le "pourquoi narratif" que les métriques ne donnent pas. Métriques + événements + logs = vision complète.

Logs du pod memory-hog :

```bash
kubectl logs memory-hog
```

Résultat attendu :
```
Consuming memory...
```

> Un seul message — le processus `dd` tourne silencieusement en arrière-plan. Sans la métrique `container_memory_working_set_bytes`, impossible de savoir ce qui se passe.

### 5.5 — Dashboards préconfigurés

**Objectif :** utiliser les dashboards Kubernetes fournis par kube-prometheus-stack pour une vue d'ensemble.

Dans Grafana → **Dashboards → Browse** :

**Kubernetes / Compute Resources / Pod** — cherche `memory-hog` dans le sélecteur. Tu dois voir la consommation mémoire croissante avec la limite en ligne rouge.

**Kubernetes / API server** — cherche les codes 403 dans le graphe des codes de retour. Le pic correspond aux 10 tentatives RBAC générées à l'étape 4.

---

## Nettoyage

```bash
kubectl delete pod crash-test memory-hog --ignore-not-found
kubectl delete serviceaccount restricted-sa -n default --ignore-not-found
helm uninstall kube-prometheus-stack -n monitoring
kubectl delete all -l release=kube-prometheus-stack -n monitoring --ignore-not-found
kubectl delete configmap -l release=kube-prometheus-stack -n monitoring --ignore-not-found
kubectl delete secret -l release=kube-prometheus-stack -n monitoring --ignore-not-found
kubectl delete crd -l release=kube-prometheus-stack --ignore-not-found 2>/dev/null || true
kubectl delete namespace monitoring --ignore-not-found
helm repo remove prometheus-community
```

---

## Points clés

- Prometheus scrape toutes les **15 secondes** — un événement peut prendre jusqu'à 15s à apparaître
- `kube_pod_container_status_waiting_reason{reason="CrashLoopBackOff"} == 1` — détection instantanée de tout pod en échec
- `rate(metric[5m])` — taux sur fenêtre glissante, plus utile qu'un compteur brut pour les alertes
- `predict_linear(metric[5m], 300)` — prédit la valeur dans 5 min en extrapolant la tendance actuelle
- `sum by (code) (rate(apiserver_request_total[5m]))` — vue groupée des codes API, essentielle pour détecter les scans RBAC
- Métriques (combien/depuis quand) + logs (quoi) + événements (pourquoi) = vision complète d'un incident
