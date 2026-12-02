# Atelier 09 — Analyse statique : chart Helm et Terraform

**Objectifs pédagogiques**

- rendre un chart Helm tel qu'il part en production, et l'analyser avec Kubesec et Checkov ;
- faire entrer dans le chart le durcissement appliqué à la main, et traiter chaque écart restant ou le justifier ;
- analyser une infrastructure Terraform avec tfsec et Checkov, et combler un angle mort par une politique maison.

**La règle :** on analyse ce qui part **réellement** en production (le rendu, avec les valeurs de l'environnement), et toute exception est écrite, justifiée et datée.

**Point de départ :** ta copie de campus-app avec la surcouche durcie de l'atelier 08, et la version **d'origine** de campus-app déployée dans `campus` (celle que les ateliers 10 et 11 attaqueront).

> **🖥️ Où taper les commandes ?**
> Sur **ton poste**. Après l'étape 0, tu travailles dans **`~/campus-app`** : Kubesec et Checkov tournent dans des conteneurs qui ne voient que le dossier courant, d'où les **chemins relatifs**. Quand une commande diffère, elle est donnée en deux variantes.

---

## Étape 0 — Préparer l'environnement

**Windows (PowerShell)**

```powershell
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
$env:KUBECONFIG = "$PWD\labs\00-Installation-Cluster\terraform\kubeconfig.yaml"
# Aller dans le dossier de l'atelier
cd "labs\03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision\Atelier-09-Analyse-Statique-Helm-Terraform"
# Installer tfsec et les lanceurs Docker de Kubesec et Checkov
.\scripts\starter\01-installer-prerequis.ps1
# Préparer ~/campus-app et déployer campus-app d'origine
.\scripts\starter\02-preparer-environnement.ps1
# Charger les réglages du terminal (dont la fonction Enregistrer)
. .\scripts\starter\env.ps1
# Travailler dans ta copie de l'application
cd ~/campus-app
```

**Linux / macOS (Bash)**

```bash
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
export KUBECONFIG=$PWD/labs/00-Installation-Cluster/terraform/kubeconfig.yaml
# Aller dans le dossier de l'atelier
cd "labs/03-Intégrer la sécurité Kubernetes dans les pipelines et la supervision/Atelier-09-Analyse-Statique-Helm-Terraform"
# Installer tfsec et les lanceurs Docker de Kubesec et Checkov
bash scripts/starter/01-installer-prerequis.sh
# Rendre les outils installés visibles dans ce terminal
export PATH="$HOME/.formation-securite/bin:$PATH"
# Préparer ~/campus-app et déployer campus-app d'origine
bash scripts/starter/02-preparer-environnement.sh
# Travailler dans ta copie de l'application
cd ~/campus-app
```

**Résultat attendu :** `3.4.0` pour Checkov, `v1.28.14` pour tfsec, puis 5 pods `Running` et `==> Environnement prêt pour l'atelier 09`.

▶️ **À faire :** ouvre `~/campus-app` dans **VS Code**. Le dossier de travail est `securite/module4/` :

| Dossier ou fichier | Rôle | Exercice |
| :--- | :--- | :--- |
| `securite/origine/campus-chart/` | Le chart d'origine, tel que livré | 1 |
| `securite/module4/requetes/` | Filtres `jq` des rapports Kubesec et Checkov | 1 et 2 |
| `securite/module4/extraits/` | Blocs à coller dans le chart (sondes, exceptions, politique réseau) | 2 |
| `securite/module4/.checkov.yaml` | Exceptions Checkov justifiées | 2 |
| `securite/module4/terraform/`, `terraform-corrige/` | Infrastructure vulnérable, puis corrigée | 3 |
| `securite/module4/politiques/` | Politique Checkov maison | 3 |

▶️ **À faire :** ouvre `campus-chart/values-securise.yaml` et `securite/netpol-campus.yaml` dans VS Code et repère ce qui est dans le chart (la surcouche) et ce qui n'y est pas (NetworkPolicies, ServiceAccounts).

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **🕵️ Enquête** *(étape 0)* — ouvre `campus-chart/values-securise.yaml` et `securite/netpol-campus.yaml`. Qu'est-ce qui est **dans** le chart (la surcouche), et qu'est-ce qui n'y est pas (NetworkPolicies, ServiceAccounts) ?

</details>

---

## Exercice 1 — Analyser le chart tel qu'il part en production

Le chart contient des templates, pas des manifests. Ce qui arrive dans le cluster, c'est le **rendu** produit par `helm template` avec les valeurs d'un environnement : c'est lui qu'il faut juger.

### Étape 1 — Rendre le chart et mesurer son score Kubesec

▶️ **À faire :** produis le rendu du chart d'origine dans un fichier, puis liste les objets qu'il contient :

**Windows (PowerShell)**

```powershell
# Rendre le chart d'origine et l'enregistrer (UTF-8)
helm template campus securite/origine/campus-chart -n campus --set ingress.enabled=false | Enregistrer securite/module4/rendu-avant.yaml
```

<details>
<summary>🔧 Ce que fait <code>Enregistrer</code></summary>

`Enregistrer` n'existe qu'en PowerShell : elle écrit ce qu'elle reçoit dans le fichier, en UTF-8 sans BOM (une redirection `>` de Windows PowerShell 5.1 écrit de l'UTF-16 ou ajoute un BOM, que les scanners lisent mal). En Bash, c'est une simple redirection :

