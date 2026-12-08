# Kubernetes + Helm cheat sheet (GridWatch, week 6)

What we built in week 6, the words, the commands, and the traps we hit. Chart: [helm/gridwatch](../helm/gridwatch). Credentials and backups: [helm/README.md](../helm/README.md).

![GridWatch in the kind cluster](images/05-kubernetes.svg)

## 1. The idea in one paragraph

Docker Compose starts containers on one machine and stops caring. Kubernetes is a **manager**: you write down what you want ("2 alert pods, always"), and it keeps checking and fixing reality until it matches. A pod dies, it makes a new one. You change the image, it swaps pods one by one. That loop is the whole point: **desired state vs actual state**.

```mermaid
flowchart LR
  Y[Your YAML<br/>desired state] -->|kubectl apply / helm upgrade| A[API server]
  A --> C[Controllers<br/>compare + fix]
  C -->|create / delete pods| N[Node<br/>runs containers]
  N -->|status| A
```

## 2. The building blocks

| Word | Easy meaning | GridWatch example |
|---|---|---|
| Cluster | The machines Kubernetes manages | kind cluster `gridwatch` |
| Node | One machine in the cluster | `gridwatch-control-plane` (a Docker container) |
| Pod | Smallest thing that runs. One or more containers sharing network | `alert-585554b87d-wgmzc` |
| Deployment | "Keep N copies of this pod running." Handles self-healing and updates | `alert` with `replicas: 2` |
| ReplicaSet | Made by the Deployment; it actually counts pods. You rarely touch it | `alert-585554b87d` |
| Service | Stable name + load balancer in front of pods. Pods come and go; the Service name stays | `kafka:9092`, `postgres:5432` |
| ConfigMap | Non-secret config as files or env vars | `init.sql` that creates db `notifier` |
| Secret | Passwords. Only base64, **not encrypted** by default | `gridwatch-secrets` |
| PVC | PersistentVolumeClaim: "give me a disk that survives pod restarts" | `postgres-data`, 1Gi |
| Init container | Runs before the app container, must finish first | `wait-for-postgres` |
| Namespace | A folder for resources | we use `default` |

How they hang together:

```mermaid
flowchart TD
  D[Deployment alert<br/>replicas: 2] --> RS[ReplicaSet]
  RS --> P1[Pod alert #1]
  RS --> P2[Pod alert #2]
  S[Service alert] -.selector app=alert.-> P1
  S -.selector app=alert.-> P2
  SEC[Secret gridwatch-secrets] -.env secretKeyRef.-> P1
  SEC -.-> P2
```

**Labels and selectors** glue it together: the pod template has `labels: app: alert`, and the Deployment and Service find pods with `selector: app: alert`. Wrong label = Service with no pods.

## 3. A Deployment + Service, line by line

```yaml
apiVersion: v1
kind: Service
metadata:
  name: alert                 # DNS name other pods use: alert:8081
spec:
  selector:
    app: alert                # send traffic to pods with this label
  ports:
    - port: 8081              # port of the Service
      targetPort: 8081        # port inside the container
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: alert
spec:
  replicas: 2
  selector:
    matchLabels:
      app: alert
  template:                   # the pod blueprint
    metadata:
      labels:
        app: alert
    spec:
      initContainers:
        - name: wait-for-postgres
          image: postgres:17-alpine@sha256:...
          command: [sh, -c, 'until psql -h postgres -U gridwatch -d gridwatch -c "SELECT 1"; do sleep 2; done']
      containers:
        - name: alert
          image: gridwatch-alert:v2
          imagePullPolicy: Never          # kind: use the image we loaded, never download
          env:
            - name: SPRING_DATASOURCE_URL
              value: jdbc:postgresql://postgres:5432/gridwatch
            - name: SPRING_DATASOURCE_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: gridwatch-secrets
                  key: POSTGRES_PASSWORD
          ports:
            - containerPort: 8081
```

Spring trick: env var `SPRING_DATASOURCE_URL` overrides `spring.datasource.url` in `application.yml`. Dots become `_`, all caps. No code change needed per environment.

## 4. Services: how pods find each other

```mermaid
flowchart LR
  I[ingest pod] -->|kafka:9092| KS[Service kafka]
  KS --> KP[kafka pod<br/>IP changes on restart]
```

- Pod IPs change every restart. Never use them. Use the **Service name**.
- Kafka trap: `KAFKA_ADVERTISED_LISTENERS=PLAINTEXT://kafka:9092`. Kafka tells clients "reach me at X". X must be the Service name, not `localhost`.
- Service type `ClusterIP` (default) = only reachable inside the cluster. From your PC use `kubectl port-forward`.

