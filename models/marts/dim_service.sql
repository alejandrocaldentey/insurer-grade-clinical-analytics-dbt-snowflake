select
    {{ dbt_utils.generate_surrogate_key(['service_code']) }} as service_sk,
    service_code,
    service_name,
    service_group
from {{ ref('stg_meridiana__services') }}
