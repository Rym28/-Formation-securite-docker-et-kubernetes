# Lab 04 — Limiter l'impact d'une compromission et améliorer en continu

---

## Objectif

> **Module Dawan : 5 — Limiter l'impact d'une compromission et améliorer en continu** · **Objectifs visés : 2 et 4 (réemploi de 1 et 3 dans le plan final)** · **Durée indicative : 3 h 00**

Un matin, une faille de désérialisation est publiée pour une bibliothèque Java : un attaquant obtient un shell dans un pod `campus-backend`. Dans le Campus Summer Portal tel qu'il est livré, ce shell tourne en **root**, lit le mot de passe PostgreSQL dans ses variables d'environnement, possède un token d'API Kubernetes et peut joindre **n'importe quel pod du cluster**, l'API server et Internet. La compromission d'un seul conteneur devient celle de toute la plateforme.

On ne peut pas garantir qu'aucun pod ne sera jamais compromis. On peut en revanche décider **jusqu'où** l'attaquant ira, et **combien de temps** la faille restera ouverte.

Tu vas :
- simuler la compromission de `campus-backend` et mesurer son rayon d'impact, puis le réduire (cloisonnement réseau, quotas, ServiceAccount sans token, `securityContext`, PDB et répartition sur les nœuds) ;
- inventorier et scanner les images réellement exécutées, prioriser les CVE, mettre à jour sans coupure et revenir en arrière ;
- planifier la mise à jour du cluster et maintenir un nœud (`drain` / `uncordon`) en respectant les PodDisruptionBudgets ;
- auditer le cluster (kube-bench, benchmark CIS), l'hôte Docker (Docker Bench), le chart et les images, et programmer ces audits ;
- construire, dans l'atelier final, un **plan de durcissement par étapes** de campus-app et sa **feuille de route d'amélioration continue**.

**La règle : concevoir pour la compromission, pas seulement contre elle. Un pod compromis doit rester un incident local, et chaque faille connue doit avoir une date de fermeture.**

---

## Le fil rouge — Campus Summer Portal

Le portail de stages de l'Université Horizon est une application trois tiers : le navigateur appelle le **frontend NGINX** (`nginx-unprivileged`, port 8080), qui relaie `/api/*` et `/actuator/*` vers le **backend Spring Boot** (port 8080 : `/api/dashboard`, `/api/internships`, `/api/applications`, `/actuator/health`, `/actuator/prometheus`), qui lit et écrit dans **PostgreSQL** (port 5432). En local, Docker Compose ajoute pgAdmin et Prometheus.

| Composant | Image (chart / compose) | Port | Ce que l'atelier en fait |
| :--- | :--- | :--- | :--- |
| Frontend | `regaieg/campus:frontend-1.0.0` | 8080 | Point d'entrée ; durci et répliqué (3) |
| Backend | `regaieg/campus:backend-1.0.0` | 8080 | **Pod compromis** de la Partie A ; durci, répliqué (3), épinglé par digest |
| Base de données | `postgres:16-alpine` | 5432 | Montée de version ; révèle le risque `emptyDir` |
| pgAdmin (compose) | `dpage/pgadmin4:latest` | 5050 | Audité dans le plan final |
| Prometheus (compose) | `prom/prometheus:latest` | 9090 | Audité dans le plan final |

Tout se passe dans le namespace **`campus`** du cluster kubeadm de la formation, à partir de ta copie de travail `~/campus-app`.

---

## Prérequis — Vérifier un départ propre

**Environnement :** EC2 de lab avec Docker, `kubectl`, Helm, `jq`, `git`, et le cluster kubeadm **1 control plane + 2 workers avec Calico** créé dans [`labs/00-Installation-Cluster/`](../00-Installation-Cluster/README.md).

> **⚠️ Le CNI doit appliquer les NetworkPolicies.** Calico le fait. Avec un autre CNI comme Flannel, les NetworkPolicies de la Partie A seront **acceptées mais ignorées** : la Partie A semblera réussie alors que rien n'est filtré. Utilise le cluster de `labs/00-Installation-Cluster/`.

1. Vérifie les outils et le cluster :

```bash
kubectl version --client
helm version --short
docker version --format 'Docker {{.Server.Version}}'
jq --version
kubectl get nodes -o wide                                   # 3 nœuds Ready, aucun SchedulingDisabled
kubectl get pods -n calico-system -l k8s-app=calico-node    # 3 pods Running
```

2. Installe Trivy en version épinglée s'il est absent ou dans une autre version :

```bash
trivy --version 2>/dev/null | head -1
curl -sfL https://raw.githubusercontent.com/aquasecurity/trivy/v0.58.1/contrib/install.sh \
  | sudo sh -s -- -b /usr/local/bin v0.58.1
trivy --version | head -1      # Version: 0.58.1
```

3. Récupère campus-app et repars du **chart d'origine** (ton travail des ateliers précédents est sauvegardé, pas effacé ; ton éventuel `securite/RISQUES.md` du Lab 01 est conservé) :

```bash
[ -d ~/formation ] || git clone <URL_DU_DEPOT_DE_FORMATION> ~/formation
[ -d ~/campus-app ] || cp -r ~/formation/campus-app ~/campus-app

if ! diff -rq ~/formation/campus-app/campus-chart ~/campus-app/campus-chart >/dev/null 2>&1; then
  mv ~/campus-app/campus-chart ~/campus-app/campus-chart.avant-lab04-$(date +%Y%m%d%H%M)
  cp -r ~/formation/campus-app/campus-chart ~/campus-app/campus-chart
  echo "Chart réinitialisé (ancienne version sauvegardée)"
fi
mkdir -p ~/campus-app/securite/lab04 /tmp/lab04
ls ~/campus-app/securite/
```

4. Repère et supprime les restes d'un passage précédent :

```bash
helm list -n campus
kubectl get ns campus autre-equipe audit 2>/dev/null
docker ps -a --filter name=campus-pg-audit --format '{{.Names}}'
kubectl get constraints 2>/dev/null | head      # contraintes Gatekeeper éventuelles (Lab 02)
```

S'il reste quelque chose :

```bash
helm uninstall campus -n campus 2>/dev/null
kubectl delete ns campus autre-equipe audit --ignore-not-found --wait
docker rm -f campus-pg-audit 2>/dev/null
for n in $(kubectl get nodes -o name); do kubectl uncordon "$n"; done
```

> **💡 Gatekeeper installé ?** Des contraintes en mode `deny` peuvent refuser le chart d'origine (backend en root). Passe-les en mode audit le temps de l'atelier, tu les remettras en `deny` au Nettoyage :
> ```bash
> kubectl get constraints -o name | xargs -r -I{} kubectl patch {} --type merge -p '{"spec":{"enforcementAction":"dryrun"}}'
> ```

---

## Partie A — Cloisonner pour contenir une compromission (≈ 45 min)

### Étape 1 — Déployer campus-app tel que livré

**Objectif :** disposer de l'environnement d'origine, avant tout durcissement.

```bash
helm install campus ~/campus-app/campus-chart -n campus --create-namespace --set ingress.enabled=false
kubectl rollout status deployment/campus-backend -n campus --timeout=240s
kubectl get pods -n campus -o wide
```

Prépare un petit script de port-forward (tu le relanceras à chaque redémarrage des pods frontend), puis ouvre le portail :

```bash
cat > ~/campus-app/securite/lab04/pf.sh << 'EOF'
#!/usr/bin/env bash
# (Re)lance le port-forward vers le frontend campus en arrière-plan
pkill -f "port-forward -n campus svc/campus-frontend" 2>/dev/null
nohup kubectl port-forward -n campus svc/campus-frontend 8080:8080 >/tmp/lab04/pf.log 2>&1 &
sleep 3
curl -s -o /dev/null -w "Frontend : HTTP %{http_code}\n" http://localhost:8080/
EOF
bash ~/campus-app/securite/lab04/pf.sh
curl -s http://localhost:8080/api/dashboard | jq .
```

Résultat attendu : `Frontend : HTTP 200` et un JSON de tableau de bord.

Déploie aussi l'application d'une **autre équipe**, dans un autre namespace, pour mesurer la propagation latérale :

```bash
kubectl create namespace autre-equipe
kubectl create deployment web -n autre-equipe --image=nginxinc/nginx-unprivileged:1.27-alpine
kubectl expose deployment web -n autre-equipe --port 8080
kubectl rollout status deployment/web -n autre-equipe
```

### Étape 2 — Simuler la compromission de campus-backend

**Objectif :** mesurer ce qu'un attaquant peut atteindre depuis un pod backend compromis.

Le script ci-dessous joue le rôle de l'attaquant **avec des tests inoffensifs** : il lit son identité, cherche le token du ServiceAccount, tente d'écrire dans le système de fichiers et ouvre de simples connexions TCP (aucune donnée n'est envoyée).

```bash
cat > ~/campus-app/securite/lab04/rayon-impact.sh << 'EOF'
#!/usr/bin/env bash
# Ce qu'un attaquant peut faire depuis un pod campus-backend compromis (tests inoffensifs)
kubectl exec -n campus deploy/campus-backend -c backend -- bash -c '
echo "Identité              : $(id)"
if [ -d /var/run/secrets/kubernetes.io/serviceaccount ]; then t=PRÉSENT; else t=absent; fi
echo "Token ServiceAccount  : $t"
if touch /app/.test-ecriture 2>/dev/null; then w=POSSIBLE; rm -f /app/.test-ecriture; else w=refusée; fi
echo "Écriture dans /app    : $w"
echo "Mots de passe en env  : $(env | grep -c PASSWORD)"
echo "Connexions TCP sortantes :"
for cible in campus-postgres:5432 campus-frontend:8080 web.autre-equipe:8080 kubernetes.default:443 example.com:80; do
  if timeout 3 bash -c "</dev/tcp/${cible%:*}/${cible#*:}" 2>/dev/null; then r=OUVERT; else r=BLOQUÉ; fi
  printf "   %-26s %s\n" "$cible" "$r"
done'
EOF
bash ~/campus-app/securite/lab04/rayon-impact.sh | tee /tmp/lab04/rayon-avant.txt
```

Résultat attendu (état livré) :

```text
Identité              : uid=0(root) gid=0(root) groups=0(root)
Token ServiceAccount  : PRÉSENT
Écriture dans /app    : POSSIBLE
Mots de passe en env  : 1
Connexions TCP sortantes :
   campus-postgres:5432       OUVERT
   campus-frontend:8080       OUVERT
   web.autre-equipe:8080      OUVERT
   kubernetes.default:443     OUVERT
   example.com:80             OUVERT
```

Regarde aussi ce que le token permet aujourd'hui, et ce que vaut la séparation par namespace :

```bash
kubectl auth can-i --list -n campus --as=system:serviceaccount:campus:default | head -8
kubectl get networkpolicy -A
```

> **Pourquoi c'est grave :** le namespace `campus` n'est qu'un **classement**, pas une frontière : sans NetworkPolicy, `web.autre-equipe` est joignable. Le token donne aujourd'hui peu de droits, mais il suffit qu'un jour quelqu'un lie un rôle trop large au ServiceAccount `default` pour que l'attaquant pilote le cluster. Enfin, root dans le conteneur rapproche l'attaquant d'une évasion vers le nœud.

Note dans `/tmp/lab04/rayon-avant.txt` tout ce qui est OUVERT sans raison métier : seul `campus-postgres:5432` est un flux légitime du backend.

### Étape 3 — Poser les garde-fous du namespace

**Objectif :** borner ce que le namespace `campus` peut consommer et ce qui peut y être admis.

Ces réglages relèvent de **l'équipe plateforme**, pas du chart de l'application : ils restent en place même si l'application est redéployée par une équipe pressée. Tu les ranges donc dans `~/campus-app/securite/lab04/`.

1. Applique Pod Security Admission : `baseline` en **enforce** (bloque privileged, hostPID, hostNetwork, hostPath…), `restricted` en **warn** et **audit** pour voir ce qu'il reste à corriger sans casser l'application :

```bash
kubectl label namespace campus --overwrite \
  pod-security.kubernetes.io/enforce=baseline \
  pod-security.kubernetes.io/enforce-version=v1.30 \
  pod-security.kubernetes.io/warn=restricted \
  pod-security.kubernetes.io/audit=restricted
```

Résultat attendu : `namespace/campus labeled`, sans avertissement `existing pods … violate the new PodSecurity enforce level` (les pods actuels respectent `baseline`). Le niveau `restricted` en `warn` s'exprimera à chaque création ou modification de workload : tu le verras à l'Étape 5.

<details open>
<summary><strong>Point de contrôle — Pourquoi <code>baseline</code> en enforce et pas directement <code>restricted</code> ?</strong></summary>

- A) Parce que `restricted` n'existe pas en version 1.30
- B) Parce que l'image backend d'origine tourne en root : `restricted` en enforce bloquerait la recréation de ses pods ; on corrige d'abord les workloads, on durcit l'enforcement ensuite
- C) Parce que `baseline` est plus strict que `restricted`

