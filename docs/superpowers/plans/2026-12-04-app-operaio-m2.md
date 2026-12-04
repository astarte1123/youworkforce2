# App dell'operaio M2 — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** l'operaio segnala dal campo problemi e lavori extra con foto (diventano richieste per il pianificatore), scatta foto prima/dopo dell'intervento, e la console li mostra; le richieste smettono di essere leggibili da tutti.

**Architecture:** una migrazione (0202) estende `service_requests`, aggiunge `service_request_attachments` e la fase sulle foto dell'intervento. Le API nuove (segnalazioni e foto delle richieste) stanno in un file nuovo `core/src/field_issues.rs`; le correzioni a richieste, conversione e foto dell'intervento restano in `core/src/field.rs`. App operaio e console sono HTML/JS statici già esistenti.

**Tech Stack:** Rust/axum + sqlx + Postgres (RLS), JS vanilla in `console/static/app.html` e `console/static/worker/index.html`, prove e2e in bash+curl+python (`qa/*.sh`).

**Spec:** `docs/superpowers/specs/2026-12-04-app-operaio-m2-design.md` · **Bozza grafica approvata:** https://claude.ai/artifact/J1SubivhucGEqAyPVQJqK3 (foto: **opzione B**, scelta PO 04/12/2026)

## Global Constraints

