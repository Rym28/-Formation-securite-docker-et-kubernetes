# Atelier 07 — Durcir les pods et cloisonner le réseau

**Objectifs pédagogiques**

- mesurer les privilèges d'un pod et imposer Pod Security Admission (`restricted`) sans casser l'application ;
- durcir les `securityContext` des trois composants en tenant compte des besoins réels de chaque image ;
- cloisonner le réseau en *zero trust* : refus par défaut, DNS, puis chaque flux légitime, prouvé par une matrice de tests.

**La règle :** un pod ne reçoit que les privilèges et les flux réseau dont il a besoin, déclarés dans son manifest et vérifiés.

**Point de départ :** l'état de fin de l'atelier 06 (identités dédiées, rôles d'équipe, mot de passe hors Git). Mais le backend tourne encore en root, aucun pod ne déclare de `securityContext`, et le réseau du cluster est plat.

> **🖥️ Où taper les commandes ?**
> Sur **ton poste**, comme à l'atelier 06 : le cluster AWS est piloté à distance. Reste dans le **dossier de l'atelier**. Quand une commande diffère, elle est donnée en deux variantes.

---

## Étape 0 — Préparer l'environnement

▶️ **À faire :** prépare ton environnement en quatre étapes :

1. Ouvre un terminal à la racine de ton clone du dépôt de formation.
2. Pointe `kubectl` sur le cluster, va dans le dossier de l'atelier, lance les deux scripts, puis charge les variables :

**Windows (PowerShell)**

```powershell
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
$env:KUBECONFIG = "$PWD\labs\00-Installation-Cluster\terraform\kubeconfig.yaml"
# Aller dans le dossier de l'atelier
cd "labs\02-Sécurité Kubernetes\Atelier-07-Pods-Durcis-NetworkPolicies"
# Vérifier les outils du poste et l'accès au cluster
.\scripts\starter\01-installer-prerequis.ps1
# Recréer l'état de fin de l'atelier 06 et préparer ~/campus-app
.\scripts\starter\02-preparer-environnement.ps1
# Charger $NODE_IP et les fonctions campus_pf, campus_ingress
. .\scripts\starter\env.ps1
```

**Linux / macOS (Bash)**

```bash
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
export KUBECONFIG=$PWD/labs/00-Installation-Cluster/terraform/kubeconfig.yaml
# Aller dans le dossier de l'atelier
cd "labs/02-Sécurité Kubernetes/Atelier-07-Pods-Durcis-NetworkPolicies"
# Vérifier les outils du poste et l'accès au cluster
bash scripts/starter/01-installer-prerequis.sh
# Recréer l'état de fin de l'atelier 06 et préparer ~/campus-app
bash scripts/starter/02-preparer-environnement.sh
# Charger $NODE_IP et les fonctions campus_pf, campus_ingress
source scripts/starter/env.sh
```

3. Teste les deux accès :

```bash
# Accès par port-forward (http://localhost:8080)
campus_pf
# Accès par l'Ingress Traefik (NodePort 30080 de k8s-control)
campus_ingress
```

<details>
<summary>🔧 Ce que fait <code>campus_pf</code></summary>

```bash
# Arrêter un éventuel port-forward précédent vers le frontend
pkill -f "port-forward svc/campus-frontend"
# Ouvrir un tunnel en arrière-plan : localhost:8080 -> Service campus-frontend du namespace campus
kubectl port-forward svc/campus-frontend 8080:8080 -n campus &
# Laisser au tunnel le temps de s'ouvrir (la fonction attend jusqu'à 15 s qu'il réponde)
sleep 3
# Code HTTP de la page d'accueil (frontend)
curl -s -o /dev/null -w "frontend: %{http_code}  " http://localhost:8080/
# Code HTTP de l'API (le frontend relaie /api vers le backend)
curl -s -o /dev/null -w "api: %{http_code}\n" http://localhost:8080/api/departments
```

</details>

<details>
<summary>🔧 Ce que fait <code>campus_ingress</code></summary>

```bash
# Page d'accueil par l'Ingress Traefik : NodePort 30080 de k8s-control, en-tête Host campus.local
curl -s -o /dev/null -w "ingress /: %{http_code}  " -H "Host: campus.local" "http://$NODE_IP:30080/"
# Même chemin pour l'API
curl -s -o /dev/null -w "ingress /api: %{http_code}\n" -H "Host: campus.local" "http://$NODE_IP:30080/api/departments"
```

</details>

**Résultat attendu :** chaque pod `Running` avec son ServiceAccount dédié, puis `frontend: 200  api: 200` et `ingress /: 200  ingress /api: 200`.

4. Ouvre `~/campus-app` dans **VS Code**. Fichiers de l'atelier :

| Fichier | Rôle | Exercice |
| :--- | :--- | :--- |
| `securite/demo/pod-debug.yaml`, `pod-debug-campus.yaml` | Pods **volontairement non sécurisés** | 1 |
| `securite/a-completer/values-securise-durci.yaml` | Surcouche durcie, **à compléter** | 2 |
| `securite/netpol/01-refus-dns.yaml`, `02-frontend-backend.yaml` | NetworkPolicies : refus par défaut, DNS, frontend, backend | 3 |
| `securite/netpol/03-backend-postgres.yaml` | Flux backend → PostgreSQL, **à compléter** | 3 |

▶️ **À faire :** ouvre `campus-chart/templates/backend.yaml` dans VS Code et repère les blocs `{{- with .Values.backend.podSecurityContext }}` et `{{- with .Values.backend.securityContext }}`, et le volume `emptyDir` monté sur `/tmp`.

<details>
<summary><strong>Repartir de zéro</strong></summary>

Relance `02-preparer-environnement` : il supprime le namespace `campus` (labels Pod Security et NetworkPolicies compris) et le recrée dans l'état de départ.

</details>

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **🕵️ Enquête** *(étape 0)* — pendant le déploiement : dans `campus-chart/templates/backend.yaml`, repère les blocs `{{- with .Values.backend.podSecurityContext }}` et `{{- with .Values.backend.securityContext }}`, et le volume `emptyDir` monté sur `/tmp`. À quoi serviront-ils ?

</details>

---

## Exercice 1 — Mesurer les privilèges et imposer Pod Security Admission

Le contrôleur d'admission intégré **Pod Security Admission** (PSA) vérifie les pods contre trois profils : `privileged` (aucune contrainte), `baseline` (bloque les évasions connues) et `restricted` (non-root, pas d'escalade, capabilities supprimées, seccomp). Il se règle par labels de namespace, en trois modes : `enforce` (rejette), `warn` (avertit), `audit` (journalise).

