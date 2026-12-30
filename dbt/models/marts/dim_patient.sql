-- One row per patient. Names and birth date stay here so Task 6 can mask them.
select * from {{ ref('stg_patients') }}
