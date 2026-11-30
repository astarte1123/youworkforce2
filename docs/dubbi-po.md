# Registro dei dubbi per il PO

Dal 30/11/2026, durante l'audit completo del prodotto (direttiva PO: «trovali fino alla fine e
salvati i dubbi che evaderemo solo al termine, uno a uno, modulo per modulo, funzionalità per
funzionalità»).

Regola: un dubbio è una scelta di **prodotto** che non spetta allo sviluppo. Il lavoro non si ferma.
Si applica il **default più sicuro e reversibile**, si scrive qui, e il PO decide alla fine.

Formato di ogni voce:
- **ID** · modulo · funzionalità
- **Contesto**: cosa succede oggi, con la prova (file, test, schermata).
- **Opzioni**: A / B / (C).
- **Applicato nel frattempo**: quale opzione e in quale commit; come tornare indietro.
- **Impatto**: chi lo nota, rischio per la sicurezza delle persone o la compliance (ACN/NIS2, GDPR).
- **Decisione PO**: vuoto finché non deciso.

## Piattaforma e superadmin

## Accesso, utenti e permessi

## Sicurezza del lavoratore (loneworker, SOS, check-in, immobilità, silenzio)

- **SL-01b** · Profili di protezione · spegnere check-in mancato e immobilità
  - **Contesto**: l'audit ha trovato che un profilo poteva spegnere tutti i salva-vita (corretto). Per
    SOS e uomo a terra non c'è scelta. Per check-in mancato e immobilità il PO potrebbe volere la
    possibilità di spegnerli per certe mansioni.
  - **Opzioni**: A) mai spegnibili; B) spegnibili con conferma, audit e avviso visibile al lavoratore
    nell'app («per te il check-in non è sorvegliato»).
  - **Applicato nel frattempo**: A (lotto A1).
  - **Decisione PO**: A) 30/11/2026 (con GP-02): mai spegnibili.

## Localizzazione GPS e badge

## Escalation e reperibilità

## IoT

## Lavoro sul campo (interventi, ronde, cantieri, turni, consuntivi, mezzi, qualifiche)

## Pianificazione, meteo, analisi

## Assistente AI

## Privacy, audit e compliance (GDPR, ACN)

## Dall'audit del 30/11/2026

Dettagli e prove di ogni voce in [audit-2026-11-30](audit-2026-11-30.md). «Applicato nel frattempo» si compila quando la voce viene lavorata.

### Sicurezza del lavoratore

- **SL-04** · Dispositivi / ingest · Deduplica allarmi per correlazione — Un nuovo SOS o uomo a terra dallo stesso badge finisce nell'incidente ancora aperto (anche già preso in carico) senza nuove notifiche
  - **Contesto**: Esempio: alle 9:00 un SOS viene preso in carico (ack) ma l'incidente resta aperto. Alle 15:00 lo stesso lavoratore preme di nuovo SOS per un pericolo reale. Resta solo una riga nella timeline: nessuna notifica, nessun evento live in Centrale, l'escalation non riparte. Succede lo stesso se la ladder è esaurita.
  - **Opzioni**: A) Ogni nuova pressione dopo la presa in carico apre un nuovo SOS (default più sicuro). B) Si aggiunge all'esistente, ma riattiva l'escalation e il popup in Centrale. In entrambi i casi le pressioni ripetute entro pochi secondi restano unite.
  - **Applicato nel frattempo**: 30/11/2026: per SOS e uomo a terra dai dispositivi una nuova pressione apre un NUOVO allarme (popup in Centrale, escalation) se il precedente è preso in carico o ha la sequenza finita; le pressioni entro `sicurezza.sos_unione_s` (Parametri, predefinito 60 s) restano unite; cronologia «nuova_pressione» sull'allarme precedente; regole dei sensori invariate (IO-21). Test: qa/po-safety-e2e.sh (SL-04).
  - **Decisione PO**: A) 30/11/2026: ogni nuova pressione dopo la presa in carico apre un NUOVO SOS (popup + escalation); le pressioni ripetute entro pochi secondi restano unite.

- **SL-11** · Superadmin / tenant · Tenant sospeso — Con la sospensione del tenant si ferma l'intera catena salva-vita e ai lavoratori non viene detto che non sono più protetti
  - **Contesto**: Una sospensione (anche programmata, applicata dal worker alla scadenza) a turno in corso: SOS dei badge rifiutati, check-in scaduti senza allarme, allarmi già aperti non più notificati. I lavoratori sul campo vedono solo «accesso scaduto». Alla riattivazione partono in blocco allarmi vecchi (check-in scaduti, silenzi).
  - **Opzioni**: A) (default più sicuro) Durante la sospensione restano attivi ingest, watchdog ed escalation dei soli allarmi LIFE_SAFETY; si bloccano console e funzioni commerciali. B) Si ferma tutto, come oggi, ma la sospensione è impossibile con turni o check-in in corso, e prima di applicarla avvisa ogni lavoratore (SMS/app) e l'amministratore che la protezione cessa.
  - **Applicato nel frattempo**: 30/11/2026: con l'azienda sospesa restano attivi ricezione (badge, app, Teltonika) dei soli salva-vita, check-in scaduti, silenzio, immobilità ed escalation con rete di ultima istanza; console bloccata salvo la Centrale (solo salva-vita) per chi gestisce gli allarmi; app con avviso «restano attivi SOS, check-in e controlli»; il superadmin vede prima turni, check-in e allarmi aperti. Test: qa/po-safety-e2e.sh (SL-11/ES-12), qa/tenant-suspension-e2e.sh aggiornata. Revisione D2 (30/11/2026): anche i sensori IoT (HTTP, LoRaWAN, MQTT) restano collegati per i soli salva-vita delle regole sensori (uomo a terra), senza registrare altra telemetria; vedi IO-22. Test: qa/devices-iot-po-e2e.sh, qa/iot-guards-e2e.sh.
  - **Decisione PO**: A) 30/11/2026: durante la sospensione restano attivi ricezione, controlli ed escalation dei soli allarmi salva-vita; si bloccano console e funzioni commerciali.

- **SL-13** · Immobilità · Preavviso «Stai bene?» — Il preavviso di immobilità arriva solo con l'app in primo piano: con lo schermo bloccato la centrale riceve l'allarme senza che il lavoratore abbia potuto rispondere
  - **Contesto**: Il telefono in tasca è il caso tipico: il «Stai bene?» non si vede e l'allarme parte sempre. Più falsi allarmi e meno fiducia nel sistema.
  - **Opzioni**: A) SMS di preavviso anche per l'immobilità (default più sicuro, costo SMS). B) Solo notifica push dell'app (richiede permesso, non funziona su tutti gli iPhone).
  - **Applicato nel frattempo**: 30/11/2026: Web Push standard (VAPID ES256 + RFC 8291 aes128gcm, con ring, senza librerie esterne); chiave VAPID nel DB cifrata; iscrizione dall'app (mig 0186); contenuto solo {k,s}; solo servizi push https noti (anti-SSRF); parametro `sicurezza.push_stai_bene` (predefinito acceso). Test: unità webpush (vettore RFC 8291 App. A, JWT VAPID, SSRF) + qa/po-safety-e2e.sh con finto servizio push locale che decifra. Non provato verso Google/Apple reali.
  - **Decisione PO**: B) 30/11/2026: notifica push dell'app. Eccezione alla regola self-contained approvata: la push passa dai servizi push di Google/Apple/Mozilla, solo testo minimo senza dati personali, attivabile per azienda.