- Ogni query su `st.owner_pool` porta `tenant_id=$n` esplicito (gate `qa/owner-pool-audit.sh`); dentro `db::begin_tenant` vale la RLS.
- Tempo di dominio da `st.clock.now()` (`reported_at`), non `now()` SQL.
- Tipo del file dai byte con `crate::api::file_kind`; corpo < 4 byte → 400 «file vuoto»; > 10_000_000 byte → 400 «file troppo grande (max 10MB)». Foto delle richieste: solo `image/*` (altrimenti 400 «solo foto»).
- Tutto sotto il modulo `interventi` (`require_module`/`module_active`).
- Mai codici grezzi in UI: `problema` → «Problema», `extra` → «Lavoro extra»; fasi `prima`/`durante`/`dopo` → «Prima»/«Durante»/«Dopo»; stati richiesta per l'operaio: `nuova` «Inviata», `presa` «Presa in carico», `convertita` «Diventata un intervento», `chiusa` «Chiusa».
- `window.confirm/prompt` vietati: usare `askConfirm`/`askPrompt`.
- Ogni testo nuovo in IT tradotto in `console/tools/i18n/en.json` (poi `python console/tools/i18n/build.py --gate`), regole in `console/tools/i18n/README.md`.
- Niente px nuovi nel markup della console: scala `--s-*` di `app.css`.
- Documentazione aggiornata nello stesso commit del codice che la riguarda.
- Un solo `cargo build` alla volta; dopo ogni modifica al core: ricompila e riavvia il core (procedura in `qa/runbooks.md`) prima delle suite.
- Commit in italiano, `feat(campo): …` / `fix(campo): …`, con la riga `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **Collega di squadra**: il membro del gruppo assegnato vede le segnalazioni dell'intervento e le loro miniature, ma `GET /api/requests` gli dà 403 → test in Task 3 e Task 4.
2. **Operaio che modifica dopo la presa in carico**: aggiungere o togliere foto a una propria segnalazione non più `nuova` → 409 «la richiesta è già in mano al pianificatore» → test in Task 4.
3. **Pianificatore ristretto per sede**: vede le richieste delle sue sedi e quelle senza sede (create in console), non quelle di altre sedi; lo stesso per le foto → test in Task 2 e Task 4.
4. **Intervento d'origine cancellato**: la richiesta resta (`source_order_id` NULL), si legge e si converte; nella conversione la riga «Segnalato da…» non compare → test in Task 6.
5. **Input sporchi**: descrizione vuota o di soli spazi, `kind` diverso da `problema|extra`, `phase` sconosciuta → 400 con messaggio chiaro (fase sconosciuta: 400, non silenziosamente NULL) → test in Task 3 e Task 5.

---

### Task 1: Migrazione 0202

**Files:**
- Create: `core/migrations/0202_richieste_dal_campo.sql`

**Interfaces:**
- Produces: colonne `app.service_requests.kind text CHECK (kind IN ('problema','extra'))`, `source_order_id uuid REFERENCES app.work_orders(id) ON DELETE SET NULL`, `site_id uuid REFERENCES app.sites(id) ON DELETE SET NULL`, `reported_at timestamptz`; indice `service_requests_source_idx (tenant_id, source_order_id)`; tabella `app.service_request_attachments(id uuid pk default gen_random_uuid(), tenant_id uuid not null → tenants CASCADE, request_id uuid not null → service_requests CASCADE, filename text, content_type text not null, data bytea not null, created_by uuid → users SET NULL, created_at timestamptz not null default now())` con indice `(tenant_id, request_id)`, GRANT a `app_rt`, RLS + policy `tenant_isolation` (stessa forma di `0070_field_work_attachments.sql`); colonna `app.work_order_attachments.phase text CHECK (phase IN ('prima','durante','dopo'))`.

- [ ] **Step 1: Scrivi la migrazione.** In coda, ricrea i trigger `yw_same_tenant` delle due tabelle copiando il blocco `DO $$ … $$` di `0147_same_tenant_lighter.sql` con in più `AND ch.relname IN ('service_requests','service_request_attachments')` nel `WHERE` (così coprono anche le FK nuove). Commento d'intestazione in italiano (perché, decisione PO 04/12/2026).
- [ ] **Step 2: Ricompila, riavvia il core e verifica.**
  Run: `docker exec -i ywdb psql -U postgres -d youworkforce -tAc "SELECT count(*) FROM pg_trigger WHERE tgname='yw_same_tenant' AND tgrelid IN ('app.service_requests'::regclass,'app.service_request_attachments'::regclass)"`
  Expected: `2`. E `\d app.work_order_attachments` mostra `phase`.
- [ ] **Step 3: Commit** `feat(campo): migrazione 0202 richieste dal campo e fasi delle foto`.

### Task 2: Permessi delle richieste

**Files:**
- Modify: `core/src/field.rs` (`list_requests` ~553, `create_request` ~567)
- Modify: `console/static/app.html:122` (voce di menu `richieste`)
- Modify: `qa/richieste-e2e.sh`, `qa/analytics-e2e.sh`, `qa/state-guards-e2e.sh` (solo se usano utenti senza `plan`)
- Create: `qa/field-issues-e2e.sh` (scheletro: tenant usa-e-getta come `qa/myday-e2e.sh`, utenti `pl` pianificatore, `pr` pianificatore ristretto alla sede S1 via `INSERT INTO app.operator_sites`, `au` auditor, `w1`/`w2` lavoratori nel gruppo G1, `w3` lavoratore fuori gruppo; sedi S1, S2; un intervento O1 su S1 assegnato al gruppo G1, O2 su S2)

**Interfaces:**
- Produces: `pub(crate) async fn requests_reader(st: &AppState, s: &Session) -> Result<Option<HashSet<Uuid>>, (StatusCode,String)>` in `field.rs`: `require_any_cap(s, &["plan","orders.view_all"])?` poi `Ok(allowed_sites(st, s).await)`. La usano Task 3, 4.
- `list_requests` restituisce in più: `kind`, `source_order_id`, `source_order_title`, `site_id`, `site_name`, `reported_at`, `created_by_name` (`COALESCE(u.full_name,u.email)`), `photos` (conteggio da `service_request_attachments`). Filtro: righe con `site_allowed(&set, site_id)`.

- [ ] **Step 1: Test che falliscono** in `qa/field-issues-e2e.sh`:
  - `w1 GET /api/requests` → `403`; `au GET /api/requests` → `200`; `w1 POST /api/requests {"title":"x"}` → `403`; `au POST /api/requests` → `403`; `pl POST` → `200`.
  - richiesta R_S2 con `site_id`=S2 (inserita con `sqlq`), R_none senza sede: `pr GET /api/requests` contiene R_none e non R_S2; `pl` le vede entrambe.
- [ ] **Step 2:** `bash qa/field-issues-e2e.sh` → FAIL sui casi sopra.
- [ ] **Step 3: Implementa** `requests_reader`, usala in `list_requests` (filtro sede lato Rust dopo la query, JOIN `sites`, `users`, `work_orders` per i nomi), `require_cap(&s,"plan")` in `create_request`. Menu: `roles:[]`, `cap:['plan','orders.view_all']`. Pulsanti di modifica restano con `can(...,'plan')`.
- [ ] **Step 4:** suite nuova verde per questi casi; `bash qa/richieste-e2e.sh`, `qa/analytics-e2e.sh`, `qa/state-guards-e2e.sh` verdi (correggi solo l'utente usato, se necessario).
- [ ] **Step 5: Commit** `fix(campo): richieste leggibili solo da chi pianifica o vede tutti gli interventi, per sede` + nota in `docs/gdpr-privacy-audit.md` (chi legge le richieste).

### Task 3: Segnalazione dal campo (API)

**Files:**
- Create: `core/src/field_issues.rs`
- Modify: `core/src/main.rs` (`mod field_issues;` + rotte), `core/src/api.rs:23` (`pub(crate) use crate::field_issues::*;`)
- Test: `qa/field-issues-e2e.sh`

**Interfaces:**
- Consumes: `order_edit_allowed`, `order_view_allowed` (field.rs), `requests_reader` (Task 2), `audit`.
- Produces:
  - `#[derive(Deserialize)] pub struct IssueReq { pub kind: String, pub description: String, #[serde(default)] pub priority: Option<i32> }`
  - `pub async fn order_issue_create(State, HeaderMap, Path<Uuid>, Json<IssueReq>) -> R` → `POST /api/orders/:id/issues` → `{"id": uuid}`
  - `pub async fn order_issues_list(State, HeaderMap, Path<Uuid>) -> R` → `GET /api/orders/:id/issues` → array di `IssueView`
  - `pub async fn my_issues(State, HeaderMap) -> R` → `GET /api/my/issues` → array di `IssueView` (ultimi 30 giorni da `st.clock.now()`, `created_by = s.user_id`, più recenti prima)
  - `IssueView` JSON: `{id, kind, description, priority, status, reported_at, created_by_name, mine: bool, order_id (convertita), source_order_id, source_order_title, photos: [{id, created_at}]}`
  - `fn issue_title(kind: &str, order_title: &str, site: Option<&str>) -> String` → `"Lavoro extra · Potatura siepi · Condominio Le Querce"` (senza sede: due parti). Unit test in fondo al file.

