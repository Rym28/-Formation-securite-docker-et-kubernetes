# Atelier 11 — Cloisonner pour contenir une compromission

> **Module Dawan : 5 — Limiter l'impact d'une compromission et améliorer en continu** · **Objectifs visés : 2 et 4** · **Jour 3** · **Durée : ≈ 55 min**

## Objectifs pédagogiques

- Tu sauras **simuler** la compromission d'un pod applicatif avec des tests inoffensifs et **mesurer** son rayon d'impact.
- Tu sauras **poser** les garde-fous d'un namespace (Pod Security Admission, ResourceQuota, LimitRange, ServiceAccount `default` neutralisé) et **prouver** qu'ils bornent un abus de ressources.
- Tu sauras **réappliquer** le durcissement des workloads et le cloisonnement réseau du Module 3 en expliquant quel risque chaque réglage contient.
- Tu sauras **rendre** l'application résistante à la perte d'un nœud (réplicas répartis, PodDisruptionBudgets).
- Tu sauras **comparer** le rayon d'impact avant et après, et **nommer** le risque résiduel.

**La règle : concevoir pour la compromission, pas seulement contre elle. Un pod compromis doit rester un incident local.**

---

## Contexte métier

Un matin, une faille de désérialisation est publiée pour une bibliothèque Java : un attaquant obtient un shell dans un pod `campus-backend`. Dans le Campus Summer Portal tel qu'il est livré, ce shell tourne en **root**, lit le mot de passe PostgreSQL dans ses variables d'environnement, possède un token d'API Kubernetes et peut joindre **n'importe quel pod du cluster**, l'API server et Internet. La compromission d'un seul conteneur devient celle de toute la plateforme.

On ne peut pas garantir qu'aucun pod ne sera jamais compromis. On peut en revanche décider **jusqu'où** l'attaquant ira. Aux ateliers 05 à 07, tu as durci les workloads (ServiceAccounts sans token, `securityContext`) et cloisonné le réseau ; à l'atelier 10, tu as défini ta chaîne de contrôle. Il reste à **mesurer** ce que ce durcissement change face à une compromission réelle, et à ajouter ce qui manque pour qu'un incident reste local : des plafonds au namespace et une disponibilité qui survit à la perte d'un nœud.

### Le fil rouge — Campus Summer Portal

Le navigateur appelle le **frontend NGINX** (`nginx-unprivileged`, port 8080), qui relaie `/api/*` et `/actuator/*` vers le **backend Spring Boot** (port 8080 : `/api/dashboard`, `/api/internships`, `/api/applications`, `/actuator/health`, `/actuator/prometheus`), qui lit et écrit dans **PostgreSQL** (port 5432).

| Composant | Image (chart) | Port | Ce que les ateliers 11 à 13 en font |
| :--- | :--- | :--- | :--- |
| Frontend | `regaieg/campus:frontend-1.0.0` | 8080 | Point d'entrée ; durci et répliqué (3) |
| Backend | `regaieg/campus:backend-1.0.0` | 8080 | **Pod compromis** de cet atelier ; durci, répliqué (3), épinglé par digest à l'atelier 12 |
| Base de données | `postgres:16-alpine` | 5432 | Montée de version à l'atelier 12 ; révèle le risque `emptyDir` |
| pgAdmin (compose) | `dpage/pgadmin4:latest` | 5050 | Audité dans le plan final (atelier 13) |
| Prometheus (compose) | `prom/prometheus:latest` | 9090 | Audité dans le plan final (atelier 13) |

Tout se passe dans le namespace **`campus`** du cluster kubeadm de la formation, à partir de ta copie de travail `~/campus-app`. Les ateliers 11, 12 et 13 rangent leurs fichiers dans `~/campus-app/securite/module5/` et leurs mesures dans `/tmp/module5/`.

---

## Étape 0 — Préparer l'environnement (≈ 10 min)

**Objectif :** partir d'un cluster propre et du chart d'origine, comme un audit le ferait sur l'environnement livré.

Cet atelier est **indépendant** : son dossier `scripts/starter/` recrée son point de départ, que tu aies fait ou non les ateliers précédents. Ce point de départ est l'application **telle que livrée**, pour mesurer la faille avant de la corriger.

| Fichier | Contenu |
| :--- | :--- |
| `scripts/starter/01-installer-prerequis.sh` | Vérifie les outils de base de bootstrap (`kubectl`, Helm, `curl`, `git`), installe `jq` et `openssl` s'ils manquent, et vérifie que l'Ingress Controller Traefik du cluster tourne. |
| `scripts/starter/02-preparer-environnement.sh` | Remet le chart de `~/campus-app` dans son état d'origine (ton travail est d'abord sauvegardé dans `~/campus-app.sauvegarde-<date>` ; ton `securite/RISQUES.md` de l'atelier 01 est conservé), crée `securite/module5/`, `securite/acces/` et `/tmp/module5/`, supprime les restes d'un passage précédent (release `campus`, namespaces `campus`, `autre-equipe` et `audit`), remet en service tout nœud cordonné et passe d'éventuelles contraintes Gatekeeper en `dryrun` (le chart d'origine tourne en root). Il se termine par une vérification du cluster. |
| `scripts/starter/env.sh` | À **sourcer** : définit `FORMATION` (racine du dépôt), `ST` (dossier `fichiers/` du starter) et `INGRESS` (adresse de l'Ingress Controller, port 30080 d'un nœud). |
| `scripts/starter/fichiers/` | État de fin du Module 3 que tu reprends à l'exercice 3 : `campus-chart/` (templates paramétrables, `values-securise.yaml`) et `securite/` (ServiceAccounts, NetworkPolicies). |

**Environnement :** l'instance `bootstrap` (Docker, `kubectl`, Helm, `git`, `curl` déjà installés) et le cluster kubeadm **1 control plane + 2 workers avec Calico et l'Ingress Controller Traefik** (namespace `traefik`) créé à l'[atelier 00](../../00-Installation-Cluster/README.md).

