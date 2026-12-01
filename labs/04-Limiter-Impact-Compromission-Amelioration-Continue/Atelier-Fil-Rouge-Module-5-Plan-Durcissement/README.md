# Atelier fil rouge du Module 5 — Construire un plan de durcissement par étapes pour un environnement existant

**Objectifs pédagogiques**

- auditer en autonomie un contexte Docker / Kubernetes existant, et chiffrer son état de départ ;
- construire son **plan de durcissement par étapes** (quick wins, moyen terme, continu) et sa feuille de route d'amélioration continue ;
- appliquer la phase 1 sans couper le service, et la prouver par une mesure avant / après ;
- faire relire son plan pour vérifier qu'il est exécutable par quelqu'un d'autre que son auteur.

**La règle :** un plan crédible part de risques prouvés et de mesures chiffrées, et une mesure sans vérification observable n'est pas terminée.

**Le scénario.** La direction de l'Université Horizon demande : **« Que fait-on, dans quel ordre, et comment saura-t-on que ça tient ? »**. Tu as audité le cluster, Docker, le chart et les images à l'atelier 14. Tu transformes maintenant tout ce que tu as appris depuis le premier jour en un plan, appliqué à **`campus-legacy`** : une instance du portail héritée d'un ancien prestataire, jamais revue.

**Livrable fil rouge final :** `~/campus-app/securite/PLAN-DURCISSEMENT.md`, et la phase 1 appliquée à `campus-legacy`.

> **🖥️ Où taper les commandes ?**
> Sur **ton poste**, le cluster étant piloté à distance. Reste dans le **dossier de l'atelier** ; les fichiers sont dans `~/campus-app`. Quand une commande diffère, elle est donnée en deux variantes. Réponds aux questions dans `~/campus-app/securite/notes-atelier.md`.

---

## Étape 0 — Préparer l'environnement

Le starter recrée l'état de fin des exercices 1 et 2 de l'atelier 14 (campus durci, épinglé par digest, scanné ; CronJob kube-bench et premier rapport `kube-bench-avant.txt`) et le contexte existant `campus-legacy`. Il **reprend** tes `RISQUES.md` (atelier 01), `PRIORISATION-CVE.md` (atelier 13), `PLAN-DURCISSEMENT.md`, tes rapports d'audit de l'atelier 14 et ton dossier `securite/module5/legacy/` ; à défaut, il installe une liste de risques minimale, une fiche vierge et le gabarit du plan.

**Windows (PowerShell)**

```powershell
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
$env:KUBECONFIG = "$PWD\labs\00-Installation-Cluster\terraform\kubeconfig.yaml"
# Aller dans le dossier de l'atelier
cd "labs\04-Limiter-Impact-Compromission-Amelioration-Continue\Atelier-Fil-Rouge-Module-5-Plan-Durcissement"
# Vérifier les outils, installer Trivy et Docker Bench
.\scripts\starter\01-installer-prerequis.ps1
# Recréer campus, campus-legacy, scanner les images et lancer kube-bench (8 à 12 min)
.\scripts\starter\02-preparer-environnement.ps1
# Charger $NODE_IP, $FORMATION, campus_pf et les outils du Module 5
. .\scripts\starter\env.ps1
```

**Linux / macOS (Bash)**

```bash
# Pointer kubectl sur le cluster AWS (depuis la racine du dépôt de formation)
export KUBECONFIG=$PWD/labs/00-Installation-Cluster/terraform/kubeconfig.yaml
# Aller dans le dossier de l'atelier
cd "labs/04-Limiter-Impact-Compromission-Amelioration-Continue/Atelier-Fil-Rouge-Module-5-Plan-Durcissement"
# Vérifier les outils, installer Trivy et Docker Bench
bash scripts/starter/01-installer-prerequis.sh
# Recréer campus, campus-legacy, scanner les images et lancer kube-bench (8 à 12 min)
bash scripts/starter/02-preparer-environnement.sh
# Charger $NODE_IP, $FORMATION, campus_pf et les outils du Module 5
source scripts/starter/env.sh
```

