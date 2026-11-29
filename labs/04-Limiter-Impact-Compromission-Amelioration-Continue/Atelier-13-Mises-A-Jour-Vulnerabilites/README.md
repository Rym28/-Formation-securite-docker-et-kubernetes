# Atelier 13 — Mettre à jour et gérer les vulnérabilités

> **Module Dawan : 5 — Limiter l'impact d'une compromission et améliorer en continu** · **Objectifs visés : 2 et 4** · **Jour 3** · **Durée : ≈ 50 min, dont 8 min facultatives**

## Objectifs pédagogiques

- Tu sauras **inventorier** les images réellement exécutées dans un namespace, au digest près.
- Tu sauras **scanner** ces images et **prioriser** leurs CVE selon la sévérité, l'exploitabilité, l'exposition et l'existence d'un correctif.
- Tu sauras **mettre à jour** un composant sans coupure (rolling update) et **revenir en arrière** après une mise à jour ratée.
- Tu sauras **planifier** la mise à jour d'un cluster kubeadm et **maintenir** un nœud (`drain` / `uncordon`) sous la protection des PodDisruptionBudgets.

**La règle : chaque faille connue doit avoir une date de fermeture, et chaque mise à jour un chemin de retour.**

---

## Contexte métier

À l'atelier 12, tu as réduit le rayon d'impact d'une compromission de `campus-backend` : identité non-root sans token, système de fichiers en lecture seule, réseau cloisonné, quotas, 3 réplicas répartis et PDB. Mais la porte d'entrée de l'attaquant, la faille de la bibliothèque Java, est toujours là. Le cloisonnement décide **jusqu'où** va l'attaquant ; la gestion des vulnérabilités décide **combien de temps** la faille reste ouverte. Or une équipe ne patche que si la mise à jour est sans risque : sans coupure, réversible, et sans perte de données. Tu vas vérifier que c'est le cas pour campus-app… et découvrir que ce n'est pas vrai pour tous ses composants.

---

### Le fil rouge — Campus Summer Portal

Le navigateur appelle le **frontend NGINX** (directement, ou par l'Ingress Controller **Traefik** sur le port 30080), qui sert le site statique et relaie `/api/*` et `/actuator/*` vers le **backend Spring Boot** ; le backend lit et écrit dans **PostgreSQL**. Le chart `campus-chart/` déploie les trois dans le namespace `campus`, avec un Secret `campus-postgres-secret`.

| Composant | Image utilisée par le chart | Port | Points d'attention |
| :--- | :--- | :--- | :--- |
| `campus-frontend` (2 réplicas) | `regaieg/campus:frontend-1.0.0` (base `nginxinc/nginx-unprivileged:1.27-alpine`, UID 101) | 8080 | Bon exemple : déjà non-root |
| `campus-backend` (2 réplicas) | `regaieg/campus:backend-1.0.0` (base `eclipse-temurin:21-jre`, **sans `USER` : root**) | 8080 | `/api/*` ; `/actuator/health` (`show-details: always`), `/actuator/prometheus` |
| `campus-postgres` (1 réplica) | `postgres:16-alpine` | 5432 | Mot de passe `campus_secure_password` dans `values.yaml`, données sur `emptyDir` |

**Au départ de cet atelier** (état préparé par `scripts/starter/`) : campus est cloisonné (atelier 12) : quota, LimitRange, PDB, anti-affinité, `securityContext` et NetworkPolicies. Mais les images exécutées ne sont référencées que par des tags mobiles, et personne ne suit leurs vulnérabilités. Tu **inventories**, **priorises** et **mets à jour** ici les composants sans coupure, puis tu planifies la mise à jour du cluster.

---

## Étape 0 — Préparer l'environnement (≈ 5 min)

**Objectif :** disposer de l'état durci et résilient de fin d'atelier 12, avec tous les nœuds disponibles.

Cet atelier est **indépendant** : son dossier `scripts/starter/` recrée son point de départ, que tu aies fait ou non l'atelier 12.

| Fichier | Contenu |
| :--- | :--- |
| `scripts/starter/01-installer-prerequis.sh` | Vérifie les outils de base de bootstrap (`kubectl`, Helm, Docker, `curl`, `git`, Terraform, `ssh`), installe `jq`, `openssl`, `column` s'ils manquent et **Trivy 0.76.2** (empreinte SHA-256 vérifiée), et vérifie que l'Ingress Controller Traefik du cluster tourne. |
| `scripts/starter/02-preparer-environnement.sh` | Installe dans `~/campus-app` le chart durci de fin d'atelier 12 et les fichiers de sécurité (ton travail est d'abord sauvegardé dans `~/campus-app.sauvegarde-<date>`), génère le mot de passe PostgreSQL hors Git, **recrée** le namespace `campus` avec ses garde-fous (PSA, quota, LimitRange, ServiceAccounts), déploie la release `campus` (`values-securise.yaml` + `values-resilience.yaml`), applique les 6 NetworkPolicies, déploie l'application `web` de `autre-equipe`, remet en service tout nœud cordonné, supprime une sonde résiduelle et relance le port-forward. Il se termine par une vérification. |
| `scripts/starter/env.sh` | À **sourcer** : définit `FORMATION`, `INGRESS` et la fonction `ssh_control` (connexion SSH à `k8s-control`, exercice 3). |
| `scripts/starter/fichiers/campus-chart/` | Chart de fin d'atelier 12 : templates paramétrables (`topologySpreadConstraints`, Actuator sans détails), `resilience.yaml` (PDB), `values-securise.yaml`, `values-resilience.yaml`. |
| `scripts/starter/fichiers/securite/` | ServiceAccounts, NetworkPolicies, et `module5/` : `pf.sh`, `rayon-impact.sh`, `namespace-campus.yaml`. |

