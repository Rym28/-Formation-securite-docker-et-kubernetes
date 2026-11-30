# Atelier 00 : Installation du Cluster — De Minikube au cluster multi-nœuds Kubeadm

### Objectifs Pédagogiques :
* **Installer** un cluster local mono-nœud avec **Minikube**.
* **Lancer** depuis **AWS CloudShell** le poste de travail EC2 **`bootstrap`**, outillé automatiquement (Docker, Minikube, `kubectl`, Terraform, AWS CLI, Helm).
* **Obtenir** par script un cluster **Kubeadm** multi-nœuds (1 control plane, 2 workers, CNI **Calico**) provisionné par **Terraform**.
* **Administrer** le cluster depuis votre poste avec `kubectl` et maîtriser son coût (arrêt, redémarrage, destruction).

<div class="admonition info" markdown>
<p class="admonition-title"><strong>Compatibilité OS</strong></p>

L'exercice 1 se fait sur **votre poste** (Windows, macOS ou Linux). À l'exercice 2, le cluster est créé depuis **AWS CloudShell**, qui pilote l'instance `bootstrap` (Ubuntu 24.04), puis administré depuis **votre poste** avec `kubectl`.

</div>

<div class="admonition note" markdown>
<p class="admonition-title"><strong>Environnement : votre poste, puis CloudShell</strong></p>

Le libellé en gras au-dessus de chaque bloc indique où lancer les commandes : **Votre poste** ou **CloudShell** (terminal de la console AWS).

</div>

---

## Contexte Métier

Le **Campus Summer Portal** (frontend Nginx, API Spring Boot, base PostgreSQL) se développe sur **Minikube**, mais s'éprouve sur un cluster **multi-nœuds** : 1 Control Plane et 2 Workers. Les postes de l'équipe étant souvent verrouillés, ce cluster se pilote depuis un **poste de travail dans le cloud**, l'instance EC2 **`bootstrap`**, identique pour tous et recréable en quelques minutes.

| Qui ? | Fait quoi ? |
| :--- | :--- |
| **Vous** (CloudShell) | Lancez `bootstrap` avec `launch-bootstrap.sh`. |
| **`bootstrap-ec2.sh`** (premier démarrage de `bootstrap`) | Installe Docker, Minikube, `kubectl` v1.30, Terraform, AWS CLI v2, Helm ; clone le dépôt dans `~/formation`. |
| **`create-cluster.sh`** (lancé par `bootstrap-ec2.sh`) | Crée les 3 nœuds avec Terraform, puis assemble le cluster : `kubeadm init`, Calico, `kubeadm join`, composants de la formation (StorageClass, Ingress Controller Traefik). |

<div class="admonition note" markdown>
<p class="admonition-title"><strong>Budget AWS Academy : 50 $ pour toute la formation</strong></p>

`bootstrap` (`t3.large`, environ 0,08 $/h) et les 3 nœuds du cluster sont facturés tant qu'ils tournent : arrêtez-les chaque soir (étape 8 de l'exercice 2).

</div>

---

## Prérequis logiciels

Les ateliers 01 à 14 se font **sur ton poste** : tu écris les fichiers dans VS Code et tu lances les commandes dans ton terminal. `bootstrap` (exercice 2) ne sert qu'à créer le cluster AWS. Installe ces outils **avant le premier jour**.

### Sur ton poste

| Outil | Pourquoi | Vérification |
| :--- | :--- | :--- |
| **Docker Desktop** (Windows, macOS) ou Docker Engine + Compose (Linux) | Construire et lancer les conteneurs (ateliers 01 à 05, 13, 14) | `docker version` et `docker compose version` |
| **Git** (sous Windows : Git for Windows, qui fournit aussi **Git Bash**) | Cloner le dépôt ; Git Bash lance les scripts d'auto-évaluation | `git --version` |
| **VS Code** | Écrire les Dockerfiles, manifests et livrables | — |
| **`kubectl`** v1.30 | Piloter le cluster (ateliers 06 à 14) | `kubectl version --client` |
| **Helm** v3 | Installer campus-app et les outils dans le cluster (ateliers 06 à 14) | `helm version` |
| **`jq`** | Filtrer les sorties JSON | `jq --version` |
| Navigateur récent | Console AWS, CloudShell, GitHub, Grafana | — |
| Accès **AWS Academy Learner Lab** | Héberge le cluster | Bouton **Start Lab** accessible |
| Compte **GitHub** personnel | Dépôts, GitHub Actions, registre GHCR (ateliers 03, 04, 05, 11) | Connexion sur github.com |

