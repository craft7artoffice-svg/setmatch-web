// SetMatch app core: Supabase client, session, guards, shared UI helpers.
// The publishable key is meant to be public: all protection is enforced by the database rules.
const SB_URL = 'https://nhybxfclbyobqlanftot.supabase.co';
const SB_KEY = 'sb_publishable_S1_BIj2lGuhUB5ncQP-uyQ_G0L9Zqg8';
const sb = window.supabase.createClient(SB_URL, SB_KEY, { auth: { persistSession: true, autoRefreshToken: true } });

const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];
const esc = v => String(v ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

// Hebrew messages for database errors (the database never reveals which word triggered a block)
const ERR = {
  TEXT_HAS_CONTACT_DETAILS: 'אי אפשר לשתף פרטי קשר או רשתות חברתיות (טלפון, מייל, קישור, שם משתמש או שם של רשת). כל הפניות עוברות דרך SetMatch על מנת ליצור סביבת עבודה בטוחה שתגן עלייך.',
  SAVED_LISTS_LIMIT: 'אפשר עד 50 רשימות. אפשר למחוק רשימה ישנה ולפתוח חדשה.',
  SAVED_ITEMS_LIMIT: 'ברשימה אחת אפשר לשמור עד 200 כרטיסים.',
  TEXT_BLOCKED: 'הטקסט לא נשמר כי הוא לא עומד בכללי האתר.',
  INVALID_ID_NUMBER: 'מספר תעודת הזהות לא תקין. כדאי לבדוק שוב את הספרות.',
  INVALID_GUARDIAN_ID: 'מספר תעודת הזהות של ההורה לא תקין.',
  INVALID_BIRTH_DATE: 'תאריך הלידה לא תקין.',
  MINOR_NEEDS_PARENT: 'מתחת לגיל 18 ההרשמה נעשית רק על ידי הורה או אפוטרופוס/ית.',
  MINOR_CANNOT_REGISTER_AGENCY: 'רישום סוכנות מגיל 18 בלבד.',
  MINOR_TALENT_ROLES_ONLY: 'מתחת לגיל 18 אפשר לבחור רק תפקידי טאלנט.',
  ACCOUNT_REMOVED: 'תעודת הזהות שייכת לחשבון שהוסר מהאתר. אם זה החשבון שלך, אפשר להיכנס אליו עם המייל המקורי ולשלוח משם בקשת חזרה.',
  RESTRICTED_NO_CONTACT: 'בתקופה הזו אי אפשר לשלוח פניות לכרטיסים. אפשר להגיש מועמדות למשרות.',
  APPEAL_TOO_SHORT: 'ההסבר קצר מדי. כתבו כמה משפטים.',
  APPEAL_TOO_LONG: 'ההסבר ארוך מדי. עד 1,000 תווים.',
  REASON_REQUIRED: 'צריך לכתוב סיבה שהמשתמש/ת יראה.',
  UNTIL_REQUIRED: 'בהחזרה עם הגבלות צריך לבחור תאריך סיום עתידי.',
  NOT_REMOVED: 'החשבון לא במצב הסרה.',
  HANDSHAKE_NEEDS_ACCEPTED_CONTACT: 'לחיצת יד נפתחת רק אחרי פנייה שהתקבלה או מועמדות ברשימה הקצרה.',
  HANDSHAKE_LOCKED: 'לחיצת היד כבר נעולה. שינוי אפשרי רק בהסכמת שני הצדדים.',
  HS_EXISTS: 'כבר יש לחיצת יד פתוחה מול הצד הזה.',
  HS_REQUIRED: 'חסרים פרטי חובה: תפקיד, מועד, עיר וסכום.',
  HS_DATE: 'התאריך צריך להיות היום או אחר כך.',
  HS_FIELD_TOO_LONG: 'אחד השדות ארוך מדי.',
  HS_VERSION_CHANGED: 'הצד השני עדכן את התנאים בינתיים. רעננו את הדף ובדקו את הגרסה החדשה.',
  HS_NOT_YET: 'אפשר לענות רק אחרי יום העבודה.',
  REVIEW_NOT_OPEN: 'אפשר לכתוב ביקורת רק אחרי ששני הצדדים סימנו את יום העבודה, או 7 ימים אחרי הסימון הראשון.',
  REVIEW_CLOSED: 'עברו 14 יום, והזמן לכתוב ביקורת על העבודה הזו הסתיים.',
  REVIEW_EXISTS: 'כבר כתבת ביקורת על העבודה הזו.',
  REVIEW_RATINGS: 'דרגו את כל השאלות וענו אם הייתם עובדים שוב.',
  REVIEW_TOO_SHORT: 'כתבו לפחות משפט קצר (10 תווים).',
  REVIEW_TOO_LONG: 'הטקסט ארוך מדי.',
  REVIEW_ALREADY_FIXED: 'הביקורת כבר תוקנה פעם אחת.',
  HS_OPEN: 'יש לחיצת יד פתוחה. קודם צריך לסגור אותה, בביצוע או בביטול.',
  DELETE_CONFIRM: 'כדי לאשר, כתבו את המילה מחיקה.',
  REAUTH_REQUIRED: 'לאישור אחרון צריך ללחוץ על הקישור שנשלח למייל, ואז למחוק תוך 15 דקות.',
  ACCOUNT_EXISTS_RETURN: 'כבר יש חשבון עם תעודת הזהות הזו. היכנסו עם המייל של החשבון הקודם, וכל ההיסטוריה תחזור. אם אין לכם גישה אליו, פנו אלינו.',
  TOO_MANY_LOOKUPS: 'היו יותר מדי ניסיונות היום. נסו שוב מחר, או פנו אלינו.',
  EMAIL_SERVICE_PENDING: 'הדרך הזו תיפתח בקרוב. בינתיים אפשר לאמת מול הצוות.',
  EMAIL_CHANGE_OPEN: 'כבר יש בקשה פתוחה להחלפת המייל של החשבון הזה.',
  EMAIL_CHANGE_DOCS: 'צריך להעלות צילום תעודת זהות וסלפי.',
  REQUESTER_NOT_EMPTY: 'לחשבון של המבקש כבר יש כרטיס או פעילות. צריך לבדוק ידנית לפני האישור.',
  CONTACT_UNAVAILABLE: 'לא ניתן לשלוח פנייה לכרטיס הזה.',
  TOO_MANY_REPORTS: 'שלחת הרבה דיווחים היום. אם זה דחוף, פנו למשטרה 100.',
  REPORT_TOO_LONG: 'הפירוט ארוך מדי. עד 2,000 תווים.',
  NOTE_REQUIRED: 'בדיווח על קטין/ה צריך הערה פנימית לפני סגירה.',
  CARD_INCOMPLETE: 'הפעולה הזו נפתחת ב-100%. מה שחסר מופיע באזור האישי.',
  LICENSE_DECLARATION_REQUIRED: 'צריך לסמן את ההצהרה על הרישיון.',
  LICENSE_DOC_REQUIRED: 'צריך להעלות מסמך לרישיון.',
  LICENSE_EXPIRY_REQUIRED: 'צריך תאריך תפוגה עתידי, כמו שמופיע ברישיון.',
  PERSONAL_DETAILS_LOCKED: 'הפרטים האישיים נעולים אחרי השליחה. לתיקון, פנו אלינו.',
  EDIT_VIA_REVISION: 'שינוי בכרטיס מאושר נשלח לאישור.',
  MINORS_REGULAR_WARDROBE_ONLY: 'בהצעה לקטינים אפשר לבחור רק לבוש רגיל.',
  AGENCY_SUBSCRIPTION_REQUIRED: 'פרסום הצעות לסוכנות דורש מנוי פעיל.',
  HANDSHAKE_NEEDS_ACCEPTED_CONTACT: 'לחיצת יד נפתחת רק אחרי פנייה שאושרה או מועמדות שנבחרה.',
  FULL_NAME_HEBREW: 'את השם המלא כותבים בעברית, בדיוק כמו בתעודת הזהות.',
  FULL_NAME_TWO_WORDS: 'צריך שם פרטי ושם משפחה, כמו בתעודת הזהות.',
  FIRST_NAME_MISMATCH: 'השם הפרטי בכרטיס חייב להיות השם הפרטי שבתעודת הזהות.',
  NOT_ALLOWED: 'הפעולה לא מותרת.',
  'duplicate key value violates unique constraint "accounts_private_id_number_key"': 'מספר תעודת הזהות כבר רשום באתר.',
};
// a blocked text is rolled back on the server, so the page reports the attempt right after (the server re-checks it)
let _blkAt = 0;
function reportBlockedText() {
  if (Date.now() - _blkAt < 3000) return; _blkAt = Date.now();
  const vals = [...new Set([...document.querySelectorAll('textarea, input[type=text], input:not([type])')]
    .filter(el => !el.readOnly && !el.disabled && el.value && el.value.trim().length > 1).map(el => el.value.slice(0, 2000)))].slice(0, 10);
  if (vals.length) sb.rpc('log_text_block', { p_texts: vals }).then(() => {}, () => {});
}
function errText(e) {
  const m = (e && (e.message || e.error_description || e)) + '';
  if (m.includes('TEXT_HAS_CONTACT_DETAILS')) { try { reportBlockedText(); } catch (_) {} }
  for (const k of Object.keys(ERR)) if (m.includes(k)) return ERR[k];
  if (m.includes('Invalid login credentials')) return 'המייל או הסיסמה לא נכונים.';
  if (m.includes('Email not confirmed')) return 'צריך לאשר את המייל קודם. חפשו אצלכם מייל מ-SetMatch.';
  if (m.includes('User already registered')) return 'המייל כבר רשום. אפשר להתחבר.';
  if (m.includes('Password should be')) return 'הסיסמה קצרה מדי: לפחות 8 תווים.';
  if (m.includes('rate limit') || m.includes('security purposes')) return 'נשלחו יותר מדי קישורים. נסו שוב בעוד כמה דקות.';
  return 'משהו השתבש. נסו שוב.';
}

// ---- motion helpers (all turn off when the device asks for reduced motion) ----
const SM_CALM = () => window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches;
document.documentElement.classList.add('first');
{ const setH = () => document.documentElement.style.setProperty('--hdr', (document.querySelector('.hdr')?.offsetHeight || 64) + 'px');
  addEventListener('DOMContentLoaded', setH); addEventListener('resize', setH); }
setTimeout(() => document.documentElement.classList.remove('first'), 1400);
function countUp(el, to, from = 0, ms = 700, fmt = n => n.toLocaleString('he-IL'), suffix = '') {
  if (!el) return;
  to = Number(to) || 0; from = Number(from) || 0;
  if (SM_CALM() || to === from) { el.textContent = fmt(to) + suffix; return; }
  const t0 = performance.now();
  const tick = now => { const k = Math.min(1, (now - t0) / ms), e = 1 - Math.pow(1 - k, 3);
    el.textContent = fmt(Math.round(from + (to - from) * e)) + suffix; if (k < 1) requestAnimationFrame(tick); };
  requestAnimationFrame(tick);
}
// animates a .jn-m meter (bar + number) from an earlier value
function animMeter(root, from, to) {
  if (!root) return;
  const b = root.querySelector('.jn-m b'), n = root.querySelector('.jn-m-h span:last-child');
  if (b && from != null && !SM_CALM()) { b.style.width = from + '%'; void b.offsetWidth; b.style.width = to + '%'; }
  if (n && from != null) countUp(n, to, from, 600, x => String(x), '%');
}
// short celebration layer: 'check' (sent), 'hands' (handshake locked), 'unlock' (card opened)
function celebrate(kind, title, sub) {
  const icons = {
    check: '<svg viewBox="0 0 80 80" class="cel-svg"><circle cx="40" cy="40" r="34" class="cel-ring"/><path d="M24 41l11 11 21-23" class="cel-tick"/></svg>',
    hands: '<svg viewBox="0 0 120 80" class="cel-svg cel-v"><path d="M20 14 L46 66" class="cel-l"/><path d="M100 14 L74 66" class="cel-r"/><path d="M46 14 L60 50 L74 14" class="cel-m"/></svg>',
    unlock: '<svg viewBox="0 0 80 80" class="cel-svg"><rect x="18" y="36" width="44" height="30" rx="6" class="cel-body"/><path d="M28 36 V26 a12 12 0 0 1 24 0" class="cel-sh"/></svg>'
  };
  const d = document.createElement('div');
  d.className = 'cel cel-' + kind; d.setAttribute('role', 'status');
  d.innerHTML = `<div class="cel-box">${icons[kind] || icons.check}<strong>${esc(title || '')}</strong>${sub ? `<span>${esc(sub)}</span>` : ''}</div>`;
  document.body.append(d);
  const close = () => { d.classList.add('out'); setTimeout(() => d.remove(), 250); };
  d.onclick = close; setTimeout(close, SM_CALM() ? 1800 : 2300);
}
// a chosen chip pops once, at the moment it is chosen
document.addEventListener('change', e => {
  const t = e.target; if (!t.matches || !t.checked) return;
  const el = t.matches('.chip input') ? t.nextElementSibling : t.closest('.jn-opt');
  if (el) { el.classList.remove('pop'); void el.offsetWidth; el.classList.add('pop'); }
});
// progress bar under the header: dark bar, teal→gold fill from right to left, a win at 25/50/75/100%
const SM_MILES = [[25, 'כל הכבוד! צעד ראשון מאחורינו'], [50, 'חצי דרך, ואת/ה בדיוק בכיוון'], [75, 'עכשיו כבר רואים אותך'], [100, 'זו כבר מקצוענות!']];
function barSet(B, v, miles = true) {
  if (!B) return;
  const t = B.querySelector(':scope > i'); if (!t) return;
  if (miles && !t.dataset.ticks) { t.dataset.ticks = 1; SM_MILES.filter(([m]) => m < 100).forEach(([m]) => t.insertAdjacentHTML('beforeend', `<u style="--p:${m}%"></u>`)); }
  if (!miles) t.querySelectorAll('u').forEach(u => u.remove()), delete t.dataset.ticks;
  v = Math.max(0, Math.min(100, Math.round(v)));
  const prev = B.dataset.v != null && B.dataset.v !== '' ? +B.dataset.v : null;
  t.querySelector('b').style.width = (100 - v) + '%';
  B.dataset.v = v;
  if (!miles || prev == null || v <= prev) return;
  SM_MILES.filter(([m]) => prev < m && v >= m).slice(-1).forEach(([m, txt]) => barWin(B, m, txt));
}
function barWin(B, m, txt) {
  B.classList.remove('win'); void B.offsetWidth; B.classList.add('win');
  const w = document.createElement('div'); w.className = 'sm-win'; w.style.setProperty('--p', Math.min(m, 80) + '%'); w.textContent = '🎉 ' + txt; w.setAttribute('role', 'status');
  B.append(w);
  if (!SM_CALM()) {
    const burst = document.createElement('div'); burst.className = 'sm-burst'; burst.style.setProperty('--p', Math.min(m, 97) + '%');
    burst.innerHTML = Array.from({ length: 14 }, (_, i) => { const a = (i / 14) * Math.PI * 2, r = 26 + Math.random() * 22;
      return `<span style="--dx:${Math.round(Math.cos(a) * r)}px;--dy:${Math.round(Math.sin(a) * r)}px;--c:${i % 2 ? 'var(--gold)' : 'var(--teal)'}"></span>`; }).join('');
    B.append(burst); setTimeout(() => burst.remove(), 1000);
  }
  setTimeout(() => w.remove(), 2200);
}
// ---- web push ----
const VAPID_PUBLIC = 'BH04eKsieylbPK7AtM2AgZ3j9-X9Mj4Y5b5qnkpDtxihfEadozp6xUxI01s8Hb_SYg05j9ObI33vBBNj5rUF4ro';
const PUSH_TOPICS = [['account', 'אישור החשבון ומסמכים'], ['card', 'אישור הכרטיס'], ['request', 'פניות'], ['handshake', 'לחיצות יד ותזכורות'], ['review', 'ביקורות'], ['job', 'משרות ומועמדויות']];
const isStandalone = () => matchMedia('(display-mode: standalone)').matches || navigator.standalone === true;
const pushAvailable = () => 'serviceWorker' in navigator && 'PushManager' in window && 'Notification' in window;
// 'on' | 'off' | 'denied' | 'ios-install' (iPhone: install to the home screen first) | 'no'
async function pushState() {
  if (!pushAvailable()) return /iphone|ipad|ipod/i.test(navigator.userAgent) && !isStandalone() ? 'ios-install' : 'no';
  if (Notification.permission === 'denied') return 'denied';
  try { const reg = await navigator.serviceWorker.ready; const sub = await reg.pushManager.getSubscription(); return sub && Notification.permission === 'granted' ? 'on' : 'off'; } catch (_) { return 'off'; }
}
// returns 'on', or a reason: 'denied' | 'dismissed' | 'no' | 'sub:<error>' | 'save:<error>'
async function enablePush() {
  if (!pushAvailable()) return 'no';
  let perm;
  try { perm = await Notification.requestPermission(); } catch (e) { return 'sub:' + (e.name || e.message); }
  if (perm === 'denied') return 'denied';
  if (perm !== 'granted') return 'dismissed';
  let sub;
  try {
    const reg = await navigator.serviceWorker.ready;
    const key = Uint8Array.from(atob(VAPID_PUBLIC.replace(/-/g, '+').replace(/_/g, '/') + '='.repeat((4 - VAPID_PUBLIC.length % 4) % 4)), c => c.charCodeAt(0));
    sub = (await reg.pushManager.getSubscription()) || await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: key });
  } catch (e) { console.warn('push subscribe', e); return 'sub:' + (e.name || e.message); }
  const j = sub.toJSON();
  const { error } = await sb.rpc('push_subscribe', { p_endpoint: j.endpoint, p_p256dh: j.keys.p256dh, p_auth: j.keys.auth, p_ua: navigator.userAgent });
  if (error) { console.warn('push save', error); return 'save:' + (error.message || ''); }
  return 'on';
}
function pushWhy(r) {
  if (r === 'denied') return 'ההתראות חסומות לאתר הזה. לוחצים על סמל המנעול ליד הכתובת בדפדפן, מאפשרים "התראות", ומנסים שוב.';
  if (r === 'dismissed') return 'הדפדפן לא אישר את ההתראות. אם לא הופיעה שאלה, ייתכן שזה דפדפן שלא תומך בהן (למשל דפדפן מובנה בתוך אפליקציה). אפשר לפתוח את האתר ב-Chrome ולנסות שוב.';
  if (r === 'no') return 'הדפדפן הזה לא תומך בהתראות. אפשר לנסות ב-Chrome.';
  if (String(r).startsWith('sub:')) return 'הדפדפן לא הצליח להירשם לשירות ההתראות (' + String(r).slice(4) + '). אפשר לנסות ב-Chrome.';
  return 'ההרשמה להתראות לא נשמרה. נסו שוב בעוד רגע.';
}
async function disablePush() {
  try { const reg = await navigator.serviceWorker.ready; const sub = await reg.pushManager.getSubscription();
    if (sub) { await sb.rpc('push_unsubscribe', { p_endpoint: sub.endpoint }); await sub.unsubscribe(); } } catch (_) {}
  return 'off';
}
// offer right after the verification step: "we'll tell you when the account is approved"
async function offerPush(then, key = 'sm_push_offer') {
  const st = await pushState();
  let seen = null; try { seen = localStorage.getItem(key); } catch (_) {}
  if (st === 'on' || st === 'denied' || st === 'no' || (seen && Date.now() - +seen < 14 * 864e5)) return then && then();
  const d = document.createElement('dialog'); d.className = 'rpt push-offer';
  d.innerHTML = `<form method="dialog"><div class="po-ic" aria-hidden="true">🔔</div><h2 style="margin:0;font-size:22px">לעדכן אותך כשהחשבון יאושר?</h2>
    <p style="margin:0;font-size:16px;line-height:1.45">נשלח התראה לטלפון ברגע שהצוות מאשר את החשבון, וגם כשיש פנייה חדשה או לחיצת יד. אפשר לכבות בכל רגע באזור האישי.</p>
    ${st === 'ios-install' ? `<p class="jn-tip" style="margin:0">באייפון, התראות עובדות רק כשהאתר מותקן: לוחצים על כפתור השיתוף <b>⬆</b> ואז "הוספה למסך הבית", ופותחים את SetMatch מהמסך.</p>` : ''}
    <p class="err" id="po-e"></p>
    <div class="row" style="margin:0">${st === 'ios-install' ? '<button class="btn btn-gold" value="x">הבנתי</button>' : '<button class="btn btn-gold" type="button" id="po-y">כן, תעדכנו אותי</button><button class="btn btn-line" value="x">לא עכשיו</button>'}</div></form>`;
  document.body.append(d);
  d.addEventListener('close', () => { try { localStorage.setItem(key, String(Date.now())); } catch (_) {} d.remove(); then && then(); });
  d.querySelector('#po-y')?.addEventListener('click', async () => {
    const r = await enablePush();
    if (r === 'on') { d.close(); toast('מעולה! נעדכן אותך בטלפון.'); }
    else d.querySelector('#po-e').textContent = pushWhy(r);
  });
  d.showModal();
}
// ---- bell: what is waiting for the member ----
async function paintBell() {
  const wrap = document.querySelector('.hdr .wrap'); if (!wrap) return;
  let w = wrap.querySelector('.bellw');
  if (!w) {
    w = document.createElement('div'); w.className = 'bellw';
    w.innerHTML = `<button type="button" class="bell" aria-haspopup="true" aria-expanded="false"><svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M18 8a6 6 0 0 0-12 0c0 7-3 9-3 9h18s-3-2-3-9"/><path d="M13.7 21a2 2 0 0 1-3.4 0"/></svg><span class="cnt" hidden></span></button><div class="bellp" hidden></div>`;
    wrap.insertBefore(w, wrap.querySelector('#burger'));
    const b = w.querySelector('.bell'), p = w.querySelector('.bellp');
    b.onclick = e => { e.stopPropagation(); p.hidden = !p.hidden; b.setAttribute('aria-expanded', String(!p.hidden)); };
    document.addEventListener('click', e => { if (!w.contains(e.target)) { p.hidden = true; b.setAttribute('aria-expanded', 'false'); } });
    document.addEventListener('visibilitychange', () => { if (!document.hidden) paintBell(); });
  }
  const { data } = await sb.rpc('my_pending');
  const list = data || [], total = list.reduce((t, x) => t + (x.n || 0), 0);
  const c = w.querySelector('.cnt'), b = w.querySelector('.bell');
  const was = +(c.textContent || 0);
  c.hidden = !total; c.textContent = total > 9 ? '9+' : String(total);
  b.classList.toggle('has', !!total);
  if (total > was && !SM_CALM()) { b.classList.remove('ring'); void b.offsetWidth; b.classList.add('ring'); }
  b.setAttribute('aria-label', total ? `${total} דברים מחכים לך` : 'אין עדכונים חדשים');
  try { if ('setAppBadge' in navigator) total ? navigator.setAppBadge(total) : navigator.clearAppBadge(); } catch (_) {}
  w.querySelector('.bellp').innerHTML = list.length
    ? list.map(x => `<a href="${x.u}"><b>${x.n}</b><span>${esc(x.t)}</span></a>`).join('')
    : '<p>אין עדכונים חדשים. נעדכן כאן כשמשהו יחכה לך.</p>';
}
// first open from the home-screen icon: a full welcome screen with one button
async function welcomePush() {
  const st = await pushState();
  if (st !== 'off') return;
  let seen = null; try { seen = localStorage.getItem('sm_push_welcome'); } catch (_) {}
  if (seen && Date.now() - +seen < 14 * 864e5) return;
  const d = document.createElement('div'); d.className = 'pw'; d.setAttribute('role', 'dialog'); d.setAttribute('aria-modal', 'true'); d.setAttribute('aria-labelledby', 'pw-t');
  d.innerHTML = `<div class="pw-in"><span class="pw-logo" aria-hidden="true"><svg><use href="#mark"/></svg></span>
    <h1 id="pw-t">ברוכים הבאים!</h1>
    <p>כדי שלא תפספס/י אף הזדמנות, נעדכן אותך ישר לטלפון:</p>
    <ul><li>✓ כשהחשבון והכרטיס מאושרים</li><li>✓ כשמגיעה פנייה או שהצד השני מעוניין</li><li>✓ לחיצות יד ותזכורת לפני יום העבודה</li></ul>
    <button type="button" class="btn btn-gold pw-go">🔔 הפעלת התראות</button>
    <p class="err pw-e" role="alert"></p>
    <button type="button" class="pw-later">לא עכשיו</button>
    <small>אפשר לשנות או לכבות בכל רגע, באזור האישי.</small></div>`;
  document.body.append(d); document.documentElement.classList.add('pw-open');
  const close = () => { try { localStorage.setItem('sm_push_welcome', String(Date.now())); } catch (_) {} d.remove(); document.documentElement.classList.remove('pw-open'); };
  d.querySelector('.pw-later').onclick = close;
  d.querySelector('.pw-go').onclick = async () => {
    const b = d.querySelector('.pw-go'); b.disabled = true;
    const r = await enablePush();
    if (r === 'on') { close(); celebrate('check', 'ההתראות הופעלו', 'נעדכן אותך ברגע שיש משהו חדש.'); }
    else { b.disabled = false; d.querySelector('.pw-e').textContent = pushWhy(r); }
  };
  d.querySelector('.pw-go').focus();
}
// skeleton instead of "טוען..."
const SKEL = '<div class="skel" role="status" aria-label="טוען"><i></i><i></i><i></i></div>';

