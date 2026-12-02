# Atelier 10 — Centraliser les logs, l'audit et les métriques

**Objectifs pédagogiques**

- centraliser les logs des pods et les événements du cluster dans Loki, et y retrouver les traces d'un attaquant ;
- activer les audit logs de l'API server et savoir **qui** a lu un Secret, sans jamais en écrire la valeur ;
- collecter les métriques de l'application et écrire des alertes de sécurité, puis les déclencher.

**La règle :** les traces quittent le pod (hors de portée de l'attaquant), et chaque alerte se prouve en rejouant l'attaque qu'elle doit détecter.

**Point de départ :** la version **d'origine** de campus-app est déployée (backend en root, Actuator bavard, API sans authentification). Personne ne regarde ce qui s'y passe.

> **🖥️ Où taper les commandes ?**
> Sur **ton poste**, le cluster étant piloté à distance. Les fonctions de `env` (`logql`, `promql`, `alertes`…) sont les mêmes en PowerShell et en Bash. Les commandes de l'exercice 3 se lancent **sur le nœud `k8s-control`**, dans un shell de débogage (comme à l'atelier 06).

---

## Étape 0 — Préparer l'environnement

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

▶️ **À faire :** ouvre l'accès à l'application par port-forward (l'attaquant passera par là) :

```bash
# Accès à l'application sur http://localhost:8080
campus_pf
```

<details>
<summary>🔧 Ce que fait <code>campus_pf</code></summary>

```bash
# Ouvrir un tunnel du port 8080 du poste vers le Service campus-frontend (namespace campus), en arrière-plan
kubectl port-forward svc/campus-frontend 8080:8080 -n campus &
# Laisser au tunnel le temps de s'ouvrir (la fonction attend jusqu'à 15 s qu'il réponde)
sleep 3
# Code HTTP de la page d'accueil, servie par le frontend
curl -s -o /dev/null -w "frontend: %{http_code}  " http://localhost:8080/
# Code HTTP de l'API, relayée par le frontend vers le backend
curl -s -o /dev/null -w "api: %{http_code}\n" http://localhost:8080/api/departments
```

</details>

**Résultat attendu :** 5 pods `Running`, `==> Environnement prêt pour l'atelier 10`, puis `frontend: 200  api: 200`.

▶️ **À faire :** ouvre `~/campus-app` dans **VS Code**. Les fichiers de l'atelier sont dans `securite/module4/` : `outils.ps1` / `outils.sh` (les fonctions), `loki-values.yaml`, `event-exporter.yaml`, `audit/policy.yaml`, `kps-values.yaml`, `campus-servicemonitor.yaml`, `campus-alertes.yaml`.

▶️ **À faire :** ouvre `securite/module4/outils.ps1` (ou `outils.sh`) dans VS Code et repère la fonction `logql`.

<details>
<summary><strong>Repartir de zéro</strong></summary>

Relance `02-preparer-environnement` : il retire Loki, kube-prometheus-stack et Falco, et redéploie campus-app d'origine. L'audit de l'API server, s'il est déjà actif, est conservé.

</details>

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **🕵️ Enquête** *(étape 0)* — ouvre `securite/module4/outils.ps1` (ou `outils.sh`). Que fait `logql` ? Quelle API appelle-t-il, et quelle fenêtre de temps interroge-t-il ?

</details>

---

## Exercice 1 — Centraliser les logs des pods

Promtail (un DaemonSet) lit `/var/log/pods/` sur chaque nœud et pousse vers Loki, sans modifier les applications. Un attaquant qui supprime son pod n'efface plus ses traces.

### Étape 1 — Installer Loki

▶️ **À faire :** ouvre `securite/module4/loki-values.yaml`.

▶️ **À faire :** installe Loki, puis ouvre son accès par port-forward. Loki reste en `ClusterIP` : en NodePort, il serait publié sur l'IP publique des nœuds, sans authentification.

```bash
# Installer Loki et Promtail (chart loki-stack 2.10.2)
helm install loki grafana/loki-stack --version 2.10.2 --namespace monitoring --create-namespace -f $HOME/campus-app/securite/module4/loki-values.yaml --wait --timeout 5m
# Un loki-0 et un loki-promtail par nœud
kubectl get pods -n monitoring
# Ouvrir l'accès à Loki (attendu : ready)
pf_loki
```

<details>
<summary>🔧 Ce que fait <code>pf_loki</code></summary>

```bash
# Ouvrir un tunnel du port 3100 du poste vers le Service loki (namespace monitoring), en arrière-plan
kubectl port-forward -n monitoring svc/loki 3100:3100 &
# Laisser au tunnel le temps de s'ouvrir
sleep 3
# Loki est-il prêt à répondre ? (affiche ready)
curl -s http://localhost:3100/ready
```

</details>

> **💡 `loki-stack` n'est plus maintenu** : il reste ici pour sa simplicité. En production, on déploie le chart `loki` avec Grafana Alloy.

> **⭐ 🎭 Dans la peau de l'attaquant**
> 1. Promtail lit `/var/log/pods/` sur chaque nœud. Quel accès au nœud cela lui donne-t-il ? Pourquoi est-ce pour toi une cible intéressante ?
> 2. Tu inondes un pod de logs pour noyer tes traces, alors que Loki est plafonné à 768 Mi. Que se passe-t-il ?

### Étape 2 — Repérer une reconnaissance et un abus dans les logs

▶️ **À faire :** joue d'abord l'attaquant, depuis l'extérieur, à travers le frontend : teste un à un les points d'entrée d'Actuator.

> **🔮 Ton pari** — sur ces cinq chemins d'Actuator, combien vont répondre `200` ?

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

<details>
<summary>🔧 Ce que fait <code>code_http</code></summary>

```bash
# Demander le chemin au frontend (port-forward 8080), jeter le corps et n'afficher que le code HTTP
curl -s -o /dev/null -w '%{http_code}' http://localhost:8080/actuator/health
```

</details>

**Résultat attendu :** `health`, `info` et `metrics` répondent `200`, `env` et `heapdump` `404` ; `health` révèle le moteur de base (`PostgreSQL`).

L'API n'a aucune authentification.

▶️ **À faire :** ferme une offre de stage comme n'importe quel visiteur, puis rouvre-la (les corps JSON sont dans `securite/module4/requetes-http/`) :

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

▶️ **À faire :** passe côté défense : attends 10 secondes que Promtail pousse les lignes, puis interroge Loki (fenêtre de 15 minutes) :

```bash
# Accès à Actuator dans les logs du frontend (20 lignes au plus)
logql '{namespace="campus", container="frontend"} |= "/actuator"' 15 20
# Le PATCH qui a fermé l'offre
logql '{namespace="campus", container="frontend"} |= "PATCH /api/internships"' 15
# Les avertissements du backend
logql '{namespace="campus", container="backend"} |= "WARN"' 15 10
```

<details>
<summary>🔧 Ce que fait <code>logql</code></summary>

```bash
# Bornes de la fenêtre, en secondes : de maintenant moins 15 minutes (2e argument) à maintenant
fin=$(date +%s); debut=$(( fin - 60 * 15 ))
# API query_range de Loki (port-forward 3100) : bornes en nanosecondes (9 zéros), au plus 20 lignes (3e argument), puis « pod | ligne de log »
curl -s -G http://localhost:3100/loki/api/v1/query_range --data-urlencode 'query={namespace="campus", container="frontend"} |= "/actuator"' --data-urlencode "start=${debut}000000000" --data-urlencode "end=${fin}000000000" --data-urlencode "limit=20" --data-urlencode "direction=forward" | jq -r '.data.result[] | .stream.pod as $p | .values[] | "\($p) | \(.[1])"'
```

</details>

**Résultat attendu :** les lignes d'accès NGINX (`"GET /actuator/env HTTP/1.1" 404 …`, `"PATCH /api/internships/1/status HTTP/1.1" 200 …`) et l'avertissement Spring `MethodArgumentNotValidException`.

▶️ **À faire :** transforme ces lignes en chiffres : le parseur `pattern` découpe la ligne NGINX, puis on compte par code HTTP :

```bash
# Nombre de requêtes du frontend par code HTTP, sur 15 minutes
logql_count 'sum by (status) (count_over_time({namespace="campus", container="frontend"} | pattern `<ip> - <_> [<_>] "<method> <uri> <_>" <status> <_>` [15m]))'
```

<details>
<summary>🔧 Ce que fait <code>logql_count</code></summary>

```bash
# La requête métrique LogQL passée en argument
REQUETE='sum by (status) (count_over_time({namespace="campus", container="frontend"} | pattern `<ip> - <_> [<_>] "<method> <uri> <_>" <status> <_>` [15m]))'
# Évaluer la requête à l'instant présent (API query de Loki), puis afficher « labels => valeur »
curl -s -G http://localhost:3100/loki/api/v1/query --data-urlencode "query=$REQUETE" | jq -r '.data.result[] | "\(.metric | tostring) => \(.value[1])"'
```

</details>

**Résultat attendu :** une ligne par code (`{"status":"404"} => 2`, `{"status":"400"} => 1`…). Un pic de `404` sur `/actuator/*` est la signature d'un scanner.

> **⭐ 🕵️ Enquête** — le `PATCH` a répondu `200`. Qu'est-ce qui le distingue d'une action légitime dans le log… et que manque-t-il pour savoir **qui** l'a fait ?
>
> **⭐ ⚖️ Tu tranches** — Loki n'indexe que les labels. Quel prix paies-tu quand tu filtres avec `|= "PATCH"` ?
> A) Loki parcourt toutes les lignes des flux sélectionnés · B) chaque ligne est réindexée · C) aucun

