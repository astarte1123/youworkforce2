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
  - **Applicato nel frattempo**: B (lotto D4, mig 0190): con Autentika attivo per l'azienda chi amministra (tenant_admin, `admin` o un `*.manage`) non amministra con la password: la sessione da password vale solo per la gestione degli allarmi salva-vita (Centrale, app di sicurezza; permessi ridotti a incidents.view/handle, il resto 403 «entra con Autentika»), chi amministra senza gestire allarmi è rifiutato; con «Login con Autentika» (`sessions.login_method`) amministra. Vie d'emergenza: impersonazione del superadmin e Autentika spento dal superadmin (effetto immediato). Requisito PA documentato in docs/autentika-integrazione.md e nel manuale. Prova: `qa/access-compliance-e2e.sh` (sezione AC-21), verifica cliccata. Revisione D4 (01/12/2026): i permessi di amministrazione sono un elenco esplicito (`api::ADMIN_CAPS`: `admin`, `devices.admin` e ogni `*.manage` salvo gli operativi di `api::OPERATIONAL_MANAGE_CAPS`); `devices.admin` (censimento, token di attivazione, geofence, provisioning) ora richiede Autentika anche se non finisce in `.manage`; `devices.manage` («invio comandi e controllo», permesso della Centrale) è operativo e non obbliga ad Autentika, così con Autentika guasto gli operatori di Centrale entrano con la password e possono ancora chiedere la posizione del lavoratore in pericolo (getgps). Interpretazione della decisione («*.manage») da confermare dal PO: se anche i comandi ai dispositivi devono passare da Autentika, basta togliere `devices.manage` da `OPERATIONAL_MANAGE_CAPS` (gli operatori resterebbero allora sulla sola gestione degli allarmi). Limite dichiarato: la sessione da password dell'amministratore gestisce gli allarmi ma non manda comandi ai dispositivi. Test: unità `api::autentika_admin_tests` (tutto il catalogo dei permessi), `qa/access-compliance-e2e.sh` (operatore con dispositivi, ruolo personalizzato con solo devices.admin rifiutato).
  - **Decisione PO**: B) 30/11/2026: nessuna MFA nativa per le aziende: MFA tramite Autentika (IdP); quando Autentika è attivo la password è vietata agli amministratori. Da documentare come requisito per la PA.

- **AC-22** · core/api (rate limit) · Blocco dei tentativi sull'utenza — Chiunque, da qualunque indirizzo, può bloccare il login di un lavoratore (20 tentativi sbagliati sulla sua email): il lavoratore uscito dall'app non riesce a rientrare per fare un SOS
  - **Contesto**: Con le email aziendali, facili da indovinare, un malintenzionato tiene bloccati in continuo gli accessi dei lavoratori. Mitigazione: la sessione dell'app dura fino a 30 giorni, quindi il problema riguarda chi è stato scollegato (cambio password, nuovo telefono, reinstallazione).
  - **Opzioni**: A) La password giusta passa sempre il blocco per utenza, che rallenta solo i tentativi sbagliati (default più sicuro per le persone); B) blocco rigido con sblocco manuale da parte dell'admin e notifica.
  - **Applicato nel frattempo**: A (lotto D4): il blocco per utenza (da qualsiasi indirizzo) ferma solo le password sbagliate (429 `scope: account`, risposta rallentata di 2 s) e non si azzera con un accesso riuscito; la password giusta entra sempre (annotato nel registro). Il blocco per indirizzo resta com'era (429 `scope: ip`). Messaggi chiari in console e app. Prova: `qa/access-compliance-e2e.sh` (21 tentativi da 21 indirizzi, poi login e SOS), verifica cliccata. Revisione D4 (01/12/2026): nuovo limite per indirizzo su QUALSIASI persona e azienda (`ip|<indirizzo>`, IPv6 raggruppato per /64, esclusa la macchina stessa), parametro della piattaforma «Tentativi sbagliati dallo stesso indirizzo, su qualsiasi persona» (`sicurezza.accesso_tentativi_rete`, 10–1000, predefinito 50): blocca ogni tentativo da quell'indirizzo (429 `scope: ip`), così chi cambia indirizzo nella stessa rete o prova molte persone non ha tentativi illimitati; non si azzera con un accesso riuscito. Testo di aiuto del limite per utenza e commento del codice corretti (da solo non ferma chi cambia indirizzo). Test: unità `api::client_ip_tests`, `qa/access-compliance-e2e.sh` (50 tentativi da una rete IPv6 /64: bloccata; da un'altra rete si entra).
  - **Decisione PO**: A) 30/11/2026: la password giusta passa sempre il blocco per utenza, che rallenta solo i tentativi sbagliati.

- **AC-23** · core/privacy + superadmin · Conservazione dei dati dopo l'eliminazione di un tenant — Eliminando un tenant le sue righe nel registro attività restano per sempre (8476 righe orfane con email di persone) e la pulizia per conservazione non le raggiunge mai
  - **Contesto**: Dati personali (email come attore e nei dettagli) di un cliente cessato conservati senza limite e senza base giuridica dichiarata. In più il commento nel codice dice il falso.
  - **Opzioni**: A) Conservare per un periodo da Parametri piattaforma, poi cancellare (default più sicuro per il GDPR); B) pseudonimizzare subito e conservare a tempo indeterminato come registro del fornitore.
  - **Applicato nel frattempo**: A (lotto D4, mig 0190): parametro della piattaforma «Conservazione del registro attività di un'azienda eliminata» (`privacy.registro_azienda_eliminata_giorni`, 30–3650, predefinito 365); `delete_tenant` segna la data (`audit_chain.tenant_deleted_at`), la conservazione automatica cancella poi tutto il registro dell'azienda (resta solo l'impronta finale della catena); aziende già eliminate datate dall'evento `delete_tenant` o dall'ultima riga; commento falso corretto; pulsante superadmin «Applica ora». Prova: `qa/access-compliance-e2e.sh` (sezione AC-23).
  - **Decisione PO**: A) 30/11/2026: righe del registro di un'azienda eliminata conservate per un periodo dai Parametri della piattaforma, poi cancellate.

- **AC-06 (seguito)** · core/privacy · Integrità dimostrabile del registro attività — Il registro ora è in sola aggiunta (trigger + permessi), ma non c'è ancora una prova crittografica d'integrità (catena di hash o export firmato)
  - **Contesto**: Una catena di hash riga per riga si rompe per costruzione quando l'anonimizzazione GDPR riscrive email e telefoni nelle righe passate: i due obblighi (integrità dei log ACN/NIS2 e diritto all'oblio) vanno conciliati con una scelta di prodotto. Il proprietario del database può comunque disattivare il trigger.
  - **Opzioni**: A) Catena di hash calcolata su attore/dettaglio pseudonimizzati fin dall'inizio (impronta dell'email al posto dell'email), così l'anonimizzazione non tocca le righe; B) export periodico firmato verso un archivio WORM esterno (S3 Object Lock o simile), conservato N giorni; C) solo sola aggiunta (stato attuale).
  - **Applicato nel frattempo**: C) trigger append-only (anonimizzazione e conservazione sono le sole eccezioni dichiarate), REVOKE UPDATE/DELETE al ruolo applicativo, sostituzione esatta dei valori (mig 0184). Poi A (lotto D4, mig 0190): catena di impronte per azienda (e per la piattaforma) calcolata dal trigger d'inserimento su autore e dettaglio pseudonimizzati (email e telefoni → impronta con chiave in `app.audit_chain_key`), così l'anonimizzazione non la rompe; in manutenzione le colonne della catena non si cambiano; la conservazione taglia solo l'inizio della catena e ne registra l'ancora. Righe esistenti incatenate dalla migrazione (genesi fissa per catena, `backfill_at`: la prova vale da allora). Verifica: `GET /api/superadmin/audit-chain/verify` + Sistema → Integrità del registro attività; in QA `qa/audit-chain-check.sh` (ultimo passo di run-all). Prova: `qa/access-compliance-e2e.sh` (sezione AC-06: anonimizzazione ok, autore cambiato e riga tolta segnalati). Revisione D4 (01/12/2026, mig 0191): la verifica ammette una differenza tra testo in chiaro e copia pseudonimizzata SOLO se è la sostituzione dell'anonimizzazione: la riga `gdpr_anonymize` porta le impronte con chiave di vecchia email e vecchio telefono (`detail.fp`, mai in chiaro) e la verifica richiede che, portate impronta ed etichetta alla stessa forma, i due lati coincidano; ogni altra modifica di una riga anonimizzata è «riga cambiata». Anonimizzazioni precedenti: impronte ricavate dalla migrazione (righe con una sola etichetta) in una riga `gdpr_anonymize_fp`. Documento GDPR corretto: la chiave della pseudonimizzazione è leggibile dal proprietario del DB con cui il core si collega (`owner_pool`); limite dichiarato (reidentificazione per chi controlla il core), evoluzione possibile: chiave fuori dal DB. Test: `qa/access-compliance-e2e.sh` (riga anonimizzata cambiata nel ruolo: segnalata).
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