function toast(msg, kind = 'ok') {
  let t = $('#toast');
  if (!t) { t = document.createElement('div'); t.id = 'toast'; t.setAttribute('role', 'status'); document.body.append(t); }
  t.textContent = msg; t.className = 'toast ' + kind; t.hidden = false;
  t.classList.remove('in'); void t.offsetWidth; t.classList.add('in');
  clearTimeout(t._h); t._h = setTimeout(() => (t.hidden = true), 5000);
}

// session + account state
let _me = null;
async function me(force) {
  if (_me && !force) return _me;
  const { data: { session } } = await sb.auth.getSession();
  if (!session) return (_me = null);
  const uid = session.user.id;
  const [{ data: acc }, { data: adm }, { data: enf }] = await Promise.all([
    sb.from('accounts').select('id,account_type,is_minor,verification,verification_note,verification_docs,verification_req_at').eq('id', uid).maybeSingle(),
    sb.rpc('is_admin'),
    sb.rpc('my_enforcement'),
  ]);
  return (_me = { uid, email: session.user.email, acc, admin: !!adm, enf: enf || { level: 'ok' } });
}
async function requireLogin() {
  const m = await me();
  if (!m) { location.href = '/login?next=' + encodeURIComponent(location.pathname + location.search); throw new Error('redirect'); }
  if (m.enf?.level === 'removed' && location.pathname !== '/removed') { location.href = '/removed'; throw new Error('redirect'); }
  if (m.enf?.closure && !m.admin && location.pathname !== '/closed') { location.href = '/closed'; throw new Error('redirect'); }
  return m;
}

