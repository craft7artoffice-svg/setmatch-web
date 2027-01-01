-- Reporting (from card, job or request), admin handling with a note to the reporter, warnings, and personal blocks.

-- 1. reports: reference number, who it is about, priority and handling
alter table public.reports
  add column if not exists ref_no bigint generated always as identity,
  add column if not exists target_user uuid references public.accounts(id) on delete set null,
  add column if not exists block_requested boolean not null default false,
  add column if not exists action text check (action in ('none','warn','hide','remove','authority')),
  add column if not exists internal_note text,
  add column if not exists reporter_message text,
  add column if not exists handled_at timestamptz,
  add column if not exists updated_at timestamptz not null default now();

-- 2. warnings (kept apart from level, so restrictions keep working)
alter table public.account_enforcement
  add column if not exists warn_count int not null default 0,
  add column if not exists last_warning text,
  add column if not exists last_warning_at timestamptz;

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
$$;

-- 3. personal blocks: neither side sees the other's card, and no requests between them
create table if not exists public.user_blocks (
  blocker uuid not null references public.accounts(id) on delete cascade,
  blocked uuid not null references public.accounts(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker, blocked),
  check (blocker <> blocked));
alter table public.user_blocks enable row level security;
create policy "blocks own read" on public.user_blocks for select using (blocker = (select auth.uid()) or public.is_admin());
create policy "blocks own delete" on public.user_blocks for delete using (blocker = (select auth.uid()));

create or replace function public.is_blocked_between(p_a uuid, p_b uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.user_blocks where (blocker = p_a and blocked = p_b) or (blocker = p_b and blocked = p_a))
$$;
revoke all on function public.is_blocked_between(uuid, uuid) from public, anon, authenticated;

create or replace function public.can_view_card(p_owner uuid, p_status text, p_minor boolean)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_owner = (select auth.uid())
      or public.is_admin()
      or (p_status = 'approved' and public.is_active_member()
          and (not p_minor or public.is_approved_member())
          and not public.is_blocked_between(p_owner, (select auth.uid())))
$$;

-- guard_contact_requests: add the block check (rest unchanged)
create or replace function public.guard_contact_requests() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if public.is_admin() then return new; end if;
  if tg_op = 'INSERT' then
    if new.sender <> (select auth.uid()) or not public.is_approved_member() then raise exception 'NOT_ALLOWED'; end if;
    if public.restriction_active(new.sender, 'contact') then raise exception 'RESTRICTED_NO_CONTACT'; end if;
    if not public.meets_threshold('contact') then raise exception 'CARD_INCOMPLETE'; end if;
    if public.card_owner(new.card_id) = new.sender then raise exception 'NOT_ALLOWED'; end if;
    if public.is_blocked_between(new.sender, public.card_owner(new.card_id)) then raise exception 'CONTACT_UNAVAILABLE'; end if;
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

-- 4. submitting a report (the only way in: it resolves who the report is about and sets priority)
-- direct inserts stay possible for members; the site uses submit_report, which sets target and priority
create or replace function public.submit_report(p_type text, p_id uuid, p_reason text, p_details text, p_block boolean default false)
returns bigint language plpgsql security definer set search_path = '' as $$
declare v_user uuid; v_minor boolean := false; v_no bigint; v_me uuid := (select auth.uid());
begin
  if v_me is null or not public.is_active_member() then raise exception 'NOT_ALLOWED'; end if;
  if p_reason is null or btrim(p_reason) = '' then raise exception 'REASON_REQUIRED'; end if;
  if length(coalesce(p_details,'')) > 2000 then raise exception 'REPORT_TOO_LONG'; end if;
  if p_type = 'card' then select owner, is_minor into v_user, v_minor from public.cards where id = p_id;
  elsif p_type = 'job' then select publisher, coalesce(for_minors,false) into v_user, v_minor from public.jobs where id = p_id;
  elsif p_type = 'request' then
    select r.sender, c.is_minor into v_user, v_minor from public.contact_requests r join public.cards c on c.id = r.card_id
      where r.id = p_id and (public.card_owner(r.card_id) = v_me or r.sender = v_me);
  else raise exception 'NOT_ALLOWED';
  end if;
  if v_user is null then raise exception 'NOT_FOUND'; end if;
  if v_user = v_me then raise exception 'NOT_ALLOWED'; end if;
  if (select count(*) from public.reports where reporter = v_me and created_at > now() - interval '1 day') >= 10 then raise exception 'TOO_MANY_REPORTS'; end if;
  insert into public.reports (reporter, target_type, target_id, target_user, reason, details, minor_concern, block_requested, status)
    values (v_me, p_type, p_id, v_user, btrim(p_reason), coalesce(btrim(p_details),''), p_reason = 'חשש לפגיעה בקטין/ה' or coalesce(v_minor,false), coalesce(p_block,false), 'open')
    returning ref_no into v_no;
  if p_block then insert into public.user_blocks (blocker, blocked) values (v_me, v_user) on conflict do nothing; end if;
  return v_no;
