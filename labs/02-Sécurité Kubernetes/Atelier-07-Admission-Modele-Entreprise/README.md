# Atelier 07 — Contrôle d'admission et modèle RBAC / Network Policies d'entreprise

> **Module Dawan : 3 — Renforcer la sécurité d'un cluster Kubernetes** · **Objectifs visés : 1 et 2** · **Jour 2** · **Durée : ≈ 65 min** · 🎯 **Atelier fil rouge du Module 3**

## Objectifs pédagogiques

- Tu sauras **installer** un contrôleur d'admission (OPA Gatekeeper, version épinglée) et **expliquer** sa place dans la chaîne authentification → autorisation → admission.
- Tu sauras **écrire et activer** des règles d'admission maison (pas de `latest`, `requests`/`limits` obligatoires) et constater les rejets.
- Tu sauras **inventorier** les violations existantes en mode audit (`dryrun`) avant de bloquer, et documenter les exceptions.
- Tu sauras **vérifier** la défense en profondeur de campus-app en rejouant la compromission du frontend.
- Tu sauras **proposer** un modèle de RBAC et de Network Policies pour un cluster d'entreprise, justifié et traduit en manifests validés (`MODELE-RBAC-NETPOL.md`).

**La règle : aucune identité, aucun flux et aucun pod n'existe dans le cluster sans avoir été explicitement autorisé ; tout le reste est refusé par défaut.**

## Contexte métier

À l'atelier 06, tu as imposé le profil Pod Security `restricted` au namespace `campus`, durci les `securityContext` des trois composants et cloisonné le réseau avec six NetworkPolicies. Il reste un angle mort : PSA applique des profils **normalisés**, mais rien n'empêche un développeur pressé de déployer une image `latest` jamais analysée, ou un pod sans `limits` capable d'affamer un nœud. Tu ajoutes ici **tes** règles d'admission avec Gatekeeper.

Puis tu changes d'échelle : l'Université Horizon veut héberger sur **un seul cluster** le développement, la production, la supervision et l'Ingress Controller, pour plusieurs équipes. Ton livrable, attendu par le programme, est le **modèle d'accès et de flux** de ce cluster d'entreprise.

---

## Étape 0 — Préparer l'environnement (≈ 5 min)

Cet atelier est **indépendant** : son dossier `scripts/starter/` recrée exactement son point de départ (l'état de fin de l'atelier 06), que tu aies fait les ateliers 05 et 06 ou non. Il se pilote depuis ta **machine de lab** (`bootstrap`).

