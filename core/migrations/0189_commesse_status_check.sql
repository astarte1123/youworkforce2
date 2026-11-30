-- Revisione lotto D3 (CA-04b, decisione PO 30/11/2026): lo stato di una commessa è uno dei quattro
-- noti (pianificato, in_corso, sospeso, chiuso). Uno stato scritto diversamente (es. «Chiuso»,
-- «closed») sfuggirebbe ai blocchi della commessa chiusa. Le API già lo rifiutano; il vincolo lo
-- garantisce anche nel database. Idempotente. NOT VALID + VALIDATE separato: se un'installazione
-- avesse righe vecchie con stati diversi il vincolo vale comunque per ogni nuova scrittura e la
-- migrazione non si ferma (le righe vecchie restano da correggere a mano, segnalate nel log).
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'commesse_status_known' AND conrelid = 'app.commesse'::regclass) THEN
    ALTER TABLE app.commesse ADD CONSTRAINT commesse_status_known
      CHECK (status IN ('pianificato','in_corso','sospeso','chiuso')) NOT VALID;
  END IF;
  BEGIN
    ALTER TABLE app.commesse VALIDATE CONSTRAINT commesse_status_known;
  EXCEPTION WHEN check_violation THEN
    RAISE WARNING 'commesse con stato sconosciuto: il vincolo commesse_status_known vale per le nuove scritture, correggere le righe esistenti';
  END;
END $$;