### Étape 1 — Constater les privilèges excessifs

▶️ **À faire :** affiche l'identité réelle (UID) des processus des trois composants :

```bash
# Utilisateur du frontend
kubectl exec -n campus deploy/campus-frontend -- id
# Utilisateur du backend
kubectl exec -n campus deploy/campus-backend -- id
# Utilisateur d'une commande lancée dans PostgreSQL
kubectl exec -n campus deploy/campus-postgres -- id
```

**Résultat attendu :** le frontend en `uid=101` (le bon exemple), le **backend en `uid=0` (root)**, PostgreSQL en root aussi (son serveur passe en `postgres` au démarrage).

▶️ **À faire :** ouvre maintenant `~/campus-app/securite/demo/pod-debug.yaml`.

> **⭐ 🎭 Dans la peau de l'attaquant** — ce pod cumule `hostPID`, `privileged` et un volume `hostPath: /`. Que te permet chacun de ces réglages ?

▶️ **À faire :** lance-le dans un namespace jetable (aucun pod de ce type n'a sa place dans `campus`) et observe ce qu'il voit du nœud :

```bash
# Namespace jetable pour la démonstration
kubectl create namespace demo-evasion
# Créer le pod volontairement non sécurisé
kubectl apply -f $HOME/campus-app/securite/demo/pod-debug.yaml
# Attendre qu'il soit prêt
kubectl wait --for=condition=Ready pod/pod-debug -n demo-evasion --timeout=90s
# hostPID : les processus du nœud sont visibles
kubectl exec -n demo-evasion pod-debug -- sh -c 'ps -e | grep -m3 -E kubelet\|containerd'
# hostPath / : la configuration Kubernetes du nœud
kubectl exec -n demo-evasion pod-debug -- ls /host/etc/kubernetes
# root + hostPath / : le fichier des mots de passe du nœud
kubectl exec -n demo-evasion pod-debug -- head -2 /host/etc/shadow
# Supprimer la démonstration
kubectl delete namespace demo-evasion --wait=false
```

**Résultat attendu :** les processus `kubelet` et `containerd`, la configuration du nœud, et même `/etc/shadow`. Avec `privileged: true`, un `chroot /host` donnerait le nœud entier.

### Étape 2 — Mesurer l'écart avec le profil restricted

▶️ **À faire :** simule le passage au profil `restricted` : une pose de label en `--dry-run=server` évalue les pods existants **sans rien changer** :

> **🔮 Ton pari** — lesquels des trois composants seront signalés ? Le frontend, qui tourne déjà en non-root, y échappera-t-il ?

```bash
# Quels pods violeraient restricted ? (simulation)
kubectl label --dry-run=server --overwrite ns campus pod-security.kubernetes.io/enforce=restricted pod-security.kubernetes.io/enforce-version=v1.30
```

**Résultat attendu :** des avertissements pod par pod (`allowPrivilegeEscalation != false`, `unrestricted capabilities`, `runAsNonRoot != true`, `seccompProfile`). Même le frontend non-root est concerné : `restricted` exige que ce soit **déclaré**.

▶️ **À faire :** active d'abord les modes non bloquants `warn` et `audit` (version du profil épinglée), puis redémarre le frontend :

```bash
# Avertir et journaliser, sans bloquer
kubectl label --overwrite ns campus pod-security.kubernetes.io/warn=restricted pod-security.kubernetes.io/warn-version=v1.30 pod-security.kubernetes.io/audit=restricted pod-security.kubernetes.io/audit-version=v1.30
# Redémarrer le frontend : un avertissement, mais le redémarrage réussit
kubectl rollout restart deploy/campus-frontend -n campus
```

**Résultat attendu :** `Warning: would violate PodSecurity "restricted:v1.30": …`, puis `restarted`. C'est la phase de migration normale.

### Étape 3 — Imposer restricted et constater le rejet

▶️ **À faire :** passe en `enforce` (blocage), puis redémarre le backend :

```bash
# Bloquer toute nouvelle création de pod non conforme
kubectl label --overwrite ns campus pod-security.kubernetes.io/enforce=restricted pod-security.kubernetes.io/enforce-version=v1.30
# Redémarrer le backend
kubectl rollout restart deploy/campus-backend -n campus
```

▶️ **À faire :** attends 10 secondes, puis observe :

```bash
# Le nouveau ReplicaSet reste à 0 pod prêt
kubectl get rs -n campus -l app.kubernetes.io/name=campus-backend
# Les refus d'admission
kubectl get events -n campus --field-selector reason=FailedCreate
# Les anciens pods tournent toujours
kubectl get pods -n campus -l app.kubernetes.io/name=campus-backend
```

**Résultats attendus :** des événements `FailedCreate … violates PodSecurity "restricted:v1.30"`. Les **anciens pods continuent de tourner** : `enforce` ne tue rien, il bloque les nouvelles créations.

▶️ **À faire :** ouvre `securite/demo/pod-debug-campus.yaml`, puis tente de créer ce pod de debug dans `campus` :

```bash
# Créer le pod non sécurisé dans campus (attendu : Forbidden)
kubectl apply -f $HOME/campus-app/securite/demo/pod-debug-campus.yaml
```

**Résultat attendu :** `Error from server (Forbidden): … violates PodSecurity "restricted:v1.30": host namespaces (hostPID=true), privileged …`.

> **⭐ 🪤 Question piège**
> 1. Après le passage en `enforce`, les anciens pods tournent toujours. Pourquoi est-ce à la fois rassurant et dangereux ?
>
> **⭐ ⚖️ Tu tranches** — 2. Quand garderais-tu un namespace en `warn` plutôt qu'en `enforce` ? Quel risque prends-tu ?
> A) Jamais : `enforce` partout, tout de suite · B) Pendant une migration, le temps de corriger les workloads signalés · C) En production, pour ne rien casser

