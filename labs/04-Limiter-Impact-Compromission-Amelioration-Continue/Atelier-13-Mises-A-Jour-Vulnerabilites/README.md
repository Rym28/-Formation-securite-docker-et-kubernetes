# Atelier 13 — Mettre à jour et gérer les vulnérabilités

> **Module 5** · **Objectifs 2 et 4** · **Jour 3** · **≈ 50 min, dont 8 min facultatives**

**À la fin, tu sauras :**

- inventorier les images réellement exécutées, au digest près, puis les scanner et prioriser leurs CVE ;
- mettre à jour un composant sans coupure et revenir en arrière après une mise à jour ratée ;
- planifier la mise à jour d'un cluster kubeadm et drainer un nœud sous la protection des PodDisruptionBudgets.

**La règle :** chaque faille connue a une date de fermeture, et chaque mise à jour un chemin de retour.

**Le scénario.** À l'atelier 12, tu as limité **jusqu'où** irait un attaquant entré par la faille Java du backend. Reste à décider **combien de temps** la faille restera ouverte. Une équipe ne patche que si la mise à jour est sans coupure, réversible et sans perte de données : est-ce le cas pour les trois composants de campus ?

> **🖥️ Où taper les commandes ?**
> Sur **ton poste**, le cluster étant piloté à distance. Reste dans le **dossier de l'atelier** ; les fichiers sont dans `~/campus-app`. Quand une commande diffère, elle est donnée en deux variantes.

---

## Étape 0 — Préparer l'environnement (≈ 5 min)

Le starter recrée l'état de fin d'atelier 12 : campus durci, 3 backend et 3 frontend répartis, 2 PDB, 6 NetworkPolicies. Il installe aussi **Trivy 0.76.2**.

**Windows (PowerShell)**

```powershell
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
$env:KUBECONFIG = "$PWD\labs\00-Installation-Cluster\terraform\kubeconfig.yaml"
# Aller dans le dossier de l'atelier
cd "labs\04-Limiter-Impact-Compromission-Amelioration-Continue\Atelier-13-Mises-A-Jour-Vulnerabilites"
# Vérifier les outils du poste et installer Trivy
.\scripts\starter\01-installer-prerequis.ps1
# Recréer campus durci et résilient (3 à 5 min)
.\scripts\starter\02-preparer-environnement.ps1
# Charger $NODE_IP, campus_pf et les outils du Module 5
. .\scripts\starter\env.ps1
```

**Linux / macOS (Bash)**

```bash
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
export KUBECONFIG=$PWD/labs/00-Installation-Cluster/terraform/kubeconfig.yaml
# Aller dans le dossier de l'atelier
cd "labs/04-Limiter-Impact-Compromission-Amelioration-Continue/Atelier-13-Mises-A-Jour-Vulnerabilites"
# Vérifier les outils du poste et installer Trivy
bash scripts/starter/01-installer-prerequis.sh
# Recréer campus durci et résilient (3 à 5 min)
bash scripts/starter/02-preparer-environnement.sh
# Charger $NODE_IP, campus_pf et les outils du Module 5
source scripts/starter/env.sh
```

**Résultat attendu :** `backend prêts : 3/3 ; frontend prêts : 3/3 ; PDB : 2 ; NetworkPolicies : 6 ; nœuds cordonnés : 0`, puis `==> Environnement prêt pour l'atelier 13`.

Ouvre l'accès à l'application, que les exercices 1 et 2 utilisent :

```bash
# Port-forward vers le frontend (http://localhost:8080)
campus_pf
```

Pendant le déploiement, ouvre dans **VS Code** les deux fichiers de l'atelier :

- `labs/_commun/module5.ps1` (ou `module5.sh`) : les **outils** de l'atelier ;
- `~/campus-app/securite/module5/` : la fiche `PRIORISATION-CVE.md` et l'ouverture réseau `netpol-sonde.yaml`.

> **❓ À toi de répondre** (avant de commencer)
> 1. Dans `module5`, que fait `deployer_campus` ? Quels fichiers de valeurs empile-t-il, et d'où vient le mot de passe ?
> 2. Que fait `scanner_images`, et où range-t-elle ses résultats ?
> 3. Que fait `sonde_dispo` ? Par quel chemin réseau passent ses requêtes ?

---

## Exercice 1 — Inventorier, scanner et prioriser (≈ 15 min)

### Étape 1 — Inventorier les images exécutées

```bash
# Image (tag) et digest réellement chargés par les nœuds, pour chaque conteneur de campus
inventaire_images
```

