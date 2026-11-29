# Atelier 09 — Analyser les manifests, le chart Helm et le Terraform

> **Module Dawan : 4 — Intégrer la sécurité Kubernetes dans les pipelines et la supervision** · **Objectifs visés : 3 (intégrer des contrôles de sécurité dans les pipelines CI/CD) et 2 (appliquer les bonnes pratiques de sécurisation des clusters)** · **Jour 2** · **Durée : ≈ 75 min**

## Objectifs pédagogiques

- Tu sauras **rendre** un chart Helm avec les valeurs d'un environnement et **scanner ce rendu** avec Kubesec et Checkov.
- Tu sauras **interpréter** un score Kubesec et un rapport Checkov, et **fixer un seuil bloquant** qui refuse un chart non durci.
- Tu sauras **faire entrer dans le chart** un durcissement appliqué à la main, et **combler** les écarts que les scanners relèvent encore.
- Tu sauras **analyser** un Terraform avec tfsec et Checkov, et **écrire une politique maison** qui comble un angle mort.
- Tu sauras **tracer** une exception (fichier `.checkov.yaml`, annotation, `#tfsec:ignore`) pour qu'elle soit relue au lieu d'être oubliée.

**La règle : aucune configuration (manifest, chart, Terraform) n'atteint le cluster sans analyse statique, et chaque exception est écrite et justifiée.**

---

## Contexte métier

Le chart Helm de campus-app part en production avec un backend qui tourne en root, un mot de passe PostgreSQL écrit dans `values.yaml` et aucune NetworkPolicy. Personne ne s'en aperçoit, car aucun outil n'analyse le chart avant le déploiement. À l'atelier 08, tu as pourtant durci campus : ServiceAccounts dédiés, `securityContext` conformes au profil `restricted`, NetworkPolicies *zero trust*, Gatekeeper. Mais une partie de ce durcissement a été appliquée **à la main** (`kubectl apply`) et le reste vit dans une surcouche de valeurs que rien n'oblige à utiliser. La prochaine livraison peut repartir du `values.yaml` d'origine : c'est exactement ce qui arrive au début de cet atelier. Il reste donc à **prouver**, par des scanners, ce qui part en production, à faire entrer tout le durcissement dans le chart, et à appliquer la même analyse à l'infrastructure Terraform qui héberge le cluster.

### Le fil rouge — Campus Summer Portal

Campus Summer Portal (Portail Horizon Stages) publie des offres de stage et reçoit des candidatures. Le navigateur appelle le **frontend NGINX**, qui sert le site et relaie `/api/*` et `/actuator/*` vers le **backend Spring Boot**. Le backend lit et écrit dans **PostgreSQL**, et expose `/actuator/health` et `/actuator/prometheus` (métriques `campus_*`).

| Composant | Image utilisée par le chart | Port | Ce que le Module 4 va attaquer puis durcir |
| :--- | :--- | :--- | :--- |
| `campus-frontend` | `regaieg/campus:frontend-1.0.0` (base `nginxinc/nginx-unprivileged:1.27-alpine`) | 8080 | Relaie `/actuator/*` au public. Bon point : l'image tourne déjà en non-root (UID 101). |
| `campus-backend` | `regaieg/campus:backend-1.0.0` (base `eclipse-temurin:21-jre`, **root**) | 8080 | `/api/*` sans authentification, Actuator `show-details: always`, jeton de ServiceAccount monté |
| `campus-postgres` | `postgres:16-alpine` | 5432 | Mot de passe en clair dans `values.yaml`, joignable par n'importe quel pod, données sur `emptyDir` |

Les trois ateliers du Module 4 travaillent sur la même application, de la faille à sa correction vérifiée :

| Atelier | Ce que tu montres sur campus-app |
| :--- | :--- |
| 08 (celui-ci) | Le chart passe en production sans `securityContext`, sans NetworkPolicy, avec un secret en clair ; l'infrastructure Terraform est ouverte à Internet. Tu le détectes et tu le corriges. |
| 09 | Un attaquant agit dans le cluster. Tu le vois dans les logs, les événements, les audit logs et les métriques. |
| 10 | Tu le vois avec Falco, tu déploies le chart corrigé ici, puis tu automatises ces contrôles dans un pipeline et tu documentes la chaîne. |

---

## Étape 0 — Préparer l'environnement (≈ 10 min)

**Objectif :** partir d'un cluster sain, de ta copie de campus-app avec la surcouche durcie de l'atelier 08, des scanners installés, et de la version **d'origine** de campus-app déployée (celle que les ateliers 10 et 11 vont attaquer).

