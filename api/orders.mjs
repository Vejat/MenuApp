import { digest } from './security.mjs';
import { ApiError, discountFor, guestVisit, normalizeCode, transaction } from './visit.mjs';

export async function listOrders(database, visitId, { includePaid = false, assignedTo = null } = {}) {
  const { rows } = await database.query(
    `SELECT orders.id, orders.visit_id AS "visitId", label AS "table", orders.status, total::float8 AS total,
      orders.created_by AS "createdBy", visit_staff_assignments.username AS "assignedWaiter",
      lines, created_at AS "createdAt", orders.ready_at AS "readyAt"
     FROM orders JOIN visits ON visits.id = orders.visit_id
     JOIN dining_tables ON dining_tables.id = visits.table_id
     LEFT JOIN visit_staff_assignments ON visit_staff_assignments.visit_id = visits.id
     WHERE ($1::uuid IS NULL OR orders.visit_id = $1)
       AND (visits.status <> 'closed' OR ($2 AND visits.id = $1 AND visits.paid_at IS NOT NULL))
       AND ($3::text IS NULL OR visit_staff_assignments.username = $3)
     ORDER BY orders.id DESC`, [visitId ?? null, includePaid, assignedTo],
  );
  return { orders: rows };
}

export async function confirmOrder(database, sessionHash, body) {
  if (typeof body.key !== 'string' || !/^[a-f0-9]{32}$/.test(body.key) ||
      !Array.isArray(body.lines) || body.lines.length < 1 || body.lines.length > 50) {
    throw new ApiError(400, 'Revisa los productos del carrito.');
  }
  const ids = new Set();
  const lines = body.lines.map(line => {
    if (!line || !Number.isInteger(line.id) || line.id < 1 || line.id > 2147483647 ||
        !Number.isInteger(line.quantity) || line.quantity < 1 || line.quantity > 99 ||
        !Number.isInteger(line.price) || line.price < 1 || line.price > 10000000 || ids.has(line.id) ||
        (line.customerNotes != null &&
          (typeof line.customerNotes !== 'string' || line.customerNotes.length > 500))) {
      throw new ApiError(400, 'Revisa las cantidades y precios del carrito.');
    }
    ids.add(line.id);
    const customerNotes = line.customerNotes?.trim() ?? '';
    return {
      id: line.id,
      quantity: line.quantity,
      price: line.price,
      ...(customerNotes ? { customerNotes } : {}),
    };
  }).sort((a, b) => a.id - b.id);
  const code = normalizeCode(body.code);
  const percent = body.percent ?? 0;
  if (!Number.isInteger(percent) || percent < 0 || percent > 100 || Boolean(code) !== (percent > 0)) {
    throw new ApiError(400, 'Revisa el descuento del carrito.');
  }
  // Keep replays from clients without a discount compatible with earlier orders.
  const requestHash = digest(JSON.stringify(code ? { lines, code, percent } : lines));
  return transaction(database, async client => {
    const visit = await guestVisit(client, sessionHash, true);
    const existing = await client.query(
      'SELECT id, request_hash FROM orders WHERE visit_id = $1 AND request_key = $2',
      [visit.id, body.key],
    );
    if (existing.rowCount) {
      if (existing.rows[0].request_hash !== requestHash) {
        throw new ApiError(409, 'Esta solicitud ya corresponde a otro pedido.');
      }
      return { id: existing.rows[0].id, visitId: visit.id };
    }
    if (visit.status !== 'open') throw new ApiError(409, 'Ya pediste la cuenta. Para pedir algo más, avísale al personal.');
    const discount = await discountFor(client, visit, code, true);
    if (discount.code !== code || discount.percent !== percent) {
      throw new ApiError(409, 'Cambió el descuento. Revisa el carrito.');
    }
    const { rows } = await client.query(
      'SELECT id, name, price, kitchen_notes, allergens FROM products WHERE id = ANY($1::integer[]) AND available ORDER BY id FOR SHARE',
      [[...ids]],
    );
    const products = new Map(rows.map(product => [product.id, product]));
    const snapshot = lines.map(line => {
      const product = products.get(line.id);
      if (!product || product.price !== line.price) {
        throw new ApiError(409, 'Un plato cambió de precio o se agotó. Revisa el carrito antes de enviar.');
      }
      return {
        ...line,
        name: product.name,
        kitchenNotes: product.kitchen_notes,
        allergens: product.allergens,
        customerNotes: line.customerNotes ?? '',
      };
    });
    const total = snapshot.reduce((sum, line) => sum + line.price * line.quantity, 0);
    const inserted = await client.query(
      'INSERT INTO orders (visit_id, request_key, request_hash, lines, total, guest_session_hash) VALUES ($1,$2,$3,$4,$5,$6) RETURNING id',
      [visit.id, body.key, requestHash, JSON.stringify(snapshot), total, sessionHash],
    );
    if (code && !visit.discount_code) {
      await client.query(
        'UPDATE visits SET discount_code = $2, discount_percent = $3 WHERE id = $1',
        [visit.id, code, percent],
      );
    }
    return { id: inserted.rows[0].id, visitId: visit.id, table: visit.label };
  });
}