> **⚠️ Le CNI doit appliquer les NetworkPolicies.** Calico le fait. Avec un autre CNI comme Flannel, les NetworkPolicies de l'exercice 3 seront **acceptées mais ignorées** : l'exercice semblera réussi alors que rien n'est filtré. Utilise le cluster de l'atelier 00.

Place-toi dans le dossier de l'atelier, lance les deux scripts, puis charge les variables de l'atelier :

```bash
cd ~/formation/labs/04-Limiter-Impact-Compromission-Amelioration-Continue/Atelier-11-Contenir-Compromission
bash scripts/starter/01-installer-prerequis.sh
bash scripts/starter/02-preparer-environnement.sh
source scripts/starter/env.sh
```

Résultat attendu : `==> Environnement prêt pour l'atelier 11`, précédé de `nœuds Ready : 3 (attendu : 3) ; cordonnés : 0 ; pods calico-node Running : 3` ; `source` affiche `FORMATION`, `INGRESS` et `ST`.

> **💡 Nouveau terminal ?** Les variables `ST` et `INGRESS` n'existent que dans le terminal où tu as sourcé `env.sh`. Dans un autre terminal, relance la commande `source` affichée par `env.sh` (chemin absolu).

**Pendant que le second script supprime d'éventuels namespaces** (jusqu'à 2 minutes), ouvre `scripts/starter/fichiers/securite/netpol-campus.yaml` et repère, sans l'appliquer, les flux qu'il autorise : tu les retrouveras à l'exercice 3.

<details>
<summary><strong>💡 Indice : le dépôt de formation n'est pas dans <code>~/formation</code></strong></summary>

Les scripts se repèrent eux-mêmes : seul le `cd` change. Retrouve le dossier de l'atelier avec `find ~ -maxdepth 6 -type d -name "Atelier-11-Contenir-Compromission" 2>/dev/null`, puis place-toi dedans.

</details>

<details>
<summary><strong>Repartir de zéro</strong></summary>

Supprime tout ce que l'atelier a créé dans le cluster, puis relance le script de préparation (il sauvegarde ta copie avant de remettre le chart d'origine) :

```bash
pkill -f "port-forward -n campus svc/campus-frontend" 2>/dev/null
helm uninstall campus -n campus 2>/dev/null
kubectl delete namespace campus autre-equipe audit --ignore-not-found
rm -rf /tmp/module5
bash scripts/starter/02-preparer-environnement.sh
source scripts/starter/env.sh
```

Si ta copie `~/campus-app` est dans un état incertain, mets-la de côté avant de relancer le script, qui en recrée une neuve ; récupère ensuite ton `RISQUES.md` :

```bash
mv ~/campus-app ~/campus-app.sauvegarde-$(date +%Y%m%d-%H%M)
bash scripts/starter/02-preparer-environnement.sh
cp ~/campus-app.sauvegarde-*/securite/RISQUES.md ~/campus-app/securite/ 2>/dev/null || true
```

</details>

---

## Exercice 1 — Mesurer le rayon d'impact de l'application livrée (≈ 15 min)

> **Ce que tu vas comprendre :** un namespace n'est qu'un classement. Sans cloisonnement, un pod compromis voit tout le cluster, l'API server et Internet.

### Étape 1 — Déployer campus-app tel que livré

**Objectif :** disposer de l'environnement d'origine, avant tout durcissement.

```bash
helm install campus ~/campus-app/campus-chart -n campus --create-namespace
kubectl rollout status deployment/campus-backend -n campus --timeout=240s
kubectl get pods -n campus -o wide
kubectl get ingress -n campus
```

Le chart crée un Ingress (classe `traefik`, hôte `campus.local`) : c'est le chemin des utilisateurs, à travers l'Ingress Controller Traefik du cluster, joignable sur le port **30080** de chaque nœud. Vérifie-le (la variable `INGRESS` vient de `env.sh`) :

```bash
curl -s -o /dev/null -w "Portail par l'Ingress : HTTP %{http_code}\n" -H "Host: campus.local" $INGRESS/
curl -s -o /dev/null -w "API par l'Ingress     : HTTP %{http_code}\n" -H "Host: campus.local" $INGRESS/api/dashboard
```

Résultat attendu : deux `HTTP 200`.

<details>
<summary><strong>💡 Indice : <code>HTTP 404</code> ou <code>HTTP 000</code></strong></summary>

- `404` : l'en-tête `Host: campus.local` manque, ou l'Ingress n'est pas créé (`kubectl get ingress -n campus`).
- `000` : la variable `INGRESS` est vide (`echo $INGRESS`) : source `env.sh` dans ce terminal. Si elle est remplie, vérifie le contrôleur : `kubectl get pods -n traefik -l app.kubernetes.io/name=traefik` doit montrer un pod `Running` ; sinon, relance la création du cluster (atelier 00).

</details>

Prépare aussi un petit script de port-forward : c'est ton **accès de secours** au portail, indépendant de l'Ingress (tu le relanceras à chaque redémarrage des pods frontend, ici et aux ateliers 12 et 13). Ouvre le portail par ce chemin :

```bash
cat > ~/campus-app/securite/module5/pf.sh << 'EOF'
#!/usr/bin/env bash
# (Re)lance le port-forward vers le frontend campus en arrière-plan
pkill -f "port-forward -n campus svc/campus-frontend" 2>/dev/null
nohup kubectl port-forward -n campus svc/campus-frontend 8080:8080 >/tmp/module5/pf.log 2>&1 &
sleep 3
curl -s -o /dev/null -w "Frontend : HTTP %{http_code}\n" http://localhost:8080/
EOF
bash ~/campus-app/securite/module5/pf.sh
curl -s http://localhost:8080/api/dashboard | jq .
```

Résultat attendu : `Frontend : HTTP 200` et un JSON de tableau de bord.

Déploie aussi l'application d'une **autre équipe**, dans un autre namespace, pour mesurer la propagation latérale :

```bash
kubectl create namespace autre-equipe
kubectl create deployment web -n autre-equipe --image=nginxinc/nginx-unprivileged:1.27-alpine
kubectl expose deployment web -n autre-equipe --port 8080
kubectl rollout status deployment/web -n autre-equipe
```

