# Atelier 11 — Détecter une attaque avec Falco, corréler et remédier

**Objectifs pédagogiques**

- détecter à l'exécution les gestes d'un attaquant avec Falco, et router ses alertes vers Loki ;
- corréler Falco, l'audit de l'API server, les logs et les métriques pour reconstituer une attaque ;
- remédier avec le chart durci, et vérifier que l'attaque devient inefficace tout en restant détectée.

**La règle :** une attaque doit devenir **inefficace** sans devenir **invisible** : chaque geste est détecté, routé hors du nœud attaqué, et corrélé.

**Le scénario.** Quelqu'un ouvre un shell dans un pod `campus-backend`, lit `/etc/shadow`, lance un pod privilégié et scanne PostgreSQL. À toi de le voir, de le reconstituer, puis de le rendre inefficace.

> **🖥️ Où taper les commandes ?**
> Sur **ton poste**, le cluster étant piloté à distance. Les fonctions de `env` (`logql`, `promql`, `surveiller_falco`…) sont les mêmes en PowerShell et en Bash. Quelques commandes se lancent **sur `k8s-control`**, dans un shell de débogage du nœud.

---

## Étape 0 — Préparer l'environnement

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
<summary>🔧 Ce que fait <code>campus_pf</code></summary>

```bash
# Arrêter un éventuel ancien port-forward vers le frontend
pkill -f "port-forward svc/campus-frontend"
# Tunnel localhost:8080 vers le Service campus-frontend, en arrière-plan
kubectl port-forward svc/campus-frontend 8080:8080 -n campus &
# Laisser au tunnel le temps de s'ouvrir (la fonction attend jusqu'à 15 s qu'il réponde)
sleep 3
# Tester le portail puis l'API à travers le tunnel (codes HTTP)
curl -s -o /dev/null -w "frontend: %{http_code}  " http://localhost:8080/
curl -s -o /dev/null -w "api: %{http_code}\n" http://localhost:8080/api/departments
```

</details>

<details>
<summary>🔧 Ce que fait <code>pf_loki</code></summary>

```bash
# Tunnel localhost:3100 vers le Service loki du namespace monitoring, en arrière-plan
kubectl port-forward -n monitoring svc/loki 3100:3100 &
# Laisser au tunnel le temps de s'ouvrir
sleep 3
# Loki est-il prêt ? (attendu : ready)
curl -s http://localhost:3100/ready
```

</details>

<details>
<summary>🔧 Ce que fait <code>pf_prometheus</code></summary>

