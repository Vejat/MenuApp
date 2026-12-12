import { createServer } from 'node:http';
import { randomUUID, randomBytes } from 'node:crypto';
import pg from 'pg';
import { digest, token, verifyPassword, passwordHash } from './security.mjs';
import { advanceOrder, confirmOrder, confirmStaffOrder, listKitchenQueue, listOrders, requestKitchenHelp, undoReadyOrder } from './orders.mjs';
import { canAttempt } from './login-limit.mjs';
import { serveWeb } from './web-files.mjs';
import { configurePush, sendPush } from './push.mjs';
import { administerDiscount, ApiError, discountFor, guestAction, guestVisit, normalizeCode, staffVisitAction, summaryPdf, transaction, visitSummary } from './visit.mjs';

const database = new pg.Pool({ connectionString: process.env.DATABASE_URL, connectionTimeoutMillis: 5000 });
const origin = new URL(process.env.PUBLIC_WEB_URL ?? process.env.RENDER_EXTERNAL_URL ?? 'http://localhost:8080');
const listenHost = process.env.API_HOST ?? '127.0.0.1';
const pushPublicKey = await configurePush(database);

const listeners = new Set();
const productCategories = ['Entradas', 'Platos principales', 'Acompañamientos', 'Bebidas sin alcohol', 'Cervezas', 'Vinos y cócteles', 'Postres'];
const photoLimit = 2 * 1024 * 1024;
const productPhoto = `(SELECT '/product-photos/' || product_id || '/' || version
  FROM product_photos WHERE product_id = products.id) AS photo`;
const uuidPattern = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;

function orderEvents(response, sessionHash, visitId, alerts = false, role = null, username = null) {
  if (response.destroyed) return;
  response.writeHead(200, {
    'Content-Type': 'text/event-stream',
    'X-Accel-Buffering': 'no',
  });
  const listener = { response, sessionHash, visitId, alerts, role, username };
  listeners.add(listener);
  const heartbeat = setInterval(() => response.write(': heartbeat\n\n'), 15000);
  response.on('close', () => {
    clearInterval(heartbeat);
    listeners.delete(listener);
  });
  response.write(alerts ? ': connected\n\n' : 'data: orders\n\n');
}

function publishEvent(data, matches) {
  for (const listener of listeners) {
    if (matches(listener)) {
      if (listener.response.writableLength > 65536) listener.response.destroy();
      else listener.response.write(`data: ${data}\n\n`);
    }
  }
}

function notifyOrders(visitId) {
  publishEvent('orders', listener => !listener.alerts &&
    (!listener.visitId || listener.visitId === visitId));
}

async function notifyGuests(visitId, type, id, title, body, icon, vibration, tag) {
  const { rows } = await database.query(
    `SELECT guest_sessions.token_hash AS session, visits.qr_token AS "qrToken"
     FROM guest_sessions JOIN visits ON visits.id = guest_sessions.visit_id
     WHERE visits.id = $1`, [visitId],
  );
  for (const guest of rows) {
    publishEvent(JSON.stringify({ type, id }), listener =>
      listener.alerts && listener.visitId === visitId && listener.sessionHash === guest.session);
    void sendPush(database, 'guest', {
      title, body, icon: `/icons/alerts/${icon}.svg`,
      vibration, url: `/?visita=${encodeURIComponent(guest.qrToken)}`, tag,
    }, guest.session);
  }
}

function notifyStaff(type, { id, table, body, visitId = null }) {
  const recipients = ({
    new_order: ['kitchen'],
    order_ready_for_pickup: ['waiter'],
    order_unready: ['waiter'],
    bill_requested: ['admin', 'cashier', 'waiter'],
    waiter_called: ['waiter'],
    payment_confirmed: ['admin', 'cashier'],
    kitchen_help: ['admin', 'waiter'],
    product_unavailable: ['admin', 'waiter'],
    kitchen_help_acknowledged: ['kitchen'],
    product_stockout_acknowledged: ['kitchen'],
    bill_reopened: ['admin', 'cashier'],
    staff_incident: ['admin'],
  })[type] ?? [];
  const titles = {
    new_order: 'Nuevo pedido', bill_requested: 'Solicitud de pago',
    order_ready_for_pickup: 'Pedido listo para retirar',
    order_unready: 'Pedido vuelve a preparación',
    waiter_called: 'Llamaron al mesero', payment_confirmed: 'Pago confirmado',
    kitchen_help: 'La cocina necesita apoyo',
    product_unavailable: 'Producto agotado',
    kitchen_help_acknowledged: 'Garzón en camino',
    product_stockout_acknowledged: 'Producto agotado informado',
    bill_reopened: 'Cuenta reabierta',
    staff_incident: 'Incidencia importante',
  };
  const vibrations = {
    bill_requested: [180, 90, 180], order_ready_for_pickup: [140, 80, 140],
    order_unready: [90, 70, 90], kitchen_help: [150, 70, 150, 70, 260],
    product_unavailable: [280, 100, 280], waiter_called: [160, 90, 160],
    payment_confirmed: [100, 70, 100, 70, 260],
    kitchen_help_acknowledged: [180, 80, 180],
    product_stockout_acknowledged: [130, 70, 130],
    bill_reopened: [500, 100, 380], staff_incident: [350, 100, 350, 100, 600],
  };
  const icons = {
    new_order: 'new-order', order_ready_for_pickup: 'ready',
    order_unready: 'preparing', bill_requested: 'bill', waiter_called: 'call',
    payment_confirmed: 'payment', kitchen_help: 'kitchen-help',
    product_unavailable: 'stockout',
    kitchen_help_acknowledged: 'help-ack',
    product_stockout_acknowledged: 'stockout-ack', bill_reopened: 'bill-reopened',
    staff_incident: 'notice',
  };
  void (async () => {
    const waiterScoped = Boolean(visitId) && recipients.includes('waiter');
    const targetRoles = waiterScoped
      ? recipients.filter(role => role !== 'waiter')
      : recipients;
    const targetWaiters = waiterScoped
      ? (await database.query(
          `SELECT a.username FROM visit_staff_assignments a
           JOIN staff s USING (username)
           LEFT JOIN staff_shift_roster roster ON roster.username=s.username
             AND roster.shift_date=(now() AT TIME ZONE 'America/Santiago')::date
           WHERE a.visit_id = $1 AND s.role = 'waiter' AND s.enabled
             AND COALESCE(roster.working, true)`,
          [visitId],
        )).rows.map(row => row.username)
      : [];
    const activeRecipients = targetRoles.length
      ? (await database.query(
          `SELECT s.username FROM staff s
           LEFT JOIN staff_shift_roster roster ON roster.username=s.username
             AND roster.shift_date=(now() AT TIME ZONE 'America/Santiago')::date
           WHERE s.enabled AND s.role=ANY($1::text[])
             AND (s.role='admin' OR COALESCE(roster.working, true))`,
          [targetRoles],
        )).rows.map(row => row.username)
      : [];
    publishEvent(JSON.stringify({ type, id, table, body }), listener =>
      listener.alerts && !listener.visitId &&
      (activeRecipients.includes(listener.username) || targetWaiters.includes(listener.username)));
    await sendPush(database, 'staff', {
      title: `MenuApp · ${titles[type] ?? 'Aviso'}`,
      body: body ?? `${table ?? 'Restaurante'} · Toca para abrir MenuApp`,
      type, id, table,
      icon: `/icons/alerts/${icons[type] ?? 'notice'}.svg`,
      vibration: vibrations[type] ?? [180, 100, 180],
      url: `/?personal=1&alert=${encodeURIComponent(type)}&id=${encodeURIComponent(id)}`,
      tag: `${type}-${id}`,
    }, null, targetRoles, targetWaiters);
  })().catch(error => console.warn(`Staff alert delivery failed (${error.code ?? 'unknown'}).`));
}
function photoType(data) {
  if (data.toString('hex', 0, 3) === 'ffd8ff') return 'image/jpeg';
  if (data.toString('hex', 0, 8) === '89504e470d0a1a0a') return 'image/png';
  if (data.toString('latin1', 0, 4) === 'RIFF' && data.toString('latin1', 8, 12) === 'WEBP') return 'image/webp';
  return null;
}

async function readBody(request, limit = 4096) {
  let size = 0;
  const chunks = [];
  for await (const chunk of request) {
    size += chunk.length;
    if (size > limit) throw new ApiError(413, 'Solicitud demasiado grande.');
    chunks.push(chunk);
  }
  try {
    const body = JSON.parse(Buffer.concat(chunks));
    if (!body || Array.isArray(body) || typeof body !== 'object') throw new Error();
    return body;
  } catch {
    throw new ApiError(400, 'Solicitud inválida.');
  }
}

function bearer(request) {
  return /^Bearer ([\w-]{43})$/.exec(request.headers.authorization ?? '')?.[1] ?? '';
}

async function staffAccount(request) {
  const result = await database.query(
    `SELECT staff.username, staff.role,
       COALESCE(roster.working, true) AS "onShift"
     FROM staff_sessions JOIN staff USING (username)
     LEFT JOIN staff_shift_roster roster ON roster.username=staff.username
       AND roster.shift_date=(now() AT TIME ZONE 'America/Santiago')::date
     WHERE token_hash = $1 AND expires_at > now() AND staff.enabled`,
    [digest(bearer(request))],
  );
  if (!result.rowCount) throw new ApiError(401, 'Inicia sesión nuevamente.');
  const account = result.rows[0];
  if (account.role !== 'admin' && !account.onShift) {
    throw new ApiError(403, 'Tu perfil no está activado para la jornada de hoy. Contacta a administración.');
  }
  return { username: account.username, role: account.role };
}