### Étape 2 — Simuler la compromission de campus-backend

**Objectif :** mesurer ce qu'un attaquant peut atteindre depuis un pod backend compromis.

Le script ci-dessous joue le rôle de l'attaquant **avec des tests inoffensifs** : il lit son identité, cherche le token du ServiceAccount, tente d'écrire dans le système de fichiers et ouvre de simples connexions TCP (aucune donnée n'est envoyée).

```bash
cat > ~/campus-app/securite/module5/rayon-impact.sh << 'EOF'
#!/usr/bin/env bash
# Ce qu'un attaquant peut faire depuis un pod campus-backend compromis (tests inoffensifs)
kubectl exec -n campus deploy/campus-backend -c backend -- bash -c '
echo "Identité              : $(id)"
if [ -d /var/run/secrets/kubernetes.io/serviceaccount ]; then t=PRÉSENT; else t=absent; fi
echo "Token ServiceAccount  : $t"
if touch /app/.test-ecriture 2>/dev/null; then w=POSSIBLE; rm -f /app/.test-ecriture; else w=refusée; fi
echo "Écriture dans /app    : $w"
echo "Mots de passe en env  : $(env | grep -c PASSWORD)"
echo "Connexions TCP sortantes :"
for cible in campus-postgres:5432 campus-frontend:8080 web.autre-equipe:8080 kubernetes.default:443 example.com:80; do
  if timeout 3 bash -c "</dev/tcp/${cible%:*}/${cible#*:}" 2>/dev/null; then r=OUVERT; else r=BLOQUÉ; fi
  printf "   %-26s %s\n" "$cible" "$r"
done'
EOF
bash ~/campus-app/securite/module5/rayon-impact.sh | tee /tmp/module5/rayon-avant.txt
```

Résultat attendu (état livré) :

```text
Identité              : uid=0(root) gid=0(root) groups=0(root)
Token ServiceAccount  : PRÉSENT
Écriture dans /app    : POSSIBLE
Mots de passe en env  : 1
Connexions TCP sortantes :
   campus-postgres:5432       OUVERT
   campus-frontend:8080       OUVERT
   web.autre-equipe:8080      OUVERT
   kubernetes.default:443     OUVERT
   example.com:80             OUVERT
```

Regarde aussi ce que le token permet aujourd'hui, et ce que vaut la séparation par namespace :

```bash
kubectl auth can-i --list -n campus --as=system:serviceaccount:campus:default | head -8
kubectl get networkpolicy -A
```

> **Pourquoi c'est grave :** le namespace `campus` n'est qu'un **classement**, pas une frontière : sans NetworkPolicy, `web.autre-equipe` est joignable. Le token donne aujourd'hui peu de droits, mais il suffit qu'un jour quelqu'un lie un rôle trop large au ServiceAccount `default` pour que l'attaquant pilote le cluster. Enfin, root dans le conteneur rapproche l'attaquant d'une évasion vers le nœud.

Note dans `/tmp/module5/rayon-avant.txt` tout ce qui est OUVERT sans raison métier : seul `campus-postgres:5432` est un flux légitime du backend.

> **❓ À toi de répondre**
> 1. Parmi les cinq connexions ouvertes, laquelle est un flux métier légitime ? Que permettrait chacune des quatre autres à l'attaquant ?
> 2. Lequel des risques de ton `RISQUES.md` (atelier 01) retrouves-tu ici, cette fois dans Kubernetes ?

Regarde enfin ce que l'Ingress expose à n'importe quel utilisateur :

```bash
grep -n "path:" ~/campus-app/campus-chart/templates/ingress.yaml
curl -s -H "Host: campus.local" $INGRESS/actuator/health | jq .
```

> **❓ À toi de répondre**
> 1. Quelles routes l'Ingress envoie-t-il **directement** au Service `campus-backend`, sans passer par le frontend ?
> 2. Que révèle `/actuator/health` à un visiteur anonyme, et en quoi cela aide-t-il un attaquant à préparer la suite ?

<details>
<summary><strong>💡 Indice : le script échoue avec <code>bash: not found</code> ou <code>container not found</code></strong></summary>

Le script entre dans le conteneur nommé `backend` du Deployment `campus-backend`. Vérifie que le déploiement est prêt (`kubectl rollout status deployment/campus-backend -n campus`) et que le nom du conteneur est bien `backend` : `kubectl get deploy campus-backend -n campus -o jsonpath='{.spec.template.spec.containers[*].name}'`.

</details>

---

## Exercice 2 — Poser les garde-fous du namespace (≈ 10 min)

> **Ce que tu vas comprendre :** certains plafonds relèvent de l'équipe plateforme, pas de l'application. Ils bornent l'incident même si l'équipe applicative redéploie en urgence un chart non durci.

### Étape 1 — Poser Pod Security Admission, quotas et LimitRange

**Objectif :** borner ce que le namespace `campus` peut consommer et ce qui peut y être admis.

Ces réglages relèvent de **l'équipe plateforme**, pas du chart de l'application : ils restent en place même si l'application est redéployée par une équipe pressée. Tu les ranges donc dans `~/campus-app/securite/module5/`.

1. Applique Pod Security Admission : `baseline` en **enforce** (bloque privileged, hostPID, hostNetwork, hostPath…), `restricted` en **warn** et **audit** pour voir ce qu'il reste à corriger sans casser l'application :

```bash
kubectl label namespace campus --overwrite \
  pod-security.kubernetes.io/enforce=baseline \
  pod-security.kubernetes.io/enforce-version=v1.30 \
  pod-security.kubernetes.io/warn=restricted \
  pod-security.kubernetes.io/audit=restricted
```

Résultat attendu : `namespace/campus labeled`, sans avertissement `existing pods … violate the new PodSecurity enforce level` (les pods actuels respectent `baseline`). Le niveau `restricted` en `warn` s'exprimera à chaque création ou modification de workload : tu le verras à l'exercice 3.

> **❓ À toi de répondre**
> 1. Pourquoi `baseline` en enforce et pas directement `restricted` ?
>    - A) Parce que `restricted` n'existe pas en version 1.30
>    - B) Parce que l'image backend d'origine tourne en root : `restricted` en enforce bloquerait la recréation de ses pods ; on corrige d'abord les workloads, on durcit l'enforcement ensuite
>    - C) Parce que `baseline` est plus strict que `restricted`

