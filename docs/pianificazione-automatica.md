# Pianificazione automatica (fase 5)

Fase 5 del piano «Idealverde su YouWorkforce». Modulo **Pianificazione automatica** (`pianificazione`,
richiede Interventi; usa Qualifiche, Mezzi, Meteo e Analisi se attivi), migrazione `0170`, codice
`core/src/planning.rs`, test `qa/planning-e2e.sh`, pagina **Pianificazione → Automatica**.

Decisioni PO (piano, decisioni 1 e 3):

- YW espone il problema con un **contratto dati** (`yw-planning/1`), **valida ogni proposta** con gli
  stessi vincoli della pianificazione a mano e ha un **motore di base nativo**: il cliente ha sempre un
  piano valido. Un motore esterno (Youco) può proporre sullo stesso contratto.
- **Il motore propone, la persona decide**: la proposta è una bozza da rivedere e applicare.
- Tempi di spostamento: distanza in linea d'aria × fattore di percorso / velocità media + minuti di
  sistemazione. Nessun servizio esterno.

## Impostazioni

Pagina Automatica → **Impostazioni** (permesso *Pianificare* o *Impostazioni*):

- **deposito** da cui partono e dove tornano le squadre, anche diverso per squadra;
- inizio e fine giornata, giorni lavorativi, **straordinario ammesso** (minuti oltre la fine giornata);
- **velocità media** (25 km/h), **fattore di percorso** (1,3), **minuti di sistemazione** (5);
- **meteo sfavorevole**: evitalo oppure ignoralo;
- **durata di un intervento senza stima** (15–480 min, iniziale 60): per gli interventi senza tipo
  di attività e senza orari;
- **Come sceglie il pianificatore** (Fase P, 29/11/2026, mig `0177`; prima valori fissi nel codice).
  Ogni criterio è espresso in *minuti di strada equivalenti*: quanti minuti di spostamento in più il
  motore accetta pur di evitarlo. Valori iniziali = quelli prima cablati, nessun cambiamento per chi
  non li tocca:

  | Criterio | Limiti | Iniziale |
  |---|---|---|
  | ogni minuto di straordinario vale come N minuti di strada (`overtime_weight`) | 1–10 | 2 |
  | spostare di un giorno dalla data voluta (`day_shift_minutes`) | 0–600 | 45 |
  | cambiare la squadra già assegnata (`team_change_minutes`) | 0–600 | 20 |
  | lavorare con meteo sfavorevole, solo con «evitalo» (`weather_minutes`) | 60–2880 | 600 |

  Un PUT senza questi campi (client vecchio) li lascia come sono.

Senza deposito gli spostamenti del primo e dell'ultimo intervento non si stimano: la pagina lo segnala.

## Motore di base (`yw-base-1`)

Deterministico e spiegabile:

