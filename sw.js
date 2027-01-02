// SetMatch service worker: makes the site installable. No caching of personal pages; everything comes from the network.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));
self.addEventListener('fetch', e => {
  if (e.request.mode !== 'navigate') return;
  e.respondWith(fetch(e.request).catch(() => new Response(
    '<!DOCTYPE html><html lang="he" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>SetMatch</title><body style="margin:0;font-family:Heebo,Arial,sans-serif;background:#2F2E2E;color:#fff;display:grid;place-items:center;min-height:100vh;text-align:center"><div><h1 style="margin:0 0 8px">אין חיבור לאינטרנט</h1><p style="margin:0;color:#B5B5B5">כשהחיבור יחזור, רעננו את הדף.</p></div>',
    { headers: { 'Content-Type': 'text/html; charset=utf-8' } })));
});

// web push: show the notification, open the right page on tap
self.addEventListener('push', e => {
  let d = {}; try { d = e.data ? e.data.json() : {}; } catch (_) { d = { title: 'SetMatch', body: e.data ? e.data.text() : '' }; }
  if (typeof d.badge === 'number' && self.navigator && 'setAppBadge' in self.navigator) { try { d.badge ? self.navigator.setAppBadge(d.badge) : self.navigator.clearAppBadge(); } catch (_) {} }
  e.waitUntil(self.registration.showNotification(d.title || 'SetMatch', {
    body: d.body || '', tag: d.tag || undefined, dir: 'rtl', lang: 'he',
    icon: '/assets/icon-192.png', badge: '/assets/icon-192.png', data: { url: d.url || '/me' }
  }));
});
self.addEventListener('notificationclick', e => {
  e.notification.close();
  const url = new URL((e.notification.data && e.notification.data.url) || '/me', self.location.origin).href;
  e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(list => {
    for (const c of list) { if (c.url.startsWith(self.location.origin)) { c.navigate(url); return c.focus(); } }
    return self.clients.openWindow(url);
  }));
});
