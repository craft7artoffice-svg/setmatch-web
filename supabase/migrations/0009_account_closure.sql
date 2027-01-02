-- Self-service deactivation and deletion (canvas S44), return with full history, and the one-year purge of visual content and licenses.
-- Deletion keeps the account and its personal details, reviews, handshakes, reports and staff notes, so a returning user keeps their history.

create table if not exists public.account_closure (
  id uuid primary key references public.accounts(id) on delete cascade,
  state text not null check (state in ('deactivated','deleted')),
  reason text,
  closed_at timestamptz not null default now(),
  purged_at timestamptz);
alter table public.account_closure enable row level security;
create policy "closure own or admin" on public.account_closure for select using (id = (select auth.uid()) or public.is_admin());

create or replace function public.account_closed(p uuid) returns boolean
language sql stable security definer set search_path = '' as $$ select exists (select 1 from public.account_closure where id = p) $$;

-- a closed account is not an active member: it can only reactivate or return
create or replace function public.is_active_member() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.accounts a where a.id = (select auth.uid())
    and coalesce((select e.level from public.account_enforcement e where e.id = a.id),'ok') in ('ok','warning')
    and not public.account_closed(a.id))
$$;
create or replace function public.is_approved_member() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.accounts a where a.id = (select auth.uid()) and a.verification = 'approved'
    and coalesce((select e.level from public.account_enforcement e where e.id = a.id),'ok') in ('ok','warning')
    and not public.account_closed(a.id))
$$;

create or replace function public.can_view_card(p_owner uuid, p_status text, p_minor boolean)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_owner = (select auth.uid())
      or public.is_admin()
      or (p_status = 'approved' and public.is_active_member()
          and (not p_minor or public.is_approved_member())
          and not public.account_closed(p_owner)
          and not public.is_blocked_between(p_owner, (select auth.uid())))
$$;

-- system changes made by the closure functions pass the guards
create or replace function public.guard_contact_requests() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if public.is_admin() or current_setting('sm.sys', true) = '1' then return new; end if;
  if tg_op = 'INSERT' then
    if new.sender <> (select auth.uid()) or not public.is_approved_member() then raise exception 'NOT_ALLOWED'; end if;
    if public.restriction_active(new.sender, 'contact') then raise exception 'RESTRICTED_NO_CONTACT'; end if;
    if not public.meets_threshold('contact') then raise exception 'CARD_INCOMPLETE'; end if;
    if public.card_owner(new.card_id) = new.sender then raise exception 'NOT_ALLOWED'; end if;
    if public.is_blocked_between(new.sender, public.card_owner(new.card_id)) then raise exception 'CONTACT_UNAVAILABLE'; end if;
    if public.account_closed(public.card_owner(new.card_id)) then raise exception 'CONTACT_UNAVAILABLE'; end if;
    new.status := 'pending_admin'; new.decided_at := null;
    perform public.check_text(new.message);
  else
    if public.card_owner(new.card_id) <> (select auth.uid()) or old.status <> 'forwarded'
       or new.status not in ('accepted','declined') or new.message <> old.message or new.sender <> old.sender then
      raise exception 'NOT_ALLOWED';
    end if;
    new.decided_at := now();
  end if;
  return new;
end $$;

create or replace function public.guard_cards() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_minor boolean; v_type text; v_birth date; v_age int;
begin
  select is_minor, account_type into v_minor, v_type from public.accounts where id = new.owner;
  if v_type = 'agency' then raise exception 'AGENCY_HAS_NO_CARD'; end if;
  new.is_minor := coalesce(v_minor, false);
  select birth_date into v_birth from public.accounts_private where id = new.owner;
  if new.is_minor then new.age_band := 'minor';
  elsif v_birth is not null then
    v_age := extract(year from age(v_birth))::int;
    new.age_band := (v_age / 5 * 5)::text || '-' || (v_age / 5 * 5 + 4)::text;
  else new.age_band := null;
  end if;
  if tg_op = 'UPDATE' and (current_setting('setmatch.sync', true) = 'on' or current_setting('sm.sys', true) = '1') then
    perform public.validate_attrs(new.attrs, true, new.is_minor);
    perform public.validate_roles(new.roles, new.is_minor);
    return new;
  end if;
  if not public.is_admin() then
    if tg_op = 'INSERT' then
      if new.owner <> (select auth.uid()) then raise exception 'NOT_ALLOWED'; end if;
      new.status := 'draft'; new.media := '{}'; new.approved_at := null; new.available_today := null;
    else
      if new.owner <> old.owner or new.media <> old.media or new.approved_at is distinct from old.approved_at then
        raise exception 'NOT_ALLOWED';
      end if;
      if old.status in ('pending','approved','hidden') then
        if (new.first_name, new.roles, new.region, new.bio, new.avatar_path, new.status)
           is distinct from (old.first_name, old.roles, old.region, old.bio, old.avatar_path, old.status) then
          raise exception 'EDIT_VIA_REVISION';
        end if;
        if new.available_today is not null and new.available_today <> current_date then raise exception 'NOT_ALLOWED'; end if;
        if new.attrs is distinct from old.attrs then perform public.check_text(new.attrs::text); end if;
      else
        if new.status <> old.status and not (new.status = 'pending' and old.status in ('draft','rejected')) then
          raise exception 'NOT_ALLOWED';
        end if;
      end if;
    end if;
  else
    if new.status = 'approved' and (tg_op = 'INSERT' or old.status <> 'approved') then new.approved_at := now(); end if;
  end if;
  perform public.validate_attrs(new.attrs, true, new.is_minor);
  perform public.validate_roles(new.roles, new.is_minor);
  perform public.check_text(new.bio);
  perform public.check_text(new.first_name);
  return new;
