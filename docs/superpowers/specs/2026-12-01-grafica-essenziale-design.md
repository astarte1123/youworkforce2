# Grafica «Essenziale» per YouWorkforce — progetto

Data: 1 dicembre 2026 · Stato: **approvato dall'utente il 01/12/2026** (direzione B, menu con icona e nome) · Riferimento visivo: [Direzioni grafiche](https://claude.ai/artifact/2ox2gHt8ZTCcTaHNJVnXvT), riga **B**
(sorgenti delle tavole: canvas https://claude.ai/artifact/U7WsXAW4oGn85Z9Xz8GSML, file `B-Centrale`, `B-Panoramica`, `B-App`).

## Perché

L'utente (PO di YouWorkforce) trova la grafica attuale poco moderna, anche dopo le fasi 0-3 dello studio UI/UX,
che hanno sistemato sicurezza, colori del rosso, menu e schermate ma non hanno cambiato l'aspetto generale.
Ha visto tre direzioni e ha scelto la **B · Essenziale**: chiara, ariosa, angoli morbidi, allarmi come schede,
lo stile dei software aziendali moderni. L'obiettivo è che YouWorkforce sembri un prodotto attuale e facile,
sia per chi lo usa ogni giorno sia per chi lo vede in una demo commerciale.

Regola di lavoro emersa: **l'aspetto si approva guardandolo**. Ogni passo visibile si mostra all'utente con schermate
prima di andare avanti (vedi «Come si procede»).

## Obiettivi

1. Tutta la console (`console/static/app.html` + `app.css` + `app.js`), il superadmin (`superadmin.html`) e l'app
   del lavoratore (`worker/index.html`) assumono l'aspetto della direzione B: stessi colori, raggi, ombre, spaziature,
   tipografia, forma di bottoni, filtri, schede, tabelle, badge.
2. Tre schermate ricalcano da vicino le tavole B approvate:
   - **Centrale allarmi**: coda di allarmi come **schede** (icona del tipo in un quadrato tinto, nome e luogo,
     gravità, tempo d'attesa) al posto della tabella; dettaglio accanto in un pannello bianco arrotondato con
     mappa, pulsanti «Prendo in carico» (pieno, inchiostro) + «Chiama» + «Indicazioni», e riquadro grigio
     «Catena di avviso» con barra a tre segmenti.
   - **Panoramica**: saluto, frase di sintesi («Ci sono N allarmi da gestire…»), scheda in evidenza per
     l'allarme più urgente (bordo rosso, tempo, «Apri»), 4 KPI su schede bianche, grafico degli allarmi a barre
     arrotondate, «Squadre sul campo».
   - **App del lavoratore**: scheda «Sei protetto» con cerchio verde, scheda nera «Adesso» con «Sono arrivato»
     bianco, check-in a pulsanti arrotondati, barra in basso **flottante** arrotondata con SOS rosso al centro.
3. Le altre pagine non vengono ridisegnate una per una: cambiano aspetto **attraverso i token e i componenti
   comuni** (bottoni, filtri, schede, tabelle, badge, pannelli, finestre), così tutto il prodotto passa allo
   stile B insieme e senza pagine a metà.
4. Tema scuro: versione scura della B (stessa struttura, superfici grafite, testo chiaro), non la direzione A.

## Non obiettivi

- Nessun cambio di menu, di voci, di flussi o di permessi: struttura di navigazione e pagine d'arrivo restano
  quelle della fase 2 (4 gruppi + Impostazioni).
- Nessun cambio al core (Rust), alle API, al database.
- Nessuna nuova funzione (es. pagina «Lavoratori protetti», push al reperibile): restano decisioni aperte a parte.

## Cose da evitare (fallimento anche se «funziona»)

- Applicare un passo visibile senza che l'utente abbia visto le schermate risultanti.
- Allarmi meno evidenti di oggi: il rosso resta riservato al pericolo; un critico non preso in carico deve
  saltare all'occhio in ogni pagina e sul telefono.
- Pagine metà vecchie e metà nuove nella stessa versione consegnata.
- Testi meno leggibili: contrasto AA (4,5:1) per ogni testo, anche grigio piccolo; bersagli ≥ 44 px su
  telefono (48 nell'app).
- Dipendere da servizi esterni (font o icone da CDN).

## Vincoli

- **Self-contained**: niente CDN o servizi esterni. Il font resta **Inter** (già servito da `vendor/inter/4.1`,
  aspetto quasi identico a Geist usato nelle tavole); cifre con `font-variant-numeric: tabular-nums`. Per i numeri
  in evidenza (timer) si usa un monospazio di sistema (`ui-monospace`), nessun nuovo download.
- **Token in `app.css`** come unica fonte; nessun colore nuovo scritto a mano nel markup. Il controllo
  `qa/ui-drift-check.sh` non deve crescere; la regola dei bottoni (mai rosso del marchio) resta.
- Tutti i controlli statici e le suite e2e esistenti restano verdi (`console-syntax`, `state-tones-check`,
  `glossary-check`, `i18n-gate`, `handler-guards`, `owner-pool-audit`, `sri-check`, più le e2e della Centrale,
  check-in/SOS, home-tasks, consuntivi). Ogni testo nuovo ha la traduzione inglese.
- Marchio per azienda (`applyBranding`, colore dal superadmin): resta limitato al logo e al segno della voce attiva.
- Altri processi lavorano sullo stesso ramo (`feat/worker-safety-perimeter`) su `app.html`, `app.css`,
  `worker/index.html`: il lavoro va fatto in un ramo/worktree separato e unito a fine passo.

## Approcci considerati

| Approccio | Cosa comporta | Scelto? |
|---|---|---|
| A · Sala operativa | tutto scuro e denso; ottimo per la centrale, pesante altrove, poco adatto a demo e stampa | no |
| **B · Essenziale** | chiaro, arioso, schede arrotondate; il più leggibile e vendibile; rischio di poca personalità | **sì, scelto dall'utente** |
| C · Segnaletica | nero/giallo/rosso, bordi spessi; molto riconoscibile, aggressivo su molte ore e pagine | no |

Per **come** applicarla:

| Modo | Pro | Contro | Scelta |
|---|---|---|---|
| Riscrivere pagina per pagina | controllo totale | settimane, pagine a metà per molto tempo | no |
| **Token e componenti comuni + tre schermate chiave rifatte** | tutto il prodotto cambia insieme; le schermate più viste ricalcano le tavole | le pagine minori restano «stile B generico», non disegnate una per una | **sì (scelta di Claude)** |
| Solo token | velocissimo | il layout resta quello vecchio: non sembrerebbe davvero B | no |

## Il linguaggio visivo B (valori)

| Elemento | Chiaro | Scuro (proposta) |
|---|---|---|
| Fondo pagina | `#F6F6F7` | `#0E1015` |
| Superficie (schede) | `#FFFFFF` | `#171A21` |
| Superficie 2 (riquadri, hover) | `#F0F1F4` | `#1F232C` |
| Bordo | `#E6E7EB` (fine) / `#ECEDF0` (anello schede) | `#2A2F3A` |
| Testo | `#111318` | `#ECEEF2` |
| Testo secondario | `#646979` (era #6B7080: sul grigio chiaro dava 4,37:1, sotto la soglia 4,5) | `#A3A9B6` |
| Azione principale (inchiostro) | fondo `#111318`, testo bianco | fondo `#ECEEF2`, testo `#111318` |
| Critico | `#D92D3F` (pieno) / testo `#C2203A` / tinta `#FDECEE` | `#FF6B78` / tinta `#3A1A20` |
| Attenzione | testo `#8A4B00`–`#A35A00` / tinta `#FEF4E6` | `#F2B866` / tinta `#3A2A12` |
| Positivo | `#0F7B4F` / tinta `#E7F6EE` | `#4FCF9C` / tinta `#11301F` |
| Informazione | `#2459D6` / tinta `#EAF0FD` | `#7FA6F5` / tinta `#152647` |
| Marchio | `#E2001A` solo logo e segno voce attiva | idem (`#FF4257`) |

- **Raggi**: 10 campi/pulsanti piccoli · 12–14 pulsanti e quadrati icona · 16 schede · 20 pannelli e schede grandi
  · pillola 999 per filtri e badge.
- **Ombre**: schede `0 1px 2px rgba(16,24,40,.05)` + anello 1 px `#ECEDF0`; pannelli in primo piano
  `0 12px 32px rgba(16,24,40,.08)`. Nessuna ombra pesante.
- **Spaziature**: pagina 28–40 px di margine; schede 16–22 px di padding; gap 10–20 px.
- **Tipografia (Inter)**: titolo pagina 28/600 con interlettera −0,02em; sezione 16–18/600; testo 14; secondario 13;
  etichette 12. Saluto e frase di sintesi in Panoramica 15 grigio.
- **Filtri**: pillole arrotondate; quella attiva piena inchiostro (non più il «segmented» grigio).
- **Badge di gravità**: pillole; «Critica» piena rossa, le altre tinta + testo.
- **Liste principali**: schede impilate (Centrale, Assegnati a me) invece delle righe di tabella; le tabelle
  restano per gli elenchi lunghi (dispositivi, persone…) ma con righe più alte, intestazioni grigie in minuscolo
  maiuscoletto 12, nessun bordo verticale, ultima riga senza bordo.

## Navigazione (decisa dall'utente il 01/12/2026)

**Barra laterale con icona + nome**, larga circa 232 px, nello stile delle tavole: fondo bianco, voce attiva su
grigio chiaro con il segno del marchio, intestazioni di gruppo piccole e grigie. Le tavole B mostravano solo icone:
l'utente ha scelto icona e nome. Un pulsante per ridurla a sole icone (scelta ricordata per utente) resta una
proposta di Claude: si mostra al checkpoint 1 e si toglie se l'utente non la vuole. Su telefono resta il menu
a scomparsa.

## Come si procede (passi con verifica dell'utente)

1. **Token e componenti** (`app.css`, `app.js`): colori, raggi, ombre, tipografia, bottoni, filtri a pillola,
   badge, schede, tabelle, pannelli, finestre, toast; tema scuro B. → **Checkpoint 1**: 4–6 schermate reali
   della console (Panoramica, una lista, un modulo, Impostazioni, tema scuro) mostrate all'utente prima di andare
   avanti.
2. **Centrale allarmi e «Assegnati a me»** ricalcate sulla tavola B. → **Checkpoint 2**.
3. **Panoramica** ricalcata sulla tavola B. → **Checkpoint 3**.
4. **App del lavoratore** ricalcata sulla tavola B. → **Checkpoint 4** (schermate a 390 px, chiaro e scuro).
5. Superadmin e pagine minori allineati, rifiniture, documentazione (`docs/console-ui-manuale.md`, manuale
   utente dove cambia ciò che si vede), commit e unione.

Ogni checkpoint: screenshot reali dal browser (console di prova su porta separata, dati demo `acme`), nessuna
unione al ramo principale finché l'utente non dice sì a quel passo.

## Scelte già fatte (dopo la revisione)

Scelte di Claude, conseguenza dei non obiettivi (nessun cambio di funzione né di API); l'utente può correggerle:

- **Panoramica resta configurabile.** I riquadri per modulo, «Organizza» e l'ordine salvato in `/dashboard/layout`
  restano. La parte alta della tavola B (saluto, frase di sintesi, scheda dell'allarme più urgente, fila di KPI)
  **sostituisce «Cosa fare adesso»**; sotto, i riquadri di oggi diventano schede B.
- **Solo dati che esistono già.** KPI = voci di `/home-tasks` (campo `n`) e i dati dei riquadri attuali; la scheda
  dell'allarme più urgente viene da `/incidents`. Nessun numero inventato: «Presa in carico media», «Lavoratori
  protetti 41/44» e «Squadre sul campo» delle tavole **non** si mostrano finché non esiste un dato vero (lavoro a
  parte, con API). Il grafico «Allarmi negli ultimi 14 giorni» si fa nel browser da `/incidents` solo se i dati
  bastano, altrimenti si omette. Azienda senza Sicurezza (solo Campo): niente scheda allarme né frase sugli allarmi;
  la frase parla delle voci che ci sono (interventi, ore da approvare…).
- **Centrale: stesse viste di oggi, aspetto B.** Restano le schede «Tutti gli allarmi / Assegnati a me /
  Allarmi IoT», il filtro «Aperti / Chiusi / Tutti» (diventa a pillole), la ricerca, la paginazione, l'export, le
  azioni in blocco, i check-in, l'indicatore dei reperibili. Le etichette «Da gestire / Presi in carico / Storico»
  della tavola erano illustrative: non cambiano la logica di `cenFiltered`.
- **Un'unica unione alla fine.** Si lavora in un worktree separato; ai checkpoint l'utente vede le schermate dalla
  console di prova; nel ramo principale arriva tutto insieme al passo 5, così nessuna versione consegnata ha pagine
  a metà.

## Lasciato al costruttore

- Nomi esatti dei token e delle classi nuove, purché in `app.css` e coerenti con quelli esistenti
  (`--ink`, `--bad`, `--ok`…).
- Come trasformare la tabella della Centrale in schede mantenendo ricerca, paginazione ed export.
- Disegno delle icone mancanti (stile a tratto 1,8–2 px come quelle esistenti).
- Dettagli del tema scuro oltre ai valori sopra, purché ogni testo passi AA.
