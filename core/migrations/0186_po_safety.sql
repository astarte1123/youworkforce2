-- Decisioni PO del 30/11/2026 (audit 30/11): SL-13 notifica push del «Stai bene?», ES-11 riverifica
-- dell'opt-out SMS solo dalla persona, ES-13 opt-out vocale solo per le chiamate e con doppia conferma.
-- Idempotente.

-- SL-13: chiavi VAPID della piattaforma (una sola coppia). La chiave privata è cifrata con la chiave
-- dei segreti (crypto::Secrets, formato enc:v3), mai in chiaro. La pubblica va ai browser.
CREATE TABLE IF NOT EXISTS app.webpush_vapid (
  id          smallint PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  public_key  text NOT NULL,          -- punto P-256 non compresso, base64url senza padding
  private_enc text NOT NULL,          -- PKCS#8 della chiave privata, cifrato (enc:v3:…)
  created_at  timestamptz NOT NULL DEFAULT now()
);

-- SL-13: iscrizioni alle notifiche push dell'app del lavoratore (una per persona e telefono/browser).
-- Contiene solo l'indirizzo del servizio push del browser e le chiavi pubbliche dell'iscrizione.
CREATE TABLE IF NOT EXISTS app.push_subscriptions (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id   uuid NOT NULL REFERENCES app.tenants(id) ON DELETE CASCADE,
  user_id     uuid NOT NULL REFERENCES app.users(id) ON DELETE CASCADE,
  endpoint    text NOT NULL,
  p256dh      text NOT NULL,
  auth        text NOT NULL,
  created_at  timestamptz NOT NULL DEFAULT now(),
  last_ok_at  timestamptz,
  last_error  text,
  fail_count  int NOT NULL DEFAULT 0,
  UNIQUE (tenant_id, endpoint)
);
CREATE INDEX IF NOT EXISTS push_subscriptions_user ON app.push_subscriptions(tenant_id, user_id);
ALTER TABLE app.push_subscriptions ENABLE ROW LEVEL SECURITY;
DO $$ BEGIN
  CREATE POLICY tenant_isolation ON app.push_subscriptions
    USING (tenant_id = current_setting('app.current_tenant', true)::uuid)
    WITH CHECK (tenant_id = current_setting('app.current_tenant', true)::uuid);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
GRANT SELECT, INSERT, UPDATE, DELETE ON app.push_subscriptions TO app_rt;

-- ES-13: opt-out delle sole CHIAMATE (tasto 9 confermato due volte). Gli SMS restano attivi.
-- Registro per numero, come contact_optout (il numero è della persona, vale ovunque compaia).
CREATE TABLE IF NOT EXISTS app.contact_optout_voice (
  value  text PRIMARY KEY,
  at     timestamptz NOT NULL DEFAULT now(),
  reason text NOT NULL DEFAULT 'tasto_9_confermato'
);
GRANT SELECT ON app.contact_optout_voice TO app_rt;

-- ES-11: l'amministratore può solo CHIEDERE la riverifica; lo STOP si annulla con START dalla persona
-- o con un codice (OTP) che la persona conferma dalla propria app.
ALTER TABLE app.users
  ADD COLUMN IF NOT EXISTS optout_reverify_requested_at timestamptz,
  ADD COLUMN IF NOT EXISTS optout_reactivate_code       text,
  ADD COLUMN IF NOT EXISTS optout_reactivate_expires    timestamptz,
  ADD COLUMN IF NOT EXISTS optout_reactivate_attempts   int NOT NULL DEFAULT 0;