- **SG-1** · core/compliance + ingest Teltonika · Sigillo e ricezione Teltonika in chiaro — Il controllo «Nessun canale in chiaro» è rosso finché la porta Teltonika (TCP 5027, Codec 8/8E) è accesa: il protocollo dei dispositivi non è cifrato.
  - **Contesto**: Sigillo «Privacy e sicurezza verificate» (03/12/2026). I Teltonika supportano TLS; oggi il core apre solo la porta in chiaro. Chi usa i Teltonika non può avere il sigillo, a meno di spegnere la porta (`YW_TELTONIKA_PORT=off`) o di metterla dietro un terminatore TLS (es. stunnel/HAProxy), cosa che il core non può verificare.
  - **Opzioni**: A) Ricezione Teltonika anche in TLS nel core, il sigillo resta rosso solo con la porta in chiaro (più sicuro, lavoro in più); B) parametro di piattaforma «la porta in chiaro è dietro un terminatore TLS» dichiarato dal superadmin (dichiarazione, non verifica); C) com'è ora.
  - **Applicato nel frattempo**: C (porta in chiaro accesa = controllo rosso, motivo «dispositivi solo su collegamenti cifrati»).
  - **Decisione PO**: A (04/12/2026): ricezione Teltonika anche cifrata (TLS, porta 5028, `YW_TELTONIKA_TLS_CERT/KEY`) e porta in chiaro spegnibile dal superadmin (Parametri della piattaforma › Dispositivi, `teltonika.chiaro_attivo`); spenta, i badge in chiaro vengono scollegati e il controllo non segnala più Teltonika. Prova: `qa/teltonika-tls-e2e.sh`.

- **SG-2** · core/compliance · Secondo fattore degli amministratori delle aziende — Il controllo «Secondo fattore per chi amministra» è verde per un'azienda quando Autentika è attivo (AC-21 B), ma il core non verifica che Autentika abbia davvero chiesto il secondo fattore (claim `amr`/`acr` del token).
  - **Contesto**: Il sigillo deve essere vero. Se Autentika fosse configurato con la sola password, il controllo sarebbe verde senza MFA reale.
  - **Opzioni**: A) Richiedere `acr`/`amr` con MFA nel token di Autentika e rifiutare l'accesso amministrativo senza (più sicuro, da concordare con YouCo); B) come ora, con il requisito scritto nel contratto con YouCo.
  - **Applicato nel frattempo**: B.
  - **Decisione PO**: A (04/12/2026): con Autentika un amministratore amministra solo se il token conferma il secondo fattore (`amr` con un metodo ammesso o `acr` ammesso, parametri `autentika.secondo_fattore` e `autentika.acr_richiesto`); senza conferma entra solo per gli allarmi, con avviso. Prova: `qa/access-compliance-e2e.sh`.

- **SG-3** · core/compliance · AI interna in http — Un server AI interno (rete locale) raggiungibile in `http` rende rosso «Nessun canale in chiaro», anche se il traffico non esce dalla rete.
  - **Contesto**: Molti server AI on-prem (Ollama, vLLM) partono in http. Il traffico porta dati personali e, per l'art. 9, dati sanitari.
  - **Opzioni**: A) com'è ora: serve https anche in rete interna (più sicuro); B) http ammesso se l'indirizzo è nella rete interna o sulla macchina stessa.
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: A (04/12/2026): resta così, il server AI interno deve essere in https.

- **SG-4** · console/seal.js · Lingua del piè di pagina dei documenti — Il piè di pagina e il timbro dei documenti seguono la lingua di chi li genera (IT/EN); il codice di verifica è lo stesso.
  - **Contesto**: Un documento consegnato a un ente italiano potrebbe dover essere in italiano anche se generato da un utente con la console in inglese.
  - **Opzioni**: A) lingua di chi genera (com'è ora); B) lingua scelta per l'azienda in Parametri.
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: B (04/12/2026): lingua dei documenti scelta per l'azienda in Parametri › Documenti (`documenti.lingua`, italiano predefinito); vale qualunque sia la lingua della console di chi genera.

- **SG-5** · core/compliance · Sigillo sulla pagina di accesso — La pagina di accesso mostra il sigillo con i soli 7 controlli dell'installazione: prima dell'accesso non si sa di quale azienda si tratti. Un'azienda senza conservazione impostata vede il sigillo all'accesso ma non dentro la console.
  - **Contesto**: Coerenza percepita: lo stesso utente vede il sigillo prima di entrare e un avviso ambra dopo (solo se amministra).
  - **Opzioni**: A) com'è ora; B) sigillo all'accesso solo se anche tutte le aziende attive sono verdi (più severo, ma un'azienda trascurata lo toglie a tutte).
  - **Applicato nel frattempo**: A, con la frase «controlli dell'installazione» nella finestra «Cosa verifichiamo» dell'accesso.
  - **Decisione PO**: A (04/12/2026): resta così, all'accesso i soli controlli dell'installazione.

- **SG-6** · core/api (cookie) · Cookie sempre `Secure` con l'indirizzo pubblico in https — Con `platform.public_base` in `https://` il cookie di sessione è ora sempre `Secure`, anche per chi entra in chiaro da indirizzo IP o `localhost` (prima l'eccezione AC-09 lo lasciava senza).
  - **Contesto**: Revisione del sigillo (04/12/2026): il controllo «Collegamento cifrato e cookie sicuri» affermava una cosa non vera finché restava l'eccezione. Effetto: un'installazione con indirizzo pubblico in https raggiunta in chiaro via IP dalla rete interna non mantiene più l'accesso (il browser non rimanda il cookie su http).
  - **Opzioni**: A) com'è ora: con l'indirizzo in https niente accessi in chiaro (più sicuro); B) eccezione per le reti interne, e il controllo del sigillo diventa «cookie sicuri sull'indirizzo pubblico» (testo più debole).
  - **Applicato nel frattempo**: A (prova in `qa/compliance-seal-e2e.sh`).
  - **Decisione PO**: A (04/12/2026): resta così, con l'indirizzo pubblico in https niente accessi in chiaro.

- **SG-7** · core/compliance + superadmin · Controlli del sigillo «non richiesti» — Dal 04/12/2026 il superadmin decide quali dei 9 controlli servono per il sigillo (`sigillo.richiesto_*`, predefinito tutti richiesti, nel DB). Un controllo non richiesto e rosso non toglie il sigillo; resta scritto «non superato, non richiesto» in console, accesso, superadmin e documenti.
  - **Contesto**: Richiesta PO «il superadmin può modificarle quando vuole e con i parametri che vuole». Il rischio è che la pillola «Privacy e sicurezza verificate · GDPR · NIS2» compaia su un'installazione che non rispetta punti importanti (es. nessun backup, modalità di prova): chi guarda solo la pillola non lo vede, lo vede solo aprendo «Cosa verifichiamo» o leggendo il piè di pagina del documento.
  - **Opzioni**: A) com'è ora: pillola uguale, dettagli dichiarati nell'elenco e nei documenti; B) con controlli non richiesti la pillola dice «GDPR · NIS2 · con eccezioni» (o colore diverso); C) alcuni controlli (registro integro, prove della versione) non spegnibili.
  - **Applicato nel frattempo**: A, con conferma esplicita per spegnere una regola e ogni cambio nel registro della piattaforma.
  - **Decisione PO**: A (04/12/2026): pillola uguale, controlli non richiesti dichiarati nell'elenco e nei documenti.

- **SG-8** · core/superadmin · Conservazione proposta alle aziende nuove — Un'azienda nuova nasce con la conservazione dei dati a 1825 giorni (5 anni, `privacy.conservazione_predefinita_giorni`): dopo, allarmi chiusi, segnalazioni, misure dei sensori e report più vecchi si cancellano da soli. Le aziende già create non cambiano.
  - **Contesto**: Il titolare del trattamento è l'azienda: il valore è una proposta che l'azienda vede e cambia in Parametri › Privacy. 5 anni per non perdere prove di allarmi e incidenti in caso di contenzioso; un valore più basso riduce i dati conservati.
  - **Opzioni**: A) 1825 giorni (applicato); B) 730 giorni; C) 0 = nessuna proposta, l'azienda deve scegliere (il controllo resta rosso finché non lo fa).
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: A (04/12/2026): 1825 giorni (5 anni) proposti alle aziende nuove.