| Fichier | Contenu |
| :--- | :--- |
| `scripts/starter/01-installer-prerequis.sh` | Vérifie `kubectl`, `helm` (Gatekeeper s'installe par son chart), `curl`, l'accès au cluster et Traefik ; installe `jq` et `openssl` s'ils manquent. |
| `scripts/starter/02-preparer-environnement.sh` | Vérifie Calico ; supprime les restes d'un passage précédent (contraintes Gatekeeper, namespaces et rôles du modèle, `/tmp/pod-presse.yaml`) ; repart d'un namespace `campus` **vierge** ; installe dans `~/campus-app` le chart d'origine complété des fichiers ci-dessous (en **sauvegardant** ton travail existant dans `~/campus-app.sauvegarde-<date>`) ; génère le mot de passe de la base hors Git ; crée `campus` en Pod Security `restricted`, les identités et les rôles, déploie la release `campus`, applique les NetworkPolicies et vérifie le tout. Gatekeeper n'est **pas** installé : c'est l'objet de l'exercice 1. |
| `scripts/starter/env.sh` | À **sourcer** : définit `NODE_IP` et les fonctions `campus_pf` (accès par `port-forward`, accès de secours) et `campus_ingress` (accès par l'Ingress Controller, NodePort 30080, hôte `campus.local`). |
| `scripts/starter/fichiers/campus-chart/templates/backend.yaml`, `frontend.yaml`, `postgres.yaml` | Les templates **paramétrables** du chart (ServiceAccount, `securityContext`, volumes `emptyDir` en écriture, `PGDATA` en sous-dossier). |
| `scripts/starter/fichiers/campus-chart/values-securise.yaml` | La surcouche de valeurs **complète** : Ingress activé sans route directe vers le backend (`backendDirect: false`), ServiceAccounts dédiés et `securityContext` conformes à `restricted` pour les 3 composants, aucun secret. |
| `scripts/starter/fichiers/securite/serviceaccounts.yaml` | Les 3 ServiceAccounts dédiés, `automountServiceAccountToken: false`. |
| `scripts/starter/fichiers/securite/rbac-equipes.yaml` | Les rôles `campus-dev-lecture` et `campus-ops` et leurs `RoleBinding`. |
| `scripts/starter/fichiers/securite/netpol-campus.yaml` | Les 6 NetworkPolicies de `campus` (refus par défaut, DNS, 3 flux déclarés des deux côtés). |

Le mot de passe de la base n'est **pas** dans le starter : le script le génère dans `~/campus-app/securite/acces/db-password`, hors Git (il garde celui qui existe déjà). Le chiffrement etcd de l'atelier 05 n'est pas nécessaire ici.

Place-toi dans le dossier de l'atelier (dans le clone du dépôt de formation, `~/formation`), lance les deux scripts, puis charge les fonctions :

```bash
cd ~/formation/"labs/02-Sécurité Kubernetes/Atelier-07-Admission-Modele-Entreprise"
bash scripts/starter/01-installer-prerequis.sh
bash scripts/starter/02-preparer-environnement.sh
source scripts/starter/env.sh
campus_pf
campus_ingress
```

> Résultat attendu : le second script affiche les six labels `pod-security.kubernetes.io/…` (`enforce`, `warn`, `audit` à `restricted`, versions `v1.30`), 6 NetworkPolicies (`default-deny-all`, `allow-dns-egress`, `frontend`, `backend-ingress`, `backend-egress`, `postgres-ingress`), les UID `101`, `10001` et `70`, puis `==> Environnement prêt pour l'atelier 07`. Ensuite : `frontend: 200  api: 200` et `ingress /: 200  ingress /api: 200` : depuis l'atelier 06 (`ingress.backendDirect: false`), tout le trafic de l'Ingress passe par le frontend, seul composant ouvert à Traefik.

> **⚠️ Dans chaque nouveau terminal**, recharge les fonctions : `source ~/formation/"labs/02-Sécurité Kubernetes/Atelier-07-Admission-Modele-Entreprise/scripts/starter/env.sh"`.

<details>
<summary><strong>💡 Indice : <code>cd</code> échoue (dossier introuvable)</strong></summary>

Le dépôt de formation a été cloné ailleurs que dans `~/formation`. Retrouve-le : `find ~ -maxdepth 3 -type d -name campus-app -not -path "*/campus-app/*"` affiche `<racine du clone>/campus-app` (ignore ta copie `~/campus-app`). Remplace `~/formation` par cette racine dans la commande `cd`. Les scripts, eux, se localisent tout seuls.

</details>

**Pendant le déploiement** (2 à 5 min), relis `~/campus-app/campus-chart/values.yaml` : repère les tags d'images utilisés et les `resources` de chaque composant. Ce sont précisément les deux points que tes règles Gatekeeper vont contrôler.

<details>
<summary><strong>Repartir de zéro</strong></summary>

Pour recommencer cet atelier depuis le début, désinstalle Gatekeeper si tu veux aussi refaire l'exercice 1 étape 1, puis relance le script de préparation (il supprime les contraintes, les namespaces et rôles du modèle, et recrée `campus`) :

```bash
helm uninstall gatekeeper -n gatekeeper-system 2>/dev/null || true
kubectl get crd -o name | grep -E 'gatekeeper\.sh' | xargs -r kubectl delete
kubectl delete namespace gatekeeper-system --ignore-not-found
bash scripts/starter/02-preparer-environnement.sh
```

Ton dossier `~/campus-app/securite/modele/` et `MODELE-RBAC-NETPOL.md` ne sont pas supprimés : ce sont tes livrables (ils sont de toute façon copiés dans la sauvegarde si le script remplace des fichiers).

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

> **💡 Pourquoi viser aussi les Deployments ?** Si seule la ressource `Pod` est contrôlée, `kubectl apply` d'un Deployment non conforme **réussit**, puis c'est le ReplicaSet qui échoue en silence (comme lors du passage en `enforce` à l'atelier 06, exercice 1, étape 3). Contrôler le Deployment renvoie l'erreur directement à l'auteur.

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

## Exercice 3 — Rejouer la compromission et rédiger le modèle (≈ 20 min)

> **Ce que tu vas comprendre :** aucune couche n'est suffisante seule ; un modèle d'entreprise se construit en justifiant chaque droit et chaque flux ouvert, en se demandant « que se passe-t-il si ce sujet est compromis ? ».

L'Université Horizon veut héberger sur **un seul cluster** l'environnement de développement (`campus-dev`) et la production (`campus-prod`) du portail, la supervision (`monitoring`, Prometheus collecte `/actuator/prometheus` sur le backend, port 8080) et l'Ingress Controller (Traefik, namespace `traefik`). Plusieurs équipes y travaillent : développeurs (`campus-devs`), exploitation (`campus-ops`), équipe sécurité qui audite (`securite-audit`), et un pipeline CI/CD qui déploie. Ton livrable est le **modèle** d'accès et de flux de ce cluster, justifié et en partie traduit en manifests validés.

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

Remplis ce tableau dans ton livrable (étape 2) :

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

### Étape 2 — Rédiger le modèle RBAC et Network Policies

**Objectif :** produire `~/campus-app/securite/MODELE-RBAC-NETPOL.md`, où chaque droit et chaque flux ouverts sont justifiés.

Crée le gabarit, puis complète-le (une ligne d'exemple est fournie dans chaque tableau) :

```bash
cat > ~/campus-app/securite/MODELE-RBAC-NETPOL.md <<'EOF'
# Modèle RBAC et Network Policies — cluster Université Horizon

Auteur : ______  Date : ______

## 0. Vérification sur campus (atelier 07, exercice 3, étape 1)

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

| Namespace | Rôle | PSA enforce / warn | ResourceQuota / LimitRange | Default-deny réseau |
| :--- | :--- | :--- | :--- | :--- |
| campus-prod | Production du portail | restricted / restricted | oui / oui | oui |
| campus-dev | | | | |
| monitoring | | | | |
| traefik | | | | |

## 3. Matrice RBAC (humains et pipeline)

Règle : verbes et ressources explicites, pas de joker `*`, pas de cluster-admin pour un usage courant.

| Sujet (Group / SA) | Namespace(s) | Ressources | Verbes | Role ou ClusterRole + binding | Justification |
| :--- | :--- | :--- | :--- | :--- | :--- |
| Group campus-devs | campus-dev | pods, pods/log, deployments, services, configmaps | get, list, watch, create, update, patch, delete | Role campus-dev-edition + RoleBinding | Les développeurs itèrent en dev ; pas de Secrets ni d'exec |
| Group campus-devs | campus-prod | | | | |
| Group campus-ops | campus-prod | | | | |
| Group securite-audit | tous | | | | |
| SA ci-deployer (CI/CD) | campus-dev, campus-prod | | | | |

Droits explicitement interdits à tous les sujets non administrateurs, et pourquoi :
- `secrets` en lecture en production : ______
- `pods/exec` en production : ______
- verbes `escalate`, `bind`, `impersonate` : ______
- `create pods` / `patch deployments` (lecture indirecte des Secrets) : ______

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
| tous les pods | kube-system / kube-dns | | | |
| campus-dev / * | campus-prod / * | | | |

## 6. Contrôles d'admission

| Règle | Mécanisme (PSA, Gatekeeper) | Namespaces | Mode (warn, dryrun, deny) | Exceptions documentées |
| :--- | :--- | :--- | :--- | :--- |
| Pas de tag latest | Gatekeeper K8sCampusImageTag | | | |
| requests/limits obligatoires | | | | |
| Pas de pod privilégié | | | | |

## 7. Vérification du modèle

Commandes kubectl auth can-i et tests de flux qui prouvent le modèle (au moins 6) :
- ______
EOF
```

> **💡 Conseils de rédaction :** pour chaque ligne, demande-toi « que se passe-t-il si ce sujet est compromis ? ». Un droit que tu ne sais pas justifier en une phrase est probablement de trop. Pense au piège de la **lecture indirecte** : qui peut créer un pod ou modifier un Deployment peut y monter n'importe quel Secret du namespace.

> **❓ À toi de répondre**
> 1. Pour chacun des mouvements M1 à M5, quelle couche (RBAC/ServiceAccount, PSA, `securityContext`, NetworkPolicy, Gatekeeper) l'a bloqué ? Lequel serait encore bloqué si les NetworkPolicies disparaissaient ?
> 2. Quels droits RBAC donnerais-tu au ServiceAccount d'un pipeline CI/CD qui déploie campus-app en production avec Helm, sachant que Helm stocke ses releases dans des Secrets ?

<details>
<summary><strong>💡 Indice : M5 n'est pas rejeté, ou par une autre règle que prévu</strong></summary>

`kubectl run … --overrides` crée un **Pod** : il passe donc par PSA (`restricted` interdit `hostPID`) **et** par Gatekeeper (le pod n'a ni `requests` ni `limits`). Le message d'erreur peut citer l'un, l'autre, ou les deux selon l'ordre d'évaluation. Note dans ton tableau la couche que **tu** as observée, et indique l'autre comme seconde barrière.

</details>

---

## Exercice 4 — Traduire le modèle en manifests et le valider (≈ 15 min)

> **Ce que tu vas comprendre :** un modèle ne vaut que s'il est appliqué et prouvé : chaque ligne de ta matrice doit devenir un manifest qui passe `--dry-run=server`, puis un test `auth can-i` ou de flux.

### Étape 1 — Traduire le modèle en manifests et le valider

**Objectif :** écrire une partie du modèle en manifests, les valider en `--dry-run=server`, puis prouver leur effet.

Crée les namespaces du modèle (étiquetés pour le nettoyage) :

```bash
mkdir -p ~/campus-app/securite/modele && cd ~/campus-app/securite/modele
cat > 00-namespaces.yaml <<'EOF'
apiVersion: v1
kind: Namespace
metadata:
  name: campus-dev
  labels:
    cree-par: securite-kubernetes
    pod-security.kubernetes.io/enforce: ________        # dev : quel niveau bloquant minimal ?
    pod-security.kubernetes.io/enforce-version: v1.30
    pod-security.kubernetes.io/warn: restricted         # avertir dès le dev de ce qui sera refusé en prod
    pod-security.kubernetes.io/warn-version: v1.30
---
apiVersion: v1
kind: Namespace
metadata:
  name: campus-prod
  labels:
    cree-par: securite-kubernetes
    pod-security.kubernetes.io/enforce: ________
    pod-security.kubernetes.io/enforce-version: v1.30
EOF
nano 00-namespaces.yaml
kubectl apply --dry-run=server -f 00-namespaces.yaml && kubectl apply -f 00-namespaces.yaml
```

Complète le RBAC (développeurs en lecture seule en production, équipe sécurité en lecture seule sur tout le cluster, **sans Secrets**) :

```bash
cat > 10-rbac.yaml <<'EOF'
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: campus-dev-lecture-prod
  namespace: campus-prod
rules:
  - apiGroups: [""]
    resources: ["pods", "pods/log", "services", "events"]
    verbs: [________]
  - apiGroups: ["apps"]
    resources: ["deployments"]
    verbs: [________]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: campus-dev-lecture-prod
  namespace: campus-prod
subjects:
  - kind: Group
    name: ________
    apiGroup: rbac.authorization.k8s.io
roleRef:
  kind: Role
  name: campus-dev-lecture-prod
  apiGroup: rbac.authorization.k8s.io
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: securite-audit-lecture
  labels:
    cree-par: securite-kubernetes
rules:
  - apiGroups: ["", "apps", "networking.k8s.io", "rbac.authorization.k8s.io"]
    resources: [________]          # ce qu'un auditeur doit voir… et surtout pas "secrets"
    verbs: ["get", "list", "watch"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ________                     # lier pour tout le cluster
metadata:
  name: securite-audit-lecture
  labels:
    cree-par: securite-kubernetes
subjects:
  - kind: Group
    name: securite-audit
    apiGroup: rbac.authorization.k8s.io
roleRef:
  kind: ClusterRole
  name: securite-audit-lecture
  apiGroup: rbac.authorization.k8s.io
EOF
nano 10-rbac.yaml
```

Complète les flux de production : refus par défaut, DNS, et la collecte Prometheus vers le backend (les pods Prometheus de `kube-prometheus-stack` portent le label `app.kubernetes.io/name: prometheus`) :

```bash
cat > 20-netpol-prod.yaml <<'EOF'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: default-deny-all
  namespace: campus-prod
spec:
  podSelector: {}
  policyTypes: [________]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-dns-egress
  namespace: campus-prod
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
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: backend-depuis-prometheus
  namespace: campus-prod
spec:
  podSelector:
    matchLabels:
      app.kubernetes.io/name: ________
  policyTypes: ["Ingress"]
  ingress:
    - from:
        - namespaceSelector:
            matchLabels:
              kubernetes.io/metadata.name: ________
          podSelector:                    # même élément que namespaceSelector : ET
            matchLabels:
              app.kubernetes.io/name: ________
      ports:
        - protocol: TCP
          port: ____
EOF
nano 20-netpol-prod.yaml
```

Ajoute au moins **une** NetworkPolicy de ton choix tirée de ta matrice des flux (par exemple Ingress Controller → frontend), dans `30-netpol-prod-complement.yaml`. Puis valide l'ensemble côté serveur, applique et prouve le modèle :

```bash
kubectl apply --dry-run=server -f ~/campus-app/securite/modele/
kubectl apply -f ~/campus-app/securite/modele/

AUDIT="--as=carol --as-group=securite-audit"; DEV="--as=alice --as-group=campus-devs"
echo "alice  list pods campus-prod      : $(kubectl auth can-i list pods -n campus-prod $DEV)"
echo "alice  delete pods campus-prod    : $(kubectl auth can-i delete pods -n campus-prod $DEV)"
echo "alice  get secrets campus-prod    : $(kubectl auth can-i get secrets -n campus-prod $DEV)"
echo "carol  list pods (tout le cluster): $(kubectl auth can-i list pods -A $AUDIT)"
echo "carol  get secrets (cluster)      : $(kubectl auth can-i get secrets -A $AUDIT)"
kubectl get networkpolicy -n campus-prod
kubectl run evasion -n campus-prod --image=alpine:3.20 --overrides='{"spec":{"hostPID":true}}' -- sleep 60 2>&1 | tail -1
```

> Résultats attendus : `kubectl apply --dry-run=server` sans erreur ; alice `yes` / `no` / `no` ; carol `yes` / `no` ; les NetworkPolicies listées ; le pod `hostPID` rejeté par PSA dans `campus-prod`.

> **❓ À toi de répondre**
> 1. carol peut lister et lire les pods de tout le cluster, sans `get secrets`. Peut-elle quand même voir un mot de passe ? Pense aux variables d'environnement déclarées en clair dans un manifest.
> 2. Quel niveau PSA as-tu choisi pour `campus-dev` ? Qu'est-ce qu'un développeur pourra y déployer qui serait refusé en production, et pourquoi est-ce acceptable ?

Étends enfin les deux contraintes Gatekeeper des exercices 1 et 2 aux nouveaux namespaces (champ `match.namespaces` de `~/campus-app/securite/gatekeeper-constraints.yaml`), réapplique, et note dans la section 6 du modèle le mode choisi pour `campus-dev` et `campus-prod`.

```bash
cd ~
```

<details>
<summary><strong>💡 Indice : le `--dry-run=server` du dossier `modele/` échoue sur un namespace introuvable</strong></summary>

En `--dry-run=server`, les namespaces de `00-namespaces.yaml` ne sont pas réellement créés : les Roles et NetworkPolicies de `campus-prod` échouent alors avec `namespaces "campus-prod" not found`. C'est pourquoi `00-namespaces.yaml` est appliqué **pour de vrai** au tout début de l'étape. Vérifie qu'il l'a bien été : `kubectl get ns campus-dev campus-prod`.

</details>

<details>
<summary><strong>💡 Indice : quels niveaux PSA pour `campus-dev` et `campus-prod` ?</strong></summary>

Les trois profils, du plus permissif au plus strict : `privileged`, `baseline`, `restricted`. En dev, on bloque au minimum les évasions connues (`hostPID`, `privileged`, `hostPath`…) tout en avertissant de ce qui sera refusé en production ; en production, on impose le même profil que celui de `campus`.

</details>

**Livrable attendu** (évalué par le formateur) : `MODELE-RBAC-NETPOL.md` complété (sections 0 à 7, chaque ouverture justifiée) et le dossier `~/campus-app/securite/modele/` dont les manifests passent `kubectl apply --dry-run=server`.

> **❓ À toi de répondre**
> 1. Pourquoi lier `securite-audit-lecture` par un `ClusterRoleBinding` plutôt que par un `RoleBinding` dans chaque namespace ? Quel risque cela fait-il porter si la liste de ressources est mal écrite ?
> 2. Un éditeur fournit un chart dont un DaemonSet exige `privileged: true`. Quelle démarche suis-tu avant de l'accepter dans le cluster ?

---

## Et pour l'atelier suivant ?

Le Module 3 se termine ici. Les ateliers suivants (08 : analyse statique des manifests, du chart Helm et du Terraform ; 11 : cloisonnement pour contenir une compromission) repartent chacun de **leur propre starter** (`scripts/starter/`), qui recrée l'état durci dont ils ont besoin. Tu peux garder ton travail en place : leurs scripts le sauvegardent dans `~/campus-app.sauvegarde-<date>` avant de recréer leur point de départ.

Garde dans tous les cas `~/campus-app/securite/` (modèle, manifests, `values-securise.yaml`) : c'est ton livrable.

## Nettoyage

Supprime au moins les fichiers temporaires de démonstration :

```bash
rm -f /tmp/pod-presse.yaml
```

<details>
<summary><strong>Nettoyage complet des ateliers 05 à 07 (si tu t'arrêtes ici ou si le formateur le demande)</strong></summary>

Supprime ce que les ateliers 05 à 07 ont créé. Le chiffrement des Secrets au repos est **conservé** : c'est un durcissement utile aux autres ateliers et sans effet sur eux.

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

Bilan des ateliers 05 à 07 (Module 3) :

| Atelier / exercice | Faille constatée sur campus-app | Remédiation | Preuve |
| :--- | :--- | :--- | :--- |
| 05, ex. 1-2 | Token monté dans chaque pod ; Secret en clair dans etcd ; kubeconfig administrateur valable un an | Chiffrement `secretbox` au repos ; constat des protections kubelet / etcd / anonyme | En-tête `k8s:enc:secretbox:v1:key1` dans etcd |
| 05, ex. 3-4 | `RoleBinding` `edit` sur `default` : vol du mot de passe ; mot de passe dans `values.yaml` | ServiceAccounts dédiés sans token ; rôles d'équipe ; certificat nominatif 8 h ; mot de passe aléatoire hors Git | Token volé → `401` ; `auth can-i` conformes |
| 06, ex. 1-2 | Backend root ; un pod `hostPID` + `hostPath` lit le nœud | PSA `restricted` (warn → enforce) ; `securityContext` complet sur les 3 composants | Pods en UID 101 / 10001 / 70, `CapEff` nul, `Read-only file system` |
| 06, ex. 3 | Réseau plat : frontend → base, tout pod → Actuator, sortie Internet | Default-deny + DNS + 3 flux déclarés des deux côtés | Matrice de 9 tests, dont l'accès par l'Ingress Controller |
| 07, ex. 1-2 | Rien n'empêche `latest` ni un pod sans limites | Gatekeeper : 2 contraintes `deny`, 1 audit `dryrun` | Rejets `validation.gatekeeper.sh` |
| 07, ex. 3-4 | Un cluster partagé sans modèle d'accès | Modèle RBAC × flux justifié, manifests validés | `MODELE-RBAC-NETPOL.md`, `--dry-run=server` |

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
- Un modèle d'entreprise justifie chaque droit et chaque flux ouvert, se méfie de la lecture indirecte des Secrets (`create pods`, `patch deployments`), et se prouve par `auth can-i` et des tests de flux.

## Questions de réflexion

1. bob (ops) ne peut pas `get secrets`, mais il peut `patch deployments` dans `campus`. Comment pourrait-il quand même obtenir le mot de passe PostgreSQL, et comment le modèle devrait-il en tenir compte ?
2. Le chiffrement au repos est actif, pourtant `kubectl get secret` affiche toujours le mot de passe. Contre quels scénarios d'attaque précis ce chiffrement protège-t-il, et contre lesquels ne fait-il rien ?
3. Quand choisirais-tu de garder un namespace en `warn` plutôt qu'en `enforce`, et quel risque prends-tu pendant cette période ?
4. Tes NetworkPolicies filtrent par labels de pods. Qui, dans ton modèle RBAC, peut modifier ces labels, et que pourrait-il en faire ?
5. Quels droits RBAC donnerais-tu au ServiceAccount d'un pipeline CI/CD qui déploie campus-app en production avec Helm, sachant que Helm stocke ses releases dans des Secrets ?
6. Un éditeur fournit un chart dont un DaemonSet exige `privileged: true`. Quelle démarche suis-tu avant de l'accepter dans le cluster ?

## Critères de validation

- [ ] `kubectl -n gatekeeper-system get deploy gatekeeper-controller-manager` → `1/1` ; `helm list -n gatekeeper-system` affiche la version de chart `3.17.1`.
- [ ] `kubectl create deployment demo-latest -n campus --image=nginxinc/nginx-unprivileged:latest` est rejeté par `[campus-image-tag]`, et `/tmp/pod-presse.yaml` d'origine par `[campus-resources]`.
- [ ] Le `/tmp/pod-presse.yaml` corrigé passe `kubectl apply --dry-run=server`, et campus-app redémarre sans rejet (`campus_pf` → `frontend: 200  api: 200`).
- [ ] Le tableau M1 à M5 est rempli : chaque mouvement est bloqué et la couche responsable est identifiée.
- [ ] `~/campus-app/securite/MODELE-RBAC-NETPOL.md` est complété (sections 0 à 7) et `kubectl apply --dry-run=server -f ~/campus-app/securite/modele/` passe sans erreur.
- [ ] alice `yes` / `no` / `no` et carol `yes` / `no` aux tests `auth can-i` de l'exercice 4 ; le pod `hostPID` est rejeté dans `campus-prod`.
