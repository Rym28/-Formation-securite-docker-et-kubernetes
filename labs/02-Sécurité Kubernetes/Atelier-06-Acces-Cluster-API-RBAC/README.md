# Atelier 06 — Protéger l'accès au cluster : API server, Secrets et RBAC

> **Module Dawan : 3 — Renforcer la sécurité d'un cluster Kubernetes** · **Objectifs visés : 1 et 2** · **Jour 2** · **Durée : ≈ 90 min**

## Objectifs pédagogiques

- Tu sauras **cartographier** la surface d'attaque du control plane (API server, kubelet, etcd, kubeconfig, tokens) et vérifier que chaque porte exige une authentification.
- Tu sauras **démontrer** le vol d'un token de ServiceAccount depuis un pod compromis, puis la lecture d'un Secret en clair dans etcd.
- Tu sauras **chiffrer** les Secrets au repos dans etcd et prouver que le chiffrement est effectif.
- Tu sauras **remplacer** le ServiceAccount `default` par des comptes dédiés sans token, et **définir** des rôles RBAC d'équipe vérifiés avec `kubectl auth can-i`.
- Tu sauras **délivrer** un accès nominatif et court (certificat de 8 heures) à la place du kubeconfig administrateur.

**La règle : aucune identité n'existe dans le cluster sans avoir été explicitement autorisée, et chacune ne reçoit que le strict nécessaire ; tout le reste est refusé par défaut.**

## Contexte métier

Le Campus Summer Portal tourne sur le cluster de l'Université Horizon, mais tel que son chart le déploie, c'est une maison sans serrures : chaque pod porte une clé de l'API server (son token de ServiceAccount), le mot de passe PostgreSQL dort en clair dans etcd, le backend s'exécute en root et n'importe quel pod du cluster peut frapper directement à la porte de la base. Il suffit d'une faille dans le frontend, ou d'un `RoleBinding` posé « pour dépanner », pour que l'attaquant passe d'un conteneur à la base, puis au cluster.

Hier (ateliers 01 à 05), tu as sécurisé les images et leur exécution avec Docker. Aujourd'hui, tu passes au cluster. Cet atelier ferme les **portes d'accès** (API server, Secrets, identités) ; l'atelier 07 durcira les pods et le réseau, l'atelier 08 ajoutera le contrôle d'admission et ton modèle d'entreprise.

### Le fil rouge — Campus Summer Portal

Le navigateur appelle le **frontend NGINX**, qui sert le site statique et relaie `/api/*` et `/actuator/*` vers le **backend Spring Boot** ; le backend lit et écrit dans **PostgreSQL**. Le chart `campus-chart/` déploie les trois dans le namespace `campus`, avec un Secret `campus-postgres-secret`.

| Composant | Image utilisée par le chart | Port | Points d'attention |
| :--- | :--- | :--- | :--- |
| `campus-frontend` (2 réplicas) | `regaieg/campus:frontend-1.0.0` (base `nginxinc/nginx-unprivileged:1.27-alpine`, UID 101) | 8080 | Bon exemple : déjà non-root |
| `campus-backend` (2 réplicas) | `regaieg/campus:backend-1.0.0` (base `eclipse-temurin:21-jre`, **sans `USER` : root**) | 8080 | `/api/dashboard`, `/api/departments`, `/api/internships`, `/api/applications` ; `/actuator/health` (`show-details: always`), `/actuator/prometheus` |
| `campus-postgres` (1 réplica) | `postgres:16-alpine` | 5432 | Mot de passe `campus_secure_password` dans `values.yaml`, données sur `emptyDir` |

Ce que le chart d'origine ne fait pas, et que tu vas corriger au fil des ateliers 06 à 08 : aucun ServiceAccount dédié (token monté par défaut), aucun `securityContext`, aucune NetworkPolicy, aucun contrôle d'admission, Secret non chiffré dans etcd.

---

