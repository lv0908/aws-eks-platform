variable "name" {
  description = "Name prefix for the IAM role and policy."
  type        = string
}

variable "cluster_name" {
  description = "EKS cluster the controller runs in."
  type        = string
}

variable "namespace" {
  description = "Namespace the controller is installed in."
  type        = string
  default     = "kube-system"
}

variable "service_account" {
  description = "Name of the controller's Kubernetes service account. Must match serviceAccount.name in the Helm values."
  type        = string
  default     = "aws-load-balancer-controller"
}
