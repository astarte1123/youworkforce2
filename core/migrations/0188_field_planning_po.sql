-- Decisioni PO del 30/11/2026, lotto D3 (Lavoro sul campo / Pianificazione): CA-17, CA-04b, PL-17,
-- PL-18. Idempotente.

-- CA-17: ultimo giro del controllo delle ronde mancate per azienda. Serve a capire, al giro dopo, se il
-- sistema è rimasto fermo più a lungo della finestra di recupero (Parametri «ronde.mancata_recupero_ore»):
-- le ronde con scadenza tra l'ultimo giro e l'inizio della finestra non sono mai state controllate e
-- finiscono in UN solo allarme riepilogativo «N ronde non verificate durante il fermo del sistema»
-- (mai una raffica di allarmi vecchi, mai il silenzio).
CREATE TABLE IF NOT EXISTS app.patrol_watchdog_state (
  tenant_id   uuid PRIMARY KEY REFERENCES app.tenants(id) ON DELETE CASCADE,
  last_run_at timestamptz NOT NULL,
  updated_at  timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE app.patrol_watchdog_state ENABLE ROW LEVEL SECURITY;
DO $$ BEGIN
  CREATE POLICY tenant_isolation ON app.patrol_watchdog_state
    USING (tenant_id = current_setting('app.current_tenant', true)::uuid)
    WITH CHECK (tenant_id = current_setting('app.current_tenant', true)::uuid);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

INSERT INTO app.event_types(code,label,category,description,sort) VALUES
 ('ronde_non_verificate','Ronde non verificate durante un fermo del sistema','ronde',
  'Il sistema è rimasto fermo più a lungo della finestra di recupero: le ronde previste in quel periodo non sono state controllate una per una. Verificare con le guardie se sono state svolte.',87)
ON CONFLICT (code) DO NOTHING;

-- CA-17: ora dell'appuntamento delle manutenzioni generate, per piano. Vuota = ora predefinita dei
-- Parametri («interventi.manutenzione_ora», prima 09:00 fissa nel codice).
ALTER TABLE app.maintenance_plans ADD COLUMN IF NOT EXISTS start_time time;

-- PL-17: limiti meteo «di sicurezza» del tipo di attività (lavori in quota, piattaforma, motosega…).
-- Acceso: temporale, vento oltre la soglia di sicurezza e caldo oltre la soglia di sicurezza sono un
-- VINCOLO DURO (pianificazione a mano, proposte, applicazione, gestionale): si forza solo con una nota
-- che resta nel registro attività. Soglie vuote = predefinite dei Parametri (meteo.sicurezza_*).
ALTER TABLE app.activity_types
  ADD COLUMN IF NOT EXISTS weather_safety boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS safety_wind_kmh int CHECK (safety_wind_kmh IS NULL OR safety_wind_kmh BETWEEN 10 AND 200),
  ADD COLUMN IF NOT EXISTS safety_temp_max_c int CHECK (safety_temp_max_c IS NULL OR safety_temp_max_c BETWEEN 20 AND 50);

-- PL-18: chiavi di integrazione con scadenza obbligatoria (massimo in Parametri, predefinito 365
-- giorni), promemoria di rotazione e indirizzi IP ammessi facoltativi.
ALTER TABLE app.api_keys
  ADD COLUMN IF NOT EXISTS allowed_ips text[] NOT NULL DEFAULT '{}',
  ADD COLUMN IF NOT EXISTS rotation_notified_at timestamptz,
  ADD COLUMN IF NOT EXISTS ip_denied_at timestamptz;
-- Chiavi attive senza scadenza («0 = mai», ammesso fino a ora): scadono tra il massimo dell'azienda
-- (o 365 giorni) da oggi. Ogni chiave toccata resta nel registro attività dell'azienda.
WITH upd AS (
  UPDATE app.api_keys k SET expires_at = now() + make_interval(days => LEAST(730, GREATEST(1, COALESCE(
      (SELECT (ts.value #>> '{}')::int FROM app.tenant_settings ts
        WHERE ts.tenant_id = k.tenant_id AND ts.key = 'integrazione.chiave_durata_max_giorni'), 365))))
   WHERE k.expires_at IS NULL AND k.revoked_at IS NULL
  RETURNING k.id, k.tenant_id, k.name, k.expires_at)
INSERT INTO app.audit_log(tenant_id, actor, action, detail)
SELECT tenant_id, 'sistema', 'api_key_expiry_set',
       jsonb_build_object('id', id, 'name', name, 'expires_at', expires_at,
                          'motivo', 'PL-18: la scadenza delle chiavi di integrazione è obbligatoria')
  FROM upd;
ALTER TABLE app.api_keys DROP CONSTRAINT IF EXISTS api_keys_expiry_required;
ALTER TABLE app.api_keys ADD CONSTRAINT api_keys_expiry_required CHECK (expires_at IS NOT NULL OR revoked_at IS NOT NULL);
