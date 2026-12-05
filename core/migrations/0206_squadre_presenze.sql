-- App dell'operaio M4 (decisioni PO 05/12/2026, spec docs/superpowers/specs/2026-12-05-app-operaio-m4-design.md):
-- caposquadra e vice nelle squadre, presenze a tratti sugli interventi di squadra, azioni dal telefono
-- senza doppioni (client_key) e registro ore che prende le presenze.

-- 1) Ruolo nella squadra: vale solo in quella squadra. Al più un caposquadra e un vice per squadra.
ALTER TABLE app.user_group_members ADD COLUMN IF NOT EXISTS role text NOT NULL DEFAULT 'membro';
DO $$ BEGIN
  ALTER TABLE app.user_group_members ADD CONSTRAINT user_group_members_role_check CHECK (role IN ('caposquadra','vice','membro'));
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
CREATE UNIQUE INDEX IF NOT EXISTS user_group_members_one_capo ON app.user_group_members(group_id) WHERE role = 'caposquadra';
CREATE UNIQUE INDEX IF NOT EXISTS user_group_members_one_vice ON app.user_group_members(group_id) WHERE role = 'vice';

-- 2) Presenze sugli interventi di squadra: una riga per TRATTO (chi esce e rientra ne ha più d'uno).
--    Al più un tratto aperto per (intervento, persona). set_by = chi ha scritto l'ultima volta;
--    corrected = scritta o cambiata da chi guida o dal pianificatore per un altro.
CREATE TABLE IF NOT EXISTS app.work_order_presence (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id     uuid NOT NULL REFERENCES app.tenants(id) ON DELETE CASCADE,
    work_order_id uuid NOT NULL REFERENCES app.work_orders(id) ON DELETE CASCADE,
    user_id       uuid NOT NULL REFERENCES app.users(id) ON DELETE CASCADE,
    in_at         timestamptz NOT NULL,
    out_at        timestamptz,
    set_by        uuid,
    corrected     boolean NOT NULL DEFAULT false,
    updated_at    timestamptz NOT NULL DEFAULT now(),
    CHECK (out_at IS NULL OR out_at >= in_at)
);
CREATE UNIQUE INDEX IF NOT EXISTS work_order_presence_open ON app.work_order_presence(work_order_id, user_id) WHERE out_at IS NULL;
CREATE INDEX IF NOT EXISTS work_order_presence_user ON app.work_order_presence(tenant_id, user_id);
CREATE INDEX IF NOT EXISTS work_order_presence_order ON app.work_order_presence(tenant_id, work_order_id);

-- 3) Azioni dal telefono già applicate (coda senza rete): a un invio ripetuto con la stessa chiave si
--    risponde con lo stesso esito senza rifare l'azione. Conservate 7 giorni.
CREATE TABLE IF NOT EXISTS app.client_actions (
    tenant_id  uuid NOT NULL REFERENCES app.tenants(id) ON DELETE CASCADE,
    user_id    uuid NOT NULL REFERENCES app.users(id) ON DELETE CASCADE,
    client_key text NOT NULL CHECK (char_length(client_key) BETWEEN 1 AND 200),
    result     jsonb NOT NULL,
    at         timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, user_id, client_key)
);
CREATE INDEX IF NOT EXISTS client_actions_at ON app.client_actions(at);

GRANT SELECT, INSERT, UPDATE, DELETE ON app.work_order_presence, app.client_actions TO app_rt;
ALTER TABLE app.work_order_presence ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.client_actions ENABLE ROW LEVEL SECURITY;
DO $$ BEGIN
  CREATE POLICY tenant_isolation ON app.work_order_presence
    USING (tenant_id = current_setting('app.current_tenant', true)::uuid)
    WITH CHECK (tenant_id = current_setting('app.current_tenant', true)::uuid);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  CREATE POLICY tenant_isolation ON app.client_actions
    USING (tenant_id = current_setting('app.current_tenant', true)::uuid)
    WITH CHECK (tenant_id = current_setting('app.current_tenant', true)::uuid);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

