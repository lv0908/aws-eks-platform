terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Local state on purpose. This stack is built for a test of an hour or two and
  # then destroyed, so a remote backend would be one more thing to clean up.
  # For a long-lived cluster, use an S3 backend with use_lockfile = true, as in
  # https://github.com/lv0908/aws-ecs-fargate-platform.
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project    = var.name
      ManagedBy  = "terraform"
      Repository = "aws-eks-platform"
    }
  }
}