Place-toi dans le dossier de l'atelier, lance les deux scripts, puis charge les variables de l'atelier :

```bash
cd ~/formation/labs/04-Limiter-Impact-Compromission-Amelioration-Continue/Atelier-13-Mises-A-Jour-Vulnerabilites
bash scripts/starter/01-installer-prerequis.sh
bash scripts/starter/02-preparer-environnement.sh
source scripts/starter/env.sh
```

Résultat attendu : `Version: 0.76.2` pour Trivy, `Frontend : HTTP 200`, puis `backend prêts : 3/3 ; frontend prêts : 3/3 ; PDB : 2 ; NetworkPolicies : 6`, `nœuds cordonnés : 0` et `==> Environnement prêt pour l'atelier 13`.

> **💡 Nouveau terminal ?** `INGRESS` et `ssh_control` n'existent que dans le terminal où tu as sourcé `env.sh`. Dans un autre terminal, relance la commande `source` affichée par `env.sh` (chemin absolu).

**Pendant le déploiement** (3 à 5 minutes, le temps que Spring Boot démarre trois fois), lis l'exercice 1 et le tableau de priorisation de son étape 2 : tu devras décider pour chaque image.

<details>
<summary><strong>💡 Indice : le dépôt de formation n'est pas dans <code>~/formation</code></strong></summary>

Les scripts se repèrent eux-mêmes : seul le `cd` change. Retrouve le dossier de l'atelier avec `find ~ -maxdepth 6 -type d -name "Atelier-13-Mises-A-Jour-Vulnerabilites" 2>/dev/null`, puis place-toi dedans.

</details>

<details>
<summary><strong>Repartir de zéro</strong></summary>

Supprime ce que l'atelier a créé, remets les nœuds en service, puis relance le script de préparation (il sauvegarde ta copie avant de la remplacer) :

```bash
pkill -f "port-forward -n campus svc/campus-frontend" 2>/dev/null
helm uninstall campus -n campus 2>/dev/null
kubectl delete namespace campus autre-equipe --ignore-not-found
for n in $(kubectl get nodes -o name); do kubectl uncordon "$n"; done
rm -rf /tmp/module5
bash scripts/starter/02-preparer-environnement.sh
source scripts/starter/env.sh
```

</details>

---

## Exercice 1 — Inventorier, scanner et prioriser (≈ 15 min)

> **Ce que tu vas comprendre :** on ne protège que ce que l'on connaît. Une liste brute de CVE n'est pas un plan : il faut savoir quel code tourne, puis décider dans quel ordre le corriger.

### Étape 1 — Inventorier les images réellement exécutées

**Objectif :** savoir précisément quel code tourne, au digest près.

```bash
kubectl get pods -n campus -o jsonpath='{range .items[*]}{range .status.containerStatuses[*]}{.image}{"  ->  "}{.imageID}{"\n"}{end}{end}' \
  | sort -u | tee /tmp/module5/inventaire.txt
```

Résultat attendu : trois références à **tag** (`regaieg/campus:backend-1.0.0`, `regaieg/campus:frontend-1.0.0`, `postgres:16-alpine`) et, à droite, le **digest** `sha256:…` effectivement chargé par le nœud.

