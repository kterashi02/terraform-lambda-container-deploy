provider "aws" {
  region = var.aws_region
}

data "aws_caller_identity" "self" {}

locals {
  app_dir   = "${path.root}/app"
  image_tag = substr(sha256(join("", [
    filebase64sha256("${local.app_dir}/Dockerfile"),
    filebase64sha256("${local.app_dir}/requirements.txt"),
    filebase64sha256("${local.app_dir}/lambda_function.py"),
  ])), 0, 7)
}

# ---------- ECR ----------
resource "aws_ecr_repository" "this" {
  name         = var.function_name
  force_delete = true
}

# ---------- Docker build & push ----------
resource "null_resource" "docker_push" {
  triggers = {
    repository_url = aws_ecr_repository.this.repository_url
    image_tag      = local.image_tag
  }

  provisioner "local-exec" {
    working_dir = local.app_dir
    command     = <<-EOT
      set -e

      docker build --platform linux/amd64 --provenance=false \
        -t ${var.function_name}:latest .

      aws ecr get-login-password --region ${var.aws_region} \
        | docker login --username AWS --password-stdin \
        ${data.aws_caller_identity.self.account_id}.dkr.ecr.${var.aws_region}.amazonaws.com

      docker tag ${var.function_name}:latest \
        ${aws_ecr_repository.this.repository_url}:${local.image_tag}

      docker tag ${var.function_name}:latest \
        ${aws_ecr_repository.this.repository_url}:latest

      docker push ${aws_ecr_repository.this.repository_url}:${local.image_tag}
      docker push ${aws_ecr_repository.this.repository_url}:latest
    EOT
  }
}

# ---------- IAM ----------
data "aws_iam_policy_document" "lambda_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "lambda" {
  name               = "${var.function_name}-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_iam_role_policy_attachment" "lambda_basic" {
  role       = aws_iam_role.lambda.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# ---------- Lambda ----------
resource "aws_lambda_function" "this" {
  function_name = var.function_name
  role          = aws_iam_role.lambda.arn
  package_type  = "Image"
  image_uri     = "${aws_ecr_repository.this.repository_url}:${local.image_tag}"
  timeout       = 30

  depends_on = [null_resource.docker_push]
}
