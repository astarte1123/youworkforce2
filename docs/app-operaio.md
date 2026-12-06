# App dell'operaio per il lavoro sul campo

L'app del lavoratore (PWA in `console/static/worker/`, installabile su Android e iPhone) diventa
lo strumento di chi va in campo. Deve dire cosa fare, in che ordine, dove, con cosa e con che
tempo. Vale per Idealverde e per qualsiasi tenant con lavori simili (manutenzione del verde,
impianti, pulizie): le sezioni compaiono secondo i moduli attivi.

## Piano

| Fase | Contenuto | Stato |
|---|---|---|
| M1 | «La mia giornata» e nuova interfaccia a schede (Oggi, Mappa, Interventi, Ronde, Note secondo i moduli): interventi propri e della squadra in ordine, spostamenti, squadra e assenti, mezzi da ritirare, meteo per sede e fascia con gli avvisi, percorso della giornata in Maps, prossima giornata, copia senza rete | **fatta (26/11/2026)** |
| M2 | Scheda intervento completa; «Segnala problema / lavoro extra» con foto (diventa una richiesta per il pianificatore); foto prima e dopo | **fatta (04/12/2026)** |
| M3 | Cambi di programma: riquadro «Il tuo programma è cambiato» in app, etichette CAMBIATO/NUOVO, notifica push «programma cambiato», in console chi ha visto | **fatta (05/12/2026)** |
| M4 | Caposquadra (avvia, chiude e segna le presenze per la squadra) e uso offline completo con coda delle azioni | **fatta (05/12/2026)**: modalità e ruoli delle squadre, azioni ripetibili dalla coda, presenze e ore, app con le modalità di squadra, coda delle azioni senza rete, console (modalità, ruoli, presenze) |

Restano da decidere con il PO:

- quali lingue oltre a italiano e inglese;
- un'app da store, solo se servono funzioni che il browser non dà.

## Nuova interfaccia (26/11/2026, dal mockup approvato)

Mockup: https://claude.ai/artifact/NwURQquv2fVC4f6KwpUmZy (giardiniere: Oggi, Mappa, Scheda;
guardia: Ronde e Sicurezza).

L'app si compone dai moduli attivi.

- **Barra in basso:** Oggi sempre; Mappa e Interventi con Interventi; Ronde con `giri`; Note con
  `workforce` o `interventi`. Senza almeno due voci non c'è barra.
- **Oggi:**
  - SOS (`loneworker`);
  - meteo «qui» (`meteo`): zona del deposito della squadra, altrimenti di quello generale o della
    prima sede; riepilogo e striscia oraria, sempre di oggi;
  - turno (`workforce`);
  - «Adesso» con il passo successivo (arrivato → inizia → completa);
  - sequenza della giornata;
  - check-in e posizione (`loneworker`); turni pianificati.
- **Giornata vuota:** se oggi non ci sono interventi si apre da sola la prossima giornata; se è vuota
  anche quella, resta oggi.
- **Mappa:** Leaflet servito dal server (nessun CDN) con lo sfondo impostato dal superadmin in
  Parametri → Mappe e indirizzi (predefinito nessun servizio esterno: sfondo neutro), come la console. Deposito, tappe numerate, percorso, posizione
  del telefono, scheda della tappa.
- **Icone:** disegnate, niente emoji per il meteo. Tema chiaro e scuro dai token di `app.css`.
- **Cosa non cambia:** tutte le funzioni di prima (SOS, check-in, posizione, «Stai bene?», turni,
  esecuzione, ronde, note, bozze senza rete) restano e scrivono negli stessi contenitori.
- Cache dell'app `yw-shell-v12`.

`GET /api/my/day` restituisce anche `here` (zona, riepilogo, fasce orarie).

## M1 — La mia giornata

`GET /api/my/day?date=YYYY-MM-DD` oppure `?next=1` (prossima giornata con interventi, entro 14
giorni). Data ammessa: da 14 giorni prima a 14 giorni dopo oggi. Codice `core/src/myday.rs`, test
`qa/myday-e2e.sh`.

- **Interventi:** quelli assegnati all'utente o a un suo gruppo, nel giorno (ora del tenant),
  ordinati per orario. Esclusi gli annullati. Per ognuno:
  - orario, durata, tipo e quantità;
  - sede con indirizzo, note e finestre di accesso, cliente, istruzioni, stato;
  - mezzi prenotati (modulo Mezzi);
  - meteo della sede nella fascia e avvisi del tipo di attività (modulo Meteo).
- **Spostamenti:** stesso modello della pianificazione automatica, cioè linea d'aria × fattore /
  velocità + sistemazione. Si parte dal deposito della squadra, altrimenti da quello del tenant; si
  passa per le tappe e si conta il rientro. Il totale comprende il rientro.
- **Squadra:** membri dei gruppi «squadra» dell'utente, con chi è assente quel giorno.
- **Mezzi da ritirare:** tutti quelli prenotati sugli interventi della giornata, una volta sola.
- **Meteo:** riepilogo della giornata per zona delle sedi visitate.
- **Percorso della giornata:** link di Google Maps deposito → tappe → deposito.

Nell'app, in alto, le schede **Oggi** e **Prossima giornata**. La giornata scaricata resta in
memoria sul telefono e si vede anche senza rete, con l'avviso. Ogni operaio vede solo la propria
giornata e quella delle proprie squadre.

**Verifica su Idealverde:** Simone Gallo (Squadra Nord), lunedì 30/11.

- 3 interventi in ordine, 8 h di lavoro, 1 h 31 min di spostamento (28,6 km).
- Meteo di Milano Centro e Nord e Sud-Ovest; squadra di 8; Furgone FV 101 da ritirare al deposito;
  note di accesso.
- L'app mostra il problema del piano attuale: l'intervento 3 inizia prima che finisca il 2.