**Résultat attendu :** trois références à **tag** (`regaieg/campus:backend-1.0.0`, `regaieg/campus:frontend-1.0.0`, `postgres:16-alpine`) et, à droite, le **digest** `sha256:…` chargé par le nœud.

> **Rappel de l'atelier 03 :** un tag est mobile, seul le digest est immuable. Avec `imagePullPolicy: IfNotPresent`, deux nœuds peuvent même exécuter deux contenus différents sous le même tag.

> **❓ À toi de répondre**
> Que se passerait-il au prochain redémarrage du pod PostgreSQL si `postgres:16-alpine` était republié entre-temps avec une nouvelle version mineure ?

### Étape 2 — Scanner et prioriser

```bash
# Scanner chaque image exécutée (1 min au premier lancement : téléchargement de la base de CVE)
scanner_images
# Les 10 CVE graves corrigeables de l'image la plus touchée, par score CVSS
top_cve
```

La sévérité seule ne suffit pas pour décider :

| Critère | Question | Où regarder |
| :--- | :--- | :--- |
| Sévérité | CVSS ≥ 9 ? ≥ 7 ? | Colonne CVSS |
| Exploitabilité | Exploit public ? CVE au catalogue CISA KEV ? | <https://www.cisa.gov/known-exploited-vulnerabilities-catalog> |
| Exposition | Joignable depuis l'extérieur (frontend) ou interne (PostgreSQL, cloisonné) ? | Matrice des flux de l'atelier 12 |
| Correctif | Version corrigée disponible ? Dans l'image de base ou dans le code ? | Colonne `Corrigee` |

Un composant **abandonné** n'a plus de correctif : c'est le cas d'ingress-nginx (maintenance arrêtée en mars 2026), que le cluster de la formation a remplacé par Traefik.

Ouvre `~/campus-app/securite/module5/PRIORISATION-CVE.md` dans VS Code et complète ses trois lignes (tu la réutiliseras au plan de l'atelier 14).

> **❓ À toi de répondre**
> 1. Pourquoi scanner les images **en cours d'exécution**, et pas seulement au build ?
>    - A) Les images se modifient d'elles-mêmes après le déploiement
>    - B) De nouvelles CVE sont publiées chaque jour : une image propre au build devient vulnérable sans qu'un octet change
>    - C) Le scan en production est plus précis
> 2. Pour chaque image, lequel des quatre critères a pesé le plus dans ta décision ?

<details>
<summary><strong>💡 Indice : le scan ne produit rien</strong></summary>

Vérifie `trivy --version` (`0.76.2`) et l'accès à Internet. Un fichier vide dans `securite/module5/trivy/` signale un scan interrompu : relance `scanner_images`.

</details>

---

## Exercice 2 — Épingler, mettre à jour sans coupure et revenir en arrière (≈ 10 min)

### Étape 1 — Épingler le backend par digest, sans coupure

Les digests vont dans une **troisième surcouche**, `values-digests.yaml`, sans toucher au durcissement ni à la résilience.

```bash
# Écrire campus-chart/values-digests.yaml : le backend épinglé par son digest
ecrire_digests
```

Lance la sonde de disponibilité (elle passe par le frontend, qui ne redémarre pas), puis déploie :

```bash
# Sonde en arrière-plan : 2 requêtes par seconde sur /api/dashboard
sonde_dispo maj
# Déployer avec les trois surcouches
deployer_campus
# Attendre la fin du rolling update du backend
kubectl rollout status deployment/campus-backend -n campus --timeout=240s
# Arrêter la sonde et compter les codes HTTP
bilan_sonde maj
```

**Résultat attendu :** uniquement des `HTTP 200`. Avec 3 réplicas, la stratégie par défaut crée un nouveau pod, attend qu'il soit **prêt** (readinessProbe), puis seulement retire un ancien.

> **❓ À toi de répondre**
> 1. Le contenu de l'image n'a pas changé (même digest), et pourtant les trois pods ont été remplacés. Qu'est-ce qui a changé dans le Deployment ?
> 2. Pourquoi ranger les digests dans une surcouche séparée plutôt que dans `values-securise.yaml` ? Pense à qui modifie chaque fichier, et à quelle fréquence.

### Étape 2 — Rattraper une mise à jour ratée

Simule une mise à jour ratée (tag inexistant) :

```bash
# Sonde en arrière-plan
sonde_dispo echec
# Déployer une image qui n'existe pas
deployer_campus --set backend.image.tag=backend-9.9.9-inexistant
# Attendre 60 s : échoue, c'est attendu
kubectl rollout status deployment/campus-backend -n campus --timeout=60s
# 3 anciens pods Running et 1 nouveau en ErrImagePull / ImagePullBackOff
kubectl get pods -n campus -l app.kubernetes.io/name=campus-backend
```

