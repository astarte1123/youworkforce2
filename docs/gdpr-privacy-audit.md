# Privacy e audit (GDPR + registro attività)

Voce menu **«Privacy e audit»** (console → gruppo *Configurazione*, solo `tenant_admin`).
Riunisce tre strumenti di compliance per il tenant: diritto d'accesso (export), diritto
all'oblio (anonimizzazione), policy di ritenzione e il registro delle attività (audit log).

## GDPR · dati personali

Elenco paginato degli utenti del tenant con stato (attivo / anonimizzato) e due azioni.

`GET /api/gdpr/users` (capability `gdpr.manage`). Parametri query opzionali:
- `q` — sottostringa (ILIKE) sull'email;
- `role` — filtro esatto sul ruolo;
- `status` — `active` (non anonimizzati) / `anonymized` (anonimizzati);
- `limit` — 1..500, default 100; `offset` — paginazione (≥0).

Risposta: `{rows:[{id,email,role,phone,created_at,anonymized_at}], roles:[...], count, total, limit, offset}`
ordinata per ruolo+email. `total` è il numero di righe che soddisfano il filtro (per la paginazione);
`roles` è l'elenco distinto per popolare il filtro a tendina.

**Export CSV**: `GET /api/gdpr/users/export` applica gli stessi filtri (senza paginazione, max 50000
righe) e restituisce un CSV (RFC4180) con colonne `email,ruolo,telefono,creato,stato,anonimizzato_il`;
l'export stesso è tracciato (`gdpr_users_export`).

### Export (diritto d'accesso)
`GET /api/gdpr/export/:uid` → JSON con i dati personali della persona nel tenant: profilo (email,
ruolo, telefono, date, `anonymized_at`), check-in, diario, reperibilità (oncall), incidenti
assegnati e, in `altri_dati`, **tutte le categorie del catalogo unico** (`PII_EXPORT` in
`core/src/privacy.rs`): recapiti, regole di notifica, gruppi di allarme, assegnazioni di escalation,
profili di protezione, gruppi di persone, squadre, sedi visibili, dispositivi assegnati (storico),
turni e piani turno, assenze, consuntivi, ronde e punzonature, presenze di cantiere, qualifiche,
interventi assegnati, incidenti in cui è il lavoratore coinvolto (max 5000 righe per categoria).
La console scarica il file `gdpr-<email>.json`. Ogni export è tracciato in audit (`gdpr_export`).
AC-19 (audit 30/11/2026): il file comprende anche `ore_lavorate` (work_hours), `prenotazioni_mezzi`
(asset_bookings), `righe_pianificazione` (planning_run_items), `richieste_assistente_ai`
(ai_agent_pending), `posizioni_gps` (app personale della persona e badge/dispositivi solo negli
intervalli di `device_assignments`) e `azioni_registrate` (righe del registro con la persona come
autore). AI-11 (audit 30/11/2026): anche `report_ai` (ai_reports creati dalla persona, ora legati al
suo id `created_by_user`, mig 0185) e `uso_assistente_ai` (ai_usage: solo data, processo e lunghezza
delle richieste, mai il testo).

### Anonimizza (diritto all'oblio)
`POST /api/gdpr/anonymize/:uid`. Non elimina la riga utente (preserva l'integrità storica di
incidenti, consuntivi e punzonature, che restano legati a un identificativo pseudonimo). In una
sola transazione, sempre filtrata per tenant:
- **identità**: email → `anon-<8hex>@anonymized.invalid`, telefono e verifiche del telefono → NULL,
  password → token casuale (login impossibile), `anonymized_at` = ora; sessioni cancellate;
- **recapiti e accessi**: recapiti, regole di notifica, token dei calendari, inviti cancellati;
- **allarmi**: la persona è tolta da gruppi di allarme, assegnazioni ed eccezioni di escalation,
  passi di policy, profili di protezione, gruppi di persone, squadre, sedi visibili, ruoli
  personalizzati; i **turni di reperibilità futuri o in corso** sono cancellati (lo storico passato
  resta, pseudonimo). Non riceve più alcun avviso;