<details>
<summary>Réponse</summary>

**B.** `baseline` interdit ce qui est activement dangereux sans exiger de modifier l'application. `restricted` exige `runAsNonRoot`, `allowPrivilegeEscalation: false`, `capabilities.drop: ["ALL"]` et un profil seccomp. On l'active d'abord en `warn`/`audit` pour mesurer l'écart, puis en `enforce` une fois les workloads corrigés : c'est une phase de ton plan de durcissement.

</details>
</details>

2. Plafonne les ressources (ResourceQuota) et impose des valeurs par défaut (LimitRange) :

```bash
cat > ~/campus-app/securite/lab04/namespace-campus.yaml << 'EOF'
apiVersion: v1
kind: ResourceQuota
metadata:
  name: campus-quota
  namespace: campus
spec:
  hard:
    pods: "15"
    requests.cpu: "2"
    requests.memory: 2Gi
    limits.cpu: "4"
    limits.memory: 4Gi
    services: "10"
    secrets: "15"
    configmaps: "15"
    persistentvolumeclaims: "3"
---
apiVersion: v1
kind: LimitRange
metadata:
  name: campus-limites
  namespace: campus
spec:
  limits:
    - type: Container
      default:            # limite appliquée si le conteneur n'en déclare pas
        cpu: 200m
        memory: 128Mi
      defaultRequest:     # request appliquée si le conteneur n'en déclare pas
        cpu: 50m
        memory: 64Mi
      max:
        cpu: "1"
        memory: 1Gi
EOF
kubectl apply --dry-run=server -f ~/campus-app/securite/lab04/namespace-campus.yaml
kubectl apply -f ~/campus-app/securite/lab04/namespace-campus.yaml
kubectl describe resourcequota campus-quota -n campus
```

3. Neutralise le ServiceAccount `default` du namespace : tout pod qui l'utilise (ici PostgreSQL) ne reçoit plus de token.

```bash
kubectl patch serviceaccount default -n campus -p '{"automountServiceAccountToken": false}'
```

4. Vérifie le plafond : simule une inondation de pods (ce que ferait un jeton CI volé ou un compte développeur compromis ayant les droits `edit` sur le namespace) :

```bash
kubectl create deployment inondation -n campus --image=busybox:1.36 --replicas=30 -- sleep 3600
sleep 15
kubectl get deployment inondation -n campus
kubectl get events -n campus --field-selector reason=FailedCreate --sort-by=.lastTimestamp | tail -3
kubectl describe resourcequota campus-quota -n campus | grep -E "pods|limits.cpu"
kubectl delete deployment inondation -n campus
```

Résultat attendu : le Deployment plafonne à une dizaine de pods (`READY 10/30` environ, selon ce qui reste du quota) et les événements contiennent `exceeded quota: campus-quota`. Le reste du cluster n'a rien senti.

<details open>
<summary><strong>Point de contrôle — En quoi un ResourceQuota limite-t-il le rayon d'impact ?</strong></summary>

- A) Il empêche l'attaquant d'accéder au réseau
- B) Un attaquant qui contrôle le namespace ne peut pas consommer assez de pods, de CPU ou de mémoire pour priver les autres namespaces de ressources
- C) Il chiffre les données du namespace

<details>
<summary>Réponse</summary>

**B.** Sans quota, un namespace compromis peut lancer des centaines de pods (minage de cryptomonnaie, déni de service) et faire tomber les nœuds partagés. Le quota borne l'incident à ce qui est alloué au namespace. Le LimitRange garantit en plus que chaque conteneur a des limites, même si son auteur les a oubliées.

</details>
</details>

### Étape 4 — Cloisonner le réseau : refus par défaut, puis flux explicites

**Objectif :** n'autoriser que les flux métier frontend → backend → PostgreSQL, et le DNS.

La matrice de flux attendue est courte : tout ce qui n'y figure pas doit être refusé.

| Source | Destination | Port | Raison |
| :--- | :--- | :--- | :--- |
| N'importe où (Ingress, port-forward) | `campus-frontend` | 8080 | Point d'entrée des utilisateurs |
| `campus-frontend` | `campus-backend` | 8080 | Proxy `/api` |
| `campus-backend` | `campus-postgres` | 5432 | Accès base |
| Tous les pods de `campus` | `kube-dns` (`kube-system`) | 53 UDP/TCP | Résolution des noms de Services |

```bash
cat > ~/campus-app/securite/lab04/networkpolicies.yaml << 'EOF'
# 1. Tout est refusé, en entrée comme en sortie
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: default-deny-all
  namespace: campus
spec:
  podSelector: {}
  policyTypes: ["Ingress", "Egress"]
---
# 2. DNS vers CoreDNS uniquement
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-dns-egress
  namespace: campus
spec:
  podSelector: {}
  policyTypes: ["Egress"]
  egress:
    - to:
        - namespaceSelector:
            matchLabels:
              kubernetes.io/metadata.name: kube-system
          podSelector:
            matchLabels:
              k8s-app: kube-dns
      ports:
        - { protocol: UDP, port: 53 }
        - { protocol: TCP, port: 53 }
---
# 3. Frontend : reçoit sur 8080, ne parle qu'au backend
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: campus-frontend
  namespace: campus
spec:
  podSelector:
    matchLabels:
      app.kubernetes.io/name: campus-frontend
  policyTypes: ["Ingress", "Egress"]
  ingress:
    - ports:
        - { protocol: TCP, port: 8080 }
  egress:
    - to:
        - podSelector:
            matchLabels:
              app.kubernetes.io/name: campus-backend
      ports:
        - { protocol: TCP, port: 8080 }
---
# 4. Backend : reçoit du frontend, ne parle qu'à PostgreSQL
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: campus-backend
  namespace: campus
spec:
  podSelector:
    matchLabels:
      app.kubernetes.io/name: campus-backend
  policyTypes: ["Ingress", "Egress"]
  ingress:
    - from:
        - podSelector:
            matchLabels:
              app.kubernetes.io/name: campus-frontend
      ports:
        - { protocol: TCP, port: 8080 }
  egress:
    - to:
        - podSelector:
            matchLabels:
              app.kubernetes.io/name: campus-postgres
      ports:
        - { protocol: TCP, port: 5432 }
---
# 5. PostgreSQL : reçoit du backend uniquement (aucune sortie : default-deny)
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: campus-postgres
  namespace: campus
spec:
  podSelector:
    matchLabels:
      app.kubernetes.io/name: campus-postgres
  policyTypes: ["Ingress"]
  ingress:
    - from:
        - podSelector:
            matchLabels:
              app.kubernetes.io/name: campus-backend
      ports:
        - { protocol: TCP, port: 5432 }
EOF
kubectl apply --dry-run=server -f ~/campus-app/securite/lab04/networkpolicies.yaml
kubectl apply -f ~/campus-app/securite/lab04/networkpolicies.yaml
kubectl get networkpolicy -n campus
curl -s -o /dev/null -w "Portail : HTTP %{http_code}\n" http://localhost:8080/api/dashboard
```

Résultat attendu : 5 NetworkPolicies, et le portail répond toujours `HTTP 200` (le chemin métier est intact).

> **💡 Prometheus dans `monitoring` ?** Si tu as installé kube-prometheus-stack (Lab 03), son scrape de `/actuator/prometheus` est désormais refusé. Ajoute une règle d'entrée sur le backend depuis `namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: monitoring}}`, port 8080 : chaque flux ouvert doit être une décision documentée.

### Étape 5 — Durcir les workloads du chart

**Objectif :** donner à backend et frontend une identité sans token, un contexte d'exécution non-root en lecture seule, et une disponibilité qui résiste à la perte d'un nœud.

Ces réglages appartiennent à l'application : ils vont dans **ta copie du chart**.

