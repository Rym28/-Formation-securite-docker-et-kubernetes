# Lab 05 – Analyse des vulnérabilités avec Trivy


## Objectif

Chaque image Docker est un assemblage de dizaines ou centaines de paquets – du système d'exploitation, des runtimes, des bibliothèques. Chacun de ces paquets peut avoir des vulnérabilités connues (CVE – Common Vulnerabilities and Exposures). Ces vulnérabilités sont publiques, documentées, et souvent exploitées.

Le problème : tu ne peux pas inspecter manuellement des centaines de paquets. Tu as besoin d'un outil qui le fait automatiquement, à chaque build, avant que l'image parte en production.

Trivy est ce scanner. Il analyse les couches d'une image, identifie tous les paquets présents, les compare à des bases de données de CVE (NVD, GitHub Advisory, etc.), et produit un rapport structuré avec la sévérité, le paquet concerné, la version fixée, et un lien vers le détail de la vulnérabilité.

Dans ce lab, tu vas :
- Scanner des images réelles (node:18, alpine, une image applicative) et analyser les résultats
- Comprendre les niveaux de sévérité CVSS : LOW, MEDIUM, HIGH, CRITICAL – et ce qu'ils signifient concrètement
- Apprendre à filtrer, prioriser et agir sur les vulnérabilités trouvées
- Configurer Trivy pour bloquer un pipeline CI/CD si des vulnérabilités critiques sont détectées
- Comprendre la différence entre une CVE dans une bibliothèque directe et une transitive
- Intégrer Trivy dans un workflow GitHub Actions pour un scan automatique à chaque commit

La règle : **une image non scannée est une image dont tu ne connais pas l'état de sécurité. En production, c'est inacceptable.**

---

## Étape 1 – Premier scan : une image populaire

**Objectif :** découvrir combien de vulnérabilités une image officielle et maintenue peut contenir.

```bash
trivy image python:3.11
```

Trivy télécharge sa base de données de vulnérabilités (au premier run) puis analyse l'image.

<details open>
<summary><strong>Point de contrôle – Combien de vulnérabilités Trivy trouve-t-il ?</strong></summary>

Choisir la bonne réponse :

- A) 0 à 5 – les images officielles sont maintenues et sécurisées
- B) 10 à 50 – quelques vulnérabilités connues mais gérées
- C) 50 à 500+ – des centaines de packages OS avec des CVE connues

<details>
<summary>Réponse</summary>

**C – souvent 100+ vulnérabilités.**

Même les images officielles maintenues contiennent des packages OS Debian/Ubuntu qui accumulent des CVE. Ce n'est pas forcément un problème critique (beaucoup sont LOW ou MEDIUM), mais ça illustre pourquoi le scan est indispensable.

</details>
</details>

---

## Étape 2 – Filtrer par sévérité

**Objectif :** apprendre à concentrer l'analyse sur les vulnérabilités les plus critiques et comprendre l'échelle de sévérité CVSS.

```bash
trivy image --severity HIGH,CRITICAL python:3.11
```

<details open>
<summary><strong>Point de contrôle – Que signifie HIGH vs CRITICAL ?</strong></summary>

Choisir la bonne réponse :

- A) CRITICAL = bug grave, HIGH = bug mineur – la distinction est surtout cosmétique
- B) CRITICAL = exploitable à distance sans authentification. HIGH = exploitable avec conditions
- C) CRITICAL = patch disponible. HIGH = pas encore de patch

<details>
<summary>Réponse</summary>

**B – CRITICAL signifie exploitable à distance sans authentification.**

Le score CVSS classe les vulnérabilités de 0 à 10 :
- CRITICAL (9.0-10.0) : exploitable à distance, sans authentification, avec impact maximal
- HIGH (7.0-8.9) : exploitable avec des conditions particulières
- MEDIUM (4.0-6.9) : exploitable mais avec des limitations significatives
- LOW (0.1-3.9) : impact limité ou conditions d'exploitation très complexes