<details>
<summary><strong>💡 Indice : <code>logql</code> ne renvoie rien</strong></summary>

Le port-forward Loki tourne-t-il (`pf_loki` doit répondre `ready`) ? As-tu chargé `env` dans ce terminal ? Élargis la fenêtre (`60` minutes) : Promtail met quelques secondes à pousser.

</details>

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)*
> 1. Pourquoi Grafana est-il désactivé ici ? Pourquoi `isDefault: false` ?
> 2. Pourquoi des `requests` et `limits` sur Loki et Promtail ?

</details>

---

## Exercice 2 — Centraliser les événements du cluster (facultatif)

> **Exercice facultatif** : fais-le si tu as le temps. La suite de l'atelier et l'atelier 11 n'en dépendent pas.

Les événements Kubernetes disent **pourquoi** le cluster a agi, mais disparaissent au bout d'une heure.

▶️ **À faire :** provoque un événement suspect : quelqu'un tente de lancer dans `campus` une image qui n'existe pas (faute de frappe ou typosquatting) :

```bash
# Lancer un pod avec une image au nom presque correct
kubectl run campus-image-inconnue -n campus --image=regaieg/campus:backend-9.9.9-inexistant --restart=Never
```

▶️ **À faire :** attends 20 secondes, puis affiche les avertissements de `campus` :

