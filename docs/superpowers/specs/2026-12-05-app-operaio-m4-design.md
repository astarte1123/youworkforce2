# App dell'operaio M4 — caposquadra, presenze e uso senza rete

Data: 05/12/2026 · Stato: in approvazione (scelte PO: modalità per azienda, presenze con orari
propri «B», approcci 1A + 2A, mockup Presenze 1 e Senza rete 1, correzioni dopo la chiusura «A», più
tratti per persona «A»).
Mockup: https://claude.ai/artifact/FvHVFcgw1oDnYRJiwoUaPN

## Perché

Le aziende (Idealverde: 66 giardinieri, 9 squadre, e tenant simili) non lavorano tutte allo stesso
modo. In alcune gira **un telefono per squadra**, in mano al caposquadra; in altre **ognuno ha il suo
telefono**. YouWorkforce non sa a priori quale delle due: deve permettere entrambe, scelte
dall'amministratore dell'azienda. Oggi poi:

- il caposquadra non esiste: una squadra (`app.user_groups`) è un elenco piatto di persone;
- «Sono arrivato», «Avvia lavoro» e «Completa» valgono per l'intervento intero e li preme chiunque
  della squadra;
- **le ore di squadra non esistono**: il registro ore (`app.work_hours`, mig 0158) conta solo gli
  interventi assegnati a una persona; su un intervento della squadra nessuno ha le sue ore;
- in campo la rete manca spesso: oggi funzionano senza rete SOS, «Stai bene?», note e bozza del
  rapporto, ma **non** arrivo, avvio, chiusura, foto e invio delle segnalazioni.

## Obiettivi

1. L'admin dell'azienda sceglie come lavorano le squadre (tre modalità, sotto).
2. Ogni squadra ha un caposquadra e, se serve, un vice; chi guida oggi si calcola da solo dalle assenze.
3. Ogni persona ha **entrata e uscita** sugli interventi della squadra → le sue ore nel registro ore.
4. Le azioni dell'app dell'operaio **non si perdono senza rete**: vanno in coda sul telefono e partono
   da sole, con l'ora in cui sono state fatte; quelle non più possibili si mostrano «non applicate».

## Non obiettivi

- Consuntivi (timesheets) e loro approvazione: invariati. Le presenze alimentano il **registro ore**
  (`work_hours`), non creano consuntivi.
- Sincronizzazione in background ad app chiusa (Background Sync): non su iPhone; eventuale extra futuro.
- App da store, lingue nuove.
- Presenze sugli interventi assegnati a una sola persona: lì fa tutto lei, come oggi.

## Anti-obiettivi (sarebbe un fallimento anche se funziona)

- **SOS, «Stai bene?», immobilità, allarmi e dispositivi IoT rallentati, bloccati o cambiati** da
  modalità, ruoli, coda o presenze. L'SOS resta nella sua coda dedicata (SL-10), mai dietro altre azioni.
- Aziende già attive che cambiano comportamento senza che l'admin lo scelga.
- Una squadra bloccata perché il caposquadra non c'è.
- Un'azione fatta senza rete che si perde in silenzio, o che parte due volte.
- Un operaio di un'altra squadra o azienda che vede o cambia presenze non sue.

## Modalità dell'azienda

Parametro nuovo `campo.modo_squadre` (Parametri → sezione «Interventi», modulo `interventi`,
`Kind::Choice`), titolo **«Come lavorano le squadre»**. Vale solo per gli interventi **assegnati a una
squadra** (`assigned_group` non nullo e `assigned_user` nullo).

