{{ config(materialized='table') }}

with spine as (

    {{ dbt_utils.date_spine(
        datepart="day",
        start_date="cast('2024-01-01' as date)",
        end_date="cast('2027-01-01' as date)"
    ) }}

)

select
    cast(date_day as date)                                as date_day,
    -- Cast for the same reason as dim_patient.valid_to: `date_trunc` returns a
    -- timestamp on DuckDB and a date on Snowflake.
    cast({{ dbt.date_trunc('month', 'date_day') }} as date)  as month_start_date,
    extract(year from date_day)                           as calendar_year,
    extract(month from date_day)                          as calendar_month,
    extract(quarter from date_day)                        as calendar_quarter
from spine
