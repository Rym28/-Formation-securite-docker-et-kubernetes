# Lab 03 — Audit régulier : benchmarks, revues de configuration et d'images


## Points clés

- kube-bench évalue la conformité CIS et produit des rapports actionnables avec des reméditations spécifiques
- Checkov analyse les manifestes Kubernetes pour détecter les mauvaises configurations de sécurité
- L'audit RBAC identifie les permissions excessives avant qu'elles ne soient exploitées
- Rechercher les pods en root est un audit de sécurité basique qui doit se faire régulièrement
- Automatiser les audits via CronJob garantit une surveillance continue sans dépendance humaine

---

## Objectif

L'audit régulier est la vérification que les défenses sont toujours en place. Les configurations dérivent, les règles RBAC s'accumulent, les images vieillissent. Sans audit systématique, le cluster se dégrade progressivement vers un état non sécurisé. Ce lab automatise ces vérifications.

Tu vas :
- Exécuter kube-bench pour évaluer la conformité CIS Kubernetes Benchmark
- Utiliser Checkov pour auditer les manifestes déployés
- Auditer les permissions RBAC excessives
- Identifier les pods qui tournent en root
- Créer un CronJob d'audit automatique

---

## Étape 1 — Audit CIS avec kube-bench

**Objectif :** exécuter kube-bench pour évaluer la conformité du cluster aux recommandations CIS Kubernetes, détecter les mauvaises configurations de sécurité et identifier précisément les écarts à corriger afin de renforcer la posture de sécurité globale du cluster.

* Analyser automatiquement les composants du cluster (API server, kubelet, etc.)
* Identifier les contrôles en échec (FAIL) et les points à vérifier (WARN)
* Mettre en évidence les mauvaises pratiques ou configurations non sécurisées
* Fournir des recommandations de remédiation basées sur les benchmarks CIS
* Prioriser les actions correctives pour réduire les risques de sécurité
* Établir un état de référence (baseline) pour le suivi de la conformité dans le temps

```bash
# Exécuter kube-bench comme pod sur le cluster
kubectl apply -f - << 'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: kube-bench
  namespace: default
spec:
  hostPID: true
  nodeSelector:
    node-role.kubernetes.io/control-plane: ""
  tolerations:
  - key: node-role.kubernetes.io/control-plane
    effect: NoSchedule
  restartPolicy: Never
  containers:
  - name: kube-bench
    image: aquasec/kube-bench:latest
    command: ["kube-bench", "--json"]
    volumeMounts:
    - name: var-lib-etcd
      mountPath: /var/lib/etcd
      readOnly: true
    - name: etc-kubernetes
      mountPath: /etc/kubernetes
      readOnly: true
    - name: usr-bin
      mountPath: /usr/local/mount-from-host/bin
      readOnly: true
  volumes:
  - name: var-lib-etcd
    hostPath:
      path: /var/lib/etcd
  - name: etc-kubernetes
    hostPath:
      path: /etc/kubernetes
  - name: usr-bin
    hostPath:
      path: /usr/bin
YAML

kubectl wait --for=condition=PodSucceeded pod/kube-bench --timeout=120s 2>/dev/null || \
  kubectl wait --for=condition=Ready pod/kube-bench --timeout=60s

# Récupérer les résultats — se concentrer sur les FAILs
kubectl logs kube-bench | grep -E "FAIL|WARN|PASS" | head -30
```

<details open>
<summary><strong>Point de contrôle — Qu'est-ce que le CIS Kubernetes Benchmark ?</strong></summary>

Choisir la bonne réponse :

- A) Un outil développé par la CNCF pour mesurer les performances du cluster
- B) Un ensemble de recommandations de configuration de sécurité développé par le Center for Internet Security, auditable automatiquement
- C) Un standard légal obligatoire pour les clusters en production en Europe

<details>
<summary>Réponse</summary>

**B — recommandations de configuration de sécurité CIS.**

Le CIS Benchmark est un standard de facto pour durcir les systèmes. La version Kubernetes couvre l'API server, etcd, kubelet, les fichiers de configuration, et les politiques réseau. kube-bench automatise la vérification de ces recommandations et produit des résultats actionnables avec les remédiations exactes à appliquer.

