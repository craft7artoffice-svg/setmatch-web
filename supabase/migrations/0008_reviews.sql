-- Reviews (canvas S09, S39, S40): blind and published together, moderated, private tip, one reply,
-- admin queue, and the "not kept as agreed" list from handshake outcomes.
-- Direct reads of reviews go through functions, so the blind rule and the private tip hold.

alter table public.reviews
  add column if not exists again boolean,
  add column if not exists tip text,
  add column if not exists returned_at timestamptz,
  add column if not exists return_reason text,
  add column if not exists fixed_at timestamptz,
  add column if not exists reject_reason text,
  add column if not exists moderated_at timestamptz,
  add column if not exists reply text,
  add column if not exists reply_status text check (reply_status in ('pending','approved','rejected')),
  add column if not exists reply_at timestamptz;

alter table public.handshake_outcomes add column if not exists handled_at timestamptz;

revoke select, insert, update, delete on public.reviews from anon, authenticated;

-- when reviews open for a handshake, and the 14-day window after that
create or replace function public.hs_review_open_at(p_id uuid) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select case when h.status = 'completed' then greatest(h.a_completed_at, h.b_completed_at)
              when h.status = 'locked' and least(coalesce(h.a_completed_at, 'infinity'), coalesce(h.b_completed_at, 'infinity')) < now() - interval '7 days'
                then least(coalesce(h.a_completed_at, 'infinity'), coalesce(h.b_completed_at, 'infinity')) + interval '7 days'
         end
  from public.handshakes h where h.id = p_id
$$;
revoke all on function public.hs_review_open_at(uuid) from public, anon, authenticated;

-- a review is public when approved, and the other side's review is approved too or the 14 days passed
create or replace function public.review_published(p_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.reviews r where r.id = p_id and r.status = 'approved'
    and (exists (select 1 from public.reviews o where o.handshake_id = r.handshake_id and o.author = r.subject and o.status = 'approved')
         or public.hs_review_open_at(r.handshake_id) + interval '14 days' < now()))
$$;
revoke all on function public.review_published(uuid) from public, anon, authenticated;

create or replace function public.guard_reviews() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if public.is_admin() or current_setting('sm.rv', true) = '1' then return new; end if;
  raise exception 'NOT_ALLOWED';
end $$;

