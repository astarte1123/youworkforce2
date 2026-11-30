# IoT industriale nativo (YouWorkforce)

Il modulo **`iot`** ("Dispositivi e IoT industriale") è la piattaforma IoT **nativa** di YW:
offre tutte le funzioni IoT industriali **senza alcun server
esterno** (coerente con la direzione self-contained; integrazioni esterne solo AI e, per il meteo, MET Norway).

## Cosa copre (nativo)

- **Inventario dispositivi** (core): censimento, onboarding, token di ingest, sede, assegnatario.
- **Telemetria time-series** (`device_telemetry`): storico per chiave/periodo.
- **Normalizzazione dati** (Fase 1): metriche **canoniche** (`iot_metrics`: temperature/energy/level/…
  con unità) + **mappa per-device** (`device_metric_map`: chiave grezza → metrica + trasformazione
  lineare `scala·x+offset`). All'ingest ogni valore mappato viene salvato anche con metrica+unità e
  le soglie si valutano sulle **chiavi canoniche** (una regola su `temperature` scatta a prescindere
  da come il device nomina il valore: `t`/`temp`/…). Senza mappa il dato resta grezzo (retro-compat).
- **Attributi** (`device_attributes`): `client` (dal device), `shared` (config verso il device),
  `server` (interni).