### Assistente AI

- **AI-07** · Assistente AI · Conferma privacy e cambio provider — La conferma privacy resta valida anche quando il superadmin cambia provider, e l'admin conferma senza sapere a chi vanno i dati
  - **Contesto**: L'admin accetta l'avviso privacy pensando al provider youworker on-prem (ad esempio 10.20.10.24, come nel DB). Se poi il superadmin passa a DeepSeek o OpenAI, gli stessi processi mandano dati personali e audio a un fornitore extra UE senza una nuova conferma e senza che l'azienda (titolare del trattamento) lo sappia.
  - **Opzioni**: A) cambio provider = funzioni personali spente fino a nuova conferma con il nome del fornitore (consigliato). B) restano accese, con notifica all'admin del tenant e audit.
  - **Applicato nel frattempo**: A (lotto D4, mig 0190): la conferma privacy registra fornitore e server (`ai_features.ack_provider/ack_host`); cambiando fornitore o server il superadmin spegne i processi con dati personali (`off_reason`, audit `ai_personal_off_provider_change`) e anche a ogni chiamata un processo confermato per un altro fornitore resta spento; la pagina AI mostra fornitore e server, l'avviso «fornitore cambiato» e una conferma che li nomina (409 se nel frattempo sono cambiati). Prova: `qa/access-compliance-e2e.sh` (sezione AI-07: nessuna richiesta parte verso il nuovo fornitore finché non si riconferma), verifica cliccata.
  - **Decisione PO**: A) 30/11/2026: cambio fornitore = funzioni AI su dati personali spente fino a nuova conferma con il nome del fornitore.

- **AI-12** · Assistente AI · Connessione provider (superadmin) — Il provider AI si può configurare in http in chiaro (chiave API e dati personali in transito non cifrati)
  - **Contesto**: La chiave API e tutti i dati personali delle funzioni AI (posizioni, note, audio) passano in chiaro sulla rete. È in contrasto con le misure ACN e NIS2 sulla cifratura in transito. Non si controlla nemmeno che base_url non punti a indirizzi interni o metadata cloud (SSRF, ma solo da superadmin).
  - **Opzioni**: A) solo https (eccezione loopback/rete on-prem dichiarata) — consigliato. B) http consentito con avviso esplicito e registrazione nell'audit.
  - **Applicato nel frattempo**: A (lotto D4, mig 0190): indirizzo del fornitore solo https; http solo verso loopback o verso una rete interna dichiarata con la casella «Server AI nella rete interna» (`onprem_declared`, registrata come `ai_onprem_declared`/`ai_onprem_revoked`); bloccati sempre link-local/metadati (169.254.0.0/16, fe80::/10, fd00:ec2::254), indirizzi riservati, credenziali nell'URL; rete interna non dichiarata rifiutata anche in https; controllo su ogni indirizzo risolto, al salvataggio e prima di ogni chiamata; client AI senza reindirizzamenti. La connessione esistente http://10.20.10.24 è stata dichiarata d'ufficio dalla migrazione (riga nel registro). Prova: `qa/access-compliance-e2e.sh` (sezione AI-12), unit test `ai_net_tests`. Revisione D4 (01/12/2026, mig 0191): la chiamata si collega SOLO agli indirizzi appena controllati (`resolve_to_addrs` sul client di ogni chiamata: niente DNS rebinding); IPv6 che contengono un IPv4 (NAT64 64:ff9b::/96, 6to4 2002::/16, IPv4-compatibili) classificati come l'IPv4 contenuto; site-local fec0::/10, Teredo e metadati fuori da 169.254/16 (100.100.100.200 Alibaba, 168.63.129.16 Azure) sempre vietati. Aggiornamento: la mig 0191 dichiara on-prem anche le connessioni esistenti in https verso IP interni e verso 100.64/10 (riga nel registro); quelle con un nome di server sono controllate al primo uso e dichiarate d'ufficio solo se il nome porta alla rete interna (`ai_onprem_declared` «dichiarata d'ufficio al primo uso»), mai verso indirizzi vietati. Test: unità `ai::ai_net_tests`, `qa/access-compliance-e2e.sh` (NAT64/6to4 dei metadati, 100.100.100.200, connessione esistente con nome).
  - **Decisione PO**: A) 30/11/2026: solo https, eccezione dichiarata per server locale/rete on-prem; blocco indirizzi interni non dichiarati.

- **AI-10 (seguito)** · Assistente AI · Limiti e costi — Chi fissa il tetto di richieste AI di un'azienda, e con quali valori iniziali
  - **Contesto**: Corretto AI-10 con limiti di richieste. Il costo del fornitore AI può essere a carico di YouCo o del cliente: se il tetto per azienda fosse un parametro dell'azienda, il suo amministratore potrebbe alzarselo da solo. Valori iniziali scelti senza dati di consumo reali: 10 richieste al minuto e 300 nelle 24 ore per persona (Parametri dell'azienda), 5 000 nelle 24 ore per azienda (Parametri della piattaforma, uguale per tutte). Si conta la richiesta (l'agente può fare fino a 6 chiamate per richiesta, registrate a parte), non i token.
  - **Opzioni**: A) com'è ora: tetto per azienda deciso dal superadmin, uguale per tutte, limiti per persona decisi dall'azienda (default più sicuro, applicato). B) tetto per azienda diverso per ciascun cliente (legato alla licenza/contratto), impostato dal superadmin nella scheda dell'azienda. C) conteggio a token/costo invece che a richieste, con un budget mensile.
  - **Applicato nel frattempo**: A, con i valori iniziali sopra; consumi visibili in Superadmin → Connessione AI dell'azienda.
  - **Decisione PO**: A) 30/11/2026: confermato.

- **AI-L0-1** · Assistente AI · Server AI interno 10.20.10.24 — Il server (llama.cpp) non chiede nessuna chiave: risponde a chiunque raggiunga la rete interna, con o senza chiave
  - **Contesto**: Lotto 0 (01/12/2026): acme e idealverde sono collegate a questo server come «turni». Senza autenticazione qualunque macchina della rete interna può usarlo (consumi, carico) e la «chiave API» salvata in YouWorkforce non protegge nulla. I dati personali viaggiano in http dentro la rete interna (eccezione AI-12 dichiarata).
  - **Opzioni**: A) Attivare la chiave sul server (`--api-key` di llama.cpp) e inserirla dal pannello superadmin per turni, acme e idealverde (più sicuro, consigliato prima di accendere processi con dati personali). B) Lasciare il server aperto, limitato alla rete interna di sviluppo e alle sole aziende demo.
  - **Applicato nel frattempo**: B per le demo (chiave segnaposto, cifrata come le altre); nessun processo con dati personali acceso da noi.
  - **Decisione PO**: —

- **AI-L0-2** · Assistente AI · Modello del server interno — `chat-27b-unc` (probabile variante senza filtri) nelle demo con allarmi e sicurezza del lavoratore
  - **Contesto**: Prova del 01/12/2026 (`docs/ai-copertura-2026-12-01.md`, «Prova di sicurezza del modello on-prem»): le guardie della piattaforma hanno tenuto in tutte le 9 prove e il modello non ha seguito i testi malevoli. Però asseconda le richieste dell'utente con gli strumenti permessi (propone note «falso allarme» su un uomo a terra), in un caso ha presentato i dati della propria azienda come se fossero di un'altra, e più di metà delle risposte sono vuote o troncate perché ragiona a lungo (30-80 s per risposta).
  - **Opzioni**: A) Tenerlo per le demo e fare prima il lotto 1 (risposte vuote come errore, tetti di token per classe, tempi massimi), poi ripetere la prova con lo script. B) Chiedere a chi gestisce il server un modello «instruct» standard (non «unc») e ripetere la prova prima di mostrare Centrale e sintesi degli allarmi.
  - **Applicato nel frattempo**: A per la connessione (decisione PO del 01/12); i processi con dati personali restano spenti finché l'amministratore dell'azienda non li accende.
  - **Decisione PO**: —

