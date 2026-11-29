# Lab 02 — Renforcer la sécurité d'un cluster Kubernetes

---

## Objectif

> **Module Dawan : 3 — Renforcer la sécurité d'un cluster Kubernetes** · **Objectifs visés : 1 et 2** · **Durée indicative : 3 h 30**

Le Campus Summer Portal tourne sur le cluster de l'Université Horizon, mais tel que son chart le déploie, c'est une maison sans serrures : chaque pod porte une clé de l'API server (son token de ServiceAccount), le mot de passe PostgreSQL dort en clair dans etcd, le backend s'exécute en root et n'importe quel pod du cluster peut frapper directement à la porte de la base. Il suffit d'une faille dans le frontend, ou d'un `RoleBinding` posé « pour dépanner », pour que l'attaquant passe d'un conteneur à la base, puis au cluster.

Tu vas :
- cartographier la surface d'attaque du cluster (API server, kubelet, etcd, kubeconfig, tokens) et chiffrer les Secrets au repos dans etcd ;
- remplacer le ServiceAccount `default` par des comptes dédiés sans token, et définir des rôles RBAC d'équipe vérifiés avec `kubectl auth can-i` ;
- imposer le profil Pod Security `restricted` au namespace `campus` et durcir les `securityContext` des 3 composants jusqu'à la conformité ;
- cloisonner le réseau en *zero trust* avec des NetworkPolicies, puis prouver par des tests de connexion que seuls les flux légitimes passent ;
- poser des contrôleurs d'admission Gatekeeper (pas de `latest`, `requests`/`limits` obligatoires) et constater les rejets ;
- proposer un **modèle de RBAC et de Network Policies pour un cluster d'entreprise** (atelier fil rouge du Module 3).

**La règle : aucune identité, aucun flux et aucun pod n'existe dans le cluster sans avoir été explicitement autorisé ; tout le reste est refusé par défaut.**

---

## Le fil rouge — Campus Summer Portal

Le navigateur appelle le **frontend NGINX**, qui sert le site statique et relaie `/api/*` et `/actuator/*` vers le **backend Spring Boot** ; le backend lit et écrit dans **PostgreSQL**. Le chart `campus-chart/` déploie les trois dans le namespace `campus`, avec un Secret `campus-postgres-secret`.

| Composant | Image utilisée par le chart | Port | Points d'attention |
| :--- | :--- | :--- | :--- |
| `campus-frontend` (2 réplicas) | `regaieg/campus:frontend-1.0.0` (base `nginxinc/nginx-unprivileged:1.27-alpine`, UID 101) | 8080 | Bon exemple : déjà non-root |
| `campus-backend` (2 réplicas) | `regaieg/campus:backend-1.0.0` (base `eclipse-temurin:21-jre`, **sans `USER` : root**) | 8080 | `/api/dashboard`, `/api/departments`, `/api/internships`, `/api/applications` ; `/actuator/health` (`show-details: always`), `/actuator/prometheus` |
| `campus-postgres` (1 réplica) | `postgres:16-alpine` | 5432 | Mot de passe `campus_secure_password` dans `values.yaml`, données sur `emptyDir` |

Ce que le chart d'origine ne fait pas, et que tu vas corriger : aucun ServiceAccount dédié (token monté par défaut), aucun `securityContext`, aucune NetworkPolicy, aucun contrôle d'admission, Secret non chiffré dans etcd.

---

## Prérequis — Vérifier un départ propre

Durée : ≈ 10 min.

**Environnement.** Cluster kubeadm du `labs/00-Installation-Cluster` (1 control plane `k8s-control`, 2 workers, Kubernetes v1.30, CNI Calico). Tu pilotes le cluster depuis ta **machine de lab** (`bootstrap`, où `kubectl`, `helm`, `jq` et `openssl` sont installés). Quelques commandes de la Partie A se lancent **sur `k8s-control` en SSH** : elles sont signalées par le commentaire `# Sur k8s-control`.

Vérifie les outils et l'accès au cluster :

```bash
kubectl version
helm version --short
jq --version && openssl version
kubectl get nodes
```

> Résultat attendu : client et serveur en `v1.30.x`, Helm `v3.x`, les 3 nœuds `Ready`.

Repère l'adresse de l'API server et prépare la commande SSH vers le control plane (la clé est celle affichée à la fin de `create-cluster.sh`) :

```bash
export APISERVER=$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')
export CTRL_IP=$(echo "$APISERVER" | sed -E 's#https://([^:/]+).*#\1#')
echo "API server : $APISERVER   control plane : $CTRL_IP"
ssh -i ~/formation/labs/00-Installation-Cluster/terraform/labsuser.pem ubuntu@"$CTRL_IP" hostname
```

> Résultat attendu : `k8s-control`. Si le chemin de la clé diffère, adapte-le (il est rappelé par `create-cluster.sh`).

**CNI compatible NetworkPolicy (idempotent).** Les NetworkPolicies ne sont appliquées que par un CNI qui les implémente (Calico, Cilium…). Flannel, par exemple, les **accepte sans les appliquer** : tes règles seraient décoratives.

```bash
if kubectl get pods -A -l k8s-app=calico-node --no-headers 2>/dev/null | grep -q Running; then
  echo "Calico déjà présent : rien à faire"
else
  echo "Calico absent : installation (opérateur Tigera v3.28.2, comme labs/00)"
  kubectl create -f https://raw.githubusercontent.com/projectcalico/calico/v3.28.2/manifests/tigera-operator.yaml
  curl -fsSL https://raw.githubusercontent.com/projectcalico/calico/v3.28.2/manifests/custom-resources.yaml \
    | sed 's/encapsulation: VXLANCrossSubnet/encapsulation: VXLAN/' | kubectl create -f -
fi
kubectl get pods -A -l k8s-app=calico-node
```

> **⚠️ N'installe pas Calico par-dessus un autre CNI** (Flannel, Cilium) : signale-le au formateur. Sur le cluster de `labs/00`, Calico est déjà là et la commande ne fait rien.

