-- What reports and analysts read. A SECURE view: an analyst can query it without any
-- access to dim_patient_base, and cannot see the view's SQL or get round the masking.
--
-- CURRENT_ROLE() is checked every time someone queries the view, so the same query
-- returns real values for an engineer and masked values for an analyst.
{{ config(materialized = 'view', secure = true) }}

{% set trusted = "('CLAIMS_ENGINEER', 'SYSADMIN', 'ACCOUNTADMIN')" %}

select
    patient_id,
    case when current_role() in {{ trusted }} then first_name else '***' end  as first_name,
    case when current_role() in {{ trusted }} then last_name  else '***' end  as last_name,
    case when current_role() in {{ trusted }} then birth_date
         else date_trunc('year', birth_date) end                              as birth_date,  -- analysts: 1 Jan of birth year
    death_date,
    gender,
    race,
    ethnicity,
    city,
    state,
    county
from {{ ref('dim_patient_base') }}
