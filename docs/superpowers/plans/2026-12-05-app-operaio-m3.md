# App dell'operaio M3 — Cambi di programma — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** quando un intervento dell'operaio (o della sua squadra) cambia, l'operaio riceve una notifica «Il tuo programma è cambiato» e nell'app vede cosa è cambiato (riquadro in cima, opzione 1); il pianificatore vede in console chi ha letto.

**Architecture:** un trigger su `app.work_orders` (mig 0204) scrive `app.work_order_changes` per ogni via di modifica, con i destinatari calcolati al momento del cambio; `app.work_order_change_seen` registra chi ha visto. Un file nuovo `core/src/field_changes.rs` fa lettura e fusione dei cambi (API operaio e console) e il ciclo delle notifiche, in un task proprio sorvegliato in `main.rs`. La push esistente (`webpush.rs`) si apre al secondo uso senza cambiare il «Stai bene?».

**Tech Stack:** Rust/axum + sqlx + Postgres (RLS, trigger PL/pgSQL), JS vanilla in `console/static/worker/index.html` + `sw.js` e `console/static/app.html`, e2e bash+curl+python con il finto servizio push `qa/push-sink.js`.

**Spec:** `docs/superpowers/specs/2026-12-05-app-operaio-m3-design.md` · **Bozza grafica approvata:** https://claude.ai/artifact/FiaGTC8bqaxUmo5rtQz25T (**opzione 1 «Riepilogo in cima»**, scelta PO 05/12/2026)

## Global Constraints

- Ogni query su `st.owner_pool` porta `tenant_id=$n` esplicito (gate `qa/owner-pool-audit.sh`); dentro `db::begin_tenant` vale la RLS.
- Tempo di dominio (finestra oggi..+14 giorni, ore di silenzio) da `st.clock.now()` nel fuso del tenant (`crate::field::tenant_tz`); il raggruppamento di 60 s delle notifiche è un'attesa tecnica: `now()` SQL di proposito (vedi memoria time-clock-policy).
- Tutto sotto il modulo `interventi`; la push dei cambi NON dipende dai moduli di sicurezza e il «Stai bene?» NON dipende da `interventi`.
- Il ciclo delle notifiche non condivide task, lock o pool dedicati con `worker::run`, `escalation_loop`, `teltonika::serve`, `mqtt::serve`; ogni invio con tempo limite (già in `webpush::send_to_user`).
- Payload della push esattamente `{"k":"programma"}`; nessun nome, titolo, sede, orario.
- Parametri tenant (sezione «Interventi», `module: Some("interventi")`): `campo.push_cambi` Int 0..1 predefinito 1; `campo.silenzio_dalle` Int 0..23 predefinito 21; `campo.silenzio_alle` Int 0..23 predefinito 7 (uguali = nessun silenzio).
- Mai codici grezzi in UI; testi IT come nella bozza: «Il tuo programma è cambiato», «Ho visto», «CAMBIATO», «NUOVO», «Orario: 9:00 → 11:30», «Tolto dal tuo programma (ora a Squadra Sud)», «Nuovo per te · 14:00–16:00», «Annullato», «Sede: A → B», «Istruzioni aggiornate», «Attività: …»; in console «Cambi comunicati agli operai», «Visto alle HH:MM», «Non ancora visto», «Notifiche non attive sul telefono», «cambiato da NOME alle HH:MM», «automatico».
- `window.confirm/prompt` vietati; testi nuovi tradotti in `console/tools/i18n/en.json` + `python console/tools/i18n/build.py --gate`.
- Niente px nuovi nel markup della console (scala `--s-*`), niente stili inline nuovi (gate ui-drift/look-b).
- Documentazione nello stesso commit del codice che la riguarda. Un solo `cargo build` alla volta, poi riavvio del core prima delle suite.
- Commit in italiano `feat(campo): …`, riga `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **Raffica**: la pianificazione automatica sposta 10 interventi della stessa squadra → una sola push per persona → test in Task 3.
2. **Andata e ritorno**: orario 9:00 → 11:30 → 9:00 prima che l'operaio guardi → nessun cambio mostrato né notificato → test in Task 2 e Task 3.
3. **Moduli**: Interventi spento → nessun cambio, nessuna push, ma `/api/push/test` del lavoratore con immobilità funziona; Sicurezza spenta → push dei cambi funziona; Interventi riacceso → nessun arretrato → test in Task 3.
4. **Isolamento**: operaio di un altro tenant o di un'altra squadra non vede né riceve i cambi; un ex-membro della squadra vede «tolto» solo per i cambi avvenuti mentre era membro → test in Task 2.
5. **Operaio che ha già visto**: cambio visto prima della fine delle ore di silenzio → nessuna push al mattino → test in Task 3.

---

### Task 1: Registro dei cambi (mig 0204 + chi ha cambiato)

**Files:**
- Create: `core/migrations/0204_cambi_programma.sql`
- Modify: `core/src/db.rs` (helper), `core/src/api.rs` (edit_order), `core/src/field.rs` (order_transition, convert_request), `core/src/planning.rs` (apply), `core/src/privacy.rs` (gdpr_anonymize)
- Test: `qa/field-changes-e2e.sh` (nuovo, sezione «registro»)

**Interfaces:**
- Produces: tabelle `app.work_order_changes(id uuid pk, tenant_id, work_order_id fk ON DELETE CASCADE, at timestamptz default now(), changed_by uuid null, old_start, new_start, old_end, new_end timestamptz, old_site, new_site, old_user, new_user, old_group, new_group, old_activity, new_activity uuid, old_qty, new_qty numeric, old_state, new_state text, old_instr, new_instr text (md5), old_rcpt uuid[], new_rcpt uuid[], push_state text default 'attesa' CHECK in ('attesa','fatto','nessuna','scartato'))`, `app.work_order_change_seen(tenant_id, user_id, change_id fk ON DELETE CASCADE, seen_at, pk(user_id,change_id))`; RLS `tenant_isolation` su entrambe, GIN su `old_rcpt` e `new_rcpt`, indice `(tenant_id, push_state)`.
- Produces: `pub async fn begin_tenant_by(pool: &PgPool, tenant_id: Uuid, actor: Uuid) -> anyhow::Result<Transaction<'_, Postgres>>` in `db.rs` (imposta anche `yw.actor`).
- Produces: variabile di sessione `yw.change_kind='sistema'` = il trigger non registra.

