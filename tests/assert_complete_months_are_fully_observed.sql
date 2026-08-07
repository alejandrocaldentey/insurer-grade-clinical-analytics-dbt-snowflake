-- `is_observation_complete` is what the insurer report filters on, so a month
-- wrongly flagged as complete would publish a readmission rate that is still
-- going to move. This recomputes the condition from the contract window and the
-- extract cut-off and fails if any flagged-complete month has not in fact had
-- the full follow-up window.
select
    discharge_month,
    service_code,
    last_discharge_day,
    fully_observed_through
from {{ ref('fct_readmissions_monthly') }}
where is_observation_complete
  and last_discharge_day > cast(
        {{ dbt.dateadd('day', -1 * var('readmission_window_days'),
                       "cast('" ~ var('extract_cutoff_date') ~ "' as date)") }} as date
      )
