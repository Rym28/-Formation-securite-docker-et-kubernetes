# Atelier 13 — Auditer et construire le plan de durcissement

> **Module Dawan : 5 — Limiter l'impact d'une compromission et améliorer en continu** · **Objectifs visés : 2 et 4 (réemploi de 1 et 3 dans le plan final)** · **Jour 3** · **Durée : ≈ 75 min, dont 10 min facultatives** · 🎯 **Atelier fil rouge final de la formation**

## Objectifs pédagogiques

- Tu sauras **mesurer** l'écart d'un cluster kubeadm au CIS Kubernetes Benchmark avec kube-bench, **corriger** des findings et **documenter** une exception.
- Tu sauras **auditer** les options d'exécution d'un conteneur et la configuration du démon avec Docker Bench, puis **durcir** ce conteneur.
- Tu sauras **comparer** par un scanner la configuration d'un chart d'origine et de sa version durcie, et **programmer** les audits.
- Tu sauras **construire** un plan de durcissement par étapes pour un environnement Docker / Kubernetes existant, en partant des risques listés à l'atelier 01.
- Tu sauras **formaliser** une feuille de route d'amélioration continue mesurable (maturité, KPI, rythme de revue).

**La règle : un audit qui n'est pas programmé finit par ne plus être fait, et une mesure sans vérification observable n'est pas terminée.**

---

## Contexte métier

À l'atelier 11, tu as contenu la compromission de `campus-backend` ; à l'atelier 12, tu as donné une date de fermeture aux CVE et rendu les mises à jour sans coupure, en découvrant au passage que PostgreSQL perd ses données à chaque maintenance. Il reste deux questions que la direction de l'Université Horizon va te poser : **« Où en est-on par rapport aux référentiels ? »** et **« Que fait-on, dans quel ordre, et comment saura-t-on que ça tient ? »**. Tu vas d'abord auditer le cluster, l'hôte Docker, le chart et les images, puis transformer tout ce que tu as appris depuis le premier jour (la liste de risques `RISQUES.md` de l'atelier 01, la politique d'analyse d'images, le modèle RBAC/NetworkPolicies, la chaîne de contrôle, les constats des ateliers 11 et 12) en un **plan de durcissement par étapes** et une **feuille de route d'amélioration continue**.