**Résultat attendu :** les indicateurs de départ de `campus-legacy` (`pods_root=3`, `netpol=0`…), les compteurs de CVE par image, le résumé kube-bench (`N checks PASS / N checks FAIL…`), puis `images épinglées par digest : 3/3 ; NetworkPolicies : 6 ; campus-legacy : 3/3 Deployments disponibles` et `==> Environnement prêt pour l'atelier fil rouge du Module 5`.

▶️ **À faire :** pendant le déploiement, ouvre dans **VS Code** :

- `~/campus-app/securite/RISQUES.md` : le point de départ du plan ;
- `~/campus-app/securite/PLAN-DURCISSEMENT.md` : le gabarit du livrable (copie de secours : `securite/module5/PLAN-DURCISSEMENT-gabarit.md`) ;
- `~/campus-app/securite/module5/kube-bench-avant.txt` : le benchmark CIS du cluster, que ton plan doit citer.

<details>
<summary>🔧 Ce que fait <code>kube_bench avant</code> (lancé par le starter)</summary>

```bash
# Supprimer le job du même nom s'il existe (le starter l'a déjà lancé une fois)
kubectl delete job kube-bench-avant -n audit --ignore-not-found
# Créer un job à partir du CronJob kube-bench-hebdo (namespace audit), et attendre sa fin
kubectl create job kube-bench-avant --from=cronjob/kube-bench-hebdo -n audit
kubectl wait --for=condition=complete job/kube-bench-avant -n audit --timeout=180s
# Enregistrer le rapport, puis afficher son résumé
kubectl logs -n audit job/kube-bench-avant > ~/campus-app/securite/module5/kube-bench-avant.txt
grep -A4 "== Summary total ==" ~/campus-app/securite/module5/kube-bench-avant.txt
```

</details>

<details>
<summary><strong>Repartir de zéro</strong></summary>

Relance `02-preparer-environnement` : il recrée `campus` et `campus-legacy` tel que livré, et reprend ton plan. Pour repartir du gabarit vierge, copie `securite/module5/PLAN-DURCISSEMENT-gabarit.md` sur `securite/PLAN-DURCISSEMENT.md` après le script.

</details>

---

## Exercice 1 — Auditer le contexte existant, planifier son durcissement et appliquer la phase 1

> **Ce que tu vas comprendre :** un plan crédible part de risques prouvés et de mesures chiffrées, ordonne les mesures dans le temps, et commence par des quick wins appliqués et vérifiés sur l'existant, sans casser le service.

> **Mode d'emploi :** cet exercice se fait **en autonomie** (seul·e ou en binôme). Tu reçois un **cahier des charges**, pas une suite de commandes. Les indices renvoient vers l'atelier où la notion a été pratiquée ; ils ne donnent pas la solution. Le script `verifier-plan` (`.ps1` ou `.sh`) te dit, exigence par exigence, si tu as réussi.

**Le contexte existant.** L'Université Horizon a récupéré d'un ancien prestataire une instance du portail, le namespace **`campus-legacy`**, déployée avec le chart **tel que livré** (release Helm `campus-legacy`) et jamais revue depuis. Le script de l'Étape 0 l'a recréée telle quelle :

| Élément | État hérité |
| :--- | :--- |
| Release `campus-legacy` | Chart d'origine (`$FORMATION/campus-app/campus-chart`), 1 réplica par composant, Ingress désactivé (l'hôte `campus.local` appartient à la release `campus`) |
| Pods | Aucun `securityContext`, ServiceAccount `default` avec token monté, images référencées par tag, mot de passe PostgreSQL par défaut |
| Namespace | Aucune étiquette Pod Security Admission, ni ResourceQuota, ni LimitRange, ni NetworkPolicy |
| RBAC | Un RoleBinding `prestataire-debug` laissé « temporairement » par l'ancien prestataire |
| Côté Docker | La pile `docker-compose.local.yml` d'origine (dans `$FORMATION/campus-app/`) sert toujours aux développeurs |

