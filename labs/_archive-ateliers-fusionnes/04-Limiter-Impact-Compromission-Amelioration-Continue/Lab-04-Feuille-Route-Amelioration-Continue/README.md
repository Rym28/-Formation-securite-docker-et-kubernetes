# Lab 04 — Feuille de route d'amélioration continue


---

## Objectif

Construire une feuille de route structurée pour améliorer la sécurité d'un environnement Docker/Kubernetes de façon incrémentale, mesurable et pérenne.

---

## Partie A — Modèle de maturité sécurité

La maturité sécurité d'un cluster Kubernetes se décompose en 4 niveaux :

| Niveau | État | Caractéristiques |
|---|---|---|
| 0 — Initial | Cluster brut | Pas de politiques, tout est permis, images `:latest` |
| 1 — Structuré | Contrôles basiques | RBAC activé, namespaces, quelques NetworkPolicies |
| 2 — Géré | Contrôles enforçés | Gatekeeper, PSA, scan CI/CD, audit logs |
| 3 — Optimisé | Continuous security | Audit automatisé, Falco, réponse aux incidents, KPIs |

### Étape 1 — Évaluer le niveau actuel

**Objectif**: Avoir une photo instantanée du cluster pour savoir où tu en es.  

On collecte des métriques brutes :  

- RBAC activé ou non  
- Nombre de namespaces applicatifs  
- NetworkPolicies existantes  
- Pods sans limites de ressources  

On obtient un niveau de maturité actuel (par exemple 1 à 2) et on identifie les gaps.  

C’est essentiellement une **analyse ponctuelle**, qui te permet de connaître ton état initial avant d’implémenter des mesures de sécurité.

Vérifier si RBAC est disponible :

```bash
# Vérifie si RBAC est activé dans le cluster
RBAC=$(kubectl api-versions | grep -c "rbac.authorization.k8s.io" || echo 0)
echo "RBAC disponible : $([[ $RBAC -gt 0 ]] && echo OUI || echo NON)"

# Compte le nombre de namespaces applicatifs en excluant les namespaces système
NS=$(kubectl get ns --no-headers | grep -v "kube-\|default\|flannel\|gatekeeper" | wc -l)
echo "Namespaces applicatifs : $NS"

# Compte le nombre de NetworkPolicies actives dans tous les namespaces
NP=$(kubectl get networkpolicies -A --no-headers 2>/dev/null | wc -l)
echo "NetworkPolicies : $NP"

# Liste les pods n'ayant pas de limites de ressources CPU/mémoire et affiche un aperçu
kubectl get pods -A -o json | python3 -c "
import json, sys
data = json.load(sys.stdin)
no_limits = [
    p['metadata']['namespace'] + '/' + p['metadata']['name']
    for p in data['items']
    for c in p['spec']['containers']
    if not c.get('resources', {}).get('limits')
]
print(f'Pods sans limites : {len(no_limits)}')
"
```

> Ces quatre métriques forment le diagnostic initial du niveau de maturité du cluster.

<details>
<summary><strong>Résultat type après les labs précédents</strong></summary>

```
RBAC disponible : OUI
Namespaces applicatifs : 3
NetworkPolicies : 2
Gatekeeper pods : 2
Namespaces avec PSA : 3
Falco pods : 0      ← à déployer (module 03)
Pods monitoring : 0 ← à déployer (module 03)
```

Niveau actuel estimé : **1 à 2**. Les labs suivants permettent d'atteindre le niveau 3.

</details>

---

## Partie B — Définir des KPIs mesurables

Les KPIs permettent de suivre la progression et de détecter les régressions.

### KPIs recommandés

| KPI | Formule | Objectif | Fréquence |
|---|---|---|---|
| Conformité CIS | `PASS / total * 100` | ≥ 85% | Hebdomadaire |
| CVE critiques ouverts | Nombre de CVE CRITICAL non corrigées > 7j | = 0 | Quotidien |
| Images avec tag `:latest` | Nombre de pods utilisant `:latest` | = 0 | Continu (Gatekeeper) |
| Pods en root | Nombre de pods sans `runAsNonRoot` | = 0 | Hebdomadaire |
| Namespaces sans NetworkPolicy | Nombre de NS applicatifs sans deny-all | = 0 | Hebdomadaire |
| MTTR incidents sécurité | Temps moyen de remédiation | < 4h (critical) | Par incident |
| Score Trivy moyen | CVE HIGH/CRITICAL par image | ≤ 5 | Par build |

### Étape 1 — Implémenter le calcul des KPIs

**Objectif** :Transformer les métriques brutes en indicateurs mesurables et répétables pour suivre la sécurité.

Les KPIs sont des objectifs précis, par exemple :  

- % de conformité CIS ≥ 85%  
- Pods tournant en root = 0  
- Namespaces sans NetworkPolicy = 0  

On automatise le calcul via un script Python/Bash :  

- Vérifie les images utilisant le tag `:latest`  
- Compte les namespaces avec NetworkPolicy  
- Vérifie que Gatekeeper, Falco et les pods de monitoring tournent  

**Résultat :** un tableau de bord clair avec **OK / WARN / FAIL** pour chaque KPI,  
permettant de suivre la progression dans le temps.

