"""Exécute le pipeline DuckDB : bronze -> silver -> gold.

    python src/run_pipeline.py                      # toutes les étapes, sur S3 ($S3_ROOT)
    python src/run_pipeline.py --step silver        # une seule étape (reprise après erreur)
    python src/run_pipeline.py --root data          # même pipeline sur une copie locale (benchmark, debug)

Sur S3, les identifiants sont lus dans les variables AWS_* exportées par `source src/env.sh`.
Chaque étape réécrit entièrement ses sorties : relancer le pipeline est sans effet de bord (idempotent).
"""

import argparse
import datetime as dt
import os
import pathlib
import socket
import time

import duckdb

SQL_DIR = pathlib.Path(__file__).parent / "sql"
STEPS = {"silver": "01_silver.sql", "gold": "02_gold.sql"}


def connect(root: str, threads: int | None) -> duckdb.DuckDBPyConnection:
    con = duckdb.connect()
    if threads:
        con.execute(f"SET threads = {threads}")
    if root.startswith("s3://"):
        endpoint = os.environ.get("S3_ENDPOINT_URL") or "https://" + os.environ["AWS_S3_ENDPOINT"]
        con.execute("INSTALL httpfs; LOAD httpfs;")
        def q(value: str) -> str:  # littéral SQL échappé (CREATE SECRET n'accepte pas de paramètres préparés)
            return "'" + value.replace("'", "''") + "'"

        con.execute(
            f"""CREATE OR REPLACE SECRET onyxia_s3 (
                 TYPE s3,
                 KEY_ID {q(os.environ["AWS_ACCESS_KEY_ID"])},
                 SECRET {q(os.environ["AWS_SECRET_ACCESS_KEY"])},
                 SESSION_TOKEN {q(os.environ.get("AWS_SESSION_TOKEN", ""))},
                 ENDPOINT {q(endpoint.removeprefix("https://").removeprefix("http://").rstrip("/"))},
                 REGION {q(os.environ.get("AWS_REGION", "us-east-1"))},
                 URL_STYLE 'path', USE_SSL true)"""
        )
    else:
        for sub in ("silver/_quarantine", "gold"):
            pathlib.Path(root, sub).mkdir(parents=True, exist_ok=True)
    return con


def run(root: str, steps: list[str], threads: int | None = None, quiet: bool = False) -> dict[str, float]:
    con = connect(root, threads)
    timings = {}
    for step in steps:
        sql = (SQL_DIR / STEPS[step]).read_text().replace("${ROOT}", root.rstrip("/"))
        t0 = time.perf_counter()
        con.execute(sql)
        timings[step] = time.perf_counter() - t0
        if not quiet:
            print(f"[pipeline] step {step:6s} done in {timings[step]:.2f}s")
    if not quiet and "silver" in steps:
        print("\n[pipeline] quality report")
        con.sql("SELECT * FROM silver_quality_report").show()
    if not quiet and "gold" in steps:
        print("[pipeline] gold.pole_win_by_decade")
        con.sql("SELECT * FROM gold_pole_win_by_decade").show()
        print("[pipeline] gold.circuit_overtaking (top 5 hardest to overtake)")
        con.sql("SELECT * FROM gold_circuit_overtaking LIMIT 5").show()
    con.close()
    return timings


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", default=os.environ.get("S3_ROOT"), help="s3://bucket/prefix ou dossier local")
    parser.add_argument("--step", choices=["all", *STEPS], default="all")
    parser.add_argument("--threads", type=int, default=None)
    args = parser.parse_args()
    if not args.root:
        raise SystemExit("--root manquant : faire `source src/env.sh` ou passer --root")

    steps = list(STEPS) if args.step == "all" else [args.step]
    # En-tête = trace d'exécution pour les captures d'écran (namespace + horodatage)
    print(f"[pipeline] start {dt.datetime.now().astimezone().isoformat(timespec='seconds')}")
    print(f"[pipeline] namespace={os.environ.get('KUBERNETES_NAMESPACE', '?')} host={socket.gethostname()}")
    print(f"[pipeline] root={args.root} steps={steps} duckdb={duckdb.__version__}")
    timings = run(args.root, steps, args.threads)
    print(f"[pipeline] end {dt.datetime.now().astimezone().isoformat(timespec='seconds')} total={sum(timings.values()):.2f}s")


if __name__ == "__main__":
    main()
