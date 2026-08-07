{#
    Type 2 patient dimension.

    History is derived from the transfer change log the EHR already emits, not
    from `dbt snapshot`. Rationale and discarded alternative are written up in
    docs/ARCHITECTURE.md (decision 3): a snapshot can only start recording
    history the day you first run it, and this contract needs the two and a half
    years of history that already exist in the source.
#}

with transfers as (

    select * from {{ ref('stg_meridiana__patient_transfers') }}

),

patients as (

    select * from {{ ref('stg_meridiana__patients') }}

),

versioned as (

    select
        t.patient_id,
        t.service_code,
        t.effective_from                                    as valid_from,
        lead(t.effective_from) over (
            partition by t.patient_id order by t.effective_from
        )                                                   as next_valid_from
    from transfers t

)

select
    {{ dbt_utils.generate_surrogate_key(['v.patient_id', 'v.valid_from']) }} as patient_sk,
    v.patient_id,
    v.service_code,
    p.birth_year,
    p.sex,
    p.center_code,
    v.valid_from,
    -- Cast back to date explicitly: `dateadd` returns a timestamp on some
    -- engines and a date on others, and a column whose *type* depends on the
    -- warehouse is not something an audited contract can carry.
    cast(
        coalesce(
            {{ dbt.dateadd('day', -1, 'v.next_valid_from') }},
            cast('9999-12-31' as date)
        ) as date
    )                                                       as valid_to,
    v.next_valid_from is null                               as is_current
from versioned v
inner join patients p on p.patient_id = v.patient_id