<details>
<summary><strong>💡 Indice : que deviendrait un pod backend recréé ?</strong></summary>

`restricted` exige `runAsNonRoot`, `allowPrivilegeEscalation: false`, `capabilities.drop: ["ALL"]` et un profil seccomp **déclarés dans le manifest**. Demande-toi ce qui arriverait au prochain redémarrage d'un pod du chart d'origine, qui n'en déclare aucun. Passer de `warn` à `enforce` une fois les workloads corrigés sera une phase de ton plan de durcissement (atelier 13).

</details>

2. Plafonne les ressources (ResourceQuota) et impose des valeurs par défaut (LimitRange) :

```bash
cat > ~/campus-app/securite/module5/namespace-campus.yaml << 'EOF'
apiVersion: v1
kind: ResourceQuota
metadata:
  name: campus-quota
  namespace: campus
spec:
  hard:
    pods: "15"
    requests.cpu: "2"
    requests.memory: 2Gi
    limits.cpu: "4"
    limits.memory: 4Gi
    services: "10"
    secrets: "30"                # chaque révision Helm crée un Secret (historique : 10 révisions par défaut)
    configmaps: "15"
    persistentvolumeclaims: "3"
---
apiVersion: v1
kind: LimitRange
metadata:
  name: campus-limites
  namespace: campus
spec:
  limits:
    - type: Container
      default:            # limite appliquée si le conteneur n'en déclare pas
        cpu: 200m
        memory: 128Mi
      defaultRequest:     # request appliquée si le conteneur n'en déclare pas
        cpu: 50m
        memory: 64Mi
      max:
        cpu: "1"
        memory: 1Gi
EOF
kubectl apply --dry-run=server -f ~/campus-app/securite/module5/namespace-campus.yaml
kubectl apply -f ~/campus-app/securite/module5/namespace-campus.yaml
kubectl describe resourcequota campus-quota -n campus
```

> **Pourquoi `secrets: "30"` ?** Helm enregistre chaque révision d'une release dans un Secret du namespace (il en garde 10 par défaut), en plus du Secret applicatif. Un plafond trop serré ferait échouer un `helm upgrade` ou un `helm rollback` en pleine maintenance (atelier 12) : un quota se dimensionne aussi pour les outils de déploiement.

3. Neutralise le ServiceAccount `default` du namespace : tout pod qui l'utilise encore ne reçoit plus de token.

```bash
kubectl patch serviceaccount default -n campus -p '{"automountServiceAccountToken": false}'
```

### Étape 2 — Vérifier le plafond par une inondation de pods

**Objectif :** prouver que le quota contient un abus de ressources.

Simule une inondation de pods (ce que ferait un jeton CI volé ou un compte développeur compromis ayant les droits `edit` sur le namespace) :

```bash
kubectl create deployment inondation -n campus --image=busybox:1.36 --replicas=30 -- sleep 3600
sleep 15
kubectl get deployment inondation -n campus
kubectl get events -n campus --field-selector reason=FailedCreate --sort-by=.lastTimestamp | tail -3
kubectl describe resourcequota campus-quota -n campus | grep -E "pods|limits.cpu"
kubectl delete deployment inondation -n campus
```

Résultat attendu : le Deployment plafonne à une dizaine de pods (`READY 10/30` environ, selon ce qui reste du quota) et les événements contiennent `exceeded quota: campus-quota`. Le reste du cluster n'a rien senti.

> **❓ À toi de répondre**
> 1. En quoi un ResourceQuota limite-t-il le rayon d'impact ?
>    - A) Il empêche l'attaquant d'accéder au réseau
>    - B) Un attaquant qui contrôle le namespace ne peut pas consommer assez de pods, de CPU ou de mémoire pour priver les autres namespaces de ressources
>    - C) Il chiffre les données du namespace
> 2. Les pods `busybox` ne déclarent aucune ressource. Pourquoi sont-ils quand même comptés dans `limits.cpu` ?

<details>
<summary><strong>💡 Indice : quel objet donne des ressources à un conteneur qui n'en déclare pas ?</strong></summary>

Relis les blocs `default` et `defaultRequest` du fichier `namespace-campus.yaml`. Sans quota, un namespace compromis peut lancer des centaines de pods (minage, déni de service) et faire tomber les nœuds partagés.

</details>

---

## Exercice 3 — Réappliquer le durcissement du Module 3 et ajouter la résilience (≈ 15 min)

> **Ce que tu vas comprendre :** les workloads durcis et le cloisonnement réseau construits aux ateliers 05 à 07 sont ta première ligne de confinement. Il leur manque ce que le Module 5 ajoute : tenir la perte d'un nœud et masquer les détails internes.

Tu ne réécris pas ce durcissement : tu le **reprends** dans le dossier `scripts/starter/fichiers/` de cet atelier (état de fin du Module 3), tu le relis, tu y ajoutes la résilience, puis tu l'appliques.

### Étape 1 — Relire la surcouche durcie et les NetworkPolicies du Module 3

**Objectif :** savoir, pour chaque réglage repris, quel risque mesuré à l'exercice 1 il contient.

Copie les fichiers dans ta copie de travail (la variable `ST` vient de `env.sh` : `echo $ST` doit afficher le chemin du dossier `fichiers/`) :

```bash
cp -r $ST/campus-chart/. ~/campus-app/campus-chart/        # 3 templates paramétrables + values-securise.yaml
cp $ST/securite/serviceaccounts.yaml $ST/securite/netpol-campus.yaml $ST/securite/netpol-campus-prometheus.yaml \
   ~/campus-app/securite/
ls ~/campus-app/campus-chart/templates ~/campus-app/securite
```

