-- Regole del sigillo «Privacy e sicurezza verificate» (04/12/2026, docs/sigillo-privacy-sicurezza.md). Idempotente.
-- Il superadmin decide quali controlli sono richiesti per il sigillo (Parametri della piattaforma ›
-- Sigillo privacy e sicurezza). I valori predefiniti stanno nel DB: tutti i controlli richiesti,
-- conservazione massima 10 anni, backup entro 26 ore, conservazione proposta alle aziende nuove 5 anni.
-- Un valore già scelto non viene toccato.
INSERT INTO app.platform_settings(key, value, updated_by) VALUES
  ('sigillo.richiesto_registro', '1', 'predefinito di prodotto'),
  ('sigillo.richiesto_conservazione', '1', 'predefinito di prodotto'),
  ('sigillo.richiesto_mfa', '1', 'predefinito di prodotto'),
  ('sigillo.richiesto_https', '1', 'predefinito di prodotto'),
  ('sigillo.richiesto_prova', '1', 'predefinito di prodotto'),
  ('sigillo.richiesto_backup', '1', 'predefinito di prodotto'),
  ('sigillo.richiesto_ai_sanitari', '1', 'predefinito di prodotto'),
  ('sigillo.richiesto_canali', '1', 'predefinito di prodotto'),
  ('sigillo.richiesto_prove', '1', 'predefinito di prodotto'),
  ('sigillo.conservazione_max_giorni', '3650', 'predefinito di prodotto'),
  ('backup.ore_massime', '26', 'predefinito di prodotto'),
  ('privacy.conservazione_predefinita_giorni', '1825', 'predefinito di prodotto')
ON CONFLICT (key) DO NOTHING;

-- Documenti: i controlli NON superati che il superadmin non richiedeva quando il documento è nato
-- (il timbro c'era grazie a quella regola: si dice, nel documento e nella verifica).
ALTER TABLE app.issued_documents ADD COLUMN IF NOT EXISTS not_required text[] NOT NULL DEFAULT '{}';
