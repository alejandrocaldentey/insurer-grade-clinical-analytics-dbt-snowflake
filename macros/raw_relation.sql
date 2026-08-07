{#
    Single switch between the two shapes of the raw layer.

    - In Snowflake the raw layer is landed by Airbyte and declared as a dbt
      `source`, which is what gives us freshness checks and source-level lineage.
    - In CI (and for anyone cloning the repo) there is no Snowflake account, so
      the exact same tables are loaded from `seeds/` and referenced with `ref`.

    Staging models call this macro instead of `source()` / `ref()` directly, so
    the switch lives in one place and the rest of the project never knows which
    mode it is running in.
#}
{% macro raw_relation(table_name) %}
    {%- if var('use_seeds_as_raw', false) -%}
        {{ ref('raw_' ~ table_name) }}
    {%- else -%}
        {{ source('meridiana_raw', table_name) }}
    {%- endif -%}
{% endmacro %}