Installe ce qui manque :

**Windows (PowerShell)**

```powershell
winget install Docker.DockerDesktop Git.Git Microsoft.VisualStudioCode Kubernetes.kubectl Helm.Helm jqlang.jq
```

**macOS (Bash)**

```bash
brew install --cask docker visual-studio-code
brew install git kubectl helm jq
```

**Linux (Bash, Ubuntu)** : Docker Engine selon <https://docs.docker.com/engine/install/ubuntu/>, puis :

```bash
sudo apt-get install -y git jq
sudo snap install kubectl --classic --channel=1.30/stable
sudo snap install helm --classic
```

Ferme et rouvre ton terminal, puis vérifie : `docker version`, `kubectl version --client`, `helm version`, `jq --version`.

> **⚠️ Réseau d'entreprise.** Le port **6443** (API Kubernetes) doit sortir vers AWS, et Docker Desktop doit pouvoir télécharger des images. Sinon, préviens le formateur avant la session.

### Installé par chaque atelier (`scripts/starter/`)

Chaque atelier est **indépendant**. Son étape 0 lance deux scripts, en version **PowerShell** (`.ps1`, Windows) ou **Bash** (`.sh`, Linux et macOS) :

- `01-installer-prerequis` installe les outils de l'atelier dans `~/.formation-securite/bin` (versions épinglées, empreintes SHA-256 vérifiées, sans effet si déjà présents) ;
- `02-preparer-environnement` recrée son point de départ.

| Outil | Version | Rôle | Utilisé dans |
| :--- | :--- | :--- | :--- |
| **Trivy** | 0.76.2 | Vulnérabilités des images et des configurations | Ateliers 03, 04, 05, 13, 14 |
| **Hadolint** | 2.15.1 | Analyse des Dockerfiles | Ateliers 04, 05, 11 |
| **Kubesec** | 2.14.2 | Score de sécurité des manifests | Ateliers 09, 11 |
| **Checkov** | 3.4.0 (image Docker `bridgecrew/checkov`) | Analyse des manifests, charts et Terraform | Ateliers 09, 11 |
| **tfsec** | 1.28.14 | Analyse Terraform | Ateliers 09, 11 |
| **`gh`** | 2.65.0 | GitHub en ligne de commande | Ateliers 03, 04, 05, 11 |
| **Docker Bench for Security** | 1.6.0 | Audit CIS de l'hôte Docker | Atelier 14 |

Les composants du cluster (Gatekeeper, Loki, kube-prometheus-stack, Falco, kube-bench) sont installés par les ateliers qui les utilisent.

---

## Exercice 1 : Le cluster local avec Minikube

### Étape 1 : Vérifier Docker et Minikube

Prérequis : 2 vCPU, 4 Go de RAM libres et **Docker Desktop** démarré.

**Votre poste**

```bash
docker ps
minikube version
```

<div class="admonition info" markdown>
<p class="admonition-title"><strong>Poste verrouillé (pas de Docker, pas de droits admin) ?</strong></p>

Passez directement à l'**exercice 2** : Minikube est aussi installé sur `bootstrap` (`bootstrap minikube start --driver=docker` dans CloudShell).

</div>

### Étape 2 : Installer Minikube (si `minikube` n'est pas reconnu)

| Système | Commande |
| :--- | :--- |
| Windows (PowerShell) | `winget install Kubernetes.minikube` |
| macOS | `brew install minikube` |
| Linux | `curl -LO https://storage.googleapis.com/minikube/releases/latest/minikube-linux-amd64 && sudo install minikube-linux-amd64 /usr/local/bin/minikube` |

