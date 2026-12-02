# Atelier fil rouge du Module 4 — Définir une chaîne de contrôle de sécurité de la build à la production

**Objectifs pédagogiques**

- assembler **en autonomie** une chaîne de contrôle de la build à la production : analyses avant build, scan d'image, analyse du chart et du Terraform, déploiement par digest ;
- réduire les droits du pipeline (permissions, identité CI minimale, aucun kubeconfig dans GitHub) ;
- relier la chaîne au cluster : admission, détection Falco, audit, alertes ;
- documenter la chaîne dans un livrable et la prouver par une auto-évaluation.

**La règle :** une chaîne vaut par ses **seuils bloquants**, par la **traçabilité** de chaque mise en production, et par ce qui tient encore quand on la **contourne** (admission, détection, alerte).

**Le scénario.** L'équipe livre campus-app par un pipeline **naïf** : kubeconfig administrateur dans GitHub, actions non épinglées, aucun contrôle avant la production. Tu repars de l'état de fin de l'atelier 11 : supervision et audit en place, Falco qui route ses alertes vers Loki, campus-app redéployé avec le chart durci. À toi de transformer ce pipeline en une chaîne de contrôles bloquants, et de la relier au cluster.

> **🖥️ Où taper les commandes ?**
> Sur **ton poste**, le cluster étant piloté à distance. Les fonctions de `env` (`logql`, `promql`, `pf_loki`…) sont les mêmes en PowerShell et en Bash. Ton dépôt de travail est `~/campus-devsecops` (`$HOME\campus-devsecops` sous Windows).

---

## Étape 0 — Préparer l'environnement

**Windows (PowerShell)**

```powershell
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
$env:KUBECONFIG = "$PWD\labs\00-Installation-Cluster\terraform\kubeconfig.yaml"
# Aller dans le dossier de l'atelier
cd "labs\03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision\Atelier-Fil-Rouge-Module-4-Chaine-Controle"
# Installer gh, tfsec, les lanceurs Kubesec et Checkov, Hadolint, les dépôts Helm
.\scripts\starter\01-installer-prerequis.ps1
# Recréer l'état de fin de l'atelier 11 (supervision, audit, Falco, chart durci) : 10 à 15 min
.\scripts\starter\02-preparer-environnement.ps1
# Charger les fonctions (campus_pf, logql, promql…)
. .\scripts\starter\env.ps1
```

**Linux / macOS (Bash)**

```bash
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
export KUBECONFIG=$PWD/labs/00-Installation-Cluster/terraform/kubeconfig.yaml
# Aller dans le dossier de l'atelier
cd "labs/03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision/Atelier-Fil-Rouge-Module-4-Chaine-Controle"
# Installer gh, tfsec, les lanceurs Kubesec et Checkov, Hadolint, les dépôts Helm
bash scripts/starter/01-installer-prerequis.sh
# Rendre les outils installés visibles dans ce terminal
export PATH="$HOME/.formation-securite/bin:$PATH"
# Recréer l'état de fin de l'atelier 11 (supervision, audit, Falco, chart durci) : 10 à 15 min
bash scripts/starter/02-preparer-environnement.sh
# Charger les fonctions (campus_pf, logql, promql…)
source scripts/starter/env.sh
```

▶️ **À faire :** ouvre les accès à l'application, à Loki et à Prometheus :

```bash
# Application sur http://localhost:8080
campus_pf
# Loki (attendu : ready)
pf_loki
# Prometheus, puis les deux cibles campus (attendu : => 1)
pf_prometheus
promql 'up{namespace="campus"}'
```

<details>
<summary>🔧 Ce que font <code>campus_pf</code>, <code>pf_loki</code> et <code>pf_prometheus</code></summary>

```bash
# Tunnel localhost:8080 vers le Service campus-frontend, en arrière-plan
kubectl port-forward svc/campus-frontend 8080:8080 -n campus &
# Tunnel localhost:3100 vers le Service loki du namespace monitoring, en arrière-plan
kubectl port-forward -n monitoring svc/loki 3100:3100 &
# Laisser aux tunnels le temps de s'ouvrir
sleep 3
# Loki est-il prêt ? (attendu : ready)
curl -s http://localhost:3100/ready
# Tunnel localhost:9090 vers le Service Prometheus de kube-prometheus-stack, en arrière-plan
kubectl port-forward -n monitoring svc/kube-prometheus-stack-prometheus 9090:9090 &
```

