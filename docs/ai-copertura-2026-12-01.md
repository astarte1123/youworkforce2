# Copertura AI in YouWorkforce: stato, lacune e piano (01/12/2026)

Analisi in sola lettura del 01/12/2026 (nessuna modifica al codice). Prove sul DB solo con SELECT;
interrogati solo i server AI interni già configurati.

## Sintesi

- Il motore AI è solido sul piano della sicurezza: cancello unico `ai_gate`, limiti di consumo
  (`ai_usage`), conferma umana delle scritture, controllo degli indirizzi del fornitore, difesa dai
  testi malevoli.
- La copertura è stretta: l'AI interviene in circa 6 aree su 20, spesso con contesto povero. Nessun
  contributo in ronde, reperibilità, cantieri, qualifiche, mezzi, meteo, privacy, permessi.
- Al 01/12 l'AI non funziona in nessuna azienda (vedi «Problemi operativi»).

## A. Copertura attuale (area → AI oggi → problemi → cosa manca)

| Area | AI oggi | Problemi | Manca |
|---|---|---|---|
| Centrale / lavoratore isolato | `incident_summary` («Sintesi AI» nel dettaglio), `checkin_anomaly`; assistente (check-in scaduti, ultimo allarme); agente `query_incidents`, `query_checkins`, `add_incident_note` | contesto povero (niente lavoratore, dispositivo, posizione, batteria, passo di escalation); orari in UTC; codici grezzi; sintesi non salvabile; «14gg» fisso in UI | smistamento per l'operatore, passaggio di consegne, rapporto post-incidente |
| Reperibilità / escalation | nulla | – | revisione della catena (buchi di copertura, recapiti non verificati, numeri in STOP) |
| Regole di allarme | `sensor_suggest`; agente `create_sensor_rule` con conferma, «uomo a terra» vietato | corretto | revisione dei profili di protezione |
| Dispositivi | solo agente (`suggest_device_model`, `device_readiness`, `onboard_device`) | nessun pulsante nella pagina | «Diagnosi» sul dispositivo |
| IoT | `scenario_analysis`; agente `query_iot_alerts`, `iot_device_telemetry` | i due strumenti non filtrano per sede | spiegazione del singolo allarme IoT |
| Richieste | nulla | – | classificazione e bozza di intervento |
| Interventi | `interventi_assist` («Brief AI»), frase su `suggest-tech`; agente `create_work_order` | bozza senza sede/cliente/tipo; brief senza controllo sede; niente brief nell'app | intervento da testo/email/voce; bozza di rapporto di chiusura |
| Pianificazione | frasi di sostituti/proposte turni | usano la feature `assistant` senza dichiarare l'invio delle email dei tecnici; bloccano la risposta fino a 120 s | spiegazione del piano automatico e del rischio meteo |
| Ronde | nulla | – | anomalie, rapporto di fine turno |
| Ore e spese | `consuntivi_summary`; agente `get_consuntivo`, `add_timesheet_line`, `add_expense` | un consuntivo alla volta | revisione in blocco; ore dettate a voce |
| Cantieri, clienti, listino | nulla | – | giornale dei lavori, testo del SAL |
| Report | report AI nella pagina Agente | il tipo scelto è ignorato: dati solo da allarmi e check-in, rischio di dati inventati | report per ambito |
| Assistente ✦ | 5 intenti per parole chiave | domande su turni/ronde/consuntivi/meteo senza risposta; «allarme» = solo l'ultimo | assistente su tutti gli ambiti in sola lettura |
| Qualifiche, mezzi, prevenzione | nulla | – | scadenze, checklist per attività |
| Permessi, privacy, configurazione, panoramica | nulla | – | «chi può fare cosa», richieste GDPR, prossimi passi, briefing del giorno |
| App operaio | `voice_diary`, agente sul campo | trascrizione senza struttura; nessun brief dell'intervento | nota vocale → proposte (diario, ore, quasi-incidente) |
| Superadmin | connessione, verifica, consumi | la verifica prova solo la chat | salute dell'AI per azienda |

Problemi trasversali: nome del fornitore sempre «youworker.ai» anche con altri fornitori; prompt
sempre in italiano; tetti di token troppo bassi per i modelli che ragionano (risposte vuote
restituite come successo); timeout di 120 s; agente senza memoria e con pochi strumenti;
`query_checkins` invia al fornitore le email dei lavoratori; le suite AI verificano permessi e
collegamenti, non la qualità delle risposte; l'amministratore dell'azienda non vede i consumi.

