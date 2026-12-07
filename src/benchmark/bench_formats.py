import argparse
import os
import statistics
import sys
import tempfile
import time

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
from run_pipeline import connect  # noqa: E402

QUERY = """
SELECT year // 10 * 10 AS decade, count(*) AS rows, avg(points) AS avg_points
FROM {src} WHERE {grid_col} = 1 GROUP BY 1 ORDER BY 1
"""


def timed(con, sql, runs):
    times = []
    for _ in range(runs):
        t0 = time.perf_counter()
        con.execute(sql).fetchall()
        times.append(time.perf_counter() - t0)
    return statistics.median(times)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--root", default="data")
    p.add_argument("--runs", type=int, default=5)
    a = p.parse_args()
    con = connect(a.root, None)
    csv_path = f"{a.root}/bronze/f1db-races-race-results.csv"
    # Comparaison à contenu IDENTIQUE : le même fichier brut (34 colonnes, toutes les lignes) converti en Parquet
    pq_path = os.path.join(tempfile.mkdtemp(), "race_results_raw.parquet")
    con.execute(f"COPY (SELECT * FROM read_csv('{csv_path}')) TO '{pq_path}' (FORMAT parquet, COMPRESSION zstd)")
    csv, pq = f"read_csv('{csv_path}')", f"read_parquet('{pq_path}')"

    pq_mb = os.path.getsize(pq_path) / 1e6
    if not a.root.startswith("s3://"):
        csv_mb = os.path.getsize(csv_path) / 1e6
        print(f"size  CSV      : {csv_mb:6.2f} MB")
        print(f"size  Parquet  : {pq_mb:6.2f} MB (zstd, meme contenu) -> x{csv_mb / pq_mb:.1f} plus petit")

    t_csv = timed(con, QUERY.format(src=csv, grid_col="gridPositionNumber"), a.runs)
    t_pq = timed(con, QUERY.format(src=pq, grid_col="gridPositionNumber"), a.runs)
    print(f"query CSV     (median of {a.runs}) : {t_csv * 1000:7.1f} ms")
    print(f"query Parquet (median of {a.runs}) : {t_pq * 1000:7.1f} ms -> x{t_csv / t_pq:.1f} plus rapide")


if __name__ == "__main__":
    main()
