# GridWatch: From Events to AWS


## 01 · Start with the problem

GridWatch monitors electricity substations. A sensor reports a temperature or load. If a value is too high, the system creates a maintenance work order and sends a technician an email.

You built more than three Java applications. You practised how to move data between applications, keep data safe, package applications, run them locally and in AWS, and review infrastructure changes before applying them.

**How to use this guide:** read the concepts first, follow the numbered flow, then try the checkpoint. Commands are examples to study, not a script to paste from top to bottom. Some create resources or delete data; their purpose is stated beside them.

**Snapshot:** based on our practice and the repository checked on 27 December 2026. The EC2 machine was deleted at the end of the session. Its old IP addresses are no longer connection instructions. The ECR repositories and the infrastructure configuration remain. No current AWS cost or free-tier entitlement is assumed here.

```mermaid
flowchart TD
 S["Application images"] --> K["Load into kind"]
 S --> E["Push to ECR"]
 K --> H["Helm: Kubernetes resources"]
 E --> C["Terraform EC2; run Compose"]
```

### The layers, in easy words

| Layer | Question it answers | What you used |
|---|---|---|
| Business logic | What should happen to a reading? | Java + Spring Boot |
| Messaging | How can services communicate without being available at the same moment? | Kafka + RabbitMQ |
| Data | What must survive application restarts? | PostgreSQL + persistent storage |
| Packaging | How do we run the same application elsewhere? | Docker images |
| Local orchestration | How do we start several containers on one machine? | Docker Compose |
| Cluster orchestration | How do we keep desired application copies running? | Kubernetes + kind |
| Kubernetes packaging | How do we reuse and version a set of manifests? | Helm |
| Infrastructure | How do we describe cloud resources in files? | Terraform |
| Cloud services | Where do the server and private images live? | EC2 + ECR + IAM + VPC |
| Delivery and evidence | How do we review, test and share changes? | Git, pull requests, CI, metrics and logs |

**Important relationship:** EC2 is a virtual machine; ECR is image storage. ECR does not run containers. Terraform created AWS resources. On EC2, Docker Compose started the applications. Our local Kubernetes practice used Helm. We did not deploy an AWS Kubernetes cluster in this exercise.

## 02 · The whole application flow

```mermaid
flowchart TD
 I["Ingest"] --> K["Kafka readings"]
 K --> A["Alert"]
 A --> D["Database: gridwatch"]
 A --> R["RabbitMQ work orders"]
 R --> N["Notifier"]
 N --> ND["Database: notifier"]
 N --> M["Mailpit email"]
```

### Follow one reading

1. A client sends JSON to `POST /api/readings` on ingest.
2. Ingest validates the fields, assigns a reading ID, and publishes a Kafka event. A successful response means the reading was accepted, not that an email has already arrived.
3. Alert consumes the event, checks whether the reading ID already exists, and stores the reading in the `gridwatch` database.
4. If the temperature is above 90, or load is above 100, alert opens a work order.
5. After the database transaction commits, alert publishes the work-order event to RabbitMQ.
6. RabbitMQ routes a copy to the notifier queue and a copy to the audit queue according to their bindings.
7. Notifier checks notification history, sends the email through SMTP, and records the notification in the `notifier` database.
8. Mailpit catches the email so you can inspect it without emailing real technicians.

| Service | Main job | Interface used in this project |
|---|---|---|
| ingest | Accept and publish readings | HTTP 8082; Kafka producer |
| alert | Store readings; apply limits; manage work orders | HTTP 8081; Kafka consumer; RabbitMQ publisher |
| notifier | Deliver work-order emails | RabbitMQ consumer; SMTP client; HTTP management/health 8083 |
| PostgreSQL | Store application records | TCP 5432 |
| Kafka | Retain reading events | Compose apps: `kafka:29092`; local chart: `kafka:9092` |
| RabbitMQ | Route work-order messages to queues | AMQP 5672; management UI 15672 when exposed |
| Mailpit | Catch test email | SMTP 1025; web UI 8025 |

**Two databases, one database server:** alert owns data in `gridwatch`; notifier owns data in `notifier`. They share a PostgreSQL process in this practice setup. “Each service owns its data” does not mean you created two separate database servers.

<details><summary>Check yourself: why does an accepted HTTP request not prove email delivery?</summary><p>The work happens asynchronously. Kafka consumption, database processing, RabbitMQ routing and email delivery happen after the request is accepted. Check the downstream result as well.</p></details>

## 03 · Kafka: a retained stream of events

### Why it is here

Imagine ingest calls alert directly. If alert is down, ingest must fail, wait, or implement another place to keep work. Kafka gives the producer and consumer a buffer between them. Readings can wait while alert is temporarily unavailable, within retention and storage limits.

An **event** is a fact: “substation DEV-01 reported temperature 95.5.” A Kafka **topic** is a named stream of such facts. A **broker** is a Kafka server. A **producer** writes records; a **consumer** reads them. Our practice uses one broker, so it is not a highly available Kafka cluster.

### The words that explain scaling

| Word | Easy explanation | Example |
|---|---|---|
| Topic | Named stream | `gridwatch.readings` |
| Partition | One ordered lane inside the topic | Three partitions in the topic declaration |
| Offset | Record position within one partition | Partition 1, offset 42 |
| Key | Input used to choose the partition | `substationId` |
| Consumer group | Readers sharing a group's work | `alert.gridwatch` |
| Committed offset | The group's saved reading position | A bookmark for each partition |
| Lag | Difference between end position and consumer progress | Waiting readings |
| Retention | Time/size policy for keeping records | Configurable; not “forever” |
| DLT | Topic for records that cannot be handled normally | `gridwatch.readings-dlt` |

```mermaid
flowchart TD
 P0["Partition 0"] --> A["Alert consumer A"]
 P1["Partition 1"] --> A
 P2["Partition 2"] --> B["Alert consumer B"]
```

With three partitions and two alert consumers in the same group, one can receive two partitions and the other one partition. The exact assignment may differ. A fourth consumer in that same group normally has no partition to process. Another consumer group can independently read the topic with its own offsets.

**Order is per partition.** Keeping the same key and stable partitioning normally keeps a substation's readings together. It does not create one global order across every partition. Changing the partition count can change key placement.

### Correct implementation flow

1. Define the reading JSON: ID, substation, sensor type, value and time.
2. Create the topic with the intended partition count and replication factor.
3. Configure the producer's bootstrap address and JSON serialization.
4. Send with the substation ID as key; handle send failures before claiming acceptance.
5. Configure the consumer group and deserialization.
6. Validate and process the event inside the application transaction.
7. Commit progress only according to the chosen success/error handling policy.
8. Retry temporary failures; route permanently invalid or exhausted records to the DLT.
9. Test downtime, duplicate delivery, lag and recovery.

**Duplicate delivery is possible.** A consumer may save data and crash before committing its offset. Kafka can deliver that record again. The reading ID and database constraint help make the operation idempotent: repeating it should not create a second business result. An existence check alone is not a complete concurrency guarantee; database constraints matter too.

### Useful inspection commands — EC2 shell

```bash
docker compose --env-file .env.ec2 -f docker-compose.ec2.yml exec kafka \
  /opt/kafka/bin/kafka-topics.sh --bootstrap-server kafka:29092 \
  --describe --topic gridwatch.readings

docker compose --env-file .env.ec2 -f docker-compose.ec2.yml exec kafka \
  /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server kafka:29092 \
  --describe --group alert.gridwatch
```