### Escalation e reperibilità

- **ES-06** · escalation · Risposta SMS «CHIUDI» — Un SMS «CHIUDI» chiude un SOS o un uomo a terra senza esito e senza autore: niente evento in tempo reale, niente riga outbox, niente persona registrata
  - **Contesto**: Un salva-vita può risultare «chiuso» senza sapere chi l'ha chiuso, perché e se il lavoratore è stato soccorso. È un buco nella tracciabilità richiesta per i lavoratori isolati (D.Lgs 81/08) e nella revisione post-evento. In Centrale l'allarme non si aggiorna in tempo reale (manca publish_event) e si rischiano doppi interventi o, al contrario, la falsa idea che sia ancora scoperto.
  - **Opzioni**: A) «CHIUDI» via SMS su un salva-vita vale solo come presa in carico; la chiusura richiede l'esito dalla console o dall'app (DEFAULT più sicuro). B) Chiusura via SMS ammessa per tutti gli allarmi, con esito automatico «chiuso via SMS da <persona>». In entrambi i casi vanno registrati autore ed evento in tempo reale.
  - **Applicato nel frattempo**: 30/11/2026: «CHIUDI» via SMS su un salva-vita = presa in carico (la risposta dice «non chiuso»); sugli altri chiude con esito «chiuso via SMS da <persona>»; sempre autore (persona dal numero), riga outbox, publish_event e avviso agli altri; l'SMS d'allarme salva-vita non propone più CHIUDI. Test: qa/po-safety-e2e.sh (ES-06), qa/sms-ack-e2e.sh aggiornata.
  - **Decisione PO**: A) 30/11/2026: «CHIUDI» via SMS su un salva-vita vale solo come presa in carico; la chiusura richiede l'esito da console o app. Autore ed evento in tempo reale sempre registrati.

- **ES-11** · reperibilità · Riabilita recapiti (opt-out) — «Riabilita» di un admin toglie l'opt-out del numero in TUTTI i tenant e annulla lo STOP dato dalla persona
  - **Contesto**: La revoca del consenso data con STOP da una persona viene annullata da un terzo senza nuovo consenso (ePrivacy/GDPR, regole del carrier), e l'effetto si propaga ai dati di altri tenant (righe di users e contact method di un'altra azienda modificate). Un admin può togliere l'opt-out di un numero qualsiasi.
  - **Opzioni**: A) Lo STOP della persona si annulla solo con START o con un OTP verificato dalla persona stessa; l'admin può solo chiedere la riverifica (DEFAULT più sicuro per la compliance). B) L'admin può riabilitare, ma solo nel proprio tenant e con motivazione obbligatoria in audit.
  - **Applicato nel frattempo**: 30/11/2026: «Riabilita» diventa «chiedi riverifica»: email alla persona, nessuna modifica dell'opt-out, solo la riga dell'azienda dell'admin; la persona annulla lo STOP con START o con il codice confermato dall'app («Riattiva i miei avvisi»). Test: qa/po-safety-e2e.sh (ES-11).
  - **Decisione PO**: A) 30/11/2026: lo STOP si annulla solo con START o con OTP verificato dalla persona; l'admin può solo chiedere la riverifica.

- **ES-12** · escalation · Tenant sospeso — La sospensione di un tenant ferma subito anche gli SOS e gli uomo a terra già aperti, senza controllo né avviso al momento della sospensione
  - **Contesto**: Una sospensione amministrativa (es. per un pagamento) che scatta mentre un lavoratore è a terra interrompe catena e rete di ultima istanza e scollega gli operatori: l'allarme resta orfano. La regola SA-5 è stata decisa dal PO, ma il caso degli allarmi salva-vita già in corso non risulta valutato.
  - **Opzioni**: A) Gli allarmi salva-vita aperti prima della sospensione continuano escalation e rete fino alla presa in carico; la sospensione blocca solo i nuovi (DEFAULT più sicuro). B) Sospensione rifiutata finché ci sono salva-vita aperti. C) Comportamento attuale, ma con conferma esplicita che indica quanti salva-vita aperti verranno abbandonati.
  - **Applicato nel frattempo**: 30/11/2026: vedi SL-11: gli allarmi salva-vita aperti prima della sospensione continuano escalation e rete. Test: qa/po-safety-e2e.sh (SL-11/ES-12).
  - **Decisione PO**: A) 30/11/2026 (coerente con SL-11): gli allarmi salva-vita continuano escalation e rete anche con azienda sospesa.

- **ES-13** · escalation · Opt-out da tastiera durante la chiamata — Il tasto 9 disattiva per sempre, senza conferma, SMS e chiamate di quel numero per tutti i tenant
  - **Contesto**: Il reperibile che durante un allarme preme 9 per sbaglio (o un risponditore automatico) non riceverà più nessun SMS né chiamata salva-vita; il gruppo sembra coperto ma non lo è (vedi ES-01).
  - **Opzioni**: A) Opt-out vocale con doppia conferma, valido solo per le chiamate, con avviso immediato all'admin (DEFAULT più sicuro). B) Togliere l'opt-out dalla chiamata d'allarme e lasciarlo solo via SMS STOP (obbligo del carrier).
  - **Applicato nel frattempo**: 30/11/2026: tasto 9 con seconda conferma (step=conferma9), vale solo per le chiamate (tabella contact_optout_voice, gli SMS restano), avviso immediato agli amministratori (email, SMS se verificato, registro attività, evento live). Test: qa/po-safety-e2e.sh (ES-13), qa/escalation-delivery-guards-e2e.sh aggiornata.
  - **Decisione PO**: A) 30/11/2026: opt-out vocale con doppia conferma, solo per le chiamate, con avviso immediato all'amministratore.

### GPS, badge e dispositivi

- **GP-02** · Device Onboarding Kit · Profilo di protezione creato all'onboarding — Censire un secondo dispositivo più semplice spegne uomo a terra e immobilità per TUTTI i dispositivi del lavoratore
  - **Contesto**: Un lavoratore ha un GH-5200 (caduta e immobilità attive). L'admin gli censisce anche uno smartphone OsmAnd o un GT03 con «crea profilo». Il lavoratore viene spostato in un profilo con man_down=false e immobilita=false. Da quel momento ogni caduta rilevata dal GH-5200 viene soppressa: niente incidente e niente escalation, resta solo una riga di audit. La conseguenza non è visibile in UI.
  - **Opzioni**: A) Un profilo di protezione non può mai sopprimere i salva-vita (sos, man_down, immobilita, mancato_checkin, perdita_contatto): può solo aggiungere trigger. È il default più sicuro. B) Si possono sopprimere, ma solo con un'azione esplicita dell'admin, avviso in UI e conferma; mai in automatico dal DOK.
  - **Applicato nel frattempo**: A (lotto A1, mig 0178): nessun profilo spegne sos, man_down, immobilita, mancato_checkin. Per tornare a B: togliere chiavi da `api::PROFILE_LOCKED_TRIGGERS` e aggiungere conferma/avviso in UI.
  - **Decisione PO**: A) 30/11/2026: confermato quanto applicato: nessun profilo spegne i salva-vita.

