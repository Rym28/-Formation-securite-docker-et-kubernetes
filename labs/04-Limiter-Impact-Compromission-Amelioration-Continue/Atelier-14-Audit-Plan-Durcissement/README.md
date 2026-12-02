# Atelier 14 — Auditer le cluster, Docker, le chart et les images, et programmer les audits

**Objectifs pédagogiques**

- mesurer l'écart du cluster au CIS Kubernetes Benchmark (kube-bench), corriger des findings et documenter une exception ;
- auditer un conteneur et le démon Docker (Docker Bench), et comparer par un scanner un chart d'origine et sa version durcie ;
- programmer les audits (CronJob kube-bench, rescan hebdomadaire des images).

**La règle :** un audit qui n'est pas programmé finit par ne plus être fait, et un FAIL se corrige ou se justifie, jamais ne s'ignore.

**Le scénario.** La direction de l'Université Horizon demande : **« Où en est-on par rapport aux référentiels ? »**. Tu audites le cluster, Docker, le chart et les images, et tu programmes ces audits. Leurs résultats nourriront le plan de durcissement de l'atelier fil rouge du Module 5.

> **🖥️ Où taper les commandes ?**
> Sur **ton poste**, le cluster étant piloté à distance. Reste dans le **dossier de l'atelier** ; les fichiers sont dans `~/campus-app`. Quand une commande diffère, elle est donnée en deux variantes. Réponds aux questions dans `~/campus-app/securite/notes-atelier.md`.

---

## Étape 0 — Préparer l'environnement

Le starter recrée l'état de fin d'atelier 13 (durci, épinglé par digest, scanné). Il **reprend** ta `PRIORISATION-CVE.md` (atelier 13) ; à défaut, il installe une fiche vierge. Il installe Trivy et construit l'image **Docker Bench 1.6.0**.

**Windows (PowerShell)**

```powershell
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
$env:KUBECONFIG = "$PWD\labs\00-Installation-Cluster\terraform\kubeconfig.yaml"
# Aller dans le dossier de l'atelier
cd "labs\04-Limiter-Impact-Compromission-Amelioration-Continue\Atelier-14-Audit-Plan-Durcissement"
# Vérifier les outils, installer Trivy et Docker Bench
.\scripts\starter\01-installer-prerequis.ps1
# Recréer campus et scanner les images (5 à 8 min)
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
# Recréer campus et scanner les images (5 à 8 min)
bash scripts/starter/02-preparer-environnement.sh
# Charger $NODE_IP, $FORMATION, campus_pf et les outils du Module 5
source scripts/starter/env.sh
```

**Résultat attendu :** les compteurs de CVE par image, puis `images épinglées par digest : 3/3 ; NetworkPolicies : 6` et `==> Environnement prêt pour l'atelier 14`.

▶️ **À faire :** pendant le déploiement, ouvre dans **VS Code** :

- `labs/_commun/module5.ps1` (ou `.sh`), partie « Atelier 14 » : les **outils** d'audit ; repère ce que font `kube_bench`, `bench_conteneur` et `comparer_charts` ;
- `~/campus-app/securite/module5/PRIORISATION-CVE.md` : complète-la si elle est vierge, dès que `cve-avant.txt` est affiché.

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **🕵️ Enquête** *(étape 0)* — lis les outils d'audit avant de t'en servir.
> 1. Que font `kube_bench` et `bench_conteneur` ? Où rangent-elles leurs rapports ?
> 2. `comparer_charts` lance deux fois `trivy config`. Qu'est-ce qui change entre les deux appels ?

</details>

---

## Exercice 1 — Auditer le cluster avec kube-bench

### Étape 1 — Programmer kube-bench et lancer un premier benchmark CIS

kube-bench lit la configuration de l'hôte (`/etc/kubernetes`, processus) : il a besoin de `hostPID` et de montages `hostPath`. Il tourne donc dans un namespace **dédié**, avec une exception PSA documentée.

▶️ **À faire :** ouvre `~/campus-app/securite/module5/kube-bench-cronjob.yaml` dans VS Code et repère quand le CronJob se déclenche, sur quel nœud tourne son pod et comment sont montés les `hostPath`.

