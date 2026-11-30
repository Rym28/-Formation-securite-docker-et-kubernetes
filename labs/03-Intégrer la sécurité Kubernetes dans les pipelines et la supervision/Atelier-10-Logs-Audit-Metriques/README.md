# Atelier 10 — Centraliser les logs, l'audit et les métriques

> **Module 4** · **Objectifs 3 et 4** · **Jour 3** · **≈ 80 min**

**À la fin, tu sauras :**

- centraliser les logs des pods et les événements du cluster dans Loki, et y retrouver les traces d'un attaquant ;
- activer les audit logs de l'API server et savoir **qui** a lu un Secret, sans jamais en écrire la valeur ;
- collecter les métriques de l'application et écrire des alertes de sécurité, puis les déclencher.

**La règle :** les traces quittent le pod (hors de portée de l'attaquant), et chaque alerte se prouve en rejouant l'attaque qu'elle doit détecter.

**Point de départ :** la version **d'origine** de campus-app est déployée (backend en root, Actuator bavard, API sans authentification). Personne ne regarde ce qui s'y passe.

> **🖥️ Où taper les commandes ?**
> Sur **ton poste**, le cluster étant piloté à distance. Les fonctions de `env` (`logql`, `promql`, `alertes`…) sont les mêmes en PowerShell et en Bash. Les commandes de l'exercice 3 se lancent **sur le nœud `k8s-control`**, dans un shell de débogage (comme à l'atelier 06).

---

## Étape 0 — Préparer l'environnement (≈ 5 min)

**Windows (PowerShell)**

```powershell
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
$env:KUBECONFIG = "$PWD\labs\00-Installation-Cluster\terraform\kubeconfig.yaml"
# Aller dans le dossier de l'atelier
cd "labs\03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision\Atelier-10-Logs-Audit-Metriques"
# Vérifier les outils et préparer les dépôts Helm
.\scripts\starter\01-installer-prerequis.ps1
# Préparer ~/campus-app et déployer campus-app d'origine
.\scripts\starter\02-preparer-environnement.ps1
# Charger les fonctions (campus_pf, logql, promql, alertes…)
. .\scripts\starter\env.ps1
```

**Linux / macOS (Bash)**

```bash
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
export KUBECONFIG=$PWD/labs/00-Installation-Cluster/terraform/kubeconfig.yaml
# Aller dans le dossier de l'atelier
cd "labs/03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision/Atelier-10-Logs-Audit-Metriques"
# Vérifier les outils et préparer les dépôts Helm
bash scripts/starter/01-installer-prerequis.sh
# Préparer ~/campus-app et déployer campus-app d'origine
bash scripts/starter/02-preparer-environnement.sh
# Charger les fonctions (campus_pf, logql, promql, alertes…)
source scripts/starter/env.sh
```

Ouvre l'application par port-forward (l'attaquant passera par là) :

```bash
# Accès à l'application sur http://localhost:8080
campus_pf
```

**Résultat attendu :** 5 pods `Running`, `==> Environnement prêt pour l'atelier 10`, puis `frontend: 200  api: 200`.

Ouvre `~/campus-app` dans **VS Code**. Les fichiers de l'atelier sont dans `securite/module4/` : `outils.ps1` / `outils.sh` (les fonctions), `loki-values.yaml`, `event-exporter.yaml`, `audit/policy.yaml`, `kps-values.yaml`, `campus-servicemonitor.yaml`, `campus-alertes.yaml`.

> **❓ À toi de répondre**
> Ouvre `securite/module4/outils.ps1` (ou `outils.sh`). Que fait `logql` ? Quelle API appelle-t-il, et quelle fenêtre de temps interroge-t-il ?

<details>
<summary><strong>Repartir de zéro</strong></summary>

Relance `02-preparer-environnement` : il retire Loki, kube-prometheus-stack et Falco, et redéploie campus-app d'origine. L'audit de l'API server, s'il est déjà actif, est conservé.

</details>

---

## Exercice 1 — Centraliser les logs des pods (≈ 20 min)

Promtail (un DaemonSet) lit `/var/log/pods/` sur chaque nœud et pousse vers Loki, sans modifier les applications. Un attaquant qui supprime son pod n'efface plus ses traces.

### Étape 1 — Installer Loki

Ouvre `securite/module4/loki-values.yaml`.

