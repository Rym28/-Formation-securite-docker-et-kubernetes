# Lab 03 — Sécurité des pods et durcissement du runtime

## Objectif

Un pod Kubernetes est plus qu'un simple conteneur. C'est une unité d'exécution avec des capacités d'interaction avec le système hôte qui, si mal configurées, peuvent permettre l'évasion du conteneur vers le nœud physique.

Capabilities Linux, `privileged: true`, `hostPID`, `hostNetwork`, `hostPath` — chacune de ces configurations ouvre une brèche entre le conteneur et l'hôte. Un pod qui monte `/etc` de l'hôte en lecture-écriture peut modifier la configuration SSH du nœud. Un pod `privileged` peut charger des modules kernel. Un pod avec `hostPID: true` peut voir et interagir avec tous les processus du système.

Pod Security Admission (PSA) et les securityContext sont les outils pour fermer ces brèches.

Tu vas :
- Identifier les configurations dangereuses dans des manifestes réels et les corriger
- Démontrer l'accès au système hôte depuis un pod trop permissif
- Activer Pod Security Admission avec les profils `baseline` et `restricted`
- Appliquer `readOnlyRootFilesystem`, `runAsNonRoot`, `allowPrivilegeEscalation: false`, `capabilities.drop: ALL`
- Valider la configuration avec Kubesec

La règle : **le durcissement du pod est la dernière ligne de défense entre une faille applicative et une compromission du nœud physique.**

---

## Étape 1 — Identifier les configurations dangereuses

**Objectif :** déployer des pods avec des configurations dangereuses et mesurer leur score de sécurité pour comprendre ce qu'un attaquant peut exploiter.

```bash
kubectl create namespace pod-security-lab
```

Déployer un pod volontairement dangereux avec toutes les mauvaises pratiques activées :

```bash
kubectl apply -f - << 'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: dangerous-pod
  namespace: pod-security-lab
spec:
  hostPID: true
  hostNetwork: true
  containers:
  - name: app
    image: alpine:3.18
    command: ["sleep", "3600"]
    securityContext:
      privileged: true
    volumeMounts:
    - name: host-etc
      mountPath: /host-etc
  volumes:
  - name: host-etc
    hostPath:
      path: /etc
YAML
```

> Ce pod cumule intentionnellement toutes les configurations dangereuses : `hostPID` (partage l'espace PID du nœud), `hostNetwork` (partage le réseau du nœud), `privileged: true` (supprime l'isolation kernel), `hostPath /etc` (monte le répertoire de configuration du nœud).

```bash
kubectl wait --for=condition=Ready pod/dangerous-pod -n pod-security-lab --timeout=60s
```

Voir tous les processus du nœud hôte via `hostPID` :

```bash
kubectl exec -n pod-security-lab dangerous-pod -- ps aux | head -15
```

> `hostPID: true` partage l'espace de noms PID avec le nœud — le pod voit tous les processus hôte (kubelet, containerd, etc.).

Lire le répertoire `/etc` du nœud via le mount `hostPath` :

```bash
kubectl exec -n pod-security-lab dangerous-pod -- ls /host-etc/ | head -10
```

> Le contenu est celui du nœud hôte — y compris `/etc/kubernetes/` si accessible.

Lister les interfaces réseau du nœud via `hostNetwork` :

```bash
kubectl exec -n pod-security-lab dangerous-pod -- ip addr show | grep -E "^[0-9]|inet "
```

> Les IPs affichées sont celles du nœud hôte, pas celles du pod.

<details open>
<summary><strong>Point de contrôle — Que permet hostPID: true ?</strong></summary>

Choisir la bonne réponse :

- A) Le pod peut voir uniquement ses propres processus
- B) Le pod partage l'espace de noms PID avec le nœud — il peut voir et envoyer des signaux à tous les processus hôte
- C) Le pod peut démarrer plus de processus en parallèle

<details>
<summary>Réponse</summary>

**B — partage de l'espace PID avec le nœud.**

Avec `hostPID: true`, le pod voit tous les processus du nœud hôte, y compris kubelet, containerd, et tous les autres pods. Un attaquant peut injecter du code dans ces processus ou envoyer des signaux pour les tuer. C'est un vecteur d'évasion de conteneur direct.

</details>
</details>

---

## Étape 2 — Appliquer le securityContext au moindre privilège

**Objectif :** durcir les pods avec un securityContext complet — utilisateur non-root, filesystem en lecture seule, capabilities droppées.

Supprimer le pod dangereux :

```bash
kubectl delete pod dangerous-pod -n pod-security-lab
```

Déployer un pod avec toutes les protections activées :

```bash
# Pod sécurisé avec toutes les protections activées
kubectl apply -f - << 'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: secure-pod
  namespace: pod-security-lab
spec:
  securityContext:
    runAsNonRoot: true
    runAsUser: 1000
    runAsGroup: 1000
    fsGroup: 1000
    seccompProfile:
      type: RuntimeDefault
  containers:
  - name: app
    image: alpine:3.18
    command: ["sleep", "3600"]
    securityContext:
      allowPrivilegeEscalation: false
      readOnlyRootFilesystem: true
      capabilities:
        drop: ["ALL"]
    resources:
      limits:
        cpu: "100m"
        memory: "64Mi"
    volumeMounts:
    - name: tmp
      mountPath: /tmp
  volumes:
  - name: tmp
    emptyDir: {}
YAML

kubectl wait --for=condition=Ready pod/secure-pod -n pod-security-lab --timeout=60s

# Vérifier que le pod tourne en non-root
kubectl exec -n pod-security-lab secure-pod -- id
```

> Attendu : `uid=1000 gid=1000 groups=1000` — le processus tourne bien en non-root.

