# Évaluation des Acquis & Démarche Qualité (Qualiopi)

## 1. Les 3 Temps de l'Évaluation

```mermaid
flowchart LR
    P["Évaluation Pré-formation<br/>(Diagnostique / Positionnement)"] --> F["Évaluation Continue<br/>(Formative)"]
    F --> S["Évaluation Finale<br/>(Sommative / Certificative)"]
    S --> D["Évaluation Différée<br/>(Transfert à froid)"]
```

1. **Évaluation Diagnostique (Avant la session)** :
   - Questionnaire d'auto-évaluation en amont (ou test de positionnement).
   - Objectif : Vérifier les prérequis et personnaliser le niveau d'approfondissement.
2. **Évaluation Formative (Pendant la session)** :
   - Quiz interactifs (Kahoot, Wooclap, Slido, QCM flash).
   - Feedback direct du formateur lors des travaux pratiques.
   - Objectif : Identifier les incompréhensions au fil de l'eau et réajuster le tir sans sanction.
3. **Évaluation Sommative (En fin de session)** :
   - Réalisation d'une étude de cas intégrative ou manipulation pratique chronométrée.
   - Évaluation via une **grille critériée**.
   - Objectif : Attester officiellement de l'acquisition des compétences visées.

---

## 2. Conception d'une Grille d'Évaluation Critériée

Pour évaluer objectivement sans biais subjectif :

| Compétence évaluée | Critère observable | Poids | Indicateur d'atteinte (Non Acquis / En Cours / Acquis) |
| :--- | :--- | :---: | :--- |
| **Sécurisation du Pod** | L'attribut `securityContext.runAsNonRoot` est configuré à `true`. | 25% | **Acquis** : Présent et testé / **Non Acquis** : Absent. |
| **Résilience du Déploiement** | Des sondes `livenessProbe` et `readinessProbe` adaptées sont définies. | 25% | **Acquis** : Chemins valides et délais cohérents / **En Cours** : Seule liveness présente. |
| **Gestion des Ressources** | `requests` et `limits` (CPU / RAM) sont renseignées et proportionnées. | 25% | **Acquis** : Présentes sans surdimensionnement. |
| **Exposition Réseau** | Un Service `ClusterIP` et une `NetworkPolicy` dédiée sont configurés. | 25% | **Acquis** : Isolation effective / **Non Acquis** : Tout le trafic ouvert. |

---

## 3. Conformité Qualité Formation (Indicateurs Qualiopi Clés)

Pour les organismes de formation et formateurs intervenant sous certification Qualiopi :

* **Indicateur 4 (Analyse du besoin)** : Recueil des attentes et prérequis en amont.
* **Indicateur 5 (Objectifs opérationnels)** : Définition d'objectifs évaluables et communiqués aux stagiaires.
* **Indicateur 8 (Positionnement)** : Évaluation initiale des acquis à l'entrée en formation.
* **Indicateur 11 (Évaluation des acquis)** : Mesure effective de l'atteinte des objectifs en fin de formation.
* **Indicateur 30 (Recueil des appréciations)** : Évaluation de la satisfaction à chaud (apprenants, formateur, commanditaire).
* **Indicateur 31 (Traitement des réclamations & améliorations)** : Prise en compte des feedbacks pour faire évoluer le contenu.
