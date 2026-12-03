create function public.vitalia_create_manual_bookings(
  p_salon integer, p_services bigint[], p_start timestamptz, p_name text,
  p_phone text, p_hashes text[], p_allow_overlap boolean
) returns bigint[]
language plpgsql
set search_path = ''
as $$
declare
  next_start timestamptz := p_start;
  saved_id bigint;
  saved_ids bigint[] := '{}'::bigint[];
begin
  if coalesce(cardinality(p_services), 0) not between 2 and 20
     or cardinality(p_hashes) is distinct from cardinality(p_services) then
    raise exception 'INVALID_BOOKING_DATA';
  end if;

  perform pg_advisory_xact_lock(714211);
  for i in 1..cardinality(p_services) loop
    select id, ends_at into saved_id, next_start
    from public.appointments where client_token_hash = p_hashes[i];
    saved_ids := array_append(saved_ids, saved_id);
  end loop;
  if array_position(saved_ids, null) is null then
    return saved_ids;
  end if;
  if cardinality(array_remove(saved_ids, null)) > 0 then
    raise exception 'INVALID_BOOKING_DATA';
  end if;

  saved_ids := '{}'::bigint[];
  next_start := p_start;
  for i in 1..cardinality(p_services) loop
    if (next_start at time zone 'Asia/Jerusalem')::date <> (p_start at time zone 'Asia/Jerusalem')::date then
      raise exception 'INVALID_BOOKING_TIME';
    end if;
    insert into public.appointments (
      salon_id, service_id, starts_at, ends_at, client_name, client_phone,
      client_token_hash, status, whatsapp_opt_in, admin_overlap_allowed
    ) values (
      p_salon, p_services[i], next_start, next_start, p_name, p_phone,
      p_hashes[i], 'confirmed', false, p_allow_overlap
    ) returning id, ends_at into saved_id, next_start;
    saved_ids := array_append(saved_ids, saved_id);
  end loop;
  return saved_ids;
end;
$$;

revoke all on function public.vitalia_create_manual_bookings(integer, bigint[], timestamptz, text, text, text[], boolean)
  from public, anon, authenticated;
grant execute on function public.vitalia_create_manual_bookings(integer, bigint[], timestamptz, text, text, text[], boolean)
  to service_role;
