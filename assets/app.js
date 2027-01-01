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
  TEXT_HAS_CONTACT_DETAILS: 'אי אפשר לשתף פרטי קשר (טלפון, מייל, קישור או שם משתמש). כל הקשר עובר דרך SetMatch.',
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
function errText(e) {
  const m = (e && (e.message || e.error_description || e)) + '';
  for (const k of Object.keys(ERR)) if (m.includes(k)) return ERR[k];
  if (m.includes('Invalid login credentials')) return 'המייל או הסיסמה לא נכונים.';
  if (m.includes('Email not confirmed')) return 'צריך לאשר את המייל קודם. חפשו אצלכם מייל מ-SetMatch.';
  if (m.includes('User already registered')) return 'המייל כבר רשום. אפשר להתחבר.';
  if (m.includes('Password should be')) return 'הסיסמה קצרה מדי: לפחות 8 תווים.';
  if (m.includes('rate limit') || m.includes('security purposes')) return 'נשלחו יותר מדי קישורים. נסו שוב בעוד כמה דקות.';
  return 'משהו השתבש. נסו שוב.';
}

function toast(msg, kind = 'ok') {
  let t = $('#toast');
  if (!t) { t = document.createElement('div'); t.id = 'toast'; t.setAttribute('role', 'status'); document.body.append(t); }
  t.textContent = msg; t.className = 'toast ' + kind; t.hidden = false;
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
    sb.from('accounts').select('id,account_type,is_minor,verification').eq('id', uid).maybeSingle(),
    sb.rpc('is_admin'),
    sb.rpc('my_enforcement'),
  ]);
  return (_me = { uid, email: session.user.email, acc, admin: !!adm, enf: enf || { level: 'ok' } });
}
async function requireLogin() {
  const m = await me();
  if (!m) { location.href = '/login?next=' + encodeURIComponent(location.pathname + location.search); throw new Error('redirect'); }
  if (m.enf?.level === 'removed' && location.pathname !== '/removed') { location.href = '/removed'; throw new Error('redirect'); }
  return m;
}

// header: swap login/join for "my area" and logout when signed in
async function paintHeader() {
  const m = await me();
  const acts = $$('.hdr .acts');
  if (!m) return;
  acts.forEach(a => {
    a.innerHTML = (m.admin ? '<a class="btn btn-line" href="/admin">ניהול</a>' : '') +
      '<a class="btn btn-gold" href="/me">האזור שלי</a><button class="btn btn-line" id="logout" type="button">יציאה</button>';
  });
  $('#logout')?.addEventListener('click', async () => { await sb.auth.signOut(); location.href = '/'; });
  if (m.enf?.level === 'removed' && !m.admin) {
    const bar = document.createElement('div');
    bar.className = 'pendingbar';
    bar.innerHTML = '<div class="wrap">החשבון הוסר מהאתר. <a href="/removed">לפרטים ולבקשת חזרה</a></div>';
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
    bar.className = 'pendingbar';
    bar.innerHTML = '<div class="wrap">' + ({
      unverified: 'ההרשמה לא הושלמה. <a href="/join">להמשך ההרשמה</a>',
      submitted: 'החשבון ממתין לאישור. בינתיים אפשר לצפות במאגר ובלוח הדרושים.',
      more_info: 'ביקשנו מסמך נוסף. <a href="/join">לפרטים</a>',
      rejected: 'ההרשמה לא אושרה. <a href="/join">לפרטים</a>',
    }[m.acc.verification] || '') + '</div>';
    $('.hdr').after(bar);
  }
}

// reference data (cached)
let _ref = null;
async function ref() {
  if (_ref) return _ref;
  const [roles, regions, attrs] = await Promise.all([
    sb.from('roles').select('*').eq('active', true).order('sort'),
    sb.from('regions').select('*').order('sort'),
    sb.from('attribute_defs').select('*').eq('active', true).order('sort'),
  ]);
  _ref = { roles: roles.data || [], regions: regions.data || [], attrs: attrs.data || [] };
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

document.addEventListener('DOMContentLoaded', () => { paintHeader().catch(() => {}); });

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
