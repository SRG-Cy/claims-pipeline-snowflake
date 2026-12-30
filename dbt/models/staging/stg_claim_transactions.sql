select
    transaction_id,
    claim_id,
    type                    as transaction_type,
    amount,
    payments,
    adjustments,
    transfers,
    outstanding,
    from_date
from {{ source('clean', 'claims_transactions') }}
