-- Web push: devices, preferences, an outbox filled by site events, and delivery by the push-send edge function.

create table if not exists public.push_subscriptions (
  endpoint text primary key,
  owner uuid not null references public.accounts(id) on delete cascade,
  p256dh text not null,
  auth text not null,
  ua text,
  created_at timestamptz not null default now(),
  last_ok timestamptz
);
create index if not exists push_subscriptions_owner on public.push_subscriptions(owner);
alter table public.push_subscriptions enable row level security;
drop policy if exists "own devices readable" on public.push_subscriptions;
create policy "own devices readable" on public.push_subscriptions for select using (owner = (select auth.uid()));

create table if not exists public.push_prefs (
  owner uuid primary key references public.accounts(id) on delete cascade,
  off text[] not null default '{}'
);
alter table public.push_prefs enable row level security;
drop policy if exists "own push prefs" on public.push_prefs;
create policy "own push prefs" on public.push_prefs for all using (owner = (select auth.uid())) with check (owner = (select auth.uid()));

create table if not exists public.push_outbox (
  id bigint generated always as identity primary key,
  owner uuid not null references public.accounts(id) on delete cascade,
  topic text not null,
  title text not null,
  body text not null default '',
  url text not null default '/me',
  created_at timestamptz not null default now(),
  sent_at timestamptz,
  tries int not null default 0
);
create index if not exists push_outbox_unsent on public.push_outbox(id) where sent_at is null;
alter table public.push_outbox enable row level security;  -- no policies: server only

-- device registration (a shared device moves to whoever subscribed last)
create or replace function public.push_subscribe(p_endpoint text, p_p256dh text, p_auth text, p_ua text default null)
returns void language plpgsql security definer set search_path = ''
as $$
declare uid uuid := (select auth.uid());
begin
  if uid is null then raise exception 'NOT_ALLOWED'; end if;
  if p_endpoint !~ '^https://' or length(p_endpoint) > 1000 then raise exception 'BAD_SUBSCRIPTION'; end if;
  insert into public.push_subscriptions(endpoint, owner, p256dh, auth, ua) values (p_endpoint, uid, p_p256dh, p_auth, left(p_ua, 200))
  on conflict (endpoint) do update set owner = uid, p256dh = excluded.p256dh, auth = excluded.auth, ua = excluded.ua, created_at = now();
end $$;
create or replace function public.push_unsubscribe(p_endpoint text)
returns void language sql security definer set search_path = ''
as $$ delete from public.push_subscriptions where endpoint = p_endpoint and owner = (select auth.uid()) $$;
revoke execute on function public.push_subscribe(text, text, text, text) from public, anon;
revoke execute on function public.push_unsubscribe(text) from public, anon;
grant execute on function public.push_subscribe(text, text, text, text) to authenticated;
grant execute on function public.push_unsubscribe(text) to authenticated;

-- queue one notification and wake the sender
create or replace function public.push_enqueue(p_owner uuid, p_topic text, p_title text, p_body text, p_url text)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if p_owner is null then return; end if;
  if not exists (select 1 from public.push_subscriptions where owner = p_owner) then return; end if;
  if exists (select 1 from public.push_prefs where owner = p_owner and p_topic = any(off)) then return; end if;
  insert into public.push_outbox(owner, topic, title, body, url) values (p_owner, p_topic, p_title, left(coalesce(p_body,''), 180), coalesce(p_url, '/me'));
  perform net.http_post(url := 'https://nhybxfclbyobqlanftot.supabase.co/functions/v1/push-send',
                        body := '{}'::jsonb, headers := '{"Content-Type":"application/json"}'::jsonb);
exception when others then null;  -- a notification never blocks the action itself
end $$;
revoke execute on function public.push_enqueue(uuid, text, text, text, text) from public, anon, authenticated;