En pratique : bloquer sur CRITICAL et HIGH, surveiller MEDIUM.

</details>
</details>

---

## Étape 3 – Comparer les profils de vulnérabilités

**Objectif :** mesurer l'impact du choix de l'image de base sur le nombre de CVE — Debian vs Alpine.

```bash
echo "Python 3.11 (Debian):" && \
trivy image --severity HIGH,CRITICAL --quiet --format json python:3.11 | jq '[.Results[].Vulnerabilities[]? | .Severity] | group_by(.) | map({severity: .[0], count: length})' && \
echo "Python 3.11 Alpine:" && \
trivy image --severity HIGH,CRITICAL --quiet --format json python:3.11-alpine | jq '[.Results[].Vulnerabilities[]? | .Severity] | group_by(.) | map({severity: .[0], count: length})'
```

<details open>
<summary><strong>Point de contrôle – Alpine a-t-il moins de vulnérabilités ?</strong></summary>

Choisir la bonne réponse :

- A) Non – Alpine a autant de CVE que l'image complète
- B) Oui – Alpine a significativement moins de packages et donc moins de CVE
- C) Alpine a moins de CVE mais des CVE plus critiques

<details>
<summary>Réponse</summary>

**B – Alpine a significativement moins de CVE.**

Alpine est basé sur musl libc et busybox – des implémentations minimalistes avec moins de code et donc moins de surface d'attaque. Là où `python:3.11` peut avoir 200+ vulnérabilités, `python:3.11-alpine` en a souvent moins de 20.

</details>
</details>

---

## Étape 4 – Mode strict : bloquer sur CVE critiques

**Objectif :** utiliser `--exit-code 1` pour transformer Trivy en gate de sécurité — comprendre comment un scan bloque un pipeline CI/CD.

```bash
# Exit code 1 si des CVE HIGH ou CRITICAL existent – parfait pour les pipelines CI/CD
trivy image --severity HIGH,CRITICAL --exit-code 1 python:3.11-alpine
echo "Code de sortie : $?"
```

<details open>
<summary><strong>Point de contrôle – Pourquoi --exit-code 1 est important dans un pipeline ?</strong></summary>

Choisir la bonne réponse :

- A) Ce n'est pas important – le rapport suffit, on peut corriger plus tard
- B) Il fait échouer le pipeline si des CVE critiques sont présents – l'image ne peut pas être déployée
- C) Il désactive les autres scans pour aller plus vite

<details>
<summary>Réponse</summary>

**B – il fait échouer le pipeline.**

Dans un pipeline CI/CD, si Trivy retourne exit code 1, l'étape de build échoue. L'image n'est pas poussée vers le registre. Le déploiement n'a pas lieu. C'est la mise en pratique du principe "shift-left security" : bloquer les vulnérabilités au plus tôt dans le cycle de développement.

</details>
</details>

---

## Étape 5 – Générer un rapport JSON

**Objectif :** produire un rapport structuré parseable automatiquement et apprendre à extraire les informations clés.

Générer le rapport JSON de `python:3.11-alpine` :

```bash
trivy image --format json python:3.11-alpine > trivy-report.json
```

> Le fichier `trivy-report.json` contient l'intégralité des CVE avec leurs métadonnées (CVE ID, sévérité, version fixée, description).

Parser le rapport et afficher un résumé par sévérité :

```bash
cat trivy-report.json | python3 -c "
import json, sys
data = json.load(sys.stdin)
total = sum(len(r.get('Vulnerabilities', []) or []) for r in data.get('Results', []))
print(f'Total vulnérabilités : {total}')
by_sev = {}
for r in data.get('Results', []):
    for v in (r.get('Vulnerabilities') or []):
        s = v.get('Severity', 'UNKNOWN')
        by_sev[s] = by_sev.get(s, 0) + 1
for sev in ['CRITICAL','HIGH','MEDIUM','LOW']:
    print(f'  {sev}: {by_sev.get(sev, 0)}')
"
```

