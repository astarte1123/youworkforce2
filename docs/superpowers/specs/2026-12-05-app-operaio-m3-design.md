# App operaio M3 — Cambi di programma (progetto)

Data: 05/12/2026. Piano generale: `docs/app-operaio.md` (riga M3). Bozza grafica:
https://claude.ai/artifact/FiaGTC8bqaxUmo5rtQz25T — **scelta opzione 1, «Riepilogo in cima»** (05/12/2026).

## Perché

Il pianificatore cambia spesso la giornata (orario, squadra, annullamenti, interventi nuovi). Oggi
l'operaio lo scopre solo ricaricando l'app e senza capire cosa è cambiato: arriva all'ora vecchia, va
nella sede sbagliata o fa un lavoro tolto. M3 gli dice **che** il programma è cambiato (notifica sul
telefono anche ad app chiusa) e **cosa** è cambiato (nell'app). Il pianificatore vede chi ha letto.

## Decisioni del PO

- 05/12/2026, scelta **A**: la notifica push è ammessa anche per «programma cambiato», oltre al
  «Stai bene?» (SL-13). Contenuto minimo, nessun nome né indirizzo: solo «Il tuo programma è
  cambiato». Attivabile per azienda.
- Vincolo del PO per tutto il prodotto: i moduli si accendono e spengono dal superadmin (o dal suo
  gruppo) e tutto deve continuare a funzionare, soprattutto allarmi e controllo dei dispositivi IoT.

## Obiettivi

1. Ogni cambio rilevante di un intervento dell'operaio (o della sua squadra) da oggi a 14 giorni
   viene registrato, da qualunque punto arrivi (console, assegnazione, annullamento, pianificazione
   automatica, piani di manutenzione, integrazioni, conversione richieste, e quelli futuri).
2. Nell'app: segno «cambiato» / «nuovo» / «tolto» e cosa è cambiato (prima → dopo), finché l'operaio
   non lo segna come visto.
3. Notifica push «Il tuo programma è cambiato», una per gruppo di cambi, rimandata nelle ore di
   silenzio dell'azienda.
4. In console, nella scheda dell'intervento: i cambi comunicati e chi li ha visti.

## Non obiettivi

- Nessun dettaglio nella notifica (niente titolo, sede, orario).
- Nessuna conferma obbligatoria o blocco: «visto» è informativo, non un'accettazione.
- Nessun SMS, email o chiamata per i cambi di programma.
- Caposquadra e uso offline con coda: restano M4.

## Anti-obiettivi (fallimento anche se «funziona»)

- Un errore, un ritardo o un servizio push lento nei cambi di programma rallenta o blocca allarmi,
  SOS, «Stai bene?», escalation o la ricezione dai dispositivi IoT.
- Spegnere il modulo Sicurezza toglie le notifiche dei cambi, o spegnere Interventi toglie il
  «Stai bene?».
- Una raffica di notifiche (la pianificazione automatica sposta 40 interventi → 40 notifiche).
- L'operaio vede cambi di interventi di un altro tenant o di squadre non sue.

## Cosa conta come cambio

Sugli interventi (`app.work_orders`): giorno o orario (`scheduled_start`, `scheduled_end`), sede,
istruzioni, tipo di attività o quantità, persona o squadra assegnata (diventa tuo = «nuovo per te»;
non è più tuo = «tolto dal tuo programma», con a chi è passato), annullamento. Non contano: avanzamento
fatto dall'operaio (arrivato, avviato, completato), rapporto, foto, blocco del piano, priorità, titolo.
Un intervento in bozza senza data non conta. Vale solo se il giorno vecchio o nuovo è da oggi a 14
giorni (ora del tenant), come «La mia giornata».

Più cambi dello stesso intervento non ancora visti si fondono: prima (il valore più vecchio) → dopo
(il più nuovo). Se tornano come prima, il segno sparisce.

## Approcci considerati

1. **Registro scritto da un trigger del database su `app.work_orders`** (scelto). Prende ogni via di
   modifica, presente e futura, senza toccare il codice di allarmi e dispositivi. Costo: la logica di
   «cosa conta» sta in SQL; chi ha fatto il cambio arriva da una variabile di sessione impostata dal
   core (assente per i lavori automatici → «pianificazione automatica»).
2. Chiamata esplicita da ogni handler che modifica un intervento. Scartato: 7+ punti oggi, chi
   aggiunge il prossimo se ne dimentica.
3. Confronto fra «giornata vista» e «giornata attuale» calcolato dall'app. Scartato: niente notifica
   ad app chiusa, niente «chi ha visto» per il pianificatore.

## Come è fatto

- **Dati** (migrazione nuova): `app.work_order_changes` (tenant, intervento, quando, chi, valori
  prima/dopo dei campi elencati sopra, stato push) con RLS `tenant_isolation`;
  `app.work_order_change_seen` (tenant, utente, cambio, quando) per «visto». Trigger `AFTER UPDATE`
  (e `AFTER INSERT` per interventi creati già assegnati con data) che scrive solo se un campo che
  conta è cambiato. Pulizia dopo 90 giorni.
- **API dell'operaio** (modulo `interventi`): `GET /api/my/changes` → cambi non visti fusi per
  intervento, con testo in parole («Orario: 9:00 → 11:30», «Tolto dal tuo programma · ora a Squadra
  Sud»), solo interventi propri o delle proprie squadre (assegnazione vecchia o nuova), solo tenant
  della sessione. `POST /api/my/changes/seen` con `{order_ids:[…]}` o `{all:true}`. `GET /api/my/day`
  aggiunge a ogni intervento `change` (tipo e testo) se non visto.
- **API console**: `GET /api/orders/:id/changes` (stessa visibilità della scheda) → cambi con chi li
  ha fatti e, per ogni operaio coinvolto, visto alle / non ancora / notifiche non attive.
- **Notifiche**: un compito a sé nel core, ogni minuto, in un task separato con suoi errori e tempi
  limite (non condivide nulla con escalation, allarmi e ingest IoT). Prende i cambi non ancora
  notificati più vecchi di 60 secondi senza cambi più nuovi per la stessa persona (raggruppa la
  pianificazione automatica), ne ricava le persone, manda **una** push `{"k":"programma"}` a testa.
  Nelle ore di silenzio dell'azienda aspetta la fine. Con il modulo Interventi spento o il parametro
  spento segna i cambi come «non da notificare» (nessun arretrato che parte alla riaccensione).
- **Push separata dal modulo Sicurezza**: iscrizione, chiave e prova del telefono ammesse se c'è
  almeno uno dei due usi attivo (immobilità con «Stai bene?» acceso, oppure Interventi con notifiche
  cambi accese). Il «Stai bene?» non cambia.
- **Parametri azienda** (Parametri, sezione «Interventi», modulo `interventi`):
  `campo.push_cambi` (0/1, predefinito 1) e ore di silenzio `campo.silenzio_dalle` /
  `campo.silenzio_alle` (predefinito 21 e 7; uguali = nessun silenzio).
- **App (opzione 1)**: in «Oggi» (e in «Prossima giornata» se i cambi la riguardano) un riquadro
  «Il tuo programma è cambiato» con il numero dei cambi e l'ora dell'ultimo, la lista per intervento
  (titolo · sede, poi «Orario: 9:00 → 11:30», «Tolto dal tuo programma (ora a Squadra Sud)», «Nuovo
  per te · 14:00–16:00», «Annullato», «Sede: …», «Istruzioni aggiornate»…) e il tasto grande «Ho
  visto» che li segna tutti visti. Nella sequenza le righe hanno l'etichetta CAMBIATO o NUOVO finché
  non sono viste; aprire la scheda di un intervento ne segna visti i cambi. Il riquadro si aggiorna
  quando l'app torna in primo piano o arriva la notifica. La richiesta delle notifiche compare anche senza
  Sicurezza, con il testo adatto («avvisi di cambi di programma» / «sicurezza e cambi»).
  Service worker: `k:"programma"` → «Il tuo programma è cambiato», tocco apre «Oggi». Cache nuova.
- **Console**: nella scheda dell'intervento il riquadro «Cambi comunicati agli operai».
- **Documenti**: `docs/app-operaio.md` (M3 fatta), manuale utente, `docs/gdpr-privacy-audit.md`
  (nuovi dati: chi ha visto cosa e quando; conservazione 90 giorni; anonimizzazione), i18n EN.

## Prove

Suite nuova `qa/field-changes-e2e.sh` (in `run-all` CORE), con il finto servizio push
`qa/push-sink.js`: ogni via di modifica produce il cambio; fusione e ritorno al valore di prima;
nuovo/tolto/annullato; finestra 14 giorni; isolamento tenant e squadre; visto; raggruppamento in una
push; ore di silenzio (orologio di prova); parametro spento; **moduli**: Sicurezza spenta → notifiche
cambi funzionano; Interventi spento → niente cambi né push, e «Stai bene?» con push e SOS funzionano
ancora; Interventi riacceso → nessun arretrato. Restano verdi le suite di allarmi e IoT di `run-all`.
Giro cliccato nell'app e in console.

## Scelte fatte in progettazione (rilettura del revisore)

- **Chi è coinvolto in un intervento di squadra:** la persona assegnata e i membri dei gruppi
  assegnati (tutti i gruppi, come «La mia giornata») **al momento del cambio**, prima e dopo. Gli
  assenti di quel giorno sono avvisati lo stesso (il cambio può riguardare altri giorni).
- **Entrare o uscire da una squadra non è un cambio di programma:** gli interventi compaiono o
  spariscono dalla giornata come oggi, senza segno «nuovo» o «tolto».
- **Modifiche di sistema escluse:** l'anonimizzazione GDPR (e ogni riscrittura tecnica) imposta la
  variabile di sessione `yw.change_kind='sistema'`; il trigger allora non registra.
- **Interventi spento e riacceso:** il compito delle notifiche, trovando il modulo spento, segna i
  cambi «scartati»: non vanno né in notifica né nell'app. Alla riaccensione si parte puliti.
- **Conservazione:** 90 giorni, o meno se il parametro privacy dell'azienda
  (`privacy.retention_days`) è più basso.
- **Parametri** nella sezione esistente «Interventi», non in una nuova.
- **Notifica non mandata** se, a fine silenzio (o al momento dell'invio), la persona ha già visto
  tutti i suoi cambi nell'app.

## Lasciato a chi costruisce

Nomi interni, struttura del trigger, testo esatto delle frasi (in parole, senza codici),
indicizzazione.
