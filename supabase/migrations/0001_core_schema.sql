-- SetMatch core schema
-- Principle: protection lives in the database (RLS + triggers), not only in the site.
-- Private data never sits in a table that other users can read.

------------------------------------------------------------
-- 0. Admins and helper functions
------------------------------------------------------------
create table public.admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.admins enable row level security;
-- no policies: only security definer functions read it

create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = ''
as $$ select exists (select 1 from public.admins where user_id = (select auth.uid())) $$;

------------------------------------------------------------
-- 1. Reference lists (edited by admin without code)
------------------------------------------------------------
create table public.regions (
  id text primary key,
  name_he text not null,
  sort int not null default 0
);

create table public.roles (
  id text primary key,
  name_he text not null,
  grp text not null check (grp in ('talent','pro')),
  min_age int not null default 0,
  notes text not null default '',
  active boolean not null default true,
  sort int not null default 0
);

create table public.attribute_defs (
  id text primary key,
  name_he text not null,
  scope text not null check (scope in ('shared','talent','pro','agency')),
  topic text not null default '',
  kind text not null default '',
  options_text text not null default '',
  options jsonb not null default '[]'::jsonb,
  unit text not null default '',
  required boolean not null default false,
  filterable boolean not null default false,
  is_public boolean not null default false,   -- may be stored on the public card
  public_rule text not null default '',       -- original wording from the sheet
  allowed_minors boolean not null default false,
  in_jobs text not null default '',
  refresh_months int,
  notes text not null default '',
  active boolean not null default true,
  sort int not null default 0
);

alter table public.regions enable row level security;
alter table public.roles enable row level security;
alter table public.attribute_defs enable row level security;

create policy "reference readable by all" on public.regions for select using (true);
create policy "reference readable by all" on public.roles for select using (true);
create policy "reference readable by all" on public.attribute_defs for select using (true);
create policy "admin manages regions" on public.regions for all using (public.is_admin()) with check (public.is_admin());
create policy "admin manages roles" on public.roles for all using (public.is_admin()) with check (public.is_admin());
create policy "admin manages attributes" on public.attribute_defs for all using (public.is_admin()) with check (public.is_admin());

------------------------------------------------------------
-- 2. Accounts (one person = one account)
------------------------------------------------------------
create table public.accounts (
  id uuid primary key references auth.users(id) on delete cascade,
  account_type text not null default 'personal' check (account_type in ('personal','agency')),
  is_minor boolean not null default false,          -- set only by trigger from birth date
  verification text not null default 'unverified'
    check (verification in ('unverified','submitted','approved','rejected','more_info')),
  created_at timestamptz not null default now(),
  verified_at timestamptz
);
alter table public.accounts enable row level security;

-- Enforcement level: staff only (never visible to the user)
create table public.account_enforcement (
  id uuid primary key references public.accounts(id) on delete cascade,
  level text not null default 'ok' check (level in ('ok','warning','suspended','blocked')),
  note text,
  updated_at timestamptz not null default now()
);
alter table public.account_enforcement enable row level security;
create policy "enforcement admin only" on public.account_enforcement for all using (public.is_admin()) with check (public.is_admin());

-- Private personal details: owner and admin only
create table public.accounts_private (
  id uuid primary key references public.accounts(id) on delete cascade,
  full_name text,
  id_number text unique,
  phone text,
  birth_date date,
  home_city text,
  filled_by text check (filled_by in ('self','parent','guardian')),
  guardian_name text,
  guardian_id_number text,
  guardian_phone text,
  marketing_opt_in boolean not null default false,
  honesty_declared_at timestamptz,
  terms_accepted_at timestamptz,
  updated_at timestamptz not null default now()
);
alter table public.accounts_private enable row level security;

-- viewer helpers
create or replace function public.my_verification()
returns text language sql stable security definer set search_path = ''
as $$ select verification from public.accounts where id = (select auth.uid()) $$;

create or replace function public.is_active_member()
returns boolean language sql stable security definer set search_path = ''
as $$ select exists (select 1 from public.accounts a
                     where a.id = (select auth.uid())
                       and coalesce((select e.level from public.account_enforcement e where e.id = a.id),'ok') in ('ok','warning')) $$;

create or replace function public.is_approved_member()
returns boolean language sql stable security definer set search_path = ''
as $$ select exists (select 1 from public.accounts a
                     where a.id = (select auth.uid()) and a.verification = 'approved'
                       and coalesce((select e.level from public.account_enforcement e where e.id = a.id),'ok') in ('ok','warning')) $$;

-- Israeli ID check digit
create or replace function public.valid_il_id(p text)
returns boolean language plpgsql immutable set search_path = ''
as $$
declare s int := 0; d int; i int; v text;
begin
  if p is null or p !~ '^\d{5,9}$' then return false; end if;
  v := lpad(p, 9, '0');
  for i in 1..9 loop
    d := substr(v, i, 1)::int * (case when i % 2 = 1 then 1 else 2 end);
    if d > 9 then d := d - 9; end if;
    s := s + d;
  end loop;
  return s % 10 = 0;