> **Mode d'emploi**
> - Toutes les commandes sont données : copie-les telles quelles, dans l'ordre. Les manifests longs sont **fournis** (`manifests/` ou `scripts/starter/fichiers/`) : lis-les avant de les appliquer.
> - Les blocs **« ❓ À toi de répondre »** contiennent les questions : réponds **pendant les attentes** (démarrage du backend, rollouts, installation d'un chart), sur papier ou dans `~/campus-app/securite/notes-atelier.md`. Le formateur les reprend au débriefing.
> - Les **indices** sont repliés : ouvre-les seulement si tu bloques plus de 3 minutes.
> - Chaque exercice suit la même démarche : **constater la faille → la mesurer → la corriger → prouver la correction**.

## Étape 0 — Préparer l'environnement (≈ 10 min)

Cet atelier est **indépendant** : tu pars d'un déploiement **propre** de campus-app, tel que livré (non durci), que tu aies fait les ateliers précédents ou non. Le dossier `scripts/starter/` de l'atelier prépare tout :

| Fichier | Contenu |
| :--- | :--- |
| `scripts/starter/01-installer-prerequis.sh` | Vérifie `kubectl`, `helm`, `curl`, `ssh` et l'accès au cluster ; installe `jq` et `openssl` s'ils manquent (aucun scanner n'est nécessaire ici) ; signale si l'Ingress Controller Traefik (namespace `traefik`) ne tourne pas. |
| `scripts/starter/02-preparer-environnement.sh` | Vérifie Calico, supprime les restes d'un passage précédent des ateliers 06 à 08 (release `campus`, namespaces et rôles du modèle, CSR, contraintes Gatekeeper), remet le chart **d'origine** dans `~/campus-app` (en **sauvegardant** ton travail existant dans `~/campus-app.sauvegarde-<date>`), déploie la release `campus` (avec son Ingress `campus.local`), puis vérifie l'application, l'Ingress et l'accès SSH à `k8s-control`. |
| `scripts/starter/env.sh` | À **sourcer** : définit `APISERVER`, `CTRL_IP`, `CLE_SSH` (clé SSH vers `k8s-control`, cherchée automatiquement), `NODE_IP` et les fonctions `campus_pf` (accès par `port-forward`) et `campus_ingress` (accès par l'Ingress Controller). |

**Environnement.** Cluster kubeadm de l'atelier 00 (1 control plane `k8s-control`, 2 workers, Kubernetes v1.30, CNI Calico, Ingress Controller Traefik en NodePort 30080 dans le namespace `traefik`). Tu pilotes le cluster depuis ta **machine de lab** (`bootstrap`). Quelques commandes des exercices 1 et 2 se lancent **sur `k8s-control` en SSH** : elles sont signalées par le commentaire `# Sur k8s-control`.

Place-toi dans le dossier de l'atelier (dans le clone du dépôt de formation, `~/formation`), puis lance les deux scripts et charge les variables :

```bash
cd ~/formation/"labs/02-Sécurité Kubernetes/Atelier-06-Acces-Cluster-API-RBAC"
bash scripts/starter/01-installer-prerequis.sh
bash scripts/starter/02-preparer-environnement.sh
source scripts/starter/env.sh
campus_pf
campus_ingress
ssh -i "$CLE_SSH" ubuntu@"$CTRL_IP" hostname
```

> Résultat attendu : le premier script affiche les 3 nœuds `Ready` et `contrôleur Traefik : Running` ; le second se termine par `==> Environnement prêt pour l'atelier 06` ; puis `frontend: 200  api: 200`, `ingress /: 200  ingress /api: 200` et `k8s-control`.

> **⚠️ Dans chaque nouveau terminal**, recharge les variables et les fonctions : `source ~/formation/"labs/02-Sécurité Kubernetes/Atelier-06-Acces-Cluster-API-RBAC/scripts/starter/env.sh"`. Relance `campus_pf` après chaque redéploiement : un `port-forward` reste attaché à un pod qui disparaît.

<details>
<summary><strong>💡 Indice : <code>cd</code> échoue (dossier introuvable)</strong></summary>

Le dépôt de formation a été cloné ailleurs que dans `~/formation`. Retrouve-le : `find ~ -maxdepth 3 -type d -name campus-app -not -path "*/campus-app/*"` affiche `<racine du clone>/campus-app` (ignore ta copie `~/campus-app`). Remplace `~/formation` par cette racine dans la commande `cd`. Les scripts, eux, se localisent tout seuls.

</details>

<details>
<summary><strong>💡 Indice : <code>CLE_SSH</code> est vide ou le SSH échoue</strong></summary>

`env.sh` cherche `labsuser.pem` dans le dépôt de formation et dans ton répertoire personnel. S'il ne la trouve pas, demande la clé au formateur, puis `export CLE_SSH=/chemin/vers/labsuser.pem`. Vérifie ses droits : `ls -l "$CLE_SSH"` doit afficher `-r--------` ou `-rw-------` (sinon `chmod 400 "$CLE_SSH"`). Si `CTRL_IP` est vide, tu as ouvert un nouveau terminal sans recharger `env.sh`.

</details>

**Pendant le déploiement** (2 à 5 min, le temps que Spring Boot démarre), lis la section « Le fil rouge » ci-dessus et repère, dans `~/campus-app/campus-chart/values.yaml` et `templates/postgres.yaml`, où se trouve le mot de passe de la base et comment il arrive jusqu'au pod.

<details>
<summary><strong>Repartir de zéro</strong></summary>

Relance simplement le script de préparation : il supprime le namespace `campus` et tout ce que les ateliers 06 à 08 ont créé, sauvegarde ta copie si elle a changé, puis redéploie le chart d'origine.

```bash
bash scripts/starter/02-preparer-environnement.sh
source scripts/starter/env.sh
```

Pour tout supprimer sans redéployer :

```bash
pkill -f "port-forward svc/campus-frontend" 2>/dev/null || true
helm uninstall campus -n campus 2>/dev/null || true
kubectl delete namespace campus demo-evasion --ignore-not-found
kubectl delete namespace -l cree-par=securite-kubernetes --ignore-not-found
kubectl delete clusterrole,clusterrolebinding,csr -l cree-par=securite-kubernetes --ignore-not-found
```

Le **chiffrement des Secrets au repos** (exercice 2, étape 3) n'est pas annulé : c'est voulu, il est sans effet sur les autres ateliers, et l'étape 3 détecte qu'il est déjà en place.

</details>

---

## Exercice 1 — Cartographier la surface d'attaque de l'API server (≈ 15 min)

> **Ce que tu vas comprendre :** l'API server est la seule porte légitime du cluster ; kubelet et etcd n'ouvrent qu'aux porteurs de certificats, et l'accès anonyme n'est retenu que par RBAC.

L'API server est le cerveau du cluster : tout passe par lui (créer un pod, lire un Secret, modifier RBAC). Autour de lui, trois portes à surveiller : le **kubelet** de chaque nœud (port 10250, il exécute les conteneurs), **etcd** (ports 2379/2380, il stocke tout l'état du cluster, Secrets compris) et les **identifiants** qui ouvrent l'API (kubeconfig des humains, tokens des pods).

### Étape 1 — Cartographier la surface d'attaque du control plane

**Objectif :** identifier les ports exposés par le control plane et vérifier que chacun exige une authentification.

Lis les options de lancement de l'API server (pod statique créé par kubeadm) :

```bash
kubectl -n kube-system get pod kube-apiserver-k8s-control \
  -o jsonpath='{range .spec.containers[0].command[*]}{@}{"\n"}{end}' \
  | grep -E "anonymous-auth|authorization-mode|enable-admission|etcd-|encryption-provider|secure-port|client-ca"
```

> À observer : `--authorization-mode=Node,RBAC`, `--enable-admission-plugins=NodeRestriction`, des certificats pour joindre etcd (`--etcd-cafile`, `--etcd-certfile`), **pas** de `--anonymous-auth` (valeur par défaut : `true`) et **pas** de `--encryption-provider-config`. Retiens ces deux absences.

Sur le control plane, liste les ports en écoute et teste kubelet et etcd sans certificat :

```bash
# Sur k8s-control
ssh -i "$CLE_SSH" ubuntu@"$CTRL_IP"
sudo ss -tlnp | grep -E ':(6443|2379|2380|10250|10257|10259)\s'
curl -sk https://127.0.0.1:10250/pods ; echo
curl -sk https://127.0.0.1:2379/version ; echo "code retour curl : $?"
sudo grep -A4 -E '^authentication:|^authorization:' /var/lib/kubelet/config.yaml
sudo grep -E 'client-cert-auth|listen-client-urls' /etc/kubernetes/manifests/etcd.yaml
exit
```

> Résultats attendus :
> - kubelet (10250) répond `Unauthorized` : `anonymous.enabled: false` et autorisation `Webhook` (le kubelet demande à l'API server si l'appelant a le droit) ;
> - etcd (2379) refuse la poignée de main TLS (code retour curl non nul) : `--client-cert-auth=true`, seul un porteur d'un certificat signé par la CA etcd entre ;
> - controller-manager (10257) et scheduler (10259) n'écoutent que sur `127.0.0.1`.

> **❓ À toi de répondre**
> 1. Pourquoi etcd est-il la cible la plus précieuse du control plane ? A) Parce qu'il exécute les conteneurs ; B) Parce qu'il contient tout l'état du cluster, Secrets compris, et que le lire revient à tout lire sans passer par RBAC ; C) Parce qu'il est exposé sur Internet par défaut. Justifie ton choix.
> 2. D'après ce que tu viens d'observer (`ss`, `curl` sur 10250 et 2379), quel réglage protège le kubelet et lequel protège etcd ? Que pourrait faire un attaquant si l'un d'eux manquait ?

### Étape 2 — Auditer l'accès anonyme et le kubeconfig

**Objectif :** mesurer ce qu'un inconnu et ce qu'un porteur du kubeconfig peuvent faire.

Appelle l'API server sans aucun identifiant :

```bash
curl -sk "$APISERVER/version" | jq -r .gitVersion
curl -sk "$APISERVER/api/v1/namespaces/campus/secrets" | jq '{code, message}'
kubectl auth can-i --list --as=system:anonymous | head -15
```

> Résultats attendus : `/version` répond (la version exacte du cluster, utile à un attaquant qui cherche des CVE) ; la lecture des Secrets renvoie **`403`** avec `User "system:anonymous" cannot list…`. Un 403 et non un 401 : la requête a bien été **authentifiée comme anonyme**, puis refusée par RBAC. L'accès anonyme est donc actif, et seule RBAC te protège.

Cherche qui accorde des droits aux anonymes :

```bash
kubectl get clusterrolebindings,rolebindings -A -o json | jq -r '.items[]
  | select(.subjects[]? | .name=="system:anonymous" or .name=="system:unauthenticated")
  | "\(.kind) \(.metadata.name) -> \(.roleRef.name)"'
```

> Résultat attendu : seulement `system:public-info-viewer` (lecture de `/version`, `/healthz`, `/livez`, `/readyz`). Toute autre ligne est une faille critique à supprimer immédiatement.

> **⚠️ Ne pose pas `--anonymous-auth=false` sur ce cluster.** Avec kubeadm, les sondes `livenessProbe` de l'API server appellent `/livez` **sans identifiant** : elles recevraient un 401 et le kubelet redémarrerait l'API server en boucle. La bonne pratique est donc ici : aucun binding vers `system:anonymous` / `system:unauthenticated` hors `system:public-info-viewer`, et API server non exposé à Internet. Kubernetes ≥ 1.32 permet de restreindre l'accès anonyme aux seuls endpoints de santé (voir « Pour aller plus loin » à l'atelier 08).

