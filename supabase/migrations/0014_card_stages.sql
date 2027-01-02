-- Card stages 25/50/75/100 (replaces the field-count percent as cards.completion).
--  25: personal details + ID sent for verification
--  50: roles, region and every "base" field relevant to the member's roles
--  75: card approved with at least 3 approved photos -> appears in the directory, can view cards and jobs
-- 100: every "full" field relevant to the member's roles -> contact, apply and job alerts open
-- The old field-count percent stays as cards.quality (ranking in the directory only, never a gate).

alter table public.attribute_defs
  add column if not exists stage text not null default 'optional',
  add column if not exists stage_roles text[];
alter table public.attribute_defs drop constraint if exists attribute_defs_stage_check;
alter table public.attribute_defs add constraint attribute_defs_stage_check check (stage in ('base','full','optional'));

update public.attribute_defs set stage = 'optional', stage_roles = null;
update public.attribute_defs set stage = 'base' where id in ('work_radius','experience','languages','casting_gender','playing_age','main_discipline');
update public.attribute_defs set stage = 'base', stage_roles = array['actor','model','ugc_creator','extra','dancer','host','comedian','performer','athlete']
  where id in ('height','eye_color','hair_color','hair_length');
update public.attribute_defs set stage = 'full' where id in ('work_types','specialties');
update public.attribute_defs set stage = 'full', stage_roles = array['model','actor','extra'] where id in ('top_size','shoe_size');
update public.attribute_defs set stage = 'full', stage_roles = array['model'] where id in ('pants_size','chest','waist','hips');
update public.attribute_defs set stage = 'full', stage_roles = array['actor','model','ugc_creator','extra','dancer','host','comedian','performer','athlete']
  where id in ('tattoos','piercings');
update public.attribute_defs set stage = 'full', stage_roles = array['singer'] where id = 'singing';
update public.attribute_defs set stage = 'full', stage_roles = array['musician'] where id = 'instruments';
update public.attribute_defs set stage = 'full', stage_roles = array['dancer'] where id = 'dance';
update public.attribute_defs set stage = 'full', stage_roles = array['athlete'] where id = 'sports';
update public.attribute_defs set stage = 'full', stage_roles = array['ugc_creator'] where id = 'ugc_kit';
update public.attribute_defs set stage = 'full', stage_roles = array['photographer','videographer','dop','drone','sound','gaffer','grip'] where id = 'equipment';
update public.attribute_defs set stage = 'full', stage_roles = array['editor','colorist','vfx','designer'] where id = 'software';
-- registration asks "required" = the base stage
update public.attribute_defs set required = (stage = 'base');

alter table public.cards add column if not exists quality int not null default 0;

-- fields of one stage that apply to these roles
create or replace function public.stage_fields(p_stage text, p_roles text[], p_minor boolean)
returns table (id text, name_he text) language sql stable security definer set search_path = ''
as $$
  select d.id, d.name_he from public.attribute_defs d
  where d.active and d.stage = p_stage
    and (d.scope = 'shared' or d.scope in (select r.grp from public.roles r where r.id = any(coalesce(p_roles,'{}'))))
    and (not coalesce(p_minor,false) or d.allowed_minors)
    and (d.stage_roles is null or d.stage_roles && coalesce(p_roles,'{}'))
  order by d.sort
$$;

create or replace function public.card_stage(p_owner uuid, p_roles text[], p_region text, p_pub jsonb, p_priv jsonb,
                                             p_status text, p_media text[], p_minor boolean)
returns integer language plpgsql stable security definer set search_path = ''
as $$
declare s1 boolean; s2 boolean; s3 boolean; s4 boolean; v jsonb := coalesce(p_pub,'{}'::jsonb) || coalesce(p_priv,'{}'::jsonb);
begin
  s1 := exists (select 1 from public.accounts a join public.accounts_private p on p.id = a.id
                where a.id = p_owner and p.id_number is not null and a.verification in ('submitted','approved','more_info','rejected'));
  if not s1 then return 0; end if;
  s2 := coalesce(cardinality(p_roles),0) > 0 and p_region is not null
        and not exists (select 1 from public.stage_fields('base', p_roles, p_minor) f where not v ? f.id);
  s3 := s2 and p_status = 'approved' and coalesce(cardinality(p_media),0) >= 3;
  s4 := s3 and not exists (select 1 from public.stage_fields('full', p_roles, p_minor) f where not v ? f.id);
  return 25 + (case when s2 then 25 else 0 end) + (case when s3 then 25 else 0 end) + (case when s4 then 25 else 0 end);
