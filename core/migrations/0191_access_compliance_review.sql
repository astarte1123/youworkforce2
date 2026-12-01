-- Revisione del lotto D4 (accesso e compliance, decisioni PO del 30/11/2026). Idempotente.
-- AI-12: aggiornamento delle connessioni AI on-prem esistenti (https verso IP interni, rete condivisa
--        100.64/10, nomi di server che la migrazione non può risolvere).
-- AC-06: la verifica della catena ammette una differenza tra testo in chiaro e copia pseudonimizzata
--        SOLO se è proprio la sostituzione fatta dall'anonimizzazione GDPR (impronta della vecchia
--        email/telefono -> etichetta «anonimizzato-…»), non una qualsiasi modifica di una riga che
--        contiene un'etichetta.

-- =============================================================================================
-- AI-12: connessioni AI salvate prima della regola.
--  * indirizzo IP di rete interna scritto nell'indirizzo (http O https; 10/8, 172.16/12, 192.168/16,
--    100.64/10 tranne i metadati Alibaba 100.100.100.200, 198.18/15, fc00::/7): dichiarate d'ufficio
--    come server on-prem, con una riga nel registro dell'azienda;
--  * nome di server (la migrazione non può risolverlo): segnate `onprem_legacy_check`; al primo uso il
--    core risolve il nome e, se punta a una rete interna (mai a indirizzi vietati), dichiara d'ufficio
--    il server on-prem e lo registra (ai::ai_legacy_onprem). Il primo salvataggio del superadmin toglie
--    il segno.
-- =============================================================================================
ALTER TABLE app.ai_connections ADD COLUMN IF NOT EXISTS onprem_legacy_check boolean NOT NULL DEFAULT false;
DO $$
DECLARE r record; hp text; h text; ip inet;
BEGIN
  FOR r IN SELECT tenant_id, base_url FROM app.ai_connections WHERE NOT onprem_declared LOOP
    hp := lower(substring(r.base_url from '^[A-Za-z][A-Za-z0-9+.-]*://(?:[^@/?#]*@)?([^/?#]+)'));
    CONTINUE WHEN hp IS NULL OR hp = '';
    IF left(hp, 1) = '[' THEN h := substring(hp from '^\[([^]]+)\]');
    ELSE h := split_part(hp, ':', 1); END IF;
    ip := NULL;
    BEGIN ip := h::inet; EXCEPTION WHEN others THEN ip := NULL; END;
    IF ip IS NULL THEN
      UPDATE app.ai_connections SET onprem_legacy_check = true WHERE tenant_id = r.tenant_id;
    ELSIF ip << '10.0.0.0/8'::inet OR ip << '172.16.0.0/12'::inet OR ip << '192.168.0.0/16'::inet
       OR (ip << '100.64.0.0/10'::inet AND ip <> '100.100.100.200'::inet) OR ip << '198.18.0.0/15'::inet
       OR ip << 'fc00::/7'::inet THEN
      UPDATE app.ai_connections SET onprem_declared = true,
             onprem_declared_by = 'migrazione 0191 (configurazione esistente)', onprem_declared_at = now()
       WHERE tenant_id = r.tenant_id;
      INSERT INTO app.audit_log(tenant_id, actor, action, detail)
      VALUES (r.tenant_id, 'sistema', 'ai_onprem_declared',
              jsonb_build_object('base_url', r.base_url, 'motivo',
                'AI-12: connessione AI esistente verso un indirizzo della rete interna, dichiarata d''ufficio come server on-prem'));
    END IF;
  END LOOP;
END $$;