## 5. Secrets and config

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: gridwatch-secrets
stringData:                    # plain text in; Kubernetes stores base64
  POSTGRES_PASSWORD: "..."
  RABBITMQ_DEFAULT_USER: "..."
  RABBITMQ_DEFAULT_PASS: "..."
  ALERT_API_PASSWORD: "..."
```

| Rule | Why |
|---|---|
| Real file `helm/secrets.local.yaml` is in `.gitignore` | Repo is public |
| Commit `helm/secrets.example.yaml` with fake values | Others know which keys exist |
| Base64 is not encryption | Anyone with `kubectl get secret -o yaml` reads it. Protect with RBAC, encryption at rest, or a vault |
| Remove keys nobody reads | `RABBITMQ_PASSWORD` was unused and confusing |
| The chart does not create the Secret | Passwords never go into Helm values or Git |

Postgres needs a second database. Postgres runs every file in `/docker-entrypoint-initdb.d` on an **empty** data dir only, so we mount a ConfigMap there:

```yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: postgres
data:
  init.sql: create database notifier;
```

## 6. Storage: Deployment, PVC, StatefulSet

| | No volume (our Kafka) | PVC (our Postgres) |
|---|---|---|
| Pod restarts | All data gone | Data stays |
| We saw | `offset 0` after restart | work order still there after pod swap |

```yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: postgres-data
spec:
  accessModes: [ReadWriteOnce]   # one node writes at a time
  storageClassName: standard
  resources:
    requests:
      storage: 1Gi
```

**Recreate vs RollingUpdate**

```mermaid
sequenceDiagram
  participant Old as old postgres pod
  participant New as new postgres pod
  Note over Old,New: RollingUpdate (default): new starts BEFORE old stops
  New->>New: start, open data files
  Old->>Old: still writing same files  (corruption risk)
  Note over Old,New: Recreate: old stops FIRST
  Old->>Old: stop
  New->>New: start
```

Postgres uses `strategy: Recreate`. Short downtime, no two databases on one disk. Same reason: never run `postgres-restore-test.yaml` while the real Postgres runs.

Interview: databases in real clusters use a **StatefulSet** (stable name like `postgres-0`, own disk per pod, ordered start) or a managed database (AWS RDS).

## 7. Startup order: init container vs probes

| Tool | What it does | Stops the "Postgres not ready, app crashes" loop? |
|---|---|---|
| Init container | Runs first, app waits until it exits OK | Yes |
| Readiness probe | No traffic to the pod until ready | No |
| Liveness probe | Restart the pod when it hangs | No (it restarts more) |
| Startup probe | Gives slow apps time before liveness starts | No, if the app exits by itself |
| App retry | App keeps retrying the DB | Yes, for short outages |

```mermaid
flowchart LR
  S[Pod created] --> I{init: psql SELECT 1}
  I -->|fails| W[sleep 2] --> I
  I -->|OK| A[start alert container] --> R[Running, 0 restarts]
```

Proven test: scale Postgres to 0, delete an alert pod. New pod sat in `Init:0/1` printing `Waiting for gridwatch database...`, then started with 0 restarts once Postgres came back.

## 8. Self-healing and scaling (with Kafka)

- Delete one alert pod: the Deployment makes a new one; the other pod keeps working.
- 2 alert pods, same Kafka group, 3 partitions: split **2 and 1**. Which pod gets 2 is not fixed.
- Pod dies: Kafka rebalances, survivor gets all 3. New pod joins: rebalance again.
- 4 pods, 3 partitions: the 4th is **idle** (hot standby). Parallelism is capped by partition count.

```mermaid
flowchart LR
  subgraph Topic readings
    P0[partition 0]
    P1[partition 1]
    P2[partition 2]
  end
  P0 --> A1[alert pod 1]
  P1 --> A1
  P2 --> A2[alert pod 2]
  A3[alert pod 3,4...<br/>idle] 
