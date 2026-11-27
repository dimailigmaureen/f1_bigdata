-- =====================================================================================
-- 01_silver.sql : bronze (CSV bruts F1DB) -> silver (Parquet typé, nettoyé, dédoublonné)
-- ${ROOT} est remplacé par src/run_pipeline.py (s3://<bucket>/bigdata_project ou un dossier local)
-- Idempotent : chaque COPY réécrit entièrement son fichier de sortie.
-- =====================================================================================

-- ---------- Bronze : lecture avec schéma EXPLICITE (pas d'inférence sur un échantillon) ----------
CREATE OR REPLACE VIEW bronze_race_results AS
SELECT * FROM read_csv('${ROOT}/bronze/f1db-races-race-results.csv', header = true, auto_detect = false,
  columns = {
    'raceId': 'INTEGER', 'year': 'INTEGER', 'round': 'INTEGER', 'positionDisplayOrder': 'INTEGER',
    'positionNumber': 'INTEGER', 'positionText': 'VARCHAR', 'driverNumber': 'VARCHAR',
    'driverId': 'VARCHAR', 'constructorId': 'VARCHAR', 'engineManufacturerId': 'VARCHAR',
    'tyreManufacturerId': 'VARCHAR', 'sharedCar': 'BOOLEAN', 'laps': 'INTEGER', 'time': 'VARCHAR',
    'timeMillis': 'BIGINT', 'timePenalty': 'VARCHAR', 'timePenaltyMillis': 'BIGINT', 'gap': 'VARCHAR',
    'gapMillis': 'BIGINT', 'gapLaps': 'INTEGER', 'interval': 'VARCHAR', 'intervalMillis': 'BIGINT',
    'reasonRetired': 'VARCHAR', 'points': 'DOUBLE', 'polePosition': 'BOOLEAN',
    'qualificationPositionNumber': 'INTEGER', 'qualificationPositionText': 'VARCHAR',
    'gridPositionNumber': 'INTEGER', 'gridPositionText': 'VARCHAR', 'positionsGained': 'INTEGER',
    'pitStops': 'INTEGER', 'fastestLap': 'BOOLEAN', 'driverOfTheDay': 'BOOLEAN', 'grandSlam': 'BOOLEAN'
  });

CREATE OR REPLACE VIEW bronze_races AS
SELECT * FROM read_csv('${ROOT}/bronze/f1db-races.csv', header = true, all_varchar = true);
CREATE OR REPLACE VIEW bronze_circuits AS
SELECT * FROM read_csv('${ROOT}/bronze/f1db-circuits.csv', header = true, all_varchar = true);
CREATE OR REPLACE VIEW bronze_drivers AS
SELECT * FROM read_csv('${ROOT}/bronze/f1db-drivers.csv', header = true, all_varchar = true);
CREATE OR REPLACE VIEW bronze_constructors AS
SELECT * FROM read_csv('${ROOT}/bronze/f1db-constructors.csv', header = true, all_varchar = true);

-- ---------- Dimensions ----------
CREATE OR REPLACE TABLE silver_races AS
SELECT
  CAST(r.id AS INTEGER)                         AS race_id,
  CAST(r.year AS INTEGER)                       AS year,
  CAST(r.year AS INTEGER) // 10 * 10            AS decade,
  CAST(r.round AS INTEGER)                      AS round,
  CAST(r.date AS DATE)                          AS race_date,
  r.grandPrixId                                 AS grand_prix_id,
  r.officialName                                AS official_name,
  r.circuitId                                   AS circuit_id,
  r.circuitType                                 AS circuit_type,
  CAST(r.laps AS INTEGER)                       AS laps,
  EXISTS (SELECT 1 FROM bronze_race_results b WHERE b.raceId = CAST(r.id AS INTEGER)) AS has_results
FROM bronze_races r;

CREATE OR REPLACE TABLE silver_circuits AS
SELECT id AS circuit_id, name AS circuit_name, placeName AS place, countryId AS country_id,
       type AS circuit_type, CAST(latitude AS DOUBLE) AS latitude, CAST(longitude AS DOUBLE) AS longitude
FROM bronze_circuits;

CREATE OR REPLACE TABLE silver_drivers AS
SELECT id AS driver_id, name AS driver_name, nationalityCountryId AS nationality_country_id,
       CAST(dateOfBirth AS DATE) AS date_of_birth,
       -- totaux calculés par F1DB : servent UNIQUEMENT à la vérification indépendante
       CAST(totalRaceWins AS INTEGER) AS f1db_total_race_wins,
       CAST(totalPolePositions AS INTEGER) AS f1db_total_pole_positions
FROM bronze_drivers;

CREATE OR REPLACE TABLE silver_constructors AS
SELECT id AS constructor_id, name AS constructor_name, countryId AS country_id FROM bronze_constructors;

-- ---------- Faits : résultats de course, avec règles de qualité ----------
-- Une ligne = un pilote dans une course. Chaque ligne reçoit au plus UN motif de rejet (le premier qui s'applique).
CREATE OR REPLACE TABLE results_flagged AS
WITH typed AS (
  SELECT
    b.raceId                    AS race_id,
    b.year,
    b.round,
    b.driverId                  AS driver_id,
    b.constructorId             AS constructor_id,
    b.positionDisplayOrder      AS display_order,
    b.positionNumber            AS finish_position,          -- NULL si non classé
    upper(trim(b.positionText)) AS position_text,            -- 1..n, DNF, DNS, DNQ, DSQ, NC, ...
    b.gridPositionNumber        AS grid_position_raw,        -- NULL si pas de place sur la grille
    upper(trim(b.gridPositionText)) AS grid_text,            -- 'PL' = départ depuis la voie des stands
    b.sharedCar                 AS shared_car,
    b.laps,
    b.points,
    r.grand_prix_id,
    row_number() OVER (PARTITION BY b.raceId, b.driverId, b.sharedCar ORDER BY b.positionDisplayOrder) AS dup_rank
  FROM bronze_race_results b
  JOIN silver_races r ON r.race_id = b.raceId
)
SELECT *,
  CASE
    WHEN grand_prix_id = 'indianapolis'                     THEN 'INDIANAPOLIS_500'      -- course hors format GP (1950-60)
    WHEN shared_car                                         THEN 'SHARED_CAR'            -- relais sur la voiture d'un autre : pas de grille propre
    WHEN grid_position_raw IS NULL AND grid_text IS DISTINCT FROM 'PL'
                                                            THEN 'NO_GRID_POSITION'      -- DNQ, DNPQ, DNS... : n'a pas pris le départ
    WHEN dup_rank > 1                                       THEN 'DUPLICATE_DRIVER_RACE' -- même pilote 2 fois dans la même course
  END AS reject_reason
FROM typed;

-- Lignes acceptées. Départ des stands ('PL') : placé derrière le dernier qualifié de la course.
CREATE OR REPLACE TABLE silver_race_results AS
SELECT
  race_id, year, year // 10 * 10 AS decade, round, driver_id, constructor_id,
  coalesce(grid_position_raw,
           max(grid_position_raw) OVER (PARTITION BY race_id) + 1)  AS grid_position,
  grid_text = 'PL'                                                   AS pit_lane_start,
  finish_position,
  finish_position IS NOT NULL                                        AS classified,
  CASE WHEN finish_position IS NOT NULL THEN 'CLASSIFIED' ELSE position_text END AS finish_status,
  laps, points
FROM results_flagged
WHERE reject_reason IS NULL;

-- ---------- Rapport qualité (nombre de lignes par règle) ----------
CREATE OR REPLACE TABLE silver_quality_report AS
SELECT 'bronze_rows' AS rule, count(*) AS row_count FROM bronze_race_results
UNION ALL SELECT 'rejected_' || lower(reject_reason), count(*) FROM results_flagged WHERE reject_reason IS NOT NULL GROUP BY reject_reason
UNION ALL SELECT 'accepted_rows', count(*) FROM silver_race_results
UNION ALL SELECT 'info_pit_lane_starts', count(*) FROM silver_race_results WHERE pit_lane_start
UNION ALL SELECT 'info_not_classified (DNF/DSQ/NC...)', count(*) FROM silver_race_results WHERE NOT classified
UNION ALL SELECT 'info_races_scheduled_without_results', count(*) FROM silver_races WHERE NOT has_results
UNION ALL SELECT 'info_races_with_two_winners (shared car)', count(*) FROM (
  SELECT race_id FROM bronze_race_results b JOIN silver_races r ON r.race_id = b.raceId
  WHERE b.positionNumber = 1 GROUP BY race_id HAVING count(*) > 1);

-- ---------- Écriture silver ----------
COPY (SELECT * FROM silver_races ORDER BY race_id)                      TO '${ROOT}/silver/races.parquet'        (FORMAT parquet, COMPRESSION zstd);
COPY (SELECT * FROM silver_circuits ORDER BY circuit_id)                TO '${ROOT}/silver/circuits.parquet'     (FORMAT parquet, COMPRESSION zstd);
COPY (SELECT * FROM silver_drivers ORDER BY driver_id)                  TO '${ROOT}/silver/drivers.parquet'      (FORMAT parquet, COMPRESSION zstd);
COPY (SELECT * FROM silver_constructors ORDER BY constructor_id)        TO '${ROOT}/silver/constructors.parquet' (FORMAT parquet, COMPRESSION zstd);
COPY (SELECT * FROM silver_race_results ORDER BY race_id, grid_position) TO '${ROOT}/silver/race_results.parquet' (FORMAT parquet, COMPRESSION zstd);
COPY (SELECT * EXCLUDE (dup_rank) FROM results_flagged WHERE reject_reason IS NOT NULL ORDER BY race_id, display_order)
                                                                         TO '${ROOT}/silver/_quarantine/race_results_rejected.parquet' (FORMAT parquet, COMPRESSION zstd);
COPY (SELECT * FROM silver_quality_report)                              TO '${ROOT}/silver/quality_report.parquet' (FORMAT parquet);