1. **Interventi da pianificare.** Gli interventi aperti del periodo senza data o senza squadra.
   Con «ripianifica» anche quelli già assegnati. Restano dove sono quelli **fissati** dal pianificatore
   (📌 nel dettaglio dell'intervento), quelli avviati e quelli già passati. Un intervento fissato
   **fuori dal periodo** (o senza data) resta fuori dalla proposta: prima, se non aveva squadra, il
   motore poteva tirarlo nel periodo (audit 30/11/2026, PL-05). Le squadre sono i gruppi di tipo
   «squadra». Il motore legge al massimo **Interventi aperti considerati al massimo** (Parametri →
   Pianificazione automatica, iniziale 3000): se ce ne sono di più la proposta lo dice («⚠ N interventi
   aperti non considerati», `summary.excluded` e `summary.orders_limit`); prima quelli oltre il limite
   sparivano senza dirlo, per primi quelli senza data (PL-09).
2. **Ordine.** Priorità alta prima, poi data voluta, poi durata maggiore. La durata è quella
   stimata dell'intervento, altrimenti la durata standard del tipo di attività, altrimenti quella fra
   inizio e fine, altrimenti la **durata senza stima** delle impostazioni. La stima vale com'è:
   prima era tagliata in silenzio a 600 minuti (difetto corretto il 29/11/2026: un lavoro stimato
   660 minuti veniva proposto da 600 e in agenda finiva un'ora prima del vero). Un intervento più
   lungo della giornata (fine − inizio + straordinario) non si pianifica, con il motivo «Dura più di
   una giornata di lavoro»: va diviso o serve più straordinario.
3. **Inserimento.** Per ogni squadra idonea, ogni giorno lavorativo e ogni posizione nella giornata
   gli orari si ricalcolano dal deposito, con gli spostamenti. Una squadra è idonea se ha abbastanza
   persone presenti (assenze escluse) e se qualcuno ha i patentini validi quel giorno, anche quelli
   richiesti dai mezzi. I vincoli:
   - **finestre orarie della sede**;
   - fine giornata più lo straordinario ammesso;
   - **mezzi del tipo richiesto liberi**, cioè non prenotati da interventi esterni alla proposta né da
     altre voci della proposta;
   - con il meteo da evitare: se all'ora più presto la previsione supera i limiti del tipo di attività,
     si prova più tardi, a passi di 30 minuti;
   - **limiti meteo di sicurezza** del tipo di attività (PL-17: temporale, vento e caldo oltre soglia,
     vedi [meteo-operativo.md](meteo-operativo.md)): vincolo duro sempre, anche con il meteo da
     ignorare. Si cerca un orario della giornata senza; se in nessun giorno del periodo ce n'è uno,
     l'intervento resta non pianificato col motivo «Limiti meteo di sicurezza…».

   **Oggi** la giornata parte da adesso. Un intervento fisso di oggi già iniziato o già passato non
   rende più impossibile la giornata della sua squadra: la squadra è sul posto e libera dalla sua fine,
   quindi un'urgenza può ancora entrare nel resto della giornata (audit 30/11/2026, PL-07; prima
   finiva nei giorni dopo o tra i non pianificati).

   Si sceglie il costo minore. Il costo somma (valori iniziali, modificabili in Impostazioni):
   - i minuti di spostamento in più;
   - lo straordinario (×2);
   - 45 per giorno di distanza dalla data voluta;
   - 20 per il cambio di squadra;
   - 600 per il meteo sfavorevole.
4. **Miglioramento.** Ogni intervento si toglie e si reinserisce dove costa meno, finché il costo
   totale scende (al massimo 6 passaggi e 20 secondi: **Passaggi di miglioramento della proposta** e
   **Tempo massimo di calcolo di una proposta** in Parametri → Pianificazione automatica). Gli
   interventi rimasti fuori riprovano dopo ogni passaggio. Il calcolo gira a parte e non ferma mai il
   motore degli allarmi.
5. **Non pianificati.** Ciascuno ha il motivo più frequente tra i tentativi: sede senza posizione,
   nessuna squadra con il patentino valido, nessuna squadra con abbastanza persone, nessun mezzo
   libero, non entra negli orari della sede o nelle giornate, dura più di una giornata.

## Validazione della proposta

Ogni voce passa il controllo dell'intervento della fase 1 (orario della sede, patentini, assenze,
mezzo fermo, meteo). Si aggiungono le sovrapposizioni **dentro la proposta** (stessa squadra o stesso
mezzo) e i mezzi già prenotati da interventi esterni alla proposta. Non si usano i controlli
«sovrapposizione» e «mezzo prenotato» basati sugli orari attuali: guarderebbero gli interventi che la
proposta stessa sposta.

Il riepilogo riporta:

- interventi, pianificati, non pianificati e cambiati;
- vincoli rigidi violati e avvisi;
- minuti e chilometri di spostamento e straordinario, confrontati con il **piano attuale** degli stessi
  giorni (stesso modello di spostamento).

## Applicazione

`Applica i selezionati` ricontrolla ogni voce adesso:

- un intervento **modificato dopo la proposta** (versione diversa) non si applica;
- un intervento **non più da pianificare** (avviato, chiuso o annullato) non si applica;
- un intervento **fissato** non si applica, nemmeno forzando, con il motivo «L'intervento è fissato…»
  (audit 30/11/2026, PL-05). Fissare o sbloccare cambia anche la versione dell'intervento, quindi una
  bozza calcolata prima lo considera comunque «modificato dopo la proposta»;
- un intervento con un **vincolo rigido** non si applica, salvo `force`. Un limite meteo di
  sicurezza superato (PL-17) si applica forzando solo con `force_note` (il motivo, almeno 10
  caratteri), che resta nel registro attività per ogni intervento (`meteo_sicurezza_forzato`).

