-- The total charge in fct_claim must equal the total charge in CLEAN.
-- A dbt test fails if its query returns any rows, so this returns one row
-- only when the two totals differ (and shows both, to help find the gap).

with mart as (
    select sum(total_charge) as total_charge
    from {{ ref('fct_claim') }}
),

clean as (
    select sum(amount) as total_charge
    from {{ source('clean', 'claims_transactions') }}
    where type = 'CHARGE'
)

select
    mart.total_charge  as mart_total,
    clean.total_charge as clean_total,
    mart.total_charge - clean.total_charge as difference
from mart
cross join clean
where mart.total_charge <> clean.total_charge
