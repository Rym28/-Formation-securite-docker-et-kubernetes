# Atelier 12 — Cloisonner pour contenir une compromission

> **Module 5** · **Objectifs 2 et 4** · **Jour 3** · **≈ 55 min**

**À la fin, tu sauras :**

- mesurer le rayon d'impact d'un pod compromis, par des tests inoffensifs ;
- poser les garde-fous d'un namespace (Pod Security Admission, quotas, LimitRange) et prouver qu'ils bornent un abus ;
- réappliquer le durcissement du Module 3, rendre l'application résistante à la perte d'un nœud, et comparer avant / après.

**La règle :** concevoir pour la compromission, pas seulement contre elle. Un pod compromis doit rester un incident **local**.

**Le scénario.** Une faille est publiée pour une bibliothèque Java : un attaquant obtient un shell dans un pod `campus-backend`. Tel que livré, ce shell tourne en root, lit le mot de passe de la base, possède un token de l'API et joint n'importe quel pod du cluster. Jusqu'où ira-t-il ?

> **🖥️ Où taper les commandes ?**
> Sur **ton poste**, le cluster étant piloté à distance. Reste dans le **dossier de l'atelier** ; les fichiers sont dans `~/campus-app`. Quand une commande diffère, elle est donnée en deux variantes.

---

## Étape 0 — Préparer l'environnement (≈ 10 min)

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

## Exercice 1 — Mesurer le rayon d'impact de l'application livrée (≈ 15 min)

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

Crée ensuite une autre équipe dans le cluster, pour tester les mouvements latéraux :

```bash
# Namespace et service d'une autre équipe
kubectl create namespace autre-equipe
kubectl create deployment web -n autre-equipe --image=nginxinc/nginx-unprivileged:1.27-alpine
kubectl expose deployment web -n autre-equipe --port 8080
kubectl rollout status deployment/web -n autre-equipe
```

### Étape 2 — Simuler la compromission de campus-backend

Ouvre `securite/module5/rayon-impact.sh`.

> **❓ À toi de répondre**
> Que teste ce script ? Pourquoi ces tests sont-ils inoffensifs ? Où s'exécute-t-il ?

La fonction `rayon_impact` (chargée par `env`) envoie ce script au pod backend, qui l'exécute comme le ferait l'attaquant ; elle affiche le résultat et l'enregistre dans `securite/module5/rayon-avant.txt` :

```bash
# Exécuter rayon-impact.sh DANS le pod backend et enregistrer le résultat « avant »
rayon_impact avant
```

**Résultat attendu (état livré) :** `uid=0(root)`, token `PRÉSENT`, écriture `POSSIBLE`, `1` mot de passe en variable, et les cinq connexions `OUVERT`.

Regarde aussi ce que l'attaquant peut faire de son token, et ce que voit un visiteur anonyme :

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

> **❓ À toi de répondre**
> 1. Parmi les cinq connexions ouvertes, laquelle est un flux métier légitime ? Que permettrait chacune des quatre autres ?
> 2. Quelles routes l'Ingress envoie-t-il **directement** au backend ? Que révèle `/actuator/health` à un anonyme ?
> 3. Lequel des risques de ton `RISQUES.md` (atelier 01) retrouves-tu ici, dans Kubernetes ?

---

## Exercice 2 — Poser les garde-fous du namespace (≈ 10 min)

### Étape 1 — Pod Security Admission, quotas et LimitRange

Pose Pod Security Admission : `baseline` en refus, `restricted` en avertissement et en audit :

```bash
# PSA : baseline bloquant, restricted en avertissement et audit
kubectl label namespace campus --overwrite pod-security.kubernetes.io/enforce=baseline pod-security.kubernetes.io/enforce-version=v1.30 pod-security.kubernetes.io/warn=restricted pod-security.kubernetes.io/audit=restricted
```

> **❓ À toi de répondre**
> Pourquoi `baseline` en enforce et pas directement `restricted` ? A) `restricted` n'existe pas en 1.30 ; B) le backend d'origine tourne en root : `restricted` bloquerait la recréation de ses pods ; C) `baseline` est plus strict.

Ouvre `securite/module5/namespace-campus.yaml`.

> **❓ À toi de répondre**
> Que plafonne le ResourceQuota ? Que fait le LimitRange pour un conteneur qui ne déclare rien ?

Applique-le, puis neutralise le ServiceAccount `default` (fichier `sa-default-sans-jeton.yaml`) :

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

Simule un attaquant qui lance 30 pods (minage, déni de service) :

```bash
# Demander 30 pods
kubectl create deployment inondation -n campus --image=busybox:1.36 --replicas=30 -- sleep 3600
```

Attends 15 secondes, puis :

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

> **❓ À toi de répondre**
> En quoi un ResourceQuota limite-t-il le rayon d'impact ? A) Il coupe le réseau ; B) un attaquant ne peut pas consommer assez de ressources pour priver les autres namespaces ; C) il chiffre les données.

---

## Exercice 3 — Réappliquer le durcissement du Module 3 et ajouter la résilience (≈ 15 min)

### Étape 1 — Relire le durcissement du Module 3

Le starter a remis dans ta copie le durcissement du Module 3 : templates paramétrables, `campus-chart/values-securise.yaml`, `securite/serviceaccounts.yaml` et `securite/netpol-campus.yaml`. Ouvre-les dans VS Code.

> **❓ À toi de répondre**
> 1. Quelle ligne de ce durcissement fait passer « Mots de passe en env » à 0 ? (Question piège.)
> 2. Dans `allow-dns-egress`, `namespaceSelector` et `podSelector` sont dans le même élément de `to`. Que signifie-t-il ? Et avec un tiret de plus ?

### Étape 2 — Ajouter la résilience

Ouvre `securite/module5/values-resilience.yaml` et `securite/module5/resilience.yaml`.

> **❓ À toi de répondre**
> 1. Que fait `topologySpreadConstraints` ? Pourquoi `whenUnsatisfiable: ScheduleAnyway` et pas `DoNotSchedule` (pense à un `drain` avec deux workers) ?
> 2. Que garantit un PodDisruptionBudget `maxUnavailable: 1` ?

Installe-les dans le chart, puis modifie trois templates dans VS Code :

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

Crée les ServiceAccounts, puis valide et déploie avec les deux surcouches :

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

Applique maintenant le cloisonnement réseau, puis vérifie les accès :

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

> **❓ À toi de répondre**
> Avec `ingress.backendDirect: true` **et** ces NetworkPolicies, que renverrait `/api/dashboard` par l'Ingress ? Pourquoi `backendDirect: false` vaut-il mieux qu'ouvrir `traefik → backend:8080` ?

---

## Exercice 4 — Rejouer la compromission et comparer (≈ 5 min)

Rejoue le même script sur l'application durcie, puis compare avec l'état livré :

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

Recopie le tableau dans tes notes, en attribuant chaque gain à une couche :

| Ce que l'attaquant pouvait faire | Avant | Après | Couche qui a fermé la porte |
| :--- | :--- | :--- | :--- |
| Root dans le conteneur | | | |
| Token de l'API | | | |
| Écrire dans `/app` | | | |
| Joindre l'autre équipe, l'API, Internet | | | |
| Lire le mot de passe et joindre la base | | | |

> **❓ À toi de répondre**
> 1. Si `backend-egress` était supprimée par erreur, quelles lignes repasseraient à OUVERT, et quelles protections tiendraient encore ?
> 2. Une équipe pressée relance `helm upgrade` **sans** les surcouches. Qu'est-ce qui repasserait à « Avant » ? Quel réglage de l'exercice 2, en simple `warn`, l'aurait empêché ?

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