> **❓ À toi de répondre**
> 1. Pourquoi Grafana est-il désactivé ici ? Pourquoi `isDefault: false` ?
> 2. Pourquoi des `requests` et `limits` sur Loki et Promtail ?

Installe Loki, puis ouvre son accès par port-forward. Loki reste en `ClusterIP` : en NodePort, il serait publié sur l'IP publique des nœuds, sans authentification.

```bash
# Installer Loki et Promtail (chart loki-stack 2.10.2)
helm install loki grafana/loki-stack --version 2.10.2 --namespace monitoring --create-namespace -f $HOME/campus-app/securite/module4/loki-values.yaml --wait --timeout 5m
# Un loki-0 et un loki-promtail par nœud
kubectl get pods -n monitoring
# Ouvrir l'accès à Loki (attendu : ready)
pf_loki
```

> **💡 `loki-stack` n'est plus maintenu** : il reste ici pour sa simplicité. En production, on déploie le chart `loki` avec Grafana Alloy.

> **❓ À toi de répondre**
> 1. Promtail lit `/var/log/pods/` sur chaque nœud. Quel accès au nœud cela lui donne-t-il ? Pourquoi est-ce une cible intéressante ?
> 2. Un attaquant inonde un pod de logs pour noyer ses traces, alors que Loki est plafonné à 768 Mi. Que se passe-t-il ?

### Étape 2 — Repérer une reconnaissance et un abus dans les logs

Joue d'abord l'attaquant, depuis l'extérieur, à travers le frontend. Sonde les points d'entrée d'Actuator :

```bash
# Code HTTP de chaque chemin d'Actuator
code_http /actuator/health
code_http /actuator/info
code_http /actuator/metrics
code_http /actuator/env
code_http /actuator/heapdump
# Ce que révèle la santé détaillée
curl -s http://localhost:8080/actuator/health | jq '.components.db'
```

**Résultat attendu :** `health`, `info` et `metrics` répondent `200`, `env` et `heapdump` `404` ; `health` révèle le moteur de base (`PostgreSQL`).

L'API n'a aucune authentification. Ferme une offre de stage comme n'importe quel visiteur, puis rouvre-la (les corps JSON sont dans `securite/module4/requetes-http/`) :

**Windows (PowerShell)**

```powershell
# Identifiant de la première offre
$OFFRE = curl -s http://localhost:8080/api/internships | jq '.[0].id'
```

**Linux / macOS (Bash)**

```bash
# Identifiant de la première offre
OFFRE=$(curl -s http://localhost:8080/api/internships | jq '.[0].id')
```

```bash
# Fermer l'offre, sans aucune authentification
curl -s -X PATCH "http://localhost:8080/api/internships/${OFFRE}/status" -H 'Content-Type: application/json' --data-binary "@$HOME/campus-app/securite/module4/requetes-http/fermer-offre.json"
# La rouvrir
curl -s -X PATCH "http://localhost:8080/api/internships/${OFFRE}/status" -H 'Content-Type: application/json' --data-binary "@$HOME/campus-app/securite/module4/requetes-http/rouvrir-offre.json"
# Envoyer une candidature invalide (attendu : 400)
curl -s -w " => %{http_code}\n" -X POST http://localhost:8080/api/applications -H 'Content-Type: application/json' -d '{}'
```

Passe côté défense. Attends 10 secondes que Promtail pousse les lignes, puis interroge Loki (fenêtre de 15 minutes) :

```bash
# Accès à Actuator dans les logs du frontend (20 lignes au plus)
logql '{namespace="campus", container="frontend"} |= "/actuator"' 15 20
# Le PATCH qui a fermé l'offre
logql '{namespace="campus", container="frontend"} |= "PATCH /api/internships"' 15
# Les avertissements du backend
logql '{namespace="campus", container="backend"} |= "WARN"' 15 10
```

**Résultat attendu :** les lignes d'accès NGINX (`"GET /actuator/env HTTP/1.1" 404 …`, `"PATCH /api/internships/1/status HTTP/1.1" 200 …`) et l'avertissement Spring `MethodArgumentNotValidException`.

Transforme ces lignes en chiffres : le parseur `pattern` découpe la ligne NGINX, puis on compte par code HTTP :

```bash
# Nombre de requêtes du frontend par code HTTP, sur 15 minutes
logql_count 'sum by (status) (count_over_time({namespace="campus", container="frontend"} | pattern `<ip> - <_> [<_>] "<method> <uri> <_>" <status> <_>` [15m]))'
```