1. Crée le fichier de valeurs durci (3 réplicas pour tenir la perte d'un nœud) :

```bash
cat > ~/campus-app/campus-chart/values-securise.yaml << 'EOF'
# Surcharge des valeurs d'origine — Lab 04
ingress:
  enabled: false
backend:
  replicaCount: 3
frontend:
  replicaCount: 3
EOF
```

2. Ajoute au chart les ServiceAccounts dédiés (sans token) et les PodDisruptionBudgets :

```bash
cat > ~/campus-app/campus-chart/templates/resilience.yaml << 'EOF'
apiVersion: v1
kind: ServiceAccount
metadata:
  name: campus-backend
  labels:
    {{- include "campus.labels" . | nindent 4 }}
automountServiceAccountToken: false
---
apiVersion: v1
kind: ServiceAccount
metadata:
  name: campus-frontend
  labels:
    {{- include "campus.labels" . | nindent 4 }}
automountServiceAccountToken: false
---
# maxUnavailable: 1 reste valable quel que soit le nombre de réplicas
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: campus-backend
  labels:
    {{- include "campus.labels" . | nindent 4 }}
spec:
  maxUnavailable: 1
  selector:
    matchLabels:
      app.kubernetes.io/name: campus-backend
---
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: campus-frontend
  labels:
    {{- include "campus.labels" . | nindent 4 }}
spec:
  maxUnavailable: 1
  selector:
    matchLabels:
      app.kubernetes.io/name: campus-frontend
EOF
```

> **⚠️ Piège : pas de PDB sur PostgreSQL ici.** Avec une seule réplique, un PDB `minAvailable: 1` (ou `maxUnavailable: 0`) rend le nœud **impossible à drainer** : la maintenance est bloquée indéfiniment. Une base de données a besoin d'une vraie haute disponibilité (réplication), pas d'un PDB décoratif : c'est une mesure de moyen terme pour ton plan.

3. Remplace le template backend par sa version durcie (ServiceAccount dédié, non-root, système de fichiers en lecture seule, répartition sur les nœuds, détails de santé masqués) :

```bash
cat > ~/campus-app/campus-chart/templates/backend.yaml << 'EOF'
apiVersion: v1
kind: ConfigMap
metadata:
  name: campus-backend-config
  labels:
    {{- include "campus.labels" . | nindent 4 }}
    app.kubernetes.io/name: campus-backend
data:
  SPRING_DATASOURCE_URL: "jdbc:postgresql://campus-postgres:5432/{{ .Values.database.credentials.database }}"
  SPRING_DATASOURCE_USERNAME: {{ .Values.database.credentials.username | quote }}
  MANAGEMENT_ENDPOINTS_WEB_EXPOSURE_INCLUDE: "health,info,metrics,prometheus"
  MANAGEMENT_ENDPOINT_HEALTH_SHOW_DETAILS: "never"
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: campus-backend
  labels:
    {{- include "campus.labels" . | nindent 4 }}
    app.kubernetes.io/name: campus-backend
    tier: backend
spec:
  replicas: {{ .Values.backend.replicaCount }}
  selector:
    matchLabels:
      app.kubernetes.io/name: campus-backend
  template:
    metadata:
      labels:
        {{- include "campus.labels" . | nindent 8 }}
        app.kubernetes.io/name: campus-backend
        tier: backend
    spec:
      serviceAccountName: campus-backend
      automountServiceAccountToken: false
      securityContext:
        runAsNonRoot: true
        runAsUser: 10001          # l'image d'origine n'a pas de USER : on l'impose ici (le JAR est lisible par tous)
        runAsGroup: 10001
        seccompProfile:
          type: RuntimeDefault
      topologySpreadConstraints:
        - maxSkew: 1
          topologyKey: kubernetes.io/hostname
          whenUnsatisfiable: ScheduleAnyway
          labelSelector:
            matchLabels:
              app.kubernetes.io/name: campus-backend
      containers:
        - name: backend
          image: "{{ .Values.backend.image.repository }}:{{ .Values.backend.image.tag }}"
          imagePullPolicy: {{ .Values.backend.image.pullPolicy }}
          ports:
            - containerPort: {{ .Values.backend.service.port }}
              name: http
          envFrom:
            - configMapRef:
                name: campus-backend-config
          env:
            - name: SPRING_DATASOURCE_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: campus-postgres-secret
                  key: POSTGRES_PASSWORD
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop: ["ALL"]
          resources:
            {{- toYaml .Values.backend.resources | nindent 12 }}
          readinessProbe:
            httpGet:
              path: /actuator/health/readiness
              port: http
            initialDelaySeconds: 15
            periodSeconds: 10
          livenessProbe:
            httpGet:
              path: /actuator/health/liveness
              port: http
            initialDelaySeconds: 20
            periodSeconds: 15
          volumeMounts:
            - name: tmp
              mountPath: /tmp       # Tomcat et la JVM écrivent dans /tmp
      volumes:
        - name: tmp
          emptyDir:
            sizeLimit: 64Mi
---
apiVersion: v1
kind: Service
metadata:
  name: campus-backend
  labels:
    {{- include "campus.labels" . | nindent 4 }}
    app.kubernetes.io/name: campus-backend
spec:
  type: {{ .Values.backend.service.type }}
  selector:
    app.kubernetes.io/name: campus-backend
  ports:
    - port: {{ .Values.backend.service.port }}
      targetPort: 8080
      name: http
EOF
```

4. **À toi :** applique le même motif à `templates/frontend.yaml` (ouvre-le avec `nano`) : ServiceAccount `campus-frontend` sans token, `runAsNonRoot` avec l'UID **101** de `nginx-unprivileged`, `seccompProfile`, `securityContext` du conteneur, `emptyDir` sur `/tmp`, `topologySpreadConstraints` sur `app.kubernetes.io/name: campus-frontend`.

<details>
<summary>Aide : bloc à insérer (n'ouvre qu'après avoir essayé)</summary>

Sous `spec:` du template de pod, avant `containers:` :

```yaml
      serviceAccountName: campus-frontend
      automountServiceAccountToken: false
      securityContext:
        runAsNonRoot: true
        runAsUser: 101
        runAsGroup: 101
        seccompProfile:
          type: RuntimeDefault
      topologySpreadConstraints:
        - maxSkew: 1
          topologyKey: kubernetes.io/hostname
          whenUnsatisfiable: ScheduleAnyway
          labelSelector:
            matchLabels:
              app.kubernetes.io/name: campus-frontend
```

Dans le conteneur `frontend`, après `resources` :

```yaml
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop: ["ALL"]
          volumeMounts:
            - name: tmp
              mountPath: /tmp       # nginx-unprivileged y écrit son PID et ses fichiers temporaires
```

Au même niveau que `containers:` (après le conteneur) :

```yaml
      volumes:
        - name: tmp
          emptyDir:
            sizeLimit: 32Mi
```

</details>

5. Valide le rendu côté serveur **avant** de déployer, puis déploie :

```bash
helm lint ~/campus-app/campus-chart -f ~/campus-app/campus-chart/values-securise.yaml
helm template campus ~/campus-app/campus-chart -n campus -f ~/campus-app/campus-chart/values-securise.yaml \
  | kubectl apply --dry-run=server -n campus -f -
```

Résultat attendu : aucune erreur ; les avertissements `would violate PodSecurity "restricted:latest"` ne citent plus que **`campus-postgres`** (backend et frontend sont conformes à `restricted`).

```bash
helm upgrade campus ~/campus-app/campus-chart -n campus -f ~/campus-app/campus-chart/values-securise.yaml
kubectl rollout status deployment/campus-backend -n campus --timeout=240s
kubectl rollout status deployment/campus-frontend -n campus --timeout=120s
kubectl get pods -n campus -o wide
kubectl get pdb -n campus
bash ~/campus-app/securite/lab04/pf.sh       # le frontend a redémarré : relance le port-forward
```

Résultat attendu : 3 pods backend et 3 pods frontend `Running`, **répartis sur les deux workers** ; `ALLOWED DISRUPTIONS` vaut 1 pour chaque PDB.

<details open>
<summary><strong>Point de contrôle — Pourquoi <code>whenUnsatisfiable: ScheduleAnyway</code> et pas <code>DoNotSchedule</code> ?</strong></summary>

- A) `DoNotSchedule` n'existe que pour l'anti-affinité
- B) Avec deux workers seulement, quand l'un est en maintenance (`cordon`), une contrainte stricte peut empêcher de replacer les pods sur l'autre : le `drain` resterait bloqué
- C) `ScheduleAnyway` répartit mieux que `DoNotSchedule`

<details>
<summary>Réponse</summary>

**B.** Une contrainte stricte (`DoNotSchedule`, ou `podAntiAffinity` en `requiredDuringScheduling…`) protège contre la concentration des réplicas, mais peut rendre un pod non planifiable quand la capacité baisse. Sur un petit cluster, la version « préférée » répartit en temps normal et laisse la maintenance se dérouler. Sur un grand cluster multi-zones, on utilise souvent `topologyKey: topology.kubernetes.io/zone` en strict.

</details>
</details>

### Étape 6 — Rejouer la compromission et comparer

**Objectif :** vérifier que le rayon d'impact a réellement diminué.

```bash
bash ~/campus-app/securite/lab04/rayon-impact.sh | tee /tmp/lab04/rayon-apres.txt
diff /tmp/lab04/rayon-avant.txt /tmp/lab04/rayon-apres.txt
```

Résultat attendu :

| Test | Avant | Après |
| :--- | :--- | :--- |
| Identité | `uid=0(root)` | `uid=10001` |
| Token ServiceAccount | PRÉSENT | absent |
| Écriture dans `/app` | POSSIBLE | refusée |
| `campus-postgres:5432` | OUVERT | OUVERT (flux légitime) |
| `campus-frontend:8080` | OUVERT | BLOQUÉ |
| `web.autre-equipe:8080` | OUVERT | BLOQUÉ |
| `kubernetes.default:443` | OUVERT | BLOQUÉ |
| `example.com:80` (Internet) | OUVERT | BLOQUÉ |
| Mots de passe en env | 1 | **1** |

> **Risque résiduel :** l'attaquant lit toujours le mot de passe PostgreSQL et peut joindre la base, car ce flux est légitime. Les réponses (compte de base aux droits minimaux, rotation du secret, chiffrement des Secrets dans etcd, gestion externe des secrets, interdiction des sorties Internet déjà acquise) iront dans ton plan de durcissement. Le cloisonnement **réduit** l'impact, il ne l'annule pas.

---

## Partie B — Mettre à jour et gérer les vulnérabilités (≈ 45 min)

### Étape 7 — Inventorier les images réellement exécutées

**Objectif :** savoir précisément quel code tourne, au digest près.

```bash
kubectl get pods -n campus -o jsonpath='{range .items[*]}{range .status.containerStatuses[*]}{.image}{"  ->  "}{.imageID}{"\n"}{end}{end}' \
  | sort -u | tee /tmp/lab04/inventaire.txt
```

Résultat attendu : trois références à **tag** (`regaieg/campus:backend-1.0.0`, `regaieg/campus:frontend-1.0.0`, `postgres:16-alpine`) et, à droite, le **digest** `sha256:…` effectivement chargé par le nœud.

> **Pourquoi c'est important :** un tag est une étiquette **mobile**. `postgres:16-alpine` désigne aujourd'hui le dernier correctif 16.x, demain un autre. Avec `imagePullPolicy: IfNotPresent`, deux nœuds peuvent exécuter deux contenus différents sous le même tag, et un registre compromis peut remplacer l'image sans que le manifest change. Seul le digest identifie un contenu de façon immuable.

### Étape 8 — Scanner et prioriser les vulnérabilités

**Objectif :** passer d'une liste brute de CVE à une liste d'actions ordonnées.

1. Scanne chaque image en cours d'exécution et compte les CVE graves, dont celles qui ont un correctif :