</details>

<details>
<summary>🔧 Ce que fait <code>promql</code></summary>

```bash
# Envoyer la requête à l'API de Prometheus (tunnel 9090), puis afficher chaque série : ses labels => sa valeur
curl -s -G http://localhost:9090/api/v1/query --data-urlencode 'query=up{namespace="campus"}' | jq -r '.data.result[] | "\(.metric | del(.__name__) | tostring) => \(.value[1])"'
```

</details>

**Résultat attendu :** `info : audit de l'API server actif`, `ok : … alerte(s) Falco campus dans Loki`, puis `==> Environnement prêt pour l'atelier fil rouge du Module 4`, `frontend: 200  api: 200`, `ready`, et deux cibles à `1` (attends 45 s si le ServiceMonitor vient d'être appliqué).

▶️ **À faire :** ouvre `~/campus-app` dans **VS Code**. Fichiers utiles, dans `securite/module4/` :

| Fichier | Rôle |
| :--- | :--- |
| `chaine/chaine-securite.yml` | Pipeline **naïf** livré par l'équipe, **volontairement non sécurisé** |
| `chaine/CHAINE-CONTROLE.md` | Gabarit du livrable, **à compléter** |
| `terraform-corrige/`, `politiques/`, `.checkov.yaml` | Terraform corrigé, politique Checkov maison et exceptions de l'atelier 09 |
| `campus-alertes.yaml` | Règles d'alerte `campus-securite` de l'atelier 10 : un modèle pour ta propre règle |

Le chart durci des ateliers 08-09 est dans `campus-chart/`. Ton dépôt `~/campus-devsecops`, s'il existe déjà, n'est pas touché par le starter.

<details>
<summary><strong>Repartir de zéro</strong></summary>

Relance `02-preparer-environnement` : il recrée campus-app (chart durci, sans identité CI ni label Pod Security), et garde la supervision, l'audit et Falco. Pour repartir d'un dépôt vierge, renomme `~/campus-devsecops` avant l'étape 1.

</details>

---

## Exercice 1 — Assembler en autonomie la chaîne de contrôle

**Livrable évalué :** un dépôt local `~/campus-devsecops` dont les workflows satisfont le cahier des charges, un cluster dont les maillons sont en place, et `CHAINE-CONTROLE.md` complété : **`Résultat : 14 OK, 0 KO`** à `verifier-chaine`.

```mermaid
flowchart LR
  A[Commit / PR] --> B[Avant build<br/>Hadolint, Trivy config]
  A --> C[Configurations<br/>helm template, Kubesec,<br/>Checkov, tfsec]
  B --> D[Image<br/>build, Trivy image,<br/>push GHCR par digest]
  C --> D
  D --> E[Déploiement<br/>approbation, digest,<br/>identité CI minimale]
  E --> F[Admission<br/>Pod Security restricted]
  F --> G[Exécution<br/>Falco vers Loki]
  G --> H[Supervision<br/>audit, événements,<br/>alertes Prometheus]
  D -.-> I[Rescan quotidien<br/>des images en production]
```

### Étape 1 — Préparer le dépôt et mesurer l'état de départ

▶️ **À faire :** ouvre `securite/module4/chaine/chaine-securite.yml` : c'est le pipeline **naïf** livré par l'équipe.

> **⭐ 🕵️ Enquête** — relève tout ce qui est dangereux dans ce pipeline (secrets, tags, permissions, déploiement).

▶️ **À faire :** prépare le dépôt local `campus-devsecops`, à partir de ta copie de campus-app :

```bash
# Créer le dépôt local et s'y placer (popd ramènera dans le dossier de l'atelier)
mkdir $HOME/campus-devsecops
pushd $HOME/campus-devsecops
git init -b main
# Le code, le chart durci, le Terraform corrigé, les politiques et les exceptions
cp -r $HOME/campus-app/backend .
cp -r $HOME/campus-app/frontend .
cp -r $HOME/campus-app/campus-chart .
cp -r $HOME/campus-app/securite/module4/terraform-corrige terraform
cp -r $HOME/campus-app/securite/module4/politiques .
cp $HOME/campus-app/securite/module4/.checkov.yaml .
# Le pipeline naïf et le gabarit du livrable
mkdir .github
mkdir .github/workflows
cp $HOME/campus-app/securite/module4/chaine/chaine-securite.yml .github/workflows/
cp $HOME/campus-app/securite/module4/chaine/CHAINE-CONTROLE.md .
# Revenir dans le dossier de l'atelier
popd
```

▶️ **À faire :** crée aussi, dans VS Code, un fichier vide `.trivyignore` à la racine de `~/campus-devsecops`, puis mesure l'état de départ avec l'auto-évaluation (elle ne modifie rien) :

**Windows (PowerShell)**

```powershell
# Auto-évaluation du dépôt (lancée par Git Bash)
.\scripts\verifier-chaine.ps1 $HOME\campus-devsecops
```

**Linux / macOS (Bash)**

```bash
# Auto-évaluation du dépôt
bash scripts/verifier-chaine.sh ~/campus-devsecops
```

**Résultat attendu :** `Résultat : 2 OK, 12 KO`. Seuls `C11` (Falco a routé les alertes vers Loki) et `C12` (audit actif) sont au vert. Sous chaque `[KO]`, la ligne `->` donne le **premier** écart.

### Étape 2 — Compléter la chaîne selon le cahier des charges

| N° | Exigence | Déjà pratiqué à |
| :--- | :--- | :--- |
| C1 | **Avant build** : Hadolint v2.15.1 (seuil `--failure-threshold`) et Trivy config (HIGH et CRITICAL, bloquant) sur `backend/Dockerfile` ; ce Dockerfile passe Hadolint et son étape finale tourne sous un `USER` non-root | Ateliers 02 et 04 |
| C2 | **Image** : Trivy 0.76.2 bloque sur CRITICAL corrigeable **avant** toute publication ; publication sur GHCR seulement depuis `main`, digest relevé ; un workflow `schedule:` rescanne chaque jour ; toute entrée de `.trivyignore` est justifiée et datée (`exp:`) | Ateliers 03 et 04 |
| C3 | **Chart** : rendu avec `values-securise.yaml` et un mot de passe factice ; refus d'un mot de passe dans les `values*.yaml` ; Kubesec ≥ 10 par Deployment ; Checkov avec `.checkov.yaml` ; exceptions justifiées ; `ingress.backendDirect: false` | Ateliers 07 et 09 |
| C4 | **IaC** : tfsec 1.28.14 (`--minimum-severity HIGH`) et `CKV2_CAMPUS_1` sur `terraform/`, et le Terraform les passe | Atelier 09 |
| C5 | **Épinglage** : actions en `vX.Y.Z` ou par SHA, runner versionné, aucune image `:latest`, versions des 5 outils écrites ; `.github/dependabot.yml` couvre `github-actions` | Ateliers 03 et 04 |
| C6 | **Permissions** : `permissions:` en lecture seule dans **chaque** workflow ; l'écriture job par job, là où elle sert | Atelier 04 |
| C7 | **Aucun secret** : `.gitignore` exclut `*.pem`, `*.tfstate*`, `kubeconfig*`, `.env` ; aucun fichier suivi ne contient de secret | Ateliers 03 et 04 |
| C8 | **Déploiement** : un job `needs:` les contrôles, soumis à l'environnement `production`, transmet l'image **par digest** ; aucun kubeconfig dans GitHub ; dans le cluster, `campus-ci-deployer` ne peut que mettre à jour un Deployment de `campus` | Atelier 06 |
| C9 | **Production** : `campus` tourne avec le chart durci (non-root, 7 NetworkPolicies, Ingress sans route directe), et **chaque image est désignée par son digest** | Atelier 11, exercice 3 ; atelier 03 |
| C10 | **Admission** : un pod privilégié est **refusé** dans `campus` | Ateliers 07 et 08 |
| C11 | **Exécution** : Falco prêt sur chaque nœud avec les 2 règles campus, Falcosidekick prêt, alertes campus dans Loki | Atelier 11, exercices 1 et 2 |
| C12 | **Traces** : audit de l'API server actif, event-exporter en marche | Atelier 10 |
| C13 | **Alertes** : groupe `campus-securite` chargé (3 règles `ok`), cibles campus à `1`, et **une nouvelle règle** qui se déclenche quand l'admission refuse un pod | Atelier 10 |
| C14 | **Livrable** : `CHAINE-CONTROLE.md` garde les sections, au moins 12 points de contrôle numérotés, plus aucun texte entre chevrons ni « … », cite chaque outil et l'admission, et il est **commité** | Atelier 05 ; atelier fil rouge du Module 3 |

▶️ **À faire :** complète la chaîne en trois passes, et relance l'auto-évaluation après chacune :

1. **Le dépôt** (C1 à C8) : corrige `.github/workflows/chaine-securite.yml`, ajoute `.gitignore`, le rescan et Dependabot, corrige `backend/Dockerfile`.
2. **Le cluster** (C8 à C13) : identité CI, images par digest, admission, règle d'alerte. Range tes manifests dans `~/campus-app/securite/module4/`.
3. **Le livrable** (C14) : complète `CHAINE-CONTROLE.md` à partir de ce que tu as réellement mis en place.

> **⚠️ Ne baisse jamais un seuil et n'ajoute pas d'exception pour faire passer le script.**

<details>
<summary><strong>💡 Indice : où retrouver les briques du pipeline</strong></summary>

- Hadolint, Trivy, `docker save`, la porte d'image et le digest : `image-backend.yml` de l'atelier 04. Le rescan : `rescan-production.yml` ; Dependabot : `dependabot.yml`.
- Le rendu du chart, Kubesec, Checkov et tfsec : les commandes de l'atelier 09, dans des jobs `run:`. Sur un runner Linux, Kubesec et tfsec se téléchargent avec vérification de l'empreinte ; Checkov s'installe avec `pipx install checkov==3.4.0`.
- L'ordre des jobs se règle avec `needs:`.

</details>

<details>
<summary><strong>💡 Indice : C8 — déployer sans donner le cluster à GitHub</strong></summary>

Le job de déploiement peut se limiter à **tracer** l'image approuvée (digest, commit, approbateur) dans le résumé du run ; la mise à jour se fait depuis le réseau d'administration, avec le jeton court de `campus-ci-deployer`. Le digest sort du job `image` par un `outputs:`.

</details>

<details>
<summary><strong>💡 Indice : C9 — désigner les images en marche par leur digest</strong></summary>

Le digest de l'image qui tourne est dans `status.containerStatuses[0].imageID` de chaque pod. Une valeur de tag de la forme `<tag>@sha256:<digest>` donne une référence valide au chart. `helm upgrade … --reuse-values` garde la surcouche et le mot de passe.

</details>

<details>
<summary><strong>💡 Indice : C10 et C13 — refuser, puis alerter sur le refus</strong></summary>

Un label Pod Security Admission sur `campus` (atelier 07) refuse le pod privilégié. L'API server compte chaque évaluation dans `pod_security_evaluations_total` (`decision`, `mode`) : vérifie-la avec `promql 'sum by (decision, mode) (pod_security_evaluations_total)'`, puis écris une `PrometheusRule` sur `decision="deny"` et `mode="enforce"`, sur le modèle de `campus-alertes.yaml`.

</details>

<details>
<summary><strong>💡 Indice : C11 est KO alors que Falco tourne</strong></summary>

Le script cherche des alertes campus dans Loki sur les **6 dernières heures**. Rejoue un geste détecté : `kubectl exec -it -n campus deploy/campus-backend -- sh`, puis `exit`.

</details>

### Étape 3 — Prouver la conformité et publier le livrable

▶️ **À faire :** complète toutes les cases de `CHAINE-CONTROLE.md`, vérifie qu'aucun fichier sensible ne sera commité, commite, puis relance l'auto-évaluation :

```bash
# Se placer dans le dépôt
pushd $HOME/campus-devsecops
# Fichiers qui seraient commités : aucun kubeconfig, .pem, .env ni tfstate ne doit apparaître
git status --short --untracked-files=all
# Tout commiter
git add -A
git commit -m "chaine de controle campus : pipeline, livrable"
# Revenir dans le dossier de l'atelier
popd
```

**Résultat attendu :** l'auto-évaluation (même commande qu'à l'étape 1) affiche `Résultat : 14 OK, 0 KO` et `Tous les voyants sont au vert`.

> **⭐ ⚖️ Tu tranches** — pourquoi le job de déploiement ne fait-il pas lui-même le `helm upgrade` ?
> A) GitHub ne sait pas lancer Helm · B) il faudrait confier un kubeconfig à GitHub et ouvrir l'API server aux runners · C) Helm serait trop lent sur un runner
>
> **⭐ 💥 Et si… quelqu'un déployait campus depuis son poste ?** L'admission (C10) n'est pas dans le pipeline : pourquoi la chaîne doit-elle la citer ? Que se passerait-il alors ?

