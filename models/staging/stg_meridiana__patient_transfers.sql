with source as (

    select * from {{ raw_relation('patient_transfers') }}

)

select
    cast(transfer_id as {{ dbt.type_string() }})      as transfer_id,
    cast(patient_id as {{ dbt.type_string() }})       as patient_id,
    cast(service_code as {{ dbt.type_string() }})     as service_code,
    cast(effective_from as date)                      as effective_from,
    cast(_extracted_at as {{ dbt.type_timestamp() }}) as extracted_at
from source