Look for partition leaders, assigned consumers and lag. A single broker with replication factor one has no broker-failure redundancy. Keeping events in Kafka is useful, but a disk loss can still lose those events.

**Network trap we fixed:** inside a container, `localhost` means that container. Alert must contact the Kafka service address, not its own loopback. Kafka's advertised listeners must also return an address the client can reach; fixing only the bootstrap address is not always enough.

## 04 · RabbitMQ: route messages and track delivery

### Why a second messaging system?

Kafka was used for the sensor history stream. RabbitMQ was used for routing work-order notifications to workers. This is a learning design, not a rule that every system needs both. Either product can support more patterns than this exercise uses.

A **queue** holds pending messages. An **exchange** receives published messages and routes them. A **binding** connects an exchange to a queue with a routing rule. A **routing key** is the label attached by the publisher.

```mermaid
flowchart TD
 E["Topic exchange"] -->|"work-order.*"| Q["Notifier queue"]
 E -->|"work-order.*"| AQ["Audit queue"]
 Q --> N["Notifier listener"]
 Q -->|"dead-letter"| DL["Failure queue"]
```

| Piece | GridWatch value | Meaning |
|---|---|---|
| Topic exchange | `gridwatch.work-orders` | Routing desk |
| Binding | `work-order.*` | Match one word after the dot |
| Notifier queue | `notifier.work-orders` | Notifications waiting for a worker |
| Audit queue | `audit.work-orders` | Independent copy for audit processing |
| Failed-message queue | `notifier.work-orders.dlq` | Park failures for inspection |

**Source-code detail:** our publisher builds the routing key from the enum, lowercased. An opened work order currently uses `work-order.open`; a closed one uses `work-order.closed`. Some older project notes say `work-order.created`. Use the live publisher/configuration as the source of truth.

### Delivery words

- **Acknowledgement (ack):** the consumer says it successfully handled a delivery. The broker can remove that delivery from the queue.
- **Reject/nack:** processing failed. Depending on the configuration, the delivery can be requeued or dead-lettered.
- **Publisher confirm:** the broker confirms a publication to the sender. This is different from the consumer's acknowledgement.
- **Durable queue:** its definition survives a broker restart when the broker's storage survives.
- **Persistent message:** requests durable storage for a message. Persistence, durable queues and publisher confirms address different failure points.
- **Prefetch:** limits how many deliveries a worker holds unacknowledged, helping distribute work.

### Correct setup and processing flow

1. Declare the exchange, queues and bindings before sending business traffic.
2. Save the work order in PostgreSQL.
3. Publish its event after the database commit, using the expected exchange and routing key.
4. The exchange routes copies to matching queues. Multiple workers on one queue compete for deliveries; they do not each get a copy.
5. The notifier validates the message and checks its business identifier against notification history.
6. It attempts the work. On success, the listener completes and acknowledgement follows the configured listener mode.
7. Retry temporary errors with a limit. Do not retry malformed data forever.
8. Reject exhausted deliveries to the configured dead-letter route; investigate before replaying them.

**A missing binding can lose a publication.** An unroutable message may be discarded depending on settings. Use mandatory returns/alternate routing and publisher confirms where required; inspect queue bindings rather than assuming “published” means “queued.”

### What the dashboard tells you

| Value | Meaning | Next question |
|---|---|---|
| Ready rises | Messages are waiting | Is notifier running and connected? |
| Unacked stays high | Workers received messages but have not acknowledged | Is processing slow or blocked? |
| DLQ rises | Messages exhausted the normal path | What error and dead-letter reason occurred? |
| Queue is empty, no email | Delivery may have completed, failed earlier, or never routed | Follow publisher, binding, listener and SMTP evidence |

### The reliability limit to understand

Publishing **after commit** avoids announcing a rolled-back work order. However, the process can crash after the database commit and before RabbitMQ accepts the publication. The current code does not show a transactional outbox to close this gap.

Similarly, SMTP email is not part of the PostgreSQL transaction. Email may be sent and then the database transaction may fail. A retry could send it again. The notification table helps skip normal redeliveries, but it does not prove exactly-once email under every crash. An outbox and a delivery strategy with idempotency support are follow-up improvements, not features we already proved.

<details><summary>Check yourself: two queues or two workers?</summary><p>Two matching queues receive independent copies. Two workers reading the same queue share deliveries. Use separate queues when both systems must independently receive the event.</p></details>

## 05 · PostgreSQL, Flyway and safe data

PostgreSQL stores durable business records. A **table** holds rows. A **primary key** identifies a row. A **transaction** groups database operations so they commit or roll back together. That transaction does not automatically include Kafka, RabbitMQ or SMTP.

**Flyway** applies ordered SQL migration files. It records applied migrations in `flyway_schema_history`. This lets a new environment create the same schema and lets later schema changes be reviewed in Git. Editing a previously applied migration is usually the wrong way to change a deployed database; add a new migration.

### Correct data flow

1. Start PostgreSQL on persistent storage.
2. Initialize the required databases and database users on a new cluster.
3. Let Flyway apply the versioned schema migrations.
4. Start applications with matching connection details and credentials.
5. Use primary keys and constraints to protect data rules.
6. Back up, test restoration, and keep a recovery procedure.

**A container restart is not the same as a container replacement.** A container's writable layer can survive stopping and starting that same container, but it is discarded when that container is removed. Store database files in a volume, not only in the container layer.

### The password trap we encountered

The official PostgreSQL container uses its initialization password when creating a new data directory. RabbitMQ's default-user initialization also does not replace an already stored user's password merely because an environment variable changes.

Changing `.env.ec2` alone makes applications use a new password while an existing database or broker may still expect the old one. For valuable data, change the stored credentials using the server's supported administration procedure and coordinate client configuration. For disposable test data, deliberately recreate the relevant storage, then initialize with the new passwords. Never use volume deletion as a routine password-rotation method for real data.

## 06 · Docker and Compose: run the application together

An **image** is a packaged application template. A **container** is an instance created from an image. An image is not a running process. A **Dockerfile** describes how to build it. A **registry** stores and distributes images.

Our Java Dockerfiles build a JAR and run it using a Java runtime. A multi-stage build separates the build tools from the final runtime image. The final image should not contain your private environment file or AWS access keys.

**Docker Compose** describes multiple containers, their networks, environment, dependencies and volumes in one YAML file. In this practice it manages one host at a time.

### Correct local flow — laptop, repository root

1. Make a private `.env` from the example and choose local development passwords.
2. Review the Compose services, ports, database initialization and volumes.
3. Build the application images and start the dependencies and applications.
4. Check health and logs; send a test reading and inspect a new email.
5. Change one piece, restart/recreate as required, then repeat the test.

```powershell
docker compose config --quiet
docker compose up -d --build
docker compose ps -a
docker compose logs --tail 100 alert notifier
```

`config --quiet` validates without dumping the resolved passwords. Plain `docker compose config` can print secret values after interpolation; do not paste it publicly.

### Port mapping and addresses

```yaml
ports:
  - "127.0.0.1:8082:8082"
```

Read this as **host address : host port : container port**. Only the EC2 host's loopback interface publishes this API. The application inside the container normally still listens on a container-reachable address, such as `0.0.0.0`. Binding the application itself only to its container loopback can break Docker forwarding.

| Where the caller runs | Database address | Kafka address | Why |
|---|---|---|---|
| App in Compose network | `db:5432` | `kafka:29092` | Docker service DNS |
| App in local kind namespace | `postgres:5432` | `kafka:9092` | Kubernetes Service DNS |
| Laptop through tunnel | Not publicly exposed | Not publicly exposed | Tunnel only the specific ports you need |