- **Comandi / RPC** (`iot_commands`): consegna diretta (edge Teltonika) o in coda (il device fa pull).
- **Soglie → alert IoT** (Fase 3): le regole sensori (`sensor_rules`) valutate sulla telemetria
  alzano un **alert IoT** in **vista separata** (`iot_alerts`, non la Centrale sicurezza). In
  **coesistenza** col modulo Lone Worker la soglia alza **anche** un incidente di sicurezza
  (centrale + escalation); un tenant puramente IoT resta nel solo mondo alert. **Eccezione
  salva-vita (IO-22, decisione PO 30/11/2026)**: una regola con evento `man_down` apre **sempre**
  l'incidente con escalation, anche senza Lone Worker (`persist_telemetry`: `LIFE_SAFETY` oppure
  modulo `loneworker`). Per questo la regola si accetta solo se il tenant ha una **catena di
  escalation** (`api::life_rule_chain_ok`: `tenant_oncall_cfg.default_group_id` oppure
  `alarm_routing` per quell'etype): creazione/modifica rifiutate con 400 e messaggio chiaro;
  blueprint e scenari saltano la regola e lo dicono in `rules_skipped`. L'agente AI non crea mai
  regole `man_down` (IO-6).
- **Ambito e gravità delle regole** (IO-1, mig `0138`): ogni regola vale per **tutti i dispositivi**
  del tenant (default, come prima) oppure per **un dispositivo**, **un modello**, **una sede** o
  **uno scenario** (`scope_kind` `tenant|device|model|site|scenario` + `scope_ref`, validato). Il
  motore valuta **tutte** le regole applicabili e tiene la **più grave** (uomo a terra > sensore
  critico > perdita alimentazione > batteria critica > telemetria); a parità vince la prima per
  ordinamento. Prima contava solo la prima regola che scattava: una «telemetria» poteva nascondere
  una «critica» sulla stessa metrica. L'alert riporta soglia ed etichetta della regola che ha
  deciso. Una regola **«telemetria» non apre alert** (registra solo il dato). Le regole degli
  scenari restano di tenant (decisione PO IO-40 = B): prima di applicare uno scenario il superadmin
  vede i dispositivi **reali** coinvolti (`GET /api/superadmin/tenants/:id/scenarios/:code/impact`:
  dispositivi non demo che hanno telemetria su una metrica delle regole dello scenario, o la
  portano nel payload degli eventi `/api/ingest` degli ultimi 30 giorni (badge, app: anche lì le
  regole alzano l'evento a critico), più i sensori IoT senza quella telemetria) e conferma; `POST …/scenarios` e `…/scenarios/bulk`
  rispondono **409** se ci sono dispositivi reali e manca `confirm_real:true`. Prove: `api::sensor_rule_scope_tests` (4) e
  `qa/sensor-rule-scope-e2e.sh` **12/12**.
- **Alert IoT in vista separata** (Fase 3, vedi sotto): soglia / offline / ripristino, con ciclo
  di vita proprio (aperto → preso in carico → chiuso) e **watchdog offline** nativo.
- **Monitoraggio flotta** (Fase 4, vedi sotto): stato online/offline, ultimi valori canonici,
  tendenza (sparkline) e alert aperti per dispositivo, in un colpo d'occhio.
- **Catalogo sensori reali** (Fase 5, vedi sotto): archetipi di sensori industriali (CO₂, temperatura,
  livello, energia, porta, conteggio…) agganciati ai blueprint; si attiva "per modello" e il lavoro
  si deriva da sé.
- **Blueprint / attivazione zero-touch** (Fase 2): l'admin sceglie *che lavoro* deve fare il device
  (`iot_blueprints`: catena del freddo, livello serbatoio, energia, qualità aria, varchi, conteggio,
  ambiente LoRaWAN) e `POST /api/iot/activate` configura TUTTO da solo — device + token device-bound
  + mappa di normalizzazione + soglie di default — e restituisce le **istruzioni di collegamento** per
  il protocollo (HTTP / MQTT / LoRaWAN). "Quale device per quale lavoro; il resto si sistema."
  Le soglie di default valgono per il **dispositivo attivato** (ambito «dispositivo», audit
  30/11/2026, IO-20: prima erano create per tutta l'azienda). Campioni ripetuti sopra soglia dello
  stesso sensore aprono **un solo** allarme di sicurezza (correlazione per dispositivo, metrica e
  tipo; gli altri in cronologia, IO-21).
- **Protocolli di ingest**: HTTP nativo (`/api/ingress/telemetry`), webhook **LoRaWAN/TTN**
  (`/api/ingress/lorawan`, payload decodificato → stessa pipeline), **MQTT nativo** (broker YW
  su TCP 1883, vedi sotto). Tutti confluiscono nella stessa pipeline `persist_telemetry`.
- **Scenari/Dashboard IoT**: casi d'uso applicabili per tenant.

## API native

| Scopo | Endpoint |
|---|---|
| Ingest telemetria | `POST /api/ingress/telemetry` con intestazione `x-ingest-token: …` (`?id=…` se il token non è legato a un dispositivo) body `{ts?, values:{k:v}, attributes?:{} }`. `?token=` resta accettato per i dispositivi già configurati, ma il segreto finisce nei log: le istruzioni di attivazione usano l'intestazione (IO-25) |
| Pull device (config+comandi) | `GET /api/ingress/pull` (intestazione `x-ingest-token`) → `{shared, commands, ack_url}`; i comandi consegnati passano a `sent` («inviato, non confermato»), quelli scaduti non si consegnano (IO-33) |
| Conferma comandi | `POST /api/ingress/ack` (intestazione `x-ingest-token`) `{ids:[…], result?, ok?}` → `acked` («confermato dal dispositivo») o `error` con `ok:false`; vale solo per i comandi di quel dispositivo (IO-33) |
| Storico telemetria | `GET /api/iot/devices/:id/telemetry?key=&from=&to=&limit=` |
| Ultimi valori | `GET /api/iot/devices/:id/telemetry/latest` (include `metric`+`unit`) |
| Metriche canoniche | `GET /api/iot/metrics` (catalogo con etichetta IT + unità) |
| Mappa normalizzazione | `GET/PUT /api/iot/devices/:id/map` (`{rows:[{raw_key,metric,scale?,offset?}]}`) |
| Attributi | `GET/POST /api/iot/devices/:id/attributes` (`{scope, values}`) |
| Comando/RPC | `POST /api/iot/devices/:id/command` (`{method, params?}`) · `GET …/commands` |
| Soglie | `GET/POST /api/sensor-rules` · `POST /api/sensor-rules/:id` (modifica) · `DELETE …/:id` — regole metric/op/threshold/etype + ambito (`scope_kind`/`scope_ref`, `scope_label` leggibile), riga cliccabile = modifica |
| Blueprint (lavori) | `GET /api/iot/blueprints` (ogni blueprint include i `models` reali consigliati) |
| Catalogo modelli | `GET /api/catalog/devices?scope=iot` (o `safety`) — include `blueprint` + `capabilities`; `scope=iot` ritorna solo sensori |
| Attivazione zero-touch | `POST /api/iot/activate` (`{blueprint? | model_code?, external_id, label?}`) → device+token+mappa+soglie+istruzioni |
| Webhook LoRaWAN/TTN | `POST /api/ingress/lorawan` con intestazione `x-ingest-token: …` (uplink con payload decodificato). `?token=` resta accettato per i webhook già configurati, ma il segreto finisce nei log: le istruzioni di attivazione usano l'intestazione (IO-13, GP-20) |
| Broker MQTT nativo | TCP **1883** (in chiaro) e/o **8883** (TLS) · PUBLISH su `yw/{tid}/{ext}/telemetry` · SUBSCRIBE a `yw/{tid}/{ext}/command` |
| Alert IoT (lista) | `GET /api/iot/alerts?state=&device=&severity=` · `GET /api/iot/alerts/summary` |
| Alert IoT (azioni) | `POST /api/iot/alerts/:id/ack` · `POST /api/iot/alerts/:id/close` |
| Monitoraggio flotta | `GET /api/iot/monitor` (stato online/offline + ultimi valori + trend + alert) |

## Alert IoT in vista separata (Fase 3)

Gli alert di **processo IoT** vivono in `app.iot_alerts`, **separati** dagli incidenti di sicurezza
del lavoratore (SOS/man down + escalation): un tenant puramente IoT li gestisce senza toccare il
mondo sicurezza. In console: menu **IoT Dashboard → Alert IoT** (notifica nativa live via SSE).

- **Tipi** (`kind`): `soglia` (regola sensori superata), `offline` (device muto oltre la soglia),
  `ripristino` (device tornato online).
- **Gravità** (`severity`): `critical` (`*_critico`, ogni etype salva-vita o critico — `man_down`,
  `sensore_critico`, `batteria_critica`, `perdita_alimentazione`…), `warning` (batteria bassa,
  offline, generico), `info` (ripristino/telemetria). IO-22: l'uomo a terra da regola sensori è
  «Critico» e apre sempre l'allarme con escalation, anche senza Lone Worker.
- **Ciclo di vita**: `aperto` → `preso_in_carico` (ack) → `chiuso`. Anti-spam: mentre un alert è
  aperto, nuove osservazioni ne incrementano le occorrenze senza duplicarlo né ri-notificare.
  Vale per l'**alert IoT**; l'allarme di sicurezza in coesistenza con Lone Worker ha una sua
  correlazione per dispositivo, metrica e tipo (IO-21).
- **Rientro** (IO-39, decisione PO 30/11/2026, mig `0187`): per ogni alert di soglia aperto la cui
  metrica arriva nel campione e **nessuna** regola nel suo ambito scatta su quella metrica
  (`api::breached_metrics`), `normal_streak` sale di 1; un campione ancora fuori soglia lo azzera.
  Conta solo il campione **più recente** del dispositivo (stessa regola di IO-30): misure arretrate
  (buffer di un gateway) non incrementano né azzerano il conteggio, quindi non chiudono come
  «rientrato» un alert il cui ultimo valore è ancora fuori soglia.
  Raggiunto il parametro del tenant `iot.rientro_campioni` (predefinito 3, 0 = mai) l'alert passa a
  `chiuso` con `closed_by='sistema:rientrato'` (console: «rientrato»), voce `rientrato` in
  cronologia ed evento SSE `iot_alert_update` con `rientrato:true`. Il superamento successivo apre
  un alert **nuovo** (l'indice unico vale solo sugli alert non chiusi) con il suo evento SSE
  `iot_alert`. **Cronologia**: `app.iot_alert_events` (aperto, preso_in_carico con l'autore,
  rientrato, chiuso), restituita come `events` da `GET /api/iot/alerts`. L'anonimizzazione GDPR
  sostituisce l'email della persona in `iot_alert_events.actor` e in `iot_alerts.ack_by/closed_by`.
  **Un solo alert aperto per dispositivo, tipo e metrica** è garantito dal database (indice unico
  parziale `iot_alerts_open_uniq`, mig `0182`, IO-34): prima il controllo era una lettura seguita da
  una scrittura e due campioni insieme aprivano due alert con due notifiche. La migrazione ha unito
  i doppioni già presenti (occorrenze sommate, gli altri chiusi con «sistema: doppione unito»).
- **Testo leggibile** (IO-36): la console compone il messaggio dai dati dell'alert, con nome e
  unità della metrica dal catalogo (es. «Temperatura: 20 °C, limite 8 °C», «Nessun dato da
  2 ore (limite 15 minuti)», «Mai collegato»). L'etichetta scritta da chi ha creato la regola si
  salva a parte (`label`) e resta la prima riga. Il campo `message` resta per compatibilità.
- **Watchdog offline**: per-device `offline_after_s` (impostato dal blueprint all'attivazione);
  i sensori IoT senza una soglia propria usano la **soglia predefinita dell'azienda** (Parametri →
  Sensori IoT, `iot.silenzio_predefinito_min`, predefinito 60 minuti, 0 = nessun avviso; IO-35).
  Anche un sensore **mai collegato** (attivato ma senza nessun dato, ad esempio con il token
  sbagliato) apre l'alert «offline» dopo la soglia, contata dalla creazione (IO-29). Il worker
  confronta `last_telemetry_at` con l'orologio controllabile (coerente, pilotabile in test). Alla
  ripresa della telemetria l'alert offline si chiude e nasce un `ripristino`.
- **Orario della misura** (IO-30): `last_telemetry_at` non torna mai indietro. Un campione arretrato
  (buffer di un gateway, messaggi fuori ordine) entra nello storico ma non sposta l'ultimo contatto
  né gli ultimi valori, e chiude un alert offline solo se è recente (entro la soglia di silenzio).
  L'allarme di sicurezza in coesistenza porta l'orario della misura (`origin_ts`), così si attribuisce
  al lavoratore che indossava il dispositivo in quel momento. Un orario oltre la tolleranza nel
  futuro (Parametri della piattaforma, `dispositivi.orologio_anticipo_s`, 120 s) vale come ora di
  arrivo (IO-10).
- **Notifica nativa**: evento SSE `iot_alert` (nessun YWAlert: self-contained). Il record in
  `iot_alerts` è il registro persistente consultabile dalla vista.
- **Coesistenza**: con Lone Worker attivo la soglia alza **anche** l'incidente di sicurezza (bridge
  in `persist_telemetry`), così i due perimetri restano autonomi ma collaborano.

## Monitoraggio IoT (Fase 4)

`GET /api/iot/monitor` dà l'overview della flotta IoT in una chiamata; in console: menu
**IoT Dashboard → Monitoraggio IoT**.

- **Stato online/offline** per device: `online` = `last_telemetry_at` entro `offline_after_s`,
  oppure entro la soglia predefinita dell'azienda (la **stessa del watchdog**, IO-35: prima qui
  valeva 1 ora fissa e il watchdog non avvisava mai). Con soglia predefinita 0 e nessuna soglia
  propria il sensore è segnalato «nessun controllo di silenzio impostato» (`has_watchdog:false`).
  Campi `silence_after_s` (soglia effettiva) e `summary.silence_default_s`. Orologio controllabile.
- **Ultimi valori canonici**: una riga per metrica (etichetta + unità dal catalogo `iot_metrics`),
  ordinate per categoria.
- **Tendenza**: `spark` = ultimi 24 punti numerici della metrica primaria (sparkline in console).
- **Alert aperti** per device + **riepilogo** flotta (totali / online / offline / senza watchdog /
  alert aperti).
- Aggiornamento **live** via SSE (telemetria e alert).

## Chi vede i dati IoT (IO-26 / IO-27, audit 30/11/2026)

- Alert IoT (lista e riepilogo), Monitoraggio IoT, regole sensori e cruscotti degli scenari
  richiedono uno dei permessi **gestione IoT** (`iot.manage`), **vedere gli allarmi**
  (`incidents.view`) o **vedere la configurazione** (`config.view`). Il lavoratore (solo lavoro
  personale) riceve 403 e non ha voci di menu dei cruscotti. Prima bastava essere collegati.
- Lo storico dei comandi di un dispositivo (con i parametri) richiede `devices.manage` o `iot.manage`.
- **Sedi**: chi è assegnato a delle sedi vede solo alert, sensori e comandi dei dispositivi di
  quelle sedi (i dispositivi senza sede restano visibili, come per gli allarmi). Il cruscotto di uno
  scenario non è ancora filtrato per sede (dati per lo più dimostrativi).
- **Analisi AI dello scenario**: richiede `iot.manage` o `config.view` e passa dall'interruttore AI
  dell'azienda (funzione «Analisi dei cruscotti IoT», `scenario_analysis`). Poiché manda al provider
  valori, posizioni dei dispositivi e allarmi, che in alcuni scenari riguardano persone, parte
  **spenta** e si accende con la conferma privacy dell'amministratore. Prima la usava chiunque,
  anche con le funzioni AI spente.

## Conservazione dei dati IoT (IO-28)

Con «Conservazione dei dati» impostata (Parametri → Privacy, `privacy.retention_days`) la pulizia
cancella anche, oltre il limite: le misure dei sensori (`device_telemetry`), gli alert IoT chiusi e
i comandi ai dispositivi già conclusi (mai quelli ancora in coda). Prima restavano per sempre. Gira
da sola ogni ora circa; da Privacy e audit → «Applica adesso» (`POST /api/gdpr/retention/run`,
permesso `gdpr.manage`) la si applica subito, con il conteggio di cosa è stato cancellato.

## Catalogo sensori reali (Fase 5)

Il catalogo `device_models` non è più solo tracker GPS: include **archetipi di sensori industriali**
(category `sensore`) con protocollo IoT (LoRaWAN / MQTT / HTTP), `capabilities` = **metriche
canoniche** misurate, e una colonna **`blueprint`** che li aggancia al profilo-lavoro.

- Esempi: Elsys ERS CO2 / Milesight AM103 → `air-quality`; Dragino LHT65 / Elsys ERS → `cold-chain`;
  Milesight EM500-UDL / Dragino LDDS75 → `tank-level`; Milesight WS301 / Dragino LDS02 →
  `door-contact`; Shelly EM / Milesight CT101 → `energy-meter`; Milesight VS121 → `people-count`;
  più i generici MQTT/HTTP/LoRaWAN (senza blueprint, flessibili).
- **Attivazione per modello**: `POST /api/iot/activate {model_code, external_id}` **deriva il
  blueprint** dal modello (se non si passa `blueprint`), e configura device + normalizzazione +
  soglie + watchdog da sé. "Quale sensore per quale lavoro; il resto si sistema." Un modello
  generico senza blueprint richiede un `blueprint` esplicito (errore onesto 400 altrimenti).
- `GET /api/iot/blueprints` restituisce per ogni lavoro l'elenco dei **sensori consigliati**
  (`models`), così il picker "Attiva per un lavoro" propone l'hardware giusto. Il device salva
  `model_code` (visibile in catalogo/monitoraggio).

### Separazione netta dei cataloghi (per perimetro)

Il catalogo `device_models` è unico ma **segmentato per perimetro** via il parametro `scope`:

- `scope=iot` → **solo** sensori IoT (`category='sensore'`): è ciò che vede il percorso
  "Attiva per un lavoro".
- `scope=safety` → tracker di **Sicurezza Lavoratore / Lavoro sul campo**
  (`personale/smartphone/veicolo/asset`): è ciò che vede "Aggiungi dispositivo (guidato)".
- Il bucket `altro` (2174 modelli GPS generici) **non compare in elenco**: emerge
  **solo** quando si digita una ricerca testuale, così il catalogo curato non viene annegato.
  `GET /api/catalog/facets?scope=…` restituisce produttori/scopi coerenti col perimetro.

## Broker MQTT nativo (8883 cifrato; 1883 in chiaro solo se acceso)

Broker MQTT 3.1.1 **integrato** (nessun broker esterno). Il sensore si connette con l'**ingest
token come username** della CONNECT e:

- **pubblica** la telemetria JSON `{"values":{…}}` sul topic `yw/{tid}/{ext}/telemetry` → stessa
  normalizzazione + soglie + incidenti dell'HTTP (QoS 0 e 1 supportati; PUBACK sui QoS 1);
- **sottoscrive** `yw/{tid}/{ext}/command` per ricevere i comandi in coda (downlink): al momento
  della SUBSCRIBE il broker consegna i comandi `pending` non scaduti del device e li marca `sent`.

**Isolamento multi-tenant**: il tenant è sempre quello del token; se il topic porta un `{tid}`,
deve combaciare, altrimenti la PUBLISH viene scartata. Un token vincolato a un device deve
combaciare con l'`{ext}` del topic (difesa in profondità).

Perimetro volutamente ristretto (no QoS 2, no messaggi *retained*/persistenza, no *will*): copre
l'ingest dei sensori e il downlink dei comandi. Disattivabile con `YW_MQTT_PORT=off`.

**Robustezza e cifratura (IO-11, 25/11/2026).**
- **TLS**: con `YW_MQTT_TLS_CERT` e `YW_MQTT_TLS_KEY` (file PEM) si apre la porta cifrata
  `YW_MQTTS_PORT` (default **8883**). Così il token, che è lo username, non viaggia in chiaro.
- **Chiaro spento di base** (GP-20, decisione PO 30/11/2026): la porta 1883 (`YW_MQTT_PORT`) si
  apre solo con il parametro della piattaforma `mqtt.chiaro_attivo` = 1 (Parametri → Broker MQTT
  dei sensori) oppure, se il parametro non è salvato, con `YW_MQTT_PLAIN=on` (ripiego
  d'installazione: CI e `docker-compose.yml` di sviluppo). Un ciclo ogni 5 s apre o chiude il
  listener senza riavvio; i collegamenti in chiaro già aperti si chiudono al giro successivo.
  `YW_MQTT_PORT=off` la vieta sempre. Installazione di sviluppo locale: parametro a 1 (impostato
  dal superadmin), così `qa/iot-mqtt-e2e.sh` e `qa/iot-guards-e2e.sh` trovano la 1883. Le
  istruzioni di attivazione indicano la porta davvero aperta (IO-25) e, senza TLS né chiaro,
  dicono che il broker non è attivo.
- **Limiti** (in **Parametri della piattaforma → Broker MQTT dei sensori**, IO-24/IO-35, audit
  30/11/2026; prima variabili d'ambiente e costanti):
  - `mqtt.connessioni_max` collegamenti in totale (predefinito 500; `YW_MQTT_MAX_CONN` resta come
    valore d'installazione se il parametro non è impostato);
  - `mqtt.connessioni_per_azienda` collegamenti autenticati di una stessa azienda (400): un'azienda
    non occupa i posti delle altre (CONNACK 3 oltre il limite);
  - `mqtt.attesa_max` collegamenti **non ancora autenticati** in totale (50) e
    `mqtt.attesa_per_indirizzo` dallo stesso indirizzo di rete (10): chi apre socket a vuoto non
    blocca più i sensori veri; i sensori autenticati dietro lo stesso router non contano;
  - `mqtt.attesa_credenziale_s` tempo per cifratura TLS + CONNECT (5 s, prima 10 + 10);
  - `mqtt.inattivita_s` chiusura dei client senza keepalive (600 s). Il keepalive dichiarato viene
    applicato (1,5 × il valore): la scadenza si sposta solo quando arriva un pacchetto, il
    controllo dei comandi ogni 5 s non la azzera. Ogni scrittura verso il client ha un limite di
    15 s: un client che non legge più viene chiuso e libera il posto.
  - Restano fissi, per scelta tecnica: controllo dei comandi ogni 5 s, pacchetto massimo 2 MB.
- **Revoca a connessione aperta** (IO-23): la credenziale si ricontrolla ogni
  `mqtt.ricontrollo_credenziale_s` (30 s). Token revocato o scaduto o modulo dispositivi spento:
  la connessione si chiude entro quel tempo. Prima la sessione restava valida finché il client
  restava collegato. Gli stessi controlli valgono per la CONNECT, l'ingest HTTP/LoRaWAN, il pull e
  la conferma dei comandi. **Azienda sospesa** (SL-11 + IO-22, revisione 30/11/2026): pull e
  conferma dei comandi rifiutati (403) e nessun comando consegnato via MQTT; la telemetria (HTTP,
  LoRaWAN, MQTT) invece passa, ma `persist_telemetry` non registra nulla (né serie, né ultimo stato,
  né alert IoT): valuta soltanto le regole e, se quella scelta è salva-vita (uomo a terra), apre
  l'allarme con escalation. La risposta HTTP ha `stored:0` e `ignored` con il motivo.
- **Dati demo e uomo a terra** (IO-22/IO-7): da un dispositivo `source='scenario'` una regola
  salva-vita alza l'alert IoT critico, ma apre l'allarme solo se l'azienda ha Lone Worker attivo
  (come gli altri eventi demo): i «dati demo» del superadmin non chiamano i reperibili.
- **Conferme vere**: il PUBACK dei QoS 1 parte solo se il dato è stato accettato. Un dato scartato
  chiude la connessione: prima veniva confermato anche ciò che non entrava.
- **Comandi**: consegnati anche mentre il client resta collegato (controllo ogni 5 s), non più
  solo al momento della SUBSCRIBE. Lettura e marcatura «inviato» sono un'unica istruzione (un
  comando creato in quel momento non si perde) e se la scrittura al client fallisce i comandi
  non scritti tornano «in attesa».

**Scadenza e conferma dei comandi (IO-33, mig `0182`).** Ogni comando ha una scadenza
(`expires_at`, Parametri → Sensori IoT, `iot.comandi_scadenza_min`, predefinito 60 minuti). Un
comando non ritirato entro la scadenza diventa **«Scaduto»** e non viene più consegnato: un
attuatore ordinato quando il dispositivo era spento non scatta ore o giorni dopo. Ritirato con il
pull o via MQTT diventa **«Inviato, non confermato»**; il dispositivo HTTP conferma con
`POST /api/ingress/ack` e il comando diventa **«Confermato dal dispositivo»**. Un comando non
confermato non viene riconsegnato da solo (eviterebbe doppie esecuzioni di comandi non ripetibili):
la console lo mostra come non confermato e l'operatore verifica prima di ripeterlo.

**Istruzioni di collegamento (IO-25).** All'attivazione: per HTTP l'indirizzo è senza segreto e il
token va nell'intestazione `x-ingest-token`; per MQTT si indicano la porta su cui il broker è
davvero in ascolto, preferendo quella cifrata (TLS) se attiva, e se si usa il chiaro le istruzioni
avvisano che il token viaggia leggibile. Se il broker non è attivo lo si dice invece di indicare
una porta sbagliata.

**Comandi IoT (IO-12).** Il metodo di un comando RPC verso un sensore è un nome (lettere, cifre,
`_ . : -`, al massimo 64 caratteri). I parametri sono al massimo 4 KB. Il testo GPRS libero verso
i badge resta riservato a `devices.admin`. Ogni comando è nel registro attività (`iot_command`).

**LoRaWAN (IO-13).** L'attivazione fornisce l'URL del webhook **senza segreto** e l'intestazione
`x-ingest-token`: l'URL finisce nei log di TTN e ChirpStack, l'intestazione no. Il parametro
`?token=` resta accettato per i dispositivi già configurati.

## Perimetro / integrazione

- Vive nel modulo **`iot`** (product). Autonomo: telemetria/attributi/comandi/soglie funzionano
  da soli.
- Riusa il **core**: inventario dispositivi, geofence, mappe, audit, RLS per-tenant, ingest token.
- Integra con **Lone Worker** (le soglie diventano incidenti con escalation), **Vigilanza/Cantieri**
  (i device sul campo), **Mappa dispositivi** (posizioni live).

## Catalogo scenari IoT (IO-4, mig `0143`)

- **Prima:** il catalogo dei casi d'uso era scritto nel codice e la spec dei widget si leggeva
  da file con percorso relativo (`scenario_specs/`). Se il core partiva da un'altra cartella, i
  cruscotti perdevano i widget.
- **Ora:** il catalogo è la tabella `app.iot_scenarios`: codice, nome, settore, descrizione,
  moduli, regole, dispositivi demo, spec dei widget, indicazione per l'AI, predefinito, attivo.
  - All'avvio `seed_scenarios` inserisce i 16 scenari predefiniti mancanti, con la spec
    incorporata nel binario (`BUILTIN_SPECS`). Non sovrascrive mai quelli modificati.
- **Superadmin, scheda «Scenari IoT»:** crea, modifica, disattiva ed elimina gli scenari.
  - Un predefinito si disattiva ma non si elimina.
  - Uno scenario attivo su qualche tenant non si elimina.
  - Uno scenario disattivato non si può più attivare.
  - Le modifiche valgono per le nuove attivazioni: per aggiornare un tenant si riapplica lo scenario.
  - API: `GET/POST /api/superadmin/scenario-catalog[/:code]`, `DELETE /api/superadmin/scenario-catalog/:code`.
- **Sensori reali:** nella scheda di un dispositivo, il riquadro «Scenario IoT» (permesso
  `iot.manage` o `devices.admin`) collega il sensore a uno scenario attivo per l'azienda
  (`POST /api/devices/:id/scenario {code}`).
  - Il cruscotto dello scenario mostra i dispositivi demo e i sensori collegati, con i valori
    dalla telemetria nativa (`device_telemetry`). Prima mostrava solo i dati demo.
- **Regole con la stessa metrica (IO-9):** due regole sulla stessa metrica e con lo stesso
  operatore, con soglie diverse, non si scartano più a vicenda: la soglia entra nell'etichetta.
- **Modulo IoT richiesto (IO-17):** cruscotti, aerazione, analisi AI e collegamento di un sensore a
  uno scenario rispondono 403 senza modulo IoT; l'elenco degli scenari del tenant è vuoto.
- **Sede demo legata allo scenario (SA-13, mig `0149`):** la sede «<scenario> (demo)» porta il
  codice dello scenario. Rimuovendo uno scenario si elimina solo la sua sede demo, se vuota; prima
  sparivano tutte le sedi vuote con «(demo)» nel nome.
- e2e `qa/scenario-catalog-e2e.sh` **18/18**.

## Tenant demo

`iot` (IoT Demo SpA, `admin@iot.loneworker.eu` / `demo`) con dispositivi e telemetria d'esempio.