Lis-les bloc par bloc :

```bash
cat ~/campus-app/securite/serviceaccounts.yaml
cat ~/campus-app/campus-chart/values-securise.yaml
grep -n -A3 "with .Values.backend" ~/campus-app/campus-chart/templates/backend.yaml
cat ~/campus-app/securite/netpol-campus.yaml
```

**Identités (`serviceaccounts.yaml`).** Un ServiceAccount par composant, `automountServiceAccountToken: false` : aucun composant n'appelle l'API Kubernetes, donc aucun token n'est monté. Tout droit futur sera accordé au seul composant qui en a besoin, et les journaux d'audit diront **qui** a fait quoi. Contient : « Token ServiceAccount : PRÉSENT ».

**Templates paramétrables (`templates/*.yaml`).** Sans valeurs supplémentaires, ils rendent le même déploiement que le chart d'origine ; avec `values-securise.yaml`, ils appliquent le durcissement. Ils ajoutent les `emptyDir` en écriture dont le durcissement a besoin (`/tmp`, socket PostgreSQL) et placent `PGDATA` dans un sous-dossier.

La surcouche ne désactive pas l'Ingress : il reste le point d'entrée des utilisateurs. Elle pose en revanche `ingress.backendDirect: false` : l'Ingress n'envoie plus `/api` et `/actuator` directement au backend, **tout** passe par le frontend, qui relaie `/api`. C'est ce qui rend la matrice ci-dessous cohérente : le backend n'accepte que le frontend.

**Contexte d'exécution (`values-securise.yaml`).** Chaque réglage ferme une porte précise :

| Réglage | Porte fermée | Constat de l'exercice 1 contenu |
| :--- | :--- | :--- |
| `runAsNonRoot: true` + `runAsUser` | Un processus root dans le conteneur est root sur le nœud si l'isolation cède | `uid=0(root)` |
| `allowPrivilegeEscalation: false` | Pas de gain de privilèges via un binaire setuid (`no_new_privs`) | Escalade depuis le shell obtenu |
| `capabilities.drop: ["ALL"]` | Aucun fragment des pouvoirs de root (`NET_RAW`, `CHOWN`, `SYS_ADMIN`…) | Outils réseau bruts, changement de propriétaire |
| `readOnlyRootFilesystem: true` | Pas de binaire déposé ni de fichier modifié dans l'image : seuls les `emptyDir` sont inscriptibles | « Écriture dans /app : POSSIBLE » |
| `seccompProfile: RuntimeDefault` | Filtre des appels système dangereux au niveau du noyau | Rapprochement d'une évasion |

Contraintes de chaque image : le **backend** (`eclipse-temurin`, aucun `USER`) reçoit `runAsUser: 10001` (le JAR est lisible par tous) ; le **frontend** (`nginx-unprivileged`) garde l'UID 101 de l'image ; **PostgreSQL** (`postgres:16-alpine`) tourne en UID **70**, avec `fsGroup: 70` pour rendre ses volumes inscriptibles.

**Cloisonnement réseau (`netpol-campus.yaml`).** La matrice de flux attendue est courte : tout ce qui n'y figure pas est refusé.

| Source | Destination | Port | Raison | NetworkPolicy |
| :--- | :--- | :--- | :--- | :--- |
| Namespace `traefik` (Ingress Controller) | `campus-frontend` | 8080 | Point d'entrée des utilisateurs | `frontend` (ingress) |
| `campus-frontend` | `campus-backend` | 8080 | Proxy `/api` | `frontend` (egress) + `backend-ingress` |
| `campus-backend` | `campus-postgres` | 5432 | Accès base | `backend-egress` + `postgres-ingress` |
| Tous les pods de `campus` | `kube-dns` (`kube-system`) | 53 UDP/TCP | Résolution des noms de Services | `allow-dns-egress` |

`default-deny-all` refuse tout le reste, en entrée **et** en sortie : il contient les quatre connexions illégitimes de l'exercice 1 (frontend, autre équipe, API server, Internet). La première ligne est testable sur le cluster de la formation : l'Ingress Controller Traefik tourne dans le namespace `traefik`, que le label `kubernetes.io/metadata.name` sélectionne. Le `port-forward` passe par le kubelet, pas par le réseau des pods : il continue de fonctionner.

