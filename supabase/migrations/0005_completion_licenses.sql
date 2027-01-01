-- Card completion (80% unlocks contact, applications, search) and verified licenses with expiry.

-- 0. the old license attributes (driving, licenses) stay in the table but are hidden in the site and not counted

-- 1. completion
create or replace function public.compute_completion(p_roles text[], p_pub jsonb, p_priv jsonb, p_bio text, p_media text[], p_minor boolean)
returns int language sql stable security definer set search_path = '' as $$
  with g as (select distinct r.grp from public.roles r where r.id = any(coalesce(p_roles,'{}'))),
  rel as (select d.id from public.attribute_defs d
          where d.active and d.id not in ('open_wear','driving','licenses')
            and (d.scope = 'shared' or d.scope in (select grp from g))
            and (not coalesce(p_minor,false) or d.allowed_minors)),
  ans as (select count(*) n from rel where coalesce(p_pub,'{}'::jsonb) ? rel.id or coalesce(p_priv,'{}'::jsonb) ? rel.id)
  select case when not exists (select 1 from g) then 0 else
    round(100.0 * ((select n from ans) + (case when btrim(coalesce(p_bio,'')) <> '' then 1 else 0 end) + least(coalesce(cardinality(p_media),0),3))
          / ((select count(*) from rel) + 4))::int end
$$;
revoke all on function public.compute_completion(text[], jsonb, jsonb, text, text[], boolean) from public, anon, authenticated;

alter table public.cards add column if not exists completion int not null default 0;

create or replace function public.set_card_completion() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.completion := public.compute_completion(new.roles, new.attrs,
    (select attrs from public.cards_private where owner = new.owner), new.bio, new.media, new.is_minor);
  return new;
end $$;
revoke all on function public.set_card_completion() from public, anon, authenticated;
drop trigger if exists zz_set_card_completion on public.cards;
create trigger zz_set_card_completion before insert or update on public.cards for each row execute function public.set_card_completion();

create or replace function public.sync_completion_from_private() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform set_config('setmatch.sync', 'on', true);
  update public.cards set completion = public.compute_completion(roles, attrs, new.attrs, bio, media, is_minor) where owner = new.owner;
  perform set_config('setmatch.sync', 'off', true);
  return new;
end $$;
revoke all on function public.sync_completion_from_private() from public, anon, authenticated;
drop trigger if exists sync_completion_from_private on public.cards_private;
create trigger sync_completion_from_private after insert or update on public.cards_private for each row execute function public.sync_completion_from_private();

-- existing cards get their completion on their next update

-- choice attributes of an approved card can be completed directly; name, roles, region, bio and photos still go through review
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
  if tg_op = 'UPDATE' and current_setting('setmatch.sync', true) = 'on' then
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

-- which permission opens at which completion percent (adjustable without code changes)
create table if not exists public.completion_thresholds (feature text primary key, label_he text not null, min_pct int not null check (min_pct between 0 and 100));
alter table public.completion_thresholds enable row level security;
drop policy if exists "thresholds readable" on public.completion_thresholds;
create policy "thresholds readable" on public.completion_thresholds for select using (true);
insert into public.completion_thresholds(feature, label_he, min_pct) values
 ('contact','שליחת פניות לכרטיסים',80), ('apply','הגשת מועמדות למשרות',80),
 ('search','הופעה בחיפוש ובסינון',80), ('alerts','התראות התאמה למשרות',80)
on conflict (feature) do nothing;

-- approved, and either no card (agency), admin, or own card completion reached the feature's threshold
create or replace function public.meets_threshold(p_feature text) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.is_approved_member() and (
    public.is_admin()
    or (select account_type from public.accounts where id = (select auth.uid())) = 'agency'
    or coalesce((select completion from public.cards where owner = (select auth.uid())), 0)
       >= coalesce((select min_pct from public.completion_thresholds where feature = p_feature), 80))
