# Atelier 07 — Durcir les pods et cloisonner le réseau

> **Module Dawan : 3 — Renforcer la sécurité d'un cluster Kubernetes** · **Objectifs visés : 1 et 2** · **Jour 2** · **Durée : ≈ 70 min**

## Objectifs pédagogiques

- Tu sauras **démontrer** ce qu'un pod sans garde-fou (`privileged`, `hostPID`, `hostPath`) peut faire au nœud qui l'héberge.
- Tu sauras **introduire** Pod Security Admission en douceur (`--dry-run=server`, puis `warn`/`audit`, puis `enforce`) et imposer le profil `restricted` au namespace `campus`.
- Tu sauras **durcir** les `securityContext` des trois composants de campus-app jusqu'à la conformité, en tenant compte des besoins réels de chaque image.
- Tu sauras **cloisonner** le réseau en *zero trust* avec des NetworkPolicies, puis **prouver** par des tests de connexion que seuls les flux légitimes passent.

**La règle : aucun pod et aucun flux n'existe dans le cluster sans avoir été explicitement autorisé ; tout le reste est refusé par défaut.**

## Contexte métier

À l'atelier 06, tu as fermé les portes d'accès au cluster : chaque composant de campus-app a son ServiceAccount dédié sans token, le mot de passe PostgreSQL est aléatoire et rangé hors Git, et les équipes ont des rôles RBAC au moindre privilège. Il reste deux brèches béantes : le **backend s'exécute en root** et rien n'empêche un pod de demander l'accès au nœud ; et le **réseau est plat** : un frontend compromis joint directement la base, n'importe quel pod du cluster interroge l'Actuator du backend, et le backend peut exfiltrer vers Internet. Cet atelier durcit les pods (Pod Security Admission + `securityContext`), puis cloisonne le réseau (NetworkPolicies).

---

### Le fil rouge — Campus Summer Portal

