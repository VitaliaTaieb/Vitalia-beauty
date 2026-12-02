create function public.vitalia_search_booking_clients(search_text text, search_phone boolean)
returns table(client_name text, client_phone text)
language sql stable security invoker set search_path = ''
as $$
  with needle as (
    select lower(btrim(search_text)) as name,
      regexp_replace(search_text, '[^0-9]', '', 'g') as digits
  ),
  contacts as (
    select a.id, a.starts_at, btrim(a.client_name) as name, btrim(a.client_phone) as phone,
      regexp_replace(a.client_phone, '[^0-9]', '', 'g') as digits
    from public.appointments a
    where btrim(a.client_name) <> '' and btrim(a.client_phone) <> ''
  ),
  normalized as (
    select c.*, case
      when c.digits ~ '^972[0-9]{8,9}$' then '0' || substr(c.digits, 4)
      when c.digits ~ '^00972[0-9]{8,9}$' then '0' || substr(c.digits, 6)
      else c.digits
    end as local_digits
    from contacts c
  ),
  unique_contacts as (
    select distinct on (lower(c.name), c.local_digits) c.name, c.phone, c.starts_at, c.id
    from normalized c cross join needle n
    where length(search_text) <= 120
      and length(c.digits) between 7 and 15
      and c.phone ~ '^[+0-9().[:space:]-]{7,25}$'
      and case when search_phone then length(n.digits) >= 3 and
        (strpos(c.digits, n.digits) > 0 or strpos(c.local_digits, n.digits) > 0 or
         (c.local_digits ~ '^0[0-9]{8,9}$' and strpos('972' || substr(c.local_digits, 2), n.digits) > 0))
      else length(n.name) >= 2 and
        (strpos(lower(c.name), n.name) = 1 or strpos(lower(c.name), ' ' || n.name) > 0)
      end
    order by lower(c.name), c.local_digits, c.starts_at desc nulls last, c.id desc
  )
  select name, phone from unique_contacts
  order by starts_at desc nulls last, id desc
  limit 8
$$;

revoke execute on function public.vitalia_search_booking_clients(text, boolean) from public, anon, authenticated;
grant execute on function public.vitalia_search_booking_clients(text, boolean) to service_role;
