# Integrazioni: gestionale (ERP), software turni, agente Youco

Fase 2 del piano «Idealverde su YouWorkforce». **YW non chiama sistemi esterni: sono loro a chiamare
YW**, con una chiave di integrazione. È il punto d'aggancio del connettore MCP di Youco verso l'ERP:
Youco legge le commesse dal gestionale e le scrive in YW con queste API; riprende da YW l'esito degli
interventi e i consuntivi e li riporta al gestionale. Migrazione `0166`, codice
`core/src/integrations.rs`, test `qa/integrations-e2e.sh`, pagina della console **Configurazione →
Integrazioni**.

## Chiavi di integrazione

- Le crea chi ha il permesso «Impostazioni» (`settings.manage`), solo dalla console (una chiave non
  gestisce altre chiavi).
- Una chiave **agisce per conto di chi la crea**, con i permessi scelti tra quelli che quella persona ha
  (mai `admin`). Se la persona perde un permesso, lo perde anche la chiave; se viene eliminata o
  anonimizzata, la chiave smette di funzionare. Funziona solo finché l'azienda non è sospesa.
- Si mostra **una volta sola** (`ywk_<prefisso>_<segreto>`); in DB c'è solo l'impronta SHA-256. Si
  revoca dalla console (effetto immediato).
- **Scadenza obbligatoria** (decisione PO 30/11/2026, PL-18): `expires_days` da 1 al massimo di
  Parametri «integrazione.chiave_durata_max_giorni» (predefinito 365, al più 730); senza scadenza o
  con 0 → 400. Nel DB il vincolo `api_keys_expiry_required` impedisce una chiave attiva senza scadenza.
  La migrazione 0188 ha dato alle chiavi attive senza scadenza `now() + massimo dell'azienda` (365 se
  non impostato), con una voce `api_key_expiry_set` nel registro attività per ciascuna.
- **Promemoria di rotazione**: entro i giorni di «integrazione.chiave_promemoria_giorni» (predefinito
  30) dalla scadenza la chiave è `da_rinnovare` in `GET /api/integration/keys` (`status`,
  `days_left`), compare in cima alla pagina Integrazioni e tra le cose da fare dell'amministratore; il
  worker scrive una volta `api_key_rotation_reminder` nel registro attività. Rinnovo = nuova chiave,
  aggiornamento del sistema collegato, revoca della vecchia.
- **IP ammessi** (facoltativi): `allowed_ips` alla creazione o `PUT /api/integration/keys/{id}`
  `{"allowed_ips":["203.0.113.10","198.51.100.0/24"]}` (al più 20 voci, IPv4/IPv6, reti in notazione
  CIDR; vuoto = da ovunque; `0.0.0.0/0` non è ammesso). L'indirizzo del chiamante è quello della
  connessione o, dietro un proxy fidato (Parametri della piattaforma «Proxy fidati»), quello indicato
  dal proxy. Da un indirizzo non ammesso la chiave è rifiutata (401) e il tentativo resta nel
  registro (`api_key_ip_denied`, al più una voce ogni 10 minuti per chiave).
- Uso: intestazione `Authorization: Bearer ywk_…`, senza cookie e senza token CSRF.
- Le azioni compaiono nel registro attività come «persona · chiave «nome»».
- La chiave ha un ruolo tecnico neutro («integrazione») e conta **solo** sui permessi scelti (audit
  30/11/2026, PL-01: prima ereditava il ruolo di chi l'aveva creata, e le funzioni che decidevano per
  nome di ruolo, come il diario o i turni, davano alla chiave di un amministratore la vista di tutti).

Permessi ammessi: `plan` (clienti, commesse, interventi), `orders.view_all`, `timesheets.view_all`,
`approve`, `costs.view`, `sites.manage`, `users.manage`, `config.view`.

Con una chiave si possono usare anche le altre API della console nei limiti dei permessi scelti
(es. `GET /api/orders?state=open`, `POST /api/orders/check`, `GET /api/activity-types`).

## Codice esterno

Clienti, sedi, commesse, interventi, persone, mezzi, tipi di attività e gruppi hanno `external_ref`,
il codice del gestionale, unico per azienda. Le chiamate `PUT` per codice sono **idempotenti**:
ripetute non creano doppioni, aggiornano. I campi non passati restano com'erano.