```bash
# Écrire la sortie de helm template dans le fichier (UTF-8 par défaut sous Linux et macOS)
helm template campus securite/origine/campus-chart -n campus --set ingress.enabled=false > securite/module4/rendu-avant.yaml
```

</details>

**Linux / macOS (Bash)**

```bash
# Rendre le chart d'origine et l'enregistrer
helm template campus securite/origine/campus-chart -n campus --set ingress.enabled=false > securite/module4/rendu-avant.yaml
```

```bash
# Lister les objets du rendu (simulation locale, rien n'est créé)
kubectl apply --dry-run=client -f securite/module4/rendu-avant.yaml
```

**Résultat attendu :** 3 Deployments, 3 Services, 1 ConfigMap, 1 Secret, et **aucun** NetworkPolicy ni ServiceAccount.

▶️ **À faire :** ouvre `securite/module4/rendu-avant.yaml` et cherche `POSTGRES_PASSWORD`.

▶️ **À faire :** ouvre `securite/module4/requetes/kubesec-scores.jq` et `kubesec-detail.jq`, puis scanne le rendu avec Kubesec :

> **🔮 Ton pari** — ce chart d'origine, sans aucun durcissement : son score Kubesec sera-t-il négatif, nul ou positif ?

```bash
# Score Kubesec de chaque Deployment
kubesec scan securite/module4/rendu-avant.yaml | jq -r -f securite/module4/requetes/kubesec-scores.jq
# Détail du backend : points acquis et conseils
kubesec scan securite/module4/rendu-avant.yaml | jq -r --arg objet Deployment/campus-backend.default -f securite/module4/requetes/kubesec-detail.jq
```

**Résultat attendu :** `4` pour les 3 Deployments. Les 4 points viennent uniquement des `requests` et `limits` ; les conseils citent `ServiceAccountName`, `RunAsNonRoot`, `ReadOnlyRootFilesystem`, `CapDropAll`…

> **⭐ 🪤 Question piège** — un score de 4 « passe » le seuil classique (score ≥ 1). Le backend est-il sûr ? Qu'est-ce que Kubesec pénalise réellement ?

<details>
<summary><strong>💡 Indice : ce que mesure un score Kubesec</strong></summary>

Kubesec pénalise les réglages **activement dangereux** (`privileged`, `hostPID`…) et donne des points pour les bonnes pratiques présentes. Un chart « simplement négligé » obtient donc un score positif : le seuil doit être fixé **au-dessus**, et complété par un outil à règles.

</details>

### Étape 2 — Auditer le rendu avec Checkov

▶️ **À faire :** ouvre `securite/module4/requetes/resume-checkov.jq`, puis analyse le rendu avec Checkov :

```bash
# Totaux, puis nombre d'échecs par règle Checkov
checkov -f securite/module4/rendu-avant.yaml --framework kubernetes -o json --quiet | jq -r -f securite/module4/requetes/resume-checkov.jq
```

**Résultat attendu (Checkov 3.4.0) :** `Failed checks: 52` environ. Range les règles par risque :