// header: swap login/join for "my area" and logout when signed in
async function paintHeader() {
  // always-available install entry in the menu (needed for push on iPhone)
  if (!isStandalone()) $$('#nav').forEach(n => { if (!n.querySelector('.nav-inst')) { n.insertAdjacentHTML('beforeend', '<button type="button" class="nav-inst">📲 התקנת האפליקציה</button>'); n.querySelector('.nav-inst').onclick = () => openInstall(); } });
  const m = await me();
  if (m && isStandalone()) setTimeout(() => welcomePush(), 600);
  const acts = $$('.hdr .acts');
  if (!m) return;
  acts.forEach(a => {
    a.innerHTML = (m.admin ? '<a class="btn btn-line" href="/admin">ניהול</a>' : '') +
      '<a class="btn btn-gold" href="/me">האזור שלי</a><button class="btn btn-line" id="logout" type="button">יציאה</button>';
  });
  $('#logout')?.addEventListener('click', async () => { await sb.auth.signOut(); location.href = '/'; });
  paintBell();
  $$('#nav').forEach(n => { if (!n.querySelector('a[href="/saved"]')) n.querySelector('a[href="/directory"]')?.insertAdjacentHTML('afterend', '<a href="/saved">השמורים</a>'); });
  if (m.enf?.level === 'removed' && !m.admin) {
    const bar = document.createElement('div');
    bar.className = 'pendingbar';
    bar.innerHTML = '<div class="wrap">החשבון הוסר מהאתר. <a href="/removed">לפרטים ולבקשת חזרה</a></div>';
    $('.hdr').after(bar);
    return;
  }
  if (m.enf?.warning && !m.admin) {
    const bar = document.createElement('div');
    bar.className = 'pendingbar';
    bar.innerHTML = '<div class="wrap">קיבלת אזהרה מצוות SetMatch: ' + esc(m.enf.warning.replace(/^אזהרה: /, '')) + '. <a href="/safety">לכללי הבטיחות</a> · הפרה נוספת עלולה להוביל להסרה.</div>';
    $('.hdr').after(bar);
    return;
  }
  if ((m.enf?.no_contact || m.enf?.probation) && !m.admin) {
    const bar = document.createElement('div');
    bar.className = 'pendingbar';
    bar.innerHTML = '<div class="wrap">החשבון פעיל עם הגבלות עד ' + new Date(m.enf.until).toLocaleDateString('he-IL') + '. <a href="/removed">מה זה אומר</a></div>';
    $('.hdr').after(bar);
    return;
  }
  if (m.acc && m.acc.verification !== 'approved' && !m.admin) {
    const bar = document.createElement('div');
    bar.className = 'pendingbar' + (['more_info', 'rejected'].includes(m.acc.verification) ? ' urgent' : '');
    if (m.acc.verification === 'more_info') {
      bar.innerHTML = '<div class="wrap"><span><b>נדרש ממך מסמך נוסף</b> כדי שנוכל לאשר את החשבון.</span>' + (location.pathname === '/me' ? '' : '<a class="btn btn-gold btn-sm" href="/me#fix">להשלמה עכשיו</a>') + '</div>';
      $('.hdr').after(bar); return;
    }
    bar.innerHTML = '<div class="wrap">' + ({
      unverified: 'ההרשמה לא הושלמה. <a href="/join">להמשך ההרשמה</a>',
      submitted: 'החשבון ממתין לאישור. בינתיים אפשר לצפות במאגר ובלוח הדרושים.',
      more_info: 'ביקשנו מסמך נוסף. <a href="/me#fix">לפרטים</a>',
      rejected: '<span><b>ההרשמה לא אושרה.</b></span><a class="btn btn-gold btn-sm" href="/me#fix">לפרטים</a>',
    }[m.acc.verification] || '') + '</div>';
    $('.hdr').after(bar);
  }
}