```bash
mkdir -p /tmp/lab04/trivy
for img in $(kubectl get pods -n campus -o jsonpath='{range .items[*]}{.spec.containers[*].image}{"\n"}{end}' | sort -u); do
  f=/tmp/lab04/trivy/$(echo "$img" | tr '/:@' '___').json
  trivy image --quiet --scanners vuln --format json --output "$f" "$img"
  jq -r --arg img "$img" '[.Results[]?.Vulnerabilities[]?] as $v
    | "\($img)\tCRITICAL=\([$v[]|select(.Severity=="CRITICAL")]|length)\tHIGH=\([$v[]|select(.Severity=="HIGH")]|length)\tcorrigeables=\([$v[]|select(.Severity=="CRITICAL" or .Severity=="HIGH")|select((.FixedVersion // "")!="")]|length)"' "$f"
done | column -t | tee /tmp/lab04/cve-avant.txt
```

2. Affiche, pour l'image la plus touchée, les CVE graves **corrigeables**, triées par score CVSS :

```bash
F=$(ls -S /tmp/lab04/trivy/*.json | head -1); echo "$F"
jq -r '.Results[]?.Vulnerabilities[]? | select(.Severity=="CRITICAL" or .Severity=="HIGH")
  | select((.FixedVersion // "")!="")
  | [.VulnerabilityID, .Severity, ((.CVSS.nvd.V3Score // "-")|tostring), .PkgName, .InstalledVersion, .FixedVersion] | @tsv' "$F" \
  | sort -t$'\t' -k3 -rn | head -10 | column -t
```

3. Priorise. La sévérité seule ne suffit pas : une CVE critique dans une bibliothèque jamais chargée, sur un composant interne, passe après une CVE haute exposée sur Internet et activement exploitée.

| Critère | Question | Où regarder |
| :--- | :--- | :--- |
| Sévérité | CVSS ≥ 9 ? ≥ 7 ? | Colonne CVSS de Trivy |
| Exploitabilité | Exploit public ? CVE listée au catalogue CISA KEV ? | <https://www.cisa.gov/known-exploited-vulnerabilities-catalog> |
| Exposition | Composant joignable depuis l'extérieur (frontend) ou interne (PostgreSQL, désormais cloisonné) ? | Matrice de flux de l'Étape 4 |
| Correctif | Version corrigée disponible ? Mise à jour d'image de base ou du code ? | Colonne `FixedVersion` |

Crée ta fiche de priorisation (tu la réutiliseras dans le plan final) :

```bash
cat > ~/campus-app/securite/lab04/PRIORISATION-CVE.md << 'EOF'
# Priorisation des vulnérabilités — campus (date : AAAA-MM-JJ)

Délais cibles : CRITICAL exposée et corrigeable → 7 jours ; CRITICAL interne ou HIGH exposée → 30 jours ;
autres → cycle de mise à jour trimestriel ; non corrigeable → exception justifiée, revue mensuelle.

| Image | Exposition | CRIT / HIGH corrigeables | CVE prioritaire (ID, CVSS) | Décision | Échéance |
| :--- | :--- | :--- | :--- | :--- | :--- |
| regaieg/campus:frontend-1.0.0 | | | | | |
| regaieg/campus:backend-1.0.0  | | | | | |
| postgres:16-alpine            | | | | | |
EOF
```

Complète les trois lignes. Décisions possibles : *mettre à jour l'image amont*, *reconstruire sur une base corrigée*, *accepter temporairement (justification + date de revue)*.

<details open>
<summary><strong>Point de contrôle — Pourquoi scanner les images en cours d'exécution et pas seulement au build ?</strong></summary>

- A) Parce que les images se modifient d'elles-mêmes après le déploiement
- B) Parce que de nouvelles CVE sont publiées chaque jour : une image propre au build peut devenir vulnérable des semaines plus tard sans qu'aucun octet ne change
- C) Parce que le scan en production est plus précis

<details>
<summary>Réponse</summary>

**B.** Le scan en CI (Lab 01, Lab 03) protège l'entrée en production ; le scan régulier de l'inventaire protège **la durée de vie** de l'image. Les deux sont nécessaires : c'est pourquoi tu programmeras ce scan à l'Étape 16.

</details>
</details>

> **💡 Variante en une commande :** `trivy k8s --include-namespaces campus --scanners vuln --report summary` interroge le cluster et scanne toutes les images d'un namespace. La boucle ci-dessus a l'avantage de montrer le lien image ↔ rapport.

### Étape 9 — Épingler par digest, mettre à jour sans coupure et revenir en arrière

**Objectif :** changer l'image du backend sans interrompre le service, puis rattraper une mise à jour ratée.

1. Récupère le digest des images backend et frontend actuellement exécutées et épingle le backend dans `values-securise.yaml` :

```bash
BACKEND_DIGEST=$(kubectl get pods -n campus -l app.kubernetes.io/name=campus-backend \
  -o jsonpath='{.items[0].status.containerStatuses[0].imageID}' | sed 's/.*@//')
FRONTEND_DIGEST=$(kubectl get pods -n campus -l app.kubernetes.io/name=campus-frontend \
  -o jsonpath='{.items[0].status.containerStatuses[0].imageID}' | sed 's/.*@//')
echo "backend  : $BACKEND_DIGEST"; echo "frontend : $FRONTEND_DIGEST"

cat > ~/campus-app/campus-chart/values-securise.yaml << EOF
# Surcharge des valeurs d'origine — Lab 04
ingress:
  enabled: false
backend:
  replicaCount: 3
  image:
    tag: "backend-1.0.0@${BACKEND_DIGEST}"
frontend:
  replicaCount: 3
EOF
cat ~/campus-app/campus-chart/values-securise.yaml
```

2. Lance une sonde de disponibilité en arrière-plan (2 requêtes par seconde sur `/api/dashboard`, à travers le frontend qui, lui, ne redémarre pas), puis déploie :

```bash
( for i in $(seq 1 120); do curl -s -o /dev/null -w "%{http_code}\n" --max-time 2 http://localhost:8080/api/dashboard; sleep 0.5; done ) > /tmp/lab04/dispo-maj.log &
SONDE=$!
helm upgrade campus ~/campus-app/campus-chart -n campus -f ~/campus-app/campus-chart/values-securise.yaml
kubectl rollout status deployment/campus-backend -n campus --timeout=240s
wait $SONDE
sort /tmp/lab04/dispo-maj.log | uniq -c
```

Résultat attendu : uniquement des `200`. Avec 3 réplicas, la stratégie par défaut (`maxUnavailable: 25%` arrondi à 0, `maxSurge: 25%` arrondi à 1) crée un nouveau pod, attend qu'il soit **prêt** (readinessProbe), puis seulement retire un ancien.

3. Simule une mise à jour ratée (tag inexistant) et observe que le service tient :

```bash
( for i in $(seq 1 120); do curl -s -o /dev/null -w "%{http_code}\n" --max-time 2 http://localhost:8080/api/dashboard; sleep 0.5; done ) > /tmp/lab04/dispo-echec.log &
SONDE=$!
helm upgrade campus ~/campus-app/campus-chart -n campus -f ~/campus-app/campus-chart/values-securise.yaml \
  --set backend.image.tag=backend-9.9.9-inexistant
kubectl rollout status deployment/campus-backend -n campus --timeout=60s     # échoue : c'est attendu
kubectl get pods -n campus -l app.kubernetes.io/name=campus-backend
```

Résultat attendu : 3 pods `Running` (anciens) et 1 pod en `ErrImagePull` / `ImagePullBackOff`. Reviens à la révision précédente :

```bash
helm history campus -n campus
helm rollback campus -n campus
kubectl rollout status deployment/campus-backend -n campus --timeout=120s
wait $SONDE
sort /tmp/lab04/dispo-echec.log | uniq -c
```

Résultat attendu : toujours uniquement des `200` ; le pod en échec a disparu.

> **💡 `helm rollback` plutôt que `kubectl rollout undo`.** L'application est gérée par Helm : un `rollout undo` modifierait le Deployment derrière le dos de Helm, et le prochain `helm upgrade` réintroduirait la mauvaise version. Le retour arrière se fait avec l'outil qui a déployé.

### Étape 10 — Monter de version PostgreSQL et constater la limite de l'emptyDir

**Objectif :** appliquer un correctif sur un composant avec état, et découvrir ce que l'architecture d'origine fait perdre.

1. Crée une candidature témoin :

```bash
OFFRE=$(curl -s http://localhost:8080/api/internships | jq '[.[]|select(.status=="PUBLISHED")][0].id')
curl -s -X POST http://localhost:8080/api/applications -H 'Content-Type: application/json' \
  -d "{\"studentName\":\"Temoin Lab04\",\"studentEmail\":\"temoin.lab04@example.com\",\"track\":\"securite\",\"notes\":\"candidature avant mise a jour\",\"offerId\":${OFFRE}}" | jq '{id, studentName}'
curl -s http://localhost:8080/api/applications | jq '[.[]|select(.studentName=="Temoin Lab04")]|length'    # 1
```

2. Compare la version exécutée avec le dernier correctif publié, et récupère son digest :

```bash
kubectl exec -n campus deploy/campus-postgres -- postgres --version
PG_PATCH=$(docker run --rm postgres:16-alpine postgres --version | awk '{print $3}')
docker pull -q postgres:${PG_PATCH}-alpine
PG_REF=$(docker inspect --format '{{index .RepoDigests 0}}' postgres:${PG_PATCH}-alpine)
PG_DIGEST=${PG_REF#*@}
echo "Cible : postgres:${PG_PATCH}-alpine@${PG_DIGEST}"
trivy image --quiet --scanners vuln --severity HIGH,CRITICAL postgres:${PG_PATCH}-alpine | grep -E "^Total|^postgres"
```

> **💡** Si la version exécutée est déjà la dernière, la mise à jour se limite à l'épinglage par digest : c'est normal, et c'est précisément ce qui empêchera la dérive au prochain redémarrage.

3. Épingle PostgreSQL et le frontend, puis déploie :

```bash
cat > ~/campus-app/campus-chart/values-securise.yaml << EOF
# Surcharge des valeurs d'origine — Lab 04
ingress:
  enabled: false
database:
  image:
    tag: "${PG_PATCH}-alpine@${PG_DIGEST}"
backend:
  replicaCount: 3
  image:
    tag: "backend-1.0.0@${BACKEND_DIGEST}"
frontend:
  replicaCount: 3
  image:
    tag: "frontend-1.0.0@${FRONTEND_DIGEST}"
EOF
helm upgrade campus ~/campus-app/campus-chart -n campus -f ~/campus-app/campus-chart/values-securise.yaml
kubectl rollout status deployment/campus-postgres -n campus --timeout=180s
kubectl rollout status deployment/campus-frontend -n campus --timeout=120s
bash ~/campus-app/securite/lab04/pf.sh
curl -s -o /dev/null -w "API : HTTP %{http_code}\n" http://localhost:8080/api/applications
```

