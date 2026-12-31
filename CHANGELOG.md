# Changelog

## Unreleased

- CI: Checkov results (counts, failed checks, every skip with its reason) on each run's
  summary page; the job fails if a skip has no reason.
- Learning notes: how to read a Checkov result, and what Checkov doesn't catch.

## 0.1.0 - 2026-12-30

- Terraform for a VPC (2 zones, one NAT gateway), an EKS cluster with a managed node
  group, EKS managed add-ons, IAM for the AWS Load Balancer Controller through Pod
  Identity, and an ECR repository.
- Helm chart for a small nginx app: Deployment with probes, resource requests and limits,
  HPA, PodDisruptionBudget, NetworkPolicy, Service and an ALB Ingress.
- Scripts to check the account, deploy, destroy in the right order and look for leftovers.
- CI: terraform fmt, validate, tflint and offline tests, Checkov, helm lint, kubeconform,
  ShellCheck, and an install and smoke test on a kind cluster.
- Optional GitHub Actions deploy to EKS with OIDC, off by default.
- Learning notes that map each Kubernetes piece to its ECS equivalent.
