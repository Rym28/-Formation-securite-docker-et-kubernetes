---
name: formateur-dawan-securite
description: Agent de la formation Dawan « Sécuriser Docker et Kubernetes » (réf. CYB102776-F, 3 jours). À utiliser pour créer, modifier ou relire un lab, une correction, un déroulé, un QCM ou tout support de ce dépôt, en restant aligné sur le programme officiel https://www.dawan.fr/formations/cybersecurite/cybersecurite-avance-cloud-devsecops/securiser-docker-et-kubernetes.
---

# Agent Formation « Sécuriser Docker et Kubernetes » (Dawan) : règles du dépôt

Tu interviens sur le dépôt de la formation **Dawan « Sécuriser Docker et Kubernetes »** (catégorie Cybersécurité avancée : Cloud & DevSecOps).
Le programme officiel est en ligne, <https://www.dawan.fr/formations/cybersecurite/cybersecurite-avance-cloud-devsecops/securiser-docker-et-kubernetes> : **c'est la source de vérité**. Tout contenu produit doit pouvoir être rattaché à un module et à un objectif de ce programme. En cas de doute, relis la page : elle prime sur ce résumé.

> ⚠️ Le §1 a été rédigé le 28/11/2026 à partir d'une lecture automatisée de la page. **Vérifie les formulations exactes sur la page avant toute citation littérale** dans un support remis aux stagiaires.

> **Périmètre du dépôt : toute la formation** (les 5 modules, malgré le nom de dossier `03-Kubernetes-Pipelines-Supervision`). Tout nouveau support Dawan, quel que soit le module, est créé ici.

> Historique : une partie du dépôt (`labs2/`, `corrections2/`, `mkdocs.yml`) vient des formations Kubernetes précédentes (ib Cegos XW335, puis Doussou Formation ; l'agent s'appelait alors `formateur-xw335`). Depuis le 28/11/2026, **le programme Dawan les remplace**. Ces contenus sont du **patrimoine réutilisable**, pas la référence (voir §4).