Résultat attendu : `HTTP 500`. Le nouveau pod PostgreSQL est parti d'un `emptyDir` **vide** : plus de tables. Redémarre le backend (Hibernate recrée le schéma et les données de démonstration) et cherche ta candidature :

```bash
kubectl rollout restart deployment/campus-backend -n campus
kubectl rollout status deployment/campus-backend -n campus --timeout=240s
curl -s http://localhost:8080/api/applications | jq '[.[]|select(.studentName=="Temoin Lab04")]|length'    # 0
```

> **Constat pour le plan :** sur l'architecture livrée, **toute** opération de maintenance de PostgreSQL (correctif, drain du nœud, redémarrage) détruit les données. Un correctif de sécurité devient un incident de production, ce qui pousse les équipes à ne plus patcher. Mesures à planifier : StatefulSet + PersistentVolumeClaim, sauvegarde testée **avant** chaque mise à jour, stratégie `Recreate` assumée avec fenêtre de maintenance, puis réplication pour la haute disponibilité.

### Étape 11 — Planifier la mise à jour du cluster et drainer un nœud

**Objectif :** connaître la procédure de mise à jour de Kubernetes et pratiquer la maintenance d'un nœud en respectant les PDB.

1. Depuis l'EC2 de lab, connecte-toi au control plane et demande le plan de mise à jour (commande **en lecture seule**) :

```bash
cd ~/formation/labs/00-Installation-Cluster/terraform
ssh -i labsuser.pem ubuntu@$(terraform output -raw control_plane_public_ip)
```

Sur `k8s-control` :

```bash
kubectl version 2>/dev/null | grep Server
sudo kubeadm version -o short
sudo kubeadm upgrade plan
apt-cache madison kubeadm | head -3
exit
```

Résultat attendu : `kubeadm upgrade plan` liste les composants (API server, controller-manager, scheduler, kube-proxy, CoreDNS, etcd), leur version actuelle et la version cible disponible, et rappelle que les **kubelets** se mettent à jour à part.

Lis la procédure ; **ne l'exécute pas** pendant l'atelier (environ 30 min par nœud) :

| Ordre | Où | Action |
| :--- | :--- | :--- |
| 0 | `k8s-control` | Sauvegarder etcd (`etcdctl snapshot save`) et relire les notes de version (API dépréciées) |
| 1 | `k8s-control` | `apt-mark unhold kubeadm`, installer le kubeadm cible, `kubeadm upgrade plan`, puis `sudo kubeadm upgrade apply v1.30.Z` |
| 2 | `k8s-control` | `kubectl drain`, mettre à jour `kubelet` et `kubectl`, `systemctl restart kubelet`, `kubectl uncordon` |
| 3 | Chaque worker, **un par un** | `kubectl drain`, `sudo kubeadm upgrade node`, mettre à jour `kubelet`, redémarrer, `kubectl uncordon`, vérifier l'application |

> **Règles de version :** une version **mineure à la fois** (1.30 → 1.31 → 1.32, jamais 1.30 → 1.32) ; control plane d'abord, nœuds ensuite (un kubelet ne doit jamais être plus récent que l'API server) ; les correctifs (1.30.x) s'appliquent dès leur sortie, la mineure suit le calendrier de support (environ 14 mois par version).

2. Pratique la maintenance d'un worker. Choisis celui qui **n'héberge pas** PostgreSQL (l'Étape 10 t'a montré pourquoi) :

```bash
PG_NODE=$(kubectl get pod -n campus -l app.kubernetes.io/name=campus-postgres -o jsonpath='{.items[0].spec.nodeName}')
NODE=$(kubectl get nodes -l '!node-role.kubernetes.io/control-plane' -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' | grep -vx "$PG_NODE" | head -1)
echo "PostgreSQL sur $PG_NODE — maintenance de $NODE"
kubectl get pods -n campus -o wide --field-selector spec.nodeName=$NODE
```

Le port-forward est attaché à **un seul** pod frontend : s'il est évincé, la mesure tombe alors que le service, lui, tient. Lance donc la sonde **dans le cluster**, depuis `autre-equipe` (le frontend accepte le port 8080 de partout), sur le nœud qui reste en service, puis draine :

```bash
kubectl run sonde -n autre-equipe --image=curlimages/curl:8.11.0 --restart=Never \
  --overrides="{\"spec\":{\"nodeName\":\"$PG_NODE\"}}" -- \
  sh -c 'for i in $(seq 1 360); do curl -s -o /dev/null -w "%{http_code}\n" --max-time 2 http://campus-frontend.campus:8080/api/dashboard; sleep 0.5; done'
kubectl drain $NODE --ignore-daemonsets --delete-emptydir-data --timeout=300s
kubectl get node $NODE
kubectl get pods -n campus -o wide
```

Résultat attendu : le nœud passe en `Ready,SchedulingDisabled`. Si deux pods d'un même composant étaient sur ce nœud, la sortie affiche `Cannot evict pod as it would violate the pod's disruption budget` : `kubectl drain` attend que le remplaçant soit prêt sur l'autre worker, puis réessaie. C'est le PDB qui protège le service.

> **⚠️** `--delete-emptydir-data` est nécessaire ici à cause des `emptyDir` de `/tmp` (sans conséquence). Sur le nœud de PostgreSQL, la même option aurait effacé la base.

Réintègre le nœud et vérifie la disponibilité :

```bash
kubectl uncordon $NODE
kubectl logs sonde -n autre-equipe | sort | uniq -c
kubectl delete pod sonde -n autre-equipe
kubectl rollout restart deployment/campus-backend deployment/campus-frontend -n campus   # rééquilibre sur les 2 workers
bash ~/campus-app/securite/lab04/pf.sh
```

Résultat attendu : `uncordon` remet le nœud en `Ready`, la sonde n'a vu que des `200`. Les pods ne reviennent pas d'eux-mêmes sur le nœud réintégré : le `rollout restart` les répartit à nouveau.

---

## Partie C — Auditer régulièrement le cluster, l'hôte et les images (≈ 35 min)

### Étape 12 — Programmer kube-bench et lancer un premier benchmark CIS

**Objectif :** mesurer l'écart du cluster au CIS Kubernetes Benchmark, avec un audit déjà planifié.

kube-bench lit la configuration de l'hôte (fichiers de `/etc/kubernetes`, processus) : il a besoin de `hostPID` et de montages `hostPath` en lecture seule. Il tourne donc dans un namespace **dédié**, avec une exception PSA documentée.

```bash
cat > ~/campus-app/securite/lab04/kube-bench-cronjob.yaml << 'EOF'
apiVersion: v1
kind: Namespace
metadata:
  name: audit
  labels:
    # Exception documentée : kube-bench doit lire la configuration du nœud (hostPID, hostPath en lecture seule)
    pod-security.kubernetes.io/enforce: privileged
    pod-security.kubernetes.io/warn: baseline
---
apiVersion: v1
kind: ServiceAccount
metadata:
  name: kube-bench
  namespace: audit
automountServiceAccountToken: false
---
apiVersion: batch/v1
kind: CronJob
metadata:
  name: kube-bench-hebdo
  namespace: audit
spec:
  schedule: "0 6 * * 1"            # chaque lundi à 06:00
  timeZone: "Europe/Paris"
  concurrencyPolicy: Forbid
  successfulJobsHistoryLimit: 4    # garde un mois de rapports
  failedJobsHistoryLimit: 2
  jobTemplate:
    spec:
      backoffLimit: 0
      template:
        spec:
          serviceAccountName: kube-bench
          automountServiceAccountToken: false
          hostPID: true
          restartPolicy: Never
          nodeSelector:
            node-role.kubernetes.io/control-plane: ""
          tolerations:
            - key: node-role.kubernetes.io/control-plane
              operator: Exists
              effect: NoSchedule
          containers:
            - name: kube-bench
              image: docker.io/aquasec/kube-bench:v0.8.0
              command: ["kube-bench", "run", "--benchmark", "cis-1.9",
                        "--targets", "master,controlplane,etcd,node,policies"]
              resources:
                requests: { cpu: 50m, memory: 64Mi }
                limits: { cpu: 500m, memory: 256Mi }
              volumeMounts:
                - { name: var-lib-etcd, mountPath: /var/lib/etcd, readOnly: true }
                - { name: var-lib-kubelet, mountPath: /var/lib/kubelet, readOnly: true }
                - { name: etc-systemd, mountPath: /etc/systemd, readOnly: true }
                - { name: lib-systemd, mountPath: /lib/systemd, readOnly: true }
                - { name: etc-kubernetes, mountPath: /etc/kubernetes, readOnly: true }
                - { name: usr-bin, mountPath: /usr/local/mount-from-host/bin, readOnly: true }
                - { name: etc-cni, mountPath: /etc/cni/net.d, readOnly: true }
          volumes:
            - { name: var-lib-etcd, hostPath: { path: /var/lib/etcd } }
            - { name: var-lib-kubelet, hostPath: { path: /var/lib/kubelet } }
            - { name: etc-systemd, hostPath: { path: /etc/systemd } }
            - { name: lib-systemd, hostPath: { path: /lib/systemd } }
            - { name: etc-kubernetes, hostPath: { path: /etc/kubernetes } }
            - { name: usr-bin, hostPath: { path: /usr/bin } }
            - { name: etc-cni, hostPath: { path: /etc/cni/net.d } }
