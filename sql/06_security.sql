USE ROLE USERADMIN;
CREATE ROLE IF NOT EXISTS CLAIMS_ENGINEER;
CREATE ROLE IF NOT EXISTS CLAIMS_ANALYST;

USE ROLE SECURITYADMIN;
GRANT ROLE CLAIMS_ANALYST  TO ROLE CLAIMS_ENGINEER;   -- engineers can do everything analysts can
GRANT ROLE CLAIMS_ENGINEER TO ROLE SYSADMIN;          -- best practice: custom roles roll up to SYSADMIN
GRANT ROLE CLAIMS_ENGINEER TO USER "sreeragp214";       -- so you can test both
GRANT ROLE CLAIMS_ANALYST  TO USER "sreeragp214";

USE ROLE SECURITYADMIN;

-- both roles need to run queries and see the database
GRANT USAGE ON WAREHOUSE CLAIMS_WH  TO ROLE CLAIMS_ANALYST;
GRANT USAGE ON DATABASE  CLAIMS_DW  TO ROLE CLAIMS_ANALYST;
GRANT USAGE ON SCHEMA CLAIMS_DW.MART TO ROLE CLAIMS_ANALYST;
-- (SELECT on the MART tables comes from dbt's grants, step 5)

-- engineers also read RAW and CLEAN
GRANT USAGE  ON SCHEMA CLAIMS_DW.RAW   TO ROLE CLAIMS_ENGINEER;
GRANT USAGE  ON SCHEMA CLAIMS_DW.CLEAN TO ROLE CLAIMS_ENGINEER;
GRANT SELECT ON ALL TABLES IN SCHEMA CLAIMS_DW.RAW   TO ROLE CLAIMS_ENGINEER;
GRANT SELECT ON ALL TABLES IN SCHEMA CLAIMS_DW.CLEAN TO ROLE CLAIMS_ENGINEER;

USE ROLE ACCOUNTADMIN;
-- Masking policies failed here: "Unsupported feature 'MASKING POLICY'". This trial is Standard
-- edition, and masking policies need Enterprise. Masking moved into dbt instead: dim_patient is a
-- secure view over the engineer-only table dim_patient_base (see dbt/models/marts).
GRANT APPLY MASKING POLICY ON ACCOUNT TO ROLE SYSADMIN;   -- left over from the policy attempt; harmless

USE ROLE SYSADMIN;
DROP SCHEMA IF EXISTS CLAIMS_DW.GOVERNANCE;

USE SECONDARY ROLES NONE;

USE ROLE CLAIMS_ANALYST;
USE WAREHOUSE CLAIMS_WH;
SELECT patient_id, first_name, last_name, birth_date FROM CLAIMS_DW.MART.DIM_PATIENT LIMIT 5;
-- result: names masked as ***, birth dates as YYYY-01-01

SELECT * FROM CLAIMS_DW.MART.DIM_PATIENT_BASE LIMIT 1;
-- expect: ERROR, not authorized (analysts can't get round the view)

SELECT * FROM CLAIMS_DW.CLEAN.CLAIMS LIMIT 1;
-- expect: ERROR, not authorized

USE ROLE CLAIMS_ENGINEER;
SELECT patient_id, first_name, last_name, birth_date FROM CLAIMS_DW.MART.DIM_PATIENT LIMIT 5;
-- expect: real names and dates

USE SECONDARY ROLES ALL;
USE ROLE SYSADMIN;