### Health and restart are different

A **healthcheck** asks whether the service is working. `depends_on` with `service_healthy` can wait for a dependency during Compose startup. A **restart policy** tells Docker what to do when a container exits or the daemon restarts. A health status alone does not automatically restart an unhealthy container.

| Policy | On ordinary container exit | After Docker daemon restart | If you manually stopped it |
|---|---|---|---|
| `no` | No automatic restart | No automatic restart | Remains stopped |
| `always` | Restart | Restart | Stays stopped until daemon restart or manual start |
| `unless-stopped` | Restart | Restart if it was not manually stopped | Remains stopped across daemon restart |

We added `restart: unless-stopped` to all seven core services, recreated/applied the containers, checked their actual policies, rebooted the host and verified all seven returned. A daemon restart does not rerun Compose's health-based dependency ordering; applications still need sensible retry/reconnection behavior.

**Apply a changed Compose setting with `up -d`.** A plain `restart` restarts existing containers; it does not apply the new configuration. `down` removes containers and the Compose network; `down -v` also removes the declared named volumes and can delete database/broker data.

## 07 · Kubernetes: keep desired state running

Compose and Kubernetes both describe applications, but their operation differs. Kubernetes continuously reconciles desired objects with actual cluster state. If a Deployment needs two Pods and one disappears, a controller creates a replacement. Docker restart policies also provide local recovery; Kubernetes adds cluster scheduling, controllers and a richer resource model.

**kind** runs Kubernetes nodes as Docker containers on your laptop. It is a learning/test cluster, not your EC2 machine. **kubectl** is the client. A **context** selects a cluster, credentials and a default namespace. We used `kind-gridwatch` and namespace `default`.

```mermaid
flowchart TD
 D["Deployment"] --> R["ReplicaSet"]
 R --> A["Alert Pod A"]
 R --> B["Alert Pod B"]
 S["Service selector"] --> A
 S --> B
```

| Concept | Easy explanation | What to check |
|---|---|---|
| Cluster | The managed set of nodes | Correct context |
| Node | Machine running workloads | Capacity and Ready state |
| Pod | Smallest scheduled unit; containers share its network | Status, logs and restarts |
| Deployment | Desired Pod template and replica count | Rollout and available replicas |
| ReplicaSet | Keeps the desired number of matching Pods | Normally managed by Deployment |
| Service | Stable name/address in front of selected endpoints | Matching labels and ready endpoints |
| ConfigMap | Non-secret configuration | Correct keys and mounts |
| Secret | Sensitive configuration object | Access control; no public manifests |
| Namespace | Logical scope for names and access | Same namespace as dependencies |
| PVC | Request for persistent storage | Bound status and actual Pod mount |
| PV | Storage resource bound to a claim | Storage location and reclaim policy |
| StorageClass | Rules for provisioning storage | Provisioner, binding mode, reclaim behavior |

**Labels join objects together.** If the Service selects `app: alert`, the Pod template must have that label. A running Pod with a wrong label can still be unreachable through the Service.

### Three Service types

- **ClusterIP:** reachable inside the cluster; the default. We used port-forwarding to access local practice services.
- **NodePort:** publishes a port on nodes, subject to network/firewall reachability.
- **LoadBalancer:** asks for a supported external load balancer; behavior depends on the environment/provider.

### Startup, readiness and liveness

| Mechanism | Question | Effect |
|---|---|---|
| Init container | Has prerequisite setup/waiting finished? | App container waits for successful completion |
| Startup probe | Has this slow-starting app started? | Delays normal readiness/liveness probing; repeated failure can restart container |
| Readiness probe | Should this Pod receive Service traffic now? | Controls ready endpoints; does not itself restart it |
| Liveness probe | Is the app stuck and needing restart? | Restarts container after configured failures |

Our chart has a PostgreSQL wait init container for alert and notifier. It runs an authenticated `SELECT 1` against the specific application database. It cannot create a missing database or fix a wrong password. The chart inspection did not establish that all three probe types are implemented; they are concepts for improvement.

### Correct learning/deployment flow — laptop

1. Check Docker and the kind cluster; select the intended context explicitly.
2. Build the three local images, then load them into the kind nodes.
3. Supply the private Secret, non-secret configuration and persistent storage.
4. Review the manifests or rendered Helm chart before applying changes.
5. Deploy dependencies and applications; inspect rollout, readiness and logs.
6. Port-forward an API and Mailpit, then test the whole event path.
7. Delete a stateless test Pod and verify replacement; do not casually restart an ephemeral database.

```powershell
kubectl --context kind-gridwatch get nodes
kubectl --context kind-gridwatch -n default get pods,svc,pvc
kind load docker-image gridwatch-ingest:v2 gridwatch-alert:v2 gridwatch-notifier:v2 --name gridwatch
kubectl --context kind-gridwatch -n default rollout status deployment/alert
kubectl --context kind-gridwatch -n default logs deployment/alert --tail=100
kubectl --context kind-gridwatch -n default describe pod POD_NAME
```

The local chart's app images use `imagePullPolicy: Never`: Kubernetes expects those images on the node already. This is appropriate for this kind workflow, not an ECR deployment recipe. A remote cluster needs reachable registry references and suitable pull authentication/permissions.

## 08 · Helm: package Kubernetes resources

A **chart** is a reusable Kubernetes application package. `Chart.yaml` describes the package; `values.yaml` supplies defaults; `templates/` contains manifests with substitutions. A **release** is an installed chart instance, such as `gridwatch`. A **revision** is a recorded release update.

**Rendering** means combining templates and values to produce ordinary Kubernetes YAML. Helm does not replace Kubernetes; it submits and tracks those Kubernetes resources.

### Correct flow — laptop, repository root

1. Keep the chart as the deployment source of truth; avoid manually maintaining duplicate manifests.
2. Prepare the required external Secret. Our chart references `gridwatch-secrets`; it does not own/create it.
3. Review image versions, replicas, storage and credentials. Back up before risky stateful rollouts.
4. Lint and render. Then perform an appropriate dry run/diff; protect any output containing secrets.
5. Install or upgrade the intended release/context/namespace.
6. Check release status, Pod rollout, logs and the end-to-end business result.

```powershell
helm lint .\helm\gridwatch --strict
helm template gridwatch .\helm\gridwatch
helm status gridwatch --kube-context kind-gridwatch -n default
helm history gridwatch --kube-context kind-gridwatch -n default
```

After storage/data review, the normal deployment command is:

```powershell
helm upgrade --install gridwatch .\helm\gridwatch `
  --kube-context kind-gridwatch -n default --wait --timeout 5m
```

`--wait` waits for relevant Kubernetes readiness conditions. It does not prove that a new reading produces an email. `helm rollback` restores a previous release revision; it does not undo database contents or reverse every schema migration.

### Errors we actually solved

| Symptom | Cause | Correct lesson |
|---|---|---|
| Field-manager conflict on image | kubectl and Helm both managed the same field | Choose an owner; inspect live and rendered values before using conflict override |
| Existing PVC cannot be imported | Claim lacked Helm release ownership metadata | Adopt only the intended resource after verifying release/namespace; do not delete data just to satisfy Helm |
| Recreate strategy rejected | Live `rollingUpdate` settings remained while strategy became `Recreate` | Remove the incompatible field, then review/apply again |
| PVC Bound but live DB still temporary | Claim existed but DB Pod did not mount it | Check the actual Pod's volumes, volumeMounts and `data_directory` |

We used Helm 4 conflict handling during recovery. `--force-conflicts` is not a default fix for every upgrade error. Keep it as a deliberately reviewed recovery option. The single PostgreSQL Deployment uses `Recreate` to avoid overlap during its rollout, but a Deployment is not a complete production database operator/HA solution.

## 09 · The PostgreSQL migration we performed

Originally, the live PostgreSQL Pod had only the initialization-script mount, not a persistent data mount. A separate restore-test Pod used the `postgres-data` PVC. The claim being Bound did not protect the original Pod's data.

```mermaid
flowchart TD
 O["Keep original database"] --> T["Backup and isolated restore test"]
 T --> P["Pause writers; final backup"]
 P --> R["Restore persistent target"]
 R --> V["Verify and resume writers"]
