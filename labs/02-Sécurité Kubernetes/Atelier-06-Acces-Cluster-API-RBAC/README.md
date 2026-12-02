# Atelier 06 — Protéger l'accès au cluster : API server, Secrets et RBAC

**Objectifs pédagogiques**

- cartographier la surface d'attaque du control plane (API server, kubelet, etcd, identifiants) ;
- démontrer le vol d'un token de pod et la lecture d'un Secret dans etcd, puis chiffrer les Secrets au repos ;
- donner à chaque composant une identité dédiée sans token, et définir des rôles RBAC d'équipe, un accès nominatif court et une identité CI minimale.

**La règle :** aucune identité n'existe dans le cluster sans avoir été explicitement autorisée, et chacune ne reçoit que le strict nécessaire.

**Le contexte.** Tel que son chart le déploie, campus-app est une maison sans serrures : chaque pod porte un token de l'API server, le mot de passe PostgreSQL est stocké dans etcd sans que personne ait vérifié sous quelle forme, et n'importe quel binding posé « pour dépanner » ouvre le cluster. Cet atelier ferme les **portes d'accès** ; l'atelier 07 durcira les pods et le réseau, l'atelier 08 ajoutera le contrôle d'admission.

> **🖥️ Où taper les commandes ?**
> Sur **ton poste** : **PowerShell** sous Windows, **Terminal** sous macOS ou Linux. Tu pilotes le cluster AWS **à distance**, avec le kubeconfig de l'atelier 00. Reste dans le **dossier de l'atelier** : les filtres `jq` fournis sont dans `scripts/requetes/`.
> Quelques commandes se lancent **sur le nœud `k8s-control`** : tu y ouvres un shell de débogage avec `kubectl debug node/…`. Dans ce shell, tu es sur Ubuntu, en root : les commandes sont les mêmes pour tout le monde.
> Quand une commande du poste diffère, elle est donnée en deux variantes.

---

## Étape 0 — Préparer l'environnement

▶️ **À faire :** prépare ton environnement en cinq étapes :

1. Vérifie que le Learner Lab et les 3 nœuds sont démarrés (atelier 00, « Reprendre le travail »).
2. Ouvre un terminal à la racine de ton clone du dépôt de formation, et pointe `kubectl` sur le cluster (atelier 00, étape 7.3).
3. Va dans le dossier de l'atelier, lance les deux scripts, puis charge les variables du terminal :

**Windows (PowerShell)**

```powershell
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
$env:KUBECONFIG = "$PWD\labs\00-Installation-Cluster\terraform\kubeconfig.yaml"
# Aller dans le dossier de l'atelier
cd "labs\02-Sécurité Kubernetes\Atelier-06-Acces-Cluster-API-RBAC"
# Vérifier les outils du poste et l'accès au cluster
.\scripts\starter\01-installer-prerequis.ps1
# Déployer campus-app tel que livré et préparer ~/campus-app
.\scripts\starter\02-preparer-environnement.ps1
# Charger $APISERVER, $CTRL_IP et les fonctions campus_pf, campus_ingress
. .\scripts\starter\env.ps1
```

**Linux / macOS (Bash)**

```bash
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
export KUBECONFIG=$PWD/labs/00-Installation-Cluster/terraform/kubeconfig.yaml
# Aller dans le dossier de l'atelier
cd "labs/02-Sécurité Kubernetes/Atelier-06-Acces-Cluster-API-RBAC"
# Vérifier les outils du poste et l'accès au cluster
bash scripts/starter/01-installer-prerequis.sh
# Déployer campus-app tel que livré et préparer ~/campus-app
bash scripts/starter/02-preparer-environnement.sh
# Charger $APISERVER, $CTRL_IP et les fonctions campus_pf, campus_ingress
source scripts/starter/env.sh
```

4. Teste les deux accès à l'application :