**Résultat attendu :** une ligne par code (`{"status":"404"} => 2`, `{"status":"400"} => 1`…). Un pic de `404` sur `/actuator/*` est la signature d'un scanner.

> **❓ À toi de répondre**
> 1. Le `PATCH` a répondu `200`. Qu'est-ce qui le distingue d'une action légitime dans le log… et que manque-t-il pour savoir **qui** l'a fait ?
> 2. Loki n'indexe que les labels. Quel prix paies-tu quand tu filtres avec `|= "PATCH"` ?

<details>
<summary><strong>💡 Indice : <code>logql</code> ne renvoie rien</strong></summary>

Le port-forward Loki tourne-t-il (`pf_loki` doit répondre `ready`) ? As-tu chargé `env` dans ce terminal ? Élargis la fenêtre (`60` minutes) : Promtail met quelques secondes à pousser.

</details>

---

## Exercice 2 — Centraliser les événements du cluster (≈ 10 min)

Les événements Kubernetes disent **pourquoi** le cluster a agi, mais disparaissent au bout d'une heure.

Provoque un événement suspect : quelqu'un tente de lancer dans `campus` une image qui n'existe pas (faute de frappe ou typosquatting) :

```bash
# Lancer un pod avec une image au nom presque correct
kubectl run campus-image-inconnue -n campus --image=regaieg/campus:backend-9.9.9-inexistant --restart=Never
```

Attends 20 secondes, puis :

```bash
# Les événements d'avertissement de campus
kubectl events -n campus --types=Warning
```

**Résultat attendu :** `Failed` / `ErrImagePull` / `BackOff` sur `pod/campus-image-inconnue`.

> **❓ À toi de répondre**
> Pourquoi un `ErrImagePull` sur une image au nom presque correct est-il un signal de **sécurité** ?

Ouvre `securite/module4/event-exporter.yaml` : il déploie un collecteur qui écrit les événements sur sa sortie standard, que Promtail collectera.

> **❓ À toi de répondre**
> Le manifest officiel d'event-exporter donne `get/list/watch` sur `*/*`. Que donne celui-ci ? Que fait `omitLookup: true` ?

Déploie-le, puis vérifie qu'il ne peut pas lire les Secrets :

```bash
# Valider puis déployer le collecteur d'événements
kubectl apply --dry-run=server -f $HOME/campus-app/securite/module4/event-exporter.yaml
kubectl apply -f $HOME/campus-app/securite/module4/event-exporter.yaml
kubectl rollout status deploy/event-exporter -n monitoring
# Peut-il lire les Secrets ? (attendu : no)
kubectl auth can-i list secrets --as=system:serviceaccount:monitoring:event-exporter -A
# Peut-il suivre les événements ? (attendu : yes)
kubectl auth can-i watch events --as=system:serviceaccount:monitoring:event-exporter -A
```

Recrée l'événement (l'exporter ignore les événements de plus de 60 s) :

```bash
# Supprimer puis recréer le pod à l'image inconnue
kubectl delete pod campus-image-inconnue -n campus
kubectl run campus-image-inconnue -n campus --image=regaieg/campus:backend-9.9.9-inexistant --restart=Never
```

Attends 30 secondes, retrouve l'événement dans Loki, puis supprime le pod :

```bash
# Événements d'avertissement de campus, conservés dans Loki
logql '{namespace="monitoring", container="event-exporter"} | json | involvedObject_namespace="campus" | type="Warning" | line_format "{{.reason}} {{.involvedObject_name}} : {{.message}}"' 10 10
# Supprimer le pod de test
kubectl delete pod campus-image-inconnue -n campus
```

**Résultat attendu :** `Failed campus-image-inconnue : Failed to pull image "regaieg/campus:backend-9.9.9-inexistant"…`.

> **❓ À toi de répondre**
> Le collecteur est lui-même une cible : que ferait un attaquant qui le compromet, avec le manifest officiel, puis avec le tien ?

---

## Exercice 3 — Activer et exploiter les audit logs de l'API server (≈ 15 min)

Les logs disent **quoi**, l'audit dit **qui** : utilisateur, verbe, ressource, adresse, code retour. On veut savoir qui a lu un Secret, jamais écrire sa valeur dans un journal.

### Étape 1 — Inspecter la politique d'audit

Ouvre `securite/module4/audit/policy.yaml`. Les règles sont évaluées dans l'ordre, et **la première qui correspond s'applique**.

