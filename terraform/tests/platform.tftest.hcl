# Offline tests for the root configuration, with a mock AWS provider.
# Run from the terraform folder with: terraform init && terraform test

mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = {
      names = ["eu-west-1a", "eu-west-1b", "eu-west-1c"]
    }
  }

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
      cluster_versions = [{ cluster_version = "1.35" }]
    }
  }

  mock_resource "aws_eks_cluster" {
    defaults = {
      arn = "arn:aws:eks:eu-west-1:111122223333:cluster/eks-demo"
    }
  }

  mock_resource "aws_iam_openid_connect_provider" {
    defaults = {
      arn = "arn:aws:iam::111122223333:oidc-provider/token.actions.githubusercontent.com"
    }
  }

  mock_resource "aws_ecr_repository" {
    defaults = {
      arn = "arn:aws:ecr:eu-west-1:111122223333:repository/eks-demo/web"
    }
  }
}

run "no_github_role_by_default" {
  command = plan

  assert {
    condition     = length(aws_iam_role.github_deploy) == 0 && length(aws_iam_openid_connect_provider.github) == 0
    error_message = "No GitHub resources should be created unless github_repository is set."
  }

  assert {
    condition     = aws_ecr_repository.app.image_tag_mutability == "IMMUTABLE"
    error_message = "Image tags should be immutable, so a tag always means the same image."
  }

  assert {
    condition     = aws_ecr_repository.app.image_scanning_configuration[0].scan_on_push == true
    error_message = "ECR should scan images on push."
  }
}

run "github_role_is_scoped_to_one_environment" {
  command = plan

  variables {
    github_repository = "example/aws-eks-platform"
    github_owner_id   = 111
    github_repo_id    = 222
  }

  assert {
    condition     = length(aws_iam_role.github_deploy) == 1
    error_message = "Setting github_repository should create the deploy role."
  }

  assert {
    condition     = local.github_repo_path == "example@111/aws-eks-platform@222"
    error_message = "With IDs set, the OIDC subject should use the OWNER@ID/REPO@ID form."
  }

  assert {
    condition     = aws_eks_access_policy_association.github_deploy[0].access_scope[0].type == "namespace" && aws_eks_access_policy_association.github_deploy[0].access_scope[0].namespaces == toset(["web"])
    error_message = "The deploy role should only have rights in the web namespace."
  }
}

run "old_subject_form_without_ids" {
  command = plan

  variables {
    github_repository = "example/aws-eks-platform"
  }

  assert {
    condition     = local.github_repo_path == "example/aws-eks-platform"
    error_message = "Without IDs, the OIDC subject should use the OWNER/REPO form."
  }
}

run "bad_name_is_rejected" {
  command = plan

  variables {
    name = "EKS_Demo"
  }

  expect_failures = [var.name]
}
