# Preuves d'exécution

Chaque capture doit montrer **l'ID Onyxia / le namespace** (`user-xxx`, visible dans le prompt du terminal
ou l'en-tête du portail) **et la date/heure** (horloge système, ou `date` tapé juste avant la commande).
Nommage : `NN_description.png`, référencés dans le rapport sous la forme « (evidence/03) ».

| # | Fichier | Ce qu'il faut montrer | Commande |
|---|---|---|---|
| 01 | `01_onyxia_service.png` | Portail Onyxia, service vscode lancé, namespace visible | — |
| 02 | `02_ingest_job_status_logs.png` | Job `f1-ingest-bronze` Complete (33 s) + logs download/upload | `bash src/ingest/run_ingest_job.sh` |
| 03 | `03_ingest_manifest.png` | Manifeste : version v2026.21.0, date de téléchargement | `aws s3 cp "$S3_ROOT/bronze/_manifest.json" -` |
| 04 | `04_s3_bucket_bronze_silver_gold.png` + `04b_s3_onyxia_browser.png` | Bucket de référence complet : bronze, silver, gold | `aws s3 ls --recursive --human-readable "$S3_ROOT/"` |
| 05 | `05_pipeline_duckdb_run.png` | Trace DuckDB : en-tête namespace/heure, durées, rapport qualité, gold | `python src/run_pipeline.py` |
| 06 | `06_s3_silver_gold.png` | Contenu traité du bucket | `date; aws s3 ls --recursive --human-readable "$S3_ROOT/silver/" "$S3_ROOT/gold/"` |
| 07 | `07_s3_onyxia_browser.png` | Explorateur de fichiers Onyxia sur `bigdata_project/` | — |
| 08 | `08_verification_ok.png` | Sortie de la vérification indépendante, `RESULTAT : OK` | `python src/verify/verify_results.py --root data` |
| 09 | `09_rerun_idempotent.png` | 2e exécution : mêmes nombres de lignes, mêmes résultats | `python src/run_pipeline.py` |
| 10 | `10_bench_formats.png` | CSV vs Parquet | `python src/benchmark/bench_formats.py --root data` |
| 11 | `11_bench_engines.png` | DuckDB vs Spark, `same result: True` | `python src/benchmark/bench_engines.py --root data` |
| 12 | `12_spark_ui.png` | Spark UI (port 4040) pendant le benchmark | — |