```bash
# Les événements d'avertissement de campus
kubectl events -n campus --types=Warning
```

**Résultat attendu :** `Failed` / `ErrImagePull` / `BackOff` sur `pod/campus-image-inconnue`.

▶️ **À faire :** ouvre `securite/module4/event-exporter.yaml` : il déploie un collecteur qui écrit les événements sur sa sortie standard, que Promtail collectera.

▶️ **À faire :** déploie-le, puis vérifie qu'il ne peut pas lire les Secrets :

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

▶️ **À faire :** recrée l'événement (l'exporter ignore les événements de plus de 60 s) :

```bash
# Supprimer puis recréer le pod à l'image inconnue
kubectl delete pod campus-image-inconnue -n campus
kubectl run campus-image-inconnue -n campus --image=regaieg/campus:backend-9.9.9-inexistant --restart=Never
```

▶️ **À faire :** attends 30 secondes, retrouve l'événement dans Loki, puis supprime le pod :

```bash
# Événements d'avertissement de campus, conservés dans Loki
logql '{namespace="monitoring", container="event-exporter"} | json | involvedObject_namespace="campus" | type="Warning" | line_format "{{.reason}} {{.involvedObject_name}} : {{.message}}"' 10 10
# Supprimer le pod de test
kubectl delete pod campus-image-inconnue -n campus
```