```

### The safe order, and why each step mattered

1. **Back up the original instance.** The helper collected database dumps, roles, a manifest and sensitive Secret material. Archive inventory validation proved the archives could be listed, not restored.
2. **Restore into a separate test target.** We restored all three database archives with `--exit-on-error`. We checked tables and record counts.
3. **Pause application writers.** Ingest, alert and notifier were scaled to zero. This prevented normal app changes during the final cutover; in a wider environment, stop all other writers too.
4. **Take a final backup.** Independently timed database dumps are not one atomic multi-database snapshot. Pausing writers gave the application a stable cutover point.
5. **Restore the final data onto persistent storage.** Use the actual application database names, not only verification databases.
6. **Ensure one PostgreSQL process owns the data directory.** Stop the restore-test database before the live deployment uses that same directory. `ReadWriteOnce` is not a database-process lock; multiple Pods on one node can still be a concern.
7. **Mount the PVC in the live Deployment.** The chart now mounts it at `/var/lib/postgresql/data` and sets `PGDATA=/var/lib/postgresql/data/pgdata`.
8. **Verify the live database, then resume writers.** We verified two readings, one work order and one notification at that snapshot, then restored app replica counts. Those were our test counts, not expected counts for every future run.

### Inspection commands — laptop

```powershell
python helm/backup-postgres.py --context kind-gridwatch --namespace default
kubectl --context kind-gridwatch -n default get pvc
kubectl --context kind-gridwatch -n default exec deployment/postgres -- psql -U gridwatch -d postgres -c 'SHOW data_directory;'
kubectl --context kind-gridwatch -n default exec deployment/postgres -- psql -U gridwatch -d gridwatch -c 'SELECT COUNT(*) FROM reading; SELECT COUNT(*) FROM work_order;'
```

Use the fresh backup script only against the intended existing database. Keep backup folders private: `secret.json` and SQL role dumps can contain credentials. A manifest and checksums detect some integrity problems; they do not prove semantic correctness or recoverability without a restore test.

**Restore command pattern — isolated restore target only:**

```bash
pg_restore -U gridwatch -d verify_gridwatch --exit-on-error --verbose /tmp/database-0.dump
```

The target database must already exist, and archive paths must refer to the restore environment. Read the manifest to map each archive to its source database; never assume numbering in an unrelated backup. Roles, ownership and permissions must also be handled and checked.

**Local storage limit:** kind's local-path storage is tied to the local node storage. A PVC survives ordinary Pod replacement but is not an off-machine backup and does not guarantee survival of deleting the cluster/node. A `Delete` reclaim policy can remove provisioned storage when the claim is deleted.

## 10 · Terraform: desired cloud resources in files

Terraform describes infrastructure and calls provider APIs to bring it toward that description. The AWS **provider** is the plugin that knows AWS resources and APIs. It uses configured AWS credentials; Terraform does not create resources only on your laptop when the AWS provider applies a plan.

```mermaid
flowchart TD
 C["Configuration"] --> P["Plan and review"]
 S["State and AWS refresh"] --> P
 P --> A["Apply reviewed changes"]
```

### The blocks you practised

| Block | Meaning | Example |
|---|---|---|
| `terraform` | Required providers/backend/tool settings | AWS provider version constraint |
| `provider` | Configure access to a platform | AWS region `eu-north-1` |
| `resource` | Manage an object lifecycle | EC2 instance, ECR repository |
| `data` | Read information about an existing object | Default VPC, selected Amazon Linux AMI |
| `variable` | Input supplied to the module | Allowed SSH CIDR |
| `output` | Expose a useful resulting value | Public IP or repository URL map |
| `moved` | Record a resource-address rename | Old policy-attachment label to new label |

### File names and scope

Terraform reads the `.tf` files together in the current module directory. `main.tf`, `iam.tf` and `outputs.tf` are organization conventions, not special execution phases. One provider configuration is normally enough for this module; you do not repeat it in every file. File order does not determine resource creation order; references create dependency relationships.

Use `resource` when this configuration should manage a resource. Use `data` when you only need to look up something that already exists. We looked up the default VPC and Amazon Linux AMI, but created the role, security group, key pair and instance.

### Correct flow — laptop, inside infra

```powershell
terraform init
terraform fmt
terraform validate
terraform plan
terraform apply
```

| Command | What it does | What it does not prove |
|---|---|---|
| `init` | Initialize backend and install required providers/modules | The infrastructure is correct |
| `fmt` | Format Terraform files consistently | Business/security correctness |
| `validate` | Check configuration syntax and internal consistency | AWS permissions, capacity, cost or successful boot |
| `plan` | Compare desired configuration, tracked state and refreshed objects | That nothing will change before a later unsaved apply |
| `apply` | Review and execute changes; update state | Application success without further checks |
| `destroy` | Plan and remove managed infrastructure in scope | Safe preservation of data unless designed for it |

Run inside `infra`, or use the global option before the subcommand:

```powershell
terraform -chdir=infra plan
```

Read the plan symbols: `+` create, `~` update, `-` delete, and replacement involving both delete/create. Replacement of a server may discard its root-disk Docker volumes. Review resources, dependencies and outputs, not only the total number.

For a reproducible approval, you can save a plan with `terraform plan -out=reviewed.tfplan` and apply that specific file. Plan files can contain sensitive data: keep them private and out of Git. Applying a saved plan executes it without the usual new confirmation prompt.

### State, locking and teamwork

`terraform.tfstate` maps a Terraform address such as `aws_instance.gridwatch` to the real AWS object ID and records attributes. It is not just a list of the fields you typed. The provider also fills in values returned by AWS. State can contain sensitive information; `sensitive = true` hides some display but does not encrypt the state.

Two people with independent local state copies can both act on incomplete or conflicting knowledge. A **remote backend** gives the team a shared state location. **Locking** prevents competing Terraform operations against that state while an operation holds the lock. A shared file without locking is not enough; locking also does not block unrelated manual AWS changes.

The S3 backend supports native lockfiles using `use_lockfile = true`. Older tutorials may describe DynamoDB locking; the current HashiCorp documentation marks that method deprecated. Add access controls, encryption and versioning, and initialize/migrate state deliberately. The beginner S3 exercise did not automatically configure a remote backend.

### S3: why we created the first bucket

S3 is object storage: a bucket contains objects such as documents or backups. The first bucket was a small Terraform learning exercise: create, inspect and destroy a real AWS resource. Your application did not need that test bucket to send readings. A later dedicated private bucket can store Terraform state, but it requires backend configuration and permissions.

In the general-purpose shared S3 namespace used in the exercise, bucket names must be unique across accounts within the AWS partition. A Terraform local label such as `test` is different from the actual bucket name in AWS.

### Renaming without recreation

Changing a Terraform block label changes its resource address. Without a `moved` block or deliberate state migration, Terraform may plan destroy/create even when the real role/policy pair is unchanged. We kept a `moved` block for the policy attachment rename. Keep migration history when other state copies/environments may still use the old address.

## 11 · ECR: private image storage

An ECR **registry** belongs to an AWS account/region endpoint. A **repository** is a named collection inside it. A **tag** is a readable image label. A **digest** identifies specific image content.

```text
ACCOUNT_ID.dkr.ecr.eu-north-1.amazonaws.com/gridwatch-ingest:v2
```

| Part | Meaning |
|---|---|
| `ACCOUNT_ID.dkr.ecr.eu-north-1.amazonaws.com` | Registry address |
| `gridwatch-ingest` | Repository |
| `v2` | Tag |

The registry address is the same for our three repositories. The repository part changes to `gridwatch-alert` or `gridwatch-notifier`.

### One resource block, three repositories

```hcl
resource "aws_ecr_repository" "gridwatch" {
  for_each             = toset(["alert", "notifier", "ingest"])
  name                 = "gridwatch-${each.key}"
  image_tag_mutability = "IMMUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }
}

