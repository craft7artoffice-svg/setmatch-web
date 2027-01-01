-- Account removal (kept, reason, appeal, restore with restrictions) and permanent deletion.

-- 1. enforcement: new level + fields
alter table public.account_enforcement drop constraint if exists account_enforcement_level_check;
alter table public.account_enforcement add constraint account_enforcement_level_check
  check (level in ('ok','warning','suspended','blocked','removed'));
alter table public.account_enforcement
  add column if not exists user_reason text,
  add column if not exists allow_appeal boolean not null default true,
  add column if not exists removed_at timestamptz,
  add column if not exists prev_card_status text,
  add column if not exists appeal_text text,
  add column if not exists appeal_at timestamptz,
  add column if not exists decision text check (decision in ('restored','restricted','rejected')),
  add column if not exists decision_message text,
  add column if not exists decided_at timestamptz,
  add column if not exists no_contact boolean not null default false,
  add column if not exists probation boolean not null default false,
  add column if not exists restrict_until timestamptz;

-- 2. completed handshakes and reviews survive a deletion, without the name
alter table public.handshakes alter column party_a drop not null, alter column party_b drop not null;
alter table public.handshakes drop constraint handshakes_party_a_fkey, drop constraint handshakes_party_b_fkey;
alter table public.handshakes add constraint handshakes_party_a_fkey foreign key (party_a) references public.accounts(id) on delete set null,
  add constraint handshakes_party_b_fkey foreign key (party_b) references public.accounts(id) on delete set null;
alter table public.reviews alter column author drop not null, alter column subject drop not null;
alter table public.reviews drop constraint reviews_author_fkey, drop constraint reviews_subject_fkey;
alter table public.reviews add constraint reviews_author_fkey foreign key (author) references public.accounts(id) on delete set null,
  add constraint reviews_subject_fkey foreign key (subject) references public.accounts(id) on delete set null;

-- 3. applications held for review during probation
alter table public.applications add column if not exists held boolean not null default false;
drop policy if exists "applications visible" on public.applications;
create policy "applications visible" on public.applications for select using (
  applicant = (select auth.uid()) or public.is_admin()
  or (not held and public.job_publisher(job_id) = (select auth.uid())));

-- 4. helpers
create or replace function public.restriction_active(p_uid uuid, p_kind text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.account_enforcement e where e.id = p_uid and e.level = 'ok'
    and (e.restrict_until is null or e.restrict_until > now())
    and ((p_kind = 'contact' and e.no_contact) or (p_kind = 'probation' and e.probation)))
$$;
revoke all on function public.restriction_active(uuid, text) from public, anon, authenticated;

create or replace function public.guard_contact_requests() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if public.is_admin() then return new; end if;
  if tg_op = 'INSERT' then
    if new.sender <> (select auth.uid()) or not public.is_approved_member() then raise exception 'NOT_ALLOWED'; end if;
    if public.restriction_active(new.sender, 'contact') then raise exception 'RESTRICTED_NO_CONTACT'; end if;
    if public.card_owner(new.card_id) = new.sender then raise exception 'NOT_ALLOWED'; end if;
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

create or replace function public.guard_applications() returns trigger
language plpgsql security definer set search_path = '' as $$
declare j record;
begin
  if public.is_admin() then return new; end if;
  if tg_op = 'INSERT' then
    select * into j from public.jobs where id = new.job_id;
    if new.applicant <> (select auth.uid()) or not public.is_approved_member()
       or j.status <> 'approved' or j.publisher = new.applicant then raise exception 'NOT_ALLOWED'; end if;
    new.status := 'submitted';
    new.held := public.restriction_active(new.applicant, 'probation');
    perform public.check_text(new.note);
  else
    if new.held is distinct from old.held then raise exception 'NOT_ALLOWED'; end if;
    if (select auth.uid()) = new.applicant then
      if new.status <> 'withdrawn' or new.note <> old.note then raise exception 'NOT_ALLOWED'; end if;
    elsif (select auth.uid()) = public.job_publisher(new.job_id) and not old.held then
      if new.status not in ('shortlisted','declined','hired') or new.note <> old.note then raise exception 'NOT_ALLOWED'; end if;
    else raise exception 'NOT_ALLOWED';
    end if;
  end if;
  return new;
end $$;

