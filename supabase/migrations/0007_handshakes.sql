-- Handshake (canvas S24 + S38): terms built by the publisher, mutual confirmation, change requests,
-- postpone or cancel, and a private after-the-day answer per side that opens reviews.
-- All writes go through the hs_* functions; direct table writes are refused by the guard.

alter table public.handshakes
  add column if not exists title text,
  add column if not exists work_date date,
  add column if not exists change_note text,
  add column if not exists change_at timestamptz,
  add column if not exists postpone_date date,
  add column if not exists postpone_by uuid,
  add column if not exists cancelled_by uuid,
  add column if not exists cancel_reason text,
  add column if not exists cancel_kind text check (cancel_kind in ('normal','late','exempt')),
  add column if not exists cancelled_at timestamptz,
  add column if not exists updated_at timestamptz not null default now();

create unique index if not exists handshakes_one_per_request on public.handshakes (request_id) where request_id is not null and status <> 'cancelled';
create unique index if not exists handshakes_one_per_job_party on public.handshakes (job_id, party_b) where job_id is not null and status <> 'cancelled';

create table if not exists public.handshake_versions (
  handshake_id uuid not null references public.handshakes(id) on delete cascade,
  version int not null,
  terms jsonb not null,
  work_date date,
  created_by uuid,
  created_at timestamptz not null default now(),
  primary key (handshake_id, version));
alter table public.handshake_versions enable row level security;
create policy "hs versions parties" on public.handshake_versions for select using (
  public.is_admin() or exists (select 1 from public.handshakes h where h.id = handshake_id and (select auth.uid()) in (h.party_a, h.party_b)));

-- each side's answer stays private from the other side
create table if not exists public.handshake_outcomes (
  handshake_id uuid not null references public.handshakes(id) on delete cascade,
  party uuid not null,
  outcome text not null check (outcome in ('yes','partial','no')),
  note text,
  created_at timestamptz not null default now(),
  primary key (handshake_id, party));
alter table public.handshake_outcomes enable row level security;
create policy "hs outcome own" on public.handshake_outcomes for select using (party = (select auth.uid()) or public.is_admin());

create or replace function public.guard_handshakes() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if public.is_admin() or current_setting('sm.hs', true) = '1' then
    new.updated_at := now();
    return new;
  end if;
  raise exception 'NOT_ALLOWED';
end $$;

-- clean and check the terms: text only, no contact details, wardrobe from the job, companion for minors
create or replace function public.hs_clean_terms(p_terms jsonb, p_job uuid, p_minor boolean) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare k text; v text; out jsonb := '{}'::jsonb; w text;
  keys text[] := array['role','when','city','duration','overtime','wardrobe','pay','pay_terms','rights','food','companion','contact','policy'];
begin
  foreach k in array keys loop
    v := btrim(coalesce(p_terms ->> k, ''));
    if length(v) > 300 then raise exception 'HS_FIELD_TOO_LONG'; end if;
    perform public.check_text(v);
    out := out || jsonb_build_object(k, v);
  end loop;
  if out->>'role' = '' or out->>'when' = '' or out->>'city' = '' or out->>'pay' = '' then raise exception 'HS_REQUIRED'; end if;
  if out->>'policy' not in ('std','easy') then out := out || '{"policy":"std"}'; end if;
  if p_job is not null then
    select case wardrobe when 'swimwear' then 'בגדי ים' when 'lingerie' then 'הלבשה תחתונה' else 'לבוש רגיל' end into w from public.jobs where id = p_job;
    if w is not null then
      out := out || jsonb_build_object('wardrobe', w);
      out := out || jsonb_build_object('wardrobe_note', btrim(coalesce(p_terms->>'wardrobe_note','')));
      perform public.check_text(out->>'wardrobe_note');
    end if;
  end if;
  if p_minor then out := out || '{"companion":"מלווה מבוגר/ת חובה בכל יום העבודה"}'; end if;
  return out;
end $$;
revoke all on function public.hs_clean_terms(jsonb, uuid, boolean) from public, anon, authenticated;

