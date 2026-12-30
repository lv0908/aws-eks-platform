# EKS managed add-ons. AWS picks a version that matches the cluster version
# when addon_version is not set, and keeps them patched on request.
#
# Two groups:
#  - before_nodes: DaemonSets the nodes need to become Ready (networking and
#    Pod Identity). They are installed first, while there are no nodes yet.
#  - after_nodes: Deployments that need a node to run on.

locals {
  addons_before_nodes = ["vpc-cni", "kube-proxy", "eks-pod-identity-agent"]
  addons_after_nodes  = ["coredns", "metrics-server"]
}

resource "aws_eks_addon" "before_nodes" {
  for_each = toset(local.addons_before_nodes)

  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = each.value
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  # Turns on Kubernetes NetworkPolicy support in the VPC CNI (it adds a network
  # policy agent to each node). Without it, NetworkPolicy objects are ignored.
  configuration_values = each.value == "vpc-cni" ? jsonencode({ enableNetworkPolicy = "true" }) : null
}

# coredns: DNS inside the cluster, so pods can reach a Service by name.
# metrics-server: CPU and memory figures for the HorizontalPodAutoscaler and kubectl top.
resource "aws_eks_addon" "after_nodes" {
  for_each = toset(local.addons_after_nodes)

  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = each.value
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  depends_on = [aws_eks_node_group.default]
}