Tu dois **auditer** ce contexte, **construire son plan de durcissement par étapes** (`~/campus-app/securite/PLAN-DURCISSEMENT.md`) et **appliquer sa phase 1** (quick wins). Le namespace `campus`, lui, reste ta référence durcie : n'y touche pas.

### Étape 1 — Mesurer l'état de départ du contexte existant

**Objectif :** établir le constat de départ avec des chiffres, avant toute correction.

▶️ **À faire :** regarde ce qui tourne, puis lis les indicateurs de départ enregistrés par le script de préparation :

```bash
# Ce qui tourne dans campus-legacy
kubectl get deploy,pods,sa,rolebinding,networkpolicy -n campus-legacy
# Étiquettes du namespace (PSA ?)
kubectl get namespace campus-legacy --show-labels
# Indicateurs de départ enregistrés par le starter
cat $HOME/campus-app/securite/module5/legacy-avant.txt
# Droits du ServiceAccount default
kubectl auth can-i --list -n campus-legacy --as=system:serviceaccount:campus-legacy:default
```

> **🔮 Ton pari** — sur les 14 exigences, combien seront déjà au vert sur ce contexte hérité ?

▶️ **À faire :** lance ensuite l'auto-évaluation sur le gabarit du plan, encore vide, et sur le contexte existant :

**Windows (PowerShell)**

```powershell
# Auto-évaluation : 14 exigences OK / KO, puis indicateurs avant / maintenant
.\scripts\verifier-plan.ps1
```

**Linux / macOS (Bash)**

```bash
# Auto-évaluation : 14 exigences OK / KO, puis indicateurs avant / maintenant
bash scripts/verifier-plan.sh
```

> Résultat attendu : `pods_root=3`, `pods_token=3`, `sa_avec_droits=1`, `netpol=0`, `psa_enforce=aucun`, `images_par_tag=3` ; le ServiceAccount `default` peut lire les Secrets et créer des pods. L'auto-évaluation affiche `1 OK, 13 KO` : seul E14 (le service fonctionne) est au vert. Le script lance un pod de test éphémère `verif-plan-…`, aussitôt supprimé.