- [ ] **Step 1: test che falliscono** — in `qa/field-changes-e2e.sh` (struttura di `qa/field-issues-e2e.sh`: tenant usa-e-getta `fc$R`/`fd$R` con modulo `interventi`, teardown con slug, squadra G1 con W1+W2, W3 fuori squadra, pianificatore PL): crea O1 assegnato a G1 domani 9:00–10:30 → 1 riga di tipo «nuovo» (`old_rcpt` vuoto, `new_rcpt` ⊇ {W1,W2}); PUT orario 11:30 dalla console → riga con `changed_by=PL`; PUT solo `title` e `priority` → nessuna riga; start/complete di W1 → nessuna riga; `order_cancel` → riga con `new_state='annullato'`; riassegna a W3 (`order_assign`) → riga con `old_rcpt` ⊇ {W1,W2} e `new_rcpt`={W3}; intervento in bozza senza data → nessuna riga; anonimizzazione GDPR di W1 su un intervento `origin='richiesta'` → nessuna riga nuova.
- [ ] **Step 2: esegui** `bash qa/field-changes-e2e.sh` → FAIL (tabella inesistente).
- [ ] **Step 3: migrazione** — trigger `AFTER INSERT OR UPDATE ON app.work_orders FOR EACH ROW`: esce se `current_setting('yw.change_kind',true)='sistema'`; esce se nessuno fra start, end, site, user, group, activity, quantity, state→'annullato', md5(instructions) è cambiato (su INSERT: esce se non assegnato o senza `scheduled_start` o annullato); destinatari = utente assegnato + `user_group_members` del gruppo assegnato, calcolati ora per vecchio e nuovo; `changed_by = nullif(current_setting('yw.actor',true),'')::uuid`. Il cambio di `state` diverso da annullato non conta.
- [ ] **Step 4: chi ha cambiato** — `begin_tenant_by` in `edit_order` (api.rs), `order_transition` (field.rs, serve assign/assign_group/cancel), applicazione della pianificazione (planning.rs) e `convert_request`; in `gdpr_anonymize` `SELECT set_config('yw.change_kind','sistema',true)` nella sua transazione prima degli UPDATE su `work_orders`.
- [ ] **Step 5: build, riavvio, esegui** → sezione registro PASS; `bash qa/handler-guards.sh && bash qa/owner-pool-audit.sh` verdi.
- [ ] **Step 6: commit** `feat(campo): registro dei cambi di programma degli interventi (mig 0204)` (+ riga in `docs/gdpr-privacy-audit.md`: nuovi dati, modifiche di sistema escluse).

