-- Lotto 5 AI «Campo» (piano AI approvato il 01/12/2026, docs/ai-copertura-2026-12-01.md). Idempotente.
--  - P1-4 «Intervento da testo o email»: l'AI propone i campi, cliente/sede/tipo li abbina il codice, l'intervento
--    lo crea la persona. Provenienza del testo dell'AI (titolo e istruzioni) con l'impronta di app.ai_drafts
--    (kind 'intervento'): sull'intervento restano solo il fornitore e se la persona ha cambiato il testo.
--  - Nota di lavoro strutturata nell'app dell'operaio: l'AI propone voce di diario, ore e mancato infortunio,
--    l'operaio conferma ognuna. Impronte con kind 'nota_campo' (sezione 'diario' | 'mancato_infortunio').
--  - Mancato infortunio (segnalazione di pericolo, «near miss»): è una voce del diario di lavoro con kind
--    'mancato_infortunio'. NON è un allarme: non apre nulla in Centrale, non avvisa nessuno; la leggono in console
--    chi vede gli allarmi o tutti gli interventi (pagina «Mancati infortuni»). Stessa conservazione, export e
--    anonimizzazione GDPR del diario.

-- impronte dei testi dell'AI: due tipi nuovi
ALTER TABLE app.ai_drafts DROP CONSTRAINT IF EXISTS ai_drafts_kind_check;
ALTER TABLE app.ai_drafts ADD CONSTRAINT ai_drafts_kind_check
  CHECK (kind IN ('sintesi', 'smistamento', 'consegne', 'rapporto', 'intervento', 'nota_campo'));

-- intervento creato da una proposta dell'AI: fornitore e «testo cambiato dalla persona» (mai il testo dell'AI a parte)
ALTER TABLE app.work_orders ADD COLUMN IF NOT EXISTS ai_provider text;
ALTER TABLE app.work_orders ADD COLUMN IF NOT EXISTS ai_edited boolean;

-- diario di lavoro: tipo della voce e provenienza dell'AI
ALTER TABLE app.diary_entries ADD COLUMN IF NOT EXISTS kind text NOT NULL DEFAULT 'nota';
DO $$ BEGIN
  ALTER TABLE app.diary_entries ADD CONSTRAINT diary_entries_kind_check CHECK (kind IN ('nota', 'mancato_infortunio'));
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
ALTER TABLE app.diary_entries ADD COLUMN IF NOT EXISTS ai_provider text;
ALTER TABLE app.diary_entries ADD COLUMN IF NOT EXISTS ai_edited boolean;
CREATE INDEX IF NOT EXISTS diary_entries_near_miss_idx ON app.diary_entries(tenant_id, created_at DESC) WHERE kind = 'mancato_infortunio';