output "repository_urls" {
  value = {
    for service, repository in aws_ecr_repository.gridwatch :
    service => repository.repository_url
  }
}
```

`for_each` creates a separately tracked instance for each set member. `each.key` is the current service name. The output's `for` expression builds one map: a service name points to its repository URL. Outputs are evaluated from values; they do not need a separate provider.

The checked configuration now uses **IMMUTABLE** tags. Earlier practice discussed MUTABLE. With MUTABLE, pushing a tag again can point it at new image content. Already running containers do not update automatically; pull and recreate/redeploy deliberately. With IMMUTABLE, publish a new tag instead of overwriting an existing one. Digests make the exact content explicit.

### Correct push flow — laptop

1. Create repositories with Terraform; inspect their URLs.
2. Confirm your AWS identity/account and region.
3. Obtain an ECR login password and pass it to Docker without printing it.
4. Tag the intended local image with the full repository path.
5. Push it and verify its tag/digest in ECR.
6. Repeat for the other services; use a new tag for a new immutable build.

Windows command used in our practice, with your own account ID substituted:

```powershell
cmd /c "aws ecr get-login-password --region eu-north-1 | docker login --username AWS --password-stdin ACCOUNT_ID.dkr.ecr.eu-north-1.amazonaws.com"

docker tag gridwatch-ingest:v2 ACCOUNT_ID.dkr.ecr.eu-north-1.amazonaws.com/gridwatch-ingest:v2
docker push ACCOUNT_ID.dkr.ecr.eu-north-1.amazonaws.com/gridwatch-ingest:v2
```

Replace `ACCOUNT_ID`; it is a placeholder, not a literal DNS name. The `cmd` pipeline avoided the legacy PowerShell input issue we encountered. On EC2's Linux shell, use the normal `aws ... | docker login ...` pipeline.

`--username AWS` is the required ECR login username, not your IAM username. The regional ECR password is temporary (12 hours); it is not “short” in character length. `--password-stdin` keeps it out of the command argument. Docker needs this registry login even though the AWS CLI already has AWS authentication.

An image index may point to a platform image and an attestation entry. Seeing three ECR rows does not necessarily mean you pushed three complete application images or used triple the storage.

## 12 · AWS networking: VPC, subnet and firewall

A **region** is a geographic AWS area; we used Stockholm, `eu-north-1`. An **availability zone** is an isolated location within the region. A **VPC** is a virtual network. A **subnet** is an address range in one availability zone.

A **route table** decides where traffic goes. An **internet gateway** connects eligible VPC traffic to the internet. A **security group** is a stateful filter attached to network interfaces; its inbound rules allow connections and return traffic is tracked.

### Why we checked two AWS commands

We listed the default subnets to see their availability zones and public-IP mapping behavior. Then we inspected the applicable route table for an active `0.0.0.0/0` route to an internet gateway. A public IP alone is not enough to prove internet access. You also need routing and firewall rules, and the service must listen at a reachable address.

### Inbound versus outbound

| Rule | Purpose |
|---|---|
| Inbound TCP 22 from `YOUR_PUBLIC_IP/32` | Allow SSH only from your current IPv4 address |
| Outbound IPv4 all protocols | Allow downloads and calls such as package repositories/ECR |
| No public DB/broker/API rules | Keep those services behind local/private access |

`/32` identifies one IPv4 address. `0.0.0.0/0` matches all IPv4 addresses. IPv6 uses 128-bit addresses; a single-address prefix is `/128`, and the all-address range is `::/0`. IPv4 and IPv6 firewall rules are separate. We did not need IPv6 for the exercise.

Your **laptop's public IP** is the SSH source allowed by the firewall. The **EC2 public IP** is the destination you connect to. Switching to a phone hotspot changes the source and can cause a timeout. Stopping and starting EC2 can change the destination public IP. An ordinary OS reboot normally keeps that assigned public IP.

**Hard-coded subnet:** the current EC2 resource uses an account-specific subnet ID. It worked for this account, but is not portable. A future improvement is a controlled subnet lookup/variable with explicit VPC and zone criteria. A subnet change can replace the instance; review the plan.

## 13 · IAM Role, instance profile and IMDSv2

**Authentication** asks who you are. **Authorization** asks what you may do. An IAM **policy** describes permissions. A **role** is an identity that can be assumed. A role's **trust policy** controls who may assume it; its permission policies control allowed actions.

```mermaid
flowchart TD
 P["Permission policy"] --> R["IAM Role"]
 T["Trust policy"] --> R
 R --> I["Instance profile on EC2"]
 I --> C["CLI gets temporary credentials via IMDS"]