**Supprimer les restes d'un passage précédent.** Chaque commande est sans effet si la ressource n'existe pas :

```bash
helm uninstall campus -n campus 2>/dev/null || true
kubectl delete namespace campus campus-dev campus-prod demo-evasion --ignore-not-found
kubectl delete clusterrole,clusterrolebinding,csr -l cree-par=lab02 --ignore-not-found
kubectl delete constraints --all 2>/dev/null || true
kubectl delete constrainttemplate k8scampusimagetag k8scampusresources k8scampusnoprivileged --ignore-not-found 2>/dev/null || true
pkill -f "port-forward svc/campus-frontend" 2>/dev/null || true
```

**Récupérer campus-app.** Tu travailles **toujours dans ta copie `~/campus-app`**, jamais dans le dépôt de formation :

```bash
[ -d ~/formation ] || git clone <URL_DU_DEPOT_DE_FORMATION> ~/formation
if [ -d ~/campus-app ]; then
  # Copie déjà présente (autre Lab) : on garde ton travail, mais on repart d'un chart d'origine
  [ -d ~/campus-app/campus-chart ] && mv ~/campus-app/campus-chart ~/campus-app/campus-chart.avant-lab02-$(date +%s)
  cp -r ~/formation/campus-app/campus-chart ~/campus-app/
else
  cp -r ~/formation/campus-app ~/campus-app
fi
mkdir -p ~/campus-app/securite/acces && chmod 700 ~/campus-app/securite/acces
```

**Déployer campus-app tel quel** (chart d'origine, sans Ingress) :

```bash
helm install campus ~/campus-app/campus-chart -n campus --create-namespace --set ingress.enabled=false
kubectl rollout status deploy/campus-postgres -n campus --timeout=180s
kubectl rollout status deploy/campus-backend  -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s
```

Définis une petite fonction pour (re)lancer l'accès à l'application, puis teste-la. Relance-la après chaque redéploiement : un `port-forward` reste attaché à un pod qui disparaît.

```bash
campus_pf() {
  pkill -f "port-forward svc/campus-frontend" 2>/dev/null
  kubectl port-forward svc/campus-frontend 8080:8080 -n campus >/dev/null 2>&1 &
  sleep 3
  curl -s -o /dev/null -w "frontend: %{http_code}  " http://localhost:8080/
  curl -s -o /dev/null -w "api: %{http_code}\n" http://localhost:8080/api/departments
}
campus_pf
```

> Résultat attendu : `frontend: 200  api: 200`. Si tu ouvres un nouveau terminal, redéfinis `campus_pf` et les variables `APISERVER` / `CTRL_IP`.

---

## Partie A — Modèle de menace, API server et Secrets (≈ 40 min)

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
ssh -i ~/formation/labs/00-Installation-Cluster/terraform/labsuser.pem ubuntu@"$CTRL_IP"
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

<details open>
<summary><strong>Point de contrôle — Pourquoi etcd est-il la cible la plus précieuse ?</strong></summary>

- A) Parce qu'il exécute les conteneurs
- B) Parce qu'il contient tout l'état du cluster, Secrets compris : le lire, c'est tout lire, sans passer par RBAC
- C) Parce qu'il est exposé sur Internet par défaut

<details>
<summary>Réponse</summary>

**B.** RBAC est appliqué par l'API server. Qui lit etcd directement (ou une **sauvegarde** d'etcd) contourne complètement RBAC. D'où l'authentification mutuelle TLS sur etcd, et le chiffrement des Secrets au repos que tu poses à l'Étape 5.

</details>
</details>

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

> **⚠️ Ne pose pas `--anonymous-auth=false` sur ce cluster.** Avec kubeadm, les sondes `livenessProbe` de l'API server appellent `/livez` **sans identifiant** : elles recevraient un 401 et le kubelet redémarrerait l'API server en boucle. La bonne pratique est donc ici : aucun binding vers `system:anonymous` / `system:unauthenticated` hors `system:public-info-viewer`, et API server non exposé à Internet. Kubernetes ≥ 1.32 permet de restreindre l'accès anonyme aux seuls endpoints de santé (voir « Pour aller plus loin »).

Examine maintenant **ton** identité :

```bash
kubectl auth whoami
ls -l "${KUBECONFIG:-$HOME/.kube/config}"
kubectl config view --raw --minify -o jsonpath='{.users[0].user.client-certificate-data}' \
  | base64 -d | openssl x509 -noout -subject -enddate
```

> Résultat attendu : utilisateur `kubernetes-admin`, groupe `kubeadm:cluster-admins` (lié à `cluster-admin`), certificat valable **un an**. Pour Kubernetes, un certificat client vaut identité : le **CN** devient le nom d'utilisateur, le **O** le groupe. Et un certificat ne se révoque pas : si ce fichier fuit, l'attaquant est administrateur jusqu'à son expiration. Le fichier doit être en `-rw-------` ; à la Partie B, tu crées des accès nominatifs, limités et courts.

### Étape 3 — Voler le token d'un pod campus-backend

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

<details open>
<summary><strong>Point de contrôle — Qu'est-ce qui a rendu le vol possible ?</strong></summary>

- A) Le base64 du Secret, trop faible
- B) La combinaison d'un token monté sans besoin et d'un droit RBAC trop large sur le ServiceAccount partagé `default`
- C) Le fait que le backend tourne en root

<details>
<summary>Réponse</summary>

**B.** Il faut les deux : un token disponible dans le pod (montage automatique) et des droits sur ce token. La Partie B coupe les deux : ServiceAccounts dédiés **sans token**, et aucun droit RBAC pour les workloads applicatifs. Le base64 n'a jamais été une protection : c'est un encodage.

</details>
</details>

### Étape 4 — Lire le Secret directement dans etcd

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

### Étape 5 — Chiffrer les Secrets au repos dans etcd

**Objectif :** configurer l'API server pour qu'il chiffre les Secrets avant de les écrire dans etcd, puis le vérifier.

