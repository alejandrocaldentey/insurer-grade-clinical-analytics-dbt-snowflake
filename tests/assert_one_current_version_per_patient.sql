-- A Type 2 dimension is only Type 2 if exactly one version per key is current.
select
    patient_id,
    count(*) as current_versions
from {{ ref('dim_patient') }}
where is_current
group by patient_id
having count(*) <> 1
