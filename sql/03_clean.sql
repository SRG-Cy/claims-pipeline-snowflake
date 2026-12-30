USE ROLE SYSADMIN;
USE WAREHOUSE CLAIMS_WH;
CREATE SCHEMA IF NOT EXISTS CLAIMS_DW.CLEAN;

CREATE OR REPLACE TABLE CLAIMS_DW.CLEAN.CLAIMS (
    claim_id               STRING PRIMARY KEY,
    patient_id             STRING,
    provider_id            STRING,
    primary_insurance_id   STRING,
    appointment_id         STRING,
    diagnosis1             STRING,
    service_date           TIMESTAMP_NTZ,
    status_primary         STRING,          -- STATUS1
    status_patient         STRING,          -- STATUSP
    outstanding_primary    NUMBER(12,2),    -- OUTSTANDING1
    outstanding_patient    NUMBER(12,2),    -- OUTSTANDINGP
    source_updated_at      TIMESTAMP_NTZ,   -- which version this is
    source_file            STRING,          -- which file it came from
    clean_updated_at       TIMESTAMP_LTZ    -- when CLEAN last changed this row
);

CREATE OR REPLACE TABLE CLAIMS_DW.CLEAN.CLAIMS_TRANSACTIONS (
    transaction_id     STRING PRIMARY KEY,
    claim_id           STRING,
    patient_id         STRING,
    type               STRING,
    amount             NUMBER(12,2),
    payments           NUMBER(12,2),
    adjustments        NUMBER(12,2),
    transfers          NUMBER(12,2),
    outstanding        NUMBER(12,2),
    procedure_code     STRING,
    from_date          TIMESTAMP_NTZ,
    source_updated_at  TIMESTAMP_NTZ,
    source_file        STRING,
    clean_updated_at   TIMESTAMP_LTZ
);

CREATE OR REPLACE STREAM CLAIMS_DW.RAW.CLAIMS_STREAM
  ON TABLE CLAIMS_DW.RAW.CLAIMS APPEND_ONLY = TRUE;

CREATE OR REPLACE STREAM CLAIMS_DW.RAW.CLAIMS_TRANSACTIONS_STREAM
  ON TABLE CLAIMS_DW.RAW.CLAIMS_TRANSACTIONS APPEND_ONLY = TRUE;

MERGE INTO CLAIMS_DW.CLEAN.CLAIMS t
USING (
    -- (A) Clean up the incoming rows: rename, convert types, one row per claim
    SELECT
        id                         AS claim_id,
        patientid                  AS patient_id,
        providerid                 AS provider_id,
        primarypatientinsuranceid  AS primary_insurance_id,
        appointmentid              AS appointment_id,
        diagnosis1,
        TRY_TO_TIMESTAMP_NTZ(servicedate, 'YYYY-MM-DD"T"HH24:MI:SS"Z"')       AS service_date,
        status1                    AS status_primary,
        statusp                    AS status_patient,
        TRY_TO_NUMBER(outstanding1, 12, 2)                                    AS outstanding_primary,
        TRY_TO_NUMBER(outstandingp, 12, 2)                                    AS outstanding_patient,
        TRY_TO_TIMESTAMP_NTZ(source_updated_at, 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS source_updated_at,
        file_name                  AS source_file
    FROM CLAIMS_DW.RAW.CLAIMS
    -- (B) Keep only the newest version of each claim from the incoming rows
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY id
        ORDER BY source_updated_at DESC, file_name DESC, row_number DESC) = 1
) s
ON t.claim_id = s.claim_id
-- (C) Already in CLEAN: update ONLY if the incoming version is newer
WHEN MATCHED AND s.source_updated_at > t.source_updated_at THEN UPDATE SET
    patient_id = s.patient_id, provider_id = s.provider_id,
    primary_insurance_id = s.primary_insurance_id, appointment_id = s.appointment_id,
    diagnosis1 = s.diagnosis1, service_date = s.service_date,
    status_primary = s.status_primary, status_patient = s.status_patient,
    outstanding_primary = s.outstanding_primary, outstanding_patient = s.outstanding_patient,
    source_updated_at = s.source_updated_at, source_file = s.source_file,
    clean_updated_at = CURRENT_TIMESTAMP()
