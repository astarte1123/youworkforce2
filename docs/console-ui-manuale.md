# Console YouWorkforce — Guida all'interfaccia

Questa guida descrive le funzionalità di usabilità della console tenant (`app.html`,
`http://localhost:8081`) e, dove indicato, della console superadmin (`superadmin.html`).
Riguarda solo il front-end: nessuna modifica al backend, nessuna migration.

> Dopo un aggiornamento della console: **ricarica forzata** della pagina (`Ctrl+Shift+R`).
> `app.html` è servito `no-store` (sempre fresco), ma `app.js`/`app.css` sono cacheabili dal browser.

---

## 1. Ricerca nelle combo (tutta la piattaforma)

Ogni menu a tendina (`<select>`) della console — sia app tenant sia superadmin — è una
**combo con ricerca**: ci si scrive dentro e le opzioni vengono filtrate.

- **Filtro multi-parola** in AND (es. `teltonika sos` mostra solo le opzioni che contengono
  entrambe le parole).
- **Tastiera**: ↑/↓ naviga, **Invio** seleziona, **Esc** chiude. Click fuori chiude.
- Mostra "nessun risultato" se niente corrisponde.
- Il menu aperto si sovrappone (**copre**) agli elementi sottostanti, comprese le mappe
  (es. le combo "Piantina" e "Posiziona sulla piantina" sopra la piantina indoor).
- Il `<select>` nativo resta la **sorgente di verità**: il valore selezionato e tutte le
  logiche collegate non cambiano.

Implementazione: enhancer unico in `console/static/app.js` (caricato da entrambe le pagine),
applicato automaticamente a ogni render. Nessuna libreria esterna. Per escludere un singolo
select si può aggiungere l'attributo `data-nocombo`.

---

## 2. Dispositivi & App — ricerca full-text

Sopra la tabella dispositivi c'è un **unico campo di ricerca** che filtra su tutte le colonne:
**ID esterno, Modello** (produttore/nome/codice, + "generico"), **Etichetta, Assegnato a**
(asset o email), **Capacità, Ultimo contatto** (data o "mai"), **Onboarding**
(attivo/attesa/registrato/configurato/off).

- Multi-parola in AND, filtro istantaneo (client-side), con **conteggio** live ("12 di 48")
  e messaggio "nessun risultato".

---

## 3. Mappe separate: Allarmi e Dispositivi

La vecchia pagina **Mappa** (con toggle interno) è stata divisa in due voci di menu:

- **Mappa allarmi** (gruppo *Sicurezza lavoratore*): solo incidenti georeferenziati
  (indoor/outdoor, aree).
- **Mappa dispositivi** (voce condivisa fra *Sicurezza lavoratore* e *Lavoro sul campo*):
  dispositivi live, geofence, presenza. È condivisa perché i device (es. Teltonika GH-5200)
  generano allarmi SOS/man-down **e** sono asset di campo.

La **gestione delle aree geofence** (disegno ⬡, rinomina, colore, modifica forma, associa
device/eventi, elimina) è riservata ai `tenant_admin` e ha visibilità differenziata:

- **Mappa dispositivi** (lavori sul campo): **sempre disponibile**.
- **Mappa allarmi** e **Piantine**: **nascosta di default** (non serve al perimetro
  sicurezza). Il `tenant_admin` può attivarla con il pulsante **▢ Mostra aree geofence**
  nella barra (e **▣ Nascondi** per rimetterla via). La scelta è **per-tenant** e persistente
  (flag `geofence_alarms`, endpoint `POST /api/ui/features`, default `false`).

Quando attiva, nella Mappa allarmi il campo **"Colore area Geofence"** è allineato agli altri
campi della barra (Dal / Al / Tipo).

### Piantine — posizionamento unificato

Nelle Piantine il posizionamento di **beacon** e **dispositivi** usa un **unico campo**
"Posiziona sulla piantina": un solo selettore (**ricercabile**, con le voci **raggruppate**
in *📡 Beacon (zone)* e *📟 Dispositivi*) e il pulsante **"📍 sulla mappa" accanto** al
selettore. Il tipo si deduce dalla voce scelta e instrada all'endpoint corretto. Restano due
entità distinte: il **beacon** è un'ancora fissa che definisce una **zona** (gli allarmi indoor
vi si agganciano), il **dispositivo** è l'asset tracciato.

Nella barra della piantina il campo **"Colore area Geofence"** è allineato agli altri; il
pulsante **"⚙ Configura piantina indoor"** sta in alto a **destra**, sopra il pannello di
dettaglio.

### Selezione allarme dall'elenco
Nella Mappa allarmi, cliccando una riga dell'elenco a destra:
- la mappa si **centra/zooma** sul pin e lo evidenzia con un **anello pulsante** (animato in JS);
- appare un **tooltip compatto** sul pin (tipo, orario, stato, persona, device) — non il popup
  completo, che resta disponibile cliccando direttamente il pin;
- la riga viene **selezionata** nell'elenco;
- gli allarmi **senza coordinate GPS** (beacon non mappato) sono comunque cliccabili e aprono
  direttamente l'incidente.

---

## 4. Centrale allarmi — ricerca, tab, paginazione

La Centrale può contenere moltissimi incidenti. Per tenerla ordinata:

- **Tab segmentati**: **Aperti** · **Chiusi** · **Tutti**, ciascuno con il **conteggio**.
  Default = *Aperti* (gli attuabili).
- **Ricerca full-text** accanto ai tab: filtra nel tab corrente su **Tipo** (+ etichetta),
  **Sede, Assegnato, Stato** (+ sinonimi), **Priorità** (numero + livello bassa/media/alta/critica),
  **Correlazione**.
- **Paginazione** 25/pagina: `‹ Prec · Pagina N/K · Succ ›` + "Mostrando X–Y di Z".
- **Ordinamento**: gli aperti per priorità decrescente; Chiusi/Tutti nell'ordine del backend.
- Tornando sulla pagina, **ricorda** tab e ricerca.

Paginazione e filtro sono client-side; per volumi enormi (decine di migliaia) si potrà spostare
la paginazione sul server in futuro.

---

## 5. Centrale allarmi — allarme live (popup + suono + riga lampeggiante)

Quando un **dispositivo apre un incidente** (evento SSE `incident_opened`), oltre agli eventi
già esistenti (toast di notifica, escalation/notifiche lato backend — **invariati**):

- **Suono**: beep d'allarme a tre impulsi, generato via Web Audio (nessun file esterno).
  Il browser sblocca l'audio dopo la prima interazione dell'operatore (policy autoplay).
- **Popup**: modale rosso "🚨 NUOVO ALLARME" con tipo, correlazione e ora. Se arrivano più
  allarmi mentre è aperto, li **accumula** (badge "N allarmi"). Pulsanti **Chiudi** e
  **Vai alla Centrale**; cliccando una riga si apre l'incidente. Appare da qualsiasi pagina.