▶️ **À faire :** ajoute à ces mesures le nombre de FAIL kube-bench (`securite/module5/kube-bench-avant.txt`, et `kube-bench-apres.txt` si tu as fait l'atelier 14), les échecs `trivy config` du chart d'origine (`comparer_charts`) et, si tu l'as faite à l'atelier 14, la mesure Docker Bench : ce sont les valeurs « Avant » de ton diagnostic.

> **⭐ 🎭 Dans la peau de l'attaquant** — tu exécutes du code dans le backend de `campus-legacy` et tu as le token du ServiceAccount `default`. Que peux-tu faire avec, compte tenu du RoleBinding `prestataire-debug` et de l'absence de PSA ? Pourquoi est-ce le constat le plus grave du diagnostic ?
>
> **🕵️ Enquête** — parmi les risques de ton `RISQUES.md` du premier jour, lesquels sont visibles **tels quels** dans `campus-legacy` ? Donne la preuve (commande ou indicateur) de chacun.

### Étape 2 — Construire le plan selon le cahier des charges

**Objectif :** compléter `~/campus-app/securite/PLAN-DURCISSEMENT.md` pour satisfaire les exigences E1 à E7, sans gabarit de réponse.

Le gabarit a été installé par l'Étape 0 (copie de secours : `~/campus-app/securite/module5/PLAN-DURCISSEMENT-gabarit.md`).

▶️ **À faire :** complète ce gabarit en ajoutant des lignes, sans renommer ses sections ni ses colonnes : ce sont celles que lit l'auto-évaluation.

| N° | Exigence (livrable `PLAN-DURCISSEMENT.md`) | Déjà pratiqué à |
| :--- | :--- | :--- |
| E1 | Le plan garde ses sections 0 à 5 et ses phases 1 à 3, et **aucun champ** du gabarit (`<…>`, `<AAAA-MM-JJ>`, `<à compléter>`) ne reste à compléter | Atelier 05, exercice 2 (gabarit de politique) |
| E2 | La section 1 donne un **diagnostic chiffré** : le résultat kube-bench et au moins 6 indicateurs, chacun avec sa valeur **avant** et **après phase 1** | Atelier 14, exercices 1 et 2 ; atelier 12, exercice 1 (rayon d'impact) |
| E3 | Chaque risque **R1, R2…** de ton `RISQUES.md` (atelier 01) a sa ligne en section 0, avec un statut et au moins une mesure (`P1-…`, `P2-…`, `C-…`) ou une exception | Atelier 01, exercice 3 |
| E4 | Au moins **12 mesures** : au moins 4 quick wins (Phase 1), 3 mesures à moyen terme (Phase 2) et 3 mesures continues (Phase 3) ; les **objectifs Dawan 1 à 4** apparaissent dans la colonne `Obj.` et le **volet Docker** (compose, hôte, démon) est couvert | Ateliers 02 à 05 (Docker), ateliers fil rouge des Modules 3 (modèle RBAC/NetworkPolicies) et 4 (chaîne de contrôle) |
| E5 | Chaque mesure a un **responsable**, une **échéance datée** (`AAAA-MM-JJ` ; une fréquence en Phase 3) et une **vérification observable** : une commande entre backquotes ou un KPI | Atelier 13, exercice 1 (`PRIORISATION-CVE.md` : décision et échéance) |
| E6 | Au moins **2 exceptions**, chacune avec sa raison, un contrôle compensatoire vérifiable, un responsable et une **date de revue à venir** | Atelier 14, exercice 1, étape 2 (exception etcd) ; atelier 05, exercice 2 (exceptions datées) |
| E7 | La feuille de route positionne la **maturité** (départ, après phase 1, cible : de 0 à 3), compte au moins **6 KPI** avec une valeur de départ, une valeur après phase 1, une cible chiffrée et une fréquence, et un **rythme de revue** complet (4 lignes) | Atelier 14, exercice 2, étape 3 (audits programmés) |

Consignes de fond (non vérifiables par un script, mais relues en binôme à l'exercice 2) :
- applique les principes de la section 2 : un contrôle bloquant (PSA `restricted` en enforce, Gatekeeper `deny`, scan `--exit-code 1`) n'arrive **jamais avant** la correction des workloads qu'il bloquerait ;
- une mesure qui demande de reconstruire une image, de migrer des données ou de changer un processus d'équipe n'est pas un quick win ;
- reporte en Phase 1 ce que tu vas appliquer à l'étape 3 : tu y reviendras pour passer le statut à « fait » et remplir les colonnes « Après phase 1 ».

<details>
<summary><strong>💡 Indice : E3 — mon <code>RISQUES.md</code> n'a pas la même numérotation</strong></summary>

Garde **ta** numérotation : le script lit les identifiants de la première colonne de ton `RISQUES.md` (les lignes laissées vides sont ignorées). Ajoute à la suite les risques Kubernetes que tu avais rangés dans sa section « Risques qui relèvent de Kubernetes ». Si tu n'avais pas de `RISQUES.md`, le script de l'Étape 0 a installé la liste minimale R1 à R10.

</details>

<details>
<summary><strong>💡 Indice : E4 — je n'arrive pas à 12 mesures</strong></summary>

Parcours tes livrables dans l'ordre de la formation : `RISQUES.md` (risques Docker), `POLITIQUE-ANALYSE-IMAGES.md` (seuils de scan, registre), `MODELE-RBAC-NETPOL.md` (rôles d'équipe, flux, admission), `CHAINE-CONTROLE.md` (analyse statique, audit logs, Falco), `PRIORISATION-CVE.md` (correctifs datés), et les FAIL / WARN des audits de l'atelier 14. Pense aussi à ce qui n'a été que constaté : StatefulSet + PVC et sauvegarde de PostgreSQL, image backend reconstruite avec `USER`, démon Docker (`userns-remap`, `live-restore`), journaux d'audit de l'API server.

</details>

<details>
<summary><strong>💡 Indice : E6 et E7 — quelles exceptions, quels KPI ?</strong></summary>

- Exceptions : relis l'atelier 14, exercice 1 (le FAIL etcd, le namespace `audit` en `privileged`) et ce que la phase 1 ne peut pas corriger sur `campus-legacy` (ce qui attend une reconstruction d'image ou une migration). Une exception sans contrôle compensatoire vérifiable est un FAIL ignoré.
- KPI : les indicateurs de `verifier-plan.sh --indicateurs` sont déjà des KPI mesurables ; ajoute ceux des audits programmés (FAIL kube-bench, CVE corrigeables, échecs `trivy config`, WARN Docker Bench).

</details>

### Étape 3 — Appliquer la phase 1 au contexte existant

**Objectif :** appliquer les quick wins de ton plan à `campus-legacy` pour satisfaire les exigences E8 à E14, sans commande fournie.

| N° | Exigence (namespace `campus-legacy`) | Déjà pratiqué à |
| :--- | :--- | :--- |
| E8 | Pod Security Admission au moins **`baseline` en enforce** (et `restricted` en warn/audit) | Atelier 07, exercice 1 ; atelier 12, exercice 2 |
| E9 | **Aucun conteneur ne peut tourner en root** : `runAsNonRoot: true` effectif, UID différent de 0 | Atelier 07, exercice 2 |
| E10 | Chaque pod a un **ServiceAccount dédié**, aucun **token** n'est monté, et aucun ServiceAccount du namespace ne peut lire les Secrets ni créer de pods | Atelier 06, exercice 3 ; atelier 12, exercice 2 |
| E11 | Réseau en **refus par défaut** (Ingress + Egress) : un pod quelconque du namespace ne joint plus le backend, et le backend ne joint plus Internet | Atelier 07, exercice 3 |
| E12 | Toutes les images sont **épinglées par digest** | Atelier 13, exercice 2 |
| E13 | `requests` et `limits` sur chaque conteneur, **ResourceQuota** (au moins 30 Secrets) et **LimitRange** posés | Atelier 12, exercice 2 |
| E14 | Le **service est toujours rendu** : les 3 Deployments sont disponibles et le frontend obtient `UP` du backend | Atelier 13, exercice 2 (mise à jour sans coupure) |

Contraintes :
- pas de reconstruction d'image ni de migration de données (ce sont des mesures de phase 2) ;
- la release reste gérée par **Helm** : pas de `kubectl edit` ou `kubectl patch` sur les Deployments, que la prochaine mise à jour Helm effacerait ;
- l'Ingress de `campus-legacy` reste **désactivé** ;
- l'ordre compte : corrige les workloads **avant** de poser le contrôle qui les bloquerait.

▶️ **À faire :** garde une trace de ce que tu appliques (fichiers et commandes) dans `~/campus-app/securite/module5/legacy/` : c'est la preuve qui accompagne ta Phase 1.

<details>
<summary><strong>💡 Indice : E9 et E10 — le chart d'origine ne sait pas poser de <code>securityContext</code></strong></summary>

Les templates d'origine n'ont ni `securityContext` ni `serviceAccountName`. Ton chart de travail `~/campus-app/campus-chart` (installé à l'Étape 0) a des templates **paramétrables** (atelier 12) et des surcouches déjà validées sur `campus` (`values-securise.yaml`, `values-digests.yaml`) : une mise à jour de la release `campus-legacy` à partir de ce chart, avec une petite surcouche propre à `campus-legacy` (Ingress, réplicas), réutilise ce travail. Les ServiceAccounts nommés dans `values-securise.yaml` doivent exister dans `campus-legacy` : regarde dans quel namespace `~/campus-app/securite/serviceaccounts.yaml` les crée.

</details>

<details>
<summary><strong>💡 Indice : E10 reste KO alors que les pods ont un ServiceAccount dédié</strong></summary>

Le script teste **tous** les ServiceAccounts du namespace, y compris `default`, avec `kubectl auth can-i … --as=system:serviceaccount:campus-legacy:<nom>`. Un droit hérité ne disparaît pas parce que plus aucun pod n'utilise le compte : retrouve qui le donne (atelier 06, exercice 3) et pose-toi la question de l'**automontage** du token sur le compte `default`.

</details>

<details>
<summary><strong>💡 Indice : E11 et E13 — réutiliser les manifests du namespace <code>campus</code></strong></summary>

`~/campus-app/securite/netpol-campus.yaml` (atelier 07) et `~/campus-app/securite/module5/namespace-campus.yaml` (atelier 12) sont écrits pour le namespace `campus`. Copie-les dans `securite/module5/legacy/` et adapte le champ `namespace:` avant de les appliquer ; relis aussi les sélecteurs (`podSelector`, `namespaceSelector`) pour vérifier qu'ils ont encore un sens dans `campus-legacy`.

</details>

<details>
<summary><strong>💡 Indice : E14 est KO après la mise à jour</strong></summary>

- Un Deployment indisponible : `kubectl get pods -n campus-legacy` puis `kubectl describe` du pod en échec. Un `exceeded quota` signale un quota posé trop serré ; un `violates PodSecurity` signale un niveau PSA posé trop tôt.
- Le backend répond mais pas le frontend, ou inversement : PostgreSQL vient de repartir sur un `emptyDir` vierge (atelier 07) ; relance le backend pour qu'il se reconnecte et recrée ses données, puis vérifie les NetworkPolicies des trois flux métier.

</details>

### Étape 4 — Prouver la phase 1 par l'auto-évaluation et compléter le plan

**Objectif :** obtenir 14 `OK`, comparer avant et après, et reporter les mesures dans le plan.

**Windows (PowerShell)**

```powershell
# Auto-évaluation : 14 exigences OK / KO, puis indicateurs avant / maintenant
.\scripts\verifier-plan.ps1
```

**Linux / macOS (Bash)**

```bash
# Auto-évaluation : 14 exigences OK / KO, puis indicateurs avant / maintenant
bash scripts/verifier-plan.sh
```

> Résultat attendu : `14 OK, 0 KO` et `Tous les voyants sont au vert` ; le tableau final compare chaque indicateur à sa valeur de départ (`securite/module5/legacy-avant.txt`) : 3 → 0 pour les pods root, les tokens montés et les images par tag, 1 → 0 pour les ServiceAccounts à droits, `aucun` → `baseline` pour PSA.

▶️ **À faire :** reporte les valeurs « Maintenant » dans la colonne « Après phase 1 » des sections 1 et 5.2, passe le statut des mesures appliquées à « fait » (section 0 et Phase 1), puis relance le script jusqu'à ce qu'E1 à E7 restent au vert. Pour contrôler uniquement le livrable : l'option `--plan-seulement` du script.

> **⭐ 🕵️ Enquête** — parmi les 14 exigences, lesquelles prouvent un **état** (une configuration lue dans l'API) et lesquelles prouvent un **comportement** (un test réel) ? Pourquoi les secondes sont-elles indispensables pour un quick win réseau ?
>
> **⭐ ⚖️ Tu tranches** — ta phase 1 laisse le mot de passe PostgreSQL lisible par le backend et la base sur `emptyDir`. Comment l'as-tu traité dans le plan ? Justifie.
> A) Mesure de phase 2 · B) exception · C) les deux
>
> **💥 Et si… plus personne ne regardait le rapport kube-bench du lundi ?** Quel KPI de ta feuille de route se dégraderait le premier ? Comment le rendrais-tu visible sans dépendre d'une personne ?

