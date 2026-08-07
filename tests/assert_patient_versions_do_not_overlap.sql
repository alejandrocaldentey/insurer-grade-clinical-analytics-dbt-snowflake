-- Validity periods of the same patient must not overlap, or an as-of join
-- silently multiplies rows in the fact table.
with versions as (
    select
        patient_id,
        valid_from,
        valid_to,
        lead(valid_from) over (partition by patient_id order by valid_from) as next_valid_from
    from {{ ref('dim_patient') }}
)
select *
from versions
where next_valid_from is not null
  and next_valid_from <= valid_to
