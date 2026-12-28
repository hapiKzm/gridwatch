# Deployment tutorial: Kubernetes, Helm, Terraform and AWS

This page explains the ideas in simple words and shows the correct order of steps for each one. For more Kubernetes and Helm commands and errors, see the [Kubernetes + Helm cheat sheet](kubernetes-cheatsheet.md). For containers, see [Docker basics](docker-basics.md).

Commands are for PowerShell, from the project root, unless a step says "on the machine".

## 1. The big picture

![From code to a running system](images/06-deploy-map.svg)

You write code once and build **one Docker image** per service. That image can run in two places:

- **Road A:** Kubernetes on your laptop (kind), started by Helm. Free, good for learning and testing.
- **Road B:** a rented machine at AWS (EC2), started by Docker Compose. Terraform creates the machine.

| Tool | In one sentence | Like in real life |
|---|---|---|
| Docker image | Your app with everything it needs, in one package | A packed lunch box |
| Kubernetes | Keeps the containers running the way you asked | A shift manager who replaces sick staff |
| Helm | Installs all Kubernetes files as one versioned package | An installer with an undo button |
| Terraform | Creates cloud resources from text files | A building drawing plus the builder |
| AWS | Rents you machines, storage and more | A landlord |
| ECR | Stores your Docker images in AWS | A private warehouse |
| EC2 | A rented computer | A rented room |
| IAM | Decides who may do what | Key cards for doors |

Our CI tests the code and builds the images to prove that they build. It does **not** push them anywhere. Pushing to ECR is a manual step for now.

## 2. Kubernetes

### The idea

You do not say "start this container". You say "I want 2 alert pods, always". Kubernetes compares what you **want** with what **exists**, and fixes the difference again and again.

![Kubernetes flow](images/07-kubernetes-flow.svg)

### Words

| Word | Simple meaning |
|---|---|
| Pod | The smallest thing that runs: usually one container |
| Deployment | "Keep N copies of this pod running" |
| Service | A fixed name for pods, because pod IPs change |
| ConfigMap | Normal settings |
| Secret | Passwords. Only encoded, not encrypted, by default |
| PVC | A request for a disk that survives a pod restart |
| Init container | A small container that must finish before the app starts |
| Node | A machine that runs pods |

### Correct flow

1. Build the image with a **new tag**: `docker build -t gridwatch-alert:v3 alert-service`
2. Copy it into the cluster: `kind load docker-image gridwatch-alert:v3 --name gridwatch`
3. Check which cluster you are talking to: `kubectl config current-context` (must say `kind-gridwatch`)
4. Make sure the Secret exists: `kubectl get secret gridwatch-secrets`
5. Deploy with Helm (chapter 3).
6. Look: `kubectl get pods`
7. If a pod is not healthy: `kubectl describe pod <pod>` first, then `kubectl logs <pod>`

### Remember

- Changing a file changes nothing until you apply it.
- An init container makes an app wait for Postgres. A readiness probe only stops traffic; it does not make the app wait.
- 3 Kafka partitions means at most 3 alert pods do work. A 4th one sits idle.

## 3. Helm

### The idea

GridWatch needs many Kubernetes files. Helm treats them as **one package**. The files have empty places, and `values.yaml` fills them.

![Helm flow](images/08-helm-flow.svg)

### Words

| Word | Simple meaning |
|---|---|
| Chart | The package: templates + default values |
| Template | A YAML file with empty places such as `{{ .Values.alert.imageTag }}` |
| Values | What goes in the empty places |
| Release | One installed chart. Ours is called `gridwatch` |
| Revision | A version number. Every upgrade adds one |

### Correct flow

1. Change `values.yaml`, for example `alert.imageTag: v3`.
2. Find mistakes: `helm lint helm/gridwatch`
3. See the finished YAML without changing anything: `helm template gridwatch helm/gridwatch`
4. Deploy: `helm upgrade gridwatch helm/gridwatch`
5. Wait for the new pods: `kubectl rollout status deployment alert`
6. Broken? `helm history gridwatch`, then `helm rollback gridwatch <revision>`

### Remember

- A rollback creates a **new** revision with the old content. It does not erase history.
- A rollback changes Kubernetes objects, **not your data**. A database migration is not undone.
- Passwords stay out of the chart. They are in `helm/secrets.local.yaml`, which Git ignores.
- Do not mix `helm upgrade` with manual `kubectl edit`. You get two truths.

## 4. Terraform (infrastructure as code)

### The idea

You could click a machine together on the AWS website, but nobody would remember how. With Terraform you write down what you want, and it creates it. The same files give the same result next time.