- **dispositivi**: badge e app liberati (il badge torna *in attesa*, nessun falso allarme di
  silenzio); le **posizioni dell'app personale** sono cancellate e l'etichetta non contiene più
  l'email;
- **tracce testuali**: email e telefono in chiaro sostituiti con `anonimizzato-<8hex>` nel registro
  attività (attore e dettaglio), nei log di consegna degli avvisi e nei comandi ai dispositivi; corpo
  delle voci di diario → `[rimosso: anonimizzato]`;
- **AI** (AI-11): nei report AI della persona l'autore diventa `anonimizzato-<8hex>` e la richiesta
  scritta da lei → `[rimosso: anonimizzato]` (il testo del report resta: analizza dati dell'azienda);
  le sue proposte dell'agente (`ai_agent_pending`, con email e testi negli argomenti) sono cancellate.

Una seconda richiesta sullo stesso utente risponde `409` (già anonimizzato).
e2e: `qa/gdpr-anonymize-full-e2e.sh`.

Protezioni: non puoi anonimizzare **te stesso** (400), né **l'ultimo** `tenant_admin`
attivo (400); se l'utente ha **incidenti aperti** assegnati → 409 (riassegnali/chiudili
prima). Tracciato in audit (`gdpr_anonymize`).

## Notifiche push dell'app (SL-13, decisione PO 30/11/2026)

Eccezione approvata alla regola self-contained, limitata al preavviso di immobilità «Stai bene?»
(e alla notifica di prova che il lavoratore lancia da sé) e, dal 05/12/2026 (decisione PO per M3),
all'avviso «Il tuo programma è cambiato» dell'app operaio (codice `programma`, senza altri dati):

- **A chi va**: al servizio push del browser del telefono (Google FCM, Apple, Mozilla, Microsoft),
  che la recapita al telefono. Si invia solo verso indirizzi https di questi servizi (controllo
  anti-SSRF, nessun redirect).
- **Cosa contiene**: un codice (`stai_bene` o `prova`) e i secondi che mancano all'allarme, cifrati
  end-to-end per quel telefono (RFC 8291, aes128gcm): il servizio push non li legge. Nessun nome,
  email, posizione, azienda o identificativo d'allarme. Il servizio push vede l'indirizzo
  dell'iscrizione, l'ora e la firma VAPID della piattaforma (chiave privata cifrata nel DB).
- **Cosa si conserva in YW**: `app.push_subscriptions` (azienda, persona, indirizzo dell'iscrizione
  e chiavi pubbliche del browser, esito dell'ultimo invio). Si cancella con la persona o l'azienda,
  quando il servizio push risponde che l'iscrizione non esiste più, o se la persona la revoca.
- **Base e controllo**: il lavoratore la attiva consentendo le notifiche nell'app (può revocarle dal
  browser); l'azienda può spegnerla con il parametro «Notifica push del «Stai bene?»» e, per i cambi
  di programma, con «Notifica sul telefono quando cambia il programma» (Parametri → Interventi). I due
  usi sono indipendenti: l'iscrizione del telefono è ammessa se è attivo il modulo di almeno uno dei due.