Le navigateur appelle le **frontend NGINX** (directement, ou par l'Ingress Controller **Traefik** sur le port 30080), qui sert le site statique et relaie `/api/*` et `/actuator/*` vers le **backend Spring Boot** ; le backend lit et écrit dans **PostgreSQL**. Le chart `campus-chart/` déploie les trois dans le namespace `campus`, avec un Secret `campus-postgres-secret`.

| Composant | Image utilisée par le chart | Port | Points d'attention |
| :--- | :--- | :--- | :--- |
| `campus-frontend` (2 réplicas) | `regaieg/campus:frontend-1.0.0` (base `nginxinc/nginx-unprivileged:1.27-alpine`, UID 101) | 8080 | Bon exemple : déjà non-root |
| `campus-backend` (2 réplicas) | `regaieg/campus:backend-1.0.0` (base `eclipse-temurin:21-jre`, **sans `USER` : root**) | 8080 | `/api/*` ; `/actuator/health` (`show-details: always`), `/actuator/prometheus` |
| `campus-postgres` (1 réplica) | `postgres:16-alpine` | 5432 | Mot de passe `campus_secure_password` dans `values.yaml`, données sur `emptyDir` |

**Au départ de cet atelier** (état préparé par `scripts/starter/`) : campus tourne avec des ServiceAccounts dédiés sans token, des rôles d'équipe et un mot de passe hors Git (atelier 06). Mais les pods s'exécutent en root sans `securityContext`, et le réseau du cluster est plat : n'importe quel pod joint la base. Tu imposes ici **Pod Security Admission** `restricted`, tu durcis les **`securityContext`** et tu cloisonnes le réseau avec des **NetworkPolicies**.

---

> **Mode d'emploi**
> - Toutes les commandes sont données : copie-les telles quelles, dans l'ordre. Les manifests longs sont **fournis** (`manifests/` ou `scripts/starter/fichiers/`) : lis-les avant de les appliquer.
> - Les blocs **« ❓ À toi de répondre »** contiennent les questions : réponds **pendant les attentes** (démarrage du backend, rollouts, installation d'un chart), sur papier ou dans `~/campus-app/securite/notes-atelier.md`. Le formateur les reprend au débriefing.
> - Les **indices** sont repliés : ouvre-les seulement si tu bloques plus de 3 minutes.
> - Chaque exercice suit la même démarche : **constater la faille → la mesurer → la corriger → prouver la correction**.

## Étape 0 — Préparer l'environnement (≈ 5 min)

Cet atelier est **indépendant** : son dossier `scripts/starter/` recrée exactement son point de départ (l'état de fin de l'atelier 06), que tu aies fait l'atelier 06 ou non. Il se pilote entièrement depuis ta **machine de lab** (`bootstrap`) : aucune commande ne se lance sur le control plane.

| Fichier | Contenu |
| :--- | :--- |
| `scripts/starter/01-installer-prerequis.sh` | Vérifie `kubectl`, `helm`, `curl`, l'accès au cluster et Traefik ; installe `openssl` s'il manque (aucun scanner n'est nécessaire ici). |
| `scripts/starter/02-preparer-environnement.sh` | Vérifie Calico, repart d'un namespace `campus` **vierge** (sans labels Pod Security ni NetworkPolicy, contraintes Gatekeeper retirées), installe dans `~/campus-app` le chart d'origine complété des fichiers ci-dessous (en **sauvegardant** ton travail existant dans `~/campus-app.sauvegarde-<date>`), génère le mot de passe de la base hors Git, crée ServiceAccounts et rôles, déploie la release `campus` et vérifie l'application et l'Ingress. |
| `scripts/starter/env.sh` | À **sourcer** : définit `NODE_IP` et les fonctions `campus_pf` (accès par `port-forward`, accès de secours) et `campus_ingress` (accès par l'Ingress Controller, NodePort 30080, hôte `campus.local`). |
| `scripts/starter/fichiers/campus-chart/templates/backend.yaml`, `frontend.yaml`, `postgres.yaml` | Les templates **paramétrables** du chart (ServiceAccount, `securityContext`, volumes `emptyDir` en écriture, `PGDATA` en sous-dossier). |
| `scripts/starter/fichiers/campus-chart/values-securise.yaml` | La surcouche de valeurs, première version : Ingress activé et identités seulement, aucun secret. |
| `scripts/starter/fichiers/securite/serviceaccounts.yaml` | Les 3 ServiceAccounts dédiés, `automountServiceAccountToken: false`. |
| `scripts/starter/fichiers/securite/rbac-equipes.yaml` | Les rôles `campus-dev-lecture` et `campus-ops` et leurs `RoleBinding`. |

Le mot de passe de la base n'est **pas** dans le starter : le script le génère dans `~/campus-app/securite/acces/db-password`, hors Git (il garde celui qui existe déjà). Le chiffrement etcd et le certificat d'alice de l'atelier 06 ne sont pas recréés : cet atelier n'en a pas besoin.

Place-toi dans le dossier de l'atelier (dans le clone du dépôt de formation, `~/formation`), lance les deux scripts, puis charge les fonctions :

```bash
cd ~/formation/"labs/02-Sécurité Kubernetes/Atelier-07-Pods-Durcis-NetworkPolicies"
bash scripts/starter/01-installer-prerequis.sh
bash scripts/starter/02-preparer-environnement.sh
source scripts/starter/env.sh
campus_pf
campus_ingress
```

> Résultat attendu : le second script affiche chaque pod `Running` avec son ServiceAccount dédié (`campus-frontend`, `campus-backend`, `campus-postgres`) et se termine par `==> Environnement prêt pour l'atelier 07` ; puis `frontend: 200  api: 200` et `ingress /: 200  ingress /api: 200`.

> **⚠️ Dans chaque nouveau terminal**, recharge les fonctions : `source ~/formation/"labs/02-Sécurité Kubernetes/Atelier-07-Pods-Durcis-NetworkPolicies/scripts/starter/env.sh"`. Relance `campus_pf` après chaque redéploiement : un `port-forward` reste attaché à un pod qui disparaît.

<details>
<summary><strong>💡 Indice : <code>cd</code> échoue (dossier introuvable)</strong></summary>

Le dépôt de formation a été cloné ailleurs que dans `~/formation`. Retrouve-le : `find ~ -maxdepth 3 -type d -name campus-app -not -path "*/campus-app/*"` affiche `<racine du clone>/campus-app` (ignore ta copie `~/campus-app`). Remplace `~/formation` par cette racine dans la commande `cd`. Les scripts, eux, se localisent tout seuls.

</details>

**Pendant le déploiement** (2 à 5 min), ouvre `scripts/starter/fichiers/campus-chart/templates/backend.yaml` et repère les blocs `{{- with .Values.backend.podSecurityContext }}` et `{{- with .Values.backend.securityContext }}` : c'est par eux que la surcouche `values-securise.yaml` durcira le backend à l'exercice 2. Repère aussi le volume `emptyDir` monté sur `/tmp`.

<details>
<summary><strong>Repartir de zéro</strong></summary>

Pour recommencer cet atelier depuis le début (par exemple après un `enforce` posé trop tôt ou des NetworkPolicies cassées), relance le script de préparation : il supprime le namespace `campus` (labels Pod Security et NetworkPolicies compris) et le recrée dans l'état de départ. Supprime aussi un éventuel reste de démonstration :

```bash
kubectl delete namespace demo-evasion --ignore-not-found
bash scripts/starter/02-preparer-environnement.sh
```

</details>

---

## Exercice 1 — Mesurer les privilèges et imposer Pod Security Admission (≈ 15 min)

> **Ce que tu vas comprendre :** un conteneur n'est qu'un processus du nœud ; PSA bloque à l'admission les pods qui affaiblissent l'isolation, mais ne tue jamais ce qui tourne déjà.

Un conteneur n'est qu'un processus du nœud, isolé par le noyau. Chaque privilège accordé au pod (root, capabilities, `privileged`, `hostPID`, `hostPath`…) amincit la cloison. Le contrôleur d'admission intégré **Pod Security Admission** (PSA) vérifie les pods contre trois profils normalisés : `privileged` (aucune contrainte), `baseline` (bloque les évasions connues) et `restricted` (impose non-root, pas d'escalade, capabilities supprimées, seccomp). Il se règle par labels de namespace, en trois modes : `enforce` (rejette), `warn` (avertit l'utilisateur), `audit` (note dans les journaux d'audit).

### Étape 1 — Constater les privilèges excessifs

**Objectif :** mesurer l'identité réelle des processus de campus-app et voir ce qu'un pod sans garde-fou peut faire au nœud.

```bash
for d in campus-frontend campus-backend campus-postgres; do
  echo "$d : $(kubectl exec -n campus deploy/$d -- id 2>&1)"
done
```

> Résultat attendu : le frontend est déjà en `uid=101` (image `nginx-unprivileged`, le bon exemple) ; le **backend est en `uid=0` (root)** ; `kubectl exec` dans PostgreSQL arrive aussi en root (le serveur lui-même passe en utilisateur `postgres` au démarrage, mais l'image démarre en root).

Ce que permet un pod sans aucune contrainte, dans un namespace jetable (aucun pod de ce type n'a sa place dans `campus`) :

```bash
kubectl create namespace demo-evasion
kubectl apply -f - <<'EOF'
# VOLONTAIREMENT NON SÉCURISÉ — démonstration
apiVersion: v1
kind: Pod
metadata:
  name: pod-debug
  namespace: demo-evasion
spec:
  hostPID: true
  containers:
    - name: debug
      image: alpine:3.20
      command: ["sleep", "3600"]
      securityContext:
        privileged: true
      volumeMounts:
        - name: racine-hote
          mountPath: /host
  volumes:
    - name: racine-hote
      hostPath:
        path: /
EOF
kubectl wait --for=condition=Ready pod/pod-debug -n demo-evasion --timeout=90s
kubectl exec -n demo-evasion pod-debug -- sh -c 'ps -e | grep -m3 -E "kubelet|containerd"; ls /host/etc/kubernetes; head -2 /host/etc/shadow'
kubectl delete namespace demo-evasion --wait=false
```

> Résultat attendu : le pod voit les processus `kubelet` et `containerd` du nœud (`hostPID`), la configuration Kubernetes du nœud et même `/etc/shadow` (`hostPath: /` + root). Avec `privileged: true` en plus, un `chroot /host` lui donnerait le nœud entier.

> **❓ À toi de répondre**
> 1. Le frontend tourne en `uid=101`, le backend en `uid=0`. Qu'est-ce qui, dans la construction des deux images, explique cette différence ?
> 2. Le pod de debug cumule trois réglages : `hostPID`, `privileged` et `hostPath: /`. Pour chacun, dis ce qu'il a permis (ou permettrait) d'observer ou de faire sur le nœud.

### Étape 2 — Mesurer l'écart avec le profil restricted

**Objectif :** savoir, avant de bloquer quoi que ce soit, quels pods de `campus` violeraient `restricted`.

Une pose de label en `--dry-run=server` évalue les pods existants **sans rien changer** :

```bash
kubectl label --dry-run=server --overwrite ns campus \
  pod-security.kubernetes.io/enforce=restricted pod-security.kubernetes.io/enforce-version=v1.30
```

> Résultat attendu : des avertissements `existing pods in namespace "campus" violate the new PodSecurity enforce level "restricted:v1.30"`, pod par pod : `allowPrivilegeEscalation != false`, `unrestricted capabilities`, `runAsNonRoot != true`, `seccompProfile`. Même le frontend non-root est concerné : `restricted` exige que ce soit **déclaré** dans le manifest.

Active d'abord les modes non bloquants `warn` et `audit` (la version du profil est épinglée, pour qu'une montée de version de Kubernetes ne change pas les règles en silence) :

```bash
kubectl label --overwrite ns campus \
  pod-security.kubernetes.io/warn=restricted   pod-security.kubernetes.io/warn-version=v1.30 \
  pod-security.kubernetes.io/audit=restricted  pod-security.kubernetes.io/audit-version=v1.30
kubectl rollout restart deploy/campus-frontend -n campus
```

> Résultat attendu : `Warning: would violate PodSecurity "restricted:v1.30": …` puis `deployment.apps/campus-frontend restarted`. Le redémarrage **réussit** : `warn` informe sans bloquer. C'est la phase de migration normale en entreprise.

### Étape 3 — Imposer restricted et constater le rejet

**Objectif :** passer en `enforce` et observer que le chart actuel ne peut plus créer de pods.

```bash
kubectl label --overwrite ns campus \
  pod-security.kubernetes.io/enforce=restricted pod-security.kubernetes.io/enforce-version=v1.30
kubectl rollout restart deploy/campus-backend -n campus
sleep 10
kubectl get rs -n campus -l app.kubernetes.io/name=campus-backend
kubectl get events -n campus --field-selector reason=FailedCreate | tail -3
kubectl get pods -n campus -l app.kubernetes.io/name=campus-backend
```

> Résultats attendus : le nouveau ReplicaSet reste à `0` pod prêt, avec des événements `FailedCreate … forbidden: violates PodSecurity "restricted:v1.30"`. Les **anciens pods continuent de tourner** : `enforce` ne tue rien d'existant, il bloque toute **nouvelle** création. Sans correction, le prochain redémarrage de nœud viderait le namespace.

Tente aussi de créer le pod de debug de l'étape 1 dans `campus` :

```bash
kubectl apply -n campus -f - <<'EOF' 2>&1 | tail -2
# VOLONTAIREMENT NON SÉCURISÉ — démonstration
apiVersion: v1
kind: Pod
metadata:
  name: pod-debug
spec:
  hostPID: true
  containers:
    - name: debug
      image: alpine:3.20
      command: ["sleep", "3600"]
      securityContext:
        privileged: true
EOF
```

> Résultat attendu : `Error from server (Forbidden): … violates PodSecurity "restricted:v1.30": host namespaces (hostPID=true), privileged (container "debug" must not set securityContext.privileged=true), …`. Le pod n'est jamais créé.

> **❓ À toi de répondre**
> 1. Après le passage en `enforce`, les anciens pods backend tournent toujours. Pourquoi est-ce à la fois rassurant et dangereux ?
> 2. Quand choisirais-tu de garder un namespace en `warn` plutôt qu'en `enforce`, et quel risque prends-tu pendant cette période ?
> 3. Pourquoi épingler `enforce-version=v1.30` plutôt que laisser `latest` ?

<details>
<summary><strong>💡 Indice : je ne vois aucun événement `FailedCreate`</strong></summary>

Les événements arrivent quelques secondes après le `rollout restart`. Relance `kubectl get events -n campus --field-selector reason=FailedCreate`. Tu peux aussi lire directement le ReplicaSet le plus récent : `kubectl describe rs -n campus -l app.kubernetes.io/name=campus-backend | grep -A3 Events`.

</details>

---

## Exercice 2 — Durcir les securityContext jusqu'à la conformité (≈ 20 min)

> **Ce que tu vas comprendre :** chaque réglage du `securityContext` ferme une porte précise, mais il faut connaître les besoins réels de l'image (UID, dossiers en écriture) pour ne pas casser l'application.

### Étape 1 — Durcir les securityContext des 3 composants

**Objectif :** compléter `values-securise.yaml` pour que chaque composant respecte `restricted`, en tenant compte des besoins réels de chaque image.

Chaque réglage ferme une porte précise :

| Réglage | Porte fermée |
| :--- | :--- |
| `runAsNonRoot: true` + `runAsUser` | Un processus root dans le conteneur est root sur le nœud si l'isolation cède |
| `allowPrivilegeEscalation: false` | Pas de gain de privilèges via un binaire setuid (`no_new_privs`) |
| `capabilities.drop: ["ALL"]` | Aucun fragment des pouvoirs de root (`NET_RAW`, `CHOWN`, `SYS_ADMIN`…) |
| `readOnlyRootFilesystem: true` | Pas de binaire déposé ni de fichier modifié dans l'image : seuls les `emptyDir` sont inscriptibles |
| `seccompProfile: RuntimeDefault` | Filtre des appels système dangereux au niveau du noyau |

Contraintes de chaque image, déjà préparées par les volumes du chart (templates paramétrables de l'atelier 06, exercice 3, étape 3, fournis par le starter) :
- **backend** (`eclipse-temurin`, aucun `USER`) : on impose `runAsUser: 10001` ; le JAR `/app/app.jar` est lisible par tous, donc l'application démarre. Tomcat et la JVM écrivent dans `/tmp` → `emptyDir`.
- **frontend** (`nginx-unprivileged`) : UID 101 de l'image ; NGINX y écrit son PID et ses fichiers temporaires dans `/tmp` → `emptyDir`.
- **PostgreSQL** (`postgres:16-alpine`) : dans l'image **Alpine**, l'utilisateur `postgres` a l'UID **70** (c'est 999 dans l'image Debian `postgres:16`). `fsGroup: 70` rend les volumes inscriptibles ; socket dans `/var/run/postgresql` → `emptyDir` ; données dans un sous-dossier (`PGDATA=/var/lib/postgresql/data/pgdata`), car `initdb` veut un dossier vide qu'il possède.

Vérifie toi-même l'UID PostgreSQL de l'image :

```bash
kubectl exec -n campus deploy/campus-postgres -- id postgres
```

> Résultat attendu : `uid=70(postgres) gid=70(postgres)`.

Remplace la surcouche par sa version complète :

```bash
cat > ~/campus-app/campus-chart/values-securise.yaml <<'EOF'
# Surcouche de durcissement du chart campus (ateliers 06 à 08) — aucun secret dans ce fichier
ingress:
  enabled: true            # Ingress Controller Traefik de l'atelier 00 (classe traefik, hôte campus.local)

backend:
  serviceAccountName: campus-backend
  podSecurityContext:
    runAsNonRoot: true
    runAsUser: 10001
    runAsGroup: 10001
    seccompProfile:
      type: RuntimeDefault
  securityContext:
    allowPrivilegeEscalation: false
    readOnlyRootFilesystem: true
    capabilities:
      drop: ["ALL"]

frontend:
  serviceAccountName: campus-frontend
  podSecurityContext:
    runAsNonRoot: true
    runAsUser: 101
    runAsGroup: 101
    seccompProfile:
      type: RuntimeDefault
  securityContext:
    allowPrivilegeEscalation: false
    readOnlyRootFilesystem: true
    capabilities:
      drop: ["ALL"]

database:
  serviceAccountName: campus-postgres
  podSecurityContext:
    runAsNonRoot: true
    runAsUser: 70
    runAsGroup: 70
    fsGroup: 70
    seccompProfile:
      type: RuntimeDefault
  securityContext:
    allowPrivilegeEscalation: false
    readOnlyRootFilesystem: true
    capabilities:
      drop: ["ALL"]
EOF
```

Valide côté serveur (PSA est évalué pendant le dry-run), puis déploie :

```bash
cd ~/campus-app
helm template campus campus-chart -n campus -f campus-chart/values-securise.yaml \
  --set database.credentials.password="$(cat securite/acces/db-password)" \
  | kubectl apply --dry-run=server -n campus -f - 2>&1 | grep -iE "podsecurity|forbidden|error" || echo "Aucun avertissement PSA"

helm upgrade campus campus-chart -n campus -f campus-chart/values-securise.yaml \
  --set database.credentials.password="$(cat securite/acces/db-password)"
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
# PostgreSQL vient de repartir sur un emptyDir vierge : relance le backend pour qu'il
# se reconnecte à la nouvelle base et y recrée ses tables et ses données de démonstration
kubectl rollout restart deploy/campus-backend -n campus
kubectl rollout status deploy/campus-backend  -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s
cd ~ && campus_pf
```

> Résultat attendu : `Aucun avertissement PSA`, les trois déploiements aboutissent, `frontend: 200  api: 200`.

> **❓ À toi de répondre**
> 1. Dans le tableau des réglages, lequel empêche un attaquant de télécharger un outil dans le conteneur du backend puis de l'exécuter depuis le système de fichiers de l'image ? Lequel l'empêcherait d'utiliser un binaire setuid pour redevenir root ?
> 2. Pourquoi `fsGroup` n'est-il indispensable que pour PostgreSQL, et pas pour le backend ni le frontend ?

> **💡 Piège classique :** `readOnlyRootFilesystem: true` sans `emptyDir` sur `/tmp` fait échouer Spring Boot (`Unable to create tempDir`) et NGINX (`mkdir() "/tmp/client_temp" failed`). En cas de `CrashLoopBackOff`, lis `kubectl logs -n campus deploy/<composant> --previous` : le message désigne presque toujours le chemin qui manque.

### Étape 2 — Vérifier le durcissement

**Objectif :** prouver que chaque réglage est effectif à l'exécution et que le namespace est conforme.

```bash
for d in campus-frontend campus-backend campus-postgres; do
  echo "== $d"
  kubectl exec -n campus deploy/$d -- sh -c 'id; grep CapEff /proc/1/status; touch /intrus 2>&1 | head -1'
done
kubectl label --dry-run=server --overwrite ns campus pod-security.kubernetes.io/enforce=restricted
```

> Résultats attendus : `uid=101`, `uid=10001` et `uid=70` ; `CapEff: 0000000000000000` (aucune capability) ; `touch: /intrus: Read-only file system` ; le `label --dry-run` ne renvoie **plus aucun avertissement**.

> **❓ À toi de répondre**
> 1. Pourquoi `runAsUser: 70` pour PostgreSQL et pas `999` ? Que se passerait-il avec la mauvaise valeur ?
> 2. Le frontend était déjà non-root dans son image. Qu'apporte le fait de le **déclarer** dans le manifest ?
> 3. Un attaquant dans le backend durci veut déposer un script persistant. Où peut-il encore écrire, et pourquoi est-ce moins grave ?

<details>
<summary><strong>💡 Indice : un composant reste en `CrashLoopBackOff` après le `helm upgrade`</strong></summary>

Vérifie d'abord que les templates sont bien les versions paramétrables de l'atelier 06 : `grep -c "name: tmp" ~/campus-app/campus-chart/templates/*.yaml` doit afficher au moins `1` pour chaque fichier (sinon, aucun `emptyDir` n'est monté sur `/tmp` : relance `bash scripts/starter/02-preparer-environnement.sh` depuis le dossier de l'atelier). Puis lis `kubectl logs -n campus deploy/<composant> --previous | tail -20`. Pour PostgreSQL, un `Permission denied` sur `/var/lib/postgresql/data` signale presque toujours un `fsGroup` ou un `runAsUser` incorrect.

</details>

---

## Exercice 3 — Cloisonner le réseau en zero trust (≈ 30 min)

> **Ce que tu vas comprendre :** un namespace n'est pas une frontière réseau ; il faut un refus par défaut en entrée **et** en sortie, puis ouvrir chaque flux légitime des deux côtés.

Par défaut, le réseau d'un cluster Kubernetes est plat : tout pod joint tout pod, dans tous les namespaces, sur tous les ports. Un namespace est une frontière pour RBAC et les quotas, **pas pour le réseau**. Une NetworkPolicy sélectionne des pods par leurs labels et liste ce qu'ils peuvent recevoir (`Ingress`) et émettre (`Egress`) ; dès qu'un pod est sélectionné par une politique d'un type, tout ce qui n'est pas autorisé pour ce type est refusé. Les politiques s'additionnent (OU logique).

### Étape 1 — Constater le réseau plat

**Objectif :** montrer qu'un frontend compromis, ou n'importe quel pod du cluster, joint la base, l'Actuator et Internet.

Depuis le frontend (l'attaquant y est), tente de joindre PostgreSQL. `wget` n'est pas un client PostgreSQL : seul compte le **type d'erreur**.

```bash
kubectl exec -n campus deploy/campus-frontend -- wget -T 3 -qO- http://campus-postgres:5432 2>&1 | head -1
```

> Résultat attendu : une erreur **immédiate** (`error getting response`, `Connection reset by peer`…) : le port a répondu, la base est joignable depuis le frontend. Un blocage réseau donnerait `download timed out`.

Depuis le backend, tente de sortir vers Internet (exfiltration) :

```bash
kubectl exec -n campus deploy/campus-backend -- bash -c 'timeout 3 bash -c "</dev/tcp/1.1.1.1/443" && echo OUVERT || echo BLOQUÉ'
```

> Résultat attendu : `OUVERT`.

Depuis un pod quelconque d'un **autre** namespace :

```bash
kubectl run testeur -n default --image=busybox:1.36.1 --restart=Never --rm -i --command -- \
  wget -T 3 -qO- http://campus-backend.campus:8080/actuator/health 2>&1 | head -c 300 ; echo
```

> Résultat attendu : le JSON de santé détaillé du backend (état de la base, disque…) : n'importe quel pod du cluster interroge l'API interne.

Enfin, le trafic légitime, celui des utilisateurs, entre par l'**Ingress Controller** Traefik (namespace `traefik`, NodePort 30080) :

```bash
campus_ingress
```

> Résultat attendu : `ingress /: 200  ingress /api: 200`. Note bien ces deux codes : ils doivent rester à `200` à la fin de l'exercice… ou tu devras expliquer pourquoi.

### Étape 2 — Poser le refus par défaut et le DNS

**Objectif :** refuser tout trafic entrant et sortant dans `campus`, sauf la résolution DNS.

Les deux politiques sont dans le même fichier, appliquées ensemble : sans DNS, NGINX ne résout plus `campus-backend` au redémarrage et le pod échoue.

```bash
cat > ~/campus-app/securite/netpol-campus.yaml <<'EOF'
# 1. Refus par défaut : tous les pods de campus, dans les deux sens
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: default-deny-all
  namespace: campus
spec:
  podSelector: {}
  policyTypes: ["Ingress", "Egress"]
---
# 2. DNS : uniquement vers CoreDNS de kube-system
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-dns-egress
  namespace: campus
spec:
  podSelector: {}
  policyTypes: ["Egress"]
  egress:
    - to:
        - namespaceSelector:
            matchLabels:
              kubernetes.io/metadata.name: kube-system
          podSelector:
            matchLabels:
              k8s-app: kube-dns
      ports:
        - protocol: UDP
          port: 53
        - protocol: TCP
          port: 53
EOF
kubectl apply --dry-run=server -f ~/campus-app/securite/netpol-campus.yaml
kubectl apply -f ~/campus-app/securite/netpol-campus.yaml
curl -s -o /dev/null -w "api via le frontend : %{http_code}\n" -m 5 http://localhost:8080/api/departments
```

> Résultat attendu : `000` (délai de 5 s dépassé), ou `502`/`504` : le frontend répond encore au `port-forward`, mais il ne joint plus le backend. Tout est fermé, y compris l'application : c'est voulu.

Vérifie aussi l'accès des utilisateurs par l'Ingress :

```bash
campus_ingress
```

> Résultat attendu : `504` ou `000` pour les deux chemins : Traefik ne joint plus aucun pod de `campus`.

> **❓ À toi de répondre**
> 1. Dans la politique DNS, `namespaceSelector` et `podSelector` sont dans le **même** élément de `to`. Qu'est-ce que cela signifie ? A) OU : tout pod de `kube-system`, ou tout pod `k8s-app=kube-dns` de n'importe quel namespace ; B) ET : uniquement les pods `k8s-app=kube-dns` situés dans `kube-system` ; C) Le `namespaceSelector` l'emporte et le `podSelector` est ignoré. Que changerait un tiret de plus devant `podSelector` ?
> 2. Le `port-forward` atteint encore le frontend, alors que l'Ingress Controller ne l'atteint plus. Qu'est-ce que cela t'apprend sur le chemin emprunté par un `port-forward` ?

### Étape 3 — Ouvrir uniquement les flux légitimes

**Objectif :** autoriser frontend → backend:8080 et backend → postgres:5432, chaque flux déclaré des deux côtés (sortie de la source, entrée de la destination).

Les flux réels de campus-app : le navigateur (via l'Ingress Controller Traefik (namespace `traefik`), ou `port-forward`) → frontend:8080 ; frontend → backend:8080 (`/api`, `/actuator`, cf. `nginx.conf`) ; backend → postgres:5432 (`SPRING_DATASOURCE_URL`). Rien d'autre.

> **💡 Le namespace `traefik`** porte, comme tout namespace, le label `kubernetes.io/metadata.name: traefik`, posé par l'API server : c'est lui que sélectionne la politique du frontend ci-dessous.

Ajoute les politiques du frontend et de l'entrée du backend :

```bash
cat >> ~/campus-app/securite/netpol-campus.yaml <<'EOF'
---
# 3. Frontend : reçoit sur 8080 depuis l'Ingress Controller, n'émet que vers le backend
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: frontend
  namespace: campus
spec:
  podSelector:
    matchLabels:
      app.kubernetes.io/name: campus-frontend
  policyTypes: ["Ingress", "Egress"]
  ingress:
    - from:
        - namespaceSelector:
            matchLabels:
              kubernetes.io/metadata.name: traefik
      ports:
        - protocol: TCP
          port: 8080
  egress:
    - to:
        - podSelector:
            matchLabels:
              app.kubernetes.io/name: campus-backend
      ports:
        - protocol: TCP
          port: 8080
---
# 4. Backend, entrée : uniquement depuis le frontend, sur 8080
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: backend-ingress
  namespace: campus
spec:
  podSelector:
    matchLabels:
      app.kubernetes.io/name: campus-backend
  policyTypes: ["Ingress"]
  ingress:
    - from:
        - podSelector:
            matchLabels:
              app.kubernetes.io/name: campus-frontend
      ports:
        - protocol: TCP
          port: 8080
EOF
```

À toi : complète les deux politiques du flux backend → PostgreSQL, puis applique le tout.

```bash
cat >> ~/campus-app/securite/netpol-campus.yaml <<'EOF'
---
# 5. Backend, sortie : uniquement vers PostgreSQL
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: backend-egress
  namespace: campus
spec:
  podSelector:
    matchLabels:
      app.kubernetes.io/name: ________
  policyTypes: ["________"]
  egress:
    - to:
        - podSelector:
            matchLabels:
              app.kubernetes.io/name: ________
      ports:
        - protocol: TCP
          port: ____
---
# 6. PostgreSQL, entrée : uniquement depuis le backend
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: postgres-ingress
  namespace: campus
spec:
  podSelector:
    matchLabels:
      app.kubernetes.io/name: ________
  policyTypes: ["________"]
  ingress:
    - from:
        - podSelector:
            matchLabels:
              app.kubernetes.io/name: ________
      ports:
        - protocol: TCP
          port: ____
EOF
nano ~/campus-app/securite/netpol-campus.yaml   # remplace les ____ puis enregistre
kubectl apply --dry-run=server -f ~/campus-app/securite/netpol-campus.yaml && \
kubectl apply -f ~/campus-app/securite/netpol-campus.yaml
kubectl get networkpolicy -n campus
```

<details>
<summary><strong>💡 Indice : le dry-run échoue ou l'application ne répond pas</strong></summary>

Politique 5 : sélectionne `campus-backend`, type `Egress`, destination `campus-postgres`, port `5432`. Politique 6 : sélectionne `campus-postgres`, type `Ingress`, source `campus-backend`, port `5432`. Un flux autorisé d'un seul côté reste bloqué : la sortie de la source **et** l'entrée de la destination doivent l'accepter.

</details>

> **💡 Et les sondes `readinessProbe` / `livenessProbe` ?** Avec Calico, le trafic du kubelet de son propre nœud vers ses pods reste autorisé : les sondes HTTP du backend continuent de fonctionner sous `default-deny`.

### Étape 4 — Vérifier la matrice des flux

**Objectif :** prouver que chaque flux légitime passe et que chaque flux illégitime est refusé.

```bash
campus_pf
echo "1. frontend -> backend:8080 (attendu : JSON)"
kubectl exec -n campus deploy/campus-frontend -- wget -T 3 -qO- http://campus-backend:8080/api/departments 2>&1 | head -c 120 ; echo
echo "2. frontend -> postgres:5432 (attendu : download timed out)"
kubectl exec -n campus deploy/campus-frontend -- wget -T 3 -qO- http://campus-postgres:5432 2>&1 | head -1
echo "3. backend -> postgres:5432 (attendu : OUVERT)"
kubectl exec -n campus deploy/campus-backend -- bash -c 'timeout 3 bash -c "</dev/tcp/campus-postgres/5432" && echo OUVERT || echo BLOQUÉ'
echo "4. backend -> Internet (attendu : BLOQUÉ)"
kubectl exec -n campus deploy/campus-backend -- bash -c 'timeout 3 bash -c "</dev/tcp/1.1.1.1/443" && echo OUVERT || echo BLOQUÉ'
echo "5. frontend -> API Kubernetes (attendu : download timed out)"
kubectl exec -n campus deploy/campus-frontend -- wget -T 3 -qO- http://kubernetes.default.svc:443 2>&1 | head -1
echo "6. autre namespace -> backend (attendu : download timed out)"
kubectl run testeur -n default --image=busybox:1.36.1 --restart=Never --rm -i --command -- \
  wget -T 3 -qO- http://campus-backend.campus:8080/actuator/health 2>&1 | head -1
```

Puis le point de vue des utilisateurs, qui passent par l'Ingress Controller, et celui d'un pod quelconque qui viserait directement le frontend :

```bash
echo "7. Ingress Controller -> frontend:8080, page d'accueil (attendu : 200)"
curl -s -o /dev/null -m 10 -w "%{http_code}\n" -H "Host: campus.local" "http://$NODE_IP:30080/"
echo "8. Ingress Controller -> backend:8080 en direct, chemin /api (attendu : 504 ou 000)"
curl -s -o /dev/null -m 10 -w "%{http_code}\n" -H "Host: campus.local" "http://$NODE_IP:30080/api/departments"
echo "9. autre namespace -> frontend:8080 (attendu : download timed out)"
kubectl run testeur -n default --image=busybox:1.36.1 --restart=Never --rm -i --command -- \
  wget -T 3 -qO- http://campus-frontend.campus:8080/ 2>&1 | head -1
```

> Résultats attendus : 1, 3 et 7 passent ; 2, 4, 5, 6, 8 et 9 sont refusés ; `campus_pf` affiche `frontend: 200  api: 200`. Si le 1 échoue, relis l'indice de l'étape 3.
>
> Le test 8 mérite une explication : le chart publie `/api` et `/actuator` **directement** vers le Service `campus-backend` (lis `~/campus-app/campus-chart/templates/ingress.yaml`). Traefik vise alors les pods du backend, que `backend-ingress` réserve au frontend : cette route est fermée. Le site reste utilisable par le frontend, qui relaie lui-même `/api` vers le backend (`nginx.conf`).

> **❓ À toi de répondre**
> 1. Avant de corriger (étape 5) : le test 8 échoue alors que l'Ingress publie `/api`. Faut-il ouvrir `traefik` → backend:8080, ou retirer `/api` et `/actuator` de l'Ingress pour tout faire passer par le frontend ? Pense à ce que `/actuator` (santé détaillée, métriques) révélerait sur Internet.
> 2. Tes NetworkPolicies filtrent par labels de pods. Qui, dans le RBAC de l'atelier 06, peut modifier ces labels, et que pourrait-il en faire ?
> 3. L'atelier 10 installera Prometheus dans `monitoring` pour collecter `/actuator/prometheus` sur le backend. Quelle politique faudra-t-il ajouter, et de quel côté ?

### Étape 5 — Fermer la route directe de l'Ingress vers le backend

**Objectif :** faire du frontend le seul point d'entrée exposé, sans rouvrir le backend à Traefik.

Le chart propose l'option `ingress.backendDirect` (lis le bloc `{{- if .Values.ingress.backendDirect }}` de `~/campus-app/campus-chart/templates/ingress.yaml`) : `true` par défaut (comportement d'origine, `/api` et `/actuator` routés directement vers le backend), `false` pour tout envoyer au frontend. Ajoute-la à ta surcouche, puis redéploie (seul l'objet Ingress change : aucun pod ne redémarre) :

```bash
grep -q backendDirect ~/campus-app/campus-chart/values-securise.yaml || \
  sed -i 's|^ingress:$|ingress:\n  backendDirect: false     # tout passe par le frontend, qui relaie /api|' ~/campus-app/campus-chart/values-securise.yaml
grep -A3 '^ingress:' ~/campus-app/campus-chart/values-securise.yaml
cd ~/campus-app
helm upgrade campus campus-chart -n campus -f campus-chart/values-securise.yaml \
  --set database.credentials.password="$(cat securite/acces/db-password)"
cd ~
kubectl get ingress campus-ingress -n campus \
  -o jsonpath='{range .spec.rules[*].http.paths[*]}{.path}{" -> "}{.backend.service.name}{"\n"}{end}'
campus_ingress
curl -s -o /dev/null -m 10 -w "ingress /actuator/health: %{http_code}\n" -H "Host: campus.local" "http://$NODE_IP:30080/actuator/health"
```

> Résultats attendus : la ligne `backendDirect: false` sous `ingress:` ; l'Ingress ne contient plus que des chemins `/ -> campus-frontend` ; `ingress /: 200  ingress /api: 200` : le site complet repasse par l'Ingress **sans** aucune nouvelle ouverture vers le backend. Traefik n'a plus de route vers `/actuator`… mais `ingress /actuator/health` répond encore `200` : le frontend relaie lui-même `/actuator/` vers le backend (`location /actuator/` de `campus-app/frontend/nginx.conf`).

> **❓ À toi de répondre**
> 1. `/actuator` reste joignable de l'extérieur à travers le frontend. Que faudrait-il modifier, et dans quel composant, pour le fermer, tout en laissant Prometheus collecter `/actuator/prometheus` à l'atelier 10 ?
> 2. Pourquoi cette correction (une option du chart) vaut-elle mieux qu'une NetworkPolicy qui ouvrirait `traefik` → backend:8080 ?

---

## Et pour l'atelier suivant ?

L'atelier 08 ajoute le contrôle d'admission (Gatekeeper) et te fait rédiger le modèle d'entreprise. Il repart de **son propre starter** (`scripts/starter/` de l'atelier 08), qui recrée l'état de fin de cet atelier : namespace `campus` en `restricted` (`enforce`, `warn`, `audit`, version `v1.30`), release `campus` avec la surcouche **complète** `values-securise.yaml` (dont `ingress.backendDirect: false`), les 6 NetworkPolicies. Tu peux garder ton travail en place : le script de l'atelier 08 le sauvegarde dans `~/campus-app.sauvegarde-<date>` avant de recréer son point de départ.

## Nettoyage

Vérifie au moins que le namespace de démonstration a bien disparu :

```bash
kubectl delete namespace demo-evasion --ignore-not-found
```

<details>
<summary><strong>Nettoyage complet (si tu t'arrêtes ici)</strong></summary>

```bash
pkill -f "port-forward svc/campus-frontend" 2>/dev/null || true
helm uninstall campus -n campus 2>/dev/null || true
kubectl delete namespace campus demo-evasion --ignore-not-found
```

Garde `~/campus-app/securite/` et `~/campus-app/campus-chart/values-securise.yaml` : ce sont tes livrables.

</details>

## Points clés

- Un conteneur n'est qu'un processus du nœud : `privileged`, `hostPID` et `hostPath` suffisent à lui donner le nœud entier.
- Pod Security Admission s'introduit en douceur (`label --dry-run=server`, puis `warn`/`audit`, puis `enforce`) ; `restricted` exige que les protections soient **déclarées** dans le manifest.
- `enforce` ne tue rien d'existant : il bloque les nouvelles créations, d'où l'importance de corriger les manifests avant le prochain redémarrage.
- Durcir un `securityContext` impose de connaître l'image : UID réel, dossiers en écriture à fournir en `emptyDir`.
- Un namespace n'est pas une frontière réseau : default-deny en entrée **et** en sortie, DNS, puis chaque flux ouvert des deux côtés, prouvé par une matrice de tests.

## Critères de validation

- [ ] `kubectl get ns campus --show-labels` → `pod-security.kubernetes.io/enforce=restricted`, et `kubectl label --dry-run=server --overwrite ns campus pod-security.kubernetes.io/enforce=restricted` ne renvoie aucun avertissement.
- [ ] La création du pod `hostPID` + `privileged` dans `campus` est rejetée par `violates PodSecurity "restricted:v1.30"`.
- [ ] `kubectl exec -n campus deploy/campus-backend -- id` → `uid=10001` ; `CapEff: 0000000000000000` et `touch /intrus` → `Read-only file system` dans les 3 composants.
- [ ] `kubectl get networkpolicy -n campus` liste les 6 politiques (`default-deny-all`, `allow-dns-egress`, `frontend`, `backend-ingress`, `backend-egress`, `postgres-ingress`).
- [ ] La matrice de l'exercice 3 (étape 4) donne 1, 3 et 7 autorisés (dont `200` par l'Ingress Controller), 2, 4, 5, 6, 8 et 9 refusés, et `campus_pf` → `frontend: 200  api: 200`.
- [ ] Après l'étape 5 (`ingress.backendDirect: false`), l'Ingress ne route plus que vers `campus-frontend`, et `campus_ingress` → `ingress /: 200  ingress /api: 200`, sans politique ouvrant le backend à Traefik.