Examine maintenant **ton** identité :

```bash
kubectl auth whoami
ls -l "${KUBECONFIG:-$HOME/.kube/config}"
kubectl config view --raw --minify -o jsonpath='{.users[0].user.client-certificate-data}' \
  | base64 -d | openssl x509 -noout -subject -enddate
```

> Résultat attendu : utilisateur `kubernetes-admin`, groupe `kubeadm:cluster-admins` (lié à `cluster-admin`), certificat valable **un an**. Pour Kubernetes, un certificat client vaut identité : le **CN** devient le nom d'utilisateur, le **O** le groupe. Et un certificat ne se révoque pas : si ce fichier fuit, l'attaquant est administrateur jusqu'à son expiration. Le fichier doit être en `-rw-------` ; à l'exercice 4, tu crées des accès nominatifs, limités et courts.

> **❓ À toi de répondre**
> 1. Pourquoi l'appel anonyme aux Secrets renvoie-t-il `403` et non `401` ? Qu'est-ce que cela t'apprend sur la configuration de l'API server ?
> 2. Quelles informations un attaquant non authentifié obtient-il déjà, et à quoi lui servent-elles ?
> 3. Ton kubeconfig administrateur fuit demain : combien de temps l'attaquant reste-t-il administrateur, et pourquoi ne peux-tu pas simplement « révoquer » ce certificat ?

<details>
<summary><strong>💡 Indice : la connexion SSH échoue</strong></summary>

Vérifie d'abord que `CTRL_IP` et `CLE_SSH` sont remplis (`echo $CTRL_IP $CLE_SSH`) : si tu as ouvert un nouveau terminal, recharge `scripts/starter/env.sh` (Étape 0). Vérifie ensuite les droits de la clé : `ls -l "$CLE_SSH"` doit afficher `-r--------` ou `-rw-------` (sinon `chmod 400 "$CLE_SSH"`).

</details>

---

## Exercice 2 — Voler un token, lire etcd, puis chiffrer les Secrets (≈ 25 min)

> **Ce que tu vas comprendre :** un pod compromis détient par défaut une clé de l'API server, et un Secret Kubernetes n'est que du base64 stocké en clair dans etcd. Le chiffrement au repos protège etcd et ses sauvegardes, pas l'API.

### Étape 1 — Voler le token d'un pod campus-backend

**Objectif :** montrer qu'un pod campus-backend compromis détient une clé de l'API server.

Le chart ne précise aucun ServiceAccount : les pods utilisent `default`, et Kubernetes monte son token dans chacun. Joue l'attaquant qui a obtenu l'exécution de commandes dans le backend et exfiltre ce token :

```bash
POD=$(kubectl get pod -n campus -l app.kubernetes.io/name=campus-backend -o jsonpath='{.items[0].metadata.name}')
kubectl exec -n campus "$POD" -- ls /var/run/secrets/kubernetes.io/serviceaccount/
kubectl exec -n campus "$POD" -- cat /var/run/secrets/kubernetes.io/serviceaccount/token  > /tmp/campus-token
kubectl exec -n campus "$POD" -- cat /var/run/secrets/kubernetes.io/serviceaccount/ca.crt > /tmp/campus-ca.crt
```

> `token` (JWT signé par le cluster), `ca.crt` (CA pour vérifier le TLS de l'API) et `namespace` sont présents alors que le backend n'appelle **jamais** l'API Kubernetes.

Décode la partie centrale du JWT (base64url) :

```bash
P=$(cut -d. -f2 /tmp/campus-token | tr '_-' '/+'); while [ $(( ${#P} % 4 )) -ne 0 ]; do P="$P="; done
echo "$P" | base64 -d | jq '{sub, pod: ."kubernetes.io".pod.name, expire: (.exp | todate)}'
```

> Résultat attendu : `"sub": "system:serviceaccount:campus:default"`, le nom du pod, et une expiration d'environ une heure (renouvelée automatiquement par le kubelet tant que le pod vit).

Utilise ce token depuis ta machine, comme le ferait l'attaquant après exfiltration :

```bash
curl -s --cacert /tmp/campus-ca.crt -H "Authorization: Bearer $(cat /tmp/campus-token)" \
  "$APISERVER/api/v1/namespaces/campus/secrets" | jq '{code, message}'
```

> Résultat attendu : `403` — depuis Kubernetes 1.24, le ServiceAccount `default` n'a presque aucun droit. Le token **fonctionne** (l'API sait qui tu es), il n'a simplement rien à ouvrir… pour l'instant.

Simule l'erreur classique : un collègue donne `edit` au ServiceAccount `default` « pour qu'un outil de debug marche » :

```bash
# VOLONTAIREMENT NON SÉCURISÉ — démonstration
kubectl create rolebinding outil-debug --clusterrole=edit --serviceaccount=campus:default -n campus

curl -s --cacert /tmp/campus-ca.crt -H "Authorization: Bearer $(cat /tmp/campus-token)" \
  "$APISERVER/api/v1/namespaces/campus/secrets" | jq -r '.items[].metadata.name'
curl -s --cacert /tmp/campus-ca.crt -H "Authorization: Bearer $(cat /tmp/campus-token)" \
  "$APISERVER/api/v1/namespaces/campus/secrets/campus-postgres-secret" \
  | jq -r '.data.POSTGRES_PASSWORD' | base64 -d ; echo
```

> Résultat attendu : la liste des Secrets, dont `campus-postgres-secret` **et** `sh.helm.release.v1.campus.v1` (la release Helm, qui contient toutes les values, mot de passe compris), puis le mot de passe en clair : `campus_secure_password`. Un Secret Kubernetes n'est **pas chiffré** : `data` n'est que du base64. Et ce binding concerne **tous** les pods du namespace, frontend et PostgreSQL compris.

> **❓ À toi de répondre**
> 1. Qu'est-ce qui a rendu le vol possible ? A) Le base64 du Secret, trop faible ; B) La combinaison d'un token monté sans besoin et d'un droit RBAC trop large sur le ServiceAccount partagé `default` ; C) Le fait que le backend tourne en root. Justifie ton choix.
> 2. Le `RoleBinding` `outil-debug` vise le ServiceAccount `default`. Quels pods du namespace en profitent, et pourquoi est-ce pire que s'il visait un compte dédié ?

> **⚠️ Ne supprime pas tout de suite le `RoleBinding` `outil-debug` ni les fichiers `/tmp/campus-token` et `/tmp/campus-ca.crt`** : l'exercice 3 commence par **détecter** cette faille, puis vérifie que le token volé est devenu inutilisable.

### Étape 2 — Lire le Secret directement dans etcd

**Objectif :** constater que le mot de passe est stocké en clair dans etcd (et donc dans ses sauvegardes).

Le pod etcd contient le client `etcdctl` et les certificats nécessaires :

