-- Fase P del collaudo (29/11/2026): durata dell'accesso impostabile dall'azienda (pagina «Parametri»).
-- `client` distingue l'accesso alla console da quello dell'app del lavoratore:
--   console : durata fissa dal login (accesso.console_ore, predefinito 12 ore, come prima)
--   app     : si rinnova mentre l'app è in uso; scade dopo accesso.app_giorni di NON utilizzo.
-- Prima ogni sessione durava 12 ore fisse: l'app del lavoratore tornava alla schermata di accesso a
-- metà di un turno lungo e un SOS premuto in quel momento non partiva.
ALTER TABLE app.sessions ADD COLUMN IF NOT EXISTS client text NOT NULL DEFAULT 'console'
    CHECK (client IN ('console','app'));
-- durata scelta al login (secondi): il rinnovo dell'app la riusa senza rileggere i parametri a ogni richiesta
ALTER TABLE app.sessions ADD COLUMN IF NOT EXISTS ttl_s integer NOT NULL DEFAULT 43200;
