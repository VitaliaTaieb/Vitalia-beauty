create or replace function public.vitalia_search_bookings(
  search_text text,
  search_phone boolean,
  result_offset bigint default 0
)
returns table (
  id bigint,
  salon_id bigint,
  service_id bigint,
  client_name text,
  client_phone text,
  starts_at timestamptz,
  ends_at timestamptz,
  treatment_ends_at timestamptz,
  status text,
  service_name text
)
language sql
stable
security invoker
set search_path = ''
as $function$
  with needle as (
    select
      lower(btrim(regexp_replace(normalize(search_text, NFKC), '[[:space:]]+', ' ', 'g'))) as name,
      regexp_replace(search_text, '[^0-9]', '', 'g') as digits
  )
  select a.id, a.salon_id, a.service_id, a.client_name, a.client_phone,
         a.starts_at, a.ends_at, a.treatment_ends_at, a.status, s.name
  from public.appointments a
  left join public.services s on s.id = a.service_id
  cross join needle n
  cross join lateral (
    select regexp_replace(a.client_phone, '[^0-9]', '', 'g') as digits
  ) phone
  where a.salon_id in (1, 2)
    and length(search_text) <= 120
    and result_offset >= 0
    and case when search_phone then
      length(n.digits) >= 3 and (
        strpos(phone.digits, n.digits) > 0
        or (
          phone.digits ~ '^(00972|972)[0-9]{8,9}$'
          and strpos(regexp_replace(phone.digits, '^(00972|972)', '0'), n.digits) > 0
        )
      )
    else
      length(n.name) >= 2
      and strpos(
        lower(btrim(regexp_replace(normalize(a.client_name, NFKC), '[[:space:]]+', ' ', 'g'))),
        n.name
      ) > 0
    end
  order by a.starts_at desc, a.id
  limit 50 offset greatest(coalesce(result_offset, 0), 0)
$function$;

revoke execute on function public.vitalia_search_bookings(text, boolean, bigint)
  from public, anon, authenticated;
grant execute on function public.vitalia_search_bookings(text, boolean, bigint) to service_role;
