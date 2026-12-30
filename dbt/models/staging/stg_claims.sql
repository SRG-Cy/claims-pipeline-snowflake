select
    claim_id,
    patient_id,
    appointment_id          as encounter_id,
    service_date,
    status_primary,
    status_patient,
    outstanding_primary,
    outstanding_patient
from {{ source('clean', 'claims') }}