> **❓ À toi de répondre**
> 1. Quelle ligne de ce durcissement fait passer « Mots de passe en env » à 0 ? (Attention, c'est une question piège.)
> 2. Dans `allow-dns-egress`, `namespaceSelector` et `podSelector` sont dans le même élément de `to`. Qu'est-ce que cela signifie, et que se passerait-il avec un tiret de plus ?

<details>
<summary><strong>💡 Indice : ET ou OU ?</strong></summary>

Dans un même élément de la liste (`- namespaceSelector: … podSelector: …`), les deux sélecteurs se combinent. Écrits comme **deux** éléments, ils s'additionnent. Pour la question 1, relis la colonne « Constat contenu » : le mot de passe est-il dans la liste ?

</details>

### Étape 2 — Ajouter la résilience et masquer les détails de santé

**Objectif :** ajouter uniquement ce que le Module 5 apporte : 3 réplicas répartis sur les nœuds, des PodDisruptionBudgets, et un Actuator moins bavard.

1. Crée une surcouche de valeurs dédiée à la résilience (3 réplicas pour tenir la perte d'un nœud, répartis par nœud). Elle **s'ajoute** à `values-securise.yaml`, sans la modifier :

```bash
cat > ~/campus-app/campus-chart/values-resilience.yaml << 'EOF'
# Surcouche de résilience du chart campus (atelier 11) — s'ajoute à values-securise.yaml
# 3 réplicas répartis sur les nœuds : la perte (ou la maintenance) d'un worker n'arrête pas le service
backend:
  replicaCount: 3
  topologySpreadConstraints:
    - maxSkew: 1
      topologyKey: kubernetes.io/hostname
      whenUnsatisfiable: ScheduleAnyway
      labelSelector:
        matchLabels:
          app.kubernetes.io/name: campus-backend
frontend:
  replicaCount: 3
  topologySpreadConstraints:
    - maxSkew: 1
      topologyKey: kubernetes.io/hostname
      whenUnsatisfiable: ScheduleAnyway
      labelSelector:
        matchLabels:
          app.kubernetes.io/name: campus-frontend
EOF
```

2. Les templates du Module 3 ne savent pas encore recevoir de `topologySpreadConstraints`. Ajoute ce paramètre au template backend, juste avant `containers:`, sur le même motif que `podSecurityContext` :

```bash
cd ~/campus-app
sed -i '/^      containers:$/i\      {{- with .Values.backend.topologySpreadConstraints }}\n      topologySpreadConstraints:\n        {{- toYaml . | nindent 8 }}\n      {{- end }}' \
  campus-chart/templates/backend.yaml
grep -n -B1 -A4 "topologySpreadConstraints }}" campus-chart/templates/backend.yaml
```

**À toi :** fais de même pour `campus-chart/templates/frontend.yaml` (paramètre `.Values.frontend.topologySpreadConstraints`).

<details>
<summary><strong>💡 Indice : bloc attendu dans frontend.yaml</strong></summary>

Reprends la commande `sed` en remplaçant `backend` par `frontend` **dans le chemin et dans `.Values.…`**. Sous `spec:` du template de pod, avant `containers:`, tu dois obtenir :

```yaml
      {{- with .Values.frontend.topologySpreadConstraints }}
      topologySpreadConstraints:
        {{- toYaml . | nindent 8 }}
      {{- end }}
```

</details>

3. Masque les détails de santé de l'Actuator (état de la base, disque…), lisibles aujourd'hui par quiconque joint `/actuator/health` :

```bash
sed -i 's/^\(  MANAGEMENT_ENDPOINTS_WEB_EXPOSURE_INCLUDE: .*\)$/\1\n  MANAGEMENT_ENDPOINT_HEALTH_SHOW_DETAILS: "never"/' \
  campus-chart/templates/backend.yaml
grep -n "MANAGEMENT_" campus-chart/templates/backend.yaml
```

4. Ajoute au chart les PodDisruptionBudgets du backend et du frontend :

```bash
cat > ~/campus-app/campus-chart/templates/resilience.yaml << 'EOF'
# maxUnavailable: 1 reste valable quel que soit le nombre de réplicas
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: campus-backend
  labels:
    {{- include "campus.labels" . | nindent 4 }}
spec:
  maxUnavailable: 1
  selector:
    matchLabels:
      app.kubernetes.io/name: campus-backend
---
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: campus-frontend
  labels:
    {{- include "campus.labels" . | nindent 4 }}
spec:
  maxUnavailable: 1
  selector:
    matchLabels:
      app.kubernetes.io/name: campus-frontend
EOF
```

> **⚠️ Piège : pas de PDB sur PostgreSQL ici.** Avec une seule réplique, un PDB `minAvailable: 1` (ou `maxUnavailable: 0`) rend le nœud **impossible à drainer** : la maintenance est bloquée indéfiniment. Une base de données a besoin d'une vraie haute disponibilité (réplication), pas d'un PDB décoratif : c'est une mesure de moyen terme pour ton plan.

> **❓ À toi de répondre**
> 1. Pourquoi `whenUnsatisfiable: ScheduleAnyway` et pas `DoNotSchedule` ?
>    - A) `DoNotSchedule` n'existe que pour l'anti-affinité
>    - B) Avec deux workers seulement, quand l'un est en maintenance (`cordon`), une contrainte stricte peut empêcher de replacer les pods sur l'autre : le `drain` resterait bloqué
>    - C) `ScheduleAnyway` répartit mieux que `DoNotSchedule`

<details>
<summary><strong>💡 Indice : pense à la journée de maintenance</strong></summary>

Une contrainte stricte (`DoNotSchedule`, ou `podAntiAffinity` en `requiredDuringScheduling…`) protège contre la concentration des réplicas, mais peut rendre un pod non planifiable quand la capacité baisse. Combien de workers restent disponibles pendant un `drain` sur ce cluster ? Tu le vivras à l'atelier 12.

</details>

### Étape 3 — Valider, déployer et cloisonner

**Objectif :** appliquer le tout, après validation côté serveur.

1. Crée les ServiceAccounts dédiés (le chart les référence, il ne les crée pas) :

```bash
kubectl apply --dry-run=server -f ~/campus-app/securite/serviceaccounts.yaml
kubectl apply -f ~/campus-app/securite/serviceaccounts.yaml
```

2. Génère un mot de passe aléatoire, rangé **hors Git**, lisible par toi seul. Il remplace `campus_secure_password`, lu par n'importe qui dans `values.yaml` :

```bash
[ -s ~/campus-app/securite/acces/db-password ] || openssl rand -hex 16 > ~/campus-app/securite/acces/db-password
chmod 600 ~/campus-app/securite/acces/db-password
```

3. Valide le rendu côté serveur **avant** de déployer (PSA est évalué pendant le dry-run) :

```bash
cd ~/campus-app
helm lint campus-chart -f campus-chart/values-securise.yaml -f campus-chart/values-resilience.yaml
helm template campus campus-chart -n campus \
  -f campus-chart/values-securise.yaml -f campus-chart/values-resilience.yaml \
  --set database.credentials.password="$(cat securite/acces/db-password)" \
  | kubectl apply --dry-run=server -n campus -f - 2>&1 | grep -iE "podsecurity|forbidden|error" || echo "Aucun avertissement PSA"
```

Résultat attendu : `Aucun avertissement PSA` : les trois composants, PostgreSQL compris, sont conformes à `restricted`.

4. Déploie. **Retiens cette commande complète** (deux surcouches, mot de passe en `--set`) : un `helm upgrade` sans le `--set` remettrait le mot de passe de `values.yaml`.

