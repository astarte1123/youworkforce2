-- Lotto AC medi/bassi dell'audit 30/11/2026 (accessi, permessi, identità). Idempotente.

-- AC-07: i token di sessione non stanno più in chiaro. Nella colonna `token` resta SOLO
-- l'impronta SHA-256 (esadecimale, come gli inviti e le chiavi di integrazione). Le sessioni già
-- aperte non si perdono: il loro token viene convertito in impronta una volta sola.
ALTER TABLE app.sessions ADD COLUMN IF NOT EXISTS token_hashed boolean NOT NULL DEFAULT false;
UPDATE app.sessions SET token = encode(sha256(convert_to(token, 'UTF8')), 'hex'), token_hashed = true
 WHERE NOT token_hashed;
ALTER TABLE app.sessions ALTER COLUMN token_hashed SET DEFAULT true;

-- AC-04: la sessione d'impersonazione ricorda la scadenza della sessione superadmin da cui è nata;
-- tornando al pannello superadmin si riprende QUELLA scadenza (prima: altre 12 ore, all'infinito).
ALTER TABLE app.sessions ADD COLUMN IF NOT EXISTS restore_expires_at timestamptz;

-- AC-13: accesso disattivabile senza cancellare lo storico (dipendente uscito).
ALTER TABLE app.users ADD COLUMN IF NOT EXISTS disabled_at timestamptz;
ALTER TABLE app.users ADD COLUMN IF NOT EXISTS disabled_by text;

-- AC-16: email di accesso senza differenza tra maiuscole e minuscole. Si normalizza in minuscolo
-- e l'unicità vale su lower(email). Se nel DB ci fossero già due email uguali a meno delle
-- maiuscole, la migrazione NON tocca nulla (lo segnala) invece di fermare l'avvio.
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM app.users GROUP BY tenant_id, lower(email) HAVING count(*) > 1) THEN
    UPDATE app.users SET email = lower(email) WHERE email <> lower(email);
    CREATE UNIQUE INDEX IF NOT EXISTS users_tenant_lower_email_key ON app.users (tenant_id, lower(email));
  ELSE
    RAISE NOTICE 'AC-16: email duplicate a meno delle maiuscole in app.users: indice non creato';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM app.superadmins GROUP BY lower(email) HAVING count(*) > 1) THEN
    UPDATE app.superadmins SET email = lower(email) WHERE email <> lower(email);
    CREATE UNIQUE INDEX IF NOT EXISTS superadmins_lower_email_key ON app.superadmins (lower(email));
  ELSE
    RAISE NOTICE 'AC-16: email duplicate a meno delle maiuscole in app.superadmins: indice non creato';
  END IF;
END $$;

-- AC-06: sostituzione ESATTA di un valore nel dettaglio del registro attività (anonimizzazione).
-- Prima si sostituiva una sottostringa nel testo JSON: «mario@acme.it» riscriveva anche
-- «anna.mario@acme.it». Ora cambia solo una stringa JSON uguale al valore (a ogni livello).
CREATE OR REPLACE FUNCTION app.yw_jsonb_replace_exact(j jsonb, old_v text, new_v text) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE r jsonb; k text; v jsonb;
BEGIN
  IF j IS NULL THEN RETURN NULL; END IF;
  CASE jsonb_typeof(j)
    WHEN 'string' THEN
      IF j #>> '{}' = old_v THEN RETURN to_jsonb(new_v); ELSE RETURN j; END IF;
    WHEN 'object' THEN
      r := '{}'::jsonb;
      FOR k, v IN SELECT * FROM jsonb_each(j) LOOP
        r := r || jsonb_build_object(k, app.yw_jsonb_replace_exact(v, old_v, new_v));
      END LOOP;
      RETURN r;
    WHEN 'array' THEN
      SELECT coalesce(jsonb_agg(app.yw_jsonb_replace_exact(e, old_v, new_v) ORDER BY n), '[]'::jsonb)
        INTO r FROM jsonb_array_elements(j) WITH ORDINALITY AS a(e, n);
      RETURN r;
    ELSE RETURN j;
  END CASE;
END $$;

-- AC-06: registro attività in sola aggiunta. Modifiche e cancellazioni sono rifiutate, salvo le due
-- operazioni previste dalla legge e fatte dal prodotto (anonimizzazione GDPR e conservazione), che
-- lo dichiarano nella propria transazione con `SET LOCAL app.audit_maintenance = 'on'`.
-- Il ruolo applicativo (app_rt) non ha comunque i permessi UPDATE/DELETE sul registro.
CREATE OR REPLACE FUNCTION app.yw_audit_append_only() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF coalesce(current_setting('app.audit_maintenance', true), '') = 'on' THEN
    IF TG_OP = 'DELETE' THEN RETURN OLD; ELSE RETURN NEW; END IF;
  END IF;
  RAISE EXCEPTION 'YW_AUDIT_APPEND_ONLY: il registro attività non si modifica' USING ERRCODE = '42501';
END $$;
DROP TRIGGER IF EXISTS yw_audit_append_only ON app.audit_log;
CREATE TRIGGER yw_audit_append_only BEFORE UPDATE OR DELETE ON app.audit_log
  FOR EACH ROW EXECUTE FUNCTION app.yw_audit_append_only();
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_rt') THEN
    REVOKE UPDATE, DELETE, TRUNCATE ON app.audit_log FROM app_rt;
  END IF;
END $$;