## B. Proposte

Regola per tutte: l'AI non prende in carico, non chiude, non silenzia, non fa salire di livello un
allarme, non cambia la reperibilità e non sta mai sul percorso di SOS, check-in o escalation.

**P1:** P1-1 smistamento e sintesi arricchita dell'allarme (con «aggiungi come nota»); P1-2 bozza di
rapporto post-incidente (D.Lgs 81/08, sezioni da compilare marcate, firma di chi convalida); P1-3
passaggio di consegne della Centrale e della reperibilità; P1-4 intervento da testo, email o voce
(anagrafiche abbinate dal codice); P1-5 assistente su tutti gli ambiti in sola lettura (strumenti
con gli stessi permessi e sedi della UI); P1-6 fondamenta di qualità (etichette leggibili, fuso
dell'azienda, lingua dell'utente, nome reale del fornitore, risposte vuote/troncate come errore,
token e timeout per classe, feature `dispatch_hint`).

**P2:** ronde; revisione della catena di escalation; diagnosi del dispositivo; spiegazione
dell'allarme IoT; revisione dei consuntivi in blocco; spiegazione di pianificazione e meteo; app
operaio (nota vocale strutturata, brief); report per ambito.

**P3:** «chi può fare cosa»; richieste GDPR (al fornitore solo metadati); cantieri (giornale, SAL);
qualifiche e mezzi; configurazione guidata; salute dell'AI nel superadmin.

## C. Problemi operativi al 01/12

| Azienda | Connessione | Stato |
|---|---|---|
| acme | `http://localhost:9099` (server finto dei test) | spento: residuo di `qa/ai-e2e.sh`, che non ripristina la connessione precedente |
| turni | `http://10.20.10.24:8080/v1`, dichiarato in sede | raggiungibile, fa tool-calling (circa 30 token/s); trascrizione 501 ma risulta «supportata» |
| idealverde | nessuna | – |

`app.ai_features` è vuota per tutte le aziende: i processi con dati personali sono spenti ovunque.

## D. Requisiti trasversali

Degrado senza danni (mai riquadri vuoti né pagine bloccate); tempi massimi (20 s per i suggerimenti
nelle pagine con ripiego, 60 s per i pulsanti, agente con tetto complessivo); salva-vita intoccabile
con test per ogni nuovo strumento; fonti cliccabili e periodo coperto; scritture solo come proposte
confermate; documenti legali come «bozza»; registro attività; ogni feature dichiarata e descritta in
UI con i dati inviati; stessi permessi e sedi della UI; lingua dell'utente, etichette leggibili, fuso
locale; test con fornitore finto locale più casi di riferimento sul contenuto e giro cliccato.

## E. Piano approvato (lotti)

| Lotto | Contenuto |
|---|---|
| 0 · Operativo | connessioni di acme e idealverde sul server interno; ripristino corretto in `qa/ai-e2e.sh`; controllo reale della trascrizione nella verifica |
| 1 · Fondamenta | P1-6; sede negli strumenti IoT e nel brief |
| 2 · Centrale | P1-1 smistamento arricchito; P1-3 passaggio di consegne |
| 3 · Documenti | P1-2 rapporto post-incidente; report per ambito |
| 4 · Strumenti dell'agente | strumenti di lettura per turni, reperibilità, ronde, consuntivi, qualifiche, mezzi, meteo, piano; P1-5 assistente sopra l'agente |
| 5 · Campo | P1-4 intervento da testo/email; nota vocale strutturata e brief nell'app |
| 6 · Sicurezza tecnica | ronde, escalation, diagnosi dispositivo, allarme IoT |
| 7 · Gestione | consuntivi, pianificazione e meteo, poi P3 |

## Decisioni PO del 01/12/2026

- **Server AI per le demo (acme, idealverde):** server interno 10.20.10.24, già dichiarato in sede.
- **Dati possibilmente sanitari (art. 9: uomo a terra, cadute, immobilità):** solo con fornitori
  dichiarati in sede; con un fornitore esterno quei processi sono spenti con il motivo.
- **Accensione dei processi con dati personali:** la decide l'amministratore dell'azienda
  (titolare del trattamento), processo per processo, confermando l'avviso privacy.
- **Piano:** approvato per intero, da realizzare dopo le mappe con il pin e i comandi da telefono.