```bash
helm upgrade campus campus-chart -n campus \
  -f campus-chart/values-securise.yaml -f campus-chart/values-resilience.yaml \
  --set database.credentials.password="$(cat securite/acces/db-password)"
kubectl rollout status deployment/campus-postgres -n campus --timeout=180s
kubectl rollout status deployment/campus-backend -n campus --timeout=240s
kubectl rollout status deployment/campus-frontend -n campus --timeout=120s
kubectl get pods -n campus -o wide
kubectl get pdb -n campus
```

> PostgreSQL redémarre sur un `emptyDir` vierge et s'initialise avec le nouveau mot de passe : un ou deux redémarrages des pods backend sont normaux le temps que la base soit prête.

Résultat attendu : 3 pods backend et 3 pods frontend `Running`, **répartis sur les deux workers** ; `ALLOWED DISRUPTIONS` vaut 1 pour chaque PDB.

5. Applique le cloisonnement réseau, puis vérifie que le chemin métier est intact :

```bash
kubectl apply --dry-run=server -f ~/campus-app/securite/netpol-campus.yaml
kubectl apply -f ~/campus-app/securite/netpol-campus.yaml
kubectl get networkpolicy -n campus
bash ~/campus-app/securite/module5/pf.sh       # le frontend a redémarré : relance le port-forward
curl -s -o /dev/null -w "Portail : HTTP %{http_code}\n" http://localhost:8080/api/dashboard
kubectl label --dry-run=server --overwrite ns campus pod-security.kubernetes.io/enforce=restricted
```

Résultat attendu : 6 NetworkPolicies, `Frontend : HTTP 200`, `Portail : HTTP 200`, et le `label --dry-run` ne renvoie **aucun avertissement** : le namespace pourrait passer en `restricted` enforce (une décision pour ton plan).

6. Vérifie que la règle `frontend` laisse passer l'Ingress Controller et **lui seul** : le trafic des utilisateurs par l'Ingress, puis un pod « attaquant » lancé dans un autre namespace.

```bash
curl -s -o /dev/null -w "Portail par l'Ingress : HTTP %{http_code}\n" -H "Host: campus.local" $INGRESS/
kubectl run attaquant -n autre-equipe --image=curlimages/curl:8.11.0 --restart=Never --rm -i --quiet -- \
  curl -s -o /dev/null -w "Depuis autre-equipe  : HTTP %{http_code}\n" --max-time 5 http://campus-frontend.campus:8080/ || true
```