- **Riga lampeggiante**: gli incidenti ancora **aperti** (`aperto`, non ancora presi in carico)
  hanno la riga **evidenziata e pulsante** (sfondo rosso, barra laterale, tipo in rosso),
  distinta dalle altre. Smette quando l'allarme passa a *preso in carico* o *chiuso*.
  Rispetta `prefers-reduced-motion` (resta evidenziata senza lampeggio).

---

## 5bis. Escalation e reperibilità — a tab

La pagina (molto densa) è organizzata in **tab** in cima, un pannello per volta:

- **Gruppi**: gruppo di default (catch-all) + elenco gruppi/membri/rotazione. Le funzioni
  per-gruppo sono su una **striscia di sotto-tab** dentro ogni gruppo
  (**⚙ Copertura·handoff·Slack · ⛓ Policy · 🏷 Label · 📋 Playbook · 👥 Assegnazioni ·
  📅 Turni**): si apre un pannello per volta, ri-click chiude; i pannelli pesanti si caricano
  solo all'apertura. Niente più sei fisarmoniche impilate.
- **Routing**: evento → gruppo.
- **Notifiche**: fallback vocale, aggiornamenti al reperibile, manutenzione (sospende
  escalation), calendario reperibilità, diagnostica motore.
- **Recapiti**: recapiti dei reperibili + verifica OTP.
- **Assenze & turni**: assenze/sostituzioni, pianificazione temporanea.
- **Monitor**: diagnostica consegne/parità, heartbeat monitor, ingress email → allarme.

La riorganizzazione è solo visiva: logica, ID e azioni invariati.

## 5ter. Tema (chiaro/scuro)

Il pulsante tema in topbar mostra l'icona **🌙 luna con tema chiaro** e **☀️ sole con tema
scuro** (si aggiorna anche se il sistema cambia tema da solo).

## 6. Responsive (mobile / tablet)