<details>
<summary><strong>💡 Indice : aucun événement <code>FailedCreate</code></strong></summary>

Les événements arrivent quelques secondes après le redémarrage : relance la commande. Ou lis le ReplicaSet : `kubectl describe rs -n campus -l app.kubernetes.io/name=campus-backend`.

</details>

<details>
<summary>💬 Pour aller plus loin : 2 questions d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)* — le frontend tourne en `uid=101`, le backend en `uid=0`. Qu'est-ce qui, dans la construction des deux images, explique cette différence ?

> **💥 Et si… le cluster passait en 1.31 demain ?** *(étape 3)*
> 3. Pourquoi épingler `enforce-version=v1.30` plutôt que `latest` ?

</details>

---

## Exercice 2 — Durcir les securityContext jusqu'à la conformité

### Étape 1 — Inspecter puis compléter la surcouche durcie

Chaque réglage ferme une porte précise :

| Réglage | Porte fermée |
| :--- | :--- |
| `runAsNonRoot: true` + `runAsUser` | Un processus root dans le conteneur est root sur le nœud si l'isolation cède |
| `allowPrivilegeEscalation: false` | Pas de gain de privilèges via un binaire setuid |
| `capabilities.drop: ["ALL"]` | Aucun fragment des pouvoirs de root |
| `readOnlyRootFilesystem: true` | Pas de fichier déposé ou modifié dans l'image : seuls les `emptyDir` sont inscriptibles |
| `seccompProfile: RuntimeDefault` | Filtre des appels système dangereux |

