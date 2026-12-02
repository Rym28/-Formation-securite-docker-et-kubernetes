# Atelier 12 — Cloisonner pour contenir une compromission

**Objectifs pédagogiques**

- mesurer le rayon d'impact d'un pod compromis, par des tests inoffensifs ;
- poser les garde-fous d'un namespace (Pod Security Admission, quotas, LimitRange) et prouver qu'ils bornent un abus ;
- réappliquer le durcissement du Module 3, rendre l'application résistante à la perte d'un nœud, et comparer avant / après.

**La règle :** concevoir pour la compromission, pas seulement contre elle. Un pod compromis doit rester un incident **local**.

**Le scénario.** Une faille est publiée pour une bibliothèque Java : un attaquant obtient un shell dans un pod `campus-backend`. Tel que livré, ce shell tourne en root, lit le mot de passe de la base, possède un token de l'API et joint n'importe quel pod du cluster. Jusqu'où ira-t-il ?

> **🖥️ Où taper les commandes ?**
> Sur **ton poste**, le cluster étant piloté à distance. Reste dans le **dossier de l'atelier** ; les fichiers sont dans `~/campus-app`. Quand une commande diffère, elle est donnée en deux variantes.

---

## Étape 0 — Préparer l'environnement

**Windows (PowerShell)**

```powershell
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
$env:KUBECONFIG = "$PWD\labs\00-Installation-Cluster\terraform\kubeconfig.yaml"
# Aller dans le dossier de l'atelier
cd "labs\04-Limiter-Impact-Compromission-Amelioration-Continue\Atelier-12-Contenir-Compromission"
# Vérifier les outils du poste et l'accès au cluster
.\scripts\starter\01-installer-prerequis.ps1
# Nettoyer le cluster et préparer ~/campus-app
.\scripts\starter\02-preparer-environnement.ps1
# Charger $NODE_IP et les fonctions campus_pf, campus_ingress, rayon_impact
. .\scripts\starter\env.ps1
```

**Linux / macOS (Bash)**

```bash
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
export KUBECONFIG=$PWD/labs/00-Installation-Cluster/terraform/kubeconfig.yaml
# Aller dans le dossier de l'atelier
cd "labs/04-Limiter-Impact-Compromission-Amelioration-Continue/Atelier-12-Contenir-Compromission"
# Vérifier les outils du poste et l'accès au cluster
bash scripts/starter/01-installer-prerequis.sh
# Nettoyer le cluster et préparer ~/campus-app
bash scripts/starter/02-preparer-environnement.sh
# Charger $NODE_IP et les fonctions campus_pf, campus_ingress, rayon_impact
source scripts/starter/env.sh
```

**Résultat attendu :** `==> Environnement prêt pour l'atelier 12`. Ouvre `~/campus-app` dans **VS Code** : les fichiers de l'atelier sont dans `securite/module5/`.

---

## Exercice 1 — Mesurer le rayon d'impact de l'application livrée

### Étape 1 — Déployer campus-app tel que livré

```bash
# Déployer le chart tel que livré (sans surcouche)
helm install campus $HOME/campus-app/campus-chart -n campus --create-namespace
# Attendre le backend
kubectl rollout status deployment/campus-backend -n campus --timeout=240s
# Répartition des pods et Ingress
kubectl get pods -n campus -o wide
kubectl get ingress -n campus
# Le portail et l'API par l'Ingress (attendu : 200 et 200)
campus_ingress
# Accès de secours par port-forward
campus_pf
```

<details>
<summary>🔧 Ce que fait <code>campus_ingress</code></summary>

```bash
# Le portail, par l'Ingress Traefik (NodePort 30080 de k8s-control, hôte campus.local)
curl -s -o /dev/null -w "ingress /: %{http_code}  " -H "Host: campus.local" "http://$NODE_IP:30080/"
# L'API, par le même chemin
curl -s -o /dev/null -w "ingress /api: %{http_code}\n" -H "Host: campus.local" "http://$NODE_IP:30080/api/departments"
```

</details>

<details>
<summary>🔧 Ce que fait <code>campus_pf</code></summary>