| Metodo | Percorso | Permesso | Corpo |
|---|---|---|---|
| PUT | `/api/integration/clients/{ref}` | `plan` | `name`, `vat`, `address`, `phone`, `email`, `pec`, `sdi`, `payment_terms`, `notes` |
| PUT | `/api/integration/sites/{ref}` | `sites.manage` | `name`, `address`, `lat`, `lon`, `access_notes`, `access_windows` |
| PUT | `/api/integration/commesse/{ref}` | `plan` (modulo Cantieri) | `name`, `code` (default = ref), `client_ref`, `site_ref`, `start_date`, `end_date` (AAAA-MM-GG), `budget_amount`, `status` (pianificato, in_corso, sospeso, chiuso), `note` |
| PUT | `/api/integration/orders/{ref}` | `plan` (modulo Interventi) | `title`, `site_ref`, `client_ref`, `activity_type` e `team` (codice esterno o nome), `assignee_email`, `quantity`, `scheduled_start`, `scheduled_end` (RFC 3339), `priority` (1–3), `instructions` |

**Commesse chiuse** (CA-04b): una commessa in stato `chiuso` si riapre (stato diverso da `chiuso`)
solo con `reopen_reason` (almeno 5 caratteri), che resta nel registro attività (`commessa_riaperta`);
senza → 409. `status` accetta solo `pianificato`, `in_corso`, `sospeso`, `chiuso` (altro → 400; anche
vincolo nel database, mig 0189).

Risposta: `{"id", "ref", "created": true|false}` (per gli interventi anche `warnings`). Un codice di
riferimento sconosciuto (`client_ref`, `site_ref`, …) → 400 con il motivo.

**Interventi.** Passano dal **controllo dei vincoli** come quelli creati in console
([lavoro-campo-fase1.md](lavoro-campo-fase1.md)): un vincolo duro (fuori orario della sede, patentino
mancante, persona assente, mezzo fermo o già prenotato) → 409 «Conflitto: …»; con `x-force: 1` si
procede comunque. Un **limite meteo di sicurezza** del tipo di attività (temporale, vento o caldo oltre
soglia; PL-17) si forza solo con il motivo nell'intestazione `x-force-note` (testo UTF-8 codificato
come nei link, almeno 10 caratteri), che resta nel registro attività (`meteo_sicurezza_forzato`, con
l'id dell'intervento, scritto solo a salvataggio riuscito). Su un intervento esistente il vincolo duro
vale solo se l'aggiornamento cambia orario, assegnatario, squadra, sede o tipo di attività: aggiornare
titolo, istruzioni, priorità o quantità (anche di un intervento in corso) dà solo l'avviso in
`warnings`. Senza fine indicata la fine si calcola dalla durata del tipo di attività. Un
intervento completato o annullato non si modifica (409). Un intervento **in corso** (l'operaio ci sta
lavorando) non cambia assegnatario, squadra, sede né orari (409 con il motivo): si aggiornano solo
titolo, istruzioni, priorità, quantità e lavoro extra; rimandare gli stessi valori attuali è ammesso.
La scrittura avviene solo se nel frattempo l'intervento non è cambiato (versione) e non è stato chiuso,
altrimenti 409 «modificato nel frattempo» (audit 30/11/2026, PL-08: prima una chiusura arrivata tra
lettura e scrittura veniva sovrascritta).

## Elenco delle modifiche (verso il gestionale)

`GET /api/integration/changes?since=<RFC 3339>&limit=500` (permesso `orders.view_all` o `plan`):

- `orders`: interventi cambiati dopo `since`, con stato, esito, inizio e fine, arrivo, minuti lavorati,
  firmatario, `ref`, `site_ref`, `client_ref`, tipo di attività, squadra, assegnatario;
- `timesheets` (con `timesheets.view_all` o `approve` e modulo Consuntivi): consuntivi cambiati, con
  stato, intervento collegato (`order_ref`), persona e minuti.

