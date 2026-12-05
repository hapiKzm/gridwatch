# GridWatch Helm deployment

`gridwatch/` is the source of truth for Kubernetes resources. The duplicate
`k8s/` manifests have been removed.

## Credentials

The chart references the existing `gridwatch-secrets` Secret; it does not create
or own it. `secrets.local.yaml` is a Kubernetes Secret manifest, **not** Helm
values. It is ignored by Git. Keep the existing file when upgrading; do not
overwrite working credentials with the example.

For a fresh environment only, copy `secrets.example.yaml` to
`secrets.local.yaml`, fill in the credentials, and apply it to the intended
context and namespace:

```powershell
kubectl --context kind-gridwatch -n default apply -f helm/secrets.local.yaml
```

The four keys are `POSTGRES_PASSWORD`, `RABBITMQ_DEFAULT_USER`,
`RABBITMQ_DEFAULT_PASS`, and `ALERT_API_PASSWORD`. The unused Secret key
`RABBITMQ_PASSWORD` was removed. The applications use the active
`RABBITMQ_DEFAULT_PASS` key via `SPRING_RABBITMQ_PASSWORD`. Their configured
RabbitMQ username is `gridwatch`, so use that username in the Secret.

## Check the chart and database startup

```powershell
helm lint helm/gridwatch --strict
helm template gridwatch helm/gridwatch
```

Alert's init container authenticates to `gridwatch`; notifier's authenticates
to `notifier`. Both use the PostgreSQL Secret password and run `SELECT 1`
before the application starts. Each connection attempt has a five-second
timeout and retries after two seconds. A missing database or incorrect
password keeps the application waiting. Init containers do not create or
restore databases. The PostgreSQL initialization ConfigMap creates `notifier`
only when initializing an empty data directory.

## Back up before any rollout

The current PostgreSQL Deployment has **no persistent data volume**. Changing
its image reference, even to the digest of the image already running, replaces
the pod and can discard both application databases. RabbitMQ also has no
persistent volume; replacing it can discard queued messages.

Do not upgrade this existing release until a storage migration is ready.
Do not delete the cluster, uninstall the release, or restart these pods as a
cleanup step.

Create a backup with Python 3 and access to the existing cluster:

```powershell
python helm/backup-postgres.py --context kind-gridwatch --namespace default
```

The script writes all non-template databases as custom-format dumps, global
roles, and the live Secret into a unique `backups/postgres-.../` directory,
ignored by Git. It records file sizes and SHA-256 checksums in `manifest.json`
and checks each archive with `pg_restore --list`. A missing manifest means the
backup did not complete. The files include credentials and application data;
keep them private. Archive-list validation is not a full restore test. Each
database dump is consistent independently; application writers are not paused.

Before a future deployment:

1. Test restoring these archives into a separate PostgreSQL 17 instance and
   verify schema, data, and application access. Restore roles before databases.
2. Plan persistent storage for PostgreSQL and preserve RabbitMQ's queued
   messages before replacing either pod. A new empty PVC does not migrate data.
3. Pause writers, take a final backup, restore onto the persistent volume, and
   verify both databases before resuming the applications.
4. Review the rendered changes and only then upgrade the Helm release. Keep
   the original backups until the restored system is verified.

The cleanup does not perform that migration or deploy a release.