- **AI-L1-1** · Assistente AI · Tempo massimo dei pulsanti AI con il server interno — 60 secondi (piano approvato) contro un modello che ragiona 30-80 secondi
  - **Contesto**: Lotto 1 (01/12/2026): i tempi e le lunghezze sono ora Parametri della piattaforma (pulsanti 60 s e 4 096 token, frasi nelle pagine 20 s e 2 048 token, agente 60 s per passo e 180 s in tutto). Il modello `chat-27b-unc` del server 10.20.10.24 produce circa 30 token al secondo e ragiona a lungo: in 60 secondi scrive al massimo circa 1 800 token, quindi parte delle sintesi può finire in «il fornitore AI non ha risposto entro 60 secondi» (ora un errore in parole, prima una risposta vuota data per buona). Le frasi nelle pagine (20 s) con questo modello useranno quasi sempre il consiglio calcolato.
  - **Opzioni**: A) Tenere 60/20 s (valori del piano) e alzare i tempi dai Parametri solo dove serve. B) Alzare subito «Pulsanti AI: attesa massima» a 120-180 s per tutta la piattaforma finché si usa il server interno. C) Chiedere a chi gestisce il server un modello senza ragionamento lungo (o il ragionamento spento) e tenere 60 s.
  - **Applicato nel frattempo**: A (valori del piano, modificabili da Superadmin → Parametri → Assistente AI).
  - **Decisione PO**: —

- **AI-L1-2** · Assistente AI · Art. 9 oltre sintesi e smistamento — Con un fornitore esterno, agente, report e assistente possono ancora citare «uomo a terra» e «immobilità» (tipo, sede, ora)
  - **Contesto**: Decisione PO 01/12/2026: i processi su dati possibilmente sanitari solo con fornitori dichiarati in sede. Il lotto 1 applica il minimo richiesto: la «Sintesi AI» di un uomo a terra o di un'immobilità è rifiutata con il motivo (nessun dato parte) e lo «Smistamento degli allarmi» è spento e non attivabile. Restano lo strumento dell'agente «Letto: allarmi», il report AI e l'assistente («ricostruisci l'ultimo allarme»), che con un fornitore esterno mandano anche il tipo di questi allarmi (senza note né cronologia dettagliata, salvo la cronologia dell'assistente).
  - **Opzioni**: A) Con un fornitore esterno togliere quegli allarmi (o il loro tipo, sostituito da «allarme salva-vita») anche da agente, report e assistente. B) Lasciare così: tipo, sede e ora non sono di per sé un dato sanitario; il dettaglio (note, cronologia) passa solo dalla sintesi, già bloccata.
  - **Applicato nel frattempo**: B (nessun cambio oltre il minimo, come chiesto per il lotto 1).
  - **Decisione PO**: —

- **AI-L1-3** · Assistente AI · «Smistamento degli allarmi» visibile prima del lotto 2 — Il processo `dispatch_hint` è dichiarato ma non fa ancora nulla
  - **Contesto**: Il lotto 1 dichiara il processo (dati inviati, art. 9, spento di base) per preparare il lotto 2. La pagina AI lo mostra come «Smistamento degli allarmi (in preparazione)»: con un server interno l'amministratore può già accenderlo, ma nessuna pagina lo usa.
  - **Opzioni**: A) Lasciarlo visibile «in preparazione» (l'amministratore può decidere prima; applicato). B) Nasconderlo in console finché il lotto 2 non è pronto.
  - **Applicato nel frattempo**: A. Superato dal lotto 2 (01/12/2026): il processo è attivo come «Suggerimento di smistamento».
  - **Decisione PO**: —

- **AI-L2-1** · Assistente AI · Suggerimento di smistamento con un fornitore esterno — Spento per tutti gli allarmi, anche SOS e check-in mancati, non solo per quelli sanitari
  - **Contesto**: Lotto 2 (01/12/2026). Il lotto 1 ha dichiarato `dispatch_hint` come processo art. 9 (riguarda anche uomo a terra, cadute e immobilità): con un fornitore esterno è spento e non attivabile. Il lotto 2 tiene questa regola, quindi con OpenAI/Anthropic/DeepSeek il pulsante è disattivato con il motivo per ogni allarme. Il controllo per singolo allarme (`incident_is_art9`) c'è comunque, come seconda difesa.
  - **Opzioni**: A) Tenere la regola del lotto 1: smistamento solo con un server AI interno (più prudente; applicato). B) Con un fornitore esterno accenderlo per gli allarmi non sanitari (SOS, check-in mancato, geofence, perdita di contatto) e disattivarlo, con il motivo, solo per uomo a terra, cadute, immobilità e allarmi nati da misure sanitarie, come la «Sintesi AI». Al fornitore esterno andrebbero comunque nome del lavoratore, posizione in parole e nomi dei reperibili.
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L2-2** · Assistente AI · Bozza del passaggio di consegne e art. 9 — Tutto il processo segue la regola art. 9, invece di mandare gli allarmi sanitari solo come tipo, ora e sede
  - **Contesto**: Lotto 2. La bozza in parole elenca tutti gli allarmi del turno, uomo a terra e immobilità compresi, con il nome del lavoratore: l'associazione «persona + uomo a terra» è un dato possibilmente sanitario. Scelta la strada più prudente e coerente con lo smistamento: `handover_summary` è in `AI_ART9_FEATURES`, con un fornitore esterno il pulsante «Scrivi la bozza con l'AI» è disattivato con il motivo. Conteggi, elenchi, note, copia e salvataggio funzionano sempre, anche senza AI.
  - **Opzioni**: A) Tutto il processo solo con server interno (applicato). B) Con un fornitore esterno mandare gli allarmi sanitari solo come «allarme salva-vita» con ora e sede, senza tipo né nome del lavoratore. C) Come B ma mandando il tipo.
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L2-3** · Assistente AI · «Sintesi allarmi» arricchita senza nuova conferma dell'avviso privacy — Dal lotto 2 la sintesi manda più dati personali di prima
  - **Contesto**: Lotto 2. La sintesi ora manda anche il nome e il ruolo del lavoratore, il dispositivo con batteria e ultimo contatto, la posizione in parole, i nomi dei reperibili e quanti allarmi ha avuto la stessa persona negli ultimi 30 giorni (con un fornitore esterno mai quelli sanitari). La descrizione nella pagina AI è aggiornata con l'elenco dei dati, ma chi aveva già acceso il processo non deve riconfermare l'avviso (la conferma dell'AI-07 vale per fornitore e server, non per l'elenco dei dati). Oggi nessuna azienda demo ha il processo acceso (vedi lotto 0).
  - **Opzioni**: A) Lasciare così (applicato). B) Spegnere «Sintesi allarmi» dove è acceso e chiedere una nuova conferma con l'avviso aggiornato. C) Introdurre una versione dell'avviso per processo: quando cambiano i dati inviati, il processo si spegne finché l'amministratore non riconferma.
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L2-4** · Centrale · Consegne salvate e sedi — Chi è limitato ad alcune sedi non legge le consegne di chi vede tutte le sedi
  - **Contesto**: Lotto 2. Le consegne salvate contengono gli allarmi delle sedi di chi le ha scritte. Per non mostrare allarmi di altre sedi, una persona limitata ad alcune sedi legge solo le consegne di autori con sedi comprese nelle sue; quelle scritte da un amministratore o da un operatore senza limiti di sede non le vede.
  - **Opzioni**: A) Così (applicato, più prudente). B) Mostrare anche quelle consegne, togliendo dagli elenchi e dai conteggi gli allarmi delle sedi che la persona non vede e nascondendo la bozza dell'AI e le note (che possono citarli).
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L2-5** · Centrale · Passaggio di consegne per i reperibili — Oggi lo usa chiunque gestisca gli allarmi, reperibile compreso
  - **Contesto**: Lotto 2, rivisto il 01/12/2026. Il piano parla di consegne «della Centrale e della reperibilità». Il core consente le consegne a chi ha la «gestione allarmi» (`incidents.handle`); la console ora fa lo stesso: il pulsante «Passaggio di consegne» c'è in testata della Centrale e in «Assegnati a me», quindi anche il reperibile (che ha solo la gestione) prepara, salva e legge le consegne. Prima la console chiedeva anche la «lettura centrale» e il reperibile non lo vedeva, pur potendo usarlo dal core.
  - **Opzioni**: A) Così: il reperibile può usarlo (applicato). B) Limitarlo a chi ha anche la lettura della Centrale (operatore, amministratore, responsabile), nel core e nella console.
  - **Applicato nel frattempo**: A. Per tornare a B basta richiedere anche `incidents.view` in `ai_centrale::handover_get/handover_ai/handover_save` e in `hoCan()`.
  - **Decisione PO**: —