**Livrable fil rouge final :** `~/campus-app/securite/PLAN-DURCISSEMENT.md` (plan par phases + feuille de route d'amélioration continue).

---

## Étape 0 — Préparer l'environnement (≈ 5 min)

**Objectif :** disposer de l'état de fin d'atelier 12 (durci, résilient, épinglé par digest, scanné), avec tous les nœuds disponibles.

Cet atelier est **indépendant** : son dossier `scripts/starter/` recrée son point de départ, que tu aies fait ou non les ateliers 11 et 12. Il réutilise tes livrables quand ils existent : ton `securite/RISQUES.md` de l'atelier 01 et ta fiche `securite/module5/PRIORISATION-CVE.md` de l'atelier 12 sont **conservés** ; à défaut, le starter fournit une liste de risques minimale et une fiche vierge.

| Fichier | Contenu |
| :--- | :--- |
| `scripts/starter/01-installer-prerequis.sh` | Vérifie les outils de base de bootstrap (`kubectl`, Helm, Docker, `curl`, `git`, Terraform, `ssh`), installe `jq`, `openssl`, `column` s'ils manquent, **Trivy 0.58.1** (empreinte SHA-256 vérifiée) et **Docker Bench for Security 1.6.0** dans `~/outils/docker-bench-security` (commit du tag vérifié). kube-bench, lui, tourne dans le cluster (image épinglée de l'exercice 1). |
| `scripts/starter/02-preparer-environnement.sh` | Installe dans `~/campus-app` le chart de fin d'atelier 12 avec ses trois surcouches, dont `values-digests.yaml` **régénéré** à partir des digests du registre, et les fichiers de sécurité (ton travail est d'abord sauvegardé dans `~/campus-app.sauvegarde-<date>`) ; **recrée** le namespace `campus` avec ses garde-fous, déploie la release épinglée, applique les 6 NetworkPolicies, déploie `autre-equipe` ; supprime le namespace `audit` et le conteneur `campus-pg-audit` d'un passage précédent ; remet en service tout nœud cordonné ; scanne les images exécutées avec Trivy (`/tmp/module5/cve-avant.txt`). |
| `scripts/starter/env.sh` | À **sourcer** : définit `FORMATION` (racine du dépôt, qui contient `campus-app/` **tel que livré**) et la fonction `ssh_control` (connexion SSH à `k8s-control`, exercice 1). |
| `scripts/starter/fichiers/campus-chart/` | Chart de fin d'atelier 11 (templates paramétrables, PDB, `values-securise.yaml`, `values-resilience.yaml`). |
| `scripts/starter/fichiers/securite/` | ServiceAccounts, NetworkPolicies, `RISQUES-minimal.md` (copié en `RISQUES.md` seulement si tu n'as pas le tien) et `module5/` : `pf.sh`, `rayon-impact.sh`, `namespace-campus.yaml`, `PRIORISATION-CVE.md` vierge. |

Place-toi dans le dossier de l'atelier, lance les deux scripts, puis charge les variables de l'atelier :

```bash
cd ~/formation/labs/04-Limiter-Impact-Compromission-Amelioration-Continue/Atelier-13-Audit-Plan-Durcissement
bash scripts/starter/01-installer-prerequis.sh
bash scripts/starter/02-preparer-environnement.sh
source scripts/starter/env.sh
```

Résultat attendu : le contenu de `values-digests.yaml` (trois références `@sha256:`), les compteurs de CVE par image, puis `images épinglées par digest : 3/3 ; NetworkPolicies : 6 ; nœuds cordonnés : 0` et `==> Environnement prêt pour l'atelier 13`.

> **💡 Nouveau terminal ?** `FORMATION` et `ssh_control` n'existent que dans le terminal où tu as sourcé `env.sh`. Dans un autre terminal, relance la commande `source` affichée par `env.sh` (chemin absolu).

**Pendant le déploiement et le scan** (5 à 8 minutes), ouvre `~/campus-app/securite/module5/PRIORISATION-CVE.md` : si elle est vierge, complète ses trois lignes (décision et échéance) dès que `/tmp/module5/cve-avant.txt` est affiché, en 5 minutes : le plan s'appuie dessus. Relis aussi ton `~/campus-app/securite/RISQUES.md` : c'est le point de départ de l'exercice 3.

<details>
<summary><strong>💡 Indice : le dépôt de formation n'est pas dans <code>~/formation</code></strong></summary>

Les scripts se repèrent eux-mêmes : seul le `cd` change. Retrouve le dossier de l'atelier avec `find ~ -maxdepth 6 -type d -name "Atelier-13-Audit-Plan-Durcissement" 2>/dev/null`, puis place-toi dedans.

</details>

<details>
<summary><strong>Repartir de zéro</strong></summary>

Supprime ce que l'atelier a créé, remets les nœuds en service, puis relance le script de préparation (il sauvegarde ta copie avant de la remplacer, et conserve `RISQUES.md` et `PRIORISATION-CVE.md`) :

```bash
pkill -f "port-forward -n campus svc/campus-frontend" 2>/dev/null
helm uninstall campus -n campus 2>/dev/null
kubectl delete namespace campus autre-equipe audit --ignore-not-found
docker rm -f campus-pg-audit 2>/dev/null
for n in $(kubectl get nodes -o name); do kubectl uncordon "$n"; done
rm -rf /tmp/module5
bash scripts/starter/02-preparer-environnement.sh
source scripts/starter/env.sh
```

</details>

---

## Exercice 1 — Auditer le cluster avec kube-bench (≈ 15 min)

> **Ce que tu vas comprendre :** un benchmark CIS transforme « le cluster est-il sûr ? » en une liste de contrôles vérifiables ; chaque FAIL se corrige ou se justifie, et l'audit doit tourner sans toi.

### Étape 1 — Programmer kube-bench et lancer un premier benchmark CIS

**Objectif :** mesurer l'écart du cluster au CIS Kubernetes Benchmark, avec un audit déjà planifié.

kube-bench lit la configuration de l'hôte (fichiers de `/etc/kubernetes`, processus) : il a besoin de `hostPID` et de montages `hostPath` en lecture seule. Il tourne donc dans un namespace **dédié**, avec une exception PSA documentée.

```bash
cat > ~/campus-app/securite/module5/kube-bench-cronjob.yaml << 'EOF'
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
kubectl apply --dry-run=client -f ~/campus-app/securite/module5/kube-bench-cronjob.yaml   # syntaxe (le namespace n'existe pas encore)
kubectl apply -f ~/campus-app/securite/module5/kube-bench-cronjob.yaml
kubectl apply --dry-run=server -f ~/campus-app/securite/module5/kube-bench-cronjob.yaml   # validation serveur : « unchanged »
kubectl get cronjob -n audit
```

> **💡 Version du benchmark.** kube-bench v0.8.0 embarque le benchmark `cis-1.9` (Kubernetes 1.27 à 1.29), le plus proche de ton cluster 1.30 : on le force avec `--benchmark` pour éviter l'échec de détection automatique. Quand tu mets à jour kube-bench, vérifie s'il propose un benchmark plus récent.

N'attends pas lundi : déclenche une exécution immédiate à partir du CronJob et enregistre le rapport.

```bash
kubectl create job kube-bench-avant --from=cronjob/kube-bench-hebdo -n audit
kubectl wait --for=condition=complete job/kube-bench-avant -n audit --timeout=180s
kubectl logs -n audit job/kube-bench-avant > /tmp/module5/kube-bench-avant.txt
grep -A4 "== Summary total ==" /tmp/module5/kube-bench-avant.txt
grep "^\[FAIL\]" /tmp/module5/kube-bench-avant.txt
```

Résultat attendu : un résumé `N checks PASS / N checks FAIL / N checks WARN / N checks INFO` et la liste des contrôles en échec (sur un kubeadm récent : une dizaine de FAIL, dont le profilage activé, l'absence de journaux d'audit et la propriété du répertoire etcd).

> **❓ À toi de répondre**
> 1. Qu'est-ce que le CIS Kubernetes Benchmark ?
>    - A) Un outil de la CNCF qui mesure les performances du cluster
>    - B) Un ensemble de recommandations de configuration de sécurité publié par le Center for Internet Security, vérifiable automatiquement
>    - C) Une obligation légale européenne pour les clusters de production
> 2. Le namespace `audit` est en `privileged`. Pourquoi est-ce acceptable ici, et à quelles conditions ?

<details>
<summary><strong>💡 Indice : le job reste en <code>Pending</code> ou n'aboutit pas</strong></summary>

