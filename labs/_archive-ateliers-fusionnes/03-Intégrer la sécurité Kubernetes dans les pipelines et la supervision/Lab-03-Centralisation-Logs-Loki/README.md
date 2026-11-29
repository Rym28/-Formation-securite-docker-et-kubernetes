# Lab 03 — Centralisation des logs avec Loki

## Objectif

Dans un cluster Kubernetes, les logs d'un pod disparaissent dès qu'il redémarre ou est supprimé. Loki résout ce problème : il centralise les logs de tous les pods en temps réel. Ce lab interroge Loki directement via son API HTTP — plus fiable que la connexion Grafana sur AWS EC2, et plus instructif car tu vois exactement ce que Grafana appelle en interne.

**La règle : un log non centralisé est un log perdu.**

---

## Étape 1 — Installer loki-stack

**Objectif :** déployer Loki + Promtail sur le cluster. Promtail collecte automatiquement les logs de tous les pods via `/var/log/pods/` sans modifier les applications.

```bash
helm repo add grafana https://grafana.github.io/helm-charts
helm repo update
helm install loki grafana/loki-stack \
  --namespace monitoring \
  --create-namespace \
  --set grafana.enabled=false
```

Attends que tout soit Running :

```bash
kubectl get pods -n monitoring -w
```

> Arrête avec `Ctrl+C` quand `loki-0` et tous les `promtail-*` affichent `1/1 Running`.

Vérifie le service :

```bash
kubectl get svc loki -n monitoring
```

Résultat attendu :
```
NAME   TYPE        CLUSTER-IP    PORT(S)    AGE
loki   ClusterIP   10.96.x.x     3100/TCP   2m
```

---

## Étape 2 — Exposer Loki via NodePort

**Objectif :** rendre Loki accessible depuis le terminal EC2 pour pouvoir l'interroger directement.

```bash
kubectl -n monitoring patch service loki \
  -p '{"spec": {"type": "NodePort","ports":[{"port":3100,"nodePort":32100,"targetPort":3100,"protocol":"TCP"}]}}'
```

Assigne l'IP publique de ton instance EC2 :

```bash
NODE_IP=<EC2-PUBLIC-IP>
```

> Remplace `<EC2-PUBLIC-IP>` par ton IP publique (visible dans la console AWS ou via `curl -s ifconfig.me`).

Vérifie que Loki répond :

```bash
curl -s http://${NODE_IP}:32100/ready
```

Résultat attendu :
```
ready
```

---

## Étape 3 — Générer des logs de test

**Objectif :** créer deux pods avec des patterns de logs différents pour pratiquer le filtrage LogQL.

**Pod 1 — logs d'accès simulés :**

```bash
kubectl run log-generator \
  --image=alpine:3.19 \
  --restart=Never \
  -- sh -c "for i in \$(seq 1 30); do echo \"EVENT \$i: suspicious access attempt from 10.0.0.1\"; sleep 1; done"
```

**Pod 2 — logs d'erreurs applicatives simulées :**

```bash
kubectl run log-errors \
  --image=alpine:3.19 \
  --restart=Never \
  -- sh -c "
    for i in \$(seq 1 10); do
      echo \"[INFO] Request processed OK — id=\$i\";
      echo \"[ERROR] Database connection failed — retry \$i\";
      echo \"[WARN] Rate limit approaching — user=attacker_\$i\";
      sleep 2;
    done"
```

Attends que les deux pods finissent :

```bash
sleep 35
kubectl get pods log-generator log-errors
```

Résultat attendu :
```
NAME            STATUS      RESTARTS
log-generator   Completed   0
log-errors      Completed   0
```

---

## Étape 4 — Interroger Loki via l'API HTTP

**Objectif :** maîtriser les requêtes LogQL via `curl` — sélection par labels, filtrage par mot-clé, extraction de champs.

### 4.1 — Labels disponibles

```bash
curl -s "http://${NODE_IP}:32100/loki/api/v1/labels" | jq .
```

