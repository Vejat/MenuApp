import { createRequire } from 'node:module';
import { configureFcm, sendFcm } from './fcm.mjs';

const require = createRequire(import.meta.url);
const webpush = require('web-push');

export async function configurePush(database) {
  configureFcm();
  await database.query(`CREATE TABLE IF NOT EXISTS push_config (id boolean PRIMARY KEY DEFAULT true, public_key text NOT NULL, private_key text NOT NULL, CHECK (id))`);
  await database.query(`CREATE TABLE IF NOT EXISTS push_subscriptions (endpoint text PRIMARY KEY, subscription jsonb NOT NULL, audience text NOT NULL CHECK (audience IN ('staff','guest')), session_hash text NOT NULL, sound_enabled boolean NOT NULL DEFAULT true, vibration_enabled boolean NOT NULL DEFAULT true, created_at timestamptz NOT NULL DEFAULT now())`);
  await database.query(`CREATE TABLE IF NOT EXISTS push_mobile_tokens (token text PRIMARY KEY, session_hash text NOT NULL, sound_enabled boolean NOT NULL DEFAULT true, vibration_enabled boolean NOT NULL DEFAULT true, created_at timestamptz NOT NULL DEFAULT now())`);
  await database.query('ALTER TABLE push_subscriptions ADD COLUMN IF NOT EXISTS sound_enabled boolean NOT NULL DEFAULT true');
  await database.query('ALTER TABLE push_subscriptions ADD COLUMN IF NOT EXISTS vibration_enabled boolean NOT NULL DEFAULT true');
  let { rows } = await database.query('SELECT public_key, private_key FROM push_config WHERE id = true');
  if (!rows.length) {
    const keys = webpush.generateVAPIDKeys();
    await database.query('INSERT INTO push_config (id, public_key, private_key) VALUES (true,$1,$2) ON CONFLICT (id) DO NOTHING', [keys.publicKey, keys.privateKey]);
    ({ rows } = await database.query('SELECT public_key, private_key FROM push_config WHERE id = true'));
  }
  webpush.setVapidDetails('mailto:admin@menuapp.local', rows[0].public_key, rows[0].private_key);
  return rows[0].public_key;
}

export async function sendPush(database, audience, payload, sessionHash = null, roles = null, usernames = null) {
  const { rows } = await database.query(
    `SELECT endpoint, subscription, sound_enabled AS "soundEnabled",
       vibration_enabled AS "vibrationEnabled" FROM push_subscriptions
     WHERE audience=$1 AND ($2::text IS NULL OR session_hash=$2)
       AND (($3::text[] IS NULL AND $4::text[] IS NULL) OR EXISTS (
         SELECT 1 FROM staff_sessions JOIN staff USING (username)
         LEFT JOIN staff_shift_roster roster ON roster.username=staff.username
           AND roster.shift_date=(now() AT TIME ZONE 'America/Santiago')::date
         WHERE staff_sessions.token_hash = push_subscriptions.session_hash
           AND (($3::text[] IS NOT NULL AND staff.role = ANY($3::text[]))
             OR ($4::text[] IS NOT NULL AND staff.username = ANY($4::text[])))
           AND staff.enabled AND staff_sessions.expires_at > now()
           AND (staff.role='admin' OR COALESCE(roster.working, true))
       ))`,
    [audience, sessionHash, roles, usernames],
  );
  await Promise.allSettled(rows.map(async ({ endpoint, subscription, soundEnabled, vibrationEnabled }) => {
    const notification = {
      ...payload,
      silent: !soundEnabled,
      vibration: vibrationEnabled ? payload.vibration : [],
    };
    try { await webpush.sendNotification(subscription, JSON.stringify(notification)); }
    catch (error) {
      if ([404, 410].includes(error.statusCode)) {
        await database.query('DELETE FROM push_subscriptions WHERE endpoint=$1', [endpoint]);
      } else {
        console.warn(`Web push delivery failed (${error.statusCode ?? error.code ?? 'unknown'}).`);
      }
    }
  }));
  if (audience === 'staff') {
    const mobile = await database.query(
      `SELECT push_mobile_tokens.token,
        push_mobile_tokens.sound_enabled AS "soundEnabled",
        push_mobile_tokens.vibration_enabled AS "vibrationEnabled"
       FROM push_mobile_tokens JOIN staff_sessions
         ON staff_sessions.token_hash=push_mobile_tokens.session_hash
       JOIN staff USING (username)
       LEFT JOIN staff_shift_roster roster ON roster.username=staff.username
         AND roster.shift_date=(now() AT TIME ZONE 'America/Santiago')::date
       WHERE staff.enabled AND staff_sessions.expires_at>now()
         AND (staff.role='admin' OR COALESCE(roster.working, true))
         AND (($1::text[] IS NULL AND $2::text[] IS NULL)
           OR ($1::text[] IS NOT NULL AND staff.role=ANY($1::text[]))
           OR ($2::text[] IS NOT NULL AND staff.username=ANY($2::text[])))`,
      [roles, usernames],
    );
    await sendFcm(database, mobile.rows, payload);
  }
}