Tout se fait sur l'**EC2 de lab** (`bootstrap`), où `kubectl` pilote le cluster kubeadm (1 control plane + 2 workers, CNI Calico) créé dans [`labs/00-Installation-Cluster/`](../../00-Installation-Cluster/README.md).

| Outil | Version | Rôle dans l'atelier |
| :--- | :--- | :--- |
| `kubectl` | 1.30 (comme le cluster) | Pilotage du cluster |
| Helm | v3 (déjà installé) | Rendu du chart |
| Kubesec | v2.14.2 | Score de sécurité des workloads |
| Checkov | 3.4.0 | Règles de sécurité Kubernetes, Helm et Terraform |
| tfsec | v1.28.14 | Règles de sécurité Terraform |

Cet atelier est **indépendant** : son dossier `scripts/starter/` recrée le point de départ, que tu aies fait l'atelier 08 ou non.

| Fichier | Contenu |
| :--- | :--- |
| `01-installer-prerequis.sh` | Vérifie `kubectl`, Helm, `curl` et `git`, puis installe Kubesec v2.14.2 et tfsec v1.28.14 (empreintes SHA-256 vérifiées) et Checkov 3.4.0 (environnement Python `~/.venv-securite`). Un outil déjà présent dans la bonne version est sauté. |
| `02-preparer-environnement.sh` | Sauvegarde ton `~/campus-app` existant dans `~/campus-app.sauvegarde-<date>`, recrée ta copie avec l'état de fin de l'atelier 08 (fichiers ci-dessous) et le dossier `securite/module4/`, retire les contraintes Gatekeeper et toute pile de supervision d'un passage précédent, puis déploie campus-app **d'origine** dans `campus`. |
| `fichiers/campus-chart/templates/backend.yaml`, `frontend.yaml`, `postgres.yaml` | Templates **paramétrables** : sans valeurs supplémentaires, ils rendent le déploiement d'origine ; avec la surcouche, ils posent ServiceAccount et `securityContext`. Ils ajoutent les `emptyDir` en écriture (`/tmp`, socket PostgreSQL) et placent `PGDATA` dans un sous-dossier. |
| `fichiers/campus-chart/values-securise.yaml` | La surcouche de durcissement (ServiceAccounts, `securityContext` `restricted`), sans aucun secret |
| `fichiers/securite/serviceaccounts.yaml` | Les 3 ServiceAccounts sans jeton, créés avec `kubectl` à l'atelier 08 |
| `fichiers/securite/netpol-campus.yaml` | Les 6 NetworkPolicies de l'atelier 08 (refus par défaut, DNS, 3 flux), appliquées avec `kubectl` |

Place-toi dans le dossier de l'atelier, puis lance les deux scripts :

```bash
cd ~/formation/"labs/03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision/Atelier-09-Analyse-Statique-Helm-Terraform"
bash scripts/starter/01-installer-prerequis.sh
bash scripts/starter/02-preparer-environnement.sh
```

Résultat attendu : au premier passage `kubesec_linux_amd64.tar.gz: OK` et `tfsec-linux-amd64: OK`, puis les versions des trois scanners ; le second script se termine par `==> Environnement prêt pour l'atelier 09`. Le backend met environ une minute à devenir prêt.

**Pendant que le second script attend le backend**, ouvre `scripts/starter/fichiers/campus-chart/values-securise.yaml` et `scripts/starter/fichiers/securite/netpol-campus.yaml` et repère ce qui est dans le chart (la surcouche) et ce qui n'y est pas (les NetworkPolicies, les ServiceAccounts). Tu en auras besoin à l'Exercice 2.

<details>
<summary><strong>💡 Indice : ton clone du dépôt de formation n'est pas dans <code>~/formation</code></strong></summary>

Les commandes de l'atelier utilisent `~/formation` (chart d'origine `~/formation/campus-app/campus-chart`). Crée un lien une fois pour toutes : `ln -s <chemin de ton clone> ~/formation`. Les scripts, eux, se repèrent seuls à partir de leur propre emplacement.

</details>

<details>
<summary><strong>💡 Indice : <code>sha256sum</code> affiche <code>FAILED</code> ou « no properly formatted checksum lines »</strong></summary>

Le téléchargement est incomplet (proxy, coupure) ou le nom de fichier ne correspond pas à la ligne cherchée par `grep`. Relance `01-installer-prerequis.sh` : il retélécharge dans un dossier temporaire neuf. N'installe **jamais** un binaire dont l'empreinte ne correspond pas : c'est précisément le contrôle qui protège ta chaîne.

</details>