- **GP-18** · Edge Teltonika TCP · Mappa IO → allarme predefinita — Mappa IO predefinita: DIN1 è sempre SOS, mentre crash (247) e allarme generico (236) non sono critici
  - **Contesto**: Sui tracker veicolari FMB, DIN1 è spesso cablato al quadro: ogni accensione del mezzo diventa un SOS salva-vita con priorità alta ed escalation, e gli allarmi veri vengono ignorati per abitudine. Al contrario un incidente stradale (crash 247) di un lavoratore che guida da solo, o l'allarme 236 di un personale senza modello, non apre nessun incidente.
  - **Opzioni**: A) Il default dipende dalla categoria: personale → 1/236=sos, 242=man_down; veicolo → 1=nessun allarme, 247=man_down o «incidente stradale» critico; senza modello si avvisa in readiness. È il default più sicuro. B) Si lascia il default attuale e si obbliga a scegliere il modello (vedi GP-03), documentando che DIN1=SOS.
  - **Applicato nel frattempo**: 30/11/2026: default invariato (DIN1 = SOS) e modello obbligatorio (GP-03). Documentato nel manuale (sezione Teltonika «Ingresso 1 (DIN1) = SOS») e in docs/dispositivi-gps.md; la readiness espone `din1_default_sos` e la scheda del dispositivo avvisa (in rosso per i veicoli: «chiedi la mappa degli ingressi»); la guida di collegamento Teltonika lo ripete. Test: qa/devices-iot-po-e2e.sh (GP-18).
  - **Decisione PO**: B) 30/11/2026: resta ingresso 1 = SOS; modello obbligatorio (già applicato con GP-03); comportamento documentato.

- **GP-19** · Ingest JSON HTTP · Policy eventi (deviceInactive, unaccompaniedMotion) — «Dispositivo inattivo» viene trattato come critico ma non salva-vita: può scendere a priorità bassa e viene sospeso dalla manutenzione
  - **Contesto**: Due segnali che per un lavoratore isolato significano la stessa cosa («il dispositivo non trasmette più») hanno tutele diverse. Quello che arriva dal gateway HTTP come deviceInactive può essere messo a priorità bassa o silenziato durante una manutenzione.
  - **Opzioni**: A) Per i dispositivi di categoria personale/smartphone deviceInactive diventa perdita_contatto (salva-vita, pavimento di priorità, mai sospeso). È il default più sicuro. B) Resta un evento critico configurabile, ma nella pagina Trigger va spiegato che non ha le tutele dei salva-vita.
  - **Applicato nel frattempo**: 30/11/2026: `deviceInactive` da /api/ingress/gps per un dispositivo di categoria personale o smartphone diventa `perdita_contatto` (salva-vita: priorità mai sotto «media», mai sospeso dalla manutenzione), anche se la policy eventi dice «ignora»; veicoli e attrezzature restano sull'evento configurabile. Nota nella pagina Collegamento dispositivi → Come trattare gli eventi. Test: unità api::po_d2_tests + qa/devices-iot-po-e2e.sh (GP-19).
  - **Decisione PO**: A) 30/11/2026: per dispositivi personali/smartphone deviceInactive diventa perdita_contatto (salva-vita).

- **GP-20** · Collegamento dispositivi · Credenziali e canali in chiaro — Il token di ingest viaggia in chiaro: in query string (OsmAnd/URL generati) e come username MQTT sulla porta 1883 aperta di default
  - **Contesto**: I token finiscono nei log di accesso di proxy e bilanciatori, nella cronologia dei dispositivi e, su MQTT 1883, in rete in chiaro. Chi li intercetta può iniettare posizioni o allarmi falsi per quel device. Le misure ACN chiedono la cifratura in transito e niente segreti negli URL dove il protocollo lo permette.
  - **Opzioni**: A) In produzione il chiaro MQTT è spento di default e le guide usano l'header quando possibile; il token in query resta solo per OsmAnd, con avviso. È il default più sicuro. B) Comportamento attuale, documentato come rischio accettato per la compatibilità con i tracker.
  - **Applicato nel frattempo**: 30/11/2026: porta MQTT in chiaro spenta di base; si accende solo col parametro della piattaforma `mqtt.chiaro_attivo` (Parametri → Broker MQTT dei sensori) o, se non salvato, con `YW_MQTT_PLAIN=on` (CI e docker-compose di sviluppo); si apre/chiude a caldo e i collegamenti in chiaro vengono chiusi quando si spegne. L'installazione di sviluppo locale ha il parametro a 1. Guida del kit: indirizzo JSON senza token + intestazione X-Ingest-Token (pulsante «copia intestazione»); token nell'indirizzo solo per OsmAnd, con avviso. Test: qa/devices-iot-po-e2e.sh (GP-20). Revisione 30/11/2026: anche il lanciatore `scripts/dev-run.sh` esporta `YW_MQTT_PLAIN=on` (un database di sviluppo nuovo apre la 1883 senza passi a mano; un valore salvato in Parametri vince); tabella API di docs/iot-nativo.md con l'intestazione anche per il webhook LoRaWAN; qa/ai-guards-e2e.sh allineata (indirizzo del kit senza token, intestazione X-Ingest-Token).
  - **Decisione PO**: A) 30/11/2026: in produzione MQTT in chiaro spento di base; guide con intestazione; token in query solo per OsmAnd, con avviso.

### IoT

- **IO-22** · IoT · Regole sensori con evento «uomo a terra» — Un uomo a terra da regola sensori diventa un alert IoT di gravità «Attenzione»; senza Lone Worker non c'è escalation
  - **Contesto**: Caduta di una persona rilevata da un wearable o da un sensore IoT: nella vista Alert IoT compare come «Attenzione» (arancione), sotto un frigo caldo («Critico»). In un tenant senza Lone Worker (o con Lone Worker disattivato) nessuno viene chiamato: l'allarme salva-vita resta in una lista che nessuno è obbligato a guardare.
  - **Opzioni**: A (più sicura, default consigliato): una regola con evento salva-vita (man_down) apre SEMPRE l'incidente con escalation, anche senza Lone Worker; se non c'è nessuna catena configurata, la regola si rifiuta in creazione con un messaggio chiaro. B: l'evento «Uomo a terra» non è selezionabile nelle regole sensori se Lone Worker non è attivo (validazione server + UI), e l'alert IoT resta critico.
  - **Applicato nel frattempo**: 30/11/2026: l'uomo a terra da regola sensori apre SEMPRE l'allarme con escalation, anche senza Lone Worker, e il suo alert IoT è «Critico» (ogni etype salva-vita/critico = critical). Regola rifiutata in creazione/modifica (400, messaggio chiaro) se l'azienda non ha un gruppo di escalation predefinito né l'instradamento di man_down; blueprint e scenari saltano la regola e lo dicono (`rules_skipped`, pannello del superadmin). Test: qa/devices-iot-po-e2e.sh (IO-22). Revisione 30/11/2026: (1) con l'azienda sospesa (SL-11) la telemetria dei sensori (HTTP, LoRaWAN, MQTT) non è più rifiutata: non si registra nulla, ma una regola salva-vita apre l'allarme con escalation (comandi e pull restano bloccati); (2) i «dati demo» di uno scenario non aprono l'uomo a terra senza Lone Worker (solo l'alert IoT critico): i reperibili veri non vengono chiamati da un dispositivo demo. Test: qa/devices-iot-po-e2e.sh (SL-11 + IO-22, IO-22 dati demo), qa/iot-guards-e2e.sh (SL-11).
  - **Decisione PO**: A) 30/11/2026: una regola con evento salva-vita apre SEMPRE l'incidente con escalation, anche senza Lone Worker; senza catena configurata la regola è rifiutata in creazione.

