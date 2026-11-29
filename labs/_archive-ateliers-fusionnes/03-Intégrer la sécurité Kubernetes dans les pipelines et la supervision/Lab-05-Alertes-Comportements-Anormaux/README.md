# Lab 05 — Détection de comportements anormaux avec Falco

## Objectif

Falco surveille les **appels système au niveau du kernel Linux** — chaque action d'un container passe par le kernel, donc Falco voit tout : lecture de fichiers sensibles, shells interactifs, connexions réseau inhabituelles, modifications de binaires. Un attaquant qui a compromis un pod ne peut pas se cacher de Falco.

**La règle : un comportement suspect au niveau kernel est la signature d'une intrusion.**

> Ce lab utilise Falco seul, sans Grafana ni Loki. Les alertes sont lues directement avec `kubectl logs`.

---

## Prérequis

```bash
kubectl get namespace falco 2>/dev/null && echo "ATTENTION: supprimer d'abord" || echo "OK"
```

---

## Étape 1 — Installer Falco

**Objectif :** déployer Falco comme DaemonSet avec le driver eBPF — un pod Falco par nœud, zéro modification du kernel.

```bash
helm repo add falcosecurity https://falcosecurity.github.io/charts
helm repo update
helm install falco falcosecurity/falco \
  --namespace falco \
  --create-namespace \
  --set driver.kind=ebpf \
  --set falcosidekick.enabled=false \
  --wait --timeout=180s
```

Vérifie que Falco émet des alertes (il détecte déjà les pods système) :

```bash
kubectl rollout status daemonset/falco -n falco
kubectl logs -n falco -l app.kubernetes.io/name=falco -c falco --tail=5
```

Résultat attendu (JSON) :
```json
{"hostname":"...","output":"...Notice Unexpected connection to K8s API Server...","priority":"Notice","rule":"Contact K8S API Server From Container",...}
```

> Falco détecte immédiatement les connexions des pods système (Prometheus, Grafana) vers l'API Kubernetes. C'est du bruit normal — on le filtrera.

---

## Étape 2 — Pod de test et monitoring en temps réel

**Objectif :** préparer 2 terminaux : un pour le pod de test et un autre pour le monitoring filtré.

* Terminal 1 : déployer et interagir avec le pod de test (simulation, commandes, tests)
* Terminal 2 : surveiller en temps réel avec des logs/événements filtrés pour réduire le bruit
* Permet de séparer clairement l’exécution des tests et l’observation du système
* Facilite le debug rapide avec une vue claire et ciblée des anomalies

**Terminal 1 — Monitoring Falco (laisser tourner) :**

```bash
kubectl logs -n falco -l app.kubernetes.io/name=falco -c falco -f \
  | grep --line-buffered -v "Contact K8S API Server" \
  | jq -r '[.time[11:19], .priority, .rule] | @tsv' 2>/dev/null \
  || kubectl logs -n falco -l app.kubernetes.io/name=falco -c falco -f \
     | grep --line-buffered -v "Contact K8S API Server"
```

> Ce filtre exclut les `Contact K8S API Server` (comportement normal) et affiche heure / priorité / règle pour chaque alerte réelle.

**Terminal 2 — Créer le pod de test :**

```bash
kubectl run falco-test \
  --image=alpine:3.19 \
  --restart=Never \
  -- sleep 3600

kubectl wait --for=condition=Ready pod/falco-test --timeout=60s
```

---

## Étape 3 — Déclencher des alertes basiques

**Objectif :** confirmer que Falco détecte les comportements suspects de base avant de passer aux scénarios avancés.

Dans le Terminal 2 :

**Alerte 1 — Shell interactif dans un container :**

```bash
kubectl exec -it falco-test -- sh
# Dans le shell : ls /etc && whoami && exit
```

> Attends 10 à 15 secondes — l'alerte `Terminal shell in container` avec `priority: Notice` apparaît dans le Terminal 1 dans les secondes qui suivent.

**Alerte 2 — Écriture dans un répertoire binaire :**

```bash
kubectl exec falco-test -- sh -c "touch /bin/backdoor 2>/dev/null || true"
```

> Alerte `Write below binary dir` avec `priority: Error` — l'un des signaux les plus critiques en production (persistence d'attaquant).

**Alerte 3 — Modification de `/etc` :**

```bash
kubectl exec falco-test -- sh -c "touch /etc/malicious 2>/dev/null || true"
```

> Alerte `Write below etc` avec `priority: Warning`.

---

## Étape 4 — Scénarios avancés

**Objectif :** simuler des techniques d'attaque réelles — reconnaissance réseau, exfiltration de données, mouvement latéral — et observer comment Falco les détecte.

### 4.1 — Reconnaissance réseau depuis un pod compromis

```bash
kubectl exec falco-test -- sh -c "
  nslookup kubernetes.default.svc.cluster.local 2>/dev/null || true;
  wget -q --spider http://kubernetes.default.svc.cluster.local:443 2>/dev/null || true;
  nc -zv 10.96.0.1 443 2>/dev/null || true
"
```

