variable "name" {
  description = "Name prefix for all network resources. Also the EKS cluster name, used in the subnet tags."
  type        = string
}

variable "cidr_block" {
  description = "CIDR block for the VPC."
  type        = string
  default     = "10.30.0.0/16"
}

variable "az_count" {
  description = "Number of availability zones to use. EKS and the ALB need at least 2."
  type        = number
  default     = 2

  validation {
    condition     = var.az_count >= 2 && var.az_count <= 3
    error_message = "az_count must be 2 or 3."
  }
}

variable "enable_flow_logs" {
  description = "Send VPC flow logs to CloudWatch Logs. Off by default to keep a short test cheap."
  type        = bool
  default     = false
}

variable "flow_log_retention_days" {
  description = "Days to keep VPC flow logs."
  type        = number
  default     = 7
}
