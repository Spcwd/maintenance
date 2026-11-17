create or replace function public.resequence_maintenance_requests(
  p_target_id text default null
)
returns text
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  target_stage_id text;
  target_request_id text;
begin
  lock table public.maintenance_requests in exclusive mode;

  create temporary table _maintenance_request_order
  on commit drop
  as
  select
    id as original_id,
    '__mr_stage_' || gen_random_uuid()::text as staged_id,
    row_number() over (
      order by coalesce(requested_at, date::timestamptz), created_at nulls first, id
    ) as sequence_number
  from public.maintenance_requests;

  select staged_id
  into target_stage_id
  from pg_temp._maintenance_request_order
  where original_id = p_target_id;

  update public.maintenance_requests as request
  set id = ordering.staged_id
  from pg_temp._maintenance_request_order as ordering
  where request.id = ordering.original_id;

  update public.maintenance_requests as request
  set id = 'MR-' || case
    when ordering.sequence_number < 10000
      then lpad(ordering.sequence_number::text, 4, '0')
    else ordering.sequence_number::text
  end
  from pg_temp._maintenance_request_order as ordering
  where request.id = ordering.staged_id;

  if target_stage_id is not null then
    select id
    into target_request_id
    from public.maintenance_requests
    where id = (
      select 'MR-' || case
        when sequence_number < 10000
          then lpad(sequence_number::text, 4, '0')
        else sequence_number::text
      end
      from pg_temp._maintenance_request_order
      where staged_id = target_stage_id
    );
  end if;

  return target_request_id;
end;
$$;

create or replace function public.save_maintenance_request(
  p_request jsonb,
  p_existing_id text default null
)
returns text
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  target_id text;
begin
  if auth.uid() is null then
    raise exception 'Authentication is required';
  end if;

  lock table public.maintenance_requests in exclusive mode;

  if p_existing_id is null then
    target_id := '__mr_new_' || gen_random_uuid()::text;
    insert into public.maintenance_requests (
      id, date, requested_at, addressed_to, requester_name, designation,
      location, type, priority, subject, details, reason, status,
      completed_at, addressed_title, acknowledged_by, acknowledged_title
    )
    values (
      target_id,
      (p_request ->> 'date')::date,
      (p_request ->> 'requested_at')::timestamptz,
      p_request ->> 'addressed_to',
      p_request ->> 'requester_name',
      p_request ->> 'designation',
      p_request ->> 'location',
      p_request ->> 'type',
      p_request ->> 'priority',
      p_request ->> 'subject',
      p_request ->> 'details',
      coalesce(p_request ->> 'reason', ''),
      p_request ->> 'status',
      nullif(p_request ->> 'completed_at', '')::timestamptz,
      coalesce(p_request ->> 'addressed_title', 'Dept. Manager'),
      coalesce(p_request ->> 'acknowledged_by', ''),
      coalesce(p_request ->> 'acknowledged_title', '')
    );
  else
    update public.maintenance_requests
    set
      date = (p_request ->> 'date')::date,
      requested_at = (p_request ->> 'requested_at')::timestamptz,
      addressed_to = p_request ->> 'addressed_to',
      requester_name = p_request ->> 'requester_name',
      designation = p_request ->> 'designation',
      location = p_request ->> 'location',
      type = p_request ->> 'type',
      priority = p_request ->> 'priority',
      subject = p_request ->> 'subject',
      details = p_request ->> 'details',
      reason = coalesce(p_request ->> 'reason', ''),
      status = p_request ->> 'status',
      completed_at = nullif(p_request ->> 'completed_at', '')::timestamptz,
      addressed_title = coalesce(p_request ->> 'addressed_title', 'Dept. Manager'),
      acknowledged_by = coalesce(p_request ->> 'acknowledged_by', ''),
      acknowledged_title = coalesce(p_request ->> 'acknowledged_title', '')
    where id = p_existing_id
    returning id into target_id;

    if target_id is null then
      raise exception 'Request % no longer exists', p_existing_id;
    end if;
  end if;

  return public.resequence_maintenance_requests(target_id);
end;
$$;

create or replace function public.delete_maintenance_request(p_id text)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  if auth.uid() is null then
    raise exception 'Authentication is required';
  end if;

  lock table public.maintenance_requests in exclusive mode;

  delete from public.maintenance_requests where id = p_id;
  if not found then
    raise exception 'Request % no longer exists', p_id;
  end if;

  perform public.resequence_maintenance_requests();
end;
$$;

revoke all on function public.resequence_maintenance_requests(text) from public, anon;
revoke all on function public.save_maintenance_request(jsonb, text) from public, anon;
revoke all on function public.delete_maintenance_request(text) from public, anon;
grant execute on function public.save_maintenance_request(jsonb, text) to authenticated;
grant execute on function public.delete_maintenance_request(text) to authenticated;

select public.resequence_maintenance_requests();
