# Lab 03 — Intégrer la sécurité Kubernetes dans les pipelines et la supervision

---

## Objectif

> **Module Dawan : 4 — Intégrer la sécurité Kubernetes dans les pipelines et la supervision** · **Objectifs visés : 3 (intégrer des contrôles de sécurité dans les pipelines CI/CD) et 4 (superviser la sécurité et limiter l'impact d'une compromission)** · **Durée indicative : 4 h 00**

Le chart Helm de campus-app part en production avec un backend qui tourne en root, un mot de passe PostgreSQL écrit dans `values.yaml` et aucune NetworkPolicy. Personne ne s'en aperçoit, car aucun outil n'analyse le chart avant le déploiement. Trois semaines plus tard, quelqu'un ouvre un shell dans un pod `campus-backend`, lit `/etc/shadow`, scanne PostgreSQL et lit le Secret de la base. Il n'y a ni log centralisé, ni audit, ni alerte : l'équipe découvre l'intrusion par hasard.

Tu vas :
- analyser le chart Helm `campus-chart` et le dépôt GitOps avec **Kubesec** et **Checkov**, puis corriger le chart jusqu'à obtenir un second scan propre ;
- analyser un Terraform d'infrastructure campus avec **tfsec** et **Checkov**, et y ajouter une politique maison ;
- centraliser les **logs des pods**, les **événements du cluster** et les **audit logs de l'API server** (Loki, event-exporter, politique d'audit kubeadm) ;
- collecter les métriques de campus-app avec **Prometheus** et écrire des **règles d'alerte de sécurité** ;
- détecter les **comportements anormaux** avec **Falco** (shell, fichier sensible, pod privilégié, scan interne) et router les alertes vers Loki ;
- assembler le tout dans une **chaîne de contrôle de la build à la production** (GitHub Actions) et la documenter.

**La règle : aucune configuration n'atteint le cluster sans analyse statique, et aucun comportement anormal n'y passe inaperçu.**

---

## Le fil rouge — Campus Summer Portal

Campus Summer Portal (Portail Horizon Stages) publie des offres de stage et reçoit des candidatures. Le navigateur appelle le **frontend NGINX**, qui sert le site et relaie `/api/*` et `/actuator/*` vers le **backend Spring Boot**. Le backend lit et écrit dans **PostgreSQL**, et expose `/actuator/health` et `/actuator/prometheus` (métriques `campus_*`).

| Composant | Image utilisée par le chart | Port | Ce que l'atelier va attaquer puis durcir |
| :--- | :--- | :--- | :--- |
| `campus-frontend` | `regaieg/campus:frontend-1.0.0` (base `nginxinc/nginx-unprivileged:1.27-alpine`) | 8080 | Relaie `/actuator/*` au public. Bon point : l'image tourne déjà en non-root (UID 101). |
| `campus-backend` | `regaieg/campus:backend-1.0.0` (base `eclipse-temurin:21-jre`, **root**) | 8080 | `/api/*` sans authentification, Actuator `show-details: always`, jeton de ServiceAccount monté |
| `campus-postgres` | `postgres:16-alpine` | 5432 | Mot de passe en clair dans `values.yaml`, joignable par n'importe quel pod, données sur `emptyDir` |

Toutes les parties travaillent sur la même application, de la faille à sa correction vérifiée :

| Partie | Ce que tu montres sur campus-app |
| :--- | :--- |
| A | Le chart passe en production sans `securityContext`, sans NetworkPolicy, avec un secret en clair. Tu le corriges. |
| B | L'infrastructure (Terraform) qui héberge le cluster est ouverte à Internet. Tu la corriges. |
| C, D, E | Un attaquant agit dans le cluster. Tu le vois dans les logs, les audit logs, les métriques et Falco. |
| F | Tu automatises ces contrôles dans un pipeline et tu documentes la chaîne. |

---

## Prérequis — Vérifier un départ propre

**Durée : ≈ 10 min.** Tout se fait sur l'**EC2 de lab** (`bootstrap`), où `kubectl` pilote le cluster kubeadm (1 control plane + 2 workers, CNI Calico) créé dans [`labs/00-Installation-Cluster/`](../00-Installation-Cluster/README.md).

| Outil | Version | Rôle dans l'atelier |
| :--- | :--- | :--- |
| `kubectl` | 1.30 (comme le cluster) | Pilotage du cluster |
| Helm | v3 (déjà installé) | Rendu du chart, installation des piles |
| Kubesec | v2.14.2 | Score de sécurité des workloads |
| Checkov | 3.4.0 | Règles de sécurité Kubernetes, Helm et Terraform |
| tfsec | v1.28.14 | Règles de sécurité Terraform |
| Charts | `loki-stack` 2.10.2, `kube-prometheus-stack` 92.14.1, `falco` 9.2.1 | Supervision |
| Compte GitHub + `gh` | — | Partie F |

### Étape 1 — Vérifier le cluster et récupérer campus-app

**Objectif :** partir d'un cluster sain, d'une copie fraîche de campus-app et d'aucun reste d'un passage précédent.

```bash
kubectl get nodes
helm version --short
```

Résultat attendu : 3 nœuds `Ready` et une version `v3.x`.

Vérifie qu'il ne reste rien d'un passage précédent :

```bash
helm list -A | grep -E 'campus|loki|kube-prometheus-stack|falco' || echo "Aucune release de l'atelier"
kubectl get ns campus monitoring falco 2>/dev/null || echo "Aucun namespace de l'atelier"
kubectl get ns gatekeeper-system 2>/dev/null && echo "ATTENTION : Gatekeeper est actif (voir l'encadré)"
```

S'il reste des éléments, supprime-les :

```bash
helm uninstall falco -n falco 2>/dev/null
helm uninstall kube-prometheus-stack -n monitoring 2>/dev/null
helm uninstall loki -n monitoring 2>/dev/null
helm uninstall campus -n campus 2>/dev/null
kubectl delete ns campus monitoring falco --ignore-not-found
```

