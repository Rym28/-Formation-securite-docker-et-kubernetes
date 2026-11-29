# Campus Summer Portal

Application de démonstration utilisée dans les labs OKD / OpenShift.

## Rôle de l’application

Le **Campus Summer Portal** représente le **Portail Horizon Stages**.

Il permet à l’Université Horizon de :

- publier des offres de stage ;
- présenter les départements techniques ;
- recevoir des candidatures ;
- suivre un petit tableau de bord métier.

## Composants

- `backend/` : API Spring Boot, Actuator, endpoint Prometheus, accès PostgreSQL
- `frontend/` : site statique servi par NGINX avec appels AJAX vers le backend
- `notifier/` : service Flask de notifications par e-mail (simulées) ; son `Dockerfile` est **volontairement non sécurisé** (atelier 04, fil rouge du Module 2)
- `prometheus/` : configuration de Prometheus local pour la boucle de validation
- `pgadmin/` : configuration préchargée pour lire la base locale

## Architecture à retenir

Le parcours logique est le suivant :

1. le navigateur appelle le frontend ;
2. le frontend appelle le backend sur `/api/*` ;
3. le backend lit et écrit dans PostgreSQL ;
4. le backend expose aussi `/actuator/health` et `/actuator/prometheus` ;
5. Prometheus lit les métriques applicatives sur cet endpoint.

Schéma source :

- [architecture-campus-app-sandbox.drawio](../assets/architecture-campus-app-sandbox.drawio)

Aperçu :

![Architecture applicative du Portail Horizon Stages](../assets/architecture-campus-app-sandbox.svg)

## Pourquoi Prometheus et Micrometer sont présents

Cette application n’est pas seulement un support de déploiement. Elle sert aussi à introduire l’observabilité.

Le backend utilise :

- **Spring Boot Actuator** pour exposer les endpoints d’observabilité ;
- **Micrometer** pour enregistrer des métriques ;
- le registre **Prometheus** pour rendre ces métriques lisibles par Prometheus.

On y trouve notamment :

- `campus_applications_submitted_total`
- `campus_applications_by_domain_total`
- `campus_published_offers`
- `campus_pending_applications`

L’objectif pédagogique est de pouvoir :

- jouer un scénario métier ;
- observer son effet immédiat dans les métriques ;
- comprendre ensuite comment Kubernetes déploie la même application.

## Build local du backend (Optionnel)

Cette étape est **optionnelle** si vous utilisez Docker ou Kubernetes. Elle reste utile pour valider le code Java localement :

* **Linux / macOS** :
  ```bash
  cd campus-app/backend
  mvn test
  ```
* **Windows (PowerShell)** :
  ```powershell
  cd .\campus-app\backend
  mvn test
  ```

## Test local avec Docker Compose

Le fichier [docker-compose.local.yml](docker-compose.local.yml) permet de démarrer la pile locale complète de manière autonome sans Kubernetes :

- PostgreSQL
- pgAdmin
- Prometheus
- Backend Spring Boot
- Frontend NGINX

**Démarrage :**

* **Sous Linux / macOS :**
  ```bash
  docker compose -f campus-app/docker-compose.local.yml up -d --build
  ```
* **Sous Windows (PowerShell) :**
  ```powershell
  docker compose -f .\campus-app\docker-compose.local.yml up -d --build
  ```

Le backend s'exécute alors dans Compose avec :
- `SPRING_DATASOURCE_URL=jdbc:postgresql://postgres:5432/campus`
- utilisateur : `campus`
- mot de passe : `campus`

Depuis votre poste, les accès sont :
- Frontend : `http://localhost:8081`
- Backend : `http://localhost:8080`
- Health : `http://localhost:8080/actuator/health`
- Métriques Prometheus : `http://localhost:8080/actuator/prometheus`
- Prometheus : `http://localhost:9090`
- pgAdmin : `http://localhost:5050` (identifiants : `admin@campus.example.com` / `admin`)

**Arrêt :**

* **Sous Linux / macOS :**
  ```bash
  docker compose -f campus-app/docker-compose.local.yml down
  ```
* **Sous Windows (PowerShell) :**
  ```powershell
  docker compose -f .\campus-app\docker-compose.local.yml down
  ```

## Déploiement sur Kubernetes

Dans le cadre de la formation, l'application est déployée selon deux méthodes :

### 1. Manifestes K8s déclaratifs (Atelier 02)
```bash
kubectl apply -k manifests/base
```

### 2. Chart Helm officiel (Bonus Helm & Atelier 13 GitOps)
```bash
helm install campus-portal campus-app/campus-chart -n campus --create-namespace
```

## Accès fonctionnels

- Le frontend consomme `/api/*` via reverse proxy NGINX ou Ingress Kubernetes ;
- Le backend expose `/actuator/health`, `/actuator/metrics` et `/actuator/prometheus` pour l'observabilité.