```

We created `gridwatch_role`, allowed EC2 to assume it, attached `AmazonEC2ContainerRegistryReadOnly`, and attached the role to EC2 through an **instance profile**. An instance profile is the EC2 attachment mechanism; it is not a separate set of permissions. Different profiles containing the same role do not give that role different permissions.

### Correct identity flow

1. Terraform creates the role with the EC2 trust relationship.
2. Terraform attaches the ECR read-only permission policy.
3. It creates an instance profile containing that role.
4. The EC2 instance references that profile.
5. The AWS CLI/SDK on the instance obtains role credentials through instance metadata when no higher-priority explicit credentials override them.
6. The CLI uses these temporary credentials to request ECR authentication and read images.

**IMDSv2** is the session-based instance metadata access method. The client first gets an IMDS session token, then uses it to request metadata, including the role's temporary AWS credentials. The metadata token is not the same thing as the AWS access-key/session credentials. Supported AWS tools handle this automatically.

```bash
aws sts get-caller-identity
```

On EC2 we saw an ARN shaped like:

```text
arn:aws:sts::ACCOUNT_ID:assumed-role/gridwatch_role/INSTANCE_ID
```

That proved the CLI was using the assumed EC2 role rather than your laptop administrator identity. We did not run `aws configure` with permanent access keys on EC2.

**Why safer?** No permanent developer key is copied to disk; credentials expire and rotate, and permissions can be restricted. Temporary credentials can still be stolen and used while valid. This managed policy allows ECR reading broadly; it is not a custom policy limited only to our three repository ARNs. A compromised server can also misuse its own resources or change local files. Read-only ECR access does not make the entire host harmless.

**Improvement, not a completed setting:** require IMDSv2 explicitly with instance metadata options, and tighten permissions to the intended repositories where appropriate. We explained IMDSv2; the current EC2 file does not explicitly require `http_tokens = "required"`.

## 14 · EC2, AMI and the startup script

**EC2** is a virtual machine you rent. An **AMI** is the machine image used to create its operating system. An **instance type** determines CPU/memory characteristics. **EBS** is block storage attached to the instance. A Docker volume on the root EBS disk remains tied to that disk's lifecycle.

We looked up an Amazon-owned Amazon Linux 2023 x86_64 AMI. We used `c7i-flex.large` after the account rejected `t3.medium` under its eligibility restrictions. Account plans and prices change; check your account and the current region pricing before launching. “Free-tier eligible” does not mean unlimited free runtime.

### What Terraform linked together

- The selected AMI and instance type.
- The SSH public key registered as an AWS key pair.
- The security group and selected subnet.
- The instance profile with the ECR role.
- A public IPv4 address.
- The `user-data.sh` startup script.
- An output showing the resulting public IP.

### user_data: first-boot machine preparation

Our script installs Docker with `dnf`, enables and starts the Docker service, adds `ec2-user` to the Docker group, downloads the pinned Compose CLI plugin, makes it executable, and prints version checks. It does not automatically copy the project or start the full application stack.

```hcl
user_data                   = file("${path.module}/user-data.sh")
user_data_replace_on_change = true
```

The script normally runs on first boot through cloud-init. Editing the local file does not rerun it on a running instance. With replacement enabled, a changed script can cause Terraform to replace the server. Review data/storage effects before apply.

On Windows, Git line-ending conversion can turn a Bash script into a broken Linux script. We added:

```gitattributes
*.sh text eol=lf
```

If startup fails, inspect `/var/log/cloud-init-output.log` and use `sudo cloud-init status --wait` on the instance. A successful Terraform resource creation does not guarantee the startup script or application finished successfully. A new SSH login may be needed after Docker group membership changes. Docker-group access is effectively powerful host access; grant it only to trusted users.

## 15 · SSH, SCP and tunnels: laptop versus server

SSH opens an encrypted connection. SCP copies files over SSH. The **private key stays on your laptop**. The public key can be registered with AWS and committed if appropriate; it does not grant access without the matching private key. `ed25519` is the key algorithm, not a cloud permission policy.

### Create a dedicated key — laptop PowerShell, once

```powershell
ssh-keygen -t ed25519 -f "$env:USERPROFILE\.ssh\gridwatch-ec2"
```

The file without `.pub` is private. The `.pub` file is public. Do not overwrite an existing key by blindly repeating generation. Our registered public key lives at `infra/keys/gridwatch-ec2.pub`.

Windows troubleshooting we encountered: a 32-bit PowerShell process redirected `System32`, hiding the installed OpenSSH binaries. Use a normal 64-bit terminal or the appropriate `Sysnative` path from a 32-bit process. Reopening a terminal can also refresh PATH after tool installation.

### Connect — laptop PowerShell

```powershell
ssh -i "$env:USERPROFILE\.ssh\gridwatch-ec2" ec2-user@EC2_PUBLIC_IP
```

`-i` selects the private identity file. `ec2-user` is the Amazon Linux account. `EC2_PUBLIC_IP` is the current machine address from Terraform/AWS, not your laptop's public IP. If asked for a key passphrase, enter the phrase chosen during key creation. An account-password prompt often means key authentication did not succeed; do not guess an AWS console password.

Verify a new SSH host key fingerprint using a trusted route before accepting it. A new/reused IP is not enough evidence by itself. A timeout usually suggests routing, source IP, security group, instance state or reachability; `Permission denied (publickey)` points to authentication instead.

### Copy configuration — laptop PowerShell, repository root

```powershell
scp -i "$env:USERPROFILE\.ssh\gridwatch-ec2" .\docker-compose.ec2.yml ec2-user@EC2_PUBLIC_IP:~/gridwatch/
```

The left file is on the laptop. The destination after `:` is on EC2. `~` means the remote user's home directory. SCP copies; it does not remove the original. The destination directory must exist. Copy the private `.env.ec2` separately and protect it with `chmod 600 .env.ec2` on EC2. Also create/copy `docker/postgres/init.sql` at the matching relative path; otherwise the fresh `notifier` database may be missing.

### A tunnel — run on the laptop and keep open

```powershell
ssh -i "$env:USERPROFILE\.ssh\gridwatch-ec2" -N `
  -L 127.0.0.1:18082:127.0.0.1:8082 `
  -L 127.0.0.1:18025:127.0.0.1:8025 `
  ec2-user@EC2_PUBLIC_IP
```

```mermaid
flowchart TD
 B["Laptop browser: 18025"] --> L["Laptop SSH client"]
 L -->|"encrypted TCP 22"| S["EC2 SSH server"]
 S --> H["EC2 loopback: 8025"]
 H --> M["Mailpit container"]
```

For each `-L`, read **laptop bind address : laptop port : destination as seen by server : destination port**. `-N` means no remote command or interactive shell: keep the forwarding connection only. A quiet terminal is normal. `Ctrl+C` closes it.

Open `http://localhost:18025` in your laptop browser and send API requests to `http://localhost:18082`. These are laptop ports. The target `127.0.0.1:8025` and `127.0.0.1:8082` are on EC2. Security groups only need SSH port 22 for this path; the service traffic travels inside that connection.

If a laptop port is occupied by a local stack, choose another local port or stop the conflicting local service. Binding the published EC2 ports to loopback is useful defense in depth: simply allowing an API port in the security group would not make that loopback-only mapping publicly reachable.

## 16 · Full EC2 runbook: the correct order

This is the practice sequence to reuse next time. It is not an instruction to recreate the server now. **Data use:** package installation, Compose download and image pulls happen on EC2 over its network. Copying project files uses your laptop connection. Building/pulling locally can use substantial laptop bandwidth. AWS networking/storage may have charges even when laptop data is avoided.

### Phase A — prepare on the laptop

1. Pull the intended reviewed code and use a suitable branch for changes.
2. Keep `.env.ec2` private; generate random, different EC2 passwords, independent of `.env` and public code defaults.
3. Set your current laptop public IP as the SSH CIDR in the ignored Terraform variable file.
4. From `infra`, run format, validate and plan. Check new resources and any replacements.
5. Apply only the reviewed plan; obtain the new public IP. Wait for cloud-init completion after connecting.

### Phase B — connect and prepare EC2

1. SSH with your private key; verify the host identity.
2. Check `docker --version`, `docker compose version`, and `docker ps` without sudo.
3. Run `aws sts get-caller-identity`; confirm the assumed role.
4. Create `~/gridwatch/docker/postgres`.
5. Copy Compose, the private environment file and the init SQL into matching locations. Do not copy your laptop AWS keys.
6. Restrict the environment file's permissions.

### Phase C — authenticate, pull and start on EC2

```bash
cd ~/gridwatch
chmod 600 .env.ec2

aws ecr get-login-password --region eu-north-1 | \
  docker login --username AWS --password-stdin ACCOUNT_ID.dkr.ecr.eu-north-1.amazonaws.com

docker compose --env-file .env.ec2 -f docker-compose.ec2.yml config --quiet

docker compose --env-file .env.ec2 -f docker-compose.ec2.yml \
  pull db kafka rabbitmq mailpit alert ingest notifier

docker compose --env-file .env.ec2 -f docker-compose.ec2.yml \
  up -d --no-build --pull never db kafka rabbitmq mailpit alert ingest notifier

docker compose --env-file .env.ec2 -f docker-compose.ec2.yml ps -a
```