**Usare il cursore** (audit 30/11/2026, PL-03): ogni risposta ha `cursor`, un valore opaco da passare
alla chiamata successiva come `?cursor=…` (al posto di `since`). Se `more` è vero ci sono altre
modifiche: si richiama subito con il cursore; quando `more` è falso il cursore va conservato per il
giro successivo. Il cursore tiene istante e identificativo per interventi e consuntivi separatamente:
anche centinaia di modifiche nello stesso istante (es. una proposta di pianificazione applicata) si
leggono tutte, ognuna una volta. Prima il «prossimo since» era la modifica più vecchia restituita e le
modifiche oltre `limit` nello stesso istante andavano perse. `until` resta per i client che usano
ancora `since`, ma con `more` vero può perdere modifiche: passare al cursore. e2e
`qa/integration-changes-cursor-e2e.sh`.

**Fino a quando arriva l'elenco** (audit 30/11/2026, PL-04). Ogni modifica porta come istante
l'**inizio** della transazione che la scrive: una modifica lunga (es. una proposta applicata) iniziata
prima di una lettura e confermata dopo avrebbe un istante già superato dal cursore e non arriverebbe
mai. Perciò `until` (e il cursore a elenco esaurito) si ferma **prima dell'inizio della più vecchia
modifica ancora in corso** nel database e comunque qualche secondo prima di adesso (Parametri →
Integrazioni → «Elenco delle modifiche per il gestionale: ritardo di sicurezza», iniziale 5 secondi,
copre le modifiche appena iniziate). Le modifiche più recenti arrivano alla lettura successiva; il
cursore non torna mai indietro. Ogni modifica di un intervento o di un consuntivo aggiorna
`updated_at` (trigger del database, mig `0183`): l'ora di inizio lavoro arriva insieme al passaggio a
«in corso» (PL-13). e2e `qa/planning-guards-e2e.sh`.

## Importazione CSV

`POST /api/integration/import/{clients|sites|commesse|orders}`, corpo `text/csv` (anche dalla console:
**Integrazioni → Importa da file CSV**). Prima riga con i nomi delle colonne (gli stessi campi della
tabella sopra), colonna obbligatoria `ref`; separatore `;` o `,`, campi tra virgolette ammessi, fino a
5.000 righe. Ogni riga si inserisce o aggiorna da sola: le righe con errori sono nel rapporto
`errors: [{row, ref, error}]` e non fermano le altre. Risposta: `rows`, `created`, `updated`,
`with_warnings`, `errors`.

## Meteo (fase 4)

Con il modulo **Meteo operativo** attivo, chi porta le previsioni (l'agente Youco) usa una chiave con
il permesso *Pianificare*: `PUT /api/integration/weather/zones/{codice}` `{name, lat, lon}` per le
zone e `POST /api/integration/weather/slots` `{zone, source, issued_at, slots:[{from, to, rain_mm,
rain_prob, wind_kmh, gust_kmh, temp_c, condition}]}` per le fasce orarie (fino a 2000 per invio; una
nuova emissione sostituisce le fasce con lo stesso inizio). Esempio:

```
curl -X POST https://<tenant>/api/integration/weather/slots -H "Authorization: Bearer ywk_…"   -H "content-type: application/json" -d '{"zone":"MI-CN","source":"Youco","issued_at":"2026-11-26T06:00:00Z",
  "slots":[{"from":"2026-12-02T07:00:00Z","to":"2026-12-02T10:00:00Z","rain_mm":4.5,"rain_prob":90,
  "wind_kmh":22,"gust_kmh":48,"temp_c":6,"condition":"pioggia"}]}'
```

Dettaglio, limiti e avvisi in [meteo-operativo.md](meteo-operativo.md).

## Pianificazione (fase 5)

Con il modulo **Pianificazione automatica** un motore esterno (Youco) legge il problema con
`GET /api/planning/problem?from&to` (contratto `yw-planning/1`: squadre, persone con patentini e
assenze, interventi con posizione, finestre, durata, requisiti e giorni di meteo sfavorevole, mezzi con
prenotazioni). Consegna la proposta con `POST /api/planning/runs/external`. YW la valida con i propri
vincoli e la tiene come bozza da rivedere e applicare in console. Dettaglio in
[pianificazione-automatica.md](pianificazione-automatica.md).
