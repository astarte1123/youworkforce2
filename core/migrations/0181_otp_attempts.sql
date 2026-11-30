-- Audit 30/11/2026 (ES-14): il codice di verifica dei recapiti (6 cifre, 10 minuti) non aveva limite
-- di tentativi. Contatore degli errori: al quinto il codice si annulla.
ALTER TABLE app.users ADD COLUMN IF NOT EXISTS phone_verify_attempts int NOT NULL DEFAULT 0;
ALTER TABLE app.user_contact_methods ADD COLUMN IF NOT EXISTS verify_attempts int NOT NULL DEFAULT 0;
