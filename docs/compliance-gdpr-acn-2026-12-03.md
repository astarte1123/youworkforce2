# Stato della compliance GDPR e ACN/NIS2 — 03/12/2026

Fonti: [audit del 30/11](audit-2026-11-30.md) (170 voci, 9 aree, verifica scettica), [registro dei
dubbi del PO](dubbi-po.md), [privacy e registro attività](gdpr-privacy-audit.md),
[isolamento per azienda](sicurezza-isolamento-tenant.md), [manuale tecnico](manuale-tecnico.md),
`.github/workflows/ci.yml`. Prove: `qa/access-compliance-e2e.sh`, `qa/access-guards-e2e.sh`,
`qa/gdpr-audit-e2e.sh`, `qa/audit-chain-check.sh`, `qa/sri-check.sh`.

> Questo documento è una lettura tecnica dello stato del prodotto. Non è un parere legale. Le voci
> «organizzative» vanno confermate con DPO, legale e responsabile della sicurezza.

## In breve

| | Software (YouWorkforce) | Azienda che lo fornisce / lo usa |
|---|---|---|
| **GDPR** | **Quasi completo.** 11/11 difetti privacy dell'audit corretti, 4 scelte del PO applicate. Restano 1 impostazione predefinita da decidere e i dubbi AI dei lotti 1–5. | **Incompleto.** Nel repository mancano DPIA, registro dei trattamenti, modelli di informativa e di accordo col responsabile, procedura di violazione dei dati e accordo sindacale (art. 4 dello Statuto dei lavoratori). |
| **ACN / NIS2** | **Quasi completo.** 38/38 difetti di sicurezza IT corretti, 5 scelte del PO applicate. Restano due punti condizionati: MFA degli amministratori solo con Autentika attivo e cifratura del database a riposo. | **Incompleto.** Mancano analisi dei rischi, piano di gestione e notifica degli incidenti (CSIRT 24 h / 72 h), piano di continuità e ripristino, backup automatico, pentest esterno, formazione e qualificazione cloud ACN. |

Numeri dell'audit del 30/11, per le categorie di compliance:

| Categoria | Voci | Corrette | Scelta PO applicata | Scartate (verifica: falso) | Aperte |
|---|---|---|---|---|---|
| Privacy (GDPR) | 15 | 11 | 4 | 0 | **0** |
| Sicurezza IT (ACN/NIS2) | 44 | 38 | 5 | 1 | **0** |
| Isolamento tra aziende | 3 | 1 | 0 | 2 | **0** |
| *Tutto l'audit* | *170* | *143* | *24* | *3* | ***0*** |

Tutte le 24 scelte del PO dell'audit hanno una decisione (30/11) applicata e provata. Restano senza
decisione 29 dubbi dei lotti AI (AI-L0-1 … AI-L5-10), molti sull'art. 9, e 2 di UX (UX-F2-1, UX-F3-1).