- **IO-39** · IoT · Ciclo di vita degli alert di soglia — Un alert di soglia non si chiude mai da solo: un nuovo superamento dopo il rientro non avvisa nessuno
  - **Contesto**: Gas oltre soglia alle 8, preso in carico, rientrato alle 9; nuovo superamento alle 15: solo il contatore sale, senza notifica live. Se l'operatore non chiude a mano gli alert, i nuovi episodi passano inosservati.
  - **Opzioni**: A (più sicura, default consigliato): quando la regola non scatta più per N campioni l'alert passa a «rientrato» (chiuso dal sistema, con evento in timeline); un nuovo superamento apre un alert nuovo con notifica. B: si mantiene l'alert unico, ma un superamento dopo un rientro (o dopo X minuti) lo riporta ad «aperto» con nuova notifica; X va in Parametri.
  - **Applicato nel frattempo**: 30/11/2026: dopo `iot.rientro_campioni` misure di fila nella norma (Parametri → Sensori IoT, predefinito 3, 0 = mai) l'alert di soglia passa a «rientrato» (chiuso dal sistema, voce in cronologia, evento live); una misura fuori soglia azzera il conteggio; il superamento successivo apre un alert nuovo con notifica live. Cronologia per alert (mig 0187, `iot_alert_events`) visibile in Alert IoT. Test: qa/devices-iot-po-e2e.sh (IO-39). Revisione 30/11/2026: contano solo i campioni più recenti (misure arretrate di un gateway non fanno rientrare l'alert); l'anonimizzazione GDPR toglie l'email della persona da cronologia e alert IoT (ack_by/closed_by). Test: qa/devices-iot-po-e2e.sh (IO-39 arretrate, GDPR).
  - **Decisione PO**: A) 30/11/2026: dopo N campioni nella norma l'alert passa a «rientrato»; un nuovo superamento apre un alert nuovo con notifica.

- **IO-40** · IoT · Scenari IoT applicati a un tenant — Le regole degli scenari valgono per tutti i dispositivi del tenant (anche quelli reali) e si duplicano dopo IO-9
  - **Contesto**: Il superadmin applica uno scenario (anche come demo) a un'azienda reale: «temperature >= 30 critico» di smart_farming e «temperature >= 8 critico» di smart_retail valgono per ogni sensore reale dell'azienda, con alert e, insieme a Lone Worker, incidenti ed escalation. Le regole doppie compaiono due volte in UI.
  - **Opzioni**: A (più sicura, default consigliato): le regole di uno scenario valgono solo per i dispositivi dello scenario (demo + reali collegati con device_scenario_set). B: restano di tenant come oggi, ma all'applicazione il superadmin vede l'elenco dei dispositivi reali che ne saranno colpiti e conferma esplicitamente.
  - **Applicato nel frattempo**: 30/11/2026: prima di applicare uno scenario (singolo o «Attiva tutti») il superadmin vede l'elenco dei sensori reali coinvolti (anteprima `…/scenarios/:code/impact`) e preme «Conferma e attiva»; il server risponde 409 senza `confirm_real` se ci sono dispositivi reali. Test: qa/devices-iot-po-e2e.sh (IO-40); qa/scenarios-e2e.sh aggiornata (conferma esplicita su acme). Revisione 30/11/2026: l'anteprima elenca anche i dispositivi che portano una misura dello scenario negli eventi `/api/ingest` degli ultimi 30 giorni (badge, app). Test: qa/devices-iot-po-e2e.sh (IO-40 eventi).
  - **Decisione PO**: B) 30/11/2026: le regole restano di azienda, ma all'applicazione il superadmin vede i sensori reali coinvolti e conferma.

- **IO-27b** · IoT / Assistente AI · Analisi AI dei cruscotti degli scenari — accesa o spenta di base?
  - **Contesto**: la correzione IO-27 fa passare l'analisi AI dello scenario dall'interruttore AI dell'azienda (nuova funzione «Analisi dei cruscotti IoT», `scenario_analysis`) e chiede il permesso `iot.manage` o `config.view`. I dati inviati al provider sono valori dei sensori, posizioni dei dispositivi e allarmi dello scenario; in scenari come health_care riguardano persone (battito, cadute). Prova: `qa/iot-guards-e2e.sh` (funzione presente e spenta).
  - **Opzioni**: A (più sicura): funzione «su dati personali», spenta finché l'amministratore non la accende confermando l'avviso privacy. B: come «Suggerimento regole sensori», accesa con la connessione AI e spegnibile dall'amministratore. C: B per gli scenari industriali, A per quelli che riguardano persone (health_care, smart_office…), con pseudonimizzazione dei dati inviati.
  - **Applicato nel frattempo**: A (lotto IO medi/bassi, `core/src/ai.rs` `AI_PERSONAL_FEATURES`). Per tornare a B: togliere `scenario_analysis` da `AI_PERSONAL_FEATURES`.
  - **Impatto**: con A le aziende che usavano l'analisi la ritrovano spenta finché l'amministratore non la riaccende (Impostazioni AI). Nessun rischio per la sicurezza delle persone; riduce il rischio GDPR (art. 9).
  - **Decisione PO**: A) 30/11/2026: confermato: spenta di base.

- **IO-35b** · IoT · Sensore silenzioso senza soglia propria: avvisare di base?
  - **Contesto**: prima il Monitoraggio IoT mostrava «Offline» dopo 1 ora un sensore senza soglia di silenzio, ma il watchdog non avvisava mai. Ora entrambi usano il parametro dell'azienda «Sensore silenzioso» (`iot.silenzio_predefinito_min`). Sul DB nessuno dei 134 sensori IoT esistenti ha una soglia propria: con il predefinito 60 minuti, alla messa in produzione i sensori già muti da più di un'ora aprono un alert «offline» (non un allarme in Centrale, nessuna escalation).
  - **Opzioni**: A (più sicura): predefinito 60 minuti, avviso per tutti i sensori IoT (anche mai collegati). B: predefinito 0 (nessun avviso finché l'azienda non lo imposta), con il Monitoraggio che mostra «nessun controllo di silenzio impostato».
  - **Applicato nel frattempo**: A (lotto IO medi/bassi, `core/src/settings.rs`). Per tornare a B: `default_int: 0` del parametro.
  - **Impatto**: con A un'ondata iniziale di alert IoT nelle aziende con sensori dimostrativi o dismessi ma non eliminati; con B un sensore di gas staccato per errore resta silenzioso senza avviso.
  - **Decisione PO**: A) 30/11/2026: confermato: 60 minuti di base.

- **IO-33b** · IoT · Comando non confermato: riconsegnarlo?
  - **Contesto**: con IO-33 un comando ritirato col pull HTTP è «Inviato, non confermato» finché il dispositivo non lo conferma (`POST /api/ingress/ack`). Se la risposta del pull va persa, il comando non viene riconsegnato da solo.
  - **Opzioni**: A (applicata): nessuna riconsegna automatica; la console mostra «non confermato» e l'operatore verifica sul posto prima di ripeterlo (evita doppie esecuzioni di comandi non ripetibili, es. «apri/chiudi»). B: riconsegna al pull successivo dei comandi non confermati entro la scadenza, solo per i dispositivi che dichiarano di confermare (consegna «almeno una volta»).
  - **Applicato nel frattempo**: A.
  - **Impatto**: con A un comando perso resta da ripetere a mano; con B un dispositivo che non conferma potrebbe eseguire due volte.
  - **Decisione PO**: A) 30/11/2026: confermato: nessuna riconsegna automatica.