| Risque sur campus-app | Règles Checkov |
| :--- | :--- |
| Conteneurs root, capabilities, élévation de privilèges | `CKV_K8S_20`, `CKV_K8S_23`, `CKV_K8S_28`, `CKV_K8S_37`, `CKV_K8S_40` |
| Pas de `securityContext`, de seccomp, FS modifiable | `CKV_K8S_29`, `CKV_K8S_30`, `CKV_K8S_31`, `CKV_K8S_22` |
| Jeton de ServiceAccount monté sans besoin | `CKV_K8S_38` |
| Aucune NetworkPolicy | `CKV2_K8S_6` |
| Secret en variable d'environnement | `CKV_K8S_35` |
| Sondes manquantes | `CKV_K8S_8`, `CKV_K8S_9` |
| Image non épinglée par digest, `pullPolicy` | `CKV_K8S_43`, `CKV_K8S_15` |
| Namespace absent du rendu | `CKV_K8S_21` |

▶️ **À faire :** cherche ensuite le mot de passe avec le scanner de secrets de Checkov, puis analyse le dépôt GitOps (`campus-gitops/`, déployé par Argo CD) :

> **🔮 Ton pari** — le scanner de secrets va-t-il trouver `campus_secure_password` dans le chart ?

```bash
# Scanner de secrets sur le chart d'origine
checkov -d securite/origine/campus-chart --framework secrets -o json --quiet | jq -r -f securite/module4/requetes/resume-checkov.jq
# Rendre le dépôt GitOps avec Kustomize, dans un fichier
kubectl kustomize campus-gitops -o securite/module4/rendu-gitops.yaml
# Analyser ce rendu
checkov -f securite/module4/rendu-gitops.yaml --framework kubernetes -o json --quiet | jq -r -f securite/module4/requetes/resume-checkov.jq
```

**Résultats attendus :** le scanner de secrets ne trouve **rien** (`campus_secure_password` est à faible entropie, sans motif connu) ; le rendu GitOps a `Failed checks: 17` environ, et sa `Route` OpenShift n'est **pas analysée** : Checkov ignore, sans le dire, les types qu'il ne connaît pas.

> **⭐ ⚖️ Tu tranches** — pourquoi scanner le rendu plutôt que les templates ?
> A) Le rendu est ce qui arrive vraiment dans le cluster, avec les valeurs de l'environnement · B) les scanners ne lisent pas les templates Go · C) c'est plus rapide
>
> **⭐ 🕵️ Enquête** — quel objet du dépôt GitOps a échappé à l'analyse, et quel risque cela fait-il courir à une chaîne qui affiche « 0 échec » ?

<details>
<summary>💬 Pour aller plus loin : 1 question d'approfondissement</summary>

> **🎭 Dans la peau de l'attaquant** *(étape 1)* — le mot de passe `campus_secure_password` est là, en clair. D'où vient-il ? Cite trois endroits où tu pourrais le trouver copié sans que personne ne l'ait décidé.

</details>

---

## Exercice 2 — Faire entrer le durcissement dans le chart

Un durcissement appliqué à la main (`kubectl apply`) n'existe ni pour le scanner, ni pour le prochain déploiement. Tu ne refais pas l'atelier 08 : tu le **mesures**, tu le fais entrer dans le chart, et tu corriges seulement ce qui reste.

### Étape 1 — Rescanner la surcouche durcie

