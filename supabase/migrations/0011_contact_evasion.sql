-- Stronger blocking of attempts to move contact off the platform:
-- social networks and handles, spelled-out symbols, phone numbers in words, letter-by-letter spelling,
-- a log of blocked attempts with an automatic warning, and flags for the admin review.

------------------------------------------------------------
-- 1. Terms list (admin-managed, so it can be tightened without code)
------------------------------------------------------------
create table if not exists public.contact_terms (
  term text primary key,
  kind text not null check (kind in ('network','phrase','spelled','latin_ok'))
);
alter table public.contact_terms enable row level security;
drop policy if exists "admin manages contact terms" on public.contact_terms;
create policy "admin manages contact terms" on public.contact_terms for all using (public.is_admin()) with check (public.is_admin());

insert into public.contact_terms (term, kind) values
-- social networks and outside channels
('instagram','network'),('insta','network'),('instush','network'),('ig','network'),('tiktok','network'),('tik tok','network'),
('facebook','network'),('fb','network'),('whatsapp','network'),('whats app','network'),('watsapp','network'),('wtsp','network'),('wa','network'),
('telegram','network'),('tg','network'),('snapchat','network'),('snap','network'),('youtube','network'),('yt','network'),
('linkedin','network'),('twitter','network'),('discord','network'),('threads','network'),('pinterest','network'),('viber','network'),
('skype','network'),('twitch','network'),('spotify','network'),('soundcloud','network'),('vimeo','network'),('behance','network'),
('artstation','network'),('imdb','network'),('fiverr','network'),('upwork','network'),('messenger','network'),('wechat','network'),
('tumblr','network'),('reddit','network'),('bluesky','network'),('linktree','network'),('onlyfans','network'),
('אינסטגרם','network'),('אינסטגראם','network'),('אינסטה','network'),('אינסטוש','network'),('טיקטוק','network'),('טיק טוק','network'),
('פייסבוק','network'),('פייס','network'),('פיסבוק','network'),('וואטסאפ','network'),('ווטסאפ','network'),('וטסאפ','network'),
('ווצאפ','network'),('וואצאפ','network'),('ווצפ','network'),('ווטס','network'),('וואטס','network'),('טלגרם','network'),('טלגראם','network'),
('סנאפ','network'),('סנאפצט','network'),('סנפצט','network'),('סנאפצאט','network'),('יוטיוב','network'),('יוטוב','network'),
('לינקדאין','network'),('לינקדין','network'),('טוויטר','network'),('טויטר','network'),('דיסקורד','network'),('תרדס','network'),
('פינטרסט','network'),('ויבר','network'),('סקייפ','network'),('טוויץ','network'),('ספוטיפיי','network'),('סאונדקלאוד','network'),
('וימאו','network'),('ביהאנס','network'),('פייבר','network'),('מסנגר','network'),('לינקטרי','network'),('אונליפאנס','network'),
-- "find me there" phrases
('חפשו אותי','phrase'),('תחפשו אותי','phrase'),('חפשי אותי','phrase'),('חפש אותי','phrase'),('מצאו אותי','phrase'),('תמצאו אותי','phrase'),
('עקבו אחרי','phrase'),('עקבו אחריי','phrase'),('תעקבו אחרי','phrase'),('תעקבו','phrase'),('הפרופיל שלי','phrase'),('הדף שלי','phrase'),
('העמוד שלי','phrase'),('הערוץ שלי','phrase'),('שלחו לי הודעה','phrase'),('תשלחו לי','phrase'),('כתבו לי','phrase'),('דברו איתי','phrase'),
('ניק','phrase'),('הניק','phrase'),('יוזר','phrase'),('היוזר','phrase'),('שם משתמש','phrase'),('שם המשתמש','phrase'),
('לינק בביו','phrase'),('קישור בביו','phrase'),('הקישור בביו','phrase'),('דיאם','phrase'),('די אם','phrase'),('בפרטי','phrase'),
('dm','phrase'),('pm','phrase'),('inbox','phrase'),('username','phrase'),('user name','phrase'),('handle','phrase'),('follow me','phrase'),
('find me','phrase'),('search me','phrase'),('link in bio','phrase'),('contact me','phrase'),('hit me up','phrase'),('text me','phrase'),
('call me','phrase'),('message me','phrase'),
-- spelled-out symbols and mail services (always blocked)
('שטרודל','spelled'),('שטרודעל','spelled'),('כרוכית','spelled'),('נקודה קום','spelled'),('נקודה קו','spelled'),('דוט קום','spelled'),
('דוט קו','spelled'),('דוטקום','spelled'),('גימייל','spelled'),('גמייל','spelled'),('גימיל','spelled'),('הוטמייל','spelled'),('יאהו','spelled'),
('gmail','spelled'),('hotmail','spelled'),('yahoo','spelled'),('icloud','spelled'),('walla','spelled'),('dot com','spelled'),('dotcom','spelled'),
('dot co','spelled'),
-- English words and brands that are fine in a bio
('actor','latin_ok'),('actress','latin_ok'),('model','latin_ok'),('modeling','latin_ok'),('modelling','latin_ok'),('casting','latin_ok'),
('freelance','latin_ok'),('freelancer','latin_ok'),('makeup','latin_ok'),('artist','latin_ok'),('hair','latin_ok'),('stylist','latin_ok'),
('styling','latin_ok'),('photo','latin_ok'),('photography','latin_ok'),('photographer','latin_ok'),('video','latin_ok'),('videographer','latin_ok'),
('editor','latin_ok'),('editing','latin_ok'),('drone','latin_ok'),('podcast','latin_ok'),('content','latin_ok'),('creator','latin_ok'),
('vlog','latin_ok'),('blog','latin_ok'),('blogger','latin_ok'),('influencer','latin_ok'),('studio','latin_ok'),('music','latin_ok'),
('musician','latin_ok'),('singer','latin_ok'),('dancer','latin_ok'),('dance','latin_ok'),('hiphop','latin_ok'),('ballet','latin_ok'),
('jazz','latin_ok'),('salsa','latin_ok'),('yoga','latin_ok'),('pilates','latin_ok'),('fitness','latin_ok'),('crossfit','latin_ok'),
('commercial','latin_ok'),('campaign','latin_ok'),('fashion','latin_ok'),('beauty','latin_ok'),('lifestyle','latin_ok'),('brand','latin_ok'),
('branding','latin_ok'),('design','latin_ok'),('designer','latin_ok'),('graphic','latin_ok'),('motion','latin_ok'),('animation','latin_ok'),
('animator','latin_ok'),('sound','latin_ok'),('audio','latin_ok'),('mixing','latin_ok'),('mastering','latin_ok'),('lighting','latin_ok'),
('gaffer','latin_ok'),('grip','latin_ok'),('camera','latin_ok'),('cinema','latin_ok'),('film','latin_ok'),('movie','latin_ok'),
('series','latin_ok'),('netflix','latin_ok'),('amazon','latin_ok'),('apple','latin_ok'),('disney','latin_ok'),('keshet','latin_ok'),
('reshet','latin_ok'),('canon','latin_ok'),('sony','latin_ok'),('nikon','latin_ok'),('fujifilm','latin_ok'),('fuji','latin_ok'),
('panasonic','latin_ok'),('lumix','latin_ok'),('blackmagic','latin_ok'),('bmpcc','latin_ok'),('arri','latin_ok'),('alexa','latin_ok'),
('komodo','latin_ok'),('mavic','latin_ok'),('ronin','latin_ok'),('gopro','latin_ok'),('steadicam','latin_ok'),('adobe','latin_ok'),
('premiere','latin_ok'),('photoshop','latin_ok'),('lightroom','latin_ok'),('illustrator','latin_ok'),('indesign','latin_ok'),
('after','latin_ok'),('effects','latin_ok'),('aftereffects','latin_ok'),('davinci','latin_ok'),('resolve','latin_ok'),('final','latin_ok'),
('finalcut','latin_ok'),('avid','latin_ok'),('protools','latin_ok'),('logic','latin_ok'),('ableton','latin_ok'),('cubase','latin_ok'),
('blender','latin_ok'),('cinema4d','latin_ok'),('houdini','latin_ok'),('nuke','latin_ok'),('unreal','latin_ok'),('unity','latin_ok'),
('figma','latin_ok'),('canva','latin_ok'),('capcut','latin_ok'),('iphone','latin_ok'),('android','latin_ok'),('macbook','latin_ok'),
('english','latin_ok'),('hebrew','latin_ok'),('russian','latin_ok'),('french','latin_ok'),('spanish','latin_ok'),('arabic','latin_ok'),
('native','latin_ok'),('fluent','latin_ok'),('level','latin_ok'),('professional','latin_ok'),('expert','latin_ok'),('senior','latin_ok'),
('junior','latin_ok'),('voice','latin_ok'),('voiceover','latin_ok'),('dubbing','latin_ok'),('standup','latin_ok'),('comedy','latin_ok'),
('improv','latin_ok'),('theater','latin_ok'),('theatre','latin_ok'),('stage','latin_ok'),('acting','latin_ok'),('method','latin_ok'),
('coach','latin_ok'),('teacher','latin_ok'),('director','latin_ok'),('producer','latin_ok'),('production','latin_ok'),('assistant','latin_ok'),
('runner','latin_ok'),('manager','latin_ok'),('agent','latin_ok'),('agency','latin_ok'),('talent','latin_ok'),('extra','latin_ok'),
('double','latin_ok'),('stunt','latin_ok'),('tattoo','latin_ok'),('piercing','latin_ok'),('blonde','latin_ok'),('brunette','latin_ok'),
('curly','latin_ok'),('breakdance','latin_ok'),('gaming','latin_ok'),('esports','latin_ok'),('aka','latin_ok'),('with','latin_ok'),
('from','latin_ok'),('about','latin_ok'),('more','latin_ok'),('love','latin_ok'),('work','latin_ok'),('shoot','latin_ok'),('show','latin_ok'),
('live','latin_ok'),('event','latin_ok'),('events','latin_ok'),('wedding','latin_ok'),('party','latin_ok'),('color','latin_ok'),
('grading','latin_ok'),('colorist','latin_ok'),('script','latin_ok'),('writer','latin_ok'),('copywriter','latin_ok'),('social','latin_ok'),
('media','latin_ok'),('marketing','latin_ok'),('digital','latin_ok'),('stock','latin_ok'),('portfolio','latin_ok'),('reel','latin_ok'),
('showreel','latin_ok'),('demo','latin_ok'),('voiceovers','latin_ok')
on conflict (term) do nothing;