![Terraform flow](images/09-terraform-flow.svg)

### Words

| Word | Simple meaning | In `infra/` |
|---|---|---|
| Provider | The plugin that talks to a cloud | `aws` in `main.tf` |
| Resource | Something Terraform **creates** | `aws_instance.gridwatch` |
| Data source | Something Terraform only **looks up** | `data.aws_vpc.selected` |
| Variable | A value you give from outside | `ssh_allowed_cidr` |
| Output | A value it prints at the end | `ec2_public_ip` |
| State | Terraform's memory of what it created | `terraform.tfstate` |
| Drift | Real AWS is different from your files | someone changed it by hand |

How to read a name: `aws_security_group.gridwatch_security.id` is **type . name . field**. A data source has `data.` in front.

### Correct flow

Run these inside `infra/`:

1. `terraform init` (first time, or after a new provider)
2. `terraform fmt`
3. `terraform validate`
4. `terraform plan`, and **read it**
5. `terraform apply`
6. Commit the `.tf` files and `.terraform.lock.hcl`
7. Remove what costs money when you are done (chapter 9)

### Remember

- State can contain secrets. Never commit `*.tfstate` or `*.tfvars`.
- `-/+` in the plan means the old one is deleted first.
- In a team, state lives in a shared place such as S3 with locking, so two people cannot change it at the same moment.
- A plain `terraform destroy` tries to remove **everything** in the folder: machine, role, firewall and ECR repositories. AWS refuses to delete a repository that still has images (unless `force_delete = true`), so you end up with a half-removed setup.

## 5. AWS: the map

![GridWatch on AWS](images/10-aws-overview.svg)

| Word | Simple meaning |
|---|---|
| Account | Your own space at AWS, with one bill |
| Region | Where the machines are. Ours: `eu-north-1`, Stockholm |
| VPC | Your private network inside AWS |
| Subnet | A part of that network, in one data centre zone |
| Security group | A firewall around the machine |
| AMI | The disk image a new machine starts from (ours: Amazon Linux 2023) |
| Instance type | The size of the machine: CPU and memory |
| User data | A script that normally runs only on the first boot |
| Budget | Sends an alert when costs pass a limit. It does not stop anything |

### Correct flow for a new AWS account

1. Turn on MFA for the root user, then stop using root.
2. Create a budget alert **before** the first resource.
3. Create an IAM user or role for daily work.
4. Run `aws configure` on your laptop. Never paste keys in code, chat or commits.
5. Check who you are: `aws sts get-caller-identity`

### Security group: in and out

- **Ingress** = who may come in. Ours: only port 22, only from your IP.
- **Egress** = where the machine may go. Ours: everywhere, because it must download Docker and images.
- Replies to allowed traffic are allowed automatically.

## 6. IAM: who may do what

| Word | Simple meaning |
|---|---|
| User | A person or program with fixed keys |
| Role | A set of rights that something can **borrow** for a short time |
| Policy | The list of what is allowed |
| Trust policy | Who may borrow the role. Ours: EC2 |
| Instance profile | The holder that connects a role to an EC2 machine |
| SCP | A rule from the organization above your account. Its "deny" always wins |

![IAM role flow](images/11-iam-role-flow.svg)

The address `169.254.169.254` only works from inside the machine. Version 2 (IMDSv2) asks for a short-lived token first, which makes it harder for an attacker to trick your app into giving the keys away. The AWS CLI does all of this for you.

### Correct flow

1. Create the role with a trust policy for `ec2.amazonaws.com`.
2. Attach the smallest policy that works: `AmazonEC2ContainerRegistryReadOnly`.
3. Put the role in an instance profile, and give that to the machine.
4. On the machine, `aws sts get-caller-identity` must show `assumed-role/gridwatch_role`.
5. Never run `aws configure` on the machine.

## 7. ECR: your image store

An image name has three parts: `<registry>/<repository>:<tag>`

Example: `<account-id>.dkr.ecr.eu-north-1.amazonaws.com/gridwatch-alert:v3`

### Correct flow

1. Log in (valid for 12 hours):

   ```powershell
   aws ecr get-login-password --region eu-north-1 | docker login --username AWS --password-stdin <account-id>.dkr.ecr.eu-north-1.amazonaws.com
   ```

2. Build: `docker build -t gridwatch-alert:v3 alert-service`
3. Give it the full name: `docker tag gridwatch-alert:v3 <registry>/gridwatch-alert:v3`
4. Upload: `docker push <registry>/gridwatch-alert:v3`
5. Change the tag in `docker-compose.ec2.yml`.

