-- Lotto 2 AI «Centrale» (P1-3, piano AI approvato il 01/12/2026): passaggio di consegne della Centrale e
-- della reperibilità. Chi chiude il turno salva le consegne; chi entra le legge in Centrale. Idempotente.
--  - data: fotografia CALCOLATA DAL CODICE al salvataggio (conteggi ed elenchi presi dal database: allarmi
--    aperti, presi in carico, chiusi nel periodo, check-in scaduti, anomalie della catena di avviso, numeri in
--    STOP, reperibili adesso e dopo, note di passaggio turno). Mai numeri scritti dall'AI.
--  - prose: la bozza in parole (scritta dall'AI se la persona l'ha chiesta, marcata con il fornitore in
--    prose_ai_provider; NULL = nessuna bozza dell'AI). notes: note per il turno dopo, scritte dalla persona.
--  - sites: sedi dell'autore al salvataggio (NULL = tutte). Chi è ristretto a certe sedi legge solo le
--    consegne di chi aveva sedi comprese nelle sue (vedi ai_centrale::handover_visible).
CREATE TABLE IF NOT EXISTS app.centrale_handovers (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id         uuid NOT NULL REFERENCES app.tenants(id) ON DELETE CASCADE,
  period_from       timestamptz NOT NULL,
  period_to         timestamptz NOT NULL,
  author_id         uuid REFERENCES app.users(id) ON DELETE SET NULL,
  author            text NOT NULL,
  sites             uuid[],
  data              jsonb NOT NULL DEFAULT '{}'::jsonb,
  prose             text,
  prose_ai_provider text,
  notes             text,
  created_at        timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT centrale_handovers_period_chk CHECK (period_from < period_to),
  CONSTRAINT centrale_handovers_len_chk CHECK (coalesce(length(prose),0) <= 8000 AND coalesce(length(notes),0) <= 4000)
);
CREATE INDEX IF NOT EXISTS centrale_handovers_tenant_at ON app.centrale_handovers(tenant_id, created_at DESC);
-- come le altre tabelle (mig 0169-0171): l'autore è una persona della stessa azienda
DROP TRIGGER IF EXISTS yw_same_tenant ON app.centrale_handovers;
CREATE TRIGGER yw_same_tenant BEFORE INSERT OR UPDATE OF tenant_id, author_id ON app.centrale_handovers
  FOR EACH ROW EXECUTE FUNCTION app.yw_same_tenant('author_id', 'users', 'id', 'uuid');
ALTER TABLE app.centrale_handovers ENABLE ROW LEVEL SECURITY;
DO $$ BEGIN
  CREATE POLICY tenant_isolation ON app.centrale_handovers
    USING (tenant_id = current_setting('app.current_tenant', true)::uuid)
    WITH CHECK (tenant_id = current_setting('app.current_tenant', true)::uuid);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
-- il core legge e scrive con il ruolo applicativo (RLS); niente modifica né cancellazione dalla console:
-- le consegne salvate restano com'erano (la conservazione dei dati le cancella dal proprietario)
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_rt') THEN
    GRANT SELECT, INSERT ON app.centrale_handovers TO app_rt;
  END IF;
END $$;