end $$;
revoke execute on function public.card_stage(uuid, text[], text, jsonb, jsonb, text, text[], boolean) from public, anon, authenticated;
revoke execute on function public.stage_fields(text, text[], boolean) from public, anon;
grant execute on function public.stage_fields(text, text[], boolean) to authenticated;

create or replace function public.set_card_completion()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare pr jsonb := (select attrs from public.cards_private where owner = new.owner);
begin
  new.completion := public.card_stage(new.owner, new.roles, new.region, new.attrs, pr, new.status, new.media, new.is_minor);
  new.quality := public.compute_completion(new.roles, new.attrs, pr, new.bio, new.media, new.is_minor);
  return new;
end $$;

create or replace function public.refresh_card_stage(p_owner uuid)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  perform set_config('setmatch.sync', 'on', true);
  update public.cards c set
    completion = public.card_stage(c.owner, c.roles, c.region, c.attrs, (select attrs from public.cards_private p where p.owner = c.owner), c.status, c.media, c.is_minor),
    quality = public.compute_completion(c.roles, c.attrs, (select attrs from public.cards_private p where p.owner = c.owner), c.bio, c.media, c.is_minor)
  where c.owner = p_owner;
  perform set_config('setmatch.sync', 'off', true);
end $$;
revoke execute on function public.refresh_card_stage(uuid) from public, anon, authenticated;

create or replace function public.sync_completion_from_private()
returns trigger language plpgsql security definer set search_path = ''
as $$ begin perform public.refresh_card_stage(new.owner); return new; end $$;

create or replace function public.sync_stage_from_account()
returns trigger language plpgsql security definer set search_path = ''
as $$ begin perform public.refresh_card_stage(new.id); return new; end $$;
drop trigger if exists sync_stage_from_account on public.accounts;
create trigger sync_stage_from_account after update of verification on public.accounts
  for each row when (old.verification is distinct from new.verification) execute function public.sync_stage_from_account();
drop trigger if exists sync_stage_from_private_acc on public.accounts_private;
create trigger sync_stage_from_private_acc after update of id_number on public.accounts_private
  for each row when (old.id_number is distinct from new.id_number) execute function public.sync_stage_from_account();

-- what the member still needs for the next stages (own card only)
create or replace function public.my_stage()
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare c public.cards; v jsonb; uid uuid := (select auth.uid());
begin
  select * into c from public.cards where owner = uid;
  if c.id is null then return jsonb_build_object('pct', 0); end if;
  v := coalesce(c.attrs,'{}'::jsonb) || coalesce((select attrs from public.cards_private where owner = uid),'{}'::jsonb);
  return jsonb_build_object(
    'pct', c.completion, 'quality', c.quality, 'status', c.status, 'photos', coalesce(cardinality(c.media),0),
    'base_missing', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'name', f.name_he)) from public.stage_fields('base', c.roles, c.is_minor) f where not v ? f.id), '[]'::jsonb)
      || case when c.region is null then '[{"id":"region","name":"אזור עבודה"}]'::jsonb else '[]'::jsonb end,
    'full_missing', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'name', f.name_he)) from public.stage_fields('full', c.roles, c.is_minor) f where not v ? f.id), '[]'::jsonb));
end $$;
revoke execute on function public.my_stage() from public, anon;
grant execute on function public.my_stage() to authenticated;

-- what opens where
update public.completion_thresholds set min_pct = 100 where feature in ('contact','apply','alerts');
update public.completion_thresholds set min_pct = 75 where feature = 'search';

-- recompute every card
select set_config('setmatch.sync', 'on', true);
update public.cards c set
  completion = public.card_stage(c.owner, c.roles, c.region, c.attrs, (select attrs from public.cards_private p where p.owner = c.owner), c.status, c.media, c.is_minor),
  quality = public.compute_completion(c.roles, c.attrs, (select attrs from public.cards_private p where p.owner = c.owner), c.bio, c.media, c.is_minor);
select set_config('setmatch.sync', 'off', true);
