# Atelier 11 — Atelier fil rouge : définir une chaîne de contrôle de sécurité de la build à la production pour les déploiements Kubernetes

> **Module Dawan : 4 — Intégrer la sécurité Kubernetes dans les pipelines et la supervision** · **Objectifs visés : 3 (intégrer des contrôles de sécurité dans les pipelines CI/CD) et 4 (superviser la sécurité et limiter l'impact d'une compromission)** · **Jour 3** · **Durée : ≈ 95 min** (+ 10 min si le temps le permet) · 🎯 **Atelier fil rouge du Module 4**

## Objectifs pédagogiques

- Tu sauras **détecter** les comportements anormaux dans un conteneur (shell, fichier sensible, pod privilégié, scan interne) avec **Falco** et des règles maison.
- Tu sauras **router** les alertes Falco vers Loki et les **corréler** avec les audit logs pour reconstituer une chronologie d'attaque.
- Tu sauras **remédier** en déployant le chart durci, puis **vérifier** que l'attaque devient inefficace sans devenir invisible.
- Tu sauras **assembler seul**, à partir d'un cahier des charges, une chaîne de contrôle de la build à la production : pipeline GitHub Actions à seuils bloquants, déploiement par digest avec une identité CI minimale, admission, détection et alertes.
- Tu sauras **prouver** la conformité de cette chaîne par une auto-évaluation et la **documenter** (livrable `CHAINE-CONTROLE.md` : qui bloque quoi, à quelle étape, qui est alerté).

**La règle : aucune configuration n'atteint le cluster sans analyse statique, et aucun comportement anormal n'y passe inaperçu.**

---

## Contexte métier

Quelqu'un ouvre un shell dans un pod `campus-backend`, lit `/etc/shadow`, lance un pod privilégié et scanne PostgreSQL. À l'atelier 09, tu as analysé et corrigé le chart et le Terraform ; à l'atelier 10, tu as centralisé les logs, les événements, les audit logs et les métriques, et tu as fait sonner tes premières alertes. Mais aucune de ces sources ne voit un `cat /etc/shadow` dans un conteneur : ce n'est ni une erreur HTTP, ni une ligne de log applicatif, ni un appel à l'API. Il reste à observer les **appels système**, à remplacer enfin la version d'origine de campus-app par le chart durci, puis à assembler toute la chaîne, de la build à la production, pour que la prochaine livraison ne puisse plus partir sans contrôle, et que celle qui la contourne soit refusée ou vue.

### Le fil rouge — Campus Summer Portal

