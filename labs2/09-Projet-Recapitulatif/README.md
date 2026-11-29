# Atelier 09 : Projet Récapitulatif — Le Campus Summer Portal en production

### Objectifs Pédagogiques :
* **Concevoir et déployer en autonomie** l'architecture complète du Campus Summer Portal (frontend, API, base) dans un namespace de production.
* **Réinvestir** les acquis des 3 jours : ConfigMap et Secret, PVC dynamique, quotas, sondes, Service NodePort, CronJob.
* **Valider** le déploiement par un script d'auto-évaluation, puis **prouver** sa résilience par un crash-test en direct.

<div class="admonition info" markdown>
<p class="admonition-title"><strong>Compatibilité OS</strong></p>

Vous écrivez vos manifests dans votre éditeur et les appliquez avec `kubectl apply -f` : c'est **identique** sous Windows (PowerShell), Linux et macOS. Seul le script d'auto-évaluation demande **Bash** : Git Bash ou WSL sur votre poste, ou le terminal `bootstrap` ouvert depuis CloudShell.

</div>

<div class="admonition note" markdown>
<p class="admonition-title"><strong>Environnement : le cluster 3 nœuds de l'Atelier 01, piloté depuis votre poste</strong></p>

Dans chaque nouveau terminal, placé à la racine du dépôt :

* Windows (PowerShell) : `$env:KUBECONFIG = "$PWD\labs\01-Installation-Cluster\terraform\kubeconfig.yaml"`
* Linux / macOS (Bash) : `export KUBECONFIG=$PWD/labs/01-Installation-Cluster/terraform/kubeconfig.yaml`

</div>

<div class="admonition note" markdown>
<p class="admonition-title"><strong>Namespace de travail : <code>campus-prod</code></strong></p>

Ce projet se déroule dans **`campus-prod`**, et non dans `campus-dev`. Vos manifests déclarent `metadata.namespace: campus-prod` et vos commandes utilisent `-n campus-prod` : votre environnement de développement reste intact.

</div>

---

## Contexte Métier

Les candidatures pour les stages d'été ouvrent lundi. La direction du numérique vous confie la mise en production du **Campus Summer Portal** : une architecture à trois niveaux, isolée dans son namespace, plafonnée en ressources, sauvegardée chaque nuit et capable de survivre à la perte de sa base.

```mermaid
flowchart TD
    User["Navigateur"] -->|NodePort 30089| FESvc["Service campus-frontend-svc<br/>(NodePort 30089)"]
    FESvc --> FE["campus-frontend<br/>(2 réplicas)"]
    FE -->|HTTP 8080| BESvc["Service campus-backend<br/>(ClusterIP 8080)"]
    BESvc --> BE["campus-backend<br/>(2 réplicas, sondes)"]
    BE -->|TCP 5432| DBSvc["Service postgres<br/>(ClusterIP 5432)"]
    DBSvc --> DB["campus-postgres<br/>(PVC 1 Gio)"]
    CJ["CronJob campus-sauvegarde"] -->|TCP 5432| DBSvc

    subgraph Gouvernance
        CM["ConfigMap prod-backend-config"]
        SEC["Secret prod-db-credentials"]
        RQ["ResourceQuota prod-quota + LimitRange prod-limits"]
    end
```

<div class="admonition tip" markdown>
<p class="admonition-title"><strong>Mode d'emploi du projet</strong></p>

* **En binôme, 80 minutes**, puis une restitution de 2 minutes par binôme (crash-test en direct).
* Chaque exercice est un **cahier des charges** : à vous d'écrire les manifests. Rangez-les dans un dossier `projet/` (`01-socle.yaml`, `02-base.yaml`…).
* Générez les squelettes avec `--dry-run=client -o yaml`, inspirez-vous des ateliers cités dans les indices, vérifiez avec `kubectl apply --dry-run=server -f`.
* Les **indices** renvoient vers l'atelier où la notion a été pratiquée ; ils ne donnent pas la solution.

</div>

---

## Exercice 1 : Isoler et configurer l'environnement de production

<div class="admonition abstract" markdown>
<p class="admonition-title"><strong>Ce que vous allez prouver</strong></p>

Vous savez préparer un namespace de production : configuration externalisée, identifiants protégés, consommation plafonnée.

</div>

### Étape 1 : Créer le namespace, le Secret et le ConfigMap

1. Namespace `campus-prod`.
2. Secret `prod-db-credentials` : `POSTGRES_DB=campus`, `POSTGRES_USER=campus`, `POSTGRES_PASSWORD=ProductionSecretKey2026!`. Il ne doit pas figurer dans un fichier versionné.
3. ConfigMap `prod-backend-config` : `SPRING_PROFILES_ACTIVE=production`, `SERVER_PORT=8080`, `LOGGING_LEVEL_COM_OKDLAB=INFO`, `JAVA_TOOL_OPTIONS=-XX:MaxRAMPercentage=75`.