L'API server lit une `EncryptionConfiguration` : le premier fournisseur de la liste sert à **écrire**, tous servent à **lire**. On place `secretbox` (XSalsa20-Poly1305, recommandé parmi les fournisseurs locaux) en tête, et `identity` (pas de chiffrement) en dernier pour pouvoir relire les Secrets encore en clair.

Sur le control plane, crée la configuration et une sauvegarde du manifest :

```bash
# Sur k8s-control
ssh -i ~/formation/labs/00-Installation-Cluster/terraform/labsuser.pem ubuntu@"$CTRL_IP"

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

> **⚠️ Si l'API server ne revient pas après 3 minutes**, restaure : `ssh … ubuntu@$CTRL_IP 'sudo cp ~/kube-apiserver.yaml.bak /etc/kubernetes/manifests/kube-apiserver.yaml'`, puis relis le `diff`.

Le chiffrement ne s'applique qu'aux **écritures**. Réécris tous les Secrets existants, puis relis etcd :

```bash
kubectl get secrets -A -o json | kubectl replace -f - >/dev/null && echo "Secrets réécrits"
etcd_get /registry/secrets/campus/campus-postgres-secret | grep -a -o -E "campus_secure_password|k8s:enc:[a-z]+:v1:[a-z0-9]+"
kubectl get secret campus-postgres-secret -n campus -o jsonpath='{.data.POSTGRES_PASSWORD}' | base64 -d ; echo
```

> Résultats attendus : etcd ne contient plus que l'en-tête `k8s:enc:secretbox:v1:key1` suivi de données chiffrées ; le mot de passe n'y apparaît plus. **Mais** `kubectl get secret` le rend toujours en clair : le chiffrement au repos protège etcd, ses sauvegardes et le disque, **pas l'API**. Qui a `get secrets` lit toujours tout : RBAC reste la barrière principale.

> **💡 Limite à connaître :** la clé est stockée sur le disque du control plane, à côté d'etcd. En production, on la confie à un KMS externe (fournisseur `kms` v2) et on fait tourner les clés.

---

## Partie B — RBAC et ServiceAccounts au moindre privilège (≈ 35 min)

Une autorisation RBAC se lit toujours en trois morceaux : **qui** (sujet : `User`, `Group`, `ServiceAccount`), **quoi** (`Role` ou `ClusterRole` : verbes × ressources), **où** (`RoleBinding` = un namespace, `ClusterRoleBinding` = tout le cluster). Il n'existe que des autorisations : RBAC ne sait pas « interdire », il suffit de ne rien accorder.

### Étape 6 — Auditer les liaisons RBAC et supprimer la faille

**Objectif :** détecter les liaisons dangereuses, puis supprimer celle de l'Étape 3.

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

### Étape 7 — Créer des ServiceAccounts dédiés sans token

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

### Étape 8 — Adapter le chart et faire tourner le mot de passe

**Objectif :** faire porter par le chart les ServiceAccounts (et, à la Partie C, les `securityContext`), et sortir le mot de passe du fichier versionné.

Le chart d'origine ne sait pas recevoir de ServiceAccount ni de `securityContext`. Remplace ses trois templates par des versions **paramétrables** : sans valeurs supplémentaires, elles rendent le même déploiement qu'avant ; avec `values-securise.yaml`, elles appliquent le durcissement. Elles ajoutent aussi les volumes `emptyDir` en écriture dont le durcissement aura besoin (`/tmp`, socket PostgreSQL) et placent `PGDATA` dans un sous-dossier.

```bash
cat > ~/campus-app/campus-chart/templates/backend.yaml <<'EOF'
apiVersion: v1
kind: ConfigMap
metadata:
  name: campus-backend-config
  labels:
    {{- include "campus.labels" . | nindent 4 }}
    app.kubernetes.io/name: campus-backend
data:
  SPRING_DATASOURCE_URL: "jdbc:postgresql://campus-postgres:5432/{{ .Values.database.credentials.database }}"
  SPRING_DATASOURCE_USERNAME: {{ .Values.database.credentials.username | quote }}
  MANAGEMENT_ENDPOINTS_WEB_EXPOSURE_INCLUDE: "health,info,metrics,prometheus"
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: campus-backend
  labels:
    {{- include "campus.labels" . | nindent 4 }}
    app.kubernetes.io/name: campus-backend
    tier: backend
spec:
  replicas: {{ .Values.backend.replicaCount }}
  selector:
    matchLabels:
      app.kubernetes.io/name: campus-backend
  template:
    metadata:
      labels:
        {{- include "campus.labels" . | nindent 8 }}
        app.kubernetes.io/name: campus-backend
        tier: backend
    spec:
      {{- with .Values.backend.serviceAccountName }}
      serviceAccountName: {{ . }}
      automountServiceAccountToken: false
      {{- end }}
      {{- with .Values.backend.podSecurityContext }}
      securityContext:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      containers:
        - name: backend
          image: "{{ .Values.backend.image.repository }}:{{ .Values.backend.image.tag }}"
          imagePullPolicy: {{ .Values.backend.image.pullPolicy }}
          ports:
            - containerPort: {{ .Values.backend.service.port }}
              name: http
          envFrom:
            - configMapRef:
                name: campus-backend-config
          env:
            - name: SPRING_DATASOURCE_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: campus-postgres-secret
                  key: POSTGRES_PASSWORD
          resources:
            {{- toYaml .Values.backend.resources | nindent 12 }}
          {{- with .Values.backend.securityContext }}
          securityContext:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          readinessProbe:
            httpGet:
              path: /actuator/health/readiness
              port: http
            initialDelaySeconds: 15
            periodSeconds: 10
          livenessProbe:
            httpGet:
              path: /actuator/health/liveness
              port: http
            initialDelaySeconds: 20
            periodSeconds: 15
          volumeMounts:
            - name: tmp
              mountPath: /tmp
      volumes:
        - name: tmp
          emptyDir:
            sizeLimit: 256Mi
---
apiVersion: v1
kind: Service
metadata:
  name: campus-backend
  labels:
    {{- include "campus.labels" . | nindent 4 }}
    app.kubernetes.io/name: campus-backend