> **⚠️ Contrôles d'admission d'un autre atelier.** Si Gatekeeper ou des labels Pod Security Admission sont encore actifs, le pod privilégié de la Partie E sera refusé. Ce refus est normal (c'est la prévention du Module 3), mais il t'empêche d'observer la détection. Supprime-les le temps de l'atelier, ou fais la Partie E dans un namespace sans contrainte.

Récupère une copie **fraîche** de campus-app (le dépôt de formation est déjà cloné dans `~/formation` sur `bootstrap`). Si tu as encore la copie d'un atelier précédent, renomme-la au lieu de l'écraser :

```bash
[ -d ~/formation ] || git clone <URL_DU_DEPOT_DE_FORMATION> ~/formation
[ -d ~/campus-app ] && mv ~/campus-app ~/campus-app.avant-lab03-$(date +%Y%m%d%H%M)
cp -r ~/formation/campus-app ~/campus-app
mkdir -p ~/campus-app/securite/lab03
cd ~/campus-app/securite/lab03
```

Installe les outils de base et les scanners. Les versions sont épinglées et les binaires vérifiés par empreinte SHA-256 : un scanner falsifié serait le premier maillon compromis de la chaîne.

```bash
sudo apt-get update -qq && sudo apt-get install -y -qq jq python3-venv openssl

# Kubesec v2.14.2 (vérification de l'empreinte publiée)
cd /tmp
curl -sSLO https://github.com/controlplaneio/kubesec/releases/download/v2.14.2/kubesec_linux_amd64.tar.gz
curl -sSLO https://github.com/controlplaneio/kubesec/releases/download/v2.14.2/kubesec_checksums.txt
grep ' kubesec_linux_amd64.tar.gz$' kubesec_checksums.txt | sha256sum -c -
tar xzf kubesec_linux_amd64.tar.gz kubesec && sudo install kubesec /usr/local/bin/kubesec

# tfsec v1.28.14
curl -sSLO https://github.com/aquasecurity/tfsec/releases/download/v1.28.14/tfsec-linux-amd64
curl -sSLO https://github.com/aquasecurity/tfsec/releases/download/v1.28.14/tfsec_checksums.txt
grep ' tfsec-linux-amd64$' tfsec_checksums.txt | sha256sum -c -
sudo install tfsec-linux-amd64 /usr/local/bin/tfsec

# Checkov 3.4.0 dans un environnement virtuel (Ubuntu 24.04 refuse pip en global)
python3 -m venv ~/.venv-securite
~/.venv-securite/bin/pip install -q checkov==3.4.0
sudo ln -sf ~/.venv-securite/bin/checkov /usr/local/bin/checkov

kubesec version; tfsec --version; checkov --version
cd ~/campus-app/securite/lab03
```

Résultat attendu : `kubesec_linux_amd64.tar.gz: OK`, `tfsec-linux-amd64: OK`, puis les trois versions.

### Étape 2 — Déployer campus-app dans sa version d'origine

**Objectif :** disposer de l'application vulnérable, celle que les Parties C à E vont attaquer.

```bash
helm install campus ~/campus-app/campus-chart -n campus --create-namespace --set ingress.enabled=false
kubectl get pods -n campus -w
```

Arrête avec `Ctrl+C` quand les 5 pods (`campus-backend` ×2, `campus-frontend` ×2, `campus-postgres`) sont `1/1 Running`. Le backend met environ une minute à devenir prêt.

Dans un **second terminal** (laisse-le ouvert pendant tout l'atelier), ouvre l'accès au frontend :

```bash
kubectl port-forward svc/campus-frontend 8080:8080 -n campus
```

De retour dans le premier terminal :

```bash
curl -s http://localhost:8080/api/dashboard | jq .
```

Résultat attendu : un JSON avec les compteurs du tableau de bord (offres, candidatures).

> **💡 Le port-forward se coupe** chaque fois que les pods du frontend sont remplacés (Partie E). Relance alors la commande dans le second terminal.

---

## Partie A — Analyser les configurations Kubernetes et le chart Helm (≈ 50 min)

Le chart contient des templates, pas des manifests : les scanners analysent soit le chart lui-même (Checkov `--framework helm`), soit le **rendu** produit par `helm template` avec les valeurs d'un environnement donné. C'est ce rendu qui arrivera dans le cluster : c'est lui qu'il faut juger.

### Étape 3 — Rendre le chart et mesurer son score Kubesec

**Objectif :** obtenir les manifests exacts qui partent en production et constater les limites d'un score.

```bash
cd ~/campus-app/securite/lab03
helm template campus ~/campus-app/campus-chart -n campus --set ingress.enabled=false > rendu-avant.yaml
grep -E '^kind:' rendu-avant.yaml | sort | uniq -c
```

Résultat attendu : 3 `Deployment`, 3 `Service`, 1 `ConfigMap`, 1 `Secret`, et **aucun** `NetworkPolicy` ni `ServiceAccount`.

Regarde ce que Helm a rendu dans le Secret :

```bash
grep POSTGRES_PASSWORD rendu-avant.yaml
```

Le mot de passe `campus_secure_password` apparaît en clair : il vient de `values.yaml`, il est donc dans Git, dans chaque rendu, dans chaque log de CI qui affiche le rendu.

Scanne les workloads avec Kubesec :

```bash
kubesec scan rendu-avant.yaml > kubesec-avant.json || true
jq -r '.[] | select(.object|startswith("Deployment/")) | "\(.score)\t\(.object)"' kubesec-avant.json
```

> `|| true` : Kubesec renvoie un code d'erreur dès qu'un objet du fichier n'est pas un workload (Service, Secret…), même quand les Deployments sont analysés. Le filtre `jq` ne garde que les Deployments.

Résultat attendu :

```text
4	Deployment/campus-backend.default
4	Deployment/campus-frontend.default
4	Deployment/campus-postgres.default
```

Affiche le détail pour le backend :

```bash
jq -r '.[] | select(.object=="Deployment/campus-backend.default") | .scoring
  | "Points acquis : \([.passed[]?.id] | join(", "))\nConseils       : \([.advise[]?.id] | join(", "))"' kubesec-avant.json
```

Résultat attendu : les 4 points viennent uniquement des `requests` et `limits` (`LimitsCPU`, `LimitsMemory`, `RequestsCPU`, `RequestsMemory`). Les conseils citent `ServiceAccountName`, `RunAsNonRoot`, `ReadOnlyRootFilesystem`, `CapDropAll`…

<details>
<summary><strong>Point de contrôle — Un score de 4 « passe » le seuil classique (score ≥ 1). Le backend est-il sûr ?</strong></summary>

Non. Il tourne en root, avec toutes les capabilities par défaut, un système de fichiers modifiable et le jeton de ServiceAccount monté. Kubesec ne pénalise que les réglages **activement dangereux** (`privileged`, `hostPID`…) et accorde des points pour les bonnes pratiques présentes. Un chart « simplement négligé » obtient donc un score positif. Le seuil bloquant doit être fixé **au-dessus** du score d'un chart non durci (tu le fixeras à 10 à l'Étape 6), et Kubesec doit être complété par un outil à règles.

</details>

### Étape 4 — Auditer le chart avec Checkov

**Objectif :** obtenir la liste des écarts règle par règle, sur le chart, sur son rendu et sur le dépôt GitOps.

Analyse d'abord le chart tel quel. Checkov appelle `helm template` avec les valeurs par défaut du chart :

```bash
checkov -d ~/campus-app/campus-chart --framework helm --compact --quiet | grep -E 'Passed checks|Check:' | sort | uniq -c | sort -rn | head -20
```

Analyse ensuite le rendu de l'Étape 3, ce qui sera réellement déployé :

```bash
checkov -f rendu-avant.yaml --framework kubernetes --compact --quiet | grep -E 'Passed checks|Check:' | sort | uniq -c | sort -rn
```

Résultat attendu (Checkov 3.4.0) : `Failed checks: 52` environ. Range les échecs par risque campus :

| Risque sur campus-app | Règles Checkov (à vérifier dans ton rapport) |
| :--- | :--- |
| Conteneurs root, capabilities par défaut, élévation de privilèges | `CKV_K8S_20`, `CKV_K8S_23`, `CKV_K8S_28`, `CKV_K8S_37`, `CKV_K8S_40` |
| Pas de `securityContext`, pas de seccomp, FS modifiable | `CKV_K8S_29`, `CKV_K8S_30`, `CKV_K8S_31`, `CKV_K8S_22` |
| Jeton de ServiceAccount monté sans besoin | `CKV_K8S_38` |
| Aucune NetworkPolicy : PostgreSQL joignable par tout pod | `CKV2_K8S_6` |
| Secret injecté en variable d'environnement | `CKV_K8S_35` |
| Sondes manquantes (frontend, PostgreSQL) | `CKV_K8S_8`, `CKV_K8S_9` |
| Image non épinglée par digest, `pullPolicy` | `CKV_K8S_43`, `CKV_K8S_15` |
| Namespace absent du rendu | `CKV_K8S_21` |

Cherche maintenant le mot de passe avec le scanner de secrets de Checkov :

```bash
checkov -d ~/campus-app/campus-chart --framework secrets --compact
```

Résultat attendu : **aucun résultat**. `campus_secure_password` est un mot de passe à faible entropie, sans motif connu (ce n'est pas une clé AWS ni un jeton GitHub) : le détecteur ne le voit pas. Retiens qu'un scanner a des angles morts. Tu ajouteras un garde-fou dédié dans le pipeline (Partie F).

Le dépôt `campus-gitops/` est lui aussi déployé par un outil GitOps (Argo CD) : il passe par la même analyse. Rends-le avec Kustomize puis scanne-le :

```bash
kubectl kustomize ~/campus-app/campus-gitops > rendu-gitops.yaml
grep -E '^kind:' rendu-gitops.yaml
checkov -f rendu-gitops.yaml --framework kubernetes --compact --quiet | grep -E 'Passed checks|FAILED for'
```

Résultat attendu : `Failed checks: 16` environ sur le Deployment `podinfo` (aucune limite de ressources en plus). La `Route` OpenShift n'est **pas analysée** : Checkov ignore les types qu'il ne connaît pas, sans le dire.

<details>
<summary><strong>Point de contrôle — Pourquoi scanner le rendu plutôt que les templates ?</strong></summary>

Un template contient des `{{ … }}` : sa sécurité dépend des valeurs. Le même chart peut être sûr avec `values-securise.yaml` et dangereux avec les valeurs par défaut. En CI, on rend le chart **avec les valeurs de l'environnement cible**, puis on scanne ce rendu. `--framework helm` est utile en revue rapide, mais il ne juge que les valeurs par défaut.

</details>

### Étape 5 — Corriger le chart

**Objectif :** traiter chaque famille d'écarts dans ta copie du chart, en expliquant le risque évité.

Tu modifies `~/campus-app/campus-chart` (ta copie, jamais le dépôt de formation). Le release `campus` déjà déployé reste la version d'origine : la Partie E en a besoin pour l'attaque, puis l'y remplacera par la version durcie.

**1. Plus de mot de passe dans `values.yaml`.** Le template refusera le rendu si le mot de passe n'est pas fourni à l'installation :

```bash
cd ~/campus-app/campus-chart
sed -i 's/password: campus_secure_password/password: ""/' values.yaml
grep -n 'password' values.yaml
```

**2. Un ServiceAccount dédié, sans jeton.** Aucun pod campus n'appelle l'API Kubernetes. Un jeton monté est donc un cadeau pour l'attaquant qui ouvrira un shell à la Partie E.

```bash
cat > templates/serviceaccount.yaml <<'EOF'
apiVersion: v1
kind: ServiceAccount
metadata:
  name: campus-workload
  labels:
    {{- include "campus.labels" . | nindent 4 }}
# Aucun pod campus n'appelle l'API Kubernetes : pas de jeton monté
automountServiceAccountToken: false
EOF
```

**3. Backend durci.** L'image d'origine tourne en root, mais le JAR est lisible par tous : Kubernetes peut imposer l'UID 10001. Spring Boot écrit dans `/tmp`, que tu montes en `emptyDir` pour garder la racine en lecture seule. Actuator n'expose plus que `health` et `prometheus`, sans détails internes.

```bash
cat > templates/backend.yaml <<'EOF'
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
  # Actuator : seulement health et prometheus, sans détails internes
  MANAGEMENT_ENDPOINTS_WEB_EXPOSURE_INCLUDE: "health,prometheus"
  MANAGEMENT_ENDPOINT_HEALTH_SHOWDETAILS: "never"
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
      serviceAccountName: campus-workload
      automountServiceAccountToken: false
      securityContext:
        runAsNonRoot: true
        runAsUser: 10001
        runAsGroup: 10001
        seccompProfile:
          type: RuntimeDefault
      containers:
        - name: backend
          image: "{{ .Values.backend.image.repository }}:{{ .Values.backend.image.tag }}"
          imagePullPolicy: {{ .Values.backend.image.pullPolicy }}
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop: ["ALL"]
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
              mountPath: /tmp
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

**4. Frontend durci.** `nginx-unprivileged` tourne en UID 101 et écrit son PID et ses fichiers temporaires dans `/tmp`. L'UID 101 est inférieur à 10000 (règle `CKV_K8S_40`) : c'est une **exception justifiée**, tracée dans le manifest par une annotation que Checkov lit.

```bash
cat > templates/frontend.yaml <<'EOF'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: campus-frontend
  labels:
    {{- include "campus.labels" . | nindent 4 }}
    app.kubernetes.io/name: campus-frontend
    tier: frontend
  annotations:
    checkov.io/skip1: CKV_K8S_40=UID 101 impose par l'image nginx-unprivileged (non-root)
spec:
  replicas: {{ .Values.frontend.replicaCount }}
  selector:
    matchLabels:
      app.kubernetes.io/name: campus-frontend
  template:
    metadata:
      labels:
        {{- include "campus.labels" . | nindent 8 }}
        app.kubernetes.io/name: campus-frontend
        tier: frontend
    spec:
      serviceAccountName: campus-workload
      automountServiceAccountToken: false
      securityContext:
        runAsNonRoot: true
        runAsUser: 101
        runAsGroup: 101
        seccompProfile:
          type: RuntimeDefault
      containers:
        - name: frontend
          image: "{{ .Values.frontend.image.repository }}:{{ .Values.frontend.image.tag }}"
          imagePullPolicy: {{ .Values.frontend.image.pullPolicy }}
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop: ["ALL"]
          ports:
            - containerPort: {{ .Values.frontend.service.port }}
              name: http
          resources:
            {{- toYaml .Values.frontend.resources | nindent 12 }}
          readinessProbe:
            httpGet:
              path: /
              port: http
            initialDelaySeconds: 5
            periodSeconds: 10
          livenessProbe:
            httpGet:
              path: /
              port: http
            initialDelaySeconds: 10
            periodSeconds: 20
          volumeMounts:
            - name: tmp
              mountPath: /tmp
      volumes:
        - name: tmp
          emptyDir:
            sizeLimit: 32Mi
---
apiVersion: v1
kind: Service
metadata:
  name: campus-frontend
  labels:
    {{- include "campus.labels" . | nindent 4 }}
    app.kubernetes.io/name: campus-frontend
spec:
  type: {{ .Values.frontend.service.type }}
  selector:
    app.kubernetes.io/name: campus-frontend
  ports:
    - port: {{ .Values.frontend.service.port }}
      targetPort: 8080
      name: http
EOF
```

**5. PostgreSQL durci.** Dans l'image **alpine**, l'utilisateur `postgres` a l'UID **70** (l'UID 999 est celui de la variante Debian). `initdb` exige que l'UID existe dans `/etc/passwd` : garde 70. PostgreSQL écrit sa socket dans `/var/run/postgresql` et ses données dans `PGDATA`, placé dans un sous-dossier du volume. Le mot de passe devient obligatoire (`required`).

```bash
cat > templates/postgres.yaml <<'EOF'
apiVersion: v1
kind: Secret
metadata:
  name: campus-postgres-secret
  labels:
    {{- include "campus.labels" . | nindent 4 }}
    app.kubernetes.io/name: campus-postgres
type: Opaque
stringData:
  POSTGRES_DB: {{ .Values.database.credentials.database | quote }}
  POSTGRES_USER: {{ .Values.database.credentials.username | quote }}
  POSTGRES_PASSWORD: {{ required "database.credentials.password est obligatoire : passe-le avec --set" .Values.database.credentials.password | quote }}
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: campus-postgres
  labels:
    {{- include "campus.labels" . | nindent 4 }}
    app.kubernetes.io/name: campus-postgres
    tier: database
  annotations:
    checkov.io/skip1: CKV_K8S_40=UID 70 (utilisateur postgres de l'image alpine, non-root)
spec:
  replicas: 1
  selector:
    matchLabels:
      app.kubernetes.io/name: campus-postgres
  template:
    metadata:
      labels:
        {{- include "campus.labels" . | nindent 8 }}
        app.kubernetes.io/name: campus-postgres
        tier: database
    spec:
      serviceAccountName: campus-workload
      automountServiceAccountToken: false
      securityContext:
        runAsNonRoot: true
        runAsUser: 70
        runAsGroup: 70
        fsGroup: 70
        seccompProfile:
          type: RuntimeDefault
      containers:
        - name: postgres
          image: "{{ .Values.database.image.repository }}:{{ .Values.database.image.tag }}"
          imagePullPolicy: {{ .Values.database.image.pullPolicy }}
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop: ["ALL"]
          ports:
            - containerPort: 5432
              name: postgres
          envFrom:
            - secretRef:
                name: campus-postgres-secret
          env:
            - name: PGDATA
              value: /var/lib/postgresql/data/pgdata
          resources:
            {{- toYaml .Values.database.resources | nindent 12 }}
          readinessProbe:
            exec:
              command: ["pg_isready", "-U", {{ .Values.database.credentials.username | quote }}, "-d", {{ .Values.database.credentials.database | quote }}]
            initialDelaySeconds: 5
            periodSeconds: 10
          livenessProbe:
            exec:
              command: ["pg_isready", "-U", {{ .Values.database.credentials.username | quote }}, "-d", {{ .Values.database.credentials.database | quote }}]
            initialDelaySeconds: 20
            periodSeconds: 20
          volumeMounts:
            - name: data
              mountPath: /var/lib/postgresql/data
            - name: run
              mountPath: /var/run/postgresql
            - name: tmp
              mountPath: /tmp
      volumes:
        - name: data
          emptyDir: {}
        - name: run
          emptyDir: {}
        - name: tmp
          emptyDir: {}
---
apiVersion: v1
kind: Service
metadata:
  name: campus-postgres
  labels:
    {{- include "campus.labels" . | nindent 4 }}
    app.kubernetes.io/name: campus-postgres
spec:
  type: ClusterIP
  selector:
    app.kubernetes.io/name: campus-postgres
  ports:
    - port: 5432
      targetPort: 5432
      name: postgres
EOF
```

**6. NetworkPolicies.** Tout trafic entrant est refusé par défaut, puis chaque flux légitime est ouvert. Le backend accepte aussi le namespace `monitoring`, d'où Prometheus viendra collecter ses métriques (Partie D).

```bash
cat > templates/networkpolicy.yaml <<'EOF'
# 1. Tout trafic entrant est refusé par défaut dans le namespace
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: campus-default-deny-ingress
  labels:
    {{- include "campus.labels" . | nindent 4 }}
spec:
  podSelector: {}
  policyTypes: ["Ingress"]
---
# 2. Le frontend reçoit le trafic des utilisateurs (Ingress, port-forward)
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: campus-frontend-ingress
  labels:
    {{- include "campus.labels" . | nindent 4 }}
spec:
  podSelector:
    matchLabels:
      app.kubernetes.io/name: campus-frontend
  policyTypes: ["Ingress"]
  ingress:
    - ports:
        - protocol: TCP
          port: 8080
---
# 3. Le backend n'accepte que le frontend et Prometheus (namespace monitoring)
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: campus-backend-ingress
  labels:
    {{- include "campus.labels" . | nindent 4 }}
spec:
  podSelector:
    matchLabels:
      app.kubernetes.io/name: campus-backend
  policyTypes: ["Ingress"]
  ingress:
    - from:
        - podSelector:
            matchLabels:
              app.kubernetes.io/name: campus-frontend
        - namespaceSelector:
            matchLabels:
              kubernetes.io/metadata.name: monitoring
      ports:
        - protocol: TCP
          port: 8080
---
# 4. PostgreSQL n'accepte que le backend
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: campus-postgres-ingress
  labels:
    {{- include "campus.labels" . | nindent 4 }}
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
        - protocol: TCP
          port: 5432
EOF
```

**7. Les valeurs de l'environnement durci.** `pullPolicy: Always` force la vérification de l'image auprès du registre à chaque démarrage : un nœud ne réutilise pas une image locale qui aurait été altérée.

```bash
cat > values-securise.yaml <<'EOF'
# Valeurs de l'environnement durci (le mot de passe est passé avec --set, jamais écrit ici)
database:
  image:
    pullPolicy: Always
backend:
  image:
    pullPolicy: Always
frontend:
  image:
    pullPolicy: Always
ingress:
  enabled: false
EOF
```

### Étape 6 — Valider le chart corrigé et rescanner

**Objectif :** prouver que la correction est valide pour l'API server et propre pour les deux scanners.

Vérifie que le chart refuse de se rendre sans mot de passe :

```bash
cd ~/campus-app/securite/lab03
helm template campus ~/campus-app/campus-chart -n campus -f ~/campus-app/campus-chart/values-securise.yaml > /dev/null
```

Résultat attendu : `Error: execution error at (campus-chart/templates/postgres.yaml…): database.credentials.password est obligatoire : passe-le avec --set`.

Rends le chart avec un mot de passe **factice** (le rendu sert à l'analyse, pas au déploiement), puis fais-le valider par l'API server sans rien créer :

```bash
helm lint ~/campus-app/campus-chart --set database.credentials.password=FACTICE-analyse
helm template campus ~/campus-app/campus-chart -n campus \
  -f ~/campus-app/campus-chart/values-securise.yaml \
  --set database.credentials.password=FACTICE-analyse > rendu-apres.yaml
kubectl apply --dry-run=server -n campus -f rendu-apres.yaml
```

Résultat attendu : `1 chart(s) linted, 0 chart(s) failed`, puis une ligne `… (server dry run)` par objet, sans erreur.

Repasse Kubesec :

```bash
kubesec scan rendu-apres.yaml > kubesec-apres.json || true
jq -r '.[] | select(.object|startswith("Deployment/")) | "\(.score)\t\(.object)"' kubesec-apres.json
```

Résultat attendu : `14` pour le backend, `12` pour le frontend et PostgreSQL (contre 4 avant). Le seuil bloquant de la chaîne sera donc **score ≥ 10 par Deployment** : il refuse le chart d'origine et accepte le chart durci.

Repasse Checkov, avec un fichier d'**exceptions justifiées**. Une exception non écrite devient un « on verra plus tard » que personne ne revoit.

```bash
cat > .checkov.yaml <<'EOF'
# Exceptions acceptées et justifiées (à revoir à chaque sprint)
skip-check:
  - CKV_K8S_21   # namespace fixé par helm install -n campus, absent du rendu
  - CKV_K8S_43   # épinglage par digest : traité par la politique d'images (Module 2)
  - CKV_K8S_35   # secret en variable d'environnement : migration vers fichiers montés planifiée
compact: true
quiet: true
EOF
checkov --config-file .checkov.yaml -f rendu-apres.yaml --framework kubernetes | grep -E 'Passed checks|Check:'
echo "Code de sortie : ${PIPESTATUS[0]}"
checkov --config-file .checkov.yaml -f rendu-avant.yaml --framework kubernetes | grep -E 'Passed checks'
```

Résultat attendu :

```text
Passed checks: 257, Failed checks: 0, Skipped checks: 2
Code de sortie : 0
Passed checks: 219, Failed checks: 39, Skipped checks: 0
```

Les 2 `Skipped` sont les annotations `CKV_K8S_40` du frontend et de PostgreSQL. Le même fichier d'exceptions laisse 39 échecs au chart d'origine : le contrôle reste bloquant pour lui.

<details>
<summary><strong>Point de contrôle — Quelle différence entre <code>.checkov.yaml</code> et l'annotation <code>checkov.io/skip1</code> ?</strong></summary>

`.checkov.yaml` désactive une règle **pour tout le périmètre** scanné : réserve-le aux règles hors sujet pour ton contexte (ici, le namespace posé par Helm). L'annotation désactive une règle **pour une seule ressource**, avec la justification écrite à côté du code concerné : c'est la bonne place pour une exception locale (UID imposé par une image). Dans les deux cas, l'exception est versionnée, donc relue en revue de code.

</details>

---

## Partie B — Analyser l'infrastructure as code Terraform (≈ 25 min)

Le cluster tourne sur des instances AWS décrites en Terraform. Un groupe de sécurité ouvert ou un disque non chiffré annule le durcissement de Kubernetes : l'attaquant passe par en dessous. tfsec et Checkov analysent le code **avant** `terraform apply` : rien n'est créé dans AWS pendant cette partie.

### Étape 7 — Écrire le Terraform volontairement vulnérable

**Objectif :** disposer d'une infrastructure campus réaliste, avec les erreurs les plus fréquentes.

```bash
mkdir -p ~/campus-app/securite/lab03/terraform && cd ~/campus-app/securite/lab03
cat > terraform/main.tf <<'EOF'
# VOLONTAIREMENT NON SÉCURISÉ — démonstration
# Infrastructure AWS d'un environnement campus-app (analyse statique uniquement, jamais appliquée)

terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "5.70.0"
    }
  }
}

