-- =====================================================================================
-- 02_gold.sql : silver -> gold. Répond à la question :
--   « La position de départ décide-t-elle (de plus en plus) du vainqueur d'un Grand Prix ? »
-- Relit les fichiers silver sur S3 : l'étape peut être relancée seule.
-- =====================================================================================

CREATE OR REPLACE VIEW s_results  AS SELECT * FROM read_parquet('${ROOT}/silver/race_results.parquet');
CREATE OR REPLACE VIEW s_races    AS SELECT * FROM read_parquet('${ROOT}/silver/races.parquet');
CREATE OR REPLACE VIEW s_circuits AS SELECT * FROM read_parquet('${ROOT}/silver/circuits.parquet');
CREATE OR REPLACE VIEW s_drivers  AS SELECT * FROM read_parquet('${ROOT}/silver/drivers.parquet');

-- ---------- Une ligne par course ----------
-- spearman_grid_finish : corrélation de rang grille <-> arrivée entre pilotes classés.
--   proche de 1 = l'arrivée reproduit la grille (peu de dépassements) ; proche de 0 = grille peu prédictive.
CREATE OR REPLACE TABLE gold_race_summary AS
WITH finishers AS (
  SELECT race_id, grid_position, finish_position,
         rank() OVER (PARTITION BY race_id ORDER BY grid_position)   AS grid_rank,
         rank() OVER (PARTITION BY race_id ORDER BY finish_position) AS finish_rank
  FROM s_results WHERE classified
),
per_race AS (
  SELECT race_id,
         count(*)                                   AS classified_finishers,
         corr(grid_rank, finish_rank)               AS spearman_grid_finish,
         avg(abs(grid_rank - finish_rank))          AS avg_abs_rank_change
  FROM finishers GROUP BY race_id
)
SELECT
  ra.race_id, ra.year, ra.decade, ra.round, ra.grand_prix_id, ra.circuit_id,
  count(*)                                                            AS starters,
  max(r.driver_id) FILTER (WHERE r.grid_position = 1)                 AS pole_driver_id,
  max(r.driver_id) FILTER (WHERE r.finish_position = 1)               AS winner_driver_id,
  max(r.grid_position) FILTER (WHERE r.finish_position = 1)           AS winner_grid_position,
  bool_or(r.grid_position = 1)                                        AS has_pole_sitter,
  bool_or(r.grid_position = 1 AND r.finish_position = 1)              AS pole_won,
  p.classified_finishers, p.spearman_grid_finish, p.avg_abs_rank_change
FROM s_results r
JOIN s_races ra USING (race_id)
LEFT JOIN per_race p USING (race_id)
GROUP BY ALL;

-- ---------- 1. Évolution par décennie ----------
CREATE OR REPLACE TABLE gold_pole_win_by_decade AS
SELECT
  decade,
  count(*)                                                 AS races,
  count(*) FILTER (WHERE pole_won)                         AS pole_wins,
  round(100.0 * count(*) FILTER (WHERE pole_won) / count(*), 1) AS pole_win_pct,
  round(100.0 * count(*) FILTER (WHERE winner_grid_position <= 3) / count(*), 1) AS win_from_top3_pct,
  round(avg(winner_grid_position), 2)                      AS avg_winner_grid_position,
  round(avg(spearman_grid_finish), 3)                      AS avg_spearman_grid_finish
FROM gold_race_summary
WHERE has_pole_sitter AND winner_driver_id IS NOT NULL
GROUP BY decade
ORDER BY decade;

-- ---------- 2. Probabilité de victoire / podium selon la place sur la grille ----------
CREATE OR REPLACE TABLE gold_win_rate_by_grid AS
SELECT
  grid_position,
  count(*)                                                   AS starts,
  count(*) FILTER (WHERE finish_position = 1)                AS wins,
  round(100.0 * count(*) FILTER (WHERE finish_position = 1) / count(*), 2)  AS win_pct,
  round(100.0 * count(*) FILTER (WHERE finish_position <= 3) / count(*), 2) AS podium_pct,
  round(100.0 * count(*) FILTER (WHERE NOT classified) / count(*), 2)       AS not_classified_pct
FROM s_results
WHERE grid_position <= 20
GROUP BY grid_position
ORDER BY grid_position;

-- ---------- 3. Circuits où il est le plus difficile de dépasser (>= 10 courses) ----------
CREATE OR REPLACE TABLE gold_circuit_overtaking AS
SELECT
  rank() OVER (ORDER BY avg(s.spearman_grid_finish) DESC)    AS difficulty_rank,
  s.circuit_id, c.circuit_name, c.country_id,
  count(*)                                                   AS races,
  min(s.year)                                                AS first_year,
  max(s.year)                                                AS last_year,
  round(100.0 * count(*) FILTER (WHERE s.pole_won) / count(*), 1) AS pole_win_pct,
  round(avg(s.spearman_grid_finish), 3)                      AS avg_spearman_grid_finish,
  round(avg(s.avg_abs_rank_change), 2)                       AS avg_abs_rank_change
FROM gold_race_summary s
JOIN s_circuits c USING (circuit_id)
WHERE s.has_pole_sitter AND s.winner_driver_id IS NOT NULL
GROUP BY ALL
HAVING count(*) >= 10
ORDER BY difficulty_rank;

-- ---------- Écriture gold ----------
COPY (SELECT * FROM gold_race_summary ORDER BY race_id)        TO '${ROOT}/gold/race_summary.parquet'        (FORMAT parquet, COMPRESSION zstd);
COPY (SELECT * FROM gold_pole_win_by_decade)                   TO '${ROOT}/gold/pole_win_by_decade.parquet'  (FORMAT parquet);
COPY (SELECT * FROM gold_win_rate_by_grid)                     TO '${ROOT}/gold/win_rate_by_grid.parquet'    (FORMAT parquet);
COPY (SELECT * FROM gold_circuit_overtaking)                   TO '${ROOT}/gold/circuit_overtaking.parquet'  (FORMAT parquet);
-- Versions CSV des résultats finaux, lisibles directement pour le rapport
COPY (SELECT * FROM gold_pole_win_by_decade)                   TO '${ROOT}/gold/pole_win_by_decade.csv'      (HEADER);
COPY (SELECT * FROM gold_circuit_overtaking)                   TO '${ROOT}/gold/circuit_overtaking.csv'      (HEADER);