end $$;

create or replace function public.guard_member_licenses() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if public.is_admin() or current_setting('sm.sys', true) = '1' then new.updated_at := now(); return new; end if;
  if new.doc_path is null or split_part(new.doc_path, '/', 1) <> (select auth.uid())::text then raise exception 'LICENSE_DOC_REQUIRED'; end if;
  if new.expires_on is null or new.expires_on < current_date then raise exception 'LICENSE_EXPIRY_REQUIRED'; end if;
  if new.declared_at is null or new.declared_at < now() - interval '1 hour' then raise exception 'LICENSE_DECLARATION_REQUIRED'; end if;
  if tg_op = 'UPDATE' and (new.owner <> old.owner or new.code <> old.code) then raise exception 'NOT_ALLOWED'; end if;
  if tg_op = 'UPDATE' and new.doc_path is not distinct from old.doc_path then raise exception 'NOT_ALLOWED'; end if;
  new.status := 'pending'; new.note := null; new.reviewed_at := null; new.updated_at := now();
  return new;
end $$;

-- a new account with the ID of a deleted account: come back through the old account instead
create or replace function public.guard_removed_identity() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.id_number is not null and (tg_op = 'INSERT' or new.id_number is distinct from old.id_number) then
    if exists (select 1 from public.accounts_private p join public.account_enforcement e on e.id = p.id
               where p.id_number = new.id_number and p.id <> new.id and e.level = 'removed') then
      raise exception 'ACCOUNT_REMOVED';
    end if;
    if exists (select 1 from public.accounts_private p where p.id_number = new.id_number and p.id <> new.id) then
      raise exception 'ACCOUNT_EXISTS_RETURN';
    end if;
  end if;
  return new;
end $$;

-- what closing does to open things: pending requests, own jobs, own applications
create or replace function public.closure_side_effects(p uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform set_config('sm.sys', '1', true);
  update public.contact_requests set status = case when status = 'forwarded' then 'declined' else 'rejected' end, decided_at = now()
    where status in ('pending_admin','forwarded') and (sender = p or public.card_owner(card_id) = p);
  update public.jobs set status = 'closed' where publisher = p and status in ('pending','approved');
  update public.applications set status = 'withdrawn' where applicant = p and status in ('submitted','shortlisted');
end $$;
revoke all on function public.closure_side_effects(uuid) from public, anon, authenticated;

create or replace function public.closure_preview() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'open_handshakes', (select count(*) from public.handshakes h where (select auth.uid()) in (h.party_a, h.party_b) and h.status in ('draft','locked')),
    'requests', (select count(*) from public.contact_requests r where r.status in ('pending_admin','forwarded') and (r.sender = (select auth.uid()) or public.card_owner(r.card_id) = (select auth.uid()))),
    'jobs', coalesce((select jsonb_agg(j.title) from public.jobs j where j.publisher = (select auth.uid()) and j.status in ('pending','approved')), '[]'),
    'applications', (select count(*) from public.applications a where a.applicant = (select auth.uid()) and a.status in ('submitted','shortlisted')))
$$;

