-- Decisioni PO del 30/11/2026, lotto D2 (GPS/IoT): IO-39 rientro automatico degli alert di soglia
-- con cronologia. Idempotente.

-- IO-39: quante misure consecutive NELLA NORMA ha ricevuto un alert di soglia ancora aperto. Raggiunto
-- il numero del parametro «iot.rientro_campioni» l'alert passa a «rientrato» (chiuso dal sistema).
-- Un nuovo superamento azzera il conteggio.
ALTER TABLE app.iot_alerts ADD COLUMN IF NOT EXISTS normal_streak int NOT NULL DEFAULT 0;

-- IO-39: cronologia dell'alert IoT (aperto, preso in carico, rientrato, chiuso). Prima un alert non
-- aveva storia: il rientro di un valore e la chiusura del sistema non lasciavano traccia.
CREATE TABLE IF NOT EXISTS app.iot_alert_events (
  id         bigserial PRIMARY KEY,
  tenant_id  uuid NOT NULL REFERENCES app.tenants(id) ON DELETE CASCADE,
  alert_id   uuid NOT NULL REFERENCES app.iot_alerts(id) ON DELETE CASCADE,
  at         timestamptz NOT NULL DEFAULT now(),
  kind       text NOT NULL,           -- aperto | preso_in_carico | rientrato | chiuso
  actor      text,                    -- email di chi ha agito, «sistema» per il rientro automatico
  detail     jsonb NOT NULL DEFAULT '{}'::jsonb
);
CREATE INDEX IF NOT EXISTS iot_alert_events_alert ON app.iot_alert_events(alert_id, at);
CREATE INDEX IF NOT EXISTS iot_alert_events_tenant ON app.iot_alert_events(tenant_id, at);
ALTER TABLE app.iot_alert_events ENABLE ROW LEVEL SECURITY;
DO $$ BEGIN
  CREATE POLICY tenant_isolation ON app.iot_alert_events
    USING (tenant_id = current_setting('app.current_tenant', true)::uuid)
    WITH CHECK (tenant_id = current_setting('app.current_tenant', true)::uuid);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
GRANT SELECT, INSERT, UPDATE, DELETE ON app.iot_alert_events TO app_rt;
GRANT USAGE, SELECT ON SEQUENCE app.iot_alert_events_id_seq TO app_rt;