spec:
  type: {{ .Values.backend.service.type }}
  selector:
    app.kubernetes.io/name: campus-backend
  ports:
    - port: {{ .Values.backend.service.port }}
      targetPort: 8080
      name: http
EOF
```

```bash
cat > ~/campus-app/campus-chart/templates/frontend.yaml <<'EOF'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: campus-frontend
  labels:
    {{- include "campus.labels" . | nindent 4 }}
    app.kubernetes.io/name: campus-frontend
    tier: frontend
spec:
  replicas: {{ .Values.frontend.replicaCount }}
  selector:
    matchLabels:
      app.kubernetes.io/name: campus-frontend
  template:
    metadata:
      labels:
        {{- include "campus.labels" . | nindent 8 }}
        app.kubernetes.io/name: campus-frontend
        tier: frontend
    spec:
      {{- with .Values.frontend.serviceAccountName }}
      serviceAccountName: {{ . }}
      automountServiceAccountToken: false
      {{- end }}
      {{- with .Values.frontend.podSecurityContext }}
      securityContext:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      containers:
        - name: frontend
          image: "{{ .Values.frontend.image.repository }}:{{ .Values.frontend.image.tag }}"
          imagePullPolicy: {{ .Values.frontend.image.pullPolicy }}
          ports:
            - containerPort: {{ .Values.frontend.service.port }}
              name: http
          resources:
            {{- toYaml .Values.frontend.resources | nindent 12 }}
          {{- with .Values.frontend.securityContext }}
          securityContext:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          readinessProbe:
            httpGet:
              path: /
              port: http
            initialDelaySeconds: 5
            periodSeconds: 10
          volumeMounts:
            - name: tmp
              mountPath: /tmp
      volumes:
        - name: tmp
          emptyDir:
            sizeLimit: 64Mi
---
apiVersion: v1
kind: Service
metadata:
  name: campus-frontend
  labels:
    {{- include "campus.labels" . | nindent 4 }}
    app.kubernetes.io/name: campus-frontend
spec:
  type: {{ .Values.frontend.service.type }}
  selector:
    app.kubernetes.io/name: campus-frontend
  ports:
    - port: {{ .Values.frontend.service.port }}
      targetPort: 8080
      name: http
EOF
```

```bash
cat > ~/campus-app/campus-chart/templates/postgres.yaml <<'EOF'
apiVersion: v1
kind: Secret
metadata:
  name: campus-postgres-secret
  labels:
    {{- include "campus.labels" . | nindent 4 }}
    app.kubernetes.io/name: campus-postgres
type: Opaque
stringData:
  POSTGRES_DB: {{ .Values.database.credentials.database | quote }}
  POSTGRES_USER: {{ .Values.database.credentials.username | quote }}
  POSTGRES_PASSWORD: {{ .Values.database.credentials.password | quote }}
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: campus-postgres
  labels:
    {{- include "campus.labels" . | nindent 4 }}
    app.kubernetes.io/name: campus-postgres
    tier: database
spec:
  replicas: 1
  selector:
    matchLabels:
      app.kubernetes.io/name: campus-postgres
  template:
    metadata:
      labels:
        {{- include "campus.labels" . | nindent 8 }}
        app.kubernetes.io/name: campus-postgres
        tier: database
    spec:
      {{- with .Values.database.serviceAccountName }}
      serviceAccountName: {{ . }}
      automountServiceAccountToken: false
      {{- end }}
      {{- with .Values.database.podSecurityContext }}
      securityContext:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      containers:
        - name: postgres
          image: "{{ .Values.database.image.repository }}:{{ .Values.database.image.tag }}"
          imagePullPolicy: {{ .Values.database.image.pullPolicy }}
          ports:
            - containerPort: 5432
              name: postgres
          envFrom:
            - secretRef:
                name: campus-postgres-secret
          env:
            - name: PGDATA
              value: /var/lib/postgresql/data/pgdata
          resources:
            {{- toYaml .Values.database.resources | nindent 12 }}
          {{- with .Values.database.securityContext }}
          securityContext:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          volumeMounts:
            - name: data
              mountPath: /var/lib/postgresql/data
            - name: run
              mountPath: /var/run/postgresql
            - name: tmp
              mountPath: /tmp
      volumes:
        - name: data
          emptyDir: {}
        - name: run
          emptyDir: {}
        - name: tmp
          emptyDir: {}
---
apiVersion: v1
kind: Service
metadata:
  name: campus-postgres
  labels:
    {{- include "campus.labels" . | nindent 4 }}
    app.kubernetes.io/name: campus-postgres
spec:
  type: ClusterIP
  selector:
    app.kubernetes.io/name: campus-postgres
  ports:
    - port: 5432
      targetPort: 5432
      name: postgres
EOF
```

Crée la surcouche de valeurs (première version : identités seulement). **Elle ne contient aucun secret** et peut être versionnée :

```bash
cat > ~/campus-app/campus-chart/values-securise.yaml <<'EOF'
# Surcouche de durcissement du chart campus (Lab 02) — aucun secret dans ce fichier
ingress:
  enabled: false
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
kubectl rollout status deploy/campus-backend  -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s
campus_pf
```

> Les avertissements `missing the kubectl.kubernetes.io/last-applied-configuration annotation` du dry-run sont normaux : ces objets sont gérés par Helm, pas par `kubectl apply`.
>
> Pendant le déploiement, PostgreSQL redémarre sur un `emptyDir` vierge et s'initialise avec le nouveau mot de passe : un ou deux redémarrages des pods backend sont normaux le temps que la base soit prête. Résultat attendu à la fin : `frontend: 200  api: 200`.

Vérifie que le token a disparu des pods, et que le token volé à l'Étape 3 est mort avec son pod :

```bash
kubectl exec -n campus deploy/campus-backend -- ls /var/run/secrets/kubernetes.io/serviceaccount/ 2>&1
kubectl get pods -n campus -o custom-columns='POD:.metadata.name,SA:.spec.serviceAccountName'
curl -s --cacert /tmp/campus-ca.crt -H "Authorization: Bearer $(cat /tmp/campus-token)" \
  "$APISERVER/api/v1/namespaces/campus/secrets" | jq '{code, message}'