Reviens à la révision précédente **avec l'outil qui a déployé** :

```bash
# Historique des révisions de la release
helm history campus -n campus
# Revenir à la révision précédente
helm rollback campus -n campus
# Attendre le retour à la normale
kubectl rollout status deployment/campus-backend -n campus --timeout=120s
# Arrêter la sonde et compter les codes HTTP
bilan_sonde echec
```

**Résultat attendu :** toujours uniquement des `HTTP 200` ; le pod en échec a disparu.

> **💡 `helm rollback` plutôt que `kubectl rollout undo` :** un `rollout undo` modifierait le Deployment derrière le dos de Helm, et le prochain `helm upgrade` réintroduirait la mauvaise version.

> **❓ À toi de répondre**
> 1. Pourquoi les anciens pods n'ont-ils jamais été retirés pendant la mise à jour ratée ?
> 2. Que se passerait-il avec **une seule** réplique et `maxUnavailable: 1` ?

<details>
<summary><strong>💡 Indice : la sonde compte des <code>000</code></strong></summary>

Le port-forward est mort (il reste attaché à un pod frontend disparu) : relance `campus_pf`, puis rejoue l'étape.

</details>

---

## Exercice 3 — PostgreSQL, plan de mise à jour du cluster et drain d'un nœud (≈ 20 min, dont 8 facultatives)

### Étape 1 — Mettre à jour PostgreSQL (facultatif, ≈ 8 min)

> **Tu sautes cette étape ?** Épingle quand même les trois images, puis passe à l'étape 2 :
>
> ```bash
> # Épingler postgres, backend et frontend sur les digests en cours d'exécution
> ecrire_digests "16-alpine@$(digest_campus campus-postgres)"
> # Déployer (PostgreSQL repart d'une base vide, le backend la recrée)
> deployer_campus
> kubectl rollout status deployment/campus-postgres -n campus --timeout=180s
> kubectl rollout restart deployment/campus-backend -n campus
> kubectl rollout status deployment/campus-backend -n campus --timeout=240s
> campus_pf
> ```

Crée une candidature témoin :

```bash
# Créer la candidature « Temoin Module5 »
candidature_temoin
# La compter (attendu : 1)
compter_temoin
```

Compare la version exécutée avec le dernier correctif publié :

**Windows (PowerShell)**

```powershell
# Version exécutée dans le cluster
kubectl exec -n campus deploy/campus-postgres -- postgres --version
# Dernier correctif de postgres:16-alpine, avec son digest (tiré par Docker Desktop)
$CIBLE = cible_postgres
$CIBLE
```

**Linux / macOS (Bash)**

```bash
# Version exécutée dans le cluster
kubectl exec -n campus deploy/campus-postgres -- postgres --version
# Dernier correctif de postgres:16-alpine, avec son digest (tiré par Docker)
CIBLE=$(cible_postgres)
echo $CIBLE
```

> **💡** Si la version exécutée est déjà la dernière (même digest), la mise à jour se limite à l'épinglage : c'est normal, et c'est ce qui empêchera la dérive au prochain redémarrage.

Scanne la cible, épingle les trois images et déploie :

```bash
# CVE graves de la version cible
trivy image --quiet --scanners vuln --severity HIGH,CRITICAL "postgres:$CIBLE"
# Épingler postgres (version cible), backend et frontend
ecrire_digests $CIBLE
# Déployer
deployer_campus
kubectl rollout status deployment/campus-postgres -n campus --timeout=180s
kubectl rollout status deployment/campus-frontend -n campus --timeout=120s
# Le frontend a redémarré : relancer le port-forward
campus_pf
```

**Résultat attendu :** `api: 500`. Le nouveau pod PostgreSQL est parti d'un `emptyDir` **vide** : plus de tables. Redémarre le backend (il recrée le schéma et les données de démonstration) et cherche ta candidature :

```bash
# Redémarrer le backend
kubectl rollout restart deployment/campus-backend -n campus
kubectl rollout status deployment/campus-backend -n campus --timeout=240s
# Compter la candidature témoin (attendu : 0)
compter_temoin
```

> **Constat pour le plan :** sur l'architecture livrée, **toute** maintenance de PostgreSQL (correctif, drain, redémarrage) détruit les données. Un correctif devient un incident, et les équipes cessent de patcher. Mesures : StatefulSet + PersistentVolumeClaim, sauvegarde testée **avant** chaque mise à jour, puis réplication.

