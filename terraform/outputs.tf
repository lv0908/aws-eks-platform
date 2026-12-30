output "region" {
  description = "AWS region."
  value       = var.region
}

output "cluster_name" {
  description = "Name of the EKS cluster."
  value       = module.eks.cluster_name
}

output "cluster_version" {
  description = "Kubernetes version of the cluster."
  value       = module.eks.cluster_version
}

output "vpc_id" {
  description = "ID of the VPC. The load balancer controller needs it."
  value       = module.network.vpc_id
}

output "ecr_repository_url" {
  description = "ECR repository for the app image."
  value       = aws_ecr_repository.app.repository_url
}

output "lb_controller_role_arn" {
  description = "IAM role the load balancer controller gets through Pod Identity."
  value       = module.lb_controller_iam.role_arn
}

output "github_deploy_role_arn" {
  description = "IAM role for .github/workflows/deploy-eks.yml. Empty when github_repository is not set."
  value       = local.github_enabled ? aws_iam_role.github_deploy[0].arn : ""
}

output "kubeconfig_command" {
  description = "Run this to point kubectl at the cluster."
  value       = "aws eks update-kubeconfig --region ${var.region} --name ${module.eks.cluster_name}"
}
