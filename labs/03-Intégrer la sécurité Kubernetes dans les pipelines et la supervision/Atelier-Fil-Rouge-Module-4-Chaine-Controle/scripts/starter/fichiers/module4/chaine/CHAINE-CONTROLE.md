# Chaîne de contrôle de sécurité campus-app — de la build à la production

Auteur : <ton nom> · Date : <date> · Dépôt : `campus-devsecops` · Pipeline : `<fichier(s) de .github/workflows/>`

> Remplace **chaque** texte entre chevrons par ce que tu as réellement mis en place et observé (ateliers 03 à 05, 09, 10 et 11). Le script `verifier-chaine.sh` refuse le livrable tant qu'il en reste un.

## 1. Points de contrôle

| # | Étape | Outil (version) | Ce qui est contrôlé | Seuil bloquant | Qui corrige | Action en cas d'échec | Preuve / trace |
| :- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| 1 | Avant build | Hadolint (<version>) | Texte du `backend/Dockerfile` | <seuil> | <qui> | <action> | <preuve> |
| 2 | Avant build | Trivy config (<version>) | <objet contrôlé> | <seuil> | <qui> | <action> | <preuve> |
| 3 | Image | Trivy image (<version>) | <objet contrôlé> | <seuil> | <qui> | <action> | <preuve> |
| 4 | Registre | GHCR | <condition de publication> | <seuil> | <qui> | <action> | <preuve> |
| 5 | Production (planifié) | Rescan Trivy quotidien | <objet contrôlé> | <seuil> | <qui> | <action> | <preuve> |
| 6 | Configuration | Garde-fou `grep` | <objet contrôlé> | <seuil> | <qui> | <action> | <preuve> |
| 7 | Configuration | Kubesec (<version>) | <objet contrôlé> | <seuil> | <qui> | <action> | <preuve> |
| 8 | Configuration | Checkov (<version>) + `.checkov.yaml` | <objet contrôlé> | <seuil> | <qui> | <action> | <preuve> |
| 9 | Infrastructure | tfsec (<version>) + `CKV2_CAMPUS_1` | <objet contrôlé> | <seuil> | <qui> | <action> | <preuve> |
| 10 | Déploiement | Environnement `production` + identité `campus-ci-deployer` | <objet contrôlé> | <seuil> | <qui> | <action> | <preuve> |
| 11 | Admission (cluster) | <mécanisme> | <objet contrôlé> | <seuil> | <qui> | <action> | <preuve> |
| 12 | Exécution | Falco (règles stables + `campus-rules.yaml`) → Falcosidekick → Loki | <objet contrôlé> | — (détection) | <qui> | <action> | <preuve> |
| 13 | Supervision | Audit logs de l'API server + event-exporter | <objet contrôlé> | — (détection) | <qui> | <action> | <preuve> |
| 14 | Supervision | Prometheus (`campus-securite` + <ta règle d'admission>) | <objet contrôlé> | <seuil> | <qui> | <action> | <preuve> |

## 2. Exceptions acceptées

| Règle / CVE | Périmètre | Justification | Qui arbitre | Date d'expiration ou de revue |
| :--- | :--- | :--- | :--- | :--- |
| CKV_K8S_40 | `campus-frontend`, `campus-postgres` | UID imposé par l'image (101, 70), non-root | <qui> | <date> |
| CKV_K8S_35 | Tout le chart | <justification> | <qui> | <date> |
| <règle> | <périmètre> | <justification> | <qui> | <date> |

## 3. Qui est alerté

| Signal | Source | Où arrive-t-il ? | Qui est prévenu | Délai de réaction attendu |
| :--- | :--- | :--- | :--- | :--- |
| Pipeline rouge (contrôle bloquant) | GitHub Actions | <canal> | <qui> | <délai> |
| Nouvelle CVE sur une image en production | Rescan quotidien | <canal> | <qui> | <délai> |
| Alerte Falco `Critical` | Falco → Falcosidekick | <canal> | <qui> | <délai> |
| Alerte Falco `Warning` | Falco → Falcosidekick | <canal> | <qui> | <délai> |
| Pod refusé à l'admission | <source> | <canal> | <qui> | <délai> |
| `ClusterRefusAPIServer` (critical) | Prometheus | <canal> | <qui> | <délai> |
| `CampusRafaleErreursHTTP`, `CampusRedemarragesConteneur` (warning) | Prometheus | <canal> | <qui> | <délai> |

## 4. Écarts connus et prochaines actions

- <écart 1, par exemple un contrôle que tu n'as pas pu mettre en place, et quand tu le feras>
- <écart 2>

## 5. Indicateurs suivis

- <indicateur 1, par exemple nombre d'exécutions bloquées par contrôle et par mois>
- <indicateur 2>