-- a removed person cannot open a new account with the same ID number
create or replace function public.guard_removed_identity() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.id_number is not null and (tg_op = 'INSERT' or new.id_number is distinct from old.id_number)
     and exists (select 1 from public.accounts_private p join public.account_enforcement e on e.id = p.id
                 where p.id_number = new.id_number and p.id <> new.id and e.level = 'removed') then
    raise exception 'ACCOUNT_REMOVED';
  end if;
  return new;
end $$;
revoke all on function public.guard_removed_identity() from public, anon, authenticated;
drop trigger if exists guard_removed_identity on public.accounts_private;
create trigger guard_removed_identity before insert or update on public.accounts_private
  for each row execute function public.guard_removed_identity();

-- 5. the user's own view
create or replace function public.my_enforcement() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce((select jsonb_build_object(
      'level', e.level, 'reason', e.user_reason, 'allow_appeal', e.allow_appeal, 'removed_at', e.removed_at,
      'appeal_at', e.appeal_at, 'decision', e.decision, 'message', e.decision_message, 'decided_at', e.decided_at,
      'no_contact', e.no_contact and e.level = 'ok' and (e.restrict_until is null or e.restrict_until > now()),
      'probation', e.probation and e.level = 'ok' and (e.restrict_until is null or e.restrict_until > now()),
      'until', e.restrict_until)
    from public.account_enforcement e where e.id = (select auth.uid())), '{"level":"ok"}'::jsonb)
$$;
revoke all on function public.my_enforcement() from public, anon;
grant execute on function public.my_enforcement() to authenticated;

create or replace function public.submit_appeal(p_text text) returns void
language plpgsql security definer set search_path = '' as $$
declare e record;
begin
  select * into e from public.account_enforcement where id = (select auth.uid()) for update;
  if e is null or e.level <> 'removed' or not e.allow_appeal or e.appeal_at is not null then raise exception 'NOT_ALLOWED'; end if;
  if p_text is null or length(btrim(p_text)) < 10 then raise exception 'APPEAL_TOO_SHORT'; end if;
  if length(p_text) > 1000 then raise exception 'APPEAL_TOO_LONG'; end if;
  perform public.check_text(p_text);
  update public.account_enforcement set appeal_text = btrim(p_text), appeal_at = now(), updated_at = now() where id = e.id;
end $$;
revoke all on function public.submit_appeal(text) from public, anon;
grant execute on function public.submit_appeal(text) to authenticated;

-- 6. admin actions
create or replace function public.admin_remove_account(p_account uuid, p_reason text, p_note text, p_allow_appeal boolean default true) returns void
language plpgsql security definer set search_path = '' as $$
declare v_card text;
begin
  if not public.is_admin() then raise exception 'NOT_ALLOWED'; end if;
  if p_account = (select auth.uid()) then raise exception 'NOT_ALLOWED'; end if;
  if p_reason is null or btrim(p_reason) = '' then raise exception 'REASON_REQUIRED'; end if;
  select status into v_card from public.cards where owner = p_account;
  insert into public.account_enforcement as e (id, level, note, user_reason, allow_appeal, removed_at, prev_card_status,
      appeal_text, appeal_at, decision, decision_message, decided_at, no_contact, probation, restrict_until, updated_at)
    values (p_account, 'removed', p_note, btrim(p_reason), coalesce(p_allow_appeal, true), now(), v_card,
      null, null, null, null, null, false, false, null, now())
  on conflict (id) do update set level = 'removed', note = excluded.note, user_reason = excluded.user_reason,
      allow_appeal = excluded.allow_appeal, removed_at = now(),
      prev_card_status = case when e.level = 'removed' then e.prev_card_status else excluded.prev_card_status end,
      appeal_text = null, appeal_at = null, decision = null, decision_message = null, decided_at = null,
      no_contact = false, probation = false, restrict_until = null, updated_at = now();
  update public.cards set status = 'hidden', available_today = null where owner = p_account;
  update public.jobs set status = 'closed' where publisher = p_account and status in ('pending','approved');
  update public.applications set status = 'withdrawn' where applicant = p_account and status in ('submitted','shortlisted');
  update public.contact_requests set status = 'rejected', decided_at = now() where sender = p_account and status in ('pending_admin','forwarded');
  perform public.admin_log('account:removed', 'account', p_account::text,
    jsonb_build_object('reason', p_reason, 'note', p_note, 'allow_appeal', p_allow_appeal));