create or replace function public.rv_check(p_ratings jsonb, p_about_talent boolean, p_body text, p_tip text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare k text; n int; out jsonb := '{}'::jsonb;
  keys text[] := case when p_about_talent then array['pro','time','comm'] else array['terms','vibe','comm'] end;
begin
  foreach k in array keys loop
    n := (p_ratings ->> k)::int;
    if n is null or n < 1 or n > 5 then raise exception 'REVIEW_RATINGS'; end if;
    out := out || jsonb_build_object(k, n);
  end loop;
  if length(btrim(coalesce(p_body,''))) < 10 then raise exception 'REVIEW_TOO_SHORT'; end if;
  if length(p_body) > 1000 or length(coalesce(p_tip,'')) > 400 then raise exception 'REVIEW_TOO_LONG'; end if;
  perform public.check_text(p_body);
  perform public.check_text(p_tip);
  return out;
end $$;
revoke all on function public.rv_check(jsonb, boolean, text, text) from public, anon, authenticated;

create or replace function public.submit_review(p_hs uuid, p_ratings jsonb, p_again boolean, p_body text, p_tip text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare h record; v_me uuid := (select auth.uid()); v_subject uuid; v_r jsonb; v_id uuid; v_open timestamptz;
begin
  select * into h from public.handshakes where id = p_hs;
  if h is null or v_me not in (h.party_a, h.party_b) then raise exception 'NOT_ALLOWED'; end if;
  v_open := public.hs_review_open_at(p_hs);
  if v_open is null then raise exception 'REVIEW_NOT_OPEN'; end if;
  if v_open + interval '14 days' < now() then raise exception 'REVIEW_CLOSED'; end if;
  if p_again is null then raise exception 'REVIEW_RATINGS'; end if;
  v_subject := case when v_me = h.party_a then h.party_b else h.party_a end;
  if v_subject is null then raise exception 'NOT_ALLOWED'; end if;
  if exists (select 1 from public.reviews where handshake_id = p_hs and author = v_me) then raise exception 'REVIEW_EXISTS'; end if;
  v_r := public.rv_check(p_ratings, v_subject = h.party_b, p_body, p_tip);
  perform set_config('sm.rv', '1', true);
  insert into public.reviews (handshake_id, author, subject, ratings, body, tip, again, status)
    values (p_hs, v_me, v_subject, v_r, btrim(p_body), nullif(btrim(coalesce(p_tip,'')), ''), p_again, 'pending') returning id into v_id;
  return v_id;
end $$;

create or replace function public.fix_review(p_id uuid, p_ratings jsonb, p_again boolean, p_body text, p_tip text) returns void
language plpgsql security definer set search_path = '' as $$
declare r record; h record; v_r jsonb;
begin
  select * into r from public.reviews where id = p_id for update;
  if r is null or r.author <> (select auth.uid()) or r.status <> 'pending' or r.returned_at is null or r.fixed_at is not null then raise exception 'NOT_ALLOWED'; end if;
  select * into h from public.handshakes where id = r.handshake_id;
  if p_again is null then raise exception 'REVIEW_RATINGS'; end if;
  v_r := public.rv_check(p_ratings, r.subject = h.party_b, p_body, p_tip);
  perform set_config('sm.rv', '1', true);
  update public.reviews set ratings = v_r, again = p_again, body = btrim(p_body), tip = nullif(btrim(coalesce(p_tip,'')), ''), fixed_at = now() where id = p_id;
end $$;

create or replace function public.reply_review(p_id uuid, p_text text) returns void
language plpgsql security definer set search_path = '' as $$
declare r record;
begin
  select * into r from public.reviews where id = p_id for update;
  if r is null or r.subject <> (select auth.uid()) or not public.review_published(p_id) or r.reply is not null then raise exception 'NOT_ALLOWED'; end if;
  if length(btrim(coalesce(p_text,''))) < 2 then raise exception 'REASON_REQUIRED'; end if;
  if length(p_text) > 500 then raise exception 'REVIEW_TOO_LONG'; end if;
  perform public.check_text(p_text);
  perform set_config('sm.rv', '1', true);
  update public.reviews set reply = btrim(p_text), reply_status = 'pending', reply_at = now() where id = p_id;
end $$;

create or replace function public.rv_name(p uuid) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce((select first_name from public.cards where owner = p), (select first_name from public.accounts_private where id = p), 'משתמש/ת')
$$;
revoke all on function public.rv_name(uuid) from public, anon, authenticated;

-- the reviews section of a card: published reviews only; a minor's reviews only for their own account
create or replace function public.card_reviews(p_owner uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_me uuid := (select auth.uid()); items jsonb; agg jsonb;
begin
  if v_me is null or not (public.is_active_member() or public.is_admin()) then return '{"count":0,"items":[]}'; end if;
  if public.account_is_minor(p_owner) and v_me <> p_owner and not public.is_admin() then return '{"count":0,"items":[],"hidden":true}'; end if;
  with pub as (
    select r.*, h.job_id, h.title, h.party_b from public.reviews r join public.handshakes h on h.id = r.handshake_id
    where r.subject = p_owner and public.review_published(r.id))
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', id, 'who', public.rv_name(author), 'job', coalesce((select j.title from public.jobs j where j.id = job_id), title),
      'at', created_at, 'ratings', ratings, 'again', again, 'body', body,
      'reply', case when reply_status = 'approved' then reply end) order by created_at desc), '[]'),
    jsonb_build_object('count', count(*), 'again_yes', count(*) filter (where again), 'about_talent', bool_and(subject = party_b),
      'avg', (select jsonb_object_agg(k, round(a, 1)) from (select e.k, avg(e.v::numeric) a from pub p2, jsonb_each_text(p2.ratings) as e(k, v) group by e.k) s))
  into items, agg from pub;
  return agg || jsonb_build_object('items', items);
end $$;

