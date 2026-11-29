# Risques de campus-app — liste minimale de rattrapage (à utiliser seulement si tu n'as pas ton RISQUES.md de l'atelier 01)

| Réf. | Risque | Où |
| :--- | :--- | :--- |
| R1 | Backend exécuté en root (image `eclipse-temurin:21-jre` sans `USER`) | Dockerfile, compose, chart |
| R2 | Images non épinglées par digest ; `pgadmin` et `prometheus` en `:latest` | compose, chart |
| R3 | Mots de passe en clair (`campus`/`admin` dans le compose, `campus_secure_password` dans `values.yaml`, Secret rendu en clair par Helm) | compose, chart |
| R4 | Aucun `securityContext` (privilèges, capabilities, système de fichiers en écriture) | chart |
| R5 | ServiceAccount `default` avec token monté dans tous les pods | chart |
| R6 | Aucune NetworkPolicy : mouvement latéral et sorties Internet libres | chart / cluster |
| R7 | Actuator `show-details: always` et `/actuator/*` relayé par le frontend | `application.yml`, `nginx.conf` |
| R8 | PostgreSQL sur `emptyDir` : perte des données à chaque maintenance | chart |
| R9 | PostgreSQL (5432) et pgAdmin (5050) publiés sur toutes les interfaces de l'hôte | compose |
| R10 | Aucun contrôle automatique : pas de scan d'image ni d'analyse de configuration bloquants en CI, pas de contrôle d'admission | chaîne CI/CD |
