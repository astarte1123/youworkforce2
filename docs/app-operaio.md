# App dell'operaio per il lavoro sul campo

L'app del lavoratore (PWA in `console/static/worker/`, installabile su Android e iPhone) diventa
lo strumento di chi va in campo. Deve dire cosa fare, in che ordine, dove, con cosa e con che
tempo. Vale per Idealverde e per qualsiasi tenant con lavori simili (manutenzione del verde,
impianti, pulizie): le sezioni compaiono secondo i moduli attivi.

## Piano

| Fase | Contenuto | Stato |
|---|---|---|
| M1 | «La mia giornata» e nuova interfaccia a schede (Oggi, Mappa, Interventi, Ronde, Note secondo i moduli): interventi propri e della squadra in ordine, spostamenti, squadra e assenti, mezzi da ritirare, meteo per sede e fascia con gli avvisi, percorso della giornata in Maps, prossima giornata, copia senza rete | **fatta (26/11/2026)** |
| M2 | Scheda intervento completa; «Segnala problema / lavoro extra» con foto (diventa una richiesta per il pianificatore); foto prima e dopo | da fare |
| M3 | Cambi di programma: avviso in app (badge «cambiato») e poi notifiche push dal nostro server | da fare |
| M4 | Caposquadra (avvia, chiude e segna le presenze per la squadra) e uso offline completo con coda delle azioni | da fare |

Restano da decidere con il PO:

- chi chiude gli interventi: il caposquadra per tutti o ognuno i suoi;
- che telefoni si usano: aziendali, uno per squadra, oppure personali;
- quali lingue oltre a italiano e inglese;
- un'app da store, solo se servono funzioni che il browser non dà.

## Nuova interfaccia (26/11/2026, dal mockup approvato)

Mockup: https://claude.ai/artifact/NwURQquv2fVC4f6KwpUmZy (giardiniere: Oggi, Mappa, Scheda;
guardia: Ronde e Sicurezza).

L'app si compone dai moduli attivi.

- **Barra in basso:** Oggi sempre; Mappa e Interventi con Interventi; Ronde con `giri`; Note con
  `workforce` o `interventi`. Senza almeno due voci non c'è barra.
- **Oggi:**
  - SOS (`loneworker`);
  - meteo «qui» (`meteo`): zona del deposito della squadra, altrimenti di quello generale o della
    prima sede; riepilogo e striscia oraria, sempre di oggi;
  - turno (`workforce`);
  - «Adesso» con il passo successivo (arrivato → inizia → completa);
  - sequenza della giornata;
  - check-in e posizione (`loneworker`); turni pianificati.
- **Giornata vuota:** se oggi non ci sono interventi si apre da sola la prossima giornata; se è vuota
  anche quella, resta oggi.
- **Mappa:** Leaflet servito dal server (nessun CDN) con lo sfondo impostato dal superadmin in
  Parametri → Mappe e indirizzi (predefinito nessun servizio esterno: sfondo neutro), come la console. Deposito, tappe numerate, percorso, posizione
  del telefono, scheda della tappa.
- **Icone:** disegnate, niente emoji per il meteo. Tema chiaro e scuro dai token di `app.css`.
- **Cosa non cambia:** tutte le funzioni di prima (SOS, check-in, posizione, «Stai bene?», turni,
  esecuzione, ronde, note, bozze senza rete) restano e scrivono negli stessi contenitori.
- Cache dell'app `yw-shell-v12`.

`GET /api/my/day` restituisce anche `here` (zona, riepilogo, fasce orarie).

## M1 — La mia giornata

`GET /api/my/day?date=YYYY-MM-DD` oppure `?next=1` (prossima giornata con interventi, entro 14
giorni). Data ammessa: da 14 giorni prima a 14 giorni dopo oggi. Codice `core/src/myday.rs`, test
`qa/myday-e2e.sh`.

- **Interventi:** quelli assegnati all'utente o a un suo gruppo, nel giorno (ora del tenant),
  ordinati per orario. Esclusi gli annullati. Per ognuno:
  - orario, durata, tipo e quantità;
  - sede con indirizzo, note e finestre di accesso, cliente, istruzioni, stato;
  - mezzi prenotati (modulo Mezzi);
  - meteo della sede nella fascia e avvisi del tipo di attività (modulo Meteo).
- **Spostamenti:** stesso modello della pianificazione automatica, cioè linea d'aria × fattore /
  velocità + sistemazione. Si parte dal deposito della squadra, altrimenti da quello del tenant; si
  passa per le tappe e si conta il rientro. Il totale comprende il rientro.