▶️ **À faire :** produis le rendu de ta copie du chart, avec la surcouche et un mot de passe **factice** (le rendu sert à l'analyse, pas au déploiement) :

**Windows (PowerShell)**

```powershell
# Rendre le chart avec la surcouche de l'atelier 08
helm template campus campus-chart -n campus -f campus-chart/values-securise.yaml --set database.credentials.password=FACTICE-analyse | Enregistrer securite/module4/rendu-surcouche.yaml
```

**Linux / macOS (Bash)**

```bash
# Rendre le chart avec la surcouche de l'atelier 08
helm template campus campus-chart -n campus -f campus-chart/values-securise.yaml --set database.credentials.password=FACTICE-analyse > securite/module4/rendu-surcouche.yaml
```

▶️ **À faire :** passe ce rendu aux deux scanners :

```bash
# Kubesec : score de chaque Deployment
kubesec scan securite/module4/rendu-surcouche.yaml | jq -r -f securite/module4/requetes/kubesec-scores.jq
# Checkov : totaux et règles en échec
checkov -f securite/module4/rendu-surcouche.yaml --framework kubernetes -o json --quiet | jq -r -f securite/module4/requetes/resume-checkov.jq
```

**Résultats attendus :** Kubesec `14` pour le backend, `12` pour le frontend et PostgreSQL ; Checkov, beaucoup moins d'échecs, mais pas zéro :

| Écart restant | Règles | D'où il vient |
| :--- | :--- | :--- |
| Aucune NetworkPolicy dans le rendu | `CKV2_K8S_6` | Appliquées avec `kubectl`, **hors du chart** |
| Sondes du frontend et de PostgreSQL | `CKV_K8S_8`, `CKV_K8S_9` | Jamais dans le chart |
| `imagePullPolicy: IfNotPresent` | `CKV_K8S_15` | La surcouche ne la change pas |
| UID < 10000 (frontend 101, PostgreSQL 70) | `CKV_K8S_40` | Imposés par les images : exception à justifier |
| Namespace, digest, secret en variable | `CKV_K8S_21`, `CKV_K8S_43`, `CKV_K8S_35` | Exceptions de périmètre |

Et `campus-chart/values.yaml` contient **toujours** `password: campus_secure_password`.

> **⭐ 💥 Et si… le namespace était recréé par un autre outil ?** Pourquoi les NetworkPolicies de l'atelier 08 sont-elles invisibles pour le scanner, et que deviendraient-elles ?
>
> **⭐ ⚖️ Tu tranches** — parmi les écarts restants, lequel est un vrai risque, lequel une exception légitime ?
> A) `CKV2_K8S_6` est un vrai risque, `CKV_K8S_40` une exception · B) l'inverse · C) ce sont tous des exceptions

### Étape 2 — Corriger les écarts restants

▶️ **À faire :** apporte, dans VS Code, les sept corrections suivantes à ta copie du chart (`campus-chart/`). La release `campus` déployée reste la version d'origine : l'atelier 11 en a besoin.

**1. Plus de mot de passe dans `values.yaml`.**
- Dans `campus-chart/values.yaml`, remplace `password: campus_secure_password` par `password: ""`.
- Dans `campus-chart/templates/postgres.yaml`, remplace la ligne `POSTGRES_PASSWORD: …` par celle-ci, qui refuse le rendu si le mot de passe manque :

```yaml
  POSTGRES_PASSWORD: {{ required "database.credentials.password est obligatoire : passe-le avec --set" .Values.database.credentials.password | quote }}
```

**2. Les ServiceAccounts et les NetworkPolicies entrent dans le chart.** Copie tes fichiers de l'atelier 08 dans les templates :

```bash
# Les ServiceAccounts deviennent un template du chart
cp securite/serviceaccounts.yaml campus-chart/templates/serviceaccounts.yaml
# Les NetworkPolicies aussi
cp securite/netpol-campus.yaml campus-chart/templates/networkpolicy.yaml
```

Dans ces deux nouveaux templates, supprime toutes les lignes `  namespace: campus` (*Modifier → Remplacer* dans VS Code) : c'est `helm install -n` qui fixe le namespace.

**3. Prometheus doit pouvoir collecter le backend.** À l'atelier 10, Prometheus viendra du namespace `monitoring` lire `/actuator/prometheus`. Colle le contenu de `securite/module4/extraits/netpol-monitoring.yaml` à la fin de `campus-chart/templates/networkpolicy.yaml`.

**4. Les sondes manquantes.** Colle `extraits/sonde-frontend.yaml` dans `templates/frontend.yaml`, et `extraits/sondes-postgres.yaml` dans `templates/postgres.yaml`, juste après le bloc `securityContext` du conteneur (après la ligne `{{- end }}` indentée de 10 espaces).

**5. Les exceptions UID, tracées dans le manifest.** Colle `extraits/exception-frontend.yaml` sous la ligne `tier: frontend` des métadonnées du Deployment frontend, et `extraits/exception-postgres.yaml` sous la ligne `tier: database` de celui de PostgreSQL.