EOF
kubectl apply --dry-run=client -f ~/campus-app/securite/lab04/kube-bench-cronjob.yaml   # syntaxe (le namespace n'existe pas encore)
kubectl apply -f ~/campus-app/securite/lab04/kube-bench-cronjob.yaml
kubectl apply --dry-run=server -f ~/campus-app/securite/lab04/kube-bench-cronjob.yaml   # validation serveur : « unchanged »
kubectl get cronjob -n audit
```

> **💡 Version du benchmark.** kube-bench v0.8.0 embarque le benchmark `cis-1.9` (Kubernetes 1.27 à 1.29), le plus proche de ton cluster 1.30 : on le force avec `--benchmark` pour éviter l'échec de détection automatique. Quand tu mets à jour kube-bench, vérifie s'il propose un benchmark plus récent.

N'attends pas lundi : déclenche une exécution immédiate à partir du CronJob et enregistre le rapport.

```bash
kubectl create job kube-bench-avant --from=cronjob/kube-bench-hebdo -n audit
kubectl wait --for=condition=complete job/kube-bench-avant -n audit --timeout=180s
kubectl logs -n audit job/kube-bench-avant > /tmp/lab04/kube-bench-avant.txt
grep -A4 "== Summary total ==" /tmp/lab04/kube-bench-avant.txt
grep "^\[FAIL\]" /tmp/lab04/kube-bench-avant.txt
```

Résultat attendu : un résumé `N checks PASS / N checks FAIL / N checks WARN / N checks INFO` et la liste des contrôles en échec (sur un kubeadm récent : une dizaine de FAIL, dont le profilage activé, l'absence de journaux d'audit et la propriété du répertoire etcd).

<details open>
<summary><strong>Point de contrôle — Qu'est-ce que le CIS Kubernetes Benchmark ?</strong></summary>

- A) Un outil de la CNCF qui mesure les performances du cluster
- B) Un ensemble de recommandations de configuration de sécurité publié par le Center for Internet Security, vérifiable automatiquement
- C) Une obligation légale européenne pour les clusters de production

<details>
<summary>Réponse</summary>

**B.** C'est un référentiel de durcissement reconnu (cité dans le Module 1), qui couvre l'API server, etcd, le kubelet, les fichiers de configuration et les politiques. kube-bench l'automatise et donne pour chaque contrôle la remédiation exacte. Un FAIL n'est pas toujours à corriger : il doit être **corrigé ou justifié**.

</details>
</details>

### Étape 13 — Remédier deux findings et documenter une exception

**Objectif :** transformer un rapport d'audit en corrections vérifiées et en exceptions assumées.

1. Lis la remédiation proposée pour le profilage du scheduler et du controller-manager (contrôles `1.4.1` et `1.3.2` dans `cis-1.9` ; repère-les par leur libellé si la numérotation diffère) :

```bash
grep -E "^\[FAIL\] 1\.(3\.2|4\.1)" /tmp/lab04/kube-bench-avant.txt
grep -A3 -E "^1\.(3\.2|4\.1) " /tmp/lab04/kube-bench-avant.txt
```

> **Pourquoi :** le profilage expose sur ces composants des points de terminaison de diagnostic (`/debug/pprof`) qui révèlent l'état interne du processus et peuvent servir à un déni de service. Inutile en production.

2. Applique la remédiation sur `k8s-control`. Les manifests de `/etc/kubernetes/manifests/` sont des **static pods** : le kubelet redémarre le composant dès que le fichier change.

```bash
cd ~/formation/labs/00-Installation-Cluster/terraform
ssh -i labsuser.pem ubuntu@$(terraform output -raw control_plane_public_ip)
```

Sur `k8s-control` :

```bash
for c in kube-scheduler kube-controller-manager; do
  sudo cp /etc/kubernetes/manifests/$c.yaml /root/$c.yaml.avant-lab04
  sudo grep -q -- '--profiling=false' /etc/kubernetes/manifests/$c.yaml || \
    sudo sed -i "s/^\(\s*\)- $c\$/&\n\1- --profiling=false/" /etc/kubernetes/manifests/$c.yaml
  sudo grep -n -e "- $c\$" -e "profiling" /etc/kubernetes/manifests/$c.yaml
done
exit
```

> **⚠️ Ne sauvegarde jamais un manifest dans `/etc/kubernetes/manifests/`** (par exemple `kube-scheduler.yaml.bak`) : le kubelet tenterait de lancer chaque fichier du répertoire comme un pod. Les sauvegardes vont dans `/root/`.

3. Vérifie que les composants ont redémarré avec l'option :

```bash
sleep 45
kubectl get pods -n kube-system -l 'component in (kube-scheduler,kube-controller-manager)'
kubectl get pod -n kube-system -l component=kube-scheduler -o jsonpath='{.items[0].spec.containers[0].command}' | tr ',' '\n' | grep profiling
```

4. Relance l'audit et compare :

```bash
kubectl create job kube-bench-apres --from=cronjob/kube-bench-hebdo -n audit
kubectl wait --for=condition=complete job/kube-bench-apres -n audit --timeout=180s
kubectl logs -n audit job/kube-bench-apres > /tmp/lab04/kube-bench-apres.txt
grep -E "^\[(PASS|FAIL)\] 1\.(3\.2|4\.1)" /tmp/lab04/kube-bench-apres.txt
grep -c "^\[FAIL\]" /tmp/lab04/kube-bench-avant.txt /tmp/lab04/kube-bench-apres.txt
```

Résultat attendu : `1.3.2` et `1.4.1` passent en `[PASS]` ; le nombre de FAIL baisse de 2.

5. Classe les FAIL restants. Certains ne se corrigent pas en 5 minutes, d'autres ne se corrigent pas du tout sur kubeadm :

| Exemple de FAIL | Traitement |
| :--- | :--- |
| Propriété `etcd:etcd` du répertoire de données etcd (`1.1.12`) | **Exception** : kubeadm exécute etcd en root, il n'existe pas d'utilisateur `etcd`. Contrôle compensatoire : permissions `700` sur `/var/lib/etcd` (contrôle `1.1.11`), vérifiées à chaque audit |
| Journaux d'audit de l'API server absents (`1.2.16` à `1.2.19`) | **Plan, moyen terme** : politique d'audit et collecte centralisée (Module 4) |
| Autre FAIL de ton choix | À classer : corriger, planifier ou justifier |

Note ces trois lignes : elles entrent dans ton plan à la Partie D.

### Étape 14 — Auditer l'hôte Docker avec Docker Bench

**Objectif :** appliquer le CIS Docker Benchmark à un conteneur campus lancé avec les options par défaut, puis corriger.

1. Lance PostgreSQL comme on le fait souvent « pour tester » :

```bash
# VOLONTAIREMENT NON SÉCURISÉ — démonstration : options d'exécution par défaut
docker run -d --name campus-pg-audit \
  -e POSTGRES_USER=campus -e POSTGRES_PASSWORD=mot-de-passe-factice-lab04 \
  postgres:16-alpine
```

2. Récupère Docker Bench en version épinglée et audite les options d'exécution de ce conteneur (section 5 du benchmark) :

```bash
git clone --depth 1 --branch v1.6.0 https://github.com/docker/docker-bench-security.git ~/outils/docker-bench-security
cd ~/outils/docker-bench-security
sudo sh docker-bench-security.sh -c container_runtime -i campus-pg-audit -l /tmp/lab04/docker-bench-avant.log >/dev/null
grep -E "\[WARN\]" /tmp/lab04/docker-bench-avant.log
grep -c "\[WARN\]" /tmp/lab04/docker-bench-avant.log
```

Résultat attendu : des `[WARN]` sur la mémoire non limitée, la priorité CPU, la limite de PIDs, l'absence de `no-new-privileges`, l'absence de HEALTHCHECK, la politique de redémarrage, le système de fichiers racine en écriture.

3. Relance le conteneur avec des options d'exécution durcies :

```bash
docker rm -f campus-pg-audit
docker run -d --name campus-pg-audit \
  --memory 512m --cpus 0.5 --pids-limit 200 \
  --security-opt no-new-privileges:true \
  --cap-drop ALL --cap-add CHOWN --cap-add DAC_OVERRIDE --cap-add FOWNER --cap-add SETGID --cap-add SETUID \
  --health-cmd "pg_isready -U campus" --health-interval 10s \
  --restart on-failure:5 \
  -e POSTGRES_USER=campus -e POSTGRES_PASSWORD=mot-de-passe-factice-lab04 \
  postgres:16-alpine
sleep 15; docker ps --filter name=campus-pg-audit --format '{{.Names}} {{.Status}}'
sudo sh docker-bench-security.sh -c container_runtime -i campus-pg-audit -l /tmp/lab04/docker-bench-apres.log >/dev/null
grep -c "\[WARN\]" /tmp/lab04/docker-bench-avant.log /tmp/lab04/docker-bench-apres.log
cd ~
```

Résultat attendu : le conteneur est `Up … (healthy)` et le nombre de WARN a nettement baissé. PostgreSQL a besoin de 5 capabilities pour initialiser son répertoire et changer d'utilisateur : toutes les autres sont retirées.

4. Jette un œil à la configuration du démon (sans la modifier) : ses WARN (`icc`, `userns-remap`, `live-restore`, `no-new-privileges` par défaut) concernent tous les conteneurs de l'hôte et iront dans le plan.

```bash
sudo sh ~/outils/docker-bench-security/docker-bench-security.sh -c docker_daemon_configuration 2>/dev/null | grep -E "\[WARN\]"
```

### Étape 15 — Revoir la configuration du chart et des images

**Objectif :** mesurer par un scanner, et non à l'œil, l'écart entre le chart d'origine et ta version.

```bash
trivy config --quiet --severity HIGH,CRITICAL --format json ~/formation/campus-app/campus-chart \
  | jq '[.Results[]?.Misconfigurations[]? | select(.Status=="FAIL")] | length' | xargs echo "Chart d'origine — échecs HIGH/CRITICAL :"
trivy config --quiet --severity HIGH,CRITICAL --format json \
  --helm-values ~/campus-app/campus-chart/values-securise.yaml ~/campus-app/campus-chart \
  | jq '[.Results[]?.Misconfigurations[]? | select(.Status=="FAIL")] | length' | xargs echo "Chart durci     — échecs HIGH/CRITICAL :"
trivy config --quiet --severity HIGH,CRITICAL --helm-values ~/campus-app/campus-chart/values-securise.yaml \
  ~/campus-app/campus-chart | grep -E "^(HIGH|CRITICAL)|postgres" | head -15
```

Résultat attendu : le nombre d'échecs baisse fortement ; ceux qui restent concernent surtout `campus-postgres` (root, système de fichiers en écriture, capabilities).

Passe ensuite en revue la **configuration de l'image** backend (Dockerfile reconstitué à partir des métadonnées et recherche de secrets dans les couches) :

```bash
trivy image --quiet --scanners secret --image-config-scanners misconfig,secret regaieg/campus:backend-1.0.0
```

Résultat attendu : un constat `DS002` (image sans `USER` non-root) et l'absence de `HEALTHCHECK`. Ton `securityContext` compense le premier en Kubernetes ; la vraie correction, reconstruire l'image avec un utilisateur dédié (Lab 01), reste à planifier.

### Étape 16 — Programmer la revue périodique des images

**Objectif :** faire tourner le scan des images exécutées sans dépendre de la mémoire de quelqu'un.

Le benchmark CIS est déjà programmé (CronJob de l'Étape 12). Pour les images, un pipeline planifié suffit : il rescanne chaque semaine les **mêmes digests** avec une base de CVE à jour.

```bash
mkdir -p ~/campus-app/.github/workflows
cat > ~/campus-app/.github/workflows/audit-images-hebdo.yml << 'EOF'
name: audit-images-hebdo
on:
  schedule:
    - cron: "0 5 * * 1"          # chaque lundi, 05:00 UTC
  workflow_dispatch: {}
permissions:
  contents: read
jobs:
  trivy:
    runs-on: ubuntu-24.04
    strategy:
      fail-fast: false
      matrix:
        # Reporte ici les références épinglées de campus-chart/values-securise.yaml
        image:
          - regaieg/campus:backend-1.0.0
          - regaieg/campus:frontend-1.0.0
          - postgres:16-alpine
    steps:
      - name: Installer Trivy (version épinglée)
        run: curl -sfL https://raw.githubusercontent.com/aquasecurity/trivy/v0.58.1/contrib/install.sh | sudo sh -s -- -b /usr/local/bin v0.58.1
      - name: Scanner l'image (échec si CRITICAL/HIGH corrigeable)
        run: trivy image --scanners vuln --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 "${{ matrix.image }}"
