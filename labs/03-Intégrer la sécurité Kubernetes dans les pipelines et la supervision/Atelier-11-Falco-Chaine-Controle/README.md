# Atelier 11 — Atelier fil rouge : détection Falco et chaîne de contrôle de la build à la production

> **Module 4** · **Objectifs 3 et 4** · **Jour 3** · **≈ 95 min** · 🎯 **Atelier fil rouge du Module 4**

**À la fin, tu sauras :**

- détecter à l'exécution les gestes d'un attaquant avec Falco, et router ses alertes vers Loki ;
- corréler Falco, l'audit de l'API server, les logs et les métriques pour reconstituer une attaque ;
- assembler **en autonomie** une chaîne de contrôle de la build à la production, et la prouver par une auto-évaluation.

**La règle :** une chaîne vaut par ses **seuils bloquants**, par la **traçabilité** de chaque mise en production, et par ce qui tient encore quand on la **contourne** (admission, détection, alerte).

**Le scénario.** Quelqu'un ouvre un shell dans un pod `campus-backend`, lit `/etc/shadow`, lance un pod privilégié et scanne PostgreSQL. À toi de le voir, de le rendre inefficace, puis d'industrialiser les contrôles.

> **🖥️ Où taper les commandes ?**
> Sur **ton poste**, le cluster étant piloté à distance. Les fonctions de `env` (`logql`, `promql`, `surveiller_falco`…) sont les mêmes en PowerShell et en Bash. Quelques commandes se lancent **sur `k8s-control`**, dans un shell de débogage du nœud.

---

## Étape 0 — Préparer l'environnement (≈ 5 min, 10 si la supervision est absente)

**Windows (PowerShell)**

```powershell
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
$env:KUBECONFIG = "$PWD\labs\00-Installation-Cluster\terraform\kubeconfig.yaml"
# Aller dans le dossier de l'atelier
cd "labs\03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision\Atelier-11-Falco-Chaine-Controle"
# Installer gh, tfsec, les lanceurs Kubesec et Checkov, Hadolint, les dépôts Helm
.\scripts\starter\01-installer-prerequis.ps1
# Recréer l'état de fin de l'atelier 10 (supervision, audit) et campus-app d'origine
.\scripts\starter\02-preparer-environnement.ps1
# Charger les fonctions (campus_pf, logql, promql, surveiller_falco…)
. .\scripts\starter\env.ps1
```

**Linux / macOS (Bash)**

```bash
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
export KUBECONFIG=$PWD/labs/00-Installation-Cluster/terraform/kubeconfig.yaml
# Aller dans le dossier de l'atelier
cd "labs/03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision/Atelier-11-Falco-Chaine-Controle"
# Installer gh, tfsec, les lanceurs Kubesec et Checkov, Hadolint, les dépôts Helm
bash scripts/starter/01-installer-prerequis.sh
# Rendre les outils installés visibles dans ce terminal
export PATH="$HOME/.formation-securite/bin:$PATH"
# Recréer l'état de fin de l'atelier 10 (supervision, audit) et campus-app d'origine
bash scripts/starter/02-preparer-environnement.sh
# Charger les fonctions (campus_pf, logql, promql, surveiller_falco…)
source scripts/starter/env.sh
```

Ouvre les accès à l'application, à Loki et à Prometheus :

```bash
# Application sur http://localhost:8080
campus_pf
# Loki (attendu : ready)
pf_loki
# Prometheus, puis les deux cibles campus (attendu : => 1)
pf_prometheus
promql 'up{namespace="campus"}'
```