</details>
</details>

---

## Étape 2 — Auditer les permissions RBAC excessives

**Objectif :** détecter les ServiceAccounts disposant de permissions excessives pouvant être exploitées en cas de compromission, afin de réduire les risques d’escalade de privilèges dans le cluster.

* Identifier les ServiceAccounts liés à des rôles ou ClusterRoles trop permissifs (ex : `*`, accès aux secrets)
* Détecter les bindings accordant des droits étendus à des workloads non critiques
* Mettre en évidence les risques d’accès non autorisé aux ressources sensibles
* Appliquer le principe du moindre privilège en ajustant les rôles et permissions
* Réduire la surface d’attaque en limitant les accès inutiles
* Renforcer la sécurité globale du cluster en contrôlant les identités Kubernetes

```bash
# Lister tous les ServiceAccounts avec des droits cluster-admin
echo "=== ServiceAccounts avec cluster-admin ==="
kubectl get clusterrolebindings -o json | python3 -c "
import json, sys
data = json.load(sys.stdin)
for item in data['items']:
    if item['roleRef']['name'] == 'cluster-admin':
        for s in item.get('subjects', []):
            if s.get('kind') == 'ServiceAccount':
                print(f'  {s[\"namespace\"]}/{s[\"name\"]} via {item[\"metadata\"][\"name\"]}')
"

# Lister les wildcards dans les ClusterRoles non-system
echo "=== ClusterRoles avec wildcards ==="
kubectl get clusterroles -o json | python3 -c "
import json, sys
data = json.load(sys.stdin)
for item in data['items']:
    name = item['metadata']['name']
    if name.startswith('system:'): continue
    for rule in item.get('rules', []):
        if '*' in rule.get('verbs',[]) or '*' in rule.get('resources',[]):
            print(f'  {name}: {rule}')
" | head -20

# ServiceAccounts sans tokens montés (bonne pratique)
echo "=== ServiceAccounts avec automount désactivé ==="
kubectl get serviceaccounts --all-namespaces -o json | python3 -c "
import json, sys
data = json.load(sys.stdin)
count = 0
for sa in data['items']:
    if sa.get('automountServiceAccountToken') == False:
        count += 1
        print(f'  {sa[\"metadata\"][\"namespace\"]}/{sa[\"metadata\"][\"name\"]}')
print(f'Total: {count} ServiceAccounts avec automount désactivé')
"
```

---

## Étape 3 — Identifier les pods en root

**Objectif :** lister tous les pods s’exécutant avec l’utilisateur root dans le cluster, afin d’identifier les workloads à risque et appliquer en priorité les mesures de durcissement.

* Repérer les pods qui ont un **`securityContext` permissif** (`runAsNonRoot: false`)
* Prioriser les corrections pour réduire les risques liés à l’exécution en root
* Appliquer le principe du moindre privilège sur les containers
* Prévenir l’exploitation d’éventuelles vulnérabilités qui nécessitent des droits root
* Établir une base pour durcir progressivement tous les pods du cluster

```bash
echo "=== Pods qui tournent potentiellement en root ==="
kubectl get pods --all-namespaces -o json | python3 -c "
import json, sys
data = json.load(sys.stdin)
for pod in data['items']:
    ns = pod['metadata']['namespace']
    name = pod['metadata']['name']
    spec = pod.get('spec', {})
    pod_sc = spec.get('securityContext', {})

    if ns.startswith('kube-'): continue

    for container in spec.get('containers', []):
        c_sc = container.get('securityContext', {})
        run_as_non_root = c_sc.get('runAsNonRoot', pod_sc.get('runAsNonRoot', False))
        run_as_user = c_sc.get('runAsUser', pod_sc.get('runAsUser', None))

        if not run_as_non_root and (run_as_user is None or run_as_user == 0):
            print(f'  {ns}/{name}/{container[\"name\"]} — runAsNonRoot non configuré')
" | head -20
```

---