```bash
etcd_get() {
  kubectl -n kube-system exec etcd-k8s-control -- etcdctl \
    --endpoints=https://127.0.0.1:2379 \
    --cacert=/etc/kubernetes/pki/etcd/ca.crt \
    --cert=/etc/kubernetes/pki/etcd/server.crt \
    --key=/etc/kubernetes/pki/etcd/server.key \
    get "$1" --print-value-only
}
etcd_get /registry/secrets/campus/campus-postgres-secret | grep -a -o -E "campus_secure_password|k8s:enc:[a-z]+:v1:[a-z0-9]+"
```

> Résultat attendu : `campus_secure_password` apparaît tel quel. Quiconque obtient un accès à etcd, au disque du control plane ou à une sauvegarde `etcdctl snapshot` lit tous les Secrets du cluster.

### Étape 3 — Chiffrer les Secrets au repos dans etcd

**Objectif :** configurer l'API server pour qu'il chiffre les Secrets avant de les écrire dans etcd, puis le vérifier.

L'API server lit une `EncryptionConfiguration` : le premier fournisseur de la liste sert à **écrire**, tous servent à **lire**. On place `secretbox` (XSalsa20-Poly1305, recommandé parmi les fournisseurs locaux) en tête, et `identity` (pas de chiffrement) en dernier pour pouvoir relire les Secrets encore en clair.

Sur le control plane, crée la configuration et une sauvegarde du manifest :

```bash
# Sur k8s-control
ssh -i "$CLE_SSH" ubuntu@"$CTRL_IP"

if sudo grep -q encryption-provider-config /etc/kubernetes/manifests/kube-apiserver.yaml; then
  echo "Chiffrement déjà configuré : passe directement à la vérification"
else
  sudo mkdir -p /etc/kubernetes/enc
  CLE=$(head -c 32 /dev/urandom | base64)
  sudo tee /etc/kubernetes/enc/encryption-config.yaml >/dev/null <<EOF
apiVersion: apiserver.config.k8s.io/v1
kind: EncryptionConfiguration
resources:
  - resources:
      - secrets
    providers:
      - secretbox:
          keys:
            - name: key1
              secret: ${CLE}
      - identity: {}
EOF
  unset CLE
  sudo chmod 600 /etc/kubernetes/enc/encryption-config.yaml
  sudo cp /etc/kubernetes/manifests/kube-apiserver.yaml ~/kube-apiserver.yaml.bak
fi
```

> **⚠️ Ne place jamais la sauvegarde dans `/etc/kubernetes/manifests/`** : le kubelet lancerait un second API server. Elle est dans `~ubuntu/`.

Ajoute au manifest le drapeau, le montage et le volume (8 lignes), en préparant le fichier modifié à part puis en le remettant en place d'un coup :

```bash
# Sur k8s-control (suite)
sudo awk '
{ print }
/^    - kube-apiserver$/ { print "    - --encryption-provider-config=/etc/kubernetes/enc/encryption-config.yaml" }
/^    volumeMounts:$/    { print "    - mountPath: /etc/kubernetes/enc"; print "      name: enc"; print "      readOnly: true" }
/^  volumes:$/          { print "  - hostPath:"; print "      path: /etc/kubernetes/enc"; print "      type: DirectoryOrCreate"; print "    name: enc" }
' ~/kube-apiserver.yaml.bak > /tmp/kube-apiserver.yaml
sudo diff ~/kube-apiserver.yaml.bak /tmp/kube-apiserver.yaml
```

> Résultat attendu : `diff` affiche exactement 8 lignes ajoutées (`>`). Si ce n'est pas le cas, **ne copie pas** : appelle le formateur. Si le bloc précédent a affiché « Chiffrement déjà configuré », saute ce bloc et le suivant, et passe directement à l'attente de l'API server.

```bash
# Sur k8s-control (suite) — le kubelet redémarre l'API server dès que le fichier change
sudo cp /tmp/kube-apiserver.yaml /etc/kubernetes/manifests/kube-apiserver.yaml
exit
```

Depuis ta machine, attends le retour de l'API server (30 à 90 s ; des erreurs `connection refused` pendant l'attente sont normales) :

```bash
until kubectl get --raw=/readyz >/dev/null 2>&1; do echo "API server en redémarrage…"; sleep 5; done
kubectl -n kube-system get pod kube-apiserver-k8s-control \
  -o jsonpath='{range .spec.containers[0].command[*]}{@}{"\n"}{end}' | grep encryption
```

> **⚠️ Si l'API server ne revient pas après 3 minutes**, restaure : `ssh -i "$CLE_SSH" ubuntu@"$CTRL_IP" 'sudo cp ~/kube-apiserver.yaml.bak /etc/kubernetes/manifests/kube-apiserver.yaml'`, puis relis le `diff`.

Le chiffrement ne s'applique qu'aux **écritures**. Réécris tous les Secrets existants, puis relis etcd :

```bash
kubectl get secrets -A -o json | kubectl replace -f - >/dev/null && echo "Secrets réécrits"
etcd_get /registry/secrets/campus/campus-postgres-secret | grep -a -o -E "campus_secure_password|k8s:enc:[a-z]+:v1:[a-z0-9]+"
kubectl get secret campus-postgres-secret -n campus -o jsonpath='{.data.POSTGRES_PASSWORD}' | base64 -d ; echo
```

> Résultats attendus : etcd ne contient plus que l'en-tête `k8s:enc:secretbox:v1:key1` suivi de données chiffrées ; le mot de passe n'y apparaît plus. **Mais** `kubectl get secret` le rend toujours en clair : le chiffrement au repos protège etcd, ses sauvegardes et le disque, **pas l'API**. Qui a `get secrets` lit toujours tout : RBAC reste la barrière principale.

> **💡 Limite à connaître :** la clé est stockée sur le disque du control plane, à côté d'etcd. En production, on la confie à un KMS externe (fournisseur `kms` v2) et on fait tourner les clés.

> **❓ À toi de répondre**
> 1. Le token volé fonctionnait avant même le `RoleBinding` `outil-debug` (réponse `403`, pas `401`). Pourquoi est-ce déjà un problème, alors qu'il « n'ouvrait rien » ?
> 2. Pourquoi faut-il réécrire tous les Secrets après avoir activé le chiffrement ? Que verrais-tu dans etcd sans cette réécriture ?
> 3. Le chiffrement est actif, pourtant `kubectl get secret` affiche toujours le mot de passe. Contre quels scénarios d'attaque ce chiffrement protège-t-il, et contre lesquels ne fait-il rien ?

<details>
<summary><strong>💡 Indice : `etcd_get` ne renvoie rien, ou « command not found »</strong></summary>

`etcd_get` est une **fonction shell** : elle n'existe que dans le terminal où tu l'as définie (étape 2). Si tu as fermé ce terminal, redéfinis-la. Vérifie aussi que le pod etcd s'appelle bien `etcd-k8s-control` : `kubectl -n kube-system get pods -l component=etcd`.

</details>

---

## Exercice 3 — Auditer le RBAC et donner une identité dédiée à chaque composant (≈ 20 min)

> **Ce que tu vas comprendre :** RBAC ne sait qu'autoriser ; la sécurité vient de ce que tu n'accordes pas. Un ServiceAccount par composant, sans token monté, retire à un pod compromis toute clé du cluster.

Une autorisation RBAC se lit toujours en trois morceaux : **qui** (sujet : `User`, `Group`, `ServiceAccount`), **quoi** (`Role` ou `ClusterRole` : verbes × ressources), **où** (`RoleBinding` = un namespace, `ClusterRoleBinding` = tout le cluster). Il n'existe que des autorisations : RBAC ne sait pas « interdire », il suffit de ne rien accorder.

### Étape 1 — Auditer les liaisons RBAC et supprimer la faille

