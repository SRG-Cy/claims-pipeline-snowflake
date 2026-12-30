-- One row per patient, with real names and birth dates. SSN, passport and address are
-- left out on purpose: the mart only carries what reports need.
--
-- Only engineers may read this table. Analysts read dim_patient, a secure view over it
-- that masks names and birth dates (Task 6). This account is on Snowflake Standard
-- edition, which has no masking policies, so the masking lives in that view instead.
{{ config(grants = {'select': ['CLAIMS_ENGINEER']}) }}

select * from {{ ref('stg_patients') }}
