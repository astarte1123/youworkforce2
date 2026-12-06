# YouWorkforce — Manuale utente

Questo è il manuale unico di YouWorkforce (YW) per chi lo usa ogni giorno: amministratori
dell'azienda, operatori della centrale allarmi, reperibili, responsabili, pianificatori, lavoratori
sul campo e auditor. L'ultima parte è per il superadmin della piattaforma. In fondo c'è una breve
appendice tecnica per chi installa e gestisce il server.

Aggiornato al 26/11/2026. I nomi di pagine e menu sono quelli del menu attuale.

> **Installazione, configurazione e consegna delle aziende:** [manuale tecnico](manuale-tecnico.md).
> Registro delle modifiche per gli sviluppatori: [manuale.md](manuale.md). Indice completo della
> documentazione: [README.md](README.md). I manuali di area sono elencati in
> [Per saperne di più](#per-saperne-di-piu).

---

## Indice

1. [Cos'è YouWorkforce e come è organizzato](#cap1)
   - [Le due grandi aree e i moduli](#cap1-moduli)
   - [I ruoli](#cap1-ruoli)
   - [Il menu](#cap1-menu)
   - [Le parole che usiamo](#cap1-glossario)
   - [Il tuo lavoro in YW: guida rapida per ruolo](#cap1-rapida)
2. [Primo accesso e configurazione guidata](#cap2)
3. [Sicurezza lavoratore](#cap3)
   - [Come funziona la catena di un allarme](#cap3-catena)
   - [Tipi di allarme](#cap3-tipi)
   - [Dispositivi](#cap3-dispositivi)
   - [Badge GPS: collegamento, messa in servizio, comandi](#cap3-badge)
   - [Silenzio del dispositivo (perdita di contatto)](#cap3-silenzio)
   - [Immobilità prolungata](#cap3-immobilita)
   - [Check-in](#cap3-checkin)
   - [Aree (geofence) e piantine indoor](#cap3-geofence)
   - [Regole di sicurezza: trigger e profili di protezione](#cap3-regole)
   - [Reperibilità](#cap3-escalation)
   - [Rete di ultima istanza](#cap3-ultima)
   - [Centrale allarmi](#cap3-centrale)
   - [Posizioni su mappa e piantina](#cap3-posizioni)
   - [Cosa succede quando scatta un allarme](#cap3-scatta)
   - [Consegna reale, di prova o simulata](#cap3-consegna)
   - [Mappa e report](#cap3-report)
4. [L'app del lavoratore sul telefono](#cap4)
5. [IoT](#cap5)
6. [Lavoro sul campo](#cap6)
   - [Interventi](#cap6-interventi)
   - [Clienti, richieste e contratti](#cap6-clienti)
   - [Tipi di attività](#cap6-attivita)
   - [Analisi](#cap6-analisi)
   - [Meteo](#cap6-meteo)
   - [Listino](#cap6-listino)
   - [Cantieri e presenze](#cap6-cantieri)
   - [Ronde e cruscotto vigilanza](#cap6-ronde)
   - [Pianificazione: calendario, agenda tecnici, automatica, turni](#cap6-pianificazione)
   - [Consuntivi](#cap6-consuntivi)
   - [Ore lavorate](#cap6-ore)
7. [Persone e permessi, sedi e asset, privacy e audit](#cap7)
8. [Assistente e agente AI](#cap8)
9. [Superadmin](#cap9)
10. [Domande frequenti e problemi comuni](#cap10)
- [Appendice tecnica](#appendice)
- [Per saperne di più](#per-saperne-di-piu)

---

<a id="cap1"></a>
## 1. Cos'è YouWorkforce e come è organizzato

YouWorkforce protegge chi lavora da solo o in ambienti a rischio e organizza il lavoro sul campo.
Riceve i segnali da badge GPS, telefoni e sensori, li trasforma in allarmi e avvisa le persone
giuste finché qualcuno non prende in carico l'emergenza. Gestisce anche interventi, cantieri,
ronde, turni, ore e consuntivi.

Ogni azienda cliente (in YW si chiama **tenant**) ha i propri utenti, dati e moduli. I dati di
un'azienda non sono mai visibili a un'altra.

YouWorkforce funziona **in autonomia**: escalation, reperibilità, ricezione dei dati dai badge e
piattaforma IoT sono parte del prodotto, senza servizi esterni. Fanno eccezione solo:
- il **fornitore AI**, se l'azienda lo vuole usare;
- i **canali che avvisano i reperibili** fuori dalla console: SMS e chiamate, Slack, email.
  Li configura il superadmin.

Console, app e superadmin caricano tutte le librerie dal server YouWorkforce (nessun CDN), con il
controllo d'integrità (SRI). Mappe e ricerca degli indirizzi non usano servizi esterni finché il
superadmin non ne imposta uno (Parametri della piattaforma → *Mappe e indirizzi*): di base le mappe
mostrano posizioni e aree su uno sfondo neutro e la ricerca degli indirizzi è spenta.

Si accede da tre punti:

| Dove | Per chi | Indirizzo tipico |
|---|---|---|
| **Console** web | amministratori, operatori, reperibili, responsabili, pianificatori, auditor (e lavoratori per alcune pagine) | il dominio dell'azienda, ad esempio `acme.<dominio>` |
| **App del lavoratore** sul telefono | lavoratori, tecnici, guardie | lo stesso dominio, percorso `/worker/` |
| **Console superadmin** | il gestore della piattaforma | pagina superadmin |

La console si usa anche da telefono e tablet: sotto una certa larghezza il menu diventa un
pannello a scomparsa (pulsante con le tre righe in alto a sinistra). In alto a destra si cambiano
**tema** chiaro/scuro e **lingua** italiano/inglese.

<a id="cap1-moduli"></a>
### Le due grandi aree e i moduli

Le funzioni si attivano per azienda con i **moduli**, che accende o spegne il superadmin. Una voce
di menu compare solo se il suo modulo è attivo. Le due aree principali funzionano da sole o
insieme.

| Area | Modulo | Cosa offre |
|---|---|---|
| Sicurezza lavoratore | **Lone Worker e centrale allarmi** | Centrale allarmi, SOS e check-in dall'app, profili di protezione, escalation |
| | **Localizzazione GPS e badge** | badge e tracker GPS (per esempio Teltonika GH-5200), telefoni come tracker; SOS, caduta, immobilità, silenzio del dispositivo |
| IoT | **Dispositivi e IoT industriale** | sensori, telemetria, regole e soglie, monitoraggio, allarmi IoT, cruscotti degli scenari |
| Lavoro sul campo | **Interventi** | richieste, interventi, pianificazione, ore e spese, clienti e contratti |
| | **Cantieri** | commesse di cantiere, avanzamento, presenze, costi, SAL e fatture |
| | **Ronde e punzonature** | percorsi di ronda con punti QR, NFC, beacon o GPS; ronda mancata |
| | **Forza lavoro e turni** (gestione turni) | turni pianificati e svolti, reperibilità, assenze, copertura minima |
| | **Ore, spese e consuntivi** | consuntivi con approvazione |
| | **Qualifiche e scadenze** | qualifiche delle persone, usate da turni e listino |
| Trasversale | **Assistente YouWorker.ai e diario vocale** | assistente e agente AI, diario vocale |

Sempre presenti, senza modulo: persone, gruppi di persone, sedi, asset, permessi e ruoli,
privacy e audit, dashboard.

Alcune funzioni di sicurezza servono a più moduli. Basta che sia attivo **uno** dei moduli
indicati:

| Funzione | Moduli che la attivano |
|---|---|
| SOS dall'app del lavoratore | Lone Worker, Localizzazione GPS e badge, IoT, Ronde (serve una Centrale che lo veda) |
| Check-in, silenzio dell'app, battito dell'app | Lone Worker |
| Turno nell'app del lavoratore | Forza lavoro e turni |
| Silenzio di badge e tracker | Localizzazione GPS e badge |
| Immobilità | Lone Worker oppure Localizzazione GPS e badge |
| Ronda mancata | Ronde |
| Squadre | Forza lavoro e turni oppure Cantieri |

Il modulo **Ronde** porta con sé Centrale allarmi ed escalation anche senza la Sicurezza
lavoratore, perché una ronda non svolta apre l'allarme «Ronda mancata».

<a id="cap1-ruoli"></a>
### I ruoli

Ogni persona ha un **ruolo base**. L'amministratore può aggiungere permessi con i **ruoli
personalizzati** (vedi [capitolo 7](#cap7)).

| Ruolo | Cosa fa di solito |
|---|---|
| **Amministratore** | configura tutto: persone, sedi, dispositivi, regole, escalation, moduli e AI, privacy |
| **Operatore centrale** | segue la Centrale allarmi, prende in carico e chiude gli allarmi, invia comandi ai dispositivi |
| **Reperibile** | riceve gli avvisi e gestisce gli allarmi che gli arrivano |
| **Responsabile** | supervisiona allarmi, approva consuntivi, vede ordini e costi |
| **Pianificatore** | crea e assegna interventi, ronde, turni, cantieri |
| **Lavoratore** | usa l'app sul telefono: SOS, check-in, turno, interventi, ronde, diario |
| **Auditor (sola lettura)** | consulta allarmi, consuntivi, ordini, costi e configurazione senza modificarli |

Chi ha **sedi assegnate** vede e gestisce solo quelle (allarmi, ordini, consuntivi), tranne
l'amministratore. Gli allarmi senza sede sono visibili a tutti gli operatori.

<a id="cap1-menu"></a>
### Il menu

Il menu è organizzato per **lavoro**, non per modulo: quattro gruppi e, in fondo, separata da una
riga, la voce **Impostazioni**. Alcune voci hanno **schede** (una barra sotto il titolo della
pagina). Vedi solo le voci e le schede che il tuo ruolo e i moduli attivi permettono: un gruppo
senza voci per te non compare.

**Menu ridotto.** In fondo al menu, **Riduci il menu** lo stringe alle sole icone (il nome compare
passando sopra con il mouse); **Espandi il menu** lo riapre. La console ricorda la scelta per ogni persona, su quel computer:
su una postazione condivisa ognuno ritrova il suo menu.

| Gruppo | Voci (tra parentesi le schede) |
|---|---|
| **Operatività** | Panoramica · Centrale allarmi (Tutti gli allarmi · Assegnati a me · Allarmi IoT) · Mappa (Allarmi · Dispositivi · Cantieri · Piantine) |
| **Lavoro sul campo** | Richieste · Interventi · Pianificazione (Calendario · Agenda tecnici · Turni · Automatica · Meteo) · Ronde e vigilanza (Ronde · Cruscotto vigilanza) · Ore e spese (Consuntivi · Ore lavorate) · Clienti e contratti (Clienti · Contratti · Cantieri · Listino) |
| **Sicurezza** | Regole di allarme (Profili di protezione · Eventi · Sensori) · Reperibilità · Dispositivi (Inventario · Collegamento · Monitoraggio IoT) |
| **Analisi** | Report sicurezza · Analisi campo · Agente AI · i cruscotti degli scenari IoT attivi |
| *(in fondo)* | **Impostazioni** (Configurazione guidata · Persone e permessi · Sedi e asset · Tipi di attività · Moduli · AI · Integrazioni · Parametri · Privacy e audit) |

**Dove arrivi dopo l'accesso.** Ognuno parte dalla pagina del suo lavoro:

| Ruolo | Pagina d'arrivo |
|---|---|
| Operatore centrale | Centrale allarmi → Tutti gli allarmi |
| Reperibile | Centrale allarmi → Assegnati a me |
| Responsabile | Ore e spese → Consuntivi |
| Pianificatore | Pianificazione → Agenda tecnici |
| Auditor | Report sicurezza |
| Amministratore | Panoramica |
| Lavoratore | dal telefono si apre l'**app del lavoratore**; dal computer Ore e spese. Per usare la console anche dal telefono apri l'indirizzo della console con `?console=1` (resta ricordato) |

I vecchi link salvati (per esempio a «I miei allarmi», «Alert IoT», «Consuntivi», «Piantine indoor»,
«Trigger di sicurezza», «Moduli e AI») portano da soli alla voce e alla scheda nuove.

**Cose utili in tutta la console**
- Ogni menu a tendina ha una **ricerca**: scrivi una o più parole per filtrare le voci; frecce e
  Invio per scegliere, Esc per chiudere.
- I campi di caricamento file accettano anche il **trascinamento** del file.
- Le tabelle vuote spiegano cosa serve e propongono il pulsante giusto.
- Se una pagina non si carica compare «Impossibile caricare i dati» con **Riprova**. Gli errori
  sono spiegati in italiano (connessione assente, sessione scaduta, permesso mancante…).
- Con la lingua inglese (selettore IT/EN in alto, anche nella pagina di accesso, nel piano di
  controllo e nell'app del lavoratore) tutta l'interfaccia è in inglese: menu, pagine, messaggi,
  date e importi. I dati restano come sono stati scritti (nomi di sedi, persone, note).
- La console si usa anche da tastiera: «Vai al contenuto», Tab per spostarsi, Invio o Spazio per
  attivare, Esc per chiudere pannelli e finestre.
- **Dal telefono**: ogni comando è un pulsante grande abbastanza per il dito (almeno 44×44 px). Le
  schede di dettaglio (un allarme, un dispositivo, un intervento…) coprono lo schermo e in alto a
  sinistra hanno il pulsante **‹ Indietro**, che torna all'elenco; dal computer si chiudono con la **✕**
  in alto a destra o con Esc. Nella Mappa dei cantieri il dettaglio di un cantiere ha in alto
  **‹ Torna all'elenco dei cantieri**. I rimandi ad altre pagine hanno la freccia **›** (per esempio
  «Persone e permessi ›»).
- Dopo un aggiornamento del sistema, se qualcosa sembra strano, ricarica la pagina con
  `Ctrl+Shift+R`.

<a id="cap1-glossario"></a>
### Le parole che usiamo

Ogni cosa ha un solo nome in tutta YW (elenco completo in [glossario](glossario.md)):

- **Gruppo di persone**: un insieme di persone dell'anagrafica (squadra, reparto, zona). Si usa in
  tutti i moduli.
- **Gruppo di escalation**: chi riceve gli allarmi, con la rotazione dei reperibili e la sequenza
  dei passi. Può prendere i membri da uno o più gruppi di persone.
- **Turno pianificato**: il turno di lavoro messo in calendario.
- **Turno in servizio**: il lavoratore ha aperto il turno nell'app; in questo periodo il silenzio
  del telefono e del badge è sorvegliato.
- **Turno di reperibilità**: il periodo in cui una persona è il reperibile di turno del suo gruppo
  di escalation.
- **Percorso di ronda**: la sequenza di punti di controllo da punzonare; una **ronda** è un
  passaggio di una guardia sul percorso.
- **Evento** e **allarme**: un evento viene registrato; un allarme compare in Centrale e
  avvia l'escalation. Gli allarmi **salva-vita** (SOS, uomo a terra, immobilità, check-in mancato,
  perdita contatto) non si perdono mai.

<a id="cap1-rapida"></a>
### Il tuo lavoro in YW: guida rapida per ruolo

**Amministratore dell'azienda**
1. Apri **Configurazione guidata** e completa i passi indicati ([capitolo 2](#cap2)).
2. Crea sedi, invita le persone, configura reperibilità e recapiti.
3. Collega i dispositivi da **Dispositivi** e mettili in servizio.
4. Imposta la **rete di ultima istanza** in Sicurezza → Reperibilità.
5. Controlla in Centrale che non ci sia l'avviso «Gli allarmi non arrivano ai reperibili».

**Operatore centrale**
1. Tieni aperta **Centrale allarmi** (scheda *Tutti*). Un nuovo allarme fa partire un suono e un
   riquadro rosso da qualunque pagina. Per SOS, uomo a terra, immobilità, check-in mancato e
   perdita di contatto il suono si ripete finché qualcuno non prende in carico l'allarme. Se in alto
   compare **«Audio disattivato — clicca per attivare»**, cliccalo subito.
2. Apri l'allarme, guarda **dove si trova** il lavoratore, **prendilo in carico**.
3. Gestisci l'emergenza, aggiungi note, **chiudi** con l'esito.

**Reperibile**
1. Ricevi SMS, chiamate o email. Rispondi `OK <codice>` per prendere in carico, oppure premi **1**
   durante la chiamata. `CHIUDI <codice>` chiude solo gli allarmi non salva-vita: su SOS, uomo a
   terra, immobilità, check-in mancato e perdita di contatto vale come presa in carico e la chiusura
   si fa con l'esito dalla console o dall'app.
2. In console la Centrale si apre sulla scheda **Assegnati a me**: in alto, in grande, l'allarme più
   urgente con il tempo d'attesa e i pulsanti **Prendo io**, **Chiama** (il lavoratore) e **Indicazioni**;
   subito sotto i pulsanti, la **mappa o la piantina** con il punto in cui si trova il collega (vedi
   [Posizioni su mappa e piantina](#cap3-posizioni)); sotto gli altri allarmi, nello stesso ordine
   della Centrale, ognuno con **Mostra sulla mappa**, la sede («Sede non indicata» se manca) e da quanto
   è aperto, a parole («Aperto da 25 min»).
3. Verifica il tuo telefono in Sicurezza → Reperibilità (lo fa l'amministratore con te).

**Responsabile**
1. In Centrale, scheda **Assegnati a me**: gli allarmi presi in carico da te o notificati a te.
2. Dopo l'accesso arrivi in **Ore e spese → Consuntivi**, scheda **Da approvare**: approva o rimanda i
   consuntivi delle persone (non i tuoi), il più vecchio per primo.
3. In **Ore lavorate** confronta turni pianificati e svolti.

**Pianificatore**
1. Crea gli **Interventi** e assegnali in **Pianificazione → Agenda tecnici**.
2. Prepara i **percorsi di ronda** e i loro orari in **Ronde**.
3. Pianifica i **turni** in **Pianificazione → Turni**, segui i **Cantieri**.

**Lavoratore**
1. Apri l'app del lavoratore sul telefono (`/worker/`) e accedi.
2. Inizia il turno, se l'azienda usa i turni. Tieni l'app aperta e il telefono acceso.
3. In pericolo premi **SOS**. Per il resto: interventi del giorno, ronde, note di lavoro
   ([capitolo 4](#cap4)).

**Auditor**
- Consulti Centrale, report, consuntivi, ordini, costi e configurazione in sola lettura. Se ti è
  stato dato il permesso, anche il registro attività in **Privacy e audit**.

---

<a id="cap2"></a>
## 2. Primo accesso e configurazione guidata

### Accedere
- **Console**: email e password sul dominio della tua azienda (es. `acme.…`): l'azienda è quella
  dell'indirizzo. Per entrare in un'altra azienda scrivi il suo nome nel campo **Tenant** e premi
  **Accedi**: si apre l'indirizzo di quell'azienda. In un ambiente locale senza sottodominio
  (`localhost`) l'azienda si scrive nel campo e resta ricordata.
- **Login con Autentika**: se l'azienda lo ha attivo, sotto **Accedi** compare **Login con
  Autentika**. Porta all'accesso con l'account YouCo e poi torna nella console. Il login con email e
  password resta disponibile.
  - Al primo accesso l'utente viene collegato a quello già presente con la stessa email (solo se
    Autentika l'ha verificata), oppure creato con il ruolo indicato da Autentika.
  - Uscendo dalla console si esce anche da Autentika; uscendo da Autentika si chiude anche la console.
  - **Amministratori con Autentika attivo** (decisione PO AC-21/UI-12, 30/11/2026): la verifica in
    due passaggi delle aziende è quella di Autentika. Chi amministra (amministratore, chi ha un
    permesso di gestione «… · gestione» o l'amministrazione dei dispositivi) entra con **Login con
    Autentika**. Non conta come amministrazione l'invio di comandi ai dispositivi («Chiedi la
    posizione adesso»): gli operatori di Centrale entrano con la password come sempre; la pagina di accesso lo
    ricorda. Con la password entra lo stesso, ma **solo per gli allarmi salva-vita**: in alto compare
    «Accesso con password: solo gestione degli allarmi», nel menu resta solo la Centrale (prendere in
    carico, chiudere con l'esito, note) e il pulsante **Entra con Autentika** porta all'accesso
    completo. Chi amministra senza gestire allarmi (per esempio un pianificatore) con la password non
    entra. I lavoratori e chi non amministra entrano con la password come prima: l'app di sicurezza
    non cambia. Così un Autentika non raggiungibile o configurato male non lascia mai l'azienda senza
    chi gestisce gli allarmi.
- Il **primo amministratore** riceve dal superadmin un **link di attivazione** (valido 7 giorni,
  usabile una volta): lo apre, sceglie la propria password (almeno 10 caratteri) e accede. Giorni e
  lunghezza minima sono quelli impostati dal superadmin in **Parametri → Sicurezza dell'accesso**;
  le pagine mostrano sempre i valori in uso. Nessuno
  conosce la sua password.
- **Tentativi sbagliati** (valori iniziali, il superadmin li cambia in Parametri): dopo 5 errori in 5 minuti dallo stesso indirizzo, quell'utenza è
  bloccata da quell'indirizzo per 5 minuti, anche con la password giusta («Troppi tentativi
  sbagliati da questo dispositivo»). Dopo 20 errori in 5 minuti sulla stessa utenza, da qualunque
  indirizzo, si bloccano per 5 minuti **solo le password sbagliate**, che ricevono anche una risposta
  rallentata («Troppi tentativi sbagliati su questa utenza»): **con la password giusta si entra
  sempre** (decisione PO AC-22, 30/11/2026). Così nessuno può tenere fuori un lavoratore sbagliando
  apposta la sua password da altri indirizzi, e chi è uscito dall'app rientra e manda l'SOS. Ogni
  accesso riuscito durante il blocco resta nel registro attività. Dopo 50 errori in 5 minuti da uno
  stesso indirizzo su **qualsiasi** persona (gli indirizzi IPv6 contano per rete, /64), quell'indirizzo
  è bloccato del tutto per 5 minuti: ferma chi prova password su molte persone o cambia indirizzo
  nella stessa rete. Se molti lavoratori escono su Internet con lo stesso indirizzo (rete aziendale,
  cantiere), il superadmin può alzare il valore in **Parametri → Sicurezza dell'accesso**.
- Le pagine di accesso mostrano password precompilate e il bollino DEMO solo negli ambienti di
  prova, mai in produzione.

### Configurazione guidata
Menu **Impostazioni → Configurazione guidata**. Mostra i passi da completare, con la percentuale
fatta. I passi si spuntano da soli man mano che configuri. **Configurazione guidata** apre il
prossimo passo mancante con la spiegazione e il pulsante che porta alla pagina giusta; **Salta
per ora** passa al successivo.

I passi dipendono dai moduli attivi:

| Passo | Perché serve | Dove si fa |
|---|---|---|
| Crea le sedi | i luoghi di lavoro a cui colleghi dispositivi, turni e allarmi | Sedi e asset |
| Invita utenti e assegna i ruoli | le persone accedono secondo il ruolo | Persone e permessi |
| Configura la reperibilità | senza un gruppo di default, gli allarmi non raggiungono nessuno | Sicurezza → Reperibilità |
| Verifica i recapiti | SMS e chiamate partono solo verso telefoni verificati | Sicurezza → Reperibilità → Recapiti |
| Instrada gli allarmi | a quale gruppo va ogni tipo di allarme | Sicurezza → Reperibilità → Routing |
| Imposta le regole dei sensori | le soglie decidono quando un dato diventa un allarme | Regole sensori |
| Collega i dispositivi | badge, tracker o sensori, con procedura guidata | Sicurezza → Dispositivi |
| Aggiungi i clienti | i committenti di interventi e commesse | Clienti |

### La dashboard
La **Dashboard** mostra riquadri (widget) secondo i tuoi permessi e i moduli attivi: allarmi aperti,
dispositivi IoT (in linea, che non comunicano, allarmi aperti), interventi, ronde, turni,
consuntivi e altro. Un riquadro compare se hai il permesso per quello che mostra: per esempio,
dando a un ruolo il permesso di vedere la Centrale compare anche il riquadro degli allarmi. In cima
c'è il saluto con la data e **una frase che dice cosa c'è da fare**, per esempio «Ci sono 3 allarmi da
gestire, uno critico. Poi: 7 consuntivi da approvare» oppure «Nessuna azione urgente per il tuo ruolo
in questo momento». Chi non vede la Centrale non trova frasi sugli allarmi. Sotto:
- l'**allarme più urgente non ancora preso in carico**, in una scheda con il bordo rosso, il
  lavoratore, dove si trova e da quanto aspetta; **Apri** porta in Centrale con quell'allarme già
  aperto;
- in numeri grandi le azioni in sospeso per te (allarmi da prendere in carico, allarmi critici,
  consuntivi da approvare, interventi da gestire, turni da confermare, i tuoi interventi): un clic su
  un numero apre la lista che lo contiene. Il rosso è solo per gli allarmi da gestire;
- **Allarmi negli ultimi 14 giorni**: un grafico a barre (oggi in rosso). Compare solo quando i dati
  coprono davvero i 14 giorni: con moltissimi allarmi la Centrale elenca solo gli ultimi 300 chiusi e
  il conteggio non sarebbe giusto, quindi il grafico non si mostra. Il riquadro **Scadenze** (moduli Qualifiche o Mezzi) elenca patentini delle persone e
scadenze dei mezzi già scaduti o in scadenza nei prossimi giorni: quanti lo decide l'amministratore
in **Parametri → Scadenze** («Scadenze mostrate in anticipo», iniziale 60 giorni; «Preavviso in
evidenza», iniziale 30 giorni: entro il preavviso la scadenza è arancione, scaduta è rossa). Chi ha il permesso «Dashboard · Organizzare» può scegliere, ordinare e
dimensionare i riquadri per tutta l'azienda con **Organizza**.

---

<a id="cap3"></a>
## 3. Sicurezza lavoratore

<a id="cap3-catena"></a>
### Come funziona la catena di un allarme

1. Un **dispositivo** (badge, telefono, sensore) segnala qualcosa: pulsante SOS, caduta, silenzio,
   check-in scaduto, ingresso in una zona vietata.
2. YW crea un **allarme** e lo mostra in **Centrale allarmi**, con
   il lavoratore coinvolto e dove si trova.
3. Parte l'**escalation**: YW avvisa i reperibili del gruppo giusto (SMS, chiamata, email, Slack)
   e insiste, passo dopo passo, finché qualcuno non **prende in carico**.
4. Se nessuno risponde o nessuno è disponibile, per gli allarmi critici interviene la **rete di
   ultima istanza**.
5. Chi gestisce l'emergenza annota e **chiude** l'allarme con l'esito. Tutto resta nella
   cronologia dell'allarme.

Stati di un allarme: **Aperto** → **Preso in carico** → **Chiuso** (in mezzo può comparire «In
escalation»).

Se lo stesso badge ripete l'SOS o la caduta mentre l'allarme è ancora aperto, non nasce un secondo
allarme: la segnalazione ripetuta si aggiunge alla cronologia di quello esistente e l'escalation
prosegue senza raffiche di messaggi.

<a id="cap3-tipi"></a>
### Tipi di allarme

| Allarme | Da dove arriva |
|---|---|
| **SOS / richiesta soccorso** | pulsante del badge o dell'app |
| **Uomo a terra** | sensore di caduta del badge |
| **Immobilità prolungata** | il lavoratore resta fermo oltre la soglia |
| **Check-in mancato** | il lavoratore non conferma il check-in in tempo |
| **Perdita di contatto** | badge o app in servizio che smettono di trasmettere |
| **Ingresso in zona vietata / uscita da area sicura** | aree disegnate sulla mappa o sulla piantina |
| **Batteria bassa / in esaurimento** | livello batteria sotto soglia (secondo l'impostazione dell'azienda) |
| **Manomissione, perdita alimentazione, disturbo del segnale** | segnali del dispositivo |
| **Sensore critico / allarme sensore** | regole dei sensori IoT |
| **Ronda mancata** | ronda pianificata non avviata in tempo |

Sono **salva-vita** SOS, uomo a terra, immobilità, check-in mancato e perdita di contatto. Questi
allarmi non vengono mai sospesi dalla manutenzione e non si chiudono «in blocco» senza una
conferma esplicita.

Per gli altri eventi dei badge (eccesso di velocità, movimento non accompagnato, ingresso o
uscita da un'area…) l'azienda decide cosa fare: **ignora**, **registra** oppure **allarme con
escalation**. Si imposta in **Collegamento dispositivi → Come trattare gli eventi**.

**Dispositivo inattivo** (evento inviato dai gateway JSON HTTP): per un **badge personale** o uno
**smartphone** vale sempre come **Perdita di contatto**, cioè salva-vita (priorità mai sotto
«media», mai sospeso dalla manutenzione), qualunque sia la scelta in «Come trattare gli eventi».
La scelta vale per veicoli e attrezzature.

<a id="cap3-dispositivi"></a>
### Dispositivi

Menu **Sicurezza → Dispositivi → Inventario** (amministratore o chi ha il permesso
«Amministrazione · Dispositivi»).

La tabella elenca tutti i dispositivi con identificativo, modello, etichetta, a chi è assegnato,
capacità, ultimo contatto e stato. Il campo di ricerca filtra su tutte le colonne (più parole
insieme) e mostra quanti ne trova.

**Come aggiungere un badge o un tracker**
1. **+ Aggiungi (guidato)**.
2. Scegli il modello dal catalogo (filtri per produttore e uso: lavoratore, smartphone, veicolo,
   attrezzatura). Il catalogo completo dei tracker generici compare solo se scrivi una ricerca.
3. Inserisci l'IMEI. Con **Scansiona** puoi leggere il QR o il codice a barre dall'etichetta con la
   fotocamera (serve un browser normale in https, non una finestra incorporata).
4. Scegli lavoratore e, se serve, gruppo di risposta. La procedura crea anche il profilo di
   protezione del lavoratore e l'instradamento dei suoi allarmi.
5. Segui la **guida di collegamento** che compare alla fine: per i Teltonika server e porta da
   impostare sul dispositivo; per un telefono l'indirizzo da incollare nell'app di tracciamento.

Altri modi: **Import massivo** (molti dispositivi da un file CSV), **manuale**, e per i sensori
**Attiva per un lavoro (IoT)** (vedi [capitolo 5](#cap5)).

Il gruppo scelto nell'onboarding vale solo per quel lavoratore: non cambia l'instradamento degli
allarmi del resto dell'azienda.

**Scheda del dispositivo** (clic sulla riga):
- **Ultima posizione** su una piccola **mappa con il segnaposto** (nome del dispositivo sul
  segnaposto), con batteria e ora dell'ultimo aggiornamento. Sotto la mappa, in piccolo, le
  coordinate e i pulsanti **Copia coordinate**, **Mostra indirizzo** (solo se il superadmin ha
  impostato il servizio di ricerca indirizzi: lo chiede il tuo browser, solo quando premi il
  pulsante; il server non invia le posizioni all'esterno) e *Apri in mappa* (solo se il superadmin
  ha impostato una mappa esterna). **Percorso recente** disegna le ultime posizioni come una linea
  sulla stessa mappa ed elenca gli orari: un clic su un orario sposta il segnaposto dov'era il
  dispositivo in quel momento.
- **Stato / readiness**: cosa manca perché il dispositivo protegga davvero il lavoratore, e
  **SOS di prova**, che manda un SOS lungo il percorso reale: controlla che compaia in Centrale.
  Il SOS di prova verifica la catena di allarme, non il pulsante del badge: il segnale resta «da
  verificare» con la nota *(solo prova da console)* finché il badge non manda un SOS vero.
  «In linea» vale per qualunque pacchetto o posizione ricevuta entro la soglia di silenzio
  dell'azienda (Parametri GPS), la stessa usata dal controllo del silenzio.
- Telemetria, mappa dei dati, attributi e comandi (per i sensori).
- Per i badge GPS: **Collegamento**, **stato di servizio**, comandi rapidi, percorsi e soste (vedi
  sotto).

<a id="cap3-badge"></a>
### Badge GPS: collegamento, messa in servizio, comandi

**Collegare un Teltonika.** Sul dispositivo (con il configuratore Teltonika o via SMS) imposta come
server l'indirizzo di YouWorkforce e la porta TCP **5027**. Il badge si riconosce dall'IMEI già
registrato: non c'è nessuna chiave da copiare. Ogni pacchetto viene controllato con il suo codice di
integrità (CRC): se è rovinato il badge riceve «non ricevuto» e lo rimanda. Un record che il badge
marca come **panico** apre un SOS anche se il suo ingresso non è nella mappa degli allarmi.

**Ingresso 1 (DIN1) = SOS.** Senza una **mappa degli ingressi** del modello, l'ingresso digitale 1
di un Teltonika vale come **SOS salva-vita**. Per i badge personali è il pulsante di emergenza.
Sui **localizzatori di veicolo** (es. FMB920) DIN1 è spesso collegato al quadro: ogni accensione
del mezzo diventerebbe un SOS. Per questo il modello va sempre scelto (senza modello il badge non
riconosce SOS e uomo a terra) e, per un veicolo, va impostata la mappa degli ingressi del modello:
chiedila al gestore della piattaforma prima di mettere il tracker in uso. La scheda del dispositivo
(**Stato / readiness**) lo ricorda con l'avviso «Ingresso 1 (DIN1) = SOS», in rosso per i veicoli.
Telefoni e altri tracker usano una **chiave di
collegamento** (vedi [Collegamento dispositivi](#collegamento-dispositivi)).

**Il badge non si collega?** Nella scheda, riquadro **Collegamento**, premi **verifica ora**:
- *Collegato adesso* — tutto bene;
- *Non collegato* (con l'ultimo contatto) o *Mai collegato* — controlla server, porta, SIM;
- *Rifiutato*, con il motivo: IMEI non registrato (registralo con l'IMEI esatto), IMEI registrato
  in più aziende (va eliminato il doppione sbagliato, chiedi al superadmin), modulo dispositivi
  spento (va attivato).

Lo stesso IMEI non si può registrare in due aziende diverse.

**Mettere in servizio.** Assegnare un badge a un lavoratore non basta: va **messo in servizio**
con il pulsante **Metti in servizio** nella scheda. Solo da quel momento YW sorveglia il suo
silenzio.

| Stato di servizio | Significato | Allarme di silenzio |
|---|---|---|
| **In servizio** | il badge protegge il lavoratore assegnato | sì |
| **In attesa** | registrato o assegnato, non ancora in servizio | no |
| **Fuori servizio** | ritirato, guasto, in magazzino, disabilitato | no |

- Se passi il badge a un altro lavoratore, il conteggio del silenzio riparte.
- Senza lavoratore il badge torna *in attesa*; disabilitato passa *fuori servizio*. Rimetterlo in
  servizio è sempre un'azione esplicita.
- Un badge messo in servizio che non si è mai collegato fa scattare l'allarme alla soglia.

**Comandi rapidi** (con il badge collegato): chiedi la posizione adesso, stato, informazioni di
rete e SIM, versione firmware, riavvia. L'esito finisce nello storico comandi. Il **comando
libero** per i tecnici può riconfigurare il dispositivo: è riservato a chi amministra i
dispositivi.

**Percorsi e soste**: nella scheda, gli ultimi 7 giorni con export CSV. Una sosta è una fermata di
almeno 5 minuti entro 50 metri; un tragitto è il movimento tra due soste se supera 100 metri. Su
periodi con moltissime posizioni il risultato viene dichiarato **parziale** con un avviso rosso.

**Batteria**: sotto la soglia impostata (in **Collegamento dispositivi → Soglie e allarmi**) YW
segnala una volta per ogni discesa: come semplice evento o come allarme, secondo la scelta
dell'azienda.

<a id="collegamento-dispositivi"></a>
**Collegamento dispositivi** (menu Configurazione). Riassume quanti badge sono in servizio,
quanti sono assegnati ma non in servizio e dopo quanto il silenzio diventa allarme. Da qui:
- **Soglie e allarmi**: soglia di silenzio, «solo durante il turno», batteria, filtri sulle
  posizioni implausibili;
- **Come trattare gli eventi**: ignora, registra o allarme per gli eventi non salva-vita;
- **Chiavi di collegamento**: crea una chiave per telefoni, tracker HTTP o sensori, legata a un
  dispositivo (consigliato) o a tutta l'azienda, con scadenza facoltativa. La chiave si vede **una
  sola volta** alla creazione: copiala subito. Si può revocare o eliminare.
- **Dove va la chiave**: per l'invio JSON HTTP la guida del kit indica l'indirizzo **senza** chiave
  e la chiave nell'intestazione `X-Ingest-Token` (pulsante **copia intestazione**): un indirizzo
  con dentro la chiave finisce nei registri dei server intermedi. Solo l'app **OsmAnd**, che non sa
  inviare intestazioni, ha la chiave nell'indirizzo: la guida lo segnala con un avviso. Se
  quell'indirizzo esce dal telefono, revoca la chiave e generane una nuova.

<a id="cap3-silenzio"></a>
### Silenzio del dispositivo (perdita di contatto)

Un dispositivo che smette di trasmettere (spento, scarico, senza copertura, manomesso) non protegge
più il lavoratore. YW lo segnala con l'allarme **Perdita di contatto**.

**Badge e tracker**
- Si sorveglia ogni badge **in servizio**. Soglia predefinita: **10 minuti** (si cambia in
  Collegamento dispositivi → Soglie e allarmi; 0 la disattiva).
- **Sempre** (impostazione predefinita) oppure **solo durante il turno** del lavoratore (turno
  aperto nell'app o turno pianificato in corso). Attenzione: con «solo durante il turno» un'azienda
  che non usa i turni non riceve allarmi di silenzio. Fuori turno la scheda del badge dice «fuori
  turno · silenzio non sorvegliato».
- Un badge al chiuso che manda solo segnali di vita, senza posizione, non è considerato
  silenzioso.
- Un silenzio apre un solo allarme. Quando il badge torna in linea l'allarme **si chiude da solo**
  con esito «rientrato» e chi era stato avvisato riceve la chiusura.

**App del lavoratore**
- Serve il modulo **Forza lavoro e turni**: il turno nell'app esiste solo con questo modulo. Con il
  solo Lone Worker l'app non apre turni, quindi il suo silenzio non è sorvegliato; restano
  check-in, SOS e immobilità.
- Durante il turno l'app dà un segno di vita ogni minuto. Se tace oltre **15 minuti** (predefinito,
  in **Moduli e AI → Moduli → Lone Worker → Configura strumenti → Silenzio dell'app**) parte la
  perdita di contatto, che si chiude da sola quando l'app torna.
- **Preavviso via SMS**: 2 minuti prima della soglia (impostabile, 0 = nessun preavviso) il
  lavoratore riceve un SMS che lo invita ad aprire l'app. Se la apre, l'allarme non parte. Un SMS
  per episodio; serve il numero di telefono nel profilo della persona.
- Chi ha un badge in servizio è sorvegliato dal badge: l'app non genera un secondo allarme.
- Limite da conoscere: a schermo bloccato il telefono può sospendere l'app web. Per chi lavora da
  solo in aree a rischio resta consigliato il badge.

<a id="cap3-immobilita"></a>
### Immobilità prolungata

Si attiva nel **profilo di protezione** (Regole di sicurezza → Profili di protezione, sezione
«Rileva l'immobilità»).

| Impostazione | Predefinito | Significato |
|---|---|---|
| Rileva l'immobilità | spento | attiva il controllo per i lavoratori del profilo |
| Fermo per almeno | 5 minuti (1–120) | tempo senza movimento prima dell'allarme |
| Preavviso sull'app | 60 secondi (0–600) | quanto prima dell'allarme compare «Stai bene?» |
| Spostamento minimo | 15 metri (2–500) | uno spostamento più piccolo non conta |
| Solo durante il turno | sì | serve il modulo Forza lavoro e turni; senza, togli la spunta o l'immobilità non scatterà mai |

Come funziona: se il lavoratore resta fermo, l'app mostra a tutto schermo **«Stai bene?»** con
suono e vibrazione; **Sto bene** fa ripartire il conteggio. Se nell'app sono attive le **notifiche
di sicurezza**, il «Stai bene?» arriva anche come **notifica push**, visibile a schermo bloccato:
toccandola si apre l'app sulla domanda (parametro «Notifica push del «Stai bene?»», acceso di
predefinito; dettagli nel capitolo 4). Alla soglia si apre l'allarme
*Immobilità prolungata*. Sul badge non c'è preavviso. Vale per badge in servizio o app che stanno
trasmettendo; un dispositivo muto è gestito dalla perdita di contatto.

<a id="cap3-checkin"></a>
### Check-in

Il check-in è un «conto alla rovescia di sicurezza»: il lavoratore lo avvia dall'app prima di
un'attività a rischio e deve confermare la presenza prima della scadenza. Se non conferma, si apre
l'allarme **Check-in mancato** con il lavoratore e la sede.

- Durata predefinita e massima si impostano in **Regole di sicurezza → Trigger** (predefinito 30
  minuti, massimo 120). Un profilo di protezione può avere una durata propria: l'app propone quella
  del profilo, altrimenti quella dell'azienda.
- Il check-in attivo sopravvive alla chiusura o al ricaricamento dell'app. Ce n'è uno solo per
  persona: avviarne un altro sostituisce il precedente.
- Se il profilo prevede l'**immobilità** ma la posizione non è condivisa, sotto il pulsante SOS
  compare «Il controllo di immobilità non funziona: attiva Condividi posizione».
- In Centrale si vedono i check-in in corso e quelli scaduti.
- Serve il modulo Lone Worker.

<a id="cap3-geofence"></a>
### Aree (geofence) e piantine indoor

**Aree sulla mappa.** In **Mappa → Dispositivi** l'amministratore disegna le aree, le rinomina,
cambia colore e forma, le associa a dispositivi ed eventi. Mentre disegni scegli il **tipo**:
- *nessun allarme* — solo presenza e registro di chi entra ed esce;
- *zona vietata* — allarme all'**ingresso**;
- *area sicura* — allarme all'**uscita**.

L'allarme porta il dispositivo e il lavoratore reali e il nome dell'area. Se l'area ha dispositivi
associati, scatta solo per quelli. Attraversamenti ripetuti sul confine si aggiungono all'allarme
ancora aperto. Cliccando il nome di un'area nell'elenco la mappa ci zooma sopra.

Come si calcola la presenza:
- conta solo la posizione **più recente** del badge. I record vecchi che il badge rimanda dopo un
  periodo senza rete finiscono nello storico e nei percorsi, ma non fanno entrare o uscire dalle aree;
- la **prima posizione** di un dispositivo registra solo dove si trova: non scrive «uscite» dalle
  aree in cui non è mai stato e non fa partire allarmi di uscita;
- «dentro da» è l'ora della posizione, non l'ora in cui è arrivata al server;
- le aree disegnate su una piantina valgono solo per i beacon di quella piantina, non per il GPS.

Forma e coordinate dell'area vengono controllate sia quando la crei sia quando la sposti o la
ridimensioni: coordinate fuori dal mondo, raggio non valido o punti incompleti vengono rifiutati
con un messaggio.

In Mappa → Allarmi e in Piantine la gestione delle aree è nascosta di default: l'amministratore
può mostrarla con **Mostra aree geofence**.

**Piantine indoor** (menu Operatività). Con **Configura piantina indoor**:
1. carica la piantina (immagine PNG, JPEG, WebP, oppure PDF, SVG, GIF: questi vengono convertiti in
   immagine nel browser) e collegala a una sede;
2. registra i **beacon** con il loro identificativo reale, la zona (es. «Reparto verniciatura»),
   sede e piano;
3. sulla piantina, con **Posiziona sulla piantina**, scegli un beacon o un dispositivo e mettilo
   al suo posto.

Il beacon è un punto fisso che definisce una zona: gli allarmi indoor si agganciano alla zona. La
piantina elenca a destra gli allarmi indoor; un clic su un segnaposto porta al messaggio
corrispondente e viceversa.

<a id="cap3-regole"></a>
### Regole di sicurezza: trigger e profili di protezione

Menu **Sicurezza → Regole di allarme** (amministratore o permesso «Escalation e
reperibilità»).

**Scheda Trigger.** Elenca gli eventi del lavoratore, da dove arrivano, se sono critici (aprono un
allarme) o solo registrati, e con quale **priorità** si aprono. Gli allarmi contrassegnati
**salva-vita** (SOS, uomo a terra, immobilità, check-in mancato, perdita di contatto) partono con
priorità **alta**; si possono portare a **media**, mai più in basso: la scelta più bassa viene
rifiutata con una spiegazione. La priorità decide l'ordine in Centrale allarmi (prima i più gravi) e
quali allarmi si contano fra i critici. Gli altri allarmi critici partono a media. Si configurano:
- la priorità di ogni allarme salva-vita (colonna «Priorità» della tabella);
- come instradare l'SOS (SOS oppure uomo a terra) e la sua priorità;
- se anche la sola posizione ferma («dispositivo fermo») va considerata immobilità. L'allarme di
  assenza di movimento inviato dal dispositivo (per esempio dal GH-5200) apre comunque l'allarme;
- durata predefinita e massima del check-in.

La ripetizione delle notifiche non si imposta qui: segue la policy di ogni gruppo in **Escalation e
reperibilità**.

**Scheda Profili di protezione.** Un profilo lega un insieme di **lavoratori** a un **gruppo di
reperibili**, ai **trigger** attivi (SOS, uomo a terra, immobilità, check-in mancato, aree), al
**check-in** e all'**immobilità**. I dispositivi coperti sono quelli assegnati ai lavoratori del
profilo.

I lavoratori si aggiungono uno per uno oppure **collegando un gruppo di persone** (riga «Membri dai
gruppi di persone», **+ collega**): chi entra nel gruppo di persone entra nel profilo, chi ne esce
ne esce, senza altri passaggi. Queste persone hanno l'indicazione «da «nome del gruppo»» e si tolgono
dal gruppo di persone o scollegando il gruppo. Una persona ha un solo profilo: se ne ha già un
altro, resta in quello.

Se il profilo ha un gruppo, gli allarmi di quei lavoratori vanno a quel gruppo, prima di qualunque
altra regola. **SOS, uomo a terra, immobilità e check-in mancato sono sempre attivi per tutti**
(🔒 nella pagina): un profilo non li può spegnere, nemmeno se creato dal kit di attivazione di un
dispositivo che non li gestisce. Il profilo può spegnere solo gli allarmi di area (ingresso e uscita
da aree e siti). Il gruppo del profilo vale anche quando il lavoratore usa un badge registrato a nome di
un collega.

<a id="cap3-escalation"></a>
### Reperibilità (escalation)

Menu **Sicurezza → Reperibilità** (amministratore o permesso «Escalation e
reperibilità»). La voce c'è con qualunque modulo che produce allarmi: Lone Worker, Localizzazione
GPS e badge, IoT o Ronde. Le modifiche valgono subito. La pagina ha sei schede.

**A chi va un allarme (ordine di precedenza)**
1. il gruppo del **profilo di protezione** del lavoratore;
2. il gruppo scelto nel **routing** per quel tipo di allarme;
3. il **gruppo di default**;
4. se non c'è nessuno, e l'allarme è critico, la **rete di ultima istanza**.

**Scheda Gruppi**
1. **+ Nuovo gruppo** (es. «Reperibili notte») e aggiungi i membri: uno per uno, oppure collegando
   uno o più **gruppi di persone** (**+ collega**). Con un gruppo collegato il gruppo di escalation
   resta sempre allineato: chi entra nel gruppo di persone va in coda alla rotazione, chi ne esce
   viene tolto. Queste persone hanno il simbolo 👥; quelle aggiunte a mano non vengono mai toccate.
2. Scegli il **gruppo di default**, che riceve tutto ciò che non ha un routing specifico. Senza,
   un allarme rischia di non arrivare a nessuno.
3. Reperibilità del gruppo: **tutti insieme** oppure **a turni** (orario, giornaliero,
   settimanale, mensile) con durata e passaggio di turno. Fuso orario del gruppo per orari e cambi
   d'ora. **Attiva ora** rende subito reperibile una persona.

Dentro ogni gruppo ci sono sotto-schede:
- **Copertura · passaggio · Slack**: 24 ore su 24 oppure solo fasce orarie e giorni; ora del
  passaggio di turno; canale Slack e avviso automatico di chi è di turno.
- **Policy**: la sequenza dei passi di escalation. Per ogni passo canale (SMS, voce, email, Slack),
  destinatario (reperibile del gruppo, un altro gruppo, una persona, un canale Slack) e attesa
  prima del passo dopo. Si possono riordinare e ripetere N volte. Esempio: passo 1 reperibile,
  passo 2 responsabili, passo 3 direzione. Senza passi personalizzati vale «SMS subito, poi
  chiamata dopo i minuti di fallback».
- **Label**: etichette per ritrovare i gruppi.
- **Playbook**: le istruzioni «cosa fare» per il reperibile, e le note di passaggio turno.
- **Assegnazioni**: coperture aggiuntive con propri membri e finestra (es. «Weekend»).
- **Turni**: il calendario calcolato dei prossimi 30 giorni, in lista o a griglia, filtrabile per
  persona; link calendario (iCal) del gruppo, che si può rinnovare o revocare.

**Scheda Routing**: per ogni tipo di allarme scegli il gruppo. L'elenco comprende tutti i tipi che
aprono un allarme.

**Scheda Notifiche**
- **Fallback vocale**: se l'SMS non riceve risposta entro N minuti parte una chiamata
  (consigliato, predefinito 5).
- **Avvisa sugli aggiornamenti**: il reperibile sa se un collega prende in carico o chiude.
- **Manutenzione**: sospende per 1, 2 o 4 ore l'escalation degli allarmi **non** salva-vita
  (sensori, dispositivi…). A fine finestra arriva un riepilogo unico. **Termina** la chiude subito.
  I salva-vita passano sempre.
- **Il mio calendario reperibilità**: link iCal con i tuoi turni per Google o Apple Calendar.

**Scheda Recapiti**
- Per ogni persona il telefono e lo stato di verifica: **invia codice** (arriva un SMS),
  **inserisci codice**, **prova** (SMS di test). Verifica sempre i recapiti: la verifica conferma che il numero è
  giusto, ma gli avvisi partono anche verso un numero non ancora verificato (meglio un avviso in
  più che uno perso), quindi un numero sbagliato si scopre solo con la verifica.
- Recapiti aggiuntivi (SMS, voce, email) e **regole personali**: quale recapito e dopo quanti
  minuti (es. SMS subito, chiamata dopo 2 minuti). Gli avvisi personali continuano fino alla presa
  in carico, anche se nel frattempo l'escalation è passata al passo successivo.
- **Opt-out**: chi risponde STOP a un SMS non riceve più SMS né chiamate su quel recapito; chi
  durante una chiamata d'allarme preme **9** e lo **conferma premendo di nuovo 9** non riceve più
  le **chiamate** (gli SMS restano) e l'amministratore riceve subito un avviso (email, SMS se il suo
  numero è verificato, registro attività). Solo la persona può annullare l'opt-out: risponde START
  oppure, dall'app, **Riattiva i miei avvisi** e conferma il codice che riceve. L'amministratore può
  solo premere **chiedi riverifica**: la persona riceve per email la richiesta, il recapito resta
  disattivato finché lei non conferma (decisione PO ES-11/ES-13 del 30/11/2026). Lo stato è segnato
  in rosso («SMS disattivati dalla persona») o in arancione («chiamate disattivate»).

Il telefono principale della persona si inserisce in **Persone e permessi** (formato
internazionale, es. `+393331234567`).

**Scheda Assenze & turni**
- **Assenze e sostituzioni**: per un periodo togli una persona e/o metti un sostituto.
- **Pianificazione temporanea**: per un periodo sostituisci la reperibilità del gruppo con blocchi
  «persona + ore».

**Scheda Monitor**
- Diagnostica delle consegne.
- **Heartbeat monitor**: un sistema esterno chiama periodicamente un indirizzo; se smette oltre il
  tempo impostato (predefinito 15 minuti) si apre un allarme, che si chiude da solo alla ripresa.
- **Email → allarme**: un indirizzo email dell'azienda; un messaggio ricevuto lì diventa un
  allarme instradato.

<a id="cap3-ultima"></a>
### Rete di ultima istanza

In **Reperibilità** c'è il riquadro **Rete di ultima istanza**: un elenco di contatti
email e/o SMS dell'azienda (fino a 50). Interviene per un allarme **critico** quando:
- il passo di escalation non ha destinatari (fuori copertura, gruppo senza recapiti);
- l'allarme non ha alcun gruppo (né profilo, né routing, né default);
- tutti i passi sono finiti e nessuno ha preso in carico.

Modalità **tutti insieme** oppure **uno dopo l'altro** (intervallo da 30 secondi a un'ora,
predefinito 2 minuti). La prima presa in carico ferma la catena. Per gli allarmi **salva-vita** (SOS,
uomo a terra, immobilità, check-in mancato, perdita di contatto) la rete **si ripete** finché
qualcuno prende in carico, a intervalli crescenti (5, 10, 20, 40 minuti, poi ogni ora).

**Configurarla è necessario.** Finché è vuota vengono avvisati in automatico gli amministratori e
gli operatori di centrale (SMS se il telefono è verificato, altrimenti email), e la configurazione
guidata la segnala come passo da fare.

<a id="cap3-centrale"></a>
### Centrale allarmi

Menu **Operatività → Centrale allarmi**.
- Schede **Tutti gli allarmi**, **Assegnati a me** e **Allarmi IoT**. Operatore e amministratore partono da *Tutti*;
  reperibile e responsabile da *Assegnati a me* (allarmi presi in carico da te o per cui sei stato
  avvisato).
- Filtri **Aperti · Chiusi · Tutti** con il conteggio; predefinito *Aperti*, ordinati per
  priorità. Gli aperti ci sono tutti; dei chiusi si vedono gli ultimi 300.
- **Ricerca** su tipo, sede, assegnato, stato, priorità, zona, piantina, beacon, riferimento.
- 25 allarmi per pagina. La pagina ricorda scheda e ricerca.
- In alto: chi è **di turno** in questo momento, i check-in in corso e scaduti.
- Ogni allarme è una **scheda**, sul computer come sul telefono (niente scorrimento di lato): a
  sinistra l'icona del tipo (rossa se critico, arancione se alta), poi tipo e lavoratore, la posizione
  a parole (*Interno* con piantina e zona, oppure *Esterno, posizione GPS* con la precisione, oppure
  la sede; niente coordinate: il punto si vede sulla mappa del dettaglio), la sede e chi l'ha in
  carico; a destra gravità, stato, **da quanto** è aperto e il riferimento. Un clic (o Invio dalla
  tastiera) apre il dettaglio. Gli allarmi aperti e non ancora presi in carico hanno il **bordo rosso
  e lampeggiano**; quelli già in carico sono su fondo grigio chiaro.
- Nel dettaglio, in alto, il **nome del lavoratore** in grande, il tipo e l'ora di apertura; sotto il
  pulsante principale (**Prendi in carico** o **Chiudi con esito**) e la **Catena di avviso**: una
  barra in tre tratti (fatto · in corso · da fare) con il passo esatto scritto accanto.
- In alto a destra **live** indica che gli allarmi arrivano in tempo reale (con suono e finestra).
  Se compare «flusso interrotto · riprovo» la console si ricollega da sola e, appena collegata,
  mostra gli allarmi arrivati nel frattempo; finché non è collegata controlla ogni 30 secondi. Chi
  è limitato ad alcune sedi riceve solo gli allarmi di quelle sedi (e quelli senza sede); le
  posizioni dei colleghi in tempo reale le ricevono solo centrale, pianificazione e gestione
  dispositivi.

**Allarme in arrivo.** Da qualunque pagina della console: suono a tre impulsi, finestra rossa
«NUOVO ALLARME» (accumula più allarmi) con tipo, lavoratore, sede e zona o posizione, riferimento
e ora; riga lampeggiante. Sotto il testo dell'allarme più recente compare da sola la **mappa o la
piantina** con il punto in cui si trova il collega; gli altri allarmi della finestra hanno
**Mostra sulla mappa**. Il testo e il suono arrivano subito, la mappa subito dopo: non rallenta mai
la presa in carico. La Centrale si aggiorna da sola a ogni allarme nuovo, preso in carico o
chiuso, senza perdere la ricerca, la scheda e la pagina che stai guardando.
- **Allarmi salva-vita** (SOS, uomo a terra, immobilità, check-in mancato, perdita di contatto): il
  suono **si ripete** ogni 10 secondi (Parametri dell'azienda → *Suono dell'allarme salva-vita in
  console: ripetizione*, da 3 a 60 s; non si può spegnere) **finché qualcuno non prende in carico**
  l'allarme: da questa o da un'altra postazione, dall'app, rispondendo all'SMS o alla chiamata,
  anche con «Prendi in carico tutti». Nella finestra c'è **Prendi in carico** su ogni salva-vita e la
  nota «il suono si ripete finché qualcuno non lo prende in carico»; la riga presa in carico mostra
  «✓ preso in carico». La finestra **non si chiude cliccando fuori** (un clic accidentale non la
  nasconde): si chiude con **Chiudi** o **Vai alla Centrale**, ma il suono continua fino alla presa
  in carico. Se la console viene ricaricata (anche da sola) con un salva-vita ancora aperto, finestra
  e suono ripartono.
- **Altri allarmi**: un solo suono; la finestra si chiude anche cliccando fuori.
- **Audio disattivato.** Il browser blocca il suono finché non si fa un clic sulla pagina (per
  esempio dopo un ricaricamento automatico o un riavvio del PC). In quel caso in alto compare
  **«🔇 Audio disattivato — clicca per attivare»**: cliccalo e il suono torna attivo (il banner
  sparisce).

**La coda.** Gli allarmi aperti sono in ordine di urgenza: prima quelli che nessuno ha ancora preso
in carico, poi i più gravi, poi quelli che aspettano da più tempo. La colonna **Da quanto** conta il
tempo dall'apertura, secondo per secondo, in rosso finché nessuno prende in carico.

**Gestire un allarme** (clic sulla riga). Su uno schermo largo (almeno 1200 px) il dettaglio si apre
**accanto all'elenco** e resta aperto mentre lavori; su schermi più stretti si apre il pannello a
destra. In alto trovi, nell'ordine:
- gravità, stato e **da quanto aspetta**;
- **dove è arrivata la catena di avviso** (es. «passo 2 · ultimo avviso alle 10:52», oppure «tutti i
  passi avvisati: è scattata la rete di ultima istanza»);
- le azioni: **Prendi in carico** (ferma l'escalation) o **Chiudi con esito**, **Chiama** il
  lavoratore (se il suo telefono è registrato in Persone e permessi) e **Indicazioni** stradali fino
  alla sua posizione (solo se il superadmin ha impostato un navigatore);
- **Dove si trova**: la **piantina** (interno) o la **mappa** (esterno) con il segnaposto e il nome
  del collega, il cerchio della precisione del GPS, sotto in piccolo le coordinate con **Copia
  coordinate** (da dettare ai soccorsi), *Mostra indirizzo* e *Apri in mappa* quando il superadmin
  li ha impostati; *Apri piantina* porta alla pagina Piantine (vedi
  [Posizioni su mappa e piantina](#cap3-posizioni));
- lavoratore, telefono, dispositivo, sede, assegnatario, riferimento, e chi è **reperibile adesso**;
- **Assegna** a un collega, **aggiungi una nota**;
- **Chiudi** con l'esito (es. «risolto sul posto»);
- cronologia completa con l'ora di ogni passo (e la data, se non è di oggi): avvisi inviati,
  risposte, presa in carico, note, rete di ultima istanza;
- **Aiuto dell'AI**, se attivo ([capitolo 8](#cap8)): **Sintesi AI** e **Suggerimento di smistamento**
  (vedi sotto).

Ogni allarme ha un riferimento breve (es. `#AB12CD34`), lo stesso che arriva nei messaggi.

**Suggerimento di smistamento** (lotto 2 AI, 01/12/2026). Nella sezione **Aiuto dell'AI** del dettaglio,
per chi gestisce gli allarmi. Parte **solo quando premi il pulsante**: la scheda, la finestra
dell'allarme, il suono, la mappa e **Prendi in carico** non lo aspettano mai, e puoi prendere in carico
mentre l'AI sta scrivendo. Il risultato è un elenco numerato di cosa fare adesso, per esempio:
1. chiama il lavoratore;
2. se non risponde, chiama il collega in servizio nella stessa sede o il reperibile (per nome);
3. cosa controllare (batteria scarica, contatto perso);
4. quando chiamare i soccorsi, secondo le indicazioni del gruppo di reperibilità e del tipo di allarme.

Ogni passo ha accanto le sue **fonti** come pulsanti: «Cronologia · 10:25» evidenzia la voce della
cronologia, il nome del dispositivo evidenzia la riga *Dispositivo*, un allarme precedente si apre;
reperibili, colleghi e indicazioni del gruppo sono descritti nell'elenco **Fonti** sotto i passi. In
testa compaiono il fornitore AI e il **periodo dei dati** (dall'apertura dell'allarme ad adesso; gli
allarmi precedenti dello stesso lavoratore o dispositivo degli ultimi 30 giorni, Parametri dell'azienda →
*Sintesi e smistamento AI: allarmi precedenti considerati*). È **solo un suggerimento**: non prende in
carico, non chiude e non avvisa nessuno. Se l'AI cita un dato che non esiste, il riferimento viene tolto
e la pagina lo dice; un passo senza fonte è segnato «senza fonte: da verificare». Se l'AI non risponde,
risponde vuoto o senza elenco, compare un messaggio in parole e il dettaglio resta tutto utilizzabile.

**Aggiungi come nota.** Sotto la sintesi o il suggerimento: chiede conferma e salva il testo come
**nota dell'allarme a tuo nome**, con in testa «[Suggerimento di smistamento · testo generato dall'AI
(fornitore), da verificare]». In cronologia compare come **Nota con testo dell'AI**. L'AI da sola non
scrive mai nulla sull'allarme. Il marchio lo mette il sistema solo per un testo che l'AI ha davvero scritto
per te nelle ultime 24 ore (ne tiene l'impronta, non il testo): un testo cambiato a mano è segnato «testo
generato dall'AI e modificato da chi firma la nota»; un testo dell'AI resta marcato anche se lo si incolla
come nota normale; un testo qualsiasi non può essere fatto passare per testo dell'AI.

**Dati sulla salute.** Con un fornitore AI esterno, per uomo a terra, cadute, immobilità e allarmi nati
da misure sanitarie i pulsanti sono **disattivati con il motivo** (art. 9 GDPR) e nulla parte verso il
fornitore. Il suggerimento di smistamento, che riguarda anche questi allarmi, si usa solo con un server
AI interno all'azienda: con un fornitore esterno il pulsante è disattivato per tutti gli allarmi, con il
motivo.

**Passaggio di consegne** (lotto 2 AI). Pulsante in testata della Centrale e di «Assegnati a me» per chi
gestisce gli allarmi (operatore, amministratore, responsabile, reperibile). Si apre un pannello con il periodo (**Ultime ore**, predefinito 8: Parametri dell'azienda
→ *Passaggio di consegne: periodo proposto*; si cambia ogni volta da 1 a 72) e:
- i **conteggi** calcolati dal sistema: allarmi aperti, presi in carico e non chiusi, chiusi nel periodo,
  check-in scaduti, catene di avviso esaurite, avvisi non riusciti, allarmi senza reperibili
  raggiungibili, numeri in STOP;
- gli elenchi: allarmi **ancora aperti** (sempre **tutti i salva-vita**, segnati «salva-vita», poi gli
  altri dal più grave e dal più recente, fino a 50, con il passo della catena di avviso), **presi in
  carico** con chi li ha (stessa regola), **chiusi** nel periodo con l'esito, **check-in scaduti**, **anomalie
  della catena di avviso**, persone del gruppo di reperibilità con il **numero in STOP** (non ricevono gli
  SMS), **reperibili** adesso e al prossimo cambio, **note di passaggio turno** dei gruppi. Ogni voce apre
  il suo allarme. Quando un elenco è accorciato compare «e altri N»: i riquadri dicono sempre il totale vero;
- **Scrivi la bozza con l'AI** (se il processo *Bozza del passaggio di consegne* è acceso): un testo in
  parole marcato «Bozza scritta dall'AI · fornitore · da rileggere», con gli allarmi citati cliccabili. I
  numeri esatti restano quelli dei riquadri: se la bozza ne riporta altri, valgono i riquadri. Con un
  fornitore esterno il pulsante è disattivato con il motivo (la bozza elenca anche uomo a terra e
  immobilità), ma conteggi ed elenchi restano;
- **Note per il turno successivo**, scritte da te;
- **Copia il testo** (conteggi, elenchi, bozza e note, da incollare in un messaggio) e **Salva le
  consegne**: con conferma; i conteggi li ricalcola il sistema per lo stesso periodo, che deve finire
  adesso (se il pannello è aperto da più di qualche minuto, premi **Aggiorna** prima di salvare). Nelle
  consegne salvate le persone sono registrate come riferimento, non per nome né per email: alla lettura
  compare il nome di adesso («persona anonimizzata» dopo una cancellazione dei dati personali). Le email
  scritte nelle note diventano nomi. Una bozza dell'AI cambiata a mano è segnata «modificata».

Chi entra in turno trova in testata **Ultime consegne: data · autore**: un clic apre le consegne salvate
com'erano (gli elenchi aprono gli allarmi come sono adesso). Le consegne salvate sono anche in fondo al
pannello. Chi è limitato ad alcune sedi vede solo gli allarmi delle sue sedi (e quelli senza sede) e
legge solo le consegne di chi aveva le stesse sedi o meno.

**Rapporto sull'allarme** (D.Lgs 81/08, P1-2 del piano AI; lotto 3 AI, 01/12/2026). Nel dettaglio di
un allarme **preso in carico o chiuso** c'è la sezione **Rapporto sull'allarme**: elenca le versioni già
firmate (si aprono con un clic) e, per chi gestisce gli allarmi, il pulsante **Prepara il rapporto** (o
**Nuova versione del rapporto**). Si apre un pannello marcato **BOZZA** con:
- **Dati calcolati dal sistema**, che non si modificano: tipo (salva-vita sì/no), lavoratore, dispositivo,
  sede, dove si trovava (in parole), orari di apertura, primo avviso, presa in carico e chiusura con chi li
  ha fatti, durate (dall'apertura alla presa in carico, dal primo avviso alla presa in carico,
  dall'apertura alla chiusura), situazione della catena di avviso, passi avvisati, avvisi inviati e non
  riusciti, rete di ultima istanza, esito;
- **Cronologia della risposta**: tutte le voci con data e ora;
- **Persone coinvolte** (solo i nomi) e cosa hanno fatto (lavoratore, ha preso in carico, ha chiuso,
  avvisato dalla catena di avviso, ha scritto una nota);
- quattro sezioni in parole da scrivere o correggere: **Cosa è successo**, **Esito**, **Fattori
  contributivi**, **Azioni correttive**. Partono tutte «DA COMPILARE».

**Scrivi la bozza con l'AI** (se il processo *Bozza del rapporto sull'allarme* è acceso) riempie le sezioni
ancora da compilare: ogni frase ha le sue **fonti** come pulsanti (una voce della cronologia, una persona, il
dispositivo) che evidenziano il dato; un riferimento inventato viene tolto e la pagina lo dice; dove i dati
non bastano (di solito fattori contributivi e azioni correttive, che decide chi fa l'indagine) l'AI lascia
«DA COMPILARE». Se l'AI scrive un numero che non è nei dati del sistema (un orario, una durata) compare
«Numeri da verificare». Le sezioni che hai già scritto restano tue. Ogni sezione dice da dove viene il
testo: **Testo dell'AI**, **Testo dell'AI modificato da te**, oppure niente se l'hai scritto tu.

Con un fornitore AI **esterno** all'AI vanno solo i dati strutturati (orari, persone, catena di avviso):
**note, esito e testi liberi della cronologia no**, perché possono contenere dati sulla salute; la pagina lo dice
sotto il pulsante e le parti narrative restano da scrivere a mano. Con un server AI interno all'azienda vanno
anche le note (senza email, telefoni e coordinate).

**Nuova versione del rapporto** parte dal testo dell'ultima versione firmata: le fonti sono riportate ai dati di
adesso e una sezione scritta dall'AI resta marcata come tale («Testo dell'AI della versione precedente», oppure
«modificato» se la cambi).

**Firma e salva** chiede conferma: il rapporto porta il tuo nome come persona che lo **convalida e firma**
(mai l'AI) e diventa la **versione 1, 2, …**: una versione firmata non si modifica più; per correggerla si
salva una nuova versione. Se nel frattempo un collega ha salvato una versione, o se i dati dell'allarme sono cambiati
(una nuova voce di cronologia, un nuovo assegnatario), il salvataggio si ferma: la pagina ricarica i dati e
chiede di controllare le fonti prima di firmare di nuovo. Il rapporto firmato mostra nome e ruolo di chi
l'ha firmato com'erano alla firma. I dati del sistema li ricalcola il server al salvataggio; i riferimenti che
non esistono vengono tolti anche lì; il marchio «testo dell'AI» lo mette il sistema (un testo qualsiasi
non può essere fatto passare per testo dell'AI, un testo dell'AI resta marcato anche se incollato). Nel
rapporto firmato ogni sezione dice «Testo dell'AI · fornitore», «Testo dell'AI modificato da chi firma» o
«Da compilare».

**Stampa** apre la stampa del browser con il solo rapporto (si può salvare in PDF dalla finestra di
stampa); **Copia il testo** copia il rapporto in testo semplice, con le fonti in parole. Valgono sia per la
bozza sia per una versione firmata.

Chi è limitato ad alcune sedi prepara e legge i rapporti solo degli allarmi delle sue sedi. Con un
fornitore AI esterno, per **uomo a terra, cadute, immobilità e allarmi nati da misure sanitarie** il
pulsante dell'AI è **disattivato con il motivo** (art. 9 GDPR) e nulla parte verso il fornitore: il
rapporto si scrive e si firma lo stesso, a mano. Al fornitore AI non vanno mai email, numeri di telefono o
coordinate (anche se scritti nelle note o nell'esito).

**Sul telefono** (schermo stretto, es. il reperibile fuori sede) la Centrale mette **gli allarmi
subito sotto il titolo**: l'avviso di consegna di prova scende sotto l'elenco, l'avviso licenze,
l'esportazione, le operazioni in blocco e il pulsante dell'assistente non compaiono, e la tabella
mostra Tipo (chi e dove), Assegnato, Stato e Priorità; sede e riferimento sono nel dettaglio.

**Priorità a parole.** La colonna Priorità mostra **Critica**, **Alta**, **Media** o **Bassa** con
un'icona (prima erano pallini colorati): è la stessa scala delle Regole di sicurezza. Solo «Critica»
è un'etichetta rossa piena.

**Colori dei pulsanti.** In tutta la console il **rosso indica un pericolo**: i pulsanti delle azioni
normali (Salva, Nuovo, Prendi in carico…) sono scuri; i pulsanti che eliminano o revocano qualcosa
hanno il bordo rosso e, nella finestra di conferma, il tasto evidenziato è «Annulla». Nell'app del
lavoratore l'unico pulsante rosso pieno è l'**SOS**.

**Colori degli stati.** Ogni stato ha un colore che dice cosa fare: rosso pieno = critico o in
escalation; rosso tenue = aperto da gestire, scaduto, non riuscito; arancione = in attesa, sospeso,
da verificare; blu = preso in carico, in corso, pianificato; verde = chiuso, completato, attivo;
grigio = annullato, bozza, terminato. Passando il mouse su una riga cliccabile la riga si scurisce
appena (non diventa più rosa: il rosa è riservato agli allarmi aperti).

**Operazioni in blocco** (operatore, amministratore, solo da computer): **Prendi in carico tutti** e **Chiudi
tutti**. «Chiudi tutti» lascia aperti i salva-vita; per chiudere anche quelli serve una seconda
conferma: «ho verificato che ogni persona è al sicuro».

<a id="cap3-posizioni"></a>
### Posizioni su mappa e piantina

Le sole coordinate («45,48495, 9,20455») a una persona non dicono nulla. Per questo, dove la console
mostra una posizione, la disegna su una piccola mappa con il segnaposto:
- **All'esterno** (GPS): la mappa con lo sfondo impostato dal superadmin (senza servizio delle mappe
  lo sfondo è neutro a griglia, ma il punto è comunque esatto), il **segnaposto** con il nome del
  collega o del dispositivo e un **cerchio** che mostra la precisione del GPS (più è grande, meno
  è precisa la posizione). Quando c'è un riferimento, si vede anche la sua area tratteggiata in
  verde: il raggio della commessa per una presenza «fuori area», il raggio del checkpoint per una
  punzonatura GPS.
- **All'interno** (beacon): la **piantina** dell'edificio con il segnaposto sul beacon e, in grande,
  il **nome della zona** (es. *Magazzino ricambi*), la piantina e il piano. Dentro un edificio la
  piantina è più precisa del GPS: se l'allarme ha entrambe le posizioni si apre la piantina e il
  pulsante **Mappa esterna** passa all'altra.
- Se il beacon non è ancora stato messo su una piantina, al posto della piantina c'è la spiegazione
  «Posizione sulla piantina non disponibile» con il nome del beacon: chi gestisce i dispositivi lo
  posiziona in **Mappa → Piantine**, con *sulla mappa*.
- Le **coordinate** restano disponibili, in piccolo sotto la mappa, con **Copia coordinate** (da
  dettare ai soccorsi o da incollare in un navigatore). **Mostra indirizzo** c'è solo se il
  superadmin ha impostato il servizio di ricerca indirizzi e la richiesta parte solo quando lo
  premi; **Apri in mappa** solo se ha impostato una mappa esterna.
- La mappa si usa anche da tastiera (Tab per raggiungerla, frecce per spostarla, + e − per lo
  zoom) e il lettore di schermo legge chi è e dove (es. «Piantina «Capannone A»: Mario Rossi nella
  zona Magazzino ricambi»).

Dove la trovi: finestra **NUOVO ALLARME**, dettaglio dell'allarme in **Centrale** («Dove si trova»),
**Assegnati a me** (aperta sull'allarme più urgente, *Mostra sulla mappa* sugli altri), elenco della
**Mappa allarmi** (*Mostra sulla piantina* per gli allarmi interni senza GPS), **scheda del
dispositivo** (ultima posizione e percorso recente), **Report sicurezza → Movimenti** (*Mostra sulla
mappa* su ogni sosta), **ronde** (checkpoint GPS e punzonature GPS), **presenze «fuori area»** della
commessa (*Mostra dove*) e, nell'app del lavoratore, la **scheda dell'intervento** (luogo del lavoro).
Le liste lunghe non disegnano una mappa per riga: la mappa nasce solo quando la apri.

**Scegliere una posizione.** Dove si inserisce un punto (sede, cantiere, zona meteo, checkpoint GPS
delle ronde, punto esterno di un beacon) si fa clic sulla mappa o si trascina il segnaposto; per il
checkpoint il cerchio mostra il raggio in cui la punzonatura è valida. Le caselle di latitudine e
longitudine restano sotto **Coordinate (avanzato)** per chi le ha già.

<a id="cap3-scatta"></a>
### Cosa succede quando scatta un allarme

Esempio: Mario, solo in un capannone, cade e il badge segnala «uomo a terra».

1. L'allarme compare subito in Centrale con suono e finestra rossa: «Uomo a terra – Mario –
   Capannone A, zona Verniciatura».
2. Il reperibile del gruppo riceve un SMS del tipo: «ALLARME Uomo a terra - mario@… - Capannone A -
   posizione https://… Rispondi OK 1a2b3c4d per prenderlo in carico. La chiusura si fa con l'esito
   dalla console o dall'app.»
3. Se non risponde entro i minuti del fallback, riceve una chiamata: **1** prende in carico.
4. Se ancora nessuno risponde, la policy passa al gradino successivo (es. i responsabili). Alla
   fine, la rete di ultima istanza.
5. Il primo che prende in carico (da SMS, chiamata o console) ferma la catena. Gli altri, se lo
   hanno scelto, ricevono l'aggiornamento.
6. Chi interviene chiude l'allarme con l'esito.

**Rispondere a un SMS**: la parola deve essere la **prima** del messaggio. `OK`, `ACK`, `1` o
`PRESO` = presa in carico; `CHIUDI` o `RISOLTO` = chiusura, ma solo per gli allarmi non salva-vita
(su un salva-vita vale come presa in carico e la risposta lo dice: «PRESO IN CARICO, non chiuso»).
In ogni caso YW registra chi ha risposto (la persona del numero), aggiorna subito la Centrale e
avvisa gli altri reperibili. Il codice dopo la parola indica
l'allarme. Senza codice la risposta vale solo se hai un unico allarme da gestire; altrimenti ricevi
l'elenco dei codici. Valgono solo gli allarmi per cui quel numero è stato avvisato.

Con molti allarmi aperti YW serve per primi quelli a priorità più alta: un SOS non resta in coda.

<a id="cap3-consegna"></a>
### Consegna reale, di prova o simulata

Gli avvisi fuori dalla console (SMS, chiamate, email, Slack) dipendono dai **canali di consegna**
configurati dal superadmin. La consegna può essere:
- **reale** — SMS e chiamate arrivano davvero ai telefoni;
- **di prova** — gli avvisi vanno a un ricevitore di test, non ai telefoni;
- **simulata** — nessun canale configurato: nessun reperibile viene avvisato.

Se la consegna non è reale, chi segue gli allarmi vede in Centrale e in Escalation l'avviso **«Gli
allarmi non arrivano ai reperibili»** (o «di prova»). In quel caso avvisa subito il superadmin. La
Centrale in console continua comunque a mostrare gli allarmi.

<a id="cap3-report"></a>
### Mappa e report

**Mappa** (Operatività), con le schede:
- **Allarmi**: allarmi con posizione, interni ed esterni, filtrabili per periodo e tipo. Un clic
  su una riga dell'elenco centra la mappa sul segnaposto con un anello pulsante e un riepilogo;
  gli allarmi senza coordinate aprono direttamente l'allarme; quelli interni con il beacon su una
  piantina hanno **Mostra sulla piantina**. Il riepilogo di un segnaposto dice la sede e la
  precisione, con **Copia coordinate**.
- **Dispositivi**: posizioni in tempo reale, aree, presenza nelle aree.
- **Cantieri**: i cantieri sulla mappa (modulo Cantieri).

**Report sicurezza** (Analisi): **Allarmi** (totale, critici, aperti, presi in carico, tempo
medio di risposta) e **Movimenti** (percorsi, soste, presenza nelle aree), con export CSV, TXT e
PDF. Distanza e soste dei Movimenti si calcolano come nella scheda del dispositivo: i salti di
posizione impossibili (errori del GPS) non contano e ogni report copre al massimo 31 giorni.
Un operatore assegnato a certe sedi vede posizioni, percorsi e presenze solo dei dispositivi di
quelle sedi.

---

<a id="cap4"></a>
## 4. L'app del lavoratore sul telefono

Si apre dal browser del telefono all'indirizzo dell'azienda, percorso `/worker/`. Si può
installare sulla schermata principale come un'app. Si accede con azienda (se non è già nel
dominio), email e password.

L'app mostra solo le funzioni dei moduli attivi.

| Sezione | Quando compare |
|---|---|
| SOS | uno tra Lone Worker, Localizzazione GPS e badge, IoT, Ronde |
| Condivisione posizione, check-in | modulo Lone Worker |
| Turno e turni pianificati | modulo Forza lavoro e turni |
| Oggi (Adesso, La giornata), Mappa, Interventi | modulo Interventi |
| Ronde | modulo Ronde e punzonature |
| Note di lavoro (diario) | modulo Forza lavoro e turni o Interventi |
| Assistente AI sul campo, dettatura AI | se l'amministratore ha attivato quelle funzioni AI |

### Barra «Sei protetto»
In cima alla schermata Oggi (con il modulo Lone Worker) una scheda dice in un colpo d'occhio se la
centrale ti può aiutare:
- **Sei protetto** (cerchio verde con lo scudo): la posizione arriva e c'è rete;
- **Protezione incompleta** (cerchio e bordo arancioni): manca qualcosa, e una riga dice cosa fare, per esempio
  «Attiva la condivisione posizione: tocca qui», «Consenti la posizione a questa app nelle
  impostazioni del telefono», «In attesa del segnale GPS» o «Senza rete la centrale non riceve
  posizione e check-in».

Sotto il titolo una riga grigia riassume, separati da un punto (in colore quando c'è un problema):
- posizione: **GPS ±8 m** (con la precisione), **GPS in attesa**, **GPS negato** o **Posizione
  spenta**;
- rete: **Rete ok** o **Senza rete**;
- batteria: **Batteria 64%**, in arancione sotto il 20% se il telefono non è in carica (solo sui
  telefoni che la comunicano al browser, per esempio Android con Chrome; su iPhone e con Firefox non
  compare);
- **Conferma in attesa di rete** se la conferma di un check-in aspetta il segnale.

A destra, mentre un check-in è attivo, il **tempo che manca** (per esempio **12:40 al check-in**;
rosso nell'ultimo minuto).

La barra si aggiorna da sola. Toccandola l'app scorre al riquadro che serve: Condivisione posizione
se manca la posizione, altrimenti Check-in.

### SOS
Premi il pulsante rosso **SOS** (al centro della barra in basso, oppure quello grande in Oggi). Si apre a tutto schermo **«Invio SOS tra 3… 2… 1…»** con la
vibrazione: allo zero la centrale viene allertata con la tua posizione. **Invia subito** lo manda senza
aspettare; **Annulla** (o il tasto Esc) lo ferma se l'hai premuto per sbaglio, per esempio in tasca o
con i guanti, e nessuno viene avvisato. La posizione si legge già durante il conto alla rovescia. Il
pulsante c'è se in azienda è attivo almeno uno tra Lone Worker, Localizzazione GPS e badge, IoT e
Ronde: gli stessi moduli che portano la Centrale allarmi.
- **Dopo l'invio** resta in basso un riquadro con lo stato del tuo SOS, che si aggiorna da solo:
  «SOS ricevuto dalla centrale · ora» → «**Giulia Verdi** ha preso in carico il tuo SOS · ora» (il
  nome di chi ha risposto da console, app, SMS o chiamata) → «Il tuo SOS è stato chiuso dalla
  centrale». Il riquadro ha sempre **Chiama 112**; si chiude con **Chiudi** solo dopo la presa in
  carico. Resta anche se ricarichi l'app (per 12 ore). Vedi solo il tuo SOS, mai quelli dei colleghi.
- Quando l'app ha la barra in basso, l'**SOS** è anche al centro della barra: un pulsante rotondo
  rosso, più grande e rialzato, raggiungibile col pollice in ogni scheda. Fa lo stesso conto alla
  rovescia di 3 secondi. Se la barra non c'è (solo la schermata Oggi), resta il pulsante grande e,
  con lo schermo scorso in basso, compare in alto il pulsante **SOS** piccolo: l'SOS è sempre a
  portata.
- L'SOS viene salvato sul telefono prima ancora di leggere la posizione e riprovato da solo
  (anche se chiudi l'app, ricarichi la pagina o la rete torna dopo) finché la centrale non lo
  riceve. I tentativi ripetuti non creano doppioni.
- Finché non è consegnato vedi un avviso rosso «SOS non ancora consegnato» con il pulsante
  **Chiama 112**. Se sei in pericolo, chiama subito i soccorsi.
- **Senza rete** l'app si apre lo stesso con il pulsante SOS (ricorda il tuo accesso e le funzioni
  attive): in alto compare «Senza rete» con **Chiama 112**, l'SOS premuto resta in coda e parte da
  solo appena torna il segnale. Quando c'è rete l'app si aggiorna sempre all'ultima versione.
  Se la rete cade **mentre usi l'app**, in alto compare «Senza rete»: l'SOS resta disponibile, ma
  finché manca la rete la centrale non riceve check-in e posizione. L'avviso sparisce da solo quando
  la rete torna. (Se l'azienda non ha l'SOS questo avviso non compare: lo dice la fascia arancione
  «Senza rete» degli interventi.)
- Gli avvisi di sicurezza («SOS non consegnato», «Chiama 112», «Stai bene?») stanno sempre sopra
  la barra in basso e sopra le schede aperte; le conferme brevi (es. «SOS annullato») compaiono in
  alto, sotto la testata.
- Se in azienda non c'è nessun modulo che possa vedere l'SOS, l'app non lo accetta e ti dice di
  chiamare i soccorsi.
- Se il tuo accesso è scaduto (per esempio dopo molti giorni senza usare l'app, o se l'amministratore
  ti ha scollegato) l'avviso diventa «SOS NON inviato: accesso scaduto», con **Chiama 112**, e l'app
  mostra la schermata di accesso. Appena rientri con la password l'SOS in attesa parte da solo. Anche
  la schermata di accesso ha il collegamento «Chiama il 112». Mentre usi l'app l'accesso si rinnova
  da solo: non scade a metà turno.

### Condivisione posizione
**Condividi posizione** fa vedere alla centrale dove sei mentre lavori. **Interrompi
condivisione** la ferma. Serve il permesso di posizione del telefono. L'etichetta dice com'è davvero:
- **attiva** — la posizione arriva; il testo indica la precisione (es. ±8 m);
- **in attesa del GPS** — appena avviata o segnale debole: l'app continua a provare;
- **non funziona** (rossa) — il telefono nega il permesso di posizione: apri le impostazioni del
  telefono, consenti la posizione per l'app e premi **Riprova**. Finché non funziona la centrale non
  sa dove sei;
- **spenta** (arancione) — la condivisione non è attiva.

### Check-in
1. Nel riquadro **Check-in di sicurezza** scegli entro quanto confermerai che stai bene con uno dei
   pulsanti arrotondati **15**, **30**, **60**, **120** (sono minuti, scritto in alto a destra) (compaiono solo quelli entro il massimo
   deciso dall'azienda; è già scelto il valore predefinito dell'azienda). Per un altro valore tocca
   **Altro…** e scrivi i minuti.
2. Premi **Avvia check-in · 30 min** (il pulsante ripete i minuti scelti).
3. Prima della scadenza premi **Conferma presenza**. Quando manca **un minuto** il telefono vibra ed
   emette un breve bip (una volta sola) e il conto alla rovescia diventa rosso con «meno di un minuto:
   conferma ora». È un avviso dell'app aperta, non una notifica.
4. Se non confermi, la centrale riceve l'allarme «Check-in mancato».

**Senza rete:** se premi **Conferma presenza** mentre manca il segnale, la conferma resta salvata sul
telefono e il riquadro dice «Conferma in attesa di rete: verrà inviata appena torna il segnale».
L'app la riprova da sola appena torna la rete e ogni 15 secondi (anche dopo aver chiuso e riaperto
l'app); **Riprova ora** la manda subito. Il conto alla rovescia resta a schermo: se la scadenza passa
prima che la conferma arrivi, la centrale riceve comunque l'allarme. Uscendo dall'app (**Esci**) la
conferma in attesa viene cancellata.

### Turno
- **Inizia turno** / **Termina turno**: l'app conferma che il server ha registrato l'inizio e la
  fine.
- Durante il turno l'app è **sorvegliata**: tienila aperta e il telefono acceso. Se tace troppo
  a lungo ricevi prima un SMS di preavviso, poi parte l'allarme di perdita di contatto.
- **Turni pianificati**: i turni futuri; **Conferma turno** per quelli da confermare.

### «Stai bene?»
Se sei fermo da troppo tempo (quando l'immobilità è attiva) compare a tutto schermo «Stai bene?»
con suono e vibrazione. Tocca **Sto bene** per far ripartire il conteggio. Se non rispondi parte
l'allarme.

### Notifiche di sicurezza (push)

Nella schermata Oggi compare **Attiva le notifiche di sicurezza** (solo se la tua azienda usa il
controllo di immobilità e tiene acceso il parametro «Notifica push del «Stai bene?»»). Premendo
**Attiva le notifiche** il telefono chiede il permesso: consentilo. Da quel momento, se resti fermo
a lungo, il «Stai bene?» arriva anche con il telefono in tasca o a schermo bloccato; toccando la
notifica si apre l'app sulla domanda e **Sto bene** azzera il conteggio.

Cosa viene inviato e a chi: la notifica passa dal servizio di notifiche del tuo telefono (Google
per Android/Chrome, Apple per iPhone, Mozilla per Firefox, Microsoft per Edge). Contiene solo un
codice («stai bene» o «prova») e i secondi che mancano all'allarme, cifrati per il tuo telefono:
nessun nome, posizione, azienda o altro dato personale. È l'unica eccezione approvata alla regola
per cui YouWorkforce non si collega a servizi esterni. Su iPhone le notifiche funzionano solo con
l'app aggiunta alla schermata Home (iOS 16.4 o successivo). Se le notifiche sono bloccate, il
«Stai bene?» compare solo ad app aperta.

**Avvisi d'allarme disattivati** (per i reperibili): se hai risposto STOP o hai disattivato le
chiamate con il tasto 9, l'app lo mostra e offre **Riattiva i miei avvisi**: ricevi un codice
(con una chiamata se gli SMS sono disattivati) e lo confermi. Solo tu puoi riattivarli.

### Com'è fatta l'app
L'app si compone da sola secondo i moduli attivi dell'azienda.

**Barra in basso** (le voci che servono, al massimo cinque):

| Voce | Modulo |
|---|---|
| **Oggi** | sempre |
| **Mappa** e **Interventi** | Interventi |
| **Ronde** | Ronde e vigilanza |
| **Note** | Forza lavoro e turni o Interventi |

La barra è **staccata dai bordi** dello schermo e arrotondata. Con l'SOS attivo, al centro c'è il
pulsante rotondo rosso **SOS** (60 px).

**In alto:** la data, **Ciao, nome**, la tua squadra, le tue iniziali e il menu (lingua, tema
chiaro/scuro, esci).
Quando **non** c'è la barra in basso, nella testata compare anche il pulsante **SOS** piccolo appena
quello grande di «Oggi» esce dallo schermo scorrendo.

### Oggi
Dall'alto in basso, solo i blocchi dei moduli attivi:
- barra **Sei protetto** (Lone Worker);
- **SOS** grande (Sicurezza);
- **Meteo** (modulo Meteo): temperatura, condizioni, pioggia, vento e la striscia oraria per la zona
  della squadra. È sempre il meteo di oggi;
- **Turno** (Forza lavoro e turni): inizia e termina;
- **Adesso** (Interventi): il prossimo intervento in una scheda scura (grafite nel tema scuro), con
  - orario, lavoro e luogo;
  - quantità, mezzi, accesso e meteo a quell'ora, con gli avvisi;
  - il pulsante del passo successivo, largo e bianco: **Sono arrivato** → **Inizia il lavoro** →
    **Completa**; accanto, più piccolo, **Naviga**. **Apri la scheda dell'intervento** apre tutti i
    dettagli;
- **La giornata**:
  - la sequenza delle tappe in ordine, con il tempo di viaggio tra una e l'altra;
  - in rosso la tappa attuale, in verde le fatte, in arancione i tempi stretti («si sovrappone al
    precedente»);
  - i mezzi da ritirare e **Apri il percorso della giornata nel navigatore** (solo se il
    superadmin ha impostato un navigatore; di base non c'è);
- **Check-in** e **Condivisione posizione** (Sicurezza), **Turni pianificati** (Forza lavoro e
  turni).

Se oggi non hai interventi, l'app mostra da sola la **prossima giornata** con lavoro (es. lunedì) e
lo dice in un riquadro. Senza rete resta l'ultima copia scaricata: è legata a chi l'ha scaricata e
non si mostra mai a un'altra persona che entra sullo stesso telefono. Il telefono tiene solo le
copie di ieri, oggi e domani.

**Esci** cancella dal telefono la giornata, le bozze di rapporto e di segnalazione e le note in attesa
di chi esce (resta solo un SOS ancora da consegnare). Su un telefono condiviso, bozze e note sono di chi
le ha scritte: non partono e non si vedono a nome di un altro che entra, e restano lì finché rientra lui. Prima prova a inviare quello che è in attesa; se manca la rete chiede
conferma: «Ci sono N rapporti o note non ancora inviati… Esci e cancella / Annulla». Se hai **azioni
da inviare** (vedi sotto) lo dice prima, in chiaro: «Hai 1 azione non ancora inviata…: manca la rete. Se
esci si perde e non parte più: andrà rifatta.» con **Esci e perdi le azioni** / **Annulla**.

### Senza rete: le azioni partono dopo
In campo la rete manca spesso. **Sono arrivato / Siamo arrivati**, **Inizia il lavoro**, **Completa**
e **Invia rapporto**, le presenze (**Sono arrivato** / **Vado via**, **Chi c'era**, **Segna per lui**),
le **foto** dell'intervento e **Segnala problema / lavoro extra** (con le foto) funzionano anche senza
rete: l'azione resta salvata sul telefono con l'**ora in cui l'hai fatta** e parte da sola appena torna
il segnale, nell'ordine in cui le hai fatte (anche se chiudi l'app: partono alla prossima apertura).
- In cima compare la fascia arancione **Senza rete · 3 azioni da inviare** (con la rete, finché non
  sono partite: «3 azioni in invio»); in «Oggi» il riquadro **Da inviare** elenca le azioni, ognuna
  **IN ATTESA** (es. «Siamo arrivati · Potatura siepi · alle 9:02», «2 foto dopo · 3,1 MB»).
- La giornata mostra subito quello che hai fatto (es. «Lavoro avviato · da inviare»); nella scheda le
  foto in attesa si vedono già nei riquadri PRIMA e DOPO («2 foto · 2 da inviare») e le segnalazioni
  in attesa sono segnate **In attesa di rete**. Senza rete la scheda e l'elenco **Chi c'era** si aprono
  dall'ultima giornata scaricata (squadra e assenti di oggi).
- Se nel frattempo un'azione non è più possibile (es. il pianificatore ha annullato l'intervento),
  compare il riquadro rosso **Non applicata** con il motivo in parole («Siamo arrivati» su Sfalcio
  prato: l'intervento è stato annullato dal pianificatore…). **Ho capito** lo toglie.
- Se viene rifiutato il **rapporto**, resta come bozza nella scheda dell'intervento («Rapporto ripreso
  dalla bozza sul telefono»): correggilo e invialo di nuovo. Presenze e chiusura fatte dopo di lui non
  partono («Non inviata perché il server ha rifiutato «Rapporto»»): rifalle dopo aver rimandato il
  rapporto. Lo stesso succede se viene rifiutato l'arrivo, l'avvio o l'elenco delle presenze. La bozza
  rifiutata non riparte da sola: parte quando la correggi e premi di nuovo **Invia rapporto**.
- Se un collega (o l'ufficio) ha **già chiuso** l'intervento mentre eri senza rete, il riquadro dice «Un
  collega ha già chiuso l’intervento: il tuo rapporto non è stato aggiunto» (o, per l'elenco **Chi c'era**,
  che le presenze non sono state salvate): la tua chiusura conta come già fatta e non c'è niente da
  rimandare. Se serve, avvisa l'ufficio o chi ha chiuso.
- La bozza del rapporto salvata sul telefono è **tua**: se sullo stesso telefono entra un collega, non
  la vede e non parte a suo nome; parte quando rientri tu.
- Se il server c'è ma risponde lento, l'app non ti fa aspettare: dopo qualche secondo dice «Non ancora
  arrivata al server: salvata sul telefono, riparte da sola tra poco» e puoi andare avanti.
- Se il server continua a non accettare un'azione per più di un giorno, l'azione passa in **Non
  applicata** con «Il server non l'ha accettata per più di un giorno: avvisa l'ufficio», e le altre
  azioni partono.
- Se il telefono non riesce a salvare l'azione (memoria piena, navigazione privata) senza rete, lo dice:
  «Non riesco a salvarla sul telefono: riprova». Una foto della segnalazione che il telefono non riesce a
  leggere va tolta o rifatta prima di inviare.
- Un'azione non parte mai due volte, anche se la risposta del server si perde e il telefono riprova;
  un doppio tocco sullo stesso pulsante conta una volta sola («Un tocco basta: l'azione è già stata
  presa»).
- Le azioni sono legate a chi le ha fatte: se sullo stesso telefono entra un collega, le tue non partono
  a nome suo; partono quando rientri tu.
- In coda stanno al più **30 foto o 60 MB**: oltre, l'app chiede di aspettare la rete prima di farne
  altre.
- L'SOS, la conferma del «Stai bene?», il check-in e le note hanno le loro code, come prima: l'SOS non
  aspetta mai dietro le altre azioni.

### Squadre: caposquadra e presenze
Vale per gli interventi **della squadra** (non per quelli assegnati solo a te) e dipende da come
l'amministratore ha scelto **Come lavorano le squadre** (Parametri → Interventi). Con **Come oggi**
(la scelta di partenza) l'app resta come descritto sopra. In testata, accanto alla squadra, compare il
tuo ruolo (**Caposquadra** o **Vice caposquadra**), sotto il nome della squadra.

**Un telefono per squadra** — registra tutto chi guida oggi (il caposquadra; se è assente il vice; se
mancano entrambi chiunque della squadra):
- chi guida vede **Siamo arrivati** → **Inizia il lavoro** → **Completa** e la riga **Chi c'è oggi · 3 di
  4** con chi è assente (es. «Anna Riva in ferie»);
- **Chi c'è oggi** apre l'elenco **Chi c'era**: una riga per persona con la spunta (gli assenti di oggi
  sono già tolti) e l'orario dall'arrivo, es. **9:02 – adesso**. Tocca l'orario per cambiare
  **Entrata** e **Uscita** di chi è arrivato dopo o andato via prima (uscita vuota = ancora qui); togli la
  spunta a chi non c'era: non avrà ore su questo intervento;
- per chiudere, **Completa**, **Chi c'è oggi** e **Invia rapporto** (nella scheda: salva prima il
  rapporto) portano tutti all'elenco **Chi c'era**, che riporta l'**esito** scelto nel rapporto (es.
  «Esito alla chiusura: parziale»). **Conferma e chiudi l'intervento** salva le presenze e chiude
  l'intervento: chi è ancora lì esce all'ora della chiusura. Se la chiusura non riesce l'elenco resta
  aperto e dice perché; le presenze restano salvate. **Salva senza chiudere** salva solo le presenze;
- **dopo la chiusura**, fino alla fine di quel giorno, chi guida tocca l'intervento nella giornata e poi
  **Correggi le presenze**: stesso elenco, ogni presenza con l'uscita, **Salva le correzioni**. Dal
  giorno dopo le correzioni le fa l'ufficio (l'app lo dice);
- gli altri della squadra non vedono questi pulsanti: leggono «Arrivo, avvio, chiusura e presenze li
  registra Marco Bianchi (caposquadra)» e aprono la scheda. Note, foto, «Segnala problema», SOS e
  «Stai bene?» restano a tutti.

**Ognuno il suo telefono** — ognuno segna la sua presenza, chi guida avvia e chiude:
- nel riquadro **La mia presenza**: **Sono arrivato**, poi «Sei qui dalle 9:05» e **Vado via**; se
  rientri premi di nuovo **Sono arrivato** (le ore sono la somma dei tratti, le pause non contano). Nella
  giornata la riga dice «sei qui dalle 9:05»;
- chi guida vede **Sono arrivato** → **Inizia il lavoro** → **Chiudi l'intervento** (alla chiusura chi è
  ancora lì esce alla stessa ora) e il riquadro **Presenze della squadra**: chi è **qui** e da quando, chi
  è **andato via**, chi è assente. **Segna per lui** segna l'arrivo di chi non l'ha fatto; tocca una
  persona per correggere entrata e uscita. Ogni correzione resta segnata «corretta da» con il tuo nome.
  Dopo la chiusura, fino alla fine del giorno, anche qui c'è **Correggi le presenze** nella scheda
  dell'intervento.

Se il server rifiuta un passo (es. l'intervento è stato annullato, o oggi guida un altro), l'app mostra
il motivo in parole. Le presenze diventano le ore di ognuno nel registro ore quando l'intervento è
chiuso. Si è in un posto alla volta: quando segni l'arrivo su un altro intervento, la presenza ancora
aperta sul precedente finisce a quell'ora (e se il precedente lo chiude qualcuno più tardi, per te vale
l'ora in cui sei arrivato sul nuovo). Vale anche per un arrivo segnato senza rete che arriva tardi: se
nel frattempo chi guida o l'ufficio ti hanno segnato su un altro intervento a quell'ora, la presenza
comincia quando l'hai lasciato, o finisce quando ci sei andato. Le entrate non possono essere più di 12 ore prima dell'inizio
previsto dell'intervento (le correzioni più vecchie le fa l'ufficio); una presenza già salvata dall'ufficio e lasciata com'è non impedisce di salvare le altre. Con **Come oggi** le presenze le
segna solo l'ufficio.

### Mappa
La mappa mostra (sullo sfondo impostato dal superadmin; di base uno sfondo neutro a griglia,
senza strade, perché nessun servizio esterno è attivo):
- il **deposito** (D);
- le **tappe numerate**, in rosso quella attuale;
- il percorso tratteggiato;
- la tua posizione, se dai il permesso.

Tocca una tappa: in basso compaiono indirizzo e orario con **Apri la scheda** e **Naviga**.

### Interventi
Le schede **Oggi** / **Prossima giornata** scelgono la giornata mostrata in «Oggi» e nella mappa.
Sotto, **Tutti gli interventi aperti** assegnati a te.

### Cambi di programma
Se il pianificatore sposta, assegna, toglie o annulla un tuo intervento (o della tua squadra), da oggi
a 14 giorni:
- in cima a **Oggi** compare il riquadro **Il tuo programma è cambiato** con il numero dei cambi e,
  per ogni intervento, cosa è cambiato: *Orario: 9:00 → 11:30*, *Sede: … → …*, *Istruzioni
  aggiornate*, *Nuovo per te*, *Tolto dal tuo programma (ora a …)*, *Annullato*. Più cambi dello stesso
  intervento si vedono come un solo «prima → dopo»; se torna com'era, il segno sparisce;
- nella sequenza della giornata le righe hanno l'etichetta **CAMBIATO** o **NUOVO**;
- **Ho visto** segna tutto come visto; aprire la scheda di un intervento segna visti i suoi cambi.
  Il pianificatore vede in console chi ha visto.

Con le notifiche attive il telefono avvisa **Il tuo programma è cambiato** anche ad app chiusa (una
notifica per gruppo di cambi; nelle ore di silenzio dell'azienda aspetta il mattino, e non arriva se
hai già visto i cambi). La notifica non contiene nomi, sedi né orari. La richiesta di attivarle compare
in «Oggi» anche nelle aziende senza il modulo Sicurezza.

### Interventi del giorno
Da «Oggi», dalla mappa o da **Tutti gli interventi aperti**:
1. **Apri intervento**. In evidenza le **indicazioni di accesso** (es. «chiave in portineria»).
2. La scheda mostra il **luogo su una mappa** con il segnaposto e, sotto, **Copia coordinate** (da
   incollare nel navigatore che preferisci). **Naviga verso il luogo** apre il navigatore impostato
   dal superadmin verso le coordinate della sede; di base nessun navigatore esterno è impostato e
   il pulsante non c'è. Anche **Naviga** in «Oggi» e sulla mappa compare solo con un navigatore
   impostato.
3. **Registra arrivo**, poi **Avvia lavoro**.
4. Spunta la **checklist**, scrivi note e report, i minuti lavorati e i **materiali**.
5. **Foto del lavoro**: due riquadri, **PRIMA** e **DOPO**, poi **Durante e altre foto**. Scatta
   la foto prima anche prima di avviare il lavoro; la foto dopo prima di inviare il rapporto (finché
   manca, il riquadro DOPO lo ricorda). Senza rete la foto resta sul telefono e parte da sola al
   ritorno della rete (vedi «Senza rete: le azioni partono dopo»). A intervento chiuso le foto si vedono
   ma non si cambiano.
6. Scegli l'**esito**: completato, parziale, cliente assente, accesso impedito, ritorno da
   programmare.
7. **Salva bozza** o **Invia rapporto**. Con il modulo consuntivi c'è anche **Genera consuntivo
   dall'intervento** (solo a lavoro completato).

**Segnala problema / lavoro extra** (in fondo alla scheda, non sugli interventi annullati): scegli
*Problema* (qualcosa impedisce o complica il lavoro) oppure *Lavoro extra* (il cliente chiede altro
o serve un lavoro in più), descrivi (anche a voce), indica se è urgente e aggiungi le foto. **Invia al
pianificatore** crea una richiesta: il lavoro extra non si fa finché il pianificatore non lo
programma. Senza rete la segnalazione, con le foto, resta sul telefono e parte da sola al ritorno della
rete (se esci dal foglio senza inviare, il testo resta come bozza). Sotto il pulsante vedi le segnalazioni
dell'intervento, anche dei colleghi, con lo stato: *Inviata*, *Presa in carico*, *Diventata un
intervento*, *Chiusa*. Finché è «Inviata» puoi togliere una tua foto.

Se l'azienda ha acceso il processo AI «Brief dell'intervento», nella scheda c'è **✦ Brief dell'intervento (AI)**:
obiettivo, passi suggeriti e punti di attenzione scritti dall'AI dai dati dell'intervento (cliente, tipo di attività,
istruzioni, checklist, ultime note). È una proposta d'aiuto: valgono le istruzioni ufficiali. Lo vedi solo sugli
interventi tuoi o della tua squadra; le indicazioni d'accesso (codici, chiavi) non vanno mai al fornitore AI.

Se la rete cade, il testo resta in coda sul telefono («in attesa») e si invia da solo al ritorno.

### Ronde
1. Scegli il percorso e premi **Avvia ronda**.
2. Per ogni punto premi **punzona**:
   - **QR**: si apre la fotocamera con il mirino; inquadra il codice;
   - **NFC**: avvicina il telefono al tag (Android con Chrome);
   - **GPS**: basta essere vicini al punto;
   - **beacon**: inserisci il codice.
3. Se lo scanner non funziona puoi **digitare il codice** scritto sul punto (**Annulla / digita**).
   Vale, ma viene segnalato come «codice digitato a mano». Sui percorsi «solo scansione» non è
   possibile.
4. **Chiudi ronda**: completata se tutti i punti sono a posto entro il tempo previsto, altrimenti
   incompleta.

Non vedrai mai il codice atteso di un punto: serve a provare che sei passato davvero.

### Note di lavoro (diario)
**Detta una nota di lavoro**: scrivi o detta (riconoscimento vocale del browser; se l'azienda l'ha
attivato anche **Detta (AI)**), collega la nota a un intervento e salva. Le note scritte senza rete
restano «in attesa» e partono al ritorno. Il canale SOS è sempre indipendente da dettatura e
documenti. Se la dettatura con l'AI non è disponibile (per esempio il server AI dell'azienda non trascrive l'audio)
la scheda lo dice con il motivo: scrivi o usa **Detta**. Con **Detta (AI)** l'audio registrato va al fornitore AI
dell'azienda così com'è: per un **mancato infortunio** (e per le proposte della nota strutturata) si usa solo se l'AI è
un server interno all'azienda, altrimenti il pulsante è spento con il motivo.

Se il server **rifiuta** una nota (per esempio il tipo non è valido o non hai più i permessi) la nota non resta «in
attesa» per sempre: l'app te lo dice con il motivo e la tiene sul telefono tra le **non salvate**, con **Riscrivi** (la
riapre con lo stesso testo e tipo) ed **Elimina**. Se la nota era collegata a un intervento che non è più tra i tuoi
(riassegnato, chiuso o di un'altra sede) l'app la salva **senza collegamento** all'intervento e te lo dice: avvisa il
responsabile se serviva collegarla. Un mancato infortunio non si perde mai senza avviso.

**Tipo di nota**: *Nota di lavoro* oppure *Mancato infortunio (segnalazione di pericolo)*. Un mancato infortunio è un
evento che poteva far male a qualcuno senza conseguenze, o un pericolo da togliere (es. «il cestello ha oscillato
vicino ai cavi»). **Non è un allarme**: non avvisa nessuno e non arriva in Centrale; lo leggono il responsabile e chi
si occupa di sicurezza (pagina «Mancati infortuni»). Se c'è un pericolo adesso o qualcuno si è fatto male, usa **SOS**.

**✦ Prepara le proposte con l'AI** (se l'azienda ha acceso la «Nota di lavoro strutturata»): dalla nota l'AI prepara
proposte separate: una **voce di diario** scritta in chiaro, le **ore lavorate** su un intervento (i minuti della
nota, modificabili, che il sistema **aggiunge** a quelli già registrati: se un collega registra le sue ore nello stesso
momento non si perde nulla) e, se la nota descrive un pericolo, un **mancato infortunio**. Puoi
correggere ogni testo e premere **Conferma** o **Scarta**, una proposta alla volta: niente si salva da solo. Funziona
anche dal testo scritto a mano. Una nota dal campo può parlare di infortuni o malori, quindi questa funzione c'è solo se
l'AI dell'azienda è un server interno: con un fornitore esterno la scheda dice perché non è disponibile, e la nota, le
ore e il mancato infortunio si scrivono a mano come sempre.

### Presenze in cantiere
Le entrate e le uscite di cantiere si timbrano dalla **scheda del cantiere** in console (aperta dal
telefono), con **Timbra entrata** e **Timbra uscita**. Vedi [Cantieri e presenze](#cap6-cantieri).

---

<a id="cap5"></a>
## 5. IoT

Modulo **Dispositivi e IoT industriale**: sensori di temperatura, CO₂, livello, energia, porte,
conteggio persone e altri. Gli alert IoT sono **separati** dalla Centrale allarmi della sicurezza
lavoratore. Se è attivo anche Lone Worker, una soglia critica apre anche un allarme di sicurezza con
escalation.

### Attivare un sensore «per un lavoro»
In **Sicurezza → Dispositivi → Inventario → Attiva per un lavoro (IoT)**:
1. scegli il lavoro che deve fare il sensore: catena del freddo, livello serbatoio, energia,
   qualità dell'aria, varchi, conteggio persone, ambiente LoRaWAN; oppure il modello di sensore
   (il catalogo propone l'hardware consigliato per ogni lavoro);
2. inserisci l'identificativo;
3. YW configura tutto: dispositivo, chiave, conversione dei valori, soglie predefinite, controllo
   «offline»; e mostra le **istruzioni di collegamento** per il protocollo (HTTP, MQTT o LoRaWAN).
   La chiave va in un'**intestazione** della richiesta, mai nell'indirizzo (finirebbe nei log). Per
   MQTT le istruzioni indicano la porta vera del server e se il collegamento è cifrato; se non lo
   è, avvisano che la chiave viaggia leggibile.

Nella scheda del sensore: telemetria, **mappa dei dati** (collega i nomi che usa il sensore,
es. `t` o `temp`, alle grandezze standard come *temperatura*, con eventuale scala), attributi e
comandi, collegamento a uno **scenario IoT**.

**Comandi ai sensori.** Ogni comando mostra il suo stato: **In coda** (con l'ora di scadenza),
**Inviato, non confermato** (il sensore l'ha ritirato ma non ha confermato), **Confermato dal
dispositivo**, **Eseguito**, **Non riuscito**, **Scaduto**. Un comando che il sensore non ritira
entro la scadenza (**Parametri → Sensori IoT**, predefinita 60 minuti) non viene più consegnato:
così un'uscita o un'aerazione non scatta ore dopo, quando nessuno se lo aspetta. Se serve ancora,
va inviato di nuovo. Lo storico dei comandi lo vede chi gestisce i dispositivi.

### Regole sensori
Menu **Sicurezza → Regole di allarme → Sensori**. Una regola è: **metrica** + **condizione** + **soglia** →
**evento**. Esempio: *temperatura maggiore di 8* → *Sensore critico*.
- Ogni regola vale per **tutti i dispositivi** oppure solo per un dispositivo, un modello, una sede
  o uno scenario.
- Se scattano più regole, vale la **più grave**. Una regola di tipo «telemetria» registra il dato
  senza aprire alert.
- Clic sulla riga per modificarla. **Suggerisci regole (AI)** propone regole dai dati (se attivo).
- Le regole «uomo a terra» si creano solo a mano.
- **Senza regole** i dati vengono solo registrati: nessun avviso. Gli eventi critici aprono un alert
  IoT; con Sicurezza Lavoratore attiva aprono anche un allarme in Centrale con la sua escalation.
- **Uomo a terra è salva-vita**: una regola con questo evento apre **sempre** l'allarme in Centrale
  con escalation, anche senza il modulo Sicurezza Lavoratore, e il suo allarme IoT è «Critico». Per
  questo si può creare solo se l'azienda ha una **catena di escalation**: un gruppo di escalation
  predefinito (Sicurezza → Reperibilità) oppure l'instradamento di «Uomo a terra» a un gruppo.
  Altrimenti la regola viene rifiutata con un messaggio che dice cosa configurare.
- Ogni creazione, modifica ed **eliminazione** di una regola resta nel registro attività, con chi
  l'ha fatta e cosa diceva la regola.

### Monitoraggio IoT e allarmi IoT
- **Monitoraggio IoT**: per ogni sensore stato online/offline, ultimi valori con unità, tendenza
  e alert aperti; riepilogo della flotta. Si aggiorna da solo. Un sensore senza una sua soglia di
  silenzio usa quella **predefinita dell'azienda** (**Parametri → Sensori IoT**, predefinita 60
  minuti): la stessa vale per l'avviso «offline», così pagina e avvisi dicono la stessa cosa. Con
  0 l'avviso è spento e il sensore mostra «nessun controllo di silenzio impostato».
- **Allarmi IoT**: alert di **soglia**, **offline** (sensore muto oltre il tempo previsto, anche un
  sensore attivato e **mai collegato**) e **ripristino**. Gravità critica, avviso o informazione.
  Stati aperto → preso in carico → chiuso. Il testo è in chiaro, con nome e unità della grandezza
  (es. «Temperatura: 20 °C, limite 8 °C», «Nessun dato da 2 ore»). Se il problema continua mentre
  l'alert è aperto, ne aumentano le occorrenze senza nuovi avvisi; c'è sempre un solo alert aperto
  per sensore e grandezza, anche con molti dati in arrivo insieme.
- **Rientro**: quando un sensore oltre soglia manda alcune misure di fila di nuovo nella norma
  (**Parametri → Sensori IoT → Alert di soglia rientrato**, predefinito 3; 0 = mai automatico)
  l'alert passa a **rientrato**: lo chiude il sistema. Se la soglia viene superata di nuovo si apre
  un alert **nuovo**, con l'avviso in tempo reale. Una misura ancora fuori soglia azzera il
  conteggio. Contano solo le misure **più recenti**: misure arretrate scaricate in ritardo da un
  gateway non fanno rientrare un alert mentre l'ultimo valore è ancora fuori soglia. Ogni alert ha
  la sua **Cronologia** (aperto, preso in carico e da chi, rientrato dopo quante misure, chiuso);
  se la persona viene anonimizzata (diritto all'oblio) il suo nome sparisce anche da qui.
- Un dato arrivato in ritardo (es. dal buffer di un gateway) finisce nello storico ma non fa
  risultare il sensore «offline» né lo fa risultare tornato in linea.
- **Chi li vede**: chi gestisce l'IoT, chi segue gli allarmi o chi consulta la configurazione. Il
  lavoratore no. Chi è assegnato a delle sedi vede solo i sensori di quelle sedi.

### Cruscotti degli scenari
Gli **scenari IoT** (16 ambienti predefiniti, come energia, catena del freddo, SCADA) li attiva il
superadmin. Ogni scenario attivo aggiunge un cruscotto nel gruppo **Analisi**, con i
dispositivi dimostrativi e i sensori reali collegati allo scenario.

I **dati demo** arrivano come la telemetria di un sensore vero: finiscono nello storico, fanno
scattare le regole sensori e aprono gli **alert IoT**; aprono un allarme in Centrale solo se
l'azienda ha anche la sicurezza lavoratore. Vale anche per l'**uomo a terra**: da un dispositivo
demo diventa un alert IoT critico, ma senza la sicurezza lavoratore non apre allarmi e non chiama
nessun reperibile (un sensore vero, invece, lo apre sempre). Servono il modulo IoT e i dispositivi demo dello
scenario. Comandi come **l'aerazione di un silo** sono comandi veri, registrati tra i comandi del
dispositivo: un dispositivo reale li riceve e risponde con il nuovo stato; un dispositivo demo li
esegue subito.

Il pulsante **Analisi AI** del cruscotto compare solo se l'amministratore ha acceso la funzione AI
«Analisi dei cruscotti IoT» (parte spenta, perché manda al provider AI valori, posizioni e allarmi
che in alcuni scenari riguardano persone) e solo a chi gestisce l'IoT o consulta la configurazione.

---

<a id="cap6"></a>
## 6. Lavoro sul campo

Il lavoro sul campo funziona anche senza la sicurezza lavoratore. I moduli sono indipendenti:
un'azienda può avere solo Interventi, solo Ronde, solo Cantieri, o tutti.

<a id="cap6-interventi"></a>
### Interventi

Menu **Lavoro sul campo → Interventi**. Lavori di assistenza e manutenzione a visite presso i clienti.

**Creare un intervento** (pianificatore): **+ Nuovo intervento**, poi sede, cliente, titolo,
istruzioni, **checklist** (una voce per riga), persona assegnata oppure **gruppo** (i membri del
gruppo vedono ed eseguono l'ordine), data e ora. Chi pianifica solo alcune sedi crea interventi solo in quelle.

**Da testo o email** (processo AI «Intervento da testo o email», acceso dall'amministratore): incolla l'email o il
messaggio del cliente (oppure dettalo: **Detta** usa il riconoscimento vocale del browser; **Detta (AI)** c'è solo se
l'AI dell'azienda è un server interno, perché manda l'audio così com'è, prima che il sistema tolga email, telefoni e
parole sulla salute) e premi **Prepara la proposta**. Si apre il
normale modulo «Nuovo intervento» già compilato, con in testa un riquadro che dice per **cliente**, **sede** e **tipo
di attività** cosa ha trovato il sistema nelle vostre anagrafiche: *trovato* (stesso nome, oppure email o telefono
del messaggio uguali a quelli del cliente o di un suo referente, se il nome scritto non indica un altro cliente), *da
verificare* (nome simile, oppure solo il referente con lo stesso nome), *più di uno: scegli
tu* (con i pulsanti delle alternative), *non trovato* o *non indicato nel testo* (il campo resta vuoto da scegliere).
Cliente, sede e tipo li abbina sempre il sistema, mai l'AI, e solo tra le tue sedi. Nelle istruzioni trovi la
descrizione, il referente con telefono ed email (letti dal sistema, non mandati al fornitore AI) e la data desiderata;
**Metti come inizio** la copia nell'orario. Controlli e premi **Crea intervento**: lo crei tu. Nella scheda
dell'intervento il chip «proposta dell'AI» (o «proposta dell'AI, modificata» se hai cambiato titolo o istruzioni)
ricorda da dove nasce. Con un fornitore AI esterno un testo che parla di salute (infortuni, malori, «si è fatto molto
male», «braccio rotto»…) non viene mandato: la pagina dice quale parola e perché. Le parole che fanno parte di un nome
registrato nelle vostre anagrafiche e scritto per intero (es. il cliente «Studio Medico Bianchi», una sede in «via
dell'Ospedale 5») non contano. Se nel testo nome ed email indicano clienti diversi il riquadro dice *più di uno: scegli
tu*. Nel modulo compaiono solo le sedi che gestisci.

**Mancati infortuni** (menu **Lavoro sul campo → Mancati infortuni**, per chi vede gli allarmi o tutti gli
interventi): le segnalazioni di pericolo fatte dagli operai dall'app, degli ultimi 90 giorni, con chi, quando,
intervento e sede e se il testo viene da una proposta dell'AI confermata dall'operaio. Vedi quelle degli interventi
delle tue sedi e quelle senza intervento. Non sono allarmi: nessuno è stato avvisato.

- **Tipo di attività e quantità** (es. «Taglio erba», 2.500 m²): se la fine è vuota la calcola YW
  dalla durata del tipo.
- **Mezzi e attrezzature da prenotare** (modulo Mezzi): si prenotano nell'orario dell'intervento e lo
  seguono se lo sposti; lo stesso mezzo non si prenota due volte.
- **Controllo vincoli**: mentre compili, YW verifica orari della sede, patentini richiesti dal tipo di
  attività e dai mezzi, persone assenti, mezzi fermi o già prenotati, sovrapposizioni. ⛔ = vincolo
  non rispettato: salvando YW chiede se **procedere comunque**; ⚠ = avviso (es. squadra con meno
  persone di quelle richieste, mezzo richiesto non prenotato, revisione scaduta). Lo stesso controllo
  vale quando assegni o riassegni l'intervento.

La pagina ha tre schede: l'**agenda degli appuntamenti** (gli interventi aperti con data, dal più
vicino; in testa il prossimo e quanti sono scaduti senza essere chiusi), gli interventi **da
pianificare** (aperti senza data) e i **chiusi** (gli ultimi 500 completati o annullati, i più recenti
per primi, con il tempo lavorato; per periodi più lunghi si usano l'export o i report). Stati: Bozza,
Assegnato, In corso, Completato, Sospeso, Annullato.

**Chi vede cosa**
- Tutti gli interventi: chi pianifica o ha il permesso «Interventi · Vedere tutti».
- Gli altri: i propri e quelli del proprio gruppo.
- Avviano, completano e vedono gli allegati solo l'assegnatario, i membri del gruppo assegnato e
  il pianificatore.
- Le indicazioni di accesso della sede: solo pianificatore e assegnatario.
- Prezzi dei materiali: solo chi vede i costi.
- Un pianificatore limitato a certe sedi assegna, riassegna, annulla, chiede il suggerimento del
  tecnico e genera il consuntivo solo per gli interventi di quelle sedi.
- Il suggerimento del tecnico non propone mai persone anonimizzate (Privacy) e conta il carico nel
  giorno locale dell'azienda: un intervento alle 00:30 è del giorno stesso, non del precedente.
- Se un'altra persona ha appena modificato l'intervento, l'azione viene rifiutata con «ricarica la
  scheda e riprova»: niente sovrascritture silenziose.

**Revisione**: nella scheda dell'intervento il responsabile vede arrivo, avvio, minuti,
checklist, materiali, esito, report e allegati (foto, documenti, firma). Un intervento
**completato o annullato** non si modifica più (rapporto, materiali, allegati, pianificazione).
Nemmeno foto, documenti e firma si possono cancellare: sono la prova del lavoro (contestazioni,
81/08, fatturazione). L'avvio lavoro è registrato con lo stesso orologio dell'arrivo.

<a id="cap6-clienti"></a>
### Clienti, richieste e contratti

- **Clienti**: anagrafica dei committenti (ragione sociale, dati di fatturazione elettronica,
  termini di pagamento, referenti), con gli interventi collegati.
- **Richieste**: il canale d'ingresso prima dell'intervento (es. «perdita acqua bagno», da chi,
  contatti). Una richiesta si **converte in intervento** (bozza) una sola volta; una richiesta
  chiusa non si converte. La pagina la vedono chi pianifica e chi vede tutti gli interventi, solo
  per le sedi che gli sono assegnate; il numero accanto alla voce di menu conta le richieste nuove.
- **Richieste dal campo**: le segnalazioni degli operai dall'app (problema o lavoro extra) arrivano
  qui con l'etichetta «DAL CAMPO»; il filtro **Dal campo** / **Dal cliente** le separa. Il dettaglio
  dice chi ha segnalato, durante quale intervento e quando, con le foto. **Crea intervento** porta nel
  nuovo intervento sede, cliente, la frase «Segnalato da … durante … del …» nelle istruzioni e le
  foto della segnalazione come foto «prima». **Prendi in carico**: nell'app l'operaio vede «Presa in carico»; **Archivia senza intervento** chiude la richiesta (si può **Riaprire**).
- **Foto e segnalazioni nella scheda dell'intervento**: la scheda mostra le foto divise in Prima,
  Dopo e Durante e altre foto, e le **Segnalazioni dal campo** fatte sull'intervento con il loro
  stato («Intervento creato» quando sono diventate un intervento). Caricando una foto dalla console
  si sceglie la fase.
- **Cambi comunicati agli operai** (scheda dell'intervento, M3): gli ultimi cambi che contano per gli
  operai (orario, sede, istruzioni, attività, assegnazione, annullamento), con chi li ha fatti
  («automatico» per pianificazione automatica e piani di manutenzione) e, per ogni operaio coinvolto,
  **Visto alle …** o **Non ancora visto**, e se non ha le notifiche attive sul telefono. Se manca poco
  all'inizio e qualcuno non ha visto, conviene chiamarlo. Parametri → Interventi: **Notifica sul
  telefono quando cambia il programma** (acceso) e **silenzio dalle / fino alle** (21–7).
- **Come lavorano le squadre** (Parametri → Interventi, M4): tre schede da scegliere, ognuna con la sua
  spiegazione. **Come oggi** (la scelta di partenza: nulla cambia) — chiunque della squadra registra
  arrivo, avvio e chiusura; **Un telefono per squadra** — il caposquadra registra arrivo, avvio, chiusura
  e chi c'era, con entrata e uscita di ognuno; **Ognuno il suo telefono** — ognuno segna la propria
  entrata e uscita, il caposquadra avvia, chiude e corregge. Vale solo per gli interventi assegnati a una
  squadra; quelli assegnati a una persona restano come sono. Si sceglie la scheda e **Salva**.
- **Presenze** (scheda di un intervento assegnato a una squadra, M4; con **Come oggi** la sezione non c'è,
  salvo sugli interventi che hanno già presenze segnate prima di un cambio di modalità): una riga per persona della squadra
  (più chi ha già una presenza e nel frattempo ha lasciato la squadra: «non più nella squadra»), con il
  ruolo (Caposquadra, Vice), **Assente oggi** se ha un'assenza adesso, e i suoi tratti **entrata →
  uscita** («ancora qui» se non è uscito); un tratto segnato da un altro per lui porta **corretta da
  …** col nome. Il pianificatore preme **Correggi le presenze**: per ogni persona entrata e uscita
  (nell'ora locale, come il resto della scheda; uscita vuota = ancora sul posto), **Togli questo tratto**
  se non c'era, **+ Aggiungi entrata e uscita** per chi è rientrato; **Salva le presenze**. Cambiano solo
  le persone toccate, che risultano «corretta da» col tuo nome, e ogni correzione va nel registro attività
  con prima e dopo. Se un orario non va (uscita prima dell'entrata, orari nel futuro, tratti che si
  sovrappongono, intervento chiuso con qualcuno senza uscita) la scheda lo dice in parole e non salva
  nulla. Il pianificatore corregge anche dopo la chiusura; chi guida la squadra dall'app solo fino alla
  fine del giorno di chiusura. Con l'intervento completato le presenze diventano le ore di ognuno nel
  registro ore. Sugli interventi di una sola persona la sezione non c'è.
- **Contratti**: contratti con i clienti (SLA di risposta in ore, monte ore, inizio e fine, stato)
  e **piani di manutenzione ricorrente** (ogni N giorni). Un piano **crea da solo l'intervento**
  (in bozza, all'**ora dell'appuntamento** del piano, nell'ora dell'azienda; se il piano non ha un'ora,
  quella di **Parametri → Interventi → Ora predefinita delle manutenzioni generate**, predefinito
  9:00) qualche giorno prima della scadenza
  (**quanti giorni prima**, di solito 7) e sposta avanti la data; togliendo **Crea l'intervento da
  solo** il piano resta manuale. **Genera ora** crea subito l'intervento della prossima scadenza.
  Se un piano è rimasto indietro (scadenze già passate) si crea un solo intervento e la prossima
  data passa alla prima scadenza futura.

<a id="cap6-attivita"></a>
### Tipi di attività

Menu **Impostazioni → Tipi di attività** (pianificatore). Per ogni lavoro che fate spesso:

- **Si misura in**: a intervento, m², metri lineari, numero (es. piante), ore;
- **durata**: base + minuti per unità (es. 40 min + 0,05 min/m²: 2.500 m² = 2 h 45 min); accanto
  compare la **durata reale media** degli interventi completati, per correggere la stima;
- **persone necessarie**;
- **patentini richiesti** (modulo Qualifiche e scadenze): almeno una persona della squadra li deve
  avere validi il giorno dell'intervento;
- **mezzi richiesti** per tipo (es. «piattaforma» × 1);
- **limiti meteo** (modulo Meteo operativo): pioggia massima, vento massimo, temperatura minima e
  massima, ore asciutte dopo (es. trattamento fitosanitario: 6). Vuoto = nessun limite. Il
  **temporale** previsto è sempre segnalato, anche con poca pioggia;
- **limiti meteo di sicurezza** (casella, per lavori in quota, piattaforma, potature con motosega):
  con temporale previsto, vento o raffiche oltre il **vento di sicurezza** o temperatura oltre il
  **caldo di sicurezza** l'intervento **non si pianifica** in quell'orario: né a mano (nuovo intervento,
  modifica, assegnazione), né dalla pianificazione automatica, né da una proposta esterna o dal
  gestionale (D.Lgs 81/08: rischio fulmini e stress termico). Le soglie vuote valgono quelle di
  **Parametri → Meteo** (45 km/h e 35 °C). Si può forzare solo scrivendo il **motivo** (almeno 10
  caratteri): resta nel registro attività con chi ha forzato, l'intervento e i limiti superati, ma solo
  se la modifica è stata davvero salvata. Cambiare solo titolo, istruzioni o priorità di un intervento
  già pianificato (senza toccare orario, persona, squadra, sede o tipo di attività) non chiede di
  forzare: il limite resta segnalato come avviso.

Un tipo usato da interventi o piani non si elimina: si disattiva. Anche i **piani di manutenzione**
hanno tipo e quantità, e l'intervento generato li eredita.

<a id="cap6-analisi"></a>
### Analisi

Menu **Analisi → Analisi campo** (modulo «Analisi e stime»; pianificatore, responsabile).

- **Quanto è precisa la stima**: sugli interventi chiusi degli ultimi 90 giorni, quanto sbaglia in
  media la stima dallo storico e quanto la durata standard del tipo di attività, per tipo.
- **Durate reali** per tipo, per sede o per squadra: mediana, 80% entro, durata standard e scostamento
  (verde entro il 15%, giallo entro il 40%, rosso oltre).
- **Lavori extra**: quanti per mese negli ultimi 12 mesi (passa il mouse sulle barre per il totale,
  le richieste arrivate e le ore), i clienti e le sedi che ne generano di più.
- **Ricorrenze dei piani di manutenzione**: ogni quanti giorni si interviene davvero rispetto al
  contratto (in linea, più o meno frequente, in ritardo).
- **Piano contro realtà**: per settimana, interventi in programma, chiusi, annullati, scaduti ancora
  aperti, ore pianificate e lavorate.

Nel modulo **intervento** compare «📊 Dallo storico»: la durata degli interventi simili (nella stessa
sede, della stessa squadra o del tipo) con **usa questa durata**. La casella **Lavoro extra** segna i
lavori fuori contratto o programma; gli interventi nati da una richiesta lo sono già.

<a id="cap6-meteo"></a>
### Meteo

Menu **Lavoro sul campo → Pianificazione → Meteo** (modulo «Meteo operativo»; pianificatore, responsabile). Le
previsioni arrivano dalla fonte scelta: il sistema collegato (es. l'agente Youco, con una chiave di
integrazione) o MET Norway, scaricato da YouWorkforce. In alto l'ora dell'ultimo aggiornamento.

- **Interventi a rischio meteo**: i prossimi 7 giorni, con il motivo (es. «previsti 15,5 mm di
  pioggia; Potatura alberi alto fusto si fa con al massimo 4 mm») e il **primo giorno buono** alla
  stessa ora (i giorni lavorativi impostati in Pianificazione, sabato compreso se lavorativo; solo
  dentro la previsione; quanti giorni cercare si imposta in Parametri → Meteo). **Sposta** porta l'intervento e le
  prenotazioni dei mezzi a quel giorno; se il nuovo orario viola un vincolo (patentino, mezzo, orario
  della sede) YouWorkforce lo dice e chiede se procedere.
- **Previsioni per zona**: per ogni zona e giorno pioggia, probabilità, temperature e vento; il giorno
  di pioggia è evidenziato. Cliccando una zona: nome, posizione e sedi. Ogni sede usa la zona più
  vicina; spunta le sedi da **fissare** su una zona diversa.
- **+ Zona meteo**: crea una zona con codice, nome e posizione.
- **Fonte delle previsioni** (in fondo; la sceglie l'amministratore): **Sistema collegato** (le
  previsioni le scrive per esempio l'agente Youco con una chiave di integrazione) oppure **MET Norway**
  (Istituto meteorologico norvegese, gratuito): YouWorkforce scarica da solo le previsioni di ogni
  zona circa ogni 3 ore e mostra per zona l'ultimo aggiornamento, il prossimo ed eventuali errori.
  **Aggiorna ora** scarica le zone nuove o scadute (una zona aggiornata da meno di 3 ore non si
  riscarica: lo chiedono i termini del servizio). Sotto le previsioni compare la citazione della fonte.

Gli avvisi meteo (⚠) compaiono anche nel modulo dell'intervento e in **Agenda tecnici**, che mostra
quanti interventi della settimana ne hanno. Gli avvisi non bloccano: la previsione è incerta, decide il
pianificatore. Fanno eccezione i **limiti meteo di sicurezza** dei tipi di attività che li hanno
(temporale, vento e caldo oltre soglia, ⛔): sono un vincolo duro e si forzano solo scrivendo il
motivo, che resta nel registro attività. Il temporale si valuta sempre, anche con poca pioggia.

<a id="cap6-listino"></a>
### Listino

Menu **Lavoro sul campo → Clienti e contratti → Listino** (con il modulo Interventi o con il modulo Consuntivi). È
l'**unico catalogo dei prezzi** (manodopera, materiali, trasferta). Interventi, consuntivi e costi dei cantieri leggono il prezzo da qui e lo copiano sulla
riga: se poi il listino cambia, il prezzo storico resta.

- Prezzi **al centesimo**.
- Per la **manodopera a ore** si può indicare una **qualifica** (es. «elettricista»,
  «capocantiere»): la tariffa vale per chi ha quella qualifica.
- **Validità** dal/al: una voce vale solo nel suo periodo.
- La tariffa di una persona in un giorno è quella della sua qualifica valida quel giorno (la più
  alta, se ne ha più d'una); altrimenti la voce di manodopera per tutti.
- Chi lavora non sceglie la propria tariffa. Chi non vede i costi vede «prezzi riservati»: le voci
  che aggiunge prendono il prezzo dal listino.

Le qualifiche delle persone si gestiscono in **Pianificazione → Turni → Qualifiche e competenze**
(modulo Qualifiche e scadenze).

<a id="cap6-cantieri"></a>
### Cantieri e presenze

Menu **Lavoro sul campo → Clienti e contratti → Cantieri**: le commesse di cantiere. Ogni commessa ha codice, nome,
stato (Pianificato, In corso, Sospeso, Chiuso), indirizzo e posizione (con **Trova sulla mappa
dall'indirizzo** e segnaposto da trascinare), committente.

La scheda della commessa ha quattro schede:
- **Avanzamento**: lavorazioni con peso, date, dipendenze e percentuale, diagramma temporale,
  segnalazione «in ritardo»;
- **Persone**: **squadre assegnate** (gruppi di persone di tipo squadra), **presenze**, turni
  collegati;
- **Economia**: budget, costi, **SAL** e **fatture** (solo per chi vede i costi);
- **Diario & Documenti**: il **giornale di cantiere** (nota con data, meteo e numero di presenti)
  e i documenti. Il giornale fa parte dell'unico diario di YW: le note compaiono anche nelle Note di
  lavoro e sono incluse nell'export e nell'anonimizzazione della privacy.

**Presenze (timbrature)**
- **Timbra entrata** / **Timbra uscita** dalla scheda del cantiere.
- Una sola presenza aperta per persona: per entrare in un altro cantiere timbra prima l'uscita. Il
  messaggio dice dove la presenza è ancora aperta.
- Se al cantiere sono assegnate squadre, timbra solo chi ne fa parte (chi pianifica sempre).
- All'entrata YW confronta la posizione del telefono con quella del cantiere: oltre 500 metri la
  presenza vale ma è segnata **«fuori area · da verificare»**. Senza posizione non si verifica.
  Per chi pianifica, **Mostra dove** accanto all'etichetta apre sotto l'elenco la mappa con il punto dell'entrata e il
  raggio tratteggiato del cantiere: si vede subito di quanto e da che parte si era fuori.
- Una presenza dimenticata aperta oltre 16 ore viene chiusa d'ufficio **a durata zero** e segnata
  «chiusa d'ufficio · da verificare»: nessuna ora o costo inventato.
- I costi della commessa valorizzano ogni presenza con la tariffa della persona dal listino.
  Ore e costo di manodopera contano le stesse presenze: quelle chiuse d'ufficio non entrano e
  compaiono a parte come **«Ore da verificare»** finché il responsabile non le sistema.

**Fatture di commessa**: numero unico nell'azienda, importo positivo. *Emessa* → *pagata* o
*annullata*, poi lo stato non cambia. Una fattura pagata non si cancella, si annulla.

**Commessa chiusa.** *Chiuso* è lo stato definitivo: i documenti e gli allegati (anche fatture e SAL)
**non si eliminano**, come le note del giornale, le fatture (una fattura sbagliata si annulla), i costi
e le lavorazioni, e la commessa non si elimina. Si possono **solo aggiungere note nel giornale**,
anche con una foto o un documento allegato («⬆ Allega al giornale»): niente nuovi documenti della
commessa, lavorazioni, SAL, costi o fatture (le fatture già emesse si possono ancora segnare pagate o
annullate). Per correggere un documento si scrive una nota. Per
**riaprirla** (solo chi pianifica) si cambia lo stato: la console chiede il **motivo** (almeno 5
caratteri), che resta nel registro attività con chi l'ha riaperta. Lo stesso vale dal gestionale
(campo `reopen_reason`).

<a id="cap6-ronde"></a>
### Ronde e cruscotto vigilanza

Menu **Lavoro sul campo → Ronde e vigilanza → Ronde** (modulo Ronde e punzonature). Un **percorso di ronda** è una
sequenza ordinata di **punti di controllo**; la guardia esegue una **ronda** (un passaggio sul
percorso) e **punzona** ogni punto.

**Preparare un percorso di ronda** (pianificatore)
1. Crea il percorso: nome, **sede** (serve per il fuso orario e per la sede dell'allarme), durata
   massima della ronda in minuti, se ammettere il **codice digitato a mano**, eventuale **gruppo**
   assegnato (solo i membri lo vedono e lo avviano).
2. Aggiungi i punti:

| Tipo | Come si verifica |
|---|---|
| **QR** | il codice scansionato corrisponde. Se non lo inserisci, YW genera un codice sicuro da stampare sull'etichetta |
| **NFC** | il tag avvicinato corrisponde. Codice generato da YW da scrivere sul tag |
| **beacon** | l'identificativo del beacon (obbligatorio) |
| **GPS** | la posizione è entro il raggio dal punto |

Un punto esistente si può riusare in un altro percorso. Un codice troppo corto produce un avviso.

**Regole che rendono affidabili le punzonature**
- La guardia non vede mai il codice atteso.
- Ogni punzonatura registra come è stata fatta (scansione, tag NFC, digitata, automatica) e la
  distanza dal punto.
- A fine ronda diventano **anomalie**: «codice digitato a mano», «punzonato lontano dal punto».
- Punzona solo chi esegue la ronda; il pianificatore vede e chiude le ronde altrui ma non punzona
  per altri.
- Un tentativo fallito non cancella una punzonatura riuscita.
- Una sola ronda in corso per percorso. Una ronda mai chiusa viene chiusa dal sistema come
  **abbandonata**: si apre l'allarme **Ronda abbandonata** in Centrale, con il nome della guardia,
  e il percorso torna avviabile. Quando scatta si decide in **Parametri → Ronde**; conviene dare a
  ogni percorso una durata massima, così l'allarme arriva presto.

Un QR fotografato può essere riscansionato altrove: la distanza registrata lo rende visibile. Per i
punti critici usa NFC o punti GPS.

**Ronde pianificate e ronda mancata.** Gli orari dei piani sono nell'ora locale della sede del percorso
(o dell'azienda: il fuso si imposta in **Sedi e asset**). Se all'orario previsto nessuno avvia la
ronda, si apre l'allarme **Ronda mancata** in Centrale, con escalation ai reperibili. Se la
creazione dell'allarme fallisce per un errore momentaneo, YW la ritenta al controllo successivo
(circa ogni 30 secondi) senza creare doppioni. Un piano deve avere almeno un giorno della settimana. Nel piano
scegli quanto prima (**anticipo ammesso**) e quanto dopo (**ritardo ammesso**) l'orario la ronda
può partire; se li lasci vuoti valgono metà intervallo prima e un intervallo dopo. Ogni ronda vale
per **un solo orario** e conta solo se ha **almeno una tappa punzonata**: una ronda avviata e chiusa
senza tappe non copre l'orario. Nel Cruscotto vigilanza gli orari sono divisi per turno: di notte
vedi anche il turno iniziato ieri sera. Non è
salva-vita: la manutenzione lo sospende. Un piano si può **sospendere** (nessuna ronda dovuta, nessun
allarme) e **riattivare** dal Cruscotto vigilanza. Creare o riattivare un piano non genera allarmi
arretrati: le ronde dovute partono da quel momento.

**Fermo del sistema.** Il controllo delle ronde mancate guarda le scadenze delle ultime ore indicate in
**Parametri → Ronde → Ronda mancata: finestra di recupero** (predefinito 6). Se YouWorkforce resta
fermo più a lungo (aggiornamento, guasto), alla ripartenza le ronde scadute prima della finestra non
aprono un allarme ciascuna: arriva **un solo** allarme **«N ronde non verificate durante il fermo del
sistema»** per ogni sede, con l'elenco dei percorsi e degli orari di quella sede, da controllare con le
guardie (chi vede solo alcune sedi vede solo i loro riepiloghi). Le ronde scadute dentro la finestra
aprono la loro «Ronda mancata» come sempre. Se durante il controllo il database non risponde, il
riepilogo non parte incompleto: il controllo si ripete al passaggio successivo (ogni mezzo minuto circa).

**Revisione**: nel dettaglio della ronda, esito per punto, modo di punzonatura, distanza,
tentativi e motivo dell'ultimo fallito.

**Cruscotto vigilanza**: le ronde in corso e gli orari pianificati con l'ora locale; uno slot
mancato ha il simbolo di avviso e apre l'allarme.

<a id="cap6-pianificazione"></a>
### Pianificazione: calendario, agenda tecnici, automatica, turni

Menu **Lavoro sul campo → Pianificazione**, con quattro schede.

- **Calendario**: turni, interventi, ronde e cantieri in un'unica vista. Con molte persone si usa
  **Mostra** per vedere una sola squadra (i suoi interventi e i turni dei suoi membri) e le caselle
  Turni / Interventi / Ronde per scegliere cosa vedere; gli interventi di una squadra hanno il colore
  e il nome della squadra; quando gli eventi si sovrappongono compare «+N altri».
- **Agenda tecnici**: gli interventi **da assegnare** e il carico del giorno **per squadra e per
  persona** (numero di interventi e ore previste), oppure la settimana giorno per giorno; frecce per
  passare al giorno o alla settimana prima e dopo. Si assegnano persona o squadra e orario. In testa
  quanti interventi della settimana non rispettano un vincolo; su ogni intervento ⛔ o ⚠ con il motivo
  passando il mouse, e i mezzi prenotati (🚜).
- **Automatica** (modulo Pianificazione automatica): YouWorkforce propone il piano della settimana
  e tu lo rivedi.
  - **Proponi**: scegli il giorno di inizio e quanti giorni. Senza «ripianifica» il motore sistema
    solo gli interventi senza data o senza squadra; con «ripianifica» rifà anche quelli già assegnati,
    tranne i **fissati** (📌 nel dettaglio dell'intervento) e quelli avviati. Un intervento fissato
    non viene spostato nemmeno applicando una proposta calcolata prima di fissarlo: compare tra quelli
    non applicati con il motivo «L'intervento è fissato». Oggi una squadra che ha già cominciato la
    giornata può ricevere ancora un'urgenza nelle ore che restano.
  - **Cosa rispetta**: patentini validi, persone presenti, mezzi liberi, orari delle sedi e della
    giornata. Evita il meteo sfavorevole e riduce gli spostamenti.
  - **La proposta** mostra:
    - interventi pianificati e non pianificati, con il motivo;
    - vincoli non rispettati (devono essere 0);
    - chilometri di spostamento confrontati con il piano attuale;
    - per ogni squadra e giorno, l'ordine delle visite: orario, spostamento, mezzi, avvisi e com'era
      prima.
  - **Applica i selezionati**: ogni intervento si ricontrolla al momento. Se è cambiato nel frattempo
    o viola un vincolo non si applica, e il motivo compare accanto. **Scarta** lascia l'agenda com'è.
  - **Impostazioni**: deposito (anche per squadra), orari e giorni di lavoro, straordinario ammesso,
    velocità media, fattore di percorso, minuti di sistemazione, meteo, durata di un intervento senza
    stima. Nel riquadro **Come sceglie il pianificatore** decidi quanto pesano straordinario, cambio
    di giorno, cambio di squadra e meteo: ogni valore è in minuti di strada. Esempio: con «spostare
    di un giorno = 45» il pianificatore accetta fino a 45 minuti di strada in più pur di lasciare
    l'intervento nel giorno voluto. Più alto il valore, più lo evita.
  - **Pilota**: per provare la pianificazione automatica su alcune squadre prima di usarla per tutte.
    - **Avvia un pilota**: scegli le squadre, la settimana d'inizio, quante settimane, quante
      settimane prima usare per il confronto, lo SLA degli extra senza contratto, le ore di
      pianificazione a settimana prima del pilota e gli obiettivi. **Accettato senza modifiche se
      resta entro**: di quanti minuti il pianificatore può spostare un intervento proposto perché
      conti ancora come accettato (iniziale 30).
    - **Le misure**, prima e durante il pilota, con l'esito rispetto all'obiettivo:
      - piani proposti accettati senza modifiche;
      - minuti di spostamento per intervento;
      - straordinario;
      - richieste extra gestite entro lo SLA;
      - ore di pianificazione risparmiate.
    - **Settimana per settimana**: il dettaglio di ogni settimana. A fine settimana inserisci le ore
      dedicate alla pianificazione delle squadre del pilota.
    - Mentre il pilota è attivo, **Solo le squadre del pilota** limita le nuove proposte a quelle
      squadre e ai loro interventi.
    - Alla fine: **Estendi a tutte le squadre** oppure **Concludi il pilota**, con il motivo.
- **Turni** (modulo Forza lavoro e turni):
  - **Turni pianificati**: **+ Pianifica turno**, anche collegato a un intervento o a un cantiere;
    il lavoratore li vede e li conferma dall'app;
  - **Reperibilità**: finestre di reperibilità;
  - **Assenze e indisponibilità**: ferie, malattie; impediscono di pianificare turni in quel
    periodo;
  - **Qualifiche e competenze**: crea le qualifiche e assegnale alle persone (con scadenza). Un turno
    può richiedere una qualifica: lo copre solo chi la possiede, non scaduta;
  - **Copertura minima**: requisiti per giorni e orari, con **verifica copertura** ed **equità**
    della distribuzione. Le fasce sono nell'ora locale dell'azienda (08:00–17:00 vuol dire le 8
    italiane, anche con l'ora legale); una fascia che finisce prima di iniziare (22:00–06:00)
    scavalca la mezzanotte. Verifica copertura ed equità le usano solo chi pianifica o supervisiona;
    le qualifiche di un collega le vedono solo chi pianifica o gestisce gli utenti (ognuno vede le
    proprie).
  - Un turno **annullato** non conta più: non copre la fascia, non pesa sull'equità e non blocca un
    nuovo turno nello stesso orario. Non si sposta: se serve se ne crea uno nuovo.
  - I messaggi di conflitto (assenza, sovrapposizione) mostrano gli orari locali. Sostituti e
    proposta turni non propongono mai persone anonimizzate.

<a id="cap6-consuntivi"></a>
### Consuntivi

Menu **Lavoro sul campo → Ore e spese → Consuntivi** (modulo Ore, spese e consuntivi).

Chi approva (responsabile, amministratore) parte dalla scheda **Da approvare**: i consuntivi inviati in
revisione da altri, il più vecchio per primo, con **Rivedi e approva**. Chi compila vede **Da
completare** (bozze e consuntivi da correggere). **Tutti** mostra l'elenco completo. I propri
consuntivi non compaiono mai tra quelli da approvare: nessuno approva le proprie ore.

**Il percorso di un consuntivo**: Bozza → In revisione → Da correggere (se rimandato) → Approvato.

1. Chi lavora crea il consuntivo (**+ Nuovo consuntivo**) o lo genera dall'intervento completato.
   Aggiunge righe di ore e spese.
2. Lo **invia** in revisione.
3. Chi approva lo **approva** oppure lo **rimanda** con una nota («Cosa correggere?»).
4. Un consuntivo rimandato si corregge (righe e spese modificabili o eliminabili) e si reinvia.
5. Approvato, non cambia più.

**Regole**
- Nessuno approva il proprio consuntivo (un'azienda piccola può consentirlo nelle impostazioni del
  modulo).
- La **tariffa** non la sceglie chi lavora: viene dal listino (qualifica della persona valida quel
  giorno). Se il listino non ha manodopera, la riga resta *da valorizzare* e la fissa chi approva.
- Il consuntivo dell'intervento si genera solo a lavoro **completato**; se i minuti
  dell'intervento cambiano e il consuntivo è ancora modificabile, la riga si riallinea.
- Minuti da 1 a 1440 per riga, spese maggiori di zero. Importi arrotondati al centesimo.
- Il totale è nella valuta dell'azienda; righe in altre valute restano a parte, mai sommate.
- Chi è limitato a certe sedi vede e approva solo i consuntivi di quelle sedi.
- L'**export CSV** è sicuro da aprire in Excel: un testo che inizia con `=`, `+`, `-` o `@` viene
  preceduto da un apostrofo (nessuna formula eseguita) e gli a-capo restano dentro la cella. La data
  di una riga generata dall'intervento è il giorno locale in cui è iniziato il lavoro.
- Lo **storico** (creazione, righe, invio, correzioni con la nota, tariffe, approvazione) è nella
  scheda.

<a id="cap6-ore"></a>
### Ore lavorate

Menu **Lavoro sul campo → Ore e spese → Ore lavorate**. È il **registro unico** del tempo lavorato, preso da
quattro fonti, sempre aggiornato:

| Fonte | Cosa conta | Fatturabile |
|---|---|---|
| **Intervento** completato | tempo sull'intervento | sì |
| **Ronda** chiusa | tempo di vigilanza (non le ronde chiuse d'ufficio) | no |
| **Presenza in cantiere** chiusa | tempo sulla commessa (non quelle chiuse d'ufficio) | no |
| **Turno** svolto | presenza in servizio | no |

Lo stesso tempo può essere registrato in più modi (per esempio un intervento durante una presenza
in cantiere): conta **una volta sola** e vince la registrazione più specifica, in quest'ordine:
**intervento › ronda › presenza › turno**. La parte sovrapposta resta visibile come «già contata».

La pagina, per un periodo fino a 62 giorni, mostra:
- **Per persona e giorno**: ore contate, fatturabili, sovrapposte;
- **Turni pianificati e svolti**: ritardo d'inizio, turno senza lavoro registrato;
- **Dettaglio registrazioni**.

Chi approva, pianifica o vede tutti i consuntivi vede tutti; il lavoratore vede solo sé stesso. Le
ore di ronda e i turni non entrano nel consuntivo: il consuntivo resta generato dagli interventi.

---

<a id="cap7"></a>
## 7. Persone e permessi, sedi e asset, privacy e audit

### Persone e permessi
Menu **Impostazioni → Persone e permessi** (amministratore o permesso «Amministrazione · Utenti e
ruoli»).

**Utenti**
- **Invita utente**: nome e cognome, email e ruolo. La persona riceve un **link di accesso monouso** (valido 7
  giorni) e sceglie lei la propria password (almeno 10 caratteri). Se l'invio email è configurato
  il link parte per email, altrimenti compare da copiare e consegnare. Oltre la licenza compare un
  avviso (le licenze sono indicative: nulla viene bloccato).
- **Cambia password**: ognuno la cambia dal proprio profilo (in basso nel menu), indicando quella
  attuale; le sue altre sessioni aperte si chiudono.
- **Nome e cognome**: compare negli allarmi (SMS, chiamate, Centrale, «reperibili ora») al posto
  dell'email, così chi riceve l'allarme capisce subito chi è in pericolo. Se manca si usa l'email.
  È un dato personale: l'esportazione GDPR lo include, l'anonimizzazione lo cancella.
- Scheda della persona: nome e cognome, ruolo, **Nuovo link di accesso** (primo accesso non ancora fatto o password
  dimenticata: il link precedente smette di valere), **telefono** (formato internazionale, serve per SMS
  e chiamate) e, per operatori, lavoratori e reperibili, le **sedi visibili** (vuoto = tutte).
- Il telefono dei colleghi lo vede solo chi gestisce persone, allarmi o pianificazione. Chi non
  coordina nessuno vede solo sé stesso nell'elenco.
- Un utente retrocesso ha subito i nuovi permessi; uno eliminato perde la sessione.
- **Disattiva accesso** (scheda della persona): per chi lascia l'azienda o ha l'account
  compromesso. La persona esce subito da console e app, non entra più (nemmeno con Autentika), le
  sue chiavi di integrazione vengono revocate e i link di invito annullati. Lo storico (interventi,
  consuntivi, ronde, allarmi) resta intatto: per questo è la strada giusta quando l'eliminazione è
  bloccata da uno storico. Gli instradamenti degli allarmi **non** si toccano da soli: un avviso
  elenca dove la persona compare ancora (gruppi di escalation, assegnazioni di escalation, profili di protezione,
  reperibilità future) perché tu la sostituisca con chi è in servizio. **Riattiva accesso** la fa
  rientrare. Non si disattiva sé stessi né l'ultimo amministratore; tutto finisce nel registro.
- **Email di accesso**: maiuscole e minuscole non contano (Mario.Rossi@… e mario.rossi@… sono la
  stessa persona); l'email si salva in minuscolo.
- Quando l'amministratore reimposta la password di una persona, o la persona sceglie una nuova
  password da un link di invito, le sessioni già aperte si chiudono e nel registro compare
  «password reimpostata» (mai la password). La propria password si cambia solo dal profilo, con
  quella attuale; durante l'accesso assistito del superadmin non si cambia nessuna password.
- Nel link di invito la password vale esattamente come la scrivi: non può iniziare o finire con
  uno spazio. Il link si usa una volta sola, anche se lo si apre due volte insieme.

**Gruppi di persone**: insiemi di persone riusabili ovunque (squadre, reparti, zone, turni). Un
gruppo ha nome e **tipo**; le **squadre** sono gruppi di tipo «squadra». Si usano per assegnare
interventi, percorsi di ronda e cantieri, per i ruoli personalizzati e, con **Importa in gruppo
di escalation**, per copiarne i membri in un gruppo di escalation (la copia non si svuota se elimini il gruppo di
partenza).

**Ruolo nella squadra** (M4, con il modulo Interventi): **gestisci** su una squadra apre l'elenco
**Persona · Ruolo nella squadra · Oggi**. Per ogni membro spuntato si sceglie **Caposquadra**, **Vice**
o **Membro**; **Oggi** dice **Presente** o **Assente · ferie** (malattia, permesso, assenza) secondo le
assenze di oggi. Il riquadro **Chi guida oggi** dice chi avvia e chiude gli interventi della squadra
adesso: il caposquadra, se è assente il vice, se mancano tutti e due «chiunque della squadra». Un solo
caposquadra e un solo vice per squadra: scegliendone due la console lo dice («Un solo caposquadra per
squadra: hai scelto …») e non salva nulla; per scambiare i ruoli basta sceglierli e salvare una volta. Il
ruolo vale solo in quella squadra e solo finché il gruppo è di tipo «squadra»: cambiando il tipo (es. in
reparto) la console avvisa e al salvataggio caposquadra e vice tornano membri; un gruppo che non è una
squadra non ha chi guida. Nella scheda della squadra, sotto i membri, compaiono il ruolo e
**Chi guida oggi**. Come si usano i ruoli dipende da **Come lavorano le squadre** (Parametri →
Interventi).

**Ruoli personalizzati**: pacchetti di permessi con un nome (es. «DPO» con solo Privacy e Audit),
assegnabili a persone e gruppi. Aggiungono permessi al ruolo base, non ne tolgono. Valgono subito.

**Permessi**: la tabella ruolo × permesso. Si aggiungono o tolgono permessi a un ruolo per tutta
l'azienda; un pallino segna ciò che è diverso dal predefinito; **ripristina default** torna
all'origine.

| Permesso | Cosa consente |
|---|---|
| Amministrazione completa | tutto |
| Sicurezza · Vedere allarmi | Centrale, mappe, dispositivi, report |
| Sicurezza · Gestire allarmi | prendere in carico, chiudere, annotare, provare gli allarmi |
| Dispositivi · Inviare comandi | comandi ai dispositivi |
| Lavoro sul campo · Pianificare | ordini, interventi, ronde, turni |
| Consuntivi · Approvare / Vedere tutti | approvazione e lettura di tutti i consuntivi |
| Interventi · Vedere tutti | tutti gli interventi delle proprie sedi |
| Costi · Vedere | budget, costi, SAL, fatture, prezzi dei materiali |
| Configurazione · Sola lettura | impostazioni e diagnostica senza modificarle |
| Lavoro personale | i propri interventi, consuntivi, ronde e turni nella dashboard |
| Amministrazione · Utenti e ruoli | persone, gruppi, permessi, ruoli, sedi, asset |
| Amministrazione · Dispositivi | censimento, chiavi, onboarding, aree, piantine |
| IoT · Regole e sensori | regole sensori, monitoraggio e alert IoT |
| Reperibilità | gruppi, turni di reperibilità, trigger, profili, recapiti |
| Impostazioni del tenant | configurazione guidata, moduli, funzioni AI |
| Privacy (GDPR) | export e anonimizzazione dei dati personali |
| Audit · Registro attività | lettura del registro attività |
| Dashboard · Organizzare | riquadri della dashboard |

Permessi predefiniti per ruolo: l'**operatore** vede e gestisce gli allarmi e invia comandi; il
**reperibile** gestisce gli allarmi; il **responsabile** vede e gestisce gli allarmi, approva, vede
tutti i consuntivi, gli ordini e i costi; il **pianificatore** pianifica; l'**auditor** vede
allarmi, consuntivi, ordini, costi e configurazione; il **lavoratore** accede ai propri dati.

**Regole di sicurezza della delega**
- Chi gestisce le persone senza essere amministratore può dare solo i permessi che ha già: non
  crea amministratori, non si promuove, non modifica chi ha più permessi di lui.
- Non si può retrocedere o eliminare l'ultimo amministratore attivo.

### Sedi e asset
Menu **Impostazioni → Sedi e asset**.
- **Sedi**: nome, indirizzo, posizione, fuso orario (vuoto = quello dell'azienda) e **indicazioni
  d'accesso** (visibili solo a pianificatore, amministratore e tecnico assegnato). **Trova sulla
  mappa dall'indirizzo** compila la posizione; trascina il segnaposto per il punto esatto
  (cancello, ingresso). La ricerca dell'indirizzo la fa il tuo browser con il servizio impostato dal
  superadmin; di base nessuno: il pulsante è spento con la spiegazione e la posizione si mette con
  il segnaposto o con le coordinate.
- **Orari della sede**: fasce in cui si può lavorare (giorni e ore, es. lun–ven 8:00–17:00; vuoto =
  sempre). Un intervento fuori orario viene segnalato e bloccato salvo «procedi comunque».
- **Fuso orario dell'azienda** (predefinito Europa/Roma): vale per le ronde pianificate.
- **Mezzi e attrezzature**: veicoli, macchine, attrezzi. Il **tipo** è libero (furgone, piattaforma,
  trattorino…): i tipi di attività chiedono i mezzi per tipo. Con il modulo **Mezzi e attrezzature**:
  **stato** (disponibile, fermo, dismesso: fermo o dismesso non si prenota), **qualifica per l'uso**
  (es. piattaforma → abilitazione PLE), **scadenze** (revisione, tagliando, assicurazione, verifica:
  segna **fatta** quando è fatta) e **📅 prenotazioni** della settimana mezzo per mezzo.

Sedi, persone e asset collegati ad altri dati (allarmi, ordini…) non si possono eliminare finché
sono in uso. Un dispositivo invece si può eliminare del tutto.

### Integrazioni
Menu **Impostazioni → Integrazioni** (permesso «Impostazioni»; di default l'amministratore).

- **Chiavi di integrazione**: servono a collegare il gestionale (ERP), il software turni o un agente.
  **+ Nuova chiave**: nome, permessi (solo quelli che hai anche tu), **scadenza obbligatoria** (al
  massimo i giorni di **Parametri → Integrazioni → Chiavi di integrazione: durata massima**, predefinito
  365) e, se vuoi, **IP ammessi** (indirizzi o reti, es. `203.0.113.10, 198.51.100.0/24`): la chiave
  vale solo da lì, una chiamata da altrove viene rifiutata e il tentativo resta nel registro attività.
  **IP ammessi** si cambia anche dopo, dalla riga della chiave. La chiave si mostra **una volta sola**:
  copiala e consegnala a chi configura il collegamento. **Revoca** la disattiva subito. Le azioni
  fatte con una chiave compaiono nel registro attività con il suo nome.
- **Rinnovo**: i giorni prima della scadenza indicati in Parametri (predefinito 30) la chiave risulta
  **da rinnovare**: un riquadro in cima alla pagina e la voce «Chiavi di integrazione da rinnovare»
  tra le cose da fare dell'amministratore; il promemoria resta nel registro attività. Per rinnovare:
  crea una nuova chiave con gli stessi permessi, mettila nel sistema collegato, poi revoca la vecchia.
  Le chiavi create prima del 30/11/2026 senza scadenza («0 = mai») ne hanno ricevuta una d'ufficio
  (365 giorni dall'aggiornamento, voce «api_key_expiry_set» nel registro).
- **Importa da file CSV**: clienti, sedi, commesse o interventi da un file esportato dal gestionale. La
  colonna **ref** è il codice del gestionale: reimportando lo stesso file si aggiorna, senza doppioni.
  Il rapporto indica le righe nuove, aggiornate e quelle con errori (con il motivo).

### Privacy e audit
Menu **Impostazioni → Privacy e audit** (permessi «Privacy (GDPR)» o «Audit · Registro
attività»; di default l'amministratore).

- **Dati personali**: elenco delle persone filtrabile per email, ruolo, stato, con export CSV.
- **Esporta** (diritto d'accesso): scarica un file con tutti i dati della persona: profilo,
  check-in, diario, reperibilità, allarmi, recapiti, gruppi, dispositivi, turni, assenze,
  consuntivi, ronde, presenze, qualifiche, interventi, **posizioni GPS** (app personale e badge
  nei periodi in cui erano assegnati a lei), ore lavorate, prenotazioni dei mezzi, righe di
  pianificazione, richieste all'assistente AI e le **azioni registrate** a suo nome.
- **Anonimizza** (diritto all'oblio): sostituisce email e telefono con valori anonimi, blocca
  l'accesso, toglie la persona da gruppi, reperibilità future e ruoli, libera badge e app,
  cancella le posizioni dell'app personale e il testo del diario. Lo storico di allarmi,
  consuntivi e ronde resta, con un identificativo anonimo. Non si può anonimizzare sé stessi,
  l'ultimo amministratore o chi ha allarmi aperti assegnati (riassegnali prima).
- **Conservazione dei dati**: mostra se è attiva la cancellazione automatica dei dati vecchi e
  dopo quanti giorni (si imposta in **Parametri → Privacy**). Oltre il limite si cancellano allarmi
  chiusi, segnalazioni non collegate ad allarmi, misure dei sensori IoT, alert IoT chiusi e comandi
  ai dispositivi già conclusi. Gira da sola ogni ora circa; **Applica adesso** la esegue subito,
  dopo una conferma, e dice quanti dati ha cancellato.
- **Registro attività**: chi ha fatto cosa e quando, con filtri per azione, persona, testo e date,
  ed export CSV. Le azioni sono descritte in chiaro (es. «Campo: valore»). Anche gli export sono
  registrati. Il registro è **in sola aggiunta**: nessuno lo modifica o cancella, salvo
  l'anonimizzazione (che sostituisce solo l'email e il telefono esatti della persona, mai parti di
  altre email) e la conservazione oltre il limite.
- **Integrità del registro** (decisione PO AC-06, 30/11/2026): ogni riga è legata alla precedente da
  un'impronta crittografica calcolata su email e telefoni **pseudonimizzati** (un'impronta con
  chiave al posto del valore in chiaro). Una riga cambiata, tolta o inserita a mano rompe la catena e
  la verifica del superadmin lo segnala; l'anonimizzazione GDPR invece non la rompe. Una riga di una
  persona anonimizzata cambiata in qualsiasi altro modo è segnalata come cambiata. Le righe di
  prima del 30/11/2026 sono state incatenate in quel momento: la prova vale da allora.
- Quando l'azienda viene **eliminata** dal superadmin, il suo registro attività resta come prova per
  il periodo scelto nei Parametri della piattaforma (iniziale 365 giorni), poi viene cancellato.

---

<a id="cap8"></a>
## 8. Assistente e agente AI

Con il modulo **Assistente YouWorker.ai e diario vocale** l'AI entra nei processi: risponde a
domande sui dati dell'azienda, propone azioni e scrive note e righe. La connessione al fornitore
AI (youworker.ai oppure un fornitore esterno) la imposta il superadmin.

**Attivare le funzioni** — **Moduli e AI → AI** (amministratore). Ogni processo si accende da
solo:

| Processo | Cosa fa |
|---|---|
| Assistente operativo | risposte in linguaggio naturale su tutti gli ambiti che la persona vede, in sola lettura, con fonti e periodo (vedi «Assistente ✦ su tutti gli ambiti») |
| Agente AI | analizza e scrive: note di diario, righe di consuntivo, note sugli allarmi, report, bozze di intervento |
| Sintesi allarmi | riassunto e prossime verifiche su un allarme, in Centrale (lavoratore per nome, dispositivo con batteria, posizione a parole, passo della catena di avviso, reperibili, cronologia, allarmi precedenti) |
| Suggerimento regole sensori | proposte di regole dai dati dei sensori |
| Anomalie check-in | schemi ricorrenti nei check-in mancati |
| Brief dell'intervento | promemoria operativo su un intervento, in console («Brief AI») e nell'app dell'operaio, solo sugli interventi che la persona vede |
| Intervento da testo o email | dall'email o dal messaggio del cliente propone il nuovo intervento; cliente, sede e tipo li abbina il sistema; lo crea la persona |
| Sintesi consuntivi | riepilogo di ore e spese per chi approva |
| Diario vocale | trascrizione dell'audio delle note di lavoro e del testo dettato in «Intervento da testo o email» (per «Intervento da testo o email», per la nota strutturata e per i mancati infortuni solo con un server AI interno; non disponibile con Anthropic, che non trascrive l'audio, né con un server che non trascrive: il processo risulta spento con il motivo) |
| Nota di lavoro strutturata | nell'app dell'operaio propone voce di diario, ore e mancato infortunio da confermare una per una; solo con un server AI interno (art. 9) |
| Analisi dei cruscotti IoT | lettura AI dei valori e degli allarmi di un cruscotto IoT |
| Suggerimento di smistamento | nel dettaglio di un allarme in Centrale: passi numerati di cosa fare adesso, ognuno con le sue fonti; riguarda anche uomo a terra, cadute e immobilità, quindi si accende solo con un server AI interno all'azienda |
| Bozza del passaggio di consegne | nel «Passaggio di consegne» della Centrale: testo in parole per chi entra in turno (conteggi ed elenchi li calcola sempre il sistema); stessa regola art. 9: solo con un server AI interno |
| Bozza del rapporto sull'allarme | nel «Rapporto sull'allarme» di un allarme preso in carico o chiuso: bozza delle sezioni in parole con le fonti, «DA COMPILARE» dove mancano i dati; la firma è sempre di una persona. Con un fornitore esterno spento, con il motivo, solo per uomo a terra, cadute, immobilità e allarmi da misure sanitarie |

I processi che inviano al fornitore AI **dati personali** (segnati «dati personali») partono
**spenti**. Per accenderli l'amministratore legge e conferma un **avviso privacy**: va fatto solo
se il trattamento è coperto dalle informative e dal contratto con il fornitore. La conferma resta
nel registro attività. Il suggerimento delle regole sensori non usa dati personali.

La pagina mostra **a quale fornitore e a quale server** vanno i dati («Fornitore AI: OpenAI · server
api.openai.com»; con un server nella rete interna dell'azienda «Fornitore AI: server interno 10.20.10.24 ·
… · nella rete interna dell'azienda»), e l'avviso privacy li nomina. Lo stesso nome compare in testa a
ogni risposta dell'AI. La conferma vale **solo per quel fornitore e quel
server** (decisione PO AI-07, 30/11/2026): se il superadmin cambia fornitore o indirizzo, i processi
con dati personali **si spengono da soli** e la pagina mostra «Il fornitore AI è cambiato», con il
fornitore di prima. Restano spenti finché l'amministratore non li riaccende confermando l'avviso con
il nome del nuovo fornitore. I processi senza dati personali restano accesi. Il cambio resta nel
registro attività dell'azienda.

**Dati sulla salute (art. 9 GDPR)** — uomo a terra, cadute e immobilità possono rivelare dati sulla
salute. Con un fornitore AI **esterno** l'AI non li tratta (decisione PO 01/12/2026): il «Suggerimento
di smistamento» e la «Bozza del passaggio di consegne» sono spenti e non si accendono (riguardano anche
quegli allarmi), e in Centrale il pulsante **Sintesi AI** di quegli allarmi è disattivato con il motivo;
nella sintesi degli altri allarmi gli allarmi precedenti di quei tipi non sono mai inclusi. Lo stesso vale per i dati dei sensori sulla salute (battito, ossigenazione,
cadute…): l'«Analisi AI» di un cruscotto come Health Care è disattivata con il motivo, la sintesi di un
allarme nato dal battito è rifiutata e l'agente non legge quei valori. Con un server AI interno
all'azienda (dichiarato dal superadmin) funzionano.

**Lavoro sul campo (lotto 5, 02/12/2026, rivisto)** — Con **Detta (AI)** al fornitore va l'audio così com'è: per
«Intervento da testo o email», per la nota strutturata e per i mancati infortuni si usa solo con un server AI interno.
«Intervento da testo o email» manda al fornitore il testo **senza email,
numeri di telefono e coordinate** (li legge solo il sistema) e l'elenco dei vostri tipi di attività; con un fornitore
esterno un testo che parla di salute non parte. La «Nota di lavoro strutturata» dell'operaio si accende solo con un
server AI interno, perché una nota dal campo può descrivere infortuni o malori. Il «Brief dell'intervento» con un
fornitore esterno non manda le segnalazioni di mancato infortunio. In tutti e tre i casi l'AI propone e basta: crea,
salva e conferma sempre una persona, e un mancato infortunio non diventa mai un allarme.

**Come risponde l'AI** —
- nella **lingua della console** (IT/EN) di chi chiede;
- con gli orari nell'**ora locale dell'azienda** e i nomi leggibili (tipi di allarme, stati, priorità),
  mai codici;
- al fornitore vanno i **nomi** delle persone (o «Persona N» se il nome non è registrato), mai le email;
- se l'AI non risponde in tempo, risponde vuoto o si interrompe a metà, compare un **messaggio in
  parole** (es. «la risposta dell'AI si è interrotta a metà…»), mai un riquadro vuoto. Le frasi dell'AI
  dentro le pagine (tecnico suggerito, sostituti, proposta di turni) aspettano poco: poi resta il consiglio
  calcolato senza AI, con il motivo;
- l'analisi dei check-in mancati dice il periodo davvero esaminato («negli ultimi 14 giorni»).

**Usare l'agente** — **Analisi → Agente AI** in console, o **Assistente AI sul campo**
nell'app del lavoratore. Scrivi cosa ti serve; l'agente legge i dati e propone le azioni.
- Le azioni sensibili compaiono come **proposte da confermare**, descritte in chiaro (per
  l'attivazione di un dispositivo: modello, identificativo, lavoratore, gruppo di escalation e profilo;
  per una regola sensori: condizione e tipo di allarme). La conferma vale una volta, per te, entro
  il tempo impostato in Parametri (iniziale 30 minuti). Anche nell'app del lavoratore la proposta
  si conferma con un tocco.
- Quando confermi l'**attivazione di un dispositivo** si apre la stessa guida di collegamento del
  kit manuale, con la credenziale: copiala subito, si mostra una sola volta.
- Se l'agente ha letto testi dell'azienda (note, diari, messaggi dei dispositivi), **ogni**
  scrittura diventa una proposta da confermare: un testo letto non può far agire l'agente da solo.
- L'agente rispetta gli stessi permessi e le stesse sedi della console: la prontezza di un
  dispositivo la vede solo chi amministra i dispositivi, una nota su un allarme la scrive solo chi
  gestisce la sua sede. Lo stesso vale per la sintesi AI di un allarme, l'analisi dei check-in
  mancati, le risposte dell'assistente (check-in scaduti, ultimo allarme, ordini attivi), gli alert e i
  valori dei sensori IoT e il **Brief AI** di un intervento (solo chi vede quell'intervento in console,
  nelle sue sedi).
- Le azioni sulla catena di sicurezza restano sempre manuali. Spegnere l'AI non toglie mai
  l'inserimento manuale, il check-in o l'SOS.

**Assistente ✦ su tutti gli ambiti** (lotto 4, 02/12/2026) — il pulsante in basso a destra apre l'**Assistente**.
Chiedi in parole su allarmi, check-in, turni, reperibilità, ronde, ore e spese, qualifiche e patentini, mezzi, meteo,
pianificazione automatica e interventi: «chi è reperibile adesso?», «turni di domani», «ci sono buchi nella
reperibilità?», «ronde di oggi», «consuntivi da approvare», «patentini in scadenza», «che tempo fa domani a Magazzino
Nord?».
- L'assistente **legge soltanto**: vede gli stessi dati delle pagine che apri tu (stessi permessi e sedi). Chi non
  pianifica vede solo i propri turni, consuntivi e qualifiche; un ambito di un modulo spento non è disponibile.
- Sotto ogni risposta: il **periodo** coperto dai dati, i **dati letti**, le **fonti** (si toccano: aprono la pagina
  o l'allarme; su telefono il pannello si chiude) e chi ha risposto («OpenAI · sola lettura», «server interno …»
  oppure «calcolata senza AI»). Un numero scritto dall'AI che non è nei dati letti compare in «Numeri da verificare».
- **Ricorda le ultime domande** della sessione (iniziale 6; il superadmin lo cambia in Parametri → *Assistente e agente
  AI: domande ricordate*): «turni di domani» e poi «e quelli di Giulia?» funziona. Ricorda le domande, non le risposte.
  La memoria vale solo per te e per quell'accesso, è senza email, telefoni e posizioni e si cancella quando esci (anche
  alla fine di un'impersonazione) o con **Nuova conversazione**. Con un fornitore AI esterno non ripresenta le domande
  fatte quando il fornitore era il server interno.
- **Non agisce mai sugli allarmi**: «chiudi l'allarme», «prendi in carico», «silenzia», «metti … in reperibilità»
  ricevono subito un rifiuto (senza AI) e il rimando alla procedura in Centrale. Se l'AI chiedesse di scrivere
  qualcosa, la richiesta è rifiutata e la risposta lo dice.
- **Senza AI** (processo spento, limiti di richieste, AI che non risponde o supera il tempo massimo) resta la risposta
  calcolata dal sistema, con le fonti e il periodo, e il motivo.
- Al fornitore AI vanno la domanda e i dati letti per rispondere (nomi delle persone, sedi, orari, stati, ore,
  scadenze), mai email, telefoni, coordinate o identificativi dei dispositivi; con un fornitore esterno niente allarmi
  che possono rivelare dati sulla salute né note scritte a mano.

L'**Agente AI** usa gli stessi strumenti di lettura (turni, reperibilità, ronde, ore e spese, qualifiche, mezzi, meteo,
pianificazione), mostra periodo e fonti, ricorda le tue ultime richieste della sessione con le azioni già fatte (non le
sue risposte; si azzerano con **Nuova conversazione** e all'uscita) e lascia le scritture sensibili come proposte da confermare.

**Report AI per ambito** (lotto 3, 01/12/2026) — in **Analisi → Agente AI**, riquadro **Report AI per
ambito**. Scegli l'**ambito**, gli **ultimi giorni** (iniziale 30: Parametri → *periodo del report AI*), la
**sede** (tutte quelle che vedi, oppure una) e, se vuoi, **cosa vuoi sapere**. Gli ambiti sono solo quelli
dei moduli attivi per cui hai il permesso della pagina: **Allarmi e sicurezza** (chi vede o gestisce gli
allarmi), **Check-in** (chi vede la Centrale), **Escalation e consegna degli avvisi** (chi gestisce la
reperibilità), **Ronde** e **Dispositivi** (supervisione), **Interventi** (chi pianifica o vede tutti gli
interventi), **Ore e spese** (chi vede tutti i consuntivi), **IoT**. Il sistema calcola le **cifre** del
periodo (quanti, di che tipo, per sede, tempi mediani, classifiche) con le tue sedi; l'AI scrive solo il
**commento**. Nella pagina le cifre del sistema stanno accanto al commento, con il periodo, la sede e il
fornitore; se il commento riporta un numero che non è tra le cifre compare «Numeri del commento che non
sono nelle cifre del sistema (valgono le cifre)». Al fornitore vanno solo le cifre: mai nomi, email,
telefoni o coordinate. Con un fornitore esterno gli allarmi che possono rivelare dati sulla salute (uomo a
terra, cadute, immobilità, misure sanitarie) e gli allarmi IoT su grandezze sanitarie **non sono nel
report**: la pagina dice quanti sono stati esclusi. Il report si salva da solo: l'elenco sotto lo riapre
con le sue cifre.

**Limiti e parametri** — **Parametri → Assistente AI** (amministratore; valori iniziali = quelli di
prima):
- **Lunghezza massima di una richiesta** (200–20 000 caratteri, iniziale 4 000): domanda
  all'assistente, compito dell'agente, richiesta di report. Oltre, la richiesta è rifiutata e non
  parte verso il fornitore.
- **Richieste per persona** in un minuto (iniziale 10) e nelle 24 ore (iniziale 300); 0 = nessun
  limite. Oltre il limite compare «troppe richieste all'AI»; l'assistente risponde comunque senza AI.
- **Passi massimi dell'agente** (1–12, iniziale 6), **validità di una proposta** (5–1 440 minuti,
  iniziale 30), **periodo dell'analisi dei check-in mancati** (iniziale 14 giorni), **periodo del
  report AI** (iniziale 30 giorni), **dimensione massima della nota vocale** (1–24 MB, iniziale 20).
- Il superadmin fissa in **Parametri → Assistente AI** i **tempi massimi** e le **lunghezze massime
  delle risposte** (frasi nelle pagine 20 s e 2 048 token; pulsanti 60 s e 4 096 token; agente 60 s per
  passo, 180 s in tutto, 4 096 token) e il limite di richieste **per azienda** nelle 24
  ore (iniziale 5 000) e vede i consumi di ogni azienda (richieste e chiamate al fornitore, ultime 24
  ore e 30 giorni) nella sua **connessione AI**.

**Privacy dei dati AI** — i report AI, le proposte dell'agente e la memoria delle conversazioni aperte sono nell'export dei dati della
persona; con l'anonimizzazione il suo nome sparisce dai report (anche la richiesta che aveva
scritto) e le sue proposte si cancellano; la conservazione dei dati cancella anche i report AI
oltre il limite. Le proposte usate o scadute si cancellano da sole entro un giorno.

---

<a id="cap9"></a>
## 9. Superadmin

La console superadmin gestisce tutte le aziende della piattaforma. Ha cinque schede:
**Panoramica**, **Tenant**, **Sistema**, **Scenari IoT**, **Cataloghi**.

### Accesso e verifica in due passaggi
- Ogni account superadmin usa **password e codice** di un'app di autenticazione (verifica in due
  passaggi obbligatoria).
- Al primo accesso con la password si apre solo la pagina di attivazione. Inquadra il **QR** con
  l'app di autenticazione (Google Authenticator, Microsoft Authenticator, FreeOTP…) oppure inserisci
  la chiave (pulsante **Copia chiave**; dal telefono anche **Apri nell'app**), poi scrivi il codice
  di 6 cifre e premi **Attiva la verifica**. Da lì servono sempre password e codice. Lo stesso codice
  non vale due volte.
- La chiave **resta la stessa** finché non attivi la verifica: se chiudi la pagina o la sessione
  scade, rientri con la password e ritrovi lo stesso QR; se l'hai già aggiunta nell'app scrivi solo
  il codice. **Genera una nuova chiave** serve solo se vuoi ricominciare: dopo la conferma la voce
  già aggiunta nell'app smette di funzionare e va sostituita.
- **Sistema → Account superadmin**: nuovo account (password di almeno 12 caratteri, o di più se
  impostato in Parametri), disattiva o
  riattiva (mai sé stessi, sempre almeno uno attivo), nuova password, **azzeramento della
  verifica** (telefono perso), cambio della propria password. Quando un account viene disattivato
  o cambia password o verifica, le sue sessioni aperte si chiudono, **compresi gli accessi
  assistiti** (impersonazioni) che sta facendo.
- L'accesso assistito a un'azienda non dura più della sessione superadmin da cui parte; tornando al
  pannello si riprende la scadenza di prima (non si rinnova senza un nuovo accesso).
- Con la verifica attiva, se manca il codice la risposta è sempre «inserisci il codice», giusta o
  sbagliata che sia la password (la risposta non rivela se la password è giusta); un errore conta
  come tentativo sbagliato. L'email non distingue maiuscole e minuscole.
- In un'installazione di prova (`YW_SEED_DEMO=1`) la verifica non è imposta solo a chi accede dalla
  macchina stessa; da qualsiasi altro indirizzo serve comunque.

### Panoramica
Riepilogo: aziende totali, operative, da configurare, sospese, utenti, dispositivi, allarmi
aperti, inviti in sospeso; stato sintetico del sistema e alert recenti.

### Tenant
Elenco compatto delle aziende con stato e prontezza («operativo», «da configurare», «invito in
sospeso»), filtri rapidi e ricerca. Un clic espande la riga.

**Creare un'azienda** (**+ Nuovo tenant**)
1. Nome e **slug** (diventa l'indirizzo `slug.<dominio>`, con anteprima) ed email
   dell'amministratore.
2. **Pacchetto**: attiva in un colpo i moduli di *sicurezza*, *campo*, *IoT* o *completo*.
3. **Licenze** app e IoT (vuoto = illimitato). Sono indicative: oltre il limite nulla si blocca,
   ma si vede l'uso in rosso e l'amministratore riceve un avviso.
4. Facoltativo: uno **scenario IoT** con dati demo.
5. Attivazione dell'amministratore: **invito monouso** (consigliato: ricevi il link da consegnare,
   valido 7 giorni) oppure password diretta (solo prove; deve rispettare la lunghezza minima della
   password iniziale, prima il server accettava anche un solo carattere).

**Parametri → Sicurezza dell'accesso** (valgono per tutte le aziende; valori iniziali = quelli di
prima):
- **Tentativi sbagliati dallo stesso indirizzo** (3–20, iniziale 5): superati, da quell'indirizzo
  l'accesso si blocca anche con la password giusta. **Sulla stessa persona da qualsiasi indirizzo**
  (5–100, iniziale 20): superati, si bloccano e si rallentano solo le password sbagliate; con quella
  giusta la persona entra sempre (decisione PO AC-22).
- **Durata del blocco** (1–60 minuti, iniziale 5): è anche il periodo in cui si contano gli errori.
- **Lunghezza minima delle password**: scelta dalla persona (8–64, iniziale 10), iniziale data da un
  amministratore (8–64, iniziale 8), superadmin (12–64, iniziale 12). Si contano i caratteri. Le
  password già in uso restano valide fino al prossimo cambio.
- **Validità del link di invito** (1–30 giorni, iniziale 7): vale per i link creati da quel momento.

**Parametri → Privacy → Conservazione del registro attività di un'azienda eliminata** (30–3650
giorni, iniziale 365; decisione PO AC-23, 30/11/2026): eliminando un'azienda il suo registro attività
(con le email delle persone) resta come prova per questi giorni, poi la conservazione automatica lo
cancella; della sua catena d'integrità resta solo l'impronta finale. L'eliminazione lo ricorda.

**Parametri → Rete → Proxy fidati**: indirizzi IP dei proxy davanti a YouWorkforce, separati da
virgole. Solo da loro si accetta l'indirizzo del client indicato dal proxy (serve al limite dei
tentativi). Vuoto se non c'è un proxy; mai indirizzi che non controlli.

**Parametri → Dispositivi → Conservazione dei tentativi di collegamento rifiutati** (1–365 giorni,
iniziale 30). Nella stessa sezione: **tolleranza sull'orologio dei dispositivi** (10–3600 secondi,
iniziale 120: un orario della misura più avanti di così vale come ora di arrivo) e **collegamenti
contemporanei dei badge Teltonika** (iniziale 5000; `YW_TELTONIKA_MAX_CONN` vale solo se il
parametro non è impostato).

**Parametri → Broker MQTT dei sensori**: collegamenti in totale (iniziale 500; `YW_MQTT_MAX_CONN`
vale solo se il parametro non è impostato) e per azienda (400); collegamenti non ancora autenticati
in totale (50) e dallo stesso indirizzo (10), così chi apre collegamenti a vuoto non blocca i
sensori veri; tempo per presentare la credenziale (5 s); chiusura per inattività dei sensori senza
keepalive (600 s); ogni quanto si ricontrolla la credenziale dei sensori collegati (30 s: un token
revocato o un modulo spento chiudono la connessione entro questo tempo; un'azienda sospesa resta
collegata solo per gli allarmi salva-vita); **Porta MQTT in chiaro**
(0 = spenta, iniziale; 1 = accesa: solo per installazioni di prova o reti private, perché la chiave
del sensore viaggia leggibile; vale entro pochi secondi e spegnendola i sensori collegati in chiaro
vengono scollegati).

**Dettaglio di un'azienda**
- **Moduli** raggruppati per area (Sicurezza lavoratore, Lavoro sul campo, IoT, Assistente AI):
  un interruttore per modulo, effetto immediato.
- **Amministrazione**: licenze e **identità visiva** (logo PNG, JPEG o WebP fino a 512 KB, colori).
  Il logo dell'azienda prende il posto del suo nome; il logo YouWorkforce resta sempre.
- **Impersona admin**: entri come un amministratore reale dell'azienda, per assistenza. Se non ne
  esiste uno, va creato o reinviato l'invito. Uscendo torni alla tua identità.
- **Strumenti per modulo**: le impostazioni dei moduli dell'azienda.
- **Scenari IoT (casi d'uso)**: attiva o rimuove gli ambienti IoT sull'azienda. Le regole di uno
  scenario valgono per **tutti** i dispositivi dell'azienda: premendo **Attiva** (o «Attiva tutti»)
  compare prima l'elenco dei **sensori reali** che quelle regole possono far scattare (quelli che
  mandano già le stesse misure, anche dentro gli eventi di badge e app degli ultimi 30 giorni, e i
  sensori IoT senza quelle misure) e serve **Conferma e attiva**;
  anche il server rifiuta l'attivazione senza conferma. Se l'azienda non ha una catena di
  escalation, le regole «Uomo a terra» dello scenario non vengono create e il pannello lo dice.
- **Visibilità mappe**: quali mappe (esterne, interne) l'azienda vede.
- **Login con Autentika**: accesso con l'account YouCo, accanto a quello con password.
  - Si impostano issuer del tenant Autentika, client e segreto (cifrato) e indirizzo di ritorno, da
    registrare identico in Autentika.
  - Opzioni: provider preferito, risorsa per i ruoli, creazione dell'utente al primo accesso,
    collegamento per email verificata, ruolo predefinito e corrispondenza dei ruoli.
  - **Verifica collegamento** controlla issuer, chiavi, PKCE e credenziali; **Attivo** mostra il
    bottone sulla pagina di accesso.
  - Con Autentika **attivo**, gli amministratori dell'azienda amministrano solo entrando con
    Autentika (la verifica in due passaggi è quella di Autentika); con la password gestiscono solo gli
    allarmi. **Requisito per i clienti della Pubblica Amministrazione** (ACN, NIS2): attivare
    Autentika con la verifica in due passaggi obbligatoria lato Autentika. Vie d'emergenza se
    Autentika non funziona: **Impersona admin** (accesso assistito) oppure togliere **Attivo**, che
    ridà subito alla password le funzioni di amministrazione.
- **Connessione AI**: fornitore (youworker.ai, OpenAI, DeepSeek, Anthropic, personalizzato),
  indirizzo, modello e chiave (salvata cifrata). Dopo il salvataggio YW verifica che il fornitore
  risponda.
  - L'indirizzo deve essere **https** (decisione PO AI-12, 30/11/2026). Il collegamento in chiaro
    (http) è ammesso solo verso la macchina stessa o verso un server della rete interna che dichiari
    con la casella **Server AI nella rete interna (on-prem)**: dichiarazione e ritiro restano nel
    registro attività dell'azienda. Un server di rete interna non dichiarato è rifiutato anche in
    https; gli indirizzi di collegamento locale e i metadati del cloud (169.254.0.0/16, 100.100.100.200
    e simili, anche scritti come indirizzi IPv6 che li contengono) sono sempre rifiutati. Il controllo
    si ripete prima di ogni chiamata (anche per indirizzi salvati prima della regola), la chiamata si
    collega solo agli indirizzi appena controllati (un nome che cambia indirizzo subito dopo il
    controllo non porta altrove) e YW non segue i reindirizzamenti del fornitore. Connessioni salvate
    prima della regola verso un server della rete interna (indirizzo IP, anche in https) sono state
    dichiarate on-prem dall'aggiornamento, con una riga nel registro; quelle con un nome di server
    vengono controllate al primo uso e, se il nome porta alla rete interna, dichiarate allo stesso
    modo (riga «dichiarato d'ufficio» nel registro).
  - Cambiando fornitore o server, i processi AI con dati personali dell'azienda si spengono finché il
    suo amministratore non conferma di nuovo l'avviso privacy (decisione PO AI-07): il pannello dice
    quanti ne sono stati spenti.
- **Sospendi**: *subito* oppure *alla data* con un motivo (fino ad allora l'amministratore vede un
  avviso). Prima di confermare la finestra mostra quanti turni aperti, check-in in corso e
  allarmi salva-vita aperti ci sono. Decisione PO SL-11/ES-12 (30/11/2026): un'azienda sospesa ha
  la console bloccata e le funzioni commerciali ferme, ma la **sicurezza dei lavoratori resta
  attiva**: SOS, uomo a terra, immobilità, check-in mancato e perdita di contatto continuano a
  essere ricevuti (badge e app), controllati e inoltrati ai reperibili con la rete di ultima
  istanza, anche quelli aperti prima della sospensione. L'app del lavoratore resta collegata e
  mostra «Accesso dell'azienda sospeso: restano attivi SOS, check-in e controlli di sicurezza».
  Chi gestisce gli allarmi (permesso «vedere/gestire gli allarmi», es. amministratore, operatore,
  reperibile) può ancora accedere: la console mostra un avviso rosso e solo la **Centrale**, con
  i soli allarmi salva-vita, da prendere in carico e chiudere con l'esito. Gli altri utenti sono
  disconnessi e non accedono; gli eventi non salva-vita dei dispositivi sono ignorati. I **sensori
  IoT** (HTTP, LoRaWAN, MQTT) restano collegati: se scatta una regola salva-vita («Uomo a terra»)
  l'allarme si apre con escalation; il resto della telemetria non viene registrato e i comandi
  restano in coda.
  **Riattiva** o **Annulla sospensione programmata** la riportano attiva.
- **Elimina**: cancellazione definitiva di tutti i dati; per confermare si riscrive lo slug.

### Sistema
- **Stato sistema**: server (CPU, memoria, disco), applicazione e database, code e carico, con
  semaforo verde/giallo/rosso. Un controllo automatico apre un alert per ogni problema nuovo, lo
  notifica al superadmin e lo chiude quando rientra; c'è lo **storico alert**. Il controllo gira
  separato dal resto: se il motore di lavoro si blocca, scatta l'alert.
- **Configurazione monitoring**: soglie e destinatari email/SMS degli alert di sistema.
- **Consegna allarmi**: dice se la consegna è **reale**, **di prova** o **simulata** (rosso), e lo
  stato di email e Slack.
- **Canali di consegna degli allarmi**: Twilio per SMS e chiamate (con numero mittente in formato
  internazionale), Slack, relay email. Sono gli unici collegamenti esterni oltre all'AI. Le
  credenziali le imposta solo il superadmin, sono cifrate e non vengono più mostrate dopo il
  salvataggio. Con **modifica** i valori non segreti compaiono già scritti; i segreti si scrivono
  in una casella nascosta. Lasciare la casella vuota non cambia nulla: per togliere un valore c'è
  il pulsante **togli**.
- **Cifratura dei segreti**: la chiave che protegge le chiavi AI, i canali di consegna e i codici
  della verifica in due passaggi. YW la genera da solo e la conserva sigillata dal server.
  - Imposta subito una **passphrase di recupero** (almeno 12 caratteri) e conservala in un posto
    sicuro: serve per sbloccare la chiave su un altro server, dopo un ripristino o una migrazione.
    YouWorkforce non può recuperarla. Finché manca, il controllo è giallo.
  - **Ruota la chiave** per ricifrare i segreti con una chiave nuova.
  - **Chiave bloccata** (server nuovo): sbloccala con la passphrase. Se è persa, **Azzera la
    chiave** (scrivendo AZZERA): le chiavi AI salvate vanno reinserite. Con la chiave bloccata gli
    allarmi funzionano comunque.
- **Dispositivi rifiutati**: badge che provano a collegarsi e vengono rifiutati, con motivo
  (sconosciuto, conteso tra più aziende, modulo spento) e aziende in cui l'IMEI è registrato.
- **Integrità del registro attività** (decisione PO AC-06, 30/11/2026): **Verifica ora** ricalcola la
  catena di impronte di ogni azienda e del piano di controllo e dice se è integra; per una catena
  rotta indica il problema (righe mancanti, riga cambiata) e il numero di riga. Le righe
  anonimizzate per il GDPR sono contate a parte e non sono un problema. Ogni verifica resta nel
  registro della piattaforma. **Applica ora la conservazione delle aziende eliminate** cancella
  subito il registro delle aziende eliminate da più giorni di quelli impostati (lo fa comunque da
  solo ogni mezz'ora circa).

### Scenari IoT
Catalogo degli ambienti IoT (16 predefiniti): crea, modifica, disattiva o elimina. Uno scenario
predefinito si disattiva ma non si elimina; uno attivo su qualche azienda non si elimina; le
modifiche valgono per le nuove attivazioni (per aggiornare un'azienda si riapplica lo scenario).
Rimuovendo uno scenario da un'azienda si elimina solo la sua sede demo, se vuota.

### Cataloghi
- **Pacchetti**: i gruppi di moduli proposti quando crei un'azienda (Sicurezza lavoratore, Lavoro
  sul campo, IoT, Completo e quelli che aggiungi). Per ogni pacchetto scegli nome, descrizione e
  moduli; i moduli di cui questi hanno bisogno si attivano da soli. Un pacchetto disattivato non
  compare più nella creazione delle aziende. I predefiniti non si eliminano. Cambiare un pacchetto
  non tocca le aziende già create.
- **Tipi di evento**: nome, famiglia e spiegazione di ogni tipo di evento (SOS, uomo a terra,
  dispositivo offline, ingresso in area…), uguali in Centrale, mappe, report, messaggi di allarme e
  regole di tutte le aziende. La **famiglia** raggruppa le varianti: per esempio «Dispositivo che
  non comunica» comprende dispositivo offline, perdita contatto, segnale periodico assente e
  dispositivo inattivo. La colonna **Gestione** dice se il tipo è un evento, un allarme critico o
  un allarme salva-vita: lo decide il prodotto e non si modifica da qui.

---

<a id="cap10"></a>
## 10. Domande frequenti e problemi comuni

| Problema | Causa probabile | Cosa fare |
|---|---|---|
| In Centrale c'è l'avviso «Gli allarmi non arrivano ai reperibili» | consegna simulata o di prova | chiedi al superadmin di configurare i canali di consegna |
| Un reperibile non riceve SMS | telefono mancante, non verificato, oppure opt-out | inserisci il telefono in Persone e permessi, verificalo in Escalation → Recapiti; se c'è opt-out fai rispondere START o premi Riabilita e riverifica |
| Arriva l'SMS ma non la chiamata | fallback vocale spento o canale voce non attivo | Escalation → Notifiche → Fallback vocale; verifica i canali con il superadmin |
| Un allarme critico non va a nessuno | nessun profilo, routing né gruppo di default | imposta il gruppo di default e la rete di ultima istanza |
| Gli allarmi dei sensori non vengono inoltrati | manutenzione attiva | Escalation → Notifiche → Termina (i salva-vita passano comunque) |
| La voce Escalation non compare | nessun modulo che produce allarmi è attivo | chiedi al superadmin di attivarne uno |
| Il badge non si collega | IMEI errato, server o porta sbagliati, IMEI conteso, modulo spento | scheda del badge → Collegamento → verifica ora |
| Il badge è assegnato ma non c'è allarme di silenzio | non è stato messo in servizio | scheda del badge → Metti in servizio |
| Nessun allarme di silenzio fuori turno | è impostato «solo durante il turno» | Collegamento dispositivi → Soglie e allarmi |
| L'app non sorveglia il silenzio | manca il modulo Forza lavoro e turni, o il lavoratore non ha iniziato il turno | attiva il modulo; il lavoratore preme Inizia turno |
| L'immobilità non scatta mai | «solo durante il turno» senza modulo Forza lavoro e turni | togli la spunta nel profilo o attiva il modulo |
| Falsi allarmi di silenzio dell'app | il telefono sospende l'app a schermo bloccato | inserisci il telefono del lavoratore (riceve il preavviso SMS); per chi è a rischio usa un badge |
| Il suono dell'allarme in console non parte | il browser blocca l'audio prima del primo clic | clicca il banner «Audio disattivato — clicca per attivare» in alto (o un punto qualsiasi della pagina) |
| Le mappe hanno uno sfondo a griglia senza strade | nessun servizio delle mappe impostato (predefinito, nessun servizio esterno) | posizioni e aree sono esatte; per lo sfondo il superadmin imposta un servizio in Parametri della piattaforma → Mappe e indirizzi |
| Nell'app mancano SOS e check-in | modulo Lone Worker non attivo | chiedi al superadmin |
| Non posso timbrare l'entrata in cantiere | hai una presenza aperta altrove, oppure non sei nella squadra assegnata | timbra l'uscita dove indicato; chiedi al pianificatore |
| Presenza «fuori area · da verificare» | eri oltre 500 metri dal cantiere o il GPS era impreciso | il responsabile la verifica; la presenza vale |
| Non posso approvare un consuntivo | è tuo, oppure è di una sede che non ti è assegnata | lo approva un collega autorizzato |
| La riga del consuntivo è «da valorizzare» | il listino non ha la manodopera per quella persona e quel giorno | chi approva fissa la tariffa, o si aggiunge la voce al listino |
| Non vedo i prezzi | non hai il permesso «Costi · Vedere» | chiedi all'amministratore |
| Una funzione AI non si accende | connessione AI assente o avviso privacy non confermato | il superadmin imposta la connessione; l'amministratore conferma l'avviso |
| Accesso bloccato per qualche minuto | troppi tentativi sbagliati | aspetta 5 minuti |
| «Riferimento non valido: il dato indicato non appartiene alla tua azienda» | si è tentato di collegare un dato di un'altra azienda | scegli un dato della tua azienda |

---

<a id="appendice"></a>
## Appendice tecnica

Riferimento rapido per chi gestisce il server. La procedura completa (checklist di un ambiente di
produzione, rilascio di un'azienda, collaudo, consegna) è nel [manuale tecnico](manuale-tecnico.md).

### Componenti e porte
- **Core** (Rust): API, motori nativi (escalation, ricezione dispositivi, IoT), migrazioni
  automatiche all'avvio. Porta HTTP predefinita `8080` (`YW_BIND`).
- **Console** (Go): serve console, superadmin e app del lavoratore e inoltra `/api` al core. Porta
  `8081`. Su Windows si avvia `console.exe` dalla cartella `console/`.
- **PostgreSQL 18** con isolamento per azienda nel database (Row Level Security).
- **Teltonika TCP** `5027` (`YW_TELTONIKA_PORT`, `off` per disattivare); `YW_TELTONIKA_MAX_CONN`
  (predefinito 5000) collegamenti insieme. Un collegamento che non completa l'identificazione entro
  10 secondi o resta muto per 20 minuti viene chiuso (il badge si ricollega da solo).
- **MQTT** cifrato `8883` (`YW_MQTTS_PORT`) con certificato e chiave `YW_MQTT_TLS_CERT`/
  `YW_MQTT_TLS_KEY`. La porta **in chiaro** `1883` (`YW_MQTT_PORT`) è **spenta di base**: la chiave
  del sensore (username MQTT) viaggerebbe leggibile. Si accende solo esplicitamente, con il
  parametro della piattaforma **Porta MQTT in chiaro** (superadmin → Parametri → Broker MQTT dei
  sensori, 1 = accesa) oppure, se il parametro non è salvato, con `YW_MQTT_PLAIN=on`; vale entro
  pochi secondi, senza riavvio, e spegnendola i sensori collegati in chiaro vengono scollegati.
  `YW_MQTT_PORT=off` la vieta sempre. Installazioni di sviluppo e prova: `docker-compose.yml`, la
  CI e il lanciatore `scripts/dev-run.sh` hanno `YW_MQTT_PLAIN=on` (un database nuovo parte quindi
  con la 1883 aperta; le suite `iot-mqtt`, `iot-guards`, `devices-iot-po` la usano). Un valore
  salvato in Parametri vince sempre sull'ambiente. `YW_MQTT_MAX_CONN` (predefinito 500).

Avvio rapido: `docker compose up -d --build` (console su `:8081`, core su `:8080`).

### Parametri di funzionamento (da UI, non da file)

Tutto quello che un'azienda o il gestore della piattaforma può voler cambiare si imposta dalla
console, non da variabili d'ambiente.

- **Console → Impostazioni → Parametri** (amministratore, permesso «Impostazioni tenant»):
  - *Cantieri* (se il modulo è attivo): **distanza massima dalla sede per la timbratura** (da 50 a
    5000 m, predefinito 500; oltre, la presenza vale ma è «fuori area») e **chiusura d'ufficio delle
    presenze dimenticate** (da 4 a 48 ore, predefinito 16);
  - *Privacy*: **conservazione dei dati** (0 = mai cancellare, oppure da 30 a 3650 giorni). Si
    cancellano allarmi chiusi, segnalazioni non collegate ad allarmi, misure dei sensori IoT, alert
    IoT chiusi e comandi ai dispositivi già conclusi; il registro attività resta almeno 365 giorni.
  - *Documenti*: **lingua del piè di pagina e del timbro dei documenti** (Italiano, predefinito, o
    English): data, pagina, codice di verifica, timbro «Privacy e sicurezza verificate» e foglio «Verifica»
    di PDF, stampe, Excel e Markdown escono in questa lingua per tutti, qualunque sia la lingua della
    console di chi li genera. Il contenuto del documento resta nella lingua di chi lo genera.
  - *Sensori IoT* (se il modulo IoT è attivo): **sensore silenzioso** (dopo quanti minuti un
    sensore senza una sua soglia risulta offline e apre l'alert; da 5 a 10080, predefinito 60,
    0 = nessun avviso), **scadenza dei comandi ai sensori** (da 1 a 10080 minuti, predefinito 60) e
    **alert di soglia rientrato** (dopo quante misure di fila nella norma l'alert si chiude da solo
    come «rientrato»; da 1 a 1000, predefinito 3, 0 = mai automatico).
  - *Ronde* (se il modulo è attivo): quando una ronda mai chiusa diventa **abbandonata** e apre
    l'allarme «Ronda abbandonata» in Centrale: minuti oltre la durata massima del percorso (da 5 a
    240, predefinito 60) e ore per i percorsi senza durata massima (da 1 a 24, predefinito 8);
    **finestra di recupero della ronda mancata** (da 1 a 48 ore, predefinito 6: dopo un fermo più
    lungo arriva un solo allarme riepilogativo «N ronde non verificate durante il fermo del sistema»);
  - *Interventi* (se il modulo è attivo): **ora predefinita delle manutenzioni generate** (da 0 a 23,
    predefinito 9; un piano può avere un'ora propria);
  - *Sicurezza del lavoratore*: **suono dell'allarme salva-vita in console: ripetizione** (da 3 a 60
    secondi, predefinito 10; non si spegne): ogni quanti secondi la console suona di nuovo per un
    SOS, uomo a terra, immobilità, check-in mancato o perdita di contatto finché qualcuno non lo
    prende in carico;
  - *Accesso*: **durata dell'accesso alla console** (da 1 a 24 ore, predefinito 12: dopo queste ore
    dall'accesso la console chiede di nuovo la password) e **scadenza dell'accesso all'app del
    lavoratore per non utilizzo** (da 1 a 90 giorni, predefinito 30). L'app resta collegata mentre è
    in uso, anche per turni di 14 ore o più, e chiede la password solo dopo quei giorni senza
    utilizzo. Chi ha permessi di amministrazione dall'app riceve comunque la durata della console.
    Entrambi valgono dal prossimo accesso.
  - *Pianificazione automatica* (se il modulo è attivo): **tempo massimo di calcolo** di una proposta
    (da 5 a 60 secondi, predefinito 20), **passaggi di miglioramento** (da 0 a 20, predefinito 6) e
    **interventi aperti considerati al massimo** (da 100 a 10000, predefinito 3000: oltre, la proposta
    dice quanti sono rimasti fuori);
  - *Analisi e stime* (se il modulo è attivo): **storico usato per le stime** (ultimi mesi, predefinito
    24) e quanti interventi chiusi al massimo (predefinito 50.000, i più recenti); interventi simili
    richiesti per stimare per sede (3), squadra (5) e tipo (5); **correzione massima sulla quantità**
    (200%); soglie delle ricorrenze dei piani di manutenzione (in ritardo oltre il 150% della
    frequenza, meno frequente sopra il 125%, più frequente sotto il 75%);
  - *Meteo* (se il modulo è attivo): **copertura della previsione** per proporre un giorno (90%),
    **pioggia che interrompe il «tempo asciutto dopo»** (in decimi di mm, predefinito 5 = 0,5 mm),
    **giorni di ricerca del primo giorno buono** (da 1 a 14, predefinito 7) e i **limiti di
    sicurezza** per i tipi di attività che li hanno: **vento** (da 20 a 150 km/h, predefinito 45) e
    **caldo** (da 25 a 45 °C, predefinito 35);
  - *Integrazioni*: **chiavi di integrazione: durata massima** (da 1 a 730 giorni, predefinito 365) e
    **promemoria prima della scadenza** (da 1 a 180 giorni, predefinito 30);
    **ritardo di sicurezza dell'elenco delle modifiche** letto dal gestionale (da 0 a
    600 secondi, predefinito 5). L'elenco non va mai oltre l'inizio di una modifica ancora in corso,
    così nessuna modifica lunga va persa; le più recenti arrivano alla lettura dopo.
- **Superadmin → Parametri**: **indirizzo pubblico della piattaforma** (link in SMS, email, inviti,
  risposte alle chiamate), **dominio delle email di allarme**, **contatto per MET Norway** e ogni
  quanti minuti controllare le **previsioni MET Norway da aggiornare** (predefinito 5). Se il
  superadmin non li imposta valgono i valori dell'installazione e, in mancanza, il predefinito; la
  pagina dice quale valore è in uso.
- **Superadmin → Parametri → Mappe e indirizzi** (predefinito di tutte le voci: **nessun servizio
  esterno**):
  - **Servizio delle mappe**: indirizzo https delle tessere con `{z}`, `{x}`, `{y}` (es.
    `https://mappe.azienda.it/{z}/{x}/{y}.png`; niente `{s}`, niente http in chiaro). Vuoto = mappe di
    console e app su sfondo neutro a griglia, con la nota «Sfondo della mappa non attivo» e la scala;
    posizioni, aree e percorsi restano esatti. **Crediti dello sfondo**: il testo chiesto dalla
    licenza del servizio (es. «© OpenStreetMap contributors»).
  - **Servizio di ricerca degli indirizzi**: indirizzo https di un servizio compatibile con
    Nominatim. Vuoto = **Trova sulla mappa dall'indirizzo** (sedi, cantieri) spento con la
    spiegazione e **Mostra indirizzo** assente sotto le mappe delle posizioni.
  - **Pulsante «Apri in mappa»**: indirizzo di una mappa esterna con `{lat}` e `{lon}`. Vuoto = il
    pulsante non c'è; resta **Copia coordinate**.
  - **Pulsante «Naviga» dell'app del lavoratore**: indirizzo del navigatore con `{lat}` e `{lon}`
    al posto della destinazione. Vuoto = nell'app niente **Naviga**; nella scheda dell'intervento
    restano la mappa del luogo e **Copia coordinate**.
  - **Percorso della giornata nell'app del lavoratore**: indirizzo del navigatore con `{tappe}`
    (deposito, tappe, ritorno al deposito, scritte `lat,lon` e separate da «/»). Vuoto = niente
    **Apri il percorso della giornata nel navigatore**.
  Se un servizio chiede una chiave d'accesso nell'indirizzo, usa una chiave limitata al dominio
  della console: la vede chiunque usi le mappe, perché è il suo browser a chiamare il servizio.
  Gli indirizzi completi li ricevono solo le persone che hanno fatto l'accesso; senza accesso si
  leggono solo i nomi dei server, che servono alla politica di sicurezza della console.
  Il server della console ammette nella sua politica di sicurezza (CSP) **solo** i server impostati
  qui, e li toglie quando si tolgono (entro una decina di secondi; le pagine aperte vanno
  ricaricate). Impostare un servizio significa che i browser di operatori e lavoratori gli inviano
  posizioni guardate o cercate e il proprio indirizzo IP: va indicato come destinatario
  nell'informativa privacy dell'azienda.

Ogni parametro mostra nome, spiegazione, limiti e valore predefinito; un valore fuori limiti viene
rifiutato con un messaggio che riporta i limiti; «Ripristina predefinito» torna al valore di
prodotto. Ogni modifica finisce nel registro attività.

### Variabili principali

| Variabile | A cosa serve |
|---|---|
| `YW_DB_OWNER`, `YW_DB_RT` | connessioni al database (proprietario per le migrazioni, ruolo applicativo senza bypass dell'isolamento) |
| `YW_BASE_DOMAIN`, `YW_CONTROL_HOST` | dominio delle aziende (`slug.<dominio>`) e host di controllo |
| `YW_CORE_URL`, `YW_CONSOLE_BIND` | indirizzo del core per la console e porta della console |
| `YW_SUPERADMIN_EMAIL`, `YW_SUPERADMIN_PASS` | creano solo il **primo** account superadmin |
| `YW_SUPERADMIN_MFA=on` | impone la verifica in due passaggi anche in sviluppo |
| `YW_KEYSTORE_DIR` | su Linux, cartella della chiave di macchina (predefinita `/var/lib/youworkforce`, non va scritta a mano) |
| `YW_SECRET_KEY` | solo per convertire segreti di versioni vecchie; dopo la conversione si toglie |
| `YW_COOKIE_SECURE=1` | forza `Secure` sempre; non serve più: `Secure` è già il comportamento predefinito (vedi **Parametri → Rete**) |
| `YW_TRUSTED_PROXIES` | proxy fidati da cui leggere l'indirizzo reale del client; solo valore iniziale: si gestisce in superadmin → Parametri → Rete |
| `YW_METNO_URL` | indirizzo del servizio MET Norway (predefinito `https://api.met.no`; nei test un finto servizio locale) |
| `YW_ESC_TWILIO_*`, `YW_ESC_FROM`, `YW_ESC_SLACK_TOKEN`, `YW_ESC_SMTP_RELAY_URL`, `YW_ESC_SINK_URL` | solo valori iniziali dei canali di consegna: il superadmin li sovrascrive da *Sistema* |
| `YW_ESC_PUBLIC_BASE`, `YW_EMAIL_DOMAIN`, `YW_METNO_CONTACT` | solo valori iniziali di indirizzo pubblico, dominio delle email di allarme e contatto meteo: il superadmin li imposta da *Parametri* |
| `YW_SYS_*` | soglie predefinite del monitoring di sistema |
| `YW_METRICS_TOKEN` | protegge l'endpoint delle metriche |
| `YW_WORKER_STACK_MB` | memoria di stack dei processi di lavoro (predefinita 32) |
| `YW_SEED_DEMO=1` | dati e accessi dimostrativi: **mai in produzione** |
| `TEST_CLOCK=1` | orologio di test e funzioni di collaudo: **mai in produzione** |

### Sicurezza
- Password con argon2id; sessioni su database con scadenza e uscita lato server; protezione CSRF;
  limite dei tentativi di accesso condiviso tra istanze.
- L'azienda si ricava dal dominio o dalla credenziale del dispositivo, mai dal contenuto dei dati.
  Ogni riferimento tra dati è verificato nel database: un dato di un'altra azienda viene rifiutato.
- Segreti (chiavi AI, canali di consegna, codici di verifica) cifrati con la chiave gestita da YW.
  Conservare la passphrase di recupero.
- Per la produzione: HTTPS davanti a console e core (il proxy deve passare `X-Forwarded-Proto: https`), MQTT su TLS, porta 5027
  protetta da rete privata, VPN o allowlist.
- Più istanze del core possono funzionare insieme (eventi in tempo reale tramite il database).
- La ricerca degli indirizzi la fa il browser dell'utente: il server non invia posizioni a servizi
  esterni.

<a id="per-saperne-di-piu"></a>
### Per saperne di più

| Area | Documento |
|---|---|
| Installazione, configurazione e consegna | [manuale-tecnico.md](manuale-tecnico.md) |
| Registro dettagliato delle modifiche | [manuale.md](manuale.md) |
| Meteo, analisi, pianificazione automatica | [meteo-operativo.md](meteo-operativo.md) · [analisi-stime.md](analisi-stime.md) · [pianificazione-automatica.md](pianificazione-automatica.md) |
| App dell'operaio | [app-operaio.md](app-operaio.md) |
| Integrazioni e Autentika | [integrazioni.md](integrazioni.md) · [autentika-integrazione.md](autentika-integrazione.md) |
| Interfaccia della console | [console-ui-manuale.md](console-ui-manuale.md) |
| Reperibilità (escalation) | [escalation-manuale.md](escalation-manuale.md) |
| Dispositivi GPS e badge | [dispositivi-gps.md](dispositivi-gps.md) |
| IoT nativo | [iot-nativo.md](iot-nativo.md) |
| Ronde e punzonature | [ronde-manuale.md](ronde-manuale.md) |
| Consuntivi | [consuntivi-correttezza.md](consuntivi-correttezza.md) |
| Ore lavorate, squadre, listino | [proposte-campo-ca4-ca5-ca6.md](proposte-campo-ca4-ca5-ca6.md) |
| Moduli e funzioni | [moduli-autonomia.md](moduli-autonomia.md) |
| Permessi e ruoli personalizzati | [capability-layer.md](capability-layer.md) · [custom-roles.md](custom-roles.md) |
| Privacy e audit | [gdpr-privacy-audit.md](gdpr-privacy-audit.md) |
| Sedi e navigazione | [sedi-geocoding-navigazione.md](sedi-geocoding-navigazione.md) |
