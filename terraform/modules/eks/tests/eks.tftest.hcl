# Offline tests: a mock AWS provider, so no account or credentials are needed.
# Run from this module's folder with: terraform init && terraform test

mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }

  mock_data "aws_eks_cluster_versions" {
    defaults = {
      cluster_versions = [{
        cluster_version = "1.35"
        default_version = true
        version_status  = "STANDARD_SUPPORT"
      }]
    }
  }
}

variables {
  name               = "test"
  private_subnet_ids = ["subnet-aaaa", "subnet-bbbb"]
}

run "defaults" {
  command = plan

  assert {
    condition     = aws_eks_cluster.this.version == "1.35"
    error_message = "With no version set, the cluster should use the EKS default version."
  }

  assert {
    condition     = aws_eks_cluster.this.upgrade_policy[0].support_type == "STANDARD"
    error_message = "The cluster must never move into paid extended support."
  }

  assert {
    condition     = aws_eks_cluster.this.access_config[0].authentication_mode == "API"
    error_message = "Use EKS access entries, not the aws-auth ConfigMap."
  }

  assert {
    condition     = aws_eks_node_group.default.instance_types[0] == "t3.small" && aws_eks_node_group.default.capacity_type == "ON_DEMAND"
    error_message = "Default nodes should be on-demand t3.small."
  }

  assert {
    condition     = aws_eks_node_group.default.scaling_config[0].desired_size == 2
    error_message = "Expected 2 nodes by default."
  }
}

run "pods_cannot_reach_node_metadata" {
  command = plan

  assert {
    condition     = aws_launch_template.node.metadata_options[0].http_tokens == "required"
    error_message = "Nodes must require IMDSv2."
  }

  assert {
    condition     = aws_launch_template.node.metadata_options[0].http_put_response_hop_limit == 1
    error_message = "A hop limit of 1 stops pods from reaching the node's metadata and IAM role."
  }

  assert {
    condition     = aws_launch_template.node.block_device_mappings[0].ebs[0].encrypted == "true"
    error_message = "Node volumes must be encrypted."
  }
}

run "networking_add_ons_come_before_nodes" {
  command = plan

  assert {
    condition     = length(aws_eks_addon.before_nodes) == 3 && contains(keys(aws_eks_addon.before_nodes), "vpc-cni")
    error_message = "vpc-cni, kube-proxy and eks-pod-identity-agent should be installed before the nodes."
  }

  assert {
    condition     = contains(keys(aws_eks_addon.after_nodes), "coredns") && contains(keys(aws_eks_addon.after_nodes), "metrics-server")
    error_message = "coredns and metrics-server should be installed after the nodes."
  }

  assert {
    condition     = jsondecode(aws_eks_addon.before_nodes["vpc-cni"].configuration_values).enableNetworkPolicy == "true"
    error_message = "The VPC CNI needs network policy turned on, or NetworkPolicy objects are ignored."
  }
}

run "version_can_be_pinned" {
  command = plan

  variables {
    kubernetes_version = "1.34"
    capacity_type      = "SPOT"
  }

  assert {
    condition     = aws_eks_cluster.this.version == "1.34"
    error_message = "A version that is set should win over the EKS default."
  }

  assert {
    condition     = aws_eks_node_group.default.capacity_type == "SPOT"
    error_message = "capacity_type should be passed to the node group."
  }
}

run "one_subnet_is_rejected" {
  command = plan

  variables {
    private_subnet_ids = ["subnet-aaaa"]
  }

  expect_failures = [var.private_subnet_ids]
}

run "unknown_capacity_type_is_rejected" {
  command = plan

  variables {
    capacity_type = "RESERVED"
  }

  expect_failures = [var.capacity_type]
}