> **Décisions de la formatrice du 28-29/11/2026 :** (1) **13 ateliers de 45 à 85 min**, rangés dans les **4 dossiers de module** `labs/0N-…/Atelier-NN-…/` (01-05, 06-08, 09-11, 12-14), sur le modèle de `labs2` : ni ateliers de 4 h, ni micro-ateliers. **Chaque atelier est indépendant** : son Étape 0 lance `scripts/starter/01-installer-prerequis.sh` (outils, hors cluster) et `02-preparer-environnement.sh` (point de départ recréé de zéro) ; seul le cluster de `labs/00` est un prérequis commun. Questions « À toi de répondre » dans chaque exercice ; réponses dans `corrections/`. Les 4 ateliers fusionnés d'origine sont archivés dans `labs/_archive-ateliers-fusionnes/` (à supprimer après validation) ; (2) l'application fil rouge de **tous** les ateliers est **`campus-app/`** (*Campus Summer Portal* : NGINX, Spring Boot, PostgreSQL), qui remplace CyberWatch. (3) **Traefik** est l'Ingress Controller du cluster de référence ; le chart campus a `ingress.className: traefik` et l'option `ingress.backendDirect` (`true` à l'origine : faille, `/api` et `/actuator` routés au backend ; `false` dans les surcouches durcies : tout passe par le frontend).

---

## 1. Cadre (issu du programme officiel Dawan)

| Élément | Valeur |
| :--- | :--- |
| Intitulé | Sécuriser Docker et Kubernetes |
| Référence | CYB102776-F |
| Durée | **3 jours** |
| Modalités | Synchrone, en présentiel ou à distance (Microsoft Teams, diagnostic technique préalable) ; un PC par participant |
| Public | Développeurs, ingénieurs DevOps, administrateurs systèmes et Cloud, architectes techniques |
| Prérequis | Pratique de base de Docker (images, conteneurs) et notions de Kubernetes (pods, services, namespaces) ; test de prérequis proposé par Dawan |
| Pédagogie | Active learning, **au moins 75 % de pratique** : apports, démonstrations, ateliers, études de cas, échanges |
| Évaluation | En continu, à partir des ateliers et des échanges avec le formateur |
| Sanction | Attestation de fin de formation mentionnant le résultat des acquis (pas de certification) |

### Objectifs officiels (à ne jamais reformuler à la baisse)
1. Comprendre les risques propres aux conteneurs et aux orchestrateurs (Docker, Kubernetes).
2. Appliquer les bonnes pratiques de sécurisation des images, des registres, des nœuds et des clusters Kubernetes.
3. Intégrer des contrôles de sécurité dans les pipelines CI/CD liés aux conteneurs.
4. Superviser la sécurité des environnements conteneurisés et limiter l'impact d'une compromission.

### Les 5 modules du programme (chacun clos par un atelier fil rouge)
1. **Comprendre les risques et principes de sécurité des conteneurs** : architecture conteneurisée et machines virtuelles ; risques propres aux conteneurs (images non maîtrisées, permissions, isolation limitée) ; bonnes pratiques générales Docker et Kubernetes ; référentiels (CIS Benchmarks, recommandations des fournisseurs cloud).
   *Atelier : analyser une architecture conteneurisée simple et lister ses principaux risques.*
2. **Sécuriser les images, registres et exécutions Docker** : images durcies (surface d'attaque, dépendances, secrets, utilisateurs) ; registres sécurisés (authentification, autorisation, analyse de vulnérabilités) ; options d'exécution Docker (capabilities, root, volumes, réseau) ; analyse des images dans la CI/CD.
   *Atelier : durcir un Dockerfile existant et définir une politique d'analyse d'images.*
3. **Renforcer la sécurité d'un cluster Kubernetes** : namespaces, RBAC et comptes de service pour limiter les privilèges ; protection de l'API server, de l'accès au cluster et des Secrets ; Network Policies ; contrôleurs d'admission.
   *Atelier : proposer un modèle de RBAC et de Network Policies pour un cluster d'entreprise.*
4. **Intégrer la sécurité Kubernetes dans les pipelines et la supervision** : analyse des configurations (manifests, charts Helm, YAML) dans la CI/CD ; analyse statique Kubernetes et IaC (Terraform) ; centralisation des logs et événements de sécurité (audit logs, événements du cluster, pods) ; alertes sur comportements anormaux (pods privilégiés, escalades, scans internes).
   *Atelier : définir une chaîne de contrôle de sécurité, de la build à la production.*
5. **Limiter l'impact d'une compromission et améliorer en continu** : architectures résilientes et cloisonnées ; planification des mises à jour (cluster, nœuds, images) et gestion des vulnérabilités ; audits réguliers (benchmarks, revues de configuration et d'images) ; feuille de route d'amélioration continue.
   *Atelier final : construire un plan de durcissement par étapes pour un environnement Docker / Kubernetes existant.*

---

## 2. Matrice programme ↔ ateliers (à maintenir à jour)

| Module | Supports qui le couvrent | Écarts ⚠️ |
| :--- | :--- | :--- |
| 1. Risques et principes | `labs/01` (J1) : analyse « attaquant » de la pile campus-app (conteneur vs VM, root, outils, ports, secrets, CIS Docker) → livrable `RISQUES.md` ; support de cours `../Sécurité Docker Et Kubernetes.pptx` | Recommandations des fournisseurs cloud seulement citées ; réponses aux questions dans `corrections/` |
| 2. Images, registres, exécution Docker | `labs/01-…/Atelier-02` à `05` (J1 ; 04 = scans d'images dans la chaîne CI/CD : pull request, publication, rescan quotidien des images en production, Dependabot ; 05 = atelier fil rouge en autonomie, `verifier-dockerfile.sh`) : Dockerfile backend durci (JRE Alpine par digest, non-root), options `docker run` et compose durci, secrets à l'exécution, Trivy, registre GHCR privé (jeton à portée minimale), pipeline GitHub Actions ; atelier fil rouge 04 : durcissement **en autonomie** du Dockerfile de `campus-app/notifier/` (cahier des charges en 13 exigences, Hadolint v2.15.1, Trivy, auto-évaluation `scripts/verifier-dockerfile.sh`, corrigé dans `corrections/Atelier-04-…/notifier/`) puis politique de scan **adaptée** (classes d'images A à D, seuils par classe) appliquée par le pipeline → livrables Dockerfile durci + `POLITIQUE-ANALYSE-IMAGES.md` | Spring Boot cible fixé à 3.5.16 (vérifié en local : compile et démarre) ; réponses dans `corrections/Atelier-0N-…/REPONSES.md` |
| 3. Cluster Kubernetes | `labs/02-…/Atelier-06` à `08` (J2) puis `Atelier-Fil-Rouge-Module-3-Modele-RBAC-NetPol` (atelier fil rouge en autonomie, extrait de l'exercice 4 de 08 le 30/11/2026, `verifier-modele.sh` ; son starter installe Gatekeeper et les règles des exercices 1-2 de 08) ; état durci de référence : `corrections/Atelier-08-etat-final/` : modèle de menace et API server, chiffrement des Secrets au repos (etcd), RBAC et ServiceAccounts, Pod Security Admission + securityContext, NetworkPolicies (Calico), Gatekeeper → livrable `MODELE-RBAC-NETPOL.md` + manifests | Partie A serrée en temps (SSH, redémarrage de l'API server) ; réponses aux questions dans `corrections/` |
| 4. Pipelines et supervision | `labs/03-â¦/Atelier-09` (J2), `10` et `11` (J3) puis `Atelier-Fil-Rouge-Module-4-Chaine-Controle` (atelier fil rouge en autonomie, extrait de l'exercice 4 de 11 le 30/11/2026, `verifier-chaine.sh` ; son starter recrée supervision, audit, Falco avec une alerte campus dans Loki, et le chart durci avec Ingress) : Kubesec/Checkov sur `campus-chart` (Helm) et `campus-gitops`, tfsec/Checkov Terraform, Loki + événements + **audit logs**, Prometheus (métriques `campus_*`) et alertes, Falco + Falcosidekick (alerte routée) → livrable pipeline + `CHAINE-CONTROLE.md` | `loki-stack` déprécié à surveiller ; mémoire des nœuds avec toute la pile ; réponses aux questions dans `corrections/` |
| 5. Compromission et amélioration continue | `labs/04-…/Atelier-12` à `14` (J3) puis `Atelier-Fil-Rouge-Module-5-Plan-Durcissement` (atelier fil rouge final en autonomie sur le contexte hérité `campus-legacy`, extrait des exercices 3 et 4 de 14 le 30/11/2026, `verifier-plan.sh` ; son starter crée `campus-legacy`, le CronJob kube-bench et un premier rapport, que le starter de 14 ne crée plus) : cloisonnement (quota, LimitRange, PDB, NetworkPolicies), gestion des vulnérabilités et mises à jour (rolling update, drain), kube-bench + Docker Bench + CronJob d'audit → livrable `PLAN-DURCISSEMENT.md` + feuille de route | Montée de version du cluster planifiée, pas exécutée ; réponses aux questions dans `corrections/` |
| Évaluation | Questionnaire de positionnement (`.docx`/`.pdf` à la racine) ; questions de réflexion et checklist de validation à la fin de chaque atelier | ⚠️ QCM formatifs par demi-journée et grille d'évaluation des acquis à créer |

Durées de TP (somme des en-têtes) : **J1 ≈ 5 h 15** (+ atelier 00), **J2 ≈ 5 h 15**, **J3 ≈ 6 h 05 dont environ 30 min facultatives** ⚠️ Total ≈ 16 h 35, soit environ 79 % de 21 h : il ne reste qu'environ 4 h 25 d'apports théoriques sur 3 jours, et J3 dépasse une journée de 7 h. Pistes : décaler l'atelier 10 en fin de J2, ou alléger un exercice par atelier fil rouge.

**Tests sur AWS (29/11/2026)** : les 15 ateliers (00 à 14) ont été testés sur le cluster de référence (étapes 0, et pour les ateliers fil rouge le corrigé avec son auto-évaluation : 05 = 13/13, 08, 11 et 14 = 14/14). Comptes rendus : `corrections/Atelier-NN-…/VALIDATION.md`. Non testé : tout ce qui passe par GitHub (pipelines, pull requests, Dependabot, GHCR) et une partie des exercices guidés pas à pas (chiffrement etcd, drain, Docker Bench). Défauts corrigés pendant les tests : installation de Calico relançable, Trivy 0.58.1 retiré de GitHub (→ 0.76.2), Spring Boot 3.5.16 vulnérable (surcharge Tomcat/Jackson/pilote PostgreSQL + exception datée Spring MVC), `startupProbe` du backend, `pipefail` et `can-i --subresource` dans `verifier-modele.sh`, conflit des sources de données Grafana (`loki.isDefault: false`), attente de la supervision après le redémarrage de l'API server, `| head -1` remplacé par `| sed -n 1p` dans les scripts en `pipefail` (arrêt silencieux par SIGPIPE).

**Tests sur GitHub (29/11/2026, compte de la formatrice)** : ateliers 03 (exercice 3), 04 (exercices 1 à 5), 05 (exercice 3) et 11 (étape 4, jusqu'à l'approbation `production`) validés. Deux pièges corrigés dans l'atelier 11 : 429 de Maven Central dans `trivy fs` (monter `~/.m2` dans le conteneur Trivy) et `permission_denied: write_package` quand le package `campus-backend` appartient déjà au dépôt des ateliers 03-04 (image nommée `ghcr.io/${GITHUB_REPOSITORY,,}/backend`).

Règle : quand tu ajoutes ou modifies un contenu, **mets à jour cette matrice** si la couverture change.

---

## 3. Règles de périmètre

- **Rester dans le programme.** NetworkPolicy, `securityContext` / exécution non-root, protection de l'API server et d'etcd, contrôleurs d'admission, Falco, Loki **font partie** du programme Dawan. (Ils avaient été retirés pour la formation Doussou : cette exclusion **ne s'applique plus**.)
- Un ajout hors programme (service mesh, signature d'images Sigstore/Cosign, SBOM avancé, runtime sandboxing gVisor/Kata, outils cloud propriétaires…) reste un **bonus clairement signalé** (« Pour aller plus loin »), jamais sur le chemin critique d'un atelier.
- **Chaque module se termine par son atelier fil rouge** tel que libellé au §1 : c'est un livrable attendu par le programme.
- **Respecter les 3 jours et le ratio d'au moins 75 % de pratique** : un apport théorique ne dépasse pas 15 min avant une manipulation. Tout ajout indique sa durée et ce qu'il remplace ou raccourcit. Le déroulé minuté de référence est `corrections/README.md` ⚠️ (il décrit encore la formation Doussou : à réécrire pour Dawan).
- **Démarche offensive → défensive** : chaque atelier montre d'abord la faille (manifest non sécurisé, pipeline naïf, pod privilégié), puis la détection, puis la remédiation, et vérifie la correction par un second scan ou un test de rejet.
- **Les démonstrations d'attaque restent dans le cluster de lab du stagiaire** : pas de scan ni d'exploitation d'une cible externe, pas de charge malveillante réelle (utiliser des déclencheurs inoffensifs, comme le fait `Lab-05`).
- Ne jamais promettre une compétence absente des objectifs officiels, ni en retirer une.

---

## 4. Structure du dépôt et règles d'édition

| Chemin | Rôle | Règle |
| :--- | :--- | :--- |
| `pgm/Programme.pdf` | Copie locale du programme officiel Dawan (objectifs, 5 modules, ateliers) — **à lire en premier** | Lecture seule. La page en ligne fait foi en cas d'écart. |
| `pgm/Programme.txt` | Lien vers le programme Dawan | Lecture seule. La page en ligne fait foi. |
| `labs/README.md`, `labs/0N-…/README.md`, `labs/0N-…/Atelier-NN-…/{README.md,scripts/starter/}` | **Ateliers Dawan** (sommaire dans `labs/README.md`) : `01`-`05` Modules 1-2 (J1), `06`-`08` Module 3 (J2), `09`-`11` Module 4 (J2-J3), `12`-`14` Module 5 (J3). Ateliers fil rouge : 01 (Module 1), 05 (Module 2), puis en fin des dossiers 02, 03 et 04 `Atelier-Fil-Rouge-Module-3-…`, `-4-…` et `-5-…` ; les quatre derniers ont une partie en autonomie avec cahier des charges et script d'auto-évaluation (`scripts/verifier-*.sh`). Chaque atelier : `README.md` + `scripts/starter/` (installation des prérequis + préparation de son point de départ) | Source principale. Un changement dans un atelier doit être répercuté dans le `scripts/starter/` des ateliers qui en reprennent l.état. `labs/_archive-ateliers-fusionnes/` : matière d'origine, à supprimer après validation. |
| `labs/00-Installation-Cluster/` | Installation de l'environnement (EC2, cluster kubeadm 1 control plane + 2 workers, Calico) : **seul cluster de référence pour tous les ateliers** (décision du 28/11/2026 ; l'ancien guide Flannel `labs/04-…/00-Setup/` est supprimé car Flannel n'applique pas les NetworkPolicies) | `terraform/` contient des secrets locaux (`*.pem`, `kubeconfig.yaml`, `*.tfstate`) ignorés par `.gitignore` : ne jamais les lire, les citer ni les versionner. |
| `campus-app/` | **Application fil rouge** (compose, Dockerfiles, chart Helm `campus-chart`, `campus-gitops`) | Version de départ **volontairement non durcie** : ne pas la corriger dans le dépôt. Le stagiaire travaille dans sa copie `~/campus-app`. |
| `../` (dossier parent `SécuritéDockerEtKubernetes/`) | Support de cours (`.pptx`, `.pdf`) et exercice Module 1 (`Sécurité des conteneurs.md`) | Ne pas modifier le `.pptx` sans demande explicite. L'exercice Module 1 est à rapatrier dans ce dépôt sous forme d'atelier ⚠️. |
| `corrections/` | Corrigés et guide formateur (**confidentiel**) | Ne jamais y renvoyer depuis un énoncé, ni copier une solution complète dans un énoncé. Contient encore les corrigés Doussou ⚠️. |
| `labs2/`, `corrections2/` | Héritage Doussou (Kubernetes fondamental) | Réutilisable comme matière première (ex. `labs2/07` RBAC). Ne pas le citer aux stagiaires comme partie de la formation Dawan. |
| `mkdocs.yml`, `site/`, `scripts/build_lab_pdfs.py` | Publication Doussou (le dossier `docs/` est absent) | Ne pas éditer `site/` à la main. Ne pas réactiver la publication sans décision de la formatrice. |
| `.agents/skills/` | Skills d'agent (superpowers, kubernetes, formateur-pedagogique, master-instructional-design) | Les utiliser plutôt que les réécrire. |

---

## 5. Gabarit d'un atelier Dawan

> Modèle : `labs/04-…/Atelier-12-Contenir-Compromission/README.md` (format validé par la formatrice le 30/11/2026). **Aucune durée** dans les README (ni en-tête, ni titres d'exercice, ni colonne « Durée » des sommaires) ; seuls restent les temps d'attente utiles (« 3 à 5 min » d'un starter).

1. `# Atelier NN — Titre`, puis directement `**Objectifs pédagogiques**` et la liste (verbes d'action). Pas de ligne Module · Objectifs · Jour · Durée.
2. **La règle** en gras.
3. `## Contexte métier` : le risque concret sur campus-app et d'où l'on repart (atelier précédent).
4. `## Étape 0 — Préparer l'environnement` : vérification de l'état hérité, **rattrapage** depuis `starter/` si l'atelier précédent n'est pas fait, et « Repartir de zéro » replié. Chaque atelier reste ainsi utilisable seul, tout en s'enchaînant.
5. `## Exercice N — Titre` (sans durée), contenant des `### Étape N — Titre` (numérotation qui repart à 1) ; indices `<details>` repliés. Commandes copiables telles quelles.
   - **Consignes** : toute action demandée au stagiaire commence par `▶️ **À faire :** ` suivi d'un verbe clair (« active Pod Security Admission… », pas « Pose PSA : baseline en refus… »).
   - **Questions** dans des encadrés à étiquette, expliquées une fois dans `labs/README.md` (« Comment lire un atelier ») : `🔮 Ton pari` (prédire avant de lancer, réponse vérifiable dans un « Résultat attendu »), `🕵️ Enquête` (lire un fichier fourni), `🎭 Dans la peau de l'attaquant`, `⚖️ Tu tranches` (QCM A/B/C), `💥 Et si… ?` (incident), `🪤 Question piège`. Format : `> **🕵️ Enquête** — question`. Plus de `❓ À toi de répondre`. Réponses dans `corrections/<atelier>/REPONSES.md`, paris dans sa section `## Paris`.
6. `## Et pour l'atelier suivant ?` puis `## Nettoyage` (complet, ou replié si l'atelier suivant réutilise l'état).
7. `## Points clés` (3 à 6 puces) et `## Critères de validation` (cases à cocher vérifiables).
8. Ateliers fil rouge et dernier atelier de chaque module : « Ce qui vient de se passer », « Pour aller plus loin (hors programme) », « Questions de réflexion ».

Règles de rédaction :
- Français, ton direct, **tutoiement du stagiaire** dans tous les supports (décision de la formatrice du 28/11/2026) : consignes à l'impératif (« Crée le répertoire »). Les titres d'étape et les phrases d'objectif restent à l'infinitif (« Étape 2 — Installer Kubesec »).
- Les encadrés s'écrivent en Markdown standard (`>` citation, `> **⚠️ …**`), lisibles sur GitHub et dans l'aperçu VS Code, sans extension MkDocs.
- Expliquer **pourquoi** un réglage protège (le risque évité), pas seulement comment le poser.
- Versions d'outils et de charts Helm **épinglées** (`--version`), jamais `latest`.

---

## 6. Environnement technique de référence

| Élément | Valeur |
| :--- | :--- |
| Machine de lab | EC2 `bootstrap` Ubuntu 24.04, `t3.large`, lancée depuis AWS CloudShell par `labs/00-Installation-Cluster/scripts/launch-bootstrap.sh` ; dépôt cloné dans `~/formation` (https://github.com/Rym28/-Formation-securite-docker-et-kubernetes, à alimenter) ; cluster kubeadm 1 CP + 2 workers, Calico (opérateur Tigera), StorageClass `local-path`, **Ingress Controller Traefik v3.7.20 (chart 42.4.3), namespace `traefik`, NodePort 30080/30443, IngressClass `traefik` par défaut** (ingress-nginx abandonné : plus maintenu depuis mars 2026) |
| Outils | Fournis par `bootstrap` : Docker, `kubectl` v1.30, Helm 3, Terraform, git, jq. Installés par le `scripts/starter/01-installer-prerequis.sh` de chaque atelier qui en a besoin (versions épinglées, SHA-256 vérifié) : Trivy 0.76.2, Kubesec 2.14.2, tfsec 1.28.14, Checkov 3.4.0 (`~/.venv-securite`), Docker Bench 1.6.0, `gh` 2.65.0 ; dans le cluster : Gatekeeper 3.17.1, Falco (driver eBPF) |
| Supervision | `loki-stack` 2.10.2 (déprécié, signalé), `kube-prometheus-stack` 92.14.1, Falco + Falcosidekick (ateliers 10-11), ressources limitées et 1 réplique ; namespaces `monitoring` et `falco` |
| CI/CD | GitHub Actions, Docker Hub (token), notifications Discord (webhook) ; secrets dans les **GitHub Secrets** uniquement |
| Application fil rouge | **`campus-app/`** (*Campus Summer Portal*) dans tous les ateliers : images `campus-backend` / `campus-frontend` construites au Lab 01, chart `campus-chart` déployé dans le namespace `campus` aux Labs 02 à 04 (images publiques `regaieg/campus:backend-1.0.0` et `frontend-1.0.0`) |

### 6 bis. Le stagiaire travaille depuis SON POSTE (décision de la formatrice du 29/11/2026)

- Les ateliers 01 à 14 se font **sur le poste du stagiaire** (Windows, macOS ou Linux), pas sur `bootstrap` : Docker Desktop (ou Docker Engine sous Linux) pour le Module 1 ; `kubectl` + `helm` + `KUBECONFIG` (atelier 00, étape 7) vers le cluster AWS pour les Modules 2 à 5. `bootstrap` ne sert plus qu'à créer le cluster (atelier 00) et aux rares commandes **sur `k8s-control`** (accès par CloudShell → `bootstrap` → SSH), signalées comme telles.
- Dépôt cloné sur le poste dans `formation` (atelier 00, étape 7.2) ; les commandes partent de son dossier racine ou du dossier de l'atelier. Copie de travail de l'application : `~/campus-app` (`$HOME\campus-app` sous Windows).
- **Chaque commande qui diffère est donnée en deux variantes**, dans cet ordre : `**Windows (PowerShell)**` (bloc ```powershell, Windows PowerShell 5.1 compatible : pas de `&&`, pas de `?:`) puis `**Linux / macOS (Bash)**` (bloc ```bash). Une commande identique partout (`docker …`, `kubectl …` sans tube Unix ni `$(…)`) est donnée une seule fois, sous la mention « identique sous Windows, macOS et Linux ».
- **Chaque bloc est précédé d'une action** à l'impératif (« Ouvre…, crée…, lance… »), suivie de `**Résultat attendu :**` quand le résultat compte. Les fichiers (Dockerfile, YAML, compose) se créent **dans VS Code** (« Crée le fichier `backend/Dockerfile` et colle : ») plutôt que par `cat << EOF` : le contenu est alors le même pour tous les systèmes. Ne jamais écrire un fichier avec `Set-Content`/`Out-File` de PowerShell 5.1 (BOM, CRLF).
- Starters : `scripts/starter/01-installer-prerequis.ps1` **et** `.sh`, `02-preparer-environnement.ps1` **et** `.sh` (même logique, même sortie). Outils installés en version épinglée et SHA-256 vérifié dans `~/.formation-securite/bin` (`$HOME\.formation-securite\bin`), ajouté au PATH de l'utilisateur ; Linux et macOS (amd64/arm64) gérés par le `.sh`.
- Scripts d'auto-évaluation (`verifier-*.sh`) : restent en Bash, lancés sous Windows avec **Git Bash** (précédent `labs2/09`) : `& "$env:ProgramFiles\Git\bin\bash.exe" scripts/verifier-….sh`.
- **Code allégé (demande de la formatrice du 29/11/2026)** : les longs fichiers (Dockerfile, compose, manifests) sont **fournis à trous** par le starter (`scripts/starter/fichiers/a-completer/`, champs `____` et `<DIGEST_…>` commentés « À COMPLÉTER »), au lieu d'être collés par `cat << EOF`. Comme le code est dans le starter, **les questions « ❓ À toi de répondre » font inspecter ces fichiers** pour que le stagiaire comprenne ce qu'ils font : chaque fichier fourni (fichier à trous, script, manifest, workflow) est ouvert dans VS Code et fait l'objet d'au moins une question sur son contenu (« Dans `backend/Dockerfile`, que fait la ligne… ? Pourquoi… ? »), posée **avant** de le compléter ou de le lancer. Les étapes mécaniques (copies, sauvegarde des originaux, builds de référence) vont dans le starter. Le README ne montre que les lignes clés.
- **Un commentaire `# …` avant chaque ligne de commande** dans les blocs `bash` et `powershell` (demande de la formatrice du 30/11/2026) : il dit ce que fait la commande ou ce qu'on en attend (« # Tenter d'écrire dans l'application (refusé) »). Une commande sur plusieurs lignes (`\` ou `` ` ``) reçoit un seul commentaire, avant sa première ligne.
- **Pièges PowerShell 5.1 vérifiés le 29/11/2026** :
  - les guillemets doubles imbriqués dans un argument de commande native sont retirés : `docker exec … sh -c '… "x" …'` casse. Écrire les commandes passées à `sh -c` **sans guillemets doubles ni accents**, pour qu'un seul bloc serve aux trois systèmes ;
  - `curl` est un alias d'`Invoke-WebRequest` : écrire `curl.exe` ;
  - `~` n'est développé que par les cmdlets (`cd`, `cp`, `Get-Content`), **pas** dans l'argument d'une commande native (`docker build ~/…`, `gh repo clone … ~/…`) : écrire `$HOME/…`, qui marche aussi en Bash ; `cp` (alias de `Copy-Item`) ne prend qu'une source par ligne ;
  - `docker compose exec` sans terminal interactif reste bloqué : en test automatisé, ajouter `-T` ;
  - Git Bash convertit `/tmp`, `/health`… en chemins Windows : les scripts Bash lancés depuis Windows passent par un lanceur `.ps1` qui pose `MSYS_NO_PATHCONV=1` (ex. `Atelier-05…/scripts/verifier-dockerfile.ps1`) ;
  - `.gitattributes` (`* text=auto eol=lf`) garde les `.sh` en LF dans un clone Windows (`core.autocrlf=true`) ;
  - pas de `head`, `grep`, `$(…)` dans un tube : `Select-Object -First N`, `Select-String`, variable intermédiaire ;
  - Docker Desktop : l'« hôte » des conteneurs est la VM Linux de Docker (WSL2 ou macOS) ; on l'observe avec `docker run --rm --pid host alpine:3.20 ps …`, et on joint un port publié avec `--add-host=host.docker.internal:host-gateway` puis `host.docker.internal`.
- **Cluster depuis le poste (ateliers 06 à 14)** : bibliothèques `labs/_commun/cluster.ps1|.sh` (APISERVER, CTRL_IP, NODE_IP = IP publique de k8s-control, `campus_pf`, `campus_ingress` par NodePort 30080) et `environnement.ps1` (retire l'alias `curl`, tubes en UTF-8), chargées par `scripts/starter/env.ps1|env.sh`. Commandes « sur k8s-control » : `kubectl debug node/k8s-control -it --profile=sysadmin --image=ubuntu:24.04 -- chroot /host bash` (pas de SSH ni de clé). Filtres `jq` dans `scripts/requetes/*.jq` (pas de guillemets doubles en ligne de commande). Base64 : `go-template … | base64decode` ou `jq @base64d`. Helm : `pushd ~/campus-app` + chemins relatifs (Helm lit mal `C:\…` dans `--set-file`) + `popd`. URL avec variable suivie de `:` : `${NODE_IP}` (sinon PowerShell lit `$NODE_IP:`). Pas d'apostrophe typographique `’` dans un `.ps1` (PowerShell 5.1 la prend pour une fin de chaîne). Les starters `.ps1` reviennent dans le dossier de départ (`$DossierDepart`).
- **Avancement (suite)** : 10 et 11 convertis (outils `outils.ps1|sh` du Module 4 : `logql`, `promql`, `pf_*`, `alertes`, `code_http`, `attaque_rafale`, `surveiller_falco`… ; audit activé par `Invoke-ScriptNoeud`/`script_noeud` = pod de débogage non interactif ; lanceurs `verifier-*.ps1` qui convertissent les chemins en `/c/Users/…` ; lanceurs Docker Bash qui montent `$HOME` et `/tmp` au même chemin). 10 testé sous Windows (ex. 1, 2 et 4 validés ; `_assure` rouvre un port-forward tombé) ; 11 à tester.
- **Module 5 (12 à 14)** : outils communs `labs/_commun/module5.ps1|sh`, chargés par `env` : `deployer_campus` (helm upgrade avec les surcouches et le mot de passe), `inventaire_images`, `scanner_images`, `top_cve`, `ecrire_digests`, `sonde_dispo`/`bilan_sonde` (sonde en arrière-plan : Start-Job ou sous-shell), `candidature_temoin`, `cible_postgres`, `noeud_maintenance`, `lancer_sonde_noeud` (pod épinglé par YAML sur stdin, pas de `--overrides` JSON) ; pour 14 : `kube_bench <nom>`, `fails_kube_bench`, `profilage`, `bench_conteneur`, `bench_demon` (Docker Bench en conteneur, image `formation/docker-bench-security:1.6.0` construite depuis le commit du tag), `comparer_charts`. Résultats rangés dans `~/campus-app/securite/module5/` (plus de `/tmp/module5`). `ssh_control` remplacé par `kubectl debug node/…` ; pods `node-debugger` supprimés par `kubectl delete pod -n default --field-selector status.phase==Succeeded`. `verifier-plan.ps1` = lanceur Git Bash. Les starters 12 à 14 désinstallent d'abord supervision, Falco, Gatekeeper, `campus-dev`, `campus-prod`, `campus-legacy` (`Clear-RestesModules` / `liberer_ressources`) : sinon workers saturés et PDB Gatekeeper (1/1) bloquent le drain. Lanceurs `verifier-*.ps1` : `$arguments = @(...)` (un argument seul serait découpé en caractères) et `MSYS_NO_PATHCONV` retiré après exécution. 13 validé sous Windows ; 14 validé sauf la fin (`legacy-avant.txt`, `14 OK` avec le corrigé) ; 11 et 12 à tester.
- **Avancement de la conversion poste (30/11/2026)** : ateliers 01 à 09 convertis et testés depuis le poste Windows (PowerShell ; starters Bash testés sous WSL pour 01 à 05) ; 06 à 09 sur le cluster AWS (kubeconfig de test récupéré par EC2 Instance Connect). Restent 10 à 14, puis l'atelier 00 (régénérer le kubeconfig si l'IP de k8s-control change ; cloner dans un dossier court, chemins Windows limités à 260 caractères) et les `corrections/*/VALIDATION.md`.
- Outils en conteneur (Kubesec sans binaire Windows, Checkov) : lanceurs `kubesec`/`checkov` créés dans `~/.formation-securite/bin` par `Install-EnveloppeDocker`/`enveloppe_docker` ; ils montent le **dossier courant** : chemins relatifs, travail depuis `~/campus-app`. Sous PowerShell, une sortie à enregistrer passe par `| Enregistrer fichier` (fonction d'`environnement.ps1`, UTF-8 sans BOM) ; `helm template --output-dir` est buggé sous Windows (documents écrasés). Fichiers des starters dans `fichiers/module4/` (chemins courts).
- Lisibilité : texte allégé (pas de contexte métier long, pas de « Objectif : » qui répète le titre), une ou deux phrases par étape, questions et indices conservés.

Bonnes pratiques à respecter dans **tout** manifest ou Dockerfile « corrigé » (s'appuyer sur le skill `kubernetes`) — les versions « non sécurisées » des démonstrations s'en écartent volontairement et le disent :
- Image de base minimale et épinglée, build multi-étapes, utilisateur non-root (`USER`), aucun secret dans l'image ni dans l'historique des couches.
- `securityContext` : `runAsNonRoot: true`, `allowPrivilegeEscalation: false`, `readOnlyRootFilesystem: true`, `capabilities.drop: ["ALL"]`, `seccompProfile: RuntimeDefault`.
- `requests` et `limits` systématiques ; ServiceAccount dédié, `automountServiceAccountToken: false` si inutile.
- NetworkPolicy *default deny* par namespace, puis ouvertures explicites.
- Pas de `privileged`, pas de `hostPath`, `hostNetwork` ni `hostPID` hors démonstration de la faille.
- Valider avec `kubectl apply --dry-run=server -f` et repasser le scanner de l'atelier : le résultat corrigé doit être propre.

---

## 7. Sécurité et confidentialité du dépôt

- **Aucun secret versionné** : clés `.pem`/`.key`, identifiants AWS, tokens Docker Hub, webhooks Discord, `*.tfstate`, kubeconfig, `.env`. Utiliser des `*.example` et des valeurs factices visiblement fausses.
- `.gitignore` créé le 28/11/2026 (secrets ci-dessus, état Terraform, `corrections*/`, `site/`) : vérifier avec `git check-ignore -v <fichier>` avant tout `git add` d'un dossier contenant du Terraform.
- Les identifiants AWS et les tokens sont propres à chaque stagiaire : ne jamais en écrire dans un support.
- `corrections/` reste privé : solutions diffusées en fin d'atelier, par le formateur.
- Les fichiers volontairement vulnérables (manifests, Terraform, Dockerfile) sont marqués comme tels en commentaire de tête (`# VOLONTAIREMENT NON SÉCURISÉ — démonstration`).

---

## 8. Évaluation et qualité

- Dawan évalue en continu à partir des ateliers : chaque atelier fil rouge produit un **livrable vérifiable** (liste de risques, Dockerfile durci et politique d'analyse, modèle RBAC/NetworkPolicy, schéma de chaîne de contrôle, plan de durcissement).
- Prévoir un **test de positionnement** avant et après, et au moins un **QCM formatif** par demi-journée ; chaque question rattachée à un objectif et à un module du §1.
- Une **grille d'évaluation des acquis** par objectif alimente l'attestation de fin de formation (qui mentionne le résultat des acquis).
- Le bilan de fin de formation mesure Kirkpatrick niveaux 1 (satisfaction) et 2 (acquis).

---

## 9. Cohérence à surveiller

- `README.md` (racine) décrit encore la formation Doussou ⚠️ : à réécrire pour Dawan quand la liste des ateliers sera stabilisée.
- Toute modification d'un atelier est reportée dans son corrigé de `corrections/` et dans le déroulé.
- Les noms d'outils, de namespaces et de versions de charts restent identiques entre ateliers qui se répondent (`Lab-04` ↔ `Lab-05`, `Lab-01` ↔ `Lab-06`).
- Les ateliers fil rouge des 5 modules forment une progression : le plan de durcissement final (Module 5) réutilise les risques listés au Module 1.

---

## 9 bis. Avant chaque session

- [ ] `bash scripts/verifier-echeances.sh <date de fin de session>` : aucune exception Trivy (`exp:`) ni date de revue du plan corrigé de l'atelier 14 n'expire pendant la session ; sinon, rescanner, corriger ou reconduire (le script indique quoi faire).
- [ ] Les versions épinglées existent toujours (archives Trivy, Kubesec, tfsec sur GitHub ; charts Helm ; images) : une publication peut être retirée (cas de Trivy 0.58.1 en 2026).
- [ ] Rejouer l'étape 0 et l'auto-évaluation des ateliers fil rouge (05, puis `Atelier-Fil-Rouge-Module-3`, `-4` et `-5`) sur un cluster neuf de l'atelier 00.
- [ ] Le dépôt GitHub de la formation est à jour (`bootstrap` le clone dans `~/formation`).

## 10. Checklist avant de rendre un travail

- [ ] Le contenu est rattaché à un module et à un objectif du programme Dawan, et l'indique.
- [ ] La matrice du §2 est à jour.
- [ ] L'atelier respecte le gabarit du §5 (objectif et règle, étapes, nettoyage, points clés) et reste autonome.
- [ ] La démarche faille → détection → remédiation → vérification est complète.
- [ ] Les manifests et Dockerfiles corrigés respectent le §6 et passent `--dry-run=server` et le scanner de l'atelier.
- [ ] Aucun secret ni solution complète n'a fuité hors de `corrections/`.
- [ ] Le déroulé tient toujours dans 3 jours avec au moins 75 % de pratique.
- **État au 30/11/2026 (soir)** : ateliers 01 à 14 validés depuis le poste Windows (PowerShell 5.1) ; variantes Bash de 12 à 14 validées sous WSL Ubuntu 22.04 (les starters `.sh` refusent Git Bash par conception). Pièges corrigés ce jour : `Get-Content … | kubectl exec -i … bash -s` envoie un BOM et des CRLF → fonction `rayon_impact` (script en base64) ; sous Git Bash avec `MSYS_NO_PATHCONV=1`, les programmes Windows (`git`, `helm`, `jq`, `tfsec`) ne lisent ni `/c/…` ni `/tmp/…` → `cygpath -m` dans `verifier-chaine.sh`, `cygpath -u` pour les lanceurs Docker ; `campus_pf` attend le tunnel (15 s au plus) ; `kubectl rollout status daemonset/falco` avant `regles_falco`. Les scripts de test PowerShell contenant des chemins accentués doivent être enregistrés en UTF-8 **avec BOM**.
- **Ateliers fil rouge séparés (30/11/2026, décision de la formatrice)** : dans les dossiers 02, 03 et 04, la partie fil rouge est un atelier à part, placé en fin de dossier, sans renuméroter 01 à 14 : `Atelier-Fil-Rouge-Module-3-Modele-RBAC-NetPol` (ex-exercice 4 de 08), `Atelier-Fil-Rouge-Module-4-Chaine-Controle` (ex-exercice 4 de 11), `Atelier-Fil-Rouge-Module-5-Plan-Durcissement` (ex-exercices 3 et 4 de 14). Chacun a son Étape 0 et ses starters (état de fin de l'atelier parent recréé seul), son auto-évaluation (`verifier-modele`, `verifier-chaine`, `verifier-plan`, déplacées), le quiz du module, et son corrigé dans `corrections/Atelier-Fil-Rouge-…/`. Les ateliers 08, 11 et 14 ne sont plus marqués 🎯. Tests Windows : M3 `0 OK, 14 KO` → `14 OK, 0 KO` (aussi sous WSL) ; M4 `2 OK, 12 KO` → `14 OK, 0 KO` ; M5 `1 OK, 13 KO` → `14 OK, 0 KO` (aussi sous WSL) ; starters 08, 11 et 14 : code 0. Défaut corrigé : `kubectl delete constraints --all` ne supprimait rien quand le cache de découverte de kubectl ignorait encore la catégorie `constraints` → les starters de 11 et du fil rouge M4 suppriment aussi les ConstraintTemplates.
