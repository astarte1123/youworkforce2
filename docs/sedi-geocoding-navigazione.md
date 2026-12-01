# Sedi: geocodifica indirizzo + navigazione dal campo

Nel form **Sede** (Utenti e sedi → Sedi) l'indirizzo si trasforma in posizione sulla mappa:

- Pulsante **«Trova sulla mappa dall'indirizzo»**: geocodifica l'indirizzo e compila
  automaticamente **latitudine/longitudine**.
- **Mappa con segnaposto trascinabile**: si corregge la posizione esatta (cancello, ingresso
  cantiere) trascinando il pin o cliccando sulla mappa; lat/lon si aggiornano in tempo reale.
- I campi lat/lon restano modificabili a mano e sincronizzano il segnaposto.

## Self-contained: la geocodifica è lato BROWSER

Per rispettare il principio «il server YW non chiama servizi esterni», la geocodifica avviene
**nel browser dell'operatore** (fetch diretto al servizio compatibile Nominatim impostato dal
superadmin in Parametri → Mappe e indirizzi; UI-06, 30/11/2026: predefinito **nessuno**, pulsanti
spenti con la spiegazione), non dal core. Il server
riceve e salva solo lat/lon già risolti. Lo sfondo della mappa viene dal servizio impostato in
Parametri → Mappe e indirizzi (predefinito **nessuno**: segnaposto e aree su sfondo neutro a griglia,
con la nota «Sfondo della mappa non attivo»).
Se la geocodifica non è disponibile (offline/blocco), si inserisce la posizione a mano o col
segnaposto: nessuna dipendenza dura.

**Anche l'indirizzo di un dispositivo (TA-15, decisione PO 25/11/2026).** Prima la scheda di un
dispositivo chiedeva l'indirizzo dell'ultima posizione al server, che chiamava Nominatim e
teneva una cache (`app.geocode_cache`): le posizioni dei lavoratori uscivano dal server. Ora la
scheda mostra **«Mostra indirizzo»**: solo se l'operatore lo preme, il **browser** lo chiede al
servizio di ricerca indirizzi impostato dal superadmin (predefinito **nessuno**: pulsante spento con
la spiegazione). L'endpoint `/api/geocode/reverse` è stato tolto e la cache eliminata
(mig `0151`). e2e `qa/geocode-e2e.sh`.

## Navigazione dalla PWA del lavoratore

Nella PWA «Oggi», ogni intervento con coordinate mostra **🧭 Naviga** solo se il superadmin ha
impostato un navigatore in Parametri → Mappe e indirizzi → **Pulsante «Naviga» dell'app del
lavoratore** (`mappe.navigazione_url`, con `{lat}` e `{lon}`); il link apre quel navigatore verso le
**coordinate** della sede. Allo stesso modo **Apri il percorso della giornata nel navigatore** usa
`mappe.percorso_url` (con `{tappe}` = deposito, tappe, deposito come `lat,lon` separati da «/»).
Predefinito (review D5, 01/12/2026): **nessun navigatore esterno**, niente link verso Google Maps o
altri; nella scheda dell'intervento c'è **Copia le coordinate del luogo**, da incollare nel
navigatore che il lavoratore preferisce. e2e `qa/console-po-e2e.sh`, `qa/myday-e2e.sh`.

Le sedi sono condivise da Interventi e Cantieri: la stessa posizione serve per la navigazione verso
l'appuntamento (assistenza) e verso il cantiere.