▶️ **À faire :** ouvre `~/campus-app/securite/a-completer/values-securise-durci.yaml`.

▶️ **À faire :** pour compléter les `____`, cherche l'UID réel de chaque image :

```bash
# UID et GID de l'utilisateur de l'image frontend
kubectl exec -n campus deploy/campus-frontend -- id
# UID et GID de l'utilisateur postgres de l'image PostgreSQL (Alpine)
kubectl exec -n campus deploy/campus-postgres -- id postgres
```

▶️ **À faire :** complète les UID, GID et `fsGroup`, enregistre, puis remplace la surcouche du chart par cette version :

```bash
# Installer la surcouche durcie dans le chart
cp $HOME/campus-app/securite/a-completer/values-securise-durci.yaml $HOME/campus-app/campus-chart/values-securise.yaml
```

<details>
<summary><strong>💡 Indice : valeurs attendues</strong></summary>

Frontend : `101` (image `nginx-unprivileged`). PostgreSQL : `70` pour `runAsUser`, `runAsGroup` et `fsGroup` (image **Alpine** ; c'est `999` dans l'image Debian).

</details>

### Étape 2 — Valider puis déployer

▶️ **À faire :** valide côté serveur (PSA est évalué pendant le dry-run), puis déploie :

```bash
# Se placer dans ta copie de l'application
pushd ~/campus-app
# Rendre le chart et le valider : aucun avertissement PodSecurity attendu
helm template campus campus-chart -n campus -f campus-chart/values-securise.yaml --set-file database.credentials.password=securite/acces/db-password | kubectl apply --dry-run=server -n campus -f -
# Déployer la surcouche durcie
helm upgrade campus campus-chart -n campus -f campus-chart/values-securise.yaml --set-file database.credentials.password=securite/acces/db-password
# Revenir dans le dossier de l'atelier
popd
# Attendre PostgreSQL (base vierge, avec fsGroup)
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
# Relancer le backend pour qu'il se reconnecte à la nouvelle base
kubectl rollout restart deploy/campus-backend -n campus
# Attendre le backend, puis le frontend
kubectl rollout status deploy/campus-backend -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s
# Rouvrir l'accès à l'application
campus_pf
```