export async function confirmStaffOrder(database, username, visitId, body) {
  if (typeof body.key !== 'string' || !/^[a-f0-9]{32}$/.test(body.key) ||
      !Array.isArray(body.lines) || body.lines.length < 1 || body.lines.length > 50) {
    throw new ApiError(400, 'Revisa los productos del pedido.');
  }
  const ids = new Set();
  const lines = body.lines.map(line => {
    if (!line || !Number.isInteger(line.id) || line.id < 1 || line.id > 2147483647 ||
        !Number.isInteger(line.quantity) || line.quantity < 1 || line.quantity > 99 ||
        !Number.isInteger(line.price) || line.price < 1 || line.price > 10000000 || ids.has(line.id) ||
        (line.customerNotes != null &&
          (typeof line.customerNotes !== 'string' || line.customerNotes.length > 500))) {
      throw new ApiError(400, 'Revisa las cantidades del pedido.');
    }
    ids.add(line.id);
    const customerNotes = line.customerNotes?.trim() ?? '';
    return { id: line.id, quantity: line.quantity, price: line.price, ...(customerNotes ? { customerNotes } : {}) };
  }).sort((a, b) => a.id - b.id);
  const requestHash = digest(JSON.stringify(lines));
  return transaction(database, async client => {
    const { rows: visits } = await client.query(
      `SELECT visits.id, visits.status, label FROM visits
       JOIN dining_tables ON dining_tables.id = visits.table_id
       WHERE visits.id = $1 FOR UPDATE OF visits`, [visitId],
    );
    const visit = visits[0];
    if (!visit) throw new ApiError(404, 'La mesa ya no está disponible.');
    const existing = await client.query(
      'SELECT id, request_hash FROM orders WHERE visit_id = $1 AND request_key = $2',
      [visit.id, body.key],
    );
    if (existing.rowCount) {
      if (existing.rows[0].request_hash !== requestHash) {
        throw new ApiError(409, 'Esta solicitud ya corresponde a otro pedido.');
      }
      return { id: existing.rows[0].id, visitId: visit.id, table: visit.label };
    }
    if (visit.status !== 'open') throw new ApiError(409, 'La cuenta ya fue solicitada. Reabre la mesa antes de agregar pedidos.');
    const { rows: available } = await client.query(
      'SELECT id, name, price, kitchen_notes, allergens FROM products WHERE id = ANY($1::integer[]) AND available ORDER BY id FOR SHARE',
      [[...ids]],
    );
    const products = new Map(available.map(product => [product.id, product]));
    const snapshot = lines.map(line => {
      const product = products.get(line.id);
      if (!product) throw new ApiError(409, 'Un producto se agotó o dejó de estar disponible. Actualiza el pedido.');
      if (product.price !== line.price) throw new ApiError(409, 'Cambió el precio de un producto. Actualiza el pedido antes de enviarlo.');
      return { ...line, price: product.price, name: product.name,
        kitchenNotes: product.kitchen_notes, allergens: product.allergens,
        customerNotes: line.customerNotes ?? '' };
    });
    const total = snapshot.reduce((sum, line) => sum + line.price * line.quantity, 0);
    const inserted = await client.query(
      `INSERT INTO orders (visit_id, request_key, request_hash, lines, total, created_by)
       VALUES ($1, $2, $3, $4, $5, $6) RETURNING id`,
      [visit.id, body.key, requestHash, JSON.stringify(snapshot), total, username],
    );
    return { id: inserted.rows[0].id, visitId: visit.id, table: visit.label };
  });
}