Opt-out dei recapiti (ES-11/ES-13): lo STOP o il 9 confermato li annulla solo la persona (START o
codice confermato nell'app); l'amministratore può solo chiedere la riverifica (registro attività
`contact_reverify_requested`), che non modifica dati di altre aziende.

## Librerie, mappe e ricerca indirizzi (UI-06, decisione PO 30/11/2026)

- **Librerie**: console, app del lavoratore e superadmin caricano tutte le librerie dal server
  YouWorkforce (`/vendor`, con controllo d'integrità SRI). Aprire una pagina non contatta nessun
  CDN: nessun terzo vede indirizzo IP, ora o pagina degli utenti.
- **Mappe e ricerca degli indirizzi**: predefinito **nessun servizio esterno**. Le mappe mostrano
  posizioni, aree e percorsi su sfondo neutro; «Trova sulla mappa dall'indirizzo» e «Mostra
  indirizzo» sono spenti; «Apri in mappa» non c'è (resta «Copia coordinate»). Nessuna posizione e
  nessun indirizzo escono dal browser.
- **Se il superadmin imposta un servizio** (Superadmin → Parametri → Mappe e indirizzi): è il
  **browser** dell'utente a contattarlo, mai il server YouWorkforce.
  - servizio delle mappe: riceve l'indirizzo IP del browser e le tessere richieste, cioè la zona
    guardata (che può coincidere con la posizione di un lavoratore in allarme);
  - ricerca degli indirizzi: riceve l'indirizzo cercato (sedi, cantieri) o le coordinate dell'ultima
    posizione di un dispositivo, solo quando l'operatore preme il pulsante;
  - «Apri in mappa»: la mappa esterna riceve le coordinate dell'allarme o del dispositivo solo
    quando l'operatore apre il link (nuova scheda, senza referrer).
  Il fornitore scelto va indicato come **destinatario** nell'informativa privacy dell'azienda (e,
  se tratta i dati per conto del titolare, nominato responsabile del trattamento). La politica di
  sicurezza della console (CSP) blocca qualsiasi altro server: un errore di configurazione non
  apre la strada ad altri destinatari. Ogni modifica è nel registro attività della piattaforma
  (`platform_setting_set`).
- **App del lavoratore, «Naviga» e percorso della giornata** (review D5, 01/12/2026): predefinito
  **nessun navigatore esterno**, nessun link verso Google Maps o altri; la scheda dell'intervento
  offre «Copia le coordinate del luogo». Se il superadmin imposta un navigatore (Parametri → Mappe
  e indirizzi → «Pulsante Naviga» e «Percorso della giornata»), solo quando il lavoratore tocca il
  pulsante il telefono apre quel servizio con la destinazione (coordinate della sede) o le tappe
  della giornata: il fornitore va indicato come destinatario nell'informativa. YouWorkforce non
  invia nulla da sé.
- **Chiavi d'accesso dei servizi**: gli indirizzi completi dei servizi (con un'eventuale chiave)
  arrivano solo a chi ha fatto l'accesso (`/api/map-services/config`); la rotta pubblica letta dal
  server della console dà solo le origini dei server per la CSP.

## Richieste e segnalazioni dal campo (M2, 04/12/2026)

Le richieste (Lavoro sul campo → Richieste) contengono nomi, descrizioni scritte a mano e, per le
segnalazioni dall'app dell'operaio, chi ha segnalato e da quale intervento e sede.

- **Chi le legge**: solo chi ha il permesso di pianificare (`plan`) o di vedere tutti gli interventi
  (`orders.view_all`), limitato alle proprie sedi; le richieste senza sede le vedono tutti questi
  lettori. Prima del 04/12/2026 qualunque utente dell'azienda, operai compresi, le leggeva via API.
- **Chi le crea in console**: solo chi ha `plan`. L'operaio segnala dall'intervento (sezione
  successiva) e vede solo le segnalazioni degli interventi su cui lavora e le proprie.
- **Foto delle segnalazioni** (`app.service_request_attachments`): nel database dell'azienda, come
  le foto degli interventi (nessun servizio esterno); solo immagini, tipo riconosciuto dai byte,
  massimo 10 MB. Le vede chi legge la richiesta, chi l'ha creata e chi vede l'intervento da cui
  nasce (i colleghi della squadra). Chi ha segnalato le aggiunge o le toglie solo finché la richiesta
  è «nuova»; poi solo chi pianifica. Si cancellano con la richiesta (CASCADE). Registro attività:
  `request_from_field`, `request_attachment_add`, `request_attachment_del`. Su una richiesta già
  diventata un intervento le foto non cambiano più per nessuno (sono state copiate nell'intervento);
  lo stato si ricontrolla con un blocco sulla riga, così una foto inviata durante la conversione non
  resta indietro.
- **Chi le modifica, cancella o converte** (revisione del 04/12/2026): solo chi ha `plan`, e solo per
  le richieste delle proprie sedi o senza sede, come per la lettura. Lo stato si imposta a mano solo
  a «nuova», «presa» o «chiusa» (vincolo nel database, mig 0203); una richiesta convertita non si
  modifica più, quindi non si converte due volte.
- **Anonimizzazione** di chi ha segnalato: le segnalazioni restano (sono dell'azienda) con lo
  pseudonimo al posto del nome in «richiedente», e la riga «Segnalato da … durante …» delle
  istruzioni degli interventi creati dalle sue segnalazioni prende lo pseudonimo.

## Cambi di programma (M3, 05/12/2026)

- **Cosa si registra** (`app.work_order_changes`, mig 0204, scritto da un trigger sugli interventi):
  intervento, quando, chi ha fatto il cambio (id della persona, vuoto per i lavori automatici),
  valori prima/dopo di orario, sede, attività, quantità, stato e persona o squadra assegnata, un'impronta
  (md5) delle istruzioni — non il testo — e gli id delle persone coinvolte prima e dopo.
- **Chi ha visto** (`app.work_order_change_seen`): persona, cambio, quando l'ha visto. Lo leggono solo
  chi pianifica (permesso `plan`) e chi vede tutti gli interventi (`orders.view_all`, nelle proprie sedi)
  in console («Cambi comunicati agli operai»); mai gli altri operai, neanche della stessa squadra
  (`/api/orders/:id/changes` risponde 403). È nell'export della persona (art. 15) come `cambi_visti`.
- **Isolamento**: la funzione dei destinatari `app.yw_order_rcpt` gira con i diritti di chi chiama
  (mig 0205): dal core vede solo le squadre dell'azienda della transazione.
- **Modifiche di sistema escluse**: l'anonimizzazione riscrive le istruzioni senza registrare un cambio.
- **Conservazione**: 90 giorni, o meno se la ritenzione privacy dell'azienda è più breve; si cancella
  anche con l'intervento, la persona (visto) o l'azienda.
- **Moduli**: con Interventi spento i cambi in attesa si scartano (né app né notifica).

## Azioni dal telefono (M4, 05/12/2026)

- **Cosa si registra** (`app.client_actions`, mig 0206): per azienda e persona, la chiave dell'azione
  mandata dall'app (`client_key`) e la risposta già data (es. `{"ok":true,"state":"in_corso"}` o l'id
  della foto), solo per le azioni riuscite. Serve a non applicare due volte un'azione rimandata dalla coda
  senza rete; nessun testo del rapporto, nessuna foto.
- **Isolamento**: RLS per azienda e riferimenti solo alla propria azienda (trigger `yw_same_tenant`).
- **Conservazione**: 7 giorni, poi cancellate azienda per azienda (circa ogni ora); si cancellano anche con
  la persona o l'azienda.
- **Ora del telefono**: arrivo, avvio, chiusura, firma, segnalazioni e foto possono portare l'ora del telefono
  (se plausibile: al più 2 minuti nel futuro e 24 ore indietro); il registro attività segna l'ora usata e se
  il server l'ha corretta (`time_corrected`).
- **Anonimizzazione**: le azioni dal telefono della persona si cancellano (`client_actions` in `PII_REMOVE`).

## Presenze sugli interventi di squadra (M4, 05/12/2026)

- **Cosa si registra** (`app.work_order_presence`, mig 0206): per intervento e persona, i tratti di presenza
  (entrata, uscita), chi li ha scritti l'ultima volta (`set_by`) e se sono stati corretti da chi guida o dal
  pianificatore (`corrected`). Sono dati personali (orari di lavoro) e diventano le ore della persona nel
  registro `app.work_hours`.
- **Chi le vede e le cambia**: la propria presenza solo sugli interventi della propria squadra; le presenze
  degli altri le vedono la squadra e chi vede l'intervento in console (pianificatore, sedi permesse); le cambiano
  solo chi guida la squadra (fino alla fine del giorno di chiusura) e il pianificatore. Ogni correzione per un altro
  va nel registro attività (`presence_correct`) con prima e dopo; segnare la propria presenza lascia
  `presence_in` / `presence_out`.
- **Isolamento**: RLS per azienda e riferimenti solo alla propria azienda (trigger `yw_same_tenant`); le query
  sul pool privilegiato filtrano `tenant_id`.
- **Export della persona (art. 15)**: `presenze` in `altri_dati` (`PII_EXPORT`), oltre alle `ore_lavorate`.
- **Anonimizzazione**: le presenze **restano**, legate allo pseudonimo, come le ore (servono a ore e fatture
  dell'azienda); nessuna cancellazione. La persona esce dalle squadre (`user_group_members` in `PII_REMOVE`).
- **Conservazione**: quella degli interventi (si cancellano con l'intervento, FK CASCADE), con la persona o
  con l'azienda.

## Ritenzione dati

`GET /api/gdpr/retention` → `{enabled, days, audit_min_days, note}`. Dal 29/11/2026 la
conservazione è **per azienda** e si imposta da Console → Parametri → Privacy
(`privacy.retention_days`, mig 0174; 0 = disattivata, predefinito; altrimenti 30–3650 giorni).
Il worker `purge_retention` lavora azienda per azienda (ogni cancellazione filtrata per
`tenant_id`) ed elimina in modo conservativo, oltre N giorni: incidenti **chiusi** (+ relativa
timeline) ed eventi non referenziati; il registro attività oltre **max(N, 365)** giorni, così la
traccia di chi ha fatto cosa (anche di chi ha cambiato la conservazione) resta almeno un anno.
La variabile `YW_RETENTION_DAYS` non è più letta.
AI-11 (audit 30/11/2026): oltre N giorni si cancellano anche i **report AI** (`ai_reports`), le
proposte dell'agente (`ai_agent_pending`) e il registro dei consumi AI (`ai_usage`). Indipendentemente
dalla conservazione, il worker (`ai_housekeeping`, circa ogni ora) cancella le proposte già usate o
scadute (validità massima 24 ore) e i consumi AI oltre 400 giorni.

**Aziende eliminate (AC-23, decisione PO 30/11/2026, mig 0190).** `app.audit_log` non ha FK verso
`app.tenants` (il vecchio commento di `delete_tenant` diceva il contrario): eliminando un'azienda le
sue righe restavano per sempre e la conservazione, che scorre solo le aziende esistenti, non le
raggiungeva. Ora `delete_tenant` segna la data di eliminazione in `app.audit_chain.tenant_deleted_at`
(orologio di dominio) e risponde `audit_kept_days`. La conservazione automatica
(`privacy::purge_deleted_tenants_audit`, dentro `purge_retention`, circa ogni 30 minuti) cancella
tutto il registro delle aziende eliminate da più di `privacy.registro_azienda_eliminata_giorni`
(parametro della **piattaforma**, 30–3650, predefinito 365), lasciando solo la riga di stato della
catena (impronte, nessun dato personale) e una riga `audit_deleted_tenant_purged` nel registro della
piattaforma. Un'azienda sparita senza passare da «Elimina» viene datata quando la conservazione se ne
accorge. Le aziende eliminate prima della mig 0190 sono datate dall'evento `delete_tenant` o, in
mancanza, dall'ultima riga del loro registro. Superadmin: `POST
/api/superadmin/audit-retention/deleted-tenants` applica subito la regola.

## Registro attività (audit log)

`GET /api/audit-log` (tenant-scoped, capability `audit.view`). Parametri query opzionali:
- `action` — filtro esatto sull'azione;
- `actor` — sottostringa (ILIKE) sull'attore (es. email);
- `q` — ricerca testo libero su attore + azione + dettaglio (`detail::text` ILIKE);
- `since` / `until` — intervallo di date ISO sul campo `at`;
- `limit` — 1..500, default 100; `offset` — paginazione (≥0).

Risposta: `{rows:[{id,at,actor,action,detail}], actions:[...], count, total, limit, offset}`
ordinata per data discendente. `total` è il numero di righe che soddisfano il filtro (per la
paginazione); `actions` è l'elenco distinto per popolare il filtro a tendina.

**Export CSV**: `GET /api/audit-log/export` applica gli stessi filtri (senza paginazione, max
50000 righe) e restituisce un CSV (RFC4180) con colonne `quando,attore,azione,dettaglio`;
l'export stesso è tracciato (`audit_export`).

La tabella
**Sola aggiunta (AC-06, mig 0184).** Un trigger rifiuta UPDATE e DELETE su `app.audit_log`
(errore `YW_AUDIT_APPEND_ONLY`); il ruolo applicativo non ha questi permessi. Le due eccezioni
previste dichiarano `app.audit_maintenance=on` nella propria transazione: l'anonimizzazione GDPR
(che sostituisce SOLO valori esatti: l'autore uguale all'email, la parte «come <email>»
dell'impersonazione e le stringhe JSON uguali, con `app.yw_jsonb_replace_exact`; prima un
`replace()` sul testo riscriveva anche «anna.mario@…» anonimizzando «mario@…») e la conservazione
oltre il limite.

**Catena di impronte (AC-06, decisione PO 30/11/2026, mig 0190).** Ogni riga entra, con il trigger
`BEFORE INSERT yw_audit_chain_ins` (qualunque punto del codice la scriva), nella catena della sua
azienda (`chain` = id dell'azienda) o della piattaforma (`platform`): `chain_seq` (sequenza senza
buchi), `prev_hash`, `row_hash = sha256(v1 | catena | seq | azienda | orario UTC µs | actor_fp |
action | detail_fp | prev_hash)` con campi a lunghezza dichiarata. `actor_fp`/`detail_fp` sono autore e
dettaglio **pseudonimizzati**: ogni email e ogni numero di 8–15 cifre (telefoni) è sostituito da
`fp:` + 96 bit di `sha256(k ‖ sha256(k ‖ valore))`, con la chiave `k` generata dalla migrazione in
`app.audit_chain_key`. La chiave non è leggibile dal ruolo applicativo `app_rt`, ma **lo è dal
proprietario del database**, cioè dal ruolo con cui il core si collega con `owner_pool` (migrazioni,
verifica, conservazione, anonimizzazione e gran parte delle query): vedi i limiti dichiarati sotto. La catena
non contiene quindi email in chiaro e l'anonimizzazione, che riscrive solo `actor`/`detail`, non la
tocca. Il trigger di sola aggiunta della mig 0184 resta: in manutenzione (anonimizzazione,
conservazione) si possono cambiare solo `actor` e `detail`, mai le colonne della catena
(`YW_AUDIT_CHAIN`). La conservazione cancella solo un **prefisso** della catena
(`yw_audit_prune`) e ne registra l'ancora (`pruned_seq`/`pruned_hash`).

*Verifica* — `app.yw_audit_verify(chain|NULL)`: ricalcola ogni riga (sequenza, impronta precedente,
impronta della riga), confronta la testa con `app.audit_chain` e controlla che `actor`/`detail` in
chiaro diano ancora le stesse impronte. Revisione D4 (mig 0191): una differenza è «riga anonimizzata»
solo se è **esattamente** la sostituzione fatta dall'anonimizzazione GDPR. La riga `gdpr_anonymize`
(dentro la catena, quindi immutabile) porta in `detail.fp` le impronte con chiave della vecchia email
e del vecchio telefono (mai il valore in chiaro); la verifica porta su entrambi i lati ogni impronta
registrata e la sua etichetta `anonimizzato-…` alla stessa forma e richiede che coincidano. Qualsiasi
altra differenza, anche in una riga che contiene un'etichetta, è «riga cambiata». Per le
anonimizzazioni fatte prima della regola la mig 0191 ha ricavato le impronte dalle righe con una sola
etichetta e le ha registrate in una riga `gdpr_anonymize_fp` della stessa catena.
Superadmin: `GET /api/superadmin/audit-chain/verify[?chain=<id azienda>|platform]` (Sistema →
Integrità del registro attività; ogni verifica è registrata come `audit_chain_verify`). In QA:
`qa/audit-chain-check.sh` (ultimo passo di `qa/run-all.sh`) fallisce se una catena non è integra.

*Genesi e righe già presenti* — ogni catena parte da `genesis = sha256('YW-AUDIT-GENESIS-v1|' ||
catena)`. Le righe esistenti alla mig 0190 sono state incatenate dalla migrazione in ordine (orario,
id) sul contenuto di quel momento (anonimizzazioni già fatte comprese); `backfill_seq`/`backfill_at`
dicono fin dove: la catena prova l'integrità **da quel momento in poi**, non che le righe precedenti
non fossero state cambiate prima. Limiti dichiarati: il proprietario del database può disattivare
i trigger e ricalcolare la catena (la protezione da lui richiederebbe un'ancora esterna, opzione B
non scelta); il core stesso si collega come proprietario (`owner_pool`, `YW_DB_OWNER`), quindi chi
prende il controllo del core o di una sua query (per esempio con una SQL injection) può leggere la
chiave della pseudonimizzazione, ricalcolare la catena e **reidentificare** le impronte `fp:` di
una persona anonimizzata provando email o telefoni candidati. La pseudonimizzazione protegge quindi
da chi legge il registro (export, copie, ruolo `app_rt`, lettori del registro), non da chi controlla
il proprietario del database; per toglierla anche a lui la chiave andrebbe tenuta fuori dal DB (per
esempio nell'archivio dei segreti, passata al trigger solo per la transazione), evoluzione non
ancora fatta; `prev_hash` della testa va confrontato nel tempo (per esempio annotando la testa
restituita dalla verifica).

`app.audit_log` (colonne `tenant_id, actor, action, detail jsonb, at`) è scritta in tutta
l'applicazione (login/impersonate, set modulo/connettore, config tool, operazioni GDPR,
ecc.); questa è la **prima** interfaccia di lettura.

**Accessi** (audit 30/11/2026, AC-05; prima non erano registrati, nonostante questo documento):
`login_ok`, `login_fallito` (motivo: password errata, utente inesistente), `login_bloccato` (troppi
tentativi) e `login_rifiutato` (azienda sospesa) per le aziende; `superadmin_login_ok|fallito|bloccato`
(motivo anche «codice MFA non valido», «account disattivato») con `tenant_id` vuoto. Il dettaglio
porta indirizzo IP, browser e tipo di client (console o app). **Impersonazione** (AC-03): le azioni
fatte dal superadmin mentre impersona un'azienda hanno come autore «superadmin:<email> come
<amministratore>» (prima comparivano a nome dell'amministratore dell'azienda).

## Permessi

Export/anonimizza/retention richiedono la capability **`gdpr.manage`**; il viewer audit
richiede **`audit.view`** (split di `admin`, Tappa 2). Di default le ha solo `tenant_admin`
(via `admin` super), ma ora sono **delegabili** a un ruolo custom o via override per-tenant
(es. un DPO con solo `gdpr.manage`+`audit.view`). Vedi `capability-layer.md`.

## Prove

`qa/gdpr-audit-e2e.sh` — **26/26**: audit-log admin 200 (rows+actions) e non-admin 403;
retention admin 200 / non-admin 403; export profilo e non-admin 403; anonymize self→400,
esecuzione→200, PII rimossa, login bloccato; audit filtrabile per azione/attore; paginazione
(total+offset), ricerca testo libero `q`, filtro date, export CSV (header+content-type) e
export non-admin→403; **elenco GDPR utenti admin 200 (rows+total+roles) e non-admin 403, filtri
status/role, paginazione, export CSV utenti (header+content-type) e non-admin→403, traccia audit
`gdpr_users_export`**. In CORE di `qa/run-all.sh`.