$$;
revoke all on function public.meets_threshold(text) from public, anon;
grant execute on function public.meets_threshold(text) to authenticated;

create or replace function public.guard_contact_requests() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if public.is_admin() then return new; end if;
  if tg_op = 'INSERT' then
    if new.sender <> (select auth.uid()) or not public.is_approved_member() then raise exception 'NOT_ALLOWED'; end if;
    if public.restriction_active(new.sender, 'contact') then raise exception 'RESTRICTED_NO_CONTACT'; end if;
    if not public.meets_threshold('contact') then raise exception 'CARD_INCOMPLETE'; end if;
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
    if not public.meets_threshold('apply') then raise exception 'CARD_INCOMPLETE'; end if;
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

-- 2. licenses
create table if not exists public.license_types (
  code text primary key, grp text not null, name_he text not null, descr text not null default '',
  doc_group text not null, sort int not null, active boolean not null default true);
alter table public.license_types enable row level security;
drop policy if exists "license types readable" on public.license_types;
create policy "license types readable" on public.license_types for select using (true);

insert into public.license_types(code, grp, name_he, descr, doc_group, sort) values
 ('A2','דו גלגלי','A2','אופנוע עד 14.6 כ"ס','driving',10),
 ('A1','דו גלגלי','A1','אופנוע עד 47.46 כ"ס','driving',11),
 ('A','דו גלגלי','A','אופנוע בלי הגבלה','driving',12),
 ('B','רכב פרטי','B','עד 3.5 טון ועד 8 נוסעים','driving',20),
 ('B_MANUAL','רכב פרטי','גיר ידני','נהיגה ברכב עם הילוכים','driving',21),
 ('C1','משא','C1','משא עד 12 טון','driving',30),
 ('C','משא','C','משא כבד','driving',31),
 ('CE','משא','C+E','משא עם גרור','driving',32),
 ('D3','הסעת נוסעים','D3','אוטובוס זעיר פרטי','driving',40),
 ('D2','הסעת נוסעים','D2','אוטובוס זעיר ציבורי','driving',41),
 ('D1','הסעת נוסעים','D1','רכב ציבורי עד 16 נוסעים','driving',42),
 ('D','הסעת נוסעים','D','אוטובוס','driving',43),
 ('T1','טרקטור','1','טרקטור','driving',50),
 ('BOAT11','שיט','משיט 11','אופנוע ים','boat',60),
 ('BOAT12','שיט','משיט 12','סירה מהירה','boat',61),
 ('BOAT30','שיט','משיט 30','יאכטה','boat',62),
 ('DRONE','תעופה ורחפן','רחפן','היתר מטיס כטב"מ','drone',70),
 ('PPL','תעופה ורחפן','טיס פרטי','רישיון טיס פרטי','pilot',71),
 ('CPL','תעופה ורחפן','טיס מסחרי','רישיון טיס','pilot',72),
 ('DIVE','צלילה','צלילה','הסמכת צולל','dive',80)
on conflict (code) do update set grp = excluded.grp, name_he = excluded.name_he, descr = excluded.descr, doc_group = excluded.doc_group, sort = excluded.sort;

create table if not exists public.member_licenses (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null references public.accounts(id) on delete cascade,
  code text not null references public.license_types(code),
  expires_on date,
  status text not null default 'pending' check (status in ('pending','approved','rejected','more_info')),
  doc_path text,
  note text,
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (owner, code));
alter table public.member_licenses enable row level security;
drop policy if exists "licenses own or admin" on public.member_licenses;
create policy "licenses own or admin" on public.member_licenses for select using (owner = (select auth.uid()) or public.is_admin());
drop policy if exists "licenses insert own" on public.member_licenses;
create policy "licenses insert own" on public.member_licenses for insert with check (owner = (select auth.uid()));
drop policy if exists "licenses update own or admin" on public.member_licenses;
create policy "licenses update own or admin" on public.member_licenses for update using (owner = (select auth.uid()) or public.is_admin());
drop policy if exists "licenses delete own or admin" on public.member_licenses;
create policy "licenses delete own or admin" on public.member_licenses for delete using (owner = (select auth.uid()) or public.is_admin());

