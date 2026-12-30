variable "name" {
  description = "Cluster name and prefix for every resource. Lowercase letters, digits and hyphens."
  type        = string
  default     = "eks-demo"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,30}$", var.name))
    error_message = "name must start with a letter and use only lowercase letters, digits and hyphens (2 to 31 characters)."
  }
}

variable "region" {
  description = "AWS region."
  type        = string
  default     = "eu-west-1"
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC."
  type        = string
  default     = "10.30.0.0/16"
}

variable "kubernetes_version" {
  description = "Kubernetes version, for example \"1.35\". Leave null to use the EKS default version."
  type        = string
  default     = null
}

variable "public_access_cidrs" {
  description = "CIDR blocks that can reach the Kubernetes API endpoint. Use your own IP as x.x.x.x/32 when you can."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "admin_principal_arns" {
  description = "Extra IAM role or user ARNs to make cluster admins. The identity that runs terraform apply is admin anyway."
  type        = list(string)
  default     = []
}

variable "instance_types" {
  description = "EC2 instance types for the nodes."
  type        = list(string)
  default     = ["t3.small"]
}

variable "capacity_type" {
  description = "ON_DEMAND or SPOT."
  type        = string
  default     = "ON_DEMAND"
}

variable "node_desired_size" {
  description = "Number of nodes to start with."
  type        = number
  default     = 2
}

variable "cluster_log_types" {
  description = "Control plane log types to send to CloudWatch Logs. Set to [] to turn them off."
  type        = list(string)
  default     = ["api", "audit", "authenticator"]
}

variable "github_repository" {
  description = "Optional. \"owner/repo\" of the GitHub repository allowed to deploy with .github/workflows/deploy-eks.yml. Leave empty to create no GitHub role."
  type        = string
  default     = ""
}

variable "github_owner_id" {
  description = "Numeric ID of the GitHub owner. GitHub puts it in the OIDC subject of repositories created after 15 July 2026. Find it with: gh api repos/OWNER/REPO --jq .owner.id"
  type        = number
  default     = null
}

variable "github_repo_id" {
  description = "Numeric ID of the GitHub repository, as for github_owner_id. Find it with: gh api repos/OWNER/REPO --jq .id"
  type        = number
  default     = null
}

variable "create_github_oidc_provider" {
  description = "Create the GitHub OIDC provider. Set to false if the account already has one for token.actions.githubusercontent.com."
  type        = bool
  default     = true
}