> **Rappel de l'atelier 03 :** un tag est une étiquette **mobile**, seul le digest identifie un contenu de façon immuable. Côté Kubernetes, s'y ajoute un risque propre : avec `imagePullPolicy: IfNotPresent`, deux nœuds peuvent exécuter deux contenus différents sous le même tag.

> **❓ À toi de répondre**
> 1. Que se passerait-il au prochain redémarrage d'un pod PostgreSQL si `postgres:16-alpine` était republié entre-temps avec une nouvelle version mineure ?

### Étape 2 — Scanner et prioriser les vulnérabilités

**Objectif :** passer d'une liste brute de CVE à une liste d'actions ordonnées.

1. Scanne chaque image en cours d'exécution et compte les CVE graves, dont celles qui ont un correctif :

```bash
mkdir -p /tmp/module5/trivy
for img in $(kubectl get pods -n campus -o jsonpath='{range .items[*]}{.spec.containers[*].image}{"\n"}{end}' | sort -u); do
  f=/tmp/module5/trivy/$(echo "$img" | tr '/:@' '___').json
  trivy image --quiet --scanners vuln --format json --output "$f" "$img"
  jq -r --arg img "$img" '[.Results[]?.Vulnerabilities[]?] as $v
    | "\($img)\tCRITICAL=\([$v[]|select(.Severity=="CRITICAL")]|length)\tHIGH=\([$v[]|select(.Severity=="HIGH")]|length)\tcorrigeables=\([$v[]|select(.Severity=="CRITICAL" or .Severity=="HIGH")|select((.FixedVersion // "")!="")]|length)"' "$f"
done | column -t | tee /tmp/module5/cve-avant.txt
```

2. Affiche, pour l'image la plus touchée, les CVE graves **corrigeables**, triées par score CVSS :

```bash
F=$(ls -S /tmp/module5/trivy/*.json | head -1); echo "$F"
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
| Exposition | Composant joignable depuis l'extérieur (frontend) ou interne (PostgreSQL, désormais cloisonné) ? | Matrice des flux de l'atelier 12 (exercice 3) |
| Correctif | Version corrigée disponible ? Mise à jour d'image de base ou du code ? | Colonne `FixedVersion` |

Le critère « correctif » suppose que le composant est encore **maintenu**. Un composant abandonné n'aura plus jamais de correctif : c'est le cas d'ingress-nginx, dont la maintenance s'est arrêtée en mars 2026 et que le cluster de la formation a remplacé par Traefik. Sa seule « mise à jour » possible est un remplacement, à planifier avant la prochaine CVE.

Crée ta fiche de priorisation (tu la réutiliseras dans le plan final, atelier 14) :

```bash
cat > ~/campus-app/securite/module5/PRIORISATION-CVE.md << 'EOF'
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

> **💡 Variante en une commande :** `trivy k8s --include-namespaces campus --scanners vuln --report summary` interroge le cluster et scanne toutes les images d'un namespace. La boucle ci-dessus a l'avantage de montrer le lien image ↔ rapport.

> **❓ À toi de répondre**
> 1. Pourquoi scanner les images en cours d'exécution et pas seulement au build ?
>    - A) Parce que les images se modifient d'elles-mêmes après le déploiement
>    - B) Parce que de nouvelles CVE sont publiées chaque jour : une image propre au build peut devenir vulnérable des semaines plus tard sans qu'aucun octet ne change
>    - C) Parce que le scan en production est plus précis
> 2. Pour chacune des trois images, laquelle des quatre questions du tableau de priorisation a pesé le plus dans ta décision ?

<details>
<summary><strong>💡 Indice : la boucle ne produit rien ou <code>jq</code> renvoie une erreur</strong></summary>

- Vérifie que Trivy est en `0.76.2` et que l'EC2 a accès à Internet (téléchargement de la base de CVE au premier lancement, environ 1 minute).
- `ls -S /tmp/module5/trivy/` doit lister trois fichiers JSON ; un fichier vide signale un scan interrompu : relance la boucle.
- Pour la question 1, pense aux ateliers 03 et 04 : le scan en CI protège **l'entrée** en production. Qu'est-ce qui protège **la durée de vie** de l'image ?

</details>

---

## Exercice 2 — Épingler, mettre à jour sans coupure et revenir en arrière (≈ 10 min)

> **Ce que tu vas comprendre :** une mise à jour sûre repose sur trois éléments : un contenu immuable (digest), une stratégie qui ne retire un ancien pod qu'une fois le nouveau prêt, et un retour arrière avec l'outil qui a déployé.

### Étape 1 — Épingler le backend par digest et le déployer sans coupure