> Attends 10-15 secondes. Falco détecte les connexions vers l'API Server depuis un pod non autorisé — `rule: Contact K8S API Server From Container`. En production, un pod applicatif n'a **jamais** de raison de contacter l'API Kubernetes directement.

Vérifie l'alerte (sans filtre cette fois) :

```bash
kubectl logs -n falco -l app.kubernetes.io/name=falco -c falco --tail=20 \
  | grep "falco-test" \
  | jq -r '[.time[11:19], .priority, .rule, .output_fields["proc.cmdline"]] | @tsv' 2>/dev/null
```

### 4.2 — Tentative de lecture des secrets du cluster

```bash
kubectl exec falco-test -- sh -c "
  cat /var/run/secrets/kubernetes.io/serviceaccount/token 2>/dev/null || echo 'no token';
  cat /var/run/secrets/kubernetes.io/serviceaccount/ca.crt 2>/dev/null | head -3 || echo 'no cert'
"
```

> Falco détecte la lecture du token ServiceAccount — `rule: Read sensitive file untrusted`. C'est l'étape 1 de toute attaque sur cluster Kubernetes : voler le token pour appeler l'API.

### 4.3 — Spawning d'un processus inattendu

```bash
kubectl exec falco-test -- sh -c "
  python3 -c 'import os; os.system(\"id\")' 2>/dev/null || \
  python -c 'import os; os.system(\"id\")' 2>/dev/null || \
  perl -e 'system(\"id\")' 2>/dev/null || \
  echo 'interpreter not available — trying wget'
  wget -q -O - http://169.254.169.254/latest/meta-data/ 2>/dev/null || true
"
```

> La tentative d'accès à `169.254.169.254` (metadata AWS IMDSv1) est détectée. En production, un attaquant qui accède aux métadonnées EC2 peut voler les credentials IAM du nœud — accès complet à l'infrastructure AWS.

### 4.4 — Analyse post-incident : résumé des alertes par règle

```bash
kubectl logs -n falco -l app.kubernetes.io/name=falco -c falco --tail=500 \
  | grep "falco-test" \
  | jq -r '.rule' 2>/dev/null \
  | sort | uniq -c | sort -rn
```

Résultat attendu :
```
  3 Contact K8S API Server From Container
  2 Write below binary dir
  1 Terminal shell in container
  1 Read sensitive file untrusted
  1 Write below etc
```

> Ce résumé montre le **profil d'attaque** du pod : reconnaissance réseau, persistence, escalade. En SOC, ce profil déclenche une réponse à incident immédiate.

---

## Étape 5 — Comprendre les champs JSON d'une alerte Falco

**Objectif :** savoir lire une alerte Falco brute pour extraire les informations utiles à la réponse à incident.

```bash
kubectl logs -n falco -l app.kubernetes.io/name=falco -c falco --tail=100 \
  | grep "falco-test" \
  | grep -v "Contact K8S" \
  | tail -1 \
  | jq '{
      heure: .time[11:19],
      priorite: .priority,
      regle: .rule,
      pod: .output_fields["k8s.pod.name"],
      namespace: .output_fields["k8s.ns.name"],
      commande: .output_fields["proc.cmdline"],
      utilisateur: .output_fields["user.name"],
      mitre: .tags
    }'
```

Résultat attendu :
```json
{
  "heure": "11:35:42",
  "priorite": "Warning",
  "regle": "Write below binary dir",
  "pod": "falco-test",
  "namespace": "default",
  "commande": "touch /bin/backdoor",
  "utilisateur": "root",
  "mitre": ["T1543", "container", "mitre_persistence"]
}
```

> Le tag MITRE `T1543` = "Create or Modify System Process" — persistence. Falco mappe ses règles sur le framework MITRE ATT&CK, permettant une intégration directe avec les SIEM et les runbooks SOC.

---

## Nettoyage

```bash
kubectl delete pod falco-test --ignore-not-found
helm uninstall falco -n falco
kubectl delete namespace falco --ignore-not-found
helm repo remove falcosecurity
```

---

## Points clés

- Falco surveille les **syscalls kernel** — un container compromis ne peut pas se cacher
- `grep -v "Contact K8S API Server"` filtre le bruit normal — indispensable pour voir les vraies alertes
- `-c falco` est obligatoire dans `kubectl logs` — sans lui le message `Defaulted container` masque la sortie
- Les alertes apparaissent dans les **10 à 15 secondes** après l'action — attendre avant de conclure à une absence de détection
- L'accès à `169.254.169.254` (IMDS AWS) depuis un pod = vol de credentials IAM imminent
- `sort | uniq -c | sort -rn` sur le champ `.rule` donne le profil d'attaque complet d'un pod
- Chaque règle Falco est mappée sur **MITRE ATT&CK** — intégration directe avec les SIEM et runbooks SOC