Legenda: ✅ fatto e provato · ⚠️ parziale o condizionato · ❌ assente · 🏢 fuori dal software
(documento o procedura dell'azienda).

## GDPR — confronto per requisito

| Requisito (Reg. UE 2016/679) | Stato | Cosa c'è nel prodotto | Cosa manca |
|---|---|---|---|
| Art. 5.1.c / 25 — minimizzazione, privacy by design | ✅ | Mappe e ricerca indirizzi con predefinito «nessun servizio esterno» (UI-06); librerie servite dal server; flusso live filtrato per permessi e sedi (AC-01, UI-03); AI con dati art. 9 solo su server in sede, filtro delle parole sulla salute; il prodotto non si collega a sistemi esterni | — |
| Art. 5.1.e — limitazione della conservazione | ⚠️ | Conservazione per azienda in Parametri → Privacy (30–3650 giorni): incidenti chiusi, eventi, report e proposte AI; registro attività almeno 365 giorni; registro delle aziende eliminate cancellato dopo il periodo della piattaforma (AC-23) | **Il predefinito è 0 = disattivata**: un'azienda che non la imposta conserva tutto per sempre. Da decidere: predefinito attivo (es. 365) o obbligo di sceglierla all'attivazione (la conservazione copre anche telemetria, alert e comandi IoT: IO-28) |
| Art. 15 / 20 — accesso e portabilità | ✅ | Export dei dati della persona: anagrafica, posizioni GPS, ore, prenotazioni, piani (AC-19), diario con provenienza AI, report AI (AI-11); l'export viene registrato | — |
| Art. 17 — oblio | ✅ | Anonimizzazione con sostituzione esatta (AC-06), compatibile con la catena d'integrità del registro; nessuna rimozione automatica dalle catene di allarme (AC-13, decisione B); persone anonimizzate escluse dai suggerimenti (CA-11) | — |
| Art. 21 / consenso — opposizione ai contatti | ✅ | STOP/START SMS per persona, riattivazione solo dalla persona (ES-11); opt-out vocale con doppia conferma (ES-13) | — |
| Art. 9 — dati sulla salute | ⚠️ | AI con dati sanitari solo su provider in sede; dettatura e nota di campo rifiutate con provider esterni; filtro delle parole sulla salute | **Decisioni PO aperte** AI-L1-2, AI-L2-2, AI-L3-4, AI-L5-1, AI-L5-8 (perimetro art. 9) |
| Art. 28 — responsabile del trattamento | 🏢 | Il prodotto separa le aziende (RLS + tenant_id esplicito, prove dedicate) | Modello di accordo (DPA) YouCo ↔ cliente; elenco dei sub-responsabili (hosting, SMS/voce, provider AI, push per il «Stai bene?») |
| Art. 30 — registro dei trattamenti | 🏢 | Il registro attività del prodotto è un supporto, non il registro dei trattamenti | Registro dei trattamenti (YouCo come responsabile; modello per il cliente titolare) |
| Art. 32 — sicurezza del trattamento | ⚠️ | Vedi tabella ACN: sessioni salvate come impronta, Argon2, intestazioni di sicurezza, cookie Secure, RLS, MQTT in chiaro spento in produzione | **Cifratura a riposo del DB e dei backup**: non è nel software, va fatta sull'infrastruttura e documentata |
| Art. 33 / 34 — violazione dei dati | 🏢 | Registro attività con catena d'integrità e accessi registrati (AC-05): servono a ricostruire una violazione | Procedura di notifica al Garante entro 72 h e agli interessati; ruoli e contatti |
| Art. 35 — DPIA | 🏢 | — | **DPIA da fare**: geolocalizzazione e monitoraggio sistematico dei lavoratori, uomo a terra/immobilità, dati sanitari in AI. Il Garante li indica tra i trattamenti che la richiedono (da confermare col DPO) |
| Art. 13 / 14 — informativa | ⚠️ | Destinatari dichiarati nel documento privacy (push «Stai bene?», mappe se configurate, provider AI); avviso privacy con il nome del fornitore AI, da riconfermare quando cambia (AI-07) | Modello di informativa per i lavoratori, da dare al cliente |
| Art. 44 e seguenti — trasferimenti fuori UE | ⚠️ | Il cambio di fornitore AI spegne le funzioni sui dati personali fino a nuova conferma (AI-07); provider AI solo in https (AI-12) | Valutazione del trasferimento e clausole tipo per provider esterni (OpenAI, DeepSeek, Anthropic) e per i servizi push |
| L. 300/1970 art. 4 (Statuto dei lavoratori) | 🏢 | Strumenti di localizzazione usati per la sicurezza; ACL per sede su posizioni e presenze (GP-11) | Accordo sindacale o autorizzazione dell'Ispettorato per ogni cliente che usa la localizzazione: va nel kit di attivazione (da confermare col legale) |

## ACN / NIS2 — confronto per misura

Riferimento: misure dell'art. 21.2 NIS2 (D.Lgs. 138/2024) e requisiti per i servizi cloud alla PA.

| Misura | Stato | Cosa c'è nel prodotto | Cosa manca |
|---|---|---|---|
| a) Analisi dei rischi e politiche di sicurezza | 🏢 | Audit tecnico a 9 aree del 30/11 con verifica scettica | Analisi dei rischi formale e politica di sicurezza dell'azienda |
| b) Gestione degli incidenti informatici | ⚠️ | Accessi riusciti, falliti e bloccati registrati (AC-05); impersonazione tracciata col superadmin reale (AC-03); stato del sistema con semaforo e storico alert | Procedura di risposta e notifica al CSIRT Italia (preallarme 24 h, notifica 72 h, relazione a 1 mese); allarmi di sicurezza IT verso un SIEM o un reperibile IT |
| c) Continuità operativa, backup, ripristino | ⚠️ | Il manuale tecnico chiede un `pg_dump` giornaliero fuori dal server con un ripristino di prova; i salva-vita continuano anche con l'azienda sospesa (SL-11, ES-12) | Dal 04/12: `scripts/yw-backup.sh` (dump, rilettura dell'archivio, pulizia) manda l'esito al core e il sigillo si spegne se manca un backup riuscito nelle ultime 26 ore (vedi `docs/sigillo-privacy-sicurezza.md`). Restano: cifratura e copia del backup fuori dal server, piano di ripristino con RPO/RTO, prova di ripristino periodica documentata |
| d) Sicurezza della catena di fornitura | ✅ | SBOM CycloneDX in CI; `cargo audit` e `govulncheck`; librerie in `vendor/` con sha384 (SOURCES.txt) e controllo SRI in CI; nessun CDN | Valutazione dei fornitori (hosting, SMS/voce, AI) 🏢 |
| e) Sviluppo e manutenzione sicuri | ⚠️ | Audit completo, review indipendente per ogni lotto, suite e2e sui confini (accesso, isolamento, salva-vita), CI a 2 job; XSS memorizzati corretti (GP-04, CA-01, UI-04); CSV senza formule (CA-09, UI-14); errori interni non mostrati (AC-18) | **Pentest esterno** mai fatto; processo di gestione delle vulnerabilità con tempi di correzione |
| f) Valutazione dell'efficacia delle misure | ⚠️ | `qa/run-all.sh` (gate core) e `qa/audit-chain-check.sh` | Riesame periodico documentato 🏢 |
| g) Igiene informatica e formazione | 🏢 | — | Piano di formazione |
| h) Crittografia | ⚠️ | Password Argon2; token di sessione, inviti, chiavi e token di ingest salvati come impronta (AC-07); cookie Secure (AC-09); HSTS; provider AI solo https (AI-12); MQTT in chiaro spento in produzione e token mai nell'URL (GP-20, IO-25) | **Cifratura a riposo** di DB e backup sull'infrastruttura; la chiave di pseudonimizzazione del registro è nel DB, leggibile dal proprietario del DB (limite dichiarato) |
| i) Controllo degli accessi e gestione degli asset | ✅ | Permessi granulari, ruoli personalizzati, ACL per sede; scalata di privilegi corretta (AC-02); revoca degli accessi senza perdere lo storico (AC-13); il reset password e la disattivazione chiudono le sessioni (AC-04, AC-11); cambio della propria password con quella vecchia (AC-12); login CSRF OIDC corretto (AC-14); niente utenti indovinabili dai tempi di risposta (AC-17); blocco dei tentativi per utenza e per rete (AC-22) | — |
| j) Autenticazione a più fattori | ⚠️ | Superadmin: TOTP con anti-replay sull'ora reale (AC-24); amministratori delle aziende: MFA tramite Autentika, password vietata per amministrare quando Autentika è attivo (AC-21/UI-12, decisione B) | **Senza Autentika attivo gli amministratori delle aziende entrano con la sola password.** Per i clienti PA/NIS2 Autentika va reso obbligatorio nel contratto o nell'attivazione |
| Registrazione e integrità dei log | ✅ | Registro in sola aggiunta (trigger + permessi revocati) con catena di impronte per azienda, che l'anonimizzazione non rompe; verifica da Sistema → Integrità (AC-06) | Copia del registro fuori dal DB (export firmato o archivio WORM): opzione B scartata dal PO, da rivalutare per la qualificazione |
| Isolamento tra clienti (multi-tenant) | ✅ | RLS + tenant_id esplicito su ogni query del pool privilegiato; allarmi mai tra aziende; prove dedicate | — |
| Qualificazione cloud ACN per la PA | 🏢 | Requisiti tecnici sopra in gran parte coperti | Dossier di qualificazione: dati in UE, certificazioni del fornitore (es. ISO 27001), SLA, localizzazione dell'hosting |

