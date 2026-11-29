# Atelier 14 — Atelier fil rouge final : construire un plan de durcissement par étapes d'un contexte Docker / Kubernetes existant

> **Module Dawan : 5 — Limiter l'impact d'une compromission et améliorer en continu** · **Objectifs visés : 2 et 4 (réemploi de 1 et 3 dans le plan final)** · **Jour 3** · **Durée : ≈ 85 min, dont 10 min facultatives** · 🎯 **Atelier fil rouge final de la formation**

## Objectifs pédagogiques

- Tu sauras **mesurer** l'écart d'un cluster kubeadm au CIS Kubernetes Benchmark avec kube-bench, **corriger** des findings et **documenter** une exception.
- Tu sauras **auditer** les options d'exécution d'un conteneur et la configuration du démon avec Docker Bench, puis **durcir** ce conteneur.
- Tu sauras **comparer** par un scanner la configuration d'un chart d'origine et de sa version durcie, et **programmer** les audits.
- Tu sauras **auditer en autonomie** un contexte Docker / Kubernetes existant et **chiffrer** son état de départ.
- Tu sauras **construire** son plan de durcissement par étapes, en partant des risques listés à l'atelier 01, et **formaliser** une feuille de route d'amélioration continue mesurable (maturité, KPI, rythme de revue).
- Tu sauras **appliquer** la première phase du plan (quick wins) sans casser le service, et **prouver** sa conformité à un cahier des charges par une auto-évaluation.

**La règle : un audit qui n'est pas programmé finit par ne plus être fait, et une mesure sans vérification observable n'est pas terminée.**

---

## Contexte métier

À l'atelier 12, tu as contenu la compromission de `campus-backend` ; à l'atelier 13, tu as donné une date de fermeture aux CVE et rendu les mises à jour sans coupure, en découvrant au passage que PostgreSQL perd ses données à chaque maintenance. Il reste deux questions que la direction de l'Université Horizon va te poser : **« Où en est-on par rapport aux référentiels ? »** et **« Que fait-on, dans quel ordre, et comment saura-t-on que ça tient ? »**. Tu vas d'abord auditer le cluster, l'hôte Docker, le chart et les images, puis transformer tout ce que tu as appris depuis le premier jour (la liste de risques `RISQUES.md` de l'atelier 01, la politique d'analyse d'images, le modèle RBAC/NetworkPolicies, la chaîne de contrôle, les constats des ateliers 12 et 13) en un **plan de durcissement par étapes** et une **feuille de route d'amélioration continue**. Ce plan porte sur un **contexte existant bien réel** : `campus-legacy`, une instance du portail héritée d'un ancien prestataire et jamais revue. Personne ne te donne les commandes : tu l'audites, tu construis son plan à partir d'un cahier des charges, tu appliques toi-même la phase 1 (quick wins), et un script d'auto-évaluation te dit si tu as réussi.