- `kubectl describe pod -n audit -l job-name=kube-bench-avant` : si le pod ne trouve pas de nœud, vérifie le label `node-role.kubernetes.io/control-plane` du control plane (`kubectl get nodes --show-labels`).
- Si Gatekeeper refuse le pod (image ou ressources), ses contraintes ne sont pas en `dryrun` : relance `bash scripts/starter/02-preparer-environnement.sh`, qui les y passe.
- Pour la question 1, repense au Module 1 : c'est le même organisme qui publie le CIS Docker Benchmark utilisé à l'atelier 01.

</details>

### Étape 2 — Remédier deux findings et documenter une exception

**Objectif :** transformer un rapport d'audit en corrections vérifiées et en exceptions assumées.

1. Lis la remédiation proposée pour le profilage du scheduler et du controller-manager (contrôles `1.4.1` et `1.3.2` dans `cis-1.9` ; repère-les par leur libellé si la numérotation diffère) :

```bash
grep -E "^\[FAIL\] 1\.(3\.2|4\.1)" /tmp/module5/kube-bench-avant.txt
grep -A3 -E "^1\.(3\.2|4\.1) " /tmp/module5/kube-bench-avant.txt
```

> **Pourquoi :** le profilage expose sur ces composants des points de terminaison de diagnostic (`/debug/pprof`) qui révèlent l'état interne du processus et peuvent servir à un déni de service. Inutile en production.

