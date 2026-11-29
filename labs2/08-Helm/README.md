# Atelier 08 : Helm — Packager et livrer le Campus Summer Portal

### Objectifs Pédagogiques :
* **Décrire** la structure d'un chart Helm (`Chart.yaml`, `values.yaml`, `templates/`) et le rôle du moteur de templates.
* **Installer** le Campus Summer Portal complet en une commande, sous forme de **release** Helm.
* **Personnaliser** une installation avec `--set` et un fichier de valeurs, puis **mettre à jour** et **revenir en arrière** (`helm upgrade`, `helm history`, `helm rollback`).
* **Faire évoluer** le chart : ajouter un objet conditionnel piloté par les valeurs.

<div class="admonition info" markdown>
<p class="admonition-title"><strong>Compatibilité OS</strong></p>

Les commandes `helm` et `kubectl` sont **identiques** sous **Windows (PowerShell)**, **Linux** et **macOS**. Seule l'installation de Helm diffère (étape 1 de l'exercice 1).

</div>

<div class="admonition note" markdown>
<p class="admonition-title"><strong>Environnement : le cluster 3 nœuds de l'Atelier 01, piloté depuis votre poste</strong></p>

Dans chaque nouveau terminal, placé à la racine du dépôt, pointez `kubectl` et `helm` vers le cluster :

* Windows (PowerShell) : `$env:KUBECONFIG = "$PWD\labs\01-Installation-Cluster\terraform\kubeconfig.yaml"`
* Linux / macOS (Bash) : `export KUBECONFIG=$PWD/labs/01-Installation-Cluster/terraform/kubeconfig.yaml`
* Vérification : `kubectl get nodes` affiche les 3 nœuds `Ready`.

Helm utilise **le même kubeconfig** que `kubectl`. Poste verrouillé ? Travaillez dans le terminal `bootstrap` ouvert depuis CloudShell : Helm y est installé et le dépôt cloné dans `~/formation`.

🛟 **Secours : Minikube.** Tout fonctionne à l'identique ; ouvrez le portail avec `minikube service campus-frontend-svc -n campus-helm --url`.

</div>

<div class="admonition note" markdown>
<p class="admonition-title"><strong>Namespace de travail : <code>campus-helm</code></strong></p>

Cet atelier installe une **copie complète** du Campus dans un namespace dédié, `campus-helm`, créé par Helm. Votre environnement `campus-dev` n'est pas modifié. Toutes les commandes précisent `-n campus-helm`.

</div>

---

## Contexte Métier

Pour déployer le Campus Summer Portal, vous avez écrit et appliqué un par un une dizaine de manifests : base, Secret, backend, frontend, Services. L'équipe doit maintenant livrer **le même portail** dans plusieurs environnements (recette, préproduction, production), avec des réglages différents : nombre de réplicas, version d'image, mot de passe.

**Helm**, le gestionnaire de paquets de Kubernetes, regroupe ces manifests dans un **chart** paramétrable. Une seule commande installe, met à jour ou retire le portail complet, et Helm garde l'historique de chaque livraison.

| Terme Helm | Ce que c'est pour le Campus |
| :--- | :--- |
| **Chart** | Le paquet `labs/08-Helm/campus-chart` : les manifests du portail, transformés en **templates** |
| **Values** | Les réglages (`values.yaml`) injectés dans les templates : réplicas, images, mot de passe, NodePort |
| **Release** | Une installation du chart dans le cluster, ici `campus` dans `campus-helm` |
| **Révision** | Chaque installation, mise à jour ou retour arrière d'une release, numérotée |

<div class="admonition tip" markdown>
<p class="admonition-title"><strong>Mode d'emploi</strong></p>

* Les encadrés rouges **« À vous de répondre »** contiennent les questions. Pour les commandes `kubectl` déjà vues, on vous demande la commande au lieu de vous la donner.
* Les commandes `helm` sont nouvelles : elles sont données.
* Les encadrés **« Indice »** sont repliés : cliquez dessus seulement si vous bloquez.

</div>

---

## Exercice 1 : Découvrir le chart du Campus

<div class="admonition abstract" markdown>
<p class="admonition-title"><strong>Ce que vous allez comprendre</strong></p>

Un chart est un dossier de **templates** : des manifests Kubernetes où certaines valeurs sont remplacées par des expressions `{{ … }}`. Helm les remplit avec les **values** avant d'envoyer le résultat à l'API Server.

</div>

### Étape 1 : Installer Helm sur votre poste