-- (D) Not in CLEAN yet: insert it
WHEN NOT MATCHED THEN INSERT (
    claim_id, patient_id, provider_id, primary_insurance_id, appointment_id, diagnosis1,
    service_date, status_primary, status_patient, outstanding_primary, outstanding_patient,
    source_updated_at, source_file, clean_updated_at)
VALUES (
    s.claim_id, s.patient_id, s.provider_id, s.primary_insurance_id, s.appointment_id, s.diagnosis1,
    s.service_date, s.status_primary, s.status_patient, s.outstanding_primary, s.outstanding_patient,
    s.source_updated_at, s.source_file, CURRENT_TIMESTAMP());

MERGE INTO CLAIMS_DW.CLEAN.CLAIMS_TRANSACTIONS t
USING (
    -- (A) Clean up the incoming rows: rename, convert types
    SELECT
        id              AS transaction_id,
        claimid         AS claim_id,
        patientid       AS patient_id,
        type,
        TRY_TO_NUMBER(amount, 12, 2)       AS amount,
        TRY_TO_NUMBER(payments, 12, 2)     AS payments,
        TRY_TO_NUMBER(adjustments, 12, 2)  AS adjustments,
        TRY_TO_NUMBER(transfers, 12, 2)    AS transfers,
        TRY_TO_NUMBER(outstanding, 12, 2)  AS outstanding,
        procedurecode   AS procedure_code,
        TRY_TO_TIMESTAMP_NTZ(fromdate, 'YYYY-MM-DD"T"HH24:MI:SS"Z"')          AS from_date,
        TRY_TO_TIMESTAMP_NTZ(source_updated_at, 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS source_updated_at,
        file_name       AS source_file
    FROM CLAIMS_DW.RAW.CLAIMS_TRANSACTIONS
    -- (B) One row per transaction: the newest version
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY id
        ORDER BY source_updated_at DESC, file_name DESC, row_number DESC) = 1
) s
ON t.transaction_id = s.transaction_id
-- (C) Already in CLEAN: update only if the incoming version is newer
WHEN MATCHED AND s.source_updated_at > t.source_updated_at THEN UPDATE SET
    claim_id = s.claim_id, patient_id = s.patient_id, type = s.type,
    amount = s.amount, payments = s.payments, adjustments = s.adjustments,
    transfers = s.transfers, outstanding = s.outstanding,
    procedure_code = s.procedure_code, from_date = s.from_date,
    source_updated_at = s.source_updated_at, source_file = s.source_file,
    clean_updated_at = CURRENT_TIMESTAMP()
-- (D) Not in CLEAN yet: insert
WHEN NOT MATCHED THEN INSERT (
    transaction_id, claim_id, patient_id, type, amount, payments, adjustments,
    transfers, outstanding, procedure_code, from_date,
    source_updated_at, source_file, clean_updated_at)
VALUES (
    s.transaction_id, s.claim_id, s.patient_id, s.type, s.amount, s.payments, s.adjustments,
    s.transfers, s.outstanding, s.procedure_code, s.from_date,
    s.source_updated_at, s.source_file, CURRENT_TIMESTAMP());

SELECT claim_id, source_updated_at, source_file FROM CLAIMS_DW.CLEAN.CLAIMS
WHERE claim_id = '277e995d-a4a3-1d51-ce29-de3fd46d7abb';

SELECT transaction_id, amount, source_updated_at, source_file FROM CLAIMS_DW.CLEAN.CLAIMS_TRANSACTIONS
WHERE transaction_id = '778ef2e9-e2d9-c598-8e11-df9c02ef6320';

CREATE OR REPLACE TASK CLAIMS_DW.CLEAN.MERGE_CLAIMS
  WAREHOUSE = CLAIMS_WH
  SCHEDULE  = '5 MINUTE'
  WHEN SYSTEM$STREAM_HAS_DATA('CLAIMS_DW.RAW.CLAIMS_STREAM')