```bash
# Script de calcul des KPIs principaux
python3 << 'PYEOF'
import subprocess, json

def run(cmd):
    try:
        r = subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=10)
        return r.stdout.strip()
    except:
        return ""

print("=" * 50)
print("  Tableau de bord KPIs Sécurité")
print("=" * 50)

# KPI 1 : Pods utilisant :latest
latest = run("kubectl get pods -A -o jsonpath='{range .items[*]}{.spec.containers[*].image}{\"\\n\"}{end}' 2>/dev/null | grep ':latest' | wc -l")
print(f"[{'OK' if latest == '0' else 'FAIL'}] Images :latest en production : {latest} (objectif: 0)")

# KPI 2 : Namespaces sans NetworkPolicy
all_ns = run("kubectl get ns --no-headers 2>/dev/null | grep -v 'kube-\\|default\\|flannel\\|gatekeeper' | wc -l")
ns_with_np = run("kubectl get networkpolicies -A --no-headers 2>/dev/null | awk '{print $1}' | sort -u | wc -l")
print(f"[{'OK' if int(ns_with_np or 0) >= int(all_ns or 0) else 'WARN'}] NS avec NetworkPolicy : {ns_with_np}/{all_ns}")

# KPI 3 : Gatekeeper actif
gk = run("kubectl get pods -n gatekeeper-system --no-headers 2>/dev/null | grep Running | wc -l")
print(f"[{'OK' if int(gk or 0) > 0 else 'FAIL'}] Gatekeeper pods Running : {gk}")

# KPI 4 : Falco actif
fa = run("kubectl get pods -n falco --no-headers 2>/dev/null | grep Running | wc -l")
print(f"[{'OK' if int(fa or 0) > 0 else 'WARN'}] Falco pods Running : {fa}")

# KPI 5 : Monitoring actif
mon = run("kubectl get pods -n monitoring --no-headers 2>/dev/null | grep Running | wc -l")
print(f"[{'OK' if int(mon or 0) > 0 else 'WARN'}] Monitoring pods Running : {mon}")

print("=" * 50)
PYEOF
```

<details>
<summary><strong>Résultat attendu</strong></summary>

```
==================================================
  Tableau de bord KPIs Sécurité
==================================================
[OK]   Images :latest en production : 0
[OK]   NS avec NetworkPolicy : 3/3
[OK]   Gatekeeper pods Running : 2
[WARN] Falco pods Running : 0
[WARN] Monitoring pods Running : 0
==================================================
```

Les WARN indiquent les gaps à combler dans la feuille de route.

</details>

---

## Partie C — La feuille de route en 6 phases

### Phase 1 — Évaluation et quick wins (Semaine 1)

```
Audit CIS avec kube-bench → score baseline
Désactiver l'automount SA pour tous les namespaces applicatifs
Appliquer les labels PSA sur tous les namespaces
Corriger les CVE CRITICAL dans les images (mise à jour des base images)
Activer les audit logs Kubernetes
```

### Phase 2 — Segmentation réseau (Semaines 2-3)

```
Déployer les NetworkPolicies deny-all dans chaque namespace
Ouvrir uniquement les flux nécessaires (documenter chaque règle)
Valider avec des tests de connectivité (curl entre pods)
Documenter la matrice de flux autorisés
```

### Phase 3 — Enforcement des workloads (Semaine 4)

```
Installer OPA Gatekeeper + 3 politiques minimum
Ajouter securityContext sur tous les Deployments
Définir resources.limits sur tous les conteneurs
Activer readOnlyRootFilesystem + drop ALL capabilities
```

### Phase 4 — Pipeline CI/CD sécurisé (Semaines 5-6)

```
Intégrer SAST (Bandit/Semgrep) avant build
Intégrer SCA (Safety) avant build
Scan Trivy — bloquer si HIGH/CRITICAL
SBOM généré à chaque build (90 jours de rétention)
Signature Cosign keyless — vérification avant déploiement
```

### Phase 5 — Observabilité et détection (Semaines 7-8)

```
Déployer Falco avec règles personnalisées
Déployer kube-prometheus-stack
Configurer les alertes sur les comportements anormaux
Intégrer Loki pour la centralisation des logs
```

### Phase 6 — Amélioration continue (Continu)

```
Audit CIS hebdomadaire automatisé (CronJob)
Revue mensuelle des RBAC et des NetworkPolicies
Mise à jour trimestrielle de Kubernetes (max 1 version de retard)
Formation équipe — revue des nouvelles CVE critiques
Exercices de réponse aux incidents (tabletop)
```

**Objectif :** formaliser le plan d'amélioration continue dans un ConfigMap Kubernetes versionnable.

```bash
kubectl apply -f - << 'YAML'
apiVersion: v1
kind: ConfigMap
metadata:
  name: security-roadmap
  namespace: kube-system
  labels:
    type: security-documentation
data:
  current-phase: "3"
  baseline-cis-score: "68%"
  target-cis-score: "85%"
  next-actions: |
    1. Appliquer OPA Gatekeeper sur namespace production
    2. Corriger CVE HIGH dans image webapp:v1.2
    3. Ajouter NetworkPolicy pour namespace data-processing
    4. Configurer Falco custom rules
  last-audit: "2026-03-21"
  next-audit: "2026-03-28"
YAML

kubectl get configmap security-roadmap -n kube-system -o yaml
```

<details>
<summary><strong>Utilité du ConfigMap de roadmap</strong></summary>

Stocker la feuille de route dans Kubernetes comme ConfigMap permet :
- De la versionner avec le code (GitOps)
- De la consulter depuis n'importe quelle machine avec kubectl
- De l'intégrer dans un dashboard (Grafana, kubectl plugin)

En production, utiliser un outil dédié comme JIRA, Linear ou GitHub Projects pour le suivi.

</details>

---

## Points clés

- Un modèle de maturité en 4 niveaux permet de positionner le cluster et de définir la progression
- Les KPIs rendent la sécurité mesurable — ce qui n'est pas mesuré ne s'améliore pas
- La feuille de route en 6 phases permet une amélioration incrémentale sans interruption de service
- Automatiser les audits garantit une surveillance continue indépendante des contraintes humaines

## Nettoyage

Ce lab ne crée pas de ressources temporaires — il s'agit d'un document de référence et de planification.

