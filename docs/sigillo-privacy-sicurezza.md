# Sigillo «Privacy e sicurezza verificate · GDPR · NIS2»

Dal 03/12/2026. Scelta del PO: vetro sulla pagina di accesso, timbro nei PDF (bozzetto «Sigillo», varianti A e B).

## Cosa promette e cosa no

Il sigillo dice una cosa sola: **in questo momento tutti i controlli tecnici automatici richiesti sono verdi**.
Quali controlli sono richiesti lo decide il superadmin (vedi «Regole del superadmin»): un controllo non richiesto
non toglie il sigillo, ma il suo esito vero resta scritto ovunque.
Non è una certificazione. DPIA, informative, registro dei trattamenti, contratti (DPA), procedure per le violazioni
e la qualificazione ACN restano a carico dell'azienda e di chi gestisce il server. Lo scrive anche la finestra
«Cosa verifichiamo». Nel testo non compare «ACN»: si userà solo con una qualificazione vera.

Basta un controllo richiesto rosso perché il sigillo sparisca da accesso, intestazione e nuovi documenti. Nessuno vede
scritte false; chi amministra l'azienda vede invece cosa manca e dove si corregge.

## I nove controlli

| Controllo | Ambito | Verde quando | Dove si corregge |
|---|---|---|---|
| Registro attività integro (catena di impronte) | installazione + azienda | `app.yw_audit_verify` non trova righe modificate, mancanti o senza impronta (catena `platform` e catena dell'azienda); un registro vuoto, senza righe né catena, è rosso (è ciò che lascerebbe chi lo cancella tutto: un'azienda nuova diventa verde dal primo accesso) | Privacy e audit › Registro attività |
| Conservazione dei dati impostata | azienda | `privacy.retention_days` > 0 e non oltre `sigillo.conservazione_max_giorni` (predefinito 3650) | Parametri › Privacy |
| Secondo fattore per chi amministra | installazione + azienda | superadmin: codice dell'app obbligatorio (non `YW_SEED_DEMO`) e attivo per tutti; azienda: accesso con Autentika attivo e, per amministrare, token di Autentika che conferma il secondo fattore (`amr`/`acr`, SG-2); con la password o senza conferma un amministratore può solo gestire gli allarmi | Autentika · Superadmin › Account |
| Collegamento cifrato e cookie sicuri | installazione | `platform.public_base` in `https://` e cookie sicuri accesi (`rete.cookie_sicuri`). Con l'indirizzo in https il cookie di sessione è sempre `Secure`, anche per gli accessi in chiaro da indirizzo IP o `localhost` | chi gestisce il server |
| Nessuna modalità di prova attiva | installazione | niente `TEST_CLOCK`, `YW_SEED_DEMO`, `YW_ESC_SINK_URL` | chi gestisce il server |
| Backup della notte riuscito | installazione | ultimo backup riuscito entro `backup.ore_massime` (26, Parametri della piattaforma › Sigillo privacy e sicurezza) e l'ultimo tentativo non è fallito | chi gestisce il server (script di backup) |
| Dati sanitari all'AI solo su server interno | azienda | nessuna AI, oppure fornitore esterno (i dati art. 9 sono bloccati dal codice), oppure server dichiarato interno con indirizzi tutti nella rete interna. Collegamento presente ma non leggibile (errore, chiave dei segreti bloccata) = rosso | Parametri › Intelligenza artificiale |
| Nessun canale in chiaro (dispositivi, AI) | installazione + azienda | porta MQTT in chiaro spenta, porta Teltonika in chiaro spenta (Parametri della piattaforma › Dispositivi, `teltonika.chiaro_attivo` = 0, oppure `YW_TELTONIKA_PORT=off`; i badge usano la porta cifrata TLS 5028, SG-1), AI in `https` (anche se interna, SG-3) | chi gestisce il server · Parametri › AI |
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

## Regole del superadmin

Dal 04/12/2026 (richiesta PO: «i dati di default sul DB, il superadmin li modifica quando vuole e con i
parametri che vuole»). Tutto è nel DB (`app.platform_settings`, migrazione 0201 con i predefiniti) e si cambia
da Superadmin › Sistema › Sigillo privacy e sicurezza › «Regole del sigillo» (una casella per controllo, con
conferma per spegnerla) o da Superadmin › Parametri › «Sigillo privacy e sicurezza».

| Parametro | Predefinito | Significato |
|---|---|---|
| `sigillo.richiesto_<controllo>` (9: registro, conservazione, mfa, https, prova, backup, ai_sanitari, canali, prove) | 1 | 1 = il controllo serve per il sigillo; 0 = non richiesto |
| `sigillo.conservazione_max_giorni` | 3650 | conservazione massima ammessa per «Conservazione dei dati impostata» |
| `backup.ore_massime` | 26 | ore massime dall'ultimo backup riuscito |
| `privacy.conservazione_predefinita_giorni` (sezione Privacy) | 1825 | conservazione con cui nasce un'azienda nuova (riga in `tenant_settings`, modificabile dall'azienda); non tocca le aziende già create; 0 = nessuna proposta |

