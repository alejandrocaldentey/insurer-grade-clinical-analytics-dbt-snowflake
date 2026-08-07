select
    {{ dbt_utils.generate_surrogate_key(['practitioner_id']) }} as practitioner_sk,
    practitioner_id,
    speciality_code,
    center_code
from {{ ref('stg_meridiana__practitioners') }}