**Résultat attendu :** `Failed campus-image-inconnue : Failed to pull image "regaieg/campus:backend-9.9.9-inexistant"…`.

<details>
<summary>💬 Pour aller plus loin : 3 questions d'approfondissement</summary>

> **💥 Et si… ce n'était pas une faute de frappe ?** *(événement suspect)* Pourquoi un `ErrImagePull` sur une image au nom presque correct est-il un signal de **sécurité** ?

> **🕵️ Enquête** *(lecture de event-exporter.yaml)* — le manifest officiel d'event-exporter donne `get/list/watch` sur `*/*`. Que donne celui-ci ? Que fait `omitLookup: true` ?

> **🎭 Dans la peau de l'attaquant** *(événement retrouvé dans Loki)* — le collecteur est lui-même une cible. Tu le compromets : que fais-tu avec le manifest officiel, puis avec le tien ?

</details>

---

## Exercice 3 — Activer et exploiter les audit logs de l'API server

Les logs disent **quoi**, l'audit dit **qui** : utilisateur, verbe, ressource, adresse, code retour. On veut savoir qui a lu un Secret, jamais écrire sa valeur dans un journal.

### Étape 1 — Inspecter la politique d'audit

▶️ **À faire :** ouvre `securite/module4/audit/policy.yaml`. Les règles sont évaluées dans l'ordre, et **la première qui correspond s'applique**.

> **⭐ 🕵️ Enquête**
> 1. Quel bruit les deux premières règles éliminent-elles ?
> 2. Pourquoi `Metadata` et pas `RequestResponse` pour les Secrets ? Que deviendrait le journal d'audit lui-même ?

### Étape 2 — Activer l'audit sur le control plane

L'API server de kubeadm est un **pod statique** : le kubelet le recrée dès que son manifest change.

▶️ **À faire :** ouvre un shell sur `k8s-control` :

```bash
# Ouvrir un shell root sur le nœud k8s-control
kubectl debug node/k8s-control -it --profile=sysadmin --image=ubuntu:24.04 -- chroot /host bash
```

▶️ **À faire :** crée, dans ce shell, les dossiers, puis la politique. Colle **tout le bloc** d'un coup (le contenu est celui de `audit/policy.yaml`) :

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

▶️ **À faire :** prépare ensuite le manifest modifié **à part**, dans `/tmp` : 5 options `--audit-…`, 2 montages et 2 volumes. La sauvegarde, hors de `/etc/kubernetes/manifests/`, n'est faite qu'une fois :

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

▶️ **À faire :** mets le manifest en place. L'API server redémarre, et **ton shell se coupe** : c'est normal.

```bash
# Remplacer le manifest : l'API server redémarre avec l'audit
cp /tmp/kube-apiserver.yaml /etc/kubernetes/manifests/kube-apiserver.yaml
```

▶️ **À faire :** attends, sur ton poste, le retour de l'API server (30 à 90 s) :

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

▶️ **À faire :** lis, depuis ton poste, le Secret comme un administrateur, puis tente la même lecture avec l'identité du ServiceAccount `default` de `campus`, comme le ferait un attaquant qui a volé son jeton :

```bash
# Lecture par l'administrateur (attendu : le mot de passe)
kubectl get secret campus-postgres-secret -n campus -o go-template='{{.data.POSTGRES_PASSWORD | base64decode}}'
# Lecture avec l'identité du ServiceAccount default (attendu : Forbidden)
kubectl get secret campus-postgres-secret -n campus --as=system:serviceaccount:campus:default
```

> **🔮 Ton pari** — combien de fois le mot `POSTGRES_PASSWORD` apparaîtra-t-il dans le journal d'audit ?

▶️ **À faire :** ouvre un nouveau shell sur `k8s-control`, puis retrouve les deux lectures dans le journal :