------------------------------------------------------------
-- 2. Normalizing helpers
------------------------------------------------------------
-- lower case, no niqqud, no invisible marks, unified digits (fullwidth, circled, keycap emoji, Arabic-Indic), regular final letters
create or replace function public.contact_norm(p text)
returns text language sql immutable set search_path = ''
as $$
  select translate(
           lower(regexp_replace(normalize(coalesce(p,''), NFKC), '[\u0591-\u05C7\uFE0F\u20E3\u200B-\u200F\u2060\uFEFF\u00AD]', '', 'g')),
           'ךםןףץ٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹',
           'כמנפצ01234567890123456789')
$$;

-- look-alike letters for word matching: digits and symbols as letters, i and l treated the same, no apostrophes
create or replace function public.contact_leet(p text)
returns text language sql immutable set search_path = ''
as $$
  select translate(regexp_replace(public.contact_norm(p), '[''׳״"`’‘]', '', 'g'), '013457@$!|l', 'oieastasiii')
$$;

-- builds a regex for one term: separators allowed between words, Hebrew prefixes allowed
create or replace function public.contact_term_rx(p_term text)
returns text language sql immutable set search_path = ''
as $$
  with t as (select regexp_replace(regexp_replace(public.contact_leet(p_term), '[^a-zא-ת ]', '', 'g'), '\s+', '[\s\.\-_*·]*', 'g') as r,
                    public.contact_leet(p_term) ~ '[a-z]' as latin,
                    length(regexp_replace(public.contact_leet(p_term), '\s', '', 'g')) as len)
  select case
    when latin then '(^|[^a-z])' || r || '($|[^a-z])'
    when len >= 4 then '(^|[^א-ת])[והבלשמכ]{0,2}' || r
    else '(^|[^א-ת])[והבלשמכ]{0,2}' || r || '($|[^א-ת])' end
  from t
