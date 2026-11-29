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
| 3. Cluster Kubernetes | `labs/02-…/Atelier-06` à `08` (J2 ; 08 = atelier fil rouge en autonomie, `verifier-modele.sh`) ; état durci de référence : `corrections/Atelier-08-etat-final/` : modèle de menace et API server, chiffrement des Secrets au repos (etcd), RBAC et ServiceAccounts, Pod Security Admission + securityContext, NetworkPolicies (Calico), Gatekeeper → livrable `MODELE-RBAC-NETPOL.md` + manifests | Partie A serrée en temps (SSH, redémarrage de l'API server) ; réponses aux questions dans `corrections/` |
| 4. Pipelines et supervision | `labs/03-â¦/Atelier-09` (J2), `10` et `11` (J3 ; 11 = atelier fil rouge en autonomie, `verifier-chaine.sh`) : Kubesec/Checkov sur `campus-chart` (Helm) et `campus-gitops`, tfsec/Checkov Terraform, Loki + événements + **audit logs**, Prometheus (métriques `campus_*`) et alertes, Falco + Falcosidekick (alerte routée) → livrable pipeline + `CHAINE-CONTROLE.md` | `loki-stack` déprécié à surveiller ; mémoire des nœuds avec toute la pile ; réponses aux questions dans `corrections/` |
| 5. Compromission et amélioration continue | `labs/04-…/Atelier-12` à `14` (J3 ; 14 = atelier fil rouge final en autonomie sur le contexte hérité `campus-legacy`, `verifier-plan.sh`) : cloisonnement (quota, LimitRange, PDB, NetworkPolicies), gestion des vulnérabilités et mises à jour (rolling update, drain), kube-bench + Docker Bench + CronJob d'audit → livrable `PLAN-DURCISSEMENT.md` + feuille de route | Montée de version du cluster planifiée, pas exécutée ; réponses aux questions dans `corrections/` |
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
| `labs/README.md`, `labs/0N-…/README.md`, `labs/0N-…/Atelier-NN-…/{README.md,scripts/starter/}` | **Ateliers Dawan** (sommaire dans `labs/README.md`) : `01`-`05` Modules 1-2 (J1), `06`-`08` Module 3 (J2), `09`-`11` Module 4 (J2-J3), `12`-`14` Module 5 (J3). Ateliers fil rouge : 01 (Module 1), 05, 08, 11, 14 ; les quatre derniers ont une partie en autonomie avec cahier des charges et script d'auto-Ã©valuation (`scripts/verifier-*.sh`). Chaque atelier : `README.md` + `scripts/starter/` (installation des prérequis + préparation de son point de départ) | Source principale. Un changement dans un atelier doit être répercuté dans le `scripts/starter/` des ateliers qui en reprennent l.état. `labs/_archive-ateliers-fusionnes/` : matière d'origine, à supprimer après validation. |
| `labs/00-Installation-Cluster/` | Installation de l'environnement (EC2, cluster kubeadm 1 control plane + 2 workers, Calico) : **seul cluster de référence pour tous les ateliers** (décision du 28/11/2026 ; l'ancien guide Flannel `labs/04-…/00-Setup/` est supprimé car Flannel n'applique pas les NetworkPolicies) | `terraform/` contient des secrets locaux (`*.pem`, `kubeconfig.yaml`, `*.tfstate`) ignorés par `.gitignore` : ne jamais les lire, les citer ni les versionner. |
| `campus-app/` | **Application fil rouge** (compose, Dockerfiles, chart Helm `campus-chart`, `campus-gitops`) | Version de départ **volontairement non durcie** : ne pas la corriger dans le dépôt. Le stagiaire travaille dans sa copie `~/campus-app`. |
| `../` (dossier parent `SécuritéDockerEtKubernetes/`) | Support de cours (`.pptx`, `.pdf`) et exercice Module 1 (`Sécurité des conteneurs.md`) | Ne pas modifier le `.pptx` sans demande explicite. L'exercice Module 1 est à rapatrier dans ce dépôt sous forme d'atelier ⚠️. |
| `corrections/` | Corrigés et guide formateur (**confidentiel**) | Ne jamais y renvoyer depuis un énoncé, ni copier une solution complète dans un énoncé. Contient encore les corrigés Doussou ⚠️. |
| `labs2/`, `corrections2/` | Héritage Doussou (Kubernetes fondamental) | Réutilisable comme matière première (ex. `labs2/07` RBAC). Ne pas le citer aux stagiaires comme partie de la formation Dawan. |
| `mkdocs.yml`, `site/`, `scripts/build_lab_pdfs.py` | Publication Doussou (le dossier `docs/` est absent) | Ne pas éditer `site/` à la main. Ne pas réactiver la publication sans décision de la formatrice. |
| `.agents/skills/` | Skills d'agent (superpowers, kubernetes, formateur-pedagogique, master-instructional-design) | Les utiliser plutôt que les réécrire. |

---

## 5. Gabarit d'un atelier Dawan

> Modèle : `labs/NN-…/README.md` (rythme et ton inspirés de `labs2`), 45 à 85 min par atelier.

1. `# Atelier NN — Titre`, puis la ligne `> **Module Dawan : N — intitulé** · **Objectifs visés : …** · **Jour J** · **Durée : ≈ X min**`.
2. `## Objectifs pédagogiques` (« Tu sauras… », verbes d'action) puis **la règle** en gras.
3. `## Contexte métier` : le risque concret sur campus-app et d'où l'on repart (atelier précédent).
4. `## Étape 0 — Préparer l'environnement` : vérification de l'état hérité, **rattrapage** depuis `starter/` si l'atelier précédent n'est pas fait, et « Repartir de zéro » replié. Chaque atelier reste ainsi utilisable seul, tout en s'enchaînant.
5. `## Exercice N — Titre (≈ durée)` ouvert par « Ce que tu vas comprendre », contenant des `### Étape N — Titre` (numérotation qui repart à 1), chacune avec `**Objectif :**` ; questions `> **❓ À toi de répondre**` et indices `<details>` repliés. Commandes copiables telles quelles.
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
- [ ] Rejouer l'étape 0 et l'auto-évaluation des ateliers fil rouge (05, 08, 11, 14) sur un cluster neuf de l'atelier 00.
- [ ] Le dépôt GitHub de la formation est à jour (`bootstrap` le clone dans `~/formation`).

## 10. Checklist avant de rendre un travail

- [ ] Le contenu est rattaché à un module et à un objectif du programme Dawan, et l'indique.
- [ ] La matrice du §2 est à jour.
- [ ] L'atelier respecte le gabarit du §5 (objectif et règle, étapes, nettoyage, points clés) et reste autonome.
- [ ] La démarche faille → détection → remédiation → vérification est complète.
- [ ] Les manifests et Dockerfiles corrigés respectent le §6 et passent `--dry-run=server` et le scanner de l'atelier.
- [ ] Aucun secret ni solution complète n'a fuité hors de `corrections/`.
- [ ] Le déroulé tient toujours dans 3 jours avec au moins 75 % de pratique.