**Résultat attendu :** aucune ligne `Warning: would violate PodSecurity`, les trois déploiements aboutissent, `frontend: 200  api: 200`.

> **💡 Piège classique :** `readOnlyRootFilesystem: true` sans `emptyDir` sur `/tmp` fait échouer Spring Boot (`Unable to create tempDir`) et NGINX. En cas de `CrashLoopBackOff`, lis `kubectl logs -n campus deploy/<composant> --previous` : le message désigne le chemin qui manque.

### Étape 3 — Vérifier le durcissement

▶️ **À faire :** contrôle chaque composant : son utilisateur, ses capabilities, et s'il peut écrire dans son système de fichiers :

```bash
# Frontend : utilisateur, capabilities effectives, écriture refusée
kubectl exec -n campus deploy/campus-frontend -- sh -c 'id; grep CapEff /proc/1/status; touch /intrus'
# Backend
kubectl exec -n campus deploy/campus-backend -- sh -c 'id; grep CapEff /proc/1/status; touch /intrus'
# PostgreSQL
kubectl exec -n campus deploy/campus-postgres -- sh -c 'id; grep CapEff /proc/1/status; touch /intrus'
# Le namespace est-il conforme ? (aucun avertissement attendu)
kubectl label --dry-run=server --overwrite ns campus pod-security.kubernetes.io/enforce=restricted
```

**Résultats attendus :** `uid=101`, `uid=10001`, `uid=70` ; `CapEff: 0000000000000000` ; `Read-only file system` ; plus aucun avertissement.

> **⭐ 🕵️ Enquête**
> 1. Quel réglage empêche de télécharger puis lancer un outil depuis le système de fichiers de l'image ? Lequel empêche un binaire setuid de redonner root ?
>
> **⭐ 💥 Et si… tu avais mis la mauvaise valeur ?**
> 2. Pourquoi `runAsUser: 70` et pas `999` pour PostgreSQL ? Que se passerait-il avec la mauvaise valeur ?

<details>
<summary>💬 Pour aller plus loin : 3 questions d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)*
> 1. Quels réglages sont au niveau du pod (`podSecurityContext`), lesquels au niveau du conteneur (`securityContext`) ?
> 2. Pourquoi seul PostgreSQL reçoit-il un `fsGroup` ?

> **🎭 Dans la peau de l'attaquant** *(étape 3)*
> 3. Tu es dans le backend durci et tu veux déposer un script persistant. Où peux-tu encore écrire, et pourquoi est-ce moins grave ?

</details>

---

## Exercice 3 — Cloisonner le réseau en zero trust

Par défaut, le réseau d'un cluster est plat : tout pod joint tout pod. Un namespace n'est **pas** une frontière réseau. Une NetworkPolicy sélectionne des pods par leurs labels et liste ce qu'ils reçoivent (`Ingress`) et émettent (`Egress`) ; dès qu'un pod est sélectionné, tout le reste est refusé pour ce type.

### Étape 1 — Constater le réseau plat

▶️ **À faire :** mets-toi à la place de l'attaquant installé dans le frontend, et tente de joindre PostgreSQL, Internet et le backend depuis un autre namespace. `wget` n'est pas un client PostgreSQL : seul compte le **type d'erreur** :

