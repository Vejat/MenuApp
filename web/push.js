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
    bill_requested: [590, 0.12, 0.06, 740, 0.13], payment_confirmed: [740, 0.1, 0.05, 880, 0.1, 0.05, 1040, 0.16]
  }[type] || [660, 0.12];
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
    navigator.vibrate?.(type === 'kitchen_help' ? [150,70,150,70,260] : [160,90,160]);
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
