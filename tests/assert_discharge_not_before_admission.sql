-- A stay cannot end before, or at the same instant as, it starts.
-- Compared on the timestamps rather than on the date casts: two events on the
-- same calendar day in the wrong order are still an impossible stay, and the
-- date comparison would call them equal and pass.
select
    encounter_id,
    admitted_at,
    discharged_at
from {{ ref('int_encounters__deduplicated') }}
where discharged_at <= admitted_at