end $$;

-- new auth user -> account row
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.accounts (id) values (new.id) on conflict do nothing;
  insert into public.accounts_private (id) values (new.id) on conflict do nothing;
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- guard account columns: users may only move unverified/more_info/rejected -> submitted
-- and choose account_type while unverified
create or replace function public.guard_accounts()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if public.is_admin() then
    if new.verification = 'approved' and old.verification <> 'approved' then new.verified_at := now(); end if;
    return new;
  end if;
  if current_setting('setmatch.sync', true) = 'on' then return new; end if;
  if new.id <> old.id or new.is_minor <> old.is_minor
     or new.created_at <> old.created_at or new.verified_at is distinct from old.verified_at then
    raise exception 'NOT_ALLOWED';
  end if;
  if new.account_type <> old.account_type and old.verification <> 'unverified' then
    raise exception 'NOT_ALLOWED';
  end if;
  if new.account_type = 'agency' and old.is_minor then raise exception 'MINOR_CANNOT_REGISTER_AGENCY'; end if;
  if new.verification <> old.verification then
    if not (new.verification = 'submitted' and old.verification in ('unverified','more_info','rejected')) then
      raise exception 'NOT_ALLOWED';
    end if;
  end if;
  return new;
end $$;
create trigger guard_accounts before update on public.accounts
  for each row execute function public.guard_accounts();

-- validate private details + derive minor status from birth date
create or replace function public.guard_accounts_private()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare v_state text; v_type text; v_minor boolean;
begin
  select verification, account_type into v_state, v_type from public.accounts where id = new.id;
  -- personal details are locked once submitted (changes go through a correction request to admin)
  if tg_op = 'UPDATE' and not public.is_admin() and v_state in ('submitted','approved') then
    if new.full_name is distinct from old.full_name or new.id_number is distinct from old.id_number
       or new.birth_date is distinct from old.birth_date or new.guardian_id_number is distinct from old.guardian_id_number then
      raise exception 'PERSONAL_DETAILS_LOCKED';
    end if;
  end if;
  if new.id_number is not null and not public.valid_il_id(new.id_number) then raise exception 'INVALID_ID_NUMBER'; end if;
  if new.guardian_id_number is not null and not public.valid_il_id(new.guardian_id_number) then raise exception 'INVALID_GUARDIAN_ID'; end if;
  if new.birth_date is not null then
    if new.birth_date > current_date or new.birth_date < current_date - interval '110 years' then raise exception 'INVALID_BIRTH_DATE'; end if;
    v_minor := new.birth_date > (current_date - interval '18 years');
    if v_minor and v_type = 'agency' then raise exception 'MINOR_CANNOT_REGISTER_AGENCY'; end if;
    if v_minor and coalesce(new.filled_by,'self') = 'self' then raise exception 'MINOR_NEEDS_PARENT'; end if;
  end if;
  new.updated_at := now();
  return new;
end $$;
create trigger guard_accounts_private before insert or update on public.accounts_private
  for each row execute function public.guard_accounts_private();

-- after the row is saved: sync minor status to the account and the card (age band is recomputed there)
create or replace function public.sync_minor_status()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare v_minor boolean;
begin
  if new.birth_date is null then return new; end if;
  v_minor := new.birth_date > (current_date - interval '18 years');
  perform set_config('setmatch.sync', 'on', true);
  update public.accounts set is_minor = v_minor where id = new.id and is_minor <> v_minor;
  update public.cards set is_minor = v_minor where owner = new.id;
  perform set_config('setmatch.sync', 'off', true);
  return new;
end $$;
create trigger sync_minor_status after insert or update of birth_date on public.accounts_private
  for each row execute function public.sync_minor_status();

create policy "own account readable" on public.accounts for select using (id = (select auth.uid()) or public.is_admin());
create policy "own account updatable" on public.accounts for update using (id = (select auth.uid()) or public.is_admin());
create policy "own private readable" on public.accounts_private for select using (id = (select auth.uid()) or public.is_admin());
create policy "own private updatable" on public.accounts_private for update using (id = (select auth.uid()) or public.is_admin());


------------------------------------------------------------
-- 3. Text filter (contact details + blocked words)
------------------------------------------------------------
create table public.blocked_words (
  word text primary key,
  level text not null check (level in ('block','review','allow'))
);
alter table public.blocked_words enable row level security;
create policy "admin manages blocked words" on public.blocked_words for all using (public.is_admin()) with check (public.is_admin());

create or replace function public.normalize_text(p text)
returns text language sql immutable set search_path = ''
as $$
  select translate(
           lower(regexp_replace(coalesce(p,''), '[\u0591-\u05C7]', '', 'g')),   -- strip niqqud
           'ךםןףץ013457@$',
           'כמנפצoleastas')
$$;