> **🔮 Ton pari** — sur ce cluster kubeadm installé avec les réglages par défaut, combien de contrôles CIS seront en FAIL ?

▶️ **À faire :** applique-le, puis déclenche une exécution immédiate, sans attendre la planification :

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

<details>
<summary>🔧 Ce que fait <code>kube_bench</code></summary>

```bash
# Supprimer un ancien job du même nom, puis en créer un à partir du CronJob kube-bench-hebdo
kubectl delete job kube-bench-avant -n audit --ignore-not-found
kubectl create job kube-bench-avant --from=cronjob/kube-bench-hebdo -n audit
# Attendre la fin du job (3 min au plus)
kubectl wait --for=condition=complete job/kube-bench-avant -n audit --timeout=180s
# Enregistrer le rapport dans securite/module5, puis afficher son résumé
kubectl logs -n audit job/kube-bench-avant > ~/campus-app/securite/module5/kube-bench-avant.txt
grep -A4 "== Summary total ==" ~/campus-app/securite/module5/kube-bench-avant.txt
```

</details>

<details>
<summary>🔧 Ce que fait <code>fails_kube_bench</code></summary>

```bash
# Lignes du rapport qui commencent par [FAIL]
grep "^\[FAIL\]" ~/campus-app/securite/module5/kube-bench-avant.txt
```

</details>

**Résultat attendu :** un résumé `N checks PASS / N checks FAIL / N checks WARN / N checks INFO`, et une vingtaine de FAIL (18 ou 19 selon l'installation du cluster) : profilage activé, absence de journaux d'audit, propriété du répertoire etcd…

> **💡** kube-bench v0.8.0 embarque le benchmark `cis-1.9` (Kubernetes 1.27 à 1.29), le plus proche du cluster 1.30 : le CronJob le force avec `--benchmark`.

> **⭐ 🎭 Dans la peau de l'attaquant** — le namespace `audit` est en `privileged` : une porte pour toi ? Pourquoi est-ce acceptable ici, et à quelles conditions ?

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

<details>
<summary>🔧 Ce que fait <code>profilage</code></summary>

```bash
# Pour chaque composant : la commande de son static pod, découpée en options, filtrée sur --profiling
# (rien d'affiché : option absente, le profilage est actif par défaut)
for c in kube-scheduler kube-controller-manager; do
  kubectl get pod -n kube-system -l component=$c -o jsonpath='{.items[0].spec.containers[0].command}' | tr ',[]"' '\n' | grep -e '^--profiling'
done
```

</details>

▶️ **À faire :** ouvre un shell sur `k8s-control` (pod de débogage, comme à l'atelier 06) :

```bash
# Shell root sur k8s-control
kubectl debug node/k8s-control -it --profile=sysadmin --image=ubuntu:24.04 -- chroot /host bash
```

▶️ **À faire :** dans ce shell, désactive le profilage en ajoutant `--profiling=false` aux deux manifests. Ce sont des **static pods** : le kubelet redémarre le composant dès que le fichier change. Colle **tout le bloc** :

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

▶️ **À faire :** vérifie que l'option est bien prise en compte, puis relance l'audit et compare :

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

▶️ **À faire :** classe ensuite les FAIL restants (ces lignes entrent dans ton plan) :

| Exemple de FAIL | Traitement |
| :--- | :--- |
| Propriété `etcd:etcd` du répertoire etcd (`1.1.12`) | **Exception** : kubeadm exécute etcd en root, sans utilisateur `etcd`. Contrôle compensatoire : permissions `700` sur `/var/lib/etcd` (`1.1.11`), vérifiées à chaque audit |
| Journaux d'audit de l'API server absents (`1.2.16` à `1.2.19`) | **Plan, moyen terme** : politique d'audit et collecte centralisée (atelier 10) |
| Autre FAIL de ton choix | À classer : corriger, planifier ou justifier |

> **⭐ ⚖️ Tu tranches** — qu'est-ce qui distingue une **exception** acceptée d'un FAIL simplement ignoré ?
> A) Rien, c'est une question de vocabulaire · B) l'exception a une raison, un contrôle compensatoire vérifiable, un responsable et une date de revue · C) l'exception est validée par kube-bench

<details>
<summary><strong>💡 Indice : le scheduler ne redémarre pas</strong></summary>

