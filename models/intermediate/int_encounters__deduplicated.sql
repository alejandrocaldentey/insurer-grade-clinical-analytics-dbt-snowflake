{#
    The raw layer re-delivers rows when the extraction job retries. Keeping the
    last delivery per business key is the rule the clinical data owner signed
    off on: a re-delivery corrects the previous one, it does not add activity.

    `qualify` is used instead of a ranked subquery with `select * exclude (...)`:
    `exclude` is not portable (Databricks spells it `except`), and portability is
    a stated property of this project, not an accident.
#}

select *
from {{ ref('stg_meridiana__encounters') }}
qualify row_number() over (
    partition by encounter_id
    order by extracted_at desc, source_file desc
) = 1
