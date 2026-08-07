{#
    Default dbt behaviour concatenates the target schema with the custom schema,
    which gives each developer their own `dbt_<name>_marts` and keeps two people
    from overwriting each other. That is the behaviour we want everywhere except
    production, where the consumers - the insurer report and the BI layer - need
    a stable, predictable schema name rather than one derived from whoever ran
    the job.

    So: `prod` uses the custom schema verbatim; every other target keeps the
    prefix. The `prod` target itself is declared in profiles.example.yml and
    needs credentials, so it is not exercised by CI.
#}
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- set default_schema = target.schema -%}
    {%- if custom_schema_name is none -%}
        {{ default_schema }}
    {%- elif target.name == 'prod' -%}
        {{ custom_schema_name | trim }}
    {%- else -%}
        {{ default_schema }}_{{ custom_schema_name | trim }}
    {%- endif -%}
{%- endmacro %}
