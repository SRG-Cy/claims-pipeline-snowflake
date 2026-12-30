select
    id          as payer_id,
    name        as payer_name,
    ownership
from {{ source('raw', 'payers') }}