-- returns 'ok' | 'review' ; raises on block
create or replace function public.check_text(p text)
returns text language plpgsql stable security definer set search_path = ''
as $$
declare n text; squeezed text; w record; result text := 'ok';
begin
  if p is null or btrim(p) = '' then return 'ok'; end if;
  -- contact details: phone numbers, emails, links, @handles
  if p ~ '(\+?972[\s\-]?|(^|[^0-9])0)(5\d|7\d|[23489])[\s\-\.]?\d{3}[\s\-\.]?\d{4}'
     or p ~* '[a-z0-9._%+\-]+@[a-z0-9.\-]+\.[a-z]{2,}'
     or p ~* '(https?://|www\.|\.com\b|\.co\.il\b|wa\.me|t\.me|bit\.ly)'
     or p ~ '(^|\s)@[A-Za-z0-9_.]{3,}' then
    raise exception 'TEXT_HAS_CONTACT_DETAILS';
  end if;
  n := public.normalize_text(p);
  squeezed := regexp_replace(n, '[\s\.\-_\*]+', '', 'g');
  for w in select word, level from public.blocked_words where level <> 'allow' loop
    if n ~ ('(^|[^a-zא-ת])[והבלשמכ]?' || public.normalize_text(w.word) || '($|[^a-zא-ת])')
       or (length(w.word) >= 5 and squeezed like '%' || regexp_replace(public.normalize_text(w.word), '\s', '', 'g') || '%'
           and not exists (select 1 from public.blocked_words a where a.level = 'allow'
                           and squeezed like '%' || public.normalize_text(a.word) || '%')) then
      if w.level = 'block' then raise exception 'TEXT_BLOCKED'; end if;
      result := 'review';
    end if;
  end loop;
  return result;
end $$;

------------------------------------------------------------
-- 4. Cards (public card + private attributes)
------------------------------------------------------------
create table public.cards (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null unique references public.accounts(id) on delete cascade,
  first_name text not null default '',
  roles text[] not null default '{}',
  region text references public.regions(id),
  attrs jsonb not null default '{}'::jsonb,       -- public attributes only
  bio text not null default '',
  avatar_path text,
  media text[] not null default '{}',             -- approved media paths only
  status text not null default 'draft' check (status in ('draft','pending','approved','rejected','hidden')),
  is_minor boolean not null default false,        -- synced by trigger
  age_band text,                                   -- synced by trigger; never the exact age
  available_today date,
  created_at timestamptz not null default now(),
  approved_at timestamptz
);
alter table public.cards enable row level security;

create table public.cards_private (
  owner uuid primary key references public.accounts(id) on delete cascade,
  attrs jsonb not null default '{}'::jsonb,       -- private attributes (used for matching only)
  updated_at timestamptz not null default now()
);
alter table public.cards_private enable row level security;

-- validates attribute keys against the sheet rules
create or replace function public.validate_attrs(p_attrs jsonb, p_public boolean, p_minor boolean)
returns void language plpgsql stable security definer set search_path = ''
as $$
declare k text; d record;
begin
  for k in select jsonb_object_keys(coalesce(p_attrs,'{}'::jsonb)) loop
    select * into d from public.attribute_defs where id = k and active;
    if not found then raise exception 'UNKNOWN_ATTRIBUTE %', k; end if;
    if p_public and not d.is_public then raise exception 'PRIVATE_ATTRIBUTE_ON_PUBLIC_CARD %', k; end if;
    if not p_public and d.is_public then raise exception 'PUBLIC_ATTRIBUTE_IN_PRIVATE %', k; end if;
    if p_minor and not d.allowed_minors then raise exception 'ATTRIBUTE_NOT_ALLOWED_FOR_MINORS %', k; end if;
  end loop;
end $$;

create or replace function public.validate_roles(p_roles text[], p_minor boolean)
returns void language plpgsql stable security definer set search_path = ''
as $$
declare r text; g text;
begin
  foreach r in array coalesce(p_roles,'{}') loop
    select grp into g from public.roles where id = r and active;
    if not found then raise exception 'UNKNOWN_ROLE %', r; end if;
    if p_minor and g <> 'talent' then raise exception 'MINOR_TALENT_ROLES_ONLY'; end if;
  end loop;
end $$;

create or replace function public.guard_cards()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare v_minor boolean; v_type text; v_birth date; v_age int;
begin
  select is_minor, account_type into v_minor, v_type from public.accounts where id = new.owner;
  if v_type = 'agency' then raise exception 'AGENCY_HAS_NO_CARD'; end if;
  new.is_minor := coalesce(v_minor, false);
  -- age is never stored on the card: only a 5-year band, or 'minor'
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
      -- after first approval, edits go through card_revisions; owner may only toggle "available today"
      if old.status in ('pending','approved','hidden') then
        if (new.first_name, new.roles, new.region, new.attrs, new.bio, new.avatar_path, new.status)
           is distinct from (old.first_name, old.roles, old.region, old.attrs, old.bio, old.avatar_path, old.status) then
          raise exception 'EDIT_VIA_REVISION';
        end if;
        if new.available_today is not null and new.available_today <> current_date then raise exception 'NOT_ALLOWED'; end if;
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
create trigger guard_cards before insert or update on public.cards
  for each row execute function public.guard_cards();