```bash
# Frontend -> PostgreSQL : erreur immédiate = port joignable ; « timed out » = bloqué
kubectl exec -n campus deploy/campus-frontend -- wget -T 3 -qO- http://campus-postgres:5432
# Backend -> Internet (exfiltration)
kubectl exec -n campus deploy/campus-backend -- bash -c 'timeout 3 bash -c \</dev/tcp/1.1.1.1/443 && echo OUVERT || echo BLOQUE'
# Un pod d'un AUTRE namespace -> Actuator du backend
kubectl run testeur -n default --image=busybox:1.36.1 --restart=Never --rm -i --command -- wget -T 3 -qO- http://campus-backend.campus:8080/actuator/health
# Le trafic légitime des utilisateurs, par l'Ingress Controller
campus_ingress
```

**Résultats attendus :** une erreur **immédiate** pour PostgreSQL (le port répond), `OUVERT` vers Internet, le JSON de santé détaillé depuis un autre namespace, et `ingress /: 200  ingress /api: 200`.

### Étape 2 — Poser le refus par défaut et le DNS

▶️ **À faire :** ouvre `~/campus-app/securite/netpol/01-refus-dns.yaml`.

> **⭐ 🕵️ Enquête**
> 1. La première politique a `podSelector: {}` et deux types. Que sélectionne-t-elle, et que refuse-t-elle ?
>
> **⭐ ⚖️ Tu tranches** — 2. Dans la politique DNS, `namespaceSelector` et `podSelector` sont dans le **même** élément de `to`. Que veut dire cette combinaison ? Que changerait un tiret de plus devant `podSelector` ?
> A) OU · B) ET : uniquement les pods `kube-dns` de `kube-system` · C) le `podSelector` est ignoré

▶️ **À faire :** applique-le, puis teste les deux accès :

> **🔮 Ton pari** — une fois tout refusé, le `port-forward` atteindra-t-il encore le frontend ? Et l'Ingress ?

```bash
# Valider puis appliquer le refus par défaut et le DNS
kubectl apply --dry-run=server -f $HOME/campus-app/securite/netpol/01-refus-dns.yaml
kubectl apply -f $HOME/campus-app/securite/netpol/01-refus-dns.yaml
# Accès par port-forward
campus_pf
# Accès par l'Ingress
campus_ingress
```

**Résultat attendu :** `frontend: 200  api: 502` (ou `504`, `000`), et `000`/`504` par l'Ingress. Tout est fermé, y compris l'application : c'est voulu.

### Étape 3 — Ouvrir uniquement les flux légitimes

Les flux réels : Ingress Controller (namespace `traefik`) → frontend:8080 ; frontend → backend:8080 ; backend → postgres:5432. Rien d'autre.

▶️ **À faire :** ouvre `~/campus-app/securite/netpol/02-frontend-backend.yaml`.

▶️ **À faire :** complète ensuite `~/campus-app/securite/netpol/03-backend-postgres.yaml` : la **sortie** du backend vers PostgreSQL, et l'**entrée** de PostgreSQL depuis le backend. Enregistre, puis applique les deux fichiers :

```bash
# Valider puis appliquer les politiques du frontend et de l'entrée du backend
kubectl apply --dry-run=server -f $HOME/campus-app/securite/netpol/02-frontend-backend.yaml
kubectl apply -f $HOME/campus-app/securite/netpol/02-frontend-backend.yaml
# Valider puis appliquer le flux backend -> PostgreSQL
kubectl apply --dry-run=server -f $HOME/campus-app/securite/netpol/03-backend-postgres.yaml
kubectl apply -f $HOME/campus-app/securite/netpol/03-backend-postgres.yaml
# Les 6 politiques du namespace
kubectl get networkpolicy -n campus
```

<details>
<summary><strong>💡 Indice : le dry-run échoue ou l'application ne répond pas</strong></summary>

Politique 5 : sélectionne `campus-backend`, type `Egress`, vers `campus-postgres`, port `5432`. Politique 6 : sélectionne `campus-postgres`, type `Ingress`, depuis `campus-backend`, port `5432`. Un flux autorisé d'un seul côté reste bloqué.