2. Applique la remédiation sur `k8s-control`. Les manifests de `/etc/kubernetes/manifests/` sont des **static pods** : le kubelet redémarre le composant dès que le fichier change. Connecte-toi avec la fonction `ssh_control` de `env.sh` (elle trouve la clé `labsuser.pem` et l'adresse de `k8s-control`) :

```bash
ssh_control
```

Sur `k8s-control` :

```bash
for c in kube-scheduler kube-controller-manager; do
  sudo cp /etc/kubernetes/manifests/$c.yaml /root/$c.yaml.avant-atelier13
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
kubectl logs -n audit job/kube-bench-apres > /tmp/module5/kube-bench-apres.txt
grep -E "^\[(PASS|FAIL)\] 1\.(3\.2|4\.1)" /tmp/module5/kube-bench-apres.txt
grep -c "^\[FAIL\]" /tmp/module5/kube-bench-avant.txt /tmp/module5/kube-bench-apres.txt
```

Résultat attendu : `1.3.2` et `1.4.1` passent en `[PASS]` ; le nombre de FAIL baisse de 2.

5. Classe les FAIL restants. Certains ne se corrigent pas en 5 minutes, d'autres ne se corrigent pas du tout sur kubeadm :

| Exemple de FAIL | Traitement |
| :--- | :--- |
| Propriété `etcd:etcd` du répertoire de données etcd (`1.1.12`) | **Exception** : kubeadm exécute etcd en root, il n'existe pas d'utilisateur `etcd`. Contrôle compensatoire : permissions `700` sur `/var/lib/etcd` (contrôle `1.1.11`), vérifiées à chaque audit |
| Journaux d'audit de l'API server absents (`1.2.16` à `1.2.19`) | **Plan, moyen terme** : politique d'audit et collecte centralisée (Module 4, atelier 09) |
| Autre FAIL de ton choix | À classer : corriger, planifier ou justifier |

Note ces trois lignes : elles entrent dans ton plan à l'exercice 3.

> **❓ À toi de répondre**
> 1. Qu'est-ce qui distingue une **exception** acceptée d'un FAIL simplement ignoré ?

<details>
<summary><strong>💡 Indice : <code>ssh_control</code> échoue</strong></summary>

- `command not found` : source `env.sh` dans ce terminal (commande de l'Étape 0).
- `Clé labsuser.pem introuvable` : la clé est créée ou téléchargée à l'atelier 00 dans son dossier `terraform/` ; elle doit se trouver dans le dépôt ou sous ton répertoire personnel (6 niveaux au plus) : `find ~ -maxdepth 6 -name labsuser.pem`.

</details>

<details>
<summary><strong>💡 Indice : le scheduler ne redémarre pas après la modification</strong></summary>

Sur `k8s-control`, `sudo crictl ps | grep scheduler` et `sudo journalctl -u kubelet --since "5 min ago" | tail` : une indentation cassée dans le manifest empêche le static pod de démarrer. Restaure la sauvegarde (`sudo cp /root/kube-scheduler.yaml.avant-atelier13 /etc/kubernetes/manifests/kube-scheduler.yaml`) et recommence. Si le libellé `1.3.2` / `1.4.1` diffère dans ton rapport, cherche `profiling` : `grep -i profiling /tmp/module5/kube-bench-avant.txt`.

</details>

---

## Exercice 2 — Auditer l'hôte Docker, le chart et les images, et programmer les audits (≈ 20 min, dont 10 min facultatives)

> **Ce que tu vas comprendre :** l'audit ne s'arrête pas au cluster : l'hôte Docker, la configuration du chart et celle des images dérivent aussi, et chaque mesure doit être répétée sans dépendre de la mémoire de quelqu'un.

### Étape 1 — Auditer l'hôte Docker avec Docker Bench

**Objectif :** appliquer le CIS Docker Benchmark à un conteneur campus lancé avec les options par défaut, puis corriger.

> **Si le temps le permet (≈ 10 min).** Cette étape est facultative : elle reprend sur l'hôte Docker les options d'exécution vues à l'atelier 02. Si tu la sautes, passe à l'étape 2 et note dans ton plan « audit Docker Bench à réaliser » (mesure de Phase 1).

1. Lance PostgreSQL comme on le fait souvent « pour tester » :

```bash
# VOLONTAIREMENT NON SÉCURISÉ — démonstration : options d'exécution par défaut
docker run -d --name campus-pg-audit \
  -e POSTGRES_USER=campus -e POSTGRES_PASSWORD=mot-de-passe-factice-module5 \
  postgres:16-alpine
```

2. Docker Bench 1.6.0 a été installé en version épinglée par `01-installer-prerequis.sh`. Audite les options d'exécution de ce conteneur (section 5 du benchmark) :

```bash
cd ~/outils/docker-bench-security
sudo sh docker-bench-security.sh -c container_runtime -i campus-pg-audit -l /tmp/module5/docker-bench-avant.log >/dev/null
grep -E "\[WARN\]" /tmp/module5/docker-bench-avant.log
grep -c "\[WARN\]" /tmp/module5/docker-bench-avant.log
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
  -e POSTGRES_USER=campus -e POSTGRES_PASSWORD=mot-de-passe-factice-module5 \
  postgres:16-alpine
sleep 15; docker ps --filter name=campus-pg-audit --format '{{.Names}} {{.Status}}'
sudo sh docker-bench-security.sh -c container_runtime -i campus-pg-audit -l /tmp/module5/docker-bench-apres.log >/dev/null
grep -c "\[WARN\]" /tmp/module5/docker-bench-avant.log /tmp/module5/docker-bench-apres.log
cd ~
```

Résultat attendu : le conteneur est `Up … (healthy)` et le nombre de WARN a nettement baissé. PostgreSQL a besoin de 5 capabilities pour initialiser son répertoire et changer d'utilisateur : toutes les autres sont retirées.

4. Jette un œil à la configuration du démon (sans la modifier) : ses WARN (`icc`, `userns-remap`, `live-restore`, `no-new-privileges` par défaut) concernent tous les conteneurs de l'hôte et iront dans le plan.

```bash
sudo sh ~/outils/docker-bench-security/docker-bench-security.sh -c docker_daemon_configuration 2>/dev/null | grep -E "\[WARN\]"
```

> **❓ À toi de répondre**
> 1. Quelles options de ce `docker run` durci retrouves-tu, sous un autre nom, dans le `securityContext` et les `resources` de tes pods Kubernetes ?

### Étape 2 — Revoir la configuration du chart et des images

**Objectif :** mesurer par un scanner, et non à l'œil, l'écart entre le chart d'origine et ta version.

```bash
trivy config --quiet --severity HIGH,CRITICAL --format json $FORMATION/campus-app/campus-chart \
  | jq '[.Results[]?.Misconfigurations[]? | select(.Status=="FAIL")] | length' | xargs echo "Chart d'origine — échecs HIGH/CRITICAL :"
trivy config --quiet --severity HIGH,CRITICAL --format json \
  --helm-values ~/campus-app/campus-chart/values-securise.yaml \
  --helm-values ~/campus-app/campus-chart/values-resilience.yaml \
  --helm-values ~/campus-app/campus-chart/values-digests.yaml ~/campus-app/campus-chart \
  | jq '[.Results[]?.Misconfigurations[]? | select(.Status=="FAIL")] | length' | xargs echo "Chart durci     — échecs HIGH/CRITICAL :"
trivy config --quiet --severity HIGH,CRITICAL \
  --helm-values ~/campus-app/campus-chart/values-securise.yaml \
  --helm-values ~/campus-app/campus-chart/values-resilience.yaml \
  --helm-values ~/campus-app/campus-chart/values-digests.yaml \
  ~/campus-app/campus-chart | grep -E "^(HIGH|CRITICAL)|campus-" | head -15
```

Résultat attendu : le nombre d'échecs baisse fortement. Ceux qui restent sont à classer comme les FAIL de kube-bench (corriger, planifier ou justifier) : note-les pour le plan.

> **💡** `$FORMATION/campus-app/campus-chart` est le chart **tel que livré**, dans le dépôt de formation (variable définie par `env.sh`) ; `~/campus-app/campus-chart` est ta version durcie.

> **❓ À toi de répondre**
> 1. Choisis un échec qui reste sur le chart durci : est-il à corriger, à planifier ou à justifier ? Sur quel critère décides-tu ?
> 2. Pourquoi `trivy config` analyse-t-il le chart **rendu avec tes surcouches**, et pas seulement `values.yaml` ? Que manquerait une analyse du seul chart d'origine ?

Passe ensuite en revue la **configuration de l'image** backend (Dockerfile reconstitué à partir des métadonnées et recherche de secrets dans les couches) :

```bash
trivy image --quiet --scanners secret --image-config-scanners misconfig,secret regaieg/campus:backend-1.0.0
```

Résultat attendu : un constat `DS002` (image sans `USER` non-root) et l'absence de `HEALTHCHECK`. Ton `securityContext` compense le premier en Kubernetes ; la vraie correction, reconstruire l'image avec un utilisateur dédié (atelier 02), reste à planifier.

### Étape 3 — Programmer la revue périodique des images

**Objectif :** faire tourner le scan des images exécutées sans dépendre de la mémoire de quelqu'un.

Le benchmark CIS est déjà programmé (CronJob de l'exercice 1). Pour les images, un pipeline planifié suffit : il rescanne chaque semaine les **mêmes digests** avec une base de CVE à jour.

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
        # Reporte ici les références épinglées de campus-chart/values-digests.yaml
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

Remplace les trois références par celles, épinglées, de ton `values-digests.yaml` (format `dépôt:tag@sha256:…`). Tu n'as pas à pousser ce fichier pendant l'atelier ; s'il est poussé dans un dépôt GitHub, un échec du job devient une alerte hebdomadaire.

> **❓ À toi de répondre**
> 1. Pourquoi automatiser les audits ?
>    - A) Parce que les audits manuels sont trop longs
>    - B) Parce que les configurations dérivent entre deux audits manuels, et qu'un audit qui dépend de la disponibilité de quelqu'un finit par ne plus être fait
>    - C) Parce que c'est exigé par toutes les certifications

