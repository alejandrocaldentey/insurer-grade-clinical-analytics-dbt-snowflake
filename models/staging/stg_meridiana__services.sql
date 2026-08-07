select
    cast(service_code as {{ dbt.type_string() }})  as service_code,
    cast(service_name as {{ dbt.type_string() }})  as service_name,
    cast(service_group as {{ dbt.type_string() }}) as service_group
from {{ raw_relation('services') }}
