output "role_arn" {
  description = "ARN of the controller's IAM role."
  value       = aws_iam_role.this.arn
}

output "service_account" {
  description = "Namespace and name of the service account the role is tied to."
  value       = "${var.namespace}/${var.service_account}"
}