| Composant | Ce qui tourne encore dans `campus` (version d'origine) | Ce que le chart durci des ateliers 08-09 apporte |
| :--- | :--- | :--- |
| `campus-frontend` | NGINX non-root (UID 101), aucune NetworkPolicy | ServiceAccount sans jeton, `securityContext` `restricted`, entrée limitée |
| `campus-backend` | **root**, jeton de ServiceAccount monté, Actuator bavard | UID 10001, pas de jeton, FS en lecture seule, Actuator réduit, entrée depuis le frontend et `monitoring` seulement |
| `campus-postgres` | Joignable par n'importe quel pod | UID 70, entrée depuis le backend seulement, mot de passe obligatoire et aléatoire |

---

## Étape 0 — Préparer l'environnement (≈ 5 min, plus l'installation des piles si elles sont absentes)

**Objectif :** retrouver campus-app d'origine, Loki et Prometheus en marche, l'audit de l'API server actif, le chart durci dans ta copie, et rouvrir les accès.

Tout se fait sur l'**EC2 de lab** (`bootstrap`), où `kubectl` pilote le cluster kubeadm (1 control plane + 2 workers, CNI Calico, Ingress Controller Traefik) créé dans [`labs/00-Installation-Cluster/`](../../00-Installation-Cluster/README.md).

| Outil ou chart | Version | Rôle dans l'atelier |
| :--- | :--- | :--- |
| Chart `falco` | 9.2.1 (Falco 0.45, driver `modern_ebpf`) | Détection à l'exécution |
| Charts de supervision | `loki-stack` 2.10.2, `kube-prometheus-stack` 92.14.1 | Supervision (fin de l'atelier 10) |
| Kubesec, Checkov, tfsec | 2.14.2, 3.4.0, 1.28.14 | Auto-évaluation de l'Exercice 4 (mêmes versions que le pipeline) |
| Hadolint (image Docker) | v2.15.1 | Auto-évaluation de l'Exercice 4 |
| Compte GitHub + `gh` | `gh` 2.65.0 | Exercice 4, Étape 4 (si le temps le permet) |

Cet atelier est **indépendant** : son dossier `scripts/starter/` recrée le point de départ, que tu aies fait les ateliers 09 et 10 ou non.

| Fichier | Contenu |
| :--- | :--- |
| `01-installer-prerequis.sh` | Vérifie `kubectl`, Helm, `git`, `curl`, `ssh` et `python3`, installe `jq`, `openssl`, `python3-venv`, GitHub CLI `gh` 2.65.0, Kubesec 2.14.2 et tfsec 1.28.14 (empreintes SHA-256 vérifiées), Checkov 3.4.0 (`~/.venv-securite`) et l'image Hadolint v2.15.1, vérifie l'accès au cluster et que le contrôleur Traefik est `Running`. |
| `02-preparer-environnement.sh` | Sauvegarde ton `~/campus-app` existant dans `~/campus-app.sauvegarde-<date>` et recrée ta copie (fichiers ci-dessous) ; retire les contraintes Gatekeeper et un Falco d'un passage précédent ; déploie campus-app **d'origine** ; installe ou met à jour Loki et kube-prometheus-stack (ressources limitées), event-exporter, le ServiceMonitor et les règles d'alerte de l'atelier 10 ; active l'audit de l'API server par SSH sur `k8s-control` (option `--sans-audit` pour ne pas y toucher). |
| `env.sh` | À **sourcer** dans chaque terminal : définit `CTRL_IP` et `CLE_SSH` (clé des nœuds, cherchée sur bootstrap) et charge `logql`, `logql_count` et `promql` depuis `outils.sh`. |
| `fichiers/campus-chart/` | Le chart durci et corrigé (ateliers 08 et 09) : ServiceAccounts, 7 NetworkPolicies, sondes, exceptions annotées, Actuator réduit, mot de passe obligatoire |
| `fichiers/module4/` | Les preuves des ateliers 09 et 10 : `.checkov.yaml`, `politiques/`, `terraform/`, `terraform-corrige/`, `outils.sh`, `loki-values.yaml`, `kps-values.yaml`, `event-exporter.yaml`, `campus-servicemonitor.yaml`, `campus-alertes.yaml` ; et pour l'Exercice 4, `chaine/` : le pipeline **naïf** `chaine-securite.yml` (volontairement non sécurisé) et le gabarit `CHAINE-CONTROLE.md` |
| `fichiers/audit/policy.yaml` | La politique d'audit de l'atelier 10 (Secrets au niveau `Metadata`, `exec`, RBAC, créations de pods), copiée sur `k8s-control` |
| `../verifier-chaine.sh` | **Auto-évaluation** de l'Exercice 4 : 14 exigences (dépôt, cluster, livrable), chacune `OK` ou `KO` avec la raison du premier écart. Ne modifie rien. |

Place-toi dans le dossier de l'atelier, lance les deux scripts, puis charge les variables :

```bash
cd ~/formation/"labs/03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision/Atelier-11-Falco-Chaine-Controle"
bash scripts/starter/01-installer-prerequis.sh
bash scripts/starter/02-preparer-environnement.sh
source scripts/starter/env.sh
```

Résultat attendu : les versions de `gh` (2.65.0), Kubesec, tfsec et Checkov, puis `==> Environnement prêt pour l'atelier 11` précédé de `info : audit de l'API server actif`, et enfin `Fonctions logql, logql_count et promql chargées.` Si les piles de supervision sont absentes, le second script les installe : compte 5 à 10 minutes.

**Pendant que le second script travaille**, lis la section `customRules` de l'Exercice 1 (les deux règles maison) et `scripts/starter/fichiers/audit/policy.yaml`. Pour chaque geste de l'attaquant du « Contexte métier » (shell, lecture de `/etc/shadow`, pod privilégié, scan de PostgreSQL), note qui le verra : Falco, l'audit de l'API server, ou les deux.

<details>
<summary><strong>💡 Indice : ton clone du dépôt de formation n'est pas dans <code>~/formation</code></strong></summary>

Les commandes de l'atelier utilisent `~/formation`. Crée un lien une fois pour toutes : `ln -s <chemin de ton clone> ~/formation`. Les scripts, eux, se repèrent seuls à partir de leur propre emplacement.

</details>

<details>
<summary><strong>💡 Indice : le script annonce « audit NON activé » ou « activation de l'audit impossible »</strong></summary>

L'atelier fonctionne quand même : seule la corrélation « qui a créé le pod privilégié » (Exercice 2, Étape 3, partie « Sur `k8s-control` ») sera impossible, saute-la. Pour l'activer, place la clé `labsuser.pem` (**AWS Details → Download PEM**) dans `~/formation/labs/00-Installation-Cluster/terraform/` et relance le second script. S'il annonce une restauration du manifest d'origine, l'API server n'a pas redémarré avec l'audit : préviens le formateur.

</details>

> **⚠️ Contrôles d'admission de l'atelier 08.** Si Gatekeeper ou des labels Pod Security Admission restaient actifs sur `campus`, le pod privilégié de l'Exercice 2 serait refusé. Ce refus est normal (c'est la prévention du Module 3), mais il empêche d'observer la détection : le script supprime donc les contraintes Gatekeeper (Gatekeeper reste installé) et recrée `campus` sans label PSA si besoin.

Vérifie le point de départ :

```bash
helm list -A | grep -E 'campus|loki|kube-prometheus-stack'
kubectl get pods -n monitoring --no-headers | grep -vc Running
kubectl exec -n campus deploy/campus-backend -- id
ls -a ~/campus-app/securite/module4/
grep -c 'required' ~/campus-app/campus-chart/templates/postgres.yaml
grep -c '^kind:' ~/campus-app/campus-chart/templates/networkpolicy.yaml
kubectl -n kube-system get pods -l component=kube-apiserver \
  -o jsonpath='{range .items[0].spec.containers[0].command[*]}{@}{"\n"}{end}' | grep audit-policy-file || echo "Audit inactif"
```

Résultat attendu : les releases `campus`, `loki` et `kube-prometheus-stack` en `deployed` ; `0` pod de `monitoring` hors `Running` ; `uid=0(root)` ; dans `module4/`, notamment `outils.sh`, `kps-values.yaml`, `campus-alertes.yaml`, `.checkov.yaml`, `politiques/`, `terraform-corrige/`, `chaine/` ; `1` (mot de passe obligatoire), `7` (NetworkPolicies du chart durci) et `--audit-policy-file=/etc/kubernetes/audit/policy.yaml`.

Si l'audit est actif, ouvre une session SSH sur `k8s-control` dans un **troisième terminal** : tu y reliras le journal à l'Exercice 2.

```bash
source ~/formation/"labs/03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision/Atelier-11-Falco-Chaine-Controle/scripts/starter/env.sh"
ssh -i "$CLE_SSH" ubuntu@"$CTRL_IP"
```

Dans un **second terminal** (laisse-le ouvert pendant tout l'atelier), ouvre l'accès au frontend :

```bash
kubectl port-forward svc/campus-frontend 8080:8080 -n campus
```

De retour dans le premier terminal, rouvre Loki et Prometheus :

```bash
cd ~/campus-app/securite/module4
pkill -f "port-forward -n monitoring" 2>/dev/null
kubectl port-forward -n monitoring svc/loki 3100:3100 > /dev/null 2>&1 &
kubectl port-forward -n monitoring svc/kube-prometheus-stack-prometheus 9090:9090 > /dev/null 2>&1 &
sleep 3
source ~/campus-app/securite/module4/outils.sh
curl -s http://localhost:3100/ready; echo
promql 'up{namespace="campus"}'
curl -s http://localhost:8080/api/dashboard | jq -c .
```

Résultat attendu : `ready`, deux cibles campus à `1` (si le ServiceMonitor vient d'être appliqué, attends 45 secondes), puis le tableau de bord.

> **💡 Le port-forward du frontend se coupe** chaque fois que ses pods sont remplacés (Exercice 3). Relance alors la commande dans le second terminal.

<details>
<summary><strong>Repartir de zéro</strong></summary>

Supprime Falco, les pods de test et mets de côté le dépôt local du pipeline, puis relance le second script : il remet la version d'origine de campus-app si le chart durci a déjà été déployé (Exercice 3) ou si le namespace porte un label Pod Security (Exercice 4), et réapplique le ServiceMonitor et les règles d'alerte.

```bash
helm uninstall falco -n falco 2>/dev/null
kubectl delete ns falco --ignore-not-found
kubectl delete pod campus-debug-priv campus-debug campus-scan -n campus --ignore-not-found
[ -d ~/campus-devsecops ] && mv ~/campus-devsecops ~/campus-devsecops.bak.$(date +%Y%m%d%H%M)
cd ~/formation/"labs/03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision/Atelier-11-Falco-Chaine-Controle"
bash scripts/starter/02-preparer-environnement.sh
```

</details>

---

## Exercice 1 — Installer Falco avec des règles campus et un routage vers Loki (≈ 10 min)

> **Ce que tu vas comprendre :** les scanners jugent la configuration, Prometheus mesure des volumes. Falco observe les **appels système** de chaque nœud (driver eBPF) et compare chaque action à des règles. Ses alertes ne valent que si elles sortent de `kubectl logs` pour rejoindre les autres traces.

### Étape 1 — Installer Falco et ses règles maison

**Objectif :** détecter, en plus des règles standard, les scans internes et les shells dans un conteneur privilégié, et envoyer chaque alerte dans Loki.

Le jeu de règles **stable** de Falco ne contient ni règle « outil de scan » ni règle « pod privilégié » (elles sont dans les jeux expérimentaux, non chargés par défaut). Tu les écris. Falcosidekick reçoit les alertes de Falco et les pousse dans Loki : elles y rejoignent les logs et les événements, au lieu de rester dans `kubectl logs`.

```bash
cat > ~/campus-app/securite/module4/falco-values.yaml <<'EOF'
driver:
  kind: modern_ebpf          # sonde eBPF CO-RE : aucun module noyau à compiler
tty: true                    # alertes affichées immédiatement dans kubectl logs
# Ressources limitées : Loki, kube-prometheus-stack et Falco partagent 3 nœuds de lab
resources:
  requests: {cpu: 100m, memory: 256Mi}
  limits: {cpu: "1", memory: 768Mi}
falco:
  json_output: true
  append_output:
    - suggested_output: true
    - match:
        source: syscall
      extra_fields:
        - k8s.ns.name
        - k8s.pod.name
falcosidekick:
  enabled: true
  replicaCount: 1
  resources:
    requests: {cpu: 10m, memory: 32Mi}
    limits: {cpu: 100m, memory: 128Mi}
  config:
    loki:
      hostport: http://loki.monitoring.svc.cluster.local:3100
customRules:
  campus-rules.yaml: |-
    - list: campus_outils_reconnaissance
      items: [nmap, masscan, zmap, nc, ncat, netcat]

    - rule: Outil de reconnaissance reseau dans un conteneur
      desc: Un outil de scan ou de connexion brute est lance dans un conteneur (reconnaissance interne)
      condition: spawned_process and container and proc.name in (campus_outils_reconnaissance)
      output: Outil de reconnaissance lance dans un conteneur (cmd=%proc.cmdline user=%user.name pod=%k8s.pod.name ns=%k8s.ns.name image=%container.image.repository)
      priority: WARNING
      tags: [network, mitre_discovery, T1046]

    - rule: Shell dans un conteneur privilegie
      desc: Un shell est lance dans un conteneur privilegie (risque d'evasion vers le noeud)
      condition: spawned_process and container and container.privileged=true and proc.name in (shell_binaries)
      output: Shell dans un conteneur privilegie (cmd=%proc.cmdline pod=%k8s.pod.name ns=%k8s.ns.name image=%container.image.repository)
      priority: CRITICAL
      tags: [container, mitre_privilege_escalation, T1611]
EOF
helm repo add falcosecurity https://falcosecurity.github.io/charts
helm repo update
helm install falco falcosecurity/falco --version 9.2.1 \
  --namespace falco --create-namespace \
  -f ~/campus-app/securite/module4/falco-values.yaml \
  --wait --timeout 10m
kubectl get pods -n falco
```

Résultat attendu : un pod `falco-*` par nœud (3), en `2/2 Running`, et un pod `falco-falcosidekick-*` (une seule réplique, ressources plafonnées : les nœuds du lab portent déjà Loki et kube-prometheus-stack).

Vérifie que tes règles sont chargées sans erreur :

```bash
kubectl logs -n falco -l app.kubernetes.io/name=falco -c falco --tail=-1 --max-log-requests=5 \
  | grep -iE 'campus-rules|error' | head -5
```

Résultat attendu : `Loading rules from: /etc/falco/rules.d/campus-rules.yaml…` et aucune ligne `error`.

> **❓ À toi de répondre**
> 1. Les règles « outil de scan » et « pod privilégié » existent dans les jeux expérimentaux de Falco, mais ne sont pas chargées par défaut. Pourquoi, à ton avis, et quel est le prix d'écrire tes propres règles ?
> 2. Le driver `modern_ebpf` ne compile ni ne charge aucun module noyau. Quel risque cela évite-t-il sur un nœud de production ?

Dans un **terminal de surveillance** (le troisième, ou un quatrième si tu es connecté à `k8s-control`), laisse tourner le flux des alertes qui concernent `campus` :

```bash
kubectl logs -n falco -l app.kubernetes.io/name=falco -c falco -f --max-log-requests=5 \
  | grep --line-buffered '^{' \
  | jq -r --unbuffered 'select(.output_fields["k8s.ns.name"]=="campus") | [.time[11:19], .priority, .rule, .output_fields["k8s.pod.name"]] | @tsv'
```

> **❓ À toi de répondre**
> 1. Pourquoi Falco tourne-t-il en DaemonSet, avec un pod par nœud, plutôt qu'en un seul Deployment ?
> 2. Une alerte Falco qui reste dans `kubectl logs` d'un pod du nœud attaqué a-t-elle la même valeur qu'une alerte poussée dans Loki ? Pourquoi ?

<details>
<summary><strong>💡 Indice : les pods <code>falco-*</code> restent en <code>CrashLoopBackOff</code> ou <code>Init</code></strong></summary>

Lis `kubectl logs -n falco <pod> -c falco --previous`. Le driver `modern_ebpf` exige un noyau récent (≥ 5.8, avec BTF) : c'est le cas d'Ubuntu 22.04 et 24.04 sur EC2. Si le message parle de mémoire, vérifie `kubectl top nodes` : avec Loki, kube-prometheus-stack et Falco, les nœuds sont chargés. Signale-le au formateur plutôt que de baisser les ressources au hasard.

</details>

---

## Exercice 2 — Attaquer campus-app de l'intérieur et corréler (≈ 20 min)

> **Ce que tu vas comprendre :** Falco **détecte** mais ne **bloque** pas. Chaque geste de l'attaquant laisse une trace dans au moins une source centralisée, et c'est en les croisant (audit, Falco, logs, métriques) que tu reconstitues l'attaque.

### Étape 1 — Attaquer campus-backend depuis l'intérieur

**Objectif :** jouer les premiers gestes d'un attaquant qui a obtenu un shell, et constater leur détection.

```bash
kubectl exec -it -n campus deploy/campus-backend -- sh
```

Dans le shell du conteneur :

```bash
id
cat /etc/shadow | head -3
ls /var/run/secrets/kubernetes.io/serviceaccount/
exit
```

Résultat attendu dans le shell : `uid=0(root)`, les premières lignes de `/etc/shadow`, et les fichiers `ca.crt`, `namespace`, `token` (jeton monté par défaut).

Résultat attendu dans le terminal de surveillance, en 10 à 15 secondes :

```text
10:41:03  Notice    Terminal shell in container      campus-backend-…
10:41:09  Warning   Read sensitive file untrusted    campus-backend-…
```

### Étape 2 — Lancer un pod privilégié et un scan interne

**Objectif :** détecter une tentative d'évasion vers le nœud et une reconnaissance réseau vers PostgreSQL.

Un pod `privileged: true` voit tous les périphériques du nœud. C'est le point de départ classique d'une évasion (montage du disque de l'hôte). Compare avec un pod normal :

```bash
kubectl run campus-debug-priv -n campus --image=busybox:1.37.0 --restart=Never \
  --overrides='{"spec":{"containers":[{"name":"campus-debug-priv","image":"busybox:1.37.0","command":["sleep","3600"],"securityContext":{"privileged":true}}]}}'
kubectl run campus-debug -n campus --image=busybox:1.37.0 --restart=Never -- sleep 3600
kubectl wait --for=condition=Ready pod/campus-debug-priv pod/campus-debug -n campus --timeout=60s
echo "Périphériques vus (privilégié) : $(kubectl exec -n campus campus-debug-priv -- sh -c 'ls /dev | wc -l')"
echo "Périphériques vus (normal)     : $(kubectl exec -n campus campus-debug -- sh -c 'ls /dev | wc -l')"
```

Résultat attendu : plusieurs dizaines de périphériques dans le pod privilégié, une quinzaine dans le pod normal. Le terminal de surveillance affiche `Critical  Shell dans un conteneur privilegie  campus-debug-priv`.

Simule maintenant la reconnaissance interne d'un attaquant installé dans le namespace :

```bash
kubectl run campus-scan -n campus --image=nicolaka/netshoot:v0.16 --restart=Never -- sleep 3600
kubectl wait --for=condition=Ready pod/campus-scan -n campus --timeout=90s
kubectl exec -n campus campus-scan -- nmap -sT -Pn -p 5432,8080 campus-postgres campus-backend
```

Résultat attendu : `5432/tcp open postgresql` et `8080/tcp open http-proxy`. N'importe quel pod du namespace joint la base. Le terminal de surveillance affiche `Warning  Outil de reconnaissance reseau dans un conteneur  campus-scan`.

> **❓ À toi de répondre**
> 1. Le pod privilégié a été créé sans aucun refus. Quels contrôles de l'atelier 08 l'auraient empêché, et pourquoi les as-tu retirés pour cet exercice ?
> 2. La règle `Shell dans un conteneur privilegie` a la priorité `CRITICAL`, l'outil de scan `WARNING`. Défends ce choix.

<details>
<summary><strong>💡 Indice : le pod privilégié est refusé</strong></summary>

Un message `violates PodSecurity "restricted…"` ou `admission webhook "validation.gatekeeper.sh" denied` signifie que les contrôles d'admission de l'atelier 08 sont encore actifs : la prévention fonctionne. Retire-les comme indiqué dans l'encadré de l'Étape 0, ou crée un namespace de test sans contrainte et rejoue les commandes avec `-n <ce namespace>` (adapte alors les filtres `ns=campus`).

</details>

### Étape 3 — Exploiter les alertes routées et corréler

**Objectif :** retrouver les alertes Falco dans Loki, puis relier la création du pod privilégié à son auteur dans les audit logs.

Les alertes ont été poussées par Falcosidekick dans Loki :

```bash
logql '{source="syscall"} |= "campus"' "30 minutes ago" 20 | cut -c1-220
logql_count 'sum by (priority) (count_over_time({source="syscall"} |= "ns=campus" [30m]))'
```

Résultat attendu : les lignes des alertes des Étapes 1 et 2, et un décompte par priorité. Un pic d'alertes `Critical` pourrait à son tour déclencher une alerte Grafana : la détection ne dépend plus d'une lecture manuelle.

**Si l'audit est actif** (voir l'Étape 0) : sur **`k8s-control`**, retrouve qui a créé le pod privilégié, quand et depuis quelle adresse :

```bash
sudo jq -c 'select(.objectRef.resource=="pods" and .verb=="create" and .objectRef.namespace=="campus")
  | select([.requestObject.spec.containers[]?.securityContext.privileged] | any)
  | {quand: .requestReceivedTimestamp, qui: .user.username, depuis: .sourceIPs[0], pod: .objectRef.name, code: .responseStatus.code}' \
  /var/log/kubernetes/audit/audit.log
sudo jq -c 'select(.objectRef.subresource=="exec") | {quand: .requestReceivedTimestamp, qui: .user.username, pod: .objectRef.name}' \
  /var/log/kubernetes/audit/audit.log | tail -5
```

> L'audit range `exec` dans le champ `objectRef.subresource` (la ressource reste `pods`), d'où le filtre.

Résultat attendu : une ligne `campus-debug-priv` créée par `kubernetes-admin` (code `201`), puis les `exec` vers `campus-backend` et les pods de test. Tu reconstitues la chronologie complète : **qui** (audit), **quoi au niveau système** (Falco), **quel effet** (logs et métriques).

> **❓ À toi de répondre**
> Falco a-t-il bloqué l'attaque ? Qu'est-ce qui, dans ce que tu as construit aux ateliers 08 et 09, l'aurait **empêchée** ?

<details>
<summary><strong>💡 Indice : détecter n'est pas empêcher</strong></summary>

Relis le résultat de chaque geste : `/etc/shadow` s'est-il affiché ? Le scan a-t-il trouvé des ports ouverts ? Puis reprends les trois lignes du tableau du fil rouge (colonne « Ce que le chart durci apporte ») et l'admission vue au Module 3 : laquelle aurait rendu chaque geste impossible ?

</details>

---

## Exercice 3 — Remédier et vérifier (≈ 10 min)

> **Ce que tu vas comprendre :** le chart durci des ateliers 08 et 09 rend les gestes de l'attaquant **inefficaces** sans les rendre **invisibles** : la détection continue de fonctionner sur la version corrigée.

### Étape 1 — Déployer le chart durci et rejouer l'attaque

**Objectif :** remplacer la version vulnérable par le chart durci de l'atelier 09, puis rejouer l'attaque.

> Le chart durci est dans `~/campus-app/campus-chart` : tu l'as corrigé à l'atelier 09 (Exercice 2), ou l'Étape 0 l'a copié depuis le starter. Vérifie-le : `grep -c required ~/campus-app/campus-chart/templates/postgres.yaml` doit afficher `1`.

Supprime les pods de test. Génère ensuite un mot de passe aléatoire qui n'est écrit dans aucun fichier, et déploie le chart durci :

```bash
kubectl delete pod campus-debug-priv campus-debug campus-scan -n campus
PG_PASS="$(openssl rand -base64 24 | tr -d '/+=')"
helm upgrade campus ~/campus-app/campus-chart -n campus \
  -f ~/campus-app/campus-chart/values-securise.yaml \
  --set database.credentials.password="$PG_PASS"
unset PG_PASS
kubectl rollout status deploy/campus-postgres deploy/campus-backend deploy/campus-frontend -n campus --timeout=5m
```

> PostgreSQL est sur `emptyDir` : le nouveau pod repart d'une base vide, réinitialisée avec le nouveau mot de passe, et le backend recrée les données de démonstration. En production, une base sur `emptyDir` perdrait toutes les candidatures à chaque redémarrage.

Relance le port-forward du frontend dans le second terminal, puis vérifie que l'application fonctionne toujours :

```bash
curl -s http://localhost:8080/api/dashboard | jq -c .
curl -s http://localhost:8080/actuator/health | jq -c .
promql 'up{namespace="campus"}'
```

Résultat attendu : le tableau de bord, `{"status":"UP"}` **sans** détail des composants, et les deux cibles Prometheus à `1` (la NetworkPolicy `backend-depuis-monitoring` ajoutée à l'atelier 09 laisse passer le namespace `monitoring` ; patiente 30 secondes après le redéploiement).

**Vérifie le cloisonnement réseau par le vrai chemin d'entrée.** Le port-forward entre dans le pod par son interface locale : il ne traverse pas les NetworkPolicies et ne prouve donc rien sur elles (c'est aussi pourquoi il reste ton accès de secours). La NetworkPolicy `frontend` n'accepte que l'Ingress Controller **Traefik** (namespace `traefik`), installé par l'atelier 00 (NodePort `30080` sur chaque nœud). Active l'Ingress du chart (`--reuse-values` garde la surcouche, dont `ingress.backendDirect: false`, et le mot de passe déjà fournis), puis compare trois chemins :

```bash
helm upgrade campus ~/campus-app/campus-chart -n campus --reuse-values --set ingress.enabled=true
NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')
curl -s -o /dev/null -w "Ingress -> /    : %{http_code}\n" -m 20 -H "Host: campus.local" "http://$NODE_IP:30080/"
curl -s -o /dev/null -w "Ingress -> /api : %{http_code}\n" -m 20 -H "Host: campus.local" "http://$NODE_IP:30080/api/dashboard"
kubectl run test-netpol -n default --image=busybox:1.37.0 --restart=Never --rm -i --command -- \
  wget -q -T 5 -O /dev/null http://campus-frontend.campus:8080/ && echo "frontend joignable depuis default" || echo "frontend bloqué depuis default"
```

Résultat attendu : `Ingress -> /    : 200` ; `Ingress -> /api : 200` ; `wget: download timed out` puis `frontend bloqué depuis default`.

> **❓ À toi de répondre**
> 1. Lis les règles de l'Ingress (`kubectl get ingress -n campus -o yaml`) : par quels pods passe une requête `/api/dashboard` venue d'Internet, et quelle NetworkPolicy autorise chaque saut ? Le même `curl` depuis le pod `test-netpol` aurait-il abouti ?
> 2. Le chart d'origine route `/api` et `/actuator` **directement** vers le backend (`ingress.backendDirect: true`). Avec les NetworkPolicies durcies, quel code renverrait alors `/api/dashboard` par l'Ingress ? Pourquoi vaut-il mieux faire passer `/api` par le frontend plutôt qu'ouvrir le backend à `traefik` ?

<details>
<summary><strong>💡 Indice : <code>curl</code> vers le NodePort ne répond pas du tout (<code>000</code>)</strong></summary>

Vérifie le contrôleur (`kubectl get pods,svc -n traefik`) : les pods `-l app.kubernetes.io/name=traefik` doivent être `Running` et le Service de type `NodePort` avec le port web sur `30080`. Si `/` répond `404`, l'Ingress n'est pas pris en compte : `kubectl get ingress -n campus` doit afficher la classe `traefik`. Essaie l'IP d'un autre nœud (`kubectl get nodes -o wide`). En dernier recours, le port-forward reste ton accès de secours pour la suite de l'atelier.

</details>

Rejoue l'attaque :

```bash
kubectl exec -n campus deploy/campus-backend -- sh -c 'id; cat /etc/shadow; ls /var/run/secrets/kubernetes.io/serviceaccount/ 2>&1'
kubectl run campus-scan -n campus --image=nicolaka/netshoot:v0.16 --restart=Never -- sleep 3600
kubectl wait --for=condition=Ready pod/campus-scan -n campus --timeout=90s
kubectl exec -n campus campus-scan -- nmap -sT -Pn -p 5432,8080 campus-postgres campus-backend
kubectl delete pod campus-scan -n campus
```

Résultat attendu :

```text
uid=10001 gid=10001 groups=10001
cat: /etc/shadow: Permission denied
ls: cannot access '/var/run/secrets/kubernetes.io/serviceaccount/': No such file or directory
…
5432/tcp filtered postgresql
8080/tcp filtered http-proxy
```

Le scan est toujours **détecté** par Falco (regarde le terminal de surveillance), et un `kubectl exec -it … -- sh` interactif le serait aussi. Mais l'attaquant n'est plus root, n'a plus de jeton, et ne joint plus ni la base ni le backend. `Read sensitive file untrusted` n'apparaît plus, puisque la lecture a échoué.

> **❓ À toi de répondre**
> 1. Quelle couche a bloqué chaque geste (lecture de `/etc/shadow`, jeton, scan de la base) ? Si l'une d'elles manquait, laquelle tiendrait encore ?
> 2. `promql 'up{namespace="campus"}'` affiche `0` après le redéploiement : quelle règle manque, et dans quel fichier ?

<details>
<summary><strong>💡 Indice : pods en <code>CrashLoopBackOff</code> ou cibles Prometheus à 0</strong></summary>

- `CrashLoopBackOff` : lis `kubectl logs -n campus deploy/<composant> --previous`. `Unable to create tempDir` ou `mkdir() "/tmp/client_temp" failed` signale un `emptyDir` manquant sur `/tmp` ; une erreur d'authentification PostgreSQL, un backend démarré avant la base (un ou deux redémarrages sont normaux).
- `FailedCreate … serviceaccount not found` (`kubectl get events -n campus`) : le template `serviceaccounts.yaml` manque dans le chart (atelier 09, Exercice 2, Étape 2, point 2).
- Cibles à `0` : vérifie `kubectl get networkpolicy -n campus backend-depuis-monitoring` (point 3 du même exercice).

</details>

---

## Exercice 4 — Atelier fil rouge : assembler en autonomie la chaîne de contrôle, de la build à la production (≈ 50 min)

> **Ce que tu vas comprendre :** une chaîne de contrôle n'est pas une liste d'outils. Elle vaut par ses **seuils bloquants**, par la **traçabilité** de chaque passage en production, et par ce qui tient encore quand quelqu'un la **contourne** (admission, détection, alerte). Tu as déjà pratiqué chaque maillon : ici, tu les assembles seul à partir d'un cahier des charges, et un script vérifie le résultat à ta place.

**Livrable attendu (évalué) :** un dépôt local `~/campus-devsecops` dont les workflows satisfont le cahier des charges, un cluster dont les maillons de déploiement, d'admission, d'exécution et de supervision sont en place, et un fichier `CHAINE-CONTROLE.md` complété : **`Résultat : 14 OK, 0 KO`** au script `verifier-chaine.sh`.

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

**Objectif :** réunir le code, le chart durci, le Terraform corrigé, les exceptions et le pipeline **naïf** livré par l'équipe, puis mesurer l'écart avec le cahier des charges.

Le pipeline `chaine-securite.yml` du starter est celui qu'on trouve trop souvent : il construit, publie `:latest` et déploie en production avec le kubeconfig administrateur, sans aucun contrôle. Lis-le, puis prépare le dépôt :

```bash
mkdir -p ~/campus-devsecops && cd ~/campus-devsecops
git init -b main
git config user.name "<ton nom>"; git config user.email "<ton e-mail>"
cp -r ~/campus-app/backend ~/campus-app/frontend ~/campus-app/campus-chart .
cp -r ~/campus-app/securite/module4/terraform-corrige terraform
cp -r ~/campus-app/securite/module4/politiques .
cp ~/campus-app/securite/module4/.checkov.yaml .
touch .trivyignore
mkdir -p .github/workflows
cp ~/campus-app/securite/module4/chaine/chaine-securite.yml .github/workflows/
cp ~/campus-app/securite/module4/chaine/CHAINE-CONTROLE.md .
cat .github/workflows/chaine-securite.yml
```

Mesure l'état de départ avec l'auto-évaluation (lance-la depuis n'importe quel dossier) :

```bash
VERIF=~/formation/"labs/03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision/Atelier-11-Falco-Chaine-Controle/scripts/verifier-chaine.sh"
bash "$VERIF" ~/campus-devsecops
```

> Résultat attendu : `Résultat : 2 OK, 12 KO`. Seuls `C11` (Falco, que tu viens d'installer, a routé les alertes de l'Exercice 2 vers Loki) et `C12` (audit actif depuis l'Étape 0) sont au vert ; `1 OK, 13 KO` si l'audit n'a pas pu être activé. Sous chaque `[KO]`, la ligne `->` donne le **premier** écart trouvé : relance le script après chaque correction.

> **❓ À toi de répondre**
> 1. Le pipeline naïf lit `secrets.KUBECONFIG_ADMIN` et utilise `actions/checkout@main`. Qu'obtient un attaquant qui compromet le dépôt `actions/checkout`, ou n'importe quelle action tierce du pipeline ?
> 2. `C11` et `C12` sont déjà verts : la détection et la trace fonctionnent. Pourquoi cela ne suffit-il pas à rendre la chaîne acceptable ?

### Étape 2 — Compléter la chaîne selon le cahier des charges (≈ 35 min)

**Objectif :** satisfaire les 14 exigences, sans commande fournie, à partir de ce que tu as fait aux ateliers précédents.

| N° | Exigence | Déjà pratiqué à |
| :--- | :--- | :--- |
| C1 | **Avant build** : le pipeline analyse `backend/Dockerfile` avec Hadolint v2.15.1 (seuil explicite `--failure-threshold`) et Trivy config (HIGH et CRITICAL, bloquant). Le Dockerfile backend passe Hadolint et son étape finale tourne sous un `USER` non-root | Atelier 04 (Module 2), exercice 1 ; atelier 02, exercice 1 |
| C2 | **Image** : Trivy 0.76.2 scanne l'image construite et bloque sur CRITICAL corrigeable **avant** toute publication ; publication sur GHCR seulement depuis `main`, digest relevé. Un workflow planifié (`schedule:`) rescanne chaque jour les images en production. Toute entrée de `.trivyignore` est justifiée par un commentaire juste au-dessus et datée (`exp:AAAA-MM-JJ`) | Atelier 04 (Module 2), exercices 1 et 4 ; atelier 03, exercice 2, étape 3 |
| C3 | **Manifests et chart** : le pipeline rend le chart avec `values-securise.yaml` et un mot de passe factice, refuse un mot de passe dans les `values*.yaml`, exige un score Kubesec 2.14.2 **≥ 10 par Deployment** et passe Checkov 3.4.0 avec `.checkov.yaml`. Chaque exception est justifiée (commentaire dans `.checkov.yaml`, texte après `=` dans les annotations). Le chart du dépôt passe réellement ces seuils, et son Ingress ne route rien directement vers le backend (`ingress.backendDirect: false`) | Atelier 09, exercices 1 et 2 ; atelier 07, exercice 3, étape 5 |
| C4 | **IaC** : le pipeline passe tfsec 1.28.14 (`--minimum-severity HIGH`) et la politique maison `CKV2_CAMPUS_1` sur `terraform/`, et le Terraform du dépôt les passe | Atelier 09, exercice 3 |
| C5 | **Épinglage** : chaque action en version complète (`vX.Y.Z`) ou par SHA, runner versionné (pas `ubuntu-latest`), aucune image `:latest`, versions des cinq outils écrites dans le pipeline ; `.github/dependabot.yml` surveille au moins l'écosystème `github-actions` | Atelier 04 (Module 2), exercices 1 et 5 ; atelier 03, exercice 3, étape 3 |
| C6 | **Permissions** : `permissions:` en lecture seule au niveau de **chaque** workflow ; l'écriture est accordée job par job, seulement là où elle sert (`packages`, `issues`) | Atelier 04 (Module 2), exercices 1 et 4 |
| C7 | **Aucun secret en clair** dans ce qui sera commité : `.gitignore` exclut `*.pem`, `*.tfstate*`, `kubeconfig*` et `.env`, et aucun fichier suivi ne contient de mot de passe, jeton ou clé | Atelier 03, exercice 1 ; atelier 04 (Module 2), exercice 1, étape 1 |
| C8 | **Déploiement** : un job dépend (`needs:`) des contrôles, est soumis à l'environnement `production` (approbation) et transmet l'image **par digest** ; aucun kubeconfig dans les secrets GitHub. Dans le cluster, le ServiceAccount `campus-ci-deployer` peut mettre à jour un Deployment de `campus`, et **rien d'autre** (ni Secrets, ni création de pods, ni `exec`, ni autre namespace) | Atelier 06 *Accès au cluster et RBAC* (Module 3), exercice 4, étape 3 |
| C9 | **Production** : `campus` tourne avec le chart durci (backend non-root, 7 NetworkPolicies, Ingress sans route directe vers le backend), les 3 Deployments sont prêts et **chaque image est désignée par son digest** | Exercice 3 de cet atelier ; atelier 03, exercice 3, étape 3 |
| C10 | **Admission** : un pod privilégié est **refusé** dans `campus`, quel que soit son auteur | Atelier 07, exercice 1, étape 3 ; atelier 08 |
| C11 | **Exécution** : Falco est prêt sur chaque nœud avec les deux règles campus, Falcosidekick est prêt, et des alertes Falco concernant `campus` sont dans Loki | Exercices 1 et 2 de cet atelier |
| C12 | **Traces de l'API** : l'audit de l'API server est actif et event-exporter collecte les événements | Atelier 10, exercices 2 et 3 |
| C13 | **Alertes** : le groupe `campus-securite` est chargé dans Prometheus (3 règles `ok`), les cibles campus sont à `1`, et **une nouvelle règle d'alerte** se déclenche quand l'admission refuse un pod | Atelier 10, exercice 4 |
| C14 | **Livrable** : `CHAINE-CONTROLE.md` garde les sections du gabarit, au moins 12 points de contrôle numérotés, plus aucun texte entre chevrons ni « … », cite chaque outil et l'admission, et il est **commité** | Atelier 05 *Fil rouge Dockerfile* (Module 2), exercice 2 ; atelier 08, exercice 3 |

Organise-toi en trois passes, en relançant `bash "$VERIF"` après chacune :

1. **Le dépôt** (C1 à C8, ≈ 20 min) : corrige `.github/workflows/chaine-securite.yml`, ajoute les fichiers qui manquent (`.gitignore`, rescan, Dependabot) et corrige `backend/Dockerfile`.
2. **Le cluster** (C8 à C13, ≈ 10 min) : identité CI, images par digest, admission, règle d'alerte. Range tes manifests dans `~/campus-app/securite/module4/`.
3. **Le livrable** (C14, ≈ 5 min, à finir à l'Étape 3) : complète `CHAINE-CONTROLE.md` à partir de ce que tu as réellement mis en place.

> **⚠️ Ne baisse jamais un seuil et n'ajoute pas d'exception pour faire passer le script.** Une exception doit être écrite, justifiée, attribuée et datée : c'est elle que le formateur lira en premier.

<details>
<summary><strong>💡 Indice : où retrouver les briques du pipeline</strong></summary>

- Hadolint, Trivy config, `docker save`, la porte Trivy image et le relevé du digest : le workflow `image-backend.yml` de l'atelier 04 du Module 2 (exercice 1). Le rescan planifié : son `rescan-production.yml` (exercice 4) ; Dependabot : son exercice 5.
- Le rendu du chart, Kubesec, Checkov et tfsec : les commandes de l'atelier 09 (exercice 2, étape 3, et exercice 3, étape 2), à placer dans un job `run:`.
- Télécharger Kubesec et tfsec **avec vérification de l'empreinte** sur un runner : reprends les commandes de `scripts/starter/01-installer-prerequis.sh` de cet atelier. Checkov s'installe avec `pipx install checkov==<version>` (préinstallé sur les runners Ubuntu).
- L'ordre des jobs se règle avec `needs:` : la publication ne doit dépendre que de jobs qui ont tous réussi.

</details>

<details>
<summary><strong>💡 Indice : C1 reste KO sur « USER non-root » ou sur Hadolint</strong></summary>

L'étape finale du Dockerfile doit créer un utilisateur système dédié (UID fixe, sans shell ni répertoire personnel) et le déclarer par un `USER` numérique, comme à l'atelier 02. Pour lire les constats de Hadolint : `docker run --rm -i hadolint/hadolint:v2.15.1 hadolint - < backend/Dockerfile`.

</details>

<details>
<summary><strong>💡 Indice : C8 — déployer sans donner le cluster à GitHub</strong></summary>

Demande-toi ce dont un runner GitHub aurait besoin pour lancer `helm upgrade` : quel identifiant stocké dans GitHub, et quel port du cluster joignable depuis où ? Le job de déploiement peut se limiter à **tracer** l'image approuvée (digest, commit, approbateur) dans le résumé du run ; la mise à jour se fait depuis le réseau d'administration, avec le jeton court d'une identité qui ne sait que changer une image. Le digest publié sort du job `image` par un `outputs:`.

</details>

<details>
<summary><strong>💡 Indice : C9 — désigner les images en marche par leur digest</strong></summary>

Le digest exact de l'image qui tourne est dans le statut de chaque pod : `kubectl get pods -n campus -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.status.containerStatuses[0].imageID}{"\n"}{end}'`. Le chart écrit `repository:tag` : une valeur de tag de la forme `<tag>@sha256:<digest>` donne une référence valide. `helm upgrade … --reuse-values` conserve la surcouche durcie et le mot de passe de l'Exercice 3. PostgreSQL redémarre sur un `emptyDir` vide : un ou deux redémarrages du backend sont normaux.

</details>

<details>
<summary><strong>💡 Indice : C10 et C13 — refuser, puis alerter sur le refus</strong></summary>

- Le refus le plus simple est un label Pod Security Admission sur le namespace (atelier 07). Avant de le poser, `kubectl label … --dry-run=server` affiche les pods existants qui ne le respecteraient pas : avec le chart durci, il n'y en a aucun.
- L'API server compte chaque évaluation Pod Security dans la métrique `pod_security_evaluations_total` (étiquettes `decision`, `mode`, `policy_level`). Vérifie d'abord qu'elle existe : `promql 'sum by (decision, mode) (pod_security_evaluations_total)'`. Écris ensuite une `PrometheusRule` sur les refus (`decision="deny"`, `mode="enforce"`), sur le modèle de `campus-alertes.yaml`. Avec Gatekeeper, l'équivalent est `apiserver_admission_webhook_rejection_count`.
- Pour voir ta règle se déclencher, tente de créer un pod privilégié dans `campus` : il est refusé, et le refus est compté.

</details>

<details>
<summary><strong>💡 Indice : C11 est KO alors que Falco tourne</strong></summary>

Le script cherche dans Loki des alertes concernant `campus` sur les **6 dernières heures**. Si l'Exercice 2 est plus ancien, rejoue un geste détecté : `kubectl exec -it -n campus deploy/campus-backend -- sh` puis `exit` (règle `Terminal shell in container`). Si Loki ne reçoit toujours rien, relis la section `falcosidekick.config.loki` de `falco-values.yaml`.

</details>

### Étape 3 — Prouver la conformité et publier le livrable (≈ 10 min)

**Objectif :** obtenir 14 `OK`, comparer avec la mesure de départ, puis commiter le livrable.

Complète toutes les cases de `CHAINE-CONTROLE.md` (outil, seuil, qui corrige, action, preuve, et surtout la section « Qui est alerté »), puis commite et relance l'auto-évaluation :

```bash
cd ~/campus-devsecops
git status --short | grep -E 'kubeconfig|\.pem|\.env|tfstate' && echo "STOP : fichier sensible" || echo "aucun fichier sensible"
git add -A && git commit -m "chaine de controle campus : pipeline, livrable"
bash "$VERIF" ~/campus-devsecops
```

> Résultat attendu : `Résultat : 14 OK, 0 KO` et `Tous les voyants sont au vert`, contre `2 OK, 12 KO` à l'Étape 1. Si l'audit de l'API server n'a pas pu être activé dans ton lab, `C12` reste KO : écris-le dans la section « Écarts » du livrable et signale-le au formateur.

> **💡 Pour remplir la colonne « Qui corrige » et la section « Qui est alerté »**, distingue celui qui **corrige** (développeur, ops) de celui qui **arbitre** une exception (responsable sécurité), et une alerte qui **réveille** quelqu'un d'une alerte qui attend le jour ouvré. Une exception que le développeur s'accorde seul n'est plus un contrôle.

> **❓ À toi de répondre**
> 1. Pourquoi le job de déploiement ne fait-il pas lui-même le `helm upgrade` ?
> 2. Le script ne voit ni GitHub ni tes collègues. Cite deux exigences que ses 14 `OK` **ne prouvent pas** complètement, et dis comment tu les prouverais.
> 3. Le contrôle d'admission (C10) n'est pas dans le pipeline : pourquoi la chaîne doit-elle quand même le citer ? Que se passerait-il si quelqu'un déployait campus depuis son poste, sans passer par GitHub Actions ?

### Étape 4 — Si le temps le permet : voir la chaîne bloquer sur GitHub (≈ 10 min)

**Objectif :** constater que la chaîne bloque réellement, puis la faire passer au vert par des corrections, pas en baissant les seuils.

Connecte-toi à GitHub avec `gh` (le jeton reste dans le trousseau de `gh`, jamais dans un fichier du dépôt), puis crée le dépôt **public** : les règles d'approbation des environnements sont gratuites sur un dépôt public, et ce dépôt ne contient aucun secret.

```bash
gh auth login
gh repo create campus-devsecops --public --source . --remote origin --push
gh run watch
gh run view --log-failed | tail -40
```

Crée l'environnement `production` avec toi comme approbateur : **Settings → Environments → New environment → `production` → Required reviewers →** ton compte **→ Save protection rules**.

Résultat attendu au premier passage : la chaîne **échoue**, très probablement sur les dépendances du backend :

| Contrôle | Constat probable | Correction à apporter |
| :--- | :--- | :--- |
| Trivy (code ou image) | CRITICAL sur le driver `org.postgresql:postgresql` 42.6.0 (CVE-2024-1597) et sur Tomcat embarqué par Spring Boot 3.2.4 | Applique la correction de l'atelier 03 (exercice 2, étapes 2 et 3) : supprime les versions forcées, monte Spring Boot à **3.5.16**, surcharge `tomcat.version`, `jackson-bom.version` et `postgresql.version`, puis documente dans `.trivyignore` l'exception datée sur les CVE de Spring MVC 6.2, sans correctif dans la branche 3.5. Monter seulement Spring Boot ne suffit pas : Tomcat et Spring MVC 3.5.16 restent CRITICAL |

Corrige, repousse (`git add -A && git commit -m "correction : <ce que tu as corrigé>" && git push`) jusqu'au vert, puis approuve le déploiement : **Actions → le run → Review deployments → production → Approve and deploy**. Le résumé du run contient le digest, le commit et l'approbateur.

> **❓ À toi de répondre**
> Le seuil Trivy est « CRITICAL corrigeable ». Que se passe-t-il le jour où une CVE CRITICAL **sans correctif** touche une dépendance de campus-backend ? Qui décide, et sur quels critères ?

<details>
<summary><strong>💡 Indice : le run échoue sur un autre contrôle</strong></summary>

Lis la première erreur de `gh run view --log-failed`, pas la dernière. Un contrôle que l'auto-évaluation avait validé en local et qui échoue sur le runner vient en général d'un chemin (le job ne part pas de la racine du dépôt), d'un fichier non commité (`.checkov.yaml`, `politiques/`) ou d'une limitation de débit. Deux cas fréquents :

- `TOOMANYREQUESTS` au téléchargement de la base Trivy : ajoute `--db-repository public.ecr.aws/aquasecurity/trivy-db:2` ;
- `remote Maven repository returned 429 Too Many Requests` pendant `trivy fs` : Trivy interroge Maven Central pour résoudre le `pom.xml`. Monte le cache déjà rempli par `mvn verify` dans son conteneur : `-v "$HOME/.m2:/root/.m2:ro"`.

Si la publication échoue sur `denied: permission_denied: write_package`, le package GHCR existe déjà et appartient à un autre dépôt (celui des ateliers 03-04) : nomme l'image d'après le dépôt, `ghcr.io/${GITHUB_REPOSITORY,,}/backend`.

On corrige la cause, on ne baisse jamais le seuil.

</details>

---

## Et pour l'atelier suivant ?

Ta chaîne détecte, alerte et bloque, mais elle ne dit pas comment **limiter les dégâts** quand un pod est quand même compromis, ni comment tenir le cluster à jour dans la durée. Le Module 5 repart des risques du Module 1 et de ta chaîne de contrôle : cloisonnement (quotas, PDB, NetworkPolicies), gestion des vulnérabilités et des mises à jour, audits réguliers (kube-bench, Docker Bench), puis plan de durcissement par étapes.

L'atelier 12 repart de son propre starter : tu peux garder ton travail (`~/campus-app/securite/module4/`, dépôt `campus-devsecops`), son script sauvegarde ta copie avant de la recréer. Le label Pod Security, le ServiceAccount `campus-ci-deployer` et ta règle d'alerte d'admission disparaissent avec le namespace `campus` au nettoyage : garde leurs manifests, le plan de durcissement du Module 5 les reprendra.

## Nettoyage

Fin du Module 4 : supprime tout ce que les ateliers 09 à 11 ont créé dans le cluster.

Sur **`k8s-control`**, si l'audit est actif, restaure le manifest d'origine de l'API server (l'audit s'arrête ; le chiffrement des Secrets au repos de l'atelier 06, contenu dans la sauvegarde, est conservé) :

```bash
if sudo test -f /root/kube-apiserver.yaml.avant-audit; then
  sudo cp /root/kube-apiserver.yaml.avant-audit /etc/kubernetes/manifests/kube-apiserver.yaml
  sleep 60; until sudo crictl ps --name kube-apiserver --state running -q | grep -q .; do sleep 5; done; echo "API server relancé"
  sudo rm -rf /etc/kubernetes/audit /var/log/kubernetes/audit /root/kube-apiserver.yaml.avant-audit
else
  echo "Audit jamais activé : rien à restaurer"
fi
```

Sur **`bootstrap`** :

```bash
until kubectl get --raw /readyz > /dev/null 2>&1; do sleep 5; done; echo "API server prêt"
pkill -f "kubectl port-forward" || true
kubectl delete -f ~/campus-app/securite/module4/campus-alertes.yaml --ignore-not-found
kubectl delete -f ~/campus-app/securite/module4/campus-servicemonitor.yaml --ignore-not-found
kubectl delete -f ~/campus-app/securite/module4/event-exporter.yaml --ignore-not-found
kubectl delete prometheusrule -n campus --all --ignore-not-found   # dont ta règle d'alerte d'admission (Exercice 4)
kubectl delete pod campus-debug-priv campus-debug campus-scan campus-image-inconnue -n campus --ignore-not-found
helm uninstall falco -n falco
helm uninstall kube-prometheus-stack -n monitoring
helm uninstall loki -n monitoring
helm uninstall campus -n campus
kubectl get crd -o name | grep monitoring.coreos.com | xargs -r kubectl delete
kubectl delete ns falco monitoring campus --ignore-not-found
```

Conserve `~/campus-app/securite/module4/` (rendus, rapports, Terraform, valeurs) et le dépôt `campus-devsecops` : ce sont les preuves de ton travail. Le dépôt GitHub peut être supprimé après l'évaluation avec `gh repo delete campus-devsecops`. Les contraintes Gatekeeper retirées par les scripts du Module 4 se réappliquent au besoin depuis ta copie de l'atelier 08 (`kubectl apply -f ~/campus-app.sauvegarde-<date>/securite/gatekeeper-constraints.yaml`), ou en rejouant l'atelier 08.

---

## Pour aller plus loin (hors programme)

- **Envoyer les audit logs dans Loki** : ajoute au DaemonSet Promtail un volume `hostPath` sur `/var/log/kubernetes/audit` (nœud control plane) et une `extraScrapeConfigs`, ou utilise le plugin `k8saudit` de Falco pour appliquer des règles aux événements d'audit.
- **Signer l'image et produire un SBOM** : `cosign sign` (mode keyless OIDC de GitHub Actions) et `syft` dans le job `image`, puis vérification de la signature à l'admission.
- **Épingler toutes les actions par SHA de commit** plutôt que par version, et laisser Dependabot proposer les mises à jour.
- **Exécuter le déploiement depuis le cluster** (GitOps : Argo CD ou Flux tire la version approuvée) plutôt que depuis un poste avec le jeton court de `campus-ci-deployer`.
- **Router les alertes Prometheus** vers une messagerie (récepteur Alertmanager) et les alertes Falco critiques vers Alertmanager (sortie `alertmanager` de Falcosidekick).
- **Kubesec en service HTTP** (`kubesec http 8080`) : un seul serveur interrogé par tous les pipelines de l'entreprise.

---

## Ce qui vient de se passer

Tu as pris campus-app tel qu'il partirait en production et tu l'as fait passer par toute la chaîne. En amont (atelier 09), Kubesec et Checkov ont jugé le rendu du chart et tfsec le Terraform. Tu as constaté leurs angles morts (score positif pour un conteneur root, mot de passe invisible, `Route` ignorée, durcissement appliqué hors du chart) et tu les as comblés : seuil plus haut, garde-fou, politique maison, chart qui porte tout le durcissement. En aval (ateliers 10 et 11), tu as attaqué l'application : sondage d'Actuator, abus de l'API, shell, lecture de `/etc/shadow`, pod privilégié, scan de PostgreSQL. Chaque geste a laissé une trace dans au moins une source centralisée : logs Loki, événements, audit logs, métriques et alertes Prometheus, alertes Falco routées dans Loki. Le chart durci a ensuite rendu ces gestes **inefficaces** sans les rendre **invisibles**. Enfin, tu as assemblé seul, à partir d'un cahier des charges, la chaîne complète : un pipeline naïf (kubeconfig administrateur dans GitHub, `:latest`, `write-all`, mot de passe en clair) est devenu une suite de contrôles bloquants qui publie par digest, une identité CI qui ne sait que changer une image, une admission qui refuse ce qui contourne le pipeline, une détection et des alertes qui disent qui réagit. L'auto-évaluation est passée de `2 OK, 12 KO` à `14 OK`, et `CHAINE-CONTROLE.md` documente qui bloque quoi, à quelle étape, et qui est alerté.

## Points clés

- Falco **détecte** mais ne bloque pas : la prévention vient de la configuration (non-root, pas de jeton, NetworkPolicy) et de l'admission.
- Logs (quoi), événements (pourquoi Kubernetes a agi), audit (qui), métriques (combien) et Falco (quel appel système) se complètent : aucun ne suffit seul.
- Une alerte n'a de valeur que routée hors du nœud attaqué (Falcosidekick → Loki) et corrélable avec les autres sources.
- Une exception n'est acceptable que **écrite, justifiée, attribuée et datée** (`.checkov.yaml`, annotation, `#tfsec:ignore`, `.trivyignore` avec `exp:`).
- Une chaîne de contrôle vaut par ses **seuils bloquants** et par la **traçabilité** de chaque passage en production, pas par le nombre d'outils.
- Le pipeline peut être contourné : l'**admission** refuse, l'**audit** et **Falco** voient, une **alerte** prévient. Une chaîne se juge aussi à ce qui tient quand on passe à côté.

## Questions de réflexion

1. Le frontend relaie encore `/actuator/prometheus` au public après durcissement. Quelle correction proposerais-tu, et dans quel fichier ?
2. Tu as accepté `CKV_K8S_35` (secret en variable d'environnement). Quel risque concret cela laisse-t-il, et comment le supprimer pour PostgreSQL et Spring Boot ?
3. Le seuil Trivy est « CRITICAL corrigeable ». Que se passe-t-il le jour où une CVE CRITICAL **sans correctif** touche une dépendance de campus-backend ? Qui décide, et sur quels critères ?
4. Les audit logs restent sur le disque du control plane. Que pourrait faire un attaquant devenu administrateur du cluster, et comment l'en empêcher ?
5. Les NetworkPolicies de campus filtrent l'entrée et la sortie, mais le backend accepte tout le namespace `monitoring`. Quel scénario de mouvement latéral reste possible, et quelle politique ajouterais-tu ?
6. Quelles alertes de ce module réveilleraient quelqu'un la nuit, et lesquelles attendraient le lendemain ? Sur quoi fondes-tu ce tri ?

## Critères de validation

- [ ] Falco a émis `Terminal shell in container`, `Read sensitive file untrusted`, `Shell dans un conteneur privilegie` et `Outil de reconnaissance reseau dans un conteneur`, et ces alertes sont retrouvées dans Loki (`{source="syscall"}`).
- [ ] Si l'audit est actif : la création de `campus-debug-priv` est retrouvée dans l'audit log avec son auteur et le code `201`.
- [ ] Après `helm upgrade` avec le chart durci : `id` renvoie `uid=10001`, `/etc/shadow` est refusé, le jeton est absent, `nmap` voit `5432/tcp filtered`, et `promql 'up{namespace="campus"}'` renvoie toujours deux cibles à `1`.
- [ ] La mesure de départ de `verifier-chaine.sh` sur le pipeline naïf est notée (`2 OK, 12 KO`, ou `1 OK, 13 KO` sans audit).
- [ ] `bash scripts/verifier-chaine.sh ~/campus-devsecops` affiche `Résultat : 14 OK, 0 KO`, sans seuil baissé ni exception non justifiée.
- [ ] Un pod privilégié est refusé dans `campus`, et la règle d'alerte sur les refus d'admission est chargée dans Prometheus.
- [ ] `CHAINE-CONTROLE.md` est complété (plus aucun texte entre chevrons) et commité dans `campus-devsecops`.
- [ ] Si le temps le permet : le dépôt GitHub `campus-devsecops` a au moins un run rouge (contrôle bloquant) puis un run vert approuvé sur `production`.