-- events
create or replace function public.push_on_account()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.verification is distinct from old.verification then
    if new.verification = 'approved' then
      perform public.push_enqueue(new.id, 'account', 'החשבון שלך אושר! 🎉', 'אפשר להמשיך לבנות את הכרטיס ולהופיע במאגר.', '/me');
    elsif new.verification = 'more_info' then
      perform public.push_enqueue(new.id, 'account', 'נדרש ממך מסמך נוסף', coalesce(new.verification_note, 'היכנסו לאזור האישי כדי להשלים.'), '/me#fix');
    elsif new.verification = 'rejected' then
      perform public.push_enqueue(new.id, 'account', 'עדכון על ההרשמה שלך', 'ההרשמה לא אושרה. הפרטים באזור האישי.', '/me#fix');
    end if;
  end if;
  return new;
end $$;
drop trigger if exists push_on_account on public.accounts;
create trigger push_on_account after update of verification on public.accounts for each row execute function public.push_on_account();

create or replace function public.push_on_card()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.status = 'approved' and old.status is distinct from 'approved' then
    perform public.push_enqueue(new.owner, 'card', 'עכשיו כבר רואים אותך', 'הכרטיס שלך אושר ומופיע במאגר.', '/me');
  end if;
  return new;
end $$;
drop trigger if exists push_on_card on public.cards;
create trigger push_on_card after update of status on public.cards for each row execute function public.push_on_card();

create or replace function public.push_on_request()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.status is distinct from old.status then
    if new.status = 'forwarded' then
      perform public.push_enqueue((select owner from public.cards where id = new.card_id), 'request', 'פנייה חדשה הגיעה אליך', 'אפשר לקרוא ולענות באזור האישי.', '/me');
    elsif new.status = 'accepted' then
      perform public.push_enqueue(new.sender, 'request', 'הצד השני מעוניין!', 'הצעד הבא: לחיצת יד על התנאים.', '/me');
    end if;
  end if;
  return new;
end $$;
drop trigger if exists push_on_request on public.contact_requests;
create trigger push_on_request after update of status on public.contact_requests for each row execute function public.push_on_request();

create or replace function public.push_on_handshake()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare me uuid := (select auth.uid()); other uuid; u text := '/handshake?id=' || new.id;
begin
  other := case when me = new.party_a then new.party_b when me = new.party_b then new.party_a else null end;
  if tg_op = 'INSERT' then
    perform public.push_enqueue(coalesce(other, new.party_b), 'handshake', 'יש לחיצת יד לאישור', coalesce(new.title, 'התנאים מחכים לאישור שלך.'), u);
    return new;
  end if;
  if new.status = 'locked' and old.status is distinct from 'locked' then
    perform public.push_enqueue(new.party_a, 'handshake', 'יש לחיצת יד!', 'שני הצדדים אישרו. הפרטים נעולים.', u);
    perform public.push_enqueue(new.party_b, 'handshake', 'יש לחיצת יד!', 'שני הצדדים אישרו. הפרטים נעולים.', u);
  elsif new.status = 'cancelled' and old.status is distinct from 'cancelled' then
    perform public.push_enqueue(other, 'handshake', 'לחיצת יד בוטלה', coalesce(new.cancel_reason, 'הפרטים בעמוד לחיצת היד.'), u);
  elsif new.change_note is not null and new.change_note is distinct from old.change_note then
    perform public.push_enqueue(other, 'handshake', 'התבקש תיקון בלחיצת היד', new.change_note, u);
  elsif new.postpone_date is not null and new.postpone_date is distinct from old.postpone_date then
    perform public.push_enqueue(other, 'handshake', 'הוצעה דחייה של מועד העבודה', 'אפשר לאשר או לסרב בעמוד לחיצת היד.', u);
  elsif new.version is distinct from old.version then
    perform public.push_enqueue(other, 'handshake', 'התנאים בלחיצת היד עודכנו', 'צריך לאשר את הגרסה החדשה.', u);
  end if;
  return new;
end $$;
drop trigger if exists push_on_handshake on public.handshakes;
create trigger push_on_handshake after insert or update on public.handshakes for each row execute function public.push_on_handshake();

create or replace function public.push_on_review()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.status = 'approved' and (tg_op = 'INSERT' or old.status is distinct from 'approved') then
    perform public.push_enqueue(new.subject, 'review', 'התקבלה עליך ביקורת', 'הביקורות מתפרסמות כששני הצדדים כתבו, או אחרי 14 יום.', '/me');
  end if;
  return new;