create or replace function public.hs_create(p_job uuid, p_app uuid, p_req uuid, p_terms jsonb, p_work_date date) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := (select auth.uid()); v_b uuid; v_job uuid := null; v_title text; v_id uuid; v_terms jsonb;
begin
  if v_me is null or not public.is_approved_member() then raise exception 'NOT_ALLOWED'; end if;
  if p_work_date is null or p_work_date < current_date then raise exception 'HS_DATE'; end if;
  if p_app is not null then
    select ap.applicant, j.id, j.title into v_b, v_job, v_title from public.applications ap join public.jobs j on j.id = ap.job_id
      where ap.id = p_app and j.publisher = v_me and ap.status in ('shortlisted','hired') and not ap.held;
  elsif p_req is not null then
    select public.card_owner(r.card_id) into v_b from public.contact_requests r where r.id = p_req and r.sender = v_me and r.status = 'accepted';
    v_title := 'עבודה דרך פנייה';
  end if;
  if v_b is null then raise exception 'HANDSHAKE_NEEDS_ACCEPTED_CONTACT'; end if;
  if public.is_blocked_between(v_me, v_b) then raise exception 'CONTACT_UNAVAILABLE'; end if;
  v_terms := public.hs_clean_terms(p_terms, v_job, public.account_is_minor(v_b));
  if exists (select 1 from public.handshakes where status <> 'cancelled' and ((p_req is not null and request_id = p_req) or (v_job is not null and job_id = v_job and party_b = v_b))) then
    raise exception 'HS_EXISTS';
  end if;
  perform set_config('sm.hs', '1', true);
  insert into public.handshakes (job_id, request_id, party_a, party_b, terms, version, a_confirmed_at, status, title, work_date)
    values (v_job, case when p_app is null then p_req end, v_me, v_b, v_terms, 1, now(), 'draft', v_title, p_work_date)
    returning id into v_id;
  insert into public.handshake_versions (handshake_id, version, terms, work_date, created_by) values (v_id, 1, v_terms, p_work_date, v_me);
  return v_id;
end $$;

create or replace function public.hs_update_terms(p_id uuid, p_terms jsonb, p_work_date date) returns int
language plpgsql security definer set search_path = '' as $$
declare h record; v_terms jsonb;
begin
  select * into h from public.handshakes where id = p_id for update;
  if h is null or h.party_a <> (select auth.uid()) then raise exception 'NOT_ALLOWED'; end if;
  if h.status <> 'draft' then raise exception 'HANDSHAKE_LOCKED'; end if;
  if p_work_date is null or p_work_date < current_date then raise exception 'HS_DATE'; end if;
  v_terms := public.hs_clean_terms(p_terms, h.job_id, public.account_is_minor(h.party_b));
  perform set_config('sm.hs', '1', true);
  update public.handshakes set terms = v_terms, work_date = p_work_date, version = h.version + 1,
    a_confirmed_at = now(), b_confirmed_at = null, change_note = null, change_at = null where id = p_id;
  insert into public.handshake_versions (handshake_id, version, terms, work_date, created_by) values (p_id, h.version + 1, v_terms, p_work_date, h.party_a);
  return h.version + 1;
end $$;

create or replace function public.hs_confirm(p_id uuid, p_version int) returns text
language plpgsql security definer set search_path = '' as $$
declare h record; v_me uuid := (select auth.uid());
begin
  select * into h from public.handshakes where id = p_id for update;
  if h is null or v_me not in (h.party_a, h.party_b) then raise exception 'NOT_ALLOWED'; end if;
  if h.status <> 'draft' then raise exception 'HANDSHAKE_LOCKED'; end if;
  if h.version <> p_version then raise exception 'HS_VERSION_CHANGED'; end if;
  perform set_config('sm.hs', '1', true);
  if v_me = h.party_a then update public.handshakes set a_confirmed_at = now() where id = p_id;
  else update public.handshakes set b_confirmed_at = now(), change_note = null, change_at = null where id = p_id; end if;
  update public.handshakes set status = 'locked' where id = p_id and a_confirmed_at is not null and b_confirmed_at is not null;
  return (select status from public.handshakes where id = p_id);
end $$;

create or replace function public.hs_request_change(p_id uuid, p_note text) returns void
language plpgsql security definer set search_path = '' as $$
declare h record;
begin
  select * into h from public.handshakes where id = p_id for update;
  if h is null or h.party_b <> (select auth.uid()) then raise exception 'NOT_ALLOWED'; end if;
  if h.status <> 'draft' then raise exception 'HANDSHAKE_LOCKED'; end if;
  if btrim(coalesce(p_note,'')) = '' then raise exception 'REASON_REQUIRED'; end if;
  if length(p_note) > 600 then raise exception 'HS_FIELD_TOO_LONG'; end if;
  perform public.check_text(p_note);
  perform set_config('sm.hs', '1', true);
  update public.handshakes set change_note = btrim(p_note), change_at = now(), b_confirmed_at = null where id = p_id;