### Étape 2 : Plafonner les ressources du namespace

1. ResourceQuota `prod-quota` : 8 pods au maximum ; `requests.cpu: 2`, `requests.memory: 2Gi` ; `limits.cpu: 4`, `limits.memory: 4Gi`.
2. LimitRange `prod-limits` (type `Container`) : `default` = `cpu: 200m`, `memory: 256Mi` ; `defaultRequest` = `cpu: 50m`, `memory: 64Mi`.

<details class="tip" markdown>
<summary><strong>Indice : où retrouver ces objets ?</strong></summary>

* Secret et ConfigMap : Atelier 05, exercices 1 et 2 (`kubectl create … --dry-run=client -o yaml`).
* ResourceQuota et LimitRange : Atelier 07, exercice 1. Pourquoi le LimitRange est-il indispensable dès qu'un quota porte sur les `requests` et les `limits` ?

</details>

---

## Exercice 2 : Déployer la base persistante

<div class="admonition abstract" markdown>
<p class="admonition-title"><strong>Ce que vous allez prouver</strong></p>

Vous savez déployer une base de données dont les données survivent au pod.

</div>

### Étape 1 : Déployer PostgreSQL sur un volume persistant

1. PVC `prod-postgres-pvc` : 1 Gio, `ReadWriteOnce`, fourni **dynamiquement** par la StorageClass par défaut.
2. Deployment `campus-postgres` (label `app: campus-postgres`, 1 réplica, stratégie `Recreate`, image `postgres:16-alpine`) : variables `POSTGRES_*` lues dans le Secret, `PGDATA=/var/lib/postgresql/data/pgdata`, volume monté sur `/var/lib/postgresql/data`, ressources `requests: cpu 100m, memory 256Mi` / `limits: cpu 250m, memory 512Mi`.
3. Service ClusterIP **`postgres`**, port `5432`.

<details class="tip" markdown>
<summary><strong>Indice : où retrouver ces objets ?</strong></summary>

* PVC dynamique : Atelier 05, exercice 6 ; Deployment PostgreSQL : Atelier 05, exercice 4 (`manifests/03-postgres-deployment.yaml`).

</details>

---

## Exercice 3 : Déployer l'API sécurisée

<div class="admonition abstract" markdown>
<p class="admonition-title"><strong>Ce que vous allez prouver</strong></p>

Vous savez déployer une API hautement disponible, surveillée par ses sondes et aux ressources maîtrisées.

</div>

### Étape 1 : Écrire le Deployment de l'API

1. Deployment `campus-backend` (label `app: campus-backend`), 2 réplicas, image `regaieg/campus:backend-1.0.0`, port `8080`.
2. `SPRING_DATASOURCE_URL=jdbc:postgresql://postgres:5432/campus` ; `SPRING_DATASOURCE_USERNAME` et `SPRING_DATASOURCE_PASSWORD` lus dans le Secret ; les autres variables chargées depuis le ConfigMap (`envFrom`).
3. Sondes sur le port `8080` : **startup** et **liveness** sur `/actuator/health/liveness`, **readiness** sur `/actuator/health`. Avec 400m de CPU, Spring Boot peut mettre plus d'une minute à démarrer : la sonde de démarrage doit lui en laisser le temps.
4. Ressources : `requests: cpu 150m, memory 256Mi` / `limits: cpu 400m, memory 512Mi`.

### Étape 2 : Exposer l'API sous son nom imposé

Service ClusterIP **`campus-backend`**, port `8080`. Ce nom n'est pas négociable : le Nginx du frontend relaie `/api/` vers `http://campus-backend:8080`.

<details class="tip" markdown>
<summary><strong>Indice : où retrouver ces réglages ?</strong></summary>

* Deployment et stratégie : Atelier 03 ; `env` / `envFrom` : Atelier 05, exercice 5 ; sondes : starter de l'Atelier 07 (`starter/03-backend.yaml`) ; ressources : Atelier 07, exercice 1.
* Le chart de l'Atelier 08 (`templates/backend.yaml`) contient aussi un backend complet : que lui manque-t-il pour ce cahier des charges ?

</details>

---

## Exercice 4 : Exposer le portail et valider la production

<div class="admonition abstract" markdown>
<p class="admonition-title"><strong>Ce que vous allez prouver</strong></p>

Vous savez ouvrir le portail aux utilisateurs, vérifier votre déploiement point par point et démontrer qu'il survit à une panne.

</div>

### Étape 1 : Déployer et exposer le frontend