async function assignVisitWaiter(client, visitId) {
  await client.query('SELECT pg_advisory_xact_lock(781204113)');
  const { rows } = await client.query(
    `WITH loads AS (
       SELECT s.username,
         COALESCE(SUM(CASE WHEN v.id IS NULL THEN 0 ELSE 1 + COALESCE(order_counts.count, 0) END), 0)::integer AS workload,
         COUNT(v.id)::integer AS served,
         MAX(vsa.assigned_at) FILTER (WHERE v.id IS NOT NULL) AS last_assignment
       FROM staff s
       LEFT JOIN visit_staff_assignments vsa ON vsa.username=s.username
       LEFT JOIN visits v ON v.id=vsa.visit_id AND v.opened_at >= CURRENT_DATE
       LEFT JOIN LATERAL (
         SELECT COUNT(*)::integer AS count FROM orders WHERE visit_id=v.id
       ) order_counts ON true
       WHERE s.role='waiter' AND s.enabled
         AND COALESCE((
           SELECT roster.working FROM staff_shift_roster roster
           WHERE roster.username=s.username
             AND roster.shift_date=(now() AT TIME ZONE 'America/Santiago')::date
         ), true)
       GROUP BY s.username
     )
     SELECT username FROM loads
     ORDER BY workload, served, last_assignment ASC NULLS FIRST, username
     LIMIT 1`,
  );
  if (rows.length) {
    await client.query(
      'INSERT INTO visit_staff_assignments (visit_id, username) VALUES ($1,$2)',
      [visitId, rows[0].username],
    );
  }
}

function qrUrl(qrToken, parameter = 'visita') {
  const url = new URL(origin);
  url.searchParams.set(parameter, qrToken);
  return url.href;
}

function publishClose(visitId) {
  notifyOrders(visitId);
  for (const listener of listeners) {
    if (listener.visitId === visitId) listener.response.end();
  }
}