- [ ] **Step 1: Test che falliscono** (e2e + `#[cfg(test)] mod issue_title_tests`):
  - `w1 POST /api/orders/O1/issues {"kind":"extra","description":"Gelso nel cortile"}` → 200 con `id`; la richiesta in `pl GET /api/requests` ha `kind=extra`, `site_id=S1`, `client_id` dell'intervento, `source_order_id=O1`, `requester` = nome di w1, titolo che inizia con «Lavoro extra · ».
  - `w2` (stesso gruppo) può segnalare → 200; `w3` → 403; utente di un altro tenant → 403/404.
  - intervento O1 annullato (copia annullata O3) → 409 «intervento annullato: non si segnala»; intervento completato → 200.
  - `description` `"   "` → 400; `kind":"altro"` → 400; `priority` diversa da 2/3 → 400.
  - `w2 GET /api/orders/O1/issues` vede la segnalazione di w1 con `mine=false`; `w3` → 403.
  - `w1 GET /api/my/issues` contiene la sua con `status=nuova`.
  - registro attività: riga `request_from_field` con `request_id` e `order_id` (query su `app.audit_log` via `sqlq`/psql).
- [ ] **Step 2:** suite → FAIL (404 sulle rotte).
- [ ] **Step 3: Implementa.** `order_issue_create`: `order_edit_allowed`; stato dall'intervento (`annullato` → 409); `priority` default 2; insert dentro `db::begin_tenant` con `reported_at = st.clock.now()`, `created_by = s.user_id`, `requester = COALESCE(full_name,email)` dell'utente; `audit(..., "request_from_field", json!({"request_id","order_id","kind"}))`. `order_issues_list`: `order_view_allowed` poi `WHERE tenant_id=$1 AND source_order_id=$2 ORDER BY reported_at DESC`.
- [ ] **Step 4:** suite e `cargo test issue_title` verdi.
- [ ] **Step 5: Commit** `feat(campo): l'operaio segnala problemi e lavori extra dall'intervento`.

### Task 4: Foto delle richieste

**Files:**
- Modify: `core/src/field_issues.rs`, `core/src/main.rs`
- Test: `qa/field-issues-e2e.sh`

