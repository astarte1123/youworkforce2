-- Lotto 2 AI, revisione (01/12/2026): provenienza dei testi dell'AI. Ogni testo che l'AI produce e che la
-- persona può salvare (sintesi e suggerimento di smistamento come nota dell'allarme, bozza del passaggio di
-- consegne) lascia qui un'impronta (sha256 del testo, mai il testo) con chi l'ha chiesto, l'allarme e il
-- fornitore. Il marchio «testo generato dall'AI» lo mette il core solo per un testo con un'impronta valida
-- (uguale = dell'AI; diverso = dell'AI modificato dalla persona). Un testo che coincide con un'impronta
-- recente resta marcato anche se la console non lo dichiara. Idempotente.
CREATE TABLE IF NOT EXISTS app.ai_drafts (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id   uuid NOT NULL REFERENCES app.tenants(id) ON DELETE CASCADE,
  user_id     uuid REFERENCES app.users(id) ON DELETE SET NULL,
  kind        text NOT NULL CHECK (kind IN ('sintesi', 'smistamento', 'consegne')),
  incident_id uuid REFERENCES app.incidents(id) ON DELETE CASCADE,
  text_sha256 text NOT NULL,
  provider    text NOT NULL,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS ai_drafts_tenant_hash ON app.ai_drafts(tenant_id, text_sha256);
CREATE INDEX IF NOT EXISTS ai_drafts_created ON app.ai_drafts(created_at);
ALTER TABLE app.ai_drafts ENABLE ROW LEVEL SECURITY;
DO $$ BEGIN
  CREATE POLICY tenant_isolation ON app.ai_drafts
    USING (tenant_id = current_setting('app.current_tenant', true)::uuid)
    WITH CHECK (tenant_id = current_setting('app.current_tenant', true)::uuid);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DROP TRIGGER IF EXISTS yw_same_tenant ON app.ai_drafts;
CREATE TRIGGER yw_same_tenant BEFORE INSERT OR UPDATE OF tenant_id, incident_id, user_id ON app.ai_drafts
  FOR EACH ROW EXECUTE FUNCTION app.yw_same_tenant('incident_id', 'incidents', 'id', 'uuid', 'user_id', 'users', 'id', 'uuid');
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_rt') THEN
    GRANT SELECT, INSERT ON app.ai_drafts TO app_rt;
  END IF;
END $$;

-- bozza delle consegne modificata dalla persona dopo l'AI (il fornitore resta in prose_ai_provider)
ALTER TABLE app.centrale_handovers ADD COLUMN IF NOT EXISTS prose_ai_edited boolean NOT NULL DEFAULT false;
