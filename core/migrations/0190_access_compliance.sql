-- Lotto D4 (decisioni PO del 30/11/2026: accesso e compliance). Idempotente.
-- AC-21/UI-12 (MFA tramite Autentika), AC-23 (registro di un'azienda eliminata), AC-06 (catena di
-- hash del registro attività su dati pseudonimizzati), AI-07 (cambio fornitore AI), AI-12 (https).

-- =============================================================================================
-- AC-21 / UI-12: con quale metodo è nata la sessione. Con Autentika attivo per l'azienda una
-- sessione nata da password non dà mai funzioni di amministrazione (*.manage): vale solo per la
-- gestione degli allarmi salva-vita e l'app di sicurezza (vedi api::session_of).
-- =============================================================================================
ALTER TABLE app.sessions ADD COLUMN IF NOT EXISTS login_method text NOT NULL DEFAULT 'password';
UPDATE app.sessions SET login_method = 'autentika'
 WHERE login_method = 'password' AND (auth_sid IS NOT NULL OR auth_id_token IS NOT NULL);

-- =============================================================================================
-- AC-06: catena di hash del registro attività, calcolata su autore e dettaglio PSEUDONIMIZZATI
-- (impronta con chiave di email e numeri di telefono al posto del valore in chiaro), così
-- l'anonimizzazione GDPR, che riscrive solo i valori in chiaro, non rompe la catena.
-- Una catena per azienda (chiave = id dell'azienda) e una per la piattaforma ('platform').
-- =============================================================================================
ALTER TABLE app.audit_log ADD COLUMN IF NOT EXISTS chain_seq bigint;
ALTER TABLE app.audit_log ADD COLUMN IF NOT EXISTS prev_hash text;
ALTER TABLE app.audit_log ADD COLUMN IF NOT EXISTS row_hash  text;
ALTER TABLE app.audit_log ADD COLUMN IF NOT EXISTS actor_fp  text;
ALTER TABLE app.audit_log ADD COLUMN IF NOT EXISTS detail_fp text;

-- chiave delle impronte: generata una volta, leggibile solo dal proprietario del database
CREATE TABLE IF NOT EXISTS app.audit_chain_key (
  id int PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  k bytea NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now());
INSERT INTO app.audit_chain_key(id, k)
VALUES (1, sha256(convert_to(gen_random_uuid()::text || gen_random_uuid()::text || gen_random_uuid()::text
                             || clock_timestamp()::text, 'UTF8')))
ON CONFLICT (id) DO NOTHING;

-- stato di ogni catena: ultima riga (testa), ancora della conservazione, recupero iniziale,
-- data di eliminazione dell'azienda (AC-23)
CREATE TABLE IF NOT EXISTS app.audit_chain (
  chain text PRIMARY KEY,
  genesis_hash text NOT NULL,
  last_seq bigint NOT NULL DEFAULT 0,
  last_hash text NOT NULL,
  pruned_seq bigint NOT NULL DEFAULT 0,
  pruned_hash text,
  pruned_at timestamptz,
  backfill_seq bigint NOT NULL DEFAULT 0,
  backfill_at timestamptz,
  tenant_deleted_at timestamptz,
  purged_at timestamptz,
  updated_at timestamptz NOT NULL DEFAULT now());

DO $$ BEGIN
  REVOKE ALL ON app.audit_chain_key FROM PUBLIC;
  REVOKE ALL ON app.audit_chain FROM PUBLIC;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_rt') THEN
    REVOKE ALL ON app.audit_chain_key FROM app_rt;
    REVOKE ALL ON app.audit_chain FROM app_rt;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION app.yw_audit_genesis(c text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT encode(sha256(convert_to('YW-AUDIT-GENESIS-v1|' || c, 'UTF8')), 'hex')
$$;

-- impronta con chiave: sha256(k || sha256(k || valore)), 96 bit in esadecimale
CREATE OR REPLACE FUNCTION app.yw_audit_fp(v text) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, app AS $$
  SELECT 'fp:' || left(encode(sha256(k || sha256(k || convert_to(lower(v), 'UTF8'))), 'hex'), 24)
    FROM app.audit_chain_key WHERE id = 1
$$;

-- testo pseudonimizzato: ogni email e ogni numero lungo (telefono, 8-15 cifre, + facoltativo)
-- sostituiti dalla loro impronta; i più lunghi per primi (un'email dentro un'altra non si spezza)
CREATE OR REPLACE FUNCTION app.yw_audit_pseudo(t text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, app AS $$
DECLARE o text := t; m text; ph text[];
BEGIN
  IF t IS NULL THEN RETURN NULL; END IF;
  IF strpos(t, '@') = 0 AND t !~ '[0-9]{8}' THEN RETURN t; END IF;
  SELECT array_agg(x ORDER BY length(x) DESC, x) INTO ph FROM (
    SELECT DISTINCT (regexp_matches(t, '\+?[0-9]{8,15}', 'g'))[1] AS x) s;
  FOR m IN SELECT x FROM (
      SELECT DISTINCT (regexp_matches(t, '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*', 'g'))[1] AS x) s
    ORDER BY length(x) DESC, x LOOP
    o := replace(o, m, app.yw_audit_fp(m));
  END LOOP;
  IF ph IS NOT NULL THEN
    FOREACH m IN ARRAY ph LOOP o := replace(o, m, app.yw_audit_fp(m)); END LOOP;
  END IF;
  RETURN o;
END $$;

-- impronta della riga: campi con lunghezza (nessuna ambiguità), orario in UTC al microsecondo
CREATE OR REPLACE FUNCTION app.yw_audit_row_hash(c text, s bigint, tid uuid, at timestamptz, afp text,
                                                 act text, dfp text, prev text) RETURNS text
LANGUAGE sql STABLE AS $$
  SELECT encode(sha256(convert_to(
    'v1|' || length(c) || ':' || c || '|' || s::text || '|' || coalesce(tid::text, '-') || '|'
    || to_char(at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US') || '|'
    || length(coalesce(afp, '')) || ':' || coalesce(afp, '') || '|'
    || length(coalesce(act, '')) || ':' || coalesce(act, '') || '|'
    || length(coalesce(dfp, '')) || ':' || coalesce(dfp, '') || '|' || prev, 'UTF8')), 'hex')
$$;

DO $$ BEGIN
  REVOKE EXECUTE ON FUNCTION app.yw_audit_fp(text) FROM PUBLIC;
  REVOKE EXECUTE ON FUNCTION app.yw_audit_pseudo(text) FROM PUBLIC;
END $$;

-- AC-06 (lotto D4): il trigger di sola aggiunta della mig 0184 resta; durante anonimizzazione e
-- conservazione (le due eccezioni dichiarate) si possono cambiare SOLO autore e dettaglio in chiaro,
-- mai la catena (sequenza, impronte, hash) né il contesto (azienda, azione, orario).
CREATE OR REPLACE FUNCTION app.yw_audit_append_only() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF coalesce(current_setting('app.audit_maintenance', true), '') = 'on' THEN
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    IF OLD.chain_seq IS NOT NULL AND (
         NEW.chain_seq IS DISTINCT FROM OLD.chain_seq OR NEW.prev_hash IS DISTINCT FROM OLD.prev_hash
      OR NEW.row_hash  IS DISTINCT FROM OLD.row_hash  OR NEW.actor_fp  IS DISTINCT FROM OLD.actor_fp
      OR NEW.detail_fp IS DISTINCT FROM OLD.detail_fp OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
      OR NEW.action    IS DISTINCT FROM OLD.action    OR NEW.at        IS DISTINCT FROM OLD.at
      OR NEW.id        IS DISTINCT FROM OLD.id) THEN
      RAISE EXCEPTION 'YW_AUDIT_CHAIN: la catena del registro attività non si modifica' USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'YW_AUDIT_APPEND_ONLY: il registro attività non si modifica' USING ERRCODE = '42501';
END $$;

-- Genesi e recupero delle righe esistenti: ogni catena parte da un'impronta di genesi fissa
-- (yw_audit_genesis); le righe già presenti vengono incatenate ora, in ordine (orario, id), sul
-- contenuto attuale (anonimizzazioni già fatte comprese). La catena prova l'integrità dal momento
-- di questa migrazione (backfill_at) in poi, non prima.
DO $$
DECLARE r record; c text; cur text := NULL; s bigint := 0; prev text; afp text; dfp text; h text;
BEGIN
  PERFORM set_config('app.audit_maintenance', 'on', true);
  FOR r IN SELECT id, tenant_id, at, actor, action, detail FROM app.audit_log
            WHERE chain_seq IS NULL ORDER BY coalesce(tenant_id::text, 'platform'), at, id LOOP
    c := coalesce(r.tenant_id::text, 'platform');
    IF cur IS DISTINCT FROM c THEN
      IF cur IS NOT NULL THEN
        UPDATE app.audit_chain SET last_seq = s, last_hash = prev, updated_at = now() WHERE chain = cur;
      END IF;
      INSERT INTO app.audit_chain(chain, genesis_hash, last_hash)
      VALUES (c, app.yw_audit_genesis(c), app.yw_audit_genesis(c)) ON CONFLICT (chain) DO NOTHING;
      SELECT last_seq, last_hash INTO s, prev FROM app.audit_chain WHERE chain = c;
      cur := c;
    END IF;
    s := s + 1;
    afp := app.yw_audit_pseudo(r.actor);
    dfp := app.yw_audit_pseudo(r.detail::text);
    h := app.yw_audit_row_hash(c, s, r.tenant_id, r.at, afp, r.action, dfp, prev);
    UPDATE app.audit_log SET chain_seq = s, prev_hash = prev, row_hash = h, actor_fp = afp, detail_fp = dfp
     WHERE id = r.id;
    prev := h;
  END LOOP;
  IF cur IS NOT NULL THEN
    UPDATE app.audit_chain SET last_seq = s, last_hash = prev, updated_at = now() WHERE chain = cur;
  END IF;
  UPDATE app.audit_chain SET backfill_seq = last_seq, backfill_at = now() WHERE backfill_at IS NULL;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS audit_log_chain_seq_key
  ON app.audit_log ((coalesce(tenant_id::text, 'platform')), chain_seq);

-- ogni nuova riga entra nella catena della sua azienda (o della piattaforma), qualunque sia il
-- punto del codice che la scrive; la riga di stato della catena serializza gli inserimenti
CREATE OR REPLACE FUNCTION app.yw_audit_chain_ins() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, app AS $$
DECLARE c text := coalesce(NEW.tenant_id::text, 'platform'); s bigint; p text;
BEGIN
  IF NEW.at IS NULL THEN NEW.at := now(); END IF;
  SELECT last_seq, last_hash INTO s, p FROM app.audit_chain WHERE chain = c FOR UPDATE;
  IF NOT FOUND THEN
    INSERT INTO app.audit_chain(chain, genesis_hash, last_hash)
    VALUES (c, app.yw_audit_genesis(c), app.yw_audit_genesis(c)) ON CONFLICT (chain) DO NOTHING;
    SELECT last_seq, last_hash INTO s, p FROM app.audit_chain WHERE chain = c FOR UPDATE;
  END IF;
  NEW.chain_seq := s + 1;
  NEW.prev_hash := p;
  NEW.actor_fp := app.yw_audit_pseudo(NEW.actor);
  NEW.detail_fp := app.yw_audit_pseudo(NEW.detail::text);
  NEW.row_hash := app.yw_audit_row_hash(c, NEW.chain_seq, NEW.tenant_id, NEW.at, NEW.actor_fp, NEW.action, NEW.detail_fp, p);
  UPDATE app.audit_chain SET last_seq = NEW.chain_seq, last_hash = NEW.row_hash, updated_at = now() WHERE chain = c;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS yw_audit_chain_ins ON app.audit_log;
CREATE TRIGGER yw_audit_chain_ins BEFORE INSERT ON app.audit_log
  FOR EACH ROW EXECUTE FUNCTION app.yw_audit_chain_ins();

-- Conservazione (azienda attiva): si cancella solo un PREFISSO contiguo della catena (le righe prima
-- della prima riga ancora da conservare) e si registra l'ancora (sequenza e impronta dell'ultima
-- riga cancellata), così la verifica riparte da lì. Il chiamante dichiara app.audit_maintenance.
CREATE OR REPLACE FUNCTION app.yw_audit_prune(c text, cutoff timestamptz) RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE ch record; keep_from bigint; mx bigint; h text; n bigint := 0;
BEGIN
  SELECT * INTO ch FROM app.audit_chain WHERE chain = c FOR UPDATE;
  IF NOT FOUND THEN RETURN 0; END IF;
  SELECT min(chain_seq) INTO keep_from FROM app.audit_log
   WHERE coalesce(tenant_id::text, 'platform') = c AND at >= cutoff;
  mx := coalesce(keep_from - 1, ch.last_seq);
  IF mx <= ch.pruned_seq THEN RETURN 0; END IF;
  SELECT row_hash INTO h FROM app.audit_log WHERE coalesce(tenant_id::text, 'platform') = c AND chain_seq = mx;
  IF h IS NULL THEN RETURN 0; END IF;
  DELETE FROM app.audit_log WHERE coalesce(tenant_id::text, 'platform') = c AND chain_seq <= mx;
  GET DIAGNOSTICS n = ROW_COUNT;
  UPDATE app.audit_chain SET pruned_seq = mx, pruned_hash = h, pruned_at = now(), updated_at = now() WHERE chain = c;
  RETURN n;
END $$;

-- AC-23: registro di un'azienda eliminata, a fine conservazione: cancellato tutto; resta solo la
-- riga di stato della catena (nessun dato personale) con testa, ancora e data della cancellazione.
CREATE OR REPLACE FUNCTION app.yw_audit_purge_chain(c text) RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE ch record; n bigint := 0;
BEGIN
  SELECT * INTO ch FROM app.audit_chain WHERE chain = c FOR UPDATE;
  IF NOT FOUND OR c = 'platform' THEN RETURN 0; END IF;
  DELETE FROM app.audit_log WHERE coalesce(tenant_id::text, 'platform') = c;
  GET DIAGNOSTICS n = ROW_COUNT;
  UPDATE app.audit_chain SET pruned_seq = last_seq, pruned_hash = last_hash, pruned_at = now(),
         purged_at = now(), updated_at = now() WHERE chain = c;
  RETURN n;
END $$;

-- Verifica: ricalcola la catena (riga per riga: sequenza senza buchi, impronta precedente, impronta
-- della riga), confronta la testa con lo stato della catena e controlla che autore e dettaglio in
-- chiaro corrispondano alla copia pseudonimizzata (differenze ammesse solo dove è passata
-- un'anonimizzazione GDPR registrata). Una riga di risultato per catena. p_chain NULL = tutte.
CREATE OR REPLACE FUNCTION app.yw_audit_verify(p_chain text) RETURNS SETOF jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, app AS $$
DECLARE
  r record; ch record; cur text := NULL; prev text; exp_seq bigint; n bigint; first_seq bigint; last_seq_seen bigint;
  last_h text; broken_seq bigint; problem text; altered bigint; anon bigint; nochain bigint; labels text[]; lab text; hit boolean;
  lmap jsonb;
BEGIN
  -- etichette delle anonimizzazioni GDPR registrate, per catena (le sole riscritture ammesse)
  SELECT coalesce(jsonb_object_agg(c, l), '{}'::jsonb) INTO lmap FROM (
    SELECT coalesce(x.tenant_id::text, 'platform') AS c, jsonb_agg(DISTINCT 'anonimizzato-' || left(x.detail->>'user', 8)) AS l
      FROM app.audit_log x WHERE x.action = 'gdpr_anonymize' AND x.detail ? 'user'
       AND (p_chain IS NULL OR coalesce(x.tenant_id::text, 'platform') = p_chain) GROUP BY 1) g;
  FOR r IN SELECT coalesce(a.tenant_id::text, 'platform') AS c, a.chain_seq, a.prev_hash, a.row_hash, a.tenant_id, a.at,
                  a.actor, a.action, a.detail, a.actor_fp, a.detail_fp
             FROM app.audit_log a
            WHERE p_chain IS NULL OR coalesce(a.tenant_id::text, 'platform') = p_chain
            ORDER BY 1, 2 NULLS FIRST LOOP
    IF cur IS DISTINCT FROM r.c THEN
      IF cur IS NOT NULL THEN
        IF broken_seq IS NULL AND (last_seq_seen IS DISTINCT FROM ch.last_seq OR last_h IS DISTINCT FROM ch.last_hash) THEN
          broken_seq := coalesce(last_seq_seen, 0) + 1; problem := 'righe finali mancanti o testa della catena diversa';
        END IF;
        RETURN NEXT jsonb_build_object('chain', cur, 'rows', n, 'first_seq', first_seq, 'last_seq', last_seq_seen,
          'ok', broken_seq IS NULL AND altered = 0 AND nochain = 0, 'broken_at_seq', broken_seq, 'problem', problem,
          'altered_rows', altered, 'anonymized_rows', anon, 'unchained_rows', nochain, 'head_hash', ch.last_hash,
          'backfill_seq', ch.backfill_seq, 'backfill_at', ch.backfill_at, 'pruned_seq', ch.pruned_seq,
          'tenant_deleted_at', ch.tenant_deleted_at);
      END IF;
      cur := r.c; n := 0; first_seq := NULL; last_seq_seen := NULL; last_h := NULL; broken_seq := NULL; problem := NULL;
      altered := 0; anon := 0; nochain := 0;
      SELECT * INTO ch FROM app.audit_chain WHERE chain = cur;
      IF NOT FOUND THEN
        ch := NULL;
        SELECT cur AS chain, app.yw_audit_genesis(cur) AS genesis_hash, -1::bigint AS last_seq, ''::text AS last_hash,
               0::bigint AS pruned_seq, NULL::text AS pruned_hash, 0::bigint AS backfill_seq, NULL::timestamptz AS backfill_at,
               NULL::timestamptz AS tenant_deleted_at INTO ch;
        problem := 'catena senza stato';
      END IF;
      prev := CASE WHEN ch.pruned_seq > 0 THEN ch.pruned_hash ELSE ch.genesis_hash END;
      exp_seq := ch.pruned_seq + 1;
      labels := ARRAY(SELECT jsonb_array_elements_text(coalesce(lmap->cur, '[]'::jsonb)));
    END IF;
    n := n + 1;
    IF r.chain_seq IS NULL THEN
      nochain := nochain + 1;
      CONTINUE;
    END IF;
    IF first_seq IS NULL THEN first_seq := r.chain_seq; END IF;
    IF broken_seq IS NULL THEN
      IF r.chain_seq <> exp_seq THEN
        broken_seq := exp_seq; problem := 'righe mancanti nella sequenza';
      ELSIF r.prev_hash IS DISTINCT FROM prev THEN
        broken_seq := r.chain_seq; problem := 'impronta della riga precedente diversa';
      ELSIF r.row_hash IS DISTINCT FROM app.yw_audit_row_hash(cur, r.chain_seq, r.tenant_id, r.at, r.actor_fp, r.action, r.detail_fp, r.prev_hash) THEN
        broken_seq := r.chain_seq; problem := 'contenuto della riga modificato';
      END IF;
    END IF;
    IF app.yw_audit_pseudo(r.actor) IS DISTINCT FROM r.actor_fp OR app.yw_audit_pseudo(r.detail::text) IS DISTINCT FROM r.detail_fp THEN
      hit := false;
      IF labels IS NOT NULL THEN
        FOREACH lab IN ARRAY labels LOOP
          IF strpos(r.actor, lab) > 0 OR strpos(coalesce(r.detail::text, ''), lab) > 0 THEN hit := true; EXIT; END IF;
        END LOOP;
      END IF;
      IF hit THEN anon := anon + 1; ELSE altered := altered + 1; END IF;
    END IF;
    prev := r.row_hash; exp_seq := r.chain_seq + 1; last_seq_seen := r.chain_seq; last_h := r.row_hash;
  END LOOP;
  IF cur IS NOT NULL THEN
    IF broken_seq IS NULL AND (last_seq_seen IS DISTINCT FROM ch.last_seq OR last_h IS DISTINCT FROM ch.last_hash) THEN
      broken_seq := coalesce(last_seq_seen, 0) + 1; problem := 'righe finali mancanti o testa della catena diversa';
    END IF;
    RETURN NEXT jsonb_build_object('chain', cur, 'rows', n, 'first_seq', first_seq, 'last_seq', last_seq_seen,
      'ok', broken_seq IS NULL AND altered = 0 AND nochain = 0, 'broken_at_seq', broken_seq, 'problem', problem,
      'altered_rows', altered, 'anonymized_rows', anon, 'unchained_rows', nochain, 'head_hash', ch.last_hash,
      'backfill_seq', ch.backfill_seq, 'backfill_at', ch.backfill_at, 'pruned_seq', ch.pruned_seq,
      'tenant_deleted_at', ch.tenant_deleted_at);
  END IF;
  -- catene senza righe: integre solo se tutte le righe sono state tolte dalla conservazione
  FOR ch IN SELECT * FROM app.audit_chain c2
             WHERE (p_chain IS NULL OR c2.chain = p_chain)
               AND NOT EXISTS (SELECT 1 FROM app.audit_log a WHERE coalesce(a.tenant_id::text, 'platform') = c2.chain) LOOP
    RETURN NEXT jsonb_build_object('chain', ch.chain, 'rows', 0, 'ok', ch.pruned_seq = ch.last_seq,
      'broken_at_seq', CASE WHEN ch.pruned_seq = ch.last_seq THEN NULL ELSE ch.pruned_seq + 1 END,
      'problem', CASE WHEN ch.pruned_seq = ch.last_seq THEN NULL ELSE 'righe mancanti' END,
      'altered_rows', 0, 'anonymized_rows', 0, 'unchained_rows', 0, 'head_hash', ch.last_hash,
      'pruned_seq', ch.pruned_seq, 'purged_at', ch.purged_at, 'tenant_deleted_at', ch.tenant_deleted_at);
  END LOOP;
END $$;
DO $$ BEGIN
  REVOKE EXECUTE ON FUNCTION app.yw_audit_verify(text) FROM PUBLIC;
  REVOKE EXECUTE ON FUNCTION app.yw_audit_prune(text, timestamptz) FROM PUBLIC;
  REVOKE EXECUTE ON FUNCTION app.yw_audit_purge_chain(text) FROM PUBLIC;
END $$;

-- =============================================================================================
-- AC-23: registro attività di un'azienda eliminata. Le sue righe restano per il periodo scelto nei
-- Parametri della piattaforma (privacy.registro_azienda_eliminata_giorni), poi il giro di
-- conservazione le cancella. Aziende eliminate prima di oggi: data dall'evento delete_tenant del
-- registro della piattaforma, altrimenti dall'ultima riga del loro registro.
-- =============================================================================================
WITH del AS (SELECT p.detail->>'tenant_id' AS chain, max(p.at) AS at FROM app.audit_log p
              WHERE p.tenant_id IS NULL AND p.action = 'delete_tenant' GROUP BY 1),
     last AS (SELECT a.tenant_id::text AS chain, max(a.at) AS at FROM app.audit_log a
               WHERE a.tenant_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM app.tenants t WHERE t.id = a.tenant_id) GROUP BY 1)
UPDATE app.audit_chain c SET tenant_deleted_at = coalesce(del.at, last.at, now())
  FROM app.audit_chain c0 LEFT JOIN del ON del.chain = c0.chain LEFT JOIN last ON last.chain = c0.chain
 WHERE c.chain = c0.chain AND c.chain <> 'platform' AND c.tenant_deleted_at IS NULL
   AND NOT EXISTS (SELECT 1 FROM app.tenants t WHERE t.id::text = c.chain);

-- =============================================================================================
-- AI-07: la conferma privacy di un processo AI con dati personali vale per il fornitore (e
-- l'indirizzo) mostrati nell'avviso. Cambio di fornitore o di indirizzo = processi spenti fino a
-- una nuova conferma. Le conferme già date valgono per il fornitore configurato oggi.
-- =============================================================================================
ALTER TABLE app.ai_features ADD COLUMN IF NOT EXISTS ack_provider text;
ALTER TABLE app.ai_features ADD COLUMN IF NOT EXISTS ack_host text;
ALTER TABLE app.ai_features ADD COLUMN IF NOT EXISTS ack_at timestamptz;
ALTER TABLE app.ai_features ADD COLUMN IF NOT EXISTS ack_by text;
ALTER TABLE app.ai_features ADD COLUMN IF NOT EXISTS off_reason text;
UPDATE app.ai_features f
   SET ack_provider = c.provider,
       ack_host = lower(substring(c.base_url from '^[A-Za-z]+://([^/?#]+)')),
       ack_at = now(), ack_by = 'migrazione 0190 (conferma precedente)'
  FROM app.ai_connections c
 WHERE c.tenant_id = f.tenant_id AND f.enabled AND f.ack_provider IS NULL
   AND f.feature IN ('assistant','agent','incident_summary','checkin_anomaly','interventi_assist',
                     'consuntivi_summary','voice_diary','scenario_analysis');

-- =============================================================================================
-- AI-12: indirizzo del fornitore AI solo https; http ammesso solo verso la macchina stessa
-- (loopback) o verso una rete interna DICHIARATA dal superadmin (registrato nel registro).
-- Le connessioni già esistenti in http verso un indirizzo IP privato vengono dichiarate d'ufficio,
-- con una riga nel registro dell'azienda, per non spegnere un'installazione on-prem funzionante.
-- =============================================================================================
ALTER TABLE app.ai_connections ADD COLUMN IF NOT EXISTS onprem_declared boolean NOT NULL DEFAULT false;
ALTER TABLE app.ai_connections ADD COLUMN IF NOT EXISTS onprem_declared_by text;
ALTER TABLE app.ai_connections ADD COLUMN IF NOT EXISTS onprem_declared_at timestamptz;
DO $$
DECLARE r record; ip inet;
BEGIN
  FOR r IN SELECT tenant_id, base_url, substring(base_url from '^[Hh][Tt][Tt][Pp]://([0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3})(?::[0-9]+)?(?:/|$)') AS h
             FROM app.ai_connections WHERE NOT onprem_declared LOOP
    CONTINUE WHEN r.h IS NULL;
    BEGIN ip := r.h::inet; EXCEPTION WHEN others THEN CONTINUE; END;
    IF ip << '10.0.0.0/8'::inet OR ip << '172.16.0.0/12'::inet OR ip << '192.168.0.0/16'::inet THEN
      UPDATE app.ai_connections SET onprem_declared = true, onprem_declared_by = 'migrazione 0190 (configurazione esistente)',
             onprem_declared_at = now() WHERE tenant_id = r.tenant_id;
      INSERT INTO app.audit_log(tenant_id, actor, action, detail)
      VALUES (r.tenant_id, 'sistema', 'ai_onprem_declared',
              jsonb_build_object('base_url', r.base_url, 'motivo',
                'AI-12: connessione AI esistente in http verso una rete interna, dichiarata d''ufficio come server on-prem'));
    END IF;
  END LOOP;
END $$;