// reference data (cached)
let _ref = null;
async function ref() {
  if (_ref) return _ref;
  const [roles, regions, attrs, lic, thr] = await Promise.all([
    sb.from('roles').select('*').eq('active', true).order('sort'),
    sb.from('regions').select('*').order('sort'),
    sb.from('attribute_defs').select('*').eq('active', true).order('sort'),
    sb.from('license_types').select('*').eq('active', true).order('sort'),
    sb.from('completion_thresholds').select('*'),
  ]);
  // driving/licenses were replaced by verified licenses (member_licenses)
  _ref = { roles: roles.data || [], regions: regions.data || [], attrs: (attrs.data || []).filter(a => !['driving', 'licenses'].includes(a.id)), lic: lic.data || [] };
  _ref.thr = Object.fromEntries((thr.data || []).map(t => [t.feature, t.min_pct]));
  _ref.thrLabel = Object.fromEntries((thr.data || []).map(t => [t.feature, t.label_he]));
  _ref.licName = Object.fromEntries(_ref.lic.map(l => [l.code, l.name_he]));
  _ref.roleName = Object.fromEntries(_ref.roles.map(r => [r.id, r.name_he]));
  _ref.roleGrp = Object.fromEntries(_ref.roles.map(r => [r.id, r.grp]));
  _ref.regionName = Object.fromEntries(_ref.regions.map(r => [r.id, r.name_he]));
  return _ref;
}
const grpOf = (roles, R) => {
  const g = new Set((roles || []).map(r => R.roleGrp[r]));
  return g.has('talent') && g.has('pro') ? 'both' : g.has('pro') ? 'pro' : 'talent';
};

// dynamic attribute field (from the attributes sheet)
function attrField(d, value, opts = {}) {
  const id = 'at_' + d.id, req = d.required && !opts.optional ? ' required' : '';
  const label = `<label for="${id}">${esc(d.name_he)}${d.unit ? ` <small>(${esc(d.unit)})</small>` : ''}${d.required ? '' : ' <small>(רשות)</small>'}</label>`;
  const hint = (d.hint ? `<small class="hint">${esc(d.hint)}</small>` : '') + (!d.is_public ? '<small class="hint">🔒 פרטי: משמש להתאמה בלבד, לא מוצג לאף אחד</small>' : '');
  const k = d.kind;
  let options = d.options || [];
  if (d.options_by_group) options = d.options_by_group[opts.group === 'pro' ? 'pro' : 'talent'] || [];
  if (/מרובה/.test(k) && options.length) {
    const vals = Array.isArray(value) ? value : [];
    return `<fieldset class="fld" data-attr="${d.id}" data-kind="multi"><legend>${esc(d.name_he)}${d.required ? '' : ' <small>(רשות)</small>'}</legend>${hint}<div class="chips">` +
      options.map((o, i) => `<label class="chip"><input type="checkbox" value="${esc(o)}"${vals.includes(o) ? ' checked' : ''}><span>${esc(o)}</span></label>`).join('') +
      `</div></fieldset>`;
  }
  if (options.length && opts.chips) {
    return `<fieldset class="fld" data-attr="${d.id}" data-kind="one"><legend>${esc(d.name_he)}${d.unit ? ` <small>(${esc(d.unit)})</small>` : ''}</legend>${hint}<div class="chips">` +
      options.map(o => `<label class="chip"><input type="radio" name="r_${d.id}" value="${esc(o)}"${value === o ? ' checked' : ''}><span>${esc(o)}</span></label>`).join('') + `</div></fieldset>`;
  }
  if (options.length) {
    return `<div class="fld" data-attr="${d.id}" data-kind="one">${label}${hint}<select id="${id}"${req}><option value="">בחירה</option>` +
      options.map(o => `<option${value === o ? ' selected' : ''}>${esc(o)}</option>`).join('') + `</select></div>`;
  }
  if (k === 'מספר') {
    const m = (d.options_text || '').match(/(\d+)\s*[–-]\s*(\d+)/);
    const inp = `<input id="${id}" type="number" inputmode="numeric"${m ? ` min="${m[1]}" max="${m[2]}"` : ''} value="${esc(value ?? '')}"${opts.start ? ` placeholder="${esc(opts.start)}"` : ''}${req}>`;
    if (opts.stepper) return `<div class="fld" data-attr="${d.id}" data-kind="num">${label}${hint}<div class="stepper"><button type="button" data-step="-1" aria-label="פחות">−</button>${inp}<button type="button" data-step="1" aria-label="יותר">+</button></div></div>`;
    return `<div class="fld" data-attr="${d.id}" data-kind="num">${label}${hint}${inp}</div>`;
  }
  if (k === 'טווח') {
    const v = Array.isArray(value) ? value : ['', ''];
    return `<div class="fld" data-attr="${d.id}" data-kind="range">${label}${hint}<div class="range"><input aria-label="${esc(d.name_he)} מ-" type="number" inputmode="numeric" value="${esc(v[0])}" placeholder="מ-"><span>עד</span><input aria-label="${esc(d.name_he)} עד" type="number" inputmode="numeric" value="${esc(v[1])}" placeholder="עד"></div></div>`;
  }
  return `<div class="fld" data-attr="${d.id}" data-kind="text">${label}${hint}<input id="${id}" type="text" value="${esc(value ?? '')}"${req}></div>`;
}
function readAttrs(root) {
  const out = {};
  $$('[data-attr]', root).forEach(el => {
    const k = el.dataset.attr, kind = el.dataset.kind;
    let v;
    if (kind === 'multi') v = $$('input:checked', el).map(i => i.value);
    else if (kind === 'range') { const [a, b] = $$('input', el).map(i => i.value); v = a || b ? [Number(a) || null, Number(b) || null] : null; }
    else if (kind === 'num') v = $('input', el).value ? Number($('input', el).value) : null;
    else if (kind === 'one' && $('input[type=radio]', el)) v = $('input[type=radio]:checked', el)?.value || null;
    else v = ($('select,input', el).value || '').trim() || null;
    if (v !== null && !(Array.isArray(v) && !v.length)) out[k] = v;
  });
  return out;
}
function fmtAttr(d, v) {
  if (Array.isArray(v)) return d.kind === 'טווח' ? `${v[0] ?? ''}–${v[1] ?? ''}` : v.join(' · ');
  return `${v}${d.unit && typeof v === 'number' ? ' ' + d.unit : ''}`;
}

// signed URL for private media (valid 1 hour); null if not allowed
async function mediaUrl(path) {
  if (!path) return null;
  const { data } = await sb.storage.from('media').createSignedUrl(path, 3600);
  return data?.signedUrl || null;
}

