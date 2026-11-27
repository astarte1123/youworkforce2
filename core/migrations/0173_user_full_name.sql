-- Collaudo 27/11/2026: le persone hanno un nome e cognome. Allarmi (SMS, chiamate, Centrale)
-- identificavano chi è in pericolo solo con l'email. Facoltativo: dove manca si usa l'email.
-- Dato personale: l'anonimizzazione GDPR lo cancella, l'esportazione lo include.
ALTER TABLE app.users ADD COLUMN IF NOT EXISTS full_name text;
ALTER TABLE app.users ADD CONSTRAINT users_full_name_len CHECK (full_name IS NULL OR char_length(full_name) BETWEEN 1 AND 120);
