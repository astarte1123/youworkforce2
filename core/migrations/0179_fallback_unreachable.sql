-- Audit 30/11/2026 (ES-01): la rete di ultima istanza parte anche quando il gruppo ha reperibili ma
-- nessuno è raggiungibile (telefono mancante, recapito in opt-out, tutti gli invii falliti). Nuovo
-- motivo «irraggiungibili»: senza, l'inserimento falliva in silenzio e la rete non partiva.
ALTER TABLE app.esc_fallback_state DROP CONSTRAINT IF EXISTS esc_fallback_state_reason_check;
ALTER TABLE app.esc_fallback_state ADD CONSTRAINT esc_fallback_state_reason_check
    CHECK (reason IN ('fuori_copertura','nessun_gruppo','escalation_esaurita','irraggiungibili'));
