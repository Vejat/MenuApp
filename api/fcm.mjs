import { createSign } from 'node:crypto';

let serviceAccount;
let accessToken;
let accessTokenExpiresAt = 0;

export function configureFcm() {
  const raw = process.env.FIREBASE_SERVICE_ACCOUNT_JSON;
  if (!raw) return false;
  try {
    serviceAccount = JSON.parse(raw);
    return Boolean(serviceAccount.project_id && serviceAccount.client_email && serviceAccount.private_key);
  } catch {
    console.warn('Firebase push is disabled: FIREBASE_SERVICE_ACCOUNT_JSON is invalid.');
    return false;
  }
}

function encode(value) {
  return Buffer.from(JSON.stringify(value)).toString('base64url');
}

async function getAccessToken() {
  if (accessToken && Date.now() < accessTokenExpiresAt) return accessToken;
  const now = Math.floor(Date.now() / 1000);
  const unsigned = `${encode({ alg: 'RS256', typ: 'JWT' })}.${encode({
    iss: serviceAccount.client_email,
    scope: 'https://www.googleapis.com/auth/firebase.messaging',
    aud: 'https://oauth2.googleapis.com/token',
    iat: now,
    exp: now + 3600,
  })}`;
  const signer = createSign('RSA-SHA256');
  signer.update(unsigned);
  const assertion = `${unsigned}.${signer.sign(serviceAccount.private_key, 'base64url')}`;
  const response = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion,
    }),
  });
  const result = await response.json();
  if (!response.ok) throw new Error(`Firebase auth failed (${response.status}).`);
  accessToken = result.access_token;
  accessTokenExpiresAt = Date.now() + Math.max(60, result.expires_in - 60) * 1000;
  return accessToken;
}

export async function sendFcm(database, recipients, payload) {
  if (!serviceAccount || !recipients.length) return;
  let token;
  try { token = await getAccessToken(); }
  catch (error) {
    console.warn(`FCM authentication failed (${error.message}).`);
    return;
  }
  await Promise.allSettled(recipients.map(async recipient => {
    const data = Object.fromEntries(Object.entries({
      type: payload.type,
      id: payload.id,
      table: payload.table,
      body: payload.body,
      url: payload.url,
    }).filter(([, value]) => value != null).map(([key, value]) => [key, String(value)]));
    const sound = recipient.soundEnabled;
    const vibration = recipient.vibrationEnabled;
    const channelId = `menuapp_v4_${sound ? 1 : 0}_${vibration ? 1 : 0}`;
    try {
      const response = await fetch(`https://fcm.googleapis.com/v1/projects/${serviceAccount.project_id}/messages:send`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${token}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ message: {
          token: recipient.token,
          notification: { title: payload.title, body: payload.body },
          data,
          android: {
            priority: 'HIGH',
            notification: {
              channel_id: channelId,
              tag: payload.tag,
              click_action: 'FLUTTER_NOTIFICATION_CLICK',
              icon: 'ic_menuapp_mark',
            },
          },
        } }),
      });
      if (response.ok) return;
      const result = await response.json().catch(() => ({}));
      const code = result.error?.details?.find(item => item.errorCode)?.errorCode;
      if (code === 'UNREGISTERED') {
        await database.query('DELETE FROM push_mobile_tokens WHERE token=$1', [recipient.token]);
      } else {
        console.warn(`FCM delivery failed (${response.status}).`);
      }
    } catch (error) {
      console.warn(`FCM delivery failed (${error.message}).`);
    }
  }));
}
