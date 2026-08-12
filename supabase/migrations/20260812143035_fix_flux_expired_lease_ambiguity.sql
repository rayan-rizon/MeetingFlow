-- Output columns of start_flux_usage_lease are also PL/pgSQL variables. Fully
-- qualify the expired-lease assignments so a stale stream can be retired and
-- renewed instead of surfacing as an opaque WebSocket gateway failure.
do $migration$
declare
    v_definition text;
begin
    select pg_get_functiondef(
        'public.start_flux_usage_lease(uuid,text,integer,text)'::regprocedure
    ) into v_definition;

    v_definition := replace(
        v_definition,
        'billed_seconds = reserved_seconds,',
        'billed_seconds = v_existing.reserved_seconds,'
    );
    v_definition := replace(
        v_definition,
        'billed_credits = reserved_credits,',
        'billed_credits = v_existing.reserved_credits,'
    );

    execute v_definition;
end;
$migration$;
