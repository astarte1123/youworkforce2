-- Lotto 0 AI (01/12/2026): la trascrizione vocale (nota vocale del diario) è offerta solo se il
-- server AI la sa fare DAVVERO. Prima bastava che nella connessione ci fosse un percorso di
-- trascrizione: un server senza trascrizione (es. llama.cpp, che risponde 501) risultava
-- «supportato» e la nota vocale falliva solo quando il lavoratore la usava.
-- Esito del controllo reale, per connessione:
--   stt_available  NULL = non ancora verificata (comportamento di prima: si prova),
--                  true = il server ha trascritto un audio di prova,
--                  false = il server non trascrive (404/405/501) o il controllo è fallito;
--   stt_checked_at quando è stato fatto il controllo (orologio del database, come updated_at);
--   stt_detail     esito in parole, mostrato al gestore della piattaforma e all'azienda.
-- Si azzera quando cambia la connessione (fornitore, indirizzo, chiave, modello, percorso) e si
-- ricalcola con «Verifica collegamento»; una trascrizione fallita con 404/405/501 lo aggiorna.
ALTER TABLE app.ai_connections ADD COLUMN IF NOT EXISTS stt_available boolean;
ALTER TABLE app.ai_connections ADD COLUMN IF NOT EXISTS stt_checked_at timestamptz;
ALTER TABLE app.ai_connections ADD COLUMN IF NOT EXISTS stt_detail text;