> **❓ À toi de répondre**
> Le durcissement de l'atelier 12 a-t-il aggravé, réduit ou laissé inchangé ce risque de perte de données ?

### Étape 2 — Planifier la mise à jour du cluster

Ouvre un shell sur le nœud `k8s-control` (pod de débogage, comme à l'atelier 06) :

```bash
# Shell root sur k8s-control
kubectl debug node/k8s-control -it --profile=sysadmin --image=ubuntu:24.04 -- chroot /host bash
```

Dans ce shell (invite `root@k8s-control`), demande le plan de mise à jour (lecture seule) :

```bash
# Version de kubeadm
kubeadm version -o short
# Composants du control plane, version actuelle et version cible
kubeadm upgrade plan
# Versions de kubeadm disponibles dans le dépôt apt
apt-cache madison kubeadm | head -3
# Quitter le shell du nœud
exit
```

Supprime ensuite le pod de débogage (il est privilégié) :

```bash
# Supprimer les pods node-debugger terminés (namespace default)
kubectl delete pod -n default --field-selector status.phase==Succeeded
```

**Résultat attendu :** `kubeadm upgrade plan` liste l'API server, le controller-manager, le scheduler, kube-proxy, CoreDNS et etcd, leur version et la cible, et rappelle que les **kubelets** se mettent à jour à part.

Lis la procédure ; **ne l'exécute pas** (≈ 30 min par nœud) :

| Ordre | Où | Action |
| :--- | :--- | :--- |
| 0 | `k8s-control` | Sauvegarder etcd (`etcdctl snapshot save`), relire les notes de version |
| 1 | `k8s-control` | Installer le kubeadm cible, `kubeadm upgrade plan`, puis `kubeadm upgrade apply v1.30.Z` |
| 2 | `k8s-control` | `kubectl drain`, mettre à jour `kubelet` et `kubectl`, redémarrer kubelet, `kubectl uncordon` |
| 3 | Chaque worker, **un par un** | `kubectl drain`, `kubeadm upgrade node`, mettre à jour `kubelet`, `kubectl uncordon` |

> **Règles :** une version **mineure à la fois** (1.30 → 1.31 → 1.32) ; control plane d'abord, nœuds ensuite ; les correctifs (1.30.x) dès leur sortie.

> **❓ À toi de répondre**
> Pourquoi la sauvegarde d'etcd est-elle l'étape 0, et pas une option ?

### Étape 3 — Drainer un worker sous la protection des PDB

Choisis le worker qui **n'héberge pas** PostgreSQL (l'étape 1 a montré pourquoi) :

**Windows (PowerShell)**

```powershell
# Nœud de PostgreSQL, et worker à mettre en maintenance
$PG_NODE = noeud_postgres
$NODE = noeud_maintenance
"PostgreSQL sur $PG_NODE ; maintenance de $NODE"
```

**Linux / macOS (Bash)**

```bash
# Nœud de PostgreSQL, et worker à mettre en maintenance
PG_NODE=$(noeud_postgres)
NODE=$(noeud_maintenance)
echo "PostgreSQL sur $PG_NODE ; maintenance de $NODE"
```

Le port-forward est attaché à **un seul** pod frontend : s'il est évincé, la mesure tombe alors que le service tient. La sonde tourne donc **dans le cluster**, depuis `autre-equipe`, sur le nœud qui reste en service. Mais la NetworkPolicy `frontend` la refuserait : il faut une ouverture **temporaire**.

Ouvre `~/campus-app/securite/module5/netpol-sonde.yaml` dans VS Code.

> **❓ À toi de répondre**
> Quels pods ont le droit de joindre le frontend avec cette politique, et sur quel port ? Pourquoi faut-il **à la fois** `namespaceSelector` et `podSelector` dans le même élément ?

Applique l'ouverture, lance la sonde, puis draine :

```bash
# Ouverture temporaire pour la sonde
kubectl apply -f $HOME/campus-app/securite/module5/netpol-sonde.yaml
# Sonde dans autre-equipe, épinglée sur le nœud de PostgreSQL (qui reste en service)
lancer_sonde_noeud $PG_NODE
# Drainer le worker (les PDB ralentissent les évictions si besoin)
kubectl drain $NODE --ignore-daemonsets --delete-emptydir-data --timeout=300s
# Le nœud est en SchedulingDisabled, ses pods sont partis
kubectl get pods -n campus -o wide
```

**Résultat attendu :** le nœud passe en `Ready,SchedulingDisabled`. Le message `Cannot evict pod as it would violate the pod's disruption budget` peut apparaître : `drain` attend que le remplaçant soit prêt, puis réessaie. C'est le PDB qui protège le service.

