# Wires the modules together. Terraform builds the AWS side:
#   VPC -> EKS cluster and nodes -> IAM for the load balancer controller -> ECR.
# Helm (scripts/deploy.sh) then installs things inside the cluster.

module "network" {
  source = "./modules/network"

  name       = var.name
  cidr_block = var.vpc_cidr
}

module "eks" {
  source = "./modules/eks"

  name                 = var.name
  kubernetes_version   = var.kubernetes_version
  private_subnet_ids   = module.network.private_subnet_ids
  public_access_cidrs  = var.public_access_cidrs
  admin_principal_arns = var.admin_principal_arns
  instance_types       = var.instance_types
  capacity_type        = var.capacity_type
  node_desired_size    = var.node_desired_size
  cluster_log_types    = var.cluster_log_types
}

module "lb_controller_iam" {
  source = "./modules/lb-controller-iam"

  name         = var.name
  cluster_name = module.eks.cluster_name

  # Pod Identity associations need the Pod Identity agent add-on, which is in the EKS module.
  depends_on = [module.eks]
}

# Container registry for the demo app image.
resource "aws_ecr_repository" "app" {
  #checkov:skip=CKV_AWS_136:Uses ECR's default AES-256 encryption to avoid a customer managed KMS key.
  name                 = "${var.name}/web"
  image_tag_mutability = "IMMUTABLE"

  # The repository is deleted with its images on destroy. Fine for a demo.
  force_delete = true

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name

  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the last 10 images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 10
      }
      action = { type = "expire" }
    }]
  })
}