end $$;

create or replace function public.hs_propose_postpone(p_id uuid, p_date date) returns void
language plpgsql security definer set search_path = '' as $$
declare h record; v_me uuid := (select auth.uid());
begin
  select * into h from public.handshakes where id = p_id for update;
  if h is null or v_me not in (h.party_a, h.party_b) then raise exception 'NOT_ALLOWED'; end if;
  if h.status <> 'locked' then raise exception 'NOT_ALLOWED'; end if;
  if p_date is null or p_date < current_date then raise exception 'HS_DATE'; end if;
  perform set_config('sm.hs', '1', true);
  update public.handshakes set postpone_date = p_date, postpone_by = v_me where id = p_id;
end $$;

create or replace function public.hs_answer_postpone(p_id uuid, p_accept boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare h record; v_me uuid := (select auth.uid()); v_terms jsonb;
begin
  select * into h from public.handshakes where id = p_id for update;
  if h is null or v_me not in (h.party_a, h.party_b) or h.postpone_by is null or h.postpone_by = v_me then raise exception 'NOT_ALLOWED'; end if;
  perform set_config('sm.hs', '1', true);
  if p_accept then
    v_terms := h.terms || jsonb_build_object('when', 'נדחה ל-' || to_char(h.postpone_date, 'DD.MM.YYYY') || ' · ' || coalesce(h.terms->>'when',''));
    update public.handshakes set work_date = h.postpone_date, terms = v_terms, version = h.version + 1,
      a_confirmed_at = now(), b_confirmed_at = now(), postpone_date = null, postpone_by = null where id = p_id;
    insert into public.handshake_versions (handshake_id, version, terms, work_date, created_by) values (p_id, h.version + 1, v_terms, h.postpone_date, v_me);
  else
    update public.handshakes set postpone_date = null, postpone_by = null where id = p_id;
  end if;
end $$;

create or replace function public.hs_cancel(p_id uuid, p_reason text) returns text
language plpgsql security definer set search_path = '' as $$
declare h record; v_me uuid := (select auth.uid()); v_kind text;
begin
  select * into h from public.handshakes where id = p_id for update;
  if h is null or v_me not in (h.party_a, h.party_b) then raise exception 'NOT_ALLOWED'; end if;
  if h.status not in ('draft','locked') then raise exception 'NOT_ALLOWED'; end if;
  if length(coalesce(p_reason,'')) > 60 then raise exception 'HS_FIELD_TOO_LONG'; end if;
  v_kind := case when h.status = 'draft' then 'normal'
                 when p_reason in ('בריאות','משפחה','מצב ביטחוני') then 'exempt'
                 when h.work_date is not null and h.work_date::timestamp < now() + interval '72 hours' then 'late'
                 else 'normal' end;
  perform set_config('sm.hs', '1', true);
  update public.handshakes set status = 'cancelled', cancelled_by = v_me, cancel_reason = nullif(btrim(p_reason),''),
    cancel_kind = v_kind, cancelled_at = now(), postpone_date = null, postpone_by = null where id = p_id;
  return v_kind;
end $$;

create or replace function public.hs_outcome(p_id uuid, p_outcome text, p_note text) returns text
language plpgsql security definer set search_path = '' as $$
declare h record; v_me uuid := (select auth.uid());
begin
  select * into h from public.handshakes where id = p_id for update;
  if h is null or v_me not in (h.party_a, h.party_b) then raise exception 'NOT_ALLOWED'; end if;
  if h.status <> 'locked' or h.work_date is null or h.work_date > current_date then raise exception 'HS_NOT_YET'; end if;
  if p_outcome not in ('yes','partial','no') then raise exception 'NOT_ALLOWED'; end if;
  if p_outcome <> 'yes' and btrim(coalesce(p_note,'')) = '' then raise exception 'REASON_REQUIRED'; end if;
  if length(coalesce(p_note,'')) > 1000 then raise exception 'HS_FIELD_TOO_LONG'; end if;
  perform public.check_text(p_note);
  insert into public.handshake_outcomes (handshake_id, party, outcome, note) values (p_id, v_me, p_outcome, nullif(btrim(p_note),''));
  perform set_config('sm.hs', '1', true);
  if v_me = h.party_a then update public.handshakes set a_completed_at = now() where id = p_id;
  else update public.handshakes set b_completed_at = now() where id = p_id; end if;
  update public.handshakes set status = 'completed' where id = p_id and a_completed_at is not null and b_completed_at is not null;
  return (select status from public.handshakes where id = p_id);
end $$;

-- reviews open when both answered, or 7 days after the first answer
create or replace function public.hs_reviewable(p_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.handshakes h where h.id = p_id and (h.status = 'completed'
    or (h.status = 'locked' and least(coalesce(h.a_completed_at, 'infinity'), coalesce(h.b_completed_at, 'infinity')) < now() - interval '7 days')))
$$;

create or replace function public.guard_reviews() returns trigger
language plpgsql security definer set search_path = '' as $$
declare h record;
begin
  if public.is_admin() then return new; end if;
  if tg_op = 'UPDATE' then raise exception 'NOT_ALLOWED'; end if;
  select * into h from public.handshakes where id = new.handshake_id;
  if h is null or not public.hs_reviewable(h.id) or new.author <> (select auth.uid())
     or not ((h.party_a = new.author and h.party_b = new.subject) or (h.party_b = new.author and h.party_a = new.subject)) then
    raise exception 'NOT_ALLOWED';
  end if;
  new.status := 'pending';
  perform public.check_text(new.body);
  return new;
end $$;

-- everything a party needs to show the handshake: names are first names only
create or replace function public.hs_get(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare h record; v_me uuid := (select auth.uid()); n jsonb;
  nm text;
begin
  select * into h from public.handshakes where id = p_id;
  if h is null or not (v_me in (h.party_a, h.party_b) or public.is_admin()) then raise exception 'NOT_FOUND'; end if;
  n := jsonb_build_object(
    'a', coalesce((select first_name from public.cards where owner = h.party_a), (select first_name from public.accounts_private where id = h.party_a), 'המפרסם/ת'),
    'b', coalesce((select first_name from public.cards where owner = h.party_b), (select first_name from public.accounts_private where id = h.party_b), 'משתמש/ת'));
  return to_jsonb(h) - 'party_a' - 'party_b' || jsonb_build_object(
    'me', case when v_me = h.party_a then 'a' when v_me = h.party_b then 'b' else 'admin' end,
    'names', n, 'b_minor', public.account_is_minor(h.party_b),
    'job_title', (select title from public.jobs where id = h.job_id),
    'my_outcome', (select outcome from public.handshake_outcomes where handshake_id = p_id and party = v_me),
    'reviewable', public.hs_reviewable(p_id),
    'my_review', exists (select 1 from public.reviews where handshake_id = p_id and author = v_me));
end $$;

-- the handshakes I am part of (for the personal area)
create or replace function public.my_handshakes() returns table(id uuid, title text, other_name text, status text, work_date date, version int, needs_me boolean, updated_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select h.id, coalesce(h.title, 'לחיצת יד'),
    coalesce((select c.first_name from public.cards c where c.owner = case when h.party_a = (select auth.uid()) then h.party_b else h.party_a end),
             (select p.first_name from public.accounts_private p where p.id = case when h.party_a = (select auth.uid()) then h.party_b else h.party_a end), 'משתמש/ת'),
    h.status, h.work_date, h.version,
    case when h.status = 'draft' then (h.party_b = (select auth.uid()) and h.b_confirmed_at is null and h.change_note is null)
                                     or (h.party_a = (select auth.uid()) and h.change_note is not null)
         when h.status = 'locked' then (h.postpone_by is not null and h.postpone_by <> (select auth.uid()))
                                     or (h.work_date <= current_date and ((h.party_a = (select auth.uid()) and h.a_completed_at is null) or (h.party_b = (select auth.uid()) and h.b_completed_at is null)))
         else false end,
    h.updated_at
  from public.handshakes h where (select auth.uid()) in (h.party_a, h.party_b)
  order by h.updated_at desc limit 50
$$;

do $$ declare f text; begin
  foreach f in array array['hs_create(uuid,uuid,uuid,jsonb,date)','hs_update_terms(uuid,jsonb,date)','hs_confirm(uuid,int)','hs_request_change(uuid,text)',
    'hs_propose_postpone(uuid,date)','hs_answer_postpone(uuid,boolean)','hs_cancel(uuid,text)','hs_outcome(uuid,text,text)','hs_get(uuid)','my_handshakes()','hs_reviewable(uuid)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