### Étape 3 : Démarrer le cluster

**Votre poste**

```bash
minikube start --cpus=2 --memory=4096 --driver=docker
kubectl get nodes
```

Résultat attendu : un seul nœud, `minikube`, à l'état `Ready`.

---

## Exercice 2 : Le cluster multi-nœuds Kubeadm avec `bootstrap`

### Étape 1 : Démarrer le Learner Lab

1. Sur **AWS Academy**, ouvrez le cours **AWS Academy Learner Lab** → **Modules** → **Launch AWS Academy Learner Lab**.

    ![AWS Academy : Modules puis Launch AWS Academy Learner Lab](img/aws-academy-modules.png)

2. Cliquez sur **Start Lab** et attendez que le voyant passe au **vert**.

    ![Voyant vert Ready](img/img_1.png)

3. Cliquez sur **AWS** (à côté du voyant) : la console AWS s'ouvre. Vérifiez la région en haut à droite : **N. Virginia (`us-east-1`)** ou **Oregon (`us-west-2`)**, seules régions autorisées.

### Étape 2 : Ouvrir CloudShell

Dans la barre du haut de la console AWS, cliquez sur l'icône **CloudShell** (`>_`). Un terminal s'ouvre en bas de page, déjà connecté à votre Learner Lab : l'AWS CLI y est installée, aucun identifiant n'est à copier.

### Étape 3 : Lancer `bootstrap` et la création du cluster

**CloudShell**

```bash
curl -fsSL https://raw.githubusercontent.com/Rym28/-Formation-securite-docker-et-kubernetes/main/labs/00-Installation-Cluster/scripts/launch-bootstrap.sh | bash
```

En une minute, le script :

1. crée le groupe de sécurité `bootstrap-sg` (SSH) ;
2. lance l'instance `bootstrap` (Ubuntu 24.04, `t3.large`, 30 Gio, rôle IAM **`LabInstanceProfile`**) ;
3. installe dans CloudShell la commande **`bootstrap`**, qui pilote l'instance par SSH (EC2 Instance Connect, sans clé à télécharger) ;
4. affiche le journal d'installation de l'instance (étape 4).

| Commande **CloudShell** | Effet |
| :--- | :--- |
| `bootstrap logs` | Suit le journal d'installation ; s'arrête seul à la fin |
| `bootstrap <commande>` | Exécute une commande sur `bootstrap`, par exemple `bootstrap kubectl get nodes` |
| `bootstrap` | Ouvre un terminal sur `bootstrap` (sortie : `exit`) |

<div class="admonition tip" markdown>
<p class="admonition-title"><strong>Commande relançable</strong></p>

Si `bootstrap` existe déjà, le script la redémarre au lieu d'en créer une seconde : c'est aussi la commande du matin.

</div>

<details class="tip" markdown>
<summary><strong>Indice : le lanceur échoue</strong></summary>

* « AWS refuse l'accès » ou `ExpiredToken` : le Learner Lab n'est pas démarré ou la session a expiré. Relancez **Start Lab**, puis rouvrez CloudShell.
* Profil `LabInstanceProfile` ou type d'instance refusé : vérifiez la région (`us-east-1` ou `us-west-2`) et essayez `t3.medium` : `| bash -s -- --type t3.medium`.

</details>

### Étape 4 : Suivre l'installation

Le lanceur affiche déjà le journal. Si vous l'avez quitté (`Ctrl+C`) ou si CloudShell s'est fermé, reprenez le suivi :

**CloudShell**

```bash
bootstrap logs
```

Comptez 3 minutes pour les outils, puis environ 10 minutes pour le cluster. Le suivi s'arrête seul sur :

```text
==> Instance bootstrap prête. Journal complet : /var/log/bootstrap-ec2.log
```

<details class="tip" markdown>
<summary><strong>Indice : la commande <code>bootstrap</code> ne répond pas ou est introuvable</strong></summary>