## Étape 4 — CronJob d'audit automatique

**Objectif :** planifier des audits de sécurité automatiques et réguliers via un CronJob afin de maintenir la conformité du cluster aux bonnes pratiques, détecter rapidement les écarts et assurer un suivi continu de la posture de sécurité.

* Exécuter périodiquement des scans comme kube-bench ou des contrôles personnalisés
* Générer des rapports structurés pour suivre les tendances et identifier les régressions
* Automatiser la surveillance de la conformité sans intervention manuelle
* Détecter rapidement les nouvelles vulnérabilités ou configurations non conformes
* Renforcer la gouvernance et faciliter le reporting pour les équipes de sécurité
* Établir un cycle continu de vérification et de remédiation pour le cluster

```bash
kubectl apply -f - << 'YAML'
apiVersion: batch/v1
kind: CronJob
metadata:
  name: rbac-audit
  namespace: default
spec:
  schedule: "* * * * *"  # Every minute
  jobTemplate:
    spec:
      template:
        spec:
          serviceAccountName: default
          restartPolicy: OnFailure
          containers:
          - name: audit
            image: bitnami/kubectl:latest
            command:
              - /bin/sh
              - -c
              - |
                LOG_FILE=/tmp/rbac-audit.log
                echo "=== Audit RBAC $(date) ===" >> $LOG_FILE
                echo "ServiceAccounts avec cluster-admin:" >> $LOG_FILE
                kubectl get clusterrolebindings -o json | jq -r '
                  .items[] | select(.roleRef.name=="cluster-admin") |
                  .subjects[]? | select(.kind=="ServiceAccount") |
                  "\(.namespace)/\(.name)"
                ' >> $LOG_FILE
                echo "Pods sans runAsNonRoot (hors kube-system):" >> $LOG_FILE
                kubectl get pods --all-namespaces -o json | jq -r '
                  .items[] | select(.metadata.namespace != "kube-system") |
                  select(.spec.securityContext.runAsNonRoot != true) |
                  "\(.metadata.namespace)/\(.metadata.name)"
                ' >> $LOG_FILE
                echo "Audit finished at $(date)" >> $LOG_FILE
                cat $LOG_FILE
YAML

kubectl get cronjob rbac-audit
```

<details open>
<summary><strong>Point de contrôle — Pourquoi automatiser les audits via CronJob ?</strong></summary>

Choisir la bonne réponse :

- A) Pour économiser du temps — les audits manuels prennent trop longtemps
- B) Pour garantir une surveillance continue sans dépendance humaine — les configurations dérivent entre deux audits manuels
- C) Requis par les certifications SOC2

<details>
<summary>Réponse</summary>

**B — surveillance continue sans dépendance humaine.**

Les configurations dérivent : un développeur ajoute un RoleBinding excessif, une mise à jour introduit un pod en root, une migration crée un ServiceAccount avec trop de droits. Sans audit automatique régulier, ces dérives s'accumulent. Un CronJob d'audit hebdomadaire garantit que les régressions sont détectées rapidement, indépendamment de la charge opérationnelle de l'équipe.

</details>
</details>

---

## Nettoyage

```bash
kubectl delete pod kube-bench 2>/dev/null || true
kubectl delete cronjob rbac-audit 2>/dev/null || true
```

## Ce qui vient de se passer

Tu as exécuté kube-bench pour évaluer la conformité CIS, audité les permissions RBAC excessives, identifié les pods qui tournent en root, et automatisé ces vérifications dans un CronJob hebdomadaire. L'audit régulier transforme la sécurité d'un état ponctuel en un processus continu.

---

## Points clés

- kube-bench évalue la conformité CIS et produit des remédiations spécifiques pour chaque check
- Chercher les ServiceAccounts avec cluster-admin est le premier audit RBAC à effectuer
- Les pods sans runAsNonRoot dans des namespaces applicatifs sont des régressions à corriger
- Automatiser les audits via CronJob garantit une détection continue des dérives de configuration
- L'audit régulier est la boucle de rétroaction qui maintient le niveau de sécurité dans le temps
