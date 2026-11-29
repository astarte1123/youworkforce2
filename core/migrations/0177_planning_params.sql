-- Fase P (29/11/2026): i criteri della pianificazione automatica si impostano dalla pagina
-- Pianificazione → Impostazioni invece di essere fissi nel codice. Valori predefiniti = quelli che
-- erano cablati: nessun cambiamento per chi non li tocca.
--  * default_minutes: durata di un intervento senza stima né tipo di attività (prima 60).
--  * overtime_weight: un minuto di straordinario conta come N minuti di spostamento (prima 2).
--  * day_shift_minutes: spostare un intervento di un giorno dalla data voluta «costa» come N minuti
--    di spostamento (prima 45).
--  * team_change_minutes: cambiare la squadra già assegnata costa come N minuti (prima 20).
--  * weather_minutes: lavorare con meteo sfavorevole costa come N minuti (prima 600 = 10 ore);
--    vale solo con weather_policy = 'evita'.
ALTER TABLE app.planning_settings
    ADD COLUMN IF NOT EXISTS default_minutes     int NOT NULL DEFAULT 60  CHECK (default_minutes BETWEEN 15 AND 480),
    ADD COLUMN IF NOT EXISTS overtime_weight     int NOT NULL DEFAULT 2   CHECK (overtime_weight BETWEEN 1 AND 10),
    ADD COLUMN IF NOT EXISTS day_shift_minutes   int NOT NULL DEFAULT 45  CHECK (day_shift_minutes BETWEEN 0 AND 600),
    ADD COLUMN IF NOT EXISTS team_change_minutes int NOT NULL DEFAULT 20  CHECK (team_change_minutes BETWEEN 0 AND 600),
    ADD COLUMN IF NOT EXISTS weather_minutes     int NOT NULL DEFAULT 600 CHECK (weather_minutes BETWEEN 60 AND 2880);

-- Pilota: entro quanti minuti dall'orario proposto un intervento conta ancora come «accettato senza
-- modifiche» (prima 30 fissi). Per pilota: è la definizione della misura, decisa all'avvio.
ALTER TABLE app.planning_pilots
    ADD COLUMN IF NOT EXISTS accept_tolerance_min int NOT NULL DEFAULT 30 CHECK (accept_tolerance_min BETWEEN 0 AND 240);