```bash
# Accès par port-forward (http://localhost:8080)
campus_pf
# Accès par l'Ingress Traefik (NodePort 30080 de k8s-control, hôte campus.local)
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

**Résultat attendu :** `frontend: 200  api: 200`, puis `ingress /: 200  ingress /api: 200`.

> **⚠️ Dans chaque nouveau terminal**, redéfinis `KUBECONFIG` et recharge `env` (`. .\scripts\starter\env.ps1` ou `source scripts/starter/env.sh`). Relance `campus_pf` après chaque redéploiement : un port-forward reste attaché à un pod qui disparaît.

5. Ouvre `~/campus-app` dans **VS Code**. Le starter y a déposé les fichiers de l'atelier : `securite/serviceaccounts.yaml`, `securite/rbac-equipes.yaml`, `securite/rbac-ci.yaml`, `campus-chart/values-securise.yaml` et le dossier `securite/acces/`.

▶️ **À faire :** ouvre `campus-chart/values.yaml` et `campus-chart/templates/postgres.yaml` dans VS Code et repère où se trouve le mot de passe de la base, et comment il arrive jusqu'au pod.

<details>
<summary><strong>Repartir de zéro</strong></summary>

Relance `02-preparer-environnement` : il supprime tout ce que les ateliers 06 à 08 ont créé, sauvegarde `~/campus-app`, puis redéploie le chart tel que livré. Le chiffrement des Secrets au repos (exercice 2) est conservé : il est sans effet sur les autres ateliers.

</details>

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **🕵️ Enquête** *(étape 0)* — pendant le déploiement : dans `campus-chart/values.yaml` et `campus-chart/templates/postgres.yaml`, où se trouve le mot de passe de la base, et comment arrive-t-il jusqu'au pod ?

</details>

---

## Exercice 1 — Cartographier la surface d'attaque de l'API server

L'API server est la seule porte légitime du cluster. Autour de lui, trois portes à surveiller : le **kubelet** de chaque nœud (port 10250), **etcd** (2379/2380, il stocke tout, Secrets compris) et les **identifiants** (kubeconfig des humains, tokens des pods).

### Étape 1 — Lire les options de l'API server

▶️ **À faire :** affiche les options de sécurité de l'API server (un pod statique créé par kubeadm) :

```bash
# Options de l'API server qui touchent à l'authentification, l'autorisation, etcd et le chiffrement
kubectl -n kube-system get pod kube-apiserver-k8s-control -o json | jq -r --arg motif 'anonymous-auth|authorization-mode|enable-admission|etcd-|encryption-provider|secure-port|client-ca' -f scripts/requetes/options-apiserver.jq
```

**À observer :** `--authorization-mode=Node,RBAC`, `--enable-admission-plugins=NodeRestriction`, des certificats pour joindre etcd, **pas** de `--anonymous-auth` (défaut : `true`) et **pas** de `--encryption-provider-config`. Retiens ces deux absences.

### Étape 2 — Tester kubelet et etcd depuis le nœud

▶️ **À faire :** ouvre un shell sur `k8s-control`. Le pod de débogage monte le disque du nœud sur `/host`, et `chroot /host` t'y place :

```bash
# Ouvrir un shell root sur le nœud k8s-control (pod de débogage du nœud)
kubectl debug node/k8s-control -it --profile=sysadmin --image=ubuntu:24.04 -- chroot /host bash
```

▶️ **À faire :** dans ce shell (invite `root@k8s-control`), liste les ports en écoute, puis frappe à la porte du kubelet et d'etcd **sans certificat** :

```bash
# Ports du control plane en écoute
ss -tlnp | grep -E ':(6443|2379|2380|10250|10257|10259)\s'
# Kubelet sans certificat (attendu : Unauthorized)
curl -sk https://127.0.0.1:10250/pods ; echo
# etcd sans certificat (attendu : échec de la poignée TLS, code non nul)
curl -sk https://127.0.0.1:2379/version ; echo "code retour curl : $?"
# Réglages d'authentification et d'autorisation du kubelet
grep -A4 -E '^authentication:|^authorization:' /var/lib/kubelet/config.yaml
# Réglages d'authentification d'etcd
grep -E 'client-cert-auth|listen-client-urls' /etc/kubernetes/manifests/etcd.yaml
# Date d'expiration du certificat administrateur (le même que dans ton kubeconfig)
kubeadm certs check-expiration | grep -E 'CERTIFICATE|admin.conf'
# Quitter le shell du nœud
exit
```

**Résultats attendus :**
- kubelet répond `Unauthorized` (`anonymous.enabled: false`, autorisation `Webhook`) ;
- etcd refuse la poignée TLS (`--client-cert-auth=true`) ;
- controller-manager (10257) et scheduler (10259) n'écoutent que sur `127.0.0.1` ;
- `admin.conf` expire dans **un an**.

> **⭐ ⚖️ Tu tranches** — 1. Pourquoi etcd est-il la cible la plus précieuse du control plane ?
> A) Il exécute les conteneurs · B) Il contient tout l'état du cluster, Secrets compris, et le lire revient à tout lire sans passer par RBAC · C) Il est exposé sur Internet par défaut

### Étape 3 — Auditer l'accès anonyme et ton identité

▶️ **À faire :** appelle l'API server **sans aucun identifiant**, puis cherche qui accorde des droits aux anonymes :

> **🔮 Ton pari** — sans identifiant, la lecture des Secrets de `campus` renverra-t-elle `401` ou `403` ?

```bash
# Version du cluster, sans identifiant
curl -sk "$APISERVER/version" | jq -r .gitVersion
# Lecture des Secrets, sans identifiant
curl -sk "$APISERVER/api/v1/namespaces/campus/secrets" | jq '{code, message}'
# Droits de l'utilisateur anonyme
kubectl auth can-i --list --as=system:anonymous
# Liaisons RBAC qui visent les anonymes ou les non-authentifiés
kubectl get clusterrolebindings,rolebindings -A -o json | jq -r -f scripts/requetes/liaisons-anonymes.jq
# Ton identité
kubectl auth whoami
```

**Résultats attendus :**
- `/version` répond ;
- la lecture des Secrets renvoie **`403`** : la requête a été **authentifiée comme anonyme**, puis refusée par RBAC ;
- deux liaisons visent les anonymes : `system:public-info-viewer` (lecture de `/version`, `/healthz`…) et `kubeadm:bootstrap-signer-clusterinfo` (lecture de la ConfigMap `cluster-info` de `kube-public`, utile aux nœuds qui rejoignent le cluster). Toute autre ligne serait une faille ;
- tu es `kubernetes-admin`, du groupe `kubeadm:cluster-admins`.

> **⚠️ Ne pose pas `--anonymous-auth=false` sur ce cluster.** Les sondes de l'API server appellent `/livez` sans identifiant : elles recevraient un 401 et le kubelet redémarrerait l'API server en boucle. La bonne pratique ici : aucune liaison vers les anonymes hors `system:public-info-viewer`, et API server non exposé à Internet.

> **⭐ 🕵️ Enquête**
> 1. Pourquoi `403` et non `401` ? Qu'est-ce que cela t'apprend sur l'API server ?
>
> **⭐ 💥 Et si… ton kubeconfig administrateur fuitait demain ?**
> 3. Combien de temps l'attaquant reste-t-il administrateur, et pourquoi ne peux-tu pas « révoquer » ce certificat ?

<details>
<summary>💬 Pour aller plus loin : 3 questions d'approfondissement</summary>

> **🕵️ Enquête** *(étape 2)*
> 2. Quel réglage protège le kubelet, lequel protège etcd ? Que ferait un attaquant si l'un manquait ?

> **🎭 Dans la peau de l'attaquant** *(étape 2)*
> 3. Tu viens d'obtenir un shell root sur le control plane avec une seule commande `kubectl`. Quel droit RBAC le permet ? Qui doit le détenir ?

> **🎭 Dans la peau de l'attaquant** *(étape 3)*
> 2. Tu n'as aucun identifiant : quelles informations obtiens-tu déjà ?

</details>

---

## Exercice 2 — Voler un token, lire etcd, puis chiffrer les Secrets

### Étape 1 — Voler le token d'un pod campus-backend

Le chart ne précise aucun ServiceAccount : les pods utilisent `default`, et Kubernetes monte son token dans chacun.

▶️ **À faire :** joue l'attaquant qui exécute des commandes dans le backend : liste ce qui est monté, puis copie le token dans une variable de ton terminal :

**Windows (PowerShell)**

```powershell
# Fichiers montés par Kubernetes dans le pod (token, ca.crt, namespace)
kubectl exec -n campus deploy/campus-backend -- ls /var/run/secrets/kubernetes.io/serviceaccount/
# Exfiltrer le token dans une variable
$TOKEN = kubectl exec -n campus deploy/campus-backend -- cat /var/run/secrets/kubernetes.io/serviceaccount/token
```

**Linux / macOS (Bash)**

```bash
# Fichiers montés par Kubernetes dans le pod (token, ca.crt, namespace)
kubectl exec -n campus deploy/campus-backend -- ls /var/run/secrets/kubernetes.io/serviceaccount/
# Exfiltrer le token dans une variable
TOKEN=$(kubectl exec -n campus deploy/campus-backend -- cat /var/run/secrets/kubernetes.io/serviceaccount/token)
```

> **⚠️ Garde ce terminal ouvert** jusqu'à l'exercice 3 : il y vérifie que ce token volé est devenu inutilisable.

▶️ **À faire :** ouvre `scripts/requetes/jwt.jq`, puis décode le token avec ce filtre :

```bash
# Décoder le token : identité, pod, expiration
echo $TOKEN | jq -R -f scripts/requetes/jwt.jq
# Utiliser le token volé contre l'API, comme l'attaquant après exfiltration
curl -sk -H "Authorization: Bearer $TOKEN" "$APISERVER/api/v1/namespaces/campus/secrets" | jq '{code, message}'
```

**Résultat attendu :** `system:serviceaccount:campus:default`, le nom du pod, une expiration lointaine (jusqu'à un an : kubeadm prolonge les tokens montés, par compatibilité), puis `403`. Le token **fonctionne** (l'API sait qui tu es), mais `default` n'a presque aucun droit… pour l'instant.

▶️ **À faire :** simule l'erreur classique (un collègue donne `edit` au ServiceAccount `default` « pour qu'un outil de debug marche »), puis rejoue l'attaque :

```bash
# VOLONTAIREMENT NON SÉCURISÉ — donner edit au ServiceAccount partagé default
kubectl create rolebinding outil-debug --clusterrole=edit --serviceaccount=campus:default -n campus
# Lister les Secrets avec le token volé
curl -sk -H "Authorization: Bearer $TOKEN" "$APISERVER/api/v1/namespaces/campus/secrets" | jq -r '.items[].metadata.name'
# Lire le mot de passe PostgreSQL (le base64 se décode en une ligne)
curl -sk -H "Authorization: Bearer $TOKEN" "$APISERVER/api/v1/namespaces/campus/secrets/campus-postgres-secret" | jq -r '.data.POSTGRES_PASSWORD | @base64d'
```

**Résultat attendu :** la liste des Secrets, dont `campus-postgres-secret` **et** `sh.helm.release.v1.campus.v1` (la release Helm, qui contient toutes les values), puis le mot de passe en clair : `campus_secure_password`.

> **⭐ ⚖️ Tu tranches** — 1. Qu'est-ce qui a rendu le vol possible ?
> A) Le base64, trop faible · B) Un token monté sans besoin, plus un droit RBAC trop large sur le compte partagé `default` · C) Le backend en root

> **⚠️ Ne supprime pas tout de suite `outil-debug`** : l'exercice 3 commence par le **détecter**.

### Étape 2 — Lire le Secret directement dans etcd

▶️ **À faire :** ouvre un shell sur `k8s-control` :

```bash
# Ouvrir un shell root sur le nœud k8s-control
kubectl debug node/k8s-control -it --profile=sysadmin --image=ubuntu:24.04 -- chroot /host bash
```

▶️ **À faire :** dans ce shell, définis une fonction qui lit une clé d'etcd avec les certificats du control plane, puis cherche le mot de passe :

> **🔮 Ton pari** — dans etcd, trouveras-tu le mot de passe PostgreSQL en clair, encodé en base64, ou chiffré ?

```bash
# Lire une clé d'etcd avec le client etcdctl du pod etcd et les certificats du control plane
etcd_get() { kubectl --kubeconfig /etc/kubernetes/admin.conf -n kube-system exec etcd-k8s-control -- etcdctl --endpoints=https://127.0.0.1:2379 --cacert=/etc/kubernetes/pki/etcd/ca.crt --cert=/etc/kubernetes/pki/etcd/server.crt --key=/etc/kubernetes/pki/etcd/server.key get "$1" --print-value-only; }
# Le mot de passe apparaît-il en clair dans etcd ?
etcd_get /registry/secrets/campus/campus-postgres-secret | grep -a -o -E 'campus_secure_password|k8s:enc:[a-z]+:v1:[a-z0-9]+'
```

**Résultat attendu :** `campus_secure_password`, tel quel. Quiconque accède à etcd, au disque du control plane ou à une sauvegarde lit tous les Secrets.

▶️ **À faire :** reste dans ce shell pour l'étape 3.

### Étape 3 — Chiffrer les Secrets au repos dans etcd

L'API server lit une `EncryptionConfiguration` : le premier fournisseur sert à **écrire**, tous servent à **lire**. On place `secretbox` en tête, et `identity` (pas de chiffrement) en dernier pour relire les Secrets encore en clair.

▶️ **À faire :** toujours dans le shell du nœud, crée la configuration avec une clé aléatoire, et sauvegarde le manifest de l'API server :

```bash
# Le chiffrement est-il déjà en place (passage précédent) ?
if grep -q encryption-provider-config /etc/kubernetes/manifests/kube-apiserver.yaml; then echo "Chiffrement déjà configuré : passe à la vérification"; fi
# Dossier de la configuration de chiffrement
mkdir -p /etc/kubernetes/enc
# Écrire la configuration : secretbox avec une clé aléatoire de 32 octets, puis identity
cat > /etc/kubernetes/enc/encryption-config.yaml <<EOF
apiVersion: apiserver.config.k8s.io/v1
kind: EncryptionConfiguration
resources:
  - resources:
      - secrets
    providers:
      - secretbox:
          keys:
            - name: key1
              secret: $(head -c 32 /dev/urandom | base64)
      - identity: {}
EOF
# Lisible par root seulement
chmod 600 /etc/kubernetes/enc/encryption-config.yaml
# Sauvegarde du manifest, HORS de /etc/kubernetes/manifests (sinon le kubelet lancerait un second API server)
cp /etc/kubernetes/manifests/kube-apiserver.yaml /root/kube-apiserver.yaml.bak
```

▶️ **À faire :** prépare à part une copie modifiée du manifest, avec le drapeau, le montage et le volume, soit 8 lignes ajoutées :

```bash
# Ajouter le drapeau --encryption-provider-config, le montage et le volume (8 lignes)
awk '{ print } /^    - kube-apiserver$/ { print "    - --encryption-provider-config=/etc/kubernetes/enc/encryption-config.yaml" } /^    volumeMounts:$/ { print "    - mountPath: /etc/kubernetes/enc"; print "      name: enc"; print "      readOnly: true" } /^  volumes:$/ { print "  - hostPath:"; print "      path: /etc/kubernetes/enc"; print "      type: DirectoryOrCreate"; print "    name: enc" }' /root/kube-apiserver.yaml.bak > /tmp/kube-apiserver.yaml
# Vérifier : exactement 8 lignes ajoutées (>)
diff /root/kube-apiserver.yaml.bak /tmp/kube-apiserver.yaml
```

**Résultat attendu :** exactement 8 lignes `>`. Sinon, **ne copie pas** : appelle le formateur.

▶️ **À faire :** mets le manifest en place. Le kubelet redémarre aussitôt l'API server, et **ton shell se coupe** : c'est normal.

```bash
# Remplacer le manifest : l'API server redémarre avec le chiffrement
cp /tmp/kube-apiserver.yaml /etc/kubernetes/manifests/kube-apiserver.yaml
```

▶️ **À faire :** sur ton poste, attends le retour de l'API server (30 à 90 s), puis vérifie que l'option est active :

**Windows (PowerShell)**

```powershell
# Attendre que l'API server réponde de nouveau
while (-not (kubectl get --raw=/readyz 2>$null)) { 'API server en redémarrage…'; Start-Sleep 5 }
```

**Linux / macOS (Bash)**

```bash
# Attendre que l'API server réponde de nouveau
until kubectl get --raw=/readyz >/dev/null 2>&1; do echo "API server en redémarrage…"; sleep 5; done
```

```bash
# L'option de chiffrement est maintenant présente
kubectl -n kube-system get pod kube-apiserver-k8s-control -o json | jq -r --arg motif encryption -f scripts/requetes/options-apiserver.jq
# Le chiffrement ne s'applique qu'aux écritures : réécrire tous les Secrets existants
kubectl get secrets -A -o json | kubectl replace -f -
# Par l'API, le mot de passe se lit toujours en clair
kubectl get secret campus-postgres-secret -n campus -o go-template='{{.data.POSTGRES_PASSWORD | base64decode}}'
```

▶️ **À faire :** relis enfin etcd, dans un nouveau shell sur le nœud :

```bash
# Ouvrir un shell root sur le nœud k8s-control
kubectl debug node/k8s-control -it --profile=sysadmin --image=ubuntu:24.04 -- chroot /host bash
```

```bash
# Redéfinir la lecture d'etcd (nouveau shell)
etcd_get() { kubectl --kubeconfig /etc/kubernetes/admin.conf -n kube-system exec etcd-k8s-control -- etcdctl --endpoints=https://127.0.0.1:2379 --cacert=/etc/kubernetes/pki/etcd/ca.crt --cert=/etc/kubernetes/pki/etcd/server.crt --key=/etc/kubernetes/pki/etcd/server.key get "$1" --print-value-only; }
# Le Secret est-il chiffré dans etcd ?
etcd_get /registry/secrets/campus/campus-postgres-secret | grep -a -o -E 'campus_secure_password|k8s:enc:[a-z]+:v1:[a-z0-9]+'
# Quitter le shell du nœud
exit
```

Des messages `Conflict` pendant la réécriture sont sans gravité : d'autres composants modifiaient ces Secrets au même moment. Une erreur `connection … closed` signifie que l'API server redémarrait encore : relance la commande.

**Résultats attendus :** etcd ne contient plus que l'en-tête `k8s:enc:secretbox:v1:key1`. **Mais** `kubectl get secret` rend toujours le mot de passe : le chiffrement au repos protège etcd, ses sauvegardes et le disque, **pas l'API**. RBAC reste la barrière principale.

> **⚠️ L'API server ne revient pas après 3 minutes ?** `kubectl` ne répond plus, ni le shell de nœud : passe par SSH, depuis la racine du dépôt de formation (même commande en PowerShell et en Bash) : `ssh -i labs/00-Installation-Cluster/terraform/labsuser.pem ubuntu@$CTRL_IP 'sudo cp /root/kube-apiserver.yaml.bak /etc/kubernetes/manifests/kube-apiserver.yaml'`, puis préviens le formateur.

> **💡 Limite :** la clé est sur le disque du control plane, à côté d'etcd. En production, on la confie à un KMS externe (fournisseur `kms` v2).

> **⭐ 🪤 Question piège**
> 3. Contre quels scénarios ce chiffrement protège-t-il, et contre lesquels ne fait-il rien ?

<details>
<summary>💬 Pour aller plus loin : 4 questions d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)* — que fait ce filtre, étape par étape ? Pourquoi remplace-t-il `-` et `_` ?

> **🎭 Dans la peau de l'attaquant** *(étape 1)* — tu cherches un pod par où entrer.
> 2. Quels pods du namespace profitent du binding `outil-debug` ? Pourquoi est-ce pire que s'il visait un compte dédié ?

> **🎭 Dans la peau de l'attaquant** *(étape 3)*
> 1. Ton token volé fonctionnait avant même `outil-debug` (`403`, pas `401`). Pourquoi est-ce déjà un problème ?

> **💥 Et si… tu avais oublié la réécriture ?** *(étape 3)*
> 2. Pourquoi réécrire tous les Secrets après l'activation du chiffrement ?

</details>

---

## Exercice 3 — Auditer le RBAC et donner une identité dédiée à chaque composant

Une autorisation RBAC se lit en trois morceaux : **qui** (sujet), **quoi** (`Role` ou `ClusterRole`), **où** (`RoleBinding` = un namespace, `ClusterRoleBinding` = tout le cluster). RBAC ne sait pas « interdire » : il suffit de ne rien accorder.

### Étape 1 — Auditer les liaisons RBAC et supprimer la faille

▶️ **À faire :** ouvre `scripts/requetes/cluster-admin.jq` et `scripts/requetes/liaisons-sa-campus.jq`, et repère ce que cherche chacun de ces deux filtres.

▶️ **À faire :** lance les deux audits, puis regarde les droits de `default` :

```bash
# Qui détient cluster-admin ?
kubectl get clusterrolebindings -o json | jq -r -f scripts/requetes/cluster-admin.jq
# Quelles liaisons visent un ServiceAccount de campus ?
kubectl get rolebindings,clusterrolebindings -A -o json | jq -r -f scripts/requetes/liaisons-sa-campus.jq
# Que peut faire le ServiceAccount default de campus ?
kubectl auth can-i --list --as=system:serviceaccount:campus:default -n campus
```

**Résultat attendu :** `cluster-admin` n'est lié qu'à des groupes système, et la seconde requête révèle `RoleBinding campus/outil-debug -> ClusterRole/edit`.

▶️ **À faire :** supprime la faille, puis vérifie :

```bash
# Supprimer la liaison dangereuse
kubectl delete rolebinding outil-debug -n campus
# default peut-il encore lire les Secrets ? (attendu : no)
kubectl auth can-i get secrets -n campus --as=system:serviceaccount:campus:default
```

> **⭐ 🕵️ Enquête** — laquelle des requêtes a révélé la faille ? Pourquoi la première ne pouvait-elle pas la montrer ?

### Étape 2 — Créer des ServiceAccounts dédiés sans token

▶️ **À faire :** ouvre `~/campus-app/securite/serviceaccounts.yaml` dans VS Code.

> **⭐ 🕵️ Enquête**
> 1. Combien de comptes ce fichier crée-t-il ? Que signifie `automountServiceAccountToken: false` ?
> 2. Aucun de ces comptes n'a de droit. Pourquoi en créer un par composant quand même ?

▶️ **À faire :** valide-le contre l'API server, puis applique-le :

```bash
# Valider le manifest contre l'API server, sans rien créer
kubectl apply --dry-run=server -f $HOME/campus-app/securite/serviceaccounts.yaml
# Créer les trois ServiceAccounts
kubectl apply -f $HOME/campus-app/securite/serviceaccounts.yaml
```

### Étape 3 — Brancher les identités sur le chart et changer le mot de passe

Le starter a remplacé trois templates du chart par des versions **paramétrables** (et gardé les originaux dans `securite/origine/templates/`). Sans surcouche, elles rendent le même déploiement ; avec `values-securise.yaml`, elles durcissent.

▶️ **À faire :** compare l'original et la version paramétrable du backend (lignes `+` = ajoutées) :

```bash
# Ce que le template paramétrable ajoute au template d'origine
git diff --no-index $HOME/campus-app/securite/origine/templates/backend.yaml $HOME/campus-app/campus-chart/templates/backend.yaml
```

▶️ **À faire :** ouvre ensuite `~/campus-app/campus-chart/values-securise.yaml`, et `~/campus-app/securite/acces/db-password` (mot de passe aléatoire créé par le starter).

<details>
<summary><strong>💡 Indice : lire une condition Helm</strong></summary>

Les blocs `{{- with … }}` et `{{- if … }}` n'écrivent leur contenu que si la valeur existe. Une valeur absente ne produit aucune ligne, et Kubernetes applique son comportement par défaut.

</details>

▶️ **À faire :** valide le rendu contre l'API server, puis déploie avec la surcouche et le nouveau mot de passe (lu dans le fichier par `--set-file`) :

```bash
# Se placer dans ta copie de l'application (popd ramène ensuite dans le dossier de l'atelier)
pushd ~/campus-app
# Contrôler la syntaxe du chart avec la surcouche
helm lint campus-chart -f campus-chart/values-securise.yaml
# Rendre le chart et le valider contre l'API server, sans rien modifier
helm template campus campus-chart -n campus -f campus-chart/values-securise.yaml --set-file database.credentials.password=securite/acces/db-password | kubectl apply --dry-run=server -n campus -f -
# Déployer : identités dédiées et nouveau mot de passe
helm upgrade campus campus-chart -n campus -f campus-chart/values-securise.yaml --set-file database.credentials.password=securite/acces/db-password
# Revenir dans le dossier de l'atelier
popd
# Attendre PostgreSQL (il repart sur une base vierge, avec le nouveau mot de passe)
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
# Relancer le backend pour qu'il se reconnecte à la nouvelle base
kubectl rollout restart deploy/campus-backend -n campus
# Attendre le backend, puis le frontend
kubectl rollout status deploy/campus-backend -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s
# Rouvrir l'accès à l'application
campus_pf
```

Les avertissements `missing the kubectl.kubernetes.io/last-applied-configuration annotation` du dry-run sont normaux. Les chemins sont relatifs à `~/campus-app` : sous Windows, Helm lit mal un chemin complet dans `--set-file`. **Résultat attendu :** `frontend: 200  api: 200`.

> **💡 Retiens cette commande `helm upgrade`** (surcouche et `--set-file`) : sans le `--set-file`, Helm remettrait le mot de passe de `values.yaml`. Tu la retrouveras aux ateliers 07 et 08.

▶️ **À faire :** vérifie que le token a disparu des pods, et que le token volé est mort avec son pod :

```bash
# Plus de token monté dans le backend (attendu : No such file or directory)
kubectl exec -n campus deploy/campus-backend -- ls /var/run/secrets/kubernetes.io/serviceaccount/
# Chaque pod a son ServiceAccount dédié
kubectl get pods -n campus -o custom-columns=POD:.metadata.name,SA:.spec.serviceAccountName
# Le token volé à l'exercice 2 (attendu : 401)
curl -sk -H "Authorization: Bearer $TOKEN" "$APISERVER/api/v1/namespaces/campus/secrets" | jq '{code, message}'
```

> **⭐ 🕵️ Enquête**
> 1. Le token volé reçoit `401` et non plus `403`. Qu'est-ce qui a changé ?
> 2. Le Secret `sh.helm.release.v1.campus.v2` existe-t-il ? Que contient-il désormais, et qui peut le lire ?

<details>
<summary><strong>💡 Indice : <code>rollout status</code> reste bloqué</strong></summary>

Une coupure réseau entre ton poste et le cluster peut figer le suivi, alors que le déploiement est terminé. Interromps-le (Ctrl+C), puis vérifie avec `kubectl get pods -n campus`.

</details>

<details>
<summary><strong>💡 Indice : <code>api: 502</code> ou backend en <code>CrashLoopBackOff</code></strong></summary>

Attends une minute et relance `campus_pf`. Un `api: 500` : le backend s'est connecté avant la base, relance-le (`kubectl rollout restart deploy/campus-backend -n campus`). `password authentication failed` : le `helm upgrade` a été lancé sans le `--set-file`.

</details>

<details>
<summary>💬 Pour aller plus loin : 4 questions d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)* — que cherche chacun de ces deux filtres ?

> **🕵️ Enquête** *(étape 3)*
> 1. Dans le template, quelle ligne choisit le ServiceAccount ? Que se passe-t-il si `backend.serviceAccountName` est vide ?
> 2. Quelle valeur prend `automountServiceAccountToken` sans surcouche ? Pourquoi ce choix garde-t-il le chart d'origine intact ?

> **💥 Et si… tu poussais tout `~/campus-app` sur GitHub ?** *(étape 3)*
> 3. Pourquoi `values-securise.yaml` peut-il être versionné, et pas `securite/acces/db-password` ?

</details>

---

## Exercice 4 — Rôles d'équipe, accès nominatif et identité CI

### Étape 1 — Définir des rôles d'équipe et les tester

▶️ **À faire :** ouvre `~/campus-app/securite/rbac-equipes.yaml`.

▶️ **À faire :** applique-le :

```bash
# Valider puis créer les rôles et liaisons d'équipe
kubectl apply --dry-run=server -f $HOME/campus-app/securite/rbac-equipes.yaml
kubectl apply -f $HOME/campus-app/securite/rbac-equipes.yaml
```

▶️ **À faire :** teste les droits en **empruntant l'identité** d'alice (développeuse) et de bob (ops) :

**Windows (PowerShell)**

```powershell
# alice (groupe campus-devs) : 4 tests dans campus
foreach ($t in 'list pods', 'get secrets', 'create pods --subresource=exec', 'patch deployments') { "alice  $t : " + (kubectl auth can-i ($t -split ' ') -n campus --as=alice --as-group=campus-devs) }
# alice dans un autre namespace
"alice  list pods (ns default) : " + (kubectl auth can-i list pods -n default --as=alice --as-group=campus-devs)
# bob (groupe campus-ops) : 5 tests dans campus
foreach ($t in 'patch deployments', 'patch deployments --subresource=scale', 'delete pods', 'get secrets', 'create rolebindings') { "bob    $t : " + (kubectl auth can-i ($t -split ' ') -n campus --as=bob --as-group=campus-ops) }
```

**Linux / macOS (Bash)**

```bash
# alice (groupe campus-devs) : 4 tests dans campus
for t in "list pods" "get secrets" "create pods --subresource=exec" "patch deployments"; do echo "alice  $t : $(kubectl auth can-i $t -n campus --as=alice --as-group=campus-devs)"; done
# alice dans un autre namespace
echo "alice  list pods (ns default) : $(kubectl auth can-i list pods -n default --as=alice --as-group=campus-devs)"
# bob (groupe campus-ops) : 5 tests dans campus
for t in "patch deployments" "patch deployments --subresource=scale" "delete pods" "get secrets" "create rolebindings"; do echo "bob    $t : $(kubectl auth can-i $t -n campus --as=bob --as-group=campus-ops)"; done
```

**Résultats attendus :** alice `yes` seulement pour `list pods` dans `campus` ; bob `yes` pour les deux `patch` et `delete pods`, `no` pour `get secrets` et `create rolebindings`.

> **⚠️ Piège : `kubectl auth can-i create pods/exec` ne teste pas `exec`.** Pour `kubectl`, `pods/exec` signifie « le pod **nommé** `exec` ». Une sous-ressource (`exec`, `log`, `scale`) se teste avec `--subresource=…`.

> **⭐ ⚖️ Tu tranches** — pourquoi ne pas donner le ClusterRole `edit` aux ops ?
> A) `edit` n'existe que pour les ServiceAccounts · B) `edit` donne aussi les Secrets, `pods/exec` et la création de pods · C) `edit` s'applique forcément à tous les namespaces

### Étape 2 — Créer un accès nominatif et court pour alice

Plutôt que de partager le kubeconfig administrateur, alice reçoit un certificat individuel, signé par le cluster, valable 8 heures.

▶️ **À faire :** ouvre `~/campus-app/securite/acces/creer-csr-alice.sh`.

▶️ **À faire :** lance le script dans un conteneur Alpine (il contient `openssl`), puis soumets la demande au cluster et approuve-la :

```bash
# Générer la clé, la CSR et le manifest alice-csr.yaml (openssl dans un conteneur)
docker run --rm -v "$HOME/campus-app/securite/acces:/w" alpine:3.20 sh /w/creer-csr-alice.sh
# Supprimer une éventuelle demande d'un passage précédent (son certificat ne correspondrait pas à la nouvelle clé)
kubectl delete csr alice --ignore-not-found
# Soumettre la demande de certificat au cluster
kubectl apply -f $HOME/campus-app/securite/acces/alice-csr.yaml
# L'approuver (rôle d'administrateur)
kubectl certificate approve alice
# État de la demande (attendu : Approved,Issued ; durée 8h)
kubectl get csr alice
```

▶️ **À faire :** enregistre dans des fichiers le certificat signé d'alice et la CA du cluster :

**Windows (PowerShell)**

```powershell
# Certificat signé d'alice (décodé du base64)
kubectl get csr alice -o go-template='{{.status.certificate | base64decode}}' | Out-File -Encoding ascii $HOME/campus-app/securite/acces/alice.crt
# Certificat de la CA du cluster (publié dans chaque namespace)
kubectl get configmap kube-root-ca.crt -n campus -o jsonpath='{.data.ca\.crt}' | Out-File -Encoding ascii $HOME/campus-app/securite/acces/ca.crt
```

**Linux / macOS (Bash)**

```bash
# Certificat signé d'alice (décodé du base64)
kubectl get csr alice -o go-template='{{.status.certificate | base64decode}}' > $HOME/campus-app/securite/acces/alice.crt
# Certificat de la CA du cluster (publié dans chaque namespace)
kubectl get configmap kube-root-ca.crt -n campus -o jsonpath='{.data.ca\.crt}' > $HOME/campus-app/securite/acces/ca.crt
```

▶️ **À faire :** construis son kubeconfig, sans aucun élément de ton identité administrateur, puis teste-le :

```bash
# Le cluster : adresse de l'API et CA
kubectl config set-cluster campus --server=$APISERVER --certificate-authority=$HOME/campus-app/securite/acces/ca.crt --embed-certs=true --kubeconfig=$HOME/campus-app/securite/acces/alice.kubeconfig
# L'identité : certificat et clé d'alice
kubectl config set-credentials alice --client-certificate=$HOME/campus-app/securite/acces/alice.crt --client-key=$HOME/campus-app/securite/acces/alice.key --embed-certs=true --kubeconfig=$HOME/campus-app/securite/acces/alice.kubeconfig
# Le contexte : alice sur le cluster campus, namespace campus
kubectl config set-context alice@campus --cluster=campus --user=alice --namespace=campus --kubeconfig=$HOME/campus-app/securite/acces/alice.kubeconfig
# Activer ce contexte
kubectl config use-context alice@campus --kubeconfig=$HOME/campus-app/securite/acces/alice.kubeconfig
# Qui suis-je avec ce kubeconfig ?
kubectl --kubeconfig=$HOME/campus-app/securite/acces/alice.kubeconfig auth whoami
# Lister les pods de campus (autorisé)
kubectl --kubeconfig=$HOME/campus-app/securite/acces/alice.kubeconfig get pods
# Lire les Secrets (attendu : Forbidden)
kubectl --kubeconfig=$HOME/campus-app/securite/acces/alice.kubeconfig get secrets
# Lister les pods de kube-system (attendu : Forbidden)
kubectl --kubeconfig=$HOME/campus-app/securite/acces/alice.kubeconfig get pods -n kube-system
```

**Résultats attendus :** `alice` / `campus-devs` ; la liste des pods ; `Forbidden` pour les Secrets et pour `kube-system`.

> **⚠️ `~/campus-app/securite/acces/` contient des clés privées et un mot de passe** : ne le versionne jamais.

> **⭐ ⚖️ Tu tranches** — 3. Pourquoi 8 heures plutôt qu'un an ?
> A) Kubernetes refuse les certificats de plus de 8 heures · B) Un certificat ne se révoque pas : une durée courte borne la fenêtre d'une fuite · C) Pour alléger l'API server

### Étape 3 — Déléguer un accès minimal à la chaîne CI

Une chaîne CI n'est pas une personne : elle reçoit un **ServiceAccount** et un jeton court.

▶️ **À faire :** ouvre `~/campus-app/securite/rbac-ci.yaml`.

▶️ **À faire :** applique-le, puis audite ses droits :

```bash
# Valider puis créer l'identité CI et son rôle
kubectl apply --dry-run=server -f $HOME/campus-app/securite/rbac-ci.yaml
kubectl apply -f $HOME/campus-app/securite/rbac-ci.yaml
# Tous les droits du compte CI dans campus
kubectl auth can-i --list -n campus --as=system:serviceaccount:campus:campus-ci-deployer
```

**Windows (PowerShell)**

```powershell
# Les refus qui comptent
foreach ($t in 'patch deployments', 'get secrets', 'create pods', 'create pods --subresource=exec', 'create rolebindings', 'delete deployments') { "ci  $t : " + (kubectl auth can-i ($t -split ' ') -n campus --as=system:serviceaccount:campus:campus-ci-deployer) }
```

**Linux / macOS (Bash)**

```bash
# Les refus qui comptent
for t in "patch deployments" "get secrets" "create pods" "create pods --subresource=exec" "create rolebindings" "delete deployments"; do echo "ci  $t : $(kubectl auth can-i $t -n campus --as=system:serviceaccount:campus:campus-ci-deployer)"; done
```

**Résultat attendu :** `yes` uniquement pour `patch deployments`.

▶️ **À faire :** émets un jeton de 10 minutes, comme le ferait le pipeline au moment du déploiement :

**Windows (PowerShell)**

```powershell
# Jeton de 10 minutes pour le compte CI
$T = kubectl create token campus-ci-deployer -n campus --duration=10m
```

**Linux / macOS (Bash)**

```bash
# Jeton de 10 minutes pour le compte CI
T=$(kubectl create token campus-ci-deployer -n campus --duration=10m)
```

▶️ **À faire :** utilise-le avec un kubeconfig **vide** (`vide.kubeconfig`) : la commande n'utilise alors que le jeton CI, jamais ton identité administrateur :

```bash
# Décoder le jeton : identité et expiration
echo $T | jq -R -f scripts/requetes/jwt.jq
# Qui suis-je avec ce jeton ?
kubectl --kubeconfig=$HOME/campus-app/securite/acces/vide.kubeconfig --server=$APISERVER --certificate-authority=$HOME/campus-app/securite/acces/ca.crt --token=$T -n campus auth whoami
# Livrer une nouvelle version du frontend (simulation côté serveur : rien n'est modifié)
kubectl --kubeconfig=$HOME/campus-app/securite/acces/vide.kubeconfig --server=$APISERVER --certificate-authority=$HOME/campus-app/securite/acces/ca.crt --token=$T -n campus set image deploy/campus-frontend frontend=regaieg/campus:frontend-1.0.1 --dry-run=server -o name
# Lire les Secrets (attendu : Forbidden)
kubectl --kubeconfig=$HOME/campus-app/securite/acces/vide.kubeconfig --server=$APISERVER --certificate-authority=$HOME/campus-app/securite/acces/ca.crt --token=$T -n campus get secrets
```

**Résultats attendus :** `system:serviceaccount:campus:campus-ci-deployer`, une expiration dans 10 minutes, `deployment.apps/campus-frontend`, puis `Forbidden`.

> **💡 Pourquoi `kubectl set image` et pas `helm upgrade` dans la CI ?** Helm range chaque release dans un **Secret** du namespace : un pipeline Helm doit donc lire et écrire les Secrets de `campus`, y compris celui de la base.

> **⭐ 🎭 Dans la peau de l'attaquant** — tu as pris la main sur le pipeline.
> 1. Avec `patch deployments`, que pourrait faire exécuter le compte CI, et à quel Secret accéder ? Quels contrôles des ateliers 07 et 08 réduisent ce risque ?

<details>
<summary>💬 Pour aller plus loin : 8 questions d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)*
> 1. Quels droits reçoivent les développeurs (`campus-devs`) ? Et les ops (`campus-ops`) ?
> 2. Pourquoi ni l'un ni l'autre n'a `secrets` ni `pods/exec` ?

> **🕵️ Enquête** *(étape 2)*
> 1. Qu'est-ce qui fait d'alice un membre du groupe `campus-devs` ?
> 2. Que fixe `expirationSeconds: 28800` ?

> **🎭 Dans la peau de l'attaquant** *(étape 2)* — tu es bob, et tu veux la base.
> 1. bob ne peut pas `get secrets`, mais il peut `patch deployments`. Comment pourrait-il quand même obtenir le mot de passe PostgreSQL ?

> **💥 Et si… ?** *(étape 2)*
> 2. Que se passerait-il si quelqu'un signait une CSR avec `O=system:masters` ?

> **🕵️ Enquête** *(étape 3)* — quels verbes ce rôle accorde-t-il, sur quelles ressources ? Pourquoi `patch` sur les Deployments, mais pas `create` sur les pods ?

> **💥 Et si… le journal du pipeline fuitait ?** *(étape 3)*
> 2. Le jeton expire en 10 minutes. Qu'est-ce que cela change ?

</details>

---

## Points clés

- L'API server est la seule porte légitime : kubelet et etcd exigent des certificats, et toute requête passe par authentification → autorisation → admission.
- Un Secret n'est que du base64 : RBAC est la vraie barrière ; le chiffrement au repos protège etcd et ses sauvegardes.
- Un ServiceAccount dédié par composant, sans token monté : un pod compromis ne détient aucune clé du cluster.
- Un accès humain est nominatif et court ; une chaîne CI reçoit un compte limité et un jeton de quelques minutes.

## Critères de validation

- [ ] Dans etcd, `campus-postgres-secret` commence par `k8s:enc:secretbox:v1:key1`.
- [ ] `outil-debug` n'existe plus, et `default` ne peut plus `get secrets` dans `campus`.
- [ ] Le backend n'a plus de token monté, et le token volé reçoit `401`.
- [ ] bob : `no` pour `get secrets`, `yes` pour `patch deployments`.
- [ ] Le kubeconfig d'alice affiche `alice` / `campus-devs`.
- [ ] `campus_pf` → `frontend: 200  api: 200`, avec le mot de passe de `securite/acces/db-password`.
- [ ] Le compte CI : `yes` pour `patch deployments`, `no` pour `get secrets` et `create pods`.

## Et après ?

L'atelier 07 durcit les pods et cloisonne le réseau. Son starter recrée l'état de fin de cet atelier (sauf le chiffrement etcd et le certificat d'alice, inutiles pour lui).

<details>
<summary><strong>Nettoyage complet (si tu t'arrêtes ici)</strong></summary>

```bash
# Supprimer la release et le namespace campus
helm uninstall campus -n campus
kubectl delete namespace campus --ignore-not-found
# Supprimer la demande de certificat d'alice
kubectl delete csr alice --ignore-not-found
# Supprimer les pods de débogage du nœud terminés
kubectl delete pods -n default --field-selector=status.phase==Succeeded
```

Le chiffrement des Secrets au repos est **conservé** : il est sans effet sur les autres ateliers.

</details>