```

> Résultats attendus : `No such file or directory` ; chaque pod affiche son ServiceAccount dédié ; l'API répond **`401`** au token volé. Les tokens récents sont **liés au pod** : quand le pod disparaît, son token est invalidé.

> **💡 Retiens la commande `helm upgrade` complète** (avec `-f values-securise.yaml` et `--set database.credentials.password=…`) : un `helm upgrade` sans le `--set` remettrait le mot de passe de `values.yaml`.

### Étape 9 — Définir des rôles d'équipe et les tester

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
for t in "list pods" "get secrets" "create pods/exec" "patch deployments"; do
  echo "alice  $t : $(kubectl auth can-i $t -n campus $DEV)"
done
echo "alice  list pods (ns default) : $(kubectl auth can-i list pods -n default $DEV)"
for t in "patch deployments" "patch deployments/scale" "delete pods" "get secrets" "create rolebindings"; do
  echo "bob    $t : $(kubectl auth can-i $t -n campus $OPS)"
done
```

> Résultats attendus : alice `yes` seulement pour `list pods` dans `campus` ; bob `yes` pour `patch deployments`, `patch deployments/scale` et `delete pods`, `no` pour `get secrets` et `create rolebindings`.

<details open>
<summary><strong>Point de contrôle — Pourquoi ne pas simplement donner le ClusterRole <code>edit</code> aux ops ?</strong></summary>

- A) Parce que `edit` n'existe que pour les ServiceAccounts
- B) Parce que `edit` donne aussi la lecture et la modification des Secrets, `pods/exec` et la création de pods : un ops pourrait lire le mot de passe de la base
- C) Parce que `edit` est un rôle cluster-wide qui s'applique forcément à tous les namespaces

<details>
<summary>Réponse</summary>

**B.** Un ClusterRole peut être lié par un `RoleBinding` et rester limité au namespace (C est faux), mais `edit` contient bien plus que ce dont un ops a besoin. Un rôle sur mesure documente l'intention, verbe par verbe.

</details>
</details>

### Étape 10 — Créer un accès nominatif et court pour alice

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
    cree-par: lab02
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

> Résultat attendu : `subject=O = campus-devs, CN = alice` et une fin de validité dans 8 heures. Le **O** du certificat fait d'alice un membre du groupe `campus-devs` : elle hérite du `RoleBinding` de l'Étape 9.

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

---

## Partie C — Pod Security Admission et securityContext (≈ 35 min)

Un conteneur n'est qu'un processus du nœud, isolé par le noyau. Chaque privilège accordé au pod (root, capabilities, `privileged`, `hostPID`, `hostPath`…) amincit la cloison. Le contrôleur d'admission intégré **Pod Security Admission** (PSA) vérifie les pods contre trois profils normalisés : `privileged` (aucune contrainte), `baseline` (bloque les évasions connues) et `restricted` (impose non-root, pas d'escalade, capabilities supprimées, seccomp). Il se règle par labels de namespace, en trois modes : `enforce` (rejette), `warn` (avertit l'utilisateur), `audit` (note dans les journaux d'audit).

### Étape 11 — Constater les privilèges excessifs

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

### Étape 12 — Mesurer l'écart avec le profil restricted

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

### Étape 13 — Imposer restricted et constater le rejet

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

Tente aussi de créer le pod de debug de l'Étape 11 dans `campus` :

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

### Étape 14 — Durcir les securityContext des 3 composants

**Objectif :** compléter `values-securise.yaml` pour que chaque composant respecte `restricted`, en tenant compte des besoins réels de chaque image.

Chaque réglage ferme une porte précise :

| Réglage | Porte fermée |
| :--- | :--- |
| `runAsNonRoot: true` + `runAsUser` | Un processus root dans le conteneur est root sur le nœud si l'isolation cède |
| `allowPrivilegeEscalation: false` | Pas de gain de privilèges via un binaire setuid (`no_new_privs`) |
| `capabilities.drop: ["ALL"]` | Aucun fragment des pouvoirs de root (`NET_RAW`, `CHOWN`, `SYS_ADMIN`…) |
| `readOnlyRootFilesystem: true` | Pas de binaire déposé ni de fichier modifié dans l'image : seuls les `emptyDir` sont inscriptibles |
| `seccompProfile: RuntimeDefault` | Filtre des appels système dangereux au niveau du noyau |

Contraintes de chaque image, déjà préparées par les volumes du chart (Étape 8) :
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
# Surcouche de durcissement du chart campus (Lab 02) — aucun secret dans ce fichier
ingress:
  enabled: false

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
kubectl rollout status deploy/campus-backend  -n campus --timeout=300s
kubectl rollout status deploy/campus-frontend -n campus --timeout=120s
cd ~ && campus_pf
```

> Résultat attendu : `Aucun avertissement PSA`, les trois déploiements aboutissent, `frontend: 200  api: 200`.

> **💡 Piège classique :** `readOnlyRootFilesystem: true` sans `emptyDir` sur `/tmp` fait échouer Spring Boot (`Unable to create tempDir`) et NGINX (`mkdir() "/tmp/client_temp" failed`). En cas de `CrashLoopBackOff`, lis `kubectl logs -n campus deploy/<composant> --previous` : le message désigne presque toujours le chemin qui manque.

### Étape 15 — Vérifier le durcissement

**Objectif :** prouver que chaque réglage est effectif à l'exécution et que le namespace est conforme.

```bash
for d in campus-frontend campus-backend campus-postgres; do
  echo "== $d"
  kubectl exec -n campus deploy/$d -- sh -c 'id; grep CapEff /proc/1/status; touch /intrus 2>&1 | head -1'