**Interfaces:**
- Produces:
  - `pub(crate) async fn request_view_allowed(st, s, rid: Uuid) -> Result<(Uuid /*tid*/, RequestMeta), (StatusCode,String)>` con `RequestMeta { created_by: Option<Uuid>, status: String, site_id: Option<Uuid>, source_order_id: Option<Uuid> }`. Ammessi: lettore (`requests_reader` + `site_allowed`), chi l'ha creata, chi ha `order_view_allowed` sull'intervento d'origine.
  - `POST /api/requests/:id/attachments` (corpo = byte, query `filename`) → `{"id"}`: ammesso `plan` (con sede ammessa) oppure creatore con `status='nuova'`; creatore con stato diverso → 409.
  - `GET /api/requests/:id/attachments` → `[{id, filename, content_type, created_at, mine}]`; `GET /api/requests/attachments/:aid` → byte via `crate::api::serve_user_file`; `DELETE /api/requests/attachments/:aid`: `plan` oppure chi l'ha caricata finché `nuova` (altrimenti 409).
  - `IssueView.photos` (Task 3) letto da questa tabella.

- [ ] **Step 1: Test che falliscono:** w1 carica una JPEG minima (byte `\xff\xd8\xff\xe0…`, generata con python) sulla sua segnalazione → 200; un PDF (`%PDF-1.4`) → 400 «solo foto»; 11 MB → 400; w2 (collega) legge la foto → 200, w3 → 403; `pr` (ristretto S1) legge le foto della richiesta su S1 → 200 e quelle di R_S2 → 403; pl mette la richiesta `presa` → w1 aggiunge foto → 409 e toglie foto → 409; pl toglie foto → 200.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3: Implementa** (stesso schema di `order_attachment_add`; query di lettura su `owner_pool` con `tenant_id`).
- [ ] **Step 4:** verde.
- [ ] **Step 5: Commit** `feat(campo): foto delle segnalazioni dal campo` + `docs/gdpr-privacy-audit.md` (foto delle richieste: nel DB, chi le vede, si cancellano con la richiesta).

### Task 5: Fasi delle foto dell'intervento e lettura con permesso di lettura

**Files:**
- Modify: `core/src/field.rs` (`order_attachment_add` ~830, `order_attachments_list` ~852, `order_attachment_get` ~864)
- Test: `qa/field-issues-e2e.sh`

**Interfaces:**
- Produces: query `phase=prima|durante|dopo` su `POST /api/orders/:id/attachments` (assente = NULL; altro valore → 400 «fase della foto sconosciuta»; ammessa solo con `kind=photo`); l'elenco restituisce `"phase"`.

- [ ] **Step 1: Test che falliscono:** w1 carica foto `phase=prima` e `phase=dopo` su O1 (in corso) → l'elenco ha le due fasi; `phase=boh` → 400; `au` (auditor, `orders.view_all`) legge `GET /api/orders/attachments/:aid` → 200 (oggi 403); `au` DELETE → 403.
- [ ] **Step 2:** FAIL.
- [ ] **Step 3: Implementa;** in `order_attachment_get` sostituisci `order_edit_allowed` con `order_view_allowed`.
- [ ] **Step 4:** verde + `bash qa/field-intervention-e2e.sh` verde.
- [ ] **Step 5: Commit** `feat(campo): foto prima, durante e dopo; foto leggibili da chi vede l'intervento`.

### Task 6: Conversione con sede, cliente, origine e foto

**Files:**
- Modify: `core/src/field.rs` (`convert_request` ~598)
- Test: `qa/field-issues-e2e.sh`

**Interfaces:**
- Consumes: colonne di Task 1.
- Produces: l'intervento creato ha `site_id` e `client_id` della richiesta; `instructions` = descrizione + `"\n\nSegnalato da {requester} durante «{titolo origine}» del {gg/mm/aaaa}"` solo se l'origine esiste; foto della richiesta copiate in `work_order_attachments` con `kind='photo'`, `phase='prima'`, `created_by` = email di chi le ha caricate (o della sessione), nella stessa transazione.