AS
MERGE INTO CLAIMS_DW.CLEAN.CLAIMS t
USING (
    SELECT
        id                         AS claim_id,
        patientid                  AS patient_id,
        providerid                 AS provider_id,
        primarypatientinsuranceid  AS primary_insurance_id,
        appointmentid              AS appointment_id,
        diagnosis1,
        TRY_TO_TIMESTAMP_NTZ(servicedate, 'YYYY-MM-DD"T"HH24:MI:SS"Z"')       AS service_date,
        status1                    AS status_primary,
        statusp                    AS status_patient,
        TRY_TO_NUMBER(outstanding1, 12, 2)                                    AS outstanding_primary,
        TRY_TO_NUMBER(outstandingp, 12, 2)                                    AS outstanding_patient,
        TRY_TO_TIMESTAMP_NTZ(source_updated_at, 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS source_updated_at,
        file_name                  AS source_file
    FROM CLAIMS_DW.RAW.CLAIMS_STREAM                      -- <<< the stream, not the table
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY id
        ORDER BY source_updated_at DESC, file_name DESC, row_number DESC) = 1
) s
ON t.claim_id = s.claim_id
WHEN MATCHED AND s.source_updated_at > t.source_updated_at THEN UPDATE SET
    patient_id = s.patient_id, provider_id = s.provider_id,
    primary_insurance_id = s.primary_insurance_id, appointment_id = s.appointment_id,
    diagnosis1 = s.diagnosis1, service_date = s.service_date,
    status_primary = s.status_primary, status_patient = s.status_patient,
    outstanding_primary = s.outstanding_primary, outstanding_patient = s.outstanding_patient,
    source_updated_at = s.source_updated_at, source_file = s.source_file,
    clean_updated_at = CURRENT_TIMESTAMP()
WHEN NOT MATCHED THEN INSERT (
    claim_id, patient_id, provider_id, primary_insurance_id, appointment_id, diagnosis1,
    service_date, status_primary, status_patient, outstanding_primary, outstanding_patient,
    source_updated_at, source_file, clean_updated_at)
VALUES (
    s.claim_id, s.patient_id, s.provider_id, s.primary_insurance_id, s.appointment_id, s.diagnosis1,
    s.service_date, s.status_primary, s.status_patient, s.outstanding_primary, s.outstanding_patient,
    s.source_updated_at, s.source_file, CURRENT_TIMESTAMP());

CREATE OR REPLACE TASK CLAIMS_DW.CLEAN.MERGE_CLAIMS_TRANSACTIONS
  WAREHOUSE = CLAIMS_WH
  SCHEDULE  = '5 MINUTE'
  WHEN SYSTEM$STREAM_HAS_DATA('CLAIMS_DW.RAW.CLAIMS_TRANSACTIONS_STREAM')
AS
MERGE INTO CLAIMS_DW.CLEAN.CLAIMS_TRANSACTIONS t
USING (
    SELECT
        id              AS transaction_id,
        claimid         AS claim_id,
        patientid       AS patient_id,
        type,
        TRY_TO_NUMBER(amount, 12, 2)       AS amount,
        TRY_TO_NUMBER(payments, 12, 2)     AS payments,
        TRY_TO_NUMBER(adjustments, 12, 2)  AS adjustments,
        TRY_TO_NUMBER(transfers, 12, 2)    AS transfers,
        TRY_TO_NUMBER(outstanding, 12, 2)  AS outstanding,
        procedurecode   AS procedure_code,
        TRY_TO_TIMESTAMP_NTZ(fromdate, 'YYYY-MM-DD"T"HH24:MI:SS"Z"')          AS from_date,
        TRY_TO_TIMESTAMP_NTZ(source_updated_at, 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS source_updated_at,
        file_name       AS source_file
    FROM CLAIMS_DW.RAW.CLAIMS_TRANSACTIONS_STREAM         -- <<< the stream, not the table
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY id
        ORDER BY source_updated_at DESC, file_name DESC, row_number DESC) = 1
) s
ON t.transaction_id = s.transaction_id
WHEN MATCHED AND s.source_updated_at > t.source_updated_at THEN UPDATE SET
    claim_id = s.claim_id, patient_id = s.patient_id, type = s.type,
    amount = s.amount, payments = s.payments, adjustments = s.adjustments,
    transfers = s.transfers, outstanding = s.outstanding,
    procedure_code = s.procedure_code, from_date = s.from_date,
    source_updated_at = s.source_updated_at, source_file = s.source_file,
    clean_updated_at = CURRENT_TIMESTAMP()