-- my reviews: to write, written, about me (with reply), and private tips
create or replace function public.my_reviews() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_me uuid := (select auth.uid());
begin
  return jsonb_build_object(
    'todo', coalesce((select jsonb_agg(jsonb_build_object('hs', h.id, 'title', coalesce(h.title, 'עבודה'),
        'other', public.rv_name(case when h.party_a = v_me then h.party_b else h.party_a end),
        'about_talent', h.party_a = v_me, 'deadline', public.hs_review_open_at(h.id) + interval '14 days'))
      from public.handshakes h where v_me in (h.party_a, h.party_b) and public.hs_review_open_at(h.id) is not null
        and public.hs_review_open_at(h.id) + interval '14 days' > now()
        and not exists (select 1 from public.reviews r where r.handshake_id = h.id and r.author = v_me)), '[]'),
    'written', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'hs', r.handshake_id, 'other', public.rv_name(r.subject), 'status', r.status,
        'published', public.review_published(r.id), 'returned', r.returned_at is not null and r.fixed_at is null and r.status = 'pending',
        'return_reason', r.return_reason, 'reject_reason', r.reject_reason, 'ratings', r.ratings, 'again', r.again, 'body', r.body, 'tip', r.tip,
        'about_talent', r.subject = h.party_b, 'at', r.created_at) order by r.created_at desc)
      from public.reviews r join public.handshakes h on h.id = r.handshake_id where r.author = v_me), '[]'),
    'about_me', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'who', public.rv_name(r.author), 'ratings', r.ratings, 'again', r.again,
        'body', r.body, 'reply', r.reply, 'reply_status', r.reply_status, 'at', r.created_at) order by r.created_at desc)
      from public.reviews r where r.subject = v_me and public.review_published(r.id)), '[]'),
    'waiting', (select count(*) from public.reviews r where r.subject = v_me and r.status in ('pending','approved') and not public.review_published(r.id)),
    'tips', coalesce((select jsonb_agg(jsonb_build_object('tip', r.tip, 'who', public.rv_name(r.author), 'at', r.created_at) order by r.created_at desc)
      from public.reviews r where r.subject = v_me and r.tip is not null and public.review_published(r.id)), '[]'));
end $$;

-- admin queue: pending reviews and replies, in pairs by handshake; and outcomes that were not kept
create or replace function public.admin_reviews_queue() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'NOT_ALLOWED'; end if;
  return jsonb_build_object(
    'reviews', coalesce((select jsonb_agg(x order by x->>'at') from (
      select jsonb_build_object('id', r.id, 'hs', r.handshake_id, 'title', coalesce((select j.title from public.jobs j where j.id = h.job_id), h.title),
        'author', public.rv_name(r.author), 'subject', public.rv_name(r.subject), 'subject_minor', public.account_is_minor(r.subject),
        'about_talent', r.subject = h.party_b, 'ratings', r.ratings, 'again', r.again, 'body', r.body, 'tip', r.tip, 'status', r.status,
        'fixed', r.fixed_at is not null, 'at', r.created_at,
        'flag', case when r.body ~ '\d{3}[\s\-\.]?\d{4}' or r.body ~* '(@|https?://|www\.|wa\.me|ווטסאפ|וואטסאפ|whatsapp)' or coalesce(r.tip,'') ~* '(@|https?://|www\.|ווטסאפ|וואטסאפ|whatsapp)' then 'ייתכן שיש פרטי קשר בטקסט' end,
        'other', (select jsonb_build_object('status', o.status, 'id', o.id) from public.reviews o where o.handshake_id = r.handshake_id and o.author = r.subject),
        'outcomes', (select jsonb_object_agg(case when oc.party = h.party_a then 'a' else 'b' end, oc.outcome) from public.handshake_outcomes oc where oc.handshake_id = h.id)) x
      from public.reviews r join public.handshakes h on h.id = r.handshake_id
      where r.status = 'pending' and not (r.returned_at is not null and r.fixed_at is null)) q), '[]'),
    'replies', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'who', public.rv_name(r.subject), 'body', r.body, 'reply', r.reply, 'at', r.reply_at))
      from public.reviews r where r.reply_status = 'pending'), '[]'),
    'outcomes', coalesce((select jsonb_agg(jsonb_build_object('hs', h.id, 'party_side', case when oc.party = h.party_a then 'a' else 'b' end,
        'title', coalesce((select j.title from public.jobs j where j.id = h.job_id), h.title), 'work_date', h.work_date, 'version', h.version,
        'who', public.rv_name(oc.party), 'a', public.rv_name(h.party_a), 'b', public.rv_name(h.party_b), 'outcome', oc.outcome, 'note', oc.note, 'at', oc.created_at,
        'request_id', h.request_id, 'job_id', h.job_id,
        'other', (select o2.outcome from public.handshake_outcomes o2 where o2.handshake_id = h.id and o2.party <> oc.party)) order by oc.created_at)
      from public.handshake_outcomes oc join public.handshakes h on h.id = oc.handshake_id where oc.outcome <> 'yes' and oc.handled_at is null), '[]'));
end $$;