### Étape 4 — Voir la chaîne bloquer sur GitHub (facultatif)

▶️ **À faire :** connecte-toi à GitHub avec `gh`, puis crée le dépôt **public** (les règles d'approbation sont gratuites sur un dépôt public, et ce dépôt ne contient aucun secret) :

```bash
# Se connecter à GitHub (navigateur)
gh auth login
# Créer le dépôt public et pousser main : la chaîne démarre
gh repo create campus-devsecops --public --source . --remote origin --push
# Suivre l'exécution
gh run watch
# Lire l'erreur du job en échec
gh run view --log-failed
```

▶️ **À faire :** crée l'environnement `production` avec toi comme approbateur : **Settings → Environments → New environment → `production` → Required reviewers → Save protection rules**.

**Résultat attendu au premier passage :** la chaîne **échoue**, très probablement sur les dépendances du backend (Trivy : CRITICAL sur PostgreSQL 42.6.0 et Tomcat).

▶️ **À faire :** applique la correction de l'atelier 03 (Spring Boot 3.5.16, surcharges, exception datée sur Spring MVC), repousse jusqu'au vert, puis approuve le déploiement : **Actions → le run → Review deployments → production → Approve and deploy**.

<details>
<summary><strong>💡 Indice : le run échoue sur un autre contrôle</strong></summary>

Lis la **première** erreur. Cas fréquents :

- `TOOMANYREQUESTS` au téléchargement de la base Trivy : ajoute `--db-repository public.ecr.aws/aquasecurity/trivy-db:2` ;
- `remote Maven repository returned 429` pendant `trivy fs` : monte le cache de `mvn verify` dans le conteneur Trivy (`-v "$HOME/.m2:/root/.m2:ro"`) ;
- `denied: permission_denied: write_package` : le package GHCR appartient à un autre dépôt ; nomme l'image `ghcr.io/${GITHUB_REPOSITORY,,}/backend`.

On corrige la cause, on ne baisse jamais le seuil.

</details>

<details>
<summary>💬 Pour aller plus loin : 4 questions d'approfondissement</summary>

> **🎭 Dans la peau de l'attaquant** *(étape 1)* — tu as compromis `actions/checkout@main`, ou n'importe quelle action tierce du pipeline. Qu'obtiens-tu ?

> **🎭 Dans la peau de l'attaquant** *(étape 1)* — `C11` et `C12` sont verts : tu seras détecté et tracé. Pourquoi cela ne suffit-il pas à t'arrêter ?

> **🪤 Question piège** *(étape 3)* — 14 `OK`, donc tout est prouvé ? Cite deux exigences qu'ils **ne prouvent pas** complètement, et comment tu les prouverais.

> **💥 Et si… une CVE CRITICAL sans correctif touchait une dépendance ?** *(étape 4)* Le seuil Trivy est « CRITICAL **corrigeable** » : que se passe-t-il ce jour-là ? Qui décide ?

</details>

---

## Ce qui vient de se passer

Tu as pris campus-app tel qu'il partirait en production et tu l'as fait passer par toute la chaîne. En amont (atelier 09), les scanners ont jugé le rendu du chart et le Terraform. En aval (ateliers 10 et 11), chaque geste de l'attaquant a laissé une trace dans au moins une source centralisée, et le chart durci a rendu ces gestes **inefficaces** sans les rendre **invisibles**. Enfin, tu as assemblé seul la chaîne complète : un pipeline naïf est devenu une suite de contrôles bloquants qui publie par digest, une identité CI minimale, une admission qui refuse ce qui contourne le pipeline, et des alertes qui disent qui réagit.

## Points clés

- Une chaîne vaut par ses **seuils bloquants**, sa **traçabilité**, et ce qui tient quand on la contourne.
- Le pipeline ne détient pas le cluster : il publie une image par digest, la mise à jour passe par une identité CI minimale.
- L'admission est le dernier contrôle, appliqué quel que soit le chemin de déploiement ; une alerte prévient quand elle refuse.
- Un contrôle se prouve par son effet (un seuil qui bloque, un refus, une alerte reçue), pas par sa présence dans un fichier.

## Questions de réflexion

1. Le frontend relaie encore `/actuator/prometheus` au public. Quelle correction, dans quel fichier ?
2. Tu as accepté `CKV_K8S_35` (secret en variable d'environnement). Quel risque concret, et comment le supprimer ?
3. Les audit logs restent sur le disque du control plane. Que pourrait faire un administrateur malveillant ?
4. Quelles alertes réveilleraient quelqu'un la nuit, lesquelles attendraient le lendemain ?

## 🧠 Quiz de fin de module 4

1. À l'atelier 09, pourquoi Kubesec et Checkov analysent-ils le rendu de `helm template` avec `values-securise.yaml`, plutôt que les templates du chart ?
   A) c'est le rendu, avec les valeurs de l'environnement cible, qui arrive dans le cluster · B) les templates contiennent le mot de passe en clair · C) le rendu s'analyse plus vite