end $$;
revoke all on function public.submit_report(text, uuid, text, text, boolean) from public, anon;
grant execute on function public.submit_report(text, uuid, text, text, boolean) to authenticated;

-- blocking without a report
create or replace function public.block_user_of(p_type text, p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_user uuid; v_me uuid := (select auth.uid());
begin
  if v_me is null then raise exception 'NOT_ALLOWED'; end if;
  if p_type = 'card' then select owner into v_user from public.cards where id = p_id;
  elsif p_type = 'request' then select sender into v_user from public.contact_requests r where r.id = p_id and public.card_owner(r.card_id) = v_me;
  end if;
  if v_user is null or v_user = v_me then raise exception 'NOT_ALLOWED'; end if;
  insert into public.user_blocks (blocker, blocked) values (v_me, v_user) on conflict do nothing;
end $$;
revoke all on function public.block_user_of(text, uuid) from public, anon;
grant execute on function public.block_user_of(text, uuid) to authenticated;

-- what the reporter sees: status and the general message only
create or replace function public.my_reports() returns table(ref_no bigint, target_type text, reason text, status text, reporter_message text, created_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select ref_no, target_type, reason, status, reporter_message, created_at from public.reports
  where reporter = (select auth.uid()) order by created_at desc limit 50
$$;
revoke all on function public.my_reports() from public, anon;
grant execute on function public.my_reports() to authenticated;

-- who I blocked, by first name only
create or replace function public.my_blocks() returns table(blocked uuid, first_name text, created_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select b.blocked, coalesce((select c.first_name from public.cards c where c.owner = b.blocked), (select p.first_name from public.accounts_private p where p.id = b.blocked), 'משתמש/ת'), b.created_at
  from public.user_blocks b where b.blocker = (select auth.uid()) order by b.created_at desc
$$;
revoke all on function public.my_blocks() from public, anon;
grant execute on function public.my_blocks() to authenticated;

-- 5. admin handling
create or replace function public.admin_handle_report(p_id uuid, p_action text, p_note text, p_message text, p_close boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare r record;
begin
  if not public.is_admin() then raise exception 'NOT_ALLOWED'; end if;
  select * into r from public.reports where id = p_id for update;
  if r is null then raise exception 'NOT_FOUND'; end if;
  if p_close and r.minor_concern and btrim(coalesce(p_note,'')) = '' then raise exception 'NOTE_REQUIRED'; end if;
  if p_action = 'warn' and r.target_user is not null then
    insert into public.account_enforcement as e (id, level, warn_count, last_warning, last_warning_at, updated_at)
      values (r.target_user, 'ok', 1, 'אזהרה: ' || r.reason, now(), now())
    on conflict (id) do update set warn_count = e.warn_count + 1, last_warning = excluded.last_warning, last_warning_at = now(), updated_at = now();
  elsif p_action = 'hide' then
    if r.target_type = 'card' then update public.cards set status = 'hidden' where id = r.target_id;
    elsif r.target_type = 'job' then update public.jobs set status = 'closed' where id = r.target_id;
    elsif r.target_type = 'request' then update public.contact_requests set status = 'rejected', decided_at = now() where id = r.target_id and status in ('pending_admin','forwarded');
    end if;
  end if;
  update public.reports set action = coalesce(p_action, action), internal_note = nullif(btrim(p_note), ''),
      reporter_message = nullif(btrim(p_message), ''), status = case when p_close then 'closed' else 'in_review' end,
      handled_at = case when p_close then now() else handled_at end, updated_at = now()
    where id = p_id;
  perform public.admin_log('report:' || coalesce(p_action, 'review'), 'report', p_id::text,
    jsonb_build_object('target_user', r.target_user, 'close', p_close, 'note', p_note));
end $$;
revoke all on function public.admin_handle_report(uuid, text, text, text, boolean) from public, anon;
grant execute on function public.admin_handle_report(uuid, text, text, text, boolean) to authenticated;