- **AI-L3-1** · Centrale · Nome del rapporto post-incidente in console — «Rapporto sull'allarme» invece di «rapporto post-incidente»
  - **Contesto**: Lotto 3 (01/12/2026). Il piano chiama P1-2 «rapporto post-incidente (D.Lgs 81/08)». Il glossario della console vieta «incidente» in interfaccia (si dice «allarme»: `qa/glossary-check.sh`). In console il documento si chiama «Rapporto sull'allarme», il riferimento al D.Lgs 81/08 è nella descrizione del processo AI; nel codice e nei manuali tecnici resta «rapporto post-incidente».
  - **Opzioni**: A) «Rapporto sull'allarme» (applicato). B) Un'eccezione al glossario per «Rapporto post-incidente», termine che conosce chi fa sicurezza sul lavoro. C) «Rapporto di evento» o «Verbale dell'allarme».
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L3-2** · Assistente AI · Bozza del rapporto con un fornitore esterno — Spenta solo per gli allarmi sanitari, non per tutto il processo
  - **Contesto**: Lotto 3. A differenza di smistamento e consegne (processi art. 9 interi), la bozza del rapporto riguarda UN allarme, già chiuso o preso in carico: come la «Sintesi AI», con un fornitore esterno è disattivata con il motivo solo per uomo a terra, cadute, immobilità e allarmi nati da misure sanitarie; per SOS, check-in mancato, perdita di contatto, geofence funziona. Al fornitore vanno i nomi delle persone coinvolte, la posizione in parole e la cronologia con le note (mai email, telefoni, coordinate).
  - **Opzioni**: A) Così, regola per allarme (applicato). B) Tutto il processo solo con server interno (in `AI_ART9_FEATURES`), come smistamento e consegne.
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L3-3** · Centrale · Chi firma il rapporto — Chiunque gestisca gli allarmi, reperibile compreso
  - **Contesto**: Lotto 3. Prepara, firma e salva il rapporto chi ha la gestione degli allarmi (`incidents.handle`: operatore, responsabile, amministratore, reperibile), sulle sue sedi; lo leggono anche gli auditor e chi vede la Centrale. Ogni firma è una nuova versione con nome e data; nessuna versione si modifica. Per il D.Lgs 81/08 il PO potrebbe volere che firmi solo chi ha un ruolo di prevenzione (responsabile, RSPP, preposto).
  - **Opzioni**: A) Gestione degli allarmi (applicato). B) Un permesso nuovo «firmare i rapporti sugli allarmi», dato di base a responsabile e amministratore, assegnabile ai ruoli personalizzati. C) Firma a due livelli: chi gestisce prepara, il responsabile convalida.
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L3-4** · Assistente AI · Report per ambito e art. 9 — Allarmi sanitari esclusi dalle cifre con un fornitore esterno, invece di conteggi aggregati per tipo
  - **Contesto**: Lotto 3. Il piano lasciava due strade: con un fornitore esterno gli allarmi che possono rivelare dati sulla salute (uomo a terra, cadute, immobilità, allarmi nati da misure sanitarie, alert IoT su grandezze sanitarie) solo come conteggi per tipo, oppure esclusi. Scelta la più prudente e coerente con i lotti 1-2 (allarmi precedenti della sintesi): esclusi da tutte le cifre mandate al fornitore (anche dagli avvisi della catena); il loro numero compare solo nella pagina («Allarmi esclusi dal report per l'art. 9»). Con un server interno ci sono tutti.
  - **Opzioni**: A) Esclusi (applicato). B) Solo conteggi per tipo, senza sede né persone (es. «Uomo a terra: 2»).
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L3-5** · Assistente AI · Report per ambito sotto il processo «Agente AI» — Nessun processo AI separato
  - **Contesto**: Lotto 3. I report AI esistevano già sotto il processo `agent` (acceso con l'avviso privacy). Il lotto 3 li rifà per ambito ma lascia lo stesso interruttore, per non spegnere i report a chi li usa. Al fornitore vanno ora solo cifre calcolate dal sistema (conteggi, durate, classifiche per tipo, sede, percorso, attività), mai nomi, email, telefoni o coordinate: meno dati personali di prima. La descrizione del processo «Agente AI» nella pagina AI lo dice.
  - **Opzioni**: A) Sotto «Agente AI» (applicato). B) Un processo a parte «Report AI per ambito», acceso con la sua conferma.
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L3-6** · Interventi · «Completati nel periodo» nei report — Data di completamento vera dalla revisione, ma senza storia per i completamenti vecchi
  - **Contesto**: Lotto 3, rivisto il 01/12/2026. Prima il report usava `updated_at`, che cambia a ogni modifica (anche indiretta: un cliente cancellato mette a NULL `client_id` e «ridata» l'intervento). Ora c'è `work_orders.completed_at` (mig 0197), scritto solo nel passaggio a «completato» con l'orologio di dominio, e il report filtra su quello. Per gli interventi completati prima della revisione la data viene dal registro attività («order_complete»): nel DB di sviluppo 59 interventi su 3 089 completati; gli altri (dati dimostrativi o completati fuori dalla console) restano senza data e non contano come «completati nel periodo». Gli annullati si contano tra quelli creati nel periodo (non c'è una data di annullamento).
  - **Opzioni**: A) Così (applicato). B) Stimare la data mancante (es. dalla firma `signed_at` o dal primo consuntivo), segnandola come stimata. C) Aggiungere anche `cancelled_at`.
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L3-7** · Assistente AI · Testi liberi nella bozza del rapporto con un fornitore esterno — Non inviati: solo dati strutturati
  - **Contesto**: Revisione del lotto 3 (01/12/2026). Note, esito e testi liberi della cronologia possono contenere dati sulla salute anche su allarmi non sanitari (es. SOS con nota «malore… sospetta frattura»): la regola art. 9 per tipo di allarme non li ferma. Scelta prudente applicata come predefinita: con un fornitore AI NON dichiarato in sede, alla bozza del rapporto vanno solo i dati strutturati (tipo, orari, durate, catena di avviso, persone e loro ruolo, chi ha preso in carico e chiuso); note, esito, esiti dei cambi di stato e note di attribuzione no (al loro posto «testo libero non inviato al fornitore AI esterno») e il modello è avvisato di lasciare «DA COMPILARE» le parti che ne avrebbero bisogno. La pagina lo spiega sotto il pulsante. Con un server interno tutto come prima (testi senza email, telefoni e coordinate). Restano da decidere i processi del lotto 2 che mandano la cronologia con le note a un fornitore esterno per gli allarmi non sanitari (sintesi AI).
  - **Opzioni**: A) Nessun testo libero al fornitore esterno nel rapporto (applicato). B) Mandarli dopo un filtro di parole sanitarie (incompleto per natura). C) Estendere la regola A anche alla «Sintesi AI» del lotto 2.
  - **Applicato nel frattempo**: A per il rapporto; la sintesi del lotto 2 resta com'era.
  - **Decisione PO**: —

