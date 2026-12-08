-- Run as a single migration. The old daily RPC and table policies stay in place.
create schema scancontrol_weekly_private;
revoke all on schema scancontrol_weekly_private from public, anon;
grant usage on schema scancontrol_weekly_private to authenticated;

-- Apply the same access check as the scan_activity and stores policies, once
-- per store, before reading any activity. This schema is outside the Data API.
create function scancontrol_weekly_private.activity_counts(week_start date)
returns table (
  store_id uuid, scans bigint, incidents bigint, price_errors bigint,
  mislabeled bigint, without_label bigint, smaller_size_not_displayed bigint
)
language sql
stable
security definer
set search_path = ''
as $function$
  with allowed_stores as materialized (
    select s.id
    from public.stores s
    where (select auth.uid()) is not null
      and s.is_active
      and public.current_user_can_access_store(s.id)
  )
  select s.id, counts.*
  from allowed_stores s
  cross join lateral (
    select
      count(*) filter (where a.event_type = 'SCAN'),
      count(*) filter (
        where a.event_type = 'SIZE_NOT_DISPLAYED' or a.observation not in ('', 'SIN INCIDENCIAS')
      ),
      count(*) filter (where a.observation = 'PRECIO ERRÓNEO'),
      count(*) filter (where a.observation = 'MAL ETIQUETADO'),
      count(*) filter (where a.observation = 'SIN ETIQUETA'),
      count(*) filter (
        where a.event_type = 'SIZE_NOT_DISPLAYED' or a.observation = 'TALLA MENOR NO EXHIBIDA'
      )
    from public.scan_activity a
    where a.store_id = s.id
      -- Use the same fixed UTC-04 week boundaries as caracasWeekRange.
      and a.created_at >= (week_start::timestamp + interval '4 hours') at time zone 'UTC'
      and a.created_at < ((week_start + 7)::timestamp + interval '4 hours') at time zone 'UTC'
  ) counts
  where week_start is not null
$function$;

revoke all on function scancontrol_weekly_private.activity_counts(date) from public, anon, service_role;
grant execute on function scancontrol_weekly_private.activity_counts(date) to authenticated;

create function public.weekly_activity_counts(week_start date)
returns table (
  store_id uuid, scans bigint, incidents bigint, price_errors bigint,
  mislabeled bigint, without_label bigint, smaller_size_not_displayed bigint
)
language sql
stable
security invoker
set search_path = ''
as $function$
  select * from scancontrol_weekly_private.activity_counts(week_start)
$function$;

revoke all on function public.weekly_activity_counts(date) from public, anon, service_role;
grant execute on function public.weekly_activity_counts(date) to authenticated;
