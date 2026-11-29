# Infrastructure AWS campus-app — version corrigée (analyse statique uniquement)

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

variable "admin_cidr" {
  description = "Réseau d'administration (VPN ou bastion) autorisé sur l'API server et SSH"
  type        = string
  default     = "10.0.100.0/24"
}

variable "vpc_cidr" {
  description = "Plage d'adresses du VPC"
  type        = string
  default     = "10.0.0.0/16"
}

# Clé KMS gérée par l'équipe, avec rotation annuelle
resource "aws_kms_key" "campus" {
  description         = "Chiffrement des donnees campus-app"
  enable_key_rotation = true
}

# 1. Groupe de sécurité : HTTPS public seulement ; API server et SSH depuis le réseau d'administration
resource "aws_security_group" "campus_nodes" {
  name        = "campus-nodes-sg"
  description = "Noeuds du cluster campus"

  ingress {
    description = "Portail campus en HTTPS (besoin metier : public)"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"] #tfsec:ignore:aws-ec2-no-public-ingress-sgr
  }

  ingress {
    description = "API server Kubernetes depuis le reseau d'administration"
    from_port   = 6443
    to_port     = 6443
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr]
  }

  ingress {
    description = "SSH depuis le reseau d'administration"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr]
  }

  egress {
    description = "Trafic interne au VPC"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = [var.vpc_cidr]
  }

  egress {
    description = "HTTPS sortant (registres d'images, mises a jour)"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"] #tfsec:ignore:aws-ec2-no-public-egress-sgr
  }
}

# 2. Noeud : disque chiffré, IMDSv2 obligatoire, pas d'IP publique directe
resource "aws_instance" "campus_node" {
  ami                         = var.ami_id
  instance_type               = "t3.medium"
  vpc_security_group_ids      = [aws_security_group.campus_nodes.id]
  associate_public_ip_address = false

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_size = 30
    encrypted   = true
    kms_key_id  = aws_kms_key.campus.arn
  }

  tags = {
    Name = "campus-k8s-node"
  }
}

# 3. Volume des données PostgreSQL : chiffré avec la clé de l'équipe
resource "aws_ebs_volume" "campus_pgdata" {
  availability_zone = "us-east-1a"
  size              = 20
  encrypted         = true
  kms_key_id        = aws_kms_key.campus.arn
}

# 4. Bucket des sauvegardes : chiffré, privé, versionné, journalisé
resource "aws_s3_bucket" "campus_backups" {
  bucket = "campus-backups-exemple-factice"
}

resource "aws_s3_bucket_server_side_encryption_configuration" "campus_backups" {
  bucket = aws_s3_bucket.campus_backups.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.campus.arn
    }
  }
}

resource "aws_s3_bucket_public_access_block" "campus_backups" {
  bucket                  = aws_s3_bucket.campus_backups.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "campus_backups" {
  bucket = aws_s3_bucket.campus_backups.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_logging" "campus_backups" {
  bucket        = aws_s3_bucket.campus_backups.id
  target_bucket = "campus-logs-exemple-factice"
  target_prefix = "s3/campus-backups/"
}

# 5. Base PostgreSQL : privée, chiffrée, mot de passe généré et stocké par AWS Secrets Manager
resource "aws_db_instance" "campus_db" {
  identifier                          = "campus-db"
  engine                              = "postgres"
  engine_version                      = "16.4"
  instance_class                      = "db.t3.micro"
  allocated_storage                   = 20
  db_name                             = "campus"
  username                            = "campus"
  manage_master_user_password         = true
  publicly_accessible                 = false
  storage_encrypted                   = true
  kms_key_id                          = aws_kms_key.campus.arn
  iam_database_authentication_enabled = true
  backup_retention_period             = 7
  deletion_protection                 = true
  skip_final_snapshot                 = false
  final_snapshot_identifier           = "campus-db-final"
}