Replace `ACCOUNT_ID` before use. The pull command downloads on EC2. The final `up` refuses to pull unexpectedly and does not build the optional simulator. Core services are named explicitly; monitoring and simulator profiles are separate. If monitoring is enabled later, review its passwords and public bindings—the current optional Prometheus/Grafana mappings are not loopback-only.

### Phase D — prove it works

1. Check dependencies are healthy and application logs show normal startup.
2. Inspect the actual restart policies; they should be `unless-stopped` for all seven core services.
3. Reboot with `sudo reboot`; reconnect after boot. Do not run `up` before checking `ps -a`: we want proof of automatic recovery.
4. Open the SSH tunnel from the laptop.
5. Send a high-value reading; verify the accepted response and a fresh email. Check the timestamp/content, not an old inbox item.
6. Inspect stored reading/work-order/notification data when deeper proof is needed.

```bash
docker inspect $(docker compose --env-file .env.ec2 -f docker-compose.ec2.yml ps -q) \
  --format '{{.Name}}: {{.HostConfig.RestartPolicy.Name}}'
```

### A reading to send — laptop Postman

Use HTTP Basic authentication with the ingest username configured in the app and the EC2 ingest password from your private environment file. Set `Content-Type: application/json`. Use a fresh timestamp.

```json
{
  "substationId": "DEV-01",
  "sensorType": "TEMPERATURE",
  "value": 95.5,
  "measuredAt": "2026-12-27T12:00:00Z"
}
```

Send it to `POST http://localhost:18082/api/readings` while the tunnel is open. The temperature should cross the configured limit. A `202` response alone is not the complete test; inspect the new Mailpit email.

### Phase E — finish the session deliberately

- **Short pause:** stop the instance if appropriate. Compute charging changes, but disk and other retained resources can still cost money. A later start can give it a new public IP.
- **Disposable test server:** review and delete the instance. In our setup the Docker data was on the root disk, which was deleted with the instance.
- **Keep images:** do not run a plain destroy across this shared Terraform configuration unless you intend to remove the other managed resources too.

One-off cleanup command used in our session — laptop, inside `infra`:

```powershell
terraform destroy "-target=aws_instance.gridwatch"
```

Review that the plan deletes only the intended machine. Targeting is an exceptional partial operation, not a general team lifecycle design. Separate long-lived image/storage infrastructure from disposable compute in a future layout.

If it says “0 destroyed” unexpectedly, check the directory, workspace and state list before trusting the result. We first ran a command that did not find the resource in its active state context; AWS still showed it running. From the correct `infra` directory, the resource appeared in state and was then destroyed. Do not import/recreate blindly to fix an unexplained state mismatch.

After an intentional delete, a later normal plan can propose creating the machine again because the resource remains in configuration. A plan is inspection; an apply would recreate it.

## 17 · Secrets, Git, pull requests and CI

### What should be committed?

| Commit | Keep private / out of Git |
|---|---|
| Terraform `.tf` configuration | `.env`, `.env.ec2` |
| `.terraform.lock.hcl` | `*.tfstate`, `*.tfstate.*`, saved plans |
| Dockerfiles and Compose references to variables | Private SSH key |
| Helm templates and example placeholders | Real Kubernetes Secret files |
| Public SSH key, if intended | Backups containing data/credentials |
| `.gitattributes` and `.gitignore` | Local `*.tfvars` values used in this exercise |

An IP address is not a password; we kept the personal SSH source value in an ignored variable file to keep account/user-specific settings out of a public template. A `.tfvars` extension is not automatically secret, but the project's local file is private by convention.

**Ignored does not mean untracked.** If a file was already staged/tracked, adding its pattern to `.gitignore` does not remove it from the index. `git restore --staged -- PATH` unstages it. `git rm --cached -- PATH` removes tracking while keeping the local file; review staged changes before using it. Neither erases earlier committed history. Publicly exposed real credentials must be revoked/rotated, even if the latest commit deletes them.

### Correct contribution flow

1. Start from an up-to-date `main`; create a focused feature branch.
2. Make changes and verify locally at the appropriate layer.
3. Inspect `git diff` and `git status`; add exact intended paths.
4. If you edit after `git add`, add those changes again. The index is a snapshot, not an automatically updating pointer.
5. Inspect the staged diff and check it for whitespace/errors and secrets.
6. Commit with the team's message format; push; open a pull request.
7. Use a descriptive title such as `feat(infra): deploy gridwatch on ec2`.
8. Wait for required CI and review, merge, switch to main and pull.

```powershell
git status --short
git diff --stat
git diff --cached --stat
git diff --cached --check
git ls-files -- '*.tfvars' '*.tfstate' '*.tfstate.*' '.env.ec2'
```

The last command should return no tracked files for those private patterns in this project. It is a useful check, not a complete secret scanner. Passwords can still exist in normal YAML/code files.

**CI in the checked repository:** GitHub Actions runs Maven verification for ingest, alert, notifier and the simulator, then builds each Docker image. That workflow does not currently push ECR images or deploy EC2. A green build does not prove Terraform, Helm, reboot recovery or email delivery; we checked those separately.

For infrastructure and delivery, CI can later add Terraform validation, chart linting/rendering and secret scanning. Separate those proposed improvements from what the present pipeline actually does.

## 18 · Tests, metrics and troubleshooting

### Test from small to complete

| Test | What you learn | Example |
|---|---|---|
| Unit | One rule works in isolation | Temperature above limit creates the intended decision |
| Integration | Real components agree | Consumer with real PostgreSQL and broker via Testcontainers |
| Container smoke | Images boot and connect | Compose health/log checks |
| End-to-end | Whole business path works | POST reading → work order → new email |
| Recovery | Failure handling works | Reboot EC2; verify auto-start and new email |
| Restore | Backups are usable | Restore isolated DBs and verify rows/access |

**Logs** describe individual events/errors. **Metrics** are numeric measurements over time. **Micrometer** exposes application measurements; **Prometheus** scrapes/stores them; **Grafana** queries and visualizes them. A graph is not proof every message was processed, and a “started” log is not proof an email arrived.

### Troubleshoot in the order the request travels

| Symptom | Check first | Then check |
|---|---|---|
| SSH timeout | Current EC2 state/IP and laptop source IP | SG TCP 22, route, subnet, OS service |
| SSH public-key failure | Correct Linux username and private key | Registered key and file permissions |
| ECR no basic auth credentials | Docker login to correct registry | Region, identity, token expiry and Docker user |
| ECR repository not found | Account, region and repository spelling | IAM permissions and repository existence |
| App cannot reach Kafka | Correct network-specific service address | Advertised listeners and broker health |
| Missing notifier database | Fresh init SQL copied/mounted correctly | Existing DB directory means init scripts may not rerun |
| Password change broke apps | Stored DB/broker password versus new client password | Coordinated rotation or deliberate disposable reset |
| Kafka lag rises | Alert consumer connection and processing logs | DB errors, retries and DLT |
| Work order exists, no email | Publication and exchange binding | Queue status, notifier logs and SMTP |
| Pod pending | Events and scheduling constraints | Capacity, PVC binding and storage provisioner |
| Pod crash loop | Current and previous container logs | Env, dependencies, probes and application error |
| Helm release failed | Error text and live resources | Field ownership, strategy, storage and credentials |
| Containers off after reboot | Docker service enabled and actual restart policies | App reconnection/startup logs |
| Terraform No changes on destroy, EC2 still running | Working directory, workspace and state | AWS account/region and exact instance ID |
| Terraform output shows old IP | Refreshed plan | Apply only if reviewed changes are intended |