export async function advanceOrder(database, id, expected, username) {
  const next = new Map([['received', 'preparing'], ['preparing', 'ready'], ['ready', 'delivered']]).get(expected);
  if (!next) throw new ApiError(400, 'Estado de pedido inválido.');
  const { rows } = await database.query(
    `UPDATE orders SET status = $3,
       started_at = CASE WHEN $3 = 'preparing' THEN COALESCE(started_at, now()) ELSE started_at END,
       ready_at = CASE WHEN $3 = 'ready' THEN now() ELSE ready_at END,
       delivered_at = CASE WHEN $3 = 'delivered' THEN now() ELSE delivered_at END,
       started_by = CASE WHEN $3 = 'preparing' THEN COALESCE(started_by, $4) ELSE started_by END,
       ready_by = CASE WHEN $3 = 'ready' THEN $4 ELSE ready_by END,
       delivered_by = CASE WHEN $3 = 'delivered' THEN $4 ELSE delivered_by END
     FROM visits JOIN dining_tables ON dining_tables.id = visits.table_id
     WHERE orders.id = $1 AND orders.status = $2 AND visits.id = orders.visit_id
       AND visits.status <> 'closed'
     RETURNING orders.id, orders.visit_id AS "visitId", orders.guest_session_hash AS "guestSessionHash",
       label AS "table", orders.status`, [id, expected, next, username],
  );
  if (!rows.length) throw new ApiError(409, 'El pedido cambió. Revisa su estado actual.');
  return rows[0];
}

export async function listKitchenQueue(database) {
  const [orders, calls] = await Promise.all([
    database.query(
      `SELECT orders.id, orders.status, orders.lines, orders.created_at AS "createdAt",
        orders.started_at AS "startedAt", orders.ready_at AS "readyAt", label AS "table",
        visit_staff_assignments.username AS "assignedWaiter"
       FROM orders JOIN visits ON visits.id = orders.visit_id
       JOIN dining_tables ON dining_tables.id = visits.table_id
       LEFT JOIN visit_staff_assignments ON visit_staff_assignments.visit_id = visits.id
       WHERE visits.status <> 'closed' AND orders.status <> 'delivered'
       ORDER BY orders.created_at ASC, orders.id ASC`,
    ),
    database.query(
      `SELECT id, reason, details, order_id AS "orderId", table_label AS "table",
        requested_at AS "requestedAt", attended_at AS "attendedAt"
       FROM kitchen_calls WHERE resolved_at IS NULL ORDER BY requested_at ASC, id ASC`,
    ),
  ]);
  return { orders: orders.rows, calls: calls.rows };
}

export async function undoReadyOrder(database, id) {
  const { rows } = await database.query(
    `UPDATE orders SET status = 'preparing', ready_at = NULL
     FROM visits JOIN dining_tables ON dining_tables.id = visits.table_id
     WHERE orders.id = $1 AND orders.status = 'ready'
       AND orders.ready_at >= now() - interval '30 seconds'
       AND visits.id = orders.visit_id AND visits.status <> 'closed'
     RETURNING orders.id, orders.visit_id AS "visitId",
       orders.guest_session_hash AS "guestSessionHash", label AS "table", orders.status`, [id],
  );
  if (!rows.length) throw new ApiError(409, 'Ya no se puede deshacer. El pedido pudo haber sido retirado.');
  return rows[0];
}

export async function requestKitchenHelp(database, body) {
  const { reason, details = '', orderId = null } = body;
  if (!['ingredient', 'clarification', 'dish_issue', 'other'].includes(reason) ||
      typeof details !== 'string' || details.trim().length > 180 ||
      (orderId !== null && (!Number.isInteger(orderId) || orderId < 1))) {
    throw new ApiError(400, 'Revisa el motivo, el detalle y el pedido asociado.');
  }
  const { rows } = await database.query(
    `INSERT INTO kitchen_calls (reason, details, order_id, table_label)
     SELECT $1, $2, orders.id, dining_tables.label
     FROM (SELECT 1) AS source
     LEFT JOIN orders ON orders.id = $3
     LEFT JOIN visits ON visits.id = orders.visit_id
     LEFT JOIN dining_tables ON dining_tables.id = visits.table_id
     WHERE $3::integer IS NULL OR orders.id IS NOT NULL
     RETURNING id, reason, details, order_id AS "orderId", table_label AS "table", requested_at AS "requestedAt"`,
    [reason, details.trim(), orderId],
  );
  if (!rows.length) throw new ApiError(404, 'El pedido asociado ya no existe.');
  const visitId = orderId == null
    ? null
    : (await database.query(
        'SELECT visit_id AS "visitId" FROM orders WHERE id = $1',
        [orderId],
      )).rows[0]?.visitId ?? null;
  return { ...rows[0], visitId };
}
