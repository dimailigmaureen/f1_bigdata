import argparse
import os
from pathlib import Path
from statistics import median
from time import perf_counter

QUERY = """
WITH per_race AS (
    SELECT r.race_id, a.decade,
           MAX(CASE WHEN r.grid_position = 1 THEN 1 ELSE 0 END) AS has_pole,
           MAX(CASE WHEN r.finish_position = 1 AND r.driver_id IS NOT NULL
                    THEN 1 ELSE 0 END) AS has_winner,
           MAX(CASE WHEN r.grid_position = 1 AND r.finish_position = 1
                    THEN 1 ELSE 0 END) AS pole_won
    FROM results r JOIN races a ON r.race_id = a.race_id
    GROUP BY r.race_id, a.decade
)
SELECT decade, COUNT(*) AS races, SUM(pole_won) AS pole_wins
FROM per_race WHERE has_pole = 1 AND has_winner = 1
GROUP BY decade ORDER BY decade
"""


def measure(run, n):
    reference = run()  # warm-up excluded
    times = []
    for _ in range(n):
        start = perf_counter()
        rows = run()
        times.append(perf_counter() - start)
        if rows != reference:
            raise RuntimeError('Non-reproducible result')
    return reference, times


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--root', type=Path, default=Path('data/final'))
    p.add_argument('--runs', type=int, default=5)
    p.add_argument('--hold-ui', action='store_true')
    args = p.parse_args()
    if args.runs < 1:
        p.error('--runs must be positive')
    root = args.root.resolve()
    paths = {name: root / 'silver' / filename for name, filename in
             [('results', 'race_results.parquet'), ('races', 'races.parquet')]}
    for path in [*paths.values(), root / 'gold/pole_win_by_decade.parquet']:
        if not path.is_file():
            raise FileNotFoundError(path)
    print('Namespace:', os.getenv('KUBERNETES_NAMESPACE', 'unknown'), flush=True)
    print('Input:', root, '| 2 threads | warm-up: 1 | runs:', args.runs, flush=True)
    t = perf_counter()
    import duckdb
    con = duckdb.connect(config={'threads': 2})
    duck_start = perf_counter() - t
    try:
        def duck_run():
            for name, path in paths.items():
                con.read_parquet(str(path)).create_view(name, replace=True)
            return con.execute(QUERY).fetchall()
        duck_rows, duck_times = measure(duck_run, args.runs)
        gold = con.read_parquet(str(root / 'gold/pole_win_by_decade.parquet')).project(
            'decade, races, pole_wins').order('decade').fetchall()
        print('DuckDB version:', duckdb.__version__, flush=True)
    finally:
        con.close()
    t = perf_counter()
    import pyspark
    from pyspark.sql import SparkSession
    spark = (SparkSession.builder.appName('F1 benchmark equivalent')
             .master('local[2]').config('spark.sql.shuffle.partitions', '2')
             .getOrCreate())
    spark_start = perf_counter() - t
    try:
        spark.sparkContext.setLogLevel('ERROR')
        def spark_run():
            for name, path in paths.items():
                spark.read.parquet(str(path)).createOrReplaceTempView(name)
            return [tuple(row) for row in spark.sql(QUERY).collect()]
        spark_rows, spark_times = measure(spark_run, args.runs)
        print('Spark version:', pyspark.__version__)
        print('Engine       startup (s)   median query (ms)')
        for name, startup, times in [('DuckDB', duck_start, duck_times),
                                     ('Spark', spark_start, spark_times)]:
            print(f'{name:10} {startup:12.3f} {median(times)*1000:18.3f}')
            print('  runs (ms):', ', '.join(f'{v*1000:.3f}' for v in times))
        print('Spark / DuckDB median ratio:', round(median(spark_times)/median(duck_times), 2))
        print('same result:', duck_rows == spark_rows)
        print('matches gold:', duck_rows == gold and spark_rows == gold)
        print('decade, races, pole_wins:', duck_rows)
        print('Spark UI:', spark.sparkContext.uiWebUrl, flush=True)
        if args.hold_ui:
            input('Capture Spark UI now, then press Enter to stop Spark... ')
        return 0 if duck_rows == spark_rows == gold else 1
    finally:
        spark.stop()


if __name__ == '__main__':
    raise SystemExit(main())