create or replace function public.guard_member_licenses() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if public.is_admin() then new.updated_at := now(); return new; end if;
  if new.doc_path is null or split_part(new.doc_path, '/', 1) <> (select auth.uid())::text then raise exception 'LICENSE_DOC_REQUIRED'; end if;
  if new.expires_on is null or new.expires_on < current_date then raise exception 'LICENSE_EXPIRY_REQUIRED'; end if;
  if tg_op = 'UPDATE' and (new.owner <> old.owner or new.code <> old.code) then raise exception 'NOT_ALLOWED'; end if;
  if tg_op = 'UPDATE' and new.doc_path is not distinct from old.doc_path then raise exception 'NOT_ALLOWED'; end if;
  new.status := 'pending'; new.note := null; new.reviewed_at := null; new.updated_at := now();
  return new;
end $$;
revoke all on function public.guard_member_licenses() from public, anon, authenticated;
drop trigger if exists guard_member_licenses on public.member_licenses;
create trigger guard_member_licenses before insert or update on public.member_licenses for each row execute function public.guard_member_licenses();

-- what others see on a card: valid, approved licenses only (codes and names, no dates or documents)
create or replace function public.card_licenses(p_owner uuid) returns table(code text, name_he text, grp text)
language sql stable security definer set search_path = '' as $$
  select t.code, t.name_he, t.grp from public.member_licenses l join public.license_types t on t.code = l.code
  where l.owner = p_owner and l.status = 'approved' and l.expires_on >= current_date
    and exists (select 1 from public.cards c where c.owner = p_owner and public.can_view_card(c.owner, c.status, c.is_minor))
  order by t.sort
$$;
revoke all on function public.card_licenses(uuid) from public, anon;
grant execute on function public.card_licenses(uuid) to authenticated;

-- admin decision for one uploaded document (covers all the codes that share it)
create or replace function public.admin_review_license_doc(p_doc text, p_decision text, p_codes text[], p_expires date, p_note text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_owner uuid;
begin
  if not public.is_admin() then raise exception 'NOT_ALLOWED'; end if;
  select owner into v_owner from public.member_licenses where doc_path = p_doc limit 1;
  if v_owner is null then raise exception 'NOT_FOUND'; end if;
  if p_decision = 'approve' then
    if p_expires is null or p_expires < current_date then raise exception 'LICENSE_EXPIRY_REQUIRED'; end if;
    update public.member_licenses set status = 'approved', expires_on = p_expires, doc_path = null, note = null, reviewed_at = now()
      where doc_path = p_doc and code = any(coalesce(p_codes, '{}'));
    update public.member_licenses set status = 'rejected', doc_path = null, note = coalesce(p_note, 'הדרגה לא מופיעה במסמך'), reviewed_at = now()
      where doc_path = p_doc;
  elsif p_decision in ('rejected','more_info') then
    update public.member_licenses set status = p_decision, doc_path = null, note = p_note, reviewed_at = now() where doc_path = p_doc;
  else raise exception 'NOT_ALLOWED';
  end if;
  perform public.admin_log('license:' || p_decision, 'account', v_owner::text, jsonb_build_object('codes', p_codes, 'expires', p_expires, 'note', p_note));
end $$;
revoke all on function public.admin_review_license_doc(text, text, text[], date, text) from public, anon;
grant execute on function public.admin_review_license_doc(text, text, text[], date, text) to authenticated;

-- license upload requires the user's declaration (recorded per upload)
alter table public.member_licenses add column if not exists declared_at timestamptz;
-- guard_member_licenses additionally raises LICENSE_DECLARATION_REQUIRED when declared_at is missing or older than an hour