<details>
<summary><strong>💡 Indice : <code>trivy config</code> renvoie 0 pour les deux charts, ou une erreur de rendu</strong></summary>

- Vérifie que les trois fichiers `values-*.yaml` existent (`ls ~/campus-app/campus-chart/`) : un fichier absent fait échouer le rendu Helm.
- Rends le chart toi-même pour voir l'erreur : `helm template campus ~/campus-app/campus-chart -f ~/campus-app/campus-chart/values-securise.yaml -f ~/campus-app/campus-chart/values-resilience.yaml -f ~/campus-app/campus-chart/values-digests.yaml | head`.
- Pour la question, pense aux dérives silencieuses : un RoleBinding ajouté « temporairement », une image jamais reconstruite, un nœud réinstallé sans les correctifs CIS.

</details>

---

## Exercice 3 — Atelier fil rouge : construire un plan de durcissement par étapes (≈ 25 min)

> **Ce que tu vas comprendre :** un plan crédible part de risques prouvés, ordonne les mesures dans le temps et rattache chacune à une vérification observable.

**L'environnement existant** est campus-app **tel qu'il a été livré** : le `docker-compose.local.yml` et le chart Helm d'origine de `$FORMATION/campus-app/` (le dépôt de formation). Tu as durci une partie de l'image et de l'exécution Docker (ateliers 02 à 04), du cluster (ateliers 05 à 07), de la chaîne de contrôle (ateliers 08 à 10) et du déploiement Kubernetes (ateliers 11 et 12). Le plan doit maintenant couvrir **tout** l'environnement (Docker et Kubernetes), ordonner les mesures dans le temps et dire comment on saura qu'elles tiennent.

### Étape 1 — Rassembler les constats et mesurer l'état de départ

**Objectif :** partir de risques identifiés et de mesures chiffrées, pas d'impressions.

1. Reprends **ta liste de risques de l'atelier 01** : c'est le point de départ du plan. Chaque risque de ce fichier devra être traité par au moins une mesure du plan, ou figurer en exception justifiée.

```bash
cat ~/campus-app/securite/RISQUES.md 2>/dev/null || echo "Pas de RISQUES.md : pars du tableau minimal ci-dessous"
```

Garde **la numérotation de ton `RISQUES.md`** (R1, R2…) dans tout le plan, et ajoute à la suite les risques Kubernetes que tu avais rangés dans sa section « Risques qui relèvent de Kubernetes ». Si tu n'as pas ton fichier, le script de l'Étape 0 a installé ce tableau minimal comme `RISQUES.md` (source : `scripts/starter/fichiers/securite/RISQUES-minimal.md`) :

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

2. Ajoute les constats des ateliers 11 à 13 : risque résiduel de l'atelier 11 (mot de passe lisible, base joignable), fiche `PRIORISATION-CVE.md` (atelier 12), constat `emptyDir` de la montée de version PostgreSQL (atelier 12), FAIL et exception kube-bench (exercice 1), WARN démon de Docker Bench (si tu as fait l'étape facultative) et constats `trivy config` restants (exercice 2). Reprends aussi tes livrables intermédiaires : `POLITIQUE-ANALYSE-IMAGES.md` (atelier 04), `MODELE-RBAC-NETPOL.md` (atelier 07), `CHAINE-CONTROLE.md` (atelier 10).

```bash
ls ~/campus-app/securite/
```

3. Vérifie quelques faits côté Docker Compose :

```bash
grep -nE "image:|PASSWORD|\"[0-9]+:[0-9]+\"" $FORMATION/campus-app/docker-compose.local.yml
```

4. Mesure l'état de départ et l'état actuel avec les mêmes indicateurs, calculés sur les manifests rendus :

```bash
cat > ~/campus-app/securite/module5/kpi-manifests.sh << 'EOF'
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
helm template campus $FORMATION/campus-app/campus-chart -n campus --set ingress.enabled=false > /tmp/module5/rendu-origine.yaml
{ helm template campus ~/campus-app/campus-chart -n campus \
    -f ~/campus-app/campus-chart/values-securise.yaml \
    -f ~/campus-app/campus-chart/values-resilience.yaml \
    -f ~/campus-app/campus-chart/values-digests.yaml
  echo "---"; cat ~/campus-app/securite/module5/namespace-campus.yaml
  echo "---"; cat ~/campus-app/securite/netpol-campus.yaml; } > /tmp/module5/rendu-securise.yaml
bash ~/campus-app/securite/module5/kpi-manifests.sh /tmp/module5/rendu-origine.yaml
bash ~/campus-app/securite/module5/kpi-manifests.sh /tmp/module5/rendu-securise.yaml
```

Complète avec les mesures « vivantes » : nombre de CVE CRITICAL/HIGH corrigeables (`/tmp/module5/cve-avant.txt`), FAIL kube-bench (`grep -c "^\[FAIL\]" /tmp/module5/kube-bench-apres.txt`), WARN Docker Bench si tu as fait l'étape facultative (`grep -c "\[WARN\]" /tmp/module5/docker-bench-apres.log`).