create or replace function public.guard_cards_private()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare v_minor boolean;
begin
  if not public.is_admin() and new.owner <> (select auth.uid()) then raise exception 'NOT_ALLOWED'; end if;
  select is_minor into v_minor from public.accounts where id = new.owner;
  perform public.validate_attrs(new.attrs, false, coalesce(v_minor,false));
  new.updated_at := now();
  return new;
end $$;
create trigger guard_cards_private before insert or update on public.cards_private
  for each row execute function public.guard_cards_private();

-- Who may see a card:
--   owner, admin, or an active member when the card is approved;
--   minors' cards only to members whose identity was approved.
create or replace function public.can_view_card(p_owner uuid, p_status text, p_minor boolean)
returns boolean language sql stable security definer set search_path = ''
as $$
  select p_owner = (select auth.uid())
      or public.is_admin()
      or (p_status = 'approved' and public.is_active_member()
          and (not p_minor or public.is_approved_member()))
$$;

create policy "cards visible by rule" on public.cards for select
  using (public.can_view_card(owner, status, is_minor));
create policy "owner creates card" on public.cards for insert with check (owner = (select auth.uid()) or public.is_admin());
create policy "owner updates card" on public.cards for update using (owner = (select auth.uid()) or public.is_admin());
create policy "admin deletes card" on public.cards for delete using (public.is_admin());

create policy "private attrs owner or admin" on public.cards_private for select using (owner = (select auth.uid()) or public.is_admin());
create policy "private attrs insert" on public.cards_private for insert with check (owner = (select auth.uid()) or public.is_admin());
create policy "private attrs update" on public.cards_private for update using (owner = (select auth.uid()) or public.is_admin());

-- Edits after approval: submitted as a revision, applied only by admin
create table public.card_revisions (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null references public.accounts(id) on delete cascade,
  payload jsonb not null default '{}'::jsonb,         -- first_name, roles, region, attrs, bio, avatar_path, media
  private_attrs jsonb,
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  review_note text,
  created_at timestamptz not null default now(),
  reviewed_at timestamptz
);
alter table public.card_revisions enable row level security;

create or replace function public.guard_card_revisions()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare v_minor boolean;
begin
  if not public.is_admin() then
    if tg_op = 'UPDATE' then raise exception 'NOT_ALLOWED'; end if;
    if new.owner <> (select auth.uid()) then raise exception 'NOT_ALLOWED'; end if;
    new.status := 'pending'; new.reviewed_at := null; new.review_note := null;
  end if;
  select is_minor into v_minor from public.accounts where id = new.owner;
  perform public.validate_attrs(coalesce(new.payload->'attrs','{}'::jsonb), true, coalesce(v_minor,false));
  if new.private_attrs is not null then perform public.validate_attrs(new.private_attrs, false, coalesce(v_minor,false)); end if;
  if new.payload ? 'roles' then
    perform public.validate_roles(array(select jsonb_array_elements_text(new.payload->'roles')), coalesce(v_minor,false));
  end if;
  perform public.check_text(new.payload->>'bio');
  return new;
end $$;
create trigger guard_card_revisions before insert or update on public.card_revisions
  for each row execute function public.guard_card_revisions();

create policy "revisions own or admin" on public.card_revisions for select using (owner = (select auth.uid()) or public.is_admin());
create policy "revisions insert own" on public.card_revisions for insert with check (owner = (select auth.uid()));
create policy "revisions admin update" on public.card_revisions for update using (public.is_admin());

------------------------------------------------------------
-- 5. Agencies (never listed in the directory)
------------------------------------------------------------
create table public.agencies (
  id uuid primary key default gen_random_uuid(),
  rep uuid not null unique references public.accounts(id) on delete cascade,
  name text not null,
  agency_type text not null check (agency_type in ('casting','production','content')),
  rep_role text not null default '',
  years_active int check (years_active between 0 and 50),
  production_kinds text[] not null default '{}',
  regions text[] not null default '{}',
  about text not null default '',
  status text not null default 'pending' check (status in ('pending','approved','rejected','suspended')),
  subscription_active boolean not null default false,
  created_at timestamptz not null default now()
);
create table public.agencies_private (
  agency_id uuid primary key references public.agencies(id) on delete cascade,
  business_id text,
  website text,
  past_work_links text,
  rep_work_email text
);
alter table public.agencies enable row level security;
alter table public.agencies_private enable row level security;

create or replace function public.guard_agencies()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare v_type text;
begin
  if not public.is_admin() then
    select account_type into v_type from public.accounts where id = new.rep;
    if new.rep <> (select auth.uid()) or v_type <> 'agency' then raise exception 'NOT_ALLOWED'; end if;
    if tg_op = 'INSERT' then new.status := 'pending'; new.subscription_active := false;
    elsif new.status <> old.status or new.subscription_active <> old.subscription_active then raise exception 'NOT_ALLOWED';
    end if;
  end if;
  perform public.check_text(new.about);
  perform public.check_text(new.name);
  return new;
end $$;
create trigger guard_agencies before insert or update on public.agencies
  for each row execute function public.guard_agencies();

