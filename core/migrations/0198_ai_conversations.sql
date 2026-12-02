-- Lotto 4 AI «Strumenti dell'agente» (piano AI approvato il 01/12/2026): memoria breve della conversazione
-- dell'assistente ✦ e dell'agente. Idempotente.
--  - una riga per sessione e tipo di conversazione (assistente | agente): gli ultimi N scambi (domanda, risposta)
--    della sessione, N dai Parametri della piattaforma «ai.memoria_turni» (0 = nessuna memoria);
--  - session_key = sha256 dell'impronta della sessione (mai il token né la sua impronta): una sessione nuova (nuovo
--    accesso, un'altra persona sullo stesso browser) parte senza memoria; la lettura chiede sempre anche azienda e
--    persona, quindi la memoria non passa mai tra persone o aziende;
--  - i testi sono già senza email, telefoni e coordinate (minimizzati dal core) e accorciati;
--  - si cancella all'uscita (logout), con «Nuova conversazione», e dalla pulizia di sistema quando la sessione non
--    è più valida o la conversazione è ferma da più di un giorno; all'anonimizzazione GDPR della persona.
CREATE TABLE IF NOT EXISTS app.ai_conversations (
  tenant_id    uuid NOT NULL REFERENCES app.tenants(id) ON DELETE CASCADE,
  user_id      uuid NOT NULL REFERENCES app.users(id) ON DELETE CASCADE,
  session_key  text NOT NULL CHECK (session_key ~ '^[0-9a-f]{64}$'),
  kind         text NOT NULL CHECK (kind IN ('assistente', 'agente')),
  turns        jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(turns) = 'array' AND length(turns::text) <= 100000),
  updated_at   timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (session_key, kind)
);
CREATE INDEX IF NOT EXISTS ai_conversations_user ON app.ai_conversations(tenant_id, user_id);
CREATE INDEX IF NOT EXISTS ai_conversations_updated ON app.ai_conversations(updated_at);
-- come le altre tabelle (mig 0144): la persona è della stessa azienda
DROP TRIGGER IF EXISTS yw_same_tenant ON app.ai_conversations;
CREATE TRIGGER yw_same_tenant BEFORE INSERT OR UPDATE OF tenant_id, user_id ON app.ai_conversations
  FOR EACH ROW EXECUTE FUNCTION app.yw_same_tenant('user_id', 'users', 'id', 'uuid');
ALTER TABLE app.ai_conversations ENABLE ROW LEVEL SECURITY;
DO $$ BEGIN
  CREATE POLICY tenant_isolation ON app.ai_conversations
    USING (tenant_id = current_setting('app.current_tenant', true)::uuid)
    WITH CHECK (tenant_id = current_setting('app.current_tenant', true)::uuid);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
-- il core legge, scrive e cancella la memoria con il ruolo applicativo (RLS); la pulizia di sistema e l'uscita
-- agiscono dal proprietario filtrando per azienda
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_rt') THEN
    GRANT SELECT, INSERT, UPDATE, DELETE ON app.ai_conversations TO app_rt;
  END IF;
END $$;
