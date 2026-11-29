# Lab 02 — Sécurité Infrastructure as Code avec Terraform

## Objectif

Terraform déploie l'infrastructure cloud qui héberge Kubernetes. Un cluster sécurisé sur une infrastructure mal configurée reste vulnérable : bucket S3 public, groupe de sécurité trop permissif, chiffrement désactivé — chacune de ces erreurs Terraform est exploitable.

tfsec et Checkov analysent le code Terraform avant `terraform apply` pour détecter ces erreurs. C'est le même principe que pour les manifestes Kubernetes : shift-left, corriger avant le déploiement.

Tu vas :
- Créer des configurations Terraform volontairement non sécurisées et les scanner
- Utiliser tfsec pour identifier les risques spécifiques cloud
- Utiliser Checkov pour une analyse multi-règles
- Corriger chaque erreur et valider avec un second scan
- Intégrer tfsec dans un pipeline CI/CD

La règle : **aucune infrastructure ne doit être provisionnée sans avoir passé une analyse statique de sécurité.**

---

## Étape 1 — Créer du code Terraform non sécurisé

**Objectif :** écrire du code Terraform volontairement non sécurisé pour observer ce que les scanners IaC détectent.

Crée le répertoire de travail :

```bash
mkdir -p /tmp/terraform-lab && cd /tmp/terraform-lab
```

Crée le répertoire `terraform/` qui contiendra le code à scanner :

```bash
mkdir -p terraform
```

Crée `terraform/main.tf` — une configuration AWS avec trois erreurs de sécurité intentionnelles :

```bash
cat > terraform/main.tf << 'HCL'
provider "aws" {
  region = "eu-west-1"
}

# Bucket S3 sans chiffrement ni blocage d'accès public
resource "aws_s3_bucket" "data" {
  bucket = "my-app-data-bucket"
}

# Groupe de sécurité ouvert à tout internet sur tous les ports
resource "aws_security_group" "web" {
  name = "web-sg"

  ingress {
    from_port   = 0
    to_port     = 65535
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# Base de données sans chiffrement et accessible depuis internet
resource "aws_db_instance" "app" {
  identifier          = "app-db"
  engine              = "mysql"
  instance_class      = "db.t3.micro"
  username            = "admin"
  password            = "plaintext-password-123"
  publicly_accessible = true
  storage_encrypted   = false
  skip_final_snapshot = true
  allocated_storage   = 20
}
HCL
```

> Ces trois ressources concentrent les erreurs les plus courantes en production réelle : S3 exposé, ports ouverts, base de données publique non chiffrée avec credentials en clair.

Vérifie la structure :

```bash
ls -lh terraform/
```

---

## Étape 2 — Installer tfsec et scanner

**Objectif :** utiliser tfsec pour identifier les mauvaises configurations Terraform avant qu'elles atteignent le cloud.

Installe tfsec :

```bash
sudo curl -L https://github.com/aquasecurity/tfsec/releases/latest/download/tfsec-linux-amd64 \
  -o /usr/local/bin/tfsec
sudo chmod +x /usr/local/bin/tfsec
tfsec --version
```

Lance le scan sur le répertoire `terraform/` :

```bash
cd /tmp/terraform-lab
tfsec terraform/
```

> Résultats attendus :
> - `CRITICAL` : RDS `publicly_accessible = true`
> - `CRITICAL` : RDS `storage_encrypted = false`
> - `HIGH` : Security group ouvert sur `0.0.0.0/0` tous ports
> - `HIGH` : S3 bucket sans chiffrement
> - `MEDIUM` : S3 sans blocage d'accès public

<details open>
<summary><strong>Point de contrôle — Pourquoi une base de données RDS publicly_accessible est-elle critique ?</strong></summary>

Choisir la bonne réponse :

- A) Cela augmente la latence des requêtes
- B) La base de données est directement accessible depuis internet — n'importe qui peut tenter de s'authentifier
- C) Cela viole les CGU AWS

<details>
<summary>Réponse</summary>

**B — accessible depuis internet.**

Une RDS `publicly_accessible = true` expose le port de base de données (3306 pour MySQL, 5432 pour PostgreSQL) directement sur internet. Sans restriction réseau supplémentaire, n'importe qui peut tenter des attaques par force brute sur les credentials. En production, les bases de données ne doivent jamais être accessibles depuis l'extérieur du VPC.

</details>
</details>

---

## Étape 3 — Corriger et rescanner

**Objectif :** appliquer les corrections recommandées par tfsec et valider que les violations disparaissent.

Crée `terraform/main-secure.tf` avec les trois ressources corrigées :

```bash
cat > terraform/main-secure.tf << 'HCL'
provider "aws" {
  region = "eu-west-1"
}

# S3 avec chiffrement AES256 et blocage complet de l'accès public
resource "aws_s3_bucket" "app_data" {
  bucket = "my-secure-app-data"
}

resource "aws_s3_bucket_server_side_encryption_configuration" "app_data" {
  bucket = aws_s3_bucket.app_data.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "app_data" {
  bucket                  = aws_s3_bucket.app_data.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "app_data" {
  bucket = aws_s3_bucket.app_data.id
  versioning_configuration {
    status = "Enabled"
  }
}

# Security group restreint : uniquement HTTPS entrant
resource "aws_security_group" "web" {
  name        = "web-sg"
  description = "Autoriser uniquement HTTPS entrant depuis internet"

  ingress {
    description = "HTTPS depuis internet"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Sortie vers internet"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}
HCL
```

Rescanne le répertoire et observe la réduction des violations :

