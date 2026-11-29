# Atelier 08 — Atelier fil rouge : proposer un modèle de RBAC et de Network Policies pour un cluster Kubernetes d'entreprise

> **Module Dawan : 3 — Renforcer la sécurité d'un cluster Kubernetes** · **Objectifs visés : 1 et 2** · **Jour 2** · **Durée : ≈ 80 min** · 🎯 **Atelier fil rouge du Module 3**

## Objectifs pédagogiques

- Tu sauras **installer** un contrôleur d'admission (OPA Gatekeeper, version épinglée) et **expliquer** sa place dans la chaîne authentification → autorisation → admission.
- Tu sauras **écrire et activer** des règles d'admission maison (pas de `latest`, `requests`/`limits` obligatoires) et constater les rejets.
- Tu sauras **inventorier** les violations existantes en mode audit (`dryrun`) avant de bloquer, et documenter les exceptions.
- Tu sauras **vérifier** la défense en profondeur de campus-app en rejouant la compromission du frontend.
- Tu sauras **proposer en autonomie** un modèle de RBAC et de Network Policies pour un cluster d'entreprise à partir d'un cahier des charges, le justifier (`MODELE-RBAC-NETPOL.md`), le traduire seul en manifests et **prouver** chaque droit et chaque flux, accordés comme refusés, par une auto-évaluation.

**La règle : aucune identité, aucun flux et aucun pod n'existe dans le cluster sans avoir été explicitement autorisé ; tout le reste est refusé par défaut.**

## Contexte métier

À l'atelier 07, tu as imposé le profil Pod Security `restricted` au namespace `campus`, durci les `securityContext` des trois composants et cloisonné le réseau avec six NetworkPolicies. Il reste un angle mort : PSA applique des profils **normalisés**, mais rien n'empêche un développeur pressé de déployer une image `latest` jamais analysée, ou un pod sans `limits` capable d'affamer un nœud. Tu ajoutes ici **tes** règles d'admission avec Gatekeeper.

Puis tu changes d'échelle : l'Université Horizon veut héberger sur **un seul cluster** le développement, la production, la supervision et l'Ingress Controller, pour plusieurs équipes. Ton livrable, attendu par le programme, est le **modèle d'accès et de flux** de ce cluster d'entreprise.

---

### Le fil rouge — Campus Summer Portal