> **❓ À toi de répondre**
> 1. Quel bruit les deux premières règles éliminent-elles ?
> 2. Pourquoi `Metadata` et pas `RequestResponse` pour les Secrets ? Que deviendrait le journal d'audit lui-même ?

### Étape 2 — Activer l'audit sur le control plane

L'API server de kubeadm est un **pod statique** : le kubelet le recrée dès que son manifest change. Ouvre un shell sur `k8s-control` :

```bash
# Ouvrir un shell root sur le nœud k8s-control
kubectl debug node/k8s-control -it --profile=sysadmin --image=ubuntu:24.04 -- chroot /host bash
```

Dans ce shell, crée les dossiers, puis la politique. Colle **tout le bloc** d'un coup (le contenu est celui de `audit/policy.yaml`) :

```bash
# Dossiers de la politique et du journal
mkdir -p /etc/kubernetes/audit /var/log/kubernetes/audit
# Écrire la politique d'audit
cat > /etc/kubernetes/audit/policy.yaml <<'EOF'
apiVersion: audit.k8s.io/v1
kind: Policy
omitStages:
  - RequestReceived
rules:
  - level: None
    userGroups: ["system:nodes"]
  - level: None
    users: ["system:kube-controller-manager", "system:kube-scheduler", "system:apiserver"]
  - level: Metadata
    resources:
      - group: ""
        resources: ["secrets", "serviceaccounts/token"]
  - level: Metadata
    resources:
      - group: ""
        resources: ["pods/exec", "pods/attach", "pods/portforward"]
  - level: RequestResponse
    verbs: ["create", "update", "patch", "delete"]
    resources:
      - group: "rbac.authorization.k8s.io"
        resources: ["roles", "rolebindings", "clusterroles", "clusterrolebindings"]
  - level: Request
    verbs: ["create"]
    resources:
      - group: ""
        resources: ["pods"]
  - level: None
EOF
```

Prépare ensuite le manifest modifié **à part**, dans `/tmp` : 5 options `--audit-…`, 2 montages et 2 volumes. La sauvegarde, hors de `/etc/kubernetes/manifests/`, n'est faite qu'une fois :

```bash
# Chemin du manifest de l'API server
M=/etc/kubernetes/manifests/kube-apiserver.yaml
# Sauvegarde (une seule fois), hors du dossier des manifests
test -f /root/kube-apiserver.yaml.avant-audit || cp $M /root/kube-apiserver.yaml.avant-audit
# Copie de travail
cp $M /tmp/kube-apiserver.yaml
# Options d'audit, sauf si elles sont déjà là
grep -q audit-policy-file /tmp/kube-apiserver.yaml || sed -i '/^    - kube-apiserver$/a\    - --audit-policy-file=/etc/kubernetes/audit/policy.yaml\n    - --audit-log-path=/var/log/kubernetes/audit/audit.log\n    - --audit-log-maxage=7\n    - --audit-log-maxbackup=3\n    - --audit-log-maxsize=50' /tmp/kube-apiserver.yaml
# Montages de la politique et du journal
grep -q 'name: audit-policy' /tmp/kube-apiserver.yaml || sed -i '/^    volumeMounts:$/a\    - mountPath: /etc/kubernetes/audit\n      name: audit-policy\n      readOnly: true\n    - mountPath: /var/log/kubernetes/audit\n      name: audit-log' /tmp/kube-apiserver.yaml
# Volumes correspondants sur le nœud
grep -q 'path: /var/log/kubernetes/audit' /tmp/kube-apiserver.yaml || sed -i '/^  volumes:$/a\  - hostPath:\n      path: /etc/kubernetes/audit\n      type: DirectoryOrCreate\n    name: audit-policy\n  - hostPath:\n      path: /var/log/kubernetes/audit\n      type: DirectoryOrCreate\n    name: audit-log' /tmp/kube-apiserver.yaml
# Vérifier : 5 options --audit, 2 montages, 2 volumes
grep -n audit /tmp/kube-apiserver.yaml
```

**Résultat attendu :** 5 lignes `--audit-…`, 2 `mountPath` et 2 `path` contenant `audit`. Sinon, **ne copie pas** : appelle le formateur.

Mets le manifest en place. L'API server redémarre, et **ton shell se coupe** : c'est normal.

