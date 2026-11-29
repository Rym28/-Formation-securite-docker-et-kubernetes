# Atelier 10 — Détecter les comportements anormaux et définir la chaîne de contrôle

> **Module Dawan : 4 — Intégrer la sécurité Kubernetes dans les pipelines et la supervision** · **Objectifs visés : 3 (intégrer des contrôles de sécurité dans les pipelines CI/CD) et 4 (superviser la sécurité et limiter l'impact d'une compromission)** · **Jour 3** · **Durée : ≈ 85 min** · **Atelier fil rouge du Module 4**

## Objectifs pédagogiques

- Tu sauras **détecter** les comportements anormaux dans un conteneur (shell, fichier sensible, pod privilégié, scan interne) avec **Falco** et des règles maison.
- Tu sauras **router** les alertes Falco vers Loki et les **corréler** avec les audit logs pour reconstituer une chronologie d'attaque.
- Tu sauras **remédier** en déployant le chart durci, puis **vérifier** que l'attaque devient inefficace sans devenir invisible.
- Tu sauras **assembler** les contrôles du Module 4 dans un pipeline GitHub Actions à seuils bloquants.
- Tu sauras **documenter** une chaîne de contrôle de la build à la production (livrable `CHAINE-CONTROLE.md`).

**La règle : aucune configuration n'atteint le cluster sans analyse statique, et aucun comportement anormal n'y passe inaperçu.**

---

## Contexte métier

Quelqu'un ouvre un shell dans un pod `campus-backend`, lit `/etc/shadow`, lance un pod privilégié et scanne PostgreSQL. À l'atelier 08, tu as analysé et corrigé le chart et le Terraform ; à l'atelier 09, tu as centralisé les logs, les événements, les audit logs et les métriques, et tu as fait sonner tes premières alertes. Mais aucune de ces sources ne voit un `cat /etc/shadow` dans un conteneur : ce n'est ni une erreur HTTP, ni une ligne de log applicatif, ni un appel à l'API. Il reste à observer les **appels système**, à remplacer enfin la version d'origine de campus-app par le chart durci, et à automatiser toute la chaîne pour que la prochaine livraison ne puisse plus partir sans contrôle.

### Le fil rouge — Campus Summer Portal

