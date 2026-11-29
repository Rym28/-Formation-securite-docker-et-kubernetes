# Méthodes Pédagogiques Actives & Ateliers

## 1. Panorama des Méthodes Pédagogiques

| Méthode | Rôle de l'apprenant | Activité typique | Rétention estimée |
| :--- | :--- | :--- | :--- |
| **Affirmative (Expositive)** | Écoute / Reçoit | Diaporama descendant, lecture | 10% - 20% |
| **Interrogative** | Répond / Déduit | Questions guidées (maïeutique) | 30% - 50% |
| **Démonstrative** | Observe puis reproduit | Live coding, manipulation guidée | 50% - 65% |
| **Active / Expérientielle** | Expérimente, résout, produit | TP fil rouge, simulation, hackathon | 75% - 90% |

---

## 2. Formats d'Ateliers Collaboratifs Clés

### A. La Méthode Jigsaw (Le Puzzle d'Experts)
Parfait pour assimiler un sujet dense et technique sans exposé magistral lourd.
1. **Étape 1 : Groupes d'origine** (Ex: 4 groupes de 3 personnes).
2. **Étape 2 : Séparation en Groupes d'Experts** :
   - Expert A travaille sur le Sujet 1 (ex: *Ingress & Services*).
   - Expert B travaille sur le Sujet 2 (ex: *ConfigMaps & Secrets*).
   - Expert C travaille sur le Sujet 3 (ex: *Persistent Volumes*).
   Chaque table d'experts approfondit son thème pendant 20 minutes.
3. **Étape 3 : Retour dans le groupe d'origine** :
   Chaque expert restitue et enseigne son domaine à ses 2 pairs.
4. **Validation collective** : Mini-défi nécessitant la combinaison des 3 sujets.

### B. Le World Café
Idéal pour confronter des pratiques et générer des solutions à des problèmes complexes :
- 3 tables avec 3 questions distinctes.
- Un "hôte de table" reste fixe à sa table.
- Les autres participants tournent de table en table toutes les 15 minutes.
- L'hôte résume ce qui a été dit aux nouveaux arrivants, qui complètent.
- Restitution plénière des 3 hôtes.

### C. La Méthode des Erreurs Volontaires (Reverse Debugging)
- Le formateur fournit un code, une configuration ou un manifest intentionnellement corrompu (ex: mauvaises sondes liveness, indentation YAML invalide, droits RBAC excessifs).
- Consigne : En binôme, identifier les 5 failles, expliquer pourquoi elles sont dangereuses et proposer la version corrigée.
- *Bénéfice* : Développe l'esprit critique et l'analyse diagnostique (niveau 4 Bloom).
