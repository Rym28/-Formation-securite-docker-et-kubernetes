# Atelier 10 — Centraliser logs, événements, audit logs et métriques

> **Module Dawan : 4 — Intégrer la sécurité Kubernetes dans les pipelines et la supervision** · **Objectif visé : 4 (superviser la sécurité des environnements conteneurisés et limiter l'impact d'une compromission)** · **Jour 3** · **Durée : ≈ 80 min**

## Objectifs pédagogiques

- Tu sauras **centraliser** les logs de tous les pods dans Loki et les **interroger** en LogQL pour retrouver une reconnaissance et un abus métier.
- Tu sauras **conserver** les événements du cluster au-delà d'une heure, avec un collecteur limité au strict nécessaire.
- Tu sauras **activer** les audit logs de l'API server et **retrouver** qui a lu un Secret, sans jamais en écrire la valeur.
- Tu sauras **collecter** les métriques de campus-app avec Prometheus et **écrire** des règles d'alerte de sécurité.
- Tu sauras **déclencher** chaque alerte par l'attaque qu'elle doit détecter.

**La règle : aucun geste d'un attaquant ne passe inaperçu. Chaque trace est conservée hors des pods attaqués, là où il ne peut pas l'effacer.**

---

## Contexte métier

Trois semaines après la mise en production, quelqu'un ouvre un shell dans un pod `campus-backend`, lit `/etc/shadow`, scanne PostgreSQL et lit le Secret de la base. Il n'y a ni log centralisé, ni audit, ni alerte : l'équipe découvre l'intrusion par hasard. À l'atelier 09, tu as analysé et corrigé le chart avant le déploiement, mais c'est encore **la version d'origine** de campus-app qui tourne dans `campus` (backend root, Actuator bavard, API sans authentification). L'analyse statique ne voit rien de ce qui se passe à l'exécution. Il reste à **observer** : un pod supprimé emporte ses logs, un événement Kubernetes expire au bout d'une heure, et sans audit personne ne sait qui a lu un Secret.

### Le fil rouge — Campus Summer Portal

Le navigateur appelle le **frontend NGINX** (`campus-frontend`, port 8080), qui relaie `/api/*` et `/actuator/*` vers le **backend Spring Boot** (`campus-backend`, root dans l'image d'origine, Actuator `show-details: always`, jeton de ServiceAccount monté). Le backend lit et écrit dans **PostgreSQL** (`campus-postgres`, Secret `campus-postgres-secret`) et expose ses métriques `campus_*` sur `/actuator/prometheus`.

---

## Étape 0 — Préparer l'environnement (≈ 5 min)

**Objectif :** retrouver la version d'origine de campus-app déployée, ton dossier de travail du Module 4, et aucun reste de supervision d'un passage précédent.

Tout se fait sur l'**EC2 de lab** (`bootstrap`), où `kubectl` pilote le cluster kubeadm (1 control plane + 2 workers, CNI Calico) créé dans [`labs/00-Installation-Cluster/`](../../00-Installation-Cluster/README.md). Reprends le tableau du fil rouge : après les ateliers 08 et 09, le chart durci et analysé est dans ta copie `~/campus-app/campus-chart`, mais le cluster exécute la version d'origine, livrée sans contrôle.

| Outil ou chart | Version | Rôle dans l'atelier |
| :--- | :--- | :--- |
| `kubectl` | 1.30 (comme le cluster) | Pilotage du cluster |
| Helm | v3 | Installation des piles |
| `jq`, `openssl` | paquets Ubuntu | Lecture des réponses JSON, génération de mot de passe |
| Charts | `loki-stack` 2.10.2, `kube-prometheus-stack` 92.14.1 | Supervision |

Cet atelier est **indépendant** : son dossier `scripts/starter/` recrée le point de départ, que tu aies fait l'atelier 09 ou non.

