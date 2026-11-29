# Ingénierie Pédagogique & Définition des Objectifs

## 1. La Démarche ADDIE

Le modèle ADDIE est la colonne vertébrale de l'ingénierie pédagogique :

```mermaid
flowchart LR
    A["Analyse"] --> D1["Design / Conception"]
    D1 --> D2["Développement"]
    D2 --> I["Implémentation / Animation"]
    I --> E["Évaluation"]
    E -.-> A
```

1. **Analyse (A)** :
   - Qui sont les apprenants (prérequis, niveau de départ, métiers) ?
   - Quel est l'écart de performance à combler ?
   - Quelles sont les contraintes (durée, budget, présentiel vs distanciel, outils informatiques) ?
2. **Design / Conception (D)** :
   - Formulation des objectifs pédagogiques généraux et opérationnels.
   - Structuration de l'architecture pédagogique (macro-progression en modules).
   - Choix de la stratégie pédagogique et des modalités d'évaluation.
3. **Développement (D)** :
   - Rédaction du conducteur pédagogique détaillé (minutage, consignes, matériels).
   - Création des supports (slides, polycopiés, labs, quiz, fiches récapitulatives).
4. **Implémentation (I)** :
   - Déploiement de la session de formation avec les apprenants.
   - Animation, ajustement au rythme du groupe.
5. **Évaluation (E)** :
   - Mesure de l'atteinte des objectifs (à chaud, à froid, mesure d'impact).
   - Rétroaction sur le dispositif et amélioration continue.

---

## 2. Formulation des Objectifs Pédagogiques Opérationnels

Un objectif pédagogique opérationnel décrit ce que l'apprenant **sera capable de faire** à la fin de la formation.

### Règle d'or : Formule de Mager
Un bon objectif contient :
1. **Un verbe d'action univoque** (issu de la taxonomie de Bloom).
2. **Les conditions de réalisation** ("À partir d'un cluster Kubernetes...", "À l'aide de la documentation...").
3. **Les critères de réussite acceptables** ("En moins de 15 minutes", "Sans erreur de syntaxe", "Conforme aux normes de sécurité").

❌ **À éviter (Verbes flous)** :
- "Comprendre Kubernetes"
- "Savoir déployer un conteneur"
- "Connaître les bonnes pratiques"

✔️ **À privilégier (Verbes observables et mesurables)** :
- "Rédiger un manifest Deployment Kubernetes respectant les contraintes de sécurité non-root."
- "Diagnostiquer la cause d'un pod en état `CrashLoopBackOff` à l'aide des commandes `kubectl logs` et `kubectl describe`."
- "Configurer une NetworkPolicy bloquant le trafic inter-namespaces non sollicité."
