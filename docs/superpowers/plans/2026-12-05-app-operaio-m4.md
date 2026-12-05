# App operaio M4 — caposquadra, presenze e senza rete · Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** L'admin dell'azienda sceglie come lavorano le squadre (come oggi / un telefono per squadra / ognuno il suo); caposquadra e vice per squadra; presenze a tratti che danno a ognuno le sue ore; le azioni dell'app dell'operaio vanno in coda senza rete.

**Architecture:** Nuovo modulo `core/src/teams.rs` (modalità, chi guida, ora dell'azione, chiavi d'azione, presenze) usato dalle rotte d'intervento esistenti in `field.rs`; migrazione 0206 (ruolo nei membri, presenze, chiavi d'azione, vista `work_hours`). Nell'app (`console/static/worker/index.html`) una coda IndexedDB per persona che rimanda le stesse richieste con `client_key` e `at`. Console: parametro a scelta, ruolo nel form del gruppo, sezione Presenze nella scheda intervento.

**Tech Stack:** Rust/axum + sqlx + Postgres (RLS), vanilla JS PWA + IndexedDB, bash e2e + playwright (giri cliccati).

**Spec:** `docs/superpowers/specs/2026-12-05-app-operaio-m4-design.md` · Mockup: https://claude.ai/artifact/FvHVFcgw1oDnYRJiwoUaPN (Presenze **opzione 1**, Senza rete **opzione 1**)

## Global Constraints