**Livrable fil rouge final :** `~/campus-app/securite/PLAN-DURCISSEMENT.md` (plan par phases + feuille de route d'amélioration continue), et la phase 1 appliquée à `campus-legacy`.

---

### Le fil rouge — Campus Summer Portal

Le navigateur appelle le **frontend NGINX** (directement, ou par l'Ingress Controller **Traefik** sur le port 30080), qui sert le site statique et relaie `/api/*` et `/actuator/*` vers le **backend Spring Boot** ; le backend lit et écrit dans **PostgreSQL**. Le chart `campus-chart/` déploie les trois dans le namespace `campus`, avec un Secret `campus-postgres-secret`.

| Composant | Image utilisée par le chart | Port | Points d'attention |
| :--- | :--- | :--- | :--- |
| `campus-frontend` (2 réplicas) | `regaieg/campus:frontend-1.0.0` (base `nginxinc/nginx-unprivileged:1.27-alpine`, UID 101) | 8080 | Bon exemple : déjà non-root |
| `campus-backend` (2 réplicas) | `regaieg/campus:backend-1.0.0` (base `eclipse-temurin:21-jre`, **sans `USER` : root**) | 8080 | `/api/*` ; `/actuator/health` (`show-details: always`), `/actuator/prometheus` |
| `campus-postgres` (1 réplica) | `postgres:16-alpine` | 5432 | Mot de passe `campus_secure_password` dans `values.yaml`, données sur `emptyDir` |

**Au départ de cet atelier** (état préparé par `scripts/starter/`) : campus est cloisonné et ses trois images sont épinglées par digest, avec un scan Trivy de référence (atelier 13). Il reste à **auditer régulièrement** le cluster, l'hôte Docker et les images, puis à construire le **plan de durcissement** final, qui reprend un par un les risques de ton `RISQUES.md` de l'atelier 01. À côté, le namespace **`campus-legacy`** fait tourner le chart **d'origine**, tel que livré : c'est le contexte existant à durcir à l'exercice 3.

> **Mode d'emploi**
> - Les **exercices 1 et 2** sont guidés : ils produisent les mesures d'audit (kube-bench, Docker Bench, `trivy config`) dont le plan a besoin.
> - L'**exercice 3** se fait en **autonomie** (seul·e ou en binôme) : un cahier des charges en 14 exigences, des indices qui renvoient vers les ateliers précédents, et l'auto-évaluation `scripts/verifier-plan.sh`.
> - Les blocs **« ❓ À toi de répondre »** contiennent les questions : réponds pendant les attentes (jobs, déploiements) dans `~/campus-app/securite/notes-atelier.md`.

---

## Étape 0 — Préparer l'environnement (≈ 5 min)

**Objectif :** disposer de l'état de fin d'atelier 13 (durci, résilient, épinglé par digest, scanné), avec tous les nœuds disponibles, et du contexte existant `campus-legacy` à durcir à l'exercice 3.

Cet atelier est **indépendant** : son dossier `scripts/starter/` recrée son point de départ, que tu aies fait ou non les ateliers 12 et 13. Il réutilise tes livrables quand ils existent : ton `securite/RISQUES.md` de l'atelier 01 et ta fiche `securite/module5/PRIORISATION-CVE.md` de l'atelier 13 sont **conservés** ; à défaut, le starter fournit une liste de risques minimale et une fiche vierge.

| Fichier | Contenu |
| :--- | :--- |
| `scripts/starter/01-installer-prerequis.sh` | Vérifie les outils de base de bootstrap (`kubectl`, Helm, Docker, `curl`, `git`, Terraform, `ssh`), installe `jq`, `openssl`, `column` s'ils manquent, **Trivy 0.76.2** (empreinte SHA-256 vérifiée) et **Docker Bench for Security 1.6.0** dans `~/outils/docker-bench-security` (commit du tag vérifié). kube-bench, lui, tourne dans le cluster (image épinglée de l'exercice 1). |
| `scripts/starter/02-preparer-environnement.sh` | Installe dans `~/campus-app` le chart de fin d'atelier 13 avec ses trois surcouches, dont `values-digests.yaml` **régénéré** à partir des digests du registre, et les fichiers de sécurité (ton travail est d'abord sauvegardé dans `~/campus-app.sauvegarde-<date>`) ; installe le gabarit `securite/PLAN-DURCISSEMENT.md` s'il n'existe pas ; **recrée** le namespace `campus` avec ses garde-fous, déploie la release épinglée, applique les 6 NetworkPolicies, déploie `autre-equipe` ; **recrée le contexte existant `campus-legacy`** (chart d'origine tel que livré, release `campus-legacy`, 1 réplica par composant, Ingress désactivé, RoleBinding hérité) et enregistre ses indicateurs de départ dans `/tmp/module5/legacy-avant.txt` ; supprime le namespace `audit` et le conteneur `campus-pg-audit` d'un passage précédent ; remet en service tout nœud cordonné ; scanne les images exécutées avec Trivy (`/tmp/module5/cve-avant.txt`). |
| `scripts/starter/env.sh` | À **sourcer** : définit `FORMATION` (racine du dépôt, qui contient `campus-app/` **tel que livré**), `VERIF_PLAN` (chemin de l'auto-évaluation) et la fonction `ssh_control` (connexion SSH à `k8s-control`, exercice 1). |
| `scripts/starter/fichiers/campus-chart/` | Chart de fin d'atelier 12 (templates paramétrables, PDB, `values-securise.yaml`, `values-resilience.yaml`). |
| `scripts/starter/fichiers/securite/` | ServiceAccounts, NetworkPolicies, `RISQUES-minimal.md` (copié en `RISQUES.md` seulement si tu n'as pas le tien), `PLAN-DURCISSEMENT-gabarit.md` (gabarit du livrable, copié aussi dans `securite/module5/`) et `module5/` : `pf.sh`, `rayon-impact.sh`, `namespace-campus.yaml`, `PRIORISATION-CVE.md` vierge. |
| `scripts/starter/fichiers/legacy/rolebinding-prestataire.yaml` | Droit d'édition hérité de l'ancien prestataire dans `campus-legacy` (**volontairement non sécurisé** : fait partie du contexte existant). |
| `scripts/verifier-plan.sh` | **Auto-évaluation** de l'exercice 3 : 14 exigences (E1 à E7 sur le plan, E8 à E14 sur `campus-legacy`), chacune `OK` ou `KO`, puis les indicateurs avant / maintenant. Ne modifie rien, sauf un pod de test éphémère supprimé aussitôt. Options `--plan-seulement` (livrable seul) et `--indicateurs` (indicateurs bruts). |

Place-toi dans le dossier de l'atelier, lance les deux scripts, puis charge les variables de l'atelier :

```bash
cd ~/formation/labs/04-Limiter-Impact-Compromission-Amelioration-Continue/Atelier-14-Audit-Plan-Durcissement
bash scripts/starter/01-installer-prerequis.sh
bash scripts/starter/02-preparer-environnement.sh
source scripts/starter/env.sh
```

Résultat attendu : le contenu de `values-digests.yaml` (trois références `@sha256:`), les indicateurs de départ de `campus-legacy` (`pods_root=3`, `netpol=0`…), les compteurs de CVE par image, puis `images épinglées par digest : 3/3 ; NetworkPolicies : 6 ; nœuds cordonnés : 0`, `contexte existant campus-legacy : 3/3 Deployments disponibles` et `==> Environnement prêt pour l'atelier 14`.

> **💡 Nouveau terminal ?** `FORMATION`, `VERIF_PLAN` et `ssh_control` n'existent que dans le terminal où tu as sourcé `env.sh`. Dans un autre terminal, relance la commande `source` affichée par `env.sh` (chemin absolu).

**Pendant le déploiement et le scan** (6 à 9 minutes), ouvre `~/campus-app/securite/module5/PRIORISATION-CVE.md` : si elle est vierge, complète ses trois lignes (décision et échéance) dès que `/tmp/module5/cve-avant.txt` est affiché, en 5 minutes : le plan s'appuie dessus. Relis aussi ton `~/campus-app/securite/RISQUES.md` : c'est le point de départ du plan de l'exercice 3.

<details>
<summary><strong>💡 Indice : le dépôt de formation n'est pas dans <code>~/formation</code></strong></summary>

Les scripts se repèrent eux-mêmes : seul le `cd` change. Retrouve le dossier de l'atelier avec `find ~ -maxdepth 6 -type d -name "Atelier-14-Audit-Plan-Durcissement" 2>/dev/null`, puis place-toi dedans.

</details>

<details>
<summary><strong>Repartir de zéro</strong></summary>

Supprime ce que l'atelier a créé, remets les nœuds en service, puis relance le script de préparation (il sauvegarde ta copie avant de la remplacer, et conserve `RISQUES.md`, `PRIORISATION-CVE.md` et `PLAN-DURCISSEMENT.md`) ; `campus-legacy` repart dans son état hérité, ta phase 1 est donc à réappliquer :

```bash
pkill -f "port-forward -n campus svc/campus-frontend" 2>/dev/null
helm uninstall campus -n campus 2>/dev/null
helm uninstall campus-legacy -n campus-legacy 2>/dev/null
kubectl delete namespace campus campus-legacy autre-equipe audit --ignore-not-found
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
| Journaux d'audit de l'API server absents (`1.2.16` à `1.2.19`) | **Plan, moyen terme** : politique d'audit et collecte centralisée (Module 4, atelier 10) |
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
        run: curl -sfL https://raw.githubusercontent.com/aquasecurity/trivy/v0.76.2/contrib/install.sh | sudo sh -s -- -b /usr/local/bin v0.76.2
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

## Exercice 3 — Atelier fil rouge en autonomie : auditer le contexte existant, planifier son durcissement et appliquer la phase 1 (≈ 40 min)

> **Ce que tu vas comprendre :** un plan crédible part de risques prouvés et de mesures chiffrées, ordonne les mesures dans le temps, et commence par des quick wins appliqués et vérifiés sur l'existant, sans casser le service.

> **Mode d'emploi :** cet exercice se fait **en autonomie** (seul·e ou en binôme). Tu reçois un **cahier des charges**, pas une suite de commandes. Les indices renvoient vers l'atelier où la notion a été pratiquée ; ils ne donnent pas la solution. Le script `verifier-plan.sh` te dit, exigence par exigence, si tu as réussi.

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
kubectl get deploy,pods,sa,rolebinding,networkpolicy -n campus-legacy
kubectl get namespace campus-legacy --show-labels
cat /tmp/module5/legacy-avant.txt
kubectl auth can-i --list -n campus-legacy --as=system:serviceaccount:campus-legacy:default | head -15
```

Lance ensuite l'auto-évaluation sur le gabarit du plan, encore vide, et sur le contexte existant :

```bash
bash "$VERIF_PLAN"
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

```bash
bash "$VERIF_PLAN"
```

> Résultat attendu : `14 OK, 0 KO` et `Tous les voyants sont au vert` ; le tableau final compare chaque indicateur à sa valeur de départ (`/tmp/module5/legacy-avant.txt`) : 3 → 0 pour les pods root, les tokens montés et les images par tag, 1 → 0 pour les ServiceAccounts à droits, `aucun` → `baseline` pour PSA.

Reporte les valeurs « Maintenant » dans la colonne « Après phase 1 » des sections 1 et 5.2, passe le statut des mesures appliquées à « fait » (section 0 et Phase 1), puis relance le script jusqu'à ce qu'E1 à E7 restent au vert. Pour contrôler uniquement le livrable : `bash "$VERIF_PLAN" --plan-seulement`.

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

Corrige ton plan d'après la relecture, puis relance `bash "$VERIF_PLAN" --plan-seulement`.

> **❓ À toi de répondre**
> 1. Dans quelle phase as-tu placé le passage de `campus-legacy` en PSA `restricted` **enforce** ? Qu'est-ce qui pourrait encore le faire échouer ?
> 2. Quelle remarque de ton binôme a le plus changé ton plan, et pourquoi ne l'avais-tu pas vue seul·e ?

---

## Et pour la suite ?

C'est le dernier atelier de la formation. Tous tes livrables restent dans `~/campus-app/securite/` (et dans les sauvegardes `~/campus-app.sauvegarde-*` créées par les scripts de préparation). Ton plan `PLAN-DURCISSEMENT.md` et sa feuille de route sont le livrable fil rouge final : ils relient la liste de risques du premier jour aux mesures, aux vérifications et aux KPI qui permettront de savoir, dans six mois, si campus-app est réellement mieux protégé. La phase 1 est déjà appliquée à `campus-legacy` et prouvée par `verifier-plan.sh` ; les phases 2 et 3 forment la feuille de route que tu peux reprendre sur ton propre environnement, en rejouant la même auto-évaluation à chaque revue mensuelle.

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
helm uninstall campus-legacy -n campus-legacy
kubectl delete namespace campus campus-legacy autre-equipe audit --ignore-not-found
docker rm -f campus-pg-audit 2>/dev/null
docker rmi postgres:16-alpine 2>/dev/null
rm -rf ~/outils/docker-bench-security /tmp/module5
for n in $(kubectl get nodes -o name); do kubectl uncordon "$n"; done
kubectl get nodes        # aucun nœud ne doit rester en SchedulingDisabled
```

Si un script de préparation des ateliers 12 à 14 a passé des contraintes Gatekeeper en `dryrun`, remets-les en `deny` :

```bash
kubectl get constraints -o name 2>/dev/null | xargs -r -I{} kubectl patch {} --type merge -p '{"spec":{"enforcementAction":"deny"}}'
```

Conserve `~/campus-app` (chart durci et ses surcouches, `securite/module5/` avec les fichiers de ta phase 1 dans `module5/legacy/`, `PRIORISATION-CVE.md`, `PLAN-DURCISSEMENT.md`, et tous tes livrables depuis `RISQUES.md`) : ce sont tes livrables. Les fichiers de mot de passe de `~/campus-app/securite/acces/` peuvent être supprimés si tu ne redéploies plus le chart. L'option `--profiling=false` posée sur le control plane est un durcissement : laisse-la en place (les sauvegardes d'origine sont dans `/root/*.avant-atelier13` sur `k8s-control`).

---

## Ce qui vient de se passer

Sur les ateliers 12 à 14, tu as joué la compromission de `campus-backend` sur l'application telle que livrée : root, token d'API, accès à tout le cluster et à Internet. En combinant des contrôles de namespace (PSA, quotas, SA `default` neutralisé), le cloisonnement réseau en refus par défaut et les workloads durcis du Module 3, complétés de réplicas répartis et de PDB, tu as réduit ce rayon d'impact au seul flux légitime vers la base, et identifié le risque résiduel. Tu as ensuite traité la durée de vie des failles : inventaire au digest près, scan et priorisation des CVE, mises à jour sans coupure avec retour arrière, procédure de mise à jour du cluster et maintenance d'un nœud sous la protection des PDB, avec au passage la découverte que l'architecture de la base rend chaque correctif destructeur. Dans cet atelier, tu as mesuré la conformité du cluster et de l'hôte Docker aux benchmarks CIS, corrigé et justifié des écarts, puis programmé ces audits. Enfin, en autonomie, tu as audité un contexte existant resté dans l'état du premier jour (`campus-legacy` : root, token monté, droit d'édition hérité, aucun cloisonnement), transformé l'ensemble, depuis ta liste de risques du premier jour, en un plan de durcissement par phases et une feuille de route mesurable, puis appliqué sa phase 1 sans couper le service, preuve chiffrée à l'appui.

---

## Points clés

- Un FAIL de benchmark se corrige ou se justifie avec un contrôle compensatoire ; un audit qui n'est pas programmé finit par ne plus être fait.
- L'audit couvre le cluster (kube-bench), l'hôte et ses conteneurs (Docker Bench), la configuration du chart (`trivy config`) et celle des images : chacun voit des dérives que les autres ne voient pas.
- Un namespace est un classement, pas une frontière : l'isolation vient de la combinaison NetworkPolicy *default deny*, ServiceAccount sans token, `securityContext` et quotas.
- Un tag est mobile, un digest est immuable : on scanne, on déploie et on audite des digests.
- Un plan de durcissement crédible part des risques prouvés, est ordonné (quick wins, moyen terme, continu), corrige les workloads avant d'imposer des contrôles bloquants, et rattache chaque mesure à une vérification et à un KPI.
- Un quick win n'est terminé que lorsqu'il est appliqué sur l'existant, que le service est toujours rendu, et qu'une mesure avant / après le prouve.

---

## Questions de réflexion

1. Après tes corrections, l'attaquant du backend peut encore lire le mot de passe PostgreSQL et joindre la base. Quelles mesures réduiraient l'impact de cette dernière possibilité, et dans quel ordre les mettrais-tu en œuvre ?
2. Ta NetworkPolicy du frontend n'accepte le port 8080 que depuis le namespace `traefik` (Ingress Controller). Pourquoi le `port-forward` fonctionne-t-il quand même, et comment as-tu dû traiter la sonde de maintenance de l'atelier 13 ? Dans quel cas faudrait-il restreindre encore cette règle, et à quoi ?
3. Une CVE critique sans correctif est publiée pour la bibliothèque de base de l'image backend. Que fais-tu dans les 24 heures, puis dans les 30 jours ?
4. Pourquoi un PDB mal dimensionné peut-il devenir un risque de sécurité, alors qu'il est conçu pour protéger la disponibilité ?
5. kube-bench affiche un score correct, mais l'équipe applicative déploie chaque semaine de nouveaux charts. Quels KPI de ta feuille de route détecteraient une dégradation que le benchmark CIS ne voit pas ?

---

## Critères de validation

- [ ] `/tmp/module5/kube-bench-apres.txt` montre `[PASS]` pour `1.3.2` et `1.4.1`, et le CronJob `kube-bench-hebdo` existe dans le namespace `audit`.
- [ ] (Facultatif) Le nombre de `[WARN]` Docker Bench a baissé entre `docker-bench-avant.log` et `docker-bench-apres.log`, et `campus-pg-audit` était `healthy`.
- [ ] `trivy config` compte nettement moins d'échecs HIGH/CRITICAL sur le chart durci que sur le chart d'origine.
- [ ] `~/campus-app/.github/workflows/audit-images-hebdo.yml` référence les trois images épinglées par digest.
- [ ] `bash "$VERIF_PLAN"` a affiché `1 OK, 13 KO` avant la phase 1, puis `14 OK, 0 KO` après.
- [ ] `~/campus-app/securite/PLAN-DURCISSEMENT.md` a une section 0 qui reprend **chaque** risque de `RISQUES.md` (atelier 01), un diagnostic chiffré avant / après, au moins 12 mesures sur trois phases avec responsable, échéance et vérification, couvre les objectifs 1 à 4 et le volet Docker, des exceptions datées, un niveau de maturité, des KPI chiffrés (départ, après phase 1, cible, fréquence) et un rythme de revue.
- [ ] Les fichiers de la phase 1 sont rangés dans `~/campus-app/securite/module5/legacy/`, et la release `campus-legacy` est toujours gérée par Helm (`helm history campus-legacy -n campus-legacy`).
- [ ] Le plan a été relu en binôme et corrigé.

## Checklist de validation du Module 5 (ateliers 12 à 14)

- [ ] `bash ~/campus-app/securite/module5/rayon-impact.sh` affiche `uid=10001`, `Token ServiceAccount : absent`, `Écriture dans /app : refusée`, et `BLOQUÉ` pour `campus-frontend`, `web.autre-equipe`, `kubernetes.default` et `example.com` ; `campus-postgres:5432` reste `OUVERT` (atelier 12).
- [ ] Le Deployment `inondation` a été plafonné et `kubectl get events -n campus` montrait `exceeded quota: campus-quota` (atelier 12).
- [ ] `helm template … | kubectl apply --dry-run=server -f -` ne signale aucune violation `restricted` (atelier 12).
- [ ] `/tmp/module5/dispo-maj.log` et `/tmp/module5/dispo-echec.log` ne contiennent que des `200` ; `helm history campus -n campus` montre la révision ratée puis le rollback (atelier 13).
- [ ] `values-digests.yaml` référence les trois images par digest (`@sha256:`), et `PRIORISATION-CVE.md` a ses trois lignes complétées (atelier 13).
- [ ] Le drain du worker a abouti (avec des messages de PDB) et `kubectl logs sonde -n autre-equipe` ne montrait que des `200` ; `kubectl get nodes` ne montre plus aucun `SchedulingDisabled` (atelier 13).
- [ ] `/tmp/module5/kube-bench-apres.txt` montre `[PASS]` pour `1.3.2` et `1.4.1`, et le CronJob `kube-bench-hebdo` existe dans le namespace `audit` (atelier 14).
- [ ] (Facultatif) Le nombre de `[WARN]` Docker Bench a baissé, et `campus-pg-audit` était `healthy` (atelier 14).
- [ ] `trivy config` compte nettement moins d'échecs HIGH/CRITICAL sur le chart durci que sur le chart d'origine (atelier 14).
- [ ] `bash "$VERIF_PLAN"` affiche `14 OK, 0 KO` : `PLAN-DURCISSEMENT.md` complet (risques de `RISQUES.md` tracés, au moins 12 mesures sur trois phases, objectifs 1 à 4, volet Docker, exceptions datées, maturité, KPI chiffrés, rythme de revue) et phase 1 appliquée à `campus-legacy` sans coupure (atelier 14).