---

## Exercice 2 — Faire relire son plan en binôme

> **Ce que tu vas comprendre :** un script vérifie qu'un plan est complet ; seul un relecteur vérifie qu'il est exécutable par quelqu'un d'autre que son auteur.

### Étape 1 — Relire le plan d'un·e autre stagiaire

**Objectif :** vérifier ce que l'auto-évaluation ne voit pas.

▶️ **À faire :** échange ton `PLAN-DURCISSEMENT.md` avec un·e autre stagiaire (ou relis-le à froid) et réponds par oui ou non :

1. Une mesure bloquante (PSA `restricted` en enforce, Gatekeeper `deny`, scan `--exit-code 1`) arrive-t-elle avant la correction des workloads qu'elle bloquerait ?
2. Chaque vérification peut-elle être exécutée telle quelle, par quelqu'un qui n'a pas suivi la formation ?
3. Une mesure de Phase 1 demande-t-elle en réalité une reconstruction d'image ou une migration ?
4. La mise à jour de PostgreSQL est-elle rendue possible **sans perte de données** avant d'être planifiée régulièrement ?
5. Les cibles des KPI sont-elles atteignables à l'horizon de la cible de maturité ?

▶️ **À faire :** corrige ton plan d'après la relecture, puis relance l'option `--plan-seulement` du script.