| Valore | Nome in pagina | Chi registra arrivo / avvio / chiusura | Presenze |
|---|---|---|---|
| `come_oggi` (**predefinito**) | Come oggi | chiunque della squadra (invariato) | nessuna |
| `telefono_squadra` | Un telefono per squadra | solo chi guida | le segna chi guida per tutti («Chi c'era») |
| `ognuno` | Ognuno il suo telefono | avvio e chiusura: solo chi guida; arrivo = la propria presenza | ognuno la sua («Sono arrivato» / «Vado via»); chi guida corregge |

Scelta di progetto (mia, accettata): predefinito `come_oggi`, così nessuna azienda cambia
comportamento finché l'admin non sceglie.

## Ruolo nella squadra e chi guida

- Colonna nuova `role` su `app.user_group_members`: `caposquadra | vice | membro` (predefinito
  `membro`). **Al più un caposquadra e un vice per squadra** (vincolo nel DB). Il ruolo vale solo in
  quella squadra.
- Si imposta nella pagina Squadre della console (mockup «Squadre»), da chi gestisce le squadre oggi.
- **Chi guida oggi** (calcolato, mai salvato): il caposquadra se non è assente oggi
  (`app.worker_absences` che copre il momento, fuso dell'azienda); altrimenti il vice se non assente;
  altrimenti **nessuno → chiunque della squadra** può avviare e chiudere (la squadra non si blocca).
  Stessa regola anche se il ruolo non è proprio assegnato.
- Nelle modalità `telefono_squadra` e `ognuno` il server **rifiuta** (403, messaggio chiaro) arrivo
  (solo `telefono_squadra`), avvio e chiusura di un intervento di squadra da chi non guida; l'app non
  mostra quei pulsanti e scrive chi li registra (mockup «Telefono di un altro della squadra»).
- Il pianificatore (console) può sempre agire su ogni intervento, come oggi.

## Presenze

Tabella nuova `app.work_order_presence`: una riga per **tratto** di presenza (scelta PO 2A: chi
esce e rientra, o un intervento su più giorni, ha più tratti; le pause non contano). Colonne:
`id`, `tenant_id`, `work_order_id` (FK CASCADE), `user_id` (FK users), `in_at`, `out_at` (nullable
finché è lì), `set_by` (chi ha scritto l'ultima volta), `corrected` (bool: scritta o cambiata da chi
guida o dal pianificatore per un altro), `updated_at`. **Al più un tratto aperto** per (intervento,
persona) (indice unico parziale su `out_at IS NULL`); tratti della stessa persona sullo stesso
intervento non sovrapposti. RLS `tenant_isolation`, GRANT a `app_rt`.

- **`ognuno`**: «Sono arrivato» apre un tratto con `in_at`; «Vado via» lo chiude con `out_at`; un
  nuovo «Sono arrivato» apre un altro tratto. Il **primo** «Sono arrivato» della squadra vale anche
  come arrivo dell'intervento (`arrived_at`). Se chi guida avvia il lavoro senza aver segnato il
  proprio arrivo, gli si apre un tratto dall'ora di avvio (scelte mie).
  Alla **chiusura** dell'intervento chi è ancora presente esce all'ora di chiusura (scelta mia,
  accettata). Chi guida vede «Presenze della squadra» (mockup «Caposquadra · presenze della
  squadra») e può segnare o correggere per un altro («Segna per lui», tocco su una persona →
  entrata/uscita); la correzione resta marcata «corretta da <nome>».
- **`telefono_squadra`**: «Siamo arrivati» registra l'arrivo dell'intervento; «Chi c'è oggi» apre
  l'**elenco con orari** (opzione 1 del mockup «Presenze»): una riga per persona della squadra,
  casella spuntata per i presenti (gli assenti di oggi già tolti), orario precompilato
  arrivo → chiusura, toccabile per cambiarlo; «Conferma e chiudi l'intervento» salva le presenze e
  chiude; «Salva senza chiudere» solo le presenze.
- Presenze **solo dei membri attuali della squadra** assegnata (più chi ha già una presenza
  sull'intervento). Uscita non prima dell'entrata; orari non nel futuro dell'orologio di dominio.
- Il pianificatore vede e corregge le presenze nella scheda dell'intervento in console (scelta mia).
- **Correzioni dopo la chiusura** (scelta PO 1A): chi guida la squadra corregge fino alla fine del
  giorno di chiusura (fuso dell'azienda, orologio di dominio); il pianificatore sempre (sedi
  permesse). È l'eccezione dichiarata al blocco degli interventi chiusi (CA-13): vale solo per le
  presenze. Ogni correzione va nel registro attività con chi l'ha fatta e il prima/dopo; le ore del
  registro ore si aggiornano di conseguenza.
- **Ore**: il registro `app.work_hours` prende, per gli interventi di squadra completati, una riga per
  presenza chiusa (`in_at` → `out_at`, tipo «intervento», fatturabile come oggi); gli interventi di
  una persona restano come sono. Nessuna doppia conta.
- Registro attività (audit) per ogni correzione fatta per un altro.

## Uso senza rete (coda delle azioni, approccio 1A)

Nell'app dell'operaio (`console/static/worker/`):

- Le azioni **arrivo, avvio, chiusura (con rapporto), presenze (propria e «Chi c'era»), foto
  dell'intervento e invio della segnalazione** non chiamano più direttamente il server: vanno in una
  **coda sul telefono** (IndexedDB; le foto come blob), ognuna con `client_key` univoco e l'**ora del
  telefono** in cui è stata fatta.
- La coda parte subito se c'è rete, altrimenti appena torna (evento `online`, avvio dell'app, ritorno
  in primo piano, ogni 30 s mentre l'app è aperta), **in ordine**. L'SOS **non** passa da qui: resta
  nella sua coda e ha sempre la precedenza.
- **Doppioni**: il server ricorda il `client_key` di ogni azione applicata (tabella
  `app.client_actions`, per azienda e persona, conservata 7 giorni) e a un invio ripetuto risponde
  con lo stesso esito senza rifarla.
- **Ora del telefono**: le rotte accettano `at` facoltativo; si usa se non è nel futuro (tolleranza
  2 minuti) e non più vecchia di 24 ore, altrimenti vale l'ora del server e l'azione è marcata «ora
  corretta dal server». Logica con l'orologio di dominio (`st.clock`).
- **Esiti**: rete assente o 5xx/408/429/sessione scaduta → resta in coda; 4xx → **non applicata**,
  con il messaggio del server in parole (es. «l'intervento è stato annullato dal pianificatore»).
- **Versione dell'intervento** (scelta mia): oggi «Avvia» e «Completa» mandano la `version` e un
  cambio qualunque del pianificatore dà 409. Per le azioni dalla coda (con `client_key`) il server
  **non** confronta la versione: le rifiuta solo se il passo non è più possibile (intervento annullato,
  già chiuso da un altro, stato incompatibile). Un ritocco del pianificatore non butta il lavoro fatto
  senza rete; due azioni in fila («Avvia» poi «Completa») non devono indovinare la versione.
- **Chi guida si controlla all'ora dell'azione** (`at`, scelta mia): le assenze hanno inizio e fine e
  si leggono a quell'ora; il ruolo nella squadra si legge com'è adesso (non ha storico). Così un vice
  che ha chiuso senza rete perché il caposquadra era assente non si vede rifiutare la chiusura.
- L'app mostra lo stato come nel mockup **«Senza rete · Opzione 1»**: fascia arancione in alto
  «Senza rete · N azioni da inviare» (anche con rete, finché la coda non è vuota: «N azioni in invio»),
  riquadro «Da inviare» con le azioni in attesa, riquadro rosso «Non applicata» con il motivo e «Ho
  capito». La giornata riflette subito l'azione fatta (es. «Lavoro avviato»), segnata come da inviare.
- Uscita dall'app (logout) con azioni in coda: avviso che si perderebbero, con scelta esplicita.
- Limiti: foto in coda al più 30 o 60 MB in tutto; oltre, l'app dice di aspettare la rete.

## Moduli e sicurezza

- Tutto sotto il modulo `interventi`: spento → niente modalità, ruoli, presenze né coda delle azioni
  di intervento. SOS e «Stai bene?» seguono i loro moduli come oggi.
- Ogni query su `owner_pool` filtra `tenant_id`; rotte nuove con controllo di modulo dichiarato
  (`qa/handler-guards.sh`) e ACL: la propria presenza solo su interventi della propria squadra; le
  presenze altrui solo da chi guida quella squadra o dal pianificatore (sedi permesse).
- GDPR: le presenze sono dati personali → export della persona (art. 15), anonimizzazione (restano
  con lo pseudonimo, come le ore), conservazione come gli interventi. `client_actions` purgata a 7
  giorni. Documentare in `docs/gdpr-privacy-audit.md`.
- Orologio: logica e confronti con `st.clock.now()`; attese tecniche con `now()` SQL di proposito.

## Interfaccia (dai mockup scelti)

- **Console → Parametri → Interventi**: «Come lavorano le squadre», tre scelte con spiegazione (mockup
  «Parametri»), nota su caposquadra/vice e ore.
- **Console → Squadre**: colonna «Ruolo nella squadra» (Caposquadra / Vice / Membro) e «Oggi»
  (Presente / Assente · motivo), riquadro «Chi guida oggi».
- **Console → scheda intervento**: sezione «Presenze» (persona, entrata, uscita, «corretta da …»),
  modificabile dal pianificatore.
- **App**: come nei mockup «Telefono del caposquadra», «Presenze · Opzione 1», «Telefono di un altro
  della squadra», «Operaio · la mia presenza», «Caposquadra · presenze della squadra», «Senza rete ·
  Opzione 1». Nessun codice grezzo in pagina; testi IT + EN (i18n); classi con i token di `app.css`.

## Cosa resta a chi costruisce

Nomi delle rotte e forma esatta dei JSON; struttura di IndexedDB; come la giornata riflette le azioni
in coda; come si calcola «chi guida» in `GET /api/my/day` (campo da aggiungere per l'app, valido
anche senza rete con l'ultima copia); dettagli di migrazione (numeri dal 0206).

## Prove richieste

- e2e nuova (in `qa/run-all.sh`): le tre modalità; chi guida con caposquadra/vice assenti e senza
  ruoli (anche all'ora `at` di un'azione in coda); rifiuti 403 ai non capi; presenze proprie e
  corrette; più tratti (esce e rientra) con ore sommate senza pause; correzione dopo la chiusura da
  chi guida entro il giorno sì, il giorno dopo no, dal pianificatore sì; azione in coda con versione
  vecchia applicata; chiusura che chiude i tratti aperti;
  ore nel registro senza doppie; ACL fra squadre e fra aziende; `client_key` ripetuto = un solo
  effetto; `at` nel futuro / troppo vecchio; azione su intervento annullato → 4xx «non applicata»;
  modulo spento; GDPR export.
- Giro cliccato (playwright) dell'app con la rete spenta e riaccesa (coda, fascia, «non applicata») e
  delle tre schermate di squadra; giro console (Parametri, Squadre, Presenze nella scheda).
- `MODE=core bash qa/run-all.sh` verde, in particolare po-safety, devices-iot-po, loneworker,
  immobility, escalation-*, module-autonomy, module-gating.