```bash
# Arrêter un éventuel ancien port-forward vers le frontend
pkill -f "port-forward svc/campus-frontend"
# Tunnel localhost:8080 vers le Service campus-frontend, en arrière-plan
kubectl port-forward svc/campus-frontend 8080:8080 -n campus &
# Laisser au tunnel le temps de s'ouvrir (la fonction attend jusqu'à 15 s qu'il réponde)
sleep 3
# Tester le portail puis l'API à travers le tunnel (codes HTTP)
curl -s -o /dev/null -w "frontend: %{http_code}  " http://localhost:8080/
curl -s -o /dev/null -w "api: %{http_code}\n" http://localhost:8080/api/departments
```

</details>

▶️ **À faire :** crée une deuxième équipe dans le cluster. Elle servira de cible : l'attaquant peut-il sortir de `campus` ?

```bash
# Namespace et service d'une autre équipe
kubectl create namespace autre-equipe
kubectl create deployment web -n autre-equipe --image=nginxinc/nginx-unprivileged:1.27-alpine
kubectl expose deployment web -n autre-equipe --port 8080
kubectl rollout status deployment/web -n autre-equipe
```

### Étape 2 — Simuler la compromission de campus-backend

▶️ **À faire :** ouvre `securite/module5/rayon-impact.sh` dans VS Code et repère les questions qu'il pose au pod.

> **⭐ 🔮 Ton pari** — sur les cinq connexions testées, combien seront `OUVERT` ? Note ton chiffre avant de lancer.

▶️ **À faire :** lance l'attaque. La fonction `rayon_impact` envoie le script dans le pod backend, l'exécute comme le ferait l'attaquant et garde le résultat dans `securite/module5/rayon-avant.txt` :

```bash
# Exécuter rayon-impact.sh DANS le pod backend et enregistrer le résultat « avant »
rayon_impact avant
```

<details>
<summary>🔧 Ce que fait <code>rayon_impact</code></summary>

```bash
# Envoyer rayon-impact.sh sur l'entrée standard d'un bash lancé DANS le conteneur backend,
# afficher le résultat et l'enregistrer dans rayon-avant.txt (argument « avant »)
kubectl exec -i -n campus deploy/campus-backend -c backend -- bash -s < ~/campus-app/securite/module5/rayon-impact.sh | tee ~/campus-app/securite/module5/rayon-avant.txt
```

</details>

**Résultat attendu (état livré) :** `uid=0(root)`, token `PRÉSENT`, écriture `POSSIBLE`, `1` mot de passe en variable, et les cinq connexions `OUVERT`.

▶️ **À faire :** regarde ce que l'attaquant peut faire avec le jeton du pod, et ce qu'un visiteur anonyme voit de l'extérieur :

```bash
# Droits du ServiceAccount default de campus
kubectl auth can-i --list -n campus --as=system:serviceaccount:campus:default
# NetworkPolicies du cluster (attendu : aucune)
kubectl get networkpolicy -A
# Les routes de l'Ingress
kubectl describe ingress -n campus
# Ce que révèle la santé du backend, par l'Ingress
curl -s -H "Host: campus.local" "http://${NODE_IP}:30080/actuator/health"
```

> **⭐ 🎭 Dans la peau de l'attaquant** — tu as un shell root dans le backend.
> 1. Une seule des cinq connexions est un flux métier normal : laquelle ? Pour chacune des quatre autres, qu'en ferais-tu ?
> 2. Quelles routes de l'Ingress te mènent **directement** au backend ? Que t'apprend `/actuator/health`, sans même te connecter ?
> 3. **Déjà vu !** Quel risque de ton `RISQUES.md` (atelier 01) vient de se réaliser, cette fois dans Kubernetes ?

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **🕵️ Enquête — lis le script comme un auditeur** *(étape 2)*
> Quelles questions pose-t-il au pod ? Pourquoi aucune ne casse rien ? Et il tourne où : sur ton poste, ou dans le pod ?

</details>

---

## Exercice 2 — Poser les garde-fous du namespace

### Étape 1 — Pod Security Admission, quotas et LimitRange

▶️ **À faire :** active Pod Security Admission sur le namespace `campus`, avec deux niveaux d'exigence :

