# Offline tests: a mock AWS provider, so no account or credentials are needed.
# Run from this module's folder with: terraform init && terraform test

mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = {
      names = ["eu-west-1a", "eu-west-1b", "eu-west-1c"]
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
}

variables {
  name = "test"
}

run "two_zones_by_default" {
  command = plan

  assert {
    condition     = length(aws_subnet.public) == 2 && length(aws_subnet.private) == 2
    error_message = "Expected 2 public and 2 private subnets."
  }

  assert {
    condition     = aws_subnet.private[0].availability_zone != aws_subnet.private[1].availability_zone
    error_message = "Private subnets must be in different zones."
  }

  assert {
    condition     = length(aws_flow_log.this) == 0
    error_message = "Flow logs should be off by default."
  }
}

run "subnets_are_tagged_for_load_balancers" {
  command = plan

  assert {
    condition     = alltrue([for s in aws_subnet.public : s.tags["kubernetes.io/role/elb"] == "1"])
    error_message = "Public subnets need the kubernetes.io/role/elb tag for internet-facing ALBs."
  }

  assert {
    condition     = alltrue([for s in aws_subnet.private : s.tags["kubernetes.io/role/internal-elb"] == "1"])
    error_message = "Private subnets need the kubernetes.io/role/internal-elb tag."
  }

  assert {
    condition     = alltrue([for s in aws_subnet.public : s.map_public_ip_on_launch == false])
    error_message = "Nothing should get a public IP just by starting in a public subnet."
  }
}

run "private_subnets_are_big_enough_for_pods" {
  command = plan

  assert {
    condition     = alltrue([for s in aws_subnet.private : endswith(s.cidr_block, "/20")])
    error_message = "Private subnets should be /20s, as every pod takes an IP from them."
  }
}

run "one_az_is_rejected" {
  command = plan

  variables {
    az_count = 1
  }

  expect_failures = [var.az_count]
}
