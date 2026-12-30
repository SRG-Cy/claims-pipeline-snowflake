-- A claim's appointment_id is its encounter. The encounter says which payer covered it,
-- for every claim (uninsured patients have the payer NO_INSURANCE).
select
    id                                                              as encounter_id,
    patient                                                         as patient_id,
    payer                                                           as payer_id,
    encounterclass                                                  as encounter_class,
    description                                                     as encounter_description,
    try_to_timestamp_ntz("START", 'YYYY-MM-DD"T"HH24:MI:SS"Z"')     as encounter_start,
    try_to_number(total_claim_cost, 14, 2)                          as total_claim_cost
from {{ source('raw', 'encounters') }}
