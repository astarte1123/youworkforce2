-- Lotto 3 AI «Documenti», revisione (01/12/2026). Idempotente.
--
-- 1) Interventi: data di completamento vera. Prima i report contavano come «completati nel periodo» gli
--    interventi completati con l'ULTIMO aggiornamento nel periodo (updated_at), che cambia a ogni modifica,
--    anche indiretta (cliente cancellato: ON DELETE SET NULL; blocco del piano; firma). completed_at si scrive
--    solo nel passaggio a «completato» (field::order_transition, orologio di dominio st.clock).
--    Recupero dei completamenti già fatti dal registro attività («order_complete», con l'id dell'intervento):
--    l'ora del registro è quella della richiesta. Gli interventi completati senza riga nel registro (prima
--    del registro o fuori dalla console) restano con completed_at NULL e non sono «completati nel periodo».
--    Durante il recupero il trigger di updated_at è sospeso: l'elenco delle modifiche verso l'ERP non deve
--    rimandare tutti gli interventi completati.
ALTER TABLE app.work_orders ADD COLUMN IF NOT EXISTS completed_at timestamptz;
ALTER TABLE app.work_orders DISABLE TRIGGER yw_touch_updated_at;
UPDATE app.work_orders o SET completed_at = a.at
  FROM (SELECT tenant_id, (detail->>'order')::uuid AS oid, max(at) AS at
          FROM app.audit_log
         WHERE action = 'order_complete' AND detail ? 'order'
           AND (detail->>'order') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
         GROUP BY 1, 2) a
 WHERE o.id = a.oid AND o.tenant_id = a.tenant_id AND o.state = 'completato' AND o.completed_at IS NULL;
ALTER TABLE app.work_orders ENABLE TRIGGER yw_touch_updated_at;
CREATE INDEX IF NOT EXISTS work_orders_completed_idx ON app.work_orders(tenant_id, completed_at) WHERE completed_at IS NOT NULL;

-- 2) Impronte dei testi dell'AI: anche la sezione del documento (rapporto sull'allarme). Un'impronta di una
--    sezione non marca un'altra sezione.
ALTER TABLE app.ai_drafts ADD COLUMN IF NOT EXISTS section text;

-- 3) Rapporto firmato: ruolo di chi firma fotografato alla firma (il rapporto mostra nome e ruolo di allora,
--    non quelli di adesso; dopo un'anonimizzazione resta «persona anonimizzata»).
ALTER TABLE app.incident_reports ADD COLUMN IF NOT EXISTS signer_role text;