> **⚠️** `--delete-emptydir-data` est sans conséquence ici (`/tmp`). Sur le nœud de PostgreSQL, il aurait effacé la base.

Réintègre le nœud, lis la sonde et referme l'ouverture :

```bash
# Remettre le nœud en service
kubectl uncordon $NODE
# Codes vus par la sonde (attendu : uniquement 200)
bilan_sonde_noeud
# Supprimer la sonde et l'ouverture temporaire
kubectl delete pod sonde -n autre-equipe
kubectl delete -f $HOME/campus-app/securite/module5/netpol-sonde.yaml
# Répartir à nouveau les pods sur les deux workers
kubectl rollout restart deployment/campus-backend deployment/campus-frontend -n campus
# Vérifier : 6 NetworkPolicies, aucun nœud en SchedulingDisabled
kubectl get networkpolicy -n campus
kubectl get nodes
```

**Résultat attendu :** la sonde ne voit que des `200`, à une ou deux réponses près (`000` ou `502` au moment précis où un pod frontend s'arrête). Le service, lui, n'a jamais été coupé.

> **❓ À toi de répondre**
> 1. Pourquoi un PDB mal dimensionné peut-il devenir un risque de sécurité ?
   *(Exemple vécu : un PDB `minAvailable: 1` sur un composant à un seul réplica, comme Gatekeeper par défaut, bloque **tout** drain du nœud qui l'héberge : les correctifs du nœud sont alors repoussés.)*
> 2. Que se serait-il passé si tu avais oublié l'`uncordon` ?

<details>
<summary><strong>💡 Indice : la sonde ne renvoie que des <code>000</code></strong></summary>

L'ouverture temporaire n'est pas appliquée, ou le pod ne porte pas le label `run=sonde` (`kubectl get pod sonde -n autre-equipe --show-labels`). Supprime le pod, corrige, puis relance-le **avant** le drain.

</details>

<details>
<summary><strong>💡 Indice : drain bloqué ou interrompu</strong></summary>

Un PDB à `ALLOWED DISRUPTIONS 0` bloque l'éviction (`kubectl get pdb -n campus`). C'est le cas quand le remplaçant d'un pod évincé reste `Pending` : l'autre worker est plein (`kubectl describe node <worker>`, section « Allocated resources »). Le starter libère pourtant les ressources des modules précédents : préviens le formateur. Pour tout remettre en ordre :

```bash
# Remettre tous les nœuds en service, supprimer la sonde et l'ouverture
kubectl get nodes -o name | ForEach-Object { kubectl uncordon $_ }      # PowerShell
for n in $(kubectl get nodes -o name); do kubectl uncordon $n; done      # Bash
kubectl delete pod sonde -n autre-equipe --ignore-not-found
kubectl delete networkpolicy temp-sonde-maintenance -n campus --ignore-not-found
```

</details>

---

## Points clés

- Un tag est mobile, un digest est immuable : on scanne, on déploie et on audite des digests.
- La priorité d'une CVE dépend de sa sévérité, de son exploitabilité, de l'exposition et de l'existence d'un correctif.
- Rolling update, readinessProbe, PDB et réplicas répartis rendent les mises à jour invisibles ; un composant avec état sur `emptyDir` les rend destructrices.
- Le retour arrière se fait avec l'outil qui a déployé (`helm rollback`).
- Kubernetes se met à jour une mineure à la fois, control plane d'abord, nœuds un par un.

## Critères de validation

- [ ] `securite/module5/inventaire.txt` et `cve-avant.txt` existent ; `PRIORISATION-CVE.md` a ses trois lignes complétées.
- [ ] Les deux bilans de sonde (`maj`, `echec`) ne comptent que des `200` ; `helm history` montre la révision ratée puis le rollback.
- [ ] `values-digests.yaml` référence les trois images par digest (`@sha256:`).
- [ ] Le drain a abouti, la sonde n'a vu que des `200`, l'ouverture temporaire est supprimée et aucun nœud n'est en `SchedulingDisabled`.

## Et après ?

L'atelier 14 audite le cluster, Docker, le chart et les images, puis construit le plan de durcissement final. Son starter recrée cet état et **conserve** ta fiche `PRIORISATION-CVE.md` : complète-la avant de passer à l'atelier 14.

<details>
<summary><strong>Nettoyage complet (si tu t'arrêtes ici)</strong></summary>

```bash
# Supprimer la release et les namespaces de l'atelier
helm uninstall campus -n campus
kubectl delete namespace campus autre-equipe --ignore-not-found
# Aucun nœud ne doit rester en SchedulingDisabled
kubectl get nodes
```

</details>