> **⚠️ Contrôles d'admission de l'atelier 08.** Si Gatekeeper ou des labels Pod Security Admission restaient actifs sur `campus`, le pod privilégié et le scan de l'atelier 11 (et même le pod de test de l'atelier 10) seraient refusés. Ce refus est normal (c'est la prévention du Module 3), mais il empêche d'observer la détection : le script supprime donc les contraintes Gatekeeper (Gatekeeper reste installé) et recrée `campus` sans label PSA. Si tu as fait l'atelier 08, tes contraintes restent dans ta sauvegarde (`~/campus-app.sauvegarde-<date>/securite/gatekeeper-constraints.yaml`).

Vérifie le point de départ :

```bash
grep -c 'runAsNonRoot: true' ~/campus-app/campus-chart/values-securise.yaml
grep -c 'serviceAccountName' ~/campus-app/campus-chart/templates/backend.yaml
grep -c '____' ~/campus-app/securite/netpol-campus.yaml
kubectl get pods -n campus
kubectl get networkpolicy -n campus
cd ~/campus-app/securite/module4
```

Résultat attendu : `3` (un `runAsNonRoot` par composant), `2` (le template est paramétrable), `0` (aucun trou laissé dans les NetworkPolicies), 5 pods `Running` (`campus-backend` ×2, `campus-frontend` ×2, `campus-postgres`) et `No resources found` : c'est la version livrée par l'équipe, sans surcouche ni analyse.

<details>
<summary><strong>Repartir de zéro</strong></summary>

Supprime tout ce que les ateliers 09 à 11 ont pu créer dans le cluster, puis relance le second script (il sauvegarde ta copie avant de la recréer) :

```bash
helm uninstall falco -n falco 2>/dev/null
helm uninstall kube-prometheus-stack -n monitoring 2>/dev/null
helm uninstall loki -n monitoring 2>/dev/null
helm uninstall campus -n campus 2>/dev/null
kubectl delete ns campus monitoring falco --ignore-not-found
bash scripts/starter/02-preparer-environnement.sh
```

Tes anciens fichiers restent récupérables dans le dossier `~/campus-app.sauvegarde-<date>`.

</details>

---

## Exercice 1 — Analyser le chart tel qu'il part en production (≈ 15 min)

> **Ce que tu vas comprendre :** le chart contient des templates, pas des manifests. Les scanners analysent soit le chart lui-même (Checkov `--framework helm`), soit le **rendu** produit par `helm template` avec les valeurs d'un environnement donné. C'est ce rendu qui arrivera dans le cluster : c'est lui qu'il faut juger, et un score positif ne prouve rien.

### Étape 1 — Rendre le chart et mesurer son score Kubesec

**Objectif :** obtenir les manifests exacts qui partent en production et constater les limites d'un score.

Rends le chart d'origine, celui qui vient d'être déployé :

```bash
cd ~/campus-app/securite/module4
helm template campus ~/formation/campus-app/campus-chart -n campus --set ingress.enabled=false > rendu-avant.yaml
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

> **❓ À toi de répondre**
> 1. Un score de 4 « passe » le seuil classique (score ≥ 1). Le backend est-il sûr ? Qu'est-ce que Kubesec pénalise réellement ?
> 2. Le Secret rendu contient le mot de passe en clair. Cite trois endroits où il se retrouve copié sans que personne ne le décide.

<details>
<summary><strong>💡 Indice : ce que mesure un score Kubesec</strong></summary>

Kubesec ne pénalise que les réglages **activement dangereux** (`privileged`, `hostPID`…) et accorde des points pour les bonnes pratiques présentes. Un chart « simplement négligé » (root, toutes les capabilities, système de fichiers modifiable, jeton monté) obtient donc un score positif. Le seuil bloquant doit être fixé **au-dessus** du score d'un chart non durci (tu le fixeras à l'Exercice 2), et Kubesec doit être complété par un outil à règles.

</details>

### Étape 2 — Auditer le chart avec Checkov

**Objectif :** obtenir la liste des écarts règle par règle, sur le chart, sur son rendu et sur le dépôt GitOps.

Analyse d'abord le chart tel quel. Checkov appelle `helm template` avec les valeurs par défaut du chart :

```bash
checkov -d ~/formation/campus-app/campus-chart --framework helm --compact --quiet | grep -E 'Passed checks|Check:' | sort | uniq -c | sort -rn | head -20
```

Analyse ensuite le rendu de l'Étape 1, ce qui sera réellement déployé :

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
checkov -d ~/formation/campus-app/campus-chart --framework secrets --compact
```

Résultat attendu : **aucun résultat**. `campus_secure_password` est un mot de passe à faible entropie, sans motif connu (ce n'est pas une clé AWS ni un jeton GitHub) : le détecteur ne le voit pas. Retiens qu'un scanner a des angles morts. Tu ajouteras un garde-fou dédié dans le pipeline (atelier 11).

Le dépôt `campus-gitops/` est lui aussi déployé par un outil GitOps (Argo CD) : il passe par la même analyse. Rends-le avec Kustomize puis scanne-le :

```bash
kubectl kustomize ~/campus-app/campus-gitops > rendu-gitops.yaml
grep -E '^kind:' rendu-gitops.yaml
checkov -f rendu-gitops.yaml --framework kubernetes --compact --quiet | grep -E 'Passed checks|FAILED for'
```

Résultat attendu : `Failed checks: 16` environ sur le Deployment `podinfo` (aucune limite de ressources en plus). La `Route` OpenShift n'est **pas analysée** : Checkov ignore les types qu'il ne connaît pas, sans le dire.

> **❓ À toi de répondre**
> 1. Pourquoi scanner le rendu plutôt que les templates ? Que juge exactement `--framework helm` ?
> 2. Quel objet du dépôt GitOps a échappé à l'analyse, et quel risque cela fait-il courir à une chaîne qui affiche « 0 échec » ?

<details>
<summary><strong>💡 Indice : templates ou rendu ?</strong></summary>

Un template contient des `{{ … }}` : sa sécurité dépend des valeurs. Le même chart peut être sûr avec `values-securise.yaml` et dangereux avec les valeurs par défaut. En CI, on rend le chart **avec les valeurs de l'environnement cible**, puis on scanne ce rendu. `--framework helm` est utile en revue rapide, mais il ne juge que les valeurs par défaut.

</details>

---

## Exercice 2 — Rescanner la surcouche de l'atelier 08 et combler les écarts (≈ 25 min)

> **Ce que tu vas comprendre :** un durcissement appliqué à la main (`kubectl apply`) n'existe pas pour le scanner, ni pour le prochain déploiement. Tu ne refais pas le travail de l'atelier 08 : tu le **mesures**, tu le fais entrer dans le chart, et tu ne corriges que ce que les outils relèvent encore.

### Étape 1 — Rescanner la surcouche durcie de l'atelier 08

**Objectif :** mesurer, avec les mêmes outils, ce que vaut le chart rendu avec la surcouche de l'atelier 08.

Rends ta copie du chart avec la surcouche et un mot de passe **factice** (le rendu sert à l'analyse, pas au déploiement), puis passe les deux scanners :

```bash
cd ~/campus-app/securite/module4
helm template campus ~/campus-app/campus-chart -n campus \
  -f ~/campus-app/campus-chart/values-securise.yaml \
  --set database.credentials.password=FACTICE-analyse > rendu-atelier07.yaml
grep -E '^kind:' rendu-atelier07.yaml | sort | uniq -c

kubesec scan rendu-atelier07.yaml > kubesec-atelier07.json || true
jq -r '.[] | select(.object|startswith("Deployment/")) | "\(.score)\t\(.object)"' kubesec-atelier07.json

checkov -f rendu-atelier07.yaml --framework kubernetes --compact --quiet | grep -E 'Passed checks|Check:' | sort | uniq -c | sort -rn
grep -n 'password' ~/campus-app/campus-chart/values.yaml
```

Résultats attendus :
- les mêmes 8 objets qu'avant : **toujours aucun** `NetworkPolicy` ni `ServiceAccount` dans le rendu ;
- Kubesec : `14` pour le backend, `12` pour le frontend et PostgreSQL, contre 4 avant ;
- Checkov : beaucoup moins d'échecs, mais pas zéro. Les règles qui restent (à vérifier dans ton rapport) :

| Écart restant | Règles Checkov | D'où il vient |
| :--- | :--- | :--- |
| Aucune NetworkPolicy dans le rendu | `CKV2_K8S_6` | À l'atelier 08, les NetworkPolicies ont été appliquées avec `kubectl`, **hors du chart** |
| Sonde de vivacité du frontend, sondes de PostgreSQL | `CKV_K8S_8`, `CKV_K8S_9` | Le chart d'origine ne les a jamais eues |
| `imagePullPolicy: IfNotPresent` | `CKV_K8S_15` | La surcouche ne la change pas |
| UID inférieur à 10000 (frontend 101, PostgreSQL 70) | `CKV_K8S_40` | UID imposés par les images : exception à **justifier** |
| Namespace absent, image sans digest, secret en variable d'environnement | `CKV_K8S_21`, `CKV_K8S_43`, `CKV_K8S_35` | Exceptions de périmètre (Étape 3) |

- `grep` : `password: campus_secure_password` est **toujours** dans `values.yaml`. Le `--set` de l'atelier 08 le remplace au déploiement, mais il reste dans Git, et un `helm upgrade` sans `--set` le remettrait en production.

> **❓ À toi de répondre**
> 1. Kubesec donne déjà 14, 12 et 12. Pourquoi Checkov trouve-t-il encore des écarts ? Qu'est-ce que Kubesec ne regarde pas ?
> 2. Les NetworkPolicies de l'atelier 08 sont actives dans le cluster depuis des heures. Pourquoi sont-elles invisibles pour le scanner, et que deviendraient-elles si le namespace était recréé par un autre outil (Argo CD, un collègue) ?
> 3. Parmi les écarts restants, lequel est un vrai risque, et lequel est une exception légitime ?

<details>
<summary><strong>💡 Indice : ServiceAccounts et NetworkPolicies « hors chart »</strong></summary>

Le scanner ne juge que le fichier qu'on lui donne : le rendu du chart. Les objets créés à la main n'y figurent pas. C'est aussi un risque d'exploitation : sur un namespace neuf, la surcouche demande `serviceAccountName: campus-backend`, mais personne ne crée ce ServiceAccount, et le ReplicaSet échoue en silence (`serviceaccount "campus-backend" not found`). Ce que le déploiement exige doit être dans le chart.

</details>

### Étape 2 — Corriger les écarts restants

**Objectif :** traiter chaque écart restant dans ta copie du chart, en expliquant le risque évité, sans refaire le durcissement de l'atelier 08.

Tu modifies `~/campus-app/campus-chart` (ta copie, jamais le dépôt de formation). Le release `campus` déjà déployé reste la version d'origine : l'atelier 11 en a besoin pour l'attaque, puis l'y remplacera par la version durcie.

**1. Plus de mot de passe dans `values.yaml`.** Le template refusera le rendu si le mot de passe n'est pas fourni à l'installation :

```bash
cd ~/campus-app/campus-chart
sed -i 's/password: campus_secure_password/password: ""/' values.yaml
sed -i 's/POSTGRES_PASSWORD: {{ .Values.database.credentials.password | quote }}/POSTGRES_PASSWORD: {{ required "database.credentials.password est obligatoire : passe-le avec --set" .Values.database.credentials.password | quote }}/' templates/postgres.yaml
grep -n 'password' values.yaml templates/postgres.yaml
```

Résultat attendu : `password: ""` dans `values.yaml` et la fonction `required` dans `templates/postgres.yaml`.

**2. Les ServiceAccounts et les NetworkPolicies entrent dans le chart.** Tu réutilises tes fichiers de l'atelier 08 tels quels : seule la ligne `namespace: campus` disparaît, car c'est `helm install -n` qui fixe le namespace.

```bash
sed -e '/^  namespace: campus$/d' -e '/hors du chart/d' ~/campus-app/securite/serviceaccounts.yaml > templates/serviceaccounts.yaml
sed -e '/^  namespace: campus$/d' -e '/hors du chart/d' ~/campus-app/securite/netpol-campus.yaml > templates/networkpolicy.yaml
grep -c '^kind:' templates/serviceaccounts.yaml templates/networkpolicy.yaml
```

Résultat attendu : `3` ServiceAccounts et `6` NetworkPolicies.

**3. Prometheus doit pouvoir collecter le backend.** À l'atelier 08, le backend n'accepte que le frontend. À l'atelier 10, Prometheus viendra du namespace `monitoring` lire `/actuator/prometheus` : sans règle, la NetworkPolicy le bloquerait et la supervision serait aveugle sur la version durcie. Ajoute une ouverture explicite :

```bash
cat >> templates/networkpolicy.yaml <<'EOF'
---
# 7. Backend, entrée : Prometheus (namespace monitoring) collecte /actuator/prometheus
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: backend-depuis-monitoring
spec:
  podSelector:
    matchLabels:
      app.kubernetes.io/name: campus-backend
  policyTypes: ["Ingress"]
  ingress:
    - from:
        - namespaceSelector:
            matchLabels:
              kubernetes.io/metadata.name: monitoring
      ports:
        - protocol: TCP
          port: 8080
EOF
```

> **❓ À toi de répondre**
> Cette règle ouvre le backend à **tous** les pods du namespace `monitoring`. Comment la restreindre aux seuls pods Prometheus (label `app.kubernetes.io/name: prometheus`) ? Rappelle-toi la règle du ET / OU vue à l'atelier 08.

**4. Les sondes manquantes.** Sans sonde de vivacité, un frontend bloqué reste « en service » ; sans sonde de disponibilité, le backend reçoit des connexions vers une base pas encore prête. Écris les blocs, puis insère-les juste après le `securityContext` du conteneur (la seule ligne `{{- end }}` indentée de 10 espaces dans chaque template) :

```bash
cat > /tmp/campus-sonde-frontend.yaml <<'EOF'
          livenessProbe:
            httpGet:
              path: /
              port: http
            initialDelaySeconds: 10
            periodSeconds: 20
EOF
cat > /tmp/campus-sondes-postgres.yaml <<'EOF'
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
EOF
sed -i '/^          {{- end }}$/r /tmp/campus-sonde-frontend.yaml' templates/frontend.yaml
sed -i '/^          {{- end }}$/r /tmp/campus-sondes-postgres.yaml' templates/postgres.yaml
grep -c 'Probe:' templates/frontend.yaml templates/postgres.yaml
```

Résultat attendu : `2` pour chaque fichier.

**5. Les exceptions UID, tracées dans le manifest.** `nginx-unprivileged` tourne en UID 101, et l'utilisateur `postgres` de l'image **alpine** a l'UID **70** (`initdb` exige que l'UID existe dans `/etc/passwd`). Ces UID sont inférieurs à 10000 (règle `CKV_K8S_40`), mais non-root : ce sont des **exceptions justifiées**, tracées par une annotation que Checkov lit, sur le Deployment concerné :

```bash
cat > /tmp/campus-exception-frontend.yaml <<'EOF'
  annotations:
    checkov.io/skip1: CKV_K8S_40=UID 101 impose par l'image nginx-unprivileged (non-root)
EOF
cat > /tmp/campus-exception-postgres.yaml <<'EOF'
  annotations:
    checkov.io/skip1: CKV_K8S_40=UID 70 (utilisateur postgres de l'image alpine, non-root)
EOF
sed -i '/^    tier: frontend$/r /tmp/campus-exception-frontend.yaml' templates/frontend.yaml
sed -i '/^    tier: database$/r /tmp/campus-exception-postgres.yaml' templates/postgres.yaml
grep -n -A1 'annotations:' templates/frontend.yaml templates/postgres.yaml
```

**6. `pullPolicy: Always` dans la surcouche.** Elle force la vérification de l'image auprès du registre à chaque démarrage : un nœud ne réutilise pas une image locale qui aurait été altérée. La commande ajoute le bloc `image:` sous le `serviceAccountName` de chaque composant :

```bash
sed -i 's/^  serviceAccountName: .*$/&\n  image:\n    pullPolicy: Always/' values-securise.yaml
grep -c 'pullPolicy: Always' values-securise.yaml
```

Résultat attendu : `3`.

**7. Ce que les scanners ne voient pas : Actuator.** Aucune règle Checkov ne lit la configuration Spring Boot. Pourtant `/actuator/health` détaille la base, et `info` et `metrics` sont publics : c'est la reconnaissance que l'atelier 10 te fera observer. Le backend n'expose plus que `health` et `prometheus`, sans détails internes :

```bash
sed -i 's/^  MANAGEMENT_ENDPOINTS_WEB_EXPOSURE_INCLUDE: .*$/  # Actuator : seulement health et prometheus, sans détails internes\n  MANAGEMENT_ENDPOINTS_WEB_EXPOSURE_INCLUDE: "health,prometheus"\n  MANAGEMENT_ENDPOINT_HEALTH_SHOWDETAILS: "never"/' templates/backend.yaml
grep -n 'MANAGEMENT' templates/backend.yaml
```

<details>
<summary><strong>💡 Indice : un <code>sed</code> n'a rien changé, ou a inséré un bloc deux fois</strong></summary>

Les commandes visent des lignes exactes des templates de l'atelier 08 (indentation comprise). Si tu as retouché tes templates, compare-les à ceux du starter (`~/formation/"labs/03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision/Atelier-09-Analyse-Statique-Helm-Terraform/scripts/starter/fichiers/campus-chart/templates/"`) avec `diff`. Si un bloc a été inséré deux fois (commande relancée), recopie le template du starter et rejoue les points 1 à 7. L'Étape 3 te dira de toute façon si le rendu est valide.

</details>

### Étape 3 — Valider le chart corrigé et rescanner

**Objectif :** prouver que la correction est valide pour l'API server et propre pour les deux scanners.

Vérifie que le chart refuse de se rendre sans mot de passe :

```bash
cd ~/campus-app/securite/module4
helm template campus ~/campus-app/campus-chart -n campus -f ~/campus-app/campus-chart/values-securise.yaml > /dev/null
```

Résultat attendu : `Error: execution error at (campus-chart/templates/postgres.yaml…): database.credentials.password est obligatoire : passe-le avec --set`.

Rends le chart avec un mot de passe **factice**, puis fais-le valider par l'API server sans rien créer :

```bash
helm lint ~/campus-app/campus-chart --set database.credentials.password=FACTICE-analyse
helm template campus ~/campus-app/campus-chart -n campus \
  -f ~/campus-app/campus-chart/values-securise.yaml \
  --set database.credentials.password=FACTICE-analyse > rendu-apres.yaml
grep -E '^kind:' rendu-apres.yaml | sort | uniq -c
kubectl apply --dry-run=server -n campus -f rendu-apres.yaml
```

Résultat attendu : `1 chart(s) linted, 0 chart(s) failed`, puis 3 `ServiceAccount` et 7 `NetworkPolicy` en plus des 8 objets d'origine, et une ligne `… (server dry run)` par objet, sans erreur.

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
Passed checks: …, Failed checks: 0, Skipped checks: 2
Code de sortie : 0
Passed checks: 219, Failed checks: 39, Skipped checks: 0
```

Les 2 `Skipped` sont les annotations `CKV_K8S_40` du frontend et de PostgreSQL. Le même fichier d'exceptions laisse 39 échecs au chart d'origine : le contrôle reste bloquant pour lui.

> **❓ À toi de répondre**
> 1. Quelle différence entre `.checkov.yaml` et l'annotation `checkov.io/skip1` ? Dans quel cas utilises-tu l'un ou l'autre ?
> 2. Tu as accepté `CKV_K8S_35`. Qui devrait valider cette exception, et quand la revoir ?

<details>
<summary><strong>💡 Indice : portée d'une exception</strong></summary>

`.checkov.yaml` désactive une règle **pour tout le périmètre** scanné : réserve-le aux règles hors sujet pour ton contexte (ici, le namespace posé par Helm). L'annotation désactive une règle **pour une seule ressource**, avec la justification écrite à côté du code concerné : c'est la bonne place pour une exception locale (UID imposé par une image). Dans les deux cas, l'exception est versionnée, donc relue en revue de code.

</details>

<details>
<summary><strong>💡 Indice : il reste des <code>FAILED</code> sur <code>rendu-apres.yaml</code></strong></summary>

Lis l'identifiant de la règle et la ressource : `CKV2_K8S_6` signifie qu'une NetworkPolicy manque dans le rendu (point 2), `CKV_K8S_8` ou `CKV_K8S_9` qu'une sonde manque (point 4), `CKV_K8S_15` que la surcouche n'a pas été prise en compte (as-tu passé `-f values-securise.yaml` ?), `CKV_K8S_40` qu'une annotation manque (point 5). Corrige le template, rends à nouveau, rescanne : on ne baisse jamais le seuil pour faire passer.

</details>

---

## Exercice 3 — Analyser l'infrastructure as code Terraform (≈ 25 min)

> **Ce que tu vas comprendre :** le cluster tourne sur des instances AWS décrites en Terraform. Un groupe de sécurité ouvert ou un disque non chiffré annule le durcissement de Kubernetes : l'attaquant passe par en dessous. tfsec et Checkov analysent le code **avant** `terraform apply` : rien n'est créé dans AWS pendant cet exercice.

### Étape 1 — Écrire le Terraform volontairement vulnérable

**Objectif :** disposer d'une infrastructure campus réaliste, avec les erreurs les plus fréquentes.

```bash
mkdir -p ~/campus-app/securite/module4/terraform && cd ~/campus-app/securite/module4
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

> **❓ À toi de répondre**
> Avant de lancer le moindre scanner, repère dans ce fichier les 5 ressources et, pour chacune, l'erreur qui t'inquiète le plus. Tu compareras avec les rapports à l'étape suivante.

### Étape 2 — Scanner avec tfsec et Checkov, puis ajouter une politique maison

**Objectif :** détecter les erreurs avant tout provisionnement et combler un angle mort des scanners.

```bash
tfsec terraform --no-color | grep -E 'Result #|critical|high|medium|low|problem'
```

Résultat attendu (tfsec v1.28.14) : `3 passed, 24 potential problem(s) detected`, dont 3 **CRITICAL** (ingress public, egress public, instance exposée) et 11 **HIGH** (IMDSv1, disques non chiffrés, bucket sans chiffrement ni blocage public, base publique non chiffrée…).

```bash
checkov -d terraform --framework terraform --compact --quiet | grep -E 'Passed checks|Check:'
```

Résultat attendu : `Failed checks: 31` environ.

> **❓ À toi de répondre**
> Quel lien entre `http_tokens = "optional"` et un pod compromis dans `campus-backend` ?

<details>
<summary><strong>💡 Indice : IMDSv1 vu depuis un pod</strong></summary>

Le service de métadonnées d'une instance EC2 répond sur `http://169.254.169.254/`. Demande-toi qui peut joindre cette adresse depuis un nœud du cluster (le nœud seulement, ou aussi ses pods ?), ce qu'on y trouve sous `iam/security-credentials/`, et ce que change l'obligation d'obtenir d'abord un jeton de session (IMDSv2) avec `http_put_response_hop_limit = 1`.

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

### Étape 3 — Corriger et rescanner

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

> **❓ À toi de répondre**
> 1. Pourquoi le seuil bloquant est-il « HIGH et CRITICAL » et pas « toute alerte » ? Que deviendrait une chaîne qui bloque sur chaque LOW ?
> 2. Les deux `#tfsec:ignore` sont-ils acceptables ? Qui devrait les relire ?

> **💡 tfsec est en fin de vie** : ses règles sont reprises dans `trivy config`, qui scanne aussi les Dockerfiles et les manifests. Tu utiliseras Trivy dans le pipeline de l'atelier 11.

---

## Et pour l'atelier suivant ?

Tu sais désormais ce qui part en production et tu as un chart qui passe les deux scanners. Mais l'analyse statique ne dit rien de ce qui se passe **une fois le pod lancé**. Demain, à l'atelier 10, un attaquant va sonder et abuser de la version d'origine de campus-app, encore déployée : tu centraliseras les logs, les événements, les audit logs de l'API server et les métriques pour le voir. Le chart corrigé ici (`~/campus-app/campus-chart`), les rapports et le Terraform de `~/campus-app/securite/module4/` serviront à l'atelier 11 : remédiation de l'attaque et pipeline de contrôle.

L'atelier 10 repart de son propre starter (version d'origine déployée, chart corrigé recopié dans `~/campus-app`) : tu n'as rien à préparer. Tu peux garder ton travail : son script sauvegarde ta copie dans `~/campus-app.sauvegarde-<date>` avant de la recréer.

## Nettoyage

Si tu enchaînes avec l'atelier 10, laisse le release `campus` (version d'origine) et le namespace : son script les réutilise tels quels. Supprime seulement les fichiers temporaires :

