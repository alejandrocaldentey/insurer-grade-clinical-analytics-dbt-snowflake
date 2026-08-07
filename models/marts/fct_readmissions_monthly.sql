{#
    The table the insurer report is built from.

    Grain: one row per (discharge month, clinical service). The readmission rate
    is the contractual quality metric: unplanned readmissions within
    `readmission_window_days` divided by index stays discharged in the period.
    The window is a project variable rather than a literal, so a contract
    amendment is a one-line change and not a search across the codebase.

    Right-censoring
    ---------------
    The metric needs `readmission_window_days` of follow-up after each
    discharge. A month whose last day sits closer to the extract cut-off than
    that window has not been fully observed: the numerator can still grow, the
    denominator cannot, so the rate is biased downwards and creeps up on later
    runs. That is precisely the complaint this engagement was hired to fix - a
    closed month whose number moved after it had been sent.

    Two ways out: drop the incomplete month, or publish it flagged. This model
    publishes it flagged (`is_observation_complete`), because a month that
    silently disappears from a report reads as "no activity", whereas a month
    marked provisional reads as provisional. See Decision 8 in
    docs/ARCHITECTURE.md.

    Consumers that need a stable series filter on `is_observation_complete`;
    the insurer exposure documents that it does.
#}

with encounters as (

    select * from {{ ref('fct_encounters') }}
    where is_index_stay

),

services as (

    select * from {{ ref('dim_service') }}

),

monthly as (

    select
        {{ dbt.date_trunc('month', 'discharge_date') }}          as discharge_month,
        service_sk,
        count(*)                                                as index_stays,
        sum(case when is_readmitted_within_window then 1 else 0 end) as readmissions_within_window,
        avg(length_of_stay_days)                                as avg_length_of_stay_days
    from encounters
    where discharge_date <= cast('{{ var("extract_cutoff_date") }}' as date)
    group by 1, 2

),

observation as (

    select
        m.*,
        -- Latest discharge the month can possibly contain.
        cast(
            {{ dbt.dateadd('day', -1, dbt.dateadd('month', 1, 'm.discharge_month')) }} as date
        ) as last_discharge_day,
        -- Latest discharge date that has already had the full follow-up window
        -- before the extract was cut.
        cast(
            {{ dbt.dateadd('day', -1 * var('readmission_window_days'),
                           "cast('" ~ var('extract_cutoff_date') ~ "' as date)") }} as date
        ) as fully_observed_through
    from monthly m

)

select
    {{ dbt_utils.generate_surrogate_key(['o.discharge_month', 'o.service_sk']) }} as readmission_month_sk,
    cast(o.discharge_month as date)                             as discharge_month,
    o.service_sk,
    s.service_code,
    s.service_name,
    s.service_group,
    o.index_stays,
    o.readmissions_within_window,
    round(
        100.0 * o.readmissions_within_window / nullif(o.index_stays, 0), 2
    )                                                           as readmission_rate_pct,
    round(o.avg_length_of_stay_days, 2)                         as avg_length_of_stay_days,
    o.last_discharge_day,
    o.fully_observed_through,
    o.last_discharge_day <= o.fully_observed_through            as is_observation_complete
from observation o
inner join services s on s.service_sk = o.service_sk
