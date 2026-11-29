# Risques de l'architecture campus-app (exécution Docker Compose d'origine)

Auteur : <ton nom> — Date : <date>
Périmètre : docker-compose.local.yml, backend/Dockerfile, frontend/Dockerfile

| # | Risque | Composant | Preuve (commande / observation) | Impact si exploité | Réf. CIS Docker | Corrigé en |
| :-- | :--- | :--- | :--- | :--- | :--- | :--- |
| R1 | Processus applicatif exécuté en root | backend | `docker exec campus-backend-local id` → uid=0 | Exécution de code = root dans le conteneur, UID 0 sur l'hôte en cas d'évasion | 4.1 | Atelier 02 |
| R2 | Base de données publiée sur toutes les interfaces | postgres | `ss -tlnp` → 0.0.0.0:5432 ; `psql` depuis l'hôte OK | Lecture/modification des candidatures si le port devient joignable | 5.8, 5.13 | Atelier 02 |
| R3 | | | | | | |
| R4 | | | | | | |
| R5 | | | | | | |
| R6 | | | | | | |
| R7 | | | | | | |
| R8 | | | | | | |

## Les 3 risques à traiter en priorité (et pourquoi)
1.
2.
3.

## Risques qui relèvent de Kubernetes (à reprendre aux Modules 3 et 4)
-