```bash
rm -f /tmp/campus-sonde-frontend.yaml /tmp/campus-sondes-postgres.yaml /tmp/campus-exception-*.yaml
```

<details>
<summary><strong>Nettoyage complet (si tu t'arrêtes ici)</strong></summary>

```bash
helm uninstall campus -n campus
kubectl delete ns campus --ignore-not-found
rm -f /tmp/campus-sonde-frontend.yaml /tmp/campus-sondes-postgres.yaml /tmp/campus-exception-*.yaml
```

Conserve `~/campus-app/campus-chart` et `~/campus-app/securite/module4/` (rendus, rapports, Terraform, exceptions) : ce sont les preuves de ton travail. Les scanners installés dans `/usr/local/bin` et `~/.venv-securite` peuvent rester.

</details>

## Points clés

- On scanne le **rendu** du chart avec les valeurs de l'environnement cible, pas seulement les templates : c'est lui qui arrive dans le cluster.
- Un score Kubesec positif ne prouve pas la sécurité : fixe le seuil au-dessus d'un chart non durci, et complète-le par des règles (Checkov).
- Un durcissement appliqué à la main (`kubectl apply`) est invisible pour le scanner et perdu au prochain déploiement : tout ce que la production exige doit être dans le chart.
- Chaque scanner a des angles morts : mot de passe à faible entropie, ressource inconnue, configuration applicative (Actuator). On les comble par des garde-fous et des politiques maison versionnées.
- Une exception n'est acceptable que **écrite, justifiée, attribuée et datée** (`.checkov.yaml`, annotation, `#tfsec:ignore`).

## Critères de validation

- [ ] `jq … kubesec-avant.json` affiche `4` pour les 3 Deployments, et `jq … kubesec-apres.json` affiche `14`, `12`, `12`.
- [ ] Tu sais citer au moins trois écarts relevés par Checkov sur `rendu-atelier07.yaml` et la raison de chacun.
- [ ] `rendu-apres.yaml` contient 3 `ServiceAccount` et 7 `NetworkPolicy`, et passe `kubectl apply --dry-run=server`.
- [ ] `checkov --config-file .checkov.yaml -f rendu-apres.yaml --framework kubernetes` affiche `Failed checks: 0` et renvoie le code 0 ; le même contrôle sur `rendu-avant.yaml` échoue.
- [ ] `helm template` sans `--set database.credentials.password` est refusé avec le message `est obligatoire`.
- [ ] `tfsec terraform-corrige --minimum-severity HIGH` renvoie `0` et `tfsec terraform --minimum-severity HIGH` renvoie `1` ; `CKV2_CAMPUS_1` échoue sur `terraform/` et passe sur `terraform-corrige/`.