**Stato nella scheda dell'intervento (04/12/2026).** La scheda mostra lo stato vero dell'intervento
(«Assegnato», «In corso», «Completato»). Prima diceva sempre «da fare»: l'app ridefiniva la funzione
comune delle etichette di stato con una sua versione per la riga della giornata. Ora quella si chiama
`dayStepLabel` e `qa/console-syntax.sh` segnala ogni funzione di `app.js` ridefinita da una pagina,
salvo quelle volute elencate nel controllo (`sessionExpired` dell'app, che chiude anche SOS e battito).

## M2 — Scheda completa, foto prima e dopo, segnalazioni dal campo (04/12/2026)

Progetto: `docs/superpowers/specs/2026-12-04-app-operaio-m2-design.md`; bozza grafica approvata
(foto: opzione B) https://claude.ai/artifact/J1SubivhucGEqAyPVQJqK3. Prove `qa/field-issues-e2e.sh`.

- **Scheda completa:** aperta dalla giornata, la scheda mostra anche orario e durata, attività e
  quantità, cliente, mezzi, «Con te» (i colleghi della squadra, col nome; `GET /api/my/day` dà ora
  `name` per ogni membro) e il meteo della fascia con gli avvisi. Ordine: cosa e quando → dove →
  istruzioni → arrivo e avvio → foto → segnalazioni → rapporto.
- **Foto del lavoro (opzione B):** due riquadri affiancati, PRIMA (ultima foto, quante, «Aggiungi»)
  e DOPO (vuoto: «Scatta la foto dopo», con il suggerimento «Prima di inviare il rapporto»), poi la
  riga «Durante e altre foto» con «+ Altra foto». Si possono scattare anche prima di «Avvia lavoro».
  Ogni foto porta la fase (`phase=prima|durante|dopo` su `POST /api/orders/:id/attachments`); le foto
  caricate prima di M2 finiscono tra le «altre». A intervento chiuso le foto si vedono ma non cambiano.
  Senza rete le foto vanno nella coda delle azioni del telefono (M4, tappa 5).
- **Segnala problema / lavoro extra:** pulsante sempre visibile (non sugli annullati). Foglio con
  tipo (Problema / Lavoro extra, con una riga di spiegazione), descrizione obbligatoria con dettatura,
  urgenza normale o urgente, foto. «Invia al pianificatore» crea una **richiesta** (`POST
  /api/orders/:id/issues`, poi le foto su `/api/requests/:id/attachments`): l'operaio non fa il lavoro
  extra finché il pianificatore non lo programma. Senza rete la segnalazione con le foto va nella coda
  delle azioni (M4, tappa 5); il testo di un foglio chiuso senza inviare resta come bozza
  (`yw_issue_draft_<intervento>`, cancellata all'uscita). Sotto il pulsante le segnalazioni
  dell'intervento, anche dei colleghi (`GET /api/orders/:id/issues`), con chi e quando, lo stato in
  parole (Inviata, Presa in carico, Diventata un intervento, Chiusa) e le foto; chi ha segnalato
  toglie una sua foto finché la richiesta è «Inviata».
- **Console:** la pagina «Richieste» la vedono chi pianifica (`plan`) e chi vede tutti gli interventi
  (`orders.view_all`), solo per le proprie sedi. Filtro Dal campo / Dal cliente, etichetta «DAL
  CAMPO», tipo, chi, intervento d'origine, foto; numero delle nuove accanto alla voce di menu.
  «Crea intervento» porta sede, cliente, «Segnalato da … durante … del …» nelle istruzioni e le foto
  come «prima»; «Archivia senza intervento» è lo stato «chiusa» di sempre. La scheda dell'intervento
  mostra le foto in Prima / Dopo / Durante e altre e le «Segnalazioni dal campo».
- **Fuori da M2:** prima e dopo nel PDF per il cliente (oggi non esiste un PDF del rapporto
  d'intervento: funzione nuova, da decidere).

## M3 — Cambi di programma (05/12/2026)

Progetto `docs/superpowers/specs/2026-12-05-app-operaio-m3-design.md`; bozza grafica approvata
(**opzione 1 «Riepilogo in cima»**) https://claude.ai/artifact/FiaGTC8bqaxUmo5rtQz25T. Decisione PO
05/12: la notifica push vale anche per «programma cambiato». Prove `qa/field-changes-e2e.sh`.

- **Registro** (mig 0204): un trigger su `app.work_orders` scrive `app.work_order_changes` per ogni
  via di modifica (console, assegnazioni, annullamento, pianificazione automatica, manutenzioni,
  integrazioni). Contano giorno/orario, sede, istruzioni, attività/quantità, persona o squadra,
  annullamento; non contano titolo, priorità, avanzamento dell'operaio, rapporto, foto. I destinatari
  (persona + membri dei gruppi assegnati) si fissano al momento del cambio: chi entra dopo in squadra
  non riceve i cambi già fatti. Chi ha cambiato: `db::begin_tenant_by` (`yw.actor`); l'anonimizzazione
  imposta `yw.change_kind='sistema'` e non registra.
- **Operaio**: `GET /api/my/changes` (cambi non visti fusi per intervento: prima = il valore già
  visto, dopo = lo stato attuale; tipi cambiato/nuovo/tolto/annullato; solo da oggi a 14 giorni),
  `POST /api/my/changes/seen` (`{"all":true,"as_of":…}` o `{"order_ids":[…]}`; `as_of` viene da
  `GET /api/my/changes`: «Ho visto» non segna i cambi arrivati mentre l'operaio guardava), `change` su
  ogni intervento di `GET /api/my/day` (se i cambi non si leggono la giornata si apre lo stesso, senza
  segni). Chi esce dalla squadra non vede i cambi fatti dopo sugli interventi della squadra. Il testo
  si compone nell'app (IT/EN) dalle parti strutturate.
- **Console**: `GET /api/orders/:id/changes` → cambi con chi li ha fatti e, per persona, visto
  alle / non ancora e notifiche attive. Solo per chi pianifica o vede tutti gli interventi.
- **Notifica**: ciclo proprio in `core/src/field_changes.rs` (`push_loop`, sorvegliato in `main.rs`,
  separato da allarmi, escalation e dispositivi): ogni 20 s, a ogni persona il cui ultimo cambio ha
  più di 60 s (raggruppa la pianificazione automatica; i cambi di altri non la trattengono) e che ha
  cambi non visti, una push `{"k":"programma"}`. I cambi si prendono con un solo `UPDATE … RETURNING`:
  con più core ogni cambio si notifica una volta. Un errore del database sullo stato del modulo non
  scarta nulla (si riprova al giro dopo). Nelle ore di silenzio aspetta; con il parametro spento i cambi restano solo in app;
  con Interventi spento i cambi in attesa si scartano. La push si iscrive se è attivo Interventi o il
  modulo del «Stai bene?»: i due usi non dipendono l'uno dall'altro (`webpush::push_uses`).
- **App**: riquadro in cima a «Oggi» con «Ho visto», etichette nella sequenza, la scheda aperta
  segna visti i suoi cambi; si aggiorna al ritorno in primo piano e all'arrivo della notifica. Cache
  del service worker `yw-worker-rt-v4`.

## M4 — Caposquadra, presenze e senza rete (fatta, 05/12/2026)

Progetto `docs/superpowers/specs/2026-12-05-app-operaio-m4-design.md`, piano
`docs/superpowers/plans/2026-12-05-app-operaio-m4.md`. Prove `qa/team-presence-e2e.sh`.

### Modalità e ruoli (tappa 1)

- **Come lavorano le squadre** (Parametri → Interventi, `campo.modo_squadre`, modulo Interventi): vale solo
  per gli interventi **di squadra** (assegnati a un gruppo e a nessuna persona). «Come oggi» (predefinito:
  nessuna azienda cambia finché l'admin non sceglie) = chiunque della squadra registra arrivo, avvio e
  chiusura; «Un telefono per squadra» = arrivo, avvio e chiusura solo di chi guida; «Ognuno il suo
  telefono» = avvio e chiusura solo di chi guida, l'arrivo resta di ognuno (sarà la sua presenza).
- **Ruolo nella squadra** (mig 0206, `app.user_group_members.role`): caposquadra, vice o membro
  (predefinito). Al più un caposquadra e un vice per squadra (indici unici nel DB): un secondo dà 409
  «La squadra ha già un caposquadra». `POST /api/user-groups/:id/members/:uid/role {"role"}` (permesso
  «gestire gli utenti», modulo Interventi acceso; registro attività `group_member_role` con prima/dopo).
- **Chi guida** (`core/src/teams.rs`, calcolato e mai salvato): il caposquadra se non è assente, altrimenti
  il vice se non è assente, altrimenti **nessuno = chiunque della squadra** (la squadra non si blocca mai).
  Le assenze (`app.worker_absences`) si leggono all'ora dell'azione; il ruolo com'è adesso. Chi è
  disattivato o anonimizzato non guida. Il pianificatore (sedi permesse) può sempre tutto, come prima.
- **Rifiuti**: `order_start` e `order_complete` (e `order_arrive` solo in «Un telefono per squadra»)
  chiamano `may_lead` dopo il controllo di sempre (`order_edit_allowed`); chi non guida riceve 403 con
  il nome di chi guida, es. «Arrivo, avvio e chiusura di questo intervento li registra il caposquadra,
  Marco Bianchi, dal suo telefono». Interventi di una persona sola: invariati.
- **Elenco gruppi** (`GET /api/user-groups`): per membro `name`, `role` e `absent_kind` (ferie, malattia,
  permesso, assenza o nulla: assenza di oggi nel fuso dell'azienda); per gruppo `lead`
  (`{"user_id","name","anyone"}`: chi guida adesso; nullo con Interventi spento).
- **Schema già pronto per le tappe successive** (mig 0206): `app.work_order_presence` (tratti di
  presenza, al più uno aperto per intervento e persona), `app.client_actions` (azioni dal telefono già
  applicate, per i doppioni della coda senza rete), entrambe con isolamento per azienda e riferimenti
  solo alla propria azienda; la vista `app.work_hours` prende una riga «intervento» per ogni tratto chiuso
  degli interventi di squadra completati (gli interventi di una persona restano come prima).

### Azioni ripetibili dalla coda del telefono (tappa 2)

Lato server della coda senza rete (l'app la userà nella tappa 5; oggi console e app mandano ancora la
`version` e funzionano come prima).

- **Chiave d'azione** (`client_key`, da 1 a 200 caratteri, unica per persona; altrimenti 400): accettata da
  arrivo, avvio, chiusura, rapporto (`POST /api/orders/:id/{arrive,start,complete,report}` nel corpo; l'arrivo
  ha ora un corpo facoltativo `{client_key?, at?}`, vuoto o `{}` come prima), segnalazione
  (`POST /api/orders/:id/issues` nel corpo) e foto (`POST /api/orders/:id/attachments` e
  `POST /api/requests/:id/attachments` in query, con `at` facoltativo per l'ora dello scatto). Il server
  ricorda l'esito delle azioni **riuscite** in `app.client_actions` (per azienda e persona): uno stesso invio
  ripetuto riceve **lo stesso JSON** senza rifare nulla (una foto, una segnalazione, minuti del rapporto
  aggiunti una volta, una riga nel registro attività), anche se nel frattempo l'intervento è passato ad altri o il
  modulo è stato spento (era già applicata: la risposta era solo andata persa). I rifiuti non si ricordano: un
  nuovo invio li rivaluta. La chiave si prende **nella stessa transazione dell'effetto** (riga provvisoria in
  `app.client_actions`, poi la risposta finale, confermate insieme all'effetto): due invii contemporanei con la
  stessa chiave si mettono in fila e il secondo riceve l'esito del primo; un rifiuto o un errore annullano anche
  la chiave. Assegna e annulla del pianificatore non accettano chiavi (versione sempre obbligatoria).
  Pulizia dopo 7 giorni, azienda per azienda, ogni ora dal ciclo della notifica dei cambi
  (`teams::purge` da `field_changes::push_loop`).
- **Ora del telefono** (`at`, facoltativa): vale se non è più di 2 minuti nel futuro e non più vecchia di 24 ore
  rispetto all'orologio di dominio (`st.clock`); altrimenti vale l'ora del server e la risposta porta
  `"time_corrected": true`. Con questa ora si scrivono inizio lavoro (`work_started_at`), arrivo
  (`arrived_at`), chiusura (`completed_at`), firma del rapporto e ora della segnalazione, e si controlla
  **chi guida** (assenze a quell'ora: il vice che ha chiuso mentre il caposquadra era assente non viene
  rifiutato quando la chiusura arriva più tardi).
- **Versione dell'intervento**: senza chiave resta obbligatoria (mancante = 400 «Manca la versione
  dell'intervento: ricarica la scheda»; diversa = 409 come prima). Con la chiave non si confronta: un ritocco
  del pianificatore non butta il lavoro fatto senza rete. Se l'intervento è già nello stato richiesto o più
  avanti (avviato → chiuso), la risposta è `{"ok":true,"state":…,"already":true}` (due telefoni che chiudono
  lo stesso intervento: il secondo non riceve un errore, una sola chiusura e una sola riga di registro).
  Altrimenti 409 in parole: «L'intervento è stato annullato dal pianificatore: azione non applicata», «…è già
  stato chiuso…», «…non è nello stato giusto per questo passo…».
- **Arrivo**: risponde con l'ora d'arrivo che resta (la prima, un secondo arrivo non la sposta). Intervento
  annullato o non ancora assegnato → 409 in parole («…annullato dal pianificatore: azione non applicata»),
  anche senza chiave; intervento già chiuso → `already:true`.
- Registro attività: `order_start` (nuovo), `order_complete` e `order_arrive` con l'ora dell'azione e
  `time_corrected`.

### Presenze e ore (tappa 3)

Solo sugli interventi **di squadra** (altrimenti 409 «Le presenze si segnano solo sugli interventi di una
squadra»), tutto sotto il modulo Interventi (spento = 403). Una riga di `app.work_order_presence` per
**tratto** (entrata → uscita): chi esce e rientra ha più tratti, le pause non contano.

- **La propria presenza** `POST /api/orders/:id/presence {"action":"in"|"out", at?, client_key?}`
  («Sono arrivato» / «Vado via»). «in» solo con «Ognuno il suo telefono» (nelle altre modalità 409: le segna
  chi guida) e solo dai membri attuali della squadra (altrimenti 403), su interventi assegnati o in corso; con
  un tratto già aperto 409 «Sei già segnato come presente…»; un'entrata che cade dentro un tratto già segnato
  409 «…si sovrappone…». Il **primo** «in» della squadra vale anche come arrivo dell'intervento
  (`arrived_at`, la prima ora resta). «out» chiude il tratto aperto (uscita non prima dell'entrata, altrimenti
  400); vale anche per chi nel frattempo è stato tolto dalla squadra. Un'uscita fatta senza rete prima della
  chiusura e arrivata dopo accorcia il tratto chiuso dalla chiusura all'ora dell'uscita, ma solo se il tratto è
  suo (non segnato né corretto da chi guida o dal pianificatore); altrimenti a intervento chiuso risponde
  `already:true`. Su un tratto segnato o corretto da un altro («Segna per lui») la propria uscita scrive solo
  l'ora: il tratto resta «corretto da» chi l'ha segnato. Ora del telefono e chiave d'azione come nella tappa 2.
  Registro attività `presence_in` / `presence_out`.
- **Un posto alla volta** (revisione finale, F2): quando a una persona si apre un tratto (propria entrata,
  arrivo o avvio che aprono la presenza, «Chi c'era» / «Segna per lui» con l'uscita vuota), i suoi tratti
  ancora aperti su **altri** interventi dell'azienda, cominciati entro quell'ora, finiscono a quell'ora (stessa
  transazione). Un tratto aperto altrove cominciato dopo resta com'è (un'entrata vecchia arrivata in ritardo
  dalla coda non lo cancella). Alla **chiusura** di un intervento, chi è ancora presente esce all'ora di
  chiusura o, se prima, all'inizio del suo tratto successivo su un altro intervento: le ore non contano mai
  due volte (es. A chiuso alle 17:00 dall'ufficio, la squadra su B dalle 10:00 → su A escono alle 10:00).
- **Arrivo arrivato tardi dalla coda** (decisione PO 06/12, `fit_presence`): un'entrata vecchia non finisce né
  dentro né sopra un tratto già segnato altrove. Se a quell'ora la persona era già su un altro intervento
  (tratto chiuso che copre l'ora, segnato da chi guida o dall'ufficio), il tratto comincia quando l'ha lasciato;
  se dopo quell'ora comincia un suo tratto su un altro intervento, il nuovo tratto finisce lì (nasce già chiuso).
  Esempi: segnato su E 7:30-10:00, «Sono arrivato» su F delle 8:00 arrivato tardi → su F dalle 10:00; segnato
  su G dalle 11:00, «Sono arrivato» su H delle 10:30 arrivato tardi → su H 10:30-11:00. Vale per «Sono
  arrivato», arrivo e avvio che aprono la presenza; l'ora d'arrivo dell'intervento è l'inizio del tratto.
- **Dentro le rotte di sempre**: con «Ognuno il suo telefono» l'arrivo (`/arrive`) di un membro apre anche la
  sua presenza; l'avvio di chi guida senza presenza aperta gliene apre una dall'ora di avvio (nelle altre
  modalità l'avvio non apre presenze); la **chiusura** (ogni modalità, anche se la modalità è cambiata a metà
  giornata) chiude i tratti ancora aperti all'ora di chiusura (mai prima della loro entrata). Tutto nella stessa
  transazione del cambio di stato. L'ora di chiusura non va mai prima dell'avvio del lavoro
  (`completed_at = GREATEST(work_started_at, ora dell'azione)`, F5: con l'ora del telefono indietro la chiusura
  arrivata dalla coda vale all'ora d'avvio).
- **Elenco** `GET /api/orders/:id/presences` → `{"team":true,"people":[{"user_id","name","role","absent",
  "intervals":[{"id","in_at","out_at","corrected","set_by_name"}]}],"can_edit":bool}`: membri attuali della
  squadra più chi ha una presenza; `absent` = assente adesso. Lo leggono la squadra, chi guida e chi vede
  l'intervento in console (pianificatore, sedi permesse); altre squadre 403, altre aziende 404. Intervento di
  una persona: `{"team":false,"people":[],"can_edit":false}`.
- **Segnare e correggere** `PUT /api/orders/:id/presences {"people":[{"user_id","intervals":[{"in_at","out_at"}]}],
  at?, client_key?}`: sostituisce i tratti delle persone elencate (lista vuota = non c'era; le altre restano
  come sono). Lo fanno chi guida all'ora dell'azione (o chiunque della squadra se nessuno guida) e il
  pianificatore; gli altri 403 «Le presenze della squadra le segna chi guida, …». Con **«Come oggi»** le
  presenze sono solo dell'ufficio (F1): la squadra, chi guida compreso, riceve 403 «Con «Come oggi» le presenze
  le segna l'ufficio» e `can_edit` è falso; il pianificatore sì. Persone ammesse: membri
  attuali e chi ha già una presenza sull'intervento (altrimenti 403). Controlli (400): uscita non prima
  dell'entrata, niente orari oltre 2 minuti nel futuro (orologio di dominio), tratti della stessa persona non
  sovrapposti, al più un tratto aperto (l'ultimo); chi non è il pianificatore non segna entrate più di 12 ore
  prima dell'inizio previsto dell'intervento (o della sua creazione, se non è in calendario): 400 «L'entrata
  non può essere più di 12 ore prima dell'inizio previsto dell'intervento» (F1); il limite vale solo per i tratti aggiunti o cambiati: un tratto già salvato (es. dall'ufficio) rimandato uguale non blocca il salvataggio. A intervento già chiuso un
  elenco con qualcuno ancora presente (uscita vuota, es. «Conferma e chiudi» di un secondo telefono arrivato
  dopo la chiusura di un collega) → 409 «L'intervento è già chiuso: segna anche l'uscita» (F3). I tratti rimasti uguali non si
  toccano; quelli nuovi di un altro sono **corretti** (`corrected`, «corretta da <nome>»). Ogni cambio va nel
  registro attività `presence_correct` con prima e dopo per persona.
- **Dopo la chiusura** (eccezione dichiarata al blocco degli interventi chiusi, CA-13): chi guida corregge fino
  alla fine del giorno di chiusura nel fuso dell'azienda, contata sull'ora di adesso dell'orologio di dominio
  (non sull'ora mandata dal telefono: una correzione fatta senza rete il giorno di chiusura e arrivata il giorno
  dopo è rifiutata), poi 403 «Dopo il giorno di chiusura le presenze le corregge l'ufficio»; il pianificatore
  sempre. Chi guida si determina invece all'ora dell'azione. Interventi
  annullati: niente correzioni.
- **Ore**: `app.work_hours` prende una riga «intervento» per ogni tratto chiuso degli interventi di squadra
  completati (fatturabile come oggi), nessuna riga dell'intervento senza persona e nessuna doppia; i tratti
  lunghi zero (es. chiusura con un'ora del telefono precedente all'entrata) non contano (mig 0207, come già
  turni e presenze di cantiere). Le correzioni cambiano subito le ore.

### L'app: modalità di squadra e presenze (tappa 4)

Mockup scelti dal PO: «Telefono del caposquadra», «Presenze · Opzione 1» (elenco con orari), «Telefono di un
altro della squadra», «Operaio · la mia presenza», «Caposquadra · presenze della squadra».

- **`GET /api/my/day`** dà in più `team_mode` (`come_oggi` | `telefono_squadra` | `ognuno`); nei membri di
  `teams` anche `id`, `role` (caposquadra, vice, membro) e `absent_kind` (motivo dell'assenza del giorno o
  nullo; `absent` resta); su ogni intervento **di squadra** `team_id`, `lead` (`{"name","me","anyone","role"}`:
  chi guida adesso, per un altro giorno all'inizio dell'intervento; `anyone` = oggi non guida nessuno, può
  chiunque della squadra), `my_presence` (`{"open_in","minutes","last_out"}`: entrata del tratto aperto,
  minuti dei propri tratti con quello aperto contato fino a adesso, ultima uscita) e `present_count` (persone
  con almeno un tratto sull'intervento). Sugli interventi di una persona questi campi sono nulli.
- **Testata**: con «Un telefono per squadra» o «Ognuno il suo telefono» la pillola della squadra ha due righe,
  squadra sopra e ruolo sotto («Caposquadra», «Vice caposquadra»): il ruolo non si tronca a 390 px.
- **«Come oggi»**: schermate identiche a prima (nessun «La mia presenza», «Chi c'è oggi», «Presenze della
  squadra»; testata senza ruolo).
- **«Un telefono per squadra»**, chi guida: «Siamo arrivati» → «Inizia il lavoro» → «Completa»; riga «Chi c'è
  oggi · 3 di 4» (presenti = persone con una presenza salvata, altrimenti i non assenti) con l'assente del
  giorno («Anna Riva in ferie»). La riga apre **«Chi c'era»**: una riga per persona (presenze di
  `GET /api/orders/:id/presences`), spunta per i presenti (gli assenti tolti), orario precompilato
  dall'arrivo dell'intervento («9:02 – adesso»; con presenze già salvate quelle). Tocco sull'orario →
  Entrata/Uscita (uscita vuota = ancora qui). **Un solo modo di chiudere** per chi guida: «Completa» nella
  scheda «Adesso», «Chi c'è oggi» e «Invia rapporto» nella scheda dell'intervento (che prima salva il rapporto)
  aprono tutti «Chi c'era», con l'**esito** scelto nel rapporto (altrimenti quello della bozza, altrimenti
  «completato»), mostrato come «Esito alla chiusura». «Conferma e chiudi l'intervento» (intervento in corso) =
  `PUT /presences` con l'uscita **vuota** per chi è ancora lì, poi `POST /complete` con l'esito (dalla tappa 5
  con la chiave d'azione invece della versione): le uscite le scrive il server all'ora della chiusura (nessun orario del telefono nel futuro).
  Se la chiusura non riesce la finestra resta aperta con il motivo del server («Presenze salvate, ma
  l'intervento non è chiuso: …») e le presenze restano aperte. «Salva senza chiudere» (o «Salva le
  presenze» prima dell'avvio) = solo il `PUT`.
- **Correzioni dopo la chiusura** (scelta PO 1A, entrambe le modalità): per chi guida, la scheda di un
  intervento di squadra chiuso oggi (tocco sulla riga nella giornata) ha **«Correggi le presenze»** → la stessa
  finestra in sola correzione («Salva le correzioni», ogni presenza con l'uscita; chi si aggiunge esce
  all'ultima uscita segnata). Dopo il giorno di chiusura il server risponde 403 «Dopo il giorno di chiusura le
  presenze le corregge l'ufficio» e la finestra lo mostra. Con «Come oggi» il pulsante non c'è; la finestra di correzione si apre solo se `GET …/presences` risponde `can_edit`, altrimenti mostra il motivo in parole e non apre l'elenco. Chi non
  guida: nessun pulsante di arrivo, avvio, chiusura; «Arrivo, avvio, chiusura e presenze li registra Marco
  Bianchi (caposquadra).» e «Apri la scheda»; nella scheda spariscono «Registra arrivo», «Avvia lavoro» e
  «Invia rapporto» (bozza del rapporto, foto, note e segnalazioni restano).
- **«Ognuno il suo telefono»**, chi non guida: riquadro «La mia presenza» con «Sono arrivato» / «Sei qui dalle
  9:05» + «Vado via» (`POST /presence`), dopo l'uscita «Sei andato via alle … · oggi qui …»; nella sequenza
  «sei qui dalle …»; avvio e chiusura spariscono (anche dalla scheda). Chi guida: «Sono arrivato» (la sua
  presenza) → «Inizia il lavoro» → «Chiudi l'intervento» (apre la scheda; «Alla chiusura chi è ancora qui
  esce alla stessa ora») e il riquadro **«Presenze della squadra»**: «Qui dalle …» / tratti «9:04 – 10:15» /
  «Non ha segnato l'arrivo» con **«Segna per lui»** (entrata adesso) / «Assente · ferie»; «corretta da
  <nome>» sui tratti corretti; tocco su una persona = Entrata/Uscita del suo ultimo tratto (`PUT /presences`
  di quella persona, gli altri tratti uguali).
- Le azioni passano da una funzione ciascuna (`actArrive`, `actStart`, `actComplete`, `actPresence`,
  `actPresences`): la coda senza rete (tappa 5) ne cambierà solo il trasporto. I rifiuti del server (403/409)
  si mostrano con il loro messaggio. Testi IT + EN; cache del service worker `yw-worker-rt-v5`.
- Prove: `qa/myday-e2e.sh` (campi nuovi, 29 controlli) e giro cliccato a 390 px delle tre modalità
  (scratchpad `m4giro/worker-giro.cjs`, 55 controlli: anche chiusura non riuscita, esito del rapporto, correzioni
  dopo la chiusura e il giorno dopo, testata a 390 px, inglese e comandi ≥ 44 px).

### L'app senza rete: coda delle azioni (tappa 5)

Mockup scelto dal PO: «Senza rete · Opzione 1» (fascia arancione, riquadro «Da inviare», riquadro rosso «Non
applicata» con «Ho capito»). Tutto in `console/static/worker/index.html`.

- **Cosa passa dalla coda** (`qSend(kind, req)`): arrivo (`arrivo`), avvio (`avvio`), chiusura (`chiusura`),
  rapporto inviato con «Invia rapporto» (`rapporto`), propria presenza (`presenza`), presenze di «Chi c'era»,
  «Segna per lui» e correzioni (`presenze`), foto dell'intervento (`foto`) e segnalazioni con le loro foto
  (`segnalazione`). Le funzioni `actArrive`, `actStart`, `actComplete`, `actPresence`, `actPresences` ne cambiano
  solo il trasporto. **Non** passano dalla coda: SOS (SL-10), conferma del «Stai bene?» e del check-in, note
  (code proprie, invariate) e «Salva bozza» del rapporto (bozza sul telefono `yw_draft_<persona>_<intervento>`,
  inviata da `flushDrafts` quando torna la rete).
- **Ogni voce** ha una chiave d'azione nuova (`client_key`, UUID) e l'ora del telefono in cui è stata fatta
  (`at`, ISO): nel corpo JSON (arrivo, avvio, chiusura, rapporto, presenza, presenze, segnalazione) o nella
  query (foto dell'intervento e foto della segnalazione). Avvio e chiusura non mandano più la versione
  dell'intervento (con la chiave il server non la chiede). Una segnalazione crea prima la richiesta, poi le
  foto con chiavi derivate `<chiave>-f<n>`; la richiesta creata e le foto già inviate restano segnate sulla
  voce, così un'interruzione a metà riprende da lì.
- **IndexedDB `yw-outbox`**, archivio `actions` (chiave `key`, indice `uid`): una voce per azione con la persona
  collegata (`uid`), l'ordine (`seq`), metodo, indirizzo, corpo, foto come blob, etichetta, intervento, `at` e
  stato (`wait` in attesa, `fail` non applicata). Si leggono solo le voci della persona collegata: un collega che
  entra sullo stesso telefono non invia mai quelle di un altro (partono quando rientra chi le ha fatte).
- **Invio** (`qFlush`): una voce alla volta, in ordine, mai in parallelo; subito dopo ogni azione se c'è rete,
  poi all'evento `online`, all'avvio dell'app, al ritorno in primo piano (`visibilitychange`) e ogni 30 s ad app
  aperta. Esiti: rete assente, 5xx, 408, 429, 401 (sessione scaduta) e 409 «già in invio» = la voce resta e
  l'invio si ferma lì (l'ordine conta: la chiusura non parte prima dell'avvio); `already:true` e
  `time_corrected:true` = inviata; un altro 4xx = **non applicata** con il messaggio del server in parole.
  L'azione appena toccata, se rifiutata subito con la rete, si mostra dove la si è fatta (es. «Chi c'era»
  resta aperta con il motivo, come prima); quelle partite dopo finiscono nel riquadro «Non applicata».
- **Risposta a chi tocca** (revisione T5, I1): `qSend` aspetta solo l'esito della propria voce, al più 6 s
  (`Q_ANSWER_MS`), non tutta la coda; poi risponde «in coda» («Non ancora arrivata al server: salvata sul
  telefono, riparte da sola tra poco» con la rete, «Senza rete: …» senza). Ogni invio della coda ha un tempo
  massimo (`AbortSignal`: 20 s le chiamate JSON, 60 s le foto): scaduto vale come rete assente e riparte con la
  stessa chiave (il server non rifà l'azione). Il blocco del tocco dura solo il salvataggio sul telefono; per
  «Segna per lui» e le correzioni di «Presenze della squadra» vale per persona (segnare due persone di fila non è
  un doppio tocco). Ogni esito non in coda ha il suo messaggio: doppio tocco «Un tocco basta: l’azione è già
  stata presa», limite foto, telefono pieno. La chiusura dopo presenze o rapporto rimasti in coda non aspetta.
- **Voce che il server non accetta mai** (I2): se il server risponde a una voce sempre con un errore temporaneo
  (5xx, 401, 408, 429, «già in invio») si contano tentativi (`tries`) e ora del primo errore (`first_fail`);
  passato più di un giorno (`Q_GIVEUP_MS`, 24 h) la voce va in «Non applicata» con «Il server non l’ha accettata
  per più di un giorno: avvisa l’ufficio» e la coda riparte con le successive. Rete assente e invio scaduto non
  contano (il server non ha risposto): quelle voci aspettano senza limite.
- **Rifiuto e passi successivi** (I3): un rapporto rifiutato torna bozza sul telefono (`yw_draft_<persona>_<intervento>`,
  il riquadro lo dice) e la scheda lo riapre con testo, minuti, checklist, materiali ed esito («Rapporto ripreso
  dalla bozza sul telefono: controllalo e invialo.»); lo stesso vale per la bozza salvata senza rete. La bozza
  nata da un rifiuto è segnata (`_refused`) e **non riparte da sola**: la rimanda chi la corregge con «Invia
  rapporto» (o «Salva bozza»); anche una bozza salvata senza rete che il server poi rifiuta (4xx) smette di
  ripartire e resta nella scheda («rapporto non accettato: è nella scheda come bozza»). Rifiutati
  arrivo, avvio, rapporto o presenze, la chiusura e le presenze dello stesso intervento ancora in coda dopo di
  loro non partono: vanno in «Non applicata» con «Non inviata perché il server ha rifiutato «Rapporto»».
- **Già chiuso da un collega o dall'ufficio** (revisione finale, F3 — Review Focus 5 nell'app): se il rapporto o «Chi c'era»
  dalla coda trovano l'intervento già chiuso (409 «L'intervento è già stato chiuso…» / «…è già chiuso: segna
  anche l'uscita»), il riquadro dice «L’intervento è già stato chiuso da un collega o dall’ufficio: il tuo
  rapporto non è stato aggiunto» (PO 06/12: chi ha chiuso può essere anche l'ufficio) (per le presenze: «…le presenze non sono state salvate. Se servono, correggile dalla scheda con
  anche l’ora di uscita»), nessuna bozza da rimandare, e la chiusura in coda dopo di loro vale come **già fatta**
  (tolta dalla coda, nessuna «Non applicata» sulla chiusura). Il server, dalla coda (`client_key`), rifiuta il
  rapporto su un intervento chiuso o annullato con le stesse parole dei passi (`state_refusal`).
- **Bozze per persona** (F4): la bozza del rapporto porta la persona (`yw_draft_<persona>_<intervento>`);
  `flushDrafts` invia solo quelle di chi è collegato. Se la sessione di Marco scade e sullo stesso telefono entra
  Simone, la bozza di Marco non parte a nome di Simone, Simone non la vede né riceve avvisi all'uscita per lei, e
  la sua uscita non la cancella: parte quando rientra Marco. Le bozze di prima (`yw_draft_<intervento>`, senza
  persona) non partono più: si contano nell'avviso d'uscita e si tolgono con l'uscita.
- **Note e bozza della segnalazione per persona** (decisione PO 06/12): stessa regola per le note in coda e
  non salvate (`yw_notes_<persona>`, `yw_notes_rej_<persona>`) e per la bozza di «Segnala problema / lavoro
  extra» (`yw_issue_draft_<persona>_<intervento>`). `flushNotes` invia solo le note di chi è collegato (la
  persona si fissa all'inizio dell'invio); Simone non vede né invia le note di Marco, non ritrova la sua bozza
  della segnalazione, e la sua uscita non le cancella: partono e si riaprono quando rientra Marco. Le note e le
  bozze di prima, senza persona, non partono più: si contano nell'avviso d'uscita e si tolgono con l'uscita.
- **Telefono che non salva** (I4): se IndexedDB rifiuta la voce (memoria piena, navigazione privata) senza rete
  l'azione non è fatta e lo si dice («Non riesco a salvarla sul telefono: riprova»); con la rete si prova
  subito e, se non arriva, stesso messaggio (la giornata torna com'era). Una foto della segnalazione che il
  telefono non riesce a leggere blocca l'invio con «1 foto non si legge: toglila o rifalla, poi invia di nuovo».
- **Interfaccia** (`qRender`): fascia in cima «**Senza rete** · N azioni da inviare» (con la rete, finché la coda
  non è vuota: «N azioni in invio»; senza rete e coda vuota: «Senza rete»); in «Oggi», sopra «Adesso», il
  riquadro «Da inviare» (una riga per azione, le foto in fila dello stesso intervento e fase in una riga «2 foto
  dopo · 3,1 MB», ognuna «IN ATTESA») e il riquadro «Non applicata» («Siamo arrivati» su Sfalcio prato: <motivo>)
  con «Ho capito», che toglie le voci dal telefono.
- **La giornata riflette subito** le azioni in coda (`qOverlay`, applicata a ogni disegno sulla giornata scaricata
  o sulla copia senza rete): arrivato, in corso con l'ora d'avvio, completato, propria presenza, quante persone in
  «Chi c'era»; «Adesso» mostra «Lavoro avviato · da inviare», la sequenza «fatto · da inviare». Nella scheda le
  foto in coda compaiono nei riquadri («2 foto · 2 da inviare») e le segnalazioni in coda «In attesa di rete».
  Inviata o rifiutata una voce, giornata e interventi si rileggono dal server.
- **Senza rete** la scheda si apre dalla giornata salvata (e dall'ultimo elenco degli interventi) e «Chi c'era» si
  apre dai membri della squadra della giornata (assenti di oggi tolti, orario dall'arrivo, anche se l'arrivo è
  ancora in coda); «Conferma e chiudi» mette in coda `PUT /presences` (uscita vuota per chi è ancora lì) e poi
  `POST /complete`, in quest'ordine. Con «Invia rapporto» del caposquadra il rapporto va in coda e si apre «Chi
  c'era». Prima di M4 in questo caso restava solo un avviso, senza elenco.
- **Doppio tocco**: la stessa azione mentre la si salva, o un'altra azione sullo stesso intervento entro 0,7 s (il
  secondo tocco cadrebbe sul pulsante successivo, es. «Inizia il lavoro» al posto di «Siamo arrivati»), non entra
  in coda; «Conferma e chiudi» e «Invia rapporto» hanno anche un blocco proprio finché la prima pressione non è
  finita.
- **Limiti**: foto in coda (dell'intervento e delle segnalazioni) al più 30 o 60 MB: oltre, «Ci sono già 30 foto
  o 60 MB in attesa di invio: aspetta la rete prima di farne altre.». Una foto oltre 10 MB è rifiutata subito.
- **Uscita** con azioni in coda: prima si prova a inviarle; se restano, avviso esplicito («Hai 1 azione non
  ancora inviata…: manca la rete. Se esci si perde e non parte più: andrà rifatta.», **Esci e perdi le azioni** /
  Annulla, con `askConfirmW`, mai `window.confirm`); confermando si tolgono dal telefono solo le voci di chi esce.
- L'avviso «Senza rete» dell'SOS (in basso o, a metà giornata, in alto) compare solo se l'azienda ha l'SOS: per
  le altre parlava di un SOS che non c'è; lì lo dice la fascia della coda.
- Testi IT + EN; cache del service worker `yw-worker-rt-v6`.
- Prove: giro cliccato a 390 px con `context.setOffline` (scratchpad `m4giro/offline-giro.cjs`, 50 controlli):
  senza rete «Siamo arrivati» (doppio tocco = una voce), «Inizia il lavoro», 2 foto dopo, «Chi c'era» dalla
  giornata salvata, «Conferma e chiudi» → fascia «Senza rete · 5 azioni da inviare» e 5 righe «IN ATTESA»; con la
  rete coda vuota e sul server intervento completato con `arrived_at`, `work_started_at` e `completed_at` uguali
  all'ora del telefono, 2 foto, presenze di 3 persone, una sola chiusura; arrivo su un intervento annullato nel
  frattempo → «Non applicata» (anche in inglese) e «Ho capito»; uscita con una voce in coda (avviso), sessione
  scaduta e un collega entra → la voce resta a nome di chi l'ha fatta e non parte, poi parte al suo rientro;
  31ª foto → «aspetta la rete». Ripetuti il giro delle modalità (`worker-giro.cjs`, 55) e quello di M3.
  Dopo la revisione (I1–I4) il giro ha anche: foto con server lento (15 s) e «Inizia il lavoro» dietro di lei →
  risposta in circa 6 s ciascuna, poi coda vuota; chiusura con risposta 500 → resta in coda con i tentativi, un
  giorno dopo «Non applicata» e coda libera; rapporto rifiutato (400) → presenze e chiusura «Non inviata perché…»,
  intervento non chiuso, scheda riaperta dalla bozza; telefono pieno → «Non riesco a salvarla…»; foto della
  segnalazione illeggibile → «1 foto non si legge…»; tocco su «Conferma» subito dopo «Invia rapporto» → «Un tocco
  basta».

### Console: modalità, ruoli e presenze (tappa 6)

Dai mockup scelti «Parametri · Come lavorano le squadre» e «Squadre». Tutto in `console/static/app.html`,
`app.js` (pagina Parametri) e `app.css` (classi `prm-*`, `ug-*`, `ord-pres*`), testi IT + EN.

- **Parametri → Interventi**: i parametri a scelta con una voce in `PARAM_CARDS` (`app.js`, oggi solo
  `campo.modo_squadre`) si mostrano come **schede** con la spiegazione di ognuna, il segno «Predefinito» e
  la nota su caposquadra/vice e ore; gli altri parametri a scelta restano un elenco a tendina. Le frasi sono
  quelle dell'aiuto del registro (`core/src/settings.rs`) divise per scelta; nessun codice a schermo.
- **Persone e permessi → Gruppi**: per una squadra (tipo «squadra», modulo Interventi acceso) **gestisci**
  apre l'elenco Persona · **Ruolo nella squadra** (Caposquadra / Vice / Membro, solo per chi è spuntato) ·
  **Oggi** (Presente / Assente · ferie, malattia, permesso, assenza) e il riquadro **Chi guida oggi** (da
  `lead` di `GET /api/user-groups`; «chiunque della squadra» quando nessuno guida). Salvataggio: prima i
  membri, poi i ruoli con `POST …/members/:uid/role`, prima chi lascia caposquadra o vice torna membro e poi
  i ruoli nuovi, così uno scambio passa in un solo salvataggio. Due caposquadra o due vice scelti insieme: la
  console lo dice («Un solo caposquadra per squadra: hai scelto …») e non manda nulla; il 409 del server
  resta come rete di sicurezza e si legge in parole. La scheda del gruppo mostra ruolo e «Chi guida oggi».
  I ruoli valgono solo nelle squadre: cambiando il tipo del gruppo la console avvisa e al salvataggio rimette
  membro caposquadra e vice; lato server `lead_row` considera i ruoli solo se `app.user_groups.kind='squadra'`
  e `GET /api/user-groups` dà `lead` nullo per i gruppi che non sono squadre.
- **Scheda intervento → Presenze** (`#ordPres`, dopo «Cambi comunicati agli operai»): solo per interventi di
  squadra (gruppo assegnato e nessuna persona) col modulo Interventi; dati da
  `GET /api/orders/:id/presences`, che dice anche la modalità (`mode`): con «Come oggi» la sezione compare solo
  se qualcuno ha già presenze sull'intervento. La sezione (e «Cambi comunicati») porta l'id del suo intervento
  (`data-oid`): una risposta arrivata dopo l'apertura di un'altra scheda si scarta e il salvataggio usa sempre
  l'intervento mostrato. Una riga per persona con ruolo, «Assente oggi», tratti entrata → uscita
  («ancora qui»), «corretta da …». Con `can_edit` **Correggi le presenze** → orari `datetime-local`
  nell'ora locale come il resto della scheda, «Togli questo tratto», «+ Aggiungi entrata e uscita»,
  **Salva le presenze** = `PUT /api/orders/:id/presences` con **solo le persone cambiate**; un orario non
  toccato torna al server identico (secondi compresi), così non risulta «corretto». Errori del server
  (uscita prima dell'entrata, orari nel futuro…) in parole sotto i pulsanti.
- Prove: giro cliccato in console (scratchpad `m4giro/console-giro.cjs` con `console-setup.sh`, 45 controlli, revisione I1–I3 compresa):
  le tre schede in parole e salvataggio di «Ognuno il suo telefono»; ruoli, «Oggi» (Presente / Assente ·
  ferie) e «Chi guida oggi: Marco Bianchi»; secondo caposquadra rifiutato senza salvare, scambio di vice in un
  solo salvataggio; Presenze con «ancora qui», «Assente oggi», «corretta da Paolo Rossi», uscita prima
  dell'entrata rifiutata in parole, uscita spostata di 5 minuti e salvata senza toccare gli altri; intervento
  di una persona senza sezione; Parametri e Squadre in inglese. Verdi anche ui-drift, look-b, state-tones,
  touch-targets, console-syntax, i18n-gate.

## AI sul campo (lotto 5, 02/12/2026)

Tre aiuti dell'AI nell'app, ognuno acceso dall'amministratore dell'azienda in «Processi AI». L'AI propone e basta:
salva sempre l'operaio, con un tocco per ogni proposta. Codice in `core/src/ai_campo.rs`, prove `qa/ai-campo-e2e.sh`.

- **Tipo di nota** (anche senza AI): nella nota di lavoro si sceglie *Nota di lavoro* oppure *Mancato infortunio
  (segnalazione di pericolo)*. Il mancato infortunio non è un allarme: non avvisa nessuno e non arriva in Centrale; lo
  leggono il responsabile e chi vede gli allarmi nella pagina «Mancati infortuni» della console. In emergenza si usa SOS.
- **Nota di lavoro strutturata** (processo «Nota di lavoro strutturata»): dalla nota scritta o dettata, «Prepara le
  proposte con l'AI» propone una voce di diario, le ore lavorate su un intervento e un eventuale mancato infortunio;
  ognuna si corregge, si conferma o si scarta. Le ore si AGGIUNGONO ai minuti lavorati dell'intervento (minuti della
  nota, modificabili; la somma la fa il server, revisione del 03/12). Solo con un server AI interno all'azienda: una
  nota dal campo può descrivere infortuni o malori (art. 9 GDPR). Con un fornitore esterno l'app dice perché non c'è.
- **Dettatura con l'AI**: se il server AI non trascrive (oggi il server interno risponde HTTP 501) il pulsante «Detta
  (AI)» non c'è e la nota dice il motivo; restano la dettatura del browser e la scrittura a mano, e la nota strutturata
  funziona dal testo. L'audio va al fornitore così com'è: per il mancato infortunio e la nota strutturata (contesto
  `nota_campo`) solo con un server interno, con un fornitore esterno il pulsante si spegne con il motivo quando si
  sceglie «Mancato infortunio»; la nota di lavoro di sempre (contesto `diario`) segue la regola di prima (AI-L5-9). Il
  tipo di nota si sceglie prima del testo.
- **Consegna delle note** (revisione del 03/12): in coda sul telefono solo senza rete, con un errore del server o con la
  sessione scaduta; un rifiuto (4xx) si dice in parole e la nota resta tra le «non salvate» (Riscrivi, Elimina); se il
  rifiuto è sull'intervento collegato la nota si salva una volta senza intervento, con l'avviso. Prova senza server:
  `node qa/lib/worker-notes-check.js console/static/worker/index.html`.
- **Brief dell'intervento**: nella scheda dell'intervento, «Brief dell'intervento (AI)» con obiettivo, passi e punti di
  attenzione, solo sugli interventi propri o della squadra (stessa regola della scheda in console). Al fornitore non
  vanno mai le indicazioni d'accesso della sede né telefoni ed email.
