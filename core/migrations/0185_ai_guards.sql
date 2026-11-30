-- Audit 30/11/2026, lotto AI medi/bassi.
-- AI-11: i report AI sono legati alla PERSONA (id), non solo all'email: export art. 15,
-- anonimizzazione e conservazione li trovano anche se l'email cambia o viene anonimizzata.
ALTER TABLE app.ai_reports ADD COLUMN IF NOT EXISTS created_by_user uuid REFERENCES app.users(id) ON DELETE SET NULL;
UPDATE app.ai_reports r SET created_by_user = u.id
  FROM app.users u
 WHERE r.created_by_user IS NULL AND u.tenant_id = r.tenant_id AND lower(u.email) = lower(r.created_by);
CREATE INDEX IF NOT EXISTS ai_reports_user ON app.ai_reports(tenant_id, created_by_user);

-- AI-10: registro delle richieste ai processi AI (una riga per richiesta, con quante chiamate al
-- provider ha richiesto). Serve ai limiti per persona e per azienda e al conteggio dei consumi
-- mostrato al superadmin. Nessun testo della richiesta: solo la lunghezza.
CREATE TABLE IF NOT EXISTS app.ai_usage (
  id        bigserial PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES app.tenants(id) ON DELETE CASCADE,
  user_id   uuid REFERENCES app.users(id) ON DELETE SET NULL,
  feature   text NOT NULL,
  calls     int  NOT NULL DEFAULT 1,
  chars     int  NOT NULL DEFAULT 0,
  at        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS ai_usage_tenant_at ON app.ai_usage(tenant_id, at DESC);
CREATE INDEX IF NOT EXISTS ai_usage_user_at ON app.ai_usage(tenant_id, user_id, at DESC);
ALTER TABLE app.ai_usage ENABLE ROW LEVEL SECURITY;
DO $$ BEGIN
  CREATE POLICY tenant_isolation ON app.ai_usage
    USING (tenant_id = current_setting('app.current_tenant', true)::uuid)
    WITH CHECK (tenant_id = current_setting('app.current_tenant', true)::uuid);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
GRANT SELECT, INSERT, UPDATE, DELETE ON app.ai_usage TO app_rt;
GRANT USAGE, SELECT ON SEQUENCE app.ai_usage_id_seq TO app_rt;

-- AI-11: proposte dell'agente già usate o scadute da più di un giorno: non servono più (prima
-- restavano per sempre, con email di lavoratori e testi di note negli argomenti).
DELETE FROM app.ai_agent_pending WHERE used_at IS NOT NULL OR created_at < now() - interval '1 day';
