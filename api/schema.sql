CREATE TABLE IF NOT EXISTS staff (
  username text PRIMARY KEY,
  password_hash text NOT NULL,
  role text NOT NULL DEFAULT 'waiter'
);
ALTER TABLE staff DROP CONSTRAINT IF EXISTS staff_role_check;
UPDATE staff SET role = 'waiter' WHERE role = 'staff';
ALTER TABLE staff ADD CONSTRAINT staff_role_check CHECK (role IN ('admin', 'kitchen', 'waiter', 'cashier'));
ALTER TABLE staff ADD COLUMN IF NOT EXISTS enabled boolean NOT NULL DEFAULT true;
CREATE TABLE IF NOT EXISTS staff_shift_roster (
  shift_date date NOT NULL,
  username text NOT NULL REFERENCES staff,
  working boolean NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by text REFERENCES staff,
  PRIMARY KEY (shift_date, username)
);
CREATE INDEX IF NOT EXISTS staff_shift_roster_date ON staff_shift_roster (shift_date, working);
CREATE TABLE IF NOT EXISTS dining_tables (
  id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  label text UNIQUE NOT NULL
);
ALTER TABLE dining_tables ADD COLUMN IF NOT EXISTS qr_token uuid NOT NULL DEFAULT gen_random_uuid();
CREATE UNIQUE INDEX IF NOT EXISTS dining_tables_qr_token ON dining_tables (qr_token);
CREATE TABLE IF NOT EXISTS visits (
  id uuid PRIMARY KEY,
  table_id integer NOT NULL REFERENCES dining_tables,
  qr_token text UNIQUE NOT NULL,
  opened_at timestamptz NOT NULL DEFAULT now(),
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'bill_requested', 'paid', 'closed'))
);
CREATE UNIQUE INDEX IF NOT EXISTS visits_one_active_per_table
  ON visits (table_id) WHERE status <> 'closed';