```bash
# Ouvrir un shell root sur le nœud k8s-control
kubectl debug node/k8s-control -it --profile=sysadmin --image=ubuntu:24.04 -- chroot /host bash
```

```bash
# Installer jq sur le nœud (une seule fois)
apt-get install -y -qq jq
# Lectures de campus-postgres-secret : quand, qui, en tant que qui, d'où, code retour
grep '"campus-postgres-secret"' /var/log/kubernetes/audit/audit.log | jq -c 'select(.verb=="get") | {quand: .requestReceivedTimestamp, qui: .user.username, en_tant_que: .impersonatedUser.username, depuis: .sourceIPs[0], code: .responseStatus.code}' | tail -5
# La valeur du Secret a-t-elle fuité dans le journal ?
grep -c POSTGRES_PASSWORD /var/log/kubernetes/audit/audit.log
```

**Résultat attendu :** une ligne `"qui":"kubernetes-admin" … "code":200`, une ligne `"en_tant_que":"system:serviceaccount:campus:default" … "code":403`, puis `0`.

▶️ **À faire :** garde **ce shell ouvert** : tu y reviendras à l'exercice 4.

> **⭐ 🎭 Dans la peau de l'attaquant** — tu es devenu administrateur, et le journal reste sur le disque de `k8s-control`. Qu'en fais-tu ?

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **💥 Et si… le jeton avait vraiment été volé ?** *(étape 3)* Dans une vraie attaque, sans `--as`, quel champ porterait l'identité du ServiceAccount ?

</details>

---

## Exercice 4 — Superviser les métriques et alerter

Les logs disent **quoi**, les métriques disent **combien** et **depuis quand**. Une alerte transforme ce signal en action.

### Étape 1 — Installer kube-prometheus-stack

▶️ **À faire :** ouvre `securite/module4/kps-values.yaml`.

▶️ **À faire :** installe la pile avec un mot de passe Grafana aléatoire, qui n'apparaît dans aucun fichier :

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

<details>
<summary>🔧 Ce que fait <code>pf_prometheus</code></summary>

```bash
# Ouvrir un tunnel du port 9090 du poste vers le Service Prometheus (namespace monitoring), en arrière-plan
kubectl port-forward -n monitoring svc/kube-prometheus-stack-prometheus 9090:9090 &
```

</details>

<details>
<summary>🔧 Ce que fait <code>promql</code></summary>

```bash
# Évaluer la requête PromQL à l'instant présent (API query de Prometheus), puis afficher « labels => valeur »
curl -s -G http://localhost:9090/api/v1/query --data-urlencode 'query=up{job="apiserver"}' | jq -r '.data.result[] | "\(.metric | del(.__name__) | tostring) => \(.value[1])"'
```

</details>

> Pour l'interface Grafana (facultatif) : `mdp_grafana` affiche le mot de passe, puis `kubectl port-forward -n monitoring svc/kube-prometheus-stack-grafana 3000:80` et <http://localhost:3000>.

<details>
<summary>🔧 Ce que fait <code>mdp_grafana</code></summary>

```bash
# Lire le mot de passe administrateur dans le Secret de Grafana, puis le décoder (base64)
kubectl get secret kube-prometheus-stack-grafana -n monitoring -o jsonpath='{.data.admin-password}' | base64 --decode
```

</details>

### Étape 2 — Collecter les métriques de campus-backend

▶️ **À faire :** ouvre `securite/module4/campus-servicemonitor.yaml` (il demande à Prometheus de lire `/actuator/prometheus` sur le Service du backend), puis crée-le :

```bash
# Valider puis créer le ServiceMonitor
kubectl apply --dry-run=server -f $HOME/campus-app/securite/module4/campus-servicemonitor.yaml
kubectl apply -f $HOME/campus-app/securite/module4/campus-servicemonitor.yaml
```

▶️ **À faire :** attends 45 secondes, puis vérifie la collecte :

```bash
# Les deux répliques du backend sont-elles collectées ? (attendu : deux lignes => 1)
promql 'up{namespace="campus"}'
# Une métrique métier : offres publiées
promql 'campus_published_offers'
```