1. Deployment `campus-frontend` (label `app: campus-frontend`), 2 réplicas, image `regaieg/campus:frontend-1.0.0`, port `8080`, ressources `requests: cpu 50m, memory 64Mi` / `limits: cpu 150m, memory 128Mi`.
2. Service NodePort `campus-frontend-svc` : `port: 80`, `targetPort: 8080`, `nodePort: 30089` (`30088` est pris par le portail de `campus-dev`, `30090` par celui de l'Atelier 08).

### Étape 2 : Lancer l'auto-évaluation

**Bash (Git Bash, WSL ou terminal `bootstrap`)**

```bash
bash labs/09-Projet-Recapitulatif/verifier-projet.sh
```

Le script contrôle les exercices 1 à 5 et affiche `OK` ou `KO` pour chaque point. Corrigez les `KO` des exercices 1 à 4 avant de passer à l'étape 3.

### Étape 3 : Crash-test en direct

1. Ouvrez `http://<IP publique d'un nœud>:30089`, déposez une candidature pour un stage et vérifiez qu'elle s'affiche.
2. Simulez la perte brutale de la base, puis attendez sa reconstruction :

    ```bash
    kubectl delete pod -l app=campus-postgres -n campus-prod --force --grace-period=0
    kubectl wait --for=condition=ready pod -l app=campus-postgres -n campus-prod --timeout=90s
    ```

3. Rafraîchissez le portail.

<div class="admonition question" markdown>
<p class="admonition-title"><strong>À vous de répondre</strong></p>

1. La candidature est-elle toujours là ? Quel objet l'a protégée ?
2. Quels objets Kubernetes ont participé à la reconstruction, et dans quel ordre ?
3. Un utilisateur a-t-il pu constater une coupure ? Sur quel composant, et pendant combien de temps environ ?

</div>

---

## Exercice 5 : Sauvegarder la production chaque nuit

<div class="admonition abstract" markdown>
<p class="admonition-title"><strong>Ce que vous allez prouver</strong></p>

Vous savez planifier une tâche d'exploitation et la faire cohabiter avec les quotas de la production.

</div>

### Étape 1 : Planifier la sauvegarde

CronJob `campus-sauvegarde` (labels `app: campus-sauvegarde` sur le CronJob **et** sur ses pods) :

* planification nocturne, `0 2 * * *` ; pour le tester tout de suite, déclenchez un Job manuel avec `--from=cronjob/…` ;
* image `postgres:16-alpine`, commande `pg_dump` vers la base `campus` du Service `postgres`, identifiants lus dans `prod-db-credentials` ;
* `concurrencyPolicy: Forbid`, historique de 3 Jobs réussis.

### Étape 2 : Vérifier la sauvegarde sous quota

Déclenchez un Job manuel, lisez son journal, puis relancez l'auto-évaluation de l'étape 2 de l'exercice 4 : elle doit être entièrement au vert.

<div class="admonition question" markdown>
<p class="admonition-title"><strong>À vous de répondre</strong></p>

1. Votre CronJob ne déclare pas forcément de `resources` : pourquoi son pod est-il quand même accepté par le ResourceQuota ? Quel objet les lui a fournies ?
2. Pendant la sauvegarde, combien de pods sont comptés dans `kubectl describe resourcequota prod-quota -n campus-prod` ? Et une fois le Job terminé ?

</div>

<details class="tip" markdown>
<summary><strong>Indice : où retrouver ces notions ?</strong></summary>

* CronJob et Job manuel : Atelier 03, exercice 5 ; identifiants depuis le Secret : Atelier 05, exercice 6.
* Diagnostic : `kubectl logs job/<nom>` et `kubectl describe job <nom>` (événements de refus par le quota).

</details>

---

## Pour aller plus loin : livrer la production avec Helm

Le chart de l'Atelier 08 déploie déjà le portail. Dans un namespace neuf, `campus-prod-helm`, installez-le avec un fichier `values-prod.yaml` qui fixe `environment: production`, 2 réplicas, le NodePort `30091` et active la sauvegarde. Quels éléments du cahier des charges le chart ne couvre-t-il pas encore (PVC, quotas) ? Comment les y ajouteriez-vous ?

---

## Critères de Validation (Checklist)

- [ ] `verifier-projet.sh` affiche uniquement des `OK` (exercices 1 à 5).
- [ ] Le portail répond sur `http://<IP publique d'un nœud>:30089` et accepte une candidature.
- [ ] Le crash-test de la base a été réalisé sans perte de données.
- [ ] Le binôme a présenté son déploiement et son crash-test lors de la restitution.

---

## Clôture de la formation : libérer les ressources AWS

À la fin de la formation, supprimez toute l'infrastructure pour ne laisser aucun coût sur votre compte AWS. Dans **CloudShell**, dans cet ordre :

```bash
bootstrap cluster-destroy -y
curl -fsSL https://raw.githubusercontent.com/Rym28/Formation-Kubernetes---Doussou/main/labs/01-Installation-Cluster/scripts/launch-bootstrap.sh | bash -s -- --destroy
```

La première commande supprime les 3 nœuds du cluster (Terraform), leur Elastic IP et leur groupe de sécurité. La seconde résilie `bootstrap` et supprime `bootstrap-sg`. Ne les inversez pas : l'état Terraform du cluster est sur le disque de `bootstrap` (Atelier 01, exercice 2, étape 8).