| Système | Commande |
| :--- | :--- |
| Windows (PowerShell) | `winget install Helm.Helm` |
| macOS | `brew install helm` |
| Linux | `curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 \| bash` |

Rouvrez votre terminal, redéfinissez `KUBECONFIG`, puis vérifiez :

```bash
helm version
```

Résultat attendu : `version.BuildInfo{Version:"v3.…"}`.

### Étape 2 : Explorer la structure du chart

Ouvrez le dossier `labs/08-Helm/campus-chart` dans votre éditeur :

```text
campus-chart/
├── Chart.yaml            # identité du paquet : nom, version du chart, version de l'application
├── values.yaml           # valeurs par défaut
└── templates/
    ├── _helpers.tpl      # bloc réutilisable : étiquettes communes
    ├── postgres.yaml     # Secret + base PostgreSQL + Service postgres
    ├── backend.yaml      # Deployment + Service campus-backend
    ├── frontend.yaml     # Deployment + Service NodePort campus-frontend-svc
    └── NOTES.txt         # message affiché après l'installation
```

Affichez ensuite les valeurs par défaut du chart, puis vérifiez sa syntaxe :

```bash
helm show values labs/08-Helm/campus-chart
helm lint labs/08-Helm/campus-chart
```

<div class="admonition question" markdown>
<p class="admonition-title"><strong>À vous de répondre</strong></p>

1. Dans `templates/backend.yaml`, quelle expression fixe le nombre de réplicas ? Dans quel fichier, et sous quelle clé, trouve-t-on sa valeur par défaut ?
2. Quelle est la différence entre `version` et `appVersion` dans `Chart.yaml` ?
3. Le mot de passe de la base est écrit dans `values.yaml`. Quel risque cela présente-t-il si le fichier est versionné dans Git ?

</div>

### Étape 3 : Générer les manifests sans rien installer

`helm template` remplit les templates et affiche les manifests obtenus, **sans** les envoyer au cluster :

```bash
helm template campus labs/08-Helm/campus-chart
```

Générez-les une seconde fois en changeant une valeur :

```bash
helm template campus labs/08-Helm/campus-chart --set backend.replicaCount=4
```

<div class="admonition question" markdown>
<p class="admonition-title"><strong>À vous de répondre</strong></p>

1. Combien d'objets Kubernetes le chart produit-il ? Retrouvez-vous les objets écrits à la main dans les Ateliers 03 à 05 ?
2. Qu'est devenue l'expression `{{- include "campus.labels" . | nindent 4 }}` dans les manifests générés ? Quel intérêt présente ce bloc commun ?
3. Quelle ligne a changé avec `--set backend.replicaCount=4` ?

</div>

---

## Exercice 2 : Installer le Campus en une commande

<div class="admonition abstract" markdown>
<p class="admonition-title"><strong>Ce que vous allez comprendre</strong></p>

`helm install` envoie au cluster tous les objets du chart **en une fois** et les enregistre sous un nom de **release**. Helm sait ensuite quels objets appartiennent à cette release.

</div>

### Étape 1 : Installer la release `campus`

```bash
helm install campus labs/08-Helm/campus-chart -n campus-helm --create-namespace
```

Lisez le message affiché à la fin : il vient de `templates/NOTES.txt`.

### Étape 2 : Observer la release et ses objets

```bash
helm list -n campus-helm
helm status campus -n campus-helm
```

<div class="admonition question" markdown>
<p class="admonition-title"><strong>À vous de répondre</strong></p>

1. Quel est le statut de la release ? Quel numéro de révision porte-t-elle ?
2. Quelle commande `kubectl` liste les Deployments, pods et Services du namespace `campus-helm` ? Suivez les pods jusqu'à ce que tous soient `Running` et `READY`.
3. Quelle étiquette, ajoutée par le chart à tous les objets, indique qu'ils sont gérés par Helm ? Quelle commande `kubectl` liste uniquement les objets qui la portent ?

</div>

### Étape 3 : Ouvrir le portail