> **⭐ 🕵️ Enquête** — relis ton plan corrigé.
> 1. Dans quelle phase as-tu placé le passage de `campus-legacy` en PSA `restricted` **enforce** ? Qu'est-ce qui pourrait encore le faire échouer ?
> 2. Quelle remarque de ton binôme a le plus changé ton plan, et pourquoi ne l'avais-tu pas vue seul·e ?

---

## Ce qui vient de se passer

Tu as audité un contexte hérité avec des chiffres, rattaché chaque risque du premier jour à une mesure, ordonné ces mesures en trois phases, et appliqué la première sans couper le service. Le plan relie maintenant la liste de risques du Module 1, la politique d'images du Module 2, le modèle RBAC et réseau du Module 3, la chaîne de contrôle du Module 4 et les audits programmés du Module 5 : c'est la feuille de route qui dira, dans six mois, si campus-app est réellement mieux protégé.

## Pour aller plus loin (hors programme)

- **Nœuds dédiés aux données :** un taint sur un worker réservé à PostgreSQL ; un pod web compromis ne partage plus le noyau de la base.
- **Trivy Operator :** scans de vulnérabilités et de configuration en continu dans le cluster.
- **Descheduler :** rééquilibre automatiquement les pods après un `uncordon`.
- **Velero :** sauvegarde et restauration testées, prérequis d'une mise à jour sereine de PostgreSQL.
- **Cosign et SBOM :** vérifier à l'admission que l'image épinglée vient bien de ta chaîne de build.