- **bloquer** (`enforce`) tout pod qui ne respecte pas le profil `baseline` ;
- **avertir** (`warn`) et **journaliser** (`audit`) tout pod qui ne respecte pas le profil plus strict `restricted`.

```bash
# PSA : baseline bloquant, restricted en avertissement et audit
kubectl label namespace campus --overwrite pod-security.kubernetes.io/enforce=baseline pod-security.kubernetes.io/enforce-version=v1.30 pod-security.kubernetes.io/warn=restricted pod-security.kubernetes.io/audit=restricted
```

> **⭐ ⚖️ Tu tranches** — pourquoi `baseline` en enforce, et pas directement `restricted` ?
> A) `restricted` n'existe pas en 1.30 · B) le backend d'origine tourne en root : `restricted` bloquerait la recréation de ses pods · C) `baseline` est plus strict

▶️ **À faire :** ouvre `securite/module5/namespace-campus.yaml` dans VS Code et repère ce que plafonne le ResourceQuota et ce que le LimitRange impose à un conteneur qui ne déclare rien.

▶️ **À faire :** applique ce fichier, puis retire au ServiceAccount `default` son jeton monté automatiquement (fichier `sa-default-sans-jeton.yaml`) :

```bash
# Valider puis appliquer quota et LimitRange
kubectl apply --dry-run=server -f $HOME/campus-app/securite/module5/namespace-campus.yaml
kubectl apply -f $HOME/campus-app/securite/module5/namespace-campus.yaml
# Consommation actuelle face au quota
kubectl describe resourcequota campus-quota -n campus
# Plus de jeton monté par défaut pour le ServiceAccount default
kubectl patch serviceaccount default -n campus --patch-file $HOME/campus-app/securite/module5/sa-default-sans-jeton.yaml
```

### Étape 2 — Vérifier le plafond par une inondation de pods

▶️ **À faire :** joue l'attaquant qui lance 30 pods d'un coup (minage, déni de service).

> **🔮 Ton pari** — sur 30 pods demandés, combien vont réellement démarrer ?

```bash
# Demander 30 pods
kubectl create deployment inondation -n campus --image=busybox:1.36 --replicas=30 -- sleep 3600
```

▶️ **À faire :** attends 15 secondes, puis compte les pods réellement créés :

```bash
# Combien de pods ont vraiment été créés ?
kubectl get deployment inondation -n campus
# Les refus du quota
kubectl get events -n campus --field-selector reason=FailedCreate
# Le quota, au plafond
kubectl describe resourcequota campus-quota -n campus
# Supprimer l'inondation
kubectl delete deployment inondation -n campus
```

**Résultat attendu :** une dizaine de pods au plus (`READY 10/30` environ), et des événements `exceeded quota: campus-quota`. Le reste du cluster n'a rien senti.

> **⭐ ⚖️ Tu tranches** — en quoi ce ResourceQuota limite-t-il le rayon d'impact ?
> A) Il coupe le réseau · B) l'attaquant ne peut pas consommer assez pour priver les autres namespaces · C) il chiffre les données

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)* — que plafonne le ResourceQuota ? Et que fait le LimitRange d'un conteneur qui ne déclare rien ?

</details>

---

## Exercice 3 — Réappliquer le durcissement du Module 3 et ajouter la résilience

### Étape 1 — Relire le durcissement du Module 3

▶️ **À faire :** ouvre dans VS Code le durcissement du Module 3, que le starter a remis dans ta copie : les templates paramétrables, `campus-chart/values-securise.yaml`, `securite/serviceaccounts.yaml` et `securite/netpol-campus.yaml`.

> **⭐ 🪤 Question piège** — quelle ligne de ce durcissement fait passer « Mots de passe en env » à 0 ?

### Étape 2 — Ajouter la résilience

▶️ **À faire :** ouvre `securite/module5/values-resilience.yaml` et `securite/module5/resilience.yaml`.