Résultat attendu : `Portail par l'Ingress : HTTP 200` (comme à l'exercice 1) et `Depuis autre-equipe : HTTP 000` (connexion refusée par la NetworkPolicy, au bout de 5 secondes).

Vérifie enfin l'API par l'Ingress, et ce que montre désormais `/actuator/health` :

```bash
curl -s -o /dev/null -w "API par l'Ingress : HTTP %{http_code}\n" -H "Host: campus.local" $INGRESS/api/dashboard
kubectl get ingress campus-ingress -n campus -o jsonpath='{range .spec.rules[*].http.paths[*]}{.path}{" -> "}{.backend.service.name}{"\n"}{end}'
curl -s -H "Host: campus.local" $INGRESS/actuator/health | jq .
```

Résultat attendu : `API par l'Ingress : HTTP 200`, deux lignes `/ -> campus-frontend` (règle de l'hôte `campus.local` et règle par défaut, plus aucune vers `campus-backend`), et un `/actuator/health` réduit à son statut (`{"status":"UP"}`), relayé par le frontend.

> **❓ À toi de répondre**
> 1. Avec `ingress.backendDirect: true` (chart d'origine) **et** les NetworkPolicies, que renverrait `$INGRESS/api/dashboard` ? Quelle ligne de la matrice des flux manquerait pour ce chemin ?
> 2. Pour rétablir ce chemin, on pouvait aussi ouvrir `traefik → campus-backend:8080`. Pourquoi `backendDirect: false` est-il le meilleur choix, en pensant à `/actuator` ?

> **💡 Prometheus dans `monitoring` ?** Si kube-prometheus-stack tourne encore (atelier 09), son scrape de `/actuator/prometheus` est désormais refusé. Le fichier `~/campus-app/securite/netpol-campus-prometheus.yaml` ouvre ce seul flux : applique-le **uniquement** dans ce cas. Chaque flux ouvert doit être une décision documentée.

<details>
<summary><strong>💡 Indice : un pod reste en <code>CrashLoopBackOff</code> ou <code>Pending</code></strong></summary>

- `CrashLoopBackOff` : lis `kubectl logs -n campus deploy/<composant> --previous`. `readOnlyRootFilesystem: true` sans `emptyDir` sur `/tmp` fait échouer Spring Boot (`Unable to create tempDir`) et NGINX (`mkdir() "/tmp/client_temp" failed`) : vérifie que tu as bien copié les templates de `scripts/starter/fichiers/` (`ls $ST/campus-chart/templates`).
- `Error creating: pods … is forbidden: error looking up service account` : tu as sauté le point 1 (ServiceAccounts).
- `exceeded quota` : un reste du Deployment `inondation` ? `kubectl get deploy -n campus`.
- Backend en échec d'authentification PostgreSQL : tu as lancé un `helm upgrade` sans le `--set database.credentials.password=…`. Relance la commande complète du point 4.

</details>

---

## Exercice 4 — Rejouer la compromission et comparer (≈ 5 min)

> **Ce que tu vas comprendre :** une mesure de confinement ne vaut que par la preuve qu'elle réduit le rayon d'impact, et par le risque résiduel qu'elle laisse.

### Étape 1 — Rejouer l'attaque sur l'application durcie

**Objectif :** vérifier que le rayon d'impact a réellement diminué.

```bash
bash ~/campus-app/securite/module5/rayon-impact.sh | tee /tmp/module5/rayon-apres.txt
diff /tmp/module5/rayon-avant.txt /tmp/module5/rayon-apres.txt
```

Résultat attendu :

| Test | Avant | Après |
| :--- | :--- | :--- |
| Identité | `uid=0(root)` | `uid=10001` |
| Token ServiceAccount | PRÉSENT | absent |
| Écriture dans `/app` | POSSIBLE | refusée |
| `campus-postgres:5432` | OUVERT | OUVERT (flux légitime) |
| `campus-frontend:8080` | OUVERT | BLOQUÉ |
| `web.autre-equipe:8080` | OUVERT | BLOQUÉ |
| `kubernetes.default:443` | OUVERT | BLOQUÉ |
| `example.com:80` (Internet) | OUVERT | BLOQUÉ |
| Mots de passe en env | 1 | **1** |

> **Risque résiduel :** l'attaquant lit toujours le mot de passe PostgreSQL et peut joindre la base, car ce flux est légitime. Les mesures qui réduisent ce risque iront dans ton plan de durcissement (question 2 ci-dessous). Le cloisonnement **réduit** l'impact, il ne l'annule pas.

### Étape 2 — Attribuer chaque gain à une couche

**Objectif :** relier chaque ligne « Après » à la mesure qui l'a produite.

Complète dans `/tmp/module5/rayon-apres.txt` (ou sur papier) la couche responsable de chaque changement : ServiceAccount dédié, `securityContext`, NetworkPolicy, quota.

> **❓ À toi de répondre**
> 1. Si la NetworkPolicy `backend-egress` était supprimée par erreur, quelles lignes du tableau repasseraient à OUVERT, et quelles protections tiendraient encore ?
> 2. Quelles mesures réduiraient l'impact de la dernière possibilité de l'attaquant (lire le mot de passe et joindre la base), et dans quel ordre les mettrais-tu en œuvre ?

<details>
<summary><strong>💡 Indice : défense en profondeur</strong></summary>

Classe chaque ligne du tableau selon qu'elle dépend du **réseau** (les connexions TCP) ou du **pod lui-même** (identité, token, écriture). Une couche réseau défaillante ne rend ni le token ni l'écriture dans `/app`.

</details>

> **❓ À toi de répondre**
> 1. Une équipe pressée relance `helm upgrade campus ~/campus-app/campus-chart -n campus` **sans** les surcouches. Quelles lignes du tableau « Après » repasseraient à leur valeur « Avant », et lesquelles resteraient protégées grâce à ce qui n'est pas dans le chart ?
> 2. Quel réglage de l'exercice 2, aujourd'hui en simple `warn`, aurait empêché ce retour en arrière, et pourquoi ne l'as-tu pas encore imposé ?

---

## Et pour l'atelier suivant ?

L'atelier 12 met à jour les images et maintient un nœud **sur cet état durci** : release `campus` avec `values-securise.yaml` + `values-resilience.yaml` (3 backend, 3 frontend, PDB, 6 NetworkPolicies), namespace `autre-equipe`, scripts de `~/campus-app/securite/module5/`. Il repart de **son propre** `scripts/starter/`, qui recrée exactement cet état : tu peux garder ton travail en place, son script de préparation le sauvegarde avant de le remplacer.

## Nettoyage

Rien à nettoyer si tu enchaînes avec l'atelier 12.

<details>
<summary><strong>Nettoyage complet (si tu t'arrêtes ici)</strong></summary>

```bash
pkill -f "port-forward -n campus svc/campus-frontend" 2>/dev/null
helm uninstall campus -n campus
kubectl delete namespace campus autre-equipe --ignore-not-found
rm -rf /tmp/module5
kubectl get nodes        # aucun nœud ne doit rester en SchedulingDisabled
```

Si le script de l'Étape 0 a passé des contraintes Gatekeeper en `dryrun`, remets-les en `deny` :

```bash
kubectl get constraints -o name 2>/dev/null | xargs -r -I{} kubectl patch {} --type merge -p '{"spec":{"enforcementAction":"deny"}}'
```

Conserve `~/campus-app` (chart durci, `securite/module5/`) : il sert jusqu'au plan de durcissement.

</details>

---

## Points clés

- Un namespace est un classement, pas une frontière : l'isolation vient de la combinaison NetworkPolicy *default deny*, ServiceAccount sans token, `securityContext` et quotas.
- Concevoir pour la compromission, c'est mesurer le rayon d'impact avant et après chaque mesure, et nommer le risque résiduel.
- Les garde-fous du namespace (PSA, ResourceQuota, LimitRange, SA `default` neutralisé) appartiennent à l'équipe plateforme : ils tiennent même si l'application est redéployée sans durcissement.
- Des réplicas répartis et un PDB `maxUnavailable: 1` font qu'une panne ou une maintenance de nœud reste invisible ; un PDB sur une base à une seule réplique bloque la maintenance.
- Pod Security Admission s'introduit en `warn`/`audit` avant `enforce` : on corrige les workloads avant d'imposer le contrôle bloquant.

## Critères de validation

- [ ] `/tmp/module5/rayon-avant.txt` montre `uid=0(root)`, `Token ServiceAccount : PRÉSENT` et cinq connexions `OUVERT`.
- [ ] Le Deployment `inondation` a été plafonné et `kubectl get events -n campus` montrait `exceeded quota: campus-quota`.
- [ ] `helm template … | kubectl apply --dry-run=server -f -` affiche `Aucun avertissement PSA`, et `kubectl label --dry-run=server --overwrite ns campus pod-security.kubernetes.io/enforce=restricted` ne renvoie aucun avertissement.
- [ ] Après le cloisonnement, `curl -H "Host: campus.local" $INGRESS/` répond `HTTP 200` et le pod `attaquant` de `autre-equipe` obtient `HTTP 000`.
- [ ] `kubectl get pods -n campus -o wide` montre 3 backend et 3 frontend répartis sur les deux workers ; `kubectl get pdb -n campus` montre `ALLOWED DISRUPTIONS 1` pour chaque PDB.
- [ ] `bash ~/campus-app/securite/module5/rayon-impact.sh` affiche `uid=10001`, `Token ServiceAccount : absent`, `Écriture dans /app : refusée`, et `BLOQUÉ` pour `campus-frontend`, `web.autre-equipe`, `kubernetes.default` et `example.com` ; `campus-postgres:5432` reste `OUVERT`.
- [ ] Tu sais nommer le risque résiduel et au moins deux mesures pour le réduire.