```bash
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

**Résultat attendu :** `info : audit de l'API server actif`, puis `==> Environnement prêt pour l'atelier 11`, `frontend: 200  api: 200`, `ready`, et deux cibles à `1` (attends 45 s si le ServiceMonitor vient d'être appliqué).

▶️ **À faire :** ouvre `~/campus-app` dans **VS Code**. Fichiers utiles, dans `securite/module4/` : `falco-values.yaml`, `attaque/` (pods de l'attaquant). Le chart durci des ateliers 08-09 est dans `campus-chart/`.

▶️ **À faire :** ouvre `securite/module4/audit/policy.yaml` (copié sur `k8s-control`) dans VS Code et repère ce que l'audit de l'API server enregistre.

> **⚠️ Contrôles d'admission de l'atelier 08.** Le script retire les contraintes Gatekeeper et recrée `campus` sans label Pod Security : sinon, le pod privilégié de l'exercice 2 serait refusé et tu ne pourrais pas observer la **détection**.

<details>
<summary><strong>Repartir de zéro</strong></summary>

Supprime Falco (`helm uninstall falco -n falco`) et les pods de test, puis relance `02-preparer-environnement` : il remet campus-app d'origine et la supervision.

</details>

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **🕵️ Enquête** *(étape 0)* — pendant l'installation, ouvre `securite/module4/audit/policy.yaml` (copié sur `k8s-control`). Pour chaque geste de l'attaquant (shell, `/etc/shadow`, pod privilégié, scan), qui le verra : Falco, l'audit de l'API server, ou les deux ?

</details>

---

## Exercice 1 — Installer Falco avec des règles campus et un routage vers Loki

Falco observe les **appels système** de chaque nœud (driver eBPF) et compare chaque action à des règles. Falcosidekick pousse ses alertes dans Loki.

▶️ **À faire :** ouvre `securite/module4/falco-values.yaml`.

▶️ **À faire :** installe Falco (une instance par nœud), puis vérifie que tes deux règles maison sont bien chargées :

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

<details>
<summary>🔧 Ce que fait <code>regles_falco</code></summary>

```bash
# Logs complets du conteneur falco de chaque pod Falco, filtrés sur le fichier de règles maison et les erreurs
kubectl logs -n falco -l app.kubernetes.io/name=falco -c falco --tail=-1 --max-log-requests=5 | grep -iE 'campus-rules|error' | head -5
```

</details>

**Résultat attendu :** 3 pods `falco-*` en `2/2 Running`, un `falco-falcosidekick-*`, et `Loading rules from: /etc/falco/rules.d/campus-rules.yaml`.

▶️ **À faire :** ouvre un **second terminal** (avec `KUBECONFIG` et `env` chargés), et laisses-y défiler les alertes Falco qui concernent `campus` :

```bash
# Flux des alertes Falco de campus (Ctrl+C pour arrêter)
surveiller_falco
```

<details>
<summary>🔧 Ce que fait <code>surveiller_falco</code></summary>

```bash
# Suivre les logs des pods Falco, ne garder que les lignes JSON (les alertes),
# puis celles du namespace campus : heure, priorité, règle, pod
kubectl logs -n falco -l app.kubernetes.io/name=falco -c falco -f --max-log-requests=5 | grep --line-buffered '^{' | jq -r --unbuffered 'select(.output_fields["k8s.ns.name"]=="campus") | [.time[11:19], .priority, .rule, .output_fields["k8s.pod.name"]] | @tsv'
```

</details>

> **⭐ ⚖️ Tu tranches** — pourquoi Falco tourne-t-il en DaemonSet ?
> A) pour la haute disponibilité · B) il observe les appels système du noyau local : il faut un capteur par nœud · C) pour économiser la mémoire
>
> **⭐ 🎭 Dans la peau de l'attaquant** — tu es sur le nœud attaqué. Une alerte qui reste dans `kubectl logs` de ce nœud vaut-elle une alerte poussée dans Loki ?

<details>
<summary><strong>💡 Indice : pods <code>falco-*</code> en <code>CrashLoopBackOff</code></strong></summary>

`kubectl logs -n falco <pod> -c falco --previous`. Le driver `modern_ebpf` exige un noyau ≥ 5.8 avec BTF (Ubuntu 22.04 et 24.04 sur EC2). Un message de mémoire : `kubectl top nodes`, puis préviens le formateur.

</details>

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **🕵️ Enquête** *(lecture de falco-values.yaml)*
> 1. Que font les deux règles de `customRules` ? Pourquoi les écrire, alors que Falco a des jeux de règles ?
> 2. Où Falcosidekick envoie-t-il les alertes ?

</details>

---

## Exercice 2 — Attaquer campus-app de l'intérieur et corréler

### Étape 1 — Attaquer campus-backend depuis l'intérieur

▶️ **À faire :** ouvre un shell dans le backend, comme un attaquant qui a réussi à y exécuter des commandes :

```bash
# Shell interactif dans un pod campus-backend
kubectl exec -it -n campus deploy/campus-backend -- sh
```

▶️ **À faire :** dans ce shell, regarde ce que l'attaquant peut faire :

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

▶️ **À faire :** ouvre `securite/module4/attaque/campus-debug-priv.yaml`, puis crée ce pod privilégié et un pod ordinaire, pour comparer ce que chacun voit de la machine :

> **🔮 Ton pari** — combien de périphériques dans `/dev` pour le pod privilégié, et pour le pod ordinaire ? Note deux ordres de grandeur.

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

▶️ **À faire :** simule maintenant la reconnaissance d'un attaquant installé dans le namespace : il cherche quels services répondent autour de lui.

```bash
# Pod de l'attaquant, avec ses outils réseau
kubectl apply -f $HOME/campus-app/securite/module4/attaque/campus-scan.yaml
kubectl wait --for=condition=Ready pod/campus-scan -n campus --timeout=90s
# Scanner PostgreSQL et le backend
kubectl exec -n campus campus-scan -- nmap -sT -Pn -p 5432,8080 campus-postgres campus-backend
```

**Résultat attendu :** `5432/tcp open postgresql` et `8080/tcp open`, puis `Warning  Outil de reconnaissance reseau dans un conteneur`.

> **⭐ 💥 Et si… les contrôles de l'atelier 08 étaient restés en place ?** Le pod privilégié a été créé sans refus : lesquels l'auraient empêché ?

### Étape 3 — Exploiter les alertes routées et corréler

▶️ **À faire :** retrouve les alertes Falco dans Loki, puis compte-les par priorité :

```bash
# Alertes Falco concernant campus, sur 30 minutes
logql '{source="syscall"} |= "campus"' 30 20
# Nombre d'alertes par priorité
logql_count 'sum by (priority) (count_over_time({source="syscall"} |= "ns=campus" [30m]))'
```

<details>
<summary>🔧 Ce que fait <code>logql</code></summary>

```bash
# Fenêtre de recherche : des 30 dernières minutes (2e argument) à maintenant
fin=$(date +%s); debut=$((fin - 30 * 60))
# Requête LogQL sur l'API query_range de Loki (tunnel 3100), 20 lignes au plus (3e argument),
# puis chaque ligne précédée de son pod (ou de sa règle Falco)
curl -s -G http://localhost:3100/loki/api/v1/query_range --data-urlencode 'query={source="syscall"} |= "campus"' --data-urlencode "start=${debut}000000000" --data-urlencode "end=${fin}000000000" --data-urlencode "limit=20" --data-urlencode "direction=forward" | jq -r '.data.result[] | (.stream.pod // .stream.rule // "-") as $s | .values[] | "\($s) | \(.[1])"'
```

</details>

<details>
<summary>🔧 Ce que fait <code>logql_count</code></summary>

```bash
# Requête métrique LogQL évaluée maintenant (API query de Loki), puis « labels => valeur »
curl -s -G http://localhost:3100/loki/api/v1/query --data-urlencode 'query=sum by (priority) (count_over_time({source="syscall"} |= "ns=campus" [30m]))' --data-urlencode "time=$(date +%s)000000000" | jq -r '.data.result[] | "\(.metric | tostring) => \(.value[1])"'
```

</details>

▶️ **À faire :** retrouve enfin **qui** a créé le pod privilégié, dans l'audit de l'API server. Pour cela, ouvre un shell sur `k8s-control` :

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

> **⭐ 🪤 Question piège** — Falco a-t-il bloqué l'attaque ? Qu'est-ce qui, dans ce que tu as construit aux ateliers 08 et 09, l'aurait **empêchée** ?

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **🎭 Dans la peau de l'attaquant** *(étape 2)* — le shell privilégié est `CRITICAL`, le scan `WARNING`. Lequel te rapproche le plus du nœud ? Défends ce choix.

</details>

---

## Exercice 3 — Remédier et vérifier

▶️ **À faire :** supprime les pods de test, puis déploie le chart durci avec un mot de passe aléatoire, écrit dans aucun fichier :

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

Le port-forward entre dans le pod par son interface locale : il ne traverse pas les NetworkPolicies.

▶️ **À faire :** vérifie le cloisonnement par le vrai chemin d'entrée : active l'Ingress du chart, puis compare l'accès par l'Ingress et l'accès depuis un autre namespace :

```bash
# Activer l'Ingress (--reuse-values garde la surcouche et le mot de passe)
helm upgrade campus $HOME/campus-app/campus-chart -n campus --reuse-values --set ingress.enabled=true
# Par l'Ingress Traefik (attendu : 200 et 200)
campus_ingress
# Depuis un pod d'un autre namespace (attendu : download timed out)
kubectl run test-netpol -n default --image=busybox:1.37.0 --restart=Never --rm -i --command -- wget -q -T 5 -O /dev/null http://campus-frontend.campus:8080/
```

<details>
<summary>🔧 Ce que fait <code>campus_ingress</code></summary>

```bash
# Le portail, par l'Ingress Traefik (NodePort 30080 de k8s-control, hôte campus.local)
curl -s -o /dev/null -w "ingress /: %{http_code}  " -H "Host: campus.local" "http://$NODE_IP:30080/"
# L'API, par le même chemin
curl -s -o /dev/null -w "ingress /api: %{http_code}\n" -H "Host: campus.local" "http://$NODE_IP:30080/api/departments"
```

</details>

> **⭐ 🔮 Ton pari** — sur le backend durci, le scan de PostgreSQL sera-t-il encore `open` ? Et Falco le détectera-t-il encore ?

▶️ **À faire :** rejoue l'attaque sur le backend durci :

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

> **⭐ 💥 Et si… une couche manquait ?**
> 1. Quelle couche a bloqué chaque geste ? Si l'une manquait, laquelle tiendrait encore ?
> 2. Si `promql 'up{namespace="campus"}'` affichait `0`, quelle règle manquerait, et dans quel fichier ?

<details>
<summary><strong>💡 Indice : pods en <code>CrashLoopBackOff</code> ou cibles à 0</strong></summary>

`kubectl logs -n campus deploy/<composant> --previous`. `serviceaccount not found` : le template `serviceaccounts.yaml` manque. Cibles à 0 : `kubectl get networkpolicy -n campus backend-depuis-monitoring`.

</details>

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **🕵️ Enquête** *(vérification du cloisonnement)* — lis `kubectl get ingress -n campus -o yaml` : par quels pods passe une requête `/api/dashboard` venue d'Internet, et quelle NetworkPolicy autorise chaque saut ?

</details>

---

## Points clés

- Falco **détecte** mais ne bloque pas : la prévention vient de la configuration et de l'admission.
- Logs (quoi), événements (pourquoi), audit (qui), métriques (combien) et Falco (quel appel système) se complètent.
- Une alerte n'a de valeur que routée hors du nœud attaqué et corrélable.

## Critères de validation

- [ ] Falco a émis `Terminal shell in container`, `Read sensitive file untrusted`, `Shell dans un conteneur privilegie` et `Outil de reconnaissance reseau dans un conteneur`, retrouvées dans Loki.
- [ ] La création de `campus-debug-priv` est retrouvée dans l'audit log, avec son auteur et le code `201`.
- [ ] Après le chart durci : `uid=10001`, `/etc/shadow` refusé, plus de jeton, `5432/tcp filtered`, et deux cibles Prometheus à `1`.

## Et après ?

Continue avec l'**[atelier fil rouge du Module 4](../Atelier-Fil-Rouge-Module-4-Chaine-Controle/README.md)** : tu y assembles en autonomie la chaîne de contrôle de la build à la production, qui s'appuie sur la supervision, l'audit et Falco mis en place ici. Ne nettoie rien : son starter garde cet état (et le recrée si besoin).