create policy "agency visible to rep, admin, approved members" on public.agencies for select
  using (rep = (select auth.uid()) or public.is_admin() or (status = 'approved' and public.is_approved_member()));
create policy "agency insert by rep" on public.agencies for insert with check (rep = (select auth.uid()));
create policy "agency update by rep or admin" on public.agencies for update using (rep = (select auth.uid()) or public.is_admin());
create policy "agency private rep or admin" on public.agencies_private for all
  using (public.is_admin() or exists (select 1 from public.agencies a where a.id = agency_id and a.rep = (select auth.uid())))
  with check (public.is_admin() or exists (select 1 from public.agencies a where a.id = agency_id and a.rep = (select auth.uid())));

------------------------------------------------------------
-- 6. Contact requests (every request goes to admin first)
------------------------------------------------------------
create table public.contact_requests (
  id uuid primary key default gen_random_uuid(),
  sender uuid not null references public.accounts(id) on delete cascade,
  card_id uuid not null references public.cards(id) on delete cascade,
  message text not null,
  status text not null default 'pending_admin'
    check (status in ('pending_admin','forwarded','accepted','declined','rejected')),
  created_at timestamptz not null default now(),
  decided_at timestamptz
);
alter table public.contact_requests enable row level security;

create or replace function public.card_owner(p_card uuid)
returns uuid language sql stable security definer set search_path = ''
as $$ select owner from public.cards where id = p_card $$;

create or replace function public.guard_contact_requests()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if public.is_admin() then return new; end if;
  if tg_op = 'INSERT' then
    if new.sender <> (select auth.uid()) or not public.is_approved_member() then raise exception 'NOT_ALLOWED'; end if;
    if public.card_owner(new.card_id) = new.sender then raise exception 'NOT_ALLOWED'; end if;
    new.status := 'pending_admin'; new.decided_at := null;
    perform public.check_text(new.message);
  else
    -- card owner (or parent, who is the account holder of a minor) may accept/decline a forwarded request
    if public.card_owner(new.card_id) <> (select auth.uid()) or old.status <> 'forwarded'
       or new.status not in ('accepted','declined') or new.message <> old.message or new.sender <> old.sender then
      raise exception 'NOT_ALLOWED';
    end if;
    new.decided_at := now();
  end if;
  return new;
end $$;
create trigger guard_contact_requests before insert or update on public.contact_requests
  for each row execute function public.guard_contact_requests();

create policy "requests visible to sender, admin, owner after forwarding" on public.contact_requests for select
  using (sender = (select auth.uid()) or public.is_admin()
         or (status in ('forwarded','accepted','declined') and public.card_owner(card_id) = (select auth.uid())));
create policy "requests insert" on public.contact_requests for insert with check (sender = (select auth.uid()));
create policy "requests update" on public.contact_requests for update
  using (public.is_admin() or public.card_owner(card_id) = (select auth.uid()));

------------------------------------------------------------
-- 7. Jobs and applications
------------------------------------------------------------
create table public.jobs (
  id uuid primary key default gen_random_uuid(),
  publisher uuid not null references public.accounts(id) on delete cascade,
  agency_id uuid references public.agencies(id) on delete set null,
  title text not null,
  description text not null default '',
  roles text[] not null default '{}',
  region text references public.regions(id),
  shoot_city text,
  shoot_date date,
  wardrobe text not null check (wardrobe in ('regular','swimwear','lingerie')),
  for_minors boolean not null default false,
  requirements jsonb not null default '{}'::jsonb,   -- {hard:{attr:value}, soft:{attr:value}}
  budget text,
  slots int not null default 1 check (slots between 1 and 200),
  needs_review boolean not null default false,
  status text not null default 'pending' check (status in ('pending','approved','rejected','closed','expired')),
  expires_at timestamptz,
  created_at timestamptz not null default now(),
  approved_at timestamptz
);
alter table public.jobs enable row level security;

create or replace function public.guard_jobs()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare v_type text; v_sub boolean; r1 text; r2 text;
begin
  if new.for_minors and new.wardrobe <> 'regular' then raise exception 'MINORS_REGULAR_WARDROBE_ONLY'; end if;
  if not public.is_admin() then
    if tg_op = 'UPDATE' and (new.status <> old.status and not (new.status = 'closed')) then raise exception 'NOT_ALLOWED'; end if;
    if tg_op = 'INSERT' then
      if new.publisher <> (select auth.uid()) or not public.is_approved_member() then raise exception 'NOT_ALLOWED'; end if;
      select account_type into v_type from public.accounts where id = new.publisher;
      if v_type = 'agency' then
        select subscription_active into v_sub from public.agencies where rep = new.publisher and status = 'approved';
        if not coalesce(v_sub,false) then raise exception 'AGENCY_SUBSCRIPTION_REQUIRED'; end if;
      end if;
      new.status := 'pending'; new.approved_at := null;
      new.expires_at := least(coalesce(new.shoot_date::timestamptz + interval '1 day', now() + interval '7 days'), now() + interval '7 days');
    elsif (new.title, new.description, new.requirements, new.wardrobe, new.for_minors)
          is distinct from (old.title, old.description, old.requirements, old.wardrobe, old.for_minors) then
      -- any content change sends the job back to review
      new.status := 'pending'; new.approved_at := null;
    end if;
  else
    if new.status = 'approved' and (tg_op = 'INSERT' or old.status <> 'approved') then new.approved_at := now(); end if;
  end if;
  r1 := public.check_text(new.title);
  r2 := public.check_text(new.description);
  new.needs_review := (r1 = 'review' or r2 = 'review' or new.wardrobe <> 'regular');
  perform public.validate_roles(new.roles, false);
  return new;
