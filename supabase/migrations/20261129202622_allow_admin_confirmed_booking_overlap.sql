alter table public.appointments add column admin_overlap_allowed boolean not null default false;

CREATE OR REPLACE FUNCTION public.vitalia_check_appointment()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare local_start timestamp; local_end timestamp; svc public.services; ov public.schedule_overrides;
begin
 perform pg_advisory_xact_lock(714211);
 if new.status='cancelled' then return new; end if;
 if new.admin_overlap_allowed and current_user not in ('service_role', 'postgres') then
   raise insufficient_privilege using message = 'ADMIN_OVERLAP_REQUIRED';
 end if;
 select * into svc from public.services where id=new.service_id;
 if not found or svc."salon_id."<>new.salon_id then raise exception 'SERVICE_NOT_FOUND'; end if;
 -- Preserve imported EasyWeek appointment duration when only the start time changes.
 if tg_op='UPDATE' and new.service_id=old.service_id and new.salon_id=old.salon_id
    and new.starts_at is distinct from old.starts_at then
   new.treatment_ends_at:=new.starts_at+(old.treatment_ends_at-old.starts_at);
   new.ends_at:=new.starts_at+(old.ends_at-old.starts_at);
 else
   if svc.duration_minutes<=0 then raise exception 'INVALID_SERVICE_DURATION'; end if;
   new.treatment_ends_at:=new.starts_at+make_interval(mins=>svc.duration_minutes);
   new.ends_at:=new.treatment_ends_at+make_interval(mins=>svc.break_after_minutes);
 end if;
 if new.treatment_ends_at<=new.starts_at or new.ends_at<new.treatment_ends_at then
   raise exception 'INVALID_BOOKING_TIME'; end if;
 local_start:=new.starts_at at time zone 'Asia/Jerusalem';
 local_end:=new.ends_at at time zone 'Asia/Jerusalem';
 if local_start::date<>local_end::date or new.starts_at<=now() then raise exception 'INVALID_BOOKING_TIME'; end if;
 select * into ov from public.schedule_overrides where salon_id=new.salon_id and override_date=local_start::date;
 if ov.is_closed=true or (ov.id is null and exists(select 1 from public.booking_holidays where holiday_date=local_start::date)) then raise exception 'SALON_CLOSED'; end if;
 if not exists(select 1 from public.available_slots where salon_id=new.salon_id and work_date=local_start::date and start_time<=local_start::time and end_time>=local_end::time) then raise exception 'SLOT_UNAVAILABLE'; end if;
 if ov.start_time is not null and (local_start::time<ov.start_time or local_end::time>ov.end_time) then raise exception 'OUTSIDE_OVERRIDE'; end if;
 if exists(select 1 from public.schedule_breaks where salon_id=new.salon_id and work_date=local_start::date and start_time<local_end::time and end_time>local_start::time) then raise exception 'DURING_BREAK'; end if;
 -- The existing transaction lock serializes checks and writes across both salons.
 if not new.admin_overlap_allowed and exists (
   select 1 from public.appointments as existing
   where existing.status='confirmed'
     and existing.admin_overlap_allowed
     and existing.id is distinct from new.id
     and existing.starts_at < new.ends_at and existing.ends_at > new.starts_at
 ) then
   raise exclusion_violation using message = 'BOOKING_OVERLAP';
 end if;
 return new;
end $function$
;
alter table public.appointments drop constraint appointment_no_overlap,
  add constraint appointment_no_overlap
  exclude using gist (tstzrange(starts_at, ends_at, '[)') with &&)
  where (status = 'confirmed' and not admin_overlap_allowed);

-- Recheck edits from any database entry point that could alter occupied time.
drop trigger vitalia_appointment_guard on public.appointments;
create trigger vitalia_appointment_guard
before insert or update of starts_at, ends_at, service_id, salon_id, status, admin_overlap_allowed
on public.appointments for each row execute function public.vitalia_check_appointment();

notify pgrst, 'reload schema';