end $$;

create or replace function public.admin_restore_account(p_account uuid, p_no_contact boolean, p_probation boolean,
    p_until timestamptz, p_message text) returns void
language plpgsql security definer set search_path = '' as $$
declare e record; v_restricted boolean := coalesce(p_no_contact,false) or coalesce(p_probation,false);
begin
  if not public.is_admin() then raise exception 'NOT_ALLOWED'; end if;
  select * into e from public.account_enforcement where id = p_account for update;
  if e is null or e.level <> 'removed' then raise exception 'NOT_REMOVED'; end if;
  if v_restricted and (p_until is null or p_until <= now()) then raise exception 'UNTIL_REQUIRED'; end if;
  update public.account_enforcement set level = 'ok',
      decision = case when v_restricted then 'restricted' else 'restored' end,
      decision_message = nullif(btrim(p_message), ''), decided_at = now(),
      no_contact = coalesce(p_no_contact,false), probation = coalesce(p_probation,false),
      restrict_until = case when v_restricted then p_until end, updated_at = now()
    where id = p_account;
  update public.cards set status = case when e.prev_card_status in ('approved','pending','draft','rejected') then e.prev_card_status else 'pending' end
    where owner = p_account and status = 'hidden';
  perform public.admin_log(case when v_restricted then 'account:restored_restricted' else 'account:restored' end, 'account', p_account::text,
    jsonb_build_object('no_contact', p_no_contact, 'probation', p_probation, 'until', p_until, 'message', p_message));
end $$;

create or replace function public.admin_reject_appeal(p_account uuid, p_message text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'NOT_ALLOWED'; end if;
  update public.account_enforcement set decision = 'rejected', decision_message = nullif(btrim(p_message), ''),
      decided_at = now(), allow_appeal = false, updated_at = now()
    where id = p_account and level = 'removed' and appeal_at is not null;
  if not found then raise exception 'NOT_ALLOWED'; end if;
  perform public.admin_log('account:appeal_rejected', 'account', p_account::text, jsonb_build_object('message', p_message));
end $$;

create or replace function public.admin_release_application(p_app uuid, p_approve boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'NOT_ALLOWED'; end if;
  if p_approve then update public.applications set held = false where id = p_app and held;
  else update public.applications set held = false, status = 'declined' where id = p_app and held; end if;
  if not found then raise exception 'NOT_ALLOWED'; end if;
  perform public.admin_log(case when p_approve then 'application:released' else 'application:blocked' end, 'application', p_app::text, '{}'::jsonb);
end $$;

-- permanent deletion: storage files are removed by the admin page first, then the whole account
create or replace function public.admin_delete_account(p_account uuid, p_note text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'NOT_ALLOWED'; end if;
  if p_account = (select auth.uid()) or exists (select 1 from public.admins where user_id = p_account) then raise exception 'NOT_ALLOWED'; end if;
  perform public.admin_log('account:deleted', 'account', p_account::text, jsonb_build_object('note', p_note));
  delete from auth.users where id = p_account;
  if not found then raise exception 'NOT_FOUND'; end if;
end $$;

revoke all on function public.admin_remove_account(uuid, text, text, boolean), public.admin_restore_account(uuid, boolean, boolean, timestamptz, text),
  public.admin_reject_appeal(uuid, text), public.admin_release_application(uuid, boolean), public.admin_delete_account(uuid, text) from public, anon;
grant execute on function public.admin_remove_account(uuid, text, text, boolean), public.admin_restore_account(uuid, boolean, boolean, timestamptz, text),
  public.admin_reject_appeal(uuid, text), public.admin_release_application(uuid, boolean), public.admin_delete_account(uuid, text) to authenticated;

-- field explanations shown under attribute labels
alter table public.attribute_defs add column if not exists hint text;
update public.attribute_defs set hint = 'באילו גילים אפשר להאמין לך על המסך? לא חייב להיות הגיל האמיתי. למשל: בת 28 שנראית צעירה יכולה למלא 22 עד 30. מלהקים מחפשים לפי גיל הדמות, והטווח הזה קובע לאילו משרות תקבל/י התאמה.' where id = 'playing_age';