- **Squadra:** membri dei gruppi «squadra» dell'utente, con chi è assente quel giorno.
- **Mezzi da ritirare:** tutti quelli prenotati sugli interventi della giornata, una volta sola.
- **Meteo:** riepilogo della giornata per zona delle sedi visitate.
- **Percorso della giornata:** link di Google Maps deposito → tappe → deposito.

Nell'app, in alto, le schede **Oggi** e **Prossima giornata**. La giornata scaricata resta in
memoria sul telefono e si vede anche senza rete, con l'avviso. Ogni operaio vede solo la propria
giornata e quella delle proprie squadre.

**Verifica su Idealverde:** Simone Gallo (Squadra Nord), lunedì 30/11.

- 3 interventi in ordine, 8 h di lavoro, 1 h 31 min di spostamento (28,6 km).
- Meteo di Milano Centro e Nord e Sud-Ovest; squadra di 8; Furgone FV 101 da ritirare al deposito;
  note di accesso.
- L'app mostra il problema del piano attuale: l'intervento 3 inizia prima che finisca il 2.

**Stato nella scheda dell'intervento (04/12/2026).** La scheda mostra lo stato vero dell'intervento
(«Assegnato», «In corso», «Completato»). Prima diceva sempre «da fare»: l'app ridefiniva la funzione
comune delle etichette di stato con una sua versione per la riga della giornata. Ora quella si chiama
`dayStepLabel` e `qa/console-syntax.sh` segnala ogni funzione di `app.js` ridefinita da una pagina,
salvo quelle volute elencate nel controllo (`sessionExpired` dell'app, che chiude anche SOS e battito).

## AI sul campo (lotto 5, 02/12/2026)

Tre aiuti dell'AI nell'app, ognuno acceso dall'amministratore dell'azienda in «Processi AI». L'AI propone e basta:
salva sempre l'operaio, con un tocco per ogni proposta. Codice in `core/src/ai_campo.rs`, prove `qa/ai-campo-e2e.sh`.

- **Tipo di nota** (anche senza AI): nella nota di lavoro si sceglie *Nota di lavoro* oppure *Mancato infortunio
  (segnalazione di pericolo)*. Il mancato infortunio non è un allarme: non avvisa nessuno e non arriva in Centrale; lo
  leggono il responsabile e chi vede gli allarmi nella pagina «Mancati infortuni» della console. In emergenza si usa SOS.
- **Nota di lavoro strutturata** (processo «Nota di lavoro strutturata»): dalla nota scritta o dettata, «Prepara le
  proposte con l'AI» propone una voce di diario, le ore lavorate su un intervento e un eventuale mancato infortunio;
  ognuna si corregge, si conferma o si scarta. Le ore si AGGIUNGONO ai minuti lavorati dell'intervento (minuti della
  nota, modificabili; la somma la fa il server, revisione del 03/12). Solo con un server AI interno all'azienda: una
  nota dal campo può descrivere infortuni o malori (art. 9 GDPR). Con un fornitore esterno l'app dice perché non c'è.
- **Dettatura con l'AI**: se il server AI non trascrive (oggi il server interno risponde HTTP 501) il pulsante «Detta
  (AI)» non c'è e la nota dice il motivo; restano la dettatura del browser e la scrittura a mano, e la nota strutturata
  funziona dal testo. L'audio va al fornitore così com'è: per il mancato infortunio e la nota strutturata (contesto
  `nota_campo`) solo con un server interno, con un fornitore esterno il pulsante si spegne con il motivo quando si
  sceglie «Mancato infortunio»; la nota di lavoro di sempre (contesto `diario`) segue la regola di prima (AI-L5-9). Il
  tipo di nota si sceglie prima del testo.
- **Consegna delle note** (revisione del 03/12): in coda sul telefono solo senza rete, con un errore del server o con la
  sessione scaduta; un rifiuto (4xx) si dice in parole e la nota resta tra le «non salvate» (Riscrivi, Elimina); se il
  rifiuto è sull'intervento collegato la nota si salva una volta senza intervento, con l'avviso. Prova senza server:
  `node qa/lib/worker-notes-check.js console/static/worker/index.html`.
- **Brief dell'intervento**: nella scheda dell'intervento, «Brief dell'intervento (AI)» con obiettivo, passi e punti di
  attenzione, solo sugli interventi propri o della squadra (stessa regola della scheda in console). Al fornitore non
  vanno mai le indicazioni d'accesso della sede né telefoni ed email.