$$;

------------------------------------------------------------
-- 3. The scanner: { block: bool, why: text, flags: [..] }
------------------------------------------------------------
create or replace function public.text_contact_scan(p text)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare
  n0 text; nl text; np text; t record; tok text; run text; sq text; w text; d text;
  flags text[] := '{}'; net boolean := false; phr boolean := false; poss boolean := false;
  has_h boolean := false; strong_h boolean := false;
  buf text := ''; ntok int := 0; tens boolean := false; rx text;
begin
  if p is null or btrim(p) = '' then return jsonb_build_object('block', false, 'flags', '[]'::jsonb); end if;
  n0 := public.contact_norm(p);
  nl := public.contact_leet(p);
  np := translate(regexp_replace(n0, '[''׳״"`’‘]', '', 'g'), 'l', 'i');

  -- a. classic contact details
  if n0 ~ '(\+?972[\s\-]?|(^|[^0-9])0)(5\d|7\d|[23489])[\s\-\.]?\d{3}[\s\-\.]?\d{4}'
     or n0 ~ '[a-z0-9._%+\-]+\s*@\s*[a-z0-9.\-]+\.[a-z]{2,}'
     or n0 ~ '(https?:|www\.|\.com\y|\.co\.il\y|\.net\y|\.org\y|\.me\y|\.io\y|\.ly\y|\.gg\y|\.tv\y|\.link\y|\.page\y|wa\.me|t\.me|bit\.ly|linktr\.ee)'
     or n0 ~ '(^|[^a-z0-9])@\s?[a-z0-9_.]{2,}' then
    return jsonb_build_object('block', true, 'why', 'contact');
  end if;
  -- "name (at) gmail" and similar
  if n0 ~ '[a-z0-9]\s*[\(\[\{<]\s*(at|שטרודל)\s*[\)\]\}>]' or (n0 ~ '[a-z0-9]\s+at\s+[a-z]' and n0 ~ '(gmail|walla|hotmail|yahoo|icloud|outlook)') then
    return jsonb_build_object('block', true, 'why', 'spelled');
  end if;

  -- b. phone numbers written as separate digits or in words
  for w in select x from regexp_split_to_table(regexp_replace(n0, '[^0-9a-zא-ת]+', ' ', 'g'), ' ') x where x <> '' loop
    d := null;
    if w ~ '^\d{1,4}$' then d := w;
    else
      d := case (case when length(w) > 2 and w like 'ו%' then substr(w, 2) else w end)
        when 'אפס' then '0' when 'אחת' then '1' when 'אחד' then '1' when 'שתיימ' then '2' when 'שתימ' then '2' when 'שניימ' then '2'
        when 'שלוש' then '3' when 'שלש' then '3' when 'שלושה' then '3' when 'ארבע' then '4' when 'ארבעה' then '4'
        when 'חמש' then '5' when 'חמישה' then '5' when 'שש' then '6' when 'שישה' then '6' when 'שבע' then '7' when 'שבעה' then '7'
        when 'שמונה' then '8' when 'תשע' then '9' when 'תשעה' then '9'
        when 'עשר' then '10' when 'עשרימ' then '20' when 'שלושימ' then '30' when 'ארבעימ' then '40' when 'חמישימ' then '50'
        when 'שישימ' then '60' when 'שבעימ' then '70' when 'שמונימ' then '80' when 'תשעימ' then '90'
        when 'zero' then '0' when 'one' then '1' when 'two' then '2' when 'three' then '3' when 'four' then '4'
        when 'five' then '5' when 'six' then '6' when 'seven' then '7' when 'eight' then '8' when 'nine' then '9'
        else null end;
    end if;
    if d is null then buf := ''; ntok := 0; tens := false; continue; end if;
    if tens and length(d) = 1 and d <> '0' and w !~ '^\d' then buf := left(buf, length(buf) - 1) || d; tens := false;
    else buf := buf || d; tens := (length(d) = 2 and d like '_0' and w !~ '^\d'); end if;
    ntok := ntok + 1;
    if ntok >= 3 and buf ~ '(972|(^|[^0-9])0)(5\d|7\d)\d{7}|(^|[^0-9])0[23489]\d{7}' then
      return jsonb_build_object('block', true, 'why', 'phone_words');
    end if;
  end loop;

  -- c. spelled-out symbols and mail services
  for t in select term from public.contact_terms where kind = 'spelled' loop
    if nl ~ public.contact_term_rx(t.term) then return jsonb_build_object('block', true, 'why', 'spelled'); end if;
  end loop;

  -- d. letter-by-letter spelling (m a y a / א י נ ס ט ה)
  for run in select (regexp_matches(n0, '(?:^|[^a-z0-9א-ת])((?:[a-z0-9א-ת][\s\.\-_*·/|+]+){3,}[a-z0-9א-ת])(?=$|[^a-z0-9א-ת])', 'g'))[1] loop
    if run ~ '[a-z]' then return jsonb_build_object('block', true, 'why', 'spelled_letters'); end if;
    if run ~ '[א-ת]' then
      sq := regexp_replace(public.contact_leet(run), '[^א-ת]', '', 'g');
      if exists (select 1 from public.contact_terms c where c.kind = 'network'
                 and public.contact_leet(c.term) ~ '[א-ת]' and strpos(sq, regexp_replace(public.contact_leet(c.term), '\s', '', 'g')) > 0) then
        return jsonb_build_object('block', true, 'why', 'spelled_letters');
      end if;
      flags := flags || btrim(run);
    end if;
  end loop;

  -- e. social networks (and possessive use: "האינסטה שלי", "insta: ...")
  for t in select term from public.contact_terms where kind = 'network' loop
    rx := public.contact_term_rx(t.term);
    if nl ~ rx then
      net := true; flags := flags || t.term;
      if np !~ rx then return jsonb_build_object('block', true, 'why', 'network_obf'); end if;
      if nl ~ (rx || '[a-zא-ת]*\s*[:=\-–>]') or nl ~ (rx || '[a-zא-ת]*\s+(שלי|שלנו|שלו|שלה)') or nl ~ ('(my|our)\s+' || regexp_replace(rx, '^\(\^\|\[\^a-z\]\)', '')) then
        poss := true;
      end if;
    end if;
  end loop;
  -- squeezed spelling of long names ("i-n-s-t-a-g-r-a-m" with mixed separators)
  if not net then
    sq := regexp_replace(nl, '[^a-z]', '', 'g');
    for t in select term from public.contact_terms where kind = 'network' and length(regexp_replace(term, '\s', '', 'g')) >= 7 and term ~ '^[a-z ]+$' loop
      if strpos(sq, regexp_replace(public.contact_leet(t.term), '\s', '', 'g')) > 0 and nl !~ '[a-z]{3,}' then
        net := true; flags := flags || t.term;
      end if;
    end loop;
  end if;

  -- f. "find me / follow me" phrases
  for t in select term from public.contact_terms where kind = 'phrase' loop
    if nl ~ public.contact_term_rx(t.term) then phr := true; flags := flags || t.term; end if;
  end loop;

  -- g. Latin words that look like a user name
  for tok in select distinct (regexp_matches(n0, '[a-z0-9][a-z0-9._]*[a-z0-9]', 'g'))[1] loop
    continue when tok !~ '[a-z]' or length(tok) < 4;
    continue when tok ~ '^\d+(k|p|fps|mm|cm|kg|hz|khz|gb|tb|mp|mb|x|th|st|nd|rd)$';
    continue when exists (select 1 from public.contact_terms c where c.kind = 'latin_ok'
                          and (c.term = replace(tok, '.', '') or c.term || 's' = tok or c.term || 'es' = tok));
    continue when exists (select 1 from public.contact_terms c where c.kind <> 'latin_ok' and c.term ~ '^[a-z ]+$'
                          and public.contact_leet(replace(c.term, ' ', '')) = public.contact_leet(tok));
    has_h := true; flags := flags || tok;
    if tok ~ '[a-z0-9]{2,}[._][a-z0-9]{2,}' or tok ~ '[a-z]{3,}\d{2,}' or tok ~ '\d{2,}[a-z]{3,}' then strong_h := true; end if;
  end loop;

  if strong_h then return jsonb_build_object('block', true, 'why', 'handle'); end if;
  if net and (has_h or phr or poss) then return jsonb_build_object('block', true, 'why', 'network'); end if;
  if phr and has_h then return jsonb_build_object('block', true, 'why', 'phrase'); end if;
  return jsonb_build_object('block', false, 'flags', to_jsonb(flags));