WHEN NOT MATCHED THEN INSERT (
    transaction_id, claim_id, patient_id, type, amount, payments, adjustments,
    transfers, outstanding, procedure_code, from_date,
    source_updated_at, source_file, clean_updated_at)
VALUES (
    s.transaction_id, s.claim_id, s.patient_id, s.type, s.amount, s.payments, s.adjustments,
    s.transfers, s.outstanding, s.procedure_code, s.from_date,
    s.source_updated_at, s.source_file, CURRENT_TIMESTAMP());

    -- Resend the 4 Jan claims file (it contains a stale old version of a corrected claim)
COPY INTO CLAIMS_DW.RAW.CLAIMS (
Id,PATIENTID,PROVIDERID,PRIMARYPATIENTINSURANCEID,SECONDARYPATIENTINSURANCEID,DEPARTMENTID,PATIENTDEPARTMENTID,DIAGNOSIS1,DIAGNOSIS2,DIAGNOSIS3,DIAGNOSIS4,DIAGNOSIS5,DIAGNOSIS6,DIAGNOSIS7,DIAGNOSIS8,REFERRINGPROVIDERID,APPOINTMENTID,CURRENTILLNESSDATE,SERVICEDATE,SUPERVISINGPROVIDERID,STATUS1,STATUS2,STATUSP,OUTSTANDING1,OUTSTANDING2,OUTSTANDINGP,LASTBILLEDDATE1,LASTBILLEDDATE2,LASTBILLEDDATEP,HEALTHCARECLAIMTYPEID1,HEALTHCARECLAIMTYPEID2,SOURCE_UPDATED_AT,
    FILE_NAME, ROW_NUMBER
)
FROM (
    SELECT $1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11,
           $12, $13, $14, $15, $16, $17, $18, $19, $20, $21, $22, $23, $24, $25, $26, $27, $28, $29, $30, $31, $32,
           METADATA$FILENAME, METADATA$FILE_ROW_NUMBER
    FROM @CLAIMS_DW.RAW.LANDING
)
FILES = ('claims_2027-01-04.csv')
FORCE = TRUE
FILE_FORMAT = (FORMAT_NAME = 'CLAIMS_DW.RAW.CSV_FF')
ON_ERROR = ABORT_STATEMENT;
-- expect: 1 file, 122 rows

-- Resend the 4 Jan transactions file
COPY INTO CLAIMS_DW.RAW.CLAIMS_TRANSACTIONS (
ID,CLAIMID,CHARGEID,PATIENTID,TYPE,AMOUNT,METHOD,FROMDATE,TODATE,PLACEOFSERVICE,PROCEDURECODE,MODIFIER1,MODIFIER2,DIAGNOSISREF1,DIAGNOSISREF2,DIAGNOSISREF3,DIAGNOSISREF4,UNITS,DEPARTMENTID,NOTES,UNITAMOUNT,TRANSFEROUTID,TRANSFERTYPE,PAYMENTS,ADJUSTMENTS,TRANSFERS,OUTSTANDING,APPOINTMENTID,LINENOTE,PATIENTINSURANCEID,FEESCHEDULEID,PROVIDERID,SUPERVISINGPROVIDERID,SOURCE_UPDATED_AT,
    FILE_NAME, ROW_NUMBER
)
FROM (
    SELECT $1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11,
           $12, $13, $14, $15, $16, $17, $18, $19, $20, $21, $22, $23, $24, $25, $26, $27, $28, $29, $30, $31, $32, $33, $34,
           METADATA$FILENAME, METADATA$FILE_ROW_NUMBER
    FROM @CLAIMS_DW.RAW.LANDING
)
FILES = ('claims_transactions_2027-01-04.csv')
FORCE = TRUE
FILE_FORMAT = (FORMAT_NAME = 'CLAIMS_DW.RAW.CSV_FF')
ON_ERROR = ABORT_STATEMENT;
-- expect: 1 file, 1293 rows

SELECT COUNT(*) FROM CLAIMS_DW.RAW.CLAIMS_STREAM;                 -- 122
SELECT COUNT(*) FROM CLAIMS_DW.RAW.CLAIMS_TRANSACTIONS_STREAM;    -- 1293

