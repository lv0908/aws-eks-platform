# Learning notes: Kubernetes on EKS, explained from ECS

These notes explain each part of this project in plain words and compare it with the
ECS feature that does the same job. They are written for someone who knows ECS Fargate
and is new to Kubernetes.

## The big picture

On ECS you describe a container in a **task definition**, run copies of it with a
**service**, and put a **target group** on an ALB in front. AWS runs the scheduler.

Kubernetes has the same ideas with different names, plus one big difference: Kubernetes
is a general system that runs on any cloud, so AWS-specific things (load balancers, IAM)
are added by **controllers** that run inside the cluster and call AWS APIs for you.

| ECS | Kubernetes / EKS | In this project |
|-----|------------------|-----------------|
| ECS cluster | EKS cluster (control plane) | `terraform/modules/eks/main.tf` |
| Fargate or an EC2 capacity provider | Worker nodes (managed node group) | `terraform/modules/eks/nodes.tf` |
| Task definition | Pod spec, inside a Deployment | `charts/web/templates/deployment.yaml` |
| Task | Pod | one running copy of the app |
| Service (desired count, rolling deploy) | Deployment | `deployment.yaml` |
| Service discovery / Service Connect | Service (ClusterIP) and cluster DNS (coredns) | `service.yaml` |
| ALB target group and listener rule | Ingress, turned into an ALB by the AWS Load Balancer Controller | `ingress.yaml`, `charts/values-eks.yaml` |
| Container health check | Liveness probe | `deployment.yaml` |
| Target group health check, "healthy" before traffic | Readiness probe | `deployment.yaml` |
| Service Auto Scaling (target tracking) | HorizontalPodAutoscaler (HPA) | `hpa.yaml` |
| Minimum healthy percent in a deployment | PodDisruptionBudget, `maxUnavailable` | `pdb.yaml`, `deployment.yaml` |
| Task security group | NetworkPolicy | `networkpolicy.yaml` |
| Task role | Service account + IAM role through Pod Identity | `terraform/modules/lb-controller-iam` |
| Task execution role (pull image, write logs) | Node IAM role | `nodes.tf` |
| awsvpc network mode (each task gets an ENI IP) | VPC CNI (each pod gets a VPC IP) | `addons.tf` |
| CPU and memory at task level | `resources.requests` and `limits` per container | `values.yaml` |
| Task definition JSON in Terraform | Helm chart (templates plus values) | `charts/web` |
| ECS console / `aws ecs describe-*` | `kubectl get` / `kubectl describe` | see "Looking around" |

## Each piece

### The control plane

The control plane is the API server, the database it uses (etcd), the scheduler and the
controller manager. On EKS, AWS runs it across three zones and you pay 0.10 USD an hour
for it. You never see its servers. You talk to it through the Kubernetes API with
`kubectl`, and EKS puts network interfaces for it in your private subnets so the nodes can
reach it privately.

**Version and support.** Each Kubernetes version gets 14 months of standard support on
EKS, then 12 months of extended support at 0.60 USD an hour instead of 0.10. The cluster
here sets `upgrade_policy { support_type = "STANDARD" }`, so it is upgraded instead of
moving into extended support. With no version set, it uses the version EKS marks as the
default.

**Who can use the cluster.** EKS access entries map an IAM identity to Kubernetes
permissions. The identity that runs `terraform apply` becomes cluster admin. Older clusters
used a ConfigMap called `aws-auth` for this, which was easy to break; access entries are
managed through the EKS API instead.

### Worker nodes

Pods need machines to run on. A **managed node group** is an Auto Scaling group of EC2
instances that EKS creates, joins to the cluster, and drains one at a time during updates.
This is the part Fargate hides on ECS. (EKS can also run pods on Fargate, or let EKS Auto
Mode manage nodes, but plain node groups show more of how it works.)

Each node runs the **kubelet** (the agent that starts pods), a container runtime
(containerd) and **kube-proxy** (which makes Service IPs work on that node).

The launch template sets **IMDSv2 with a hop limit of 1**. The instance metadata service
hands out the node role's credentials. With a hop limit of 1, a request from inside a pod
(one extra network hop) never gets an answer, so a pod can't use the node's role.

**How many pods fit.** With the VPC CNI each pod uses a real IP address from the subnet,
and an instance type can only hold so many network interfaces and IPs. A t3.small takes
11 pods. That is why the private subnets are /20s and why small nodes fill up quickly.

### Add-ons

