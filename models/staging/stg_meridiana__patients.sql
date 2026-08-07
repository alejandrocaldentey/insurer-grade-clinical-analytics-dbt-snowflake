with source as (

    select * from {{ raw_relation('patients') }}

)

select
    cast(patient_id as {{ dbt.type_string() }})       as patient_id,
    cast(birth_year as {{ dbt.type_int() }})          as birth_year,
    upper(sex)                                        as sex,
    cast(center_code as {{ dbt.type_string() }})      as center_code,
    cast(created_at as date)                          as registered_on,
    cast(_extracted_at as {{ dbt.type_timestamp() }}) as extracted_at
from source