Use `kubectl logs POD_NAME --previous` for the preceding crashed container instance. Use `describe`/events for scheduling/image/mount problems; application logs cannot explain a process that never started.

**Three strong habits:** identify which machine a command runs on; identify which layer failed; prove the actual business result after infrastructure looks healthy.

## 19 · Interview answers and practice checkpoints

<details><summary>Why Kafka and RabbitMQ in GridWatch?</summary><p>Kafka retains sensor readings as a stream that consumers can replay. RabbitMQ routes work-order notifications to queues and tracks delivery acknowledgements. This project uses both to practise their different patterns; it is not a requirement for every architecture.</p></details>

<details><summary>Why can duplicate messages happen?</summary><p>A process can complete an action and crash before acknowledging or committing its reading position. Delivery is retried. Stable business IDs, database constraints and idempotent processing reduce duplicate effects.</p></details>

<details><summary>Why does the tunnel work if only port 22 is open?</summary><p>API and Mailpit traffic travels inside the encrypted SSH connection on port 22. The SSH server forwards it to the EC2 host's local service ports.</p></details>

<details><summary>Why is an EC2 Role safer than copying an access key?</summary><p>The Role supplies temporary, automatically refreshed credentials and avoids storing a permanent developer key. Our instance Role allows ECR reading, not ECR push or EC2 creation. Stolen temporary credentials are still useful while valid, so least privilege and host security remain important.</p></details>

<details><summary>What happens if SSH allows 0.0.0.0/0?</summary><p>Any IPv4 source can attempt a connection. Authentication still applies, but scans and login attempts can reach the service. We restrict the source to our own address and use keys. AWS Systems Manager Session Manager is another option when configured with the required agent, IAM permissions and network access; it does not require opening inbound SSH.</p></details>

<details><summary>What is Terraform state for?</summary><p>It links configuration addresses to actual infrastructure IDs and stores attributes needed to manage them. It can contain sensitive information, so protect it and share it through a suitable backend with locking rather than independent personal copies.</p></details>

<details><summary>Why is a Bound PVC not proof that my database is safe?</summary><p>Bound means a claim has storage. The database Pod must actually mount it and store its real data directory there. You still need backups and a restore test. Local node loss or a destructive reclaim policy can remove the storage.</p></details>

<details><summary>What did our reboot test prove?</summary><p>For that machine and configuration, all seven core containers restarted without manually running Compose, and a fresh reading produced an email. It did not prove multi-server high availability or that all possible crash windows are handled.</p></details>

### Practise in this order

1. Draw the reading-to-email path from memory and label the two databases.
2. Explain partitions versus consumer groups using three partitions and two readers.
3. Explain an exchange, binding, queue, ack and DLQ with one work order.
4. Point to a container volume and explain what disappears if it is deleted.
5. Trace a Kubernetes Service selector to the Pods it targets.
6. Render a Helm chart and find the image, password reference and storage mount.
7. Read a Terraform plan and explain every create/change/delete/replacement.
8. Explain how EC2 gets credentials and why the profile is needed.
9. Label each address/port in the SSH tunnel as laptop or server.
10. Demonstrate a restore and an end-to-end recovery test in disposable environments.

## 20 · What is complete, what comes next, and sources

### Completed during this practice

- Sensor reading → Kafka → alert → PostgreSQL → RabbitMQ → notifier → Mailpit.
- Local Docker Compose workflow and container networking.
- kind/Kubernetes workloads and Helm deployment practice.
- Tested backup/restore and migration of the local PostgreSQL deployment onto a PVC.
- Terraform basics, S3 exercise, ECR repositories and image publishing.
- EC2, SSH key, restricted SSH firewall, instance profile and ECR read-only Role.
- Docker/Compose installation at first boot, remote stack, SSH tunnels and reboot recovery test.
- New private EC2 password values prepared, feature PR merged, local main clean/up to date, disposable EC2 deleted.

### Improvements to do deliberately later

- Recreate EC2 with fresh storage and deploy using the new private passwords; this fresh-password deployment has not yet been proved by the deleted machine's old tests.
- Separate long-lived resources/state from short-lived compute; add a properly protected remote backend and locking.
- Remove the hard-coded subnet and review the AMI update/replacement strategy.
- Require IMDSv2 explicitly; narrow IAM permissions where useful.
- Add production-grade database/broker storage, backups, resource limits and readiness/recovery design.
- Improve publication reliability with an outbox and strengthen idempotency across external side effects.
- Review optional monitoring exposure, protect secrets, and update stale project documentation.
- Treat TLS, real mail delivery, public APIs, HA and a managed Kubernetes deployment as separate future work.

### Repository evidence used

Read from the checked local repository: `README.md`; `docs/kafka-basics.md`; `docs/rabbitmq-basics.md`; `docs/messaging-flow.md`; `docs/kubernetes-cheatsheet.md`; `helm/README.md`; Helm PostgreSQL and alert templates and values; `infra/main.tf`, `ec2.tf` and `ecr.tf`; `docker-compose.ec2.yml`; the Kafka topic declarations; `ReadingService`, `WorkOrderPublisher`, `NotificationService`, RabbitMQ configuration; and `.github/workflows/ci.yml`. Password values and private keys are deliberately absent.

Some older notes are stale: the Helm README still warns that PostgreSQL has no persistent mount, while the actual chart now has one. Older messaging notes describe a created routing key, while the current publisher derives `open` from its enum. This guide uses the checked code and our observed session results and labels follow-up ideas separately.

### Official references for further learning

The explanations and diagrams are original teaching material based on GridWatch. These are the official references checked for the underlying behavior. Each link is a next reading, not a substitute for the chapter.

| Topic | Official reference |
|---|---|
| Kafka streams, topics and consumers | [Apache Kafka introduction](https://kafka.apache.org/41/getting-started/introduction/) |
| RabbitMQ work queues and acknowledgements | [RabbitMQ Spring AMQP work-queue tutorial](https://www.rabbitmq.com/tutorials/tutorial-two-spring-amqp) |
| Compose dependencies | [Docker startup order](https://docs.docker.com/compose/how-tos/startup-order/) |
| Restart policy behavior | [Docker automatic restart](https://docs.docker.com/engine/containers/start-containers-automatically/) |
| Pods | [Kubernetes Pods](https://kubernetes.io/docs/concepts/workloads/pods/) |
| Deployments | [Kubernetes Deployments](https://kubernetes.io/docs/concepts/workloads/controllers/deployment/) |
| Services | [Kubernetes Services](https://kubernetes.io/docs/concepts/services-networking/service/) |
| Storage | [Kubernetes Persistent Volumes](https://kubernetes.io/docs/concepts/storage/persistent-volumes/) |
| Helm templates | [Helm template guide](https://helm.sh/docs/chart_template_guide/getting_started/) |
| Terraform workflow | [HashiCorp core workflow](https://developer.hashicorp.com/terraform/intro/core-workflow) |
| Remote S3 state and lockfiles | [HashiCorp S3 backend](https://developer.hashicorp.com/terraform/language/backend/s3) |
| EC2 role attachment | [AWS IAM Roles for EC2](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/iam-roles-for-amazon-ec2.html) |
| IMDSv2 | [AWS instance metadata](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/configuring-instance-metadata-service.html) |
| ECR login | [AWS private registry authentication](https://docs.aws.amazon.com/AmazonECR/latest/userguide/registry_auth.html) |

**Final working habit:** before a command, say what it changes, where it runs, what data it could affect, and what result would prove success.