> Ce script Python lit le JSON Trivy et groupe les CVE par sévérité — utile pour automatiser les rapports dans un pipeline.

---

## Étape 6 – Intégrer Trivy dans un pipeline CI/CD : gate de sécurité

**Objectif :** construire un workflow GitHub Actions qui bloque automatiquement le pipeline si des CVE critiques sont détectées dans l'image.

L'objectif de cette étape est de comprendre comment Trivy s'intègre dans un pipeline GitHub Actions comme **gate de sécurité** : le pipeline s'arrête si des CVE CRITICAL ou HIGH sont détectées.

> **Périmètre de ce lab :** on s'arrête au scan. Le push de l'image est couvert dans le Lab 07 — Atelier Pipeline Complet.

La logique :

```
build → scan Trivy (rapport) → gate (CRITICAL/HIGH ?) → STOP si oui / continuer si non
```

### Préparer le dépôt GitHub

Avant d'écrire le pipeline, tu as besoin d'un dépôt GitHub avec le code à scanner.

**1 — Créer un Personal Access Token GitHub**

1. Va sur [github.com](https://github.com) → ton profil → **Settings**
2. Dans le menu gauche → **Developer settings** → **Personal access tokens** → **Tokens (classic)**
3. Clique **Generate new token (classic)**
4. Nom : `trivy-lab-token`, expiration : 7 jours
5. Coche **toutes les cases** pour avoir accès complet (repo, workflow, packages, etc.)
6. Clique **Generate token** — copie le token immédiatement, il ne s'affiche qu'une seule fois

**2 — Configurer Git sur l'EC2 pour utiliser le token**

Configure ton identité Git :

```bash
git config --global user.name "<TON_USERNAME>"
git config --global user.email "<TON_EMAIL>"
```

Stocke le token dans les credentials Git pour ne pas avoir à le retaper :

```bash
git config --global credential.helper store
nano ~/.git-credentials
```

Ajoute cette ligne dans le fichier (remplace les valeurs) :

```
https://<TON_USERNAME>:<TON_TOKEN>@github.com
```

Exemple :

```
https://HafedhGUENICHI:ghp_1234567890abcdef@github.com
```

> ⚠️ Pas d'espaces, tout sur une seule ligne. Sauvegarde avec `Ctrl+O` → `Entrée` → `Ctrl+X`.

**3 — Créer le dépôt et le cloner**

Crée un nouveau dépôt sur [github.com](https://github.com) → **New repository**, nomme-le `trivy-lab`, coche **Add a README**, puis clique **Create repository**.

Clone-le sur l'EC2 :

```bash
git clone https://github.com/<TON_USERNAME>/trivy-lab.git
cd trivy-lab
```

Crée un Dockerfile minimal pour que le pipeline ait quelque chose à scanner :

```bash
cat > Dockerfile << 'EOF'
FROM python:3.12-alpine
WORKDIR /app
COPY . .
CMD ["python", "-c", "print('ok')"]
EOF
```

Crée la structure du workflow :

```bash
mkdir -p .github/workflows
```

Pousse ces fichiers sur `main` :

```bash
git add .
git commit -m "init: add Dockerfile and workflow structure"
git push origin main
```

### Job GitHub Actions — scan uniquement, sans push

Crée le fichier `.github/workflows/trivy-scan.yml` dans ton dépôt. Le pipeline se déclenche sur chaque push sur `main`, construit l'image, génère un rapport complet, puis bloque si des CVE CRITICAL ou HIGH sont détectées :

```yaml
name: Trivy — Scan de sécurité image

on:
  push:
    branches: [main]

jobs:
  trivy-scan:
    runs-on: ubuntu-latest
    permissions:
      contents: read

    steps:
      - name: Checkout
        uses: actions/checkout@v4

      # Trivy n'est pas préinstallé sur les runners GitHub — installation via apt
      - name: Install Trivy
        run: |
          sudo apt-get update
          sudo apt-get install -y wget apt-transport-https gnupg lsb-release
          wget -qO - https://aquasecurity.github.io/trivy-repo/deb/public.key | sudo apt-key add -
          echo deb https://aquasecurity.github.io/trivy-repo/deb $(lsb_release -sc) main | sudo tee /etc/apt/sources.list.d/trivy.list
          sudo apt-get update
          sudo apt-get install -y trivy

      - name: Build de l'image (locale uniquement — pas de push)
        run: docker build -t app:${{ github.sha }} .

      # Scan 1 : génère le rapport complet sans bloquer
      # exit-code 0 → le job continue même si des CVE existent
      # Objectif : toujours avoir un rapport disponible pour investigation
      - name: Scan Trivy – rapport table
        run: |
          trivy image \
            --format table \
            --output trivy-report.txt \
            --exit-code 0 \
            app:${{ github.sha }}

      # Scan 2 : gate de sécurité — bloque si CVE CRITICAL ou HIGH
      # exit-code 1 → le job échoue ici, les étapes suivantes sont annulées
      - name: Gate sécurité – bloquer si CRITICAL ou HIGH
        run: |
          trivy image \
            --severity CRITICAL,HIGH \
            --exit-code 1 \
            --format table \
            app:${{ github.sha }}

      # Upload du rapport — s'exécute toujours, même si le gate a bloqué
      - name: Upload rapport Trivy
        uses: actions/upload-artifact@v4
        if: always()
        with:
          name: trivy-report-${{ github.sha }}
          path: trivy-report.txt
          retention-days: 30
```

> **Pourquoi deux scans séparés ?**
> Le premier (`exit-code 0`) génère le rapport — toujours disponible pour investigation. Le second (`exit-code 1`) est le gate : si des CVE critiques existent, le job échoue **ici**. Le push (Lab 07) ne s'exécute jamais car il dépend de ce job.

<details open>
<summary><strong>Point de contrôle – Que se passe-t-il si le gate échoue ?</strong></summary>

Choisir la bonne réponse :

- A) Le pipeline s'arrête, aucune étape suivante ne s'exécute, mais le rapport est toujours uploadé
- B) Le pipeline s'arrête et le rapport n'est pas disponible
- C) Le pipeline continue avec un avertissement