done
kubectl label --dry-run=server --overwrite ns campus pod-security.kubernetes.io/enforce=restricted
```

> Résultats attendus : `uid=101`, `uid=10001` et `uid=70` ; `CapEff: 0000000000000000` (aucune capability) ; `touch: /intrus: Read-only file system` ; le `label --dry-run` ne renvoie **plus aucun avertissement**.

---

## Partie D — Network Policies zero trust (≈ 30 min)

Par défaut, le réseau d'un cluster Kubernetes est plat : tout pod joint tout pod, dans tous les namespaces, sur tous les ports. Un namespace est une frontière pour RBAC et les quotas, **pas pour le réseau**. Une NetworkPolicy sélectionne des pods par leurs labels et liste ce qu'ils peuvent recevoir (`Ingress`) et émettre (`Egress`) ; dès qu'un pod est sélectionné par une politique d'un type, tout ce qui n'est pas autorisé pour ce type est refusé. Les politiques s'additionnent (OU logique).

### Étape 16 — Constater le réseau plat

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

### Étape 17 — Poser le refus par défaut et le DNS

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

> Résultat attendu : `000` (délai de 5 s dépassé), ou `502`/`504` : le frontend répond encore (le `port-forward` passe par le kubelet, pas par le réseau des pods), mais il ne joint plus le backend. Tout est fermé, y compris l'application : c'est voulu.

<details open>
<summary><strong>Point de contrôle — Dans la politique DNS, <code>namespaceSelector</code> et <code>podSelector</code> sont dans le même élément de <code>to</code>. Qu'est-ce que cela signifie ?</strong></summary>

- A) OU : tout pod de `kube-system`, ou tout pod `k8s-app=kube-dns` de n'importe quel namespace
- B) ET : uniquement les pods `k8s-app=kube-dns` **situés dans** `kube-system`
- C) Le `namespaceSelector` l'emporte et le `podSelector` est ignoré

<details>
<summary>Réponse</summary>

**B.** Dans un même élément de la liste (`- namespaceSelector: … podSelector: …`), les deux sélecteurs se combinent en ET. Écrits comme **deux** éléments (`- namespaceSelector: …` puis `- podSelector: …`), ils deviendraient un OU, bien plus large : un tiret de trop suffit à ouvrir une brèche.

</details>
</details>

### Étape 18 — Ouvrir uniquement les flux légitimes

**Objectif :** autoriser frontend → backend:8080 et backend → postgres:5432, chaque flux déclaré des deux côtés (sortie de la source, entrée de la destination).

Les flux réels de campus-app : le navigateur (via l'Ingress Controller, ou `port-forward`) → frontend:8080 ; frontend → backend:8080 (`/api`, `/actuator`, cf. `nginx.conf`) ; backend → postgres:5432 (`SPRING_DATASOURCE_URL`). Rien d'autre.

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
              kubernetes.io/metadata.name: ingress-nginx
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
<summary>Indice si le dry-run échoue ou si l'application ne répond pas</summary>

Politique 5 : sélectionne `campus-backend`, type `Egress`, destination `campus-postgres`, port `5432`. Politique 6 : sélectionne `campus-postgres`, type `Ingress`, source `campus-backend`, port `5432`. Un flux autorisé d'un seul côté reste bloqué : la sortie de la source **et** l'entrée de la destination doivent l'accepter.

</details>

> **💡 Et les sondes `readinessProbe` / `livenessProbe` ?** Avec Calico, le trafic du kubelet de son propre nœud vers ses pods reste autorisé : les sondes HTTP du backend continuent de fonctionner sous `default-deny`.

### Étape 19 — Vérifier la matrice des flux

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

> Résultats attendus : 1 et 3 passent, 2, 4, 5 et 6 sont refusés, et `campus_pf` affiche `frontend: 200  api: 200`. Si le 1 échoue, relis l'indice de l'Étape 18.

---

## Partie E — Contrôleurs d'admission avec Gatekeeper (≈ 25 min)

Chaque requête vers l'API server traverse une chaîne : **authentification** (qui es-tu ?) → **autorisation** RBAC (as-tu le droit ?) → **admission** (ce que tu envoies est-il acceptable ?), d'abord les contrôleurs *mutating* (qui modifient l'objet), puis les *validating* (qui l'acceptent ou le rejettent), puis l'écriture dans etcd. PSA est un contrôleur intégré aux règles figées. **OPA Gatekeeper** est un webhook de validation qui applique **tes** règles, écrites en Rego : une `ConstraintTemplate` décrit la logique, une `Constraint` l'active sur un périmètre.

### Étape 20 — Installer Gatekeeper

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

### Étape 21 — Interdire latest et les images sans tag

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

> **💡 Pourquoi viser aussi les Deployments ?** Si seule la ressource `Pod` est contrôlée, `kubectl apply` d'un Deployment non conforme **réussit**, puis c'est le ReplicaSet qui échoue en silence (comme à l'Étape 13). Contrôler le Deployment renvoie l'erreur directement à l'auteur.

Teste avec un déploiement « pressé » qui utilise `latest` (c'est l'objet de la démonstration) :

```bash
kubectl create deployment demo-latest -n campus --image=nginxinc/nginx-unprivileged:latest 2>&1 | tail -3
```

> Résultat attendu : des avertissements PSA `would violate PodSecurity "restricted:v1.30"` (le modèle de pod n'a pas de `securityContext`), puis le **rejet** : `admission webhook "validation.gatekeeper.sh" denied the request: [campus-image-tag] conteneur 'nginx-unprivileged' : tag 'latest' interdit`. Deux contrôleurs, deux couches.

### Étape 22 — Exiger requests et limits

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
kubectl rollout restart deploy/campus-backend deploy/campus-frontend deploy/campus-postgres -n campus
kubectl rollout status deploy/campus-backend -n campus --timeout=300s && campus_pf
```

> Résultats attendus : `pod/pod-presse created (server dry run)` ; les déploiements de campus-app redémarrent sans rejet (tags épinglés, ressources fournies par `values.yaml`), puis `frontend: 200  api: 200`.

### Étape 23 — (Option) Inventorier les pods privilégiés du cluster en mode audit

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

---

## Partie F — Atelier fil rouge : proposer un modèle de RBAC et de Network Policies pour un cluster d'entreprise (≈ 35 min)

