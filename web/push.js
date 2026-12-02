let staffAlertAudio;
window.menuAppUnlockStaffAlerts = () => {
  try {
    staffAlertAudio ??= new AudioContext();
    return staffAlertAudio.resume().then(() => true);
  } catch (_) { return Promise.resolve(false); }
};
window.menuAppPlayStaffAlert = type => {
  if (!document.hasFocus() || document.visibilityState !== 'visible') return;
  const patterns = {
    new_order: [660, 0.12, 0.08, 880, 0.16],
    order_ready_for_pickup: [740, 0.11, 0.06, 980, 0.13],
    order_unready: [440, 0.18], kitchen_help: [520, 0.12, 0.06, 390, 0.2],
    product_unavailable: [390, 0.18, 0.07, 330, 0.2], waiter_called: [880, 0.12],
    bill_requested: [590, 0.12, 0.06, 740, 0.13], payment_confirmed: [740, 0.1, 0.05, 880, 0.1, 0.05, 1040, 0.16],
    kitchen_help_acknowledged: [700, 0.1, 0.06, 820, 0.12],
    product_stockout_acknowledged: [520, 0.1, 0.06, 660, 0.12],
    bill_reopened: [500, 0.16, 0.08, 390, 0.2]
  }[type] || [660, 0.12];
  const vibrations = {
    new_order: [180, 80, 180], order_ready_for_pickup: [120, 50, 220],
    order_unready: [80, 60, 80, 60, 180], waiter_called: [100, 60, 100],
    bill_requested: [220, 80, 220], payment_confirmed: [100, 50, 100, 50, 240],
    kitchen_help: [160, 60, 160, 60, 260], product_unavailable: [280, 100, 280],
    kitchen_help_acknowledged: [120, 60, 220],
    product_stockout_acknowledged: [100, 50, 180], bill_reopened: [300, 80, 160]
  }[type] || [160, 80, 160];
  try {
    if (staffAlertAudio?.state === 'running') {
      const now = staffAlertAudio.currentTime;
      let offset = 0;
      for (let i = 0; i < patterns.length; i += 2) {
        const oscillator = staffAlertAudio.createOscillator();
        const gain = staffAlertAudio.createGain();
        oscillator.frequency.value = patterns[i];
        gain.gain.setValueAtTime(0.0001, now + offset);
        gain.gain.exponentialRampToValueAtTime(0.08, now + offset + 0.015);
        gain.gain.exponentialRampToValueAtTime(0.0001, now + offset + patterns[i + 1]);
        oscillator.connect(gain).connect(staffAlertAudio.destination);
        oscillator.start(now + offset);
        oscillator.stop(now + offset + patterns[i + 1]);
        offset += patterns[i + 1] + (patterns[i + 2] || 0);
      }
    }
    navigator.vibrate?.(vibrations);
  } catch (_) { /* audio/vibration are optional browser capabilities */ }
};
window.menuAppEnablePush = async token => {
  if (!('serviceWorker' in navigator) || !('PushManager' in window) || !('Notification' in window)) return false;
  const permission = await Notification.requestPermission();
  if (permission !== 'granted') return false;
  const keyResponse = await fetch('/push/key');
  if (!keyResponse.ok) return false;
  const { publicKey } = await keyResponse.json();
  const registration = await navigator.serviceWorker.register('/push-worker.js');
  const decode = value => {
    const base64 = value.replace(/-/g, '+').replace(/_/g, '/');
    return Uint8Array.from(atob(base64 + '='.repeat((4 - base64.length % 4) % 4)), c => c.charCodeAt(0));
  };
  let subscription = await registration.pushManager.getSubscription();
  if (!subscription) subscription = await registration.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: decode(publicKey) });
  const response = await fetch('/push/subscribe', { method: 'POST', headers: { 'Authorization': `Bearer ${token}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ subscription }) });
  return response.ok;
};
window.menuAppRefreshPush = async token => {
  if (!('serviceWorker' in navigator) || !('PushManager' in window) ||
      !('Notification' in window) || Notification.permission !== 'granted') return false;
  const registration = await navigator.serviceWorker.getRegistration('/');
  const subscription = await registration?.pushManager.getSubscription();
  if (!subscription) return false;
  const response = await fetch('/push/subscribe', {
    method: 'POST',
    headers: { 'Authorization': `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ subscription })
  });
  return response.ok;
};