Our tags are **IMMUTABLE**: `v2` can never be overwritten. A change needs a new tag, so you always know which code is running.

## 8. SSH and the tunnel

SSH uses two keys. The **public** key goes on the server and may be in Git. The **private** key stays on your laptop, always.

Mailpit and the APIs are not open to the internet. You reach them through a tunnel:

![SSH tunnel](images/12-ssh-tunnel.svg)

```powershell
ssh -i $HOME\.ssh\gridwatch-ec2 -L 8025:localhost:8025 -L 8082:localhost:8082 ec2-user@<ip>
```

Keep that window open and visit `http://localhost:8025`.

Two locks protect these services: the security group only allows port 22, and `127.0.0.1:8025:8025` in Compose listens only inside the machine.

## 9. EC2: one full session

![EC2 session](images/13-ec2-session.svg)

### Correct flow

1. In `infra/`: `terraform plan`, then `terraform apply`. Note the IP it prints.
2. Wait about 2 minutes for the start script. If Docker is missing, read `/var/log/cloud-init-output.log` on the machine.
3. Copy the files from the project root:

   ```powershell
   $key = "$HOME\.ssh\gridwatch-ec2"
   ssh -i $key ec2-user@<ip> "mkdir -p gridwatch/docker"
   scp -i $key docker-compose.ec2.yml .env.ec2 ec2-user@<ip>:gridwatch/
   scp -i $key -r docker/postgres ec2-user@<ip>:gridwatch/docker/
   ```

4. On the machine: log in to ECR (chapter 7, step 1).
5. On the machine, inside `gridwatch`:

   ```bash
   chmod 600 .env.ec2
   docker compose --env-file .env.ec2 -f docker-compose.ec2.yml up -d
   docker compose --env-file .env.ec2 -f docker-compose.ec2.yml ps
   ```

6. Test through the tunnel: send a reading above the limit, then find the email in Mailpit.
7. Remove only the machine, inside `infra/`. Check that it says **1 to destroy**:

   ```powershell
   terraform destroy "-target=aws_instance.gridwatch"
   ```

### Stop, reboot or destroy?

| Action | Data on the disk | Public IP | Cost |
|---|---|---|---|
| Reboot | stays | same | continues |
| Stop, start later | stays | **new** | only the disk while stopped |
| Destroy | **gone** | gone | none for the machine |

After a reboot, containers come back because of `restart: unless-stopped`. A container that you stopped by hand stays off.

## 10. A code change, from start to finish

1. New branch, change the code, run the tests: `mvnw verify`
2. Push, open a PR, wait for green CI, merge.
3. Build an image with a new tag, for example `v3`.
4. **Road A:** `kind load` → change `values.yaml` → `helm upgrade` → `kubectl rollout status`
5. **Road B:** `docker push` to ECR → change the tag in `docker-compose.ec2.yml` → copy it to the machine → `docker compose ... up -d`
6. Test one reading until the email arrives.
7. Broken? Go back to the old tag. That is why tags never change.

## 11. When something is wrong

| You see | Likely reason | Do this |
|---|---|---|
| `ErrImageNeverPull` | Image is not in the kind cluster | `kind load ... --name gridwatch` |
| `CrashLoopBackOff` | App starts and dies | `kubectl logs <pod> --previous` |
| `Init:0/1` for a long time | Postgres is not reachable | Logs of the init container |
| SSH **times out** | Your IP changed, so the firewall blocks you | Update `terraform.tfvars`, then apply |
| SSH says **permission denied** | Wrong key or wrong user | Use `-i` and `ec2-user` |
| ECR says **no basic auth credentials** | Login missing or older than 12 hours | Log in to ECR again |
| Instance type not eligible for Free Tier | Free plan allows only some types | Use `c7i-flex.large` |
| Script fails with `\r` errors | Windows line endings | `*.sh text eol=lf` in `.gitattributes` |
| New password in `.env.ec2` does not work | Postgres and RabbitMQ read it only when their volume is new | Change it inside the service, or start with new volumes (deletes data) |
| Old public IP in the output | Machine was stopped and started | `terraform apply` |

## 12. Check yourself

Answer without looking:

1. What is the difference between a Deployment and a Service?
2. Why does alert need an init container and not only a readiness probe?
3. What does `helm rollback` not undo?
4. Which three things does `terraform plan` compare?
5. What does `-/+` mean, and why is it dangerous for a database?
6. Why is a role safer than an access key on EC2?
7. Why can you open Mailpit when only port 22 is open?
8. Why use immutable image tags?
9. What is lost when you destroy the machine but not when you stop it?
