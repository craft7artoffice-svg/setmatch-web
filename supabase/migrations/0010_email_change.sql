-- Moving an existing account to a new email (canvas S45): someone who signs up with a new email and an ID number that already
-- has an account asks to move that account to the new email. The change happens only after proof: team verification of an ID
-- photo and selfie (works now), or a link to the old email (after the email service is connected).

create table if not exists public.email_change_requests (
  id uuid primary key default gen_random_uuid(),
  account uuid references public.accounts(id) on delete cascade,
  requester uuid references public.accounts(id) on delete set null,
  new_email text not null,
  method text not null check (method in ('docs','old_email')),
  reason text,
  id_doc text, selfie_doc text,
  status text not null default 'pending' check (status in ('pending','more_info','approved','rejected','blocked')),
  admin_note text,
  created_at timestamptz not null default now(),
  decided_at timestamptz);
alter table public.email_change_requests enable row level security;
create policy "email change own or admin" on public.email_change_requests for select using (requester = (select auth.uid()) or public.is_admin());
create unique index if not exists email_change_one_open on public.email_change_requests (account) where status in ('pending','more_info');

create table if not exists public.id_lookups (who uuid not null, at timestamptz not null default now());
alter table public.id_lookups enable row level security;

create or replace function public.mask_email(e text) returns text
language sql immutable set search_path = '' as $$
  select case when e is null or position('@' in e) = 0 then null else
    left(split_part(e, '@', 1), 1) || '***@' || left(split_part(e, '@', 2), 1) || '***.' || reverse(split_part(reverse(split_part(e, '@', 2)), '.', 1)) end
$$;

-- who has this ID: only a masked email, at most 5 lookups a day, and only for a signed-in account without an ID of its own
create or replace function public.id_owner_hint(p_id_number text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := (select auth.uid()); v_acc uuid; v_email text;
begin
  if v_me is null then raise exception 'NOT_ALLOWED'; end if;
  if exists (select 1 from public.accounts_private where id = v_me and id_number is not null) then raise exception 'NOT_ALLOWED'; end if;
  if (select count(*) from public.id_lookups where who = v_me and at > now() - interval '1 day') >= 5 then raise exception 'TOO_MANY_LOOKUPS'; end if;
  insert into public.id_lookups (who) values (v_me);
  select p.id into v_acc from public.accounts_private p where p.id_number = btrim(p_id_number) and p.id <> v_me;
  if v_acc is null then return '{"found":false}'; end if;
  if exists (select 1 from public.account_enforcement e where e.id = v_acc and e.level = 'removed') then return '{"found":true,"removed":true}'; end if;
  select email into v_email from auth.users where id = v_acc;
  return jsonb_build_object('found', true, 'removed', false, 'email', public.mask_email(v_email),
    'open', exists (select 1 from public.email_change_requests r where r.account = v_acc and r.status in ('pending','more_info')));
end $$;

create or replace function public.request_email_change(p_id_number text, p_method text, p_reason text, p_id_doc text, p_selfie text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := (select auth.uid()); v_acc uuid; v_email text; v_id uuid;
begin
  if v_me is null then raise exception 'NOT_ALLOWED'; end if;
  if exists (select 1 from public.accounts_private where id = v_me and id_number is not null) then raise exception 'NOT_ALLOWED'; end if;
  if p_method <> 'docs' then raise exception 'EMAIL_SERVICE_PENDING'; end if;
  select p.id into v_acc from public.accounts_private p where p.id_number = btrim(p_id_number) and p.id <> v_me;
  if v_acc is null then raise exception 'NOT_FOUND'; end if;
  if exists (select 1 from public.account_enforcement e where e.id = v_acc and e.level = 'removed') then raise exception 'ACCOUNT_REMOVED'; end if;
  if exists (select 1 from public.email_change_requests r where r.account = v_acc and r.status in ('pending','more_info')) then raise exception 'EMAIL_CHANGE_OPEN'; end if;
  if p_id_doc is null or p_selfie is null or split_part(p_id_doc, '/', 1) <> v_me::text or split_part(p_selfie, '/', 1) <> v_me::text then raise exception 'EMAIL_CHANGE_DOCS'; end if;
  if length(coalesce(p_reason,'')) > 300 then raise exception 'HS_FIELD_TOO_LONG'; end if;
  perform public.check_text(p_reason);
  select email into v_email from auth.users where id = v_me;
  insert into public.email_change_requests (account, requester, new_email, method, reason, id_doc, selfie_doc)
    values (v_acc, v_me, v_email, 'docs', nullif(btrim(p_reason),''), p_id_doc, p_selfie) returning id into v_id;
  return v_id;
end $$;

-- the requester's own view: status only, never details of the existing account
create or replace function public.my_email_change() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce((select jsonb_build_object('id', r.id, 'status', r.status, 'note', case when r.status in ('more_info','rejected') then r.admin_note end, 'at', r.created_at)
    from public.email_change_requests r where r.requester = (select auth.uid()) order by r.created_at desc limit 1), 'null'::jsonb)
$$;

-- the requester adds documents after "more info"
create or replace function public.update_email_change_docs(p_id uuid, p_id_doc text, p_selfie text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_me uuid := (select auth.uid());
begin
  if p_id_doc is null or p_selfie is null or split_part(p_id_doc, '/', 1) <> v_me::text or split_part(p_selfie, '/', 1) <> v_me::text then raise exception 'EMAIL_CHANGE_DOCS'; end if;
  update public.email_change_requests set id_doc = p_id_doc, selfie_doc = p_selfie, status = 'pending'
    where id = p_id and requester = v_me and status = 'more_info';
  if not found then raise exception 'NOT_ALLOWED'; end if;
end $$;

create or replace function public.admin_email_changes() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'NOT_ALLOWED'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', r.id, 'status', r.status, 'at', r.created_at, 'reason', r.reason, 'new_email', r.new_email,
      'id_doc', r.id_doc, 'selfie_doc', r.selfie_doc, 'admin_note', r.admin_note,
      'account', jsonb_build_object('id', r.account, 'name', concat_ws(' ', p.first_name, p.last_name),
        'id_tail', right(p.id_number, 2), 'email', (select email from auth.users u where u.id = r.account),
        'created', (select created_at from public.accounts a where a.id = r.account),
        'reviews', (select count(*) from public.reviews v where v.subject = r.account),
        'reports', (select count(*) from public.reports x where x.target_user = r.account),
        'level', (select e.level from public.account_enforcement e where e.id = r.account)))
    order by r.created_at)
    from public.email_change_requests r left join public.accounts_private p on p.id = r.account
    where r.status in ('pending','more_info')), '[]'::jsonb);