end $$;
create trigger guard_jobs before insert or update on public.jobs
  for each row execute function public.guard_jobs();

create policy "jobs visible" on public.jobs for select
  using (publisher = (select auth.uid()) or public.is_admin()
         or (status = 'approved' and (expires_at is null or expires_at > now()) and public.is_active_member()));
create policy "jobs insert" on public.jobs for insert with check (publisher = (select auth.uid()));
create policy "jobs update" on public.jobs for update using (publisher = (select auth.uid()) or public.is_admin());

create table public.applications (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references public.jobs(id) on delete cascade,
  applicant uuid not null references public.accounts(id) on delete cascade,
  note text not null default '',
  status text not null default 'submitted' check (status in ('submitted','shortlisted','declined','withdrawn','hired')),
  created_at timestamptz not null default now(),
  unique (job_id, applicant)
);
alter table public.applications enable row level security;

create or replace function public.job_publisher(p_job uuid)
returns uuid language sql stable security definer set search_path = ''
as $$ select publisher from public.jobs where id = p_job $$;

create or replace function public.guard_applications()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare j record;
begin
  if public.is_admin() then return new; end if;
  if tg_op = 'INSERT' then
    select * into j from public.jobs where id = new.job_id;
    if new.applicant <> (select auth.uid()) or not public.is_approved_member()
       or j.status <> 'approved' or j.publisher = new.applicant then raise exception 'NOT_ALLOWED'; end if;
    new.status := 'submitted';
    perform public.check_text(new.note);
  else
    if (select auth.uid()) = new.applicant then
      if new.status <> 'withdrawn' or new.note <> old.note then raise exception 'NOT_ALLOWED'; end if;
    elsif (select auth.uid()) = public.job_publisher(new.job_id) then
      if new.status not in ('shortlisted','declined','hired') or new.note <> old.note then raise exception 'NOT_ALLOWED'; end if;
    else raise exception 'NOT_ALLOWED';
    end if;
  end if;
  return new;
end $$;
create trigger guard_applications before insert or update on public.applications
  for each row execute function public.guard_applications();

create policy "applications visible" on public.applications for select
  using (applicant = (select auth.uid()) or public.is_admin() or public.job_publisher(job_id) = (select auth.uid()));
create policy "applications insert" on public.applications for insert with check (applicant = (select auth.uid()));
create policy "applications update" on public.applications for update
  using (applicant = (select auth.uid()) or public.is_admin() or public.job_publisher(job_id) = (select auth.uid()));

------------------------------------------------------------
-- 8. Handshakes, reviews, reports, audit
------------------------------------------------------------
create table public.handshakes (
  id uuid primary key default gen_random_uuid(),
  job_id uuid references public.jobs(id) on delete set null,
  request_id uuid references public.contact_requests(id) on delete set null,
  party_a uuid not null references public.accounts(id),
  party_b uuid not null references public.accounts(id),
  terms jsonb not null default '{}'::jsonb,
  version int not null default 1,
  a_confirmed_at timestamptz,
  b_confirmed_at timestamptz,
  a_completed_at timestamptz,
  b_completed_at timestamptz,
  status text not null default 'draft' check (status in ('draft','locked','completed','cancelled')),
  created_at timestamptz not null default now(),
  check (party_a <> party_b)
);
alter table public.handshakes enable row level security;
create policy "handshake parties" on public.handshakes for select
  using (party_a = (select auth.uid()) or party_b = (select auth.uid()) or public.is_admin());
create policy "handshake insert by party" on public.handshakes for insert
  with check ((party_a = (select auth.uid()) and public.is_approved_member()) or public.is_admin());
create policy "handshake update by party" on public.handshakes for update
  using (party_a = (select auth.uid()) or party_b = (select auth.uid()) or public.is_admin());

