# Plan de durcissement — contexte existant `campus-legacy` (Campus Summer Portal hérité)

- Périmètre : namespace `campus-legacy` (chart Helm campus-chart d'origine, déployé par l'ancien prestataire), hôte Docker (Docker Desktop du poste) et pile `docker-compose.local.yml` d'origine, cluster kubeadm de lab
- Auteur·e : <à compléter>            Date : <AAAA-MM-JJ>            Version : 1
- Sources : RISQUES.md (atelier 01), POLITIQUE-ANALYSE-IMAGES.md (atelier 05), MODELE-RBAC-NETPOL.md (fil rouge du Module 3),
  CHAINE-CONTROLE.md (fil rouge du Module 4), PRIORISATION-CVE.md (atelier 13), rapports kube-bench / Docker Bench / trivy config (atelier 14),
  indicateurs de `verifier-plan` (départ : securite/module5/legacy-avant.txt)

## 0. Traçabilité des risques de RISQUES.md

Une ligne par risque de RISQUES.md (R1, R2… : garde sa numérotation), avec la ou les mesures qui le traitent, ou l'exception qui l'accepte.

| Réf. | Risque | Statut sur campus-legacy (avant → après phase 1) | Mesure(s) du plan ou exception |
| :--- | :--- | :--- | :--- |
| R1 | <…> | <…> | <…> |

## 1. Diagnostic de départ

Valeurs mesurées, pas estimées. « Avant » : à l'Étape 1 de l'exercice 1 ; « Après phase 1 » : à l'Étape 4.

| Indicateur | Source (commande) | Avant | Après phase 1 |
| :--- | :--- | :--- | :--- |
| FAIL kube-bench du cluster | `fails_kube_bench apres` (nombre de lignes) | <…> | <…> |
| Pods dont un conteneur peut tourner en root | `verifier-plan --indicateurs` (pods_root) | <…> | <…> |
| <…> | <…> | <…> | <…> |

## 2. Principes d'ordonnancement

- Corriger les workloads AVANT d'activer un contrôle bloquant (PSA restricted, Gatekeeper en deny, scan `--exit-code 1`) : sinon on casse la production.
- Quick wins d'abord : effort faible, impact fort, réversibles, sans reconstruction d'image ni migration de données.
- Chaque mesure a une vérification observable (commande, scanner, KPI). Pas de vérification = mesure non terminée.

## 3. Plan par phases

Effort : S (< 1 j), M (1 à 5 j), L (> 5 j). Échéance : date ISO, par exemple 2027-01-15 (Phase 3 : fréquence). Obj. = objectif Dawan (1 risques, 2 bonnes pratiques images/registres/nœuds/clusters, 3 CI/CD, 4 supervision et limitation d'impact). Dans une cellule, écris `\|` pour un pipe de commande.

### Phase 1 — Quick wins (semaines 1-2)

| # | Risque (réf.) | Mesure | Priorité | Effort | Responsable | Échéance | Vérification / KPI | Obj. |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| P1-01 | <…> | <…> | <…> | <…> | <…> | <…> | <…> | <…> |

### Phase 2 — Moyen terme (mois 1 à 3)

| # | Risque (réf.) | Mesure | Priorité | Effort | Responsable | Échéance | Vérification / KPI | Obj. |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| P2-01 | <…> | <…> | <…> | <…> | <…> | <…> | <…> | <…> |

### Phase 3 — Continu

| # | Risque (réf.) | Mesure | Priorité | Effort | Responsable | Fréquence | Vérification / KPI | Obj. |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| C-01 | Dérive de configuration du cluster | Benchmark CIS kube-bench programmé (CronJob `audit/kube-bench-hebdo`) | Haute | S | Équipe plateforme | Hebdomadaire | Rapport du lundi ; KPI « FAIL kube-bench non justifiés » | 2, 4 |

## 4. Exceptions acceptées

| Contrôle ou risque | Raison | Contrôle compensatoire (vérifiable) | Responsable | Date de revue |
| :--- | :--- | :--- | :--- | :--- |
| <…> | <…> | <…> | <…> | <AAAA-MM-JJ> |

## 5. Feuille de route d'amélioration continue

### 5.1 Modèle de maturité

| Niveau | État | Critères observables pour campus |
| :--- | :--- | :--- |
| 0 — Initial | Tout est permis | Images par tag ou `:latest`, root, token monté, aucun cloisonnement, aucun scan |
| 1 — Structuré | Contrôles de base | Namespaces avec PSA baseline, quotas, SA dédiés sans token, images épinglées, scan manuel |
| 2 — Géré | Contrôles imposés | NetworkPolicies default-deny, PSA restricted en enforce, scans bloquants en CI, audit logs collectés |
| 3 — Optimisé | Sécurité continue | Audits programmés, KPI suivis, alertes routées, mises à jour planifiées, exercices d'incident |

Niveau de départ : <…>      Après phase 1 : <…>      Cible : <…> (à 6 mois)

### 5.2 Indicateurs (KPI)

| KPI | Mesure (commande / source) | Départ | Après phase 1 | Cible | Fréquence | Responsable |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| Pods pouvant tourner en root | `verifier-plan --indicateurs` (pods_root) | <…> | <…> | 0 | Hebdomadaire | <…> |
| <…> | <…> | <…> | <…> | <…> | <…> | <…> |

### 5.3 Rythme de revue

| Rythme | Revue | Participants | Sortie |
| :--- | :--- | :--- | :--- |
| Hebdomadaire | <…> | <…> | <…> |
| Mensuel | <…> | <…> | <…> |
| Trimestriel | <…> | <…> | <…> |
| Après chaque incident | <…> | <…> | <…> |