```bash
tfsec terraform/
```

> Les erreurs CRITICAL (RDS public, S3 sans chiffrement) ont disparu. Seules subsistent des recommandations mineures.

---

## Étape 4 — Scanner avec Checkov

**Objectif :** compléter l'analyse avec Checkov pour couvrir les règles que tfsec ne détecte pas.

Installe Checkov :

```bash
pip3 install checkov
```

Scanne le fichier non sécurisé et observe les échecs :

```bash
checkov -f /tmp/terraform-lab/terraform/main.tf --framework terraform --compact 2>/dev/null | \
  grep -E "FAILED|Passed|Failed" | tail -5
```

Scanne le fichier sécurisé et compare :

```bash
checkov -f /tmp/terraform-lab/terraform/main-secure.tf --framework terraform --compact 2>/dev/null | \
  grep -E "FAILED|Passed|Failed" | tail -5
```

> Le fichier sécurisé doit avoir nettement moins d'échecs que le fichier initial.

<details open>
<summary><strong>Point de contrôle — Quelle est la différence entre tfsec et Checkov pour Terraform ?</strong></summary>

Choisir la bonne réponse :

- A) tfsec ne supporte que AWS, Checkov supporte tous les clouds
- B) tfsec est spécialisé Terraform avec des règles cloud très détaillées ; Checkov est multi-format mais couvre aussi bien Terraform
- C) Checkov remplace complètement tfsec depuis 2023

<details>
<summary>Réponse</summary>

**B — tfsec est spécialisé Terraform, Checkov est multi-format.**

tfsec produit des résultats très détaillés pour Terraform avec des liens directs vers la documentation de remédiation cloud. Checkov couvre un spectre plus large (Terraform, K8s, Dockerfile, ARM, CloudFormation) ce qui en fait l'outil privilégié pour les pipelines multi-technologie. Les deux s'utilisent souvent en parallèle.

</details>
</details>

---

## Étape 5 — Créer le dépôt et intégrer dans un pipeline CI/CD

**Objectif :** créer un dépôt GitHub, y placer le fichier Terraform sécurisé, configurer le pipeline CI, et observer les résultats dans GitHub Actions.

### Créer le dépôt GitHub

- Aller sur [github.com/new](https://github.com/new)
- Nom : `terraform-security-lab`
- Visibilité : Public
- Initialiser avec un README
- Cliquer **Create repository**

### Configurer Git et les credentials

```bash
git config --global user.name "ton-username"
git config --global user.email "ton-email@example.com"
git config --global credential.helper store
nano ~/.git-credentials
```

Ajoute cette ligne :

```
https://ton-username:ghp_tonTokenIci@github.com
```

### Cloner et structurer le dépôt

```bash
git clone https://github.com/<TON_USERNAME>/terraform-security-lab.git
cd terraform-security-lab
mkdir terraform
```

Copie uniquement le fichier sécurisé dans le dépôt :

```bash
cp /tmp/terraform-lab/terraform/main-secure.tf terraform/main.tf
```

### Créer le workflow CI

```bash
mkdir -p .github/workflows
```

Crée `.github/workflows/terraform-scan.yml` — pipeline complet et commenté :

```yaml
name: Scan sécurité Terraform

on:
  push:
    branches: ["main"]

jobs:
  tfsec:
    runs-on: ubuntu-latest
    steps:
      - name: Checkout code
        uses: actions/checkout@v4

      - name: Installer tfsec
        run: |
          # Télécharge tfsec depuis GitHub releases
          curl -sSL https://github.com/aquasecurity/tfsec/releases/latest/download/tfsec-linux-amd64 \
            -o /usr/local/bin/tfsec
          chmod +x /usr/local/bin/tfsec

      - name: Scanner le répertoire terraform/
        run: |
          # Scan complet — affiche toutes les violations sans bloquer
          tfsec terraform/

      - name: Vérifier le code de sortie pour CRITICAL
        run: |
          # Bloque le pipeline si des violations CRITICAL sont détectées
          tfsec terraform/ --minimum-severity CRITICAL --exit-code 1
          echo "✅ Aucune issue CRITICAL détectée — pipeline autorisé à continuer"
```

### Pousser et observer le pipeline

```bash
git add .
git commit -m "feat: add terraform config + CI security scan"
git push origin main
```

Va dans **GitHub → ton dépôt → onglet Actions** pour observer l'exécution. Si tfsec détecte des CRITICAL, le pipeline échoue.

> **Test du gate :** dans `terraform/main.tf`, change `block_public_acls = true` en `false`, pousse, et observe que le pipeline échoue sur l'étape tfsec. Corrige et repousse pour le voir passer.

---

## Nettoyage

```bash
rm -rf /tmp/terraform-lab
```

## Ce qui vient de se passer

Tu as créé une configuration Terraform avec des erreurs de sécurité courantes (RDS public, S3 non chiffré, security group ouvert), les as détectées avec tfsec et Checkov, puis corrigées. Les mêmes outils peuvent être intégrés en CI/CD pour bloquer chaque PR qui introduit une régression.

---

## Points clés

- Terraform déploie ≠ infrastructure sécurisée — les erreurs de config sont silencieuses
- tfsec détecte les risques avant `terraform apply` avec des règles cloud spécifiques
- RDS `publicly_accessible`, S3 sans chiffrement, security groups ouverts = risques critiques immédiats
- Les credentials ne doivent jamais apparaître en clair dans le code Terraform
- Les pipelines CI/CD enforçent les contrôles sur chaque contribution