Une indentation cassée empêche le static pod de démarrer. Dans le shell du nœud : `crictl ps | grep scheduler`, puis restaure la sauvegarde (`cp /root/kube-scheduler.yaml.avant-atelier14 /etc/kubernetes/manifests/kube-scheduler.yaml`) et recommence.

</details>

<details>
<summary>💬 Pour aller plus loin : 2 questions d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)*
> 1. Quand le CronJob se déclenche-t-il, et combien de rapports garde-t-il ?
> 2. Sur quel nœud tourne le pod, et grâce à quels deux champs ?
> 3. Pourquoi tous les montages `hostPath` sont-ils en `readOnly: true` ?

> **⚖️ Tu tranches** *(étape 1)* — qu'est-ce que le CIS Kubernetes Benchmark ?
> A) Un outil de la CNCF qui mesure les performances du cluster · B) Un ensemble de recommandations de sécurité publié par le Center for Internet Security, vérifiable automatiquement · C) Une obligation légale européenne pour les clusters de production

</details>

---

## Exercice 2 — Auditer Docker, le chart et les images, et programmer les audits

### Étape 1 — Auditer un conteneur avec Docker Bench (facultatif)

> **Tu sautes cette étape ?** Note dans ton plan « audit Docker Bench à réaliser » (Phase 1).

▶️ **À faire :** lance PostgreSQL sur ton Docker Desktop, comme on le fait souvent « pour tester », puis audite-le :

```bash
# VOLONTAIREMENT NON SÉCURISÉ — options d'exécution par défaut
docker run -d --name campus-pg-audit -e POSTGRES_USER=campus -e POSTGRES_PASSWORD=mot-de-passe-factice-module5 postgres:16-alpine
# Audit des options d'exécution du conteneur (section 5 du CIS Docker Benchmark)
bench_conteneur avant
```

<details>
<summary>🔧 Ce que fait <code>bench_conteneur</code></summary>

```bash
# Repartir d'un journal vide (Docker Bench ajoute à la fin d'un journal existant)
rm -f ~/campus-app/securite/module5/docker-bench-avant.log
# Docker Bench 1.6.0, avec accès en lecture à l'hôte Docker : section container_runtime (5) sur campus-pg-audit,
# journal écrit dans securite/module5/docker-bench-avant.log
docker run --rm --net host --pid host --userns host --cap-add audit_control -v /var/run/docker.sock:/var/run/docker.sock:ro -v /etc:/etc:ro -v "$HOME/campus-app/securite/module5:/sortie" formation/docker-bench-security:1.6.0 -c container_runtime -i campus-pg-audit -l /sortie/docker-bench-avant.log
# Retirer les couleurs, garder les contrôles en WARN et les compter
sed 's/\x1b\[[0-9;]*m//g' ~/campus-app/securite/module5/docker-bench-avant.log | grep -E '^\[WARN\] [0-9]' | wc -l
```

</details>

**Résultat attendu :** une dizaine de WARN : mémoire et CPU non limités, système de fichiers racine en écriture, politique de redémarrage, `no-new-privileges`, HEALTHCHECK, limite de PIDs.

▶️ **À faire :** relance le conteneur avec des options durcies :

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

<details>
<summary>🔧 Ce que fait <code>bench_demon</code></summary>

```bash
# Docker Bench, section docker_daemon_configuration (2), couleurs retirées, seulement les contrôles en WARN
docker run --rm --net host --pid host --userns host --cap-add audit_control -v /var/run/docker.sock:/var/run/docker.sock:ro -v /etc:/etc:ro formation/docker-bench-security:1.6.0 -c docker_daemon_configuration | sed 's/\x1b\[[0-9;]*m//g' | grep -E '^\[WARN\] [0-9]'
```

</details>

### Étape 2 — Revoir la configuration du chart et des images

```bash
# Échecs HIGH/CRITICAL : chart tel que livré, puis ton chart avec ses trois surcouches
comparer_charts
# Configuration de l'image backend : Dockerfile reconstitué et secrets dans les couches
trivy image --quiet --scanners secret --image-config-scanners misconfig,secret regaieg/campus:backend-1.0.0
```

<details>
<summary>🔧 Ce que fait <code>comparer_charts</code></summary>

