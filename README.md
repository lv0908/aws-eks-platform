# AWS EKS platform with Terraform and Helm

A small web app on Amazon EKS, built with Terraform and deployed with Helm. Terraform
creates the AWS side (VPC, EKS cluster, worker nodes, IAM, ECR). Helm installs the AWS
Load Balancer Controller and the app, and the controller creates an Application Load
Balancer for the app's Ingress.

This is a learning and portfolio project. I built it to learn Kubernetes on EKS after
working with ECS Fargate (see [aws-ecs-fargate-platform](https://github.com/lv0908/aws-ecs-fargate-platform)).
[docs/learning-notes.md](docs/learning-notes.md) explains every piece and maps it to the
ECS feature that does the same job.

The whole stack is meant to run for an hour or two in a personal AWS account and then be
destroyed. It costs about 0.24 USD an hour while it runs.

## Architecture

```mermaid
flowchart LR
    user[Visitor] -->|HTTP 80| alb

    subgraph aws[AWS account, eu-west-1]
        subgraph vpc[VPC 10.30.0.0/16, 2 zones]
            subgraph pub[Public subnets]
                alb[Application Load Balancer]
                nat[NAT gateway]
            end
            subgraph priv[Private subnets]
                subgraph nodes[Managed node group, 2 x t3.small]
                    lbc[AWS Load Balancer Controller]
                    pods[web pods x2-4]
                    addons[vpc-cni, kube-proxy, coredns,<br/>metrics-server, pod identity agent]
                end
            end
        end
        cp[EKS control plane<br/>run by AWS]
        ecr[(ECR)]
        iam[IAM role for the controller<br/>via Pod Identity]
        cw[CloudWatch Logs<br/>control plane logs]
    end

    alb -->|pod IPs, port 8080| pods
    lbc -->|creates and updates| alb
    lbc -.->|credentials| iam
    nodes -->|join, API calls| cp
    nodes -->|pull image| ecr
    nodes -->|internet| nat
    cp --> cw
```

## What each part shows

| Part | Where | What it shows |
|------|-------|---------------|
| Network | `terraform/modules/network` | VPC over 2 zones, public and private subnets with the tags the load balancer controller looks for, one NAT gateway |
| EKS cluster | `terraform/modules/eks/main.tf` | Control plane in private subnets, public API endpoint limited by CIDR, control plane logs, access entries instead of the aws-auth ConfigMap, standard support only (never extended support) |
| Nodes | `terraform/modules/eks/nodes.tf` | Managed node group on Amazon Linux 2023, launch template with IMDSv2 and hop limit 1 (pods can't use the node's IAM role), encrypted gp3 volumes, on-demand or spot |
| Add-ons | `terraform/modules/eks/addons.tf` | vpc-cni (with network policy on), kube-proxy, coredns, metrics-server and the Pod Identity agent as EKS managed add-ons, installed in the right order |
| Pod IAM | `terraform/modules/lb-controller-iam` | EKS Pod Identity: an IAM role tied to one Kubernetes service account, used by the AWS Load Balancer Controller |
| Registry | `terraform/main.tf` | ECR with immutable tags, scan on push and a lifecycle rule |
| Helm chart | `charts/web` | Deployment with liveness and readiness probes, requests and limits, HPA, PodDisruptionBudget, NetworkPolicy, Service, Ingress, non-root and read-only root filesystem, zone spread, graceful shutdown |
| CI | `.github/workflows/ci.yml` | Terraform fmt, validate, tflint and `terraform test` with a mocked provider; Checkov on Terraform, Helm, Dockerfile and workflows; helm lint and kubeconform; ShellCheck; install on a kind cluster with a smoke test. No AWS account needed |
| Optional CD | `.github/workflows/deploy-eks.yml`, `terraform/github.tf` | Manual deploy to EKS with GitHub OIDC. The role can push one ECR repository and edit one namespace. Off by default |
| Run and clean up | `scripts/` | Preflight check, deploy, destroy in the right order, and a read-only check for leftovers |

## What the kind smoke test checks

`scripts/smoke-test-kind.sh` runs in CI on a kind cluster (Kubernetes in Docker), so the
chart is tested on real Kubernetes on every push at no cost:

- the image builds and the chart installs and becomes ready
- `helm test` passes (a pod calls `/health` through the Service)
- the container runs as non-root with a read-only root filesystem
- the PodDisruptionBudget allows exactly one eviction with two pods
- a rolling restart under load drops no requests (readiness probe, `maxUnavailable: 0`
  and a `preStop` sleep)
- the HPA reads CPU metrics from metrics-server

## Tested on AWS

Deployed to a personal AWS account in eu-west-1 on 31 December 2026, following
[docs/running-on-aws.md](docs/running-on-aws.md) from AWS CloudShell. Account details are
hidden in the screenshots.

What was confirmed:

- `scripts/preflight.sh` passed on an AWS Free plan account, including the t3.small dry run
- `terraform apply` created cluster `eks-demo` on Kubernetes 1.37 (the EKS default),
  in standard support, with 5 managed add-ons and 0 health issues
- the managed node group started 2 on-demand t3.small nodes, both Ready
- `scripts/deploy.sh` installed the load balancer controller and the app: 2 pods Running,
  the Ingress got an internet-facing ALB, and the HPA showed 2% CPU against its 70% target
- `/health` answered `ok` through the ALB

The cluster on the EKS console, with Kubernetes 1.37 in standard support:

![EKS cluster info page](docs/images/cluster-info.png)

The managed node group and its two Ready nodes:

![EKS compute tab with two t3.small nodes](docs/images/compute.png)

Pods, the ALB Ingress and the HPA from kubectl in CloudShell:

![kubectl output showing pods, ingress and hpa](docs/images/kubectl.png)

The app's health check through the ALB:

![Browser showing ok from /health on the ALB address](docs/images/health.png)

## Repository layout

```
.
├── app/                      nginx site and Dockerfile
├── charts/
│   ├── web/                  Helm chart for the app
│   └── values-eks.yaml       EKS values (ALB Ingress)
├── terraform/
│   ├── main.tf               wires the modules together, ECR
│   ├── github.tf             optional GitHub OIDC deploy role
│   ├── modules/
│   │   ├── network/          VPC, subnets, NAT, optional flow logs
│   │   ├── eks/              cluster, node group, add-ons, IAM
│   │   └── lb-controller-iam/ IAM role and Pod Identity association
│   └── tests/                terraform test files (each module has its own too)
├── scripts/                  preflight, deploy, destroy, leftovers check, kind test
├── docs/
│   ├── images/               screenshots from the AWS test
│   ├── learning-notes.md     Kubernetes explained from ECS
│   └── running-on-aws.md     step by step run and destroy
└── .github/workflows/        ci.yml, deploy-eks.yml
```

## Running it

Full steps are in [docs/running-on-aws.md](docs/running-on-aws.md). In short, from AWS
CloudShell in eu-west-1:

```bash
scripts/install-tools.sh            # terraform, helm, kubectl if missing
export PATH="$HOME/.local/bin:$PATH"
scripts/preflight.sh                # checks the account can do this; changes nothing
cd terraform && terraform init && terraform apply && cd ..   # about 15 minutes
scripts/deploy.sh                   # controller, image, app; prints the URL
# ...look around...
scripts/destroy.sh                  # removes everything and checks for leftovers
```

## Cost

eu-west-1 list prices, December 2026, for the default settings:

| Item | Per hour (USD) |
|------|----------------|
| EKS control plane (standard support) | 0.100 |
| 2 x t3.small nodes, on-demand | 0.046 |
| NAT gateway (plus 0.048 per GB through it) | 0.048 |
| Application Load Balancer (plus a little for LCUs) | 0.025 |
| 3 public IPv4 addresses (NAT, ALB in 2 zones) | 0.015 |
| 2 x 20 GB gp3 volumes | 0.005 |
| **Total** | **about 0.24** |

A two-hour test is about 0.50 USD, plus a few cents for CloudWatch Logs and data. Check
the AWS pricing pages before you rely on these numbers. The cluster is set to standard
support only, because extended support adds 0.50 USD an hour.

`capacity_type = "SPOT"` makes the nodes cheaper, at the risk of AWS taking them back.

## Design choices

**Terraform for AWS, Helm for the cluster.** Terraform could install Helm charts too,
but then one tool would need the cluster to exist before it can plan. Keeping them apart
makes each step easy to follow and makes the destroy order clear: the ALB belongs to the
controller, so the app comes out before the cluster does.

**Local Terraform state.** The stack lives for an hour or two. A remote backend would be
one more thing to create and remove. For a long-lived cluster, use an S3 backend with
`use_lockfile = true`, as in aws-ecs-fargate-platform.

**Managed add-ons, not EKS's built-in copies.** `bootstrap_self_managed_addons = false`
stops EKS from installing its own unmanaged vpc-cni, kube-proxy and coredns, and
Terraform installs them as managed add-ons instead. The networking add-ons go in before
the node group, or the nodes never become Ready.

**Pod Identity instead of IRSA.** Both give one service account its own IAM role. Pod
Identity needs no OIDC provider per cluster and a simpler trust policy. IRSA is still
common and works the same way from the pod's side.

**IMDS hop limit 1 on the nodes.** Pods can't reach the instance metadata service, so
they can't borrow the node's IAM role. That is also why the load balancer controller is
given its region and VPC ID instead of looking them up.

**One NAT gateway.** Nodes are in private subnets and need outbound access for ECR and
the EKS API. One NAT gateway is cheaper; production would use one per zone or VPC
endpoints.

**Public API endpoint, limited by CIDR.** kubectl has to reach the API from CloudShell
or a laptop. Set `public_access_cidrs` to your own IP for anything longer than a test.

**Checkov fails on every finding.** Accepted exceptions are `#checkov:skip` comments
next to the resource, or listed in `.checkov.yaml` for the chart, each with a reason.
Each CI run's summary page lists the results and every skip with its reason, and the job
fails if a skip has no reason. [Reading a Checkov result](docs/learning-notes.md#reading-a-checkov-result)
explains the output.

## Not included

Things a production cluster would add, left out to keep the cost and scope small:
HTTPS with ACM and a domain, a cluster autoscaler (Karpenter), one NAT gateway per zone,
a customer managed KMS key for secrets, Prometheus and Grafana, GitOps (Argo CD or Flux),
and separate environments.

## Licence

MIT
