'use strict';
// No fetch interception or chat caching. Tapping a notification never approves an operation.
self.addEventListener('push', event => {
  let data;
  try { data = event.data?.json(); } catch {}
  event.waitUntil(self.registration.showNotification('ChatGPT Remote', {
    body: data?.body || '有新状态，请打开查看', icon: '/icon.png'
  }));
});
self.addEventListener('notificationclick', event => {
  event.notification.close();
  event.waitUntil((async () => {
    const views = await clients.matchAll({ type: 'window', includeUncontrolled: true });
    const existing = views.find(view => new URL(view.url).origin === self.location.origin);
    if (existing) return existing.focus();
    return clients.openWindow('/');
  })());
});