```bash
# Remplacer le manifest : l'API server redémarre avec l'audit
cp /tmp/kube-apiserver.yaml /etc/kubernetes/manifests/kube-apiserver.yaml
```

Sur ton poste, attends le retour de l'API server (30 à 90 s) :

**Windows (PowerShell)**

```powershell
# Attendre que l'API server réponde de nouveau
while (-not (kubectl get --raw=/readyz 2>$null)) { 'API server en redémarrage…'; Start-Sleep 5 }
```

**Linux / macOS (Bash)**

```bash
# Attendre que l'API server réponde de nouveau
until kubectl get --raw=/readyz >/dev/null 2>&1; do echo "API server en redémarrage…"; sleep 5; done
```

> **⚠️ L'API server ne revient pas après 3 minutes ?** `kubectl` ne répond plus, ni le shell de nœud : passe par SSH, depuis la racine du dépôt de formation (même commande en PowerShell et en Bash) : `ssh -i labs/00-Installation-Cluster/terraform/labsuser.pem ubuntu@$CTRL_IP 'sudo cp /root/kube-apiserver.yaml.avant-audit /etc/kubernetes/manifests/kube-apiserver.yaml'`, puis préviens le formateur.

### Étape 3 — Retrouver qui a lu le Secret de la base

Sur ton poste, lis le Secret comme un administrateur, puis tente la même lecture avec l'identité du ServiceAccount `default` de `campus`, comme le ferait un attaquant qui a volé son jeton :

```bash
# Lecture par l'administrateur (attendu : le mot de passe)
kubectl get secret campus-postgres-secret -n campus -o go-template='{{.data.POSTGRES_PASSWORD | base64decode}}'
# Lecture avec l'identité du ServiceAccount default (attendu : Forbidden)
kubectl get secret campus-postgres-secret -n campus --as=system:serviceaccount:campus:default
```

Ouvre un nouveau shell sur `k8s-control`, puis retrouve les deux lectures dans le journal :

```bash
# Ouvrir un shell root sur le nœud k8s-control
kubectl debug node/k8s-control -it --profile=sysadmin --image=ubuntu:24.04 -- chroot /host bash
```

```bash
# Installer jq sur le nœud (une seule fois)
apt-get install -y -qq jq
# Lectures de campus-postgres-secret : quand, qui, en tant que qui, d'où, code retour
grep '"campus-postgres-secret"' /var/log/kubernetes/audit/audit.log | jq -c 'select(.verb=="get") | {quand: .requestReceivedTimestamp, qui: .user.username, en_tant_que: .impersonatedUser.username, depuis: .sourceIPs[0], code: .responseStatus.code}' | tail -5
# La valeur du Secret a-t-elle fuité dans le journal ? (attendu : 0)
grep -c POSTGRES_PASSWORD /var/log/kubernetes/audit/audit.log
```

**Résultat attendu :** une ligne `"qui":"kubernetes-admin" … "code":200`, une ligne `"en_tant_que":"system:serviceaccount:campus:default" … "code":403`, puis `0`.

**Garde ce shell ouvert** : tu y reviendras à l'exercice 4.

> **❓ À toi de répondre**
> 1. Le journal reste sur le disque de `k8s-control`. Que pourrait en faire un attaquant devenu administrateur ?
> 2. Dans une vraie attaque avec un jeton volé, quel champ porterait l'identité du ServiceAccount ?

---

## Exercice 4 — Superviser les métriques et alerter (≈ 30 min)

Les logs disent **quoi**, les métriques disent **combien** et **depuis quand**. Une alerte transforme ce signal en action.

### Étape 1 — Installer kube-prometheus-stack

Ouvre `securite/module4/kps-values.yaml`.

> **❓ À toi de répondre**
> Pourquoi désactiver `kubeControllerManager`, `kubeScheduler`, `kubeEtcd` et `kubeProxy` sur ce cluster kubeadm ?

Installe la pile avec un mot de passe Grafana aléatoire, qui n'apparaît dans aucun fichier :

**Windows (PowerShell)**

```powershell
# Mot de passe aléatoire de 24 caractères pour Grafana
$MDP = -join ((48..57) + (65..90) + (97..122) | Get-Random -Count 24 | ForEach-Object { [char]$_ })
```

**Linux / macOS (Bash)**

```bash
# Mot de passe aléatoire pour Grafana
MDP=$(head -c 18 /dev/urandom | base64 | tr -d '/+=')
```