<details open>
<summary><strong>Point de contrôle — Que fait capabilities.drop: ["ALL"] ?</strong></summary>

Choisir la bonne réponse :

- A) Désactive le réseau dans le conteneur
- B) Supprime toutes les Linux capabilities du conteneur — il ne peut plus faire d'opérations privilégiées même en tant que root
- C) Empêche le conteneur de créer des fichiers

<details>
<summary>Réponse</summary>

**B — supprime toutes les Linux capabilities.**

Les Linux capabilities divisent les privilèges root en unités granulaires (NET_ADMIN, SYS_PTRACE, CAP_KILL, etc.). En droppant ALL, même si le processus tourne en UID 0, il ne peut plus réaliser d'opérations privilégiées comme charger des modules kernel, modifier les interfaces réseau, ou utiliser ptrace. C'est la défense en profondeur contre le root dans le conteneur.

</details>
</details>

---

## Étape 3 — Activer Pod Security Admission

**Objectif :** appliquer un profil PSA au namespace pour que Kubernetes rejette automatiquement tout pod non conforme au standard `restricted`.

```bash
# Créer un namespace avec le profil restricted
kubectl apply -f - << 'YAML'
apiVersion: v1
kind: Namespace
metadata:
  name: restricted-ns
  labels:
    pod-security.kubernetes.io/enforce: restricted
    pod-security.kubernetes.io/enforce-version: latest
    pod-security.kubernetes.io/warn: restricted
    pod-security.kubernetes.io/warn-version: latest
YAML

# Tenter de déployer un pod non conforme — doit être bloqué
kubectl run bad-pod \
  --image=nginx:alpine \
  -n restricted-ns 2>&1

# Le pod sécurisé doit passer
kubectl apply -f - << 'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: compliant-pod
  namespace: restricted-ns
spec:
  securityContext:
    runAsNonRoot: true
    runAsUser: 1000
    seccompProfile:
      type: RuntimeDefault
  containers:
  - name: app
    image: alpine:3.18
    command: ["sleep", "3600"]
    securityContext:
      allowPrivilegeEscalation: false
      readOnlyRootFilesystem: true
      capabilities:
        drop: ["ALL"]
YAML
```

<details open>
<summary><strong>Point de contrôle — Que se passe-t-il si un pod non conforme est déployé dans un namespace restricted ?</strong></summary>

Choisir la bonne réponse :

- A) Le pod démarre avec un avertissement mais fonctionne normalement
- B) Le pod est bloqué par l'API server avant même d'être créé
- C) Le pod démarre puis est supprimé automatiquement après 60 secondes

<details>
<summary>Réponse</summary>

**B — bloqué par l'API server.**

Pod Security Admission est un admission controller intégré dans l'API server. Avec le mode `enforce`, tout pod qui ne respecte pas le profil est rejeté au moment de la création — il ne sera jamais schedulé. L'utilisateur reçoit un message d'erreur précis indiquant quelle règle est violée.

</details>
</details>

---

## Étape 4 — Scorer un manifeste avec Kubesec

**Objectif :** utiliser Kubesec pour obtenir un score de sécurité quantifié sur un manifeste et identifier les contrôles manquants.

Installer kubesec s'il n'est pas déjà disponible :

```bash
which kubesec || (
  curl -sSL https://github.com/controlplaneio/kubesec/releases/latest/download/kubesec_linux_amd64.tar.gz \
    -o /tmp/kubesec.tar.gz &&
  tar xzf /tmp/kubesec.tar.gz -C /tmp/ &&
  sudo mv /tmp/kubesec /usr/local/bin/kubesec
)
```

Scorer le pod sécurisé en cours d'exécution :

```bash
kubectl get pod secure-pod -n pod-security-lab -o yaml | kubesec scan - | jq
```

> **Score attendu : positif** — chaque bonne pratique (`runAsNonRoot`, `readOnlyRootFilesystem`, `capabilities.drop`, `seccompProfile`) rapporte des points.

Créer un manifeste délibérément dangereux pour comparaison :

```bash
cat << 'YAML' > /tmp/test-manifest.yaml
apiVersion: v1
kind: Pod
metadata:
  name: test
spec:
  containers:
  - name: app
    image: nginx
    securityContext:
      privileged: true
YAML
```

Scanner le manifeste dangereux via l'API kubesec en ligne :

```bash
curl -sSX POST --data-binary @/tmp/test-manifest.yaml \
  https://v2.kubesec.io/scan | python3 -m json.tool
```

> **Score attendu : négatif** — `privileged: true` est la configuration la plus dangereuse possible. Un score négatif signifie que les risques l'emportent sur les protections — ce pod ne devrait jamais être déployé en production.

---

## Nettoyage

```bash
kubectl delete namespace pod-security-lab restricted-ns
```

---

## Ce qui vient de se passer

Tu as démontré concrètement l'accès au nœud hôte depuis un pod dangereux, puis appliqué l'ensemble des protections securityContext. Tu as aussi activé Pod Security Admission pour bloquer les pods non conformes au niveau de l'API server — avant même qu'ils ne soient schedulés.

---

## Points clés

- Les pods s'exécutent en tant que root par défaut — `runAsNonRoot: true` corrige cela
- `hostPID`, `hostNetwork`, `hostPath` cassent l'isolation conteneur/hôte
- `capabilities.drop: ALL` + `allowPrivilegeEscalation: false` = défense en profondeur
- Pod Security Admission avec `restricted` bloque les manifestes non conformes à l'API server
- `readOnlyRootFilesystem: true` empêche l'écriture de malware dans le conteneur
- `seccompProfile: RuntimeDefault` filtre les syscalls dangereux au niveau kernel