* `bootstrap: command not found` : relancez la commande de l'étape 3, qui la réinstalle dans CloudShell.
* « Attente de SSH » qui dure : attendez 1 à 2 minutes après le lancement (premier démarrage).
* « aucune instance bootstrap en marche » : l'instance est arrêtée ; relancez la commande de l'étape 3.

</details>

### Étape 5 : Vérifier les outils et le cluster

**CloudShell**

```bash
bootstrap "docker --version; minikube version --short; kubectl version --client; terraform version; helm version --short"
bootstrap kubectl get nodes -o wide
bootstrap kubectl get pods -n kube-system
bootstrap kubectl get pods -A -l k8s-app=calico-node
bootstrap kubectl get storageclass
bootstrap kubectl get pods,svc -n traefik
bootstrap kubectl get ingressclass
```

Résultat attendu : les 3 nœuds sont `Ready`, les pods `calico-node` et `coredns` sont `Running`, la StorageClass `local-path` est marquée `(default)`, le pod `traefik` est `Running` avec un Service `NodePort` `80:30080/TCP,443:30443/TCP`, et l'IngressClass `traefik` est marquée par défaut.

```text
NAME           STATUS   ROLES           AGE   VERSION
k8s-control    Ready    control-plane   6m    v1.30.x
k8s-worker-1   Ready    <none>          4m    v1.30.x
k8s-worker-2   Ready    <none>          4m    v1.30.x
```

<details class="example" markdown>
<summary><strong>Ce que <code>create-cluster.sh</code> a fait à votre place</strong></summary>

| Étape | Commande clé | Où |
| :--- | :--- | :--- |
| 3 instances EC2 (`k8s-control`, `k8s-worker-1`, `k8s-worker-2`) | `terraform apply` | `bootstrap` |
| `containerd`, `kubeadm`, `kubelet`, `kubectl` | `bootstrap.sh` (User Data des nœuds) | Les 3 nœuds |
| Initialisation du Control Plane | `sudo kubeadm init --pod-network-cidr=192.168.0.0/16 --apiserver-cert-extra-sans=<IP_PUBLIQUE_CONTROL>` | `k8s-control` |
| Plugin réseau (CNI) | Calico v3.28.2 par l'opérateur Tigera (`tigera-operator.yaml` + `custom-resources.yaml`, pods dans `calico-system`) | `k8s-control` |
| Raccordement des Workers | `sudo kubeadm join <IP_PRIVEE_CONTROL>:6443 --token … --discovery-token-ca-cert-hash sha256:…` (généré par `kubeadm token create --print-join-command`) | Les 2 workers |
| Composants de la formation | `setup-addons.sh` (StorageClass `local-path`, Helm, alias `k`, **Ingress Controller Traefik** v3.7.20 (chart 42.4.3) en NodePort 30080/30443, IngressClass `traefik` par défaut) | `k8s-control` |
| Kubeconfig | Copie de `/etc/kubernetes/admin.conf` dans `~/.kube/config` | `bootstrap` |

Le script est relançable : chaque étape déjà faite est sautée.

</details>

<details class="tip" markdown>
<summary><strong>Indice : le journal affiche « La création du cluster a échoué »</strong></summary>

* Relancez la création : `bootstrap cluster-create`. Elle reprend là où elle s'est arrêtée.
* Aucun rôle IAM sur l'instance : console **EC2** → `bootstrap` → **Actions** → **Sécurité** → **Modifier le rôle IAM** → `LabInstanceProfile` → **Mettre à jour**, attendez 30 secondes, puis `bootstrap cluster-create`.
* `InvalidGroup.Duplicate: The security group 'k8s-formation-sg' already exists` : un cluster a déjà été créé ailleurs (depuis votre PC, ou par une ancienne instance `bootstrap`), et son état Terraform n'est pas sur `bootstrap`. Supprimez ses restes, puis relancez `bootstrap cluster-create` :

    **CloudShell**

    ```bash
    IDS=$(aws ec2 describe-instances --filters Name=tag:Project,Values=Kubernetes-Administration Name=instance-state-name,Values=pending,running,stopping,stopped --query "Reservations[].Instances[].InstanceId" --output text)
    [ -n "$IDS" ] && aws ec2 terminate-instances --instance-ids $IDS >/dev/null && aws ec2 wait instance-terminated --instance-ids $IDS
    for A in $(aws ec2 describe-addresses --filters Name=tag:Project,Values=Kubernetes-Administration --query "Addresses[].AllocationId" --output text); do aws ec2 release-address --allocation-id "$A"; done
    aws ec2 delete-security-group --group-name k8s-formation-sg
    ```

