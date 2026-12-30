data "aws_partition" "current" {}

# The version EKS marks as its default for new clusters. Using it when no version
# is set means the cluster always starts in standard support.
data "aws_eks_cluster_versions" "default" {
  default_only = true
}

locals {
  partition          = data.aws_partition.current.partition
  kubernetes_version = coalesce(var.kubernetes_version, try(data.aws_eks_cluster_versions.default.cluster_versions[0].cluster_version, null))
}

# Cluster IAM role
# EKS uses this role to manage AWS resources for the control plane,
# such as the network interfaces it places in the private subnets.
data "aws_iam_policy_document" "cluster_assume" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]

    principals {
      type        = "Service"
      identifiers = ["eks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "cluster" {
  name               = "${var.name}-cluster"
  assume_role_policy = data.aws_iam_policy_document.cluster_assume.json
}

resource "aws_iam_role_policy_attachment" "cluster" {
  role       = aws_iam_role.cluster.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/AmazonEKSClusterPolicy"
}

# Created here, before the cluster, so Terraform owns it and deletes it on destroy.
# EKS would otherwise create it on its own and leave it behind.
resource "aws_cloudwatch_log_group" "cluster" {
  #checkov:skip=CKV_AWS_158:Uses the CloudWatch Logs default encryption to avoid a customer managed KMS key (about 1 USD a month).
  #checkov:skip=CKV_AWS_338:Short retention keeps the demo cheap. Raise it for real workloads.
  name              = "/aws/eks/${var.name}/cluster"
  retention_in_days = var.log_retention_days
}

# The control plane (API server, etcd, scheduler, controller manager) is run by AWS.
# This resource is the part we pay 0.10 USD an hour for.
resource "aws_eks_cluster" "this" {
  #checkov:skip=CKV_AWS_37:Logging is set by var.cluster_log_types. The default sends api, audit and authenticator logs, which covers who did what. The other two types are left off to keep log costs down.
  #checkov:skip=CKV_AWS_39:The public endpoint is needed to run kubectl from CloudShell or a laptop. Access is limited by var.public_access_cidrs.
  #checkov:skip=CKV_AWS_38:Restricted by var.public_access_cidrs. The default is open so the first run works from CloudShell, whose IP changes. The README explains how to set it to your own IP.
  #checkov:skip=CKV_AWS_58:EKS encrypts Kubernetes secrets with an AWS owned key by default. A customer managed KMS key costs about 1 USD a month and is not needed for a demo.
  name     = var.name
  role_arn = aws_iam_role.cluster.arn
  version  = local.kubernetes_version

  enabled_cluster_log_types = var.cluster_log_types

  vpc_config {
    subnet_ids              = var.private_subnet_ids
    endpoint_private_access = true
    endpoint_public_access  = true
    public_access_cidrs     = var.public_access_cidrs
  }

  # Access entries (API mode) instead of the old aws-auth ConfigMap.
  # The identity that creates the cluster gets cluster admin.
  access_config {
    authentication_mode                         = "API"
    bootstrap_cluster_creator_admin_permissions = true
  }

  # Never move into extended support, which costs 0.60 USD an hour instead of 0.10.
  # EKS upgrades the cluster when its version leaves standard support.
  upgrade_policy {
    support_type = "STANDARD"
  }

  # Don't let EKS install its own unmanaged copies of vpc-cni, kube-proxy and coredns.
  # They are installed as managed add-ons in addons.tf instead, so Terraform owns them.
  bootstrap_self_managed_addons = false

  depends_on = [
    aws_iam_role_policy_attachment.cluster,
    aws_cloudwatch_log_group.cluster,
  ]
}

# Extra cluster admins (optional).
resource "aws_eks_access_entry" "admin" {
  for_each = toset(var.admin_principal_arns)

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.value
}

resource "aws_eks_access_policy_association" "admin" {
  for_each = toset(var.admin_principal_arns)

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.value
  policy_arn    = "arn:${local.partition}:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"

  access_scope {
    type = "cluster"
  }

  depends_on = [aws_eks_access_entry.admin]
}