**6. `pullPolicy: Always`.** Dans `campus-chart/values-securise.yaml`, sous chacune des trois lignes `serviceAccountName: …`, ajoute ces deux lignes (même indentation que `serviceAccountName`) :

```yaml
  image:
    pullPolicy: Always
```

**7. Ce que les scanners ne voient pas : Actuator.** Dans `campus-chart/templates/backend.yaml`, remplace la ligne `MANAGEMENT_ENDPOINTS_WEB_EXPOSURE_INCLUDE: …` par :

```yaml
  # Actuator : seulement health et prometheus, sans détails internes
  MANAGEMENT_ENDPOINTS_WEB_EXPOSURE_INCLUDE: "health,prometheus"
  MANAGEMENT_ENDPOINT_HEALTH_SHOWDETAILS: "never"
```

### Étape 3 — Valider le chart corrigé et rescanner

▶️ **À faire :** vérifie d'abord que le chart refuse de se rendre **sans** mot de passe :

```bash
# Rendu sans mot de passe (attendu : erreur « est obligatoire »)
helm template campus campus-chart -n campus -f campus-chart/values-securise.yaml
```

▶️ **À faire :** produis le rendu avec un mot de passe factice, puis fais-le valider par l'API server sans rien créer :

**Windows (PowerShell)**

```powershell
# Contrôler la syntaxe du chart
helm lint campus-chart --set database.credentials.password=FACTICE-analyse
# Rendre le chart corrigé
helm template campus campus-chart -n campus -f campus-chart/values-securise.yaml --set database.credentials.password=FACTICE-analyse | Enregistrer securite/module4/rendu-apres.yaml
```

**Linux / macOS (Bash)**

```bash
# Contrôler la syntaxe du chart
helm lint campus-chart --set database.credentials.password=FACTICE-analyse
# Rendre le chart corrigé
helm template campus campus-chart -n campus -f campus-chart/values-securise.yaml --set database.credentials.password=FACTICE-analyse > securite/module4/rendu-apres.yaml
```

```bash
# Valider chaque objet contre l'API server, sans rien créer
kubectl apply --dry-run=server -n campus -f securite/module4/rendu-apres.yaml
# Kubesec : score de chaque Deployment
kubesec scan securite/module4/rendu-apres.yaml | jq -r -f securite/module4/requetes/kubesec-scores.jq
```

**Résultat attendu :** `0 chart(s) failed`, 3 ServiceAccounts et 7 NetworkPolicies en plus des 8 objets d'origine, sans erreur ; Kubesec `14`, `12`, `12`. Le seuil de la chaîne sera donc **score ≥ 10 par Deployment** : il refuse le chart d'origine et accepte le chart durci.

▶️ **À faire :** ouvre `securite/module4/.checkov.yaml` : il liste les exceptions acceptées, chacune justifiée.

> **⭐ ⚖️ Tu tranches** — quelle différence entre `.checkov.yaml` et l'annotation `checkov.io/skip1` ? Dans quel cas utilises-tu l'un ou l'autre ?
> A) `.checkov.yaml` vaut pour tout le périmètre scanné, l'annotation pour une seule ressource · B) l'inverse · C) aucune : deux syntaxes de la même chose

▶️ **À faire :** repasse Checkov avec ces exceptions, sur le chart corrigé puis sur le chart d'origine :

**Windows (PowerShell)**

```powershell
# Chart corrigé, avec les exceptions : aucun échec attendu
checkov --config-file securite/module4/.checkov.yaml -f securite/module4/rendu-apres.yaml --framework kubernetes; "Code de sortie : $LASTEXITCODE"
# Chart d'origine, mêmes exceptions : le contrôle reste bloquant
checkov --config-file securite/module4/.checkov.yaml -f securite/module4/rendu-avant.yaml --framework kubernetes | Select-String 'Passed checks'
```

**Linux / macOS (Bash)**

```bash
# Chart corrigé, avec les exceptions : aucun échec attendu
checkov --config-file securite/module4/.checkov.yaml -f securite/module4/rendu-apres.yaml --framework kubernetes; echo "Code de sortie : $?"
# Chart d'origine, mêmes exceptions : le contrôle reste bloquant
checkov --config-file securite/module4/.checkov.yaml -f securite/module4/rendu-avant.yaml --framework kubernetes | grep 'Passed checks'
```

