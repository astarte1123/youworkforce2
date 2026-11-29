-- Fase P del collaudo (29/11/2026): ronde.
-- 1) Tolleranze dell'orario per ogni piano di ronda (prima fisse nel codice: mezzo intervallo di
--    anticipo, un intervallo intero di ritardo). NULL = valore predefinito ricavato dalla cadenza.
--      early_min : quanto prima dell'orario previsto la ronda può partire e valere per quell'orario
--      late_min  : entro quanto dopo l'orario deve partire; oltre scatta «Ronda mancata»
-- 2) Nuovo tipo di allarme «Ronda abbandonata» (decisione PO 29/11/2026): una ronda avviata e mai
--    chiusa apre un allarme in Centrale con l'escalation normale (non salva-vita).
ALTER TABLE app.patrol_schedules ADD COLUMN IF NOT EXISTS early_min integer CHECK (early_min BETWEEN 0 AND 720);
ALTER TABLE app.patrol_schedules ADD COLUMN IF NOT EXISTS late_min  integer CHECK (late_min BETWEEN 1 AND 720);

INSERT INTO app.event_types(code,label,category,description,sort) VALUES
 ('ronda_abbandonata','Ronda abbandonata','ronde','Una ronda è stata avviata e non è mai stata chiusa: la guardia potrebbe essere in difficoltà.',86)
ON CONFLICT (code) DO NOTHING;