> **⭐ 💥 Et si… un worker tombait demain matin ?**
> 1. Que fait `topologySpreadConstraints` pour toi ? Et pourquoi `ScheduleAnyway` plutôt que `DoNotSchedule` : imagine un `drain` avec seulement deux workers.
> 2. Pendant une maintenance, que te garantit un PodDisruptionBudget `maxUnavailable: 1` ?

▶️ **À faire :** copie ces deux fichiers dans le chart, puis modifie trois templates dans VS Code :

```bash
# La surcouche de résilience et le template des PDB
cp $HOME/campus-app/securite/module5/values-resilience.yaml $HOME/campus-app/campus-chart/
cp $HOME/campus-app/securite/module5/resilience.yaml $HOME/campus-app/campus-chart/templates/
```

1. Dans `campus-chart/templates/backend.yaml`, colle le contenu de `securite/module5/extraits/topology-backend.yaml` juste au-dessus de la ligne `      containers:` du modèle de pod.
2. Fais de même dans `templates/frontend.yaml` avec `extraits/topology-frontend.yaml`.
3. Dans `templates/backend.yaml`, sous la ligne `MANAGEMENT_ENDPOINTS_WEB_EXPOSURE_INCLUDE: …`, ajoute :

```yaml
  MANAGEMENT_ENDPOINT_HEALTH_SHOW_DETAILS: "never"
```

### Étape 3 — Valider, déployer et cloisonner

▶️ **À faire :** crée les ServiceAccounts, vérifie le chart, puis déploie-le avec les deux surcouches :

```bash
# Les ServiceAccounts dédiés (sans token)
kubectl apply -f $HOME/campus-app/securite/serviceaccounts.yaml
# Se placer dans ta copie de l'application
pushd ~/campus-app
# Contrôler la syntaxe avec les deux surcouches
helm lint campus-chart -f campus-chart/values-securise.yaml -f campus-chart/values-resilience.yaml
# Valider le rendu contre l'API server (aucun avertissement PodSecurity attendu)
helm template campus campus-chart -n campus -f campus-chart/values-securise.yaml -f campus-chart/values-resilience.yaml --set-file database.credentials.password=securite/acces/db-password | kubectl apply --dry-run=server -n campus -f -
# Déployer
helm upgrade campus campus-chart -n campus -f campus-chart/values-securise.yaml -f campus-chart/values-resilience.yaml --set-file database.credentials.password=securite/acces/db-password
# Revenir dans le dossier de l'atelier
popd
# Attendre les trois composants
kubectl rollout status deployment/campus-postgres -n campus --timeout=180s
kubectl rollout status deployment/campus-backend -n campus --timeout=240s
kubectl rollout status deployment/campus-frontend -n campus --timeout=120s
# Répartition des pods sur les nœuds, et PDB
kubectl get pods -n campus -o wide
kubectl get pdb -n campus
```

**Résultat attendu :** 3 pods backend et 3 frontend, **répartis sur les deux workers** ; `ALLOWED DISRUPTIONS` à 1 pour chaque PDB.

▶️ **À faire :** applique le cloisonnement réseau, puis vérifie qui peut encore joindre l'application :

```bash
# Les 6 NetworkPolicies du Module 3
kubectl apply -f $HOME/campus-app/securite/netpol-campus.yaml
kubectl get networkpolicy -n campus
# Accès par port-forward (le frontend a redémarré)
campus_pf
# Le namespace pourrait-il passer en restricted ? (aucun avertissement attendu)
kubectl label --dry-run=server --overwrite ns campus pod-security.kubernetes.io/enforce=restricted
# Par l'Ingress (attendu : 200 et 200)
campus_ingress
# Depuis l'autre équipe (attendu : HTTP 000 au bout de 5 s)
kubectl run attaquant -n autre-equipe --image=curlimages/curl:8.11.0 --restart=Never --rm -i --quiet -- curl -s -o /dev/null -w "Depuis autre-equipe : HTTP %{http_code}\n" --max-time 5 http://campus-frontend.campus:8080/
# Santé par l'Ingress : réduite au statut
curl -s -H "Host: campus.local" "http://${NODE_IP}:30080/actuator/health"
```

> **💡 Prometheus dans `monitoring` ?** Si kube-prometheus-stack tourne encore (atelier 10), applique aussi `securite/netpol-campus-prometheus.yaml`, qui ouvre ce seul flux.

