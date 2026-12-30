# IAM for the AWS Load Balancer Controller, through EKS Pod Identity.
#
# The controller runs as pods in the cluster. It watches Ingress objects and creates
# an ALB, listeners, target groups and security groups for each one. To call the AWS
# APIs it needs an IAM role. Pod Identity gives that role to one Kubernetes service
# account only, so other pods on the same node can't use it.
#
# On ECS the same idea is the task role: an IAM role tied to one task definition.

# Pods get credentials from the Pod Identity agent, which calls EKS Auth.
# So the role trusts the pods.eks.amazonaws.com service.
data "aws_iam_policy_document" "assume" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]

    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "this" {
  name               = "${var.name}-aws-load-balancer-controller"
  assume_role_policy = data.aws_iam_policy_document.assume.json
}

# iam-policy.json is the policy published by the controller project for this
# release (v3.8.0, docs/install/iam_policy.json in kubernetes-sigs/aws-load-balancer-controller,
# Apache License 2.0). Keep it in step with the chart version in scripts/deploy.sh.
resource "aws_iam_policy" "this" {
  #checkov:skip=CKV_AWS_290:This is the upstream controller policy. Most EC2 and ELB write actions are already limited by tag conditions that the controller sets on what it creates.
  #checkov:skip=CKV_AWS_355:The controller creates load balancers and security groups whose ARNs are not known in advance, so some actions need "*". This is the upstream policy, unchanged.
  #checkov:skip=CKV_AWS_289:Same reason as CKV_AWS_290. The upstream policy is used unchanged so it can be compared with new releases.
  name        = "${var.name}-aws-load-balancer-controller"
  description = "AWS Load Balancer Controller v3.8.0 policy (upstream)."
  policy      = file("${path.module}/iam-policy.json")
}

resource "aws_iam_role_policy_attachment" "this" {
  role       = aws_iam_role.this.name
  policy_arn = aws_iam_policy.this.arn
}

# Ties the role to the service account. The service account itself is created by
# the Helm chart in scripts/deploy.sh.
resource "aws_eks_pod_identity_association" "this" {
  cluster_name    = var.cluster_name
  namespace       = var.namespace
  service_account = var.service_account
  role_arn        = aws_iam_role.this.arn
}