Ouvrez `http://<IP publique d'un nœud>:30090` dans votre navigateur (IP d'un nœud : `kubectl get nodes -o wide`, colonne `EXTERNAL-IP`).

<div class="admonition question" markdown>
<p class="admonition-title"><strong>À vous de répondre</strong></p>

1. Le portail affiche-t-il les offres de stage ? Quels objets du chart interviennent entre votre navigateur et la base ?
2. Pourquoi ce portail utilise-t-il le NodePort `30090`, et non `30088` comme à l'Atelier 04 ?

</div>

<details class="tip" markdown>
<summary><strong>Indice : la page s'affiche mais les offres restent vides</strong></summary>

L'API met environ une minute à démarrer (sonde `startupProbe`). Attendez que les pods `campus-backend` soient `READY 1/1`, puis rechargez la page. S'ils redémarrent en boucle, lisez leurs logs : la base n'était peut-être pas encore prête, et le kubelet réessaie tout seul.

</details>

---

## Exercice 3 : Mettre à jour et revenir en arrière

<div class="admonition abstract" markdown>
<p class="admonition-title"><strong>Ce que vous allez comprendre</strong></p>

`helm upgrade` applique de nouvelles valeurs à une release existante et crée une **révision**. `helm rollback` rejoue une révision précédente : c'est le `kubectl rollout undo` de l'application **entière**, et non d'un seul Deployment.

</div>

### Étape 1 : Préparer la rentrée avec un fichier de valeurs

La rentrée approche : le backend et le frontend passent à 3 réplicas. Plutôt qu'une suite de `--set`, l'équipe versionne ces réglages dans `labs/08-Helm/values-montee-en-charge.yaml`. Lisez-le, puis appliquez-le :

```bash
helm upgrade campus labs/08-Helm/campus-chart -n campus-helm -f labs/08-Helm/values-montee-en-charge.yaml
helm get values campus -n campus-helm
```

<div class="admonition question" markdown>
<p class="admonition-title"><strong>À vous de répondre</strong></p>

1. Combien de pods `campus-backend` tournent maintenant ? Le service a-t-il été interrompu pendant la mise à jour ? Quel réglage du Deployment l'explique (Atelier 03) ?
2. `helm get values` n'affiche que 2 valeurs. Où Helm a-t-il pris toutes les autres ?

</div>

### Étape 2 : Subir une livraison défectueuse

Une version de l'API est livrée avec une étiquette d'image erronée. `--reuse-values` conserve les valeurs de la révision précédente et n'en change qu'une :

```bash
helm upgrade campus labs/08-Helm/campus-chart -n campus-helm --reuse-values --set backend.image.tag=backend-invalid-tag
helm history campus -n campus-helm
```

<div class="admonition question" markdown>
<p class="admonition-title"><strong>À vous de répondre</strong></p>

1. Quel statut prend le nouveau pod du backend ? Le portail reste-t-il disponible ? Pourquoi ?
2. Combien de révisions affiche `helm history` ? Que décrit la colonne `DESCRIPTION` ?
3. Helm indique `deployed` pour la révision 3, alors qu'un pod est en erreur. Que vérifie Helm, et que ne vérifie-t-il pas, sans option supplémentaire ?

</div>

<details class="tip" markdown>
<summary><strong>Indice : faire attendre Helm</strong></summary>

Par défaut, `helm upgrade` rend la main dès que les objets sont acceptés par l'API Server. Avec `--wait --timeout 3m`, il attend que les pods soient prêts et marque la révision `failed` en cas d'échec ; avec `--atomic`, il revient même automatiquement à la révision précédente.

</details>

### Étape 3 : Revenir à la dernière version saine

```bash
helm rollback campus 2 -n campus-helm
helm history campus -n campus-helm
```

<div class="admonition question" markdown>
<p class="admonition-title"><strong>À vous de répondre</strong></p>

1. Quel numéro porte la révision créée par le retour arrière ? Quelle révision a-t-elle reproduite ?
2. Quelles commandes `kubectl` confirment que 3 pods sains `campus-backend` tournent avec l'image `backend-1.0.0` ?

</div>

---

## Exercice 4 : Ajouter la sauvegarde de la base au chart

<div class="admonition abstract" markdown>
<p class="admonition-title"><strong>Ce que vous allez comprendre</strong></p>

Un chart se fait évoluer comme du code : on ajoute un **template**, on l'expose par des **values**, et une condition `{{- if }}` permet de l'activer ou non selon l'environnement.

</div>

L'équipe veut que chaque installation du Campus puisse embarquer la **sauvegarde planifiée** de la base (CronJob des Ateliers 03 et 05), mais désactivée par défaut.

### Étape 1 : Déclarer les valeurs de la sauvegarde

Ajoutez à la fin de `labs/08-Helm/campus-chart/values.yaml` :

```yaml
# 4. Sauvegarde planifiée de la base
backup:
  enabled: false
  schedule: "*/2 * * * *"
```

### Étape 2 : Écrire le template

Copiez `labs/08-Helm/sauvegarde-cronjob.yaml` dans `labs/08-Helm/campus-chart/templates/`, puis remplacez ses trois marqueurs `???` en suivant les consignes de son en-tête. Inspirez-vous de `templates/backend.yaml` pour la syntaxe.

<div class="admonition question" markdown>
<p class="admonition-title"><strong>À vous de répondre</strong></p>

1. Par quelles expressions avez-vous remplacé `???1`, `???2` et `???3` ?
2. Pourquoi faut-il une ligne `{{- end }}` à la fin du fichier ?

</div>

<details class="tip" markdown>
<summary><strong>Indice : la syntaxe des trois expressions</strong></summary>

* Une valeur se lit avec `{{ .Values.<chemin> }}`, par exemple `{{ .Values.database.image }}`.
* Une condition s'écrit `{{- if .Values.<chemin> }}` … `{{- end }}`.
* La fonction `quote` ajoute des guillemets : `{{ .Values.<chemin> | quote }}`. Une planification qui commence par `*` doit être entre guillemets, sinon le YAML est invalide.

</details>

### Étape 3 : Vérifier puis activer la sauvegarde

Vérifiez le chart, puis comparez le rendu avec et sans la sauvegarde :

```bash
helm lint labs/08-Helm/campus-chart
helm template campus labs/08-Helm/campus-chart | kubectl apply --dry-run=client -f -
helm template campus labs/08-Helm/campus-chart --set backup.enabled=true | kubectl apply --dry-run=client -f -
```

Activez-la sur la release, sans perdre la montée en charge :

```bash
helm upgrade campus labs/08-Helm/campus-chart -n campus-helm -f labs/08-Helm/values-montee-en-charge.yaml --set backup.enabled=true
```

<div class="admonition warning" markdown>
<p class="admonition-title"><strong>Pourquoi pas <code>--reuse-values</code> ici ?</strong></p>

`--reuse-values` reprend les valeurs de la release **telles que l'ancien chart les connaissait** : la nouvelle clé `backup.schedule`, ajoutée à `values.yaml`, serait ignorée et le CronJob n'aurait pas de planification. Quand le chart évolue, on rejoue explicitement ses fichiers de valeurs.

</div>

Attendez un déclenchement (2 minutes), puis lisez le journal du Job créé : il affiche la taille, en octets, de la sauvegarde compressée.

<div class="admonition question" markdown>
<p class="admonition-title"><strong>À vous de répondre</strong></p>

1. Combien d'objets liste chacune des deux commandes `helm template … | kubectl apply --dry-run=client` ? Quelle différence ?
2. Quelles commandes `kubectl` affichent le CronJob, ses Jobs, puis le journal du dernier Job ?
3. `helm template` a réussi alors qu'il ne contacte pas le cluster. Qu'apporte en plus `kubectl apply --dry-run=client` ?

</div>

### Étape 4 : Désinstaller la release

La recette est terminée : retirez le portail et son namespace.

```bash
helm uninstall campus -n campus-helm
helm list -n campus-helm
kubectl delete namespace campus-helm
```

<div class="admonition question" markdown>
<p class="admonition-title"><strong>À vous de répondre</strong></p>

1. Quels objets `helm uninstall` a-t-il supprimés ? Comment Helm savait-il lesquels supprimer ?
2. Pourquoi faut-il supprimer le namespace à part ?

</div>

---

## Critères de Validation (Checklist)

- [ ] Vous savez décrire le rôle de `Chart.yaml`, `values.yaml` et `templates/`, et générer les manifests d'un chart avec `helm template`.
- [ ] La release `campus` a été installée dans `campus-helm` et le portail a répondu sur le NodePort `30090`.
- [ ] Vous avez mis à jour la release avec un fichier de valeurs, provoqué une livraison défectueuse, puis rétabli la version saine avec `helm rollback`.
- [ ] `helm history campus -n campus-helm` affichait au moins 5 révisions avant la désinstallation.
- [ ] Votre template `sauvegarde-cronjob.yaml` passe `helm lint`, et le CronJob n'est généré que si `backup.enabled=true`.
- [ ] `helm list -n campus-helm` ne renvoie plus rien et le namespace `campus-helm` est supprimé.

---

👉 Rendez-vous à l'[Atelier 09 : Projet récapitulatif](../09-Projet-Recapitulatif/README.md).
