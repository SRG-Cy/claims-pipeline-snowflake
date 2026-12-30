-- Grain: one row per claim. Money comes from the claim's transaction lines.
with lines as (
    select
        claim_id,
        count(*)                                                      as line_count,
        sum(iff(transaction_type = 'CHARGE',  amount,   0))           as total_charge,
        sum(iff(transaction_type = 'PAYMENT', payments, 0))           as total_paid
    from {{ ref('stg_claim_transactions') }}
    group by claim_id
)
select
    c.claim_id,
    c.patient_id,
    e.payer_id,
    c.encounter_id,
    c.service_date::date                as service_date,
    e.encounter_class,
    c.status_primary,
    coalesce(l.line_count, 0)           as line_count,
    coalesce(l.total_charge, 0)         as total_charge,
    coalesce(l.total_paid, 0)           as total_paid,
    c.outstanding_primary,
    c.outstanding_patient
from {{ ref('stg_claims') }} c
left join lines l                         on l.claim_id = c.claim_id
left join {{ ref('stg_encounters') }} e   on e.encounter_id = c.encounter_id