Regole di comportamento:

- `ok` resta sempre l'esito vero. Un controllo non richiesto e non superato **non è mai mostrato come
  superato**: «Cosa verifichiamo» scrive «Non superato, non richiesto da chi gestisce la piattaforma» con il
  dettaglio, il conteggio dice «N controlli su 9 superati · M non richiesti», il superadmin vede «non superato ·
  non richiesto», la pagina di accesso mostra lo stesso elenco.
- Le regole si applicano alla lettura (`with_rules` su ogni esito): un cambio vale subito su tutte le istanze
  (i parametri si ricaricano entro un minuto). Dopo il salvataggio di un parametro che cambia un controllo
  (`affects_seal`) il core ricalcola subito l'installazione; con `sigillo.conservazione_max_giorni` anche tutte
  le aziende. Anche il salvataggio di `privacy.retention_days` da parte dell'azienda ricalcola subito.
- Documenti: se il timbro c'è grazie a controlli non superati ma non richiesti, il codice di verifica lo
  registra (`issued_documents.not_required`) e lo scrivono piè di pagina del PDF, foglio «Verifica» dell'Excel,
  riga finale del Markdown e «Verifica documento».
- Registro: ogni cambio è `platform_setting_set` nel registro della piattaforma, con il valore per i parametri
  numerici (i testi no: un indirizzo di servizio può contenere una chiave). La creazione di un'azienda registra
  la conservazione proposta.
- Una regola sconosciuta o non leggibile conta come richiesta (in dubbio il controllo conta).
- Rischio: spegnendo le regole il sigillo può comparire su un'installazione che non rispetta quei punti. È una
  scelta del superadmin, dichiarata ovunque (decisione PO 04/12/2026, `docs/dubbi-po.md` SG-7: la pillola
  resta uguale). Conservazione proposta di 5 anni confermata dal PO (SG-8).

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
- **Lingua dei documenti** (decisione PO SG-4, 04/12/2026): piè di pagina, timbro, foglio «Verifica» e riga del
  Markdown sono nella lingua scelta dall'azienda in Parametri › Documenti (`documenti.lingua`: Italiano,
  predefinito, o English), qualunque sia la lingua della console di chi genera. Il core la manda con il codice
  (`POST /api/documents` → `lang`); l'inglese viene dal dizionario `/i18n-en.js`. Il piè di pagina delle stampe
  ha `data-noi18n`, così il traduttore della console non lo cambia. Il contenuto del documento resta nella
  lingua di chi lo genera.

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

- `cargo test compliance`: tutto verde → sigillo; 28 casi che spengono un controllo alla volta → niente sigillo;
  regole: un rosso non richiesto non toglie il sigillo e resta rosso, uno richiesto lo toglie; ogni controllo ha
  il suo parametro; codici ben formati; prove richieste presenti.
- `qa/compliance-seal-e2e.sh` (in `run-all.sh` e tra le prove del collaudo): niente sigillo né elenco
  all'accesso in un'installazione di prova; 9 controlli per chi amministra, niente per il lavoratore;
  «Ricontrolla adesso»; conservazione proposta alle aziende nuove (1825), a 0 rossa subito, oltre il massimo del
  superadmin rossa; regole: rossi non richiesti → sigillo con l'esito vero, accesso e documenti che lo dicono,
  regola riattivata → sigillo spento subito, cambi nel registro, admin dell'azienda non può cambiarle; codici, impronta una volta sola, file identico/modificato, isolamento tra aziende,
  registro; chiave di backup (401 senza chiave), lo script vero con dump riletto e con un dump fallito; collaudo
  della stessa versione / prova fallita / altra versione.
- Giro cliccato (Playwright): avviso ambra, «Cosa verifichiamo», «Ricontrolla adesso», PDF/Excel/MD scaricati
  con il codice, verifica del file vero e del file modificato, lavoratore senza avviso; aspetto dello stato
  «tutto verde» simulato intercettando le risposte del core.

## Nell'ambiente di sviluppo

Con le regole predefinite il sigillo non compare: orologio di prova, dati dimostrativi e ricevitore di prova sono
attivi, l'indirizzo non è https, MQTT e Teltonika sono in chiaro. È il comportamento giusto. Per vederlo, il
superadmin spegne le regole di quei controlli (Sistema › Sigillo › Regole del sigillo) e l'azienda imposta la
conservazione: il sigillo compare con i controlli «non richiesti» scritti come tali. `qa/compliance-seal-e2e.sh`
riporta le regole ai predefiniti per la prova e poi rimette le righe com'erano.
