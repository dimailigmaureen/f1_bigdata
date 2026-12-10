# La pole position fait-elle gagner un Grand Prix ? (F1, 1950-2026)

**Auteurs** : DJABALI Messade · DIMAILIG Maureen · KONE Dossongui (ING5 APP Data & IA Gr03)

**Prérequis** : 
- un service Onyxia `vscode-python` ou `vscode-pyspark` (Python ≥ 3.12, `aws`, `kubectl`, rôle Kubernetes admin du service)
- Le bucket personnel `user-<id>` créé (page *Mes fichiers*)
- `pip install -r requirements.txt` (DuckDB, pandas, pyarrow)
- PySpark n'est utilisé que pour le benchmark (`vscode-pyspark`)

**Dataset** : [F1DB](https://github.com/f1db/f1db), l'archive `f1db-csv.zip` de la release `v2026.21.0` ([releases](https://github.com/f1db/f1db/releases)), licence **CC BY 4.0**, téléchargée le **04/12/2026**. On garde 5 CSV bruts, soit **4,59 Mo** : `races-race-results` (27 753 lignes), `races` (1 172), `drivers` (921), `constructors` (187), `circuits` (78). Les tailles et SHA-256 sont dans `bronze/_manifest.json`.

**Problématique** : partir en pole position garantit-il la victoire en Formule 1, et cet avantage a-t-il augmenté depuis 1950 ? On mesure par décennie le taux de victoire depuis la pole et la corrélation de rang (Spearman) entre la grille et l'arrivée. On classe ensuite les circuits où il est le plus difficile de remonter.

**Chemins S3** (bucket `user-z-dimailig-ece`, préfixe `bigdata_project/`)

| Couche | Chemin | Contenu |
|---|---|---|
| Brut | `s3://user-z-dimailig-ece/bigdata_project/bronze/` | 5 CSV F1DB tels quels + `_manifest.json` |
| Traité | `s3://user-z-dimailig-ece/bigdata_project/silver/` | `race_results`, `races`, `drivers`, `constructors`, `circuits` (Parquet zstd), `quality_report.parquet`, `_quarantine/race_results_rejected.parquet` |
| Final | `s3://user-z-dimailig-ece/bigdata_project/gold/` | `pole_win_by_decade`, `win_rate_by_grid`, `circuit_overtaking`, `race_summary` (Parquet, + CSV) |

**Reproduction** (depuis la racine du dépôt, dans le terminal du service Onyxia)

```bash
git clone https://github.com/dimailigmaureen/f1_bigdata.git && cd f1_bigdata
pip install -r requirements.txt
export F1DB_VERSION=v2026.21.0           
source src/env.sh                        # bucket, endpoint, identifiants S3 temporaires
bash src/ingest/run_ingest_job.sh        # 1. Job Kubernetes : GitHub -> s3://.../bronze/
python src/run_pipeline.py               # 2. DuckDB : bronze -> silver -> gold (sur S3)
aws s3 ls --recursive --human-readable "$S3_ROOT/"
aws s3 cp --recursive "$S3_ROOT/" data/  # 3. copie locale pour la vérification
python src/verify/verify_results.py --root data      # 4. vérification indépendante (pandas), sortie 0 = OK
python src/benchmark/bench_formats.py --root data    # 5. mesure CSV vs Parquet
python src/benchmark/bench_engines.py --root data    # 6. mesure DuckDB vs Spark (service vscode-pyspark)
```

**Reprise et relance** : chaque étape réécrit entièrement ses sorties, donc relancer est sans risque (idempotent). En cas d'échec, on relance seulement l'étape fautive : `python src/run_pipeline.py --step silver` ou `--step gold`. Le gold relit le silver depuis S3. Le Job d'ingestion est supprimé puis recréé par `run_ingest_job.sh`. En cas d'erreur `ExpiredToken`, `403` ou `InvalidAccessKeyId`, on renouvelle les identifiants (relancer le service ou recopier le script *S3 Profile* d'Onyxia), puis on refait `source src/env.sh`. Sans accès à S3, `python src/run_pipeline.py --root data` exécute le même pipeline en local.

**Utilisation de l'IA** : nous avons utilisé l'assistant Claude (Anthropic) pour nous aider à reformuler et améliorer la rédaction de ce README.