L'Université Horizon veut héberger sur **un seul cluster** l'environnement de développement (`campus-dev`) et la production (`campus-prod`) du portail, la supervision (`monitoring`, Prometheus collecte `/actuator/prometheus` sur le backend, port 8080) et l'Ingress Controller (`ingress-nginx`). Plusieurs équipes y travaillent : développeurs (`campus-devs`), exploitation (`campus-ops`), équipe sécurité qui audite (`securite-audit`), et un pipeline CI/CD qui déploie. Ton livrable est le **modèle** d'accès et de flux de ce cluster, justifié et en partie traduit en manifests validés.

### Étape 24 — Rejouer la compromission du frontend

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

Remplis ce tableau dans ton livrable (Étape 25) :

| Mouvement | Résultat observé | Couche qui a bloqué |
| :--- | :--- | :--- |
| M1 Pivot frontend → PostgreSQL | | |
| M2 Vol du token de ServiceAccount | | |
| M3 Dépôt d'un script dans le site | | |
| M4 Opérations privilégiées | | |
| M5 Création d'un pod `hostPID` | | |

> Aucune couche n'est suffisante seule : si une NetworkPolicy était mal écrite, l'absence de token et le système de fichiers en lecture seule tiendraient encore. C'est la **défense en profondeur**.

### Étape 25 — Rédiger le modèle RBAC et Network Policies

**Objectif :** produire `~/campus-app/securite/MODELE-RBAC-NETPOL.md`, où chaque droit et chaque flux ouverts sont justifiés.

