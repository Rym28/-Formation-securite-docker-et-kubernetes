# Règles & Compétences du Projet (Dawan — Sécuriser Docker et Kubernetes)

Ce dépôt intègre l'écosystème d'agents et de compétences (Skills) spécialisé pour le développement logiciel, les infrastructures conteneurisées et l'ingénierie pédagogique professionnelle.

---

## Agent de la Formation (`.agents/agents/`)

- [`formateur-dawan-securite`](./.agents/agents/formateur-dawan-securite.md) : **règles du dépôt à appliquer avant toute modification**. Cadre du programme officiel Dawan « Sécuriser Docker et Kubernetes » (réf. CYB102776-F, 3 jours), matrice programme ↔ ateliers et écarts à combler, gabarit d'un atelier, environnement technique (EC2, scanners, GitHub Actions, fil rouge CyberWatch), règles de sécurité (aucun secret versionné, `corrections/` confidentiel) et checklist de livraison.

> **Règle d'or :** le programme <https://www.dawan.fr/formations/cybersecurite/cybersecurite-avance-cloud-devsecops/securiser-docker-et-kubernetes> est la source de vérité. Tout contenu ajouté doit être rattaché à l'un de ses 5 modules et à l'un de ses 4 objectifs.

---

## Compétences Installées (`.agents/skills/`)

### 1. Framework Superpowers (`obra/superpowers`)
Méthodologie de développement assisté par agent pour un code rigoureux, testé et modulaire :
- `using-superpowers` : Règle réflexe d'activation des compétences adaptées avant d'agir.
- `brainstorming` : Cadrage socratique et validation du besoin avant tout codage.
- `writing-plans` : Planification découpée en tâches atomiques vérifiables.
- `test-driven-development` (TDD) : Cycle rouge-vert-refactorisation strict.
- `executing-plans` & `subagent-driven-development` : Exécution pas à pas et coordination de sous-agents.
- `systematic-debugging` : Diagnostic méthodique en 4 phases (cause racine).
- `requesting-code-review` & `receiving-code-review` : Audit et revue de code rigoureuse.
- `finishing-a-development-branch` : Clôture propre des branches de travail.

### 2. Kubernetes (`kubernetes`)
Maîtrise complète de l'écosystème Kubernetes et prévention des hallucinations de déploiement :
- Manifests fiables (Deployments, StatefulSets, DaemonSets, Jobs, Services, Ingress).
- Durcissement de sécurité (NSA/CISA, non-root, Pod Security Standards, NetworkPolicies, RBAC).
- Gestion des ressources (Requests/Limits, HPA, PDB) et stratégies de rollouts sans coupure.
- Bonnes pratiques Helm, Kustomize et intégrations cloud (EKS, GKE, AKS, k3s).

### 3. Pédagogie & Formation Professionnelle
- `formateur-pedagogique` : Conception de formations, scénarisation de conducteur minuté, andragogie (formation d'adultes, Cegos), méthodes pédagogiques actives (Jigsaw, World Café, TP fil rouge), gestion de groupe et conformité Qualiopi / Kirkpatrick.
- `master-instructional-design` : Référentiel complet de 30 ans d'ingénierie pédagogique (CPTD), théories d'apprentissage, outils auteurs (Storyline, Rise), architecture d'évaluation et stratégie blended learning.