create or replace function public.guard_handshakes()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if public.is_admin() then return new; end if;
  if tg_op = 'UPDATE' then
    if new.party_a <> old.party_a or new.party_b <> old.party_b then raise exception 'NOT_ALLOWED'; end if;
    if old.status = 'locked' and new.terms <> old.terms then raise exception 'HANDSHAKE_LOCKED'; end if;
    if new.terms <> old.terms then
      new.version := old.version + 1; new.a_confirmed_at := null; new.b_confirmed_at := null;
    end if;
    if new.a_confirmed_at is distinct from old.a_confirmed_at and (select auth.uid()) <> new.party_a then raise exception 'NOT_ALLOWED'; end if;
    if new.b_confirmed_at is distinct from old.b_confirmed_at and (select auth.uid()) <> new.party_b then raise exception 'NOT_ALLOWED'; end if;
    if new.a_completed_at is distinct from old.a_completed_at and (select auth.uid()) <> new.party_a then raise exception 'NOT_ALLOWED'; end if;
    if new.b_completed_at is distinct from old.b_completed_at and (select auth.uid()) <> new.party_b then raise exception 'NOT_ALLOWED'; end if;
    if new.status <> old.status and not (new.status = 'cancelled') then
      new.status := old.status;
    end if;
    if new.a_confirmed_at is not null and new.b_confirmed_at is not null and new.status = 'draft' then new.status := 'locked'; end if;
    if new.status = 'locked' and new.a_completed_at is not null and new.b_completed_at is not null then new.status := 'completed'; end if;
  else
    if not exists (
         select 1 from public.contact_requests cr
         where cr.id = new.request_id and cr.status = 'accepted'
           and ((cr.sender = new.party_a and public.card_owner(cr.card_id) = new.party_b)
             or (cr.sender = new.party_b and public.card_owner(cr.card_id) = new.party_a)))
       and not exists (
         select 1 from public.applications ap join public.jobs j on j.id = ap.job_id
         where ap.job_id = new.job_id and ap.status in ('shortlisted','hired')
           and ((ap.applicant = new.party_a and j.publisher = new.party_b)
             or (ap.applicant = new.party_b and j.publisher = new.party_a))) then
      raise exception 'HANDSHAKE_NEEDS_ACCEPTED_CONTACT';
    end if;
    new.status := 'draft'; new.a_confirmed_at := null; new.b_confirmed_at := null;
    new.a_completed_at := null; new.b_completed_at := null; new.version := 1;
  end if;
  return new;
end $$;
create trigger guard_handshakes before insert or update on public.handshakes
  for each row execute function public.guard_handshakes();

create table public.reviews (
  id uuid primary key default gen_random_uuid(),
  handshake_id uuid not null references public.handshakes(id) on delete cascade,
  author uuid not null references public.accounts(id),
  subject uuid not null references public.accounts(id),
  ratings jsonb not null default '{}'::jsonb,   -- professionalism, punctuality, communication (1-5)
  body text not null default '',
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  created_at timestamptz not null default now(),
  unique (handshake_id, author)
);
alter table public.reviews enable row level security;

create or replace function public.guard_reviews()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare h record;
begin
  if public.is_admin() then return new; end if;
  if tg_op = 'UPDATE' then raise exception 'NOT_ALLOWED'; end if;
  select * into h from public.handshakes where id = new.handshake_id;
  if h.status <> 'completed' or new.author <> (select auth.uid())
     or not ((h.party_a = new.author and h.party_b = new.subject) or (h.party_b = new.author and h.party_a = new.subject)) then
    raise exception 'NOT_ALLOWED';
  end if;
  new.status := 'pending';
  perform public.check_text(new.body);
  return new;
end $$;
create trigger guard_reviews before insert or update on public.reviews
  for each row execute function public.guard_reviews();

-- published reviews are visible to members, never about minors
create or replace function public.account_is_minor(p uuid)
returns boolean language sql stable security definer set search_path = ''
as $$ select coalesce((select is_minor from public.accounts where id = p), false) $$;

create policy "reviews visible" on public.reviews for select
  using (author = (select auth.uid()) or public.is_admin()
         or (status = 'approved' and public.is_active_member() and not public.account_is_minor(subject)));
create policy "reviews insert" on public.reviews for insert with check (author = (select auth.uid()));
-- "did the experience match?" answer: staff only, separate table
create table public.review_staff_answers (
  review_id uuid primary key references public.reviews(id) on delete cascade,
  experience_match text not null check (experience_match in ('yes','partly','no'))
);
alter table public.review_staff_answers enable row level security;
create policy "staff answers insert by author" on public.review_staff_answers for insert
  with check (exists (select 1 from public.reviews r where r.id = review_id and r.author = (select auth.uid())));
create policy "staff answers admin read" on public.review_staff_answers for select using (public.is_admin());

create table public.reports (
  id uuid primary key default gen_random_uuid(),
  reporter uuid references public.accounts(id) on delete set null,   -- never shown to the reported side
  target_type text not null check (target_type in ('card','job','agency','request','review','other')),
  target_id uuid,
  reason text not null,
  details text not null default '',
  minor_concern boolean not null default false,
  status text not null default 'open' check (status in ('open','in_review','closed')),
  created_at timestamptz not null default now()
);
alter table public.reports enable row level security;
create policy "reports insert by members" on public.reports for insert
  with check (reporter = (select auth.uid()));
create policy "reports admin only" on public.reports for select using (public.is_admin());
create policy "reports admin update" on public.reports for update using (public.is_admin());

create table public.audit_log (
  id bigint generated always as identity primary key,
  actor uuid,
  action text not null,
  target_type text,
  target_id text,
  details jsonb not null default '{}'::jsonb,
  at timestamptz not null default now()
);
alter table public.audit_log enable row level security;
create policy "audit admin read" on public.audit_log for select using (public.is_admin());