### Task 2: Cambi per l'operaio e per la console

**Files:**
- Create: `core/src/field_changes.rs`
- Modify: `core/src/main.rs` (rotte, `mod`), `core/src/myday.rs` (campo `change`)
- Test: `qa/field-changes-e2e.sh` (sezione «lettura»)

**Interfaces:**
- Consumes: tabelle del Task 1.
- Produces: `pub(crate) async fn pending_for(st: &AppState, tid: Uuid, uid: Uuid) -> Result<Vec<Value>, (StatusCode,String)>` — un elemento per intervento: `{"order_id","title","site","kind":"cambiato|nuovo|tolto|annullato","lines":[String],"at","start","end","day"}`; `kind` e righe dal confronto fra il primo cambio non visto (valori `old_*`) e lo stato attuale dell'intervento; «nuovo» se l'utente non è in `old_rcpt` del primo ma è destinatario ora; «tolto» se era in `old_rcpt` e non è più destinatario (righe: «ora a <squadra o persona>»); nessun elemento se nulla differisce; solo `push_state<>'scartato'`; solo se il giorno vecchio o nuovo (fuso tenant, `st.clock`) è da oggi a oggi+14.
- Produces: `GET /api/my/changes` → `{"changes":[…],"count":n,"last_at"}`; `POST /api/my/changes/seen` body `{"order_ids":[uuid]}` oppure `{"all":true}` → `{"ok":true,"seen":n}`; `GET /api/orders/:id/changes` → `{"changes":[{"at","by","lines"}],"people":[{"user_id","name","seen_at"|null,"push":bool}]}` (stessa visibilità di `order_view_allowed`, `by` = nome o «automatico»). Tutte con `require_module(…,"interventi")`.
- Produces: in `GET /api/my/day` ogni intervento ha `"change": null | {"kind","lines"}`.

- [ ] **Step 1: test che falliscono** — righe: dopo lo spostamento 9:00→11:30 W1 vede 1 elemento `kind=cambiato` con riga «Orario: 9:00 → 11:30»; spostato ancora a 9:00 → 0 elementi; W3 dopo la riassegnazione vede «nuovo», W1 vede «tolto» con «ora a» e il nome di W3; annullato → «annullato»; sede cambiata → riga con i due nomi; istruzioni cambiate → «Istruzioni aggiornate»; intervento a +20 giorni → assente; W2 di un tenant diverso / operaio fuori squadra → assente; nuovo membro aggiunto alla squadra dopo il cambio → non vede quel cambio; `POST seen {"order_ids":[O1]}` → sparisce per W1, resta per W2; `seen {"all":true}` → 0; `/api/my/day` ha `change` sull'intervento non visto; console `GET /api/orders/O1/changes` dal pianificatore → W1 con `seen_at`, W2 senza; dall'operaio di un'altra squadra → 403/404; modulo `interventi` spento (via `app.tenant_modules`) → 403 sulle tre rotte.
- [ ] **Step 2: esegui** → FAIL (404 sulle rotte).
- [ ] **Step 3: implementa** `field_changes.rs` (orari nel fuso del tenant, testi della sezione Global Constraints) e il campo `change` in `myday.rs` riusando `pending_for`.
- [ ] **Step 4: build, riavvio, esegui** → PASS; gate `handler-guards`, `owner-pool-audit` verdi.
- [ ] **Step 5: commit** `feat(campo): cambi di programma per l'operaio e per la console`.

