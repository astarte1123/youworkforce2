# Sigillo «Privacy e sicurezza verificate · GDPR · NIS2»

Dal 03/12/2026. Scelta del PO: vetro sulla pagina di accesso, timbro nei PDF (bozzetto «Sigillo», varianti A e B).

## Cosa promette e cosa no

Il sigillo dice una cosa sola: **in questo momento tutti i controlli tecnici automatici di YouWorkforce sono verdi**.
Non è una certificazione. DPIA, informative, registro dei trattamenti, contratti (DPA), procedure per le violazioni
e la qualificazione ACN restano a carico dell'azienda e di chi gestisce il server. Lo scrive anche la finestra
«Cosa verifichiamo». Nel testo non compare «ACN»: si userà solo con una qualificazione vera.

Basta un controllo rosso perché il sigillo sparisca da accesso, intestazione e nuovi documenti. Nessuno vede
scritte false; chi amministra l'azienda vede invece cosa manca e dove si corregge.

## I nove controlli

| Controllo | Ambito | Verde quando | Dove si corregge |
|---|---|---|---|
| Registro attività integro (catena di impronte) | installazione + azienda | `app.yw_audit_verify` non trova righe modificate, mancanti o senza impronta (catena `platform` e catena dell'azienda); un registro vuoto, senza righe né catena, è rosso (è ciò che lascerebbe chi lo cancella tutto: un'azienda nuova diventa verde dal primo accesso) | Privacy e audit › Registro attività |
| Conservazione dei dati impostata | azienda | `privacy.retention_days` > 0 | Parametri › Privacy |
| Secondo fattore per chi amministra | installazione + azienda | superadmin: codice dell'app obbligatorio (non `YW_SEED_DEMO`) e attivo per tutti; azienda: accesso con Autentika attivo (gli amministratori con password possono solo gestire gli allarmi) | Autentika · Superadmin › Account |
| Collegamento cifrato e cookie sicuri | installazione | `platform.public_base` in `https://` e cookie sicuri accesi (`rete.cookie_sicuri`). Con l'indirizzo in https il cookie di sessione è sempre `Secure`, anche per gli accessi in chiaro da indirizzo IP o `localhost` | chi gestisce il server |
| Nessuna modalità di prova attiva | installazione | niente `TEST_CLOCK`, `YW_SEED_DEMO`, `YW_ESC_SINK_URL` | chi gestisce il server |
| Backup della notte riuscito | installazione | ultimo backup riuscito entro `backup.ore_massime` (26) e l'ultimo tentativo non è fallito | chi gestisce il server (script di backup) |
| Dati sanitari all'AI solo su server interno | azienda | nessuna AI, oppure fornitore esterno (i dati art. 9 sono bloccati dal codice), oppure server dichiarato interno con indirizzi tutti nella rete interna. Collegamento presente ma non leggibile (errore, chiave dei segreti bloccata) = rosso | Parametri › Intelligenza artificiale |
| Nessun canale in chiaro (dispositivi, AI) | installazione + azienda | porta MQTT in chiaro spenta, ricezione Teltonika in chiaro spenta (`YW_TELTONIKA_PORT=off`), AI in `https` | chi gestisce il server · Parametri › AI |
| Prove di privacy e sicurezza della versione superate | installazione | `compliance-gate.json` accanto all'eseguibile, dello stesso commit, con tutte le prove richieste a zero fallimenti. Un eseguibile compilato con modifiche non registrate in git (`-dirty`) è sempre rosso | chi gestisce il server (collaudo) |

La pagina di accesso usa solo i 7 controlli dell'installazione (prima dell'accesso non si sa di quale azienda
si tratti). Dentro la console e nei documenti servono installazione E azienda tutte verdi.

Il calcolo è in `core/src/compliance.rs`: i fatti si raccolgono (`gather_*`) e si valutano con funzioni pure
(`evaluate_*`, `merge`). Ricalcolo all'avvio, ogni ora (`compliance_loop`), dopo ogni esito di backup e con
«Ricontrolla adesso». Un esito più vecchio di 2 ore spegne il sigillo. Esiti in `app.compliance_status`;
se un esito non si riesce a salvare si cancella quello vecchio (nessun verde sopravvive a un ricalcolo rosso).

**Più istanze del core sullo stesso database.** Variabili d'ambiente, file del collaudo e versione sono di
ogni istanza: ognuna salva il proprio esito (`platform:<nome macchina>@<YW_BIND>`, oppure `YW_INSTANCE_ID`).
Valgono le istanze che hanno calcolato nelle ultime 2 ore (le altre si considerano spente), deve esserci
quella che risponde, e un controllo è verde solo se lo è per tutte.

**Cosa vede l'amministratore dell'azienda.** Per i controlli dell'installazione «registro», «secondo
fattore» e «prove» in rosso vede solo «controllo dell'installazione non superato: avvisa chi gestisce il
server», non i dettagli interni (quanti superadmin senza secondo fattore, quali prove falliscono, errori
del database). Il superadmin li vede tutti in Sistema.

