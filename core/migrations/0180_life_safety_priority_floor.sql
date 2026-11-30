-- Audit 30/11/2026 (SL-14): il pavimento della priorità dei salva-vita esisteva solo nel codice Rust
-- (api::priority_from_config). Il DB aveva priorità predefinita 1 e nessun vincolo: un inserimento da
-- un percorso che non passa dal calcolo (seed, script, versioni vecchie) lasciava un SOS a priorità
-- bassa. Ora un trigger porta a 2 (media) qualunque salva-vita sotto 2.
CREATE OR REPLACE FUNCTION app.yw_life_safety_priority() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.etype IN ('sos','man_down','immobilita','mancato_checkin','perdita_contatto') AND COALESCE(NEW.priority,0) < 2 THEN
    NEW.priority := 2;
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS yw_life_safety_priority ON app.incidents;
CREATE TRIGGER yw_life_safety_priority BEFORE INSERT OR UPDATE OF priority, etype ON app.incidents
  FOR EACH ROW EXECUTE FUNCTION app.yw_life_safety_priority();
-- allarmi salva-vita ancora aperti sotto il pavimento
UPDATE app.incidents SET priority=2
 WHERE state<>'chiuso' AND priority<2 AND etype IN ('sos','man_down','immobilita','mancato_checkin','perdita_contatto');
