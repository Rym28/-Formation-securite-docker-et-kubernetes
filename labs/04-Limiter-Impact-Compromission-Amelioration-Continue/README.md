# Module 5 — Limiter l'impact d'une compromission et améliorer en continu

> **Formation Dawan « Sécuriser Docker et Kubernetes »** (réf. CYB102776-F) · **Jour 3** · **Ateliers 12 à 14** · **Durée : ≈ 3 h** (dont 18 min facultatives)

Ce module part d'une hypothèse simple : un pod **sera** compromis un jour. Tu mesures d'abord jusqu'où va l'attaquant sur le Campus Summer Portal tel qu'il est livré, tu bornes ce rayon d'impact, tu raccourcis la durée de vie des failles (mises à jour sans coupure, maintenance des nœuds), puis tu audites l'ensemble et construis le **plan de durcissement par étapes** demandé par l'atelier final du programme.

## Objectifs officiels couverts

| Objectif Dawan | Où |
| :--- | :--- |
| 2. Appliquer les bonnes pratiques de sécurisation des images, des registres, des nœuds et des clusters Kubernetes | Ateliers 12 (garde-fous de namespace, durcissement), 13 (épinglage par digest, mises à jour, maintenance des nœuds), 14 (benchmarks CIS) |
| 4. Superviser la sécurité des environnements conteneurisés et limiter l'impact d'une compromission | Ateliers 12 (rayon d'impact avant / après), 13 (gestion des vulnérabilités), 14 (audits programmés, KPI, feuille de route) |
| 1 et 3 (réemploi) | Atelier 14 : le plan reprend la liste de risques de l'atelier 01 et les contrôles CI/CD des ateliers 04, 09 et 11 |

Contenus du programme : architectures résilientes et cloisonnées ; planification des mises à jour (cluster, nœuds, images) et gestion des vulnérabilités ; audits réguliers (benchmarks, revues de configuration et d'images) ; feuille de route d'amélioration continue.

## Ateliers

| Atelier | Titre | Contenu | Durée |
| :--- | :--- | :--- | :--- |
| [12](./Atelier-12-Contenir-Compromission/README.md) | Cloisonner pour contenir une compromission | Compromission simulée de `campus-backend`, rayon d'impact avant / après ; Pod Security Admission, ResourceQuota, LimitRange, SA `default` neutralisé ; durcissement et NetworkPolicies du Module 3 (Ingress Traefik testé) ; réplicas répartis et PDB | ≈ 55 min |
| [13](./Atelier-13-Mises-A-Jour-Vulnerabilites/README.md) | Mettre à jour et gérer les vulnérabilités | Inventaire au digest près, scan Trivy et priorisation des CVE ; épinglage, rolling update et `helm rollback` ; montée de version PostgreSQL (facultative) ; plan de mise à jour kubeadm ; `drain` / `uncordon` sous PDB | ≈ 50 min, dont 8 min facultatives |
| [14](./Atelier-14-Audit-Plan-Durcissement/README.md) 🎯 | Atelier fil rouge final : construire un plan de durcissement par étapes d'un contexte Docker / Kubernetes existant | kube-bench programmé (CronJob), remédiation et exception ; Docker Bench (facultatif) ; `trivy config` du chart ; audit hebdomadaire des images ; **en autonomie** sur le contexte existant `campus-legacy` (chart d'origine, droit hérité) : diagnostic chiffré, `PLAN-DURCISSEMENT.md` et feuille de route (cahier des charges en 14 exigences), phase 1 (quick wins) appliquée, auto-évaluation `verifier-plan.sh` | ≈ 85 min, dont 10 min facultatives |

🎯 : atelier fil rouge du module (atelier final du programme Dawan).

## Chaque atelier est indépendant

Chaque atelier commence par une **Étape 0** qui recrée son propre point de départ à partir de son dossier `scripts/starter/`, que tu aies fait ou non l'atelier précédent :

- `01-installer-prerequis.sh` installe les outils de l'atelier en versions épinglées et vérifiées (Trivy, Docker Bench…) et contrôle le cluster (Ingress Controller Traefik) ;
- `02-preparer-environnement.sh` remet `~/campus-app` et le cluster dans l'état attendu ; il **sauvegarde** d'abord ton travail dans `~/campus-app.sauvegarde-<date>` et conserve tes livrables (`RISQUES.md`, `PRIORISATION-CVE.md`) ;
- `env.sh` (à sourcer) définit les variables et fonctions de l'atelier (`INGRESS`, `ssh_control`…) ;
- `fichiers/` contient l'état de référence (chart durci, NetworkPolicies, scripts du module).

Prérequis communs : l'instance `bootstrap` et le cluster kubeadm (1 control plane + 2 workers, Calico, Traefik) de l'[atelier 00](../00-Installation-Cluster/README.md).

## Livrables du module

| Livrable | Atelier |
| :--- | :--- |
| Mesures du rayon d'impact avant / après (`/tmp/module5/rayon-avant.txt`, `rayon-apres.txt`) et risque résiduel nommé | 11 |
| Garde-fous du namespace (`~/campus-app/securite/module5/namespace-campus.yaml`) et surcouche `values-resilience.yaml` | 11 |
| Fiche `~/campus-app/securite/module5/PRIORISATION-CVE.md` et surcouche `values-digests.yaml` | 12 |
| CronJob `audit/kube-bench-hebdo`, workflow `audit-images-hebdo.yml` | 13 |
| **`~/campus-app/securite/PLAN-DURCISSEMENT.md`** : plan par phases et feuille de route d'amélioration continue (livrable fil rouge final) | 13 |
