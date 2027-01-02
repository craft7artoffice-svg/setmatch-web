// Daily: accounts deactivated for more than a year lose their visual content and licenses.
// Safe to call at any time: it only acts on accounts that are due, and it does nothing else.
import { createClient } from 'jsr:@supabase/supabase-js@2';

Deno.serve(async () => {
  const sb = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
  const { data, error } = await sb.rpc('purge_inactive_year');
  if (error) return new Response(JSON.stringify({ ok: false, error: error.message }), { status: 500, headers: { 'Content-Type': 'application/json' } });
  const paths: string[] = (data?.paths || []).filter((p: string) => typeof p === 'string' && p.length > 0);
  let removed = 0;
  for (let i = 0; i < paths.length; i += 100) {
    const { data: r } = await sb.storage.from('media').remove(paths.slice(i, i + 100));
    removed += r?.length || 0;
  }
  return new Response(JSON.stringify({ ok: true, accounts: data?.accounts || 0, files: removed }), { headers: { 'Content-Type': 'application/json' } });
});
