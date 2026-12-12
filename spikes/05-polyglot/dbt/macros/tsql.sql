{% macro tsql() %}
select * from polyglot_query('{{ caller() | replace("'", "''") }}', 'tsql')
{% endmacro %}
