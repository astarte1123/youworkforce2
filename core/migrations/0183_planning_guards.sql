-- 0183 — Audit 30/11/2026, lotto PL (pianificazione / integrazioni) medi e bassi.
--
-- PL-13: ogni modifica di un intervento o di un consuntivo aggiorna updated_at, anche quando chi
-- scrive se ne dimentica (prima l'avvio del lavoro scriveva work_started_at senza updated_at e
-- l'ERP non riceveva mai l'ora di inizio dall'elenco delle modifiche). Se l'UPDATE imposta già
-- updated_at a un valore diverso, resta il suo.
CREATE OR REPLACE FUNCTION app.yw_touch_updated_at() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.updated_at IS NOT DISTINCT FROM OLD.updated_at THEN
    NEW.updated_at := now();
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS yw_touch_updated_at ON app.work_orders;
CREATE TRIGGER yw_touch_updated_at BEFORE UPDATE ON app.work_orders
  FOR EACH ROW EXECUTE FUNCTION app.yw_touch_updated_at();
DROP TRIGGER IF EXISTS yw_touch_updated_at ON app.timesheets;
CREATE TRIGGER yw_touch_updated_at BEFORE UPDATE ON app.timesheets
  FOR EACH ROW EXECUTE FUNCTION app.yw_touch_updated_at();

-- PL-04: l'elenco delle modifiche verso l'ERP si ferma prima dell'inizio della più vecchia
-- transazione di scrittura ancora aperta. updated_at=now() vale l'INIZIO della transazione di chi
-- scrive: una modifica iniziata prima della lettura e confermata dopo sarebbe altrimenti saltata
-- per sempre. La funzione restituisce solo un istante (nessun dato di altre aziende); SECURITY
-- DEFINER perché il ruolo applicativo non vede le transazioni delle altre connessioni.
CREATE OR REPLACE FUNCTION app.yw_oldest_write_xact() RETURNS timestamptz
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
  SELECT min(xact_start) FROM pg_stat_activity
   WHERE datname = current_database() AND pid <> pg_backend_pid()
     AND backend_xid IS NOT NULL AND xact_start IS NOT NULL
$$;
REVOKE ALL ON FUNCTION app.yw_oldest_write_xact() FROM PUBLIC;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_rt') THEN
    GRANT EXECUTE ON FUNCTION app.yw_oldest_write_xact() TO app_rt;
  END IF;
END $$;
