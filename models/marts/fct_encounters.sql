{#
    Encounter fact table: the activity the insurer is invoiced against and the
    base for every quality metric in the contract.

    Grain: one row per encounter (one hospital stay). The grain is contractual,
    not cosmetic, so nothing in this model is allowed to multiply rows. Two
    things are therefore resolved *before* they reach the final select:

      * Patient attributes come from the Type 2 dimension resolved as of the
        admission date. That join is one-to-one by construction: a patient's
        validity periods do not overlap, which is asserted in
        tests/assert_patient_versions_do_not_overlap.sql.

        Two different service keys come out of this, and confusing them is a
        contractual error rather than a modelling nicety:
          - `service_sk` is the service that **treated** the stay, taken from
            the episode. This is what the activity is invoiced under.
          - `assigned_service_sk` is the service the patient was **assigned to**
            on the admission date, resolved against the Type 2 dimension. This
            is what panel-level analysis attributes the readmission to, and it
            is the reason the dimension is Type 2 at all: resolving it against
            the current version would rewrite two and a half years of history
            every time a patient is transferred.
        They disagree on most encounters, which is the whole point of keeping
        both. Decision 3 in docs/ARCHITECTURE.md says which is which.

      * The care team is a bridge at (encounter, practitioner) grain. Joining it
        here would silently move the fact to encounter x practitioner grain, so
        it is collapsed to two encounter-level attributes in a CTE first. The
        per-practitioner analysis belongs in its own fact table
        (fct_encounter_care_team), per Decision 7 in docs/ARCHITECTURE.md.
#}

with encounters as (

    select * from {{ ref('int_encounters__readmission_flagged') }}

),

patient_versions as (

    select * from {{ ref('dim_patient') }}

),

care_team as (

    select * from {{ ref('stg_meridiana__encounter_practitioners') }}

),

care_team_by_encounter as (

    -- Collapses the bridge to encounter grain. The source rule is one attending
    -- practitioner per encounter, so `min` is a deterministic pick from a
    -- one-element set. A second attending would be a source defect that this
    -- aggregate would hide, so it is asserted explicitly in
    -- tests/assert_one_attending_practitioner_per_encounter.sql.
    select
        encounter_id,
        min(case when practitioner_role = 'attending' then practitioner_id end)
            as attending_practitioner_id,
        count(*) as practitioner_count
    from care_team
    group by 1

)

select
    {{ dbt_utils.generate_surrogate_key(['e.encounter_id']) }}               as encounter_sk,
    e.encounter_id,
    p.patient_sk,
    e.patient_id,
    {{ dbt_utils.generate_surrogate_key(['e.service_code']) }}               as service_sk,
    {{ dbt_utils.generate_surrogate_key(['p.service_code']) }}               as assigned_service_sk,
    {{ dbt_utils.generate_surrogate_key(['ct.attending_practitioner_id']) }} as attending_practitioner_sk,
    ct.practitioner_count                                                    as practitioner_count,
    e.center_code,
    e.admission_date,
    e.discharge_date,
    e.admission_type,
    e.discharge_disposition,
    e.length_of_stay_days,
    e.is_index_stay,
    e.is_readmitted_within_window,
    e.days_to_next_admission,
    e.source_file,
    e.extracted_at
from encounters e
left join patient_versions p
    on p.patient_id = e.patient_id
   and e.admission_date >= p.valid_from
   and e.admission_date <= p.valid_to
left join care_team_by_encounter ct
    on ct.encounter_id = e.encounter_id
