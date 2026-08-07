{#
    Applies the readmission definition agreed with the insurer (Annex II of the
    contract), modelled on the CMS Hospital Readmissions Reduction Program:

      * index stay  : any completed stay whose discharge disposition is not
                      "deceased" (a patient who dies cannot be readmitted).
      * readmission : the patient's next admission starts within
                      `readmission_window_days` days of that discharge AND is
                      unplanned. Scheduled returns (chemotherapy cycles, staged
                      surgery) are explicitly excluded, exactly as CMS does.

    Both halves of that definition live here, in one model, so that "what counts
    as a readmission" has a single physical location in the codebase.
#}

with encounters as (

    select * from {{ ref('int_encounters__deduplicated') }}

),

with_next_admission as (

    select
        *,
        lead(admitted_at) over (
            partition by patient_id order by admitted_at
        ) as next_admitted_at,
        lead(admission_type) over (
            partition by patient_id order by admitted_at
        ) as next_admission_type
    from encounters

),

flagged as (

    select
        *,
        discharge_disposition <> 'deceased'          as is_index_stay,
        case
            when next_admitted_at is null then null
            else {{ dbt.datediff('discharged_at', 'next_admitted_at', 'day') }}
        end                                          as days_to_next_admission
    from with_next_admission

)

select
    *,
    coalesce(
        is_index_stay
        and next_admission_type = 'emergency'
        and days_to_next_admission is not null
        and days_to_next_admission >= 0
        and days_to_next_admission <= {{ var('readmission_window_days') }},
        false
    ) as is_readmitted_within_window
from flagged
