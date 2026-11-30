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

Unica eccezione approvata alla regola self-contained, limitata al preavviso di immobilità «Stai
bene?» (e alla notifica di prova che il lavoratore lancia da sé):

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
  browser); l'azienda può spegnerla con il parametro «Notifica push del «Stai bene?»».

Opt-out dei recapiti (ES-11/ES-13): lo STOP o il 9 confermato li annulla solo la persona (START o
codice confermato nell'app); l'amministratore può solo chiedere la riverifica (registro attività
`contact_reverify_requested`), che non modifica dati di altre aziende.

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
oltre il limite. La prova crittografica (catena di hash o export firmato WORM) è un dubbio PO.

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
