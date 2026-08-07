with source as (

    select * from {{ raw_relation('encounters') }}

),

renamed as (

    select
        cast(encounter_id as {{ dbt.type_string() }})            as encounter_id,
        cast(patient_id as {{ dbt.type_string() }})              as patient_id,
        cast(center_code as {{ dbt.type_string() }})             as center_code,
        cast(service_code as {{ dbt.type_string() }})            as service_code,
        cast(admission_ts as {{ dbt.type_timestamp() }})         as admitted_at,
        cast(discharge_ts as {{ dbt.type_timestamp() }})         as discharged_at,
        lower(admission_type)                                    as admission_type,
        lower(discharge_disposition)                             as discharge_disposition,

        -- lineage, kept from the raw layer on purpose: it is what lets us
        -- explain why a number changed between two runs.
        cast(_source_file as {{ dbt.type_string() }})            as source_file,
        cast(_extracted_at as {{ dbt.type_timestamp() }})        as extracted_at

    from source

)

select
    *,
    cast(admitted_at as date)                                    as admission_date,
    cast(discharged_at as date)                                  as discharge_date,
    {{ dbt.datediff('admitted_at', 'discharged_at', 'day') }}    as length_of_stay_days
    -- Deliberately no `is_planned_admission` here. Whether an admission counts
    -- as planned is half of the contractual readmission definition, and that
    -- definition has exactly one physical location in this project
    -- (int_encounters__readmission_flagged). A convenience flag in staging
    -- would be a second place to express it - see decision 5.
from renamed