- **Navigazione mobile**: sotto 820px la barra laterale diventa un **drawer a scomparsa**.
  In alto a sinistra compare il pulsante **☰** (hamburger) che apre/chiude il menu; uno
  sfondo scuro (scrim) chiude al tocco e il menu si chiude anche scegliendo una voce.
  (Prima la barra veniva **nascosta** su mobile, rendendo l'app non navigabile da telefono.)
- **Tabelle**: su schermi stretti (≤640px) le tabelle **scorrono in orizzontale** dentro la
  loro card invece di sforare la pagina.
- **Griglie e barre**: KPI e colonne si impilano progressivamente; **sotto 480px le griglie a
  schede passano a una sola colonna** (es. Permessi, Ruoli personalizzati, Gruppi, Ronde); le mappe
  passano a una sola colonna (mappa sopra, dettaglio sotto); le barre strumenti e l'intestazione di
  pagina (titolo + azioni) vanno a capo.
- **Tabelle**: tutte le tabelle dentro le card (anche annidate) scorrono in orizzontale su schermi
  stretti, senza sforare la pagina.

## 7. Lingua (i18n IT/EN)

Console, superadmin, app del lavoratore e pagina di invito hanno un selettore **IT/EN** (in testata
e nella pagina di accesso); la scelta è salvata (`localStorage.yw_lang`), senza scelta vale la lingua
del browser. Con EN **tutta l'interfaccia** è in inglese (26/11/2026):

1. **`t('chiave','testo IT')`** per le voci del menu e i titoli della console (come prima).
2. **Traduttore comune** `console/static/i18n.js` con il dizionario generato
   `console/static/i18n-en.js` (~5.200 frasi e ~290 modelli): traduce ogni testo mostrato, anche
   quello che compare dopo (pannelli, toast, conferme), i `placeholder`/`title`/`aria-label` e i
   messaggi che arrivano dal core (errori, configurazione guidata, moduli, tipi di evento
   predefiniti). Riconosce le frasi esatte, i modelli con parti variabili (`Passo {0} di {1}`) e le
   forme composte («12 allarmi», «Sezione · Voce», «Etichetta: valore»). Date, ore e importi
   seguono la lingua (`ywI18n.locale()`: it-IT / en-GB).

I **dati** (nomi di sedi, persone, percorsi; note scritte dagli utenti; nomi dei tipi di evento
cambiati dal superadmin) restano come sono. Per aggiungere o cambiare testi:
[console/tools/i18n/README.md](../console/tools/i18n/README.md) (estrazione automatica, `en.json`
come fonte, rigenerazione con `build.py`). `qa/console-syntax.sh` controlla anche il dizionario.

## 8. Report

Le statistiche in testa al report allarmi (**Totale, Critici, Aperti, Presi in carico,
Tempo medio risposta**) sono disposte su una **griglia a 5 colonne** che riempie tutta la
larghezza (si impila progressivamente su schermi stretti), invece di essere addossate a
sinistra. Il "Tempo medio risposta" mostra un'icona di **orologio (🕐)** quando il dato non è
ancora disponibile (nel PDF resta "—").

## 9. Lavoro sul campo — intervento (console + PWA)

- **Sedi** (Utenti e sedi): oltre al nome, una sede ha **indirizzo, coordinate** (lat/lon) e
  **indicazioni d'accesso** (es. "chiave in portineria"); queste ultime sono **visibili solo agli
  autorizzati** (pianificatore/admin e il tecnico assegnato). Funziona anche con sedi solo-nome.
- **Nuovo ordine**: si può allegare una **checklist** (una voce per riga).
- **PWA «Oggi»** (`/worker/`): il tecnico apre l'intervento e registra **arrivo** e **avvio**
  separati, spunta la **checklist**, scrive **note/report**, **ore** e **materiali**, carica
  **foto** (online) e sceglie l'**esito**, poi invia il rapporto. Le note d'accesso compaiono in
  evidenza. Se la rete cade, la **bozza di testo** resta in coda sul dispositivo (stato "in
  attesa") e si sincronizza da sola; **le foto restano online** (non salvate offline).
- **Revisione**: dal dettaglio ordine in console il responsabile vede esecuzione (arrivo/avvio/
  ore/checklist/materiali/esito), report, allegati e firma.

## 10. Gruppi di persone condivisi (Utenti e sedi)

In **Utenti e sedi** c'è la card **«Gruppi di persone»**: un **insieme di persone** riusabile da
qualunque modulo, **additivo** e distinto dai tre raggruppamenti esistenti (gruppi di **allarme**
= escalation, **squadre** = Workforce, **profili di protezione** = Sicurezza), che restano
invariati.

- **Crea / rinomina / elimina** gruppo (nome + *tipo* libero: squadra/reparto/zona/turno…).
- **Membri**: aggiungi/togli persone del tenant.
- **→ Importa in gruppo allarme**: copia i membri del gruppo in un **gruppo di allarme**
  (alimenta instradamento/escalation). È **idempotente** (non duplica) e **disaccoppiato**:
  eliminare il gruppo condiviso **non** svuota il gruppo di allarme già popolato. L'import
  richiede un modulo escalation attivo (loneworker/gps/iot); senza, risponde 403.

Solo **tenant_admin** gestisce i gruppi (controllo lato backend). Isolati per tenant (RLS):
un tenant non vede né modifica i gruppi di un altro. Backend: tabelle `app.user_groups` /
`app.user_group_members` (mig `0072`), API `/api/user-groups*` e
`POST /api/groups/:id/members/import`.

## Caricamento file (upload)
Ogni campo di upload accetta sia **Sfoglia** sia il **trascinamento** (drag-and-drop) di file o
immagini sul suo riquadro: il modulo `armDropzones` in `app.js` arma automaticamente ogni
`input[type=file]` (anche nei drawer/form dinamici), rispettando il filtro `accept` e il
single/multiple. Vale per piantine, allegati intervento/commessa, logo tenant.

## Branding tenant
Il logo **YouWorkforce** resta sempre nel suo slot e non viene mai sostituito. Il logo del tenant,
se caricato dal superadmin, prende il posto del **nome** del tenant (senza logo si mostra il nome
testuale). I colori brand del tenant sono applicati come variabili CSS.

## Geolocalizzazione allarmi
Ogni allarme porta con sé **dove si trova il lavoratore**, così l'operatore interviene subito.
`GET /api/incidents` espone la posizione (join con l'evento e, per l'indoor, con il beacon/piantina):
`indoor`, `zone`, `beacon_uid`, `floor`, `floorplan_name` (+ `fp_x/fp_y`, e dal 01/12/2026 `fp_w/fp_h`,
le dimensioni della piantina), `lat/lon`, `accuracy_m`, `site`/`site_address`. Anche
`GET /api/alarms/map` espone `floorplan_id`, `fp_x/fp_y/fp_w/fp_h`, `floorplan_name`, `floor` del
beacon (join con `tenant_id` esplicito).
- **Centrale allarmi**: ogni riga mostra lavoratore + posizione a parole (📍 Interno — piantina/zona,
  oppure 🛰 «Esterno, posizione GPS (precisione circa N m)»), mai le coordinate. Il dettaglio ha il
  blocco «Dove si trova» con la **mappa o la piantina** (`posMap`, sotto) e *Apri piantina*. La
  ricerca full-text include zona/piantina/beacon.

### Posizioni su mappa e piantina — `posMap` / `posBtn` / `posPicker` (decisione PO 01/12/2026)
Componente unico in `app.js` (console e app del lavoratore, che caricano entrambe Leaflet da `/vendor`):
- `posMap(el, p)` disegna in `el` una mappa col segnaposto. `p = {lat, lon, acc, who, site, tone,
  fp:{id,x,y,w,h,name,floor,zone,beacon}, area:{lat,lon,r,label}, trail:[[lat,lon],…]}`;
  `posFromInc(i)` converte un allarme di `/incidents` o `/alarms/map`. Esterno: `ywTiles` (sfondo del
  servizio impostato, altrimenti neutro con la nota UI-06), cerchio della precisione (`path.pm-acc`),
  area di riferimento (`path.pm-area`), percorso (`path.pm-trail`), nome sul segnaposto (tooltip
  permanente). Interno: `L.CRS.Simple` + immagine `/api/floorplans/:id/image` come in Piantine
  (`latlng=[y,x]`), dimensioni da `fp_w/fp_h` o da `/floorplans`; con entrambe le posizioni si
  apre la piantina con il commutatore «Piantina / Mappa esterna». Beacon non posizionato: avviso
  `.pm-warn` con il nome del beacon, nessuna mappa.
- **Pigro**: la mappa nasce solo quando il contenitore è visibile (`IntersectionObserver`),
  `ResizeObserver` → `invalidateSize`; i controller vivi stanno in `_PMLIVE` e quelli il cui
  elemento esce dalla pagina vengono distrutti (`map.remove()`, `revokeObjectURL`). Il testo è
  sempre già a schermo: nel popup «NUOVO ALLARME» suono e «Prendi in carico» non aspettano mai la
  mappa. Nessuna mappa nelle righe della Centrale.
- Sotto la mappa: tipo e precisione, coordinate in piccolo (`.pm-coord`), **Copia coordinate**
  sempre, **Mostra indirizzo** solo con `geoOn()` e solo al clic (geocodifica inversa dal browser
  verso il servizio impostato), **Apri in mappa** solo con `mappe.link_esterno`.
- Accessibilità: contenitore `role="region"`, `tabindex=0`, `aria-label` con chi/dove (aggiornato con
  l'indirizzo quando richiesto); controlli Leaflet da tastiera; nessuno scorrimento orizzontale a 390 px.
- `posBtn(p, {target, label})`: pulsante «Mostra sulla mappa / sulla piantina» che crea la mappa al
  clic (righe, elenchi, tabelle). Con `target` la mappa è una sola, condivisa sotto la tabella
  (soste del report Movimenti `#stopPos`, punzonature `#punchPos`, presenze `#presPos`). Il clic non
  propaga alla riga.
- `posPicker(el, latInput, lonInput, {r, center})`: scelta di un punto con segnaposto trascinabile e
  clic sulla mappa, sincronizzato con i campi numerici (che restano sotto «Coordinate (avanzato)»);
  `r` disegna il raggio. Usato per checkpoint GPS delle ronde, zone meteo, ancora esterna dei
  beacon (sedi e cantieri avevano già il proprio).
- Stili in `app.css` (`.pm*`), nessun colore o px nel markup. Dati dal core: `/incidents` e
  `/alarms/map` (`fp_w/fp_h`), `GET /api/patrol-rounds/:id` (lat/lon della punzonatura),
  `GET /api/commesse/:id` (lat/lon dell'entrata solo per le presenze «fuori area» e solo a chi
  pianifica, permesso `plan` +
  `presence_radius_m`).
- **Mappa allarmi** e **Piantine**: cliccando un **pin** si **seleziona e scorre** al messaggio
  corrispondente nell'elenco a destra (e viceversa, la riga centra/apre il pin). La piantina ora
  elenca a destra gli allarmi indoor con beacon/zona.

## Geofence → allarmi
Oltre a presenza e storico (chi entra/esce da un'area), una geofence può **generare un allarme**
sull'attraversamento. Il **tipo area** si sceglie **già mentre la si disegna** (mappa o piantina):
un drawer chiede nome + **tipo**: *nessun allarme*, *zona vietata* (allarme all'**ingresso**) o
*area sicura* (allarme all'**uscita**) + colore. Modificabile anche dopo da «Associa». Quando il
device attraversa in quella direzione, il core apre un **incidente + escalation** (`geofence_crossing_alarm`)
con gli eventi selezionati (o un allarme geofence generico), e il nome dell'area finisce nella posizione
dell'allarme. Campo `geofences.alert_on` (mig 0123), `PUT /api/geofences/:id/alert`.
e2e: `qa/geofence-alarm-e2e.sh`.
Le aree sono anche **selezionabili dall'elenco**: clic sul nome evidenzia la riga e **zooma l'area**
sulla mappa (o sulla piantina, per le indoor), con un breve lampeggio — utile quando l'area non è
in vista.

## 10-bis. Menu riordinato (FE-6..10, FE-17 — decisione PO 25/11/2026)

> **Superato dalla §15 (UX fase 2, 01/12/2026):** il menu è stato riorganizzato per lavoro (4 gruppi +
> Impostazioni). Questa sezione resta come storia delle decisioni.

Da 41 a **27 voci** (con tutti i moduli attivi): niente più doppioni. Le pagine che facevano la
stessa cosa sono diventate **schede** di una sola voce (barra sotto il titolo, `#subnav`).

| Gruppo | Voci |
|---|---|
| Operatività | Dashboard · **Centrale allarmi** [Tutti · Assegnati a me] · **Mappa** [Allarmi · Dispositivi · Cantieri] · **Piantine indoor** · Agente AI |
| Sicurezza Lavoratore | Dispositivi e app · **Regole di sicurezza** [Trigger · Profili di protezione] · Escalation e reperibilità · Report |
| IoT | Monitoraggio IoT · Alert IoT (restano separati dalla Centrale) · **Regole sensori** · cruscotti degli scenari |
| Lavoro sul campo | Interventi · Clienti · Listino · Richieste · Contratti · Cantieri · Ronde · Cruscotto vigilanza · Consuntivi · Ore lavorate · **Pianificazione** [Calendario · Agenda tecnici · Turni] |
| Configurazione | Configurazione guidata · Collegamento dispositivi · **Persone e permessi** · **Sedi e asset** · Privacy e audit · **Moduli e AI** [Moduli · AI] |

- Ogni scheda mantiene **i permessi e i moduli della pagina di prima**: una voce compare se almeno una
  sua scheda è visibile; una scheda sola non mostra la barra (es. Piantine).
- **Centrale:** «Assegnati a me» sostituisce «I miei allarmi» (allarmi presi in carico da me o
  notificati a me). Reperibile e responsabile aprono la Centrale già su questa scheda; operatore e
  amministratore partono da «Tutti».
- **Persone e permessi** = utenti, gruppi di persone (anche le squadre, CA-5), ruoli e permessi;
  **Sedi e asset** = sedi, mezzi e attrezzature (prima entrambe le pagine mostravano la tabella utenti).
- **Regole sensori** ha una pagina nel gruppo IoT (prima dentro «Collegamento dispositivi»).
- **Agente AI** è in Operatività; le impostazioni AI sono una scheda di «Moduli e AI».
- **Vecchi indirizzi reindirizzati** alla voce e scheda giusta, così i link salvati funzionano:

| Prima | Ora |
|---|---|
| `#/miei-allarmi` | `#/centrale/assegnati` |
| `#/mappa-dispositivi`, `#/mappa-cantieri` | `#/mappa/dispositivi`, `#/mappa/cantieri` |
| `#/piantine-safety` | `#/piantine` |
| `#/calendario`, `#/dispatch`, `#/turni` | `#/pianificazione/calendario`, `/agenda`, `/turni` |
| `#/trigger`, `#/profili` | `#/regole-sicurezza/trigger`, `/profili` |
| `#/ai` | `#/moduli/ai` |

  Gli indirizzi hanno la forma `#/voce/scheda`; gli aggiornamenti in tempo reale (Centrale, Mappa
  allarmi, Piantine) riconoscono la scheda aperta.

## 11. Etichette, errori e login (25/11/2026)

- **Niente codici grezzi (FE-5, SA-14, TA-14, CA-22, IO-19).** Ogni codice mostrato passa da una
  mappa di etichette; quello che non ha etichetta viene reso leggibile da `humanizeCode` (app.js),
  mai mostrato così com'è. Fonti uniche:
  - tipi di allarme: `ETYPE_LAB` + `etypeLabel()` (app.html; prima erano 4 mappe diverse);
  - stati (ordini, allarmi, consuntivi, turni, check-in, moduli, comandi): `STATE_LABELS` +
    `stateLabel()` usati da `chip()` (app.js, condiviso con superadmin e app del lavoratore).
    **UX fase 0 (01/12/2026):** ogni stato ha un **tono** `.s-<stato>` in app.css (critico pieno,
    negativo, attenzione, informazione, positivo, spento: tokens `--bad/--warn/--info/--ok/--off`).
    Prima 22 stati su 39 e le classi `s-critico`, `s-ok`, `s-bad`, `chip.ok`, `chip.bad` non
    esistevano e uscivano grigi. `qa/state-tones-check.sh` fallisce se si aggiunge uno stato senza tono;
  - audit: `AUDIT_LABELS` (tutte le azioni) e dettaglio come «Campo: valore», gli ID solo nel
    tooltip; azioni dell'agente AI: `AG_ACT_LAB` + riepilogo leggibile degli argomenti.
  - Gli identificativi (UUID) non si mostrano: la correlazione di un allarme appare come
    riferimento breve `#AB12CD34`.
- **Errori comprensibili (FE-11).** `api()` marca gli errori di rete; `friendlyError(e)` traduce in
  italiano chiaro (connessione assente, sessione scaduta, permesso mancante, elemento non trovato,
  errore del server) e tiene il messaggio del server quando è già leggibile. `toast(e,'bad')` lo
  applica da solo. Se il caricamento principale di una pagina fallisce si vede «Impossibile caricare
  i dati» con **Riprova**, non una pagina vuota: Centrale, I miei allarmi, Alert IoT, Ronde,
  Vigilanza, Interventi, Consuntivi, Dispositivi, Utenti e ruoli. In Centrale, se falliscono solo i
  check-in, gli allarmi restano visibili con un avviso rosso.
- **Login senza dati demo in produzione (FE-12).** `GET /api/login-info` (pubblico) dice solo se
  l'ambiente è demo (`YW_SEED_DEMO=1`). Solo allora le tre pagine di accesso (console, superadmin,
  app del lavoratore) mostrano il bollino DEMO, la password precompilata e gli accessi rapidi; se la
  chiamata fallisce vale «non demo».
- **Testi dei connettori ritirati (FE-18):** tolti dalle pagine; restano solo chiavi interne.

## 12. Telefono, tastiera, lingua e stile (FE-13..16, 25/11/2026)

- **Telefono (FE-15).** Nessuna pagina della console scorre più in orizzontale a 360 px, 800 px e
  1280 px (verifica automatica su 18 pagine): sotto 820 px intestazioni, barre e righe vanno a capo,
  le tabelle larghe scorrono dentro la loro scheda, le schede di una voce scorrono in orizzontale, i
  pulsanti hanno almeno 40 px di altezza; nelle griglie una colonna non si allarga per un contenuto
  largo. Le larghezze fisse grandi sono diventate «al massimo N px».
- **Tastiera e lettori di schermo (FE-16).** Il menu è fatto di link veri (`href`, pagina corrente
  annunciata con `aria-current`), c'è «Vai al contenuto», il focus è sempre visibile. Pannello
  laterale e finestre di conferma sono dialoghi (`role=dialog`, il focus entra e torna dove era, Esc
  chiude). `a11yEnhance()` in app.js rende accessibile anche ciò che le pagine disegnano: righe e
  elementi cliccabili raggiungibili col tabulatore e attivabili con Invio/Spazio, pulsanti con sola
  icona con un nome, campi senza etichetta con il nome dal segnaposto; gli avvisi sono annunciati
  (`role=status`).
- **Lingua (FE-14).** Tutte le voci del menu hanno la traduzione inglese; date e ore seguono la
  lingua scelta (`UI_LOCALE()`: it-IT / en-GB). Dal 26/11/2026 tutta l'interfaccia è tradotta
  (vedi § 7).
- **Superadmin e app del lavoratore.** Stessi criteri anche lì: niente px e colori scritti a mano
  (classi sui token), schede vere con tastiera (frecce, Home/Fine), dialoghi accessibili (focus,
  Esc), tutti i campi con etichetta, pulsanti di almeno 44 px nell'app, nessuno scorrimento
  orizzontale a 360 px (verificato). Le caselle di ricerca dei menu a tendina prendono il nome del
  menu che sostituiscono. Nell'app: un SOS **rifiutato dal server** (es. SOS non attivo per
  l'azienda) non viene più ritentato all'infinito ma dice di chiamare i soccorsi; gli elenchi (turni,
  interventi, diario) mostrano «Impossibile caricare» con «Riprova» invece di sembrare vuoti; le note
  offline restano visibili. Cache offline dell'app `yw-shell-v7` (i telefoni scaricano la versione nuova).
- **Sessione scaduta.** Se la sessione scade durante l'uso compare «Sessione scaduta» e si torna alla
  pagina di accesso.
- **Stile (FE-13).** I colori scritti a mano negli stili delle pagine sono diventati i colori del tema
  (`--bad`, `--ok`, `--warn`, `--info`, `--mut`, `--surface`, …): seguono anche il tema scuro.

## 13. UX fase 0: urgenze di sicurezza e leggibilità (01/12/2026)

Prima fase dello studio UI/UX (ramo `feat/ux-fase0`). Cambia poco l'aspetto, molto la sicurezza.
- **Livelli con nome** in app.css (`--z-sticky` … `--z-critical`): pannello < menu mobile <
  conferme < **toast** < popup allarme < schermo intero (scanner) < **avvisi salva-vita**. Prima i
  toast erano a z-index 100 (sotto pannelli e barre) e nell'app «SOS non consegnato · Chiama 112» e
  «Stai bene?» erano a 50/60, sotto la barra in basso (1100): il pulsante Chiama 112 era coperto.
- **Contrasto AA**: `--faint`, `--ok`, `--warn`, `--info` scuriti (intestazioni di tabella da 2,9:1 a
  4,8:1; chip da 2,8-3,4:1 a 4,7-4,9:1). Nuovi token `--off/--off-soft` per gli stati spenti.
- **Toni di stato** completi (vedi §11) e **hover neutro** delle righe cliccabili (`--bg2` invece del
  rosa del marchio, che si confondeva con il lampeggio di un allarme aperto).
- **Filigrane di sezione tolte**: stavano sopra i contenuti e su telefono coprivano metà Centrale.
- **Centrale sul telefono** (`body[data-page="centrale"]`, ≤640 px): allarmi subito sotto il titolo;
  avviso di consegna dopo l'elenco; niente avviso licenze, esportazione, operazioni in blocco,
  pulsante assistente. `setActive()` scrive `data-page`. Dal 01/12/2026 (PO) la tabella `.cen-tbl`
  è nascosta e la coda è fatta di schede `#incCards` (`.miei-card.cen-card`, come «Assegnati a me»):
  `cenRender()` scrive righe e schede dagli stessi `pageItems`, il CSS ne mostra una sola (schede
  solo ≤640 px). Scheda = `role="button"`, Invio/Spazio aprono l'allarme; non preso in carico =
  `.inc-live` (bordo rosso lampeggiante `cenBlink`, fermo con *riduci movimento*); aperta = `.sel`.
  Collaudo cliccato a 390 e 360 px: nessuno scorrimento orizzontale.
- **App del lavoratore**: SOS con conto alla rovescia di 3 s (Annulla / Invia subito, posizione letta
  in parallelo); stato dell'SOS persistente da `GET /api/worker/sos/:id` (solo il proprio SOS, solo
  nel proprio tenant: ricevuto → preso in carico da *nome* → chiuso); stato reale della posizione
  (permesso negato = «non funziona»); avviso «Senza rete» anche a metà giornata; SOS piccolo in
  testata quando il grande esce dallo schermo; toast in alto.
- Controlli: `qa/state-tones-check.sh` (statico), `qa/sos-status-e2e.sh` (core).

## 14. UX fase 1: fondamenta del design system (01/12/2026)

Regola: **il rosso significa pericolo**. Le azioni sono in inchiostro, il marchio resta al logo.
- **Token v2** (app.css, chiaro e scuro): `--ink/--ink-hover/--ink-fg/--ink-soft` (azioni),
  `--focus` e `--link` in blu (fuoco da tastiera e link: il rosso sembrava un errore), scala
  tipografica `--fs-xs` 12 · `--fs-sm` 13 · `--fs-md` 14 (testo) · `--fs-lg` 16 · `--fs-xl` 18 ·
  `--fs-2xl` 24 · `--fs-num` 30; pesi 400/500/600/700. `--brand` resta per logo, accesso e il
  segno a sinistra della voce di menu attiva (unico uso in app.css, controllato da `ui-drift-check`).
- **Bottoni**: `.btn` inchiostro (principale) · `.ghost` (secondaria) · `.danger` = `.bad` (distruttiva,
  bordo rosso) · `.ok` (conferma di sicurezza) · `.sm` = `.small` · `.lg`. Nell'app del lavoratore
  `.bigbtn.pri` è in inchiostro: il rosso pieno resta solo al pulsante SOS.
- **Componenti in app.js** (usati da console, superadmin e app):
  - `sevBadge(priorità|parola, etichetta?)` — gravità a parole con icona: Critica (piena), Alta,
    Media, Bassa. Scala numerica del prodotto: 1 bassa · 2 media · 3 alta · 4-5 critica. Sostituisce
    i pallini `●●●` della Centrale, `priBadge` (interventi: mai «Critica») e `iotaSevBadge`.
  - `kpiTile({n,label,ico,sub,alert,href})` — KPI unico; `.kpi` con `.n/.l` o `.v/.k` (superadmin)
    sta solo in app.css. `kpi()`, `dKpi()` (`.kpi-inline`) e `dashKpis()` lo usano.
  - `banner(kind,title,body,{id,cls,action,inPage})` — avviso unico (info/warn/bad) con icona; usato
    dai 4 avvisi della shell e dall'avviso di consegna di prova. L'avviso **licenze superate** si vede
    solo all'amministratore (chi può agire).
  - `icon(k)` — icona SVG decorativa con `aria-hidden`. **Un'icona diversa per voce di menu**
    (nuove: bell, fileChart, device, phone, activity, gauge, wrench, tag, euro, inbox, eye, sparkles,
    link, pin, plug, lock, layout, userCog).
  - `isDangerMsg(msg)` — `askConfirm(msg,{danger,ok})` in console e superadmin: se il messaggio parla
    di eliminare, revocare, rimuovere, disattivare, chiudere tutti… il pulsante è `.danger` e il
    fuoco parte da «Annulla».
- **Schede**: `.tabs/.tab` (con `role=tablist`) spostate dal superadmin in app.css; `.subnav` della
  console ha lo stesso aspetto; `.seg` resta per i filtri della stessa lista.
- Riquadri d'aiuto e risultati AI: tinta informazione (`--info-soft`) invece del rosa del marchio.
  Grafici e widget: palette dati `--series-*` invece del rosso del marchio.
- **Controllo**: `qa/ui-drift-check.sh` conta stili inline, colori esadecimali, emoji e font-size in
  px nelle pagine, e `var(--brand)` in app.css; fallisce se un numero cresce oltre
  `qa/ui-drift-baseline.json`. Quando una migrazione li fa scendere: `bash qa/ui-drift-check.sh --update`.
- **Font** (01/12/2026): **Inter 4.1** servito dal nostro server, `vendor/inter/4.1/InterVariable.woff2`
  (un file variabile per i pesi 100-900, 352 KB) con la licenza OFL accanto; `@font-face` in testa ad
  app.css con `font-display:swap`. Origine e impronte in `vendor/SOURCES.txt` (blob git verificato
  contro il tag `v4.1` di rsms/inter). Nessun servizio esterno.
- **Cache dei file della console** (`console/main.go`, `noCacheHTML`): HTML `no-store`; `/vendor/`
  `max-age` di un anno, `immutable` (cartelle con versione); tutto il resto (app.css, app.js, i18n,
  sw.js) `no-cache`, cioè il browser chiede sempre se il file è cambiato. Prima CSS e JS non avevano
  indicazioni e il browser poteva mostrare per ore la vecchia interfaccia dopo un aggiornamento.

## 15. UX fase 2: menu per lavoro, pagina d'arrivo per ruolo, glossario (01/12/2026)

- **Menu** (`NAV` in app.html): 4 gruppi — Operatività, Lavoro sul campo, Sicurezza, Analisi — e
  **Impostazioni** in fondo, dopo una riga (`NAV_GROUPS` con etichetta vuota → `.nav-sep`). Per
  l'amministratore con i moduli della demo: 13 voci + Impostazioni (prima 34 + cruscotti).
  Nuove voci-contenitore (`hub`): `regole-allarme` (Profili · Eventi · Sensori), `apparati`
  (Dispositivi: Inventario · Collegamento · Monitoraggio IoT), `ronde-vigilanza`, `ore-spese`
  (Consuntivi · Ore lavorate), `clienti-contratti` (Clienti · Contratti · Cantieri · Listino),
  `impostazioni` (9 schede). Centrale con la scheda **Allarmi IoT**; Mappa con la scheda **Piantine**;
  Pianificazione con la scheda **Meteo**. Le pagine non cambiano: quelle diventate schede sono
  `hidden` e restano raggiungibili.
- **Vecchi indirizzi**: `hubOf()` porta le pagine diventate schede alla loro voce; `NAV_ALIAS` copre le
  voci tolte (`piantine`, `regole-sicurezza`, `moduli`). Esempi: `#/iot-alerts` → `#/centrale/iot`,
  `#/consuntivi` → `#/ore-spese/consuntivi`, `#/setup` → `#/impostazioni/guida`.
- **Pagina d'arrivo** (`roleHome()`, solo con indirizzo vuoto): operatore → Centrale, reperibile →
  Assegnati a me, responsabile → Consuntivi, pianificatore → Agenda tecnici, auditor → Report
  sicurezza, amministratore → Panoramica. Il lavoratore su schermo ≤820 px va a `/worker/`; con
  `?console=1` resta in console (ricordato in `localStorage.yw_console_ok`).
- **Titoli = voci**: Panoramica, Allarmi IoT, Report sicurezza, Analisi campo, Cantieri, Reperibilità,
  Eventi che generano allarmi. In alto non c'è più lo slug del tenant.
- **Glossario applicato** (`docs/glossario.md` § Interfaccia): allarme (non incidente), intervento
  (non ordine di lavoro), eventi che generano allarmi (non trigger), allarme IoT (non alert),
  dispositivo (non device), gruppo di riserva (non catch-all). `qa/glossary-check.py` ora blocca
  «incidente», «ordine di lavoro» e «catch-all» nei testi; restano tollerati i codici.
- **Due «reperibilità» e due «assenze»** (Turni e Reperibilità) sono dati diversi: rimandi reciproci
  nelle due pagine; scelta di prodotto aperta in `docs/dubbi-po.md` (UX-F2-1).

## 16. UX fase 3: schermate chiave (01/12/2026)

- **Centrale: lista e dettaglio affiancati.** Su schermi ≥1200 px (`cenWide()`) l'allarme scelto si
  apre nel pannello fisso `#cenDetail` accanto alla coda (`incPanel()`); sotto i 1200 px resta il
  pannello laterale. L'allarme selezionato (`CEN.sel`) resta aperto dopo presa in carico, nota e
  aggiornamenti live. Il dettaglio mette in alto, nell'ordine: gravità e stato, **da quanto aspetta**
  (timer, rosso se non preso in carico), **dove è arrivata la catena di avviso**, le azioni
  (**Prendi in carico** / Chiudi con esito, **Chiama** il lavoratore con `tel:`, **Indicazioni**
  su OpenStreetMap), poi dove si trova, lavoratore e telefono, reperibili adesso, assegnazione, note,
  cronologia.
- **Coda**: prima i non presi in carico, poi la gravità, poi chi aspetta da più tempo. Nuova colonna
  **Da quanto** (`data-since`, aggiornata ogni secondo da un solo timer globale).
- **Core** (`list_incidents`): in più `opened_at`, `worker_phone` (telefono del lavoratore o
  dell'assegnatario del dispositivo), `esc_step`, `esc_fired_at`, `esc_status`, `esc_repeats`
  (da `esc_alert_state`). `list_timesheets`: `created_at`. `home_tasks`: campo `n` per ogni voce,
  voci nuove «Allarmi critici» (priorità 4-5) e «Consuntivi da approvare» (chi ha `approve`).
- **Reperibile** («Assegnati a me»): l'allarme più urgente in una scheda grande (`.alarm-hero`) con
  **Prendo io**, **Chiama**, **Indicazioni**, Dettagli e il tempo d'attesa; gli altri sotto, con la
  stessa coda della Centrale.
- **Ore e spese → Consuntivi**: chi approva parte da **Da approvare** (in revisione, il più vecchio
  per primo, pulsante «Rivedi e approva»); chi compila da **Da completare**; «Tutti» a un clic.
- **Panoramica**: «Cosa fare adesso» diventa una riga di KPI (`kpiTile`) che portano alla lista;
  rosso solo per gli allarmi da gestire.
- **Notifiche push della console al reperibile: non fatte.** La regola del prodotto ammette la push
  solo per il «Stai bene?» del lavoratore: serve una decisione (`docs/dubbi-po.md`, UX-F3-1).

## 17. Comandi adatti al telefono: pulsanti veri al posto dei link (PO 01/12/2026)

Richiesta del PO: «i link come "← torna all'elenco" su telefono non si usano e sono brutti».
Regole (valgono per console, superadmin e app del lavoratore):
- **Azione = `<button type="button">`** con le varianti di §14 (`.btn` principale, `.ghost` secondaria,
  `.danger` distruttiva, `.sm` per le secondarie discrete). Mai `<a onclick>` senza indirizzo, mai
  `href="#"` con `onclick`, mai `<span>/<b>/<small>` cliccabili. Invio e Spazio funzionano da soli.
- **Tornare all'elenco = `backBtn(etichetta, onclick, cls?)`** (app.js): `.btn.ghost.btn-back` con la
  freccia `icon('chevL')`, in alto nel dettaglio. Etichetta con il nome della lista
  («Torna all'elenco dei cantieri»).
- **Pannello di dettaglio** (`drawer()`): sotto 820 px il pannello copre lo schermo e l'intestazione (che
  non scorre) mostra **‹ Indietro** (`.dh-back`) a sinistra al posto della ✕ (`.dh-x`), che resta sul
  computer. Esc chiude sempre.
- **Andare a un'altra pagina = `goLink('#/indirizzo', etichetta)`**: `<a class="go-link" href>` con la
  freccia `icon('chevR')`, anche dentro una frase («le persone sono in Persone e permessi ›»).
- **Togliere da un'etichetta = `xBtn(onclick, 'Togli …')`**: `.btn-x` con l'icona ✕ e `aria-label`;
  piccola a vista, bersaglio 44×44 al tocco (margini negativi: l'etichetta non si allarga).
- **Pager**: `‹ Prec` / `Succ ›` (`t('pager_prev')`/`t('pager_next')`) con `aria-label` «Pagina
  precedente/successiva» in tutte le liste (Centrale, tabelle, audit, privacy).
- **Popup delle mappe** (allarme, dispositivo, beacon, area): azioni in `.pop-acts` come `.btn.sm`
  («Apri allarme», «Copia coordinate», «Rinomina», «Elimina» in `.danger`…).
- **Bersaglio minimo** `--tap: 44px` (token in app.css). Con `@media (max-width:820px), (pointer:coarse)`
  hanno almeno `--tap` di altezza `.btn` (e di larghezza), `.btn-ico`, `.btn-back`, `.go-link`,
  `.seg-btn`, `.tab`, `.subnav a`, le voci del menu, le chip cliccabili, i pulsanti zoom e la ✕ dei
  popup Leaflet. Barra in alto del telefono: icone 44×44. App del lavoratore: `.btn`, `.btn.mini`,
  `.icobtn`, `.nav-link`, voci delle liste a 44.
- **Testi**: «sede n/d» → «Sede non indicata»; in «Assegnati a me» il tempo è a parole
  («Aperto da 25 min», `sinceWords()`, `data-since-fmt="words"`) perché «da 25:18» sembrava un orario;
  la colonna «Da quanto» della Centrale e il timer grande restano mm:ss. La posizione interna
  («Interno — piantina · piano … · zona …») e «Dove si trova …» ora si traducono in inglese (ogni parte
  nel suo elemento; i nomi delle piantine sono dati, `data-noi18n`).
- **Controllo**: `qa/touch-targets-check.sh` (in `qa/run-all.sh` dopo `ui-drift-check.sh`).
  Statico: fallisce su `<a onclick>` senza indirizzo vero, elementi di testo cliccabili e «← torna».
  Con console e core accesi (e playwright-core + Chrome) crea un tenant usa-e-getta e misura a
  390×844 con tocco: Centrale, scheda allarme, Assegnati a me, Dispositivi e scheda dispositivo,
  Interventi e scheda intervento, Mappa cantieri (dettaglio), app del lavoratore (Oggi, Interventi,
  Mappa); ogni comando visibile deve essere ≥ 44×44. Eccezioni documentate: link dentro una frase
  (`<a>` inline con testo accanto, WCAG 2.5.8) e segnaposto/attribuzione delle mappe. Verifica anche
  «Indietro» al tocco e «Torna all'elenco» con Invio.

## 18. Grafica «Essenziale» (B) (01/12/2026)

Direzione scelta dall'utente tra tre proposte (spec `docs/superpowers/specs/2026-12-01-grafica-essenziale-design.md`,
piano `docs/superpowers/plans/2026-12-01-grafica-essenziale.md`). Stesse pagine e stessi flussi: cambia l'aspetto.
Ogni parte è stata mostrata all'utente e approvata prima di andare avanti (4 controlli con schermate).

**Token (`app.css`, chiaro / scuro).** Fondo `--bg` #F6F6F7 / #0E1015; superfici `--surface` #FFF / #171A21,
`--surface2` #F0F1F4 / #1F232C; linee `--line` #E6E7EB / #2A2F3A e `--line-soft` #ECEDF0 / #232833; testo
`--fg`/`--ink` #111318 / #ECEEF2, secondario `--mut` #646979 / #A3A9B6. Stati: pericolo `--bad` #D92D3F
(testo `--bad-ink` #C2203A) / #FF6B78, attenzione `--warn` #8A4B00 / #F2B866, ok `--ok` #0F7B4F / #4FCF9C,
informazione e focus `--info` #2459D6 / #7FA6F5. Marchio `--brand` #E2001A / #FF4257 **solo** nel logo,
nella voce di menu attiva e nel menu ridotto. Raggi `--r` 16, `--r-sm` 10, `--r-lg` 20, `--r-pill` 999.
Ombre `--sh` (leggera + anello `--line-soft`, al posto dei bordi grigi) e `--sh-lg`. `color-scheme` per
tema, così anche le barre di scorrimento seguono il tema. Ogni coppia testo/fondo passa WCAG AA (≥ 4,5:1):
lo verifica `qa/look-b-check.sh`.

**Componenti.**
- Pulsanti `.btn` in inchiostro (`--ink`, mai rosso marchio), alti 40 px, raggio 12; `.btn.sm` 32 sul
  computer (al tocco anche loro arrivano a `--tap`, §17), `.btn.lg` 48; icone dei pulsanti a 20 px. Campi alti 40 px, raggio `--r-sm`.
- Schede, KPI e toast con bordo 1 px **trasparente** (gli avvisi che colorano `border-color` restano
  visibili) e `--sh`; finestre con `--r-lg`. Pulsanti pieni verde/arancio e testata «NUOVO ALLARME» con
  testo `--ink-fg` (bianco in chiaro, scuro in scuro: in scuro il bianco su verde/rosso chiaro non passa AA). Tabelle: intestazioni grigie
  maiuscole, righe separate da `--line-soft`, celle con almeno 12 px di respiro.
- Filtri (`.seg`/`.seg-btn`, `.chip`, `.gsub-b`) a pillola; scelta attiva piena in inchiostro.
- Testo di errore sempre `--bad-ink` (più scuro di `--bad`, leggibile su fondo bianco e rosa).
- **Menu laterale** largo 232 px con icona e nome. **Menu ridotto**: pulsante `#navMiniBtn` in fondo al
  menu («Riduci il menu» / «Espandi il menu», `aria-expanded`), `body.nav-mini` porta il menu a 72 px con
  le sole icone (il nome resta nel `title`); scelta salvata per persona in `localStorage`
  `yw_nav_mini:<utente>` (`navMiniKey()`, `navMini()`, `applyNavMini()`, `toggleNavMini()`). Sotto 820 px vale il menu del telefono.
- Contenuto con margini 28/36 px, larghezza massima 1240, titolo pagina 28 px.

**Centrale.** La coda è un elenco di **schede** (`incCard(i, selected)`, `bindIncCards(root)`), non più una
tabella: icona del tipo (`etypeIcon`) nella tinta della gravità, tipo · lavoratore, posizione, sede e
assegnazione, gravità + stato, tempo dall'apertura (`data-since`), riferimento. `.inc-card.urgent` (aperto,
non preso in carico): anello rosso e lampeggio (fermo con `prefers-reduced-motion`); `.calm` su `--surface2`;
`.sel` anello inchiostro. Tutta la scheda è un pulsante (`role`, `tabindex`, Invio/Spazio); il nome
accessibile dice tipo, lavoratore, gravità, stato e da quanto è aperto. L'aggiornamento live riscrive le
schede ma rimette il fuoco della tastiera sulla stessa scheda. Esportazione
dalla lista `#incList`. Dettaglio: nome del lavoratore in grande (`.ih-who`), tipo e ora di apertura, azione
principale a tutta larghezza (`.inc-main`), «Catena di avviso» con `escBar(i)` (tre tratti fatto · in corso ·
da fare). «Assegnati a me» usa le stesse schede, con il tempo a parole («Aperto da 25 min», `incCard(i, sel, true)`, §17); la scheda grande `.alarm-hero` è bianca con anello rosso.

**Panoramica.** `dashHero(items, incidents, me, actions)` sostituisce «Cosa fare adesso»: data, saluto
(`dashGreetName`), frase (`alarmSentence(items, safety)`, a pezzi `<span>` perché il traduttore lavora per
nodo di testo), scheda dell'allarme aperto più urgente (`.dash-alarm`, **Apri** `data-open-alarm` collegato dopo il disegno a
`dashOpenAlarm(id)`, niente id dentro `onclick`), KPI di `/api/home-tasks`. `/incidents` si chiede solo a chi vede la
Centrale (`incidents === null` = niente frasi sugli allarmi). **Apri** porta sugli aperti, senza ricerca, e
apre il dettaglio anche sotto i 1200 px (`CEN.openSel`, consumato da `vCentrale`). `dashChart(list)`: barre
dei 14 giorni, mostrato solo se almeno un allarme chiuso è più vecchio di 14 giorni (il core elenca gli ultimi
300 chiusi e poi filtra le sedi: solo così il conteggio è sicuramente completo). **Nessun dato inventato**:
niente «presa in carico media», «lavoratori protetti», «squadre sul campo» finché il core non li calcola.

**App del lavoratore** (`console/static/worker/index.html`). Testata sul fondo pagina (data, «Ciao, nome»
24 px, avatar a destra); «Sei protetto» come scheda con cerchio verde/arancio (`.p-ico`), riga grigia di
stato (`.pchip` separati da punto) e tempo al check-in a destra (`#protCI`, campo `ci` di `protState()`);
«Adesso» scura con variabili locali `--n-*` (grafite nel tema scuro); durate del check-in a pillola con
`aria-label="N minuti"`; barra in basso flottante (margine 16, raggio 26, `--sh-lg`) con SOS da 60 px.
L'SOS usa il rosso fisso `--sos` (non `--bad`: in scuro `--bad` è troppo chiaro per il testo bianco).
Pulsanti dell'app alti 48 px; i contenitori vuoti di «Oggi» non lasciano spazi (`.pwrap>div:empty`, tranne
le regioni `aria-live`, che devono restare visibili per essere annunciate). «Avvia check-in» ha un
contorno `--line` (in scuro il grigio si confondeva con la scheda).

**Superadmin.** Stesse regole: righe tenant, schede di stato e riquadri con `--sh` invece dei bordi,
raggi dai token, niente alone rosa dietro l'accesso.

**Tutte le pagine (02/12/2026).** Dopo le schermate chiave la grafica B è stata portata su ogni pagina della console
(Lavoro sul campo, Sicurezza, Impostazioni, Analisi, IoT), con un inventario automatico di tutte le viste e un controllo
dell'utente per area. Regole per chi scrive pagine nuove:
- **Icone, mai emoji.** Nei template `${icon('nome')}` (pulsanti) e `ii('nome')` (icona piccola nel testo); dentro stringhe
  JavaScript o mappe di etichette `<i class=ic-nome></i>` (classe senza virgolette, l'icona la disegna il CSS: classi
  `.ic-*` generate dalle icone di `ICON` in `app.js`; `ic-dot-ok` / `ic-dot-bad` sono pallini di stato). Mai dentro `esc()`,
  attributi, `<option>` o `textContent`: lì si scrive solo la parola. Meteo: `wxSvg(condizione, px)`.
- **Riquadri interni**: `.b-box` (piastrella grigio chiaro, niente bordo). **Avvisi in pagina**: `.card.note bad|warn|info|ok`
  (fondo tenue) oppure `banner()`. Niente `border:1px solid var(--line)` né bordi colorati scritti a mano.
- **Numeri in evidenza**: `kpiTile()` dentro `.kpi-grid` (`.kpi-grid.fill` = riga a tutta larghezza).
- **Filtri**: `.seg` / `.seg-btn` (scelta singola), `.chk-pill` (scelte multiple); **intervalli di date** `.b-range`;
  **moduli in linea** `.b-form` con `label.fld` e `.chk`; **azioni di riga** `.row-acts` (su una riga sola).
- Dentro `.row` un menu a tendina non prende tutta la larghezza (`.row>.combo`); con `grow` si allarga.
- Calendario (FullCalendar) nei colori B tramite le variabili `--fc-*`; segnaposto delle mappe con icone bianche (`.mk`, `.mk-i`).
- Monitoraggio IoT a schede (`.iot-grid`, `.iot-card`); widget dei cruscotti con `.w-num` e `.w-flag`.

**Controlli.** `qa/look-b-check.sh` (token chiaro/scuro, contrasti AA, regole dei componenti in `app.css`; in `app.html`
nessuna emoji usata come icona, nessun riquadro grigio o avviso a bordo colorato scritto a mano)
e `qa/dash-hero-check.sh` (frasi della testata, niente dati inventati, troncamento del grafico) sono nel
gruppo `core` di `qa/run-all.sh`.

## Note tecniche
- File coinvolti: `console/static/app.html`, `console/static/app.js`, `console/static/app.css`.
- Avvio console: dalla cartella `console/`, `./console.exe` (o `go run .`) → `:8081`,
  reverse-proxy `/api` verso il core su `:8080`.