### Lavoro sul campo

- **CA-17** · Ronde / Manutenzioni · Parametri cablati — La finestra di 6 ore per le ronde mancate e l'ora 09:00 delle manutenzioni generate sono cablate nel codice
  - **Contesto**: Se il core o il worker resta fermo più di 6 ore (notte, aggiornamento, disco esterno scollegato), le ronde saltate in quel periodo non generano mai «Ronda mancata». Le manutenzioni nascono tutte alle 9:00 anche dove il servizio inizia alle 7. Nessuno dei due si cambia da UI.
  - **Opzioni**: Finestra di recupero delle ronde mancate dopo un fermo. A) Resta 6 ore fisse: niente raffica di allarmi vecchi dopo un fermo, ma le ronde saltate durante un fermo lungo restano senza allarme. B) Parametro del tenant, con al riavvio UN solo incidente riepilogativo «N ronde non verificate durante il fermo del sistema». Default più sicuro: B, perché nessuna ronda saltata resta silenziosa. Ora delle manutenzioni: A) 09:00 fissa, B) ora per piano con default dai Parametri. Default consigliato: B.
  - **Applicato nel frattempo**: 30/11/2026: B. Parametro dell'azienda «ronde.mancata_recupero_ore» (1–48, predefinito 6) usato dal controllo delle ronde mancate; il controllo segna l'ultimo giro per azienda (mig 0188, `patrol_watchdog_state`) e, se il sistema è rimasto fermo più della finestra, apre UN solo incidente `ronde_non_verificate` «N ronde non verificate durante il fermo del sistema» per sede (revisione D3: uno per sede, con la sede dell'incidente, così visibilità ed escalation sono quelle della sede e chi vede solo alcune sedi non riceve percorsi e orari delle altre; elenco percorsi e orari, al più 14 giorni indietro, idempotente su azienda + sede + inizio del fermo; aperto solo se tutti i percorsi sono stati letti, altrimenti si ripete al giro dopo; allarmi già aperti letti con una query per pianificazione invece di una per orario), mentre le scadenze dentro la finestra aprono la loro «Ronda mancata»; sospensioni dell'azienda o modulo spento non contano come fermo. Manutenzioni: ora per piano (`maintenance_plans.start_time`, campo «Ora dell'appuntamento» nel piano) con predefinito «interventi.manutenzione_ora» (0–23, predefinito 9). Il cruscotto vigilanza mostra ancora il turno di ieri per 6 ore dopo la fine (visualizzazione, non recupero). Test: qa/field-po-e2e.sh (CA-17).
  - **Decisione PO**: B) 30/11/2026: finestra di recupero in Parametri con un solo incidente riepilogativo dopo un fermo; ora delle manutenzioni per piano con predefinito in Parametri.

- **CA-04b** · Cantieri · Allegati di una commessa chiusa — Gli allegati di una commessa (anche fatture e SAL) restano cancellabili dal pianificatore o da chi li ha caricati anche a commessa chiusa
  - **Contesto**: Per gli interventi completati/annullati la cancellazione ora è bloccata (CA-04). Le commesse invece si riaprono cambiando lo stato e non hanno un concetto di «documento chiuso»; bloccare la cancellazione richiede di decidere quali stati sono definitivi. Nel frattempo ogni cancellazione è tracciata nel registro attività con commessa, tipo e nome del file.
  - **Opzioni**: A) Commessa «chiusa» = allegati non cancellabili (si possono solo aggiungere note), riapertura solo da chi pianifica con motivo nel registro (più sicuro, default consigliato). B) Comportamento attuale con la sola traccia nel registro attività.
  - **Applicato nel frattempo**: 30/11/2026: A. Stato definitivo = «chiuso» (gli altri: pianificato, in corso, sospeso; stati sconosciuti ora rifiutati). Commessa chiusa: cancellazione degli allegati 409 (anche fatture e SAL, controllo ripetuto nella stessa istruzione DELETE), delle note del giornale e delle fatture 409 (una fattura sbagliata si annulla), commessa non eliminabile (409). Revisione D3 (decisione A alla lettera, «si possono solo aggiungere note»): a commessa chiusa si aggiungono solo note del giornale, anche con un file allegato alla nota (`entity_kind=diario`); documenti della commessa, lavorazioni (nuove, modificate, eliminate), SAL, costi (nuovi o eliminati) e fatture nuove → 409 (le fatture emesse si segnano ancora pagate o annullate); l'eliminazione di un costo è nel registro (`commessa_costo_delete`); stato sconosciuto rifiutato anche alla creazione e vincolo nel DB (`commesse_status_known`, mig 0189). Riapertura (stato da «chiuso» a un altro) solo con il permesso Pianificare e con il motivo (≥ 5 caratteri), nel registro attività come `commessa_riaperta` (chi, da, a, motivo); stesso vincolo dal gestionale (`reopen_reason` su PUT /api/integration/commesse/{ref}). In console il motivo si chiede con una finestra al cambio di stato, i pulsanti di aggiunta ed eliminazione (allegati, lavorazioni, SAL, costi, fatture) spariscono, il caricamento diventa «Allega al giornale» e un avviso spiega perché. Test: qa/field-po-e2e.sh (CA-04b).
  - **Decisione PO**: A) 30/11/2026: commessa chiusa = allegati non cancellabili; riapertura solo da chi pianifica con motivo nel registro.

### Pianificazione, meteo, analisi, integrazioni

- **PL-17** · meteo / sicurezza · Limiti meteo e sicurezza delle persone — SCELTA PO: il meteo è solo avviso e il temporale non viene mai valutato
  - **Contesto**: Lavori in quota, potature con piattaforma o motosega con temporale previsto, vento forte o caldo estremo (D.Lgs 81/08, rischio fulminazione e stress termico) vengono pianificati e applicati con il solo avviso. Un temporale con poca pioggia non produce nemmeno l'avviso.
  - **Opzioni**: A) Lasciare tutto come avviso (oggi). B) Per tipo di attività: limiti meteo marcati «di sicurezza» (temporale, vento oltre soglia per lavori in quota, temperatura oltre soglia) come vincolo duro, forzabile solo con nota nell'audit. Default più sicuro: B, con temporale sempre valutato.
  - **Applicato nel frattempo**: 30/11/2026: B. Tipo di attività: casella «Limiti meteo di sicurezza» con vento e caldo di sicurezza propri (mig 0188; vuoti = Parametri «meteo.sicurezza_vento_kmh» 45 km/h e «meteo.sicurezza_caldo_c» 35 °C). Temporale sempre valutato (condizione MET Norway *thunder* già salvata come «temporale», o testo della chiave di integrazione), anche con poca pioggia: avviso per ogni tipo con limiti, vincolo duro (`weather_thunder`, `weather_safety_wind`, `weather_safety_heat`) per i tipi di sicurezza. Vincolo duro in controllo, creazione, modifica, assegnazione (persona e squadra), gestionale, motore di base (mai nelle fasce vietate, anche con politica «ignora»; motivo «Limiti meteo di sicurezza…» se nessun orario va bene), proposta esterna e applicazione; contratto dei motori esterni con `weather_safety` e `weather_safety_blocked`. Si forza solo con il motivo (≥ 10 caratteri: `x-force-note` o `force_note`, finestra in console) registrato come `meteo_sicurezza_forzato` con i limiti superati. Revisione D3: la forzatura si registra solo dopo il salvataggio riuscito e con l'id dell'intervento (anche alla creazione e dal gestionale); una modifica che non tocca la pianificazione (orario, persona, squadra, sede, tipo di attività: es. titolo, istruzioni, priorità, aggiornamento del gestionale di un intervento in corso) riceve il limite come avviso, non 409. Test: qa/field-po-e2e.sh (PL-17), unità weather::safety_limits_and_thunder, constraints::soften_safety_only_weather.
  - **Decisione PO**: B) 30/11/2026: limiti meteo «di sicurezza» per tipo di attività come vincolo duro, temporale sempre valutato, forzabile solo con nota nel registro.

