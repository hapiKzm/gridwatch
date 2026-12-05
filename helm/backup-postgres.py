"""Back up the existing Kubernetes PostgreSQL instance without changing it."""

import argparse
import hashlib
import json
from datetime import datetime, timezone
from pathlib import Path
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--context", required=True)
    parser.add_argument("--namespace", default="default")
    args = parser.parse_args()
    kubectl = ["kubectl", "--context", args.context, "-n", args.namespace]

    def run(*command, input=None):
        return subprocess.run(
            [*kubectl, *command], input=input, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, check=True, timeout=120,
        ).stdout

    pods = json.loads(run("get", "pods", "-l", "app=postgres", "-o", "json"))["items"]
    ready = [p for p in pods if not p["metadata"].get("deletionTimestamp")
             and any(c["type"] == "Ready" and c["status"] == "True"
                     for c in p.get("status", {}).get("conditions", []))]
    if len(ready) != 1:
        raise RuntimeError("Expected exactly one ready PostgreSQL pod; no backup taken")
    pod = ready[0]["metadata"]["name"]
    directory = Path(__file__).resolve().parents[1] / "backups" / datetime.now(
        timezone.utc).strftime("postgres-%Y%m%dT%H%M%S%fZ")
    directory.mkdir(parents=True, exist_ok=False)

    def save(name, content):
        path = directory / name
        path.write_bytes(content)
        return {"file": name, "bytes": len(content),
                "sha256": hashlib.sha256(content).hexdigest()}

    # Keep credentials off stdout and out of Helm release values.
    files = [save("secret.json", run("get", "secret", "gridwatch-secrets", "-o", "json"))]
    files.append(save("globals.sql", run("exec", pod, "--", "pg_dumpall",
                                         "-U", "gridwatch", "--globals-only")))
    databases = run("exec", pod, "--", "psql", "-U", "gridwatch", "-d", "postgres",
                    "-At", "-v", "ON_ERROR_STOP=1", "-c",
                    "SELECT datname FROM pg_database WHERE NOT datistemplate ORDER BY datname").decode().splitlines()
    archives = []
    for index, database in enumerate(databases):
        content = run("exec", pod, "--", "pg_dump", "-U", "gridwatch",
                      "--format=custom", "--create", "--dbname", database)
        filename = f"database-{index}.dump"
        files.append(save(filename, content))
        # Validate archive readability with the same PostgreSQL tool version.
        listing = run("exec", "-i", pod, "--", "pg_restore", "--list", input=content)
        files.append(save(f"database-{index}.list", listing))
        archives.append({"database": database, "file": filename})
    manifest = {"context": args.context, "namespace": args.namespace, "pod": pod,
                "archives": archives, "files": files,
                "validation": "pg_restore --list; not a full restore test",
                "consistency": "Each database is a consistent snapshot; writers were not paused."}
    (directory / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(f"Backup saved: {directory}")
    print(f"Validated {len(archives)} database archive inventories. Credentials were not printed.")
    print("Do not replace an ephemeral database based on a backup alone: test restore first,")
    print("then pause writers and take a final backup before migrating to persistent storage.")


if __name__ == "__main__":
    main()