create or replace function public.deactivate_account(p_reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := (select auth.uid());
begin
  if v_me is null or public.account_closed(v_me) then raise exception 'NOT_ALLOWED'; end if;
  if exists (select 1 from public.handshakes h where v_me in (h.party_a, h.party_b) and h.status in ('draft','locked')) then raise exception 'HS_OPEN'; end if;
  if length(coalesce(p_reason,'')) > 80 then raise exception 'HS_FIELD_TOO_LONG'; end if;
  perform public.closure_side_effects(v_me);
  insert into public.account_closure (id, state, reason) values (v_me, 'deactivated', nullif(btrim(p_reason),''));
end $$;

-- deletion needs a fresh sign-in (the email link) from the last 15 minutes
create or replace function public.delete_account_self(p_confirm text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := (select auth.uid()); v_at bigint;
begin
  if v_me is null then raise exception 'NOT_ALLOWED'; end if;
  if btrim(coalesce(p_confirm,'')) <> 'מחיקה' then raise exception 'DELETE_CONFIRM'; end if;
  select max((x->>'timestamp')::bigint) into v_at from jsonb_array_elements(coalesce(auth.jwt()->'amr', '[]'::jsonb)) x;
  if v_at is null or to_timestamp(v_at) < now() - interval '15 minutes' then raise exception 'REAUTH_REQUIRED'; end if;
  if exists (select 1 from public.handshakes h where v_me in (h.party_a, h.party_b) and h.status in ('draft','locked')) then raise exception 'HS_OPEN'; end if;
  perform public.closure_side_effects(v_me);
  perform set_config('sm.sys', '1', true);
  update public.cards set bio = '', attrs = '{}'::jsonb, media = '{}', avatar_path = null, status = 'draft', available_today = null where owner = v_me;
  update public.cards_private set attrs = '{}'::jsonb where owner = v_me;
  delete from public.member_licenses where owner = v_me;
  perform set_config('sm.rv', '1', true);
  update public.reviews set tip = null where subject = v_me and tip is not null;
  insert into public.account_closure (id, state, purged_at) values (v_me, 'deleted', now())
    on conflict (id) do update set state = 'deleted', closed_at = now(), purged_at = now();
end $$;

-- coming back: after a deactivation, or after a deletion (through the same account)
create or replace function public.reactivate_account() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := (select auth.uid()); c record; v_reviews int; v_avg numeric;
begin
  select * into c from public.account_closure where id = v_me for update;
  if c is null then raise exception 'NOT_ALLOWED'; end if;
  -- back after more than a year: visual content and licenses must be uploaded again
  if c.purged_at is null and c.closed_at < now() - interval '1 year' then
    perform set_config('sm.sys', '1', true);
    update public.cards set media = '{}', avatar_path = null where owner = v_me;
    delete from public.member_licenses where owner = v_me;
    c.purged_at := now();
  end if;
  if c.purged_at is not null then
    perform set_config('sm.sys', '1', true);
    update public.cards set status = 'draft' where owner = v_me and status <> 'draft';
  end if;
  delete from public.account_closure where id = v_me;
  select count(*), round(avg((select avg(v::numeric) from jsonb_each_text(r.ratings) e(k, v))), 1) into v_reviews, v_avg
    from public.reviews r where r.subject = v_me and r.status = 'approved';
  return jsonb_build_object('state', c.state, 'purged', c.purged_at is not null, 'closed_at', c.closed_at, 'reviews', v_reviews, 'avg', v_avg);
end $$;

-- one year deactivated: visual content and licenses are removed from the card (files are deleted by the purge-inactive function)
create or replace function public.purge_inactive_year() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r record; v_paths text[] := '{}'; n int := 0;
begin
  perform set_config('sm.sys', '1', true);
  for r in select c.id from public.account_closure c where c.state = 'deactivated' and c.purged_at is null and c.closed_at < now() - interval '1 year' loop
    select v_paths || coalesce(array_agg(p), '{}') into v_paths from (
      select unnest(media) p from public.cards where owner = r.id union select avatar_path from public.cards where owner = r.id and avatar_path is not null) s;
    update public.cards set media = '{}', avatar_path = null where owner = r.id;
    delete from public.member_licenses where owner = r.id;
    update public.account_closure set purged_at = now() where id = r.id;
    n := n + 1;
  end loop;
  return jsonb_build_object('accounts', n, 'paths', to_jsonb(v_paths));
end $$;
revoke all on function public.purge_inactive_year() from public, anon, authenticated;

create or replace function public.my_enforcement() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce((select jsonb_build_object(
      'level', e.level, 'reason', e.user_reason, 'allow_appeal', e.allow_appeal, 'removed_at', e.removed_at,
      'appeal_at', e.appeal_at, 'decision', e.decision, 'message', e.decision_message, 'decided_at', e.decided_at,
      'no_contact', e.no_contact and e.level = 'ok' and (e.restrict_until is null or e.restrict_until > now()),
      'probation', e.probation and e.level = 'ok' and (e.restrict_until is null or e.restrict_until > now()),
      'until', e.restrict_until,
      'warning', case when e.last_warning_at > now() - interval '30 days' then e.last_warning end,
      'warning_at', case when e.last_warning_at > now() - interval '30 days' then e.last_warning_at end)
    from public.account_enforcement e where e.id = (select auth.uid())), '{"level":"ok"}'::jsonb)
  || coalesce((select jsonb_build_object('closure', jsonb_build_object('state', c.state, 'closed_at', c.closed_at, 'purged', c.purged_at is not null,
        'over_year', c.closed_at < now() - interval '1 year'))
      from public.account_closure c where c.id = (select auth.uid())), '{}'::jsonb)
$$;

do $$ declare f text; begin
  foreach f in array array['closure_preview()','deactivate_account(text)','delete_account_self(text)','reactivate_account()'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;

-- daily run of the purge (edge function purge-inactive deletes the files)
grant execute on function public.purge_inactive_year() to service_role;
create extension if not exists pg_cron;
create extension if not exists pg_net;
select cron.schedule('purge-inactive-daily', '17 3 * * *',
  $$ select net.http_post(url := 'https://nhybxfclbyobqlanftot.supabase.co/functions/v1/purge-inactive', body := '{}'::jsonb, headers := '{"Content-Type":"application/json"}'::jsonb) $$);