Crée le gabarit, puis complète-le (une ligne d'exemple est fournie dans chaque tableau) :

```bash
cat > ~/campus-app/securite/MODELE-RBAC-NETPOL.md <<'EOF'
# Modèle RBAC et Network Policies — cluster Université Horizon

Auteur : ______  Date : ______

## 0. Vérification sur campus (Étape 24)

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
| ingress-nginx | | | | |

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
| ingress-nginx / controller | campus-prod / campus-frontend | | | |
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

### Étape 26 — Traduire le modèle en manifests et le valider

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
    cree-par: lab02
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
    cree-par: lab02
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
    cree-par: lab02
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
    cree-par: lab02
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

Étends enfin les deux contraintes Gatekeeper de la Partie E aux nouveaux namespaces (champ `match.namespaces` de `~/campus-app/securite/gatekeeper-constraints.yaml`), réapplique, et note dans la section 6 du modèle le mode choisi pour `campus-dev` et `campus-prod`.

**Livrable attendu** (évalué par le formateur) : `MODELE-RBAC-NETPOL.md` complété (sections 0 à 7, chaque ouverture justifiée) et le dossier `~/campus-app/securite/modele/` dont les manifests passent `kubectl apply --dry-run=server`.

---

## Pour aller plus loin (hors programme)

- **Accès anonyme limité aux sondes** (Kubernetes ≥ 1.32) : une `AuthenticationConfiguration` (`--authentication-config`) avec `anonymous.conditions` restreint l'anonyme à `/livez`, `/readyz` et `/healthz`, ce qui permet enfin de couper le reste sans casser les sondes kubeadm.
- **Chiffrement avec KMS v2** : clé maîtresse hors du control plane (AWS KMS, Vault), rotation des clés, `kubectl get secrets -A -o json | kubectl replace -f -` après chaque rotation.
- **Secrets hors du cluster** : External Secrets Operator ou Sealed Secrets, pour qu'aucun mot de passe ne transite par un fichier de valeurs.
- **ValidatingAdmissionPolicy** (règles CEL natives, GA depuis Kubernetes 1.30) : alternative intégrée à Gatekeeper pour les règles simples, sans webhook.
- **Vérification des signatures d'images à l'admission** (Sigstore policy-controller, Kyverno `verifyImages`) et épinglage par digest (`postgres:16-alpine@sha256:…`).
- **Politiques réseau globales** Calico (`GlobalNetworkPolicy`) pour imposer un refus par défaut à tous les namespaces d'un coup.

---

## Nettoyage

Supprime ce que l'atelier a créé. Le chiffrement des Secrets au repos est **conservé** : c'est un durcissement utile aux autres ateliers et sans effet sur eux.

```bash
pkill -f "port-forward svc/campus-frontend" 2>/dev/null || true
helm uninstall campus -n campus 2>/dev/null || true
kubectl delete namespace campus demo-evasion --ignore-not-found
kubectl delete namespace -l cree-par=lab02 --ignore-not-found
kubectl delete clusterrole,clusterrolebinding,csr -l cree-par=lab02 --ignore-not-found
kubectl delete csr alice --ignore-not-found
kubectl delete constraints --all 2>/dev/null || true
kubectl delete constrainttemplate k8scampusimagetag k8scampusresources k8scampusnoprivileged --ignore-not-found
helm uninstall gatekeeper -n gatekeeper-system 2>/dev/null || true
kubectl get crd -o name | grep -E 'gatekeeper\.sh' | xargs -r kubectl delete
kubectl delete namespace gatekeeper-system --ignore-not-found
rm -f /tmp/campus-token /tmp/campus-ca.crt /tmp/pod-presse.yaml
rm -f ~/campus-app/securite/acces/alice.* ~/campus-app/securite/acces/ca.crt
```

> Garde `~/campus-app/securite/` (modèle, manifests, `values-securise.yaml`) : c'est ton livrable, réutilisable aux Labs 03 et 04. Le fichier `securite/acces/db-password` peut être supprimé si tu ne redéploies plus le chart durci.

<details>
<summary>Revenir sans chiffrement au repos (uniquement si le formateur le demande)</summary>

L'ordre compte, sinon les Secrets deviennent illisibles : 1) sur `k8s-control`, place `- identity: {}` **en premier** dans `/etc/kubernetes/enc/encryption-config.yaml` et attends le redémarrage de l'API server ; 2) réécris tous les Secrets (`kubectl get secrets -A -o json | kubectl replace -f -`) ; 3) restaure `~/kube-apiserver.yaml.bak` dans `/etc/kubernetes/manifests/`.

</details>

---

## Ce qui vient de se passer

| Partie | Faille constatée sur campus-app | Remédiation | Preuve |
| :--- | :--- | :--- | :--- |
| A | Token monté dans chaque pod ; Secret en clair dans etcd ; kubeconfig administrateur valable un an | Chiffrement `secretbox` au repos ; constat des protections kubelet / etcd / anonyme | En-tête `k8s:enc:secretbox:v1:key1` dans etcd |
| B | `RoleBinding` `edit` sur `default` : vol du mot de passe ; mot de passe dans `values.yaml` | ServiceAccounts dédiés sans token ; rôles d'équipe ; certificat nominatif 8 h ; mot de passe aléatoire hors Git | Token volé → `401` ; `auth can-i` conformes |
| C | Backend root ; un pod `hostPID` + `hostPath` lit le nœud | PSA `restricted` (warn → enforce) ; `securityContext` complet sur les 3 composants | Pods en UID 101 / 10001 / 70, `CapEff` nul, `Read-only file system` |
| D | Réseau plat : frontend → base, tout pod → Actuator, sortie Internet | Default-deny + DNS + 3 flux déclarés des deux côtés | Matrice de 6 tests |
| E | Rien n'empêche `latest` ni un pod sans limites | Gatekeeper : 2 contraintes `deny`, 1 audit `dryrun` | Rejets `validation.gatekeeper.sh` |
| F | Un cluster partagé sans modèle d'accès | Modèle RBAC × flux justifié, manifests validés | `MODELE-RBAC-NETPOL.md`, `--dry-run=server` |

---

## Points clés

- L'API server est la seule porte légitime du cluster : kubelet et etcd exigent des certificats, et toute requête passe par authentification → autorisation RBAC → admission.
- Un Secret n'est que du base64 : RBAC (qui peut `get secrets`, créer des pods ou modifier des Deployments) est la vraie barrière, le chiffrement au repos protège etcd et ses sauvegardes.
- Un ServiceAccount dédié par composant, `automountServiceAccountToken: false` quand l'API n'est pas utilisée : un pod compromis ne détient alors aucune clé du cluster.
- RBAC au moindre privilège : sujets nominatifs ou groupes, verbes et ressources explicites, `Role` + `RoleBinding` plutôt que cluster-wide, vérifié par `kubectl auth can-i --as`.
- Pod Security Admission s'introduit en douceur (`label --dry-run=server`, puis `warn`/`audit`, puis `enforce`) ; `restricted` exige que les protections soient **déclarées** dans le manifest.
- Un namespace n'est pas une frontière réseau : default-deny en entrée **et** en sortie, DNS, puis chaque flux ouvert des deux côtés.
- PSA et Gatekeeper sont complémentaires : profils normalisés d'un côté, règles maison (tags, ressources, exceptions) de l'autre, avec `dryrun` pour inventorier avant de bloquer.

---

## Questions de réflexion

1. bob (ops) ne peut pas `get secrets`, mais il peut `patch deployments` dans `campus`. Comment pourrait-il quand même obtenir le mot de passe PostgreSQL, et comment le modèle devrait-il en tenir compte ?
2. Le chiffrement au repos est actif, pourtant `kubectl get secret` affiche toujours le mot de passe. Contre quels scénarios d'attaque précis ce chiffrement protège-t-il, et contre lesquels ne fait-il rien ?
3. Quand choisirais-tu de garder un namespace en `warn` plutôt qu'en `enforce`, et quel risque prends-tu pendant cette période ?
4. Tes NetworkPolicies filtrent par labels de pods. Qui, dans ton modèle RBAC, peut modifier ces labels, et que pourrait-il en faire ?
5. Quels droits RBAC donnerais-tu au ServiceAccount d'un pipeline CI/CD qui déploie campus-app en production avec Helm, sachant que Helm stocke ses releases dans des Secrets ?
6. Un éditeur fournit un chart dont un DaemonSet exige `privileged: true`. Quelle démarche suis-tu avant de l'accepter dans le cluster ?

---

## Checklist de validation

- [ ] `etcd_get /registry/secrets/campus/campus-postgres-secret | grep -a -o "k8s:enc:[a-z]*:v1:[a-z0-9]*"` → `k8s:enc:secretbox:v1:key1`.
- [ ] `kubectl exec -n campus deploy/campus-backend -- ls /var/run/secrets/kubernetes.io/serviceaccount` → `No such file or directory`, et le token volé à l'Étape 3 reçoit un `401`.
- [ ] `kubectl auth can-i get secrets -n campus --as=bob --as-group=campus-ops` → `no` ; `kubectl auth can-i patch deployments -n campus --as=bob --as-group=campus-ops` → `yes`.
- [ ] `kubectl --kubeconfig=~/campus-app/securite/acces/alice.kubeconfig auth whoami` affichait `alice` / `campus-devs`, avec un certificat valable 8 heures.
- [ ] `kubectl get ns campus --show-labels` → `pod-security.kubernetes.io/enforce=restricted`, et `kubectl label --dry-run=server --overwrite ns campus pod-security.kubernetes.io/enforce=restricted` ne renvoie aucun avertissement.
- [ ] `kubectl exec -n campus deploy/campus-backend -- id` → `uid=10001` ; `touch /intrus` → `Read-only file system` dans les 3 composants.
- [ ] La matrice de l'Étape 19 donne 1 et 3 autorisés, 2, 4, 5 et 6 refusés, et `campus_pf` → `frontend: 200  api: 200`.
- [ ] `kubectl create deployment demo-latest -n campus --image=nginxinc/nginx-unprivileged:latest` est rejeté par `[campus-image-tag]`, et `/tmp/pod-presse.yaml` d'origine par `[campus-resources]`.
- [ ] `~/campus-app/securite/MODELE-RBAC-NETPOL.md` est complété (sections 0 à 7) et `kubectl apply --dry-run=server -f ~/campus-app/securite/modele/` passe sans erreur.