- Predefinito `campo.modo_squadre = come_oggi`: senza scelta dell'admin nulla cambia.
- Modalità e presenze valgono solo per interventi **di squadra** (`assigned_group` non nullo e `assigned_user` nullo).
- Chi guida: caposquadra non assente → vice non assente → nessuno (= chiunque della squadra). Assenze lette all'ora dell'azione; ruolo letto com'è adesso.
- Il pianificatore (`is_planner` + sedi permesse) può sempre tutto, come oggi.
- Ora del telefono `at`: valida se ≤ ora di dominio + 2 min e ≥ ora di dominio − 24 h; altrimenti ora del server e risposta `"time_corrected": true`.
- Azioni con `client_key`: niente controllo di `version`; già nello stato richiesto = esito ok; rifiuto solo se il passo non è possibile. Senza `client_key` la `version` resta obbligatoria come oggi.
- Correzioni presenze dopo la chiusura: chi guida fino alla fine del giorno di chiusura (fuso dell'azienda, `st.clock`); il pianificatore sempre; audit con prima/dopo.
- Più tratti per persona; al più uno aperto per (intervento, persona); tratti non sovrapposti; alla chiusura i tratti aperti si chiudono all'ora di chiusura.
- SOS, «Stai bene?», immobilità, allarmi, escalation, IoT: nessun cambiamento; l'SOS resta nella sua coda (SL-10) e non passa dalla coda delle azioni.
- `owner_pool` sempre con `tenant_id`; rotte con controllo di modulo dichiarato (`require_module(..,"interventi")`); RLS `tenant_isolation` sulle tabelle nuove.
- Logica con `st.clock.now()`; `now()` SQL solo per pulizie/attese tecniche.
- UI: niente codici grezzi, niente `window.confirm/prompt` (usare `askConfirm`), token di `app.css`, testi IT + EN (`console/tools/i18n/en.json` → `build.py` → gate 0).
- Coda: al più 30 foto o 60 MB in tutto; `client_actions` conservate 7 giorni.
- Documentazione nello stesso commit del codice (`docs/app-operaio.md`, `docs/manuale-utente.md`, `docs/gdpr-privacy-audit.md`).

## Review Focus

1. **Orologio del telefono sbagliato di ore** (`at` fuori finestra) → l'azione vale all'ora del server, segnata `time_corrected` → test in Task 2.
2. **L'admin cambia modalità a metà giornata** con tratti aperti (da `ognuno` a `come_oggi`) → la chiusura chiude comunque i tratti aperti e le ore restano → test in Task 3.
3. **Persona tolta dalla squadra con un tratto aperto** → può ancora chiudere il proprio tratto («Vado via»); chi guida può correggerlo → test in Task 3.
4. **Telefono condiviso, cambio persona con azioni in coda** → la coda è per persona: non parte a nome di un altro; all'uscita avviso esplicito → test nel giro di Task 5.
5. **Stessa chiusura da due telefoni senza rete** (caposquadra e vice) → una sola chiusura, la seconda «già chiuso» = ok, nessuna «non applicata» → test in Task 2.

---

### Task 1: Ruoli, modalità e chi guida

**Files:**
- Create: `core/migrations/0206_squadre_presenze.sql`, `core/src/teams.rs`, `qa/team-presence-e2e.sh`
- Modify: `core/src/settings.rs` (param), `core/src/groups.rs` (ruolo), `core/src/main.rs` (mod + rotta), `qa/run-all.sh` (dopo `field-changes-e2e.sh`), `docs/app-operaio.md`

**Interfaces:**
- Produces (SQL, mig 0206):
  - `app.user_group_members.role text NOT NULL DEFAULT 'membro' CHECK (role IN ('caposquadra','vice','membro'))` + indici unici parziali `(group_id) WHERE role='caposquadra'` e `(group_id) WHERE role='vice'`.
  - `app.work_order_presence(id uuid pk, tenant_id, work_order_id FK CASCADE, user_id FK users CASCADE, in_at timestamptz NOT NULL, out_at timestamptz, set_by uuid, corrected bool NOT NULL DEFAULT false, updated_at timestamptz NOT NULL DEFAULT now(), CHECK (out_at IS NULL OR out_at >= in_at))`, indice unico parziale `(work_order_id,user_id) WHERE out_at IS NULL`, indice `(tenant_id,user_id)`; RLS + GRANT `app_rt`.
  - `app.client_actions(tenant_id, user_id, client_key text, result jsonb NOT NULL, at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY (tenant_id,user_id,client_key))`; RLS + GRANT.
  - vista `app.work_hours` ricreata (Task 3 la usa): ramo «intervento» = interventi con `assigned_user` come oggi **UNION ALL** tratti chiusi di `work_order_presence` su interventi `completato` con `assigned_user IS NULL` (`kind 'intervento'`, `prio 1`, `source_id = presence.id`, `billable true`, `work_order_id`, `label = o.title`); gli altri rami invariati.
- Produces (Rust, `core/src/teams.rs`):
  - `pub(crate) enum TeamMode { ComeOggi, TelefonoSquadra, Ognuno }`
  - `pub(crate) async fn team_mode(st: &AppState, tid: Uuid) -> TeamMode` (param `campo.modo_squadre`, Choice `come_oggi|telefono_squadra|ognuno`, default `come_oggi`)
  - `pub(crate) async fn leader_of(st: &AppState, tid: Uuid, gid: Uuid, at: DateTime<Utc>) -> Option<(Uuid, String)>` (id e nome di chi guida a `at`)
  - `pub(crate) async fn team_order(st: &AppState, tid: Uuid, oid: Uuid) -> Option<Uuid>` (gruppo se intervento di squadra)
  - `pub(crate) async fn may_lead(st: &AppState, s: &Session, oid: Uuid, at: DateTime<Utc>) -> Result<(), (StatusCode, String)>`
- Produces (HTTP): `POST /api/user-groups/:id/members/:uid/role {"role"}` (cap `users.manage`); `GET /api/user-groups` dà per membro `role` e `absent_kind` (`ferie|malattia|permesso|assenza` o null, oggi nel fuso dell'azienda) e per gruppo `lead: {"user_id","name","anyone":bool}` (chi guida adesso).

- [ ] **Step 1: e2e che fallisce** — `qa/team-presence-e2e.sh` (schema di `qa/field-changes-e2e.sh`: tenant usa-e-getta con solo `interventi`, `qa/lib/sa.sh`, teardown), sezione `== ruoli e chi guida ==`:
  - ruolo: `POST …/members/$W1/role {"role":"caposquadra"}` → 200; secondo caposquadra W2 → 409 con messaggio «La squadra ha già un caposquadra»; `GET /api/user-groups` → W1 `role=caposquadra`, gruppo `lead.name` = nome di W1; con assenza di W1 oggi → W1 `absent_kind=ferie`, `lead` = vice.
  - parametro: `POST /api/settings/params {"key":"campo.modo_squadre","value":"ognuno"}` → 200; valore fuori elenco → 400.
  - `may_lead` via rotta: in `telefono_squadra` W2 (membro) `POST /api/orders/$O/arrive` → 403 con «Marco Bianchi»; W1 → 200; con assenza di W1 oggi (`worker_absences`) e W2 vice → W2 200; senza caposquadra né vice (ruoli tolti) → W3 200; in `come_oggi` W3 → 200; pianificatore → 200; intervento assegnato a W3 da solo in `telefono_squadra` → W3 200.
- [ ] **Step 2: esegui** `bash qa/team-presence-e2e.sh` → FAIL (rotta ruolo 404, parametro sconosciuto).
- [ ] **Step 3: implementa** migrazione 0206 (tutto lo schema sopra, anche presenze, chiavi e vista), `teams.rs` (funzioni sopra), param in `settings.rs` (sezione «Interventi», modulo `interventi`, titolo «Come lavorano le squadre», opzioni «Come oggi» / «Un telefono per squadra» / «Ognuno il suo telefono», aiuto IT come nel mockup Parametri), ruolo in `groups.rs` (409 su violazione dell'indice unico, audit `group_member_role`), `may_lead` chiamato in `order_arrive` (solo `TelefonoSquadra`), `order_start`, `order_complete` dopo `order_edit_allowed`, con `at = st.clock.now()` (Task 2 lo sostituisce).
- [ ] **Step 4: esegui** e2e → PASS; `bash qa/handler-guards.sh`, `bash qa/owner-pool-audit.sh` → 0.
- [ ] **Step 5: commit** `feat(campo): caposquadra, vice e modalità delle squadre (mig 0206)` con `docs/app-operaio.md` (sezione M4: modalità e ruoli).

### Task 2: Azioni dalla coda — `client_key`, `at`, versione

**Files:**
- Modify: `core/src/teams.rs`, `core/src/field.rs` (`OrderAction`, `order_transition`, `order_arrive`, `order_start`, `order_complete`, `order_report_set`, `order_attachment_add`), `core/src/api.rs` (`order_issue_create`, `request_attachment_add`), `qa/team-presence-e2e.sh`

**Interfaces:**
- Consumes: Task 1 (`may_lead`, `app.client_actions`).
- Produces:
  - `pub(crate) fn action_time(now: DateTime<Utc>, at: Option<DateTime<Utc>>) -> (DateTime<Utc>, bool)` (pura; `bool` = corretta dal server)
  - `pub(crate) async fn idem_get(st: &AppState, tid: Uuid, uid: Uuid, key: &str) -> Result<Option<Value>, (StatusCode, String)>`
  - `pub(crate) async fn idem_put(st: &AppState, tid: Uuid, uid: Uuid, key: &str, result: &Value)` (ON CONFLICT DO NOTHING)
  - `OrderAction` con `version: Option<i32>`, `client_key: Option<String>`, `at: Option<DateTime<Utc>>`; `order_transition`: `version` mancante senza `client_key` → 400 «Manca la versione dell'intervento: ricarica la scheda»; con `client_key` nessun confronto di versione e, se lo stato è già quello richiesto, `{"ok":true,"state":to,"already":true}`.
  - `order_arrive` accetta body facoltativo `{client_key?, at?}`; `order_attachment_add` e `request_attachment_add` accettano `client_key` in query; `order_issue_create` accetta `client_key` nel body.
  - Risposte con `client_key` già visto = stesso JSON salvato. Ogni risposta con `at` corretto porta `"time_corrected": true`.

- [ ] **Step 1: test che falliscono**
  - unit `teams::tests::ora_azione`: `action_time(now, Some(now - 1h)) == (now-1h,false)`; `Some(now + 90s)` → `(now+90s,false)`; `Some(now + 5min)` → `(now,true)`; `Some(now - 25h)` → `(now,true)`; `None` → `(now,false)`.
  - e2e sezione `== coda ==`: avvio con `client_key=k1`, `at`=−10 min e **versione vecchia** dopo un ritocco del titolo del pianificatore → 200 e `work_started_at` = `at`; stesso `k1` di nuovo → stessa risposta, una sola riga audit `order_start`; chiusura con `client_key` su intervento annullato → 409 con «annullato»; chiusura due volte da W1 e W2 (vice, caposquadra assente) con chiavi diverse → la seconda `already:true`; `at` +3 h → `time_corrected:true`; avvio senza `version` né `client_key` → 400; foto con `client_key` ripetuto → un solo allegato.
- [ ] **Step 2: esegui** `cd core && cargo test teams::` e e2e → FAIL.
- [ ] **Step 3: implementa** le funzioni e le modifiche alle rotte (chiave = `client_key`, per persona; `may_lead` con `at` dell'azione; messaggi dei rifiuti in parole). `teams::purge(st)` per azienda (`DELETE … WHERE tenant_id=$1 AND at < now() - interval '7 days'`), chiamata ogni 180 giri da `field_changes::push_loop`.
- [ ] **Step 4: esegui** unit + e2e → PASS; e2e esistenti che toccano le transizioni: `bash qa/field-intervention-e2e.sh`, `bash qa/state-guards-e2e.sh`, `bash qa/myday-e2e.sh` → PASS.
- [ ] **Step 5: commit** `feat(campo): azioni dell'operaio ripetibili senza doppioni e con l'ora del telefono` con `docs/app-operaio.md`.

### Task 3: Presenze e ore

**Files:**
- Modify: `core/src/teams.rs`, `core/src/field.rs` (`order_arrive`, `order_start`, `order_complete`), `core/src/main.rs`, `core/src/privacy.rs`, `qa/team-presence-e2e.sh`, `docs/gdpr-privacy-audit.md`

**Interfaces:**
- Consumes: Task 1–2.
- Produces (HTTP, tutte `require_module(..,"interventi")`):
  - `POST /api/orders/:id/presence {"action":"in"|"out", at?, client_key?}` — la propria; solo membri attuali della squadra (o chi ha già un tratto aperto per «out»); «in» con tratto già aperto → 409.
  - `GET /api/orders/:id/presences` → `{"people":[{"user_id","name","role","absent","intervals":[{"id","in_at","out_at","corrected","set_by_name"}]}],"can_edit":bool}` — chi guida, membri della squadra, pianificatore.
  - `PUT /api/orders/:id/presences {"people":[{"user_id","intervals":[{"in_at","out_at"}]}], at?, client_key?}` — sostituisce i tratti delle persone elencate (lista vuota = non c'era); chi guida o pianificatore; dopo la chiusura chi guida solo nel giorno di chiusura; `corrected=true` se la persona ≠ chi scrive; audit `presence_correct` con prima/dopo.
- Regole dentro le rotte esistenti: in `Ognuno`, `order_arrive` da un membro = tratto «in» proprio + `arrived_at` COALESCE; `order_start` di chi guida senza tratto aperto → tratto dall'ora di avvio; `order_complete` (ogni modalità) chiude i tratti aperti all'ora di chiusura.
- GDPR: `PII_EXPORT` + `("presenze","work_order_presence","user_id")`; `PII_REMOVE` + `("client_actions","user_id")`. Anonimizzazione: le presenze restano legate allo pseudonimo, come le ore (nessuna cancellazione); conservazione = quella degli interventi (FK CASCADE).

- [ ] **Step 1: e2e che fallisce**, sezione `== presenze ==` (modalità `ognuno`, W1 caposquadra, W2 vice, W3 membro):
  - W3 `presence in` (at 9:05) → `arrived_at` dell'intervento = 9:05; W3 di nuovo `in` → 409; W3 `out` 10:00, `in` 10:30; W1 avvia senza arrivo → tratto W1 dall'avvio; chiusura 11:30 → tratti aperti chiusi a 11:30; `work_hours` di W3 = 55+60 min (pausa esclusa), una riga per tratto; nessuna riga doppia per l'intervento.
  - W3 (membro) `PUT presences` → 403; W1 `PUT` per W3 lo stesso giorno → 200, `corrected=true`, audit con prima/dopo; giorno dopo (`/api/_test/advance`) W1 → 403 «Dopo il giorno di chiusura le presenze le corregge l'ufficio»; pianificatore → 200.
  - persona di un'altra squadra `presence in` → 403; altro tenant `GET presences` → 403/404.
  - Review Focus 2: con tratto aperto cambio a `come_oggi`, chiusura → tratto chiuso, ore presenti.
  - Review Focus 3: W3 tolto dalla squadra con tratto aperto → `presence out` 200; nuovo `in` → 403.
  - modulo `interventi` spento → 403 sulle tre rotte; export GDPR di W3 con `presenze` non vuoto; dopo anonimizzazione di W3 le sue righe `work_hours` restano (con lo pseudonimo) e `client_actions` di W3 = 0.
- [ ] **Step 2: esegui** → FAIL.
- [ ] **Step 3: implementa** rotte e regole (validazione: `out ≥ in`, `in` non nel futuro con `action_time`, tratti non sovrapposti per persona, persone ammesse).
- [ ] **Step 4: esegui** e2e → PASS; `bash qa/gdpr-audit-e2e.sh`, `bash qa/gdpr-anonymize-full-e2e.sh`, `bash qa/handler-guards.sh`, `bash qa/owner-pool-audit.sh` → PASS/0.
- [ ] **Step 5: commit** `feat(campo): presenze a tratti della squadra e ore di ognuno` con `docs/app-operaio.md`, `docs/gdpr-privacy-audit.md`.

### Task 4: App — modalità di squadra e presenze

**Files:**
- Modify: `core/src/myday.rs`, `console/static/worker/index.html`, `console/static/worker/sw.js` (cache RT nuova `yw-worker-rt-v5`), `console/tools/i18n/en.json`, `console/static/i18n-en.js`, `qa/myday-e2e.sh`, `docs/manuale-utente.md`

**Interfaces:**
- Consumes: Task 1–3 rotte.
- Produces (`GET /api/my/day`): `team_mode` (`come_oggi|telefono_squadra|ognuno`); nei membri di `teams` anche `id` e `role`; su ogni intervento di squadra `lead: {"name", "me": bool, "anyone": bool}` (chi guida oggi) e `my_presence: {"open_in": ts|null, "minutes": int}`.

- [ ] **Step 1: test che falliscono** — `qa/myday-e2e.sh`: nuovi controlli sui campi sopra (modalità `ognuno`, W1 caposquadra → `lead.me` per W1, `lead.name` per W3; `my_presence.open_in` dopo `presence in`). Giro cliccato playwright nello scratchpad (`m4giro/worker-giro.cjs`, schema di `m3giro`): 
  - `telefono_squadra`: caposquadra vede «Siamo arrivati» e «Chi c'è oggi · 3 di 4»; «Chi c'è oggi» apre l'elenco (opzione 1) con assente non spuntato e orari precompilati; tocco su un orario → cambio; «Conferma e chiudi l'intervento» → intervento completato e presenze salvate; un membro non vede i pulsanti e legge «… li registra Marco Bianchi (caposquadra)».
  - `ognuno`: membro vede «La mia presenza» → «Sono arrivato» → «Sei qui dalle …» → «Vado via»; caposquadra vede «Presenze della squadra» con «Segna per lui» e «corretta da …».
  - `come_oggi`: schermate invariate (nessun «La mia presenza», nessun «Chi c'è oggi»).
- [ ] **Step 2: esegui** → FAIL.
- [ ] **Step 3: implementa** campi in `myday.rs`; nell'app le tre varianti come nei mockup «Telefono del caposquadra», «Presenze · Opzione 1», «Telefono di un altro della squadra», «Operaio · la mia presenza», «Caposquadra · presenze della squadra»; le chiamate passano da `qSend()` di Task 5 se già presente, altrimenti `api()` (Task 5 le sposta).
- [ ] **Step 4: esegui** myday-e2e + giro → PASS; `bash qa/console-syntax.sh`, `node qa/lib/worker-notes-check.js console/static/worker/index.html`, `bash qa/ui-drift-check.sh`, `bash qa/touch-targets-check.sh`, `bash qa/i18n-gate.sh` → verdi.
- [ ] **Step 5: commit** `feat(campo): app operaio, caposquadra e presenze` con `docs/manuale-utente.md`.

### Task 5: App — coda delle azioni senza rete (opzione 1)

**Files:**
- Modify: `console/static/worker/index.html`, `console/static/worker/sw.js`, `console/tools/i18n/en.json`, `console/static/i18n-en.js`, `docs/manuale-utente.md`, `docs/app-operaio.md`

**Interfaces:**
- Consumes: Task 2 (`client_key`, `at`, risposte `already`/`time_corrected`), Task 3–4.
- Produces (JS nell'app):
  - `qSend(kind, req)` — `kind` ∈ `arrivo|avvio|chiusura|rapporto|presenza|presenze|foto|segnalazione`; `req = {method, url, body?, blob?, query?, label, order_id}`; mette in coda con `client_key` (uuid) e `at` (ISO del telefono), aggiorna subito la giornata in locale e prova a inviare.
  - `qFlush()` — invia in ordine; esiti: transitorio (rete, 5xx, 408, 429, sessione scaduta) → resta; 4xx → «non applicata» con il messaggio del server; segnalazione = crea la richiesta poi le sue foto (chiavi derivate `<key>-f<n>`).
  - IndexedDB `yw-outbox`, store per persona (`uid`); `qRender()` disegna fascia «Senza rete · N azioni da inviare» / «N azioni in invio», riquadro «Da inviare», riquadro «Non applicata» con «Ho capito» (mockup «Senza rete · Opzione 1»).
  - Invii: evento `online`, avvio, `visibilitychange`, ogni 30 s ad app aperta. L'SOS e le code esistenti (conferma «Stai bene?», note) restano dove sono.

- [ ] **Step 1: giro che fallisce** (`m4giro/offline-giro.cjs`, playwright `context.setOffline(true)`):
  - senza rete: «Siamo arrivati», «Avvia», 2 foto dopo, «Conferma e chiudi» → fascia «Senza rete · 4 azioni da inviare» (o il numero giusto) e righe «IN ATTESA»; la giornata mostra già «Lavoro avviato»;
  - rete di nuovo (`setOffline(false)` + evento `online`) → coda vuota, sul server intervento completato con `work_started_at` = ora del telefono, 2 foto, presenze;
  - un'azione su intervento annullato nel frattempo dal pianificatore → riquadro «Non applicata» con «annullato»; «Ho capito» lo toglie;
  - Review Focus 4: due utenti sullo stesso browser: azioni in coda di W1, uscita → avviso esplicito; entra W3 → la coda di W1 non parte a nome di W3;
  - limite foto: 31ª foto senza rete → messaggio «aspetta la rete».
- [ ] **Step 2: esegui** → FAIL.
- [ ] **Step 3: implementa** coda e interfaccia; sposta su `qSend` arrivo, avvio, chiusura, rapporto, presenze, foto e segnalazioni (oggi bozza testo senza rete); `sw.js` cache `yw-worker-rt-v6`.
- [ ] **Step 4: esegui** giro + gate di Task 4 → verdi; giro M3 (`m3giro/run.sh`) ancora verde.
- [ ] **Step 5: commit** `feat(campo): app operaio, azioni in coda senza rete` con `docs/manuale-utente.md`, `docs/app-operaio.md`.

### Task 6: Console — Parametri, Squadre, Presenze nella scheda

**Files:**
- Modify: `console/static/app.html`, `console/static/app.css`, `console/tools/i18n/en.json`, `console/static/i18n-en.js`, `docs/manuale-utente.md`

**Interfaces:**
- Consumes: param `campo.modo_squadre` (pagina Parametri già generica per `Kind::Choice`), `POST …/members/:uid/role`, `GET/PUT /api/orders/:id/presences`, `GET /api/user-groups` con `role`.

- [ ] **Step 1: giro che fallisce** (`m4giro/console-giro.cjs`):
  - Parametri → Interventi: «Come lavorano le squadre» con tre scelte in parole (nessun `come_oggi` grezzo), salva «Ognuno il suo telefono»;
  - Utenti e ruoli → Gruppi → «Squadra Nord»: colonna «Ruolo nella squadra» (Caposquadra/Vice/Membro) e «Oggi» (Presente / Assente · ferie), riquadro «Chi guida oggi: …»; secondo caposquadra → messaggio chiaro;
  - scheda intervento di squadra: sezione «Presenze» (persona, tratti, «corretta da …»), il pianificatore cambia un orario e salva; intervento di una persona → sezione assente.
- [ ] **Step 2: esegui** → FAIL.
- [ ] **Step 3: implementa** (form del gruppo `ugForm`: select ruolo per i membri spuntati, salva con la rotta ruolo; sezione `#ordPres` dopo `#ordChg` in `openOrder`).
- [ ] **Step 4: esegui** giro + `bash qa/ui-drift-check.sh`, `bash qa/look-b-check.sh`, `bash qa/state-tones-check.sh`, `bash qa/touch-targets-check.sh`, `bash qa/console-syntax.sh`, `bash qa/i18n-gate.sh` → verdi.
- [ ] **Step 5: commit** `feat(campo): console, modalità delle squadre, ruoli e presenze` con `docs/manuale-utente.md`.

### Task 7: Chiusura

- [ ] **Step 1:** `MODE=core bash qa/run-all.sh` → 0 falliti (in particolare po-safety, devices-iot-po, loneworker, immobility, escalation-*, module-autonomy, module-gating, field-changes, team-presence); `ywalert-delivery-e2e.sh` con `YW_ESC_SINK_LOG` se saltata.
- [ ] **Step 2:** `docs/app-operaio.md` riga M4 **fatta**; commit `docs(campo): M4 fatta`; push; CI verde.