</details>

> **💡 Et les sondes ?** Avec Calico, le trafic du kubelet de son nœud vers ses pods reste autorisé : les sondes continuent de fonctionner sous `default-deny`.

### Étape 4 — Vérifier la matrice des flux

▶️ **À faire :** rejoue chaque flux, légitime ou non :

```bash
# Rouvrir le port-forward (attendu : frontend 200, api 200)
campus_pf
# 1. frontend -> backend:8080 (attendu : JSON)
kubectl exec -n campus deploy/campus-frontend -- wget -T 3 -qO- http://campus-backend:8080/api/departments
# 2. frontend -> postgres:5432 (attendu : download timed out)
kubectl exec -n campus deploy/campus-frontend -- wget -T 3 -qO- http://campus-postgres:5432
# 3. backend -> postgres:5432 (attendu : OUVERT)
kubectl exec -n campus deploy/campus-backend -- bash -c 'timeout 3 bash -c \</dev/tcp/campus-postgres/5432 && echo OUVERT || echo BLOQUE'
# 4. backend -> Internet (attendu : BLOQUE)
kubectl exec -n campus deploy/campus-backend -- bash -c 'timeout 3 bash -c \</dev/tcp/1.1.1.1/443 && echo OUVERT || echo BLOQUE'
# 5. frontend -> API Kubernetes (attendu : download timed out)
kubectl exec -n campus deploy/campus-frontend -- wget -T 3 -qO- https://kubernetes.default.svc:443
# 6. autre namespace -> backend (attendu : download timed out)
kubectl run testeur -n default --image=busybox:1.36.1 --restart=Never --rm -i --command -- wget -T 3 -qO- http://campus-backend.campus:8080/actuator/health
# 7 et 8. Ingress Controller -> / (attendu : 200) et -> /api (attendu : 504 ou 000)
campus_ingress
# 9. autre namespace -> frontend:8080 (attendu : download timed out)
kubectl run testeur -n default --image=busybox:1.36.1 --restart=Never --rm -i --command -- wget -T 3 -qO- http://campus-frontend.campus:8080/
```

**Résultats attendus :** 1, 3 et 7 passent ; 2, 4, 5, 6, 8 et 9 sont refusés.

Le test 8 mérite une explication : le chart publie `/api` et `/actuator` **directement** vers le backend (lis `~/campus-app/campus-chart/templates/ingress.yaml`). Traefik vise alors les pods du backend, que `backend-ingress` réserve au frontend : la route est fermée.

> **⭐ ⚖️ Tu tranches** — 1. Pour rétablir `/api` par l'Ingress, que choisis-tu ? Pense à ce que `/actuator` révélerait sur Internet.
> A) Ouvrir `traefik` → backend:8080 · B) Retirer `/api` et `/actuator` de l'Ingress pour tout faire passer par le frontend

### Étape 5 — Fermer la route directe de l'Ingress vers le backend

Le chart propose l'option `ingress.backendDirect` (bloc `{{- if .Values.ingress.backendDirect }}` de `campus-chart/templates/ingress.yaml`) : `true` = `/api` et `/actuator` routés vers le backend ; `false` = tout passe par le frontend.

