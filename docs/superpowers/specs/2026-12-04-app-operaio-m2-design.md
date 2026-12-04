# App dell'operaio — M2: scheda completa, segnalazioni dal campo, foto prima e dopo

Data: 04/12/2026 · Stato: in approvazione · Piano generale: `docs/app-operaio.md`

## Perché

L'operaio in campo (caso reale: Idealverde, manutenzione del verde, ma vale per ogni tenant con
interventi) vede problemi e lavori in più che oggi non hanno una strada: li dice a voce o li scrive
in una nota che il pianificatore non vede come lavoro da programmare. M2 dà all'operaio un modo
rapido per segnalarli con una foto, dalla scheda dell'intervento, e al pianificatore una richiesta
pronta da convertire in intervento. Le foto prima e dopo documentano il lavoro fatto per il cliente
e per le contestazioni.

## Obiettivi

1. **Segnala problema / lavoro extra** dalla scheda dell'intervento: tipo, descrizione, foto. Diventa
   una **richiesta** per il pianificatore, collegata all'intervento, alla sede e al cliente.
2. **Solo segnalazione** (decisione PO 04/12/2026, opzione A): l'operaio non esegue il lavoro extra
   finché il pianificatore non lo programma. Nessuna approvazione dall'app.
3. **Foto prima e dopo** sull'intervento, distinte da quelle generiche, visibili in console affiancate.
4. **Scheda completa**: la scheda dell'intervento mostra tutto quello che serve sul posto, anche le
   informazioni che oggi stanno solo nella riga della giornata.
5. **Permessi corretti sulle richieste** (buco trovato il 04/12): oggi qualsiasi utente dell'azienda,
   operai compresi, legge e crea tutte le richieste via API.

## Non obiettivi

- Eseguire subito il lavoro extra o approvarlo dall'app (opzione B scartata).
- Foto senza rete: restano «solo online» come oggi; la coda delle azioni senza rete è M4.
- Firma del cliente nell'app (il server ha già il tipo di allegato `signature`, ma non è chiesta qui).
- Notifiche push al pianificatore (M3).
- Foto prima/dopo obbligatorie per chiudere l'intervento.

## Anti-obiettivi (sarebbe un fallimento anche se funziona)

- Un operaio che vede richieste, foto o dati di clienti e sedi non suoi.
- Una segnalazione che arriva al pianificatore senza dire da quale intervento, sede e persona viene.
- Foto del problema mescolate a quelle del lavoro fatto (non si capisce più cosa ha fatto l'operaio).
- Codici grezzi in interfaccia (regola UI: nomi chiari e spiegati).

## Vincoli

- Self-contained: nessun servizio esterno; foto nel DB (bytea) come gli allegati degli interventi.
- Isolamento per tenant: RLS `tenant_isolation`, trigger `yw_same_tenant` sulle nuove colonne.
- Moduli: tutto sotto il modulo `interventi`; l'app compone le sezioni dai moduli attivi.
- Tipo del file riconosciuto dai byte (CA-01, `file_kind`), massimo 10 MB come oggi.
- Gli allegati di un intervento chiuso non si aggiungono (`order_open`, CA-13): foto «dopo» prima di
  «Invia rapporto».
- i18n: ogni testo nuovo tradotto in `en.json` (controllo `i18n-gate`).
- Grafica: le schermate nuove passano da una bozza approvata prima del codice (regola del PO).
- Documentazione aggiornata nello stesso commit del codice.

## Approcci considerati

1. **Richiesta collegata all'intervento con le sue foto** — *scelto dal PO il 04/12/2026.* La
   richiesta esistente (`service_requests`) acquista origine, tipo, sede e foto proprie; la
   conversione porta tutto nell'intervento nuovo. Foto prima/dopo come «fase» degli allegati
   dell'intervento. Una migrazione e una tabella in più; il resto riusa pagina e flusso esistenti.
2. Foto sull'intervento di origine richiamate dalla richiesta: meno tabelle, ma foto del problema e
   del lavoro mescolate, copia o condivisione alla conversione, privacy e cancellazione confuse.
3. Segnalazione come tipo di nota (come il mancato infortunio): quasi niente lato server, ma non
   diventa una richiesta da convertire; il pianificatore ricopia a mano. Contro l'obiettivo.

## Progetto

### Dati (una migrazione, `0202_richieste_dal_campo.sql`)

`app.service_requests`, colonne nuove (tutte facoltative, le richieste di oggi restano valide):

- `kind text` — `problema` | `extra`, NULL per le richieste create in console come oggi;
- `source_order_id uuid` → `work_orders(id) ON DELETE SET NULL` — intervento da cui nasce;
- `site_id uuid` → `sites(id) ON DELETE SET NULL` — sede (copiata dall'intervento);
- `reported_at timestamptz` — quando l'operaio ha segnalato (diverso da `created_at` solo se in
  futuro ci sarà la coda senza rete; oggi uguale).

`client_id` e `created_by` esistono già: per le segnalazioni dal campo si copiano dall'intervento e
dalla sessione. Trigger `yw_same_tenant` esteso alle nuove FK.

Nuova tabella `app.service_request_attachments` con la stessa forma di `work_order_attachments`
(id, tenant_id, request_id → CASCADE, filename, content_type, data, created_by, created_at), RLS e
`yw_same_tenant`. Solo foto.

`app.work_order_attachments`, colonna nuova `phase text` — `prima` | `durante` | `dopo` | NULL
(NULL = foto di prima di M2, mostrate come «altre foto»).

### API (core, `field.rs`)

- `POST /api/orders/:id/issues` — l'operaio segnala. Permesso: `order_edit_allowed` (assegnato,
  membro del gruppo assegnato, pianificatore della sede). Corpo `{kind, description, priority?}`.
  Crea la richiesta con titolo generato («Problema» / «Lavoro extra» · titolo dell'intervento ·
  sede), sede, cliente, `source_order_id`, `created_by`, `requester` = nome della persona. Ammesso
  anche su intervento chiuso (il problema si può notare dopo), ma non su intervento annullato.
  Risponde con l'id della richiesta. Registro attività `request_from_field`.
