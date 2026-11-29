# VOLONTAIREMENT NON SÉCURISÉ — démonstration
# Infrastructure AWS d'un environnement campus-app (analyse statique uniquement, jamais appliquée)

terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "5.70.0"
    }
  }
}

provider "aws" {
  region = "us-east-1"
}

variable "ami_id" {
  description = "AMI Ubuntu des noeuds Kubernetes"
  type        = string
  default     = "ami-00000000000000000" # factice
}

# 1. Groupe de sécurité des noeuds : tous les ports TCP ouverts à Internet
resource "aws_security_group" "campus_nodes" {
  name        = "campus-nodes-sg"
  description = "Noeuds du cluster campus"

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

# 2. Noeud du cluster : disque racine non chiffré, IMDSv1 autorisé, IP publique
resource "aws_instance" "campus_node" {
  ami                         = var.ami_id
  instance_type               = "t3.medium"
  vpc_security_group_ids      = [aws_security_group.campus_nodes.id]
  associate_public_ip_address = true

  metadata_options {
    http_tokens = "optional"
  }

  root_block_device {
    volume_size = 30
    encrypted   = false
  }

  tags = {
    Name = "campus-k8s-node"
  }
}

# 3. Volume des données PostgreSQL (candidatures, données personnelles) : non chiffré
resource "aws_ebs_volume" "campus_pgdata" {
  availability_zone = "us-east-1a"
  size              = 20
  encrypted         = false
}

# 4. Bucket des sauvegardes pg_dump : ni chiffrement, ni blocage d'accès public
resource "aws_s3_bucket" "campus_backups" {
  bucket = "campus-backups-exemple-factice"
}

# 5. Base PostgreSQL managée : publique, non chiffrée, mot de passe en clair
resource "aws_db_instance" "campus_db" {
  identifier          = "campus-db"
  engine              = "postgres"
  engine_version      = "16.4"
  instance_class      = "db.t3.micro"
  allocated_storage   = 20
  db_name             = "campus"
  username            = "campus"
  password            = "campus_secure_password"
  publicly_accessible = true
  storage_encrypted   = false
  skip_final_snapshot = true
}