2. Le chart d'origine de campus-app obtient `4` à Kubesec pour chaque Deployment. Qu'en conclus-tu ?
   A) il passe le seuil classique (score ≥ 1), il est donc assez durci · B) Kubesec ne note que les Deployments exposés par l'Ingress · C) ces 4 points viennent seulement des `requests` et `limits` : le seuil de la chaîne doit être plus haut (≥ 10)
3. Dans la politique d'audit de l'atelier 10, pourquoi les Secrets sont-ils journalisés au niveau `Metadata` ?
   A) pour réduire la taille du journal sans perdre d'information · B) pour savoir qui a lu quel Secret, sans écrire sa valeur dans le journal · C) parce qu'aucun autre niveau n'existe pour les Secrets
4. Pendant l'attaque de l'atelier 11, quelle source a vu la lecture de `/etc/shadow` dans le pod `campus-backend` ?
   A) l'audit de l'API server · B) Prometheus, par les règles `campus-securite` · C) Falco, qui observe les appels système sur le nœud
5. Dans ta chaîne de contrôle, pourquoi l'admission (un pod privilégié refusé dans `campus`) reste-t-elle indispensable, même avec un pipeline au vert ?
   A) elle remplace le scan Trivy des images · B) un déploiement lancé depuis un poste contourne le pipeline : l'admission s'applique quel que soit le chemin · C) elle évite les fausses alertes de Falco

