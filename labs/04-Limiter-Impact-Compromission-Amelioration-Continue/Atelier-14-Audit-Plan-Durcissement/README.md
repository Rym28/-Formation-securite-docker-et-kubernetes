# Atelier 14 — Fil rouge final : construire le plan de durcissement d'un contexte existant

> **Module 5** · **Objectifs 2 et 4 (réemploi de 1 et 3)** · **Jour 3** · **≈ 85 min, dont 10 facultatives** · 🎯 **Atelier fil rouge final**

**À la fin, tu sauras :**

- mesurer l'écart du cluster au CIS Kubernetes Benchmark (kube-bench), corriger des findings et documenter une exception ;
- auditer un conteneur et le démon Docker (Docker Bench), et comparer par un scanner un chart d'origine et sa version durcie ;
- auditer en autonomie un contexte existant, construire son **plan de durcissement par étapes** et sa feuille de route, puis appliquer et prouver la phase 1.

**La règle :** un audit qui n'est pas programmé finit par ne plus être fait, et une mesure sans vérification observable n'est pas terminée.

**Le scénario.** La direction de l'Université Horizon pose deux questions : **« Où en est-on par rapport aux référentiels ? »** et **« Que fait-on, dans quel ordre, et comment saura-t-on que ça tient ? »**. Tu audites d'abord le cluster, Docker, le chart et les images. Puis tu transformes tout ce que tu as appris depuis le premier jour en un plan, appliqué à **`campus-legacy`** : une instance du portail héritée d'un ancien prestataire, jamais revue.

**Livrable fil rouge final :** `~/campus-app/securite/PLAN-DURCISSEMENT.md`, et la phase 1 appliquée à `campus-legacy`.

> **🖥️ Où taper les commandes ?**
> Sur **ton poste**, le cluster étant piloté à distance. Reste dans le **dossier de l'atelier** ; les fichiers sont dans `~/campus-app`. Quand une commande diffère, elle est donnée en deux variantes. Réponds aux questions dans `~/campus-app/securite/notes-atelier.md`.

---

## Étape 0 — Préparer l'environnement (≈ 10 min)

Le starter recrée l'état de fin d'atelier 13 (durci, épinglé par digest, scanné) et le contexte existant `campus-legacy`. Il **reprend** tes `RISQUES.md` (atelier 01), `PRIORISATION-CVE.md` (atelier 13) et `PLAN-DURCISSEMENT.md` ; à défaut, il installe une liste de risques minimale, une fiche vierge et le gabarit du plan. Il installe Trivy et construit l'image **Docker Bench 1.6.0**.

**Windows (PowerShell)**

```powershell
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
$env:KUBECONFIG = "$PWD\labs\00-Installation-Cluster\terraform\kubeconfig.yaml"
# Aller dans le dossier de l'atelier
cd "labs\04-Limiter-Impact-Compromission-Amelioration-Continue\Atelier-14-Audit-Plan-Durcissement"
# Vérifier les outils, installer Trivy et Docker Bench
.\scripts\starter\01-installer-prerequis.ps1
# Recréer campus, campus-legacy, et scanner les images (6 à 9 min)
.\scripts\starter\02-preparer-environnement.ps1
# Charger $NODE_IP, $FORMATION, campus_pf et les outils du Module 5
. .\scripts\starter\env.ps1
```

**Linux / macOS (Bash)**

```bash
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
export KUBECONFIG=$PWD/labs/00-Installation-Cluster/terraform/kubeconfig.yaml
# Aller dans le dossier de l'atelier
cd "labs/04-Limiter-Impact-Compromission-Amelioration-Continue/Atelier-14-Audit-Plan-Durcissement"
# Vérifier les outils, installer Trivy et Docker Bench
bash scripts/starter/01-installer-prerequis.sh
# Recréer campus, campus-legacy, et scanner les images (6 à 9 min)
bash scripts/starter/02-preparer-environnement.sh
# Charger $NODE_IP, $FORMATION, campus_pf et les outils du Module 5
source scripts/starter/env.sh
```

**Résultat attendu :** les indicateurs de départ de `campus-legacy` (`pods_root=3`, `netpol=0`…), les compteurs de CVE par image, puis `images épinglées par digest : 3/3 ; NetworkPolicies : 6 ; campus-legacy : 3/3 Deployments disponibles` et `==> Environnement prêt pour l'atelier 14`.

**Pendant le déploiement**, ouvre dans **VS Code** :

- `labs/_commun/module5.ps1` (ou `.sh`), partie « Atelier 14 » : les **outils** d'audit ;
- `~/campus-app/securite/RISQUES.md` : le point de départ du plan ;
- `~/campus-app/securite/module5/PRIORISATION-CVE.md` : complète-la si elle est vierge, dès que `cve-avant.txt` est affiché.

> **❓ À toi de répondre** (avant de commencer)
> 1. Que font `kube_bench` et `bench_conteneur` ? Où rangent-elles leurs rapports ?
> 2. `comparer_charts` lance deux fois `trivy config`. Qu'est-ce qui change entre les deux appels ?

