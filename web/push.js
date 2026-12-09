let staffAlertAudio;
const staffAlertSoundFiles = {
  new_order: 'new_order.wav',
  order_ready_for_pickup: 'alert_ready.wav',
  order_unready: 'alert_unready.wav',
  waiter_called: 'waiter_bell.wav',
  bill_requested: 'bill_requested.wav',
  payment_confirmed: 'payment_confirmed.wav',
  kitchen_help: 'alert_help.wav',
  product_unavailable: 'alert_stockout.wav',
  kitchen_help_acknowledged: 'alert_ack.wav',
  product_stockout_acknowledged: 'alert_ack.wav',
  bill_reopened: 'alert_reopened.wav'
};
const staffAlertBuffers = {};
const staffAlertVibrations = {
  new_order: [180, 80, 180], order_ready_for_pickup: [120, 50, 220],
  order_unready: [80, 60, 80, 60, 180], waiter_called: [100, 60, 100],
  bill_requested: [220, 80, 220], payment_confirmed: [100, 50, 100, 50, 240],
  kitchen_help: [160, 60, 160, 60, 260], product_unavailable: [280, 100, 280],
  kitchen_help_acknowledged: [120, 60, 220],
  product_stockout_acknowledged: [100, 50, 180], bill_reopened: [300, 80, 160]
};
window.menuAppUnlockStaffAlerts = async () => {
  try {
    staffAlertAudio ??= new AudioContext();
    await staffAlertAudio.resume();
    await Promise.all(Object.entries(staffAlertSoundFiles).map(async ([type, file]) => {
        if (staffAlertBuffers[type]) return;
        const response = await fetch(`/sounds/${file}`);
        if (!response.ok) throw new Error('No se pudo cargar el sonido de aviso.');
        staffAlertBuffers[type] = await staffAlertAudio.decodeAudioData(await response.arrayBuffer());
    }));
    return true;
  } catch (_) { return false; }
};
window.menuAppPlayStaffAlert = type => {
  if (document.visibilityState === 'hidden') return;
  const sound = staffAlertBuffers[type];
  if (!sound || staffAlertAudio?.state !== 'running') return;
  try {
    const source = staffAlertAudio.createBufferSource();
    source.buffer = sound;
    source.connect(staffAlertAudio.destination);
    source.start();
  } catch (_) { /* audio/vibration are optional browser capabilities */ }
};
window.menuAppVibrateStaffAlert = type => {
  try { navigator.vibrate?.(staffAlertVibrations[type] || [160, 80, 160]); }
  catch (_) { /* Vibration is an optional browser capability. */ }
};
window.menuAppEnablePush = async token => {
  if (!('serviceWorker' in navigator) || !('PushManager' in window) || !('Notification' in window)) return false;
  const permission = Notification.permission === 'granted'
    ? 'granted'
    : await Notification.requestPermission();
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
  const registration = await navigator.serviceWorker.register('/push-worker.js');
  let subscription = await registration.pushManager.getSubscription();
  if (!subscription) {
    const keyResponse = await fetch('/push/key');
    if (!keyResponse.ok) return false;
    const { publicKey } = await keyResponse.json();
    const base64 = publicKey.replace(/-/g, '+').replace(/_/g, '/');
    const applicationServerKey = Uint8Array.from(
      atob(base64 + '='.repeat((4 - base64.length % 4) % 4)),
      c => c.charCodeAt(0)
    );
    subscription = await registration.pushManager.subscribe({
      userVisibleOnly: true,
      applicationServerKey
    });
  }
  const response = await fetch('/push/subscribe', {
    method: 'POST',
    headers: { 'Authorization': `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ subscription })
  });
  return response.ok;
};
window.menuAppNotificationPermission = () =>
  'Notification' in window ? Notification.permission : 'unsupported';
window.menuAppDisablePush = async token => {
  const registration = await navigator.serviceWorker?.getRegistration('/');
  const subscription = await registration?.pushManager.getSubscription();
  const response = await fetch('/push/unsubscribe', {
    method: 'POST',
    headers: { 'Authorization': `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: '{}'
  });
  if (!response.ok) return false;
  if (subscription) await subscription.unsubscribe();
  return true;
};
window.menuAppSetStaffAlertPreferences = async (token, soundEnabled, vibrationEnabled) => {
  const response = await fetch('/push/preferences', {
    method: 'POST',
    headers: { 'Authorization': `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ soundEnabled, vibrationEnabled })
  });
  return response.ok;
};