**Objectif :** changer l'image du backend sans interrompre le service.

À l'atelier 03, tu as épinglé tes images par digest dans le registre et la CI. Ici, tu appliques la même règle **au déploiement Kubernetes**. Les digests vont dans une troisième surcouche, `values-digests.yaml`, pour ne pas toucher au durcissement de `values-securise.yaml` ni à la résilience de `values-resilience.yaml`.

1. Récupère le digest des images backend et frontend actuellement exécutées et épingle le backend :

```bash
BACKEND_DIGEST=$(kubectl get pods -n campus -l app.kubernetes.io/name=campus-backend \
  -o jsonpath='{.items[0].status.containerStatuses[0].imageID}' | sed 's/.*@//')
FRONTEND_DIGEST=$(kubectl get pods -n campus -l app.kubernetes.io/name=campus-frontend \
  -o jsonpath='{.items[0].status.containerStatuses[0].imageID}' | sed 's/.*@//')
echo "backend  : $BACKEND_DIGEST"; echo "frontend : $FRONTEND_DIGEST"

cat > ~/campus-app/campus-chart/values-digests.yaml << EOF
# Épinglage par digest — atelier 13 (s'ajoute à values-securise.yaml et values-resilience.yaml)
backend:
  image:
    tag: "backend-1.0.0@${BACKEND_DIGEST}"
EOF
cat ~/campus-app/campus-chart/values-digests.yaml
```

2. Lance une sonde de disponibilité en arrière-plan (2 requêtes par seconde sur `/api/dashboard`, à travers le frontend qui, lui, ne redémarre pas), puis déploie :

```bash
cd ~/campus-app
( for i in $(seq 1 120); do curl -s -o /dev/null -w "%{http_code}\n" --max-time 2 http://localhost:8080/api/dashboard; sleep 0.5; done ) > /tmp/module5/dispo-maj.log &
SONDE=$!
helm upgrade campus campus-chart -n campus \
  -f campus-chart/values-securise.yaml -f campus-chart/values-resilience.yaml -f campus-chart/values-digests.yaml \
  --set database.credentials.password="$(cat securite/acces/db-password)"
kubectl rollout status deployment/campus-backend -n campus --timeout=240s
wait $SONDE
sort /tmp/module5/dispo-maj.log | uniq -c
```

Résultat attendu : uniquement des `200`. Avec 3 réplicas, la stratégie par défaut (`maxUnavailable: 25%` arrondi à 0, `maxSurge: 25%` arrondi à 1) crée un nouveau pod, attend qu'il soit **prêt** (readinessProbe), puis seulement retire un ancien.

> **❓ À toi de répondre**
> 1. Le contenu de l'image backend n'a pas changé (même digest que le tag), et pourtant les trois pods ont été remplacés. Qu'est-ce qui a changé dans le Deployment, et pourquoi cela suffit-il à déclencher un rolling update ?
> 2. Pourquoi ranger les digests dans une surcouche `values-digests.yaml` séparée plutôt que dans `values-securise.yaml` ? Pense à qui modifie chaque fichier, et à quelle fréquence.

### Étape 2 — Rattraper une mise à jour ratée

**Objectif :** constater que le service tient pendant un échec de déploiement, puis revenir à la révision précédente.

Simule une mise à jour ratée (tag inexistant) et observe que le service tient :

```bash
( for i in $(seq 1 120); do curl -s -o /dev/null -w "%{http_code}\n" --max-time 2 http://localhost:8080/api/dashboard; sleep 0.5; done ) > /tmp/module5/dispo-echec.log &
SONDE=$!
helm upgrade campus campus-chart -n campus \
  -f campus-chart/values-securise.yaml -f campus-chart/values-resilience.yaml -f campus-chart/values-digests.yaml \
  --set database.credentials.password="$(cat securite/acces/db-password)" \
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
sort /tmp/module5/dispo-echec.log | uniq -c
```

Résultat attendu : toujours uniquement des `200` ; le pod en échec a disparu.

> **💡 `helm rollback` plutôt que `kubectl rollout undo`.** L'application est gérée par Helm : un `rollout undo` modifierait le Deployment derrière le dos de Helm, et le prochain `helm upgrade` réintroduirait la mauvaise version. Le retour arrière se fait avec l'outil qui a déployé.

> **❓ À toi de répondre**
> 1. Pourquoi les anciens pods n'ont-ils jamais été retirés pendant la mise à jour ratée ?
> 2. Que se passerait-il, pendant cette même mise à jour ratée, si le backend n'avait qu'**une** réplique et `maxUnavailable: 1` ?