```

## 9. Images

| Rule | Why |
|---|---|
| `kind load docker-image gridwatch-alert:v2 --name gridwatch` | kind cannot see your local Docker images |
| `imagePullPolicy: Never` | Use the loaded image, do not try Docker Hub |
| Tag `v2`, not `latest` | You know exactly what runs; a new tag forces a rollout |
| Pin `17-alpine@sha256:...` | Tag can move, the digest is the exact image |
| Forgot `--name gridwatch` | Loads into cluster `kind` → `ErrImageNeverPull` |

Same version in Compose and k8s (we had Kafka 4.0.1 vs 4.1.0).

## 10. Helm

Helm = package manager for Kubernetes. A **chart** is your YAML with holes; **values** fill the holes; an installed chart is a **release** with numbered **revisions**.

```mermaid
flowchart LR
  T[templates/*.yaml<br/>with placeholders] --> H[helm]
  V[values.yaml<br/>replicas, tags] --> H
  H -->|rendered YAML| K[cluster<br/>release gridwatch rev N]
```

Layout:

```
helm/
  gridwatch/
    Chart.yaml           # name, chart version, appVersion
    values.yaml          # what changes per environment
    templates/           # alert, ingest, notifier, kafka, postgres, postgres-pvc, rabbitmq, mailpit, configMap
  secrets.example.yaml   # fake values, committed
  secrets.local.yaml     # real values, git-ignored, applied with kubectl
```

Template + values:

```yaml
# templates/alert.yaml
replicas: {{ .Values.alert.replicas }}
image: "gridwatch-alert:{{ .Values.alert.imageTag }}"

# values.yaml
alert:
  replicas: 2
  imageTag: v2
postgres:
  imageTag: 17-alpine
  imageDigest: "sha256:f9cf3e1f..."
```

Rule: one source of truth. We moved `k8s/` into `templates/` with `git mv` and deleted `k8s/`, so the files cannot drift apart.

## 11. Commands

**kind**

```powershell
kind create cluster --name gridwatch
kind get clusters
kind load docker-image gridwatch-alert:v2 --name gridwatch
kind delete cluster --name gridwatch        # deletes everything
```

**Look**

```powershell
kubectl config current-context              # must say kind-gridwatch
kubectl get pods                            # add -w to watch live, -o wide for node/IP
kubectl get deploy,svc,secret,pvc
kubectl describe pod <pod>                  # events at the bottom: why is it stuck?
kubectl get events --sort-by=.lastTimestamp
kubectl logs <pod>                          # add -f to follow, --previous after a crash
kubectl logs <pod> -c wait-for-postgres     # logs of the init container
kubectl logs deploy/alert --tail=20
```

**Change**

```powershell
kubectl apply -f helm/secrets.local.yaml
kubectl delete pod <pod>                    # self-healing test
kubectl scale deployment postgres --replicas=0
kubectl rollout restart deployment alert
kubectl rollout status deployment alert
```

**Get inside**

```powershell
kubectl exec -it deploy/postgres -- psql -U gridwatch -d gridwatch
kubectl port-forward service/mailpit 8025:8025      # then http://localhost:8025
kubectl port-forward service/rabbitmq 15672:15672
kubectl get secret gridwatch-secrets -o jsonpath='{.data}'
```

**Helm**

```powershell
helm create gridwatch                       # skeleton (we deleted the nginx examples)
helm lint helm/gridwatch
helm template helm/gridwatch                # show rendered YAML, change nothing
helm install gridwatch helm/gridwatch
helm upgrade gridwatch helm/gridwatch       # after every chart change
helm list                                   # release + revision
helm history gridwatch
helm rollback gridwatch 6                   # back to revision 6
helm uninstall gridwatch
```

## 12. Pod status → what to do

| Status | Meaning | Look at |
|---|---|---|
| `Pending` | No node / no disk yet | `describe pod`, PVC bound? |
| `Init:0/1` | Init container still running | `logs <pod> -c <init>` |
| `ErrImageNeverPull` | Image not in kind | `kind load ... --name gridwatch` |
| `ImagePullBackOff` | Wrong image name/tag | `describe pod` |
| `CrashLoopBackOff` | App starts and dies | `logs <pod> --previous` |
| `CreateContainerConfigError` | Secret or key missing | `describe pod`, `get secret` |
| `Running` but restarts > 0 | It crashed before | `logs --previous` |

## 13. Traps we hit

1. Changed the YAML but did not apply it: the cluster still ran the old Secret. Files and cluster must match; apply or `helm upgrade` after each change.
2. Kafka and Postgres without volume lost all data on restart.
3. Postgres not ready → alert crashed twice after a PC restart. Fixed with init container, not with probes.
4. `values.yaml` full of unused `helm create` defaults (nginx, ingress). Delete what you do not use.
5. Unused Secret key `RABBITMQ_PASSWORD` in the example confused another tool.
6. Same YAML in `k8s/` and `helm/` = two truths. Keep one.
7. Restore-test pod on the same PVC as live Postgres = corruption risk.

## 14. Interview lines

- "Kubernetes keeps desired state; a Deployment self-heals and rolls out updates."
- "A Service gives a stable DNS name and load balancing, because pod IPs change."
- "Secrets are base64 only; I keep them out of Git and the chart."
- "I used an init container so services wait for the database instead of crash-looping, and tested it by scaling Postgres to zero."
- "Consumer parallelism is capped by the number of partitions."
- "Postgres uses a PVC and Recreate so two instances never share one disk; in production I'd use a StatefulSet or RDS."
- "Helm turns the manifests into one versioned release I can upgrade and roll back."