</details>

### Étape 6 : Récupérer le kubeconfig du cluster

Le **kubeconfig** est le fichier qui donne à `kubectl` l'adresse de l'API Server et votre certificat d'administrateur. Le script l'a préparé sur `bootstrap`, avec l'IP publique de `k8s-control` (fixe : Elastic IP).

#### 6.1 L'extraire dans CloudShell

**CloudShell**

```bash
bootstrap cat formation/labs/00-Installation-Cluster/terraform/kubeconfig.yaml > kubeconfig.yaml
head -n 5 kubeconfig.yaml
```

Résultat attendu : le fichier commence par `apiVersion: v1` et contient `server: https://<IP publique>:6443`.

#### 6.2 Le télécharger sur votre poste

Dans CloudShell : **Actions** (en haut à droite) → **Télécharger le fichier** → chemin `kubeconfig.yaml` → **Télécharger**. Le navigateur l'enregistre dans votre dossier **Téléchargements**.

<div class="admonition warning" markdown>
<p class="admonition-title"><strong>Ce fichier donne tous les droits sur votre cluster</strong></p>

Ne committez et ne partagez jamais `kubeconfig.yaml`.

</div>

### Étape 7 : Piloter le cluster depuis votre poste

#### 7.1 Vérifier `kubectl`

**Votre poste**

```bash
kubectl version --client
```

