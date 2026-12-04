-- App dell'operaio M2 (decisione PO 04/12/2026, spec docs/superpowers/specs/2026-12-04-app-operaio-m2-design.md):
-- l'operaio segnala dal campo un problema o un lavoro extra. La segnalazione è una richiesta per il
-- pianificatore (solo segnalazione: niente lavoro eseguito senza programmazione), collegata
-- all'intervento da cui nasce, alla sede e al cliente, con foto proprie (tabella separata: foto del
-- problema mai mescolate a quelle del lavoro fatto). Le foto dell'intervento ricevono la fase
-- prima | durante | dopo (NULL = foto caricate prima di M2, mostrate come «altre foto»).

ALTER TABLE app.service_requests ADD COLUMN IF NOT EXISTS kind text;
ALTER TABLE app.service_requests ADD COLUMN IF NOT EXISTS source_order_id uuid REFERENCES app.work_orders(id) ON DELETE SET NULL;
ALTER TABLE app.service_requests ADD COLUMN IF NOT EXISTS site_id uuid REFERENCES app.sites(id) ON DELETE SET NULL;
ALTER TABLE app.service_requests ADD COLUMN IF NOT EXISTS reported_at timestamptz;
DO $$ BEGIN
  ALTER TABLE app.service_requests ADD CONSTRAINT service_requests_kind_chk CHECK (kind IN ('problema','extra'));
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
CREATE INDEX IF NOT EXISTS service_requests_source_idx ON app.service_requests(tenant_id, source_order_id);

CREATE TABLE IF NOT EXISTS app.service_request_attachments (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id    uuid NOT NULL REFERENCES app.tenants(id) ON DELETE CASCADE,
    request_id   uuid NOT NULL REFERENCES app.service_requests(id) ON DELETE CASCADE,
    filename     text,
    content_type text NOT NULL,
    data         bytea NOT NULL,
    created_by   uuid REFERENCES app.users(id) ON DELETE SET NULL,  -- chi ha caricato (controllo «solo le proprie»)
    created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS service_request_attachments_req_idx ON app.service_request_attachments(tenant_id, request_id);
GRANT SELECT, INSERT, UPDATE, DELETE ON app.service_request_attachments TO app_rt;
ALTER TABLE app.service_request_attachments ENABLE ROW LEVEL SECURITY;
DO $$ BEGIN
  CREATE POLICY tenant_isolation ON app.service_request_attachments
    USING (tenant_id = current_setting('app.current_tenant', true)::uuid)
    WITH CHECK (tenant_id = current_setting('app.current_tenant', true)::uuid);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

ALTER TABLE app.work_order_attachments ADD COLUMN IF NOT EXISTS phase text;
DO $$ BEGIN
  ALTER TABLE app.work_order_attachments ADD CONSTRAINT work_order_attachments_phase_chk CHECK (phase IN ('prima','durante','dopo'));
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

-- Trigger «stesso tenant» (come 0147) ricreati sulle due tabelle, così coprono anche le FK nuove
-- (source_order_id, site_id, request_id, created_by).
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
       AND ch.relname IN ('service_requests','service_request_attachments')
       AND EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = ch.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped)
       AND EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = pa.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped)
     GROUP BY ch.relname
  LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS yw_same_tenant ON app.%I', r.child);
    EXECUTE format('CREATE TRIGGER yw_same_tenant BEFORE INSERT OR UPDATE OF tenant_id, %s ON app.%I FOR EACH ROW EXECUTE FUNCTION app.yw_same_tenant(%s)',
                   r.cols, r.child, r.args);
  END LOOP;
END $$;