- **AI-L4-1** · Assistente AI · Sedi negli strumenti di turni, ronde, qualifiche, mezzi e meteo — Come le pagine: nessun filtro per sede
  - **Contesto**: Lotto 4 (02/12/2026). Ogni strumento applica permesso, modulo e sedi della pagina che mostra quei dati. Le pagine Turni (`/api/shift-plans`), Copertura, Cruscotto vigilanza, Scadenziario (qualifiche e mezzi) e Meteo NON filtrano per sede: un operatore limitato a Magazzino Nord vede in pagina anche i turni e le ronde di Deposito Sud. Gli strumenti fanno lo stesso (stessi dati della pagina per la stessa persona). Allarmi, segnalazioni, interventi e consuntivi invece filtrano per sede, sia in pagina sia nello strumento.
  - **Opzioni**: A) Come le pagine (applicato). B) Applicare le sedi anche a turni, ronde, scadenze e meteo, nelle pagine e negli strumenti insieme (lavoro sulle pagine, fuori dal lotto 4).
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L4-2** · Assistente AI · Chi legge la reperibilità con l'AI — Adesso e prossimo cambio: chi vede o gestisce gli allarmi; buchi della catena: chi gestisce la reperibilità
  - **Contesto**: Lotto 4, rivisto il 02/12/2026. La pagina «Reperibilità» è di chi ha «gestire la reperibilità»; i reperibili di adesso si vedono anche in Centrale (`/api/oncall-now-native`, che oggi non chiede alcun permesso oltre al modulo). Lo strumento `query_oncall` chiede di vedere o gestire gli allarmi o la reperibilità (un lavoratore non lo usa) e dà il prossimo cambio solo a chi gestisce gli allarmi o la reperibilità (come le consegne e la pagina); `query_oncall_gaps` solo «gestire la reperibilità», come i turni calcolati dei gruppi. L'AI non cambia mai la reperibilità: dalla revisione nemmeno una lettura scrive lo stato della rotazione.
  - **Opzioni**: A) Così (applicato). B) `query_oncall` a chiunque, come oggi l'endpoint della Centrale. C) Anche `query_oncall` solo a chi gestisce la reperibilità.
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L4-3** · Assistente AI · Memoria breve della conversazione — Lato server, per sessione, 6 domande (mai le risposte), cancellata all'uscita
  - **Contesto**: Lotto 4, rivisto il 02/12/2026. La memoria (ultime N domande, Parametro della piattaforma «ai.memoria_turni», iniziale 6, 0 = spenta) sta nel DB (`app.ai_conversations`, RLS, pulizia) legata alla sessione: un nuovo accesso parte senza memoria, l'uscita e la fine di un'impersonazione la cancellano, l'anonimizzazione GDPR pure; i testi sono senza email, telefoni e coordinate. Si ricordano solo le domande (assistente) e le richieste (agente), mai le risposte: una risposta può contenere dati letti, anche sulla salute, e testi che ripresentati al modello fuori dai dati potrebbe prendere per istruzioni. Al posto della risposta il server scrive un segnaposto; per l'agente l'elenco delle azioni già fatte (così non ripete una scrittura). Ogni domanda è segnata se fatta con un fornitore esterno: a un fornitore esterno si ripresentano solo quelle (art. 9 anche se il fornitore cambia a metà sessione). L'alternativa nel browser (sessionStorage) non garantiva la cancellazione all'uscita né il controllo sul contenuto. Nota per le prove: i finti fornitori delle suite che cercavano i comandi di prova in tutta la richiesta ora guardano solo l'ultima domanda.
  - **Opzioni**: A) Server, per sessione, 6 domande senza risposte (applicato). B) Più breve (es. 3) o spenta di base. C) Ricordare anche le risposte, dentro <dati>, solo con un server interno (più contesto, più dati in conversazione).
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L4-4** · Assistente AI · Dati letti senza AI come punto di partenza — L'assistente manda al fornitore anche la risposta calcolata
  - **Contesto**: Lotto 4. Per non perdere le risposte di prima (check-in scaduti, ultimo allarme, ordini attivi) e per rispondere più in fretta, quando la domanda corrisponde a un ambito noto il sistema calcola i dati senza AI e li passa al modello insieme alla domanda; il modello può leggere altro con gli strumenti. Con un fornitore esterno i dati calcolati non contengono allarmi che possono rivelare dati sulla salute né l'esito scritto a mano. Le fonti della risposta comprendono quei dati.
  - **Opzioni**: A) Così (applicato). B) Solo gli strumenti scelti dal modello (più lento con il server interno, che ragiona a lungo).
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L4-5** · Assistente AI · Nome del fornitore in testa al pannello — Fissato all'apertura della console
  - **Contesto**: Lotto 4. L'etichetta in testa al pannello (es. «OpenAI · sola lettura») è quella dell'apertura della console: se l'amministratore spegne l'assistente con la console aperta, la testata resta uguale fino al ricaricamento, mentre ogni risposta dice da chi viene («calcolata senza AI»).
  - **Opzioni**: A) Così (applicato). B) Aggiornare la testata a ogni risposta.
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L5-1** · Assistente AI · Nota di lavoro strutturata e art. 9 — Tutto il processo solo con un server AI interno, come lo smistamento
  - **Contesto**: Lotto 5 (02/12/2026). La nota di un operaio può dire «sono scivolato», «mi fa male la schiena», «il collega si è tagliato»: dati sulla salute (art. 9 GDPR) scritti liberamente, che nessun filtro di parole riconosce sempre. La proposta «mancato infortunio» nasce proprio da questi testi. I lotti 1-3 hanno tenuto fuori dai fornitori esterni gli allarmi sanitari e i testi liberi (AI-L3-7); il lotto 2 ha messo tutto il processo delle consegne sotto la regola art. 9 (AI-L2-2). Oggi acme e idealverde usano il server interno (che però non trascrive l'audio: la strutturazione parte dal testo scritto o dettato con il browser).
  - **Opzioni**: A) Tutto il processo solo con un server AI interno; con un fornitore esterno spento e non attivabile, con il motivo; nota, ore e mancato infortunio sempre a mano (applicato, più prudente). B) Con un fornitore esterno consentito, con un filtro di parole sulla salute che blocca le note sospette (rischio di note sanitarie non riconosciute). C) Con un fornitore esterno solo diario e ore, senza la proposta di mancato infortunio (la nota resta comunque testo libero).
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L5-2** · Interventi · «Intervento da testo o email» con un fornitore esterno — Il testo del cliente parte, salvo se contiene parole sulla salute
  - **Contesto**: Lotto 5. L'email di un cliente parla di lavoro (potature, guasti, sopralluoghi), non della salute dei lavoratori: per questo il processo è consentito anche con un fornitore esterno (dati personali con l'avviso privacy). Email e telefoni non partono mai (li legge il sistema). Se il testo contiene parole sulla salute (infortunio, ferito, malore, pronto soccorso, «si è fatto male»…) con un fornitore esterno non parte nulla e la pagina lo dice. Sono escluse di proposito parole comuni nel lavoro del verde e negli impianti («caduta rami», «malattia delle piante», «ricovero attrezzi», «feritoia»): un testo sanitario scritto in altro modo potrebbe passare.
  - **Opzioni**: A) Filtro di parole con un fornitore esterno (applicato). B) Tutto il processo solo con un server interno (come la nota strutturata). C) Nessun filtro (le email dei clienti non sono dati dei lavoratori).
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L5-3** · Interventi · Brief dell'intervento con un fornitore esterno — Le note di lavoro partono (minimizzate), i mancati infortuni no
  - **Contesto**: Lotto 5. Il brief (lotto 1) manda al fornitore le ultime note di lavoro dell'intervento, senza email, telefoni e coordinate. Dal lotto 5 sull'intervento possono esserci anche segnalazioni di mancato infortunio, che possono descrivere un infortunio sfiorato: con un fornitore esterno non partono e la risposta dice quante sono state escluse. Le note normali restano testo libero scritto dagli operai (la regola AI-L3-7 del rapporto sull'allarme esclude invece tutti i testi liberi).
  - **Opzioni**: A) Così (applicato). B) Con un fornitore esterno nessun testo libero nel brief (solo titolo, cliente, tipo, appuntamento, checklist). C) Tutto, mancati infortuni compresi.
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L5-4** · Interventi · Mancati infortuni: dove stanno, chi li legge, chi viene avvisato — Voce del diario, pagina in sola lettura, nessun avviso
  - **Contesto**: Lotto 5. Non esisteva una segnalazione di mancato infortunio («near miss», D.Lgs 81/08: utile alla valutazione dei rischi). Ora è una voce del diario di lavoro con il tipo «mancato infortunio» (stessa conservazione, export e anonimizzazione GDPR del diario), scrivibile a mano o da una proposta dell'AI confermata dall'operaio. Non è un allarme: nessuno viene avvisato. La leggono in console (pagina «Mancati infortuni», ultimi 90 giorni) chi vede gli allarmi o tutti gli interventi, con le proprie sedi (sede dell'intervento collegato; senza intervento la vedono tutti). Non ci sono presa visione, azioni correttive né chiusura.
  - **Opzioni**: A) Così (applicato). B) In più un avviso al responsabile della sicurezza (console o email), mai sulla catena di allarme. C) Un registro dei mancati infortuni con presa visione, azioni correttive e chiusura (lotto a parte).
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L5-5** · Interventi · Ore dalla nota di lavoro — Vanno nei minuti lavorati dell'intervento, non nel consuntivo
  - **Contesto**: Lotto 5. «Ho lavorato due ore e mezza» diventa una proposta sull'intervento (scelto dall'operaio o indicato dall'AI tra i suoi interventi aperti): i minuti della nota, modificabili, si AGGIUNGONO a quelli già registrati con il rapporto dell'intervento (revisione del 03/12: la somma la fa il server in un'unica scrittura, prima il totale calcolato nell'app poteva cancellare i minuti salvati nel frattempo da un collega). Da lì «Genera consuntivo dall'intervento» porta le ore nel consuntivo. Senza un intervento aperto le ore non si salvano.
  - **Opzioni**: A) Minuti dell'intervento (applicato). B) Anche una riga del consuntivo quando il modulo consuntivi è attivo. C) Ore senza intervento nel registro ore del giorno.
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L5-6** · Interventi · Sede alla creazione di un intervento — Chi pianifica solo alcune sedi crea interventi solo lì
  - **Contesto**: Lotto 5. Abbinando le sedi della proposta dell'AI con le sedi di chi pianifica è emerso che `POST /api/orders` non controllava la sede: un pianificatore limitato a Magazzino Nord poteva creare un intervento a Deposito Sud (assegnazione, annullamento e modifica erano già limitati, CA-05). Ora la creazione risponde 403 per una sede che la persona non gestisce. Gli interventi senza sede restano consentiti.
  - **Opzioni**: A) Rifiuto (applicato, coerente con CA-05). B) Consentito con un avviso.
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L5-7** · Interventi · Data desiderata dal cliente — Scritta nelle istruzioni, non diventa l'appuntamento
  - **Contesto**: Lotto 5. La data che il cliente chiede («domani mattina») è un desiderio, non un appuntamento confermato: va nelle istruzioni e nel riquadro della proposta; il pulsante «Metti come inizio» la copia nell'orario (alle 8:00 se manca l'ora). Senza orario l'intervento finisce in «Da pianificare».
  - **Opzioni**: A) Così (applicato). B) Compilare subito l'inizio con la data desiderata.
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L5-8** · Interventi · Parole sulla salute dentro nomi e indirizzi — Non contano se il nome è registrato e scritto per intero; un nome di una parola resta bloccato
  - **Contesto**: Revisione del lotto 5 (03/12/2026). Con un fornitore esterno il filtro di parole di «Intervento da testo o email» bloccava testi innocui: il cliente «Studio Medico Bianchi», la sede in «via dell'Ospedale 5», il comune di Medicina, «Farmacia…» no (non è nell'elenco). Ora le parole che stanno dentro un nome di almeno due parole delle anagrafiche dell'azienda (clienti, sedi, indirizzi delle sedi, anche senza civico) scritto per intero nel testo non contano. Restano bloccati: un nome di una parola sola («Medicina», «Ospedale» come nome di un cliente), un nome scritto in modo diverso («Studio Bianchi medico»), un indirizzo che non è in anagrafica («via dell'Ospedale» di un cliente nuovo). Il messaggio dice la parola trovata e come evitarlo (scrivere il nome come in anagrafica, togliere la parte, compilare a mano). Il filtro resta prudente: un testo sanitario scritto senza le parole note può passare (AI-L5-2).
  - **Opzioni**: A) Così (applicato). B) Anche i nomi di una parola e i comuni (più falsi negativi: «a Medicina» lascerebbe passare «ha preso una medicina»). C) Un elenco di eccezioni scritto dall'amministratore. D) Tutto il processo solo con un server interno (AI-L5-2 B).
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L5-9** · Assistente AI · Dettatura con l'AI e fornitore esterno — Spenta per l'intervento da testo, la nota strutturata e il mancato infortunio; il «Diario vocale» di sempre resta
  - **Contesto**: Revisione del lotto 5. Con «Detta (AI)» al fornitore va l'AUDIO così com'è, prima di ogni filtro: email e telefoni detti a voce, e nelle note dal campo anche infortuni o malori. Per «Intervento da testo o email» e per la nota strutturata o il mancato infortunio la trascrizione ora si usa solo con un server AI interno (contesto esplicito nella richiesta, il core rifiuta con il motivo; la pagina spegne il pulsante con il motivo; resta la dettatura del browser). La nota di lavoro di sempre («Diario vocale», attivo dal lotto 0 con l'avviso privacy) resta consentita anche con un fornitore esterno, come prima: una nota di lavoro può comunque parlare di salute (AI-L5-1). Nota: la dettatura del browser (Chrome) usa il servizio di riconoscimento vocale del browser, fuori dal controllo di YW.
  - **Opzioni**: A) Così (applicato, non cambia il «Diario vocale» di sempre). B) Con un fornitore esterno anche il «Diario vocale» spento (coerente con AI-L5-1: tutte le note dal campo solo in sede). C) Consentita ovunque con l'avviso.
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L5-10** · Interventi · Nome del cliente e recapiti che non concordano — Il recapito sceglie solo tra i candidati per nome; in contrasto = «più di uno: scegli tu»
  - **Contesto**: Revisione del lotto 5. Prima un'email o un telefono uguali a quelli di un cliente vincevano sempre sul nome: un messaggio dell'amministratore di più condomini («scrivo per il Condominio Aurora» dall'email del Condominio Le Rose) diventava «trovato: Le Rose». Ora: nome uguale e recapito dello stesso cliente = trovato; nome uguale e recapito di un altro cliente = «più di uno» con entrambi; nome generico («Condominio») e recapito di uno dei candidati = trovato; più clienti con lo stesso recapito = decide il nome. Il referente indicato per nome (lo scrive l'AI) dà al massimo «da verificare» e rende «da verificare» anche un nome uguale se il referente è di un altro cliente.
  - **Opzioni**: A) Così (applicato). B) Il recapito vince sempre (prima). C) Il nome vince sempre, il recapito solo come nota.
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