// bottom tab bar on phones (Today, Directory, Jobs, Me)
function paintTabs() {
  if (document.querySelector('.tabbar') || !document.getElementById('hdr')) return;
  const P = location.pathname.replace(/\.html$/, '').replace(/\/$/, '') || '/';
  const ic = {
    home: '<path d="M3 11l9-7 9 7v9a1 1 0 01-1 1h-5v-6H9v6H4a1 1 0 01-1-1z"/>',
    search: '<circle cx="11" cy="11" r="7"/><path d="M20 20l-3.5-3.5"/>',
    brief: '<rect x="3" y="7" width="18" height="13" rx="2"/><path d="M9 7V5a2 2 0 012-2h2a2 2 0 012 2v2"/>',
    user: '<circle cx="12" cy="8" r="4"/><path d="M4 21a8 8 0 0116 0"/>',
  };
  const items = [['/', 'home', 'היום'], ['/directory', 'search', 'מאגר', ['/card', '/saved']], ['/jobs', 'brief', 'משרות', ['/job', '/post-job']], ['/me', 'user', 'אני', ['/login', '/join', '/handshake']]];
  const nav = document.createElement('nav');
  nav.className = 'tabbar'; nav.setAttribute('aria-label', 'ניווט ראשי בנייד');
  nav.innerHTML = items.map(([h, i, l, also]) => `<a href="${h}"${P === h || (also || []).includes(P) ? ' aria-current="page"' : ''}><svg viewBox="0 0 24 24" aria-hidden="true">${ic[i]}</svg>${l}</a>`).join('');
  document.body.append(nav); document.body.classList.add('has-tabs');
}
document.addEventListener('DOMContentLoaded', () => { paintTabs(); paintHeader().catch(() => {}); });

