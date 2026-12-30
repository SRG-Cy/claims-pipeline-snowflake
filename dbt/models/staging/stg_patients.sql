-- RAW is all STRING: this is where patient columns get real types and clear names.
select
    id                                  as patient_id,
    first                               as first_name,
    last                                as last_name,
    try_to_date(birthdate, 'YYYY-MM-DD')  as birth_date,
    try_to_date(deathdate, 'YYYY-MM-DD')  as death_date,
    gender,
    race,
    ethnicity,
    city,
    state,
    county
from {{ source('raw', 'patients') }}