end $$;
drop trigger if exists push_on_review on public.reviews;
create trigger push_on_review after insert or update of status on public.reviews for each row execute function public.push_on_review();

create or replace function public.push_on_application()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.status is distinct from old.status then
    if new.status = 'shortlisted' then
      perform public.push_enqueue(new.applicant, 'job', 'עברת לרשימה הקצרה!', 'המפיק/ה בחר/ה בך למשרה. הפרטים באזור האישי.', '/job?id=' || new.job_id);
    elsif new.status = 'hired' then
      perform public.push_enqueue(new.applicant, 'job', 'נבחרת למשרה! 🎉', 'הצעד הבא: לחיצת יד על התנאים.', '/job?id=' || new.job_id);
    end if;
  end if;
  return new;
end $$;
drop trigger if exists push_on_application on public.applications;
create trigger push_on_application after update of status on public.applications for each row execute function public.push_on_application();

-- reminder the evening before the work day
create or replace function public.push_handshake_reminders()
returns int language plpgsql security definer set search_path = ''
as $$
declare h record; n int := 0;
begin
  for h in select * from public.handshakes where status = 'locked' and work_date = (now() at time zone 'Asia/Jerusalem')::date + 1 loop
    perform public.push_enqueue(h.party_a, 'handshake', 'תזכורת: מחר יום עבודה', coalesce(h.title, 'כל הפרטים בלחיצת היד.'), '/handshake?id=' || h.id);
    perform public.push_enqueue(h.party_b, 'handshake', 'תזכורת: מחר יום עבודה', coalesce(h.title, 'כל הפרטים בלחיצת היד.'), '/handshake?id=' || h.id);
    n := n + 2;
  end loop;
  return n;
end $$;
revoke execute on function public.push_handshake_reminders() from public, anon, authenticated;
select cron.unschedule('push-handshake-reminders') where exists (select 1 from cron.job where jobname = 'push-handshake-reminders');
select cron.schedule('push-handshake-reminders', '7 16 * * *', 'select public.push_handshake_reminders()');

-- the edge function takes unsent rows and marks them
create or replace function public.push_take(p_limit int default 100)
returns table (id bigint, owner uuid, title text, body text, url text, subs jsonb)
language plpgsql security definer set search_path = ''
as $$
begin
  return query
  with t as (
    update public.push_outbox o set tries = o.tries + 1, sent_at = now()
    where o.id in (select x.id from public.push_outbox x where x.sent_at is null and x.tries < 5 order by x.id limit p_limit for update skip locked)
    returning o.id, o.owner, o.title, o.body, o.url)
  select t.id, t.owner, t.title, t.body, t.url,
    coalesce((select jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth)) from public.push_subscriptions s where s.owner = t.owner), '[]'::jsonb)
  from t;
end $$;
create or replace function public.push_result(p_ok text[], p_gone text[])
returns void language sql security definer set search_path = ''
as $$
  update public.push_subscriptions set last_ok = now() where endpoint = any(coalesce(p_ok,'{}'));
  delete from public.push_subscriptions where endpoint = any(coalesce(p_gone,'{}'));
  delete from public.push_outbox where sent_at < now() - interval '30 days';
$$;
revoke execute on function public.push_take(int) from public, anon, authenticated;
revoke execute on function public.push_result(text[], text[]) from public, anon, authenticated;
grant execute on function public.push_take(int) to service_role;
grant execute on function public.push_result(text[], text[]) to service_role;
-- The VAPID private key is stored in Supabase Vault (name: vapid_private_key), created outside this file.
create or replace function public.push_vapid_key()
returns text language sql stable security definer set search_path = ''
as $$ select decrypted_secret from vault.decrypted_secrets where name = 'vapid_private_key' $$;
revoke execute on function public.push_vapid_key() from public, anon, authenticated;
grant execute on function public.push_vapid_key() to service_role;

-- header bell: what is waiting for the member (applied via execute_sql as my_pending())
-- items: missing document (/me#fix), requests awaiting my answer (/me#inboxp), handshakes awaiting my confirmation (/me#hsp),
-- my accepted requests without a handshake yet, last 14 days (/me#sent)