## Points clés

- Un plan crédible part des risques prouvés, est ordonné (quick wins, moyen terme, continu), corrige les workloads avant d'imposer des contrôles bloquants, et rattache chaque mesure à une vérification et à un KPI.
- Un quick win n'est terminé que s'il est appliqué sur l'existant, sans couper le service, et prouvé par une mesure avant / après.
- Une exception n'est pas un FAIL ignoré : elle a une raison, un contrôle compensatoire vérifiable, un responsable et une date de revue.
- Un script prouve qu'un plan est complet ; une relecture prouve qu'il est exécutable par quelqu'un d'autre.

## Questions de réflexion

1. Après tes corrections, l'attaquant du backend peut encore lire le mot de passe PostgreSQL et joindre la base. Quelles mesures réduiraient cet impact, et dans quel ordre ?
2. La NetworkPolicy du frontend n'accepte le port 8080 que depuis Traefik. Pourquoi `campus_pf` fonctionne-t-il quand même ? Comment as-tu traité la sonde de maintenance de l'atelier 13 ?
3. Une CVE critique sans correctif est publiée pour l'image de base du backend. Que fais-tu dans les 24 heures, puis dans les 30 jours ?
4. kube-bench affiche un score correct, mais l'équipe applicative déploie chaque semaine de nouveaux charts. Quels KPI détecteraient une dégradation que le benchmark CIS ne voit pas ?

## 🧠 Quiz de fin de module 5

1. À l'atelier 12, l'attaquant demande 30 pods dans `campus` et une dizaine seulement démarrent. Quel objet a posé ce plafond ?
   A) le PodDisruptionBudget · B) la NetworkPolicy `default-deny-all` · C) le ResourceQuota `campus-quota`