▶️ **À faire :** dans `~/campus-app/campus-chart/values-securise.yaml`, passe `backendDirect` à `false`. Enregistre, puis redéploie (seul l'objet Ingress change) :

```bash
# Se placer dans ta copie de l'application
pushd ~/campus-app
# Redéployer : seul l'Ingress change
helm upgrade campus campus-chart -n campus -f campus-chart/values-securise.yaml --set-file database.credentials.password=securite/acces/db-password
# Revenir dans le dossier de l'atelier
popd
# Les chemins de l'Ingress : tout va au frontend
kubectl describe ingress campus-ingress -n campus
# Les deux accès par l'Ingress (attendu : 200 et 200)
campus_ingress
# /actuator/health par l'Ingress : le frontend le relaie encore
curl -s -m 10 -H "Host: campus.local" "http://${NODE_IP}:30080/actuator/health"
```

**Résultats attendus :** l'Ingress ne route plus que vers `campus-frontend` ; `ingress /: 200  ingress /api: 200`, **sans** nouvelle ouverture vers le backend. Mais `/actuator/health` répond encore : le frontend relaie `/actuator/` (`location /actuator/` de `frontend/nginx.conf`).

<details>
<summary>💬 Pour aller plus loin : 6 questions d'approfondissement</summary>

> **🕵️ Enquête** *(étape 2)* — le `port-forward` atteint encore le frontend, l'Ingress Controller non. Qu'est-ce que cela t'apprend sur le chemin d'un `port-forward` ?

> **🕵️ Enquête** *(étape 3)* — d'où le frontend accepte-t-il du trafic, et vers où peut-il en émettre ? Comment la politique reconnaît-elle le namespace `traefik` ?

> **🎭 Dans la peau de l'attaquant** *(étape 4)*
> 2. Tes NetworkPolicies filtrent par labels. Qui, dans le RBAC de l'atelier 06, peut modifier ces labels, et qu'en ferait-il ?

> **💥 Et si… Prometheus arrivait dans `monitoring` ?** *(étape 4)*
> 3. L'atelier 10 installera Prometheus dans `monitoring` pour collecter `/actuator/prometheus`. Quelle politique faudra-t-il ajouter ?

> **🕵️ Enquête** *(étape 5)*
> 1. Que faudrait-il modifier, et dans quel composant, pour fermer `/actuator` vers l'extérieur, tout en laissant Prometheus le collecter à l'atelier 10 ?

> **💥 Et si… tu avais plutôt ouvert `traefik` → backend ?** *(étape 5)*
> 2. Pourquoi cette correction (une option du chart) vaut-elle mieux qu'une NetworkPolicy qui ouvrirait `traefik` → backend ?

</details>

---

## Points clés

- Un conteneur n'est qu'un processus du nœud : `privileged`, `hostPID` et `hostPath` lui donnent le nœud entier.
- PSA s'introduit en douceur (`--dry-run=server`, puis `warn`/`audit`, puis `enforce`) ; `restricted` exige des protections **déclarées**.
- Durcir un `securityContext` impose de connaître l'image : UID réel, dossiers en écriture en `emptyDir`.
- Un namespace n'est pas une frontière réseau : refus par défaut dans les deux sens, DNS, puis chaque flux ouvert des deux côtés, prouvé par une matrice.

## Critères de validation

- [ ] Le namespace `campus` porte les labels `enforce`, `warn` et `audit` à `restricted` (`v1.30`), et le `label --dry-run=server` n'affiche aucun avertissement.
- [ ] Les trois composants tournent en `uid=101`, `10001` et `70`, avec `CapEff: 0000000000000000` et un système de fichiers en lecture seule.
- [ ] `kubectl get networkpolicy -n campus` liste 6 politiques, et la matrice donne 1, 3, 7 ouverts, les autres refusés.
- [ ] Après `backendDirect: false`, `campus_ingress` affiche `200` et `200`.

## Et après ?

L'atelier 08 ajoute le contrôle d'admission (Gatekeeper) ; l'atelier fil rouge du Module 3 te fait ensuite rédiger le modèle d'entreprise. Le starter de l'atelier 08 recrée l'état de fin de cet atelier.

<details>
<summary><strong>Nettoyage complet (si tu t'arrêtes ici)</strong></summary>

```bash
# Supprimer la release, le namespace campus et la démonstration
helm uninstall campus -n campus
kubectl delete namespace campus demo-evasion --ignore-not-found
```

Garde `~/campus-app/securite/` et `campus-chart/values-securise.yaml` : ce sont tes livrables.

</details>