<details>
<summary>💬 Pour aller plus loin : 2 questions d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)* — dans `allow-dns-egress`, `namespaceSelector` et `podSelector` sont dans le même élément de `to`. Que signifie-t-il ? Et si on ajoutait un seul tiret devant `podSelector` ?

> **💥 Et si… quelqu'un remettait `ingress.backendDirect: true` ?** *(étape 3)* Avec ces NetworkPolicies, que renverrait `/api/dashboard` par l'Ingress ? Et pourquoi vaut-il mieux garder `false` qu'ouvrir `traefik → backend:8080` ?

</details>

---

## Exercice 4 — Rejouer la compromission et comparer

▶️ **À faire :** rejoue le même script sur l'application durcie, puis compare avec l'état livré :

**Windows (PowerShell)**

```powershell
# Rejouer la compromission et enregistrer le résultat « après »
rayon_impact apres
# Comparer avant / après (<= : avant, => : après)
Compare-Object (Get-Content -Encoding UTF8 $HOME/campus-app/securite/module5/rayon-avant.txt) (Get-Content -Encoding UTF8 $HOME/campus-app/securite/module5/rayon-apres.txt)
```

**Linux / macOS (Bash)**

```bash
# Rejouer la compromission et enregistrer le résultat « après »
rayon_impact apres
# Comparer avant / après
diff ~/campus-app/securite/module5/rayon-avant.txt ~/campus-app/securite/module5/rayon-apres.txt
```

**Résultat attendu :** `uid=10001`, token `absent`, écriture `refusée`, et seule la connexion `campus-postgres:5432` reste `OUVERT`. Il reste `1` mot de passe en variable : c'est le **risque résiduel**.

▶️ **À faire :** recopie le tableau dans tes notes, en attribuant chaque gain à une couche :

| Ce que l'attaquant pouvait faire | Avant | Après | Couche qui a fermé la porte |
| :--- | :--- | :--- | :--- |
| Root dans le conteneur | | | |
| Token de l'API | | | |
| Écrire dans `/app` | | | |
| Joindre l'autre équipe, l'API, Internet | | | |
| Lire le mot de passe et joindre la base | | | |

> **⭐ 💥 Et si… ?** Deux incidents ordinaires, un vendredi à 18 h :
> 1. Quelqu'un supprime `backend-egress` par erreur. Quelles lignes repassent à `OUVERT` ? Quelles protections tiennent encore ?
> 2. Une équipe pressée relance `helm upgrade` **sans** les surcouches. Qu'est-ce qui revient à « Avant » ? Quel réglage de l'exercice 2, aujourd'hui en simple `warn`, l'aurait bloqué ?

---

## Points clés

- On mesure un rayon d'impact par des tests inoffensifs, avant et après.
- PSA, ResourceQuota et LimitRange bornent ce qu'un attaquant peut créer ou consommer dans un namespace.
- Le durcissement des workloads et les NetworkPolicies ferment chacun des portes différentes ; le risque résiduel se nomme.
- La résilience (réplicas répartis, PDB) limite l'impact d'une panne ou d'une maintenance.

## Critères de validation

- [ ] Le rayon d'impact « avant » et « après » est enregistré, et le tableau des couches est rempli.
- [ ] L'inondation plafonne sous le quota, avec des événements `exceeded quota`.
- [ ] 3 pods backend et 3 frontend répartis sur deux workers, et 2 PDB à `ALLOWED DISRUPTIONS 1`.
- [ ] Le portail répond par l'Ingress, mais pas depuis `autre-equipe`.

## Et après ?

L'atelier 13 traite les vulnérabilités et les mises à jour, sans interruption de service. Son starter recrée cet état durci.

<details>
<summary><strong>Nettoyage complet (si tu t'arrêtes ici)</strong></summary>

```bash
# Supprimer la release et les namespaces de l'atelier
helm uninstall campus -n campus
kubectl delete namespace campus autre-equipe --ignore-not-found
# Aucun nœud ne doit rester en SchedulingDisabled
kubectl get nodes
```

</details>