### Étape 3 — Écrire les règles d'alerte de sécurité

| Alerte | Ce qu'elle détecte | Signal |
| :--- | :--- | :--- |
| `CampusRafaleErreursHTTP` | Scan de chemins, fuzzing, force brute | Taux de 4xx/5xx du backend |
| `CampusRedemarragesConteneur` | Crash provoqué, conteneur tué | Redémarrages d'un conteneur campus |
| `ClusterRefusAPIServer` | Jeton volé qui sonde ses droits | Taux de 403 de l'API server |

▶️ **À faire :** ouvre `securite/module4/campus-alertes.yaml`.

> **⭐ 🕵️ Enquête** — pour chaque règle, repère l'expression (`expr`), la durée (`for`) et la sévérité. Laquelle réveillerait quelqu'un la nuit ?

▶️ **À faire :** applique ces règles d'alerte :

```bash
# Valider puis créer les règles d'alerte
kubectl apply --dry-run=server -f $HOME/campus-app/securite/module4/campus-alertes.yaml
kubectl apply -f $HOME/campus-app/securite/module4/campus-alertes.yaml
```

▶️ **À faire :** attends 30 secondes, puis vérifie qu'elles sont chargées :

```bash
# État des 3 règles (attendu : ok)
regles_campus
```

<details>
<summary>🔧 Ce que fait <code>regles_campus</code></summary>

```bash
# Lister les règles chargées par Prometheus, garder le groupe campus-securite, afficher « nom : santé »
curl -s http://localhost:9090/api/v1/rules | jq -r '.data.groups[] | select(.name=="campus-securite") | .rules[] | "\(.name) : \(.health)"'
```

</details>

### Étape 4 — Déclencher les alertes et les observer

▶️ **À faire :** simule un scanner qui teste des chemins pendant 90 secondes (**rafale d'erreurs**), puis regarde les taux par code :

```bash
# Scanner de chemins pendant 90 s (404 et 400)
attaque_rafale 90
# Taux de requêtes du backend par code HTTP
promql 'sum by (status) (rate(http_server_requests_seconds_count{namespace="campus"}[2m]))'
```

<details>
<summary>🔧 Ce que fait <code>attaque_rafale</code></summary>

```bash
# Heure de fin : dans 90 s (SECONDS compte les secondes écoulées dans le shell)
fin=$((SECONDS + 90))
# Jusqu'à cette heure, toutes les 0,2 s : un chemin d'administration au hasard (404), puis une candidature vide (400)
while [ $SECONDS -lt $fin ]; do curl -s -o /dev/null "http://localhost:8080/api/admin/$RANDOM"; curl -s -o /dev/null -X POST http://localhost:8080/api/applications -H 'Content-Type: application/json' -d '{}'; sleep 0.2; done
```

</details>

▶️ **À faire :** simule un jeton volé qui sonde 30 fois les Secrets de `kube-system` (**énumération RBAC**) :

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

▶️ **À faire :** tue deux fois le processus Java (PID 1) du **même** pod backend, pour provoquer des **redémarrages** :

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

▶️ **À faire :** attends 75 secondes que le pod redevienne prêt (`1/1`), puis tue-le une seconde fois :

```bash
# Second arrêt
kubectl exec -n campus $POD -- sh -c 'kill 1'
# RESTARTS doit valoir 2
kubectl get pod -n campus $POD
```

▶️ **À faire :** consulte enfin les alertes, dans Prometheus puis dans Alertmanager :

```bash
# Alertes campus et cluster dans Prometheus (attendu : firing)
alertes
# Ouvrir l'accès à Alertmanager
pf_alertmanager
# Les mêmes alertes vues par Alertmanager (attendu : active)
alertes_am
```

<details>
<summary>🔧 Ce que fait <code>alertes</code></summary>

```bash
# Alertes de Prometheus dont le nom commence par Campus ou Cluster : nom, état (pending, firing), résumé
curl -s http://localhost:9090/api/v1/alerts | jq -r '.data.alerts[] | select(.labels.alertname | test("^Campus|^Cluster")) | "\(.labels.alertname)\t\(.state)\t\(.annotations.summary)"'
```

</details>

<details>
<summary>🔧 Ce que fait <code>pf_alertmanager</code></summary>

```bash
# Ouvrir un tunnel du port 9093 du poste vers le Service Alertmanager (namespace monitoring), en arrière-plan
kubectl port-forward -n monitoring svc/kube-prometheus-stack-alertmanager 9093:9093 &
```

</details>

<details>
<summary>🔧 Ce que fait <code>alertes_am</code></summary>

```bash
# Alertes reçues par Alertmanager (API v2), mêmes noms : nom et état (active, suppressed)
curl -s http://localhost:9093/api/v2/alerts | jq -r '.[] | select(.labels.alertname | test("^Campus|^Cluster")) | "\(.labels.alertname)\t\(.status.state)"'
```

</details>

**Résultat attendu :** les 3 alertes en `firing` (`CampusRafaleErreursHTTP` peut rester `pending` pendant sa minute de `for`), puis `active` dans Alertmanager.

> **⭐ 🕵️ Enquête** — les 30 refus 403 apparaissent-ils ailleurs que dans Prometheus ? Retrouve-les, puis explique ce qu'apporte chaque source.

<details>
<summary><strong>💡 Indice : alerte et enquête</strong></summary>

Dans ton shell sur `k8s-control`, adapte la commande `grep … | jq` de l'exercice 3 pour filtrer les réponses `403` sur la ressource `secrets`. Laquelle des deux sources te réveille, laquelle te dit **qui** a agi ?

</details>

<details>
<summary><strong>💡 Indice : <code>RESTARTS</code> reste à 0 ou 1</strong></summary>

Le second `kill 1` doit viser le **même** pod, une fois redémarré (`kubectl get pod -n campus $POD` à `1/1`).

</details>

<details>
<summary>💬 Pour aller plus loin : 2 questions d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)* — pourquoi désactiver `kubeControllerManager`, `kubeScheduler`, `kubeEtcd` et `kubeProxy` sur ce cluster kubeadm ?