Résultat attendu :
```json
{
  "status": "success",
  "data": ["app", "container", "job", "namespace", "node_name", "pod", "stream"]
}
```

> Les labels sont les dimensions de filtrage de Loki. Loki **n'indexe pas le contenu** des logs — seulement ces labels. C'est pourquoi il est léger : une recherche plein-texte comme `|= "suspicious"` scanne les streams filtrés, pas un index global.

### 4.2 — Tous les logs du pod log-generator

```bash
curl -s -G "http://${NODE_IP}:32100/loki/api/v1/query_range" \
  --data-urlencode 'query={pod="log-generator"}' \
  --data-urlencode "start=$(date -d '1 hour ago' +%s)000000000" \
  --data-urlencode "end=$(date +%s)000000000" \
  --data-urlencode "limit=50" \
  --data-urlencode "direction=forward" \
  | jq -r '.data.result[].values[][1]'
```

Résultat attendu :
```
EVENT 1: suspicious access attempt from 10.0.0.1
EVENT 2: suspicious access attempt from 10.0.0.1
...
EVENT 30: suspicious access attempt from 10.0.0.1
```

> `direction=forward` est obligatoire — sans lui Loki cherche depuis `end` en ordre inverse et peut retourner vide sur des pods `Completed`.

### 4.3 — Filtrer par mot-clé (`|=`)

```bash
curl -s -G "http://${NODE_IP}:32100/loki/api/v1/query_range" \
  --data-urlencode 'query={namespace="default"} |= "ERROR"' \
  --data-urlencode "start=$(date -d '1 hour ago' +%s)000000000" \
  --data-urlencode "end=$(date +%s)000000000" \
  --data-urlencode "limit=50" \
  --data-urlencode "direction=forward" \
  | jq -r '.data.result[].values[][1]'
```

Résultat attendu :
```
[ERROR] Database connection failed — retry 1
[ERROR] Database connection failed — retry 2
...
```

> `|= "ERROR"` filtre les lignes qui **contiennent** la chaîne — sensible à la casse. Utilise `|~ "(?i)error"` pour une recherche insensible à la casse avec regex.

### 4.4 — Exclure du bruit (`!=`)

```bash
curl -s -G "http://${NODE_IP}:32100/loki/api/v1/query_range" \
  --data-urlencode 'query={pod="log-errors"} != "INFO"' \
  --data-urlencode "start=$(date -d '1 hour ago' +%s)000000000" \
  --data-urlencode "end=$(date +%s)000000000" \
  --data-urlencode "limit=50" \
  --data-urlencode "direction=forward" \
  | jq -r '.data.result[].values[][1]'
```

Résultat attendu :
```
[ERROR] Database connection failed — retry 1
[WARN] Rate limit approaching — user=attacker_1
[ERROR] Database connection failed — retry 2
...
```

> `!= "INFO"` exclut toutes les lignes INFO — ne montre que les erreurs et warnings. C'est le filtrage de bruit de base en SOC.

---

## Étape 5 — Scénarios avancés

**Objectif :** corréler des logs de plusieurs pods simultanément, compter les occurrences, et simuler une détection d'attaque réelle.

### 5.1 — Logs de plusieurs pods en même temps

```bash
curl -s -G "http://${NODE_IP}:32100/loki/api/v1/query_range" \
  --data-urlencode 'query={namespace="default", pod=~"log-.*"}' \
  --data-urlencode "start=$(date -d '1 hour ago' +%s)000000000" \
  --data-urlencode "end=$(date +%s)000000000" \
  --data-urlencode "limit=100" \
  --data-urlencode "direction=forward" \
  | jq -r '.data.result[] | .stream.pod as $pod | .values[][1] | "\($pod): \(.)"' | head -20
```

Résultat attendu :
```
log-errors: [INFO] Request processed OK — id=1
log-generator: EVENT 1: suspicious access attempt from 10.0.0.1
log-errors: [ERROR] Database connection failed — retry 1
...
```

