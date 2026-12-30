USE ROLE SYSADMIN;
USE WAREHOUSE CLAIMS_WH;

CREATE OR REPLACE TABLE CLAIMS_DW.RAW.MANIFESTS (
    BATCH_DATE           STRING,
    DATA_FILE            STRING,   -- the file this line describes (FILE_NAME in the manifest)
    TABLE_NAME           STRING,
    ROW_COUNT            STRING,
    CHARGE_AMOUNT_TOTAL  STRING,
    FILE_NAME            STRING,   -- which manifest file this came from (same tracking as other RAW tables)
    ROW_NUMBER           NUMBER,
    LOADED_AT            TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP()
);

COPY INTO CLAIMS_DW.RAW.MANIFESTS
    (BATCH_DATE, DATA_FILE, TABLE_NAME, ROW_COUNT, CHARGE_AMOUNT_TOTAL, FILE_NAME, ROW_NUMBER)
FROM (
    SELECT $1, $2, $3, $4, $5, METADATA$FILENAME, METADATA$FILE_ROW_NUMBER
    FROM @CLAIMS_DW.RAW.LANDING
)
PATTERN = '.*manifest_.*[.]csv'
FILE_FORMAT = (FORMAT_NAME = 'CLAIMS_DW.RAW.CSV_FF')
ON_ERROR = ABORT_STATEMENT;


CREATE SCHEMA IF NOT EXISTS CLAIMS_DW.RECON;

CREATE OR REPLACE VIEW CLAIMS_DW.RECON.BATCH_RECON AS
WITH manifest AS (
    -- What the sender says it sent
    SELECT batch_date, data_file, table_name,
           TRY_TO_NUMBER(row_count)                   AS expected_rows,
           TRY_TO_NUMBER(charge_amount_total, 14, 2)  AS expected_charge
    FROM CLAIMS_DW.RAW.MANIFESTS
    QUALIFY ROW_NUMBER() OVER (PARTITION BY data_file ORDER BY loaded_at DESC) = 1
),
loaded AS (
    -- What actually landed in RAW, per file
    SELECT file_name AS data_file, 'CLAIMS' AS table_name,
           COUNT(*)                   AS loaded_rows,
           COUNT(DISTINCT loaded_at)  AS times_loaded,
           NULL::NUMBER(14,2)         AS loaded_charge
    FROM CLAIMS_DW.RAW.CLAIMS
    GROUP BY file_name
    UNION ALL
    SELECT file_name, 'CLAIMS_TRANSACTIONS',
           COUNT(*),
           COUNT(DISTINCT loaded_at),
           SUM(IFF(type = 'CHARGE', TRY_TO_NUMBER(amount, 14, 2), 0))
    FROM CLAIMS_DW.RAW.CLAIMS_TRANSACTIONS
    GROUP BY file_name
)
SELECT
    COALESCE(m.batch_date, REGEXP_SUBSTR(l.data_file, '\\d{4}-\\d{2}-\\d{2}')) AS batch_date,
    COALESCE(m.data_file, l.data_file)       AS data_file,
    COALESCE(m.table_name, l.table_name)     AS table_name,
    m.expected_rows,
    l.loaded_rows / NULLIF(l.times_loaded, 0)               AS rows_per_load,
    l.times_loaded,
    m.expected_charge,
    ROUND(l.loaded_charge / NULLIF(l.times_loaded, 0), 2)   AS charge_per_load,
    CASE
        WHEN l.data_file IS NULL                                        THEN 'FAIL'
        WHEN m.data_file IS NULL                                        THEN 'FAIL'
        WHEN rows_per_load <> m.expected_rows                           THEN 'FAIL'
        WHEN m.expected_charge IS NOT NULL
             AND charge_per_load <> m.expected_charge                   THEN 'FAIL'
        WHEN l.times_loaded > 1                                         THEN 'WARN'
        ELSE 'PASS'
    END AS status,
    CASE
        WHEN l.data_file IS NULL            THEN 'in manifest but never loaded'
        WHEN m.data_file IS NULL            THEN 'loaded but no manifest line'
        WHEN rows_per_load <> m.expected_rows
            THEN 'rows: expected ' || m.expected_rows || ', got ' || rows_per_load
        WHEN m.expected_charge IS NOT NULL AND charge_per_load <> m.expected_charge
            THEN 'charges: expected ' || m.expected_charge || ', got ' || charge_per_load
        WHEN l.times_loaded > 1             THEN 'delivered ' || l.times_loaded || ' times (CLEAN is safe: MERGE ignores repeats)'
        ELSE 'ok'
    END AS reason
FROM manifest m
FULL OUTER JOIN loaded l ON l.data_file = m.data_file;

SELECT * FROM CLAIMS_DW.RECON.BATCH_RECON ORDER BY batch_date, table_name;

SELECT status, COUNT(*) FROM CLAIMS_DW.RECON.BATCH_RECON GROUP BY status;
-- result (after the Step 5 broken batch): 20 PASS, 2 WARN, 1 FAIL
--   WARN: claims_2027-01-04.csv and claims_transactions_2027-01-04.csv, resent on purpose in Task 3
--   FAIL: claims_2027-01-11.csv, a copy of claims_2027-01-10.csv with its last row cut off;
--         the manifest says 122 rows, RAW has 121, so the check caught it

WITH newest AS (
    SELECT TRY_TO_NUMBER(amount, 14, 2) AS amount, type
    FROM CLAIMS_DW.RAW.CLAIMS_TRANSACTIONS
    QUALIFY ROW_NUMBER() OVER (PARTITION BY id ORDER BY source_updated_at DESC) = 1
)
SELECT
    (SELECT SUM(amount) FROM newest WHERE type = 'CHARGE')                                  AS raw_newest_total,
    (SELECT SUM(amount) FROM CLAIMS_DW.CLEAN.CLAIMS_TRANSACTIONS WHERE type = 'CHARGE')     AS clean_total;

-- Step 5: broken batch test (claims_2027-01-11.csv and its manifest were made by hand in PowerShell)
SELECT * FROM CLAIMS_DW.RECON.BATCH_RECON WHERE status <> 'PASS';
-- result: 3 rows - the 2 WARN above and the 1 FAIL for claims_2027-01-11.csv
