{#-
  By default dbt writes a model with +schema: mart into "<target schema>_mart".
  This makes it write into MART exactly, so the schemas are STAGING and MART.
-#}
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- if custom_schema_name is none -%}
        {{ target.schema }}
    {%- else -%}
        {{ custom_schema_name | trim }}
    {%- endif -%}
{%- endmacro %}