2. Après durcissement, `rayon_impact apres` montre encore `campus-postgres:5432 OUVERT` et `1` mot de passe en variable. Comment le qualifies-tu ?
   A) un échec des NetworkPolicies, à corriger tout de suite · B) le risque résiduel : un flux métier légitime, à nommer et à traiter dans le plan · C) un faux positif du script
3. À l'atelier 13, le backend est mis à jour vers une image qui n'existe pas. Comment reviens-tu en arrière ?
   A) `helm rollback campus -n campus` : avec l'outil qui a déployé · B) `kubectl rollout undo deployment/campus-backend -n campus` · C) `kubectl delete pod` sur le pod en `ImagePullBackOff`
4. Pourquoi as-tu drainé le worker qui n'héberge **pas** PostgreSQL ?
   A) le PDB de PostgreSQL interdit tout drain de son nœud · B) PostgreSQL garde sa base dans un `emptyDir` : l'évincer effacerait les données · C) `kubectl drain` refuse les nœuds qui hébergent une base
5. kube-bench signale `1.1.12` (propriété `etcd:etcd` du répertoire etcd) en FAIL sur ton cluster kubeadm. Quel traitement as-tu retenu ?
   A) une exception : raison, contrôle compensatoire (permissions `700` sur `/var/lib/etcd`), responsable et date de revue · B) aucun : kubeadm fait foi, on ignore ce FAIL · C) retirer ce contrôle du CronJob `kube-bench-hebdo`

## Critères de validation

- [ ] `verifier-plan` a affiché `1 OK, 13 KO` avant la phase 1, puis `14 OK, 0 KO` après.
- [ ] Le plan cite le résultat kube-bench et compare au moins 6 indicateurs avant / après phase 1.
- [ ] Les fichiers de la phase 1 sont rangés dans `securite/module5/legacy/`, et `campus-legacy` est toujours gérée par Helm (`helm history campus-legacy -n campus-legacy`).
- [ ] Le plan a été relu en binôme et corrigé.

## Et après ?

C'est le dernier atelier de la formation. Tous tes livrables restent dans `~/campus-app/securite/` (et dans les sauvegardes `~/campus-app.sauvegarde-*`). Ton `PLAN-DURCISSEMENT.md` relie la liste de risques du premier jour aux mesures, aux vérifications et aux KPI qui diront, dans six mois, si campus-app est réellement mieux protégé. Rejoue `verifier-plan` à chaque revue mensuelle.

<details>
<summary><strong>Nettoyage de fin de formation</strong></summary>

**Windows (PowerShell)**

```powershell
# Supprimer les releases et les namespaces des ateliers 12 à 14 et du fil rouge
helm uninstall campus -n campus
helm uninstall campus-legacy -n campus-legacy
kubectl delete namespace campus campus-legacy autre-equipe audit --ignore-not-found
# Supprimer le conteneur et l'image Docker Bench du poste
docker rm -f campus-pg-audit
docker rmi formation/docker-bench-security:1.6.0
# Aucun nœud ne doit rester en SchedulingDisabled
kubectl get nodes
```

**Linux / macOS (Bash)**

```bash
# Supprimer les releases et les namespaces des ateliers 12 à 14 et du fil rouge
helm uninstall campus -n campus
helm uninstall campus-legacy -n campus-legacy
kubectl delete namespace campus campus-legacy autre-equipe audit --ignore-not-found
# Supprimer le conteneur et l'image Docker Bench du poste
docker rm -f campus-pg-audit
docker rmi formation/docker-bench-security:1.6.0
# Aucun nœud ne doit rester en SchedulingDisabled
kubectl get nodes
```

Conserve `~/campus-app` : ce sont tes livrables. L'option `--profiling=false` posée sur le control plane est un durcissement : laisse-la en place (sauvegardes d'origine dans `/root/*.avant-atelier14` sur `k8s-control`). Pense enfin à **arrêter le Learner Lab** (atelier 00).

</details>