> `pod=~"log-.*"` est un **filtre regex** — il sélectionne tous les pods dont le nom commence par `log-`. En production, cela permet de corréler les logs de tous les microservices d'un même service (`payment-.*`, `auth-.*`).

### 5.2 — Compter les occurrences d'un pattern (taux d'attaque)

```bash
curl -s -G "http://${NODE_IP}:32100/loki/api/v1/query" \
  --data-urlencode 'query=count_over_time({namespace="default"} |= "suspicious" [1h])' \
  --data-urlencode "time=$(date +%s)000000000" \
  | jq '.data.result[].value[1]'
```

Résultat attendu :
```
"30"
```

> `count_over_time` compte le nombre de lignes matching sur une fenêtre de temps. En production : `count_over_time({app="nginx"} |= "401" [5m]) > 50` déclenche une alerte si plus de 50 erreurs 401 en 5 minutes — typique d'une attaque brute force.

### 5.3 — Simulation détection d'attaque : corrélation ERROR + suspicious

Lance un pod qui simule une intrusion avec erreurs d'authentification :

```bash
kubectl run attack-sim \
  --image=alpine:3.19 \
  --restart=Never \
  -- sh -c "
    for i in \$(seq 1 20); do
      echo \"[CRITICAL] Auth failed for root from 192.168.1.100 — attempt \$i\";
      echo \"[ERROR] Privilege escalation blocked — uid=0 attempt\";
      sleep 1;
    done"

sleep 25
```

Détecte toutes les tentatives d'escalade de privilèges :

```bash
curl -s -G "http://${NODE_IP}:32100/loki/api/v1/query_range" \
  --data-urlencode 'query={namespace="default"} |= "escalation" |= "blocked"' \
  --data-urlencode "start=$(date -d '5 minutes ago' +%s)000000000" \
  --data-urlencode "end=$(date +%s)000000000" \
  --data-urlencode "limit=50" \
  --data-urlencode "direction=forward" \
  | jq -r '.data.result[].values[][1]'
```

Résultat attendu :
```
[ERROR] Privilege escalation blocked — uid=0 attempt
[ERROR] Privilege escalation blocked — uid=0 attempt
...
```

Compte le nombre d'échecs d'auth en 5 minutes :

```bash
curl -s -G "http://${NODE_IP}:32100/loki/api/v1/query" \
  --data-urlencode 'query=count_over_time({namespace="default"} |= "Auth failed" [5m])' \
  --data-urlencode "time=$(date +%s)000000000" \
  | jq '.data.result[].value[1] // "0"'
```

Résultat attendu :
```
"20"
```

> 20 échecs d'authentification en moins de 5 minutes depuis la même IP = brute force confirmé. En production, cette requête LogQL tourne en permanence dans un alert rule Grafana.

---

## Nettoyage

```bash
kubectl delete pod log-generator log-errors attack-sim --ignore-not-found
helm uninstall loki -n monitoring
kubectl delete all -l app=loki -n monitoring --ignore-not-found
kubectl delete all -l app=promtail -n monitoring --ignore-not-found
kubectl delete configmap loki-loki-stack -n monitoring --ignore-not-found
kubectl delete namespace monitoring --ignore-not-found
helm repo remove grafana
```

---

## Points clés

- Loki indexe les **labels**, pas le contenu — léger et rapide, mais la recherche plein-texte scanne les streams
- `direction=forward` est obligatoire pour les pods `Completed` — sinon résultat vide
- `|=` filtre par inclusion, `!=` par exclusion, `|~` par regex — combinables en chaîne
- `pod=~"prefix-.*"` sélectionne plusieurs pods avec regex — essentiel pour corréler des microservices
- `count_over_time({...} |= "pattern" [5m])` compte les occurrences sur fenêtre glissante — base des alertes SOC
- `jq -r '.data.result[].values[][1]'` extrait directement les lignes de log du JSON Loki
