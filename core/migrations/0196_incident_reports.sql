-- Lotto 3 AI «Documenti» (P1-2, piano AI approvato il 01/12/2026): rapporto post-incidente (D.Lgs 81/08).
-- Il rapporto lo FIRMA una persona (chi gestisce gli allarmi) su un allarme preso in carico o chiuso; l'AI
-- (feature `incident_report`, facoltativa) scrive solo la bozza delle sezioni in parole. Idempotente.
--  - facts: fotografia CALCOLATA DAL CODICE al salvataggio (orari, durate, chi ha preso in carico e chiuso,
--    passi della catena di avviso, persone coinvolte, cronologia in ora locale). Mai numeri scritti dall'AI.
--  - sections: le sezioni in parole (cosa è successo, esito, fattori contributivi, azioni correttive), ognuna
--    con le frasi e le fonti verificate, «DA COMPILARE» se mancano i dati, e il marchio dell'AI (fornitore,
--    modificato da chi firma) messo dal core solo con l'impronta in app.ai_drafts.
--  - version: ogni salvataggio è una NUOVA versione (1, 2, …): nessuna riga si modifica né si cancella dalla
--    console, quindi un rapporto firmato non si sovrascrive mai (unico per allarme e versione).
--  - signed_by / signer_name / signed_at: la persona che convalida e firma (mai l'AI).
CREATE TABLE IF NOT EXISTS app.incident_reports (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id    uuid NOT NULL REFERENCES app.tenants(id) ON DELETE CASCADE,
  incident_id  uuid NOT NULL REFERENCES app.incidents(id) ON DELETE CASCADE,
  version      int  NOT NULL CHECK (version >= 1),
  facts        jsonb NOT NULL DEFAULT '{}'::jsonb,
  sections     jsonb NOT NULL DEFAULT '[]'::jsonb,
  ai_provider  text,
  ai_sections  int NOT NULL DEFAULT 0,
  ai_edited    int NOT NULL DEFAULT 0,
  signed_by    uuid REFERENCES app.users(id) ON DELETE SET NULL,
  signer_name  text NOT NULL DEFAULT '',
  signed_at    timestamptz NOT NULL,
  created_at   timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT incident_reports_version_uq UNIQUE (tenant_id, incident_id, version),
  CONSTRAINT incident_reports_len_chk CHECK (length(sections::text) <= 40000)
);
CREATE INDEX IF NOT EXISTS incident_reports_incident ON app.incident_reports(tenant_id, incident_id, version DESC);
CREATE INDEX IF NOT EXISTS incident_reports_signer ON app.incident_reports(tenant_id, signed_by);
-- come le altre tabelle (mig 0169-0171): allarme e firmatario della stessa azienda
DROP TRIGGER IF EXISTS yw_same_tenant ON app.incident_reports;
CREATE TRIGGER yw_same_tenant BEFORE INSERT OR UPDATE OF tenant_id, incident_id, signed_by ON app.incident_reports
  FOR EACH ROW EXECUTE FUNCTION app.yw_same_tenant('incident_id', 'incidents', 'id', 'uuid', 'signed_by', 'users', 'id', 'uuid');
ALTER TABLE app.incident_reports ENABLE ROW LEVEL SECURITY;
DO $$ BEGIN
  CREATE POLICY tenant_isolation ON app.incident_reports
    USING (tenant_id = current_setting('app.current_tenant', true)::uuid)
    WITH CHECK (tenant_id = current_setting('app.current_tenant', true)::uuid);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
-- il core legge e scrive con il ruolo applicativo (RLS): solo lettura e inserimento (una versione nuova a ogni
-- salvataggio). Anonimizzazione e conservazione agiscono dal proprietario.
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_rt') THEN
    GRANT SELECT, INSERT ON app.incident_reports TO app_rt;
  END IF;
END $$;

-- impronte dei testi dell'AI: anche le sezioni della bozza del rapporto
ALTER TABLE app.ai_drafts DROP CONSTRAINT IF EXISTS ai_drafts_kind_check;
ALTER TABLE app.ai_drafts ADD CONSTRAINT ai_drafts_kind_check CHECK (kind IN ('sintesi', 'smistamento', 'consegne', 'rapporto'));
