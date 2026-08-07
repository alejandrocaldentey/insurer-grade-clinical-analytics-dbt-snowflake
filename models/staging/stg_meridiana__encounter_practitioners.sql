select
    cast(encounter_id as {{ dbt.type_string() }})       as encounter_id,
    cast(practitioner_id as {{ dbt.type_string() }})    as practitioner_id,
    lower(practitioner_role)                            as practitioner_role
from {{ raw_relation('encounter_practitioners') }}