end $$;
revoke execute on function public.text_contact_scan(text) from public, anon, authenticated;

------------------------------------------------------------
-- 4. check_text: same contract ('ok' | 'review', raises on block), now with the scanner.
--    JSON input (card attributes) is checked by its text values only.
------------------------------------------------------------
create or replace function public.check_text(p text)
returns text language plpgsql stable security definer set search_path = ''
as $$
declare n text; squeezed text; w record; result text := 'ok'; s jsonb; j jsonb;
begin
  if p is null or btrim(p) = '' then return 'ok'; end if;
  if p ~ '^\s*[\{\[]' then
    begin j := p::jsonb; exception when others then j := null; end;
    if j is not null then
      select string_agg(v #>> '{}', E'\n') into p from jsonb_path_query(j, 'strict $.**') v where jsonb_typeof(v) = 'string';
      if p is null then return 'ok'; end if;
    end if;
  end if;
  s := public.text_contact_scan(p);
  if (s->>'block')::boolean then raise exception 'TEXT_HAS_CONTACT_DETAILS'; end if;
  if jsonb_array_length(coalesce(s->'flags', '[]'::jsonb)) > 0 then result := 'review'; end if;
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
revoke execute on function public.check_text(text) from public, anon, authenticated;

------------------------------------------------------------
-- 5. Flags for the admin (what to look at in a bio / update)
------------------------------------------------------------
create or replace function public.admin_text_flags(p text)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
begin
  if not public.is_admin() then raise exception 'NOT_ALLOWED'; end if;
  return public.text_contact_scan(p);
end $$;
revoke execute on function public.admin_text_flags(text) from public, anon;
grant execute on function public.admin_text_flags(text) to authenticated;

------------------------------------------------------------
-- 6. Log of blocked attempts + automatic warning at every 3rd attempt in 30 days
--    (the block itself rolls back, so the page reports it right after, and the server re-checks the text)
------------------------------------------------------------
create table if not exists public.text_block_log (
  id bigint generated always as identity primary key,
  account uuid not null references public.accounts(id) on delete cascade,
  excerpt text not null,
  why text,
  created_at timestamptz not null default now()
);
create index if not exists text_block_log_account on public.text_block_log (account, created_at desc);
alter table public.text_block_log enable row level security;
drop policy if exists "block log admin only" on public.text_block_log;
create policy "block log admin only" on public.text_block_log for select using (public.is_admin());

create or replace function public.log_text_block(p_texts text[])
returns int language plpgsql volatile security definer set search_path = ''
as $$
declare uid uuid := (select auth.uid()); x text; s jsonb; added int := 0; cnt int;
begin
  if uid is null then raise exception 'NOT_ALLOWED'; end if;
  if (select count(*) from public.text_block_log where account = uid and created_at > now() - interval '1 day') >= 20 then return 0; end if;
  foreach x in array coalesce(p_texts, '{}') loop
    exit when added >= 3;
    continue when x is null or btrim(x) = '';
    s := public.text_contact_scan(left(x, 3000));
    if (s->>'block')::boolean then
      insert into public.text_block_log (account, excerpt, why) values (uid, left(x, 500), s->>'why');
      added := added + 1;
    end if;
  end loop;
  if added > 0 then
    select count(*) into cnt from public.text_block_log where account = uid and created_at > now() - interval '30 days';
    if cnt >= 3 and (cnt - added) / 3 < cnt / 3 then
      insert into public.account_enforcement as e (id, level, warn_count, last_warning, last_warning_at, updated_at)
        values (uid, 'ok', 1, 'אזהרה: כמה ניסיונות לשתף פרטי קשר או רשתות חברתיות. כל הפניות עוברות דרך SetMatch על מנת ליצור סביבת עבודה בטוחה שתגן עלייך. המשך ניסיונות עלול להוביל להגבלת החשבון.', now(), now())
      on conflict (id) do update set warn_count = e.warn_count + 1, last_warning = excluded.last_warning, last_warning_at = now(), updated_at = now();
    end if;
  end if;
  return added;
end $$;
revoke execute on function public.log_text_block(text[]) from public, anon;
grant execute on function public.log_text_block(text[]) to authenticated;