<details>
<summary>Réponse</summary>

**A — le pipeline s'arrête, le rapport reste disponible.**

`if: always()` sur l'étape Upload garantit qu'elle s'exécute indépendamment du résultat des étapes précédentes. Le rapport JSON est donc toujours disponible dans les artifacts GitHub Actions, même quand le gate a bloqué. C'est essentiel pour l'investigation : on sait exactement quelles CVE ont causé le blocage.

</details>
</details>


## Nettoyage

```bash
docker rmi app-vuln:test app-secure:test 2>/dev/null || true
rm -f /tmp/trivy-atelier/trivy-report.json
```

## Ce qui vient de se passer

Tu as utilisé Trivy pour voir ce qu'il y a vraiment dans une image, configuré un pipeline CI/CD qui bloque le push si des CVE CRITICAL ou HIGH sont détectées, puis vécu le cycle complet : image vulnérable → détection → correction → validation. Le gate Trivy est désormais le gardien entre le build et le registre.

---

## Points clés

- Trivy scanne les packages OS, les bibliothèques applicatives et les secrets dans les images
- La sévérité CVSS classe les vulnérabilités de LOW à CRITICAL selon leur exploitabilité
- `--exit-code 1` transforme Trivy en gate de sécurité — le push n'a pas lieu si des CVE critiques existent
- Séparer scan rapport (exit-code 0) et gate (exit-code 1) dans le pipeline garantit un artifact même en cas de blocage
- Les images Alpine ont systématiquement moins de CVE que les images Debian/Ubuntu complètes
- Le scan doit se répéter sur les images en production — pas seulement au build (nouvelles CVE publiées après déploiement)