async function route(request, response) {
  const url = new URL(request.url, 'http://localhost');
  const path = url.pathname;
  const method = request.method;
  const photoRoute = /^\/product-photos\/([1-9][0-9]{0,8})\/([a-f0-9]{16})$/.exec(path);
  if (method === 'GET' && photoRoute) {
    const { rows } = await database.query(
      'SELECT content_type, data FROM product_photos WHERE product_id = $1 AND version = $2', photoRoute.slice(1),
    );
    if (!rows.length) throw new ApiError(404, 'Foto no disponible.');
    // Each upload gets a new URL, so phones can keep the photo.
    response.writeHead(200, {
      'Content-Type': rows[0].content_type,
      'Content-Length': rows[0].data.length,
      'Cache-Control': 'public, max-age=31536000, immutable',
    });
    response.end(rows[0].data);
    return;
  }
  if (method === 'GET' && path === '/push/key') return { publicKey: pushPublicKey };
  if (method === 'POST' && path === '/push/subscribe') {
    const sessionHash = digest(bearer(request));
    const { subscription } = await readBody(request);
    if (!subscription || typeof subscription.endpoint !== 'string' || !subscription.endpoint.startsWith('https://')) throw new ApiError(400, 'Suscripción inválida.');
    const staff = await database.query('SELECT 1 FROM staff_sessions WHERE token_hash=$1 AND expires_at>now()', [sessionHash]);
    let audience = 'staff';
    if (!staff.rowCount) {
      const guest = await database.query('SELECT 1 FROM guest_sessions WHERE token_hash=$1', [sessionHash]);
      if (!guest.rowCount) throw new ApiError(401, 'Inicia sesión o escanea el QR nuevamente.');
      audience = 'guest';
    }
    await database.query('INSERT INTO push_subscriptions (endpoint, subscription, audience, session_hash) VALUES ($1,$2,$3,$4) ON CONFLICT (endpoint) DO UPDATE SET subscription=$2,audience=$3,session_hash=$4', [subscription.endpoint, subscription, audience, sessionHash]);
    return { ok: true };
  }
  if (method === 'POST' && path === '/push/mobile/subscribe') {
    const { role } = await staffAccount(request);
    const { token: deviceToken } = await readBody(request);
    if (!['admin', 'kitchen', 'waiter', 'cashier'].includes(role) ||
        typeof deviceToken !== 'string' || deviceToken.length < 32 || deviceToken.length > 4096) {
      throw new ApiError(400, 'No se pudo registrar este dispositivo para avisos.');
    }
    const sessionHash = digest(bearer(request));
    await database.query(
      `INSERT INTO push_mobile_tokens (token, session_hash)
       VALUES ($1,$2) ON CONFLICT (token) DO UPDATE SET session_hash=$2, created_at=now()`,
      [deviceToken, sessionHash],
    );
    return { ok: true };
  }
  if (method === 'POST' && path === '/push/mobile/unsubscribe') {
    await staffAccount(request);
    await database.query('DELETE FROM push_mobile_tokens WHERE session_hash=$1', [digest(bearer(request))]);
    return { ok: true };
  }
  if (method === 'POST' && path === '/push/unsubscribe') {
    const { role } = await staffAccount(request);
    if (!['admin', 'kitchen', 'waiter', 'cashier'].includes(role)) {
      throw new ApiError(403, 'Solo el personal puede cambiar estos avisos.');
    }
    await database.query(
      'DELETE FROM push_subscriptions WHERE session_hash=$1 AND audience=$2',
      [digest(bearer(request)), 'staff'],
    );
    await database.query('DELETE FROM push_mobile_tokens WHERE session_hash=$1', [digest(bearer(request))]);
    return { ok: true };
  }
  if (method === 'POST' && path === '/push/preferences') {
    const { role } = await staffAccount(request);
    if (!['admin', 'kitchen', 'waiter', 'cashier'].includes(role)) {
      throw new ApiError(403, 'Solo el personal puede cambiar estos avisos.');
    }
    const { soundEnabled, vibrationEnabled } = await readBody(request);
    if (typeof soundEnabled !== 'boolean' || typeof vibrationEnabled !== 'boolean') {
      throw new ApiError(400, 'Revisa las opciones de sonido y vibración.');
    }
    await database.query(
      `UPDATE push_subscriptions SET sound_enabled=$2, vibration_enabled=$3
       WHERE session_hash=$1 AND audience='staff'`,
      [digest(bearer(request)), soundEnabled, vibrationEnabled],
    );
    await database.query(
      'UPDATE push_mobile_tokens SET sound_enabled=$2, vibration_enabled=$3 WHERE session_hash=$1',
      [digest(bearer(request)), soundEnabled, vibrationEnabled],
    );
    return { ok: true };
  }
  const shiftRosterRoute = /^\/admin\/shift-roster\/([a-z0-9_.-]{3,64})$/.exec(path);
  if (method === 'POST' && shiftRosterRoute) {
    const { username: adminUsername, role } = await staffAccount(request);
    if (role !== 'admin') throw new ApiError(403, 'Solo administración puede organizar la jornada.');
    const { working } = await readBody(request);
    if (typeof working !== 'boolean') throw new ApiError(400, 'Indica si el perfil trabaja en esta jornada.');
    const username = shiftRosterRoute[1];
    const result = await transaction(database, async client => {
      await client.query('SELECT pg_advisory_xact_lock(781204113)');
      const { rows: staffRows } = await client.query(
        'SELECT role, enabled FROM staff WHERE username=$1', [username],
      );
      if (!staffRows.length) throw new ApiError(404, 'No encontramos ese perfil.');
      const staff = staffRows[0];
      if (!staff.enabled) throw new ApiError(409, 'La cuenta está desactivada en Usuarios y perfiles.');
      if (!['waiter', 'kitchen', 'cashier'].includes(staff.role)) {
        throw new ApiError(400, 'Solo puedes organizar perfiles de garzón, cocina o caja.');
      }
      if (!working && staff.role === 'waiter') {
        const { rows: activeVisits } = await client.query(
          `SELECT COUNT(*)::integer AS count
           FROM visits v JOIN visit_staff_assignments a ON a.visit_id=v.id
           WHERE a.username=$1 AND v.status <> 'closed'`, [username],
        );
        if (activeVisits[0].count > 0) {
          throw new ApiError(
            409,
            `${username} tiene ${activeVisits[0].count} mesas activas. Cierra esas visitas antes de retirarlo de la jornada.`,
          );
        }
      }
      const { rows } = await client.query(
        `INSERT INTO staff_shift_roster (shift_date, username, working, updated_by)
         VALUES ((now() AT TIME ZONE 'America/Santiago')::date, $1, $2, $3)
         ON CONFLICT (shift_date, username) DO UPDATE
         SET working=EXCLUDED.working, updated_at=now(), updated_by=EXCLUDED.updated_by
         RETURNING working`, [username, working, adminUsername],
      );
      if (working && staff.role === 'waiter') {
        const { rows: unassigned } = await client.query(
          `SELECT v.id FROM visits v
           WHERE v.status <> 'closed'
             AND NOT EXISTS (
               SELECT 1 FROM visit_staff_assignments a WHERE a.visit_id=v.id
             )
           ORDER BY v.opened_at, v.id`,
        );
        for (const visit of unassigned) await assignVisitWaiter(client, visit.id);
      }
      return rows[0];
    });
    if (!working) {
      for (const listener of listeners) {
        if (listener.username === username) listener.response.end();
      }
    }
    return { username, working: result.working };
  }
  if (method === 'GET' && path === '/staff/shift') {
    const { role } = await staffAccount(request);
    if (role !== 'admin') throw new ApiError(403, 'Solo administración puede revisar la actividad del equipo.');
    const dayStart = "date_trunc('day', now() AT TIME ZONE 'America/Santiago') AT TIME ZONE 'America/Santiago'";
    const [tables, team, notes, period] = await Promise.all([
      database.query(
        `SELECT d.id, d.label, v.id AS "visitId", v.status, a.username,
           COUNT(o.id)::integer AS "orderCount"
         FROM dining_tables d
         JOIN visits v ON v.table_id=d.id AND v.status <> 'closed'
         LEFT JOIN visit_staff_assignments a ON a.visit_id=v.id
         LEFT JOIN orders o ON o.visit_id=v.id
         GROUP BY d.id, d.label, v.id, v.status, a.username
         ORDER BY d.id`,
      ),
      database.query(
        `SELECT s.username, s.role, COALESCE(roster.working, true) AS "onShift",
           COALESCE((SELECT COUNT(DISTINCT v.id)
             FROM visit_staff_assignments a JOIN visits v ON v.id=a.visit_id
             WHERE a.username=s.username AND (
               v.opened_at >= ${dayStart}
               OR EXISTS (
                 SELECT 1 FROM orders delivered
                 WHERE delivered.visit_id=v.id AND delivered.delivered_at >= ${dayStart}
               )
             )), 0)::integer AS "tablesServed",
           COALESCE((SELECT array_agg(d.label ORDER BY d.id)
             FROM visits v JOIN dining_tables d ON d.id=v.table_id
             JOIN visit_staff_assignments a ON a.visit_id=v.id
             WHERE a.username=s.username AND v.status <> 'closed'), ARRAY[]::text[]) AS "activeTables",
           COALESCE((SELECT COUNT(*) FROM orders o
             JOIN visit_staff_assignments a ON a.visit_id=o.visit_id
             WHERE a.username=s.username AND o.delivered_at >= ${dayStart}), 0)::integer AS "deliveredOrders",
           (SELECT AVG(EXTRACT(EPOCH FROM (o.delivered_at-o.created_at)))::float8
             FROM orders o JOIN visit_staff_assignments a ON a.visit_id=o.visit_id
             WHERE a.username=s.username AND o.delivered_at >= ${dayStart}) AS "averageDeliverySeconds",
           COALESCE((SELECT COUNT(*) FROM orders o
             WHERE o.ready_by=s.username AND o.ready_at >= ${dayStart}), 0)::integer AS "preparedOrders",
           COALESCE((SELECT SUM((item.line->>'quantity')::integer)
             FROM orders o CROSS JOIN LATERAL jsonb_array_elements(o.lines) AS item(line)
             WHERE o.ready_by=s.username AND o.ready_at >= ${dayStart}), 0)::integer AS "preparedItems",
           (SELECT AVG(EXTRACT(EPOCH FROM (o.ready_at-o.created_at))::float8)
             FROM orders o WHERE o.ready_by=s.username AND o.ready_at >= ${dayStart}) AS "averagePreparationSeconds"
         FROM staff s
         LEFT JOIN staff_shift_roster roster
           ON roster.username=s.username
          AND roster.shift_date=(now() AT TIME ZONE 'America/Santiago')::date
         WHERE s.enabled AND s.role IN ('waiter', 'kitchen', 'cashier')
         ORDER BY CASE s.role WHEN 'waiter' THEN 0 ELSE 1 END, s.username`,
      ),
      database.query(
        `SELECT n.id, n.username, s.role, n.kind, n.details, n.created_at AS "createdAt",
          n.resolved_at AS "resolvedAt", n.resolved_by AS "resolvedBy"
         FROM staff_shift_notes n JOIN staff s USING (username)
         WHERE n.kind='incident'
           AND (n.created_at >= ${dayStart} OR n.resolved_at IS NULL)
         ORDER BY n.created_at DESC, n.username ASC LIMIT 300`,
      ),
      database.query(`SELECT ${dayStart} AS "rangeStart", now() AS "rangeEnd"`),
    ]);
    const members = team.rows;
    const waiters = members.filter(member => member.role === 'waiter');
    const kitchen = members.filter(member => member.role === 'kitchen');
    const weightedAverage = (rows, averageKey, countKey) => {
      const count = rows.reduce((sum, row) => sum + row[countKey], 0);
      if (!count) return null;
      return rows.reduce((sum, row) => sum + (row[averageKey] ?? 0) * row[countKey], 0) / count;
    };
    const summary = {
      rangeStart: period.rows[0].rangeStart,
      rangeEnd: period.rows[0].rangeEnd,
      tablesServed: waiters.reduce((sum, member) => sum + member.tablesServed, 0),
      deliveredOrders: waiters.reduce((sum, member) => sum + member.deliveredOrders, 0),
      averageDeliverySeconds: weightedAverage(waiters, 'averageDeliverySeconds', 'deliveredOrders'),
      preparedOrders: kitchen.reduce((sum, member) => sum + member.preparedOrders, 0),
      preparedItems: kitchen.reduce((sum, member) => sum + member.preparedItems, 0),
      averagePreparationSeconds: weightedAverage(kitchen, 'averagePreparationSeconds', 'preparedOrders'),
      staffWithActivity: members.filter(member => member.tablesServed || member.deliveredOrders || member.preparedOrders).length,
    };
    return { summary, team: members, tables: tables.rows, notes: notes.rows };
  }
  if (method === 'GET' && path === '/staff/incidents') {
    const { role } = await staffAccount(request);
    if (role !== 'admin') throw new ApiError(403, 'Solo administración puede revisar incidencias.');
    const dayStart = "date_trunc('day', now() AT TIME ZONE 'America/Santiago') AT TIME ZONE 'America/Santiago'";
    const { rows } = await database.query(
      `SELECT n.id, n.username, s.role, n.details, n.created_at AS "createdAt",
        n.resolved_at AS "resolvedAt", n.resolved_by AS "resolvedBy"
       FROM staff_shift_notes n JOIN staff s USING (username)
       WHERE n.kind='incident'
         AND (n.created_at >= ${dayStart} OR n.resolved_at IS NULL)
       ORDER BY n.created_at DESC, n.username ASC LIMIT 300`,
    );
    return { incidents: rows };
  }
  const incidentRoute = /^\/staff\/incidents\/([1-9][0-9]{0,17})$/.exec(path);
  if (method === 'GET' && incidentRoute) {
    const { role } = await staffAccount(request);
    if (role !== 'admin') throw new ApiError(403, 'Solo administración puede revisar incidencias.');
    const { rows } = await database.query(
      `SELECT n.id, n.username, s.role, n.details, n.created_at AS "createdAt",
        n.resolved_at AS "resolvedAt", n.resolved_by AS "resolvedBy"
       FROM staff_shift_notes n JOIN staff s USING (username)
       WHERE n.id=$1 AND n.kind='incident'`, [incidentRoute[1]],
    );
    if (!rows.length) throw new ApiError(404, 'Esta incidencia ya no está disponible.');
    return { incident: rows[0] };
  }
  const incidentResolution = /^\/staff\/incidents\/([1-9][0-9]{0,17})\/resolve$/.exec(path);
  if (method === 'POST' && incidentResolution) {
    const { username, role } = await staffAccount(request);
    if (role !== 'admin') throw new ApiError(403, 'Solo administraciÃ³n puede resolver incidencias.');
    const { rows } = await database.query(
      `UPDATE staff_shift_notes SET resolved_at=COALESCE(resolved_at, now()),
        resolved_by=COALESCE(resolved_by, $2)
       WHERE id=$1 AND kind='incident' RETURNING id`, [incidentResolution[1], username],
    );
    if (!rows.length) throw new ApiError(404, 'Esta incidencia ya no estÃ¡ disponible.');
    return { ok: true };
  }
  if (method === 'POST' && path === '/staff/incidents') {
    const { username, role } = await staffAccount(request);
    if (!['admin', 'waiter', 'kitchen', 'cashier'].includes(role)) {
      throw new ApiError(403, 'Este perfil no puede registrar incidencias.');
    }
    const { details } = await readBody(request);
    if (typeof details !== 'string' || !details.trim() || details.trim().length > 2000) {
      throw new ApiError(400, 'Escribe una incidencia de hasta 2.000 caracteres.');
    }
    const { rows } = await database.query(
      `INSERT INTO staff_shift_notes (username, kind, details)
       VALUES ($1, 'incident', $2)
       RETURNING id, username, kind, details, created_at AS "createdAt"`,
      [username, details.trim()],
    );
    notifyStaff('staff_incident', {
      id: rows[0].id,
      table: username,
      body: `${username} (${role}) · ${details.trim()}`,
    });
    return { incident: rows[0] };
  }
  if (path === '/admin/users' || /^\/admin\/users\/[a-z0-9_.-]{3,64}\/(reset|disable|enable)$/.test(path)) {
    const { role } = await staffAccount(request);
    if (role !== 'admin') throw new ApiError(403, 'Solo administración puede gestionar usuarios.');
    if (method === 'GET' && path === '/admin/users') {
      const { rows } = await database.query('SELECT username, role, enabled FROM staff ORDER BY role, username');
      return { users: rows };
    }
    if (method === 'POST' && path === '/admin/users') {
      const { username, role: newRole, password: rawPassword } = await readBody(request);
      if (typeof username !== 'string' || !/^[a-z0-9_.-]{3,64}$/.test(username) ||
          !['admin','kitchen','waiter','cashier'].includes(newRole)) {
        throw new ApiError(400, 'Revisa el usuario y el perfil.');
      }
      if (typeof rawPassword !== 'string' || rawPassword.trim().length < 8 || rawPassword.length > 128) {
        throw new ApiError(400, 'La contraseña debe tener entre 8 y 128 caracteres.');
      }
      const password = rawPassword.trim();
      try {
        await database.query('INSERT INTO staff (username,password_hash,role) VALUES ($1,$2,$3)', [username, passwordHash(password), newRole]);
      } catch (error) {
        if (error.code === '23505') throw new ApiError(409, 'Ese usuario ya existe.');
        throw error;
      }
      return { username, role: newRole };
    }
    const match = /^\/admin\/users\/([a-z0-9_.-]{3,64})\/(reset|disable|enable)$/.exec(path);
    if (method === 'POST' && match) {
      const [, username, action] = match;
      if (username === 'admin' && action === 'disable') {
        throw new ApiError(400, 'No puedes desactivar la cuenta principal.');
      }
      let password = null;
      if (action === 'reset') {
        const { password: rawPassword } = await readBody(request);
        if (typeof rawPassword !== 'string' || rawPassword.trim().length < 8 || rawPassword.length > 128) {
          throw new ApiError(400, 'La contraseña debe tener entre 8 y 128 caracteres.');
        }
        password = rawPassword.trim();
      }
      const result = action === 'reset'
        ? await database.query('UPDATE staff SET password_hash=$2, enabled=true WHERE username=$1', [username, passwordHash(password)])
        : action === 'enable'
        ? await database.query('UPDATE staff SET enabled=true WHERE username=$1', [username])
        : await database.query('UPDATE staff SET enabled=false WHERE username=$1', [username]);
      if (!result.rowCount) throw new ApiError(404, 'No encontramos ese usuario.');
      if (action === 'reset') {
        await database.query(
          'DELETE FROM staff_sessions WHERE username=$1 AND token_hash<>$2',
          [username, digest(bearer(request))],
        );
      } else if (action === 'disable') {
        await database.query('DELETE FROM staff_sessions WHERE username=$1', [username]);
      }
      return { username };
    }
  }
  if (method === 'GET' && path === '/healthz') {
    await database.query('SELECT 1 FROM staff LIMIT 1');
    return { ok: true };
  }
  if (method === 'POST' && path === '/staff/login') {
    const { username, password, profile } = await readBody(request);
    if (typeof username !== 'string' || username.trim().length > 64 ||
        typeof password !== 'string' || password.length > 256) {
      throw new ApiError(400, 'Ingresa usuario y contraseña.');
    }
    const markSuccess = canAttempt(request.socket.remoteAddress, username.trim());
    if (!markSuccess) throw new ApiError(429, 'Demasiados intentos. Espera unos minutos e intenta de nuevo.');
    const { rows } = await database.query(
      `SELECT staff.*, COALESCE(roster.working, true) AS "onShift"
       FROM staff
       LEFT JOIN staff_shift_roster roster ON roster.username=staff.username
         AND roster.shift_date=(now() AT TIME ZONE 'America/Santiago')::date
       WHERE staff.username = $1 AND staff.enabled`, [username.trim()],
    );
    const account = rows[0];
    const role = account?.role === 'staff' ? 'waiter' : account?.role;
    if (!['admin', 'kitchen', 'waiter', 'cashier'].includes(role) || profile !== role) {
      throw new ApiError(403, 'El perfil elegido no corresponde a esta cuenta.');
    }
    if (!verifyPassword(password, account?.password_hash)) {
      throw new ApiError(401, 'Usuario o contraseña incorrectos.');
    }
    if (role !== 'admin' && !account.onShift) {
      throw new ApiError(403, 'Tu perfil no está activado para la jornada de hoy. Contacta a administración.');
    }
    const session = token();
    const { rowCount } = await database.query(
      `INSERT INTO staff_sessions (token_hash, username)
       SELECT $1, username FROM staff WHERE username = $2 AND enabled AND password_hash = $3`,
      [digest(session), account.username, account.password_hash],
    );
    if (!rowCount) throw new ApiError(401, 'La cuenta cambió. Inicia sesión nuevamente.');
    markSuccess();
    return { session, role };
  }
  if (method === 'POST' && path === '/guest/session') {
    const { qrToken, tableToken } = await readBody(request);
    if (tableToken !== undefined) {
      if (typeof tableToken !== 'string' || !/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(tableToken)) {
        throw new ApiError(400, 'QR de mesa inválido.');
      }
      const session = token();
      const { visitId, created } = await transaction(database, async client => {
        const { rows: tables } = await client.query(
          'SELECT id FROM dining_tables WHERE qr_token = $1 FOR UPDATE', [tableToken],
        );
        if (!tables.length) throw new ApiError(404, 'Esta mesa no está disponible.');
        const tableId = tables[0].id;
        const { rows: visits } = await client.query(
          "SELECT id FROM visits WHERE table_id = $1 AND status <> 'closed' FOR UPDATE", [tableId],
        );
        let visitId = visits[0]?.id;
        if (!visitId) {
          visitId = randomUUID();
          await client.query('INSERT INTO visits (id, table_id, qr_token) VALUES ($1,$2,$3)', [visitId, tableId, token()]);
          await assignVisitWaiter(client, visitId);
        }
        await client.query('INSERT INTO guest_sessions (token_hash, visit_id) VALUES ($1,$2)', [digest(session), visitId]);
        return { visitId, created: !visits.length };
      });
      if (created) notifyOrders(visitId);
      return { session };
    }
    if (typeof qrToken !== 'string') throw new ApiError(400, 'QR inválido.');
    const session = token();
    const { rowCount } = await database.query(
      `INSERT INTO guest_sessions (token_hash, visit_id)
       SELECT $1, id FROM visits WHERE qr_token = $2 AND status <> 'closed'`,
      [digest(session), qrToken],
    );
    if (!rowCount) throw new ApiError(404, 'Esta visita ya no está disponible.');
    return { session };
  }
  if (method === 'GET' && path === '/guest/visit') {
    const { label, status } = await guestVisit(database, digest(bearer(request)));
    return { label, status };
  }
  if (method === 'GET' && path === '/guest/catalog') {
    const visit = await guestVisit(database, digest(bearer(request)));
    const { rows } = await database.query(`SELECT id, name, category, price, available, allergens, description, ${productPhoto} FROM products WHERE available ORDER BY name, id`);
    const [summary] = await visitSummary(database, visit.id);
    return { products: rows, summary };
  }
  if (path === '/admin/discounts') {
    const { role } = await staffAccount(request);
    if (role !== 'admin') throw new ApiError(403, 'Solo el encargado puede hacer esto.');
    if (method === 'GET') {
      const { rows } = await database.query(
        `SELECT code, percent, starts_on::text AS "startsOn", ends_on::text AS "endsOn", active
         FROM discount_codes ORDER BY code`,
      );
      return { discounts: rows };
    }
    if (method === 'POST') return administerDiscount(database, await readBody(request));
  }
  if (method === 'POST' && path === '/guest/discount') {
    const { code } = await readBody(request);
    const visit = await guestVisit(database, digest(bearer(request)));
    const discount = await discountFor(database, visit, normalizeCode(code));
    const [summary] = await visitSummary(database, visit.id);
    return { ...discount, summary };
  }
  const guestActionRoute = /^\/guest\/(call|bill)$/.exec(path);
  if (method === 'POST' && guestActionRoute) {
    const result = await guestAction(database, digest(bearer(request)), guestActionRoute[1], await readBody(request));
    notifyOrders(result.id);
    if (result.billRequested) notifyStaff('bill_requested', {
      ...result, visitId: result.id, body: `${result.table} · El cliente pidió la cuenta.`,
    });
    if (result.callId != null) notifyStaff('waiter_called', {
      id: result.callId, table: result.table, visitId: result.id,
      body: `${result.table} · El cliente necesita asistencia.`,
    });
    return {};
  }
  const staffActionRoute = /^\/staff\/visits\/([a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})\/(attend|review|reopen|pay)$/i.exec(path);
  if (method === 'GET' && path === '/admin/payment-history') {
    const { role } = await staffAccount(request);
    if (!['admin', 'cashier'].includes(role)) throw new ApiError(403, 'Solo caja o administración puede ver pagos.');
    const before = url.searchParams.get('before');
    if (before !== null && !uuidPattern.test(before)) throw new ApiError(400, 'Página de historial inválida.');
    const pageSize = 30;
    const { rows } = await database.query(
      `SELECT visits.id, label, bill_total::float8 AS total, bill_method AS method, paid_at AS "paidAt", paid_by AS "paidBy"
       FROM visits JOIN dining_tables ON dining_tables.id = visits.table_id
       WHERE paid_at IS NOT NULL AND ($1::uuid IS NULL OR (paid_at, visits.id) <
         (SELECT paid_at, id FROM visits WHERE id = $1 AND paid_at IS NOT NULL))
       ORDER BY paid_at DESC, visits.id DESC LIMIT $2`, [before, pageSize + 1],
    );
    return { payments: rows.slice(0, pageSize), next: rows.length > pageSize ? rows[pageSize - 1].id : null };
  }
  if (method === 'GET' && path === '/staff/cashier/analytics') {
    const { role } = await staffAccount(request);
    if (!['admin', 'cashier'].includes(role)) throw new ApiError(403, 'Solo caja o administración puede ver estadísticas.');
    const period = url.searchParams.get('period') ?? 'month';
    if (!['today', 'week', 'month', '30d', '90d', '180d', '365d'].includes(period)) throw new ApiError(400, 'Periodo de estadísticas inválido.');
    const bounds = `WITH local_clock AS (
      SELECT now() AS db_now,
        date_trunc('day', now() AT TIME ZONE 'America/Santiago') AT TIME ZONE 'America/Santiago' AS today_start,
        date_trunc('week', now() AT TIME ZONE 'America/Santiago') AT TIME ZONE 'America/Santiago' AS week_start,
        date_trunc('month', now() AT TIME ZONE 'America/Santiago') AT TIME ZONE 'America/Santiago' AS month_start
    ), selected AS (
      SELECT CASE $1 WHEN 'today' THEN today_start WHEN 'week' THEN week_start
        WHEN 'month' THEN month_start
        WHEN '30d' THEN db_now - interval '30 days'
        WHEN '90d' THEN db_now - interval '3 months'
        WHEN '180d' THEN db_now - interval '6 months'
        ELSE db_now - interval '12 months' END AS start_at,
        db_now AS end_at FROM local_clock
    )`;
    const monthlyTrend = ['90d', '180d', '365d'].includes(period);
    const trendQuery = monthlyTrend
      ? `WITH local_clock AS (
          SELECT now() AS db_now,
            now() AT TIME ZONE 'America/Santiago' AS local_now,
            date_trunc('month', now() AT TIME ZONE 'America/Santiago') AS month_start
        ), months AS (
          SELECT month::date AS month FROM local_clock, generate_series(
            month_start - CASE $1 WHEN '90d' THEN interval '3 months'
              WHEN '180d' THEN interval '6 months' ELSE interval '12 months' END,
            month_start, interval '1 month'
          ) AS generated(month)
        ) SELECT to_char(months.month, 'YYYY-MM') AS day,
          COALESCE(SUM(visits.bill_total), 0)::float8 AS total, COUNT(visits.id)::integer AS count
        FROM months LEFT JOIN visits ON visits.paid_at IS NOT NULL
          AND visits.paid_at >= (SELECT db_now - CASE $1 WHEN '90d' THEN interval '3 months'
            WHEN '180d' THEN interval '6 months' ELSE interval '12 months' END FROM local_clock)
          AND visits.paid_at < (SELECT db_now FROM local_clock)
          AND date_trunc('month', visits.paid_at AT TIME ZONE 'America/Santiago') = months.month
        GROUP BY months.month ORDER BY months.month`
      : `WITH days AS (
          SELECT day::date AS day FROM generate_series(
            (now() AT TIME ZONE 'America/Santiago')::date - 29,
            (now() AT TIME ZONE 'America/Santiago')::date, interval '1 day'
          ) AS generated(day)
        ) SELECT days.day::text AS day, COALESCE(SUM(visits.bill_total), 0)::float8 AS total,
          COUNT(visits.id)::integer AS count
        FROM days LEFT JOIN visits ON visits.paid_at IS NOT NULL
          AND (visits.paid_at AT TIME ZONE 'America/Santiago')::date = days.day
        GROUP BY days.day ORDER BY days.day`;
    const [summaryResult, trendResult, salesResult, tablesResult, kitchenResult, serviceResult, billTimingResult, stockoutsResult, productsResult, usageResult, methodsResult] = await Promise.all([
      database.query(`WITH local_clock AS (
        SELECT now() AS db_now,
          date_trunc('day', now() AT TIME ZONE 'America/Santiago') AT TIME ZONE 'America/Santiago' AS today_start,
          date_trunc('week', now() AT TIME ZONE 'America/Santiago') AT TIME ZONE 'America/Santiago' AS week_start,
          date_trunc('month', now() AT TIME ZONE 'America/Santiago') AT TIME ZONE 'America/Santiago' AS month_start
        ) SELECT
          COALESCE(SUM(bill_total) FILTER (WHERE paid_at >= today_start), 0)::float8 AS "todayTotal",
          COUNT(*) FILTER (WHERE paid_at >= today_start)::integer AS "todayCount",
          COALESCE(SUM(bill_total) FILTER (WHERE paid_at >= today_start - interval '7 days'
            AND paid_at < today_start - interval '7 days' + (db_now - today_start)), 0)::float8 AS "sameDayLastWeekTotal",
          COALESCE(SUM(bill_total) FILTER (WHERE paid_at >= week_start), 0)::float8 AS "weekTotal",
          COUNT(*) FILTER (WHERE paid_at >= week_start)::integer AS "weekCount",
          COALESCE(SUM(bill_total) FILTER (WHERE paid_at >= month_start), 0)::float8 AS "monthTotal",
          COUNT(*) FILTER (WHERE paid_at >= month_start)::integer AS "monthCount",
          COALESCE(AVG(bill_total) FILTER (WHERE paid_at >= month_start), 0)::float8 AS "monthAverage",
          COALESCE(SUM(bill_total) FILTER (WHERE paid_at >= week_start - interval '7 days'
            AND paid_at < LEAST(week_start, week_start - interval '7 days' + (db_now - week_start))), 0)::float8 AS "previousWeekTotal",
          COALESCE(SUM(bill_total) FILTER (WHERE paid_at >= month_start - interval '1 month'
            AND paid_at < LEAST(month_start, month_start - interval '1 month' + (db_now - month_start))), 0)::float8 AS "previousMonthTotal"
        FROM visits CROSS JOIN local_clock WHERE paid_at IS NOT NULL`),
      database.query(trendQuery, monthlyTrend ? [period] : []),
      database.query(`${bounds}
        SELECT COALESCE(SUM(bill_total), 0)::float8 AS total, COUNT(*)::integer AS count,
          COALESCE(AVG(bill_total), 0)::float8 AS average
        FROM visits CROSS JOIN selected
        WHERE paid_at >= selected.start_at AND paid_at < selected.end_at`, [period]),
      database.query(`${bounds}
        SELECT dining_tables.label, COALESCE(SUM(visits.bill_total), 0)::float8 AS total,
          COUNT(visits.id)::integer AS visits,
          COALESCE(AVG(visits.bill_total), 0)::float8 AS average
        FROM dining_tables CROSS JOIN selected
        LEFT JOIN visits ON visits.table_id = dining_tables.id
          AND visits.paid_at >= selected.start_at AND visits.paid_at < selected.end_at
        GROUP BY dining_tables.id, dining_tables.label
        HAVING COUNT(visits.id) > 0
        ORDER BY total DESC, visits DESC, dining_tables.label` , [period]),
      database.query(`${bounds}
        SELECT COUNT(*) FILTER (WHERE orders.ready_at IS NOT NULL)::integer AS completed,
          COUNT(*) FILTER (WHERE orders.ready_at IS NULL)::integer AS pending,
          COALESCE(AVG(EXTRACT(EPOCH FROM (orders.ready_at - orders.created_at)))
            FILTER (WHERE orders.ready_at > orders.created_at), 0)::float8 AS "avgTotalSeconds",
          COALESCE(AVG(EXTRACT(EPOCH FROM (orders.started_at - orders.created_at)))
            FILTER (WHERE orders.started_at > orders.created_at), 0)::float8 AS "avgWaitSeconds",
          COALESCE(AVG(EXTRACT(EPOCH FROM (orders.ready_at - orders.started_at)))
            FILTER (WHERE orders.ready_at > orders.started_at), 0)::float8 AS "avgPreparationSeconds",
          COALESCE(AVG(EXTRACT(EPOCH FROM (orders.delivered_at - orders.ready_at)))
            FILTER (WHERE orders.delivered_at > orders.ready_at), 0)::float8 AS "avgDeliverySeconds"
        FROM orders CROSS JOIN selected
        WHERE orders.created_at >= selected.start_at AND orders.created_at < selected.end_at`, [period]),
      database.query(`${bounds}
        SELECT COUNT(*) FILTER (WHERE attended_at IS NOT NULL)::integer AS attended,
          COUNT(*) FILTER (WHERE attended_at IS NULL)::integer AS pending,
          COALESCE(AVG(EXTRACT(EPOCH FROM (attended_at - requested_at)))
            FILTER (WHERE attended_at IS NOT NULL), 0)::float8 AS "avgResponseSeconds"
        FROM waiter_calls CROSS JOIN selected
        WHERE requested_at >= selected.start_at AND requested_at < selected.end_at`, [period]),
      database.query(`${bounds}
        SELECT COUNT(*) FILTER (WHERE bill_requested_at IS NOT NULL)::integer AS completed,
          COALESCE(AVG(EXTRACT(EPOCH FROM (paid_at - bill_requested_at)))
            FILTER (WHERE bill_requested_at IS NOT NULL), 0)::float8 AS "avgBillToPaymentSeconds",
          COALESCE(AVG(EXTRACT(EPOCH FROM (paid_at - opened_at))), 0)::float8 AS "avgVisitSeconds"
        FROM visits CROSS JOIN selected
        WHERE paid_at >= selected.start_at AND paid_at < selected.end_at`, [period]),
      database.query(`${bounds}
        SELECT COUNT(*)::integer AS reported,
          COUNT(*) FILTER (WHERE resolved_at IS NULL)::integer AS pending,
          COALESCE(AVG(EXTRACT(EPOCH FROM (resolved_at - reported_at)))
            FILTER (WHERE resolved_at IS NOT NULL), 0)::float8 AS "avgResolveSeconds"
        FROM kitchen_stockouts CROSS JOIN selected
        WHERE reported_at >= selected.start_at AND reported_at < selected.end_at`, [period]),
      database.query(`${bounds}
        SELECT line->>'name' AS name,
          SUM((line->>'quantity')::integer)::integer AS quantity,
          SUM((line->>'quantity')::integer * (line->>'price')::numeric)::float8 AS revenue
        FROM orders CROSS JOIN selected
        CROSS JOIN LATERAL jsonb_array_elements(orders.lines) AS item(line)
        WHERE orders.created_at >= selected.start_at AND orders.created_at < selected.end_at
        GROUP BY line->>'name' ORDER BY quantity DESC, revenue DESC LIMIT 10`, [period]),
      database.query(`${bounds}
        SELECT COUNT(*) FILTER (WHERE guest_session_hash IS NOT NULL)::integer AS "guestOrders",
          COUNT(*) FILTER (WHERE created_by IS NOT NULL)::integer AS "staffOrders",
          COUNT(*)::integer AS "totalOrders"
        FROM orders CROSS JOIN selected
        WHERE orders.created_at >= selected.start_at AND orders.created_at < selected.end_at`, [period]),
      database.query(`${bounds}
        SELECT bill_method AS method, COUNT(*)::integer AS count,
          COALESCE(SUM(bill_total), 0)::float8 AS total
        FROM visits CROSS JOIN selected
        WHERE paid_at >= selected.start_at AND paid_at < selected.end_at
        GROUP BY bill_method ORDER BY total DESC`, [period]),
    ]);
    return {
      summary: summaryResult.rows[0],
      trend: trendResult.rows,
      selectedSales: salesResult.rows[0],
      tables: tablesResult.rows,
      kitchen: kitchenResult.rows[0],
      stockouts: stockoutsResult.rows[0],
      service: serviceResult.rows[0],
      billTiming: billTimingResult.rows[0],
      products: productsResult.rows,
      usage: usageResult.rows[0],
      methods: methodsResult.rows,
      period,
      trendUnit: monthlyTrend ? 'month' : 'day',
    };
  }
  const paymentRoute = /^\/staff\/visits\/([a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})\/payment$/i.exec(path);
  if (method === 'GET' && paymentRoute) {
    const { role } = await staffAccount(request);
    if (!['admin', 'cashier'].includes(role)) throw new ApiError(403, 'Solo caja o administrador puede ver pagos.');
    const { rows } = await database.query(
      `SELECT label, bill_total::float8 AS total, bill_method AS method, paid_at AS "paidAt",
        paid_by AS "paidBy", discount_code AS code, discount_percent AS percent
       FROM visits JOIN dining_tables ON dining_tables.id = visits.table_id
       WHERE visits.id = $1 AND paid_at IS NOT NULL`, [paymentRoute[1]],
    );
    if (!rows.length) throw new ApiError(404, 'Este pago ya no está disponible.');
    const { orders } = await listOrders(database, paymentRoute[1], { includePaid: true });
    return { payment: rows[0], orders };
  }
  if (method === 'POST' && staffActionRoute) {
    const { username, role } = await staffAccount(request);
    const [, visitId, action] = staffActionRoute;
    const allowed = ({ attend: ['admin', 'waiter'], review: ['admin', 'waiter'], reopen: ['admin', 'cashier', 'waiter'], pay: ['admin', 'cashier', 'waiter'] })[action.toLowerCase()];
    if (!allowed.includes(role)) throw new ApiError(403, 'Tu perfil no puede realizar esta acción.');
    const payment = await staffVisitAction(database, visitId, action.toLowerCase(), await readBody(request), username);
    if (payment?.total != null) notifyStaff('payment_confirmed', {
      ...payment,
      body: `${payment.table} · ${payment.actor} cobró $${new Intl.NumberFormat('es-CL').format(payment.total)} (${({ cash: 'efectivo', card: 'tarjeta', transfer: 'transferencia' })[payment.method] ?? payment.method}). Mesa liberada.`,
    });
    if (payment && action.toLowerCase() === 'reopen') notifyStaff('bill_reopened', {
      ...payment, body: `${payment.table} · ${payment.actor} reabrió la cuenta.`,
    });
    if (payment?.total != null && action.toLowerCase() === 'pay') {
      await notifyGuests(
        visitId, 'visit_paid', visitId, 'Gracias por venir',
        'El pago fue registrado. Esperamos verte pronto.', 'notice',
        [180, 80, 180], `visit-paid-${visitId}`,
      );
    }
    if (action.toLowerCase() === 'pay') publishClose(visitId);
    else notifyOrders(visitId);
    return {};
  }
  if (method === 'GET' && path === '/guest/summary/pdf') {
    const { summary, orders } = await transaction(database, async client => {
      const visit = await guestVisit(client, digest(bearer(request)), true);
      const [summary] = await visitSummary(client, visit.id);
      const { orders } = await listOrders(client, visit.id);
      return { summary, orders };
    });
    return { pdf: await summaryPdf(summary, orders) };
  }
  if (method === 'GET' && path === '/guest/alerts/events') {
    const sessionHash = digest(bearer(request));
    const visit = await guestVisit(database, sessionHash);
    return orderEvents(response, sessionHash, visit.id, true);
  }
  if (method === 'GET' && (path === '/guest/orders' || path === '/guest/orders/events')) {
    const sessionHash = digest(bearer(request));
    const visit = await guestVisit(database, sessionHash);
    if (path.endsWith('/events')) return orderEvents(response, sessionHash, visit.id);
    const [summary] = await visitSummary(database, visit.id);
    if (!summary) throw new ApiError(401, 'Esta mesa ya se cerró. Escanea el QR otra vez para empezar.');
    return { ...await listOrders(database, visit.id), summary };
  }
  if (method === 'POST' && path === '/guest/orders') {
    const result = await confirmOrder(database, digest(bearer(request)), await readBody(request, 65536));
    notifyOrders(result.visitId);
    if (result.table) notifyStaff('new_order', result);
    return { id: result.id };
  }
  if (method === 'GET' && path === '/staff/alerts/events') {
    const { role, username } = await staffAccount(request);
    return orderEvents(response, digest(bearer(request)), undefined, true, role, username);
  }
  if (method === 'GET' && (path === '/staff/kitchen/queue' || path === '/staff/kitchen/queue/events')) {
    const { role } = await staffAccount(request);
    if (role !== 'kitchen') throw new ApiError(403, 'Este panel es exclusivo de cocina.');
    if (path.endsWith('/events')) return orderEvents(response, digest(bearer(request)), undefined, false, role);
    return listKitchenQueue(database);
  }
  if (method === 'GET' && path === '/staff/kitchen/products') {
    const { role } = await staffAccount(request);
    if (role !== 'kitchen') throw new ApiError(403, 'Solo cocina puede consultar disponibilidad.');
    const { rows } = await database.query('SELECT id, name, category, available FROM products ORDER BY category, name, id');
    return { products: rows };
  }
  if (method === 'GET' && (path === '/staff/kitchen/help' || path === '/staff/kitchen/help/events')) {
    const { role, username } = await staffAccount(request);
    if (!['admin', 'waiter'].includes(role)) throw new ApiError(403, 'Solo garzón o administración puede revisar avisos de cocina.');
    if (path.endsWith('/events')) return orderEvents(response, digest(bearer(request)), undefined, false, role);
    const { rows } = await database.query(
      `SELECT id, reason, details, order_id AS "orderId", table_label AS "table",
        requested_at AS "requestedAt", attended_at AS "attendedAt"
       FROM kitchen_calls
       WHERE resolved_at IS NULL AND (
         $1::text IS NULL OR order_id IS NULL OR EXISTS (
           SELECT 1 FROM orders o
           JOIN visit_staff_assignments a ON a.visit_id = o.visit_id
           WHERE o.id = kitchen_calls.order_id AND a.username = $1
         )
       )
       ORDER BY requested_at ASC, id ASC`,
      [role === 'waiter' ? username : null],
    );
    return { calls: rows };
  }
  const kitchenUnavailable = /^\/staff\/kitchen\/products\/([1-9][0-9]{0,8})\/unavailable$/.exec(path);
  if (method === 'POST' && kitchenUnavailable) {
    const { username, role } = await staffAccount(request);
    if (role !== 'kitchen') throw new ApiError(403, 'Solo cocina puede marcar un producto agotado.');
    const stockout = await transaction(database, async client => {
      const { rows } = await client.query(
        'UPDATE products SET available = false WHERE id = $1 AND available RETURNING id, name, category',
        [kitchenUnavailable[1]],
      );
      if (!rows.length) throw new ApiError(409, 'El producto ya no está disponible o cambió. Actualiza la lista.');
      const { rows: created } = await client.query(
        `INSERT INTO kitchen_stockouts (product_id, product_name, category, reported_by)
         VALUES ($1, $2, $3, $4) RETURNING id`,
        [rows[0].id, rows[0].name, rows[0].category, username],
      );
      return { ...rows[0], stockoutId: created[0].id };
    });
    publishEvent(JSON.stringify({ type: 'catalog_changed' }), listener => listener.alerts && listener.visitId != null);
    notifyStaff('product_unavailable', {
      id: stockout.stockoutId,
      table: 'Carta',
      body: `Cocina agotó ${stockout.name}.`,
    });
    notifyOrders(null);
    return { product: stockout };
  }
  const kitchenUndoUnavailable = /^\/staff\/kitchen\/products\/([1-9][0-9]{0,8})\/available$/.exec(path);
  if (method === 'POST' && kitchenUndoUnavailable) {
    const { role } = await staffAccount(request);
    if (role !== 'kitchen') throw new ApiError(403, 'Solo cocina puede deshacer un agotado.');
    const product = await transaction(database, async client => {
      const { rows: removed } = await client.query(
        `DELETE FROM kitchen_stockouts
         WHERE product_id = $1 AND resolved_at IS NULL AND reported_at > now() - interval '5 minutes'
         RETURNING id`,
        [kitchenUndoUnavailable[1]],
      );
      if (!removed.length) throw new ApiError(409, 'Pasaron más de 5 minutos. Pide a administración que lo habilite.');
      const { rows } = await client.query(
        'UPDATE products SET available = true WHERE id = $1 RETURNING id, name, category',
        [kitchenUndoUnavailable[1]],
      );
      return rows[0];
    });
    publishEvent(JSON.stringify({ type: 'catalog_changed' }), listener => listener.alerts && listener.visitId != null);
    notifyOrders(null);
    return { product };
  }
  if (method === 'GET' && (path === '/staff/kitchen/stockouts' || path === '/staff/kitchen/stockouts/events')) {
    const { role } = await staffAccount(request);
    if (!['admin', 'waiter', 'kitchen'].includes(role)) throw new ApiError(403, 'Este perfil no puede revisar productos agotados.');
    if (path.endsWith('/events')) return orderEvents(response, digest(bearer(request)));
    const { rows } = await database.query(
      `SELECT id, product_id AS "productId", product_name AS name, category,
        reported_by AS "reportedBy", reported_at AS "reportedAt",
        acknowledged_by AS "acknowledgedBy", acknowledged_at AS "acknowledgedAt"
       FROM kitchen_stockouts WHERE resolved_at IS NULL ORDER BY reported_at, id`,
    );
    return { stockouts: rows };
  }
  const kitchenStockout = /^\/staff\/kitchen\/stockouts\/([1-9][0-9]{0,8})$/.exec(path);
  if (method === 'GET' && kitchenStockout) {
    const { role } = await staffAccount(request);
    if (!['admin', 'waiter', 'kitchen'].includes(role)) throw new ApiError(403, 'Este perfil no puede ver este aviso.');
    const { rows } = await database.query(
      `SELECT id, product_id AS "productId", product_name AS name, category,
        reported_by AS "reportedBy", reported_at AS "reportedAt",
        acknowledged_by AS "acknowledgedBy", acknowledged_at AS "acknowledgedAt",
        resolved_at AS "resolvedAt"
       FROM kitchen_stockouts WHERE id = $1`, [kitchenStockout[1]],
    );
    if (!rows.length) throw new ApiError(404, 'Este aviso ya no está disponible.');
    return { stockout: rows[0] };
  }
  const stockoutAction = /^\/staff\/kitchen\/stockouts\/([1-9][0-9]{0,8})\/acknowledge$/.exec(path);
  if (method === 'POST' && stockoutAction) {
    const { username, role } = await staffAccount(request);
    if (!['admin', 'waiter'].includes(role)) throw new ApiError(403, 'Solo servicio puede confirmar este aviso.');
    const { rows } = await database.query(
      `UPDATE kitchen_stockouts SET acknowledged_by = COALESCE(acknowledged_by, $2),
        acknowledged_at = COALESCE(acknowledged_at, now())
       WHERE id = $1 AND resolved_at IS NULL RETURNING product_name AS name`, [stockoutAction[1], username],
    );
    if (!rows.length) throw new ApiError(409, 'El aviso ya fue resuelto.');
    notifyStaff('product_stockout_acknowledged', { id: stockoutAction[1], table: 'Carta', body: `${username} avisó al servicio que ${rows[0].name} está agotado.` });
    notifyOrders(null);
    return {};
  }
  if (method === 'POST' && path === '/staff/kitchen/help') {
    const { role } = await staffAccount(request);
    if (role !== 'kitchen') throw new ApiError(403, 'Solo cocina puede solicitar apoyo por este panel.');
    const call = await requestKitchenHelp(database, await readBody(request));
    const reasonLabels = { ingredient: 'Falta un ingrediente', clarification: 'Hay que aclarar un pedido', dish_issue: 'Problema con un plato', other: 'Otro motivo' };
    notifyStaff('kitchen_help', {
      id: call.id,
      table: call.table ?? 'Cocina',
      visitId: call.visitId,
      body: `${reasonLabels[call.reason]}${call.orderId ? ` · Pedido #${call.orderId}` : ''}${call.details ? ` · ${call.details}` : ''}`,
    });
    notifyOrders(null);
    return { call };
  }
  const kitchenCall = /^\/staff\/kitchen\/help\/([1-9][0-9]{0,8})(?:\/(attend|resolve))?$/.exec(path);
  if (kitchenCall && method === 'GET') {
    const { role } = await staffAccount(request);
    if (!['admin', 'waiter', 'kitchen'].includes(role)) throw new ApiError(403, 'Este perfil no puede ver este aviso.');
    const { rows } = await database.query(
      `SELECT id, reason, details, order_id AS "orderId", table_label AS "table",
        requested_at AS "requestedAt", attended_at AS "attendedAt", resolved_at AS "resolvedAt"
       FROM kitchen_calls WHERE id = $1`, [kitchenCall[1]],
    );
    if (!rows.length) throw new ApiError(404, 'Este aviso ya no está disponible.');
    return { call: rows[0] };
  }
  if (kitchenCall && method === 'POST' && kitchenCall[2]) {
    const { role, username } = await staffAccount(request);
    const action = kitchenCall[2];
    if ((action === 'attend' && !['admin', 'waiter'].includes(role)) ||
        (action === 'resolve' && role !== 'kitchen')) {
      throw new ApiError(403, 'Tu perfil no puede actualizar este aviso.');
    }
    const column = action === 'attend' ? 'attended_at' : 'resolved_at';
    const { rows } = await database.query(
      `UPDATE kitchen_calls SET ${column} = COALESCE(${column}, now()) WHERE id = $1 AND resolved_at IS NULL
       RETURNING id, table_label AS table, order_id AS "orderId"`,
      [kitchenCall[1]],
    );
    if (!rows.length) throw new ApiError(409, 'Este aviso ya fue resuelto.');
    if (action === 'attend') notifyStaff('kitchen_help_acknowledged', {
      id: rows[0].id, table: rows[0].table ?? 'Cocina',
      body: `${username} va a cocina${rows[0].orderId ? ` · Pedido #${rows[0].orderId}` : ''}.`,
    });
    notifyOrders(null);
    return {};
  }
  if (method === 'GET' && (path === '/staff/orders' || path === '/staff/orders/events')) {
    const { role, username } = await staffAccount(request);
    if (!['admin', 'waiter', 'cashier'].includes(role)) throw new ApiError(403, 'Este panel es exclusivo de servicio y caja.');
    if (path.endsWith('/events')) return orderEvents(response, digest(bearer(request)), undefined, false, role);
    const assignedTo = role === 'waiter' ? username : null;
    return {
      ...await listOrders(database, null, { assignedTo }),
      visits: await visitSummary(database, null, assignedTo),
    };
  }
  if (method === 'GET' && path === '/staff/catalog') {
    const { role } = await staffAccount(request);
    if (!['admin', 'waiter'].includes(role)) throw new ApiError(403, 'Solo servicio puede consultar la carta para tomar pedidos.');
    const { rows } = await database.query(
      `SELECT id, name, category, price, allergens, description, ${productPhoto} FROM products WHERE available ORDER BY category, name, id`,
    );
    return { products: rows };
  }
  const staffOrderRoute = /^\/staff\/visits\/([a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})\/orders$/i.exec(path);
  if (method === 'POST' && staffOrderRoute) {
    const { username, role } = await staffAccount(request);
    if (!['admin', 'waiter'].includes(role)) throw new ApiError(403, 'Solo servicio puede ingresar pedidos en una mesa.');
    const order = await confirmStaffOrder(database, username, staffOrderRoute[1], await readBody(request, 65536));
    notifyOrders(order.visitId);
    notifyStaff('new_order', {
      id: order.id,
      table: order.table,
      body: `${order.table} · Pedido #${order.id} ingresado por el personal.`,
    });
    return { id: order.id };
  }
  const orderAction = /^\/staff\/orders\/([1-9][0-9]{0,8})\/advance$/.exec(path);
  if (method === 'POST' && orderAction) {
    const { role, username } = await staffAccount(request);
    const { status } = await readBody(request);
    const allowed = role === 'admin' || (role === 'kitchen' && ['received', 'preparing'].includes(status)) || (role === 'waiter' && status === 'ready');
    if (!allowed) throw new ApiError(403, 'Tu perfil no puede cambiar este estado del pedido.');
    const result = await advanceOrder(database, orderAction[1], status, username);
    notifyOrders(result.visitId);
    if (result.status === 'preparing') {
      await notifyGuests(
        result.visitId, 'order_preparing', result.id,
        'Tu pedido está en preparación',
        `Mesa ${result.table} · El pedido #${result.id} ya está en cocina.`,
        'preparing', [120, 70, 180], `preparing-${result.id}`,
      );
    }
    if (result.status === 'ready') {
      await notifyGuests(
        result.visitId, 'order_ready', result.id,
        'Tu pedido está listo',
        `Mesa ${result.table} · El pedido #${result.id} está listo para llevar.`,
        'ready', [160, 80, 220], `ready-${result.id}`,
      );
      notifyStaff('order_ready_for_pickup', {
        id: result.id,
        table: result.table,
        visitId: result.visitId,
        body: `${result.table} · Pedido #${result.id} está listo para retirar.`,
      });
    }
    return {};
  }
  const undoReady = /^\/staff\/kitchen\/orders\/([1-9][0-9]{0,8})\/undo-ready$/.exec(path);
  if (method === 'POST' && undoReady) {
    const { role } = await staffAccount(request);
    if (role !== 'kitchen') throw new ApiError(403, 'Solo cocina puede corregir este estado.');
    const result = await undoReadyOrder(database, undoReady[1]);
    notifyOrders(result.visitId);
    await notifyGuests(
      result.visitId, 'order_unready', result.id,
      'El pedido sigue en preparación',
      `Mesa ${result.table} · El pedido #${result.id} continúa en cocina.`,
      'preparing', [100, 60, 160], `unready-${result.id}`,
    );
    notifyStaff('order_unready', {
      id: result.id,
      table: result.table,
      visitId: result.visitId,
      body: `${result.table} · Pedido #${result.id} volvió a preparación.`,
    });
    return {};
  }
  const productPhotoRoute = /^\/admin\/products\/([1-9][0-9]{0,8})\/photo$/.exec(path);
  if (method === 'POST' && productPhotoRoute) {
    const { role } = await staffAccount(request);
    if (role !== 'admin') throw new ApiError(403, 'Solo el encargado puede hacer esto.');
    const { photo } = await readBody(request, Math.ceil(photoLimit * 4 / 3) + 1024);
    if (photo === null) {
      await database.query('DELETE FROM product_photos WHERE product_id = $1', [productPhotoRoute[1]]);
    } else {
      if (typeof photo !== 'string') throw new ApiError(400, 'Foto inválida.');
      const data = Buffer.from(photo, 'base64');
      const type = photoType(data);
      if (!type) throw new ApiError(400, 'Usa una foto JPG, PNG o WebP.');
      const { rowCount } = await database.query(
        `INSERT INTO product_photos (product_id, version, content_type, data)
         SELECT id, $2, $3, $4 FROM products WHERE id = $1
         ON CONFLICT (product_id) DO UPDATE
         SET version = EXCLUDED.version, content_type = EXCLUDED.content_type, data = EXCLUDED.data`,
        [productPhotoRoute[1], randomBytes(8).toString('hex'), type, data],
      );
      if (!rowCount) throw new ApiError(404, 'Producto no disponible.');
    }
    publishEvent(JSON.stringify({ type: 'catalog_changed' }), listener => listener.alerts && listener.visitId != null);
    return {};
  }
  if (path === '/admin/products' || /^\/admin\/products\/[1-9][0-9]{0,8}$/.test(path)) {
    const { role } = await staffAccount(request);
    if (role !== 'admin') throw new ApiError(403, 'Solo el encargado puede hacer esto.');
    if (method === 'GET' && path === '/admin/products') {
      const { rows } = await database.query(`SELECT *, ${productPhoto} FROM products ORDER BY name, id`);
      return { products: rows };
    }
    if (method === 'POST') {
      const { name, category, price, available, kitchenNotes = '', allergens = '', description } = await readBody(request);
      if (typeof name !== 'string' || !name.trim() || name.trim().length > 120 ||
          !productCategories.includes(category) || !Number.isInteger(price) || price < 1 || price > 10000000 || typeof available !== 'boolean' ||
          typeof kitchenNotes !== 'string' || kitchenNotes.length > 300 || typeof allergens !== 'string' || allergens.length > 160) {
        throw new ApiError(400, 'Revisa el nombre, la categoría, el precio y la disponibilidad.');
      }
      if (description !== undefined && (typeof description !== 'string' || description.trim().length > 300)) {
        throw new ApiError(400, 'La descripción puede tener hasta 300 caracteres.');
      }
      // Apps installed before descriptions existed omit the field; keep what is saved.
      const values = [name.trim(), category, price, available, kitchenNotes.trim(), allergens.trim(), description?.trim() ?? null];
      const query = path === '/admin/products'
        ? await database.query("INSERT INTO products (name, category, price, available, kitchen_notes, allergens, description) VALUES ($1, $2, $3, $4, $5, $6, COALESCE($7, '')) RETURNING id", values)
        : await database.query('UPDATE products SET name = $1, category = $2, price = $3, available = $4, kitchen_notes = $5, allergens = $6, description = COALESCE($7, description) WHERE id = $8 RETURNING id', [...values, path.split('/').at(-1)]);
      if (!query.rowCount) throw new ApiError(404, 'Producto no disponible.');
      if (available && path !== '/admin/products') {
        await database.query('UPDATE kitchen_stockouts SET resolved_at = COALESCE(resolved_at, now()) WHERE product_id = $1 AND resolved_at IS NULL', [query.rows[0].id]);
      }
      publishEvent(JSON.stringify({ type: 'catalog_changed' }), listener => listener.alerts && listener.visitId != null);
      notifyOrders(null);
      return query.rows[0];
    }
  }
  if (method === 'GET' && (path === '/staff/tables' || path === '/staff/tables/events')) {
    const { role, username } = await staffAccount(request);
    if (path.endsWith('/events')) return orderEvents(response, digest(bearer(request)));
    if (role === 'kitchen') return { role, tables: [] };
    const { rows } = await database.query(
      `SELECT dining_tables.id, label, dining_tables.qr_token AS table_token,
        visits.id AS "visitId", visits.status, visits.qr_token, visits.review,
        visit_staff_assignments.username AS "assignedWaiter",
        COALESCE(order_stats."orderCount", 0)::integer AS "orderCount",
        COALESCE(order_stats."readyCount", 0)::integer AS "readyCount",
        COALESCE(order_stats."inProgressCount", 0)::integer AS "inProgressCount",
        COALESCE(order_stats."pendingDelivery", 0)::integer AS "pendingDelivery",
        COALESCE(call_stats."callCount", 0)::integer AS "callCount"
       FROM dining_tables
       LEFT JOIN visits ON visits.table_id = dining_tables.id AND visits.status <> 'closed'
       LEFT JOIN visit_staff_assignments ON visit_staff_assignments.visit_id = visits.id
       LEFT JOIN LATERAL (
         SELECT COUNT(*) AS "orderCount",
           COUNT(*) FILTER (WHERE status = 'ready') AS "readyCount",
           COUNT(*) FILTER (WHERE status IN ('received', 'preparing')) AS "inProgressCount",
           COUNT(*) FILTER (WHERE status <> 'delivered') AS "pendingDelivery"
         FROM orders WHERE visit_id = visits.id
       ) order_stats ON true
       LEFT JOIN LATERAL (
         SELECT COUNT(*) AS "callCount" FROM waiter_calls
         WHERE visit_id = visits.id AND attended_at IS NULL
       ) call_stats ON true
       ORDER BY dining_tables.id`,
    );
    const { rows: pending } = await database.query(
      `SELECT
         (SELECT COUNT(*) FROM kitchen_calls
          WHERE resolved_at IS NULL AND attended_at IS NULL
            AND ($1::text IS NULL OR order_id IS NULL OR EXISTS (
              SELECT 1 FROM orders o
              JOIN visit_staff_assignments a ON a.visit_id = o.visit_id
              WHERE o.id = kitchen_calls.order_id AND a.username = $1
            )))::integer AS "kitchenHelp",
         (SELECT COUNT(*) FROM kitchen_stockouts
          WHERE resolved_at IS NULL
            AND ($2::boolean OR acknowledged_at IS NULL))::integer AS stockouts,
         (SELECT COUNT(*) FROM staff_shift_notes
          WHERE kind='incident' AND resolved_at IS NULL
            AND $2::boolean)::integer AS incidents`,
      [role === 'waiter' ? username : null, role === 'admin'],
    );
    return {
      role,
      username,
      pendingAlerts: pending[0],
      tables: rows.map(({ qr_token, table_token, ...table }) => ({
        ...table,
        qrUrl: qr_token ? qrUrl(qr_token) : null,
        tableQrUrl: qrUrl(table_token, 'mesa'),
      })),
    };
  }
  const visitAction = /^\/staff\/tables\/([1-9][0-9]{0,8})\/(open|close)$/.exec(path);
  if (method === 'POST' && visitAction) {
    const { role } = await staffAccount(request);
    const [, tableId, action] = visitAction;
    if (action === 'open' && !['admin', 'waiter'].includes(role)) throw new ApiError(403, 'Solo garzón o administrador puede abrir mesas.');
    if (action === 'close' && !['admin', 'cashier'].includes(role)) throw new ApiError(403, 'Solo caja o administrador puede cerrar mesas.');
    if (action === 'close') {
      const { visitId } = await readBody(request);
      if (typeof visitId !== 'string' || !/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(visitId)) {
        throw new ApiError(400, 'No encontramos esta mesa. Actualiza la lista.');
      }
      const { rowCount } = await database.query(
        "UPDATE visits SET status = 'closed' WHERE table_id = $1 AND id = $2 AND status = 'paid'",
        [tableId, visitId],
      );
      if (!rowCount) throw new ApiError(409, 'La mesa requiere un pago confirmado.');
      publishClose(visitId);
      return {};
    }
    const { rows } = await transaction(database, async client => {
      await client.query('SELECT id FROM dining_tables WHERE id = $1 FOR UPDATE', [tableId]);
      const result = await client.query(
        `INSERT INTO visits (id, table_id, qr_token)
         SELECT $1, id, $2 FROM dining_tables WHERE id = $3
         ON CONFLICT (table_id) WHERE status <> 'closed' DO NOTHING RETURNING id, qr_token`,
        [randomUUID(), token(), tableId],
      );
      if (result.rows.length) await assignVisitWaiter(client, result.rows[0].id);
      return result;
    });
    if (!rows.length) throw new ApiError(409, 'La mesa no existe o ya tiene una visita activa.');
    notifyOrders(rows[0].id);
    return { qrUrl: qrUrl(rows[0].qr_token) };
  }
  if (method === 'POST' && path === '/staff/logout') {
    const sessionHash = digest(bearer(request));
    await database.query('DELETE FROM staff_sessions WHERE token_hash = $1', [sessionHash]);
    for (const listener of listeners) {
      if (listener.sessionHash === sessionHash) listener.response.end();
    }
    return {};
  }
  throw new ApiError(404, 'Ruta no disponible.');
}