-- Trigger «stesso tenant» (come 0144/0202): intervento e persona della presenza, persona dell'azione,
-- tutti della stessa azienda della riga.
DO $$
DECLARE r record;
BEGIN
  FOR r IN
    SELECT ch.relname AS child,
           string_agg(format('%L, %L, %L, %L', ca.attname, pa.relname, pc.attname, format_type(pc.atttypid, pc.atttypmod)), ', '
                      ORDER BY ca.attname) AS args,
           string_agg(DISTINCT quote_ident(ca.attname), ', ') AS cols
      FROM pg_constraint c
      JOIN pg_class ch ON ch.oid = c.conrelid
      JOIN pg_namespace n ON n.oid = ch.relnamespace AND n.nspname = 'app'
      JOIN pg_class pa ON pa.oid = c.confrelid
      JOIN pg_attribute ca ON ca.attrelid = ch.oid AND ca.attnum = c.conkey[1]
      JOIN pg_attribute pc ON pc.attrelid = pa.oid AND pc.attnum = c.confkey[1]
     WHERE c.contype = 'f' AND array_length(c.conkey, 1) = 1 AND pa.relname <> 'tenants'
       AND ca.attname <> 'tenant_id'
       AND ch.relname IN ('work_order_presence','client_actions')
       AND EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = ch.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped)
       AND EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = pa.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped)
     GROUP BY ch.relname
  LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS yw_same_tenant ON app.%I', r.child);
    EXECUTE format('CREATE TRIGGER yw_same_tenant BEFORE INSERT OR UPDATE OF tenant_id, %s ON app.%I FOR EACH ROW EXECUTE FUNCTION app.yw_same_tenant(%s)',
                   r.cols, r.child, r.args);
  END LOOP;
END $$;

-- 4) Registro unico delle ore (0158): il ramo «intervento» prende, per gli interventi di SQUADRA
--    completati (assigned_user nullo), una riga per tratto di presenza chiuso; gli interventi di una
--    persona restano come prima. Nessuna doppia conta: i due insiemi sono disgiunti (assigned_user
--    nullo / non nullo). Gli altri rami sono invariati.
CREATE OR REPLACE VIEW app.work_hours WITH (security_invoker = true) AS
  SELECT 'intervento'::text AS kind, 1 AS prio, o.id AS source_id, o.tenant_id, o.assigned_user AS user_id,
         COALESCE(o.work_started_at, o.arrived_at) AS started_at,
         COALESCE(o.work_started_at, o.arrived_at) + make_interval(mins => o.work_minutes) AS ended_at,
         true AS billable, o.id AS work_order_id, NULL::uuid AS commessa_id, o.title AS label
    FROM app.work_orders o
   WHERE o.state = 'completato' AND o.assigned_user IS NOT NULL AND COALESCE(o.work_minutes, 0) > 0
     AND COALESCE(o.work_started_at, o.arrived_at) IS NOT NULL
  UNION ALL
  SELECT 'intervento'::text, 1, p.id, p.tenant_id, p.user_id, p.in_at, p.out_at,
         true, o.id, NULL::uuid, o.title
    FROM app.work_order_presence p JOIN app.work_orders o ON o.id = p.work_order_id
   WHERE o.state = 'completato' AND o.assigned_user IS NULL AND p.out_at IS NOT NULL
  UNION ALL
  SELECT 'ronda', 2, r.id, r.tenant_id, r.user_id, r.started_at, r.ended_at,
         false, NULL, NULL, rt.name
    FROM app.patrol_rounds r JOIN app.patrol_routes rt ON rt.id = r.route_id
   WHERE r.ended_at IS NOT NULL AND r.user_id IS NOT NULL AND COALESCE(r.closed_by, '') <> 'auto'
  UNION ALL
  SELECT 'presenza', 3, p.id, p.tenant_id, p.user_id, p.clock_in, p.clock_out,
         false, NULL, p.commessa_id, c.name
    FROM app.commessa_presenze p JOIN app.commesse c ON c.id = p.commessa_id
   WHERE p.clock_out IS NOT NULL AND NOT p.auto_closed AND p.clock_out > p.clock_in
  UNION ALL
  SELECT 'turno', 4, s.id, s.tenant_id, s.user_id, s.started_at, s.ended_at,
         false, NULL, NULL, COALESCE(s.note, 'turno')
    FROM app.shifts s
   WHERE s.ended_at IS NOT NULL AND s.state <> 'in_corso' AND s.ended_at > s.started_at;

GRANT SELECT ON app.work_hours TO app_rt;