### Task 3: Notifiche dei cambi

**Files:**
- Modify: `core/src/field_changes.rs` (ciclo), `core/src/main.rs` (task sorvegliato + rotta di prova), `core/src/webpush.rs` (uso doppio), `core/src/settings.rs` (3 parametri), `console/static/worker/sw.js` (testo `programma`, cache runtime nuova)
- Test: `qa/field-changes-e2e.sh` (sezione «notifiche», con `qa/push-sink.js`)

**Interfaces:**
- Produces: `pub async fn push_loop(st: AppState)` (ogni 20 s `push_pass(&st, 60)`); `pub(crate) async fn push_pass(st: &AppState, settle_s: i64)`; rotta `POST /api/_test/push-cambi` (solo con orologio di prova, come `test_advance`) che esegue `push_pass(&st, 0)`.
- Produces: `pub(crate) async fn push_uses(st: &AppState, tid: Uuid) -> (bool, bool)` in `webpush.rs` = (stai_bene attivo, cambi attivi); `GET /api/push/vapid` aggiunge `"uses":{"stai_bene":bool,"cambi":bool}`.
- Regole di `push_pass` per tenant con righe `attesa`: modulo `interventi` spento → tutte `scartato`; `campo.push_cambi`=0 → `nessuna`; ora del tenant nel silenzio → aspetta; riga `attesa` più recente < `settle_s` secondi fa (`now()` SQL) → aspetta; altrimenti per ogni destinatario delle righe: se `pending_for` non vuoto → `send_to_user(…, {"k":"programma"}, 3600)` una volta; righe → `fatto`. Pulizia ogni ora: righe più vecchie di `min(90, privacy.retention_days)` giorni.