EXECUTE TASK CLAIMS_DW.CLEAN.MERGE_CLAIMS;
EXECUTE TASK CLAIMS_DW.CLEAN.MERGE_CLAIMS_TRANSACTIONS;

-- wait ~20 seconds
SELECT name, state, error_message, scheduled_time
FROM TABLE(CLAIMS_DW.INFORMATION_SCHEMA.TASK_HISTORY())
ORDER BY scheduled_time DESC LIMIT 4;                              -- both SUCCEEDED

SELECT COUNT(*) FROM CLAIMS_DW.RAW.CLAIMS_STREAM;                 -- 0
SELECT COUNT(*) FROM CLAIMS_DW.RAW.CLAIMS_TRANSACTIONS_STREAM;    -- 0

SELECT amount, source_updated_at, source_file FROM CLAIMS_DW.CLEAN.CLAIMS_TRANSACTIONS
WHERE transaction_id = '778ef2e9-e2d9-c598-8e11-df9c02ef6320';     -- still 27.75, file 2027-01-01

SELECT COUNT(*) FROM CLAIMS_DW.CLEAN.CLAIMS;                       -- still 11572
SELECT COUNT(*) FROM CLAIMS_DW.CLEAN.CLAIMS_TRANSACTIONS;          -- still 133264

-- 8a. In the full rebuild but missing or different in CLEAN
WITH expected AS (
    SELECT id AS claim_id,
           status1 AS status_primary,
           TRY_TO_TIMESTAMP_NTZ(source_updated_at, 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS source_updated_at
    FROM CLAIMS_DW.RAW.CLAIMS
    QUALIFY ROW_NUMBER() OVER (PARTITION BY id ORDER BY source_updated_at DESC) = 1
)
SELECT * FROM expected
MINUS
SELECT claim_id, status_primary, source_updated_at FROM CLAIMS_DW.CLEAN.CLAIMS;
-- result: 0 rows

-- 8b. In CLEAN but not in the full rebuild (an extra or wrong row)
WITH expected AS (
    SELECT id AS claim_id,
           status1 AS status_primary,
           TRY_TO_TIMESTAMP_NTZ(source_updated_at, 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS source_updated_at
    FROM CLAIMS_DW.RAW.CLAIMS
    QUALIFY ROW_NUMBER() OVER (PARTITION BY id ORDER BY source_updated_at DESC) = 1
)
SELECT claim_id, status_primary, source_updated_at FROM CLAIMS_DW.CLEAN.CLAIMS
MINUS
SELECT * FROM expected;
-- result: 0 rows

-- 8c. Rebuild minus CLEAN
WITH expected AS (
    SELECT id AS transaction_id,
           TRY_TO_NUMBER(amount, 12, 2) AS amount,
           TRY_TO_TIMESTAMP_NTZ(source_updated_at, 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS source_updated_at
    FROM CLAIMS_DW.RAW.CLAIMS_TRANSACTIONS
    QUALIFY ROW_NUMBER() OVER (PARTITION BY id ORDER BY source_updated_at DESC) = 1
)
SELECT * FROM expected
MINUS
SELECT transaction_id, amount, source_updated_at FROM CLAIMS_DW.CLEAN.CLAIMS_TRANSACTIONS;
-- result: 0 rows

-- 8d. CLEAN minus rebuild
WITH expected AS (
    SELECT id AS transaction_id,
           TRY_TO_NUMBER(amount, 12, 2) AS amount,
           TRY_TO_TIMESTAMP_NTZ(source_updated_at, 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS source_updated_at
    FROM CLAIMS_DW.RAW.CLAIMS_TRANSACTIONS
    QUALIFY ROW_NUMBER() OVER (PARTITION BY id ORDER BY source_updated_at DESC) = 1
)
SELECT transaction_id, amount, source_updated_at FROM CLAIMS_DW.CLEAN.CLAIMS_TRANSACTIONS
MINUS
SELECT * FROM expected;
-- result: 0 rows

-- Leave the tasks off when not testing (new tasks start suspended; this makes it explicit)
ALTER TASK CLAIMS_DW.CLEAN.MERGE_CLAIMS SUSPEND;
ALTER TASK CLAIMS_DW.CLEAN.MERGE_CLAIMS_TRANSACTIONS SUSPEND;