provider "aws" {
  region = "us-east-1"
}

variable "ami_id" {
  description = "AMI Ubuntu des noeuds Kubernetes"
  type        = string
  default     = "ami-00000000000000000" # factice
}

# 1. Groupe de sécurité des noeuds : tous les ports TCP ouverts à Internet
resource "aws_security_group" "campus_nodes" {
  name        = "campus-nodes-sg"
  description = "Noeuds du cluster campus"

  ingress {
    from_port   = 0
    to_port     = 65535
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# 2. Noeud du cluster : disque racine non chiffré, IMDSv1 autorisé, IP publique
resource "aws_instance" "campus_node" {
  ami                         = var.ami_id
  instance_type               = "t3.medium"
  vpc_security_group_ids      = [aws_security_group.campus_nodes.id]
  associate_public_ip_address = true

  metadata_options {
    http_tokens = "optional"
  }

  root_block_device {
    volume_size = 30
    encrypted   = false
  }

  tags = {
    Name = "campus-k8s-node"
  }
}

# 3. Volume des données PostgreSQL (candidatures, données personnelles) : non chiffré
resource "aws_ebs_volume" "campus_pgdata" {
  availability_zone = "us-east-1a"
  size              = 20
  encrypted         = false
}

# 4. Bucket des sauvegardes pg_dump : ni chiffrement, ni blocage d'accès public
resource "aws_s3_bucket" "campus_backups" {
  bucket = "campus-backups-exemple-factice"
}

# 5. Base PostgreSQL managée : publique, non chiffrée, mot de passe en clair
resource "aws_db_instance" "campus_db" {
  identifier          = "campus-db"
  engine              = "postgres"
  engine_version      = "16.4"
  instance_class      = "db.t3.micro"
  allocated_storage   = 20
  db_name             = "campus"
  username            = "campus"
  password            = "campus_secure_password"
  publicly_accessible = true
  storage_encrypted   = false
  skip_final_snapshot = true
}
EOF
```

### Étape 8 — Scanner avec tfsec et Checkov, puis ajouter une politique maison

**Objectif :** détecter les erreurs avant tout provisionnement et combler un angle mort des scanners.

```bash
tfsec terraform --no-color | grep -E 'Result #|critical|high|medium|low|problem'
```

Résultat attendu (tfsec v1.28.14) : `3 passed, 24 potential problem(s) detected`, dont 3 **CRITICAL** (ingress public, egress public, instance exposée) et 11 **HIGH** (IMDSv1, disques non chiffrés, bucket sans chiffrement ni blocage public, base publique non chiffrée…).

```bash
checkov -d terraform --framework terraform --compact --quiet | grep -E 'Passed checks|Check:'
```

Résultat attendu : `Failed checks: 31` environ.

<details>
<summary><strong>Point de contrôle — Quel lien entre <code>http_tokens = "optional"</code> et un pod compromis ?</strong></summary>

Avec IMDSv1, un simple `curl http://169.254.169.254/latest/meta-data/iam/security-credentials/…` depuis n'importe quel pod du nœud renvoie les identifiants AWS temporaires du rôle de l'instance. Un attaquant qui obtient un shell dans `campus-backend` (Partie E) sort alors de Kubernetes et attaque le compte AWS. `http_tokens = "required"` (IMDSv2) et `http_put_response_hop_limit = 1` empêchent un conteneur d'obtenir le jeton de session.

</details>

Cherche maintenant le mot de passe de la base. Aucun des deux rapports ne signale `password = "campus_secure_password"`. Écris une **politique Checkov maison** : elle interdit l'attribut `password` sur `aws_db_instance`, et impose ainsi le mot de passe géré par AWS Secrets Manager.

```bash
mkdir -p politiques
cat > politiques/rds-sans-mot-de-passe.yaml <<'EOF'
metadata:
  id: "CKV2_CAMPUS_1"
  name: "Le mot de passe RDS ne doit pas etre ecrit dans le code Terraform"
  category: "SECRETS"
definition:
  cond_type: "attribute"
  resource_types:
    - "aws_db_instance"
  attribute: "password"
  operator: "not_exists"
EOF
checkov -d terraform --framework terraform --external-checks-dir politiques --check CKV2_CAMPUS_1 --compact --quiet
```

Résultat attendu : `FAILED for resource: aws_db_instance.campus_db` sur `CKV2_CAMPUS_1`.

### Étape 9 — Corriger et rescanner

**Objectif :** obtenir un Terraform qui passe le seuil bloquant (aucun HIGH ni CRITICAL), avec des exceptions tracées.

Crée la version corrigée dans un dossier séparé :

```bash
mkdir -p terraform-corrige
cat > terraform-corrige/main.tf <<'EOF'
# Infrastructure AWS campus-app — version corrigée (analyse statique uniquement)

terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "5.70.0"
    }
  }
}

provider "aws" {
  region = "us-east-1"
}

variable "ami_id" {
  description = "AMI Ubuntu des noeuds Kubernetes"
  type        = string
  default     = "ami-00000000000000000" # factice
}

variable "admin_cidr" {
  description = "Réseau d'administration (VPN ou bastion) autorisé sur l'API server et SSH"
  type        = string
  default     = "10.0.100.0/24"
}

variable "vpc_cidr" {
  description = "Plage d'adresses du VPC"
  type        = string
  default     = "10.0.0.0/16"
}

# Clé KMS gérée par l'équipe, avec rotation annuelle
resource "aws_kms_key" "campus" {
  description         = "Chiffrement des donnees campus-app"
  enable_key_rotation = true
}

# 1. Groupe de sécurité : HTTPS public seulement ; API server et SSH depuis le réseau d'administration
resource "aws_security_group" "campus_nodes" {
  name        = "campus-nodes-sg"
  description = "Noeuds du cluster campus"

  ingress {
    description = "Portail campus en HTTPS (besoin metier : public)"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"] #tfsec:ignore:aws-ec2-no-public-ingress-sgr
  }

  ingress {
    description = "API server Kubernetes depuis le reseau d'administration"
    from_port   = 6443
    to_port     = 6443
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr]
  }

  ingress {
    description = "SSH depuis le reseau d'administration"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr]
  }

  egress {
    description = "Trafic interne au VPC"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = [var.vpc_cidr]
  }

  egress {
    description = "HTTPS sortant (registres d'images, mises a jour)"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"] #tfsec:ignore:aws-ec2-no-public-egress-sgr
  }
}

# 2. Noeud : disque chiffré, IMDSv2 obligatoire, pas d'IP publique directe
resource "aws_instance" "campus_node" {
  ami                         = var.ami_id
  instance_type               = "t3.medium"
  vpc_security_group_ids      = [aws_security_group.campus_nodes.id]
  associate_public_ip_address = false

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_size = 30
    encrypted   = true
    kms_key_id  = aws_kms_key.campus.arn
  }

  tags = {
    Name = "campus-k8s-node"
  }
}

# 3. Volume des données PostgreSQL : chiffré avec la clé de l'équipe
resource "aws_ebs_volume" "campus_pgdata" {
  availability_zone = "us-east-1a"
  size              = 20
  encrypted         = true
  kms_key_id        = aws_kms_key.campus.arn
}

# 4. Bucket des sauvegardes : chiffré, privé, versionné, journalisé
resource "aws_s3_bucket" "campus_backups" {
  bucket = "campus-backups-exemple-factice"
}

resource "aws_s3_bucket_server_side_encryption_configuration" "campus_backups" {
  bucket = aws_s3_bucket.campus_backups.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.campus.arn
    }
  }
}

resource "aws_s3_bucket_public_access_block" "campus_backups" {
  bucket                  = aws_s3_bucket.campus_backups.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "campus_backups" {
  bucket = aws_s3_bucket.campus_backups.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_logging" "campus_backups" {
  bucket        = aws_s3_bucket.campus_backups.id
  target_bucket = "campus-logs-exemple-factice"
  target_prefix = "s3/campus-backups/"
}

# 5. Base PostgreSQL : privée, chiffrée, mot de passe généré et stocké par AWS Secrets Manager
resource "aws_db_instance" "campus_db" {
  identifier                          = "campus-db"
  engine                              = "postgres"
  engine_version                      = "16.4"
  instance_class                      = "db.t3.micro"
  allocated_storage                   = 20
  db_name                             = "campus"
  username                            = "campus"
  manage_master_user_password         = true
  publicly_accessible                 = false
  storage_encrypted                   = true
  kms_key_id                          = aws_kms_key.campus.arn
  iam_database_authentication_enabled = true
  backup_retention_period             = 7
  deletion_protection                 = true
  skip_final_snapshot                 = false
  final_snapshot_identifier           = "campus-db-final"
}
EOF
```

Rescanne avec le seuil bloquant (`--minimum-severity HIGH` : tfsec sort en erreur s'il reste un HIGH ou un CRITICAL) :

```bash
tfsec terraform-corrige --no-color | grep -E 'Result #|passed|ignored|critical|high|medium|low'
tfsec terraform-corrige --minimum-severity HIGH > /dev/null; echo "Seuil HIGH, version corrigée : code $?"
tfsec terraform --minimum-severity HIGH > /dev/null; echo "Seuil HIGH, version d'origine : code $?"
checkov -d terraform-corrige --framework terraform --external-checks-dir politiques --check CKV2_CAMPUS_1 --compact --quiet
```

Résultat attendu :

```text
Result #1 LOW Instance does not have performance insights enabled.
  passed               31
  ignored              2
  ...
Seuil HIGH, version corrigée : code 0
Seuil HIGH, version d'origine : code 1
Passed checks: 1, Failed checks: 0, Skipped checks: 0
```

Les 2 `ignored` sont les commentaires `#tfsec:ignore:…` : HTTPS public est un **besoin métier**, l'egress HTTPS est nécessaire pour tirer les images. Checkov en mode complet signale encore une quinzaine d'améliorations (supervision détaillée, Multi-AZ, réplication du bucket…). Ce sont des choix de coût et de disponibilité, pas des expositions : documente-les plutôt que de les bloquer.

> **💡 tfsec est en fin de vie** : ses règles sont reprises dans `trivy config`, qui scanne aussi les Dockerfiles et les manifests. Tu utiliseras Trivy dans le pipeline de la Partie F.

---

## Partie C — Centraliser les logs, les événements et les audit logs (≈ 45 min)

Un pod supprimé emporte ses logs, un événement Kubernetes expire au bout d'une heure, et sans audit personne ne sait qui a lu un Secret. Cette partie conserve les trois sources hors des pods attaqués, là où un attaquant ne peut pas les effacer.

### Étape 10 — Installer Loki et préparer les outils de requête

**Objectif :** collecter les logs de tous les pods sans modifier les applications.

Promtail (DaemonSet) lit `/var/log/pods/` sur chaque nœud et pousse vers Loki.

```bash
helm repo add grafana https://grafana.github.io/helm-charts
helm repo update
helm install loki grafana/loki-stack --version 2.10.2 \
  --namespace monitoring --create-namespace \
  --set grafana.enabled=false \
  --wait --timeout 5m
kubectl get pods -n monitoring
```

Résultat attendu : `loki-0` et un `loki-promtail-*` par nœud (3), tous `1/1 Running`.

> **💡 `loki-stack` n'est plus maintenu** : il reste ici pour sa simplicité (une commande). En production, déploie le chart `loki` avec Grafana Alloy comme collecteur.

Garde Loki en `ClusterIP` et accède-y par port-forward. L'exposer en NodePort le publierait sur l'IP publique des nœuds, sans authentification : n'importe qui pourrait lire tes logs de sécurité.

```bash
kubectl port-forward -n monitoring svc/loki 3100:3100 > /dev/null 2>&1 &
sleep 3; curl -s http://localhost:3100/ready
```

Résultat attendu : `ready`.

Crée les fonctions de requête réutilisées jusqu'à la fin de l'atelier :

```bash
cat > ~/campus-app/securite/lab03/outils.sh <<'EOF'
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
source ~/campus-app/securite/lab03/outils.sh
```

> `direction=forward` lit la fenêtre dans l'ordre chronologique : sans lui, Loki part de la fin et peut renvoyer un résultat vide pour un pod déjà terminé. Recharge `outils.sh` dans chaque nouveau terminal.

### Étape 11 — Repérer une reconnaissance et un abus métier dans les logs campus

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

<details>
<summary><strong>Point de contrôle — Pourquoi Loki est-il léger, et quel en est le prix ?</strong></summary>

Loki n'indexe que les **labels** (`namespace`, `pod`, `container`…), pas le contenu des lignes. Le stockage reste donc peu coûteux, mais un filtre `|= "PATCH"` parcourt toutes les lignes des flux sélectionnés. Commence toujours par des labels précis (`namespace="campus", container="frontend"`) avant de filtrer le texte.

</details>

### Étape 12 — Centraliser les événements du cluster

**Objectif :** conserver les événements Kubernetes au-delà d'une heure, avec un collecteur limité au strict nécessaire.

Provoque un événement suspect : quelqu'un tente de lancer dans `campus` une image qui n'existe pas (faute de frappe ou typosquatting) :

```bash
kubectl run campus-image-inconnue -n campus --image=regaieg/campus:backend-9.9.9-inexistant --restart=Never
sleep 20
kubectl events -n campus --types=Warning
```

Résultat attendu : `Failed` / `ErrImagePull` / `BackOff` sur `pod/campus-image-inconnue`.

Ces événements disparaissent au bout d'une heure (rétention par défaut de l'API server). Déploie un **event-exporter** qui les écrit sur sa sortie standard. Promtail les collectera ensuite comme n'importe quel log.

> **⚠️ Le manifest officiel d'event-exporter donne `get/list/watch` sur `*/*`**, c'est-à-dire la lecture de tous les Secrets du cluster. Ici, le ClusterRole se limite aux événements, et `omitLookup: true` désactive l'enrichissement qui lit les objets concernés.

```bash
cat > ~/campus-app/securite/lab03/event-exporter.yaml <<'EOF'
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
kubectl apply --dry-run=server -f ~/campus-app/securite/lab03/event-exporter.yaml
kubectl apply -f ~/campus-app/securite/lab03/event-exporter.yaml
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

### Étape 13 — Activer les audit logs de l'API server

**Objectif :** enregistrer qui a fait quoi sur les ressources sensibles, sans jamais écrire le contenu d'un Secret dans les logs.

L'API server de kubeadm est un **pod statique** : le kubelet du control plane le recrée dès que son manifest `/etc/kubernetes/manifests/kube-apiserver.yaml` change. Pendant environ une minute, `kubectl` ne répondra plus : c'est normal.

> **⚠️ Garde la sauvegarde hors de `/etc/kubernetes/manifests/`.** Le kubelet démarre **tout** fichier `.yaml` de ce dossier : une copie `kube-apiserver.yaml.bak` posée à côté lancerait un second API server.

Ouvre une session SSH sur le nœud **`k8s-control`**, avec la commande « SSH sur le control plane » affichée à la fin de la création du cluster (atelier d'installation, Option B). Toutes les commandes de cette étape s'y exécutent.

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

<details>
<summary><strong>Point de contrôle — Pourquoi <code>Metadata</code> et pas <code>RequestResponse</code> pour les Secrets ?</strong></summary>

Au niveau `RequestResponse`, l'API server écrit le corps de la réponse dans le journal, donc la **valeur du Secret** (en base64). Le journal d'audit deviendrait lui-même une fuite de secrets, lisible par toute personne qui a accès aux logs. `Metadata` enregistre l'utilisateur, le verbe, la ressource, l'IP et le code retour : assez pour l'enquête, sans contenu sensible.

</details>

Sauvegarde le manifest, puis ajoute les options d'audit et les deux volumes. Les commandes ne modifient rien si l'audit est déjà actif :

```bash
M=/etc/kubernetes/manifests/kube-apiserver.yaml
sudo cp "$M" /root/kube-apiserver.yaml.avant-audit
if ! sudo grep -q 'audit-policy-file' "$M"; then
  sudo sed -i '/^    - kube-apiserver$/a\    - --audit-policy-file=/etc/kubernetes/audit/policy.yaml\n    - --audit-log-path=/var/log/kubernetes/audit/audit.log\n    - --audit-log-maxage=7\n    - --audit-log-maxbackup=3\n    - --audit-log-maxsize=50' "$M"
  sudo sed -i '/^    volumeMounts:$/a\    - mountPath: /etc/kubernetes/audit\n      name: audit-policy\n      readOnly: true\n    - mountPath: /var/log/kubernetes/audit\n      name: audit-log' "$M"
  sudo sed -i '/^  volumes:$/a\  - hostPath:\n      path: /etc/kubernetes/audit\n      type: DirectoryOrCreate\n    name: audit-policy\n  - hostPath:\n      path: /var/log/kubernetes/audit\n      type: DirectoryOrCreate\n    name: audit-log' "$M"
fi
sudo grep -n -E 'audit' "$M"
```

Résultat attendu : 5 lignes `--audit-…` sous `- kube-apiserver`, 2 `mountPath` et 2 `hostPath` contenant `audit`.

Attends le redémarrage de l'API server :

```bash
sleep 30
until sudo crictl ps --name kube-apiserver --state running -q | grep -q .; do sleep 5; done
until kubectl get --raw /readyz > /dev/null 2>&1; do sleep 5; done
echo "API server prêt"; sudo ls -l /var/log/kubernetes/audit/
```

Résultat attendu : `API server prêt`, puis un fichier `audit.log` qui grossit.

> **⚠️ Si l'API server ne revient pas après 3 minutes**, restaure la sauvegarde et cherche l'erreur dans les logs du conteneur :
> `sudo cp /root/kube-apiserver.yaml.avant-audit /etc/kubernetes/manifests/kube-apiserver.yaml`
> puis `sudo crictl ps -a --name kube-apiserver` et `sudo crictl logs <ID>`.

### Étape 14 — Retrouver qui a lu le Secret de la base

**Objectif :** prouver, à partir des audit logs, une lecture légitime et une tentative refusée sur `campus-postgres-secret`.

Depuis **`bootstrap`** (ton terminal habituel), lis le Secret comme un administrateur, puis tente la même lecture avec l'identité du ServiceAccount `default` de `campus`, comme le ferait un attaquant qui a volé son jeton :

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

> Reste connecté à `k8s-control` dans un terminal : tu reliras ce journal à la Partie E.

---

## Partie D — Superviser les métriques et alerter (≈ 30 min)

Les logs disent **quoi**, les métriques disent **combien** et **depuis quand**. Un conteneur qui redémarre en boucle ou une rafale de `404` ne laisse presque rien dans les logs, mais saute aux yeux sur une courbe.

### Étape 15 — Installer kube-prometheus-stack

**Objectif :** déployer Prometheus, Alertmanager, kube-state-metrics et Grafana, configurés pour lire les ServiceMonitors de tous les namespaces.

```bash
cat > ~/campus-app/securite/lab03/kps-values.yaml <<'EOF'
prometheus:
  prometheusSpec:
    retention: 2d
    # Lire les ServiceMonitors et PrometheusRules de tous les namespaces, sans label imposé
    serviceMonitorSelectorNilUsesHelmValues: false
    ruleSelectorNilUsesHelmValues: false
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
  additionalDataSources:
    - name: Loki
      type: loki
      url: http://loki.monitoring.svc.cluster.local:3100
EOF
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update
helm install kube-prometheus-stack prometheus-community/kube-prometheus-stack --version 92.14.1 \
  --namespace monitoring \
  -f ~/campus-app/securite/lab03/kps-values.yaml \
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

### Étape 16 — Collecter les métriques de campus-backend

**Objectif :** faire scraper `/actuator/prometheus` par Prometheus, sans modifier l'application.

```bash
cat > ~/campus-app/securite/lab03/campus-servicemonitor.yaml <<'EOF'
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
kubectl apply --dry-run=server -f ~/campus-app/securite/lab03/campus-servicemonitor.yaml
kubectl apply -f ~/campus-app/securite/lab03/campus-servicemonitor.yaml
sleep 45
promql 'up{namespace="campus"}'
promql 'campus_published_offers'
```

Résultat attendu : deux cibles (une par réplique du backend) à `1`, puis le nombre d'offres publiées par pod.

### Étape 17 — Écrire les règles d'alerte de sécurité

**Objectif :** transformer trois signaux d'attaque en alertes, au lieu de compter sur quelqu'un qui regarde un tableau de bord.

| Alerte | Ce qu'elle détecte | Signal |
| :--- | :--- | :--- |
| `CampusRafaleErreursHTTP` | Scan de chemins, fuzzing, force brute sur l'API | Taux de réponses 4xx/5xx du backend |
| `CampusRedemarragesConteneur` | Crash provoqué, exploitation qui fait tomber le processus, conteneur tué | Redémarrages d'un conteneur campus |
| `ClusterRefusAPIServer` | Jeton volé utilisé pour sonder les droits (énumération RBAC) | Taux de réponses 403 de l'API server |

```bash
cat > ~/campus-app/securite/lab03/campus-alertes.yaml <<'EOF'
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
kubectl apply --dry-run=server -f ~/campus-app/securite/lab03/campus-alertes.yaml
kubectl apply -f ~/campus-app/securite/lab03/campus-alertes.yaml
sleep 30
curl -s http://localhost:9090/api/v1/rules | jq -r '.data.groups[] | select(.name=="campus-securite") | .rules[] | "\(.name) : \(.health)"'
```

Résultat attendu : les 3 règles avec l'état `ok`.

### Étape 18 — Déclencher les alertes et les observer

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

<details>
<summary><strong>Point de contrôle — Les 30 refus 403 apparaissent-ils aussi ailleurs ?</strong></summary>

Oui. Sur `k8s-control`, `sudo grep '"code":403' /var/log/kubernetes/audit/audit.log | jq -c 'select(.objectRef.resource=="secrets") | {qui: .impersonatedUser.username, ns: .objectRef.namespace}' | sort | uniq -c` montre les 30 tentatives et l'identité utilisée. La métrique donne l'**alerte** (« il se passe quelque chose »), l'audit log donne l'**enquête** (« qui, quoi, d'où »).

</details>

---

## Partie E — Détecter les comportements anormaux avec Falco (≈ 40 min)

Les scanners jugent la configuration, Prometheus mesure des volumes. Mais un `cat /etc/shadow` dans un conteneur ne fait ni une erreur HTTP ni une ligne de log applicatif. Falco observe les **appels système** de chaque nœud (driver eBPF) et compare chaque action à des règles.

### Étape 19 — Installer Falco avec des règles campus et un routage vers Loki

**Objectif :** détecter, en plus des règles standard, les scans internes et les shells dans un conteneur privilégié, et envoyer chaque alerte dans Loki.

Le jeu de règles **stable** de Falco ne contient ni règle « outil de scan » ni règle « pod privilégié » (elles sont dans les jeux expérimentaux, non chargés par défaut). Tu les écris. Falcosidekick reçoit les alertes de Falco et les pousse dans Loki : elles y rejoignent les logs et les événements, au lieu de rester dans `kubectl logs`.

```bash
cat > ~/campus-app/securite/lab03/falco-values.yaml <<'EOF'
driver:
  kind: modern_ebpf          # sonde eBPF CO-RE : aucun module noyau à compiler
tty: true                    # alertes affichées immédiatement dans kubectl logs
falco:
  json_output: true
  append_output:
    - suggested_output: true
    - match:
        source: syscall
      extra_fields:
        - k8s.ns.name
        - k8s.pod.name
falcosidekick:
  enabled: true
  config:
    loki:
      hostport: http://loki.monitoring.svc.cluster.local:3100
customRules:
  campus-rules.yaml: |-
    - list: campus_outils_reconnaissance
      items: [nmap, masscan, zmap, nc, ncat, netcat]

    - rule: Outil de reconnaissance reseau dans un conteneur
      desc: Un outil de scan ou de connexion brute est lance dans un conteneur (reconnaissance interne)
      condition: spawned_process and container and proc.name in (campus_outils_reconnaissance)
      output: Outil de reconnaissance lance dans un conteneur (cmd=%proc.cmdline user=%user.name pod=%k8s.pod.name ns=%k8s.ns.name image=%container.image.repository)
      priority: WARNING
      tags: [network, mitre_discovery, T1046]

    - rule: Shell dans un conteneur privilegie
      desc: Un shell est lance dans un conteneur privilegie (risque d'evasion vers le noeud)
      condition: spawned_process and container and container.privileged=true and proc.name in (shell_binaries)
      output: Shell dans un conteneur privilegie (cmd=%proc.cmdline pod=%k8s.pod.name ns=%k8s.ns.name image=%container.image.repository)
      priority: CRITICAL
      tags: [container, mitre_privilege_escalation, T1611]
EOF
helm repo add falcosecurity https://falcosecurity.github.io/charts
helm repo update
helm install falco falcosecurity/falco --version 9.2.1 \
  --namespace falco --create-namespace \
  -f ~/campus-app/securite/lab03/falco-values.yaml \
  --wait --timeout 10m
kubectl get pods -n falco
```

Résultat attendu : un pod `falco-*` par nœud (3), en `2/2 Running`, et deux pods `falco-falcosidekick-*`.

Vérifie que tes règles sont chargées sans erreur :

```bash
kubectl logs -n falco -l app.kubernetes.io/name=falco -c falco --tail=-1 --max-log-requests=5 \
  | grep -iE 'campus-rules|error' | head -5
```

Résultat attendu : `Loading rules from: /etc/falco/rules.d/campus-rules.yaml…` et aucune ligne `error`.

Dans un **troisième terminal**, laisse tourner le flux des alertes qui concernent `campus` :

```bash
kubectl logs -n falco -l app.kubernetes.io/name=falco -c falco -f --max-log-requests=5 \
  | grep --line-buffered '^{' \
  | jq -r --unbuffered 'select(.output_fields["k8s.ns.name"]=="campus") | [.time[11:19], .priority, .rule, .output_fields["k8s.pod.name"]] | @tsv'
```

### Étape 20 — Attaquer campus-backend depuis l'intérieur

**Objectif :** jouer les premiers gestes d'un attaquant qui a obtenu un shell, et constater leur détection.

```bash
kubectl exec -it -n campus deploy/campus-backend -- sh
```

Dans le shell du conteneur :

```bash
id
cat /etc/shadow | head -3
ls /var/run/secrets/kubernetes.io/serviceaccount/
exit
```

Résultat attendu dans le shell : `uid=0(root)`, les premières lignes de `/etc/shadow`, et les fichiers `ca.crt`, `namespace`, `token` (jeton monté par défaut).

Résultat attendu dans le terminal de surveillance, en 10 à 15 secondes :

```text
10:41:03  Notice    Terminal shell in container      campus-backend-…
10:41:09  Warning   Read sensitive file untrusted    campus-backend-…
```

### Étape 21 — Lancer un pod privilégié et un scan interne

**Objectif :** détecter une tentative d'évasion vers le nœud et une reconnaissance réseau vers PostgreSQL.

Un pod `privileged: true` voit tous les périphériques du nœud. C'est le point de départ classique d'une évasion (montage du disque de l'hôte). Compare avec un pod normal :

```bash
kubectl run campus-debug-priv -n campus --image=busybox:1.37.0 --restart=Never \
  --overrides='{"spec":{"containers":[{"name":"campus-debug-priv","image":"busybox:1.37.0","command":["sleep","3600"],"securityContext":{"privileged":true}}]}}'
kubectl run campus-debug -n campus --image=busybox:1.37.0 --restart=Never -- sleep 3600
kubectl wait --for=condition=Ready pod/campus-debug-priv pod/campus-debug -n campus --timeout=60s
echo "Périphériques vus (privilégié) : $(kubectl exec -n campus campus-debug-priv -- sh -c 'ls /dev | wc -l')"
echo "Périphériques vus (normal)     : $(kubectl exec -n campus campus-debug -- sh -c 'ls /dev | wc -l')"
```

Résultat attendu : plusieurs dizaines de périphériques dans le pod privilégié, une quinzaine dans le pod normal. Le terminal de surveillance affiche `Critical  Shell dans un conteneur privilegie  campus-debug-priv`.

Simule maintenant la reconnaissance interne d'un attaquant installé dans le namespace :

```bash
kubectl run campus-scan -n campus --image=nicolaka/netshoot:v0.16 --restart=Never -- sleep 3600
kubectl wait --for=condition=Ready pod/campus-scan -n campus --timeout=90s
kubectl exec -n campus campus-scan -- nmap -sT -Pn -p 5432,8080 campus-postgres campus-backend
```

Résultat attendu : `5432/tcp open postgresql` et `8080/tcp open http-proxy`. N'importe quel pod du namespace joint la base. Le terminal de surveillance affiche `Warning  Outil de reconnaissance reseau dans un conteneur  campus-scan`.

### Étape 22 — Exploiter les alertes routées et corréler

**Objectif :** retrouver les alertes Falco dans Loki, puis relier la création du pod privilégié à son auteur dans les audit logs.

Les alertes ont été poussées par Falcosidekick dans Loki :

```bash
logql '{source="syscall"} |= "campus"' "30 minutes ago" 20 | cut -c1-220
logql_count 'sum by (priority) (count_over_time({source="syscall"} |= "ns=campus" [30m]))'
```

Résultat attendu : les lignes des alertes de l'Étape 20 et de l'Étape 21, et un décompte par priorité. Un pic d'alertes `Critical` pourrait à son tour déclencher une alerte Grafana : la détection ne dépend plus d'une lecture manuelle.

Sur **`k8s-control`**, retrouve qui a créé le pod privilégié, quand et depuis quelle adresse :

```bash
sudo jq -c 'select(.objectRef.resource=="pods" and .verb=="create" and .objectRef.namespace=="campus")
  | select([.requestObject.spec.containers[]?.securityContext.privileged] | any)
  | {quand: .requestReceivedTimestamp, qui: .user.username, depuis: .sourceIPs[0], pod: .objectRef.name, code: .responseStatus.code}' \
  /var/log/kubernetes/audit/audit.log
sudo jq -c 'select(.objectRef.subresource=="exec") | {quand: .requestReceivedTimestamp, qui: .user.username, pod: .objectRef.name}' \
  /var/log/kubernetes/audit/audit.log | tail -5
```

> L'audit range `exec` dans le champ `objectRef.subresource` (la ressource reste `pods`), d'où le filtre.

Résultat attendu : une ligne `campus-debug-priv` créée par `kubernetes-admin` (code `201`), puis les `exec` vers `campus-backend` et les pods de test. Tu reconstitues la chronologie complète : **qui** (audit), **quoi au niveau système** (Falco), **quel effet** (logs et métriques).

<details>
<summary><strong>Point de contrôle — Falco a-t-il bloqué l'attaque ?</strong></summary>

Non. Falco **détecte**, il ne bloque pas : `/etc/shadow` a bien été lu et le scan a abouti. Détecter réduit le temps de réaction. Ce sont la configuration (non-root, pas de jeton, NetworkPolicy) et l'admission (Pod Security Admission, Gatekeeper, Module 3) qui **empêchent**. C'est l'objet de l'étape suivante.

</details>

### Étape 23 — Remédier et vérifier

**Objectif :** remplacer la version vulnérable par le chart durci de la Partie A, puis rejouer l'attaque.

> Si tu n'as pas fait la Partie A, fais d'abord l'Étape 5 (5 min de copier-coller).

Supprime les pods de test. Génère ensuite un mot de passe aléatoire qui n'est écrit dans aucun fichier, et déploie le chart durci :

```bash
kubectl delete pod campus-debug-priv campus-debug campus-scan -n campus
PG_PASS="$(openssl rand -base64 24 | tr -d '/+=')"
helm upgrade campus ~/campus-app/campus-chart -n campus \
  -f ~/campus-app/campus-chart/values-securise.yaml \
  --set database.credentials.password="$PG_PASS"
unset PG_PASS
kubectl rollout status deploy/campus-postgres deploy/campus-backend deploy/campus-frontend -n campus --timeout=5m
```

> PostgreSQL est sur `emptyDir` : le nouveau pod repart d'une base vide, réinitialisée avec le nouveau mot de passe, et le backend recrée les données de démonstration. En production, une base sur `emptyDir` perdrait toutes les candidatures à chaque redémarrage.

Relance le port-forward du frontend dans le second terminal, puis vérifie que l'application fonctionne toujours :

```bash
curl -s http://localhost:8080/api/dashboard | jq -c .
curl -s http://localhost:8080/actuator/health | jq -c .
promql 'up{namespace="campus"}'
```

Résultat attendu : le tableau de bord, `{"status":"UP"}` **sans** détail des composants, et les deux cibles Prometheus à `1` (la NetworkPolicy laisse passer le namespace `monitoring`).

Rejoue l'attaque :

```bash
kubectl exec -n campus deploy/campus-backend -- sh -c 'id; cat /etc/shadow; ls /var/run/secrets/kubernetes.io/serviceaccount/ 2>&1'
kubectl run campus-scan -n campus --image=nicolaka/netshoot:v0.16 --restart=Never -- sleep 3600
kubectl wait --for=condition=Ready pod/campus-scan -n campus --timeout=90s
kubectl exec -n campus campus-scan -- nmap -sT -Pn -p 5432,8080 campus-postgres campus-backend
kubectl delete pod campus-scan -n campus
```

Résultat attendu :

```text
uid=10001 gid=10001 groups=10001
cat: /etc/shadow: Permission denied
ls: cannot access '/var/run/secrets/kubernetes.io/serviceaccount/': No such file or directory
…
5432/tcp filtered postgresql
8080/tcp filtered http-proxy
```

Le scan est toujours **détecté** par Falco (regarde le terminal de surveillance), et un `kubectl exec -it … -- sh` interactif le serait aussi. Mais l'attaquant n'est plus root, n'a plus de jeton, et ne joint plus ni la base ni le backend. `Read sensitive file untrusted` n'apparaît plus, puisque la lecture a échoué.

---

## Partie F — Atelier fil rouge : définir une chaîne de contrôle de sécurité, de la build à la production (≈ 40 min)

**Livrable attendu (évalué) :** un dépôt GitHub `campus-devsecops` dont le pipeline enchaîne les contrôles des Parties A et B, plus l'analyse du code et de l'image, et un fichier `CHAINE-CONTROLE.md` complété.

```mermaid
flowchart LR
  A[Commit / PR] --> B[1. Code<br/>tests Maven, Semgrep,<br/>Trivy fs]
  A --> C[2. Configurations<br/>Trivy config, Kubesec,<br/>Checkov, tfsec]
  B --> D[3. Image<br/>build, Trivy image,<br/>push GHCR]
  C --> D
  D --> E[4. Déploiement<br/>approbation manuelle]
  E --> F[Cluster<br/>admission - Module 3]
  F --> G[Exécution<br/>Falco, Loki, Prometheus,<br/>audit logs]
```

### Étape 24 — Préparer le dépôt

**Objectif :** réunir dans un dépôt le code, le chart durci, le Terraform corrigé et les exceptions.

```bash
mkdir -p ~/campus-devsecops && cd ~/campus-devsecops
git init -b main
cp -r ~/campus-app/backend ~/campus-app/frontend ~/campus-app/campus-chart .
cp -r ~/campus-app/securite/lab03/terraform-corrige terraform
cp -r ~/campus-app/securite/lab03/politiques .
cp ~/campus-app/securite/lab03/.checkov.yaml .
touch .trivyignore
cat > .gitignore <<'EOF'
target/
.terraform/
*.tfstate*
*.tfvars
kubeconfig*
*.pem
.env
EOF
ls -a
```

> **Plan B** : si tu n'as pas fait les Parties A ou B, copie le chart d'origine (`~/formation/campus-app/campus-chart`) et le Terraform vulnérable de l'Étape 7. Le job `configurations` échouera, et c'est le résultat attendu : la chaîne bloque.

### Étape 25 — Écrire le pipeline

**Objectif :** traduire la chaîne en jobs GitHub Actions dont chaque étape a un seuil bloquant explicite.

Le pipeline Python de l'atelier d'origine (Bandit, Safety) est remplacé par son équivalent Java : tests Maven, Semgrep pour le code, Trivy pour les dépendances Maven, les secrets, le Dockerfile et l'image. Aucun secret n'est à créer : la publication sur GHCR utilise le jeton éphémère `GITHUB_TOKEN`, limité par le bloc `permissions`.

```bash
mkdir -p .github/workflows
cat > .github/workflows/chaine-securite.yml <<'EOF'
name: Chaine de controle campus

on:
  push:
    branches: ["main"]
  pull_request:
    branches: ["main"]

# Moindre privilège : lecture seule par défaut, élargie job par job
permissions:
  contents: read

env:
  TRIVY_VERSION: v0.76.1

jobs:
  code:
    name: 1. Code et dependances
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v6.0.3
      - uses: actions/setup-java@v6.0.1
        with:
          distribution: temurin
          java-version: "21"
          cache: maven
      - name: Build et tests Maven
        run: mvn -B -f backend/pom.xml verify
      - name: SAST Java (Semgrep) - bloquant sur ERROR
        run: |
          pipx install semgrep==1.181.1
          semgrep scan --config p/java --error --severity ERROR backend/src
      - name: SCA et secrets (Trivy fs) - bloquant sur CRITICAL corrigeable
        # Action épinglée par SHA de commit : un tag peut être déplacé par un attaquant
        uses: aquasecurity/trivy-action@ed142fd0673e97e23eac54620cfb913e5ce36c25 # v0.36.0
        with:
          scan-type: fs
          scan-ref: backend
          scanners: vuln,secret
          severity: CRITICAL
          ignore-unfixed: true
          exit-code: "1"
          trivyignores: .trivyignore
          version: ${{ env.TRIVY_VERSION }}

  configurations:
    name: 2. Configurations (Dockerfile, chart, Terraform)
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v6.0.3
      - name: Dockerfile backend (Trivy config) - bloquant sur HIGH
        uses: aquasecurity/trivy-action@ed142fd0673e97e23eac54620cfb913e5ce36c25 # v0.36.0
        with:
          scan-type: config
          scan-ref: backend
          severity: HIGH,CRITICAL
          exit-code: "1"
          version: ${{ env.TRIVY_VERSION }}
      - uses: azure/setup-helm@v5.0.1
        with:
          version: v3.22.1
      - name: Aucun mot de passe dans les values du chart
        run: |
          if grep -nE 'password:[[:space:]]*([^"[:space:]#]|"[^"]+")' campus-chart/values*.yaml; then
            echo "::error::Mot de passe en clair dans les values du chart"; exit 1
          fi
      - name: Rendu du chart avec les valeurs de production
        run: |
          helm lint campus-chart --set database.credentials.password=FACTICE-ci
          helm template campus campus-chart -n campus -f campus-chart/values-securise.yaml \
            --set database.credentials.password=FACTICE-ci > rendu.yaml
      - name: Kubesec - score minimal 10 par Deployment
        run: |
          curl -sSLO https://github.com/controlplaneio/kubesec/releases/download/v2.14.2/kubesec_linux_amd64.tar.gz
          curl -sSLO https://github.com/controlplaneio/kubesec/releases/download/v2.14.2/kubesec_checksums.txt
          grep ' kubesec_linux_amd64.tar.gz$' kubesec_checksums.txt | sha256sum -c -
          tar xzf kubesec_linux_amd64.tar.gz kubesec
          ./kubesec scan rendu.yaml > kubesec.json || true
          jq -r '.[] | select(.object|startswith("Deployment/")) | "\(.score)\t\(.object)"' kubesec.json
          test "$(jq '[.[] | select(.object|startswith("Deployment/")) | select(.score < 10)] | length' kubesec.json)" -eq 0
      - name: Checkov - manifests rendus et politique Terraform maison
        run: |
          pipx install checkov==3.4.0
          checkov --config-file .checkov.yaml -f rendu.yaml --framework kubernetes
          checkov -d terraform --framework terraform --external-checks-dir politiques --check CKV2_CAMPUS_1 --compact
      - name: tfsec - bloquant sur HIGH et CRITICAL
        run: |
          curl -sSLO https://github.com/aquasecurity/tfsec/releases/download/v1.28.14/tfsec-linux-amd64
          curl -sSLO https://github.com/aquasecurity/tfsec/releases/download/v1.28.14/tfsec_checksums.txt
          grep ' tfsec-linux-amd64$' tfsec_checksums.txt | sha256sum -c -
          chmod +x tfsec-linux-amd64
          ./tfsec-linux-amd64 terraform --minimum-severity HIGH

  image:
    name: 3. Build et scan de l'image
    needs: [code, configurations]
    runs-on: ubuntu-24.04
    permissions:
      contents: read
      packages: write
    outputs:
      image: ${{ steps.publication.outputs.image }}
    steps:
      - uses: actions/checkout@v6.0.3
      - name: Nom de l'image (GHCR exige des minuscules)
        run: echo "IMAGE=ghcr.io/${GITHUB_REPOSITORY_OWNER,,}/campus-backend:${GITHUB_SHA}" >> "$GITHUB_ENV"
      - name: Build (Maven dans le Dockerfile multi-etapes)
        run: docker build -t "$IMAGE" backend
      - name: Trivy image - bloquant sur CRITICAL corrigeable
        uses: aquasecurity/trivy-action@ed142fd0673e97e23eac54620cfb913e5ce36c25 # v0.36.0
        with:
          scan-type: image
          image-ref: ${{ env.IMAGE }}
          severity: CRITICAL
          ignore-unfixed: true
          exit-code: "1"
          trivyignores: .trivyignore
          version: ${{ env.TRIVY_VERSION }}
      - name: Publication sur GHCR (main uniquement, apres tous les controles)
        id: publication
        if: github.ref == 'refs/heads/main' && github.event_name == 'push'
        env:
          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}
        run: |
          echo "$GH_TOKEN" | docker login ghcr.io -u "$GITHUB_ACTOR" --password-stdin
          docker push "$IMAGE"
          echo "image=$IMAGE" >> "$GITHUB_OUTPUT"

  deploiement:
    name: 4. Deploiement (approbation manuelle)
    needs: image
    if: github.ref == 'refs/heads/main' && github.event_name == 'push'
    runs-on: ubuntu-24.04
    environment: production
    steps:
      - name: Trace de la mise en production
        env:
          IMAGE: ${{ needs.image.outputs.image }}
        run: |
          {
            echo "### Image validee par toute la chaine"
            echo ""
            echo "- Image : $IMAGE"
            echo "- Commit : $GITHUB_SHA"
            echo "- Approuve par : $GITHUB_ACTOR"
            echo ""
            echo "Deploiement depuis l'EC2 de lab : helm upgrade campus campus-chart -n campus -f campus-chart/values-securise.yaml --set backend.image.repository=${IMAGE%:*} --set backend.image.tag=${IMAGE##*:} --set database.credentials.password=..."
          } >> "$GITHUB_STEP_SUMMARY"
EOF
```

<details>
<summary><strong>Point de contrôle — Pourquoi le job <code>deploiement</code> ne fait-il pas lui-même le <code>helm upgrade</code> ?</strong></summary>

Il faudrait stocker dans GitHub un kubeconfig du cluster et ouvrir l'API server (port 6443) aux runners GitHub, donc à Internet. Ici, le pipeline produit une **image validée et tracée** (commit, approbateur), et le déploiement se fait depuis le réseau d'administration. En entreprise, un outil GitOps (Argo CD, Flux) qui tire la nouvelle version depuis le cluster évite d'exposer l'API server et de confier des identifiants à la CI.

</details>

### Étape 26 — Publier, lire les échecs, corriger

**Objectif :** constater que la chaîne bloque réellement, puis la faire passer au vert par des corrections, pas en baissant les seuils.

Connecte-toi à GitHub avec `gh` (le jeton reste dans le trousseau de `gh`, jamais dans un fichier du dépôt). Crée ensuite le dépôt **public** : les règles d'approbation des environnements sont gratuites sur un dépôt public, et ce dépôt ne contient aucun secret.

```bash
gh auth login
git add . && git commit -m "chaine de controle campus : version initiale"
gh repo create campus-devsecops --public --source . --remote origin --push
```

Crée l'environnement `production` avec toi comme approbateur : sur GitHub, **Settings → Environments → New environment → `production` → Required reviewers →** ton compte **→ Save protection rules**.

Suis l'exécution :

```bash
gh run watch
gh run view --log-failed | tail -40
```

Résultat attendu au premier passage : la chaîne **échoue**, très probablement sur :

| Job / contrôle | Constat probable | Correction à apporter |
| :--- | :--- | :--- |
| `code` / Trivy fs | CRITICAL sur le driver `org.postgresql:postgresql` 42.6.0 (CVE-2024-1597) et sur Tomcat embarqué par Spring Boot 3.2.4 | Monte `postgresql` à la version de la colonne **Fixed Version** dans `backend/pom.xml`. Pour Tomcat, surcharge la version gérée par Spring Boot avec une propriété `<tomcat.version>…</tomcat.version>` (version corrigée indiquée par Trivy) ou monte la version de Spring Boot. |
| `configurations` / Trivy config | `DS002` (HIGH) : l'image backend tourne en root | Ajoute un utilisateur non-root dans `backend/Dockerfile` (ci-dessous) |

Correction du Dockerfile (étape d'exécution seulement) :

```dockerfile
FROM eclipse-temurin:21-jre
RUN groupadd --system --gid 10001 campus \
 && useradd --system --uid 10001 --gid campus --no-create-home campus
WORKDIR /app
COPY --from=build /workspace/target/campus-backend-0.0.1-SNAPSHOT.jar /app/app.jar
USER 10001
EXPOSE 8080
ENTRYPOINT ["java", "-jar", "/app/app.jar"]
```

Corrige, puis repousse jusqu'au vert :

```bash
git add -A && git commit -m "correction : <ce que tu as corrigé>" && git push
gh run watch
```

Une vulnérabilité CRITICAL sans correction simple dans le temps de l'atelier peut être acceptée **temporairement**. Trace-la dans `.trivyignore`, avec une date d'expiration au-delà de laquelle elle bloque de nouveau :

```text
# CVE-AAAA-NNNNN : <composant>, non exploitable car <raison>. Responsable : <nom>. Revue avant expiration.
CVE-AAAA-NNNNN exp:2027-01-31
```

Quand les jobs 1 à 3 sont verts, le job `deploiement` attend ton approbation : **Actions → le run → Review deployments → production → Approve and deploy**. Ouvre le résumé du run : il contient l'image, le commit et l'approbateur.

### Étape 27 — Documenter la chaîne de contrôle

**Objectif :** produire le livrable du Module 4 : pour chaque étape, l'outil, le seuil, le responsable, la réaction et la preuve.

Crée le gabarit, puis complète **toutes** les cellules `…` à partir de ce que tu as réellement observé dans cet atelier :

```bash
cat > CHAINE-CONTROLE.md <<'EOF'
# Chaîne de contrôle de sécurité campus-app — de la build à la production

Auteur : … · Date : … · Pipeline : `.github/workflows/chaine-securite.yml` (commit …)

## 1. Points de contrôle

| # | Étape | Outil (version) | Ce qui est contrôlé | Seuil bloquant | Responsable | Action en cas d'échec | Preuve / trace |
| :- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| 1 | Commit / PR | Tests Maven | Non-régression fonctionnelle | 1 test en échec | Développeur backend | Corriger avant fusion | Log du job `code` |
| 2 | Commit / PR | Semgrep 1.181.1 (`p/java`) | … | … | … | … | … |
| 3 | Commit / PR | Trivy fs v0.76.1 | Dépendances Maven, secrets dans le code | … | … | … | … |
| 4 | Configuration | Trivy config | Dockerfile backend | … | … | … | … |
| 5 | Configuration | Garde-fou `grep` | Mot de passe dans `values*.yaml` | … | … | … | … |
| 6 | Configuration | Kubesec v2.14.2 | Rendu du chart (valeurs de production) | Score < 10 sur un Deployment | … | … | … |
| 7 | Configuration | Checkov 3.4.0 | … | … | … | … | … |
| 8 | Infrastructure | tfsec v1.28.14 + `CKV2_CAMPUS_1` | … | … | … | … | … |
| 9 | Image | Trivy image | … | … | … | … | … |
| 10 | Registre | GHCR | Publication seulement après 1 à 9, sur `main` | … | … | … | … |
| 11 | Déploiement | Environnement `production` | Approbation humaine | … | … | … | … |
| 12 | Admission (cluster) | … (Module 3 : PSA, Gatekeeper) | … | … | … | … | … |
| 13 | Exécution | Falco 0.45 (règles stables + `campus-rules.yaml`) | … | Alerte `Critical` | … | … | Loki `{source="syscall"}` |
| 14 | Supervision | Prometheus (`campus-securite`) | … | … | … | … | … |
| 15 | Supervision | Audit logs API server | … | — (détection) | … | … | … |

## 2. Exceptions acceptées

| Règle / CVE | Périmètre | Justification | Responsable | Date d'expiration |
| :--- | :--- | :--- | :--- | :--- |
| CKV_K8S_40 | `campus-frontend` | UID 101 imposé par nginx-unprivileged | … | … |
| … | … | … | … | … |

## 3. Écarts connus et prochaines actions

- … (exemple : l'image n'est pas signée ; le déploiement référence un tag et non un digest ; les audit logs restent sur le nœud)
- …

## 4. Indicateurs suivis

- … (exemple : nombre d'exécutions bloquées par contrôle, délai moyen de correction d'une CRITICAL)
EOF
```

Publie le livrable :

```bash
git add CHAINE-CONTROLE.md && git commit -m "docs : chaine de controle campus" && git push
```

> **💡 Pour remplir la colonne « Responsable »**, distingue celui qui **corrige** (développeur, ops) de celui qui **arbitre** une exception (responsable sécurité). Une exception que le développeur s'accorde seul n'est plus un contrôle.

---

## Pour aller plus loin (hors programme)

- **Envoyer les audit logs dans Loki** : ajoute au DaemonSet Promtail un volume `hostPath` sur `/var/log/kubernetes/audit` (nœud control plane) et une `extraScrapeConfigs`, ou utilise le plugin `k8saudit` de Falco pour appliquer des règles aux événements d'audit.
- **Signer l'image et produire un SBOM** : `cosign sign` (mode keyless OIDC de GitHub Actions) et `syft` dans le job `image`, puis vérification de la signature à l'admission.
- **Épingler toutes les actions par SHA** (comme `trivy-action`) et les tenir à jour avec Dependabot.
- **Router les alertes Prometheus** vers une messagerie (récepteur Alertmanager) et les alertes Falco critiques vers Alertmanager (sortie `alertmanager` de Falcosidekick).
- **Kubesec en service HTTP** (`kubesec http 8080`) : un seul serveur interrogé par tous les pipelines de l'entreprise.

---

## Nettoyage

Sur **`k8s-control`**, restaure le manifest d'origine de l'API server (l'audit s'arrête) :

```bash
sudo cp /root/kube-apiserver.yaml.avant-audit /etc/kubernetes/manifests/kube-apiserver.yaml
sleep 60; until kubectl get --raw /readyz > /dev/null 2>&1; do sleep 5; done; echo "API server prêt"
sudo rm -rf /etc/kubernetes/audit /var/log/kubernetes/audit
```

Sur **`bootstrap`** :

```bash
pkill -f "kubectl port-forward" || true
kubectl delete -f ~/campus-app/securite/lab03/campus-alertes.yaml --ignore-not-found
kubectl delete -f ~/campus-app/securite/lab03/campus-servicemonitor.yaml --ignore-not-found
kubectl delete -f ~/campus-app/securite/lab03/event-exporter.yaml --ignore-not-found
kubectl delete pod campus-debug-priv campus-debug campus-scan campus-image-inconnue -n campus --ignore-not-found
helm uninstall falco -n falco
helm uninstall kube-prometheus-stack -n monitoring
helm uninstall loki -n monitoring
helm uninstall campus -n campus
kubectl get crd -o name | grep monitoring.coreos.com | xargs -r kubectl delete
kubectl delete ns falco monitoring campus --ignore-not-found
```

Conserve `~/campus-app/securite/lab03/` (rendus, rapports, Terraform, valeurs) et le dépôt `campus-devsecops` : ce sont les preuves de ton travail. Le dépôt GitHub peut être supprimé après l'évaluation avec `gh repo delete campus-devsecops`.

---

## Ce qui vient de se passer

Tu as pris campus-app tel qu'il partirait en production et tu l'as fait passer par toute la chaîne. En amont, Kubesec et Checkov ont jugé le rendu du chart et tfsec le Terraform. Tu as constaté leurs angles morts (score positif pour un conteneur root, mot de passe invisible, `Route` ignorée) et tu les as comblés : seuil plus haut, garde-fou, politique maison. En aval, tu as attaqué l'application : sondage d'Actuator, abus de l'API, shell, lecture de `/etc/shadow`, pod privilégié, scan de PostgreSQL. Chaque geste a laissé une trace dans au moins une source centralisée : logs Loki, événements, audit logs, métriques et alertes Prometheus, alertes Falco routées dans Loki. Le chart durci a ensuite rendu ces gestes **inefficaces** sans les rendre **invisibles**. Enfin, tu as automatisé les contrôles amont dans un pipeline qui bloque, et documenté qui réagit à quoi.

---

## Points clés

- On scanne le **rendu** du chart avec les valeurs de l'environnement cible, pas seulement les templates : c'est lui qui arrive dans le cluster.
- Un score Kubesec positif ne prouve pas la sécurité : fixe le seuil au-dessus d'un chart non durci, et complète-le par des règles (Checkov).
- Chaque scanner a des angles morts : mot de passe à faible entropie, ressource inconnue. On les comble par des garde-fous et des politiques maison versionnées.
- Une exception n'est acceptable que **écrite, justifiée, attribuée et datée** (`.checkov.yaml`, annotation, `#tfsec:ignore`, `.trivyignore` avec `exp:`).
- L'audit de l'API server se configure au niveau `Metadata` pour les Secrets : on sait qui a lu quoi, sans écrire la valeur dans les logs.
- Logs (quoi), événements (pourquoi Kubernetes a agi), audit (qui), métriques (combien) et Falco (quel appel système) se complètent : aucun ne suffit seul.
- Falco **détecte** mais ne bloque pas : la prévention vient de la configuration (non-root, pas de jeton, NetworkPolicy) et de l'admission.
- Une chaîne de contrôle vaut par ses **seuils bloquants** et par la **traçabilité** de chaque passage en production, pas par le nombre d'outils.

---

## Questions de réflexion

1. Le frontend relaie encore `/actuator/prometheus` au public après durcissement. Quelle correction proposerais-tu, et dans quel fichier ?
2. Tu as accepté `CKV_K8S_35` (secret en variable d'environnement). Quel risque concret cela laisse-t-il, et comment le supprimer pour PostgreSQL et Spring Boot ?
3. Le seuil Trivy est « CRITICAL corrigeable ». Que se passe-t-il le jour où une CVE CRITICAL **sans correctif** touche une dépendance de campus-backend ? Qui décide, et sur quels critères ?
4. Les audit logs restent sur le disque du control plane. Que pourrait faire un attaquant devenu administrateur du cluster, et comment l'en empêcher ?
5. Les NetworkPolicies de campus ne filtrent que l'entrée. Quel scénario d'exfiltration reste possible, et quelle politique ajouterais-tu ?
6. Quelles alertes de cet atelier réveilleraient quelqu'un la nuit, et lesquelles attendraient le lendemain ? Sur quoi fondes-tu ce tri ?

---

## Checklist de validation

- [ ] `jq … kubesec-avant.json` affiche `4` pour les 3 Deployments, et `jq … kubesec-apres.json` affiche `14`, `12`, `12`.
- [ ] `checkov --config-file .checkov.yaml -f rendu-apres.yaml --framework kubernetes` affiche `Failed checks: 0` et renvoie le code 0 ; le même contrôle sur `rendu-avant.yaml` échoue.
- [ ] `helm template` sans `--set database.credentials.password` est refusé avec le message `est obligatoire`.
- [ ] `tfsec terraform-corrige --minimum-severity HIGH` renvoie `0` et `tfsec terraform --minimum-severity HIGH` renvoie `1` ; `CKV2_CAMPUS_1` échoue sur `terraform/` et passe sur `terraform-corrige/`.
- [ ] Loki renvoie les lignes `PATCH /api/internships` du frontend et l'événement `Failed … campus-image-inconnue` exporté par event-exporter.
- [ ] Sur `k8s-control`, l'audit log contient la lecture de `campus-postgres-secret` (code `200`) et la tentative refusée du ServiceAccount `campus:default` (code `403`), et `grep -c POSTGRES_PASSWORD` renvoie `0`.
- [ ] `curl …/api/v1/alerts` montre `CampusRafaleErreursHTTP`, `CampusRedemarragesConteneur` et `ClusterRefusAPIServer` en `firing`.
- [ ] Falco a émis `Terminal shell in container`, `Read sensitive file untrusted`, `Shell dans un conteneur privilegie` et `Outil de reconnaissance reseau dans un conteneur`, et ces alertes sont retrouvées dans Loki (`{source="syscall"}`).
- [ ] Après `helm upgrade` avec le chart durci : `id` renvoie `uid=10001`, `/etc/shadow` est refusé et `nmap` voit `5432/tcp filtered`.
- [ ] Le dépôt `campus-devsecops` a au moins un run rouge (contrôle bloquant) puis un run vert approuvé sur `production`, et `CHAINE-CONTROLE.md` est complété sans cellule `…`.