EKS managed add-ons are core cluster software that AWS packages, versions and patches:

- **vpc-cni** gives each pod an IP from the VPC, so an ALB can send traffic straight to a
  pod (target type `ip`), the same as an awsvpc task on ECS. Network policy is turned on
  here, so NetworkPolicy objects are enforced.
- **kube-proxy** routes traffic for Service IPs to the right pods.
- **coredns** is the cluster DNS. A pod reaches the app at `web.web.svc.cluster.local`
  (or just `web.web`).
- **metrics-server** collects CPU and memory per pod. The HPA and `kubectl top` need it.
- **eks-pod-identity-agent** hands out IAM credentials to pods that have a Pod Identity
  association.

The first three must exist before nodes join, because a node isn't Ready until its
networking works. coredns and metrics-server are Deployments, so they need a node to run on.
`addons.tf` installs them in two groups for that reason.

### Pods and the Deployment

A **pod** is one or more containers that run together on one node and share an IP. Here
it is one nginx container. A **Deployment** keeps a number of identical pods running and
replaces them during an update, like an ECS service.

Settings in `deployment.yaml` and what they do:

- `strategy.rollingUpdate.maxUnavailable: 0` and `maxSurge: 1`: start one new pod, wait
  until it is ready, then stop one old pod. Same as ECS minimum healthy 100%, maximum 200%.
- **Readiness probe** (`/health` every 5 s): a pod gets traffic only while this passes.
  The ALB target group also only sends traffic to ready pods.
- **Liveness probe** (`/health` every 10 s): if this fails 3 times, the kubelet restarts
  the container.
- **requests** (50m CPU, 32Mi memory): what the scheduler reserves on a node. 1000m is one
  vCPU. The HPA measures CPU use as a percentage of the request.
- **limits** (200m CPU, 64Mi memory): the most the container can use. Over the memory
  limit, the container is killed (OOMKilled). Over the CPU limit, it is slowed down.
- **securityContext**: runs as UID 10001, not root, with a read-only root filesystem, no
  Linux capabilities and the default seccomp profile. `/tmp` is an `emptyDir` volume, the
  only writable place, the same as the writable /tmp volume on the Fargate version.
- **preStop sleep 10 s**: when a pod is told to stop, it is taken out of the Service and
  the ALB, but that takes a few seconds to spread. Sleeping first means requests that are
  still on their way get an answer. The kind test checks a rolling restart drops none.
- **topologySpreadConstraints**: put the pods in different zones, then on different
  nodes, when possible.
- `automountServiceAccountToken: false`: the app never calls the Kubernetes API, so it
  doesn't get a token.

### Service

A **Service** gives the pods one stable name and virtual IP inside the cluster and spreads
traffic across the ready ones. Pods come and go with new IPs; the Service stays. The
Service finds its pods by **labels** (`app.kubernetes.io/name` and `instance`), which is
how most things in Kubernetes are connected.

`type: ClusterIP` means it is only reachable inside the cluster. Outside traffic comes in
through the Ingress.

### Ingress and the AWS Load Balancer Controller

An **Ingress** is a rule: "send HTTP requests for this host and path to that Service".
Kubernetes itself does nothing with it. A controller has to watch Ingress objects and make
them real.

The **AWS Load Balancer Controller** runs as two pods in `kube-system`. For each Ingress
with `ingressClassName: alb` it creates an ALB, a listener, rules, a target group and
security groups, and keeps the target group's list of pod IPs up to date as pods change.
The annotations in `charts/values-eks.yaml` are its settings (internet-facing, target type
`ip`, health check path).

It finds subnets by their tags: `kubernetes.io/role/elb` for internet-facing load balancers
and `kubernetes.io/role/internal-elb` for internal ones (`terraform/modules/network`).

Because the controller made the ALB, Terraform doesn't know about it. If you destroy the
cluster first, the ALB is left running and its security group stops the VPC from being
deleted. That is why `scripts/destroy.sh` removes the app first and waits for the ALB to go.

### Pod Identity (IAM for pods)

The controller calls the EC2 and ELB APIs, so it needs IAM permissions. **EKS Pod
Identity** ties an IAM role to one Kubernetes **service account** in one namespace. Pods
that run as that service account get the role's credentials from the Pod Identity agent;
other pods don't. It is the Kubernetes version of an ECS task role.

The role trusts the `pods.eks.amazonaws.com` service. The association
(`aws_eks_pod_identity_association`) names the cluster, namespace and service account.