CREATE TABLE IF NOT EXISTS staff_sessions (
  token_hash text PRIMARY KEY,
  username text NOT NULL REFERENCES staff,
  expires_at timestamptz NOT NULL
);
CREATE TABLE IF NOT EXISTS visit_staff_assignments (
  visit_id uuid PRIMARY KEY REFERENCES visits ON DELETE CASCADE,
  username text NOT NULL REFERENCES staff,
  assigned_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS visit_staff_assignments_username ON visit_staff_assignments (username, assigned_at DESC);
WITH waiter_loads AS (
  SELECT s.username,
    COUNT(v.id)::bigint AS workload,
    MAX(a.assigned_at) FILTER (WHERE v.id IS NOT NULL) AS last_assignment
  FROM staff s
  LEFT JOIN visit_staff_assignments a ON a.username = s.username
  LEFT JOIN visits v ON v.id = a.visit_id AND v.status <> 'closed'
  WHERE s.role = 'waiter' AND s.enabled
    AND COALESCE((
      SELECT r.working FROM staff_shift_roster r
      WHERE r.username = s.username
        AND r.shift_date = (now() AT TIME ZONE 'America/Santiago')::date
    ), true)
  GROUP BY s.username
), waiter_slots AS (
  SELECT username,
    ROW_NUMBER() OVER (ORDER BY workload, last_assignment ASC NULLS FIRST, username) - 1 AS slot,
    COUNT(*) OVER () AS waiter_count
  FROM waiter_loads
), unassigned_visits AS (
  SELECT v.id,
    ROW_NUMBER() OVER (ORDER BY v.opened_at, v.id) - 1 AS sequence
  FROM visits v
  WHERE v.status <> 'closed'
    AND NOT EXISTS (
      SELECT 1 FROM visit_staff_assignments a WHERE a.visit_id = v.id
    )
)
INSERT INTO visit_staff_assignments (visit_id, username)
SELECT u.id, w.username
FROM unassigned_visits u
JOIN waiter_slots w ON w.slot = u.sequence % w.waiter_count
ON CONFLICT (visit_id) DO NOTHING;
CREATE TABLE IF NOT EXISTS staff_shift_notes (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  shift_date date NOT NULL DEFAULT CURRENT_DATE,
  username text NOT NULL REFERENCES staff,
  kind text NOT NULL CHECK (kind IN ('task', 'incident')),
  details text NOT NULL CHECK (length(details) BETWEEN 1 AND 2000),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS staff_shift_notes_date ON staff_shift_notes (shift_date, created_at DESC);
ALTER TABLE staff_shift_notes ADD COLUMN IF NOT EXISTS resolved_at timestamptz;
ALTER TABLE staff_shift_notes ADD COLUMN IF NOT EXISTS resolved_by text REFERENCES staff;
CREATE TABLE IF NOT EXISTS staff_shifts (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  username text NOT NULL REFERENCES staff,
  role text NOT NULL CHECK (role IN ('admin', 'kitchen', 'waiter', 'cashier')),
  started_at timestamptz NOT NULL DEFAULT now(),
  ended_at timestamptz,
  CHECK (ended_at IS NULL OR ended_at >= started_at)
);
CREATE UNIQUE INDEX IF NOT EXISTS staff_shifts_one_open_per_user
  ON staff_shifts (username) WHERE ended_at IS NULL;
CREATE INDEX IF NOT EXISTS staff_shifts_started_at ON staff_shifts (started_at DESC);
ALTER TABLE staff_shift_notes ADD COLUMN IF NOT EXISTS shift_id bigint REFERENCES staff_shifts;
ALTER TABLE staff_sessions ALTER COLUMN expires_at SET DEFAULT 'infinity';
CREATE TABLE IF NOT EXISTS guest_sessions (
  token_hash text PRIMARY KEY,
  visit_id uuid NOT NULL REFERENCES visits
);
CREATE TABLE IF NOT EXISTS products (
  id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  name text NOT NULL,
  category text NOT NULL DEFAULT 'Platos principales',
  price integer NOT NULL CHECK (price > 0),
  available boolean NOT NULL DEFAULT true
);
ALTER TABLE products ADD COLUMN IF NOT EXISTS category text NOT NULL DEFAULT 'Platos principales';
ALTER TABLE products ADD COLUMN IF NOT EXISTS kitchen_notes text NOT NULL DEFAULT '';
ALTER TABLE products ADD COLUMN IF NOT EXISTS allergens text NOT NULL DEFAULT '';
ALTER TABLE products ADD COLUMN IF NOT EXISTS description text NOT NULL DEFAULT '';
CREATE TABLE IF NOT EXISTS product_photos (
  product_id integer PRIMARY KEY REFERENCES products ON DELETE CASCADE,
  version text NOT NULL,
  content_type text NOT NULL,
  data bytea NOT NULL
);
CREATE TABLE IF NOT EXISTS kitchen_stockouts (
  id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  product_id integer NOT NULL REFERENCES products,
  product_name text NOT NULL,
  category text NOT NULL,
  reported_by text NOT NULL REFERENCES staff,
  reported_at timestamptz NOT NULL DEFAULT now(),
  acknowledged_by text REFERENCES staff,
  acknowledged_at timestamptz,
  resolved_at timestamptz
);
CREATE INDEX IF NOT EXISTS kitchen_stockouts_open
  ON kitchen_stockouts (reported_at, id) WHERE resolved_at IS NULL;
CREATE INDEX IF NOT EXISTS kitchen_stockouts_reported_at ON kitchen_stockouts (reported_at DESC);
CREATE TABLE IF NOT EXISTS orders (
  id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  visit_id uuid NOT NULL REFERENCES visits,
  request_key text NOT NULL,
  request_hash text NOT NULL,
  lines jsonb NOT NULL,
  total bigint NOT NULL CHECK (total > 0),
  status text NOT NULL DEFAULT 'received'
    CHECK (status IN ('received', 'preparing', 'ready', 'delivered')),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (visit_id, request_key)
);
ALTER TABLE orders ADD COLUMN IF NOT EXISTS guest_session_hash text;
ALTER TABLE orders ADD COLUMN IF NOT EXISTS created_by text REFERENCES staff;
ALTER TABLE orders ADD COLUMN IF NOT EXISTS started_at timestamptz;
ALTER TABLE orders ADD COLUMN IF NOT EXISTS ready_at timestamptz;
ALTER TABLE orders ADD COLUMN IF NOT EXISTS delivered_at timestamptz;
ALTER TABLE orders ADD COLUMN IF NOT EXISTS started_by text REFERENCES staff;
ALTER TABLE orders ADD COLUMN IF NOT EXISTS ready_by text REFERENCES staff;
ALTER TABLE orders ADD COLUMN IF NOT EXISTS delivered_by text REFERENCES staff;
CREATE INDEX IF NOT EXISTS orders_created_at ON orders (created_at DESC);
UPDATE orders SET started_at = created_at
  WHERE status IN ('preparing', 'ready', 'delivered') AND started_at IS NULL;
UPDATE orders SET ready_at = created_at
  WHERE status IN ('ready', 'delivered') AND ready_at IS NULL;
UPDATE orders SET delivered_at = created_at
  WHERE status = 'delivered' AND delivered_at IS NULL;
CREATE TABLE IF NOT EXISTS discount_codes (
  code text PRIMARY KEY,
  percent integer NOT NULL CHECK (percent BETWEEN 1 AND 100),
  starts_on date NOT NULL,
  ends_on date NOT NULL CHECK (ends_on >= starts_on),
  active boolean NOT NULL
);
ALTER TABLE visits
  ADD COLUMN IF NOT EXISTS discount_code text,
  ADD COLUMN IF NOT EXISTS discount_percent integer NOT NULL DEFAULT 0 CHECK (discount_percent BETWEEN 0 AND 100),
  ADD COLUMN IF NOT EXISTS bill_method text CHECK (bill_method IN ('transfer', 'cash', 'card')),
  ADD COLUMN IF NOT EXISTS bill_total bigint,
  ADD COLUMN IF NOT EXISTS paid_at timestamptz,
  ADD COLUMN IF NOT EXISTS bill_requested_at timestamptz,
  ADD COLUMN IF NOT EXISTS paid_by text REFERENCES staff,
  ADD COLUMN IF NOT EXISTS review boolean NOT NULL DEFAULT false;
CREATE INDEX IF NOT EXISTS visits_payment_history
  ON visits (paid_at DESC, id DESC) WHERE paid_at IS NOT NULL;
CREATE TABLE IF NOT EXISTS waiter_calls (
  id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  visit_id uuid NOT NULL REFERENCES visits,
  requested_at timestamptz NOT NULL DEFAULT now(),
  attended_at timestamptz
);
CREATE UNIQUE INDEX IF NOT EXISTS waiter_calls_one_pending
  ON waiter_calls (visit_id) WHERE attended_at IS NULL;
CREATE INDEX IF NOT EXISTS waiter_calls_requested_at ON waiter_calls (requested_at DESC);
CREATE TABLE IF NOT EXISTS kitchen_calls (
  id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  reason text NOT NULL CHECK (reason IN ('ingredient', 'clarification', 'dish_issue', 'other')),
  details text NOT NULL DEFAULT '',
  order_id integer REFERENCES orders ON DELETE SET NULL,
  table_label text,
  requested_at timestamptz NOT NULL DEFAULT now(),
  attended_at timestamptz,
  resolved_at timestamptz
);
INSERT INTO dining_tables (label) VALUES ('Mesa 1'), ('Mesa 2'), ('Mesa 3')
ON CONFLICT (label) DO NOTHING;