```bash
# Chart d'origine (livré dans le dépôt de formation) : nombre d'échecs HIGH/CRITICAL de trivy config
trivy config --quiet --severity HIGH,CRITICAL --format json "$FORMATION/campus-app/campus-chart" | jq '[.Results[]?.Misconfigurations[]? | select(.Status=="FAIL")] | length'
# Ton chart, rendu avec ses trois surcouches : même comptage (la fonction liste ensuite les échecs restants)
trivy config --quiet --severity HIGH,CRITICAL --format json --helm-values ~/campus-app/campus-chart/values-securise.yaml --helm-values ~/campus-app/campus-chart/values-resilience.yaml --helm-values ~/campus-app/campus-chart/values-digests.yaml ~/campus-app/campus-chart | jq '[.Results[]?.Misconfigurations[]? | select(.Status=="FAIL")] | length'
```

</details>

**Résultat attendu :** le nombre d'échecs baisse fortement ; ceux qui restent sont à classer (corriger, planifier ou justifier). Pour l'image : un constat `DS-0002` (pas de `USER` non-root). Ton `securityContext` le compense ; la vraie correction (reconstruire l'image, atelier 02) reste à planifier.

> **⭐ 💥 Et si… tu n'analysais que `values.yaml` ?** Pourquoi analyser le chart **rendu avec tes surcouches** ?

### Étape 3 — Programmer la revue périodique des images

Le benchmark CIS est programmé (CronJob). Pour les images, un pipeline planifié rescanne chaque semaine les **mêmes digests** avec une base de CVE à jour.

▶️ **À faire :** ouvre `~/campus-app/.github/workflows/audit-images-hebdo.yml` dans VS Code et remplace les trois `<digest>` par ceux de `~/campus-app/campus-chart/values-digests.yaml`.

> **⭐ ⚖️ Tu tranches** — pourquoi automatiser les audits ?
> A) Les audits manuels sont trop longs · B) Les configurations dérivent entre deux audits, et un audit qui dépend de la disponibilité de quelqu'un finit par ne plus être fait · C) C'est exigé par toutes les certifications

<details>
<summary>💬 Pour aller plus loin : 3 questions d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)* — quelles options de ce `docker run` durci retrouves-tu, sous un autre nom, dans le `securityContext` et les `resources` de tes pods ?

> **🕵️ Enquête** *(étape 2)* — choisis dans la sortie un échec qui reste sur le chart durci : à corriger, à planifier ou à justifier ? Sur quel critère ?

> **🕵️ Enquête** *(étape 3)* — que fait ce workflow, quand, et dans quel cas échoue-t-il ?

</details>

---

## Points clés

- Un FAIL de benchmark se corrige ou se justifie avec un contrôle compensatoire ; un audit qui n'est pas programmé finit par ne plus être fait.
- L'audit couvre le cluster (kube-bench), Docker (Docker Bench), la configuration du chart et celle des images (`trivy config`, `trivy image`) : chacun voit des dérives que les autres ne voient pas.
- Un namespace est un classement, pas une frontière : l'isolation vient de la combinaison NetworkPolicy *default deny*, ServiceAccount sans token, `securityContext` et quotas.

## Critères de validation

- [ ] `securite/module5/kube-bench-apres.txt` montre `[PASS]` pour `1.3.2` et `1.4.1`, et le CronJob `kube-bench-hebdo` existe dans le namespace `audit`.
- [ ] (Facultatif) `bench_conteneur apres` compte nettement moins de WARN que `bench_conteneur avant`, et `campus-pg-audit` était `healthy`.
- [ ] `comparer_charts` montre nettement moins d'échecs sur le chart durci que sur le chart d'origine.
- [ ] `.github/workflows/audit-images-hebdo.yml` référence les trois images épinglées par digest.

## Et après ?

Continue avec l'**[atelier fil rouge du Module 5](../Atelier-Fil-Rouge-Module-5-Plan-Durcissement/README.md)** : tu y construis en autonomie le plan de durcissement de `campus-legacy`, à partir des audits de cet atelier, et tu appliques sa phase 1. Ne nettoie rien : son starter reprend tes rapports d'audit et recrée l'état dont il a besoin.