## Dove compare

- **Accesso**: pillola di vetro sotto il riquadro con un solo riflesso all'arrivo (niente con
  `prefers-reduced-motion`). Clic: «Cosa verifichiamo» con i 7 controlli dell'installazione.
- **Intestazione della console**: pillola «GDPR · NIS2». Se manca qualcosa, chi amministra (ruolo tenant_admin o
  un permesso di amministrazione) vede «Privacy e sicurezza: N punti da completare» in ambra, con il motivo, dove
  si corregge e «Ricontrolla adesso». Gli altri utenti non vedono nulla.
- **Documenti** (`console/static/seal.js`):
  - PDF delle tabelle, report allarmi e turni: piè di pagina su ogni pagina con data, numero di pagina e codice
    di verifica; timbro circolare solo se il documento nasce con il sigillo. Si registra l'impronta SHA-256 del
    file salvato.
  - Excel: foglio «Verifica» (documento, azienda, data, codice, sigillo, come verificare). Impronta registrata.
  - Markdown: riga finale con codice (e sigillo). Impronta registrata.
  - Stampe dal browser (rapporto sull'allarme, commessa): piè di pagina con codice e timbro; nessuna impronta
    (il file lo crea il browser).
  - CSV: niente (è un formato di dati, non un documento).

## Verifica documento

Console › Analisi › «Verifica documento», per tutti gli utenti. Si scrive il codice (maiuscole, minuscole e
spazi indifferenti) e si può caricare il file: l'impronta si calcola nel browser e il file non lascia il
computer. Esiti: autentico e non modificato · file modificato · codice autentico senza impronta (stampa) ·
codice non trovato. Un'azienda non trova mai i codici di un'altra. Ogni verifica va nel registro attività
(`documento_verifica`). API: `POST /api/documents` (registra), `PUT /api/documents/:code/hash` (una volta sola,
da chi l'ha generato, entro 10 minuti), `POST /api/documents/verify`. Tabella `app.issued_documents` (RLS per
azienda, cancellata con l'azienda).

## Backup notturno

`scripts/yw-backup.sh`: `pg_dump -Fc`, rilettura dell'archivio con `pg_restore --list`, pulizia dopo
`YW_BACKUP_KEEP_DAYS` giorni, esito al core con `POST /api/system/backup-report` e la chiave
`Authorization: Bearer ywb_…`. La chiave la crea il superadmin in Sistema › «Sigillo privacy e sicurezza» (si vede
una volta sola; nel DB solo l'impronta; una nuova chiave invalida la precedente; creazione nel registro della
piattaforma). La chiave passa a curl da stdin, non compare tra i processi. Esempio di cron nel commento dello
script. Esiti in `app.backup_runs`, visibili nella stessa scheda. I dump si creano leggibili solo dal
proprietario (`umask 077`); la password del database non va sulla riga di comando (`~/.pgpass`,
`PGPASSWORD`, o tolta dall'indirizzo dallo script). Uscita: 0 riuscito e registrato, 1 backup fallito
(registrato), 2 esito non accettato dal core: cron lo deve segnalare, perché il sigillo non lo sa.

## Collaudo della versione

`core/build.rs` mette nell'eseguibile il commit di git (`YW_GIT_COMMIT`). `qa/compliance-gate.sh` legge dal core
la versione e l'elenco delle prove richieste (`GET /api/superadmin/version`, costante `REQUIRED_SUITES`), le
esegue e scrive `compliance-gate.json`. La CI lo fa dopo le suite (gate obbligatorio) e pubblica il file come
artefatto `compliance-gate`: va installato accanto all'eseguibile (o nel percorso di `YW_COMPLIANCE_GATE`).
Un test unitario controlla che ogni prova richiesta esista in `qa/`.

## Prove

- `cargo test compliance`: tutto verde → sigillo; 27 casi che spengono un controllo alla volta → niente sigillo;
  codici ben formati; prove richieste presenti.
- `qa/compliance-seal-e2e.sh` (in `run-all.sh` e tra le prove del collaudo): niente sigillo né elenco
  all'accesso in un'installazione di prova; 9 controlli per chi amministra, niente per il lavoratore;
  «Ricontrolla adesso»; codici, impronta una volta sola, file identico/modificato, isolamento tra aziende,
  registro; chiave di backup (401 senza chiave), lo script vero con dump riletto e con un dump fallito; collaudo
  della stessa versione / prova fallita / altra versione.
- Giro cliccato (Playwright): avviso ambra, «Cosa verifichiamo», «Ricontrolla adesso», PDF/Excel/MD scaricati
  con il codice, verifica del file vero e del file modificato, lavoratore senza avviso; aspetto dello stato
  «tutto verde» simulato intercettando le risposte del core.

## Nell'ambiente di sviluppo

Il sigillo non compare mai: orologio di prova, dati dimostrativi e ricevitore di prova sono attivi, l'indirizzo
non è https, MQTT e Teltonika sono in chiaro. È il comportamento giusto.
