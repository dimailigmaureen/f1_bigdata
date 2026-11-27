"""Télécharge la release CSV de F1DB et extrait les 5 tables utilisées par le projet.

Uniquement la bibliothèque standard : le script tourne dans l'initContainer python:3.12-slim
du Job Kubernetes (k8s/job-ingest-bronze.yaml) comme dans un terminal Onyxia.

    python src/ingest/download_f1db.py --out data/bronze

Produit dans --out : les 5 CSV, tels quels (aucune transformation : c'est la couche bronze),
et un _manifest.json (URL, version, date, taille, SHA-256 et nombre de lignes de chaque fichier).
"""

import argparse
import datetime as dt
import hashlib
import io
import json
import os
import sys
import urllib.request
import zipfile

TABLES = [
    "f1db-races-race-results.csv",
    "f1db-races.csv",
    "f1db-circuits.csv",
    "f1db-drivers.csv",
    "f1db-constructors.csv",
]
MIN_BYTES, MAX_BYTES = 1_000_000, 5_000_000  # contrainte du sujet : 1 Mo à 5 Mo de données brutes


def release_url(version: str) -> str:
    base = "https://github.com/f1db/f1db/releases"
    if version == "latest":
        return f"{base}/latest/download/f1db-csv.zip"
    return f"{base}/download/{version}/f1db-csv.zip"


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", required=True, help="dossier de sortie")
    parser.add_argument("--version", default=os.environ.get("F1DB_VERSION", "latest"))
    args = parser.parse_args()

    url = release_url(args.version)
    print(f"[ingest] download {url}")
    with urllib.request.urlopen(url, timeout=120) as resp:
        archive = resp.read()
        final_url = resp.geturl()
    print(f"[ingest] archive: {len(archive)} bytes, sha256={hashlib.sha256(archive).hexdigest()}")

    os.makedirs(args.out, exist_ok=True)
    manifest = {
        "dataset": "F1DB - Formula 1 database",
        "license": "CC BY 4.0",
        "source_url": url,
        "resolved_url": final_url.split("?")[0],
        "version": args.version,
        "downloaded_at_utc": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"),
        "archive_sha256": hashlib.sha256(archive).hexdigest(),
        "files": [],
    }

    with zipfile.ZipFile(io.BytesIO(archive)) as zf:
        for name in TABLES:
            data = zf.read(name)
            with open(os.path.join(args.out, name), "wb") as f:
                f.write(data)
            rows = sum(1 for _ in io.TextIOWrapper(io.BytesIO(data), encoding="utf-8")) - 1
            manifest["files"].append(
                {"name": name, "bytes": len(data), "rows": rows, "sha256": hashlib.sha256(data).hexdigest()}
            )
            print(f"[ingest] {name:32s} {len(data):>9d} bytes {rows:>7d} rows")

    total = sum(f["bytes"] for f in manifest["files"])
    manifest["total_bytes"] = total
    with open(os.path.join(args.out, "_manifest.json"), "w") as f:
        json.dump(manifest, f, indent=2)
    print(f"[ingest] total raw size: {total} bytes ({total / 1e6:.2f} MB)")

    if not MIN_BYTES <= total <= MAX_BYTES:
        print("[ingest] ERROR: raw size outside the 1-5 MB range of the project", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