| Composant | Ce qui tourne encore dans `campus` (version d'origine) | Ce que le chart durci des ateliers 07-08 apporte |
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
| Charts de supervision | `loki-stack` 2.10.2, `kube-prometheus-stack` 92.14.1 | Supervision (fin de l'atelier 09) |
| Compte GitHub + `gh` | `gh` 2.65.0 | Exercice 4 |

Cet atelier est **indépendant** : son dossier `scripts/starter/` recrée le point de départ, que tu aies fait les ateliers 08 et 09 ou non.

| Fichier | Contenu |
| :--- | :--- |
| `01-installer-prerequis.sh` | Vérifie `kubectl`, Helm, `git`, `curl` et `ssh`, installe `jq`, `openssl` et GitHub CLI `gh` 2.65.0 (empreinte SHA-256 vérifiée), vérifie l'accès au cluster et que le contrôleur Traefik est `Running`. |
| `02-preparer-environnement.sh` | Sauvegarde ton `~/campus-app` existant dans `~/campus-app.sauvegarde-<date>` et recrée ta copie (fichiers ci-dessous) ; retire les contraintes Gatekeeper et un Falco d'un passage précédent ; déploie campus-app **d'origine** ; installe ou met à jour Loki et kube-prometheus-stack (ressources limitées), event-exporter, le ServiceMonitor et les règles d'alerte de l'atelier 09 ; active l'audit de l'API server par SSH sur `k8s-control` (option `--sans-audit` pour ne pas y toucher). |
| `env.sh` | À **sourcer** dans chaque terminal : définit `CTRL_IP` et `CLE_SSH` (clé des nœuds, cherchée sur bootstrap) et charge `logql`, `logql_count` et `promql` depuis `outils.sh`. |
| `fichiers/campus-chart/` | Le chart durci et corrigé (ateliers 07 et 08) : ServiceAccounts, 7 NetworkPolicies, sondes, exceptions annotées, Actuator réduit, mot de passe obligatoire |
| `fichiers/module4/` | Les preuves des ateliers 08 et 09 : `.checkov.yaml`, `politiques/`, `terraform/`, `terraform-corrige/`, `outils.sh`, `loki-values.yaml`, `kps-values.yaml`, `event-exporter.yaml`, `campus-servicemonitor.yaml`, `campus-alertes.yaml` |
| `fichiers/audit/policy.yaml` | La politique d'audit de l'atelier 09 (Secrets au niveau `Metadata`, `exec`, RBAC, créations de pods), copiée sur `k8s-control` |

Place-toi dans le dossier de l'atelier, lance les deux scripts, puis charge les variables :

```bash
cd ~/formation/"labs/03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision/Atelier-10-Falco-Chaine-Controle"
bash scripts/starter/01-installer-prerequis.sh
bash scripts/starter/02-preparer-environnement.sh
source scripts/starter/env.sh
```

Résultat attendu : `gh version 2.65.0`, puis `==> Environnement prêt pour l'atelier 10` précédé de `info : audit de l'API server actif`, et enfin `Fonctions logql, logql_count et promql chargées.` Si les piles de supervision sont absentes, le second script les installe : compte 5 à 10 minutes.

**Pendant que le second script travaille**, lis la section `customRules` de l'Exercice 1 (les deux règles maison) et `scripts/starter/fichiers/audit/policy.yaml`. Pour chaque geste de l'attaquant du « Contexte métier » (shell, lecture de `/etc/shadow`, pod privilégié, scan de PostgreSQL), note qui le verra : Falco, l'audit de l'API server, ou les deux.

<details>
<summary><strong>💡 Indice : ton clone du dépôt de formation n'est pas dans <code>~/formation</code></strong></summary>

Les commandes de l'atelier utilisent `~/formation`. Crée un lien une fois pour toutes : `ln -s <chemin de ton clone> ~/formation`. Les scripts, eux, se repèrent seuls à partir de leur propre emplacement.

</details>

<details>
<summary><strong>💡 Indice : le script annonce « audit NON activé » ou « activation de l'audit impossible »</strong></summary>

L'atelier fonctionne quand même : seule la corrélation « qui a créé le pod privilégié » (Exercice 2, Étape 3, partie « Sur `k8s-control` ») sera impossible, saute-la. Pour l'activer, place la clé `labsuser.pem` (**AWS Details → Download PEM**) dans `~/formation/labs/00-Installation-Cluster/terraform/` et relance le second script. S'il annonce une restauration du manifest d'origine, l'API server n'a pas redémarré avec l'audit : préviens le formateur.

</details>

> **⚠️ Contrôles d'admission de l'atelier 07.** Si Gatekeeper ou des labels Pod Security Admission restaient actifs sur `campus`, le pod privilégié de l'Exercice 2 serait refusé. Ce refus est normal (c'est la prévention du Module 3), mais il empêche d'observer la détection : le script supprime donc les contraintes Gatekeeper (Gatekeeper reste installé) et recrée `campus` sans label PSA si besoin.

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

Résultat attendu : les releases `campus`, `loki` et `kube-prometheus-stack` en `deployed` ; `0` pod de `monitoring` hors `Running` ; `uid=0(root)` ; dans `module4/`, notamment `outils.sh`, `kps-values.yaml`, `campus-alertes.yaml`, `.checkov.yaml`, `politiques/`, `terraform-corrige/` ; `1` (mot de passe obligatoire), `7` (NetworkPolicies du chart durci) et `--audit-policy-file=/etc/kubernetes/audit/policy.yaml`.

Si l'audit est actif, ouvre une session SSH sur `k8s-control` dans un **troisième terminal** : tu y reliras le journal à l'Exercice 2.

```bash
source ~/formation/"labs/03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision/Atelier-10-Falco-Chaine-Controle/scripts/starter/env.sh"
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

Supprime Falco, les pods de test et mets de côté le dépôt local du pipeline, puis relance le second script : il remet la version d'origine de campus-app si le chart durci a déjà été déployé (Exercice 3), et réapplique le ServiceMonitor et les règles d'alerte.

```bash
helm uninstall falco -n falco 2>/dev/null
kubectl delete ns falco --ignore-not-found
kubectl delete pod campus-debug-priv campus-debug campus-scan -n campus --ignore-not-found
[ -d ~/campus-devsecops ] && mv ~/campus-devsecops ~/campus-devsecops.bak.$(date +%Y%m%d%H%M)
cd ~/formation/"labs/03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision/Atelier-10-Falco-Chaine-Controle"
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
> 1. Le pod privilégié a été créé sans aucun refus. Quels contrôles de l'atelier 07 l'auraient empêché, et pourquoi les as-tu retirés pour cet exercice ?
> 2. La règle `Shell dans un conteneur privilegie` a la priorité `CRITICAL`, l'outil de scan `WARNING`. Défends ce choix.

<details>
<summary><strong>💡 Indice : le pod privilégié est refusé</strong></summary>

Un message `violates PodSecurity "restricted…"` ou `admission webhook "validation.gatekeeper.sh" denied` signifie que les contrôles d'admission de l'atelier 07 sont encore actifs : la prévention fonctionne. Retire-les comme indiqué dans l'encadré de l'Étape 0, ou crée un namespace de test sans contrainte et rejoue les commandes avec `-n <ce namespace>` (adapte alors les filtres `ns=campus`).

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
> Falco a-t-il bloqué l'attaque ? Qu'est-ce qui, dans ce que tu as construit aux ateliers 07 et 08, l'aurait **empêchée** ?

<details>
<summary><strong>💡 Indice : détecter n'est pas empêcher</strong></summary>

Relis le résultat de chaque geste : `/etc/shadow` s'est-il affiché ? Le scan a-t-il trouvé des ports ouverts ? Puis reprends les trois lignes du tableau du fil rouge (colonne « Ce que le chart durci apporte ») et l'admission vue au Module 3 : laquelle aurait rendu chaque geste impossible ?

</details>

---

## Exercice 3 — Remédier et vérifier (≈ 10 min)

> **Ce que tu vas comprendre :** le chart durci des ateliers 07 et 08 rend les gestes de l'attaquant **inefficaces** sans les rendre **invisibles** : la détection continue de fonctionner sur la version corrigée.

### Étape 1 — Déployer le chart durci et rejouer l'attaque

**Objectif :** remplacer la version vulnérable par le chart durci de l'atelier 08, puis rejouer l'attaque.

> Le chart durci est dans `~/campus-app/campus-chart` : tu l'as corrigé à l'atelier 08 (Exercice 2), ou l'Étape 0 l'a copié depuis le starter. Vérifie-le : `grep -c required ~/campus-app/campus-chart/templates/postgres.yaml` doit afficher `1`.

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

Résultat attendu : le tableau de bord, `{"status":"UP"}` **sans** détail des composants, et les deux cibles Prometheus à `1` (la NetworkPolicy `backend-depuis-monitoring` ajoutée à l'atelier 08 laisse passer le namespace `monitoring` ; patiente 30 secondes après le redéploiement).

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
- `FailedCreate … serviceaccount not found` (`kubectl get events -n campus`) : le template `serviceaccounts.yaml` manque dans le chart (atelier 08, Exercice 2, Étape 2, point 2).
- Cibles à `0` : vérifie `kubectl get networkpolicy -n campus backend-depuis-monitoring` (point 3 du même exercice).

</details>

---

## Exercice 4 — Atelier fil rouge : définir une chaîne de contrôle de sécurité, de la build à la production (≈ 40 min)

> **Ce que tu vas comprendre :** une chaîne de contrôle vaut par ses **seuils bloquants** et par la **traçabilité** de chaque passage en production, pas par le nombre d'outils. Tu automatises les contrôles de l'atelier 08, tu ajoutes l'analyse du code et de l'image, et tu documentes qui réagit à quoi.

**Livrable attendu (évalué) :** un dépôt GitHub `campus-devsecops` dont le pipeline enchaîne les contrôles de l'atelier 08 (chart et Terraform), plus l'analyse du code et de l'image, et un fichier `CHAINE-CONTROLE.md` complété.

```mermaid
flowchart LR
  A[Commit / PR] --> B[1. Code<br/>tests Maven, Semgrep,<br/>Trivy fs]
  A --> C[2. Configurations<br/>Trivy config, Kubesec,<br/>Checkov, tfsec]
  B --> D[3. Image<br/>build, Trivy image,<br/>push GHCR]
  C --> D
  D --> E[4. Déploiement<br/>approbation manuelle]
  E --> F[Cluster<br/>admission - Module 3]
  F --> G[Exécution<br/>Falco, Loki, Prometheus,<br/>audit logs]
```

### Étape 1 — Préparer le dépôt

**Objectif :** réunir dans un dépôt le code, le chart durci, le Terraform corrigé et les exceptions.

```bash
mkdir -p ~/campus-devsecops && cd ~/campus-devsecops
git init -b main
cp -r ~/campus-app/backend ~/campus-app/frontend ~/campus-app/campus-chart .
cp -r ~/campus-app/securite/module4/terraform-corrige terraform
cp -r ~/campus-app/securite/module4/politiques .
cp ~/campus-app/securite/module4/.checkov.yaml .
touch .trivyignore
cat > .gitignore <<'EOF'
target/
.terraform/
*.tfstate*
*.tfvars
kubeconfig*
*.pem
.env
EOF
ls -a
```

> **Plan B** : si tu veux d'abord voir la chaîne bloquer sur la configuration, copie le chart d'origine (`~/formation/campus-app/campus-chart`) et le Terraform vulnérable (`~/campus-app/securite/module4/terraform`) à la place des versions corrigées. Le job `configurations` échouera, et c'est le résultat attendu : la chaîne bloque.

### Étape 2 — Écrire le pipeline

**Objectif :** traduire la chaîne en jobs GitHub Actions dont chaque étape a un seuil bloquant explicite.

Le pipeline utilise l'outillage Java de campus-app : tests Maven, Semgrep pour le code, Trivy pour les dépendances Maven, les secrets, le Dockerfile et l'image. Aucun secret n'est à créer : la publication sur GHCR utilise le jeton éphémère `GITHUB_TOKEN`, limité par le bloc `permissions`.

```bash
mkdir -p .github/workflows
cat > .github/workflows/chaine-securite.yml <<'EOF'
name: Chaine de controle campus

on:
  push:
    branches: ["main"]
  pull_request:
    branches: ["main"]

# Moindre privilège : lecture seule par défaut, élargie job par job
permissions:
  contents: read

env:
  TRIVY_VERSION: v0.76.1

jobs:
  code:
    name: 1. Code et dependances
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v6.0.3
      - uses: actions/setup-java@v6.0.1
        with:
          distribution: temurin
          java-version: "21"
          cache: maven
      - name: Build et tests Maven
        run: mvn -B -f backend/pom.xml verify
      - name: SAST Java (Semgrep) - bloquant sur ERROR
        run: |
          pipx install semgrep==1.181.1
          semgrep scan --config p/java --error --severity ERROR backend/src
      - name: SCA et secrets (Trivy fs) - bloquant sur CRITICAL corrigeable
        # Action épinglée par SHA de commit : un tag peut être déplacé par un attaquant
        uses: aquasecurity/trivy-action@ed142fd0673e97e23eac54620cfb913e5ce36c25 # v0.36.0
        with:
          scan-type: fs
          scan-ref: backend
          scanners: vuln,secret
          severity: CRITICAL
          ignore-unfixed: true
          exit-code: "1"
          trivyignores: .trivyignore
          version: ${{ env.TRIVY_VERSION }}

  configurations:
    name: 2. Configurations (Dockerfile, chart, Terraform)
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v6.0.3
      - name: Dockerfile backend (Trivy config) - bloquant sur HIGH
        uses: aquasecurity/trivy-action@ed142fd0673e97e23eac54620cfb913e5ce36c25 # v0.36.0
        with:
          scan-type: config
          scan-ref: backend
          severity: HIGH,CRITICAL
          exit-code: "1"
          version: ${{ env.TRIVY_VERSION }}
      - uses: azure/setup-helm@v5.0.1
        with:
          version: v3.22.1
      - name: Aucun mot de passe dans les values du chart
        run: |
          if grep -nE 'password:[[:space:]]*([^"[:space:]#]|"[^"]+")' campus-chart/values*.yaml; then
            echo "::error::Mot de passe en clair dans les values du chart"; exit 1
          fi
      - name: Rendu du chart avec les valeurs de production
        run: |
          helm lint campus-chart --set database.credentials.password=FACTICE-ci
          helm template campus campus-chart -n campus -f campus-chart/values-securise.yaml \
            --set database.credentials.password=FACTICE-ci > rendu.yaml
      - name: Kubesec - score minimal 10 par Deployment
        run: |
          curl -sSLO https://github.com/controlplaneio/kubesec/releases/download/v2.14.2/kubesec_linux_amd64.tar.gz
          curl -sSLO https://github.com/controlplaneio/kubesec/releases/download/v2.14.2/kubesec_checksums.txt
          grep ' kubesec_linux_amd64.tar.gz$' kubesec_checksums.txt | sha256sum -c -
          tar xzf kubesec_linux_amd64.tar.gz kubesec
          ./kubesec scan rendu.yaml > kubesec.json || true
          jq -r '.[] | select(.object|startswith("Deployment/")) | "\(.score)\t\(.object)"' kubesec.json
          test "$(jq '[.[] | select(.object|startswith("Deployment/")) | select(.score < 10)] | length' kubesec.json)" -eq 0
      - name: Checkov - manifests rendus et politique Terraform maison
        run: |
          pipx install checkov==3.4.0
          checkov --config-file .checkov.yaml -f rendu.yaml --framework kubernetes
          checkov -d terraform --framework terraform --external-checks-dir politiques --check CKV2_CAMPUS_1 --compact
      - name: tfsec - bloquant sur HIGH et CRITICAL
        run: |
          curl -sSLO https://github.com/aquasecurity/tfsec/releases/download/v1.28.14/tfsec-linux-amd64
          curl -sSLO https://github.com/aquasecurity/tfsec/releases/download/v1.28.14/tfsec_checksums.txt
          grep ' tfsec-linux-amd64$' tfsec_checksums.txt | sha256sum -c -
          chmod +x tfsec-linux-amd64
          ./tfsec-linux-amd64 terraform --minimum-severity HIGH

  image:
    name: 3. Build et scan de l'image
    needs: [code, configurations]
    runs-on: ubuntu-24.04
    permissions:
      contents: read
      packages: write
    outputs:
      image: ${{ steps.publication.outputs.image }}
    steps:
      - uses: actions/checkout@v6.0.3
      - name: Nom de l'image (GHCR exige des minuscules)
        run: echo "IMAGE=ghcr.io/${GITHUB_REPOSITORY_OWNER,,}/campus-backend:${GITHUB_SHA}" >> "$GITHUB_ENV"
      - name: Build (Maven dans le Dockerfile multi-etapes)
        run: docker build -t "$IMAGE" backend
      - name: Trivy image - bloquant sur CRITICAL corrigeable
        uses: aquasecurity/trivy-action@ed142fd0673e97e23eac54620cfb913e5ce36c25 # v0.36.0
        with:
          scan-type: image
          image-ref: ${{ env.IMAGE }}
          severity: CRITICAL
          ignore-unfixed: true
          exit-code: "1"
          trivyignores: .trivyignore
          version: ${{ env.TRIVY_VERSION }}
      - name: Publication sur GHCR (main uniquement, apres tous les controles)
        id: publication
        if: github.ref == 'refs/heads/main' && github.event_name == 'push'
        env:
          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}
        run: |
          echo "$GH_TOKEN" | docker login ghcr.io -u "$GITHUB_ACTOR" --password-stdin
          docker push "$IMAGE"
          echo "image=$IMAGE" >> "$GITHUB_OUTPUT"

  deploiement:
    name: 4. Deploiement (approbation manuelle)
    needs: image
    if: github.ref == 'refs/heads/main' && github.event_name == 'push'
    runs-on: ubuntu-24.04
    environment: production
    steps:
      - name: Trace de la mise en production
        env:
          IMAGE: ${{ needs.image.outputs.image }}
        run: |
          {
            echo "### Image validee par toute la chaine"
            echo ""
            echo "- Image : $IMAGE"
            echo "- Commit : $GITHUB_SHA"
            echo "- Approuve par : $GITHUB_ACTOR"
            echo ""
            echo "Deploiement depuis l'EC2 de lab : helm upgrade campus campus-chart -n campus -f campus-chart/values-securise.yaml --set backend.image.repository=${IMAGE%:*} --set backend.image.tag=${IMAGE##*:} --set database.credentials.password=..."
          } >> "$GITHUB_STEP_SUMMARY"
EOF
```

> **❓ À toi de répondre**
> 1. Pourquoi le job `deploiement` ne fait-il pas lui-même le `helm upgrade` ?
> 2. Retrouve dans le job `configurations` chacun des contrôles de l'atelier 08 : quel seuil a été repris tel quel, et quel garde-fou comble l'angle mort du scanner de secrets ?

<details>
<summary><strong>💡 Indice : déployer depuis la CI</strong></summary>

Demande-toi ce dont un runner GitHub aurait besoin pour lancer `helm upgrade` : quel identifiant stocké dans GitHub, et quel port du cluster joignable depuis où ? Pense ensuite au modèle inverse, où c'est le cluster qui vient chercher la nouvelle version (GitOps).

</details>

### Étape 3 — Publier, lire les échecs, corriger

**Objectif :** constater que la chaîne bloque réellement, puis la faire passer au vert par des corrections, pas en baissant les seuils.

Connecte-toi à GitHub avec `gh` (le jeton reste dans le trousseau de `gh`, jamais dans un fichier du dépôt). Crée ensuite le dépôt **public** : les règles d'approbation des environnements sont gratuites sur un dépôt public, et ce dépôt ne contient aucun secret.

```bash
gh auth login
git add . && git commit -m "chaine de controle campus : version initiale"
gh repo create campus-devsecops --public --source . --remote origin --push
```

Crée l'environnement `production` avec toi comme approbateur : sur GitHub, **Settings → Environments → New environment → `production` → Required reviewers →** ton compte **→ Save protection rules**.

Suis l'exécution :

```bash
gh run watch
gh run view --log-failed | tail -40
```

Résultat attendu au premier passage : la chaîne **échoue**, très probablement sur :

| Job / contrôle | Constat probable | Correction à apporter |
| :--- | :--- | :--- |
| `code` / Trivy fs | CRITICAL sur le driver `org.postgresql:postgresql` 42.6.0 (CVE-2024-1597) et sur Tomcat embarqué par Spring Boot 3.2.4 | Monte `postgresql` à la version de la colonne **Fixed Version** dans `backend/pom.xml`. Pour Tomcat, surcharge la version gérée par Spring Boot avec une propriété `<tomcat.version>…</tomcat.version>` (version corrigée indiquée par Trivy) ou monte Spring Boot à **3.5.16** (`spring-boot-starter-parent`, comme à l'atelier 03). |
| `configurations` / Trivy config | `DS002` (HIGH) : l'image backend tourne en root | Ajoute un utilisateur non-root dans `backend/Dockerfile` (ci-dessous) |

Correction du Dockerfile (étape d'exécution seulement) :

```dockerfile
FROM eclipse-temurin:21-jre
RUN groupadd --system --gid 10001 campus \
 && useradd --system --uid 10001 --gid campus --no-create-home campus
WORKDIR /app
COPY --from=build /workspace/target/campus-backend-0.0.1-SNAPSHOT.jar /app/app.jar
USER 10001
EXPOSE 8080
ENTRYPOINT ["java", "-jar", "/app/app.jar"]
```

Corrige, puis repousse jusqu'au vert :

```bash
git add -A && git commit -m "correction : <ce que tu as corrigé>" && git push
gh run watch
```

Une vulnérabilité CRITICAL sans correction simple dans le temps de l'atelier peut être acceptée **temporairement**. Trace-la dans `.trivyignore`, avec une date d'expiration au-delà de laquelle elle bloque de nouveau :

```text
# CVE-AAAA-NNNNN : <composant>, non exploitable car <raison>. Responsable : <nom>. Revue avant expiration.
CVE-AAAA-NNNNN exp:2027-01-31
```

Quand les jobs 1 à 3 sont verts, le job `deploiement` attend ton approbation : **Actions → le run → Review deployments → production → Approve and deploy**. Ouvre le résumé du run : il contient l'image, le commit et l'approbateur.

> **❓ À toi de répondre**
> Le seuil Trivy est « CRITICAL corrigeable ». Que se passe-t-il le jour où une CVE CRITICAL **sans correctif** touche une dépendance de campus-backend ? Qui décide, et sur quels critères ?

<details>
<summary><strong>💡 Indice : le run échoue sur un autre contrôle que ceux du tableau</strong></summary>

Lis la première erreur de `gh run view --log-failed`, pas la dernière. `Kubesec` ou `Checkov` en échec : le chart copié n'est pas celui de l'atelier 08 (vérifie `grep -c required campus-chart/templates/postgres.yaml`) ou `.checkov.yaml` manque à la racine. `Aucun mot de passe dans les values du chart` : `values.yaml` contient encore `campus_secure_password`. `tfsec` : le dossier `terraform/` contient la version vulnérable. On corrige la cause, on ne baisse jamais le seuil.

</details>

### Étape 4 — Documenter la chaîne de contrôle

**Objectif :** produire le livrable du Module 4 : pour chaque étape, l'outil, le seuil, le responsable, la réaction et la preuve.

Crée le gabarit, puis complète **toutes** les cellules `…` à partir de ce que tu as réellement observé aux ateliers 08, 09 et 10 :

```bash
cat > CHAINE-CONTROLE.md <<'EOF'
# Chaîne de contrôle de sécurité campus-app — de la build à la production

Auteur : … · Date : … · Pipeline : `.github/workflows/chaine-securite.yml` (commit …)

## 1. Points de contrôle

| # | Étape | Outil (version) | Ce qui est contrôlé | Seuil bloquant | Responsable | Action en cas d'échec | Preuve / trace |
| :- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| 1 | Commit / PR | Tests Maven | Non-régression fonctionnelle | 1 test en échec | Développeur backend | Corriger avant fusion | Log du job `code` |
| 2 | Commit / PR | Semgrep 1.181.1 (`p/java`) | … | … | … | … | … |
| 3 | Commit / PR | Trivy fs v0.76.1 | Dépendances Maven, secrets dans le code | … | … | … | … |
| 4 | Configuration | Trivy config | Dockerfile backend | … | … | … | … |
| 5 | Configuration | Garde-fou `grep` | Mot de passe dans `values*.yaml` | … | … | … | … |
| 6 | Configuration | Kubesec v2.14.2 | Rendu du chart (valeurs de production) | Score < 10 sur un Deployment | … | … | … |
| 7 | Configuration | Checkov 3.4.0 | … | … | … | … | … |
| 8 | Infrastructure | tfsec v1.28.14 + `CKV2_CAMPUS_1` | … | … | … | … | … |
| 9 | Image | Trivy image | … | … | … | … | … |
| 10 | Registre | GHCR | Publication seulement après 1 à 9, sur `main` | … | … | … | … |
| 11 | Déploiement | Environnement `production` | Approbation humaine | … | … | … | … |
| 12 | Admission (cluster) | … (Module 3 : PSA, Gatekeeper) | … | … | … | … | … |
| 13 | Exécution | Falco 0.45 (règles stables + `campus-rules.yaml`) | … | Alerte `Critical` | … | … | Loki `{source="syscall"}` |
| 14 | Supervision | Prometheus (`campus-securite`) | … | … | … | … | … |
| 15 | Supervision | Audit logs API server | … | — (détection) | … | … | … |

## 2. Exceptions acceptées

| Règle / CVE | Périmètre | Justification | Responsable | Date d'expiration |
| :--- | :--- | :--- | :--- | :--- |
| CKV_K8S_40 | `campus-frontend` | UID 101 imposé par nginx-unprivileged | … | … |
| … | … | … | … | … |

## 3. Écarts connus et prochaines actions

- … (exemple : l'image n'est pas signée ; le déploiement référence un tag et non un digest ; les audit logs restent sur le nœud)
- …

## 4. Indicateurs suivis

- … (exemple : nombre d'exécutions bloquées par contrôle, délai moyen de correction d'une CRITICAL)
EOF
```

Publie le livrable :

```bash
git add CHAINE-CONTROLE.md && git commit -m "docs : chaine de controle campus" && git push
```

> **💡 Pour remplir la colonne « Responsable »**, distingue celui qui **corrige** (développeur, ops) de celui qui **arbitre** une exception (responsable sécurité). Une exception que le développeur s'accorde seul n'est plus un contrôle.

> **❓ À toi de répondre**
> La ligne 12 (admission) n'est pas dans le pipeline : pourquoi la chaîne de contrôle doit-elle quand même la citer ? Que se passerait-il si quelqu'un déployait campus depuis son poste, sans passer par GitHub Actions ?

---

## Et pour l'atelier suivant ?

Ta chaîne détecte, alerte et bloque, mais elle ne dit pas comment **limiter les dégâts** quand un pod est quand même compromis, ni comment tenir le cluster à jour dans la durée. Le Module 5 repart des risques du Module 1 et de ta chaîne de contrôle : cloisonnement (quotas, PDB, NetworkPolicies), gestion des vulnérabilités et des mises à jour, audits réguliers (kube-bench, Docker Bench), puis plan de durcissement par étapes.

L'atelier 11 repart de son propre starter : tu peux garder ton travail (`~/campus-app/securite/module4/`, dépôt `campus-devsecops`), son script sauvegarde ta copie avant de la recréer.

## Nettoyage

Fin du Module 4 : supprime tout ce que les ateliers 08 à 10 ont créé dans le cluster.

Sur **`k8s-control`**, si l'audit est actif, restaure le manifest d'origine de l'API server (l'audit s'arrête ; le chiffrement des Secrets au repos de l'atelier 05, contenu dans la sauvegarde, est conservé) :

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
kubectl delete pod campus-debug-priv campus-debug campus-scan campus-image-inconnue -n campus --ignore-not-found
helm uninstall falco -n falco
helm uninstall kube-prometheus-stack -n monitoring
helm uninstall loki -n monitoring
helm uninstall campus -n campus
kubectl get crd -o name | grep monitoring.coreos.com | xargs -r kubectl delete
kubectl delete ns falco monitoring campus --ignore-not-found
```

Conserve `~/campus-app/securite/module4/` (rendus, rapports, Terraform, valeurs) et le dépôt `campus-devsecops` : ce sont les preuves de ton travail. Le dépôt GitHub peut être supprimé après l'évaluation avec `gh repo delete campus-devsecops`. Les contraintes Gatekeeper retirées par les scripts du Module 4 se réappliquent au besoin depuis ta copie de l'atelier 07 (`kubectl apply -f ~/campus-app.sauvegarde-<date>/securite/gatekeeper-constraints.yaml`), ou en rejouant l'atelier 07.

---

## Pour aller plus loin (hors programme)

- **Envoyer les audit logs dans Loki** : ajoute au DaemonSet Promtail un volume `hostPath` sur `/var/log/kubernetes/audit` (nœud control plane) et une `extraScrapeConfigs`, ou utilise le plugin `k8saudit` de Falco pour appliquer des règles aux événements d'audit.
- **Signer l'image et produire un SBOM** : `cosign sign` (mode keyless OIDC de GitHub Actions) et `syft` dans le job `image`, puis vérification de la signature à l'admission.
- **Épingler toutes les actions par SHA** (comme `trivy-action`) et les tenir à jour avec Dependabot.
- **Router les alertes Prometheus** vers une messagerie (récepteur Alertmanager) et les alertes Falco critiques vers Alertmanager (sortie `alertmanager` de Falcosidekick).
- **Kubesec en service HTTP** (`kubesec http 8080`) : un seul serveur interrogé par tous les pipelines de l'entreprise.

---

## Ce qui vient de se passer

Tu as pris campus-app tel qu'il partirait en production et tu l'as fait passer par toute la chaîne. En amont (atelier 08), Kubesec et Checkov ont jugé le rendu du chart et tfsec le Terraform. Tu as constaté leurs angles morts (score positif pour un conteneur root, mot de passe invisible, `Route` ignorée, durcissement appliqué hors du chart) et tu les as comblés : seuil plus haut, garde-fou, politique maison, chart qui porte tout le durcissement. En aval (ateliers 09 et 10), tu as attaqué l'application : sondage d'Actuator, abus de l'API, shell, lecture de `/etc/shadow`, pod privilégié, scan de PostgreSQL. Chaque geste a laissé une trace dans au moins une source centralisée : logs Loki, événements, audit logs, métriques et alertes Prometheus, alertes Falco routées dans Loki. Le chart durci a ensuite rendu ces gestes **inefficaces** sans les rendre **invisibles**. Enfin, tu as automatisé les contrôles amont dans un pipeline qui bloque, et documenté qui réagit à quoi.

## Points clés

- Falco **détecte** mais ne bloque pas : la prévention vient de la configuration (non-root, pas de jeton, NetworkPolicy) et de l'admission.
- Logs (quoi), événements (pourquoi Kubernetes a agi), audit (qui), métriques (combien) et Falco (quel appel système) se complètent : aucun ne suffit seul.
- Une alerte n'a de valeur que routée hors du nœud attaqué (Falcosidekick → Loki) et corrélable avec les autres sources.
- Une exception n'est acceptable que **écrite, justifiée, attribuée et datée** (`.checkov.yaml`, annotation, `#tfsec:ignore`, `.trivyignore` avec `exp:`).
- Une chaîne de contrôle vaut par ses **seuils bloquants** et par la **traçabilité** de chaque passage en production, pas par le nombre d'outils.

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
- [ ] Le dépôt `campus-devsecops` a au moins un run rouge (contrôle bloquant) puis un run vert approuvé sur `production`.
- [ ] `CHAINE-CONTROLE.md` est complété sans cellule `…` et publié dans le dépôt.