- [ ] **Step 1: test che falliscono** — push-sink su porta 18112; W1 iscritto; tenant con solo `interventi` (niente sicurezza): `GET /api/push/vapid` `enabled=true`, `uses.cambi=true`; 10 interventi della squadra spostati + `_test/push-cambi` → esattamente 1 POST al sink per W1 con testo `{"k":"programma"}`; secondo passaggio senza cambi → 0 POST; andata e ritorno dell'orario → 0 POST; `campo.push_cambi=0` → 0 POST e cambio ancora in `/api/my/changes`; orologio di prova alle 22:00 del tenant → 0 POST; W1 segna visto; orologio alle 7:05 → 0 POST (già visto); nuovo cambio alle 7:05 → 1 POST; moduli = `interventi` spento + `loneworker` acceso → cambio fatto via SQL resta `scartato`, 0 POST, `/api/push/test` di W1 consegnato (il «Stai bene?» funziona ancora); riacceso `interventi` → `/api/my/changes` vuoto (nessun arretrato).
- [ ] **Step 2: esegui** → FAIL.
- [ ] **Step 3: implementa** parametri, `push_uses` (vapid/subscribe/unsubscribe/test passano se uno dei due usi è attivo; messaggio di rifiuto «notifiche non previste per la tua azienda»), `push_loop` sorvegliato in `main.rs` come `escalation_loop`, rotta di prova, `sw.js` (`programma`: IT «Il tuo programma è cambiato» / «Apri l'app per vedere cosa.»; EN «Your schedule has changed» / «Open the app to see what.»; tocco apre `/worker/`; `postMessage({k:'programma'})` alle pagine aperte), `RT` nuovo.
- [ ] **Step 4: build, riavvio, esegui** → PASS; `bash qa/po-safety-e2e.sh` resta verde (SL-13).
- [ ] **Step 5: commit** `feat(campo): notifica «programma cambiato» (decisione PO 05/12)`, con `docs/app-operaio.md` (parametri) e `docs/gdpr-privacy-audit.md` (push, conservazione).

### Task 4: App dell'operaio (opzione 1)

**Files:**
- Modify: `console/static/worker/index.html`, `console/static/worker/sw.js` (cache shell nuova), `console/tools/i18n/en.json`, `console/static/i18n-en.js`
- Test: giro cliccato playwright nello scratchpad (come M2) + `bash qa/console-syntax.sh` + `node qa/lib/worker-notes-check.js console/static/worker/index.html`

**Interfaces:**
- Consumes: `GET /api/my/changes`, `POST /api/my/changes/seen`, `change` in `/api/my/day`, `uses` in `/api/push/vapid`, messaggio `{k:'programma'}` dal service worker.

- [ ] **Step 1: giro cliccato che fallisce** — login W1 sull'app; dopo uno spostamento fatto via API: in «Oggi» c'è il riquadro «Il tuo programma è cambiato» con «Orario: 9:00 → 11:30» e la riga della sequenza ha «CAMBIATO»; tocco «Ho visto» → riquadro e etichetta spariscono e `/api/my/changes` dà 0; nuovo cambio → aprire la scheda dell'intervento lo segna visto; tenant senza sicurezza → compare la richiesta delle notifiche con il testo dei cambi di programma.
- [ ] **Step 2: esegui** → FAIL.
- [ ] **Step 3: implementa** riquadro (in cima a «Oggi», anche in «Prossima giornata»), etichette NUOVO/CAMBIATO nella sequenza, segna visto all'apertura della scheda, ricarica su `visibilitychange` e sul messaggio `programma`, richiesta notifiche mostrata anche con solo `uses.cambi` (testo «Attiva le notifiche per sapere subito se il tuo programma cambia»; con entrambi gli usi «Attiva le notifiche: sicurezza e cambi di programma»); classi con token di `app.css`; cache shell `yw-shell-v13`.
- [ ] **Step 4: esegui** giro + gate → PASS; i18n gate verde.
- [ ] **Step 5: commit** `feat(campo): app operaio, riquadro «Il tuo programma è cambiato»`, con `docs/app-operaio.md` e `docs/manuale-utente.md`.

### Task 5: Console — «Cambi comunicati agli operai»

**Files:**
- Modify: `console/static/app.html`, `console/static/app.css`, `console/tools/i18n/en.json`, `console/static/i18n-en.js`
- Test: giro cliccato playwright + gate `ui-drift`, `look-b`, `state-tones`, `touch-targets`, `console-syntax`

**Interfaces:**
- Consumes: `GET /api/orders/:id/changes`.

- [ ] **Step 1: giro che fallisce** — pianificatore apre la scheda dell'intervento spostato: riquadro «Cambi comunicati agli operai» con la riga «Orario: …», «cambiato da … alle …», W1 «Visto alle …», W2 «Non ancora visto», chi non ha iscrizioni push «Notifiche non attive sul telefono»; intervento senza cambi → riquadro assente.
- [ ] **Step 2: esegui** → FAIL.
- [ ] **Step 3: implementa** il riquadro nella scheda (dopo «Foto e segnalazioni»), toni di stato esistenti (ok/warn/mut).
- [ ] **Step 4: esegui** giro + gate → PASS.
- [ ] **Step 5: commit** `feat(campo): console, cambi comunicati e chi li ha visti`, con `docs/manuale-utente.md`.

### Task 6: Chiusura

**Files:**
- Modify: `qa/run-all.sh` (CORE: `field-changes-e2e.sh` dopo `field-issues-e2e.sh`), `docs/app-operaio.md` (M3 **fatta**), `README.md` se elenca le suite

- [ ] **Step 1:** `MODE=core bash qa/run-all.sh` → tutte verdi, in particolare `po-safety`, `devices-iot-po`, `loneworker`, `escalation-*`, `module-autonomy`, `module-gating`.
- [ ] **Step 2: commit** `test(campo): field-changes in run-all; M3 fatta` e push; CI verde.
