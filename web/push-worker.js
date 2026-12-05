self.addEventListener('push', event => {
  const data = event.data ? event.data.json() : {};
  event.waitUntil((async () => {
    const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    // Keep the system notification visible while MenuApp is open; the page handles its own sound.
    const focused = windows.find(client => client.focused && client.visibilityState === 'visible');
    return self.registration.showNotification(data.title || 'MenuApp', {
      body: data.body || 'Tienes una actualización.',
      icon: data.icon || '/icons/Icon-192.png',
      badge: '/icons/Icon-192.png',
      tag: data.tag || 'menuapp-update',
      vibrate: focused || data.silent ? [] : (data.vibration || [180, 100, 180]),
      silent: Boolean(focused || data.silent),
      data: { url: data.url || '/' }
    });
  })());
});
self.addEventListener('notificationclick', event => {
  event.notification.close();
  const target = new URL(event.notification.data.url || '/', self.location.origin).href;
  event.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(windows => {
    for (const client of windows) {
      if (client.url.startsWith(self.location.origin) && 'focus' in client) {
        return client.navigate(target).then(() => client.focus());
      }
    }
    return self.clients.openWindow(target);
  }));
});