- [ ] **Step 1: Test che falliscono:** pl converte la segnalazione di w1 (con 1 foto) → l'intervento nuovo ha `site_id=S1`, cliente, istruzioni con «Segnalato da», 1 allegato `phase=prima`; `my/issues` di w1 mostra `status=convertita` con `order_id`. Richiesta con origine cancellata (`DELETE` dell'intervento via `sqlq`) → si converte, niente «Segnalato da».
- [ ] **Step 2:** FAIL.
- [ ] **Step 3: Implementa** (una sola transazione; `RETURNING` esteso con `site_id, source_order_id, requester`).
- [ ] **Step 4:** verde + `qa/richieste-e2e.sh`, `qa/state-guards-e2e.sh` verdi.
- [ ] **Step 5: Commit** `feat(campo): la conversione porta sede, cliente, origine e foto`.

### Task 7: App dell'operaio

**Files:**
- Modify: `console/static/worker/index.html` (`openDayOrder` ~1036, `openOrderExec` ~1160, `exAttLoad`/`exPhoto` ~1229)

**Interfaces:**
- Consumes: API dei Task 3–5.
- Produces (JS): `openOrderExec(o, day)` (`day` = voce di `DAY.orders` se aperta dalla giornata); `exPhotoPhase(id, phase)`; `issueSheet(orderId)`; `issueSend(orderId)`; `issuesLoad(orderId)`; `issuePhotoDel(aid, orderId)`; bozza locale in `localStorage['yw_issue_draft_'+orderId]`.

- [ ] **Step 1: Scheda completa.** `openDayOrder(id)` passa la voce della giornata; la scheda mostra, quando presenti: orario e durata, attività e quantità, cliente, mezzi, «Con te» (colleghi), meteo e avvisi. Ordine delle sezioni: cosa e quando → dove (mappa, naviga, accesso) → istruzioni e brief → arrivo/avvio → foto → segnalazioni → esecuzione/rapporto.
- [ ] **Step 2: Foto opzione B** (bozza, tavola «Foto opzione B»): riquadri affiancati PRIMA (ultima foto + «N foto» + «Aggiungi») e DOPO (tratteggiato «Scatta la foto dopo», sotto «Prima di inviare il rapporto»), riga «Durante e altre foto · N» con «+ Altra foto» (fase `durante`; le foto senza fase finiscono qui). Ogni pulsante apre `<input type=file accept=image/* capture=environment>` nascosto e carica subito con la fase. Visibile anche prima di «Avvia lavoro»; nascosto a intervento chiuso.
- [ ] **Step 3: Segnalazioni** (tavole «Scheda» e «Segnala»): pulsante arancione «Segnala problema / lavoro extra» sempre visibile (non su intervento annullato), riga di spiegazione; foglio con due pulsanti grandi Problema/Lavoro extra con spiegazione, descrizione obbligatoria con dettatura (riusa la funzione di dettatura delle note), urgenza Normale/Urgente (2/3), foto multiple con anteprima e «×», avviso «Non è un allarme: se c'è un pericolo usa SOS», «Invia al pianificatore» (disabilitato durante l'invio: niente doppio invio). Invio = POST segnalazione poi POST di ogni foto; se una foto fallisce: toast con quante sono arrivate. Senza rete: toast «Serve la rete per inviare la segnalazione» e testo salvato in bozza, ripreso alla riapertura. Sotto il pulsante l'elenco da `GET /api/orders/:id/issues`: tipo, descrizione, chi e quando («Tu» se `mine`), stato in parole, miniature; «×» sulle proprie foto solo se `status=nuova`.
- [ ] **Step 4: Verifica:** `bash qa/console-syntax.sh` e `bash qa/touch-targets-check.sh` verdi; giro con playwright (operaio w1 del tenant della suite o operaio Idealverde): foto prima, segnala extra con foto, foto dopo, rapporto; screenshot.
- [ ] **Step 5: Commit** `feat(app-operaio): scheda completa, foto prima e dopo, segnala problema o lavoro extra` + `docs/app-operaio.md` (M2 fatta, come funziona).

### Task 8: Console

**Files:**
- Modify: `console/static/app.html` (`vRichieste` ~4498, `reqOpen` ~4524, `REQ_STATI` ~4497, dettaglio intervento ~4760–4810, nav ~122)

**Interfaces:**
- Consumes: campi nuovi di `GET /api/requests` (Task 2), foto (Task 4), `phase` (Task 5), `GET /api/orders/:id/issues` (Task 3).
- Produces (JS): `REQ_KIND={problema:'Problema',extra:'Lavoro extra'}`; filtro `v._reqFilter` in `'tutte'|'campo'|'cliente'`; `reqPhotos(id)`; `ordPhotoGroups(id)`; `ordIssues(id)`.