> **💥 Et si… la règle `backend-depuis-monitoring` de l'atelier 09 manquait ?** *(étape 2)* Aucune NetworkPolicy ne protège `campus` aujourd'hui. Que se passera-t-il à l'atelier 11, avec le chart durci ?

</details>

---

## Points clés

- Les logs quittent les pods : Promtail et Loki les conservent hors de portée de l'attaquant, et LogQL les transforme en chiffres.
- Les événements expirent au bout d'une heure : un collecteur les conserve, avec un ClusterRole limité aux `events`.
- L'audit de l'API server se règle au niveau `Metadata` pour les Secrets : on sait qui a lu quoi, sans écrire la valeur.
- Une métrique donne l'**alerte**, l'audit donne l'**enquête**. Une alerte se teste en rejouant l'attaque.

## Critères de validation

- [ ] Loki renvoie les lignes `PATCH /api/internships`, et le décompte par code contient `{"status":"404"}`.
- [ ] *(Si tu as fait l'exercice 2, facultatif)* L'événement `Failed … campus-image-inconnue` est retrouvé dans Loki, et event-exporter ne peut pas lister les Secrets.
- [ ] L'audit log contient la lecture `200` et la tentative `403` sur `campus-postgres-secret`, et `grep -c POSTGRES_PASSWORD` renvoie `0`.
- [ ] `promql 'up{namespace="campus"}'` renvoie deux cibles à `1`.
- [ ] `alertes` montre les 3 alertes en `firing`.

## Et après ?

À l'atelier 11, Falco observera les **appels système** de chaque nœud et enverra ses alertes dans ce même Loki : tu rejoueras l'attaque de l'intérieur et déploieras le chart durci ; l'atelier fil rouge du Module 4 automatisera ensuite la chaîne. Son starter réinstalle au besoin tout ce qui est utile : laisse Loki, kube-prometheus-stack et l'audit en place.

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