> **❓ À toi de répondre**
> 1. Parmi les risques de ton `RISQUES.md` du premier jour, lesquels sont aujourd'hui entièrement traités, partiellement traités, ou pas du tout ? Donne une preuve pour chacun.

### Étape 2 — Construire le plan de durcissement par étapes

**Objectif :** ordonner les mesures en phases réalistes, chacune avec un responsable et une vérification.

Crée le gabarit, puis complète-le :

```bash
cat > ~/campus-app/securite/PLAN-DURCISSEMENT.md << 'EOF'
# Plan de durcissement — Campus Summer Portal

- Périmètre : campus-app tel que livré (docker-compose.local.yml + chart Helm campus-chart 1.0.0) sur le cluster kubeadm de lab
- Auteur·e : …            Date : AAAA-MM-JJ            Version : 1
- Sources : RISQUES.md (atelier 01), POLITIQUE-ANALYSE-IMAGES.md (atelier 04), MODELE-RBAC-NETPOL.md (atelier 07),
  CHAINE-CONTROLE.md (atelier 10), PRIORISATION-CVE.md (atelier 12), rapports kube-bench / Docker Bench / trivy config (atelier 13)

## 0. Traçabilité des risques de l'atelier 01
Chaque risque de RISQUES.md apparaît ici, avec la ou les mesures qui le traitent (ou l'exception qui l'accepte).
| Réf. RISQUES.md | Risque | Statut aujourd'hui (fait / partiel / à faire) | Mesure(s) du plan ou exception |
| :--- | :--- | :--- | :--- |
| R1 | … | … | P1-…, P2-… |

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

Niveau de l'environnement livré : …      Niveau après les ateliers 11 à 13 : …      Cible à 6 mois : …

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
- la section **0** reprend **chaque** risque de ton `RISQUES.md` (atelier 01) : aucun ne doit rester sans mesure ni exception ;
- au moins **12 mesures**, réparties sur les **trois phases** ;
- **chaque risque R1 à R10** (ou de ton `RISQUES.md`) est traité par au moins une mesure, ou figure en exception justifiée ;
- le volet **Docker** (compose, hôte, démon) est couvert, pas seulement Kubernetes ;
- chaque **objectif Dawan 1 à 4** apparaît au moins une fois dans la colonne `Obj.` (pense aux contrôles CI/CD des ateliers 04, 08 et 10 pour l'objectif 3) ;
- chaque ligne a une **vérification observable** (commande, scanner, KPI), jamais « vérifier que c'est sécurisé » ;
- reporte en Phase 1 ce que tu as **déjà fait** pendant la formation (statut « fait », avec la vérification utilisée) : un plan crédible montre aussi les gains acquis.

> **💡 Phase 1 ou Phase 2 ?** Pose-toi deux questions : la mesure demande-t-elle de reconstruire une image, de migrer des données ou de changer un processus d'équipe (→ Phase 2) ? Peut-elle casser la production si elle est appliquée sans préparation (→ d'abord en mode `warn`/`dryrun` en Phase 1, en `enforce` en Phase 2) ?

> **❓ À toi de répondre**
> 1. Dans quelle phase places-tu le passage du namespace `campus` en PSA `restricted` **enforce**, sachant que le `label --dry-run=server` de l'atelier 11 ne renvoyait plus d'avertissement ? Qu'est-ce qui pourrait encore le faire échouer ?
> 2. Quelle mesure rend possible la mise à jour de PostgreSQL **sans perte de données**, et pourquoi doit-elle précéder toute mise à jour régulière de la base ?

<details>
<summary><strong>💡 Indice : je n'arrive pas à 12 mesures</strong></summary>

Parcours tes livrables dans l'ordre de la formation : chaque atelier fil rouge en contient plusieurs. `RISQUES.md` (risques Docker), `POLITIQUE-ANALYSE-IMAGES.md` (seuils de scan, registre), `MODELE-RBAC-NETPOL.md` (rôles d'équipe, flux, admission), `CHAINE-CONTROLE.md` (analyse statique, audit logs, Falco), `PRIORISATION-CVE.md` (correctifs datés), et les FAIL / WARN des audits de cet atelier. Pense aussi à ce qui n'a été que constaté : StatefulSet + PVC et sauvegarde de PostgreSQL, image backend reconstruite avec `USER`, démon Docker (`userns-remap`, `live-restore`), journaux d'audit de l'API server.

</details>

---

## Exercice 4 — Formaliser la feuille de route et faire relire son plan (≈ 10 min)

> **Ce que tu vas comprendre :** l'amélioration continue n'existe que si elle est mesurée et revue à intervalles fixes, et un plan n'est bon que s'il est exécutable par quelqu'un d'autre que son auteur.

### Étape 1 — Formaliser la feuille de route d'amélioration continue

**Objectif :** rendre l'amélioration mesurable et périodique.

Complète la section 4 du plan :

1. **Maturité** : positionne l'environnement livré, l'état après les ateliers 11 à 13 et la cible à 6 mois, en t'appuyant sur les critères observables.
2. **KPI** : remplis les colonnes « Départ » et « Actuel » avec les mesures de l'exercice 3 ; ajoute au moins un KPI de ton choix (par exemple WARN Docker Bench, nombre d'exceptions ouvertes).
3. **Rythme** : décris ce qui est revu chaque semaine (rapports automatiques kube-bench et Trivy), chaque mois (RBAC, NetworkPolicies, exceptions), chaque trimestre (mise à jour Kubernetes, revue du plan et de la maturité), et après chaque incident (retour d'expérience, mise à jour du plan).

> **❓ À toi de répondre**
> 1. Quel KPI de ta feuille de route se dégraderait le premier si plus personne ne regardait le rapport kube-bench du lundi ? Comment le rendrais-tu visible sans dépendre d'une personne ?
> 2. Quel niveau de maturité vises-tu à 6 mois, et quel critère observable de ce niveau n'est pas encore rempli aujourd'hui ?

### Étape 2 — Faire relire son plan en binôme

**Objectif :** vérifier que le plan est exécutable par quelqu'un d'autre que son auteur.

Échange ton `PLAN-DURCISSEMENT.md` avec un·e autre stagiaire (ou relis-le à froid) et réponds par oui ou non :

1. Un risque de `RISQUES.md` (R1 à R10 au minimum) est-il oublié ?
2. Une mesure bloquante (PSA `enforce`, Gatekeeper `deny`, scan `--exit-code 1`) arrive-t-elle avant la correction des workloads qu'elle bloquerait ?
3. Chaque vérification peut-elle être exécutée telle quelle ?
4. Chaque KPI a-t-il une valeur de départ, une cible et une fréquence ?
5. La mise à jour de PostgreSQL est-elle rendue possible **sans perte de données** avant d'être planifiée régulièrement ?
6. Les exceptions ont-elles une date de revue ?

Corrige ton plan d'après la relecture.

> **❓ À toi de répondre**
> 1. Quelle remarque de ton binôme a le plus changé ton plan, et pourquoi ne l'avais-tu pas vue seul·e ?

---

## Et pour la suite ?

C'est le dernier atelier de la formation. Tous tes livrables restent dans `~/campus-app/securite/` (et dans les sauvegardes `~/campus-app.sauvegarde-*` créées par les scripts de préparation). Ton plan `PLAN-DURCISSEMENT.md` et sa feuille de route sont le livrable fil rouge final : ils relient la liste de risques du premier jour aux mesures, aux vérifications et aux KPI qui permettront de savoir, dans six mois, si campus-app est réellement mieux protégé.

---

## Pour aller plus loin (hors programme)

- **Nœuds dédiés aux données :** réserve un worker à PostgreSQL avec un taint (`kubectl taint nodes k8s-worker-2 dedie=donnees:NoSchedule`) et une toleration + `nodeAffinity` dans le pod de base ; un pod web compromis ne partage plus le noyau de la base.
- **Trivy Operator :** scans de vulnérabilités et de configuration en continu dans le cluster, résultats exposés comme ressources Kubernetes et métriques Prometheus.
- **Descheduler :** rééquilibre automatiquement les pods après un `uncordon`, au lieu du `rollout restart` manuel.
- **Sauvegardes Velero :** sauvegarde et restauration testées des namespaces et volumes, prérequis d'une mise à jour sereine de PostgreSQL.
- **Signature d'images (Cosign) et SBOM :** vérifier à l'admission que l'image épinglée a bien été produite par ta chaîne de build.

---

## Nettoyage

Nettoyage complet de fin de formation :

```bash
pkill -f "port-forward -n campus svc/campus-frontend" 2>/dev/null
helm uninstall campus -n campus
kubectl delete namespace campus autre-equipe audit --ignore-not-found
docker rm -f campus-pg-audit 2>/dev/null
docker rmi postgres:16-alpine 2>/dev/null
rm -rf ~/outils/docker-bench-security /tmp/module5
for n in $(kubectl get nodes -o name); do kubectl uncordon "$n"; done
kubectl get nodes        # aucun nœud ne doit rester en SchedulingDisabled
```

Si un script de préparation des ateliers 11 à 13 a passé des contraintes Gatekeeper en `dryrun`, remets-les en `deny` :

```bash
kubectl get constraints -o name 2>/dev/null | xargs -r -I{} kubectl patch {} --type merge -p '{"spec":{"enforcementAction":"deny"}}'
```

Conserve `~/campus-app` (chart durci et ses surcouches, `securite/module5/`, `PRIORISATION-CVE.md`, `PLAN-DURCISSEMENT.md`, et tous tes livrables depuis `RISQUES.md`) : ce sont tes livrables. Le fichier `~/campus-app/securite/acces/db-password` peut être supprimé si tu ne redéploies plus le chart. L'option `--profiling=false` posée sur le control plane est un durcissement : laisse-la en place (les sauvegardes d'origine sont dans `/root/*.avant-atelier13` sur `k8s-control`).

---

## Ce qui vient de se passer

Sur les ateliers 11 à 13, tu as joué la compromission de `campus-backend` sur l'application telle que livrée : root, token d'API, accès à tout le cluster et à Internet. En combinant des contrôles de namespace (PSA, quotas, SA `default` neutralisé), le cloisonnement réseau en refus par défaut et les workloads durcis du Module 3, complétés de réplicas répartis et de PDB, tu as réduit ce rayon d'impact au seul flux légitime vers la base, et identifié le risque résiduel. Tu as ensuite traité la durée de vie des failles : inventaire au digest près, scan et priorisation des CVE, mises à jour sans coupure avec retour arrière, procédure de mise à jour du cluster et maintenance d'un nœud sous la protection des PDB, avec au passage la découverte que l'architecture de la base rend chaque correctif destructeur. Dans cet atelier, tu as mesuré la conformité du cluster et de l'hôte Docker aux benchmarks CIS, corrigé et justifié des écarts, puis programmé ces audits. Enfin, tu as transformé l'ensemble, depuis ta liste de risques du premier jour, en un plan de durcissement par phases et une feuille de route mesurable.

---

## Points clés

- Un FAIL de benchmark se corrige ou se justifie avec un contrôle compensatoire ; un audit qui n'est pas programmé finit par ne plus être fait.
- L'audit couvre le cluster (kube-bench), l'hôte et ses conteneurs (Docker Bench), la configuration du chart (`trivy config`) et celle des images : chacun voit des dérives que les autres ne voient pas.
- Un namespace est un classement, pas une frontière : l'isolation vient de la combinaison NetworkPolicy *default deny*, ServiceAccount sans token, `securityContext` et quotas.
- Un tag est mobile, un digest est immuable : on scanne, on déploie et on audite des digests.
- Un plan de durcissement crédible part des risques prouvés, est ordonné (quick wins, moyen terme, continu), corrige les workloads avant d'imposer des contrôles bloquants, et rattache chaque mesure à une vérification et à un KPI.

---

## Questions de réflexion

1. Après tes corrections, l'attaquant du backend peut encore lire le mot de passe PostgreSQL et joindre la base. Quelles mesures réduiraient l'impact de cette dernière possibilité, et dans quel ordre les mettrais-tu en œuvre ?
2. Ta NetworkPolicy du frontend n'accepte le port 8080 que depuis le namespace `traefik` (Ingress Controller). Pourquoi le `port-forward` fonctionne-t-il quand même, et comment as-tu dû traiter la sonde de maintenance de l'atelier 12 ? Dans quel cas faudrait-il restreindre encore cette règle, et à quoi ?
3. Une CVE critique sans correctif est publiée pour la bibliothèque de base de l'image backend. Que fais-tu dans les 24 heures, puis dans les 30 jours ?
4. Pourquoi un PDB mal dimensionné peut-il devenir un risque de sécurité, alors qu'il est conçu pour protéger la disponibilité ?
5. kube-bench affiche un score correct, mais l'équipe applicative déploie chaque semaine de nouveaux charts. Quels KPI de ta feuille de route détecteraient une dégradation que le benchmark CIS ne voit pas ?

---

## Critères de validation

- [ ] `/tmp/module5/kube-bench-apres.txt` montre `[PASS]` pour `1.3.2` et `1.4.1`, et le CronJob `kube-bench-hebdo` existe dans le namespace `audit`.
- [ ] (Facultatif) Le nombre de `[WARN]` Docker Bench a baissé entre `docker-bench-avant.log` et `docker-bench-apres.log`, et `campus-pg-audit` était `healthy`.
- [ ] `trivy config` compte nettement moins d'échecs HIGH/CRITICAL sur le chart durci que sur le chart d'origine.
- [ ] `~/campus-app/.github/workflows/audit-images-hebdo.yml` référence les trois images épinglées par digest.
- [ ] `~/campus-app/securite/PLAN-DURCISSEMENT.md` a une section 0 qui reprend **chaque** risque de `RISQUES.md` (atelier 01), au moins 12 mesures sur trois phases, couvre R1 à R10 (Docker et Kubernetes), les objectifs 1 à 4, des exceptions datées, un niveau de maturité, des KPI chiffrés (départ, actuel, cible, fréquence) et un rythme de revue.
- [ ] Le plan a été relu en binôme et corrigé.

## Checklist de validation du Module 5 (ateliers 11 à 13)

- [ ] `bash ~/campus-app/securite/module5/rayon-impact.sh` affiche `uid=10001`, `Token ServiceAccount : absent`, `Écriture dans /app : refusée`, et `BLOQUÉ` pour `campus-frontend`, `web.autre-equipe`, `kubernetes.default` et `example.com` ; `campus-postgres:5432` reste `OUVERT` (atelier 11).
- [ ] Le Deployment `inondation` a été plafonné et `kubectl get events -n campus` montrait `exceeded quota: campus-quota` (atelier 11).
- [ ] `helm template … | kubectl apply --dry-run=server -f -` ne signale aucune violation `restricted` (atelier 11).
- [ ] `/tmp/module5/dispo-maj.log` et `/tmp/module5/dispo-echec.log` ne contiennent que des `200` ; `helm history campus -n campus` montre la révision ratée puis le rollback (atelier 12).
- [ ] `values-digests.yaml` référence les trois images par digest (`@sha256:`), et `PRIORISATION-CVE.md` a ses trois lignes complétées (atelier 12).
- [ ] Le drain du worker a abouti (avec des messages de PDB) et `kubectl logs sonde -n autre-equipe` ne montrait que des `200` ; `kubectl get nodes` ne montre plus aucun `SchedulingDisabled` (atelier 12).
- [ ] `/tmp/module5/kube-bench-apres.txt` montre `[PASS]` pour `1.3.2` et `1.4.1`, et le CronJob `kube-bench-hebdo` existe dans le namespace `audit` (atelier 13).
- [ ] (Facultatif) Le nombre de `[WARN]` Docker Bench a baissé, et `campus-pg-audit` était `healthy` (atelier 13).
- [ ] `trivy config` compte nettement moins d'échecs HIGH/CRITICAL sur le chart durci que sur le chart d'origine (atelier 13).
- [ ] `~/campus-app/securite/PLAN-DURCISSEMENT.md` contient au moins 12 mesures sur trois phases, couvre R1 à R10 (Docker et Kubernetes), les objectifs 1 à 4, des exceptions datées, un niveau de maturité, des KPI chiffrés (départ, actuel, cible, fréquence) et un rythme de revue (atelier 13).