Le prenotazioni dei mezzi di tutte le voci si rifanno insieme, in una transazione: i mezzi si
scambiano di orario tra le voci. Un conflitto vero lo ferma il vincolo del database e i mezzi di quella
voce tornano come prima. Il motivo di ogni voce non applicata compare accanto all'intervento. La
persona assegnata resta solo se fa parte della nuova squadra. Una voce con la **persona** (`user_id`,
motore esterno) assegna davvero quella persona; l'intervento in bozza passa ad «assegnato» solo se dopo
la modifica ha una squadra o una persona (audit 30/11/2026, PL-06: prima la persona proposta veniva
ignorata e l'intervento risultava assegnato a nessuno). Una bozza si può scartare; una proposta
applicata no.

## Motore esterno (Youco)

1. `GET /api/planning/problem?from&to[&replan]` dà il problema nel contratto `yw-planning/1`:
   - impostazioni e modello di spostamento, giorni, squadre con depositi e membri; da mig `0177`
     anche `settings.default_minutes` e `settings.costs` (criteri di scelta in minuti di spostamento:
     `overtime_weight`, `day_shift_minutes`, `team_change_minutes`, `weather_minutes`), così un motore
     esterno usa le stesse preferenze dell'azienda;
   - persone con patentini (e scadenza) e assenze;
   - interventi con posizione, finestre orarie, durata, persone e patentini richiesti, tipi di mezzo,
     priorità, data voluta, squadra attuale, se fisso, **giorni di meteo sfavorevole**, se ha **limiti
     meteo di sicurezza** (`weather_safety`) e le fasce di mezz'ora in cui non si può mettere
     (`weather_safety_blocked`, vincolo duro);
   - mezzi con le prenotazioni esterne.
2. `POST /api/planning/runs/external` consegna la proposta:
   `{from, to, engine, items:[{order_id, group_id | user_id, start, end, asset_ids?, seq?} | {order_id, reason}]}`.
   YW la valida e la tiene come bozza, uguale a quella del motore di base. Gli interventi con
   `fixed: true` nel problema (fissati, avviati o già iniziati) non si spostano: una voce che li sposta
   → 400, una voce che li ripete identici (stesso inizio, fine, squadra o persona) si ignora (PL-05).
   Una voce con solo `user_id` assegna quella persona (PL-06). Al massimo 10000 voci.

Si usa con una chiave di integrazione con il permesso *Pianificare* (vedi
[integrazioni.md](integrazioni.md)).

## Prova sullo storico

`POST /api/planning/backtest {from, to}` ripianifica gli interventi **completati** di un periodo
passato come se fosse il suo primo giorno e confronta con il piano fatto a mano: vincoli rigidi di
entrambi, spostamenti, straordinario, motivi dei non pianificati. Non salva niente.

**Verifica della fase (Idealverde, dati fittizi, 4 settimane dal 26/10 al 20/11/2026, 333 interventi).**

| | Motore di base | Piano a mano |
|---|---|---|
| Vincoli rigidi violati | 0 | 35 |
| Spostamenti | 4.620 km | 5.669 km (−18,5%) |
| Straordinario | 249 min | 3.356 min |
| Non pianificati | 19 | 0, ma con 35 violazioni |

I 19 non pianificati: patentino PLE o trattore non valido in nessuna squadra, orari della sede troppo
stretti, furgoni esauriti. Il piano a mano li aveva messi comunque, violando i vincoli. La verifica va
ripetuta sullo storico vero.

## Prove della Fase P (29/11/2026)

`qa/planning-params-e2e.sh` **18/18** sul core reale, ogni criterio con il suo effetto sulla proposta:
durata senza stima (90 min), stima di 660 min proposta da 660, intervento di 700 min non pianificato
col motivo, straordinario ×1 contro ×5 (due lavori nello stesso giorno o in giorni diversi), giorno
contro meteo (con 600/60 il taglio resta nel giorno di pioggia), cambio di squadra 20 contro 600
(passa alla squadra vicina o resta alla sua), tolleranza del pilota 45 contro 30 sullo stesso
intervento spostato di 40 minuti, limiti, permessi, client vecchio, contratto dati. Prova cliccando
nella pagina: salvataggio delle impostazioni e del pilota, riletti dal server, PC/telefono/inglese.
Difetto trovato solo cliccando: con almeno una squadra le impostazioni non si salvavano mai dalla
pagina (422), perché il menu ricercabile avvolge ogni `<select>` in uno `<span>` con la stessa
classe e il salvataggio leggeva anche gli `<span>`. Corretto (`select.psTeam`), e corretti due casi
uguali: metrica della mappatura IoT (`select.mapMet`) e persona dei blocchi ore (`select.tsu`).

## Pilota (fase 6)

Migrazione `0171`, codice `core/src/pilot.rs`, test `qa/pilot-e2e.sh`. La pianificazione automatica
si prova su alcune squadre (di solito due) per qualche settimana. Si confronta con le settimane prima
sulle misure del piano, poi si decide. In Pianificazione → Automatica, riquadro **Pilota**: avvia,
modifica, inserisci le ore di ogni settimana, decidi.

| Misura | Come si calcola | Obiettivo predefinito |
|---|---|---|
| Piani proposti accettati senza modifiche | Interventi del pilota che vengono da una proposta applicata e sono rimasti come proposti (stessa squadra, inizio entro la **tolleranza sull'orario** del pilota: 0–240 min, iniziale 30, mig `0177`; prima 30 fissi) | 70% |
| Spostamenti per intervento | Minuti stimati per intervento con lo stesso modello della pianificazione (dal deposito, in ordine di orario, rientro), pilota contro settimane prima | −10% |
| Straordinario a settimana | Fine dell'ultimo intervento più rientro oltre la fine giornata | — |
| Extra gestiti entro lo SLA | Richieste extra delle squadre del pilota con arrivo sul posto entro lo SLA del contratto del cliente; senza contratto, lo SLA del pilota (48 ore) | 90% |
| Ore di pianificazione risparmiate | Ore dichiarate dal pianificatore ogni settimana contro quelle prima del pilota | 4 h |

Ogni settimana è «prima» o «pilota» e «svolta», «in corso» o «da svolgere». Le misure durante il
pilota contano solo le settimane iniziate. Mentre il pilota è attivo, le nuove proposte si limitano
alle sue squadre (casella **Solo le squadre del pilota**): con «ripianifica» si considerano solo gli
interventi di quelle squadre e quelli senza squadra.

Un solo pilota attivo per azienda. La decisione finale si registra con il suo motivo:

- **Estendi a tutte le squadre**: le proposte tornano su tutte le squadre;
- **Concludi**: il pilota finisce senza estendere.

API:

- `GET /api/planning/pilot` · `POST` · `PUT /api/planning/pilot/{id}`: `{name, group_ids, starts_on,
  weeks, baseline_weeks, default_sla_hours, baseline_planning_hours, targets}`;
- `POST /api/planning/pilot/{id}/weeks` `{week_start, planning_hours, note}`;
- `POST /api/planning/pilot/{id}/close` `{decision: "estendi" | "concludi", note}`.

Permessi: *Pianificare* per scrivere; *Pianificare* o *Interventi · Vedere tutti* per leggere.

**Idealverde.** Pilota «Nord + Potature»: dal 30/11 per 4 settimane, confronto con le 4 prima. Prima
del pilota le due squadre facevano in media 49 minuti di spostamento per intervento e 164 minuti di
straordinario a settimana (dati fittizi). La bozza della prima settimana, solo per le due squadre:

- 18 interventi pianificati su 19;
- 0 vincoli violati;
- 330 km contro 357;
- straordinario 29 contro 396 minuti.

Il non pianificato è una potatura in quota: nessuno ha la PLE valida. Le ore di pianificazione prima
del pilota vanno chieste a Idealverde, non si stimano.

## API

| Metodo | Percorso | Cosa fa | Permesso |
|---|---|---|---|
| GET/PUT | `/api/planning/settings` | deposito, giornata, giorni, spostamenti, straordinario, meteo, depositi per squadra, durata senza stima, criteri di scelta | Pianificare o Impostazioni |
| POST | `/api/planning/runs` | motore di base: `{from, to, replan?, group_ids?}` → bozza con voci e riepilogo | Pianificare |
| GET | `/api/planning/runs` · `/api/planning/runs/{id}` | elenco e dettaglio delle proposte | Pianificare o Interventi · Vedere tutti |
| POST | `/api/planning/runs/{id}/apply` | applica `{order_ids?, force?, force_note?}` | Pianificare |
| DELETE | `/api/planning/runs/{id}` | scarta la bozza | Pianificare |
| GET | `/api/planning/problem` | contratto dati `yw-planning/1` | Pianificare |
| POST | `/api/planning/runs/external` | proposta di un motore esterno | Pianificare |
| POST | `/api/planning/backtest` | prova sullo storico (sola lettura) | Pianificare o Interventi · Vedere tutti |
| POST | `/api/orders/{id}/plan-lock` | fissa o sblocca l'intervento `{locked}` | Pianificare |
| GET/POST/PUT | `/api/planning/pilot` | pilota con misure settimana per settimana (sopra) | Pianificare |

Il periodo è di massimo 31 giorni. L'elenco degli interventi restituisce `plan_locked`.

**Limiti noti.** Gli spostamenti sono in linea d'aria × fattore: si potranno sostituire con tempi
misurati dall'app del lavoratore. Il motore pianifica per squadra, non per singola persona. I turni
delle persone non entrano: valgono la giornata delle impostazioni e le assenze.