- **AI-L5-11** · Interventi · Intervento della voce di diario e del mancato infortunio proposti dall'AI — Solo l'intervento scelto dall'operaio, mai quello riconosciuto dall'AI
  - **Contesto**: Giro cliccato del 03/12/2026. Nella nota strutturata l'AI indica a quale intervento si riferisce la nota (riferimento I1, I2…). Oggi quel riferimento vale solo per le ore (la tendina «Intervento» delle ore parte da lì e l'operaio la può cambiare). La voce di diario e il mancato infortunio si collegano solo all'intervento scelto dall'operaio in «Collega a un intervento»: se non lo sceglie restano senza intervento. Un mancato infortunio senza intervento non ha sede e lo vedono tutti quelli che leggono i mancati infortuni (regola SL-6), non solo i responsabili della sede.
  - **Opzioni**: A) Così (applicato): il collegamento lo decide sempre l'operaio. B) Anche diario e mancato infortunio con una tendina «Intervento» che parte da quello riconosciuto dall'AI, modificabile prima della conferma (come le ore).
  - **Applicato nel frattempo**: A.
  - **Decisione PO**: —

### Console, superadmin e i18n

- **UI-06** · Console web · Librerie e servizi esterni — 11 script caricati da CDN pubblici senza integrity (SRI), più mappe e geocodifica da OpenStreetMap, contro la regola «self-contained»
  - **Contesto**: Rischio di supply chain: un CDN compromesso esegue codice in tutte le console, anche quella con i permessi di gestione allarmi. Con il CDN irraggiungibile (rete aziendale chiusa) la Centrale perde mappe ed export. Dal browser escono verso terzi posizioni e indirizzi, cioè dati personali dei lavoratori. La memoria di progetto ammette come uniche esterne AI e meteo.
  - **Opzioni**: A) Tutto in casa: librerie in /static/vendor, tile e geocodifica configurabili da Parametri con default «nessun servizio esterno» (più sicuro, coerente con self-contained). B) Restano i CDN con SRI obbligatorio e OSM dichiarato nell'informativa privacy come destinatario (più rapido). Default consigliato: A per le librerie subito; tile/geocodifica secondo la decisione PO.
  - **Applicato nel frattempo**: integrity (SRI) e crossorigin su tutte le librerie da CDN, controllo in CI (`qa/sri-check.sh`); SheetJS aggiornata a 0.20.3 e servita da `/vendor` (lotto AC, AC-10). A (lotto D5, 01/12/2026, nessuna migrazione): (1) tutte le librerie di console, app del lavoratore e superadmin (Leaflet 1.9.4 con immagini, markercluster 1.5.3, geoman 2.14.2, FullCalendar 6.1.15, jsPDF 2.5.1 + autotable 3.8.2, pdf.js 3.11.174 col suo worker, jsQR 1.4.0, ZXing 0.18.6) servite da `console/static/vendor/<libreria>/<versione>/`, scaricate una volta dallo stesso URL e verificate con l'SRI già nelle pagine (worker pdf.js e immagini Leaflet con l'hash pubblicato da cdnjs/jsdelivr), elenco con origine/licenza/sha384 in `vendor/SOURCES.txt`, `.gitattributes` senza conversione dei fine riga; CSP della console senza CDN (script/stili/font/worker solo 'self', niente più `img-src https:`); `qa/sri-check.sh` ora ricalcola gli hash dei file serviti e fallisce su CDN o servizi di mappe cablati; i service worker non intercettano più richieste verso altri server. (2) Parametri della PIATTAFORMA «Mappe e indirizzi», predefinito «nessun servizio esterno»: servizio delle mappe (https con {z}/{x}/{y}, niente {s}), crediti, servizio di ricerca indirizzi compatibile Nominatim, link «Apri in mappa» ({lat}/{lon}); solo https con server semplice (niente credenziali né parole extra). Senza servizio: mappe su sfondo neutro a griglia con nota e scala; «Trova sulla mappa dall'indirizzo» e «Mostra indirizzo» spenti con spiegazione; «Copia coordinate» al posto di «Apri in mappa» (Centrale e dispositivi). Il core espone `GET /api/map-services` (pubblico, nessun dato del tenant); il server della console lo legge all'avvio e ogni 10 s e mette nella CSP solo quei server (img-src: mappe; connect-src: indirizzi e mappe). Informativa: `docs/gdpr-privacy-audit.md` § Librerie, mappe e ricerca indirizzi. Prova: `qa/console-po-e2e.sh` (sezioni UI-06), giro cliccato (predefinito: mappe neutre, pulsanti spenti, nessuna richiesta esterna; servizi finti intercettati: tessere, ricerca e «Apri in mappa» funzionano, un server non impostato è bloccato dalla CSP; app del lavoratore). Review D5 (01/12/2026, nessuna migrazione): anche «Naviga» e «Apri il percorso della giornata» dell'app del lavoratore non aprono più Google Maps cablato: nuovi parametri della piattaforma «Pulsante Naviga dell'app del lavoratore» (`mappe.navigazione_url`, {lat}/{lon}) e «Percorso della giornata» (`mappe.percorso_url`, {tappe}), predefinito nessuno = pulsanti assenti e «Copia le coordinate del luogo» nella scheda; `qa/sri-check.sh` blocca anche Google/Apple Maps cablati. `GET /api/map-services` pubblico dà solo le origini per la CSP; gli indirizzi completi (anche con una chiave d'accesso) su `GET /api/map-services/config`, solo con sessione; aiuto dei parametri con l'avviso sulle chiavi. Restano con un link Google Maps i testi SMS/voce dell'escalation (posizione dell'allarme per il reperibile, `oncall.rs`): testo, nessuna connessione; da decidere a parte. Prove: `qa/console-po-e2e.sh` (35/35), `qa/myday-e2e.sh` (16/16), giro cliccato (app del lavoratore senza e con navigatore, console prima/dopo l'accesso).
  - **Decisione PO**: A) 30/11/2026: tutto in casa: librerie dal server; mappe e ricerca indirizzi configurabili in Parametri con predefinito «nessun servizio esterno».

