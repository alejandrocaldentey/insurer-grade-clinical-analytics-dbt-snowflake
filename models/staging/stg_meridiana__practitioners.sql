select
    cast(practitioner_id as {{ dbt.type_string() }}) as practitioner_id,
    cast(speciality_code as {{ dbt.type_string() }}) as speciality_code,
    cast(center_code as {{ dbt.type_string() }})     as center_code
from {{ raw_relation('practitioners') }}