- `POST /api/requests/:id/attachments` — foto della richiesta (stesso controllo dei byte e dei
  10 MB). Permesso: chi l'ha creata finché la richiesta è «nuova», oppure chi ha `plan`.
- `GET /api/requests/:id/attachments`, `GET /api/requests/attachments/:aid` — lettura per chi legge
  la richiesta (vedi permessi sotto) e per chi l'ha creata. `DELETE /api/requests/attachments/:aid`
  — chi ha caricato la foto finché la richiesta è «nuova», oppure chi ha `plan`.
- `GET /api/orders/:id/issues` — le segnalazioni nate da quell'intervento, con stato e foto, per
  chi può vedere l'intervento (`order_view_allowed`): anche i colleghi della squadra, così nessuno
  segnala due volte la stessa cosa.
- `GET /api/my/issues` — le segnalazioni fatte dall'operaio (ultimi 30 giorni) con lo stato.
- `POST /api/orders/:id/attachments` accetta `phase=prima|durante|dopo`; l'elenco la restituisce.
  «Altra foto» dell'app scrive `durante`; NULL resta solo per le foto di prima di M2.
- `GET /api/orders/attachments/:aid` passa al permesso di **lettura** dell'intervento
  (`order_view_allowed`, come l'elenco): oggi chi ha solo `orders.view_all` vede l'elenco delle
  foto ma ogni immagine è rifiutata. Aggiunta e cancellazione restano con `order_edit_allowed`.
- **Permessi delle richieste** (correzione): leggere (`GET /api/requests` e le foto) richiede `plan`
  oppure `orders.view_all`, le capability che già governano interventi e analisi, non i nomi dei
  ruoli (così valgono anche i ruoli personalizzati, e un ruolo «operatore» assegnabile agli
  interventi non legge tutto). Entrambe limitate per sede: si vedono le richieste delle proprie sedi
  e quelle senza sede. Creare in console (`POST /api/requests`) richiede `plan`. La voce di menu
  Richieste segue la stessa regola (`plan` oppure `orders.view_all`). L'operaio usa solo
  `/orders/:id/issues`, `/my/issues` e le foto delle proprie segnalazioni.
- **Conversione**: `convert_request` copia anche sede, cliente, `source_order_id` (come riferimento
  nelle istruzioni: «Segnalato da … durante "…" del …») e le foto della richiesta come allegati
  `photo` con `phase='prima'` dell'intervento nuovo. Resta `origin='richiesta'`, `is_extra=true`.

### App dell'operaio (`console/static/worker/index.html`)

- **Scheda completa**: aperta dalla giornata, la scheda unisce i campi della giornata (`/my/day`):
  orario e durata, tipo di attività e quantità, cliente, mezzi prenotati, meteo della fascia e
  avvisi, colleghi della squadra sull'intervento. Aperta dall'elenco «Interventi» mostra quelli che
  `/orders` ha. Ordine: cosa e quando → dove (mappa, naviga, accesso) → istruzioni e brief →
  esecuzione → foto → segnalazioni → rapporto.
- **Foto prima e dopo**: al posto dell'unico campo foto, tre pulsanti grandi «Foto prima», «Foto
  dopo», «Altra foto» (fase `durante`), ognuno apre la fotocamera; sotto, le miniature raggruppate
  per fase. «Foto prima» visibile anche prima di «Avvia lavoro» (si fotografa all'arrivo).
- **Segnala problema / lavoro extra**: pulsante sempre visibile nella scheda (anche intervento non
  avviato). Foglio con: tipo (due pulsanti grandi «Problema» / «Lavoro extra», con una riga di
  spiegazione ciascuno), descrizione (obbligatoria, con dettatura del browser come le note),
  urgenza («normale» / «urgente» = priorità 2/3), foto (una o più, facoltative). «Invia al
  pianificatore». Senza rete: messaggio «serve la rete» e il testo resta nel foglio (bozza locale
  per intervento), niente coda (M4).
- Sotto il pulsante, le segnalazioni già fatte su quell'intervento da chiunque lo veda (anche i
  colleghi), con chi e quando, lo stato in parole («Inviata», «Presa in carico», «Diventata un
  intervento», «Chiusa») e le miniature. Chi ha segnalato può togliere una foto sbagliata finché la
  richiesta è «Inviata».

### Console

- **Richieste**: colonna/chip «Dal campo» con tipo («Problema» / «Lavoro extra»), sede, intervento
  di origine (link alla scheda), chi ha segnalato e quando; nella scheda della richiesta le foto.
  Filtro «Dal campo». Conteggio delle richieste «nuove» sulla voce di menu Richieste.
- **Scheda intervento**: foto raggruppate «Prima» / «Dopo» affiancate, poi «Durante e altre foto»
  (`durante` e le foto senza fase di prima di M2); sezione «Segnalazioni dal campo» con le
  richieste nate da quell'intervento. Chi vede l'intervento in sola lettura (`orders.view_all`)
  vede anche foto e segnalazioni, senza modificarle.

### Bozza grafica

Prima del codice: bozza con le schermate dell'app (scheda completa, foglio di segnalazione, foto
prima/dopo) e della console (richiesta dal campo, foto affiancate), con opzioni dove l'aspetto è da
decidere. Il PO sceglie, poi si scrive il codice.