<details>
<summary><strong>💡 Indice : la sonde affiche des <code>000</code></strong></summary>

Le `port-forward` est mort (il reste attaché à un pod frontend disparu) : relance `bash ~/campus-app/securite/module5/pf.sh` puis rejoue l'étape. Pour la question 1, regarde l'état `READY` du pod en `ImagePullBackOff` : la stratégie de rolling update attend qu'il soit prêt.

</details>

---

## Exercice 3 — Mettre à jour PostgreSQL, planifier la mise à jour du cluster et drainer un nœud (≈ 20 min, dont 8 min facultatives)

> **Ce que tu vas comprendre :** un composant avec état sur `emptyDir` transforme chaque correctif en incident ; la mise à jour d'un cluster suit un ordre strict, et les PDB rendent la maintenance d'un nœud invisible.

### Étape 1 — Monter de version PostgreSQL et constater la limite de l'emptyDir

**Objectif :** appliquer un correctif sur un composant avec état, et découvrir ce que l'architecture d'origine fait perdre.

> **Si le temps le permet (≈ 8 min).** Cette étape est facultative : son constat (la perte des données) est rappelé dans le plan de l'atelier 14. Si tu la sautes, épingle quand même les trois images avec le bloc replié ci-dessous, puis passe à l'étape 2.

<details>
<summary><strong>Tu sautes cette étape ? Épingle quand même les trois images</strong></summary>

Les digests sont relus sur les pods en cours d'exécution. Le pod PostgreSQL est recréé (sa référence d'image change) et repart d'une base vide : le redémarrage du backend recrée le schéma et les données de démonstration.

```bash
img_digest() { kubectl get pods -n campus -l app.kubernetes.io/name=$1 -o jsonpath='{.items[0].status.containerStatuses[0].imageID}' | sed 's/.*@//'; }
cat > ~/campus-app/campus-chart/values-digests.yaml << EOF
# Épinglage par digest — atelier 13 (s'ajoute à values-securise.yaml et values-resilience.yaml)
database:
  image:
    tag: "16-alpine@$(img_digest campus-postgres)"
backend:
  image:
    tag: "backend-1.0.0@$(img_digest campus-backend)"
frontend:
  image:
    tag: "frontend-1.0.0@$(img_digest campus-frontend)"
EOF
cat ~/campus-app/campus-chart/values-digests.yaml
cd ~/campus-app
helm upgrade campus campus-chart -n campus \
  -f campus-chart/values-securise.yaml -f campus-chart/values-resilience.yaml -f campus-chart/values-digests.yaml \
  --set database.credentials.password="$(cat securite/acces/db-password)"
kubectl rollout status deployment/campus-postgres -n campus --timeout=180s
kubectl rollout restart deployment/campus-backend -n campus
kubectl rollout status deployment/campus-backend -n campus --timeout=240s
kubectl rollout status deployment/campus-frontend -n campus --timeout=120s
bash ~/campus-app/securite/module5/pf.sh
curl -s -o /dev/null -w "API : HTTP %{http_code}\n" http://localhost:8080/api/applications
```

Résultat attendu : trois références `@sha256:` dans `values-digests.yaml` et `API : HTTP 200`.

</details>

1. Crée une candidature témoin :

```bash
OFFRE=$(curl -s http://localhost:8080/api/internships | jq '[.[]|select(.status=="PUBLISHED")][0].id')
curl -s -X POST http://localhost:8080/api/applications -H 'Content-Type: application/json' \
  -d "{\"studentName\":\"Temoin Module5\",\"studentEmail\":\"temoin.module5@example.com\",\"track\":\"securite\",\"notes\":\"candidature avant mise a jour\",\"offerId\":${OFFRE}}" | jq '{id, studentName}'
curl -s http://localhost:8080/api/applications | jq '[.[]|select(.studentName=="Temoin Module5")]|length'    # 1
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

3. Épingle PostgreSQL et le frontend, puis déploie (les deux premières lignes relisent les digests de l'exercice 2 si tu as ouvert un nouveau terminal entre-temps) :

```bash
[ -n "${BACKEND_DIGEST:-}" ]  || BACKEND_DIGEST=$(kubectl get pods -n campus -l app.kubernetes.io/name=campus-backend -o jsonpath='{.items[0].status.containerStatuses[0].imageID}' | sed 's/.*@//')
[ -n "${FRONTEND_DIGEST:-}" ] || FRONTEND_DIGEST=$(kubectl get pods -n campus -l app.kubernetes.io/name=campus-frontend -o jsonpath='{.items[0].status.containerStatuses[0].imageID}' | sed 's/.*@//')
cat > ~/campus-app/campus-chart/values-digests.yaml << EOF
# Épinglage par digest — atelier 13 (s'ajoute à values-securise.yaml et values-resilience.yaml)
database:
  image:
    tag: "${PG_PATCH}-alpine@${PG_DIGEST}"