## Priorità consigliate

1. **🏢 DPIA e accordo art. 4 dello Statuto dei lavoratori.** Senza questi documenti un cliente
   non può usare legittimamente localizzazione e uomo a terra.
2. **🏢 Procedure di violazione dei dati e di incidente** (Garante entro 72 h, CSIRT entro 24/72 h)
   e accordo col responsabile (DPA) con l'elenco dei sub-responsabili.
3. **⚠️ Backup cifrato e fuori dal server** con ripristino provato (RPO/RTO) e cifratura a
   riposo del DB. Il backup notturno e il suo controllo ci sono dal 04/12 (sigillo, controllo «Backup della notte riuscito»).
4. **⚠️ Decisione PO sulla conservazione predefinita** (oggi 0 = per sempre) e **Autentika
   obbligatorio** per i clienti PA/NIS2.
5. **⚠️ Dubbi AI aperti** sull'art. 9 (lotti 1–5) e **pentest esterno** prima della produzione.

## Sigillo «Privacy e sicurezza verificate» (04/12/2026)

I controlli tecnici automatici di questo report che il software può verificare da solo sono raccolti nel sigillo (pagina di accesso, intestazione della console, piè di pagina dei documenti con codice di verifica). Il sigillo compare solo se tutti i controlli sono verdi e non sostituisce le misure organizzative 🏢. Dettagli in `docs/sigillo-privacy-sicurezza.md`.