**Résultat attendu :** `info : audit de l'API server actif`, puis `==> Environnement prêt pour l'atelier 11`, `frontend: 200  api: 200`, `ready`, et deux cibles à `1` (attends 45 s si le ServiceMonitor vient d'être appliqué).

Ouvre `~/campus-app` dans **VS Code**. Fichiers utiles, dans `securite/module4/` : `falco-values.yaml`, `attaque/` (pods de l'attaquant), `chaine/` (pipeline naïf et gabarit de l'exercice 4). Le chart durci des ateliers 08-09 est dans `campus-chart/`.

> **❓ À toi de répondre**
> Pendant l'installation, ouvre `securite/module4/audit/policy.yaml` (copié sur `k8s-control`). Pour chaque geste de l'attaquant (shell, `/etc/shadow`, pod privilégié, scan), qui le verra : Falco, l'audit de l'API server, ou les deux ?

> **⚠️ Contrôles d'admission de l'atelier 08.** Le script retire les contraintes Gatekeeper et recrée `campus` sans label Pod Security : sinon, le pod privilégié de l'exercice 2 serait refusé et tu ne pourrais pas observer la **détection**.

<details>
<summary><strong>Repartir de zéro</strong></summary>

Supprime Falco (`helm uninstall falco -n falco`) et les pods de test, puis relance `02-preparer-environnement` : il remet campus-app d'origine et la supervision.

</details>

---

## Exercice 1 — Installer Falco avec des règles campus et un routage vers Loki (≈ 10 min)

Falco observe les **appels système** de chaque nœud (driver eBPF) et compare chaque action à des règles. Falcosidekick pousse ses alertes dans Loki.

Ouvre `securite/module4/falco-values.yaml`.

> **❓ À toi de répondre**
> 1. Que font les deux règles de `customRules` ? Pourquoi les écrire, alors que Falco a des jeux de règles ?
> 2. Où Falcosidekick envoie-t-il les alertes ?

Installe Falco (une instance par nœud), puis vérifie que tes règles sont chargées :

```bash
# Installer Falco 9.2.1 et Falcosidekick
helm install falco falcosecurity/falco --version 9.2.1 --namespace falco --create-namespace -f $HOME/campus-app/securite/module4/falco-values.yaml --wait --timeout 10m
# Attendre Falco sur les trois nœuds (le driver eBPF peut redémarrer une fois au chargement)
kubectl rollout status daemonset/falco -n falco --timeout=5m
# Un pod falco par nœud (2/2) et un pod falcosidekick
kubectl get pods -n falco
# Règles maison chargées, sans erreur
regles_falco
```

**Résultat attendu :** 3 pods `falco-*` en `2/2 Running`, un `falco-falcosidekick-*`, et `Loading rules from: /etc/falco/rules.d/campus-rules.yaml`.

Ouvre un **second terminal** (avec `KUBECONFIG` et `env` chargés), et laisse-y tourner le flux des alertes qui concernent `campus` :

```bash
# Flux des alertes Falco de campus (Ctrl+C pour arrêter)
surveiller_falco
```

> **❓ À toi de répondre**
> 1. Pourquoi Falco tourne-t-il en DaemonSet ?
> 2. Une alerte qui reste dans `kubectl logs` du nœud attaqué vaut-elle une alerte poussée dans Loki ?

<details>
<summary><strong>💡 Indice : pods <code>falco-*</code> en <code>CrashLoopBackOff</code></strong></summary>

`kubectl logs -n falco <pod> -c falco --previous`. Le driver `modern_ebpf` exige un noyau ≥ 5.8 avec BTF (Ubuntu 22.04 et 24.04 sur EC2). Un message de mémoire : `kubectl top nodes`, puis préviens le formateur.

</details>

---

## Exercice 2 — Attaquer campus-app de l'intérieur et corréler (≈ 20 min)

### Étape 1 — Attaquer campus-backend depuis l'intérieur

Ouvre un shell dans le backend, comme un attaquant qui y a obtenu l'exécution de commandes :

```bash
# Shell interactif dans un pod campus-backend
kubectl exec -it -n campus deploy/campus-backend -- sh
```

Dans ce shell :

```bash
# Qui suis-je ?
id
# Lire le fichier des mots de passe
cat /etc/shadow
# Le jeton de l'API est-il monté ?
ls /var/run/secrets/kubernetes.io/serviceaccount/
# Quitter le shell
exit
```

**Résultat attendu :** `uid=0(root)`, le contenu de `/etc/shadow`, le jeton monté. Dans le terminal de surveillance, en 10 à 15 s : `Terminal shell in container`, puis `Read sensitive file untrusted`.

### Étape 2 — Lancer un pod privilégié et un scan interne

Ouvre `securite/module4/attaque/campus-debug-priv.yaml`, puis crée-le avec un pod ordinaire, pour comparer :

```bash
# Le pod privilégié et un pod ordinaire
kubectl apply -f $HOME/campus-app/securite/module4/attaque/campus-debug-priv.yaml -f $HOME/campus-app/securite/module4/attaque/campus-debug.yaml
# Attendre qu'ils soient prêts
kubectl wait --for=condition=Ready pod/campus-debug-priv pod/campus-debug -n campus --timeout=60s
# Périphériques vus par le pod privilégié
kubectl exec -n campus campus-debug-priv -- sh -c 'ls /dev | wc -l'
# Périphériques vus par le pod ordinaire
kubectl exec -n campus campus-debug -- sh -c 'ls /dev | wc -l'
```

**Résultat attendu :** plusieurs dizaines de périphériques contre une quinzaine, et `Critical  Shell dans un conteneur privilegie` dans le terminal de surveillance.

Simule maintenant la reconnaissance interne d'un attaquant installé dans le namespace :

```bash
# Pod de l'attaquant, avec ses outils réseau
kubectl apply -f $HOME/campus-app/securite/module4/attaque/campus-scan.yaml
kubectl wait --for=condition=Ready pod/campus-scan -n campus --timeout=90s
# Scanner PostgreSQL et le backend
kubectl exec -n campus campus-scan -- nmap -sT -Pn -p 5432,8080 campus-postgres campus-backend
```

**Résultat attendu :** `5432/tcp open postgresql` et `8080/tcp open`, puis `Warning  Outil de reconnaissance reseau dans un conteneur`.

> **❓ À toi de répondre**
> 1. Le pod privilégié a été créé sans refus. Quels contrôles de l'atelier 08 l'auraient empêché ?
> 2. Le shell privilégié est `CRITICAL`, le scan `WARNING`. Défends ce choix.

### Étape 3 — Exploiter les alertes routées et corréler

Retrouve les alertes Falco dans Loki, puis compte-les par priorité :

```bash
# Alertes Falco concernant campus, sur 30 minutes
logql '{source="syscall"} |= "campus"' 30 20
# Nombre d'alertes par priorité
logql_count 'sum by (priority) (count_over_time({source="syscall"} |= "ns=campus" [30m]))'
```

Retrouve enfin **qui** a créé le pod privilégié, dans l'audit de l'API server. Ouvre un shell sur `k8s-control` :

```bash
# Ouvrir un shell root sur le nœud k8s-control
kubectl debug node/k8s-control -it --profile=sysadmin --image=ubuntu:24.04 -- chroot /host bash
```

```bash
# Installer jq sur le nœud (une seule fois)
apt-get install -y -qq jq
# Créations de pods privilégiés dans campus : quand, qui, d'où, code
jq -c 'select(.objectRef.resource=="pods" and .verb=="create" and .objectRef.namespace=="campus") | select([.requestObject.spec.containers[]?.securityContext.privileged] | any) | {quand: .requestReceivedTimestamp, qui: .user.username, depuis: .sourceIPs[0], pod: .objectRef.name, code: .responseStatus.code}' /var/log/kubernetes/audit/audit.log
# Les exec dans les pods (sous-ressource exec)
jq -c 'select(.objectRef.subresource=="exec") | {quand: .requestReceivedTimestamp, qui: .user.username, pod: .objectRef.name}' /var/log/kubernetes/audit/audit.log | tail -5
# Quitter le shell du nœud
exit
```

**Résultat attendu :** `campus-debug-priv` créé par `kubernetes-admin` (code `201`), puis les `exec`. Tu as la chronologie complète : **qui** (audit), **quoi au niveau système** (Falco), **quel effet** (logs et métriques).

> **❓ À toi de répondre**
> Falco a-t-il bloqué l'attaque ? Qu'est-ce qui, dans ce que tu as construit aux ateliers 08 et 09, l'aurait **empêchée** ?

---

## Exercice 3 — Remédier et vérifier (≈ 10 min)

Supprime les pods de test, puis déploie le chart durci avec un mot de passe aléatoire, écrit dans aucun fichier :

```bash
# Supprimer les pods de l'attaquant
kubectl delete pod campus-debug-priv campus-debug campus-scan -n campus
```

**Windows (PowerShell)**

```powershell
# Mot de passe aléatoire de la base
$PG_PASS = -join ((48..57) + (65..90) + (97..122) | Get-Random -Count 24 | ForEach-Object { [char]$_ })
```

**Linux / macOS (Bash)**

```bash
# Mot de passe aléatoire de la base
PG_PASS=$(head -c 18 /dev/urandom | base64 | tr -d '/+=')
```

```bash
# Se placer dans ta copie de l'application
pushd ~/campus-app
# Déployer le chart durci (surcouche et mot de passe)
helm upgrade campus campus-chart -n campus -f campus-chart/values-securise.yaml --set database.credentials.password=$PG_PASS
# Revenir dans le dossier de l'atelier
popd
# Attendre les trois composants
kubectl rollout status deploy/campus-postgres deploy/campus-backend deploy/campus-frontend -n campus --timeout=5m
# Rouvrir l'accès à l'application
campus_pf
# Actuator ne détaille plus rien
curl -s http://localhost:8080/actuator/health
# Prometheus collecte toujours le backend (attendu : deux => 1, après 30 s)
promql 'up{namespace="campus"}'
```

**Vérifie le cloisonnement par le vrai chemin d'entrée.** Le port-forward entre dans le pod par son interface locale : il ne traverse pas les NetworkPolicies. Active l'Ingress du chart, puis compare :

```bash
# Activer l'Ingress (--reuse-values garde la surcouche et le mot de passe)
helm upgrade campus $HOME/campus-app/campus-chart -n campus --reuse-values --set ingress.enabled=true
# Par l'Ingress Traefik (attendu : 200 et 200)
campus_ingress
# Depuis un pod d'un autre namespace (attendu : download timed out)
kubectl run test-netpol -n default --image=busybox:1.37.0 --restart=Never --rm -i --command -- wget -q -T 5 -O /dev/null http://campus-frontend.campus:8080/
```

> **❓ À toi de répondre**
> Lis `kubectl get ingress -n campus -o yaml` : par quels pods passe une requête `/api/dashboard` venue d'Internet, et quelle NetworkPolicy autorise chaque saut ?

Rejoue l'attaque :

```bash
# Utilisateur, /etc/shadow et jeton dans le backend durci
kubectl exec -n campus deploy/campus-backend -- sh -c 'id; cat /etc/shadow; ls /var/run/secrets/kubernetes.io/serviceaccount/'
# Recréer le pod de l'attaquant et rescanner
kubectl apply -f $HOME/campus-app/securite/module4/attaque/campus-scan.yaml
kubectl wait --for=condition=Ready pod/campus-scan -n campus --timeout=90s
kubectl exec -n campus campus-scan -- nmap -sT -Pn -p 5432,8080 campus-postgres campus-backend
kubectl delete pod campus-scan -n campus
```

**Résultat attendu :** `uid=10001`, `Permission denied` sur `/etc/shadow`, plus de jeton, et `5432/tcp filtered`. Le scan est toujours **détecté** par Falco : l'attaque est devenue **inefficace**, pas **invisible**.

> **❓ À toi de répondre**
> 1. Quelle couche a bloqué chaque geste ? Si l'une manquait, laquelle tiendrait encore ?
> 2. Si `promql 'up{namespace="campus"}'` affichait `0`, quelle règle manquerait, et dans quel fichier ?

<details>
<summary><strong>💡 Indice : pods en <code>CrashLoopBackOff</code> ou cibles à 0</strong></summary>

`kubectl logs -n campus deploy/<composant> --previous`. `serviceaccount not found` : le template `serviceaccounts.yaml` manque. Cibles à 0 : `kubectl get networkpolicy -n campus backend-depuis-monitoring`.

</details>

---

## Exercice 4 — Atelier fil rouge : assembler en autonomie la chaîne de contrôle (≈ 50 min)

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

### Étape 1 — Préparer le dépôt et mesurer l'état de départ (≈ 5 min)

Ouvre `securite/module4/chaine/chaine-securite.yml` : c'est le pipeline **naïf** livré par l'équipe.

> **❓ À toi de répondre**
> 1. Relève tout ce qui est dangereux dans ce pipeline (secrets, tags, permissions, déploiement).
> 2. Qu'obtient un attaquant qui compromet `actions/checkout@main`, ou n'importe quelle action tierce ?

Prépare le dépôt :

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

Crée aussi, dans VS Code, un fichier vide `.trivyignore` à la racine de `~/campus-devsecops`. Puis mesure l'état de départ (le script ne modifie rien) :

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

> **❓ À toi de répondre**
> `C11` et `C12` sont verts : la détection et la trace fonctionnent. Pourquoi cela ne suffit-il pas ?

### Étape 2 — Compléter la chaîne selon le cahier des charges (≈ 35 min)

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
| C9 | **Production** : `campus` tourne avec le chart durci (non-root, 7 NetworkPolicies, Ingress sans route directe), et **chaque image est désignée par son digest** | Exercice 3 ; atelier 03 |
| C10 | **Admission** : un pod privilégié est **refusé** dans `campus` | Ateliers 07 et 08 |
| C11 | **Exécution** : Falco prêt sur chaque nœud avec les 2 règles campus, Falcosidekick prêt, alertes campus dans Loki | Exercices 1 et 2 |
| C12 | **Traces** : audit de l'API server actif, event-exporter en marche | Atelier 10 |
| C13 | **Alertes** : groupe `campus-securite` chargé (3 règles `ok`), cibles campus à `1`, et **une nouvelle règle** qui se déclenche quand l'admission refuse un pod | Atelier 10 |
| C14 | **Livrable** : `CHAINE-CONTROLE.md` garde les sections, au moins 12 points de contrôle numérotés, plus aucun texte entre chevrons ni « … », cite chaque outil et l'admission, et il est **commité** | Ateliers 05 et 08 |

Organise-toi en trois passes, en relançant l'auto-évaluation après chacune :

1. **Le dépôt** (C1 à C8, ≈ 20 min) : corrige `.github/workflows/chaine-securite.yml`, ajoute `.gitignore`, le rescan et Dependabot, corrige `backend/Dockerfile`.
2. **Le cluster** (C8 à C13, ≈ 10 min) : identité CI, images par digest, admission, règle d'alerte. Range tes manifests dans `~/campus-app/securite/module4/`.
3. **Le livrable** (C14, ≈ 5 min) : complète `CHAINE-CONTROLE.md` à partir de ce que tu as réellement mis en place.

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

### Étape 3 — Prouver la conformité et publier le livrable (≈ 10 min)

Complète toutes les cases de `CHAINE-CONTROLE.md`, vérifie qu'aucun fichier sensible ne sera commité, commite, puis relance l'auto-évaluation :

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

> **❓ À toi de répondre**
> 1. Pourquoi le job de déploiement ne fait-il pas lui-même le `helm upgrade` ?
> 2. Cite deux exigences que les 14 `OK` **ne prouvent pas** complètement, et comment tu les prouverais.
> 3. L'admission (C10) n'est pas dans le pipeline : pourquoi la chaîne doit-elle la citer ? Que se passerait-il si quelqu'un déployait campus depuis son poste ?

### Étape 4 — Si le temps le permet : voir la chaîne bloquer sur GitHub (≈ 10 min)

Connecte-toi à GitHub avec `gh`, puis crée le dépôt **public** (les règles d'approbation sont gratuites sur un dépôt public, et ce dépôt ne contient aucun secret) :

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

Crée l'environnement `production` avec toi comme approbateur : **Settings → Environments → New environment → `production` → Required reviewers → Save protection rules**.

**Résultat attendu au premier passage :** la chaîne **échoue**, très probablement sur les dépendances du backend (Trivy : CRITICAL sur PostgreSQL 42.6.0 et Tomcat). Applique la correction de l'atelier 03 (Spring Boot 3.5.16, surcharges, exception datée sur Spring MVC), repousse jusqu'au vert, puis approuve le déploiement : **Actions → le run → Review deployments → production → Approve and deploy**.

> **❓ À toi de répondre**
> Le seuil Trivy est « CRITICAL corrigeable ». Que se passe-t-il le jour où une CVE CRITICAL **sans correctif** touche une dépendance ? Qui décide ?

<details>
<summary><strong>💡 Indice : le run échoue sur un autre contrôle</strong></summary>

Lis la **première** erreur. Cas fréquents :

- `TOOMANYREQUESTS` au téléchargement de la base Trivy : ajoute `--db-repository public.ecr.aws/aquasecurity/trivy-db:2` ;
- `remote Maven repository returned 429` pendant `trivy fs` : monte le cache de `mvn verify` dans le conteneur Trivy (`-v "$HOME/.m2:/root/.m2:ro"`) ;
- `denied: permission_denied: write_package` : le package GHCR appartient à un autre dépôt ; nomme l'image `ghcr.io/${GITHUB_REPOSITORY,,}/backend`.

On corrige la cause, on ne baisse jamais le seuil.

</details>

---

## Ce qui vient de se passer

Tu as pris campus-app tel qu'il partirait en production et tu l'as fait passer par toute la chaîne. En amont (atelier 09), les scanners ont jugé le rendu du chart et le Terraform. En aval (ateliers 10 et 11), chaque geste de l'attaquant a laissé une trace dans au moins une source centralisée, et le chart durci a rendu ces gestes **inefficaces** sans les rendre **invisibles**. Enfin, tu as assemblé seul la chaîne complète : un pipeline naïf est devenu une suite de contrôles bloquants qui publie par digest, une identité CI minimale, une admission qui refuse ce qui contourne le pipeline, et des alertes qui disent qui réagit.

## Points clés

- Falco **détecte** mais ne bloque pas : la prévention vient de la configuration et de l'admission.
- Logs (quoi), événements (pourquoi), audit (qui), métriques (combien) et Falco (quel appel système) se complètent.
- Une alerte n'a de valeur que routée hors du nœud attaqué et corrélable.
- Une chaîne vaut par ses **seuils bloquants**, sa **traçabilité**, et ce qui tient quand on la contourne.

## Questions de réflexion

1. Le frontend relaie encore `/actuator/prometheus` au public. Quelle correction, dans quel fichier ?
2. Tu as accepté `CKV_K8S_35` (secret en variable d'environnement). Quel risque concret, et comment le supprimer ?
3. Les audit logs restent sur le disque du control plane. Que pourrait faire un administrateur malveillant ?
4. Quelles alertes réveilleraient quelqu'un la nuit, lesquelles attendraient le lendemain ?

## Critères de validation

- [ ] Falco a émis `Terminal shell in container`, `Read sensitive file untrusted`, `Shell dans un conteneur privilegie` et `Outil de reconnaissance reseau dans un conteneur`, retrouvées dans Loki.
- [ ] La création de `campus-debug-priv` est retrouvée dans l'audit log, avec son auteur et le code `201`.
- [ ] Après le chart durci : `uid=10001`, `/etc/shadow` refusé, plus de jeton, `5432/tcp filtered`, et deux cibles Prometheus à `1`.
- [ ] L'auto-évaluation passe de `2 OK, 12 KO` à `14 OK, 0 KO`, sans seuil baissé.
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
