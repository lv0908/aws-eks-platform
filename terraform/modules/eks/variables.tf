variable "name" {
  description = "Cluster name. Also used as a prefix for the IAM roles and the node group."
  type        = string
}

variable "kubernetes_version" {
  description = "Kubernetes version, for example \"1.35\". Leave null to use the version EKS currently marks as the default, which is always in standard support."
  type        = string
  default     = null
}

variable "private_subnet_ids" {
  description = "Private subnets for the control plane network interfaces and the worker nodes. At least 2, in different zones."
  type        = list(string)

  validation {
    condition     = length(var.private_subnet_ids) >= 2
    error_message = "EKS needs subnets in at least 2 availability zones."
  }
}

variable "public_access_cidrs" {
  description = "CIDR blocks that can reach the public Kubernetes API endpoint. Set this to your own IP (x.x.x.x/32) when you can."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "cluster_log_types" {
  description = "Control plane logs to send to CloudWatch Logs. Allowed: api, audit, authenticator, controllerManager, scheduler."
  type        = list(string)
  default     = ["api", "audit", "authenticator"]
}

variable "log_retention_days" {
  description = "Days to keep control plane logs."
  type        = number
  default     = 7
}

variable "admin_principal_arns" {
  description = "Extra IAM role or user ARNs to give cluster admin through EKS access entries. The identity that runs terraform apply gets admin anyway."
  type        = list(string)
  default     = []
}

variable "instance_types" {
  description = "EC2 instance types for the managed node group. t3.small is free plan eligible."
  type        = list(string)
  default     = ["t3.small"]
}

variable "capacity_type" {
  description = "ON_DEMAND or SPOT. Spot is cheaper but AWS can take the nodes back with two minutes' notice."
  type        = string
  default     = "ON_DEMAND"

  validation {
    condition     = contains(["ON_DEMAND", "SPOT"], var.capacity_type)
    error_message = "capacity_type must be ON_DEMAND or SPOT."
  }
}

variable "node_desired_size" {
  description = "Number of nodes to start with."
  type        = number
  default     = 2
}

variable "node_min_size" {
  description = "Smallest number of nodes."
  type        = number
  default     = 1
}

variable "node_max_size" {
  description = "Largest number of nodes."
  type        = number
  default     = 3
}

variable "node_disk_size_gb" {
  description = "Size of each node's root volume in GB."
  type        = number
  default     = 20
}