Le navigateur appelle le **frontend NGINX** (directement, ou par l'Ingress Controller **Traefik** sur le port 30080), qui sert le site statique et relaie `/api/*` et `/actuator/*` vers le **backend Spring Boot** ; le backend lit et écrit dans **PostgreSQL**. Le chart `campus-chart/` déploie les trois dans le namespace `campus`, avec un Secret `campus-postgres-secret`.

| Composant | Image utilisée par le chart | Port | Points d'attention |
| :--- | :--- | :--- | :--- |
| `campus-frontend` (2 réplicas) | `regaieg/campus:frontend-1.0.0` (base `nginxinc/nginx-unprivileged:1.27-alpine`, UID 101) | 8080 | Bon exemple : déjà non-root |
| `campus-backend` (2 réplicas) | `regaieg/campus:backend-1.0.0` (base `eclipse-temurin:21-jre`, **sans `USER` : root**) | 8080 | `/api/*` ; `/actuator/health` (`show-details: always`), `/actuator/prometheus` |
| `campus-postgres` (1 réplica) | `postgres:16-alpine` | 5432 | Mot de passe `campus_secure_password` dans `values.yaml`, données sur `emptyDir` |

**Au départ de cet atelier** (état préparé par `scripts/starter/`) : campus est conforme au profil `restricted` et cloisonné par des NetworkPolicies zero trust (atelier 07). Mais rien n'empêche un **futur** déploiement non conforme (image `latest`, pod sans ressources). Tu poses ici des **contrôles d'admission** Gatekeeper, puis tu formalises le **modèle RBAC et Network Policies** de l'entreprise.

---

> **Mode d'emploi**
> - **Exercices 1 à 3 (guidés)** : toutes les commandes sont données ; copie-les telles quelles, dans l'ordre. Les fichiers longs sont **fournis** (`manifests/` ou `scripts/starter/fichiers/`) : lis-les avant de les appliquer.
> - **Exercice 4 (autonomie)** : le cœur fil rouge de l'atelier est un **cahier des charges**, pas une suite de commandes. Les indices renvoient vers l'atelier où la notion a été pratiquée ; ils ne donnent pas la solution. Le script `scripts/verifier-modele.sh` te dit, exigence par exigence, où tu en es.
> - Les blocs **« ❓ À toi de répondre »** contiennent les questions : réponds **pendant les attentes** (démarrage du backend, rollouts, installation d'un chart), sur papier ou dans `~/campus-app/securite/notes-atelier.md`. Le formateur les reprend au débriefing.
> - Les **indices** sont repliés : ouvre-les seulement si tu bloques plus de 3 minutes.
> - Chaque exercice suit la même démarche : **constater la faille → la mesurer → la corriger → prouver la correction**.

## Étape 0 — Préparer l'environnement (≈ 5 min)

Cet atelier est **indépendant** : son dossier `scripts/starter/` recrée exactement son point de départ (l'état de fin de l'atelier 07), que tu aies fait les ateliers 06 et 07 ou non. Il se pilote depuis ta **machine de lab** (`bootstrap`).

| Fichier | Contenu |
| :--- | :--- |
| `scripts/starter/01-installer-prerequis.sh` | Vérifie `kubectl`, `helm` (Gatekeeper s'installe par son chart), `curl`, l'accès au cluster et Traefik ; installe `jq` et `openssl` s'ils manquent. |
| `scripts/starter/02-preparer-environnement.sh` | Vérifie Calico ; supprime les restes d'un passage précédent (contraintes Gatekeeper, namespaces et rôles du modèle avec les doublures, pods de test de l'auto-évaluation, `/tmp/pod-presse.yaml`) ; repart d'un namespace `campus` **vierge** ; installe dans `~/campus-app` le chart d'origine complété des fichiers ci-dessous (en **sauvegardant** ton travail existant dans `~/campus-app.sauvegarde-<date>`) ; génère le mot de passe de la base hors Git ; crée `campus` en Pod Security `restricted`, les identités et les rôles, déploie la release `campus`, applique les NetworkPolicies et vérifie le tout. Gatekeeper n'est **pas** installé : c'est l'objet de l'exercice 1. |
| `scripts/starter/env.sh` | À **sourcer** : définit `NODE_IP` et les fonctions `campus_pf` (accès par `port-forward`, accès de secours) et `campus_ingress` (accès par l'Ingress Controller, NodePort 30080, hôte `campus.local`). |
| `scripts/starter/fichiers/campus-chart/templates/backend.yaml`, `frontend.yaml`, `postgres.yaml` | Les templates **paramétrables** du chart (ServiceAccount, `securityContext`, volumes `emptyDir` en écriture, `PGDATA` en sous-dossier). |
| `scripts/starter/fichiers/campus-chart/values-securise.yaml` | La surcouche de valeurs **complète** : Ingress activé sans route directe vers le backend (`backendDirect: false`), ServiceAccounts dédiés et `securityContext` conformes à `restricted` pour les 3 composants, aucun secret. |
| `scripts/starter/fichiers/securite/serviceaccounts.yaml` | Les 3 ServiceAccounts dédiés, `automountServiceAccountToken: false`. |
| `scripts/starter/fichiers/securite/rbac-equipes.yaml` | Les rôles `campus-dev-lecture` et `campus-ops` et leurs `RoleBinding`. |
| `scripts/starter/fichiers/securite/netpol-campus.yaml` | Les 6 NetworkPolicies de `campus` (refus par défaut, DNS, 3 flux déclarés des deux côtés). |
| `manifests/doublures-campus-prod.yaml` | Exercice 4 : trois **doublures** BusyBox (`busybox:1.36.1`) de campus-app pour `campus-prod`, avec les labels et ports du chart (frontend 8080, backend 8080, PostgreSQL 5432), conformes à `restricted` et à Gatekeeper : les cibles des tests de flux. |
| `scripts/verifier-modele.sh` | **Auto-évaluation** de l'exercice 4 : 14 exigences, chacune `OK` ou `KO` (matrice `kubectl auth can-i` accordés **et** refusés, forme des NetworkPolicies, flux réels par pods de test éphémères, rejets d'admission, livrable). |

Le mot de passe de la base n'est **pas** dans le starter : le script le génère dans `~/campus-app/securite/acces/db-password`, hors Git (il garde celui qui existe déjà). Le chiffrement etcd de l'atelier 06 n'est pas nécessaire ici.

Place-toi dans le dossier de l'atelier (dans le clone du dépôt de formation, `~/formation`), lance les deux scripts, puis charge les fonctions :

```bash
cd ~/formation/"labs/02-Sécurité Kubernetes/Atelier-08-Admission-Modele-Entreprise"
bash scripts/starter/01-installer-prerequis.sh
bash scripts/starter/02-preparer-environnement.sh
source scripts/starter/env.sh
campus_pf
campus_ingress
```

> Résultat attendu : le second script affiche les six labels `pod-security.kubernetes.io/…` (`enforce`, `warn`, `audit` à `restricted`, versions `v1.30`), 6 NetworkPolicies (`default-deny-all`, `allow-dns-egress`, `frontend`, `backend-ingress`, `backend-egress`, `postgres-ingress`), les UID `101`, `10001` et `70`, puis `==> Environnement prêt pour l'atelier 08`. Ensuite : `frontend: 200  api: 200` et `ingress /: 200  ingress /api: 200` : depuis l'atelier 07 (`ingress.backendDirect: false`), tout le trafic de l'Ingress passe par le frontend, seul composant ouvert à Traefik.

> **⚠️ Dans chaque nouveau terminal**, recharge les fonctions : `source ~/formation/"labs/02-Sécurité Kubernetes/Atelier-08-Admission-Modele-Entreprise/scripts/starter/env.sh"`.

<details>
<summary><strong>💡 Indice : <code>cd</code> échoue (dossier introuvable)</strong></summary>

Le dépôt de formation a été cloné ailleurs que dans `~/formation`. Retrouve-le : `find ~ -maxdepth 3 -type d -name campus-app -not -path "*/campus-app/*"` affiche `<racine du clone>/campus-app` (ignore ta copie `~/campus-app`). Remplace `~/formation` par cette racine dans la commande `cd`. Les scripts, eux, se localisent tout seuls.

</details>

**Pendant le déploiement** (2 à 5 min), relis `~/campus-app/campus-chart/values.yaml` : repère les tags d'images utilisés et les `resources` de chaque composant. Ce sont précisément les deux points que tes règles Gatekeeper vont contrôler.

<details>
<summary><strong>Repartir de zéro</strong></summary>

Pour recommencer cet atelier depuis le début, désinstalle Gatekeeper si tu veux aussi refaire l'exercice 1 étape 1, puis relance le script de préparation (il supprime les contraintes, les namespaces `campus-dev` et `campus-prod` avec leurs rôles, identités CI et doublures, les pods de test de l'auto-évaluation, et recrée `campus`) :

```bash
helm uninstall gatekeeper -n gatekeeper-system 2>/dev/null || true
kubectl get crd -o name | grep -E 'gatekeeper\.sh' | xargs -r kubectl delete
kubectl delete namespace gatekeeper-system --ignore-not-found
bash scripts/starter/02-preparer-environnement.sh
```

Ton dossier `~/campus-app/securite/modele/` et `MODELE-RBAC-NETPOL.md` ne sont pas supprimés : ce sont tes livrables (réapplique-les avec `kubectl apply -f ~/campus-app/securite/modele/00-namespaces.yaml && kubectl apply -f ~/campus-app/securite/modele/`, puis les doublures) (ils sont de toute façon copiés dans la sauvegarde si le script remplace des fichiers).

</details>

---

## Exercice 1 — Installer Gatekeeper et interdire latest (≈ 12 min)

> **Ce que tu vas comprendre :** chaque requête traverse authentification → autorisation → admission ; Gatekeeper est un webhook de validation qui applique **tes** règles, là où PSA applique des profils figés.

Chaque requête vers l'API server traverse une chaîne : **authentification** (qui es-tu ?) → **autorisation** RBAC (as-tu le droit ?) → **admission** (ce que tu envoies est-il acceptable ?), d'abord les contrôleurs *mutating* (qui modifient l'objet), puis les *validating* (qui l'acceptent ou le rejettent), puis l'écriture dans etcd. PSA est un contrôleur intégré aux règles figées. **OPA Gatekeeper** est un webhook de validation qui applique **tes** règles, écrites en Rego : une `ConstraintTemplate` décrit la logique, une `Constraint` l'active sur un périmètre.

### Étape 1 — Installer Gatekeeper

**Objectif :** déployer Gatekeeper, version épinglée, dans `gatekeeper-system`.

```bash
kubectl -n kube-system get pod kube-apiserver-k8s-control \
  -o jsonpath='{range .spec.containers[0].command[*]}{@}{"\n"}{end}' | grep admission
helm repo add gatekeeper https://open-policy-agent.github.io/gatekeeper/charts
helm repo update gatekeeper
helm upgrade --install gatekeeper gatekeeper/gatekeeper --version 3.17.1 \
  -n gatekeeper-system --create-namespace --set replicas=1
kubectl -n gatekeeper-system rollout status deploy/gatekeeper-controller-manager --timeout=180s
kubectl get validatingwebhookconfigurations | grep gatekeeper
```

> Résultat attendu : seul `NodeRestriction` est ajouté explicitement ; `PodSecurity`, `MutatingAdmissionWebhook` et `ValidatingAdmissionWebhook` sont actifs par défaut. Gatekeeper s'enregistre comme `ValidatingWebhookConfiguration` : l'API server l'appellera pour chaque objet concerné.

> **❓ À toi de répondre**
> 1. PSA est intégré à l'API server, Gatekeeper est un webhook externe. Quel avantage et quel inconvénient cette différence apporte-t-elle ?
> 2. Que deviennent les créations de pods si le pod `gatekeeper-controller-manager` tombe en panne ? Le cluster bloque-t-il tout, ou laisse-t-il tout passer ?

<details>
<summary><strong>💡 Indice : comment savoir ce que fait l'API server quand le webhook ne répond pas ?</strong></summary>

Lis le champ `failurePolicy` du webhook : `kubectl get validatingwebhookconfigurations -o jsonpath='{range .items[*].webhooks[*]}{.name}{" : "}{.failurePolicy}{"\n"}{end}' | grep gatekeeper`. `Ignore` laisse passer la requête, `Fail` la rejette.

</details>

### Étape 2 — Interdire latest et les images sans tag

**Objectif :** rejeter dans `campus` tout Pod ou workload dont une image n'a pas de tag explicite ou utilise `latest`.

Un tag `latest` (ou absent, ce qui revient au même) est mobile : la même ligne de manifest peut déployer demain une autre image, non analysée, et rend tout retour arrière incertain.

```bash
cat > ~/campus-app/securite/gatekeeper-image-tag.yaml <<'EOF'
apiVersion: templates.gatekeeper.sh/v1
kind: ConstraintTemplate
metadata:
  name: k8scampusimagetag
spec:
  crd:
    spec:
      names:
        kind: K8sCampusImageTag
  targets:
    - target: admission.k8s.gatekeeper.sh
      rego: |
        package k8scampusimagetag

        # Conteneurs d'un Pod ou du modèle de pod d'un workload
        conteneurs[c] { c := input.review.object.spec.containers[_] }
        conteneurs[c] { c := input.review.object.spec.initContainers[_] }
        conteneurs[c] { c := input.review.object.spec.template.spec.containers[_] }
        conteneurs[c] { c := input.review.object.spec.template.spec.initContainers[_] }

        violation[{"msg": msg}] {
          c := conteneurs[_]
          endswith(c.image, ":latest")
          msg := sprintf("conteneur '%v' : tag 'latest' interdit (%v)", [c.name, c.image])
        }

        violation[{"msg": msg}] {
          c := conteneurs[_]
          morceaux := split(c.image, "/")
          nom := morceaux[count(morceaux) - 1]
          not contains(nom, ":")
          not contains(nom, "@")
          msg := sprintf("conteneur '%v' : image sans tag explicite (%v)", [c.name, c.image])
        }
EOF
kubectl apply -f ~/campus-app/securite/gatekeeper-image-tag.yaml
until kubectl get crd k8scampusimagetag.constraints.gatekeeper.sh >/dev/null 2>&1; do sleep 2; done

cat > ~/campus-app/securite/gatekeeper-constraints.yaml <<'EOF'
apiVersion: constraints.gatekeeper.sh/v1beta1
kind: K8sCampusImageTag
metadata:
  name: campus-image-tag
spec:
  enforcementAction: deny
  match:
    namespaces: ["campus"]
    kinds:
      - apiGroups: [""]
        kinds: ["Pod"]
      - apiGroups: ["apps"]
        kinds: ["Deployment", "StatefulSet", "DaemonSet"]
EOF
kubectl apply --dry-run=server -f ~/campus-app/securite/gatekeeper-constraints.yaml
kubectl apply -f ~/campus-app/securite/gatekeeper-constraints.yaml
sleep 10
```

> **💡 Pourquoi viser aussi les Deployments ?** Si seule la ressource `Pod` est contrôlée, `kubectl apply` d'un Deployment non conforme **réussit**, puis c'est le ReplicaSet qui échoue en silence (comme lors du passage en `enforce` à l'atelier 07, exercice 1, étape 3). Contrôler le Deployment renvoie l'erreur directement à l'auteur.

Teste avec un déploiement « pressé » qui utilise `latest` (c'est l'objet de la démonstration) :

```bash
kubectl create deployment demo-latest -n campus --image=nginxinc/nginx-unprivileged:latest 2>&1 | tail -3
```

> Résultat attendu : des avertissements PSA `would violate PodSecurity "restricted:v1.30"` (le modèle de pod n'a pas de `securityContext`), puis le **rejet** : `admission webhook "validation.gatekeeper.sh" denied the request: [campus-image-tag] conteneur 'nginx-unprivileged' : tag 'latest' interdit`. Deux contrôleurs, deux couches.

> **❓ À toi de répondre**
> 1. Dans quel ordre l'API server a-t-il appliqué RBAC, PSA et Gatekeeper à ta commande `kubectl create deployment` ? Pourquoi PSA a-t-il seulement averti, alors que Gatekeeper a rejeté ?
> 2. La règle accepte `postgres:16-alpine`. Est-ce suffisant pour garantir que l'image déployée demain sera la même ? Que faudrait-il exiger de plus ?

<details>
<summary><strong>💡 Indice : `no matches for kind "K8sCampusImageTag"` à l'application de la contrainte</strong></summary>

Gatekeeper crée le CRD de la contrainte **après** avoir lu la `ConstraintTemplate` : la boucle `until kubectl get crd …` attend justement ce moment. Si tu as lancé les commandes une par une, attends quelques secondes et réapplique `gatekeeper-constraints.yaml`. Vérifie aussi l'état de la template : `kubectl get constrainttemplate k8scampusimagetag -o jsonpath='{.status.created}'` doit afficher `true`.

</details>

---

## Exercice 2 — Exiger des ressources et inventorier les pods privilégiés (≈ 13 min)

> **Ce que tu vas comprendre :** PSA et Gatekeeper sont complémentaires, et une règle cluster-wide se pose d'abord en mode audit pour décider des exceptions avant de bloquer.

### Étape 1 — Exiger requests et limits

**Objectif :** rejeter tout conteneur sans `requests` ni `limits` CPU et mémoire.

Sans `limits`, un seul pod emballé (fuite mémoire, minage de cryptomonnaie après compromission) peut affamer tout le nœud ; sans `requests`, l'ordonnanceur place les pods à l'aveugle.

```bash
cat > ~/campus-app/securite/gatekeeper-resources.yaml <<'EOF'
apiVersion: templates.gatekeeper.sh/v1
kind: ConstraintTemplate
metadata:
  name: k8scampusresources
spec:
  crd:
    spec:
      names:
        kind: K8sCampusResources
  targets:
    - target: admission.k8s.gatekeeper.sh
      rego: |
        package k8scampusresources

        conteneurs[c] { c := input.review.object.spec.containers[_] }
        conteneurs[c] { c := input.review.object.spec.template.spec.containers[_] }

        violation[{"msg": msg}] {
          c := conteneurs[_]
          r := ["cpu", "memory"][_]
          not c.resources.requests[r]
          msg := sprintf("conteneur '%v' : resources.requests.%v manquant", [c.name, r])
        }

        violation[{"msg": msg}] {
          c := conteneurs[_]
          r := ["cpu", "memory"][_]
          not c.resources.limits[r]
          msg := sprintf("conteneur '%v' : resources.limits.%v manquant", [c.name, r])
        }
EOF
kubectl apply -f ~/campus-app/securite/gatekeeper-resources.yaml
until kubectl get crd k8scampusresources.constraints.gatekeeper.sh >/dev/null 2>&1; do sleep 2; done

cat >> ~/campus-app/securite/gatekeeper-constraints.yaml <<'EOF'
---
apiVersion: constraints.gatekeeper.sh/v1beta1
kind: K8sCampusResources
metadata:
  name: campus-resources
spec:
  enforcementAction: deny
  match:
    namespaces: ["campus"]
    kinds:
      - apiGroups: [""]
        kinds: ["Pod"]
      - apiGroups: ["apps"]
        kinds: ["Deployment", "StatefulSet", "DaemonSet"]
EOF
kubectl apply --dry-run=server -f ~/campus-app/securite/gatekeeper-constraints.yaml
kubectl apply -f ~/campus-app/securite/gatekeeper-constraints.yaml
sleep 10
```

Teste un pod conforme à `restricted`, mais avec `latest` et sans ressources, puis le même corrigé :

```bash
cat > /tmp/pod-presse.yaml <<'EOF'
# VOLONTAIREMENT NON CONFORME — démonstration (latest + aucune ressource)
apiVersion: v1
kind: Pod
metadata:
  name: pod-presse
  namespace: campus
spec:
  automountServiceAccountToken: false
  securityContext:
    runAsNonRoot: true
    runAsUser: 101
    seccompProfile:
      type: RuntimeDefault
  containers:
    - name: web
      image: nginxinc/nginx-unprivileged:latest
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities:
          drop: ["ALL"]
EOF
kubectl apply -f /tmp/pod-presse.yaml 2>&1 | tr '\n[' '\n\n' | grep -E "conteneur|denied"
```

> Résultat attendu : le rejet liste **toutes** les violations à la fois : `tag 'latest' interdit`, puis les quatre `requests`/`limits` manquants. PSA, lui, n'a rien à redire : ce pod est `restricted`. Les deux mécanismes se complètent.

À toi : corrige `/tmp/pod-presse.yaml` (tag `1.27-alpine`, `requests` 10m/32Mi, `limits` 100m/64Mi, et un `emptyDir` sur `/tmp` pour NGINX), puis vérifie qu'il passe en `--dry-run=server`, et que campus-app lui-même est toujours accepté :

```bash
nano /tmp/pod-presse.yaml
kubectl apply --dry-run=server -f /tmp/pod-presse.yaml
# PostgreSQL d'abord (il repart sur un emptyDir vierge), puis le backend qui recrée ses tables
kubectl rollout restart deploy/campus-postgres -n campus
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
kubectl rollout restart deploy/campus-backend deploy/campus-frontend -n campus
kubectl rollout status deploy/campus-backend -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s && campus_pf
```

> Résultats attendus : `pod/pod-presse created (server dry run)` ; les déploiements de campus-app redémarrent sans rejet (tags épinglés, ressources fournies par `values.yaml`), puis `frontend: 200  api: 200`.

> **❓ À toi de répondre**
> 1. Le rejet du pod `pod-presse` d'origine liste **toutes** les violations à la fois. Pourquoi est-ce important pour l'auteur du manifest ?
> 2. campus-app redémarre sans rejet. D'où viennent ses `requests`/`limits`, et que se passerait-il au prochain `helm upgrade` si quelqu'un retirait la section `resources` du backend dans `values.yaml` ?

> **💡 Refuser, compléter, plafonner : trois outils différents.** La contrainte Gatekeeper **refuse** un pod sans `requests`/`limits` : elle protège la règle, mais oblige chaque auteur à les écrire. Un **LimitRange** **complète** au contraire un pod sans `resources` avec des valeurs par défaut (contrôleur d'admission *mutant*), et un **ResourceQuota** **plafonne** la consommation totale du namespace (contrôleur *validant*). Ce couple LimitRange + ResourceQuota, qui empêche un pod compromis de saturer un nœud (« voisin bruyant »), est l'objet de l'atelier 12. Retiens l'ordre de la chaîne d'admission : **authentification → autorisation RBAC → admission mutante (LimitRange…) → validation du schéma → admission validante (PSA, ResourceQuota, webhooks Gatekeeper) → écriture dans etcd**.

> **❓ À toi de répondre**
> 1. Le refus de `pod-presse` a-t-il lieu **avant** ou **après** le choix d'un nœud par le scheduler ? Quelle commande te le prouve (le pod existe-t-il dans `kubectl get pods` après le refus) ?
> 2. Si un LimitRange donnait des valeurs par défaut dans `campus`, le pod `pod-presse` sans `resources` serait-il encore refusé par Gatekeeper ? Appuie-toi sur l'ordre de la chaîne d'admission.

<details>
<summary><strong>💡 Indice : où placer `resources` et le volume `/tmp` dans le pod ?</strong></summary>

`resources` se place **dans** le conteneur, au même niveau que `image` et `securityContext`, avec deux sous-clés `requests` et `limits` contenant chacune `cpu` et `memory`. Le volume se déclare en deux morceaux : `volumeMounts` (dans le conteneur : `name` + `mountPath: /tmp`) et `volumes` (au niveau de `spec`, au même niveau que `containers` : `name` + `emptyDir: {}`). Les deux `name` doivent être identiques.

</details>

<details>
<summary><strong>💡 Indice : `api: 500` après le redémarrage de campus-app</strong></summary>

PostgreSQL stocke ses données sur un `emptyDir` : son redémarrage repart d'une base **vide**. C'est pourquoi la séquence redémarre PostgreSQL d'abord, puis le backend. Si tu as tout redémarré d'un coup, un pod backend a pu se connecter à l'ancienne base et l'API renvoie une erreur. Redémarre le backend seul, puis réessaie : `kubectl rollout restart deploy/campus-backend -n campus && kubectl rollout status deploy/campus-backend -n campus --timeout=300s && campus_pf`.

</details>

### Étape 2 — (Option) Inventorier les pods privilégiés du cluster en mode audit

**Objectif :** préparer une règle cluster-wide sans rien casser, en commençant par un inventaire.

Avant d'imposer une règle à tout le cluster, on la pose en `enforcementAction: dryrun` : Gatekeeper ne bloque rien, mais son **audit** périodique (toutes les 60 s) liste les objets existants qui la violent.

```bash
cat > ~/campus-app/securite/gatekeeper-privileged.yaml <<'EOF'
apiVersion: templates.gatekeeper.sh/v1
kind: ConstraintTemplate
metadata:
  name: k8scampusnoprivileged
spec:
  crd:
    spec:
      names:
        kind: K8sCampusNoPrivileged
  targets:
    - target: admission.k8s.gatekeeper.sh
      rego: |
        package k8scampusnoprivileged

        violation[{"msg": msg}] {
          c := input.review.object.spec.containers[_]
          c.securityContext.privileged == true
          msg := sprintf("conteneur '%v' : privileged interdit", [c.name])
        }
---
apiVersion: constraints.gatekeeper.sh/v1beta1
kind: K8sCampusNoPrivileged
metadata:
  name: cluster-no-privileged
spec:
  enforcementAction: dryrun
  match:
    kinds:
      - apiGroups: [""]
        kinds: ["Pod"]
    excludedNamespaces: ["kube-system", "gatekeeper-system"]
EOF
kubectl apply -f ~/campus-app/securite/gatekeeper-privileged.yaml 2>&1 | tail -2
```

> Si la `Constraint` est refusée (`no matches for kind`), le CRD n'était pas encore prêt : relance la même commande 10 secondes plus tard.

Après une à deux minutes :

```bash
kubectl get k8scampusnoprivileged cluster-no-privileged -o json \
  | jq -r '.status.totalViolations, (.status.violations[]? | "\(.namespace)/\(.name)")'
```

> Résultat attendu : quelques violations légitimes, typiquement les pods `calico-node` de `calico-system` (un CNI a besoin de privilèges sur le nœud). C'est tout l'intérêt de l'audit : décider des **exceptions documentées** (`excludedNamespaces`) avant de passer en `deny`, plutôt que de casser le réseau du cluster.

> **❓ À toi de répondre**
> 1. Le pod `pod-presse` est conforme à `restricted` mais rejeté par Gatekeeper. Cite une règle que PSA ne sait pas exprimer et une que Gatekeeper fait moins bien que PSA.
> 2. Que se passerait-il si tu passais `cluster-no-privileged` directement en `deny`, sans exclure `calico-system`, puis qu'un nœud redémarrait ?

---

## Exercice 3 — Rejouer la compromission du frontend (≈ 8 min)

> **Ce que tu vas comprendre :** aucune couche n'est suffisante seule ; c'est en se demandant « que se passe-t-il si ce composant est compromis ? » que l'on construit un modèle d'entreprise.

### Étape 1 — Rejouer la compromission du frontend

**Objectif :** vérifier que, sur `campus` durci, chaque mouvement d'un attaquant est bloqué par une couche différente.

Tu es l'attaquant : tu as obtenu l'exécution de commandes dans le frontend.

```bash
F="kubectl exec -n campus deploy/campus-frontend --"
echo "M1 pivot vers la base   :"; $F wget -T 3 -qO- http://campus-postgres:5432 2>&1 | head -1
echo "M2 token de l'API       :"; $F ls /var/run/secrets/kubernetes.io/serviceaccount 2>&1
echo "M3 persistance          :"; $F sh -c 'echo x > /usr/share/nginx/html/porte-derobee.js' 2>&1
echo "M4 privilèges           :"; $F sh -c 'id; grep CapEff /proc/1/status'
echo "M5 pod privilégié       :"; kubectl run evasion -n campus --image=alpine:3.20 \
  --overrides='{"spec":{"hostPID":true}}' -- sleep 60 2>&1 | tail -1
```

Note les résultats dans `~/campus-app/securite/notes-atelier.md` : tu les reporteras dans la section 0 de ton livrable (exercice 4, étape 2).

| Mouvement | Résultat observé | Couche qui a bloqué |
| :--- | :--- | :--- |
| M1 Pivot frontend → PostgreSQL | | |
| M2 Vol du token de ServiceAccount | | |
| M3 Dépôt d'un script dans le site | | |
| M4 Opérations privilégiées | | |
| M5 Création d'un pod `hostPID` | | |

> Aucune couche n'est suffisante seule : si une NetworkPolicy était mal écrite, l'absence de token et le système de fichiers en lecture seule tiendraient encore. C'est la **défense en profondeur**.

> **❓ À toi de répondre**
> 1. M1 répond `download timed out` et non une erreur immédiate. Qu'est-ce que cette différence t'apprend sur l'endroit où le paquet a été arrêté ?
> 2. Si l'attaquant avait compromis le **backend** plutôt que le frontend, lequel des flux autorisés pourrait-il exploiter, et que pourrait-il obtenir ? Quelle couche le limiterait encore ?
> 3. Lequel des mouvements M1 à M5 réussirait si les NetworkPolicies disparaissaient ?

<details>
<summary><strong>💡 Indice : M5 n'est pas rejeté, ou par une autre règle que prévu</strong></summary>

`kubectl run … --overrides` crée un **Pod** : il passe donc par PSA (`restricted` interdit `hostPID`) **et** par Gatekeeper (le pod n'a ni `requests` ni `limits`). Le message d'erreur peut citer l'un, l'autre, ou les deux selon l'ordre d'évaluation. Note la couche que **tu** as observée, et indique l'autre comme seconde barrière.

</details>

---

## Exercice 4 — Concevoir en autonomie le modèle RBAC et Network Policies de l'entreprise (≈ 42 min)

> **Ce que tu vas comprendre :** un modèle d'entreprise est un cahier des charges que tu sais maintenant traduire seul en namespaces, rôles, identités, NetworkPolicies et contraintes d'admission ; il ne vaut que s'il est **prouvé**, droit par droit et flux par flux, y compris pour ce qui doit être **refusé**.

L'Université Horizon veut héberger sur **un seul cluster** le développement (`campus-dev`) et la production (`campus-prod`) du portail, la supervision (`monitoring` : Prometheus collecte `/actuator/prometheus` sur le backend, port 8080) et l'Ingress Controller (Traefik, namespace `traefik`). Quatre types de sujets y travaillent : les développeurs (groupe `campus-devs`), l'exploitation (groupe `campus-ops`), l'équipe sécurité qui audite (groupe `securite-audit`) et le pipeline CI/CD qui livre les images (ServiceAccount `campus-ci-deployer`).

Cet exercice se fait **en autonomie** (seul ou en binôme) : c'est un cahier des charges, pas une suite de commandes. Les indices renvoient vers l'atelier où la notion a été pratiquée ; ils ne donnent pas la solution. Le script `scripts/verifier-modele.sh` contrôle chaque exigence.

### Étape 1 — Mesurer l'état de départ

**Objectif :** établir le constat de départ avec l'auto-évaluation, avant d'avoir rien écrit.

```bash
VERIF=~/formation/"labs/02-Sécurité Kubernetes/Atelier-08-Admission-Modele-Entreprise/scripts/verifier-modele.sh"
bash "$VERIF"
```

> Résultat attendu : `Résultat : 1 OK, 13 KO` (seule E7, une liste d'interdits, est déjà respectée puisque rien n'est encore accordé). Chaque ligne `✗` dit ce qui manque : namespaces absents, sujets sans aucun droit, aucune NetworkPolicy, doublures de test absentes (les tests de flux ne sont pas lancés), contraintes Gatekeeper limitées à `campus`, livrable absent.

Le script ne modifie rien, sauf des **pods de test éphémères** (label `verif-modele=sonde`) qu'il crée dans `traefik`, `monitoring` et `campus-dev` pour tester les flux depuis ces namespaces, et qu'il supprime à la fin. Si le namespace `monitoring` n'existe pas encore (Prometheus n'est installé qu'à l'atelier 10), il en crée un temporaire, supprimé lui aussi. Les tests d'admission sont des simulations `--dry-run=server` : rien n'est créé.

> **❓ À toi de répondre**
> 1. Avant que tu écrives quoi que ce soit, `kubectl auth can-i get secrets -n campus-prod --as=alice --as-group=campus-devs` répond déjà `no`. Pourquoi le script compte-t-il pourtant E3 en `KO` ? Qu'est-ce qu'un test de refus seul ne prouve pas ?

### Étape 2 — Rédiger le modèle à partir du cahier des charges

**Objectif :** produire `~/campus-app/securite/MODELE-RBAC-NETPOL.md`, où chaque droit et chaque flux ouvert sont justifiés, **avant** d'écrire le moindre manifest.

**Cahier des charges**

| N° | Exigence | Déjà pratiqué à |
| :--- | :--- | :--- |
| E1 | Deux namespaces étiquetés `cree-par: securite-kubernetes` : `campus-dev` en Pod Security `enforce: baseline`, `warn` et `audit: restricted` ; `campus-prod` en `restricted` pour les trois modes ; versions `v1.30` | Atelier 07, exercice 1, étape 3 |
| E2 | Développeurs (`campus-devs`) dans `campus-dev` : créer, modifier, supprimer Deployments, pods, Services et ConfigMaps, lire les journaux ; **ni** Secrets, **ni** objets RBAC, **ni** NetworkPolicies | Atelier 06, exercice 4, étape 1 |
| E3 | Développeurs dans `campus-prod` : **lecture seule** (pods, journaux, Services, Deployments) ; aucun droit hors de leurs deux namespaces | Atelier 06, exercice 4, étape 1 |
| E4 | Exploitation (`campus-ops`) dans `campus-prod` : lire, redémarrer (`rollout restart`), mettre à l'échelle, supprimer un pod ; **ni** créer ou supprimer un Deployment, **ni** créer un pod, **ni** toucher aux NetworkPolicies ou au RBAC | Atelier 06, exercice 4, étape 1 |
| E5 | Audit sécurité (`securite-audit`) : **lecture de tout le cluster** (pods, workloads, namespaces, NetworkPolicies, objets RBAC), **sans** Secrets, sans journaux des pods (données personnelles possibles), sans aucune écriture ; la liaison cluster porte `cree-par: securite-kubernetes` | Atelier 06, exercice 3, étape 1 (lecture des liaisons) |
| E6 | Pipeline : un ServiceAccount `campus-ci-deployer` **par environnement** (`campus-dev`, `campus-prod`), sans token monté, qui ne sait que changer l'image d'un Deployment existant et suivre le rollout dans **son** namespace | Atelier 06, exercice 4, étape 3 |
| E7 | Interdits pour **tous** ces sujets : lire les Secrets de `campus-prod`, `pods/exec` en `campus-prod`, verbes `escalate`, `bind`, `impersonate` ; aucune liaison vers `cluster-admin`, `admin` ou `edit` ; aucun joker `*` dans les rôles | Atelier 06, exercice 3, étape 1 et exercice 4 |
| E8 | Réseau : refus par défaut dans `campus-prod` (une politique `podSelector: {}`, `Ingress` et `Egress`, sans règle), refus par défaut **en entrée** dans `campus-dev` ; seul le DNS (CoreDNS de `kube-system`, port 53) est ouvert à tous les pods de prod ; aucune règle ouverte à « tout le monde » ; aucun pod de prod ne joint l'API Kubernetes | Atelier 07, exercice 3, étape 2 |
| E9 | Traefik (namespace `traefik`, pods `app.kubernetes.io/name: traefik`) → frontend:8080, seul flux entrant du frontend ; Traefik ne joint ni le backend ni la base | Atelier 07, exercice 3, étapes 3 et 5 |
| E10 | frontend → backend:8080, déclaré **des deux côtés** (sortie du frontend, entrée du backend) ; le frontend ne joint pas la base ; un pod de `campus-dev`, même étiqueté `campus-frontend`, ne joint pas le backend de prod | Atelier 07, exercice 3, étape 3 |
| E11 | backend → PostgreSQL:5432, déclaré des deux côtés, seul accès à la base ; le backend ne sort vers rien d'autre | Atelier 07, exercice 3, étape 3 |
| E12 | Prometheus (namespace `monitoring`, pods `app.kubernetes.io/name: prometheus`) → backend:8080 (métriques), et rien d'autre ; un autre pod de `monitoring` ne joint pas le backend | Atelier 07, exercice 3, étape 4 (question 3) |
| E13 | Admission : les contraintes Gatekeeper `campus-image-tag` et `campus-resources` couvrent aussi `campus-dev` et `campus-prod` (`deny` obligatoire en prod) ; un pod `hostPID` est refusé dans les deux namespaces | Cet atelier, exercices 1 et 2 ; atelier 07, exercice 1 |
| E14 | Le livrable `MODELE-RBAC-NETPOL.md` est complet : aucun champ `______` ni case de tableau vide | Cette étape |

Crée le gabarit, puis complète-le à partir du cahier des charges et de tes notes de l'exercice 3 (une ligne d'exemple est fournie dans chaque tableau) :

```bash
[ -e ~/campus-app/securite/MODELE-RBAC-NETPOL.md ] || cat > ~/campus-app/securite/MODELE-RBAC-NETPOL.md <<'EOF'
# Modèle RBAC et Network Policies — cluster Université Horizon

Auteur : ______  Date : ______

## 0. Vérification sur campus (atelier 08, exercice 3)

| Mouvement | Résultat observé | Couche qui a bloqué |
| :--- | :--- | :--- |
| M1 Pivot frontend -> PostgreSQL | | |
| M2 Vol du token de ServiceAccount | | |
| M3 Dépôt d'un script dans le site | | |
| M4 Opérations privilégiées | | |
| M5 Création d'un pod hostPID | | |

## 1. Hypothèses

- Authentification des humains : ______ (certificats courts signés par le cluster ? annuaire OIDC ?)
- Qui détient cluster-admin, combien de personnes, comment l'accès est tracé : ______
- Hors périmètre : ______

## 2. Namespaces

| Namespace | Rôle | PSA enforce / warn / audit | ResourceQuota / LimitRange (atelier 12) | Default-deny réseau |
| :--- | :--- | :--- | :--- | :--- |
| campus-prod | Production du portail | restricted / restricted / restricted | prévu / prévu | entrée et sortie |
| campus-dev | | | | |
| monitoring | | | | |
| traefik | | | | |

## 3. Matrice RBAC (humains et pipeline)

Règle : verbes et ressources explicites, pas de joker `*`, pas de cluster-admin pour un usage courant.

| Sujet (Group / SA) | Namespace(s) | Ressources | Verbes | Role ou ClusterRole + binding | Justification |
| :--- | :--- | :--- | :--- | :--- | :--- |
| Group campus-devs | campus-dev | pods, pods/log, deployments, services, configmaps | get, list, watch, create, update, patch, delete | Role campus-dev-edition + RoleBinding | Les développeurs itèrent en dev ; pas de Secrets ni de RBAC |
| Group campus-devs | campus-prod | | | | |
| Group campus-ops | campus-prod | | | | |
| Group securite-audit | tous | | | | |
| SA campus-ci-deployer | campus-dev | | | | |
| SA campus-ci-deployer | campus-prod | | | | |

Droits explicitement interdits à tous les sujets non administrateurs, et pourquoi :
- `secrets` en lecture en production : ______
- `pods/exec` en production : ______
- verbes `escalate`, `bind`, `impersonate` : ______
- `create pods` / `patch deployments` (lecture indirecte des Secrets) : ______
- Helm dans le pipeline (releases stockées dans des Secrets) : ______

## 4. ServiceAccounts applicatifs

| ServiceAccount | Namespace | Token monté ? | Droits API | Justification |
| :--- | :--- | :--- | :--- | :--- |
| campus-backend | campus-prod | non | aucun | N'appelle jamais l'API Kubernetes |
| campus-frontend | campus-prod | | | |
| campus-postgres | campus-prod | | | |
| prometheus | monitoring | | | |

## 5. Matrice des flux réseau (tout le reste est refusé)

| Source (ns / app) | Destination (ns / app) | Port | Justification | NetworkPolicy (nom, côté) |
| :--- | :--- | :--- | :--- | :--- |
| campus-prod / campus-backend | campus-prod / campus-postgres | 5432/TCP | Accès JDBC de l'API | backend-egress (egress) + postgres-ingress (ingress) |
| traefik / traefik | campus-prod / campus-frontend | | | |
| campus-prod / campus-frontend | campus-prod / campus-backend | | | |
| monitoring / prometheus | campus-prod / campus-backend | | | |
| tous les pods de campus-prod | kube-system / kube-dns | | | |
| campus-dev / * | campus-prod / * | | | |

## 6. Contrôles d'admission

| Règle | Mécanisme (PSA, Gatekeeper) | Namespaces | Mode (warn, dryrun, deny) | Exceptions documentées |
| :--- | :--- | :--- | :--- | :--- |
| Pas de tag latest | Gatekeeper K8sCampusImageTag | | | |
| requests/limits obligatoires | | | | |
| Pas de pod privilégié | | | | |
| Pas d'espace de noms de l'hôte (hostPID…) | | | | |

## 7. Vérification du modèle

Résumé de `verifier-modele.sh` (ligne « Résultat ») et date : ______
Un risque que ce modèle ne couvre pas encore, et l'atelier qui le traitera : ______
EOF
nano ~/campus-app/securite/MODELE-RBAC-NETPOL.md
```

> **💡 Conseils de rédaction :** pour chaque ligne, demande-toi « que se passe-t-il si ce sujet est compromis ? ». Un droit que tu ne sais pas justifier en une phrase est probablement de trop. Pense au piège de la **lecture indirecte** : qui peut créer un pod ou modifier un Deployment peut y monter n'importe quel Secret du namespace.

> **❓ À toi de répondre**
> 1. Pourquoi un ServiceAccount CI **par environnement** plutôt qu'un seul compte lié dans les deux namespaces ? Pense à un pipeline de dev compromis (dépendance malveillante dans une branche de travail).
> 2. Quels droits RBAC faudrait-il au pipeline s'il déployait campus-app en production avec Helm, sachant que Helm stocke ses releases dans des Secrets ? Pourquoi le cahier des charges ne le fait-il pas ?

<details>
<summary><strong>💡 Indice : quels niveaux PSA pour campus-dev et campus-prod ?</strong></summary>

Reprends les trois profils vus à l'atelier 07, exercice 1 : `privileged`, `baseline`, `restricted`. En dev, on bloque au minimum les évasions connues (`hostPID`, `privileged`, `hostPath`…) tout en **avertissant** de ce qui sera refusé en production ; en production, on impose le même profil que celui de `campus`.

</details>

<details>
<summary><strong>💡 Indice : E6 — que doit pouvoir faire exactement le pipeline ?</strong></summary>

Relis le rôle `campus-ci-deployer` de l'atelier 06 (exercice 4, étape 3) et les commandes qu'il permettait (`kubectl set image`, `kubectl rollout status`) : il suffit de le décliner dans chaque namespace du modèle. Le ServiceAccount d'un namespace ne doit être lié qu'au rôle de **ce** namespace.

</details>

### Étape 3 — Traduire le modèle en manifests

**Objectif :** écrire seul, dans `~/campus-app/securite/modele/`, les manifests qui satisfont E1 à E13, les valider côté serveur et les appliquer.

Organise ton dossier en fichiers numérotés (l'ordre d'application compte : les namespaces d'abord). Par exemple :

| Fichier | Contenu attendu |
| :--- | :--- |
| `00-namespaces.yaml` | E1 |
| `10-rbac-humains.yaml` | E2 à E5 |
| `15-rbac-ci.yaml` | E6 |
| `20-netpol-prod.yaml`, `25-netpol-dev.yaml` | E8 à E12 |

```bash
mkdir -p ~/campus-app/securite/modele && cd ~/campus-app/securite/modele
nano 00-namespaces.yaml
kubectl apply --dry-run=server -f 00-namespaces.yaml && kubectl apply -f 00-namespaces.yaml
nano 10-rbac-humains.yaml 15-rbac-ci.yaml 20-netpol-prod.yaml 25-netpol-dev.yaml
kubectl apply --dry-run=server -f ~/campus-app/securite/modele/
kubectl apply -f ~/campus-app/securite/modele/
cd ~
```

Pour que les tests de flux aient des cibles, déploie dans `campus-prod` les **doublures** de campus-app fournies avec l'atelier : trois petits serveurs BusyBox qui écoutent sur les ports de l'application et portent **exactement les labels du chart** (`app.kubernetes.io/name: campus-frontend`, `campus-backend`, `campus-postgres`). Tes NetworkPolicies les sélectionnent comme elles sélectionneraient l'application réelle. Lis le fichier avant de l'appliquer :

```bash
DOUBLURES=~/formation/"labs/02-Sécurité Kubernetes/Atelier-08-Admission-Modele-Entreprise/manifests/doublures-campus-prod.yaml"
less "$DOUBLURES"
kubectl apply -f "$DOUBLURES"
kubectl rollout status deploy/campus-frontend deploy/campus-backend deploy/campus-postgres -n campus-prod --timeout=120s
```

Étends enfin les deux contraintes Gatekeeper des exercices 1 et 2 aux nouveaux namespaces (E13), dans `~/campus-app/securite/gatekeeper-constraints.yaml`, puis réapplique ce fichier.

<details>
<summary><strong>💡 Indice : le <code>--dry-run=server</code> du dossier <code>modele/</code> échoue sur un namespace introuvable</strong></summary>

En `--dry-run=server`, les namespaces de `00-namespaces.yaml` ne sont pas réellement créés : les Roles et NetworkPolicies de `campus-prod` échouent alors avec `namespaces "campus-prod" not found`. C'est pourquoi `00-namespaces.yaml` est appliqué **pour de vrai** en premier. Vérifie-le : `kubectl get ns campus-dev campus-prod`.

</details>

<details>
<summary><strong>💡 Indice : E5 — lire tout le cluster avec un seul objet de liaison</strong></summary>

À l'atelier 06 (exercice 4, étape 3, question 2), tu as comparé `Role` + `RoleBinding`, `ClusterRole` + `RoleBinding` et `ClusterRole` + `ClusterRoleBinding`. Une seule de ces combinaisons donne un droit sur **tous** les namespaces, y compris ceux qui seront créés demain. Liste les ressources une par une : c'est la seule façon d'être sûr que `secrets` n'y figure pas.

</details>

<details>
<summary><strong>💡 Indice : E9 et E12 — autoriser un namespace ET un label de pod</strong></summary>

Relis la question 1 de l'atelier 07, exercice 3, étape 2 (politique DNS) : elle oppose un élément de `from`/`to` qui contient **à la fois** `namespaceSelector` et `podSelector` (les deux conditions : ET) à deux éléments séparés (l'une ou l'autre : OU). Chaque namespace porte automatiquement le label `kubernetes.io/metadata.name: <nom>`. Pour le backend, les deux sources autorisées (frontend, Prometheus) peuvent être deux règles d'entrée de la même politique.

</details>

<details>
<summary><strong>💡 Indice : E10 et E11 — « déclaré des deux côtés »</strong></summary>

Avec un refus par défaut en entrée **et** en sortie, un flux ne passe que s'il est autorisé en sortie de la source **et** en entrée de la destination : reprends la structure des six politiques de `campus` (atelier 07, exercice 3), en les adaptant au namespace `campus-prod` et aux deux nouvelles sources.

</details>

<details>
<summary><strong>💡 Indice : un <code>podSelector</code> seul dans <code>from</code> laisse-t-il entrer campus-dev ?</strong></summary>

Non : un `podSelector` sans `namespaceSelector` ne sélectionne que des pods du **même namespace** que la politique. C'est exactement ce que teste le script avec un pod de `campus-dev` étiqueté `campus-frontend`. À l'inverse, `namespaceSelector: {}` seul ouvrirait à **tous** les namespaces : le script le refuse (E8).

</details>

### Étape 4 — Prouver la conformité par l'auto-évaluation

**Objectif :** obtenir 14 `OK`, puis comparer avant et après.

```bash
bash "$VERIF"
```

> Résultat attendu : `Résultat : 14 OK, 0 KO` et `Tous les voyants sont au vert`, en une à deux minutes (les flux bloqués attendent chacun 3 secondes). Pour voir aussi les sous-tests réussis, environ 130 vérifications (droits accordés et refusés, flux ouverts et bloqués, rejets d'admission) : `bash "$VERIF" --detail`.

Reporte la ligne `Résultat` dans la section 7 de ton livrable.

> **❓ À toi de répondre**
> 1. Le script teste des flux **réels** au lieu de se contenter de lire tes NetworkPolicies. Cite deux erreurs qu'une relecture du YAML laisserait passer et que seul un test réel révèle.
> 2. carol (`securite-audit`) peut lire les pods de tout le cluster, sans `get secrets`. Peut-elle quand même voir un mot de passe ? Pense aux variables d'environnement déclarées en clair dans un manifest.
> 3. Pourquoi lier le rôle d'audit par un `ClusterRoleBinding` plutôt que par un `RoleBinding` dans chaque namespace ? Quel risque cela fait-il porter si la liste de ressources est mal écrite ?

<details>
<summary><strong>💡 Indice : un flux autorisé reste « bloqué »</strong></summary>

Relis la ligne `✗` : elle donne la source et la destination. Vérifie (1) que le flux est autorisé **des deux côtés** ; (2) que les labels de tes sélecteurs sont exactement ceux des pods (`kubectl get pods -n campus-prod --show-labels`) ; (3) pour Traefik et Prometheus, que tu combines bien namespace ET label dans le **même** élément de `from`. Les pods de test du script portent `app.kubernetes.io/name: traefik` (namespace `traefik`) et `app.kubernetes.io/name: prometheus` (namespace `monitoring`).

</details>

<details>
<summary><strong>💡 Indice : E13 est KO alors que tes contraintes sont appliquées</strong></summary>

Lis la contrainte telle que le cluster la voit : `kubectl get k8scampusimagetag campus-image-tag -o jsonpath='{.spec.match.namespaces}{" "}{.spec.enforcementAction}{"\n"}'`. En prod, un simple avertissement (`warn`) ne suffit pas : le cahier des charges exige un refus.

</details>

**Livrable attendu** (évalué par le formateur) : `MODELE-RBAC-NETPOL.md` complété (sections 0 à 7, chaque ouverture justifiée), le dossier `~/campus-app/securite/modele/` et la sortie `14 OK, 0 KO` de `verifier-modele.sh`.

---

## Et pour l'atelier suivant ?

Le Module 3 se termine ici. Les ateliers suivants (08 : analyse statique des manifests, du chart Helm et du Terraform ; 11 : cloisonnement pour contenir une compromission) repartent chacun de **leur propre starter** (`scripts/starter/`), qui recrée l'état durci dont ils ont besoin. Tu peux garder ton travail en place : leurs scripts le sauvegardent dans `~/campus-app.sauvegarde-<date>` avant de recréer leur point de départ.

Garde dans tous les cas `~/campus-app/securite/` (modèle, manifests, `values-securise.yaml`) : c'est ton livrable. Les ServiceAccounts `campus-ci-deployer` de ton modèle préfigurent l'identité que la chaîne de contrôle de l'atelier 11 utilisera pour livrer en production, et la règle d'entrée Prometheus → backend:8080 sera celle dont l'atelier 10 aura besoin pour collecter les métriques.

## Nettoyage

Supprime au moins les fichiers temporaires de démonstration et, si l'auto-évaluation a été interrompue, ses pods de test et son namespace temporaire :

```bash
rm -f /tmp/pod-presse.yaml
kubectl delete pod -A -l verif-modele=sonde --ignore-not-found
kubectl delete namespace -l verif-modele=temporaire --ignore-not-found
```

Les doublures de `campus-prod` consomment très peu ; tu peux les retirer si tu n'en as plus besoin (ton modèle reste en place) : `kubectl delete -f ~/formation/"labs/02-Sécurité Kubernetes/Atelier-08-Admission-Modele-Entreprise/manifests/doublures-campus-prod.yaml"`.

<details>
<summary><strong>Nettoyage complet des ateliers 06 à 08 (si tu t'arrêtes ici ou si le formateur le demande)</strong></summary>

Supprime ce que les ateliers 06 à 08 ont créé. Le chiffrement des Secrets au repos est **conservé** : c'est un durcissement utile aux autres ateliers et sans effet sur eux.

```bash
pkill -f "port-forward svc/campus-frontend" 2>/dev/null || true
helm uninstall campus -n campus 2>/dev/null || true
kubectl delete namespace campus demo-evasion --ignore-not-found
kubectl delete namespace -l cree-par=securite-kubernetes --ignore-not-found
kubectl delete clusterrole,clusterrolebinding,csr -l cree-par=securite-kubernetes --ignore-not-found
kubectl delete csr alice --ignore-not-found
kubectl delete constraints --all 2>/dev/null || true
kubectl delete constrainttemplate k8scampusimagetag k8scampusresources k8scampusnoprivileged --ignore-not-found
helm uninstall gatekeeper -n gatekeeper-system 2>/dev/null || true
kubectl get crd -o name | grep -E 'gatekeeper\.sh' | xargs -r kubectl delete
kubectl delete namespace gatekeeper-system --ignore-not-found
rm -f /tmp/campus-token /tmp/campus-ca.crt /tmp/pod-presse.yaml
rm -f ~/campus-app/securite/acces/alice.* ~/campus-app/securite/acces/ca.crt
```

> Garde `~/campus-app/securite/` (modèle, manifests, `values-securise.yaml`) : c'est ton livrable, réutilisable aux ateliers suivants. Le fichier `securite/acces/db-password` peut être supprimé si tu ne redéploies plus le chart durci.

</details>

<details>
<summary><strong>Revenir sans chiffrement au repos (uniquement si le formateur le demande)</strong></summary>

L'ordre compte, sinon les Secrets deviennent illisibles : 1) sur `k8s-control`, place `- identity: {}` **en premier** dans `/etc/kubernetes/enc/encryption-config.yaml` et attends le redémarrage de l'API server ; 2) réécris tous les Secrets (`kubectl get secrets -A -o json | kubectl replace -f -`) ; 3) restaure `~/kube-apiserver.yaml.bak` dans `/etc/kubernetes/manifests/`.

</details>

---

## Ce qui vient de se passer

Bilan des ateliers 06 à 08 (Module 3) :

| Atelier / exercice | Faille constatée sur campus-app | Remédiation | Preuve |
| :--- | :--- | :--- | :--- |
| 05, ex. 1-2 | Token monté dans chaque pod ; Secret en clair dans etcd ; kubeconfig administrateur valable un an | Chiffrement `secretbox` au repos ; constat des protections kubelet / etcd / anonyme | En-tête `k8s:enc:secretbox:v1:key1` dans etcd |
| 05, ex. 3-4 | `RoleBinding` `edit` sur `default` : vol du mot de passe ; mot de passe dans `values.yaml` | ServiceAccounts dédiés sans token ; rôles d'équipe ; certificat nominatif 8 h ; mot de passe aléatoire hors Git | Token volé → `401` ; `auth can-i` conformes |
| 06, ex. 1-2 | Backend root ; un pod `hostPID` + `hostPath` lit le nœud | PSA `restricted` (warn → enforce) ; `securityContext` complet sur les 3 composants | Pods en UID 101 / 10001 / 70, `CapEff` nul, `Read-only file system` |
| 06, ex. 3 | Réseau plat : frontend → base, tout pod → Actuator, sortie Internet | Default-deny + DNS + 3 flux déclarés des deux côtés | Matrice de 9 tests, dont l'accès par l'Ingress Controller |
| 07, ex. 1-2 | Rien n'empêche `latest` ni un pod sans limites | Gatekeeper : 2 contraintes `deny`, 1 audit `dryrun` | Rejets `validation.gatekeeper.sh` |
| 07, ex. 3-4 | Un cluster partagé (dev, prod, supervision, Ingress) sans modèle d'accès ni de flux | Modèle en 14 exigences conçu en autonomie : PSA par namespace, rôles d'équipe, CI par environnement, interdits, matrice de flux zero trust, admission | `MODELE-RBAC-NETPOL.md` ; `verifier-modele.sh` : `0 OK, 14 KO` → `14 OK, 0 KO` |

## Pour aller plus loin (hors programme)

- **Accès anonyme limité aux sondes** (Kubernetes ≥ 1.32) : une `AuthenticationConfiguration` (`--authentication-config`) avec `anonymous.conditions` restreint l'anonyme à `/livez`, `/readyz` et `/healthz`, ce qui permet enfin de couper le reste sans casser les sondes kubeadm.
- **Chiffrement avec KMS v2** : clé maîtresse hors du control plane (AWS KMS, Vault), rotation des clés, `kubectl get secrets -A -o json | kubectl replace -f -` après chaque rotation.
- **Secrets hors du cluster** : External Secrets Operator ou Sealed Secrets, pour qu'aucun mot de passe ne transite par un fichier de valeurs.
- **ValidatingAdmissionPolicy** (règles CEL natives, GA depuis Kubernetes 1.30) : alternative intégrée à Gatekeeper pour les règles simples, sans webhook.
- **Vérification des signatures d'images à l'admission** (Sigstore policy-controller, Kyverno `verifyImages`) et épinglage par digest (`postgres:16-alpine@sha256:…`).
- **Politiques réseau globales** Calico (`GlobalNetworkPolicy`) pour imposer un refus par défaut à tous les namespaces d'un coup.

## Points clés

- Chaque requête traverse authentification → autorisation RBAC → admission (mutating puis validating) avant d'atteindre etcd.
- PSA et Gatekeeper sont complémentaires : profils normalisés d'un côté, règles maison (tags, ressources, exceptions) de l'autre, avec `dryrun` pour inventorier avant de bloquer.
- Contrôler les Deployments, et pas seulement les Pods, renvoie l'erreur à l'auteur au lieu d'un échec silencieux du ReplicaSet.
- Aucune couche n'est suffisante seule : la compromission rejouée est bloquée par RBAC, PSA, `securityContext`, NetworkPolicies et Gatekeeper, chacun sur un mouvement différent.
- Un modèle d'entreprise justifie chaque droit et chaque flux ouvert, se méfie de la lecture indirecte des Secrets (`create pods`, `patch deployments`), et se prouve par `auth can-i` et des tests de flux **réels**.
- Prouver un modèle, c'est tester autant ce qui doit être **refusé** que ce qui doit passer : un refus n'a de valeur que si le sujet a par ailleurs les droits qu'on lui destine.

## Questions de réflexion

1. bob (ops) ne peut pas `get secrets`, mais il peut `patch deployments` dans `campus`. Comment pourrait-il quand même obtenir le mot de passe PostgreSQL, et comment le modèle devrait-il en tenir compte ?
2. Le chiffrement au repos est actif, pourtant `kubectl get secret` affiche toujours le mot de passe. Contre quels scénarios d'attaque précis ce chiffrement protège-t-il, et contre lesquels ne fait-il rien ?
3. Quand choisirais-tu de garder un namespace en `warn` plutôt qu'en `enforce`, et quel risque prends-tu pendant cette période ?
4. Tes NetworkPolicies filtrent par labels de pods. Qui, dans ton modèle RBAC, peut modifier ces labels, et que pourrait-il en faire ?
5. Ton modèle donne au pipeline `patch deployments` en production. Que pourrait faire un attaquant qui vole son jeton, et quelles couches de ton modèle (PSA, Gatekeeper, NetworkPolicies) le limiteraient encore ?
6. Un éditeur fournit un chart dont un DaemonSet exige `privileged: true`. Quelle démarche suis-tu avant de l'accepter dans le cluster ?

## Critères de validation

- [ ] `kubectl -n gatekeeper-system get deploy gatekeeper-controller-manager` → `1/1` ; `helm list -n gatekeeper-system` affiche la version de chart `3.17.1`.
- [ ] `kubectl create deployment demo-latest -n campus --image=nginxinc/nginx-unprivileged:latest` est rejeté par `[campus-image-tag]`, et `/tmp/pod-presse.yaml` d'origine par `[campus-resources]`.
- [ ] Le `/tmp/pod-presse.yaml` corrigé passe `kubectl apply --dry-run=server`, et campus-app redémarre sans rejet (`campus_pf` → `frontend: 200  api: 200`).
- [ ] Le tableau M1 à M5 est rempli : chaque mouvement est bloqué et la couche responsable est identifiée.
- [ ] Avant l'exercice 4, `verifier-modele.sh` affiche `0 OK, 14 KO` ; après, `14 OK, 0 KO`.
- [ ] `~/campus-app/securite/MODELE-RBAC-NETPOL.md` est complété (sections 0 à 7, aucun `______` ni case vide) et `kubectl apply --dry-run=server -f ~/campus-app/securite/modele/` passe sans erreur.
- [ ] Tu sais expliquer, pour au moins un sujet RBAC et un flux, la ligne `✗` que tu as corrigée et pourquoi elle était fausse.