- **PL-18** · integrazioni · Chiavi di integrazione: durata — SCELTA PO: chiavi senza scadenza («0 = mai») e senza limitazione di origine
  - **Contesto**: Credenziali tecniche perpetue con permessi di scrittura (plan, users.manage, approve) sono contrarie alle buone pratiche ACN/NIS2 (rotazione delle credenziali). Una chiave trapelata resta valida finché qualcuno non la revoca a mano.
  - **Opzioni**: A) Ammettere «mai» (oggi). B) Scadenza obbligatoria con massimo configurabile in Parametri (default 365) e promemoria di rotazione; IP ammessi facoltativi. Default più sicuro: B.
  - **Applicato nel frattempo**: 30/11/2026: B. Scadenza obbligatoria (1 … «integrazione.chiave_durata_max_giorni», predefinito 365) e vincolo nel DB `api_keys_expiry_required`; la migrazione 0188 dà alle chiavi attive senza scadenza now() + massimo dell'azienda, con `api_key_expiry_set` nel registro. Promemoria di rotazione «integrazione.chiave_promemoria_giorni» (predefinito 30): stato «da rinnovare», riquadro nella pagina Integrazioni, voce tra le cose da fare dell'amministratore, `api_key_rotation_reminder` nel registro (una volta per chiave, worker ~1 min). IP ammessi facoltativi per chiave (IPv4/IPv6/CIDR, max 20, modificabili dopo), controllati a ogni chiamata sull'IP risolto dal core (proxy fidati compresi): rifiuto 401 + `api_key_ip_denied` (al più ogni 10 minuti per chiave). Test: qa/field-po-e2e.sh (PL-18), unità integrations::allowed_ips_match.
  - **Decisione PO**: B) 30/11/2026: scadenza obbligatoria con massimo in Parametri (predefinito 365), promemoria di rotazione, IP ammessi facoltativi.

- **PL-08 (seguito)** · integrazioni · PUT /api/integration/orders/{ref} su un intervento in corso — Il gestionale può mai riassegnare o spostare un lavoro già iniziato?
  - **Contesto**: Corretto PL-08 con il default più sicuro: su un intervento «in corso» il gestionale cambia solo titolo, istruzioni, priorità, quantità e lavoro extra; assegnatario, squadra, sede e orari → 409 con il motivo (anche con `x-force`). Un caso reale potrebbe essere l'ufficio che, dal gestionale, passa d'urgenza il lavoro a un collega perché l'operaio si è fatto male o è stato richiamato.
  - **Opzioni**: A) Come ora: dal gestionale mai; il cambio si fa in console (annulla/ripianifica), dove il pianificatore vede lo stato dell'operaio. B) Ammesso con `x-force` e motivo obbligatorio registrato nell'audit, con avviso all'operaio sull'app.
  - **Applicato nel frattempo**: A (nessuna modifica di assegnatario, sede, orari su «in corso» dal gestionale).
  - **Decisione PO**: A) 30/11/2026: confermato: dal gestionale mai; il cambio si fa in console.

### Piattaforma, accesso e compliance ACN

- **AC-21** · core/api (accesso tenant) · Secondo fattore per gli amministratori dei tenant — Gli amministratori dei tenant (e chi ha permessi *.manage) entrano con la sola password: l'MFA c'è solo per i superadmin
  - **Contesto**: ACN (qualificazione SaaS per la PA) e NIS2 art. 21.2.j richiedono l'autenticazione a più fattori per gli accessi privilegiati. Un tenant_admin con password rubata può anonimizzare dati, cambiare l'escalation degli allarmi salva-vita e chiudere allarmi.
  - **Opzioni**: A) TOTP nativo obbligatorio per gli amministratori (default sicuro); B) MFA delegata ad Autentika e password vietata agli admin quando Autentika è attivo; C) MFA facoltativa scelta dall'azienda in Parametri (sconsigliata per ACN).
  - **Applicato nel frattempo**: B (lotto D4, mig 0190): con Autentika attivo per l'azienda chi amministra (tenant_admin, `admin` o un `*.manage`) non amministra con la password: la sessione da password vale solo per la gestione degli allarmi salva-vita (Centrale, app di sicurezza; permessi ridotti a incidents.view/handle, il resto 403 «entra con Autentika»), chi amministra senza gestire allarmi è rifiutato; con «Login con Autentika» (`sessions.login_method`) amministra. Vie d'emergenza: impersonazione del superadmin e Autentika spento dal superadmin (effetto immediato). Requisito PA documentato in docs/autentika-integrazione.md e nel manuale. Prova: `qa/access-compliance-e2e.sh` (sezione AC-21), verifica cliccata.
  - **Decisione PO**: B) 30/11/2026: nessuna MFA nativa per le aziende: MFA tramite Autentika (IdP); quando Autentika è attivo la password è vietata agli amministratori. Da documentare come requisito per la PA.

- **AC-22** · core/api (rate limit) · Blocco dei tentativi sull'utenza — Chiunque, da qualunque indirizzo, può bloccare il login di un lavoratore (20 tentativi sbagliati sulla sua email): il lavoratore uscito dall'app non riesce a rientrare per fare un SOS
  - **Contesto**: Con le email aziendali, facili da indovinare, un malintenzionato tiene bloccati in continuo gli accessi dei lavoratori. Mitigazione: la sessione dell'app dura fino a 30 giorni, quindi il problema riguarda chi è stato scollegato (cambio password, nuovo telefono, reinstallazione).
  - **Opzioni**: A) La password giusta passa sempre il blocco per utenza, che rallenta solo i tentativi sbagliati (default più sicuro per le persone); B) blocco rigido con sblocco manuale da parte dell'admin e notifica.
  - **Applicato nel frattempo**: A (lotto D4): il blocco per utenza (da qualsiasi indirizzo) ferma solo le password sbagliate (429 `scope: account`, risposta rallentata di 2 s) e non si azzera con un accesso riuscito; la password giusta entra sempre (annotato nel registro). Il blocco per indirizzo resta com'era (429 `scope: ip`). Messaggi chiari in console e app. Prova: `qa/access-compliance-e2e.sh` (21 tentativi da 21 indirizzi, poi login e SOS), verifica cliccata.
  - **Decisione PO**: A) 30/11/2026: la password giusta passa sempre il blocco per utenza, che rallenta solo i tentativi sbagliati.

