# Running it on AWS

These steps run the stack in your own AWS account and remove it again. Use a personal or
sandbox account, never a work account. Everything below uses AWS CloudShell in eu-west-1,
which already has the AWS CLI, Docker and your sign-in. A Linux or macOS machine with the
AWS CLI signed in works the same way.

It costs about 0.24 USD an hour while it runs (see the cost table in the README).
**Run `scripts/destroy.sh` when you are done.**

## 1. Get the code into CloudShell

If the repository is public:

```bash
git clone https://github.com/lv0908/aws-eks-platform.git
cd aws-eks-platform
```

If it is private, download the ZIP from GitHub (Code > Download ZIP), upload it in
CloudShell (Actions > Upload file), then `unzip aws-eks-platform-main.zip && cd aws-eks-platform-main`.

Keep the folder in your home directory. Terraform's state file is written to
`terraform/terraform.tfstate` and is needed to destroy the stack later. CloudShell keeps
the home directory between sessions; `/tmp` is cleared.

## 2. Install the tools and run the preflight check

```bash
scripts/install-tools.sh
export PATH="$HOME/.local/bin:$PATH"
scripts/preflight.sh
```

The preflight check creates nothing. It shows which account and identity you are using,
whether the account is on the AWS Free plan, whether the account can start a t3.small
(an EC2 dry run), and which Kubernetes versions EKS offers.

**Free plan accounts.** Free plan accounts can't use every service. The preflight can't
prove that EKS will work, because EKS has no dry run. If `terraform apply` fails on the
cluster or the node group with a message about your account plan, run
`scripts/destroy.sh` to remove what was created (the VPC and NAT gateway come first and
cost money), then decide whether to upgrade the plan in the Billing console.

## 3. Create the AWS side

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # optional; edit to taste
export TF_DATA_DIR=/tmp/aws-eks-platform-terraform
terraform init
terraform apply
cd ..
```

`TF_DATA_DIR` puts Terraform's AWS provider (about 800 MB) in /tmp, because CloudShell's
home directory is 1 GB. If CloudShell restarts, set it again and run `terraform init`.
The scripts set it for you.

Apply takes about 15 minutes: around 10 for the control plane and a few for the nodes and
add-ons. To limit who can reach the Kubernetes API, set `public_access_cidrs` to your IP
(`curl -s https://checkip.amazonaws.com`) in `terraform.tfvars`. CloudShell's IP changes
between sessions, so leave the default if you only use CloudShell.

## 4. Deploy the controller and the app

```bash
scripts/deploy.sh
```

This points kubectl at the cluster, installs the AWS Load Balancer Controller with Helm,
builds the app image and pushes it to ECR, installs the app chart, waits for the ALB and
calls `/health`. It prints the app's URL at the end. The ALB takes 2 to 3 minutes to be
created and a little longer to answer.

See [learning-notes.md](learning-notes.md#looking-around) for things to look at and try.

## 5. Destroy everything

```bash
scripts/destroy.sh
```

The script:

1. uninstalls the app, so the controller deletes the ALB, target group and their security groups
2. waits until AWS shows them gone (it stops with a message if they don't go)
3. uninstalls the controller
4. runs `terraform destroy` (type `yes` when asked, or pass `--yes`)
5. runs `scripts/check-leftovers.sh`, which lists anything from the project that is still
   in the account

`terraform destroy` takes about 10 to 15 minutes. When the leftovers check says
"Nothing left", nothing from the project is billing any more. A NAT gateway in the
`deleting` state goes away on its own within a few minutes.

You can run the leftovers check by itself at any time:

```bash
scripts/check-leftovers.sh eks-demo eu-west-1
```

### If something is stuck

- **VPC won't delete** (`DependencyViolation`): a load balancer or security group made by
  the controller is still there. Delete the load balancer whose name starts with `k8s-`
  in the EC2 console, then its security groups, then run `scripts/destroy.sh` again.
- **A subnet or security group won't delete**: the VPC CNI sometimes leaves a network
  interface behind for a few minutes after the nodes go. Wait 5 minutes and run
  `scripts/destroy.sh` again. If it is still there, delete the network interface in the
  EC2 console (Network interfaces, filter by the VPC, status Available).
- **The cluster was never created** (for example a free plan refusal): `destroy.sh` skips
  the Kubernetes steps and goes straight to `terraform destroy`.
- **Lost the state file**: delete in the console in this order: load balancers starting
  with `k8s-`, the EKS cluster's node group, the cluster, the NAT gateway, the Elastic IP,
  then the VPC. `check-leftovers.sh` shows what is left.

## Optional: deploy from GitHub Actions

`.github/workflows/deploy-eks.yml` builds the image and upgrades the Helm release from
GitHub, using OIDC (no AWS keys in GitHub). It is off by default.

1. Get the repository's numeric IDs: `gh api repos/OWNER/aws-eks-platform --jq '{id, owner_id: .owner.id}'`.
   GitHub puts them in the OIDC subject for repositories created after 15 July 2026.
2. Add to `terraform/terraform.tfvars`, then `terraform apply` again:

   ```hcl
   github_repository = "OWNER/aws-eks-platform"
   github_owner_id   = 12345678
   github_repo_id    = 987654321
   # create_github_oidc_provider = false   # if the account already has one
   ```

3. In GitHub, create an environment named `eks` (Settings > Environments). Add yourself as
   a required reviewer so every deploy waits for your approval.
4. Add repository variables (Settings > Secrets and variables > Actions > Variables):

   | Variable | Value |
   |----------|-------|
   | `EKS_DEPLOY_ENABLED` | `true` |
   | `AWS_REGION` | `eu-west-1` |
   | `EKS_CLUSTER_NAME` | `terraform output -raw cluster_name` |
   | `ECR_REPOSITORY_URL` | `terraform output -raw ecr_repository_url` |
   | `AWS_DEPLOY_ROLE_ARN` | `terraform output -raw github_deploy_role_arn` |

5. Run `scripts/deploy.sh` once first (the workflow expects the controller and the `web`
   namespace to exist), then Actions > deploy-eks > Run workflow.

The deploy role can push to the app's ECR repository and edit the `web` namespace. It
can't change the cluster, other namespaces or anything else in AWS.

Set `EKS_DEPLOY_ENABLED` back to `false` (or delete it) before you destroy the stack.