### Prove

- `qa/field-issues-e2e.sh` (nuova): segnalazione dall'operaio assegnato e dal membro del gruppo;
  rifiuto per un operaio non assegnato, per un altro tenant e su intervento annullato; foto con tipo
  dai byte e limite; l'operaio non legge `GET /api/requests` né le richieste altrui; il pianificatore
  ristretto vede solo le sue sedi; conversione con sede, cliente, origine e foto «prima»; fase delle
  foto dell'intervento; registro attività; `my/issues` con lo stato.
- Aggiornate le suite che usano `/api/requests` (permessi nuovi).
- `qa/myday-e2e.sh` per i campi della scheda; `i18n-gate`; `console-syntax`.
- Giro cliccato: app (operaio Idealverde: foto prima, segnala extra con foto, foto dopo, rapporto) e
  console (pianificatore: vede la richiesta dal campo con foto, converte, l'intervento nuovo ha sede,
  cliente e foto).

### Documentazione

`docs/app-operaio.md` (M2 fatta, come funziona), manuale utente della console (Richieste dal campo),
`docs/gdpr-privacy-audit.md` (foto delle richieste: dove stanno, chi le vede, quando si cancellano:
con la richiesta).

## Scelte lasciate a chi costruisce / fatte da me (da confermare leggendo)

- Titolo della richiesta generato dal sistema (l'operaio scrive solo la descrizione).
- Le segnalazioni «Problema» convertite diventano anch'esse interventi `is_extra=true` (lavoro non
  programmato), come oggi ogni conversione.
- Segnalare è ammesso anche su un intervento già chiuso, non su uno annullato.
- Foto prima/dopo facoltative.
- Senza rete niente coda: il testo resta nel foglio.
- Lettura delle richieste con le capability `plan` / `orders.view_all` limitate per sede, non con i
  nomi dei ruoli (dalla revisione del documento, 04/12).
- Le segnalazioni di un intervento le vede chiunque vede l'intervento; chi ha segnalato vede e
  toglie le proprie foto finché la richiesta è nuova.
- Le foto degli interventi si leggono con il permesso di lettura dell'intervento (oggi servono i
  permessi di modifica: incoerente con l'elenco).
- «Altra foto» = fase `durante`; in console un gruppo «Durante e altre foto».
