-- One row per calendar day, 1920 to 2027: covers every service date in the data.
with days as (
    select dateadd(day, row_number() over (order by seq4()) - 1, '1920-01-01'::date) as date_day
    from table(generator(rowcount => 40000))
)
select
    date_day,
    year(date_day)                      as year,
    quarter(date_day)                   as quarter,
    month(date_day)                     as month,
    monthname(date_day)                 as month_name,
    to_char(date_day, 'YYYY-MM')        as year_month,
    dayname(date_day)                   as day_name
from days
where date_day <= '2027-12-31'::date