end $$;

-- approve: the requester's new (empty) account is deleted and the existing account moves to the new email
create or replace function public.admin_decide_email_change(p_id uuid, p_decision text, p_note text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r record; v_docs jsonb;
begin
  if not public.is_admin() then raise exception 'NOT_ALLOWED'; end if;
  select * into r from public.email_change_requests where id = p_id for update;
  if r is null or r.status not in ('pending','more_info') then raise exception 'NOT_FOUND'; end if;
  if p_decision in ('more_info','rejected','blocked') and btrim(coalesce(p_note,'')) = '' then raise exception 'REASON_REQUIRED'; end if;
  v_docs := jsonb_build_array(r.id_doc, r.selfie_doc);
  if p_decision = 'approved' then
    if r.requester is not null then
      if exists (select 1 from public.cards where owner = r.requester) or exists (select 1 from public.handshakes where r.requester in (party_a, party_b)) then
        raise exception 'REQUESTER_NOT_EMPTY';
      end if;
      delete from auth.users where id = r.requester;
    end if;
    update auth.users set email = r.new_email, email_confirmed_at = coalesce(email_confirmed_at, now()), updated_at = now() where id = r.account;
    update auth.identities set identity_data = jsonb_set(coalesce(identity_data, '{}'), '{email}', to_jsonb(r.new_email)), updated_at = now()
      where user_id = r.account and provider = 'email';
    update public.email_change_requests set status = 'approved', admin_note = nullif(btrim(p_note),''), decided_at = now(), id_doc = null, selfie_doc = null where id = p_id;
  elsif p_decision in ('more_info','rejected','blocked') then
    update public.email_change_requests set status = p_decision, admin_note = btrim(p_note), decided_at = case when p_decision = 'more_info' then null else now() end,
      id_doc = case when p_decision = 'more_info' then id_doc end, selfie_doc = case when p_decision = 'more_info' then selfie_doc end where id = p_id;
  else raise exception 'NOT_ALLOWED';
  end if;
  perform public.admin_log('email_change:' || p_decision, 'account', r.account::text, jsonb_build_object('request', p_id, 'note', p_note));
  return case when p_decision = 'more_info' then '[]'::jsonb else v_docs end;
end $$;

do $$ declare f text; begin
  foreach f in array array['id_owner_hint(text)','request_email_change(text,text,text,text,text)','my_email_change()','update_email_change_docs(uuid,text,text)',
    'admin_email_changes()','admin_decide_email_change(uuid,text,text)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