**Objectif :** détecter les liaisons dangereuses, puis supprimer celle de l'exercice 2 (étape 1).

Liste qui détient `cluster-admin`, puis toutes les liaisons qui visent un ServiceAccount de `campus` :

```bash
kubectl get clusterrolebindings -o json | jq -r '.items[] | select(.roleRef.name=="cluster-admin")
  | "\(.metadata.name): \([.subjects[]? | "\(.kind)/\(.name)"] | join(", "))"'

kubectl get rolebindings,clusterrolebindings -A -o json | jq -r '.items[]
  | select(.subjects[]? | .kind=="ServiceAccount" and .namespace=="campus")
  | "\(.kind) \(.metadata.namespace // "-")/\(.metadata.name) -> \(.roleRef.kind)/\(.roleRef.name)"'

kubectl auth can-i --list --as=system:serviceaccount:campus:default -n campus | head
```

> Résultat attendu : `cluster-admin` n'est lié qu'à des groupes système (`system:masters`, `kubeadm:cluster-admins`), et la seconde requête révèle `RoleBinding campus/outil-debug -> ClusterRole/edit`. Le ServiceAccount `default` peut tout modifier dans `campus`, Secrets compris.

Supprime la faille et vérifie :

```bash
kubectl delete rolebinding outil-debug -n campus
kubectl auth can-i get secrets -n campus --as=system:serviceaccount:campus:default
```

> Résultat attendu : `no`.

> **❓ À toi de répondre**
> 1. Laquelle des trois requêtes a révélé la faille, et pourquoi la première (détenteurs de `cluster-admin`) ne pouvait-elle pas la montrer ?
> 2. `default` ne peut plus lire les Secrets de `campus`. Comment vérifierais-tu qu'aucun autre binding, dans un autre namespace ou au niveau du cluster, ne lui rend ce droit ?

### Étape 2 — Créer des ServiceAccounts dédiés sans token

**Objectif :** donner à chaque composant sa propre identité, sans token monté puisqu'aucun n'appelle l'API Kubernetes.

```bash
cat > ~/campus-app/securite/serviceaccounts.yaml <<'EOF'
# Une identité par composant ; aucun n'appelle l'API Kubernetes -> pas de token monté
apiVersion: v1
kind: ServiceAccount
metadata:
  name: campus-frontend
  namespace: campus
automountServiceAccountToken: false
---
apiVersion: v1
kind: ServiceAccount
metadata:
  name: campus-backend
  namespace: campus
automountServiceAccountToken: false
---
apiVersion: v1
kind: ServiceAccount
metadata:
  name: campus-postgres
  namespace: campus
automountServiceAccountToken: false
EOF
kubectl apply --dry-run=server -f ~/campus-app/securite/serviceaccounts.yaml
kubectl apply -f ~/campus-app/securite/serviceaccounts.yaml
```

> **💡 Pourquoi un compte par composant, même sans droits ?** Pour que tout droit futur soit accordé au seul composant qui en a besoin (et non à tout le namespace via `default`), et pour que les journaux d'audit disent **qui** a fait quoi.

### Étape 3 — Adapter le chart et faire tourner le mot de passe