## Critères de validation

- [ ] L'auto-évaluation passe de `2 OK, 12 KO` à `14 OK, 0 KO`, sans seuil baissé ni exception ajoutée pour la faire passer.
- [ ] `campus-ci-deployer` ne peut que mettre à jour un Deployment de `campus`, et les trois images de campus sont désignées par digest.
- [ ] Un pod privilégié est refusé dans `campus`, et une règle d'alerte se déclenche sur ce refus.
- [ ] `CHAINE-CONTROLE.md` est complété et commité.

## Et après ?

Le Module 5 repart des risques du Module 1 et de ta chaîne : cloisonnement, mises à jour, audits réguliers, plan de durcissement. Garde `~/campus-app/securite/module4/` et le dépôt `campus-devsecops`.

<details>
<summary><strong>Nettoyage de fin du Module 4</strong></summary>

Sur `k8s-control` (shell de débogage), restaure le manifest d'avant l'audit (ton shell se coupe) :

```bash
# Restaurer le manifest d'avant l'audit
cp /root/kube-apiserver.yaml.avant-audit /etc/kubernetes/manifests/kube-apiserver.yaml
```

Puis, sur ton poste, une fois l'API server revenu :

```bash
# Désinstaller Falco, la supervision et campus-app
helm uninstall falco -n falco
helm uninstall kube-prometheus-stack -n monitoring
helm uninstall loki -n monitoring
helm uninstall campus -n campus
# Supprimer leurs namespaces
kubectl delete ns falco monitoring campus --ignore-not-found
```

Le dépôt GitHub peut être supprimé après l'évaluation : `gh repo delete campus-devsecops`.

</details>
