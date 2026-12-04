# Runbook operativi (bozza pilota)

## Perdita di rete (connettore sorgente)
- Sintomo: nessun nuovo evento dal badge/gateway.
- Sistema: la sessione di protezione resta attiva; il check-in **durevole** scatta comunque (timer nel core).
- Centrale: il flusso live mostra "flusso interrotto"; al ritorno riconcilia dal backend.
- Azione: verificare sorgente; procedura di sito alternativa. L'app dichiara l'assenza di connettività.

## YWAlert indisponibile
- L'outbox accumula `pending` → il worker ritenta (lease 30s, backoff).
- Dopo 6 tentativi → stato `error` + evento bus `notify_failed` (allarme operativo / degrado).
- L'incidente **resta in centrale**: nessun secondo motore di escalation viene creato.
- Canale di riserva (se configurato) indipendente, solo avviso di guasto.

## Riavvio worker / core
- L'outbox con lease scaduto viene riclaimato: nessuna scadenza o invio perso.
- Gli incidenti aperti sono preservati (stato in DB, non in memoria).

## Perdita sensore IoT
- Dashboard marca il sensore **degradato** se il connettore non garantisce aggiornamenti.
- Telemetria separata dal percorso SOS (code e risorse distinte — da misurare, T08).

## Incidente aperto durante disattivazione modulo
- `set_module(loneworker, non_abilitato)` con incidenti aperti → **409 bloccato**.
- Procedura: chiudere/migrare gli incidenti, poi aprire piano di disattivazione con audit.

## Ripristino PostgreSQL (da misurare — T07)
```bash
docker exec ywdb pg_dump -U postgres youworkforce > backup.sql     # backup
# restore su istanza pulita, poi verifica consistenza incidenti/outbox e durata.
```

## CI / run-all (regressione completa)
`qa/run-all.sh` esegue le suite e2e contro lo stack in esecuzione, raggruppate per dipendenza:
- `MODE=core` / `MODE=all` — tutte le suite: richiedono solo core + Postgres (gate CI **obbligatorio**).
  YouWorkforce è self-contained: non ci sono motori esterni da avviare.

CI (`.github/workflows/ci.yml`): un solo job `core` (Postgres service, `YW_SEED_DEMO=1 TEST_CLOCK=1`):
unit test (`cargo test`) + console avviata su :8081 + tutte le suite e2e (`MODE=core`). `YW_SEED_DEMO=1`
è necessario: i tenant demo si creano solo con quel flag, come il superadmin dei test. Seed demo:
acme, globex (con il gruppo di allarme «Centrale Operativa» e il suo admin) e iot (solo modulo IoT),
creati se assenti anche su DB esistenti. Una suite non deve dipendere da dati lasciati da altre: se le
serve una voce di listino, un gruppo o un parametro, lo crea e lo toglie (04/12/2026: config-consumers
passava solo grazie alle voci «Manodopera-…» lasciate da listino-e2e; le suite iot-* e escalation-*
solo grazie a un tenant e un gruppo creati a mano nei DB locali).

Orologio di test: con `TEST_CLOCK=1` lo spostamento fatto da `/api/_test/advance` si SOMMA da una suite
all'altra e torna a zero solo col riavvio del core: durante una run-all l'ora del core può essere avanti
di ore rispetto a `now()` di Postgres. Una suite che prepara orari nel DB per i controlli del core
(ultimo giro, pianificazioni, scadenze) legge prima «adesso» dal core (`POST /api/_test/advance
{"seconds":0}` → `now`) e scrive gli orari rispetto a quello, come patrol-rules-e2e e field-po-e2e
(04/12/2026: con l'orologio avanti di un'ora il fermo di field-po durava 21 ore invece di 20 e il
conteggio del riepilogo dava 19, FAIL solo in CI).

Diagnosi senza log: per ogni suite fallita run-all stampa anche i primi 3 controlli falliti (righe
`   · …`). In CI finiscono, con le righe `FAIL`, nell'annotazione «suite core» del job, leggibile anche
dall'API pubblica (`/check-runs/<id>/annotations`) senza il token che serve per i log.

Superadmin dei test: le suite entrano SOLO con `qa-superadmin@loneworker.local` (`qa/lib/sa.sh`,
variabili `SA_EMAIL`/`SA_PASS`/`SA_LOGIN_JSON`), che il core crea solo con `YW_SEED_DEMO=1`; mai con
l'account superadmin usato dalle persone. Il controllo statico `qa/real-superadmin-check.sh` lo
verifica (vedi docs/manuale-tecnico.md, «Superadmin dei test automatici»).