-- =============================================================================================
-- AC-06: impronte delle identità anonimizzate.
-- Da ora l'anonimizzazione GDPR scrive nella sua riga del registro (azione gdpr_anonymize, dentro la
-- catena e quindi immutabile) l'impronta con chiave della vecchia email e del vecchio telefono
-- (`fp`, mai il valore in chiaro). Per le anonimizzazioni fatte prima, la migrazione ricava le
-- impronte dalle righe che riportano l'etichetta (impronte presenti nella copia pseudonimizzata
-- ma non più nel testo in chiaro) e le registra in una riga gdpr_anonymize_fp della stessa catena.
-- Si usano solo righe con una sola etichetta di anonimizzazione (nessuna ambiguità).
-- =============================================================================================
DO $$
DECLARE g record; lab text; fps jsonb;
BEGIN
  FOR g IN SELECT x.tenant_id, coalesce(x.tenant_id::text, 'platform') AS c, x.detail->>'user' AS u
             FROM app.audit_log x
            WHERE x.action = 'gdpr_anonymize' AND x.detail ? 'user' AND NOT (x.detail ? 'fp')
              AND NOT EXISTS (SELECT 1 FROM app.audit_log y
                               WHERE y.action = 'gdpr_anonymize_fp' AND y.detail->>'user' = x.detail->>'user'
                                 AND coalesce(y.tenant_id::text, 'platform') = coalesce(x.tenant_id::text, 'platform'))
            GROUP BY 1, 2, 3 LOOP
    lab := 'anonimizzato-' || left(g.u, 8);
    SELECT coalesce(jsonb_agg(DISTINCT t.tok), '[]'::jsonb) INTO fps FROM (
      SELECT (regexp_matches(coalesce(a.actor_fp, '') || ' ' || coalesce(a.detail_fp, ''), 'fp:[0-9a-f]{24}', 'g'))[1] AS tok,
             app.yw_audit_pseudo(a.actor) || ' ' || coalesce(app.yw_audit_pseudo(a.detail::text), '') AS now_ps
        FROM app.audit_log a
       WHERE coalesce(a.tenant_id::text, 'platform') = g.c AND a.chain_seq IS NOT NULL
         AND (strpos(a.actor, lab) > 0 OR strpos(coalesce(a.detail::text, ''), lab) > 0)
         AND (app.yw_audit_pseudo(a.actor) IS DISTINCT FROM a.actor_fp
              OR app.yw_audit_pseudo(a.detail::text) IS DISTINCT FROM a.detail_fp)
         -- una sola etichetta nella riga
         AND (SELECT count(DISTINCT m[1]) FROM regexp_matches(a.actor || ' ' || coalesce(a.detail::text, ''),
                                                              'anonimizzato-[0-9a-f]{8}', 'g') m) = 1
    ) t WHERE strpos(t.now_ps, t.tok) = 0;
    CONTINUE WHEN jsonb_array_length(fps) = 0;
    INSERT INTO app.audit_log(tenant_id, actor, action, detail)
    VALUES (g.tenant_id, 'sistema', 'gdpr_anonymize_fp',
            jsonb_build_object('user', g.u, 'fp', fps, 'motivo',
              'AC-06 (migrazione 0191): impronte della persona anonimizzata prima della regola, ricavate dal registro'));
  END LOOP;
END $$;

-- Verifica della catena (sostituisce quella della 0190). Come prima: sequenza senza buchi, impronta
-- precedente, impronta della riga, testa della catena. Testo in chiaro contro copia pseudonimizzata:
-- uguali, oppure («riga anonimizzata») uguali dopo aver portato su entrambi i lati l'impronta di ogni
-- identità anonimizzata nella catena (fp registrata) e la sua etichetta alla stessa forma. Qualsiasi
-- altra differenza è una «riga modificata», anche se la riga contiene un'etichetta.
CREATE OR REPLACE FUNCTION app.yw_audit_verify(p_chain text) RETURNS SETOF jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, app AS $$
DECLARE
  r record; ch record; cur text := NULL; prev text; exp_seq bigint; n bigint; first_seq bigint; last_seq_seen bigint;
  last_h text; broken_seq bigint; problem text; altered bigint; anon bigint; nochain bigint;
  pmap jsonb; pairs jsonb; pr jsonb; pa text; pd text; fa text; fd text;
BEGIN
  -- per catena: coppie [impronta della vecchia identità, etichetta pseudonimizzata]
  SELECT coalesce(jsonb_object_agg(c, l), '{}'::jsonb) INTO pmap FROM (
    SELECT c, jsonb_agg(DISTINCT jsonb_build_array(f, app.yw_audit_pseudo('anonimizzato-' || u))) AS l FROM (
      SELECT coalesce(x.tenant_id::text, 'platform') AS c, left(x.detail->>'user', 8) AS u,
             jsonb_array_elements_text(x.detail->'fp') AS f
        FROM app.audit_log x
       WHERE x.action IN ('gdpr_anonymize', 'gdpr_anonymize_fp') AND x.detail ? 'user'
         AND jsonb_typeof(x.detail->'fp') = 'array'
         AND (p_chain IS NULL OR coalesce(x.tenant_id::text, 'platform') = p_chain)) z
     WHERE f ~ '^fp:[0-9a-f]{24}$'
     GROUP BY c) g;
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
      pairs := coalesce(pmap->cur, '[]'::jsonb);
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
    pa := app.yw_audit_pseudo(r.actor); pd := app.yw_audit_pseudo(r.detail::text);
    IF pa IS DISTINCT FROM r.actor_fp OR pd IS DISTINCT FROM r.detail_fp THEN
      fa := r.actor_fp; fd := r.detail_fp;
      FOR pr IN SELECT * FROM jsonb_array_elements(pairs) LOOP
        pa := replace(pa, pr->>0, pr->>1); pd := replace(pd, pr->>0, pr->>1);
        fa := replace(fa, pr->>0, pr->>1); fd := replace(fd, pr->>0, pr->>1);
      END LOOP;
      IF jsonb_array_length(pairs) > 0 AND pa IS NOT DISTINCT FROM fa AND pd IS NOT DISTINCT FROM fd THEN
        anon := anon + 1;
      ELSE
        altered := altered + 1;
      END IF;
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
END $$;