- **AC-23** · core/privacy + superadmin · Conservazione dei dati dopo l'eliminazione di un tenant — Eliminando un tenant le sue righe nel registro attività restano per sempre (8476 righe orfane con email di persone) e la pulizia per conservazione non le raggiunge mai
  - **Contesto**: Dati personali (email come attore e nei dettagli) di un cliente cessato conservati senza limite e senza base giuridica dichiarata. In più il commento nel codice dice il falso.
  - **Opzioni**: A) Conservare per un periodo da Parametri piattaforma, poi cancellare (default più sicuro per il GDPR); B) pseudonimizzare subito e conservare a tempo indeterminato come registro del fornitore.
  - **Applicato nel frattempo**: A (lotto D4, mig 0190): parametro della piattaforma «Conservazione del registro attività di un'azienda eliminata» (`privacy.registro_azienda_eliminata_giorni`, 30–3650, predefinito 365); `delete_tenant` segna la data (`audit_chain.tenant_deleted_at`), la conservazione automatica cancella poi tutto il registro dell'azienda (resta solo l'impronta finale della catena); aziende già eliminate datate dall'evento `delete_tenant` o dall'ultima riga; commento falso corretto; pulsante superadmin «Applica ora». Prova: `qa/access-compliance-e2e.sh` (sezione AC-23).
  - **Decisione PO**: A) 30/11/2026: righe del registro di un'azienda eliminata conservate per un periodo dai Parametri della piattaforma, poi cancellate.

- **AC-06 (seguito)** · core/privacy · Integrità dimostrabile del registro attività — Il registro ora è in sola aggiunta (trigger + permessi), ma non c'è ancora una prova crittografica d'integrità (catena di hash o export firmato)
  - **Contesto**: Una catena di hash riga per riga si rompe per costruzione quando l'anonimizzazione GDPR riscrive email e telefoni nelle righe passate: i due obblighi (integrità dei log ACN/NIS2 e diritto all'oblio) vanno conciliati con una scelta di prodotto. Il proprietario del database può comunque disattivare il trigger.
  - **Opzioni**: A) Catena di hash calcolata su attore/dettaglio pseudonimizzati fin dall'inizio (impronta dell'email al posto dell'email), così l'anonimizzazione non tocca le righe; B) export periodico firmato verso un archivio WORM esterno (S3 Object Lock o simile), conservato N giorni; C) solo sola aggiunta (stato attuale).
  - **Applicato nel frattempo**: C) trigger append-only (anonimizzazione e conservazione sono le sole eccezioni dichiarate), REVOKE UPDATE/DELETE al ruolo applicativo, sostituzione esatta dei valori (mig 0184). Poi A (lotto D4, mig 0190): catena di impronte per azienda (e per la piattaforma) calcolata dal trigger d'inserimento su autore e dettaglio pseudonimizzati (email e telefoni → impronta con chiave in `app.audit_chain_key`), così l'anonimizzazione non la rompe; in manutenzione le colonne della catena non si cambiano; la conservazione taglia solo l'inizio della catena e ne registra l'ancora. Righe esistenti incatenate dalla migrazione (genesi fissa per catena, `backfill_at`: la prova vale da allora). Verifica: `GET /api/superadmin/audit-chain/verify` + Sistema → Integrità del registro attività; in QA `qa/audit-chain-check.sh` (ultimo passo di run-all). Prova: `qa/access-compliance-e2e.sh` (sezione AC-06: anonimizzazione ok, autore cambiato e riga tolta segnalati).
  - **Decisione PO**: A) 30/11/2026: catena di hash su attore e dettagli pseudonimizzati fin dall'inizio.

- **AC-13 (seguito)** · core/users · Disattivazione accesso e instradamento allarmi — Disattivando l'accesso di una persona, la si toglie anche da escalation, gruppi di allarme e reperibilità future?
  - **Contesto**: Chi lascia l'azienda non dovrebbe più ricevere allarmi (privacy, e l'escalation perde tempo su chi non risponde). Ma togliere in automatico una persona può lasciare un gruppo o un turno senza nessuno: un allarme salva-vita non deve mai restare senza destinatari.
  - **Opzioni**: A) Rimozione automatica (come l'anonimizzazione) con avviso se un gruppo/turno resta vuoto; B) nessuna rimozione automatica: l'amministratore vede dove la persona compare e riassegna (più prudente per la catena di sicurezza).
  - **Applicato nel frattempo**: B) la risposta e la console elencano dove la persona compare ancora (gruppi di allarme, assegnazioni e passi di escalation, profili di protezione, turni di reperibilità futuri) e chiedono di riassegnare.
  - **Decisione PO**: B) 30/11/2026: confermato: nessuna rimozione automatica, l'admin riassegna.

- **AC-09 (seguito)** · core/api · Esenzione MFA superadmin in sviluppo — L'audit chiede l'esenzione dall'MFA solo con TEST_CLOCK=1; l'ambiente locale (decisione utente 26/11) gira senza TEST_CLOCK e senza MFA
  - **Contesto**: Legare l'esenzione a TEST_CLOCK obbligherebbe l'ambiente locale di prova con orologio reale (GH-5200) ad attivare l'MFA sull'account superadmin di sviluppo e romperebbe le suite e2e.
  - **Opzioni**: A) Esenzione solo con TEST_CLOCK=1 (come da audit); B) esenzione con YW_SEED_DEMO=1 ma SOLO per accessi dalla macchina stessa (loopback).
  - **Applicato nel frattempo**: B) un'installazione esposta in rete con YW_SEED_DEMO=1 dimenticato chiede comunque l'MFA a chi arriva da un altro indirizzo.
  - **Decisione PO**: B) 30/11/2026: confermato: esenzione solo per accessi dalla macchina stessa.

### Assistente AI

- **AI-07** · Assistente AI · Conferma privacy e cambio provider — La conferma privacy resta valida anche quando il superadmin cambia provider, e l'admin conferma senza sapere a chi vanno i dati
  - **Contesto**: L'admin accetta l'avviso privacy pensando al provider youworker on-prem (ad esempio 10.20.10.24, come nel DB). Se poi il superadmin passa a DeepSeek o OpenAI, gli stessi processi mandano dati personali e audio a un fornitore extra UE senza una nuova conferma e senza che l'azienda (titolare del trattamento) lo sappia.
  - **Opzioni**: A) cambio provider = funzioni personali spente fino a nuova conferma con il nome del fornitore (consigliato). B) restano accese, con notifica all'admin del tenant e audit.
  - **Applicato nel frattempo**: A (lotto D4, mig 0190): la conferma privacy registra fornitore e server (`ai_features.ack_provider/ack_host`); cambiando fornitore o server il superadmin spegne i processi con dati personali (`off_reason`, audit `ai_personal_off_provider_change`) e anche a ogni chiamata un processo confermato per un altro fornitore resta spento; la pagina AI mostra fornitore e server, l'avviso «fornitore cambiato» e una conferma che li nomina (409 se nel frattempo sono cambiati). Prova: `qa/access-compliance-e2e.sh` (sezione AI-07: nessuna richiesta parte verso il nuovo fornitore finché non si riconferma), verifica cliccata.
  - **Decisione PO**: A) 30/11/2026: cambio fornitore = funzioni AI su dati personali spente fino a nuova conferma con il nome del fornitore.