The older way is **IRSA** (IAM roles for service accounts): an OIDC provider per cluster,
a trust policy that checks the service account name, and an annotation on the service
account. Many clusters still use it, so it is worth knowing both.

### HorizontalPodAutoscaler

The HPA checks average CPU across the pods every 15 seconds and changes the Deployment's
replica count to keep it near 70% of the request, between 2 and 4 pods. This is target
tracking, like ECS Service Auto Scaling. When the HPA is on, the chart leaves `replicas`
out of the Deployment so Helm and the HPA don't fight over it.

Scaling pods only helps while there is room on the nodes. Adding nodes when pods don't fit
is the job of a cluster autoscaler or Karpenter, which this project leaves out.

### PodDisruptionBudget

A **PDB** limits voluntary disruptions, such as a node being drained for an update.
`minAvailable: 1` means a drain can't evict a pod if that would leave fewer than one
running. It doesn't protect against a node crashing; that is what running 2 pods in
different zones is for.

### NetworkPolicy

A **NetworkPolicy** is a firewall for pods, chosen by labels. The one here lets traffic in
on port 8080 only and lets the pods out for DNS only. On ECS you would do this with the
task's security group. On EKS the VPC CNI enforces it once network policy is turned on in
the add-on.

### Helm

**Helm** packages Kubernetes YAML as a **chart**: templates plus a `values.yaml` of
settings. `helm upgrade --install` renders the templates with your values and applies
them as a **release**, keeping a history so `helm rollback` can go back. It plays the part
that the task definition and service resources play in Terraform for ECS.

`--set image.tag=...` at deploy time is the same idea as registering a new task definition
revision with a new image.

## How a request reaches the app

1. The browser looks up the ALB's DNS name and connects on port 80.
2. The ALB listener rule matches path `/` and forwards to the target group.
3. The target group holds pod IPs (target type `ip`), kept current by the controller.
4. The request goes straight to a pod's IP on port 8080 in a private subnet. The
   NetworkPolicy allows port 8080, and the node's security group allows the ALB.
5. nginx answers.

Inside the cluster, a pod calling `http://web.web/` asks coredns for the Service IP, and
kube-proxy on the calling node sends it to one of the ready pods.

## Looking around

After `scripts/deploy.sh`:

```bash
kubectl get nodes -o wide                      # the EC2 workers, their zones and IPs
kubectl get pods -A                            # everything running, all namespaces
kubectl -n web get deploy,rs,pods,svc,ingress,hpa,pdb,networkpolicy
kubectl -n web describe pod <name>             # events: scheduling, image pull, probes
kubectl -n web logs deploy/web                 # nginx access log
kubectl top pods -n web                        # CPU and memory (metrics-server)
kubectl -n kube-system logs deploy/aws-load-balancer-controller   # ALB changes
helm list -A                                   # Helm releases
helm -n web history web                        # release history
```

Things to try:

- **Self-healing:** `kubectl -n web delete pod <name>` and watch a new one start
  (`kubectl -n web get pods -w`).
- **Rolling update:** `kubectl -n web rollout restart deploy/web`, then
  `kubectl -n web rollout status deploy/web`.
- **Rollback:** `helm -n web rollback web 1`.
- **Autoscaling:** put load on the ALB (for example `hey` or a loop of `curl`) and watch
  `kubectl -n web get hpa -w`.
- **Drain a node:** `kubectl drain <node> --ignore-daemonsets --delete-emptydir-data` and
  see the PDB keep one pod running. `kubectl uncordon <node>` afterwards.
- **A failed probe:** `helm upgrade web charts/web -n web --reuse-values --set probes.path=/nope`
  and see the new pod never become ready while the old ones keep serving. Roll back after.

## Reading a Checkov result

Checkov reads the Terraform, the Helm chart (rendered with `helm template`), the
Dockerfile and the workflow files, and compares each resource with a list of rules. It
never calls AWS or the cluster, so it only knows what the code says.

Run on your machine, a failed check looks like this. In CI the same check shows as a
row in the summary table.

```
Check: CKV_AWS_51: "Ensure ECR Image Tags are immutable"
	FAILED for resource: aws_ecr_repository.app
	File: /terraform/main.tf:37-48
```

- **The ID.** `CKV_` checks look at one resource. `CKV2_` checks look at how resources
  connect, for example whether an S3 bucket has a public access block, which is a
  separate resource. The middle part says what it covers: `AWS`, `K8S`, `GHA` (GitHub
  Actions), `DOCKER`, `SECRET`.