EOF
cat ~/campus-app/.github/workflows/audit-images-hebdo.yml
```

Remplace les trois références par celles, épinglées, de ton `values-securise.yaml`. Tu n'as pas à pousser ce fichier pendant l'atelier ; s'il est poussé dans un dépôt GitHub, un échec du job devient une alerte hebdomadaire.

<details open>
<summary><strong>Point de contrôle — Pourquoi automatiser les audits ?</strong></summary>

- A) Parce que les audits manuels sont trop longs
- B) Parce que les configurations dérivent entre deux audits manuels, et qu'un audit qui dépend de la disponibilité de quelqu'un finit par ne plus être fait
- C) Parce que c'est exigé par toutes les certifications

<details>
<summary>Réponse</summary>

**B.** Un RoleBinding ajouté « temporairement », une image jamais reconstruite, un nœud réinstallé sans les correctifs CIS : ces dérives s'accumulent en silence. L'audit programmé est la boucle de rétroaction de l'amélioration continue ; ses résultats alimentent les KPI de ta feuille de route.

</details>
</details>

---

## Partie D — Atelier fil rouge : construire un plan de durcissement par étapes pour un environnement Docker / Kubernetes existant (≈ 40 min)

**L'environnement existant** est campus-app **tel qu'il a été livré** : le `docker-compose.local.yml` et le chart Helm d'origine de `~/formation/campus-app/`. Tu as durci une partie du déploiement Kubernetes pendant cet atelier ; le plan doit maintenant couvrir **tout** l'environnement (Docker et Kubernetes), ordonner les mesures dans le temps et dire comment on saura qu'elles tiennent.

**Livrable :** `~/campus-app/securite/PLAN-DURCISSEMENT.md` (plan par phases + feuille de route d'amélioration continue).

### Étape 17 — Rassembler les constats et mesurer l'état de départ

**Objectif :** partir de risques identifiés et de mesures chiffrées, pas d'impressions.

1. Reprends ta liste de risques du Lab 01 :

```bash
cat ~/campus-app/securite/RISQUES.md 2>/dev/null || echo "Pas de RISQUES.md : pars du tableau minimal ci-dessous"
```

Si tu n'as pas ton fichier, pars de ce tableau minimal :

| Réf. | Risque | Où |
| :--- | :--- | :--- |
| R1 | Backend exécuté en root (image `eclipse-temurin:21-jre` sans `USER`) | Dockerfile, compose, chart |
| R2 | Images non épinglées par digest ; `pgadmin` et `prometheus` en `:latest` | compose, chart |
| R3 | Mots de passe en clair (`campus`/`admin` dans le compose, `campus_secure_password` dans `values.yaml`, Secret rendu en clair par Helm) | compose, chart |
| R4 | Aucun `securityContext` (privilèges, capabilities, système de fichiers en écriture) | chart |
| R5 | ServiceAccount `default` avec token monté dans tous les pods | chart |
| R6 | Aucune NetworkPolicy : mouvement latéral et sorties Internet libres | chart / cluster |
| R7 | Actuator `show-details: always` et `/actuator/*` relayé par le frontend | `application.yml`, `nginx.conf` |
| R8 | PostgreSQL sur `emptyDir` : perte des données à chaque maintenance | chart |
| R9 | PostgreSQL (5432) et pgAdmin (5050) publiés sur toutes les interfaces de l'hôte | compose |
| R10 | Aucun contrôle automatique : pas de scan d'image ni d'analyse de configuration bloquants en CI, pas de contrôle d'admission | chaîne CI/CD |

2. Ajoute les constats de cet atelier : risque résiduel de l'Étape 6, fiche `PRIORISATION-CVE.md`, constat `emptyDir` de l'Étape 10, FAIL et exception kube-bench de l'Étape 13, WARN démon de l'Étape 14, constats PostgreSQL de l'Étape 15.

3. Vérifie quelques faits côté Docker Compose :

```bash
grep -nE "image:|PASSWORD|\"[0-9]+:[0-9]+\"" ~/formation/campus-app/docker-compose.local.yml
```

4. Mesure l'état de départ et l'état actuel avec les mêmes indicateurs, calculés sur les manifests rendus :

```bash
cat > ~/campus-app/securite/lab04/kpi-manifests.sh << 'EOF'
#!/usr/bin/env bash
# Indicateurs de durcissement calculés sur un fichier de manifests rendus
f="$1"
k() { printf "  %-42s %s\n" "$1" "$2"; }
echo "== $f"
k "Deployments"                           "$(grep -c '^kind: Deployment' "$f")"
k "runAsNonRoot: true"                    "$(grep -c 'runAsNonRoot: true' "$f")"
k "readOnlyRootFilesystem: true"          "$(grep -c 'readOnlyRootFilesystem: true' "$f")"
k "automountServiceAccountToken: false"   "$(grep -c 'automountServiceAccountToken: false' "$f")"
k "Images épinglées par digest"           "$(grep -cE 'image: .*@sha256:' "$f")"
k "Images :latest"                        "$(grep -cE 'image: .*:latest' "$f")"
k "NetworkPolicies"                       "$(grep -c '^kind: NetworkPolicy' "$f")"
k "PodDisruptionBudgets"                  "$(grep -c '^kind: PodDisruptionBudget' "$f")"
k "ResourceQuota + LimitRange"            "$(grep -cE '^kind: (ResourceQuota|LimitRange)' "$f")"
EOF
helm template campus ~/formation/campus-app/campus-chart -n campus --set ingress.enabled=false > /tmp/lab04/rendu-origine.yaml
{ helm template campus ~/campus-app/campus-chart -n campus -f ~/campus-app/campus-chart/values-securise.yaml
  echo "---"; cat ~/campus-app/securite/lab04/namespace-campus.yaml
  echo "---"; cat ~/campus-app/securite/lab04/networkpolicies.yaml; } > /tmp/lab04/rendu-securise.yaml
bash ~/campus-app/securite/lab04/kpi-manifests.sh /tmp/lab04/rendu-origine.yaml
bash ~/campus-app/securite/lab04/kpi-manifests.sh /tmp/lab04/rendu-securise.yaml
```

Complète avec les mesures « vivantes » : nombre de CVE CRITICAL/HIGH corrigeables (`/tmp/lab04/cve-avant.txt`), FAIL kube-bench (`grep -c "^\[FAIL\]" /tmp/lab04/kube-bench-apres.txt`), WARN Docker Bench (`grep -c "\[WARN\]" /tmp/lab04/docker-bench-apres.log`).

### Étape 18 — Construire le plan de durcissement par étapes

**Objectif :** ordonner les mesures en phases réalistes, chacune avec un responsable et une vérification.

Crée le gabarit, puis complète-le :

```bash
cat > ~/campus-app/securite/PLAN-DURCISSEMENT.md << 'EOF'
# Plan de durcissement — Campus Summer Portal

- Périmètre : campus-app tel que livré (docker-compose.local.yml + chart Helm campus-chart 1.0.0) sur le cluster kubeadm de lab
- Auteur·e : …            Date : AAAA-MM-JJ            Version : 1
- Sources : RISQUES.md (Lab 01), PRIORISATION-CVE.md, rapports kube-bench / Docker Bench / trivy config (Lab 04)

## 1. Principes d'ordonnancement
- Corriger les workloads AVANT d'activer un contrôle bloquant (PSA restricted, Gatekeeper en deny) : sinon on casse la production.
- Quick wins d'abord : effort faible, impact fort, réversibles.
- Chaque mesure a une vérification observable (commande, scanner, KPI). Pas de vérification = mesure non terminée.

## 2. Plan par phases

Effort : S (< 1 j), M (1 à 5 j), L (> 5 j). Obj. = objectif Dawan (1 risques, 2 bonnes pratiques images/registres/nœuds/clusters, 3 CI/CD, 4 supervision et limitation d'impact).

### Phase 1 — Quick wins (semaines 1-2)
| # | Risque (réf.) | Mesure | Priorité | Effort | Responsable | Vérification / KPI | Obj. |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| P1-01 | R5 | ServiceAccount dédié sans token pour chaque workload ; SA `default` neutralisé | Haute | S | Équipe plateforme | `rayon-impact.sh` → « Token ServiceAccount : absent » ; KPI pods avec token = 0 | 2, 4 |
| P1-02 | … | … | … | … | … | … | … |

### Phase 2 — Moyen terme (mois 1 à 3)
| # | Risque (réf.) | Mesure | Priorité | Effort | Responsable | Vérification / KPI | Obj. |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| P2-01 | … | … | … | … | … | … | … |

### Phase 3 — Continu
| # | Risque (réf.) | Mesure | Fréquence | Effort | Responsable | Vérification / KPI | Obj. |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| C-01 | Dérive de configuration du cluster | Benchmark CIS kube-bench programmé (CronJob `audit/kube-bench-hebdo`) | Hebdomadaire | S | Équipe plateforme | Rapport du lundi ; KPI FAIL non justifiés = 0 | 2, 4 |
| C-02 | … | … | … | … | … | … | … |

## 3. Exceptions acceptées
| Contrôle | Raison | Contrôle compensatoire | Date de revue |
| :--- | :--- | :--- | :--- |
| … | … | … | … |

## 4. Feuille de route d'amélioration continue

### 4.1 Modèle de maturité
| Niveau | État | Critères observables pour campus |
| :--- | :--- | :--- |
| 0 — Initial | Tout est permis | Images `:latest`, root, aucun cloisonnement, aucun scan |
| 1 — Structuré | Contrôles de base | Namespaces, quotas, SA dédiés, images épinglées, scan manuel |
| 2 — Géré | Contrôles imposés | NetworkPolicies default-deny, PSA restricted en enforce, scans bloquants en CI, audit logs collectés |
| 3 — Optimisé | Sécurité continue | Audits programmés, KPI suivis, alertes routées, mises à jour planifiées, exercices d'incident |

Niveau de l'environnement livré : …      Niveau après le Lab 04 : …      Cible à 6 mois : …

### 4.2 Indicateurs (KPI)
| KPI | Mesure (commande / source) | Départ (livré) | Actuel | Cible | Fréquence | Responsable |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| Images non épinglées par digest | `kpi-manifests.sh` | | | 0 | Chaque déploiement | |
| CVE CRITICAL corrigeables ouvertes depuis > 7 j | Pipeline `audit-images-hebdo` | | | 0 | Hebdomadaire | |
| Conteneurs sans `runAsNonRoot` | `kpi-manifests.sh` / PSA audit | | | 0 | Hebdomadaire | |
| Namespaces applicatifs sans default-deny | `kubectl get netpol -A` | | | 0 | Mensuelle | |
| FAIL kube-bench non justifiés | CronJob `kube-bench-hebdo` | | | 0 | Hebdomadaire | |
| Retard de version Kubernetes | `kubectl version` vs dernière mineure supportée | | | ≤ 1 mineure | Trimestrielle | |
| Délai moyen de correction d'une CVE critique | Tickets | | | < 7 j | Mensuelle | |
| … | | | | | | |

### 4.3 Rythme de revue
| Rythme | Revue | Participants | Sortie |
| :--- | :--- | :--- | :--- |
| Hebdomadaire | … | … | … |
| Mensuel | … | … | … |
| Trimestriel | … | … | … |
| Après chaque incident | … | … | … |
EOF
```

Consignes pour compléter le plan :
- au moins **12 mesures**, réparties sur les **trois phases** ;
- **chaque risque R1 à R10** (ou de ton `RISQUES.md`) est traité par au moins une mesure, ou figure en exception justifiée ;
- le volet **Docker** (compose, hôte, démon) est couvert, pas seulement Kubernetes ;
- chaque **objectif Dawan 1 à 4** apparaît au moins une fois dans la colonne `Obj.` (pense aux contrôles CI/CD des Labs 01 et 03 pour l'objectif 3) ;
- chaque ligne a une **vérification observable** (commande, scanner, KPI), jamais « vérifier que c'est sécurisé » ;
- reporte en Phase 1 ce que tu as **déjà fait** dans cet atelier (statut « fait », avec la vérification utilisée) : un plan crédible montre aussi les gains acquis.

> **💡 Phase 1 ou Phase 2 ?** Pose-toi deux questions : la mesure demande-t-elle de reconstruire une image, de migrer des données ou de changer un processus d'équipe (→ Phase 2) ? Peut-elle casser la production si elle est appliquée sans préparation (→ d'abord en mode `warn`/`dryrun` en Phase 1, en `enforce` en Phase 2) ?

### Étape 19 — Formaliser la feuille de route d'amélioration continue

**Objectif :** rendre l'amélioration mesurable et périodique.

Complète la section 4 du plan :

1. **Maturité** : positionne l'environnement livré, l'état après cet atelier et la cible à 6 mois, en t'appuyant sur les critères observables.
2. **KPI** : remplis les colonnes « Départ » et « Actuel » avec les mesures de l'Étape 17 ; ajoute au moins un KPI de ton choix (par exemple WARN Docker Bench, nombre d'exceptions ouvertes).
3. **Rythme** : décris ce qui est revu chaque semaine (rapports automatiques kube-bench et Trivy), chaque mois (RBAC, NetworkPolicies, exceptions), chaque trimestre (mise à jour Kubernetes, revue du plan et de la maturité), et après chaque incident (retour d'expérience, mise à jour du plan).

### Étape 20 — Faire relire son plan en binôme

**Objectif :** vérifier que le plan est exécutable par quelqu'un d'autre que son auteur.

Échange ton `PLAN-DURCISSEMENT.md` avec un·e autre stagiaire (ou relis-le à froid) et réponds par oui ou non :

1. Un risque R1 à R10 est-il oublié ?
2. Une mesure bloquante (PSA `enforce`, Gatekeeper `deny`, scan `--exit-code 1`) arrive-t-elle avant la correction des workloads qu'elle bloquerait ?
3. Chaque vérification peut-elle être exécutée telle quelle ?
4. Chaque KPI a-t-il une valeur de départ, une cible et une fréquence ?
5. La mise à jour de PostgreSQL est-elle rendue possible **sans perte de données** avant d'être planifiée régulièrement ?
6. Les exceptions ont-elles une date de revue ?

Corrige ton plan d'après la relecture.

---

## Pour aller plus loin (hors programme)

- **Nœuds dédiés aux données :** réserve un worker à PostgreSQL avec un taint (`kubectl taint nodes k8s-worker-2 dedie=donnees:NoSchedule`) et une toleration + `nodeAffinity` dans le pod de base ; un pod web compromis ne partage plus le noyau de la base.
- **Trivy Operator :** scans de vulnérabilités et de configuration en continu dans le cluster, résultats exposés comme ressources Kubernetes et métriques Prometheus.
- **Descheduler :** rééquilibre automatiquement les pods après un `uncordon`, au lieu du `rollout restart` manuel.
- **Sauvegardes Velero :** sauvegarde et restauration testées des namespaces et volumes, prérequis d'une mise à jour sereine de PostgreSQL.
- **Signature d'images (Cosign) et SBOM :** vérifier à l'admission que l'image épinglée a bien été produite par ta chaîne de build.

---

## Nettoyage

```bash
pkill -f "port-forward -n campus svc/campus-frontend" 2>/dev/null
helm uninstall campus -n campus
kubectl delete namespace campus autre-equipe audit --ignore-not-found
docker rm -f campus-pg-audit 2>/dev/null
docker rmi postgres:16-alpine 2>/dev/null
rm -rf ~/outils/docker-bench-security /tmp/lab04
kubectl get nodes        # aucun nœud ne doit rester en SchedulingDisabled
```

Si tu as passé des contraintes Gatekeeper en `dryrun` dans les Prérequis, remets-les en `deny` :

```bash
kubectl get constraints -o name 2>/dev/null | xargs -r -I{} kubectl patch {} --type merge -p '{"spec":{"enforcementAction":"deny"}}'
```

Conserve `~/campus-app` (chart durci, `securite/lab04/`, `PRIORISATION-CVE.md`, `PLAN-DURCISSEMENT.md`) : ce sont tes livrables. L'option `--profiling=false` posée sur le control plane est un durcissement : laisse-la en place (les sauvegardes d'origine sont dans `/root/*.avant-lab04` sur `k8s-control`).

---

## Ce qui vient de se passer

Tu as joué la compromission de `campus-backend` sur l'application telle que livrée : root, token d'API, accès à tout le cluster et à Internet. En combinant des contrôles de namespace (PSA, quotas, SA `default` neutralisé), un cloisonnement réseau en refus par défaut et des workloads durcis et répartis, tu as réduit ce rayon d'impact au seul flux légitime vers la base, et identifié le risque résiduel. Tu as ensuite traité la durée de vie des failles : inventaire au digest près, scan et priorisation des CVE, mises à jour sans coupure avec retour arrière, procédure de mise à jour du cluster et maintenance d'un nœud sous la protection des PDB, avec au passage la découverte que l'architecture de la base rend chaque correctif destructeur. Tu as mesuré la conformité du cluster et de l'hôte Docker aux benchmarks CIS, corrigé et justifié des écarts, puis programmé ces audits. Enfin, tu as transformé l'ensemble en un plan de durcissement par phases et une feuille de route mesurable.

---

## Points clés

- Un namespace est un classement, pas une frontière : l'isolation vient de la combinaison NetworkPolicy *default deny*, ServiceAccount sans token, `securityContext` et quotas.
- Concevoir pour la compromission, c'est mesurer le rayon d'impact avant et après chaque mesure, et nommer le risque résiduel.
- Un tag est mobile, un digest est immuable : on scanne, on déploie et on audite des digests.
- La priorité d'une CVE dépend de sa sévérité, de son exploitabilité, de l'exposition du composant et de l'existence d'un correctif.
- Rolling update, readinessProbe, PDB et réplicas répartis rendent les mises à jour et la maintenance des nœuds invisibles pour l'utilisateur ; un composant avec état sur `emptyDir` les rend destructrices.
- Kubernetes se met à jour une version mineure à la fois, control plane d'abord, nœuds ensuite, un par un.
- Un FAIL de benchmark se corrige ou se justifie avec un contrôle compensatoire ; un audit qui n'est pas programmé finit par ne plus être fait.
- Un plan de durcissement crédible est ordonné (quick wins, moyen terme, continu), corrige les workloads avant d'imposer des contrôles bloquants, et rattache chaque mesure à une vérification et à un KPI.

---

## Questions de réflexion

1. Après tes corrections, l'attaquant du backend peut encore lire le mot de passe PostgreSQL et joindre la base. Quelles mesures réduiraient l'impact de cette dernière possibilité, et dans quel ordre les mettrais-tu en œuvre ?
2. Ta NetworkPolicy du frontend accepte le port 8080 depuis n'importe où. Dans quel cas faudrait-il la restreindre, et à quoi ?
3. Une CVE critique sans correctif est publiée pour la bibliothèque de base de l'image backend. Que fais-tu dans les 24 heures, puis dans les 30 jours ?
4. Pourquoi un PDB mal dimensionné peut-il devenir un risque de sécurité, alors qu'il est conçu pour protéger la disponibilité ?
5. kube-bench affiche un score correct, mais l'équipe applicative déploie chaque semaine de nouveaux charts. Quels KPI de ta feuille de route détecteraient une dégradation que le benchmark CIS ne voit pas ?

---

## Checklist de validation

- [ ] `bash ~/campus-app/securite/lab04/rayon-impact.sh` affiche `uid=10001`, `Token ServiceAccount : absent`, `Écriture dans /app : refusée`, et `BLOQUÉ` pour `campus-frontend`, `web.autre-equipe`, `kubernetes.default` et `example.com` ; `campus-postgres:5432` reste `OUVERT`.
- [ ] Le Deployment `inondation` a été plafonné et `kubectl get events -n campus` montrait `exceeded quota: campus-quota`.
- [ ] `helm template … -f values-securise.yaml | kubectl apply --dry-run=server -f -` ne signale plus de violation `restricted` que pour `campus-postgres`.
- [ ] `/tmp/lab04/dispo-maj.log` et `/tmp/lab04/dispo-echec.log` ne contiennent que des `200` ; `helm history campus -n campus` montre la révision ratée puis le rollback.
- [ ] `values-securise.yaml` référence les trois images par digest (`@sha256:`), et `PRIORISATION-CVE.md` a ses trois lignes complétées.
- [ ] Le drain du worker a abouti (avec des messages de PDB) et `kubectl logs sonde -n autre-equipe` ne montrait que des `200` ; `kubectl get nodes` ne montre plus aucun `SchedulingDisabled`.
- [ ] `/tmp/lab04/kube-bench-apres.txt` montre `[PASS]` pour `1.3.2` et `1.4.1`, et le CronJob `kube-bench-hebdo` existe dans le namespace `audit`.
- [ ] Le nombre de `[WARN]` Docker Bench a baissé entre `docker-bench-avant.log` et `docker-bench-apres.log`, et `campus-pg-audit` était `healthy`.
- [ ] `trivy config` compte nettement moins d'échecs HIGH/CRITICAL sur le chart durci que sur le chart d'origine.
- [ ] `~/campus-app/securite/PLAN-DURCISSEMENT.md` contient au moins 12 mesures sur trois phases, couvre R1 à R10 (Docker et Kubernetes), les objectifs 1 à 4, des exceptions datées, un niveau de maturité, des KPI chiffrés (départ, actuel, cible, fréquence) et un rythme de revue.