---

## Exercice 1 — Auditer le cluster avec kube-bench (≈ 15 min)

### Étape 1 — Programmer kube-bench et lancer un premier benchmark CIS

kube-bench lit la configuration de l'hôte (`/etc/kubernetes`, processus) : il a besoin de `hostPID` et de montages `hostPath`. Il tourne donc dans un namespace **dédié**, avec une exception PSA documentée.

Ouvre `~/campus-app/securite/module5/kube-bench-cronjob.yaml` dans VS Code.

> **❓ À toi de répondre**
> 1. Quand le CronJob se déclenche-t-il, et combien de rapports garde-t-il ?
> 2. Sur quel nœud tourne le pod, et grâce à quels deux champs ?
> 3. Pourquoi tous les montages `hostPath` sont-ils en `readOnly: true` ?

Applique-le, puis déclenche une exécution immédiate :

```bash
# Valider côté client, puis créer le namespace audit et le CronJob
kubectl apply --dry-run=client -f $HOME/campus-app/securite/module5/kube-bench-cronjob.yaml
kubectl apply -f $HOME/campus-app/securite/module5/kube-bench-cronjob.yaml
kubectl get cronjob -n audit
# Lancer un job depuis le CronJob et afficher le résumé (rapport : kube-bench-avant.txt)
kube_bench avant
# Lister les contrôles en échec
fails_kube_bench avant
```

**Résultat attendu :** un résumé `N checks PASS / N checks FAIL / N checks WARN / N checks INFO`, et une dizaine de FAIL : profilage activé, absence de journaux d'audit, propriété du répertoire etcd…

> **💡** kube-bench v0.8.0 embarque le benchmark `cis-1.9` (Kubernetes 1.27 à 1.29), le plus proche du cluster 1.30 : le CronJob le force avec `--benchmark`.

> **❓ À toi de répondre**
> 1. Qu'est-ce que le CIS Kubernetes Benchmark ?
>    - A) Un outil de la CNCF qui mesure les performances du cluster
>    - B) Un ensemble de recommandations de sécurité publié par le Center for Internet Security, vérifiable automatiquement
>    - C) Une obligation légale européenne pour les clusters de production
> 2. Le namespace `audit` est en `privileged`. Pourquoi est-ce acceptable ici, et à quelles conditions ?

<details>
<summary><strong>💡 Indice : le job n'aboutit pas</strong></summary>

`kubectl describe pod -n audit -l job-name=kube-bench-avant` : si le pod ne trouve pas de nœud, vérifie le label `node-role.kubernetes.io/control-plane` (`kubectl get nodes --show-labels`).

</details>

### Étape 2 — Remédier deux findings et documenter une exception

Le profilage du scheduler et du controller-manager (contrôles `1.3.2` et `1.4.1`) expose `/debug/pprof` : il révèle l'état interne du processus et peut servir à un déni de service. Inutile en production.

```bash
# Option --profiling actuelle des deux composants
profilage
```