backend:
  image:
    tag: "backend-1.0.0@${BACKEND_DIGEST}"
frontend:
  image:
    tag: "frontend-1.0.0@${FRONTEND_DIGEST}"
EOF
cd ~/campus-app
helm upgrade campus campus-chart -n campus \
  -f campus-chart/values-securise.yaml -f campus-chart/values-resilience.yaml -f campus-chart/values-digests.yaml \
  --set database.credentials.password="$(cat securite/acces/db-password)"
kubectl rollout status deployment/campus-postgres -n campus --timeout=180s
kubectl rollout status deployment/campus-frontend -n campus --timeout=120s
bash ~/campus-app/securite/module5/pf.sh
curl -s -o /dev/null -w "API : HTTP %{http_code}\n" http://localhost:8080/api/applications
```

Résultat attendu : `HTTP 500`. Le nouveau pod PostgreSQL est parti d'un `emptyDir` **vide** : plus de tables. Redémarre le backend (Hibernate recrée le schéma et les données de démonstration) et cherche ta candidature :

```bash
kubectl rollout restart deployment/campus-backend -n campus
kubectl rollout status deployment/campus-backend -n campus --timeout=240s
curl -s http://localhost:8080/api/applications | jq '[.[]|select(.studentName=="Temoin Module5")]|length'    # 0
```

> **Constat pour le plan :** sur l'architecture livrée, **toute** opération de maintenance de PostgreSQL (correctif, drain du nœud, redémarrage) détruit les données. Un correctif de sécurité devient un incident de production, ce qui pousse les équipes à ne plus patcher. Mesures à planifier : StatefulSet + PersistentVolumeClaim, sauvegarde testée **avant** chaque mise à jour, stratégie `Recreate` assumée avec fenêtre de maintenance, puis réplication pour la haute disponibilité.

> **❓ À toi de répondre**
> 1. Le durcissement de l'atelier 12 a-t-il aggravé, réduit ou laissé inchangé ce risque de perte de données ? Justifie.

<details>
<summary><strong>💡 Indice : l'API répond <code>000</code> au lieu de <code>500</code></strong></summary>

Le frontend a redémarré (son image est désormais épinglée) : le `port-forward` doit être relancé, ce que fait `pf.sh`. Attends que `kubectl get pods -n campus` montre tous les pods `Running`, puis relance la commande `curl`.

</details>

### Étape 2 — Planifier la mise à jour du cluster

**Objectif :** connaître la procédure de mise à jour de Kubernetes et l'ordre à respecter.

Depuis bootstrap, connecte-toi au control plane avec la fonction `ssh_control` de `env.sh` (elle trouve la clé `labsuser.pem` et l'adresse de `k8s-control`), puis demande le plan de mise à jour (commande **en lecture seule**) :

```bash
ssh_control
```

<details>
<summary><strong>💡 Indice : <code>ssh_control: command not found</code> ou clé introuvable</strong></summary>

- `command not found` : source `env.sh` dans ce terminal (commande de l'Étape 0).
- `Clé labsuser.pem introuvable` : la clé est créée ou téléchargée à l'atelier 00 dans son dossier `terraform/`. Si tu l'as rangée ailleurs, elle doit se trouver sous ton répertoire personnel (6 niveaux au plus) : `find ~ -maxdepth 6 -name labsuser.pem`.
- `Permission denied (publickey)` : ce n'est pas la clé du cluster ; vérifie que tu n'as qu'un seul `labsuser.pem` (le premier trouvé est utilisé).

</details>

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

> **❓ À toi de répondre**
> 1. Pourquoi la sauvegarde d'etcd est-elle l'étape 0, et pas une option ?

### Étape 3 — Drainer un worker sous la protection des PDB

**Objectif :** pratiquer la maintenance d'un nœud sans interrompre le service.

1. Choisis le worker qui **n'héberge pas** PostgreSQL (l'Étape 1 t'a montré pourquoi) :

```bash
PG_NODE=$(kubectl get pod -n campus -l app.kubernetes.io/name=campus-postgres -o jsonpath='{.items[0].spec.nodeName}')
NODE=$(kubectl get nodes -l '!node-role.kubernetes.io/control-plane' -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' | grep -vx "$PG_NODE" | head -1)
echo "PostgreSQL sur $PG_NODE — maintenance de $NODE"
kubectl get pods -n campus -o wide --field-selector spec.nodeName=$NODE
```

2. Le port-forward est attaché à **un seul** pod frontend : s'il est évincé, la mesure tombe alors que le service, lui, tient. Lance donc la sonde **dans le cluster**, depuis `autre-equipe`, sur le nœud qui reste en service.

> **Pourquoi pas par l'Ingress ?** Le chemin des utilisateurs passe aussi par le contrôleur Traefik, qui peut lui-même tourner sur le worker drainé : la mesure mélangerait la disponibilité de campus et celle du contrôleur. Une sonde interne, placée sur le nœud qui reste en service, ne mesure que campus. Tu pourras vérifier le chemin complet après la maintenance : `curl -s -o /dev/null -w "%{http_code}\n" -H "Host: campus.local" $INGRESS/api/dashboard`.

Depuis l'atelier 12, la NetworkPolicy `frontend` n'accepte le port 8080 que depuis l'Ingress Controller : la sonde serait refusée. Ouvre ce flux **temporairement**, pour la seule sonde, le temps de la maintenance (chaque flux ouvert est une décision documentée, et celui-ci a une durée de vie) :

```bash
cat > /tmp/module5/netpol-sonde.yaml << 'EOF'
# Ouverture TEMPORAIRE pendant la maintenance : la sonde de disponibilité (autre-equipe, run=sonde) joint le frontend
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: temp-sonde-maintenance
  namespace: campus
spec:
  podSelector:
    matchLabels:
      app.kubernetes.io/name: campus-frontend
  policyTypes: ["Ingress"]
  ingress:
    - from:
        - namespaceSelector:
            matchLabels:
              kubernetes.io/metadata.name: autre-equipe
          podSelector:
            matchLabels:
              run: sonde
      ports:
        - protocol: TCP
          port: 8080
EOF
kubectl apply --dry-run=server -f /tmp/module5/netpol-sonde.yaml && kubectl apply -f /tmp/module5/netpol-sonde.yaml
```

3. Lance la sonde, puis draine :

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

4. Réintègre le nœud, vérifie la disponibilité et referme l'ouverture temporaire :

```bash
kubectl uncordon $NODE
kubectl logs sonde -n autre-equipe | sort | uniq -c
kubectl delete pod sonde -n autre-equipe
kubectl delete -f /tmp/module5/netpol-sonde.yaml
kubectl rollout restart deployment/campus-backend deployment/campus-frontend -n campus   # rééquilibre sur les 2 workers
bash ~/campus-app/securite/module5/pf.sh
kubectl get nodes
```

Résultat attendu : `uncordon` remet le nœud en `Ready`, la sonde n'a vu que des `200`, et **aucun nœud** n'est en `SchedulingDisabled`. Les pods ne reviennent pas d'eux-mêmes sur le nœud réintégré : le `rollout restart` les répartit à nouveau.

Vérifie que l'ouverture temporaire et la sonde ont bien disparu : une exception de maintenance oubliée devient une faille permanente.

```bash
kubectl get networkpolicy -n campus                                  # 6 politiques, plus de temp-sonde-maintenance
kubectl get networkpolicy temp-sonde-maintenance -n campus 2>&1 | tail -1   # Error from server (NotFound)
kubectl get pod sonde -n autre-equipe 2>&1 | tail -1                 # Error from server (NotFound)
```

> **❓ À toi de répondre**
> 1. Pourquoi un PDB mal dimensionné peut-il devenir un risque de sécurité, alors qu'il est conçu pour protéger la disponibilité ?
> 2. Que se serait-il passé si tu avais oublié l'`uncordon` ?

<details>
<summary><strong>💡 Indice : la sonde ne renvoie que des <code>000</code></strong></summary>

La sonde est refusée par le réseau : la NetworkPolicy temporaire n'est pas appliquée, ou le pod `sonde` ne porte pas le label `run=sonde` (vérifie avec `kubectl get pod sonde -n autre-equipe --show-labels`). Supprime le pod (`kubectl delete pod sonde -n autre-equipe`), corrige, puis relance-le **avant** le drain.

</details>

<details>
<summary><strong>💡 Indice : le drain reste bloqué au-delà de 5 minutes</strong></summary>

Lis le message : s'il cite un PDB, vérifie `kubectl get pdb -n campus`. Un PDB à `ALLOWED DISRUPTIONS 0` (réplica non prêt, ou PDB ajouté sur PostgreSQL) bloque l'éviction indéfiniment. En dernier recours, `kubectl uncordon $NODE` annule la maintenance.

</details>

<details>
<summary><strong>💡 Indice : tu as interrompu le drain (Ctrl+C, terminal fermé)</strong></summary>

Le nœud reste cordonné, et la sonde et l'ouverture temporaire restent en place. Remets tout en ordre avant de continuer :

```bash
for n in $(kubectl get nodes -o name); do kubectl uncordon "$n"; done
kubectl delete pod sonde -n autre-equipe --ignore-not-found
kubectl delete networkpolicy temp-sonde-maintenance -n campus --ignore-not-found
kubectl get nodes
```

</details>

---

## Et pour l'atelier suivant ?

L'atelier 14 audite le cluster, l'hôte Docker, le chart et les images, puis construit le plan de durcissement final, à partir de cet état : chart avec ses trois surcouches, images épinglées, `PRIORISATION-CVE.md` complétée, compteurs de CVE. Il repart de **son propre** `scripts/starter/`, qui recrée cet état : tu peux garder ton travail en place. Son script de préparation **conserve** ta fiche `PRIORISATION-CVE.md` : complète-la avant de passer à l'atelier 14.

## Nettoyage

Rien à nettoyer si tu enchaînes avec l'atelier 14, à condition que la maintenance soit refermée : aucun nœud cordonné, plus de sonde ni d'ouverture temporaire.

```bash
kubectl get nodes                                          # aucun SchedulingDisabled
kubectl get networkpolicy temp-sonde-maintenance -n campus  # NotFound
kubectl get pod sonde -n autre-equipe                       # NotFound
```

<details>
<summary><strong>Nettoyage complet (si tu t'arrêtes ici)</strong></summary>

```bash
pkill -f "port-forward -n campus svc/campus-frontend" 2>/dev/null
helm uninstall campus -n campus
kubectl delete namespace campus autre-equipe --ignore-not-found
docker rmi postgres:16-alpine 2>/dev/null
for n in $(kubectl get nodes -o name); do kubectl uncordon "$n"; done
rm -rf /tmp/module5
```

Si le script de l'Étape 0 a passé des contraintes Gatekeeper en `dryrun`, remets-les en `deny` :

```bash
kubectl get constraints -o name 2>/dev/null | xargs -r -I{} kubectl patch {} --type merge -p '{"spec":{"enforcementAction":"deny"}}'
```

Conserve `~/campus-app` (chart, surcouches, `securite/module5/PRIORISATION-CVE.md`).

</details>

---

## Points clés

- Un tag est mobile, un digest est immuable : on scanne, on déploie et on audite des digests.
- La priorité d'une CVE dépend de sa sévérité, de son exploitabilité, de l'exposition du composant et de l'existence d'un correctif.
- Rolling update, readinessProbe, PDB et réplicas répartis rendent les mises à jour et la maintenance des nœuds invisibles pour l'utilisateur ; un composant avec état sur `emptyDir` les rend destructrices.
- Le retour arrière se fait avec l'outil qui a déployé (`helm rollback`).
- Kubernetes se met à jour une version mineure à la fois, control plane d'abord, nœuds ensuite, un par un.

## Critères de validation

- [ ] `/tmp/module5/inventaire.txt` liste les trois images avec leur digest, et `/tmp/module5/cve-avant.txt` donne les compteurs CRITICAL / HIGH / corrigeables par image.
- [ ] `~/campus-app/securite/module5/PRIORISATION-CVE.md` a ses trois lignes complétées (décision et échéance).
- [ ] `/tmp/module5/dispo-maj.log` et `/tmp/module5/dispo-echec.log` ne contiennent que des `200` ; `helm history campus -n campus` montre la révision ratée puis le rollback.
- [ ] `values-digests.yaml` référence les trois images par digest (`@sha256:`), et `kubectl get pods -n campus -o jsonpath='{..image}'` le confirme.
- [ ] Le drain du worker a abouti et `kubectl logs sonde -n autre-equipe` ne montrait que des `200` ; la NetworkPolicy `temp-sonde-maintenance` a été supprimée ; `kubectl get nodes` ne montre aucun `SchedulingDisabled`.
- [ ] Si tu as fait l'étape facultative : tu sais expliquer pourquoi la mise à jour de PostgreSQL a effacé la candidature témoin, et quelle mesure le plan devra prévoir.