// steppers for number fields
document.addEventListener('click', e => {
  const b = e.target.closest('.stepper [data-step]'); if (!b) return;
  const i = b.parentElement.querySelector('input'), step = +b.dataset.step;
  const v = i.value === '' && i.placeholder ? Number(i.placeholder) : (Number(i.value) || Number(i.min) || 0) + step;
  i.value = Math.min(Number(i.max) || 1e9, Math.max(Number(i.min) || 0, v)); i.dispatchEvent(new Event('input', { bubbles: true }));
});
// city -> region (suggestion only; the user can change it)
const CITY_REGION = (() => {
  const m = {
    center: 'תל אביב,תל אביב-יפו,תל אביב יפו,רמת גן,גבעתיים,בני ברק,חולון,בת ים,פתח תקווה,ראש העין,אור יהודה,יהוד,יהוד-מונוסון,קריית אונו,גבעת שמואל,ראשון לציון,אלעד,שוהם,אזור,גני תקווה,סביון',
    sharon: 'הרצליה,רעננה,כפר סבא,הוד השרון,נתניה,רמת השרון,כוכב יאיר,צור יגאל,כפר יונה,טייבה,טירה,קלנסווה,אבן יהודה,קדימה,צורן,קדימה-צורן,אור עקיבא,חדרה,פרדס חנה,פרדס חנה-כרכור,זכרון יעקב,בנימינה',
    shfela: 'רחובות,נס ציונה,יבנה,גדרה,מזכרת בתיה,קריית עקרון,לוד,רמלה,מודיעין,מודיעין-מכבים-רעות,אשדוד,קריית מלאכי,גן יבנה,באר יעקב,בית שמש',
    jerusalem: 'ירושלים,מבשרת ציון,אבו גוש,צור הדסה',
    haifa: 'חיפה,קריית אתא,קריית ביאליק,קריית מוצקין,קריית ים,טירת כרמל,נשר,עכו,יקנעם,יקנעם עילית,עתלית,דלית אל-כרמל,עוספיא',
    north: 'נהריה,כרמיאל,נצרת,נוף הגליל,עפולה,בית שאן,טבריה,צפת,קריית שמונה,מגדל העמק,שפרעם,סחנין,מעלות-תרשיחא,ראש פינה,יקנעם,אום אל-פחם',
    golan: 'קצרין,מג\'דל שמס,מסעדה,בוקעאתא',
    south: 'באר שבע,אשקלון,שדרות,נתיבות,אופקים,דימונה,ערד,ירוחם,מצפה רמון,רהט,קריית גת,עומר,להבים,מיתר',
    eilat: 'אילת',
    judea_samaria: 'אריאל,מעלה אדומים,מודיעין עילית,ביתר עילית,אפרת,קרני שומרון,אלקנה,קדומים,גבעת זאב,אורנית,קריית ארבע,בית אל,עמנואל'
  };
  const out = {};
  for (const [r, list] of Object.entries(m)) list.split(',').forEach(c => (out[c.trim().replace(/\s+/g, ' ')] = r));
  return out;
})();
const regionForCity = c => CITY_REGION[(c || '').trim().replace(/\s+/g, ' ').replace(/[״"]/g, '')] || null;

// licenses: one document covers all the codes of the same group (e.g. one driving licence for B and A2)
const LIC_DOC = { driving: 'רישיון נהיגה', boat: 'תעודת משיט', drone: 'היתר מטיס כטב"מ', pilot: 'רישיון טיס', dive: 'הסמכת צלילה' };
const VDOC = { id: ['צילום תעודת זהות', 'הצד עם התמונה, כל הפרטים קריאים'], selfie: ['סלפי עם התעודה', 'הפנים והתעודה באותה תמונה'], order: ['מסמך אפוטרופסות', 'צו או מסמך שמראה שאת/ה האפוטרופוס/ית'], other: ['מסמך נוסף', 'לפי מה שכתוב בהודעה'] };
const LIC_ST = { pending: 'ממתין לאישור', approved: 'מאושר', rejected: 'לא אושר', more_info: 'צריך מסמך ברור יותר' };
const daysTo = d => d ? Math.ceil((new Date(d + 'T23:59:59') - new Date()) / 864e5) : null;
function licState(l) {
  if (l.status === 'approved' && daysTo(l.expires_on) < 0) return ['פג תוקף · הוסר מהכרטיס', 'exp'];
  if (l.status === 'approved' && daysTo(l.expires_on) <= 30) return [`יפוג בעוד ${daysTo(l.expires_on)} ימים`, 'soon'];
  return [LIC_ST[l.status] || l.status, l.status];
}
// read dates and class codes from a PDF in the browser only; nothing is sent anywhere
async function readLicensePdf(file) {
  try {
    const pdfjs = await import('https://cdn.jsdelivr.net/npm/pdfjs-dist@4.10.38/build/pdf.min.mjs');
    pdfjs.GlobalWorkerOptions.workerSrc = 'https://cdn.jsdelivr.net/npm/pdfjs-dist@4.10.38/build/pdf.worker.min.mjs';
    const doc = await pdfjs.getDocument({ data: await file.arrayBuffer() }).promise;
    let text = '';
    for (let i = 1; i <= Math.min(doc.numPages, 3); i++) text += ' ' + (await (await doc.getPage(i)).getTextContent()).items.map(x => x.str).join(' ');
    const dates = [...text.matchAll(/(\d{1,2})[./](\d{1,2})[./](\d{4})/g)].map(m => `${m[3]}-${m[2].padStart(2, '0')}-${m[1].padStart(2, '0')}`).filter(d => !isNaN(new Date(d)));
    const future = dates.filter(d => daysTo(d) > 0).sort();
    const codes = new Set([...text.toUpperCase().matchAll(/(?<![A-Z0-9+])(C\+E|A2|A1|C1|D1|D2|D3|A|B|C|D)(?![A-Z0-9+])/g)].map(m => m[1] === 'C+E' ? 'CE' : m[1]));
    return { expires: future.length ? future[future.length - 1] : null, codes: [...codes] };
  } catch (e) { return { expires: null, codes: [] }; }
}

// license picker + documents, used in the join wizard and in "my area"
function licenseEditor(root, R, uid, mine, opts = {}) {
  const S = { sel: new Set(opts.sel || mine.filter(l => l.status !== 'rejected').map(l => l.code)), files: {}, exp: {}, found: {} };
  const byCode = Object.fromEntries(mine.map(l => [l.code, l]));
  const groupOf = c => (R.lic.find(l => l.code === c) || {}).doc_group;
  const grps = [...new Set(R.lic.map(l => l.grp))];
  const paint = () => {
    const docs = [...new Set([...S.sel].map(groupOf))].filter(Boolean);
    root.innerHTML = `<p class="jn-tip" style="background:var(--teal-12)">לכל רישיון מעלים מסמך ותאריך תפוגה. הרישיון מופיע בכרטיס רק אחרי שהצוות אישר אותו, והמסמך נמחק אחרי האישור. ברישיון נהיגה הכי קל להוריד "עותק רישיון נהיגה" מהאזור האישי באתר משרד התחבורה: האתר ינסה לקרוא ממנו את הדרגות ואת התוקף, בתוך הדפדפן שלך בלבד.</p>
      ${grps.map(g => `<fieldset class="fld"><legend style="color:#6b6a6a;font-size:15px">${esc(g)}</legend><div class="chips">${R.lic.filter(l => l.grp === g).map(l => `<label class="chip lic-chip"><input type="checkbox" name="lic" value="${l.code}"${S.sel.has(l.code) ? ' checked' : ''}><span><b>${esc(l.name_he)}</b>&nbsp;<small>${esc(l.descr)}</small></span></label>`).join('')}</div></fieldset>`).join('')}
      ${docs.length ? `<div class="lic-rows"><strong>המסמכים שלך</strong>${docs.map(g => {
        const codes = [...S.sel].filter(c => groupOf(c) === g), ex = codes.map(c => byCode[c]).filter(Boolean);
        const st = ex.length ? licState(ex[0]) : ['חסר מסמך', 'missing'];
        const expVal = S.exp[g] || (ex[0] && ex[0].expires_on) || '';
        return `<div class="lic-row" data-g="${g}"><div><strong>${LIC_DOC[g]}</strong><small>${codes.map(c => esc(R.licName[c])).join(', ')}</small></div>
          <label class="lic-file${S.files[g] ? ' has' : ''}"><input type="file" accept="application/pdf,image/jpeg,image/png" data-file="${g}"><span>${S.files[g] ? '✓ ' + esc(S.files[g].name.slice(0, 22)) : ex.length ? '↑ החלפת מסמך' : '↑ העלאת מסמך'}</span></label>
          <label class="lic-exp">תוקף עד<input type="date" data-exp="${g}" value="${esc(expVal)}" min="${new Date().toLocaleDateString('en-CA')}"></label>
          <span class="lic-st" data-s="${S.files[g] ? 'new' : st[1]}">${S.files[g] ? 'יישלח לאישור' : st[0]}</span>
          ${S.found[g] ? `<small class="lic-found">${esc(S.found[g])}</small>` : ''}${ex[0]?.note ? `<small class="lic-found">הערת הצוות: ${esc(ex[0].note)}</small>` : ''}</div>`;
      }).join('')}
      <label class="check lic-decl"><input type="checkbox" data-decl${S.decl ? ' checked' : ''}> אני מצהיר/ה שהמסמך אמיתי, שייך לי ובתוקף. אעדכן מיד אם הרישיון יישלל, יוגבל או יפוג. ידוע לי שהאחריות לנכונות הפרטים היא שלי בלבד, ושייתכן שיבקשו ממני להציג את הרישיון הפיזי.</label></div>` : ''}`;
    $('[data-decl]', root)?.addEventListener('change', e => (S.decl = e.target.checked));
    $$('input[name=lic]', root).forEach(i => i.onchange = () => { i.checked ? S.sel.add(i.value) : S.sel.delete(i.value); paint(); });
    $$('[data-exp]', root).forEach(i => i.oninput = () => (S.exp[i.dataset.exp] = i.value));
    $$('[data-file]', root).forEach(i => i.onchange = async () => {
      const g = i.dataset.file, f = i.files[0]; if (!f) return;
      if (f.size > 10 * 1024 * 1024) return toast('קובץ גדול מ-10MB.', 'err');
      S.files[g] = f; paint();
      if (f.type === 'application/pdf') {
        const r = await readLicensePdf(f), codes = r.codes.filter(c => groupOf(c) === g);
        if (r.expires && !S.exp[g]) S.exp[g] = r.expires;
        codes.forEach(c => S.sel.add(c));
        S.found[g] = r.expires || codes.length ? `זוהה מהמסמך: ${[codes.map(c => R.licName[c]).join(', '), r.expires ? 'תוקף ' + new Date(r.expires).toLocaleDateString('he-IL') : ''].filter(Boolean).join(' · ')}. בדקו שזה נכון.` : 'לא הצלחנו לקרוא את המסמך. אפשר לסמן ולמלא ידנית.';
        paint();
      }
    });
  };
  paint();
  return {
    sel: () => [...S.sel],
    dirty: () => Object.keys(S.files).length > 0 || [...S.sel].some(c => !byCode[c] || byCode[c].status === 'rejected') || mine.some(l => !S.sel.has(l.code)),
    async save() {
      const docs = [...new Set([...S.sel].map(groupOf))].filter(Boolean);
      for (const g of docs) {
        const codes = [...S.sel].filter(c => groupOf(c) === g);
        const needNew = codes.some(c => !byCode[c] || ['rejected', 'more_info'].includes(byCode[c].status));
        if (!S.files[g] && needNew) return `חסר מסמך ל${LIC_DOC[g]}. אפשר להעלות, או להוריד את הסימון.`;
        if (S.files[g] && !(S.exp[g] || (byCode[codes[0]] || {}).expires_on)) return `חסר תאריך תפוגה ל${LIC_DOC[g]}.`;
      }
      if (Object.keys(S.files).length && !S.decl) return 'צריך לסמן את ההצהרה על הרישיון לפני השליחה.';
      const gone = mine.filter(l => !S.sel.has(l.code)).map(l => l.id);
      if (gone.length) { const { error } = await sb.from('member_licenses').delete().in('id', gone); if (error) return errText(error); }
      for (const g of docs) {
        const f = S.files[g]; if (!f) continue;
        const codes = [...S.sel].filter(c => groupOf(c) === g), expires = S.exp[g] || (byCode[codes[0]] || {}).expires_on;
        const ext = (f.name.split('.').pop() || 'pdf').toLowerCase().replace(/[^a-z0-9]/g, '');
        const path = `${uid}/lic-${g}-${Date.now()}.${ext}`;
        const { error: ue } = await sb.storage.from('verification').upload(path, f, { contentType: f.type });
        if (ue) return 'העלאת המסמך נכשלה. נסו שוב.';
        const { error } = await sb.from('member_licenses').upsert(codes.map(code => ({ owner: uid, code, expires_on: expires, doc_path: path, declared_at: new Date().toISOString() })), { onConflict: 'owner,code' });
        if (error) return errText(error);
        delete S.files[g];
      }
      return null;
    },
  };
}

// report dialog (canvas S10): card, job or request
const REPORT_REASONS = {
  card: ['הכרטיס מזויף או מתחזה', 'תוכן או פנייה בעלי אופי מיני', 'בקשת כסף או תשלום על אודישן', 'ניסיון לעבור לוואטסאפ או לטלפון', 'התנהגות פוגענית, הטרדה או איום', 'חשש לפגיעה בקטין/ה', 'אחר'],
  job: ['המשרה מזויפת או מטעה', 'דורשים תשלום מהמועמדים', 'התנאים בפועל שונים מהמודעה', 'תוכן בעל אופי מיני', 'אפליה במודעה', 'חשש לפגיעה בקטין/ה', 'אחר'],
  review: ['הביקורת לא נכונה או לא הייתה עבודה כזו', 'יש בה פרטים אישיים או פרטי קשר', 'עלבון או פגיעה אישית', 'לא קשורה לעבודה', 'אחר'],
  request: ['ניסיון לעבור לוואטסאפ או לטלפון', 'תוכן בעל אופי מיני', 'בקשת כסף', 'הטרדה או איום', 'התבקשתי לעשות משהו שלא נכתב במודעה', 'חשש לפגיעה בקטין/ה', 'אחר'],
};
function openReport(type, id, label) {
  document.getElementById('dlg-report')?.remove();
  const d = document.createElement('dialog');
  d.id = 'dlg-report'; d.className = 'rpt'; d.setAttribute('aria-labelledby', 'rpt-t');
  const canBlock = type !== 'job' && type !== 'review';
  d.innerHTML = `<form method="dialog" novalidate>
    <div class="rpt-h"><h2 id="rpt-t">דיווח לצוות SetMatch</h2><span class="rpt-ctx">${esc(label || '')}</span></div>
    <p class="rpt-sub">הדיווח מגיע רק לצוות. הצד השני לא יודע מי דיווח. בודקים כל דיווח, ודיווח על חשש לפגיעה בקטין/ה מטופל קודם.</p>
    <fieldset class="rpt-r"><legend>מה קרה?</legend>${REPORT_REASONS[type].map(r => `<label><input type="radio" name="rr" value="${esc(r)}"><span>${esc(r)}</span></label>`).join('')}</fieldset>
    <div class="rpt-urgent" hidden><strong>הדיווח יסומן כדחוף ויטופל קודם</strong><span>אם יש סכנה מיידית לילד או לנער: משטרה 100. פגיעה ברשת: המוקד הלאומי להגנה על ילדים ברשת, 105.</span></div>
    <div class="fld"><label for="rpt-d">מה עוד חשוב שנדע? <small>לא חובה · מתי, איפה, מה נאמר</small></label><textarea id="rpt-d" rows="3" maxlength="2000"></textarea></div>
    ${canBlock ? '<label class="check"><input type="checkbox" id="rpt-b"> לא להציג לי יותר את המשתמש הזה, ולא לקבל ממנו פניות</label>' : ''}
    <p class="rpt-tip">בסכנה מיידית, לפני הכל: משטרה 100.</p>
    <p class="err" id="rpt-e" role="alert"></p>
    <div class="row"><button class="btn btn-dark" type="submit" id="rpt-s">שליחת הדיווח</button><button class="btn btn-line" type="button" id="rpt-c">ביטול</button></div>
  </form>`;
  document.body.appendChild(d);
  d.showModal();
  d.querySelectorAll('input[name=rr]').forEach(i => i.addEventListener('change', () => { d.querySelector('.rpt-urgent').hidden = i.value !== 'חשש לפגיעה בקטין/ה'; }));
  d.querySelector('#rpt-c').onclick = () => d.close();
  d.querySelector('form').addEventListener('submit', async e => {
    e.preventDefault();
    const reason = d.querySelector('input[name=rr]:checked')?.value, E = d.querySelector('#rpt-e');
    if (!reason) return (E.textContent = 'בחרו מה קרה.');
    d.querySelector('#rpt-s').disabled = true;
    const block = !!d.querySelector('#rpt-b')?.checked;
    const { data: no, error } = await sb.rpc('submit_report', { p_type: type, p_id: id, p_reason: reason, p_details: d.querySelector('#rpt-d').value.trim(), p_block: block });
    if (error) { d.querySelector('#rpt-s').disabled = false; return (E.textContent = errText(error)); }
    d.querySelector('form').innerHTML = `<div class="rpt-ok"><span aria-hidden="true">✓</span><h2>תודה, הדיווח התקבל</h2>
      <p>מספר דיווח: <strong>R-${String(no).padStart(4, '0')}</strong>. אפשר לעקוב אחרי המצב באזור האישי, תחת "הדיווחים שלי". הצד השני לא יקבל שום הודעה על הדיווח.${block ? ' המשתמש נחסם, ולא תראו יותר אחד את השני.' : ''}</p>
      <button class="btn btn-gold" type="button" id="rpt-x">סגירה</button></div>`;
    d.querySelector('#rpt-x').onclick = () => { d.close(); if (block) location.href = type === 'card' ? '/directory' : location.href; };
  });
}

// reviews (canvas S09 + S40)
const RV_CATS = {
  talent: [['pro', 'מקצועיות', 'הגיע/ה מוכנ/ה, הבין/ה את הבקשה'], ['time', 'עמידה בזמנים', 'הגעה, הפסקות, סיום'], ['comm', 'תקשורת', 'תשובות ברורות ומנומסות דרך האתר']],
  production: [['terms', 'עמידה בסיכום', 'מה שנכתב בלחיצת היד הוא מה שקרה'], ['vibe', 'יחס ואווירה', 'כבוד, הפסקות, תנאים בסט'], ['comm', 'תקשורת', 'מידע ברור ובזמן לפני יום העבודה']],
};
const stars = n => '★'.repeat(Math.round(n)) + '☆'.repeat(5 - Math.round(n));
// opts: { hs, other, aboutTalent, title, fix: {id, ratings, again, body, tip, reason} }
function openReview(o) {
  document.getElementById('dlg-review')?.remove();
  const d = document.createElement('dialog');
  d.id = 'dlg-review'; d.className = 'rpt rvw'; d.setAttribute('aria-labelledby', 'rv-t');
  const cats = RV_CATS[o.aboutTalent ? 'talent' : 'production'], f = o.fix || {}, val = { ...(f.ratings || {}) };
  let again = f.again ?? null;
  d.innerHTML = `<form method="dialog" novalidate>
    <span class="rv-kick">לחיצת יד שהושלמה${o.title ? ' · ' + esc(o.title) : ''}</span>
    <h2 id="rv-t">${o.fix ? 'תיקון הביקורת' : `איך היה לעבוד עם ${esc(o.other)}?`}</h2>
    ${o.fix ? `<p class="hs-note" style="margin:0"><b>הצוות ביקש:</b> ${esc(f.reason || '')}. אפשר לתקן פעם אחת.</p>` : '<p class="rpt-sub">אף צד לא רואה את הביקורת של השני לפני שכתב את שלו. שתי הביקורות מתפרסמות יחד אחרי ששניכם כותבים, או אחרי 14 יום. כל ביקורת נבדקת לפני פרסום.</p>'}
    <div class="rv-cats">${cats.map(([k, l, h]) => `<div class="rv-cat"><span><b>${l}</b><small>${h}</small></span><div class="rv-stars" role="radiogroup" aria-label="${l}" dir="ltr" data-k="${k}">${[1, 2, 3, 4, 5].map(n => `<button type="button" role="radio" aria-label="${n} מתוך 5" aria-checked="${val[k] === n}" data-n="${n}">★</button>`).join('')}</div></div>`).join('')}</div>
    <div class="rv-again"><b>${o.aboutTalent ? `היית עובד/ת עם ${esc(o.other)} שוב?` : 'היית עובד/ת איתם שוב?'}</b><div role="radiogroup" aria-label="היית עובד/ת שוב"><button type="button" role="radio" data-a="1" aria-checked="${again === true}">כן</button><button type="button" role="radio" data-a="0" aria-checked="${again === false}">לא</button></div></div>
    <div class="fld"><label for="rv-b">מה כדאי שאחרים ידעו? <small>מתפרסם בכרטיס · עובדות מהעבודה, בלי עלבונות · טלפון, מייל וקישורים ייחסמו</small></label><textarea id="rv-b" rows="3" maxlength="1000">${esc(f.body || '')}</textarea></div>
    <div class="fld rv-tip"><label for="rv-p">🔒 טיפ אישי ל${esc(o.other)} <small>לא חובה · רק ${esc(o.other)} רואה · משהו שיעזור בעבודה הבאה</small></label><textarea id="rv-p" rows="2" maxlength="400">${esc(f.tip || '')}</textarea></div>
    <p class="err" id="rv-e" role="alert"></p>
    <div class="row"><button class="btn btn-gold" type="submit" id="rv-s" style="flex:1">שליחה לבדיקה</button><button class="btn btn-line" type="button" id="rv-c">אחר כך</button></div>
    <p class="hint">אחרי הפרסום אי אפשר לערוך. ל${esc(o.other)} תהיה אפשרות לכתוב תגובה אחת, קצרה וגלויה.</p>
  </form>`;
  document.body.appendChild(d); d.showModal();
  const paint = () => {
    d.querySelectorAll('.rv-stars').forEach(g => g.querySelectorAll('button').forEach(b => { const n = +b.dataset.n; b.setAttribute('aria-checked', val[g.dataset.k] === n); b.classList.toggle('on', n <= (val[g.dataset.k] || 0)); }));
    d.querySelectorAll('[data-a]').forEach(b => b.setAttribute('aria-checked', again === (b.dataset.a === '1')));
  };
  d.querySelectorAll('.rv-stars button').forEach(b => b.onclick = () => { val[b.parentElement.dataset.k] = +b.dataset.n; paint(); });
  d.querySelectorAll('[data-a]').forEach(b => b.onclick = () => { again = b.dataset.a === '1'; paint(); });
  paint();
  d.querySelector('#rv-c').onclick = () => d.close();
  d.querySelector('form').addEventListener('submit', async e => {
    e.preventDefault();
    const E = d.querySelector('#rv-e'), body = d.querySelector('#rv-b').value.trim(), tip = d.querySelector('#rv-p').value.trim();
    if (cats.some(([k]) => !val[k])) return (E.textContent = 'דרגו את כל שלוש השאלות.');
    if (again === null) return (E.textContent = 'ענו אם הייתם עובדים שוב.');
    if (body.length < 10) return (E.textContent = 'כתבו לפחות משפט קצר (10 תווים).');
    d.querySelector('#rv-s').disabled = true;
    const args = { p_ratings: val, p_again: again, p_body: body, p_tip: tip };
    const { error } = o.fix ? await sb.rpc('fix_review', { p_id: f.id, ...args }) : await sb.rpc('submit_review', { p_hs: o.hs, ...args });
    if (error) { d.querySelector('#rv-s').disabled = false; return (E.textContent = errText(error)); }
    d.querySelector('form').innerHTML = `<div class="rpt-ok"><span aria-hidden="true">✓</span><h2>תודה, הביקורת נשלחה לבדיקה</h2>
      <p>היא תתפרסם יחד עם הביקורת של ${esc(o.other)}, או בעוד 14 יום אם ${esc(o.other)} לא יכתוב/תכתוב. עד אז אף אחד לא רואה אותה, גם לא ${esc(o.other)}.</p>
      <button class="btn btn-gold" type="button" id="rv-x">סגירה</button></div>`;
    d.querySelector('#rv-x').onclick = () => { d.close(); location.reload(); };
  });
}
// the reviews section of a card
async function paintCardReviews(root, owner, own) {
  const { data: r } = await sb.rpc('card_reviews', { p_owner: owner });
  if (!r || r.hidden) { root.innerHTML = ''; return; }
  const cats = RV_CATS[r.about_talent === false ? 'production' : 'talent'];
  const all = Object.values(r.avg || {}), mean = all.length ? all.reduce((a, b) => a + +b, 0) / all.length : 0;
  root.innerHTML = `<section class="panel rv-sec" aria-labelledby="rvh"><div class="rv-head"><div><h2 id="rvh">ביקורות</h2><p class="sub">רק מי שעבד/ה דרך לחיצת יד ב-SetMatch יכול/ה לכתוב.</p></div>
    ${r.count ? `<div class="rv-score"><b><span>★</span> ${mean.toFixed(1)}</b><small>${r.count} ביקורות · ${r.again_yes} מתוך ${r.count} יעבדו שוב</small></div>` : ''}</div>
    ${r.count ? `<div class="rv-avg">${cats.map(([k, l]) => r.avg?.[k] != null ? `<div><small>${l}</small><b>${(+r.avg[k]).toFixed(1)}</b></div>` : '').join('')}</div>
    ${r.items.map(i => { const v = Object.values(i.ratings || {}), m = v.reduce((a, b) => a + b, 0) / (v.length || 1);
      return `<article class="rv-item"><div class="rv-row"><b>${esc(i.who)}</b><span class="rv-st" aria-label="${m.toFixed(1)} מתוך 5">${stars(m)}</span></div>
      <small class="muted">${esc(i.job || '')} · ${new Date(i.at).toLocaleDateString('he-IL', { month: 'long', year: 'numeric' })}${i.again ? ' · יעבדו שוב' : ''}</small>
      <p>${esc(i.body)}</p>${i.reply ? `<div class="rv-reply"><b>תגובה:</b> ${esc(i.reply)}</div>` : ''}
      ${own ? '' : `<button type="button" class="rv-rep" data-rv="${i.id}">דיווח על הביקורת</button>`}</article>`; }).join('')}`
    : `<p class="empty">${own ? 'עוד אין ביקורות. ביקורת נכתבת אחרי עבודה שנסגרה בלחיצת יד.' : 'עוד אין ביקורות.'}</p>`}</section>`;
  root.querySelectorAll('[data-rv]').forEach(b => b.onclick = () => openReport('review', b.dataset.rv, 'ביקורת'));
}


// app from the browser (canvas S43): service worker, and the "SetMatch on the home screen" offer
if ('serviceWorker' in navigator) window.addEventListener('load', () => navigator.serviceWorker.register('/sw.js').catch(() => {}));
let _installEvt = null;
window.addEventListener('beforeinstallprompt', e => { e.preventDefault(); _installEvt = e; });
const isIOS = () => /iphone|ipad|ipod/i.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
const isPhone = () => matchMedia('(max-width: 820px)').matches && matchMedia('(pointer: coarse)').matches;
function lsGet(k) { try { return localStorage.getItem(k); } catch { return null; } }
function lsSet(k, v) { try { localStorage.setItem(k, v); } catch {} }
function installBox(onClose) {
  const d = document.createElement('div');
  d.className = 'inst'; d.setAttribute('role', 'dialog'); d.setAttribute('aria-labelledby', 'inst-t');
  const ios = isIOS() && !_installEvt;
  d.innerHTML = `<div class="inst-h"><span class="inst-ic" aria-hidden="true"><svg><use href="#mark"/></svg></span><div><b id="inst-t">SetMatch במסך הבית</b><small>פתיחה בלחיצה, במסך מלא, בלי לחפש את האתר.</small></div></div>
    ${ios ? '<ol class="inst-ol"><li>לוחצים על כפתור השיתוף <b>⬆︎</b> בתחתית הדפדפן</li><li>בוחרים "הוספה למסך הבית"</li><li>לוחצים "הוסף"</li></ol><button class="btn btn-line" type="button" data-x="ok" style="width:100%">הבנתי</button>'
      : '<div class="row" style="margin-top:10px"><button class="btn btn-gold" type="button" data-x="go" style="flex:1">התקנה</button><button class="btn btn-line" type="button" data-x="later">לא עכשיו</button></div>'}`;
  document.body.appendChild(d);
  d.querySelectorAll('[data-x]').forEach(b => b.onclick = async () => {
    if (b.dataset.x === 'go' && _installEvt) { _installEvt.prompt(); const r = await _installEvt.userChoice.catch(() => null); _installEvt = null; if (r?.outcome === 'accepted') lsSet('sm_installed', '1'); }
    if (b.dataset.x === 'later') lsSet('sm_inst_later', String(Date.now()));
    if (b.dataset.x === 'ok') lsSet('sm_inst_later', String(Date.now()));
    d.remove(); onClose && onClose();
  });
}
function openInstall() {
  if (isStandalone()) return toast('SetMatch כבר במסך הבית.');
  if (!_installEvt && !isIOS()) return toast('בתפריט הדפדפן (⋮) בוחרים "הוספה למסך הבית" או "התקנת אפליקציה".');
  if (_installEvt) {   // Android / desktop Chrome and Edge: one tap opens the browser's own install prompt
    const ev = _installEvt; _installEvt = null;
    ev.prompt(); ev.userChoice.then(r => { if (r && r.outcome === 'accepted') { lsSet('sm_installed', '1'); $$('.nav-inst').forEach(x => x.remove()); } }).catch(() => {});
    return;
  }
  document.querySelector('.inst')?.remove(); installBox();
}
window.addEventListener('appinstalled', () => lsSet('sm_installed', '1'));
(async () => {
  if (isStandalone()) { lsSet('sm_installed', '1'); return; }
  if (!isPhone() || lsGet('sm_installed')) return;
  const today = new Date().toLocaleDateString('en-CA');
  if (lsGet('sm_visit_day') !== today) { lsSet('sm_visit_day', today); lsSet('sm_visits', String(+(lsGet('sm_visits') || 0) + 1)); }
  if (+(lsGet('sm_visits') || 0) < 2) return;
  if (Date.now() - +(lsGet('sm_inst_later') || 0) < 30 * 864e5) return;
  const m = await me().catch(() => null);
  if (!m || m.acc?.verification !== 'approved' || m.enf?.closure || m.enf?.level === 'removed') return;
  setTimeout(() => { if (!document.querySelector('dialog[open]') && (_installEvt || isIOS())) installBox(); }, 2500);
})();


// saved lists (private to the member): save a card into one or more lists, per production
const SAVED = { ids: null, lists: null };
async function loadSaved(force) {
  if (SAVED.lists && !force) return SAVED;
  const { data } = await sb.from('saved_lists').select('id,name,updated_at,saved_items(card_id)').order('updated_at', { ascending: false });
  SAVED.lists = (data || []).map(l => ({ id: l.id, name: l.name, cards: (l.saved_items || []).map(i => i.card_id) }));
  SAVED.ids = new Set(SAVED.lists.flatMap(l => l.cards));
  return SAVED;
}
const saveBtn = (id, label) => `<button type="button" class="sv${SAVED.ids && SAVED.ids.has(id) ? ' on' : ''}" data-save="${id}" data-name="${esc(label || '')}" aria-pressed="${!!(SAVED.ids && SAVED.ids.has(id))}" aria-label="שמירה לרשימה: ${esc(label || '')}" title="שמירה לרשימה"><span aria-hidden="true">${SAVED.ids && SAVED.ids.has(id) ? '★' : '☆'}</span></button>`;
function paintSaveBtns(root = document) {
  root.querySelectorAll('[data-save]').forEach(b => {
    const on = SAVED.ids.has(b.dataset.save);
    b.classList.toggle('on', on); b.setAttribute('aria-pressed', on);
    const ic = b.querySelector('span'); if (ic) ic.textContent = on ? '★' : '☆';
    const t = b.querySelector('b'); if (t) t.textContent = on ? 'שמור ברשימה' : 'שמירה לרשימה';
  });
}
function bindSaveBtns(root = document, after) {
  root.addEventListener('click', e => {
    const b = e.target.closest('[data-save]'); if (!b) return;
    e.preventDefault(); e.stopPropagation();
    openSave(b.dataset.save, b.dataset.name, () => { paintSaveBtns(); after && after(); });
  });
}
async function openSave(cardId, label, onChange) {
  await loadSaved();
  document.getElementById('dlg-save')?.remove();
  const d = document.createElement('dialog');
  d.id = 'dlg-save'; d.className = 'rpt svd'; d.setAttribute('aria-labelledby', 'sv-t');
  const paint = () => {
    const L = SAVED.lists;
    d.querySelector('#sv-l').innerHTML = L.length ? L.map(l => `<label class="sv-row"><input type="checkbox" data-l="${l.id}"${l.cards.includes(cardId) ? ' checked' : ''}><span>${esc(l.name)}</span><small>${l.cards.length}</small></label>`).join('')
      : '<p class="hint" style="margin:0">עוד אין לך רשימות. אפשר לפתוח רשימה ראשונה כאן למטה.</p>';
  };
  d.innerHTML = `<form method="dialog" novalidate>
    <div class="rpt-h"><h2 id="sv-t">שמירה לרשימה</h2><span class="rpt-ctx">${esc(label || '')}</span></div>
    <p class="rpt-sub">הרשימות פרטיות לך בלבד. המועמד/ת לא יודע/ת ששמרת.</p>
    <div id="sv-l" class="sv-list"></div>
    <div class="sv-new"><label for="sv-n" class="sr">שם לרשימה חדשה</label><input id="sv-n" maxlength="60" placeholder="רשימה חדשה, למשל: פרסומת קפה, מרץ"><button class="btn btn-line btn-sm" type="button" id="sv-a">+ פתיחה ושמירה</button></div>
    <p class="err" id="sv-e" role="alert"></p>
    <div class="row"><button class="btn btn-gold" type="button" id="sv-x">סיום</button><a class="btn btn-line btn-sm" href="/saved">לכל הרשימות</a></div>
  </form>`;
  document.body.appendChild(d); paint(); d.showModal();
  const E = d.querySelector('#sv-e');
  d.querySelector('#sv-l').addEventListener('change', async e => {
    const i = e.target; if (!i.dataset.l) return;
    const l = SAVED.lists.find(x => x.id === i.dataset.l); E.textContent = ''; i.disabled = true;
    const q = i.checked ? sb.from('saved_items').insert({ list_id: l.id, card_id: cardId }) : sb.from('saved_items').delete().eq('list_id', l.id).eq('card_id', cardId);
    const { error } = await q; i.disabled = false;
    if (error) { i.checked = !i.checked; return (E.textContent = errText(error)); }
    l.cards = i.checked ? [...l.cards, cardId] : l.cards.filter(c => c !== cardId);
    SAVED.ids = new Set(SAVED.lists.flatMap(x => x.cards)); paint(); onChange && onChange();
  });
  const add = async () => {
    const n = d.querySelector('#sv-n'), name = n.value.trim(); E.textContent = '';
    if (!name) { n.focus(); return (E.textContent = 'כתבו שם לרשימה.'); }
    const { data, error } = await sb.from('saved_lists').insert({ name }).select('id,name').single();
    if (error) return (E.textContent = errText(error));
    const { error: e2 } = await sb.from('saved_items').insert({ list_id: data.id, card_id: cardId });
    SAVED.lists.unshift({ id: data.id, name: data.name, cards: e2 ? [] : [cardId] });
    SAVED.ids = new Set(SAVED.lists.flatMap(x => x.cards)); n.value = ''; paint(); onChange && onChange();
    if (e2) E.textContent = errText(e2);
  };
  d.querySelector('#sv-a').onclick = add;
  d.querySelector('#sv-n').addEventListener('keydown', e => { if (e.key === 'Enter') { e.preventDefault(); add(); } });
  d.querySelector('#sv-x').onclick = () => d.close();
  if (!SAVED.lists.length) setTimeout(() => d.querySelector('#sv-n').focus(), 50);
}
