-- fct_encounters collapses the care-team bridge with an aggregate that assumes
-- exactly one attending practitioner per encounter. If the source ever breaks
-- that rule the aggregate silently picks one and hides the rest, or produces a
-- null key, and the fact's grain stays correct so no generic test notices.
--
-- Driven from the encounters, left joined to the bridge, rather than from the
-- bridge alone. Two earlier shapes of this test were wrong in the same way: a
-- `where practitioner_role = 'attending'` filter drops a zero-attending
-- encounter before the grouping, and grouping the bridge drops an encounter
-- with no bridge rows at all. Both would assert "at most one" while the comment
-- above claims "exactly one".
with encounters as (

    select encounter_id from {{ ref('int_encounters__deduplicated') }}

),

care_team as (

    select * from {{ ref('stg_meridiana__encounter_practitioners') }}

)

select
    e.encounter_id,
    sum(case when ct.practitioner_role = 'attending' then 1 else 0 end) as attending_rows
from encounters e
left join care_team ct on ct.encounter_id = e.encounter_id
group by 1
having sum(case when ct.practitioner_role = 'attending' then 1 else 0 end) <> 1
