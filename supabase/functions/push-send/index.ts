// Sends queued web-push notifications (public.push_outbox). Called by push_enqueue through pg_net.
// It takes no input, so calling it from anywhere only delivers what is already queued.
import { createClient } from 'jsr:@supabase/supabase-js@2';
import webpush from 'npm:web-push@3.6.7';

const VAPID_PUBLIC = 'BH04eKsieylbPK7AtM2AgZ3j9-X9Mj4Y5b5qnkpDtxihfEadozp6xUxI01s8Hb_SYg05j9ObI33vBBNj5rUF4ro';
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { 'Content-Type': 'application/json' } });

Deno.serve(async () => {
  const sb = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
  const { data: priv } = await sb.rpc('push_vapid_key');   // private key lives in Supabase Vault
  if (!priv) return json({ ok: false, error: 'VAPID key missing' }, 500);
  webpush.setVapidDetails('mailto:craft7art.office@gmail.com', VAPID_PUBLIC, priv);
  const { data: rows, error } = await sb.rpc('push_take', { p_limit: 100 });
  if (error) return json({ ok: false, error: error.message }, 500);
  const ok: string[] = [], gone: string[] = [];
  let sent = 0;
  for (const r of rows || []) {
    const payload = JSON.stringify({ title: r.title, body: r.body, url: r.url, tag: 'sm-' + r.id, badge: typeof r.badge === 'number' ? r.badge : undefined });
    for (const s of r.subs || []) {
      try {
        await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, payload, { TTL: 86400, urgency: 'normal' });
        ok.push(s.endpoint); sent++;
      } catch (e) {
        const code = (e as { statusCode?: number }).statusCode;
        if (code === 404 || code === 410) gone.push(s.endpoint);
      }
    }
  }
  if (ok.length || gone.length) await sb.rpc('push_result', { p_ok: ok, p_gone: gone });
  return json({ ok: true, rows: (rows || []).length, sent, gone: gone.length });
});