```bash
# Installer kube-prometheus-stack 92.14.1 (quelques minutes)
helm install kube-prometheus-stack prometheus-community/kube-prometheus-stack --version 92.14.1 --namespace monitoring -f $HOME/campus-app/securite/module4/kps-values.yaml --set grafana.adminPassword=$MDP --wait --timeout 10m
# Les composants de la pile
kubectl get pods -n monitoring
# Ouvrir l'accès à Prometheus
pf_prometheus
# L'API server est-il supervisé ? (attendu : => 1)
promql 'up{job="apiserver"}'
```

> Pour l'interface Grafana (facultatif) : `mdp_grafana` affiche le mot de passe, puis `kubectl port-forward -n monitoring svc/kube-prometheus-stack-grafana 3000:80` et <http://localhost:3000>.

### Étape 2 — Collecter les métriques de campus-backend

Ouvre `securite/module4/campus-servicemonitor.yaml` : il demande à Prometheus de lire `/actuator/prometheus` sur le Service du backend.

```bash
# Valider puis créer le ServiceMonitor
kubectl apply --dry-run=server -f $HOME/campus-app/securite/module4/campus-servicemonitor.yaml
kubectl apply -f $HOME/campus-app/securite/module4/campus-servicemonitor.yaml
```

Attends 45 secondes, puis :

```bash
# Les deux répliques du backend sont-elles collectées ? (attendu : deux lignes => 1)
promql 'up{namespace="campus"}'
# Une métrique métier : offres publiées
promql 'campus_published_offers'
```

> **❓ À toi de répondre**
> Aucune NetworkPolicy ne protège `campus` aujourd'hui. Que se passera-t-il à l'atelier 11, avec le chart durci, si la règle `backend-depuis-monitoring` de l'atelier 09 manque ?

### Étape 3 — Écrire les règles d'alerte de sécurité

| Alerte | Ce qu'elle détecte | Signal |
| :--- | :--- | :--- |
| `CampusRafaleErreursHTTP` | Scan de chemins, fuzzing, force brute | Taux de 4xx/5xx du backend |
| `CampusRedemarragesConteneur` | Crash provoqué, conteneur tué | Redémarrages d'un conteneur campus |
| `ClusterRefusAPIServer` | Jeton volé qui sonde ses droits | Taux de 403 de l'API server |

Ouvre `securite/module4/campus-alertes.yaml`.

> **❓ À toi de répondre**
> Pour chaque règle, repère l'expression (`expr`), la durée (`for`) et la sévérité. Laquelle réveillerait quelqu'un la nuit ?

Applique-les, puis vérifie qu'elles sont chargées :

```bash
# Valider puis créer les règles d'alerte
kubectl apply --dry-run=server -f $HOME/campus-app/securite/module4/campus-alertes.yaml
kubectl apply -f $HOME/campus-app/securite/module4/campus-alertes.yaml
```

Attends 30 secondes, puis :

```bash
# État des 3 règles (attendu : ok)
regles_campus
```

### Étape 4 — Déclencher les alertes et les observer

**Rafale d'erreurs** : simule un scanner qui teste des chemins pendant 90 secondes, puis regarde les taux par code :

```bash
# Scanner de chemins pendant 90 s (404 et 400)
attaque_rafale 90
# Taux de requêtes du backend par code HTTP
promql 'sum by (status) (rate(http_server_requests_seconds_count{namespace="campus"}[2m]))'
```

**Énumération RBAC** : simule un jeton volé qui sonde 30 fois les Secrets de `kube-system` :

**Windows (PowerShell)**

```powershell
# 30 tentatives refusées avec l'identité du ServiceAccount default de campus
1..30 | ForEach-Object { kubectl get secrets -n kube-system --as=system:serviceaccount:campus:default *> $null }
```

**Linux / macOS (Bash)**

```bash
# 30 tentatives refusées avec l'identité du ServiceAccount default de campus
for i in $(seq 1 30); do kubectl get secrets -n kube-system --as=system:serviceaccount:campus:default >/dev/null 2>&1; done
```

**Redémarrages** : tue deux fois le processus Java (PID 1) du **même** pod backend :

**Windows (PowerShell)**

```powershell
# Choisir un pod backend
$POD = kubectl get pod -n campus -l app.kubernetes.io/name=campus-backend -o jsonpath='{.items[0].metadata.name}'
```

**Linux / macOS (Bash)**