| Fichier | Contenu |
| :--- | :--- |
| `01-installer-prerequis.sh` | Vérifie `kubectl`, Helm, `curl` et `ssh`, installe `jq` et `openssl` s'ils manquent, vérifie l'accès au cluster et cherche la clé SSH des nœuds (`labsuser.pem`, utile à l'Exercice 3). Aucun scanner n'est nécessaire. |
| `02-preparer-environnement.sh` | Sauvegarde ton `~/campus-app` existant dans `~/campus-app.sauvegarde-<date>`, recrée ta copie avec l'état de fin de l'atelier 09 (fichiers ci-dessous), retire les contraintes Gatekeeper, supprime toute pile de supervision d'un passage précédent (Falco, kube-prometheus-stack, Loki, event-exporter), puis déploie campus-app **d'origine** dans `campus`. Il n'active pas l'audit de l'API server (c'est l'Exercice 3). |
| `env.sh` | À **sourcer** dans chaque terminal : définit `CTRL_IP` (adresse de `k8s-control`) et `CLE_SSH` (chemin de la clé, cherché sur bootstrap), et recharge `outils.sh` s'il existe déjà. |
| `fichiers/campus-chart/` | Le chart corrigé de l'atelier 09 : templates (ServiceAccounts, 7 NetworkPolicies, sondes, exceptions annotées, Actuator réduit), `values.yaml` sans mot de passe, `values-securise.yaml`. L'atelier 11 le déploiera. |
| `fichiers/module4/` | Les preuves de l'atelier 09 : `.checkov.yaml`, politique `CKV2_CAMPUS_1`, Terraform vulnérable et corrigé |

Place-toi dans le dossier de l'atelier, lance les deux scripts, puis charge les variables :

```bash
cd ~/formation/"labs/03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision/Atelier-10-Logs-Audit-Metriques"
bash scripts/starter/01-installer-prerequis.sh
bash scripts/starter/02-preparer-environnement.sh
source scripts/starter/env.sh
```

Résultat attendu : `==> Environnement prêt pour l'atelier 10`, puis `Clé SSH des nœuds : …/labsuser.pem` et l'adresse de `k8s-control`. Le backend met environ une minute à devenir prêt.

**Pendant que le second script attend le backend**, relis le scénario du « Contexte métier » et note, pour chaque geste de l'attaquant (shell, lecture de `/etc/shadow`, scan, lecture du Secret), la source qui pourrait le voir : logs d'un pod, événements Kubernetes, audit de l'API server ou métriques. Tu compareras ta liste avec ce que tu observeras.

<details>
<summary><strong>💡 Indice : ton clone du dépôt de formation n'est pas dans <code>~/formation</code></strong></summary>

Les commandes de l'atelier utilisent `~/formation`. Crée un lien une fois pour toutes : `ln -s <chemin de ton clone> ~/formation`. Les scripts, eux, se repèrent seuls à partir de leur propre emplacement.

</details>

<details>
<summary><strong>💡 Indice : <code>env.sh</code> affiche « clé labsuser.pem introuvable »</strong></summary>

La clé n'est utile qu'à l'Exercice 3 (session SSH sur `k8s-control`). Télécharge-la depuis la console AWS Academy (**AWS Details → Download PEM**) dans `~/formation/labs/00-Installation-Cluster/terraform/`, puis relance `source scripts/starter/env.sh`.

</details>

Vérifie le point de départ :

```bash
kubectl get nodes
helm list -n campus
kubectl get pods -n campus
kubectl get networkpolicy -n campus
kubectl exec -n campus deploy/campus-backend -- id
ls -a ~/campus-app/securite/module4/
```

Résultat attendu : 3 nœuds `Ready` ; le release `campus` (`campus-chart-1.0.0`) en `deployed` ; 5 pods `1/1 Running` ; `No resources found` pour les NetworkPolicies ; `uid=0(root)` (c'est bien la version d'origine) ; `.checkov.yaml`, `politiques/`, `terraform/` et `terraform-corrige/`.

> **⚠️ Contrôles d'admission de l'atelier 08.** Si Gatekeeper ou des labels Pod Security Admission restaient actifs sur `campus`, le pod de test de l'Exercice 2 (sans `requests` ni `limits`) serait refusé. Le script supprime donc les contraintes Gatekeeper (Gatekeeper reste installé) et recrée `campus` sans label PSA si besoin.

Dans un **second terminal** (laisse-le ouvert pendant tout l'atelier), ouvre l'accès au frontend :

```bash
kubectl port-forward svc/campus-frontend 8080:8080 -n campus
```

De retour dans le premier terminal :

```bash
cd ~/campus-app/securite/module4
curl -s http://localhost:8080/api/dashboard | jq .
```

Résultat attendu : un JSON avec les compteurs du tableau de bord (offres, candidatures).

> **💡 Le port-forward se coupe** chaque fois que les pods du frontend sont remplacés. Relance alors la commande dans le second terminal.

<details>
<summary><strong>Repartir de zéro</strong></summary>

Supprime la supervision et campus-app, puis relance le second script (il sauvegarde ta copie avant de la recréer) :

```bash
pkill -f "kubectl port-forward" || true
kubectl delete -f ~/campus-app/securite/module4/campus-alertes.yaml --ignore-not-found 2>/dev/null
kubectl delete -f ~/campus-app/securite/module4/campus-servicemonitor.yaml --ignore-not-found 2>/dev/null
kubectl delete -f ~/campus-app/securite/module4/event-exporter.yaml --ignore-not-found 2>/dev/null
helm uninstall kube-prometheus-stack -n monitoring 2>/dev/null
helm uninstall loki -n monitoring 2>/dev/null
helm uninstall campus -n campus 2>/dev/null
kubectl get crd -o name | grep monitoring.coreos.com | xargs -r kubectl delete
kubectl delete ns monitoring campus --ignore-not-found
cd ~/formation/"labs/03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision/Atelier-10-Logs-Audit-Metriques"
bash scripts/starter/02-preparer-environnement.sh
```

Si tu avais déjà activé l'audit de l'API server (Exercice 3), tu peux le laisser : l'Étape 1 de l'Exercice 3 ne le réactive pas deux fois.

</details>

---

## Exercice 1 — Centraliser les logs des pods (≈ 20 min)

> **Ce que tu vas comprendre :** Promtail (DaemonSet) lit `/var/log/pods/` sur chaque nœud et pousse vers Loki, sans modifier les applications. Un attaquant qui supprime son pod n'efface plus ses traces, et une ligne de log devient un chiffre qu'on peut compter.

### Étape 1 — Installer Loki et préparer les outils de requête

**Objectif :** collecter les logs de tous les pods sans modifier les applications.

```bash
cat > ~/campus-app/securite/module4/loki-values.yaml <<'EOF'
# Loki + Promtail, sans Grafana (celui de kube-prometheus-stack suffit)
# Ressources limitées : Loki, kube-prometheus-stack et Falco partagent 3 nœuds de lab
grafana:
  enabled: false
loki:
  # La source de données Loki ne doit pas être « par défaut » : celle de Prometheus
  # (kube-prometheus-stack) l'est déjà, et Grafana refuse de démarrer avec deux défauts
  isDefault: false
  replicas: 1
  resources:
    requests: {cpu: 100m, memory: 256Mi}
    limits: {cpu: 500m, memory: 768Mi}
promtail:
  resources:
    requests: {cpu: 50m, memory: 64Mi}
    limits: {cpu: 200m, memory: 192Mi}
EOF
helm repo add grafana https://grafana.github.io/helm-charts
helm repo update
helm install loki grafana/loki-stack --version 2.10.2 \
  --namespace monitoring --create-namespace \
  -f ~/campus-app/securite/module4/loki-values.yaml \
  --wait --timeout 5m
kubectl get pods -n monitoring
```

> Les `requests` et `limits` plafonnent Loki et Promtail : Loki, kube-prometheus-stack puis Falco (atelier 11) partagent les 3 nœuds du lab. Un collecteur sans limite peut, sous une rafale de logs, affamer les applications de son nœud.

Résultat attendu : `loki-0` et un `loki-promtail-*` par nœud (3), tous `1/1 Running`.

> **💡 `loki-stack` n'est plus maintenu** : il reste ici pour sa simplicité (une commande). En production, déploie le chart `loki` avec Grafana Alloy comme collecteur.

Garde Loki en `ClusterIP` et accède-y par port-forward. L'exposer en NodePort le publierait sur l'IP publique des nœuds, sans authentification : n'importe qui pourrait lire tes logs de sécurité.

```bash
kubectl port-forward -n monitoring svc/loki 3100:3100 > /dev/null 2>&1 &
sleep 3; curl -s http://localhost:3100/ready
```

Résultat attendu : `ready`.

Crée les fonctions de requête réutilisées jusqu'à la fin du Module 4 :

```bash
cat > ~/campus-app/securite/module4/outils.sh <<'EOF'
# Fonctions d'interrogation de Loki et Prometheus — à charger avec : source outils.sh
logql() {
  # logql '<requête LogQL>' ["30 minutes ago"] [limite]
  curl -s -G "http://localhost:3100/loki/api/v1/query_range" \
    --data-urlencode "query=$1" \
    --data-urlencode "start=$(date -d "${2:-30 minutes ago}" +%s)000000000" \
    --data-urlencode "end=$(date +%s)000000000" \
    --data-urlencode "limit=${3:-30}" \
    --data-urlencode "direction=forward" \
  | jq -r '.data.result[] | (.stream.pod // .stream.rule // .stream.source // "-") as $s | .values[] | "\($s) | \(.[1])"'
}
logql_count() {
  # logql_count '<requête métrique LogQL>'
  curl -s -G "http://localhost:3100/loki/api/v1/query" \
    --data-urlencode "query=$1" --data-urlencode "time=$(date +%s)000000000" \
  | jq -r '.data.result[] | "\(.metric | tostring) => \(.value[1])"'
}
promql() {
  # promql '<requête PromQL>'
  curl -s -G "http://localhost:9090/api/v1/query" --data-urlencode "query=$1" \
  | jq -r '.data.result[] | "\(.metric | del(.__name__) | tostring) => \(.value[1])"'
}
EOF
source ~/campus-app/securite/module4/outils.sh
```

> `direction=forward` lit la fenêtre dans l'ordre chronologique : sans lui, Loki part de la fin et peut renvoyer un résultat vide pour un pod déjà terminé. Recharge `outils.sh` dans chaque nouveau terminal (`source scripts/starter/env.sh` le fait aussi, depuis le dossier de l'atelier).

> **❓ À toi de répondre**
> 1. Promtail tourne en DaemonSet et lit `/var/log/pods/` sur chaque nœud. Quel accès au nœud cela lui donne-t-il, et pourquoi en fait-il une cible intéressante pour un attaquant ?
> 2. Loki est plafonné à 768 Mi de mémoire. Que se passe-t-il si un attaquant inonde un pod de lignes de log pour noyer ses traces ? Quel compromis fais-tu entre conservation et disponibilité ?

### Étape 2 — Repérer une reconnaissance et un abus métier dans les logs campus

**Objectif :** retrouver dans Loki les traces d'un attaquant qui sonde Actuator et modifie des données sans authentification.

Joue l'attaquant, depuis l'extérieur, à travers le frontend :

```bash
for p in /actuator/health /actuator/info /actuator/metrics /actuator/env /actuator/heapdump; do
  printf '%-22s %s\n' "$p" "$(curl -s -o /dev/null -w '%{http_code}' http://localhost:8080$p)"
done
curl -s http://localhost:8080/actuator/health | jq '.components.db'
```

Résultat attendu : `health`, `info` et `metrics` répondent `200`, `env` et `heapdump` `404`. Le détail de `health` révèle le moteur de base (`PostgreSQL`) : c'est l'effet de `show-details: always`.

L'API n'a aucune authentification. Ferme une offre de stage comme le ferait n'importe quel visiteur, puis rouvre-la :

```bash
OFFRE=$(curl -s http://localhost:8080/api/internships | jq '.[0].id')
curl -s -X PATCH "http://localhost:8080/api/internships/${OFFRE}/status" \
  -H 'Content-Type: application/json' -d '{"status":"CLOSED"}' | jq '{id, status}'
curl -s -X PATCH "http://localhost:8080/api/internships/${OFFRE}/status" \
  -H 'Content-Type: application/json' -d '{"status":"PUBLISHED"}' > /dev/null
```

Envoie enfin une candidature invalide (le backend journalise un avertissement) :

```bash
curl -s -o /dev/null -w '%{http_code}\n' -X POST http://localhost:8080/api/applications \
  -H 'Content-Type: application/json' -d '{}'
```

Résultat attendu : `400`.

Passe côté défense. Attends 10 secondes que Promtail pousse les lignes, puis interroge Loki. Le frontend journalise chaque requête HTTP :

```bash
logql '{namespace="campus", container="frontend"} |= "/actuator"' "15 minutes ago" 20
logql '{namespace="campus", container="frontend"} |= "PATCH /api/internships"' "15 minutes ago"
logql '{namespace="campus", container="backend"} |= "WARN"' "15 minutes ago" 10
```

Résultat attendu : les lignes d'accès NGINX (`"GET /actuator/env HTTP/1.1" 404 …`, `"PATCH /api/internships/1/status HTTP/1.1" 200 …`) et l'avertissement Spring `Resolved [org.springframework.web.bind.MethodArgumentNotValidException …]`.

Transforme ces lignes en chiffres. Le parseur `pattern` découpe la ligne NGINX, puis on compte par code HTTP :

```bash
logql_count 'sum by (status) (count_over_time({namespace="campus", container="frontend"} | pattern `<ip> - <_> [<_>] "<method> <uri> <_>" <status> <_>` [15m]))'
```

Résultat attendu : une ligne par code (`{"status":"200"} => …`, `{"status":"404"} => 2`, `{"status":"400"} => 1`). Un pic soudain de `404` sur `/actuator/*` est la signature d'un scanner automatique.

> **❓ À toi de répondre**
> 1. Le `PATCH` qui ferme une offre a répondu `200`. Qu'est-ce qui, dans la ligne de log, permet de le distinguer d'une action légitime… et qu'est-ce qui manque pour savoir **qui** l'a fait ?
> 2. Pourquoi Loki est-il léger, et quel en est le prix quand tu filtres avec `|= "PATCH"` ?

<details>
<summary><strong>💡 Indice : labels et contenu</strong></summary>

Loki n'indexe que les **labels** (`namespace`, `pod`, `container`…), pas le contenu des lignes. Le stockage reste donc peu coûteux, mais un filtre `|= "PATCH"` parcourt toutes les lignes des flux sélectionnés. Commence toujours par des labels précis (`namespace="campus", container="frontend"`) avant de filtrer le texte.

</details>

<details>
<summary><strong>💡 Indice : <code>logql</code> ne renvoie rien</strong></summary>

Vérifie, dans l'ordre : `curl -s http://localhost:3100/ready` (le port-forward Loki tourne-t-il encore ?), `type logql` (as-tu chargé `outils.sh` dans ce terminal ?), puis élargis la fenêtre (`"60 minutes ago"`). Promtail met quelques secondes à pousser les nouvelles lignes.

</details>

---

## Exercice 2 — Centraliser les événements du cluster (≈ 10 min)

> **Ce que tu vas comprendre :** les événements Kubernetes (image introuvable, pod tué, échec d'ordonnancement) disent **pourquoi** le cluster a agi, mais disparaissent au bout d'une heure. Un collecteur peut les conserver, à condition de ne pas lui donner plus de droits qu'il n'en faut.

### Étape 1 — Provoquer un événement suspect et le conserver dans Loki

**Objectif :** conserver les événements Kubernetes au-delà d'une heure, avec un collecteur limité au strict nécessaire.

Provoque un événement suspect : quelqu'un tente de lancer dans `campus` une image qui n'existe pas (faute de frappe ou typosquatting) :

```bash
kubectl run campus-image-inconnue -n campus --image=regaieg/campus:backend-9.9.9-inexistant --restart=Never
sleep 20
kubectl events -n campus --types=Warning
```

Résultat attendu : `Failed` / `ErrImagePull` / `BackOff` sur `pod/campus-image-inconnue`.

> **❓ À toi de répondre**
> 1. Pourquoi un `ErrImagePull` sur une image au nom presque correct est-il un signal de **sécurité**, et pas seulement une erreur d'exploitation ?
> 2. Ces événements expirent au bout d'une heure. Que perdrais-tu pour une enquête menée le lendemain matin ?

Ces événements disparaissent au bout d'une heure (rétention par défaut de l'API server). Déploie un **event-exporter** qui les écrit sur sa sortie standard. Promtail les collectera ensuite comme n'importe quel log.

> **⚠️ Le manifest officiel d'event-exporter donne `get/list/watch` sur `*/*`**, c'est-à-dire la lecture de tous les Secrets du cluster. Ici, le ClusterRole se limite aux événements, et `omitLookup: true` désactive l'enrichissement qui lit les objets concernés.

```bash
cat > ~/campus-app/securite/module4/event-exporter.yaml <<'EOF'
apiVersion: v1
kind: ServiceAccount
metadata:
  name: event-exporter
  namespace: monitoring
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: event-exporter-lecture-evenements
rules:
  - apiGroups: [""]
    resources: ["events"]
    verbs: ["get", "list", "watch"]
  - apiGroups: ["events.k8s.io"]
    resources: ["events"]
    verbs: ["get", "list", "watch"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: event-exporter-lecture-evenements
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: event-exporter-lecture-evenements
subjects:
  - kind: ServiceAccount
    name: event-exporter
    namespace: monitoring
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: event-exporter-cfg
  namespace: monitoring
data:
  config.yaml: |
    logLevel: error
    logFormat: json
    maxEventAgeSeconds: 60
    omitLookup: true
    route:
      routes:
        - match:
            - receiver: "stdout"
    receivers:
      - name: "stdout"
        stdout: {}
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: event-exporter
  namespace: monitoring
spec:
  replicas: 1
  selector:
    matchLabels:
      app: event-exporter
  template:
    metadata:
      labels:
        app: event-exporter
    spec:
      serviceAccountName: event-exporter
      securityContext:
        runAsNonRoot: true
        runAsUser: 65532
        seccompProfile:
          type: RuntimeDefault
      containers:
        - name: event-exporter
          image: ghcr.io/resmoio/kubernetes-event-exporter:v1.7
          args: ["-conf=/data/config.yaml"]
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop: ["ALL"]
          resources:
            requests: {cpu: 10m, memory: 32Mi}
            limits: {cpu: 100m, memory: 128Mi}
          volumeMounts:
            - name: cfg
              mountPath: /data
      volumes:
        - name: cfg
          configMap:
            name: event-exporter-cfg
EOF
kubectl apply --dry-run=server -f ~/campus-app/securite/module4/event-exporter.yaml
kubectl apply -f ~/campus-app/securite/module4/event-exporter.yaml
kubectl rollout status deploy/event-exporter -n monitoring
```

Vérifie que le collecteur ne peut pas lire les Secrets :

```bash
kubectl auth can-i list secrets --as=system:serviceaccount:monitoring:event-exporter -A
kubectl auth can-i watch events --as=system:serviceaccount:monitoring:event-exporter -A
```

Résultat attendu : `no`, puis `yes`.

Recrée l'événement (l'exporter ne relit pas les événements de plus de 60 s), puis retrouve-le dans Loki :