**Résultat attendu :** `Failed checks: 0, Skipped checks: 2` et `Code de sortie : 0` ; sur le chart d'origine, `Failed checks: 39`. Les 2 `Skipped` sont tes annotations `CKV_K8S_40`.

<details>
<summary><strong>💡 Indice : il reste des <code>FAILED</code></strong></summary>

`CKV2_K8S_6` : une NetworkPolicy manque (point 2). `CKV_K8S_8`/`CKV_K8S_9` : une sonde manque (point 4). `CKV_K8S_15` : `pullPolicy` n'est pas pris en compte (as-tu passé `-f values-securise.yaml` ?). `CKV_K8S_40` : une annotation manque (point 5). On corrige, on ne baisse jamais le seuil.

</details>

<details>
<summary>💬 Pour aller plus loin : 3 questions d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)* — Kubesec donne 14, 12, 12. Pourquoi Checkov trouve-t-il encore des écarts ?

> **🎭 Dans la peau de l'attaquant** *(étape 2, point 3)* — tu contrôles un pod quelconque de `monitoring` : cette règle t'ouvre le backend. Comment la restreindre aux seuls pods Prometheus ? (Rappelle-toi la règle du ET / OU.)

> **🎭 Dans la peau de l'attaquant** *(étape 2)* — pour chacune des 7 corrections, quel risque t'enlève-t-elle ?

</details>

---

## Exercice 3 — Analyser l'infrastructure as code Terraform

Le cluster tourne sur des instances AWS décrites en Terraform. Un groupe de sécurité ouvert ou un disque non chiffré annule le durcissement de Kubernetes : l'attaquant passe par en dessous. tfsec et Checkov analysent le code **avant** `terraform apply` : rien n'est créé dans AWS.

### Étape 1 — Inspecter le Terraform vulnérable

▶️ **À faire :** ouvre `securite/module4/terraform/main.tf` (**volontairement non sécurisé**) dans VS Code et repère ses 5 ressources.

### Étape 2 — Scanner avec tfsec et Checkov, puis ajouter une politique maison

```bash
# tfsec : problèmes classés par sévérité
tfsec securite/module4/terraform --no-color
# Checkov : totaux et règles en échec
checkov -d securite/module4/terraform --framework terraform -o json --quiet | jq -r -f securite/module4/requetes/resume-checkov.jq
```

**Résultats attendus :** tfsec, `24 potential problem(s) detected`, dont 3 **CRITICAL** et 11 **HIGH** ; Checkov, `Failed checks: 31` environ.

> **⭐ 🎭 Dans la peau de l'attaquant** — tu as un shell dans un pod `campus-backend`. Quel lien entre `http_tokens = "optional"` et ce que tu peux faire ensuite ?

<details>
<summary><strong>💡 Indice : IMDSv1 vu depuis un pod</strong></summary>

Le service de métadonnées EC2 répond sur `http://169.254.169.254/`. Qui le joint depuis un nœud (le nœud seul, ou aussi ses pods ?), qu'y trouve-t-on sous `iam/security-credentials/`, et que change IMDSv2 avec `http_put_response_hop_limit = 1` ?

</details>

Aucun des deux rapports ne signale `password = "campus_secure_password"`.

▶️ **À faire :** ouvre `securite/module4/politiques/rds-sans-mot-de-passe.yaml`.

> **⭐ 🕵️ Enquête** — que vérifie cette politique, et sur quel type de ressource ?

▶️ **À faire :** lance cette politique maison :

```bash
# Politique maison CKV2_CAMPUS_1 (attendu : FAILED sur aws_db_instance.campus_db)
checkov -d securite/module4/terraform --framework terraform --external-checks-dir securite/module4/politiques --check CKV2_CAMPUS_1 --compact --quiet
```

### Étape 3 — Inspecter la version corrigée et rescanner

▶️ **À faire :** compare les deux versions (lignes `+` = ajoutées, `-` = retirées) :

```bash
# Ce que la version corrigée change
git diff --no-index securite/module4/terraform/main.tf securite/module4/terraform-corrige/main.tf
```

▶️ **À faire :** rescanne avec le seuil bloquant (`--minimum-severity HIGH` : code d'erreur s'il reste un HIGH ou un CRITICAL) :