```bash
# Choisir un pod backend
POD=$(kubectl get pod -n campus -l app.kubernetes.io/name=campus-backend -o jsonpath='{.items[0].metadata.name}')
```

```bash
# Premier arrêt du processus Java
kubectl exec -n campus $POD -- sh -c 'kill 1'
```

Attends 75 secondes que le pod redevienne prêt (`1/1`), puis :

```bash
# Second arrêt
kubectl exec -n campus $POD -- sh -c 'kill 1'
# RESTARTS doit valoir 2
kubectl get pod -n campus $POD
```

Consulte enfin les alertes, dans Prometheus puis dans Alertmanager :

```bash
# Alertes campus et cluster dans Prometheus (attendu : firing)
alertes
# Ouvrir l'accès à Alertmanager
pf_alertmanager
# Les mêmes alertes vues par Alertmanager (attendu : active)
alertes_am
```

**Résultat attendu :** les 3 alertes en `firing` (`CampusRafaleErreursHTTP` peut rester `pending` pendant sa minute de `for`), puis `active` dans Alertmanager.

> **❓ À toi de répondre**
> Les 30 refus 403 apparaissent-ils ailleurs que dans Prometheus ? Retrouve-les, puis explique ce qu'apporte chaque source.

<details>
<summary><strong>💡 Indice : alerte et enquête</strong></summary>

Dans ton shell sur `k8s-control`, adapte la commande `grep … | jq` de l'exercice 3 pour filtrer les réponses `403` sur la ressource `secrets`. Laquelle des deux sources te réveille, laquelle te dit **qui** a agi ?

</details>

<details>
<summary><strong>💡 Indice : <code>RESTARTS</code> reste à 0 ou 1</strong></summary>

Le second `kill 1` doit viser le **même** pod, une fois redémarré (`kubectl get pod -n campus $POD` à `1/1`).

</details>

---

## Points clés

- Les logs quittent les pods : Promtail et Loki les conservent hors de portée de l'attaquant, et LogQL les transforme en chiffres.
- Les événements expirent au bout d'une heure : un collecteur les conserve, avec un ClusterRole limité aux `events`.
- L'audit de l'API server se règle au niveau `Metadata` pour les Secrets : on sait qui a lu quoi, sans écrire la valeur.
- Une métrique donne l'**alerte**, l'audit donne l'**enquête**. Une alerte se teste en rejouant l'attaque.

## Critères de validation

- [ ] Loki renvoie les lignes `PATCH /api/internships`, et le décompte par code contient `{"status":"404"}`.
- [ ] L'événement `Failed … campus-image-inconnue` est retrouvé dans Loki, et event-exporter ne peut pas lister les Secrets.
- [ ] L'audit log contient la lecture `200` et la tentative `403` sur `campus-postgres-secret`, et `grep -c POSTGRES_PASSWORD` renvoie `0`.
- [ ] `promql 'up{namespace="campus"}'` renvoie deux cibles à `1`.
- [ ] `alertes` montre les 3 alertes en `firing`.

## Et après ?

À l'atelier 11, Falco observera les **appels système** de chaque nœud et enverra ses alertes dans ce même Loki : tu rejoueras l'attaque de l'intérieur, déploieras le chart durci, puis automatiseras la chaîne. Son starter réinstalle au besoin tout ce qui est utile : laisse Loki, kube-prometheus-stack et l'audit en place.

<details>
<summary><strong>Nettoyage complet (si tu t'arrêtes ici)</strong></summary>

Sur `k8s-control` (shell de débogage), restaure le manifest d'origine : l'audit s'arrête et ton shell se coupe.

```bash
# Restaurer le manifest d'avant l'audit
cp /root/kube-apiserver.yaml.avant-audit /etc/kubernetes/manifests/kube-apiserver.yaml
```

Puis, sur ton poste :

```bash
# Supprimer les règles, le ServiceMonitor et le collecteur
kubectl delete -f $HOME/campus-app/securite/module4/campus-alertes.yaml --ignore-not-found
kubectl delete -f $HOME/campus-app/securite/module4/campus-servicemonitor.yaml --ignore-not-found
kubectl delete -f $HOME/campus-app/securite/module4/event-exporter.yaml --ignore-not-found
# Désinstaller la supervision et campus-app
helm uninstall kube-prometheus-stack -n monitoring
helm uninstall loki -n monitoring
helm uninstall campus -n campus
kubectl delete ns monitoring campus --ignore-not-found
```

</details>
