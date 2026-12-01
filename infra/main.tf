# Cantine : infrastructure AWS corrigée (atelier, partie défense).
# Aucun identifiant ici : le provider lit AWS_PROFILE / les variables d'environnement / le rôle OIDC de la CI.

terraform {
  required_version = ">= 1.6"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.region
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "cidr_acces_app" {
  description = "Adresses autorisées à joindre l'API (jamais 0.0.0.0/0) : IP de sortie de l'école ou du proxy. Exemple de documentation, à remplacer."
  type        = list(string)
  default     = ["203.0.113.10/32"]
}

variable "image" {
  description = "Image signée, référencée par empreinte (ghcr.io/<compte>/cantine@sha256:...)."
  type        = string
  default     = "ghcr.io/loanquelard-jpg/cantine@sha256:0000000000000000000000000000000000000000000000000000000000000000"
}

data "aws_caller_identity" "current" {}

# --- Clé KMS dédiée (bucket et secret) ---------------------------------------

resource "aws_kms_key" "cantine" {
  description         = "Chiffrement des données Cantine (bucket des menus, secret de paiement)"
  enable_key_rotation = true
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AdministrationParLeCompte"
      Effect    = "Allow"
      Principal = { AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root" }
      Action    = "kms:*"
      Resource  = "*"
    }]
  })
}

# --- Réseau : plus de SSH, application limitée à des réseaux connus ----------

resource "aws_security_group" "web" {
  name        = "cantine-web"
  description = "Cantine : API seule, administration par SSM (aucun port SSH)"

  ingress {
    description = "API Cantine depuis les reseaux autorises"
    from_port   = 5000
    to_port     = 5000
    protocol    = "tcp"
    cidr_blocks = var.cidr_acces_app
  }

  egress {
    description = "HTTPS sortant uniquement (GHCR, SSM, Secrets Manager, S3)"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"] # exception datée dans .trivyignore (à remplacer par des VPC endpoints)
  }
}

# --- IAM : uniquement ce dont l'application a besoin -------------------------

resource "aws_iam_role" "web" {
  name = "cantine-web"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "web" {
  name = "cantine-web"
  role = aws_iam_role.web.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ListerLeBucketDesMenus"
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = aws_s3_bucket.menus.arn
      },
      {
        Sid      = "LireEcrireLesMenus"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = "${aws_s3_bucket.menus.arn}/*"
      },
      {
        Sid      = "LireLeSecretDePaiement"
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = aws_secretsmanager_secret.payment.arn
      },
      {
        Sid      = "UtiliserLaCleCantine"
        Effect   = "Allow"
        Action   = ["kms:Decrypt", "kms:GenerateDataKey"]
        Resource = aws_kms_key.cantine.arn
      }
    ]
  })
}

# Administration par SSM Session Manager à la place de SSH.
resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.web.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "web" {
  name = "cantine-web"
  role = aws_iam_role.web.name
}

# --- Secret de paiement dans Secrets Manager ---------------------------------
# La valeur n'est PAS dans Terraform (elle finirait dans le state). On la pose une fois :
#   aws secretsmanager put-secret-value --secret-id cantine/payment-api-key --secret-string '...'

resource "aws_secretsmanager_secret" "payment" {
  #checkov:skip=CKV2_AWS_57:Clé d'API d'un fournisseur externe, sans rotation automatique possible ; rotation manuelle trimestrielle. Revue le 2027-03-01.
  name       = "cantine/payment-api-key"
  kms_key_id = aws_kms_key.cantine.arn
}

# --- Instance ----------------------------------------------------------------

resource "aws_instance" "web" {
  ami                    = "ami-0123456789abcdef0"
  instance_type          = "t3.micro"
  vpc_security_group_ids = [aws_security_group.web.id]
  iam_instance_profile   = aws_iam_instance_profile.web.name
  ebs_optimized          = true
  monitoring             = true

  # IMDSv2 obligatoire ; hop limit 1 : un conteneur ne peut pas atteindre les identifiants de l'instance.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    encrypted = true
  }

  # Le secret est lu au démarrage dans Secrets Manager et transmis par l'environnement,
  # jamais écrit dans le user_data (lisible par quiconque a ec2:DescribeInstanceAttribute).
  user_data = <<-EOF
    #!/bin/bash
    set -euo pipefail
    export PAYMENT_API_KEY="$(aws secretsmanager get-secret-value --region ${var.region} \
      --secret-id ${aws_secretsmanager_secret.payment.name} --query SecretString --output text)"
    docker run -d --restart unless-stopped -p 5000:5000 -e PAYMENT_API_KEY ${var.image}
  EOF
}

# --- Bucket des menus : privé, chiffré, versionné ----------------------------

resource "aws_s3_bucket" "menus" {
  #checkov:skip=CKV_AWS_18:Projet école, pas de bucket de journaux dédié ; CloudTrail data events suffisent. Revue le 2027-03-01.
  #checkov:skip=CKV2_AWS_62:Aucun traitement déclenché par les dépôts de fichiers. Revue le 2027-03-01.
  #checkov:skip=CKV_AWS_144:Données non critiques et reconstructibles, pas de réplication inter-région. Revue le 2027-03-01.
  bucket = "cantine-menus-esgi"
}

resource "aws_s3_bucket_public_access_block" "menus" {
  bucket                  = aws_s3_bucket.menus.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "menus" {
  bucket = aws_s3_bucket.menus.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "menus" {
  bucket = aws_s3_bucket.menus.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.cantine.arn
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "menus" {
  bucket = aws_s3_bucket.menus.id
  rule {
    id     = "purge-anciennes-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 90
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}