Commande non reconnue ? Installez-la (`winget install Kubernetes.kubectl`, `brew install kubectl`, ou [procédure Linux](https://kubernetes.io/docs/tasks/tools/install-kubectl-linux/)), puis rouvrez votre terminal.

#### 7.2 Récupérer les énoncés et ranger le kubeconfig

Les ateliers suivants appliquent des fichiers du dépôt depuis votre poste. Clonez-le, puis rangez-y le kubeconfig (dossier ignoré par Git) :

**Votre poste — Windows (PowerShell)**

```powershell
# Autoriser les scripts .ps1 des ateliers (pour ton compte uniquement)
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned -Force
# Cloner dans un dossier court : Windows limite les chemins à 260 caractères
cd C:\
git clone https://github.com/Rym28/-Formation-securite-docker-et-kubernetes.git formation
cd formation
# Ranger le kubeconfig téléchargé (dossier ignoré par Git)
Move-Item "$HOME\Downloads\kubeconfig.yaml" .\labs\00-Installation-Cluster\terraform\kubeconfig.yaml -Force
```

Pas les droits d'écrire dans `C:\` ? Clone dans `$HOME\formation` : ce chemin reste court.

**Votre poste — Linux / macOS (Bash)**

```bash
# Cloner le dépôt de formation
git clone https://github.com/Rym28/-Formation-securite-docker-et-kubernetes.git formation
cd formation
# Ranger le kubeconfig téléchargé (dossier ignoré par Git)
mv ~/Downloads/kubeconfig.yaml labs/00-Installation-Cluster/terraform/kubeconfig.yaml
```

#### 7.3 Pointer `kubectl` sur le cluster

Depuis la racine du dépôt (`formation`) :

**Votre poste — Windows (PowerShell)**

```powershell
$env:KUBECONFIG = "$PWD\labs\00-Installation-Cluster\terraform\kubeconfig.yaml"
kubectl get nodes
```

**Votre poste — Linux / macOS (Bash)**

```bash
export KUBECONFIG=$PWD/labs/00-Installation-Cluster/terraform/kubeconfig.yaml
kubectl get nodes
```

Résultat attendu : les 3 nœuds `Ready`, cette fois depuis votre poste.

<div class="admonition warning" markdown>
<p class="admonition-title"><strong>Une variable par terminal</strong></p>

Redéfinissez `KUBECONFIG` dans chaque nouveau terminal, depuis la racine du dépôt, aux ateliers suivants également.

</div>

<details class="tip" markdown>
<summary><strong>Indice : <code>kubectl</code> ne joint pas le cluster</strong></summary>

* **`localhost:8080` refusé** : `KUBECONFIG` pointe vers un fichier absent, en général parce que la commande a été lancée depuis un autre dossier que la racine du dépôt. Vérifiez avec `Test-Path $env:KUBECONFIG` (PowerShell) ou `ls $KUBECONFIG` (Bash).
* **Délai dépassé (`i/o timeout`)** : les nœuds sont arrêtés (section « Reprendre le travail » en fin d'atelier), ou le réseau de votre entreprise filtre le port `6443`. Dans ce dernier cas, pilotez le cluster depuis CloudShell : `bootstrap` ouvre un terminal où `kubectl` est déjà configuré et le dépôt cloné dans `~/formation`.
* **Erreur `x509`** : le cluster a été recréé ; refaites l'étape 6 et la fin de l'étape 7.2 (rangement du fichier).

</details>

<div class="admonition note" markdown>
<p class="admonition-title"><strong>Ouvrir une application dans votre navigateur</strong></p>

Les NodePorts du cluster Kubeadm (`30000` à `32767`) sont ouverts sur Internet : utilisez `http://<IP publique d'un nœud>:<nodePort>`. Un `kubectl port-forward` lancé sur votre poste s'ouvre, lui, sur `http://localhost:<port>`.

**Par l'Ingress Controller** : toute application publiée par un objet `Ingress` (classe `traefik`, utilisée par défaut) est joignable sur le port **30080** de n'importe quel nœud, en précisant le nom d'hôte déclaré dans l'Ingress. Exemple pour le portail campus (`host: campus.local`) :

```bash
curl -H "Host: campus.local" http://<IP publique d'un nœud>:30080/
```

Dans un navigateur, ajoutez `<IP publique d'un nœud> campus.local` à votre fichier `hosts`, puis ouvrez `http://campus.local:30080`.

> **💡 Pourquoi Traefik et pas ingress-nginx ?** Le projet ingress-nginx n'est plus maintenu depuis mars 2026 (annonce du projet Kubernetes, novembre 2025) : plus aucun correctif de sécurité. Un composant exposé à Internet sans maintenance est un risque, c'est un exemple concret de la gestion des vulnérabilités (atelier 12). Traefik est maintenu, lit les objets `Ingress` standard et prend aussi en charge l'API Gateway, successeur recommandé de l'API Ingress.

</div>

### Étape 8 : Maîtriser le budget

| Moment | Commande **CloudShell** |
| :--- | :--- |
| **Le soir** | `bootstrap cluster-stop --all` (arrête les 3 nœuds, puis `bootstrap` une minute plus tard) |
| **Le matin** | Section « Reprendre le travail » à la fin de l'atelier |
| **Fin de formation** | 1. `bootstrap cluster-destroy -y` (supprime les 3 nœuds) ; 2. la commande ci-dessous (supprime `bootstrap` et `bootstrap-sg`) |

**CloudShell**

```bash
curl -fsSL https://raw.githubusercontent.com/Rym28/-Formation-securite-docker-et-kubernetes/main/labs/00-Installation-Cluster/scripts/launch-bootstrap.sh | bash -s -- --destroy
```

<div class="admonition warning" markdown>
<p class="admonition-title"><strong>Ne supprimez pas <code>bootstrap</code> avant le cluster</strong></p>

L'état Terraform du cluster (`terraform.tfstate`) et la clé SSH des nœuds sont sur le disque de `bootstrap`. L'arrêter les conserve ; la **résilier** les supprime, et les 3 nœuds ne peuvent plus être détruits que par les commandes de l'indice `InvalidGroup.Duplicate` (étape 5).

</div>

---

## Critères de Validation (Checklist)

- [ ] `minikube status` indique un cluster en fonctionnement *(sauf poste verrouillé)*.
- [ ] `bootstrap aws sts get-caller-identity --query Arn --output text` (CloudShell) contient `LabRole`.
- [ ] Depuis votre poste, `kubectl get nodes` affiche `k8s-control`, `k8s-worker-1` et `k8s-worker-2` à l'état `Ready`.
- [ ] Depuis votre poste, `kubectl get pods -n kube-system` : `calico-node` et `coredns` sont `Running`.
- [ ] Depuis votre poste, `kubectl get storageclass` affiche `local-path (default)`.
- [ ] `kubectl get pods,svc -n traefik` : le contrôleur Traefik est `Running` et son Service expose `80:30080/TCP`.

---

## Reprendre le travail : chaque matin ou après expiration de la session AWS Academy

La session du Learner Lab dure 4 heures. Quand elle expire, ou le matin après `bootstrap cluster-stop --all`, vos instances, leurs disques et tout le cluster sont conservés. Ne recréez rien : les commandes ci-dessous ne font que redémarrer ce qui est arrêté.

### Étape 1 : Redémarrer le Learner Lab

Sur **AWS Academy** : **Modules** → **Launch AWS Academy Learner Lab** → **Start Lab**. Attendez le voyant **vert**, puis cliquez sur **AWS** pour ouvrir la console.

### Étape 2 : Rouvrir CloudShell

Cliquez sur l'icône **CloudShell** (`>_`). Un ancien onglet CloudShell resté ouvert porte des identifiants expirés : fermez-le et ouvrez-en un nouveau.

### Étape 3 : Redémarrer `bootstrap`

**CloudShell**

```bash
curl -fsSL https://raw.githubusercontent.com/Rym28/-Formation-securite-docker-et-kubernetes/main/labs/00-Installation-Cluster/scripts/launch-bootstrap.sh | bash
```

Résultat attendu : `bootstrap existe déjà (…) : redémarrage`, puis `bootstrap en marche`.

### Étape 4 : Redémarrer les nœuds du cluster

**CloudShell**

```bash
bootstrap cluster-create
```

Le script redémarre les 3 nœuds arrêtés et saute les étapes déjà faites : comptez 2 à 3 minutes. Résultat attendu : `Cluster prêt`.

### Étape 5 : Reprendre la main depuis votre poste

Le kubeconfig de la veille reste valable : `k8s-control` garde son IP publique (Elastic IP). Depuis la racine du dépôt (`formation`) :

**Votre poste — Windows (PowerShell)**

```powershell
$env:KUBECONFIG = "$PWD\labs\00-Installation-Cluster\terraform\kubeconfig.yaml"
kubectl get nodes
```

**Votre poste — Linux / macOS (Bash)**

```bash
export KUBECONFIG=$PWD/labs/00-Installation-Cluster/terraform/kubeconfig.yaml
kubectl get nodes
```

Résultat attendu : les 3 nœuds `Ready` (comptez 1 à 2 minutes après le redémarrage), avec vos objets des ateliers précédents toujours en place.

<details class="tip" markdown>
<summary><strong>Indice : la reprise échoue</strong></summary>

* **« AWS refuse l'accès » dans CloudShell** : la session n'est pas démarrée ou l'onglet CloudShell est ancien. Refaites les étapes 1 et 2.
* **Nœuds `NotReady` après 5 minutes** : `bootstrap kubectl get pods -n kube-system` dans CloudShell, puis relancez `bootstrap cluster-create`.
* **Erreur `x509` ou kubeconfig perdu** : refaites les étapes 6 et 7 de l'exercice 2.

</details>

---

👉 Rendez-vous à l'[Atelier 01 — Analyser les risques d'une architecture conteneurisée](../01-S%C3%A9curit%C3%A9%20des%20conteneurs/Atelier-01-Risques-Conteneurs/README.md) (sommaire : [labs/README.md](../README.md)).