------------------------------------------------------------
-- 9. Admin actions (security definer, admin only, always logged)
------------------------------------------------------------
create or replace function public.admin_log(p_action text, p_type text, p_id text, p_details jsonb default '{}')
returns void language sql security definer set search_path = ''
as $$ insert into public.audit_log(actor, action, target_type, target_id, details)
      values ((select auth.uid()), p_action, p_type, p_id, coalesce(p_details,'{}')) $$;

create or replace function public.admin_set_verification(p_account uuid, p_state text, p_note text default null)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if not public.is_admin() then raise exception 'NOT_ALLOWED'; end if;
  update public.accounts set verification = p_state where id = p_account;
  perform public.admin_log('verification:' || p_state, 'account', p_account::text, jsonb_build_object('note', p_note));
end $$;

create or replace function public.admin_set_card_status(p_card uuid, p_state text, p_note text default null)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if not public.is_admin() then raise exception 'NOT_ALLOWED'; end if;
  update public.cards set status = p_state where id = p_card;
  perform public.admin_log('card:' || p_state, 'card', p_card::text, jsonb_build_object('note', p_note));
end $$;

create or replace function public.admin_apply_revision(p_rev uuid, p_approve boolean, p_note text default null)
returns void language plpgsql security definer set search_path = ''
as $$
declare r record; p jsonb;
begin
  if not public.is_admin() then raise exception 'NOT_ALLOWED'; end if;
  select * into r from public.card_revisions where id = p_rev and status = 'pending';
  if not found then raise exception 'NOT_FOUND'; end if;
  if p_approve then
    p := r.payload;
    update public.cards set
      first_name = coalesce(p->>'first_name', first_name),
      roles = case when p ? 'roles' then array(select jsonb_array_elements_text(p->'roles')) else roles end,
      region = coalesce(p->>'region', region),
      attrs = coalesce(p->'attrs', attrs),
      bio = coalesce(p->>'bio', bio),
      avatar_path = coalesce(p->>'avatar_path', avatar_path),
      media = case when p ? 'media' then array(select jsonb_array_elements_text(p->'media')) else media end
    where owner = r.owner;
    if r.private_attrs is not null then
      insert into public.cards_private(owner, attrs) values (r.owner, r.private_attrs)
      on conflict (owner) do update set attrs = excluded.attrs;
    end if;
  end if;
  update public.card_revisions set status = case when p_approve then 'approved' else 'rejected' end,
    review_note = p_note, reviewed_at = now() where id = p_rev;
  perform public.admin_log('revision:' || case when p_approve then 'approved' else 'rejected' end, 'card_revision', p_rev::text, jsonb_build_object('note', p_note));
end $$;

create or replace function public.admin_set_media(p_card uuid, p_media text[], p_avatar text)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if not public.is_admin() then raise exception 'NOT_ALLOWED'; end if;
  update public.cards set media = coalesce(p_media, '{}'), avatar_path = p_avatar where id = p_card;
  perform public.admin_log('media:approved', 'card', p_card::text, jsonb_build_object('count', coalesce(array_length(p_media,1),0)));
end $$;

------------------------------------------------------------
-- 10. Public homepage numbers (counts only, no people)
------------------------------------------------------------
create or replace function public.public_stats()
returns jsonb language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'talents', (select count(*) from public.cards c where c.status = 'approved'
                and exists (select 1 from public.roles r where r.id = any(c.roles) and r.grp = 'talent')),
    'pros',    (select count(*) from public.cards c where c.status = 'approved'
                and exists (select 1 from public.roles r where r.id = any(c.roles) and r.grp = 'pro')),
    'jobs',    (select count(*) from public.jobs where status in ('approved','closed')),
    'matches_month', 0
  )
$$;
grant execute on function public.public_stats() to anon, authenticated;

-- lock down functions: admin actions only for signed-in users (they also check is_admin inside);
-- internal helpers not callable from the API at all (e.g. probing the blocked-words list)
revoke execute on function public.admin_set_verification(uuid, text, text) from public, anon;
revoke execute on function public.admin_set_card_status(uuid, text, text) from public, anon;
revoke execute on function public.admin_apply_revision(uuid, boolean, text) from public, anon;
revoke execute on function public.admin_set_media(uuid, text[], text) from public, anon;
grant execute on function public.admin_set_verification(uuid, text, text) to authenticated;
grant execute on function public.admin_set_card_status(uuid, text, text) to authenticated;
grant execute on function public.admin_apply_revision(uuid, boolean, text) to authenticated;
grant execute on function public.admin_set_media(uuid, text[], text) to authenticated;
revoke execute on function public.admin_log(text, text, text, jsonb) from public, anon, authenticated;
revoke execute on function public.check_text(text) from public, anon, authenticated;
revoke execute on function public.validate_attrs(jsonb, boolean, boolean) from public, anon, authenticated;
revoke execute on function public.validate_roles(text[], boolean) from public, anon, authenticated;