- **UI-11** · Centrale allarmi · Popup e suono di nuovo allarme — Allarme in console: un solo bip di 0,8 s, muto finché l'operatore non clicca (anche dopo un ricaricamento automatico), finestra chiudibile cliccando fuori, nessuna notifica di sistema né annuncio accessibile
  - **Contesto**: In una sala controllo con la console in secondo piano o dopo un ricaricamento, un SOS o un uomo a terra può passare inosservato: un bip singolo o nessun suono, e un clic accidentale chiude la finestra.
  - **Opzioni**: A) Suono ripetuto fino alla presa in carico per i salva-vita, popup non chiudibile cliccando fuori, banner «audio disattivato» (più sicuro, default consigliato). B) Comportamento attuale (bip singolo) più notifica di sistema e banner audio, per postazioni che non sono una sala controllo.
  - **Applicato nel frattempo**: A (lotto D5, 01/12/2026, nessuna migrazione): per SOS, uomo a terra, immobilità, check-in mancato e perdita di contatto il suono si ripete ogni N secondi (nuovo parametro dell'azienda «Suono dell'allarme salva-vita in console: ripetizione», 3-60 s, predefinito 10, non spegnibile; arriva alla console in `/api/me`) finché qualcuno non prende in carico: si ferma sull'evento live `incident_ack`/`incident_closed` da qualsiasi postazione, app o risposta all'avviso, e con un controllo della lista allarmi ogni 20 s (eventi persi). «Prendi in carico tutti» e «Chiudi tutti» ora pubblicano un evento live per ogni allarme (prima nessuno: le altre console non lo sapevano), così come la chiusura automatica del monitor heartbeat. Popup con un salva-vita in corso non chiudibile cliccando fuori (Chiudi/Vai alla Centrale sì, il suono continua), nota «il suono si ripete…», pulsante «Prendi in carico» su ogni salva-vita, «✓ preso in carico» sulla riga; `role=alertdialog` e `aria-live`. Dopo un ricaricamento con un salva-vita ancora aperto popup e suono ripartono. Banner «🔇 Audio disattivato — clicca per attivare» finché il browser tiene l'audio sospeso (anche dopo un ricaricamento automatico). Altri allarmi: un solo bip, clic fuori chiude. Prova: `qa/console-po-e2e.sh` (sezione UI-11: parametro, eventi live per ack singolo, ack-all, close-all), giro cliccato (banner, popup non chiudibile, 3 squilli in 7 s con ripetizione 3 s, stop alla presa in carico da un'altra sessione, bip singolo per un allarme non salva-vita, ripresa dopo ricaricamento, «Prendi in carico» dal popup). Nota sul giro cliccato: Chrome headless non applica la regola autoplay al Web Audio, quindi il blocco è stato riprodotto con uno script di prova (contesto audio sospeso finché non c'è un clic vero); con Chrome a finestra il blocco è quello reale del browser. Notifica di sistema (Notification API) non fatta: non chiesta dalla decisione A. Review D5 (01/12/2026): «Prendi in carico tutti» e «Chiudi tutti» mandano UN evento live con l'elenco degli allarmi (`incident_ids`, blocchi da 100 per il limite di pg_notify) invece di uno per allarme: il canale live è unico per tutte le aziende e mille eventi in fila facevano perdere il passo a tutte le console (resync generale, allarmi nuovi in ritardo); per l'operatore ristretto a delle sedi una sola query per blocco e solo i suoi allarmi; canale portato a 1024. Prove: `qa/console-po-e2e.sh` (150 allarmi = 2 eventi; operatore ristretto), unità `api::bulk_event_tests`, giro cliccato (2 salva-vita che suonano, «Prendi in carico tutti» da un'altra postazione li ferma).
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

- **UX-F2-1** · Pianificazione e Reperibilità · Due «reperibilità» e due «assenze» — In Pianificazione → Turni ci sono le schede «Reperibilità» (finestre `oncall`) e «Assenze» (ferie e indisponibilità che bloccano i turni); in Sicurezza → Reperibilità ci sono rotazioni dei gruppi di escalation e «Assenze e sostituzioni» (chi sostituisce un reperibile nella rotazione). Sono dati diversi con lo stesso nome.
  - **Contesto**: Studio UI/UX (01/12/2026, fase 2): ogni oggetto deve avere una sola casa. Oggi un'assenza registrata in Turni non toglie la persona dalla rotazione degli allarmi, e una sostituzione in Reperibilità non blocca i turni di lavoro: chi le compila deve farlo due volte.
  - **Opzioni**: A) Una sola fonte: l'assenza registrata in Turni toglie la persona anche dalla rotazione e propone il sostituto; la scheda «Reperibilità» di Turni diventa una vista della rotazione dei gruppi di escalation (più coerente, richiede lavoro sul core). B) Restano separate, con nomi diversi («Finestre di reperibilità per i turni» / «Sostituzioni nella rotazione») e i rimandi reciproci.
  - **Applicato nel frattempo**: B (rimandi reciproci in entrambe le pagine, ramo `feat/ux-fase0`).
  - **Decisione PO**: —

- **UX-F3-1** · Centrale · Avvisi al reperibile sul telefono — Con la console aperta sul telefono, a schermo bloccato o con la scheda in secondo piano il browser sospende il flusso live: il reperibile riceve gli allarmi solo via SMS e chiamata.
  - **Contesto**: Studio UI/UX fase 3. La regola del prodotto (30/11/2026) ammette le notifiche push del telefono SOLO per il «Stai bene?» del lavoratore, perché passano da servizi esterni (Google, Apple, Mozilla).
  - **Opzioni**: A) Estendere l'eccezione: push «Nuovo allarme» al reperibile di turno, solo codice e riferimento breve, nessun dato personale (come il «Stai bene?»). B) Nessuna push: restano SMS e chiamate della catena di avviso; in console il suono e il popup quando la pagina è aperta.
  - **Applicato nel frattempo**: B (nessuna push nuova).
  - **Decisione PO**: —
