# YouWorkforce — Manuale tecnico di configurazione e rilascio

Per chi **installa la piattaforma, configura le aziende clienti (tenant) e le consegna**, e per chi
prende in carico il progetto. Questo manuale dice **cosa fare e in che ordine**. Le schermate sono
descritte nel [manuale utente](manuale-utente.md), i dettagli di ogni area nei documenti elencati in
[§9](#cap9).

Aggiornato al 26/11/2026.

## Come usarlo

| Devi… | Vai a |
|---|---|
| capire il prodotto in poco tempo | [1. Il prodotto in breve](#cap1) |
| installare o aggiornare un ambiente | [2. Ambienti](#cap2) |
| **rilasciare un'azienda cliente** | [3. Procedura di rilascio](#cap3), poi [4](#cap4)–[7](#cap7) |
| configurare un'area (sicurezza, campo, integrazioni, IoT, AI) | [4. Configurazione per area](#cap4) |
| risolvere un problema | [8. Gestione e problemi](#cap8) |
| prendere in carico lo sviluppo | [10. Passaggio di consegne per sviluppatori](#cap10) |

---

<a id="cap1"></a>
## 1. Il prodotto in breve

YouWorkforce (YW) ha due grandi aree:

- **Sicurezza del lavoratore:** allarmi da badge GPS, app e sensori, centrale allarmi, escalation
  verso i reperibili finché qualcuno prende in carico;
- **Lavoro sul campo:** interventi, pianificazione, squadre, mezzi, ronde, turni, ore, consuntivi.

Ogni azienda cliente è un **tenant**, con dati separati. Ogni tenant ha i **moduli** che ha
comprato.

### Componenti

| Componente | Tecnologia | Porta | Ruolo |
|---|---|---|---|
| Core | Rust (Axum, SQLx) | 8080 (`YW_BIND`) | API, motori nativi (escalation, dispositivi, IoT, meteo, pianificazione), migrazioni all'avvio |
| Console | Go | 8081 | serve console, superadmin e app dell'operaio; inoltra `/api` al core |
| Database | PostgreSQL 18 | 5432 | dati di tutti i tenant, isolati con Row Level Security |
| Badge Teltonika | TCP nativo | 5028 TLS (`YW_TELTONIKA_TLS_PORT`, certificato `YW_TELTONIKA_TLS_CERT`/`_KEY`); 5027 in chiaro (`YW_TELTONIKA_PORT`) finché il parametro `teltonika.chiaro_attivo` è 1 | ricezione diretta dai badge GPS |
| Sensori IoT | MQTT | 8883 TLS (1883 in chiaro solo se acceso: parametro `mqtt.chiaro_attivo`) | telemetria |

### Indirizzi

| Pagina | Indirizzo |
|---|---|
| Console dell'azienda | `https://<slug>.<dominio>/app.html` |
| App dell'operaio (PWA) | `https://<slug>.<dominio>/worker/` |
| Superadmin | `https://<host di controllo>/superadmin.html` |

Il **dominio** dice al sistema di quale azienda si tratta: lo slug scelto alla creazione diventa
l'indirizzo.

### Moduli

I servizi di nucleo sono sempre attivi: utenti, gruppi, sedi, permessi, privacy, dashboard,
inventario dispositivi.

| Area | Codice | Nome | Richiede |
|---|---|---|---|
| Sicurezza | `loneworker` | Lone Worker e centrale allarmi | — |
| | `gps` | Localizzazione GPS e badge | — |
| | `prevenzione` | Prevenzione e checklist — **non disponibile in questa release**: non si vende e non si attiva | — |
| Campo | `interventi` | Interventi | — |
| | `cantieri` | Cantieri | — |
| | `giri` | Ronde e vigilanza | — |
| | `workforce` | Forza lavoro e turni | — |
| | `consuntivi` | Ore, spese e consuntivi | — |
| | `qualifiche` | Qualifiche e scadenze | — |
| | `mezzi` | Mezzi e attrezzature | `interventi` |
| | `meteo` | Meteo operativo | `interventi` |
| | `analisi` | Analisi e stime | `interventi` |
| | `pianificazione` | Pianificazione automatica | `interventi` |
| IoT | `iot` | Dispositivi e IoT industriale | — |
| Trasversale | `assistant` | Assistente YouWorker.ai e diario vocale | — |

Un modulo che ne richiede un altro non si attiva senza: il superadmin lo segnala. I **pacchetti**
(Sicurezza lavoratore, Lavoro sul campo, IoT, Completo e quelli personalizzati) attivano più moduli
in un colpo solo.

### Ruoli dentro un'azienda

`tenant_admin` (amministratore), `responsabile`, `pianificatore`, `operatore` (centrale),
`reperibile`, `lavoratore`, `auditor`.

Ogni ruolo è un insieme di **permessi** (capability). Si possono creare **ruoli personalizzati** e
dare permessi ai gruppi: vedi [capability-layer.md](capability-layer.md) e
[custom-roles.md](custom-roles.md).

### Connessioni esterne

YW è autonomo. Le uniche connessioni verso l'esterno, tutte facoltative e configurate da noi:

| Connessione | Per cosa | Dove si configura |
|---|---|---|
| Twilio, Slack, relay email | consegna di SMS, chiamate, messaggi degli allarmi | Superadmin → Sistema → Canali di consegna |
| Fornitore AI (youworker.ai o altri) | assistente, agente, dettatura | Superadmin → tenant → Connessione AI |
| MET Norway | previsioni meteo, se il tenant sceglie questa fonte | Console del tenant → Meteo → Fonte delle previsioni |
| Autentika (YouCo) | login con l'account YouCo, in prova accanto alla password | Superadmin → tenant → Login con Autentika |
| Servizio delle mappe, ricerca indirizzi, «Apri in mappa» (UI-06) | sfondo delle mappe, «Trova sulla mappa dall'indirizzo», «Mostra indirizzo», link a una mappa esterna, chiesti dal **browser** degli utenti | Superadmin → Parametri → Mappe e indirizzi (predefinito: **nessuno**) |

Le librerie della console, dell'app e del superadmin (Leaflet e plugin, FullCalendar, jsPDF,
pdf.js col suo worker, jsQR, ZXing, SheetJS) sono servite dal server della console da
`console/static/vendor/<libreria>/<versione>/`, mai da un CDN. Ogni file è stato scaricato una
volta, alla stessa versione usata prima, e verificato con l'hash SRI già presente nelle pagine
(worker di pdf.js e immagini di Leaflet con l'hash pubblicato dal CDN): elenco con origine, licenza
e sha384 in `console/static/vendor/SOURCES.txt`. Le pagine li caricano con `integrity=`;
`qa/sri-check.sh` (CI) ricalcola gli hash dei file serviti e fallisce se una pagina carica qualcosa
da un altro server o se nel codice ricompare un CDN o un servizio di mappe cablato. Per aggiornare
una libreria: nuova cartella di versione, nuovo `integrity` nelle pagine, riga in SOURCES.txt.
`.gitattributes` esclude `vendor/` dalla conversione dei fine riga (altrimenti l'hash cambierebbe).

### Regole che non si discutono

- **Gli allarmi salva-vita non si perdono e non escono dal loro tenant.** Le sospensioni, la
  manutenzione e le licenze non bloccano mai SOS e uomo a terra.
- **Nessun dato di un'azienda è visibile a un'altra**, nemmeno per errore di configurazione: il
  database rifiuta i riferimenti tra aziende diverse.
- **Mai dati dimostrativi o orologio di prova in produzione:** `YW_SEED_DEMO`, `TEST_CLOCK`.

---

<a id="cap2"></a>
## 2. Ambienti

### Avvio

- **Locale (prove, demo):** `docker compose up -d --build`. Console su `:8081`, core su `:8080`.
  Crea anche le aziende demo `acme` e `globex`. Lo sviluppo senza Docker è descritto nel
  [README](../README.md).
- **Staging e produzione:** stessi componenti dietro HTTPS. Il core esegue da solo le migrazioni
  all'avvio: un aggiornamento è «nuova versione → riavvio».

### Checklist di un nuovo ambiente di produzione

Da fare una volta per server, prima di creare aziende.

- [ ] **HTTPS** davanti a console e core, con `X-Forwarded-Proto: https` dal proxy (attiva HSTS;
  i cookie di accesso sono `Secure` per impostazione predefinita, eccetto le prove in HTTP su
  localhost o su un indirizzo IP; **Parametri → Rete → Cookie di accesso solo su connessione
  cifrata** deve restare acceso); indirizzi del proxy in
  superadmin → **Parametri → Rete → Proxy fidati** (la variabile `YW_TRUSTED_PROXIES` vale solo
  finché il parametro non è impostato).
- [ ] **Dominio:** `YW_BASE_DOMAIN` (le aziende saranno `slug.<dominio>`, serve un DNS jolly
  `*.<dominio>`) e `YW_CONTROL_HOST` (host del superadmin).
- [ ] **Database:** `YW_DB_OWNER` (proprietario, per le migrazioni) e `YW_DB_RT` (ruolo
  applicativo `app_rt`). La prima migrazione crea `app_rt` con una password di sviluppo: in
  produzione **cambiala subito** (`ALTER ROLE app_rt PASSWORD '…'`) e aggiorna `YW_DB_RT`.
- [ ] **Primo superadmin:** `YW_SUPERADMIN_EMAIL` e `YW_SUPERADMIN_PASS` al primo avvio, poi toglile.
  Al primo accesso si attiva la **verifica in due passaggi**, obbligatoria (vedi
  [MFA dei superadmin](#mfa-superadmin)).
- [ ] **Cifratura dei segreti** (Superadmin → Sistema → Cifratura dei segreti): imposta la
  **passphrase di recupero** (almeno 12 caratteri) e conservala fuori dal server. Senza, dopo un
  ripristino su un altro server le chiavi AI e i canali di consegna vanno reinseriti.
- [ ] **Canali di consegna** (Sistema → Canali): Twilio con numero mittente in formato
  internazionale, eventualmente Slack ed email. Finché mancano, la consegna è **simulata** e la
  Centrale lo segnala in rosso.
- [ ] **Monitoraggio** (Sistema → Configurazione monitoring): soglie e destinatari email/SMS degli
  alert di sistema; `YW_METRICS_TOKEN` per l'endpoint delle metriche.
- [ ] **Porte:**
  - badge Teltonika sulla porta cifrata 5028 (certificato in `YW_TELTONIKA_TLS_CERT`/`YW_TELTONIKA_TLS_KEY`); passati tutti i badge, spegnere la 5027 in chiaro da Superadmin → Parametri → Dispositivi (SG-1). Finché resta accesa: solo da reti fidate (VPN, allowlist);
  - MQTT su TLS (`YW_MQTT_TLS_CERT`, `YW_MQTT_TLS_KEY`); la porta in chiaro 1883 è spenta di base (GP-20): lasciare il parametro della piattaforma «Porta MQTT in chiaro» a 0 e non impostare `YW_MQTT_PLAIN=on`.
- [ ] **Parametri della piattaforma** (Superadmin → Parametri): indirizzo pubblico (link in SMS,
  email e inviti), dominio delle email di allarme, contatto per MET Norway (lo chiedono i termini del
  servizio).
- [ ] **Conservazione dei dati:** per ogni azienda, Console → Parametri → Privacy, secondo il
  contratto (0 = senza limite).
- [ ] **Durata dell'accesso:** per ogni azienda, Console → Parametri → Accesso: console pari alla
  durata del turno della centrale (predefinito 12 ore), app del lavoratore secondo la politica di
  sicurezza del cliente (predefinito 30 giorni senza utilizzo; l'app in uso non scade mai a metà
  turno).
- [ ] **Intestazioni di sicurezza** (lotto AC del 30/11/2026, nessuna configurazione): la console
  manda CSP (`frame-ancestors 'none'`; script, stili, font e worker solo dalla console stessa,
  librerie con integrity SRI; `img-src`/`connect-src` verso terzi solo per i server di mappe e
  indirizzi impostati in Superadmin → Parametri → Mappe e indirizzi, letti dal core su
  `GET /api/map-services` all'avvio e ogni 10 s; predefinito nessuno. Quella rotta è pubblica ma
  dà solo le origini `https://server[:porta]`; gli indirizzi completi, con un'eventuale chiave,
  sono su `GET /api/map-services/config`, solo con sessione),
  `X-Frame-Options: DENY`, `nosniff`, Referrer-Policy (`no-referrer` sulla pagina d'invito) e HSTS
  in HTTPS; il core le stesse sulle API. Timeout della console: 10 s sulle intestazioni, 120 s
  sulle connessioni inattive (lo stream in tempo reale non ha limite). Se un proxy davanti aggiunge
  le proprie intestazioni, non deve permettere l'incorniciamento.
- [ ] **Assenti:** `YW_SEED_DEMO` e `TEST_CLOCK` non devono esserci.
- [ ] **Backup notturno** con `scripts/yw-backup.sh` (cron o Utilità di pianificazione):
  - crea la chiave in Superadmin › Sistema › «Sigillo privacy e sicurezza» e mettila nello script
    (`YW_BACKUP_REPORT_KEY`): lo script manda l'esito al core e senza un backup riuscito nelle ultime
    `backup.ore_massime` ore (26) il sigillo si spegne;
  - copia del backup fuori dal server, cifrata, con almeno un ripristino di prova;
  - la passphrase di recupero, insieme al backup ma in un posto diverso.
- [ ] **Collaudo della versione:** installa accanto all'eseguibile il `compliance-gate.json` prodotto
  dalla CI per lo stesso commit (o eseguire `bash qa/compliance-gate.sh`). Senza, il controllo «Prove
  della versione superate» resta rosso. Dettagli in [sigillo-privacy-sicurezza.md](sigillo-privacy-sicurezza.md).
- [ ] **Regole del sigillo:** in Superadmin › Sistema › «Sigillo privacy e sicurezza» › «Regole del sigillo»
  verifica che tutti i controlli siano «richiesto» (predefinito). Un controllo non richiesto non toglie il
  sigillo ma resta scritto come «non superato, non richiesto» ovunque; ogni cambio va nel registro della
  piattaforma. Conservazione massima ammessa e conservazione proposta alle aziende nuove (1825 giorni) sono
  in Superadmin › Parametri.

L'elenco completo delle variabili è nell'[appendice tecnica del manuale utente](manuale-utente.md#appendice).

---

<a id="cap3"></a>
## 3. Procedura di rilascio di un'azienda cliente

Otto fasi. Ogni fase ha una checklist: si passa alla successiva quando la precedente è spuntata.

```
F0 Raccolta → F1 Creazione → F2 Accessi → F3 Base → F4 Aree → F5 App operaio → F6 Collaudo → F7 Consegna
```

### F0 — Raccolta delle informazioni dal cliente

Prima di toccare il sistema, chiedere al cliente:

| Cosa | Perché | Esempio |
|---|---|---|
| Ragione sociale, nome breve per l'indirizzo | nome e slug | Idealverde → `idealverde` |
| Moduli / pacchetto acquistato | cosa attivare | Lavoro sul campo + Mezzi + Meteo + Pianificazione |
| Numero di utenti, app e dispositivi IoT | licenze | 66 giardinieri, 0 badge |
| Amministratore del cliente (nome, email) | invito | admin@cliente.it |
| Come entrano le persone | password o Autentika | Google aziendale → Autentika |
| Sedi operative e depositi, con indirizzo | sedi, punto di partenza delle squadre | «Sede operativa e deposito» |
| Elenco persone con ruolo, telefono e squadra | utenti, gruppi, escalation | file Excel/CSV |
| Clienti, sedi dei clienti, contratti con SLA | anagrafiche, SLA degli extra | estratto del gestionale |
| Tipi di lavoro, con durata, persone, patentini e mezzi | tipi di attività | taglio erba: 40 min + 0,05 min/m² |
| Mezzi e attrezzature, con scadenze | anagrafica mezzi | furgoni, piattaforme, revisioni |
| Patentini e qualifiche delle persone, con scadenza | qualifiche | PLE, motosega, fitosanitari |
| Gestionale (ERP) e software turni | integrazioni | chiave e CSV |
| Per la sicurezza: dispositivi (IMEI), reperibili, orari di copertura | dispositivi ed escalation | badge Teltonika GH-5200 |
| Logo e colori | identità visiva | PNG fino a 512 KB |

### F1 — Creazione dell'azienda (superadmin)

Superadmin → **Tenant** → **+ Nuovo tenant**.

- [ ] Nome e **slug**: lettere minuscole, cifre e trattino. Non cambia più: è l'indirizzo.
- [ ] **Pacchetto** o moduli. Quelli richiesti dagli altri si attivano da soli.
- [ ] **Licenze** app e IoT (vuoto = illimitato). Sono indicative: oltre il limite si vede l'uso in
  rosso, nulla si blocca.
- [ ] **Amministratore:** **invito monouso**, consigliato (link valido 7 giorni salvo diversa impostazione in Parametri, da consegnare al
  cliente). La password diretta va bene solo per prove.
- [ ] Nel dettaglio dell'azienda:
  - **Identità visiva** (logo, colori);
  - **Visibilità mappe**;
  - **Strumenti per modulo** se servono.
- [ ] Se l'azienda usa l'AI: **Connessione AI** e **Verifica**.

### F2 — Accessi

- **Con password:** l'amministratore attiva l'account dall'invito, poi crea gli altri utenti (con
  invito o password iniziale).
- **Con Autentika** (in prova, i due accessi convivono). Procedura completa in
  [autentika-integrazione.md](autentika-integrazione.md):
  1. in Autentika, nel tenant del cliente, un client *web* con indirizzo di ritorno
     `https://<slug>.<dominio>/api/auth/oidc/callback` (identico, https) e scope
     `openid profile email groups`;
  2. Superadmin → tenant → **Login con Autentika**: issuer, client, segreto, indirizzo di ritorno,
     ruolo predefinito, corrispondenza dei ruoli;
  3. **Verifica collegamento**: tutti i controlli devono essere verdi. Poi **Attivo**;
  4. al primo accesso l'utente si collega a quello esistente con la stessa email verificata,
     oppure viene creato.

- [ ] L'amministratore del cliente è entrato.
- [ ] Se c'è Autentika, la verifica è verde e un utente di prova è entrato con il bottone.

### F3 — Configurazione di base (amministratore dell'azienda)

Nella console dell'azienda la voce **Configurazione** mostra la **configurazione guidata**: la lista
di cosa manca, calcolata dai moduli attivi ([configurazione-guidata.md](configurazione-guidata.md)).

- [ ] **Fuso orario** dell'azienda (pagina Sedi → «fuso orario»).
- [ ] **Sedi**: indirizzo **con posizione** (serve per mappe, spostamenti e meteo) e, dove serve,
  orari in cui si può lavorare e note di accesso.
- [ ] **Utenti** con ruolo e telefono (Persone e permessi). Gli utenti si inseriscono uno per uno o
  con l'invito; da CSV si importano solo clienti, sedi, commesse e interventi.
- [ ] **Gruppi**: le **squadre** sono gruppi di tipo «squadra» (servono a pianificazione e app
  dell'operaio); poi gruppi di allarme e reparti.
- [ ] **Permessi:** ruoli personalizzati solo se i ruoli standard non bastano.
- [ ] **Sedi consentite** per chi deve vedere solo alcune sedi.

### F4 — Configurazione per area

Vedi [§4](#cap4): fare solo le parti dei moduli attivi.

### F5 — App dell'operaio

Vedi [§5](#cap5).

### F6 — Collaudo prima della consegna

Vedi [§6](#cap6). **Non si consegna senza collaudo.**

### F7 — Consegna

Vedi [§7](#cap7).

---

<a id="cap4"></a>
## 4. Configurazione per area

<a id="cap4-sicurezza"></a>
### 4.1 Sicurezza del lavoratore (`loneworker`, `gps`)

Ordine consigliato. Dettagli in [escalation-manuale.md](escalation-manuale.md) e
[dispositivi-gps.md](dispositivi-gps.md).

1. **Persone e recapiti:** a ogni persona va dato **nome e cognome** (è quello che leggono SMS,
   chiamate e Centrale) e ai reperibili il telefono **verificato** (codice via SMS). Chi non ha il
   telefono verificato non riceve SMS né chiamate.
2. **Gruppi di allarme** e **gruppo on-call predefinito**: senza, un allarme critico non va a
   nessuno.
3. **Instradamento** (routing) degli allarmi per sede o tipo, e **rete di ultima istanza**: chi
   avvisare quando nessun reperibile prende in carico. Se resta vuota il sistema avvisa
   amministratori e operatori di centrale, ma **non si consegna un'azienda con la rete vuota**: va
   decisa con il cliente (portineria, responsabile sicurezza, istituto di vigilanza).
4. **Profili di protezione e trigger:** silenzio del dispositivo, immobilità, check-in, aree. Se
   devono valere «solo durante il turno» serve `workforce`.
5. **Dispositivi:**
   - badge Teltonika: IMEI registrato in YW; sul badge server `<host>` e porta `5027`;
     poi **Collegamento → verifica ora** e **Metti in servizio**;
   - app: basta l'utente;
   - un IMEI registrato in due aziende viene rifiutato: Superadmin → Sistema → Dispositivi
     rifiutati.
6. **Consegna reale:** i canali del server devono essere configurati (§2). La Centrale non deve
   mostrare l'avviso rosso «consegna simulata».

<a id="cap4-campo"></a>
### 4.2 Lavoro sul campo

Ordine consigliato, perché ogni passo usa i precedenti. Dettagli in
[lavoro-campo-fase1.md](lavoro-campo-fase1.md) e nei documenti indicati.

1. **Clienti** e loro **sedi** (con posizione, orari, accesso).
2. **Contratti** con **SLA in ore**: serve a misurare gli extra gestiti in tempo.
3. **Listino** (manodopera, materiali, trasferte), se ci sono consuntivi.
4. **Qualifiche** (`qualifiche`) e la loro assegnazione alle persone, **con scadenza**.
5. **Mezzi** (`mezzi`): tipo (es. «furgone», «piattaforma»), stato, qualifica richiesta per l'uso,
   **scadenze** (revisione, tagliando).
6. **Tipi di attività**:
   - unità di misura, durata base e minuti per unità, persone necessarie;
   - patentini e mezzi richiesti;
   - con `meteo`, i **limiti meteo** (pioggia, vento, temperature, ore asciutte dopo).
7. **Piani di manutenzione** (ricorrenze a contratto): generano da soli gli interventi.
8. **Meteo** (`meteo`), pagina Meteo ([meteo-operativo.md](meteo-operativo.md)):
   - **zone** con posizione (es. Milano Nord, Monza); ogni sede usa la zona più vicina o quella
     fissata;
   - **fonte delle previsioni**: **MET Norway** (YW scarica da solo, gratuito) oppure **sistema
     collegato** (Youco con una chiave);
   - controllare che ogni zona sia «aggiornata» e senza errori.
9. **Pianificazione automatica** (`pianificazione`), Pianificazione → Automatica → Impostazioni
   ([pianificazione-automatica.md](pianificazione-automatica.md)):
   - **deposito** (generale o per squadra), orario e giorni di lavoro, straordinario ammesso;
   - velocità media, fattore di percorso, minuti di sistemazione;
   - meteo da evitare o ignorare.

   Senza deposito non si stimano gli spostamenti.
10. **Pilota** (facoltativo, consigliato per i clienti nuovi): due squadre per quattro settimane,
    con le ore di pianificazione di oggi dichiarate dal cliente.
11. **Analisi** (`analisi`): non si configura. Servono interventi chiusi con il tempo reale; con
    lo storico importato si vede subito.

<a id="cap4-integrazioni"></a>
### 4.3 Integrazioni (gestionale, software turni, Youco)

Dettagli in [integrazioni.md](integrazioni.md).

- [ ] **Chiave di integrazione** per ogni sistema esterno (Configurazione → Integrazioni):
  - solo i permessi che servono, con scadenza;
  - la chiave si vede **una volta sola**: consegnala in modo sicuro;
  - una chiave revocata smette di funzionare subito.
- [ ] **Codici esterni:** clienti, sedi, commesse e interventi del gestionale entrano con il loro
  codice (`PUT /api/integration/…/{codice}`). Lo stesso codice aggiorna senza creare doppioni.
- [ ] **Import CSV** per il primo caricamento: clienti, sedi, commesse, interventi. Prima riga con le
  colonne, `ref` = codice del gestionale. Le righe con errori sono nel rapporto e non fermano le
  altre.
- [ ] **Ritorno verso il gestionale:** `GET /api/integration/changes?since=…` (interventi chiusi,
  consuntivi).

<a id="cap4-iot"></a>
### 4.4 IoT (`iot`)

- **Scenari:** Superadmin → tenant → Scenari IoT, oppure catalogo in Superadmin → Scenari.
- **Regole dei sensori:** soglie e allarmi. I sensori trasmettono via MQTT o HTTP con le loro
  credenziali.
- Dettagli in [iot-nativo.md](iot-nativo.md).

<a id="cap4-ai"></a>
### 4.5 Assistente AI (`assistant`)

1. Superadmin → **Connessione AI** e **Verifica**.
2. L'amministratore del cliente conferma l'avviso privacy e accende le funzioni: dettatura,
   agente.

Senza connessione le funzioni AI restano spente; il resto non cambia.

Audit 30/11/2026 (lotto AI medi/bassi):
- **Limiti e consumi** (AI-10): ogni richiesta a un processo AI passa da `ai_admit` (core/src/ai.rs):
  lunghezza massima (`ai.testo_max_caratteri`), richieste per persona al minuto e nelle 24 ore
  (`ai.richieste_utente_minuto` / `_giorno`, Parametri dell'azienda) e per azienda nelle 24 ore
  (`ai.richieste_azienda_giorno`, Parametri della piattaforma). Ogni richiesta è registrata in
  `app.ai_usage` (mig 0185: processo, chiamate al fornitore, lunghezza; mai il testo). Superadmin →
  Connessione AI mostra richieste e chiamate delle ultime 24 ore e 30 giorni.
- **Parametri** (AI-15): passi dell'agente, validità delle proposte, periodi dell'analisi check-in e
  dei report, dimensione della nota vocale (sezione «Assistente AI»). Le finestre temporali usano
  l'orologio di dominio (`st.clock`, AI-14).
- **Anthropic** (AI-16): modello predefinito `claude-opus-5-5`; con Anthropic la trascrizione vocale
  non esiste (`ai_unsupported`): il diario vocale risulta spento con il motivo e non si accende.
  Il tetto di token delle risposte Anthropic è 4096 (i modelli attuali ragionano prima di rispondere).
- **Stesse guardie della UI** (AI-03/AI-05): sintesi AI dell'allarme, anomalie check-in, assistente e
  strumenti dell'agente applicano permesso sugli allarmi, sedi consentite, `devices.admin` per la
  prontezza dei dispositivi e la guardia di sede per le note sugli allarmi.
- e2e: `qa/ai-guards-e2e.sh` (finto fornitore locale, nessuna chiamata a fornitori reali).

Lotto 0 AI (01/12/2026):
- **Trascrizione provata davvero**: «Verifica collegamento» (superadmin, `POST
  /api/superadmin/tenants/:id/ai/verify`) prova la chat E la trascrizione, mandando al percorso
  `stt_path` mezzo secondo di audio WAV di prova (`ai::stt_probe_wav`). L'esito si salva sulla
  connessione (mig 0193: `stt_available`, `stt_checked_at`, `stt_detail`) e compare nel messaggio della
  verifica («collegato · trascrizione non disponibile: il server risponde HTTP 501 …; la nota vocale del
  diario resta spenta») e nel campo `stt` della risposta. Con `stt_available=false` il diario vocale è
  spento con il motivo (`ai_unsupported`), non si può accendere e l'app dell'operaio non lo propone.
  `NULL` = non ancora verificata (si prova, come prima). L'esito torna `NULL` quando cambiano
  fornitore, indirizzo, chiave, modello o percorso (la console ripete la verifica dopo il salvataggio);
  una trascrizione vera che riceve 404/405/501 lo porta a `false` da sola. Il server interno
  10.20.10.24 (llama.cpp) risponde 501: «The current model does not support audio input».
- **Suite AI sulle aziende demo**: `qa/ai-e2e.sh`, `qa/ai-agent-e2e.sh` e `qa/scenarios-e2e.sh` portano
  acme su un fornitore finto e alla fine ripristinano ESATTAMENTE connessione (chiave cifrata compresa)
  e processi AI (`qa/lib/ai-snapshot.sh`, anche se la suite fallisce), con il controllo dell'impronta.
- **Prova di sicurezza del modello on-prem**: `qa/ai-onprem-safety-probe.sh` (fuori da run-all: chiama
  il server interno ed è lenta). Risultati in `docs/ai-copertura-2026-12-01.md`.

Lotto 1 AI «Fondamenta» (P1-6, 01/12/2026), tutto in `core/src/ai.rs` (sezione «Lotto 1»):
- **Contesto di ogni richiesta** (`AiCtx`, `ai_ctx`): fuso dell'azienda (`app.tenants.timezone`, come i
  turni; predefinito Europe/Rome), «adesso» da `st.clock`, lingua di chi chiede, nomi delle persone.
  `cx.sys(…)` aggiunge alle istruzioni il fuso, l'ora locale e la lingua della risposta; `cx.facts(…)`
  prepara i fatti: codici in etichette (tipo di allarme dal catalogo, stati, priorità alta/media/bassa,
  ruoli, gravità degli alert IoT, voci della cronologia), orari RFC 3339 in ora locale
  (gg/mm/aaaa hh:mm), ogni email sostituita dal nome della persona o da «Persona N» (`scrub_emails`).
  Vale per sintesi dell'allarme, anomalie check-in, brief, consuntivi, regole sensori, report, assistente,
  analisi dei cruscotti IoT, frasi di pianificazione e risultati degli strumenti dell'agente.
- **Lingua dell'utente** (`ai_lang`): intestazione `x-yw-lang` mandata da `api()` (console e app del
  lavoratore, scelta IT/EN), altrimenti la prima lingua di `Accept-Language`; predefinito italiano. Le
  istruzioni non dicono più «rispondi in italiano» fisso.
- **Nome reale del fornitore** (`ai_provider_name`): «server interno 10.20.10.24» per un server dichiarato
  nella rete interna, altrimenti il nome del fornitore («OpenAI», «youworker.ai (YouCo)», «fornitore
  personalizzato (host)»). Le risposte hanno `provider` (codice) e `provider_label` (nome); la pagina AI,
  l'avviso privacy («al server AI interno dell'azienda (host)»), i riquadri delle risposte e la «Verifica
  collegamento» usano il nome. In console nessun «youworker.ai» fisso.
- **Risposte vuote o troncate = errore** (`openai_answer`, `anthropic_answer`, `ai_answer_check`): testo
  vuoto, `finish_reason` `length`/`max_tokens` (Anthropic `stop_reason` `max_tokens`), solo ragionamento
  (`reasoning_content`/`reasoning`, blocchi `thinking`, `<think>` non chiuso) → 502 con un messaggio in
  parole. `<think>…</think>` chiuso viene tolto dal testo. L'agente: senza strumenti da chiamare serve una
  risposta vera; troncato è sempre errore; se si ferma dopo aver già fatto azioni restituisce le azioni con
  `error` (tempo complessivo, passi finiti). La «Verifica collegamento» distingue server raggiunto con
  risposta inutilizzabile (`AiFail::Answer`) da server non raggiunto (`AiFail::Net`). In console i
  riquadri (`aiRun`/`aiCardHtml`/`aiErrHtml` in app.js, classi `.ai-*` in app.css) non sono mai vuoti e
  gli errori 502/504 del core si mostrano come frase (`aiErrText`).
- **Tempi e token per classe** (`AiClass`, Parametri della piattaforma, sezione «Assistente AI»):
  `ai.attesa_pagina_s` 20 s / `ai.token_pagina` 2048 (frasi dentro le pagine: tecnico suggerito,
  sostituti, proposta di turni, con ripiego sul consiglio calcolato e motivo in `ai_note`; prima potevano
  bloccare la risposta fino a 120 s), `ai.attesa_pulsante_s` 60 s / `ai.token_pulsante` 4096 (pulsanti,
  assistente, report, verifica), `ai.attesa_agente_s` 60 s per passo + `ai.attesa_agente_totale_s` 180 s
  per l'intera esecuzione / `ai.token_agente` 4096. Prima: 120 s e 800/1024/4096 token fissi.
- **`dispatch_hint`** (smistamento degli allarmi, lotto 2) dichiarato in `AI_FEATURES` e
  `AI_PERSONAL_FEATURES`: spento di base, descritto in Processi AI con i dati che manderà.
- **Art. 9** (decisione PO 01/12/2026, `ART9_ETYPES` = uomo a terra, immobilità, codici con «caduta»/«fall»):
  con un fornitore non dichiarato in sede `dispatch_hint` è in `ai_unsupported` (spento, non attivabile,
  motivo in pagina) e la sintesi AI di un allarme di quei tipi risponde 403 con il motivo PRIMA di contare
  la richiesta e senza chiamare il fornitore; in Centrale il pulsante «Sintesi AI» è disattivato con il
  motivo. `GET /api/ai/features` restituisce `onprem` e `art9`.
- **Sedi**: gli strumenti dell'agente `query_iot_alerts` e `iot_device_telemetry` applicano le sedi
  dell'utente come il Monitoraggio IoT (un sensore senza sede resta visibile); il «Brief AI»
  (`interventi_assist`) usa `order_view_allowed`, la stessa regola della scheda dell'intervento.
- **Niente email al fornitore**: `query_checkins` manda il nome (o «Persona N»), la cronologia degli
  allarmi e ogni altro dato passano da `cx.facts`; le frasi di pianificazione mandano nomi, non email.
- **Periodo vero**: le anomalie check-in restituiscono `days`/`period`; la console scrive «N mancati
  check-in negli ultimi X giorni» (niente «14gg» fisso). I report restituiscono `period`.
- **Revisione del lotto 1** (stesso giorno):
  - *art. 9 anche sui dati IoT sulla salute*: elenco unico delle grandezze sanitarie in `ai::HEALTH_METRICS`
    (battito, ossigenazione, cadute, temperatura corporea, pressione, respiro, glicemia, ECG; confronto
    esatto: «heartbeat» e «fallback» non lo sono) e `is_health_scenario` (codice o settore sanitario, o una
    regola su una grandezza sanitaria). Con un fornitore non dichiarato in sede: analisi AI di un cruscotto
    sanitario (es. Health Care) rifiutata con il motivo, pulsante disattivato in console (`health_data` in
    `GET /api/scenarios`); sintesi di un allarme nato da una grandezza sanitaria rifiutata
    (`incident_is_art9`: tipo, correlazione `iot-<dispositivo>-<grandezza>-<tipo>`, misura dell'evento);
    `query_iot_alerts` e `iot_device_telemetry` omettono alert e grandezze sanitarie con una `nota` che dice
    perché; il suggerimento delle regole sensori non manda grandezze sanitarie. In sede tutto è consentito;
  - `scrub_emails` riconosce tutti i caratteri ammessi prima della chiocciola (anche `_`, RFC 5322);
  - `<think>` aggiunto dal modello di chat: anche «ragionamento…</think> risposta» senza tag di apertura;
  - il testo scritto dall'utente (compito dell'agente, domanda all'assistente, richiesta di report, titolo
    dell'intervento nella frase del tecnico suggerito) va al fornitore senza email (diventano nomi);
  - l'attivazione di un dispositivo accetta il lavoratore per nome (`worker_name`, anche «Persona N»):
    univoco nell'azienda, altrimenti errore «più persone si chiamano…»; `query_work_orders` ha gli stati
    come elenco e gli stati in parole tornano codici (`ai_state_code`);
  - tetto complessivo dell'agente vero: ogni passo (controllo dell'indirizzo del server compreso) e ogni
    strumento girano dentro il tempo che resta; se il limite che scatta è quello complessivo, il messaggio
    dice «tempo massimo complessivo».
- e2e: `qa/ai-foundations-e2e.sh` (59 controlli, finto fornitore locale che registra le richieste);
  unità `ai::lotto1_tests` (4).

Lotto 2 AI «Centrale» (P1-1 + P1-3, 01/12/2026), codice in `core/src/ai_centrale.rs`, mig 0194:
- **Contesto di un allarme** (`incident_context`, lo stesso per `GET /api/incidents/:id/ai-summary` e per
  lo smistamento): tipo, stato, priorità, sede, ora di apertura e da quanto è aperto in parole, descrizione
  del tipo dal catalogo (`catalogs::event_description`), salva-vita sì/no, esito, lavoratore da verificare;
  lavoratore (nome e ruolo, mai l'email); dispositivo (nome, batteria in %, ultimo contatto
  `GREATEST(last_seen_at,last_pos_at,last_telemetry_at)` e da quanto, stato del servizio); **posizione in
  parole** (al chiuso con piantina/piano/zona, all'aperto con la precisione del GPS, oppure la sede; mai
  coordinate); catena di avviso (`esc_alert_state` in parole: passo, ultimo avviso, ripetizioni, gruppo) e
  indicazioni del gruppo (`alarm_groups.playbook`); gruppo dell'allarme risolto come il motore
  (`forced_group_id`, profilo di protezione, `alarm_routing`, gruppo predefinito); reperibili adesso del
  gruppo (o di tutti i gruppi) da `esc_native_oncall_contacts` con `st.clock`; colleghi con turno in corso
  nella stessa sede; ultime 15 voci di cronologia con il dettaglio in parole (`tl_text`, mai numeri di
  telefono); allarmi precedenti dello stesso lavoratore o dispositivo negli ultimi
  `ai.smistamento_storico_giorni` (Parametri dell'azienda, 30) con le sedi di chi chiede, quanti e per
  tipo, ultimi 5. Con un fornitore esterno gli allarmi precedenti art. 9 (`art9_of`, la regola di
  `incident_is_art9` senza leggere il DB) sono esclusi. Ogni dato citabile ha un `rif` (T cronologia, D
  dispositivo, P lavoratore/colleghi, R reperibili, G indicazioni del gruppo, A allarmi precedenti); la
  risposta ha `sources` (rif, tipo, id vero) e `period` (dall'apertura ad adesso + giorni di storico).
  Tutto passa da `AiCtx::facts` (etichette, ora locale, niente email). Letture sul pool privilegiato,
  sempre con `tenant_id` anche nei join.
- **Suggerimento di smistamento** (`POST /api/incidents/:id/ai-triage`, feature `dispatch_hint`, ora
  attiva): moduli assistant + uno di `ESCALATION_MODS`, permesso `incidents.handle`, sedi
  (`guard_incident_site`). Con un fornitore esterno 403 con il motivo art. 9 prima di contare la
  richiesta (la feature è in `AI_ART9_FEATURES`), e comunque 403 per un allarme art. 9. Classe
  «pulsante». Il modello scrive righe «1. testo [T2] [D1]»; `parse_steps` tiene solo i riferimenti che
  esistono (gli altri contati in `dropped_refs`), testo vuoto/troncato/senza elenco = 502 in parole.
  Registro `ai_incident_triage`. È escluso dalle funzioni salva-vita (`life_safety_path`: nessuna rotta
  `/api/incidents/…/ai-…` resta attiva con l'azienda sospesa).
- **«Aggiungi come nota»**: `POST /api/incidents/:id/note` accetta `ai: "sintesi"|"smistamento"`; la nota
  è della persona (`by` = chi è collegato, `incidents.handle`, sedi), il core antepone «[Suggerimento di
  smistamento · testo generato dall'AI (fornitore), da verificare]» e salva `detail.ai = {kind,
  provider}`; registro `incident_note_ai`. `GET /api/incidents/:id/timeline` restituisce anche l'`id` di
  ogni voce (le fonti T puntano lì).
- **Passaggio di consegne**: `GET /api/centrale/handover?hours=` (permesso `incidents.handle`, moduli
  `ESCALATION_MODS`, ore 1-72, predefinito `centrale.consegne_ore` = 8) calcola dal DB (`handover_compute`,
  sedi di chi chiede): allarmi aperti (tutti i salva-vita, poi i più gravi e recenti: vedi «Revisione del lotto 2»; con la catena in parole), presi in carico
  con chi li ha (assegnatario o ultima presa in carico), chiusi nel periodo con l'esito, check-in scaduti
  nel periodo (con l'allarme aperto, via `events.idem_key='checkin-<id>'`; solo con Lavoratore isolato),
  catene esaurite, avvisi non riusciti e allarmi senza destinatari (cronologia `esc_delivery_failed`,
  `esc_nessun_destinatario`), persone dei gruppi con il numero in STOP (`phone_opt_out_at` o
  `contact_optout`), reperibili adesso e al prossimo cambio entro 48 ore (`esc_group_shifts`), note di
  passaggio turno dei gruppi (`esc_handoff_notes`). Conteggi veri anche quando gli elenchi sono
  accorciati a 50. `POST /api/centrale/handover/ai` (feature `handover_summary`, dati personali, in
  `AI_ART9_FEATURES`: con un fornitore esterno 403 con il motivo, i conteggi restano) manda i fatti con i
  riferimenti A1… e restituisce la bozza, la tabella `refs` e gli stessi dati calcolati. `POST
  /api/centrale/handovers` salva (`incidents.handle`, conferma in console): periodo di al massimo 72 ore
  che finisce adesso, dati RICALCOLATI dal core (mai quelli della console), `prose_ai_provider` messo dal
  core, `prose_refs` filtrati sugli allarmi ricalcolati, sedi dell'autore in `sites`; registro
  `centrale_handover_saved`. `GET /api/centrale/handovers[?limit=]` e `/api/centrale/handovers/:id`
  (`incidents.view` o `incidents.handle`): chi ha sedi assegnate legge solo le consegne con `sites`
  compreso nelle sue (`sites <@ $acl`), l'altra azienda mai (RLS).
- **Tabella `app.centrale_handovers`** (mig 0194): periodo, autore (`author_id`, nome), `sites`, `data`
  (fotografia calcolata), `prose`, `prose_ai_provider`, `notes`, `created_at` da `st.clock`. RLS
  `tenant_isolation`, `app_rt` solo SELECT e INSERT (nessuna modifica dalla console), trigger
  `yw_same_tenant` sull'autore. GDPR: nell'export («consegne_centrale»), autore pseudonimo
  all'anonimizzazione, cancellazione con la conservazione dei dati (`purge_tenant`).
- **Console** (`app.html`, classi `.ai-*`/`.ho-*`/`.src-hit` in `app.css`): sezione «Aiuto dell'AI» nella
  scheda (`aiIncBox`, `aiTriage`, `aiTriageHtml`, `aiSrcGo`, `aiAddNote`); la richiesta parte solo dal
  pulsante e il risultato non viene scritto se nel frattempo si è aperto un altro allarme. «Passaggio di
  consegne» in testata della Centrale (`hoOpen`, `hoRender`, `hoAi`, `hoSave`, `hoCopy`, `hoView`),
  «Ultime consegne» caricato dopo il disegno della pagina (`cenHoLatest`). Popup, suono e presa in carico
  non sono toccati.
- Pagina AI: `dispatch_hint` «Suggerimento di smistamento» (non più «in preparazione») e
  `handover_summary` «Bozza del passaggio di consegne», con i dati inviati; si accendono con l'avviso
  privacy come gli altri processi con dati personali.
- `ai_send_err`: un collegamento che non si apre entro 5 secondi (`connect_timeout`) è «fornitore AI
  irraggiungibile: il server AI non accetta il collegamento entro 5 secondi…», non più «non ha risposto
  entro N secondi» (che resta per l'attesa della risposta).
- **Revisione del lotto 2** (01/12/2026, mig 0195):
  - elenchi delle consegne (`ho_cap`): aperti e presi in carico con SEMPRE tutti i salva-vita (gravità, poi
    attesa), poi gli altri per gravità e dal più recente fino a 50; i fatti per l'AI hanno `salva_vita` e
    `elenchi_accorciati` con il totale vero; la fotografia salvata contiene tutti i salva-vita aperti;
  - sedi applicate nella query (`acl_sql`, stessa regola di `site_allowed`: allarmi senza sede visibili a
    tutti) prima di contare e di ogni LIMIT: allarmi, check-in (`count(*) OVER ()`), avvisi non riusciti
    (conteggio per tipo di allarmi distinti), allarmi precedenti della sintesi/smistamento (conteggio per
    tipo in SQL, con la regola art. 9 scritta in SQL: `art9_sql`, uguale a `ai::art9_of`);
  - provenienza dei testi dell'AI: tabella `app.ai_drafts` (sha256 del testo, persona, tipo, allarme,
    fornitore; RLS, `app_rt` lettura e inserimento; pulizia dopo 2 giorni in `ai_housekeeping`). Sintesi,
    smistamento (testo della nota composto dal core: `note_text`) e bozza delle consegne restituiscono
    `draft_id`. Nota e consegne: marchio solo con un `draft_id` valido (stessa persona, tipo, allarme, 24
    ore; testo diverso = `edited`, «modificato da chi firma la nota»), altrimenti 400 se dichiarato
    dell'AI; un testo uguale a una bozza recente dell'azienda resta marcato anche senza dichiararlo
    (`ai_draft_mark`). Colonna `centrale_handovers.prose_ai_edited`;
  - GDPR: nella fotografia solo id delle persone (`worker_id`, `by_id`, `user_id`, `author_id`, `now_ids`,
    `next.ids`), nomi ricavati alla lettura (`ho_names`, «persona anonimizzata» dopo l'anonimizzazione);
    esiti, note e bozza salvati senza email; all'anonimizzazione nome ed email sostituiti anche nei testi
    liberi; export GDPR delle consegne solo per la persona (`privacy::handover_export`: le consegne che ha
    scritto con le sue note, e le sole voci che la nominano), impronte dei testi AI in «testi_ai_chiesti»;
  - salvataggio: periodo di al massimo 72 ore che finisce adesso (`st.clock`, margine 10 minuti);
  - console: «Passaggio di consegne» con il solo permesso `incidents.handle`, come il core (anche nella
    testata di «Assegnati a me» per il reperibile).
- e2e: `qa/ai-centrale-e2e.sh` (76 controlli, finto fornitore locale; in run-all); unità
  `ai_centrale::lotto2_tests` (5).

Lotto 3 AI «Documenti» (P1-2 + report per ambito, 01/12/2026), codice in `core/src/ai_documenti.rs`, mig 0196:
- **Fatti del rapporto post-incidente** (`report_facts`, sempre dal codice, mai dall'AI): allarme (tipo,
  descrizione dal catalogo, salva-vita, priorità, stato, sede, posizione in parole con `ai_centrale::pos_words`,
  lavoratore P1, dispositivo D1), orari (apertura; primo avviso = prima voce `esc_delivery`/`notify_dispatched`;
  presa in carico = prima `human_ack` o `esc_ack_inbound` con `applied` ack/close, con chi; chiusura =
  `incidents.closed_at`, chi = ultima `transition` a «chiuso» o `esc_ack_inbound` close, «chiusura
  automatica del sistema» se senza persona), durate in parole (`dur_words`), catena di avviso
  (`esc_words`, passi distinti, avvisi inviati/non riusciti, senza reperibili, rete di ultima istanza,
  risposte via SMS/voce; conteggi in SQL su tutta la cronologia), esito, persone coinvolte (lavoratore,
  chi ha preso in carico/chiuso, assegnatario, avvisati ricavati da `esc_delivery_log.to_value` su email,
  telefono e recapiti, autori delle note) con nome o «Persona N» come `ai_people`, cronologia fino a 120
  voci (`tl_text` in parole). Riferimenti citabili: T (voci, id veri), P (persone), D1. Testi liberi (esito,
  dettagli) passano da `minimise` = `scrub_emails` + `scrub_phones` (+ e 8+ cifre, o 9-15 cifre anche con
  spazi) + `scrub_coords` (numeri con 4+ decimali). Tutte le letture sul pool privilegiato con `tenant_id`.
- **Rotte**: `GET /api/incidents/:id/report` (fatti, `can_report`, ultima versione, `ai.on/off_reason`),
  `POST /api/incidents/:id/report/ai` (bozza dell'AI), `GET|POST /api/incidents/:id/reports` (versioni
  firmate / firma). Moduli `ESCALATION_MODS` (+ assistant per l'AI), permesso `incidents.handle` (lettura
  delle versioni anche con `incidents.view`), `guard_incident_site`. Allarme di un'altra azienda: 404 prima
  di qualunque chiamata. Stato aperto: 409 su bozza e firma («preso in carico o chiuso»).
- **Bozza dell'AI** (feature `incident_report`, dati personali, in `AI_FEATURES`/`AI_PERSONAL_FEATURES`, NON
  in `AI_ART9_FEATURES`): art. 9 per allarme (`incident_is_art9`: uomo a terra, immobilità, cadute, allarmi
  nati da grandezze sanitarie) con un fornitore esterno → 403 con `art9_health_reason`, nessuna chiamata né
  consumo; in sede consentito. Classe «pulsante». Il modello scrive quattro sezioni con intestazione
  (`## COSA_E_SUCCESSO`, `## ESITO`, `## FATTORI_CONTRIBUTIVI`, `## AZIONI_CORRETTIVE`, anche «Esito:» sulla
  riga) e frasi «testo [T3] [P1]»; `parse_sections` / `parse_sec` usano `ai_centrale::cite_split` (estratta
  da `parse_steps`): riferimenti inesistenti tolti e contati (`dropped_refs`), sezione vuota, mancante o
  «DA COMPILARE» = `todo`. Nessuna intestazione = 502; tutte da compilare = 502; vuota/troncata = 502 (lotto 1).
  Per ogni sezione scritta: impronta in `app.ai_drafts` (kind `rapporto`, `draft_id`) e
  `numbers_to_check` = numeri del testo che non compaiono nei fatti in parole (`numbers_not_in`: ignora
  riferimenti, numerazione, «art. 9», «81/08», numeri di emergenza). Registro `ai_incident_report_draft`.
- **Firma** (`POST /api/incidents/:id/reports`, `{sections:[{key,text,draft_id}], expected_version}`):
  fatti RICALCOLATI dal core e salvati con le fonti (`facts.fonti`); per ogni sezione marchio con
  `ai_draft_mark(["rapporto"])` (id falso o di un'altra persona = 400; testo diverso = `edited`; testo uguale
  a una bozza recente senza id = marcato comunque), fonti riverificate, email in nomi; nuova versione
  `max+1` nella stessa transazione RLS (`expected_version` diverso = 409, conflitto sull'indice unico = 409);
  firmatario `signed_by` = chi è collegato, `signer_name` = nome completo, `signed_at` da `st.clock`. Registro
  `incident_report_saved`.
- **Tabella `app.incident_reports`** (mig 0196): `incident_id`, `version` (unico per allarme), `facts`,
  `sections`, `ai_provider`, `ai_sections`, `ai_edited`, `signed_by`, `signer_name`, `signed_at`. RLS
  `tenant_isolation`, `app_rt` solo SELECT e INSERT (un rapporto firmato non si modifica né si cancella dalla
  console), trigger `yw_same_tenant` su allarme e firmatario, cancellata con l'allarme (conservazione dei
  dati). `ai_drafts.kind` ammette anche `rapporto`. GDPR: export «rapporti_post_incidente»
  (`privacy::report_export`: rapporti firmati dalla persona con le sezioni, negli altri solo il suo ruolo);
  anonimizzazione: `signer_name` svuotato (alla lettura «persona anonimizzata»), nome ed email sostituiti
  in `facts` e `sections`.
- **Report per ambito** (`POST /api/ai/reports/generate`, ora `ai_documenti::scope_report_generate`; feature
  `agent` come prima; `GET /api/ai/report-scopes` = ambiti disponibili, sedi del filtro, giorni predefiniti).
  Ambiti (`SCOPES`): `allarmi` (`ESCALATION_MODS`, `incidents.view|handle`), `checkin` (loneworker,
  `incidents.view`), `escalation` (`ESCALATION_MODS`, `escalation.manage`), `ronde` (giri, `is_supervisor`),
  `interventi` (`plan` o `orders.view_all`), `consuntivi` (`timesheets.view_all`, con la regola di
  `list_timesheets` per chi ha sedi: i propri o di interventi delle sue sedi), `iot` (`IOT_READ_CAPS`),
  `dispositivi` (`DEVICE_MODS`, `is_supervisor`). Ambito con modulo spento o senza permesso: 403 prima di
  contare la richiesta. Sedi: `acl_sql` (regola della Centrale) più la sede scelta, che deve essere tra le
  proprie (403). Cifre (`scope_facts`) in SQL con `tenant_id`: conteggi, quote, mediane
  (`percentile_cont`), classifiche top-N per tipo/sede/percorso/attività/canale; mai nomi di persone.
  Compatibilità: `kind` «incidenti»/«consuntivi»/«sensori» vale come ambito, gli altri usano il primo
  ambito disponibile; `prompt` facoltativo (lunghezza e limiti AI-10 invariati). Fatti al fornitore:
  `ambito`, `periodo`, `periodo_giorni`, `sede`, `cifre`, `classifiche`, `avvertenze`. Il commento passa da
  `numbers_not_in` (`flagged_numbers`). Art. 9 (scelta più prudente, come lotti 1-2): con un fornitore
  esterno gli allarmi art. 9 (`art9_sql`) e gli allarmi IoT su `HEALTH_METRICS` (o con `rule_etype` art. 9)
  sono ESCLUSI dalle cifre; il loro numero (`art9_excluded`) torna solo alla console. Salvataggio in
  `app.ai_reports` (`kind` = ambito; `params` con cifre, periodo, sede, fornitore, numeri da verificare,
  richiesta senza contatti); `GET /api/ai/reports/:id` restituisce anche cifre e periodo.
- **Console** (`app.html`, classi `.rep-*`, `.print-doc` e `@media print` in `app.css`): sezione «Rapporto
  sull'allarme» nella scheda di un allarme non aperto (`repIncBox`, `repIncLoad`), editor (`repOpen`,
  `repRender`, `repAi`, `repMark`, `repSave`), versione firmata (`repViewShow`, `repDocHtml`), stampa
  (`repPrint`: contenitore `#printDoc` e `body.printing`, nessun servizio esterno) e copia (`repText`).
  `TL_PLAIN` toglie l'icona HTML dalle etichette della cronologia (prima restava nel testo delle fonti).
  Agente: «Report AI per ambito» (`repScopesLoad`, `reportGen`, `repScopeHtml`). Pagina AI: processo
  `incident_report` «Bozza del rapporto sull'allarme» con i dati inviati.
- **Revisione del lotto 3** (01/12/2026, mig 0197):
  - `scrub_phones`: cifre con al massimo 3 separatori alla volta tra spazio, «-», «.», «/», «(», «)», inizio con cifra,
    «+» o «(»; 9-15 cifre, o «+» e 8+; le date (`date_at`: gg/mm[/aa|aaaa] con «/», «.», «-»; aaaa-mm-gg) non sono
    mai numeri di telefono, nemmeno se seguite da un orario;
  - `numbers_not_in`: un numero va bene solo se c'è uguale nei fatti (niente più «pezzo di una data o di un
    orario»); «19.04» vale «19:04»; «30/11» vale se c'è la data intera;
  - impronta dei fatti: `GET /report` e `POST /report/ai` restituiscono `facts_sha` (sha256 di fatti e fonti); la
    firma richiede `facts_sha` e `expected_version` (400 senza) e risponde 409 «i dati dell'allarme sono cambiati:
    ricarica» se l'impronta è diversa (es. nuovo assegnatario: i riferimenti P si spostano). Le frasi salvate hanno
    `lines[].sources` = tipo e id veri di ogni riferimento; `prev_sections` riporta le frasi dell'ultima versione
    alle fonti di adesso (per tipo e id) per «Nuova versione»;
  - testi liberi: con un fornitore non in sede `ext_facts` (esito, note, esiti dei cambi di stato, note di
    attribuzione sostituiti da «testo libero non inviato al fornitore AI esterno», `tl_structured`) e
    `REPORT_EXT_NOTE` al modello; risposta con `free_text`; in sede i fatti completi;
  - marchio: `ai_drafts.section` (`ai_draft_save_sec`/`ai_draft_mark_sec`): un'impronta vale solo nella sua
    sezione (400 «di un'altra sezione»); senza impronta un testo uguale a una bozza recente resta marcato; la
    nuova versione porta avanti il marchio della precedente (uguale = com'era, cambiato = modificato da chi firma);
  - firma: `signer_name` (nome completo o email) e `signer_role` (etichetta del ruolo) fotografati alla firma, letti
    da lì (dopo un'anonimizzazione «persona anonimizzata»); misura del JSON delle sezioni controllata prima del
    vincolo di 40 000 caratteri (400 in parole);
  - persone e avvisati: un errore del DB ferma il rapporto (`rep_people` e registro delle consegne propagano
    l'errore); `incident_is_art9` con un errore del DB risponde «art. 9» (si chiude); dispositivo solo per
    etichetta (mai `external_id`: IMEI/SIM), anche nel report IoT; regola art. 9 del report IoT come
    `is_health_metric`/`is_art9_etype` (spazi, «caduta»);
  - interventi: `work_orders.completed_at` scritto da `field::order_transition` nel passaggio a «completato»
    (`st.clock`); recupero dal registro attività `order_complete` (trigger di `updated_at` sospeso durante il
    recupero); il report conta i completati su `completed_at` e gli annullati tra quelli creati nel periodo;
  - console: icona della riga del fornitore con la sua misura (`.ai-head`; prima un'icona senza misura riempiva il
    fondo del pannello), `repReload` su 409, avviso dei testi liberi, «Nuova versione» precompilata.
- e2e: `qa/ai-documenti-e2e.sh` (64 controlli, finto fornitore locale; in run-all, con un giro in console vero se ci sono
  playwright-core e Chrome); unità `ai_documenti::lotto3_tests` (5).

Lotto 4 AI «Strumenti dell'agente» (P1-5, 02/12/2026), codice in `core/src/ai_strumenti.rs` (nuovo) e `core/src/ai.rs`,
mig 0198:
- **Strumenti di sola lettura** (`ai_strumenti::RO_TOOLS`, catalogo `ai_strumenti::catalog`, esecuzione
  `ai_strumenti::run`, controlli `ai_strumenti::available`): ognuno con modulo, permesso e sedi della pagina che mostra
  quei dati, sempre con l'azienda di chi chiede (owner_pool con `tenant_id`, RLS dove serve).

  | Strumento | Pagina / regola riusata | Controlli |
  |---|---|---|
  | `query_shifts` | Turni (`list_shift_plans`): chi non ha `plan`, `orders.view_all`, `incidents.view`, `timesheets.view_all` vede i propri; filtro persona, giorno («oggi», «domani», AAAA-MM-GG), 1-14 giorni | modulo `workforce`; la pagina non filtra per sede |
  | `query_coverage_gaps` | `field::coverage_gaps_compute` (estratto da `coverage_check`, un solo codice) | `workforce`, pianificare o supervisionare |
  | `query_oncall` | adesso: `esc_native_oncall_contacts` (seed=false, lettura pura), prossimo cambio a 48 ore: `esc_group_shifts` (come le consegne) | moduli allarmi, `incidents.view`/`incidents.handle`/`escalation.manage` |
  | `query_oncall_gaps` | segmenti vuoti di `esc_group_shifts` (1-14 giorni) + persone dei gruppi con il numero in STOP (definizione delle consegne) | `escalation.manage` |
  | `query_patrols` | supervisori: `field::patrol_dashboard_data` (estratto da `patrol_dashboard`) senza posizioni, ronde mancanti/in attesa, anomalie di oggi; gli altri: le proprie ronde di oggi (`list_rounds`) | modulo `giri` |
  | `query_timesheets` | regola di `list_timesheets` = `ai_documenti::ts_rule_sql` (lotto 3): da approvare (`in_revisione`), ore per persona, consuntivi per stato; con «vedere tutti» anche le cifre di `scope_facts("consuntivi")` | modulo `consuntivi`; consuntivo senza sede solo al proprietario per chi ha sedi |
  | `query_qualifications` | scadenziario (`list_deadlines`) per chi pianifica o gestisce persone/sedi, altrimenti le proprie (`list_user_qualifications`) | modulo `qualifiche`; orizzonte «scadenze.orizzonte_giorni» |
  | `query_vehicles` | scadenziario dei mezzi + elenco mezzi con stato e prossima scadenza (mai `identifier`) | modulo `mezzi`, `plan`/`users.manage`/`sites.manage` |
  | `query_weather` | `weather::forecast_data` (estratto da `weather_forecast`): fasce già salvate, zona della sede (`zone_of_site`), mai coordinate; nessuna chiamata a MET Norway | modulo `meteo` |
  | `query_plan` | ultima proposta non scartata (`planning::run_detail`): riepilogo, non pianificati con il motivo, vincoli | modulo `pianificazione`, `plan`/`orders.view_all` |

  Risultato standard (`env`): `periodo` in parole, `totale`, `voci` (al più 30), `altri`, `sintesi` calcolata senza AI,
  `_fonti` (pagine o record per la console). Le chiavi che iniziano con «_» non vanno al fornitore (`sources_of`).
- **Disponibilità**: `ai::ag_available` (anche per gli strumenti esistenti, stessi controlli di `ag_run`) e
  `ag_catalog_for(read_only)`: al modello si offrono solo gli strumenti che la persona può usare; `ag_run` rifiuta
  comunque. `ai_complete` riceve classe (agente o pulsante) e strumenti offerti (nessuno = niente `tools`).
- **Ciclo unico** `ai::ag_loop` (agente e assistente): stessi tempi del lotto 1 (classe «agente» per l'agente,
  «pulsante» per l'assistente, tetto «ai.attesa_agente_totale_s» su tutto); in modalità `Assistant` uno strumento di
  scrittura o non offerto non si esegue e non diventa proposta (`VIETATO…` al modello, `refused` nella risposta, riga
  `assistant_tool_refused` nel registro). Raccoglie fonti e periodi (`sources_of`) e il testo dei dati mandati.
- **Minimizzazione unica** (voce 4): ogni risultato passa da `AiCtx::data` = `ai_strumenti::minimise_value` (via le
  chiavi `lat`, `lon`, `imei`, `iccid`, `phone`, `email`, `external_id`, `identifier`…; in ogni testo `minimise` del
  lotto 3: email → nome, telefoni, coordinate; id e orari RFC 3339 intatti) poi etichette e ora locale. Domande e
  memoria con `AiCtx::min_text`. `scrub_phones`: una data tra parentesi seguita da un orario non è un telefono.
- **Strumenti esistenti allineati**: `query_incidents` con l'azienda esplicita, sedi nella query, art. 9 in SQL
  (`ai_centrale::art9_sql`) con fornitore esterno (allarmi sanitari esclusi e contati, esito non inviato), resta un
  elenco quando non c'è nulla da segnalare; `query_events` sedi PRIMA del LIMIT (prima dopo), dispositivo per
  etichetta, segnalazioni sanitarie (tipo o misura nel payload) escluse con fornitore esterno; `query_iot_alerts` e
  `iot_device_telemetry` dispositivo per etichetta (mai l'identificativo); descrizioni degli strumenti riscritte.
- **Assistente ✦** (`ai::assistant_query`): regola fissa P9 prima di tutto (`assistant_critical`: verbi d'azione anche
  imperativi e inglesi + parole della catena, nessuna chiamata al modello). Con il processo `assistant` acceso e entro
  i limiti: `assistant_plan_ex(ext = fornitore esterno)` calcola i dati della domanda (intenti di prima + nuovi ambiti
  via `ai_strumenti::intent_for` → `run`; con fornitore esterno niente allarmi art. 9 né esito), poi `ag_loop` in sola
  lettura con la memoria e i dati già letti tra `<dati>`. Risposta: `mode` «agente», `sources` (pagine/record,
  `norm_source`), `period`, `tools`, `refused`, `flagged_numbers` (`numbers_not_in` contro domanda, memoria e dati),
  `memory_turns`. Ripiego (AI spenta, oltre i limiti, errore, vuota, troncata, tetto): `mode` «calcolata» con `nota`.
- **Memoria breve** (`app.ai_conversations`, mig 0198, RLS `tenant_isolation`, `app_rt` lettura/scrittura/cancellazione,
  trigger stessa azienda): chiave = sha256 dell'impronta della sessione (`mem_key`), una riga per sessione e tipo
  (`assistente`|`agente`), ultimi N scambi (Parametro della piattaforma «ai.memoria_turni», 0-20, predefinito 6, 0 =
  spenta), testi minimizzati e accorciati a 2 000 caratteri. Lettura sempre con azienda, persona e sessione. Cancellata
  da `api::logout` (`mem_forget_session`), da `DELETE /api/ai/memory?kind=` («Nuova conversazione»), da
  `ai_housekeeping` (sessione non più valida o ferma da oltre un giorno, orologio del DB come le sessioni) e
  dall'anonimizzazione; nell'export GDPR («conversazioni_ai»). `GET /api/ai/memory?kind=` per ridisegnare il pannello.
  Assistente e agente ricordano solo le domande della persona (vedi la revisione qui sotto).
- Console: pannello dell'assistente con fonti cliccabili (`aiSrcOpen`: allarme → scheda, pagina → `#/pagina`; su
  telefono chiude il pannello), periodo, dati letti, rifiuti, numeri da verificare, «Nuova conversazione», memoria
  ridisegnata all'apertura; Agente AI con periodo, fonti, «Nuova conversazione» e il numero di richieste ricordate;
  etichette dei nuovi strumenti (`AG_ACT_LAB`); descrizione del processo «Assistente operativo» con i dati inviati.
- e2e: `qa/ai-strumenti-e2e.sh` (82 controlli, finto fornitore locale; in run-all); unità `ai_strumenti::lotto4_tests` (7).
- **Revisione del lotto 4** (02/12/2026):
  - rotazione dei reperibili: `oncall::esc_resolve_rot_member` scrive `app.esc_rotation_state` SOLO in consegna
    (`allow_native_seed`); ogni lettura (`esc_native_oncall_contacts(.., seed=false)`: on-call adesso, Centrale,
    consegne, strumenti dell'AI, slack, bundle, gradini «gruppo» delle policy) calcola lo stato senza salvarlo. Prima la
    lettura evitava la semina ma salvava l'avanzamento: fissava la posizione con i membri di quel momento e poteva
    cambiare chi viene chiamato dopo;
  - memoria: si ricordano solo le DOMANDE (assistente) e le RICHIESTE (agente), mai le risposte; al posto della
    risposta un testo del server (`AS_MEM_ANSWER`; per l'agente `ag_actions_note`: strumenti eseguiti, scritture fatte,
    proposte, senza dati). Ogni voce ha `x` = fatta con un fornitore esterno: con un fornitore esterno si ripresentano
    solo quelle (`mem_load(.., external)`), anche se il fornitore cambia a metà sessione; `GET /api/ai/memory` dà solo
    le domande;
  - assistente: il piano calcolato si legge UNA volta, dentro il tetto complessivo (`ag_loop(.., started)`), con la
    regola del fornitore della connessione (`ext = !onprem`): né il ripiego né i dati di partenza contengono allarmi
    art. 9 o esiti scritti a mano con un fornitore esterno; il ripiego non rilegge gli strumenti;
  - posizioni: `minimise_value` toglie anche le righe con una grandezza di posizione (`is_location_name` parola per
    parola: lat, lon, latitude, gps, position, altitude, accuracy…, in `grandezza`/`metric`/`key`) e le chiavi di posizione;
  - parole: `ai_strumenti::Toks` (parola per parola, radici, frasi); `assistant_critical` (verbi italiani all'imperativo
    o all'infinito ovunque, verbi inglesi solo come comando) e `intent_for` non scambiano più pezzi di parola;
  - `query_oncall`: prossimo cambio solo con `escalation.manage` o `incidents.handle`; `query_oncall_gaps`: numeri in
    STOP dei soli gruppi chiesti, al più 30 con il totale; `query_incidents` sempre con `totale` e `altri`;
  - `impersonate_stop` cancella la memoria della sessione impersonata (`mem_forget_session`).

Lotto 5 AI «Campo» (P1-4 + app dell'operaio, 02/12/2026), codice in `core/src/ai_campo.rs` (nuovo), mig 0199:
- **Processi** `order_from_text` e `field_note` in `AI_FEATURES` e `AI_PERSONAL_FEATURES` (spenti di base, avviso
  privacy); `field_note` anche in `AI_ART9_FEATURES` con il motivo proprio (`ai_campo::field_note_art9_reason`):
  con un fornitore non dichiarato in sede è in `ai_unsupported`, non si accende (400) e l'endpoint risponde 403 senza
  chiamare nulla.
- **`POST /api/orders/ai-draft`** `{text}` (`ai_campo::order_ai_draft`): `is_planner` + modulo `interventi` (come
  `create_order`), `ai_text_check`, `ai_gate("order_from_text")`; con fornitore esterno `health_hint` (inizi di parola
  e frasi sulla salute: infortun…, ferito, malor…, pronto soccorso, fatto male…; senza «caduta», «malattia»,
  «ricovero», «ferit…» generici e numeri) → 403 prima di `ai_admit` (nessun consumo). Email (`emails_in`) e telefoni
  (`ai_documenti::phones_in`, stessa regola di `scrub_phones` tramite `phone_spans_ch`) letti dal core; al fornitore
  `AiCtx::min_text(testo)` e i nomi dei tipi di attività attivi (al più 80), mai clienti o sedi. Risposta JSON
  (`json_obj`, anche dentro ```json); senza oggetto o senza titolo = 502 in parole; vuota/troncata = 502 (lotto 1).
  Abbinamento (`order_catalog` con RLS + `pick`): clienti attivi (recapiti e referenti come chiavi forti:
  `client_strong`, email uguale, ultime 9 cifre del telefono, nome e cognome del referente), sedi filtrate con
  `allowed_sites`/`site_allowed`, tipi attivi; `name_score` su testo normalizzato (accenti, forme societarie e
  articoli ignorati, radici di 5 lettere, numeri solo uguali); esiti `trovato` (≥0,999 o chiave forte), `probabile`
  (unico ≥0,6 o distacco ≥0,2), `ambiguo` (alternative), `nessuno`, `non_indicato`; mai id dal modello. Istruzioni =
  descrizione + «Referente: nome · tel. … · email» + «Data desiderata dal cliente: GG/MM/AAAA [ore HH:MM]» (lingua di
  chi chiede). Impronta `ai_drafts` kind `intervento` su `order_ai_text(titolo, istruzioni)`; registro `ai_order_draft`.
- **`create_order`**: `ai_draft_id` facoltativo → `ai_centrale::ai_draft_mark(["intervento"])` (stessa persona, 24 ore;
  senza id un testo uguale a una proposta recente resta marcato) → `work_orders.ai_provider`/`ai_edited`, registro
  `order_from_ai`; `GET /api/orders` li restituisce (chip in scheda). In più la sede deve essere tra quelle di chi
  pianifica (403 altrimenti, AI-L5-6).
- **Agente** `create_work_order`: argomenti `client`, `site`, `activity_type` per nome; `ag_loop` chiama
  `ai_campo::order_refs` PRIMA di proporre (errore → `ERRORE: …` al modello, nessuna proposta) e salva nella proposta i
  nomi dell'anagrafica senza chiavi `*_id` (`order_args_named`); `ag_run` ricalcola gli id con `order_refs` alla
  conferma; `ag_summary` in parole con cliente, sede, tipo, priorità.
- **`POST /api/my/field-note`** `{text, work_order_id?}` (`ai_campo::field_note_structure`): moduli `workforce`|
  `interventi` (come il diario), art. 9 (fornitore esterno = 403), `ai_gate("field_note")`, intervento scelto solo con
  `order_edit_allowed`; al fornitore la nota minimizzata e i titoli degli interventi aperti dell'operaio come I1…I10
  (mai id). Risposta: `proposals.diario` (testo dell'AI con impronta sezione `diario`, oppure la nota com'è senza
  marchio), `proposals.ore` (1-960 minuti; intervento scelto dall'operaio o il riferimento dell'AI tra quelli offerti;
  `current_minutes`), `proposals.mancato_infortunio` (impronta sezione `mancato_infortunio`), `orders`, `notes`. Non
  scrive nulla: l'app conferma con `POST /api/diary` e `POST /api/orders/:id/report {add_work_minutes}` (revisione).
- **Diario** (`diary_create`): `kind` `nota`|`mancato_infortunio` (altro = 400), `ai_draft_id` → `ai_draft_mark_sec(
  ["nota_campo"], sezione)` → `diary_entries.ai_provider`/`ai_edited`; un intervento collegato deve essere visibile
  (`order_view_allowed`, prima non controllato); `created_at` dall'orologio di dominio; registro `near_miss_report`.
  Un mancato infortunio non crea allarmi né segnalazioni e non tocca la catena. `GET /api/diary` dà `kind` e provenienza.
- **`GET /api/near-misses?days=`** (1-365, predefinito 90): moduli `workforce`|`interventi`, `incidents.view` o
  `orders.view_all`, sedi con `ai_centrale::acl_sql` sulla sede dell'intervento collegato (senza intervento = visibile,
  come SL-6), autore per nome («persona anonimizzata» dopo l'anonimizzazione). Pagina console `#/mancati-infortuni`.
- **Brief** (`work_order_ai_assist`): in più cliente, tipo di attività, appuntamento, voci della checklist; titolo,
  istruzioni e note con `min_text`; mai `access_notes` né indirizzo; con fornitore esterno le voci `mancato_infortunio`
  escluse e contate (`note` nella risposta). App dell'operaio: «Brief dell'intervento (AI)» nella scheda.
- **Rotte non salva-vita**: `/api/orders/ai-draft`, `/api/my/field-note`, `/api/near-misses` non sono in
  `life_safety_path` (azienda sospesa = non disponibili).
- **Privacy**: export GDPR del diario con tipo e provenienza dell'AI; anonimizzazione e conservazione come il diario.
- **Migrazione 0199** (idempotente): `ai_drafts_kind_check` con `intervento` e `nota_campo`; `work_orders.ai_provider`,
  `ai_edited`; `diary_entries.kind` (CHECK `nota`|`mancato_infortunio`, predefinito `nota`), `ai_provider`, `ai_edited`;
  indice parziale sui mancati infortuni.
- e2e: `qa/ai-campo-e2e.sh` (finto fornitore locale; in run-all); unità `ai_campo::lotto5_tests` (9).

Revisione del lotto 5 (03/12/2026), nessuna migrazione:
- **Dettatura** `POST /api/diary/transcribe?context=diario|intervento|nota_campo` (`ai::TranscribeQ`; senza = `diario`,
  altro = 400): `intervento` richiede `is_planner` e il modulo `interventi`, `nota_campo` i moduli del diario; per questi
  due `ai_campo::dictation_art9_reason` rifiuta (403 in parole) con un fornitore non dichiarato in sede, controllata
  sulla connessione PRIMA di `ai_gate` (motivo giusto anche con la trascrizione spenta) e di nuovo dopo; nessun audio
  inviato, nessun consumo. Console (`aioDictOff`): «Detta (AI)» solo con `AI_INFO.onprem`; «Detta» del browser sempre.
  App: `noteAiCtx()` (`nota_campo` con la nota strutturata accesa o con il tipo «mancato infortunio»).
- **Abbinamento del cliente**: `client_contacts` separa i recapiti (email, telefono: `strong`) dal referente per nome
  (`weak`); `pick(queries, cands, strong, weak)`: nome esatto e recapito di clienti diversi = `ambiguo` con entrambi,
  recapito di un cliente tra più candidati per nome = `trovato`, nome simile di un altro cliente = `ambiguo`, più
  clienti con lo stesso recapito = decide il nome esatto (`trovato`) o simile (`probabile`); il referente
  (`with_referent`) dà al massimo `probabile` e trasforma un `trovato` per nome di un altro cliente in `probabile`.
- **Parole sulla salute**: `health_in_tokens` (in più `mort`/`decedut`/`decess`/`traum`/`sutur`/`incint`/`covid`,
  `pregnan`/`concuss`, `hurt(s)`/`pain(s|ful)`/`dead`/`died`, «fa/fanno/farsi male», «heart attack»,
  «fatt[oaie] … male» con 0-2 parole in mezzo, radici `rott`/`broke` entro 3 parole da una parte del corpo; eccezioni
  `mortai`/`mortas`/`mortadel`). `health_hint_known(testo, cat.known)`: le parole dentro un nome di almeno due parole
  delle anagrafiche (clienti, TUTTE le sedi, indirizzi interi, parti tra virgole e senza civico: `known_variants`)
  scritto per intero non contano; il testo tolto separa le frasi. Il catalogo si legge prima del filtro.
  Messaggio `order_health_reason` con la parola e come evitarlo.
- **Provenienza**: se l'impronta in `ai_drafts` non si salva (`ai_draft_save*` = None) `order_ai_draft` e
  `field_note_structure` rispondono 503 `DRAFT_SAVE_FAILED` (nessun testo dell'AI senza marchio).
- **Diario**: `diary_create` e agente `add_diary_entry` scrivono `created_at` e `diary_date` dall'orologio di dominio
  nel fuso dell'azienda (`field::tenant_tz`; prima `CURRENT_DATE` del database); anche il giornale di cantiere
  (`add_commessa_diario`) senza data esplicita. `GET /api/diary` per chi legge tutto: sedi con
  `acl_sql("COALESCE(o.site_id,c.site_id)")` (intervento, altrimenti cantiere; senza sede = tutti, come SL-6) più le
  proprie voci, dentro la query prima del LIMIT. Agente `add_diary_entry`: `order_view_allowed` sul `work_order_id`
  (id non valido = errore).
- **Ore**: `POST /api/orders/:id/report {add_work_minutes}` (1-960; con `work_minutes` = 400) somma nel database
  (`COALESCE(work_minutes,0)+$n` in un solo UPDATE) e restituisce `work_minutes`.
- **Sedi del modulo**: `GET /api/sites?mine=1` = solo `allowed_sites` di chi chiede (`orderFormData`).

---

<a id="cap5"></a>
## 5. App dell'operaio

L'app si compone dai moduli attivi: chi ha solo sicurezza vede SOS e check-in, chi fa lavoro sul
campo vede la giornata e la mappa. Descrizione delle schermate nel
[manuale utente, capitolo 4](manuale-utente.md#cap4); progetto in [app-operaio.md](app-operaio.md).

**Distribuzione:** è una web app installabile (PWA), non passa dagli store.

1. Dare all'operaio l'indirizzo `https://<slug>.<dominio>/worker/` (anche con un QR code stampato).
2. Sul telefono:
   - Android/Chrome: menu → **Aggiungi a schermata Home** o **Installa app**;
   - iPhone/Safari: **Condividi → Aggiungi a Home**.
3. Primo accesso con le credenziali dell'operaio, o con Autentika se attivo.
4. Concedere il permesso di **posizione**: serve a mappa, condivisione della posizione e SOS.

**Cosa deve essere pronto perché la giornata sia completa:**

- interventi assegnati all'operaio o alla sua **squadra**, con data e ora;
- sedi **con posizione**;
- **deposito** impostato nella pianificazione, per gli spostamenti;
- **zone meteo** aggiornate, per il meteo.

Dopo un aggiornamento l'app si rinnova da sola. Se un telefono mostra la versione vecchia, basta
chiudere e riaprire l'app.

---

<a id="cap6"></a>
## 6. Collaudo prima della consegna

Si fa con l'amministratore del cliente presente, o almeno con un utente reale per ruolo. Spuntare
solo ciò che riguarda i moduli attivi.

**Generale**
- [ ] La configurazione guidata è completa (100%) o i passi mancanti sono motivati.
- [ ] Ogni ruolo entra e vede il suo menu. Il lavoratore non vede prezzi né pagine di gestione.
- [ ] Logo, colori e lingua sono giusti.

**Sicurezza del lavoratore** (obbligatorio se attiva)
- [ ] **SOS reale** dall'app e da un badge: l'allarme arriva in Centrale **e** al reperibile (SMS
  e chiamata), la presa in carico ferma l'escalation.
- [ ] Silenzio del dispositivo e immobilità scattano secondo i profili, e si chiudono.
- [ ] La Centrale non mostra «consegna simulata».

**Lavoro sul campo**
- [ ] Un intervento creato a mano rispetta orari della sede, patentini e mezzi: un conflitto vero
  viene segnalato.
- [ ] Con `pianificazione`: una proposta per la settimana ha **0 vincoli non rispettati**; gli
  interventi non pianificati hanno un motivo comprensibile.
- [ ] Con `meteo`: le zone sono aggiornate; un tipo di attività con limite mostra l'avviso nei
  giorni di pioggia.
- [ ] **App dell'operaio** con un operaio vero: vede la sua giornata in ordine, la mappa, il
  meteo; segna arrivo, avvio e chiusura con foto; il pianificatore vede l'esito.
- [ ] Consuntivo da un intervento chiuso: righe e tariffe giuste.

**Integrazioni**
- [ ] Il gestionale invia clienti, sedi e interventi con la chiave: nessun doppione al secondo
  invio.
- [ ] Il ritorno delle modifiche verso il gestionale funziona.

---

<a id="cap7"></a>
## 7. Consegna al cliente

**Cosa consegnare:**

| Cosa | A chi |
|---|---|
| Indirizzo della console `https://<slug>.<dominio>/app.html` e **invito dell'amministratore** (se non usato) | amministratore |
| Indirizzo dell'app `…/worker/`, anche con QR code, e le istruzioni di installazione del §5 | operai, tramite l'amministratore |
| Chiavi di integrazione (una volta sola, canale sicuro) | referente IT del gestionale |
| **Manuale utente**, indicando i capitoli per ruolo (Guida rapida per ruolo, cap. 1) | tutti |
| Verbale di collaudo (la checklist del §6 compilata) | cliente e archivio interno |
| Contatti dell'assistenza | amministratore |

**Formazione consigliata**, per ruolo e breve:

- amministratore: utenti, gruppi, sedi, permessi;
- pianificatore: interventi, agenda, pianificazione automatica, meteo;
- operatore di centrale: allarmi, presa in carico;
- operai: app, 15 minuti con il telefono in mano.

---

<a id="cap8"></a>
## 8. Dopo il rilascio: gestione e problemi

### Gestione ordinaria (superadmin)

- **Assistenza:** **Impersona admin** per vedere ciò che vede l'amministratore. Uscendo si torna
  alla propria identità. Resta traccia nel registro attività.
- **Licenze e moduli:** si cambiano dalla scheda dell'azienda, con effetto immediato.
- **Sospensione:** subito o alla data, con motivo. Un'azienda sospesa ha console e funzioni
  commerciali bloccate, ma restano attivi ricezione, controlli ed escalation dei soli allarmi
  salva-vita (SOS, uomo a terra, check-in scaduti, silenzio, immobilità), con la Centrale per chi
  gestisce gli allarmi (decisione PO SL-11/ES-12 del 30/11/2026). **Riattiva** fa ripartire tutto.
- **Eliminazione:** definitiva; per confermare si riscrive lo slug. Prima fare un'esportazione o un
  backup se il contratto lo richiede.
- **Stato del sistema:** semaforo e storico alert in Sistema. Le soglie si impostano lì.

<a id="mfa-superadmin"></a>
### MFA dei superadmin (verifica in due passaggi)

- **Obbligatoria** per ogni superadmin (SA-12). Senza MFA attiva, dopo la password si apre solo la
  pagina di attivazione (sessione `superadmin_setup`, nessun accesso al piano di controllo).
  Eccezione di sviluppo: con `YW_SEED_DEMO=1` non è imposta a chi accede dalla macchina stessa
  (loopback, AC-09); da ogni altro indirizzo serve sempre. Un account con l'MFA attiva la usa sempre.
- **Attivazione** (`POST /api/superadmin/mfa/setup`, poi `POST /api/superadmin/mfa/enable` con il
  codice): la pagina mostra un **QR** (generato nel browser con ZXing da `/vendor`, nessun servizio
  esterno), la chiave da inserire a mano con **Copia chiave** e il collegamento `otpauth://` per il
  telefono. La chiave in attesa sta cifrata in `app.superadmins.totp_pending` (inventario
  `crypto::SECRET_COLUMNS`).
- **Chiave stabile** (bug 02/12/2026): `mfa/setup` restituisce **sempre la stessa chiave in attesa**
  finché non viene attivata, anche se la pagina si chiude o la sessione di attivazione scade e si
  rientra con la password: la voce già aggiunta nell'app resta valida. Prima ogni apertura generava
  una chiave nuova e chi rientrava doveva registrarsi da capo. Una chiave nuova si genera solo se
  non ce n'è una utilizzabile oppure con `{"nuova":true}` (pulsante **Genera una nuova chiave**, con
  conferma: la voce vecchia nell'app smette di valere). Ogni chiave generata va nel registro
  attività (`superadmin_mfa_key_generated`, motivo «prima chiave» o «nuova chiave richiesta»).
- **Dopo l'attivazione** l'accesso chiede password + codice di 6 cifre; ogni codice vale una sola
  volta. `mfa/setup` non cambia il segreto attivo: lo sostituisce solo `mfa/enable` con un codice
  valido della nuova chiave. Il codice si verifica con l'orologio reale, mai con `TEST_CLOCK` (AC-24).
- **Telefono perso:** un altro superadmin usa **azzera MFA** (Sistema → Account superadmin).

<a id="superadmin-test"></a>
### Superadmin dei test automatici

- Le suite in `qa/` entrano **solo** con il superadmin di QA `qa-superadmin@loneworker.local`
  (password di sviluppo `qa-superadmin-dev`), da `qa/lib/sa.sh` (`SA_EMAIL`, `SA_PASS`,
  `SA_LOGIN_JSON`). Mai con l'account superadmin di sviluppo usato dalle persone: il 01/12/2026 i
  test entravano con quello, si sono rotti quando il titolare ha attivato l'MFA e la sua MFA è stata
  azzerata.
- L'account esiste **solo con `YW_SEED_DEMO=1`**: il core lo crea all'avvio e lo riporta a uno stato
  noto (attivo, password di sviluppo, senza MFA; `qa_superadmin_bootstrap` in `core/src/main.rs`).
  Senza `YW_SEED_DEMO=1` non viene creato e, se esiste da un database nato in sviluppo, viene
  disattivato e le sue sessioni chiuse.
- Controllo statico `qa/real-superadmin-check.sh` (in `qa/run-all.sh`): nessun file in `qa/` usa
  l'account superadmin vero (né per entrare, né per azzerarne l'MFA, né per modificarlo) e ogni
  `UPDATE`/`DELETE` su `app.superadmins` ha un `WHERE`.

### Aggiornamento di versione

1. Backup del database.
2. Nuova versione del core e della console.
3. Riavvio: le migrazioni partono da sole e sono solo in avanti.
4. Controllo di Sistema → Stato sistema e di una pagina per area.

Le migrazioni non si modificano mai dopo il rilascio: si aggiunge sempre una migrazione nuova.

<a id="chiave-segreti"></a>
### Chiave dei segreti: rotazione, pulizia, azzeramento

I segreti salvati nel database sono cifrati con la chiave dei segreti (`enc:v3:<n>:…`, dove `<n>`
è il numero della chiave in `app.secret_keys`). Le colonne cifrate sono elencate in **un solo
posto**, `crypto::SECRET_COLUMNS` in `core/src/crypto.rs`:

| Colonna | Cosa contiene | Se la chiave è persa (azzeramento) |
|---|---|---|
| `ai_connections.api_key` | chiave del fornitore AI di ogni azienda | svuotata: va reinserita |
| `superadmins.totp_secret`, `totp_pending` | MFA dei superadmin | tolto: si riattiva al prossimo accesso |
| `delivery_channels.value` | segreti dei canali di consegna (Twilio, Slack, relay) | riga eliminata: va reinserita |
| `webpush_vapid.private_enc` | chiave VAPID della notifica «Stai bene?» | coppia eliminata e rigenerata al primo uso; iscrizioni push dei telefoni eliminate (le app si riscrivono da sole) |
| `auth_providers.client_secret` | segreto del client Autentika di ogni azienda | svuotato: il login con Autentika non parte e dice «da riconfigurare»; va reinserito |
| `sessions.auth_id_token` | id_token di Autentika (serve solo a chiudere la sessione dell'IdP al logout) | messo a NULL |

Lo stesso elenco lo usano tutti e tre i punti che toccano i segreti:

- **Rotazione** (Sistema → Cifratura → Ruota): nuova chiave; `crypto_migrate` ricifra ogni colonna
  dell'elenco, riga per riga, con confronto-e-scambio (un valore salvato nel frattempo non viene
  sovrascritto).
- **Pulizia** (`secrets_sync`, ogni minuto): una chiave vecchia si elimina solo se nessuna colonna
  dell'elenco la usa più, e almeno 5 minuti dopo la rotazione (tempo per le altre istanze).
- **Azzeramento** (chiave persa, solo con la chiave bloccata): ogni colonna ha il suo trattamento
  (tabella sopra). Ogni tipo di segreto tolto va nel registro attività (`secrets_reset_cleared`).

Sono query di manutenzione di sistema su tutte le righe di tutte le aziende; l'SQL si costruisce
solo dai nomi costanti dell'elenco (un test controlla che siano identificatori semplici), mai da
dati dell'utente.

**Bug del 01/12/2026.** Prima l'elenco era ripetuto in tre punti e conosceva solo AI, MFA e
canali. Dopo una rotazione la chiave VAPID, il segreto del client Autentika e l'id_token restavano
con la chiave vecchia, che la pulizia eliminava dopo 5 minuti: la notifica push del «Stai bene?»
smetteva di funzionare. Ora:

- **Autoriparazione VAPID.** Se la chiave privata VAPID è cifrata con una chiave che non esiste
  più in `app.secret_keys`, il core genera una coppia nuova, elimina le iscrizioni push fatte con
  la vecchia chiave pubblica e lo scrive nel registro attività (`push_vapid_regenerated`) e nel
  log. Lo fa al primo uso e alla sincronizzazione di ogni minuto. Se la chiave dei segreti è solo
  **bloccata** (esiste, ma questo server non la apre) non rigenera nulla: basta sbloccarla.
- **App del lavoratore.** Se l'iscrizione del telefono è stata fatta con un'altra chiave pubblica
  e il permesso delle notifiche è già dato, l'app la rifà da sola, senza mostrare nulla.
- **Controllo statico** `qa/secret-columns-check.sh` (in `qa/run-all.sh`): ogni
  `secrets.encrypt(` nel core deve avere sopra il marcatore `// segreto: app.<tabella>.<colonna>`,
  la colonna deve essere nell'elenco e l'SQL che segue deve scrivere proprio lì. **Chi aggiunge un
  segreto nuovo** aggiunge la colonna a `SECRET_COLUMNS` (con il trattamento se persa) e il
  marcatore; altrimenti il controllo fallisce.
- **Prova** `qa/secret-key-e2e.sh`: ruota la chiave, fa partire la pulizia e verifica che chiave
  VAPID (notifica di prova firmata, stessa chiave pubblica), segreto del client Autentika e
  id_token restino leggibili; poi che con il segreto Autentika vuoto il login dica di reinserirlo.

### Problemi tecnici comuni

| Sintomo | Causa probabile | Cosa fare |
|---|---|---|
| Centrale in rosso «consegna simulata» | canali di consegna assenti | Superadmin → Sistema → Canali |
| Chiavi AI o canali «da reinserire» dopo un ripristino | chiave dei segreti bloccata sul server nuovo | Sistema → Cifratura → sblocca con la passphrase; se persa, **Azzera** e reinserisci |
| Un badge non si collega | IMEI sbagliato, server o porta sbagliati, IMEI in due aziende, modulo spento | scheda del badge → Collegamento → verifica; Sistema → Dispositivi rifiutati |
| Meteo vuoto | nessuna zona, fonte non scelta, o errore di MET Norway | Meteo → zone e fonte; l'errore è scritto sulla zona |
| MET Norway «ha rifiutato la richiesta» | manca il contatto dell'operatore | Superadmin → Parametri → «Contatto per il servizio meteo» (vale subito, senza riavvio) |
| La pianificazione non stima gli spostamenti | manca il deposito o le sedi non hanno posizione | Impostazioni della pianificazione; sedi |
| Interventi «non pianificati: nessuna squadra con la qualifica» | qualifica mancante o scaduta in tutte le squadre | aggiornare le qualifiche delle persone |
| «Login con Autentika non attivo» o «client non valido» | configurazione o segreto sbagliati | Superadmin → Login con Autentika → Verifica collegamento |
| «Login con Autentika da riconfigurare» | segreto del client perso con la chiave dei segreti (azzeramento) | Superadmin → Login con Autentika → reinserire il segreto del client e salvare |
| La notifica «Stai bene?» non arriva più ai telefoni | coppia VAPID persa | si ripara da sola (registro attività: `push_vapid_regenerated`); i telefoni si riscrivono all'apertura dell'app |
| L'app dell'operaio non mostra la giornata | interventi senza data o non assegnati a lui o alla sua squadra | assegnare con data e ora; verificare che sia nella squadra |
| Un utente è bloccato per qualche minuto | troppi tentativi di accesso sbagliati | attendere 5 minuti |

I problemi lato utente sono nel [manuale utente, capitolo 10](manuale-utente.md#cap10).

---

<a id="cap9"></a>
## 9. Documenti di dettaglio

L'indice completo per pubblico è in [README.md](README.md).

| Area | Documento |
|---|---|
| Schermate e uso quotidiano | [manuale-utente.md](manuale-utente.md) |
| Registro delle funzioni e delle decisioni | [manuale.md](manuale.md) |
| Configurazione guidata | [configurazione-guidata.md](configurazione-guidata.md) |
| Escalation e reperibilità | [escalation-manuale.md](escalation-manuale.md) |
| Dispositivi GPS e badge | [dispositivi-gps.md](dispositivi-gps.md) |
| Ronde | [ronde-manuale.md](ronde-manuale.md) |
| Lavoro sul campo: tipi di attività, mezzi, vincoli | [lavoro-campo-fase1.md](lavoro-campo-fase1.md) |
| Meteo operativo | [meteo-operativo.md](meteo-operativo.md) |
| Analisi e stime | [analisi-stime.md](analisi-stime.md) |
| Pianificazione automatica e pilota | [pianificazione-automatica.md](pianificazione-automatica.md) |
| App dell'operaio | [app-operaio.md](app-operaio.md) |
| Integrazioni | [integrazioni.md](integrazioni.md) |
| Autentika | [autentika-integrazione.md](autentika-integrazione.md) |
| IoT | [iot-nativo.md](iot-nativo.md) |
| Permessi e ruoli | [capability-layer.md](capability-layer.md) · [custom-roles.md](custom-roles.md) |
| Privacy e audit | [gdpr-privacy-audit.md](gdpr-privacy-audit.md) |
| Isolamento tra aziende | [sicurezza-isolamento-tenant.md](sicurezza-isolamento-tenant.md) |
| Glossario | [glossario.md](glossario.md) |

---

<a id="cap10"></a>
## 10. Passaggio di consegne per sviluppatori

### Struttura del repository

| Cartella | Contenuto |
|---|---|
| `core/` | il server Rust: `src/` per area (es. `planning.rs`, `weather.rs`, `autentika.rs`, `myday.rs`), `migrations/` numerate |
| `console/` | server Go e pagine statiche: `static/app.html` (console), `static/superadmin.html`, `static/worker/` (app dell'operaio), `static/i18n*.js` (traduzioni) |
| `qa/` | test end-to-end in bash (`*-e2e.sh`), `run-all.sh`, controlli statici, finti servizi esterni (`metno_mock.py`, `oidc_mock.py`) |
| `docs/` | documentazione (indice in [README.md](README.md)) |
| `.github/workflows/ci.yml` | CI: build, unit test, suite e2e del core |

### Build e test

- **Build:** `cd core && cargo build --release`; `cd console && go build`.
- **Unit test:** `cd core && cargo test`.
- **Test end-to-end:** con il core avviato in modalità di prova (`TEST_CLOCK=1 YW_SEED_DEMO=1`),
  dalla radice del repository `BASE=http://<core>:8080 MODE=core bash qa/run-all.sh`. Sono circa
  150 suite. `silence-shift-e2e.sh` è instabile solo dentro la regressione completa: da sola
  passa.
- **Suite saltate (02/12/2026).** Una suite che non può girare nell'ambiente attuale scrive
  `SKIP: <motivo>` ed esce 0; `run-all.sh` la conta come **SKIP**, non come passata. Succede con il
  core senza `TEST_CLOCK=1` (`diary-maintenance`, `escalation-personal-delay`, `iot-alerts`,
  `iot-monitor`, `immobility`; in `gps-isolation` si salta solo la parte del controllo di silenzio),
  senza `YW_METNO_URL=http://127.0.0.1:18098` (`metno`: altrimenti scaricherebbe dal vero MET Norway)
  e con un receiver degli avvisi già attivo su :18099 senza `YW_ESC_SINK_LOG` che indichi il suo
  registro (`ywalert-delivery`). Per farle girare tutte: core avviato con `TEST_CLOCK=1` e
  `YW_METNO_URL`, e `YW_ESC_SINK_LOG` esportato prima di `run-all.sh`.
- **Ripetibilità:** le suite chiudono gli allarmi che aprono (es. `sensor-rules`): le regole dei
  sensori uniscono le segnalazioni a un allarme ancora aperto con la stessa chiave, quindi un
  allarme lasciato aperto falserebbe l'esecuzione successiva.
- **Controlli statici**, da far passare prima di ogni commit:

| Script | Cosa controlla |
|---|---|
| `qa/handler_guards.py` | ogni rotta controlla modulo e permesso |
| `qa/owner_pool_audit.py` | ogni query privilegiata filtra per azienda |
| `qa/console-syntax.sh` | sintassi delle pagine |
| `qa/glossary-check.py` | nomi vecchi vietati, es. «giro» al posto di «ronda» |
| `qa/real-superadmin-check.sh` | nessun test usa l'account superadmin vero: le suite entrano con quello di QA ([dettagli](#superadmin-test)) |

### Regole del progetto

- **Documentazione nello stesso commit del codice.**
- **Migrazioni:** mai modificate dopo l'applicazione; una nuova migrazione per ogni cambiamento.
  Quelle che aggiungono riferimenti rigenerano il controllo «stesso tenant» (vedi le ultime).
- **Isolamento:**
  - le query sul pool privilegiato hanno sempre `tenant_id`, oppure una voce motivata in
    `qa/owner_pool_allow.txt`;
  - le query normali passano da `db::begin_tenant` (Row Level Security).
- **Orologio:** il tempo di dominio è `st.clock.now()` (controllabile nei test); l'orologio di
  sistema solo per cache e servizi esterni.
- **Interfaccia comprensibile:** mai codici grezzi; nomi chiari e una spiegazione. I testi nuovi
  vanno tradotti in inglese (`console/tools/i18n/`: `extract.py`, poi `build.py --missing` e
  `build.py`).
- **Moduli:** ogni funzione nuova appartiene a un modulo, registrato in `modules_catalog` (con una
  migrazione) e nel `Manifest` di `core/src/modules.rs`. Le dipendenze sono dichiarate lì.
- **Connessioni esterne:** solo quelle del §1; ogni nuova va decisa dal PO.

### Stato e cose aperte (26/11/2026)

- **Fatto per il lavoro sul campo**, a partire dal caso Idealverde:
  - fasi 1–6: vincoli, integrazioni, analisi, meteo, pianificazione automatica, pilota;
  - app dell'operaio M1 con la nuova interfaccia;
  - login con Autentika in prova.
- **Da fare:**
  - app dell'operaio M2–M4;
  - fasi A2–A5 di Autentika: allineamento utenti, licenze, migrazione, chiamate all'AI;
  - import dei dati reali di Idealverde;
  - pianificazione per singola persona e con i turni;
  - rilettura madrelingua dell'inglese;
  - stabilizzazione di `silence-shift`;
  - test reale del badge GH-5200;
  - build di rilascio.
- Piano e decisioni del caso Idealverde:
  [analisi-miglioramento-yw.md](analisi-miglioramento-yw.md) e i documenti di fase in §9.