**Objectif :** faire porter par le chart les ServiceAccounts (et, à l'atelier 07, les `securityContext`), et sortir le mot de passe du fichier versionné.

Le chart d'origine ne sait pas recevoir de ServiceAccount ni de `securityContext`. Remplace ses trois templates par des versions **paramétrables** : sans valeurs supplémentaires, elles rendent le même déploiement qu'avant ; avec `values-securise.yaml`, elles appliquent le durcissement. Elles ajoutent aussi les volumes `emptyDir` en écriture dont le durcissement aura besoin (`/tmp`, socket PostgreSQL) et placent `PGDATA` dans un sous-dossier.

Les trois templates paramétrables sont **fournis** dans le dossier `manifests/campus-chart/templates/` de cet atelier. Tu ne les recopies pas : tu les **lis**, tu repères ce qu'ils changent, puis tu les installes dans ta copie du chart.

| Fichier fourni | Ce qu'il ajoute au template d'origine |
| :--- | :--- |
| `backend.yaml` | `serviceAccountName` et `automountServiceAccountToken` pilotés par les valeurs ; emplacements `securityContext` (vides tant que l'atelier 07 ne les remplit pas) ; volume `emptyDir` sur `/tmp` |
| `frontend.yaml` | Les mêmes paramètres pour NGINX ; volume `emptyDir` sur `/tmp` |
| `postgres.yaml` | Les mêmes paramètres ; `PGDATA` dans un sous-dossier ; `emptyDir` pour le socket PostgreSQL |

1. Compare chaque template fourni à celui du chart d'origine. Les lignes précédées de `>` sont celles que le template fourni ajoute :

```bash
cd ~/formation/labs/"02-Sécurité Kubernetes"/Atelier-06-Acces-Cluster-API-RBAC
for t in backend frontend postgres; do
  echo "=== $t.yaml"
  diff ~/campus-app/campus-chart/templates/$t.yaml manifests/campus-chart/templates/$t.yaml | grep '^>' | head -25
done
```

> **❓ À toi de répondre**
> 1. Quelle valeur prend `automountServiceAccountToken` quand on ne fournit **aucune** surcouche ? Pourquoi ce choix garantit-il que le chart d'origine se comporte exactement comme avant ?
> 2. Repère dans `backend.yaml` la ligne qui choisit le ServiceAccount. Que se passe-t-il si la valeur `backend.serviceAccountName` est vide ?

<details>
<summary><strong>💡 Indice : lire une condition Helm</strong></summary>

Cherche les blocs `{{- with … }}` et `{{- if … }}` : ils n'écrivent leur contenu que si la valeur existe. Une valeur absente ne produit donc **aucune** ligne dans le manifest rendu, et Kubernetes applique son comportement par défaut.

</details>

2. Installe les templates fournis dans ta copie du chart, puis vérifie que, sans surcouche, le rendu ne change pas :

```bash
helm template campus ~/campus-app/campus-chart -n campus > /tmp/rendu-avant.yaml
cp manifests/campus-chart/templates/*.yaml ~/campus-app/campus-chart/templates/
helm template campus ~/campus-app/campus-chart -n campus > /tmp/rendu-apres.yaml
diff /tmp/rendu-avant.yaml /tmp/rendu-apres.yaml | grep -cE '^[<>]' || true
```

> **💡 Pourquoi des templates paramétrables plutôt qu'un chart réécrit ?** Le durcissement doit pouvoir s'activer **progressivement** et se retirer en une commande : sans surcouche, on retrouve le déploiement d'origine ; avec `values-securise.yaml`, on durcit. C'est ce qui permet d'avancer par étapes à l'atelier 07, et de revenir en arrière si un réglage casse l'application. Les quelques lignes de différence affichées par le `diff` ci-dessus viennent des volumes `emptyDir` et de `PGDATA`, sans effet sur la sécurité.

Crée la surcouche de valeurs (première version : identités seulement). **Elle ne contient aucun secret** et peut être versionnée :

```bash
cat > ~/campus-app/campus-chart/values-securise.yaml <<'EOF'
# Surcouche de durcissement du chart campus (ateliers 06 à 08) — aucun secret dans ce fichier
ingress:
  enabled: true            # Ingress Controller Traefik de l'atelier 00 (classe traefik, hôte campus.local)
backend:
  serviceAccountName: campus-backend
frontend:
  serviceAccountName: campus-frontend
database:
  serviceAccountName: campus-postgres
EOF
```

Génère un mot de passe aléatoire, rangé **hors Git**, lisible par toi seul. Il remplace `campus_secure_password`, lu par n'importe qui dans `values.yaml` :

```bash
[ -s ~/campus-app/securite/acces/db-password ] || openssl rand -hex 16 > ~/campus-app/securite/acces/db-password
chmod 600 ~/campus-app/securite/acces/db-password
```

Valide le rendu contre l'API server, puis déploie :

```bash
cd ~/campus-app
helm lint campus-chart -f campus-chart/values-securise.yaml
helm template campus campus-chart -n campus -f campus-chart/values-securise.yaml \
  --set database.credentials.password="$(cat securite/acces/db-password)" \
  | kubectl apply --dry-run=server -n campus -f - >/dev/null && echo "dry-run serveur OK"

helm upgrade campus campus-chart -n campus -f campus-chart/values-securise.yaml \
  --set database.credentials.password="$(cat securite/acces/db-password)"
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
# PostgreSQL vient de repartir sur un emptyDir vierge : relance le backend pour qu'il
# se reconnecte à la nouvelle base et y recrée ses tables et ses données de démonstration
kubectl rollout restart deploy/campus-backend -n campus
kubectl rollout status deploy/campus-backend  -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s
campus_pf
```

> Les avertissements `missing the kubectl.kubernetes.io/last-applied-configuration annotation` du dry-run sont normaux : ces objets sont gérés par Helm, pas par `kubectl apply`.
>
> Pendant le déploiement, PostgreSQL redémarre sur un `emptyDir` vierge et s'initialise avec le nouveau mot de passe : c'est pourquoi le backend est relancé **après** lui. Résultat attendu à la fin : `frontend: 200  api: 200`.

Vérifie que le token a disparu des pods, et que le token volé à l'exercice 2 est mort avec son pod :

```bash
kubectl exec -n campus deploy/campus-backend -- ls /var/run/secrets/kubernetes.io/serviceaccount/ 2>&1
kubectl get pods -n campus -o custom-columns='POD:.metadata.name,SA:.spec.serviceAccountName'
curl -s --cacert /tmp/campus-ca.crt -H "Authorization: Bearer $(cat /tmp/campus-token)" \
  "$APISERVER/api/v1/namespaces/campus/secrets" | jq '{code, message}'
```

> Résultats attendus : `No such file or directory` ; chaque pod affiche son ServiceAccount dédié ; l'API répond **`401`** au token volé. Les tokens récents sont **liés au pod** : quand le pod disparaît, son token est invalidé.

> **💡 Retiens la commande `helm upgrade` complète** (avec `-f values-securise.yaml` et `--set database.credentials.password=…`) : un `helm upgrade` sans le `--set` remettrait le mot de passe de `values.yaml`. Tu la retrouveras aux ateliers 07 et 08, toujours suivie de la relance du backend quand PostgreSQL redémarre.

> **❓ À toi de répondre**
> 1. Le token volé reçoit maintenant `401` et non plus `403`. Qu'est-ce qui a changé côté authentification ?
> 2. Pourquoi la surcouche `values-securise.yaml` peut-elle être versionnée, alors que `securite/acces/db-password` ne doit jamais l'être ?
> 3. Le Secret `sh.helm.release.v1.campus.v2` existe-t-il encore, et que contient-il désormais ? Qui peut le lire ?

<details>
<summary><strong>💡 Indice : `api: 502` ou des pods backend en `CrashLoopBackOff` après le `helm upgrade`</strong></summary>

Attends une minute et relance `campus_pf` : le backend redémarre tant que PostgreSQL n'a pas fini de s'initialiser avec le nouveau mot de passe. Un `api: 500` signifie qu'un pod backend s'est connecté à la base avant qu'elle soit recréée : relance-le (`kubectl rollout restart deploy/campus-backend -n campus`, puis `rollout status`). Si cela persiste, lis `kubectl logs -n campus deploy/campus-backend --previous | tail -20`. Un message `password authentication failed` signifie que le `helm upgrade` a été lancé **sans** le `--set database.credentials.password=…` (ou depuis un autre dossier que `~/campus-app`).

</details>

---

## Exercice 4 — Définir des rôles d'équipe, un accès nominatif et une identité CI (≈ 20 min)

> **Ce que tu vas comprendre :** un rôle sur mesure documente l'intention verbe par verbe, et un certificat nominatif de quelques heures remplace avantageusement le partage du kubeconfig administrateur ; une chaîne CI reçoit un ServiceAccount aux droits minimaux et un jeton de quelques minutes.

### Étape 1 — Définir des rôles d'équipe et les tester

**Objectif :** accorder aux humains le strict nécessaire dans `campus` : lecture seule pour les développeurs, exploitation sans accès aux Secrets pour les ops.

```bash
cat > ~/campus-app/securite/rbac-equipes.yaml <<'EOF'
# Développeurs : lecture seule, sans Secrets ni exec
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: campus-dev-lecture
  namespace: campus
rules:
  - apiGroups: [""]
    resources: ["pods", "pods/log", "services", "endpoints", "configmaps", "events", "serviceaccounts"]
    verbs: ["get", "list", "watch"]
  - apiGroups: ["apps"]
    resources: ["deployments", "replicasets"]
    verbs: ["get", "list", "watch"]
  - apiGroups: ["networking.k8s.io"]
    resources: ["networkpolicies"]
    verbs: ["get", "list", "watch"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: campus-dev-lecture
  namespace: campus
subjects:
  - kind: Group
    name: campus-devs
    apiGroup: rbac.authorization.k8s.io
roleRef:
  kind: Role
  name: campus-dev-lecture
  apiGroup: rbac.authorization.k8s.io
---
# Ops : redémarrer, mettre à l'échelle, supprimer un pod ; toujours sans Secrets ni exec
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: campus-ops
  namespace: campus
rules:
  - apiGroups: [""]
    resources: ["pods", "pods/log", "services", "endpoints", "configmaps", "events"]
    verbs: ["get", "list", "watch"]
  - apiGroups: [""]
    resources: ["pods"]
    verbs: ["delete"]
  - apiGroups: ["apps"]
    resources: ["deployments", "replicasets"]
    verbs: ["get", "list", "watch"]
  - apiGroups: ["apps"]
    resources: ["deployments"]
    verbs: ["patch"]
  - apiGroups: ["apps"]
    resources: ["deployments/scale"]
    verbs: ["get", "patch", "update"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: campus-ops
  namespace: campus
subjects:
  - kind: Group
    name: campus-ops
    apiGroup: rbac.authorization.k8s.io
roleRef:
  kind: Role
  name: campus-ops
  apiGroup: rbac.authorization.k8s.io
EOF
kubectl apply --dry-run=server -f ~/campus-app/securite/rbac-equipes.yaml
kubectl apply -f ~/campus-app/securite/rbac-equipes.yaml
```

Teste les droits en **empruntant l'identité** d'alice (développeuse) et de bob (ops). `--as` simule l'utilisateur, `--as-group` son groupe :

```bash
DEV="--as=alice --as-group=campus-devs"; OPS="--as=bob --as-group=campus-ops"
for t in "list pods" "get secrets" "create pods --subresource=exec" "patch deployments"; do
  echo "alice  $t : $(kubectl auth can-i $t -n campus $DEV)"
done
echo "alice  list pods (ns default) : $(kubectl auth can-i list pods -n default $DEV)"
for t in "patch deployments" "patch deployments --subresource=scale" "delete pods" "get secrets" "create rolebindings"; do
  echo "bob    $t : $(kubectl auth can-i $t -n campus $OPS)"
done
```

> Résultats attendus : alice `yes` seulement pour `list pods` dans `campus` ; bob `yes` pour `patch deployments`, `patch deployments --subresource=scale` et `delete pods`, `no` pour `get secrets` et `create rolebindings`.

> **⚠️ Piège : `kubectl auth can-i create pods/exec` ne teste pas `exec`.** Pour `kubectl`, `pods/exec` signifie « le pod **nommé** `exec` » : la question devient « puis-je créer un pod qui s'appelle exec ? ». Une sous-ressource (`exec`, `log`, `scale`, `portforward`) se teste avec `--subresource=…`. Un `yes` obtenu avec la mauvaise syntaxe peut donc masquer un droit trop large (ou un `no` une interdiction mal posée).

> **❓ À toi de répondre**
> 1. Pourquoi ne pas simplement donner le ClusterRole `edit` aux ops ? A) Parce que `edit` n'existe que pour les ServiceAccounts ; B) Parce que `edit` donne aussi la lecture et la modification des Secrets, `pods/exec` et la création de pods ; C) Parce que `edit` est un rôle cluster-wide qui s'applique forcément à tous les namespaces. Justifie ton choix, et dis pourquoi les deux autres réponses sont fausses.
> 2. alice a `list pods` dans `campus` mais `no` dans `default`. Qu'est-ce qui, dans le manifest, limite son droit à `campus` ?

### Étape 2 — Créer un accès nominatif et court pour alice

**Objectif :** remplacer le partage du kubeconfig administrateur par un certificat individuel, signé par le cluster, valable 8 heures.

```bash
cd ~/campus-app/securite/acces
openssl req -new -newkey rsa:2048 -nodes -keyout alice.key -subj "/CN=alice/O=campus-devs" -out alice.csr
chmod 600 alice.key
cat > alice-csr.yaml <<EOF
apiVersion: certificates.k8s.io/v1
kind: CertificateSigningRequest
metadata:
  name: alice
  labels:
    cree-par: securite-kubernetes
spec:
  request: $(base64 -w0 alice.csr)
  signerName: kubernetes.io/kube-apiserver-client
  expirationSeconds: 28800
  usages:
    - client auth
EOF
kubectl apply -f alice-csr.yaml
kubectl certificate approve alice
sleep 2
kubectl get csr alice -o jsonpath='{.status.certificate}' | base64 -d > alice.crt
openssl x509 -in alice.crt -noout -subject -enddate
```

> Résultat attendu : `subject=O = campus-devs, CN = alice` et une fin de validité dans 8 heures. Le **O** du certificat fait d'alice un membre du groupe `campus-devs` : elle hérite du `RoleBinding` de l'étape 1.

Construis son kubeconfig (sans aucun élément de ton identité administrateur) et teste-le :

```bash
kubectl config view --raw --minify -o jsonpath='{.clusters[0].cluster.certificate-authority-data}' | base64 -d > ca.crt
K=alice.kubeconfig
kubectl config set-cluster campus --server="$APISERVER" --certificate-authority=ca.crt --embed-certs=true --kubeconfig=$K
kubectl config set-credentials alice --client-certificate=alice.crt --client-key=alice.key --embed-certs=true --kubeconfig=$K
kubectl config set-context alice@campus --cluster=campus --user=alice --namespace=campus --kubeconfig=$K
kubectl config use-context alice@campus --kubeconfig=$K
chmod 600 $K

kubectl --kubeconfig=$K auth whoami
kubectl --kubeconfig=$K get pods
kubectl --kubeconfig=$K get secrets 2>&1 | head -2
kubectl --kubeconfig=$K get pods -n kube-system 2>&1 | head -2
cd ~
```

> Résultats attendus : `alice` / `campus-devs` ; la liste des pods s'affiche ; `Forbidden` pour les Secrets et pour `kube-system`.

> **⚠️ `~/campus-app/securite/acces/` contient des clés privées et un mot de passe** : ne le versionne jamais (ajoute-le à `.gitignore` si tu mets `~/campus-app` sous Git).

> **❓ À toi de répondre**
> 1. bob (ops) ne peut pas `get secrets`, mais il peut `patch deployments` dans `campus`. Comment pourrait-il quand même obtenir le mot de passe PostgreSQL ?
> 2. Qu'est-ce qui, dans le certificat d'alice, détermine ses droits ? Que se passerait-il si quelqu'un signait une CSR avec `O=system:masters` ?
> 3. Pourquoi une validité de 8 heures plutôt qu'un an ?

<details>
<summary><strong>💡 Indice : `alice.crt` est vide ou `kubectl --kubeconfig=… auth whoami` échoue</strong></summary>

La CSR doit être **approuvée** puis **signée** avant que `.status.certificate` soit rempli : `kubectl get csr alice` doit afficher `Approved,Issued`. Si elle n'affiche que `Approved`, attends quelques secondes et relance la commande `kubectl get csr alice -o jsonpath=…`. Si `$APISERVER` est vide (nouveau terminal), le kubeconfig d'alice n'a pas d'adresse de serveur : redéfinis la variable (Étape 0) et relance `set-cluster`.

</details>

### Étape 3 — Déléguer un accès minimal à la chaîne CI

**Objectif :** donner à la chaîne d'intégration continue (GitHub Actions, atelier 11) une identité qui peut **livrer une nouvelle image** de campus, et rien d'autre.

Une chaîne CI n'est pas une personne : elle reçoit un **ServiceAccount** et un jeton. Le réflexe dangereux est de lui coller le kubeconfig administrateur dans un secret GitHub : quiconque compromet le dépôt ou une action tierce obtient alors le cluster entier. Crée-lui un compte qui ne sait que changer l'image d'un Deployment et suivre le déploiement :

```bash
cat > ~/campus-app/securite/rbac-ci.yaml <<'EOF'
# Chaîne CI : livrer une nouvelle image et suivre le rollout ; ni Secrets, ni exec, ni création de pods
apiVersion: v1
kind: ServiceAccount
metadata:
  name: campus-ci-deployer
  namespace: campus
  labels:
    cree-par: securite-kubernetes
automountServiceAccountToken: false
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: campus-ci-deployer
  namespace: campus
rules:
  - apiGroups: ["apps"]
    resources: ["deployments"]
    verbs: ["get", "list", "watch", "patch"]
  - apiGroups: ["apps"]
    resources: ["replicasets"]
    verbs: ["get", "list", "watch"]
  - apiGroups: [""]
    resources: ["pods"]
    verbs: ["get", "list", "watch"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: campus-ci-deployer
  namespace: campus
subjects:
  - kind: ServiceAccount
    name: campus-ci-deployer
    namespace: campus
roleRef:
  kind: Role
  name: campus-ci-deployer
  apiGroup: rbac.authorization.k8s.io
EOF
kubectl apply --dry-run=server -f ~/campus-app/securite/rbac-ci.yaml
kubectl apply -f ~/campus-app/securite/rbac-ci.yaml
```

Audite ses droits comme le ferait un relecteur, puis vérifie les refus qui comptent :

```bash
CI="--as=system:serviceaccount:campus:campus-ci-deployer"
kubectl auth can-i --list -n campus $CI | grep -v selfsubject
for t in "patch deployments" "get secrets" "create pods" "create pods --subresource=exec" "create rolebindings" "delete deployments"; do
  echo "ci  $t : $(kubectl auth can-i $t -n campus $CI)"
done
echo "ci  patch deployments (ns default) : $(kubectl auth can-i patch deployments -n default $CI)"
```

> Résultats attendus : `yes` uniquement pour `patch deployments` dans `campus` ; `no` partout ailleurs, y compris dans `default`.

La CI n'a pas besoin d'un jeton permanent : elle en demande un **court**, émis par l'API server, au moment du déploiement. Émets-en un de 10 minutes et utilise-le comme le ferait le pipeline :

```bash
kubectl config view --raw --minify -o jsonpath='{.clusters[0].cluster.certificate-authority-data}' | base64 -d > /tmp/ci-ca.crt
T=$(kubectl create token campus-ci-deployer -n campus --duration=10m)
echo "$T" | cut -d. -f2 | tr '_-' '/+' | base64 -d 2>/dev/null | jq '{sub, exp: (.exp | todate)}'
# --kubeconfig=/dev/null : n'utiliser QUE le jeton CI, jamais ton certificat administrateur
ci_kubectl() { kubectl --kubeconfig=/dev/null --server="$APISERVER" --certificate-authority=/tmp/ci-ca.crt --token="$T" -n campus "$@"; }
ci_kubectl auth whoami
ci_kubectl set image deploy/campus-frontend frontend=regaieg/campus:frontend-1.0.0 --dry-run=server -o name
ci_kubectl get secrets 2>&1 | head -1
unset T; rm -f /tmp/ci-ca.crt
```

> Résultats attendus : `sub` = `system:serviceaccount:campus:campus-ci-deployer` et une expiration dans 10 minutes ; `auth whoami` affiche ce même compte (et non ton identité administrateur) ; `deployment.apps/campus-frontend` (la mise à jour d'image est acceptée, ici en simulation) ; `Forbidden` pour les Secrets.

> **💡 Pourquoi `kubectl set image` et pas `helm upgrade` dans la CI ?** Helm enregistre chaque release dans un **Secret** du namespace (`sh.helm.release.v1.campus.vN`, vu à l'étape 3 de l'exercice 3). Un pipeline qui déploie avec Helm doit donc pouvoir lire et écrire des Secrets dans `campus`, y compris celui de la base. Ce compromis se décide explicitement : soit la CI ne change que l'image, soit on lui donne un namespace dédié et on accepte ce droit en le documentant.

> **❓ À toi de répondre**
> 1. Le compte CI n'a **pas** `get secrets`, mais il a `patch deployments`. En modifiant le Deployment du backend, que pourrait-il faire exécuter, et à quel Secret pourrait-il ainsi accéder ? Quels contrôles des ateliers 07 et 08 réduisent ce risque ?
> 2. Pourquoi utiliser un `Role` dans `campus` plutôt qu'un `ClusterRole` lié par un `ClusterRoleBinding` ? Dans quel cas un `ClusterRole` lié par un **`RoleBinding`** serait-il utile ?
> 3. Le jeton émis expire après 10 minutes. Qu'est-ce que cela change si le journal du pipeline fuite ?

<details>
<summary><strong>💡 Indice : `error: the server doesn't have a resource type "set"` ou `Unauthorized`</strong></summary>

`Unauthorized` signifie que le jeton est expiré ou mal recopié : relance la ligne `T=$(kubectl create token …)`. Si `$APISERVER` est vide (nouveau terminal), redéfinis-le avec `source scripts/starter/env.sh` depuis le dossier de l'atelier. `set image` attend le **nom du conteneur** (`frontend`) : `kubectl get deploy campus-frontend -n campus -o jsonpath='{.spec.template.spec.containers[*].name}'` te le donne.

</details>

---

## Et pour l'atelier suivant ?

L'atelier 07 durcit les pods et cloisonne le réseau. Il repart de **son propre starter** (`scripts/starter/` de l'atelier 07), qui recrée l'état de fin de cet atelier : release `campus` avec les templates paramétrables, `values-securise.yaml` et les ServiceAccounts dédiés, rôles d'équipe, mot de passe hors Git. Tu peux garder ton travail en place : le script de l'atelier 07 le sauvegarde dans `~/campus-app.sauvegarde-<date>` avant de recréer son point de départ.

L'atelier 07 ne dépend ni du chiffrement etcd ni du certificat d'alice.

## Nettoyage

Supprime au moins le token volé, devenu inutile :

```bash
rm -f /tmp/campus-token /tmp/campus-ca.crt
```

<details>
<summary><strong>Nettoyage complet (si tu t'arrêtes ici)</strong></summary>

```bash
pkill -f "port-forward svc/campus-frontend" 2>/dev/null || true
helm uninstall campus -n campus 2>/dev/null || true
kubectl delete namespace campus --ignore-not-found
kubectl delete csr alice --ignore-not-found
rm -f /tmp/campus-token /tmp/campus-ca.crt
rm -f ~/campus-app/securite/acces/alice.* ~/campus-app/securite/acces/ca.crt
```

Le chiffrement des Secrets au repos est **conservé** : c'est un durcissement utile aux autres ateliers et sans effet sur eux. Pour le retirer (uniquement si le formateur le demande), suis la procédure « Revenir sans chiffrement au repos » du nettoyage de l'atelier 08.

</details>

## Points clés

- L'API server est la seule porte légitime du cluster : kubelet et etcd exigent des certificats, et toute requête passe par authentification → autorisation RBAC → admission.
- Un Secret n'est que du base64 : RBAC (qui peut `get secrets`, créer des pods ou modifier des Deployments) est la vraie barrière, le chiffrement au repos protège etcd et ses sauvegardes.
- Un ServiceAccount dédié par composant, `automountServiceAccountToken: false` quand l'API n'est pas utilisée : un pod compromis ne détient alors aucune clé du cluster.
- RBAC au moindre privilège : sujets nominatifs ou groupes, verbes et ressources explicites, `Role` + `RoleBinding` plutôt que cluster-wide, vérifié par `kubectl auth can-i --as`.
- Un accès humain est nominatif et court : un certificat client ne se révoque pas, sa durée de vie est ta seule limite.
- Une chaîne CI reçoit un ServiceAccount dédié, limité à un namespace et aux seuls verbes du déploiement, avec un jeton court ; jamais le kubeconfig administrateur dans un secret de pipeline. `patch deployments` équivaut presque à lire les Secrets du namespace.

## Critères de validation

- [ ] `etcd_get /registry/secrets/campus/campus-postgres-secret | grep -a -o "k8s:enc:[a-z]*:v1:[a-z0-9]*"` → `k8s:enc:secretbox:v1:key1`.
- [ ] `kubectl get rolebinding outil-debug -n campus` → `NotFound`, et `kubectl auth can-i get secrets -n campus --as=system:serviceaccount:campus:default` → `no`.
- [ ] `kubectl exec -n campus deploy/campus-backend -- ls /var/run/secrets/kubernetes.io/serviceaccount` → `No such file or directory`, et le token volé à l'exercice 2 reçoit un `401`.
- [ ] `kubectl auth can-i get secrets -n campus --as=bob --as-group=campus-ops` → `no` ; `kubectl auth can-i patch deployments -n campus --as=bob --as-group=campus-ops` → `yes`.
- [ ] `kubectl --kubeconfig=$HOME/campus-app/securite/acces/alice.kubeconfig auth whoami` affiche `alice` / `campus-devs`, avec un certificat valable 8 heures.
- [ ] `campus_pf` → `frontend: 200  api: 200`, avec le mot de passe de `securite/acces/db-password` (et non plus `campus_secure_password`).
- [ ] `kubectl auth can-i patch deployments -n campus --as=system:serviceaccount:campus:campus-ci-deployer` → `yes`, et la même commande avec `get secrets` ou `create pods` → `no`.