- **The sentence** says what the check wants, not what is wrong. Here: tags should be
  immutable, and this repository's tags can be overwritten.
- **The resource** is the Terraform address. `module.eks.aws_eks_cluster.this` is the
  resource named `this` inside the `eks` module. For the chart it is the Kubernetes
  kind, namespace and name.
- **The file and lines** point at the resource block. For a module, that is the file
  inside the module, not the place that calls it.

`checkov --list | grep CKV_AWS_51` shows the check's sentence and the resource types it
looks at. To read more, search the ID on the web for its policy page.

The free version of Checkov gives no severities, so the pipeline fails on every failed
check. Each finding then gets one of two answers:

1. **Fix it** when it is a real risk and cheap to fix.
2. **Skip it with a reason** when it is a choice, such as a cost trade-off for a demo.
   The skip goes inside the resource, so the reason sits next to the code it is about:

   ```hcl
   resource "aws_ecr_repository" "app" {
     #checkov:skip=CKV_AWS_136:Uses ECR's default AES-256 encryption, not a KMS key.
   ```

   In a Helm template the skip is an annotation, as in
   `charts/web/templates/tests/test-connection.yaml`. A check that never fits the
   repository can be skipped for all of it under `skip-check` in `.checkov.yaml`, with a
   comment after the ID. The four chart skips there are this kind.

`scripts/checkov_summary.py` turns the JSON report into the table on each CI run's
summary page: counts per framework, each failed check with its file and lines, and each
skip with its reason. It fails the job if a skip has no reason.

To run the same scan on your machine, from the repository root:

```bash
pip install "checkov==3.4.20"
checkov --config-file .checkov.yaml --quiet   # --quiet shows only failed checks
```

### What Checkov doesn't catch

A clean scan means the code passes Checkov's rules, not that it is safe. Checked with
Checkov 3.4.20, these pass with no finding:

- A password in plain text in an ECS container's `environment`, such as
  `{ name = "DB_PASSWORD", value = "changeme123" }`. It belongs in `secrets`, read from
  Secrets Manager or Parameter Store.
- A CloudWatch alarm with no `alarm_actions`. `CKV_AWS_319` only checks that actions
  are not turned off, so an alarm that notifies nobody still passes.
- An ECS service with no `deployment_circuit_breaker`, so a broken release keeps
  retrying instead of rolling back.

The first two also apply to the CloudWatch alarms you would add around an EKS cluster.
On the Kubernetes side, a plain-text password in a Deployment's `env` is the same
mistake as the first one: it belongs in a Secret.
These are things to look for in review, and each one could be a new Checkov check.

## Questions I can now answer

**What is the difference between a liveness and a readiness probe?**
Readiness decides whether a pod gets traffic; failing it takes the pod out of the Service
and the ALB without restarting it. Liveness decides whether the container is stuck;
failing it restarts the container. Using the same endpoint for both is fine for a simple
app, but a liveness check that depends on a database can restart every pod at once when
the database is slow.

**What is the difference between requests and limits?**
Requests are reserved and used for scheduling and for the HPA percentage. Limits are a
ceiling. Memory over the limit kills the container; CPU over the limit is throttled.

**How does a pod get AWS permissions?**
Through its service account: Pod Identity or IRSA ties an IAM role to it. Not through the
node role, which this project blocks from pods with the IMDS hop limit.

**How does traffic get from the internet to a pod on EKS?**
ALB created by the AWS Load Balancer Controller from an Ingress, target type `ip`, straight
to the pod IP that the VPC CNI gave it.

**Why did the VPC fail to delete?**
Usually a load balancer or security group that a controller created and Terraform didn't
know about. Remove the Kubernetes objects first, so the controller cleans up, then destroy.

**How do you upgrade an EKS cluster?**
Control plane first (one minor version at a time), then the add-ons, then the node groups
(EKS replaces nodes one by one, respecting PDBs). Check for removed APIs before each step.

**ECS or EKS?**
ECS is simpler and has no control plane fee; it fits teams that run containers only on
AWS. EKS costs more to run and learn, but uses the same tools and charts on any cloud and
has a large ecosystem (Helm charts, operators, GitOps).

**How do you read a Checkov finding, and what do you do with it?**
The ID says which rule, the sentence says what the rule wants, and the resource and file
say where. Fix it if it is a real risk and cheap to fix. Otherwise skip it next to the
resource with a written reason, so a reviewer sees the choice and why it was made.