```bash
kubectl delete pod campus-image-inconnue -n campus
kubectl run campus-image-inconnue -n campus --image=regaieg/campus:backend-9.9.9-inexistant --restart=Never
sleep 30
logql '{namespace="monitoring", container="event-exporter"} | json | involvedObject_namespace="campus" | type="Warning" | line_format "{{.reason}} {{.involvedObject_name}} : {{.message}}"' "10 minutes ago" 10
kubectl delete pod campus-image-inconnue -n campus
```

Résultat attendu : des lignes `Failed campus-image-inconnue : Failed to pull image "regaieg/campus:backend-9.9.9-inexistant"…`.

> **❓ À toi de répondre**
> 1. Le collecteur d'événements est lui-même une cible : que pourrait faire un attaquant qui le compromet, avec le manifest officiel (`*/*`) puis avec le tien ?
> 2. Le script de l'Étape 0 a retiré les contraintes Gatekeeper de l'atelier 08. Si elles étaient restées actives, ce `kubectl run` aurait-il abouti ? Qu'est-ce que cela dit de la défense en profondeur ?

<details>
<summary><strong>💡 Indice : le pod de test est refusé (<code>admission webhook "validation.gatekeeper.sh" denied</code>)</strong></summary>

Des contraintes Gatekeeper (tag obligatoire, `requests`/`limits` obligatoires) sont encore actives : tu as sans doute réappliqué celles de l'atelier 08 après l'Étape 0. Retire-les le temps du Module 4 (`kubectl delete constraints --all`) ou relance `02-preparer-environnement.sh`.

