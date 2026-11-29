-- Fase P del collaudo (29/11/2026): i parametri di funzionamento del prodotto si gestiscono da UI,
-- non da variabili d'ambiente o valori fissi nel codice. Registro dei parametri nel codice
-- (core/src/settings.rs: nome, spiegazione, limiti, valore predefinito); qui solo i valori scelti.
--   tenant_settings   : parametri dell'azienda (pagina «Parametri», permesso settings.manage)
--   platform_settings : parametri della piattaforma (superadmin)
-- Un parametro senza riga vale il predefinito del registro.
CREATE TABLE IF NOT EXISTS app.tenant_settings (
    tenant_id  uuid NOT NULL REFERENCES app.tenants(id) ON DELETE CASCADE,
    key        text NOT NULL CHECK (key ~ '^[a-z_]+\.[a-z_]+$'),
    value      jsonb NOT NULL,
    updated_by text,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, key)
);
ALTER TABLE app.tenant_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.tenant_settings FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tenant_isolation ON app.tenant_settings;
CREATE POLICY tenant_isolation ON app.tenant_settings
    USING (tenant_id = current_setting('app.current_tenant', true)::uuid)
    WITH CHECK (tenant_id = current_setting('app.current_tenant', true)::uuid);
GRANT SELECT, INSERT, UPDATE, DELETE ON app.tenant_settings TO app_rt;

CREATE TABLE IF NOT EXISTS app.platform_settings (
    key        text PRIMARY KEY CHECK (key ~ '^[a-z_]+\.[a-z_]+$'),
    value      jsonb NOT NULL,
    updated_by text,
    updated_at timestamptz NOT NULL DEFAULT now()
);