createServer(async (request, response) => {
  response.setHeader('Vary', 'Origin');
  response.setHeader('Cache-Control', 'no-store');
  response.setHeader('Referrer-Policy', 'no-referrer');
  response.setHeader('X-Content-Type-Options', 'nosniff');
  if (request.headers.origin === origin.origin) {
    response.setHeader('Access-Control-Allow-Origin', origin.origin);
    response.setHeader('Access-Control-Allow-Headers', 'Content-Type, Authorization');
    response.setHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  }
  if (request.method === 'OPTIONS') return response.writeHead(204).end();
  try {
    if (await serveWeb(request, response)) return;
    response.setHeader('Content-Type', 'application/json; charset=utf-8');
    const result = await route(request, response);
    if (!response.headersSent && !response.destroyed) response.end(JSON.stringify(result));
  } catch (error) {
    if (response.destroyed || response.headersSent) return;
    response.setHeader('Content-Type', 'application/json; charset=utf-8');
    response.statusCode = error instanceof ApiError ? error.status : 500;
    if (response.statusCode === 500) console.error(error.code ?? error.name);
    response.end(JSON.stringify({ error: response.statusCode === 500 ? 'Sin conexión con el restaurante. Intenta de nuevo.' : error.message }));
  }
}).listen(Number(process.env.PORT ?? 3000), listenHost);