Ouvre un shell sur `k8s-control` (pod de débogage, comme à l'atelier 06) :

```bash
# Shell root sur k8s-control
kubectl debug node/k8s-control -it --profile=sysadmin --image=ubuntu:24.04 -- chroot /host bash
```

Dans ce shell, ajoute `--profiling=false` aux deux manifests. Ce sont des **static pods** : le kubelet redémarre le composant dès que le fichier change. Colle **tout le bloc** :

```bash
# Pour chaque composant : sauvegarde dans /root, puis ajout de l'option après la ligne « - <composant> »
for c in kube-scheduler kube-controller-manager; do
  cp /etc/kubernetes/manifests/$c.yaml /root/$c.yaml.avant-atelier14
  grep -q -- '--profiling=false' /etc/kubernetes/manifests/$c.yaml || sed -i "s/^\(\s*\)- $c\$/&\n\1- --profiling=false/" /etc/kubernetes/manifests/$c.yaml
  grep -n -e "- $c\$" -e profiling /etc/kubernetes/manifests/$c.yaml
done
# Quitter le shell du nœud
exit
```

> **⚠️ Ne sauvegarde jamais un manifest dans `/etc/kubernetes/manifests/`** : le kubelet lancerait chaque fichier du répertoire comme un pod. Les sauvegardes vont dans `/root/`.

Vérifie, relance l'audit et compare :

```bash
# Supprimer le pod de débogage terminé
kubectl delete pod -n default --field-selector status.phase==Succeeded
# Attendre le redémarrage des composants, puis vérifier l'option
sleep 45
profilage
# Nouveau rapport (kube-bench-apres.txt) : 1.3.2 et 1.4.1 passent en PASS, 2 FAIL de moins
kube_bench apres
fails_kube_bench apres
```

Classe ensuite les FAIL restants (ces lignes entrent dans ton plan) :

| Exemple de FAIL | Traitement |
| :--- | :--- |
| Propriété `etcd:etcd` du répertoire etcd (`1.1.12`) | **Exception** : kubeadm exécute etcd en root, sans utilisateur `etcd`. Contrôle compensatoire : permissions `700` sur `/var/lib/etcd` (`1.1.11`), vérifiées à chaque audit |
| Journaux d'audit de l'API server absents (`1.2.16` à `1.2.19`) | **Plan, moyen terme** : politique d'audit et collecte centralisée (atelier 10) |
| Autre FAIL de ton choix | À classer : corriger, planifier ou justifier |

> **❓ À toi de répondre**
> Qu'est-ce qui distingue une **exception** acceptée d'un FAIL simplement ignoré ?

<details>
<summary><strong>💡 Indice : le scheduler ne redémarre pas</strong></summary>

Une indentation cassée empêche le static pod de démarrer. Dans le shell du nœud : `crictl ps | grep scheduler`, puis restaure la sauvegarde (`cp /root/kube-scheduler.yaml.avant-atelier14 /etc/kubernetes/manifests/kube-scheduler.yaml`) et recommence.

</details>

---

## Exercice 2 — Auditer Docker, le chart et les images, et programmer les audits (≈ 20 min, dont 10 facultatives)

### Étape 1 — Auditer un conteneur avec Docker Bench (facultatif, ≈ 10 min)

> **Tu sautes cette étape ?** Note dans ton plan « audit Docker Bench à réaliser » (Phase 1).

Lance PostgreSQL sur ton Docker Desktop, comme on le fait souvent « pour tester » :

```bash
# VOLONTAIREMENT NON SÉCURISÉ — options d'exécution par défaut
docker run -d --name campus-pg-audit -e POSTGRES_USER=campus -e POSTGRES_PASSWORD=mot-de-passe-factice-module5 postgres:16-alpine
# Audit des options d'exécution du conteneur (section 5 du CIS Docker Benchmark)
bench_conteneur avant
```

**Résultat attendu :** une dizaine de WARN : mémoire et CPU non limités, système de fichiers racine en écriture, politique de redémarrage, `no-new-privileges`, HEALTHCHECK, limite de PIDs.

Relance le conteneur avec des options durcies :

**Windows (PowerShell)**

```powershell
# Supprimer le conteneur non sécurisé
docker rm -f campus-pg-audit
# Relancer avec limites, sans privilèges supplémentaires, 5 capabilities seulement, healthcheck
docker run -d --name campus-pg-audit `
  --memory 512m --cpus 0.5 --pids-limit 200 `
  --security-opt no-new-privileges:true `
  --cap-drop ALL --cap-add CHOWN --cap-add DAC_OVERRIDE --cap-add FOWNER --cap-add SETGID --cap-add SETUID `
  --health-cmd "pg_isready -U campus" --health-interval 10s `
  --restart on-failure:5 `
  -e POSTGRES_USER=campus -e POSTGRES_PASSWORD=mot-de-passe-factice-module5 `
  postgres:16-alpine
```

**Linux / macOS (Bash)**

```bash
# Supprimer le conteneur non sécurisé
docker rm -f campus-pg-audit
# Relancer avec limites, sans privilèges supplémentaires, 5 capabilities seulement, healthcheck
docker run -d --name campus-pg-audit \
  --memory 512m --cpus 0.5 --pids-limit 200 \
  --security-opt no-new-privileges:true \
  --cap-drop ALL --cap-add CHOWN --cap-add DAC_OVERRIDE --cap-add FOWNER --cap-add SETGID --cap-add SETUID \
  --health-cmd "pg_isready -U campus" --health-interval 10s \
  --restart on-failure:5 \
  -e POSTGRES_USER=campus -e POSTGRES_PASSWORD=mot-de-passe-factice-module5 \
  postgres:16-alpine
```

```bash
# Attendre le premier healthcheck, puis vérifier l'état (attendu : healthy)
sleep 15
docker ps --filter name=campus-pg-audit
# Nouvel audit : le nombre de WARN a nettement baissé
bench_conteneur apres
# WARN de la configuration du démon (icc, userns-remap, live-restore…) : ils iront dans le plan
bench_demon
```

> **❓ À toi de répondre**
> Quelles options de ce `docker run` durci retrouves-tu, sous un autre nom, dans le `securityContext` et les `resources` de tes pods ?

### Étape 2 — Revoir la configuration du chart et des images

```bash
# Échecs HIGH/CRITICAL : chart tel que livré, puis ton chart avec ses trois surcouches
comparer_charts
# Configuration de l'image backend : Dockerfile reconstitué et secrets dans les couches
trivy image --quiet --scanners secret --image-config-scanners misconfig,secret regaieg/campus:backend-1.0.0
```

**Résultat attendu :** le nombre d'échecs baisse fortement ; ceux qui restent sont à classer (corriger, planifier ou justifier). Pour l'image : un constat `DS-0002` (pas de `USER` non-root). Ton `securityContext` le compense ; la vraie correction (reconstruire l'image, atelier 02) reste à planifier.

> **❓ À toi de répondre**
> 1. Choisis un échec qui reste sur le chart durci : à corriger, à planifier ou à justifier ? Sur quel critère ?
> 2. Pourquoi analyser le chart **rendu avec tes surcouches**, et pas seulement `values.yaml` ?

### Étape 3 — Programmer la revue périodique des images

Le benchmark CIS est programmé (CronJob). Pour les images, un pipeline planifié rescanne chaque semaine les **mêmes digests** avec une base de CVE à jour.

Ouvre `~/campus-app/.github/workflows/audit-images-hebdo.yml` dans VS Code et remplace les trois `<digest>` par ceux de `~/campus-app/campus-chart/values-digests.yaml`.

> **❓ À toi de répondre**
> 1. Que fait ce workflow, quand, et dans quel cas échoue-t-il ?
> 2. Pourquoi automatiser les audits ?
>    - A) Les audits manuels sont trop longs
>    - B) Les configurations dérivent entre deux audits, et un audit qui dépend de la disponibilité de quelqu'un finit par ne plus être fait
>    - C) C'est exigé par toutes les certifications

---

## Exercice 3 — Atelier fil rouge en autonomie : auditer le contexte existant, planifier son durcissement et appliquer la phase 1 (≈ 40 min)

> **Ce que tu vas comprendre :** un plan crédible part de risques prouvés et de mesures chiffrées, ordonne les mesures dans le temps, et commence par des quick wins appliqués et vérifiés sur l'existant, sans casser le service.

> **Mode d'emploi :** cet exercice se fait **en autonomie** (seul·e ou en binôme). Tu reçois un **cahier des charges**, pas une suite de commandes. Les indices renvoient vers l'atelier où la notion a été pratiquée ; ils ne donnent pas la solution. Le script `verifier-plan` (`.ps1` ou `.sh`) te dit, exigence par exigence, si tu as réussi.

**Le contexte existant.** L'Université Horizon a récupéré d'un ancien prestataire une instance du portail, le namespace **`campus-legacy`**, déployée avec le chart **tel que livré** (release Helm `campus-legacy`) et jamais revue depuis. Le script de l'Étape 0 l'a recréée telle quelle :

| Élément | État hérité |
| :--- | :--- |
| Release `campus-legacy` | Chart d'origine (`$FORMATION/campus-app/campus-chart`), 1 réplica par composant, Ingress désactivé (l'hôte `campus.local` appartient à la release `campus`) |
| Pods | Aucun `securityContext`, ServiceAccount `default` avec token monté, images référencées par tag, mot de passe PostgreSQL par défaut |
| Namespace | Aucune étiquette Pod Security Admission, ni ResourceQuota, ni LimitRange, ni NetworkPolicy |
| RBAC | Un RoleBinding `prestataire-debug` laissé « temporairement » par l'ancien prestataire |
| Côté Docker | La pile `docker-compose.local.yml` d'origine (dans `$FORMATION/campus-app/`) sert toujours aux développeurs |

Tu dois **auditer** ce contexte, **construire son plan de durcissement par étapes** (`~/campus-app/securite/PLAN-DURCISSEMENT.md`) et **appliquer sa phase 1** (quick wins). Le namespace `campus`, lui, reste ta référence durcie : n'y touche pas.

### Étape 1 — Mesurer l'état de départ du contexte existant (≈ 5 min)

**Objectif :** établir le constat de départ avec des chiffres, avant toute correction.

Regarde ce qui tourne, puis lis les indicateurs de départ enregistrés par le script de préparation :

```bash
# Ce qui tourne dans campus-legacy
kubectl get deploy,pods,sa,rolebinding,networkpolicy -n campus-legacy
# Étiquettes du namespace (PSA ?)
kubectl get namespace campus-legacy --show-labels
# Indicateurs de départ enregistrés par le starter
cat $HOME/campus-app/securite/module5/legacy-avant.txt
# Droits du ServiceAccount default
kubectl auth can-i --list -n campus-legacy --as=system:serviceaccount:campus-legacy:default
```

Lance ensuite l'auto-évaluation sur le gabarit du plan, encore vide, et sur le contexte existant :

**Windows (PowerShell)**

```powershell
# Auto-évaluation : 14 exigences OK / KO, puis indicateurs avant / maintenant
.\scripts\verifier-plan.ps1
```

**Linux / macOS (Bash)**

```bash
# Auto-évaluation : 14 exigences OK / KO, puis indicateurs avant / maintenant
bash scripts/verifier-plan.sh
```

> Résultat attendu : `pods_root=3`, `pods_token=3`, `sa_avec_droits=1`, `netpol=0`, `psa_enforce=aucun`, `images_par_tag=3` ; le ServiceAccount `default` peut lire les Secrets et créer des pods. L'auto-évaluation affiche `1 OK, 13 KO` : seul E14 (le service fonctionne) est au vert. Le script lance un pod de test éphémère `verif-plan-…`, aussitôt supprimé.

Ajoute à ces mesures le nombre de FAIL kube-bench (exercice 1), les échecs `trivy config` du chart d'origine (exercice 2) et, si tu l'as faite, la mesure Docker Bench : ce sont les valeurs « Avant » de ton diagnostic.

> **❓ À toi de répondre**
> 1. Un attaquant qui exécute du code dans le backend de `campus-legacy` dispose du token du ServiceAccount `default`. Que peut-il faire avec, compte tenu du RoleBinding `prestataire-debug` et de l'absence de PSA ? Pourquoi est-ce le constat le plus grave du diagnostic ?
> 2. Parmi les risques de ton `RISQUES.md` du premier jour, lesquels sont visibles **tels quels** dans `campus-legacy` ? Donne la preuve (commande ou indicateur) de chacun.

### Étape 2 — Construire le plan selon le cahier des charges (≈ 15 min)

**Objectif :** compléter `~/campus-app/securite/PLAN-DURCISSEMENT.md` pour satisfaire les exigences E1 à E7, sans gabarit de réponse.

Le gabarit a été installé par l'Étape 0 (copie de secours : `~/campus-app/securite/module5/PLAN-DURCISSEMENT-gabarit.md`). Ses sections et ses colonnes sont celles que lit l'auto-évaluation : ne les renomme pas, ajoute des lignes.

| N° | Exigence (livrable `PLAN-DURCISSEMENT.md`) | Déjà pratiqué à |
| :--- | :--- | :--- |
| E1 | Le plan garde ses sections 0 à 5 et ses phases 1 à 3, et **aucun champ** du gabarit (`<…>`, `<AAAA-MM-JJ>`, `<à compléter>`) ne reste à compléter | Atelier 05, exercice 2 (gabarit de politique) |
| E2 | La section 1 donne un **diagnostic chiffré** : le résultat kube-bench et au moins 6 indicateurs, chacun avec sa valeur **avant** et **après phase 1** | Exercices 1 et 2 de cet atelier ; atelier 12, exercice 1 (rayon d'impact) |
| E3 | Chaque risque **R1, R2…** de ton `RISQUES.md` (atelier 01) a sa ligne en section 0, avec un statut et au moins une mesure (`P1-…`, `P2-…`, `C-…`) ou une exception | Atelier 01, exercice 3 |
| E4 | Au moins **12 mesures** : au moins 4 quick wins (Phase 1), 3 mesures à moyen terme (Phase 2) et 3 mesures continues (Phase 3) ; les **objectifs Dawan 1 à 4** apparaissent dans la colonne `Obj.` et le **volet Docker** (compose, hôte, démon) est couvert | Ateliers 02 à 05 (Docker), 08 (modèle RBAC/NetworkPolicies), 11 (chaîne de contrôle) |
| E5 | Chaque mesure a un **responsable**, une **échéance datée** (`AAAA-MM-JJ` ; une fréquence en Phase 3) et une **vérification observable** : une commande entre backquotes ou un KPI | Atelier 13, exercice 1 (`PRIORISATION-CVE.md` : décision et échéance) |
| E6 | Au moins **2 exceptions**, chacune avec sa raison, un contrôle compensatoire vérifiable, un responsable et une **date de revue à venir** | Exercice 1, étape 2 (exception etcd) ; atelier 05, exercice 2 (exceptions datées) |
| E7 | La feuille de route positionne la **maturité** (départ, après phase 1, cible : de 0 à 3), compte au moins **6 KPI** avec une valeur de départ, une valeur après phase 1, une cible chiffrée et une fréquence, et un **rythme de revue** complet (4 lignes) | Exercice 2, étape 3 (audits programmés) |

Consignes de fond (non vérifiables par un script, mais relues en binôme à l'exercice 4) :
- applique les principes de la section 2 : un contrôle bloquant (PSA `restricted` en enforce, Gatekeeper `deny`, scan `--exit-code 1`) n'arrive **jamais avant** la correction des workloads qu'il bloquerait ;
- une mesure qui demande de reconstruire une image, de migrer des données ou de changer un processus d'équipe n'est pas un quick win ;
- reporte en Phase 1 ce que tu vas appliquer à l'étape 3 : tu y reviendras pour passer le statut à « fait » et remplir les colonnes « Après phase 1 ».

<details>
<summary><strong>💡 Indice : E3 — mon <code>RISQUES.md</code> n'a pas la même numérotation</strong></summary>

Garde **ta** numérotation : le script lit les identifiants de la première colonne de ton `RISQUES.md` (les lignes laissées vides sont ignorées). Ajoute à la suite les risques Kubernetes que tu avais rangés dans sa section « Risques qui relèvent de Kubernetes ». Si tu n'avais pas de `RISQUES.md`, le script de l'Étape 0 a installé la liste minimale R1 à R10.

</details>

<details>
<summary><strong>💡 Indice : E4 — je n'arrive pas à 12 mesures</strong></summary>

Parcours tes livrables dans l'ordre de la formation : `RISQUES.md` (risques Docker), `POLITIQUE-ANALYSE-IMAGES.md` (seuils de scan, registre), `MODELE-RBAC-NETPOL.md` (rôles d'équipe, flux, admission), `CHAINE-CONTROLE.md` (analyse statique, audit logs, Falco), `PRIORISATION-CVE.md` (correctifs datés), et les FAIL / WARN des exercices 1 et 2. Pense aussi à ce qui n'a été que constaté : StatefulSet + PVC et sauvegarde de PostgreSQL, image backend reconstruite avec `USER`, démon Docker (`userns-remap`, `live-restore`), journaux d'audit de l'API server.

</details>

<details>
<summary><strong>💡 Indice : E6 et E7 — quelles exceptions, quels KPI ?</strong></summary>

- Exceptions : relis l'exercice 1 (le FAIL etcd, le namespace `audit` en `privileged`) et ce que la phase 1 ne peut pas corriger sur `campus-legacy` (ce qui attend une reconstruction d'image ou une migration). Une exception sans contrôle compensatoire vérifiable est un FAIL ignoré.
- KPI : les indicateurs de `verifier-plan.sh --indicateurs` sont déjà des KPI mesurables ; ajoute ceux des audits programmés (FAIL kube-bench, CVE corrigeables, échecs `trivy config`, WARN Docker Bench).

</details>

### Étape 3 — Appliquer la phase 1 au contexte existant (≈ 15 min)

**Objectif :** appliquer les quick wins de ton plan à `campus-legacy` pour satisfaire les exigences E8 à E14, sans commande fournie.

| N° | Exigence (namespace `campus-legacy`) | Déjà pratiqué à |
| :--- | :--- | :--- |
| E8 | Pod Security Admission au moins **`baseline` en enforce** (et `restricted` en warn/audit) | Atelier 07, exercice 1 ; atelier 12, exercice 2 |
| E9 | **Aucun conteneur ne peut tourner en root** : `runAsNonRoot: true` effectif, UID différent de 0 | Atelier 07, exercice 2 |
| E10 | Chaque pod a un **ServiceAccount dédié**, aucun **token** n'est monté, et aucun ServiceAccount du namespace ne peut lire les Secrets ni créer de pods | Atelier 06, exercice 3 ; atelier 12, exercice 2 |
| E11 | Réseau en **refus par défaut** (Ingress + Egress) : un pod quelconque du namespace ne joint plus le backend, et le backend ne joint plus Internet | Atelier 07, exercice 3 |
| E12 | Toutes les images sont **épinglées par digest** | Atelier 13, exercice 2 |
| E13 | `requests` et `limits` sur chaque conteneur, **ResourceQuota** (au moins 30 Secrets) et **LimitRange** posés | Atelier 12, exercice 2 |
| E14 | Le **service est toujours rendu** : les 3 Deployments sont disponibles et le frontend obtient `UP` du backend | Atelier 13, exercice 2 (mise à jour sans coupure) |

Contraintes :
- pas de reconstruction d'image ni de migration de données (ce sont des mesures de phase 2) ;
- la release reste gérée par **Helm** : pas de `kubectl edit` ou `kubectl patch` sur les Deployments, que la prochaine mise à jour Helm effacerait ;
- l'Ingress de `campus-legacy` reste **désactivé** ;
- l'ordre compte : corrige les workloads **avant** de poser le contrôle qui les bloquerait.

Garde une trace de ce que tu appliques (fichiers et commandes) dans `~/campus-app/securite/module5/legacy/` : c'est la preuve qui accompagne ta Phase 1.

<details>
<summary><strong>💡 Indice : E9 et E10 — le chart d'origine ne sait pas poser de <code>securityContext</code></strong></summary>

Les templates d'origine n'ont ni `securityContext` ni `serviceAccountName`. Ton chart de travail `~/campus-app/campus-chart` (installé à l'Étape 0) a des templates **paramétrables** (atelier 12) et des surcouches déjà validées sur `campus` (`values-securise.yaml`, `values-digests.yaml`) : une mise à jour de la release `campus-legacy` à partir de ce chart, avec une petite surcouche propre à `campus-legacy` (Ingress, réplicas), réutilise ce travail. Les ServiceAccounts nommés dans `values-securise.yaml` doivent exister dans `campus-legacy` : regarde dans quel namespace `~/campus-app/securite/serviceaccounts.yaml` les crée.

</details>

<details>
<summary><strong>💡 Indice : E10 reste KO alors que les pods ont un ServiceAccount dédié</strong></summary>

Le script teste **tous** les ServiceAccounts du namespace, y compris `default`, avec `kubectl auth can-i … --as=system:serviceaccount:campus-legacy:<nom>`. Un droit hérité ne disparaît pas parce que plus aucun pod n'utilise le compte : retrouve qui le donne (atelier 06, exercice 3) et pose-toi la question de l'**automontage** du token sur le compte `default`.

</details>

<details>
<summary><strong>💡 Indice : E11 et E13 — réutiliser les manifests du namespace <code>campus</code></strong></summary>

`~/campus-app/securite/netpol-campus.yaml` (atelier 07) et `~/campus-app/securite/module5/namespace-campus.yaml` (atelier 12) sont écrits pour le namespace `campus`. Copie-les dans `securite/module5/legacy/` et adapte le champ `namespace:` avant de les appliquer ; relis aussi les sélecteurs (`podSelector`, `namespaceSelector`) pour vérifier qu'ils ont encore un sens dans `campus-legacy`.

</details>

<details>
<summary><strong>💡 Indice : E14 est KO après la mise à jour</strong></summary>

- Un Deployment indisponible : `kubectl get pods -n campus-legacy` puis `kubectl describe` du pod en échec. Un `exceeded quota` signale un quota posé trop serré ; un `violates PodSecurity` signale un niveau PSA posé trop tôt.
- Le backend répond mais pas le frontend, ou inversement : PostgreSQL vient de repartir sur un `emptyDir` vierge (atelier 07) ; relance le backend pour qu'il se reconnecte et recrée ses données, puis vérifie les NetworkPolicies des trois flux métier.

</details>

### Étape 4 — Prouver la phase 1 par l'auto-évaluation et compléter le plan (≈ 5 min)

**Objectif :** obtenir 14 `OK`, comparer avant et après, et reporter les mesures dans le plan.

**Windows (PowerShell)**

```powershell
# Auto-évaluation : 14 exigences OK / KO, puis indicateurs avant / maintenant
.\scripts\verifier-plan.ps1
```

**Linux / macOS (Bash)**

```bash
# Auto-évaluation : 14 exigences OK / KO, puis indicateurs avant / maintenant
bash scripts/verifier-plan.sh
```

> Résultat attendu : `14 OK, 0 KO` et `Tous les voyants sont au vert` ; le tableau final compare chaque indicateur à sa valeur de départ (`securite/module5/legacy-avant.txt`) : 3 → 0 pour les pods root, les tokens montés et les images par tag, 1 → 0 pour les ServiceAccounts à droits, `aucun` → `baseline` pour PSA.

Reporte les valeurs « Maintenant » dans la colonne « Après phase 1 » des sections 1 et 5.2, passe le statut des mesures appliquées à « fait » (section 0 et Phase 1), puis relance le script jusqu'à ce qu'E1 à E7 restent au vert. Pour contrôler uniquement le livrable : l'option `--plan-seulement` du script.

> **❓ À toi de répondre**
> 1. Parmi les 14 exigences, lesquelles prouvent un **état** (une configuration lue dans l'API) et lesquelles prouvent un **comportement** (un test réel) ? Pourquoi les secondes sont-elles indispensables pour un quick win réseau ?
> 2. Ta phase 1 laisse le mot de passe PostgreSQL lisible par le backend et la base sur `emptyDir`. Comment l'as-tu traité dans le plan : mesure de phase 2, exception, ou les deux ? Justifie.
> 3. Quel KPI de ta feuille de route se dégraderait le premier si plus personne ne regardait le rapport kube-bench du lundi ? Comment le rendrais-tu visible sans dépendre d'une personne ?

---

## Exercice 4 — Faire relire son plan en binôme (≈ 5 min)

> **Ce que tu vas comprendre :** un script vérifie qu'un plan est complet ; seul un relecteur vérifie qu'il est exécutable par quelqu'un d'autre que son auteur.

### Étape 1 — Relire le plan d'un·e autre stagiaire

**Objectif :** vérifier ce que l'auto-évaluation ne voit pas.

Échange ton `PLAN-DURCISSEMENT.md` avec un·e autre stagiaire (ou relis-le à froid) et réponds par oui ou non :

1. Une mesure bloquante (PSA `restricted` en enforce, Gatekeeper `deny`, scan `--exit-code 1`) arrive-t-elle avant la correction des workloads qu'elle bloquerait ?
2. Chaque vérification peut-elle être exécutée telle quelle, par quelqu'un qui n'a pas suivi la formation ?
3. Une mesure de Phase 1 demande-t-elle en réalité une reconstruction d'image ou une migration ?
4. La mise à jour de PostgreSQL est-elle rendue possible **sans perte de données** avant d'être planifiée régulièrement ?
5. Les cibles des KPI sont-elles atteignables à l'horizon de la cible de maturité ?

Corrige ton plan d'après la relecture, puis relance l'option `--plan-seulement` du script.

> **❓ À toi de répondre**
> 1. Dans quelle phase as-tu placé le passage de `campus-legacy` en PSA `restricted` **enforce** ? Qu'est-ce qui pourrait encore le faire échouer ?
> 2. Quelle remarque de ton binôme a le plus changé ton plan, et pourquoi ne l'avais-tu pas vue seul·e ?

---


---

## Et pour la suite ?

C'est le dernier atelier de la formation. Tous tes livrables restent dans `~/campus-app/securite/` (et dans les sauvegardes `~/campus-app.sauvegarde-*`). Ton `PLAN-DURCISSEMENT.md` relie la liste de risques du premier jour aux mesures, aux vérifications et aux KPI qui diront, dans six mois, si campus-app est réellement mieux protégé. Rejoue `verifier-plan` à chaque revue mensuelle.

## Pour aller plus loin (hors programme)

- **Nœuds dédiés aux données :** un taint sur un worker réservé à PostgreSQL ; un pod web compromis ne partage plus le noyau de la base.
- **Trivy Operator :** scans de vulnérabilités et de configuration en continu dans le cluster.
- **Descheduler :** rééquilibre automatiquement les pods après un `uncordon`.
- **Velero :** sauvegarde et restauration testées, prérequis d'une mise à jour sereine de PostgreSQL.
- **Cosign et SBOM :** vérifier à l'admission que l'image épinglée vient bien de ta chaîne de build.

---

## Points clés

- Un FAIL de benchmark se corrige ou se justifie avec un contrôle compensatoire ; un audit qui n'est pas programmé finit par ne plus être fait.
- L'audit couvre le cluster (kube-bench), Docker (Docker Bench), la configuration du chart et celle des images (`trivy config`, `trivy image`) : chacun voit des dérives que les autres ne voient pas.
- Un namespace est un classement, pas une frontière : l'isolation vient de la combinaison NetworkPolicy *default deny*, ServiceAccount sans token, `securityContext` et quotas.
- Un plan crédible part des risques prouvés, est ordonné (quick wins, moyen terme, continu), corrige les workloads avant d'imposer des contrôles bloquants, et rattache chaque mesure à une vérification et à un KPI.
- Un quick win n'est terminé que s'il est appliqué sur l'existant, sans couper le service, et prouvé par une mesure avant / après.

## Questions de réflexion

1. Après tes corrections, l'attaquant du backend peut encore lire le mot de passe PostgreSQL et joindre la base. Quelles mesures réduiraient cet impact, et dans quel ordre ?
2. La NetworkPolicy du frontend n'accepte le port 8080 que depuis Traefik. Pourquoi `campus_pf` fonctionne-t-il quand même ? Comment as-tu traité la sonde de maintenance de l'atelier 13 ?
3. Une CVE critique sans correctif est publiée pour l'image de base du backend. Que fais-tu dans les 24 heures, puis dans les 30 jours ?
4. kube-bench affiche un score correct, mais l'équipe applicative déploie chaque semaine de nouveaux charts. Quels KPI détecteraient une dégradation que le benchmark CIS ne voit pas ?

## Critères de validation

- [ ] `securite/module5/kube-bench-apres.txt` montre `[PASS]` pour `1.3.2` et `1.4.1`, et le CronJob `kube-bench-hebdo` existe dans le namespace `audit`.
- [ ] (Facultatif) `bench_conteneur apres` compte nettement moins de WARN que `bench_conteneur avant`, et `campus-pg-audit` était `healthy`.
- [ ] `comparer_charts` montre nettement moins d'échecs sur le chart durci que sur le chart d'origine.
- [ ] `.github/workflows/audit-images-hebdo.yml` référence les trois images épinglées par digest.
- [ ] `verifier-plan` a affiché `1 OK, 13 KO` avant la phase 1, puis `14 OK, 0 KO` après.
- [ ] Les fichiers de la phase 1 sont rangés dans `securite/module5/legacy/`, et `campus-legacy` est toujours gérée par Helm (`helm history campus-legacy -n campus-legacy`).
- [ ] Le plan a été relu en binôme et corrigé.

<details>
<summary><strong>Nettoyage de fin de formation</strong></summary>

**Windows (PowerShell)**

```powershell
# Supprimer les releases et les namespaces des ateliers 12 à 14
helm uninstall campus -n campus
helm uninstall campus-legacy -n campus-legacy
kubectl delete namespace campus campus-legacy autre-equipe audit --ignore-not-found
# Supprimer le conteneur et l'image Docker Bench du poste
docker rm -f campus-pg-audit
docker rmi formation/docker-bench-security:1.6.0
# Aucun nœud ne doit rester en SchedulingDisabled
kubectl get nodes
```

**Linux / macOS (Bash)**

```bash
# Supprimer les releases et les namespaces des ateliers 12 à 14
helm uninstall campus -n campus
helm uninstall campus-legacy -n campus-legacy
kubectl delete namespace campus campus-legacy autre-equipe audit --ignore-not-found
# Supprimer le conteneur et l'image Docker Bench du poste
docker rm -f campus-pg-audit
docker rmi formation/docker-bench-security:1.6.0
# Aucun nœud ne doit rester en SchedulingDisabled
kubectl get nodes
```

Conserve `~/campus-app` : ce sont tes livrables. L'option `--profiling=false` posée sur le control plane est un durcissement : laisse-la en place (sauvegardes d'origine dans `/root/*.avant-atelier14` sur `k8s-control`). Pense enfin à **arrêter le Learner Lab** (atelier 00).

</details>