- **AI-12** · Assistente AI · Connessione provider (superadmin) — Il provider AI si può configurare in http in chiaro (chiave API e dati personali in transito non cifrati)
  - **Contesto**: La chiave API e tutti i dati personali delle funzioni AI (posizioni, note, audio) passano in chiaro sulla rete. È in contrasto con le misure ACN e NIS2 sulla cifratura in transito. Non si controlla nemmeno che base_url non punti a indirizzi interni o metadata cloud (SSRF, ma solo da superadmin).
  - **Opzioni**: A) solo https (eccezione loopback/rete on-prem dichiarata) — consigliato. B) http consentito con avviso esplicito e registrazione nell'audit.
  - **Applicato nel frattempo**: A (lotto D4, mig 0190): indirizzo del fornitore solo https; http solo verso loopback o verso una rete interna dichiarata con la casella «Server AI nella rete interna» (`onprem_declared`, registrata come `ai_onprem_declared`/`ai_onprem_revoked`); bloccati sempre link-local/metadati (169.254.0.0/16, fe80::/10, fd00:ec2::254), indirizzi riservati, credenziali nell'URL; rete interna non dichiarata rifiutata anche in https; controllo su ogni indirizzo risolto, al salvataggio e prima di ogni chiamata; client AI senza reindirizzamenti. La connessione esistente http://10.20.10.24 è stata dichiarata d'ufficio dalla migrazione (riga nel registro). Prova: `qa/access-compliance-e2e.sh` (sezione AI-12), unit test `ai_net_tests`.
  - **Decisione PO**: A) 30/11/2026: solo https, eccezione dichiarata per server locale/rete on-prem; blocco indirizzi interni non dichiarati.

- **AI-10 (seguito)** · Assistente AI · Limiti e costi — Chi fissa il tetto di richieste AI di un'azienda, e con quali valori iniziali
  - **Contesto**: Corretto AI-10 con limiti di richieste. Il costo del fornitore AI può essere a carico di YouCo o del cliente: se il tetto per azienda fosse un parametro dell'azienda, il suo amministratore potrebbe alzarselo da solo. Valori iniziali scelti senza dati di consumo reali: 10 richieste al minuto e 300 nelle 24 ore per persona (Parametri dell'azienda), 5 000 nelle 24 ore per azienda (Parametri della piattaforma, uguale per tutte). Si conta la richiesta (l'agente può fare fino a 6 chiamate per richiesta, registrate a parte), non i token.
  - **Opzioni**: A) com'è ora: tetto per azienda deciso dal superadmin, uguale per tutte, limiti per persona decisi dall'azienda (default più sicuro, applicato). B) tetto per azienda diverso per ciascun cliente (legato alla licenza/contratto), impostato dal superadmin nella scheda dell'azienda. C) conteggio a token/costo invece che a richieste, con un budget mensile.
  - **Applicato nel frattempo**: A, con i valori iniziali sopra; consumi visibili in Superadmin → Connessione AI dell'azienda.
  - **Decisione PO**: A) 30/11/2026: confermato.

### Console, superadmin e i18n

- **UI-06** · Console web · Librerie e servizi esterni — 11 script caricati da CDN pubblici senza integrity (SRI), più mappe e geocodifica da OpenStreetMap, contro la regola «self-contained»
  - **Contesto**: Rischio di supply chain: un CDN compromesso esegue codice in tutte le console, anche quella con i permessi di gestione allarmi. Con il CDN irraggiungibile (rete aziendale chiusa) la Centrale perde mappe ed export. Dal browser escono verso terzi posizioni e indirizzi, cioè dati personali dei lavoratori. La memoria di progetto ammette come uniche esterne AI e meteo.
  - **Opzioni**: A) Tutto in casa: librerie in /static/vendor, tile e geocodifica configurabili da Parametri con default «nessun servizio esterno» (più sicuro, coerente con self-contained). B) Restano i CDN con SRI obbligatorio e OSM dichiarato nell'informativa privacy come destinatario (più rapido). Default consigliato: A per le librerie subito; tile/geocodifica secondo la decisione PO.
  - **Applicato nel frattempo**: integrity (SRI) e crossorigin su tutte le librerie da CDN, controllo in CI (`qa/sri-check.sh`); SheetJS aggiornata a 0.20.3 e servita da `/vendor` (lotto AC, AC-10).
  - **Decisione PO**: A) 30/11/2026: tutto in casa: librerie dal server; mappe e ricerca indirizzi configurabili in Parametri con predefinito «nessun servizio esterno».

- **UI-11** · Centrale allarmi · Popup e suono di nuovo allarme — Allarme in console: un solo bip di 0,8 s, muto finché l'operatore non clicca (anche dopo un ricaricamento automatico), finestra chiudibile cliccando fuori, nessuna notifica di sistema né annuncio accessibile
  - **Contesto**: In una sala controllo con la console in secondo piano o dopo un ricaricamento, un SOS o un uomo a terra può passare inosservato: un bip singolo o nessun suono, e un clic accidentale chiude la finestra.
  - **Opzioni**: A) Suono ripetuto fino alla presa in carico per i salva-vita, popup non chiudibile cliccando fuori, banner «audio disattivato» (più sicuro, default consigliato). B) Comportamento attuale (bip singolo) più notifica di sistema e banner audio, per postazioni che non sono una sala controllo.
  - **Applicato nel frattempo**: —
  - **Decisione PO**: A) 30/11/2026: suono ripetuto fino alla presa in carico per i salva-vita, popup non chiudibile cliccando fuori, banner «audio disattivato».

- **UI-12** · Accesso console · Login utenti delle aziende — Nessuna verifica in due passaggi per gli utenti delle aziende, amministratori compresi: l'MFA c'è solo per il superadmin
  - **Contesto**: Il tenant_admin gestisce utenti, permessi, escalation, export GDPR e conservazione dei dati con la sola password. I requisiti ACN per servizi cloud alla PA e NIS2 (misure di base) chiedono autenticazione a più fattori per le utenze privilegiate. Il login Autentika (OIDC) c'è ma è opzionale per azienda.
  - **Opzioni**: A) MFA TOTP nativa obbligatoria per tenant_admin e per chi ha *.manage, facoltativa per gli altri, regolabile in Parametri (più sicuro, default consigliato). B) Nessuna MFA nativa: l'azienda che la vuole usa Autentika/OIDC con MFA lato IdP (va documentato come requisito per la PA).
  - **Applicato nel frattempo**: B (lotto D4): come AC-21; pagina di accesso con l'indicazione per gli amministratori, banner «Accesso con password: solo gestione degli allarmi» con il pulsante «Entra con Autentika», menu ridotto alla Centrale. Prova: `qa/access-compliance-e2e.sh`, verifica cliccata.
  - **Decisione PO**: B) 30/11/2026: come AC-21: MFA delle aziende tramite Autentika.

- **UI-08 (seguito)** · Centrale e cruscotto · Aggiornamento live — Quali eventi devono ridisegnare il cruscotto in tempo reale
  - **Contesto**: Corretto UI-08: Centrale e cruscotto si aggiornano da soli solo per gli allarmi (aperto, preso in carico, assegnato, chiuso), per gli avvisi inviati e per gli alert IoT, raggruppati in 1,5 s; in Centrale si ridisegnano solo righe e contatori. Posizioni GPS, presenze e misure dei sensori aggiornano solo la mappa. Prima ogni posizione ridisegnava tutto. Effetto: i riquadri del cruscotto basati sulle misure (es. valori IoT) non cambiano più a ogni misura, ma al prossimo allarme o ricaricando la pagina.
  - **Opzioni**: A) com'è ora: live solo per allarmi e alert (più stabile, default applicato). B) in più, un ricaricamento leggero del cruscotto ogni N secondi (N in Parametri) per i riquadri delle misure.
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: A) 30/11/2026: confermato.