create or replace function public.admin_moderate_review(p_id uuid, p_action text, p_reason text, p_reply boolean default false) returns void
language plpgsql security definer set search_path = '' as $$
declare r record;
begin
  if not public.is_admin() then raise exception 'NOT_ALLOWED'; end if;
  select * into r from public.reviews where id = p_id for update;
  if r is null then raise exception 'NOT_FOUND'; end if;
  if p_reply then
    if p_action not in ('approve','reject') then raise exception 'NOT_ALLOWED'; end if;
    update public.reviews set reply_status = case when p_action = 'approve' then 'approved' else 'rejected' end where id = p_id;
  elsif p_action = 'approve' then
    update public.reviews set status = 'approved', moderated_at = now() where id = p_id;
  elsif p_action = 'return' then
    if btrim(coalesce(p_reason,'')) = '' then raise exception 'REASON_REQUIRED'; end if;
    if r.fixed_at is not null then raise exception 'REVIEW_ALREADY_FIXED'; end if;
    update public.reviews set returned_at = now(), return_reason = btrim(p_reason), moderated_at = now() where id = p_id;
  elsif p_action = 'reject' then
    if btrim(coalesce(p_reason,'')) = '' then raise exception 'REASON_REQUIRED'; end if;
    update public.reviews set status = 'rejected', reject_reason = btrim(p_reason), moderated_at = now() where id = p_id;
  else raise exception 'NOT_ALLOWED';
  end if;
  perform public.admin_log('review:' || p_action || case when p_reply then ':reply' else '' end, 'review', p_id::text, jsonb_build_object('reason', p_reason));
end $$;

create or replace function public.admin_outcome_handled(p_hs uuid, p_side text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'NOT_ALLOWED'; end if;
  update public.handshake_outcomes oc set handled_at = now() from public.handshakes h
    where h.id = p_hs and oc.handshake_id = h.id and oc.party = case when p_side = 'a' then h.party_a else h.party_b end;
  perform public.admin_log('outcome:handled', 'handshake', p_hs::text, jsonb_build_object('side', p_side));
end $$;

-- reporting a published review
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
  elsif p_type = 'review' then
    select r.author, public.account_is_minor(r.subject) into v_user, v_minor from public.reviews r
      where r.id = p_id and public.review_published(r.id) and (not public.account_is_minor(r.subject) or r.subject = v_me);
  else raise exception 'NOT_ALLOWED';
  end if;
  if v_user is null then raise exception 'NOT_FOUND'; end if;
  if v_user = v_me then raise exception 'NOT_ALLOWED'; end if;
  if (select count(*) from public.reports where reporter = v_me and created_at > now() - interval '1 day') >= 10 then raise exception 'TOO_MANY_REPORTS'; end if;
  insert into public.reports (reporter, target_type, target_id, target_user, reason, details, minor_concern, block_requested, status)
    values (v_me, p_type, p_id, v_user, btrim(p_reason), coalesce(btrim(p_details),''), p_reason = 'חשש לפגיעה בקטין/ה' or coalesce(v_minor,false), coalesce(p_block,false) and p_type <> 'review', 'open')
    returning ref_no into v_no;
  if p_block and p_type <> 'review' then insert into public.user_blocks (blocker, blocked) values (v_me, v_user) on conflict do nothing; end if;
  return v_no;
end $$;

-- admin "hide" on a review report rejects the review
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
    elsif r.target_type = 'review' then update public.reviews set status = 'rejected', reject_reason = 'הוסרה בעקבות דיווח', moderated_at = now() where id = r.target_id;
    end if;
  end if;
  update public.reports set action = coalesce(p_action, action), internal_note = nullif(btrim(p_note), ''),
      reporter_message = nullif(btrim(p_message), ''), status = case when p_close then 'closed' else 'in_review' end,
      handled_at = case when p_close then now() else handled_at end, updated_at = now()
    where id = p_id;
  perform public.admin_log('report:' || coalesce(p_action, 'review'), 'report', p_id::text,
    jsonb_build_object('target_user', r.target_user, 'close', p_close, 'note', p_note));
end $$;

do $$ declare f text; begin
  foreach f in array array['submit_review(uuid,jsonb,boolean,text,text)','fix_review(uuid,jsonb,boolean,text,text)','reply_review(uuid,text)',
    'card_reviews(uuid)','my_reviews()','admin_reviews_queue()','admin_moderate_review(uuid,text,text,boolean)','admin_outcome_handled(uuid,text)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;

-- home page counter: matches found since launch (accepted requests + shortlisted or hired applications); it never resets
create or replace function public.public_stats() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'talents', (select count(*) from public.cards c where c.status = 'approved'
                and exists (select 1 from public.roles r where r.id = any(c.roles) and r.grp = 'talent')),
    'pros',    (select count(*) from public.cards c where c.status = 'approved'
                and exists (select 1 from public.roles r where r.id = any(c.roles) and r.grp = 'pro')),
    'jobs',    (select count(*) from public.jobs where status in ('approved','closed')),
    'matches', (select count(*) from public.contact_requests where status = 'accepted')
             + (select count(*) from public.applications where status in ('shortlisted','hired'))
  )
$$;