</details>

---

## Exercice 3 — Activer et exploiter les audit logs de l'API server (≈ 15 min)

> **Ce que tu vas comprendre :** les logs disent **quoi**, l'audit de l'API server dit **qui** : utilisateur, verbe, ressource, adresse, code retour. Il se règle finement : on veut savoir qui a lu un Secret, jamais écrire sa valeur dans un journal.

### Étape 1 — Activer les audit logs de l'API server

**Objectif :** enregistrer qui a fait quoi sur les ressources sensibles, sans jamais écrire le contenu d'un Secret dans les logs.

L'API server de kubeadm est un **pod statique** : le kubelet du control plane le recrée dès que son manifest `/etc/kubernetes/manifests/kube-apiserver.yaml` change. Pendant environ une minute, `kubectl` ne répondra plus : c'est normal.

> **⚠️ Garde la sauvegarde hors de `/etc/kubernetes/manifests/`.** Le kubelet démarre **tout** fichier `.yaml` de ce dossier : une copie `kube-apiserver.yaml.bak` posée à côté lancerait un second API server.

Ouvre une session SSH sur le nœud **`k8s-control`**, dans un **troisième terminal** que tu garderas ouvert. Depuis `bootstrap`, `env.sh` retrouve son adresse (`CTRL_IP`) et la clé des nœuds (`CLE_SSH`, celle rappelée par `create-cluster.sh`, déjà utilisée à l'atelier 06 pour le chiffrement des Secrets) :

```bash
source ~/formation/"labs/03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision/Atelier-10-Logs-Audit-Metriques/scripts/starter/env.sh"
ssh -i "$CLE_SSH" ubuntu@"$CTRL_IP"
```

<details>
<summary><strong>💡 Indice : <code>Permission denied (publickey)</code> ou <code>CLE_SSH</code> vide</strong></summary>

`echo "$CLE_SSH"` doit afficher le chemin de `labsuser.pem`. S'il est vide, la clé n'est pas sur bootstrap : télécharge-la (**AWS Details → Download PEM**) dans `~/formation/labs/00-Installation-Cluster/terraform/`, puis recharge `env.sh`. Si `ssh` refuse une clé « too open », `env.sh` a normalement fait `chmod 600` : vérifie avec `ls -l "$CLE_SSH"`.

</details>

Toutes les commandes de cette étape s'exécutent sur `k8s-control`.

Écris la politique d'audit. Les règles sont évaluées dans l'ordre et **la première qui correspond s'applique** :

```bash
sudo mkdir -p /etc/kubernetes/audit /var/log/kubernetes/audit
sudo tee /etc/kubernetes/audit/policy.yaml > /dev/null <<'EOF'
apiVersion: audit.k8s.io/v1
kind: Policy
omitStages:
  - RequestReceived
rules:
  # Bruit : les noeuds et les composants du control plane lisent des Secrets en continu
  - level: None
    userGroups: ["system:nodes"]
  - level: None
    users: ["system:kube-controller-manager", "system:kube-scheduler", "system:apiserver"]
  # Secrets et jetons : QUI a lu QUOI, jamais le contenu (Metadata)
  - level: Metadata
    resources:
      - group: ""
        resources: ["secrets", "serviceaccounts/token"]
  # Shells, attachements et port-forwards dans les pods
  - level: Metadata
    resources:
      - group: ""
        resources: ["pods/exec", "pods/attach", "pods/portforward"]
  # Modifications des droits RBAC : on garde la requête et la réponse
  - level: RequestResponse
    verbs: ["create", "update", "patch", "delete"]
    resources:
      - group: "rbac.authorization.k8s.io"
        resources: ["roles", "rolebindings", "clusterroles", "clusterrolebindings"]
  # Créations de pods : on garde la requête (privileged, hostPath…)
  - level: Request
    verbs: ["create"]
    resources:
      - group: ""
        resources: ["pods"]
  # Tout le reste : rien
  - level: None
EOF
```

> **❓ À toi de répondre**
> Pourquoi `Metadata` et pas `RequestResponse` pour les Secrets ? Que deviendrait le journal d'audit lui-même ?

<details>
<summary><strong>💡 Indice : ce que contient une réponse</strong></summary>

Compare ce qu'enregistre chaque niveau : `Metadata` (utilisateur, verbe, ressource, IP, code retour), `Request` (en plus, le corps de la requête), `RequestResponse` (en plus, le corps de la **réponse**). Que contient le corps de la réponse à un `get secret` ? Et qui lit habituellement un journal d'audit ?

</details>

Sauvegarde le manifest, puis ajoute les options d'audit et les deux volumes. Les commandes ne modifient rien si l'audit est déjà actif :

```bash
M=/etc/kubernetes/manifests/kube-apiserver.yaml
sudo test -f /root/kube-apiserver.yaml.avant-audit || sudo cp "$M" /root/kube-apiserver.yaml.avant-audit
if ! sudo grep -q 'audit-policy-file' "$M"; then
  sudo sed -i '/^    - kube-apiserver$/a\    - --audit-policy-file=/etc/kubernetes/audit/policy.yaml\n    - --audit-log-path=/var/log/kubernetes/audit/audit.log\n    - --audit-log-maxage=7\n    - --audit-log-maxbackup=3\n    - --audit-log-maxsize=50' "$M"
  sudo sed -i '/^    volumeMounts:$/a\    - mountPath: /etc/kubernetes/audit\n      name: audit-policy\n      readOnly: true\n    - mountPath: /var/log/kubernetes/audit\n      name: audit-log' "$M"
  sudo sed -i '/^  volumes:$/a\  - hostPath:\n      path: /etc/kubernetes/audit\n      type: DirectoryOrCreate\n    name: audit-policy\n  - hostPath:\n      path: /var/log/kubernetes/audit\n      type: DirectoryOrCreate\n    name: audit-log' "$M"
fi
sudo grep -n -E 'audit' "$M"
```

> La sauvegarde n'est faite qu'une fois : si tu rejoues le bloc, elle reste celle d'avant l'audit (elle contient aussi le chiffrement des Secrets au repos activé à l'atelier 06, s'il l'a été, qui doit être conservé).

Résultat attendu : 5 lignes `--audit-…` sous `- kube-apiserver`, 2 `mountPath` et 2 `hostPath` contenant `audit`.

Attends le redémarrage de l'API server :

```bash
sleep 30
until sudo crictl ps --name kube-apiserver --state running -q | grep -q .; do sleep 5; done
until sudo kubectl --kubeconfig /etc/kubernetes/admin.conf get --raw /readyz > /dev/null 2>&1; do sleep 5; done
echo "API server prêt"; sudo ls -l /var/log/kubernetes/audit/
```

> Sur `k8s-control`, `kubectl` passe par `sudo` et le kubeconfig administrateur `/etc/kubernetes/admin.conf` : la commande fonctionne même si l'utilisateur `ubuntu` n'a pas son propre kubeconfig.

Résultat attendu : `API server prêt`, puis un fichier `audit.log` qui grossit.

> **⚠️ Si l'API server ne revient pas après 3 minutes**, restaure la sauvegarde et cherche l'erreur dans les logs du conteneur :
> `sudo cp /root/kube-apiserver.yaml.avant-audit /etc/kubernetes/manifests/kube-apiserver.yaml`
> puis `sudo crictl ps -a --name kube-apiserver` et `sudo crictl logs <ID>`.

<details>
<summary><strong>💡 Indice : la boucle <code>/readyz</code> tourne sans fin sur <code>k8s-control</code></strong></summary>

Vérifie depuis `bootstrap` avec `kubectl get --raw /readyz`. Si l'API server ne répond pas non plus de ce côté, il ne redémarre pas : applique l'encadré ci-dessus (restauration de la sauvegarde, puis lecture des logs du conteneur avec `crictl`). Une faute de frappe dans un `sed` ou une indentation décalée dans le manifest suffit à l'empêcher de démarrer.

</details>

### Étape 2 — Retrouver qui a lu le Secret de la base

**Objectif :** prouver, à partir des audit logs, une lecture légitime et une tentative refusée sur `campus-postgres-secret`.

Depuis **`bootstrap`** (ton premier terminal), lis le Secret comme un administrateur, puis tente la même lecture avec l'identité du ServiceAccount `default` de `campus`, comme le ferait un attaquant qui a volé son jeton :

```bash
kubectl get secret campus-postgres-secret -n campus -o jsonpath='{.data.POSTGRES_PASSWORD}' | base64 -d; echo
kubectl get secret campus-postgres-secret -n campus --as=system:serviceaccount:campus:default
```

Résultat attendu : le mot de passe d'origine, puis `Error from server (Forbidden): secrets "campus-postgres-secret" is forbidden: User "system:serviceaccount:campus:default" cannot get resource "secrets"…`.

Sur **`k8s-control`**, retrouve les deux événements :

```bash
sudo apt-get install -y -qq jq
sudo grep '"campus-postgres-secret"' /var/log/kubernetes/audit/audit.log \
  | jq -c 'select(.verb=="get") | {quand: .requestReceivedTimestamp, qui: .user.username, en_tant_que: .impersonatedUser.username, depuis: .sourceIPs[0], verbe: .verb, code: .responseStatus.code}' \
  | tail -5
```

Résultat attendu, deux lignes de ce type :

```json
{"quand":"2026-…","qui":"kubernetes-admin","en_tant_que":null,"depuis":"…","verbe":"get","code":200}
{"quand":"2026-…","qui":"kubernetes-admin","en_tant_que":"system:serviceaccount:campus:default","depuis":"…","verbe":"get","code":403}
```

Vérifie qu'aucune valeur de Secret n'a fuité dans le journal :

```bash
sudo grep -c 'POSTGRES_PASSWORD' /var/log/kubernetes/audit/audit.log
```

Résultat attendu : `0`.

> **❓ À toi de répondre**
> 1. Le journal d'audit reste sur le disque de `k8s-control`. Que pourrait en faire un attaquant devenu administrateur du cluster ?
> 2. La ligne `403` montre `qui: kubernetes-admin` et `en_tant_que: …campus:default`. Dans une vraie attaque avec un jeton volé, quel champ porterait l'identité du ServiceAccount ?

> Reste connecté à `k8s-control` dans ton troisième terminal : tu reliras ce journal à l'Exercice 4, puis à l'atelier 11.

---

## Exercice 4 — Superviser les métriques et alerter (≈ 30 min)

> **Ce que tu vas comprendre :** les logs disent **quoi**, les métriques disent **combien** et **depuis quand**. Un conteneur qui redémarre en boucle ou une rafale de `404` ne laisse presque rien dans les logs, mais saute aux yeux sur une courbe. Une alerte transforme ce signal en action, sans compter sur quelqu'un qui regarde un tableau de bord.

### Étape 1 — Installer kube-prometheus-stack

**Objectif :** déployer Prometheus, Alertmanager, kube-state-metrics et Grafana, configurés pour lire les ServiceMonitors de tous les namespaces.

```bash
cat > ~/campus-app/securite/module4/kps-values.yaml <<'EOF'
prometheus:
  prometheusSpec:
    retention: 2d
    # Lire les ServiceMonitors et PrometheusRules de tous les namespaces, sans label imposé
    serviceMonitorSelectorNilUsesHelmValues: false
    ruleSelectorNilUsesHelmValues: false
    replicas: 1
    resources:
      requests: {cpu: 200m, memory: 512Mi}
      limits: {cpu: "1", memory: 1536Mi}
alertmanager:
  alertmanagerSpec:
    replicas: 1
    resources:
      requests: {cpu: 10m, memory: 64Mi}
      limits: {cpu: 100m, memory: 128Mi}
prometheusOperator:
  resources:
    requests: {cpu: 50m, memory: 64Mi}
    limits: {cpu: 200m, memory: 256Mi}
kube-state-metrics:
  resources:
    requests: {cpu: 20m, memory: 64Mi}
    limits: {cpu: 200m, memory: 256Mi}
prometheus-node-exporter:
  resources:
    requests: {cpu: 20m, memory: 32Mi}
    limits: {cpu: 200m, memory: 64Mi}
# Sur kubeadm, ces composants n'écoutent que sur 127.0.0.1 : leurs cibles seraient "down" en permanence
kubeControllerManager:
  enabled: false
kubeScheduler:
  enabled: false
kubeEtcd:
  enabled: false
kubeProxy:
  enabled: false
grafana:
  replicas: 1
  resources:
    requests: {cpu: 50m, memory: 128Mi}
    limits: {cpu: 300m, memory: 384Mi}
  additionalDataSources:
    - name: Loki
      type: loki
      url: http://loki.monitoring.svc.cluster.local:3100
EOF
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update
helm install kube-prometheus-stack prometheus-community/kube-prometheus-stack --version 92.14.1 \
  --namespace monitoring \
  -f ~/campus-app/securite/module4/kps-values.yaml \
  --set grafana.adminPassword="$(openssl rand -base64 18)" \
  --wait --timeout 10m
kubectl get pods -n monitoring | grep -E 'prometheus|alertmanager|grafana|state-metrics'
```

Résultat attendu : `prometheus-kube-prometheus-stack-prometheus-0`, `alertmanager-…-0`, `kube-prometheus-stack-grafana-…` et `…-kube-state-metrics-…` en `Running`.

> Le mot de passe Grafana est généré aléatoirement et n'apparaît dans aucun fichier ni dans l'historique. Pour l'interface (facultatif) : `kubectl -n monitoring get secret kube-prometheus-stack-grafana -o jsonpath='{.data.admin-password}' | base64 -d`, puis `kubectl port-forward -n monitoring svc/kube-prometheus-stack-grafana 3000:80` depuis ton poste.

Ouvre l'accès à l'API Prometheus :

```bash
kubectl port-forward -n monitoring svc/kube-prometheus-stack-prometheus 9090:9090 > /dev/null 2>&1 &
sleep 3; promql 'up{job="apiserver"}'
```

Résultat attendu : une ligne `… => 1`.

### Étape 2 — Collecter les métriques de campus-backend

**Objectif :** faire scraper `/actuator/prometheus` par Prometheus, sans modifier l'application.

```bash
cat > ~/campus-app/securite/module4/campus-servicemonitor.yaml <<'EOF'
apiVersion: monitoring.coreos.com/v1
kind: ServiceMonitor
metadata:
  name: campus-backend
  namespace: campus
spec:
  selector:
    matchLabels:
      app.kubernetes.io/name: campus-backend
  namespaceSelector:
    matchNames: ["campus"]
  endpoints:
    - port: http
      path: /actuator/prometheus
      interval: 15s
EOF
kubectl apply --dry-run=server -f ~/campus-app/securite/module4/campus-servicemonitor.yaml
kubectl apply -f ~/campus-app/securite/module4/campus-servicemonitor.yaml
sleep 45
promql 'up{namespace="campus"}'
promql 'campus_published_offers'
```

Résultat attendu : deux cibles (une par réplique du backend) à `1`, puis le nombre d'offres publiées par pod.

> **❓ À toi de répondre**
> Aujourd'hui, aucune NetworkPolicy ne protège `campus`, et Prometheus joint le backend sans difficulté. Que se passera-t-il à l'atelier 11, quand tu déploieras le chart durci, si la règle `backend-depuis-monitoring` de l'atelier 09 manque ?

### Étape 3 — Écrire les règles d'alerte de sécurité

**Objectif :** transformer trois signaux d'attaque en alertes, au lieu de compter sur quelqu'un qui regarde un tableau de bord.

| Alerte | Ce qu'elle détecte | Signal |
| :--- | :--- | :--- |
| `CampusRafaleErreursHTTP` | Scan de chemins, fuzzing, force brute sur l'API | Taux de réponses 4xx/5xx du backend |
| `CampusRedemarragesConteneur` | Crash provoqué, exploitation qui fait tomber le processus, conteneur tué | Redémarrages d'un conteneur campus |
| `ClusterRefusAPIServer` | Jeton volé utilisé pour sonder les droits (énumération RBAC) | Taux de réponses 403 de l'API server |

```bash
cat > ~/campus-app/securite/module4/campus-alertes.yaml <<'EOF'
apiVersion: monitoring.coreos.com/v1
kind: PrometheusRule
metadata:
  name: campus-securite
  namespace: campus
spec:
  groups:
    - name: campus-securite
      rules:
        - alert: CampusRafaleErreursHTTP
          expr: sum(rate(http_server_requests_seconds_count{namespace="campus", status=~"4..|5.."}[2m])) > 0.5
          for: 1m
          labels:
            severity: warning
          annotations:
            summary: "Rafale d'erreurs HTTP sur campus-backend ({{ $value | humanize }} req/s)"
            description: "Possible scan ou force brute : consulter les logs du frontend dans Loki."
        - alert: CampusRedemarragesConteneur
          expr: increase(kube_pod_container_status_restarts_total{namespace="campus"}[15m]) >= 2
          for: 0m
          labels:
            severity: warning
          annotations:
            summary: "{{ $labels.pod }} a redémarré {{ $value | humanize }} fois en 15 min"
            description: "Crash, exploitation ou conteneur tué volontairement : consulter les événements et Falco."
        - alert: ClusterRefusAPIServer
          expr: sum(rate(apiserver_request_total{code="403"}[5m])) > 0.05
          for: 0m
          labels:
            severity: critical
          annotations:
            summary: "Rafale de refus 403 sur l'API server"
            description: "Possible jeton volé utilisé pour énumérer les droits : consulter les audit logs."
EOF
kubectl apply --dry-run=server -f ~/campus-app/securite/module4/campus-alertes.yaml
kubectl apply -f ~/campus-app/securite/module4/campus-alertes.yaml
sleep 30
curl -s http://localhost:9090/api/v1/rules | jq -r '.data.groups[] | select(.name=="campus-securite") | .rules[] | "\(.name) : \(.health)"'
```

Résultat attendu : les 3 règles avec l'état `ok`.

> **❓ À toi de répondre**
> Laquelle de ces trois alertes réveillerait quelqu'un la nuit, et laquelle attendrait le lendemain ? Sur quoi fondes-tu ce tri (champ `severity`, `for`, seuil) ?

### Étape 4 — Déclencher les alertes et les observer

**Objectif :** vérifier que chaque alerte se déclenche sur l'attaque qu'elle doit détecter.

**Rafale d'erreurs** : simule un scanner qui teste des chemins pendant 90 secondes.

```bash
fin=$((SECONDS+90)); while [ $SECONDS -lt $fin ]; do
  curl -s -o /dev/null "http://localhost:8080/api/admin/$RANDOM"
  curl -s -o /dev/null -X POST http://localhost:8080/api/applications -H 'Content-Type: application/json' -d '{}'
  sleep 0.2
done
promql 'sum by (status) (rate(http_server_requests_seconds_count{namespace="campus"}[2m]))'
```

**Énumération RBAC** : simule un jeton volé qui sonde les Secrets d'autres namespaces.

```bash
for i in $(seq 1 30); do
  kubectl get secrets -n kube-system --as=system:serviceaccount:campus:default > /dev/null 2>&1
done
```

**Redémarrages** : tue deux fois le processus Java du même pod (PID 1 du conteneur, qui tourne en root dans l'image d'origine).

```bash
POD=$(kubectl get pod -n campus -l app.kubernetes.io/name=campus-backend -o jsonpath='{.items[0].metadata.name}')
kubectl exec -n campus "$POD" -- sh -c 'kill 1'; sleep 75
kubectl exec -n campus "$POD" -- sh -c 'kill 1'; sleep 30
kubectl get pod -n campus "$POD"
```

Résultat attendu : `RESTARTS` vaut `2`.

Consulte les alertes dans Prometheus, puis dans Alertmanager :

```bash
curl -s http://localhost:9090/api/v1/alerts | jq -r '.data.alerts[] | select(.labels.alertname | test("^Campus|^Cluster")) | "\(.labels.alertname)\t\(.state)\t\(.annotations.summary)"'
kubectl port-forward -n monitoring svc/kube-prometheus-stack-alertmanager 9093:9093 > /dev/null 2>&1 &
sleep 3; curl -s http://localhost:9093/api/v2/alerts | jq -r '.[] | select(.labels.alertname | test("^Campus|^Cluster")) | "\(.labels.alertname)\t\(.status.state)"'
```

Résultat attendu : les 3 alertes en `firing` dans Prometheus (`CampusRafaleErreursHTTP` peut rester `pending` pendant sa minute de `for`), puis `active` dans Alertmanager.

> **❓ À toi de répondre**
> Les 30 refus 403 apparaissent-ils aussi ailleurs que dans Prometheus ? Retrouve-les, puis explique la différence entre ce que t'apporte la métrique et ce que t'apporte l'autre source.

<details>
<summary><strong>💡 Indice : alerte et enquête</strong></summary>

Tu as activé une autre source à l'Exercice 3, sur `k8s-control`, qui enregistre chaque lecture de Secret avec son code retour. Adapte la commande `grep … | jq` de l'Exercice 3, Étape 2 pour filtrer les réponses `403` sur la ressource `secrets`, puis compte-les. Demande-toi ensuite laquelle des deux sources te réveille, et laquelle te permet de savoir **qui** a agi.

</details>

<details>
<summary><strong>💡 Indice : <code>RESTARTS</code> reste à 0 ou 1</strong></summary>

Le second `kill 1` doit viser le **même** pod, une fois qu'il a redémarré (d'où les 75 secondes : le backend met environ une minute à redevenir prêt). Si le premier `kubectl exec` a échoué parce que le conteneur n'était pas encore prêt, attends `kubectl get pod -n campus "$POD"` à `1/1`, puis relance seulement le second `kill`.

</details>

---

## Et pour l'atelier suivant ?

Tu vois désormais les gestes d'un attaquant **de l'extérieur** du conteneur : requêtes HTTP, événements, appels à l'API, volumes. Mais un `cat /etc/shadow` dans un conteneur ne fait ni une erreur HTTP ni une ligne de log applicatif. À l'atelier 11, Falco observera les **appels système** de chaque nœud et routera ses alertes vers ce même Loki. Tu rejoueras l'attaque de l'intérieur, tu la corréleras avec l'audit log, tu déploieras le chart durci de l'atelier 09 pour la rendre inefficace, puis tu automatiseras toute la chaîne dans un pipeline.

L'atelier 11 repart de son propre starter, qui réinstalle au besoin Loki, kube-prometheus-stack, event-exporter, le ServiceMonitor et les règles d'alerte, et active l'audit de l'API server : tu peux garder ton travail, son script sauvegarde ta copie dans `~/campus-app.sauvegarde-<date>` avant de la recréer.

## Nettoyage

Si tu enchaînes avec l'atelier 11, laisse Loki, kube-prometheus-stack, le ServiceMonitor, les règles d'alerte et l'audit de l'API server en place : son script les réutilise au lieu de les réinstaller (l'atelier 11 retire l'audit dans son propre nettoyage). Tu peux fermer les port-forwards : l'Étape 0 de l'atelier 11 les rouvre.

```bash
pkill -f "kubectl port-forward" || true
```

<details>
<summary><strong>Nettoyage complet (si tu t'arrêtes ici)</strong></summary>

Sur **`k8s-control`**, restaure le manifest d'origine de l'API server (l'audit s'arrête) :

```bash
sudo test -f /root/kube-apiserver.yaml.avant-audit && sudo cp /root/kube-apiserver.yaml.avant-audit /etc/kubernetes/manifests/kube-apiserver.yaml
sleep 60; until sudo crictl ps --name kube-apiserver --state running -q | grep -q .; do sleep 5; done; echo "API server relancé"
sudo rm -rf /etc/kubernetes/audit /var/log/kubernetes/audit /root/kube-apiserver.yaml.avant-audit
```

Sur **`bootstrap`** :

```bash
pkill -f "kubectl port-forward" || true
kubectl delete -f ~/campus-app/securite/module4/campus-alertes.yaml --ignore-not-found
kubectl delete -f ~/campus-app/securite/module4/campus-servicemonitor.yaml --ignore-not-found
kubectl delete -f ~/campus-app/securite/module4/event-exporter.yaml --ignore-not-found
kubectl delete pod campus-image-inconnue -n campus --ignore-not-found
helm uninstall kube-prometheus-stack -n monitoring
helm uninstall loki -n monitoring
helm uninstall campus -n campus
kubectl get crd -o name | grep monitoring.coreos.com | xargs -r kubectl delete
kubectl delete ns monitoring campus --ignore-not-found
```

Conserve `~/campus-app/securite/module4/` : ce sont les preuves de ton travail.

</details>

## Points clés

- Les logs des pods doivent quitter les pods : Promtail et Loki les conservent hors de portée de l'attaquant, et LogQL les transforme en chiffres (codes HTTP, pics de `404`).
- Les événements Kubernetes expirent au bout d'une heure : un collecteur les conserve, avec un ClusterRole limité aux `events` (jamais `*/*`).
- L'audit de l'API server se configure au niveau `Metadata` pour les Secrets : on sait qui a lu quoi, sans écrire la valeur dans les logs.
- Une métrique donne l'**alerte**, l'audit log donne l'**enquête** : les deux se complètent.
- Une règle d'alerte se teste comme un code : on déclenche l'attaque qu'elle doit détecter et on vérifie qu'elle passe en `firing`.

## Critères de validation

- [ ] Loki renvoie les lignes `PATCH /api/internships` du frontend et le décompte par code HTTP contient `{"status":"404"}`.
- [ ] L'événement `Failed … campus-image-inconnue` exporté par event-exporter est retrouvé dans Loki, et `kubectl auth can-i list secrets --as=system:serviceaccount:monitoring:event-exporter -A` renvoie `no`.
- [ ] Sur `k8s-control`, l'audit log contient la lecture de `campus-postgres-secret` (code `200`) et la tentative refusée du ServiceAccount `campus:default` (code `403`), et `grep -c POSTGRES_PASSWORD` renvoie `0`.
- [ ] `promql 'up{namespace="campus"}'` renvoie deux cibles à `1`.
- [ ] `curl …/api/v1/alerts` montre `CampusRafaleErreursHTTP`, `CampusRedemarragesConteneur` et `ClusterRefusAPIServer` en `firing`.