- [ ] **Step 1: Richieste** (tavola «Console · Richieste dal campo»): colonne Tipo (chip Problema/Lavoro extra + «Urgente» se priorità 3), Descrizione (titolo + «da «intervento» · N foto»), Sede, Da (etichetta «DAL CAMPO» + persona e ora), Stato; filtri a pillola «Tutte · N», «Dal campo · N», «Dal cliente · N». Drawer: per le richieste dal campo, segnalata da / durante (link `openOrder(source_order_id)`) / sede / cliente / foto grandi cliccabili; nota «Creando l'intervento passano sede, cliente e foto (come prima)»; pulsante principale «Crea intervento» (= `reqConvert`), il «Chiudi» esistente rinominato «Archivia senza intervento» (stato `chiusa`, nessuna logica nuova). Chi ha solo `orders.view_all` vede tutto in sola lettura.
- [ ] **Step 2: Contatore** delle richieste `nuova` sulla voce di menu Richieste (dallo stesso `GET /api/requests` al caricamento della console, solo se la voce è visibile).
- [ ] **Step 3: Scheda intervento** (tavola «Console · Scheda intervento»): sezione «Foto e segnalazioni» visibile a chi vede l'intervento (anche sola lettura) e in ogni stato: PRIMA e DOPO affiancate (foto grande + miniature, chi e quando; DOPO vuoto: «Ancora nessuna foto dopo»), poi «Durante e altre foto», poi «Segnalazioni dal campo · N» con tipo, testo, chi/quando, «Apri la richiesta» o «Intervento creato». Il caricamento allegati esistente resta per chi modifica, con la scelta della fase per le foto. Il dettaglio resta un drawer: la scheda a schede della bozza diventa una sezione.
- [ ] **Step 4: Verifica:** `bash qa/console-syntax.sh`, `bash qa/ui-drift-check.sh`, `bash qa/look-b-check.sh` verdi; giro con playwright da pianificatore acme: vede la richiesta dal campo con foto, filtra, converte, apre l'intervento nuovo con sede, cliente e foto «Prima»; screenshot.
- [ ] **Step 5: Commit** `feat(console): richieste dal campo e foto prima/dopo nella scheda intervento` + `docs/manuale-utente.md` (Richieste dal campo, foto prima/dopo).

### Task 9: Traduzioni, registrazione suite, chiusura

**Files:**
- Modify: `console/tools/i18n/en.json`, eventualmente `console/tools/i18n/missing-ok.txt`
- Modify: `qa/run-all.sh` (aggiungi `field-issues-e2e.sh` alla lista CORE accanto a `richieste-e2e.sh`)
- Modify: `qa/myday-e2e.sh` solo se la scheda richiede campi nuovi da `/my/day`

- [ ] **Step 1:** `python console/tools/i18n/extract.py` poi traduci le frasi nuove in `en.json`; `bash qa/i18n-gate.sh` → verde.
- [ ] **Step 2:** `bash qa/run-all.sh` (MODE=core) → stesso numero di FAIL di prima (zero atteso) più la suite nuova verde.
- [ ] **Step 3:** aggiorna `docs/app-operaio.md` (M2 «fatta», data) e la memoria del progetto.
- [ ] **Step 4: Commit** `chore(campo): traduzioni e suite delle segnalazioni dal campo`; push; controlla la CI fino al verde.

---

## Note e scelte fatte

- **Foto opzione B** scelta dal PO il 04/12/2026.
- **«Archivia senza intervento»** = lo stato `chiusa` già esistente, solo rinominato nel drawer (nessuna logica nuova).
- **Prima/dopo nel PDF per il cliente**: tolto. Oggi non esiste un PDF del rapporto d'intervento: sarebbe una funzione nuova, da decidere a parte.
- `service_request_attachments.created_by` è l'id dell'utente (uuid), non l'email come in `work_order_attachments`: serve per il controllo «chi l'ha caricata» e segue il trigger stesso-tenant.
- Le API nuove vanno in `core/src/field_issues.rs` per non allungare `field.rs`; le correzioni a funzioni esistenti restano dove sono.
