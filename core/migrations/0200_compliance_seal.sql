-- Sigillo «Privacy e sicurezza verificate · GDPR · NIS2» (03/12/2026, docs/sigillo-privacy-sicurezza.md). Idempotente.
-- Il sigillo compare (accesso, intestazione, documenti) solo se TUTTI i controlli automatici sono verdi.
-- Non è una certificazione: sono controlli tecnici di YouWorkforce, ricalcolati ogni ora e a ogni avvio.
--  - compliance_status: ultimo esito per ambito ('platform' = installazione, oppure l'id dell'azienda)
--  - issued_documents: codici di verifica dei documenti generati (PDF, Excel, Markdown) con l'impronta del file
--  - backup_runs / backup_report_key: esito dei backup notturni inviato dallo script di backup con una chiave
--    dedicata (solo l'impronta della chiave sta nel DB; la chiave la vede il superadmin una volta sola)

CREATE TABLE IF NOT EXISTS app.compliance_status (
  scope        text PRIMARY KEY,                 -- 'platform' oppure tenant_id::text
  tenant_id    uuid REFERENCES app.tenants(id) ON DELETE CASCADE,
  all_ok       boolean NOT NULL,
  checks       jsonb NOT NULL,                   -- [{key, ok, detail}]
  computed_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS app.issued_documents (
  code         text PRIMARY KEY,                 -- YW-XXXX-XXXX-XXXX (alfabeto senza caratteri ambigui)
  tenant_id    uuid NOT NULL REFERENCES app.tenants(id) ON DELETE CASCADE,
  title        text NOT NULL,
  format       text NOT NULL CHECK (format IN ('pdf', 'xlsx', 'md', 'stampa')),
  issued_at    timestamptz NOT NULL DEFAULT now(),
  issued_by    uuid REFERENCES app.users(id) ON DELETE SET NULL,
  sealed       boolean NOT NULL,                 -- il sigillo era presente quando il documento è stato generato
  sha256       text CHECK (sha256 IS NULL OR sha256 ~ '^[0-9a-f]{64}$'),
  hashed_at    timestamptz
);
CREATE INDEX IF NOT EXISTS issued_documents_tenant_idx ON app.issued_documents(tenant_id, issued_at DESC);

CREATE TABLE IF NOT EXISTS app.backup_runs (
  id           bigserial PRIMARY KEY,
  at           timestamptz NOT NULL DEFAULT now(),
  ok           boolean NOT NULL,
  size_bytes   bigint,
  detail       text
);
CREATE INDEX IF NOT EXISTS backup_runs_at_idx ON app.backup_runs(at DESC);

CREATE TABLE IF NOT EXISTS app.backup_report_key (
  id           boolean PRIMARY KEY DEFAULT true CHECK (id),
  key_hash     text NOT NULL,
  created_at   timestamptz NOT NULL DEFAULT now(),
  created_by   text
);

-- chi ha generato il documento è della stessa azienda; isolamento per azienda anche col ruolo applicativo
DROP TRIGGER IF EXISTS yw_same_tenant ON app.issued_documents;
CREATE TRIGGER yw_same_tenant BEFORE INSERT OR UPDATE OF tenant_id, issued_by ON app.issued_documents
  FOR EACH ROW EXECUTE FUNCTION app.yw_same_tenant('issued_by', 'users', 'id', 'uuid');
ALTER TABLE app.issued_documents ENABLE ROW LEVEL SECURITY;
DO $$ BEGIN
  CREATE POLICY tenant_isolation ON app.issued_documents
    USING (tenant_id = current_setting('app.current_tenant', true)::uuid)
    WITH CHECK (tenant_id = current_setting('app.current_tenant', true)::uuid);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
ALTER TABLE app.compliance_status ENABLE ROW LEVEL SECURITY;  -- solo il proprietario (core) la legge e scrive
ALTER TABLE app.backup_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.backup_report_key ENABLE ROW LEVEL SECURITY;