**Windows (PowerShell)**

```powershell
# Version corrigée (attendu : code 0)
tfsec securite/module4/terraform-corrige --minimum-severity HIGH --no-color | Out-Null; "Seuil HIGH, version corrigée : code $LASTEXITCODE"
# Version d'origine (attendu : code 1)
tfsec securite/module4/terraform --minimum-severity HIGH --no-color | Out-Null; "Seuil HIGH, version d'origine : code $LASTEXITCODE"
```

**Linux / macOS (Bash)**

```bash
# Version corrigée (attendu : code 0)
tfsec securite/module4/terraform-corrige --minimum-severity HIGH --no-color > /dev/null; echo "Seuil HIGH, version corrigée : code $?"
# Version d'origine (attendu : code 1)
tfsec securite/module4/terraform --minimum-severity HIGH --no-color > /dev/null; echo "Seuil HIGH, version d'origine : code $?"
```

```bash
# La politique maison passe sur la version corrigée
checkov -d securite/module4/terraform-corrige --framework terraform --external-checks-dir securite/module4/politiques --check CKV2_CAMPUS_1 --compact --quiet
```

**Résultat attendu :** `code 0` pour la version corrigée, `code 1` pour l'origine, puis `Passed checks: 1, Failed checks: 0`.

> **⭐ ⚖️ Tu tranches** — pourquoi le seuil bloquant est-il « HIGH et CRITICAL », et pas « toute alerte » ?
> A) Les LOW ne sont jamais de vrais risques · B) bloquer sur tout rend la chaîne rouge en permanence, et on finit par la contourner · C) tfsec ne sait pas bloquer sur LOW

> **💡 tfsec est en fin de vie** : ses règles sont reprises dans `trivy config`, que tu pourras utiliser dans le pipeline de l'atelier fil rouge du Module 4.

<details>
<summary>💬 Pour aller plus loin : 2 questions d'approfondissement</summary>

> **🕵️ Enquête** *(étape 1)* — repère les 5 ressources et, pour chacune, l'erreur qui t'inquiète le plus. Tu compareras avec les rapports.

> **🕵️ Enquête** *(étape 3)* — lis le diff ligne à ligne :
> 1. Pour chaque ressource, quelle correction ferme quelle faille ?
> 2. Les deux commentaires `#tfsec:ignore` sont-ils acceptables ? Qui devrait les relire ?

</details>

---

## Points clés

- On scanne le **rendu** du chart avec les valeurs de l'environnement cible : c'est lui qui arrive dans le cluster.
- Un score Kubesec positif ne prouve rien : fixe le seuil au-dessus d'un chart non durci, et complète-le par des règles.
- Un durcissement appliqué à la main est invisible pour le scanner et perdu au prochain déploiement : tout doit être dans le chart.
- Chaque scanner a des angles morts (mot de passe faible, ressource inconnue, configuration applicative) : on les comble par des politiques maison.

## Critères de validation

- [ ] Kubesec : `4` pour les 3 Deployments d'origine, `14`, `12`, `12` pour le chart corrigé.
- [ ] `rendu-apres.yaml` contient 3 ServiceAccounts et 7 NetworkPolicies, et passe `kubectl apply --dry-run=server`.
- [ ] Checkov avec `.checkov.yaml` : `Failed checks: 0` et code `0` sur `rendu-apres.yaml`, échec sur `rendu-avant.yaml`.
- [ ] `helm template` sans mot de passe est refusé avec le message `est obligatoire`.
- [ ] tfsec renvoie `0` sur `terraform-corrige` et `1` sur `terraform` ; `CKV2_CAMPUS_1` échoue sur l'un et passe sur l'autre.

## Et après ?

L'atelier 10 attaque la version d'origine encore déployée, et te fait tout observer (logs, audit, métriques). Ton chart corrigé et `securite/module4/` serviront à l'atelier 11 et à l'atelier fil rouge du Module 4.

<details>
<summary><strong>Nettoyage complet (si tu t'arrêtes ici)</strong></summary>

```bash
# Supprimer la release et le namespace campus
helm uninstall campus -n campus
kubectl delete ns campus --ignore-not-found
```

Garde `campus-chart/` et `securite/module4/` : ce sont les preuves de ton travail.

</details>
