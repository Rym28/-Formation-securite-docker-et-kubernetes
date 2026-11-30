# Politique de scan des images de conteneurs — campus-app

Version : 1.0 — Date : <date> — Propriétaire : <rôle> — Prochaine revue : <date>

## 1. Périmètre et classes d'images
| Classe | Images de campus-app | Exposition | Seuil bloquant |
| :--- | :--- | :--- | :--- |
| A — Exposée à Internet | campus-frontend | Trafic utilisateur direct | <ex. HIGH et CRITICAL corrigeables> |
| B — Interne, données personnelles | campus-backend, campus-notifier | <…> | <…> |
| C — Tierce (non construite par l'équipe) | postgres, <…> | <…> | <…> |
| D — Images de base autorisées | <python:3.12-slim, eclipse-temurin:21-jre-alpine…> | — | <…> |
- Registres autorisés : <…>   Registres interdits : <…>

## 2. Exigences de construction (Dockerfile)
| Exigence | Contrôle automatique | Réf. CIS |
| :--- | :--- | :--- |
| Image de base minimale et épinglée par digest | <…> | 4.2, 4.3 |
| Utilisateur non-root déclaré (`USER` numérique) | trivy config (DS-0002), hadolint | 4.1 |
| Aucun secret dans ENV/ARG/couches ; `.dockerignore` présent | <hadolint DL3064, trivy --scanners secret…> | 4.10 |
| `COPY` plutôt que `ADD` | <…> | 4.9 |
| <…> | <…> | <…> |

## 3. Moments d'analyse
| Moment | Outil / commande | Bloquant ? |
| :--- | :--- | :--- |
| Poste du développeur (avant commit) | <hadolint, trivy…> | Non |
| Pipeline, avant publication | <…> | <…> |
| Images déjà publiées (périodicité : <…>) | <…> | <…> |
| Avant déploiement en production | <…> | <…> |

## 4. Seuils de blocage (à décliner par classe, section 1)
| Constat | Correctif disponible | Décision | Délai de correction |
| :--- | :--- | :--- | :--- |
| Vulnérabilité CRITICAL | Oui | <…> | <…> |
| Vulnérabilité CRITICAL | Non | <…> | <…> |
| Vulnérabilité HIGH | Oui | <…> | <…> |
| Vulnérabilité dans un paquet de l'image de base (corrigée en amont, image non reconstruite) | Oui | <mise à jour dans l'image ? exception datée ?> | <…> |
| MEDIUM / LOW | — | <…> | <…> |
| Secret détecté | — | <…> | <révocation immédiate ?> |
| Erreur Hadolint / mauvaise configuration HIGH-CRITICAL (Dockerfile) | — | <…> | <…> |
| Avertissement Hadolint | — | <…> | <…> |

## 5. Exceptions
- Support : `.trivyignore` versionné, une entrée par CVE avec `exp:<AAAA-MM-JJ>` ; règles Hadolint ignorées dans `.hadolint.yaml`, chacune commentée.
- Champs obligatoires : <composant, justification, mesure compensatoire, approbateur, date d'expiration>
- Durée maximale d'une exception : <…>   Approbateur : <…>
- Revue des exceptions : <…>

## 6. Publication et provenance
- Référence des images déployées : <tag ? digest ?>
- Identité qui publie : <jeton du pipeline ? jeton personnel ?>   Droits : <…>
- Épinglage des actions et outils du pipeline : <tag de version ? SHA de commit ? digest ?>

## 7. Rôles et responsabilités
| Activité | Développeur | Responsable sécurité | Ops / plateforme |
| :--- | :--- | :--- | :--- |
| Corriger une CVE bloquante | <R/A/C/I> | <…> | <…> |
| Accorder une exception | <…> | <…> | <…> |
| Rescanner les images publiées | <…> | <…> | <…> |
| Faire évoluer cette politique | <…> | <…> | <…> |

## 8. Que faire quand l'analyse échoue
1. <…>
2. <…>
3. <…>

## 9. Indicateurs suivis
- <ex. nombre d'exceptions actives, délai moyen de correction des CRITICAL, part des images épinglées par digest…>
